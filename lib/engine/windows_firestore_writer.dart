import 'dart:convert';
import 'dart:io';

class RevisionMismatch implements Exception {
  final int revision;
  RevisionMismatch(this.revision);
}

/// Atomic REST commit with an updateTime precondition. Uses the same existing
/// user session as the SDK; never uses an administrator credential.
class WindowsFirestoreWriter {
  final String projectId, apiKey;
  final Uri origin;
  final Future<String?> Function() idToken;
  WindowsFirestoreWriter(
    this.projectId,
    this.apiKey, {
    Uri? origin,
    required this.idToken,
  }) : origin = origin ?? Uri.parse('https://firestore.googleapis.com');
  String get database => 'projects/$projectId/databases/(default)';
  static Map<String, dynamic> value(Object? input) {
    if (input == null) return {'nullValue': null};
    if (input is String) return {'stringValue': input};
    if (input is bool) return {'booleanValue': input};
    if (input is int) return {'integerValue': '$input'};
    if (input is num) return {'doubleValue': input};
    if (input is List) {
      return {
        'arrayValue': {'values': input.map(value).toList()},
      };
    }
    if (input is Map) {
      return {
        'mapValue': {
          'fields': input.map((k, v) => MapEntry(k.toString(), value(v))),
        },
      };
    }
    throw ArgumentError(
      'Unsupported Firestore value type: ${input.runtimeType}',
    );
  }

  static Map<String, dynamic> fields(Map<String, dynamic> data) =>
      data.map((k, v) => MapEntry(k, value(v)));

  Future<int> save({
    required String userId,
    required String docId,
    required int expectedRevision,
    required Map<String, dynamic> entry,
    required List<String> chunks,
    required String hash,
  }) async {
    final token = await idToken();
    if (token == null || token.isEmpty) {
      throw StateError('스케줄러 로그인 후 클라우드에 저장할 수 있어요.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    Future<(int, Map<String, dynamic>)> request(
      String method,
      String path, [
      Map<String, dynamic>? body,
    ]) async {
      final uri = origin.replace(
        path: '/v1/$path',
        queryParameters: apiKey.isEmpty ? null : {'key': apiKey},
      );
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final response = await req.close().timeout(const Duration(seconds: 20));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 20));
      return (
        response.statusCode,
        Map<String, dynamic>.from(jsonDecode(text) as Map),
      );
    }

    void check((int, Map<String, dynamic>) response) {
      if (response.$1 < 200 || response.$1 >= 300) {
        throw HttpException(
          'Firestore ${response.$1}: ${response.$2['error']?['status']}',
        );
      }
    }

    final parent = '$database/documents/schedules/$userId';
    final document = '$parent/entries/$docId';
    try {
      // Immutable chunks precede publication of the manifest. Keep requests <10MiB.
      for (var offset = 0; offset < chunks.length; offset += 100) {
        final writes = <Map<String, dynamic>>[];
        for (var i = offset; i < chunks.length && i < offset + 100; i++) {
          writes.add({
            'update': {
              'name': '$document/payloadChunks/$hash-$i',
              'fields': fields({
                'hash': hash,
                'index': i,
                'content': chunks[i],
              }),
            },
          });
        }
        check(
          await request('POST', '$database/documents:commit', {
            'writes': writes,
          }),
        );
      }
      for (var attempt = 0; attempt < 3; attempt++) {
        final state = await request('GET', parent);
        if (state.$1 != 404) check(state);
        final current =
            int.tryParse(
              state.$2['fields']?['currentRevision']?['integerValue']
                      ?.toString() ??
                  '0',
            ) ??
            0;
        if (current != expectedRevision) throw RevisionMismatch(current);
        final next = current + 1;
        final content = {...entry, 'revision': next}..remove('updatedAt');
        final result = await request('POST', '$database/documents:commit', {
          'writes': [
            {
              'update': {'name': document, 'fields': fields(content)},
              'updateMask': {'fieldPaths': content.keys.toList()},
              'updateTransforms': [
                {'fieldPath': 'updatedAt', 'setToServerValue': 'REQUEST_TIME'},
              ],
            },
            {
              'update': {
                'name': parent,
                'fields': fields({
                  'currentRevision': next,
                  'currentEntryId': docId,
                }),
              },
              'updateMask': {
                'fieldPaths': ['currentRevision', 'currentEntryId'],
              },
              'currentDocument': state.$1 == 404
                  ? {'exists': false}
                  : {'updateTime': state.$2['updateTime']},
            },
          ],
        });
        if (result.$1 == 409 ||
            result.$1 == 412 ||
            result.$2['error']?['status'] == 'FAILED_PRECONDITION') {
          continue;
        }
        check(result);
        return next;
      }
      throw HttpException('Firestore commit contention; retry saving');
    } finally {
      client.close(force: true);
    }
  }
}

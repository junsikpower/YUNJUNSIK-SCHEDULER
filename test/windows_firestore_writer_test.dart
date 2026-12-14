import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:tta_scheduler/engine/windows_firestore_writer.dart';

void main() {
  for (final concurrentEdit in [false, true]) {
    test(
      'conditional commit ${concurrentEdit ? 'protects a competing revision' : 'retries a metadata-only change atomically'}',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        var reads = 0, commits = 0;
        final writes = <Map<String, dynamic>>[];
        server.listen((request) async {
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer synthetic-token',
          );
          request.response.headers.contentType = ContentType.json;
          if (request.method == 'GET') {
            reads++;
            request.response.write(
              jsonEncode({
                'fields': {
                  'currentRevision': {
                    'integerValue': concurrentEdit && reads > 1 ? '5' : '4',
                  },
                },
                'updateTime': '2026-10-30T00:00:0$reads.000000Z',
              }),
            );
          } else {
            commits++;
            final body =
                jsonDecode(await utf8.decoder.bind(request).join())
                    as Map<String, dynamic>;
            writes.add(body);
            if (commits == 1) {
              request.response.statusCode = 409;
              request.response.write(
                jsonEncode({
                  'error': {'status': 'ABORTED'},
                }),
              );
            } else {
              request.response.write(
                jsonEncode({
                  'commitTime': '2026-10-30T00:00:03Z',
                  'writeResults': [{}, {}],
                }),
              );
            }
          }
          await request.response.close();
        });
        final writer = WindowsFirestoreWriter(
          'test',
          '',
          idToken: () async => 'synthetic-token',
          origin: Uri.parse('http://127.0.0.1:${server.port}'),
        );
        try {
          final result = writer.save(
            userId: 'user',
            docId: 'day',
            expectedRevision: 4,
            entry: {'text': '7월 10일 기록\n원문 그대로', 'archives': <Object>[]},
            chunks: [],
            hash: 'test',
          );
          if (concurrentEdit) {
            await expectLater(result, throwsA(isA<RevisionMismatch>()));
            expect(commits, 1);
          } else {
            expect(await result, 5);
            expect(commits, 2);
            final ops = writes.last['writes'] as List;
            expect(ops.length, 2);
            expect(
              ops[0]['update']['fields']['text']['stringValue'],
              '7월 10일 기록\n원문 그대로',
            );
            expect(
              ops[1]['currentDocument']['updateTime'],
              '2026-10-30T00:00:02.000000Z',
            );
            expect(ops[1]['updateMask']['fieldPaths'], [
              'currentRevision',
              'currentEntryId',
            ]);
          }
        } finally {
          await server.close(force: true);
        }
      },
    );
  }
}

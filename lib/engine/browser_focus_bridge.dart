import 'dart:async';
import 'dart:convert';
import 'dart:io';

class BlockedSite {
  final String host;
  final int? port;
  final String path;

  const BlockedSite._(this.host, this.port, this.path);

  factory BlockedSite.parse(String input) {
    final value = input.trim();
    final qualified =
        RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(value)
        ? value
        : 'https://$value';
    final uri = Uri.tryParse(qualified);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('사이트 주소나 경로를 입력해주세요.');
    }
    final host = uri.host
        .toLowerCase()
        .replaceFirst(RegExp(r'\.$'), '')
        .replaceFirst(RegExp(r'^(www\.)+'), '');
    final authority = qualified
        .split('://')
        .skip(1)
        .join('://')
        .split(RegExp(r'[/#?]'))
        .first;
    final portText = RegExp(r':(\d+)$').firstMatch(authority)?.group(1);
    final explicitPort = portText == null ? null : int.tryParse(portText);
    final validHost = RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)*$');
    if (!validHost.hasMatch(host) ||
        host.length > 253 ||
        (host != 'localhost' && !host.contains('.')) ||
        uri.path.length > 500 ||
        (portText != null &&
            (explicitPort == null ||
                explicitPort < 1 ||
                explicitPort > 65535))) {
      throw const FormatException('사이트 주소나 경로를 입력해주세요.');
    }
    return BlockedSite._(
      host,
      explicitPort,
      uri.path.replaceFirst(RegExp(r'/+$'), ''),
    );
  }

  String get address => '$host${port == null ? '' : ':$port'}$path';

  Map<String, Object?> toJson() => {'host': host, 'port': port, 'path': path};
}

class BrowserFocusBridge {
  static const port = 49362;
  static const origin = 'chrome-extension://dkhmfdcjbbfcpkopbbnhodpmjhlbjiod';

  final _connections = StreamController<bool>.broadcast();
  final _peers = <WebSocket>{};
  HttpServer? _server;
  Timer? _heartbeat;
  String _state = '{"type":"state","sites":[]}';

  Stream<bool> get connections => _connections.stream;
  bool get connected => _peers.isNotEmpty;
  int? get boundPort => _server?.port;

  Future<void> start({
    required void Function() openAlarmCenter,
    int listenPort = port,
  }) async {
    if (_server != null) return;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      listenPort,
    );
    _server = server;
    server.listen((request) async {
      if (request.method != 'GET' ||
          request.uri.path != '/focus' ||
          request.headers.value('origin') != origin ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        if (_server != server) {
          await socket.close();
          return;
        }
        if (_peers.add(socket) && _peers.length == 1) _connections.add(true);
        socket.add(_state);
        socket.listen(
          (message) {
            if (message == 'openAlarmCenter') openAlarmCenter();
          },
          onDone: () => _remove(socket),
          onError: (Object _) => _remove(socket),
        );
      } on WebSocketException {
        // Ignore a stray or canceled handshake.
      } on HttpException {
        // The browser can disconnect while upgrading the request.
      }
    });
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) {
      _broadcast('{"type":"heartbeat"}');
    });
  }

  void update(
    Iterable<BlockedSite> sites, {
    bool overnight = false,
    bool recheckOpenTabs = false,
  }) {
    final next = jsonEncode({
      'type': 'state',
      'sites': sites.toList(),
      if (overnight) 'overnight': true,
      if (recheckOpenTabs) 'recheckOpenTabs': true,
    });
    if (next == _state) return;
    _state = next;
    _broadcast(_state);
  }

  void _broadcast(String message) {
    for (final socket in _peers) {
      if (socket.readyState == WebSocket.open) socket.add(message);
    }
  }

  void _remove(WebSocket socket) {
    if (_peers.remove(socket) && _peers.isEmpty) _connections.add(false);
  }

  Future<void> stop() async {
    _heartbeat?.cancel();
    final server = _server;
    _server = null;
    for (final socket in _peers.toList()) {
      unawaited(socket.close());
      _remove(socket);
    }
    await server?.close(force: true);
  }
}

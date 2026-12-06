import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'zengge_protocol.dart';

enum LinkKind { wifi, ble }

/// Канал связи с контроллером: Wi-Fi или Bluetooth.
abstract class Link {
  LinkKind get kind;

  /// Сырые полезные данные от контроллера (уже без транспортного заголовка BLE).
  Stream<List<int>> get incoming;

  /// Срабатывает, когда соединение оборвалось.
  Future<void> get done;

  bool get isConnected;

  /// Максимальная частота живых кадров для этого канала.
  int get maxFps;

  Future<void> connect();
  Future<void> send(Cmd cmd);
  Future<void> close();
}

class WifiLink implements Link {
  final String host;
  final int port;
  final _codec = WifiCodec();
  final _in = StreamController<List<int>>.broadcast();
  Socket? _socket;
  Completer<void> _done = Completer<void>();

  WifiLink(this.host, {this.port = 5577});

  @override
  LinkKind get kind => LinkKind.wifi;
  @override
  Stream<List<int>> get incoming => _in.stream;
  @override
  Future<void> get done => _done.future;
  @override
  bool get isConnected => _socket != null;
  @override
  int get maxFps => 20;

  @override
  Future<void> connect() async {
    if (_socket != null) return;
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
    s.setOption(SocketOption.tcpNoDelay, true);
    _socket = s;
    _done = Completer<void>();
    s.listen(
      _in.add,
      onError: (_) => _drop(),
      onDone: _drop,
      cancelOnError: true,
    );
  }

  void _drop() {
    _socket?.destroy();
    _socket = null;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> send(Cmd cmd) async {
    final s = _socket;
    if (s == null) throw const SocketException('Нет соединения по Wi-Fi');
    s.add(Uint8List.fromList(_codec.encode(cmd)));
  }

  @override
  Future<void> close() async {
    await _socket?.close();
    _drop();
  }
}

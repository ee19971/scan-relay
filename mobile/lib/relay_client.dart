import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 与中转服务的 WebSocket 连接封装（自动重连由上层驱动）。
class RelayClient {
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();

  /// 收到的服务端消息
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  /// 连接断开回调（上层在此触发重连）
  VoidCallback? onDisconnected;

  bool connected = false;

  /// 最近一次连接失败原因（供界面提示）
  String lastError = '';

  /// 连接 ws://host:port/ws?token=..&role=phone
  Future<bool> connect(Uri wsUri) async {
    disconnect();
    lastError = '';
    final channel = WebSocketChannel.connect(wsUri);
    _channel = channel;
    try {
      // 等握手完成才算连上——否则网络不通时会谎报"已连接"；
      // 加超时：服务不可达/被防火墙丢包时 6 秒放弃，避免界面长时间卡在重连中
      await channel.ready.timeout(const Duration(seconds: 6));
    } catch (_) {
      if (_channel == channel) _channel = null;
      connected = false;
      lastError = '无法连接 ${wsUri.host}:${wsUri.port}（请检查同一 WiFi 与电脑防火墙）';
      try {
        channel.sink.close();
      } catch (_) {}
      return false;
    }
    if (_channel != channel) {
      // 等待期间被 disconnect/新连接取代
      try {
        channel.sink.close();
      } catch (_) {}
      return false;
    }
    connected = true;
    lastError = '';
    _sub = channel.stream.listen(
      (data) {
        if (_channel != channel) return; // 旧连接迟到的数据，忽略
        try {
          final msg = jsonDecode(data as String) as Map<String, dynamic>;
          if (msg['type'] == 'ping') {
            // 服务端应用层心跳：必须回 pong，否则会被当作半开连接清理
            channel.sink.add(jsonEncode({'type': 'pong'}));
            return;
          }
          _messages.add(msg);
        } catch (_) {
          // 忽略非 JSON 消息
        }
      },
      onDone: () => _handleLoss(channel),
      onError: (_) => _handleLoss(channel),
      cancelOnError: true,
    );
    return true;
  }

  void _handleLoss(WebSocketChannel channel) {
    if (_channel != channel) return; // 旧连接的迟到回调，不能误杀新连接
    _channel = null;
    _sub = null;
    if (!connected) return;
    connected = false;
    onDisconnected?.call();
  }

  /// 发送消息；未连接/发送失败返回 false（不再静默丢弃）
  bool send(Map<String, dynamic> message) {
    final ch = _channel;
    if (!connected || ch == null) return false;
    try {
      ch.sink.add(jsonEncode(message));
      return true;
    } catch (_) {
      return false;
    }
  }

  void disconnect() {
    final ch = _channel;
    final sub = _sub;
    _channel = null;
    _sub = null;
    connected = false;
    sub?.cancel();
    try {
      ch?.sink.close();
    } catch (_) {}
  }

  void dispose() {
    disconnect();
    _messages.close();
  }
}

/// 由配对页 URL（http://ip:port/scan?token=xxx）推导 WebSocket 地址。
Uri? wsUriFromPairUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;
  final token = uri.queryParameters['token'];
  if (token == null || token.isEmpty) return null;
  final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
  return Uri(
    scheme: scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : (scheme == 'wss' ? 443 : 80),
    path: '/ws',
    queryParameters: {'token': token, 'role': 'phone'},
  );
}

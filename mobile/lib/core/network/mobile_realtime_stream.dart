import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Parsed server-sent invalidation signal from `/api/v1/mobile/stream`.
@immutable
class MobileRealtimeSignal {
  final String topic;
  final String? organizationId;
  final String? channelId;

  const MobileRealtimeSignal({
    required this.topic,
    this.organizationId,
    this.channelId,
  });

  static MobileRealtimeSignal? tryParse(String? eventName, String rawData) {
    if (eventName != 'invalidate' || rawData.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawData);
      if (decoded is! Map) return null;
      final topic = decoded['topic']?.toString().trim() ?? '';
      if (topic.isEmpty) return null;
      final org = decoded['organizationId']?.toString().trim();
      final channel = decoded['channelId']?.toString().trim();
      return MobileRealtimeSignal(
        topic: topic,
        organizationId: (org != null && org.isNotEmpty) ? org : null,
        channelId: (channel != null && channel.isNotEmpty) ? channel : null,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Lightweight, battery-safe SSE parser transforming UTF-8 chunk streams
/// into `(event, data)` frames cleanly across arbitrary TCP chunk boundaries.
class SseFrameParser {
  String _buffer = '';
  String? _event;
  final List<String> _dataLines = <String>[];

  List<({String? event, String data})> addChunk(String chunk) {
    _buffer += chunk;
    final out = <({String? event, String data})>[];
    while (true) {
      final idx = _buffer.indexOf('\n');
      if (idx == -1) break;
      final rawLine = _buffer.substring(0, idx).replaceAll('\r', '');
      _buffer = _buffer.substring(idx + 1);
      if (rawLine.isEmpty) {
        if (_dataLines.isNotEmpty || _event != null) {
          out.add((event: _event, data: _dataLines.join('\n')));
          _event = null;
          _dataLines.clear();
        }
        continue;
      }
      if (rawLine.startsWith(':')) continue; // Keep-alive comment
      if (rawLine.startsWith('event:')) {
        _event = rawLine.substring(6).trim();
      } else if (rawLine.startsWith('data:')) {
        final v = rawLine.substring(5);
        _dataLines.add(v.startsWith(' ') ? v.substring(1) : v);
      }
    }
    return out;
  }

  void reset() {
    _buffer = '';
    _event = null;
    _dataLines.clear();
  }
}

/// Single long-lived Bearer SSE client for `/api/v1/mobile/stream`.
///
/// Features:
/// - Battery-safe lifecycle pause/resume helpers
/// - Exponential reconnect backoff (`2s -> 4s -> 8s -> 16s -> 30s`, reset on `ready`)
/// - Immediate stop on `401` / `403` / `disconnect()` (never causes auth storms)
class MobileRealtimeStream {
  static const List<Duration> _backoffSteps = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 16),
    Duration(seconds: 30),
  ];

  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final StreamController<MobileRealtimeSignal> _controller =
      StreamController<MobileRealtimeSignal>.broadcast();

  Stream<MobileRealtimeSignal> get signals => _controller.stream;

  HttpClient? _client;
  StreamSubscription<String>? _lineSub;
  Timer? _retryTimer;
  bool _running = false;
  bool _paused = false;
  bool _connecting = false;
  int _generation = 0;
  int _attempt = 0;

  MobileRealtimeStream({required this.baseUrl, required this.tokenProvider});

  bool get isConnected => _running && !_paused;

  void start() {
    _running = true;
    _paused = false;
    _attempt = 0;
    _connect();
  }

  void pause() {
    if (_paused) return;
    _paused = true;
    _teardownSocket();
  }

  void resume() {
    if (!_running || !_paused) return;
    _paused = false;
    _attempt = 0;
    _connect();
  }

  void disconnect() {
    _running = false;
    _paused = false;
    _generation++;
    _attempt = 0;
    _teardownSocket();
  }

  void dispose() {
    disconnect();
    _controller.close();
  }

  void _teardownSocket() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _lineSub?.cancel();
    _lineSub = null;
    try {
      _client?.close(force: true);
    } catch (_) {}
    _client = null;
    _connecting = false;
  }

  void _scheduleReconnect(int gen) {
    if (!_running || _paused || gen != _generation) return;
    final delay = _backoffSteps[_attempt.clamp(0, _backoffSteps.length - 1)];
    if (_attempt < _backoffSteps.length - 1) _attempt++;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      if (_running && !_paused && gen == _generation) {
        _connect();
      }
    });
  }

  Future<void> _connect() async {
    if (!_running || _paused || _connecting) return;
    final gen = ++_generation;
    _connecting = true;
    try {
      final token = await tokenProvider();
      if (!_running || _paused || gen != _generation) return;
      if (token == null || token.trim().isEmpty) {
        _connecting = false;
        return;
      }

      final uri = Uri.parse('$baseUrl/mobile/stream');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      _client = client;

      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final res = await req.close();

      if (!_running || _paused || gen != _generation) {
        client.close(force: true);
        return;
      }

      // Stop permanently on auth/gate rejection; session listener restarts after login/verify.
      if (res.statusCode == 401 || res.statusCode == 403) {
        _teardownSocket();
        _running = false;
        return;
      }
      if (res.statusCode != 200) {
        _teardownSocket();
        _scheduleReconnect(gen);
        return;
      }

      final parser = SseFrameParser();
      _lineSub = res.transform(utf8.decoder).listen(
        (chunk) {
          if (gen != _generation) return;
          for (final frame in parser.addChunk(chunk)) {
            if (frame.event == 'ready') {
              _attempt = 0;
              continue;
            }
            if (frame.event == 'session_ended') {
              _teardownSocket();
              _running = false;
              return;
            }
            final sig = MobileRealtimeSignal.tryParse(frame.event, frame.data);
            if (sig != null && !_controller.isClosed) {
              _controller.add(sig);
            }
          }
        },
        onError: (_) {
          if (gen != _generation) return;
          _teardownSocket();
          _scheduleReconnect(gen);
        },
        onDone: () {
          if (gen != _generation) return;
          _teardownSocket();
          _scheduleReconnect(gen);
        },
        cancelOnError: true,
      );
      _connecting = false;
    } catch (_) {
      if (gen != _generation) return;
      _teardownSocket();
      _scheduleReconnect(gen);
    }
  }
}

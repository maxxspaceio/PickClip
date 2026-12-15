import 'dart:async';

import 'package:flutter/services.dart';

import 'share_payload.dart';

/// Platform channel bridge for OS-initiated shares.
///
/// Android forwards `ACTION_SEND` intents from `MainActivity`; iOS reads the
/// payload written by the Share Extension into the shared App Group. The
/// channel name and method names are mirrored in the native sources under
/// `android/` and `ios/`.
class ShareBridge {
  ShareBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.weaveclip/share');

  final MethodChannel _channel;
  final StreamController<SharePayload> _controller =
      StreamController<SharePayload>.broadcast();
  bool _attached = false;

  /// Payloads delivered while the app process is already running.
  Stream<SharePayload> get onShare => _controller.stream;

  /// Reads a payload captured at cold start (app launched from the share
  /// sheet). Returns null when no plugin is registered or nothing was shared.
  Future<SharePayload?> initialPayload() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getInitialPayload',
      );
      if (raw == null) return null;
      final payload = SharePayload.fromMap(raw);
      return payload.isValid ? payload : null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Registers the handler for shares delivered after startup.
  void attach() {
    if (_attached) return;
    _attached = true;
    _channel.setMethodCallHandler(_onMethodCall);
  }

  Future<void> _onMethodCall(MethodCall call) async {
    if (call.method != 'receiveShare') return;
    final args = call.arguments;
    if (args is! Map) return;
    final payload = SharePayload.fromMap(Map<String, dynamic>.from(args));
    if (payload.isValid) _controller.add(payload);
  }

  Future<void> dispose() => _controller.close();
}

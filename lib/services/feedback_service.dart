import 'package:flutter/services.dart';

/// เรียกใช้เสียงบี๊บ (ToneGenerator) และระบบสั่น (Vibrator) แบบ Native ของ Android
class FeedbackService {
  static const _channel = MethodChannel('com.joyboy.traceflow/feedback');

  static Future<void> ok({required bool sound}) async {
    try {
      await _channel.invokeMethod('ok', {'sound': sound});
    } catch (_) {
      await HapticFeedback.mediumImpact();
    }
  }

  static Future<void> trayFull({required bool sound}) async {
    try {
      await _channel.invokeMethod('tray_full', {'sound': sound});
    } catch (_) {
      await HapticFeedback.heavyImpact();
    }
  }

  static Future<void> error({required bool sound}) async {
    try {
      await _channel.invokeMethod('error', {'sound': sound});
    } catch (_) {
      await HapticFeedback.vibrate();
    }
  }
}

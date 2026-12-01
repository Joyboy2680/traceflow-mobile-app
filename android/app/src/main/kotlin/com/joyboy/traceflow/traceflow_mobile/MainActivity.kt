package com.joyboy.traceflow.traceflow_mobile

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.joyboy.traceflow/feedback"
    private var toneGenerator: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                val sound = call.argument<Boolean>("sound") ?: true
                when (call.method) {
                    "ok" -> {
                        if (sound) playTone(ToneGenerator.TONE_PROP_BEEP, 110)
                        vibratePattern(longArrayOf(0, 60))
                        result.success(true)
                    }
                    "tray_full" -> {
                        if (sound) playTone(ToneGenerator.TONE_PROP_BEEP2, 220)
                        vibratePattern(longArrayOf(0, 65, 45, 65, 45, 150))
                        result.success(true)
                    }
                    "error" -> {
                        if (sound) playTone(ToneGenerator.TONE_PROP_NACK, 240)
                        vibratePattern(longArrayOf(0, 110, 60, 110))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun playTone(tone: Int, durationMs: Int) {
        try {
            if (toneGenerator == null) {
                toneGenerator = ToneGenerator(AudioManager.STREAM_MUSIC, 100)
            }
            toneGenerator?.startTone(tone, durationMs)
        } catch (_: Exception) {
        }
    }

    private fun vibratePattern(pattern: LongArray) {
        try {
            val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val mgr = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                mgr?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            if (vibrator == null || !vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (pattern.size == 2) {
                    vibrator.vibrate(
                        VibrationEffect.createOneShot(pattern[1], VibrationEffect.DEFAULT_AMPLITUDE)
                    )
                } else {
                    vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
                }
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, -1)
            }
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        toneGenerator?.release()
        toneGenerator = null
        super.onDestroy()
    }
}

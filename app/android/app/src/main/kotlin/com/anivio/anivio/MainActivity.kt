package com.anivio.anivio

import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.speech.SpeechRecognizer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The device's own answer to "can you recognise speech locally".
 *
 * It is no longer the gate. speech_to_text 7.5.0 checks this same value inside
 * its listen path and still creates the default recogniser when the check
 * fails, and EXTRA_PREFER_OFFLINE is only a hint, so this answer cannot prove
 * the audio stays on the device. The Dart side keeps the microphone closed on
 * Android and never reaches that code; the method stays for iOS parity and for
 * the day the Android path can fail closed at creation.
 */
class MainActivity : FlutterActivity() {
    private val channel = "anivio/voice"

    /**
     * The storage screen's usage card. StatFs on the data partition is the same
     * figure the system's own storage screen reports; no permission is needed.
     * availableBlocksLong is what apps can still use, so used = total - that.
     */
    private val storageChannel = "anivio/storage"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "onDeviceAvailable" -> {
                        val available = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                        result.success(available)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "usage" -> {
                        val stat = StatFs(Environment.getDataDirectory().absolutePath)
                        val total = stat.blockCountLong * stat.blockSizeLong
                        val free = stat.availableBlocksLong * stat.blockSizeLong
                        result.success(mapOf("total" to total, "free" to free))
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

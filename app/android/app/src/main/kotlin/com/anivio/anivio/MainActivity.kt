package com.anivio.anivio

import android.content.Intent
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

    /**
     * Full auth-return URI forwarding (anivio://login-callback?code=... for
     * Google, ...#access_token=... for email links). Flutter's built-in deep
     * linking delivers only the path on a cold start and MaterialApp turns a
     * warm link into a "/" route push, so the code/token never reached Dart
     * and the user silently landed back on signup (seen with Brave). The
     * manifest disables that handler; this channel is the one path in.
     */
    private val authLinkChannel = "anivio/auth_link"
    private var authLink: MethodChannel? = null
    private var initialAuthLink: String? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = intent.dataString ?: return
        if (link.startsWith("anivio://")) {
            authLink?.invokeMethod("onLink", link)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        initialAuthLink = intent?.dataString?.takeIf { it.startsWith("anivio://") }
        authLink = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, authLinkChannel)
        authLink?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    result.success(initialAuthLink)
                    initialAuthLink = null
                }
                else -> result.notImplemented()
            }
        }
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

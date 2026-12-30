package com.anivio.anivio

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.speech.SpeechRecognizer
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import java.io.File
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
    /**
     * External-player handoff (approved preview 2026-12-30): Dart
     * resolves the stream + Arabic subtitles and decides the player;
     * this side only reports which known players are installed and
     * fires the VIEW intent with the subtitle extra each player
     * understands (MX Player "subs" Uri array, VLC
     * "subtitles_location"). A missing player answers
     * "not_installed" so Dart shows the honest install prompt.
     */
    private val externalPlayerChannel = "anivio/external_player"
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, externalPlayerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installed" -> {
                        val packages = call.argument<List<String>>("packages")
                            ?: emptyList()
                        result.success(packages.filter { pkg ->
                            try {
                                packageManager.getPackageInfo(pkg, 0)
                                true
                            } catch (_: Exception) {
                                false
                            }
                        })
                    }
                    "open" -> openExternalPlayer(call.arguments as? Map<*, *>, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun fileUri(file: File): Uri =
        FileProvider.getUriForFile(this, "$packageName.fileprovider", file)

    private fun openExternalPlayer(
        args: Map<*, *>?,
        result: MethodChannel.Result,
    ) {
        if (args == null) {
            result.error("bad_args", "missing arguments", null)
            return
        }
        val pkg = args["package"] as? String
        val url = args["url"] as? String ?: ""
        val mime = args["mimeType"] as? String ?: "video/*"
        val title = args["title"] as? String
        val subtitleUrl = args["subtitleUrl"] as? String
        val subtitleSrt = args["subtitleSrt"] as? String
        val positionMs = (args["positionMs"] as? Number)?.toLong()
        // Flat name/value pairs for MX Player's `headers` extra:
        // gated file links (Referer/Cookie) 403 without them.
        val headers = (args["headers"] as? List<*>)
            ?.filterIsInstance<String>()?.toTypedArray()

        val data: Uri = if (url.startsWith("http://") || url.startsWith("https://")) {
            Uri.parse(url)
        } else {
            // Downloaded episode on disk: share it through the
            // FileProvider so the external player can read it.
            try {
                fileUri(File(url))
            } catch (_: Exception) {
                result.error("failed", "local file not shareable", null)
                return
            }
        }
        var subtitle: Uri? = subtitleUrl?.let { Uri.parse(it) }
        if (subtitle == null && !subtitleSrt.isNullOrEmpty()) {
            // Arabic that exists only as in-app content (addons /
            // speech-to-text): hand it over as a real .srt file.
            try {
                val dir = File(cacheDir, "external_subs").apply { mkdirs() }
                val file = File(dir, "arabic.srt")
                file.writeText(subtitleSrt)
                subtitle = fileUri(file)
            } catch (_: Exception) {
                subtitle = null
            }
        }

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(data, mime)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
            if (pkg != null) setPackage(pkg)
            if (title != null) putExtra("title", title)
            if (!headers.isNullOrEmpty() &&
                (pkg == null || pkg.startsWith("com.mxtech"))) {
                putExtra("headers", headers)
            }
            if (positionMs != null && positionMs > 0) {
                // MX Player reads an Int, VLC a Long; each ignores
                // the other's type, so send the one this player
                // understands (both for the system chooser).
                if (pkg == null || pkg.startsWith("com.mxtech")) {
                    putExtra("position", positionMs.toInt())
                }
                if (pkg == null || pkg == "org.videolan.vlc") {
                    putExtra("position", positionMs)
                }
            }
            if (subtitle != null) {
                if (pkg == null || pkg.startsWith("com.mxtech")) {
                    putExtra("subs", arrayOf(subtitle))
                }
                if (pkg == null || pkg == "org.videolan.vlc") {
                    putExtra("subtitles_location", subtitle.toString())
                }
            }
        }
        try {
            if (pkg == null) {
                startActivity(
                    Intent.createChooser(intent, title).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    },
                )
            } else {
                startActivity(intent)
            }
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.error("not_installed", "no activity for player", null)
        } catch (e: Exception) {
            result.error("failed", e.message, null)
        }
    }
}

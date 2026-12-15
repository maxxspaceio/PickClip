package com.weaveclip.weaveclip

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Forwards Android share intents (`ACTION_SEND`, text/plain and
/// text/uri-list) to the Dart [ShareBridge] over the `com.weaveclip/share`
/// method channel. Cold-start shares are returned via `getInitialPayload`;
/// warm-start shares are pushed with `receiveShare`.
class MainActivity : FlutterActivity() {
    private val channelName = "com.weaveclip/share"
    private var pendingPayload: Map<String, String?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialPayload" -> result.success(pendingPayload)
                else -> result.notImplemented()
            }
        }
        pendingPayload = extractPayload(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        pendingPayload = extractPayload(intent)
        val payload = pendingPayload ?: return
        val engine = flutterEngine ?: return
        MethodChannel(engine.dartExecutor.binaryMessenger, channelName)
            .invokeMethod("receiveShare", payload)
    }

    private fun extractPayload(intent: Intent?): Map<String, String?>? {
        intent ?: return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT) ?: return null
        val url = extractUrl(text) ?: return null
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val body = if (text == url) null else text
        return mapOf(
            "url" to url,
            "title" to subject,
            "text" to body,
        )
    }

    private fun extractUrl(text: String): String? {
        val match = Regex("""https?://[^\s<>"')\]]+""", RegexOption.IGNORE_CASE).find(text)
            ?: return null
        return match.value.trimEnd('.', ',', ';', ':', ')', ']', '}', '>')
    }
}

package ro.speosilex.speleoloc

import android.os.Build
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

/**
 * Keeps the app alive when the process that draws a WebView dies, and tells
 * Dart which view it was. The webview plugin has no hook for this, but does
 * hand out its native views.
 *
 * `install` puts the guard on the view with the given identifier and answers
 * whether it is guarded. The plugin replaces the view's client whenever it is
 * given a navigation delegate, and drops the guard with it, so `install` is
 * called again after each one. Android reports a dead renderer to every view
 * that shares it, and one view that does not handle it is enough to end the
 * app: no view may be left without the guard.
 */
class WebViewCrashGuard : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var binding: FlutterPlugin.FlutterPluginBinding? = null
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        this.binding = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "install" -> result.success(install((call.arguments as Number).toLong()))
            else -> result.notImplemented()
        }
    }

    private fun install(identifier: Long): Boolean {
        // Before Android 8 the present client cannot be read, and the
        // renderer runs inside the app's own process anyway.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val binding = binding ?: return false
        val view = WebViewFlutterAndroidExternalApi.getWebView(binding, identifier) ?: return false
        val present = view.webViewClient
        if (present !is CrashGuardWebViewClient) {
            view.webViewClient = CrashGuardWebViewClient(present) {
                channel?.invokeMethod("rendererGone", identifier)
            }
        }
        return true
    }

    companion object {
        const val CHANNEL = "speleoloc/webview_crash_guard"
    }
}

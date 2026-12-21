package com.example.webwrap

import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.webwrap/native_click"
    private var lastOkTime = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "sendKey") {
                    val keyCode = call.argument<Int>("keyCode") ?: 0
                    val ok = dispatchKeyToWebView(keyCode)
                    result.success(ok)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun dispatchKeyToWebView(keyCode: Int): Boolean {
        val now = System.currentTimeMillis()

        val isOkKey = keyCode == KeyEvent.KEYCODE_DPAD_CENTER ||
                keyCode == KeyEvent.KEYCODE_ENTER ||
                keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER

        if (isOkKey) {
            if (now - lastOkTime < 250L) return true
            lastOkTime = now
        }

        val webView = findWebView(window.decorView) ?: return false
        val down = KeyEvent(KeyEvent.ACTION_DOWN, keyCode)
        webView.dispatchKeyEvent(down)

        // OK/Enter: JANGAN kirim ACTION_UP agar Chromium tidak menambah synthetic click (2x)
        if (!isOkKey) {
            Handler(Looper.getMainLooper()).postDelayed({
                val up = KeyEvent(KeyEvent.ACTION_UP, keyCode)
                webView.dispatchKeyEvent(up)
            }, 35)
        }

        return true
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val res = findWebView(view.getChildAt(i))
                if (res != null) return res
            }
        }
        return null
    }
}

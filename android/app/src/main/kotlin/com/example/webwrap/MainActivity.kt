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
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result ->
            if (call.method == "sendKey") {
                val keyCode = call.argument<Int>("keyCode") ?: 0
                val ok = dispatchKeyToWebView(keyCode)
                result.success(ok)
            } else {
                result.notImplemented()
            }
        }
    }

    // Tangkap Back/Escape fisik di sini agar tidak pernah jatuh ke WebView langsung
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val kc = event.keyCode
        if (kc == KeyEvent.KEYCODE_BACK || kc == KeyEvent.KEYCODE_ESCAPE) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                channel?.invokeMethod("onBackPressed", null)
            }
            return true
        }
        return super.dispatchKeyEvent(event)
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
        val mappedCode = if (isOkKey) KeyEvent.KEYCODE_ENTER else keyCode

        val down = KeyEvent(KeyEvent.ACTION_DOWN, mappedCode)
        val up = KeyEvent(KeyEvent.ACTION_UP, mappedCode)

        // Jangan memanggil webView.requestFocus() agar fokus Flutter tidak direbut
        webView.dispatchKeyEvent(down)
        Handler(Looper.getMainLooper()).postDelayed({
            webView.dispatchKeyEvent(up)
        }, 45)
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

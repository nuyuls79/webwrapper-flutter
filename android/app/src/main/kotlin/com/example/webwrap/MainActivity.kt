package com.example.webwrap

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.webwrap/native_click"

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
        val webView = findWebView(window.decorView)
        val downTime = SystemClock.uptimeMillis()
        val down = KeyEvent(downTime, downTime, KeyEvent.ACTION_DOWN, keyCode)
        val up = KeyEvent(downTime, downTime + 40, KeyEvent.ACTION_UP, keyCode)

        if (webView != null) {
            webView.requestFocus()
            webView.dispatchKeyEvent(down)
            Handler(Looper.getMainLooper()).postDelayed({
                webView.dispatchKeyEvent(up)
            }, 35)
            return true
        }

        dispatchKeyEvent(down)
        Handler(Looper.getMainLooper()).postDelayed({
            dispatchKeyEvent(up)
        }, 35)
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

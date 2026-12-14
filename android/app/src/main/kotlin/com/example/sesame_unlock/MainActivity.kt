package com.example.sesame_unlock

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "sesame_unlock/launch_action"
        private const val SCHEME = "sesame-unlock"
        private const val METHOD_GET_INITIAL_ACTION = "getInitialAction"
        private const val METHOD_ON_ACTION = "onAction"
        private const val ARG_BOT = "bot"
        private const val ARG_LOCK = "lock"
    }

    private var channel: MethodChannel? = null
    private var pendingAction: String? = null
    private var dartReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // 再生成時は元の Intent を再処理しない（二重実行防止）。
        if (savedInstanceState == null) {
            pendingAction = takeAction(intent)
        } else {
            intent?.let { it.data = null }
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method == METHOD_GET_INITIAL_ACTION) {
                    dartReady = true
                    val action = pendingAction
                    pendingAction = null
                    result.success(action)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val action = takeAction(intent) ?: return
        if (dartReady) {
            channel?.invokeMethod(METHOD_ON_ACTION, action)
        } else {
            pendingAction = action
        }
    }

    private fun takeAction(intent: Intent?): String? {
        if (intent == null) return null
        val data = intent.data ?: return null
        // 同じ Intent が再配送されても二重実行しないよう data を一度だけ消費する。
        intent.data = null
        if (data.scheme != SCHEME) return null
        return when (data.host) {
            ARG_BOT -> ARG_BOT
            ARG_LOCK -> ARG_LOCK
            else -> null
        }
    }
}

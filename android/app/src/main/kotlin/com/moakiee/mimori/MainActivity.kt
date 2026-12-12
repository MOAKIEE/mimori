package com.moakiee.mimori

import com.ryanheise.audioservice.AudioServiceActivity
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "com.moakiee.mimori/privacy").setMethodCallHandler { call, result ->
            if (call.method == "setSecureScreen") {
                val flag = WindowManager.LayoutParams.FLAG_SECURE
                if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(messenger, "com.moakiee.mimori/subtitles",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            val bytes = call.arguments as? ByteArray
            if (bytes == null || call.method != "decode") {
                result.notImplemented()
            } else {
                result.success(SubtitleCharsets.decode(bytes))
            }
        }
    }
}

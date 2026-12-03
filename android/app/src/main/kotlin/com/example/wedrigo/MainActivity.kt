package com.example.wedrigo

import android.app.ActivityManager
import android.content.Context
import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Memory and free storage, for the offline assistant's capability check.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wedrigo/device").setMethodCallHandler { call, result ->
            if (call.method == "capacity") {
                val memory = ActivityManager.MemoryInfo()
                (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
                val storage = StatFs(filesDir.absolutePath)
                result.success(
                    mapOf(
                        "totalRam" to memory.totalMem,
                        "freeStorage" to storage.availableBytes,
                    )
                )
            } else {
                result.notImplemented()
            }
        }
    }
}

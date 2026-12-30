package com.karanarjuntechnologies.krishidukaan_sales

import android.content.Context
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app_install")
            .setMethodCallHandler { call, result ->
                try {
                    val marks = getSharedPreferences("app_install", Context.MODE_PRIVATE)
                    when (call.method) {
                        "read" -> result.success(readInstall())
                        "mark" -> result.success(marks.getString(call.argument<String>("user"), null))
                        "setMark" -> {
                            marks.edit()
                                .putString(call.argument<String>("user"), call.argument<String>("value"))
                                .apply()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("app_install", e.message, null)
                }
            }
    }

    private fun readInstall(): Map<String, Any> {
        val info = packageManager.getPackageInfo(packageName, 0)
        val build = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        val model = Build.MODEL.orEmpty()
        val maker = Build.MANUFACTURER.orEmpty().replaceFirstChar { it.uppercase() }
        return mapOf(
            "installId" to installId(),
            "version" to info.versionName.orEmpty(),
            "build" to build,
            "device" to if (model.startsWith(maker, ignoreCase = true)) model else "$maker $model".trim(),
            "os" to "Android ${Build.VERSION.RELEASE}",
        )
    }

    /**
     * A random id for this install, not a hardware id. It lives in the folder
     * Android never backs up, so restoring a backup on a new phone does not make
     * two phones look like one.
     */
    private fun installId(): String {
        val file = File(noBackupFilesDir, "install_id")
        val saved = if (file.exists()) file.readText().trim() else ""
        if (Regex("[0-9a-f-]{36}").matches(saved)) return saved
        return UUID.randomUUID().toString().also { file.writeText(it) }
    }
}

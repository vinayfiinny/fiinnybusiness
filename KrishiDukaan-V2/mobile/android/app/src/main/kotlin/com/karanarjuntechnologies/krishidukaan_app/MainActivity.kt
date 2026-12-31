package com.karanarjuntechnologies.krishidukaan_app

import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import com.razorpay.Checkout
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Edge-to-edge on every Android version, not just 15+ (where targeting
        // SDK 35 forces it) — the Play Console "edge-to-edge may not display
        // for all users" fix. Flutter's SafeArea/Scaffold already pad for the
        // system bars, so older devices now match what Android 15 users see.
        WindowCompat.enableEdgeToEdge(window)
        super.onCreate(savedInstanceState)
        // Warm up Razorpay's checkout (its WebView and scripts) in the
        // background at launch, as Razorpay recommends. Without it the first
        // tap on Pay loaded all of that from scratch, which is most of the
        // wait before the payment sheet appeared. Best effort — a failure here
        // only means the sheet loads the old, slower way.
        try {
            Checkout.preload(applicationContext)
        } catch (_: Throwable) {
        }
    }

    /** The installed build and phone model, for lib/core/services/install_info.dart. */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app_install")
            .setMethodCallHandler { call, result ->
                if (call.method != "read") {
                    result.notImplemented()
                } else {
                    try {
                        result.success(readInstall())
                    } catch (e: Exception) {
                        result.error("app_install", e.message, null)
                    }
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

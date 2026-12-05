package `in`.abhijithvijayan.opendash.companion

import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var bridge: AdbBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val b = AdbBridge(this, AdbEvents(messenger))
        bridge = b
        AdbHostApi.setUp(messenger, b)
        // Once Android stops showing the notification prompt (two refusals),
        // this app's notification settings are the only way to turn them on.
        MethodChannel(messenger, "opendash/settings").setMethodCallHandler { call, result ->
            if (call.method != "openNotificationSettings") return@setMethodCallHandler result.notImplemented()
            val opened = runCatching {
                startActivity(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }.isSuccess
            result.success(opened)
        }
    }

    override fun onDestroy() {
        bridge?.disconnect()
        super.onDestroy()
    }
}

package `in`.abhijithvijayan.opendash.companion

import android.app.Application
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding
import opendash.companion.enginehook.EngineHookPlugin
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/// Sets the adb bridge up on every Flutter engine: the app's own, and the one
/// WorkManager starts for the background check, which sends to the scooter
/// too. Each engine gets its own bridge and its own connection.
class CompanionApplication : Application() {
    private val bridges = ConcurrentHashMap<FlutterPluginBinding, AdbBridge>()
    private val lives = ConcurrentHashMap<FlutterPluginBinding, LiveBridge>()

    override fun onCreate() {
        super.onCreate()
        // Copies handed to the installer or a share target. Both have their
        // own copy by the time this process starts again.
        for (dir in listOf("downloads", "reports")) runCatching { File(cacheDir, dir).deleteRecursively() }
        EngineHookPlugin.setListener(object : EngineHookPlugin.Listener {
            override fun attached(binding: FlutterPluginBinding) {
                val b = AdbBridge(binding.applicationContext, AdbEvents(binding.binaryMessenger))
                bridges[binding] = b
                AdbHostApi.setUp(binding.binaryMessenger, b)
                lives[binding] = LiveBridge(binding.textureRegistry, LiveEvents(binding.binaryMessenger), b::connection).also {
                    LiveHostApi.setUp(binding.binaryMessenger, it)
                }
            }

            override fun detached(binding: FlutterPluginBinding) {
                AdbHostApi.setUp(binding.binaryMessenger, null)
                LiveHostApi.setUp(binding.binaryMessenger, null)
                lives.remove(binding)?.stop()
                bridges.remove(binding)?.disconnect()
            }
        })
    }
}

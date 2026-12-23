package it.wonderflix.tv

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel
import it.wonderflix.tv.player.PlayerRegistry
import it.wonderflix.tv.player.PlayerViewFactory
import java.io.File

class MainActivity : FlutterActivity() {
    // Inizializzazione lazy: FlutterActivity.onCreate invoca configureFlutterEngine prima di ritornare.
    private val hooks by lazy { FlavorHooks(this) }
    private var players: PlayerRegistry? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        hooks.onCreate(intent)
    }

    // Sulle TV non Amazon si disegna con Skia. Su una iFFALCON 43U65A (TCL, probabile Realtek
    // RTD2875P con GPU PowerVR BXE-4-32) l'app si chiudeva all'arrivo delle locandine. Causa
    // probabile, senza logcat: Impeller, che su quella piattaforma disegna male sia con Vulkan sia
    // con OpenGL ES (https://github.com/flutter/flutter/issues/189767, commenti compresi). Da
    // Flutter 3.47.3 lì usa già OpenGL ES, e in release `ImpellerBackend` è ignorato: resta Skia.
    // I dispositivi Amazon, su cui l'app è provata, tengono il renderer scelto da Flutter.
    override fun getFlutterShellArgs(): FlutterShellArgs =
        super.getFlutterShellArgs().apply {
            if (BuildConfig.IS_TV && !Build.MANUFACTURER.equals("Amazon", ignoreCase = true)) {
                add(FlutterShellArgs.ARG_DISABLE_IMPELLER)
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val registry = PlayerRegistry(this, flutterEngine.dartExecutor.binaryMessenger)
        players = registry
        flutterEngine.platformViewsController.registry
            .registerViewFactory("wonderflix/player_view", PlayerViewFactory(registry))
        // Nome e tipo dispositivo per l'elenco dispositivi di Jellyfin.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wonderflix/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "name" -> result.success(
                        mapOf(
                            "settingsName" to deviceSettingsName(),
                            "model" to deviceModel(),
                        ),
                    )
                    "isTv" -> result.success(BuildConfig.IS_TV)
                    "installApk" -> try {
                        result.success(installApk(File(call.argument<String>("path")!!)))
                    } catch (e: Exception) {
                        result.error("install_failed", e.toString(), null)
                    }
                    else -> result.notImplemented()
                }
            }
        hooks.configureFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        hooks.onNewIntent(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (!hooks.onRequestPermissionsResult(requestCode, permissions, grantResults)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    private fun deviceSettingsName(): String? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
            Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
        } else {
            Settings.Global.getString(contentResolver, "device_name")
        }

    private fun deviceModel(): String {
        val manufacturer = (Build.MANUFACTURER ?: "").trim()
        val model = (Build.MODEL ?: "").trim()
        if (manufacturer.isEmpty() || model.startsWith(manufacturer, ignoreCase = true)) {
            return model
        }
        return "$manufacturer $model".trim()
    }

    // Aggiornamento (features/update): "needsPermission" apre le impostazioni del permesso e
    // non avvia nulla; l'utente torna e preme di nuovo Aggiorna.
    private fun installApk(apk: File): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            try {
                startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
                )
            } catch (e: ActivityNotFoundException) {
                // Fire OS vecchi: niente pagina per singola app.
                try {
                    startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                } catch (e: ActivityNotFoundException) {
                    // Nessuna delle due: l'app mostra comunque come fare.
                }
            }
            return "needsPermission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        return "started"
    }

    // Home durante un film: niente audio, download e punto di ripresa che avanzano in background.
    override fun onStop() {
        players?.pauseAll()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        players?.disposeAll()
        players = null
        hooks.cleanUpFlutterEngine()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

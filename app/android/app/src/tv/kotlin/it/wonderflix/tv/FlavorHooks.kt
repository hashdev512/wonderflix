package it.wonderflix.tv

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine

/** Hook specifici del flavor TV (nessuna operazione aggiuntiva rispetto a MainActivity). */
class FlavorHooks(private val activity: Activity) {
    fun onCreate(intent: Intent?) {}

    fun configureFlutterEngine(flutterEngine: FlutterEngine) {}

    fun onNewIntent(intent: Intent) {}

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean = false

    fun cleanUpFlutterEngine() {}
}

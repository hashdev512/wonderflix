package it.wonderflix.tv

import android.app.Activity
import android.content.Intent
import android.media.AudioManager
import io.flutter.embedding.engine.FlutterEngine

/** Hook specifici del flavor mobile (T15 collega MediaSession, notifiche e push FCM). */
class FlavorHooks(private val activity: Activity) {
    fun onCreate(intent: Intent?) {
        activity.volumeControlStream = AudioManager.STREAM_MUSIC
    }

    fun configureFlutterEngine(flutterEngine: FlutterEngine) {}

    fun onNewIntent(intent: Intent) {}

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean = false

    fun cleanUpFlutterEngine() {}
}

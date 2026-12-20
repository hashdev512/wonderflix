package it.wonderflix.tv

import android.app.Activity
import android.content.Intent
import android.media.AudioManager
import androidx.core.view.WindowCompat
import io.flutter.embedding.engine.FlutterEngine
import it.wonderflix.tv.media.AndroidMediaSessionBridge
import it.wonderflix.tv.notifications.AndroidNotificationBridge
import it.wonderflix.tv.push.FcmPushBridge

/** Hook specifici del flavor mobile: MediaSession, notifiche, edge-to-edge e push FCM. */
class FlavorHooks(private val activity: Activity) {
    private var mediaSessionBridge: AndroidMediaSessionBridge? = null
    private var notificationBridge: AndroidNotificationBridge? = null
    private var fcmBridge: FcmPushBridge? = null
    private var pendingInitialIntent: Intent? = null

    fun onCreate(intent: Intent?) {
        activity.volumeControlStream = AudioManager.STREAM_MUSIC
        WindowCompat.setDecorFitsSystemWindows(activity.window, false)
        // FlutterActivity.onCreate puo' invocare configureFlutterEngine prima di arrivare qui.
        val bridge = notificationBridge
        if (bridge != null) {
            bridge.captureInitialIntent(intent)
        } else {
            pendingInitialIntent = intent
        }
    }

    fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        cleanUpFlutterEngine()
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        mediaSessionBridge = AndroidMediaSessionBridge(activity, messenger)
        val notifications = AndroidNotificationBridge(activity, messenger)
        notifications.captureInitialIntent(pendingInitialIntent ?: activity.intent)
        pendingInitialIntent = null
        notificationBridge = notifications
        fcmBridge = FcmPushBridge(activity, messenger)
    }

    fun onNewIntent(intent: Intent) {
        val bridge = notificationBridge
        if (bridge != null) {
            bridge.onNewIntent(intent)
        } else {
            pendingInitialIntent = intent
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean = fcmBridge?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true

    fun cleanUpFlutterEngine() {
        mediaSessionBridge?.dispose()
        mediaSessionBridge = null
        notificationBridge?.dispose()
        notificationBridge = null
        fcmBridge?.dispose()
        fcmBridge = null
    }
}

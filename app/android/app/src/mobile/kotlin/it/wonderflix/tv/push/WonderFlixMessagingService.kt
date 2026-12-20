package it.wonderflix.tv.push

import android.content.Context
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import it.wonderflix.tv.notifications.AndroidNotifier

/** Receives FCM HTTP v1 data-only notifications and tracks registration token rotations. */
class WonderFlixMessagingService : FirebaseMessagingService() {

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data = remoteMessage.data
        val title = data["title"]
        val body = data["body"]
        if (title.isNullOrBlank() || body.isNullOrBlank()) return
        val route = data["route"]?.takeIf { it.isNotBlank() }
        val tag = data["tag"]?.takeIf { it.isNotBlank() }
        AndroidNotifier.show(applicationContext, title, body, route, tag)
    }

    override fun onNewToken(token: String) {
        synchronized(FcmPushBridge.prefsLock) {
            getSharedPreferences(FcmPushBridge.PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(FcmPushBridge.KEY_PENDING_TOKEN, token)
                .apply()
        }
        FcmPushBridge.notifyNewToken(token)
    }
}

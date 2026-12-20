package it.wonderflix.tv.push

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges FCM registration, API 33+ notification permission, and token rotation events
 * over `wonderflix/push` and `wonderflix/push/tokens`.
 *
 * Degrades cleanly to `"unsupported"` when `google-services.json` or Google Play Services
 * is absent. Never logs registration tokens.
 */
class FcmPushBridge(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val methodChannel = MethodChannel(messenger, CHANNEL_METHODS)
    private val tokenChannel = EventChannel(messenger, CHANNEL_TOKENS)
    private val prefs = activity.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private var mySink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var disposed = false

    init {
        methodChannel.setMethodCallHandler(this)
        tokenChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        mySink = events
        activeSink = events
    }

    override fun onCancel(arguments: Any?) {
        if (mySink != null && activeSink === mySink) {
            activeSink = null
        }
        mySink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "availability" -> result.success(availability())
            "subscribe" -> subscribe(result)
            "deleteToken" -> deleteToken(result)
            "consumePendingToken" -> result.success(consumePendingToken())
            else -> result.notImplemented()
        }
    }

    /** Handles the result of the runtime `POST_NOTIFICATIONS` permission request on API 33+. */
    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQ_NOTIFICATIONS) return false
        val pending = pendingPermissionResult ?: return true
        pendingPermissionResult = null
        val granted = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            permissions.indexOf(Manifest.permission.POST_NOTIFICATIONS).let { idx ->
                idx >= 0 && idx < grantResults.size && grantResults[idx] == PackageManager.PERMISSION_GRANTED
            }
        if (granted) {
            fetchToken(pending)
        } else {
            pending.success(null)
        }
        return true
    }

    /** Releases platform channel handlers, owned event sink, and any waiting permission callback. */
    fun dispose() {
        disposed = true
        methodChannel.setMethodCallHandler(null)
        tokenChannel.setStreamHandler(null)
        if (mySink != null && activeSink === mySink) {
            activeSink = null
        }
        mySink = null
        pendingPermissionResult?.let { pending ->
            pendingPermissionResult = null
            pending.success(null)
        }
    }

    private fun isFirebaseAndPlayServicesAvailable(): Boolean = try {
        FirebaseApp.getApps(activity.applicationContext).isNotEmpty() &&
            GoogleApiAvailability.getInstance()
                .isGooglePlayServicesAvailable(activity) == ConnectionResult.SUCCESS
    } catch (_: Throwable) {
        false
    }

    private fun hasNotificationPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED

    private fun availability(): String {
        if (!isFirebaseAndPlayServicesAvailable()) return "unsupported"
        val hasToken = prefs.getBoolean(KEY_HAS_REGISTERED_TOKEN, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotificationPermission()) {
            val asked = prefs.getBoolean(KEY_ASKED_PERMISSION, false)
            val rationale = ActivityCompat.shouldShowRequestPermissionRationale(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            )
            return if (asked && !rationale) "denied" else "ready"
        }
        return if (hasToken) "active" else "ready"
    }

    private fun subscribe(result: MethodChannel.Result) {
        if (!isFirebaseAndPlayServicesAvailable()) {
            result.success(null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotificationPermission()) {
            pendingPermissionResult?.let { previous ->
                pendingPermissionResult = null
                previous.success(null)
            }
            pendingPermissionResult = result
            prefs.edit().putBoolean(KEY_ASKED_PERMISSION, true).apply()
            ActivityCompat.requestPermissions(
                activity,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_NOTIFICATIONS,
            )
            return
        }
        fetchToken(result)
    }

    private fun fetchToken(result: MethodChannel.Result) {
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                if (disposed) return@addOnCompleteListener
                if (!task.isSuccessful) {
                    result.error("fcm_token_failed", task.exception?.message ?: "unknown", null)
                    return@addOnCompleteListener
                }
                val token = task.result
                if (token.isNullOrBlank()) {
                    result.error("fcm_token_failed", "empty_token", null)
                    return@addOnCompleteListener
                }
                synchronized(prefsLock) {
                    prefs.edit()
                        .putBoolean(KEY_HAS_REGISTERED_TOKEN, true)
                        .remove(KEY_PENDING_TOKEN)
                        .apply()
                }
                result.success(token)
            }
        } catch (e: Throwable) {
            if (!disposed) {
                result.error("fcm_token_failed", e.message ?: "unknown", null)
            }
        }
    }

    private fun deleteToken(result: MethodChannel.Result) {
        synchronized(prefsLock) {
            prefs.edit()
                .remove(KEY_PENDING_TOKEN)
                .remove(KEY_HAS_REGISTERED_TOKEN)
                .apply()
        }
        if (!isFirebaseAndPlayServicesAvailable()) {
            result.success(null)
            return
        }
        try {
            FirebaseMessaging.getInstance().deleteToken().addOnCompleteListener { task ->
                if (!task.isSuccessful) {
                    Log.w(TAG, "FCM deleteToken failed: ${task.exception?.javaClass?.simpleName ?: "unknown"}")
                }
                if (!disposed) {
                    result.success(null)
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "FCM deleteToken unavailable: ${e.javaClass.simpleName}")
            result.success(null)
        }
    }

    private fun consumePendingToken(): String? = synchronized(prefsLock) {
        val token = prefs.getString(KEY_PENDING_TOKEN, null)
        if (token != null) {
            prefs.edit().remove(KEY_PENDING_TOKEN).apply()
        }
        token?.takeIf { it.isNotBlank() }
    }

    companion object {
        internal const val PREFS_NAME = "wonderflix_fcm_prefs"
        internal const val KEY_PENDING_TOKEN = "pending_token"
        private const val KEY_HAS_REGISTERED_TOKEN = "has_registered_token"
        private const val KEY_ASKED_PERMISSION = "asked_notification_permission"
        private const val CHANNEL_METHODS = "wonderflix/push"
        private const val CHANNEL_TOKENS = "wonderflix/push/tokens"
        private const val REQ_NOTIFICATIONS = 9421
        private const val TAG = "FcmPushBridge"

        internal val prefsLock = Any()
        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var activeSink: EventChannel.EventSink? = null

        /** Forwards a rotated FCM token to the active Flutter listener on the main looper. */
        fun notifyNewToken(token: String) {
            mainHandler.post {
                activeSink?.success(token)
            }
        }
    }
}

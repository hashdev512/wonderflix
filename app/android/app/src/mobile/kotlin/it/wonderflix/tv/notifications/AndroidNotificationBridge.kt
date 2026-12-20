package it.wonderflix.tv.notifications

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Flutter bridge for foreground notifications and cold/warm-start notification tap routes. */
class AndroidNotificationBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingInitialRoute: String? = null
    private var pendingTapRoute: String? = null
    private var sink: EventChannel.EventSink? = null
    private var disposed = false

    init {
        methodChannel.setMethodCallHandler(::onMethodCall)
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events
                val pending = pendingTapRoute ?: return
                pendingTapRoute = null
                mainHandler.post {
                    if (disposed) return@post
                    if (sink === events) {
                        events.success(pending)
                    } else if (pendingTapRoute == null) {
                        pendingTapRoute = pending
                    }
                }
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
    }

    /** Captures a cold-start notification route so Dart retrieves it via consumeInitialRoute. */
    fun captureInitialIntent(intent: Intent?) {
        val route = extractAndClearRoute(intent) ?: return
        pendingInitialRoute = route
    }

    /** Routes a warm-start notification tap immediately to Flutter or buffers it until listen. */
    fun onNewIntent(intent: Intent) {
        val route = extractAndClearRoute(intent) ?: return
        mainHandler.post {
            if (disposed) return@post
            val activeSink = sink
            if (activeSink != null) {
                activeSink.success(route)
            } else {
                pendingTapRoute = route
            }
        }
    }

    fun dispose() {
        disposed = true
        mainHandler.removeCallbacksAndMessages(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        sink = null
        pendingInitialRoute = null
        pendingTapRoute = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "showNotification" -> {
                val title = call.argument<String>("title")
                val body = call.argument<String>("body")
                val route = call.argument<String>("route")
                val tag = call.argument<String>("tag")
                if (!title.isNullOrBlank() && !body.isNullOrBlank()) {
                    AndroidNotifier.show(activity, title, body, route, tag)
                }
                result.success(null)
            }
            "consumeInitialRoute" -> {
                val route = pendingInitialRoute
                pendingInitialRoute = null
                result.success(route)
            }
            else -> result.notImplemented()
        }
    }

    private fun extractAndClearRoute(intent: Intent?): String? {
        if (intent == null || !intent.hasExtra(AndroidNotifier.EXTRA_ROUTE)) return null
        val raw = intent.getStringExtra(AndroidNotifier.EXTRA_ROUTE)
        intent.removeExtra(AndroidNotifier.EXTRA_ROUTE)
        return raw?.takeIf { it.isNotBlank() }
    }

    companion object {
        private const val METHOD_CHANNEL = "wonderflix/notifications"
        private const val EVENT_CHANNEL = "wonderflix/notifications/taps"
    }
}

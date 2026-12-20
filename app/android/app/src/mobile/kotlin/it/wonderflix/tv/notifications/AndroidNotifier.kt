package it.wonderflix.tv.notifications

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import it.wonderflix.tv.MainActivity
import it.wonderflix.tv.R

/** Unified Android notification poster shared by foreground inbox toasts and FCM pushes. */
object AndroidNotifier {
    const val CHANNEL_ID = "wonderflix_inbox"
    const val EXTRA_ROUTE = "wonderflix_route"
    const val FIXED_NOTIFICATION_ID = 2001

    private const val CHANNEL_NAME = "WonderFlix"
    private const val DEFAULT_ROUTE = "/inbox"
    private const val ACCENT_COLOR = 0xFFD4A64A.toInt()
    private const val MAX_RECENT_TAGS = 64
    private const val DEDUP_TTL_MS = 30_000L

    // Access-ordered LRU map guarded by synchronized(recentTags) to deduplicate
    // racing WebSocket foreground toasts and FCM data-only pushes by entry tag.
    private val recentTags = LinkedHashMap<String, Long>(MAX_RECENT_TAGS, 0.75f, true)

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        manager.createNotificationChannel(channel)
    }

    fun show(
        context: Context,
        title: String,
        body: String,
        route: String?,
        tag: String?,
    ) {
        if (title.isBlank() || body.isBlank()) return
        val appContext = context.applicationContext ?: context
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(appContext, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }

        val nonBlankTag = tag?.trim()?.takeIf { it.isNotEmpty() }
        val nowMs = SystemClock.elapsedRealtime()
        if (nonBlankTag != null && !recordShownTag(nonBlankTag, nowMs)) {
            return
        }

        ensureChannel(appContext)

        val effectiveTag = nonBlankTag ?: "$title|$body".hashCode().toString()
        val effectiveRoute = route?.trim()?.takeIf { it.isNotEmpty() } ?: DEFAULT_ROUTE

        val intent = Intent(appContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_ROUTE, effectiveRoute)
        }
        val pendingIntent = PendingIntent.getActivity(
            appContext,
            effectiveTag.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(appContext, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_wonderflix)
            .setColor(ACCENT_COLOR)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(appContext)
                .notify(effectiveTag, FIXED_NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            if (nonBlankTag != null) {
                removeShownTag(nonBlankTag, nowMs)
            }
        }
    }

    private fun recordShownTag(tag: String, nowMs: Long): Boolean {
        synchronized(recentTags) {
            val iterator = recentTags.entries.iterator()
            while (iterator.hasNext()) {
                if (nowMs - iterator.next().value >= DEDUP_TTL_MS) {
                    iterator.remove()
                }
            }
            val lastShownMs = recentTags[tag]
            if (lastShownMs != null && nowMs - lastShownMs < DEDUP_TTL_MS) {
                return false
            }
            recentTags[tag] = nowMs
            while (recentTags.size > MAX_RECENT_TAGS) {
                val eldest = recentTags.entries.iterator()
                if (!eldest.hasNext()) break
                eldest.next()
                eldest.remove()
            }
            return true
        }
    }

    private fun removeShownTag(tag: String, expectedTimestampMs: Long) {
        synchronized(recentTags) {
            if (recentTags[tag] == expectedTimestampMs) {
                recentTags.remove(tag)
            }
        }
    }
}

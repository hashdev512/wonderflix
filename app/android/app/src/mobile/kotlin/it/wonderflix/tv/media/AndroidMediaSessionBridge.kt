package it.wonderflix.tv.media

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.annotation.OptIn
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaStyleNotificationHelper
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import it.wonderflix.tv.MainActivity
import it.wonderflix.tv.R
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs

/**
 * Native Android bridge exposing a Media3 [MediaSession] and `MediaStyle` notification
 * over Flutter platform channels so lockscreen, notification, and headset media buttons
 * route back to Dart (preserving Watch Party sync).
 */
@OptIn(UnstableApi::class)
class AndroidMediaSessionBridge(
    activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val context: Context = activity.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, BUTTONS_CHANNEL)
    private val notificationManager = NotificationManagerCompat.from(context)
    private val artworkExecutor = Executors.newSingleThreadExecutor()
    private val artworkGeneration = AtomicInteger(0)

    @Volatile
    private var released = false
    private var eventSink: EventChannel.EventSink? = null

    private var active = false
    private var isPlaying = false
    private var nextEnabled = false
    private var previousEnabled = false
    private var currentTitle = ""
    private var currentSubtitle: String? = null
    private var currentArtworkUrl: String? = null
    private var artworkBitmap: Bitmap? = null
    private var artworkData: ByteArray? = null
    private var lastPositionMs = 0L
    private var lastPositionRealtimeMs = SystemClock.elapsedRealtime()
    private var currentDurationMs = 0L

    private val openAppPendingIntent: PendingIntent = PendingIntent.getActivity(
        context,
        REQUEST_CODE_OPEN_APP,
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        },
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private val positionSupplier = SimpleBasePlayer.PositionSupplier {
        currentEstimatedPositionMs()
    }

    private val player = SessionPlayer()
    private val mediaSession: MediaSession = MediaSession.Builder(context, player)
        .setId("wonderflix_mobile_${System.identityHashCode(this)}")
        .setSessionActivity(openAppPendingIntent)
        .build()

    init {
        ensureNotificationChannel()
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMetadata" -> {
                val title = call.argument<String>("title")
                if (title == null) {
                    result.error("invalid_args", "Missing required argument 'title'", null)
                    return
                }
                setMetadata(
                    title = title,
                    subtitle = call.argument<String>("subtitle"),
                    thumbnailUrl = call.argument<String>("thumbnailUrl"),
                )
                result.success(null)
            }
            "setPlaying" -> {
                setPlaying(call.argument<Boolean>("playing") ?: false)
                result.success(null)
            }
            "setTimeline" -> {
                setTimeline(
                    positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L,
                    durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L,
                )
                result.success(null)
            }
            "setNextEnabled" -> {
                setNextEnabled(call.argument<Boolean>("enabled") ?: false)
                result.success(null)
            }
            "setPreviousEnabled" -> {
                setPreviousEnabled(call.argument<Boolean>("enabled") ?: false)
                result.success(null)
            }
            "clear" -> {
                clear()
                result.success(null)
            }
            "dispose" -> {
                dispose()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun setMetadata(title: String, subtitle: String?, thumbnailUrl: String?) {
        if (released) return
        val normalizedSubtitle = subtitle?.takeIf { it.isNotBlank() }
        val normalizedUrl = thumbnailUrl?.takeIf { it.isNotBlank() }
        val wasActive = active

        active = true
        currentTitle = title
        currentSubtitle = normalizedSubtitle
        if (!wasActive) {
            lastPositionMs = 0L
            lastPositionRealtimeMs = SystemClock.elapsedRealtime()
            currentDurationMs = 0L
        }

        if (normalizedUrl != currentArtworkUrl) {
            val gen = artworkGeneration.incrementAndGet()
            currentArtworkUrl = normalizedUrl
            artworkBitmap = null
            artworkData = null
            if (normalizedUrl != null) {
                loadArtwork(normalizedUrl, gen)
            }
        }

        refreshPlayerAndNotification()
    }

    private fun setPlaying(playing: Boolean) {
        if (released) return
        if (isPlaying == playing) return
        // Freeze or resume extrapolation from the current estimated position.
        lastPositionMs = currentEstimatedPositionMs()
        lastPositionRealtimeMs = SystemClock.elapsedRealtime()
        isPlaying = playing
        refreshPlayerAndNotification()
    }

    private fun setTimeline(positionMs: Long, durationMs: Long) {
        if (released) return
        val clampedPosition = positionMs.coerceAtLeast(0L)
        val normalizedDuration = if (durationMs > 0L) durationMs else 0L
        val estimatedBefore = currentEstimatedPositionMs()
        val durationChanged = normalizedDuration != currentDurationMs
        val positionJumped = if (isPlaying) {
            abs(clampedPosition - estimatedBefore) > SEEK_INVALIDATE_THRESHOLD_MS
        } else {
            clampedPosition != lastPositionMs
        }

        lastPositionMs = clampedPosition
        lastPositionRealtimeMs = SystemClock.elapsedRealtime()
        currentDurationMs = normalizedDuration

        if (active && (durationChanged || positionJumped)) {
            invalidatePlayerState()
        }
    }

    private fun setNextEnabled(enabled: Boolean) {
        if (released || nextEnabled == enabled) return
        nextEnabled = enabled
        if (active) {
            invalidatePlayerState()
        }
    }

    private fun setPreviousEnabled(enabled: Boolean) {
        if (released || previousEnabled == enabled) return
        previousEnabled = enabled
        if (active) {
            invalidatePlayerState()
        }
    }

    private fun clear() {
        if (released) return
        artworkGeneration.incrementAndGet()
        active = false
        isPlaying = false
        nextEnabled = false
        previousEnabled = false
        currentTitle = ""
        currentSubtitle = null
        currentArtworkUrl = null
        artworkBitmap = null
        artworkData = null
        lastPositionMs = 0L
        lastPositionRealtimeMs = SystemClock.elapsedRealtime()
        currentDurationMs = 0L
        invalidatePlayerState()
        cancelNotification()
    }

    fun dispose() {
        if (released) return
        released = true
        artworkGeneration.incrementAndGet()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        mainHandler.removeCallbacksAndMessages(null)
        artworkExecutor.shutdownNow()
        active = false
        isPlaying = false
        artworkBitmap = null
        artworkData = null
        cancelNotification()
        try {
            mediaSession.release()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to release MediaSession: ${e.message}")
        }
        try {
            player.release()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to release SimpleBasePlayer: ${e.message}")
        }
    }

    private fun currentEstimatedPositionMs(): Long {
        if (!active) return 0L
        val base = lastPositionMs.coerceAtLeast(0L)
        val estimated = if (isPlaying) {
            val elapsed = (SystemClock.elapsedRealtime() - lastPositionRealtimeMs).coerceAtLeast(0L)
            base + elapsed
        } else {
            base
        }
        return if (currentDurationMs > 0L) {
            estimated.coerceAtMost(currentDurationMs)
        } else {
            estimated
        }
    }

    private fun refreshPlayerAndNotification() {
        if (released) return
        invalidatePlayerState()
        if (active) {
            postNotification()
        } else {
            cancelNotification()
        }
    }

    private fun invalidatePlayerState() {
        if (released) return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            player.notifyStateChanged()
        } else {
            mainHandler.post {
                if (!released) {
                    player.notifyStateChanged()
                }
            }
        }
    }

    private fun buildMediaMetadata(): MediaMetadata {
        val builder = MediaMetadata.Builder()
            .setTitle(currentTitle)
        currentSubtitle?.let { subtitle ->
            builder.setArtist(subtitle)
            builder.setSubtitle(subtitle)
        }
        artworkData?.let { bytes ->
            builder.setArtworkData(bytes, MediaMetadata.PICTURE_TYPE_FRONT_COVER)
        }
        return builder.build()
    }

    private fun buildPlayerState(): SimpleBasePlayer.State {
        val commandsBuilder = Player.Commands.Builder()
            .addAll(
                Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
                Player.COMMAND_GET_TIMELINE,
                Player.COMMAND_GET_METADATA,
            )

        if (!active) {
            return SimpleBasePlayer.State.Builder()
                .setAvailableCommands(commandsBuilder.build())
                .setPlaylist(emptyList())
                .setCurrentMediaItemIndex(C.INDEX_UNSET)
                .setPlaybackState(Player.STATE_IDLE)
                .setPlayWhenReady(false, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setContentPositionMs(SimpleBasePlayer.PositionSupplier.getConstant(0L))
                .build()
        }

        commandsBuilder.addAll(Player.COMMAND_PLAY_PAUSE, Player.COMMAND_STOP)
        if (nextEnabled) {
            commandsBuilder.add(Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM)
            commandsBuilder.add(Player.COMMAND_SEEK_TO_NEXT)
        }
        if (previousEnabled) {
            commandsBuilder.add(Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM)
            commandsBuilder.add(Player.COMMAND_SEEK_TO_PREVIOUS)
        }

        val metadata = buildMediaMetadata()
        val mediaItem = MediaItem.Builder()
            .setMediaId(MEDIA_ID)
            .setMediaMetadata(metadata)
            .build()
        val durationUs = if (currentDurationMs > 0L) {
            currentDurationMs * 1_000L
        } else {
            C.TIME_UNSET
        }
        val itemData = SimpleBasePlayer.MediaItemData.Builder(MEDIA_ID)
            .setMediaItem(mediaItem)
            .setMediaMetadata(metadata)
            .setDurationUs(durationUs)
            .setIsSeekable(false)
            .build()

        return SimpleBasePlayer.State.Builder()
            .setAvailableCommands(commandsBuilder.build())
            .setPlaylist(listOf(itemData))
            .setPlaylistMetadata(metadata)
            .setCurrentMediaItemIndex(0)
            .setPlaybackState(Player.STATE_READY)
            .setPlayWhenReady(isPlaying, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
            .setContentPositionMs(positionSupplier)
            .build()
    }

    private fun emitButton(button: String) {
        if (released) return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            eventSink?.success(button)
        } else {
            mainHandler.post {
                if (!released) {
                    eventSink?.success(button)
                }
            }
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun postNotification() {
        if (released || !active) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        if (!notificationManager.areNotificationsEnabled()) return

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setStyle(MediaStyleNotificationHelper.MediaStyle(mediaSession))
            .setSmallIcon(R.drawable.ic_stat_wonderflix)
            .setColor(ACCENT_COLOR)
            .setContentTitle(currentTitle)
            .setContentText(currentSubtitle)
            .setLargeIcon(artworkBitmap)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(isPlaying)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(openAppPendingIntent)
            .build()

        try {
            notificationManager.notify(NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            Log.w(TAG, "Notification permission revoked while posting: ${e.message}")
        }
    }

    private fun cancelNotification() {
        try {
            notificationManager.cancel(NOTIFICATION_ID)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to cancel media notification: ${e.message}")
        }
    }

    private fun loadArtwork(url: String, generation: Int) {
        if (released || artworkExecutor.isShutdown) return
        try {
            artworkExecutor.execute {
                if (released || artworkGeneration.get() != generation) return@execute
                val bytes = downloadBytes(url) ?: return@execute
                if (released || artworkGeneration.get() != generation) return@execute
                val bitmap = decodeDownscaled(bytes, MAX_ARTWORK_PX) ?: return@execute
                if (released || artworkGeneration.get() != generation) {
                    bitmap.recycle()
                    return@execute
                }
                val compressed = compressArtwork(bitmap)
                mainHandler.post {
                    if (released || artworkGeneration.get() != generation || !active) {
                        bitmap.recycle()
                        return@post
                    }
                    artworkBitmap = bitmap
                    artworkData = compressed
                    refreshPlayerAndNotification()
                }
            }
        } catch (_: RejectedExecutionException) {
            // Executor was shut down during dispose().
        }
    }

    private fun downloadBytes(rawUrl: String): ByteArray? {
        val parsed = try {
            URL(rawUrl)
        } catch (_: Exception) {
            return null
        }
        val protocol = parsed.protocol.lowercase()
        if (protocol != "http" && protocol != "https") return null

        var connection: HttpURLConnection? = null
        return try {
            connection = (parsed.openConnection() as? HttpURLConnection) ?: return null
            connection.connectTimeout = ARTWORK_TIMEOUT_MS
            connection.readTimeout = ARTWORK_TIMEOUT_MS
            connection.instanceFollowRedirects = true
            connection.requestMethod = "GET"
            connection.connect()

            if (connection.responseCode !in 200..299) return null
            val contentLength = connection.getHeaderField("Content-Length")?.toLongOrNull() ?: -1L
            if (contentLength > MAX_DOWNLOAD_BYTES) return null

            connection.inputStream.use { readBounded(it, MAX_DOWNLOAD_BYTES) }
        } catch (e: Exception) {
            Log.w(TAG, "Artwork download failed: ${e.javaClass.simpleName}")
            null
        } finally {
            connection?.disconnect()
        }
    }

    private fun readBounded(stream: InputStream, maxBytes: Int): ByteArray? {
        val buffer = ByteArray(8 * 1024)
        val out = ByteArrayOutputStream()
        var total = 0
        while (true) {
            val count = stream.read(buffer)
            if (count == -1) break
            total += count
            if (total > maxBytes) return null
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }

    private fun decodeDownscaled(raw: ByteArray, maxDimPx: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        val decodeOptions = BitmapFactory.Options().apply {
            inSampleSize = calculateInSampleSize(bounds.outWidth, bounds.outHeight, maxDimPx)
        }
        val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, decodeOptions) ?: return null
        if (decoded.width <= maxDimPx && decoded.height <= maxDimPx) {
            return decoded
        }

        val scale = maxDimPx.toFloat() / maxOf(decoded.width, decoded.height)
        val targetWidth = (decoded.width * scale).toInt().coerceAtLeast(1)
        val targetHeight = (decoded.height * scale).toInt().coerceAtLeast(1)
        val scaled = Bitmap.createScaledBitmap(decoded, targetWidth, targetHeight, true)
        if (scaled !== decoded) {
            decoded.recycle()
        }
        return scaled
    }

    private fun calculateInSampleSize(width: Int, height: Int, maxDimPx: Int): Int {
        var sampleSize = 1
        if (width > maxDimPx || height > maxDimPx) {
            val halfWidth = width / 2
            val halfHeight = height / 2
            while (halfWidth / sampleSize >= maxDimPx || halfHeight / sampleSize >= maxDimPx) {
                sampleSize *= 2
            }
        }
        return sampleSize.coerceAtLeast(1)
    }

    private fun compressArtwork(bitmap: Bitmap): ByteArray? {
        return try {
            val out = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out)) {
                return null
            }
            val bytes = out.toByteArray()
            if (bytes.size <= MAX_ARTWORK_BYTES) bytes else null
        } catch (e: Exception) {
            Log.w(TAG, "Artwork compression failed: ${e.javaClass.simpleName}")
            null
        }
    }

    private inner class SessionPlayer : SimpleBasePlayer(Looper.getMainLooper()) {

        fun notifyStateChanged() {
            invalidateState()
        }

        override fun getState(): State = buildPlayerState()

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            // Do not mutate isPlaying locally: Dart owns playback state for Watch Party sync
            // and reports the effective state back via setPlaying().
            emitButton(if (playWhenReady) "play" else "pause")
            return Futures.immediateVoidFuture()
        }

        override fun handleSeek(
            mediaItemIndex: Int,
            positionMs: Long,
            seekCommand: Int,
        ): ListenableFuture<*> {
            when (seekCommand) {
                Player.COMMAND_SEEK_TO_NEXT,
                Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
                -> emitButton("next")
                Player.COMMAND_SEEK_TO_PREVIOUS,
                Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
                -> emitButton("previous")
            }
            return Futures.immediateVoidFuture()
        }

        override fun handleStop(): ListenableFuture<*> {
            emitButton("stop")
            return Futures.immediateVoidFuture()
        }
    }

    private companion object {
        const val TAG = "AndroidMediaSession"
        const val METHOD_CHANNEL = "wonderflix/media_session"
        const val BUTTONS_CHANNEL = "wonderflix/media_session/buttons"
        const val CHANNEL_ID = "wonderflix_playback"
        const val CHANNEL_NAME = "WonderFlix Playback"
        const val NOTIFICATION_ID = 2002
        const val REQUEST_CODE_OPEN_APP = 2002
        const val MEDIA_ID = "wonderflix_current"
        val ACCENT_COLOR = 0xFFD4A64A.toInt()
        const val ARTWORK_TIMEOUT_MS = 5_000
        const val MAX_ARTWORK_PX = 512
        const val MAX_ARTWORK_BYTES = 256 * 1024
        const val MAX_DOWNLOAD_BYTES = 8 * 1024 * 1024
        const val JPEG_QUALITY = 85
        const val SEEK_INVALIDATE_THRESHOLD_MS = 1_500L
    }
}

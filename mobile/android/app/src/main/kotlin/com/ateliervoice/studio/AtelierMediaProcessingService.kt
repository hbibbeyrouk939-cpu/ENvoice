package com.ateliervoice.studio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Timeout-Safe Foreground Service for Offline DSP Export & Media3 MP4 Remuxing.
 *
 * Complies cleanly across Android 8-17:
 *   - API 35+ (Android 15-17): uses `mediaProcessing` and implements
 *     `onTimeout(startId, fgsType)` -> `stopSelf(startId)`.
 *   - API 34 (Android 14): uses `shortService` (zero extra permission) and
 *     implements `onTimeout(startId)` -> `stopSelf(startId)`.
 *   - API 26-33: standard foreground notification.
 */
class AtelierMediaProcessingService : Service() {

    companion object {
        const val CHANNEL_ID = "atelier_media_processing"
        const val NOTIFICATION_ID = 48291
        const val ACTION_START = "com.ateliervoice.studio.action.START_MEDIA_PROCESSING"
        const val ACTION_STOP = "com.ateliervoice.studio.action.STOP_MEDIA_PROCESSING"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"

        fun start(context: Context, title: String, text: String) {
            val intent = Intent(context, AtelierMediaProcessingService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
            }
            context.startForegroundService(intent)
        }

        fun stop(context: Context) {
            val intent = Intent(context, AtelierMediaProcessingService::class.java).apply {
                action = ACTION_STOP
            }
            context.stopService(intent)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        ensureNotificationChannel()
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "ENvoice"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "Processing 48 kHz studio audio..."

        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setOngoing(true)
            .build()

        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM -> {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING,
                )
            }
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE -> {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE,
                )
            }
            else -> {
                startForeground(NOTIFICATION_ID, notification)
            }
        }

        return START_NOT_STICKY
    }

    /** Android 14 (API 34) timeout callback for `shortService`. */
    override fun onTimeout(startId: Int) {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    /** Android 15+ (API 35-37) mandatory timeout callback for `mediaProcessing`. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    private fun ensureNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ENvoice Studio Processing",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Active audio export and lossless MP4 remuxing progress"
            }
            manager.createNotificationChannel(channel)
        }
    }
}

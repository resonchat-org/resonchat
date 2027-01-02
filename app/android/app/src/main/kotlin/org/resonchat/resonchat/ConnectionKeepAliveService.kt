package org.resonchat.resonchat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationChannelGroup
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * Foreground service for enabled accounts. The notification describes the
 * service itself, including during reconnection and sticky restarts.
 *
 * The persistent socket is owned by the Dart engine. This service keeps that
 * process eligible to remain resident; it does not pretend to restore an
 * XMPP session after Android has removed the whole process.
 *
 * Account status is pushed by the existing keepalive MethodChannel. A sticky
 * restart has no authoritative counts, so it falls back to neutral text
 * instead of showing the previous process's connected total.
 */
class ConnectionKeepAliveService : Service() {
    private var enabledAccounts: Int? = null
    private var connectedAccounts: Int? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        stopRequested = exiting
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_EXIT || exiting) {
            stopRequested = true
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            if (!exiting) {
                exiting = true
                MainActivity.exitFromNotification(applicationContext)
            }
            return START_NOT_STICKY
        }
        if (intent == null) {
            // START_STICKY does not replay the original extras. Never present
            // an earlier process's connected total as if it were still live.
            enabledAccounts = null
            connectedAccounts = null
        } else if (
            intent.hasExtra(EXTRA_ENABLED_ACCOUNTS) &&
                intent.hasExtra(EXTRA_CONNECTED_ACCOUNTS)
        ) {
            enabledAccounts = intent.getIntExtra(EXTRA_ENABLED_ACCOUNTS, 0)
            connectedAccounts = intent.getIntExtra(EXTRA_CONNECTED_ACCOUNTS, 0)
        }
        stopRequested = false
        ensureChannel()
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: IllegalStateException) {
            Log.w(TAG, "could not start foreground connection service", e)
            stopRequested = true
            stopSelf()
            return START_NOT_STICKY
        } catch (e: SecurityException) {
            Log.w(TAG, "missing foreground service permission", e)
            stopRequested = true
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        enabledAccounts = null
        connectedAccounts = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannelGroup(
            NotificationChannelGroup(
                CHANNEL_GROUP_ID,
                getString(R.string.connection_channel_group),
            ),
        )
        // Only a first-time channel gets IMPORTANCE_MIN. An existing channel
        // keeps the importance Android/user already saved instead of assuming
        // the system will silently lower it.
        val existing = manager.getNotificationChannel(CHANNEL_ID)
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.connection_channel),
            existing?.importance ?: NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = getString(R.string.connection_channel_description)
            setShowBadge(false)
            group = CHANNEL_GROUP_ID
        }
        manager.createNotificationChannel(channel)
    }

    private fun postNotification() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
        val pending = PendingIntent.getActivity(
            this,
            REQUEST_CODE_OPEN,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val enabled = enabledAccounts
        val connected = connectedAccounts
        val known = enabled != null && connected != null && enabled > 0
        val shownConnected = if (known) connected.coerceIn(0, enabled) else 0
        val text = if (known) {
            getString(R.string.connection_connected_accounts, shownConnected, enabled)
        } else {
            getString(R.string.connection_running)
        }
        val icon = when {
            !known -> R.drawable.ic_stat_message
            shownConnected >= enabled -> R.drawable.ic_link_24dp
            else -> R.drawable.ic_link_off_24dp
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(R.string.connection_title))
            .setContentText(text)
            .setSmallIcon(icon)
            .setContentIntent(pending)
            .setOngoing(true)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setWhen(0)
            .setLocalOnly(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder.addAction(
                R.drawable.ic_notifications_off_24dp,
                getString(R.string.connection_hide_notification),
                channelSettingsIntent(),
            )
        }
        val exit = PendingIntent.getService(
            this,
            REQUEST_CODE_EXIT,
            Intent(this, ConnectionKeepAliveService::class.java).setAction(ACTION_EXIT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        builder.addAction(
            NotificationCompat.Action.Builder(
                android.R.drawable.ic_lock_power_off,
                getString(R.string.connection_exit),
                exit,
            ).setAuthenticationRequired(true).build(),
        )
        return builder.build()
    }

    private fun channelSettingsIntent(): PendingIntent {
        val intent = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
            putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
            putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL_ID)
        }
        return PendingIntent.getActivity(
            this,
            REQUEST_CODE_HIDE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        private const val TAG = "ConnectionKeepAlive"
        const val CHANNEL_ID = "resonchat_keepalive"
        private const val CHANNEL_GROUP_ID = "status"
        const val NOTIFICATION_ID = 42
        private const val REQUEST_CODE_OPEN = 0
        private const val REQUEST_CODE_HIDE = 1
        private const val REQUEST_CODE_EXIT = 2
        private const val ACTION_EXIT = "org.resonchat.resonchat.EXIT"
        private const val EXTRA_ENABLED_ACCOUNTS = "enabled_accounts"
        private const val EXTRA_CONNECTED_ACCOUNTS = "connected_accounts"

        @Volatile
        private var instance: ConnectionKeepAliveService? = null

        @Volatile
        private var stopRequested = false

        @Volatile
        private var statusSuppressed = false

        // Terminal for this process. Normal lock/unlock continues to use stop().
        var exiting = false
            private set

        fun start(
            context: Context,
            enabledAccounts: Int? = null,
            connectedAccounts: Int? = null,
        ) {
            if (exiting) return
            stopRequested = false
            statusSuppressed = false
            val intent = Intent(context, ConnectionKeepAliveService::class.java)
            if (enabledAccounts != null && connectedAccounts != null) {
                intent.putExtra(EXTRA_ENABLED_ACCOUNTS, enabledAccounts)
                intent.putExtra(EXTRA_CONNECTED_ACCOUNTS, connectedAccounts)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            stopRequested = true
            context.stopService(Intent(context, ConnectionKeepAliveService::class.java))
        }

        /**
         * Updates an existing foreground notification without starting the
         * service. Late updates after lock/logout therefore cannot revive it.
         */
        fun updateStatus(enabledAccounts: Int, connectedAccounts: Int) {
            val service = instance ?: return
            if (stopRequested || statusSuppressed) return
            service.enabledAccounts = enabledAccounts
            service.connectedAccounts = connectedAccounts
            service.postNotification()
        }

        /**
         * Drops live counts when the Flutter activity (and its engine) ends
         * while the service continues. The service stays alive, but the
         * notification falls back to neutral text instead of stale counts.
         */
        fun clearStatus() {
            val service = instance ?: return
            if (stopRequested) return
            service.enabledAccounts = null
            service.connectedAccounts = null
            // Ignore late updates from the dying engine until an explicit
            // start from the next engine supplies fresh counts.
            statusSuppressed = true
            service.postNotification()
        }
    }
}

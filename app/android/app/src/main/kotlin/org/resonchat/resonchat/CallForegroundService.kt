// SPDX-License-Identifier: AGPL-3.0-or-later
package org.resonchat.resonchat

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat

/** Exists only while a user-initiated audio session owns the microphone. */
class CallForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (ConnectionKeepAliveService.exiting) {
            stopSelf()
            return START_NOT_STICKY
        }
        val action = intent?.action
        if (action != null) {
            MainActivity.callAction(action)
            return START_NOT_STICKY
        }
        val channel = "voice_call"
        val title = getString(R.string.call_active)
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channel, title, NotificationManager.IMPORTANCE_LOW),
            )
        }
        val immutable = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        fun command(action: String) = PendingIntent.getService(
            this, 0, Intent(this, CallForegroundService::class.java).setAction(action), immutable,
        )
        val notification = NotificationCompat.Builder(this, channel)
            .setSmallIcon(android.R.drawable.stat_sys_phone_call)
            .setContentTitle(title)
            .setContentIntent(PendingIntent.getActivity(
                this, 43, Intent(this, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), immutable,
            ))
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .addAction(0, getString(R.string.call_mute), command("mute"))
            .addAction(0, getString(R.string.call_hangup), command("hangup"))
            .build()
        if (Build.VERSION.SDK_INT >= 30) {
            startForeground(43, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(43, notification)
        }
        return START_NOT_STICKY
    }
}

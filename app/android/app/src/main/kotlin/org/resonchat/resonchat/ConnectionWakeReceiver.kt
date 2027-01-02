package org.resonchat.resonchat

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.util.Log

/**
 * Conversations [SystemEventReceiver] / ACTION_PING equivalent: AlarmManager
 * wakes the process so Dart can run [processAccountState].
 */
class ConnectionWakeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_PING || ConnectionKeepAliveService.exiting) return
        Log.d(TAG, "wake alarm fired requestCode=${intent.getIntExtra(EXTRA_REQUEST_CODE, -1)}")
        // An inexact alarm may arrive after logout. Only the account lifecycle
        // can start the service; the alarm just wakes the live Dart engine.
        MainActivity.notifyConnectionWake(intent.getIntExtra(EXTRA_REQUEST_CODE, 0))
    }

    companion object {
        const val TAG = "ConnectionWake"
        const val ACTION_PING = "org.resonchat.resonchat.ACTION_PING"
        const val EXTRA_REQUEST_CODE = "request_code"

        // Alarms can outlive both the Flutter host and the process. Keep only
        // their request codes so a sticky service can cancel them on exit.
        private fun alarms(context: Context) =
            context.getSharedPreferences("connection_wakes", Context.MODE_PRIVATE)

        private fun pending(context: Context, code: Int): PendingIntent =
            PendingIntent.getBroadcast(
                context,
                code,
                Intent(context, ConnectionWakeReceiver::class.java)
                    .setAction(ACTION_PING)
                    .putExtra(EXTRA_REQUEST_CODE, code),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

        fun schedule(context: Context, millis: Long, code: Int) {
            if (ConnectionKeepAliveService.exiting) return
            val manager = context.getSystemService(AlarmManager::class.java)
            val triggerAt = SystemClock.elapsedRealtime() + millis.coerceAtLeast(1L)
            try {
                manager.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pending(context, code),
                )
                val saved = alarms(context)
                if (!saved.contains(code.toString())) {
                    saved.edit().putBoolean(code.toString(), true).apply()
                }
            } catch (_: RuntimeException) {
                // Some OEMs deny alarms; Dart Timer remains as fallback.
            }
        }

        fun cancel(context: Context, code: Int) {
            context.getSystemService(AlarmManager::class.java).cancel(pending(context, code))
            alarms(context).edit().remove(code.toString()).apply()
        }

        fun cancelAll(context: Context) {
            val saved = alarms(context)
            val manager = context.getSystemService(AlarmManager::class.java)
            for (key in saved.all.keys) {
                val code = key.toIntOrNull() ?: continue
                manager.cancel(pending(context, code))
            }
            saved.edit().clear().apply()
        }
    }
}

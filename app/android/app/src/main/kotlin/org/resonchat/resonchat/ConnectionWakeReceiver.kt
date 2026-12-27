package org.resonchat.resonchat

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Conversations [SystemEventReceiver] / ACTION_PING equivalent: AlarmManager
 * wakes the process so Dart can run [processAccountState].
 */
class ConnectionWakeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_PING) return
        Log.d(TAG, "wake alarm fired requestCode=${intent.getIntExtra(EXTRA_REQUEST_CODE, -1)}")
        // An inexact alarm may arrive after logout. Only the account lifecycle
        // can start the service; the alarm just wakes the live Dart engine.
        MainActivity.notifyConnectionWake(intent.getIntExtra(EXTRA_REQUEST_CODE, 0))
    }

    companion object {
        const val TAG = "ConnectionWake"
        const val ACTION_PING = "org.resonchat.resonchat.ACTION_PING"
        const val EXTRA_REQUEST_CODE = "request_code"
    }
}

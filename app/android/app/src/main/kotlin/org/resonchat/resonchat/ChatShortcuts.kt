// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

package org.resonchat.resonchat

import android.app.Activity
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Launcher entries are dynamic so the app lock can withdraw them at runtime. */
@RequiresApi(Build.VERSION_CODES.N_MR1)
internal class ChatShortcuts(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.resonchat.resonchat/shortcuts")
    private val manager = activity.getSystemService(ShortcutManager::class.java)
    private val action = activity.packageName + ".OPEN_CHAT"
    private var pending: String? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> result.success(pending.also { pending = null })
                "replace" -> {
                    val rows = call.arguments as List<*>
                    if (rows.isEmpty()) pending = null
                    try {
                        result.success(replace(rows))
                    } catch (_: RuntimeException) {
                        result.error("shortcuts", "Launcher shortcuts unavailable", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun offer(intent: Intent) {
        if (intent.action != action || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        pending = Uri.decode(intent.getStringExtra("chat") ?: return)
        activity.intent = Intent(Intent.ACTION_MAIN)
        channel.invokeMethod("available", null)
    }

    private fun replace(rows: List<*>): Boolean {
        val service = manager ?: return false
        if (rows.isEmpty()) {
            service.removeAllDynamicShortcuts()
            // A launcher may retain user-pinned copies after dynamic removal.
            val pins = service.pinnedShortcuts.filter { it.id.startsWith("chat-") && it.isEnabled }
            if (pins.isNotEmpty()) {
                service.disableShortcuts(pins.map { it.id })
                service.updateShortcuts(pins.map {
                    ShortcutInfo.Builder(activity, it.id)
                        .setShortLabel(activity.applicationInfo.loadLabel(activity.packageManager))
                        .setIntent(Intent(activity, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
                        .build()
                })
            }
            return true
        }
        val shortcuts = rows.take(service.maxShortcutCountPerActivity).mapIndexed { rank, row ->
            val (key, label) = row as List<*>
            val id = "chat-" + UUID.nameUUIDFromBytes((key as String).toByteArray())
            ShortcutInfo.Builder(activity, id)
                .setShortLabel(label as String)
                .setRank(rank)
                .setIcon(Icon.createWithResource(activity, R.mipmap.ic_launcher))
                .setIntent(Intent(activity, MainActivity::class.java).apply {
                    action = this@ChatShortcuts.action
                    // The account/chat separator is a control character.
                    putExtra("chat", Uri.encode(key))
                    flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                })
                .build()
        }
        val disabled = service.pinnedShortcuts.filter { pin ->
            !pin.isEnabled && shortcuts.any { it.id == pin.id }
        }
        if (disabled.isNotEmpty()) service.enableShortcuts(disabled.map { it.id })
        return service.setDynamicShortcuts(shortcuts)
    }

    fun close() = channel.setMethodCallHandler(null)
}

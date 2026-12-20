// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

package org.resonchat.resonchat

import android.app.Activity
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** Read only explicitly shared streams. Never resolve a provider's filesystem path. */
internal class ShareReceiver(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "org.resonchat.resonchat/share")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: Intent? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val intent = when (call.method) {
                "take" -> pending.also { pending = null }
                "clipboard" -> activity.getSystemService(ClipboardManager::class.java)
                    ?.primaryClip?.let { clip ->
                        Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                            clipData = clip
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                    }
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            if (intent == null) {
                result.success(null)
            } else {
                worker.execute {
                    val data = runCatching { read(intent) }
                    activity.runOnUiThread {
                        data.fold({ result.success(it) }, { result.error("share", "Unable to read shared content", null) })
                    }
                }
            }
        }
    }

    fun offer(value: Intent) {
        if (value.action != Intent.ACTION_SEND && value.action != Intent.ACTION_SEND_MULTIPLE) return
        if (value.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        pending = value
        activity.intent = Intent(Intent.ACTION_MAIN)
        channel.invokeMethod("available", null)
    }

    @Suppress("DEPRECATION")
    private fun read(value: Intent): Map<String, Any> {
        val text = value.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        val uris = if (value.action == Intent.ACTION_SEND_MULTIPLE) {
            value.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        } else {
            listOfNotNull(value.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        }.ifEmpty {
            value.clipData?.let { clip -> (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri } }.orEmpty()
        }
        require(uris.size <= 16)
        var remaining = 32 * 1024 * 1024
        val resolver = activity.contentResolver
        val files = uris.map { uri ->
            require(uri.scheme == ContentResolver.SCHEME_CONTENT)
            require(value.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            val provider = activity.packageManager.resolveContentProvider(requireNotNull(uri.authority), 0)
            require(provider?.applicationInfo?.uid != activity.applicationInfo.uid)
            require(uri.authority?.substringAfterLast('@')?.startsWith(activity.packageName + ".") != true)
            val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
                ?.substringAfterLast('/')?.substringAfterLast('\\')
                ?.filterNot { it.isISOControl() }?.take(200)
                ?.takeIf { it.isNotBlank() && it != "." && it != ".." } ?: "attachment"
            val bytes = requireNotNull(resolver.openInputStream(uri)).use { input ->
                val buffer = ByteArray(32768)
                val out = ByteArrayOutputStream()
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    remaining -= count
                    require(remaining >= 0)
                    out.write(buffer, 0, count)
                }
                out.toByteArray()
            }
            mapOf("name" to name, "bytes" to bytes)
        }
        require(text.isNotEmpty() || files.isNotEmpty() || value.clipData != null)
        return mapOf("text" to text, "files" to files)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}

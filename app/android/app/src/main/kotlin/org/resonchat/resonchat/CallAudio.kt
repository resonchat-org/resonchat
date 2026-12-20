// SPDX-License-Identifier: AGPL-3.0-or-later
package org.resonchat.resonchat

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build

/** Observe system routes only while capturing. No headset discovery or phone access. */
@Suppress("DEPRECATION")
class CallAudio(context: Activity, private val send: (String, Boolean) -> Unit) : SensorEventListener {
    private val app = context.applicationContext
    private val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val sensors = app.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var tone: Ringtone? = null
    private var active = false
    private var near = false
    private var focus: AudioFocusRequest? = null
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (active) send("interrupted", change < 0)
    }

    fun ring() {
        if (active || audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        runCatching {
            val ringtone = tone ?: RingtoneManager.getRingtone(
                app, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            )?.also { tone = it } ?: return
            if (!ringtone.isPlaying) ringtone.play()
        }
    }

    fun stopRing() {
        runCatching { tone?.stop() }
        tone = null
    }

    private fun proximity() {
        val receiver = if (Build.VERSION.SDK_INT >= 31) {
            audio.communicationDevice?.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
        } else !audio.isSpeakerphoneOn && !audio.isBluetoothScoOn && !audio.isWiredHeadsetOn
        send("near", near && receiver)
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
            if (!active || Build.VERSION.SDK_INT < 31) return
            val headset = audio.availableCommunicationDevices.firstOrNull { device ->
                added.any { it.id == device.id } && device.type in listOf(
                    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET,
                    AudioDeviceInfo.TYPE_USB_HEADSET
                )
            }
            if (headset != null) audio.setCommunicationDevice(headset)
        }
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            if (!active || Build.VERSION.SDK_INT < 31) return
            if (removed.any { it.isSink } && audio.communicationDevice == null) {
                audio.clearCommunicationDevice()
            }
        }
    }

    private val route by lazy {
        AudioManager.OnCommunicationDeviceChangedListener { device ->
            if (active) {
                send("routeChanged", device?.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
                proximity()
            }
        }
    }

    private fun requestFocus(): Boolean {
        val result = if (Build.VERSION.SDK_INT >= 26) {
            val request = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                .setOnAudioFocusChangeListener(listener).build()
            focus = request
            audio.requestAudioFocus(request)
        } else audio.requestAudioFocus(listener, AudioManager.STREAM_VOICE_CALL,
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        return result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    fun resume(): Boolean {
        if (!active || !requestFocus()) return false
        send("interrupted", false)
        return true
    }

    fun start(): Boolean {
        stopRing()
        if (active) return true
        if (!requestFocus()) return false
        active = true
        if (Build.VERSION.SDK_INT >= 31) {
            audio.addOnCommunicationDeviceChangedListener(app.mainExecutor, route)
            audio.registerAudioDeviceCallback(devices, null)
        }
        sensors.getDefaultSensor(Sensor.TYPE_PROXIMITY)?.let {
            sensors.registerListener(this, it, SensorManager.SENSOR_DELAY_NORMAL)
        }
        return true
    }

    fun stop() {
        stopRing()
        if (!active) return
        active = false
        near = false
        send("near", false)
        sensors.unregisterListener(this)
        if (Build.VERSION.SDK_INT >= 31) {
            audio.unregisterAudioDeviceCallback(devices)
            audio.removeOnCommunicationDeviceChangedListener(route)
            audio.clearCommunicationDevice()
        }
        if (Build.VERSION.SDK_INT >= 26) focus?.let { audio.abandonAudioFocusRequest(it) }
        else audio.abandonAudioFocus(listener)
        focus = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!active) return
        near = event.values[0] < minOf(5f, event.sensor.maximumRange)
        proximity()
    }
    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}

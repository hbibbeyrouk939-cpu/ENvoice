package com.ateliervoice.studio

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build

/**
 * Native Android Audio Session Guard for Atelier Voice (2026).
 *
 * Eliminates the classic Flutter/Android 16 kHz degraded playback bug caused by
 * VOICE_COMMUNICATION / Bluetooth SCO HFP latching by:
 *   1. Strictly locking AudioManager.mode to MODE_NORMAL (never MODE_IN_COMMUNICATION).
 *   2. Never invoking startBluetoothSco() or setCommunicationDevice().
 *   3. Explicitly clearing any stale communication device / SCO route after recording.
 *   4. Computing a deterministic Oboe InputPreset fallback cascade that permanently
 *      excludes VOICE_COMMUNICATION (7), while preferring USB-C or built-in mics
 *      so Bluetooth headphones remain on high-resolution 48 kHz A2DP USAGE_MEDIA.
 */
class AudioSessionHelper(context: Context) {

    private val audioManager: AudioManager =
        context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    companion object {
        // Oboe / Android MediaRecorder.AudioSource integer constants
        const val INPUT_PRESET_GENERIC = 1
        const val INPUT_PRESET_VOICE_RECOGNITION = 6
        const val INPUT_PRESET_UNPROCESSED = 9
        const val INPUT_PRESET_VOICE_PERFORMANCE = 10
        // Intentionally never included in any cascade: VOICE_COMMUNICATION = 7
    }

    /**
     * Purges any communication routing or Bluetooth SCO session and locks
     * AudioManager back to MODE_NORMAL for crisp 48 kHz USAGE_MEDIA output.
     */
    fun purgeAndRestoreMediaMode(): Map<String, Any> {
        var clearedCommDevice = false

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                audioManager.clearCommunicationDevice()
                clearedCommDevice = true
            } catch (_: SecurityException) {
                clearedCommDevice = false
            }
        } else {
            @Suppress("DEPRECATION")
            try {
                if (audioManager.isBluetoothScoOn) {
                    audioManager.stopBluetoothSco()
                    audioManager.isBluetoothScoOn = false
                }
                clearedCommDevice = true
            } catch (_: Exception) {
                clearedCommDevice = false
            }
        }

        // Enforce MODE_NORMAL strictly; never enter MODE_IN_COMMUNICATION
        try {
            if (audioManager.mode != AudioManager.MODE_NORMAL) {
                audioManager.mode = AudioManager.MODE_NORMAL
            }
        } catch (_: SecurityException) {
            // Keep running safely on restrictive OEM ROMs
        }

        val diagnostics = queryAudioCapabilities().toMutableMap()
        diagnostics["communicationDeviceCleared"] = clearedCommDevice
        diagnostics["modeLockedNormal"] = (audioManager.mode == AudioManager.MODE_NORMAL)
        return diagnostics
    }

    /**
     * Queries hardware sample rate, low-latency burst size, UNPROCESSED support,
     * preferred non-SCO microphone device ID, and deterministic InputPreset cascade.
     */
    fun queryAudioCapabilities(): Map<String, Any> {
        val sampleRateHz = audioManager
            .getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)
            ?.toIntOrNull()
            ?: 48000

        val framesPerBurst = audioManager
            .getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER)
            ?.toIntOrNull()
            ?: 192

        val supportsUnprocessed = audioManager
            .getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED)
            ?.equals("true", ignoreCase = true)
            ?: false

        val inputDevices = audioManager.getDevices(AudioManager.GET_DEVICES_INPUTS)
        val outputDevices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)

        val usbMic = inputDevices.firstOrNull { device ->
            device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
                device.type == AudioDeviceInfo.TYPE_USB_HEADSET
        }
        val wiredHeadsetMic = inputDevices.firstOrNull { device ->
            device.type == AudioDeviceInfo.TYPE_WIRED_HEADSET
        }
        val builtInMic = inputDevices.firstOrNull { device ->
            device.type == AudioDeviceInfo.TYPE_BUILTIN_MIC
        }

        val hasBluetoothA2dp = outputDevices.any { device ->
            device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    device.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
        }

        // Routing policy: USB-C mic > Wired headset mic > Built-in mic (NEVER Bluetooth SCO mic)
        val preferredInputDevice = usbMic ?: wiredHeadsetMic ?: builtInMic
        val preferredInputDeviceId = preferredInputDevice?.id ?: -1
        val preferredInputSourceLabel = when {
            usbMic != null -> "usb_mic"
            wiredHeadsetMic != null -> "wired_headset_mic"
            builtInMic != null -> "builtin_mic"
            else -> "default_non_sco"
        }

        // Audiophile InputPreset fallback cascade (permanently omits VOICE_COMMUNICATION = 7).
        // Always tries UNPROCESSED first (Oboe's 450 ms digital-silence watchdog handles any
        // OEM ROM bug), followed by VOICE_PERFORMANCE -> GENERIC -> VOICE_RECOGNITION so
        // Samsung's speech-recognition AGC / band-limiting is only used as a last resort.
        val presetCascade = listOf(
            INPUT_PRESET_UNPROCESSED,
            INPUT_PRESET_VOICE_PERFORMANCE,
            INPUT_PRESET_GENERIC,
            INPUT_PRESET_VOICE_RECOGNITION,
        )

        return mapOf(
            "apiLevel" to Build.VERSION.SDK_INT,
            "audioMode" to audioManager.mode,
            "audioModeName" to modeToString(audioManager.mode),
            "modeLockedNormal" to (audioManager.mode == AudioManager.MODE_NORMAL),
            "nativeSampleRateHz" to sampleRateHz,
            "framesPerBurst" to framesPerBurst,
            "supportsUnprocessed" to supportsUnprocessed,
            "inputPresetCascade" to presetCascade,
            "preferredInputDeviceId" to preferredInputDeviceId,
            "preferredInputLabel" to preferredInputSourceLabel,
            "hasUsbMic" to (usbMic != null),
            "hasBluetoothA2dp" to hasBluetoothA2dp,
            "scoBanned" to true,
        )
    }

    private fun modeToString(mode: Int): String = when (mode) {
        AudioManager.MODE_NORMAL -> "MODE_NORMAL"
        AudioManager.MODE_RINGTONE -> "MODE_RINGTONE"
        AudioManager.MODE_IN_CALL -> "MODE_IN_CALL"
        AudioManager.MODE_IN_COMMUNICATION -> "MODE_IN_COMMUNICATION"
        else -> "MODE_OTHER_$mode"
    }
}

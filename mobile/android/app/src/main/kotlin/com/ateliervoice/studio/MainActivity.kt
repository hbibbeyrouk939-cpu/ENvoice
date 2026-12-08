package com.ateliervoice.studio

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Main FlutterActivity for Atelier Voice.
 *
 * Bridges Flutter Dart code to:
 *   1. `com.ateliervoice.studio/audio_session` -> AudioSessionHelper
 *      (MODE_NORMAL lock + Bluetooth SCO ban + Oboe InputPreset capability probe)
 *      and the timeout-safe AtelierMediaProcessingService.
 *   2. `com.ateliervoice.studio/video_remux` -> VideoRemuxManager
 *      (48 kHz Float32 audio extraction + lossless MP4 video stream-copy remuxing).
 */
class MainActivity : FlutterActivity() {

    private lateinit var audioSessionHelper: AudioSessionHelper
    private lateinit var videoRemuxManager: VideoRemuxManager

    companion object {
        const val AUDIO_SESSION_CHANNEL = "com.ateliervoice.studio/audio_session"
        const val VIDEO_REMUX_CHANNEL = "com.ateliervoice.studio/video_remux"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioSessionHelper = AudioSessionHelper(applicationContext)
        videoRemuxManager = VideoRemuxManager(applicationContext)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AUDIO_SESSION_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enforceMediaMode", "purgeAfterRecording" -> {
                    result.success(audioSessionHelper.purgeAndRestoreMediaMode())
                }
                "getAudioDiagnostics" -> {
                    result.success(audioSessionHelper.queryAudioCapabilities())
                }
                "startMediaProcessingGuard" -> {
                    val title = call.argument<String>("title") ?: "ENvoice"
                    val text = call.argument<String>("text") ?: "Exporting 48 kHz studio audio..."
                    try {
                        AtelierMediaProcessingService.start(applicationContext, title, text)
                        result.success(true)
                    } catch (exc: Exception) {
                        result.error("FGS_START_FAILED", exc.message, null)
                    }
                }
                "stopMediaProcessingGuard" -> {
                    AtelierMediaProcessingService.stop(applicationContext)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VIDEO_REMUX_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "probeMedia" -> {
                    val inputPath = call.argument<String>("inputPath")
                    if (inputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "inputPath is required", null)
                    } else {
                        videoRemuxManager.probeMediaAsync(inputPath, result)
                    }
                }
                "extractAudioToWav48k" -> {
                    val inputPath = call.argument<String>("inputPath")
                    val outputWavPath = call.argument<String>("outputWavPath")
                    if (inputPath.isNullOrBlank() || outputWavPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "inputPath and outputWavPath are required", null)
                    } else {
                        videoRemuxManager.extractAudioToWav48kAsync(inputPath, outputWavPath, result)
                    }
                }
                "remuxVideoWithMasteredWav" -> {
                    val sourceVideoPath = call.argument<String>("sourceVideoPath")
                    val masteredWavPath = call.argument<String>("masteredWavPath")
                    val outputMp4Path = call.argument<String>("outputMp4Path")
                    val audioBitrateKbps = call.argument<Int>("audioBitrateKbps") ?: 256
                    val trimAudioToVideo = call.argument<Boolean>("trimAudioToVideo") ?: false
                    if (sourceVideoPath.isNullOrBlank() ||
                        masteredWavPath.isNullOrBlank() ||
                        outputMp4Path.isNullOrBlank()
                    ) {
                        result.error(
                            "INVALID_ARGS",
                            "sourceVideoPath, masteredWavPath, and outputMp4Path are required",
                            null,
                        )
                    } else {
                        videoRemuxManager.remuxVideoWithMasteredWavAsync(
                            sourceVideoPath = sourceVideoPath,
                            masteredWavPath = masteredWavPath,
                            outputMp4Path = outputMp4Path,
                            audioBitrateKbps = audioBitrateKbps,
                            trimAudioToVideo = trimAudioToVideo,
                            result = result,
                        )
                    }
                }
                "cancelActiveJob" -> {
                    videoRemuxManager.cancelActiveJob()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (::audioSessionHelper.isInitialized) {
            audioSessionHelper.purgeAndRestoreMediaMode()
        }
    }

    override fun onDestroy() {
        if (::videoRemuxManager.isInitialized) {
            videoRemuxManager.shutdown()
        }
        super.onDestroy()
    }
}

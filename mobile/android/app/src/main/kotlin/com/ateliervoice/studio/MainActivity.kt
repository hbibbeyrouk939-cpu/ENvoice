package com.ateliervoice.studio

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Main FlutterActivity for Atelier Voice.
 *
 * Bridges Flutter Dart code to:
 *   1. `com.ateliervoice.studio/audio_session` -> AudioSessionHelper
 *      (MODE_NORMAL lock + Bluetooth SCO ban + Oboe InputPreset capability probe)
 *      and the timeout-safe AtelierMediaProcessingService.
 *   2. `com.ateliervoice.studio/video_remux` -> VideoRemuxManager
 *      (48 kHz Float32 audio extraction + lossless MP4 video stream-copy remuxing).
 *   3. `com.ateliervoice.studio/media_picker` -> Native Android SAF document picker
 *      (zero third-party plugin issues, Android 8-17 scoped-storage compliant).
 *   4. `com.ateliervoice.studio/storage` -> StudioStorageManager
 *      (custom SAF export folder picker, MediaStore Download/ENvoice save, FileProvider share).
 */
class MainActivity : FlutterActivity() {

    private lateinit var audioSessionHelper: AudioSessionHelper
    private lateinit var videoRemuxManager: VideoRemuxManager
    private lateinit var studioStorageManager: StudioStorageManager

    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val pickerExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "atelier-media-picker").apply { isDaemon = true }
    }
    private var pendingPickerResult: MethodChannel.Result? = null
    private var pendingAllowedExtensions: Set<String> = emptySet()
    private var pendingFolderResult: MethodChannel.Result? = null

    companion object {
        const val AUDIO_SESSION_CHANNEL = "com.ateliervoice.studio/audio_session"
        const val VIDEO_REMUX_CHANNEL = "com.ateliervoice.studio/video_remux"
        const val MEDIA_PICKER_CHANNEL = "com.ateliervoice.studio/media_picker"
        const val STORAGE_CHANNEL = "com.ateliervoice.studio/storage"
        private const val REQ_PICK_MEDIA = 48120
        private const val REQ_PICK_FOLDER = 48121
        private const val COPY_BUFFER_BYTES = 64 * 1024

        private val MIME_EXTENSION_FALLBACK = mapOf(
            "audio/wav" to "wav",
            "audio/x-wav" to "wav",
            "audio/wave" to "wav",
            "audio/mpeg" to "mp3",
            "audio/mp3" to "mp3",
            "audio/mp4" to "m4a",
            "audio/x-m4a" to "m4a",
            "audio/aac" to "aac",
            "audio/flac" to "flac",
            "audio/x-flac" to "flac",
            "audio/ogg" to "ogg",
            "video/mp4" to "mp4",
            "video/quicktime" to "mov",
            "video/x-matroska" to "mkv",
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioSessionHelper = AudioSessionHelper(applicationContext)
        videoRemuxManager = VideoRemuxManager(applicationContext)
        studioStorageManager = StudioStorageManager(applicationContext)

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
                    val audioBitrateKbps = call.argument<Int>("audioBitrateKbps") ?: 320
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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_PICKER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickMediaFile" -> {
                    if (pendingPickerResult != null) {
                        result.error("PICKER_BUSY", "A file picker request is already active.", null)
                        return@setMethodCallHandler
                    }
                    val mimeTypes = call.argument<List<*>>("mimeTypes")
                        ?.filterIsInstance<String>()
                        ?.filter { it.isNotBlank() }
                        ?.toTypedArray()
                        ?: arrayOf("audio/*", "video/*")
                    val allowedExts = call.argument<List<*>>("allowedExtensions")
                        ?.filterIsInstance<String>()
                        ?.map { it.trim().lowercase(Locale.ROOT).removePrefix(".") }
                        ?.filter { it.isNotEmpty() }
                        ?.toSet()
                        ?: emptySet()

                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = if (mimeTypes.size == 1) mimeTypes[0] else "*/*"
                        if (mimeTypes.size > 1) {
                            putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
                        }
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }

                    pendingPickerResult = result
                    pendingAllowedExtensions = allowedExts
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_MEDIA)
                    } catch (exc: Exception) {
                        pendingPickerResult = null
                        pendingAllowedExtensions = emptySet()
                        result.error("PICKER_LAUNCH_FAILED", exc.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getExportDestination" -> {
                    result.success(studioStorageManager.getExportDestination())
                }
                "pickExportFolder" -> {
                    if (pendingFolderResult != null) {
                        result.error("FOLDER_PICKER_BUSY", "Folder picker is already active.", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                        )
                    }
                    pendingFolderResult = result
                    try {
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_FOLDER)
                    } catch (exc: Exception) {
                        pendingFolderResult = null
                        result.error("FOLDER_PICKER_FAILED", exc.message, null)
                    }
                }
                "clearCustomExportFolder" -> {
                    result.success(studioStorageManager.clearCustomExportFolder())
                }
                "saveFileToDevice" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType")
                    if (sourcePath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "sourcePath is required", null)
                    } else {
                        studioStorageManager.saveFileToDeviceAsync(
                            sourcePath = sourcePath,
                            preferredFileName = fileName,
                            mimeTypeOverride = mimeType,
                            result = result,
                        )
                    }
                }
                "shareFile" -> {
                    val sourcePath = call.argument<String>("sourcePath")
                    val title = call.argument<String>("chooserTitle")
                    val mimeType = call.argument<String>("mimeType")
                    if (sourcePath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "sourcePath is required", null)
                    } else {
                        studioStorageManager.shareFileAsync(
                            activity = this,
                            sourcePath = sourcePath,
                            chooserTitle = title,
                            mimeTypeOverride = mimeType,
                            result = result,
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == REQ_PICK_FOLDER) {
            val callback = pendingFolderResult ?: return
            pendingFolderResult = null
            if (resultCode != Activity.RESULT_OK) {
                callback.success(null)
                return
            }
            val treeUri: Uri? = data?.data
            if (treeUri == null) {
                callback.success(null)
                return
            }
            try {
                callback.success(studioStorageManager.persistPickedFolder(treeUri))
            } catch (exc: Exception) {
                callback.error(
                    "FOLDER_PERSIST_FAILED",
                    exc.message ?: "Failed to persist selected export folder.",
                    null,
                )
            }
            return
        }

        if (requestCode != REQ_PICK_MEDIA) {
            return
        }
        val callback = pendingPickerResult ?: return
        val allowedExts = pendingAllowedExtensions
        pendingPickerResult = null
        pendingAllowedExtensions = emptySet()

        if (resultCode != Activity.RESULT_OK) {
            callback.success(null)
            return
        }
        val uri: Uri? = data?.data
        if (uri == null) {
            callback.success(null)
            return
        }

        pickerExecutor.execute {
            try {
                val localPath = copyPickedUriToCache(uri, allowedExts)
                mainHandler.post { callback.success(localPath) }
            } catch (exc: Exception) {
                mainHandler.post {
                    callback.error(
                        "PICKER_COPY_FAILED",
                        exc.message ?: "Failed to import selected file.",
                        null,
                    )
                }
            }
        }
    }

    private fun copyPickedUriToCache(uri: Uri, allowedExts: Set<String>): String {
        val rawDisplayName = queryDisplayName(uri)
        val mimeType = contentResolver.getType(uri)?.lowercase(Locale.ROOT)
        val inferredExt = mimeType
            ?.let { MIME_EXTENSION_FALLBACK[it] ?: MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            ?.lowercase(Locale.ROOT)

        val baseName = sanitizeFileName(rawDisplayName ?: "studio_media")
        val existingExt = baseName.substringAfterLast('.', "").lowercase(Locale.ROOT)
        val finalName = if (existingExt.isNotEmpty() && baseName.contains('.')) {
            baseName
        } else if (!inferredExt.isNullOrEmpty()) {
            "$baseName.$inferredExt"
        } else {
            "$baseName.bin"
        }

        val finalExt = finalName.substringAfterLast('.', "").lowercase(Locale.ROOT)
        if (allowedExts.isNotEmpty() && finalExt !in allowedExts) {
            throw IllegalArgumentException(
                "Unsupported file type '.$finalExt'. Allowed: ${allowedExts.joinToString(", ")}.",
            )
        }

        val cacheRoot = File(applicationContext.cacheDir, "picked_media")
        val sessionDir = File(cacheRoot, System.currentTimeMillis().toString())
        if (!sessionDir.exists() && !sessionDir.mkdirs()) {
            throw IllegalStateException("Could not create temporary media cache directory.")
        }
        val destFile = File(sessionDir, finalName)

        contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(destFile).use { output ->
                val buffer = ByteArray(COPY_BUFFER_BYTES)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) {
                        break
                    }
                    output.write(buffer, 0, read)
                }
                output.flush()
            }
        } ?: throw IllegalStateException("Unable to open input stream for selected file.")

        return destFile.absolutePath
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val justName = raw.substringAfterLast('/').substringAfterLast('\\').trim()
        val cleaned = justName.replace(Regex("[^A-Za-z0-9\\u0600-\\u06FF._ -]+"), "_")
        return if (cleaned.isBlank() || cleaned == "." || cleaned == "..") {
            "studio_media"
        } else {
            cleaned
        }
    }

    override fun onResume() {
        super.onResume()
        if (::audioSessionHelper.isInitialized) {
            audioSessionHelper.purgeAndRestoreMediaMode()
        }
    }

    override fun onDestroy() {
        pendingPickerResult?.success(null)
        pendingPickerResult = null
        pendingFolderResult?.success(null)
        pendingFolderResult = null
        pickerExecutor.shutdownNow()
        if (::studioStorageManager.isInitialized) {
            studioStorageManager.shutdown()
        }
        if (::videoRemuxManager.isInitialized) {
            videoRemuxManager.shutdown()
        }
        super.onDestroy()
    }
}

package com.ateliervoice.studio

import android.app.Activity
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Native Android Scoped-Storage & File Sharing Manager for ENvoice.
 *
 * Provides zero-plugin, Android 8-17 compliant public saving & sharing:
 *   1. User-selectable persistent export folder via SAF (`ACTION_OPEN_DOCUMENT_TREE`)
 *      with pure Android SDK `DocumentsContract` (no extra Gradle dependencies).
 *   2. Zero-permission public MediaStore fallback (`Download/ENvoice`) on Android 10+
 *      so every exported WAV/MP4 appears immediately in "My Files" and survives
 *      app uninstalls.
 *   3. Crash-proof native sharing (`Intent.ACTION_SEND`) backed by `FileProvider`
 *      using an isolated cache staging directory (`cache/shared_media/`) because
 *      Flutter's `app_flutter` documents folder is outside standard `<files-path>`.
 */
class StudioStorageManager(context: Context) {

    private val appContext: Context = context.applicationContext
    private val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "atelier-storage-io").apply { isDaemon = true }
    }

    companion object {
        private const val PREFS_NAME = "envoice_storage_prefs"
        private const val KEY_TREE_URI = "custom_export_tree_uri"
        private const val KEY_TREE_LABEL = "custom_export_tree_label"
        private const val DEFAULT_PUBLIC_SUBDIR = "ENvoice"
        private const val DEFAULT_DISPLAY_LOCATION = "Download/ENvoice"
        private const val IO_BUFFER_BYTES = 64 * 1024
        private const val SHARE_CACHE_MAX_AGE_MS = 24L * 60L * 60L * 1000L

        private val EXT_TO_MIME = mapOf(
            "wav" to "audio/wav",
            "mp4" to "video/mp4",
            "mov" to "video/quicktime",
            "m4a" to "audio/mp4",
            "aac" to "audio/aac",
            "mp3" to "audio/mpeg",
            "flac" to "audio/flac",
            "ogg" to "audio/ogg",
        )
    }

    fun shutdown() {
        executor.shutdownNow()
    }

    // =========================================================================
    // 1. Persistent Export Folder Management (SAF Tree URI)
    // =========================================================================

    fun getExportDestination(): Map<String, Any?> {
        val rawUri = prefs.getString(KEY_TREE_URI, null)
        if (!rawUri.isNullOrBlank()) {
            val uri = Uri.parse(rawUri)
            if (hasPersistedWriteAccess(uri)) {
                val label = prefs.getString(KEY_TREE_LABEL, null)
                    ?.takeIf { it.isNotBlank() }
                    ?: formatTreeDisplayName(uri)
                return mapOf(
                    "isCustomFolder" to true,
                    "treeUri" to rawUri,
                    "displayName" to label,
                )
            } else {
                // Permission was revoked in OS settings; reset cleanly to default MediaStore
                prefs.edit().remove(KEY_TREE_URI).remove(KEY_TREE_LABEL).apply()
            }
        }
        return mapOf(
            "isCustomFolder" to false,
            "treeUri" to null,
            "displayName" to DEFAULT_DISPLAY_LOCATION,
        )
    }

    fun persistPickedFolder(treeUri: Uri): Map<String, Any?> {
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            appContext.contentResolver.takePersistableUriPermission(treeUri, flags)
        } catch (_: SecurityException) {
            // Some OEM document providers only grant write or read; try write alone
            try {
                appContext.contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (_: Exception) {
            }
        }

        val label = formatTreeDisplayName(treeUri)
        prefs.edit()
            .putString(KEY_TREE_URI, treeUri.toString())
            .putString(KEY_TREE_LABEL, label)
            .apply()

        return mapOf(
            "isCustomFolder" to true,
            "treeUri" to treeUri.toString(),
            "displayName" to label,
        )
    }

    fun clearCustomExportFolder(): Map<String, Any?> {
        val prev = prefs.getString(KEY_TREE_URI, null)
        if (!prev.isNullOrBlank()) {
            try {
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                appContext.contentResolver.releasePersistableUriPermission(Uri.parse(prev), flags)
            } catch (_: Exception) {
            }
        }
        prefs.edit().remove(KEY_TREE_URI).remove(KEY_TREE_LABEL).apply()
        return getExportDestination()
    }

    // =========================================================================
    // 2. Public Save to Chosen SAF Folder or Default `Download/ENvoice`
    // =========================================================================

    fun saveFileToDeviceAsync(
        sourcePath: String,
        preferredFileName: String?,
        mimeTypeOverride: String?,
        result: MethodChannel.Result,
    ) {
        executor.execute {
            try {
                val report = saveFileToDeviceSync(
                    sourcePath = sourcePath,
                    preferredFileName = preferredFileName,
                    mimeTypeOverride = mimeTypeOverride,
                )
                mainHandler.post { result.success(report) }
            } catch (exc: Exception) {
                mainHandler.post {
                    result.error(
                        "SAVE_TO_DEVICE_FAILED",
                        exc.message ?: "Failed to save file to device storage.",
                        null,
                    )
                }
            }
        }
    }

    private fun saveFileToDeviceSync(
        sourcePath: String,
        preferredFileName: String?,
        mimeTypeOverride: String?,
    ): Map<String, Any> {
        val srcFile = File(sourcePath)
        if (!srcFile.isFile || srcFile.length() <= 0L) {
            throw IllegalArgumentException("Source file not found or empty: $sourcePath")
        }

        val srcExt = srcFile.extension.lowercase(Locale.ROOT)
        val rawName = preferredFileName?.takeIf { it.isNotBlank() } ?: srcFile.name
        val cleanName = ensureFileExtension(sanitizeFileName(rawName), srcExt)
        val mimeType = mimeTypeOverride?.takeIf { it.isNotBlank() }
            ?: EXT_TO_MIME[srcExt]
            ?: "application/octet-stream"

        // 1. Try user's custom SAF folder if configured and still authorized
        val dest = getExportDestination()
        val isCustom = (dest["isCustomFolder"] as? Boolean) == true
        val treeUriStr = dest["treeUri"] as? String
        if (isCustom && !treeUriStr.isNullOrBlank()) {
            try {
                return saveToSafTreeSync(
                    srcFile = srcFile,
                    treeUri = Uri.parse(treeUriStr),
                    folderLabel = (dest["displayName"] as? String) ?: "Selected Folder",
                    fileName = cleanName,
                    mimeType = mimeType,
                )
            } catch (_: Exception) {
                // If user deleted the chosen folder on disk, fall back gracefully to Download/ENvoice
                // so the user never loses an export!
            }
        }

        // 2. Default public storage: MediaStore.Downloads/ENvoice (API 29+) or public Downloads (API 26-28)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveToMediaStoreDownloadsSync(
                srcFile = srcFile,
                fileName = cleanName,
                mimeType = mimeType,
            )
        } else {
            saveToLegacyDownloadsSync(
                srcFile = srcFile,
                fileName = cleanName,
                mimeType = mimeType,
            )
        }
    }

    private fun saveToSafTreeSync(
        srcFile: File,
        treeUri: Uri,
        folderLabel: String,
        fileName: String,
        mimeType: String,
    ): Map<String, Any> {
        val resolver = appContext.contentResolver
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)

        val createdUri = DocumentsContract.createDocument(
            resolver,
            parentDocUri,
            mimeType,
            fileName,
        ) ?: throw IllegalStateException("Could not create file in selected folder.")

        try {
            resolver.openOutputStream(createdUri, "w")?.use { output ->
                FileInputStream(srcFile).use { input ->
                    val buf = ByteArray(IO_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                    }
                    output.flush()
                }
            } ?: throw IllegalStateException("Unable to open output stream for selected folder.")
        } catch (exc: Exception) {
            try {
                DocumentsContract.deleteDocument(resolver, createdUri)
            } catch (_: Exception) {
            }
            throw exc
        }

        return mapOf(
            "savedUri" to createdUri.toString(),
            "displayLocation" to "$folderLabel/$fileName",
            "folderName" to folderLabel,
            "fileName" to fileName,
            "usedCustomFolder" to true,
            "sizeBytes" to srcFile.length(),
        )
    }

    private fun saveToMediaStoreDownloadsSync(
        srcFile: File,
        fileName: String,
        mimeType: String,
    ): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return saveToLegacyDownloadsSync(srcFile, fileName, mimeType)
        }

        val resolver = appContext.contentResolver
        val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/$DEFAULT_PUBLIC_SUBDIR"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val itemUri = resolver.insert(collection, values)
            ?: throw IllegalStateException("MediaStore refused to create $relativePath/$fileName")

        try {
            resolver.openOutputStream(itemUri, "w")?.use { output ->
                FileInputStream(srcFile).use { input ->
                    val buf = ByteArray(IO_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                    }
                    output.flush()
                }
            } ?: throw IllegalStateException("Unable to open MediaStore output stream.")

            val finalizeValues = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(itemUri, finalizeValues, null, null)
        } catch (exc: Exception) {
            try {
                resolver.delete(itemUri, null, null)
            } catch (_: Exception) {
            }
            throw exc
        }

        return mapOf(
            "savedUri" to itemUri.toString(),
            "displayLocation" to "$DEFAULT_DISPLAY_LOCATION/$fileName",
            "folderName" to DEFAULT_DISPLAY_LOCATION,
            "fileName" to fileName,
            "usedCustomFolder" to false,
            "sizeBytes" to srcFile.length(),
        )
    }

    @Suppress("DEPRECATION")
    private fun saveToLegacyDownloadsSync(
        srcFile: File,
        fileName: String,
        mimeType: String,
    ): Map<String, Any> {
        val publicDl = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS,
        )
        val primaryDir = File(publicDl, DEFAULT_PUBLIC_SUBDIR)
        val targetDir = if (primaryDir.exists() || primaryDir.mkdirs()) {
            primaryDir
        } else {
            val fallback = File(
                appContext.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                DEFAULT_PUBLIC_SUBDIR,
            )
            fallback.mkdirs()
            fallback
        }

        var targetFile = File(targetDir, fileName)
        if (targetFile.exists()) {
            val stem = fileName.substringBeforeLast('.')
            val ext = fileName.substringAfterLast('.', "")
            val suffix = System.currentTimeMillis() % 10000
            val unique = if (ext.isNotEmpty()) "${stem}_$suffix.$ext" else "${stem}_$suffix"
            targetFile = File(targetDir, unique)
        }

        FileInputStream(srcFile).use { input ->
            FileOutputStream(targetFile).use { output ->
                val buf = ByteArray(IO_BUFFER_BYTES)
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    output.write(buf, 0, read)
                }
                output.flush()
            }
        }

        try {
            MediaScannerConnection.scanFile(
                appContext,
                arrayOf(targetFile.absolutePath),
                arrayOf(mimeType),
                null,
            )
        } catch (_: Exception) {
        }

        return mapOf(
            "savedUri" to Uri.fromFile(targetFile).toString(),
            "displayLocation" to targetFile.absolutePath,
            "folderName" to targetDir.name,
            "fileName" to targetFile.name,
            "usedCustomFolder" to false,
            "sizeBytes" to targetFile.length(),
        )
    }

    // =========================================================================
    // 3. Native System Share Sheet (`FileProvider` + `Intent.ACTION_SEND`)
    // =========================================================================

    fun shareFileAsync(
        activity: Activity,
        sourcePath: String,
        chooserTitle: String?,
        mimeTypeOverride: String?,
        result: MethodChannel.Result,
    ) {
        executor.execute {
            try {
                val srcFile = File(sourcePath)
                if (!srcFile.isFile || srcFile.length() <= 0L) {
                    throw IllegalArgumentException("File to share does not exist: $sourcePath")
                }

                val ext = srcFile.extension.lowercase(Locale.ROOT)
                val mimeType = mimeTypeOverride?.takeIf { it.isNotBlank() }
                    ?: EXT_TO_MIME[ext]
                    ?: "application/octet-stream"

                val shareDir = File(appContext.cacheDir, "shared_media")
                if (!shareDir.exists()) {
                    shareDir.mkdirs()
                }
                pruneStaleShareCache(shareDir)

                val safeName = ensureFileExtension(sanitizeFileName(srcFile.name), ext)
                val stagedFile = File(shareDir, safeName)
                if (stagedFile.absolutePath != srcFile.absolutePath) {
                    FileInputStream(srcFile).use { input ->
                        FileOutputStream(stagedFile).use { output ->
                            val buf = ByteArray(IO_BUFFER_BYTES)
                            while (true) {
                                val read = input.read(buf)
                                if (read <= 0) break
                                output.write(buf, 0, read)
                            }
                            output.flush()
                        }
                    }
                }

                val authority = "${appContext.packageName}.fileprovider"
                val contentUri = FileProvider.getUriForFile(appContext, authority, stagedFile)

                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                    type = mimeType
                    putExtra(Intent.EXTRA_STREAM, contentUri)
                    putExtra(Intent.EXTRA_SUBJECT, safeName)
                    putExtra(Intent.EXTRA_TITLE, safeName)
                    clipData = ClipData.newRawUri(safeName, contentUri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }

                val title = chooserTitle?.takeIf { it.isNotBlank() } ?: "Share ENvoice Master"
                val chooser = Intent.createChooser(sendIntent, title).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }

                mainHandler.post {
                    try {
                        activity.startActivity(chooser)
                        result.success(true)
                    } catch (exc: Exception) {
                        result.error(
                            "SHARE_LAUNCH_FAILED",
                            exc.message ?: "Unable to launch system share sheet.",
                            null,
                        )
                    }
                }
            } catch (exc: Exception) {
                mainHandler.post {
                    result.error(
                        "SHARE_FAILED",
                        exc.message ?: "Failed to prepare file for sharing.",
                        null,
                    )
                }
            }
        }
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private fun hasPersistedWriteAccess(uri: Uri): Boolean {
        return try {
            appContext.contentResolver.persistedUriPermissions.any { perm ->
                perm.uri == uri && perm.isWritePermission
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun formatTreeDisplayName(treeUri: Uri): String {
        return try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            when {
                docId.startsWith("primary:", ignoreCase = true) -> {
                    val rel = docId.substringAfter(':').trim('/')
                    if (rel.isEmpty()) "Internal Storage" else rel
                }
                docId.contains(':') -> {
                    val vol = docId.substringBefore(':')
                    val rel = docId.substringAfter(':').trim('/')
                    if (rel.isEmpty()) vol else "$vol/$rel"
                }
                else -> docId.ifBlank { "Custom Folder" }
            }
        } catch (_: Exception) {
            treeUri.lastPathSegment ?: "Custom Folder"
        }
    }

    private fun pruneStaleShareCache(shareDir: File) {
        val now = System.currentTimeMillis()
        shareDir.listFiles()?.forEach { child ->
            if (child.isFile && (now - child.lastModified()) > SHARE_CACHE_MAX_AGE_MS) {
                child.delete()
            }
        }
    }

    private fun sanitizeFileName(raw: String): String {
        val justName = raw.substringAfterLast('/').substringAfterLast('\\').trim()
        val cleaned = justName.replace(Regex("[^A-Za-z0-9\\u0600-\\u06FF._ -]+"), "_")
        return if (cleaned.isBlank() || cleaned == "." || cleaned == "..") {
            "envoice_master"
        } else {
            cleaned
        }
    }

    private fun ensureFileExtension(name: String, expectedExt: String): String {
        if (expectedExt.isBlank()) return name
        val currentExt = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        return if (currentExt == expectedExt && name.contains('.')) {
            name
        } else {
            "$name.$expectedExt"
        }
    }
}

package com.ateliervoice.studio

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * Native Android Video Audio Extractor & Lossless MP4 Stream-Copy Remuxer.
 *
 * Zero FFmpeg binaries:
 *   1. `probeMedia`: inspects video/audio tracks, HDR, rotation, and sample rate.
 *   2. `extractAudioToWav48k`: decodes any MP4/MOV/M4A/AAC/MP3/Opus audio track
 *      via MediaExtractor + MediaCodec, resamples smoothly to 48 kHz via 4-point
 *      cubic Hermite interpolation when needed, and writes an atomic 48 kHz
 *      32-bit IEEE Float WAV for `libatelier_dsp.so` and Colab T4 AI processing.
 *   3. `remuxVideoWithMasteredWav`: encodes the mastered 48 kHz WAV to AAC-LC
 *      (256 kbps default) via hardware MediaCodec with TPDF dithering and muxes
 *      it with a 100% lossless byte-for-byte copy of the original video stream
 *      (preserving H.264/HEVC/AV1, 4K, HDR10/HLG, and rotation metadata).
 */
class VideoRemuxManager(context: Context) {

    private val appContext: Context = context.applicationContext
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "atelier-video-remux").apply { isDaemon = true }
    }
    private val cancelRequested: AtomicBoolean = AtomicBoolean(false)

    companion object {
        const val TARGET_SAMPLE_RATE = 48000
        const val DEFAULT_AAC_BITRATE_BPS = 320_000
        private const val CODEC_TIMEOUT_US = 10_000L
        private const val DEFAULT_VIDEO_BUF_BYTES = 2 * 1024 * 1024 // 2 MiB for 4K keyframes
    }

    fun cancelActiveJob() {
        cancelRequested.set(true)
    }

    fun shutdown() {
        cancelRequested.set(true)
        executor.shutdownNow()
    }

    fun probeMediaAsync(inputPath: String, result: MethodChannel.Result) {
        executor.execute {
            try {
                val info = probeMediaSync(inputPath)
                postSuccess(result, info)
            } catch (exc: Exception) {
                postError(result, "PROBE_FAILED", exc.message ?: "Failed to probe media file")
            }
        }
    }

    fun extractAudioToWav48kAsync(
        inputPath: String,
        outputWavPath: String,
        result: MethodChannel.Result,
    ) {
        cancelRequested.set(false)
        executor.execute {
            val startedFgs = tryStartProcessingGuard(
                title = "ENvoice",
                text = "Extracting 48 kHz studio audio from media...",
            )
            try {
                val report = extractAudioToWav48kSync(inputPath, outputWavPath)
                postSuccess(result, report)
            } catch (exc: CancelledException) {
                postError(result, "CANCELLED", exc.message ?: "Audio extraction cancelled")
            } catch (exc: Exception) {
                postError(result, "EXTRACT_FAILED", exc.message ?: "Audio extraction failed")
            } finally {
                if (startedFgs) {
                    tryStopProcessingGuard()
                }
            }
        }
    }

    fun remuxVideoWithMasteredWavAsync(
        sourceVideoPath: String,
        masteredWavPath: String,
        outputMp4Path: String,
        audioBitrateKbps: Int,
        trimAudioToVideo: Boolean,
        result: MethodChannel.Result,
    ) {
        cancelRequested.set(false)
        executor.execute {
            val startedFgs = tryStartProcessingGuard(
                title = "ENvoice",
                text = "Remuxing lossless video with 48 kHz studio master...",
            )
            try {
                val bitrateBps = (audioBitrateKbps.coerceIn(128, 320)) * 1000
                val report = remuxVideoWithMasteredWavSync(
                    sourceVideoPath = sourceVideoPath,
                    masteredWavPath = masteredWavPath,
                    outputMp4Path = outputMp4Path,
                    audioBitrateBps = bitrateBps,
                    trimAudioToVideo = trimAudioToVideo,
                )
                postSuccess(result, report)
            } catch (exc: CancelledException) {
                postError(result, "CANCELLED", exc.message ?: "Video remux cancelled")
            } catch (exc: Exception) {
                postError(result, "REMUX_FAILED", exc.message ?: "Video remux failed")
            } finally {
                if (startedFgs) {
                    tryStopProcessingGuard()
                }
            }
        }
    }

    // =========================================================================
    // 1. Media Probe (Video & Audio Track Metadata + HDR / Rotation)
    // =========================================================================

    private fun probeMediaSync(inputPath: String): Map<String, Any?> {
        val file = File(inputPath)
        if (!file.isFile) {
            throw IllegalArgumentException("Media file not found: $inputPath")
        }

        val extractor = MediaExtractor()
        val retriever = MediaMetadataRetriever()
        try {
            extractor.setDataSource(inputPath)
            var videoMime: String? = null
            var audioMime: String? = null
            var width = 0
            var height = 0
            var rotationDegrees = 0
            var sampleRate = 0
            var channelCount = 0
            var audioBitrateKbps: Int? = null
            var durationUs = 0L
            var isHdr = false

            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") && videoMime == null) {
                    videoMime = mime
                    width = fmt.getIntOrDefault(MediaFormat.KEY_WIDTH, 0)
                    height = fmt.getIntOrDefault(MediaFormat.KEY_HEIGHT, 0)
                    rotationDegrees = fmt.getIntOrDefault(MediaFormat.KEY_ROTATION, 0)
                    durationUs = max(durationUs, fmt.getLongOrDefault(MediaFormat.KEY_DURATION, 0L))
                    val colorTransfer = fmt.getIntOrDefault(MediaFormat.KEY_COLOR_TRANSFER, -1)
                    isHdr = (colorTransfer == MediaFormat.COLOR_TRANSFER_ST2084 ||
                        colorTransfer == MediaFormat.COLOR_TRANSFER_HLG)
                } else if (mime.startsWith("audio/") && audioMime == null) {
                    audioMime = mime
                    sampleRate = fmt.getIntOrDefault(MediaFormat.KEY_SAMPLE_RATE, 0)
                    channelCount = fmt.getIntOrDefault(MediaFormat.KEY_CHANNEL_COUNT, 0)
                    val br = fmt.getIntOrDefault(MediaFormat.KEY_BIT_RATE, -1)
                    if (br > 0) {
                        audioBitrateKbps = (br + 500) / 1000
                    }
                    durationUs = max(durationUs, fmt.getLongOrDefault(MediaFormat.KEY_DURATION, 0L))
                }
            }

            try {
                retriever.setDataSource(inputPath)
                val rotStr = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION,
                )
                if (!rotStr.isNullOrBlank()) {
                    rotationDegrees = rotStr.toIntOrNull() ?: rotationDegrees
                }
                if (durationUs <= 0L) {
                    val durMs = retriever.extractMetadata(
                        MediaMetadataRetriever.METADATA_KEY_DURATION,
                    )?.toLongOrNull() ?: 0L
                    durationUs = durMs * 1000L
                }
            } catch (_: Exception) {
                // MediaExtractor values remain valid if retriever metadata is sparse
            }

            return mapOf(
                "path" to inputPath,
                "fileSizeBytes" to file.length(),
                "hasVideo" to (videoMime != null),
                "hasAudio" to (audioMime != null),
                "videoMime" to videoMime,
                "audioMime" to audioMime,
                "width" to width,
                "height" to height,
                "rotationDegrees" to rotationDegrees,
                "isHdr" to isHdr,
                "sampleRate" to sampleRate,
                "channelCount" to channelCount,
                "audioBitrateKbps" to audioBitrateKbps,
                "durationMs" to (durationUs / 1000L),
            )
        } finally {
            extractor.release()
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    // =========================================================================
    // 2. Audio Extraction -> Atomic 48 kHz / 32-bit IEEE Float WAV
    // =========================================================================

    private fun extractAudioToWav48kSync(
        inputPath: String,
        outputWavPath: String,
    ): Map<String, Any> {
        val t0 = System.nanoTime()
        val inFile = File(inputPath)
        if (!inFile.isFile) {
            throw IllegalArgumentException("Source media file not found: $inputPath")
        }

        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var wavWriter: AtomicFloat32WavWriter? = null

        try {
            extractor.setDataSource(inputPath)
            val audioTrackIndex = findTrackByPrefix(extractor, "audio/")
            if (audioTrackIndex < 0) {
                throw IllegalStateException("No audio track found in media file.")
            }

            val trackFormat = extractor.getTrackFormat(audioTrackIndex)
            val audioMime = trackFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Audio track missing MIME type.")
            extractor.selectTrack(audioTrackIndex)

            decoder = MediaCodec.createDecoderByType(audioMime)
            var configuredFloat = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                try {
                    trackFormat.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_FLOAT)
                    decoder.configure(trackFormat, null, null, 0)
                    configuredFloat = true
                } catch (_: Exception) {
                    // OEM decoder rejected float PCM hint; reset cleanly and fall back to default PCM
                    try {
                        decoder.release()
                    } catch (_: Exception) {
                    }
                    decoder = MediaCodec.createDecoderByType(audioMime)
                    val cleanFormat = extractor.getTrackFormat(audioTrackIndex)
                    decoder.configure(cleanFormat, null, null, 0)
                }
            }
            if (!configuredFloat && Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                decoder.configure(trackFormat, null, null, 0)
            }
            decoder.start()

            var srcSampleRate = trackFormat.getIntOrDefault(MediaFormat.KEY_SAMPLE_RATE, TARGET_SAMPLE_RATE)
            var srcChannels = trackFormat.getIntOrDefault(MediaFormat.KEY_CHANNEL_COUNT, 1).coerceAtLeast(1)
            var outChannels = if (srcChannels >= 2) 2 else 1
            var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT

            var resampler: StreamingSincResampler? = null
            var inputDone = false
            var outputDone = false
            val bufferInfo = MediaCodec.BufferInfo()
            var totalOutFrames = 0L

            fun ensureWriterInitialized() {
                if (wavWriter == null) {
                    outChannels = if (srcChannels >= 2) 2 else 1
                    wavWriter = AtomicFloat32WavWriter(
                        finalPath = outputWavPath,
                        sampleRate = TARGET_SAMPLE_RATE,
                        numChannels = outChannels,
                    )
                    resampler = if (srcSampleRate != TARGET_SAMPLE_RATE) {
                        StreamingSincResampler(
                            srcRate = srcSampleRate,
                            dstRate = TARGET_SAMPLE_RATE,
                            channels = outChannels,
                        )
                    } else {
                        null
                    }
                }
            }

            while (!outputDone) {
                checkCancelled()

                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inIndex >= 0) {
                        val inBuf = decoder.getInputBuffer(inIndex)!!
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                inIndex,
                                0,
                                0,
                                0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            val ptsUs = extractor.sampleTime.coerceAtLeast(0L)
                            decoder.queueInputBuffer(inIndex, 0, sampleSize, ptsUs, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIndex = decoder.dequeueOutputBuffer(bufferInfo, CODEC_TIMEOUT_US)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = decoder.outputFormat
                        srcSampleRate = outFmt.getIntOrDefault(MediaFormat.KEY_SAMPLE_RATE, srcSampleRate)
                        srcChannels = outFmt.getIntOrDefault(MediaFormat.KEY_CHANNEL_COUNT, srcChannels)
                            .coerceAtLeast(1)
                        pcmEncoding = outFmt.getIntOrDefault(
                            MediaFormat.KEY_PCM_ENCODING,
                            AudioFormat.ENCODING_PCM_16BIT,
                        )
                    }
                    outIndex >= 0 -> {
                        try {
                            if (bufferInfo.size > 0) {
                                ensureWriterInitialized()
                                val outBuf = decoder.getOutputBuffer(outIndex)!!
                                outBuf.position(bufferInfo.offset)
                                outBuf.limit(bufferInfo.offset + bufferInfo.size)

                                val decoded = decodePcmBufferToFloat(
                                    buf = outBuf,
                                    srcChannels = srcChannels,
                                    targetChannels = outChannels,
                                    pcmEncoding = pcmEncoding,
                                )
                                val framesToWrite = if (resampler != null) {
                                    resampler!!.process(decoded)
                                } else {
                                    decoded
                                }
                                if (framesToWrite.isNotEmpty()) {
                                    wavWriter!!.writeInterleavedFloat(framesToWrite)
                                    totalOutFrames += (framesToWrite.size / outChannels).toLong()
                                }
                            }
                            if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                outputDone = true
                            }
                        } finally {
                            decoder.releaseOutputBuffer(outIndex, false)
                        }
                    }
                }
            }

            if (wavWriter == null || totalOutFrames == 0L) {
                throw IllegalStateException("Audio decoder produced 0 frames.")
            }

            wavWriter!!.finalizeAtomically()
            val elapsedMs = (System.nanoTime() - t0) / 1_000_000.0
            return mapOf(
                "outputWavPath" to outputWavPath,
                "sourceMime" to audioMime,
                "sourceSampleRate" to srcSampleRate,
                "outputSampleRate" to TARGET_SAMPLE_RATE,
                "outputChannels" to outChannels,
                "totalFrames" to totalOutFrames,
                "durationSec" to (totalOutFrames.toDouble() / TARGET_SAMPLE_RATE.toDouble()),
                "elapsedMs" to elapsedMs,
            )
        } catch (exc: Exception) {
            wavWriter?.abortAndCleanup()
            throw exc
        } finally {
            try {
                decoder?.stop()
            } catch (_: Exception) {
            }
            try {
                decoder?.release()
            } catch (_: Exception) {
            }
            extractor.release()
        }
    }

    // =========================================================================
    // 3. Lossless Video Stream-Copy + Hardware AAC-LC 256 kbps MP4 Remuxer
    // =========================================================================

    private fun remuxVideoWithMasteredWavSync(
        sourceVideoPath: String,
        masteredWavPath: String,
        outputMp4Path: String,
        audioBitrateBps: Int,
        trimAudioToVideo: Boolean,
    ): Map<String, Any> {
        val t0 = System.nanoTime()
        if (!File(sourceVideoPath).isFile) {
            throw IllegalArgumentException("Source video not found: $sourceVideoPath")
        }
        if (!File(masteredWavPath).isFile) {
            throw IllegalArgumentException("Mastered WAV not found: $masteredWavPath")
        }

        val outFile = File(outputMp4Path)
        outFile.parentFile?.mkdirs()
        val tmpMp4File = File("$outputMp4Path.atelier_tmp")
        if (tmpMp4File.exists()) {
            tmpMp4File.delete()
        }

        val videoExtractor = MediaExtractor()
        val wavReader = StreamingWavReader()
        var aacEncoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            // 1. Open source video track (compressed stream copied 100% losslessly)
            videoExtractor.setDataSource(sourceVideoPath)
            val videoTrackIndex = findTrackByPrefix(videoExtractor, "video/")
            if (videoTrackIndex < 0) {
                throw IllegalStateException("No video track found in $sourceVideoPath")
            }
            val videoFormat = videoExtractor.getTrackFormat(videoTrackIndex)
            val videoMime = videoFormat.getString(MediaFormat.KEY_MIME) ?: "video/unknown"
            val videoDurationUs = videoFormat.getLongOrDefault(MediaFormat.KEY_DURATION, 0L)
            videoExtractor.selectTrack(videoTrackIndex)

            val rotationDegrees = readVideoRotationDegrees(sourceVideoPath, videoFormat)

            // 2. Open mastered WAV (supports Float32, PCM_24, PCM_16, PCM_32, Extensible)
            wavReader.open(masteredWavPath)
            val wavInfo = wavReader.info
            if (wavInfo.totalFrames <= 0L) {
                throw IllegalStateException("Mastered WAV file is empty.")
            }
            val encChannels = if (wavInfo.numChannels >= 2) 2 else 1
            val wavResampler = if (wavInfo.sampleRate != TARGET_SAMPLE_RATE) {
                StreamingSincResampler(
                    srcRate = wavInfo.sampleRate,
                    dstRate = TARGET_SAMPLE_RATE,
                    channels = encChannels,
                )
            } else {
                null
            }

            // 3. Configure hardware AAC-LC encoder @ 48 kHz / 256 kbps
            val aacInputFormat = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                TARGET_SAMPLE_RATE,
                encChannels,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, audioBitrateBps)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384 * encChannels)
            }

            aacEncoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            aacEncoder.configure(aacInputFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            aacEncoder.start()

            val maxAudioFramesToEncode: Long = if (trimAudioToVideo && videoDurationUs > 0L) {
                (videoDurationUs * TARGET_SAMPLE_RATE.toLong()) / 1_000_000L
            } else {
                Long.MAX_VALUE
            }

            // 4. Prime AAC encoder until INFO_OUTPUT_FORMAT_CHANGED yields exact csd-0 format,
            //    then start MediaMuxer and stream-encode all audio frames directly to disk.
            val pendingAudioPackets = ArrayList<EncodedPacket>(4)
            var aacOutputFormat: MediaFormat? = null
            var muxVideoTrack = -1
            var muxAudioTrack = -1
            var audioPacketsWritten = 0L
            var videoPacketsWritten = 0L
            var lastAudioPtsUs = -1L

            val chunkFrames = 1024
            val floatChunk = FloatArray(chunkFrames * encChannels)
            val pcmQueue = ShortRingQueue(chunkFrames * encChannels * 8)
            var wavEof = false
            var encoderInputEos = false
            var encoderOutputEos = false
            var totalInputFramesQueued = 0L
            val outInfo = MediaCodec.BufferInfo()
            val ditherRng = Random(4829)

            fun startMuxerIfReady(resolvedAacFormat: MediaFormat) {
                if (muxerStarted) return
                muxer = MediaMuxer(
                    tmpMp4File.absolutePath,
                    MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4,
                )
                if (rotationDegrees in setOf(0, 90, 180, 270)) {
                    muxer!!.setOrientationHint(rotationDegrees)
                }
                muxVideoTrack = muxer!!.addTrack(videoFormat)
                muxAudioTrack = muxer!!.addTrack(resolvedAacFormat)
                muxer!!.start()
                muxerStarted = true

                // Flush any AAC packet(s) queued before muxer started
                for (pkt in pendingAudioPackets) {
                    muxer!!.writeSampleData(muxAudioTrack, pkt.data, pkt.info)
                    audioPacketsWritten++
                }
                pendingAudioPackets.clear()
            }

            while (!encoderOutputEos) {
                checkCancelled()

                // Refill PCM short queue from mastered WAV
                while (!wavEof && pcmQueue.size < chunkFrames * encChannels) {
                    val got = wavReader.readFramesFloat(floatChunk, chunkFrames, encChannels)
                    if (got <= 0) {
                        wavEof = true
                        break
                    }
                    val activeSlice = if (got == chunkFrames) {
                        floatChunk
                    } else {
                        floatChunk.copyOf(got * encChannels)
                    }
                    val resampled = wavResampler?.process(activeSlice) ?: activeSlice
                    val framesAvail = resampled.size / encChannels
                    val allowedFrames = min(
                        framesAvail.toLong(),
                        max(0L, maxAudioFramesToEncode - (totalInputFramesQueued + pcmQueue.size / encChannels)),
                    ).toInt()

                    if (allowedFrames <= 0) {
                        wavEof = true
                        break
                    }

                    // Convert Float32 -> Int16 with gentle TPDF dither for clean AAC-LC encoding
                    val sampleCount = allowedFrames * encChannels
                    for (i in 0 until sampleCount) {
                        val s = resampled[i].coerceIn(-1.0f, 1.0f)
                        val dither = (ditherRng.nextFloat() - ditherRng.nextFloat()) / 32768.0f
                        val q = ((s + dither).coerceIn(-1.0f, 1.0f) * 32767.0f)
                            .roundToInt()
                            .coerceIn(-32768, 32767)
                        pcmQueue.push(q.toShort())
                    }
                }

                // Feed PCM16 samples into hardware AAC-LC encoder
                if (!encoderInputEos) {
                    val inIdx = aacEncoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = aacEncoder.getInputBuffer(inIdx)!!
                        inBuf.clear()
                        val maxShorts = min(inBuf.remaining() / 2, pcmQueue.size)
                        val alignedFrames = maxShorts / encChannels
                        val alignedShorts = alignedFrames * encChannels

                        if (alignedShorts > 0) {
                            val ptsUs = (totalInputFramesQueued * 1_000_000L) / TARGET_SAMPLE_RATE.toLong()
                            inBuf.order(ByteOrder.LITTLE_ENDIAN)
                            for (i in 0 until alignedShorts) {
                                inBuf.putShort(pcmQueue.pop())
                            }
                            aacEncoder.queueInputBuffer(inIdx, 0, alignedShorts * 2, ptsUs, 0)
                            totalInputFramesQueued += alignedFrames.toLong()
                        } else if (wavEof) {
                            val eosPtsUs = (totalInputFramesQueued * 1_000_000L) / TARGET_SAMPLE_RATE.toLong()
                            aacEncoder.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                eosPtsUs,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            encoderInputEos = true
                        } else {
                            aacEncoder.queueInputBuffer(inIdx, 0, 0, 0L, 0)
                        }
                    }
                }

                // Drain encoded AAC-LC frames directly into MediaMuxer
                val outIdx = aacEncoder.dequeueOutputBuffer(outInfo, CODEC_TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        aacOutputFormat = aacEncoder.outputFormat
                        startMuxerIfReady(aacOutputFormat!!)
                    }
                    outIdx >= 0 -> {
                        try {
                            val isConfig = (outInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            if (!isConfig && outInfo.size > 0) {
                                val outBuf = aacEncoder.getOutputBuffer(outIdx)!!
                                outBuf.position(outInfo.offset)
                                outBuf.limit(outInfo.offset + outInfo.size)

                                var ptsUs = outInfo.presentationTimeUs.coerceAtLeast(0L)
                                if (ptsUs <= lastAudioPtsUs) {
                                    ptsUs = lastAudioPtsUs + 1L
                                }
                                lastAudioPtsUs = ptsUs

                                val writeInfo = MediaCodec.BufferInfo().apply {
                                    set(
                                        0,
                                        outInfo.size,
                                        ptsUs,
                                        outInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM.inv(),
                                    )
                                }

                                if (muxerStarted) {
                                    outBuf.position(outInfo.offset)
                                    val slice = outBuf.slice()
                                    slice.limit(outInfo.size)
                                    muxer!!.writeSampleData(muxAudioTrack, slice, writeInfo)
                                    audioPacketsWritten++
                                } else {
                                    val copy = ByteBuffer.allocateDirect(outInfo.size)
                                    copy.put(outBuf)
                                    copy.flip()
                                    pendingAudioPackets.add(EncodedPacket(copy, writeInfo))
                                }
                            }

                            if ((outInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                encoderOutputEos = true
                            }
                        } finally {
                            aacEncoder.releaseOutputBuffer(outIdx, false)
                        }
                    }
                }
            }

            if (!muxerStarted || muxVideoTrack < 0) {
                throw IllegalStateException("AAC encoder never produced output format for MP4 muxer.")
            }

            // 5. Lossless byte-for-byte video stream-copy (0 re-encoding, preserves 4K/HDR/HEVC/AV1)
            val initialCap = max(
                DEFAULT_VIDEO_BUF_BYTES,
                videoFormat.getIntOrDefault(MediaFormat.KEY_MAX_INPUT_SIZE, DEFAULT_VIDEO_BUF_BYTES),
            )
            var videoBuf = ByteBuffer.allocateDirect(initialCap)
            val videoBufInfo = MediaCodec.BufferInfo()

            while (true) {
                checkCancelled()
                videoBuf.clear()
                var sampleSize = videoExtractor.readSampleData(videoBuf, 0)
                if (sampleSize < 0) {
                    break
                }

                // Auto-grow buffer safely if a 4K/HDR keyframe exceeds initial allocation
                val exactSize = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    videoExtractor.sampleSize.toInt()
                } else {
                    sampleSize
                }
                if (exactSize > videoBuf.capacity()) {
                    videoBuf = ByteBuffer.allocateDirect(exactSize + 262_144)
                    sampleSize = videoExtractor.readSampleData(videoBuf, 0)
                    if (sampleSize < 0) {
                        break
                    }
                }

                val sampleTimeUs = videoExtractor.sampleTime.coerceAtLeast(0L)
                val extractorFlags = videoExtractor.sampleFlags
                val muxFlags = if ((extractorFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    MediaCodec.BUFFER_FLAG_KEY_FRAME
                } else {
                    0
                }

                videoBufInfo.set(0, sampleSize, sampleTimeUs, muxFlags)
                videoBuf.position(0)
                videoBuf.limit(sampleSize)
                muxer!!.writeSampleData(muxVideoTrack, videoBuf, videoBufInfo)
                videoPacketsWritten++
                videoExtractor.advance()
            }

            // 6. Finalize MP4 cleanly & atomically replace target path
            muxer!!.stop()
            muxer!!.release()
            muxer = null
            muxerStarted = false

            if (outFile.exists()) {
                outFile.delete()
            }
            if (!tmpMp4File.renameTo(outFile)) {
                throw IllegalStateException("Failed to finalize MP4 output at $outputMp4Path")
            }

            val elapsedMs = (System.nanoTime() - t0) / 1_000_000.0
            return mapOf(
                "outputMp4Path" to outputMp4Path,
                "videoMime" to videoMime,
                "videoStreamCopiedLosslessly" to true,
                "rotationDegrees" to rotationDegrees,
                "audioCodec" to "AAC-LC",
                "audioSampleRate" to TARGET_SAMPLE_RATE,
                "audioChannels" to encChannels,
                "audioBitrateKbps" to (audioBitrateBps / 1000),
                "videoPacketsWritten" to videoPacketsWritten,
                "audioPacketsWritten" to audioPacketsWritten,
                "outputSizeBytes" to outFile.length(),
                "elapsedMs" to elapsedMs,
            )
        } catch (exc: Exception) {
            if (muxer != null) {
                if (muxerStarted) {
                    try {
                        muxer!!.stop()
                    } catch (_: Exception) {
                    }
                }
                try {
                    muxer!!.release()
                } catch (_: Exception) {
                }
                muxer = null
            }
            if (tmpMp4File.exists()) {
                tmpMp4File.delete()
            }
            throw exc
        } finally {
            try {
                aacEncoder?.stop()
            } catch (_: Exception) {
            }
            try {
                aacEncoder?.release()
            } catch (_: Exception) {
            }
            wavReader.close()
            videoExtractor.release()
        }
    }

    // =========================================================================
    // Helpers: PCM Decoding, Cubic Resampling, Atomic WAV I/O & Thread Dispatch
    // =========================================================================

    private fun decodePcmBufferToFloat(
        buf: ByteBuffer,
        srcChannels: Int,
        targetChannels: Int,
        pcmEncoding: Int,
    ): FloatArray {
        val dup = buf.slice().order(ByteOrder.LITTLE_ENDIAN)
        val isFloat = (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT)
        val isPcm24 = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            pcmEncoding == AudioFormat.ENCODING_PCM_24BIT_PACKED
        val isPcm32 = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            pcmEncoding == AudioFormat.ENCODING_PCM_32BIT
        val bytesPerSample = when {
            isFloat || isPcm32 -> 4
            isPcm24 -> 3
            else -> 2
        }
        val totalSrcSamples = dup.remaining() / bytesPerSample
        val totalFrames = totalSrcSamples / srcChannels
        if (totalFrames <= 0) {
            return FloatArray(0)
        }

        val out = FloatArray(totalFrames * targetChannels)
        val frameVals = FloatArray(srcChannels)

        for (f in 0 until totalFrames) {
            for (c in 0 until srcChannels) {
                frameVals[c] = when {
                    isFloat -> {
                        val v = dup.float
                        if (v.isFinite()) v else 0.0f
                    }
                    isPcm32 -> {
                        (dup.int.toDouble() / 2147483648.0).toFloat()
                    }
                    isPcm24 -> {
                        val b0 = dup.get().toInt() and 0xFF
                        val b1 = dup.get().toInt() and 0xFF
                        val b2 = dup.get().toInt() and 0xFF
                        var v = b0 or (b1 shl 8) or (b2 shl 16)
                        if ((v and 0x00800000) != 0) {
                            v = v or -0x1000000
                        }
                        (v.toDouble() / 8388608.0).toFloat()
                    }
                    else -> {
                        dup.short.toFloat() / 32768.0f
                    }
                }
            }

            val dst = f * targetChannels
            if (targetChannels == 1) {
                if (srcChannels == 1) {
                    out[dst] = frameVals[0]
                } else {
                    var sum = 0.0f
                    for (c in 0 until srcChannels) sum += frameVals[c]
                    out[dst] = sum / srcChannels.toFloat()
                }
            } else {
                if (srcChannels == 1) {
                    out[dst] = frameVals[0]
                    out[dst + 1] = frameVals[0]
                } else if (srcChannels == 2) {
                    out[dst] = frameVals[0]
                    out[dst + 1] = frameVals[1]
                } else {
                    var sumL = 0.0f
                    var sumR = 0.0f
                    var cntL = 0
                    var cntR = 0
                    for (c in 0 until srcChannels) {
                        if ((c and 1) == 0) {
                            sumL += frameVals[c]
                            cntL++
                        } else {
                            sumR += frameVals[c]
                            cntR++
                        }
                    }
                    out[dst] = sumL / max(1, cntL).toFloat()
                    out[dst + 1] = sumR / max(1, cntR).toFloat()
                }
            }
        }
        return out
    }

    private fun readVideoRotationDegrees(path: String, videoFormat: MediaFormat): Int {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            val rot = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
            val parsed = rot?.toIntOrNull()
            if (parsed != null) {
                return parsed
            }
        } catch (_: Exception) {
            // Fall back to MediaFormat KEY_ROTATION
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
        return videoFormat.getIntOrDefault(MediaFormat.KEY_ROTATION, 0)
    }

    private fun findTrackByPrefix(extractor: MediaExtractor, mimePrefix: String): Int {
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith(mimePrefix)) {
                return i
            }
        }
        return -1
    }

    private fun checkCancelled() {
        if (cancelRequested.get()) {
            throw CancelledException("Operation cancelled by user.")
        }
    }

    private fun tryStartProcessingGuard(title: String, text: String): Boolean {
        return try {
            AtelierMediaProcessingService.start(appContext, title, text)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun tryStopProcessingGuard() {
        try {
            AtelierMediaProcessingService.stop(appContext)
        } catch (_: Exception) {
        }
    }

    private fun postSuccess(result: MethodChannel.Result, payload: Any?) {
        mainHandler.post { result.success(payload) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    private class CancelledException(message: String) : RuntimeException(message)

    private data class EncodedPacket(
        val data: ByteBuffer,
        val info: MediaCodec.BufferInfo,
    )

    private fun MediaFormat.getIntOrDefault(key: String, defaultValue: Int): Int {
        return if (containsKey(key)) getInteger(key) else defaultValue
    }

    private fun MediaFormat.getLongOrDefault(key: String, defaultValue: Long): Long {
        return if (containsKey(key)) getLong(key) else defaultValue
    }
}

/**
 * Studio-Grade 32-Tap Kaiser-Windowed Sinc Resampler (beta = 7.0, >72 dB stopband
 * attenuation, automatic anti-aliasing cutoff when downsampling, continuous
 * double-precision phase across streaming chunks).
 *
 * Eliminates high-frequency rolloff and aliasing artifacts during 44.1 kHz /
 * 32 kHz / 96 kHz <-> 48 kHz conversion for audio and MP4 video tracks.
 */
private class StreamingSincResampler(
    srcRate: Int,
    dstRate: Int,
    private val channels: Int,
) {
    private companion object {
        const val HALF_TAPS = 16 // 32 taps total (-15..+16)
        const val HISTORY_FRAMES = HALF_TAPS * 2
        const val KAISER_BETA = 7.0

        fun besselI0(x: Double): Double {
            var sum = 1.0
            var term = 1.0
            val halfX = 0.5 * x
            for (k in 1..20) {
                term *= (halfX / k.toDouble())
                sum += term * term
            }
            return sum
        }
    }

    private val step: Double = srcRate.toDouble() / dstRate.toDouble()
    // Automatic Nyquist low-pass scaling prevents aliasing whenever downsampling (srcRate > dstRate)
    private val cutoffScale: Double = min(1.0, dstRate.toDouble() / srcRate.toDouble()) * 0.96
    private val invI0Beta: Double = 1.0 / besselI0(KAISER_BETA)
    private var phase: Double = 0.0
    private val history = FloatArray(HISTORY_FRAMES * channels)
    private var historyInitialized = false
    private val weights = DoubleArray(HALF_TAPS * 2)

    fun process(inputInterleaved: FloatArray): FloatArray {
        val inFrames = inputInterleaved.size / channels
        if (inFrames <= 0) {
            return FloatArray(0)
        }

        if (!historyInitialized) {
            for (h in 0 until HISTORY_FRAMES) {
                for (c in 0 until channels) {
                    history[h * channels + c] = inputInterleaved[c]
                }
            }
            historyInitialized = true
        }

        val combinedFrames = HISTORY_FRAMES + inFrames
        val combined = FloatArray(combinedFrames * channels)
        System.arraycopy(history, 0, combined, 0, history.size)
        System.arraycopy(inputInterleaved, 0, combined, history.size, inputInterleaved.size)

        val estOutFrames = ((inFrames.toDouble() / step) + 16.0).toInt().coerceAtLeast(16)
        var out = FloatArray(estOutFrames * channels)
        var outCount = 0

        // Valid window so center index `i` has taps [i - (HALF_TAPS - 1) .. i + HALF_TAPS]
        val startOffset = HALF_TAPS.toDouble()
        val limit = (combinedFrames - HALF_TAPS).toDouble()
        var pos = startOffset + phase

        while (pos < limit) {
            val center = pos.toInt()
            val frac = pos - center.toDouble()

            if ((outCount + 1) * channels > out.size) {
                out = out.copyOf(out.size * 2)
            }

            // Compute normalized 32-tap Kaiser-windowed sinc kernel for current fractional phase
            var wSum = 0.0
            for (t in 0 until (HALF_TAPS * 2)) {
                val k = t - (HALF_TAPS - 1) // -15 .. +16
                val dx = frac - k.toDouble()
                val sx = dx * cutoffScale
                val sinc = if (abs(sx) < 1e-12) {
                    cutoffScale
                } else {
                    cutoffScale * (sin(PI * sx) / (PI * sx))
                }
                val r = dx / HALF_TAPS.toDouble()
                val win = if (abs(r) >= 1.0) {
                    0.0
                } else {
                    besselI0(KAISER_BETA * sqrt(max(0.0, 1.0 - r * r))) * invI0Beta
                }
                val w = sinc * win
                weights[t] = w
                wSum += w
            }
            val invSum = if (abs(wSum) > 1e-12) (1.0 / wSum) else 1.0

            val dstBase = outCount * channels
            for (c in 0 until channels) {
                var acc = 0.0
                for (t in 0 until (HALF_TAPS * 2)) {
                    val sampleIdx = center + (t - (HALF_TAPS - 1))
                    acc += weights[t] * combined[sampleIdx * channels + c].toDouble()
                }
                out[dstBase + c] = (acc * invSum).toFloat()
            }

            outCount++
            pos += step
        }

        // Preserve continuous fractional phase into next chunk
        phase = pos - (combinedFrames - HALF_TAPS).toDouble()

        System.arraycopy(
            combined,
            (combinedFrames - HISTORY_FRAMES) * channels,
            history,
            0,
            HISTORY_FRAMES * channels,
        )

        return out.copyOf(outCount * channels)
    }
}

/**
 * Atomic 58-byte IEEE Float32 WAV writer matching `dsp_wav_io.hpp`.
 */
private class AtomicFloat32WavWriter(
    private val finalPath: String,
    private val sampleRate: Int,
    private val numChannels: Int,
) {
    private val tmpFile = File("$finalPath.atelier_tmp")
    private var bos: BufferedOutputStream? = null
    private var framesWritten: Long = 0L

    init {
        File(finalPath).parentFile?.mkdirs()
        bos = BufferedOutputStream(FileOutputStream(tmpFile), 65536)
        // Reserve 58-byte IEEE_FLOAT header (RIFF + fmt[18] + fact[12] + data[8])
        bos!!.write(ByteArray(58))
    }

    fun writeInterleavedFloat(samples: FloatArray) {
        val stream = bos ?: throw IllegalStateException("WAV writer already closed")
        val bytes = ByteArray(samples.size * 4)
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        for (s in samples) {
            bb.putFloat(if (s.isFinite()) s else 0.0f)
        }
        stream.write(bytes)
        framesWritten += (samples.size / numChannels).toLong()
    }

    fun finalizeAtomically() {
        bos?.flush()
        bos?.close()
        bos = null

        val dataBytes = framesWritten * numChannels.toLong() * 4L
        if (dataBytes > 0xFFFF0000L) {
            abortAndCleanup()
            throw IllegalStateException("WAV output exceeded 4 GiB RIFF size limit.")
        }

        val blockAlign = numChannels * 4
        val byteRate = sampleRate * blockAlign
        val hdr = ByteBuffer.allocate(58).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt((50L + dataBytes).toInt())
            put("WAVE".toByteArray(Charsets.US_ASCII))
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putInt(18)
            putShort(3) // WAVE_FORMAT_IEEE_FLOAT
            putShort(numChannels.toShort())
            putInt(sampleRate)
            putInt(byteRate)
            putShort(blockAlign.toShort())
            putShort(32)
            putShort(0) // cbSize
            put("fact".toByteArray(Charsets.US_ASCII))
            putInt(4)
            putInt(framesWritten.toInt())
            put("data".toByteArray(Charsets.US_ASCII))
            putInt(dataBytes.toInt())
        }.array()

        RandomAccessFile(tmpFile, "rw").use { raf ->
            raf.seek(0L)
            raf.write(hdr)
            raf.fd.sync()
        }

        val finalFile = File(finalPath)
        if (finalFile.exists()) {
            finalFile.delete()
        }
        if (!tmpFile.renameTo(finalFile)) {
            abortAndCleanup()
            throw IllegalStateException("Failed atomic WAV rename to $finalPath")
        }
    }

    fun abortAndCleanup() {
        try {
            bos?.close()
        } catch (_: Exception) {
        }
        bos = null
        if (tmpFile.exists()) {
            tmpFile.delete()
        }
    }
}

private data class SimpleWavInfo(
    val sampleRate: Int,
    val numChannels: Int,
    val bitsPerSample: Int,
    val audioFormat: Int,
    val totalFrames: Long,
)

/**
 * Pure-Kotlin Streaming WAV Reader (PCM 16/24/32 + IEEE Float32 + WAVE_EXTENSIBLE)
 * for feeding mastered 48 kHz WAVs directly into Android's hardware AAC-LC encoder.
 */
private class StreamingWavReader {
    private var bis: BufferedInputStream? = null
    private var blockAlign = 0
    private var framesRead = 0L
    var info: SimpleWavInfo = SimpleWavInfo(48000, 1, 32, 3, 0L)
        private set

    fun open(path: String) {
        close()
        val file = File(path)
        val fileSize = file.length()
        if (!file.isFile || fileSize < 44L) {
            throw IllegalArgumentException("Invalid WAV file: $path")
        }

        var fmtTag = 0
        var channels = 0
        var sampleRate = 0
        var bits = 0
        var align = 0
        var dataOffset = -1L
        var dataBytes = 0L

        RandomAccessFile(file, "r").use { raf ->
            val riff = ByteArray(12)
            raf.readFully(riff)
            val riffId = String(riff, 0, 4, Charsets.US_ASCII)
            val waveId = String(riff, 8, 4, Charsets.US_ASCII)
            if (riffId != "RIFF" || waveId != "WAVE") {
                throw IllegalArgumentException("File is not a valid RIFF/WAVE container: $path")
            }

            val hdr = ByteArray(8)
            while (raf.filePointer + 8L <= fileSize) {
                raf.readFully(hdr)
                val chunkId = String(hdr, 0, 4, Charsets.US_ASCII)
                val chunkSize = ByteBuffer.wrap(hdr, 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
                val dataStart = raf.filePointer
                val nextPos = dataStart + chunkSize + (chunkSize and 1L)

                if (chunkId == "fmt " && chunkSize >= 16L) {
                    val toRead = min(chunkSize, 40L).toInt()
                    val fmtBytes = ByteArray(toRead)
                    raf.readFully(fmtBytes)
                    val bb = ByteBuffer.wrap(fmtBytes).order(ByteOrder.LITTLE_ENDIAN)
                    fmtTag = bb.short.toInt() and 0xFFFF
                    channels = bb.short.toInt() and 0xFFFF
                    sampleRate = bb.int
                    bb.int // byteRate
                    align = bb.short.toInt() and 0xFFFF
                    bits = bb.short.toInt() and 0xFFFF

                    if (fmtTag == 0xFFFE && toRead >= 40) {
                        val subTag = ByteBuffer.wrap(fmtBytes, 24, 2).order(ByteOrder.LITTLE_ENDIAN).short.toInt() and 0xFFFF
                        fmtTag = subTag
                    }
                } else if (chunkId == "data") {
                    dataOffset = dataStart
                    dataBytes = min(chunkSize, max(0L, fileSize - dataStart))
                    if (align > 0) break
                }

                if (nextPos > fileSize) break
                raf.seek(nextPos)
            }
        }

        val validPcm = (fmtTag == 1) && (bits == 16 || bits == 24 || bits == 32)
        val validFlt = (fmtTag == 3) && (bits == 32)
        if ((!validPcm && !validFlt) || channels !in 1..8 || sampleRate < 8000 || align <= 0 || dataOffset < 0L) {
            throw IllegalArgumentException("Unsupported WAV format in $path (tag=$fmtTag, bits=$bits, ch=$channels, sr=$sampleRate)")
        }

        blockAlign = align
        framesRead = 0L
        info = SimpleWavInfo(
            sampleRate = sampleRate,
            numChannels = channels,
            bitsPerSample = bits,
            audioFormat = fmtTag,
            totalFrames = dataBytes / align.toLong(),
        )

        val fis = FileInputStream(file)
        fis.channel.position(dataOffset)
        bis = BufferedInputStream(fis, 65536)
    }

    fun readFramesFloat(outInterleaved: FloatArray, maxFrames: Int, targetChannels: Int): Int {
        val stream = bis ?: return -1
        val remaining = info.totalFrames - framesRead
        if (remaining <= 0L) return 0

        val framesToRead = min(remaining, maxFrames.toLong()).toInt()
        val rawBytes = ByteArray(framesToRead * blockAlign)
        var totalBytesRead = 0
        while (totalBytesRead < rawBytes.size) {
            val n = stream.read(rawBytes, totalBytesRead, rawBytes.size - totalBytesRead)
            if (n <= 0) break
            totalBytesRead += n
        }

        val gotFrames = totalBytesRead / blockAlign
        val srcCh = info.numChannels
        val bps = info.bitsPerSample / 8
        val frameVals = FloatArray(srcCh)

        for (f in 0 until gotFrames) {
            val base = f * blockAlign
            for (c in 0 until srcCh) {
                val p = base + c * bps
                frameVals[c] = decodeSample(rawBytes, p)
            }
            val dst = f * targetChannels
            if (targetChannels == 1) {
                if (srcCh == 1) {
                    outInterleaved[dst] = frameVals[0]
                } else {
                    var sum = 0.0f
                    for (c in 0 until srcCh) sum += frameVals[c]
                    outInterleaved[dst] = sum / srcCh.toFloat()
                }
            } else {
                if (srcCh == 1) {
                    outInterleaved[dst] = frameVals[0]
                    outInterleaved[dst + 1] = frameVals[0]
                } else {
                    outInterleaved[dst] = frameVals[0]
                    outInterleaved[dst + 1] = frameVals[1]
                }
            }
        }

        framesRead += gotFrames.toLong()
        return gotFrames
    }

    private fun decodeSample(buf: ByteArray, offset: Int): Float {
        if (info.audioFormat == 3) {
            val bits = (buf[offset].toInt() and 0xFF) or
                ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                ((buf[offset + 3].toInt() and 0xFF) shl 24)
            val f = java.lang.Float.intBitsToFloat(bits)
            return if (f.isFinite()) f else 0.0f
        }
        return when (info.bitsPerSample) {
            16 -> {
                val s = ((buf[offset].toInt() and 0xFF) or (buf[offset + 1].toInt() shl 8)).toShort()
                s.toFloat() / 32768.0f
            }
            24 -> {
                var v = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16)
                if ((v and 0x00800000) != 0) {
                    v = v or -0x1000000
                }
                (v.toDouble() / 8388608.0).toFloat()
            }
            else -> {
                val v = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    (buf[offset + 3].toInt() shl 24)
                (v.toDouble() / 2147483648.0).toFloat()
            }
        }
    }

    fun close() {
        try {
            bis?.close()
        } catch (_: Exception) {
        }
        bis = null
    }
}

/** Simple fixed-growth FIFO queue for Int16 PCM samples feeding MediaCodec AAC encoder. */
private class ShortRingQueue(initialCapacity: Int) {
    private var buf = ShortArray(initialCapacity.coerceAtLeast(256))
    private var head = 0
    private var tail = 0
    var size = 0
        private set

    fun push(value: Short) {
        if (size == buf.size) {
            val next = ShortArray(buf.size * 2)
            val first = buf.size - head
            System.arraycopy(buf, head, next, 0, first)
            System.arraycopy(buf, 0, next, first, head)
            buf = next
            head = 0
            tail = size
        }
        buf[tail] = value
        tail = (tail + 1) % buf.size
        size++
    }

    fun pop(): Short {
        val v = buf[head]
        head = (head + 1) % buf.size
        size--
        return v
    }
}

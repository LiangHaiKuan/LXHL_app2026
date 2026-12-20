package com.lhk.c3_4g_production_tool

import android.content.ContentValues
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipInputStream
import kotlin.math.PI
import kotlin.math.sin

class MainActivity : FlutterActivity() {
    private val channelName = "c3_4g/native_audio"
    private val updaterChannelName = "common/native_updater"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 通用基础模块 · 软件更新：解压 zip 取 apk + 调系统安装器。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "extractApk" -> {
                        val zipPath = call.argument<String>("zipPath")
                        val outDir = call.argument<String>("outDir")
                        if (zipPath == null || zipPath.isBlank() ||
                            outDir == null || outDir.isBlank()
                        ) {
                            result.error("ARG", "zipPath/outDir 不能为空", null)
                        } else {
                            Thread {
                                try {
                                    result.success(extractApkFromZip(zipPath, outDir))
                                } catch (e: Exception) {
                                    result.error("EXTRACT", e.message ?: "解压升级包失败", null)
                                }
                            }.start()
                        }
                    }
                    "installApk" -> {
                        val apkPath = call.argument<String>("apkPath")
                        if (apkPath == null || apkPath.isBlank()) {
                            result.error("ARG", "apkPath 不能为空", null)
                        } else {
                            try {
                                installApkFile(apkPath)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("INSTALL", e.message ?: "调起系统安装器失败", null)
                            }
                        }
                    }
                    "exportApk" -> {
                        val apkPath = call.argument<String>("apkPath")
                        val fileName = call.argument<String>("fileName")
                        if (apkPath == null || apkPath.isBlank()) {
                            result.error("ARG", "apkPath 不能为空", null)
                        } else {
                            Thread {
                                try {
                                    result.success(exportApkToDownloads(apkPath, fileName))
                                } catch (e: Exception) {
                                    result.error("EXPORT", e.message ?: "导出 APK 失败", null)
                                }
                            }.start()
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // CSV 第一行 #meta 用：原始手机型号（Build.MODEL）等。
                    "getDeviceInfo" -> {
                        result.success(mapOf(
                            "model" to (Build.MODEL ?: ""),
                            "manufacturer" to (Build.MANUFACTURER ?: ""),
                            "brand" to (Build.BRAND ?: "")
                        ))
                    }
                    "decodeToPcm" -> {
                        val input = call.argument<String>("inputPath")
                        val output = call.argument<String>("outputPath")
                        // limitMs > 0 表示"只解前面这么多毫秒"。
                        // 老化验收的整段录音 300 秒，全量解码要落 28MB PCM 再读，
                        // 裁 20 秒就够分析（2秒静音+1秒1kHz 能覆盖 6 个周期）。
                        val limitMs = call.argument<Int>("limitMs") ?: 0
                        if (input.isNullOrBlank() || output.isNullOrBlank()) {
                            result.error("ARG", "inputPath/outputPath 不能为空", null)
                        } else {
                            Thread {
                                try {
                                    val info = decodeToPcm(input, output, limitMs)
                                    result.success(info)
                                } catch (e: Exception) {
                                    result.error("DECODE", e.message, null)
                                }
                            }.start()
                        }
                    }
                    "playTone" -> {
                        val frequency = call.argument<Int>("frequency") ?: 1000
                        val durationMs = call.argument<Int>("durationMs") ?: 2000
                        Thread {
                            try {
                                playTone(frequency, durationMs)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("PLAY", e.message, null)
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun decodeToPcm(inputPath: String, outputPath: String, limitMs: Int = 0): Map<String, Any> {
        val extractor = MediaExtractor()
        extractor.setDataSource(inputPath)
        var trackIndex = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val f = extractor.getTrackFormat(i)
            if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                trackIndex = i
                format = f
                break
            }
        }
        if (trackIndex < 0 || format == null) {
            extractor.release()
            throw IllegalStateException("未找到音频轨道")
        }
        extractor.selectTrack(trackIndex)
        extractor.seekTo(0, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

        val mime = format.getString(MediaFormat.KEY_MIME)!!
        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(format, null, null, 0)
        codec.start()
        val out = DataOutputStream(FileOutputStream(File(outputPath)))
        val bufferInfo = MediaCodec.BufferInfo()
        var inputDone = false
        var outputDone = false
        var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)

        // 只解前 limitMs 毫秒：按 16bit PCM 算字节上限，达到就停。
        fun bytesFor(ms: Int, sr: Int, ch: Int): Long =
            if (ms <= 0) 0L else sr.toLong() * ch * 2L * ms / 1000L
        var limitBytes = bytesFor(limitMs, sampleRate, channelCount)
        var written = 0L

        try {
            while (!outputDone) {
                if (!inputDone) {
                    val inputIndex = codec.dequeueInputBuffer(10000)
                    if (inputIndex >= 0) {
                        val inputBuffer = codec.getInputBuffer(inputIndex)!!
                        val size = extractor.readSampleData(inputBuffer, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(
                                inputIndex, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(
                                inputIndex, 0, size, extractor.sampleTime, 0
                            )
                            extractor.advance()
                        }
                    }
                }

                val outputIndex = codec.dequeueOutputBuffer(bufferInfo, 10000)
                when {
                    outputIndex >= 0 -> {
                        val outputBuffer = codec.getOutputBuffer(outputIndex)!!
                        outputBuffer.position(bufferInfo.offset)
                        outputBuffer.limit(bufferInfo.offset + bufferInfo.size)
                        val bytes = ByteArray(bufferInfo.size)
                        outputBuffer.get(bytes)
                        out.write(bytes)
                        written += bytes.size
                        codec.releaseOutputBuffer(outputIndex, false)
                        if (limitBytes > 0 && written >= limitBytes) {
                            // 够长了，后面的不用再解——这正是"裁剪"省下来的时间。
                            outputDone = true
                        } else if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                    }
                    outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val newFormat = codec.outputFormat
                        sampleRate = newFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channelCount = newFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        limitBytes = bytesFor(limitMs, sampleRate, channelCount)
                    }
                    outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        // 继续等待输出。
                    }
                }
            }
        } finally {
            out.flush()
            out.close()
            codec.stop()
            codec.release()
            extractor.release()
        }
        return mapOf(
            "sampleRate" to sampleRate,
            "channels" to channelCount,
            "pcmPath" to outputPath
        )
    }

    /**
     * 流式解压 zip，只取第一个 .apk 写到 outDir 下（不把整包读进内存，防 zip slip）。
     */
    private fun extractApkFromZip(zipPath: String, outDir: String): String {
        val destDir = File(outDir)
        if (!destDir.exists() && !destDir.mkdirs()) {
            throw IllegalStateException("无法创建解压目录：$outDir")
        }
        val canonicalDir = destDir.canonicalFile
        var extracted: File? = null
        ZipInputStream(BufferedInputStream(FileInputStream(File(zipPath)))).use { zis ->
            while (true) {
                val entry = zis.nextEntry ?: break
                if (entry.isDirectory) continue
                val name = entry.name.replace('\\', '/')
                if (!name.lowercase().endsWith(".apk")) continue
                val baseName = name.substringAfterLast('/')
                if (baseName.isEmpty() || baseName.contains("..")) continue
                val target = File(canonicalDir, baseName)
                if (!target.canonicalPath.startsWith(canonicalDir.canonicalPath + File.separator)) {
                    throw IllegalStateException("压缩包内路径非法：${entry.name}")
                }
                target.outputStream().use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = zis.read(buf)
                        if (n <= 0) break
                        out.write(buf, 0, n)
                    }
                }
                extracted = target
                break
            }
        }
        val apk = extracted ?: throw IllegalStateException("压缩包里没有 .apk 文件")
        if (!apk.exists() || apk.length() <= 0L) {
            throw IllegalStateException("解压出的 APK 是空文件")
        }
        return apk.absolutePath
    }

    /**
     * 调系统安装器安装 APK（Android 不允许静默安装，用户需在系统弹窗点「安装」）。
     * 通过 FileProvider 暴露缓存目录里的 apk，authority = ${applicationId}.fileprovider。
     */
    private fun installApkFile(apkPath: String) {
        val apk = File(apkPath)
        if (!apk.exists()) {
            throw IllegalStateException("安装包不存在：$apkPath")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            settings.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settings)
            throw IllegalStateException("请先允许本应用安装未知应用，授权后再点一次安装")
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    /**
     * 把解压出的 APK 导出到手机「下载」目录（不安装）。
     * Android 10+ 走 MediaStore（不需要存储权限）；旧系统写公共 Downloads，
     * 没有权限时退回到应用自己的外部下载目录。
     */
    private fun exportApkToDownloads(apkPath: String, rawName: String?): String {
        val src = File(apkPath)
        if (!src.exists() || src.length() <= 0L) {
            throw IllegalStateException("APK 文件不存在或为空：$apkPath")
        }
        val nameRaw = rawName?.takeIf { it.isNotBlank() } ?: src.name
        val fileName = sanitizeApkName(nameRaw)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/vnd.android.package-archive")
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法在下载目录创建文件")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    src.inputStream().use { input -> input.copyTo(out, 64 * 1024) }
                } ?: throw IllegalStateException("无法写入下载目录")
                val done = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                throw e
            }
            return "${Environment.DIRECTORY_DOWNLOADS}/$fileName"
        }
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        return try {
            writeApkToDir(src, dir, fileName).absolutePath
        } catch (e: SecurityException) {
            val fallback = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                ?: throw IllegalStateException("没有可用的下载目录：${e.message}")
            writeApkToDir(src, fallback, fileName).absolutePath
        }
    }

    private fun writeApkToDir(src: File, dir: File, fileName: String): File {
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("无法创建目录：${dir.absolutePath}")
        }
        val target = File(dir, fileName)
        src.inputStream().use { input ->
            target.outputStream().use { out -> input.copyTo(out, 64 * 1024) }
        }
        if (!target.exists() || target.length() <= 0L) {
            throw IllegalStateException("导出 APK 失败：目标文件为空")
        }
        return target
    }

    private fun sanitizeApkName(raw: String): String {
        val base = raw.substringAfterLast('/').substringAfterLast('\\').trim()
        var name = if (base.isEmpty()) "upgrade.apk" else base
        if (!name.lowercase().endsWith(".apk")) name += ".apk"
        val cleaned = buildString {
            for (ch in name) {
                val bad = ch.code < 0x20 || ch.code == 0x7F || ch == '/' || ch == '\\' ||
                    ch == ':' || ch == '*' || ch == '?' || ch == '"' || ch == '<' ||
                    ch == '>' || ch == '|'
                append(if (bad) '_' else ch)
            }
        }
        return if (cleaned.lowercase().endsWith(".apk")) cleaned else "$cleaned.apk"
    }

    private fun playTone(frequency: Int, durationMs: Int) {
        val sampleRate = 48000
        val sampleCount = sampleRate * durationMs / 1000
        val pcm = ShortArray(sampleCount)
        for (i in 0 until sampleCount) {
            val angle = 2.0 * PI * frequency * i / sampleRate
            pcm[i] = (sin(angle) * 0.35 * Short.MAX_VALUE).toInt().toShort()
        }

        val audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
        audioManager.isSpeakerphoneOn = true
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(pcm.size * 2)
            .build()
        track.write(pcm, 0, pcm.size)
        track.play()
        val sleepMs = durationMs.toLong() + 100
        Thread.sleep(sleepMs)
        track.stop()
        track.release()
    }
}

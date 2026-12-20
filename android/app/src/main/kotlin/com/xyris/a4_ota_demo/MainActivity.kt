package com.xyris.a4_ota_demo

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.util.zip.ZipInputStream

class MainActivity : FlutterActivity() {
    // 通用基础模块 · 软件更新：解压 zip 取 apk + 调系统安装器 + 导出 APK
    private val updaterChannelName = "common/native_updater"

    // 本机设备信息（CSV #meta 的 device / phone_model 用，同 C3-4G 设备标识规则）
    private val deviceChannelName = "batch_ota/native_device"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(
                        mapOf("model" to (Build.MODEL ?: ""))
                    )
                    else -> result.notImplemented()
                }
            }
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
}

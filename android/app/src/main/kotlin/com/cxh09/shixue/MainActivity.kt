package com.cxh09.shixue

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.ConnectivityManager
import android.net.NetworkInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.util.Base64
import androidx.core.content.FileProvider
import android.graphics.Color
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val channelName = "shixue/native"
    private var channel: MethodChannel? = null

    /* ---------- 选图 ---------- */
    private var pendingImageResult: MethodChannel.Result? = null
    private var cameraFile: File? = null

    /* ---------- 导出 / 导入 ---------- */
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: String? = null
    private var pendingImportResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // 在 Flutter 首帧前确定方向：平板锁定横屏，手机锁定竖屏，
        // 避免应用启动后再旋转导致首帧按旧尺寸布局。
        val smallestWidth = resources.configuration.smallestScreenWidthDp
        requestedOrientation = if (smallestWidth >= 600) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        super.onCreate(savedInstanceState)
        // 等价于新版模板的 enableEdgeToEdge()：用 WindowInsetsController 声明式接管系统栏
        // （窗口获得 APPEARANCE_CONTROLLED），并把对比度遮罩关掉。
        // 否则小米系 ROM 会在状态栏上强制压约 26% 黑色遮罩，浅色模式表现为灰底。
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        WindowCompat.getInsetsController(window, window.decorView)
            .isAppearanceLightStatusBars = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "pickImage" -> handlePickImage(call.argument<String>("source") ?: "gallery", result)
                    "share" -> handleShare(call.argument<String>("text") ?: "", result)
                    "exportFile" -> handleExport(
                        call.argument<String>("name") ?: "shixue-data.json",
                        call.argument<String>("content") ?: "",
                        result
                    )
                    "importFile" -> handleImport(result)
                    "deviceInfo" -> result.success(deviceInfo())
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                result.error("native", e.message ?: "native error", null)
            }
        }
    }

    /* ======================= 设备能力探测 ======================= */

    private fun hasSpeechService(): Boolean {
        // 语音识别由 App 端录音后调用腾讯云一句话识别，不依赖系统语音服务，
        // 有麦克风和网络即可使用
        return true
    }

    /* ======================= 选图 ======================= */

    private fun handlePickImage(source: String, result: MethodChannel.Result) {
        if (pendingImageResult != null) {
            result.error("image", "正在选择图片，请稍候", null)
            return
        }
        pendingImageResult = result
        if (source == "camera") openCamera() else openGallery()
    }

    private fun openGallery() {
        try {
            val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                type = "image/*"
                addCategory(Intent.CATEGORY_OPENABLE)
            }
            startActivityForResult(Intent.createChooser(intent, "选择图片"), REQ_PICK_GALLERY)
        } catch (e: Throwable) {
            finishImageError("无法打开相册")
        }
    }

    private fun openCamera() {
        try {
            val dir = File(cacheDir, "camera")
            if (!dir.exists()) dir.mkdirs()
            val file = File(dir, "shot_${System.currentTimeMillis()}.jpg")
            cameraFile = file
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            }
            if (intent.resolveActivity(packageManager) == null) {
                finishImageError("没有找到相机应用")
                return
            }
            startActivityForResult(intent, REQ_TAKE_PHOTO)
        } catch (e: Throwable) {
            finishImageError("无法打开相机")
        }
    }

    private fun finishImage(value: String?) {
        val r = pendingImageResult
        pendingImageResult = null
        if (r != null) {
            try {
                r.success(value)
            } catch (_: Throwable) {
            }
        }
    }

    private fun finishImageError(msg: String) {
        val r = pendingImageResult
        pendingImageResult = null
        if (r != null) {
            try {
                r.error("image", msg, null)
            } catch (_: Throwable) {
            }
        }
    }

    private fun processImage(uri: Uri) {
        Thread {
            try {
                val cr = contentResolver
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                    finishImageError("无法读取这张图片")
                    return@Thread
                }
                var sample = 1
                var longest = maxOf(bounds.outWidth, bounds.outHeight)
                while (longest / sample > 2560) sample *= 2
                val opts = BitmapFactory.Options().apply {
                    inSampleSize = sample
                    inPreferredConfig = Bitmap.Config.ARGB_8888
                }
                var bmp: Bitmap = cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
                    ?: run {
                        finishImageError("无法读取这张图片")
                        return@Thread
                    }
                var orientation = ExifInterface.ORIENTATION_NORMAL
                try {
                    cr.openInputStream(uri)?.use { ins ->
                        val ex = ExifInterface(ins)
                        orientation = ex.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
                    }
                } catch (_: Throwable) {
                }
                val matrix = Matrix()
                when (orientation) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                    ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                    ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
                    ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
                    ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
                    ExifInterface.ORIENTATION_TRANSPOSE -> {
                        matrix.postRotate(90f)
                        matrix.postScale(-1f, 1f)
                    }
                    ExifInterface.ORIENTATION_TRANSVERSE -> {
                        matrix.postRotate(270f)
                        matrix.postScale(-1f, 1f)
                    }
                }
                val w = bmp.width
                val h = bmp.height
                val big = maxOf(w, h)
                if (big > MAX_IMAGE_SIDE) {
                    val sc = MAX_IMAGE_SIDE.toFloat() / big
                    matrix.postScale(sc, sc)
                }
                if (!matrix.isIdentity) {
                    val rotated = Bitmap.createBitmap(bmp, 0, 0, w, h, matrix, true)
                    if (rotated != bmp) bmp.recycle()
                    bmp = rotated
                }
                val bos = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.JPEG, 82, bos)
                bmp.recycle()
                val bytes = bos.toByteArray()
                if (bytes.isEmpty()) {
                    finishImageError("图片压缩失败")
                    return@Thread
                }
                val b64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                runOnUiThread { finishImage("data:image/jpeg;base64,$b64") }
            } catch (e: Throwable) {
                runOnUiThread { finishImageError("图片处理失败") }
            }
        }.start()
    }

    /* ======================= 分享 ======================= */

    private fun handleShare(text: String, result: MethodChannel.Result) {
        try {
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
            }
            startActivity(Intent.createChooser(send, "分享到"))
            result.success(true)
        } catch (e: Throwable) {
            result.success(false)
        }
    }

    /* ======================= 导出 / 导入 ======================= */

    private fun handleExport(name: String, content: String, result: MethodChannel.Result) {
        if (pendingExportResult != null) {
            result.error("export", "上一个导出尚未完成", null)
            return
        }
        try {
            pendingExportResult = result
            pendingExportContent = content
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/json"
                putExtra(Intent.EXTRA_TITLE, name)
            }
            startActivityForResult(intent, REQ_EXPORT)
        } catch (e: Throwable) {
            pendingExportResult = null
            pendingExportContent = null
            result.error("export", "无法打开文件保存界面", null)
        }
    }

    private fun handleImport(result: MethodChannel.Result) {
        if (pendingImportResult != null) {
            result.error("import", "上一个导入尚未完成", null)
            return
        }
        try {
            pendingImportResult = result
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf("application/json", "text/plain", "application/octet-stream")
                )
            }
            startActivityForResult(intent, REQ_IMPORT)
        } catch (e: Throwable) {
            pendingImportResult = null
            result.error("import", "无法打开文件选择界面", null)
        }
    }

    /* ======================= 设备信息 ======================= */

    private fun deviceInfo(): Map<String, Any> {
        var online = false
        var net = ""
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val active: NetworkInfo? = cm.activeNetworkInfo
            online = active?.isConnected == true
            net = when (active?.type) {
                ConnectivityManager.TYPE_WIFI -> "Wi-Fi"
                ConnectivityManager.TYPE_MOBILE -> "移动网络"
                ConnectivityManager.TYPE_ETHERNET -> "以太网"
                else -> if (online) "已连接" else ""
            }
        } catch (_: Throwable) {
        }
        return mapOf(
            "platform" to "Android ${Build.VERSION.RELEASE}",
            "language" to Locale.getDefault().toString(),
            "online" to online,
            "network" to net,
            "model" to "${Build.MANUFACTURER} ${Build.MODEL}".trim(),
            "release" to "SDK ${Build.VERSION.SDK_INT}",
            "ua" to (System.getProperty("http.agent") ?: ""),
            "speech" to hasSpeechService()
        )
    }

    /* ======================= Activity 回调 ======================= */

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_PICK_GALLERY -> {
                val uri = data?.data
                if (resultCode == Activity.RESULT_OK && uri != null) {
                    processImage(uri)
                } else {
                    finishImage(null)
                }
            }
            REQ_TAKE_PHOTO -> {
                val file = cameraFile
                cameraFile = null
                if (resultCode == Activity.RESULT_OK && file != null && file.exists() && file.length() > 0) {
                    val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                    processImage(uri)
                } else {
                    finishImage(null)
                }
            }
            REQ_EXPORT -> {
                val r = pendingExportResult
                val content = pendingExportContent
                pendingExportResult = null
                pendingExportContent = null
                if (r == null) return
                val uri = data?.data
                if (resultCode == Activity.RESULT_OK && uri != null && content != null) {
                    try {
                        contentResolver.openOutputStream(uri, "wt")?.use { out ->
                            out.write(content.toByteArray(Charsets.UTF_8))
                            out.flush()
                        }
                        r.success("已导出到所选位置")
                    } catch (e: Throwable) {
                        r.error("export", "写入文件失败", null)
                    }
                } else {
                    r.success(null)
                }
            }
            REQ_IMPORT -> {
                val r = pendingImportResult
                pendingImportResult = null
                if (r == null) return
                val uri = data?.data
                if (resultCode == Activity.RESULT_OK && uri != null) {
                    try {
                        val text = contentResolver.openInputStream(uri)?.use { ins ->
                            String(ins.readBytes(), Charsets.UTF_8)
                        }
                        r.success(text)
                    } catch (e: Throwable) {
                        r.error("import", "读取文件失败", null)
                    }
                } else {
                    r.success(null)
                }
            }
        }
    }

    override fun onDestroy() {
        try {
            pendingImageResult = null
            pendingExportResult = null
            pendingImportResult = null
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    companion object {
        private const val REQ_PICK_GALLERY = 1001
        private const val REQ_TAKE_PHOTO = 1002
        private const val REQ_EXPORT = 1003
        private const val REQ_IMPORT = 1004
        private const val MAX_IMAGE_SIDE = 1280
    }
}

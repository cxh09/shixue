package com.cxh09.shixue

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.ConnectivityManager
import android.net.NetworkInfo
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Bundle
import android.os.Debug
import android.os.SystemClock
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Base64
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import android.graphics.Color
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val channelName = "shixue/native"
    private var channel: MethodChannel? = null

    /* ---------- 选图 ---------- */
    private var pendingImageResult: MethodChannel.Result? = null
    private var cameraFile: File? = null

    /* ---------- 性能监控 ---------- */
    private var lastCpuTotal = 0L
    private var lastCpuIdle = 0L
    private var lastAppCpuMs = -1L
    private var lastPerfAt = 0L

    /* ---------- 离屏渲染 HTML 卡片为图片 ---------- */
    private var renderWv: WebView? = null
    private var renderResult: MethodChannel.Result? = null
    private val renderHandler = Handler(Looper.getMainLooper())
    private var renderTimeoutTask: Runnable? = null

    /* ---------- 导出 / 导入 ---------- */
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: String? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private var pendingDocResult: MethodChannel.Result? = null

    /* ---------- 相机权限（拍照前置申请） ---------- */
    private var pendingCameraPermResult: MethodChannel.Result? = null

    /* ---------- AI 回复期间的前台保活 ---------- */
    private var generating = false

    /* ---------- 备份蓝牙互传 ---------- */
    private var backupBt: BackupBluetooth? = null

    /* ---------- 进程被杀后恢复的 SAF 导出 / 导入 ---------- */
    private var restoreExportUri: String? = null
    private var restoreImportUri: String? = null
    private var restoreDocUri: String? = null
    private var pendingRestoreExport = false
    private var pendingRestoreImport = false
    private var pendingRestoreDoc = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // 不锁定方向：系统随传感器自由旋转，Flutter 侧按当前横竖屏切换 UI
        super.onCreate(savedInstanceState)
        // 系统文件选择器返回时若 Activity 被重建，恢复上次待处理的 URI
        // （MethodChannel.Result 已随旧引擎失效，由 Dart 侧在对话关闭时重新调用）
        savedInstanceState?.let { b ->
            if (b.containsKey("sx_restore_kind")) {
                val kind = b.getString("sx_restore_kind") ?: ""
                val uri = b.getString("sx_restore_uri") ?: ""
                if (uri.isNotEmpty()) {
                    when (kind) {
                        "export" -> { restoreExportUri = uri; pendingRestoreExport = true }
                        "import" -> { restoreImportUri = uri; pendingRestoreImport = true }
                        "doc" -> { restoreDocUri = uri; pendingRestoreDoc = true }
                    }
                }
            }
        }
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
        val bt = BackupBluetooth(this)
        backupBt = bt
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "pickImage" -> handlePickImage(call.argument<String>("source") ?: "gallery", result)
                    "decodeQrFromImage" -> handleDecodeQrFromImage(
                        call.argument<ByteArray>("bytes"),
                        result
                    )
                    "share" -> handleShare(call.argument<String>("text") ?: "", result)
                    "exportFile" -> handleExport(
                        call.argument<String>("name") ?: "shixue-data.json",
                        call.argument<String>("content") ?: "",
                        result
                    )
                    "importFile" -> handleImport(result)
                    "pickDocument" -> handlePickDocument(result)
                    "deviceInfo" -> result.success(deviceInfo())
                    "keepScreen" -> {
                        // 手机同步弹层期间保持屏幕常亮，避免电脑端等扫码时息屏
                        val keep = call.argument<Boolean>("keep") == true
                        runOnUiThread {
                            if (keep) {
                                window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(true)
                    }
                    "perfStats" -> result.success(perfStats())
                    "ensureCameraPermission" -> ensureCameraPermission(result)
                    "setGenerating" -> {
                        setGenerating(
                            call.argument<Boolean>("active") == true,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("phase") ?: "text"
                        )
                        result.success(true)
                    }
                    "notifyResult" -> {
                        notifyResult(
                            call.argument<String>("title") ?: "",
                            call.argument<String>("text") ?: ""
                        )
                        result.success(true)
                    }
                    "shareImage" -> handleShareImage(
                        call.argument<ByteArray>("bytes"),
                        call.argument<String>("name") ?: "share.png",
                        call.argument<String>("text") ?: "",
                        result
                    )
                    "renderHtmlImage" -> handleRenderHtmlImage(
                        call.argument<String>("html") ?: "",
                        call.argument<Int>("widthCss") ?: 358,
                        result
                    )
                    "saveImage" -> handleSaveImage(
                        call.argument<ByteArray>("bytes"),
                        call.argument<String>("name") ?: "share.png",
                        result
                    )
                    "btInfo" -> result.success(bt.info())
                    "btEnsurePermission" -> bt.ensurePermission(result)
                    "btOpenSettings" -> result.success(bt.openSettings())
                    "btSend" -> bt.send(
                        call.argument<String>("address") ?: "",
                        call.argument<String>("content") ?: "",
                        result
                    )
                    "btReceiveStart" -> bt.receiveStart(result)
                    "btPoll" -> result.success(bt.poll())
                    "btTakeReceived" -> result.success(bt.takeReceived())
                    "btCancel" -> {
                        bt.cancel()
                        result.success(true)
                    }
                    "restoreFilePicker" -> result.success(consumeRestore())
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                result.error("native", e.message ?: "native error", null)
            }
        }
    }

    /* ======================= 设备能力探测 ======================= */

    /**
     * 拍照前的相机权限保障：
     * 应用在 Manifest 中声明了 CAMERA 权限（扫码使用），而 Android 规定
     * 「声明了 CAMERA 权限但未授予时调用 ACTION_IMAGE_CAPTURE 会被系统拒绝」，
     * 因此拍照前必须确保运行时权限已授予，否则部分机型直接失败。
     */
    private fun ensureCameraPermission(result: MethodChannel.Result) {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingCameraPermResult = result
        try {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.CAMERA),
                REQ_CAMERA_PERM
            )
        } catch (e: Throwable) {
            pendingCameraPermResult = null
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (backupBt?.onPermissionResult(requestCode, grantResults) == true) return
        if (requestCode == REQ_CAMERA_PERM) {
            val r = pendingCameraPermResult
            pendingCameraPermResult = null
            r?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
        }
    }

    /* ======================= AI 回复前台保活 ======================= */

    /**
     * 仅在有进行中的 AI 请求时开启前台服务与唤醒锁，请求结束立即停止。
     * 后台启动前台服务受 Android 12+ 限制或 ROM 拦截时静默降级，不影响请求本身。
     * [title] / [phase] 透传给前台服务的通知：标题为对话标题，
     * phase 为 text（生成中）或 card（生成卡片中）。
     * 服务已在运行时重复 start 会走 onStartCommand，用于刷新通知内容。
     */
    private fun setGenerating(active: Boolean, title: String = "", phase: String = "text") {
        generating = active
        try {
            if (active) {
                maybeRequestNotificationPermission()
                ContextCompat.startForegroundService(
                    this,
                    Intent(this, AiForegroundService::class.java).apply {
                        putExtra("title", title)
                        putExtra("phase", phase)
                    }
                )
            } else {
                stopService(Intent(this, AiForegroundService::class.java))
            }
        } catch (_: Throwable) {
            if (active) generating = false
        }
    }

    /**
     * 生成完毕后的结果通知：标题为对话标题，内容为回答摘要（单行截断）。
     * 独立于保活通知：常驻可划掉，点击回到应用。
     */
    private fun notifyResult(title: String, text: String) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ContextCompat.checkSelfPermission(
                    this, Manifest.permission.POST_NOTIFICATIONS
                ) != PackageManager.PERMISSION_GRANTED
            ) return
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val ch = NotificationChannel(
                    RESULT_CHANNEL_ID,
                    "AI 回复结果",
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = "AI 生成完毕后展示回答摘要"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(ch)
            }
            val preview = text
                .replace(Regex("\\s+"), " ")
                .trim()
                .take(120)
                .ifEmpty { "回答已生成" }
            val open = PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val n = androidx.core.app.NotificationCompat.Builder(this, RESULT_CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentTitle(title.ifBlank { "拾学 AI" })
                .setContentText(preview)
                .setStyle(
                    androidx.core.app.NotificationCompat.BigTextStyle()
                        .bigText(text.replace(Regex("\\s+"), " ").trim().take(600))
                )
                .setAutoCancel(true)
                .setContentIntent(open)
                .build()
            nm.notify(RESULT_NOTI_ID, n)
        } catch (_: Throwable) {
        }
    }

    /** Android 13+ 首次生成时申请一次通知权限，让保活通知在状态栏可见；拒绝后不再打扰 */
    private fun maybeRequestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val prefs = getSharedPreferences("shixue_prefs", Context.MODE_PRIVATE)
        if (prefs.getBoolean("noti_perm_requested", false)) return
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS
            ) == PackageManager.PERMISSION_GRANTED
        ) return
        if (!lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        try {
            prefs.edit().putBoolean("noti_perm_requested", true).apply()
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQ_NOTI_PERM
            )
        } catch (_: Throwable) {
        }
    }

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
            // 优先使用系统照片选择器（Photo Picker）：Android 13+ 直接走 ACTION_PICK_IMAGES，
            // Android 11/12 若装有 Google Play 系统的照片选择器回移版本也走它；
            // 这种选择页只授予用户勾选图片的读取权限，无需申请相册/存储权限。
            // 都不支持时回退到原来的 ACTION_GET_CONTENT。
            val picker: Intent? = when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                    type = "image/*"
                }
                else -> {
                    val gms = Intent(GMS_ACTION_PICK_IMAGES).apply { type = "image/*" }
                    if (gms.resolveActivity(packageManager) != null) gms else null
                }
            }
            if (picker != null) {
                try {
                    startActivityForResult(picker, REQ_PICK_GALLERY)
                    return
                } catch (_: Throwable) {
                }
            }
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

    /* ======================= 本地图片识别二维码 ======================= */

    /**
     * 扫一扫 → 从相册识别：用与扫码相机相同的 ML Kit 条码识别模型解码本地图片，
     * 返回第一个识别结果原文（未识别到时返回 null，不抛异常）。
     * 识别在后台线程执行，完成后切回主线程返回结果。
     */
    private fun handleDecodeQrFromImage(bytes: ByteArray?, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty()) {
            result.success(null)
            return
        }
        Thread {
            try {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (bitmap == null) {
                    runOnUiThread { result.success(null) }
                    return@Thread
                }
                val image = InputImage.fromBitmap(bitmap, 0)
                val scanner = BarcodeScanning.getClient(
                    BarcodeScannerOptions.Builder()
                        .setBarcodeFormats(Barcode.FORMAT_ALL_FORMATS)
                        .build()
                )
                scanner.process(image)
                    .addOnSuccessListener { barcodes ->
                        // 任务回调发生在后台线程，MethodChannel 结果必须切回主线程
                        val raw = barcodes.firstNotNullOfOrNull { it.rawValue }
                        runOnUiThread { result.success(raw) }
                    }
                    .addOnFailureListener { runOnUiThread { result.success(null) } }
                    .addOnCompleteListener { scanner.close() }
            } catch (e: Throwable) {
                runOnUiThread { result.success(null) }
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

    /**
     * 发起系统文件选择器。若上一次调用因 Activity 重建而遗留（pending 对象属于旧引擎、
     * 其 Result 已失效），先清掉再发起，避免「上一个导出尚未完成」永久卡死。
     */
    /**
     * 发起系统文件选择器。若上一次调用因 Activity 重建而遗留（pending 对象属于旧引擎、
     * 其 Result 已失效），先明确结束旧调用再发起，避免「上一个导出尚未完成」永久卡死。
     */
    private fun handleExport(name: String, content: String, result: MethodChannel.Result) {
        if (pendingExportResult != null) {
            val old = pendingExportResult
            pendingExportResult = null
            pendingExportContent = null
            old?.error("export", "导出已中断，请重试", null)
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
            val old = pendingImportResult
            pendingImportResult = null
            old?.error("import", "导入已中断，请重试", null)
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

    /* ======================= 选择文档（上传解析用） ======================= */

    private fun handlePickDocument(result: MethodChannel.Result) {
        if (pendingDocResult != null) {
            val old = pendingDocResult
            pendingDocResult = null
            old?.error("document", "文件选择已中断，请重试", null)
        }
        try {
            pendingDocResult = result
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf(
                        "application/pdf",
                        "application/msword",
                        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                        "application/vnd.ms-powerpoint",
                        "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                        "text/plain",
                        "text/markdown",
                        "text/csv",
                        "application/json",
                        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                        "application/vnd.ms-excel",
                        "application/epub+zip",
                        "image/*"
                    )
                )
            }
            startActivityForResult(intent, REQ_PICK_DOC)
        } catch (e: Throwable) {
            pendingDocResult = null
            result.error("document", "无法打开文件选择界面", null)
        }
    }

    /* ======================= 图片分享与保存 ======================= */

    private fun safePngName(name: String): String {
        val mapped = StringBuilder()
        for (ch in name.trim()) {
            if (ch.isLetterOrDigit() || ch == '.' || ch == '-' || ch == '_') {
                mapped.append(ch)
            } else {
                mapped.append('_')
            }
        }
        var clean = mapped.toString().trim('_')
        if (clean.isEmpty()) clean = "share.png"
        if (!clean.endsWith(".png", ignoreCase = true)) clean = "$clean.png"
        return clean
    }

    private fun writeShareCache(bytes: ByteArray, name: String): File {
        val dir = File(cacheDir, "share").apply { mkdirs() }
        val f = File(dir, safePngName(name))
        f.writeBytes(bytes)
        return f
    }

    /// 通过 FileProvider 把生成的 PNG 交给系统分享面板（可发微信/QQ 等）。
    private fun handleShareImage(bytes: ByteArray?, name: String, text: String, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty()) {
            result.success(false)
            return
        }
        try {
            val file = writeShareCache(bytes, name)
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val send = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                putExtra(Intent.EXTRA_STREAM, uri)
                if (text.isNotEmpty()) putExtra(Intent.EXTRA_TEXT, text)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(send, "分享图片"))
            result.success(true)
        } catch (e: Throwable) {
            result.error("shareImage", e.message ?: "图片分享失败", null)
        }
    }

    /// 保存 PNG 到系统相册：Android 10+ 走 MediaStore Pictures/拾学AI（免存储权限）；
    /// 旧系统尝试写入公共相册目录后由媒体扫描收录。
    private fun handleSaveImage(bytes: ByteArray?, name: String, result: MethodChannel.Result) {
        if (bytes == null || bytes.isEmpty()) {
            result.success(false)
            return
        }
        try {
            val clean = safePngName(name)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, clean)
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/拾学AI")
                    put(MediaStore.Images.Media.IS_PENDING, 1)
                }
                val resolver = applicationContext.contentResolver
                val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                if (uri == null) {
                    result.success(false)
                    return
                }
                try {
                    val os = resolver.openOutputStream(uri)
                    if (os == null) throw IllegalStateException("无法写入相册")
                    os.use { it.write(bytes) }
                    values.clear()
                    values.put(MediaStore.Images.Media.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                    result.success(true)
                } catch (e: Throwable) {
                    try { resolver.delete(uri, null, null) } catch (_: Throwable) {}
                    result.error("saveImage", e.message ?: "保存失败", null)
                }
            } else {
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),
                    "拾学AI"
                ).apply { mkdirs() }
                val f = File(dir, clean)
                f.writeBytes(bytes)
                android.media.MediaScannerConnection.scanFile(
                    applicationContext,
                    arrayOf(f.absolutePath),
                    arrayOf("image/png"),
                    null
                )
                result.success(f.exists() && f.length() > 0)
            }
        } catch (e: Throwable) {
            result.error("saveImage", e.message ?: "保存失败", null)
        }
    }

    /* ======================= HTML 卡片离屏截图 ======================= */

    private fun handleRenderHtmlImage(html: String, widthCss: Int, result: MethodChannel.Result) {
        if (html.trim().isEmpty()) {
            result.success(null)
            return
        }
        if (renderResult != null) {
            result.error("renderBusy", "上一个渲染任务尚未结束", null)
            return
        }
        val root = findViewById<ViewGroup>(android.R.id.content)
        if (root == null || root.height <= 0) {
            result.success(null)
            return
        }
        renderResult = result
        try {
            val density = resources.displayMetrics.density
            val cssW = widthCss.coerceIn(260, 560)
            val pxW = (cssW * density).toInt().coerceAtLeast(200)
            val wv = WebView(this)
            renderWv = wv
            wv.settings.apply {
                javaScriptEnabled = true
                builtInZoomControls = false
                displayZoomControls = false
                loadWithOverviewMode = false
                useWideViewPort = false
                defaultTextEncodingName = "utf-8"
            }
            wv.setBackgroundColor(Color.parseColor("#F7F9FC"))
            wv.setLayerType(View.LAYER_TYPE_SOFTWARE, null)

            var finished = false
            val timeout = Runnable {
                if (!finished) {
                    finished = true
                    cleanupRenderView()
                    renderResult?.success(null)
                    renderResult = null
                }
            }
            renderTimeoutTask = timeout
            renderHandler.postDelayed(timeout, 15000)

            wv.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView?, url: String?) {
                    super.onPageFinished(view, url)
                    renderHandler.postDelayed({
                        if (finished) return@postDelayed
                        val webView = renderWv ?: return@postDelayed
                        webView.evaluateJavascript(
                            "(function(){var b=document.body;return Math.max(b?b.scrollHeight:0,document.documentElement?document.documentElement.scrollHeight:0);})()"
                        ) { raw ->
                            if (finished || renderResult == null) return@evaluateJavascript
                            val cssH = raw?.trim()?.trim('"')?.toDoubleOrNull() ?: 320.0
                            val hCss = cssH.toInt().coerceIn(120, 4200)
                            val pxH = (hCss * density).toInt().coerceAtLeast(200)
                            try {
                                webView.layoutParams = FrameLayout.LayoutParams(pxW, pxH).apply {
                                    topMargin = root.height + 60
                                }
                                webView.measure(
                                    View.MeasureSpec.makeMeasureSpec(pxW, View.MeasureSpec.EXACTLY),
                                    View.MeasureSpec.makeMeasureSpec(pxH, View.MeasureSpec.EXACTLY)
                                )
                                webView.layout(0, root.height + 60, pxW, root.height + 60 + pxH)
                                renderHandler.postDelayed({
                                    if (finished || renderResult == null) return@postDelayed
                                    finished = true
                                    try {
                                        val bmp = Bitmap.createBitmap(pxW, pxH, Bitmap.Config.ARGB_8888)
                                        val canvas = Canvas(bmp)
                                        canvas.drawColor(Color.parseColor("#F7F9FC"))
                                        webView.draw(canvas)
                                        val baos = ByteArrayOutputStream()
                                        bmp.compress(Bitmap.CompressFormat.PNG, 95, baos)
                                        bmp.recycle()
                                        cleanupRenderView()
                                        val r = renderResult
                                        renderResult = null
                                        r?.success(baos.toByteArray())
                                    } catch (e: Throwable) {
                                        cleanupRenderView()
                                        val r = renderResult
                                        renderResult = null
                                        r?.success(null)
                                    }
                                }, 120)
                            } catch (e: Throwable) {
                                finished = true
                                cleanupRenderView()
                                val r = renderResult
                                renderResult = null
                                r?.success(null)
                            }
                        }
                    }, 240)
                }
            }

            val lp = FrameLayout.LayoutParams(pxW, (400 * density).toInt()).apply {
                topMargin = root.height + 60
            }
            root.addView(wv, lp)
            wv.loadDataWithBaseURL("about:blank", html, "text/html", "utf-8", null)
        } catch (e: Throwable) {
            cleanupRenderView()
            val r = renderResult
            renderResult = null
            result.error("renderHtmlImage", e.message ?: "渲染失败", null)
        }
    }

    private fun cleanupRenderView() {
        renderTimeoutTask?.let { renderHandler.removeCallbacks(it) }
        renderTimeoutTask = null
        val wv = renderWv
        renderWv = null
        try {
            wv?.stopLoading()
            (wv?.parent as? ViewGroup)?.removeView(wv)
            wv?.destroy()
        } catch (_: Throwable) {
        }
    }

    /* ======================= 性能监控 ======================= */

    /// 内存（总内存/可用/本应用 PSS 与分类）、CPU（整机与本应用）与 GPU 占用率快照。
    /// CPU/GPU 为两次采样的差值估算；无法读取的字段不返回，由前端显示为「--」。
    private fun perfStats(): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val mi = ActivityManager.MemoryInfo()
            am.getMemoryInfo(mi)
            out["totalMem"] = mi.totalMem
            out["availMem"] = mi.availMem
        } catch (_: Throwable) {
        }
        try {
            val dmi = Debug.MemoryInfo()
            Debug.getMemoryInfo(dmi)
            val kb = 1024L
            out["appPss"] = dmi.totalPss.toLong() * kb
            val stats = dmi.memoryStats
            fun stat(key: String, fallbackKb: Int): Long {
                val v = stats[key]?.trim()?.toLongOrNull() ?: fallbackKb.toLong()
                return v * kb
            }
            out["javaHeap"] = stat("summary.java-heap", dmi.dalvikPss)
            out["nativeHeap"] = stat("summary.native-heap", dmi.nativePss)
            out["graphics"] = stat("summary.graphics", 0)
        } catch (_: Throwable) {
        }
        try {
            val cpuSample = sampleCpu()
            val cpu = cpuSample.first
            val appCpu = cpuSample.second
            if (cpu != null) out["cpuPercent"] = cpu
            if (appCpu != null) out["appCpuPercent"] = appCpu
            out["cpuEstimated"] = cpuSample.third
        } catch (_: Throwable) {
        }
        try {
            val gpu = sampleGpu()
            if (gpu != null) out["gpuPercent"] = gpu
        } catch (_: Throwable) {
        }
        return out
    }

    /**
     * 计算整机 CPU 与本应用 CPU 占比：
     * - 本应用 CPU：用 Process.getElapsedCpuTime() 两次采样差值（不受 /proc 权限限制），
     *   失败时退回 /proc/self/stat；
     * - 整机 CPU：优先 /proc/stat 差值；部分 ROM（Android 10+ / 小米等）禁止读取 /proc/stat 时，
     *   退回 /proc/loadavg 的 1 分钟负载除以核心数做估算（返回 estimated=true）。
     */
    private fun sampleCpu(): Triple<Double?, Double?, Boolean> {
        val now = SystemClock.elapsedRealtime()
        var total = 0L
        var idle = 0L
        try {
            val lines = File("/proc/stat").readLines()
            val line = lines.firstOrNull { it.startsWith("cpu ") }
            if (line != null) {
                val p = line.trim().split(Regex("\\s+"))
                if (p.size >= 9) {
                    val vals = (1..8).map { p[it].toLongOrNull() ?: 0L }
                    total = vals.sum()
                    idle = vals[3] + vals[4]
                }
            }
        } catch (_: Throwable) {
        }
        var appCpuMs = -1L
        try {
            appCpuMs = android.os.Process.getElapsedCpuTime()
        } catch (_: Throwable) {
        }
        if (appCpuMs < 0) {
            try {
                val st = File("/proc/self/stat").readText()
                val end = st.lastIndexOf(')')
                if (end > 0) {
                    val p = st.substring(end + 2).trim().split(Regex("\\s+"))
                    if (p.size > 12) {
                        val ticks =
                            (p[11].toLongOrNull() ?: 0L) + (p[12].toLongOrNull() ?: 0L)
                        appCpuMs = ticks * 10L // Android 上 CLK_TCK 通常为 100
                    }
                }
            } catch (_: Throwable) {
            }
        }
        val cores = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
        var cpu: Double? = null
        var appCpu: Double? = null
        var estimated = false
        if (now > lastPerfAt) {
            val dtSec = (now - lastPerfAt) / 1000.0
            if (dtSec > 0.05) {
                if (lastCpuTotal > 0 && total > lastCpuTotal) {
                    val dt = (total - lastCpuTotal).toDouble()
                    val di = (idle - lastCpuIdle).toDouble()
                    if (dt > 0) {
                        cpu = ((dt - di) / dt * 100.0).coerceIn(0.0, 100.0)
                    }
                }
                if (appCpuMs >= 0 && lastAppCpuMs >= 0 && appCpuMs >= lastAppCpuMs) {
                    val dMs = (appCpuMs - lastAppCpuMs).toDouble()
                    appCpu = (dMs / (dtSec * 1000.0) / cores * 100.0).coerceIn(0.0, 100.0)
                }
                if (cpu == null) {
                    val load = readLoadAvg()
                    if (load != null && load >= 0) {
                        cpu = (load / cores * 100.0).coerceIn(0.0, 100.0)
                        estimated = true
                    }
                }
            }
        }
        if (total > 0) {
            lastCpuTotal = total
            lastCpuIdle = idle
        }
        if (appCpuMs >= 0) lastAppCpuMs = appCpuMs
        lastPerfAt = now
        return Triple(cpu, appCpu, estimated)
    }

    private fun readLoadAvg(): Double? {
        return try {
            val s = File("/proc/loadavg").readText().trim()
            s.split(Regex("\\s+")).firstOrNull()?.toDoubleOrNull()
        } catch (_: Throwable) {
            null
        }
    }

    /** 读取常见 GPU 利用率节点（高通/联发科/展锐等），机型不开放时返回 null。 */
    private fun sampleGpu(): Double? {
        val paths = listOf(
            "/sys/class/kgsl/kgsl-3d0/gpubusy",
            "/sys/devices/platform/kgsl-3d0.0/kgsl/kgsl-3d0/gpubusy",
            "/sys/kernel/gpu/gpu_busy",
            "/sys/class/drm/card0/device/gpu_busy_percent",
            "/sys/devices/platform/13000000.mali/utilization",
            "/sys/class/misc/mali0/device/utilization"
        )
        for (path in paths) {
            try {
                val f = File(path)
                if (!f.exists() || !f.canRead()) continue
                val txt = f.readText().trim()
                if (txt.isEmpty()) continue
                val parts = txt.split(Regex("\\s+"))
                if (parts.size >= 2) {
                    val a = parts[0].toDoubleOrNull() ?: continue
                    val b = parts[1].toDoubleOrNull() ?: continue
                    if (b > 0 && a >= 0 && a <= b * 1.5) {
                        return (a / b * 100.0).coerceIn(0.0, 100.0)
                    }
                } else {
                    val v = parts[0].toDoubleOrNull() ?: continue
                    if (v >= 0 && v <= 100) return v
                }
            } catch (_: Throwable) {
            }
        }
        return null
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
                restoreExportUri = null
                pendingRestoreExport = false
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
                } else if (resultCode == Activity.RESULT_CANCELED) {
                    r.success(null)
                } else {
                    // 结果丢失（进程被重建 / 界面被销毁）：明确报错，Dart 侧会重新发起选择
                    r.error("export", "导出已中断，请重试", null)
                }
            }
            REQ_IMPORT -> {
                val r = pendingImportResult
                restoreImportUri = null
                pendingRestoreImport = false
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
                } else if (resultCode == Activity.RESULT_CANCELED) {
                    r.success(null)
                } else {
                    r.error("import", "导入已中断，请重试", null)
                }
            }
            REQ_PICK_DOC -> {
                val r = pendingDocResult
                restoreDocUri = null
                pendingRestoreDoc = false
                pendingDocResult = null
                if (r == null) return
                val uri = data?.data
                if (resultCode == Activity.RESULT_OK && uri != null) {
                    try {
                        var name = "document"
                        try {
                            contentResolver.query(
                                uri,
                                arrayOf(android.provider.OpenableColumns.DISPLAY_NAME),
                                null, null, null
                            )?.use { c ->
                                if (c.moveToFirst()) {
                                    val idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                                    if (idx >= 0) {
                                        val n = c.getString(idx)
                                        if (!n.isNullOrBlank()) name = n
                                    }
                                }
                            }
                        } catch (_: Throwable) {
                        }
                        val bytes = contentResolver.openInputStream(uri)?.use { ins ->
                            ins.readBytes()
                        }
                        if (bytes == null || bytes.isEmpty()) {
                            r.error("document", "读取文件失败", null)
                        } else {
                            r.success(mapOf("name" to name, "bytes" to bytes))
                        }
                    } catch (e: Throwable) {
                        r.error("document", "读取文件失败", null)
                    }
                } else {
                    r.success(null)
                }
            }
        }
    }

    /** Dart 侧在对话关闭（Activity 被重建）后询问是否有待恢复的系统文件选择器结果 */
    private fun consumeRestore(): String? {
        if (pendingRestoreExport) {
            pendingRestoreExport = false
            val u = restoreExportUri ?: ""
            restoreExportUri = null
            return "export:$u"
        }
        if (pendingRestoreImport) {
            pendingRestoreImport = false
            val u = restoreImportUri ?: ""
            restoreImportUri = null
            return "import:$u"
        }
        if (pendingRestoreDoc) {
            pendingRestoreDoc = false
            val u = restoreDocUri ?: ""
            restoreDocUri = null
            return "doc:$u"
        }
        return null
    }

    override fun onDestroy() {
        try {
            // 引擎销毁前通知仍挂起的文件选择器调用：明确返回「已中断」而不是悬挂
            pendingExportResult?.error("export", "导出已中断，请重试", null)
            pendingImportResult?.error("import", "导入已中断，请重试", null)
            pendingDocResult?.error("document", "文件选择已中断，请重试", null)
            cleanupRenderView()
            pendingImageResult = null
            pendingExportResult = null
            pendingImportResult = null
            pendingDocResult = null
            pendingCameraPermResult = null
            backupBt?.shutdown()
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    companion object {
        private const val REQ_PICK_GALLERY = 1001
        private const val REQ_TAKE_PHOTO = 1002
        private const val REQ_EXPORT = 1003
        private const val REQ_IMPORT = 1004
        private const val REQ_PICK_DOC = 1005
        private const val REQ_CAMERA_PERM = 1006
        private const val REQ_NOTI_PERM = 1007
        private const val RESULT_CHANNEL_ID = "shixue_ai_result"
        private const val RESULT_NOTI_ID = 2028
        private const val MAX_IMAGE_SIDE = 1280
        // Google Play 系统更新的照片选择器（Android 11/12 回移版本）
        private const val GMS_ACTION_PICK_IMAGES = "com.google.android.gms.provider.action.PICK_IMAGES"
    }
}

package com.cxh09.shixue

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * AI 回复期间的前台保活服务：
 * 前台服务 + PARTIAL_WAKE_LOCK，降低切到后台后进程被冻结/回收、SSE 长连接被切断的概率。
 * 仅在进行中的 AI 请求期间运行，请求结束立即停止并释放唤醒锁，不做常驻后台保活。
 */
class AiForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    /** 当前通知内容：标题为对话标题，phase 决定文案（生成中 / 生成卡片中） */
    private var notiTitle = ""
    private var notiPhase = "text"

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        acquireWakeLock()
        startForeground(NOTI_ID, buildNotification())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            notiTitle = intent?.getStringExtra("title") ?: notiTitle
            notiPhase = intent?.getStringExtra("phase") ?: notiPhase
            startForeground(NOTI_ID, buildNotification())
            acquireWakeLock()
        } catch (_: Throwable) {
        }
        // 服务被系统回收后不自动重启：此时已无对应的 AI 请求，避免留下常驻通知
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing != null) return
            val ch = NotificationChannel(
                CHANNEL_ID,
                "AI 回复保活",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "AI 正在回复时保持后台连接"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        } catch (_: Throwable) {
        }
    }

    private fun buildNotification(): Notification {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val phaseText = if (notiPhase == "card") "生成卡片中…" else "生成中…"
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(notiTitle.ifBlank { "拾学 AI" })
            .setContentText(phaseText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(open)
            .build()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "shixue:ai_reply").apply {
                setReferenceCounted(false)
                // 10 分钟兜底，防止异常情况下长期持锁
                acquire(10 * 60 * 1000L)
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {
        }
        wakeLock = null
    }

    companion object {
        private const val CHANNEL_ID = "shixue_ai_keepalive"
        private const val NOTI_ID = 2027
    }
}

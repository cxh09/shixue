package com.cxh09.shixue

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.util.UUID
import java.util.zip.CRC32
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/**
 * 备份蓝牙互传（经典蓝牙 RFCOMM，基于已配对设备）。
 *
 * 单向协议（大端）：
 *   MAGIC "SXBT" (4) | version (1) | flags (1, bit0=gzip) |
 *   payloadLength (4) | originalLength (4) | crc32 (4) | payload
 * 接收端校验 magic / 版本 / 长度 / CRC32 与备份 JSON 结构后再交给 Dart 导入。
 *
 * 所有耗时 IO 在后台线程执行；Dart 侧通过 btPoll 轮询阶段与进度，
 * 接收结果暂存在内存里由 btTakeReceived 取走。
 */
class BackupBluetooth(private val activity: Activity) {
    companion object {
        const val REQ_BT_PERM = 1008
        private val BT_UUID: UUID = UUID.fromString("7f3d6b2a-4c1e-4b9a-9e0d-2f5b8c6a1d23")
        private const val BT_SERVICE_NAME = "shixue-backup"
        private const val MAGIC0 = 'S'.code.toByte()
        private const val MAGIC1 = 'X'.code.toByte()
        private const val MAGIC2 = 'B'.code.toByte()
        private const val MAGIC3 = 'T'.code.toByte()
        private const val MAX_COMPRESSED = 128L * 1024 * 1024
        private const val MAX_RAW = 256L * 1024 * 1024
        private const val CHUNK = 16 * 1024
    }

    private val lock = Any()
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile private var sessionId = 0
    @Volatile private var canceled = false
    @Volatile private var phase = "idle"
    @Volatile private var sent = 0L
    @Volatile private var total = 0L
    @Volatile private var message = ""
    @Volatile private var peer = ""
    @Volatile private var received: String? = null
    private var serverSocket: BluetoothServerSocket? = null
    private var clientSocket: BluetoothSocket? = null
    private val pendingPermResults = ArrayList<MethodChannel.Result>()

    /* ---------------- 权限 / 设备信息 ---------------- */

    private fun hasConnectPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(activity, Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED

    private fun adapter(): BluetoothAdapter? {
        return try {
            (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        } catch (_: Throwable) {
            null
        }
    }

    fun ensurePermission(result: MethodChannel.Result) {
        if (hasConnectPermission()) {
            result.success(true)
            return
        }
        // 所有调用方（含弹层销毁后重试 / 其它页面）共用一次系统权限对话框，
        // 结果到达后逐个回调，避免后到的调用永远收不到 true/false
        pendingPermResults.add(result)
        if (!permRequesting) {
            permRequesting = true
            try {
                ActivityCompat.requestPermissions(
                    activity,
                    arrayOf(Manifest.permission.BLUETOOTH_CONNECT),
                    REQ_BT_PERM
                )
            } catch (_: Throwable) {
                permRequesting = false
                drainPermResults(false)
            }
        }
    }

    private var permRequesting = false

    private fun drainPermResults(granted: Boolean) {
        val list = ArrayList(pendingPermResults)
        pendingPermResults.clear()
        for (r in list) {
            try {
                r.success(granted)
            } catch (_: Throwable) {
            }
        }
    }

    /** 返回 true 表示该请求码已被蓝牙权限处理 */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_BT_PERM) return false
        permRequesting = false
        drainPermResults(
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
        )
        return true
    }

    fun info(): Map<String, Any?> {
        val a = adapter()
        val perm = hasConnectPermission()
        val out = LinkedHashMap<String, Any?>()
        out["supported"] = a != null
        out["permission"] = perm
        out["enabled"] = false
        out["name"] = ""
        val devices = ArrayList<Map<String, String>>()
        if (a != null && perm) {
            try {
                out["enabled"] = a.isEnabled
                out["name"] = a.name ?: ""
                if (a.isEnabled) {
                    val list = try {
                        a.bondedDevices ?: emptySet()
                    } catch (_: Throwable) {
                        emptySet()
                    }
                    for (d in list) {
                        val addr = try { d.address ?: "" } catch (_: Throwable) { "" }
                        if (addr.isEmpty()) continue
                        val name = try {
                            d.name?.takeIf { it.isNotBlank() } ?: addr
                        } catch (_: Throwable) {
                            addr
                        }
                        val m = LinkedHashMap<String, String>()
                        m["name"] = name
                        m["address"] = addr
                        devices.add(m)
                    }
                    devices.sortBy { it["name"] ?: "" }
                }
            } catch (_: Throwable) {
            }
        }
        out["devices"] = devices
        return out
    }

    fun openSettings(): Boolean = try {
        activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
        true
    } catch (_: Throwable) {
        false
    }

    private fun requireReady(result: MethodChannel.Result, a: BluetoothAdapter?): Boolean {
        if (!hasConnectPermission()) {
            result.error("bt", "缺少蓝牙权限，请授权后重试", null)
            return false
        }
        if (a == null) {
            result.error("bt", "当前设备不支持蓝牙", null)
            return false
        }
        if (!try { a.isEnabled } catch (_: Throwable) { false }) {
            result.error("bt", "蓝牙未开启，请先打开蓝牙", null)
            return false
        }
        return true
    }

    /* ---------------- 发送 ---------------- */

    fun send(address: String, content: String, result: MethodChannel.Result) {
        val a = adapter()
        if (!requireReady(result, a)) return
        if (address.isBlank()) {
            result.error("bt", "请选择接收方设备", null)
            return
        }
        if (content.isEmpty()) {
            result.error("bt", "备份内容为空", null)
            return
        }
        val target: BluetoothDevice?
        try {
            val bonded = a!!.bondedDevices ?: emptySet()
            target = bonded.firstOrNull { it.address == address }
        } catch (_: Throwable) {
            result.error("bt", "读取已配对设备失败，请检查蓝牙权限", null)
            return
        }
        if (target == null) {
            result.error("bt", "目标设备未配对，请先在系统蓝牙中完成配对", null)
            return
        }
        val sid: Int
        synchronized(lock) {
            cancelLocked()
            sid = ++sessionId
            canceled = false
            phase = "preparing"
            sent = 0L
            total = content.toByteArray(Charsets.UTF_8).size.toLong()
            peer = try { target.name?.takeIf { it.isNotBlank() } ?: address } catch (_: Throwable) { address }
            message = "正在准备备份…"
            received = null
        }
        Thread({
            var sock: BluetoothSocket? = null
            var out: DataOutputStream? = null
            try {
                val raw = content.toByteArray(Charsets.UTF_8)
                val gzBytes = ByteArrayOutputStream()
                GZIPOutputStream(gzBytes).use { gz -> gz.write(raw) }
                val payload = gzBytes.toByteArray()
                val crc = CRC32().apply { update(raw) }.value.toInt()
                if (payload.size > MAX_COMPRESSED || raw.size > MAX_RAW) {
                    throw IOException("备份体积超过蓝牙传输上限")
                }
                setState(sid, phase = "connecting", message = "正在连接 ${peer}…")
                val s = target.createRfcommSocketToServiceRecord(BT_UUID)
                sock = s
                synchronized(lock) { if (sid == sessionId) clientSocket = s }
                try { a!!.cancelDiscovery() } catch (_: Throwable) {}
                s.connect()
                if (isCanceled(sid)) throw IOException("cancelled")
                out = DataOutputStream(BufferedOutputStream(s.outputStream, 32 * 1024))
                out.write(byteArrayOf(MAGIC0, MAGIC1, MAGIC2, MAGIC3))
                out.writeByte(1) // version
                out.writeByte(1) // flags: gzip
                out.writeInt(payload.size)
                out.writeInt(raw.size)
                out.writeInt(crc)
                setState(sid, phase = "sending", total = payload.size.toLong(), message = "正在发送备份…")
                var off = 0
                while (off < payload.size) {
                    if (isCanceled(sid)) throw IOException("cancelled")
                    val n = minOf(CHUNK, payload.size - off)
                    out.write(payload, off, n)
                    off += n
                    setState(sid, sent = off.toLong())
                }
                out.flush()
                if (isCanceled(sid)) throw IOException("cancelled")
                setState(sid, phase = "done", sent = payload.size.toLong(), message = "发送完成")
            } catch (e: Throwable) {
                if (isCanceled(sid) || e.message == "cancelled") {
                    setState(sid, phase = "idle", message = "已取消")
                } else {
                    setState(sid, phase = "error", message = sendErrorMessage(e))
                }
            } finally {
                try { out?.close() } catch (_: Throwable) {}
                try { sock?.close() } catch (_: Throwable) {}
                synchronized(lock) { if (sid == sessionId) clientSocket = null }
            }
        }, "shixue-bt-send").start()
        result.success(true)
    }

    private fun sendErrorMessage(e: Throwable): String {
        val msg = e.message ?: ""
        return if (e is IOException && (msg.contains("read failed") || msg.contains("Broken pipe") ||
                msg.contains("Connection reset") || msg.contains("socket closed") ||
                msg.contains("Socket closed"))
        ) {
            "连接失败：请确认对方已点击「接收备份」并靠近本机重试"
        } else {
            "发送失败：${msg.ifBlank { "蓝牙连接异常" }}"
        }
    }

    /* ---------------- 接收 ---------------- */

    fun receiveStart(result: MethodChannel.Result) {
        val a = adapter()
        if (!requireReady(result, a)) return
        val sid: Int
        synchronized(lock) {
            cancelLocked()
            sid = ++sessionId
            canceled = false
            phase = "listening"
            sent = 0L
            total = 0L
            peer = ""
            message = "等待发送方连接…"
            received = null
        }
        Thread({
            var server: BluetoothServerSocket? = null
            var sock: BluetoothSocket? = null
            var input: DataInputStream? = null
            try {
                server = a!!.listenUsingRfcommWithServiceRecord(BT_SERVICE_NAME, BT_UUID)
                synchronized(lock) { if (sid == sessionId) serverSocket = server }
                val accepted = server.accept()
                sock = accepted
                if (isCanceled(sid)) throw IOException("cancelled")
                val dev = accepted.remoteDevice
                // 只接受已配对设备，防止陌生设备连接（必须在关闭 socket 之前检查）
                if (dev.bondState != BluetoothDevice.BOND_BONDED) {
                    try { accepted.close() } catch (_: Throwable) {}
                    throw IOException("已拒绝未配对设备的连接")
                }
                synchronized(lock) { if (sid == sessionId) clientSocket = accepted }
                try { server.close() } catch (_: Throwable) {}
                synchronized(lock) { if (sid == sessionId) serverSocket = null }
                val peerName = try {
                    dev.name?.takeIf { it.isNotBlank() } ?: dev.address
                } catch (_: Throwable) {
                    dev.address ?: "已配对设备"
                }
                setState(sid, phase = "connected", peer = peerName, message = "已连接 $peerName，等待数据…")
                input = DataInputStream(BufferedInputStream(accepted.inputStream, 32 * 1024))
                val magic = ByteArray(4)
                input.readFully(magic)
                if (magic[0] != MAGIC0 || magic[1] != MAGIC1 || magic[2] != MAGIC2 || magic[3] != MAGIC3) {
                    throw IOException("数据格式不正确")
                }
                val version = input.readUnsignedByte()
                if (version != 1) throw IOException("备份版本不受支持，请升级应用后重试")
                val flags = input.readUnsignedByte()
                val payloadLen = input.readInt()
                val origLen = input.readInt()
                val crc = input.readInt()
                if (payloadLen <= 0 || payloadLen.toLong() > MAX_COMPRESSED ||
                    origLen <= 0 || origLen.toLong() > MAX_RAW
                ) {
                    throw IOException("备份体积异常，已中止接收")
                }
                setState(sid, phase = "receiving", total = payloadLen.toLong(), sent = 0L, message = "正在接收备份…")
                val payload = ByteArray(payloadLen)
                var off = 0
                val buf = ByteArray(CHUNK)
                while (off < payloadLen) {
                    if (isCanceled(sid)) throw IOException("cancelled")
                    val n = input.read(buf, 0, minOf(CHUNK, payloadLen - off))
                    if (n < 0) throw IOException("连接中断，数据不完整")
                    System.arraycopy(buf, 0, payload, off, n)
                    off += n
                    setState(sid, sent = off.toLong())
                }
                setState(sid, phase = "verifying", message = "正在校验备份…")
                val raw: ByteArray = if ((flags and 1) != 0) {
                    GZIPInputStream(ByteArrayInputStream(payload)).use { gis ->
                        val out = ByteArrayOutputStream()
                        val b = ByteArray(32 * 1024)
                        while (true) {
                            val n = gis.read(b)
                            if (n < 0) break
                            if (out.size() + n > MAX_RAW) throw IOException("备份解压后体积异常")
                            out.write(b, 0, n)
                        }
                        out.toByteArray()
                    }
                } else {
                    payload
                }
                if (raw.size != origLen) throw IOException("备份长度校验失败")
                val actualCrc = CRC32().apply { update(raw) }.value.toInt()
                if (actualCrc != crc) throw IOException("备份校验失败（数据不完整或已损坏）")
                val text = String(raw, Charsets.UTF_8)
                if (!text.contains("\"app\"") || !text.contains("shixue-ai")) {
                    throw IOException("这不是拾学 AI 的备份数据")
                }
                synchronized(lock) {
                    if (sid == sessionId) {
                        received = text
                        phase = "done"
                        message = "接收完成"
                    }
                }
            } catch (e: Throwable) {
                if (isCanceled(sid) || e.message == "cancelled") {
                    setState(sid, phase = "idle", message = "已取消")
                } else {
                    setState(sid, phase = "error", message = "接收失败：${e.message ?: "蓝牙连接异常"}")
                }
            } finally {
                try { input?.close() } catch (_: Throwable) {}
                try { sock?.close() } catch (_: Throwable) {}
                try { server?.close() } catch (_: Throwable) {}
                synchronized(lock) {
                    if (sid == sessionId) {
                        clientSocket = null
                        serverSocket = null
                    }
                }
            }
        }, "shixue-bt-receive").start()
        result.success(true)
    }

    /* ---------------- 状态轮询 / 取消 ---------------- */

    fun poll(): Map<String, Any?> = synchronized(lock) {
        val m = LinkedHashMap<String, Any?>()
        m["phase"] = phase
        m["sent"] = sent
        m["total"] = total
        m["message"] = message
        m["peer"] = peer
        m["hasReceived"] = received != null
        m
    }

    fun takeReceived(): String? = synchronized(lock) {
        val t = received
        received = null
        t
    }

    fun cancel() {
        synchronized(lock) {
            ++sessionId
            cancelLocked()
            if (phase != "done" && phase != "error") {
                phase = "idle"
                message = "已取消"
            }
        }
    }

    fun shutdown() {
        synchronized(lock) {
            ++sessionId
            cancelLocked()
            received = null
            permRequesting = false
            pendingPermResults.clear()
        }
    }

    private fun cancelLocked() {
        canceled = true
        try { serverSocket?.close() } catch (_: Throwable) {}
        try { clientSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
        clientSocket = null
    }

    private fun isCanceled(sid: Int): Boolean = synchronized(lock) {
        canceled || sid != sessionId
    }

    private fun setState(
        sid: Int,
        phase: String? = null,
        message: String? = null,
        sent: Long? = null,
        total: Long? = null,
        peer: String? = null
    ) {
        synchronized(lock) {
            if (sid != sessionId) return
            if (phase != null) this.phase = phase
            if (message != null) this.message = message
            if (sent != null) this.sent = sent
            if (total != null) this.total = total
            if (peer != null) this.peer = peer
        }
    }
}

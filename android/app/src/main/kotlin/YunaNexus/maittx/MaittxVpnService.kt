package yunanexus.maittx

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log

class MaittxVpnService : VpnService() {

    companion object {
        private const val TAG = "MaittxVpnService"
        private const val NOTIFICATION_ID = 1
        private const val CHANNEL_ID = "maittx_vpn_channel"
        private const val MITM_PROXY_HOST = "127.0.0.1"
        private const val MITM_PROXY_PORT = 8333

        const val ACTION_START = "yunanexus.maittx.START_VPN"
        const val ACTION_STOP = "yunanexus.maittx.STOP_VPN"
        const val ACTION_UPDATE_NOTIFICATION = "yunanexus.maittx.UPDATE_VPN_NOTIFICATION"

        @Volatile
        var isRunning = false
            private set

        private var instance: MaittxVpnService? = null

        fun updateNotification(text: String) {
            instance?.updateNotificationText(text)
        }
    }

    private var vpnInterface: ParcelFileDescriptor? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> startVpn()
            ACTION_STOP -> stopVpn()
            ACTION_UPDATE_NOTIFICATION -> {
                val text = intent.getStringExtra("notification_text") ?: "正在抓取成绩数据..."
                updateNotificationText(text)
            }
        }
        return START_STICKY
    }

    private fun startVpn() {
        if (isRunning) {
            Log.d(TAG, "VPN already running")
            return
        }

        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                Log.e(TAG, "setHttpProxy requires API 33+, current API: ${Build.VERSION.SDK_INT}")
                stopSelf()
                return
            }

            val builder = Builder()

            // VPN 地址 - 必须设置才能建立 VPN
            builder.addAddress("10.0.0.2", 32)

            // 最小路由 - 只路由 10.0.0.0/24，不会捕获任何真实流量
            // 这足以让 VPN 成为默认网络，使 setHttpProxy 生效
            builder.addRoute("10.0.0.0", 24)

            // DNS 服务器
            builder.addDnsServer("8.8.8.8")
            builder.addDnsServer("8.8.4.4")

            builder.setSession("maittx")
            builder.setMtu(1500)

            // 核心：设置 HTTP 代理指向本地 MITM 代理
            // 微信 WebView 会使用系统代理设置，发送 CONNECT 请求到 127.0.0.1:8333
            // exclusionList 为空 = 所有域名都走代理
            builder.setHttpProxy(
                ProxyInfo.buildDirectProxy(MITM_PROXY_HOST, MITM_PROXY_PORT, listOf())
            )

            // 排除本 app 的流量，防止回环
            // 本 app 的所有连接（包括 MITM 代理的转发和数据抓取）都走底层网络
            builder.addDisallowedApplication("yunanexus.maittx")

            vpnInterface = builder.establish()
            if (vpnInterface == null) {
                Log.e(TAG, "Failed to establish VPN interface (user may have denied permission)")
                stopSelf()
                return
            }

            isRunning = true
            startForeground(NOTIFICATION_ID, createNotification())

            Log.d(TAG, "VPN started with HTTP proxy -> $MITM_PROXY_HOST:$MITM_PROXY_PORT")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start VPN", e)
            stopVpn()
        }
    }

    private fun stopVpn() {
        isRunning = false

        try {
            vpnInterface?.close()
        } catch (e: Exception) {
            Log.e(TAG, "Error closing VPN interface", e)
        }
        vpnInterface = null

        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()

        Log.d(TAG, "VPN stopped")
    }

    override fun onDestroy() {
        instance = null
        stopVpn()
        super.onDestroy()
    }

    override fun onRevoke() {
        stopVpn()
        super.onRevoke()
    }

    private fun updateNotificationText(text: String) {
        if (!isRunning) return
        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("maittx")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentIntent(createPendingIntent())
            .setOngoing(true)
            .build()
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, notification)
    }

    private fun createPendingIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java)
        return PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "maittx VPN",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "maittx VPN 服务运行通知"
            setShowBadge(false)
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(channel)
    }

    private fun createNotification(): Notification {
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("maittx")
            .setContentText("正在抓取成绩数据...")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentIntent(createPendingIntent())
            .setOngoing(true)
            .build()
    }
}

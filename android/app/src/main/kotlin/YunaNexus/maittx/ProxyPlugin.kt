package yunanexus.maittx

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class ProxyPlugin : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val TAG = "ProxyPlugin"
        private const val METHOD_CHANNEL = "yunanexus.maittx/proxy"
        private const val EVENT_CHANNEL = "yunanexus.maittx/proxy_events"
        private const val VPN_REQUEST_CODE = 1001
        private const val CERT_EXPORT_REQUEST_CODE = 1002

        internal var instance: ProxyPlugin? = null

        fun registerWith(messenger: io.flutter.plugin.common.BinaryMessenger, activity: Activity) {
            val plugin = ProxyPlugin(activity)
            instance = plugin

            MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(plugin)
            EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(plugin)
        }
    }

    private var activity: Activity
    private var eventSink: EventChannel.EventSink? = null
    private val handler = Handler(Looper.getMainLooper())
    private var proxyServer: LocalProxyServer? = null
    private var vpnStartResult: MethodChannel.Result? = null
    private var certExportResult: MethodChannel.Result? = null
    private var certExportBytes: ByteArray? = null

    constructor(activity: Activity) {
        this.activity = activity
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startProxy" -> startProxy(result)
            "stopProxy" -> stopProxy(result)
            "isProxyRunning" -> isProxyRunning(result)
            "startVpn" -> startVpn(result)
            "stopVpn" -> stopVpn(result)
            "isVpnRunning" -> isVpnRunning(result)
            "requestVpnPermission" -> requestVpnPermission(result)
            "isCaInstalled" -> isCaInstalled(result)
            "saveCaCertToDownloads" -> saveCaCertToDownloads(result)
            "notifyUploadComplete" -> {
                proxyServer?.notifyUploadComplete()
                result.success(true)
            }
            "notifyUploadError" -> {
                val msg = call.argument<String>("message") ?: "上传失败"
                proxyServer?.notifyUploadError(msg)
                result.success(true)
            }
            "updateVpnNotification" -> {
                val text = call.argument<String>("text") ?: "正在抓取成绩数据..."
                MaittxVpnService.updateNotification(text)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun startProxy(result: MethodChannel.Result) {
        try {
            if (proxyServer != null && proxyServer!!.isRunning()) {
                result.success(true)
                return
            }

            proxyServer = LocalProxyServer(
                context = activity,
                onCapturedData = { html, difficulty ->
                    sendEvent(mapOf(
                        "type" to "data",
                        "html" to html,
                        "difficulty" to difficulty
                    ))
                },
                onProgress = { type, data ->
                    val event = mutableMapOf<String, Any?>("type" to type)
                    event.putAll(data)
                    sendEvent(event)
                }
            )
            proxyServer!!.start()
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "Error starting proxy", e)
            result.error("PROXY_ERROR", e.message, null)
        }
    }

    private fun stopProxy(result: MethodChannel.Result) {
        try {
            proxyServer?.stop()
            proxyServer = null
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "Error stopping proxy", e)
            result.error("PROXY_ERROR", e.message, null)
        }
    }

    private fun isProxyRunning(result: MethodChannel.Result) {
        result.success(proxyServer?.isRunning() == true)
    }

    // ========== VPN 管理 ==========

    /**
     * 请求 VPN 权限，返回是否已授权
     */
    private fun requestVpnPermission(result: MethodChannel.Result) {
        try {
            val intent = VpnService.prepare(activity)
            if (intent != null) {
                // 需要用户授权，保存 result 以便在 onActivityResult 中回调
                vpnStartResult = result
                activity.startActivityForResult(intent, VPN_REQUEST_CODE)
            } else {
                // 已经授权
                result.success(true)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error requesting VPN permission", e)
            result.error("VPN_ERROR", e.message, null)
        }
    }

    /**
     * 处理 VPN 权限请求结果
     */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == VPN_REQUEST_CODE) {
            val result = vpnStartResult
            vpnStartResult = null
            if (resultCode == Activity.RESULT_OK) {
                result?.success(true)
            } else {
                result?.success(false)
            }
        } else if (requestCode == CERT_EXPORT_REQUEST_CODE) {
            val result = certExportResult
            val bytes = certExportBytes
            certExportResult = null
            certExportBytes = null
            if (result == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
                result.error("CERT_ERROR", "已取消保存证书", null)
                return
            }
            try {
                activity.contentResolver.openOutputStream(uri, "w")?.use { os ->
                    os.write(bytes)
                    os.flush()
                } ?: run {
                    result.error("CERT_ERROR", "无法写入所选位置", null)
                    return
                }
                result.success(uri.toString())
            } catch (e: Exception) {
                Log.e(TAG, "Error writing CA cert to SAF uri", e)
                result.error("CERT_ERROR", e.message, null)
            }
        }
    }

    /**
     * 启动内置 VPN 服务
     */
    private fun startVpn(result: MethodChannel.Result) {
        try {
            val intent = Intent(activity, MaittxVpnService::class.java)
            intent.action = MaittxVpnService.ACTION_START
            activity.startService(intent)
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "Error starting VPN", e)
            result.error("VPN_ERROR", e.message, null)
        }
    }

    /**
     * 停止内置 VPN 服务
     */
    private fun stopVpn(result: MethodChannel.Result) {
        try {
            val intent = Intent(activity, MaittxVpnService::class.java)
            intent.action = MaittxVpnService.ACTION_STOP
            activity.startService(intent)
            result.success(true)
        } catch (e: Exception) {
            Log.e(TAG, "Error stopping VPN", e)
            result.error("VPN_ERROR", e.message, null)
        }
    }

    /**
     * 检查内置 VPN 是否运行中
     */
    private fun isVpnRunning(result: MethodChannel.Result) {
        result.success(MaittxVpnService.isRunning)
    }

    // ========== CA 证书管理 ==========

    private fun isCaInstalled(result: MethodChannel.Result) {
        try {
            val installed = CertificateManager.isCaInstalled(activity)
            result.success(installed)
        } catch (e: Exception) {
            Log.e(TAG, "Error checking CA install", e)
            result.success(false)
        }
    }

    private fun saveCaCertToDownloads(result: MethodChannel.Result) {
        try {
            val path = CertificateManager.saveCaCertToDownloads(activity)
            if (path != null) {
                result.success(path)
                return
            }
            // MediaStore / 文件写入均失败，回退到系统文件选择器（SAF），
            // 让用户手动选择保存位置（通常默认就是 Downloads）。
            certExportResult = result
            certExportBytes = CertificateManager.buildCaCertificatePem(activity)
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/x-x509-ca-cert"
                putExtra(Intent.EXTRA_TITLE, CertificateManager.CA_EXPORT_FILE_NAME)
            }
            activity.startActivityForResult(intent, CERT_EXPORT_REQUEST_CODE)
        } catch (e: Exception) {
            Log.e(TAG, "Error saving CA cert", e)
            result.error("CERT_ERROR", e.message, null)
        }
    }

    // ========== 工具方法 ==========

    private fun sendEvent(event: Map<String, Any?>) {
        handler.post {
            try {
                eventSink?.success(event)
            } catch (e: Exception) {
                Log.e(TAG, "Error sending event", e)
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }
}

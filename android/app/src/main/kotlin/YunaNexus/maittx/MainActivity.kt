package yunanexus.maittx

import android.content.Intent
import android.content.ClipData
import android.content.ClipboardManager
import android.os.Bundle
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 请求使用设备可用的高刷新率。preferredRefreshRate 只在部分 ROM 上
        // 生效；再精确指定 preferredDisplayModeId 为设备支持的最高刷新率
        // 模式，避免高刷屏（120Hz+）掉到 60fps。
        val mode = display?.supportedModes?.maxByOrNull { it.refreshRate }
        window.attributes = window.attributes.apply {
            preferredRefreshRate = mode?.refreshRate ?: 120f
            if (mode != null) preferredDisplayModeId = mode.modeId
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ProxyPlugin.registerWith(flutterEngine.dartExecutor.binaryMessenger, this)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "yunanexus.maittx/chart_capture"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "copyImageToClipboard" -> {
                    val bytes = call.argument<ByteArray>("png")
                    if (bytes == null || bytes.isEmpty()) {
                        result.error("INVALID_IMAGE", "PNG 数据为空", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = File(cacheDir, "maittx-chart-clipboard.png")
                        file.writeBytes(bytes)
                        val uri = FileProvider.getUriForFile(
                            this,
                            "${applicationContext.packageName}.fileprovider",
                            file,
                        )
                        val clip = ClipData.newUri(contentResolver, "maittx 谱面截图", uri)
                        getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("CLIPBOARD_ERROR", error.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        ProxyPlugin.instance?.onActivityResult(requestCode, resultCode, data)
    }
}

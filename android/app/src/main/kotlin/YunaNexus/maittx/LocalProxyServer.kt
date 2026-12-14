package yunanexus.maittx

import android.content.Context
import android.util.Log
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.KeyManager
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

class LocalProxyServer(
    private val context: Context,
    private val onCapturedData: (String, Int) -> Unit,
    private val onProgress: (String, Map<String, Any>) -> Unit
) {
    companion object {
        private const val TAG = "LocalProxyServer"
        const val PORT = 8333
        private const val TARGET_HOST = "maimai.wahlap.com"
        private const val TARGET_PATH_HOME = "/maimai-mobile/home"
        private const val TARGET_PATH_RECORD = "/maimai-mobile/record/musicSort/search/"
        // 自身请求标记，用于识别 fetchPage/forwardRequest 发出的请求，避免 MITM 回环
        // 注意：使用内置 VPN 时，addDisallowedApplication 已排除本 app，不再需要此标记
        const val SELF_REQUEST_HEADER = "X-Maittx-Self"
    }

    private var serverSocket: ServerSocket? = null
    private var running = false
    private val executor = Executors.newCachedThreadPool()
    private val hostKeyManagers = ConcurrentHashMap<String, Array<KeyManager>>()

    fun start() {
        if (running) return
        running = true
        executor.submit {
            try {
                serverSocket = ServerSocket(PORT)
                Log.d(TAG, "Proxy server started on port $PORT")

                while (running) {
                    try {
                        val client = serverSocket?.accept() ?: break
                        executor.submit { handleClient(client) }
                    } catch (e: Exception) {
                        if (running) Log.e(TAG, "Error accepting connection", e)
                    }
                }
            } catch (e: Exception) {
                Log.e(TAG, "Proxy server error", e)
            }
        }
    }

    fun stop() {
        running = false
        try {
            serverSocket?.close()
        } catch (e: Exception) {
            Log.e(TAG, "Error closing server socket", e)
        }
        serverSocket = null
        executor.shutdownNow()
        Log.d(TAG, "Proxy server stopped")
    }

    fun isRunning(): Boolean = running

    // ========== 客户端处理 ==========

    private fun handleClient(client: Socket) {
        try {
            client.soTimeout = 30000
            val reader = BufferedReader(InputStreamReader(client.getInputStream(), "UTF-8"))
            val firstLine = reader.readLine() ?: return

            Log.d(TAG, "Request: $firstLine")

            val parts = firstLine.split(" ")
            if (parts.size < 3) return

            val method = parts[0]
            val url = parts[1]

            val headers = readHeaders(reader)

            if (method.equals("CONNECT", ignoreCase = true)) {
                handleConnect(client, url, headers)
            } else {
                handleHttp(client, method, url, headers, reader)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error handling client", e)
        } finally {
            try {
                client.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun readHeaders(reader: BufferedReader): MutableMap<String, String> {
        val headers = mutableMapOf<String, String>()
        while (true) {
            val line = reader.readLine() ?: break
            if (line.isEmpty()) break
            val colonIdx = line.indexOf(':')
            if (colonIdx > 0) {
                val key = line.substring(0, colonIdx).trim()
                val value = line.substring(colonIdx + 1).trim()
                headers[key] = value
            }
        }
        return headers
    }

    private fun handleConnect(client: Socket, url: String, headers: Map<String, String>) {
        val hostPort = url.split(":")
        val host = hostPort[0]
        val port = if (hostPort.size > 1) hostPort[1].toInt() else 443

        // 检测自身请求标记：如果是 fetchPage/forwardRequest 发出的请求，直接隧道转发，避免 MITM 回环
        val isSelfRequest = headers[SELF_REQUEST_HEADER] != null || headers[SELF_REQUEST_HEADER.lowercase()] != null
        val shouldMitm = !isSelfRequest && host.equals(TARGET_HOST, ignoreCase = true)

        if (shouldMitm) {
            handleMitmConnect(client, host, port, headers)
        } else {
            if (isSelfRequest) {
                Log.d(TAG, "Self-request detected for $host, tunneling directly to real server")
            }
            handleTunnelConnect(client, host, port, headers)
        }
    }

    /**
     * 非目标域名的 CONNECT 请求，直接隧道转发
     * Clash 配置中 PROCESS-NAME 规则让本 app 的出站连接直连，避免回环
     */
    private fun handleTunnelConnect(client: Socket, host: String, port: Int, headers: Map<String, String>) {
        try {
            val remote = Socket()
            remote.connect(InetSocketAddress(host, port), 10000)
            remote.soTimeout = 30000

            val output = client.getOutputStream()
            output.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray())
            output.flush()

            val t1 = Thread {
                try {
                    val input = client.getInputStream()
                    val remoteOutput = remote.getOutputStream()
                    val buf = ByteArray(8192)
                    var len: Int
                    while (input.read(buf).also { len = it } != -1) {
                        remoteOutput.write(buf, 0, len)
                        remoteOutput.flush()
                    }
                } catch (_: Exception) {
                } finally {
                    try { remote.close() } catch (_: Exception) {}
                }
            }
            val t2 = Thread {
                try {
                    val remoteInput = remote.getInputStream()
                    val clientOutput = client.getOutputStream()
                    val buf = ByteArray(8192)
                    var len: Int
                    while (remoteInput.read(buf).also { len = it } != -1) {
                        clientOutput.write(buf, 0, len)
                        clientOutput.flush()
                    }
                } catch (_: Exception) {
                } finally {
                    try { client.close() } catch (_: Exception) {}
                }
            }
            t1.start()
            t2.start()
            t1.join()
            t2.join()
        } catch (e: Exception) {
            Log.e(TAG, "Tunnel connect error for $host:$port", e)
            try {
                client.getOutputStream().write("HTTP/1.1 502 Bad Gateway\r\n\r\n".toByteArray())
                client.getOutputStream().flush()
            } catch (_: Exception) {
            }
        }
    }

    /**
     * 目标域名的 MITM 拦截
     */
    private fun handleMitmConnect(client: Socket, host: String, port: Int, headers: Map<String, String>) {
        try {
            val keyManagers = getKeyManagersForHost(host)
            val sslContext = SSLContext.getInstance("TLS")
            sslContext.init(keyManagers, null, null)

            val output = client.getOutputStream()
            output.write("HTTP/1.1 200 Connection Established\r\n\r\n".toByteArray())
            output.flush()

            val sslSocket = sslContext.socketFactory.createSocket(
                client, host, client.port, true
            ) as SSLSocket

            // 启用 SNI
            val sslParams = sslSocket.sslParameters
            sslParams.serverNames = listOf(javax.net.ssl.SNIHostName(host))
            sslSocket.sslParameters = sslParams

            // 只启用设备支持的 TLS 版本
            sslSocket.enabledProtocols = sslSocket.supportedProtocols.filter {
                it.startsWith("TLSv")
            }.toTypedArray()

            sslSocket.useClientMode = false

            try {
                sslSocket.startHandshake()
                Log.d(TAG, "MITM SSL handshake succeeded for $host")
            } catch (e: javax.net.ssl.SSLHandshakeException) {
                Log.d(TAG, "MITM SSL handshake failed for $host (expected, WeChat will retry): ${e.message}")
                return
            }

            val sslReader = BufferedReader(InputStreamReader(sslSocket.getInputStream(), "UTF-8"))
            val firstLine = sslReader.readLine() ?: return
            Log.d(TAG, "MITM request: $firstLine")

            val requestParts = firstLine.split(" ")
            if (requestParts.size < 3) return

            val method = requestParts[0]
            val path = requestParts[1]
            val requestHeaders = readHeaders(sslReader)
            val requestBody = readRequestBody(sslReader, requestHeaders)

            // 检测自身请求标记：如果是 fetchPage 发出的请求，直接隧道转发到真实服务器
            // 这避免了 forwardRequest → VPN → Clash → MITM 代理的无限回环
            val isSelfRequest = requestHeaders[SELF_REQUEST_HEADER] != null ||
                requestHeaders[SELF_REQUEST_HEADER.lowercase()] != null

            if (isSelfRequest) {
                Log.d(TAG, "Self-request detected in MITM for $host$path, switching to tunnel mode")
                // 关闭 MITM SSL socket，改用隧道模式
                // 由于已经做了 MITM 握手，我们需要在这里直接转发请求到真实服务器
                forwardSelfRequest(sslSocket, method, host, path, requestHeaders, requestBody)
                return
            }

            val fullUrl = "https://$host$path"

            // 拦截 home 页面和带 ?t= 参数的入口页面
            if (path.startsWith(TARGET_PATH_HOME) || path.startsWith("/maimai-mobile/?")) {
                handleHomeRequest(sslSocket, host, path, requestHeaders, requestBody)
            } else {
                forwardRequest(sslSocket, method, fullUrl, requestHeaders, requestBody)
            }

        } catch (e: Exception) {
            Log.e(TAG, "MITM connect error for $host:$port", e)
        }
    }

    /**
     * 处理自身请求（fetchPage 发出的请求）
     * 通过 IP 直连真实服务器，不发送 SNI，避免 Clash DOMAIN 规则匹配
     * 这样 Clash 会走 MATCH,DIRECT 规则，直连到真实服务器
     */
    private fun forwardSelfRequest(
        clientSslSocket: SSLSocket,
        method: String,
        host: String,
        path: String,
        headers: Map<String, String>,
        body: String
    ) {
        try {
            // 解析真实 IP 地址
            val addresses = java.net.InetAddress.getAllByName(host)
            if (addresses.isEmpty()) {
                Log.e(TAG, "Cannot resolve IP for $host")
                return
            }
            val realIp = addresses.first()
            Log.d(TAG, "Self-request: connecting to real server $host via IP ${realIp.hostAddress}")

            // 创建到真实 IP 的 TCP 连接（不经过 Clash 的 DOMAIN 规则匹配）
            val rawSocket = Socket()
            rawSocket.connect(java.net.InetSocketAddress(realIp, 443), 15000)
            rawSocket.soTimeout = 30000

            // 升级为 SSL 连接，不设置 SNI（避免 Clash 通过 SNI 匹配 DOMAIN 规则）
            val sslContext = SSLContext.getInstance("TLS")
            sslContext.init(null, null, null)
            val sslSocket = sslContext.socketFactory.createSocket(
                rawSocket, realIp.hostAddress, rawSocket.port, true
            ) as SSLSocket

            // 不设置 SNI，让 Clash 无法识别域名
            // 只启用支持的 TLS 版本
            sslSocket.enabledProtocols = sslSocket.supportedProtocols.filter {
                it.startsWith("TLSv")
            }.toTypedArray()

            sslSocket.startHandshake()
            Log.d(TAG, "Self-request: SSL handshake with real server succeeded")

            // 构建并发送 HTTP 请求
            val requestBuilder = StringBuilder()
            val queryPath = if (path.startsWith("/")) path else "/$path"
            requestBuilder.append("$method $queryPath HTTP/1.1\r\n")
            requestBuilder.append("Host: $host\r\n")

            // 复制请求头，移除自身标记和逐跳头
            for ((key, value) in headers) {
                val lowerKey = key.lowercase()
                if (lowerKey !in listOf("host", "connection", "proxy-connection", "proxy-authorization", SELF_REQUEST_HEADER.lowercase())) {
                    requestBuilder.append("$key: $value\r\n")
                }
            }
            requestBuilder.append("Connection: close\r\n")

            if (body.isNotEmpty()) {
                requestBuilder.append("Content-Length: ${body.toByteArray(Charsets.UTF_8).size}\r\n")
            }

            requestBuilder.append("\r\n")

            val sslOutput = sslSocket.getOutputStream()
            sslOutput.write(requestBuilder.toString().toByteArray(Charsets.UTF_8))

            if (body.isNotEmpty()) {
                sslOutput.write(body.toByteArray(Charsets.UTF_8))
            }
            sslOutput.flush()

            // 读取真实服务器的响应并转发回客户端
            val sslInput = sslSocket.getInputStream()
            val clientOutput = clientSslSocket.getOutputStream()

            val buf = ByteArray(8192)
            var len: Int
            while (sslInput.read(buf).also { len = it } != -1) {
                clientOutput.write(buf, 0, len)
                clientOutput.flush()
            }

            Log.d(TAG, "Self-request forwarded successfully: $method $path")

            sslSocket.close()
            rawSocket.close()
        } catch (e: Exception) {
            Log.e(TAG, "Error forwarding self-request via IP: $method $host$path", e)
            // 返回 502 错误给客户端
            try {
                val output = clientSslSocket.getOutputStream()
                output.write("HTTP/1.1 502 Bad Gateway\r\n\r\n".toByteArray())
                output.flush()
            } catch (_: Exception) {}
        }
    }

    private fun readRequestBody(reader: BufferedReader, headers: Map<String, String>): String {
        val contentLength = headers["Content-Length"]?.toIntOrNull() ?: 0
        if (contentLength <= 0) return ""
        val chars = CharArray(contentLength)
        var read = 0
        while (read < contentLength) {
            val n = reader.read(chars, read, contentLength - read)
            if (n == -1) break
            read += n
        }
        return String(chars, 0, read)
    }

    private var progressOutputStream: java.io.OutputStream? = null
    // 用于等待后台抓取线程完成，防止 handleClient 在 chunked 响应完成前关闭连接
    private val fetchLatch = java.util.concurrent.CountDownLatch(1)
    // 用于等待上传完成（Flutter 调用 notifyUploadComplete/Error 后释放）
    private val uploadLatch = java.util.concurrent.CountDownLatch(1)
    // 用于同步多线程对 progressOutputStream 的写入
    private val chunkLock = Any()
    // 上传结果标志：null=未完成, true=成功, false=失败
    @Volatile private var uploadSuccess: Boolean? = null
    // 上传失败时的错误消息
    @Volatile private var uploadErrorMessage: String? = null

    private fun handleHomeRequest(
        sslSocket: SSLSocket,
        host: String,
        path: String,
        requestHeaders: Map<String, String>,
        requestBody: String
    ) {
        try {
            Log.d(TAG, "Intercepted maimai home request: $path")

            val wechatCookies = requestHeaders["Cookie"] ?: requestHeaders["cookie"] ?: ""
            Log.d(TAG, "WeChat cookies (for reference): ${wechatCookies.take(80)}...")
            Log.d(TAG, "WeChat User-Agent: ${requestHeaders["User-Agent"] ?: "unknown"}")

            onProgress("start", mapOf("message" to "开始抓取成绩数据"))

            val tokenUrl = "https://$TARGET_HOST$path"

            // 发送初始进度页面（使用 chunked 传输编码，后续可追加更新）
            sendProgressPageChunked(sslSocket)

            Thread {
                try {
                    fetchAllPagesWithFreshSession(tokenUrl)
                } finally {
                    // 通知主线程抓取已完成
                    fetchLatch.countDown()
                }
            }.start()

            // 等待后台线程完成
            fetchLatch.await(120, java.util.concurrent.TimeUnit.SECONDS)

            // 等待 Flutter 端上传完成，期间发送 keep-alive 心跳防止 WebView 超时
            // 如果抓取过程中已出错（sendEndChunk 已调用），progressOutputStream 为 null，跳过等待
            if (progressOutputStream != null) {
                var uploadWaitSeconds = 0L
                while (!uploadLatch.await(3, java.util.concurrent.TimeUnit.SECONDS)) {
                    uploadWaitSeconds += 3
                    if (uploadWaitSeconds > 120) break
                    try {
                        sendChunk("<!-- ka -->")
                    } catch (_: Exception) {
                        break
                    }
                }
                // 在此线程统一发送最终状态和终止 chunked 响应，
                // 确保所有 chunk 写入与 socket close 在同一线程顺序执行，避免跨线程竞争
                val js = when (uploadSuccess) {
                    true -> {
                        buildString {
                            append("document.getElementById('status').textContent='上传完成！';")
                            append("document.getElementById('status').className='success';")
                            append("document.getElementById('progressFill').style.width='100%';")
                            append("document.querySelector('.hint').textContent='可以关闭此页面了';")
                            for (i in 0..5) {
                                append("document.getElementById('chip$i').className='diff-chip done';")
                            }
                        }
                    }
                    false -> {
                        val msg = (uploadErrorMessage ?: "上传失败").replace("'", "\\'")
                        "document.getElementById('status').textContent='$msg';document.getElementById('status').className='error';"
                    }
                    null -> {
                        // 超时：uploadLatch 在 120 秒内未被 countDown
                        "document.getElementById('status').textContent='上传超时，请重试';document.getElementById('status').className='error';"
                    }
                }
                sendChunk("<script>$js</script>")
                sendChunk("</body></html>")
                sendEndChunk()
            }

        } catch (e: Exception) {
            Log.e(TAG, "Error handling home request", e)
            onProgress("error", mapOf("message" to "处理请求失败: ${e.message ?: "未知错误"}"))
            // 尝试发送错误信息并终止 chunked 响应
            try {
                val errMsg = (e.message ?: "未知错误").replace("'", "\\'")
                sendChunk("<script>document.getElementById('status').textContent='$errMsg';document.getElementById('status').className='error';</script>")
                sendChunk("</body></html>")
                sendEndChunk()
            } catch (_: Exception) {}
            fetchLatch.countDown()
            uploadLatch.countDown()
        }
    }

    /**
     * 通过底层网络直连 token URL，建立全新会话，然后抓取所有难度成绩页
     * 参考 Node.js 项目的 getCookieByAuthUrl() + updateMaimaiScore() 流程
     */
    private fun fetchAllPagesWithFreshSession(tokenUrl: String) {
        try {
            // 第一步：请求 token URL（不带任何 Cookie），建立全新会话
            // 服务端消费 ?t= token，设置 Set-Cookie（_t, userId 等）
            onProgress("step", mapOf("difficulty" to -1, "total" to 6, "message" to "正在建立会话..."))
            sendProgressUpdate("start", emptyMap())
            sendProgressUpdate("step", mapOf("difficulty" to -1, "total" to 6, "message" to "正在建立会话..."))
            Log.d(TAG, "Step 1: Visiting token URL to establish fresh session")
            val (html, tokenCookies) = fetchViaUnderlyingNetwork(tokenUrl, "")
            if (tokenCookies.isEmpty()) {
                Log.w(TAG, "No cookies from token URL, session establishment may have failed")
                // Still try with whatever we have
            }
            var currentCookies = tokenCookies.joinToString("; ") {
                val eqIdx = it.indexOf('=')
                if (eqIdx > 0) "${it.substring(0, eqIdx).trim()}=${it.substring(eqIdx + 1).trim().split(";").first()}"
                else it
            }
            Log.d(TAG, "Fresh session cookies from token URL: ${currentCookies.take(200)}...")
            Log.d(TAG, "Session established, cookies=$currentCookies")

            // 第二步：抓取各难度成绩页（token URL 的重定向已经带我们到首页，无需重复访问）
            // 落雪接口将宴会场作为独立的 UTAGE 谱面，页面入口不是 musicSort。
            val pages = listOf(
                Triple(0, "Basic", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=0"),
                Triple(1, "Advanced", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=1"),
                Triple(2, "Expert", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=2"),
                Triple(3, "Master", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=3"),
                Triple(4, "Re:Master", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=4"),
                Triple(10, "UTAGE", "/maimai-mobile/record/musicGenre/search/?genre=99&diff=10")
            )
            val total = pages.size
            val referer = "https://$TARGET_HOST/maimai-mobile/home/"

            for ((index, page) in pages.withIndex()) {
                try {
                    val diff = page.first
                    val diffName = page.second
                    val stepData = mapOf("difficulty" to index, "total" to total, "message" to "正在抓取 $diffName...")
                    onProgress("step", stepData)
                    sendProgressUpdate("step", stepData)

                    val url = "https://$TARGET_HOST${page.third}"
                    Log.d(TAG, "Fetching difficulty $diff: $url")

                    val (html, respCookies) = fetchViaUnderlyingNetwork(url, currentCookies, referer = referer)
                    if (respCookies.isNotEmpty()) {
                        currentCookies = mergeCookies(currentCookies, respCookies)
                    }

                    if (html.isNotEmpty()) {
                        Log.d(TAG, "Captured ${page.second} page, length: ${html.length}")
                        onCapturedData(html, diff)
                    } else {
                        Log.w(TAG, "Empty response for difficulty $diff")
                    }
                } catch (e: Exception) {
                    val diffName = page.second
                    Log.e(TAG, "Error fetching difficulty ${page.first}", e)
                    onProgress("error", mapOf("message" to "抓取 $diffName 失败: ${e.message ?: "未知错误"}"))
                    sendProgressUpdate("error", mapOf("message" to "抓取 $diffName 失败: ${e.message ?: "未知错误"}"))
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error in fetchAllPagesWithFreshSession", e)
            onProgress("error", mapOf("message" to "抓取失败: ${e.message ?: "未知错误"}"))
            sendProgressUpdate("error", mapOf("message" to "抓取失败: ${e.message ?: "未知错误"}"))
        }

        onProgress("done", mapOf("message" to "成绩数据抓取完成"))
        sendProgressUpdate("uploading", emptyMap())
    }

    /**
     * 通过直连请求 URL，返回 HTML 和 Set-Cookie 头
     * 使用内置 VPN 时，addDisallowedApplication 已排除本 app，所有连接自动走底层网络
     */
    private fun fetchViaUnderlyingNetwork(
        urlStr: String,
        cookies: String,
        @Suppress("UNUSED_PARAMETER") network: android.net.Network? = null,
        referer: String = ""
    ): Pair<String, List<String>> {
        var connection: HttpURLConnection? = null
        try {
            val url = URL(urlStr)
            connection = url.openConnection() as HttpURLConnection
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 15000
            connection.readTimeout = 30000
            connection.requestMethod = "GET"
            if (cookies.isNotEmpty()) {
                connection.setRequestProperty("Cookie", cookies)
            }
            connection.setRequestProperty("User-Agent",
                "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36")
            connection.setRequestProperty("Accept",
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
            connection.setRequestProperty("Accept-Language", "ja;q=1.0")
            if (referer.isNotEmpty()) {
                connection.setRequestProperty("Referer", referer)
            }

            val responseCode = connection.responseCode
            Log.d(TAG, "Underlying network response for $urlStr: $responseCode")

            val setCookies = connection.headerFields["Set-Cookie"] ?: emptyList()

            // 处理重定向
            if (responseCode in listOf(301, 302, 303, 307, 308)) {
                val location = connection.getHeaderField("Location")
                if (location != null) {
                    if (setCookies.isNotEmpty()) {
                        Log.d(TAG, "  Redirect Set-Cookie: ${setCookies.joinToString("; ").take(150)}")
                    }
                    Log.d(TAG, "  Redirect to: $location")
                    var mergedCookies = cookies
                    if (setCookies.isNotEmpty()) {
                        mergedCookies = mergeCookies(cookies, setCookies)
                    }
                    connection.disconnect()
                    // 递归调用并收集所有步骤的 Cookie（重定向 + 最终响应）
                    val (html, finalCookies) = fetchViaUnderlyingNetwork(location, mergedCookies, network, referer)
                    val allCookies = mutableListOf<String>()
                    allCookies.addAll(setCookies)  // 重定向步骤的 Cookie
                    allCookies.addAll(finalCookies)  // 最终响应的 Cookie
                    return Pair(html, allCookies)
                }
            }

            if (responseCode != 200) {
                Log.w(TAG, "Non-OK response: $responseCode for $urlStr")
                return Pair("", setCookies)
            }

            val baos = ByteArrayOutputStream()
            connection.inputStream.copyTo(baos)
            val html = baos.toString("UTF-8")
            Log.d(TAG, "Fetched via underlying: ${html.length} bytes, preview: ${html.take(200)}")
            return Pair(html, setCookies)
        } catch (e: Exception) {
            Log.e(TAG, "Error fetching via underlying network: $urlStr", e)
            return Pair("", emptyList())
        } finally {
            connection?.disconnect()
        }
    }

    private fun fetchAllDifficultyPages(cookies: String) {
            val pages = listOf(
                Triple(0, "Basic", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=0"),
                Triple(1, "Advanced", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=1"),
                Triple(2, "Expert", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=2"),
                Triple(3, "Master", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=3"),
                Triple(4, "Re:Master", "$TARGET_PATH_RECORD?search=A&sort=1&playCheck=on&diff=4"),
                Triple(10, "UTAGE", "/maimai-mobile/record/musicGenre/search/?genre=99&diff=10")
            )
            val total = pages.size

        // 手动管理 Cookie，不依赖 CookieManager（因为 MITM 回环会导致 CookieManager 失效）
        var currentCookies = cookies

        try {
            // 1. 先访问首页，获取服务器设置的 Cookie（如 _t 等）
            onProgress("step", mapOf(
                "difficulty" to -1,
                "total" to total,
                "message" to "正在建立会话..."
            ))
            Log.d(TAG, "Visiting home page first to establish session")
            val (homeHtml, homeCookies) = fetchPageWithCookies("https://$TARGET_HOST/maimai-mobile/home", currentCookies)
            Log.d(TAG, "Home page response length: ${homeHtml.length}")

            // 合并 Cookie：将服务器返回的 Set-Cookie 合并到现有 Cookie 中
            if (homeCookies.isNotEmpty()) {
                currentCookies = mergeCookies(currentCookies, homeCookies)
                Log.d(TAG, "Merged cookies after home page: ${currentCookies.take(80)}...")
            }

            // 2. 抓取各难度成绩页面
            for ((index, page) in pages.withIndex()) {
                val diff = page.first
                try {
                    onProgress("step", mapOf(
                        "difficulty" to index,
                        "total" to total,
                        "message" to "正在抓取 ${page.second}..."
                    ))

                    val url = "https://$TARGET_HOST${page.third}"
                    Log.d(TAG, "Fetching difficulty $diff: $url")

                    val (html, responseCookies) = fetchPageWithCookies(url, currentCookies)
                    // 合并响应 Cookie
                    if (responseCookies.isNotEmpty()) {
                        currentCookies = mergeCookies(currentCookies, responseCookies)
                    }

                    if (html.isNotEmpty()) {
                        Log.d(TAG, "Captured ${page.second} page, length: ${html.length}")
                        Log.d(TAG, "Page preview: ${html.take(300)}")
                        onCapturedData(html, diff)
                    } else {
                        Log.w(TAG, "Empty response for difficulty $diff")
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Error fetching difficulty $diff", e)
                    onProgress("error", mapOf("message" to "抓取 ${page.second} 失败: ${e.message ?: "未知错误"}"))
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error in fetchAllDifficultyPages", e)
        }

        onProgress("done", mapOf("message" to "成绩数据抓取完成"))
    }

    /**
     * 合并 Cookie：将新的 Cookie 值覆盖到现有 Cookie 中
     * 参考项目的 seedCookieJar 实现，强制 Path="/"
     */
    private fun mergeCookies(existingCookies: String, newCookieHeaders: List<String>): String {
        val cookieMap = linkedMapOf<String, String>()

        // 解析现有 Cookie
        for (pair in existingCookies.split(";")) {
            val trimmed = pair.trim()
            if (trimmed.isEmpty()) continue
            val eqIdx = trimmed.indexOf('=')
            if (eqIdx > 0) {
                val name = trimmed.substring(0, eqIdx).trim()
                val value = trimmed.substring(eqIdx + 1).trim()
                cookieMap[name] = value
            }
        }

        // 解析新的 Set-Cookie 头并合并
        for (header in newCookieHeaders) {
            // Set-Cookie 格式: name=value; Path=/; Expires=...
            val mainPart = header.split(";").firstOrNull() ?: continue
            val eqIdx = mainPart.indexOf('=')
            if (eqIdx > 0) {
                val name = mainPart.substring(0, eqIdx).trim()
                val value = mainPart.substring(eqIdx + 1).trim()
                cookieMap[name] = value
            }
        }

        return cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    /**
     * 抓取页面并返回 HTML 内容和 Set-Cookie 头
     * 通过 raw Socket + IP 直连（无 SNI）绕过 Clash DOMAIN 规则匹配
     * 请求走 VPN 隧道（与 WeChat 同一网络路径），但 Clash 无法匹配 DOMAIN 规则，走 DIRECT 直连
     */
    private fun fetchPageWithCookies(urlStr: String, cookies: String): Pair<String, List<String>> {
        try {
            val url = URL(urlStr)
            val host = url.host
            val path = if (url.query != null) "${url.path}?${url.query}" else url.path
            val port = if (url.port != -1) url.port else 443

            Log.d(TAG, "fetchPageWithCookies: connecting to $host via IP for $path")

            // 解析 IP
            val addresses = java.net.InetAddress.getAllByName(host)
            if (addresses.isEmpty()) {
                Log.e(TAG, "Cannot resolve IP for $host")
                return Pair("", emptyList())
            }
            val realIp = addresses.first()
            Log.d(TAG, "Resolved $host to ${realIp.hostAddress}")

            // raw Socket 连接到 IP（经过 VPN 但 Clash 无法匹配 DOMAIN 规则）
            val rawSocket = Socket()
            rawSocket.connect(java.net.InetSocketAddress(realIp, port), 15000)
            rawSocket.soTimeout = 30000

            // SSL 握手，不设置 SNI（避免 Clash 通过 SNI 匹配）
            val sslContext = SSLContext.getInstance("TLS")
            sslContext.init(null, null, null)
            val sslSocket = sslContext.socketFactory.createSocket(
                rawSocket, realIp.hostAddress, port, true
            ) as SSLSocket
            sslSocket.enabledProtocols = sslSocket.supportedProtocols.filter {
                it.startsWith("TLSv")
            }.toTypedArray()

            try {
                sslSocket.startHandshake()
                Log.d(TAG, "SSL handshake with $host via IP ${realIp.hostAddress} succeeded")
            } catch (e: Exception) {
                // 如果不带 SNI 失败（服务器需要 SNI），尝试带 SNI
                Log.w(TAG, "SSL handshake without SNI failed, retrying with SNI: ${e.message}")
                rawSocket.close()
                val socket2 = Socket()
                socket2.connect(java.net.InetSocketAddress(realIp, port), 15000)
                socket2.soTimeout = 30000
                val sslCtx2 = SSLContext.getInstance("TLS")
                sslCtx2.init(null, null, null)
                val sslSocket2 = sslCtx2.socketFactory.createSocket(
                    socket2, realIp.hostAddress, port, true
                ) as SSLSocket
                sslSocket2.enabledProtocols = sslSocket2.supportedProtocols.filter {
                    it.startsWith("TLSv")
                }.toTypedArray()
                val sslParams = sslSocket2.sslParameters
                sslParams.serverNames = listOf(javax.net.ssl.SNIHostName(host))
                sslSocket2.sslParameters = sslParams
                sslSocket2.startHandshake()
                Log.d(TAG, "SSL handshake with SNI succeeded")
                return readHttpResponse(sslSocket2, host, path, cookies, urlStr)
            }

            return readHttpResponse(sslSocket, host, path, cookies, urlStr)
        } catch (e: Exception) {
            Log.e(TAG, "Error fetching page: $urlStr", e)
            return Pair("", emptyList())
        }
    }

    /**
     * 从已建立的 SSL Socket 读取 HTTP 响应
     */
    private fun readHttpResponse(
        sslSocket: SSLSocket,
        host: String,
        path: String,
        cookies: String,
        urlStr: String
    ): Pair<String, List<String>> {
        try {
            // 构造并发送 HTTP 请求
            val request = buildString {
                append("GET $path HTTP/1.1\r\n")
                append("Host: $host\r\n")
                append("Cookie: $cookies\r\n")
                append("User-Agent: Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36\r\n")
                append("Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8\r\n")
                append("Accept-Language: ja;q=1.0\r\n")
                append("Referer: https://$TARGET_HOST/maimai-mobile/home\r\n")
                append("Connection: close\r\n")
                append("\r\n")
            }

            val output = sslSocket.getOutputStream()
            output.write(request.toByteArray(Charsets.UTF_8))
            output.flush()

            // 读取响应
            val input = sslSocket.getInputStream()
            val responseBytes = ByteArrayOutputStream()
            val buf = ByteArray(8192)
            var len: Int
            while (input.read(buf).also { len = it } != -1) {
                responseBytes.write(buf, 0, len)
            }
            sslSocket.close()

            val responseStr = responseBytes.toString("UTF-8")
            Log.d(TAG, "Raw response from $urlStr (${responseStr.length} bytes)")

            // 解析 HTTP 响应
            val headerEnd = responseStr.indexOf("\r\n\r\n")
            if (headerEnd < 0) {
                Log.w(TAG, "Invalid HTTP response (no header separator)")
                return Pair("", emptyList())
            }

            val headerSection = responseStr.substring(0, headerEnd)
            val body = responseStr.substring(headerEnd + 4)

            // 解析状态行
            val statusLineEnd = headerSection.indexOf("\r\n")
            val statusLine = if (statusLineEnd > 0) headerSection.substring(0, statusLineEnd) else headerSection
            Log.d(TAG, "Response status: $statusLine")

            // 解析 Set-Cookie 头
            val setCookies = mutableListOf<String>()
            for (line in headerSection.split("\r\n")) {
                if (line.startsWith("Set-Cookie:", ignoreCase = true)) {
                    setCookies.add(line.substring("Set-Cookie:".length).trim())
                }
            }
            if (setCookies.isNotEmpty()) {
                Log.d(TAG, "Set-Cookie from server: ${setCookies.joinToString("; ").take(150)}")
            }

            // 检查状态码
            val statusCode = statusLine.split(" ").getOrNull(1)?.toIntOrNull() ?: 0
            Log.d(TAG, "Response code for $urlStr: $statusCode, body length: ${body.length}")

            // 处理重定向
            if (statusCode in listOf(301, 302, 303, 307, 308)) {
                val location = headerSection.lines()
                    .firstOrNull { it.startsWith("Location:", ignoreCase = true) }
                    ?.substring("Location:".length)?.trim()
                if (location != null) {
                    Log.d(TAG, "Redirect to: $location")
                    var mergedCookies = cookies
                    if (setCookies.isNotEmpty()) {
                        mergedCookies = mergeCookies(cookies, setCookies)
                    }
                    return fetchPageWithCookies(location, mergedCookies)
                }
            }

            if (statusCode != 200) {
                Log.w(TAG, "Non-OK response: $statusCode for $urlStr")
                return Pair("", setCookies)
            }

            Log.d(TAG, "Fetched page via IP direct, length: ${body.length}, preview: ${body.take(200)}")
            return Pair(body, setCookies)
        } catch (e: Exception) {
            Log.e(TAG, "Error reading HTTP response from $urlStr", e)
            return Pair("", emptyList())
        }
    }

    /**
     * 创建信任我们 CA 证书的 SSL 上下文
     * 同时信任系统 CA 和我们的自定义 CA
     */
    private fun createTrustingSslContext(): SSLContext {
        val (caCert, _) = CertificateManager.ensureCaCertificate(context)

        // 加载系统默认的 TrustManager
        val defaultTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        defaultTmf.init(null as KeyStore?)
        val defaultTrustManagers = defaultTmf.trustManagers

        // 创建包含我们 CA 证书的 KeyStore
        val caKeyStore = KeyStore.getInstance("BKS", org.bouncycastle.jce.provider.BouncyCastleProvider())
        caKeyStore.load(null, "password".toCharArray())
        caKeyStore.setCertificateEntry("maittx_ca", caCert)

        // 创建信任我们 CA 的 TrustManager
        val customTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        customTmf.init(caKeyStore)
        val customTrustManagers = customTmf.trustManagers

        // 创建组合 TrustManager：先尝试系统 CA，失败再尝试自定义 CA
        val combinedTrustManager = object : X509TrustManager {
            private val systemTm = defaultTrustManagers.filterIsInstance<X509TrustManager>().firstOrNull()
            private val customTm = customTrustManagers.filterIsInstance<X509TrustManager>().firstOrNull()

            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                try {
                    systemTm?.checkClientTrusted(chain, authType)
                } catch (e: Exception) {
                    customTm?.checkClientTrusted(chain, authType)
                }
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                try {
                    systemTm?.checkServerTrusted(chain, authType)
                } catch (e: Exception) {
                    customTm?.checkServerTrusted(chain, authType)
                }
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> {
                val systemIssuers = systemTm?.acceptedIssuers ?: emptyArray()
                val customIssuers = customTm?.acceptedIssuers ?: emptyArray()
                return systemIssuers + customIssuers
            }
        }

        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf(combinedTrustManager), SecureRandom())
        return sslContext
    }

    /**
     * 发送初始进度页面（使用 chunked 传输编码）
     * 后续通过 sendProgressChunk 追加实时更新
     */
    private fun sendProgressPageChunked(sslSocket: SSLSocket) {
        try {
            val html = """
                <!DOCTYPE html>
                <html>
                <head>
                <meta charset="utf-8">
                <meta name="viewport" content="width=device-width,initial-scale=1">
                <title>maittx</title>
                <style>
                    * { margin: 0; padding: 0; box-sizing: border-box; }
                    body {
                        font-family: -apple-system, BlinkMacSystemFont, sans-serif;
                        background: #f5f5f5; color: #333;
                        min-height: 100vh; display: flex;
                        justify-content: center; align-items: center;
                    }
                    .card {
                        background: #fff; border-radius: 12px;
                        padding: 32px 24px; width: 90%; max-width: 360px;
                        box-shadow: 0 1px 3px rgba(0,0,0,.08);
                    }
                    .title { font-size: 17px; font-weight: 600; margin-bottom: 24px; }
                    #status { font-size: 14px; color: #666; margin-bottom: 20px; min-height: 22px; }
                    .progress-bar {
                        width: 100%; height: 4px; background: #eee;
                        border-radius: 2px; overflow: hidden; margin-bottom: 20px;
                    }
                    .progress-fill {
                        height: 100%; background: #4c6ef5;
                        border-radius: 2px; transition: width .3s; width: 0%;
                    }
                    .diff-list { display: flex; gap: 6px; margin-bottom: 16px; }
                    .diff-chip {
                        flex: 1; text-align: center; padding: 6px 0;
                        border-radius: 6px; font-size: 11px;
                        background: #f0f0f0; color: #999;
                    }
                    .diff-chip.active { background: #4c6ef5; color: #fff; }
                    .diff-chip.done { background: #e8f5e9; color: #43a047; }
                    #recordCount { font-size: 13px; color: #888; margin-bottom: 12px; min-height: 18px; }
                    .hint { font-size: 12px; color: #bbb; }
                    .error { color: #e53935; }
                    .success { color: #43a047; }
                </style>
                </head>
                <body>
                <div class="card">
                    <div class="title">maittx 正在获取成绩</div>
                    <div id="status">正在初始化...</div>
                    <div class="progress-bar"><div class="progress-fill" id="progressFill"></div></div>
                    <div class="diff-list">
                        <span class="diff-chip" id="chip0">Bas</span>
                        <span class="diff-chip" id="chip1">Adv</span>
                        <span class="diff-chip" id="chip2">Exp</span>
                        <span class="diff-chip" id="chip3">Mst</span>
                        <span class="diff-chip" id="chip4">Re:M</span>
                        <span class="diff-chip" id="chip5">UTG</span>
                    </div>
                    <div id="recordCount"></div>
                    <p class="hint">请勿关闭此页面</p>
                </div>""".trimIndent()

            val header = "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: text/html; charset=utf-8\r\n" +
                    "Transfer-Encoding: chunked\r\n" +
                    "Connection: close\r\n" +
                    "\r\n"

            val output = sslSocket.getOutputStream()
            progressOutputStream = output
            output.write(header.toByteArray(Charsets.UTF_8))
            output.flush()

            // 发送初始 HTML 作为第一个 chunk
            sendChunk(html)
        } catch (e: Exception) {
            Log.e(TAG, "Error sending progress page", e)
        }
    }

    /**
     * 发送一个 HTTP chunk（线程安全）
     */
    private fun sendChunk(data: String) {
        synchronized(chunkLock) {
            val output = progressOutputStream ?: return
            try {
                val bytes = data.toByteArray(Charsets.UTF_8)
                val chunk = "${bytes.size.toString(16)}\r\n".toByteArray(Charsets.UTF_8) +
                        bytes + "\r\n".toByteArray(Charsets.UTF_8)
                output.write(chunk)
                output.flush()
            } catch (e: Exception) {
                Log.d(TAG, "Error sending chunk (connection likely closed): ${e.message}")
            }
        }
    }

    /**
     * 发送进度更新到微信 WebView
     */
    private fun sendProgressUpdate(type: String, data: Map<String, Any>) {
        when (type) {
            "start" -> {
                sendChunk("<script>document.getElementById('status').textContent='正在获取成绩数据...';</script>")
            }
            "step" -> {
                val difficulty = data["difficulty"] as? Int ?: -1
                val total = data["total"] as? Int ?: 6
                val message = data["message"] as? String ?: ""

                val progress = if (difficulty >= 0) ((difficulty + 1).toDouble() / total * 100).toInt() else 0

                val js = buildString {
                    append("document.getElementById('status').textContent='${message.replace("'", "\\'")}';")
                    append("document.getElementById('progressFill').style.width='$progress%';")

                    // 更新难度标签状态
                    if (difficulty >= 0) {
                        for (i in 0 until difficulty) {
                            append("document.getElementById('chip$i').className='diff-chip done';")
                        }
                        append("document.getElementById('chip$difficulty').className='diff-chip active';")
                    }
                }
                sendChunk("<script>$js</script>")
            }
            "data" -> {
                val difficulty = data["difficulty"] as? Int ?: 0
                val count = data["count"] as? Int ?: 0
                val diffNames = listOf("Basic", "Advanced", "Expert", "Master", "Re:MASTER", "UTAGE")
                if (difficulty in diffNames.indices) {
                    sendChunk("<script>document.getElementById('recordCount').textContent+='${diffNames[difficulty]}: $count 条  ';</script>")
                }
            }
            "uploading" -> {
                sendChunk("<script>document.getElementById('status').textContent='正在导入到查分器...';</script>")
            }
            "done" -> {
                val js = buildString {
                    append("document.getElementById('status').textContent='上传完成！';")
                    append("document.getElementById('status').className='success';")
                    append("document.getElementById('progressFill').style.width='100%';")
                    append("document.querySelector('.hint').textContent='可以关闭此页面了';")
                    for (i in 0..5) {
                        append("document.getElementById('chip$i').className='diff-chip done';")
                    }
                }
                sendChunk("<script>$js</script>")
                // 不在此处终止 chunked 响应，由 handleHomeRequest 统一发送 </body></html> 和 sendEndChunk
                // 避免跨线程关闭 socket 导致 WebView 报 ERR_INCOMPLETE_CHUNKED_ENCODING
            }
            "error" -> {
                val message = (data["message"] as? String ?: "未知错误").replace("'", "\\'")
                val js = buildString {
                    append("document.getElementById('status').textContent='$message';")
                    append("document.getElementById('status').className='error';")
                }
                sendChunk("<script>$js</script>")
                sendChunk("</body></html>")
                sendEndChunk()
            }
        }
    }

    private fun sendEndChunk() {
        synchronized(chunkLock) {
            val output = progressOutputStream ?: return
            try {
                output.write("0\r\n\r\n".toByteArray(Charsets.UTF_8))
                output.flush()
            } catch (e: Exception) {
                Log.d(TAG, "Error sending end chunk: ${e.message}")
            }
            progressOutputStream = null
        }
    }

    /**
     * 通知 WebView 上传完成，显示"正在关闭代理"
     * 只设置标志位，不在此线程发送 chunk（避免与 keep-alive 争抢 chunkLock 导致死锁）
     * 由 handleHomeRequest 在 uploadLatch 释放后统一发送
     */
    fun notifyUploadComplete() {
        uploadSuccess = true
        uploadLatch.countDown()
    }

    /**
     * 通知 WebView 上传失败
     * 只设置标志位，不在此线程发送 chunk（避免与 keep-alive 争抢 chunkLock 导致死锁）
     * 由 handleHomeRequest 在 uploadLatch 释放后统一发送
     */
    fun notifyUploadError(message: String) {
        uploadSuccess = false
        uploadErrorMessage = message
        uploadLatch.countDown()
    }

    /**
     * 转发请求到真实服务器
     * 使用内置 VPN 时，addDisallowedApplication 已排除本 app，直连即可
     */
    private fun forwardRequest(
        sslSocket: SSLSocket,
        method: String,
        url: String,
        headers: Map<String, String>,
        body: String
    ) {
        try {
            val urlObj = URL(url)
            val connection = urlObj.openConnection() as HttpURLConnection
            connection.requestMethod = method
            connection.connectTimeout = 15000
            connection.readTimeout = 30000

            for ((key, value) in headers) {
                val lowerKey = key.lowercase()
                if (lowerKey !in listOf("host", "connection", "proxy-connection", "proxy-authorization")) {
                    connection.setRequestProperty(key, value)
                }
            }

            if (body.isNotEmpty()) {
                connection.doOutput = true
                connection.outputStream.write(body.toByteArray(Charsets.UTF_8))
                connection.outputStream.flush()
            }

            val responseCode = connection.responseCode
            val responseHeaders = connection.headerFields

            val output = sslSocket.getOutputStream()
            val responseBuilder = StringBuilder()
            responseBuilder.append("HTTP/1.1 $responseCode ${connection.responseMessage}\r\n")
            for ((key, values) in responseHeaders) {
                if (key == null) continue
                for (value in values) {
                    responseBuilder.append("$key: $value\r\n")
                }
            }
            responseBuilder.append("\r\n")
            output.write(responseBuilder.toString().toByteArray(Charsets.UTF_8))

            val input = if (responseCode in 200..399) connection.inputStream else connection.errorStream
            if (input != null) {
                val buf = ByteArray(8192)
                var len: Int
                while (input.read(buf).also { len = it } != -1) {
                    output.write(buf, 0, len)
                    output.flush()
                }
            }

            connection.disconnect()
        } catch (e: Exception) {
            Log.e(TAG, "Error forwarding request to $url", e)
        }
    }

    private fun handleHttp(client: Socket, method: String, url: String, headers: Map<String, String>, reader: BufferedReader) {
        try {
            val urlObj = URL(url)
            val connection = urlObj.openConnection() as HttpURLConnection
            connection.requestMethod = method
            connection.connectTimeout = 15000
            connection.readTimeout = 30000

            for ((key, value) in headers) {
                val lowerKey = key.lowercase()
                if (lowerKey !in listOf("host", "connection", "proxy-connection")) {
                    connection.setRequestProperty(key, value)
                }
            }

            val contentLength = headers["Content-Length"]?.toIntOrNull() ?: 0
            if (contentLength > 0) {
                connection.doOutput = true
                val chars = CharArray(contentLength)
                var read = 0
                while (read < contentLength) {
                    val n = reader.read(chars, read, contentLength - read)
                    if (n == -1) break
                    read += n
                }
                connection.outputStream.write(String(chars, 0, read).toByteArray(Charsets.UTF_8))
                connection.outputStream.flush()
            }

            val responseCode = connection.responseCode
            val output = client.getOutputStream()

            val responseBuilder = StringBuilder()
            responseBuilder.append("HTTP/1.1 $responseCode ${connection.responseMessage}\r\n")
            for ((key, values) in connection.headerFields) {
                if (key == null) continue
                for (value in values) {
                    responseBuilder.append("$key: $value\r\n")
                }
            }
            responseBuilder.append("\r\n")
            output.write(responseBuilder.toString().toByteArray(Charsets.UTF_8))

            val input = if (responseCode in 200..399) connection.inputStream else connection.errorStream
            if (input != null) {
                val buf = ByteArray(8192)
                var len: Int
                while (input.read(buf).also { len = it } != -1) {
                    output.write(buf, 0, len)
                    output.flush()
                }
            }

            connection.disconnect()
        } catch (e: Exception) {
            Log.e(TAG, "Error handling HTTP request: $url", e)
        }
    }

    // ========== 证书管理 ==========

    private fun getKeyManagersForHost(host: String): Array<KeyManager> {
        var managers = hostKeyManagers[host]
        if (managers == null) {
            managers = createKeyManagersForHost(host)
            hostKeyManagers[host] = managers
        }
        return managers
    }

    private fun createKeyManagersForHost(host: String): Array<KeyManager> {
        val (cert, key) = CertificateManager.generateHostCertificate(context, host)
        val (caCert, _) = CertificateManager.ensureCaCertificate(context)

        val ks = KeyStore.getInstance("BKS", org.bouncycastle.jce.provider.BouncyCastleProvider())
        ks.load(null, "password".toCharArray())
        ks.setKeyEntry("host", key, "password".toCharArray(), arrayOf(cert, caCert))

        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        kmf.init(ks, "password".toCharArray())

        return kmf.keyManagers
    }
}

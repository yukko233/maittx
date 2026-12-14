package yunanexus.maittx

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.media.MediaScannerConnection
import android.util.Log
import java.io.ByteArrayInputStream
import java.io.File
import java.math.BigInteger
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Date
import javax.security.auth.x500.X500Principal
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.KeyUsage
import org.bouncycastle.asn1.x509.SubjectKeyIdentifier
import org.bouncycastle.cert.X509CertificateHolder
import org.bouncycastle.cert.X509v3CertificateBuilder
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509ExtensionUtils
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.jce.provider.BouncyCastleProvider
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.security.Security

object CertificateManager {

    private const val CA_ALIAS = "maittx_ca"
    private const val CA_DIR = "ca"
    private const val CA_CERT_FILE = "ca_cert.pem"
    private const val CA_KEY_FILE = "ca_key.pem"
    private const val CA_KEYSTORE_FILE = "ca.jks"
    private const val CA_KEYSTORE_PASSWORD = "maittx_ca_store"

    /** 导出到公共 Downloads 目录时使用的文件名 */
    const val CA_EXPORT_FILE_NAME = "maittx_ca_cert.pem"

    private val bcProvider = BouncyCastleProvider()

    init {
        Security.addProvider(bcProvider)
    }

    private fun caDir(context: Context): File = File(context.filesDir, CA_DIR).also { it.mkdirs() }
    private fun caCertFile(context: Context) = File(caDir(context), CA_CERT_FILE)
    private fun caKeyFile(context: Context) = File(caDir(context), CA_KEY_FILE)
    private fun caKeystoreFile(context: Context) = File(caDir(context), CA_KEYSTORE_FILE)

    fun ensureCaCertificate(context: Context): Pair<X509Certificate, PrivateKey> {
        val certFile = caCertFile(context)
        val keyFile = caKeyFile(context)

        if (certFile.exists() && keyFile.exists()) {
            val cert = loadCertificate(certFile)
            val key = loadPrivateKey(keyFile)
            if (cert != null && key != null) {
                return Pair(cert, key)
            }
        }

        return generateCaCertificate(context)
    }

    private fun generateCaCertificate(context: Context): Pair<X509Certificate, PrivateKey> {
        val keyPairGenerator = KeyPairGenerator.getInstance("RSA", bcProvider)
        keyPairGenerator.initialize(2048)
        val keyPair = keyPairGenerator.generateKeyPair()

        val issuer = X500Principal("CN=maittx CA, O=maittx, C=CN")
        val subject = X500Principal("CN=maittx CA, O=maittx, C=CN")

        val now = Date()
        val notBefore = Date(now.time - 86400000L)
        val notAfter = Date(now.time + 10L * 365 * 24 * 3600 * 1000)

        val builder: X509v3CertificateBuilder = JcaX509v3CertificateBuilder(
            issuer,
            BigInteger.valueOf(System.currentTimeMillis()),
            notBefore,
            notAfter,
            subject,
            keyPair.public
        )

        val extUtils = JcaX509ExtensionUtils()
        builder.addExtension(Extension.subjectKeyIdentifier, false,
            extUtils.createSubjectKeyIdentifier(keyPair.public))
        builder.addExtension(Extension.authorityKeyIdentifier, false,
            extUtils.createAuthorityKeyIdentifier(keyPair.public))
        builder.addExtension(Extension.basicConstraints, true,
            BasicConstraints(true))
        builder.addExtension(Extension.keyUsage, true,
            KeyUsage(KeyUsage.digitalSignature or KeyUsage.keyCertSign or KeyUsage.cRLSign))

        val signer = JcaContentSignerBuilder("SHA256WithRSA")
            .setProvider(bcProvider)
            .build(keyPair.private)

        val certHolder: X509CertificateHolder = builder.build(signer)
        val cert: X509Certificate = JcaX509CertificateConverter()
            .setProvider(bcProvider)
            .getCertificate(certHolder)

        saveCertificate(cert, caCertFile(context))
        savePrivateKey(keyPair.private, caKeyFile(context))
        saveToKeystore(context, cert, keyPair.private)

        return Pair(cert, keyPair.private)
    }

    fun generateHostCertificate(
        context: Context,
        hostname: String
    ): Pair<X509Certificate, PrivateKey> {
        val (caCert, caKey) = ensureCaCertificate(context)

        val keyPairGenerator = KeyPairGenerator.getInstance("RSA", bcProvider)
        keyPairGenerator.initialize(2048)
        val keyPair = keyPairGenerator.generateKeyPair()

        val issuer = caCert.subjectX500Principal
        val subject = X500Principal("CN=$hostname, O=maittx, C=CN")

        val now = Date()
        val notBefore = Date(now.time - 86400000L)
        val notAfter = Date(now.time + 365L * 24 * 3600 * 1000)

        val builder: X509v3CertificateBuilder = JcaX509v3CertificateBuilder(
            issuer,
            BigInteger.valueOf(System.currentTimeMillis()),
            notBefore,
            notAfter,
            subject,
            keyPair.public
        )

        val extUtils = JcaX509ExtensionUtils()
        builder.addExtension(Extension.subjectKeyIdentifier, false,
            extUtils.createSubjectKeyIdentifier(keyPair.public))
        builder.addExtension(Extension.authorityKeyIdentifier, false,
            extUtils.createAuthorityKeyIdentifier(caCert.publicKey))
        builder.addExtension(Extension.basicConstraints, true,
            BasicConstraints(false))
        builder.addExtension(Extension.keyUsage, true,
            KeyUsage(KeyUsage.digitalSignature or KeyUsage.keyEncipherment))

        val signer = JcaContentSignerBuilder("SHA256WithRSA")
            .setProvider(bcProvider)
            .build(caKey)

        val certHolder: X509CertificateHolder = builder.build(signer)
        val cert: X509Certificate = JcaX509CertificateConverter()
            .setProvider(bcProvider)
            .getCertificate(certHolder)

        return Pair(cert, keyPair.private)
    }

    fun getCaCertificatePem(context: Context): ByteArray {
        val (cert, _) = ensureCaCertificate(context)
        return cert.encoded
    }

    fun getCaCertificate(context: Context): X509Certificate {
        val (cert, _) = ensureCaCertificate(context)
        return cert
    }

    /**
     * 检查 CA 证书是否已安装到系统信任存储
     */
    fun isCaInstalled(context: Context): Boolean {
        return try {
            val caCert = getCaCertificate(context)
            val ks = java.security.KeyStore.getInstance("AndroidCAStore")
            ks.load(null, null)
            val alias = ks.getCertificateAlias(caCert)
            alias != null
        } catch (e: Exception) {
            Log.w("CertManager", "CA install check failed: ${e.message}")
            false
        }
    }

    /**
     * 生成 CA 证书的 PEM 文本字节。
     */
    fun buildCaCertificatePem(context: Context): ByteArray {
        return certificateToPem(getCaCertificate(context))
    }

    /**
     * 将 CA 证书保存到公共 Downloads 文件夹，供用户手动安装。
     *
     * Android 10（API 29）起启用分区存储（Scoped Storage），应用无法再直接通过
     * java.io.File 写入公共 Downloads 目录；READ_MEDIA_IMAGES / READ_MEDIA_VIDEO
     * 只授予读取媒体的权限，与此无关。因此 API 29+ 统一走 MediaStore.Downloads
     * （写入自己贡献的文件无需任何存储权限），低版本仍使用传统文件写入。
     *
     * 返回保存后的可读路径，失败返回 null。
     */
    fun saveCaCertToDownloads(context: Context): String? {
        return try {
            val pem = buildCaCertificatePem(context)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val saved = saveViaMediaStore(context, pem)
                if (saved != null) {
                    Log.i("CertManager", "CA cert saved via MediaStore: $saved")
                    return saved
                }
                Log.w("CertManager", "MediaStore save failed, fall back to direct file write")
            }

            saveViaPublicFile(context, pem)
        } catch (e: Exception) {
            Log.e("CertManager", "Failed to save CA cert: ${e.message}", e)
            null
        }
    }

    private fun certificateToPem(cert: X509Certificate): ByteArray {
        val pemBuilder = StringBuilder()
        pemBuilder.append("-----BEGIN CERTIFICATE-----\n")
        pemBuilder.append(
            java.util.Base64.getMimeEncoder(64, "\n".toByteArray())
                .encodeToString(cert.encoded)
        )
        pemBuilder.append("\n-----END CERTIFICATE-----\n")
        return pemBuilder.toString().toByteArray(Charsets.UTF_8)
    }

    /**
     * Android 10+ 通过 MediaStore.Downloads 写入公共 Downloads 目录。
     */
    private fun saveViaMediaStore(context: Context, pem: ByteArray): String? {
        val resolver = context.contentResolver
        // 清掉旧的导出文件，避免 MediaStore 自动生成 "maittx_ca_cert (1).pem"
        deleteExistingMediaDownloads(context)

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, CA_EXPORT_FILE_NAME)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/x-x509-ca-cert")
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: return null
        return try {
            resolver.openOutputStream(uri, "w").use { os ->
                if (os == null) {
                    resolver.delete(uri, null, null)
                    return null
                }
                os.write(pem)
                os.flush()
            }
            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
            "${Environment.DIRECTORY_DOWNLOADS}/$CA_EXPORT_FILE_NAME"
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    private fun deleteExistingMediaDownloads(context: Context) {
        try {
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME}=?"
            context.contentResolver.delete(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                selection,
                arrayOf(CA_EXPORT_FILE_NAME)
            )
        } catch (e: Exception) {
            Log.w("CertManager", "Failed to remove old cert entry: ${e.message}")
        }
    }

    /**
     * 兼容 Android 9 及以下：直接写公共 Downloads 目录。
     */
    private fun saveViaPublicFile(context: Context, pem: ByteArray): String? {
        val downloadsDir = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS
        )
        if (!downloadsDir.exists()) downloadsDir.mkdirs()
        val certFile = File(downloadsDir, CA_EXPORT_FILE_NAME)
        certFile.writeBytes(pem)

        // 通知媒体扫描器
        MediaScannerConnection.scanFile(
            context,
            arrayOf(certFile.absolutePath),
            null,
            null
        )

        Log.i("CertManager", "CA cert saved to: ${certFile.absolutePath}")
        return certFile.absolutePath
    }

    private fun saveCertificate(cert: X509Certificate, file: File) {
        file.writeBytes(cert.encoded)
    }

    private fun loadCertificate(file: File): X509Certificate? {
        return try {
            val cf = CertificateFactory.getInstance("X.509")
            cf.generateCertificate(ByteArrayInputStream(file.readBytes())) as X509Certificate
        } catch (e: Exception) {
            null
        }
    }

    private fun savePrivateKey(key: PrivateKey, file: File) {
        file.writeBytes(key.encoded)
    }

    private fun loadPrivateKey(file: File): PrivateKey? {
        return try {
            val keyFactory = java.security.KeyFactory.getInstance("RSA")
            val spec = java.security.spec.PKCS8EncodedKeySpec(file.readBytes())
            keyFactory.generatePrivate(spec)
        } catch (e: Exception) {
            null
        }
    }

    private fun saveToKeystore(context: Context, cert: X509Certificate, key: PrivateKey) {
        val ks = KeyStore.getInstance("JKS")
        ks.load(null, CA_KEYSTORE_PASSWORD.toCharArray())
        ks.setKeyEntry(CA_ALIAS, key, CA_KEYSTORE_PASSWORD.toCharArray(), arrayOf<Certificate>(cert))
        caKeystoreFile(context).outputStream().use { fos ->
            ks.store(fos, CA_KEYSTORE_PASSWORD.toCharArray())
        }
    }

    fun getKeystoreForHost(context: Context, hostname: String): KeyStore {
        val (hostCert, hostKey) = generateHostCertificate(context, hostname)
        val (caCert, _) = ensureCaCertificate(context)

        val ks = KeyStore.getInstance("JKS")
        ks.load(null, "password".toCharArray())
        ks.setKeyEntry("host", hostKey, "password".toCharArray(), arrayOf<Certificate>(hostCert, caCert))
        return ks
    }
}

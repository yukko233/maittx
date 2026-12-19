# ============================================================
# R8 混淆加固规则
#
# 目标：防止应用核心业务（本地 MITM 代理服务器 LocalProxyServer /
# ProxyPlugin / MaittxVpnService / CertificateManager 等平台层代码）
# 被 jadx / JEB 等工具直接反编译还原。
#
# 说明：R8 默认就会对 release 构建做 混淆 + 压缩 + 优化，
# 本文件只保留“必须保留”的例外项，不要再整体 keep 应用包。
# ============================================================

# 激进重打包：把混淆后的所有类移入同一个扁平包（形如 a.a.A1），
# 反编译产物将无法按包名/类名定位业务逻辑。
-repackageclasses

# 允许修改类与成员的访问修饰符，提升混淆与内联效果。
-allowaccessmodification

# ---- BouncyCastle ----
# CertificateManager 将其注册为 JCE Provider（Security.addProvider），
# KeyPairGenerator / KeyStore 等通过 provider 服务表中的“类名字符串”
# 反射实例化实现类，R8 无法静态感知这些引用，必须整体保留。
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**

# ---- Kotlin 协程（既有规则） ----
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}

# ---- TensorFlow Lite & ML Kit OCR（拍照搜歌） ----
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-keep class com.google.android.gms.internal.mlkit_** { *; }
-dontwarn com.google.android.gms.internal.mlkit_**

# ============================================================
# 注意事项：
#
# 1. AndroidManifest.xml 中声明的组件（MainActivity、MaittxVpnService）
#    由 AGP 自动生成 keep 规则，无需手动保留。
#
# 2. 旧规则中的 `-keep class yunanexus.maittx.** { *; }` 已移除：
#    它会把全部平台层业务代码（含本地代理服务器与证书伪造逻辑）
#    原样保留在 dex 中，可被完整反编译，是本次加固要解决的核心问题。
#
# 3. 旧规则中对 javax.net.ssl.** / java.security.** 的 keep 已移除：
#    它们是平台（android.jar）类、不会被打进 APK，keep 规则本就是空操作。
#
# 4. R8 的 mapping / usage / resources 报告输出在
#    build/app/outputs/mapping/release/，可用于崩溃堆栈还原与混淆审计。
#
# 5. 混淆只重命名标识符，不会加密字符串常量（URL、协议头等仍以明文
#    存在于 dex / libapp.so 中）；Dart 侧的符号保护见
#    tool/build_release.ps1（--obfuscate --split-debug-info）。
# ============================================================

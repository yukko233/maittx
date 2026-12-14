# ============================================================
# MaiTTx 加固发布构建脚本
#
# 用途：构建经过混淆加固的 release APK。
#   1. Dart 代码混淆（--obfuscate）：libapp.so 中的类名/函数名全部
#      改写为短名，防止 blutter 等工具还原核心业务逻辑；
#   2. 符号表输出到 symbols/（崩溃堆栈还原时需要，注意保存）；
#   3. Kotlin 平台层由 R8 混淆压缩（见 android/app/proguard-rules.pro）；
#   4. 按 ABI 拆分 APK，并将 arm64 版本复制为 maittx.apk（沿用既有命名）。
#
# 用法：
#   powershell -File tool/build_release.ps1            # 完整加固构建
#   powershell -File tool/build_release.ps1 -Fast      # 仅构建 arm64（更快）
#
# 注意：直接 `flutter build apk --release` 不带 --obfuscate 时，构建结束
# 会有醒目警告提示（见 build.gradle.kts 中的 warnDartNotObfuscated）。
# ============================================================

param(
    # -Fast：只构建 arm64 单架构 APK（大多数现代设备）
    [switch]$Fast
)

$ErrorActionPreference = 'Stop'

# 定位 Flutter SDK（沿用 android/local.properties 中的配置）
$repoRoot = Split-Path -Parent $PSScriptRoot
$localProps = Join-Path $repoRoot 'android\local.properties'
$flutterBat = $null
if (Test-Path $localProps) {
    $m = Select-String -Path $localProps -Pattern '^flutter\.sdk=(.+)$' | Select-Object -First 1
    if ($m) {
        $flutterBat = Join-Path ($m.Matches[0].Groups[1].Value.Trim()) 'bin\flutter.bat'
    }
}
if (-not $flutterBat -or -not (Test-Path $flutterBat)) {
    $flutterBat = 'flutter.bat'  # 退回 PATH
}

Write-Host '==> 开始加固 release 构建（Dart 混淆 + R8 混淆）' -ForegroundColor Cyan

# 清理输出目录中上一轮构建的旧 APK，避免：
# 1. 旧的未混淆 APK 残留导致构建结束的混淆检查误报警；
# 2. 误把旧产物当作本次构建结果分发。
$outDir = Join-Path $repoRoot 'build\app\outputs\flutter-apk'
if (Test-Path $outDir) {
    Get-ChildItem $outDir -Filter '*.apk' -ErrorAction SilentlyContinue |
        Remove-Item -Force
}

$arguments = @(
    'build', 'apk', '--release',
    '--obfuscate',
    '--split-debug-info=symbols'
)
if ($Fast) {
    $arguments += @('--target-platform', 'android-arm64')
} else {
    $arguments += '--split-per-abi'
}

& $flutterBat @arguments
if ($LASTEXITCODE -ne 0) {
    throw "flutter build 失败（退出码 $LASTEXITCODE）"
}

# 输出目录与产物
$outDir = Join-Path $repoRoot 'build\app\outputs\flutter-apk'
$arm64Apk = if ($Fast) {
    Join-Path $outDir 'app-release.apk'
} else {
    Join-Path $outDir 'app-arm64-v8a-release.apk'
}
$finalApk = Join-Path $outDir 'maittx.apk'

if (-not (Test-Path $arm64Apk)) {
    throw "未找到预期的构建产物：$arm64Apk"
}
Copy-Item $arm64Apk $finalApk -Force

# ---- 构建后校验：确认 libapp.so 中不再包含明文 Dart 标识符 ----
Add-Type -AssemblyName System.IO.Compression.FileSystem
$sentinels = @('MusicPlaybackController', 'SongParserService')
$zip = [System.IO.Compression.ZipFile]::OpenRead($finalApk)
try {
    $entry = $zip.Entries | Where-Object { $_.FullName -like 'lib/*/libapp.so' } | Select-Object -First 1
    if ($null -eq $entry) {
        Write-Warning '未在 APK 中找到 libapp.so，跳过混淆校验'
    } else {
        $stream = $entry.Open()
        $ms = New-Object System.IO.MemoryStream
        $stream.CopyTo($ms)
        $stream.Close()
        $bytes = $ms.ToArray()
        $text = [System.Text.Encoding]::ASCII.GetString($bytes)
        $found = @($sentinels | Where-Object { $text.Contains($_) })
        if ($found.Count -gt 0) {
            throw "混淆校验失败：libapp.so 中仍包含明文标识符 [$($found -join ', ')]"
        }
        Write-Host '==> 混淆校验通过：libapp.so 未检出明文 Dart 标识符' -ForegroundColor Green
    }
} finally {
    $zip.Dispose()
}

Write-Host ''
Write-Host '==> 加固构建完成：' -ForegroundColor Cyan
Write-Host "    $finalApk" -ForegroundColor Yellow
if (-not $Fast) {
    Write-Host "    （同目录另有 armeabi-v7a / x86_64 拆分包）"
}
Write-Host '    符号表已写入 symbols/，请妥善保存（还原线上崩溃堆栈需要）' -ForegroundColor Cyan

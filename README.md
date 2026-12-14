# MaiTTx

基于 Flutter 开发的 **maimai DX（舞萌 DX）** 跨平台查歌、查分、谱面预览与听歌助手。

## ✨ 主要功能

- **曲库与多源别名检索**：支持按歌名、曲师、ID、多社区别名（柚子茶 / 落雪 / DXRating）与自定义别名/谱师别名搜索，支持版本、分类、定数、BPM 等多维筛选。
- **成绩查询与进度统计**：
  - 支持接入 **水鱼查分器（Diving-Fish）** 与 **落雪查分器（LXNS）**。
  - 内置 B50 / AP50 成绩视图、牌子进度与旧框进度追踪。
  - 支持通过本地 VPN + 本地代理抓取微信公众号成绩页并上传至水鱼/落雪查分器。
- **谱面预览**：内置 Simai 谱面解析器、舞萌风格渲染、正解音与音乐同步播放、倍速控制及截图/GIF 导出。
- **沉浸式听歌页**：支持歌单筛选、收藏、队列管理、随机/循环播放、倍速与睡眠定时，并支持网易云完整版 / Game Ver 偏好匹配与同源同步双语歌词（用户自登录网易云账号仅保存于本机）。
- **多端响应式布局**：同时适配手机竖屏与平板/桌面宽屏布局。

## 🚀 本地构建

### 环境要求
- Flutter SDK（Dart `^3.8.1`）
- Android 构建需配置 JDK 17+ 与 Android SDK；Release 签名请在 `android/key.properties` 中配置你自己的签名信息（该文件已被 `.gitignore` 忽略）。

### 常用命令

```bash
# 拉取依赖
flutter pub get

# 本地调试运行
flutter run

# 运行单元测试
flutter test
```

### Android Release 构建

推荐使用仓库内置构建脚本（自动启用 Dart 混淆、符号表分离与 R8 压缩）：

```powershell
# 完整构建（按 ABI 拆分，arm64 产物同时输出为 maittx.apk）
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1

# 仅构建 arm64 单架构（更快）
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1 -Fast
```

或直接使用 Flutter 命令：

```bash
flutter build apk --release --obfuscate --split-debug-info=symbols --split-per-abi
```

## 🔊 谱面预览音效与第三方素材说明

- 开源版谱面预览内置并固定使用源自开源项目 [TeamMajdata/MajdataPlay](https://github.com/TeamMajdata/MajdataPlay)（[GPL-3.0](https://github.com/TeamMajdata/MajdataPlay/blob/main/LICENSE)）的 6 个基础判定音效（`assets/chart/answer/` 下的 `answer.wav`、`tap01.wav`、`break/break_000001.wav`、`ex/extap_000001.wav`、`slide/slide_000001.wav`、`breakslide.wav`）。

## 📌 免责声明

- 本项目仅供学习、交流与个人日常查歌/查分/听歌使用，与 SEGA、华立科技、水鱼查分器、落雪查分器及网易云音乐均无任何官方关联。
- 第三方接口（水鱼、落雪、网易云音乐等）均由用户自行登录或配置个人凭证并仅保存在用户本地设备中，请遵守各平台服务条款。

## 📄 开源协议

- 本项目**源代码**采用 [GNU Affero General Public License v3.0 (AGPL-3.0)](LICENSE) 开源协议。
- 内置谱面判定音效源自 [TeamMajdata/MajdataPlay](https://github.com/TeamMajdata/MajdataPlay)，遵循其原项目 **GPL-3.0** 协议。
- 仓库内涉及的 maimai DX 相关图片与图标素材版权归 SEGA Corporation 及对应原权利方所有，不包含在上述开源协议授权范围内。

## 👥 开发团队

- **yukko233**
- **Nanoic39**

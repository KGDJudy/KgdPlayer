<div align="center">

<img src="docs/assets/icon.png" width="112" alt="KgdPlayer 应用图标">

# KgdPlayer

**面向 KaihongOS 桌面版（x86_64 / 2in1）的深色沉浸式多源影音播放器**

统一接入 Emby、Jellyfin、Plex、飞牛影视、Navidrome 与本地影音，影视音乐一站畅播

`KaihongOS 6.0+ (x86_64)` · `OpenHarmony Stage` · `ArkTS / ArkUI` · `FFmpeg 9.0.3` · `v1.1 (1001000)` · `com.kgd.kgdplayer`

[简体中文](README.md) | [English](README.en.md) · [项目主页](https://kgdjudy.github.io/KgdPlayer/) · [MIT License](LICENSE)

</div>

> KgdPlayer is a dark, immersive media player for the KaihongOS desktop (OpenHarmony, x86_64). One app aggregates Emby, Jellyfin, Plex, fnOS (飞牛影视), Navidrome and local media, with built-in FFmpeg 9.0.3 software decoding, a desktop floating mini player and system-level desktop lyrics.

## 界面预览

以下均为 **KaihongOS 真机实拍**（窗口约 1278×1040，界面为 v1.0.x–v1.1 期间；更早的 1.0.x 截图里个别入口如「转码播放」已在 v2.8 移除）：

| 首页 · 多源聚合推荐 | 影视库 |
| --- | --- |
| ![首页](docs/screenshots/home.jpg) | ![影视库](docs/screenshots/library.jpg) |
| **视频播放 · 解码信息面板** | **音乐播放 · 逐行歌词** |
| ![视频播放](docs/screenshots/video-player.jpg) | ![音乐播放](docs/screenshots/now-playing.jpg) |
| **音乐库 · Navidrome / Emby 聚合** | **系统级桌面歌词 + 悬浮小条** |
| ![音乐库](docs/screenshots/music.jpg) | ![桌面歌词与悬浮小条](docs/screenshots/desktop-lyrics.jpg) |
| **媒体源管理** | **添加媒体源** |
| ![媒体源](docs/screenshots/sources.jpg) | ![添加媒体源](docs/screenshots/add-source.jpg) |
| **设置 · 5 段均衡器 / 自定义封面与歌词 API / 日志导出** | |
| ![设置](docs/screenshots/settings-eq.jpg) | |

## 功能特性

- **多源同时连接**：每个媒体源拥有独立的会话与连接状态，启动时同时连接；单个源失败只在该源卡片显示错误，不影响其他源；支持单独重连、编辑、删除或「全部重连」。
- **跨源聚合首页**：随机背景墙（30 分钟轮换）＋「为你推荐」Hero 轮播＋「继续观看」进度卡片＋「我的媒体」库网格＋「最近更新」海报行＋各影视库推荐栏＋音乐最近添加，条目与媒体库均标注来源。
- **影视**：Emby / Jellyfin 自 v2.8 起改为**原画直连**（HTTP 直连 + 磁盘流缓存，起播与拖动更快），飞牛影视按 Web 端同款 `/v/api` 协议直连；多集连播、上一集 / 下一集、续播进度、最近播放与播放进度上报。
- **音乐**：跨源「全部歌曲 / 全部艺人」分页浏览（Emby 兼容源与 Navidrome 单源上限 5000 首）、队列跨源播放、顺序 / 全部循环 / 单曲循环 / 随机四种模式、逐行滚动歌词（LRC / OpenSubsonic 结构化歌词 / 自定义歌词 API）、专辑封面、±10 秒与倍速。
- **应用内解码**：内置 **FFmpeg 9.0.3**（静态链接，含 dav1d 1.6.0 AV1 软解）原生库 `libkgdplayer_native.so`；解码顺序为 NVDEC（NVIDIA CUDA，dlopen `libcuda` / `libnvcuvid`）→ 系统 `OH_VideoDecoder` HARDWARE → FFmpeg 软件解码，任一级失败自动回退并从当前进度续播。
- **流畅度优化（v2.9）**：软件解码与画面缩放 / 上屏拆分为**双线程渲染管线**（独立渲染线程 + 帧世代号，拖动 / 切集时自动作废过期帧）；4K 重片源持续丢帧时自动从双线性切到点采样极速缩放；每 10 秒输出「播放统计」日志（渲染 / 丢帧、平均解码与渲染耗时、队列、缩放模式、缓存块数）。
- **画面与声音**：画面比例（原始等比例 / 铺满 / 平铺 / 拉伸）、外挂与内嵌文本字幕、音轨切换、5 段均衡器（内置 8 组预设 + 自定义，作用于应用内软解输出的音乐与视频声音）、播放倍速 0.5×–2×。
- **桌面级体验**：全屏播放（退出时恢复全屏前的窗口尺寸与位置）、**桌面级视频小窗**（`TYPE_FLOAT` 系统悬浮窗，可拖动 / 缩放 / 置顶 / 上一集 / 下一集 / ±10 秒，v2.3 起支持）、**系统级桌面歌词**与**悬浮小条**（拖动、锁定、展开、关闭，透明度可调；无悬浮窗权限时自动降级为应用内浮层）。
- **本地与缓存**：本地视频 / 音乐（系统文件选择器 + 元数据提取）；视频与音乐本地缓存，大小可调（512 MB–2048 MB，默认 1024 MB），设置中提供「清空视频缓存」（v2.3 加入视频磁盘缓存时提供）。
- **实用工具**：视频 DLNA 投放（SSDP 发现局域网播放设备并经 AVTransport 投送）、自定义封面与歌词 API 模板（`{title}` / `{artist}` / `{album}` / `{id}`，可带自定义请求头）、脱敏日志导出（API Key、Token、密码、服务器地址等自动替换为 `***`）。

## 媒体源支持

| 入口 | 协议 | 认证 | 影视 | 音乐 | 备注 |
| --- | --- | --- | --- | --- | --- |
| Emby | Emby REST API | 用户名+密码 或 API Key | ✅ 原画直连 | ✅ | 主适配器，Version `1.1` |
| Jellyfin | Emby 兼容 API | 同上 | ✅ 原画直连 | ✅ | 复用 Emby 适配器 |
| Plex | Plex Media Server API | `X-Plex-Token` | ✅ | ✅ | 不支持 plex.tv OAuth / PIN 登录 |
| Navidrome | Subsonic API 1.16.1 | 用户名+密码（salted MD5 Token） | — | ✅ | 支持 OpenSubsonic 结构化歌词 |
| 飞牛影视 | 飞牛自有 `/v/api`（5666 / 8005） | Token + `Authx` 签名 | ✅ 原画直连 | — | 地址与图片经同套鉴权 |
| 极空间影视 / KinoFlow / 绿联云影视 | Emby 兼容地址 | 同 Emby | ✅ | ✅ | 绿联不直连私有 9443 协议 |
| 本地媒体 | 系统文件选择器 | — | ✅ | ✅ | 本地文件播放与元数据提取 |

> 另支持自定义封面 / 歌词 API；Navidrome 的「最近播放 / 最常播放」只做展示，不上报进度。

## 解码与格式支持

- **封装**：MP4 / MOV / M4V / 3GP、MKV / WebM、AVI、TS / M2TS、FLV / F4V、ASF（WMV / WMA）、MP3 / WAV / AAC / FLAC / AC-3 / E-AC-3、OGG、AMR、HLS、KUX。
- **v1.1 重编 FFmpeg 9.0.3 补全**：新增 **RealMedia（`.rm` / `.rmvb`：RV10 / RV20 / RV30 / RV40 + RealAudio 1.0/2.0、Cook、SIPR）**、**MPEG-PS（`.mpg` / `.mpeg` / `.vob` / `.dat`，解复用器 `mpegps`）** 与 `mpegvideo`、`vobsub`，以及 `.ape / .wv / .tta / .aiff / .dsf / .mpc` 音乐封装；新增 SVQ1 / SVQ3、DV、H.261、MS Video1、Cinepak、Indeo 2–5、RPZA、QuickTime RLE、GSM、Nellymoser、WMA Lossless / Voice、DSD、MPC 等 30 余个解码器。
- **常见编码**：H.264、HEVC（8/10-bit）、VP8 / VP9、AV1（dav1d）、MPEG-1/2/4、VC-1 / WMV3 均在软解范围内；H.264 / HEVC 等可走 NVDEC 或系统硬解。
- **边界**：因静态库以 `--disable-zlib` 编译，`tscc / flashsv / flashsv2 / zmbv` 解码器未编入；PGS（`hdmv_pgs_subtitle`）等图形字幕不支持解码（会被跳过，不影响正片）；NVDEC 需本机存在 `libcuda` / `libnvcuvid`，系统硬解取决于设备固件，实际环境不满足时自动回退软解。

## 下载与版本

当前版本 **1.1**（versionCode `1001000`，包名 `com.kgd.kgdplayer`），对应源码即本仓库 `main` 分支。

| 产物 | 大小 | SHA-256 | 说明 |
| --- | --- | --- | --- |
| `KgdPlayer-1.1-kaihong-x64.hap` | 15,597,604 字节 | `1c98411e9dc52575f7697c25dc1a897259265a5d9a9191289a53510fa518d3ad` | 本地签名包（`localSign`，含 `SYSTEM_FLOAT_WINDOW` / `WINDOW_TOPMOST` ACL），见 [Releases](../../releases/latest) |
| `KgdPlayer-1.1-unsigned.hap` | 15,433,625 字节 | `ebaff9d8f8bd447d9694a31598fe298a73a86d6ed902be944f565fb44414e704` | 未签名包，用于平台正式证书重新签名；见 [Releases](../../releases/latest) |

- 设备要求：KaihongOS 6.0 及以上 **x86_64 / 2in1** 桌面设备；`module.json5` 声明 `INTERNET`、`GET_NETWORK_INFO`、`SYSTEM_FLOAT_WINDOW`、`WINDOW_TOPMOST`、`KEEP_BACKGROUND_RUNNING` 权限。
- 本地签名脚本 `tools/sign_kgdplayer.sh` 从仓库外的 `~/kgd-deps/ohos-signing/sign.env` 读取口令（`KGD_STORE_PWD` / `KGD_KEY_PWD` / `KGD_ROOT_PWD`），仓库内不含任何签名密钥或口令。
- 安装：`hdc install KgdPlayer-1.1-kaihong-x64.hap`（设备需开启开发者模式并信任对应证书）。
- 2.2 之后的各版本演进（含 v2.3 桌面视频小窗、v2.4 海报比例与继续观看配图、v2.8 全屏尺寸还原 / Emby 直连、v2.9 双线程渲染、v1.1 重编 FFmpeg 等）详见 [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md)。

## 从源码构建

环境：DevEco Studio（含 OpenHarmony SDK 26.0.0 / API 23、`hvigorw`、JDK 21、Node）；原生库交叉编译使用 SDK 内 `llvm` 工具链。`local.properties`（不纳入版本管理）需指向本机 SDK。

```bash
# 1. 原生解码库（FFmpeg 9.0.3 + dav1d 静态链接；只有改 C++ 或第三方库时才需要）
bash tools/build_native_player.sh
# → entry/libs/x86_64/libkgdplayer_native.so

# 2. 打包 HAP（工程路径不要含中文或空格，可在 ASCII 路径的副本中构建）
export JAVA_HOME=$(/usr/libexec/java_home -v 21)
hvigorw assembleHap --no-daemon -p product=default -p buildMode=release
# → entry/build/default/outputs/default/entry-default-unsigned.hap

# 3. 本地签名（需自备协议与证书材料）
bash tools/sign_kgdplayer.sh entry/build/default/outputs/default/entry-default-unsigned.hap \
     KgdPlayer-1.1-kaihong-x64.hap
```

- 主界面 `entry/src/main/ets/pages/Index.ets` 是单文件（约 2 万行），由 `tools/ui_parts/p1.txt` … `p8.txt` 按顺序拼接；修改界面请编辑分片后重新拼接（`tests/spec/release.test.js` 会校验两者完全一致）：

```bash
cat tools/ui_parts/p1.txt tools/ui_parts/p2.txt tools/ui_parts/p3.txt tools/ui_parts/p4.txt \
    tools/ui_parts/p5.txt tools/ui_parts/p6.txt tools/ui_parts/p7.txt tools/ui_parts/p8.txt \
    > entry/src/main/ets/pages/Index.ets
```

- `entry/libs/x86_64/libkgdplayer_native.so` 与 `entry/src/main/cpp/third_party/ffmpeg/lib/*.a`、`third_party/dav1d/lib/*.a` 已随仓库提供，克隆后无需重编原生库即可打包 HAP。

## 自动化测试

```bash
bash tests/run_tests.sh
# tests 178 / pass 178 / fail 0
```

纯逻辑模块（`Types`、`ReleaseNotes`、`TextCodec`、`Lrc`、`ApiParsing`、`Log`、`PlaybackQuality`、`FloatingProtocol`、`FallbackPolicy`、`PlaybackAttempts`、`HlsPlaylist`、`VideoCache`、`DecodeMode`、`MusicCache`、`HomeModel`、`LanCast` 等）用 SDK 的 `tsc` 编译后在 Node 中运行，另含对原生源码 / FFmpeg 静态库 / `.so` 的静态断言，共 **178 项**。各测试文件覆盖范围、版本契约与历史构建校验见 [`docs/TESTING.md`](docs/TESTING.md)。

## 目录结构

```
KgdPlayer/
├── AppScope/                        # 应用级配置（app.json5：1.1 / 1001000）与图标
├── entry/
│   ├── src/main/ets/
│   │   ├── model/                   # Types / ReleaseNotes
│   │   ├── core/                    # HomeModel、ApiParsing、Emby/Plex/Fnos/Navidrome 客户端、Store、Log…
│   │   ├── floating/                # FloatingHost（TYPE_FLOAT 悬浮窗）、协议与快照
│   │   ├── playback/                # PlayerEngine、PlaybackAttempts、FallbackPolicy、视频缓存…
│   │   ├── components/              # RemoteImage、媒体卡片、海报卡片
│   │   └── pages/                   # Index、FloatBar、DesktopLyrics、VideoMini
│   ├── src/main/cpp/                # kgd_player_native.cpp（FFmpeg 软解 / NVDEC / 硬解 / 渲染管线）
│   ├── src/main/cpp/third_party/    # ffmpeg 9.0.3 与 dav1d 1.6.0 头文件与静态库
│   └── libs/x86_64/libkgdplayer_native.so
├── tools/
│   ├── build_native_player.sh       # 原生库构建脚本
│   ├── sign_kgdplayer.sh            # 本地签名脚本（口令读自仓库外 env）
│   └── ui_parts/p1..p8.txt          # Index.ets 分片源
├── tests/
│   ├── run_tests.sh                 # .ets → .ts → tsc → node --test
│   └── spec/*.test.js               # 178 项测试
├── docs/
│   ├── DEVELOPMENT.md               # 逐轮开发记录、根因分析与实现细节（原 README）
│   ├── TESTING.md                   # 测试说明、逐轮构建与校验记录
│   ├── THIRD_PARTY_NOTICES.md       # 第三方组件许可（FFmpeg LGPL v2.1、dav1d BSD-2-Clause）
│   ├── index.html                   # GitHub Pages 项目主页源文件
│   ├── screenshots/                 # 真机界面截图（README 与主页使用）
│   └── assets/icon.png              # 应用图标
├── LICENSE                          # MIT 开源许可
├── README.md                        # 中文说明（本文件）
└── README.en.md                     # 英文说明
```

## 已知限制与说明

- **未在真机验证（重要）**：本仓库的构建、签名与 178 项测试均在开发机完成，开发机没有 KaihongOS 真机或模拟器。以下内容仅通过编译、签名与静态断言验证：双线程渲染管线的实际帧率与音画同步、自适应缩放触发后的观感、全屏 / 小窗 / 悬浮窗在桌面上的实际行为、`SYSTEM_FLOAT_WINDOW` ACL 是否被设备授予、各媒体源与真实服务器的联调等。完整清单见 [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md)「已知限制与未验证项」。
- **签名**：仓库内 `KgdPlayer-1.1-kaihong-x64.hap` 为**本地签名**（`localSign` + 自签 profile），设备未信任该证书时会被拒绝安装；正式分发请使用 `KgdPlayer-1.1-unsigned.hap` 与平台证书重新签名。仓库不包含任何签名私钥、证书或口令。
- **格式边界**：见上文「解码与格式支持」；PGS 图形字幕、`tscc / flashsv / zmbv` 等依赖 zlib 的解码器不在内置库中。
- **媒体源**：飞牛影视原生 API 按社区逆向的协议实现，系统升级后可能失效；绿联云影视不提供 9443 私有协议直连；Plex 仅支持 `X-Plex-Token`。
- **版本号规则**：从 `1.0` 起步，每修改一版递增次版本号（`1.0 → 1.1 → 1.2 → … → 1.9 → 2.0 …`），`versionCode = 主版本 × 1000000 + 次版本 × 1000`（1.1 → `1001000`）。1.0 曾作为应用市场上架版单独重打包，之后继续按 1.1、1.2 递增。

## 致谢与许可

- 内置 [FFmpeg](https://ffmpeg.org/) 9.0.3（LGPL v2.1）与 [dav1d](https://code.videolan.org/videolan/dav1d) 1.6.0（BSD-2-Clause）静态库。
- KgdPlayer 自有源码（ArkTS / ArkUI 界面、C++ 原生播放器、构建与测试脚本、文档、图标与截图）以 [MIT License](LICENSE) 开源，可自由使用、修改与分发（保留版权与许可声明即可）。
- 第三方组件（FFmpeg、dav1d、nv-codec-headers）遵循各自许可，详见 [`docs/THIRD_PARTY_NOTICES.md`](docs/THIRD_PARTY_NOTICES.md)；静态链接 FFmpeg 的二进制再分发请自行确认 LGPL v2.1 合规（仓库已提供重链所需的静态库与构建脚本）。
- 项目主页（GitHub Pages）：<https://kgdjudy.github.io/KgdPlayer/>；英文说明见 [`README.en.md`](README.en.md)。

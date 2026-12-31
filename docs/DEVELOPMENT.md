# KgdPlayer

面向 **KaihongOS 桌面版（x86_64 / 2in1）** 的深色沉浸式影音播放器，基于 OpenHarmony Stage 模型与 ArkTS / ArkUI 开发。
统一接入 **Emby、Jellyfin、Plex、飞牛影视（/v/api 原生接口）、Navidrome**，并通过 Emby 兼容入口覆盖 **KinoFlow、极空间影视、绿联云影视（仅兼容地址）**；同时支持本地视频/音乐、自定义封面与歌词 API。

**版本号规则（自 v1.1 起）**：版本号从 `1.0` 起步，**每修改一版自动递增次版本号**——`1.0 → 1.1 → 1.2 → … → 1.9 → 2.0 → 2.1 → 2.2 → 2.3 → 2.4 → 2.5 → 2.6 → 2.7 → 2.8 → 2.9 …`；`versionCode = 主版本 × 1000000 + 次版本 × 1000`（`1.1` → `1001000`，`2.0` → `2000000`）。历史 `1.0.x` 记录保留不变。

**应用市场上架版（2026-12-30 重打包）**：功能与第三十二轮（代码基线 v2.9）完全一致，版本号按上架要求重置为 `1.0`（versionCode `1000000`，包名 `com.kgd.kgdplayer`）；`AppScope/app.json5`、`entry/oh-package.json5`（`1.0.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 1.0 一条）、Emby `Version="1.0"`、Plex `X-Plex-Version: 1.0` 与测试断言同步。产物为 `dist/KgdPlayer-1.1-unsigned.hap` 与 `dist/KgdPlayer-1.1-kaihong-x64.hap`。后续若继续修改，仍按「1.0 → 1.1 → 1.2 …」规则递增次版本号。

**第三十三轮迭代（v1.1，2026-12-31）：修复部分视频无法播放（重编 FFmpeg 9.0.3）**：根据日志现象与静态核对，此前精简编译的 FFmpeg 9.0.3 静态库缺少 RealMedia（`.rm / .rmvb`）与 MPEG-PS（`.mpg / .mpeg / .vob / .dat`）解复用器（旧 README 写的 `mpeg` 在 FFmpeg 里的实际选项名是 `mpegps`，从未编入），也缺 RV10/20/30、RealAudio、SVQ、DV、H.261 等旧解码器。本轮取回 FFmpeg 9.0.3 源码（`https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz`）、nv-codec-headers（codeload.github.com）与项目内 dav1d 1.6.0 重新交叉编译（脚本 `~/kgd-ffmpeg9/build.sh`），在保留原有全部组件（libdav1d、NVDEC/CUVID、MP4/MKV/AVI/TS/FLV/ASF 等）的基础上新增 `rm / mpegps / mpegvideo / vobsub / ape / mpc / mpc8 / tta / wv / dsf / aiff` 解复用器与 `rv10 / rv20 / rv30 / ra_144 / ra_288 / sipr / msvideo1 / svq1 / svq3 / dvvideo / h261 / pcm_alaw / pcm_mulaw / gsm / gsm_ms / nellymoser / wmalossless / wmavoice / dsd_lsbf / dsd_msbf / dsd_lsbf_planar / dsd_msbf_planar / mpc7 / mpc8 / cavs / rpza / qtrle / indeo2-5 / msrle / smc` 等 37 个解码器，补 `cook / dvdsub` 解析器；`libkgdplayer_native.so` 由 13,042,752 增至 **13,637,152 字节**，原生版本串 `kgd-napi-ffmpeg/2.4.0`，未定义符号集与旧库完全一致（无新增外部依赖）；版本升至 **1.1 / 1001000**，更新日志只保留 1.1 一条，新增 `tests/spec/v11.test.js` 2 项（总计 **178 项**）。**未在真机验证**。

**第三十二轮迭代（v2.9）重点**：

1. **Emby 播放不如飞牛流畅的原因定位**：v2.8 日志显示两者已走同一条直连 + 应用内解码链路，差异在片源本身与本机解码能力——Emby《阿凡达：火与烬》为 4K HEVC 10-bit `3840×2076` + E-AC3 5.1（35.5 GB / ~24 Mbps），飞牛样片为 `3840×1776` + AAC（3.18 GB / ~17.7 Mbps）；本机 NVDEC 不可用（无 CUDA 驱动库）、系统 AVCodec HEVC `Start` 失败（6），只能走 FFmpeg 软件解码。Emby 首帧耗时 `renderMs=927`、启动丢 5 / 6 帧，飞牛 `renderMs=122`、丢 3 / 4 帧；重片源下「FFmpeg 软解」与「swscale 4K 10-bit → RGBA 缩放」串行在同一线程执行，合计容易超过 41.7 ms 的帧间隔而持续丢帧。
2. **原生解码 / 渲染双线程流水线**：`kgd_player_native.cpp` 新增独立软件渲染线程（`startRenderThread` / `stopRenderThread` / `renderLoop` / `enqueueRenderFrame`，`RenderJob` + 容量 2 的渲染队列 `rq_`）。工作线程只做解复用、解码、音频与按音频时钟节拍判定到期帧；到期帧交给渲染线程执行 `renderFrame`（`ensureWindow` + `acquireWinBuffer` + `sws_scale_frame` + `flushWinBuffer`），使 4K 软解与缩放真正重叠。首帧判定改用提交标记 `firstFrameSubmitted_`（渲染完成已异步）；seek / 清理通过 `renderGen_` 世代号与 `renderStop_` 丢弃过期帧；`cleanup()` 最先 `stopRenderThread()` 并回收队列中的 AVFrame。工作线程与渲染线程职责分离后，Emby 这类重片源的单帧总耗时从「解码 + 缩放」变为 `max(解码, 缩放)` 级别。
3. **4K 重片源自动降级缩放（无需设置项）**：每 2 秒统计窗口的渲染 / 丢帧增量，若持续丢帧（`dd >= 4` 且丢帧超过渲染帧数的 1/12）且源分辨率 ≥ 1440p，自动将 swscale 从 `SWS_SCALE_BILINEAR` 切换为 `SWS_SCALE_POINT`（在渲染线程内重建 `sws_` 上下文，日志「性能自适应：…视频缩放切换为极速模式（SWS_SCALE_POINT）」），降低每帧缩放耗时；正常流畅播放时保持双线性画质。另复用 `audioTmp_` 音频转换缓冲（不再每帧分配临时 `vector`）、`enqueueRenderFrame` 背压 5 ms 轮询避免忙等。
4. **播放性能统计日志**：工作线程每 10 秒输出一条「播放统计：渲染 +N、丢帧 +M（近 2 秒），平均解码 Xms/包、渲染 Yms/帧，队列 Z，缩放 bilinear/point，已取缓存块 K」（新增 `decodeAvgUs_`、`StreamCache::fetchedBlocks()`），下次日志可直接对比 Emby 与飞牛的解码 / 缩放耗时和丢帧情况。
5. **版本升至 v2.9（versionCode 2009000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.9.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.9 一条）、Emby `Version="2.9"`、Plex `X-Plex-Version: 2.9`、测试断言（176 项，新增 `tests/spec/v29.test.js` 2 项；`v26.test.js` 更新缩放断言；`release.test.js` / `apiparsing.test.js` 同步 2.9）与本文档。本轮重新编译原生库 `libkgdplayer_native.so`（13,042,752 字节，仍为 FFmpeg 9.0.3 + dav1d 1.6.0）。**本轮仅通过原生编译、HAP 编译、本地签名与 176 项单元测试，尚未在真机验证**（双线程渲染管线的实际帧率与音画同步、丢帧触发点采样缩放后的观感、播放统计日志数值）。

**第三十一轮迭代（v2.8）重点**：

1. **Emby / Jellyfin 删除服务端转码，改为原画直连**：播放日志显示 Emby 每次起播 / 切档都要走 `PlaybackInfo` 协商并等待 HLS 首段（`input opened: format=hls` 约 4.8 s，解码器探测失败后再耗 5 s，一次起播超过 10 秒），而飞牛影视直连原文件整体流畅得多。本轮按用户要求删除 Emby / Jellyfin 服务端转码：`EmbyClient.ets` 删除 `negotiateTranscode`、`PlaybackInfo`、手工 `master.m3u8`、`StartTimeTicks` 与画质档位参数，新增 `directItems()` 把列表 / 详情 / 搜索 / 首页返回的所有条目 `transcodable` 置为 `false`；`playback()` 只返回原画直连地址（视频 `/Videos/{id}/stream?static=true&MediaSourceId=…&DeviceId=…&PlaySessionId=kgdplayer-…&api_key=…`，音频 `/Audio/{id}/stream?static=true…`，`isHls: false`、`transcoded: false`、`canTranscode: false`、`startOffsetMs: 0`、badge「直连播放」），与飞牛共用同一套 HTTP 直连 + 磁盘流缓存 + 应用内解码（NVDEC / 系统 AVCodec / FFmpeg 软解）。`playback(item, transcode, startMs?)` 保留签名兼容（忽略 `transcode` / `startMs`），飞牛 / Plex 的手动转码路径与 `transcodeOffsetMs` 等通用逻辑不变。
2. **设置中删除「在线视频画质（服务端转码 / 硬解）」区块**：`p7.txt` 移除该设置区块的全部 UI，视频画质默认「自动」，不再在设置页单独提供画质选项；`Types.ets` 把一次性迁移标记改为 `qualityAutoResetV28`，旧版本保存的画质档位（如 1080p / 4K 档）升级后一次性重置为 `auto`，之后飞牛 / Plex 在播放器画质面板手动选择的档位正常持久化。`p8.txt` 画质图标与「转码播放 / 改用直连」按钮只在 `canSwitchMode()`（`desc.canTranscode`）为真时显示，Emby / Jellyfin 播放界面不再出现画质 / 转码入口；详情页「⚡ 转码播放」同样只对可转码条目显示。
3. **退出全屏恢复全屏前尺寸（v2.8 重写并补全日志）**：v2.7 日志中没有任何全屏相关记录，说明全屏路径未执行或中途静默跳过。本轮 `applyFullscreenChrome(w, on)` 只调用 `setWindowDecorVisible(!on)`，不再调用 `setWindowLayoutFullScreen` / `setWindowSystemBarEnable`（SDK 文档说明后者自 API 12 在 2-in-1 设备无效，且这两个接口可能让窗口离开 `FLOATING` 状态，之后 `resize()` / `moveWindowTo()` 被拒绝）。进入全屏时记录 `fullscreenRestoreRect` 与当前窗口状态（失败打日志）；`applyFullscreenFrame(w, seq, attempt)` 读取 `getWindowLimits()` 把目标尺寸限制在 `min(屏幕, 系统上限)` 内，显式 `moveWindowTo(0, 0)` → `resize(tw, th)`，成功打「全屏播放：窗口已铺满屏幕 …（实际 …，位置 …），状态 …」，失败打「设置全屏窗口尺寸失败（第 N 次）」并 240 ms 重试至第 3 次；`setVideoFullscreen()` 每个分支都打日志（未取得主窗口 / 记录尺寸失败 / 退出全屏目标尺寸与当前状态）。退出时 `applyFullscreenRestoreRect()` 以 2 px 容差校验窗口矩形，不一致则（先尝试 `recover()`）显式 `resize` + `moveWindowTo` 并 260 ms 复核最多 4 次。
4. **小窗（悬浮 / 未置顶普通小窗）展开全屏后退出恢复小窗前尺寸**：`applyRestoredMainRect(w, saved, token, attempt, done?)` 增加完成回调，在确认窗口回到最小化前矩形（或最后一次重试结束）后调用 `done()`；`restoreMainWindowIfMinimized(after?)`、`restoreMainWindowFromNormalMini(after?)`、`leaveNormalMiniWindow(after?)`、`exitMiniWindow(afterRestore?)` 逐级透传回调，`expandMiniToFullscreen()` 在回调中判断 `miniExpandToken` 后再调用 `enterFullscreen(160)`，保证进入全屏时窗口已回到小窗前的正常矩形，退出全屏即恢复到该矩形；应用内小窗仍直接 `exitMiniWindow()` 后进入全屏。
5. **版本升至 v2.8（versionCode 2008000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.8.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.8 一条）、Emby `Version="2.8"`、Plex `X-Plex-Version: 2.8`、测试断言（174 项，新增 `tests/spec/v28.test.js` 4 项；`quality.test.js` / `release.test.js` / `v21.test.js` / `v25.test.js` / `v27.test.js` / `apiparsing.test.js` 同步 2.8 契约）与本文档。本轮未修改原生 C++，沿用 v2.3 的 `libkgdplayer_native.so`。**本轮仅通过 HAP 编译、本地签名与 174 项单元测试，尚未在真机验证**（退出全屏 / 小窗展开全屏退出后的窗口尺寸与位置、Emby / Jellyfin 直连起播与拖动、设置页画质区块移除后的界面）。

**第三十轮迭代（v2.7）重点**：

1. **退出全屏恢复全屏前窗口尺寸（不再依赖窗口最大化）**：v2.6 的 `w.maximize(window.MaximizePresentation.ENTER_IMMERSIVE)` 在该桌面进入最大化后 `recover()` 返回 `Capability not supported`，窗口停留在最大化 / 全屏状态，此时 `resize()` / `moveWindowTo()` 报 `This window state is abnormal.Window resize failed`（1300002），退出全屏后无法回到原尺寸。现在全屏改为**显式几何铺满**：`setVideoFullscreen(true)` 先 `captureWindowRect()` 记录 `fullscreenRestoreRect`，再 `applyFullscreenChrome(w, true)`（`setWindowLayoutFullScreen(true)` / `setWindowDecorVisible(false)` / `setWindowSystemBarEnable([])`），然后 `applyFullscreenFrame(w, seq, attempt)` 调 `w.resize(screenW, screenH)` + `w.moveWindowTo(0, 0)`（若 `getWindowStatus()` 为 MAXIMIZE / FULL_SCREEN 先 `w.recover()` 回到 FLOATING），失败 240 ms 后重试至第 3 次；退出时 `restoreAfterFullscreen(w, saved, seq)` 先恢复窗口外观（标题栏与系统栏），`applyFullscreenRestoreRect()` 200 ms 后以 `rectsNear()`（2 px 容差）校验窗口矩形，不一致则显式 `resize(saved.width, saved.height)` + `moveWindowTo(saved.left, saved.top)` 并每 260 ms 复核最多 4 次；令牌 `fullscreenRestoreSeq` 变化（再次全屏 / 进入小窗）即放弃过期复核。
2. **桌面小窗展开全屏后退出回到进入小窗前的尺寸**：日志显示桌面悬浮小窗进入前会把主窗口最小化，而恢复时 `restore()` 不支持改走 `showWindow()` 后主窗口呈全屏尺寸，导致退出全屏还原的是全屏尺寸。现在 `doMinimizeMainWindow()` 最小化前记录 `minimizedMainRect = captureWindowRect(mw)`；`restoreMainWindowIfMinimized(after?)` 在 `restore()` / `showWindow()` 成功后调用 `applyRestoredMainRect(w, saved, token, 0)` 按记录校验并显式 `resize` + `moveWindowTo`（`windowRectToken` 令牌，最多重试 4 次）；`exitMiniWindow(afterRestore?)` 支持完成回调；`expandMiniToFullscreen()` 对悬浮小窗改为 `exitMiniWindow(() => { … enterFullscreen(220); })` + `expandPlayer()`，先还原最小化前矩形再进全屏，因此「桌面小窗 → 全屏 → 退出全屏」回到进入小窗之前的窗口尺寸与位置；未置顶普通小窗 `restoreMainWindowFromNormalMini()` 同样走 `applyRestoredMainRect` 并在 `beginNormalMiniState()` 递增令牌；系统自身恢复显示（`WINDOW_SHOWN`）清空记录并递增令牌。
3. **Emby / Jellyfin 服务端转码真正生效**：根因是 v2.6 以续播位置 `startPositionMs` 起播，但 `PlaybackInfo` 请求体 `StartTimeTicks: 0`，服务端从片头生成 HLS，播放器对转码流 `av_seek_frame` 到目标位置没有对应分片而长时间无画面（日志 `input opened: format=hls` → `worker ready: start=339086ms` 后 16 秒 `windowReady=0 framesRendered=0`）。现在 `EmbyClient.playback(item, transcode, startMs?)` 与 `negotiateTranscode` 将 `StartTimeTicks = embyTicks(startMs)`（10,000 ticks/ms，`ApiParsing.embyTicks`）传给 Emby（`POST /Items/{id}/PlaybackInfo` 与手工 `master.m3u8` 兜底均带），服务器仍按自身硬件加速设置从目标位置解码 / 编码，与浏览器登录 Emby 网页版的行为一致；`PlaybackDescriptor.startOffsetMs` 记录转码流起点，播放器从流起点 0 播放，`onEngineProgress` 以 `transcodeOffsetMs + positionMs` 显示进度并保持全片时长。服务端转码下拖动进度条 / 快进快退 / 切换画质 / 切换播放方式统一改走 `isTranscodeRestartSeek()` + `seekPlaybackTo(targetMs)` → `startPlayback(item, transcode, true, target)` 按目标位置重新协商，重播改 `seekPlaybackTo(0)`；`HlsPlaylist.resolveHlsPlaybackUrl()` 解析变体时通过 `carryHlsQueryParams` 保留 `PlaySessionId / MediaSourceId / DeviceId / StartTimeTicks`。
4. **画质与码率选择与 Emby 网页版一致**：`PlaybackQuality.ets` 新增 4K 档 200 / 160 / 140 / 120 / 100 / 80 / 60 / 40 Mbps 与 1080p 档 60 / 50 / 40 / 30 / 25 / 20 / 15 / 12 / 10 / 8 / 6 / 5 Mbps（id `2160p-200`、`1080p-5`，标签「4K - 200 Mbps」「1080p - 5 Mbps」，`videoBitrate = maxStreamingBitrate = Mbps × 1e6`，4K `maxWidth/Height = 3840/2160`、1080p 为 `1920/1080`）；新增 `videoQualityMenuIds(sourceHeight, current)` 按片源高度动态列出菜单（≥1500 列 4K + 1080p 档，≥900 列 1080p 档，始终含 auto / 720p / 480p / 360p，当前选中项不在列表则追加末尾）；`p8` 画质面板改为 `Scroll` + `ForEach(videoQualityMenuIds(this.videoH, this.settings.videoQuality))`（最大高度 430），切换档位从当前播放位置重新请求服务端转码。
5. **版本升至 v2.7（versionCode 2007000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.7.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.7 一条）、Emby `Version="2.7"`、Plex `X-Plex-Version: 2.7`、测试断言（170 项，新增 `tests/spec/v27.test.js` 4 项；`playback.test.js` / `quality.test.js` / `v24.test.js` / `v25.test.js` / `v26.test.js` / `apiparsing.test.js` / `release.test.js` 同步）与本文档。本轮未修改原生 C++，沿用 v2.3 的 `libkgdplayer_native.so`。**本轮仅通过 HAP 编译、本地签名与 170 项单元测试，尚未在真机验证**（退出全屏 / 小窗全屏退出后的窗口尺寸与位置、Emby 服务端转码起播 / 拖动定位 / 画质切换、4K / 1080p 码率菜单）。

**第二十九轮迭代（v2.6）重点**：

1. **退出全屏恢复全屏前窗口尺寸**：`p1` 新增 `fullscreenRestoreRect`（`window.Rect | null`）、`fullscreenRestoreSeq`、`miniExpandToken`；`p3` 新增 `captureWindowRect()` 读取 `getWindowProperties().windowRect`。`setVideoFullscreen(true)` 在最大化前记录当前窗口尺寸 / 位置（日志「记录全屏前窗口尺寸：W×H，位置 x,y」）；退出时调用 `w.recover()`（失败回退）后进入 `restoreAfterFullscreen(w, saved, seq)`，再经 `applyFullscreenRestoreRect()` 于 180 ms 后校验窗口矩形：若仍与记录不一致则显式 `w.resize(saved.width, saved.height)` + `w.moveWindowTo(saved.left, saved.top)`，并每 280 ms 复核、最多重试 3 次；`fullscreenRestoreSeq` 在每次进入 / 退出全屏时递增，进入小窗（`miniExpandToken++`）或再次全屏后旧的复核自动作废，不会把已缩小的窗口又改回大尺寸。本机桌面 `recover()` 可能直接返回 `Capability not supported` 或保持最大化几何，此前的实现因此停留在全屏尺寸。
2. **小窗一键全屏（图标 / 双击 / Enter），Esc 或双击退出**：新增 `expandMiniToFullscreen()`：先 `exitMiniWindow()`（悬浮小窗额外 `expandPlayer()` 并等待主窗口恢复），再按来源延迟 700 ms（桌面悬浮小窗）/ 420 ms（未置顶普通小窗）/ 160 ms（应用内小窗）调用 `setVideoFullscreen(true)`，使用 `miniExpandToken` 防止过期的延迟触发。`FloatCommands.VIDEO_EXPAND`（桌面小窗顶栏放大图标）、`p8` 小窗 chrome 的「⛶ 全屏」按钮、双击小窗画面（`TapGesture({count:2})` 在 `miniMode || desktopMiniNormal` 时改调 `expandMiniToFullscreen()`）、以及小窗激活时根节点 Enter（`onRootKeyEvent()` 不再在小窗模式下直接 return，Enter 2054 / 2119 调 `expandMiniToFullscreen()`）全部进入全屏；进入全屏后请求根节点焦点（`focusPlaybackRoot()`）。`entry/src/main/ets/pages/VideoMini.ets`（桌面悬浮小窗）新增：根节点 `id('kgdMiniRoot')` + `focusable(true)` + `onKeyEvent(onMiniKeyEvent)`（Enter → `VIDEO_EXPAND`）、`ensureMiniFocus()` 在页面出现与首次触摸时请求焦点、视频点击层由 `onClick` 改为 `GestureGroup(GestureMode.Exclusive, TapGesture({count:2}) → VIDEO_EXPAND, TapGesture({count:1}) → VIDEO_TOGGLE_PLAY)`；全屏状态下按 Esc（2070）或双击画面仍由 `onRootKeyEvent()` / 视频手势退出全屏。
3. **软件解码播放更顺畅（原生 `kgd_player_native.cpp`）**：此前 `presentVideoFrame()` 在解码线程内逐帧等待显示时钟（8 ms 轮询）再缩放上屏，等待期间解码完全停摆，4K HEVC 软解很容易掉帧卡顿。现在改为**解码预读队列**：`QueuedVideoFrame { frame, ptsMs }` / `vq_` / `kVideoQueueAhead = 3`；`enqueueVideoFrame()` 只计算 PTS、丢弃早于 `dropUntilMs` 的帧、对 CUDA 帧做 `av_hwframe_transfer_data()` 回拷 / 其余 `av_frame_ref()` 引用后入队；`pumpVideoFrames(blocking)` 单独负责按 PTS 等待与出帧（首帧立即显示并锚定墙钟、迟到 >120 ms 丢帧、暂停时 25 ms 等待、音频 EOF / 欠载或状态变化时立即出帧），`decodeVideoPacket()` / `flushVideoDecoder()` 入队后先非阻塞泵一次、队列达到 3 帧再阻塞泵，demux EOF 前阻塞排空，`doSeek()` / worker 退出 / `cleanup()` 清空队列；旧的阻塞式 `presentVideoFrame()` 已移除。**多线程缩放**：`scaleFrameRgba()` 改用 FFmpeg 9 swscale 图形接口（`sws_alloc_context()` + `sws_scale_frame()`，`threads = min(4, hardware_concurrency)`、`SWS_SCALE_BILINEAR`，日志「sws-mt … threads=N」），失败或返回负值时记录一次日志并自动回退到原有单线程 `sws_scale()`；4K→窗口的缩放 + YUV→RGBA 转换不再只占一个核。**Surface 缓冲映射复用**：新增 `winMapCache_`（fd → `mmap` 基址 / 长度），`acquireWinBuffer()` 命中缓存后不再每帧 `mmap`、`flushWinBuffer()` 不再每帧 `munmap`（此前每帧重新映射 16–36 MB 缓冲会反复触发缺页），仅在 `ensureWindow()` 重建 surface 与 `cleanup()` 时调用 `releaseWinMaps()`。
4. **版本升至 v2.6（versionCode 2006000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.6.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.6 一条）、Emby `Version="2.6"`、Plex `X-Plex-Version: 2.6`、测试断言（166 项，新增 `tests/spec/v26.test.js` 4 项；`v20.test.js` 更新丢帧判断字符串）与本文档。本轮重新编译了原生库 `libkgdplayer_native.so`（13,032,688 B，HAP 内 13,032,504 B）。**本轮仅通过原生编译、HAP 编译、本地签名与 166 项单元测试，尚未在真机验证**（退出全屏恢复尺寸、小窗图标 / 双击 / Enter 进入全屏与 Esc / 双击退出、解码预读队列 / 多线程 swscale / 缓冲映射复用后的实际帧率与画质）。

**第二十八轮迭代（v2.5）重点**：

1. **视频小窗取消置顶后按普通窗口层叠**：`TYPE_FLOAT` 悬浮窗本身固定位于系统最上层，无法与普通窗口按点击次序层叠。现在 `miniTopmost` 取消置顶时 `toggleMiniTopmost()` 调 `switchFloatMiniToNormalWindow()`：隐藏并销毁桌面悬浮小窗，把**主窗口本身**缩小为同一位置/尺寸的 16:9 小窗（`enterNormalMiniWindow()` / `applyNormalMiniFrame()`：`mw.setWindowDecorVisible(false)`、`setWindowCornerRadius(14)`、`setWindowBackgroundColor('#000000')`、`resize()` + `moveWindowTo()`），退出时 `restoreMainWindowFromNormalMini()` 恢复 `setWindowDecorVisible(true)`、圆角 0、背景 `#080B14` 与进入前保存的 `normalRestoreRect`。该模式下不再调用 `minimize()`，窗口与其它应用窗口完全按普通窗口叠加规则：点击哪个窗口哪个就在前并可操作；小窗内的拖动 / 右下角缩放改为调用主窗口 `moveWindowTo()` / `resize()`（`updateMiniDrag()` / `updateMiniResize()` / `finishMiniDragResize()`），位置尺寸继续记入 `windowState.hasVideo/videoX/videoY/videoW/videoH`。再次点击「置顶」调 `switchNormalMiniToFloatWindow()` 恢复主窗口尺寸并切回 `TYPE_FLOAT` 置顶小窗。`p7` `buildPlayerHost()` 在该模式下以 `100%` 铺满主窗口（无圆角 / 边框 / 阴影）；`enterMiniWindow()` 不再强制重置 `miniTopmost`，尊重用户上次选择。
2. **关闭视频小窗返回默认播放界面继续播放**：桌面小窗的 `VIDEO_CLOSE` 命令改走 `closeVideoMiniToPlayer()`（`exitMiniWindow()` + `expandPlayer()`），只收起小窗并恢复主窗口画面 / 重绑主 surface（`scheduleRebindMainSurface()`），不调用 `stopAndClosePlayer()`，播放不中断；`p8` 应用内 / 未置顶小窗的 `✕` 也改为 `exitMiniWindow()`。
3. **左上角两个按钮合并为「关闭播放」图标**：`p8` `buildVideoTopBar()` 移除「最小化到悬浮小条」（`ic_minimize`）与「停止播放」（`ic_stop`），只保留一个 40×40 图标按钮 `buildIconBtn('closeplay', $r('app.media.ic_close_play'), '关闭播放', ...)`；`onIconTap('closeplay')` 调 `stopAndClosePlayer()` 停止播放并返回主界面；新增 `ic_close_play.svg`（电源式关闭图标）。
4. **全屏播放（图标 / 双击 / Enter）**：新增 `@State videoFullscreen`、`toggleFullscreen()`、`setVideoFullscreen()`、`restoreAfterFullscreen()`：进入时 `w.maximize(window.MaximizePresentation.ENTER_IMMERSIVE)`（失败回退 `setWindowLayoutFullScreen(true)`）+ `setWindowDecorVisible(false)` + `setWindowSystemBarEnable([])`；退出时 `w.recover()` 恢复进入前窗口大小/位置 + `setWindowLayoutFullScreen(false)` + 恢复系统栏与标题栏。底栏最右新增全屏图标（`ic_fullscreen` / `ic_fullscreen_exit`，提示「全屏」/「退出全屏」）；`p8` 视频点击层用 `GestureGroup(GestureMode.Exclusive, TapGesture({count:2}), TapGesture({count:1}))` 区分双击（切全屏）与单击（显隐控制条）；`p4` 根容器 `id('kgdPlayerRoot')` + `focusable(true)` + `.onKeyEvent()` 交给 `onRootKeyEvent()`：`KeyType.Down` 且键码 `2054`（Enter）或 `2119`（小键盘 Enter）在视频播放界面切换全屏，Esc（`2070`）在全屏时退出；打开播放器 / 展开时 `focusPlaybackRoot()` 请求根节点焦点。
5. **版本升至 v2.5（versionCode 2005000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.5.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.5 一条）、Emby `Version="2.5"`、Plex `X-Plex-Version: 2.5`、测试断言（162 项，新增 `tests/spec/v25.test.js` 4 项）与本文档。本轮未修改原生 C++，沿用 v2.3 的 `libkgdplayer_native.so`。**本轮仅通过 HAP 编译、本地签名与 162 项单元测试，尚未在真机验证**（取消置顶后的普通窗口层叠 / 主窗口缩小与恢复、关闭小窗返回播放界面续播、关闭播放图标、全屏最大化与双击 / Enter 切换）。

**第二十七轮迭代（v2.4）重点**：

1. **修复视频小窗不自动最小化主窗口**：根因是 `applyFloatVisibility()` 的悬浮小条分支在收起小条时无条件调用 `restoreMainWindowIfMinimized()`，它先执行 `mainMinToken++`，恰好把刚由 `scheduleMinimizeForVideoMini()` 挂起的 160 ms 最小化定时器令牌作废，导致主窗口从未最小化；即便已最小化，后续任意一次同步也会立即把主窗口还原，桌面上同时出现主窗口与视频小窗。现在悬浮小条分支仅在 `!videoMiniFloat && !videoMiniWanted`（没有桌面视频小窗占用播放）时才恢复主窗口；`scheduleMinimizeForVideoMini()` 只依赖视频小窗处于显示状态（`videoMiniFloat && floating.isVideoMiniShown()`）；`doMinimizeMainWindow()` 在 `minimize()` 完成后新增 `verifyMainWindowMinimized()`：480 ms 后以 `getWindowStatus()` 校验是否真的进入 `MINIMIZE`，未进入则自动重试一次（本 SDK 无 `Window.hide()` 接口，仅记录日志）。
2. **修复首页推荐位「视频海报」比例仍不对**：根因不在容器（推荐位已是 16:9），而在图片解码——`RemoteImage` 此前固定用 `desiredSize: {960,540}`（宽图）或 `{360,540}`（竖图）解码，飞牛等没有横版剧照的条目回退到竖版海报时，竖版海报被强制压成 960×540，即使外层 `ImageFit.Cover` 也会把已经变形的位图铺满，于是整张海报（含片名艺术字）被横向拉宽变扁。现在 `RemoteImage` 先用 `getImageInfo()` 读取原图尺寸，按原宽高比等比缩放到目标框（宽图 ≤960×540、竖图 ≤360×540）后再解码，任何比例的图片都不再被拉伸；竖图在 16:9 卡片中改为按比例裁切而不是压扁。
3. **首页推荐位海报回退展示与「继续观看」配图**：新增 `RemoteImage.posterMode`；当推荐条目没有横版剧照（`heroPosterOnly()`：`backdrop` 为空且未配置自定义封面模板）时，推荐位改为「同一张海报的高斯模糊铺底 + 右侧完整竖版海报卡片」的展示（海报保持原始 2:3 比例完整显示，不再被裁成中间一条），并把飞牛海报请求从 `w=500` 升级到 `w=1280`（`heroBackdropUrl()`），标题与简介宽度收窄到 54% 避免与右侧海报重叠；「继续观看」卡片改用横版剧照（`backdropFor` / `backdropSourceFor`），没有剧照的条目同样按原比例显示。
4. **版本升至 v2.4（versionCode 2004000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.4.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.4 一条）、Emby `Version="2.4"`、Plex `X-Plex-Version: 2.4`、测试断言（158 项，新增 `tests/spec/v24.test.js` 5 项）与本文档。本轮未修改原生 C++，沿用 v2.3 的 `libkgdplayer_native.so`。**本轮仅通过 HAP 编译、本地签名与 158 项单元测试，尚未在真机验证**（视频小窗时主窗口最小化到任务栏、竖版海报在推荐位的模糊背景 + 右侧完整海报展示、继续观看卡片改用横版剧照）。

**第二十六轮迭代（v2.3）重点**：

1. **桌面级视频小窗**：视频「小窗」不再局限于应用窗口内部，改为与音乐悬浮小条 / 桌面歌词相同的系统悬浮窗（`FloatingHost` 新增 `VIDEO_NAME='kgdplayer_video_mini'` / `VIDEO_PAGE='pages/VideoMini'`，`window.WindowType.TYPE_FLOAT` + `setUIContent('pages/VideoMini')`，默认 `480×270` vp、最小 `240×135`、最大 `960×540`、圆角 14，可拖到桌面任意位置并记住位置尺寸 `hasVideo/videoX/videoY/videoW/videoH`）。新增独立页面 `pages/VideoMini.ets`：全屏 `XComponent(SURFACE)` 由原生播放器 `attachSurface` 直接在悬浮窗 surface 上渲染（原生播放器运行中切换 surface 会重建 `OHNativeWindow` / `OH_VideoDecoder_SetSurface`），顶栏（拖动把手、置顶、展开、关闭）与底部控制条（上一集 / 后退 10 秒 / 播放暂停 / 前进 10 秒 / 下一集 + 进度条），右下角缩放手柄 `resize()` 保持 16:9。主页面 `enterMiniWindow()` 优先显示桌面小窗（`floating.showVideoMini` 成功后置 `videoMiniFloat=true`），并在 160 ms 后 `doMinimizeMainWindow()` 自动最小化主窗口（`scheduleMinimizeForVideoMini()` 仅在 `isVideoMiniShown()` 为真时最小化），小窗通过 `setWindowTopmost` / `setVideoTopmost` 置于系统桌面最顶层（可切换）；主窗口恢复（`WINDOW_SHOWN`）、点击「展开」或停止播放时退出小窗并 `scheduleRebindMainSurface()` 把画面重新绑回主窗口 surface；悬浮窗权限失败时自动降级为原来的应用内小窗（`enterInAppMiniWindow()`）。小窗页面通过进程内 emitter 上报 `video.surface`（sid/w/h）与 `video.dragEnd` / `video.resizeEnd`（x/y/w/h），并接收 `kgd.float.video.state` 快照与 `video.togglePlay / prev / next / seekBack / seekForward / toggleTopmost / expand / close` 命令。
2. **解码信息精简**：`p8` `buildDebugPanel()` 删除「轨道列表」`ForEach` 与「说明：…」长段文字及 `Scroll` 包裹，只显示标题、关闭按钮与 `debugLines()`（`buildPlayInfoLines` 输出的解码引擎 / 码率 / 播放方式三项）。
3. **播放控制改为图标按钮 + 悬停中文提示**：`p8` 新增 `buildIconBtn(key, icon, tip, bg, tint)` 与 `onIconTap(key)`，底栏与顶栏功能键全部改为 40×40 圆角图标按钮（不再显示中文文字），鼠标悬停（`.onHover`）通过 `.bindPopup(this.hoverKey === key, { placement: Placement.Top, ... })` 弹出对应中文小字提示（含当前播放速度 / 画质 / 画面比例 / 播放列表进度 / 投放设备等动态状态）；新增 19 个 24×24 Material 风格 SVG 图标（`ic_prev_ep / ic_next_ep / ic_rew / ic_fwd / ic_playlist / ic_pip / ic_cast / ic_info / ic_quality / ic_aspect / ic_tracks / ic_speed / ic_minimize / ic_stop / ic_expand / ic_topmost / ic_close / ic_switch / ic_resize`）。
4. **音乐「已播放即缓存、弱网 / 断网本地起播」**：原生 `StreamCache` mode 3 新增 `.meta` 旁文件记录完整总大小（`metaPathOf / writeCacheMeta / readCacheMeta`）。完整缓存（`metaTotal <= 0 || size >= metaTotal`）仍按 `music-cached` 纯本地只读供给；未下完的缓存关闭时不再删除，而是 `ftruncate` 到连续前缀块 `persistHave_` 保留已播放部分（`.meta` 一并保留）。下次播放时前缀块置为就绪（`persistentReady_`），先尝试打开上游续传：上游失败（断网 / 弱网）置 `localPartial_=true`，`doRead` 读到 `persistHave_` 返回 `AVERROR_EOF`、`doSeek` 夹到 `persistHave_`，直接离线播放已缓存部分（`describe()` 输出 `music-offline`）；上游可用则边播边续传剩余部分（`music-partial`），已缓存块直接命中不再下载；`describe()` 追加 `cached=%lld`。设置页音乐缓存说明同步更新。
5. **视频缓存一键清空**：原生 mode 2 磁盘视频缓存不再创建后立即 `::unlink`，而是记录 `vcachePath_` 并在 `close()` 时删除（正在播放时清空也能删除文件名，已打开的 fd 仍可继续读）；新增 `core/VideoCacheStore.ets`（`scanVideoCache` / `videoCacheUsedBytes` / `clearVideoCache`，匹配 `kgd_vcache_*.tmp`），`core/VideoCache.ets` 新增 `videoCacheUsageLabel`（KB / MB / GB）；设置「缓冲/预加载」卡片显示「已缓存 X / 上限 Y」并新增「清空视频缓存」按钮（`clearVideoCacheNow()` 立即删除缓存文件并提示释放大小与文件数）。
6. **版本升至 v2.3（versionCode 2003000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.3.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.3 一条）、Emby `Version="2.3"`、Plex `X-Plex-Version: 2.3`、测试断言（153 项，新增 `tests/spec/v23.test.js` 12 项）与本文档。**本轮仅通过原生编译、HAP 编译、本地签名与 153 项单元测试，尚未在真机验证**（桌面级视频小窗的 TYPE_FLOAT 渲染 / 置顶 / 最小化主窗口、图标 SVG 显示与悬停提示、音乐部分缓存离线起播与续传、清空视频缓存均需真机确认）。

**第二十五轮迭代（v2.2）重点**：

1. **首页海报比例修正**：首页顶部「为你推荐」Hero 轮播由固定 `.height(360)` 改为 `.aspectRatio(16 / 9)`（`p4` `buildHeroSection()`），宽度随内容区自适应、高度按 16:9 等比推导；`RemoteImage(wide: true)` 按 960×540 解码并以 `ImageFit.Cover` 铺满，横版剧照不再在宽窗口下被上下重度裁切、拉伸变形。
2. **音乐本地缓存**：新增纯逻辑模块 `core/MusicCache.ets`（`DEFAULT_MUSIC_CACHE_ENABLED=true`、`DEFAULT_MUSIC_CACHE_LIMIT_MB=1024`、`MIN/MAX=512/2048`、`stepMusicCacheLimitMB`、`musicCacheLimitLabel`、`musicCacheUsageLabel`、`planMusicCache`（仅应用内解码的 HTTP 直连音频，本地 / HLS / https 不缓存）、`musicCacheKey`（URL 的 MD5）、`planMusicEvictions`（按最久未访问 `lastAccessMs` 升序删除直到 `剩余 + 预留 <= 上限`））与文件管理层 `core/MusicCacheStore.ets`（`scanMusicCache` / `musicCacheUsedBytes` / `clearMusicCache` / `prepareMusicCache`：命中已有缓存则刷新 mtime 直接复用；未命中先按上限腾退最早缓存的其它条目再返回新缓存文件路径 `cacheDir/music/<md5>.cache`）。`AppSettings` 新增 `musicCacheEnabled`（默认开启）/ `musicCacheLimitMB`（默认 1024 MB，范围 512 MB – 2 GB，512 MB 步进），`Types.normalizeSettings` 规范化旧设置。原生 `StreamCache` 新增 **mode 3 持久音乐缓存**：文件已存在且非空直接只读 `pread` 供给（`cachedFileOnly_`，不启预读线程）；否则 `O_RDWR|O_CREAT|O_TRUNC` 按真实文件偏移 `pwrite` 边播边写，`copyOut` 按块偏移 `pread`；未下完的缓存关闭时 `::unlink` 不保留；`describe()` 输出 `music-cached` / `music`。`PlayerEngine.runNativeAttempt()` 对音频请求调用 `prepareMusicCache` 注入 `cacheMode=3 + cacheFile`（与视频缓存互斥）。设置页新增「音乐缓存」卡片：开关、容量 −/+ 步进、已缓存用量（`musicCacheUsageLabel`）与「清空音乐缓存」。
3. **视频播放增强**：
   - **上一集 / 下一集与播放列表**：`ApiParsing` 为 Emby / Plex / 飞牛单集补充 `seriesId` / `seasonId` / `seasonNumber` 关联字段；`p3` 播放开始后 `loadEpisodePlaylist()` 以单集所属季（`seasonId`，飞牛缺省回退剧集 guid）调用 `MediaClient.children()` 加载该季剧集（本地视频则以本地媒体列表为播放列表），`hasPrevEpisode/hasNextEpisode/playPrevEpisode/playNextEpisode` 驱动底栏「⏮ 上一集 / 下一集 ⏭」按钮、小窗控制按钮与播完自动下一集；新增「播放列表」浮窗（`buildPlaylistPanel()`）列出集号 / 标题 / 当前播放高亮，点击切换。
   - **原片音轨与字幕**：原生 `Player::openDecoders()` 改为 `openAudioStream()` 可切换音频流，新增 `openSubtitleStream()`、`buildTracksSnapshot()`（输出 `type	index	codec	language	title	channels	selected` 轨道快照）、`getTracks()` / `getSubtitleText()` / `requestAudioTrack()` / `requestSubtitleTrack()`；工作线程按 `pendingAudio_` 无缝切换音轨（保持进度并重新 seek 同步）并按 `pendingSub_` 切换 / 关闭字幕。由于内置 FFmpeg 静态库未编译字幕解码器，新增内置文本字幕解析器（`decodeRawSubtitlePacket` / `parseTimedBlocks`）：支持 `subrip / ASS / SSA / mov_text / WebVTT / TEXT / SUBVIEWER / MICRODVD / SAMI / TTML`，解析 `start --> end` 块或 ASS `Dialogue` 字段，用包 PTS / duration 换算时间并维护字幕 cue 队列，按播放进度匹配出当前字幕文本。JS 侧 `NativePlayer` 新增 `parseNativeTracks` / `getTracks` / `getSubtitleText` / `selectAudio` / `selectSubtitle` 与 `onTracks` / `onSubtitleText` 回调，`PlayerEngine` 新增 `tracksFromNative`、`getSubtitleText` 并在 native 路径实现 `selectTrack` / `deselectSubtitle`；`p3` 在进度回调同步字幕文本，`p8` 新增叠在画面上的字幕层（`HitTestMode.None`，不拦截触摸），「音轨 / 字幕」浮窗可切换音频轨与开关字幕。
   - **小窗口化**：播放器底栏新增「小窗」（`enterMiniWindow()`），视频画面改为 `480×270` 左右（按窗口宽度取 320–520 并保持 16:9）的悬浮小窗：`p7` `buildPlayerHost()` 按 `miniW/miniH/miniX/miniY` 定位尺寸（圆角 / 边框 / 阴影 / zIndex），`p8` 新增紧凑小窗界面 `buildMiniVideoChrome()`（顶部拖动条 `PanGesture` → `beginMiniDrag/updateMiniDrag`，右下角缩放手柄 → `beginMiniResize/updateMiniResize` 保持 16:9，顶栏置顶开关、展开、关闭与底行 ⏮ / ±10 秒 / 播放暂停 / ⏭），`exitMiniWindow()` 恢复全屏。置顶通过 `window.Window.setWindowTopmost(true/false)` 实现，`module.json5` 新增 `ohos.permission.WINDOW_TOPMOST`，签名 profile 的 `allowed-acls` 加入该权限（失败仅记录日志不崩溃）。
   - **视频投放**：新增 `core/LanCast.ets`（纯逻辑：`buildSsdpSearchMessage` 构造 `M-SEARCH`、`parseSsdpResponse`、`parseDeviceDescription` 解析设备 XML 中 AVTransport 的 `controlURL`、`resolveUrl`、`buildDidlMetadata`、`buildSetAvTransportUriBody` / `buildAvTransportBody` / `buildSoapActionHeader`、`guessCastMime`、`isCastableUrl`）与 `core/LanCastClient.ets`（`discoverCastDevices()` 使用 `@ohos.net.socket` UDP 向 `239.255.255.250:1900` 发两次 MediaRenderer 搜索并收集响应、HTTP 拉取设备描述过滤支持 AVTransport 的 DLNA 设备；`castPlay()` 先 `SetAVTransportURI` 再 `Play`，`castControl()` 支持 `Play / Pause / Stop / Seek`）。`p3` 新增 `toggleCastPanel/scanCastDevices/castCurrentTo/stopCasting`，`p8` 新增「投放」按钮与 `buildCastPanel()`（设备列表、搜索中状态、投放 / 投放中 / 停止投放、失败与限制提示）；投放成功后本机暂停播放，顶栏显示「投放中 · 设备名」。
4. **浮窗半透明且不遮挡操作**：`p8` 所有侧边浮窗（解码信息、音轨 / 字幕、画质、比例、播放列表、投放）的全屏包裹 `Column` 统一加 `.hitTestBehavior(HitTestMode.Transparent)`，仅浮窗卡片本身接收触摸，透明区域不再拦截点击，开启浮窗时仍可点按暂停 / 播放、±10 秒、进度条、上一集 / 下一集等控件；面板底色由 95% 不透明（`#F20E1628` / `#F2131C30`）改为半透明（`#B30E1628` / `#B3131C30`，底部约 70% 不透明），错误浮层卡片 `#D9131C30`；点击画面空白处 `tapVideo()` 优先关闭已打开的浮窗。
5. **版本升至 v2.2（versionCode 2002000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.2.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.2 一条）、Emby `Version="2.2"`、Plex `X-Plex-Version: 2.2`、测试断言（142 项）与本文档。原生模块版本串更新为 `kgd-napi-ffmpeg/2.3.0 (FFmpeg 9.0.3 + dav1d + stream cache + fast render + music cache + tracks)`。**本轮仅通过 HAP 编译、本地签名与 142 项单元测试，尚未在真机验证**（首页 Hero 16:9 比例、音乐缓存写入与自动清理、音轨 / 字幕切换与字幕渲染、小窗拖动缩放与窗口置顶权限、DLNA 设备发现与投放均需真机确认）。

**第二十四轮迭代（v2.1）重点**：

1. **精简「解码信息」面板**：新增纯模块 `core/PlayInfo.ets`（`buildPlayInfoSummary` / `buildPlayInfoLines`），面板只显示三行——**解码引擎**（`本地解码引擎` / `服务端解码`）、**码率**（`X Mbps` / `X Kbps` / `—`）、**播放方式**（`本地直连` / `服务端`）。原来的「媒体源 / 回退阶段 / 解码器选择 / 解码尝试 / 视频画面 / 最近错误 / 本机软解 / 应用内软解模块 / 系统硬解能力 / 流地址 / 请求头」及「敏感参数与认证信息已隐藏」文案全部删除；详细统计仍写入导出日志（`getRenderStats` 等未改动）。码率来源：Emby `MediaSources[0].Bitrate`（`parseEmbyItem` → `MediaItem.bitrate` → `PlaybackDescriptor.bitrate`）、Emby 转码时取画质档位 `videoBitrate`、Plex 直连 `Media[0].bitrate`（`<100000` 视为 kbps 并换算为 bit/s）/ Plex 转码取档位 `videoBitrate`、飞牛影视直连 `video_stream.bps` / 转码取目标档位 `bitrate`。
2. **缓冲/预加载默认磁盘，容量默认 1.0 GB**：`DEFAULT_VIDEO_CACHE_MODE` 由 `off` 改为 `disk`，磁盘缓存限制默认仍为 1024 MB（512 MB – 2 GB，512 MB 步进）。`AppSettings` 新增 `videoCacheDefaultDisk` 迁移标记，旧设置（无标记）一次性迁移为磁盘模式，之后用户显式选择「关闭 / 内存 / 磁盘」会被保留；设置页说明同步更新。
3. **在线视频画质默认自动**：`DEFAULT_VIDEO_QUALITY` 由 `1080p` 改为 `auto`（服务端决定，Emby/Jellyfin 仍带 16 Mbps 总码率上限），新增 `qualityDefaultAuto` 迁移标记，旧设置一次性迁移为自动；画质档位仍可在设置页与播放器底栏切换。飞牛影视选档时 `auto` 映射为「按片源最高可用档」（`selectFnosQuality`），其余档位按分辨率上限 + 码率上限筛选，无满足分辨率上限的档位时取分辨率最低档（放宽码率优先于放宽分辨率）。
4. **飞牛影视新增服务端转码（服务端解码）**：此前 `FnosClient.playback()` 写死 `transcoded: false / canTranscode: false`，只有原画直连。现改为依据 `POST /v/api/v1/stream` 返回的 `video_stream` 与 `qualities` 档位（`parseFnosQualities`），在请求转码（`transcode=true`，即播放器「转码播放」或直连失败自动回退）且非网盘媒体时 `POST /v/api/v1/play/play`（`video_encoder: "h264"`、`audio_encoder: "aac"`、`channels: 2`、`subtitle_guid: "_no_display_"`、`resolution` / `bitrate` / `startTimestamp` 取所选档位）获取 `play_link`（同源校验后播放 `/v/media/<session>/preset.m3u8`，携带 `Authorization` 与 `Cookie: Trim-MC-token`），`non_fatal_errno != 0` 记警告，失败自动回退原画直连；徽标显示 `飞牛影视服务端转码 · H.264 / AAC · <画质>`，`desc.canTranscode` 随档位可用性返回，播放器「转码播放 / 改用直连」按钮与直连失败自动回退转码均可用；退出 / 播完 / 停止时 `POST /v/api/v1/media/p` `{req:"media.quit"}` 结束时服务端转码会话。**飞牛网盘媒体（`direct_link_qualities` 非空）保持 CDN 直链，不做服务端转码**；飞牛服务端转码实际由飞牛影视自身的硬件加速设置决定 CPU / 硬编。协议来自开源客户端（lumy-player 等）对飞牛 Web 端 / 官方客户端的逆向整理——飞牛官方未公开影视 API 文档。
5. **版本升至 v2.1（versionCode 2001000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.1.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.1 一条）、Emby `Version="2.1"`、Plex `X-Plex-Version: 2.1`、测试断言（135 项）与本文档。本轮未修改原生 C++，沿用 v2.0 的 `libkgdplayer_native.so`。**本轮改动仅通过 HAP 编译、本地签名与 135 项单元测试，尚未在真机验证**（飞牛服务端转码、解码信息三项、默认值迁移与 1.0 GB 磁盘缓存均需真机确认）。

**第二十三轮迭代（v2.0）重点**：

1. **修复电影封面叠加密文串**：`MediaCard.badgeText()` 不再回退显示 `item.tag`（Emby 主图 `Primary image tag`），只显示可读类别徽标（`剧集` / `季` / `单集` 等）。电影 `kindBadge()` 为空，之前把 32 位主图 tag 当徽标盖在封面上，表现为每个电影海报上的三行十六进制串；电视剧 / 动漫有类别徽标所以正常。本地视频列表（p6）的 MIME 展示不受影响。
2. **修复真机播放卡顿**：v1.9 真机日志（`KgdPlayer-log-20261229-085541.log`）显示 16 秒内仅渲染 41–43 帧（约 2.6 fps）。原生软解渲染路径原为每帧「16.5 MB 临时缓冲清零 + `sws_scale` 到临时 RGBA + 全屏 `memcpy` 到 Surface 缓冲（再 `mmap`/`munmap`）」，每帧写入 >40 MB。现改为 `sws_scale`（`SWS_FAST_BILINEAR`）**直接写入映射后的 Surface 缓冲**，黑边区域按（Surface 缓冲 fd + 布局）只在首次/布局变化时清零一次；视频帧落后音频时钟超过 120 ms 时丢帧追赶（`framesDropped` 计数），`getRenderStats()` 追加 `framesDropped=` 与 `renderMs=` 滚动平均。
3. **缩短起播等待与修复首帧接管判定**：FFmpeg 打开输入添加快速探测参数（`probesize=2000000` / `analyzeduration=1500000`），缓解真机直连 MKV `input opened` 约 8 秒、HLS 约 3 秒的起播延迟；`PlayerEngine.runNativeAttempt()` 的首帧检查由固定 `setTimeout(16000)` 改为每 **120 ms** 轮询 `getRenderStats()`，首帧上屏即刻判定应用内解码接管（原逻辑既延迟约 15 秒才显示「已接管播放」，又会让 16 秒回调与 28 秒启动看门狗赛跑——v1.9 真机日志中首批帧已在 08:50:16 上屏，却在 08:50:31 被 28 秒启动超时判失败并退回系统 AVPlayer）。
4. **诊断与文案修复**：`isHardwareVideo()` 改为按解码器描述前缀（`NVDEC 硬解` / `AVCodec 硬解`）判断，软解描述里的「硬解未生效」不再被误判为硬解（v1.9 日志中 `应用内解码已接管播放 ... surface=NVDEC 硬解（CUDA 解码后 RGBA 上屏）` 即为误判）；原生日志截断改为按 UTF-8 字符边界（`utf8TruncateBytes`），消除「已跳过」被截成乱码的问题；原生库版本串更新为 `kgd-napi-ffmpeg/2.2.0 (FFmpeg 9.0.3 + dav1d + stream cache + fast render)`。
5. **版本升至 v2.0（versionCode 2000000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`2.0.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 2.0 一条）、Emby `Version="2.0"`、Plex `X-Plex-Version: 2.0`、测试断言（130 项）与本文档。**本轮改动仅通过原生编译、HAP 编译、本地签名与 130 项单元测试，尚未在真机验证**。

**第二十二轮迭代（v1.9）重点**：

1. **新增视频本地缓存（设置 → 播放 → 缓冲/预加载）**：三种模式——**关闭**（默认）、**内存**（64 MB 环形预读窗口，播放结束即释放）、**磁盘**（预读数据写入应用缓存目录下的临时文件，播放结束自动删除）。磁盘模式提供「**磁盘缓存限制**」调节，默认 **1.0 GB**，范围 **512 MB – 2 GB**（− / + 按 512 MB 步进）。缓存由原生 `StreamCache` 实现：按 512 KiB 分块、后台预读窗口 64 MiB、槽位环形复用，磁盘临时文件创建后立即 `unlink`（进程异常退出也不残留），上限只限制单次播放使用的临时文件大小。**仅对应用内解码的 HTTP 直连渐进式流生效**；HLS 与服务端转码分片流、本地文件、`https://`（内置 FFmpeg 无 TLS）不启用缓存，设置页会说明原因。新增纯逻辑模块 `core/VideoCache.ets`（模式/上限规范化、`planVideoCache()` 判定、步进与显示格式），`Types.ets` 的 `AppSettings` 新增 `videoCacheMode` / `videoCacheLimitMB`（默认 `off` / `1024`），`PlayerEngine.configureCache()` 把计划传给 `NativePlayer.openUrl()` 新增的 `cacheMode / cacheDir / cacheLimitMB` 参数。
2. **修复真机无法解码（与本地缓存无关：v1.8 尚无本地缓存）**：分析真机日志 `KgdPlayer-log-20261229-083339.log`（271 行）：系统硬解 `OMX.kaihong.video_decoder.avc` 的 `Start` 约 5 秒后以错误 6 失败，随后落到系统通用软件解码器 `OH.Media.Codec.Decoder.Video.AVC`（同步模式不支持 → 异步回调启动成功，但从不输出任何帧，`framesDecoded=0`），3 秒首帧看门狗随即判定失败，整条路径约 15 秒；系统 AVPlayer 也全部失败。修复：`tryInitHwVideo()` 只探测通过 `OH_AVCapability_IsHardware` 校验的**真正硬件解码器**（HARDWARE 类别），不再把系统软件 AVCodec 当作硬解；硬解不可用直接走 FFmpeg 9.0.3 软解（AV1 用 dav1d）；`Start` 失败过的解码器记入进程级集合，后续会话直接跳过，消除每次约 5 秒的无效等待。
3. **修复首帧不出画面**：HLS / MPEG-TS 等首帧 PTS 非零的流在首帧解码后把播放时钟锚定到该帧 PTS（`presentVideoFrame()` 与 `pumpHwVideo()` 的 `startupFrame / firstFeed` 不受 lookahead 限制）；JS 侧首帧看门狗由 3 秒延长到 **16 秒**，给 FFmpeg 软解首帧留出足够时间。
4. **诊断增强**：`getRenderStats()` 追加 `hwActive / hwFed / hwOut / hwRendered / cache` 字段，可区分硬解是否真正生效与缓存是否启用；原生库版本串更新为 `kgd-napi-ffmpeg/2.1.0 (FFmpeg 9.0.3 + dav1d + stream cache)`；设置页「能力与边界」补充本地缓存与真正硬件解码器说明。
5. **版本升至 v1.9（versionCode 1009000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`1.9.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 1.9 一条）、Emby `Version="1.9"`、Plex `X-Plex-Version: 1.9`、测试断言（126 项）与本文档。**本轮改动仅通过原生编译、HAP 编译、本地签名与 126 项单元测试，尚未在真机验证**。

**第二十一轮迭代（v1.8）重点**：

1. **应用内软解升级 FFmpeg 9.0.3 + 内置 dav1d 1.6.0（AV1）**：重新交叉编译 FFmpeg 9.0.3（`--enable-libdav1d --enable-ffnvcodec --enable-nvdec --enable-cuvid --disable-zlib --disable-vulkan`），新增 `libdav1d` 解码器并静态链接 `libdav1d.a`（`third_party/dav1d/`，BSD）；原生解码在 AV1 时优先 `avcodec_find_decoder_by_name("libdav1d")`（FFmpeg 自带 `av1` 为参考实现，极慢），解码信息显示 `FFmpeg 软解 av1（libdav1d）`、版本串 `kgd-napi-ffmpeg/2.0.0 (FFmpeg 9.0.3 + dav1d)`。解码器清单参考 KgdDesk 等已知播放器补齐：视频 H.264 / HEVC / AV1（dav1d）/ VP8 / VP9 / MPEG-1/2/4 / VC-1 / WMV3 / ProRes / Theora / RV40 / MJPEG / H.263 / DNxHD / FFV1 / UtVideo / Huffyuv / Cinepak / MSMPEG4 / IPU（`tscc` 因禁用 zlib 未编入），音频 AAC / AC-3 / E-AC-3 / DTS / TrueHD / MLP / FLAC / ALAC / Opus / Vorbis / MP3 / WMA / APE / TTA / WavPack / Speex / AMR / PCM 等；NVDEC / CUVID（H.264 / HEVC / VP8 / VP9 / AV1 / VC-1 / MPEG-1/2/4 / MJPEG）与系统 AVCodec OH_VideoDecoder 硬解保留。
2. **Emby 服务端转码改为与浏览器一致的 PlaybackInfo 协商**：`EmbyClient.playback()` 在服务端转码模式下先 `POST /Items/{id}/PlaybackInfo`，提交与 Emby Web 一致的 `DeviceProfile`（`TranscodingProfiles`: HLS / H.264 / AAC / TS；`EnableDirectPlay:false, EnableDirectStream:false, EnableTranscoding:true`），直接使用响应 `MediaSources[]`（优先匹配 `MediaSourceId`）返回的 `TranscodingUrl` 播放，服务端按其自身「硬件加速」设置选择 NVDEC / NVENC 或 CPU 转码；协商失败才回退本地拼接的 `master.m3u8`。
3. **飞牛影视改回飞牛自有 /v/api 协议（撤回 Jellyfin 兼容层接入）**：v1.7 的 8005 端口 Jellyfin 兼容层能登录但读不到飞牛影视媒体库（官方帮助中心仅说明 Infuse / VidHub 这样接），飞牛开放平台也没有公开影视 API 文档；因此 `FnosClient` 按其 Web 端 / 官方播放器协议重写：统一 `{code,msg,data}` 响应、`Authx` 签名（`md5(apiKey_path_nonce_ts_md5(payload)_apiSecret)`）、`Authorization` + `Cookie: Trim-MC-token`、`x-trim-client: web` / `x-trim-client-version: 616`；登录 `POST /v/api/v1/login`（失败回退 `POST /v/api/v2/user/loginByPassword`，密码 sha256）；媒体库 `GET /v/api/v1/mediadb/list`、条目 `POST /v/api/v1/item/list`（`tags.type` 显式枚举 `Movie/TV/Directory/Video/LiveChannel`）、继续观看 `GET /v/api/v1/play/list`、搜索 `GET /v/api/v1/search/list`、季 / 集 `season/list` / `episode/list`、播放 `POST /v/api/v1/play/info` + `POST /v/api/v1/stream`、本地原画直连 `GET /v/api/v1/media/range/{media_guid}`（支持 Range）、网盘直连 `POST /v/api/v1/play/play`、进度 `POST /v/api/v1/play/record`、图片 `sys/img`（`SourceRegistry` 注入鉴权头）。地址填 `http://NAS:5666` 或 `http://NAS:8005` 均可并自动尝试另一端口。**飞牛官方未公开影视 API 文档**，协议依据飞牛 Web 端 / 官方客户端协议的开源实现分析整理。
4. **播放稳健性**：OHAudio 音频渲染器初始化失败不再以 `fail(5400105)` 中止整个播放会话，改为 `hasAudio_=false` 仅视频播放（帧节奏由系统时钟驱动）；音频解码同样经 `findSoftDecoderFor()`（AV1 使用 libdav1d）；`recomputeDecoderInfoLocked()` 在软解名与编码名不同时附加括号说明。
5. **版本升至 v1.8（versionCode 1008000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`1.8.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 1.8 一条）、Emby `Version="1.8"`、Plex `X-Plex-Version: 1.8`、测试断言（120 项）与本文档。**本轮改动仅通过原生编译、HAP 编译、本地签名与 120 项单元测试，尚未在真机验证**。

**第二十轮迭代（v1.7）重点**：

1. **修复 v1.6「视频仍无法播放」的根因——原生模块加载失败**：实机日志显示 `requireNapi 未找到应用内原生模块 kgdplayer_native`。原因是 v1.6 重新交叉编译 FFmpeg 时 configure 自动启用了 zlib（`CONFIG_ZLIB=1`），`libavformat/http.o` 等目标引用了 `inflate` / `uncompress` / `zlibCompileFlags`，而 `tools/build_native_player.sh` 未链接 `-lz`，`.so` 因 `BIND_NOW` 无法解析符号而加载失败，导致应用内解码整体不可用、全部播放退回系统 AVPlayer 并失败。现已用 `--disable-zlib` 重新编译 FFmpeg 7.1.1（仍启用 `--enable-ffnvcodec --enable-nvdec --enable-cuvid --disable-vulkan`，保留 10 个 `*_nvdec_hwaccel` 与 `*_cuvid` 解码器），替换静态库并重编 `libkgdplayer_native.so`：新模块的未定义符号相对 v1.5 仅新增 `dlopen` / `dlsym` / `dlclose`（OpenHarmony libc 已导出），不再有任何 zlib 引用，`NEEDED` 仍只包含 NAPI / hilog / native_window / ohaudio / AVCodec 与 libc。
2. **本地解码按本机能力自动选择，服务端转码由 Emby 服务器执行**：应用内解码顺序为 **NVDEC（NVIDIA CUDA，设备有 NVIDIA 显卡与驱动时）→ 系统 AVCodec 硬解（`OH_VideoDecoder`）→ FFmpeg 7.1.1 软解**，即自动优先本机可用硬解，本机不支持或失败时回退软解（`DecodeMode`、`PlayerEngine`、设置页与诊断面板文案同步为「按本机能力自动选硬解」）。选择 Emby「服务端转码」时，客户端只请求 H.264 / AAC 的 HLS 并强制重新编码，实际转码与硬件加速（如服务端 NVDEC 解码 + NVENC 编码）由 Emby 服务器按其自身「硬件加速」设置自动选择，客户端无法也不应指定服务端解码器；转码徽标与日志改为「服务端转码 · H.264 / AAC · <画质>」并注明由服务器执行、服务端硬解/硬编由 Emby 自身设置决定。
3. **飞牛影视改用飞牛官方接入方式（Jellyfin 兼容接口，端口 8005）**：按飞牛帮助中心「Apple TV 上如何通过 Infuse / VidHub 使用飞牛影视」的说明，第三方播放器把飞牛影视作为「其他 Jellyfin」连接，端口 **8005**。`FnosClient` 重写为复用 `EmbyClient`（非 Jellyfin 类型发送 `X-Emby-Authorization` 请求头，条目查询带 `ParentId`）：`normalizeFnosBaseUrl()` 默认端口改为 http→8005 / https→8006，`fnosCandidateBaseUrls()` 依次探测 `http://host:8005 → 同端口换协议 → http://host:5666 → https://host:5667 → 8000 → 8001 → 80/443`；登录逐地址探测（短超时 4 s / 15 s），账号密码被拒立即停止并提示；全局搜索不支持时回退为逐媒体库带 `ParentId` 拉取后本地过滤；首页「最近更新」为空时用媒体库预览补齐；播放固定使用原画直连（`/Videos/{id}/stream?static=true`），不请求服务端转码。移除 v1.6 自建的 6 种登录变体、Authx 签名补签、手动重定向重签与 v1/v2 前缀切换逻辑（这些是猜测性的非官方协议细节）。日志按候选输出「协议 + 端口号」（不含主机名/IP），便于继续定位连接问题。
4. **移除「飞牛 Emby Bridge」媒体源入口**（与 Emby 重复）：`SourceKinds.FNBRIDGE` 与预设已删除，媒体源列表由 9 种改为 8 种；旧配置中 kind 为 `fnbridge` 的源会按默认 Emby 方式继续工作。来源说明、关于页与文档同步。
5. **「优先请求 HDR 输出」默认关闭**：`createDefaultSettings().preferHdr` 与 `PlayerEngine.preferHdr` 改为 `false`；新增 `hdrDefaultOff` 迁移标记，旧版本保存的设置（无此标记）升级后一次性迁移为关闭，之后用户在设置中的手动选择会保持。
6. **版本升至 v1.7（versionCode 1007000）**：同步 `AppScope/app.json5`、`entry/oh-package.json5`（`1.7.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 1.7 一条）、Emby `Version="1.7"`、Plex `X-Plex-Version: 1.7`、测试断言（117 项）与本文档。**本轮改动仅通过原生编译、HAP 编译、本地签名与 117 项单元测试，尚未在真机验证**。

**第十九轮迭代（v1.6）重点**：

1. **内置解码器能力说明 + NVDEC（NVIDIA CUDA）硬解优先**：内置解码器由此前两项升级为三项——NVDEC（FFmpeg 7.1.1 重新交叉编译启用 `--enable-ffnvcodec --enable-nvdec --enable-cuvid`，含 `h264_nvdec / hevc_nvdec / vp9_nvdec / av1_nvdec / mpeg2_nvdec / mpeg4_nvdec / vc1_nvdec / vp8_nvdec / mpeg1_nvdec / mjpeg_nvdec` 硬件加速与对应 cuvid 解码器）、系统 AVCodec 硬解（`OH_VideoDecoder`，Surface 直出）、FFmpeg 7.1.1 软解。`openDecoders()` 的视频解码顺序改为 **NVDEC → 系统 AVCodec → FFmpeg 软解**；`tryInitNvdec()` 用 `av_hwdevice_ctx_create(AV_HWDEVICE_TYPE_CUDA)` 创建设备、`avcodec_get_hw_config` 确认编码支持 CUDA 后以 `hw_device_ctx` 打开解码器；NVDEC 输出 `AV_PIX_FMT_CUDA` 显存帧，在 `presentVideoFrame()` 经 `av_hwframe_transfer_data` 复制回系统内存帧（NV12/P010）再走原有 `sws_scale` → RGBA → Surface 上屏；解码信息显示「NVDEC 硬解 <编码> · <解码器> + NVDEC/CUDA」，`probeHwDecodersText()` 新增 NVDEC 一行（dlopen 检查 `libcuda.so` / `libnvcuvid.so` 并实际创建 CUDA 设备）；NVDEC 仅在设备具备 NVIDIA 显卡与驱动时生效，否则自动记录原因并回退系统 AVCodec / FFmpeg 软解。**所有解码路径仍然不依赖系统 AVPlayer**，服务端转码 / 直连流在应用内即可解码。
2. **飞牛影视接口兼容重写**：`normalizeFnosBaseUrl()` 只保留 `协议://主机:端口`（丢弃 `/v`、`/v/login` 等路径），未写端口 http→5666 / https→5667；候选地址顺序 `primary → 同端口换协议 → 5666 → 8005（飞牛影视常用）→ 5667 → 8000 → 8006 → 8001 → 80 → 443`。`FnosClient` 登录支持 6 种变体：`/v/api/v1/login`（明文）、`/v/api/v2/user/loginByPassword`（sha256）、`/v/api/v1/user/loginByPassword`（md5）及三者带 body `nonce` 的变体；`fnRequest()` 用 `noRedirect` 手动处理 301/302/303/307/308 重定向（重写 base+path 后重新计算 Authx 签名，最多 3 次）；HTTP 401/403 或 API code -2/403 自动重新登录；业务接口 404/405/501 自动在 `/v/api/v1` 与 `/v/api/v2` 前缀间切换重试；code 5000（签名校验失败）自动重试并追加 body nonce；接口返回 HTML 网页时提示端口不是影视 API；`Http.ets` 新增 `noRedirect` 与响应头 `location / contentType` 解析。保存媒体源时写回实际登录成功的地址。
3. **设置页「能力与边界」精简**：删除 17 条冗长介绍，改为解码、画面与音效、格式、其它、本地签名验证边界 5 条要点；`tools/ui_parts/p7.txt` 与 `Index.ets` 同步重新拼接。
4. **版本升至 v1.6（versionCode 1006000）**：`AppScope/app.json5`、`entry/oh-package.json5`（`1.6.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（仅保留 1.6 一条）、Emby `Version="1.6"`、Plex `X-Plex-Version: 1.6`、测试断言（116 项）与本文档同步。**本轮改动仅通过原生编译、HAP 编译、本地签名与 116 项单元测试，尚未在真机验证**。

**第十八轮迭代（v1.5）重点**：

1. **修复「仍然播放不了」：自动模式改回始终优先应用内解码**：实机日志 `KgdPlayer-log-20261228-172430.log` 显示，v1.4 把服务端转码 HLS 优先交给系统 AVPlayer 后，本机系统 AVPlayer 对这类 HLS 完全不可用（url 模式 3 秒进入 `error` 且无错误详情、media 模式 16 秒 `prepare` 超时、HDR 尝试卡住），应用内解码兜底根本来不及执行。现在 `preferSystemForRequest()` 仅在显式选择「系统解码器优先」时才走系统 AVPlayer 优先，「自动（按流选择）」对直连 / 本地 / 服务端转码 HLS 一律先走应用内解码（AVCodec 硬解优先，失败自动回退 FFmpeg 软解），系统 AVPlayer 仅作为应用内解码失败后的兜底；系统尝试超时同步缩短（`SOURCE_TIMEOUT_MS` 8s → 6s、`PREPARE_TIMEOUT_MS` 16s → 10s、`SURFACE_TIMEOUT_MS` 8s → 6s），失败后更快落到下一条路径。
2. **修复应用内软解上屏（防黑屏 / 花屏）**：按官方 NativeWindow 规范重写 `blitToWindow()`——`OH_NativeWindow_NativeWindowRequestBuffer` 返回的 release fence 先 `poll(POLLIN)` 等待（300ms 超时即 `AbortBuffer`）、`SET_USAGE` 显式声明 `NATIVEBUFFER_USAGE_CPU_READ | NATIVEBUFFER_USAGE_CPU_WRITE`、`mmap(h->virAddr/h->fd)` 写入后 `munmap`、`FlushBuffer` 的 acquireFenceFd 改为 `-1`（不再把 release fence 原样传回）；每步失败都有 `AbortBuffer`、计数与日志，连续失败 300 次自动报出明确错误；同时修正 `ensureWindow()` 中错误的窗口类型名 `OH_NativeWindow` → `OHNativeWindow`。
3. **原生日志接入导出日志 + 渲染统计增强**：新增原生环形日志缓冲（`kdLogWrite` / `kdDrainLogs`，最多 400 行）与 NAPI `drainLogs()`，`NativePlayer.poll()` 每 80ms 把 FFmpeg 打开结果、解码器选择、窗口创建、缓冲句柄、fence 等待、FlushBuffer 等原生日志写入应用内日志（导出脱敏日志可直接看到）；`getRenderStats()` 扩展为 `windowReady / framesRendered / framesDecoded / blitFails / lastBlitRet / winCreateFails / flushOk / buf=<宽x高/stride/格式/大小>`，首次 FlushBuffer 成功写日志「first frame flushed to surface」。
4. **修复飞牛影视无法连接**：`normalizeFnosBaseUrl()` 未写端口时自动补 fnOS 默认端口（`http → 5666`，`https → 5667`）；新增 `fnosCandidateBaseUrls()` 生成候选地址，`FnosClient.authenticate()` 在连接失败（如 HTTP 2300007）时自动依次探测同端口 http/https 互换、5666 / 5667、8000 / 8001、8005 / 8006、80 / 443，任一登录成功即把可用地址写回媒体源配置并持久化；登录顺序改为 **优先 `/v/api/v1/login`（明文密码）**、失败再回退 `/v/api/v2/user/loginByPassword`（sha256）；`Http.ets` 新增 `insecureTls`（`remoteValidation: 'skip'`）用于飞牛自签 https 证书，`HttpError` 保留原始错误码供区分「网络不可达」与「服务器拒绝登录」；全部失败时给出实际尝试的地址数量与最后一次原因，设置页提示同步更新。
5. **更新日志只保留最近一次**：`ReleaseNotes.ets` 的 `RELEASE_NOTES` 精简为仅 1 条（当前版本 v1.5），历史版本记录已移除，`findReleaseNote()` 查询旧版本返回 `null`。
6. **版本升至 v1.5（versionCode 1005000）**：`AppScope/app.json5`、`entry/oh-package.json5`（`1.5.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`、Emby `Version="1.5"`、Plex `X-Plex-Version: 1.5`、测试断言与本文档同步。**本轮改动仅通过原生编译、HAP 编译、本地签名与 115 项单元测试，尚未在真机验证**。

**第十七轮迭代（v1.4）重点**：

1. **服务端转码（服务端解码）改走系统 AVPlayer 优先**：实机日志 `KgdPlayer-log-20261228-165434.log` 显示选择服务端转码后仍固定先跑应用内解码，`OH.Media.Codec.Decoder.Video.AVC` 在同步 `QueryInputBuffer` 返回 `2`（`AV_ERR_OPERATE_NOT_PERMIT`），随后 FFmpeg 软解接管，系统 AVPlayer 路径始终未执行。现在「自动」模式按流选择：服务端转码 HLS 优先交给系统 AVPlayer（与浏览器打开 Emby 网页一致），失败再回退应用内解码；直连与本地文件仍优先应用内解码。
2. **AVCodec 异步回调模式与首帧看门狗**：原生 `tryInitHwVideo()` 增加 `OH_VideoDecoder_RegisterCallback` / `OH_AVCodecCallback` 异步回调支持（同步 → 异步两轮候选探测），新增 `getRenderStats()` 导出 `windowReady / framesRendered / blitFails / winCreateFails`；应用内解码启动后 3 秒内零帧渲染即判失败并改用系统 AVPlayer，避免「显示已接管播放但黑屏」。「视频画面」显示真实渲染帧数，不再固定写成「AVCodec 硬解 Surface 输出」。
3. **解码信息面板精简 + 飞牛影视连接修复**：删除首页推荐、列表分页、悬浮窗、音乐 EQ 等与解码无关的行；飞牛影视地址自动剥离末尾 `/v`（避免 `/v/v/api/...`），补齐 `x-trim-client` / `x-trim-client-version` 头，登录增加 `/v/api/v1/login` 回退，并修正 HTTP 错误码文案（DNS 失败 / 无法连接 / 超时）。
4. **版本升至 v1.4（versionCode 1004000）**：`AppScope/app.json5`、`entry/oh-package.json5`（`1.4.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（新增 1.4 条目）、Emby `Version="1.4"`、Plex `X-Plex-Version: 1.4`、测试断言与本文档同步。**本轮改动仅通过原生编译、HAP 编译、本地签名与 114 项单元测试，尚未在真机验证**。

**第十六轮迭代（v1.3）重点**：

1. **修复系统 AVCodec 硬解「Start 失败（6 / AV_ERR_UNKNOWN）」**：两份实机脱敏日志（`KgdPlayer-log-20261228-154721.log`、`KgdPlayer-log-20261228-160138.log`）显示直连 HEVC 与服务端转码 H.264 每次都在 `OH_VideoDecoder_Start()` 返回 `6`（`AV_ERR_UNKNOWN`）后退回 FFmpeg 软解。现在 `tryInitHwVideo()` 不再只试单个 `HARDWARE` 组件，而是按 `HARDWARE → 系统推荐 → SOFTWARE` 依次收集候选解码器（去重），Configure 时补齐 AVCC/HVCC 的 `OH_MD_KEY_CODEC_CONFIG`（SPS/PPS），对每个候选完整执行 `Configure / SetSurface / Prepare / Start / QueryInputBuffer` 并记录失败原因，任一候选可用即接管；全部失败才回退 FFmpeg 软解，并在「硬解未生效（…）」中列出各候选失败原因。
2. **新增「解码器选择」设置（AppSettings.decodeMode）**：`auto`（自动 / 应用内优先，默认）、`system`（系统解码器优先：系统 AVPlayer 先试、应用内解码兜底，适合服务端已转码为 H.264 / AAC 的 HLS）、`soft`（应用内软解优先：跳过系统 AVCodec 探测，适合无可用硬解的 x86 桌面、起播更快）。`PlayerEngine.start()` 按该设置调整尝试顺序，原生模块通过 `disableHw` 参数跳过硬解探测；设置页、诊断信息面板与启动日志同步显示当前选择。
3. **版本升至 v1.3（versionCode 1003000）**：`AppScope/app.json5`、`entry/oh-package.json5`（`1.3.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（新增 1.3 条目）、Emby `Version="1.3"`、Plex `X-Plex-Version: 1.3`、测试断言与本文档同步。**本轮改动仅通过原生编译、HAP 编译、本地签名与 113 项单元测试，尚未在真机验证**。

**第十五轮迭代（v1.2）重点**：

1. **视频播放接入系统 AVCodec 硬件解码**：应用内原生模块（`kgd_player_native.cpp`）新增 `OH_VideoDecoder` 硬解路径——`OH_AVCodec_GetCapabilityByCategory(mime, false, HARDWARE)` 选硬解器，`OH_VideoDecoder_CreateByName` → `Configure`（`WIDTH/HEIGHT/PIXEL_FORMAT=SURFACE_FORMAT/FRAME_RATE`）→ `SetSurface`（直连 XComponent Surface）→ `Prepare/Start`；FFmpeg 只做解复用、AVCC→Annex-B 码流转换（BSF `h264_mp4toannexb` / `hevc_mp4toannexb`）与音频解码 / OHAudio / 5 段 EQ。支持 H.264 / H.265(HEVC) / MPEG-4 / MPEG-2 / VP8 / VP9 / AV1（以设备系统硬解器为准）。解码信息面板「解码引擎 / 解码尝试 / 视频画面」如实显示 `AVCodec 硬解 H.264 · <硬件解码器名>` 或「FFmpeg 软解 <codec>（硬解未生效：原因）」，并新增「系统硬解能力」探测行（`nativeHwProbe()`）。**硬解不可用或失败时自动回退**：初始化失败 / 首帧 8 秒无输出 / EOS 6 秒未排空 → 销毁硬解、打开 FFmpeg 软解并 `doSeek(当前位置)` 续播（丢弃旧帧），用户无感知。
2. **画面比例四模式，默认「原始等比例」**：新增 `core/VideoAspect.ets`（`VIDEO_ASPECT_IDS = original / fill / tile / stretch`、`computeAspectLayout` 与原生 `aspectLayoutFor` 同构）：`original` 原始等比例（默认，完整显示原本画面比例、不足留黑边）、`fill` 铺满（等比放大铺满并裁切超界）、`tile` 平铺（1:1 原始像素居中，不缩放）、`stretch` 拉伸（非等比拉满）。FFmpeg 软解 RGBA 路径按布局缩放 / 裁切写入 Surface；AVCodec 硬解路径用 `OH_NativeWindow_NativeWindowSetScalingModeV2`（`SCALE_FIT_V2 / SCALE_CROP_V2 / NO_SCALE_CROP_V2 / SCALE_TO_WINDOW_V2`）；系统 AVPlayer 路径 best-effort 应用 `SetScalingModeV2`。设置持久化 `AppSettings.videoAspect`（旧版本缺省 `original`）；播放器底栏新增「比例 <简称>」按钮与「画面比例」面板，设置页新增「视频画面比例」卡片，切换立即生效并自动保存。
3. **版本升至 v1.2（versionCode 1002000）**：`AppScope/app.json5`（`versionName 1.2` / `versionCode 1002000`）、`entry/oh-package.json5`（`1.2.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（新增 1.2 条目）、Emby `Version="1.2"`、Plex `X-Plex-Version: 1.2`；解码信息面板新增「画面比例」行，关于页与设置页回退链说明改为「应用内解码（AVCodec 硬解优先，失败回退 FFmpeg 软解）→ 系统 AVPlayer → 服务端转码」。**本轮改动仅通过编译、签名与 109 项单元测试，尚未在真机验证**。

**第十四轮迭代（v1.1）重点**：

1. **修复「全部艺人」部分艺人封面不显示**：日志 `KgdPlayer-log-20261228-142304.log` 显示 `getArtists` 返回 507 位艺人，每页 20 位只发出 14–20 个 `getCoverArt` 请求——部分艺人在 Navidrome 里既无 `coverArt` 也无 `artistImageUrl`，上一版仅拼接这两种字段，因此这些艺人仍只显示占位首字。本次为 `MediaClient` 新增 `fillArtistCovers(items)`：Navidrome 实现对**当前页**缺封面的艺人调用 `getArtist`，以首张专辑封面（`parseSubsonicArtistCover`）作回退，每批并发 4 个请求；Emby / Plex / 飞牛返回原列表不变。界面在打开「全部艺人」与翻页时调用 `fillVisibleArtistCovers()` 补齐并写回 `pageItems`，列表 `ForEach` key 纳入封面长度以触发刷新；日志记录「艺人封面补齐：第 X 页 N 项（专辑封面回退）」。
2. **版本号升至 v1.1（versionCode 1001000）**：`AppScope/app.json5`（`versionName 1.1` / `versionCode 1001000`）、`entry/oh-package.json5`（`1.1.0`）、`tools/sign_kgdplayer.sh`、`ReleaseNotes.ets`（新增 1.1 条目）、Emby `Version="1.1"`、Plex `X-Plex-Version: 1.1`。**本轮改动仅通过编译与 100 项单元测试，尚未在真机验证**。

**第十三轮迭代（v1.0.11）重点**：

1. **影视库主页改版**：左侧导航「影视库」入口（`nav === 'libraries'` 且无面包屑时）不再只有媒体库卡片网格，而是与首页共用同一套新版布局：底层随机**背景墙**（每 30 分钟随机切换）、**为你推荐** Hero 轮播（影视库主页同样自动 9 秒切换）、**继续观看**（最近观看记录）、**媒体库**网格（带「＋ 添加媒体源」）、**最近更新**海报横排、**各影视库最新内容**推荐栏。共享区块抽取为 `buildHeroSection / buildResumeSection / buildLatestSection / buildShelvesSection`（`p4`），首页与影视库主页共同调用；进入具体媒体库 / 分类后仍显示原有的返回、面包屑与列表视图。
2. **音乐「全部歌曲 / 全部艺人」改为分页浏览**：歌曲与艺人列表**每页显示 20 项**，页面底部新增翻页条「‹ 上一页 · 第 X / Y 页 · 下一页 › · 共 N 项 · 每页 20 项」，点击切换页面并滚动列表（歌曲行号按全局序号连续编号，播放队列仍为完整列表）；翻页写入 `Music` 日志（「翻页：第 X/Y 页（起–止 / 总数）」），调试面板「列表分页」行显示当前页码与每页条数。其他列表（影视海报 / 剧集）仍保持 60 项一批的「加载更多」。
3. **Emby / Navidrome 单源歌曲上限提高到 5000 首**：`EmbyClient.allSongs` 与 `NavidromeClient.allSongs` 每页 500 首、最多 10 页（5000 首）停止翻页；「全部歌曲」聚合不再在 600 首处截断，多个源合计上限为各源 5000 首之和。新增常量 `MUSIC_PAGE_SIZE = 20`、`ALL_SONGS_SOURCE_MAX = 5000` 与分页纯函数 `pageCount / clampPage / pageSlice / pageOffset`（`core/HomeModel.ets`）。
4. **修复音乐「全部艺人」封面不显示**：Navidrome 的 `parseSubsonicArtist` 之前把裸 `coverArt` ID（如 `ar-xxxx`）直接当 `poster` 返回，没有像专辑 / 歌曲那样拼成 `getCoverArt` 完整地址，导致「全部艺人」列表里所有封面请求都失败、只显示占位首字。现在改为 `subsonicCoverUrl(base, coverArt, authQuery, 500)`（带鉴权参数的 `/rest/getCoverArt?id=…&size=500`），缺少 `coverArt` 时回退到 `artistImageUrl`（仅 http/https）；`parseSubsonicArtists`、`parseSubsonicSearch` 与 `NavidromeClient.children` 均传入 `base` / `authQuery`，搜索结果里的艺人也一并修复。
5. 版本升级为 `1.0.11`（versionCode `1000011`），Emby `Version="1.0.11"`、Plex `X-Plex-Version: 1.0.11`，更新日志与关于页同步新增 1.0.11 条目。**本轮改动仅通过编译与 98 项单元测试，尚未在真机验证**。

**第十二轮迭代（v1.0.10）重点**：

1. **影视库首页改版**：首页（`nav === 'home'`）重做为「背景墙 + 为你推荐 + 继续观看 + 我的媒体 + 最近更新 + 各影视库推荐栏 + 音乐最近添加」，整体参数与两张参考截图一致（Hero 大图轮播、海报横排、16:9 继续观看卡片、分类横排）：
   - **背景墙**：从所有影视库可用条目（`preview()` 拉取的各库最新条目 + 最近更新 + 继续观看）中挑出带封面/背景图的视频条目组成候选池，随机选一张铺满首页底层（`opacity 0.62` + 三段深色渐变遮罩保证文字可读）；**每 30 分钟（`HOME_WALL_ROTATE_MS = 30 * 60 * 1000`）随机切换一张**，且不会连续两次显示同一张（`nextWallIndex` 遇相同则 +1 回绕）；池中不足 2 张时保持当前图；切换写入 `Home` 日志「背景墙切换：…」。
   - **为你推荐（Hero）**：从候选池按「评分 + 有背景图 + 有简介」打分取前 6 项（`pickHeroItems`），9 秒自动轮播（`HOME_HERO_ROTATE_MS`）、可点底部圆点手动切换；展示「为你推荐」徽章、来源名、`x / N` 序号、评分、标题、简介、「▶ 播放」「详情」按钮。
   - **继续观看**：16:9 横版卡片（`ResumeCard`），显示进度条、已看百分比、剩余时长、集名/来源；点击直接续播。
   - **最近更新**：横向海报行（`HomePosterCard`，2:3 海报、评分角标、年份/评分副标题），最多 16 项，右侧「查看全部 ›」跳转影视库。
   - **各影视库推荐栏**：对每个已连接视频媒体库调用新增的 `preview(lib, HOME_SHELF_LIMIT)` 拉取该库最新加入的条目（Emby `/Users/{uid}/Items` 按 `DateCreated` 倒序、Plex `sort=addedAt:desc` + `X-Plex-Container-Size`、飞牛 `item/list`、Navidrome 返回空），展示每个库的标题、条目数、横向海报行与「查看全部 ›」（进入该库）；最多 4 个库、每栏最多 12 项（`HOME_SHELF_MAX_LIBS` / `HOME_SHELF_LIMIT`），单库失败只记录 warn 不影响其他栏。
   - 纯逻辑集中在 `core/HomeModel.ets`（候选池 `homePool`、Hero 选择 `pickHeroItems`、背景墙切换 `nextWallIndex`、分栏过滤 `shelfRowItems`、分页窗口等），由 `tests/spec/home.test.js` 覆盖。
2. **修复音乐「全部艺人 / 全部歌曲」闪退**：v1.0.10 真机日志 `KgdPlayer-log-20261228-120213.log` 只有启动、连接、首页请求与最后一批 `getCoverArt`，随后直接跳到「导出脱敏日志」，**没有任何崩溃堆栈**（内存环形日志在原生崩溃时来不及落盘）。代码审计显示：旧实现进入「全部歌曲 / 全部艺人」后在同一个 `ForEach` 里一次性挂载全部条目，每行一个 `RemoteImage`，数百个远程图片请求（`getCoverArt` 等）在挂载瞬间并发发起并各自解码 `PixelMap`，同时创建数百个组件节点，内存与渲染压力叠加导致原生层闪退。修复：
   - **列表分页挂载**：新增 `PAGE_STEP = 60` 与 `initialPageVisible / nextPageVisible / visibleWindow / moreRemaining`，页面只挂载前 60 项，底部显示「加载更多（还有 N 项）」（`loadMorePageItems()` 每次追加 60 项），全部 6 处列表 `ForEach` 改为 `visiblePageItems()`；
   - **远程图片并发限流**：`RemoteImage` 全局并发上限 `MAX_ACTIVE_LOADS = 4`（FIFO 队列 `loadWaiters`，槽位释放后交给下一个等待者；请求拿槽后再次检查 `loadToken` 与缓存，过时请求直接跳过）；
   - **单源歌曲上限**：Emby / Navidrome 的 `allSongs` 每源最多 600 首，避免一次拉取无上限；
   - **可观测性**：新增 `Music` / `Browse` 日志（「全部歌曲：开始从 N 个源加载」「全部歌曲：共 N 首」「打开「…」：N 项」「分页加载：显示 X/Y 项」），调试面板新增「首页推荐」「列表分页」两行。
3. 版本升级为 `1.0.10`（versionCode `1000010`），Emby `Version="1.0.10"`、Plex `X-Plex-Version: 1.0.10`，更新日志与关于页同步新增 1.0.10 条目。**本轮改动仅通过编译与 95 项单元测试，尚未在真机验证**（详见 `docs/TESTING.md`）。

**第十一轮修复（v1.0.9）重点**：

1. **KaihongOS 不支持异形悬浮窗，改为「直角铺满」自动兜底**：v1.0.8 真机日志（`KgdPlayer-log-20261225-164700.log`）显示 `setWindowMask` / `setWindowShadowRadius(0)` / `setWindowShadowEnabled(false)` 全部返回 `801`（当前设备不支持全局悬浮窗）；该设备的窗口服务仍会在整个矩形悬浮窗表面上绘制一层浅色底板，圆角卡片四角透明处漏出这层矩形底板，所以四角仍有「框」。v1.0.9 在 `applyRoundedWindowMask()` 失败后把宿主标记为 **rectMode**，两页悬浮窗（`DesktopLyrics` / `FloatBar`）收到快照里的 `squareCorners=true` 后把卡片圆角设为 `0` 并铺满整个窗口（卡片本来已是 `100% × 100%`），完全遮住系统浅色底板，四角不再出现任何外框、方块或缝隙；同时尝试 `setWindowCornerRadius(0)` 避免被系统二次裁切，并跳过无效的阴影/圆角设置。支持异形窗口的设备仍保留圆角异形掩码方案，不受影响。
2. **诊断**：掩码失败日志追加「设备不支持异形窗口，切换为直角铺满模式（卡片铺满整个窗口以遮住系统浅色底板）」，快照 JSON 新增 `squareCorners` 字段便于核对；`Float` 日志仍记录窗口 rect/请求尺寸、圆角与系统错误码。
3. 版本升级为 `1.0.9`（versionCode `1000009`），Emby `Version="1.0.9"`、Plex `X-Plex-Version: 1.0.9`。

**第十轮修复（v1.0.8）重点**：

1. **悬浮窗四角投影彻底消除（圆角异形窗口掩码）**：v1.0.7 虽然已对悬浮窗调用 `win.setWindowMask(...)`，但传入的是全 1 的**矩形**掩码，KaihongOS 仍按普通悬浮窗绘制系统投影，因此桌面歌词与悬浮小条卡片外四个角仍能看到浅色矩形投影（亮色壁纸下最明显）。按系统「控制窗口外观」文档：设置**异形窗口**掩码（含 0 像素）后窗口阴影会被禁用、系统圆角归零。v1.0.8 改为 `buildRoundedMask()` 生成与页面卡片圆角完全一致的圆角掩码——四角圆弧外像素为 `0`（透明且不接收触摸），其余为 `1`，并用 2×2 子采样平滑弧线边沿；`applyRoundedWindowMask()` 在每次显示后按窗口实际 `rect` 尺寸（不符时按请求尺寸重试）调用 `win.setWindowMask()`，窗口背景保持全透明并补 `setWindowShadowRadius(0)` 加固，**成功后不再调用 `setWindowCornerRadius()`**（避免系统圆角/投影被重新打开）。仅当掩码应用失败时才回退旧方案。系统没有「把投影颜色/透明度直接调成全透明」的公开接口，异形窗口掩码是让系统不再绘制矩形投影的官方方式。
2. **诊断**：成功日志记录掩码实际尺寸、圆角像素、请求尺寸与掩码后的系统圆角（应为 0）；失败日志记录 `rect` 尺寸、请求尺寸、圆角像素与错误码/原因。仍保留 `setWindowShadowEnabled(false)` 尝试（仅主窗口有效，悬浮窗被拒时记 info）。
3. 版本升级为 `1.0.8`（versionCode `1000008`），Emby `Version="1.0.8"`、Plex `X-Plex-Version: 1.0.8`。

**第九轮修复（v1.0.7）重点**：

1. **桌面歌词与悬浮小条彻底去外框（含四角框）**：v1.0.6 真机截图中歌词卡片外仍有一圈系统窗口投影形成的矩形外框、四角可见方形框（桌面背景越亮越明显）；KaihongOS 桌面（API 23）上 `setWindowShadowRadius(0)` 未真正关闭投影。v1.0.7 在每次显示悬浮窗后额外调用 `win.setWindowMask(...)`，传入与窗口像素尺寸完全一致的全不透明掩码（1）——系统文档说明设置窗口掩码后窗口阴影将被禁用、系统圆角归零——窗口可见轮廓完全由页面卡片自身的圆角绘制，投影外框与四角框消失；同时保留 `setWindowShadowRadius(0)`、`setWindowCornerRadius()` 与 `setWindowShadowEnabled(false)` 尝试，掩码应用失败才回退原方案；相关成功/失败均写入 `Float` 日志以便真机定位。
2. **最小化播放器时最小化整个应用主窗口**：音乐播放器点「最小化」时，先显示系统悬浮小条，成功后再延迟 120 ms 调用主窗口 `minimize()`，桌面只保留置顶悬浮小条（以及开启的桌面歌词），不再展示主窗口；点小条「展开」/「关闭」或从任务栏恢复主窗口时，先销毁悬浮小条再 `restore()` 恢复主窗口（失败回退 `showWindow()`）。所有调用用令牌 + 状态检查防止竞态，并避免在悬浮窗触摸回调中同步驱动主窗口；若系统悬浮条创建失败降级为应用内小条，则不最小化主窗口，避免界面完全不可见。
3. 调试信息「悬浮窗」行新增「主窗口 已最小化（仅悬浮窗）/ 正常显示」；版本升级为 `1.0.7`（versionCode `1000007`），Emby `Version="1.0.7"`、Plex `X-Plex-Version: 1.0.7`。

**第八轮修复（v1.0.6）重点**：

1. **修复切换播放方式 / 重播后应用内软解取不到视频画面**。1.0.5 真机日志（`KgdPlayer-log-20261225-154929.log`）显示原生包已加载（`应用内软件解码器已加载：kgd-napi-ffmpeg/1.0.4`），Emby 直连的 H.264 + AAC 流可正常启动应用内软解（`应用内软解开始播放`）；但手动切到**服务端转码/硬解**（HLS）或再次播放时不再出现 `应用内软解已绑定视频画面 Surface`，新会话因 `surfaceId_` 为空，约 600 帧后报 `5400105 应用内软解未取得视频画面 Surface（XComponent 未就绪）`——也就是「服务端解码」看似没生效。根因是 `p3` 的 `onSurfaceReady` 按 `attachedSurfaceId` 去重后不再回调引擎，而每次 `PlayerEngine.start()` 都会新建原生会话，旧会话的 Surface 不会自动继承。现在 `runNativeAttempt()` 在启动新原生会话前把引擎缓存的 `surfaceId / surfacePxW / surfacePxH` 重新绑定到该会话（`NativePlayer.start()` 内部立即 `setSurface`），直连 ↔ 服务端转码、停止重播、失败重试都会带上画面。
2. **诊断增强**：原生 `setSurface` 兼容 `0x` 前缀与前后空白；`getInfo()` 新增 `sidRaw / sid`（以及原有 `winReady / frames`），界面绑定日志带 `surfaceId`，下轮日志可直接确认 Surface ID 是否传到原生层。
3. 版本升级为 `1.0.6`（versionCode `1000006`），Emby `Version="1.0.6"`、Plex `X-Plex-Version: 1.0.6`。

**第七轮修复（v1.0.5）重点**：

1. **修复应用内 FFmpeg 软解模块在真机上未加载**。1.0.4 真机日志（`KgdPlayer-log-20261225-153705.log`）显示所有播放仍记录「应用内软解不可用：requireNapi 返回空模块」，实际走的还是系统 AVPlayer（本地 MP4 仍报 `5400105`，服务端转码 HLS 也失败）。原因是 ArkTS 侧 `requireNapi('kgdplayer_native')` 缺少应用模块标记 `isAppModule=true`，运行时只在系统模块目录查找，应用自带 `libs/x86_64/libkgdplayer_native.so` 从未被 dlopen。现按 ets-loader 对 `import x from 'lib*.so'` 的生成方式，改为 `requireNapi('kgdplayer_native', true, 'com.kgd.kgdplayer/entry')`（并保留两参数退避），同时检查返回对象包含 `version/create` 接口；加载失败时记录明确原因。
2. **去除 `libc++_shared.so` 运行期依赖**：`tools/build_native_player.sh` 链接增加 `-static-libstdc++`，原生库 `NEEDED` 仅剩 `libace_napi.z.so / libhilog_ndk.z.so / libnative_window.so / libohaudio.so / libc.so`，避免真机缺 C++ 运行库导致 dlopen 失败。
3. 版本升级为 `1.0.5`（versionCode `1000005`），Emby `Version="1.0.5"`、Plex `X-Plex-Version: 1.0.5`。

**第六轮修复与增强（v1.0.4）重点**：

1. **应用内集成 FFmpeg 软件解码器，不再依赖系统 AVPlayer 解码**：新增原生 NAPI 模块 `entry/src/main/cpp/kgd_player_native.cpp` → `libs/x86_64/libkgdplayer_native.so`（内置 FFmpeg 7.1.1 静态库，LGPL v2.1），工作线程完成解复用 → 软件解码 → `libswscale` 缩放/letterbox → `OH_NativeWindow` 以 RGBA 写入 XComponent Surface；音频经 `OHAudio`（`OH_AudioStreamBuilder`，48 kHz / 立体声 / S16LE）输出，并带 20 秒环形缓冲与音视频同步。每次播放**优先**尝试应用内软解（本地文件走 `fd` 自定义 AVIO，在线/直连流走 FFmpeg HTTP 协议并附带请求头），软解启动失败（打开失败 / 无可用解码器 / 25 秒无进展 / 运行期错误）才自动回退到原有系统 AVPlayer 多尝试链与服务端转码回退。这直接解决真机日志中 AVPlayer 对本地 MP4 在 `initialized` 后立即报 `5400105`（系统媒体服务异常）而「可能不受系统 AVPlayer 解码器支持」的问题。
2. **音乐 EQ（5 段均衡器）**：新增纯模型 `core/AudioEq.ets`（60 / 230 / 910 / 3600 / 14000 Hz，±12 dB），内置 默认 / 流行 / 摇滚 / 古典 / 爵士 / 人声 / 重低音 / 电子 预设与自定义 5 段调节；设置页新增「音乐 EQ」卡片（开关、预设 chips、自定义滑块实时值、恢复平直），持久化到 `AppSettings.eqEnabled / eqPreset / eqCustom`；引擎通过 `configureEq()` 把增益与预增益（正增益自动降低 1/2 峰值 dB 防止削波）实时下发给原生音频回调，回调内用 RBJ Cookbook 5 个 peaking biquad + 音量相乘处理 S16 采样。
3. **桌面歌词与悬浮小条去外框**：1.0.3 及以前窗口四周各留 10 vp 透明边做卡片阴影，但 `TYPE_FLOAT` 窗口会剪裁阴影且系统自身还会绘制窗口背景/阴影，于是形成一圈长方形外框。v1.0.4 让窗口与卡片同尺寸（小条 640×84 vp、歌词 620×118 vp，`FLOAT_CARD_PAD = 0`），窗口创建/显示后调用 `setWindowCornerRadius(FLOAT_BAR_RADIUS=20 / LYRIC_RADIUS=22)` 与 `setWindowShadowRadius(0)`（API 17+），`FloatBar` / `DesktopLyrics` 卡片改为铺满 `100% × 100%`、设置相同圆角并移除 `.shadow(...)`，外层不再出现矩形边框。
4. **「收起」改为回到上一级界面**：音频播放页点击「收起」不再最小化到悬浮小条，而是关闭播放浮层返回上一级（播放继续、隐藏歌词/控制层状态、不触发 `minimize`）；主界面底部新增「正在播放」迷你条（播放/暂停、标题、来源与进度、状态文字、点击任意位置或「展开播放器 ›」重新打开播放器），视频页的「最小化」仍保持最小化到悬浮小条的行为。
5. **解码信息与说明更新**：调试/解码信息面板新增「解码引擎 / 应用内软解模块 / 应用内软解错误 / 音乐 EQ」行；设置页关于文案、回退链说明与提示文案同步改为「应用内 FFmpeg 软解优先 → 系统 AVPlayer 直连 → 服务端转码」，不再声称「未集成应用内软件解码器」。
6. **版本与更新日志**：版本升级为 `1.0.4`（versionCode `1000004`），Emby `Version="1.0.4"`、Plex `X-Plex-Version: 1.0.4`，关于页与更新日志同步显示 v1.0.4。

**第五轮修复（v1.0.3）重点**：

1. **悬浮窗去白底**：透明背景改为在 `setUIContent()` 生效**之后**再设置（`setWindowBackgroundColor('#00000000')`，显示后再补设一次）；此前在 `setUIContent` 之前调用被系统忽略，窗口保留默认浅色底 `#FFF0F0F0`，就是截图里的白色矩形底。
2. **修复点「展开」「关闭」无响应、应用卡死与随后闪退**：不再对主窗口调用 `minimize()` / `restore()`（`restore()` 仅 PC 自由窗口模式可用，且从悬浮窗触摸回调里驱动主窗口状态迁移会把窗口服务拖死）；展开只收起并销毁悬浮小条、回到主窗口画面，关闭只停止播放并销毁悬浮小条。悬浮窗命令延后到触摸派发结束后再执行并做并发去重；所有窗口操作串行化（`runExclusive`）并全程 try/catch + 日志。
3. **修复退出后重新打开应用 / 打开其他应用闪退**：隐藏悬浮窗改为**销毁**（`destroyWindow`），显示时重建，不再保留隐藏的全局窗口；创建前清理同名残留窗口；`EntryAbility` 在 `onWindowStageDestroy` / `onDestroy` 调用 `FloatingHost.destroyAll()` 清理所有 `TYPE_FLOAT` 窗口，避免进程退出后遗留孤儿全局悬浮窗拖垮系统窗口管理器；播放期间申请 `AUDIO_PLAYBACK` 后台长时任务保活进程。
4. **继续修复视频无法播放**：`XComponentController` 子类 `VideoSurfaceController` 通过 `onSurfaceCreated(surfaceId)` 直接上报视频 Surface，同时在 `onLoad` / 布局回调中按 120 ms 间隔最多重试 40 次读取 `getXComponentSurfaceId()`，避免播放器 8 秒内一直等不到 Surface 而以 `-2001` 失败。
5. **视频画质调节 + 服务端硬解**：新增 `core/PlaybackQuality.ets`，提供 自动 / 2160P / 1080P / 720P / 480P / 360P 六档（默认 1080P），设置页与视频播放器内均可切换并持久化；按档位限制 Emby / Jellyfin（`MaxWidth/MaxHeight/VideoBitRate/MaxStreamingBitrate`）与 Plex（`videoResolution/maxVideoBitrate`）服务端转码请求；本地硬解失败时继续自动切换服务端转码 / 硬解。
6. **版本与更新日志**：版本升级为 `1.0.3`（versionCode `1000003`），关于页与更新日志同步显示 v1.0.3。

**第四轮迭代（v1.0.2）重点**：

1. **修复视频无法解码 / 一直停留在「正在准备播放」**：`PlayerEngine` 对每个播放请求按计划依次尝试多种接入方式（`media` 系统媒体源标准模式、`url` 系统 URL 兼容模式、`media + 请求 HDR`，本地文件走 `fdSrc`），为 `setMediaSource` 与 `prepare` 增加超时看门狗（8 秒 / 16 秒），某个方式报错或卡住会自动切换下一种；视频画面 `Surface` 未就绪时不再无限等待（8 秒后给出明确错误码 `-2001` 并提示重试）；单次错误 `5400106`（系统解码器不支持）会跳过剩余兼容尝试直接进入服务端转码回退链。
2. **HLS 转码流预检**：交给 AVPlayer 前先带媒体源请求头 GET 一次 m3u8，校验 `#EXTM3U`、判断主/媒体播放列表，把主播放列表的首个变体解析为**绝对地址**并补齐 `api_key` / `X-Plex-Token` 鉴权参数（纯函数 `HlsPlaylist.ets` + `HlsPreflight.ets`），降低 401 / 返回 HTML 造成 `5400103` 的概率；预检失败仍回退到原始地址尝试。解码信息面板新增「解码尝试 / 视频画面 / 最近错误」，播放失败日志补充尝试序号、Surface 状态与错误详情。
3. **悬浮窗透明度可调（默认 50%）**：设置 → 播放设置新增「悬浮窗透明度」，范围 20%–100%（默认 50%），统一作用于最小化悬浮小条与音乐桌面歌词（系统级 `TYPE_FLOAT` 窗口与降级后的应用内浮层同步生效）；旧版设置文件没有该字段时按 50% 载入。
4. **修复悬浮窗无法拖动**：创建悬浮窗后显式调用 `setWindowTouchable(true)`；悬浮小条与桌面歌词改为在卡片 `onTouch` 中按触摸屏幕坐标 `displayX/displayY` × 密度换算 px，调用 `moveWindowToGlobal()` 手动移动并夹在屏幕可见范围内，松手后发送 `bar.dragEnd` / `lyric.dragEnd` 上报最终位置并持久化；锁定状态仍禁止拖动。
5. **版本与更新日志**：版本升级为 `1.0.2`（versionCode `1000002`），关于页与更新日志同步显示 v1.0.2。

**第三轮迭代（v1.0.1）重点**：

1. **系统桌面级悬浮窗**：音乐桌面歌词与最小化悬浮小条改为系统级顶层悬浮窗口（`window.WindowType.TYPE_FLOAT`），独立于播放器主窗口，可拖动、可锁定位置；播放音乐时桌面歌词即置顶显示，最小化时**整体最小化主窗口**并缩放为置顶悬浮小条；若系统未授权/不支持，则自动降级为应用内浮层并提示原因。
2. **影视播放回退链重做**：`本地硬解 / 直连 → 服务端转码 / 硬解 → 本机软解阶段`，由纯函数状态机决策并记录每级日志；失败时明确说明三级回退各发生了什么，而不是只报「无法播放」。**本机软解阶段当前构建未集成应用内软件解码器，代码会如实提示不可用，不虚假宣称已内置软解。**
3. **脱敏日志导出**：设置中新增「导出脱敏日志」，记录连接、网络请求、播放与回退、悬浮窗等事件；导出前自动对 API Key、Token、密码、`Authorization` 等认证头、服务器地址 / 主机名与查询参数脱敏，并弹出系统保存对话框由用户自选保存路径。
4. **版本与更新日志**：版本升级为 `1.0.1`（versionCode `1000001`），关于页展示版本更新日志与最新能力边界。

---

## 第十三轮迭代（v1.0.11）：影视库主页改版与音乐列表分页

| 文件 | 修改 |
| --- | --- |
| `core/HomeModel.ets` | 新增 `MUSIC_PAGE_SIZE = 20`、`ALL_SONGS_SOURCE_MAX = 5000` 与分页纯函数 `pageCount / clampPage / pageSlice / pageOffset` |
| `core/EmbyClient.ets` / `core/NavidromeClient.ets` | `allSongs` 每页 500 首、最多 10 页（单源 5000 首）；Navidrome `search3` 分页上限同步提高到 5000 |
| `tools/ui_parts/p1.txt` | 导入 `MUSIC_PAGE_SIZE / pageCount / clampPage / pageSlice / pageOffset`，新增 `@State pageIndex` |
| `tools/ui_parts/p2.txt` | 新增 `pagerPageCount / pagerSafeIndex / pagerOffset / pagerGo`；`visiblePageItems()` 对歌曲 / 艺人列表按 `pageIndex` 切出 20 项；`morePageItems()` 对这些列表返回 0；`loadItemPage` / `openAllSongs` 重置 `pageIndex = 0`；「全部歌曲」聚合移除 600 首总上限（单源上限由各客户端控制为 5000）；Hero 轮播在影视库主页也推进 |
| `tools/ui_parts/p4.txt` | 抽出共享 builder `buildHeroSection / buildResumeSection / buildLatestSection / buildShelvesSection`，首页与影视库主页共用 |
| `tools/ui_parts/p5.txt` | 新增 `pageIsArtistList()`、`pageUsesPager()`、`buildMusicPager()`（上一页 / 第 X / Y 页 / 下一页 / 共 N 项 · 每页 20 项）；歌曲行号按 `pagerOffset()` 连续编号；音乐浏览页底部渲染翻页条；影视库主页改为 `Stack`（背景墙 + 滚动内容：头部 / 状态 / Hero / 继续观看 / 媒体库网格 / 最近更新 / 各库推荐栏） |
| `tools/ui_parts/p7.txt` / `p8.txt` | 关于页补充音乐列表每页 20 项与 5000 首上限说明；调试面板「列表分页」行区分音乐翻页（当前页 / 总页数）与其他列表的批量挂载 |
| `model/ReleaseNotes.ets` 等 | 版本升至 `1.0.11 / 1000011`，新增 1.0.11 更新日志；`Version="1.0.11"`、`X-Plex-Version: 1.0.11` |
| `tests/spec/home.test.js` / `release.test.js` / `apiparsing.test.js` | 新增分页纯函数测试、1.0.11 契约断言与艺人封面 URL 测试，版本断言升至 1.0.11 / 1000011，共 98 项 |

**未验证项（需真机确认）**：影视库主页与首页共用布局后的滚动流畅度与视觉层级；音乐歌曲 / 艺人列表翻页按钮的点击反馈与页面切换后位置；5000 首歌曲的全量加载耗时（Emby 10 次分页请求、Navidrome 10 次 `search3` 分页请求）与翻页性能。

---

## 第十二轮迭代（v1.0.10）：首页改版与长列表闪退修复

### 音乐「全部艺人 / 全部歌曲」闪退排查

- **日志**：v1.0.9 真机日志 `KgdPlayer-log-20261228-120213.log` 共 58 条，记录了 1.0.9 启动、Emby + Navidrome 连接成功、首页 feed（Views / Resume / Latest / getAlbumList2 / getCoverArt 批量请求），最后一条停在 `12:02:07.640 ... getCoverArt`，随后直接是 `12:02:13.065 开始导出脱敏日志`，**没有任何崩溃堆栈或错误回调**。原因：`AppLog` 是内存环形缓冲，未实时落盘；进程在原生层崩溃（OOM / 渲染线程压力）时来不及写入，所以日志只能证明「闪退前正在批量请求封面」，不能直接给出崩溃栈。
- **代码层根因**：`openAllSongs` / 全部艺人等分支把聚合结果一次性放进 `ForEach`（`this.pageItems`），旧代码没有任何可见窗口限制；每行渲染一个 `RemoteImage`，其 `aboutToAppear` 立即 `http` 下载 + `PixelMap` 解码。数百行同步创建组件、数百个并发 HTTP 请求与图片解码同时发生，内存峰值与渲染负载叠加，在 KaihongOS x86_64 上触发原生层闪退。日志最后一批 `getCoverArt` 与此一致。
- **修复**：
  - `core/HomeModel.ets` 新增分页窗口函数与 `PAGE_STEP = 60`；`Index` 新增 `pageVisible` 状态、`visiblePageItems() / morePageItems() / loadMorePageItems()`，`p5` 全部 6 处列表 `ForEach` 改为只渲染 `visiblePageItems()`，底部渲染 `buildPageMore()`「加载更多（还有 N 项）」；打开列表或重新加载时重置为前 60 项。
  - `components/RemoteImage.ets` 增加全局并发闸门：`MAX_ACTIVE_LOADS = 4`、`activeLoads`、FIFO 等待队列 `loadWaiters`、`acquireLoadSlot() / releaseLoadSlot()`；`load()` 拿槽后复查 `loadToken` 与缓存，过时请求直接放弃，避免快速滚动时无效解码。
  - `EmbyClient.allSongs` / `NavidromeClient.allSongs` 单源最多 600 首（超过停止翻页），避免一次拉取无上限。
  - 日志：`Music`「全部歌曲：开始从 N 个源加载」「全部歌曲：共 N 首（显示前 X 项）」，`Browse`「打开「…」：N 项」「分页加载：显示 X/Y 项」；调试面板新增「首页推荐」「列表分页」两行，便于下一轮真机日志判断是「请求阶段」还是「渲染阶段」出问题。

### 首页改版实现

| 文件 | 修改 |
| --- | --- |
| `core/HomeModel.ets`（新增） | 纯逻辑：`HOME_WALL_ROTATE_MS = 30 * 60 * 1000`、`HOME_HERO_ROTATE_MS = 9000`、`HOME_HERO_MAX = 6`、`HOME_SHELF_MAX_LIBS = 4`、`HOME_SHELF_LIMIT = 12`、`HOME_LATEST_ROW_MAX = 16`、`HOME_RESUME_ROW_MAX = 14`、`PAGE_STEP = 60`；`homePool / pickHeroItems / nextWallIndex / shelfRowItems / visibleWindow / initialPageVisible / nextPageVisible / moreRemaining / ratingText / posterMeta` |
| `components/HomePosterCard.ets`（新增） | 2:3 海报卡（评分角标、标题、副标题、阴影），用于最近更新与各影视库推荐栏 |
| `components/ResumeCard.ets`（新增） | 16:9 继续观看卡（底部进度条、右上角已看/剩余信息角标） |
| `core/Provider.ets` | `MediaClient` 新增 `preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]>` |
| `core/EmbyClient.ets` | 拆出 `itemTypesForLibraryType()`；实现 `preview()`（`/Users/{uid}/Items`，`SortBy=DateCreated,SortName`，`SortOrder=Descending`，`Limit`，`EnableImageTypes=Primary,Backdrop`）；`itemTypesForLibrary()` 改为复用；`allSongs` 单源上限 600 |
| `core/PlexClient.ets` | 实现 `preview()`（`/library/sections/{id}/all`，`X-Plex-Container-Start=0`、`X-Plex-Container-Size=N`、`sort=addedAt:desc`，电影/剧集按 `type=1/2`）；`X-Plex-Version` 升级为 `1.0.10` |
| `core/FnosClient.ets` | 实现 `preview()`（复用 `item/list`，按添加时间倒序取前 limit 条） |
| `core/NavidromeClient.ets` | 实现 `preview()` 返回空列表（音乐源不进影视首页）；`allSongs` 单源上限 600 |
| `tools/ui_parts/p1.txt` | 导入 `HomeModel` 常量/函数与 `HomePosterCard` / `ResumeCard`；新增首页状态（`pageVisible / recItems / homeShelves / heroIndex / shelfLoading / wallUrl / wallSourceId / wallTitle`）与非响应字段（`shelfToken / wallIndex / wallUrlShown / heroTimer / wallTimer`）；`aboutToAppear` 启动 `startHomeTimers()`、`aboutToDisappear` 调用 `stopHomeTimers()` |
| `tools/ui_parts/p2.txt` | `loadFeed()` 聚合后调用 `rebuildHomePicks()` 与 `loadHomeShelves()`（并发调用各源 `preview()`，单库失败仅 warn，`shelfToken` 防过期覆盖）；`rotateWall(force)` 随机切换背景墙并记录 `Home` 日志「背景墙切换：…」；`startHomeTimers()/stopHomeTimers()`（每 9 秒轮播 Hero；每 30 分钟切背景墙，且仅首页可见时推进 Hero）；新增分页方法 `visiblePageItems / morePageItems / loadMorePageItems`，`loadItemPage` / `openAllSongs` 重置并记录 `Browse` / `Music` 日志 |
| `tools/ui_parts/p4.txt` | 新首页：`buildHomeWall()`（底层全尺寸 `RemoteImage`，opacity 0.62，三段 `linearGradient` 遮罩）+ `buildHome()`（`Stack` 中背景墙 + 纵向 `Scroll`：Hero「为你推荐」轮播（自动 9 秒 / 圆点手动）、「继续观看」`ResumeCard` 横排、「我的媒体」库网格、「最近更新」`HomePosterCard` 横排 + 查看全部、各影视库推荐栏、音乐最近添加） |
| `tools/ui_parts/p5.txt` | 列表 `ForEach` 改用 `visiblePageItems()`，新增 `buildPageMore()` 并插入影视浏览 / 音乐浏览分支末尾 |
| `tools/ui_parts/p7.txt` | 关于页补充「首页推荐与背景墙」「长列表稳定性」说明 |
| `tools/ui_parts/p8.txt` | 调试面板新增「首页推荐」「列表分页」行 |
| `model/ReleaseNotes.ets` | 版本 `1.0.10 / 1000010`，新增 1.0.10 更新日志（为你推荐 / 背景墙 / 最近更新 / 继续观看 / 30 分钟 / preview / 全部艺人 / 全部歌曲 / 闪退 / 60 项 / 加载更多 / 并发 / RemoteImage） |
| `AppScope/app.json5` / `entry/oh-package.json5` / `tools/sign_kgdplayer.sh` / `core/ApiParsing.ets` | 版本号统一升至 `1.0.10 / 1000010`，`Version="1.0.10"` |

**未验证项（需真机确认）**：首页背景墙、Hero 轮播与各库推荐栏的实际观感与滚动流畅度；背景墙 30 分钟切换是否按期触发（可看 `Home` 日志「背景墙切换」）；「全部歌曲 / 全部艺人」是否仍闪退（新日志应有 `Music` / `Browse` 分页行；若仍闪退且日志停在某批 `getCoverArt`，说明需要进一步把图片改为占位后按需加载）。

---

> 当前交付的 HAP 为**本地签名包**，**未在真机验证**（本机无 KaihongOS 真机 / 模拟器）。请先阅读文末「已知限制与未验证项」。

| 项目 | 值 |
| --- | --- |
| 应用名 / Label | `KgdPlayer` |
| 包名 | `com.kgd.kgdplayer` |
| 版本 | `1.1`（versionCode `1001000`） |
| 构建产物 | `dist/KgdPlayer-1.1-kaihong-x64.hap`（本地签名包，含 `libs/x86_64/libkgdplayer_native.so` 与 FFmpeg 9.0.3 + dav1d 1.6.0 静态库） |
| 大小 | 15,597,604 字节（未签名包 15,433,625 字节） |
| SHA-256 | `1c98411e9dc52575f7697c25dc1a897259265a5d9a9191289a53510fa518d3ad`（未签名包 `ebaff9d8f8bd447d9694a31598fe298a73a86d6ed902be944f565fb44414e704`） |
| 设备类型 | `2in1`（桌面） |
| API | compatible `6.0.0(20)` / target `6.1.0(23)` / compile `26.0.0` |
| 权限 | `ohos.permission.INTERNET`、`ohos.permission.GET_NETWORK_INFO`、`ohos.permission.SYSTEM_FLOAT_WINDOW`（ACL 方式申请，见下文）、`ohos.permission.WINDOW_TOPMOST`（ACL 方式申请，用于小窗口置顶）、`ohos.permission.KEEP_BACKGROUND_RUNNING` |

---

## 视频本地缓存与 v1.9 解码修复

### 视频本地缓存（缓冲/预加载）

| 设置项 | 取值 | 说明 |
| --- | --- | --- |
| 缓冲/预加载 | `磁盘`（默认）/ `内存` / `关闭` | 仅对应用内（FFmpeg）解码的 `http://` 渐进式直连流生效；HLS（`.m3u8`）、Emby 服务端转码流、本地文件不缓存 |
| 磁盘缓存限制 | 512 MB – 2 GB，默认 **1.0 GB**（1024 MB） | `−` / `+` 按 512 MB 步进；可在 `512 MB / 1.0 GB / 1.5 GB / 2.0 GB` 间调节，仅限制单次播放磁盘临时文件大小 |

- 实现：原生 `StreamCache` 用 FFmpeg 自身的 http 协议打开上游（携带与直连同款的请求头与超时），`avio_size()` 成功时才启用；按 512 KiB 分块读取并缓存，后台线程从当前播放块起向前预读最多 128 块（64 MiB），环形槽位复用（磁盘模式 `slots = limitMB / 512 KiB`）。内存模式最多 64 MiB；磁盘模式在应用 cache 目录创建 `kgd_vcache_<pid>_<seq>.tmp` 后立即 `unlink()`，播放结束 `close()` 关闭 fd，异常退出也不会留下残留文件。
- 回退：缓存打开失败、读取失败或 `avformat_find_stream_info` 失败时自动记日志并改为不带缓存直连（日志 `stream cache active:` / `disabled:` / `open failed ... retrying without cache`），不影响正常播放。
- 设置持久化：`videoCacheMode`（`off` / `memory` / `disk`）、`videoCacheLimitMB`（512–2048）；非法/缺失值规范化为 `off` / `1024`。启动日志与诊断 `getRenderStats()` 的 `cache=` 字段显示本次解码是否使用缓存。

### v1.9 真机无法解码根因与修复（与本地缓存无关）

- 真机日志 `KgdPlayer-log-20261229-083339.log`（v1.8 / 1008000）：原生模块加载成功、Emby PlaybackInfo 协商与 HLS 预检成功、`input opened` / `audio decoder` 正常；但硬解 `OMX.kaihong.video_decoder.avc` 的 `Start` 约 5 秒后失败（错误 6），随后选中的 `OH.Media.Codec.Decoder.Video.AVC` 是系统**软件** AVCodec 解码器，异步回调启动后从不输出帧（`framesDecoded=0`），3 秒看门狗报「应用内解码已启动但 3 秒内未渲染视频画面」；前后约 15 秒，系统 AVPlayer 尝试也全部失败。
- 修复：`tryInitHwVideo()` 只从 `OH_AVCodec_GetCapabilityByCategory(mime, false, HARDWARE)` 且 `OH_AVCapability_IsHardware == true` 的候选中选择，不再探测 SOFTWARE 类别的通用解码器；Start 失败的解码器写入进程级失败集合，后续会话直接跳过；硬解不可用时回退 FFmpeg 9.0.3 + dav1d 软解。首帧 PTS 锚定（首帧解码后将播放时钟对齐到其 PTS，硬件路径首帧/首包不受 lookahead 限制）与 16 秒首帧看门狗（`PlayerEngine.ets` 日志/错误文案同步）避免 HLS 非零起始 PTS 或软解首帧较慢时被误判失败。

## 界面预览

真机界面截图见仓库首页 [README](../README.md) 的「界面预览」（图片位于 `docs/screenshots/`，为 KaihongOS 真机实拍）。

> 说明：设计阶段的 HTML 预览稿（`design/preview/kgdplayer-preview.html`）与带水印的预览图（`design/screenshots/`）、上架用宣发素材（`design/export/`）以及设计过程中保存的截图（`图标/`）均留在本地工作区，未随仓库发布。应用图标源文件（SVG / 各尺寸 PNG）同样位于本地 `design/icon/`。


---

## 功能特性

- **多源同时连接**：每个媒体源拥有独立的客户端会话与连接状态（`clients: Map<string, MediaClient>` + 响应式的 `connectedIds` / `connectingIds` / `sourceErrors`）。启动时对所有已保存媒体源同时发起连接；连接或新增一个源不会断开其他已连接的源；单个源失败只在它自己的卡片与汇总里显示错误，不影响其他源。
- **跨源聚合首页**：首页同时展示「精选推荐」「最近观看」「影视库」「最近添加影视」「音乐最近添加」，内容来自**所有已连接源**，每个条目/媒体库都标注来源名称（`媒体库 · N 项 · 来源名`）。单个源拉取失败时保留其他源的结果。
  - v1.0.10 首页改版：底层随机**背景墙**（从媒体库海报中选取，每 30 分钟随机切换且不连续重复）+「为你推荐」Hero 轮播（9 秒自动切换、点击圆点切换、播放/详情）+「继续观看」16:9 进度卡片 +「我的媒体」库网格 +「最近更新」海报行 + 各影视库「最新内容」推荐栏（每库调用 `preview(lib, 12)`，最多 4 栏）+ 音乐最近添加。
- **音乐**：
  - 音乐首页提供「全部歌曲」入口，聚合所有已连接源的全部歌曲（Emby 兼容源分页请求音频条目；Plex 遍历音乐 section；Navidrome 使用 `search3` 空查询分页并在为空/失败时回退 `getRandomSongs`；飞牛原生暂不枚举歌曲，返回空列表）；单源上限：Emby / Navidrome 各自最多 5000 首（v1.0.11 起，每页 500 首 × 10 页）。
  - v1.0.10 长列表稳定性：全部歌曲 / 全部艺人 / 影视库等列表按每批 60 项（`PAGE_STEP`）挂载，只渲染前 60 项并提供「加载更多（还有 N 项）」；`RemoteImage` 全局最多同时下载/解码 4 张图片（其余排队，过时请求跳过），避免一次性挂载数百行时瞬时发起数百个图片请求导致闪退。
  - v1.0.11：歌曲 / 艺人列表改为**每页 20 项**的翻页浏览（上一页 / 第 X / Y 页 / 下一页），Emby / Navidrome 单源歌曲上限提高到 5000 首；「影视库」主页与首页共用背景墙、为你推荐、继续观看、最近更新、各库推荐栏。
  - v1.1：全部艺人里 Navidrome 未提供 `coverArt` / `artistImageUrl` 的艺人，按当前页懒加载 `getArtist` 取首张专辑封面回退（每批并发 4 个），补齐后立即刷新当前页；「全部艺人」首版 `parseSubsonicArtist` 改为完整 `getCoverArt` URL。
  - 播放界面支持 **上一首 / 下一首**（队列跨源，切歌时按条目的 `sourceId` 选择对应客户端）与 **四种播放方式**：顺序、全部循环、单曲循环、随机；显示 `播放队列 x / n` 与歌曲来源。
  - 逐行滚动歌词（LRC / OpenSubsonic 结构化歌词 / 自定义歌词 API）；专辑封面、进度、±10 秒与倍速控制。
- **系统级悬浮小条（最小化）**：
  - 视频与音乐播放界面点击「最小化 / 收起」时，播放器画面收起并在系统桌面右下角显示置顶悬浮小条（标题、封面、来源、进度条、⏮/⏭ 或 ±10 秒、播放/暂停、锁定、展开、停止）；v1.0.7 起最小化音乐播放器（系统小条显示成功后）会**整体最小化主窗口**，桌面只保留置顶悬浮小条与桌面歌词；点击「展开」、关闭或恢复主窗口时自动收起小条并恢复主窗口（延迟调用 + 令牌防竞态，避免与悬浮窗触摸/销毁交错）。
  - 按住卡片任意位置可**在桌面上任意拖动**（v1.0.2 起改为 `onTouch` 坐标 + `moveWindowToGlobal()` 手动移动并夹取在屏幕内，替代在 `TYPE_FLOAT` 窗口上不可靠的 `startMoving()`），锁定后不再响应拖动；松手后上报位置并持久化；点击「展开」收起并**销毁**悬浮小条、回到主窗口画面；点击「关闭」停止播放并销毁悬浮小条；主窗口收到 `WINDOW_SHOWN`（用户从任务栏手动恢复）时自动展开。
  - 卡片背景透明度由设置「悬浮窗透明度」控制（默认 50%，20%–100% 可调）。
  - 悬浮小条是独立页面 `pages/FloatBar`，由 `window.createWindow({ windowType: TYPE_FLOAT })` + `setUIContent` 创建，`setUIContent` 之后设置透明背景（v1.0.3）、无边框、不抢焦点，始终位于普通窗口之上；隐藏即销毁（`destroyWindow`），显示时重建。
- **系统级桌面歌词**：
  - 开启「音乐桌面歌词」后，**播放音乐时**即在系统桌面顶部居中显示独立歌词悬浮窗（当前句 / 下一句 / 来源与播放模式），不依赖播放器是否最小化；视频、停止或出错时自动隐藏。
  - 可按住卡片任意位置拖动（v1.0.2 起触摸坐标手动移动 + 位置上报持久化），可锁定位置、可点「关闭」直接关闭；英文等宽歌词单行省略；透明度与悬浮小条共用「悬浮窗透明度」设置（默认 50%）。
  - 独立页面 `pages/DesktopLyrics`，同样是 `TYPE_FLOAT` 顶层悬浮窗口；设备支持异形窗口时应用与卡片圆角一致的圆角异形掩码（`buildRoundedMask` / `setWindowMask`）禁用系统投影并把系统圆角归零；设备返回 801 不支持掩码时（KaihongOS）自动切换**直角铺满模式**：卡片圆角归零并铺满窗口以完全遮住系统浅色底板，四角不再有外框。
- **悬浮窗降级**：创建/显示系统悬浮窗失败（未授予 `SYSTEM_FLOAT_WINDOW` 权限 201、设备不支持 801、系统拒绝 1300004 等）时，记录日志并自动回退到**应用内**根 `Stack` 浮层（原第二轮实现），同时 toast 提示具体原因；不会把主窗口最小化到用户看不到任何控制条。
- **视频播放**：全屏 `XComponent` Surface；应用内解码优先 `AVCodec` 视频硬解（Surface 直出），不可用 / 失败自动回退 FFmpeg 软解（RGBA 写入 Surface）；整体失败回退系统 `AVPlayer` 与服务端转码。视频 Surface 由 `VideoSurfaceController.onSurfaceCreated` 上报并配合 `onLoad`/`onAreaChange`/布局重试读取 Surface ID 与像素尺寸（v1.2 起把 XComponent 实际像素尺寸传给原生渲染器）；点击画面显示/隐藏控制层（3.5 秒自动隐藏）；进度拖动、±10 秒、倍速（0.5×–2×）、**画质切换（自动 / 2160P / 1080P / 720P / 480P / 360P，服务端转码时立即按新档位重新请求）**、**画面比例切换（原始等比例 / 铺满 / 平铺 / 拉伸，默认原始等比例）**、音轨/字幕选择、解码信息面板（含回退阶段、系统硬解能力、画面比例、播放地址与轨道）；顶栏与底栏提供「最小化」与「停止」。
- **画面比例（v1.2）**：默认「原始等比例」保持视频原本画面比例完整显示、比例不符时以黑边补齐；另提供铺满、平铺、拉伸三种模式；播放器底栏「比例」面板与设置页「视频画面比例」均可切换，立即生效并持久化到 `AppSettings.videoAspect`。
- **系统硬解（v1.2）**：AVCodec `OH_VideoDecoder` HARDWARE 类别（H.264 / HEVC / MPEG-4 / MPEG-2 / VP8 / VP9 / AV1），硬解失败（初始化失败 / 无首帧 / EOS 超时）自动回退 FFmpeg 软解并从当前进度续播；解码信息面板如实显示硬解器名称与硬解能力探测结果。
- **在线视频画质调节**：设置页「在线视频画质（服务端转码 / 硬解）」与播放器底栏「画质 ▾」均可切换并持久化（`AppSettings.videoQuality`，旧设置缺省 1080P）；档位映射到 Emby/Jellyfin 的 `MaxWidth/MaxHeight/VideoBitRate/MaxStreamingBitrate` 与 Plex 的 `videoResolution/maxVideoBitrate`。
- **三级播放回退链**：见下文专节。
- **脱敏日志导出**：见下文专节。
- **播放进度同步**：Emby 兼容源与 Plex 上报开始、暂停、每 10 秒进度、停止与看完状态；Navidrome 的「最近播放 / 最常播放」等首页内容只读展示。
- **8 种媒体源入口**：Emby、Jellyfin、Plex、Navidrome、飞牛影视（/v/api 原生接口，5666 / 8005）、极空间影视、KinoFlow、绿联云影视（Emby 兼容地址）；每个源可单独连接、重试、编辑、删除，或「全部重连」。
- **本地媒体**：通过系统 `DocumentViewPicker` / `AudioViewPicker` 选择文件，`AVMetadataExtractor` 读取标题、歌手、专辑、时长、封面；持久化为本地列表；本地条目同样可进入悬浮小条与播放队列。
- **自定义封面 / 歌词 API**：URL 模板占位符 `{title}`、`{artist}`、`{album}`、`{id}`（自动 URL 编码），可配置自定义请求头名称与值；封面模板优先于媒体源自带封面，歌词模板优先于服务端歌词。
- **主题**：纯深色设计（`#080B14` 背景、蓝紫渐变强调色、金色/青色状态徽标）。

---

## 视频硬件解码（AVCodec）与画面比例（v1.2）

### 硬解优先、软解兜底

- **硬解路径**：原生模块 `openDecoders()` 在打开 FFmpeg 视频解码器之前先调用 `tryInitHwVideo()`：按 `HW_CODECS` 表（`h264` → `video/avc`、`hevc` → `video/hevc`、`mpeg4` → `video/mp4v-es`、`mpeg2video` → `video/mpeg2`、`vp8` → `video/x-vnd.on2.vp8`、`vp9` → `video/x-vnd.on2.vp9`、`av1` → `video/av01`）经 `OH_AVCodec_GetCapabilityByCategory(mime, false, HARDWARE)` 选硬解器，`OH_VideoDecoder_CreateByName` → `Configure`（`WIDTH/HEIGHT/PIXEL_FORMAT=SURFACE_FORMAT/FRAME_RATE`）→ `SetSurface`（等待 XComponent Surface 最多约 3 秒）→ `Prepare` → `Start`，并以 `QueryInputBuffer(0)` 探测同步模式。成功后 FFmpeg 只做解复用；视频包经 `h264_mp4toannexb` / `hevc_mp4toannexb`（仅当 extradata 非 Annex-B）写入输入缓冲，输出缓冲按 PTS 与音频时钟同步后 `RenderOutputBuffer` 由硬解器直绘 Surface。
- **回退**：任何初始化失败、首帧 8 秒无输出（已送 ≥ 6 帧）、EOS 后 6 秒未排空、`Flush` 失败，都会 `destroyHwDecoder()` → 打开 FFmpeg 软解 → `doSeek(当前位置)` 续播并设置 `softResumeDropMs_` 丢弃旧帧；`hwFallback_` 原因写入解码信息（「FFmpeg 软解 h264（硬解未生效：…）」）与日志。
- **如实显示**：v2.1 起解码信息面板只显示三项——「解码引擎」（`本地解码引擎` / `服务端解码`）、「码率」（如 `12 Mbps`）、「播放方式」（`本地直连` / `服务端`）；原有的解码器名称、视频画面绑定、系统硬解能力等详细诊断仍写入导出日志（`getRenderStats` / 原生日志）。

### 画面比例

| 模式 | ID | 行为 | 硬解 Surface 缩放模式 |
| --- | --- | --- | --- |
| 原始等比例（默认） | `original` | 保持视频原始比例完整显示，不足处黑边 | `SCALE_FIT_V2` |
| 铺满 | `fill` | 等比放大铺满视口，超出部分居中裁掉 | `SCALE_CROP_V2` |
| 平铺 | `tile` | 1:1 原始像素居中，不缩放、超出裁掉、不足留黑 | `NO_SCALE_CROP_V2` |
| 拉伸 | `stretch` | 忽略比例，直接拉满视口（可能变形） | `SCALE_TO_WINDOW_V2` |

FFmpeg 软解 RGBA 路径不使用缩放模式，而是用与 `core/VideoAspect.ets` 同构的 `aspectLayoutFor()` 计算 `scaledW/scaledH/x/y`，经 `sws_scale` 缩放后写入对应位置（溢出部分按可见交集裁切，其余填黑）。系统 AVPlayer 路径通过 `CreateNativeWindowFromSurfaceId` + `SetScalingModeV2` 尽力应用同一模式。

| 位置 | 说明 |
| --- | --- |
| `core/VideoAspect.ets` | 四模式常量、标签 / 说明、`normalizeVideoAspect`（未知 / 缺失回退 `original`）、`nextVideoAspect`、`computeAspectLayout`（纯函数，Node 测试覆盖） |
| `model/Types.ets` | `AppSettings.videoAspect`（默认 `original`，旧设置迁移时归一化） |
| `playback/NativePlayer.ets` | NAPI `setAspect` / `getDecoderInfo` / `hwProbe` / `setSurfaceScaling`；`NativeStartRequest.aspect` |
| `playback/PlayerEngine.ets` | `configureAspect / setAspectMode / getAspectMode / getDecoderInfo / isHardwareVideo`，解码信息与回退文案 |
| `entry/src/main/cpp/kgd_player_native.cpp` | `OH_VideoDecoder` 硬解全链路、`aspectLayoutFor / renderFrame`、`tryInitHwVideo / pumpHwVideo / handleHwFallback`、`probeHwDecodersText` |
| `tools/ui_parts/p1,p3,p7,p8` | 设置草稿 / 持久化 / 设置页卡片、播放器底栏「比例」按钮与 `buildAspectPanel()`、XComponent `onAreaChange`、调试面板画面比例与硬解能力行 |
| `tools/build_native_player.sh` | 追加 `-lnative_media_vdec -lnative_media_codecbase -lnative_media_core` 链接系统 AVCodec 库 |

## 应用内 FFmpeg 软解与音乐 EQ（v1.0.4）

### 为什么需要应用内软解

v1.0.3 真机日志（`KgdPlayer-log-20261225-145622.log`）显示：XComponent Surface 已取得且绑定成功、音频 AVPlayer 正常，但本地 MP4 交给系统 `AVPlayer` 后在 `initialized` 后立即报错（`code=5400105` 系统媒体服务异常；另一个文件为 `13900002` 文件不存在），播放器最终提示「可能不受系统 AVPlayer 解码器支持」。系统 AVPlayer 对本地/直连视频的解码能力在 KaihongOS x86_64 上不可控，且 OHOS 未向 ArkTS 暴露软件解码开关，因此 v1.0.4 在应用内集成了真正的软件解码管线，不再把视频/音频播放成败绑定在系统 AVPlayer 上。

### 原生模块（`kgdplayer_native`）

| 组件 | 说明 |
| --- | --- |
| `entry/src/main/cpp/kgd_player_native.cpp` | NAPI 原生播放器：`create / release / setSurface / openFd / openUrl / play / pause / seek / setVolume / setEq / getState / getPosition / getDuration / getVideoW / getVideoH / getErrCode / getErrMsg / getBuffering / getInfo / version`（版本串 `kgd-napi-ffmpeg/2.0.0 (FFmpeg 9.0.3 + dav1d)`）；以 `napi_module_register`（`nm_modname = "kgdplayer_native"`）注册。 |
| `entry/src/main/cpp/third_party/ffmpeg/` | 交叉编译的 FFmpeg 9.0.3 静态库（`libavformat / libavcodec / libavutil / libswresample / libswscale`）与头文件、`COPYING.LGPLv2.1`（LGPL v2.1，未启用 GPL 组件；`--enable-pic --enable-cross-compile --target-os=linux --arch=x86_64 --extra-cflags="-O2 -fPIC -fvisibility=hidden"`，`--enable-libdav1d --enable-ffnvcodec --enable-nvdec --enable-cuvid --disable-zlib --disable-vulkan`，启用 `file,pipe,http,tcp,udp` 协议、`mov,matroska,avi,mpegts,flv,ogg,mp3,wav,aac,flac,hls,asf,amr,kux` 解复用器（v1.1 重编后新增 `rm`、`mpegps`（MPEG-PS：mpg/mpeg/vob/dat）、`mpegvideo`、`vobsub`、`ape`、`mpc/mpc8`、`tta`、`wv`、`dsf`、`aiff`）、全量常用软解与 NVDEC/CUVID 硬解）。 |
| `entry/src/main/cpp/third_party/dav1d/` | 交叉编译的 dav1d 1.6.0 静态库 `libdav1d.a`（AV1 软解，BSD 2-Clause，`COPYING`）与头文件，供 FFmpeg `libdav1d` 解码器静态链接。 |
| `tools/build_native_player.sh` | 用 OpenHarmony NDK clang++（`--target=x86_64-linux-ohos --sysroot=$N/sysroot`）编译链接 `entry/libs/x86_64/libkgdplayer_native.so`：`-L third_party/ffmpeg/lib -L third_party/dav1d/lib -Wl,--start-group -lavformat -lavcodec -lswresample -lswscale -lavutil -ldav1d -Wl,--end-group -lace_napi.z -lhilog_ndk.z -lnative_window -lohaudio -static-libstdc++`（静态链接 C++ 运行库，不依赖系统 `libc++_shared.so`），`llvm-strip --strip-unneeded`。 |
| `entry/src/main/ets/playback/NativePlayer.ets` | ArkTS 封装：懒加载 `requireNapi('kgdplayer_native', true, 'com.kgd.kgdplayer/entry')`（isAppModule=true 才会在应用 libs 目录查找；缺失/异常只降级不崩溃并记录原因），`start()` 创建会话并绑定已取得的 Surface、EQ、音量，80 ms `setInterval` 轮询状态/进度/错误；`attachSurface / clearSurface / pause / resume / seek / setVolume / applyEq / teardown`；`formatNativeHeaders` 把请求头转为 `K: V\r\n`。 |
| `entry/libs/x86_64/libkgdplayer_native.so` | 12,960,720 字节原生库，hvigor 打包进 HAP 的 `libs/x86_64/`（已在签名后的 HAP 中核对）。 |

### 播放管线

- **打开**：本地文件用 `open()` 得到 fd 后复制为独立 fd 交给 `avio_alloc_context` 自定义 `read/seek`（支持 `AVSEEK_SIZE`），URL 用 `avformat_open_input` + `rw_timeout=15s` + `http` 协议 `headers`；`avformat_find_stream_info` 找最佳视频/音频流（音频优先），设置 `AV_SAMPLE_FMT_S16` 与 `swr` 输出 48 kHz 立体声，推断时长并支持 `startPositionMs` 起始定位。
- **视频**：工作线程 `av_read_frame` → `avcodec_send_packet / receive_frame` → 按 PTS 与音频时钟（有音频时 `firstAudioPts + 已渲染采样数`；纯视频用墙钟）等待 → `sws_scale` 到 RGBA 并按比例 letterbox（黑边填充）→ 通过 `OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId)` 创建窗口，`SET_BUFFER_GEOMETRY / SET_FORMAT(NATIVEBUFFER_PIXEL_FMT_RGBA_8888) / SET_TIMEOUT (300ms)` → `RequestBuffer` → `GetBufferHandleFromNative` → 复制行数据 → `FlushBuffer`。Surface 未就绪时等待重试（约 600 帧后以 `5400105` 报告「应用内软解未取得视频画面 Surface」）。窗口尺寸未由 ArkTS 传入时使用视频帧尺寸，保证 XComponent 首帧可见。
- **音频**：`OHAudio` Renderer（`AUDIOSTREAM_TYPE_RENDERER`、48 kHz、2 声道、`AUDIOSTREAM_SAMPLE_S16LE`、`CH_LAYOUT_STEREO`、`AUDIOSTREAM_USAGE_MUSIC`、`AUDIOSTREAM_LATENCY_MODE_NORMAL`），写回调 `OnAudioWriteData` 从 20 秒环形缓冲取样本，依次进行 **5 段 peaking EQ**（`Biquad`，RBJ Cookbook，Q = 1.0，60 / 230 / 910 / 3600 / 14000 Hz，±12 dB，参数变化时按当前曲线重建滤波器，避免突变爆音）→ 预增益（`eqPreamp`，正增益按峰值 −1/2 dB 衰减）→ 音量，最后限幅到 int16；缓冲耗尽且解复用 EOF 时状态置 `COMPLETED`。初始化失败返回 `5400105` 并回退到 AVPlayer。
- **控制与定位**：`seek` 请求由工作线程处理（`av_seek_frame`，失败回退 `avformat_seek_file`，`AVSEEK_FLAG_BACKWARD`），并 flush 解码器 / swr / 队列；`pause / play` 通过状态与条件变量阻塞/唤醒；`setEq` 与 `setVolume` 线程安全更新，立即作用于后续音频写回调。
- **引擎接入（`PlayerEngine.ets`）**：`start()` 先调用 `runNativeAttempt()`，在 `NativePlayer` 进入 `PLAYING`（或极短媒体直接 `COMPLETED`）时标记 `usingNative` 并返回；启动失败、超时（25 秒无进展 / 28 秒看门狗）或运行期错误会记录 `lastNativeError` 并销毁原生会话，随后按原 `PlaybackAttempts` 计划尝试系统 AVPlayer（直连 / HDR / URL / fdSrc 等），运行期原生错误则走 `onEngineError` 回退链；`pause / resume / seek / setVolume` 在 native 模式下转发给原生模块（`setSpeed` 原生暂不支持，记录日志并保持 1.0×）；`teardownPlayer()` 取消挂起 gate 并释放原生会话。失败说明会同时包含「应用内 FFmpeg 软解失败（[code] msg）」与系统 AVPlayer 的结果。

### 音乐 EQ

- 设置页「音乐 EQ」卡片：开关、9 个预设（默认 / 流行 / 摇滚 / 古典 / 爵士 / 人声 / 重低音 / 电子 / 自定义）、5 段滑块与当前增益摘要；点击预设会自动开启 EQ 并把曲线复制到自定义滑块；拖动滑块自动切到「自定义」并实时下发；「恢复平直」重置为全 0 dB。
- 数据模型 `core/AudioEq.ets` 为纯 TS（无平台依赖），被 `model/Types.ets`（设置字段 `eqEnabled` 默认 `false`、`eqPreset` 默认 `flat`、`eqCustom` 默认 `[0,0,0,0,0]`，`normalizeSettings` 负责夹取/回退）与 `PlayerEngine.configureEq()` 复用；`AudioEq` 通过 `tests/spec/eq.test.js` 覆盖。
- **边界**：音乐 EQ 只作用于应用内 FFmpeg 软解的音频输出；一旦会话回退到系统 AVPlayer，EQ 不生效（设置页与调试面板中均已注明）。这是本版本明确的能力边界，而不是隐藏行为。

### 悬浮窗去外框与「收起」

- `FloatingProtocol.ets`：`FLOAT_CARD_PAD = 0`、`FLOAT_BAR_WINDOW_W/H = 640/84`、`LYRIC_WINDOW_W/H = 620/118`，新增 `FLOAT_BAR_RADIUS = 20`、`LYRIC_RADIUS = 22`。
- `FloatingHost.ets`：`createFloatWindow(name, page, title)` 在 `setUIContent()` 之后调用 `applyTransparentBackground`（透明背景）并 `setWindowShadowRadius(0)` 尝试；窗口显示后调用 `applyRoundedWindowMask(win, radiusVp, size, '显示后')`：按窗口实际 `windowRect`（不符时按请求尺寸重试）生成与卡片圆角一致的圆角异形掩码（`buildRoundedMask`，2×2 子采样）并 `await win.setWindowMask(mask)`，成功后系统禁用窗口投影并归零系统圆角，不再调用 `setWindowCornerRadius()`；仅掩码失败时回退 `applyWindowShape`（`setWindowCornerRadius` + `setWindowShadowRadius(0)` + `setWindowShadowEnabled(false)` 尝试）。成功 / 失败、尺寸、圆角与系统圆角均写 `Float` 日志。
- `pages/FloatBar.ets` / `pages/DesktopLyrics.ets`：根卡片改为 `.width('100%').height('100%')`、`.borderRadius(FLOAT_BAR_RADIUS / LYRIC_RADIUS)`，移除 `.shadow(...)` 与旧的固定内容尺寸，外层 `Stack` 透明且不再留 10 vp 边。
- 「收起」：`p8` 音频播放页 `Text('⌄  收起')` 改调 `collapsePlayer()`（关闭播放浮层、清 `playerMinimized / floatFallbackActive / showTrackPanel / showDebug / showQualityPanel`、不调用 `minimize`、播放继续，记录日志「收起播放器：回到上一级界面（后台继续播放，不触发最小化悬浮条）」）；`p4` 主 Stack 在 `playingDesc !== null && !playerOpen && !playerMinimized` 时渲染底部「正在播放」迷你条（`buildNowPlayingMiniBar()` 在 p7），点击/「展开播放器 ›」调 `reopenPlayer()` 回到播放器；视频页的「⌄ 最小化」仍调用 `closeOverlay()` 走悬浮小条逻辑。

---

## 系统级桌面歌词与最小化悬浮小条（第三轮）

### 实现结构

| 文件 | 职责 |
| --- | --- |
| `floating/FloatingProtocol.ets` | 纯协议：窗口名（`kgdplayer_float_bar` / `kgdplayer_desktop_lyrics`）、页面路径、emitter 事件/命令常量、悬浮条与歌词快照、持久化状态、尺寸（vp）、位置夹取与默认位置、`wantDesktopLyrics()` 判定、命令解析。可被 Node 测试。 |
| `floating/FloatingHost.ets` | 系统悬浮窗宿主（v1.0.3 重写）：`window.createWindow({ name, windowType: TYPE_FLOAT, ctx, decorEnabled: false, title })` → `setWindowTouchable(true)` / `setWindowFocusable(false)` → `setUIContent('pages/FloatBar' / 'pages/DesktopLyrics')` → **之后**设置透明背景 `setWindowBackgroundColor('#00000000')` → `resize` → `moveWindowToGlobal`（失败回退 `moveWindowTo`）→ `showWindow()` → 再补一次透明背景 → `applyRoundedWindowMask`（v1.0.8：与卡片圆角一致的圆角异形掩码 `setWindowMask`，禁用系统投影并归零系统圆角；v1.0.9：失败即置 `rectMode=true` 并 `applyFallbackShape` → `setWindowCornerRadius(0)`，快照 `squareCorners=true` 让页面用直角卡片铺满窗口遮住系统底板）；**隐藏即 `destroyWindow()`**，显示时重建；创建前 `window.findWindow(name)` 清理同名残留；所有窗口操作经 `runExclusive` 串行执行，全程 try/catch 并记录日志；`static destroyAll()` 供 Ability 生命周期清理；读取 `getWindowProperties().windowRect` 持久化位置；错误码映射为中文原因。 |
| `floating/WindowHolder.ets` | `EntryAbility.onWindowStageCreate` 保存主窗口引用，供主页面监听 `windowEvent`（`WINDOW_SHOWN`）与退出时反注册使用；v1.0.7 起再次用于 `minimize()` / `restore()`（延迟 + 令牌防竞态）。 |
| `pages/FloatBar.ets` | 悬浮小条页面（独立 `@Entry`）。订阅 `FloatEvents.BAR_STATE`，发送 `FloatEvents.COMMAND`（`bar.togglePlay` / `bar.previous` / `bar.next` / `bar.seekBack` / `bar.seekForward` / `bar.toggleLock` / `bar.expand` / `bar.close` / `bar.requestState`）。 |
| `pages/DesktopLyrics.ets` | 桌面歌词页面（独立 `@Entry`）。订阅 `LYRIC_STATE`，发送 `lyric.toggleLock` / `lyric.disable` / `lyric.requestState`。 |
| `pages/Index.ets`（`p1…p8.txt` 合并） | 维护快照构建、命令处理（切歌/播放暂停/±10 秒/锁定/展开/停止/关闭歌词；v1.0.3 起 `setTimeout(40ms)` 延后执行并 `floatCmdBusy` 防并发）、可见性协调（单飞循环）、视频画质切换（`pickVideoQuality`）、后台播放保活（`startBackgroundRunning` / `stopBackgroundRunning`）与降级逻辑；v1.0.7 起 `scheduleMinimizeMainWindow()` / `restoreMainWindowIfMinimized()` 延迟最小化与恢复主窗口。 |

- **跨窗口通信**：同一进程内使用 `@kit.BasicServicesKit` 的 `emitter`（字符串事件 ID + JSON 字符串载荷）。悬浮条页面用 `RemoteImage` + 快照内的 `artHeaders` JSON 自行下载封面，不依赖与主页面共享的 `SourceRegistry` 模块状态。页面加载后主动发送 `requestState`，宿主随后重发最新快照，避免首次显示丢状态。
- **拖动**：卡片 `onTouch` 以 `displayX/displayY × densityPixels` 计算位移并 `moveWindowToGlobal()`（详见第四轮）；窗口解析优先 `window.findWindow(窗口名)`，失败时用 `getLastWindow()` + `getWindowProperties().name` 校验。
- **主窗口最小化与恢复（v1.0.7）**：`applyFloatVisibility()` 在系统悬浮小条成功显示后调用 `scheduleMinimizeMainWindow()`，延迟 120 ms 经状态/令牌检查后 `mw.minimize()`（降级为应用内小条时不最小化）；小条隐藏分支在 `hideBar()` 完成后调用 `restoreMainWindowIfMinimized()`，再延迟 140 ms `mw.restore()`（失败回退 `showWindow()`）。主窗口 `windowEvent` 仍只在 `WINDOW_SHOWN` 时触发自动展开并清掉最小化标记（`WINDOW_ACTIVE` 不再监听）。
- **桌面歌词显示条件（`wantDesktopLyrics`）**：设置开启 + 当前为音频 + 播放状态不为 `idle` / `stopped` / `error`；与播放器是否最小化无关。关闭设置、停止播放、切换为视频、播放出错时隐藏。
- **位置与锁定持久化**：`AppStore` 新增 `float_window_state`（px 全局坐标 + `hasBar`/`hasLyric` + 锁定标记）；显示时优先使用保存位置并夹回屏幕可见范围，拖动结束后在隐藏 / 退出 / 切换锁定时读取窗口实际矩形并保存。仅针对默认显示器做边界夹取，多显示器跨屏后可能被夹回主屏（未在真机验证）。
- **尺寸与缩放**：卡片内容 640×84 vp（小条）/ 620×118 vp（歌词），窗口与卡片同尺寸（`FLOAT_CARD_PAD = 0`，无透明留边）；宿主用 `display.getDefaultDisplaySync().densityPixels` 换算为 px 后 `resize` / `moveWindowToGlobal`，圆角异形掩码按同一密度把 `FLOAT_BAR_RADIUS=20` / `LYRIC_RADIUS=22` vp 换算为像素。
- **权限与签名**：`module.json5` 声明 `ohos.permission.SYSTEM_FLOAT_WINDOW`（`system_grant` / `system_basic`）；`tools/sign_kgdplayer.sh` 在生成的 profile 中写入 `acls.allowed-acls = ["ohos.permission.SYSTEM_FLOAT_WINDOW"]`。本地 `apl = normal` + ACL 的 profile 是否能通过真机权限校验**未在真机验证**；失败时自动降级并提示。

---

## 第五轮修复（v1.0.3）：悬浮窗白底 / 展开关闭无响应与闪退 / 视频 Surface 握手 / 画质调节

### 真机问题与根因判断（基于 1.0.2 真机反馈与代码审计）

用户提供的 1.0.2 真机日志（`KgdPlayer-log-20261225-141525.log`）只有 14:15:10 启动与 14:15:25 导出记录，没有任何播放、悬浮窗或错误日志，因此无法从日志直接看到崩溃栈；以下根因由 1.0.2 代码路径审计得出，修复均为防御性重构，**仍需真机验证**。

| 现象 | 代码层原因 | 1.0.3 修复 |
| --- | --- | --- |
| 悬浮窗卡片后面有白色矩形底 | `FloatingHost.createFloatWindow()` 在 `setUIContent()` **之前**调用 `setWindowBackgroundColor('#00000000')`；SDK 文档说明该设置必须在 `setUIContent` 生效后才起作用，否则窗口保留默认浅色背景 `#FFF0F0F0`（深色模式 `#FF1A1A1A`） | `setUIContent` 之后设置透明背景，`showWindow()` 后再补设一次；页面根节点本身保持 `#00000000` |
| 点「展开」「关闭」无反应，随后应用卡死 / 直接退出 | 悬浮窗命令在悬浮窗页面的点击 / 触摸派发栈里同步触发主页面 `expandPlayer()` / `stopAndClosePlayer()`：前者调用主窗口 `restore()`（仅 PC 自由窗口模式支持，失败回退 `showWindow()`），后者在 `syncFloats()` 里 `minimize()` 悬浮窗；主窗口 `windowEvent` 还监听 `WINDOW_ACTIVE`，每次焦点变化都可能重入 `expandPlayer()`；同时脚本化的 `minimize()`/`restore()` 与悬浮窗窗口操作交错进行 | **彻底移除主窗口 `minimize()` / `restore()`**（主窗口保持原位，展开/关闭只改页面状态并销毁悬浮小条）；命令改为 `setTimeout(40ms)` 延后到触摸派发结束后执行并 `floatCmdBusy` 去重；`windowEvent` 只响应 `WINDOW_SHOWN`；悬浮窗操作经 `runExclusive` 串行化，全程 try/catch + `Float` 日志 |
| 退出应用重新打开闪退、打开其他应用同样闪退，只能重启系统 | 悬浮窗以 `minimize()` 隐藏而非销毁，进程被系统回收 / 杀死后仍可能在窗口管理器留下孤儿 `TYPE_FLOAT` 全局窗口，后续应用启动或窗口创建都会受影响；应用在后台没有长时任务保活，更容易被冻结 / 回收 | 隐藏即 `destroyWindow()`（显示时重建），创建前 `window.findWindow(name)` 清理同名残留；`EntryAbility.onWindowStageDestroy` / `onDestroy` 调用 `FloatingHost.destroyAll()`；播放期间申请 `AUDIO_PLAYBACK` 连续任务保活（需 `ohos.permission.KEEP_BACKGROUND_RUNNING`，失败仅记录日志不影响播放） |
| 视频仍无法播放（播放器 8 秒后报 `-2001`/一直准备中） | 视频画面只依赖 `XComponent.onLoad` 回调里读取一次 `getXComponentSurfaceId()`；对纯 `SURFACE` 类型的 `XComponent` 该回调不保证在 Surface 就绪后触发，取到空 ID 后不再重试，播放器在 `initialized` 等 Surface 8 秒后失败 | `VideoSurfaceController extends XComponentController` 覆盖 `onSurfaceCreated(surfaceId)` 直接上报 Surface；`onLoad` 触发后按 120 ms 间隔最多重试 40 次读取 Surface ID；`attachSurface` 幂等去重（记录 `attachedSurfaceId`），`stopAndClosePlayer` 时清空 |
| 需要按画质调节 / 本地无法硬解时用服务端硬解 | 1.0.2 转码参数写死 1920×1080 / 12 Mbps，用户无法选择 | 新增 `core/PlaybackQuality.ets`（六档画质 + 参数映射 + 当前生效档位），设置页与播放器底栏均可切换，切换后立即以新档位重新请求服务端转码；本地硬解失败仍由 `FallbackPolicy` 自动切到服务端转码 / 硬解 |

### 画质档位与转码参数

| 档位 | 标签 | 分辨率上限 | 视频码率 | 总码率上限 | Emby / Jellyfin 参数 | Plex 参数 |
| --- | --- | --- | --- | --- | --- | --- |
| `auto`（默认） | 自动 | 不限制（跟随片源） | 服务端决定 | 16 Mbps | `MaxStreamingBitrate=16000000` | `maxVideoBitrate=16000` |
| `2160p` | 2160P | 3840×2160 | 20 Mbps | 25 Mbps | `MaxWidth=3840&MaxHeight=2160&VideoBitRate=20000000&MaxStreamingBitrate=25000000` | `maxVideoBitrate=25000&videoResolution=3840x2160` |
| `1080p` | 1080P | 1920×1080 | 12 Mbps | 16 Mbps | `MaxWidth=1920&MaxHeight=1080&VideoBitRate=12000000&MaxStreamingBitrate=16000000` | `maxVideoBitrate=16000&videoResolution=1920x1080` |
| `720p` | 720P | 1280×720 | 6 Mbps | 8 Mbps | `MaxWidth=1280&MaxHeight=720&VideoBitRate=6000000&MaxStreamingBitrate=8000000` | `maxVideoBitrate=8000&videoResolution=1280x720` |
| `480p` | 480P | 854×480 | 2.5 Mbps | 4 Mbps | `MaxWidth=854&MaxHeight=480&VideoBitRate=2500000&MaxStreamingBitrate=4000000` | `maxVideoBitrate=4000&videoResolution=854x480` |
| `360p` | 360P | 640×360 | 1.2 Mbps | 2 Mbps | `MaxWidth=640&MaxHeight=360&VideoBitRate=1200000&MaxStreamingBitrate=2000000` | `maxVideoBitrate=2000&videoResolution=640x360` |

说明：Emby / Jellyfin 的「服务端硬解」取决于**服务器**是否开启硬件编码（`EnableHardwareEncoding` 与 NVENC / QSV / VAAPI / AMF 等配置），客户端能做的是请求服务端转码并指定编码（H.264 / AAC）、分辨率与码率上限；服务器开启硬件编码时，转码就由其硬件编码器完成。Plex 的 `maxVideoBitrate` 以 kbps 计。

### 新增 / 修改文件

| 文件 | 修改 |
| --- | --- |
| `core/PlaybackQuality.ets`（新增） | 纯逻辑：`VideoQualities`、`VIDEO_QUALITY_IDS`、`DEFAULT_VIDEO_QUALITY='1080p'`、`videoQualityInfo/label/detail`、`normalizeVideoQuality`、`nextVideoQuality`、`embyQualityParams`、`plexQualityParams`、`setActiveVideoQuality/activeVideoQuality` |
| `model/Types.ets` | `AppSettings.videoQuality`（默认 `1080p`，`normalizeSettings` 用 `normalizeVideoQuality` 归一化旧设置） |
| `core/EmbyClient.ets` | 转码 URL 的 `MaxWidth/MaxHeight/VideoBitRate/MaxStreamingBitrate` 改由 `embyQualityParams(activeVideoQuality())` 生成；徽标显示 `服务端转码/硬解 · H.264 / AAC · 1080P`；日志记录转码画质 |
| `core/PlexClient.ets` | 转码 URL 的 `videoResolution/maxVideoBitrate` 改由 `plexQualityParams(activeVideoQuality())` 生成；版本头升级为 `1.0.3` |
| `floating/FloatingHost.ets`（重写） | 透明背景在 `setUIContent` 之后设置；隐藏即销毁、显示重建；创建前 `findWindow` 清理同名残留；`runExclusive` 串行化；`static destroyAll()`；全流程日志与错误映射 |
| `entryability/EntryAbility.ets` | `onWindowStageDestroy` / `onDestroy` 调用 `FloatingHost.destroyAll()` |
| `pages/Index.ets`（`p1…p8.txt`） | 移除主窗口 `minimize()` / `restore()` 与 `systemMinimized`；`setTimeout` 延后 + `floatCmdBusy` 防并发处理悬浮窗命令；`WINDOW_SHOWN`-only 自动展开；`VideoSurfaceController`（`onSurfaceCreated`）+ `tryAttachSurface` 重试；`AUDIO_PLAYBACK` 后台保活；视频画质状态与 `pickVideoQuality`、设置页与播放器画质面板；调试面板新增「视频画质」 |
| `module.json5` | 新增 `ohos.permission.KEEP_BACKGROUND_RUNNING` |
| `core/ApiParsing.ets` / `tools/sign_kgdplayer.sh` / `AppScope/app.json5` / `entry/oh-package.json5` / `model/ReleaseNotes.ets` | 版本升级为 `1.0.3 / 1000003`，新增 1.0.3 更新日志 |
| `tests/` | 新增 `quality.test.js`（6 项）；`release.test.js` 更新版本、文件清单与 1.0.3 关键实现断言；`apiparsing.test.js` 认证头版本更新；`run_tests.sh` 加入 `PlaybackQuality.ets` |

---

## 第四轮修复（v1.0.2）：视频解码加固与悬浮窗透明度 / 拖动

### 视频解码加固（`playback/PlayerEngine.ets` + `playback/PlaybackAttempts.ets` + `core/HlsPreflight.ets` + `playback/HlsPlaylist.ets`）

- **多尝试启动**：`buildPlaybackAttempts(isLocal, isAudio, isHls, queryAuth, preferHdr)` 生成尝试计划：
  - 本地文件：`fd`（`fdSrc`）。
  - 音频：`media` 标准模式；URL 自带鉴权参数（`api_key` / `apikey` / `X-Plex-Token` / `access_token` / `token` / `auth`）时追加 `url` 兼容模式；音频不请求 HDR。
  - 视频：HLS 且 URL 自带鉴权 → 先 `url`（不经过 `MediaSource` 预下载）再 `media`；直连且自带鉴权 → `media` 再 `url`；其它 → `media`；若开启「优先请求 HDR」最后追加 `media + preferredHdr=true`（标准模式一律先以 HDR=false 尝试，避免 SDR 显示器 / 虚拟机上 `prepare` 卡住）。
  - 每次尝试创建独立的 `AVPlayer` 并绑定 `stateChange` / `error` 等监听；通过 `AttemptGate` 汇聚「成功 / 显式错误 / 超时」三种结果。
- **超时看门狗**：`setMediaSource` / `url` / `fdSrc` 8 秒未完成、`prepare` 16 秒未进入 `prepared`、视频 `initialized` 后 8 秒仍无可用 Surface，均判定当前尝试失败并自动进入下一次尝试（`5400106` 与 Surface 不可用 `-2001` 直接跳过剩余尝试），所有尝试失败后才回调 `onError` 交给三级回退链。
- **Surface 握手**：`attachSurface(surfaceId)` 在播放器已处于 `initialized` 且尚未 `prepare` 时立即绑定并 `prepare()`，迟到/重复的 `onLoad` 只记录 Surface；不再因空的 `surfaceId` 永久停在「正在准备播放…」。
- **HLS 预检**：`preflightHlsUrl(requestUrl, headers, provider)` 带请求头 GET m3u8（超时 8 秒），`probeHlsPlaylist()` 校验并区分主/媒体播放列表，主播放列表用 `resolveUrlAgainst()` 把首个变体解析为绝对地址、`appendQueryParams()` 补齐鉴权参数；媒体播放列表保持原地址；预检失败（网络错误 / 非 2xx / 非 m3u8）记录日志后仍用原始地址尝试。
- **可观测性**：每次尝试与状态变化写入 `Playback` 日志（含尝试序号、模式、错误码与 message）；解码信息面板新增「解码尝试 / 视频画面 / 最近错误」。
- **已知边界**：以上改动仅经过编译与纯逻辑单测（`PlaybackAttempts`、`HlsPlaylist`），**未在真机验证**是否覆盖 KaihongOS 系统解码器的真实失败原因；若仍失败，请通过「设置 → 导出脱敏日志」提供 `Playback` 日志（已包含错误码与尝试信息）。

### 悬浮窗透明度与拖动（`floating/FloatingProtocol.ets` + `FloatingHost.ets` + `pages/FloatBar.ets` + `pages/DesktopLyrics.ets`）

- **透明度**：`AppSettings.floatOpacity`（默认 `0.5`，归一化夹取到 `0.2–1.0`，旧设置缺省 50%）；设置页「播放设置」新增「悬浮窗透明度」滑块（20%–100%，步进 5%），修改即保存并推送新快照；`FloatBarSnapshot.opacity` / `DesktopLyricSnapshot.opacity` 随快照发送，系统级悬浮窗卡片背景使用 `rgba(16, 24, 43, opacity)` / `rgba(16, 26, 48, opacity)`，应用内降级浮层同样使用该透明度。
- **修复无法拖动**：
  - `FloatingHost.createFloatWindow()` 在创建窗口后显式 `setWindowTouchable(true)`（`applyFloatChrome()` 中也补一次），确保 `TYPE_FLOAT` 窗口能收到 `onTouch`。
  - `FloatBar` / `DesktopLyrics` 不再调用 `startMoving()`：卡片根节点 `onTouch` 在 `Down` 记录 `TouchObject.displayX/displayY` × `densityPixels`（px）与窗口当前 `windowRect.left/top`；`Move` 用 `dragWindowTo()` 计算并夹取位置后调用 `moveWindowToGlobal()`（失败回退 `moveWindowTo()`）；`Up` 发送 `{"cmd":"bar.dragEnd","x":..,"y":..}` / `{"cmd":"lyric.dragEnd",...}`，主页面 `onFloatDragEnd()` 再次夹取后写入 `float_window_state`。
  - 锁定状态（`snap.locked`）下不开始拖动；`bar.toggleLock` / `lyric.toggleLock`、展开、关闭、切歌等按钮命令保持不变。

---

## 影视播放回退链（第三轮重做）

`playback/FallbackPolicy.ets`（纯函数，可单测）定义三级阶段与决策：

| 阶段 | 含义 | 实现 |
| --- | --- | --- |
| ① `direct` 本地硬解 / 直连 | 系统 `AVPlayer` 解码器（优先硬件解码）播放本地文件或远端直连流；本地文件走 `fdSrc`，远端走 `remote.playback(item, false)` 的静态直链 | 现有 `PlayerEngine` + `EmbyClient` / `PlexClient` / `FnosClient` / `NavidromeClient` 直连解析 |
| ② `server` 服务端转码 / 硬解 | 由媒体服务器转为 H.264 / AAC 的 HLS 流；服务器可使用其自身硬件转码器（Emby/Jellyfin/Plex 服务器配置决定） | `remote.playback(item, true)`：Emby `/Videos/{id}/master.m3u8`（`AllowVideoStreamCopy=false` / `AllowAudioStreamCopy=false` / `BreakOnNonKeyFrames=true`），Plex `/video/:/transcode/universal/start.m3u8`（`directPlay=0&directStream=0`） |
| ③ `local_soft` 本机软解 | 应用内软件解码器接管 | 预留 `LocalSoftDecoder.register(provider)` 接入点；**当前构建探测结果为不可用**（`LocalSoftDecoder` 如实返回 `当前构建未集成应用内软件解码器（FFmpeg / libmpv），AVPlayer 也不提供软件解码开关`） |

决策规则（`decideFallback(input)`）：

1. 仅当错误属于解码 / IO / 超时 / 系统媒体服务类才进入回退；错误码 `5400107`（音频输出被占用）与 `5400108`（音频焦点被占用）**不触发**转码回退，直接结束并给出针对性提示。
2. 当前为 ①，若为非音频、非本地、`canTranscode`、设置开启「直连失败时自动切换服务端转码 / 硬解」且未尝试过 ② → 返回 `retry_server`（直连地址解析失败与播放器解码失败都走此规则，toast 文案区分原因）。
3. 否则（或在 ② 再次失败后）：若 `LocalSoftDecoder.isAvailable()` 且尚未尝试 ③ → 返回 `retry_local_soft`；当前构建探测为不可用，因此直接 `give_up` 并在日志/错误文案中注明「本机软解不可用」。
4. `give_up` 时由 `buildPlaybackFailureMessage()` 生成面向用户的说明：原始错误 + 错误码 + `回退链：① … → ② … → ③ …` 的逐级状态 + 下一步建议（本地文件建议转 MP4；服务端转码失败建议检查服务器 ffmpeg/硬件转码与转码权限，并可导出脱敏日志；未开启自动回退时提示可手动「切换转码播放」；无转码能力的源建议改用 Emby/Jellyfin/Plex 等）。
5. 播放器手动「切换转码播放 / 改用直连」仍可用；`retryCurrent()` 会把当前模式作为新一轮回退链起点（重试服务端转码时已视作尝试过 ②）。

**如实边界**：OHOS ArkTS SDK 的 `AVPlayer` / `PlaybackStrategy` 没有硬件/软件解码切换字段，`AVTranscoder` 同样没有软件解码开关；本机也没有 OHOS x86_64 的 FFmpeg/libmpv 静态库产物。因此第 ③ 级目前是**被评估、被记录、被明确告知不可用**的阶段，而不是已实现的解码器；应用仍不包含任何应用内软件解码器，也不宣称「全格式本地硬解」。系统 `AVPlayer` 在无硬件解码器时可能自动选用系统内置软解，但这不属于应用内「本机软解」，应用不做保证。

**本轮静态审计一并修复**：

| 位置 | 修改 |
| --- | --- |
| `core/PlexClient.ets` | 直连流请求头补齐 `X-Plex-Product` / `X-Plex-Version` / `X-Plex-Client-Identifier` / `X-Plex-Device` / `X-Plex-Device-Name` / `X-Plex-Platform` / `X-Plex-Language` / `Accept: */*`（AVPlayer 直接请求时也能带上 Plex 客户端身份）；版本号（`X-Plex-Version`）当前为 `1.0.3`；转码徽标改为「服务端转码/硬解 · H.264 / AAC」；清理重复字段并记录解析日志。 |
| `core/EmbyClient.ets` | 转码徽标改为「服务端转码/硬解 · H.264 / AAC」；记录解析播放地址日志（脱敏 URL、`transcode`、`hls`、`canTranscode`）。 |
| `core/ApiParsing.ets` | Emby 认证头 `Version="1.0.3"`（同步更新测试断言）。 |
| `pages/Index.ets`（`p3.txt`） | `startPlayback` / `onEngineError` 接入 `decideFallback`；切歌时忽略旧播放器 `stopped` 事件避免回退判断与悬浮窗闪烁；解析失败同样走三级策略；错误文案由 `buildPlaybackFailureMessage` 统一生成。 |
| `pages/Index.ets`（`p8.txt`） | 解码信息面板新增「回退阶段 / 本机软解 / 悬浮窗」状态行；重试会重置后续回退尝试。 |

---

## 脱敏日志导出（第三轮）

- **记录内容**：`AppLog`（`core/Log.ets`，纯逻辑可单测）维护 600 条内存环形缓冲，并镜像到 `hilog`（`core/LogExport.ets` 的 `HilogSink`）。埋点包括：
  - `Http`：每次 `httpFetch` 的方法、脱敏 URL、HTTP 状态码、耗时；图片等二进制请求记为 `D` 级。
  - `Provider`：媒体源连接成功 / 失败（来源类型、名称、脱敏 URL、错误文本）。
  - `Emby` / `Plex`：播放地址解析（`item`、`transcode`、`hls`、`canTranscode`、脱敏 URL）。
  - `Playback`：播放失败（阶段、错误码、原因、`provider`、`item`、`audio`、`transcode`、`canTranscode`、徽标）、每次回退决策与最终错误、本机软解能力探测、最小化 / 展开 / 停止、歌词加载、重试 / 切换转码。
  - `Float`：悬浮窗宿主初始化（屏幕尺寸/密度）、创建 / 显示 / 隐藏 / 降级原因（201/801/1300004 等）、主窗口最小化 / 恢复、主窗口事件收起小条。
  - `UI`：启动（版本、已配置源数量、本机软解可用性）、退出。
  - `Export`：导出开始 / 成功（文件名）、写入失败、导出对话框失败。
- **脱敏规则（写入缓冲前执行一次，导出时再次防御性执行）**：`LogSanitizer.redact()` 依次处理：
  1. 完整 URL → `scheme://<server>/path?<redacted>`（主机、端口、`user:pass@`、全部查询参数被去除）；
  2. `Bearer <token>` → `Bearer ***`；
  3. 键值型敏感字段（`Authorization`、`X-Emby-Token`、`X-Plex-Token`、`X-API-Key`、`X-Api-Token`、`api_key`、`apikey`、`access_token`、`refresh_token`、`token`、`password` / `passwd` / `pwd`、`secret`、`client_secret`、`session_id` 等，兼容 `:` / `=` 与可选引号，包括 `Token="…"` 形式）→ `键: ***`；
  4. 裸 IPv4（含可选端口）→ `<server>`；
  5. 常见 TLD 的域名（含端口）→ `<server>`；
  6. 32 位及以上十六进制串 → `***`。
  普通诊断文本（错误码、版本号、格式名、`TYPE_FLOAT` 等）保持原样；KgdPlayer 自身的 `Version="1.0.3"`、`Client="KgdPlayer"` 保留。
- **导出流程**：设置页「诊断日志 → 选择位置并导出」→ `picker.DocumentViewPicker(ctx).save(options)`，`newFileNames = ['KgdPlayer-log-YYYYMMDD-HHmmss.log']`、`fileSuffixChoices = ['log']`；用户在系统保存对话框中自选目录与文件名；返回 URI 后用 `fileIo.openSync(uri, READ_WRITE | CREATE | TRUNC)` → `fileIo.writeSync(fd, text)` → `closeSync` 写入。取消（空结果或部分取消失败码）提示「已取消导出」；失败会显示原因并写入日志。
- **导出文件格式**：头部含 `KgdPlayer 1.0.3（1000003）脱敏诊断日志`、导出时间、平台、设备（脱敏）、说明、条数/上限；正文逐行 `[YYYY-MM-DD HH:mm:ss.SSS] 级别/标签: 消息`，首尾以 `----- 日志开始/结束 -----` 包裹。
- **边界**：日志仅保存在内存与用户主动导出的文件中，不自动上传；应用重启后内存缓冲清空。跨窗口 `FloatBar` / `DesktopLyrics` 页面的网络错误不直接写日志，但主页面记录其创建、显示、隐藏与降级。

---

## 媒体源支持矩阵

| 入口 | 实际协议 | 认证方式 | 浏览 / 播放 | 「全部歌曲」 | 服务端转码回退 | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| Emby | Emby REST API | 用户名+密码，或 API Key | 影视库、首页、搜索、播放、进度上报 | ✅ 分页音频条目 | ✅ HLS H.264/AAC | 主适配器 |
| Jellyfin | Emby 兼容 API | 同上 | 同上 | ✅ | ✅ | 复用 Emby 适配器 |
| Plex | Plex Media Server API | `X-Plex-Token` | 媒体库、首页、搜索、播放、进度上报 | ✅ 音乐 section | ✅ 通用转码器（HLS） | 不支持 plex.tv OAuth 登录 / PIN 授权 |
| Navidrome | Subsonic API 1.16.1（JSON） | 用户名+密码，salted MD5 Token | 专辑、艺人、歌曲、搜索、播放、歌词 | ✅ `search3` 分页，回退 `getRandomSongs` | —（音频直连） | 支持 OpenSubsonic 结构化歌词与回退 LRC |
| 飞牛影视 | 飞牛影视自有 `/v/api` 协议（5666 / 8005） | `Authorization` + `Cookie: Trim-MC-token` + `Authx` 签名（`x-trim-client: web/616`） | 媒体库、条目 / 季 / 集、搜索、play/info + stream、media/range 原画直连（或网盘 play/play）、进度上报 | —（返回空列表） | —（不请求服务端转码） | 见下方「飞牛影视说明」 |
| 极空间影视 | Emby 协议 | 同 Emby | 同 Emby | ✅ | ✅ | 需在极空间 App 中开启 Emby 服务后填写地址 |
| KinoFlow | Emby 兼容服务器 | 同 Emby | 同 Emby | ✅ | ✅ | 填写 KinoFlow 提供的 Emby 地址 |
| 绿联云影视 | **仅 Emby 兼容地址** | 同 Emby | 同 Emby | ✅ | ✅ | 不原生直连 9443，见下方「绿联说明」 |

### 飞牛影视说明

- **官方文档现状**：飞牛应用开放平台（developer.fnnas.com）目前只开放文件授权 / 页面路由等系统能力，**没有公开影视 API 文档**；官方帮助中心只说明 Infuse / VidHub 通过 8005 端口的「其他 Jellyfin」接入，但 v1.7 实测该兼容层能登录却读不到飞牛影视的媒体库条目。因此 v1.8 撤回 Jellyfin 兼容接入，改为按飞牛 Web 端 / 官方播放器使用的自有 `/v/api` 协议实现（协议细节来自开源社区对飞牛 Web 客户端与播放器的抓包分析）。
- **鉴权**：`POST /v/api/v1/login`（`{username,password,app_name:"trimemedia-web"}`，请求带 `Authx` 签名）；部分版本改用 `POST /v/api/v2/user/loginByPassword`（密码 sha256）。成功后将 token 写入 `Authorization: <token>` 与 `Cookie: Trim-MC-token=<token>`，并附带 `x-trim-client: web`、`x-trim-client-version: 616`；每个请求计算 `Authx: nonce=…&timestamp=…&sign=md5(apiKey_path_nonce_ts_md5(payload)_apiSecret)`。响应统一为 `{code,msg,data}`，`code==0` 成功，`code==-2` 自动重新登录后重试一次；图片经 `SourceRegistry` 附加同样的鉴权头。
- **地址**：`http://NAS:5666`（fnOS Web）或 `http://NAS:8005`（影视服务端口）均可，未写端口默认 8005，并自动在 5666 / 8005 / 协议互换等候选地址间尝试；`/v` 等末尾路径会被去掉。
- **接口**：`GET /v/api/v1/mediadb/list`（媒体库）、`POST /v/api/v1/item/list`（`ancestor_guid` / `parent_guid`，`tags.type` 显式枚举 `Movie/TV/Directory/Video/LiveChannel`）、`GET /v/api/v1/play/list`（继续观看）、`GET /v/api/v1/search/list?q=`、`GET /v/api/v1/season/list/{guid}` / `episode/list/{guid}`、`POST /v/api/v1/play/info` + `POST /v/api/v1/stream`、`GET /v/api/v1/media/range/{media_guid}`（原画直连，支持 Range）、`POST /v/api/v1/play/play`（网盘直连 play_link）、`POST /v/api/v1/play/record`（进度上报）、`GET /v/api/v1/sys/img{path}`（图片）。
- 不枚举全部歌曲（飞牛影视仅视频），不请求服务端转码。

### 绿联云影视说明

- 绿联影视中心 9443「媒体库服务」是仅对特定客户端开放的**未公开私有加密协议**，没有公开文档，本应用**不提供 9443 原生直连**，也不虚构该能力。
- 应用内的「绿联云影视」入口只接受 Emby 兼容地址；若没有兼容地址，可使用系统本地挂载 +「本地媒体」播放，或在设置中配置自定义封面/歌词 API 辅助其他来源。

---

## 解码与格式边界（如实说明）

应用内已内置 **FFmpeg 9.0.3 + dav1d 1.6.0** 软件解码器与 NVDEC / 系统 AVCodec 硬解路径（见上文「原生模块」与「应用内 FFmpeg 软解」章节），系统 `AVPlayer` 仅作为应用内解码整体失败后的兜底。仍不宣称「全格式硬解」：硬解仅在设备具备对应硬件与驱动时生效，其余格式回退应用内软解。v1.1 重编 FFmpeg 9.0.3 后已补全 **RealMedia（`.rm / .rmvb`，RV10/20/30/40 + RealAudio 1.0/2.0/Cook/SIPR）**、**MPEG-PS（`.mpg / .mpeg / .vob / .dat`，MPEG-1/2 视频 + MP2/AC-3）**、MOV/AVI 旧编码（Cinepak、SVQ1/SVQ3、MS Video1、Indeo 2–5、DV、H.261、RPZA、QuickTime RLE）与 `.ape / .wv / .tta / .aiff / .dsf / .mpc` 音频；仍因 `--disable-zlib` 未编入 `tscc / flashsv / flashsv2 / zmbv` 等依赖 zlib 的解码器，PGS（`hdmv_pgs_subtitle`）图形字幕也不支持解码（会被跳过，不影响正片）。

| 能力 | 实现方式 | 实际边界 |
| --- | --- | --- |
| 容器 / 编码 | `AVPlayer` + `XComponent` Surface | 代码覆盖 MP4、MKV、MOV、AVI、TS、WebM 等封装与 H.264、H.265/HEVC、VP9、AV1 等编码的播放路径，但能否播放**完全取决于设备系统解码器**；不支持的格式会进入回退链（服务端转码仅 Emby 兼容源 / Plex 可用），最终给出逐级失败说明 |
| HDR / 杜比视界 | 创建 `AVPlayer` 时设置 `PlaybackStrategy.preferredHdr` | 仅为**偏好请求**；是否真正输出 HDR10 / HLG / 杜比视界取决于设备、显示链路、系统解码器与媒体源提供的流，应用不做保证 |
| 杜比全景声 / DTS | 交给系统解码器 / 音频通路 | 设备不支持时可能无声、降混或直接播放失败；Emby/Plex 源可改用服务端转码（AAC）回退 |
| 网络流 | `media.createMediaSourceWithUrl(url, headers)` + `await setMediaSource(src, strategy)` | 设置 `preferredBufferDuration`（5–120 秒，默认 20）与 `preferredHdr`；HLS 显式设置 `APPLICATION_M3U8` MIME；**未设置** `preferredWidth` / `preferredHeight` 分辨率偏好 |
| 本地文件 | `fileIo.openSync` → `fdSrc` | 由系统解码器直接读取本地文件；无本地转码/软解，失败时说明「本地硬解失败 → 无服务端转码 → 本机软解不可用」并建议转为 H.264 + AAC MP4 |
| 音乐格式 | `AVPlayer` + `AVMetadataExtractor` | 覆盖系统解码器支持的 MP3、FLAC、WAV、AAC、M4A、OGG、OPUS 等；本地文件可提取歌名/歌手/专辑/时长/封面；无服务端转码 |
| 播放回退链 | `FallbackPolicy` 状态机 + Emby/Jellyfin/Plex 服务端转码 | ① 本地硬解/直连 → ② 服务端转码/硬解 → ③ 本机软解（当前构建不可用）；自动回退每次加载最多进入 ② 一次；音频输出/焦点类错误不触发回退 |
| 悬浮小条 / 桌面歌词 | 系统级 `WindowType.TYPE_FLOAT` 悬浮窗口 + 应用内降级浮层 | 依赖 `SYSTEM_FLOAT_WINDOW` 权限（ACL）与设备支持；真机行为未验证；失败时自动降级为应用内浮层并提示 |

---

## 自定义封面与歌词 API

在「设置 → 自定义封面与歌词 API」中配置并保存：

- **封面 URL 模板**，例如 `https://example.com/cover?title={title}&artist={artist}`。配置后优先于媒体源自带封面；远程图片请求由 `RemoteImage` 组件携带自定义请求头下载并缓存（最多 64 张 `PixelMap`）；系统悬浮小条通过快照内 `artHeaders` JSON 传入同一请求头。
- **歌词 URL 模板**，例如 `https://example.com/lyric?id={id}&title={title}`。响应可以是原始 LRC 文本，也可以是 JSON（自动读取 `lrc` / `lyrics` / `lyric` / `data` / `content` 字段）；配置后优先于服务端歌词。
- **自定义请求头名称 / 值**：默认 `X-API-Key`，值可留空；仅随自定义 API 请求发送，不会附加到媒体服务器请求。
- 占位符 `{title}`、`{artist}`、`{album}`、`{id}` 在发送前会做 `encodeURIComponent` 编码；未知占位符保持原样。

---

## 安装

产物：`dist/KgdPlayer-1.1-kaihong-x64.hap`（**本地签名包**，含 `libs/x86_64/libkgdplayer_native.so`，`verify-app` 校验通过，**未在真机验证**）。

```bash
# 设备已开启开发者模式并连接时（本机当前无设备，未执行）
hdc install "dist/KgdPlayer-1.1-kaihong-x64.hap"
```

说明：

- 签名使用 `~/kgd-deps/ohos-signing` 中的本地 OpenHarmony 签名材料（应用证书别名 `kgddesk`），由 `tools/sign_kgdplayer.sh` 临时生成绑定 `com.kgd.kgdplayer` 的 provisioning profile（`os_integration` / `release` / `normal` 级别，`version-name = 1.1`，`version-code = 1001000`，`acls.allowed-acls = ["ohos.permission.SYSTEM_FLOAT_WINDOW", "ohos.permission.WINDOW_TOPMOST"]`）。脚本引用了本机既有的根证书/Profile 模板与开发用密码常量，仅适用于本机开发环境，请勿在公开环境复用这些口令。
- `verify-app` 输出了 `verify permission sign success`，但**带 `SYSTEM_FLOAT_WINDOW` ACL 的本地签名 profile 在 KaihongOS 真机上能否被授予该权限未验证**；失败时应用自动降级为应用内悬浮层。
- 本地签名证书未被设备信任列表收录时，设备可能拒绝安装；此时需使用与设备匹配的正式签名材料重新运行 `tools/sign_kgdplayer.sh` 或使用 DevEco Studio 自动签名。

---

## 构建

环境：DevEco Studio（含 OpenHarmony SDK、`hvigorw`、JDK 21、Node）。

```bash
export JAVA_HOME=$(/usr/libexec/java_home -v 21)
cd KgdPlayer
hvigorw assembleHap --no-daemon -p product=default -p buildMode=release
# 产物：entry/build/default/outputs/default/entry-default-unsigned.hap
```

- **原生软解 / NVDEC 模块**（v1.9 起流缓存 / 真硬解探测 / 首帧锚定见下文「视频本地缓存与 v1.9 解码修复」；v1.8 起 FFmpeg 9.0.3 静态库启用 `--enable-libdav1d --enable-ffnvcodec --enable-nvdec --enable-cuvid --disable-vulkan --disable-zlib`，静态链接 `entry/src/main/cpp/third_party/dav1d/lib/libdav1d.a`（dav1d 1.6.0，AV1 软解）；NVDEC 运行时通过 dlopen 加载宿主 `libcuda.so` / `libnvcuvid.so`，无 NVIDIA 驱动时自动回退）：`entry/libs/x86_64/libkgdplayer_native.so` 由 `bash tools/build_native_player.sh` 生成（需要 OpenHarmony SDK 26.0.0 native 工具链、`entry/src/main/cpp/third_party/ffmpeg/lib/*.a` 与 `entry/src/main/cpp/third_party/dav1d/lib/libdav1d.a`）。修改 `kgd_player_native.cpp` 后请重新运行该脚本再 `hvigorw assembleHap`；hvigor 会把 `entry/libs/<abi>/*.so` 打包进 HAP 的 `libs/<abi>/`（可在 `unzip -l` 中确认）。FFmpeg 静态库如丢失，可按本节「应用内 FFmpeg 软解与音乐 EQ」中的 configure 参数重新交叉编译（`--enable-pic` 必需，否则链接报 `R_X86_64_PC32 ... recompile with -fPIC`；另需 `-fvisibility=hidden` 或 `-fPIC` 以允许共享库链接 PC-relative 重定位）。 v1.1 重新编译 FFmpeg 9.0.3 的完整脚本在 `~/kgd-ffmpeg9/build.sh`（源码 `https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz`，nv-codec-headers 来自 `codeload.github.com/FFmpeg/nv-codec-headers`，dav1d 1.6.0 与 ffnvcodec 的 `.pc` 放在 `~/kgd-ffmpeg9/pkg`，`PKG_CONFIG_LIBDIR` 指向该目录；`--enable-demuxer` 在旧清单上补 `rm,mpegps,mpegvideo,vobsub,ape,mpc,mpc8,tta,wv,dsf,aiff`，`--enable-decoder` 补 RV10/20/30、RealAudio、SVQ、DV、GSM、DSD、MPC 等，`--enable-parser` 补 `cook,dvdsub`）。
- `local.properties`（未纳入版本管理）需指向本机 SDK：
  `sdk.dir=/Users/<user>/Library/OpenHarmony/Sdk`。
- 若工程位于包含中文或空格的路径下，`hvigor` 的打包/签名步骤可能异常；本次交付是在 ASCII 副本（`~/kgd-kaihong-player`）中完成构建的，`rsync` 同步时需排除 `local.properties` 与构建/依赖目录。
- `entry/src/main/ets/pages/Index.ets` 是主界面单文件（由 `tools/ui_parts/p1.txt` … `p8.txt` 顺序拼接而成）；修改界面时请编辑分片后重新拼接（只改合并文件会在下次拼接时丢失；`tests/spec/release.test.js` 会校验两者完全一致）：

```bash
cat tools/ui_parts/p1.txt tools/ui_parts/p2.txt tools/ui_parts/p3.txt tools/ui_parts/p4.txt \
    tools/ui_parts/p5.txt tools/ui_parts/p6.txt tools/ui_parts/p7.txt tools/ui_parts/p8.txt \
    > entry/src/main/ets/pages/Index.ets
```

- 第三轮新增的独立页面 `pages/FloatBar`、`pages/DesktopLyrics` 已在 `entry/src/main/resources/base/profile/main_pages.json` 注册；`module.json5` 的权限列表包含 `ohos.permission.SYSTEM_FLOAT_WINDOW`。

### 签名

```bash
bash tools/sign_kgdplayer.sh <unsigned.hap> dist/KgdPlayer-1.1-kaihong-x64.hap
```

脚本流程：按模板生成 `kgdplayer-profile.json`（写入版本 `1.1/1001000` 与 ACL `ohos.permission.SYSTEM_FLOAT_WINDOW`、`ohos.permission.WINDOW_TOPMOST`）→ `sign-profile` 生成 `kgdplayer.p7b` → `sign-app`（`-mode localSign -compatibleVersion 20 -signCode 1`）→ `verify-app` 并输出大小与 SHA-256。

---

## 自动化测试

纯逻辑模块（`Types`、`ReleaseNotes`、`TextCodec`、`Lrc`、`ApiParsing`、`Log`、`PlaybackQuality`、`FloatingProtocol`、`FallbackPolicy`、`LocalSoftDecoder`、`PlaybackAttempts`、`HlsPlaylist`、`PlayInfo`、`VideoCache`、`DecodeMode`、`MusicCache`、`LanCast`）不依赖任何平台 API，可用 SDK 自带 TypeScript 编译器编译后在 Node 中直接运行测试：

```bash
bash tests/run_tests.sh
```

当前结果：**178 项测试全部通过**（约 0.5 秒）：

| 测试文件 | 项数 | 覆盖内容 |
| --- | --- | --- |
| `tests/spec/textcodec.test.js` | 17 | MD5/SHA-256 标准向量与多字节 UTF-8、LRC 解析与定位、模板替换、设置归一化（含 `floatOpacity` 默认 50% / 20%–100% 夹取 / 旧设置补齐）等 |
| `tests/spec/apiparsing.test.js` | 17 | Emby/Plex/fnOS/Subsonic 解析与鉴权（Emby 认证头版本已同步为 `1.0.3`）等 |
| `tests/spec/logging.test.js` | 8 | URL 主机/查询脱敏、Token/密码/Authorization/`Token="…"` 脱敏、裸 IP 与域名脱敏、长十六进制串、普通文本保持、请求头脱敏、环形缓冲上限、sink 转发与异常隔离、导出报告格式与二次脱敏 |
| `tests/spec/fallback.test.js` | 10 | 三级回退决策（直连→服务端→本机软解）、关闭自动回退/不可转码/本地/音频/已尝试等分支、音频焦点错误不触发回退、失败说明逐级文案、`LocalSoftDecoder` 如实不可用与预留 provider 注册 |
| `tests/spec/floating.test.js` | 10 | 窗口名/事件/命令唯一性、窗口尺寸与阴影留白、位置夹取、默认位置（小条右下/歌词顶部居中/小屏夹取）、保存位置恢复、`wantDesktopLyrics` 状态矩阵、命令序列化解析、透明度默认值与夹取、`dragWindowTo` 拖动夹取、`dragEnd` 上报序列化 / 解析 |
| `tests/spec/playback.test.js` | 6 | `isSelfAuthenticatedUrl` 查询鉴权识别、`buildPlaybackAttempts` 本地/音频/HLS/直连/HDR 计划、`probeHlsPlaylist` 主/媒体/非法播放列表、`resolveUrlAgainst` 绝对/协议相对/根路径/相对路径、`appendQueryParams` 补参与保留、`resolveHlsPlaybackUrl` |
| `tests/spec/quality.test.js` | 6 | 画质档位列表与递减的分辨率 / 码率上限、`normalizeVideoQuality` 缺省 `auto`、`nextVideoQuality` 轮转、`embyQualityParams`（自动仅限总码率 / 1080P / 360P / 非法值回退）、`plexQualityParams`（kbps 码率与 WIDTHxHEIGHT）、`activeVideoQuality` 设定与归一化、设置项 `videoQuality` 默认 `auto` / `qualityAutoResetV28` 一次性重置 / 非法值归一化 |
| `tests/spec/v11.test.js` | 2 | v1.1：内置 FFmpeg 9.0.3 静态库包含 RealMedia（`ff_rm_demuxer`）/ MPEG-PS（`ff_mpegps_demuxer`）/ `vobsub` / `ape` / `wv` / `dsf` 等解复用器与 RV10/20/30、RealAudio 1.0/2.0、Cook、SVQ1/SVQ3、DV、H.261、MS Video1、GSM、Nellymoser、WMA Lossless/Voice、DSD、MPC、CAVS 等解码器，保留 libdav1d / NVDEC / H.264 / HEVC / VP9；原生 `.so` 体积与版本串 `kgd-napi-ffmpeg/2.4.0`、README 说明同步 |
| `tests/spec/v20.test.js` | 4 | v2.0 修复：电影海报不再回退 `item.tag`、首帧 120 ms 轮询（无固定 16 s 回调）、`isHardwareVideo` 前缀判断、原生 `MappedWinBuf` / `acquireWinBuffer` / `flushWinBuffer` / `SWS_FAST_BILINEAR` / 布局键清屏 / `framesDropped` / `renderMs` / 快速探测参数 / `utf8TruncateBytes` / `kgd-napi-ffmpeg/2.3.0` |
| `tests/spec/videocache.test.js` | 7 | 视频本地缓存：模式默认 `disk` 与 `memory`/`disk`/`off` 归一化、`videoCacheDefaultDisk` 一次性迁移、磁盘上限默认 1024 MB / 夹取 512–2048 / 512 步进、`planVideoCache` 仅放行 HTTP 直连非 HLS 且拒绝本地/HTTPS/m3u8、`AppSettings` 新字段默认值与旧设置规范化、原生 `StreamCache` / `unlink` / `pread` / `pwrite` / 真硬解探测（无 SOFTWARE 候选）/ `hwCodecKnownFailed` / 首帧 `startupFrame`/`firstFeed` / `kgd-napi-ffmpeg/2.3.0` / `getRenderStats` 新字段、16 秒首帧看门狗、设置页「缓冲/预加载」与「磁盘缓存限制」UI |
| `tests/spec/v21.test.js` | 5 | v2.1：解码信息三项（`PlayInfo` 输出 `解码引擎：/码率：/播放方式：`，`p8` 不再含旧诊断行）、Emby/Plex/飞牛码率字段来源、`parseFnosQualities` 与 `selectFnosQuality` 选档（auto/1080p/720p/480p/360p 取最低档/放宽码率/空数组/`fnosResolutionHeight`）、`FnosClient` 服务端转码契约（`stream.qualities` → `play/play` H.264/AAC → `preset.m3u8` 同源校验、`_no_display_`、`non_fatal_errno`、网盘 CDN 直链优先、忽略 `media.quit` 清理）、默认值 `disk`/`1024`/`auto` 与迁移标记 |
| `tests/spec/v22.test.js` | 8 | v2.2：音乐缓存默认值 / 归一化 / 512 MB 步进与标签、`planMusicCache` 仅放行 HTTP 直连音频、`planMusicEvictions` 最旧优先腾退（含预留空间）、`AppSettings.musicCacheEnabled/musicCacheLimitMB` 默认与规范化、`ApiParsing` 单集 `seriesId/seasonId/seasonNumber`、LAN 投放协议（SSDP 请求 / 响应解析、AVTransport 设备描述与控制地址解析、DIDL / SOAP 报文、Seek 时间、MIME 猜测、可投放 URL 判断）、`p1/p3/p4/p7/p8` 含播放列表 / 上一集下一集 / 小窗拖动缩放置顶 / 投放 / 字幕层 / 半透明面板与 `HitTestMode.Transparent`、原生 mode 3 持久音乐缓存与字幕解码符号、`NativePlayer` / `PlayerEngine` / `MusicCacheStore` / `LanCastClient` 接入与 `WINDOW_TOPMOST` 权限 |
| `tests/spec/v23.test.js` | 12 | v2.3：桌面级视频小窗协议（`VIDEO_NAME/VIDEO_PAGE/VIDEO_STATE`、12 个 `video.*` 命令唯一性、窗口尺寸常量、默认快照、`hasVideo/videoX/Y/W/H` 持久化字段、`defaultVideoPosition` 右下角默认位置与小屏夹取）、`video.surface` / `video.dragEnd` / `video.resizeEnd` 序列化与解析（含非法载荷拒绝）、`FloatingHost` 视频小窗方法 / hooks / 不含 `.minimize()`、`VideoMini.ets` 表面控制器 / 拖动 / 缩放 / 图标 / 命令发送、`main_pages.json` 注册 `pages/VideoMini`、`p1/p3` 小窗进入 / 退出 / 最小化 / 主 surface 重绑 / 全部 `VIDEO_*` 命令、`p8` 解码信息无轨道列表与说明、图标按钮与 `bindPopup` 悬停提示及 19 个 SVG 图标存在、`p7` 视频缓存占用与清空、`VideoCacheStore` 与 `videoCacheUsageLabel`、原生音乐部分缓存（`.meta` / `persistHave_` / `localPartial_` / `music-offline` / `music-partial` / `ftruncate` / `vcachePath_`）、README/TESTING 版本声明 |
| `tests/spec/v24.test.js` | 5 | v2.4：悬浮小条分支在视频小窗激活时不再恢复主窗口（`!videoMiniFloat && !videoMiniWanted` 守卫）、`scheduleMinimizeForVideoMini` 不依赖 `videoMiniWanted`、`verifyMainWindowMinimized`（`getWindowStatus()` 校验与重试）、`RemoteImage` 等比解码（`getImageInfo` / `boxW` / `Math.min` / 无固定 960×540 目标）、`posterMode` 模糊背景 + 右侧 `Contain` 海报、`p4` `heroPosterOnly` / `w=500→w=1280` / 文字宽度 54% / 继续观看改用 `backdropFor`、版本 2.4 / 2004000 契约 |
| `tests/spec/v25.test.js` | 4 | v2.5：取消置顶切普通窗口（`desktopMiniNormal` / `enterNormalMiniWindow` / `switchFloatMiniToNormalWindow` / `switchNormalMiniToFloatWindow` / 主窗口 `setWindowDecorVisible` + `resize` + `moveWindowTo` / 拖动缩放置换 / `p7` 100% 铺满）、关闭小窗返回播放界面续播（`closeVideoMiniToPlayer` / `VIDEO_CLOSE` / `p8` 小窗 ✕）、顶栏移除 minimize/stop 改单一 `closeplay` 图标并 `stopAndClosePlayer`、全屏（`ic_fullscreen(_exit)`、`videoFullscreen`、`maximize(ENTER_IMMERSIVE)` / `recover` / 全屏布局、`GestureGroup` 双击、`onRootKeyEvent` Enter 2054/2119 + Esc、根节点 `kgdPlayerRoot` 焦点） |\n| `tests/spec/v27.test.js` | 4 | v2.7/v2.8：全屏显式几何（`applyFullscreenChrome` 仅 `setWindowDecorVisible` / `applyFullscreenFrame` `getWindowLimits` + `w.resize(tw, th)` + `w.moveWindowTo(0, 0)` / 不再调用 `setWindowLayoutFullScreen` / `setWindowSystemBarEnable` / `maximize`）与退出校验恢复（`restoreAfterFullscreen` / `applyFullscreenRestoreRect` / `rectsNear` / `attempt < 4` / `fullscreenRestoreSeq`）、主窗口最小化前记录矩形与桌面小窗展开全屏还原（`minimizedMainRect` / `restoreMainWindowIfMinimized(after?)` / `applyRestoredMainRect(...done?)` / `exitMiniWindow(afterRestore?)` / `leaveNormalMiniWindow(after?)` / `expandMiniToFullscreen` 回调 / `windowRectToken`）、Emby 仅直连契约（无 `negotiateTranscode` / `PlaybackInfo` / `StartTimeTicks` / `master.m3u8`，`/Videos/{id}/stream?static=true`）、码率阶梯与按片源动态菜单（4K 8 档 + 1080p 12 档、`videoQualityMenuIds`、`p8` 滚动面板） |
| `tests/spec/v29.test.js` | 2 | v2.9：软件解码 / 缩放双线程流水线（`RenderJob` / `renderThread_` / `renderLoop` / `enqueueRenderFrame` / `startRenderThread` / `stopRenderThread` / `firstFrameSubmitted_` / `renderGen_` 世代号、两份 `startRenderThread(); worker_ = std::thread(...)`、`cleanup()` 先停渲染线程、`item.frame = nullptr` 所有权移交、工作线程不再内联 `renderFrame(item.frame)`）、4K 重片源自适应缩放与播放统计（`fastScale_` / `swsFastMode_` / `SWS_SCALE_POINT` / `dd >= 4 && dd * 12 > (dr + dd)` / `videoW_ * videoH_ >= 1920*1080*2` / `switchFastScale` / `decodeAvgUs_` / `fetchedBlocks()` / `audioTmp_` 复用 / `播放统计：` 日志 / 重新编译的 `libkgdplayer_native.so` > 13,030,000 B） |
| `tests/spec/v28.test.js` | 4 | v2.8：Emby / Jellyfin 原画直连（`directItems` 清除 `transcodable`、`playback` 忽略转码参数、`isHls/transcoded/canTranscode` 均为 false、`static=true` 直连 URL、画质 / 转码按钮仅在 `canSwitchMode()` 显示）、设置页删除画质区块与 `qualityAutoResetV28` 一次性重置为 `auto`、全屏仅切换标题栏 + 系统上限内显式几何 + 全流程日志（`applyFullscreenChrome` / `applyFullscreenFrame` / `setVideoFullscreen` / `restoreAfterFullscreen` / `applyFullscreenRestoreRect`）、小窗展开全屏等待主窗口矩形还原（`applyRestoredMainRect` 的 `done` 回调 / `restoreMainWindowFromNormalMini(after?)` / `leaveNormalMiniWindow(after?)` / `enterFullscreen(160)`） |
| `tests/spec/release.test.js` | 7 | 版本常量 `1.0.3/1000003`、更新日志内容与顺序（1.0.3 / 1.0.2 / 1.0.1 / 1.0.0）、`app.json5`/`module.json5`（含 `KEEP_BACKGROUND_RUNNING`）/`main_pages.json`/签名脚本一致性、`Index.ets` 与 `p1…p8` 完全一致、v1.0.3 关键实现存在性（`destroyWindow` 替代 `minimize()`、透明背景在 `setUIContent` 之后、`findWindow`、`runExclusive`、`FloatingHost.destroyAll`、`handleFloatCommand`、`VideoSurfaceController.onSurfaceCreated`、`tryAttachSurface`、`startBackgroundRunning`、`pickVideoQuality`、`embyQualityParams`/`plexQualityParams`、Index 不再含 `.minimize()` / `restoreMainWindow`）、禁止 `any`/`enum`/索引签名、README/TESTING 版本与「未在真机验证」声明 |
| `tests/spec/v26.test.js` | 4 | v2.6：退出全屏恢复全屏前尺寸（`fullscreenRestoreRect` / `captureWindowRect` / `applyFullscreenRestoreRect` 校验 + `resize` + `moveWindowTo` + 最多 3 次重试 / `recover` 失败回退 / `fullscreenRestoreSeq` 丢弃过期复核）、小窗一键全屏（`expandMiniToFullscreen` / `VIDEO_EXPAND` / `p8`「⛶ 全屏」+ 双击 / `onRootKeyEvent` 小窗 Enter + Esc 退出 / `VideoMini.ets` 双击手势与 `kgdMiniRoot` Enter 键）、原生流畅优化（`QueuedVideoFrame` / `kVideoQueueAhead` / `enqueueVideoFrame` / `pumpVideoFrames` / `clearVideoQueue`、`scaleFrameRgba` + `sws_alloc_context` + `sws_scale_frame` + `c.threads` + 回退 legacy、`winMapCache_` / `releaseWinMaps` 不再逐帧 `munmap`）、`Index.ets` 与原生库存在性 |

详见 [`docs/TESTING.md`](docs/TESTING.md)。

---

## 已知限制与未验证项

**未在真机验证（重要）**：本机 `hdc list targets` 为空，没有 KaihongOS 真机或模拟器。以下内容仅通过编译、签名和纯逻辑测试验证，**未经实际运行验证**：

- **v1.1 新增封装 / 解码器（本轮新增）**：重编 FFmpeg 9.0.3 后，RMVB / RM、MPG / MPEG / VOB / DAT 等此前无法播放的视频在真机上的解复用、解码与音画同步（尤其 RV40 + Cook 的 1080p RMVB 软解性能），以及 `.ape / .wv / .tta / .aiff / .dsf / .mpc` 音频的本地 / 网络播放；原生库由 13,042,752 增至 13,637,152 字节对安装与启动耗时的影响。

- **v2.9 流畅度优化（上一轮，待真机确认）**：双线程解码 / 渲染管线在 KaihongOS 真机上的实际帧率提升与线程调度（渲染线程与 FFmpeg 解码线程争用 CPU 时是否稳定）、首帧与音画同步是否受影响、进入小窗 / 全屏 / 切 Surface 时渲染线程的切换是否正确；自适应缩放触发阈值（2 秒内丢帧 ≥ 4 且 > 1/12）在重片源上是否及时触发、`SWS_SCALE_POINT` 缩放后的画面观感是否可接受；「播放统计」与「性能自适应」日志在真机日志中的实际数值。

- **v2.8 全屏尺寸还原、Emby 直连与设置精简（上一轮，待真机确认）**：退出全屏后窗口是否回到全屏前的尺寸与位置（仅 `setWindowDecorVisible` + `getWindowLimits()` 限制下的 `resize` / `moveWindowTo` 在 KaihongOS 桌面上是否生效、260 ms × 4 次复核是否足够）；桌面悬浮小窗 / 未置顶普通小窗展开全屏后退出是否回到进入小窗前的窗口矩形（`applyRestoredMainRect` 的 `done` 回调是否在窗口真正恢复后才触发）；Emby / Jellyfin 原画直连的起播速度、拖动定位与解码兼容性（是否仍由服务器提供原文件、是否需要 `static=true` 之外的参数）；设置页移除画质区块后旧设置是否一次性迁移为「自动」；飞牛影视 / Plex 画质面板与转码入口是否仍正常显示。

- **v2.7 全屏尺寸还原与 Emby 服务端转码（已由 v2.8 取代）**：v2.7 的 `setWindowLayoutFullScreen` / `setWindowSystemBarEnable` 全屏路径与 Emby `StartTimeTicks` 服务端转码已按用户反馈在 v2.8 中删除 / 重写，相关条目不再适用。

- **v2.2 视频播放增强与音乐缓存（本轮新增）**：首页 Hero 改为 16:9 后的实际观感（不同窗口宽度下的高度 / 滚动位置）；音乐缓存持久文件在应用缓存目录的实际写入、命中与「容量满时清除最早缓存」（`fileIo.listFileSync/statSync/unlinkSync/accessSync` 在 KaihongOS 上的行为，mtime 作为最近访问时间是否随 `touchFile` 更新）；原生 `StreamCache` mode 3 边播边写与 `music-cached` 只读复用的正确性；内置文本字幕解析器在 subrip / ASS / mov_text / WebVTT 实际片源上的时间轴与文本清洗效果，`mov_text` / ASS 的包 PTS 与文本内时间是否一致，PGS / VobSub 等图形字幕不支持（会提示不支持该字幕流）；音轨切换后的音画同步与 `doSeek` 续播；小窗口化的拖动、右下角缩放、`setWindowTopmost(true)` 置顶在 KaihongOS 上是否被 `WINDOW_TOPMOST` ACL 授予（未授权时只在应用内显示小窗、不置顶），小窗中 XComponent 画面尺寸变化后的画面比例；视频投放的 SSDP 组播发现（部分路由器 / 系统会屏蔽 1900 端口组播或需要 IGMP）、设备描述解析、`SetAVTransportURI` + `Play` 在真实电视 / DLNA 接收端上的兼容性，以及投放后本机暂停的状态提示；

- HAP 在 KaihongOS 桌面上的安装、启动、窗口布局与 2in1 适配；
- **v1.2 视频硬解与画面比例（本轮新增，均未在真机跑过）**：`OH_AVCodec_GetCapabilityByCategory(mime,false,HARDWARE)` 在 KaihongOS x86_64 上是否列出 H.264 / HEVC 等硬解器；`OH_VideoDecoder_CreateByName / Configure / SetSurface / Prepare / Start` 是否成功；同步 API（`QueryInputBuffer / GetInputBuffer / PushInputBuffer / QueryOutputBuffer / RenderOutputBuffer`）的实际行为、首帧 8 秒与 EOS 6 秒看门狗阈值是否合适；硬解器能否把画面正确直绘到 XComponent Surface（`PIXEL_FORMAT=AV_PIXEL_FORMAT_SURFACE_FORMAT`）、`SetScalingModeV2`（`SCALE_FIT_V2 / SCALE_CROP_V2 / NO_SCALE_CROP_V2 / SCALE_TO_WINDOW_V2`）在硬解与系统 AVPlayer 路径上是否真正改变输出比例；硬解失败回退 FFmpeg 软解并 `seek` 续播是否无缝、是否会出现短暂黑屏 / 花屏 / 音画不同步；FFmpeg 软解 RGBA 路径四种比例（原始等比例 / 铺满 / 平铺 / 拉伸）的实际观感与性能；`XComponent onAreaChange` 上报的 vp 尺寸经 `vp2px` 换算后与 Surface 缓冲尺寸是否一致（若不一致，`original` 会出现比例偏差，请通过导出日志中的 `setSurface(... wPx×hPx)` 与画面截图反馈）；
- **系统级悬浮窗**：`window.createWindow({ windowType: TYPE_FLOAT })`、`setUIContent` 加载独立悬浮页面、`showWindow`/`minimize` 复用、`setWindowTouchable(true)` 后 `onTouch` 是否能收到触摸、按 `displayX/displayY` 坐标 `moveWindowToGlobal()` 手动拖动与夹取、`setWindowFocusable(false)` 不抢焦点、透明背景与圆角阴影在真机上的实际表现；
- **v1.0.3 悬浮窗修复**：`setUIContent` 之后 `setWindowBackgroundColor('#00000000')` 在 KaihongOS 真机上是否彻底消除白色窗口底（若系统仍保留不透明窗口底，需要系统侧透明窗口能力）；隐藏即 `destroyWindow()`、显示重建、`findWindow` 清理残留、`FloatingHost.destroyAll()` 在 Ability 销毁时能否在真机上彻底清理 `TYPE_FLOAT` 窗口；点击「展开」「关闭」与应用内降级浮层同路径在真机上不再卡死 / 退出的实际效果；`AUDIO_PLAYBACK` 后台长时任务（`startBackgroundRunning`）在 KaihongOS 桌面上是否被授予、是否弹出常驻通知；
- **v1.0.3 视频 Surface 握手与画质**：`VideoSurfaceController.onSurfaceCreated` 回调与 `getXComponentSurfaceId()` 轮询在真机上能否取到 Surface（若系统仍不回调则需要检查 XComponent 是否被布局 / 是否可见，播放器最小化时宿主透明度为 0 但保持挂载）；画质档位参数（`MaxWidth/MaxHeight/VideoBitRate/MaxStreamingBitrate`、`videoResolution/maxVideoBitrate`）在真实 Emby / Jellyfin / Plex 服务器上是否正确生效，以及服务器硬件编码开关是否已启用；
- **v1.0.2 透明度与拖动修复**：设置滑块 → 快照推送 → 悬浮窗背景 `rgba` 透明度刷新的链路；手动拖动后 `bar.dragEnd` / `lyric.dragEnd` 上报、主页面夹取并写入 `float_window_state` 的持久化效果；锁定状态禁止拖动的实际交互；
- **`SYSTEM_FLOAT_WINDOW` 权限**：`system_basic` 权限通过本地 `apl = normal` + profile ACL 的签名包在真机上是否被授予；未授权/不支持时降级为应用内浮层与 toast 提示的实际路径；
- **主窗口最小化与恢复**：最小化后音频/视频是否继续播放、悬浮小条按钮（暂停/切歌/±10 秒/锁定/展开/停止）是否生效、从系统任务栏/Dock 恢复主窗口时 `windowEvent` 是否按预期触发并收起小条、跨显示器拖动后的位置恢复；
- **桌面歌词**：播放音乐时独立悬浮歌词窗的显示/隐藏时机、拖动/锁定/关闭命令往返、快照推送与歌词行同步的实时性；
- **三级回退链**：`onEngineError` / 解析失败触发的服务端转码重试、回退文案、日志导出内容在真实 Emby/Jellyfin/Plex 服务器与真实解码错误码下的效果；
- **v1.0.2 视频解码加固**：多种尝试顺序（`media` / `url` / HDR / `fd`）在 KaihongOS 真机 AVPlayer 上的实际成功率、`setMediaSource`（8 秒）/ `prepare`（16 秒）/ Surface（8 秒）超时阈值是否合适、HLS 预检拿到的绝对变体地址是否可被 AVPlayer 及其分片请求正常播放（分片请求仍需服务器在 m3u8 条目中带鉴权参数，或依赖 Cookie，本版本未改写播放列表内容）；「视频还是无法解码」的真实根因是否已彻底解决仍**无法确认**（没有真机错误码与导出的 Playback 日志）；
- **脱敏日志导出**：`DocumentViewPicker.save` 在 KaihongOS 桌面上的保存对话框、返回 URI 与 `fileIo.openSync/writeSync` 写入是否成功；取消操作返回码；
- `AVPlayer` 对各类封装/编码的真实解码、HLS `.m3u8` 播放、`XComponent` Surface 首帧渲染、播放结束/错误状态机；
- HDR / 杜比视界 / 杜比全景声 / DTS 的实际输出；
- Emby、Jellyfin、Plex、Navidrome、飞牛影视、极空间、KinoFlow、绿联兼容入口与真实服务器的联调（登录、分页、`allSongs` 枚举、搜索、播放地址、转码 HLS、Plex 直连请求头、进度上报、歌词接口等）；
- 多源同时连接时各源真实会话/令牌的行为、聚合首页的排序与去重结果；
- 本地文件选择器、`AVMetadataExtractor` 与本地条目进入队列/悬浮条的实际交互。

**设计上的已知限制**：

- **无应用内软解（旧说明，v1.0.4 起已内置 FFmpeg 软解）**：`LocalSoftDecoder` 仅保留为能力探测与预留注册点；应用内解码实际由原生 FFmpeg 9.0.3（+ dav1d）完成。
- **Plex 直连请求头**：已补齐 Plex 客户端身份头，但是否满足真实 Plex 服务器的全部客户端校验要求未验证。
- **绿联云影视 9443**：私有加密协议无公开文档，不提供原生直连（见上）。
- **飞牛影视原生 API**：按社区逆向的 mediasrv 0.9.8 契约与开源客户端对飞牛 Web/播放器协议的分析实现，存在系统升级后失效的风险；v2.1 起支持服务端转码（`stream.qualities` → `play/play` H.264/AAC HLS `preset.m3u8`，`media.quit` 结束会话），**未在真机验证**，失败自动回退原画直连；网盘媒体（`direct_link_qualities`）只走 CDN 直链；`allSongs()` 返回空列表。
- **Plex**：只支持服务器地址 + `X-Plex-Token`，不实现 plex.tv 账号 OAuth/PIN 登录。
- **HTTP 明文流量**：`module.json5` 的 `security.network.cleartextTrafficPermitted` 字段被本机 hvigor schema 校验拒绝，因此当前模块配置未声明明文流量策略；通过 `http://` 访问局域网媒体服务器是否受系统默认策略限制，**未在真机验证**。若真机无法访问 `http://` 源，需要升级构建工具链或改用 `https://`。
- **视频本地缓存范围**：仅支持应用内解码的 `http://` 渐进式直连流；HLS / 服务端转码流、本地文件、`https://` 不缓存；磁盘缓存为播放期间临时文件（创建即 `unlink`），上限限制单次播放的临时文件大小；实际缓存命中与磁盘读写性能**未在真机验证**。
- **本地 URI 持久化**：未实现 `fileShare.persistPermission`，应用重启后本地文件可能需要重新选择授权；列表条目仍会保留但读取可能失败。
- **HDR 仅请求偏好**：`PlaybackStrategy.preferredHdr` 不代表设备一定输出 HDR；未设置 `preferredWidth` / `preferredHeight`。
- **安全存储**：媒体源密码、Token、自定义 API Key 通过系统 `preferences` 持久化，未额外接入加密密钥库；日志写入与导出均脱敏，解码信息面板隐藏查询参数与请求头值。悬浮小条快照通过进程内 emitter 传递封面请求头 JSON（不落盘、不写日志）。
- **多显示器**：悬浮窗位置只按默认显示器尺寸夹取，拖到副屏后再次显示可能被夹回主屏。
- **单源歌曲枚举上限**：Emby 兼容源与 Navidrome 各最多请求 4 页 × 500 条（上限 2000 首/源）；Plex 按音乐 section 全量遍历，实际耗时与服务器响应有关。
- **编译警告**：构建存在大量 “API is supported since SDK version 7/9 … compatible SDK 6.0.0(20)” 提示，属于目标 API 版本与兼容版本差异的警告，不阻断构建；`ArkTS:ERROR` 为 0。
- **签名脚本**：`tools/sign_kgdplayer.sh` 为本机开发脚本，引用了 `~/kgd-deps/ohos-signing` 的本地材料；在其他机器上需替换为对应签名材料。

---

## 目录结构

```
KgdPlayer/
├── AppScope/                         # 应用级配置与图标（bundleName com.kgd.kgdplayer，versionName 1.1 / versionCode 1001000）
├── entry/
│   └── src/main/
│       ├── module.json5              # 2in1 入口模块、权限声明（INTERNET / GET_NETWORK_INFO / SYSTEM_FLOAT_WINDOW / KEEP_BACKGROUND_RUNNING）
│       ├── resources/base/profile/main_pages.json # pages/Index、pages/FloatBar、pages/DesktopLyrics
│       └── ets/
│           ├── entryability/EntryAbility.ets      # 主窗口创建并写入 MainWindowHolder、销毁时清理系统悬浮窗（FloatingHost.destroyAll）
│           ├── model/
│           │   ├── Types.ets         # 数据模型、9 种源注册表、设置、播放模式、队列索引、格式化与容错 JSON 读取
│           │   └── ReleaseNotes.ets  # 版本常量 1.1/1001000 与更新日志（关于页展示）
│           ├── core/
│           │   ├── HomeModel.ets     # 首页纯逻辑：背景墙 30 分钟轮换、Hero 推荐排序、媒体库分栏、列表分页（v1.0.10）
│           │   ├── TextCodec.ets     # MD5 / SHA-256 / 模板 / 签名排序纯函数
│           │   ├── Lrc.ets           # LRC 解析、时间定位
│           │   ├── ApiParsing.ets    # Emby / Plex / fnOS / Subsonic 纯解析与签名
│           │   ├── Http.ets          # 网络请求封装 + 脱敏请求日志埋点
│           │   ├── Log.ets           # 内存环形日志缓冲、脱敏规则、导出文本（纯逻辑）
│           │   ├── LogExport.ets     # hilog 镜像、DocumentViewPicker 保存对话框 + fileIo 写入
│           │   ├── HlsPreflight.ets   # HLS(m3u8) 预检：带请求头 GET、解析变体绝对地址并补齐鉴权参数
│           │   ├── PlaybackQuality.ets # 视频画质档位（自动/2160P…360P）→ Emby/Plex 转码参数、当前生效档位（纯逻辑）
│           │   ├── EmbyClient.ets    # Emby/Jellyfin 及所有兼容入口（分页 allSongs、原画直连播放，v2.8 起不再服务端转码）
│           │   ├── PlexClient.ets    # 音乐 section allSongs、通用转码器 start.m3u8（按画质档位）、直连请求头、版本 1.0.3
│           │   ├── FnosClient.ets    # 飞牛影视原生 API（allSongs 返回空）
│           │   ├── NavidromeClient.ets # Subsonic API（search3 分页 + getRandomSongs 回退）
│           │   ├── Provider.ets / ProviderFactory.ets / Registry.ets
│           │   ├── Store.ets         # preferences 持久化（含悬浮窗位置/锁定状态）
│           │   └── LocalMedia.ets    # 本地文件选择与元数据提取
│           ├── floating/
│           │   ├── FloatingProtocol.ets # 悬浮窗协议/快照/命令/几何与可见性纯函数
│           │   ├── FloatingHost.ets     # TYPE_FLOAT 全局悬浮窗创建/显示/销毁（隐藏即销毁）/串行操作/静态清理/错误映射
│           │   └── WindowHolder.ets     # 主窗口引用
│           ├── playback/
│           │   ├── PlayerEngine.ets     # AVPlayer 状态机、多尝试启动与超时看门狗、Surface 绑定、轨道、错误映射
│           │   ├── PlaybackAttempts.ets # 播放尝试计划（fd / url / media + HDR）纯函数
│           │   ├── HlsPlaylist.ets      # m3u8 探测、URL 解析、查询参数补齐纯函数
│           │   ├── FallbackPolicy.ets   # 三级回退决策与失败说明（纯逻辑）
│           │   └── LocalSoftDecoder.ets # 本机软解能力探测（当前如实不可用，预留 register 接入点）
│           ├── components/           # RemoteImage（全局并发上限 4，v1.0.10）/ MediaCard / LibraryCard / HomePosterCard / ResumeCard
│           └── pages/
│               ├── Index.ets         # 主界面与降级浮层（由 tools/ui_parts 拼接）
│               ├── FloatBar.ets      # 系统级悬浮小条页面（@Entry）
│               └── DesktopLyrics.ets # 系统级桌面歌词页面（@Entry）
├── tools/
│   ├── sign_kgdplayer.sh             # 本地签名与校验脚本（1.0.3 + SYSTEM_FLOAT_WINDOW ACL）
│   └── ui_parts/p1..p8.txt           # Index.ets 分片源
├── tests/
│   ├── run_tests.sh                  # 复制 .ets→.ts、tsc 编译、Node 测试（含 HomeModel 等纯逻辑模块）
│   └── spec/*.test.js                # 178 项单元测试（含 v11.test.js 2 项、videocache.test.js 7 项、v20.test.js 4 项、v21.test.js 5 项、v22.test.js 8 项、v23.test.js 12 项、v24.test.js 5 项、v25.test.js 4 项、v26.test.js 4 项、v27.test.js 4 项、v28.test.js 4 项、v29.test.js 2 项）
├── design/
│   ├── icon/                         # SVG 源、各尺寸 PNG、图标预览页
│   ├── preview/kgdplayer-preview.html # 单文件交互预览（含系统级悬浮窗、日志导出、更新日志）
│   └── screenshots/                  # 8 张 Chrome 渲染的设计预览图（非真机截图）
├── docs/TESTING.md                   # 测试说明与第三轮手工检查清单
├── dist/KgdPlayer-1.1-kaihong-x64.hap      # 本地签名包（未在真机验证）
├── dist/KgdPlayer-1.1-unsigned.hap         # 未签名包
└── README.md
```

---

## 校验信息

```
文件:   dist/KgdPlayer-1.1-kaihong-x64.hap
大小:   15,597,604 字节（未签名包 15,433,625 字节）
SHA-256: 1c98411e9dc52575f7697c25dc1a897259265a5d9a9191289a53510fa518d3ad
版本:   versionName 1.1 / versionCode 1001000 / bundleName com.kgd.kgdplayer
权限:   ohos.permission.INTERNET, ohos.permission.GET_NETWORK_INFO, ohos.permission.SYSTEM_FLOAT_WINDOW, ohos.permission.WINDOW_TOPMOST, ohos.permission.KEEP_BACKGROUND_RUNNING
Profile: version-name 1.1 / version-code 1001000 / apl normal / allowed-acls ["ohos.permission.SYSTEM_FLOAT_WINDOW", "ohos.permission.WINDOW_TOPMOST"]
内容:   ets/modules.abc, .pages.info, module.json, pack.info, pkgSdkInfo.json,
        resources.index, resources/base/media/app_icon.png,
        resources/base/profile/main_pages.json、19 个 ic_*.svg 图标、libs/x86_64/libkgdplayer_native.so,
        rpcid.sc（无源码或分片文件打入）
签名:   sign-app localSign（kgddesk），verify-app: Verify success / Digest verify true (SHA-256) / verify permission sign success
构建:   hvigorw assembleHap --release：BUILD SUCCESSFUL（52.4 s）；entry-default-unsigned.hap 15,433,625 字节（重编 FFmpeg 9.0.3 静态库并重链 libkgdplayer_native.so：13,637,152 字节，包内 13,636,968 字节）
测试:   bash tests/run_tests.sh：178 / 178 通过
真机:   未在真机验证（本机无 KaihongOS 设备 / 模拟器）
```

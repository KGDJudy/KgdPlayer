<div align="center">

<img src="docs/assets/icon.png" width="112" alt="KgdPlayer app icon">

# KgdPlayer

**A dark, immersive multi-source media player for the KaihongOS desktop (x86_64 / 2-in-1)**

Emby, Jellyfin, Plex, fnOS (飞牛影视), Navidrome and local media in one app — video and music in one place

`KaihongOS 6.0+ (x86_64)` · `OpenHarmony Stage` · `ArkTS / ArkUI` · `FFmpeg 9.0.3` · `v1.1 (1001000)` · `com.kgd.kgdplayer`

[简体中文](README.md) | **English** · [Project Homepage](https://kgdjudy.github.io/KgdPlayer/)

</div>

> KgdPlayer is a dark, immersive media player for the KaihongOS desktop (OpenHarmony, x86_64). One app aggregates Emby, Jellyfin, Plex, fnOS (飞牛影视), Navidrome and local media, with built-in FFmpeg 9.0.3 software decoding, a desktop floating mini player and system-level desktop lyrics.

## Screenshots

All screenshots below were captured on a real **KaihongOS device** (window about 1278×1040; the UI is from the v1.0.x–v1.1 period — a few entries in the older 1.0.x screenshots, such as "transcode playback", were removed in v2.8):

| Home · aggregated recommendations | Video library |
| --- | --- |
| ![Home](docs/screenshots/home.jpg) | ![Video library](docs/screenshots/library.jpg) |
| **Video playback · decode info panel** | **Music playback · line-by-line lyrics** |
| ![Video playback](docs/screenshots/video-player.jpg) | ![Music playback](docs/screenshots/now-playing.jpg) |
| **Music library · Navidrome / Emby aggregation** | **System-level desktop lyrics + floating mini bar** |
| ![Music library](docs/screenshots/music.jpg) | ![Desktop lyrics and floating mini bar](docs/screenshots/desktop-lyrics.jpg) |
| **Media source management** | **Add media source** |
| ![Media sources](docs/screenshots/sources.jpg) | ![Add media source](docs/screenshots/add-source.jpg) |
| **Settings · 5-band equalizer / custom cover & lyrics APIs / log export** | |
| ![Settings](docs/screenshots/settings-eq.jpg) | |

## Features

- **Several sources connected at once**: every media source keeps its own session and connection state and they all connect in parallel at startup. If one source fails, the error appears only on that source's card and does not affect the others; each source can be reconnected, edited or removed individually, or all of them reconnected with one click ("Reconnect all").
- **Cross-source aggregated home**: random backdrop wall (rotates every 30 minutes) + "Recommended for you" hero carousel + "Continue watching" progress cards + "My media" library grid + "Recently updated" poster row + per-library recommendation rows + recently added music. Every item and library is labelled with its source.
- **Video**: since v2.8 Emby / Jellyfin stream **original quality directly** (plain HTTP + on-disk stream cache, faster start and seeking); fnOS (飞牛影视) uses the same `/v/api` protocol as its web client. Episode auto-advance, previous / next episode, resume position, recently played, and playback progress reporting.
- **Music**: cross-source paged browsing of "All songs / All artists" (up to 5,000 entries for Emby-compatible sources and for a single Navidrome source), cross-source playback queue, four playback modes (sequential / repeat all / repeat one / shuffle), scrolling line-by-line lyrics (LRC / OpenSubsonic structured lyrics / custom lyrics API), album covers, ±10 s seek and playback speed.
- **In-app decoding**: a built-in **FFmpeg 9.0.3** native library `libkgdplayer_native.so` (statically linked, with dav1d 1.6.0 for AV1 software decoding). The decode order is NVDEC (NVIDIA CUDA, `dlopen` of `libcuda` / `libnvcuvid`) → system `OH_VideoDecoder` HARDWARE → FFmpeg software decoding; if any stage fails it falls back automatically and resumes from the current position.
- **Smoothness work (v2.9)**: software decoding and frame scaling / presentation are split into a **two-thread render pipeline** (dedicated render thread + frame generation counter, so stale frames are discarded on seek / episode change). When a heavy 4K source keeps dropping frames, scaling automatically switches from bilinear to point-sampled fast scaling. A "playback stats" log line is emitted every 10 seconds (rendered / dropped frames, average decode and render time, queue depth, scaling mode, cache blocks).
- **Picture and sound**: aspect ratio (original / fill / tile / stretch), external and embedded text subtitles, audio track selection, 5-band equalizer (8 built-in presets + custom, applied to music and video audio produced by the in-app software decoder), playback speed 0.5×–2×.
- **Desktop-class experience**: fullscreen playback (restores the pre-fullscreen window size and position on exit), **desktop-class video mini window** (`TYPE_FLOAT` system floating window: drag / resize / always-on-top / previous / next episode / ±10 s, since v2.3), **system-level desktop lyrics** and a **floating mini bar** (drag, lock, expand, close, adjustable opacity; falls back to an in-app overlay when the floating-window permission is unavailable).
- **Local media and cache**: local video / music (system file picker + metadata extraction); local video and music caches with adjustable size (512 MB–2048 MB, default 1024 MB) and a "Clear video cache" action in Settings (added together with the video disk cache in v2.3).
- **Utilities**: video DLNA casting (SSDP discovery of LAN playback devices and AVTransport delivery), custom cover and lyrics API templates (`{title}` / `{artist}` / `{album}` / `{id}`, with optional custom request headers), redacted log export (API keys, tokens, passwords, server addresses etc. are replaced with `***`).

## Supported media sources

| Entry | Protocol | Authentication | Video | Music | Notes |
| --- | --- | --- | --- | --- | --- |
| Emby | Emby REST API | Username + password, or API key | ✅ direct stream | ✅ | Primary adapter, Version `1.1` |
| Jellyfin | Emby-compatible API | Same as above | ✅ direct stream | ✅ | Reuses the Emby adapter |
| Plex | Plex Media Server API | `X-Plex-Token` | ✅ | ✅ | plex.tv OAuth / PIN login is not supported |
| Navidrome | Subsonic API 1.16.1 | Username + password (salted MD5 token) | — | ✅ | Supports OpenSubsonic structured lyrics |
| fnOS (飞牛影视) | fnOS `/v/api` (5666 / 8005) | Token + `Authx` signature | ✅ direct stream | — | Address and images use the same authentication |
| Zspace (极空间影视) / KinoFlow / UGREEN (绿联云影视) | Emby-compatible address | Same as Emby | ✅ | ✅ | UGREEN's private 9443 protocol is not supported |
| Local media | System file picker | — | ✅ | ✅ | Local playback and metadata extraction |

> Custom cover / lyrics APIs are also supported. Navidrome's "Recently played / Most played" are display-only and do not report progress.

## Decoding and format support

- **Containers**: MP4 / MOV / M4V / 3GP, MKV / WebM, AVI, TS / M2TS, FLV / F4V, ASF (WMV / WMA), MP3 / WAV / AAC / FLAC / AC-3 / E-AC-3, OGG, AMR, HLS, KUX.
- **Added in v1.1 (FFmpeg 9.0.3 rebuilt)**: **RealMedia (`.rm` / `.rmvb`: RV10 / RV20 / RV30 / RV40 + RealAudio 1.0/2.0, Cook, SIPR)**, **MPEG-PS (`.mpg` / `.mpeg` / `.vob` / `.dat`, demuxer `mpegps`)** together with `mpegvideo` and `vobsub`, plus the `.ape / .wv / .tta / .aiff / .dsf / .mpc` audio containers; 30+ new decoders including SVQ1 / SVQ3, DV, H.261, MS Video1, Cinepak, Indeo 2–5, RPZA, QuickTime RLE, GSM, Nellymoser, WMA Lossless / Voice, DSD and MPC.
- **Common codecs**: H.264, HEVC (8/10-bit), VP8 / VP9, AV1 (dav1d), MPEG-1/2/4 and VC-1 / WMV3 are all handled by software decoding; H.264 / HEVC etc. can also use NVDEC or system hardware decoding.
- **Limits**: because the static libraries are built with `--disable-zlib`, the `tscc / flashsv / flashsv2 / zmbv` decoders are not included. Bitmap subtitles such as PGS (`hdmv_pgs_subtitle`) are not decoded (they are skipped and do not affect the video). NVDEC needs `libcuda` / `libnvcuvid` on the machine, system hardware decoding depends on the device firmware, and when the environment does not provide them the player falls back to software decoding.

## Download and versions

Current version **1.1** (versionCode `1001000`, package name `com.kgd.kgdplayer`); the matching source is the `main` branch of this repository.

| Artifact | Size | SHA-256 | Notes |
| --- | --- | --- | --- |
| `KgdPlayer-1.1-kaihong-x64.hap` | 15,597,604 bytes | `1c98411e9dc52575f7697c25dc1a897259265a5d9a9191289a53510fa518d3ad` | Locally signed package (`localSign`, includes the `SYSTEM_FLOAT_WINDOW` / `WINDOW_TOPMOST` ACLs), see [Releases](../../releases/latest) |
| `KgdPlayer-1.1-unsigned.hap` | 15,433,625 bytes | `ebaff9d8f8bd447d9694a31598fe298a73a86d6ed902be944f565fb44414e704` | Unsigned package, for re-signing with a platform release certificate, see [Releases](../../releases/latest) |

- Device requirements: KaihongOS 6.0 or later on **x86_64 / 2in1** desktop devices. `module.json5` declares the `INTERNET`, `GET_NETWORK_INFO`, `SYSTEM_FLOAT_WINDOW`, `WINDOW_TOPMOST` and `KEEP_BACKGROUND_RUNNING` permissions.
- The local signing script `tools/sign_kgdplayer.sh` reads passwords from `~/kgd-deps/ohos-signing/sign.env` outside the repository (`KGD_STORE_PWD` / `KGD_KEY_PWD` / `KGD_ROOT_PWD`). No signing key or password is stored in the repository.
- Install: `hdc install KgdPlayer-1.1-kaihong-x64.hap` (the device must have developer mode enabled and trust the corresponding certificate).
- For the evolution of each release after 2.2 (including the v2.3 desktop video mini window, v2.4 poster aspect ratios and continue-watching artwork, v2.8 fullscreen size restore / Emby direct streaming, v2.9 two-thread rendering and the v1.1 FFmpeg rebuild) see [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) (in Chinese).

## Build from source

Environment: DevEco Studio (with OpenHarmony SDK 26.0.0 / API 23, `hvigorw`, JDK 21, Node); the native library is cross-compiled with the `llvm` toolchain shipped in the SDK. `local.properties` (not tracked) must point to your local SDK.

```bash
# 1. Native decode library (FFmpeg 9.0.3 + dav1d statically linked; only needed when touching C++ or third-party libs)
bash tools/build_native_player.sh
# -> entry/libs/x86_64/libkgdplayer_native.so

# 2. Build the HAP (keep the project path free of non-ASCII characters or spaces; build from an ASCII-path copy if needed)
export JAVA_HOME=$(/usr/libexec/java_home -v 21)
hvigorw assembleHap --no-daemon -p product=default -p buildMode=release
# -> entry/build/default/outputs/default/entry-default-unsigned.hap

# 3. Local signing (bring your own profile and certificate material)
bash tools/sign_kgdplayer.sh entry/build/default/outputs/default/entry-default-unsigned.hap \
     KgdPlayer-1.1-kaihong-x64.hap
```

- The main UI file `entry/src/main/ets/pages/Index.ets` is a single file (about 20k lines) assembled in order from `tools/ui_parts/p1.txt` … `p8.txt`. To change the UI, edit the parts and re-concatenate them (`tests/spec/release.test.js` asserts that the two stay identical):

```bash
cat tools/ui_parts/p1.txt tools/ui_parts/p2.txt tools/ui_parts/p3.txt tools/ui_parts/p4.txt \
    tools/ui_parts/p5.txt tools/ui_parts/p6.txt tools/ui_parts/p7.txt tools/ui_parts/p8.txt \
    > entry/src/main/ets/pages/Index.ets
```

- `entry/libs/x86_64/libkgdplayer_native.so`, `entry/src/main/cpp/third_party/ffmpeg/lib/*.a` and `third_party/dav1d/lib/*.a` are committed to the repository, so a fresh clone can build the HAP without rebuilding the native library.

## Automated tests

```bash
bash tests/run_tests.sh
# tests 178 / pass 178 / fail 0
```

Pure-logic modules (`Types`, `ReleaseNotes`, `TextCodec`, `Lrc`, `ApiParsing`, `Log`, `PlaybackQuality`, `FloatingProtocol`, `FallbackPolicy`, `PlaybackAttempts`, `HlsPlaylist`, `VideoCache`, `DecodeMode`, `MusicCache`, `HomeModel`, `LanCast`, …) are compiled with the SDK's `tsc` and executed in Node; there are also static assertions over the native sources, the FFmpeg static libraries and the `.so` — **178 tests** in total. Per-file coverage, version contracts and build verification history are documented in [`docs/TESTING.md`](docs/TESTING.md) (in Chinese).

## Repository layout

```
KgdPlayer/
├── AppScope/                        # App-level config (app.json5: 1.1 / 1001000) and icon
├── entry/
│   ├── src/main/ets/
│   │   ├── model/                   # Types / ReleaseNotes
│   │   ├── core/                    # HomeModel, ApiParsing, Emby/Plex/Fnos/Navidrome clients, Store, Log...
│   │   ├── floating/                # FloatingHost (TYPE_FLOAT floating window), protocol and snapshots
│   │   ├── playback/                # PlayerEngine, PlaybackAttempts, FallbackPolicy, video cache...
│   │   ├── components/              # RemoteImage, media cards, poster cards
│   │   └── pages/                   # Index, FloatBar, DesktopLyrics, VideoMini
│   ├── src/main/cpp/                # kgd_player_native.cpp (FFmpeg software decode / NVDEC / hardware decode / render pipeline)
│   ├── src/main/cpp/third_party/    # ffmpeg 9.0.3 and dav1d 1.6.0 headers and static libraries
│   └── libs/x86_64/libkgdplayer_native.so
├── tools/
│   ├── build_native_player.sh       # Native library build script
│   ├── sign_kgdplayer.sh            # Local signing script (passwords read from an env file outside the repo)
│   └── ui_parts/p1..p8.txt          # Index.ets parts
├── tests/
│   ├── run_tests.sh                 # .ets -> .ts -> tsc -> node --test
│   └── spec/*.test.js               # 178 tests
├── docs/
│   ├── DEVELOPMENT.md               # Release-by-release development log, root-cause analyses and implementation details (originally the README)
│   ├── TESTING.md                   # Test documentation and build/verification history
│   ├── THIRD_PARTY_NOTICES.md       # Third-party licenses (FFmpeg LGPL v2.1, dav1d BSD-2-Clause)
│   ├── index.html                   # Project homepage source served by GitHub Pages
│   ├── screenshots/                 # Real-device screenshots (used by the READMEs and homepage)
│   └── assets/icon.png              # App icon
├── LICENSE                          # MIT License
├── README.md                        # Chinese README
└── README.en.md                     # English README (this file)
```

## Known limitations and notes

- **Not verified on a real device (important)**: the builds, signing and all 178 tests were done on the development machine, which has no KaihongOS device or emulator. The following were verified only by compilation, signing and static assertions: actual frame rate and A/V sync of the two-thread render pipeline, how the adaptive scaler feels once triggered, real desktop behaviour of fullscreen / mini window / floating windows, whether the device grants the `SYSTEM_FLOAT_WINDOW` ACL, end-to-end sessions against real media servers, and so on. See "Known limitations and unverified items" in [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) for the full list.
- **Signing**: `KgdPlayer-1.1-kaihong-x64.hap` in the release is **locally signed** (`localSign` + a self-signed profile); devices that do not trust the certificate will reject it. For distribution use `KgdPlayer-1.1-unsigned.hap` and re-sign with a platform certificate. The repository contains no signing private key, certificate or password.
- **Format limits**: see "Decoding and format support" above; PGS bitmap subtitles and zlib-dependent decoders (`tscc / flashsv / zmbv`) are not in the bundled library.
- **Media sources**: the fnOS native API follows a community reverse-engineered protocol and may break after a system update; UGREEN's private 9443 protocol is not used; Plex supports only `X-Plex-Token`.
- **Versioning rule**: starts at `1.0`; every change bumps the minor version (`1.0 → 1.1 → 1.2 → … → 1.9 → 2.0 …`) and `versionCode = major × 1000000 + minor × 1000` (1.1 → `1001000`). 1.0 was also repackaged separately as the app-store release; development then continued with 1.1, 1.2, …

## Acknowledgements and license

- Bundled [FFmpeg](https://ffmpeg.org/) 9.0.3 (LGPL v2.1) and [dav1d](https://code.videolan.org/videolan/dav1d) 1.6.0 (BSD-2-Clause) static libraries.
- KgdPlayer's own source code is released under the [MIT License](LICENSE). Third-party components remain under their own licenses; see [`docs/THIRD_PARTY_NOTICES.md`](docs/THIRD_PARTY_NOTICES.md).

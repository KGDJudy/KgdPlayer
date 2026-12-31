# Third-Party Notices

KgdPlayer's own source code (ArkTS / ArkUI pages, C++ native player, build and
test scripts, documentation and artwork) is released under the [MIT License](../LICENSE).
The repository also bundles or links against the third-party components listed
below. They remain under their own licenses; nothing in the MIT License changes
their terms.

## FFmpeg 9.0.3 — LGPL v2.1

- Project: <https://ffmpeg.org/> (source archive: <https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz>)
- License: GNU Lesser General Public License v2.1 or later (LGPL-2.1-or-later),
  full text in [`entry/src/main/cpp/third_party/ffmpeg/COPYING.LGPLv2.1`](../entry/src/main/cpp/third_party/ffmpeg/COPYING.LGPLv2.1)
- Bundled files: `entry/src/main/cpp/third_party/ffmpeg/include` (headers) and
  `entry/src/main/cpp/third_party/ffmpeg/lib/libavcodec.a`, `libavformat.a`,
  `libavutil.a`, `libswscale.a`, `libswresample.a` (x86_64 Linux static archives).
- Usage: statically linked (together with `libdav1d.a`) into
  `entry/libs/x86_64/libkgdplayer_native.so`.
- Build configuration: `--disable-everything` with an explicit allow-list of
  demuxers, decoders, parsers, bitstream filters, protocols and NVDEC/CUVID
  hardware accelerators; no GPL components are enabled. The full component list
  is kept in `docs/DEVELOPMENT.md` and the FFmpeg 9.0.3 rebuild is described in
  the README ("Build from source").
- Because FFmpeg is statically linked, anyone redistributing a binary built from
  this repository is responsible for LGPL v2.1 compliance, including making the
  means to relink against a modified FFmpeg available. This repository ships the
  FFmpeg static archives, headers, and `tools/build_native_player.sh`, which is
  sufficient to rebuild `libkgdplayer_native.so`.

## dav1d 1.6.0 — BSD-2-Clause

- Project: <https://code.videolan.org/videolan/dav1d>
- License: BSD 2-Clause "Simplified" License, full text in
  [`entry/src/main/cpp/third_party/dav1d/COPYING`](../entry/src/main/cpp/third_party/dav1d/COPYING)
- Bundled files: `entry/src/main/cpp/third_party/dav1d/{include,lib}` (x86_64
  Linux static archive), statically linked into `libkgdplayer_native.so` and
  used by FFmpeg as the AV1 software decoder (`--enable-libdav1d`).

## nv-codec-headers 13.1.15.1.2 — MIT (build-time only)

- Project: <https://github.com/FFmpeg/nv-codec-headers>
- Used at build time to compile FFmpeg's NVDEC/CUVID hardware accelerators
  (loaded at runtime through `dlopen` of `libcuda` / `libnvcuvid`). Not
  redistributed in this repository.

## System libraries (not redistributed)

`libkgdplayer_native.so` expects the following libraries from the device
firmware at runtime: `libace_napi.z.so`, `libnative_media_vdec.so`,
`libnative_media_codecbase.so`, `libnative_media_core.so`,
`libnative_window.so`, `libhilog_ndk.z.so`, `libohaudio.so`, `libc.so`, and
optionally `libcuda.so` / `libnvcuvid.so` (only when NVDEC is available).

## Trademarks

Emby, Jellyfin, Plex, Navidrome, fnOS (飞牛影视), Zspace (极空间), UGREEN (绿联)
and KaihongOS are trademarks or registered trademarks of their respective
owners. KgdPlayer is an independent client and is not affiliated with or
endorsed by any of them.

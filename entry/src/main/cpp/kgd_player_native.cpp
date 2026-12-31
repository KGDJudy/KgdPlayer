// KgdPlayer in-app / hardware player (FFmpeg 9.0.3 + dav1d AV1 + system AVCodec NVDEC / OH_VideoDecoder).
// Native module name: "kgdplayer_native"  ->  libkgdplayer_native.so
//
// Why this exists: on KaihongOS x86_64 the system AVPlayer could not decode local / direct
// video on the user's machine (prepare failed immediately with the media service dying), so
// the app bundles its own demux + decode + render + audio-output pipeline:
//   * libavformat  (mov/mp4/m4v/3gp, matroska/webm, avi, mpegts, flv, ogg, mp3, wav, aac, flac,
//                   hls; file / pipe / http / tcp protocols; custom AVIO over an fd)
//   * system AVCodec hardware video decoder (OH_VideoDecoder, HARDWARE category, Surface
//     output): H.264 / HEVC / MPEG-4 / MPEG-2 / VP8 / VP9 / AV1 when the device exposes a
//     hardware decoder for the codec. FFmpeg demuxes, converts AVCC/HVCC packets to Annex-B
//     via the h264_mp4toannexb / hevc_mp4toannexb bitstream filters and paces frames against
//     the audio clock; decoded frames are rendered by the hardware decoder straight onto the
//     XComponent Surface. Aspect modes are applied with OH_NativeWindow_NativeWindowSetScalingModeV2.
//   * libavcodec   (H.264, HEVC, VP8/9, AV1 via dav1d, MPEG-1/2/4, MJPEG, ... + AAC, MP3,
//                   FLAC, Vorbis, Opus, AC3/EAC3, DTS, TrueHD, ALAC, PCM, ...) as the software
//                   video path and for audio
//   * libswscale   RGBA conversion + aspect scaling (contain / cover-crop / stretch / 1:1 tile)
//   * libswresample -> 48 kHz stereo S16LE
//   * OHNativeWindow (libnative_window) to blit RGBA frames onto the XComponent surface
//   * OHAudio renderer (libohaudio) for PCM output, with a 5-band peaking EQ + volume
//     applied in software in the audio callback.
//
// ArkTS talks to this module through flat functions with a handle (see NativePlayer.ets).
// All state is polled (no threadsafe functions): getState/getPosition/getDuration/... .
// This keeps the NAPI surface tiny and avoids re-entrancy into the JS thread.

#include <napi/native_api.h>
#include <hilog/log.h>
#include <native_window/external_window.h>
#include <native_buffer/buffer_common.h>
#include <native_buffer/native_buffer.h>
#include <ohaudio/native_audiostreambuilder.h>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostream_base.h>
#include <multimedia/native_audio_channel_layout.h>
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avbuffer_info.h>
#include <multimedia/player_framework/native_averrors.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

extern "C" {
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavcodec/bsf.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/error.h>
#include <libavutil/hwcontext.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libavutil/time.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
}

#define KD_LOG_TAG "KgdNative"
#define KD_LOG_DOMAIN 0xD002

// Native log ring buffer. hilog output is not part of the exported in-app diagnostic log,
// so every native log line is also kept here and drained into AppLog from NativePlayer.ets
// (drainLogs NAPI call). That makes decoder / surface / buffer errors visible in exported logs.
static std::mutex g_kdLogMu;
static std::deque<std::string> g_kdLogRing;
static const size_t KD_LOG_RING_MAX = 400;

static void kdLogWrite(LogLevel level, const char* fmt, ...) {
  char buf[1024];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  while (buf[0] != '\0') {
    size_t len = strlen(buf);
    if (len == 0) { break; }
    if (buf[len - 1] == '\n' || buf[len - 1] == '\r') { buf[len - 1] = '\0'; } else { break; }
  }
  {
    const char* lv = level == LOG_ERROR ? "E" : (level == LOG_WARN ? "W" : "I");
    std::lock_guard<std::mutex> lk(g_kdLogMu);
    if (g_kdLogRing.size() >= KD_LOG_RING_MAX) { g_kdLogRing.pop_front(); }
    g_kdLogRing.push_back(std::string(lv) + " " + buf);
  }
  OH_LOG_PrintMsg(LOG_APP, level, KD_LOG_DOMAIN, KD_LOG_TAG, buf);
}

static std::string kdDrainLogs() {
  std::lock_guard<std::mutex> lk(g_kdLogMu);
  std::string out;
  for (size_t i = 0; i < g_kdLogRing.size(); i++) {
    if (i > 0) { out += "\n"; }
    out += g_kdLogRing[i];
  }
  g_kdLogRing.clear();
  return out;
}

#define KD_LOGI(fmt, ...) kdLogWrite(LOG_INFO, fmt, ##__VA_ARGS__)
#define KD_LOGW(fmt, ...) kdLogWrite(LOG_WARN, fmt, ##__VA_ARGS__)
#define KD_LOGE(fmt, ...) kdLogWrite(LOG_ERROR, fmt, ##__VA_ARGS__)

static const int ST_IDLE = 0;
static const int ST_OPENING = 1;
static const int ST_READY = 2;
static const int ST_PLAYING = 3;
static const int ST_PAUSED = 4;
static const int ST_COMPLETED = 5;
static const int ST_ERROR = 6;

static const int OUT_RATE = 48000;
// Truncate a UTF-8 string at a character boundary (avoid cutting multi-byte chars in logs).
static std::string utf8TruncateBytes(const std::string& s, size_t maxBytes) {
  if (s.size() <= maxBytes) { return s; }
  size_t n = maxBytes;
  while (n > 0 && (((unsigned char)s[n]) & 0xC0) == 0x80) { n--; }
  return s.substr(0, n) + "…";
}

static void applyFastProbeOptions(AVDictionary** opts) {
  // Smaller probe budget: 1080p MKV / HLS opens took 3–8 s on LAN with FFmpeg defaults
  // (5 MB probesize + 5 s analyzeduration). 2 MB / 1.5 s is plenty for common containers.
  av_dict_set(opts, "probesize", "2000000", 0);
  av_dict_set(opts, "analyzeduration", "1500000", 0);
}

static const int OUT_CH = 2;
static const size_t RING_FRAMES = (size_t)OUT_RATE * 20; // 20 s of stereo audio buffer
static const int EQ_BANDS = 5;
static const double EQ_FREQS[EQ_BANDS] = { 60.0, 230.0, 910.0, 3600.0, 14000.0 };

// ------------------------------------------------------------------ aspect modes

// Aspect mode ids match ArkTS core/VideoAspect.ets:
//   original = keep the video aspect ratio, show the full frame (letterbox / pillarbox)
//   fill     = keep the aspect ratio, cover the whole viewport and crop the overflow
//   stretch  = ignore the aspect ratio, stretch the frame to the viewport
//   tile     = no scaling (1:1 pixels), centred; overflow is cropped, spare area stays black
static const char* ASPECT_ORIGINAL = "original";
static const char* ASPECT_FILL = "fill";
static const char* ASPECT_STRETCH = "stretch";
static const char* ASPECT_TILE = "tile";

static std::string sanitizeAspectMode(const std::string& mode) {
  if (mode == ASPECT_FILL || mode == ASPECT_STRETCH || mode == ASPECT_TILE) { return mode; }
  return std::string(ASPECT_ORIGINAL);
}

static OHScalingModeV2 scalingModeForAspect(const std::string& mode) {
  if (mode == ASPECT_FILL) { return OH_SCALING_MODE_SCALE_CROP_V2; }        // cover, crop overflow
  if (mode == ASPECT_STRETCH) { return OH_SCALING_MODE_SCALE_TO_WINDOW_V2; } // non-uniform stretch
  if (mode == ASPECT_TILE) { return OH_SCALING_MODE_NO_SCALE_CROP_V2; }      // 1:1, crop
  return OH_SCALING_MODE_SCALE_FIT_V2;                                       // contain, letterbox
}

struct AspectLayout {
  int scaledW = 0; // full frame size after scaling
  int scaledH = 0;
  int x = 0;       // top-left corner of the scaled frame relative to the viewport (may be negative)
  int y = 0;
};

// Mirrors computeAspectLayout() in core/VideoAspect.ets (integer rounding kept identical).
static AspectLayout aspectLayoutFor(const std::string& mode, int vw, int vh, int sw, int sh) {
  AspectLayout out;
  if (vw <= 0 || vh <= 0 || sw <= 0 || sh <= 0) {
    out.scaledW = sw > 0 ? sw : vw;
    out.scaledH = sh > 0 ? sh : vh;
    return out;
  }
  if (mode == ASPECT_STRETCH) {
    out.scaledW = vw;
    out.scaledH = vh;
    out.x = 0;
    out.y = 0;
    return out;
  }
  if (mode == ASPECT_TILE) {
    out.scaledW = sw;
    out.scaledH = sh;
    out.x = (vw - sw) / 2;
    out.y = (vh - sh) / 2;
    return out;
  }
  const double sx = (double)vw / (double)sw;
  const double sy = (double)vh / (double)sh;
  const double s = (mode == ASPECT_FILL) ? (sx > sy ? sx : sy) : (sx < sy ? sx : sy);
  int w = (int)std::lround((double)sw * s);
  int h = (int)std::lround((double)sh * s);
  if (w < 1) { w = 1; }
  if (h < 1) { h = 1; }
  if (mode == ASPECT_ORIGINAL) {
    if (w > vw) { w = vw; }
    if (h > vh) { h = vh; }
  }
  out.scaledW = w;
  out.scaledH = h;
  out.x = (vw - w) / 2;
  out.y = (vh - h) / 2;
  return out;
}

// ------------------------------------------------------------------ hardware decoder helpers

struct HwPendingPkt {
  std::vector<uint8_t> data;
  int64_t ptsUs = 0;
  double ptsMs = 0;
  uint32_t flags = 0;
};

struct HwOutBuf {
  uint32_t index = 0;
  int64_t ptsUs = -1;
  uint32_t flags = 0;
};

struct HwCodecEntry {
  AVCodecID codecId;
  const char* mime;
  const char* label;
  const char* bsf; // Annex-B conversion bitstream filter (nullptr = packets already elementary stream)
};

static const HwCodecEntry HW_CODECS[] = {
  { AV_CODEC_ID_H264, "video/avc", "H.264", "h264_mp4toannexb" },
  { AV_CODEC_ID_HEVC, "video/hevc", "HEVC", "hevc_mp4toannexb" },
  { AV_CODEC_ID_MPEG4, "video/mp4v-es", "MPEG-4", nullptr },
  { AV_CODEC_ID_MPEG2VIDEO, "video/mpeg2", "MPEG-2", nullptr },
  { AV_CODEC_ID_VP9, "video/x-vnd.on2.vp9", "VP9", nullptr },
  { AV_CODEC_ID_VP8, "video/x-vnd.on2.vp8", "VP8", nullptr },
  { AV_CODEC_ID_AV1, "video/av01", "AV1", nullptr },
};

// System hardware decoders whose Start() already failed in this process (e.g. the
// OMX.kaihong.video_decoder.* components on KaihongOS x86_64 desktops, which take ~5 s to
// fail with AV_ERR_UNKNOWN). Remembered so later sessions skip them immediately instead of
// stalling every playback start by 5 s.
static std::mutex g_hwFailedMu;
static std::set<std::string> g_hwStartFailed;

static bool hwCodecKnownFailed(const std::string& name) {
  std::lock_guard<std::mutex> lk(g_hwFailedMu);
  return g_hwStartFailed.count(name) > 0;
}

static void hwCodecMarkFailed(const std::string& name) {
  std::lock_guard<std::mutex> lk(g_hwFailedMu);
  g_hwStartFailed.insert(name);
}

static const HwCodecEntry* findHwCodecEntry(AVCodecID id) {
  for (size_t i = 0; i < sizeof(HW_CODECS) / sizeof(HW_CODECS[0]); i++) {
    if (HW_CODECS[i].codecId == id) { return &HW_CODECS[i]; }
  }
  return nullptr;
}

// Capability probe reported to the UI debug panel (cached, no decoder instances are created).
static std::string probeNvdecText() {
  std::string out = "NVDEC（NVIDIA CUDA）硬件解码：";
  void* hCuda = dlopen("libcuda.so.1", RTLD_LAZY | RTLD_LOCAL);
  if (hCuda == nullptr) { hCuda = dlopen("libcuda.so", RTLD_LAZY | RTLD_LOCAL); }
  void* hCuvid = dlopen("libnvcuvid.so.1", RTLD_LAZY | RTLD_LOCAL);
  if (hCuvid == nullptr) { hCuvid = dlopen("libnvcuvid.so", RTLD_LAZY | RTLD_LOCAL); }
  const bool hasCuda = hCuda != nullptr;
  const bool hasCuvid = hCuvid != nullptr;
  if (hCuda != nullptr) { dlclose(hCuda); }
  if (hCuvid != nullptr) { dlclose(hCuvid); }
  if (!hasCuda || !hasCuvid) {
    out += "不可用（";
    if (!hasCuda) { out += "未找到 libcuda.so"; }
    if (!hasCuda && !hasCuvid) { out += "、"; }
    if (!hasCuvid) { out += "未找到 libnvcuvid.so"; }
    out += "，需 NVIDIA 显卡与驱动）";
    return out;
  }
  // libcuda/libnvcuvid are loadable: verify FFmpeg can actually create a CUDA device.
  AVBufferRef* dev = nullptr;
  int r = av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_CUDA, nullptr, nullptr, 0);
  if (r == 0 && dev != nullptr) {
    av_buffer_unref(&dev);
    out += "可用（H.264 / HEVC / VP9 / AV1 / MPEG-2 / VP8 等）";
  } else {
    char eb[96] = { 0 };
    av_strerror(r, eb, sizeof(eb));
    out += std::string("初始化失败（") + (eb[0] != '\0' ? eb : "CUDA 设备不可用") + "）";
  }
  return out;
}

// Capability probe reported to the UI debug panel (cached, no decoder instances are created).
static std::string probeHwDecodersText() {
  static std::once_flag once;
  static std::string cached;
  std::call_once(once, []() {
    std::string out = "系统 AVCodec 硬解：";
    for (size_t i = 0; i < sizeof(HW_CODECS) / sizeof(HW_CODECS[0]); i++) {
      if (i > 0) { out += "；"; }
      const HwCodecEntry& e = HW_CODECS[i];
      OH_AVCapability* cap = OH_AVCodec_GetCapabilityByCategory(e.mime, false, HARDWARE);
      if (cap != nullptr && OH_AVCapability_IsHardware(cap)) {
        const char* n = OH_AVCapability_GetName(cap);
        out += std::string(e.label) + "=可用" + (n != nullptr && n[0] != '\0' ? std::string("（") + n + "）" : std::string());
      } else {
        out += std::string(e.label) + "=无硬件解码器";
      }
    }
    out += "\n" + probeNvdecText();
    cached = out;
  });
  return cached;
}

// Best-effort scaling mode for a Surface that another producer (system AVPlayer) renders to.
static int32_t setSurfaceScalingMode(const std::string& sidStr, const std::string& modeIn) {
  uint64_t sid = 0;
  const char* p = sidStr.c_str();
  while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') { ++p; }
  int base = 10;
  if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) { base = 16; }
  sid = strtoull(p, nullptr, base);
  if (sid == 0) { return -1; }
  OHNativeWindow* win = nullptr;
  int32_t ret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid, &win);
  if (ret != 0 || win == nullptr) {
    KD_LOGW("setSurfaceScaling: create window failed sid=%llu ret=%d", (unsigned long long)sid, ret);
    return ret != 0 ? ret : -1;
  }
  std::string mode = sanitizeAspectMode(modeIn);
  int32_t rc = OH_NativeWindow_NativeWindowSetScalingModeV2(win, scalingModeForAspect(mode));
  OH_NativeWindow_DestroyNativeWindow(win);
  KD_LOGI("setSurfaceScaling sid=%llu mode=%s ret=%d", (unsigned long long)sid, mode.c_str(), rc);
  return rc;
}

// ------------------------------------------------------------------ small DSP helpers

struct Biquad {
  double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
  double z1[2] = { 0.0, 0.0 };
  double z2[2] = { 0.0, 0.0 };

  void reset() {
    z1[0] = z1[1] = z2[0] = z2[1] = 0.0;
  }

  // RBJ cookbook peaking EQ, Q = 1.0
  void peaking(double fc, double gainDb) {
    reset();
    if (std::fabs(gainDb) < 0.05) {
      b0 = 1.0; b1 = 0.0; b2 = 0.0; a1 = 0.0; a2 = 0.0;
      return;
    }
    const double A = std::pow(10.0, gainDb / 40.0);
    const double w0 = 2.0 * M_PI * fc / (double)OUT_RATE;
    const double alpha = std::sin(w0) / 2.0;
    const double cw = std::cos(w0);
    const double a0 = 1.0 + alpha / A;
    b0 = (1.0 + alpha * A) / a0;
    b1 = (-2.0 * cw) / a0;
    b2 = (1.0 - alpha * A) / a0;
    a1 = (-2.0 * cw) / a0;
    a2 = (1.0 - alpha / A) / a0;
  }

  inline double process(double x, int ch) {
    const double y = b0 * x + z1[ch];
    z1[ch] = b1 * x - a1 * y + z2[ch];
    z2[ch] = b2 * x - a2 * y;
    return y;
  }
};

// ------------------------------------------------------------------ AVIO over a file descriptor

struct FdIo {
  int fd = -1;
};

static int fdReadCb(void* opaque, uint8_t* buf, int bufSize) {
  FdIo* io = (FdIo*)opaque;
  if (io == nullptr || io->fd < 0) { return AVERROR(EIO); }
  ssize_t n = read(io->fd, buf, (size_t)bufSize);
  if (n < 0) {
    if (errno == EINTR) { return AVERROR(EAGAIN); }
    return AVERROR(errno);
  }
  if (n == 0) { return AVERROR_EOF; }
  return (int)n;
}

static int64_t fdSeekCb(void* opaque, int64_t offset, int whence) {
  FdIo* io = (FdIo*)opaque;
  if (io == nullptr || io->fd < 0) { return AVERROR(EIO); }
  if (whence & AVSEEK_SIZE) {
    struct stat st;
    if (fstat(io->fd, &st) == 0) { return (int64_t)st.st_size; }
    return AVERROR(errno);
  }
  whence &= ~AVSEEK_FORCE;
  off_t r = lseek(io->fd, (off_t)offset, whence);
  if (r < 0) { return AVERROR(errno); }
  return (int64_t)r;
}

// ------------------------------------------------------------------ HTTP stream cache
//
// Optional read-ahead cache for progressive HTTP playback in the in-app decoder (v1.9).
// The upstream is opened with FFmpeg's own http protocol (same headers / redirects / Range
// handling as before); data is fetched in 512 KiB blocks into either a fixed 64 MiB RAM ring
// ("memory") or an unlinked temporary file under the app cache directory ("disk", capacity
// bounded by the user's disk-cache limit 512 MiB – 2 GiB). FFmpeg's demuxer reads through
// this cache and a background thread keeps the read-ahead window filled.
class StreamCache {
 public:
  static const int64_t BLOCK_SIZE = 512 * 1024;
  static const int64_t MEMORY_BUDGET = 64 * 1024 * 1024;
  static const int PREFETCH_WINDOW_MAX = 128; // blocks -> 64 MiB read ahead

  ~StreamCache() { close(); }

  static int readCb(void* opaque, uint8_t* buf, int size) {
    return ((StreamCache*)opaque)->doRead(buf, size);
  }

  static int64_t seekCb(void* opaque, int64_t offset, int whence) {
    return ((StreamCache*)opaque)->doSeek(offset, whence);
  }

  bool active() const { return active_; }
  const std::string& reason() const { return reason_; }

  // Sidecar metadata of the persistent music cache file: the full stream size in bytes, so a
  // partially cached file (interrupted / offline playback) can still be recognized as a
  // prefix of the original stream and resumed or played locally.
  static std::string metaPathOf(const std::string& cacheFile) { return cacheFile + ".meta"; }

  static void writeCacheMeta(const std::string& cacheFile, int64_t total) {
    if (cacheFile.empty() || total <= 0) { return; }
    const std::string mp = metaPathOf(cacheFile);
    int mf = ::open(mp.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (mf < 0) { return; }
    char b[48];
    const int n = snprintf(b, sizeof(b), "%lld\n", (long long)total);
    if (n > 0) {
      ssize_t w = ::write(mf, b, (size_t)n);
      (void)w;
    }
    ::close(mf);
  }

  static int64_t readCacheMeta(const std::string& cacheFile) {
    if (cacheFile.empty()) { return 0; }
    const std::string mp = metaPathOf(cacheFile);
    int mf = ::open(mp.c_str(), O_RDONLY);
    if (mf < 0) { return 0; }
    char b[48] = { 0 };
    ssize_t n = ::read(mf, b, sizeof(b) - 1);
    ::close(mf);
    if (n <= 0) { return 0; }
    b[n] = '\0';
    return (int64_t)strtoll(b, nullptr, 10);
  }

  bool open(const std::string& url, const std::string& headers, int mode, const std::string& dir,
            int limitMB, const AVIOInterruptCB* icb, const std::string& cacheFile = std::string()) {
    close();
    reason_.clear();
    if (mode != 1 && mode != 2 && mode != 3) { reason_ = "缓存已关闭"; return false; }
    if (mode == 2 && dir.empty()) { reason_ = "未提供缓存目录"; return false; }
    if (mode == 3) {
      if (cacheFile.empty()) { reason_ = "未提供音乐缓存文件路径"; return false; }
      persistPath_ = cacheFile;
      struct stat pst;
      const bool haveFile = (::stat(cacheFile.c_str(), &pst) == 0 && pst.st_size > 0);
      const int64_t metaTotal = readCacheMeta(cacheFile);
      if (haveFile && (metaTotal <= 0 || pst.st_size >= metaTotal)) {
        // Complete cache file from an earlier playback (or a legacy complete file without
        // meta): serve it purely from disk without touching the network.
        int cfd = ::open(cacheFile.c_str(), O_RDONLY);
        if (cfd >= 0) {
          fd_ = cfd;
          cachedFileOnly_ = true;
          totalSize_ = metaTotal > 0 ? metaTotal : (int64_t)pst.st_size;
          blocks_ = (totalSize_ + BLOCK_SIZE - 1) / BLOCK_SIZE;
          maxBlocks_ = (int)(blocks_ > 2 ? blocks_ : 2);
          windowBlocks_ = std::min(maxBlocks_ - 1, PREFETCH_WINDOW_MAX);
          if (windowBlocks_ < 1) { windowBlocks_ = 1; }
          mode_ = 3;
          lastUpstreamPos_ = 0;
          pos_ = 0;
          playBlock_.store(0);
          persistentReady_.assign((size_t)blocks_, 1);
          persistHave_ = totalSize_;
          active_ = true;
          stop_.store(false);
          return true;
        }
      }
      if (haveFile && metaTotal > pst.st_size) {
        // Partial cache from an interrupted / offline playback: keep the continuous cached
        // prefix, try to resume from upstream and fall back to local-only playback of the
        // cached prefix when the network is unavailable.
        const int64_t prefix = (pst.st_size / BLOCK_SIZE) * BLOCK_SIZE;
        if (prefix > 0) {
          const int pfd = ::open(cacheFile.c_str(), O_RDWR);
          if (pfd >= 0) {
            fd_ = pfd;
            totalSize_ = metaTotal;
            blocks_ = (totalSize_ + BLOCK_SIZE - 1) / BLOCK_SIZE;
            maxBlocks_ = (int)(blocks_ > 2 ? blocks_ : 2);
            windowBlocks_ = std::min(maxBlocks_ - 1, PREFETCH_WINDOW_MAX);
            if (windowBlocks_ < 1) { windowBlocks_ = 1; }
            mode_ = 3;
            persistHave_ = prefix;
            slotBlock_.assign((size_t)maxBlocks_, -1);
            slotReady_.assign((size_t)maxBlocks_, 0);
            slotBytes_.assign((size_t)maxBlocks_, 0);
            buf_.assign((size_t)BLOCK_SIZE, 0);
            persistentReady_.assign((size_t)blocks_, 0);
            for (int64_t id = 0; id < blocks_ && id * BLOCK_SIZE < persistHave_; id++) {
              persistentReady_[(size_t)id] = 1;
            }
            AVDictionary* popts = nullptr;
            if (!headers.empty()) { av_dict_set(&popts, "headers", headers.c_str(), 0); }
            av_dict_set(&popts, "rw_timeout", "15000000", 0);
            int pr = avio_open2(&up_, url.c_str(), AVIO_FLAG_READ, icb, &popts);
            av_dict_free(&popts);
            if (pr < 0 || up_ == nullptr) {
              if (up_ != nullptr) { avio_closep(&up_); up_ = nullptr; }
              localPartial_ = true;
              active_ = true;
              stop_.store(false);
              lastUpstreamPos_ = -1;
              pos_ = 0;
              playBlock_.store(0);
              blocksFetched_.store(0);
              KD_LOGW("stream cache: music cache offline, playing cached prefix %lld/%lld bytes",
                (long long)persistHave_, (long long)totalSize_);
              return true;
            }
            const int64_t upTotal = avio_size(up_);
            if (upTotal > 0 && upTotal != totalSize_) {
              totalSize_ = upTotal;
              blocks_ = (totalSize_ + BLOCK_SIZE - 1) / BLOCK_SIZE;
              maxBlocks_ = (int)(blocks_ > 2 ? blocks_ : 2);
              windowBlocks_ = std::min(maxBlocks_ - 1, PREFETCH_WINDOW_MAX);
              if (windowBlocks_ < 1) { windowBlocks_ = 1; }
              slotBlock_.assign((size_t)maxBlocks_, -1);
              slotReady_.assign((size_t)maxBlocks_, 0);
              slotBytes_.assign((size_t)maxBlocks_, 0);
              if ((int64_t)persistentReady_.size() < blocks_) { persistentReady_.resize((size_t)blocks_, 0); }
              for (size_t i = 0; i < persistentReady_.size(); i++) {
                if ((int64_t)i * BLOCK_SIZE >= persistHave_) { persistentReady_[i] = 0; }
              }
              writeCacheMeta(cacheFile, totalSize_);
            }
            active_ = true;
            stop_.store(false);
            lastUpstreamPos_ = 0;
            pos_ = 0;
            playBlock_.store(0);
            blocksFetched_.store(0);
            prefetch_ = std::thread(&StreamCache::prefetchLoop, this);
            KD_LOGI("stream cache: music cache resume, cached prefix %lld/%lld bytes",
              (long long)persistHave_, (long long)totalSize_);
            return true;
          }
        }
      }
    }
    AVDictionary* opts = nullptr;
    if (!headers.empty()) { av_dict_set(&opts, "headers", headers.c_str(), 0); }
    av_dict_set(&opts, "rw_timeout", "15000000", 0);
    int r = avio_open2(&up_, url.c_str(), AVIO_FLAG_READ, icb, &opts);
    av_dict_free(&opts);
    if (r < 0 || up_ == nullptr) {
      char eb[96] = { 0 };
      av_strerror(r, eb, sizeof(eb));
      reason_ = std::string("打开上游失败（") + (eb[0] != '\0' ? eb : "unknown") + "）";
      if (up_ != nullptr) { avio_closep(&up_); }
      return false;
    }
    const int64_t total = avio_size(up_);
    if (total <= 0) {
      reason_ = "无法获取内容长度（非渐进式流或服务器不支持 Range）";
      avio_closep(&up_);
      return false;
    }
    int64_t limitBytes = (mode == 1) ? MEMORY_BUDGET : (int64_t)limitMB * 1024 * 1024;
    if (limitBytes < 2 * BLOCK_SIZE) { limitBytes = 2 * BLOCK_SIZE; }
    int maxBlocks = (int)(limitBytes / BLOCK_SIZE);
    int64_t blocks = (total + BLOCK_SIZE - 1) / BLOCK_SIZE;
    if ((int64_t)maxBlocks > blocks) { maxBlocks = (int)blocks; }
    if (mode == 3) { maxBlocks = (int)(blocks > 2 ? blocks : 2); }
    if (maxBlocks < 2) {
      reason_ = "文件过小，无需缓存";
      avio_closep(&up_);
      return false;
    }
    totalSize_ = total;
    blocks_ = blocks;
    maxBlocks_ = maxBlocks;
    windowBlocks_ = std::min(maxBlocks - 1, PREFETCH_WINDOW_MAX);
    if (windowBlocks_ < 1) { windowBlocks_ = 1; }
    mode_ = mode;
    slotBlock_.assign((size_t)maxBlocks_, -1);
    slotReady_.assign((size_t)maxBlocks_, 0);
    slotBytes_.assign((size_t)maxBlocks_, 0);
    buf_.assign((size_t)BLOCK_SIZE, 0);
    if (mode_ == 2) {
      char path[768];
      snprintf(path, sizeof(path), "%s/kgd_vcache_%d_%lld.tmp", dir.c_str(), (int)getpid(),
        (long long)++g_cacheSeq);
      fd_ = ::open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
      if (fd_ < 0) {
        reason_ = "无法创建磁盘缓存文件（errno=" + std::to_string(errno) + "）";
        avio_closep(&up_);
        return false;
      }
      // Keep the path until close(): the file is removed when playback ends (and a manual
      // "清空视频缓存" can also unlink it while playing; the open fd stays valid until close).
      vcachePath_ = path;
    } else if (mode_ == 3) {
      // Persistent music cache: blocks are written at their real file offsets; the continuous
      // cached prefix is kept after close (full or partial) so the played part can be reused
      // locally, even without network.
      fd_ = ::open(cacheFile.c_str(), O_RDWR | O_CREAT | O_TRUNC, 0600);
      if (fd_ < 0) {
        reason_ = "无法创建音乐缓存文件（errno=" + std::to_string(errno) + "）";
        avio_closep(&up_);
        return false;
      }
      persistentReady_.assign((size_t)blocks_, 0);
      persistHave_ = 0;
      localPartial_ = false;
      writeCacheMeta(cacheFile, totalSize_);
    } else {
      slotData_.assign((size_t)maxBlocks_, std::vector<uint8_t>());
    }
    active_ = true;
    stop_.store(false);
    lastUpstreamPos_ = 0;
    pos_ = 0;
    playBlock_.store(0);
    blocksFetched_.store(0);
    if (!(mode_ == 3 && cachedFileOnly_)) {
      prefetch_ = std::thread(&StreamCache::prefetchLoop, this);
    }
    return true;
  }

  void close() {
    stop_.store(true);
    {
      std::lock_guard<std::mutex> lk(mu_);
      cv_.notify_all();
    }
    if (prefetch_.joinable()) { prefetch_.join(); }
    if (fd_ >= 0 && mode_ == 3 && !cachedFileOnly_ && !persistPath_.empty()) {
      // Keep the continuous cached prefix (already-played part) on disk so a later playback —
      // even without network — can start from the local cache. A complete file is kept as a
      // full local cache; incomplete files are truncated to the continuous prefix.
      int64_t prefixBlocks = 0;
      const int64_t n = (int64_t)persistentReady_.size();
      while (prefixBlocks < n && persistentReady_[(size_t)prefixBlocks] == 1) { prefixBlocks++; }
      int64_t keep = prefixBlocks * BLOCK_SIZE;
      if (keep > totalSize_) { keep = totalSize_; }
      if (keep > 0) {
        if (::ftruncate(fd_, (off_t)keep) != 0) {
          KD_LOGW("stream cache: ftruncate music cache failed errno=%d", errno);
        }
        if (keep >= totalSize_) { ::unlink(metaPathOf(persistPath_).c_str()); }
        KD_LOGI("stream cache: music cache kept %lld/%lld bytes", (long long)keep, (long long)totalSize_);
      } else {
        ::unlink(persistPath_.c_str());
        ::unlink(metaPathOf(persistPath_).c_str());
      }
    }
    if (fd_ >= 0) {
      ::close(fd_);
      fd_ = -1;
    }
    if (!vcachePath_.empty()) {
      ::unlink(vcachePath_.c_str());
      vcachePath_.clear();
    }
    cachedFileOnly_ = false;
    localPartial_ = false;
    persistHave_ = 0;
    persistPath_.clear();
    persistentReady_.clear();
    if (up_ != nullptr) { avio_closep(&up_); }
    active_ = false;
    slotBlock_.clear();
    slotReady_.clear();
    slotBytes_.clear();
    slotData_.clear();
    buf_.clear();
  }

  std::string describe() const {
    char b[320];
    const int64_t limitMB = (int64_t)maxBlocks_ * BLOCK_SIZE / (1024 * 1024);
    const char* mname = mode_ == 1 ? "memory" : (mode_ == 2 ? "disk" :
      (cachedFileOnly_ ? "music-cached" : (localPartial_ ? "music-offline" : (persistHave_ > 0 ? "music-partial" : "music"))));
    snprintf(b, sizeof(b),
      "mode=%s block=512KB slots=%d limit=%lldMB window=%d blocks total=%.1fMB fetchedBlocks=%lld cached=%lld",
      mname, maxBlocks_, (long long)limitMB, windowBlocks_,
      totalSize_ / 1048576.0, (long long)blocksFetched_.load(), (long long)persistHave_);
    return std::string(b);
  }

  // v2.9: number of upstream blocks fetched so far (playback telemetry).
  long long fetchedBlocks() const { return blocksFetched_.load(); }

 private:
  static std::atomic<long long> g_cacheSeq;

  bool fetchBlock(int64_t id) {
    std::unique_lock<std::mutex> lk(mu_);
    if (stop_.load() || id < 0 || id >= blocks_) { return false; }
    if (mode_ == 3 && id < (int64_t)persistentReady_.size() && persistentReady_[(size_t)id] == 1) {
      return true;  // already present in the persistent cache file (cached prefix / fetched block)
    }
    const int slot = (int)(id % maxBlocks_);
    for (;;) {
      if (stop_.load()) { return false; }
      if (slotBlock_[slot] == id && slotReady_[slot] == 2) { return true; }
      if (slotReady_[slot] == 1) {
        // Another thread (reader or prefetcher) is filling this slot; wait for it.
        cv_.wait_for(lk, std::chrono::milliseconds(50));
        continue;
      }
      // Claim the slot for this block.
      slotBlock_[slot] = id;
      slotReady_[slot] = 1;
      slotBytes_[slot] = 0;
      lk.unlock();
      const int got = fetchIntoSlot(id, slot);
      lk.lock();
      if (slotBlock_[slot] != id) {
        lk.unlock();
        return false;
      }
      if (got < 0) {
        slotBlock_[slot] = -1;
        slotReady_[slot] = 0;
        cv_.notify_all();
        lk.unlock();
        return false;
      }
      slotBytes_[slot] = got;
      slotReady_[slot] = 2;
      if (mode_ == 3 && id >= 0 && id < (int64_t)persistentReady_.size()) { persistentReady_[(size_t)id] = 1; }
      blocksFetched_.fetch_add(1);
      cv_.notify_all();
      lk.unlock();
      return true;
    }
  }

  // Reads one block from upstream into the given slot. Returns bytes read (>= 1) or -1.
  int fetchIntoSlot(int64_t id, int slot) {
    std::lock_guard<std::mutex> iol(ioMu_);
    if (stop_.load() || up_ == nullptr) { return -1; }
    const int64_t off = id * BLOCK_SIZE;
    const int64_t want64 = std::min(BLOCK_SIZE, totalSize_ - off);
    if (want64 <= 0) { return -1; }
    const int want = (int)want64;
    if (lastUpstreamPos_ != off) {
      const int64_t sr = avio_seek(up_, off, SEEK_SET);
      if (sr < 0) {
        if (!seekFailLogged_) {
          seekFailLogged_ = true;
          KD_LOGW("stream cache: upstream seek to %lld failed (%lld)", (long long)off, (long long)sr);
        }
        return -1;
      }
    }
    int got = 0;
    while (got < want) {
      const int chunk = std::min(want - got, 1 << 20);
      const int n = avio_read(up_, buf_.data() + got, chunk);
      if (n <= 0) { break; }
      got += n;
    }
    if (got <= 0) {
      lastUpstreamPos_ = -1;
      return -1;
    }
    lastUpstreamPos_ = off + got;
    if (mode_ == 1) {
      slotData_[slot].assign(buf_.begin(), buf_.begin() + got);
    } else {
      const int64_t dstOff = (mode_ == 3) ? off : (int64_t)slot * BLOCK_SIZE;
      int written = 0;
      while (written < got) {
        const int64_t w = pwrite(fd_, buf_.data() + written, (size_t)(got - written), (off_t)(dstOff + written));
        if (w <= 0) {
          if (w < 0 && errno == EINTR) { continue; }
          KD_LOGW("stream cache: pwrite failed errno=%d", errno);
          return -1;
        }
        written += (int)w;
      }
    }
    return got;
  }

  // Copies cached bytes of block `id` starting at `offInBlock` into dst. Returns bytes copied,
  // 0 at the end of that block, -1 when the block is not currently cached.
  int copyOut(int64_t id, int offInBlock, uint8_t* dst, int maxN) {
    std::lock_guard<std::mutex> lk(mu_);
    if (mode_ == 3) {
      if (id < 0 || id >= (int64_t)persistentReady_.size() || persistentReady_[(size_t)id] == 0) { return -1; }
      const int64_t blockStart = id * BLOCK_SIZE;
      int64_t avail = totalSize_ - blockStart - offInBlock;
      if (avail <= 0) { return 0; }
      const int n = (int)std::min<int64_t>(maxN, avail);
      if (cachedFileOnly_) {}
      const int64_t base = blockStart + offInBlock;
      int got = 0;
      while (got < n) {
        const ssize_t rr = ::pread(fd_, dst + got, (size_t)(n - got), (off_t)(base + got));
        if (rr <= 0) {
          if (rr < 0 && errno == EINTR) { continue; }
          break;
        }
        got += (int)rr;
      }
      return got;
    }
    const int slot = (int)(id % maxBlocks_);
    if (slotBlock_[slot] != id || slotReady_[slot] != 2) { return -1; }
    const int avail = slotBytes_[slot] - offInBlock;
    if (avail <= 0) { return 0; }
    const int n = std::min(maxN, avail);
    if (mode_ == 1) {
      if (slotData_[slot].size() < (size_t)(offInBlock + n)) { return 0; }
      memcpy(dst, slotData_[slot].data() + offInBlock, (size_t)n);
      return n;
    }
    const int64_t base = (int64_t)slot * BLOCK_SIZE + offInBlock;
    int got = 0;
    while (got < n) {
      const ssize_t r = pread(fd_, dst + got, (size_t)(n - got), (off_t)(base + got));
      if (r <= 0) {
        if (r < 0 && errno == EINTR) { continue; }
        break;
      }
      got += (int)r;
    }
    return got;
  }

  int doRead(uint8_t* dst, int size) {
    if (!active_ || dst == nullptr || size <= 0) { return 0; }
    if (mode_ == 3 && cachedFileOnly_) {
      const int64_t remain = totalSize_ - pos_;
      if (remain <= 0) { return AVERROR_EOF; }
      const int want = (int)std::min<int64_t>(size, remain);
      int got = 0;
      while (got < want) {
        const ssize_t rr = ::pread(fd_, dst + got, (size_t)(want - got), (off_t)(pos_ + got));
        if (rr <= 0) {
          if (rr < 0 && errno == EINTR) { continue; }
          return got > 0 ? got : AVERROR(EIO);
        }
        got += (int)rr;
      }
      pos_ += got;
      return got;
    }
    if (mode_ == 3 && localPartial_) {
      // Offline with only a partially cached file: serve the cached prefix locally and end
      // cleanly at its end (no network).
      const int64_t remain = persistHave_ - pos_;
      if (remain <= 0) { return AVERROR_EOF; }
      const int want = (int)std::min<int64_t>(size, remain);
      int got = 0;
      while (got < want) {
        const ssize_t rr = ::pread(fd_, dst + got, (size_t)(want - got), (off_t)(pos_ + got));
        if (rr <= 0) {
          if (rr < 0 && errno == EINTR) { continue; }
          return got > 0 ? got : AVERROR(EIO);
        }
        got += (int)rr;
      }
      pos_ += got;
      return got;
    }
    int total = 0;
    while (total < size) {
      if (stop_.load()) { break; }
      const int64_t p = pos_;
      if (p >= totalSize_) { break; }
      const int64_t id = p / BLOCK_SIZE;
      const int offInBlock = (int)(p % BLOCK_SIZE);
      int n = -1;
      for (int attempt = 0; attempt < 2 && n < 0; attempt++) {
        if (!fetchBlock(id)) { break; }
        n = copyOut(id, offInBlock, dst + total, size - total);
      }
      if (n <= 0) { break; }
      total += n;
      pos_ += n;
    }
    const int64_t pb = pos_ / BLOCK_SIZE;
    if (pb != playBlock_.load()) { playBlock_.store(pb); }
    if (total > 0) { return total; }
    if (mode_ == 3) {
      // Persistent music cache: a failed fetch (weak / lost network) ends the stream cleanly
      // so the already cached part keeps playing like a local source.
      return AVERROR_EOF;
    }
    return AVERROR(EIO);
  }

  int64_t doSeek(int64_t offset, int whence) {
    if (!active_) { return AVERROR(ENOSYS); }
    const int w = whence & ~AVSEEK_FORCE;
    if (w == AVSEEK_SIZE) { return totalSize_; }
    int64_t target = 0;
    if (w == SEEK_SET) { target = offset; }
    else if (w == SEEK_CUR) { target = pos_ + offset; }
    else if (w == SEEK_END) { target = totalSize_ + offset; }
    else { return AVERROR(EINVAL); }
    if (target < 0) { target = 0; }
    if (target > totalSize_) { target = totalSize_; }
    if (mode_ == 3 && localPartial_ && target > persistHave_) { target = persistHave_; }
    pos_ = target;
    playBlock_.store(target / BLOCK_SIZE);
    return pos_;
  }

  void prefetchLoop() {
    while (!stop_.load()) {
      const int64_t pb = playBlock_.load();
      int64_t end = pb + windowBlocks_;
      if (end > blocks_) { end = blocks_; }
      int64_t missing = -1;
      {
        std::lock_guard<std::mutex> lk(mu_);
        for (int64_t id = pb; id < end; id++) {
          const int slot = (int)(id % maxBlocks_);
          if (slotBlock_[slot] != id || slotReady_[slot] != 2) {
            missing = id;
            break;
          }
        }
      }
      if (missing < 0) {
        std::unique_lock<std::mutex> lk(mu_);
        cv_.wait_for(lk, std::chrono::milliseconds(80));
        continue;
      }
      if (!fetchBlock(missing)) {
        std::unique_lock<std::mutex> lk(mu_);
        cv_.wait_for(lk, std::chrono::milliseconds(150));
      }
    }
  }

  std::mutex mu_;
  std::condition_variable cv_;
  std::mutex ioMu_;
  std::atomic<bool> stop_{true};
  std::atomic<int64_t> playBlock_{0};
  std::atomic<long long> blocksFetched_{0};
  std::thread prefetch_;

  bool active_ = false;
  int mode_ = 0;
  int maxBlocks_ = 0;
  int windowBlocks_ = 0;
  int64_t blocks_ = 0;
  int64_t totalSize_ = 0;
  int64_t pos_ = 0;          // demuxer read position (reader thread only)
  int64_t lastUpstreamPos_ = -1;
  bool seekFailLogged_ = false;
  AVIOContext* up_ = nullptr;
  int fd_ = -1;
  std::vector<int64_t> slotBlock_;
  std::vector<uint8_t> slotReady_;
  std::vector<int> slotBytes_;
  std::vector<std::vector<uint8_t>> slotData_;
  std::vector<uint8_t> buf_;
  std::string reason_;
  std::string persistPath_;
  std::string vcachePath_;
  bool cachedFileOnly_ = false;
  bool localPartial_ = false;
  int64_t persistHave_ = 0;
  std::vector<uint8_t> persistentReady_;
};

std::atomic<long long> StreamCache::g_cacheSeq{0};

// ------------------------------------------------------------------ Player

struct SubtitleCue {
  double startMs = 0;
  double endMs = 0;
  std::string text;
};

class Player {
 public:
  Player() { ring_.assign(RING_FRAMES * OUT_CH, 0); }

  ~Player() {
    abort_ = true;
    cv_.notify_all();
    if (worker_.joinable()) { worker_.join(); }
    cleanup();
  }

  // ---------------- configuration (called from JS thread, before/while opening)

  void setSurface(const std::string& surfaceIdStr, int32_t w, int32_t h) {
    uint64_t sid = 0;
    if (!surfaceIdStr.empty()) {
      // XComponent surface ids are decimal integers on OpenHarmony; accept a 0x prefix
      // as well and ignore surrounding whitespace, but never let "0" look like a surface.
      const char* p = surfaceIdStr.c_str();
      while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') { ++p; }
      int base = 10;
      if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) { base = 16; }
      sid = strtoull(p, nullptr, base);
    }
    std::lock_guard<std::mutex> lk(m_);
    surfaceIdRaw_ = surfaceIdStr;
    surfaceId_ = sid;
    if (w > 0 && h > 0) {
      dispW_ = w;
      dispH_ = h;
    }
    KD_LOGI("setSurface sidRaw=%s sid=%llu size=%dx%d",
      surfaceIdRaw_.c_str(), (unsigned long long)sid, dispW_, dispH_);
    cv_.notify_all();
  }

  int32_t openFd(int32_t fd, double startMs, bool audioOnly, bool disableHw) {
    int dupFd = dup(fd);
    if (dupFd < 0) {
      setErrorNow(5400103, "复制本地文件描述符失败");
      return -1;
    }
    {
      std::lock_guard<std::mutex> lk(m_);
      useFd_ = true;
      fd_ = dupFd;
      url_.clear();
      startMs_ = startMs > 0 ? startMs : 0;
      audioOnly_ = audioOnly;
      disableHw_ = disableHw;
      state_ = ST_OPENING;
      paused_ = false;
      pausedPosMs_ = startMs_;
      errCode_ = 0;
      errMsg_.clear();
      abort_ = false;
    }
    KD_LOGI("openFd fd=%d start=%.0fms audioOnly=%d", dupFd, startMs, (int)audioOnly);
    startRenderThread();
    worker_ = std::thread(&Player::workerMain, this);
    return 0;
  }

  int32_t openUrl(const std::string& url, const std::string& headers, double startMs, bool audioOnly,
                  bool disableHw, int cacheMode, const std::string& cacheDir, int cacheLimitMB,
                  const std::string& cacheFile) {
    {
      std::lock_guard<std::mutex> lk(m_);
      useFd_ = false;
      url_ = url;
      headers_ = headers;
      startMs_ = startMs > 0 ? startMs : 0;
      audioOnly_ = audioOnly;
      disableHw_ = disableHw;
      cacheMode_ = (cacheMode == 1 || cacheMode == 2 || cacheMode == 3) ? cacheMode : 0;
      cacheDir_ = cacheDir;
      cacheLimitMB_ = cacheLimitMB >= 512 ? (cacheLimitMB > 2048 ? 2048 : cacheLimitMB) : 1024;
      cacheFile_ = cacheFile;
      state_ = ST_OPENING;
      paused_ = false;
      pausedPosMs_ = startMs_;
      errCode_ = 0;
      errMsg_.clear();
      abort_ = false;
    }
    KD_LOGI("openUrl start=%.0fms audioOnly=%d urlLen=%zu cacheMode=%d cacheLimitMB=%d musicCache=%d",
      startMs, (int)audioOnly, url.size(), cacheMode_, cacheLimitMB_, (int)!cacheFile_.empty());
    startRenderThread();
    worker_ = std::thread(&Player::workerMain, this);
    return 0;
  }

  void play() {
    std::lock_guard<std::mutex> lk(m_);
    if (state_ == ST_PAUSED) {
      paused_ = false;
      state_ = ST_PLAYING;
      wallBaseMs_ = pausedPosMs_;
      wallStartUs_ = av_gettime_relative();
      KD_LOGI("resume at %.0fms", pausedPosMs_);
      cv_.notify_all();
    }
  }

  void pause() {
    std::lock_guard<std::mutex> lk(m_);
    if (state_ == ST_PLAYING) {
      pausedPosMs_ = currentPositionLocked();
      paused_ = true;
      state_ = ST_PAUSED;
      KD_LOGI("pause at %.0fms", pausedPosMs_);
      cv_.notify_all();
    }
  }

  void seek(double ms) {
    std::lock_guard<std::mutex> lk(m_);
    if (state_ != ST_PLAYING && state_ != ST_PAUSED && state_ != ST_COMPLETED && state_ != ST_READY) { return; }
    double target = ms < 0 ? 0 : ms;
    if (durationMs_ > 0 && target > durationMs_) { target = durationMs_; }
    seekTargetMs_ = target;
    seekRequested_ = true;
    pausedPosMs_ = target;
    if (state_ == ST_COMPLETED) {
      state_ = paused_ ? ST_PAUSED : ST_PLAYING;
      wallBaseMs_ = target;
      wallStartUs_ = av_gettime_relative();
    }
    KD_LOGI("seek request %.0fms", target);
    cv_.notify_all();
  }

  void setVolume(double v) {
    std::lock_guard<std::mutex> lk(m_);
    volume_ = v < 0 ? 0 : (v > 1 ? 1 : v);
  }

  void setEq(double g0, double g1, double g2, double g3, double g4, double preamp) {
    std::lock_guard<std::mutex> lk(m_);
    eqGainDb_[0] = g0; eqGainDb_[1] = g1; eqGainDb_[2] = g2; eqGainDb_[3] = g3; eqGainDb_[4] = g4;
    eqPreamp_ = preamp > 0 ? preamp : 1.0;
    eqDirty_ = true;
  }

  // Video aspect mode: original | fill | stretch | tile. Takes effect on the next rendered
  // frame (FFmpeg RGBA path) or on the next pump / immediately through the Surface scaling
  // mode (AVCodec hardware path).
  void setAspect(const std::string& mode) {
    std::string m = sanitizeAspectMode(mode);
    std::lock_guard<std::mutex> lk(m_);
    if (aspectMode_ != m) {
      aspectMode_ = m;
      KD_LOGI("aspect mode -> %s", m.c_str());
    }
  }

  std::string getDecoderInfo() {
    std::lock_guard<std::mutex> lk(m_);
    return decInfo_.empty() ? std::string("—") : decInfo_;
  }

  // ---------------- getters (polled from JS)

  int32_t getState() { std::lock_guard<std::mutex> lk(m_); return state_; }
  double getPosition() { std::lock_guard<std::mutex> lk(m_); return currentPositionLocked(); }
  double getDuration() { std::lock_guard<std::mutex> lk(m_); return durationMs_; }
  int32_t getVideoW() { std::lock_guard<std::mutex> lk(m_); return videoW_; }
  int32_t getVideoH() { std::lock_guard<std::mutex> lk(m_); return videoH_; }
  int32_t getErrCode() { std::lock_guard<std::mutex> lk(m_); return errCode_; }
  double getBuffering() {
    std::lock_guard<std::mutex> lk(m_);
    if (state_ != ST_PLAYING && state_ != ST_PAUSED) { return state_ == ST_OPENING ? 1 : 100; }
    const double sec = (double)rCount_ / (double)(OUT_RATE * OUT_CH);
    double pct = sec / 2.0 * 100.0;
    if (pct > 100) { pct = 100; }
    if (pct < 1) { pct = 1; }
    return pct;
  }

  std::string getErrMsg() { std::lock_guard<std::mutex> lk(m_); return errMsg_; }

  // ---- track list ("type\tindex\tcodec\tlanguage\ttitle\tchannels\tselected" per line)
  std::string getTracks() { std::lock_guard<std::mutex> lk(m_); return tracksText_; }
  // Currently displayed subtitle cue (empty when no subtitle is active at this position).
  std::string getSubtitleText() { std::lock_guard<std::mutex> lk(m_); return subtitleText_; }
  // Requests an audio / subtitle stream switch; applied by the worker thread.
  void requestAudioTrack(int idx) {
    std::lock_guard<std::mutex> lk(m_);
    if (idx < 0) { return; }
    pendingAudio_ = idx;
    cv_.notify_all();
  }
  void requestSubtitleTrack(int idx) {
    std::lock_guard<std::mutex> lk(m_);
    pendingSub_ = idx < 0 ? -1 : idx;
    cv_.notify_all();
  }

  // Rendering diagnostics used by the UI to detect a black screen (decoder "playing"
  // without a single frame ever reaching the XComponent Surface).
  std::string getRenderStats() {
    return "windowReady=" + std::string(windowReady_ ? "1" : "0") +
      " framesRendered=" + std::to_string(videoFramesRendered_.load()) +
      " framesDecoded=" + std::to_string(videoFramesDecoded_.load()) +
      " blitFails=" + std::to_string(blitFails_) +
      " lastBlitRet=" + std::to_string(blitLastRet_) +
      " winCreateFails=" + std::to_string(winCreateFails_) +
      " flushOk=" + std::to_string(flushOkCount_) +
      " hwActive=" + std::string(hwActive_ ? "1" : "0") +
      " hwFed=" + std::to_string(hwFramesFed_) +
      " hwOut=" + std::to_string(hwFramesOut_) +
      " hwRendered=" + std::to_string(hwFramesRendered_) +
      " framesDropped=" + std::to_string(videoFramesDropped_.load()) +
      " renderMs=" + std::to_string(renderAvgUs_.load() / 1000) +
      " cache=" + std::string(cache_.active() ? (cacheMode_ == 1 ? "memory" : (cacheMode_ == 2 ? "disk" : "music")) : "off") +
      " buf=" + bufInfo_;
  }

  std::string getInfo() {
    std::lock_guard<std::mutex> lk(m_);
    char buf[1024];
    snprintf(buf, sizeof(buf),
      "video=%s %dx%d audio=%s %dHz ch=%d hasVideo=%d hasAudio=%d sidRaw=%s sid=%llu win=%dx%d winReady=%d frames=%lld "
      "rate=48000->%d dec=%s aspect=%s",
      videoCodec_.empty() ? "-" : videoCodec_.c_str(), videoW_, videoH_,
      audioCodec_.empty() ? "-" : audioCodec_.c_str(), audioSampleRate_, audioChannels_,
      (int)hasVideo_, (int)hasAudio_, surfaceIdRaw_.empty() ? "-" : surfaceIdRaw_.c_str(),
      (unsigned long long)surfaceId_, dispW_, dispH_, (int)windowReady_, videoFramesRendered_.load(), OUT_RATE,
      decInfo_.c_str(), aspectMode_.c_str());
    return std::string(buf);
  }

  void stopAndCleanup() {
    abort_ = true;
    {
      std::lock_guard<std::mutex> lk(m_);
      state_ = ST_IDLE;
    }
    cv_.notify_all();
    if (worker_.joinable()) { worker_.join(); }
    cleanup();
  }

 private:
  // ---------------- shared state (guarded by m_)
  std::mutex m_;
  std::condition_variable cv_;
  int state_ = ST_IDLE;
  bool paused_ = false;
  bool abort_ = false;
  bool seekRequested_ = false;
  double seekTargetMs_ = 0;
  double pausedPosMs_ = 0;
  double startMs_ = 0;
  double durationMs_ = 0;
  int errCode_ = 0;
  std::string errMsg_;
  // clock
  bool hasAudio_ = false;
  bool hasVideo_ = false;
  bool audioEof_ = false;
  bool audioClockStarted_ = false;
  double audioClockBaseMs_ = 0;
  double firstAudioPtsMs_ = 0;
  double framesConsumed_ = 0;
  double wallBaseMs_ = 0;
  int64_t wallStartUs_ = 0;
  int64_t playStartUs_ = 0;
  // audio
  double volume_ = 1.0;
  double eqGainDb_[EQ_BANDS] = { 0, 0, 0, 0, 0 };
  double eqPreamp_ = 1.0;
  bool eqDirty_ = true;
  bool eqActive_ = false;
  Biquad eq_[EQ_BANDS];
  std::vector<int16_t> ring_;
  size_t rHead_ = 0;
  size_t rCount_ = 0;
  // surface / video info
  std::string surfaceIdRaw_;
  uint64_t surfaceId_ = 0;
  int32_t dispW_ = 0;
  int32_t dispH_ = 0;
  int32_t videoW_ = 0;
  int32_t videoH_ = 0;
  std::string videoCodec_;
  std::string softDecName_;
  std::string audioCodec_;
  int audioSampleRate_ = 0;
  int audioChannels_ = 0;
  bool windowReady_ = false;
  std::atomic<long long> videoFramesRendered_{0};
  std::atomic<long long> videoFramesDecoded_{0};
  std::atomic<long long> videoFramesDropped_{0};
  std::atomic<int> renderAvgUs_{0};
  std::atomic<int> decodeAvgUs_{0};
  std::atomic<bool> fastScale_{false};
  // Per-surface-buffer content layout key: used to clear black bars only on layout change.
  std::map<uint64_t, uint64_t> winLayoutKeys_;
  // Cached mmap of each surface buffer (fd -> mapping). The buffer queue recycles a handful of
  // buffers, so keeping the mapping avoids mmap/munmap + page faults on every single frame.
  struct WinMapEntry {
    uint8_t* base = nullptr;
    size_t size = 0;
  };
  std::map<uint64_t, WinMapEntry> winMapCache_;
  void releaseWinMaps() {
    for (std::map<uint64_t, WinMapEntry>::iterator it = winMapCache_.begin(); it != winMapCache_.end(); ++it) {
      if (it->second.base != nullptr) { munmap(it->second.base, it->second.size); }
    }
    winMapCache_.clear();
  }
  // aspect mode + human readable decoder description (guarded by m_)
  std::string aspectMode_ = "original";
  std::string decInfo_;
  // input
  // track selection & subtitles (in-app engine)
  AVCodecContext* subCtx_ = nullptr;   // worker-thread owned subtitle decoder
  int subIndex_ = -1;                  // worker-thread owned selected subtitle stream (-1 off)
  bool subRaw_ = false;                // built-in text subtitle parser used (no libavcodec subtitle decoder linked)
  int pendingAudio_ = -1;              // guarded by m_: requested audio stream (-1 none)
  int pendingSub_ = -2;                // guarded by m_: -2 none, -1 off, >=0 stream
  std::vector<SubtitleCue> subCues_;   // guarded by m_
  std::string subtitleText_;           // guarded by m_
  std::string tracksText_;             // guarded by m_
  bool useFd_ = false;
  int fd_ = -1;
  std::string url_;
  std::string headers_;
  bool audioOnly_ = false;
  bool disableHw_ = false; // when true, skip system AVCodec and go straight to FFmpeg software video decode
  int cacheMode_ = 0;      // 0 off, 1 memory (64 MiB RAM), 2 disk (temp file, below limit), 3 music persistent file
  std::string cacheDir_;
  int cacheLimitMB_ = 1024;
  std::string cacheFile_;  // persistent music cache file path (cacheMode 3)

  // ---------------- worker-thread-owned
  std::thread worker_;
  FdIo fdIo_;
  AVIOContext* avio_ = nullptr;
  StreamCache cache_;
  AVIOContext* cacheAvio_ = nullptr;
  AVFormatContext* fmt_ = nullptr;
  AVCodecContext* vctx_ = nullptr;
  AVCodecContext* actx_ = nullptr;
  AVStream* vstream_ = nullptr;
  AVStream* astream_ = nullptr;
  int videoIndex_ = -1;
  int audioIndex_ = -1;
  AVPacket* pkt_ = nullptr;
  AVFrame* vframe_ = nullptr;
  AVFrame* aframe_ = nullptr;
  SwsContext* sws_ = nullptr;          // legacy single-thread swscale (fallback)
  SwsContext* swsf_ = nullptr;         // FFmpeg 9 swscale graph context (multi-threaded scaling)
  AVFrame* swsDst_ = nullptr;          // destination frame descriptor for sws_scale_frame()
  bool swsfFailed_ = false;            // new scaling API failed -> stay on legacy swscale
  int swsThreads_ = 0;
  int swsSrcW_ = 0, swsSrcH_ = 0, swsSrcFmt_ = -1, swsDstW_ = 0, swsDstH_ = 0;
  SwrContext* swr_ = nullptr;
  OHNativeWindow* win_ = nullptr;
  uint64_t appliedSid_ = 0;
  int outW_ = 0, outH_ = 0;
  std::vector<uint8_t> rgba_;
  OH_AudioStreamBuilder* builder_ = nullptr;
  OH_AudioRenderer* renderer_ = nullptr;
  bool audioRendererOk_ = false;
  bool audioBaseLocalSet_ = false;
  int64_t openDeadlineUs_ = 0;
  double lastVideoPtsMs_ = 0;
  double lastAudioPtsMs_ = 0;
  int winCreateFails_ = 0;
  int winNoSurfaceFrames_ = 0;
  int blitFails_ = 0;
  int blitLastRet_ = 0;
  int flushOkCount_ = 0;
  std::string bufInfo_;
  // --- hardware video decode (OH_VideoDecoder, Surface output) — worker-thread owned ---
  bool hwActive_ = false;
  bool hwNeedSoftRestart_ = false;
  OH_AVCodec* hwDec_ = nullptr;
  OHNativeWindow* hwWin_ = nullptr;
  uint64_t hwSid_ = 0;
  int32_t hwDispW_ = 0;
  int32_t hwDispH_ = 0;
  std::string hwName_;
  std::string hwMime_;
  std::string hwLabel_;
  std::string hwFallback_;
  std::string appliedAspect_;
  // --- NVDEC (NVIDIA CUDA) hardware video decode via FFmpeg hwaccel — worker-thread owned ---
  bool nvActive_ = false;
  std::string nvName_;
  std::string nvFallback_;
  AVBufferRef* nvHwDev_ = nullptr;
  AVFrame* nvSwFrame_ = nullptr;
  int nvTransferFails_ = 0;
  AVBSFContext* bsf_ = nullptr;
  std::deque<HwPendingPkt> hwPending_;
  std::deque<HwOutBuf> hwOuts_;
  std::vector<uint32_t> hwFreeInputs_;
  // Asynchronous callback mode (OpenHarmony codecs that reject synchronous QueryInputBuffer
  // with AV_ERR_OPERATE_NOT_PERMIT). Protected by hwCbM_, never by m_.
  bool hwAsync_ = false;
  std::mutex hwCbM_;
  std::vector<uint32_t> hwAsyncInputs_;
  std::deque<HwOutBuf> hwAsyncOutputs_;
  bool hwEosQueued_ = false;
  std::atomic<bool> hwEosDrained_{false};
  bool hwDemuxDone_ = false;
  int64_t hwEosQueueUs_ = 0;
  int64_t hwFirstFeedUs_ = 0;
  int64_t hwStartUs_ = 0;
  long long hwFramesFed_ = 0;
  long long hwFramesOut_ = 0;
  long long hwFramesRendered_ = 0;
  double hwDropUntilMs_ = 0;
  double softResumeDropMs_ = 0;
  // software RGBA staging buffer (used for fill / tile / letterbox crop-copy)
  std::vector<uint8_t> scaled_;
  // Decode-ahead queue for software video: the worker keeps decoding while the front frame is
  // waiting for its presentation time, instead of blocking the decoder on every frame's clock.
  struct QueuedVideoFrame {
    AVFrame* frame = nullptr;
    double ptsMs = 0;
  };
  std::deque<QueuedVideoFrame> vq_;
  static const int kVideoQueueAhead = 3;

  // v2.9: software render pipeline. The worker thread decodes and paces frames; swscale
  // conversion + surface flush run on a dedicated render thread so 4K HEVC 10-bit decoding and
  // scaling overlap instead of serialising on one thread (4K titles were visibly less smooth
  // than lighter clips when decode + scale together exceeded the frame interval).
  struct RenderJob {
    AVFrame* frame = nullptr;
    uint64_t gen = 0;
  };
  std::thread renderThread_;
  std::mutex rqMu_;
  std::condition_variable rqCv_;
  std::condition_variable rqSpaceCv_;
  std::deque<RenderJob> rq_;
  bool renderStop_ = false;
  uint64_t renderGen_ = 0;
  bool firstFrameSubmitted_ = false;
  static const size_t kRenderQueueMax = 2;
  std::vector<int16_t> audioTmp_;
  bool swsFastMode_ = false;

  // ---------------- error helpers
  void setErrorNow(int code, const std::string& msg) {
    std::lock_guard<std::mutex> lk(m_);
    state_ = ST_ERROR;
    errCode_ = code;
    errMsg_ = msg;
  }

  void fail(int code, const std::string& msg) {
    std::lock_guard<std::mutex> lk(m_);
    if (abort_) { return; }
    state_ = ST_ERROR;
    errCode_ = code;
    errMsg_ = msg;
    KD_LOGE("fail code=%d msg=%s", code, msg.c_str());
    cv_.notify_all();
  }

  // ---------------- clock
  double currentPositionLocked() {
    const double dur = durationMs_;
    if (state_ == ST_COMPLETED && dur > 0) { return dur; }
    double pos = pausedPosMs_;
    if (hasAudio_ && audioClockStarted_) {
      pos = audioClockBaseMs_ + framesConsumed_ * 1000.0 / (double)OUT_RATE;
    } else if (state_ == ST_PLAYING && !paused_) {
      pos = wallBaseMs_ + (double)(av_gettime_relative() - wallStartUs_) / 1000.0;
    }
    if (pos < 0) { pos = 0; }
    if (dur > 0 && pos > dur) { pos = dur; }
    return pos;
  }

  // resume / initial audio base
  void resetAudioClockForSeek(double targetMs) {
    // caller holds m_
    rHead_ = 0;
    rCount_ = 0;
    audioClockStarted_ = false;
    framesConsumed_ = 0;
    audioClockBaseMs_ = targetMs;
    firstAudioPtsMs_ = targetMs;
    wallBaseMs_ = targetMs;
    wallStartUs_ = av_gettime_relative();
    audioEof_ = false;
    for (int i = 0; i < EQ_BANDS; i++) { eq_[i].reset(); }
  }

  // ---------------- audio callback
  static OH_AudioData_Callback_Result audioWriteCb(OH_AudioRenderer* renderer, void* userData,
                                                   void* audioData, int32_t audioDataSize) {
    (void)renderer;
    Player* p = (Player*)userData;
    if (p != nullptr) {
      p->fillAudio((int16_t*)audioData, audioDataSize / (int32_t)(sizeof(int16_t) * OUT_CH));
    }
    return AUDIO_DATA_CALLBACK_RESULT_VALID;
  }

  void fillAudio(int16_t* out, int frames) {
    if (out == nullptr || frames <= 0) { return; }
    std::lock_guard<std::mutex> lk(m_);
    const size_t need = (size_t)frames * OUT_CH;
    size_t got = 0;
    const bool playing = (state_ == ST_PLAYING) && !paused_ && !abort_;
    if (playing && rCount_ > 0) {
      got = std::min(need, rCount_);
      got -= got % OUT_CH;
      const size_t first = std::min(got, ring_.size() - rHead_);
      memcpy(out, &ring_[rHead_], first * sizeof(int16_t));
      if (got > first) { memcpy(out + first, &ring_[0], (got - first) * sizeof(int16_t)); }
      rHead_ = (rHead_ + got) % ring_.size();
      rCount_ -= got;
      if (!audioClockStarted_) {
        audioClockStarted_ = true;
        audioClockBaseMs_ = firstAudioPtsMs_;
        framesConsumed_ = 0;
      }
      framesConsumed_ += (double)(got / OUT_CH);
    }
    if (got < need) { memset(out + got, 0, (need - got) * sizeof(int16_t)); }
    if (playing && audioEof_ && rCount_ == 0 && got == 0 && state_ == ST_PLAYING) {
      state_ = ST_COMPLETED;
      pausedPosMs_ = durationMs_ > 0 ? durationMs_ : currentPositionLocked();
      KD_LOGI("audio drained -> completed at %.0fms", pausedPosMs_);
      cv_.notify_all();
    }
    if (got == 0) { return; }
    if (eqDirty_) {
      bool any = false;
      for (int b = 0; b < EQ_BANDS; b++) {
        eq_[b].peaking(EQ_FREQS[b], eqGainDb_[b]);
        if (std::fabs(eqGainDb_[b]) >= 0.05) { any = true; }
      }
      eqActive_ = any;
      eqDirty_ = false;
    }
    const double vol = volume_;
    if (vol == 1.0 && !eqActive_) { return; }
    const size_t n = got; // only real samples, trailing silence stays zero
    for (size_t i = 0; i < n; i += OUT_CH) {
      for (int ch = 0; ch < OUT_CH; ch++) {
        double x = (double)out[i + ch] / 32768.0 * vol;
        if (eqActive_) {
          for (int b = 0; b < EQ_BANDS; b++) { x = eq_[b].process(x, ch); }
          x *= eqPreamp_;
        }
        if (x > 1.0) { x = 1.0; }
        if (x < -1.0) { x = -1.0; }
        out[i + ch] = (int16_t)std::lrint(x * 32767.0);
      }
    }
  }

  // ---------------- ring buffer (worker pushes, audio callback pops)
  bool pushSamples(const int16_t* data, size_t samples) {
    std::unique_lock<std::mutex> lk(m_);
    size_t written = 0;
    while (written < samples) {
      if (abort_ || seekRequested_ || state_ == ST_ERROR) { return false; }
      size_t space = ring_.size() - rCount_;
      if (space < OUT_CH) {
        cv_.wait_for(lk, std::chrono::milliseconds(15));
        continue;
      }
      size_t chunk = std::min(space, samples - written);
      chunk -= chunk % OUT_CH;
      if (chunk == 0) {
        cv_.wait_for(lk, std::chrono::milliseconds(15));
        continue;
      }
      const size_t tail = (rHead_ + rCount_) % ring_.size();
      const size_t first = std::min(chunk, ring_.size() - tail);
      memcpy(&ring_[tail], data + written, first * sizeof(int16_t));
      if (chunk > first) { memcpy(&ring_[0], data + written + first, (chunk - first) * sizeof(int16_t)); }
      rCount_ += chunk;
      written += chunk;
    }
    return true;
  }

  // ---------------- opening
  static int interruptCb(void* opaque) {
    Player* p = (Player*)opaque;
    if (p == nullptr) { return 0; }
    if (p->abort_) { return 1; }
    if (p->openDeadlineUs_ > 0 && av_gettime_relative() > p->openDeadlineUs_) { return 1; }
    return 0;
  }

  bool openInput() {
    if (useFd_) {
      openDeadlineUs_ = av_gettime_relative() + 20000000LL; // 20 s open timeout
      fmt_ = avformat_alloc_context();
      if (fmt_ == nullptr) {
        fail(5400101, "FFmpeg 分配解复用上下文失败");
        return false;
      }
      fmt_->interrupt_callback.callback = &Player::interruptCb;
      fmt_->interrupt_callback.opaque = this;
      int ret = -1;
      if (fd_ < 0) { fail(5400103, "本地文件描述符无效"); return false; }
      fdIo_.fd = fd_;
      unsigned char* buf = (unsigned char*)av_malloc(65536);
      if (buf == nullptr) { fail(5400101, "FFmpeg 分配 IO 缓冲区失败"); return false; }
      avio_ = avio_alloc_context(buf, 65536, 0, &fdIo_, &fdReadCb, nullptr, &fdSeekCb);
      if (avio_ == nullptr) {
        av_free(buf);
        fail(5400101, "FFmpeg 初始化自定义 IO 失败");
        return false;
      }
      fmt_->pb = avio_;
      fmt_->flags |= AVFMT_FLAG_CUSTOM_IO;
      {
        AVDictionary* iopts = nullptr;
        applyFastProbeOptions(&iopts);
        ret = avformat_open_input(&fmt_, nullptr, nullptr, &iopts);
        av_dict_free(&iopts);
      }
      openDeadlineUs_ = 0;
      if (ret < 0) {
        char eb[128] = { 0 };
        av_strerror(ret, eb, sizeof(eb));
        char msg[256];
        snprintf(msg, sizeof(msg), "FFmpeg 打开媒体失败：%s（%d）", eb, ret);
        fail(5400103, msg);
        return false;
      }
      openDeadlineUs_ = av_gettime_relative() + 20000000LL;
      ret = avformat_find_stream_info(fmt_, nullptr);
      openDeadlineUs_ = 0;
      if (ret < 0) {
        char eb[128] = { 0 };
        av_strerror(ret, eb, sizeof(eb));
        char msg[256];
        snprintf(msg, sizeof(msg), "FFmpeg 读取流信息失败：%s（%d）", eb, ret);
        fail(5400103, msg);
        return false;
      }
      KD_LOGI("input opened: format=%s nb_streams=%u dur=%lldus",
        fmt_->iformat != nullptr && fmt_->iformat->name != nullptr ? fmt_->iformat->name : "?",
        fmt_->nb_streams, (long long)fmt_->duration);
      return true;
    }
    const bool lowerHttp = url_.rfind("http://", 0) == 0;
    const bool looksHls = url_.find(".m3u8") != std::string::npos;
    const bool cacheEligible = cacheMode_ == 3 ? (!looksHls && lowerHttp) : (cacheMode_ != 0 && lowerHttp && !looksHls);
    if (cacheMode_ != 0 && !cacheEligible && cacheMode_ != 3) {
      KD_LOGI("stream cache not applicable (mode=%d http=%d hls=%d)", cacheMode_, (int)lowerHttp, (int)looksHls);
    }
    // First attempt uses the block cache when eligible; fall back to a plain HTTP open if the
    // cache cannot be set up or the demuxer fails to open / probe through it.
    for (int attempt = 0; attempt < 2; attempt++) {
      const bool useCache = (attempt == 0) && cacheEligible;
      openDeadlineUs_ = av_gettime_relative() + 20000000LL; // 20 s open timeout
      fmt_ = avformat_alloc_context();
      if (fmt_ == nullptr) {
        fail(5400101, "FFmpeg 分配解复用上下文失败");
        return false;
      }
      fmt_->interrupt_callback.callback = &Player::interruptCb;
      fmt_->interrupt_callback.opaque = this;
      int ret = -1;
      if (useCache) {
        AVIOInterruptCB icb;
        icb.callback = &Player::interruptCb;
        icb.opaque = this;
        if (cache_.open(url_, headers_, cacheMode_, cacheDir_, cacheLimitMB_, &icb, cacheFile_) && cache_.active()) {
          uint8_t* cbuf = (uint8_t*)av_malloc(32768);
          if (cbuf != nullptr) {
            cacheAvio_ = avio_alloc_context(cbuf, 32768, 0, &cache_, &StreamCache::readCb, nullptr, &StreamCache::seekCb);
          } else {
            cache_.close();
          }
          if (cacheAvio_ != nullptr) {
            cacheAvio_->seekable = AVIO_SEEKABLE_NORMAL;
            fmt_->pb = cacheAvio_;
            fmt_->flags |= AVFMT_FLAG_CUSTOM_IO;
            {
              AVDictionary* iopts = nullptr;
              applyFastProbeOptions(&iopts);
              ret = avformat_open_input(&fmt_, nullptr, nullptr, &iopts);
              av_dict_free(&iopts);
            }
            if (ret < 0) {
              char eb[96] = { 0 };
              av_strerror(ret, eb, sizeof(eb));
              KD_LOGW("stream cache open failed (%s), retrying without cache", eb[0] != '\0' ? eb : "unknown");
              // avformat_open_input frees fmt_ on failure when custom IO is used? It sets *ps=NULL.
              if (fmt_ != nullptr) { avformat_close_input(&fmt_); }
              if (cacheAvio_ != nullptr) {
                if (cacheAvio_->buffer != nullptr) { av_free(cacheAvio_->buffer); cacheAvio_->buffer = nullptr; }
                avio_context_free(&cacheAvio_);
              }
              cache_.close();
              openDeadlineUs_ = 0;
              continue;
            }
            if (cacheAvio_ == nullptr) { /* unreachable */ }
          } else {
            KD_LOGW("stream cache unavailable: %s", cache_.reason().c_str());
          }
        } else {
          KD_LOGW("stream cache disabled: %s", cache_.reason().c_str());
        }
        if (ret >= 0 && fmt_ != nullptr) {
          // opened through the cache
        } else if (cache_.active()) {
          // cache opened but avio allocation failed -> close and continue to direct open
          cache_.close();
          if (fmt_ != nullptr) { avformat_close_input(&fmt_); }
          openDeadlineUs_ = 0;
          continue;
        }
      }
      if (!useCache || ret < 0) {
        if (ret < 0 && fmt_ != nullptr && fmt_->pb == nullptr) {
          AVDictionary* opts = nullptr;
          if (!headers_.empty()) { av_dict_set(&opts, "headers", headers_.c_str(), 0); }
          av_dict_set(&opts, "rw_timeout", "15000000", 0);
          applyFastProbeOptions(&opts);
          ret = avformat_open_input(&fmt_, url_.c_str(), nullptr, &opts);
          av_dict_free(&opts);
        }
      }
      if (ret < 0) {
        openDeadlineUs_ = 0;
        if (fmt_ != nullptr) { avformat_close_input(&fmt_); }
        if (cacheAvio_ != nullptr) {
          if (cacheAvio_->buffer != nullptr) { av_free(cacheAvio_->buffer); cacheAvio_->buffer = nullptr; }
          avio_context_free(&cacheAvio_);
        }
        cache_.close();
        continue;
      }
      openDeadlineUs_ = av_gettime_relative() + 20000000LL;
      ret = avformat_find_stream_info(fmt_, nullptr);
      openDeadlineUs_ = 0;
      if (ret < 0) {
        char eb[96] = { 0 };
        av_strerror(ret, eb, sizeof(eb));
        if (useCache) {
          KD_LOGW("stream cache stream-info failed (%s), retrying without cache", eb[0] != '\0' ? eb : "unknown");
          avformat_close_input(&fmt_);
          if (cacheAvio_ != nullptr) {
            if (cacheAvio_->buffer != nullptr) { av_free(cacheAvio_->buffer); cacheAvio_->buffer = nullptr; }
            avio_context_free(&cacheAvio_);
          }
          cache_.close();
          continue;
        }
        char msg[256];
        snprintf(msg, sizeof(msg), "FFmpeg 读取流信息失败：%s（%d）", eb, ret);
        fail(5400103, msg);
        return false;
      }
      if (useCache) {
        KD_LOGI("stream cache active: %s", cache_.describe().c_str());
      }
      KD_LOGI("input opened: format=%s nb_streams=%u dur=%lldus",
        fmt_->iformat != nullptr && fmt_->iformat->name != nullptr ? fmt_->iformat->name : "?",
        fmt_->nb_streams, (long long)fmt_->duration);
      return true;
    }
    fail(5400103, "FFmpeg 打开媒体失败（缓存与直连均不可用）");
    return false;
  }

  static std::string codecName(const AVCodecParameters* par) {
    if (par == nullptr) { return ""; }
    const char* n = avcodec_get_name(par->codec_id);
    return n != nullptr ? std::string(n) : std::string("");
  }

  bool openDecoders() {
    const AVCodec* vcodec = nullptr;
    videoIndex_ = -1;
    audioIndex_ = -1;
    if (!audioOnly_) {
      videoIndex_ = av_find_best_stream(fmt_, AVMEDIA_TYPE_VIDEO, -1, -1, &vcodec, 0);
    }
    const AVCodec* acodec = nullptr;
    audioIndex_ = av_find_best_stream(fmt_, AVMEDIA_TYPE_AUDIO, -1, videoIndex_, &acodec, 0);
    if (audioIndex_ < 0) {
      // Some containers (e.g. mp3/flac) report audio as first stream; retry without hint.
      audioIndex_ = av_find_best_stream(fmt_, AVMEDIA_TYPE_AUDIO, -1, -1, &acodec, 0);
    }
    bool videoCandidate = false;
    if (videoIndex_ >= 0 && videoIndex_ < (int)fmt_->nb_streams) {
      vstream_ = fmt_->streams[videoIndex_];
      if (vstream_ != nullptr && vstream_->codecpar != nullptr &&
          vstream_->codecpar->codec_id != AV_CODEC_ID_NONE) {
        videoW_ = vstream_->codecpar->width > 0 ? vstream_->codecpar->width : 0;
        videoH_ = vstream_->codecpar->height > 0 ? vstream_->codecpar->height : 0;
        videoCodec_ = codecName(vstream_->codecpar);
        videoCandidate = true;
      } else {
        vstream_ = nullptr;
        videoIndex_ = -1;
      }
    }
    // ---- audio: always FFmpeg software decode -> swresample -> OHAudio (with EQ) ----
    if (audioIndex_ >= 0 && audioIndex_ < (int)fmt_->nb_streams) {
      if (!openAudioStream(audioIndex_)) { audioIndex_ = -1; }
    }
    // ---- subtitles: preselect the default-flagged subtitle stream (if any) ----
    subIndex_ = -1;
    for (unsigned si = 0; si < fmt_->nb_streams; si++) {
      AVStream* sst = fmt_->streams[si];
      if (sst != nullptr && sst->codecpar != nullptr && sst->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE &&
          (sst->disposition & AV_DISPOSITION_DEFAULT) != 0) {
        subIndex_ = (int)si;
        break;
      }
    }
    if (subIndex_ >= 0) {
      if (!openSubtitleStream(subIndex_)) { subIndex_ = -1; }
    }
    pkt_ = av_packet_alloc();
    vframe_ = av_frame_alloc();
    aframe_ = av_frame_alloc();
    if (pkt_ == nullptr || vframe_ == nullptr || aframe_ == nullptr) {
      fail(5400101, "FFmpeg 分配解码缓冲失败");
      return false;
    }
    // ---- video: NVDEC (CUDA GPU) -> system AVCodec hardware -> FFmpeg software ----
    if (videoCandidate) {
      bool hwOk = false;
      if (!audioOnly_ && !disableHw_) {
        if (tryInitNvdec()) {
          hwOk = true; // nvActive_ drives the decoder info + CUDA->system frame transfer
        } else {
          const std::string nvReason = nvFallback_;
          hwOk = tryInitHwVideo();
          if (!hwOk && !nvReason.empty()) {
            hwFallback_ = "NVDEC：" + nvReason + "；AVCodec：" + hwFallback_;
          }
        }
      } else {
        hwFallback_ = audioOnly_ ? "仅音频模式" : "按解码器设置跳过硬解";
      }
      if (hwOk) {
        hasVideo_ = true;
      } else {
        hasVideo_ = openSoftVideoDecoder(vcodec);
      }
    }
    if (!hasVideo_ && !hasAudio_) {
      fail(5400106, "未找到可解码的音视频流（封装或编码不在内置 FFmpeg 支持列表内）");
      return false;
    }
    // duration
    int64_t durMs = 0;
    if (fmt_->duration != AV_NOPTS_VALUE && fmt_->duration > 0) { durMs = fmt_->duration / 1000; }
    if (durMs <= 0) {
      for (unsigned i = 0; i < fmt_->nb_streams; i++) {
        AVStream* st = fmt_->streams[i];
        if (st->duration != AV_NOPTS_VALUE && st->duration > 0) {
          int64_t ms = av_rescale_q(st->duration, st->time_base, AVRational{ 1, 1000 });
          if (ms > durMs) { durMs = ms; }
        }
      }
    }
    if (durMs < 0) { durMs = 0; }
    {
      std::lock_guard<std::mutex> lk(m_);
      durationMs_ = (double)durMs;
    }
    buildTracksSnapshot();
    publishDecoderInfo();
    return true;
  }

  // NVDEC (NVIDIA CUDA) hardware video decode through FFmpeg hwaccel. Tried first so that a
  // machine with an NVIDIA GPU + driver decodes on the GPU instead of software / system codec.
  // CUDA frames (AV_PIX_FMT_CUDA) are copied back to system memory in enqueueVideoFrame().
  bool tryInitNvdec() {
    nvFallback_.clear();
    if (vstream_ == nullptr || vstream_->codecpar == nullptr) { nvFallback_ = "无视频流"; return false; }
    const AVCodecID cid = vstream_->codecpar->codec_id;
    const AVCodec* dec = avcodec_find_decoder(cid);
    if (dec == nullptr) { nvFallback_ = "FFmpeg 无该编码解码器"; return false; }
    bool supportsCuda = false;
    for (int i = 0;; i++) {
      const AVCodecHWConfig* cfg = avcodec_get_hw_config(dec, i);
      if (cfg == nullptr) { break; }
      if ((cfg->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX) != 0 &&
          cfg->device_type == AV_HWDEVICE_TYPE_CUDA) {
        supportsCuda = true;
        break;
      }
    }
    if (!supportsCuda) {
      nvFallback_ = "编码 " + videoCodec_ + " 无 NVDEC 支持";
      KD_LOGI("nvdec skipped: %s", nvFallback_.c_str());
      return false;
    }
    AVBufferRef* dev = nullptr;
    int dr = av_hwdevice_ctx_create(&dev, AV_HWDEVICE_TYPE_CUDA, nullptr, nullptr, 0);
    if (dr < 0 || dev == nullptr) {
      char eb[96] = { 0 };
      av_strerror(dr, eb, sizeof(eb));
      nvFallback_ = "NVDEC 不可用（" + std::string(eb[0] != '\0' ? eb : "无法创建 CUDA 设备") + "）";
      KD_LOGW("nvdec unavailable: %s", nvFallback_.c_str());
      return false;
    }
    AVCodecContext* c = avcodec_alloc_context3(dec);
    if (c == nullptr) {
      av_buffer_unref(&dev);
      nvFallback_ = "NVDEC 解码上下文分配失败";
      return false;
    }
    avcodec_parameters_to_context(c, vstream_->codecpar);
    c->pkt_timebase = vstream_->time_base;
    c->thread_count = 1; // NVIDIA hardware decode sessions are not frame-threaded
    c->hw_device_ctx = av_buffer_ref(dev);
    int orr = avcodec_open2(c, dec, nullptr);
    if (orr < 0 || c->hw_device_ctx == nullptr) {
      char eb[96] = { 0 };
      av_strerror(orr, eb, sizeof(eb));
      nvFallback_ = "NVDEC 解码器打开失败（" + std::string(eb[0] != '\0' ? eb : "open failed") + "）";
      KD_LOGW("nvdec open failed: %s", nvFallback_.c_str());
      avcodec_free_context(&c);
      av_buffer_unref(&dev);
      return false;
    }
    vctx_ = c;
    nvHwDev_ = dev; // vctx_->hw_device_ctx keeps its own reference
    nvActive_ = true;
    nvTransferFails_ = 0;
    if (nvSwFrame_ == nullptr) { nvSwFrame_ = av_frame_alloc(); }
    if (videoW_ <= 0) { videoW_ = vctx_->width; }
    if (videoH_ <= 0) { videoH_ = vctx_->height; }
    const char* dn = dec->name != nullptr ? dec->name : "?";
    nvName_ = std::string(dn) + " + NVDEC/CUDA";
    KD_LOGI("video decoder: %s %dx%d (NVDEC/CUDA hardware, hwaccel %s_nvdec)",
      videoCodec_.c_str(), videoW_, videoH_, dn);
    return true;
  }

  // FFmpeg software video decoder (fallback when no system hardware decoder is available,
  // or when the hardware decoder fails at any point).
  // AV1 software decoding always goes through dav1d (libdav1d) when it is compiled in: it is
  // much faster than FFmpeg's reference AV1 decoder and is what desktop / mobile players ship.
  const AVCodec* findSoftDecoderFor(AVCodecID id) {
    if (id == AV_CODEC_ID_AV1) {
      const AVCodec* d = avcodec_find_decoder_by_name("libdav1d");
      if (d != nullptr) { return d; }
    }
    return avcodec_find_decoder(id);
  }

  bool openSoftVideoDecoder(const AVCodec* hint) {
    if (vctx_ != nullptr) { return true; }
    if (vstream_ == nullptr || vstream_->codecpar == nullptr) { return false; }
    const AVCodec* vcodec = findSoftDecoderFor(vstream_->codecpar->codec_id);
    if (vcodec == nullptr) { vcodec = hint; }
    if (vcodec == nullptr) {
      KD_LOGW("no ffmpeg software decoder for %s", videoCodec_.c_str());
      return false;
    }
    vctx_ = avcodec_alloc_context3(vcodec);
    if (vctx_ == nullptr) { return false; }
    avcodec_parameters_to_context(vctx_, vstream_->codecpar);
    vctx_->pkt_timebase = vstream_->time_base;
    vctx_->thread_count = 0; // auto: frame + slice threading
    if (avcodec_open2(vctx_, vcodec, nullptr) != 0) {
      KD_LOGW("video decoder open failed for %s", vcodec->name);
      avcodec_free_context(&vctx_);
      return false;
    }
    softDecName_ = vcodec->name != nullptr ? std::string(vcodec->name) : std::string("");
    if (videoW_ <= 0) { videoW_ = vctx_->width; }
    if (videoH_ <= 0) { videoH_ = vctx_->height; }
    KD_LOGI("video decoder: %s %dx%d threads=%d (software %s)",
      videoCodec_.c_str(), videoW_, videoH_, vctx_->thread_count, softDecName_.c_str());
    return true;
  }

  static bool bufferHasStartCode(const uint8_t* p, int n) {
    if (p == nullptr || n < 3) { return false; }
    for (int i = 0; i + 2 < n; i++) {
      if (p[i] == 0 && p[i + 1] == 0) {
        if (p[i + 2] == 1) { return true; }
        if (i + 3 < n && p[i + 2] == 0 && p[i + 3] == 1) { return true; }
      }
    }
    return false;
  }

  // H.264 / HEVC packets in MP4 / MKV are length-prefixed (AVCC/HVCC); OH_VideoDecoder expects
  // Annex-B. When extradata is already Annex-B (MPEG-TS, FLV...) or missing, pass through.
  bool setupAnnexBBsf(const char* bsfName) {
    if (bsfName == nullptr || vstream_ == nullptr || vstream_->codecpar == nullptr) { return true; }
    const AVCodecParameters* par = vstream_->codecpar;
    if (par->extradata == nullptr || par->extradata_size <= 0) { return true; }
    if (bufferHasStartCode(par->extradata, par->extradata_size)) { return true; }
    const AVBitStreamFilter* f = av_bsf_get_by_name(bsfName);
    if (f == nullptr) {
      KD_LOGW("bitstream filter not found: %s", bsfName);
      return false;
    }
    if (av_bsf_alloc(f, &bsf_) < 0) { return false; }
    if (avcodec_parameters_copy(bsf_->par_in, par) < 0) {
      av_bsf_free(&bsf_);
      return false;
    }
    bsf_->time_base_in = vstream_->time_base;
    if (av_bsf_init(bsf_) < 0) {
      av_bsf_free(&bsf_);
      return false;
    }
    KD_LOGI("annexb bitstream filter enabled: %s", bsfName);
    return true;
  }

  // Rebuilds the human readable decoder description shown in the debug panel.
  bool openAudioStream(int idx) {
    if (actx_ != nullptr) { avcodec_free_context(&actx_); }
    if (swr_ != nullptr) { swr_free(&swr_); }
    audioIndex_ = -1;
    astream_ = nullptr;
    hasAudio_ = false;
    audioCodec_.clear();
    audioSampleRate_ = 0;
    audioChannels_ = 0;
    if (fmt_ == nullptr || idx < 0 || idx >= (int)fmt_->nb_streams) { return false; }
    AVStream* st = fmt_->streams[idx];
    if (st == nullptr || st->codecpar == nullptr || st->codecpar->codec_type != AVMEDIA_TYPE_AUDIO) { return false; }
    const AVCodec* acodec = avcodec_find_decoder(st->codecpar->codec_id);
    if (acodec == nullptr) { acodec = findSoftDecoderFor(st->codecpar->codec_id); }
    if (acodec == nullptr) { return false; }
    AVCodecContext* ctx = avcodec_alloc_context3(acodec);
    if (ctx == nullptr) { return false; }
    avcodec_parameters_to_context(ctx, st->codecpar);
    ctx->pkt_timebase = st->time_base;
    ctx->request_sample_fmt = AV_SAMPLE_FMT_S16;
    if (avcodec_open2(ctx, acodec, nullptr) != 0) {
      KD_LOGW("audio decoder open failed for %s", acodec->name != nullptr ? acodec->name : "?");
      avcodec_free_context(&ctx);
      return false;
    }
    actx_ = ctx;
    astream_ = st;
    audioIndex_ = idx;
    audioCodec_ = codecName(st->codecpar);
    audioSampleRate_ = st->codecpar->sample_rate;
    audioChannels_ = st->codecpar->ch_layout.nb_channels;
    hasAudio_ = true;
    KD_LOGI("audio decoder: %s %dHz ch=%d fmt=%d (stream %d)",
      audioCodec_.c_str(), audioSampleRate_, audioChannels_, (int)actx_->sample_fmt, idx);
    if (!setupSwr()) {
      KD_LOGW("swr setup failed; audio disabled");
      avcodec_free_context(&actx_);
      actx_ = nullptr;
      audioIndex_ = -1;
      hasAudio_ = false;
      return false;
    }
    return true;
  }

  static bool isRawTextSubtitle(AVCodecID id) {
    if (id == AV_CODEC_ID_SUBRIP) { return true; }
    if (id == AV_CODEC_ID_ASS) { return true; }
    if (id == AV_CODEC_ID_SSA) { return true; }
    if (id == AV_CODEC_ID_MOV_TEXT) { return true; }
    if (id == AV_CODEC_ID_WEBVTT) { return true; }
    if (id == AV_CODEC_ID_TEXT) { return true; }
    if (id == AV_CODEC_ID_SUBVIEWER) { return true; }
    if (id == AV_CODEC_ID_SUBVIEWER1) { return true; }
    if (id == AV_CODEC_ID_MICRODVD) { return true; }
    if (id == AV_CODEC_ID_SAMI) { return true; }
    if (id == AV_CODEC_ID_TTML) { return true; }
    return false;
  }

  bool openSubtitleStream(int idx) {
    if (subCtx_ != nullptr) { avcodec_free_context(&subCtx_); }
    subIndex_ = -1;
    subRaw_ = false;
    if (idx < 0) { return false; }
    if (fmt_ == nullptr || idx >= (int)fmt_->nb_streams) { return false; }
    AVStream* st = fmt_->streams[idx];
    if (st == nullptr || st->codecpar == nullptr || st->codecpar->codec_type != AVMEDIA_TYPE_SUBTITLE) { return false; }
    const AVCodec* dec = avcodec_find_decoder(st->codecpar->codec_id);
    if (dec == nullptr) {
      // The bundled libavcodec is trimmed and ships no subtitle decoders; text based subtitles
      // (subrip/ass/mov_text/webvtt/...) are parsed by the built-in extractor below.
      if (isRawTextSubtitle(st->codecpar->codec_id)) {
        subIndex_ = idx;
        subRaw_ = true;
        KD_LOGI("builtin subtitle parser: %s (stream %d)", avcodec_get_name(st->codecpar->codec_id), idx);
        return true;
      }
      KD_LOGW("unsupported subtitle stream %d (codec %s)", idx, avcodec_get_name(st->codecpar->codec_id));
      return false;
    }
    AVCodecContext* ctx = avcodec_alloc_context3(dec);
    if (ctx == nullptr) { return false; }
    avcodec_parameters_to_context(ctx, st->codecpar);
    ctx->pkt_timebase = st->time_base;
    if (avcodec_open2(ctx, dec, nullptr) != 0) {
      avcodec_free_context(&ctx);
      return false;
    }
    subCtx_ = ctx;
    subIndex_ = idx;
    KD_LOGI("subtitle decoder: %s (stream %d)", dec->name != nullptr ? dec->name : "?", idx);
    return true;
  }

  static std::string metaOf(AVStream* st, const char* key) {
    if (st == nullptr) { return std::string(); }
    const AVDictionaryEntry* e = av_dict_get(st->metadata, key, nullptr, 0);
    return (e != nullptr && e->value != nullptr) ? std::string(e->value) : std::string();
  }

  static std::string cleanField(std::string v) {
    for (size_t i = 0; i < v.size(); i++) {
      const unsigned char c = (unsigned char)v[i];
      if (c == '\t' || c == '\n' || c == '\r') { v[i] = ' '; }
    }
    return v;
  }

  // Snapshot of all audio / video / subtitle streams for the track selection panel.
  void buildTracksSnapshot() {
    if (fmt_ == nullptr) { return; }
    std::string out;
    for (unsigned i = 0; i < fmt_->nb_streams; i++) {
      AVStream* st = fmt_->streams[i];
      if (st == nullptr || st->codecpar == nullptr) { continue; }
      int type = -1;
      if (st->codecpar->codec_type == AVMEDIA_TYPE_AUDIO) { type = 0; }
      else if (st->codecpar->codec_type == AVMEDIA_TYPE_VIDEO) { type = 1; }
      else if (st->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE) { type = 2; }
      else { continue; }
      const char* cn = avcodec_get_name(st->codecpar->codec_id);
      const std::string codec = cleanField(cn != nullptr ? std::string(cn) : std::string(""));
      const std::string lang = cleanField(metaOf(st, "language"));
      const std::string title = cleanField(metaOf(st, "title"));
      int ch = 0;
      if (type == 0 && st->codecpar->ch_layout.nb_channels > 0) { ch = st->codecpar->ch_layout.nb_channels; }
      int sel = 0;
      if (type == 1) { sel = ((int)i == videoIndex_) ? 1 : 0; }
      else if (type == 0) { sel = ((int)i == audioIndex_) ? 1 : 0; }
      else { sel = ((int)i == subIndex_) ? 1 : 0; }
      out += std::to_string(type) + "\t" + std::to_string(i) + "\t" + codec + "\t" + lang + "\t" +
        title + "\t" + std::to_string(ch) + "\t" + std::to_string(sel) + "\n";
    }
    std::lock_guard<std::mutex> lk(m_);
    tracksText_ = out;
  }

  static double parseAssTime(const std::string& t) {
    int h = 0, m = 0;
    double s = 0;
    if (sscanf(t.c_str(), "%d:%d:%lf", &h, &m, &s) >= 2) {
      return ((double)(h * 60 + m) * 60.0 + s) * 1000.0;
    }
    return -1;
  }

  static std::string cleanSubtitleText(const std::string& raw) {
    std::string out;
    bool inTag = false;
    for (size_t i = 0; i < raw.size(); i++) {
      const char c = raw[i];
      if (c == '{') { inTag = true; continue; }
      if (c == '}') { inTag = false; continue; }
      if (inTag) { continue; }
      if (c == '\\' && i + 1 < raw.size()) {
        const char n = raw[i + 1];
        if (n == 'N' || n == 'n') { out += '\n'; i++; continue; }
        if (n == 'h') { out += ' '; i++; continue; }
      }
      out += c;
    }
    // trim whitespace
    size_t a = 0;
    while (a < out.size() && (out[a] == ' ' || out[a] == '\n' || out[a] == '\r' || out[a] == '\t')) { a++; }
    size_t b = out.size();
    while (b > a && (out[b - 1] == ' ' || out[b - 1] == '\n' || out[b - 1] == '\r' || out[b - 1] == '\t')) { b--; }
    return out.substr(a, b - a);
  }

  // caller must hold m_
  void updateSubtitleLocked() {
    std::string cur;
    if ((state_ == ST_PLAYING || state_ == ST_PAUSED) && subIndex_ >= 0) {
      const double pos = currentPositionLocked();
      for (size_t i = 0; i < subCues_.size(); i++) {
        if (pos >= subCues_[i].startMs - 60.0 && pos <= subCues_[i].endMs + 60.0) { cur = subCues_[i].text; }
      }
      while (!subCues_.empty() && subCues_.front().endMs < pos - 4000.0) {
        subCues_.erase(subCues_.begin());
      }
    }
    if (cur != subtitleText_) { subtitleText_ = cur; }
  }

  void pushSubtitleCue(double startMs, double endMs, const std::string& text) {
    if (text.empty() || endMs <= startMs) { return; }
    std::lock_guard<std::mutex> lk(m_);
    SubtitleCue cue;
    cue.startMs = startMs;
    cue.endMs = endMs;
    cue.text = text;
    subCues_.push_back(cue);
    if (subCues_.size() > 64) {
      subCues_.erase(subCues_.begin(), subCues_.begin() + (subCues_.size() - 64));
    }
    updateSubtitleLocked();
  }

  static std::string trimCopy(const std::string& v) {
    size_t a = 0;
    while (a < v.size() && (v[a] == ' ' || v[a] == '\t' || v[a] == '\r' || v[a] == '\n')) { a++; }
    size_t b = v.size();
    while (b > a && (v[b - 1] == ' ' || v[b - 1] == '\t' || v[b - 1] == '\r' || v[b - 1] == '\n')) { b--; }
    return v.substr(a, b - a);
  }

  // Parses "HH:MM:SS.mmm", "H:MM:SS,mmm" or "MM:SS.mmm" into milliseconds (-1 on failure).
  static double parseStampMs(const std::string& raw) {
    std::string t = trimCopy(raw);
    if (t.empty()) { return -1; }
    for (size_t k = 0; k < t.size(); k++) { if (t[k] == ',') { t[k] = '.'; } }
    int parts[4] = {0, 0, 0, 0};
    double secs = 0;
    int n = 0;
    size_t p = 0;
    bool ok = true;
    while (p <= t.size()) {
      size_t c = t.find(':', p);
      std::string seg = (c == std::string::npos) ? t.substr(p) : t.substr(p, c - p);
      if (n < 3) {
        if (seg.empty()) { ok = false; break; }
        parts[n] = atoi(seg.c_str());
      } else if (n == 3) {
        secs = atof(seg.c_str());
      } else { ok = false; break; }
      n++;
      if (c == std::string::npos) { break; }
      p = c + 1;
    }
    if (!ok) { return -1; }
    if (n == 3) { return ((double)(parts[0] * 3600 + parts[1] * 60 + parts[2]) + secs) * 1000.0; }
    if (n == 2) { return ((double)(parts[0] * 60 + parts[1]) + secs) * 1000.0; }
    return -1;
  }

  double subPacketPtsMs(AVPacket* pkt) {
    if (pkt == nullptr || pkt->pts == AV_NOPTS_VALUE) { return -1; }
    AVRational tb = {1, 1000};
    if (fmt_ != nullptr && subIndex_ >= 0 && subIndex_ < (int)fmt_->nb_streams &&
        fmt_->streams[subIndex_] != nullptr) {
      tb = fmt_->streams[subIndex_]->time_base;
    }
    if (tb.den <= 0) { return -1; }
    return (double)pkt->pts * (double)tb.num * 1000.0 / (double)tb.den;
  }

  double subPacketDurMs(AVPacket* pkt, double fallback) {
    if (pkt == nullptr || pkt->duration <= 0) { return fallback; }
    AVRational tb = {1, 1000};
    if (fmt_ != nullptr && subIndex_ >= 0 && subIndex_ < (int)fmt_->nb_streams &&
        fmt_->streams[subIndex_] != nullptr) {
      tb = fmt_->streams[subIndex_]->time_base;
    }
    if (tb.den <= 0) { return fallback; }
    const double d = (double)pkt->duration * (double)tb.num * 1000.0 / (double)tb.den;
    if (d <= 0 || d > 20000.0) { return fallback; }
    return d;
  }

  // Splits text blocks containing "start --> end" lines (SRT / webvtt) and pushes cues.
  void parseTimedBlocks(const std::string& body, double fallbackPtsMs, double fallbackDurMs,
                        bool parseTimes) {
    std::vector<std::string> lines;
    size_t start = 0;
    while (start <= body.size()) {
      size_t nl = body.find('\n', start);
      std::string ln = (nl == std::string::npos) ? body.substr(start) : body.substr(start, nl - start);
      if (!ln.empty() && ln[ln.size() - 1] == '\r') { ln.erase(ln.size() - 1); }
      lines.push_back(ln);
      if (nl == std::string::npos) { break; }
      start = nl + 1;
    }
    double curStart = -1;
    double curEnd = -1;
    std::string curText;
    bool active = false;
    for (size_t i = 0; i < lines.size(); i++) {
      const std::string ln = trimCopy(lines[i]);
      const size_t arrow = ln.find("-->");
      if (arrow != std::string::npos) {
        if (active) {
          const double s0 = curStart >= 0 ? curStart : fallbackPtsMs;
          const double e0 = (curEnd > s0) ? curEnd : s0 + fallbackDurMs;
          pushSubtitleCue(s0, e0, cleanSubtitleText(curText));
          curText.clear();
        }
        active = true;
        curStart = -1;
        curEnd = -1;
        if (parseTimes) {
          std::string left = trimCopy(ln.substr(0, arrow));
          std::string right = trimCopy(ln.substr(arrow + 3));
          const size_t sp = left.find(' ');
          if (sp != std::string::npos) { left = left.substr(0, sp); }
          const size_t sp2 = right.find(' ');
          if (sp2 != std::string::npos) { right = right.substr(0, sp2); }
          curStart = parseStampMs(left);
          curEnd = parseStampMs(right);
        }
        if (curStart < 0 && fallbackPtsMs >= 0) { curStart = fallbackPtsMs; }
        if (curEnd <= 0 || curEnd <= curStart) { curEnd = curStart + fallbackDurMs; }
        continue;
      }
      if (!active) { continue; }
      if (ln.empty()) {
        active = false;
        const double s0 = curStart >= 0 ? curStart : fallbackPtsMs;
        const double e0 = (curEnd > s0) ? curEnd : s0 + fallbackDurMs;
        pushSubtitleCue(s0, e0, cleanSubtitleText(curText));
        curText.clear();
        continue;
      }
      if (ln == "WEBVTT" || ln.rfind("NOTE", 0) == 0 || ln.rfind("STYLE", 0) == 0 ||
          ln.rfind("REGION", 0) == 0) { continue; }
      if (!curText.empty()) { curText += "\n"; }
      curText += ln;
    }
    if (active) {
      const double s0 = curStart >= 0 ? curStart : fallbackPtsMs;
      const double e0 = (curEnd > s0) ? curEnd : s0 + fallbackDurMs;
      pushSubtitleCue(s0, e0, cleanSubtitleText(curText));
    }
  }

  void decodeRawSubtitlePacket(AVPacket* pkt) {
    if (pkt == nullptr || pkt->data == nullptr || pkt->size <= 0) { return; }
    if (subIndex_ < 0 || fmt_ == nullptr || subIndex_ >= (int)fmt_->nb_streams) { return; }
    AVStream* st = fmt_->streams[subIndex_];
    if (st == nullptr || st->codecpar == nullptr) { return; }
    const std::string body((const char*)pkt->data, (size_t)pkt->size);
    const double ptsMs = subPacketPtsMs(pkt);
    const AVCodecID cid = st->codecpar->codec_id;
    if (cid == AV_CODEC_ID_ASS || cid == AV_CODEC_ID_SSA) {
      std::string line = trimCopy(body);
      if (line.rfind("Dialogue:", 0) == 0) { line = trimCopy(line.substr(9)); }
      else if (line.rfind("Comment:", 0) == 0) { return; }
      std::vector<std::string> parts;
      size_t p0 = 0;
      bool ok = true;
      for (int k = 0; k < 9; k++) {
        const size_t c = line.find(',', p0);
        if (c == std::string::npos) { ok = false; break; }
        parts.push_back(line.substr(p0, c - p0));
        p0 = c + 1;
      }
      double cs = -1;
      double ce = -1;
      std::string text = body;
      if (ok && parts.size() == 9) {
        const double a = parseAssTime(trimCopy(parts[1]));
        const double b = parseAssTime(trimCopy(parts[2]));
        if (a >= 0 && b >= 0) { cs = a; ce = b; }
        text = line.substr(p0);
      }
      const std::string cleaned = cleanSubtitleText(text);
      if (cleaned.empty()) { return; }
      double s0 = cs >= 0 ? cs : ptsMs;
      if (s0 < 0) { s0 = 0; }
      double e0 = (ce > s0) ? ce : s0 + 3000.0;
      pushSubtitleCue(s0, e0, cleaned);
      return;
    }
    if (cid == AV_CODEC_ID_MOV_TEXT) {
      std::string text;
      size_t p = 0;
      const size_t n = body.size();
      while (p + 2 <= n) {
        const unsigned len = ((unsigned char)body[p] << 8) | (unsigned char)body[p + 1];
        p += 2;
        if (len == 0) { continue; }
        if (p + len > n) { break; }
        if (!text.empty()) { text += "\n"; }
        text.append(body, p, len);
        p += len;
      }
      const std::string cleaned = cleanSubtitleText(text);
      if (cleaned.empty()) { return; }
      double s0 = ptsMs >= 0 ? ptsMs : 0.0;
      const double dur = subPacketDurMs(pkt, 3000.0);
      pushSubtitleCue(s0, s0 + dur, cleaned);
      return;
    }
    if (cid == AV_CODEC_ID_SUBRIP || cid == AV_CODEC_ID_WEBVTT || cid == AV_CODEC_ID_TTML) {
      const double dur = subPacketDurMs(pkt, 4000.0);
      const bool hasArrow = body.find("-->") != std::string::npos;
      if (hasArrow) {
        parseTimedBlocks(body, ptsMs, dur, true);
        return;
      }
      // Plain payload without inline timings: rely on packet timestamps / duration.
      const std::string cleaned = cleanSubtitleText(body);
      if (cleaned.empty()) { return; }
      double s0 = ptsMs >= 0 ? ptsMs : 0.0;
      pushSubtitleCue(s0, s0 + dur, cleaned);
      return;
    }
    // Generic text subtitles (TEXT / SUBVIEWER / MICRODVD / SAMI)
    {
      const double dur = subPacketDurMs(pkt, 3000.0);
      if (cid == AV_CODEC_ID_MICRODVD) {
        // "{start}{end}text" in ms is rare here; fall back to packet timing.
      }
      const std::string cleaned = cleanSubtitleText(body);
      if (cleaned.empty()) { return; }
      double s0 = ptsMs >= 0 ? ptsMs : 0.0;
      pushSubtitleCue(s0, s0 + dur, cleaned);
    }
  }

  void decodeSubtitlePacket(AVPacket* pkt) {
    if (pkt == nullptr) { return; }
    if (subCtx_ == nullptr) {
      if (subRaw_) { decodeRawSubtitlePacket(pkt); }
      return;
    }
    AVSubtitle sub;
    memset(&sub, 0, sizeof(sub));
    int got = 0;
    int r = avcodec_decode_subtitle2(subCtx_, &sub, &got, pkt);
    if (r < 0 || got == 0) {
      if (got != 0) { avsubtitle_free(&sub); }
      return;
    }
    double startMs = -1;
    double endMs = -1;
    std::string text;
    for (unsigned i = 0; i < sub.num_rects; i++) {
      AVSubtitleRect* rect = sub.rects[i];
      if (rect == nullptr) { continue; }
      std::string t;
      double cs = -1;
      double ce = -1;
      if (rect->type == SUBTITLE_ASS && rect->ass != nullptr) {
        const std::string orig = rect->ass;
        t = orig;
        std::vector<std::string> parts;
        size_t start = 0;
        bool ok = true;
        for (int k = 0; k < 9; k++) {
          const size_t pos = t.find(',', start);
          if (pos == std::string::npos) { ok = false; break; }
          parts.push_back(t.substr(start, pos - start));
          start = pos + 1;
        }
        if (ok && parts.size() == 9) {
          const double ts = parseAssTime(parts[1]);
          const double te = parseAssTime(parts[2]);
          if (ts >= 0 && te >= 0) { cs = ts; ce = te; }
          t = t.substr(start);
        } else {
          size_t s2 = 0;
          for (int k = 0; k < 8; k++) {
            const size_t pos = t.find(',', s2);
            if (pos == std::string::npos) { break; }
            s2 = pos + 1;
          }
          t = s2 > 0 ? t.substr(s2) : orig;
        }
      } else if (rect->type == SUBTITLE_TEXT && rect->text != nullptr) {
        t = rect->text;
      } else if (rect->ass != nullptr) {
        t = rect->ass;
      } else if (rect->text != nullptr) {
        t = rect->text;
      }
      const std::string cleaned = cleanSubtitleText(t);
      if (!cleaned.empty()) {
        if (!text.empty()) { text += "\n"; }
        text += cleaned;
      }
      if (cs >= 0 && (startMs < 0 || cs < startMs)) { startMs = cs; }
      if (ce >= 0 && ce > endMs) { endMs = ce; }
    }
    if (startMs < 0) {
      startMs = sub.pts > 0 ? (double)sub.pts * 1000.0 / (double)AV_TIME_BASE : 0.0;
    }
    if (endMs <= startMs) {
      endMs = startMs + (sub.end_display_time > 0 ? (double)sub.end_display_time : 3000.0);
    }
    avsubtitle_free(&sub);
    pushSubtitleCue(startMs, endMs, text);
  }

  void publishDecoderInfo() {
    std::lock_guard<std::mutex> lk(m_);
    recomputeDecoderInfoLocked();
  }

  void recomputeDecoderInfoLocked() {
    if (nvActive_ && !nvName_.empty()) {
      decInfo_ = "NVDEC 硬解 " + videoCodec_ + " · " + nvName_;
    } else if (hwActive_ && !hwName_.empty()) {
      decInfo_ = "AVCodec 硬解 " + (hwLabel_.empty() ? videoCodec_ : hwLabel_) + " · " + hwName_;
    } else if (!hasVideo_ && hasAudio_) {
      decInfo_ = "FFmpeg 音频解码";
    } else if (hasVideo_) {
      decInfo_ = "FFmpeg 软解 " + videoCodec_;
      if (!softDecName_.empty() && softDecName_ != videoCodec_) {
        decInfo_ += "（" + softDecName_ + "）";
      }
      if (!hwFallback_.empty()) {
        const std::string r = utf8TruncateBytes(hwFallback_, 120);
        decInfo_ += "（硬解未生效：" + r + "）";
      }
    } else {
      decInfo_ = "";
    }
  }

  void applyHwScalingMode(const std::string& mode) {
    if (hwWin_ == nullptr) { return; }
    OHScalingModeV2 sm = scalingModeForAspect(mode);
    int32_t rc = OH_NativeWindow_NativeWindowSetScalingModeV2(hwWin_, sm);
    if (rc != 0) {
      KD_LOGW("hw scaling mode %s -> %d failed ret=%d", mode.c_str(), (int)sm, rc);
    } else {
      KD_LOGI("hw scaling mode %s -> %d", mode.c_str(), (int)sm);
    }
    appliedAspect_ = mode;
  }

  // ---------------- asynchronous AVCodec callbacks (surface mode)
  static void onHwCodecError(OH_AVCodec* codec, int32_t errorCode, void* userData) {
    Player* p = (Player*)userData;
    if (p == nullptr || p->hwDec_ != codec) { return; }
    KD_LOGW("async hw decoder error %d", errorCode);
    p->hwRequestFallback("硬解异步回调错误（" + std::to_string(errorCode) + "）");
  }

  static void onHwStreamChanged(OH_AVCodec* codec, OH_AVFormat* format, void* userData) {
    Player* p = (Player*)userData;
    if (p == nullptr || p->hwDec_ != codec || format == nullptr) { return; }
    int32_t ow = 0;
    int32_t oh = 0;
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_WIDTH, &ow);
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_HEIGHT, &oh);
    KD_LOGI("async hw decoder stream changed: %dx%d", ow, oh);
  }

  static void onHwNeedInputBuffer(OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void* userData) {
    (void)buffer;
    Player* p = (Player*)userData;
    if (p == nullptr || p->hwDec_ != codec) { return; }
    std::lock_guard<std::mutex> lk(p->hwCbM_);
    if (p->hwAsyncInputs_.size() < 16) { p->hwAsyncInputs_.push_back(index); }
  }

  static void onHwNewOutputBuffer(OH_AVCodec* codec, uint32_t index, OH_AVBuffer* buffer, void* userData) {
    Player* p = (Player*)userData;
    if (p == nullptr || p->hwDec_ != codec) { return; }
    OH_AVCodecBufferAttr attr;
    memset(&attr, 0, sizeof(attr));
    if (buffer == nullptr || OH_AVBuffer_GetBufferAttr(buffer, &attr) != AV_ERR_OK) {
      attr.pts = -1;
      attr.flags = 0;
    }
    if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
      OH_VideoDecoder_FreeOutputBuffer(codec, index);
      p->hwEosDrained_ = true;
      KD_LOGI("async hw decoder EOS reached");
      return;
    }
    std::lock_guard<std::mutex> lk(p->hwCbM_);
    if (p->hwAsyncOutputs_.size() >= 12) {
      HwOutBuf old = p->hwAsyncOutputs_.front();
      p->hwAsyncOutputs_.pop_front();
      OH_VideoDecoder_FreeOutputBuffer(codec, old.index);
    }
    HwOutBuf o;
    o.index = index;
    o.ptsUs = attr.pts;
    o.flags = (uint32_t)attr.flags;
    p->hwAsyncOutputs_.push_back(o);
  }

  void clearHwAsyncQueues() {
    std::lock_guard<std::mutex> lk(hwCbM_);
    hwAsyncInputs_.clear();
    hwAsyncOutputs_.clear();
  }

  // 0 = got index, 1 = no buffer ready, 2 = fatal error
  int acquireHwInput(uint32_t& idx) {
    if (hwAsync_) {
      std::lock_guard<std::mutex> lk(hwCbM_);
      if (hwAsyncInputs_.empty()) { return 1; }
      idx = hwAsyncInputs_.back();
      hwAsyncInputs_.pop_back();
      return 0;
    }
    if (!hwFreeInputs_.empty()) {
      idx = hwFreeInputs_.back();
      hwFreeInputs_.pop_back();
      return 0;
    }
    OH_AVErrCode qe = OH_VideoDecoder_QueryInputBuffer(hwDec_, &idx, 0);
    if (qe == AV_ERR_OK) { return 0; }
    if (qe == AV_ERR_TRY_AGAIN_LATER) { return 1; }
    return 2;
  }

  // Initialises a system AVCodec video decoder (Surface output). Some KaihongOS x86_64 builds
  // advertise an OMX hardware codec via HARDWARE capability whose Start() later fails with
  // AV_ERR_UNKNOWN (6); therefore every available capability (HARDWARE -> system recommended ->
  // SOFTWARE) is probed in order, with codec-specific data (SPS/PPS) supplied in Configure.
  // Returns false with hwFallback_ describing the attempts; the caller then uses FFmpeg software.
  bool tryInitHwVideo() {
    hwFallback_.clear();
    if (vstream_ == nullptr || vstream_->codecpar == nullptr) {
      hwFallback_ = "无视频流";
      return false;
    }
    const HwCodecEntry* entry = findHwCodecEntry(vstream_->codecpar->codec_id);
    if (entry == nullptr) {
      hwFallback_ = "编码 " + videoCodec_ + " 无系统硬解映射";
      KD_LOGW("hw decode skipped: %s", hwFallback_.c_str());
      return false;
    }
    const int w = videoW_ > 0 ? videoW_ : vstream_->codecpar->width;
    const int h = videoH_ > 0 ? videoH_ : vstream_->codecpar->height;
    if (w <= 0 || h <= 0) {
      hwFallback_ = "视频尺寸无效";
      return false;
    }
    // The XComponent Surface must exist before the decoder can be bound to it.
    uint64_t sid = 0;
    int32_t vw = 0;
    int32_t vh = 0;
    for (int i = 0; i < 200; i++) {
      {
        std::lock_guard<std::mutex> lk(m_);
        sid = surfaceId_;
        vw = dispW_;
        vh = dispH_;
      }
      if (sid != 0) { break; }
      if (abort_) { hwFallback_ = "已取消"; return false; }
      usleep(15000);
    }
    if (sid == 0) {
      hwFallback_ = "未取得视频画面 Surface";
      KD_LOGW("hw decode unavailable: %s", hwFallback_.c_str());
      return false;
    }
    // Collect unique candidate decoder names from HARDWARE, recommended and SOFTWARE capabilities.
    struct Candidate { std::string name; std::string tag; OH_AVCapability* cap; };
    std::vector<Candidate> candidates;
    auto addCandidate = [&](OH_AVCapability* cap, const char* tag) {
      if (cap == nullptr) { return; }
      const char* n = OH_AVCapability_GetName(cap);
      if (n == nullptr || n[0] == '\0') { return; }
      std::string name(n);
      for (size_t i = 0; i < candidates.size(); i++) {
        if (candidates[i].name == name) {
          if (candidates[i].tag != "硬件") { candidates[i].tag = tag; candidates[i].cap = cap; }
          return;
        }
      }
      candidates.push_back({ name, tag, cap });
    };
    // Only real hardware decoders are probed here (HARDWARE category). The generic
    // OH.Media.Codec.Decoder.Video.* software codec is deliberately NOT used: it is slower
    // to start (and on this platform only supports async callbacks) and the bundled FFmpeg
    // software decoder is the preferred fallback, so unavailable hardware goes straight to
    // FFmpeg instead of stalling on another software AVCodec.
    OH_AVCapability* hwCap = OH_AVCodec_GetCapabilityByCategory(entry->mime, false, HARDWARE);
    if (hwCap != nullptr && OH_AVCapability_IsHardware(hwCap)) { addCandidate(hwCap, "硬件"); }
    OH_AVCapability* recCap = OH_AVCodec_GetCapability(entry->mime, false);
    if (recCap != nullptr && OH_AVCapability_IsHardware(recCap)) { addCandidate(recCap, "系统推荐"); }
    if (candidates.empty()) {
      hwFallback_ = std::string("系统未提供 ") + entry->label + " 硬件解码器";
      KD_LOGW("hw decode unavailable: %s", hwFallback_.c_str());
      return false;
    }
    if (!setupAnnexBBsf(entry->bsf)) {
      hwFallback_ = "Annex-B 码流转换初始化失败";
      return false;
    }
    double fps = 0.0;
    if (vstream_->avg_frame_rate.num > 0 && vstream_->avg_frame_rate.den > 0) {
      fps = (double)vstream_->avg_frame_rate.num / (double)vstream_->avg_frame_rate.den;
    } else if (vstream_->r_frame_rate.num > 0 && vstream_->r_frame_rate.den > 0) {
      fps = (double)vstream_->r_frame_rate.num / (double)vstream_->r_frame_rate.den;
    }
    const AVCodecParameters* par = vstream_->codecpar;
    std::string tried;
    // Pass 0: synchronous buffer mode; pass 1: asynchronous callback mode. OpenHarmony's
    // OH.Media.Codec.Decoder.Video.* software decoders reject QueryInputBuffer with
    // AV_ERR_OPERATE_NOT_PERMIT (2) because they only support callback mode.
    for (int pass = 0; pass < 2; pass++) {
      const bool asyncMode = (pass == 1);
      for (size_t ci = 0; ci < candidates.size(); ci++) {
        const Candidate& cand = candidates[ci];
        if (hwCodecKnownFailed(cand.name)) {
          if (!asyncMode) {
            tried += (tried.empty() ? "" : "；") + cand.name + " 此前启动失败，已跳过";
            KD_LOGW("hw decode candidate skipped: %s 此前启动失败", cand.name.c_str());
          }
          continue;
        }
        OH_AVCapability* cap = cand.cap;
        if (cap != nullptr && !OH_AVCapability_IsVideoSizeSupported(cap, w, h)) {
          if (!asyncMode) {
            const std::string reason = cand.name + " 不支持 " + std::to_string(w) + "×" + std::to_string(h);
            tried += (tried.empty() ? "" : "；") + reason;
            KD_LOGW("hw decode candidate skipped: %s", reason.c_str());
          }
          continue;
        }
        OH_AVCodec* dec = OH_VideoDecoder_CreateByName(cand.name.c_str());
        if (dec == nullptr) {
          if (!asyncMode) { tried += (tried.empty() ? "" : "；") + cand.name + " 创建失败"; }
          continue;
        }
        OHNativeWindow* win = nullptr;
        int32_t wret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid, &win);
        if (wret != 0 || win == nullptr) {
          OH_VideoDecoder_Destroy(dec);
          if (!asyncMode) { tried += (tried.empty() ? "" : "；") + cand.name + " 绑定画面窗口失败"; }
          continue;
        }
        bool started = false;
        bool candidateOk = false;
        std::string reason;
        auto rollback = [&]() {
          hwDec_ = nullptr;
          hwAsync_ = false;
          clearHwAsyncQueues();
          hwFreeInputs_.clear();
          if (started) { OH_VideoDecoder_Stop(dec); }
          OH_VideoDecoder_Destroy(dec);
          OH_NativeWindow_DestroyNativeWindow(win);
        };
        hwDec_ = dec; // callbacks validate against hwDec_
        hwAsync_ = asyncMode;
        clearHwAsyncQueues();
        hwFreeInputs_.clear();
        if (asyncMode) {
          OH_AVCodecCallback cb = {
            &Player::onHwCodecError, &Player::onHwStreamChanged,
            &Player::onHwNeedInputBuffer, &Player::onHwNewOutputBuffer
          };
          OH_AVErrCode cr = OH_VideoDecoder_RegisterCallback(dec, cb, this);
          if (cr != AV_ERR_OK) {
            rollback();
            reason = cand.name + " 异步回调注册失败（" + std::to_string((int)cr) + "）";
            if (pass > 0 || tried.find("异步回调") == std::string::npos) {
              tried += (tried.empty() ? "" : "；") + reason;
            }
            KD_LOGW("hw decode candidate failed: %s", reason.c_str());
            continue;
          }
        }
        OH_AVFormat* fmt = OH_AVFormat_Create();
        if (fmt == nullptr) {
          rollback();
          reason = cand.name + " 创建解码参数失败";
        } else {
          OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_WIDTH, w);
          OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_HEIGHT, h);
          OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_SURFACE_FORMAT);
          if (fps >= 1.0 && fps <= 240.0) {
            OH_AVFormat_SetDoubleValue(fmt, OH_MD_KEY_FRAME_RATE, fps);
          }
          // AVCC/HVCC codec-specific data (SPS/PPS) helps OMX/system decoders initialize at Start.
          if (par->extradata != nullptr && par->extradata_size > 0 &&
              !bufferHasStartCode(par->extradata, par->extradata_size)) {
            OH_AVFormat_SetBuffer(fmt, OH_MD_KEY_CODEC_CONFIG, par->extradata, (size_t)par->extradata_size);
          }
          OH_AVErrCode r = OH_VideoDecoder_Configure(dec, fmt);
          OH_AVFormat_Destroy(fmt);
          if (r != AV_ERR_OK) {
            rollback();
            reason = cand.name + (asyncMode ? " 异步 Configure 失败（" : " Configure 失败（") +
              std::to_string((int)r) + "）";
          } else {
            r = OH_VideoDecoder_SetSurface(dec, win);
            if (r != AV_ERR_OK) {
              rollback();
              reason = cand.name + " SetSurface 失败（" + std::to_string((int)r) + "）";
            } else {
              r = OH_VideoDecoder_Prepare(dec);
              if (r != AV_ERR_OK) {
                rollback();
                reason = cand.name + " Prepare 失败（" + std::to_string((int)r) + "）";
              } else {
                r = OH_VideoDecoder_Start(dec);
                if (r != AV_ERR_OK) {
                  hwCodecMarkFailed(cand.name);
                  rollback();
                  reason = cand.name + " Start 失败（" + std::to_string((int)r) + "）";
                } else {
                  started = true;
                  if (asyncMode) {
                    uint32_t got = 0;
                    for (int k = 0; k < 10; k++) {
                      {
                        std::lock_guard<std::mutex> lk(hwCbM_);
                        got = (uint32_t)hwAsyncInputs_.size();
                      }
                      if (got > 0) { break; }
                      usleep(20000);
                    }
                    candidateOk = true;
                    KD_LOGI("async hw decoder started: %s (input buffers=%u)", cand.name.c_str(), got);
                  } else {
                    uint32_t probeIdx = 0;
                    OH_AVErrCode q = OH_VideoDecoder_QueryInputBuffer(dec, &probeIdx, 0);
                    if (q == AV_ERR_OK) {
                      hwFreeInputs_.push_back(probeIdx);
                      candidateOk = true;
                    } else if (q != AV_ERR_TRY_AGAIN_LATER) {
                      rollback();
                      reason = cand.name + (q == AV_ERR_OPERATE_NOT_PERMIT
                        ? " 仅支持异步回调模式" : " 同步接口不可用（" + std::to_string((int)q) + "）");
                    } else {
                      candidateOk = true;
                    }
                  }
                }
              }
            }
          }
        }
        if (!candidateOk) {
          if (reason.empty()) { reason = cand.name + " 启动失败"; }
          if (!asyncMode || tried.find(cand.name + " 异步") == std::string::npos) {
            tried += (tried.empty() ? "" : "；") + reason;
          }
          KD_LOGW("hw decode candidate failed: %s", reason.c_str());
          continue;
        }
        // commit
        hwWin_ = win;
        hwSid_ = sid;
        hwDispW_ = vw;
        hwDispH_ = vh;
        hwName_ = cand.name;
        hwMime_ = entry->mime;
        hwLabel_ = entry->label;
        hwActive_ = true;
        hwNeedSoftRestart_ = false;
        hwEosQueued_ = false;
        hwEosDrained_ = false;
        hwDemuxDone_ = false;
        hwEosQueueUs_ = 0;
        hwFirstFeedUs_ = 0;
        hwStartUs_ = av_gettime_relative();
        hwFramesFed_ = 0;
        hwFramesOut_ = 0;
        hwDropUntilMs_ = 0;
        hwFramesRendered_ = 0;
        appliedAspect_.clear();
        std::string mode;
        {
          std::lock_guard<std::mutex> lk(m_);
          mode = aspectMode_;
        }
        applyHwScalingMode(mode);
        KD_LOGI("hw video decoder ready: %s %s %s %dx%d mode=%s bsf=%s",
          entry->label, cand.tag.c_str(), cand.name.c_str(), w, h, asyncMode ? "async" : "sync",
          bsf_ != nullptr ? "annexb" : (entry->bsf != nullptr ? "passthrough" : "-"));
        return true;
      }
    }
    if (bsf_ != nullptr) { av_bsf_free(&bsf_); }
    if (tried.length() > 260) { tried = tried.substr(0, 260) + "…"; }
    hwFallback_ = tried.empty() ? "系统解码器均不可用" : tried;
    KD_LOGW("hw decode unavailable: %s", hwFallback_.c_str());
    return false;
  }

  bool setupSwr() {
    AVChannelLayout outLayout;
    av_channel_layout_default(&outLayout, OUT_CH);
    int ret = swr_alloc_set_opts2(&swr_, &outLayout, AV_SAMPLE_FMT_S16, OUT_RATE,
      &actx_->ch_layout, actx_->sample_fmt, actx_->sample_rate, 0, nullptr);
    av_channel_layout_uninit(&outLayout);
    if (ret < 0 || swr_ == nullptr) { return false; }
    if (swr_init(swr_) < 0) {
      swr_free(&swr_);
      return false;
    }
    return true;
  }

  bool setupAudioOutput() {
    if (!hasAudio_) { return false; }
    OH_AudioStream_Result r = OH_AudioStreamBuilder_Create(&builder_, AUDIOSTREAM_TYPE_RENDERER);
    if (r != AUDIOSTREAM_SUCCESS || builder_ == nullptr) {
      KD_LOGW("OH_AudioStreamBuilder_Create failed %d", (int)r);
      builder_ = nullptr;
      return false;
    }
    OH_AudioStreamBuilder_SetSamplingRate(builder_, OUT_RATE);
    OH_AudioStreamBuilder_SetChannelCount(builder_, OUT_CH);
    OH_AudioStreamBuilder_SetChannelLayout(builder_, CH_LAYOUT_STEREO);
    OH_AudioStreamBuilder_SetSampleFormat(builder_, AUDIOSTREAM_SAMPLE_S16LE);
    OH_AudioStreamBuilder_SetEncodingType(builder_, AUDIOSTREAM_ENCODING_TYPE_RAW);
    OH_AudioStreamBuilder_SetLatencyMode(builder_, AUDIOSTREAM_LATENCY_MODE_NORMAL);
    OH_AudioStreamBuilder_SetRendererInfo(builder_, AUDIOSTREAM_USAGE_MUSIC);
    OH_AudioStreamBuilder_SetRendererWriteDataCallback(builder_, &Player::audioWriteCb, this);
    r = OH_AudioStreamBuilder_GenerateRenderer(builder_, &renderer_);
    if (r != AUDIOSTREAM_SUCCESS || renderer_ == nullptr) {
      KD_LOGW("GenerateRenderer failed %d", (int)r);
      renderer_ = nullptr;
      return false;
    }
    r = OH_AudioRenderer_Start(renderer_);
    if (r != AUDIOSTREAM_SUCCESS) {
      KD_LOGW("OH_AudioRenderer_Start failed %d", (int)r);
      audioRendererOk_ = false;
      return false;
    }
    audioRendererOk_ = true;
    KD_LOGI("OHAudio renderer started: %dHz stereo S16LE", OUT_RATE);
    return true;
  }

  // ---------------- decoding helpers
  double framePtsMs(AVFrame* f, AVStream* st) {
    if (f == nullptr || st == nullptr) { return -1; }
    int64_t ts = f->best_effort_timestamp;
    if (ts == AV_NOPTS_VALUE) { ts = f->pts; }
    if (ts == AV_NOPTS_VALUE) { return -1; }
    return (double)av_rescale_q(ts, st->time_base, AVRational{ 1, 1000 });
  }

  void handleAudioFrame(AVFrame* f, double dropUntilMs) {
    if (actx_ == nullptr || swr_ == nullptr) { return; }
    double ptsMs = framePtsMs(f, astream_);
    const double sr = f->sample_rate > 0 ? (double)f->sample_rate : (double)OUT_RATE;
    const double durMs = (double)f->nb_samples * 1000.0 / sr;
    if (ptsMs < 0) { ptsMs = lastAudioPtsMs_ + durMs; }
    lastAudioPtsMs_ = ptsMs;
    if (ptsMs + durMs <= dropUntilMs) { return; }
    int maxOut = swr_get_out_samples(swr_, f->nb_samples);
    if (maxOut <= 0) { maxOut = f->nb_samples * 2 + 64; }
    const size_t needSamples = (size_t)maxOut * OUT_CH;
    if (audioTmp_.size() < needSamples) { audioTmp_.resize(needSamples); }
    uint8_t* outPtr[1] = { (uint8_t*)audioTmp_.data() };
    int got = swr_convert(swr_, outPtr, maxOut, (const uint8_t**)f->extended_data, f->nb_samples);
    if (got > 0) {
      if (!audioBaseLocalSet_) {
        audioBaseLocalSet_ = true;
        std::lock_guard<std::mutex> lk(m_);
        firstAudioPtsMs_ = ptsMs;
        audioClockBaseMs_ = ptsMs;
      }
      pushSamples(audioTmp_.data(), (size_t)got * OUT_CH);
    }
  }

  void decodeAudioPacket(AVPacket* pkt, double dropUntilMs) {
    if (actx_ == nullptr) { return; }
    if (avcodec_send_packet(actx_, pkt) < 0) { return; }
    while (true) {
      int r = avcodec_receive_frame(actx_, aframe_);
      if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) { break; }
      if (r < 0) { break; }
      handleAudioFrame(aframe_, dropUntilMs);
      av_frame_unref(aframe_);
      if (abort_ || seekRequested_) { return; }
    }
  }

  void flushAudioDecoder() {
    if (actx_ == nullptr) { return; }
    avcodec_send_packet(actx_, nullptr);
    while (true) {
      int r = avcodec_receive_frame(actx_, aframe_);
      if (r < 0) { break; }
      handleAudioFrame(aframe_, 0);
      av_frame_unref(aframe_);
    }
  }

  void ensureWindow(int frameW, int frameH) {
    int wantW = 0, wantH = 0;
    uint64_t wantSid = 0;
    {
      std::lock_guard<std::mutex> lk(m_);
      wantSid = surfaceId_;
      wantW = dispW_;
      wantH = dispH_;
    }
    if (wantW <= 0 || wantH <= 0) { wantW = frameW > 0 ? frameW : 640; wantH = frameH > 0 ? frameH : 360; }
    if (wantSid == 0) {
      winNoSurfaceFrames_++;
      if (winNoSurfaceFrames_ == 180 || winNoSurfaceFrames_ == 420) {
        KD_LOGW("no video surface yet after %d decoded frames", winNoSurfaceFrames_);
      }
      if (winNoSurfaceFrames_ > 600) {
        fail(5400105, "应用内软解未取得视频画面 Surface（XComponent 未就绪）");
      }
      return;
    }
    if (win_ != nullptr && appliedSid_ == wantSid && outW_ == wantW && outH_ == wantH) { return; }
    if (win_ != nullptr) {
      OH_NativeWindow_DestroyNativeWindow(win_);
      win_ = nullptr;
    }
    releaseWinMaps();
    winLayoutKeys_.clear();
    OHNativeWindow* w = nullptr;
    int32_t ret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(wantSid, &w);
    if (ret != 0 || w == nullptr) {
      winCreateFails_++;
      if (winCreateFails_ <= 3 || winCreateFails_ % 30 == 0) {
        KD_LOGE("CreateNativeWindowFromSurfaceId(%llu) failed ret=%d (try %d)",
          (unsigned long long)wantSid, ret, winCreateFails_);
      }
      if (winCreateFails_ >= 90) {
        fail(5400105, "应用内软解无法创建视频画面窗口（Surface 绑定失败）");
      }
      {
        std::lock_guard<std::mutex> lk(m_);
        windowReady_ = false;
      }
      return;
    }
    int32_t rcGeo = OH_NativeWindow_NativeWindowHandleOpt(w, SET_BUFFER_GEOMETRY, wantW, wantH);
    int32_t rcFmt = OH_NativeWindow_NativeWindowHandleOpt(w, SET_FORMAT, NATIVEBUFFER_PIXEL_FMT_RGBA_8888);
    // CPU writes into the buffer queue need the CPU read + write usage bits explicitly.
    int32_t rcUsage = OH_NativeWindow_NativeWindowHandleOpt(w, SET_USAGE,
      (uint64_t)(NATIVEBUFFER_USAGE_CPU_READ | NATIVEBUFFER_USAGE_CPU_WRITE));
    int32_t rcTimeout = OH_NativeWindow_NativeWindowHandleOpt(w, SET_TIMEOUT, 300);
    winCreateFails_ = 0;
    winNoSurfaceFrames_ = 0;
    win_ = w;
    appliedSid_ = wantSid;
    outW_ = wantW;
    outH_ = wantH;
    bufInfo_.clear();
    {
      std::lock_guard<std::mutex> lk(m_);
      windowReady_ = true;
    }
    KD_LOGI("native window created sid=%llu buffer=%dx%d geoRet=%d fmtRet=%d usageRet=%d timeoutRet=%d",
      (unsigned long long)wantSid, wantW, wantH, rcGeo, rcFmt, rcUsage, rcTimeout);
  }

  struct MappedWinBuf {
    OHNativeWindowBuffer* buffer = nullptr;
    BufferHandle* h = nullptr;
    uint8_t* base = nullptr;
    size_t rowBytes = 0;
    size_t mapSize = 0;
    int rows = 0;
    bool mapped = false;
  };

  // Requests the next surface buffer, waits for its release fence and maps it for CPU writes.
  // All failures abort the buffer and keep the same counters / fatal threshold as before.
  bool acquireWinBuffer(MappedWinBuf& mb) {
    OHNativeWindowBuffer* buffer = nullptr;
    int fenceFd = -1;
    int32_t ret = OH_NativeWindow_NativeWindowRequestBuffer(win_, &buffer, &fenceFd);
    if (ret != 0 || buffer == nullptr) {
      if (fenceFd >= 0) { close(fenceFd); }
      blitLastRet_ = ret;
      blitFails_++;
      if (blitFails_ == 1 || blitFails_ == 10 || blitFails_ == 60 || blitFails_ >= 300) {
        KD_LOGW("RequestBuffer failed ret=%d (count %d)", ret, blitFails_);
      }
      if (blitFails_ >= 300) { fail(5400105, "应用内软解无法请求视频缓冲（RequestBuffer 失败）"); }
      return false;
    }
    if (fenceFd >= 0) {
      struct pollfd pfd;
      pfd.fd = fenceFd;
      pfd.events = POLLIN;
      pfd.revents = 0;
      int pr = poll(&pfd, 1, 300);
      close(fenceFd);
      fenceFd = -1;
      if (pr <= 0) {
        OH_NativeWindow_NativeWindowAbortBuffer(win_, buffer);
        blitLastRet_ = pr < 0 ? errno : -2;
        blitFails_++;
        if (blitFails_ == 1 || blitFails_ % 60 == 0) {
          KD_LOGW("release fence wait failed pr=%d errno=%d (count %d)", pr, errno, blitFails_);
        }
        if (blitFails_ >= 300) { fail(5400105, "应用内软解等待视频缓冲释放失败（fence 超时）"); }
        return false;
      }
    }
    BufferHandle* h = OH_NativeWindow_GetBufferHandleFromNative(buffer);
    if (h == nullptr) {
      OH_NativeWindow_NativeWindowAbortBuffer(win_, buffer);
      blitLastRet_ = -1001;
      blitFails_++;
      if (blitFails_ == 1 || blitFails_ % 60 == 0) { KD_LOGW("GetBufferHandleFromNative returned null (count %d)", blitFails_); }
      if (blitFails_ >= 300) { fail(5400105, "应用内软解无法获取视频缓冲句柄"); }
      return false;
    }
    if (bufInfo_.empty()) {
      bufInfo_ = std::to_string(h->width) + "x" + std::to_string(h->height) +
        "/stride" + std::to_string(h->stride) + "/fmt" + std::to_string(h->format) +
        "/size" + std::to_string(h->size) + "/vir" + std::string(h->virAddr != nullptr ? "1" : "0") +
        "/fd" + std::string(h->fd >= 0 ? "1" : "0");
      KD_LOGI("window buffer handle: %s (need %dx%d)", bufInfo_.c_str(), outW_, outH_);
    }
    size_t rowBytes = (h->stride > 0 && h->stride >= h->width * 4) ? (size_t)h->stride
      : (h->stride > 0 ? (size_t)h->stride * 4 : 0);
    if (rowBytes < (size_t)outW_ * 4) { rowBytes = (size_t)outW_ * 4; }
    const int rows = std::min(outH_, h->height > 0 ? h->height : outH_);
    if (rows <= 0 || rowBytes <= 0) {
      OH_NativeWindow_NativeWindowAbortBuffer(win_, buffer);
      blitLastRet_ = -1002;
      blitFails_++;
      return false;
    }
    const size_t mapSize = h->size > 0 ? (size_t)h->size : rowBytes * (size_t)rows;
    uint8_t* base = nullptr;
    if (h->fd >= 0 && mapSize > 0) {
      // Official NativeWindow contract: always mmap the BufferHandle (virAddr is only an
      // address hint; writing through virAddr directly is not guaranteed to reach the buffer).
      // The mapping is cached per buffer fd: the queue recycles the same few buffers, so
      // re-mapping every frame would re-fault tens of MB of pages on every 4K frame.
      const uint64_t mapKey = (uint64_t)(uint32_t)h->fd;
      std::map<uint64_t, WinMapEntry>::iterator mit = winMapCache_.find(mapKey);
      if (mit != winMapCache_.end()) {
        if (mit->second.base != nullptr && mit->second.size >= mapSize) {
          base = mit->second.base;
        } else {
          if (mit->second.base != nullptr) { munmap(mit->second.base, mit->second.size); }
          winMapCache_.erase(mit);
        }
      }
      if (base == nullptr) {
        void* p = mmap(h->virAddr, mapSize, PROT_READ | PROT_WRITE, MAP_SHARED, h->fd, 0);
        if (p == MAP_FAILED) {
          p = mmap(nullptr, mapSize, PROT_READ | PROT_WRITE, MAP_SHARED, h->fd, 0);
        }
        if (p != MAP_FAILED) {
          base = (uint8_t*)p;
          WinMapEntry ent;
          ent.base = base;
          ent.size = mapSize;
          winMapCache_[mapKey] = ent;
        }
      }
    }
    if (base == nullptr && h->virAddr != nullptr) {
      base = (uint8_t*)h->virAddr;
    }
    if (base == nullptr) {
      OH_NativeWindow_NativeWindowAbortBuffer(win_, buffer);
      blitLastRet_ = -1003;
      blitFails_++;
      if (blitFails_ == 1 || blitFails_ % 60 == 0) {
        KD_LOGW("mmap window buffer failed fd=%d size=%zu errno=%d (count %d)", h->fd, mapSize, errno, blitFails_);
      }
      if (blitFails_ >= 300) { fail(5400105, "应用内软解无法映射视频缓冲（mmap 失败）"); }
      return false;
    }
    mb.buffer = buffer;
    mb.h = h;
    mb.base = base;
    mb.rowBytes = rowBytes;
    mb.mapSize = mapSize;
    mb.rows = std::min(rows, mapSize > 0 && rowBytes > 0 ? (int)(mapSize / rowBytes) : rows);
    mb.mapped = false; // mapping persists in winMapCache_ until the surface is recreated
    return true;
  }

  bool flushWinBuffer(MappedWinBuf& mb) {
    Region region;
    memset(&region, 0, sizeof(region));
    region.rects = nullptr;
    region.rectNumber = 0;
    // acquireFenceFd must differ from the release fence returned by RequestBuffer; -1 lets the
    // consumer display the buffer as soon as it is acquired.
    OHNativeWindowBuffer* buffer = mb.buffer;
    int32_t ret = OH_NativeWindow_NativeWindowFlushBuffer(win_, buffer, -1, region);
    if (ret != 0) {
      OH_NativeWindow_NativeWindowAbortBuffer(win_, buffer);
      blitLastRet_ = ret;
      blitFails_++;
      if (blitFails_ == 1 || blitFails_ % 60 == 0) {
        KD_LOGW("FlushBuffer failed ret=%d (count %d)", ret, blitFails_);
      }
      if (blitFails_ >= 300) { fail(5400105, "应用内软解无法提交视频画面（FlushBuffer 失败）"); }
      return false;
    }
    if (flushOkCount_ == 0) {
      KD_LOGI("first frame flushed to surface: %dx%d (rows=%d rowBytes=%zu)", outW_, mb.rows, mb.rowBytes);
    }
    flushOkCount_++;
    blitLastRet_ = 0;
    blitFails_ = 0;
    return true;
  }

  // Scales / converts one decoded video frame into RGBA at dstPtr / dstStride.
  // Prefers the FFmpeg 9 swscale graph API (`sws_scale_frame` with slice threads across CPU
  // cores: 4K -> window downscaling plus YUV->RGBA is the single most expensive per-frame step
  // in software playback) and falls back to the legacy single-threaded sws_scale if the new
  // API is unavailable or fails at runtime.
  bool scaleFrameRgba(AVFrame* f, uint8_t* dstPtr, int dstStride, int scaledW, int scaledH,
                      const std::string& mode) {
    if (!swsfFailed_) {
      const bool wantFast = fastScale_.load();
      if (swsf_ != nullptr && swsFastMode_ != wantFast) {
        // Adaptive fast path: rebuild the swscale context when sustained frame drops switched
        // playback to the low-cost point scaler (the context is only ever touched here on the
        // render thread).
        sws_free_context(&swsf_);
        swsf_ = nullptr;
      }
      if (swsf_ == nullptr) {
        SwsContext* c = sws_alloc_context();
        if (c != nullptr) {
          c->flags = (unsigned)SWS_FAST_BILINEAR;
          c->scaler = wantFast ? SWS_SCALE_POINT : SWS_SCALE_BILINEAR;
          c->scaler_sub = wantFast ? SWS_SCALE_POINT : SWS_SCALE_BILINEAR;
          unsigned hc = std::thread::hardware_concurrency();
          int th = (int)(hc == 0 ? 2u : hc);
          if (th > 4) { th = 4; }
          if (th < 1) { th = 1; }
          c->threads = th;
          swsf_ = c;
          swsFastMode_ = wantFast;
          swsThreads_ = th;
          KD_LOGI("sws-mt %dx%d fmt=%d -> %dx%d RGBA threads=%d scaler=%s (mode=%s viewport=%dx%d)",
            f->width, f->height, f->format, scaledW, scaledH, th,
            wantFast ? "point" : "bilinear", mode.c_str(), outW_, outH_);
        } else {
          swsfFailed_ = true;
        }
      }
      if (swsf_ != nullptr) {
        if (swsDst_ == nullptr) { swsDst_ = av_frame_alloc(); }
        if (swsDst_ != nullptr) {
          av_frame_unref(swsDst_);
          swsDst_->width = scaledW;
          swsDst_->height = scaledH;
          swsDst_->format = AV_PIX_FMT_RGBA;
          swsDst_->data[0] = dstPtr;
          swsDst_->linesize[0] = dstStride;
          int sr = sws_scale_frame(swsf_, swsDst_, f);
          if (sr >= 0) { return true; }
          KD_LOGW("sws_scale_frame failed (%d); falling back to legacy swscale", sr);
        }
        swsfFailed_ = true;
      }
    }
    if (sws_ == nullptr || swsSrcW_ != f->width || swsSrcH_ != f->height || swsSrcFmt_ != f->format ||
        swsDstW_ != scaledW || swsDstH_ != scaledH) {
      if (sws_ != nullptr) { sws_freeContext(sws_); }
      sws_ = sws_getContext(f->width, f->height, (AVPixelFormat)f->format, scaledW, scaledH, AV_PIX_FMT_RGBA,
        SWS_FAST_BILINEAR, nullptr, nullptr, nullptr);
      swsSrcW_ = f->width;
      swsSrcH_ = f->height;
      swsSrcFmt_ = f->format;
      swsDstW_ = scaledW;
      swsDstH_ = scaledH;
      if (sws_ == nullptr) {
        KD_LOGE("sws_getContext failed %dx%d fmt=%d", f->width, f->height, f->format);
        return false;
      }
      KD_LOGI("sws %dx%d fmt=%d -> %dx%d RGBA (mode=%s viewport=%dx%d)",
        f->width, f->height, f->format, scaledW, scaledH, mode.c_str(), outW_, outH_);
    }
    uint8_t* dst[4] = { dstPtr, nullptr, nullptr, nullptr };
    int dstStrideArr[4] = { dstStride, 0, 0, 0 };
    sws_scale(sws_, f->data, f->linesize, 0, f->height, dst, dstStrideArr);
    return true;
  }

  // Software video frame -> RGBA directly into the mapped surface buffer.
  // v2.0 performance fix: the previous path cleared a full 16.5 MB staging buffer and then
  // memcpy'd the whole viewport into the surface buffer on every frame (~33 MB/frame traffic
  // at 1080p on a 2015x2046 surface), which capped playback at a few fps. Now sws_scale writes
  // straight into the mapped surface buffer; the black letterbox area is cleared only once per
  // surface buffer / layout change.
  void renderFrame(AVFrame* f) {
    if (f == nullptr || f->width <= 0 || f->height <= 0) { return; }
    ensureWindow(f->width, f->height);
    if (win_ == nullptr || outW_ <= 0 || outH_ <= 0) { return; }
    const int64_t renderStartUs = av_gettime_relative();
    std::string mode;
    {
      std::lock_guard<std::mutex> lk(m_);
      mode = aspectMode_;
    }
    const AspectLayout lay = aspectLayoutFor(mode, outW_, outH_, f->width, f->height);
    const int scaledW = lay.scaledW > 0 ? lay.scaledW : 1;
    const int scaledH = lay.scaledH > 0 ? lay.scaledH : 1;
    MappedWinBuf mb;
    if (!acquireWinBuffer(mb)) { return; }
    // Clear this surface buffer only when its content layout changed (or first use).
    const uint64_t layoutKey =
      ((uint64_t)(uint32_t)lay.x << 48) ^ ((uint64_t)(uint32_t)lay.y << 32) ^
      ((uint64_t)(uint32_t)scaledW << 16) ^ (uint64_t)(uint32_t)scaledH ^
      ((uint64_t)(uint32_t)outW_ << 40) ^ ((uint64_t)(uint32_t)outH_ << 12);
    const uint64_t bufKey = mb.h->fd >= 0 ? (uint64_t)(uint32_t)mb.h->fd
      : ((uint64_t)(uintptr_t)mb.base >> 4);
    std::map<uint64_t, uint64_t>::iterator lkIt = winLayoutKeys_.find(bufKey);
    if (lkIt == winLayoutKeys_.end() || lkIt->second != layoutKey) {
      if (mb.mapSize > 0) { memset(mb.base, 0, mb.mapSize); }
      winLayoutKeys_[bufKey] = layoutKey;
    }
    const bool fitsInside = lay.x >= 0 && lay.y >= 0 && scaledW <= outW_ && scaledH <= outH_ &&
      lay.y + scaledH <= mb.rows;
    if (fitsInside) {
      uint8_t* dstPtr = mb.base + ((size_t)lay.y * mb.rowBytes) + (size_t)lay.x * 4;
      scaleFrameRgba(f, dstPtr, (int)mb.rowBytes, scaledW, scaledH, mode);
    } else {
      const size_t stageSize = (size_t)scaledW * (size_t)scaledH * 4;
      if (scaled_.size() != stageSize) { scaled_.resize(stageSize); }
      scaleFrameRgba(f, scaled_.data(), scaledW * 4, scaledW, scaledH, mode);
      const int srcX0 = std::max(0, -lay.x);
      const int srcY0 = std::max(0, -lay.y);
      const int dstX0 = std::max(0, lay.x);
      const int dstY0 = std::max(0, lay.y);
      const int copyW = std::min(std::min(scaledW - srcX0, outW_ - dstX0), outW_);
      const int copyH = std::min(std::min(scaledH - srcY0, outH_ - dstY0), mb.rows - dstY0);
      for (int y = 0; y < copyH; y++) {
        const uint8_t* srcRow = scaled_.data() + ((size_t)(srcY0 + y) * (size_t)scaledW + (size_t)srcX0) * 4;
        uint8_t* dstRow = mb.base + ((size_t)(dstY0 + y) * mb.rowBytes) + (size_t)dstX0 * 4;
        memcpy(dstRow, srcRow, (size_t)copyW * 4);
      }
    }
    if (flushWinBuffer(mb)) {
      videoFramesRendered_++;
      const int64_t totalUs = av_gettime_relative() - renderStartUs;
      const int prev = renderAvgUs_.load();
      renderAvgUs_.store(prev <= 0 ? (int)totalUs : (prev * 7 + (int)totalUs) / 8);
    }
  }

  void decodeVideoPacket(AVPacket* pkt, double& dropUntilMs) {
    if (vctx_ == nullptr) { return; }
    const int64_t decStartUs = av_gettime_relative();
    int sr = avcodec_send_packet(vctx_, pkt);
    if (sr < 0) {
      if (nvActive_ && sr != AVERROR(EAGAIN)) {
        nvTransferFails_++;
        if (nvTransferFails_ <= 3) {
          char eb[96] = { 0 };
          av_strerror(sr, eb, sizeof(eb));
          KD_LOGW("nvdec send_packet failed (%d): %s", sr, eb);
        }
      }
      return;
    }
    while (true) {
      int r = avcodec_receive_frame(vctx_, vframe_);
      if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) { break; }
      if (r < 0) {
        if (nvActive_ && nvTransferFails_ <= 3) {
          nvTransferFails_++;
          char eb[96] = { 0 };
          av_strerror(r, eb, sizeof(eb));
          KD_LOGW("nvdec receive_frame failed (%d): %s", r, eb);
        }
        break;
      }
      enqueueVideoFrame(vframe_, dropUntilMs);
      av_frame_unref(vframe_);
      pumpVideoFrames(false);
      if ((int)vq_.size() >= kVideoQueueAhead) { pumpVideoFrames(true); }
      if (abort_ || seekRequested_) { return; }
    }
    const int decUs = (int)(av_gettime_relative() - decStartUs);
    const int decPrev = decodeAvgUs_.load();
    decodeAvgUs_.store(decPrev <= 0 ? decUs : (decPrev * 7 + decUs) / 8);
  }

  void flushVideoDecoder() {
    if (vctx_ == nullptr) { return; }
    avcodec_send_packet(vctx_, nullptr);
    double dummyDrop = 0;
    while (true) {
      int r = avcodec_receive_frame(vctx_, vframe_);
      if (r < 0) { break; }
      enqueueVideoFrame(vframe_, dummyDrop);
      av_frame_unref(vframe_);
      pumpVideoFrames(false);
      if ((int)vq_.size() >= kVideoQueueAhead) { pumpVideoFrames(true); }
      if (abort_) { break; }
    }
  }

  void clearVideoQueue() {
    while (!vq_.empty()) {
      AVFrame* qf = vq_.front().frame;
      vq_.pop_front();
      if (qf != nullptr) { av_frame_free(&qf); }
    }
    std::deque<RenderJob> old;
    {
      std::lock_guard<std::mutex> lk(rqMu_);
      renderGen_++;
      old.swap(rq_);
    }
    while (!old.empty()) {
      AVFrame* of = old.front().frame;
      old.pop_front();
      if (of != nullptr) { av_frame_free(&of); }
    }
    rqSpaceCv_.notify_all();
  }

  // ---- v2.9: dedicated software render thread (swscale + surface flush) ----
  void startRenderThread() {
    if (renderThread_.joinable()) { return; }
    {
      std::lock_guard<std::mutex> lk(rqMu_);
      renderStop_ = false;
      renderGen_ = 0;
      rq_.clear();
    }
    firstFrameSubmitted_ = false;
    renderThread_ = std::thread(&Player::renderLoop, this);
  }

  void stopRenderThread() {
    {
      std::lock_guard<std::mutex> lk(rqMu_);
      renderStop_ = true;
    }
    rqCv_.notify_all();
    rqSpaceCv_.notify_all();
    if (renderThread_.joinable()) { renderThread_.join(); }
    std::deque<RenderJob> rest;
    {
      std::lock_guard<std::mutex> lk(rqMu_);
      rest.swap(rq_);
    }
    while (!rest.empty()) {
      AVFrame* f = rest.front().frame;
      rest.pop_front();
      if (f != nullptr) { av_frame_free(&f); }
    }
  }

  void renderLoop() {
    for (;;) {
      RenderJob job;
      bool live = false;
      {
        std::unique_lock<std::mutex> lk(rqMu_);
        rqCv_.wait(lk, [this]() { return renderStop_ || !rq_.empty(); });
        if (renderStop_) { break; }
        job = rq_.front();
        rq_.pop_front();
        live = (job.gen == renderGen_);
      }
      if (live && job.frame != nullptr && !abort_) {
        renderFrame(job.frame);
      }
      if (job.frame != nullptr) { av_frame_free(&job.frame); }
      rqSpaceCv_.notify_all();
    }
  }

  // Hands a due frame to the render thread. Returns false (frame stays owned by the caller)
  // when playback is stopping or a seek is pending.
  bool enqueueRenderFrame(AVFrame* f) {
    std::unique_lock<std::mutex> lk(rqMu_);
    while (rq_.size() >= kRenderQueueMax && !renderStop_ && !abort_ && !seekRequested_) {
      rqSpaceCv_.wait_for(lk, std::chrono::milliseconds(5));
    }
    if (renderStop_ || abort_ || seekRequested_) { return false; }
    RenderJob job;
    job.frame = f;
    job.gen = renderGen_;
    rq_.push_back(job);
    lk.unlock();
    rqCv_.notify_one();
    return true;
  }

  void switchFastScale(const std::string& why) {
    if (fastScale_.load()) { return; }
    fastScale_.store(true);
    KD_LOGW("性能自适应：%s，视频缩放切换为极速模式（SWS_SCALE_POINT，源 %dx%d）",
      why.c_str(), videoW_, videoH_);
  }

  // Decodes ahead: the frame is stored in presentation order (with its reference / GPU->CPU
  // copy done) and rendered later by pumpVideoFrames() when its PTS is due. This keeps the
  // decoder working while the front frame waits for the clock instead of stalling on every
  // frame's pacing wait (which is what made 4K software HEVC stutter).
  void enqueueVideoFrame(AVFrame* f, double& dropUntilMs) {
    if (f == nullptr) { return; }
    double ptsMs = framePtsMs(f, vstream_);
    if (ptsMs < 0) {
      double frameDur = 40.0;
      if (vstream_ != nullptr && vstream_->avg_frame_rate.num > 0 && vstream_->avg_frame_rate.den > 0) {
        frameDur = 1000.0 * vstream_->avg_frame_rate.den / vstream_->avg_frame_rate.num;
      }
      ptsMs = lastVideoPtsMs_ + frameDur;
    }
    lastVideoPtsMs_ = ptsMs;
    if (dropUntilMs > 0 && ptsMs < dropUntilMs - 15.0) { return; }
    dropUntilMs = 0;
    AVFrame* qf = av_frame_alloc();
    if (qf == nullptr) { return; }
    bool ok = false;
    if (f->format == AV_PIX_FMT_CUDA) {
      // NVDEC frame lives in GPU memory: copy it to a system-memory frame (NV12/P010) first.
      int tr = av_hwframe_transfer_data(qf, f, 0);
      if (tr < 0) {
        nvTransferFails_++;
        if (nvTransferFails_ == 1 || nvTransferFails_ % 60 == 0) {
          char eb[96] = { 0 };
          av_strerror(tr, eb, sizeof(eb));
          KD_LOGW("nvdec hwframe transfer failed (%d): %s", tr, eb);
        }
      } else {
        qf->pts = f->pts;
        ok = true;
      }
    } else {
      ok = av_frame_ref(qf, f) >= 0;
    }
    if (!ok) {
      av_frame_free(&qf);
      return;
    }
    videoFramesDecoded_++;
    QueuedVideoFrame item;
    item.frame = qf;
    item.ptsMs = ptsMs;
    vq_.push_back(item);
  }

  // Renders / drops queued frames. blocking=false returns as soon as the front frame is not
  // due yet (so the caller can keep decoding); blocking=true waits until the queue is drained
  // (used when the queue is full and at demux EOF).
  void pumpVideoFrames(bool blocking) {
    while (!vq_.empty()) {
      if (abort_) { return; }
      const double ptsMs = vq_.front().ptsMs;
      bool doRender = false;
      bool doDrop = false;
      {
        std::unique_lock<std::mutex> lk(m_);
        if (seekRequested_) { return; }
        if (!firstFrameSubmitted_) {
          // First frame: render immediately and anchor the wall clock to the stream's first
          // PTS. HLS / MPEG-TS streams can start at a non-zero PTS offset (e.g. +10 s); waiting
          // for the wall clock (which starts at 0) would keep the screen black for seconds.
          if (!(hasAudio_ && audioClockStarted_) && ptsMs > currentPositionLocked() + 100.0) {
            wallBaseMs_ = ptsMs;
            wallStartUs_ = av_gettime_relative();
            pausedPosMs_ = ptsMs;
          }
          doRender = true;
        } else {
          const double pos = currentPositionLocked();
          if (pos - ptsMs > 120.0) {
            // Decoder / renderer fell behind the audio clock: skip this late frame instead of
            // rendering a backlog (keeps A/V in sync and lets decoding catch up).
            doDrop = true;
          } else if (paused_ || state_ == ST_PAUSED) {
            if (!blocking) { return; }
            cv_.wait_for(lk, std::chrono::milliseconds(25));
            continue;
          } else if (state_ != ST_PLAYING || (hasAudio_ && audioEof_) ||
                     (hasAudio_ && audioClockStarted_ && rCount_ < (size_t)(OUT_RATE / 8)) ||
                     ptsMs - pos <= 8.0) {
            // state changed / audio ended or starved (e.g. slow network): do not hold video
            // behind a frozen clock -> present now.
            doRender = true;
          } else if (!blocking) {
            return;
          } else {
            cv_.wait_for(lk, std::chrono::milliseconds(8));
            continue;
          }
        }
      }
      QueuedVideoFrame item = vq_.front();
      if (doDrop) {
        videoFramesDropped_.fetch_add(1);
      } else if (doRender && item.frame != nullptr) {
        if (enqueueRenderFrame(item.frame)) {
          firstFrameSubmitted_ = true;
          item.frame = nullptr; // ownership moved to the render thread
        }
      }
      vq_.pop_front();
      if (item.frame != nullptr) { av_frame_free(&item.frame); }
      if (abort_ || seekRequested_) { return; }
    }
  }

  // ---------------- hardware video decode (AVCodec -> Surface)

  void destroyHwDecoder() {
    OH_AVCodec* dec = hwDec_;
    hwDec_ = nullptr; // stop callbacks before tearing down the codec
    hwAsync_ = false;
    clearHwAsyncQueues();
    if (dec != nullptr) {
      OH_VideoDecoder_Stop(dec);
      OH_VideoDecoder_Destroy(dec);
    }
    if (hwWin_ != nullptr) {
      OH_NativeWindow_DestroyNativeWindow(hwWin_);
      hwWin_ = nullptr;
    }
    if (bsf_ != nullptr) { av_bsf_free(&bsf_); }
    hwPending_.clear();
    hwOuts_.clear();
    hwFreeInputs_.clear();
    hwSid_ = 0;
    hwActive_ = false;
    hwEosQueued_ = false;
    hwEosDrained_ = false;
    hwDemuxDone_ = false;
    hwEosQueueUs_ = 0;
    hwFirstFeedUs_ = 0;
    hwFramesFed_ = 0;
    hwFramesOut_ = 0;
    hwFramesRendered_ = 0;
    appliedAspect_.clear();
  }

  void hwRequestFallback(const std::string& reason) {
    hwFallback_ = reason;
    KD_LOGW("hardware video decode failed, falling back to FFmpeg software: %s", reason.c_str());
    hwActive_ = false;
    hwNeedSoftRestart_ = true;
  }

  bool checkHwSurface() {
    if (hwDec_ == nullptr) { return false; }
    uint64_t sid = 0;
    int32_t vw = 0;
    int32_t vh = 0;
    std::string mode;
    {
      std::lock_guard<std::mutex> lk(m_);
      sid = surfaceId_;
      vw = dispW_;
      vh = dispH_;
      mode = aspectMode_;
    }
    if (sid != 0 && sid != hwSid_) {
      OHNativeWindow* nw = nullptr;
      int32_t cret = OH_NativeWindow_CreateNativeWindowFromSurfaceId(sid, &nw);
      if (cret == 0 && nw != nullptr) {
        OH_AVErrCode sr = OH_VideoDecoder_SetSurface(hwDec_, nw);
        if (sr == AV_ERR_OK) {
          if (hwWin_ != nullptr) { OH_NativeWindow_DestroyNativeWindow(hwWin_); }
          hwWin_ = nw;
          hwSid_ = sid;
          appliedAspect_.clear();
          KD_LOGI("hw decoder switched to surface sid=%llu", (unsigned long long)sid);
        } else {
          KD_LOGW("hw decoder SetSurface failed ret=%d", (int)sr);
          OH_NativeWindow_DestroyNativeWindow(nw);
        }
      } else {
        KD_LOGW("hw decoder new window failed sid=%llu ret=%d", (unsigned long long)sid, cret);
      }
    }
    hwDispW_ = vw;
    hwDispH_ = vh;
    if (hwWin_ != nullptr && appliedAspect_ != mode) {
      applyHwScalingMode(mode);
    }
    return hwDec_ != nullptr;
  }

  void pushHwPending(AVPacket* p) {
    if (p == nullptr || p->data == nullptr || p->size <= 0 || vstream_ == nullptr) { return; }
    HwPendingPkt q;
    q.ptsUs = (p->pts != AV_NOPTS_VALUE)
      ? av_rescale_q(p->pts, vstream_->time_base, AVRational{ 1, 1000000 })
      : (int64_t)(lastVideoPtsMs_ * 1000.0);
    q.ptsMs = (double)q.ptsUs / 1000.0;
    q.flags = (p->flags & AV_PKT_FLAG_KEY) ? (uint32_t)AVCODEC_BUFFER_FLAGS_SYNC_FRAME : 0u;
    q.data.assign(p->data, p->data + p->size);
    hwPending_.push_back(std::move(q));
  }

  void enqueueHwVideoPacket(AVPacket* pkt) {
    if (vstream_ == nullptr || pkt == nullptr) { return; }
    if (bsf_ != nullptr) {
      if (av_bsf_send_packet(bsf_, pkt) < 0) { return; }
      while (true) {
        AVPacket* out = av_packet_alloc();
        if (out == nullptr) { break; }
        int r = av_bsf_receive_packet(bsf_, out);
        if (r < 0) {
          av_packet_free(&out);
          break;
        }
        pushHwPending(out);
        av_packet_free(&out);
      }
    } else {
      pushHwPending(pkt);
    }
  }

  bool hwShouldThrottleRead() {
    if (!hwActive_) { return false; }
    if (hwPending_.size() >= 120) { return true; }
    if ((int)hwOuts_.size() >= 6) { return true; }
    {
      std::lock_guard<std::mutex> lk(hwCbM_);
      if ((int)hwAsyncOutputs_.size() >= 6) { return true; }
    }
    if (!hwPending_.empty()) {
      double clockMs = 0;
      {
        std::lock_guard<std::mutex> lk(m_);
        clockMs = currentPositionLocked();
      }
      if (hwPending_.back().ptsMs > clockMs + 1500.0) { return true; }
    }
    return false;
  }

  void finishHwVideo() {
    bool changed = false;
    {
      std::lock_guard<std::mutex> lk(m_);
      if (!audioEof_) {
        audioEof_ = true;
        changed = true;
      }
      cv_.notify_all();
    }
    if (changed) { KD_LOGI("hw video EOS drained; audioEof set"); }
  }

  void pumpHwVideo() {
    if (!hwActive_ || hwDec_ == nullptr) { return; }
    if (!checkHwSurface()) { return; }
    double clockMs = 0;
    bool playing = false;
    {
      std::lock_guard<std::mutex> lk(m_);
      clockMs = currentPositionLocked();
      playing = (state_ == ST_PLAYING) && !paused_ && !abort_;
    }
    // collect decoded output buffers (bounded backlog: buffers stay with the codec until free)
    if (hwAsync_) {
      std::lock_guard<std::mutex> lk(hwCbM_);
      while ((int)hwOuts_.size() < 6 && !hwAsyncOutputs_.empty()) {
        hwOuts_.push_back(hwAsyncOutputs_.front());
        hwAsyncOutputs_.pop_front();
        hwFramesOut_++;
      }
    }
    int collected = 0;
    while (!hwAsync_ && (int)hwOuts_.size() < 6 && collected < 8) {
      uint32_t idx = 0;
      OH_AVErrCode e = OH_VideoDecoder_QueryOutputBuffer(hwDec_, &idx, 0);
      if (e == AV_ERR_STREAM_CHANGED) {
        OH_AVFormat* od = OH_VideoDecoder_GetOutputDescription(hwDec_);
        if (od != nullptr) {
          int32_t ow = 0;
          int32_t oh = 0;
          OH_AVFormat_GetIntValue(od, OH_MD_KEY_WIDTH, &ow);
          OH_AVFormat_GetIntValue(od, OH_MD_KEY_HEIGHT, &oh);
          KD_LOGI("hw decoder stream changed: %dx%d", ow, oh);
          OH_AVFormat_Destroy(od);
        }
        continue;
      }
      if (e != AV_ERR_OK) { break; }
      OH_AVBuffer* b = OH_VideoDecoder_GetOutputBuffer(hwDec_, idx);
      if (b == nullptr) {
        OH_VideoDecoder_FreeOutputBuffer(hwDec_, idx);
        break;
      }
      OH_AVCodecBufferAttr attr;
      memset(&attr, 0, sizeof(attr));
      if (OH_AVBuffer_GetBufferAttr(b, &attr) != AV_ERR_OK) {
        attr.pts = -1;
        attr.flags = 0;
      }
      if ((attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0) {
        OH_VideoDecoder_FreeOutputBuffer(hwDec_, idx);
        hwEosDrained_ = true;
        KD_LOGI("hw decoder EOS reached (rendered=%lld)", hwFramesRendered_);
        break;
      }
      HwOutBuf o;
      o.index = idx;
      o.ptsUs = attr.pts;
      o.flags = (uint32_t)attr.flags;
      hwOuts_.push_back(o);
      collected++;
      hwFramesOut_++;
    }
    const bool flushAll = hwDemuxDone_ && hwPending_.empty() && hwEosQueued_;
    // render due output buffers in display order
    const bool startupFrame = (hwFramesRendered_ == 0);
    while (!hwOuts_.empty()) {
      HwOutBuf o = hwOuts_.front();
      const double ptsMs = o.ptsUs >= 0 ? (double)o.ptsUs / 1000.0 : lastVideoPtsMs_;
      if (!playing && !flushAll) { break; }
      if (!flushAll && !startupFrame && ptsMs > clockMs + 16.0) { break; }
      if (startupFrame && ptsMs > clockMs + 100.0) {
        // Anchor the wall clock to the stream's first frame PTS (HLS can start at +10 s).
        std::lock_guard<std::mutex> lk(m_);
        if (!(hasAudio_ && audioClockStarted_)) {
          wallBaseMs_ = ptsMs;
          wallStartUs_ = av_gettime_relative();
          pausedPosMs_ = ptsMs;
          clockMs = ptsMs;
        }
      }
      hwOuts_.pop_front();
      if (hwDropUntilMs_ > 0 && ptsMs < hwDropUntilMs_ - 30.0) {
        OH_VideoDecoder_FreeOutputBuffer(hwDec_, o.index);
        continue;
      }
      if (hwDropUntilMs_ > 0) { hwDropUntilMs_ = 0; }
      OH_AVErrCode rr = OH_VideoDecoder_RenderOutputBuffer(hwDec_, o.index);
      if (rr != AV_ERR_OK) {
        OH_VideoDecoder_FreeOutputBuffer(hwDec_, o.index);
        hwRequestFallback("硬解输出渲染失败（" + std::to_string((int)rr) + "）");
        return;
      }
      lastVideoPtsMs_ = ptsMs;
      hwFramesRendered_++;
      videoFramesRendered_++;
    }
    if (!playing && !flushAll && hwFramesRendered_ == 0) {
      hwFirstFeedUs_ = 0; // paused before the first frame: restart the startup watchdog on resume
    }
    // feed pending packets that are inside the look-ahead window
    const double lookaheadMs = 500.0;
    const bool firstFeed = (hwFramesFed_ == 0 && hwFramesRendered_ == 0);
    while (!hwPending_.empty() && (int)hwOuts_.size() < 6) {
      const bool due = firstFeed || hwEosQueued_ || hwDemuxDone_ || hwPending_.front().ptsMs <= clockMs + lookaheadMs;
      if (!due) { break; }
      uint32_t idx = 0;
      const int acq = acquireHwInput(idx);
      if (acq == 1) { break; }
      if (acq == 2) {
        hwRequestFallback("硬解输入缓冲查询失败（异步=" + std::to_string((int)hwAsync_) + "）");
        return;
      }
      OH_AVBuffer* ib = OH_VideoDecoder_GetInputBuffer(hwDec_, idx);
      if (ib == nullptr) {
        hwFreeInputs_.push_back(idx);
        break;
      }
      HwPendingPkt& pkt = hwPending_.front();
      const int32_t cap = OH_AVBuffer_GetCapacity(ib);
      uint8_t* addr = OH_AVBuffer_GetAddr(ib);
      if (addr == nullptr || cap <= 0 || pkt.data.size() > (size_t)cap) {
        KD_LOGW("hw input buffer too small for packet (%zu > %d)", pkt.data.size(), cap);
        hwRequestFallback("硬解输入缓冲不足");
        return;
      }
      memcpy(addr, pkt.data.data(), pkt.data.size());
      OH_AVCodecBufferAttr a;
      memset(&a, 0, sizeof(a));
      a.offset = 0;
      a.size = (int32_t)pkt.data.size();
      a.pts = pkt.ptsUs;
      a.flags = pkt.flags;
      OH_AVBuffer_SetBufferAttr(ib, &a);
      hwPending_.pop_front();
      OH_AVErrCode pr = OH_VideoDecoder_PushInputBuffer(hwDec_, idx);
      if (pr != AV_ERR_OK) {
        hwRequestFallback("硬解送帧失败（" + std::to_string((int)pr) + "）");
        return;
      }
      hwFramesFed_++;
      if (hwFirstFeedUs_ == 0) { hwFirstFeedUs_ = av_gettime_relative(); }
    }
    // EOS input buffer once every packet has been queued to the decoder
    if (hwDemuxDone_ && hwPending_.empty() && !hwEosQueued_ && !hwEosDrained_) {
      uint32_t idx = 0;
      const bool have = (acquireHwInput(idx) == 0);
      if (have) {
        OH_AVBuffer* ib = OH_VideoDecoder_GetInputBuffer(hwDec_, idx);
        if (ib != nullptr) {
          OH_AVCodecBufferAttr a;
          memset(&a, 0, sizeof(a));
          a.offset = 0;
          a.size = 0;
          a.pts = 0;
          a.flags = AVCODEC_BUFFER_FLAGS_EOS;
          OH_AVBuffer_SetBufferAttr(ib, &a);
          OH_AVErrCode pr = OH_VideoDecoder_PushInputBuffer(hwDec_, idx);
          if (pr == AV_ERR_OK) {
            hwEosQueued_ = true;
            hwEosQueueUs_ = av_gettime_relative();
            KD_LOGI("hw decoder EOS queued (fed=%lld)", hwFramesFed_);
          }
        } else {
          hwFreeInputs_.push_back(idx);
        }
      }
    }
    // EOS watchdog: never hang the end of playback if the decoder stops reporting EOS
    if (hwEosQueued_ && !hwEosDrained_ && hwEosQueueUs_ > 0 &&
        av_gettime_relative() - hwEosQueueUs_ > 6000000LL) {
      KD_LOGW("hw EOS wait timeout; finishing playback");
      hwEosDrained_ = true;
      hwOuts_.clear();
    }
    // first-frame watchdog: packets were accepted but the decoder produced no frame
    if (hwActive_ && playing && hwFramesRendered_ == 0 && hwFramesFed_ >= 6 && hwFirstFeedUs_ > 0 &&
        av_gettime_relative() - hwFirstFeedUs_ > 8000000LL) {
      hwRequestFallback("硬解 8 秒内未输出首帧");
    }
  }

  // Tears down the hardware decoder and continues the same session with the FFmpeg software
  // video decoder, resuming from the current playback position.
  bool handleHwFallback() {
    hwNeedSoftRestart_ = false;
    const std::string reason = hwFallback_;
    double pos = 0;
    {
      std::lock_guard<std::mutex> lk(m_);
      pos = currentPositionLocked();
    }
    destroyHwDecoder();
    if (!openSoftVideoDecoder(nullptr)) {
      fail(5400106, "视频硬解失败（" + reason + "），且内置 FFmpeg 软解也不可用");
      return false;
    }
    hasVideo_ = true;
    publishDecoderInfo();
    KD_LOGW("switched to FFmpeg software video decode at %.0fms (%s)", pos, reason.c_str());
    doSeek(pos);
    softResumeDropMs_ = pos;
    return true;
  }

  // ---------------- seek
  void doSeek(double targetMs) {
    if (fmt_ == nullptr) { return; }
    clearVideoQueue();
    const int64_t ts = (int64_t)(targetMs * 1000.0);
    int r = av_seek_frame(fmt_, -1, ts, AVSEEK_FLAG_BACKWARD);
    if (r < 0) {
      r = avformat_seek_file(fmt_, -1, INT64_MIN, ts, INT64_MAX, AVSEEK_FLAG_BACKWARD);
    }
    if (vctx_ != nullptr) { avcodec_flush_buffers(vctx_); }
    if (actx_ != nullptr) { avcodec_flush_buffers(actx_); }
    if (swr_ != nullptr) {
      uint8_t* dummyOut[1] = { nullptr };
      swr_convert(swr_, dummyOut, 0, nullptr, 0); // flush resampler delay
    }
    if (hwActive_ && hwDec_ != nullptr) {
      if (bsf_ != nullptr) { av_bsf_flush(bsf_); }
      hwPending_.clear();
      hwOuts_.clear();
      hwFreeInputs_.clear();
      clearHwAsyncQueues();
      hwDemuxDone_ = false;
      hwEosQueued_ = false;
      hwEosDrained_ = false;
      hwEosQueueUs_ = 0;
      hwDropUntilMs_ = targetMs;
      if (hwFramesFed_ > 0 || hwFramesOut_ > 0) {
        OH_AVErrCode hr = OH_VideoDecoder_Flush(hwDec_);
        if (hr == AV_ERR_OK) { hr = OH_VideoDecoder_Start(hwDec_); }
        if (hr != AV_ERR_OK) {
          OH_AVErrCode hr2 = OH_VideoDecoder_Stop(hwDec_);
          if (hr2 == AV_ERR_OK) { hr2 = OH_VideoDecoder_Start(hwDec_); }
          hr = hr2;
        }
        hwFramesFed_ = 0;
        hwFramesOut_ = 0;
        hwFramesRendered_ = 0;
        hwFirstFeedUs_ = 0;
        hwStartUs_ = av_gettime_relative();
        if (hr != AV_ERR_OK) {
          hwRequestFallback("硬解定位后重启失败（" + std::to_string((int)hr) + "）");
        }
      }
    }
    audioBaseLocalSet_ = false;
    lastAudioPtsMs_ = targetMs;
    lastVideoPtsMs_ = targetMs;
    {
      std::lock_guard<std::mutex> lk(m_);
      resetAudioClockForSeek(targetMs);
      pausedPosMs_ = targetMs;
      if (state_ == ST_COMPLETED) { state_ = paused_ ? ST_PAUSED : ST_PLAYING; }
      cv_.notify_all();
    }
    KD_LOGI("seek done target=%.0fms ret=%d hw=%d", targetMs, r, (int)hwActive_);
  }

  // ---------------- worker main loop
  void workerMain() {
    if (!openInput()) { return; }
    if (!openDecoders()) { return; }
    if (hasAudio_ && !setupAudioOutput()) {
      // No audio device / renderer on this machine must not prevent video playback: fall
      // back to video-only decoding (the wall clock drives frame pacing in that case).
      KD_LOGW("OHAudio renderer unavailable; continuing with video-only playback");
      hasAudio_ = false;
      if (actx_ != nullptr) { avcodec_free_context(&actx_); }
      if (swr_ != nullptr) { swr_free(&swr_); }
      audioIndex_ = -1;
      audioEof_ = true;
    }
    // initial start position
    double initialStart = 0;
    {
      std::lock_guard<std::mutex> lk(m_);
      initialStart = startMs_;
      audioClockStarted_ = false;
      framesConsumed_ = 0;
      audioClockBaseMs_ = initialStart;
      firstAudioPtsMs_ = initialStart;
      wallBaseMs_ = initialStart;
      wallStartUs_ = av_gettime_relative();
      playStartUs_ = wallStartUs_;
      pausedPosMs_ = initialStart;
      audioEof_ = false;
      state_ = ST_PLAYING;
      cv_.notify_all();
    }
    publishDecoderInfo();
    KD_LOGI("worker ready: start=%.0fms dur=%.0fms video=%s audio=%s dec=%s",
      initialStart, getDuration(), hasVideo_ ? "yes" : "no", hasAudio_ ? "yes" : "no", getDecoderInfo().c_str());
    double dropUntilMs = 0;
    if (initialStart > 100) {
      doSeek(initialStart);
      dropUntilMs = initialStart;
    }
    bool demuxEof = false;
    int64_t perfWindowUs = av_gettime_relative();
    int64_t perfLogUs = perfWindowUs;
    long long perfRendered = 0;
    long long perfDropped = 0;
    bool perfWarm = false;
    while (true) {
      // Software rendering watchdog: report a real error when FFmpeg decodes packets but
      // nothing ever reaches the XComponent Surface, so PlayerEngine can fall back to AVPlayer.
      if (!hwActive_ && hasVideo_ && videoFramesRendered_.load() == 0 && playStartUs_ > 0 &&
          av_gettime_relative() - playStartUs_ > 12000000LL) {
        bool playing = false;
        {
          std::lock_guard<std::mutex> lk(m_);
          playing = (state_ == ST_PLAYING) && !paused_;
          if (playing) {
            state_ = ST_ERROR;
            errCode_ = 5400105;
            errMsg_ = "应用内软解 12 秒内未渲染出视频画面（画面绑定或缓冲提交失败）";
            KD_LOGE("%s", errMsg_.c_str());
          }
        }
        if (playing) { break; }
      }
      if (hwActive_) { pumpHwVideo(); }
      else { pumpVideoFrames(false); }
      // v2.9: playback telemetry (every 2 s window, logged at most every 10 s) + automatic
      // switch to the fast point scaler when the software path cannot hold the frame rate.
      {
        const int64_t nowUs = av_gettime_relative();
        if (nowUs - perfWindowUs >= 2000000LL) {
          const long long rNow = videoFramesRendered_.load();
          const long long dNow = videoFramesDropped_.load();
          const long long dr = rNow - perfRendered;
          const long long dd = dNow - perfDropped;
          perfWindowUs = nowUs;
          perfRendered = rNow;
          perfDropped = dNow;
          bool playingNow = false;
          {
            std::lock_guard<std::mutex> lk(m_);
            playingNow = (state_ == ST_PLAYING) && !paused_;
          }
          if (playingNow && !hwActive_) {
            if (perfWarm && !fastScale_.load() && dd >= 4 && dd * 12 > (dr + dd) &&
                (long long)videoW_ * (long long)videoH_ >= 1920LL * 1080LL * 2) {
              switchFastScale("近 2 秒丢帧 " + std::to_string(dd) + " / 渲染 " + std::to_string(dr));
            }
            perfWarm = true;
            if (nowUs - perfLogUs >= 10000000LL) {
              KD_LOGI("播放统计：渲染 +%lld、丢帧 +%lld（近 2 秒），平均解码 %dms/包、渲染 %dms/帧，队列 %zu，缩放 %s，已取缓存块 %lld",
                dr, dd, decodeAvgUs_.load() / 1000, renderAvgUs_.load() / 1000, vq_.size(),
                fastScale_.load() ? "point" : "bilinear", cache_.fetchedBlocks());
              perfLogUs = nowUs;
            }
          }
        }
      }
      if (hwNeedSoftRestart_) {
        if (!handleHwFallback()) { return; }
        dropUntilMs = softResumeDropMs_;
        demuxEof = false;
        continue;
      }
      // handle pending seek / pause / abort
      double seekTo = -1;
      {
        std::unique_lock<std::mutex> lk(m_);
        if (abort_) { break; }
        if (seekRequested_) {
          seekTo = seekTargetMs_;
          seekRequested_ = false;
        } else if (paused_) {
          if (hwActive_) {
            lk.unlock();
            usleep(5000);
            continue;
          }
          cv_.wait_for(lk, std::chrono::milliseconds(30));
          continue;
        }
      }
      if (seekTo >= 0) {
        doSeek(seekTo);
        dropUntilMs = seekTo;
        demuxEof = false;
        continue;
      }
      int wantAudio = -1;
      int wantSub = -2;
      {
        std::lock_guard<std::mutex> lk(m_);
        wantAudio = pendingAudio_;
        pendingAudio_ = -1;
        wantSub = pendingSub_;
        pendingSub_ = -2;
      }
      if (wantAudio >= 0 && wantAudio != audioIndex_) {
        double swPos = 0;
        {
          std::lock_guard<std::mutex> lk(m_);
          swPos = currentPositionLocked();
        }
        const int oldAudio = audioIndex_;
        KD_LOGI("switch audio track -> stream %d at %.0fms", wantAudio, swPos);
        if (openAudioStream(wantAudio)) {
          {
            std::lock_guard<std::mutex> lk(m_);
            resetAudioClockForSeek(swPos);
            audioEof_ = false;
          }
          audioBaseLocalSet_ = false;
          lastAudioPtsMs_ = swPos;
          buildTracksSnapshot();
          doSeek(swPos);
          dropUntilMs = swPos;
          demuxEof = false;
        } else {
          KD_LOGW("switch audio track failed (stream %d), keeping stream %d", wantAudio, oldAudio);
          if (oldAudio >= 0) { openAudioStream(oldAudio); }
        }
        continue;
      }
      if (wantSub != -2) {
        KD_LOGI("switch subtitle track -> %d", wantSub);
        if (wantSub >= 0) {
          if (!openSubtitleStream(wantSub)) { KD_LOGW("switch subtitle failed (stream %d)", wantSub); }
        } else {
          openSubtitleStream(-1);
        }
        {
          std::lock_guard<std::mutex> lk(m_);
          subCues_.clear();
          subtitleText_.clear();
        }
        buildTracksSnapshot();
      }
      if (demuxEof) {
        if (hwActive_) {
          // hardware video: pumpHwVideo() handles the EOS buffer and remaining output frames
          if (hwEosDrained_) { finishHwVideo(); }
          {
            std::unique_lock<std::mutex> lk(m_);
            if (abort_) { break; }
            if (seekRequested_) { continue; }
            if (hwEosDrained_ && !hasAudio_ && state_ == ST_PLAYING && !paused_ && durationMs_ > 0 &&
                currentPositionLocked() >= durationMs_ - 40.0) {
              state_ = ST_COMPLETED;
              pausedPosMs_ = durationMs_;
              KD_LOGI("hw video played to end -> completed");
              cv_.notify_all();
            }
          }
          usleep(5000);
          continue;
        }
        if (!hwActive_ && !vq_.empty()) {
          // Drain the decode-ahead queue at their own presentation times before checking EOS.
          pumpVideoFrames(true);
          if (!vq_.empty()) { continue; }
        }
        std::unique_lock<std::mutex> lk(m_);
        if (abort_) { break; }
        if (seekRequested_) { continue; }
        if (!hasAudio_ && state_ == ST_PLAYING && !paused_ && durationMs_ > 0 &&
            currentPositionLocked() >= durationMs_ - 20.0) {
          state_ = ST_COMPLETED;
          pausedPosMs_ = durationMs_;
          KD_LOGI("video played to end -> completed");
          cv_.notify_all();
        }
        cv_.wait_for(lk, std::chrono::milliseconds(12));
        continue;
      }
      if (hwActive_ && hwShouldThrottleRead()) {
        usleep(4000);
        continue;
      }
      av_packet_unref(pkt_);
      int r = av_read_frame(fmt_, pkt_);
      if (r < 0) {
        if (r == AVERROR(EAGAIN)) {
          usleep(4000);
          continue;
        }
        // EOF: flush the audio decoder; hardware video finishes through pumpHwVideo()
        dropUntilMs = 0;
        if (hasAudio_) { flushAudioDecoder(); }
        if (hwActive_) {
          hwDemuxDone_ = true;
          demuxEof = true;
          KD_LOGI("demux EOF reached (hw video, r=%d)", r);
          pumpHwVideo();
          continue;
        }
        if (hasVideo_) { flushVideoDecoder(); }
        {
          std::lock_guard<std::mutex> lk(m_);
          audioEof_ = true;
          cv_.notify_all();
        }
        demuxEof = true;
        KD_LOGI("demux EOF reached (r=%d)", r);
        continue;
      }
      if (pkt_->stream_index == videoIndex_) {
        if (hwActive_) {
          enqueueHwVideoPacket(pkt_);
          pumpHwVideo();
        } else if (vctx_ != nullptr) {
          decodeVideoPacket(pkt_, dropUntilMs);
        }
      } else if (pkt_->stream_index == audioIndex_ && actx_ != nullptr) {
        decodeAudioPacket(pkt_, dropUntilMs);
      } else if (pkt_->stream_index == subIndex_ && (subCtx_ != nullptr || subRaw_)) {
        decodeSubtitlePacket(pkt_);
      }
      av_packet_unref(pkt_);
      {
        std::lock_guard<std::mutex> lk(m_);
        updateSubtitleLocked();
      }
      if (hwActive_) { pumpHwVideo(); }
    }
    clearVideoQueue();
    KD_LOGI("worker loop exit (abort=%d)", (int)abort_);
  }

  // ---------------- teardown (after worker joined)
  void cleanup() {
    stopRenderThread();
    destroyHwDecoder();
    if (renderer_ != nullptr) {
      OH_AudioRenderer_Stop(renderer_);
      OH_AudioRenderer_Release(renderer_);
      renderer_ = nullptr;
    }
    if (builder_ != nullptr) {
      OH_AudioStreamBuilder_Destroy(builder_);
      builder_ = nullptr;
    }
    if (win_ != nullptr) {
      OH_NativeWindow_DestroyNativeWindow(win_);
      win_ = nullptr;
    }
    releaseWinMaps();
    clearVideoQueue();
    if (swsf_ != nullptr) { sws_free_context(&swsf_); }
    if (swsDst_ != nullptr) { av_frame_free(&swsDst_); }
    if (sws_ != nullptr) { sws_freeContext(sws_); sws_ = nullptr; }
    if (swr_ != nullptr) { swr_free(&swr_); }
    if (vctx_ != nullptr) { avcodec_free_context(&vctx_); }
    nvActive_ = false;
    if (nvSwFrame_ != nullptr) { av_frame_free(&nvSwFrame_); }
    if (nvHwDev_ != nullptr) { av_buffer_unref(&nvHwDev_); }
    if (actx_ != nullptr) { avcodec_free_context(&actx_); }
    if (subCtx_ != nullptr) { avcodec_free_context(&subCtx_); subCtx_ = nullptr; }
    subRaw_ = false;
    if (vframe_ != nullptr) { av_frame_free(&vframe_); }
    if (aframe_ != nullptr) { av_frame_free(&aframe_); }
    if (pkt_ != nullptr) { av_packet_free(&pkt_); }
    if (avio_ != nullptr) {
      if (avio_->buffer != nullptr) { av_free(avio_->buffer); }
      avio_context_free(&avio_);
    }
    if (fmt_ != nullptr) { avformat_close_input(&fmt_); }
    if (cacheAvio_ != nullptr) {
      if (cacheAvio_->buffer != nullptr) { av_free(cacheAvio_->buffer); cacheAvio_->buffer = nullptr; }
      avio_context_free(&cacheAvio_);
    }
    cache_.close();
    if (fd_ >= 0) { close(fd_); fd_ = -1; }
    rgba_.clear();
    scaled_.clear();
  }
};

// ------------------------------------------------------------------ NAPI glue

static std::mutex g_mu;
static std::map<int32_t, Player*> g_players;
static int32_t g_nextHandle = 1;

static Player* findPlayer(int32_t h) {
  std::lock_guard<std::mutex> lk(g_mu);
  auto it = g_players.find(h);
  return it == g_players.end() ? nullptr : it->second;
}

static int32_t argInt(napi_env env, napi_value v) {
  int32_t x = 0;
  napi_get_value_int32(env, v, &x);
  return x;
}

static double argDouble(napi_env env, napi_value v) {
  double x = 0;
  napi_get_value_double(env, v, &x);
  return x;
}

static bool argBool(napi_env env, napi_value v) {
  bool b = false;
  napi_get_value_bool(env, v, &b);
  return b;
}

static std::string argStr(napi_env env, napi_value v) {
  size_t len = 0;
  if (napi_get_value_string_utf8(env, v, nullptr, 0, &len) != napi_ok) { return std::string(); }
  std::string s(len, '\0');
  size_t copied = 0;
  napi_get_value_string_utf8(env, v, &s[0], len + 1, &copied);
  return s;
}

static napi_value retInt(napi_env env, int32_t v) {
  napi_value out = nullptr;
  napi_create_int32(env, v, &out);
  return out;
}

static napi_value retDouble(napi_env env, double v) {
  napi_value out = nullptr;
  napi_create_double(env, v, &out);
  return out;
}

static napi_value retStr(napi_env env, const std::string& s) {
  napi_value out = nullptr;
  napi_create_string_utf8(env, s.c_str(), s.size(), &out);
  return out;
}

static napi_value retUndef(napi_env env) {
  napi_value out = nullptr;
  napi_get_undefined(env, &out);
  return out;
}

static napi_value JsCreate(napi_env env, napi_callback_info info) {
  (void)info;
  Player* p = new Player();
  int32_t h = 0;
  {
    std::lock_guard<std::mutex> lk(g_mu);
    h = g_nextHandle++;
    g_players[h] = p;
  }
  return retInt(env, h);
}

static napi_value JsRelease(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 1) { return retUndef(env); }
  int32_t h = argInt(env, argv[0]);
  Player* p = nullptr;
  {
    std::lock_guard<std::mutex> lk(g_mu);
    auto it = g_players.find(h);
    if (it != g_players.end()) {
      p = it->second;
      g_players.erase(it);
    }
  }
  if (p != nullptr) {
    p->stopAndCleanup();
    delete p;
  }
  return retUndef(env);
}

static napi_value JsSetSurface(napi_env env, napi_callback_info info) {
  size_t argc = 4;
  napi_value argv[4] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) { return retUndef(env); }
  Player* p = findPlayer(argInt(env, argv[0]));
  if (p == nullptr) { return retUndef(env); }
  std::string sid = argStr(env, argv[1]);
  int32_t w = argc >= 3 ? argInt(env, argv[2]) : 0;
  int32_t h = argc >= 4 ? argInt(env, argv[3]) : 0;
  p->setSurface(sid, w, h);
  return retUndef(env);
}

static napi_value JsOpenFd(napi_env env, napi_callback_info info) {
  size_t argc = 5;
  napi_value argv[5] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) { return retInt(env, -1); }
  Player* p = findPlayer(argInt(env, argv[0]));
  if (p == nullptr) { return retInt(env, -1); }
  int32_t fd = argInt(env, argv[1]);
  double startMs = argc >= 3 ? argDouble(env, argv[2]) : 0;
  bool audioOnly = argc >= 4 ? argBool(env, argv[3]) : false;
  bool disableHw = argc >= 5 ? argBool(env, argv[4]) : false;
  return retInt(env, p->openFd(fd, startMs, audioOnly, disableHw));
}

static napi_value JsOpenUrl(napi_env env, napi_callback_info info) {
  size_t argc = 10;
  napi_value argv[10] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) { return retInt(env, -1); }
  Player* p = findPlayer(argInt(env, argv[0]));
  if (p == nullptr) { return retInt(env, -1); }
  std::string url = argStr(env, argv[1]);
  std::string headers = argc >= 3 ? argStr(env, argv[2]) : std::string();
  double startMs = argc >= 4 ? argDouble(env, argv[3]) : 0;
  bool audioOnly = argc >= 5 ? argBool(env, argv[4]) : false;
  bool disableHw = argc >= 6 ? argBool(env, argv[5]) : false;
  int cacheMode = argc >= 7 ? argInt(env, argv[6]) : 0;
  std::string cacheDir = argc >= 8 ? argStr(env, argv[7]) : std::string();
  int cacheLimitMB = argc >= 9 ? argInt(env, argv[8]) : 1024;
  std::string cacheFile = argc >= 10 ? argStr(env, argv[9]) : std::string();
  return retInt(env, p->openUrl(url, headers, startMs, audioOnly, disableHw, cacheMode, cacheDir, cacheLimitMB, cacheFile));
}

static napi_value JsPlay(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->play(); }
  }
  return retUndef(env);
}

static napi_value JsPause(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 1) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->pause(); }
  }
  return retUndef(env);
}

static napi_value JsSeek(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 2) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->seek(argDouble(env, argv[1])); }
  }
  return retUndef(env);
}

static napi_value JsSetVolume(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 2) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->setVolume(argDouble(env, argv[1])); }
  }
  return retUndef(env);
}

static napi_value JsSetEq(napi_env env, napi_callback_info info) {
  size_t argc = 7;
  napi_value argv[7] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 7) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) {
      p->setEq(argDouble(env, argv[1]), argDouble(env, argv[2]), argDouble(env, argv[3]),
        argDouble(env, argv[4]), argDouble(env, argv[5]), argDouble(env, argv[6]));
    }
  }
  return retUndef(env);
}

static napi_value JsSetAspect(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 2) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->setAspect(argStr(env, argv[1])); }
  }
  return retUndef(env);
}

static napi_value JsGetDecoderInfo(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getDecoderInfo() : std::string());
}

static napi_value JsSetSurfaceScaling(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc < 2) { return retInt(env, -1); }
  return retInt(env, setSurfaceScalingMode(argStr(env, argv[0]), argStr(env, argv[1])));
}

static napi_value JsHwProbe(napi_env env, napi_callback_info info) {
  (void)info;
  return retStr(env, probeHwDecodersText());
}

#define GETTER_INT(name, method) \
  static napi_value name(napi_env env, napi_callback_info info) { \
    size_t argc = 1; napi_value argv[1] = { nullptr }; \
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr); \
    Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr; \
    return retInt(env, p != nullptr ? p->method() : 0); \
  }

#define GETTER_DOUBLE(name, method) \
  static napi_value name(napi_env env, napi_callback_info info) { \
    size_t argc = 1; napi_value argv[1] = { nullptr }; \
    napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr); \
    Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr; \
    return retDouble(env, p != nullptr ? p->method() : 0.0); \
  }

GETTER_INT(JsGetState, getState)
GETTER_DOUBLE(JsGetPosition, getPosition)
GETTER_DOUBLE(JsGetDuration, getDuration)
GETTER_INT(JsGetVideoW, getVideoW)
GETTER_INT(JsGetVideoH, getVideoH)
GETTER_INT(JsGetErrCode, getErrCode)
GETTER_DOUBLE(JsGetBuffering, getBuffering)

static napi_value JsGetErrMsg(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getErrMsg() : std::string());
}

static napi_value JsGetInfo(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getInfo() : std::string());
}

static napi_value JsGetRenderStats(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getRenderStats() : std::string());
}

static napi_value JsGetTracks(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getTracks() : std::string());
}

static napi_value JsGetSubtitleText(napi_env env, napi_callback_info info) {
  size_t argc = 1;
  napi_value argv[1] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  Player* p = argc >= 1 ? findPlayer(argInt(env, argv[0])) : nullptr;
  return retStr(env, p != nullptr ? p->getSubtitleText() : std::string());
}

static napi_value JsSelectAudio(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 2) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->requestAudioTrack(argInt(env, argv[1])); }
  }
  return retUndef(env);
}

static napi_value JsSelectSubtitle(napi_env env, napi_callback_info info) {
  size_t argc = 2;
  napi_value argv[2] = { nullptr };
  napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
  if (argc >= 2) {
    Player* p = findPlayer(argInt(env, argv[0]));
    if (p != nullptr) { p->requestSubtitleTrack(argInt(env, argv[1])); }
  }
  return retUndef(env);
}

static napi_value JsVersion(napi_env env, napi_callback_info info) {
  (void)info;
  return retStr(env, std::string("kgd-napi-ffmpeg/2.4.0 (FFmpeg 9.0.3 + dav1d + stream cache + fast render + music cache + tracks)"));
}

// Drains the native log ring buffer (newline separated) so the ArkTS side can mirror the
// native decoder / surface / buffer diagnostics into the exported in-app log.
static napi_value JsDrainLogs(napi_env env, napi_callback_info info) {
  (void)info;
  return retStr(env, kdDrainLogs());
}

static napi_value Init(napi_env env, napi_value exports) {
  napi_property_descriptor desc[] = {
    { "create", nullptr, JsCreate, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "release", nullptr, JsRelease, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setSurface", nullptr, JsSetSurface, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "openFd", nullptr, JsOpenFd, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "openUrl", nullptr, JsOpenUrl, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "play", nullptr, JsPlay, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "pause", nullptr, JsPause, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "seek", nullptr, JsSeek, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setVolume", nullptr, JsSetVolume, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setEq", nullptr, JsSetEq, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setAspect", nullptr, JsSetAspect, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "setSurfaceScaling", nullptr, JsSetSurfaceScaling, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getDecoderInfo", nullptr, JsGetDecoderInfo, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "hwProbe", nullptr, JsHwProbe, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getState", nullptr, JsGetState, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getPosition", nullptr, JsGetPosition, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getDuration", nullptr, JsGetDuration, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getVideoW", nullptr, JsGetVideoW, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getVideoH", nullptr, JsGetVideoH, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getErrCode", nullptr, JsGetErrCode, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getErrMsg", nullptr, JsGetErrMsg, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getBuffering", nullptr, JsGetBuffering, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getInfo", nullptr, JsGetInfo, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getRenderStats", nullptr, JsGetRenderStats, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "drainLogs", nullptr, JsDrainLogs, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getTracks", nullptr, JsGetTracks, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "getSubtitleText", nullptr, JsGetSubtitleText, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "selectAudio", nullptr, JsSelectAudio, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "selectSubtitle", nullptr, JsSelectSubtitle, nullptr, nullptr, nullptr, napi_default, nullptr },
    { "version", nullptr, JsVersion, nullptr, nullptr, nullptr, napi_default, nullptr },
  };
  napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
  return exports;
}

static napi_module g_module = {
  1,              // nm_version
  0,              // nm_flags
  nullptr,        // nm_filename
  Init,           // nm_register_func
  "kgdplayer_native", // nm_modname
  nullptr,        // nm_priv
  { 0 },          // reserved
};

extern "C" __attribute__((constructor)) void RegisterKgdPlayerNative(void) {
  napi_module_register(&g_module);
}

// Video quality presets for server-side transcode (Emby / Jellyfin family, Plex, fnOS).
//
// When the local hardware decoder is unavailable (or cannot decode the direct stream), the
// player falls back to the server transcode path: the server converts the item to H.264 /
// AAC (using its own hardware encoder when enabled, e.g. NVENC / QSV / VAAPI / AMF) and
// streams HLS. The preset chosen here limits the resolution and bitrate requested from the
// server, so "auto" keeps the source resolution while 2160p..360p cap the output.
//
// v2.7: added the Emby Web (browser) quality ladder — 4K - 200 Mbps … 4K - 40 Mbps and
// 1080p - 60 Mbps … 1080p - 5 Mbps — so the interface offers the same resolution / bitrate
// choices as the browser player's "质量" menu. The panel only lists presets that make sense
// for the current source resolution (see videoQualityMenuIds).
//
// Pure ArkTS: no platform imports so it can be compiled by tsc and tested in Node.

export class VideoQualities {
  static readonly AUTO: string = 'auto';
  static readonly Q2160: string = '2160p';
  static readonly Q1080: string = '1080p';
  static readonly Q720: string = '720p';
  static readonly Q480: string = '480p';
  static readonly Q360: string = '360p';
}

// Emby Web bitrate ladder (in Mbps). Kept as explicit arrays (no index signatures).
export const UHD_BITRATES_MBPS: number[] = [200, 160, 140, 120, 100, 80, 60, 40];
export const FHD_BITRATES_MBPS: number[] = [60, 50, 40, 30, 25, 20, 15, 12, 10, 8, 6, 5];

function buildVideoQualityIds(): string[] {
  const out: string[] = [
    VideoQualities.AUTO, VideoQualities.Q2160, VideoQualities.Q1080, VideoQualities.Q720,
    VideoQualities.Q480, VideoQualities.Q360
  ];
  for (let i = 0; i < UHD_BITRATES_MBPS.length; i++) {
    out.push(VideoQualities.Q2160 + '-' + UHD_BITRATES_MBPS[i]);
  }
  for (let i = 0; i < FHD_BITRATES_MBPS.length; i++) {
    out.push(VideoQualities.Q1080 + '-' + FHD_BITRATES_MBPS[i]);
  }
  return out;
}

export const VIDEO_QUALITY_IDS: string[] = buildVideoQualityIds();

// v2.1: online video quality defaults to "auto" (follow the source, server decides bitrate).
export const DEFAULT_VIDEO_QUALITY: string = VideoQualities.AUTO;

export interface VideoQualityInfo {
  id: string;
  label: string;
  detail: string;
  // 0 means "no explicit cap" (server / source decides).
  maxWidth: number;
  maxHeight: number;
  // Video bitrate in bit/s (0 = server decides).
  videoBitrate: number;
  // Upper bound of the whole stream in bit/s.
  maxStreamingBitrate: number;
}

function bitrateValue(id: string, prefix: string): number {
  if (!id.startsWith(prefix)) { return 0; }
  const n: number = parseInt(id.substring(prefix.length), 10);
  return isNaN(n) || n <= 0 ? 0 : n;
}

function bitratePresetInfo(id: string): VideoQualityInfo | null {
  const uhd: number = bitrateValue(id, '2160p-');
  if (uhd > 0) {
    const info: VideoQualityInfo = {
      id: id, label: '4K - ' + uhd + ' Mbps', detail: '3840×2160 · 最高 ' + uhd + ' Mbps',
      maxWidth: 3840, maxHeight: 2160, videoBitrate: uhd * 1000000, maxStreamingBitrate: uhd * 1000000
    };
    return info;
  }
  const fhd: number = bitrateValue(id, '1080p-');
  if (fhd > 0) {
    const info: VideoQualityInfo = {
      id: id, label: '1080p - ' + fhd + ' Mbps', detail: '1920×1080 · 最高 ' + fhd + ' Mbps',
      maxWidth: 1920, maxHeight: 1080, videoBitrate: fhd * 1000000, maxStreamingBitrate: fhd * 1000000
    };
    return info;
  }
  return null;
}

// Kept as an explicit lookup function so no index-signature object type is needed.
export function videoQualityInfo(id: string): VideoQualityInfo {
  if (id === VideoQualities.Q2160) {
    return {
      id: VideoQualities.Q2160, label: '2160P', detail: '3840×2160 · 20 Mbps',
      maxWidth: 3840, maxHeight: 2160, videoBitrate: 20000000, maxStreamingBitrate: 25000000
    };
  }
  if (id === VideoQualities.Q1080) {
    return {
      id: VideoQualities.Q1080, label: '1080P', detail: '1920×1080 · 12 Mbps',
      maxWidth: 1920, maxHeight: 1080, videoBitrate: 12000000, maxStreamingBitrate: 16000000
    };
  }
  if (id === VideoQualities.Q720) {
    return {
      id: VideoQualities.Q720, label: '720P', detail: '1280×720 · 6 Mbps',
      maxWidth: 1280, maxHeight: 720, videoBitrate: 6000000, maxStreamingBitrate: 8000000
    };
  }
  if (id === VideoQualities.Q480) {
    return {
      id: VideoQualities.Q480, label: '480P', detail: '854×480 · 2.5 Mbps',
      maxWidth: 854, maxHeight: 480, videoBitrate: 2500000, maxStreamingBitrate: 4000000
    };
  }
  if (id === VideoQualities.Q360) {
    return {
      id: VideoQualities.Q360, label: '360P', detail: '640×360 · 1.2 Mbps',
      maxWidth: 640, maxHeight: 360, videoBitrate: 1200000, maxStreamingBitrate: 2000000
    };
  }
  const ladder: VideoQualityInfo | null = bitratePresetInfo(id);
  if (ladder !== null) { return ladder; }
  return {
    id: VideoQualities.AUTO, label: '自动', detail: '跟随片源 · 服务端决定码率',
    maxWidth: 0, maxHeight: 0, videoBitrate: 0, maxStreamingBitrate: 16000000
  };
}

// Unknown / missing values fall back to the "auto" default (follow the source).
export function normalizeVideoQuality(value: string | undefined): string {
  if (value === undefined) { return DEFAULT_VIDEO_QUALITY; }
  for (let i = 0; i < VIDEO_QUALITY_IDS.length; i++) {
    if (VIDEO_QUALITY_IDS[i] === value) { return value; }
  }
  return DEFAULT_VIDEO_QUALITY;
}

export function videoQualityLabel(id: string): string {
  return videoQualityInfo(normalizeVideoQuality(id)).label;
}

export function videoQualityDetail(id: string): string {
  return videoQualityInfo(normalizeVideoQuality(id)).detail;
}

export function nextVideoQuality(id: string): string {
  const cur: string = normalizeVideoQuality(id);
  for (let i = 0; i < VIDEO_QUALITY_IDS.length; i++) {
    if (VIDEO_QUALITY_IDS[i] === cur) {
      return VIDEO_QUALITY_IDS[(i + 1) % VIDEO_QUALITY_IDS.length];
    }
  }
  return DEFAULT_VIDEO_QUALITY;
}

// Order of presets shown in the player's quality panel, mirroring the Emby Web "质量" list
// for the current source resolution:
//   - 4K source:    auto + 4K bitrate ladder + 1080p bitrate ladder + 720P/480P/360P
//   - 1080p source: auto + 1080p bitrate ladder + 720P/480P/360P
//   - smaller:      auto + 720P/480P/360P
// A legacy / currently selected preset that is not part of the list is appended so the
// active choice stays visible and selectable.
export function videoQualityMenuIds(sourceHeight: number, current: string): string[] {
  const out: string[] = [VideoQualities.AUTO];
  const h: number = sourceHeight > 0 ? sourceHeight : 1080;
  if (h >= 1500) {
    for (let i = 0; i < UHD_BITRATES_MBPS.length; i++) {
      out.push(VideoQualities.Q2160 + '-' + UHD_BITRATES_MBPS[i]);
    }
  }
  if (h >= 900) {
    for (let i = 0; i < FHD_BITRATES_MBPS.length; i++) {
      out.push(VideoQualities.Q1080 + '-' + FHD_BITRATES_MBPS[i]);
    }
  }
  out.push(VideoQualities.Q720, VideoQualities.Q480, VideoQualities.Q360);
  const cur: string = normalizeVideoQuality(current);
  if (out.indexOf(cur) < 0) { out.push(cur); }
  return out;
}

// Emby / Jellyfin transcode query parameters for a preset. "auto" only bounds the overall
// bitrate; every other preset caps resolution and video bitrate explicitly.
export function embyQualityParams(id: string): Record<string, string> {
  const q: VideoQualityInfo = videoQualityInfo(normalizeVideoQuality(id));
  const out: Record<string, string> = {};
  if (q.maxWidth > 0 && q.maxHeight > 0) {
    out['MaxWidth'] = '' + q.maxWidth;
    out['MaxHeight'] = '' + q.maxHeight;
  }
  if (q.videoBitrate > 0) {
    out['VideoBitRate'] = '' + q.videoBitrate;
  }
  out['MaxStreamingBitrate'] = '' + q.maxStreamingBitrate;
  return out;
}

// Plex universal transcoder parameters for a preset. Plex expects maxVideoBitrate in kbps
// and videoResolution as WIDTHxHEIGHT (both omitted for "auto" resolution).
export function plexQualityParams(id: string): Record<string, string> {
  const q: VideoQualityInfo = videoQualityInfo(normalizeVideoQuality(id));
  const out: Record<string, string> = {};
  out['maxVideoBitrate'] = '' + Math.round(q.maxStreamingBitrate / 1000);
  if (q.maxWidth > 0 && q.maxHeight > 0) {
    out['videoResolution'] = q.maxWidth + 'x' + q.maxHeight;
  }
  return out;
}

// Active preset used by the media clients when they build a transcode URL. The page keeps
// it in sync with the persisted setting before resolving a playback descriptor.
let activeQuality: string = DEFAULT_VIDEO_QUALITY;

export function setActiveVideoQuality(id: string): void {
  activeQuality = normalizeVideoQuality(id);
}

export function activeVideoQuality(): string {
  return activeQuality;
}

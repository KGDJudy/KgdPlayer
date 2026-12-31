// Video aspect / scaling modes shared by the player UI, the persisted settings and the native
// renderer (FFmpeg RGBA path + AVCodec hardware decoder Surface scaling mode).
//
// Default is "original": keep the video's own aspect ratio and show the whole picture, with
// black bars where the window is wider / taller than the video (原始等比例).
//
//   original   原始等比例（默认）— contain: keep aspect ratio, full frame visible, letterbox
//   fill       铺满              — cover: keep aspect ratio, scale up until the viewport is
//                                   filled and centre-crop the overflow (no black bars)
//   tile       平铺              — 1:1 pixels: no scaling, centred; overflow is cropped and a
//                                   smaller video leaves black around it
//   stretch    拉伸              — ignore the aspect ratio, stretch to the viewport (may distort)
//
// Pure ArkTS: no platform imports so it can be compiled by tsc and tested in Node.

export class VideoAspects {
  static readonly ORIGINAL: string = 'original';
  static readonly FILL: string = 'fill';
  static readonly TILE: string = 'tile';
  static readonly STRETCH: string = 'stretch';
}

// Display order: default first, then the alternatives.
export const VIDEO_ASPECT_IDS: string[] = [
  VideoAspects.ORIGINAL, VideoAspects.FILL, VideoAspects.TILE, VideoAspects.STRETCH
];

export const DEFAULT_VIDEO_ASPECT: string = VideoAspects.ORIGINAL;

export interface VideoAspectInfo {
  id: string;
  label: string;
  shortLabel: string;
  detail: string;
}

// Lookup function instead of an index signature (keeps the module simple for ArkTS / tsc).
export function videoAspectInfo(id: string): VideoAspectInfo {
  if (id === VideoAspects.FILL) {
    return {
      id: VideoAspects.FILL, label: '铺满', shortLabel: '铺满',
      detail: '保持原有比例等比放大铺满窗口，超出部分居中裁掉，不留黑边'
    };
  }
  if (id === VideoAspects.TILE) {
    return {
      id: VideoAspects.TILE, label: '平铺', shortLabel: '平铺',
      detail: '不缩放，按视频原始像素 1:1 居中显示，超出窗口的部分被裁掉'
    };
  }
  if (id === VideoAspects.STRETCH) {
    return {
      id: VideoAspects.STRETCH, label: '拉伸', shortLabel: '拉伸',
      detail: '不保持比例，直接拉伸填满窗口，画面可能变形'
    };
  }
  return {
    id: VideoAspects.ORIGINAL, label: '原始等比例', shortLabel: '原始',
    detail: '保持视频原本画面比例完整显示，比例不一致时用黑边补齐（默认）'
  };
}

// Unknown / missing values (including settings saved by older versions) load as the default.
export function normalizeVideoAspect(value: string | undefined): string {
  if (value === undefined) { return DEFAULT_VIDEO_ASPECT; }
  for (let i = 0; i < VIDEO_ASPECT_IDS.length; i++) {
    if (VIDEO_ASPECT_IDS[i] === value) { return value; }
  }
  return DEFAULT_VIDEO_ASPECT;
}

export function videoAspectLabel(id: string): string {
  return videoAspectInfo(normalizeVideoAspect(id)).label;
}

export function videoAspectShortLabel(id: string): string {
  return videoAspectInfo(normalizeVideoAspect(id)).shortLabel;
}

export function videoAspectDetail(id: string): string {
  return videoAspectInfo(normalizeVideoAspect(id)).detail;
}

export function nextVideoAspect(id: string): string {
  const cur: string = normalizeVideoAspect(id);
  for (let i = 0; i < VIDEO_ASPECT_IDS.length; i++) {
    if (VIDEO_ASPECT_IDS[i] === cur) {
      return VIDEO_ASPECT_IDS[(i + 1) % VIDEO_ASPECT_IDS.length];
    }
  }
  return DEFAULT_VIDEO_ASPECT;
}

// Geometry result for a given viewport (XComponent px) and video size.
// scaledW/scaledH is the full frame after scaling; x/y is the top-left corner of the scaled
// frame relative to the viewport (negative when the frame overflows and is cropped).
// Mirrors aspectLayoutFor() in entry/src/main/cpp/kgd_player_native.cpp.
export interface AspectLayout {
  mode: string;
  scaledW: number;
  scaledH: number;
  x: number;
  y: number;
}

function roundHalfUp(v: number): number {
  // std::lround rounds halves away from zero; values here are positive.
  return Math.floor(v + 0.5);
}

export function computeAspectLayout(mode: string, viewportW: number, viewportH: number,
  videoW: number, videoH: number): AspectLayout {
  const m: string = normalizeVideoAspect(mode);
  if (viewportW <= 0 || viewportH <= 0 || videoW <= 0 || videoH <= 0) {
    const sw: number = videoW > 0 ? videoW : (viewportW > 0 ? viewportW : 0);
    const sh: number = videoH > 0 ? videoH : (viewportH > 0 ? viewportH : 0);
    return { mode: m, scaledW: sw, scaledH: sh, x: 0, y: 0 };
  }
  if (m === VideoAspects.STRETCH) {
    return { mode: m, scaledW: viewportW, scaledH: viewportH, x: 0, y: 0 };
  }
  if (m === VideoAspects.TILE) {
    const x: number = Math.trunc((viewportW - videoW) / 2);
    const y: number = Math.trunc((viewportH - videoH) / 2);
    return { mode: m, scaledW: videoW, scaledH: videoH, x: x, y: y };
  }
  const sx: number = viewportW / videoW;
  const sy: number = viewportH / videoH;
  const s: number = m === VideoAspects.FILL ? (sx > sy ? sx : sy) : (sx < sy ? sx : sy);
  let w: number = roundHalfUp(videoW * s);
  let h: number = roundHalfUp(videoH * s);
  if (w < 1) { w = 1; }
  if (h < 1) { h = 1; }
  if (m === VideoAspects.ORIGINAL) {
    if (w > viewportW) { w = viewportW; }
    if (h > viewportH) { h = viewportH; }
  }
  const x: number = Math.trunc((viewportW - w) / 2);
  const y: number = Math.trunc((viewportH - h) / 2);
  return { mode: m, scaledW: w, scaledH: h, x: x, y: y };
}

// Decoder-engine selection shared by settings, the playback engine and the diagnostic panel.
//
//   auto    自动（按流选择）— in-app AVCodec / FFmpeg decode first for every stream (direct,
//                              local and server-transcoded HLS); system AVPlayer only as fallback.
//   system  系统解码器优先    — try system AVPlayer first, fall back to in-app decode.
//   soft    应用内软解优先    — skip system AVCodec probing (avoids repeated Start failures on
//                              x86_64 desktops without working hardware codecs), then AVPlayer.
//
// Pure ArkTS: no platform imports so it can be compiled by tsc and tested in Node.

export class DecodeModes {
  static readonly AUTO: string = 'auto';
  static readonly SYSTEM: string = 'system';
  static readonly SOFT: string = 'soft';
}

export const DECODE_MODE_IDS: string[] = [
  DecodeModes.AUTO, DecodeModes.SYSTEM, DecodeModes.SOFT
];

export const DEFAULT_DECODE_MODE: string = DecodeModes.AUTO;

export interface DecodeModeInfo {
  id: string;
  label: string;
  shortLabel: string;
  detail: string;
}

export function decodeModeInfo(id: string): DecodeModeInfo {
  if (id === DecodeModes.SYSTEM) {
    return {
      id: DecodeModes.SYSTEM,
      label: '系统解码器优先',
      shortLabel: '系统优先',
      detail: '先用系统 AVPlayer 解码（服务端转码 HLS 推荐，避免客户端重复软解）；失败后再用应用内解码'
    };
  }
  if (id === DecodeModes.SOFT) {
    return {
      id: DecodeModes.SOFT,
      label: '应用内软解优先',
      shortLabel: '仅软解',
      detail: '跳过 NVDEC 与系统硬解探测，直接用内置 FFmpeg 软解；适合无可用硬件解码器的 x86 桌面，启动更快'
    };
  }
  return {
    id: DecodeModes.AUTO,
      label: '自动（按流选择）',
      shortLabel: '自动',
      detail: '始终优先应用内解码，按本机能力自动选择硬解（NVDEC / 系统 AVCodec），本机不支持或失败时回退 FFmpeg 软解；服务端转码流交给应用内解码播放，系统 AVPlayer 仅在应用内解码失败时兜底'
  };
}

export function normalizeDecodeMode(value: string | undefined): string {
  if (value === undefined) { return DEFAULT_DECODE_MODE; }
  for (let i = 0; i < DECODE_MODE_IDS.length; i++) {
    if (DECODE_MODE_IDS[i] === value) { return value; }
  }
  return DEFAULT_DECODE_MODE;
}

export function decodeModeLabel(id: string): string {
  return decodeModeInfo(normalizeDecodeMode(id)).label;
}

export function decodeModeShortLabel(id: string): string {
  return decodeModeInfo(normalizeDecodeMode(id)).shortLabel;
}

export function decodeModeDetail(id: string): string {
  return decodeModeInfo(normalizeDecodeMode(id)).detail;
}

// True when the in-app native decode attempt should be skipped at the start of a request.
export function systemDecoderFirst(id: string): boolean {
  return normalizeDecodeMode(id) === DecodeModes.SYSTEM;
}

// True when the native module should not probe system AVCodec hardware decoders.
export function skipHardwareProbe(id: string): boolean {
  return normalizeDecodeMode(id) === DecodeModes.SOFT;
}

// Only the explicit "system" mode hands a request to system AVPlayer first. Auto mode keeps
// the in-app decoder first even for server-transcoded HLS: on KaihongOS the system AVPlayer
// cannot play these HLS streams (url mode errors out, media mode never reaches 'prepared'),
// so sending them to AVPlayer first only wasted 25+ seconds before the in-app fallback ran.
// isHls is kept in the signature because callers pass it for logging / future tuning.
export function preferSystemForRequest(id: string, isHls: boolean): boolean {
  void isHls;
  return normalizeDecodeMode(id) === DecodeModes.SYSTEM;
}

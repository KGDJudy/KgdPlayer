// Three-stage playback fallback policy: pure ArkTS/TS, shared by PlayerEngine consumers and
// Node unit tests.
//
//   Stage 1 DIRECT     : local hardware-first decoding (system AVPlayer decoder) playing the
//                        local file / remote direct stream.
//   Stage 2 SERVER     : server-side transcode or server-side hardware transcode / remux,
//                        delivered as H.264 / AAC HLS (Emby / Jellyfin / Plex).
//   Stage 3 LOCAL_SOFT : application-local software decoding. This build has no bundled
//                        software decoder (see LocalSoftDecoder), so the stage is evaluated,
//                        logged and reported honestly instead of being skipped silently.

export class FallbackStages {
  static readonly DIRECT: string = 'direct';
  static readonly SERVER: string = 'server';
  static readonly LOCAL_SOFT: string = 'local_soft';
}

export class FallbackTriggers {
  static readonly ENGINE_ERROR: string = 'engine_error';
  static readonly RESOLVE_ERROR: string = 'resolve_error';
}

export class FallbackActions {
  static readonly RETRY_SERVER: string = 'retry_server';
  static readonly RETRY_LOCAL_SOFT: string = 'retry_local_soft';
  static readonly GIVE_UP: string = 'give_up';
}

export interface FallbackInput {
  stage: string;
  trigger: string;
  errorCode: number;
  isAudio: boolean;
  isLocal: boolean;
  canTranscode: boolean;
  autoFallback: boolean;
  serverTried: boolean;
  localSoftTried: boolean;
  localSoftAvailable: boolean;
}

export interface FallbackDecision {
  action: string;
  nextStage: string;
  toast: string;
  log: string;
}

// Audio focus / audio output busy are device contention errors, not decode failures: retrying
// through the transcoder would not help, so they are excluded from the fallback chain.
export function isDecodeRelatedError(code: number): boolean {
  if (code === 5400107 || code === 5400108) { return false; }
  return true;
}

export function fallbackStageLabel(stage: string): string {
  if (stage === FallbackStages.SERVER) { return '服务端转码 / 硬解'; }
  if (stage === FallbackStages.LOCAL_SOFT) { return '本机软解'; }
  return '本地硬解 / 直连';
}

export function decideFallback(input: FallbackInput): FallbackDecision {
  if (!isDecodeRelatedError(input.errorCode)) {
    const refused: FallbackDecision = {
      action: FallbackActions.GIVE_UP,
      nextStage: input.stage,
      toast: '',
      log: '回退停止：错误码 ' + input.errorCode + ' 属于音频输出/焦点类问题，不属于解码失败，不触发转码回退'
    };
    return refused;
  }

  const canServer: boolean = !input.isAudio && !input.isLocal && input.canTranscode;

  if (input.stage === FallbackStages.DIRECT) {
    if (canServer && input.autoFallback && !input.serverTried) {
      const retryServer: FallbackDecision = {
        action: FallbackActions.RETRY_SERVER,
        nextStage: FallbackStages.SERVER,
        toast: input.trigger === FallbackTriggers.RESOLVE_ERROR ?
          '直连地址解析失败，正在自动尝试服务端转码 / 硬解' : '本地硬解不可用，正在切换服务端转码 / 硬解',
        log: '回退：本地硬解/直连 -> 服务端转码/硬解（原因 ' + input.trigger + '，错误码 ' + input.errorCode + '）'
      };
      return retryServer;
    }
  }

  if (input.stage !== FallbackStages.LOCAL_SOFT && !input.localSoftTried && input.localSoftAvailable) {
    const retrySoft: FallbackDecision = {
      action: FallbackActions.RETRY_LOCAL_SOFT,
      nextStage: FallbackStages.LOCAL_SOFT,
      toast: '服务端转码不可用，正在尝试本机软解',
      log: '回退：' + fallbackStageLabel(input.stage) + ' -> 本机软解（错误码 ' + input.errorCode + '）'
    };
    return retrySoft;
  }

  let why: string = '';
  if (canServer && input.autoFallback && !input.serverTried) {
    why = '服务端转码不可用';
  } else if (input.stage === FallbackStages.SERVER) {
    why = '服务端转码 / 硬解同样失败';
  } else if (canServer && !input.autoFallback) {
    why = '自动转码回退已在设置中关闭';
  } else if (!input.isAudio && !input.isLocal && !input.canTranscode) {
    why = '当前媒体源不提供转码';
  } else if (input.isLocal) {
    why = '本地文件无服务端转码可用';
  } else if (input.isAudio) {
    why = '音频无服务端转码可用';
  } else {
    why = '服务端转码不可用';
  }
  if (!input.localSoftAvailable) {
    why += '；本机软解不可用';
  }
  const giveUp: FallbackDecision = {
    action: FallbackActions.GIVE_UP,
    nextStage: input.stage,
    toast: '',
    log: '回退结束：' + why + '（错误码 ' + input.errorCode + '，触发 ' + input.trigger + '）'
  };
  return giveUp;
}

function chainSummary(input: FallbackInput): string {
  const direct: string = input.isLocal ? '本地硬解（系统解码器）' : '本地硬解 / 直连';
  let server: string = '';
  if (input.isAudio) {
    server = '音频无服务端转码';
  } else if (input.isLocal) {
    server = '本地文件无服务端转码';
  } else if (!input.canTranscode) {
    server = '当前媒体源不提供转码';
  } else if (input.serverTried) {
    server = '服务端转码 / 硬解（H.264/AAC）已尝试但失败';
  } else if (!input.autoFallback) {
    server = '服务端转码 / 硬解（自动回退已关闭，未尝试）';
  } else {
    server = '服务端转码 / 硬解（未尝试）';
  }
  let soft: string = '';
  if (input.localSoftTried) {
    soft = input.localSoftAvailable ? '本机软解已尝试但失败' : '本机软解不可用';
  } else if (input.localSoftAvailable) {
    soft = '本机软解（未尝试）';
  } else {
    soft = '本机软解不可用（应用内 FFmpeg 软解模块未加载）';
  }
  return '回退链：① ' + direct + '  →  ② ' + server + '  →  ③ ' + soft;
}

// Builds the final, user-facing failure text. It explains exactly which stages were tried and
// what can be done next, instead of a bare "无法播放".
export function buildPlaybackFailureMessage(input: FallbackInput, code: number, message: string): string {
  let head: string = message.length > 0 ? message : '播放失败';
  if (code !== 0) {
    head += '（错误码 ' + code + '）';
  }
  let hint: string = '';
  if (!isDecodeRelatedError(code)) {
    hint = '\n提示：音频输出被其他应用占用，或音频焦点被其他应用抢占。请关闭占用音频的应用或重新获得焦点后重试；该问题不属于解码失败，未触发转码回退。';
  } else if (input.isLocal) {
    hint = '\n该本地文件的封装或编码可能无法被应用内 FFmpeg 软解与系统 AVPlayer 解码器解码，可尝试转换为 H.264 + AAC 的 MP4 后重试。';
  } else if (input.isAudio) {
    hint = '\n应用内 FFmpeg 软解与系统解码器均未能播放该音频，可尝试其他编码版本或重新连接媒体源。';
  } else if (!input.canTranscode) {
    hint = '\n当前媒体源未提供转码回退，应用内 FFmpeg 软解与系统解码器均未能解码该格式，可改用 Emby / Jellyfin / Plex 等支持服务端转码的入口。';
  } else if (input.stage === FallbackStages.SERVER || input.serverTried) {
    hint = '\n服务端转码 / 硬解同样失败：请检查服务器转码器（如 ffmpeg 或服务端硬件转码）是否可用、该账号是否有转码权限，以及服务器与当前电脑的网络连接；也可在「设置 → 导出脱敏日志」导出日志进一步排查。';
  } else if (!input.autoFallback) {
    hint = '\n「直连失败时自动切换服务端转码 / 硬解」当前已关闭，可在设置中开启后重试，或点击「切换转码播放」。';
  } else {
    hint = '\n可点击「切换转码播放」由服务器实时转为 H.264 / AAC 的 HLS 流后重试。';
  }
  return head + '\n' + chainSummary(input) + hint;
}

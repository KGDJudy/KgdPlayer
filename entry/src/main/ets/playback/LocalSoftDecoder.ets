// Capability probe for the "本机软解" (application-local software decoding) stage.
// Pure ArkTS/TS: no platform imports so Node tests can verify the reported capability.
//
// v1.0.4 bundles an in-app FFmpeg software decoder (libkgdplayer_native.so). The main page
// registers a provider at startup via LocalSoftDecoder.register({ probe }) that reflects the
// real native-module availability (NativePlayer.nativePlayerAvailable / nativeLoadError).
// When the module failed to load the built-in default below reports `available = false`
// with the truthful reason instead of pretending that software decoding happened.

export interface LocalSoftProbe {
  available: boolean;
  decoder: string;
  reason: string;
}

export interface LocalSoftProvider {
  probe(): LocalSoftProbe;
}

const BUILTIN_UNAVAILABLE: LocalSoftProbe = {
  available: false,
  decoder: '',
  reason: '应用内 FFmpeg 软解模块未加载（libkgdplayer_native.so 不可用），系统 AVPlayer 也不提供软件解码开关'
};

export class LocalSoftDecoder {
  private static provider: LocalSoftProvider | null = null;

  static register(provider: LocalSoftProvider | null): void {
    LocalSoftDecoder.provider = provider;
  }

  static probe(): LocalSoftProbe {
    const p: LocalSoftProvider | null = LocalSoftDecoder.provider;
    if (p !== null) {
      try {
        const result: LocalSoftProbe = p.probe();
        if (result.available) {
          return result;
        }
      } catch (e) {
        // fall through to the built-in unavailable probe
      }
    }
    return BUILTIN_UNAVAILABLE;
  }

  static isAvailable(): boolean {
    return LocalSoftDecoder.probe().available;
  }

  static reason(): string {
    return LocalSoftDecoder.probe().reason;
  }
}

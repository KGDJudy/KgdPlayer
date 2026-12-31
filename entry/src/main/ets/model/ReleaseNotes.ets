// Version constants and release notes. Pure ArkTS/TS: shared by the app and Node tests.

export const APP_NAME: string = 'KgdPlayer';
export const APP_BUNDLE_NAME: string = 'com.kgd.kgdplayer';
export const APP_VERSION_NAME: string = '1.1';
export const APP_VERSION_CODE: string = '1001000';

export interface ReleaseNote {
  version: string;
  code: string;
  date: string;
  items: string[];
}

// Only the most recent release is kept (per product decision); older release history is removed.
export const RELEASE_NOTES: ReleaseNote[] = [
  {
    version: '1.1',
    code: '1001000',
    date: '2026-12-31',
    items: [
      '修复部分视频无法播放：重新交叉编译内置 FFmpeg 9.0.3 静态库，补全此前缺失的封装与解码器——新增 RealMedia（.rm / .rmvb）与 MPEG-PS（.mpg / .mpeg / .vob / .dat）解复用器，以及 RV10 / RV20 / RV30、RealAudio 1.0 / 2.0、Cook、SVQ1 / SVQ3、DV、H.261、MS Video1、GSM、Nellymoser、WMA Lossless / Voice、DSD、MPC、Cinepak 等解码器，并补充 .ape / .wv / .tta / .aiff / .dsf / .mpc 音乐格式支持。',
      '解码与播放路径保持不变：继续优先 NVDEC（NVIDIA CUDA）与系统 AVCodec 硬解，失败或不可用时回退 FFmpeg 软件解码；Emby / Jellyfin 原画直连、飞牛影视直连、双线程渲染管线与 4K HEVC 10-bit 重片源自适应极速缩放均与上一版一致，播放流畅度与性能不受影响。',
      '版本更新日志：v1.1（versionCode 1001000）为 1.0 的修复更新，更新日志只保留当前版本；应用包名 com.kgd.kgdplayer，Emby Version 与 Plex X-Plex-Version 均为 1.1，内置原生库 libkgdplayer_native.so（13,637,152 字节）。'
    ]
  }
];

export function currentReleaseNote(): ReleaseNote {
  return RELEASE_NOTES[0];
}

export function versionLabel(): string {
  return '版本 ' + APP_VERSION_NAME + '（' + APP_VERSION_CODE + '）';
}

export function shortVersionLabel(): string {
  return 'v' + APP_VERSION_NAME;
}

export function findReleaseNote(version: string): ReleaseNote | null {
  for (let i = 0; i < RELEASE_NOTES.length; i++) {
    if (RELEASE_NOTES[i].version === version) {
      return RELEASE_NOTES[i];
    }
  }
  return null;
}

'use strict';
// v1.1: rebuilt bundled FFmpeg 9.0.3 static libraries add RealMedia / MPEG-PS demuxers
// and the legacy decoders that were missing from the trimmed build.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = process.env.KGD_ROOT;

function read(relPath) {
  return fs.readFileSync(path.join(root, relPath), 'utf8');
}

test('1.1: bundled FFmpeg 9.0.3 static libs enable RealMedia / MPEG-PS demuxers and legacy decoders', () => {
  const fmt = fs.readFileSync(path.join(root, 'entry/src/main/cpp/third_party/ffmpeg/lib/libavformat.a')).toString('latin1');
  for (const sym of ['ff_rm_demuxer', 'ff_mpegps_demuxer', 'ff_vobsub_demuxer', 'ff_mpegvideo_demuxer',
    'ff_ape_demuxer', 'ff_wv_demuxer', 'ff_dsf_demuxer', 'ff_mpc_demuxer', 'ff_mpc8_demuxer',
    'ff_tta_demuxer', 'ff_aiff_demuxer']) {
    assert.ok(fmt.includes(sym), 'libavformat.a has ' + sym);
  }
  // Demuxers that were already supported must stay enabled.
  for (const sym of ['ff_mov_demuxer', 'ff_matroska_demuxer', 'ff_avi_demuxer', 'ff_mpegts_demuxer',
    'ff_flv_demuxer', 'ff_hls_demuxer', 'ff_asf_demuxer', 'ff_mp3_demuxer', 'ff_wav_demuxer']) {
    assert.ok(fmt.includes(sym), 'libavformat.a keeps ' + sym);
  }

  const codec = fs.readFileSync(path.join(root, 'entry/src/main/cpp/third_party/ffmpeg/lib/libavcodec.a')).toString('latin1');
  for (const sym of ['ff_rv10_decoder', 'ff_rv20_decoder', 'ff_rv30_decoder', 'ff_rv40_decoder',
    'ff_ra_144_decoder', 'ff_ra_288_decoder', 'ff_sipr_decoder', 'ff_cook_decoder', 'ff_msvideo1_decoder',
    'ff_svq1_decoder', 'ff_svq3_decoder', 'ff_dvvideo_decoder', 'ff_h261_decoder', 'ff_pcm_alaw_decoder',
    'ff_pcm_mulaw_decoder', 'ff_gsm_decoder', 'ff_gsm_ms_decoder', 'ff_nellymoser_decoder',
    'ff_wmalossless_decoder', 'ff_wmavoice_decoder', 'ff_dsd_lsbf_decoder', 'ff_dsd_msbf_decoder',
    'ff_mpc7_decoder', 'ff_mpc8_decoder', 'ff_cavs_decoder']) {
    assert.ok(codec.includes(sym), 'libavcodec.a has ' + sym);
  }
  // Hardware acceleration and dav1d must remain linked as before.
  for (const sym of ['ff_h264_decoder', 'ff_hevc_decoder', 'ff_vp9_decoder', 'ff_libdav1d_decoder',
    'ff_hevc_cuvid_decoder', 'ff_hevc_nvdec_hwaccel']) {
    assert.ok(codec.includes(sym), 'libavcodec.a keeps ' + sym);
  }
});

test('1.1: native player relinked against the rebuilt libs exposes the new demuxers', () => {
  const so = fs.readFileSync(path.join(root, 'entry/libs/x86_64/libkgdplayer_native.so'));
  assert.ok(so.length > 13600000, 'libkgdplayer_native.so grew with the new codecs: ' + so.length);
  const text = so.toString('latin1');
  for (const marker of ['RealMedia', 'ra_144', 'svq1', 'vobsub', 'dvvideo', 'kgd-napi-ffmpeg/2.4.0']) {
    assert.ok(text.includes(marker), 'libkgdplayer_native.so contains ' + marker);
  }
  const cpp = read('entry/src/main/cpp/kgd_player_native.cpp');
  assert.ok(cpp.includes('kgd-napi-ffmpeg/2.4.0 (FFmpeg 9.0.3 + dav1d + stream cache + fast render + music cache + tracks)'));
  const build = read('tools/build_native_player.sh');
  assert.ok(build.includes('-lavformat -lavcodec -lswresample -lswscale -lavutil -ldav1d'));
  const readme = read('README.md');
  assert.ok(readme.includes('RealMedia'));
  assert.ok(readme.includes('.rmvb'));
  assert.ok(readme.includes('mpegps'));
});

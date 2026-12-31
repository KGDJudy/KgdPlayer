'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');

const base = process.env.KGD_JS_DIR;
const root = process.env.KGD_ROOT;
const D = require(path.join(base, 'core/DecodeMode.js'));
const types = require(path.join(base, 'model/Types.js'));

test('decode mode ids, default and labels', () => {
  assert.deepEqual(D.DECODE_MODE_IDS, ['auto', 'system', 'soft']);
  assert.equal(D.DEFAULT_DECODE_MODE, 'auto');
  assert.equal(D.DecodeModes.AUTO, 'auto');
  assert.equal(D.DecodeModes.SYSTEM, 'system');
  assert.equal(D.DecodeModes.SOFT, 'soft');
  for (const id of D.DECODE_MODE_IDS) {
    const info = D.decodeModeInfo(id);
    assert.equal(info.id, id);
    assert.ok(info.label.length > 0 && info.detail.length > 0, id + ' has label and detail');
    assert.equal(D.decodeModeLabel(id), info.label);
    assert.equal(D.decodeModeShortLabel(id), info.shortLabel);
    assert.equal(D.decodeModeDetail(id), info.detail);
  }
  assert.equal(D.decodeModeLabel('system'), '系统解码器优先');
  assert.equal(D.decodeModeLabel('soft'), '应用内软解优先');
});

test('normalizeDecodeMode falls back to auto for unknown / missing values', () => {
  assert.equal(D.normalizeDecodeMode(undefined), 'auto');
  assert.equal(D.normalizeDecodeMode(''), 'auto');
  assert.equal(D.normalizeDecodeMode('AUTO'), 'auto');
  assert.equal(D.normalizeDecodeMode('hw'), 'auto');
  for (const id of D.DECODE_MODE_IDS) {
    assert.equal(D.normalizeDecodeMode(id), id);
  }
});

test('decode mode strategy flags and persisted settings', () => {
  assert.equal(D.systemDecoderFirst('auto'), false);
  assert.equal(D.systemDecoderFirst('system'), true);
  assert.equal(D.systemDecoderFirst('soft'), false);
  assert.equal(D.preferSystemForRequest('auto', false), false);
  assert.equal(D.preferSystemForRequest('auto', true), false);
  assert.equal(D.preferSystemForRequest('system', false), true);
  assert.equal(D.preferSystemForRequest('system', true), true);
  assert.equal(D.preferSystemForRequest('soft', true), false);
  assert.equal(D.skipHardwareProbe('auto'), false);
  assert.equal(D.skipHardwareProbe('system'), false);
  assert.equal(D.skipHardwareProbe('soft'), true);
  assert.equal(types.createDefaultSettings().decodeMode, 'auto');
  assert.equal(types.normalizeSettings(null).decodeMode, 'auto');
  assert.equal(types.normalizeSettings({ decodeMode: 'system' }).decodeMode, 'system');
  assert.equal(types.normalizeSettings({ decodeMode: 'soft' }).decodeMode, 'soft');
  assert.equal(types.normalizeSettings({ decodeMode: 'bogus' }).decodeMode, 'auto');
});

test('1.3: native AVCodec multi-candidate selection and decode-mode wiring', () => {
  const cpp = fs.readFileSync(path.join(root, 'entry/src/main/cpp/kgd_player_native.cpp'), 'utf8');
  for (const sym of ['OH_AVCodec_GetCapabilityByCategory', 'OH_AVCodec_GetCapability(', 'OH_MD_KEY_CODEC_CONFIG',
    'OH_AVFormat_SetBuffer', 'OH_VideoDecoder_Start', 'candidateOk', 'disableHw_']) {
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  const engine = fs.readFileSync(path.join(root, 'entry/src/main/ets/playback/PlayerEngine.ets'), 'utf8');
  for (const sym of ['configureDecodeMode(', 'preferSystemForRequest(', 'skipHardwareProbe(', 'trySystemAttempts(',
    'disableHw: disableHw']) {
    assert.ok(engine.includes(sym), 'PlayerEngine has ' + sym);
  }
  const nativeJs = fs.readFileSync(path.join(root, 'entry/src/main/ets/playback/NativePlayer.ets'), 'utf8');
  assert.ok(nativeJs.includes('disableHw?: boolean'));
  const p7 = fs.readFileSync(path.join(root, 'tools/ui_parts/p7.txt'), 'utf8');
  for (const sym of ['setDecodeMode', 'DECODE_MODE_IDS', '解码器选择']) {
    assert.ok(p7.includes(sym), 'settings UI has ' + sym);
  }
});

test('1.4: async AVCodec callback, render watchdog, clean decode panel and fnOS URL normalisation', () => {
  const cpp = fs.readFileSync(path.join(root, 'entry/src/main/cpp/kgd_player_native.cpp'), 'utf8');
  for (const sym of ['OH_VideoDecoder_RegisterCallback', 'OH_AVCodecCallback', 'onHwNeedInputBuffer',
    'onHwNewOutputBuffer', 'hwAsyncInputs_', 'hwAsyncOutputs_', 'acquireHwInput', 'AV_ERR_OPERATE_NOT_PERMIT',
    'getRenderStats', 'playStartUs_', '未渲染出视频画面']) {
    assert.ok(cpp.includes(sym), 'native module has ' + sym);
  }
  assert.ok(cpp.includes('"getRenderStats"'));
  const nativeJs = fs.readFileSync(path.join(root, 'entry/src/main/ets/playback/NativePlayer.ets'), 'utf8');
  assert.ok(nativeJs.includes('getRenderStats(handle: number): string'));
  const engine = fs.readFileSync(path.join(root, 'entry/src/main/ets/playback/PlayerEngine.ets'), 'utf8');
  for (const sym of ['preferSystemForRequest(this.decodeMode, req.isHls)', 'framesRendered=0', 'getRenderStats()']) {
    assert.ok(engine.includes(sym), 'PlayerEngine has ' + sym);
  }
  const p8 = fs.readFileSync(path.join(root, 'tools/ui_parts/p8.txt'), 'utf8');
  for (const sym of ['首页推荐：', '列表分页：', '悬浮窗：', '音乐 EQ：']) {
    assert.ok(!p8.includes(sym), 'decode info panel omits ' + sym);
  }
  const playInfo = fs.readFileSync(path.join(root, 'entry/src/main/ets/core/PlayInfo.ets'), 'utf8');
  for (const sym of ['解码引擎：', '码率：', '播放方式：']) {
    assert.ok(playInfo.includes(sym), 'decode info panel keeps ' + sym);
  }
  assert.ok(p8.includes('buildPlayInfoLines'), 'decode info panel uses the compact summary helper');
  for (const sym of ['解码尝试：', '视频画面：', '最近错误：', '本机软解：', '应用内软解模块：', '系统硬解能力：',
    '敏感参数与认证信息已隐藏']) {
    assert.ok(!p8.includes(sym), 'decode info panel removes ' + sym);
  }
  const fnos = fs.readFileSync(path.join(root, 'entry/src/main/ets/core/FnosClient.ets'), 'utf8');
  for (const sym of ['normalizeFnosBaseUrl', 'fnosCandidateBaseUrls', 'probeLogin(', 'candidatePort(',
    'buildFnosAuthx', '/v/api/v1/login', 'x-trim-client', 'x-trim-client-version', 'Trim-MC-token', '8005']) {
    assert.ok(fnos.includes(sym), 'FnosClient has ' + sym);
  }
  assert.ok(!fnos.includes('EmbyClient'), 'FnosClient uses the native fnOS /v/api protocol, not the Jellyfin bridge');
  assert.ok(!fnos.includes('Jellyfin 兼容接口'), 'FnosClient no longer relies on the Jellyfin-compatible layer');
  assert.equal(types.normalizeFnosBaseUrl('http://192.168.1.10:5666/v'), 'http://192.168.1.10:5666');
  assert.equal(types.normalizeFnosBaseUrl('http://192.168.1.10:5666/v/'), 'http://192.168.1.10:5666');
  assert.equal(types.normalizeFnosBaseUrl('http://192.168.1.10:5666'), 'http://192.168.1.10:5666');
});

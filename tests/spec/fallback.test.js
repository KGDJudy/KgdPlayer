'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const fb = require(path.join(base, 'playback/FallbackPolicy.js'));
const soft = require(path.join(base, 'playback/LocalSoftDecoder.js'));
const { FallbackStages, FallbackTriggers, FallbackActions, decideFallback } = fb;

function input(overrides) {
  return Object.assign({
    stage: FallbackStages.DIRECT,
    trigger: FallbackTriggers.ENGINE_ERROR,
    errorCode: 5400106,
    isAudio: false,
    isLocal: false,
    canTranscode: true,
    autoFallback: true,
    serverTried: false,
    localSoftTried: false,
    localSoftAvailable: false
  }, overrides || {});
}

test('decode-related error classification', () => {
  assert.equal(fb.isDecodeRelatedError(5400106), true);
  assert.equal(fb.isDecodeRelatedError(5400103), true);
  assert.equal(fb.isDecodeRelatedError(5400104), true);
  assert.equal(fb.isDecodeRelatedError(0), true);
  assert.equal(fb.isDecodeRelatedError(5400107), false);
  assert.equal(fb.isDecodeRelatedError(5400108), false);
});

test('stage 1 failure escalates to server transcode / hardware transcode first', () => {
  const d = decideFallback(input());
  assert.equal(d.action, FallbackActions.RETRY_SERVER);
  assert.equal(d.nextStage, FallbackStages.SERVER);
  assert.ok(d.toast.includes('服务端转码'));
  assert.ok(d.log.includes('本地硬解/直连 -> 服务端转码/硬解'));
});

test('resolve failure also escalates to server transcode with a tailored message', () => {
  const d = decideFallback(input({ trigger: FallbackTriggers.RESOLVE_ERROR, errorCode: 0 }));
  assert.equal(d.action, FallbackActions.RETRY_SERVER);
  assert.ok(d.toast.includes('直连地址解析失败'));
});

test('server transcode failure goes to give-up when no local soft decoder exists', () => {
  const d = decideFallback(input({ stage: FallbackStages.SERVER, serverTried: true }));
  assert.equal(d.action, FallbackActions.GIVE_UP);
  assert.ok(d.log.includes('服务端转码 / 硬解同样失败'));
  assert.ok(d.log.includes('本机软解不可用'));
});

test('server stage is skipped when auto fallback is disabled or the server cannot transcode', () => {
  const off = decideFallback(input({ autoFallback: false }));
  assert.equal(off.action, FallbackActions.GIVE_UP);
  assert.ok(off.log.includes('自动转码回退已在设置中关闭'));
  assert.ok(off.log.includes('本机软解不可用'));

  const noTr = decideFallback(input({ canTranscode: false }));
  assert.equal(noTr.action, FallbackActions.GIVE_UP);
  assert.ok(noTr.log.includes('当前媒体源不提供转码'));

  const already = decideFallback(input({ serverTried: true }));
  assert.equal(already.action, FallbackActions.GIVE_UP);
});

test('local files, audio and non-transcodable sources explain why stage 2 is unavailable', () => {
  const local = decideFallback(input({ isLocal: true, canTranscode: false }));
  assert.equal(local.action, FallbackActions.GIVE_UP);
  assert.ok(local.log.includes('本地文件无服务端转码可用'));

  const audio = decideFallback(input({ isAudio: true, canTranscode: false }));
  assert.equal(audio.action, FallbackActions.GIVE_UP);
  assert.ok(audio.log.includes('音频无服务端转码可用'));

  const audioTr = decideFallback(input({ isAudio: true, canTranscode: true }));
  assert.equal(audioTr.action, FallbackActions.GIVE_UP, 'audio never enters server transcode');
});

test('stage 3 local soft decode is selected only after stage 2 and only when available', () => {
  const fromServer = decideFallback(input({
    stage: FallbackStages.SERVER, serverTried: true, localSoftAvailable: true
  }));
  assert.equal(fromServer.action, FallbackActions.RETRY_LOCAL_SOFT);
  assert.equal(fromServer.nextStage, FallbackStages.LOCAL_SOFT);
  assert.ok(fromServer.toast.includes('本机软解'));

  const fromDirectNoServer = decideFallback(input({
    autoFallback: false, localSoftAvailable: true
  }));
  assert.equal(fromDirectNoServer.action, FallbackActions.RETRY_LOCAL_SOFT);

  const fromDirectAudio = decideFallback(input({
    isAudio: true, canTranscode: false, localSoftAvailable: true
  }));
  assert.equal(fromDirectAudio.action, FallbackActions.RETRY_LOCAL_SOFT);

  const alreadyTried = decideFallback(input({
    stage: FallbackStages.LOCAL_SOFT, localSoftTried: true, localSoftAvailable: true
  }));
  assert.equal(alreadyTried.action, FallbackActions.GIVE_UP);
  assert.ok(alreadyTried.log.includes('本机软解不可用') === false);

  const serverFirst = decideFallback(input({ localSoftAvailable: true }));
  assert.equal(serverFirst.action, FallbackActions.RETRY_SERVER, 'server stage still comes before local soft decode');
});

test('audio focus / output errors stop the chain without transcoding', () => {
  for (const code of [5400107, 5400108]) {
    const d = decideFallback(input({ errorCode: code }));
    assert.equal(d.action, FallbackActions.GIVE_UP);
    assert.ok(d.log.includes('不属于解码失败'));
  }
});

test('failure message explains the chain, the error and the next step', () => {
  const serverFailed = fb.buildPlaybackFailureMessage(input({
    stage: FallbackStages.SERVER, serverTried: true
  }), 5400106, '系统解码器不支持该媒体格式或编码');
  assert.ok(serverFailed.includes('系统解码器不支持该媒体格式或编码'));
  assert.ok(serverFailed.includes('（错误码 5400106）'));
  assert.ok(serverFailed.includes('回退链：① 本地硬解 / 直连'));
  assert.ok(serverFailed.includes('服务端转码 / 硬解（H.264/AAC）已尝试但失败'));
  assert.ok(serverFailed.includes('本机软解不可用（应用内 FFmpeg 软解模块未加载）'));
  assert.ok(serverFailed.includes('服务端转码 / 硬解同样失败'));
  assert.ok(serverFailed.includes('导出脱敏日志'));

  const local = fb.buildPlaybackFailureMessage(input({
    isLocal: true, canTranscode: false
  }), 0, 'I/O 错误：无法读取媒体数据');
  assert.ok(local.includes('回退链：① 本地硬解（系统解码器）'));
  assert.ok(local.includes('本地文件无服务端转码'));
  assert.ok(local.includes('H.264 + AAC 的 MP4'));
  assert.ok(local.includes('应用内 FFmpeg 软解'));
  assert.ok(!local.includes('（错误码'));

  const off = fb.buildPlaybackFailureMessage(input({ autoFallback: false }), 5400106, 'decode failed');
  assert.ok(off.includes('自动回退已关闭'));
  assert.ok(off.includes('切换转码播放'));

  const focus = fb.buildPlaybackFailureMessage(input({ errorCode: 5400108, isAudio: true }), 5400108, '音频焦点被占用');
  assert.ok(focus.includes('不属于解码失败'));

  const audio = fb.buildPlaybackFailureMessage(input({ isAudio: true, canTranscode: false }), 5400106, 'decode failed');
  assert.ok(audio.includes('音频无服务端转码'));
  assert.ok(audio.includes('应用内 FFmpeg 软解与系统解码器均未能播放该音频'));
});

test('LocalSoftDecoder reports the bundled build honestly and accepts a future provider', () => {
  soft.LocalSoftDecoder.register(null);
  const probe = soft.LocalSoftDecoder.probe();
  assert.equal(probe.available, false);
  assert.equal(soft.LocalSoftDecoder.isAvailable(), false);
  assert.ok(probe.reason.includes('未加载'));
  assert.ok(probe.reason.includes('FFmpeg'));

  soft.LocalSoftDecoder.register({ probe: () => ({ available: true, decoder: 'mock-soft', reason: '' }) });
  assert.equal(soft.LocalSoftDecoder.isAvailable(), true);
  assert.equal(soft.LocalSoftDecoder.probe().decoder, 'mock-soft');

  soft.LocalSoftDecoder.register({ probe: () => { throw new Error('broken'); } });
  assert.equal(soft.LocalSoftDecoder.isAvailable(), false);

  soft.LocalSoftDecoder.register({ probe: () => ({ available: false, decoder: '', reason: 'disabled' }) });
  assert.equal(soft.LocalSoftDecoder.isAvailable(), false);
  assert.ok(soft.LocalSoftDecoder.reason().includes('未加载'));

  soft.LocalSoftDecoder.register(null);
});

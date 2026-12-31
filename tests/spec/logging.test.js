'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');

const base = process.env.KGD_JS_DIR;
const { AppLog, LogSanitizer, LogLevels, formatLogTime } = require(path.join(base, 'core/Log.js'));

test('redactUrl hides host, credentials, port and query while keeping the path shape', () => {
  assert.equal(LogSanitizer.redactUrl('http://192.168.1.10:8096/Videos/42/stream?api_key=abc&DeviceId=d1'),
    'http://<server>/Videos/42/stream?<redacted>');
  assert.equal(LogSanitizer.redactUrl('https://user:pass@plex.example.com:32400/library/metadata/1?X-Plex-Token=xyz'),
    'https://<server>/library/metadata/1?<redacted>');
  assert.equal(LogSanitizer.redactUrl('https://your-server.kinoflow.app'), 'https://<server>');
  assert.equal(LogSanitizer.redactUrl('http://10.0.0.5:4533/rest/ping.view'), 'http://<server>/rest/ping.view');
  assert.equal(LogSanitizer.redactUrl(''), '');
  assert.ok(!LogSanitizer.redactUrl('http://192.168.1.10:8096/x?token=1').includes('192.168'));
});

test('redact masks tokens, passwords, authorization headers and server addresses', () => {
  const s1 = LogSanitizer.redact('GET http://192.168.1.10:8096/Items?api_key=secret123 -> HTTP 200');
  assert.ok(s1.includes('<server>'));
  assert.ok(s1.includes('?<redacted>'));
  assert.ok(!s1.includes('192.168'));
  assert.ok(!s1.includes('secret123'));
  assert.ok(s1.includes('HTTP 200'));

  const s2 = LogSanitizer.redact('Authorization: Bearer abc.def.ghi');
  assert.ok(!s2.includes('abc.def'));
  assert.ok(s2.includes('***'));

  assert.equal(LogSanitizer.redact('X-Emby-Token: tok12345'), 'X-Emby-Token: ***');
  assert.equal(LogSanitizer.redact('X-Plex-Token=plexsecret'), 'X-Plex-Token=***');
  assert.ok(!LogSanitizer.redact('{"X-Plex-Token":"plexsecret"}').includes('plexsecret'));
  assert.ok(!LogSanitizer.redact('X-API-Key: my-custom-key').includes('my-custom-key'));
  assert.ok(!LogSanitizer.redact('password=hunter2&user=bob').includes('hunter2'));
  assert.ok(!LogSanitizer.redact('api_key=abc123').includes('abc123'));

  const auth = LogSanitizer.redact(
    'MediaBrowser Client="KgdPlayer", Device="KaihongOS Desktop", DeviceId="dev1", Version="1.0.1", Token="supersecret"');
  assert.ok(!auth.includes('supersecret'));
  assert.ok(auth.includes('Version="1.0.1"'));
  assert.ok(auth.includes('Client="KgdPlayer"'));
});

test('redact masks bare IPv4, host names and long hex blobs', () => {
  assert.equal(LogSanitizer.redact('连接 192.168.1.10:8096 成功'), '连接 <server> 成功');
  assert.equal(LogSanitizer.redact('server plex.example.com:32400 failed'), 'server <server> failed');
  const hex = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0';
  assert.ok(!LogSanitizer.redact('key=' + hex).includes(hex));
});

test('redact keeps ordinary diagnostic text intact', () => {
  const text = '播放失败：错误码 5400106，KgdPlayer 1.0.1，TYPE_FLOAT，回退链 ① ② ③，本机软解不可用';
  assert.equal(LogSanitizer.redact(text), text);
  const t = 'Http GET https://host.invalid/a -> HTTP 200';
  assert.ok(LogSanitizer.redact(t).includes('HTTP 200'));
});

test('redactHeaders masks secret header values only', () => {
  const out = LogSanitizer.redactHeaders({
    'Authorization': 'Bearer abcdef',
    'X-Plex-Token': 'plexsecret',
    'Accept': 'application/json',
    'X-Custom': 'value'
  });
  assert.ok(out.includes('Authorization: ***'));
  assert.ok(out.includes('X-Plex-Token: ***'));
  assert.ok(out.includes('Accept: application/json'));
  assert.ok(!out.includes('abcdef'));
  assert.ok(!out.includes('plexsecret'));
  assert.equal(LogSanitizer.redactHeaders({}), '无');
});

test('AppLog redacts on write and keeps a bounded ring buffer', () => {
  AppLog.clear();
  AppLog.setCapacity(50);
  assert.equal(AppLog.count(), 0);
  for (let i = 0; i < 60; i++) {
    AppLog.info('Test', 'entry ' + i + ' http://10.0.0.9:8096/x?token=abc' + i + ' X-Plex-Token: secret' + i);
  }
  assert.equal(AppLog.count(), 50);
  const entries = AppLog.entries();
  assert.equal(entries.length, 50);
  assert.ok(entries[0].message.includes('entry 10 '));
  assert.ok(entries[49].message.includes('entry 59 '));
  assert.ok(entries[0].seq + 49 === entries[49].seq);
  for (const e of entries) {
    assert.ok(!e.message.includes('10.0.0.9'));
    assert.ok(!e.message.includes('secret'));
    assert.ok(!e.message.includes('token=abc'));
    assert.ok(e.message.includes('<server>'));
  }
  AppLog.clear();
  AppLog.setCapacity(600);
  assert.equal(AppLog.count(), 0);
});

test('AppLog forwards redacted entries to the sink and never throws on sink failure', () => {
  AppLog.clear();
  const seen = [];
  AppLog.setSink({
    write(level, tag, message) {
      seen.push([level, tag, message]);
    }
  });
  AppLog.warn('Net', 'password=hunter2 http://192.168.0.2/a?api_key=k');
  assert.equal(seen.length, 1);
  assert.equal(seen[0][0], LogLevels.WARN);
  assert.equal(seen[0][1], 'Net');
  assert.ok(!seen[0][2].includes('hunter2'));
  assert.ok(!seen[0][2].includes('192.168.0.2'));
  AppLog.setSink({
    write() { throw new Error('sink down'); }
  });
  AppLog.error('Net', 'still logged');
  assert.equal(AppLog.count(), 2);
  AppLog.setSink(null);
  AppLog.clear();
});

test('exportText produces a sanitised, human-readable report', () => {
  AppLog.clear();
  AppLog.info('UI', 'KgdPlayer 1.0.1 启动');
  AppLog.error('Playback', '播放失败 http://192.168.1.20:32400/library/metadata/1?X-Plex-Token=topsecret');
  const meta = {
    appName: 'KgdPlayer', version: '1.0.1', versionCode: '1000001',
    platform: 'KaihongOS 桌面 x86_64', device: 'OpenHarmony 6.1 · Host 10.1.2.3',
    note: '已脱敏'
  };
  const text = AppLog.exportText(meta);
  assert.ok(text.includes('KgdPlayer 1.0.1（1000001）脱敏诊断日志'));
  assert.ok(text.includes('日志条数：2'));
  assert.ok(text.includes('----- 日志开始 -----'));
  assert.ok(text.includes('----- 日志结束 -----'));
  assert.ok(text.includes('I/UI: KgdPlayer 1.0.1 启动'));
  assert.ok(text.includes('E/Playback: 播放失败'));
  assert.ok(!text.includes('192.168.1.20'));
  assert.ok(!text.includes('topsecret'));
  assert.ok(!text.includes('10.1.2.3'));
  assert.ok(text.includes('<server>/library/metadata/1?<redacted>'));
  assert.match(formatLogTime(0), /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}$/);
  AppLog.clear();
});

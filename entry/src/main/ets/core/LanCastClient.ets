// LAN casting client ("视频投放"): SSDP discovery of DLNA/UPnP MediaRenderers on the local
// network and AVTransport SOAP control (SetAVTransportURI / Play / Pause / Stop).
// Transport layer only — protocol formatting / parsing lives in core/LanCast.ets.

import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { AppLog } from './Log';
import { httpFetch, HttpResult } from './Http';
import {
  CastDevice, SsdpResponse, UpnpDeviceInfo, SSDP_MCAST_ADDR, SSDP_MCAST_PORT, SSDP_MSEARCH_TARGET,
  buildSsdpSearchMessage, parseSsdpResponse, parseDeviceDescription, buildDidlMetadata,
  buildSetAvTransportUriAction, buildSetAvTransportUriBody, buildAvTransportBody, buildSoapActionHeader,
  guessCastMime, castDeviceHostLabel
} from './LanCast';

function decodeBuffer(buf: ArrayBuffer): string {
  try {
    const dec: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    return dec.decodeToString(new Uint8Array(buf));
  } catch (e) {
    return '';
  }
}

function parseHostPort(location: string): string[] {
  // returns [host, portText]
  const s: number = location.indexOf('://');
  if (s < 0) { return ['', '80']; }
  let rest: string = location.substring(s + 3);
  const slash: number = rest.indexOf('/');
  if (slash >= 0) { rest = rest.substring(0, slash); }
  const c: number = rest.lastIndexOf(':');
  if (c > 0) {
    return [rest.substring(0, c), rest.substring(c + 1)];
  }
  return [rest, location.indexOf('https://') === 0 ? '443' : '80'];
}

function findDeviceByLocation(list: CastDevice[], location: string): CastDevice | null {
  for (let i = 0; i < list.length; i++) {
    if (list[i].location === location) { return list[i]; }
  }
  return null;
}

// Searches the LAN for DLNA MediaRenderers (TVs, boxes, phones / tablets / PCs running a
// DLNA renderer app). Resolves with the devices found within `timeoutMs`.
export async function discoverCastDevices(timeoutMs: number): Promise<CastDevice[]> {
  const out: CastDevice[] = [];
  let udp: socket.UDPSocket | null = null;
  const locations: string[] = [];
  try {
    udp = socket.constructUDPSocketInstance();
    await udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
    try {
      await udp.setExtraOptions({ broadcast: true });
    } catch (e) {
      // broadcast flag may be rejected on some builds; multicast M-SEARCH still works
    }
    udp.on('message', (info: socket.SocketMessageInfo) => {
      try {
        const text: string = decodeBuffer(info.message);
        const r: SsdpResponse | null = parseSsdpResponse(text);
        if (r !== null && locations.indexOf(r.location) < 0 && locations.length < 24) {
          locations.push(r.location);
        }
      } catch (e) {
        // ignore malformed datagram
      }
    });
  } catch (e) {
    AppLog.warn('Cast', '无法创建 UDP 套接字进行投放设备发现：' + (e as Error).message);
    return out;
  }
  const msg: string = buildSsdpSearchMessage(2, SSDP_MSEARCH_TARGET);
  const target: socket.NetAddress = { address: SSDP_MCAST_ADDR, port: SSDP_MCAST_PORT, family: 1 };
  try {
    await udp.send({ data: msg, address: target });
  } catch (e) {
    AppLog.warn('Cast', 'SSDP 搜索发送失败：' + (e as Error).message);
  }
  // Repeat once midway (UDP may drop the first datagram) and wait for the timeout window.
  const total: number = timeoutMs > 800 ? timeoutMs : 800;
  await new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, Math.floor(total / 2));
  });
  try {
    await udp.send({ data: msg, address: target });
  } catch (e) {
    // ignore second send failure
  }
  await new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, Math.floor(total / 2));
  });
  try {
    udp.off('message');
  } catch (e) {
    // ignore
  }
  try {
    await udp.close();
  } catch (e) {
    // ignore
  }
  AppLog.info('Cast', 'SSDP 发现收到 ' + locations.length + ' 个设备描述地址');
  for (let i = 0; i < locations.length; i++) {
    const loc: string = locations[i];
    try {
      const res: HttpResult = await httpFetch(loc, { timeoutMs: 2500, connectTimeoutMs: 1500 });
      if (res.status < 200 || res.status >= 300 || res.text.length === 0) { continue; }
      const info: UpnpDeviceInfo | null = parseDeviceDescription(res.text, loc);
      if (info === null) { continue; }
      if (findDeviceByLocation(out, loc) !== null) { continue; }
      const hp: string[] = parseHostPort(loc);
      const dev: CastDevice = {
        id: info.udn.length > 0 ? info.udn : loc,
        name: info.friendlyName,
        host: hp[0],
        port: parseInt(hp[1], 10),
        location: loc,
        controlUrl: info.controlUrl,
        model: info.modelName
      };
      out.push(dev);
      AppLog.info('Cast', '发现投放设备：' + dev.name + '（' + castDeviceHostLabel(loc) + '，模型 ' +
        (dev.model.length > 0 ? dev.model : '未知') + '）');
    } catch (e) {
      // unreachable description URL: skip this candidate
    }
  }
  return out;
}

async function soapPost(controlUrl: string, action: string, body: string): Promise<boolean> {
  try {
    const res: HttpResult = await httpFetch(controlUrl, {
      method: 'POST',
      headers: {
        'Content-Type': 'text/xml; charset="utf-8"',
        'SOAPAction': buildSoapActionHeader(action)
      },
      body: body,
      timeoutMs: 5000,
      connectTimeoutMs: 2500
    });
    const ok: boolean = res.status >= 200 && res.status < 300;
    if (!ok) {
      AppLog.warn('Cast', 'AVTransport ' + action + ' 失败：HTTP ' + res.status);
    }
    return ok;
  } catch (e) {
    AppLog.warn('Cast', 'AVTransport ' + action + ' 请求异常：' + (e as Error).message);
    return false;
  }
}

// Sends the URL to the renderer and starts playback.
export async function castPlay(dev: CastDevice, url: string, title: string, isHls: boolean): Promise<boolean> {
  const meta: string = buildDidlMetadata(url, title, guessCastMime(url, isHls));
  const setOk: boolean = await soapPost(dev.controlUrl, 'SetAVTransportURI',
    buildSetAvTransportUriBody(0, url, meta));
  if (!setOk) { return false; }
  return await soapPost(dev.controlUrl, 'Play', buildAvTransportBody('Play', 0));
}

// action: Play | Pause | Stop | Seek
export async function castControl(dev: CastDevice, action: string, seekTargetMs: number = 0): Promise<boolean> {
  return await soapPost(dev.controlUrl, action, buildAvTransportBody(action, 0, seekTargetMs));
}

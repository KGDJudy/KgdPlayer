// LAN video casting ("视频投放") — pure protocol helpers (SSDP discovery + DLNA/UPnP
// AVTransport SOAP messages). No platform imports so it can be compiled by tsc and unit
// tested in Node; the socket / HTTP transport lives in core/LanCastClient.ets.

export const SSDP_MCAST_ADDR: string = '239.255.255.250';
export const SSDP_MCAST_PORT: number = 1900;
export const SSDP_MSEARCH_TARGET: string = 'urn:schemas-upnp-org:device:MediaRenderer:1';
export const AVT_SERVICE_TYPE: string = 'urn:schemas-upnp-org:service:AVTransport:1';

// A DLNA / UPnP MediaRenderer that can receive a video URL.
export interface CastDevice {
  id: string;
  name: string;
  host: string;
  port: number;
  location: string;
  controlUrl: string;
  model: string;
}

export interface SsdpResponse {
  location: string;
  usn: string;
  st: string;
  server: string;
}

export interface UpnpDeviceInfo {
  udn: string;
  friendlyName: string;
  modelName: string;
  controlUrl: string;
}

// Builds the SSDP M-SEARCH request datagram sent to 239.255.255.250:1900.
export function buildSsdpSearchMessage(mxSeconds: number, st: string = SSDP_MSEARCH_TARGET): string {
  const mx: number = mxSeconds > 0 ? Math.round(mxSeconds) : 2;
  return 'M-SEARCH * HTTP/1.1\r\n' +
    'HOST: ' + SSDP_MCAST_ADDR + ':' + SSDP_MCAST_PORT + '\r\n' +
    'MAN: "ssdp:discover"\r\n' +
    'MX: ' + mx + '\r\n' +
    'ST: ' + st + '\r\n' +
    'USER-AGENT: KgdPlayer/2.2 UPnP/1.0 DLNADOC/1.50\r\n\r\n';
}

// Parses an SSDP search response; returns null when it is not a usable response (needs
// a LOCATION header pointing at the device description XML).
export function parseSsdpResponse(text: string): SsdpResponse | null {
  if (text === undefined || text === null || text.length === 0) { return null; }
  const head: string = text.length > 4096 ? text.substring(0, 4096) : text;
  if (head.indexOf('HTTP/1.') < 0) { return null; }
  const out: SsdpResponse = { location: '', usn: '', st: '', server: '' };
  const lines: string[] = head.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const raw: string = lines[i];
    const line: string = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    const c: number = line.indexOf(':');
    if (c <= 0) { continue; }
    const key: string = line.substring(0, c).trim().toLowerCase();
    const val: string = line.substring(c + 1).trim();
    if (key === 'location') { out.location = val; }
    else if (key === 'usn') { out.usn = val; }
    else if (key === 'st') { out.st = val; }
    else if (key === 'server') { out.server = val; }
  }
  if (out.location.length === 0) { return null; }
  return out;
}

// Resolves a possibly relative URL (controlURL etc.) against a base URL.
export function resolveUrl(base: string, rel: string): string {
  const r: string = rel === undefined || rel === null ? '' : rel.trim();
  if (r.length === 0) { return ''; }
  if (r.indexOf('http://') === 0 || r.indexOf('https://') === 0) { return r; }
  const schemeEnd: number = base.indexOf('://');
  if (schemeEnd < 0) { return r; }
  const afterScheme: string = base.substring(schemeEnd + 3);
  const slash: number = afterScheme.indexOf('/');
  const origin: string = slash >= 0 ? base.substring(0, schemeEnd + 3 + slash) : base;
  if (r.indexOf('/') === 0) { return origin + r; }
  const lastSlash: number = base.lastIndexOf('/');
  const dir: string = lastSlash >= schemeEnd + 3 ? base.substring(0, lastSlash + 1) : origin + '/';
  return dir + r;
}

function tagText(xml: string, tag: string): string {
  const open: number = xml.indexOf('<' + tag + '>');
  if (open < 0) { return ''; }
  const close: number = xml.indexOf('</' + tag + '>', open);
  if (close < 0) { return ''; }
  return xml.substring(open + tag.length + 2, close).trim();
}

// Parses a UPnP device description XML and extracts the AVTransport control URL.
// Returns null when the device exposes no AVTransport service (not a MediaRenderer).
export function parseDeviceDescription(xml: string, baseUrl: string): UpnpDeviceInfo | null {
  if (xml === undefined || xml === null || xml.length === 0) { return null; }
  if (xml.indexOf('urn:schemas-upnp-org:service:AVTransport') < 0 &&
      xml.indexOf('urn:upnp-org:serviceId:AVTransport') < 0) {
    return null;
  }
  const friendly: string = tagText(xml, 'friendlyName');
  const model: string = tagText(xml, 'modelName');
  const udn: string = tagText(xml, 'UDN');
  let controlRel: string = '';
  // Find the <service> block whose serviceType mentions AVTransport, then its controlURL.
  let from: number = 0;
  while (from < xml.length) {
    const s: number = xml.indexOf('<service>', from);
    if (s < 0) { break; }
    const e: number = xml.indexOf('</service>', s);
    if (e < 0) { break; }
    const block: string = xml.substring(s, e);
    if (block.indexOf('AVTransport') >= 0) {
      controlRel = tagText(block, 'controlURL');
      if (controlRel.length === 0) { controlRel = tagText(block, 'controlUrl'); }
      break;
    }
    from = e + 10;
  }
  if (controlRel.length === 0) { return null; }
  const info: UpnpDeviceInfo = {
    udn: udn,
    friendlyName: friendly.length > 0 ? friendly : (model.length > 0 ? model : 'DLNA 设备'),
    modelName: model,
    controlUrl: resolveUrl(baseUrl, controlRel)
  };
  return info;
}

export function xmlEscape(s: string): string {
  const v: string = s === undefined || s === null ? '' : s;
  return v.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&apos;');
}

// Builds DIDL-Lite metadata describing the video passed to SetAVTransportURI.
export function buildDidlMetadata(url: string, title: string, mime: string, duration: string = '00:00:00'): string {
  const m: string = mime.length > 0 ? mime : 'video/mp4';
  return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" ' +
    'xmlns:dc="http://purl.org/dc/elements/1.1/" ' +
    'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">' +
    '<item id="kgd-0" parentID="0" restricted="1">' +
    '<dc:title>' + xmlEscape(title.length > 0 ? title : 'KgdPlayer') + '</dc:title>' +
    '<upnp:class>object.item.videoItem</upnp:class>' +
    '<res protocolInfo="http-get:*:' + xmlEscape(m) + ':*">' + xmlEscape(url) + '</res>' +
    '</item></DIDL-Lite>';
}

export function buildSetAvTransportUriAction(controlUrl: string): string {
  return 'urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI';
}

export function buildSetAvTransportUriBody(instanceId: number, url: string, metadataXml: string): string {
  return '<?xml version="1.0" encoding="utf-8"?>' +
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" ' +
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
    '<s:Body><u:SetAVTransportURI xmlns:u="' + AVT_SERVICE_TYPE + '">' +
    '<InstanceID>' + instanceId + '</InstanceID>' +
    '<CurrentURI>' + xmlEscape(url) + '</CurrentURI>' +
    '<CurrentURIMetaData>' + xmlEscape(metadataXml) + '</CurrentURIMetaData>' +
    '</u:SetAVTransportURI></s:Body></s:Envelope>';
}

// action: Play | Pause | Stop | Seek
export function buildAvTransportBody(action: string, instanceId: number, seekTargetMs: number = 0): string {
  let inner: string = '';
  if (action === 'Seek') {
    const total: number = seekTargetMs > 0 ? Math.round(seekTargetMs) : 0;
    const h: number = Math.floor(total / 3600000);
    const m: number = Math.floor((total % 3600000) / 60000);
    const s: number = Math.floor((total % 60000) / 1000);
    const time: string = (h < 10 ? '0' + h : '' + h) + ':' + (m < 10 ? '0' + m : '' + m) + ':' +
      (s < 10 ? '0' + s : '' + s);
    inner = '<InstanceID>' + instanceId + '</InstanceID><Unit>REL_TIME</Unit><Target>' + time + '</Target>';
  } else {
    inner = '<InstanceID>' + instanceId + '</InstanceID><Speed>1</Speed>';
  }
  return '<?xml version="1.0" encoding="utf-8"?>' +
    '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" ' +
    's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
    '<s:Body><u:' + action + ' xmlns:u="' + AVT_SERVICE_TYPE + '">' + inner +
    '</u:' + action + '></s:Body></s:Envelope>';
}

export function buildSoapActionHeader(action: string): string {
  return '"' + AVT_SERVICE_TYPE + '#' + action + '"';
}

export function guessCastMime(url: string, isHls: boolean): string {
  if (isHls) { return 'application/vnd.apple.mpegurl'; }
  const lower: string = url === undefined ? '' : url.toLowerCase();
  const q: number = lower.indexOf('?');
  const path: string = q >= 0 ? lower.substring(0, q) : lower;
  if (path.endsWith('.mkv')) { return 'video/x-matroska'; }
  if (path.endsWith('.webm')) { return 'video/webm'; }
  if (path.endsWith('.m3u8')) { return 'application/vnd.apple.mpegurl'; }
  if (path.endsWith('.ts')) { return 'video/mp2t'; }
  return 'video/mp4';
}

// A cast target URL is usable only when a TV / DLNA renderer on the LAN can fetch it:
// it must be a plain http(s) URL with the credentials already embedded in the query.
export function isCastableUrl(url: string): boolean {
  if (url === undefined || url === null) { return false; }
  const lower: string = url.trim().toLowerCase();
  return lower.indexOf('http://') === 0 || lower.indexOf('https://') === 0;
}

// Extracts "host:port" from a device location URL for display.
export function castDeviceHostLabel(location: string): string {
  const s: number = location.indexOf('://');
  if (s < 0) { return location; }
  const rest: string = location.substring(s + 3);
  const slash: number = rest.indexOf('/');
  return slash >= 0 ? rest.substring(0, slash) : rest;
}

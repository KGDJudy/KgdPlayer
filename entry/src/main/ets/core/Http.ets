// Thin wrapper over @kit.NetworkKit http with typed helpers.

import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from './Log';

export interface HttpOptions {
  method?: string;
  headers?: Record<string, string>;
  body?: string;
  timeoutMs?: number;
  connectTimeoutMs?: number;
  binary?: boolean;
  // Skip TLS certificate validation (self-signed NAS certificates, e.g. fnOS https://nas:5667).
  insecureTls?: boolean;
  // Disable automatic redirect following so the caller can re-sign the request for the new
  // path/host (fnOS Authx signs the request path; automatic redirects would drop the signature).
  noRedirect?: boolean;
}

// Error raised by httpFetch; keeps the numeric network error code so callers can tell a
// connection failure (host/port unreachable) from a server side error.
export class HttpError extends Error {
  code: number = 0;

  constructor(message: string, code: number) {
    super(message);
    this.code = code;
  }
}

export function httpErrorCode(e: Object): number {
  if (e instanceof HttpError) { return (e as HttpError).code; }
  return 0;
}

// True for transport level failures: DNS, connection refused / reset, timeout, bad protocol,
// proxy or TLS certificate problems — i.e. the server was never reached successfully.
export function isNetworkError(e: Object): boolean {
  const code: number = httpErrorCode(e);
  if (code === 0) { return false; }
  return code === 2300001 || code === 2300003 || code === 2300005 || code === 2300006 ||
    code === 2300007 || code === 2300009 || code === 2300028 || code === 2300035 ||
    code === 2300058 || code === 2300060 || code === 2300061;
}

export interface HttpResult {
  status: number;
  text: string;
  bytes: ArrayBuffer;
  // Response header values used for manual redirect handling / diagnostics.
  location: string;
  contentType: string;
}

function toMethod(method: string): http.RequestMethod {
  const m: string = method.toUpperCase();
  if (m === 'POST') { return http.RequestMethod.POST; }
  if (m === 'PUT') { return http.RequestMethod.PUT; }
  if (m === 'DELETE') { return http.RequestMethod.DELETE; }
  if (m === 'HEAD') { return http.RequestMethod.HEAD; }
  if (m === 'OPTIONS') { return http.RequestMethod.OPTIONS; }
  return http.RequestMethod.GET;
}

export function describeHttpError(e: Object): string {
  const be: BusinessError = e as BusinessError;
  const code: number = be.code === undefined ? 0 : be.code;
  const msg: string = be.message === undefined ? '网络错误' : be.message;
  if (code === 2300006) {
    return '无法解析服务器主机名（DNS 失败），请检查地址与网络';
  }
  if (code === 2300007 || code === 2300009) {
    return '无法连接服务器，请检查地址、端口与防火墙（HTTP ' + code + '）';
  }
  if (code === 2300028) {
    return '请求超时，请检查服务器状态与网络';
  }
  if (code === 2300003 || code === 2300001) {
    return '服务器地址或协议无效，请检查 http/https 与端口';
  }
  if (code === 2300005) {
    return '无法解析代理服务器名称';
  }
  if (code === 2300060 || code === 2300035 || code === 2300061 || code === 2300058) {
    return 'TLS 证书校验失败，请检查服务器证书或改用 http';
  }
  return msg + (code !== 0 ? '（' + code + '）' : '');
}

export async function httpFetch(url: string, opts: HttpOptions): Promise<HttpResult> {
  const task: http.HttpRequest = http.createHttp();
  const headers: Record<string, string> = {};
  if (opts.headers !== undefined) {
    const keys: string[] = Object.keys(opts.headers);
    for (let i = 0; i < keys.length; i++) {
      headers[keys[i]] = opts.headers[keys[i]];
    }
  }
  const method: string = opts.method === undefined ? 'GET' : opts.method;
  const binary: boolean = opts.binary === true;
  if (method !== 'GET' && method !== 'HEAD' && headers['Content-Type'] === undefined) {
    headers['Content-Type'] = 'application/json';
  }
  const connectTimeout: number = opts.connectTimeoutMs === undefined ? 8000 : opts.connectTimeoutMs;
  const readTimeout: number = opts.timeoutMs === undefined ? 20000 : opts.timeoutMs;
  const options: http.HttpRequestOptions = {
    method: toMethod(method),
    header: headers,
    connectTimeout: connectTimeout,
    readTimeout: readTimeout,
    expectDataType: binary ? http.HttpDataType.ARRAY_BUFFER : http.HttpDataType.STRING,
    usingCache: false
  };
  if (opts.body !== undefined && opts.body.length > 0) {
    options.extraData = opts.body;
  }
  if (opts.insecureTls === true) {
    const skip: 'skip' = 'skip';
    options.remoteValidation = skip;
  }
  if (opts.noRedirect === true) {
    options.maxRedirects = 0;
  }
  const startedAt: number = Date.now();
  try {
    const resp: http.HttpResponse = await task.request(url, options);
    const result: string | Object | ArrayBuffer = resp.result;
    let text: string = '';
    let bytes: ArrayBuffer = new ArrayBuffer(0);
    if (result instanceof ArrayBuffer) {
      bytes = result as ArrayBuffer;
      if (!binary) {
        text = utf8Decode(bytes);
      }
    } else if (typeof result === 'string') {
      text = result as string;
    } else if (result !== null && result !== undefined) {
      text = JSON.stringify(result);
    }
    const hdr: Record<string, string> = responseHeaders(resp.header);
    const out: HttpResult = {
      status: resp.responseCode as number,
      text: text,
      bytes: bytes,
      location: headerValue(hdr, 'location'),
      contentType: headerValue(hdr, 'content-type')
    };
    const line: string = method.toUpperCase() + ' ' + url + ' -> HTTP ' + out.status + ' · ' + (Date.now() - startedAt) + 'ms' +
      (binary ? ' · ' + bytes.byteLength + ' bytes' : '');
    if (binary) {
      AppLog.debug('Http', line);
    } else {
      AppLog.info('Http', line);
    }
    return out;
  } catch (e) {
    const be: BusinessError = e as BusinessError;
    const code: number = be === undefined || be === null || be.code === undefined ? 0 : be.code;
    const described: string = describeHttpError(e as Object);
    AppLog.warn('Http', method.toUpperCase() + ' ' + url + ' 失败 · ' + (Date.now() - startedAt) + 'ms · ' + described);
    throw new HttpError(described, code);
  } finally {
    try {
      task.destroy();
    } catch (e) {
      // ignore destroy failures
    }
  }
}

// HttpResponse.header is a JSON string on current OpenHarmony releases (an object on some
// builds); normalise it into a lower-case key -> value map.
function responseHeaders(header: Object): Record<string, string> {
  const out: Record<string, string> = {};
  if (header === undefined || header === null) { return out; }
  let rec: Record<string, Object> | null = null;
  if (typeof header === 'string') {
    try {
      rec = JSON.parse(header as string) as Record<string, Object>;
    } catch (e) {
      rec = null;
    }
  } else if (typeof header === 'object' && !Array.isArray(header)) {
    rec = header as Record<string, Object>;
  }
  if (rec === null) { return out; }
  const keys: string[] = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    const v: Object = rec[keys[i]];
    if (v !== undefined && v !== null) {
      out[keys[i].toLowerCase()] = typeof v === 'string' ? v as string : JSON.stringify(v);
    }
  }
  return out;
}

function headerValue(hdr: Record<string, string>, name: string): string {
  const v: string | undefined = hdr[name];
  return v === undefined ? '' : v;
}

export function utf8Decode(bytes: ArrayBuffer): string {
  try {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    return decoder.decodeToString(new Uint8Array(bytes));
  } catch (e) {
    return '';
  }
}

export async function httpJson(url: string, opts: HttpOptions): Promise<Object | null> {
  const res: HttpResult = await httpFetch(url, opts);
  if (res.status < 200 || res.status >= 300) {
    throw new Error(httpStatusMessage(res.status, res.text));
  }
  if (res.text.length === 0) {
    return null;
  }
  try {
    return JSON.parse(res.text) as Object;
  } catch (e) {
    throw new Error('服务器返回了无法解析的数据（HTTP ' + res.status + '）');
  }
}

export function httpStatusMessage(status: number, body: string): string {
  if (status === 401 || status === 403) {
    return '认证失败（HTTP ' + status + '），请检查账号、密码或 Token';
  }
  if (status === 404) {
    return '接口不存在（HTTP 404），请检查服务器地址或软件版本';
  }
  if (status >= 500) {
    return '服务器内部错误（HTTP ' + status + '）';
  }
  let detail: string = '';
  const trimmed: string = body.trim();
  if (trimmed.length > 0 && trimmed.length < 180) {
    detail = '：' + trimmed;
  }
  return '请求失败（HTTP ' + status + '）' + detail;
}

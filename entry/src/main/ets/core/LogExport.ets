// Platform glue for the diagnostic log: hilog mirror + redacted export to a user-chosen
// location through the system DocumentViewPicker (save dialog).

import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppLog, LogExportMeta, LogLevels, LogSink
} from './Log';
import { APP_NAME, APP_VERSION_NAME, APP_VERSION_CODE } from '../model/ReleaseNotes';

const DOMAIN: number = 0x0001;
const TAG: string = 'KgdPlayer';

export interface LogExportResult {
  ok: boolean;
  cancelled: boolean;
  message: string;
  fileName: string;
}

class HilogSink implements LogSink {
  write(level: string, tag: string, message: string): void {
    try {
      if (level === LogLevels.ERROR) {
        hilog.error(DOMAIN, TAG, '%{public}s: %{public}s', tag, message);
      } else if (level === LogLevels.WARN) {
        hilog.warn(DOMAIN, TAG, '%{public}s: %{public}s', tag, message);
      } else if (level === LogLevels.DEBUG) {
        hilog.debug(DOMAIN, TAG, '%{public}s: %{public}s', tag, message);
      } else {
        hilog.info(DOMAIN, TAG, '%{public}s: %{public}s', tag, message);
      }
    } catch (e) {
      // hilog mirroring is best-effort.
    }
  }
}

export function installLogSink(): void {
  try {
    AppLog.setSink(new HilogSink());
  } catch (e) {
    // ignore
  }
}

function pad2(v: number): string {
  return v < 10 ? '0' + v : '' + v;
}

export function buildLogFileName(now: Date): string {
  const stamp: string = now.getFullYear() + pad2(now.getMonth() + 1) + pad2(now.getDate()) + '-' +
    pad2(now.getHours()) + pad2(now.getMinutes()) + pad2(now.getSeconds());
  return 'KgdPlayer-log-' + stamp + '.log';
}

export function buildLogExportMeta(): LogExportMeta {
  let device: string = '';
  try {
    const model: string = deviceInfo.productModel === undefined ? '' : deviceInfo.productModel;
    const os: string = deviceInfo.osFullName === undefined ? '' : deviceInfo.osFullName;
    const api: string = deviceInfo.sdkApiVersion === undefined ? '' : `${deviceInfo.sdkApiVersion}`;
    const bits: string[] = [];
    if (os.length > 0) { bits.push(os); }
    if (model.length > 0) { bits.push(model); }
    if (api.length > 0) { bits.push('API ' + api); }
    device = bits.join(' · ');
  } catch (e) {
    device = '';
  }
  const meta: LogExportMeta = {
    appName: APP_NAME,
    version: APP_VERSION_NAME,
    versionCode: APP_VERSION_CODE,
    platform: 'KaihongOS 桌面 x86_64（OpenHarmony Stage 模型）',
    device: device,
    note: '本文件由 KgdPlayer 自动生成并已脱敏：API Key、Token、密码、Authorization 等认证信息、服务器地址 / 主机名与查询参数均以 *** 或 <server> 代替。'
  };
  return meta;
}

// Lets the user pick the save location (and file name) with the system document picker, then
// writes the redacted log text to the returned URI.
export async function exportLogsToUserFile(ctx: common.UIAbilityContext): Promise<LogExportResult> {
  const text: string = AppLog.exportText(buildLogExportMeta());
  const count: number = AppLog.count();
  const now: Date = new Date();
  const suggestedName: string = buildLogFileName(now);
  let uris: string[] = [];
  try {
    const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    options.newFileNames = [suggestedName];
    options.fileSuffixChoices = ['log'];
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
    uris = await documentPicker.save(options);
  } catch (e) {
    const be: BusinessError = e as BusinessError;
    const code: number = be.code === undefined ? 0 : be.code;
    const msg: string = be.message === undefined ? '无法打开保存对话框' : be.message;
    // 13900042 / 13900025 etc. are returned by the picker when the user cancels on some builds.
    if (code === 13900042 || code === 13900025) {
      return { ok: false, cancelled: true, message: '已取消导出', fileName: '' };
    }
    AppLog.warn('Export', '打开保存对话框失败：' + msg + '（' + code + '）');
    return { ok: false, cancelled: false, message: '无法打开保存对话框：' + msg, fileName: '' };
  }
  if (uris === undefined || uris === null || uris.length === 0 || uris[0].length === 0) {
    return { ok: false, cancelled: true, message: '已取消导出', fileName: '' };
  }
  const uri: string = uris[0];
  let fileName: string = suggestedName;
  const slash: number = uri.lastIndexOf('/');
  if (slash >= 0 && slash + 1 < uri.length) {
    const raw: string = uri.substring(slash + 1);
    try {
      fileName = decodeURIComponent(raw);
    } catch (e) {
      fileName = raw;
    }
  }
  let file: fileIo.File | null = null;
  try {
    file = fileIo.openSync(uri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, text);
    return { ok: true, cancelled: false, message: '已导出 ' + count + ' 条脱敏日志：' + fileName, fileName: fileName };
  } catch (e) {
    const be: BusinessError = e as BusinessError;
    const code: number = be.code === undefined ? 0 : be.code;
    const msg: string = be.message === undefined ? '写入失败' : be.message;
    AppLog.error('Export', '写入日志文件失败：' + msg + '（' + code + '）');
    return { ok: false, cancelled: false, message: '写入日志文件失败：' + msg + '（' + code + '）', fileName: fileName };
  } finally {
    if (file !== null) {
      try {
        fileIo.closeSync(file);
      } catch (e) {
        // ignore close failures
      }
    }
  }
}

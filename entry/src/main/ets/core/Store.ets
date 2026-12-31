// Persistent store backed by @kit.ArkData preferences.

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  SourceConfig, AppSettings, MediaItem, createDefaultSettings, normalizeSettings
} from '../model/Types';
import {
  PersistedWindowState, createDefaultWindowState
} from '../floating/FloatingProtocol';

const STORE_NAME: string = 'kgdplayer_store';
const KEY_SOURCES: string = 'sources';
const KEY_SETTINGS: string = 'settings';
const KEY_LOCAL_VIDEO: string = 'local_videos';
const KEY_LOCAL_AUDIO: string = 'local_audio';
const KEY_ACTIVE_SOURCE: string = 'active_source';
const KEY_WINDOW_STATE: string = 'float_window_state';

export class AppStore {
  private prefs: preferences.Preferences | null = null;

  init(context: common.Context): void {
    try {
      this.prefs = preferences.getPreferencesSync(context, { name: STORE_NAME });
    } catch (e) {
      this.prefs = null;
    }
  }

  private read(key: string, def: string): string {
    if (this.prefs === null) { return def; }
    try {
      const v: preferences.ValueType = this.prefs.getSync(key, def);
      return typeof v === 'string' ? v as string : def;
    } catch (e) {
      return def;
    }
  }

  private write(key: string, value: string): void {
    if (this.prefs === null) { return; }
    try {
      this.prefs.putSync(key, value);
      this.prefs.flush().catch((err: BusinessError) => {
        // Persistence failures are non-fatal.
      });
    } catch (e) {
      // ignore
    }
  }

  loadSources(): SourceConfig[] {
    const raw: string = this.read(KEY_SOURCES, '');
    if (raw.length === 0) { return []; }
    try {
      const parsed: SourceConfig[] = JSON.parse(raw) as SourceConfig[];
      const out: SourceConfig[] = [];
      for (let i = 0; i < parsed.length; i++) {
        const s: SourceConfig = parsed[i];
        if (s.id === undefined || s.kind === undefined || s.url === undefined) { continue; }
        out.push({
          id: s.id,
          kind: s.kind,
          name: s.name === undefined || s.name.length === 0 ? '媒体源' : s.name,
          url: s.url,
          username: s.username === undefined ? '' : s.username,
          password: s.password === undefined ? '' : s.password,
          token: s.token === undefined ? '' : s.token,
          userId: s.userId === undefined ? '' : s.userId,
          deviceId: s.deviceId === undefined || s.deviceId.length === 0 ? 'kgdplayer-desktop' : s.deviceId,
          extra: s.extra === undefined ? '' : s.extra
        });
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  saveSources(list: SourceConfig[]): void {
    this.write(KEY_SOURCES, JSON.stringify(list));
  }

  loadSettings(): AppSettings {
    const raw: string = this.read(KEY_SETTINGS, '');
    if (raw.length === 0) { return createDefaultSettings(); }
    try {
      return normalizeSettings(JSON.parse(raw) as AppSettings);
    } catch (e) {
      return createDefaultSettings();
    }
  }

  saveSettings(s: AppSettings): void {
    this.write(KEY_SETTINGS, JSON.stringify(s));
  }

  loadLocal(key: string): MediaItem[] {
    const raw: string = this.read(key, '');
    if (raw.length === 0) { return []; }
    try {
      const parsed: MediaItem[] = JSON.parse(raw) as MediaItem[];
      const out: MediaItem[] = [];
      for (let i = 0; i < parsed.length; i++) {
        if (parsed[i].id !== undefined && parsed[i].localUri !== undefined) {
          out.push(parsed[i]);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  saveLocalVideos(list: MediaItem[]): void {
    this.write(KEY_LOCAL_VIDEO, JSON.stringify(list));
  }

  saveLocalAudio(list: MediaItem[]): void {
    this.write(KEY_LOCAL_AUDIO, JSON.stringify(list));
  }

  loadActiveSourceId(): string {
    return this.read(KEY_ACTIVE_SOURCE, '');
  }

  saveActiveSourceId(id: string): void {
    this.write(KEY_ACTIVE_SOURCE, id);
  }

  // Persisted positions (global px) and lock flags of the system-level floating windows.
  loadWindowState(): PersistedWindowState {
    const def: PersistedWindowState = createDefaultWindowState();
    const raw: string = this.read(KEY_WINDOW_STATE, '');
    if (raw.length === 0) { return def; }
    try {
      const p: PersistedWindowState = JSON.parse(raw) as PersistedWindowState;
      if (p === null || p === undefined) { return def; }
      def.hasBar = p.hasBar === true;
      def.hasLyric = p.hasLyric === true;
      def.barX = typeof p.barX === 'number' && !isNaN(p.barX) ? p.barX : 0;
      def.barY = typeof p.barY === 'number' && !isNaN(p.barY) ? p.barY : 0;
      def.lyricX = typeof p.lyricX === 'number' && !isNaN(p.lyricX) ? p.lyricX : 0;
      def.lyricY = typeof p.lyricY === 'number' && !isNaN(p.lyricY) ? p.lyricY : 0;
      def.barLocked = p.barLocked === true;
      def.lyricLocked = p.lyricLocked === true;
      return def;
    } catch (e) {
      return def;
    }
  }

  saveWindowState(state: PersistedWindowState): void {
    try {
      this.write(KEY_WINDOW_STATE, JSON.stringify(state));
    } catch (e) {
      // ignore
    }
  }
}

// Provider contract shared by every media-source client.

import {
  MediaItem, HomeFeed, SourceConfig, PlaybackDescriptor, PlaybackReport, LibraryInfo
} from '../model/Types';
import { LyricLine } from './Lrc';

export interface MediaClient {
  source: SourceConfig;

  // Establish or refresh the session; resolves when the client is ready to use.
  login(force: boolean): Promise<void>;

  // Home feed: continue watching, recently added and the library list.
  home(): Promise<HomeFeed>;

  // Libraries of the active source (without loading the whole home feed).
  libraries(): Promise<LibraryInfo[]>;

  // Every song known to the source (used by the music "全部歌曲" view; empty when unsupported).
  allSongs(): Promise<MediaItem[]>;

  // Library children — series, season, artist or album.
  children(item: MediaItem): Promise<MediaItem[]>;

  // Short "newest first" preview of one library for the home page shelves (at most `limit`
  // items). Music libraries return an empty list: music has its own tab.
  preview(lib: LibraryInfo, limit: number): Promise<MediaItem[]>;

  // Fill in missing artist artwork for the visible list slice. Navidrome artists without an
  // artist image fall back to the cover of their first album; other clients return the list
  // unchanged. Always resolves to a list of the same length.
  fillArtistCovers(items: MediaItem[]): Promise<MediaItem[]>;

  // Full-text search within the source.
  search(query: string): Promise<MediaItem[]>;

  // Resolve a playable stream (direct, or server-side transcode when requested). startMs is
  // the desired media position (ms); providers with position-aware transcode negotiation
  // (Emby / Jellyfin PlaybackInfo StartTimeTicks) use it to start the server transcode at
  // that point and report it back via PlaybackDescriptor.startOffsetMs.
  playback(item: MediaItem, transcode: boolean, startMs?: number): Promise<PlaybackDescriptor>;

  // Fetch lyrics for a music item (empty when the provider has none).
  lyrics(item: MediaItem): Promise<LyricLine[]>;

  // Report playback progress / start / stop back to the server (best effort).
  report(report: PlaybackReport): Promise<void>;
}

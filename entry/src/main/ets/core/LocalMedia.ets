// Local file picking and metadata inspection for videos and music.

import { picker, fileIo } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { common } from '@kit.AbilityKit';
import { MediaItem, Kinds } from '../model/Types';
import { localUriTail, titleFromFileName, guessKindFromName } from './ApiParsing';

export async function pickLocalFiles(uiContext: common.Context, wantAudio: boolean): Promise<string[]> {
  if (wantAudio) {
    const audioPicker: picker.AudioViewPicker = new picker.AudioViewPicker(uiContext);
    const audioOpts: picker.AudioSelectOptions = new picker.AudioSelectOptions();
    audioOpts.maxSelectNumber = 100;
    return await audioPicker.select(audioOpts);
  }
  const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(uiContext);
  const docOpts: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
  docOpts.maxSelectNumber = 100;
  docOpts.fileSuffixFilters = [
    '视频文件|.mp4,.mkv,.mov,.avi,.wmv,.flv,.ts,.m2ts,.mts,.webm,.m4v,.mpg,.mpeg,.rmvb,.rm,.3gp,.vob,.ogv,.asf,.f4v',
    '音频文件|.mp3,.flac,.wav,.aac,.m4a,.ogg,.oga,.opus,.ape,.wv,.dsf,.dff,.aiff,.aif,.wma,.amr,.mka'
  ];
  return await docPicker.select(docOpts);
}

export async function inspectLocalFile(uri: string, kindHint: string): Promise<MediaItem> {
  const fileName: string = localUriTail(uri);
  let kind: string = kindHint.length > 0 ? kindHint : guessKindFromName(fileName);
  const item: MediaItem = {
    id: 'local:' + uri,
    sourceId: 'local',
    kind: kind,
    title: titleFromFileName(fileName),
    subtitle: '本地文件',
    overview: '',
    poster: '',
    backdrop: '',
    rating: 0,
    year: '',
    durationMs: 0,
    extra: 'local',
    parentId: '',
    index: 0,
    progress: 0,
    transcodable: false,
    localUri: uri,
    fileName: fileName,
    tag: 'local'
  };
  let fd: number = -1;
  let extractor: media.AVMetadataExtractor | null = null;
  try {
    const file: fileIo.File = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    fd = file.fd;
    const stat: fileIo.Stat = fileIo.statSync(fd);
    extractor = await media.createAVMetadataExtractor();
    const src: media.AVFileDescriptor = { fd: fd, offset: 0, length: stat.size };
    extractor.fdSrc = src;
    const meta: media.AVMetadata = await extractor.fetchMetadata();
    const title: string = meta.title === undefined ? '' : meta.title;
    const artist: string = meta.artist === undefined ? '' : meta.artist;
    const album: string = meta.album === undefined ? '' : meta.album;
    if (title.length > 0) { item.title = title; }
    const subParts: string[] = [];
    if (artist.length > 0) { subParts.push(artist); }
    if (album.length > 0) { subParts.push(album); }
    if (subParts.length > 0) { item.subtitle = subParts.join(' · '); }
    const dur: string = meta.duration === undefined ? '' : meta.duration;
    const durNum: number = parseInt(dur, 10);
    if (!isNaN(durNum) && durNum > 0) { item.durationMs = durNum; }
    const hasVideo: string = meta.hasVideo === undefined ? '' : meta.hasVideo;
    const hasAudio: string = meta.hasAudio === undefined ? '' : meta.hasAudio;
    if (hasAudio === 'yes' && hasVideo !== 'yes' && kind !== Kinds.VIDEO) {
      kind = Kinds.SONG;
    } else if (hasVideo === 'yes' && kind === Kinds.SONG && kindHint.length === 0) {
      // Keep the extension-based guess for audio containers; only override when the file clearly has video
      // and was not explicitly picked as music.
      kind = Kinds.SONG;
    }
    item.kind = kind;
    const mime: string = meta.mimeType === undefined ? '' : meta.mimeType;
    if (mime.length > 0) { item.tag = mime; }
  } catch (e) {
    // Metadata extraction is best effort; fall back to the file name.
  } finally {
    if (extractor !== null) {
      try {
        await extractor.release();
      } catch (e) {
        // ignore
      }
    }
    if (fd >= 0) {
      try {
        fileIo.closeSync(fd);
      } catch (e) {
        // ignore
      }
    }
  }
  return item;
}

export async function inspectManyLocalFiles(uris: string[], kindHint: string): Promise<MediaItem[]> {
  const out: MediaItem[] = [];
  for (let i = 0; i < uris.length; i++) {
    const item: MediaItem = await inspectLocalFile(uris[i], kindHint);
    out.push(item);
  }
  return out;
}

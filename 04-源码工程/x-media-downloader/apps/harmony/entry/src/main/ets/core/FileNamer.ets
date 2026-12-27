import { UnifiedMediaItem, isVideoKind, MediaKind } from './Models';

export class FileNamer {
  static batchTimeString(date: Date): string {
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    return `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}_${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`;
  }

  static sanitizeToken(s: string): string {
    const cleaned = s.replace(/[^A-Za-z0-9_\-x.]/g, '');
    return cleaned.length > 0 ? cleaned : 'media';
  }

  static sanitizeId(s: string): string {
    const digits = s.replace(/[^0-9]/g, '');
    return digits.length > 0 ? digits.substring(0, 25) : '0';
  }

  static makeFileName(item: UnifiedMediaItem, batchItems: UnifiedMediaItem[], createdAt: Date, actualExt?: string): string {
    const t = FileNamer.batchTimeString(createdAt);
    const videos = batchItems.filter((it: UnifiedMediaItem) => isVideoKind(it.kind));
    const images = batchItems.filter((it: UnifiedMediaItem) => it.kind === MediaKind.Image);
    const isVideo = isVideoKind(item.kind);
    const tweetId = FileNamer.sanitizeId(item.tweetId);

    let core = '';
    let ext = 'mp4';
    if (isVideo) {
      const q = FileNamer.sanitizeToken(item.quality.replace(/×/g, 'x'));
      if (videos.length <= 1) {
        core = `twitter_${tweetId}_${q}_${t}`;
      } else {
        const vi = item.videoIndex ?? 1;
        core = `twitter_${tweetId}_v${vi}_${q}_${t}`;
      }
      ext = 'mp4';
    } else {
      const rawExt = (actualExt !== undefined ? actualExt : item.format).toLowerCase();
      ext = ['jpg', 'jpeg', 'png', 'webp'].indexOf(rawExt) >= 0 ? (rawExt === 'jpeg' ? 'jpg' : rawExt) : 'jpg';
      const ii = item.imageIndex ?? 1;
      if (images.length <= 1 && videos.length === 0) {
        core = `twitter_${tweetId}_orig_${t}`;
      } else {
        core = `twitter_${tweetId}_img${ii}_orig_${t}`;
      }
    }
    let name = FileNamer.sanitizeToken(core) + '.' + ext;
    if (name.length > 200) {
      name = name.substring(0, 190) + '.' + ext;
    }
    return name;
  }

  static uniquified(name: string, exists: (n: string) => boolean): string {
    if (!exists(name)) return name;
    const dot = name.lastIndexOf('.');
    const stem = dot >= 0 ? name.substring(0, dot) : name;
    const ext = dot >= 0 ? name.substring(dot + 1) : '';
    let i = 1;
    while (i < 10000) {
      const cand = ext.length > 0 ? `${stem}_${i}.${ext}` : `${stem}_${i}`;
      if (!exists(cand)) return cand;
      i++;
    }
    return name;
  }
}

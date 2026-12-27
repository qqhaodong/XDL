import {
  UnifiedMediaItem, MediaKind, SourceKind, DomMediaItem, VideoGroup, ParseBundle,
  makeDedupeKey, isItemSelectable, itemDedupeKey
} from '../core/Models';
import { RangeSupport } from '../core/RangeSupport';

export interface AssembleOutcome {
  items: UnifiedMediaItem[];
  usedPureImagePath: boolean;
  parseErrorMessage: string;
}

export class MediaAssembler {
  static build(
    tweetId: string,
    tweetUrl: string,
    domItems: DomMediaItem[],
    videoDomCount: number,
    originTab: string,
    defaultQuality: string,
    activeDedupeKeys: Map<string, boolean>,
    downloadedDedupeKeys: Map<string, boolean>,
    parseBundle?: ParseBundle,
    parseFailureMessage?: string
  ): AssembleOutcome {
    let hasVideoDom = videoDomCount > 0;
    for (let i = 0; i < domItems.length; i++) {
      if (domItems[i].type === 'video') { hasVideoDom = true; break; }
    }

    const decorate = (item: UnifiedMediaItem): void => {
      item.inActiveQueue = activeDedupeKeys.has(itemDedupeKey(item));
      item.downloadedBefore = downloadedDedupeKeys.has(itemDedupeKey(item));
      if (!isItemSelectable(item)) {
        item.defaultChecked = false;
      } else if (item.downloadedBefore) {
        item.defaultChecked = true;
      }
    };

    const makeImageItem = (d: DomMediaItem, seqIdx: number): UnifiedMediaItem => {
      const urls = RangeSupport.pbsUrls(d.urlOrig ?? d.baseUrl ?? d.previewUrl ?? '');
      const fmtParts = urls[2].split('format=');
      const ext = fmtParts[fmtParts.length - 1].split('&')[0];
      const item: UnifiedMediaItem = {
        id: `${Date.now()}_${Math.random().toString(36).substring(2, 10)}_${seqIdx}`,
        tweetId: tweetId,
        tweetUrl: tweetUrl,
        kind: MediaKind.Image,
        videoIndex: undefined,
        imageIndex: d.imageIndex ?? (seqIdx + 1),
        imageMediaKey: d.imageMediaKey !== undefined && d.imageMediaKey.length > 0 ? d.imageMediaKey : (urls[0].length > 0 ? urls[0] : undefined),
        mediaOrder: d.mediaOrder ?? (seqIdx + 1),
        quality: 'orig',
        qualityLabel: '原图',
        format: ext,
        width: d.width ?? 0,
        height: d.height ?? 0,
        remoteUrl: urls[2],
        thumbRemoteUrl: d.previewUrl ?? urls[4],
        previewUrl: d.previewUrl ?? urls[4],
        urlLarge: d.urlLarge ?? urls[3],
        sourceKind: d.sourceKind === 'quoted' ? SourceKind.Quoted : SourceKind.SelfMedia,
        originTab: originTab,
        isFailed: false,
        errorMessage: '',
        inActiveQueue: false,
        downloadedBefore: false,
        defaultChecked: true
      };
      decorate(item);
      return item;
    };

    if (!hasVideoDom) {
      const list: UnifiedMediaItem[] = [];
      let seq = 0;
      for (let i = 0; i < domItems.length; i++) {
        if (domItems[i].type === 'image') {
          list.push(makeImageItem(domItems[i], seq));
          seq++;
        }
      }
      return { items: list, usedPureImagePath: true, parseErrorMessage: '' };
    }

    // Video(s) present -> combine images (always ready from DOM) + per-group videos from ParseBundle
    const sortedDom = domItems.slice().sort((a: DomMediaItem, b: DomMediaItem) => (a.mediaOrder ?? 0) - (b.mediaOrder ?? 0));
    const list: UnifiedMediaItem[] = [];
    let imgSeq = 0;
    let vidSeq = 0;

    for (let i = 0; i < sortedDom.length; i++) {
      const d = sortedDom[i];
      if (d.type === 'image') {
        list.push(makeImageItem(d, imgSeq));
        imgSeq++;
      } else {
        vidSeq++;
        const vi = d.videoIndex ?? vidSeq;
        const group = parseBundle?.groupFor(vi);
        const fallbackPoster = d.posterUrl !== undefined && d.posterUrl.length > 0 ? d.posterUrl : undefined;
        const chosen = group?.variantForQuality(defaultQuality);

        if (group !== undefined && chosen !== undefined) {
          const kind = d.kindGuess === 'gif' ? MediaKind.Gif : MediaKind.Video;
          const poster = group.thumbnail !== undefined && group.thumbnail.length > 0 ? group.thumbnail : fallbackPoster;
          const item: UnifiedMediaItem = {
            id: `${Date.now()}_${Math.random().toString(36).substring(2, 10)}_v${vi}`,
            tweetId: tweetId,
            tweetUrl: tweetUrl,
            kind: kind,
            videoIndex: vi,
            imageIndex: undefined,
            imageMediaKey: undefined,
            mediaOrder: d.mediaOrder ?? (list.length + 1),
            quality: chosen.quality,
            qualityLabel: VideoGroup.variantQualityDisplay(chosen),
            format: 'mp4',
            width: chosen.width ?? (d.width ?? d.domWidth ?? 0),
            height: chosen.height ?? (d.height ?? d.domHeight ?? 0),
            remoteUrl: chosen.url,
            thumbRemoteUrl: poster,
            previewUrl: poster,
            urlLarge: undefined,
            sourceKind: d.sourceKind === 'quoted' ? SourceKind.Quoted : SourceKind.SelfMedia,
            originTab: originTab,
            isFailed: false,
            errorMessage: '',
            inActiveQueue: false,
            downloadedBefore: false,
            defaultChecked: true
          };
          decorate(item);
          list.push(item);
        } else {
          const item: UnifiedMediaItem = {
            id: `${Date.now()}_fail_${vi}_${i}`,
            tweetId: tweetId,
            tweetUrl: tweetUrl,
            kind: MediaKind.Video,
            videoIndex: vi,
            imageIndex: undefined,
            imageMediaKey: undefined,
            mediaOrder: d.mediaOrder ?? (list.length + 1),
            quality: 'failed',
            qualityLabel: '解析失败',
            format: 'mp4',
            width: d.width ?? d.domWidth ?? 0,
            height: d.height ?? d.domHeight ?? 0,
            remoteUrl: '',
            thumbRemoteUrl: fallbackPoster,
            previewUrl: fallbackPoster,
            urlLarge: undefined,
            sourceKind: d.sourceKind === 'quoted' ? SourceKind.Quoted : SourceKind.SelfMedia,
            originTab: originTab,
            isFailed: true,
            errorMessage: parseFailureMessage ?? '视频暂时无法解析',
            inActiveQueue: false,
            downloadedBefore: false,
            defaultChecked: false
          };
          list.push(item);
        }
      }
    }

    return { items: list, usedPureImagePath: false, parseErrorMessage: parseFailureMessage ?? '' };
  }
}

import { AppConstants } from './AppConstants';

export enum MediaKind {
  Video = 'video',
  Gif = 'gif',
  Image = 'image'
}

export enum SourceKind {
  SelfMedia = 'self',
  Quoted = 'quoted'
}

export enum TaskStatus {
  Queued = 'queued',
  Downloading = 'downloading',
  Paused = 'paused',
  WaitingWifi = 'waitingWifi',
  Preparing = 'preparing',
  Saving = 'saving',
  PendingAuth = 'pendingAuth',
  Failed = 'failed',
  Completed = 'completed'
}

export enum PauseReason {
  User = 'user',
  AutoStartOff = 'autoStartOff',
  Wifi = 'wifi',
  Network = 'network',
  System = 'system',
  SystemRestart = 'systemRestart'
}

export function isVideoKind(k: MediaKind): boolean {
  return k === MediaKind.Video || k === MediaKind.Gif;
}

export function kindBadge(k: MediaKind): string {
  switch (k) {
    case MediaKind.Video: return '视频';
    case MediaKind.Gif: return '动图';
    default: return '图片';
  }
}

export class VideoVariant {
  mediaIndex: number = 1;
  label: string = '';
  quality: string = '';
  width: number | undefined = undefined;
  height: number | undefined = undefined;
  format: string = 'mp4';
  url: string = '';
  isBest: boolean = false;
}

export function variantScore(v: VideoVariant): number[] {
  const w = v.width ?? 0;
  const h = v.height ?? 0;
  return [w * h, h, w];
}

export function higherVariant(a: VideoVariant, b: VideoVariant): boolean {
  const sa = variantScore(a);
  const sb = variantScore(b);
  if (sa[0] !== sb[0]) return sa[0] > sb[0];
  if (sa[1] !== sb[1]) return sa[1] > sb[1];
  return sa[2] > sb[2];
}

export class VideoGroup {
  mediaIndex: number = 1;
  thumbnail: string | undefined = undefined;
  variants: VideoVariant[] = [];

  best(): VideoVariant | undefined {
    if (this.variants.length === 0) return undefined;
    let bestItem = this.variants[0];
    for (let i = 1; i < this.variants.length; i++) {
      if (higherVariant(this.variants[i], bestItem)) bestItem = this.variants[i];
    }
    return bestItem;
  }

  bestURL(): string | undefined {
    return this.best()?.url;
  }

  variantForQuality(pref: string): VideoVariant | undefined {
    if (this.variants.length === 0) return undefined;
    const q = pref.trim().toLowerCase();
    const sorted = this.variants.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : (higherVariant(b, a) ? 1 : 0));
    if (q === '' || q === 'best' || q === 'highest' || q === 'max' || q === 'source') {
      return sorted[0];
    }
    if (q === 'worst' || q === 'lowest' || q === 'min') {
      return sorted[sorted.length - 1];
    }
    for (let i = 0; i < this.variants.length; i++) {
      const v = this.variants[i];
      if (v.label.toLowerCase() === q || v.quality.toLowerCase() === q) return v;
    }
    const numText = q.endsWith('p') ? q.substring(0, q.length - 1) : q;
    if (/^\d{3,4}$/.test(numText)) {
      const num = parseInt(numText, 10);
      const exact = this.variants.filter((v: VideoVariant) => v.height === num || v.width === num);
      if (exact.length > 0) {
        const es = exact.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : 1);
        return es[0];
      }
      const notTaller = this.variants.filter((v: VideoVariant) => (v.height ?? 0) <= num);
      if (notTaller.length > 0) {
        const ns = notTaller.slice().sort((a: VideoVariant, b: VideoVariant) => higherVariant(a, b) ? -1 : 1);
        return ns[0];
      }
      return sorted[sorted.length - 1];
    }
    return sorted[0];
  }

  static variantQualityDisplay(v: VideoVariant): string {
    const w = v.width ?? 0;
    const h = v.height ?? 0;
    if (w > 0 && h > 0) return `${w}×${h}`;
    return v.quality.length > 0 ? v.quality : 'MP4';
  }
}

export class ParseBundle {
  tweetId: string = '';
  tweetUrl: string = '';
  groups: VideoGroup[] = [];
  fetchedAt: number = 0;
  cached: boolean = false;
  elapsedMs: number = 0;

  mediaCount(): number { return this.groups.length; }

  groupFor(mediaIndex: number): VideoGroup | undefined {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].mediaIndex === mediaIndex) return this.groups[i];
    }
    return undefined;
  }
}

export class ParseError extends Error {
  code: string;
  httpStatus: number;

  constructor(code: string, message: string, httpStatus: number = 0) {
    super(message);
    this.name = 'ParseError';
    this.code = code;
    this.httpStatus = httpStatus;
  }
}

export interface UnifiedMediaItem {
  id: string;
  tweetId: string;
  tweetUrl: string;
  kind: MediaKind;
  videoIndex: number | undefined;
  imageIndex: number | undefined;
  imageMediaKey: string | undefined;
  mediaOrder: number;
  quality: string;
  qualityLabel: string;
  format: string;
  width: number;
  height: number;
  remoteUrl: string;
  thumbRemoteUrl: string | undefined;
  previewUrl: string | undefined;
  urlLarge: string | undefined;
  sourceKind: SourceKind;
  originTab: string;
  isFailed: boolean;
  errorMessage: string;
  inActiveQueue: boolean;
  downloadedBefore: boolean;
  defaultChecked: boolean;
}

export function makeDedupeKey(tweetId: string, kind: MediaKind, videoIndex: number | undefined, imageMediaKey: string | undefined, quality: string): string {
  const mid = videoIndex !== undefined ? `v${videoIndex}` : `img_${imageMediaKey ?? ''}`;
  return `${tweetId}|${kind}|${mid}|${quality}`;
}

export function itemDedupeKey(it: UnifiedMediaItem): string {
  return makeDedupeKey(it.tweetId, it.kind, it.videoIndex, it.imageMediaKey, it.quality);
}

export function isItemSelectable(it: UnifiedMediaItem): boolean {
  return !it.isFailed && !it.inActiveQueue;
}

export interface DomMediaItem {
  type: string;
  isQuote?: boolean;
  tweetId?: string;
  tweetUrl?: string;
  imageMediaKey?: string;
  baseUrl?: string;
  urlOrig?: string;
  urlLarge?: string;
  previewUrl?: string;
  posterUrl?: string;
  domWidth?: number;
  domHeight?: number;
  width?: number;
  height?: number;
  kindGuess?: string;
  mediaOrder?: number;
  videoIndex?: number;
  imageIndex?: number;
  sourceKind?: string;
}

export interface ImageSequenceItem {
  urlOrig: string;
  urlLarge: string;
  previewUrl: string;
  imageMediaKey: string;
  imageIndex: number;
  mediaOrder: number;
  localUri: string | undefined;
}

export class DownloadTask {
  id: string = '';
  dedupeKey: string = '';
  tweetId: string = '';
  tweetUrl: string = '';
  kind: MediaKind = MediaKind.Video;
  videoIndex: number | undefined = undefined;
  imageMediaKey: string | undefined = undefined;
  mediaOrder: number = 1;
  fileName: string = '';
  quality: string = '';
  qualityLabel: string = '';
  format: string = 'mp4';
  width: number | undefined = undefined;
  height: number | undefined = undefined;
  remoteUrl: string = '';
  sourceKind: SourceKind = SourceKind.SelfMedia;
  originTab: string = 'home';
  thumbLocalPath: string | undefined = undefined;
  thumbRemoteUrl: string | undefined = undefined;
  totalBytes: number = -1;
  downloadedBytes: number = 0;
  status: TaskStatus = TaskStatus.Paused;
  pauseReason: PauseReason | undefined = undefined;
  pendingSave: boolean = false;
  errorCode: string | undefined = undefined;
  errorMessage: string | undefined = undefined;
  createdAt: number = 0;
  completedAt: number | undefined = undefined;
  destType: string | undefined = undefined;
  destRef: string | undefined = undefined;
  fileSizeSaved: number | undefined = undefined;
  lastPlayPositionMs: number = 0;
  batchId: string = '';
  originUserId: string = '';

  isCompleted(): boolean { return this.status === TaskStatus.Completed; }

  isActiveInQueue(): boolean { return AppConstants.activeStatuses.indexOf(this.status) >= 0; }

  canPause(): boolean {
    return this.status === TaskStatus.Queued || this.status === TaskStatus.Downloading || this.status === TaskStatus.Preparing;
  }

  canResumeOrRetry(): boolean {
    return this.status === TaskStatus.Paused || this.status === TaskStatus.WaitingWifi || this.status === TaskStatus.Failed;
  }

  progressFraction(): number {
    if (this.totalBytes <= 0) return 0;
    return Math.min(1, Math.max(0, this.downloadedBytes / this.totalBytes));
  }

  progressPercentText(): string {
    if (this.totalBytes <= 0) return '0%';
    return `${Math.floor(this.progressFraction() * 100)}%`;
  }

  static byteString(bytes: number): string {
    if (bytes < 0) return '--';
    if (bytes < 1024) return `${bytes} B`;
    const kb = bytes / 1024.0;
    if (kb < 1024) return `${kb.toFixed(2)} KB`;
    const mb = kb / 1024.0;
    if (mb < 1024) return `${mb.toFixed(2)} MB`;
    return `${(mb / 1024.0).toFixed(2)} GB`;
  }

  sizeText(): string {
    const done = DownloadTask.byteString(this.downloadedBytes);
    const total = this.totalBytes > 0 ? DownloadTask.byteString(this.totalBytes) : '--';
    return `${done} / ${total}`;
  }

  statusText(): string {
    switch (this.status) {
      case TaskStatus.Queued: return '排队中';
      case TaskStatus.Downloading: return '下载中';
      case TaskStatus.Preparing: return '准备中';
      case TaskStatus.Saving: return '保存中…';
      case TaskStatus.PendingAuth: return '待保存授权';
      case TaskStatus.WaitingWifi: return '等待 Wi-Fi';
      case TaskStatus.Paused: return this.pauseReason === PauseReason.AutoStartOff ? '已暂停（待手动开始）' : '已暂停';
      case TaskStatus.Failed: return this.pendingSave ? '保存失败' : '下载失败';
      default: return '已完成';
    }
  }

  static formatMinuteTime(epochMs: number | undefined): string {
    if (epochMs === undefined) return '--';
    const d = new Date(epochMs);
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }
}

export class AppSettings {
  autoDownload: boolean = AppConstants.autoDownloadDefault;
  defaultQuality: string = AppConstants.defaultQualityDefault;
  maxConcurrentDownloads: number = AppConstants.maxConcurrentDownloadsDefault;
  threadsPerDownload: number = 0; // 0 = 智能分配
  wifiOnly: boolean = AppConstants.wifiOnlyDefault;
  downloadSeg: string = 'active';
  devSimulateUpstreamFailure: boolean = false;
  harmonyRootDirUri: string = '';
  harmonyUsingSubDir: boolean = true;
}

// Bridge DTOs (strict typed for ArkTS no-any rules)
export interface BridgeContextInfo {
  url?: string;
  contextKey?: string;
  originTab?: string;
  scrollTop?: number;
}

export interface BridgeParams {
  tweetId?: string;
  tweetUrl?: string;
  isQuote?: boolean;
  items?: DomMediaItem[];
  images?: ImageInputItem[];
  videoDomCount?: number;
  videoIndex?: number;
  tappedIndex?: number;
  posterUrl?: string;
  domWidth?: number;
  domHeight?: number;
  context?: BridgeContextInfo;
  url?: string;
  title?: string;
  canGoBack?: boolean;
  contextKey?: string;
  subTab?: string;
  originTab?: string;
  reason?: string;
  method?: string;
  anchorTweetId?: string;
  anchorOffsetY?: number;
  scrollTop?: number;
  scrollLocked?: boolean;
  reusedLastGood?: boolean;
  renderedCount?: number;
  meta?: SnapshotMeta;
  transferId?: string;
  seq?: number;
  totalChunks?: number;
  bodyChunk?: string;
  operationName?: string;
  bizParamsCanonical?: string;
  cursor?: string;
  pageKind?: string;
  tweetIds?: string[];
}

export interface ImageInputItem {
  urlOrig?: string;
  urlLarge?: string;
  previewUrl?: string;
  imageIndex?: number;
  mediaOrder?: number;
}

export interface SnapshotMeta {
  contextKey?: string;
  operationName?: string;
  bizParamsCanonical?: string;
  cursor?: string;
  requestUrlNoQueryAuth?: string;
}

export interface BridgeEnvelope {
  v?: number;
  id?: string;
  method?: string;
  origin?: string;
  ts?: number;
  params?: BridgeParams;
}

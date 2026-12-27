import { AppConstants } from '../core/AppConstants';
import { PlayOrientation, PlayerOrientationPolicy } from '../core/OrientationPolicy';
import { DownloadTask } from '../core/Models';

export enum PlayerPhase {
  Loading = 'loading',
  Buffering = 'buffering',
  Playing = 'playing',
  Paused = 'paused',
  Error = 'error'
}

export class PlayerItem {
  id: string;
  title: string;
  videoIndex: number; // 1..N within owner video scope -> maps to media_index
  width: number;
  height: number;
  posterUrl: string | undefined;
  localTask: DownloadTask | undefined;
  localFileUri: string | undefined;
  directCdnUrl: string | undefined;
  quality: string;
  tweetId: string;
  tweetUrl: string;
  originTab: string;

  constructor(
    id: string,
    title: string,
    videoIndex: number,
    width: number,
    height: number,
    posterUrl: string | undefined,
    localTask: DownloadTask | undefined,
    localFileUri: string | undefined,
    directCdnUrl: string | undefined,
    quality: string,
    tweetId: string,
    tweetUrl: string,
    originTab: string
  ) {
    this.id = id;
    this.title = title;
    this.videoIndex = videoIndex;
    this.width = width;
    this.height = height;
    this.posterUrl = posterUrl;
    this.localTask = localTask;
    this.localFileUri = localFileUri;
    this.directCdnUrl = directCdnUrl;
    this.quality = quality;
    this.tweetId = tweetId;
    this.tweetUrl = tweetUrl;
    this.originTab = originTab;
  }

  isLocalSource(): boolean { return this.localTask !== undefined || (this.localFileUri !== undefined && this.localFileUri.length > 0); }
}

export class PlayerSessionModel {
  readonly sessionId: string = `ps_${Date.now()}_${Math.floor(Math.random() * 10000)}`;
  items: PlayerItem[];
  index: number = 0;

  landscapeMode: boolean = false;
  manualOrientation: PlayOrientation | undefined = undefined;
  firstFrameCorrected: boolean = false;

  phase: PlayerPhase = PlayerPhase.Loading;
  errorMessage: string = '';
  reasonText: string = '';
  positionMs: number = 0;
  durationMs: number = 0;
  isMuted: boolean = false;
  rateValue: number = 1.0;
  controlsVisible: boolean = true;

  isClosing: boolean = false;
  lastPlayPositionMs: number = 0;

  onStateChanged: (() => void) | undefined = undefined;
  onApplyLandscapeOrientation: ((landscape: boolean) => void) | undefined = undefined;
  onRequestLoadAndPlay: ((item: PlayerItem, resumePositionMs: number) => void) | undefined = undefined;
  onRequestReleaseEngine: (() => void) | undefined = undefined;
  onCloseSequenceRequested: (() => void) | undefined = undefined;

  constructor(items: PlayerItem[], initialVideoIndex: number) {
    this.items = items;
    let idx = 0;
    for (let i = 0; i < items.length; i++) {
      if (items[i].videoIndex === initialVideoIndex) { idx = i; break; }
    }
    this.index = idx;
    if (items.length > 0) {
      const cur = items[idx];
      const decision = PlayerOrientationPolicy.decide(undefined, cur.width, cur.height);
      this.landscapeMode = cur.width > 0 && cur.height > 0 ? decision.landscapeMode : false;
      this.reasonText = cur.width > 0 && cur.height > 0 ? decision.reasonText : '正在准备播放';
    }
  }

  currentItem(): PlayerItem | undefined {
    if (this.index < 0 || this.index >= this.items.length) return undefined;
    return this.items[this.index];
  }

  engineName(): string { return AppConstants.harmonyEngineName; } // CcPlayer + Ijk

  manualToggleButtonTitle(): string {
    return this.landscapeMode ? '⇄ 竖屏' : '⇄ 横屏';
  }

  hasMultipleVideos(): boolean { return this.items.length > 1; }

  closeOnce(): void {
    // Always notify close sequence (never swallow repeat clicks on isClosing so a failed first close can always be retried)
    this.isClosing = true;
    if (this.onCloseSequenceRequested !== undefined) this.onCloseSequenceRequested();
  }

  notifyState(): void {
    if (this.onStateChanged !== undefined) this.onStateChanged();
  }

  applyAutoOrientation(): void {
    const item = this.currentItem();
    if (item === undefined) return;
    const decision = PlayerOrientationPolicy.decide(this.manualOrientation, item.width, item.height);
    this.setLandscapeMode(decision.landscapeMode, decision.reasonText);
  }

  setLandscapeMode(landscape: boolean, reason: string): void {
    this.landscapeMode = landscape;
    this.reasonText = reason;
    if (this.onApplyLandscapeOrientation !== undefined) this.onApplyLandscapeOrientation(landscape);
    this.notifyState();
  }

  toggleManualOrientation(): void {
    const target: PlayOrientation = this.landscapeMode ? PlayOrientation.Portrait : PlayOrientation.Landscape;
    this.manualOrientation = target;
    this.applyAutoOrientation();
  }

  switchToVideo(newIndex: number): void {
    if (newIndex < 0 || newIndex >= this.items.length || newIndex === this.index) return;
    if (this.onRequestReleaseEngine !== undefined) this.onRequestReleaseEngine(); // Stop old stream without closing player
    this.index = newIndex;
    this.manualOrientation = undefined; // O6 red line: switching video clears manual orientation override
    this.firstFrameCorrected = false;
    this.positionMs = 0;
    this.lastPlayPositionMs = 0;
    this.phase = PlayerPhase.Loading;
    this.errorMessage = '';
    this.applyAutoOrientation();
    const item = this.currentItem();
    if (item !== undefined && this.onRequestLoadAndPlay !== undefined) {
      this.onRequestLoadAndPlay(item, 0);
    }
    this.notifyState();
  }

  nextVideo(): void { if (this.index + 1 < this.items.length) this.switchToVideo(this.index + 1); }
  previousVideo(): void { if (this.index - 1 >= 0) this.switchToVideo(this.index - 1); }

  onDecoderReportedSize(w: number, h: number): void {
    if (w <= 0 || h <= 0 || this.index < 0 || this.index >= this.items.length) return;
    const cur = this.items[this.index];
    const oldW = cur.width;
    const oldH = cur.height;
    cur.width = w;
    cur.height = h;
    // First-frame shape correction ONCE (only when manual override is not set)
    if (this.manualOrientation === undefined &&
        PlayerOrientationPolicy.shouldCorrectOnFirstFrame(this.firstFrameCorrected, oldW, oldH, w, h)) {
      this.firstFrameCorrected = true;
      this.applyAutoOrientation();
    } else if (!this.firstFrameCorrected) {
      this.firstFrameCorrected = true;
    }
    this.notifyState();
  }

  subtitleText(): string {
    const item = this.currentItem();
    const w = item !== undefined ? item.width : 0;
    const h = item !== undefined ? item.height : 0;
    const dim = w > 0 && h > 0 ? `${w}×${h} · ` : '';
    return `${dim}${this.reasonText}`;
  }
}

import { media } from '@kit.MediaKit';
import { CcPlayer, MediaSource, MediaSourceFactory, PlayerState, AudioFocusEvent } from '@seagazer/ccplayer';
import {
  IjkMediaPlayer, OnPreparedListener, OnCompletionListener, OnVideoSizeChangedListener,
  OnErrorListener, OnInfoListener, OnSeekCompleteListener, OnBufferingUpdateListener, VideoCodecMode
} from '@ohos/ijkplayer';
import { AppConstants } from '../core/AppConstants';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';
import { deviceInfo } from '@kit.BasicServicesKit';

function isEmulatorDevice(): boolean {
  try {
    return deviceInfo.productModel.toLowerCase().indexOf('emulator') >= 0;
  } catch (e) {
    return false;
  }
}

/**
 * Adapter implementing ALL 38 methods of CcPlayer's IPlayer interface (structural typing verified by compiler)
 * and delegating playback to IjkMediaPlayer kernel.
 * Registered into CcPlayer via `ccPlayer.setPlayer(bridge)`.
 * Enforces NO cross-site Referer in CDN headers (only User-Agent is sent).
 */
export class IjkIPlayerBridge {
  private core: IjkMediaPlayer;
  private sid: string;
  private mediaSource: MediaSource | undefined = undefined;
  private playerState: PlayerState = PlayerState.STATE_IDLE;
  private loopEnabled: boolean = false;
  private volumeValue: number = 1.0;
  private speedValue: number = 1.0;
  private contextBound: boolean = false;
  private lastPositionMs: number = 0;
  private durationMs: number = 0;

  // Listener pools (CcPlayer registers its internal state listeners here too)
  private preparedL: Array<() => void> = [];
  private completionL: Array<() => void> = [];
  private errorL: Array<(code: number, message: string) => void> = [];
  private progressL: Array<(duration: number) => void> = [];
  private seekL: Array<(duration: number) => void> = [];
  private volumeL: Array<() => void> = [];
  private stateL: Array<(state: PlayerState) => void> = [];
  private videoSizeL: Array<(width: number, height: number) => void> = [];
  private firstFrameL: Array<() => void> = [];
  private audioFocusL: Array<(event: AudioFocusEvent) => void> = [];

  constructor(core: IjkMediaPlayer, surfaceId: string) {
    this.core = core;
    this.sid = surfaceId;
  }

  setSurface(surfaceId: string): void {
    this.sid = surfaceId;
    if (this.contextBound) {
      // Rebind surface context when XComponent re-created
      if (this.boundCtx !== undefined) this.core.setContext(this.boundCtx, this.sid);
    }
  }

  private boundCtx: object | undefined = undefined;

  setBoundContext(ctx: object): void {
    this.boundCtx = ctx;
    this.contextBound = true;
  }

  /** Called after native_setup(SURFACE) and listeners/message loop registration. */
  registerNativeListeners(onNativePrepared: () => void, onNativeError: (what: number, extra: number) => void, onNativeVideoSize: (w: number, h: number) => void, onFirstFrameRendered: () => void): void {
    const p: OnPreparedListener = {
      onPrepared: () => {
        const d = this.core.getDuration();
        if (d > 0) this.durationMs = d;
        this.setState(PlayerState.STATE_PREPARED);
        onNativePrepared();
      }
    };
    const comp: OnCompletionListener = {
      onCompletion: () => {
        this.setState(PlayerState.STATE_COMPLETED);
        for (let i = 0; i < this.completionL.length; i++) this.completionL[i]();
      }
    };
    const vs: OnVideoSizeChangedListener = {
      onVideoSizeChanged: (w: number, h: number, sarNum: number, sarDen: number) => {
        let rw = w;
        let rh = h;
        if (sarNum > 0 && sarDen > 0) rw = Math.round(w * sarNum / sarDen);
        onNativeVideoSize(rw, rh);
        for (let i = 0; i < this.videoSizeL.length; i++) this.videoSizeL[i](rw, rh);
      }
    };
    const err: OnErrorListener = {
      onError: (what: number, extra: number) => {
        this.setState(PlayerState.STATE_ERROR);
        onNativeError(what, extra);
        for (let i = 0; i < this.errorL.length; i++) this.errorL[i](what, `播放内核错误 (${what}/${extra})`);
      }
    };
    const info: OnInfoListener = {
      onInfo: (what: number, extra: number) => {
        // 701 buffering start, 702 buffering end, 3 video rendering start
        if (what === 701) this.setState(PlayerState.STATE_BUFFER_START);
        else if (what === 702) this.setState(PlayerState.STATE_BUFFER_END);
        else if (what === 3 || what === 10003) {
          for (let i = 0; i < this.firstFrameL.length; i++) this.firstFrameL[i]();
          onFirstFrameRendered();
        }
      }
    };
    const seekC: OnSeekCompleteListener = {
      onSeekComplete: () => {
        const pos = this.core.getCurrentPosition();
        if (pos >= 0) this.lastPositionMs = pos;
        for (let i = 0; i < this.seekL.length; i++) this.seekL[i](this.lastPositionMs);
      }
    };
    const buf: OnBufferingUpdateListener = {
      onBufferingUpdate: (percent: number) => {}
    };

    this.core.setOnPreparedListener(p);
    this.core.setOnCompletionListener(comp);
    this.core.setOnVideoSizeChangedListener(vs);
    this.core.setOnErrorListener(err);
    this.core.setOnInfoListener(info);
    this.core.setOnSeekCompleteListener(seekC);
    this.core.setOnBufferingUpdateListener(buf);
    // MANDATORY: binds native message loop to the listeners above
    this.core.setMessageListener();
  }

  private setState(s: PlayerState): void {
    this.playerState = s;
    for (let i = 0; i < this.stateL.length; i++) this.stateL[i](s);
  }

  notifyProgressTick(): void {
    if (!this.contextBound) return;
    const pos = this.core.getCurrentPosition();
    const dur = this.core.getDuration();
    if (pos >= 0) this.lastPositionMs = pos;
    if (dur > 0) this.durationMs = dur;
    for (let i = 0; i < this.progressL.length; i++) this.progressL[i](this.lastPositionMs);
  }

  // === IPlayer interface (38 methods) ===

  start(): void {
    if (!this.contextBound) return;
    this.core.start();
    this.core.setScreenOnWhilePlaying(true);
    this.setState(PlayerState.STATE_STARTED);
  }

  startTo(position: number): void {
    if (!this.contextBound) return;
    this.core.seekTo(`${Math.max(0, Math.floor(position))}`);
    this.core.start();
    this.setState(PlayerState.STATE_STARTED);
  }

  pause(): void {
    if (!this.contextBound) return;
    this.core.pause();
    this.core.setScreenOnWhilePlaying(false);
    this.setState(PlayerState.STATE_PAUSED);
  }

  stop(): void {
    if (!this.contextBound) return;
    try { this.core.stop(); } catch (e) {}
    this.setState(PlayerState.STATE_STOPPED);
  }

  reset(): void {
    if (!this.contextBound) return;
    try { this.core.reset(); } catch (e) {}
    this.mediaSource = undefined;
    this.setState(PlayerState.STATE_IDLE);
  }

  release(): void {
    try { this.core.setScreenOnWhilePlaying(false); } catch (e) {}
    try { this.core.release(); } catch (e) {}
    this.setState(PlayerState.STATE_IDLE);
  }

  seekTo(position: number): void {
    if (!this.contextBound) return;
    const target = Math.max(0, Math.floor(position));
    this.core.seekTo(`${target}`);
    this.lastPositionMs = target;
    for (let i = 0; i < this.seekL.length; i++) this.seekL[i](target);
  }

  setMediaSource(mediaSource: MediaSource, onReady?: () => void): void {
    this.mediaSource = mediaSource;
    // Actual stream binding is driven by PlayerCore on surface-ready so setContext/native_setup always precede setDataSource.
    if (onReady !== undefined) {
      // Defer onReady to actual native prepared event via one-shot listener
      const once = (): void => {
        this.removeOnPreparedListener(once);
        onReady();
      };
      this.addOnPreparedListener(once);
    }
  }

  getMediaSource(): MediaSource | undefined { return this.mediaSource; }

  setLooper(isLoop: boolean): void {
    this.loopEnabled = isLoop;
    try { this.core.setLoopCount(isLoop); } catch (e) {}
  }

  setVolume(vol: number): void {
    this.volumeValue = Math.max(0, Math.min(1, vol));
    try { this.core.setVolume(`${this.volumeValue}`, `${this.volumeValue}`); } catch (e) {}
    for (let i = 0; i < this.volumeL.length; i++) this.volumeL[i]();
  }

  setPlaySpeed(speed: number | media.PlaybackSpeed): void {
    const s = typeof speed === 'number' ? speed : 1.0;
    this.speedValue = s;
    try { this.core.setSpeed(`${s}f`); } catch (e) {
      try { this.core.setSpeed(`${s}`); } catch (e2) {}
    }
  }

  addOnPreparedListener(listener: () => void): IjkIPlayerBridge { this.preparedL.push(listener); return this; }
  removeOnPreparedListener(listener: () => void): IjkIPlayerBridge { this.preparedL = this.preparedL.filter((l: () => void) => l !== listener); return this; }
  addOnCompletionListener(listener: () => void): IjkIPlayerBridge { this.completionL.push(listener); return this; }
  removeOnCompletionListener(listener: () => void): IjkIPlayerBridge { this.completionL = this.completionL.filter((l: () => void) => l !== listener); return this; }
  addOnErrorListener(listener: (code: number, message: string) => void): IjkIPlayerBridge { this.errorL.push(listener); return this; }
  removeOnErrorListener(listener: (code: number, message: string) => void): IjkIPlayerBridge { this.errorL = this.errorL.filter((l: (code: number, message: string) => void) => l !== listener); return this; }
  addOnProgressChangedListener(listener: (duration: number) => void): IjkIPlayerBridge { this.progressL.push(listener); return this; }
  removeOnProgressChangedListener(listener: (duration: number) => void): IjkIPlayerBridge { this.progressL = this.progressL.filter((l: (duration: number) => void) => l !== listener); return this; }
  addOnSeekChangedListener(listener: (duration: number) => void): IjkIPlayerBridge { this.seekL.push(listener); return this; }
  removeOnSeekChangedListener(listener: (duration: number) => void): IjkIPlayerBridge { this.seekL = this.seekL.filter((l: (duration: number) => void) => l !== listener); return this; }
  addOnVolumeChangedListener(listener: () => void): IjkIPlayerBridge { this.volumeL.push(listener); return this; }
  removeOnVolumeChangedListener(listener: () => void): IjkIPlayerBridge { this.volumeL = this.volumeL.filter((l: () => void) => l !== listener); return this; }
  addOnStateChangedListener(listener: (state: PlayerState) => void): IjkIPlayerBridge { this.stateL.push(listener); return this; }
  removeOnStateChangedListener(listener: (state: PlayerState) => void): IjkIPlayerBridge { this.stateL = this.stateL.filter((l: (state: PlayerState) => void) => l !== listener); return this; }
  addOnAudioFocusChangeListener(listener: (event: AudioFocusEvent) => void): IjkIPlayerBridge { this.audioFocusL.push(listener); return this; }
  removeOnAudioFocusChangeListener(listener: (event: AudioFocusEvent) => void): IjkIPlayerBridge { this.audioFocusL = this.audioFocusL.filter((l: (event: AudioFocusEvent) => void) => l !== listener); return this; }
  addOnVideoSizeChangedListener(listener: (width: number, height: number) => void): IjkIPlayerBridge { this.videoSizeL.push(listener); return this; }
  removeOnVideoSizeChangedListener(listener: (width: number, height: number) => void): IjkIPlayerBridge { this.videoSizeL = this.videoSizeL.filter((l: (width: number, height: number) => void) => l !== listener); return this; }
  addOnRenderFirstFrameListener(listener: () => void): IjkIPlayerBridge { this.firstFrameL.push(listener); return this; }
  removeOnRenderFirstFrameListener(listener: () => void): IjkIPlayerBridge { this.firstFrameL = this.firstFrameL.filter((l: () => void) => l !== listener); return this; }

  getDuration(): number {
    if (!this.contextBound) return this.durationMs;
    const d = this.core.getDuration();
    return d > 0 ? d : this.durationMs;
  }

  getCurrentPosition(): number {
    if (!this.contextBound) return this.lastPositionMs;
    const p = this.core.getCurrentPosition();
    return p >= 0 ? p : this.lastPositionMs;
  }

  getPlayerState(): PlayerState { return this.playerState; }

  getSystemPlayer(): media.AVPlayer {
    throw new Error('Ijk kernel has no system AVPlayer');
  }

  isPlaying(): boolean {
    if (!this.contextBound) return false;
    try { return this.core.isPlaying(); } catch (e) { return false; }
  }

  // Helper: fire prepared fan-out internally
  notifyPrepared(): void {
    for (let i = 0; i < this.preparedL.length; i++) this.preparedL[i]();
  }

  /** Prepare stream on native core AFTER setContext + native_setup(SURFACE) + headers/options. */
  openStream(url: string, resumeMs: number): void {
    if (!this.contextBound) return;
    // Pure local URIs vs network streams: headers only for http(s)
    if (url.indexOf('http://') === 0 || url.indexOf('https://') === 0) {
      const hm = new Map<string, string>();
      hm.set('User-Agent', AppConstants.userAgent);
      // Explicitly NO Referer header (red line: never send cross-site Referer)
      this.core.setDataSourceHeader(hm);
      this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'timeout', '15000000');
      this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_FORMAT, 'reconnect', '1');
    }
    this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'enable-accurate-seek', '1');
    this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'soundtouch', '1');
    // 真机使用硬解保证功耗与性能；鸿蒙模拟器无 video/avc 硬解能力（GetCapability 失败会卡死原生解码线程），模拟器走软解
    this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'mediacodec', isEmulatorDevice() ? '0' : '1');
    this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'mediacodec-auto-rotate', '1');
    this.core.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, 'start-on-prepared', '0');

    this.core.setDataSource(url);
    if (this.loopEnabled) this.core.setLoopCount(true);
    this.core.setVolume(`${this.volumeValue}`, `${this.volumeValue}`);
    this.core.setSpeed(`${this.speedValue}f`);
    this.setState(PlayerState.STATE_PREPARED);
    // Re-set to buffering state via listener callbacks; prepareAsync then start on onPrepared callback
    this.setState(PlayerState.STATE_IDLE);
    this.core.prepareAsync();
    this.core.start();
    if (resumeMs > 0) {
      this.pendingSeekMs = resumeMs;
    }
    DiagnosticsKit.shared().log('player', `开始加载流 (${url.indexOf('http') === 0 ? 'CDN直链(无Referer)' : '本地文件'})`);
  }

  pendingSeekMs: number = 0;

  applyPendingSeekAfterPrepared(): void {
    if (this.pendingSeekMs > 0) {
      const target = this.pendingSeekMs;
      this.pendingSeekMs = 0;
      this.seekTo(target);
    }
  }
}

/**
 * High-level player engine pairing CcPlayer controller with Ijk kernel through IjkIPlayerBridge.
 * Lifecycle:
 *  1. create core & bridge & cc.setPlayer(bridge)
 *  2. on XComponent.onLoad -> setContext -> native_setup(SURFACE) -> registerNativeListeners + setMessageListener -> open pending URL
 */
export class HybridPlayerEngine {
  readonly xcId: string;
  readonly core: IjkMediaPlayer;
  readonly bridge: IjkIPlayerBridge;
  readonly cc: CcPlayer;

  private contextReady: boolean = false;
  private pendingUrl: string = '';
  private pendingResumeMs: number = 0;
  private released: boolean = false;
  private tickTimer: number = -1;

  onPreparedExternal: (() => void) | undefined = undefined;
  onErrorExternal: ((msg: string) => void) | undefined = undefined;
  onVideoSizeExternal: ((w: number, h: number) => void) | undefined = undefined;
  onTickExternal: ((posMs: number, durMs: number, playing: boolean) => void) | undefined = undefined;
  onCompletedExternal: (() => void) | undefined = undefined;

  constructor(context: Context, surfaceId: string) {
    this.xcId = surfaceId;
    this.core = new IjkMediaPlayer(surfaceId);
    this.bridge = new IjkIPlayerBridge(this.core, surfaceId);
    this.cc = new CcPlayer(context);
    this.cc.setPlayer(this.bridge);
    this.core.setDebug(isEmulatorDevice());
  }

  bindSurface(context: object): void {
    if (this.released) return;
    this.bridge.setBoundContext(context);
    this.core.setContext(context, this.xcId);
    this.core.native_setup(VideoCodecMode.SURFACE);
    this.bridge.registerNativeListeners(
      () => {
        this.bridge.applyPendingSeekAfterPrepared();
        this.bridge.notifyPrepared();
        this.bridge.start();
        this.bridge.setPlaySpeed(this.bridgeSpeed);
        if (this.onPreparedExternal !== undefined) this.onPreparedExternal();
      },
      (what: number, extra: number) => {
        DiagnosticsKit.shared().log('player', `Ijk 播放错误 what=${what} extra=${extra}`);
        if (this.onErrorExternal !== undefined) this.onErrorExternal(`视频加载或解码失败（${what}），可重试或返回重解析`);
      },
      (w: number, h: number) => {
        if (this.onVideoSizeExternal !== undefined) this.onVideoSizeExternal(w, h);
      },
      () => {}
    );
    this.contextReady = true;
    this.startTicker();
    if (this.pendingUrl.length > 0) {
      const u = this.pendingUrl;
      const r = this.pendingResumeMs;
      this.pendingUrl = '';
      this.pendingResumeMs = 0;
      this.bridge.openStream(u, r);
    }
  }

  private bridgeSpeed: number = 1.0;

  play(url: string, resumeMs: number = 0): void {
    if (this.released) return;
    this.pendingSeekSafeReset();
    if (!this.contextReady) {
      this.pendingUrl = url;
      this.pendingResumeMs = resumeMs;
      return;
    }
    this.pendingResumeMs = resumeMs;
    this.bridge.pendingSeekMs = resumeMs;
    this.bridge.openStream(url, resumeMs);
  }

  private pendingSeekSafeReset(): void {
    this.pendingUrl = '';
  }

  pause(): void { this.bridge.pause(); }
  resume(): void { this.bridge.start(); }
  togglePlay(): void {
    if (this.bridge.isPlaying()) this.pause(); else this.resume();
  }

  seekBy(deltaMs: number): void {
    const dur = this.bridge.getDuration();
    let target = this.bridge.getCurrentPosition() + deltaMs;
    if (target < 0) target = 0;
    if (dur > 0 && target > dur) target = dur;
    this.bridge.seekTo(target);
  }

  seekToMs(ms: number): void { this.bridge.seekTo(ms); }

  setSpeed(r: number): void {
    this.bridgeSpeed = r;
    this.bridge.setPlaySpeed(r);
  }

  setMuted(muted: boolean): void { this.bridge.setVolume(muted ? 0 : 1); }

  stopStream(): void {
    if (!this.contextReady || this.released) return;
    try { this.bridge.stop(); } catch (e) {}
    try { this.bridge.reset(); } catch (e) {}
  }

  private startTicker(): void {
    if (this.tickTimer !== -1) clearInterval(this.tickTimer);
    this.tickTimer = setInterval(() => {
      if (this.released) return;
      this.bridge.notifyProgressTick();
      if (this.onTickExternal !== undefined) {
        this.onTickExternal(this.bridge.getCurrentPosition(), this.bridge.getDuration(), this.bridge.isPlaying());
      }
    }, 300);
  }

  releaseAll(): void {
    if (this.released) return;
    this.released = true;
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
    this.contextReady = false;
    this.pendingUrl = '';
    try { this.bridge.release(); } catch (e) {}
  }
}

import { window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { PlayerItem, PlayerSessionModel, PlayerPhase } from './PlayerSessionModel';
import { HybridPlayerEngine } from './IjkIPlayerBridge';
import { PlayOrientation } from '../core/OrientationPolicy';
import { ParseEngine } from '../parse/ParseEngine';
import { ParseError, VideoGroup, VideoVariant, UnifiedMediaItem, MediaKind, SourceKind, TaskStatus } from '../core/Models';
import { DownloadDao } from '../persistence/DownloadDao';
import { SettingsStore } from '../persistence/SettingsStore';
import { StorageExporter } from '../download/StorageExporter';
import { DownloadScheduler } from '../download/DownloadScheduler';
import { ScriptLoader } from '../web/ScriptLoader';
import { BridgeBus } from '../web/BridgeGateway';
import { WebRegistry } from '../web/WebHost';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

function fmtTime(ms: number): string {
  if (ms < 0 || isNaN(ms)) return '00:00';
  const sec = Math.floor(ms / 1000);
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${m < 10 ? '0' + m : m}:${s < 10 ? '0' + s : s}`;
}

/**
 * Full-screen native video player overlay.
 * - Third-party engine: CcPlayer controller bound to Ijk kernel (NEVER web <video>).
 * - Immediate open (<100ms) with poster + loading + close button; local-first for downloaded videos.
 * - 默认竖屏（横屏由用户手动切换）；控制栏播放中 3.5s 自动隐藏，单击画面切换显隐。
 */
@Component
export struct PlayerPage {
  @Prop session: PlayerSessionModel;
  onCloseDone: () => void = () => {};

  @State uiTick: number = 0;
  @State landscapeUi: boolean = false;
  @State phaseText: string = '正在准备播放';
  @State positionUi: number = 0;
  @State durationUi: number = 0;
  @State playingUi: boolean = false;
  @State errorUi: string = '';
  @State controlsVisibleUi: boolean = true;
  @State dragY: number = 0;
  @State seekTipText: string = '';
  @State playerTipText: string = '';
  @State rateUi: number = 1.0;
  @State mutedUi: boolean = false;

  private engine: HybridPlayerEngine | undefined = undefined;
  private xcId: string = `xdl_player_${Date.now()}`;
  private hideTimer: number = -1;
  private isSliderDragging: boolean = false;
  private seekTipTimer: number = -1;
  private loadGen: number = 0;
  private closingDone: boolean = false;
  private closeFinished: boolean = false;
  private isDlFromPlayerBusy: boolean = false;
  private playerTipTimer: number = -1;

  aboutToAppear(): void {
    // Pause all web <video> immediately and mark native player active (never auto-resume on close)
    const slots = WebRegistry.shared().allTrustedSlots();
    for (let i = 0; i < slots.length; i++) {
      slots[i].runJs(ScriptLoader.pauseWebVideosJS(true));
    }
    this.landscapeUi = this.session.landscapeMode;

    this.session.onStateChanged = () => {
      this.uiTick++;
      this.landscapeUi = this.session.landscapeMode;
    };
    this.session.onApplyLandscapeOrientation = (landscape: boolean) => {
      this.applyWindowOrientation(landscape);
    };
    this.session.onRequestReleaseEngine = () => {
      if (this.engine !== undefined) this.engine.stopStream();
    };
    this.session.onRequestLoadAndPlay = (item: PlayerItem, resumeMs: number) => {
      this.loadAndPlayItem(item, resumeMs);
    };
    this.session.onCloseSequenceRequested = () => {
      this.performCloseSequence();
    };
    BridgeBus.shared().playerActionHandler = (action: string): string => {
      if (action === 'close') { this.session.closeOnce(); return 'closeInvoked'; }
      if (action === 'download') { this.enqueueCurrentVideo(); return 'downloadInvoked'; }
      if (action === 'orientation') { this.session.toggleManualOrientation(); return 'orientationToggled'; }
      return 'unknownAction';
    };

    const ctx = getContext(this);
    this.engine = new HybridPlayerEngine(ctx, this.xcId);
    this.wireEngineCallbacks(this.engine);

    // Apply initial orientation (O6)
    if (this.session.landscapeMode) this.applyWindowOrientation(true);
    this.loadAndPlayItemForCurrent();
  }

  aboutToDisappear(): void {
    this.cleanupTimers();
    BridgeBus.shared().playerActionHandler = undefined;
    try { if (this.engine !== undefined) this.engine.releaseAll(); } catch (e) {}
    this.setPortraitSafe();
  }

  private cleanupTimers(): void {
    if (this.hideTimer !== -1) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
    if (this.seekTipTimer !== -1) { clearTimeout(this.seekTipTimer); this.seekTipTimer = -1; }
    if (this.playerTipTimer !== -1) { clearTimeout(this.playerTipTimer); this.playerTipTimer = -1; }
  }

  private scheduleHideControls(): void {
    if (this.hideTimer !== -1) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
    // 仅在播放中、非拖进度条、非关闭流程时安排 3.5 秒自动隐藏
    if (this.session.phase !== PlayerPhase.Playing || this.session.isClosing || this.isSliderDragging) return;
    this.hideTimer = setTimeout(() => {
      this.hideTimer = -1;
      if (this.session.phase === PlayerPhase.Playing && !this.session.isClosing && !this.isSliderDragging && this.seekTipText.length === 0) {
        this.controlsVisibleUi = false;
        this.session.controlsVisible = false;
        this.uiTick++;
      }
    }, 3500);
  }

  private setControlsVisible(visible: boolean): void {
    if (this.session.isClosing) return;
    if (!visible && (this.session.phase === PlayerPhase.Error || this.errorUi.length > 0)) return;
    if (this.hideTimer !== -1) { clearTimeout(this.hideTimer); this.hideTimer = -1; }
    this.controlsVisibleUi = visible;
    this.session.controlsVisible = visible;
    this.uiTick++;
    if (visible) this.scheduleHideControls();
  }

  private showPlayerTip(text: string): void {
    if (this.playerTipTimer !== -1) clearTimeout(this.playerTipTimer);
    this.playerTipText = text;
    this.uiTick++;
    this.playerTipTimer = setTimeout(() => {
      this.playerTipText = '';
      this.uiTick++;
    }, 3600);
  }

  private wireEngineCallbacks(e: HybridPlayerEngine): void {
    e.onPreparedExternal = () => {
      this.errorUi = '';
      if (this.session.phase !== PlayerPhase.Paused) {
        this.session.phase = PlayerPhase.Playing;
      }
      this.playingUi = true;
      this.scheduleHideControls();
      this.uiTick++;
    };
    e.onErrorExternal = (msg: string) => {
      DiagnosticsKit.shared().log('player', `播放器引擎报错: ${msg}`);
      this.errorUi = msg;
      this.session.phase = PlayerPhase.Error;
      this.session.errorMessage = msg;
      this.playingUi = false;
      this.controlsVisibleUi = true;
      this.session.controlsVisible = true;
      this.scheduleHideControls();
      this.uiTick++;
    };
    e.onVideoSizeExternal = (w: number, h: number) => {
      this.session.onDecoderReportedSize(w, h);
    };
    e.onTickExternal = (posMs: number, durMs: number, playing: boolean) => {
      this.positionUi = posMs;
      this.durationUi = durMs;
      this.session.positionMs = posMs;
      this.session.durationMs = durMs;
      this.playingUi = playing;
      if (!this.session.isClosing && this.session.phase !== PlayerPhase.Error) {
        this.session.phase = playing ? PlayerPhase.Playing : (this.session.phase === PlayerPhase.Loading ? PlayerPhase.Loading : PlayerPhase.Paused);
      }
      if (this.controlsVisibleUi && this.hideTimer === -1) this.scheduleHideControls();
      this.uiTick++;
    };
    e.onCompletedExternal = () => {
      this.playingUi = false;
      this.controlsVisibleUi = true;
      this.session.controlsVisible = true;
      this.scheduleHideControls();
      this.uiTick++;
    };
  }

  private applyWindowOrientation(landscape: boolean): void {
    try {
      window.getLastWindow(getContext(this)).then((w: window.Window) => {
        w.setPreferredOrientation(landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT)
          .catch(() => {});
      }).catch(() => {});
    } catch (e) {}
  }

  private setPortraitSafe(): void {
    try {
      window.getLastWindow(getContext(this)).then((w: window.Window) => {
        w.setPreferredOrientation(window.Orientation.PORTRAIT).catch(() => {});
      }).catch(() => {});
    } catch (e) {}
  }

  private loadAndPlayItemForCurrent(): void {
    const item = this.session.currentItem();
    if (item !== undefined) this.loadAndPlayItem(item, 0);
  }

  private resolveCdnUrl(item: PlayerItem): Promise<string> {
    if (item.directCdnUrl !== undefined && item.directCdnUrl.length > 0) {
      return Promise.resolve(item.directCdnUrl);
    }
    return ParseEngine.shared().parse(item.tweetUrl, false).then((bundle) => {
      const group = bundle.groupFor(item.videoIndex);
      if (group === undefined) throw new ParseError('media_not_found', `未找到第 ${item.videoIndex} 个视频分组`);
      const v: VideoVariant | undefined = group.variantForQuality(SettingsStore.shared().settings.defaultQuality);
      if (v === undefined) throw new ParseError('quality_not_found', '该视频无可用清晰度');
      item.directCdnUrl = v.url;
      if (v.width !== undefined && v.height !== undefined && (item.width === 0 || item.height === 0)) {
        item.width = v.width;
        item.height = v.height;
        this.session.notifyState();
      }
      return v.url;
    });
  }

  private loadAndPlayItem(item: PlayerItem, explicitResumeMs: number): void {
    if (this.engine === undefined || this.session.isClosing) return;
    const gen = ++this.loadGen;
    this.errorUi = '';
    this.session.phase = PlayerPhase.Loading;
    this.session.errorMessage = '';
    this.positionUi = 0;
    this.durationUi = 0;
    this.playingUi = false;
    this.controlsVisibleUi = true;
    this.session.controlsVisible = true;
    this.isSliderDragging = false;
    this.scheduleHideControls();
    this.landscapeUi = this.session.landscapeMode;
    this.uiTick++;

    // 1. Local-first: play already-downloaded file directly from storage (zero network, offline capable)
    if (item.localTask !== undefined) {
      const localUri = StorageExporter.shared().playableUri(item.localTask);
      if (localUri !== undefined) {
        let resume = explicitResumeMs;
        if (resume === 0 && item.localTask.lastPlayPositionMs > 3000) resume = item.localTask.lastPlayPositionMs;
        this.session.reasonText = `本地已下载 · ${this.session.reasonText}`;
        this.engine.play(localUri, resume);
        return;
      }
    }

    // 2. Known direct CDN URL -> play immediately
    if (item.directCdnUrl !== undefined && item.directCdnUrl.length > 0) {
      this.engine.play(item.directCdnUrl, explicitResumeMs);
      return;
    }

    // 3. Built-in ParseEngine in-process parse
    this.phaseText = '内置解析引擎获取直链中…';
    this.resolveCdnUrl(item).then((url: string) => {
      if (gen !== this.loadGen || this.session.isClosing || this.engine === undefined) return;
      this.phaseText = '正在缓冲视频…';
      this.engine.play(url, explicitResumeMs);
    }).catch((e: Error) => {
      if (gen !== this.loadGen || this.session.isClosing) return;
      const msg = e instanceof ParseError ? e.message : (e !== undefined ? e.message : '视频解析失败');
      DiagnosticsKit.shared().log('player', `视频解析失败: ${msg}`);
      this.errorUi = msg;
      this.session.phase = PlayerPhase.Error;
      this.session.errorMessage = msg;
      this.uiTick++;
    });
  }

  /** Idempotent, crash-proof close sequence: never blocked by engine release errors or orientation promises. */
  private performCloseSequence(): void {
    if (this.closeFinished) return;
    DiagnosticsKit.shared().log('player', '开始执行播放器关闭流程 closeFinished=false');

    if (!this.closingDone) {
      this.closingDone = true;
      this.session.isClosing = true;
      this.session.landscapeMode = false;

      // Each step isolated so native engine errors can never prevent UI removal
      try { this.cleanupTimers(); } catch (e) {}
      try {
        const cur = this.session.currentItem();
        if (cur !== undefined && cur.localTask !== undefined && this.session.positionMs > 0) {
          DownloadDao.shared().updatePlayPosition(cur.localTask.id, Math.floor(this.session.positionMs));
        }
      } catch (e) {}
      try { if (this.engine !== undefined) this.engine.pause(); } catch (e) {}
      try { if (this.engine !== undefined) this.engine.releaseAll(); } catch (e) {}

      try {
        const slots = WebRegistry.shared().allTrustedSlots();
        for (let i = 0; i < slots.length; i++) {
          try { slots[i].runJs('window.__xdlNativePlayerActive = false;'); } catch (_) {}
        }
      } catch (e) {}
    }

    const finishRemove = (): void => {
      if (this.closeFinished) return;
      this.closeFinished = true;
      try { this.setPortraitSafe(); } catch (e) {}
      try { this.onCloseDone(); } catch (e) {}
      DiagnosticsKit.shared().log('player', '播放器关闭完成，已移除覆盖层');
    };

    // Unconditional timers: removal NEVER depends on setPreferredOrientation promise resolving
    setTimeout(finishRemove, 30);
    setTimeout(finishRemove, 200);
    setTimeout(finishRemove, 600);

    // Also proactively request portrait without awaiting it
    this.setPortraitSafe();
  }

  private seekDelta(sec: number, label: string): void {
    if (this.engine !== undefined) this.engine.seekBy(sec * 1000);
    this.seekTipText = label;
    this.controlsVisibleUi = true;
    this.session.controlsVisible = true;
    if (this.seekTipTimer !== -1) clearTimeout(this.seekTipTimer);
    this.seekTipTimer = setTimeout(() => { this.seekTipText = ''; this.scheduleHideControls(); }, 750);
    this.scheduleHideControls();
  }

  private cycleRate(): void {
    const rates: number[] = [1.0, 1.25, 1.5, 2.0, 0.5];
    let nextIdx = 0;
    for (let i = 0; i < rates.length; i++) {
      if (Math.abs(rates[i] - this.rateUi) < 0.01) { nextIdx = (i + 1) % rates.length; break; }
    }
    this.rateUi = rates[nextIdx];
    if (this.engine !== undefined) this.engine.setSpeed(this.rateUi);
    this.session.rateValue = this.rateUi;
    this.scheduleHideControls();
  }

  private toggleMute(): void {
    this.mutedUi = !this.mutedUi;
    this.session.isMuted = this.mutedUi;
    if (this.engine !== undefined) this.engine.setMuted(this.mutedUi);
    this.scheduleHideControls();
  }

  @Builder
  posterOverlay() {
    if (this.uiTick >= 0 && (this.session.phase === PlayerPhase.Loading || this.session.phase === PlayerPhase.Buffering)) {
      Stack() {
        if (this.posterUrlOfCurrent().length > 0) {
          Image(this.posterUrlOfCurrent())
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .blur(22)
            .opacity(0.55)
        }
        Column({ space: 10 }) {
          LoadingProgress().width(36).height(36).color(Color.White)
          Text(this.phaseText).fontSize(12).fontColor('#E5E7EB')
        }
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }

  private posterUrlOfCurrent(): string {
    const it = this.session.currentItem();
    return it !== undefined && it.posterUrl !== undefined ? it.posterUrl : '';
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Main player content container with pull-down translation
      Stack({ alignContent: Alignment.Center }) {
        XComponent({ id: this.xcId, type: XComponentType.SURFACE, libraryname: 'ijkplayer_napi' })
          .onLoad((ctx: object | undefined) => {
            if (ctx !== undefined && this.engine !== undefined) {
              this.engine.bindSurface(ctx);
            }
          })
          .onDestroy(() => {
            if (this.engine !== undefined) this.engine.stopStream();
          })
          .width('100%')
          .height('100%')

        // Instant poster preview before first frame is drawn
        if (this.session.phase === PlayerPhase.Loading && this.posterUrlOfCurrent().length > 0) {
          Stack() {
            Image(this.posterUrlOfCurrent())
              .width('100%')
              .height('100%')
              .objectFit(ImageFit.Contain)
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)
        }

        this.posterOverlay()
      }
      .width('100%')
      .height('100%')
      .translate({ x: 0, y: this.dragY })
      .scale({ x: Math.max(0.85, 1 - Math.abs(this.dragY) / 2200), y: Math.max(0.85, 1 - Math.abs(this.dragY) / 2200) })
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2 })
            .onAction(() => {
              this.seekDelta(10, '+10s 快进');
            }),
          TapGesture({ count: 1 })
            .onAction(() => {
              this.setControlsVisible(!this.session.controlsVisible);
            }),
          PanGesture({ direction: PanDirection.Horizontal, distance: 40 })
            .onActionEnd((event?: GestureEvent) => {
              if (event === undefined || !this.session.hasMultipleVideos()) return;
              if (event.offsetX < -55) this.session.nextVideo();
              else if (event.offsetX > 55) this.session.previousVideo();
            }),
          PanGesture({ direction: PanDirection.Vertical, distance: 18 })
            .onActionUpdate((event?: GestureEvent) => {
              if (event !== undefined && this.landscapeUi === false) {
                this.dragY = Math.max(0, event.offsetY);
              }
            })
            .onActionEnd(() => {
              if (this.dragY > 120 && this.landscapeUi === false) {
                this.dragY = 0;
                this.session.closeOnce();
              } else {
                this.dragY = 0;
              }
            })
            .onActionCancel(() => { this.dragY = 0; })
        )
      )

      // Top bar overlay (reads uiTick in If scope so session title/phase/subtitle always refresh)
      if (this.uiTick >= 0 && (this.controlsVisibleUi || this.session.phase === PlayerPhase.Error)) {
        Row({ space: 8 }) {
          Stack() {
            Image($r('app.media.player_back'))
              .width(26)
              .height(26)
          }
          .width(48)
          .height(48)
          .borderRadius(24)
          .backgroundColor('#E6000000')
          .borderWidth(1.5)
          .borderColor('#AAFFFFFF')
          .zIndex(120)
          .id('xdl_player_back_btn')
          .accessibilityText('返回')
          .onClick(() => { this.session.closeOnce(); })

          Column({ space: 2 }) {
            Text(this.session.currentItem()?.title ?? '推文视频')
              .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(`${this.session.subtitleText()}`)
              .fontSize(10).fontColor('#D1D5DB')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button(this.session.manualToggleButtonTitle())
            .fontSize(12)
            .fontColor(Color.White)
            .backgroundColor('#66000000')
            .height(34)
            .borderRadius(17)
            .id('xdl_player_orientation_btn')
            .onClick(() => {
              this.session.toggleManualOrientation();
              this.landscapeUi = this.session.landscapeMode;
              this.setControlsVisible(true);
            })

          Button('↓ 下载')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .backgroundColor('#1D9BF0')
            .height(34)
            .borderRadius(17)
            .id('xdl_player_download_btn')
            .onClick(() => {
              this.enqueueCurrentVideo();
              this.scheduleHideControls();
            })
        }
        .width('100%')
        .padding({ top: 44, left: 14, right: 14, bottom: 10 })
        .linearGradient({ angle: 180, colors: [['#99000000', 0.0], ['#99000000', 1.0]] })
        .zIndex(100)
        .id('xdl_player_top_bar')
        .onClick(() => { this.scheduleHideControls(); })
      }

      // Seek tip badge center
      if (this.seekTipText.length > 0) {
        Text(this.seekTipText)
          .fontSize(14).fontColor(Color.White)
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .backgroundColor('#99000000').borderRadius(20)
          .zIndex(20)
      }

      // In-player feedback bubble (always visible above player layers)
      if (this.playerTipText.length > 0) {
        Column() {
          Text(this.playerTipText)
            .fontSize(14).fontColor(Color.White).fontWeight(FontWeight.Medium)
            .textAlign(TextAlign.Center).maxLines(2)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .backgroundColor('#E6000000')
            .borderRadius(20)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .position({ x: 0, y: '62%' })
        .hitTestBehavior(HitTestMode.None)
        .zIndex(50)
      }

      // Error overlay with retry + close
      if (this.uiTick >= 0 && (this.session.phase === PlayerPhase.Error || this.errorUi.length > 0)) {
        Column({ space: 14 }) {
          Text('无法播放').fontSize(17).fontWeight(FontWeight.Bold).fontColor(Color.White)
          Text(this.errorUi.length > 0 ? this.errorUi : this.session.errorMessage)
            .fontSize(12).fontColor('#E5E7EB').textAlign(TextAlign.Center).maxLines(4)
          Row({ space: 14 }) {
            Button('重试').fontSize(13).backgroundColor('#1D9BF0').fontColor(Color.White)
              .onClick(() => {
                const item = this.session.currentItem();
                if (item !== undefined) {
                  item.directCdnUrl = undefined; // Force refresh direct URL on retry
                  this.loadAndPlayItem(item, this.positionUi);
                }
              })
            Button('关闭').fontSize(13).backgroundColor('#33FFFFFF').fontColor(Color.White)
              .onClick(() => { this.session.closeOnce(); })
          }
        }
        .width('78%')
        .padding(20)
        .backgroundColor('#CC1F2937')
        .borderRadius(16)
        .zIndex(30)
      }

      // Bottom control bar overlay
      if (this.uiTick >= 0 && this.controlsVisibleUi) {
        Column({ space: 10 }) {
          if (this.session.hasMultipleVideos()) {
            Row({ space: 16 }) {
              Button('上一个').fontSize(12).backgroundColor('#66000000').fontColor(this.session.index > 0 ? Color.White : '#80FFFFFF')
                .enabled(this.session.index > 0)
                .onClick(() => { this.session.previousVideo(); this.scheduleHideControls(); })
              Text(`视频 ${this.session.index + 1} / ${this.session.items.length}`)
                .fontSize(12).fontColor(Color.White).fontWeight(FontWeight.Medium)
              Button('下一个').fontSize(12).backgroundColor('#66000000').fontColor(this.session.index + 1 < this.session.items.length ? Color.White : '#80FFFFFF')
                .enabled(this.session.index + 1 < this.session.items.length)
                .onClick(() => { this.session.nextVideo(); this.scheduleHideControls(); })
            }
          }

          Row({ space: 8 }) {
            Text(fmtTime(this.positionUi)).fontSize(11).fontColor(Color.White)
            Slider({ value: this.positionUi, min: 0, max: Math.max(1, this.durationUi), step: 1 })
              .layoutWeight(1)
              .blockColor('#1D9BF0')
              .trackColor('#55FFFFFF')
              .selectedColor('#1D9BF0')
              .onChange((value: number, mode: SliderChangeMode) => {
                this.positionUi = value;
                if (mode === SliderChangeMode.Begin) {
                  this.isSliderDragging = true;
                  this.scheduleHideControls();
                } else if (mode === SliderChangeMode.End) {
                  this.isSliderDragging = false;
                  if (this.engine !== undefined) this.engine.seekToMs(value);
                  this.scheduleHideControls();
                } else if (mode === SliderChangeMode.Moving) {
                  if (this.engine !== undefined) this.engine.seekToMs(value);
                }
              })
            Text(fmtTime(this.durationUi)).fontSize(11).fontColor(Color.White)
          }

          Row({ space: 12 }) {
            Button(this.playingUi ? '暂停' : '播放')
              .fontSize(12).fontColor(Color.White).backgroundColor('#33000000')
              .height(34).borderRadius(17)
              .id('xdl_player_play_pause_btn')
              .onClick(() => {
                if (this.engine !== undefined) {
                  this.engine.togglePlay();
                  this.playingUi = !this.playingUi;
                  if (!this.session.isClosing) {
                    this.session.phase = this.playingUi ? PlayerPhase.Playing : PlayerPhase.Paused;
                  }
                  this.setControlsVisible(true);
                }
              })

            Button('-10s').fontSize(11).fontColor(Color.White).backgroundColor('#33000000').height(34).borderRadius(17)
              .onClick(() => { this.seekDelta(-10, '-10s 快退'); })
            Button('+10s').fontSize(11).fontColor(Color.White).backgroundColor('#33000000').height(34).borderRadius(17)
              .onClick(() => { this.seekDelta(10, '+10s 快进'); })

            Blank()

            Text(`${this.rateUi}x`).fontSize(12).fontColor(Color.White).fontWeight(FontWeight.Medium)
              .padding({ left: 10, right: 10, top: 8, bottom: 8 }).backgroundColor('#33000000').borderRadius(17)
              .onClick(() => { this.cycleRate(); })

            Button(this.mutedUi ? '已静音' : '有声')
              .fontSize(11).fontColor(Color.White).backgroundColor('#33000000').height(34).borderRadius(17)
              .onClick(() => { this.toggleMute(); })
          }
          .width('100%')

          Text('CcPlayer + Ijk · 默认竖屏可手动横屏 · 点画面显隐控制栏')
            .fontSize(10).fontColor('#B5FFFFFF')
            .visibility(this.landscapeUi ? Visibility.None : Visibility.Visible)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 10, bottom: 14 })
        .linearGradient({ angle: 0, colors: [['#CC000000', 0.0], ['#CC000000', 1.0]] })
        .position({ x: 0, y: '100%' })
        .translate({ x: 0, y: '-100%' })
        .zIndex(100)
        .id('xdl_player_bottom_bar')
        .onClick(() => { this.scheduleHideControls(); })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }

  private videoAspectRatio(): number {
    const item = this.session.currentItem();
    if (item !== undefined && item.width > 0 && item.height > 0) {
      return item.width / item.height;
    }
    return 16 / 9;
  }

  private enqueueCurrentVideo(): void {
    const item = this.session.currentItem();
    if (item === undefined || this.session.isClosing) return;
    const twId = item.tweetId;
    const vi = item.videoIndex;
    DiagnosticsKit.shared().log('player', `鸿蒙播放器内点击下载 tweetId=${twId} videoIndex=${vi}`);

    // Re-tap / existing task handling: paused -> resume immediately (explicit manual action per AC-24)
    const all = DownloadDao.shared().fetchAll();
    const pausedIds: string[] = [];
    let activeFound = false;
    let completedFound = false;
    for (let i = 0; i < all.length; i++) {
      const t = all[i];
      if (t.tweetId !== twId) continue;
      if (!(t.videoIndex === vi || (t.videoIndex === undefined && vi === 1))) continue;
      if (t.status === TaskStatus.Paused) pausedIds.push(t.id);
      else if (t.status === TaskStatus.Queued || t.status === TaskStatus.Downloading || t.status === TaskStatus.Preparing) activeFound = true;
      else if (t.status === TaskStatus.Completed) completedFound = true;
    }
    if (pausedIds.length > 0) {
      DownloadScheduler.shared().resumeManual(pausedIds);
      this.showPlayerTip(`已开始下载当前视频（恢复 ${pausedIds.length} 个暂停任务）`);
      if (this.onToastExternal !== undefined) this.onToastExternal('已开始下载当前视频');
      return;
    }
    if (activeFound) {
      this.showPlayerTip('当前视频正在下载中，可在下载页查看进度');
      return;
    }
    if (item.localTask !== undefined || completedFound) {
      this.showPlayerTip('当前视频已下载，可在下载页查看/保存到相册');
      return;
    }
    if (this.isDlFromPlayerBusy) return;
    this.isDlFromPlayerBusy = true;
    this.showPlayerTip('正在准备下载当前视频…');

    ParseEngine.shared().parse(item.tweetUrl, false).then((bundle) => {
      const g = bundle.groupFor(item.videoIndex);
      const v = g?.variantForQuality(item.quality && item.quality.length > 0 ? item.quality : SettingsStore.shared().settings.defaultQuality) ?? g?.best();
      if (g === undefined || v === undefined) {
        this.isDlFromPlayerBusy = false;
        this.showPlayerTip('未找到可下载的视频档位');
        return;
      }
      const u: UnifiedMediaItem = {
        id: `${Date.now()}_${item.videoIndex ?? 1}`,
        tweetId: item.tweetId,
        tweetUrl: item.tweetUrl,
        kind: item.localTask !== undefined ? item.localTask.kind : (item.title.indexOf('GIF') >= 0 ? MediaKind.Gif : MediaKind.Video),
        videoIndex: item.videoIndex,
        imageIndex: undefined,
        imageMediaKey: undefined,
        mediaOrder: item.videoIndex,
        quality: v.quality,
        qualityLabel: VideoGroup.variantQualityDisplay(v),
        format: 'mp4',
        width: v.width ?? item.width,
        height: v.height ?? item.height,
        remoteUrl: v.url,
        thumbRemoteUrl: g.thumbnail ?? item.posterUrl,
        previewUrl: g.thumbnail ?? item.posterUrl,
        urlLarge: undefined,
        sourceKind: SourceKind.SelfMedia,
        originTab: item.originTab,
        isFailed: false,
        errorMessage: '',
        inActiveQueue: false,
        downloadedBefore: false,
        defaultChecked: true
      };
      DownloadScheduler.shared().enqueueItems([u], false).then((r) => {
        this.isDlFromPlayerBusy = false;
        if (r.addedTasks.length > 0) {
          // Explicit download button in player always starts download immediately regardless of autoDownload OFF
          const ids: string[] = [];
          for (let i = 0; i < r.addedTasks.length; i++) ids.push(r.addedTasks[i].id);
          DownloadScheduler.shared().resumeManual(ids);
          this.showPlayerTip(`已开始下载当前视频（${u.qualityLabel}）`);
        } else {
          this.showPlayerTip('当前视频已在下载列表中');
        }
      }).catch(() => {
        this.isDlFromPlayerBusy = false;
        this.showPlayerTip('加入下载队列失败，请稍后重试');
      });
    }).catch(() => {
      this.isDlFromPlayerBusy = false;
      this.showPlayerTip('解析失败，暂时无法下载');
    });
  }

  onToastExternal: ((msg: string) => void) | undefined = undefined;
}

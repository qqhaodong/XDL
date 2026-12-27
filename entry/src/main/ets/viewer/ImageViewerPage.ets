import { ImageSequenceItem, UnifiedMediaItem, MediaKind, SourceKind } from '../core/Models';
import { RangeSupport } from '../core/RangeSupport';

/**
 * Full-screen native image viewer.
 * - Swiper paging (.loop(false)) + page counter & dots
 * - Pinch 1x–5x zoom, double-tap 2.5x, pan while zoomed (locks Swiper paging while zoomed)
 * - Vertical pull-to-close when not zoomed
 * - Top-left ✕ close; top-right "下载当前原图" enqueues current image as standalone batch without closing/changing page
 */
@Component
export struct ImageViewerPage {
  @Prop items: ImageSequenceItem[] = [];
  @Prop initialIndex: number = 0;
  @Prop tweetId: string = '';
  @Prop tweetUrl: string = '';

  onClose: () => void = () => {};
  onDownloadOriginal: (item: UnifiedMediaItem) => void = (item: UnifiedMediaItem) => {};

  @State currentIndex: number = 0;
  @State zoomScale: number = 1;
  @State offsetX: number = 0;
  @State offsetY: number = 0;
  @State dragY: number = 0;
  @State zoomHint: string = '';

  private swiperController: SwiperController = new SwiperController();
  private pinchBaseScale: number = 1;
  private panBaseX: number = 0;
  private panBaseY: number = 0;
  private hintTimer: number = -1;

  aboutToAppear(): void {
    this.currentIndex = Math.max(0, Math.min(this.items.length - 1, this.initialIndex));
  }

  aboutToDisappear(): void {
    if (this.hintTimer !== -1) clearTimeout(this.hintTimer);
  }

  private resetTransform(): void {
    this.zoomScale = 1;
    this.offsetX = 0;
    this.offsetY = 0;
  }

  private showZoomHint(text: string): void {
    this.zoomHint = text;
    if (this.hintTimer !== -1) clearTimeout(this.hintTimer);
    this.hintTimer = setTimeout(() => { this.zoomHint = ''; }, 900);
  }

  private currentItem(): ImageSequenceItem | undefined {
    if (this.currentIndex < 0 || this.currentIndex >= this.items.length) return undefined;
    return this.items[this.currentIndex];
  }

  private triggerDownloadCurrent(): void {
    const it = this.currentItem();
    if (it === undefined) return;
    const urls = RangeSupport.pbsUrls(it.urlOrig);
    const fmtParts = urls[2].split('format=');
    const ext = fmtParts[fmtParts.length - 1].split('&')[0];

    const u: UnifiedMediaItem = {
      id: `${Date.now()}_${Math.floor(Math.random() * 99999)}`,
      tweetId: this.tweetId,
      tweetUrl: this.tweetUrl.length > 0 ? this.tweetUrl : `https://x.com/i/status/${this.tweetId}`,
      kind: MediaKind.Image,
      videoIndex: undefined,
      imageIndex: it.imageIndex,
      imageMediaKey: it.imageMediaKey.length > 0 ? it.imageMediaKey : urls[0],
      mediaOrder: it.mediaOrder,
      quality: 'orig',
      qualityLabel: '原图',
      format: ext,
      width: 0,
      height: 0,
      remoteUrl: urls[2],
      thumbRemoteUrl: it.previewUrl.length > 0 ? it.previewUrl : urls[4],
      previewUrl: it.previewUrl.length > 0 ? it.previewUrl : urls[4],
      urlLarge: it.urlLarge.length > 0 ? it.urlLarge : urls[3],
      sourceKind: SourceKind.SelfMedia,
      originTab: 'viewer',
      isFailed: false,
      errorMessage: '',
      inActiveQueue: false,
      downloadedBefore: false,
      defaultChecked: true
    };
    this.onDownloadOriginal(u);
  }

  @Builder
  singlePage(item: ImageSequenceItem) {
    Stack({ alignContent: Alignment.Center }) {
      Image(item.previewUrl.length > 0 ? item.previewUrl : item.urlLarge)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .opacity(this.zoomScale > 1 ? 1 : 0.25)
        .zIndex(1)

      Image(item.localUri !== undefined && item.localUri.length > 0 ? item.localUri : item.urlOrig)
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .scale({ x: this.zoomScale, y: this.zoomScale })
        .translate({ x: this.offsetX, y: this.offsetY })
        .zIndex(2)
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PinchGesture({ fingers: 2 })
              .onActionStart(() => { this.pinchBaseScale = this.zoomScale; })
              .onActionUpdate((e?: GestureEvent) => {
                if (e !== undefined) {
                  let s = this.pinchBaseScale * e.scale;
                  s = Math.min(5, Math.max(1, s));
                  this.zoomScale = s;
                  if (s <= 1.01) { this.offsetX = 0; this.offsetY = 0; }
                }
              })
              .onActionEnd(() => {
                if (this.zoomScale < 1.05) this.resetTransform();
                else this.showZoomHint(`${this.zoomScale.toFixed(1)}x`);
              }),
            PanGesture({ direction: PanDirection.All, distance: 4 })
              .onActionStart(() => {
                this.panBaseX = this.offsetX;
                this.panBaseY = this.offsetY;
              })
              .onActionUpdate((e?: GestureEvent) => {
                if (e !== undefined && this.zoomScale > 1) {
                  this.offsetX = this.panBaseX + e.offsetX;
                  this.offsetY = this.panBaseY + e.offsetY;
                }
              }),
            TapGesture({ count: 2 })
              .onAction(() => {
                if (this.zoomScale > 1.05) {
                  this.resetTransform();
                } else {
                  this.zoomScale = 2.5;
                  this.offsetX = 0;
                  this.offsetY = 0;
                  this.showZoomHint('2.5x');
                }
              })
          )
        )
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Black background fades slightly while pulling down
      Stack({ alignContent: Alignment.Center }) {
        Swiper(this.swiperController) {
          ForEach(this.items, (item: ImageSequenceItem, idx: number) => {
            this.singlePage(item)
          }, (item: ImageSequenceItem, idx: number) => `${item.imageMediaKey}_${idx}`)
        }
        .loop(false)
        .indicator(false)
        .disableSwipe(this.zoomScale > 1)
        .index(this.currentIndex)
        .onChange((index: number) => {
          if (index !== this.currentIndex) {
            this.currentIndex = index;
            this.resetTransform(); // Each page starts unzoomed
          }
        })
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .translate({ x: 0, y: this.dragY })
      .opacity(this.zoomScale > 1 ? 1 : Math.max(0.35, 1 - Math.abs(this.dragY) / 700))
      .gesture(
        PanGesture({ direction: PanDirection.Vertical, distance: 24 })
          .onActionUpdate((e?: GestureEvent) => {
            if (e !== undefined && this.zoomScale <= 1.01) {
              this.dragY = Math.max(0, e.offsetY);
            }
          })
          .onActionEnd(() => {
            if (this.dragY > 120) {
              this.onClose();
            } else {
              this.dragY = 0;
            }
          })
          .onActionCancel(() => { this.dragY = 0; })
      )

      // Top bar (never moves on zoom/pull — pinned at top)
      Row() {
        Button('✕')
          .fontSize(20)
          .fontColor(Color.White)
          .backgroundColor('#66000000')
          .width(40)
          .height(40)
          .borderRadius(20)
          .onClick(() => { this.onClose(); })

        Column({ space: 5 }) {
          Text(`${this.currentIndex + 1} / ${this.items.length}`)
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
          if (this.items.length > 1 && this.items.length <= 12) {
            Row({ space: 5 }) {
              ForEach(this.items, (it: ImageSequenceItem, i: number) => {
                Column()
                  .width(5).height(5).borderRadius(2.5)
                  .backgroundColor(i === this.currentIndex ? Color.White : '#66FFFFFF')
              }, (it: ImageSequenceItem, i: number) => `dot_${i}`)
            }
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Center)

        Button('下载当前原图')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor('#CC1D9BF0')
          .height(38)
          .borderRadius(19)
          .padding({ left: 12, right: 12 })
          .onClick(() => { this.triggerDownloadCurrent(); })
      }
      .width('100%')
      .padding({ top: 46, left: 14, right: 14 })
      .linearGradient({ angle: 180, colors: [['#88000000', 0.0], ['#00000000', 1.0]] })
      .zIndex(10)

      if (this.zoomHint.length > 0) {
        Text(this.zoomHint)
          .fontSize(13).fontColor(Color.White)
          .padding({ left: 14, right: 14, top: 6, bottom: 6 })
          .backgroundColor('#88000000').borderRadius(16)
          .position({ x: '42%', y: '50%' })
          .zIndex(12)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}

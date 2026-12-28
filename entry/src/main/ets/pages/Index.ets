import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppConstants } from '../core/AppConstants';
import { AppRouter, TabId, PushPageItem, LoginPresentationModel, MediaPickerDraftModel, ConfirmRequestModel, ImageViewerLaunchModel } from '../features/AppRouter';
import { PlayerSessionModel } from '../player/PlayerSessionModel';
import { BusinessWebHost } from '../web/WebHost';
import { SessionManager } from '../session/SessionManager';
import { DownloadsView } from '../features/DownloadsView';
import { SettingsView } from '../features/SettingsView';
import { SettingsSubPageView, PushWebPageView, LoginOverlayView, MediaPickerOverlay, ConfirmDialogOverlay } from '../features/SubPagesView';
import { PlayerPage } from '../player/PlayerPage';
import { ImageViewerPage } from '../viewer/ImageViewerPage';
import { DownloadScheduler } from '../download/DownloadScheduler';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';
import { UnifiedMediaItem } from '../core/Models';

@Entry
@Component
struct Index {
  @State ready: boolean = false;
  @State uiTick: number = 0;
  @State selectedTabUi: TabId = TabId.Home;
  @State badgeUi: number = 0;
  @State playerSessionUi: PlayerSessionModel | undefined = undefined;
  @State hudVisibleUi: boolean = false;
  @State hudTextUi: string = '';
  @State pushStackUi: PushPageItem[] = [];
  @State loginOpenUi: boolean = false;
  @State loggedInUi: boolean = false;
  @State pickerOpenUi: boolean = false;
  @State viewerOpenUi: boolean = false;
  @State confirmOpenUi: boolean = false;
  @State toastTextUi: string = '';
  @State toastActionTitleUi: string = '';
  private unsubscribers: Array<() => void> = [];

  aboutToAppear(): void {
    const ctx = getContext(this) as common.UIAbilityContext;
    this.setPortraitOnLaunch();
    const router = AppRouter.shared();
    const syncAll = (): void => {
      this.uiTick++;
      this.playerSessionUi = router.activePlayerSession;
      this.selectedTabUi = router.selectedTab;
      this.badgeUi = DownloadScheduler.shared().activeCount();
      this.hudVisibleUi = router.downloadHudVisible;
      this.hudTextUi = router.downloadHudText;
      this.pushStackUi = router.pushStack.slice();
      this.loginOpenUi = router.loginPresentation !== undefined;
      if (!this.loginOpenUi) this.loggedInUi = SessionManager.shared().isLoggedIn;
      this.pickerOpenUi = router.mediaPickerDraft !== undefined;
      this.viewerOpenUi = router.imageViewer !== undefined;
      this.confirmOpenUi = router.activeConfirm !== undefined;
      this.toastTextUi = router.toastText;
      this.toastActionTitleUi = router.toastActionTitle;
    };
    this.unsubscribers.push(router.subscribe(syncAll));
    // Progress timer ONLY updates badge count @State — never triggers whole-tree uiTick rebuild!
    this.unsubscribers.push(DownloadScheduler.shared().subscribe(() => {
      this.badgeUi = DownloadScheduler.shared().activeCount();
    }));
    router.init(ctx).then(() => {
      this.ready = true;
      syncAll();
    }).catch(() => {
      this.ready = true;
      syncAll();
    });
  }

  aboutToDisappear(): void {
    for (let i = 0; i < this.unsubscribers.length; i++) this.unsubscribers[i]();
    this.unsubscribers = [];
  }

  onBackPress(): boolean {
    return AppRouter.shared().handleBack();
  }

  private setPortraitOnLaunch(): void {
    try {
      window.getLastWindow(getContext(this)).then((w: window.Window) => {
        w.setPreferredOrientation(window.Orientation.PORTRAIT).catch(() => {});
      }).catch(() => {});
    } catch (e) {}
  }

  @Builder
  businessTopBar(title: string, kind: string, isActive: boolean, resumeTip: string) {
    Column() {
      Row() {
        Text(title).fontSize(18).fontWeight(FontWeight.Bold).fontColor('#111827').layoutWeight(1)
        if (kind === 'home') {
          Button('通知')
            .fontSize(12).fontColor('#1D9BF0').backgroundColor('#E8F5FE')
            .height(32).borderRadius(16)
            .margin({ right: 8 })
            .onClick(() => { AppRouter.shared().openNotificationsEntry(); })
        }
        if (this.loggedInUi && kind === 'search') {
          Button() {
            Row({ space: 4 }) {
              Image($r('app.media.search_reset')).width(17).height(17)
              Text('重置').fontSize(14).fontColor('#1D9BF0')
            }
          }
          .height(44).padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent)
          .accessibilityText('重置搜索，返回探索页')
          .onClick(() => { AppRouter.shared().manualRefreshBusiness(kind); })
        } else if (this.loggedInUi) {
          Button('刷新')
            .fontSize(12).fontColor('#374151').backgroundColor('#F3F4F6')
            .height(32).borderRadius(16)
            .onClick(() => { AppRouter.shared().manualRefreshBusiness(kind); })
        }
      }
      .width('100%')
      .height(48)
      .padding({ left: 16, right: 12 })
      .backgroundColor(Color.White)

      if (resumeTip.length > 0 && isActive) {
        Row({ space: 8 }) {
          Text(resumeTip).fontSize(11).fontColor('#1D9BF0').layoutWeight(1)
          Button('知道了').fontSize(10).backgroundColor(Color.Transparent).fontColor('#1D9BF0').height(24)
            .onClick(() => {
              if (kind === 'home') AppRouter.shared().homeResumeTip = '';
              else AppRouter.shared().searchResumeTip = '';
              AppRouter.shared().notify();
            })
        }
        .width('100%').padding({ left: 16, right: 8 }).backgroundColor('#EEF7FE')
      }

      Divider().color('#EEF0F2')
    }
    .width('100%')
  }

  private tabIconRes(tab: TabId, active: boolean): Resource {
    if (tab === TabId.Home) return active ? $r('app.media.tab_home_active') : $r('app.media.tab_home');
    if (tab === TabId.Search) return active ? $r('app.media.tab_search_active') : $r('app.media.tab_search');
    if (tab === TabId.Downloads) return active ? $r('app.media.tab_download_active') : $r('app.media.tab_download');
    return active ? $r('app.media.tab_setting_active') : $r('app.media.tab_setting');
  }

  @Builder
  tabItem(label: string, tab: TabId, badge: number) {
    Column({ space: 3 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Image(this.tabIconRes(tab, this.isTabActive(tab)))
          .width(24)
          .height(24)
        if (badge > 0) {
          Text(badge > 99 ? '99+' : `${badge}`)
            .fontSize(9).fontColor(Color.White)
            .backgroundColor('#E11D48')
            .borderRadius(8)
            .padding({ left: 4, right: 4, top: 0, bottom: 0 })
            .offset({ x: 6, y: -4 })
        }
      }
      .width(36)
      .height(26)

      Text(label)
        .fontSize(10)
        .fontWeight(this.isTabActive(tab) ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.isTabActive(tab) ? '#1D9BF0' : '#6B7280')
    }
    .layoutWeight(1)
    .height(58)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      DiagnosticsKit.shared().log('ui', `底部Tab点击 label=${label} currentTab=${this.selectedTabUi}`);
      AppRouter.shared().selectTab(tab);
    })
  }

  private isTabActive(tab: TabId): boolean {
    return this.selectedTabUi === tab;
  }

  @Builder
  tabContentLayer(kind: string, r: AppRouter) {
    if (kind === 'home' || kind === 'search') {
      Column() {
        this.businessTopBar(kind === 'home' ? '推文' : '搜索', kind, this.selectedTabUi === kind,
          this.loggedInUi ? (kind === 'home' ? r.homeResumeTip : r.searchResumeTip) : '')
        if (this.loggedInUi) {
          BusinessWebHost({
            slotKey: kind,
            kind: kind,
            startUrl: kind === 'home' ? r.initialHomeUrl : r.initialSearchUrl,
            contextKey: kind === 'home' ? 'home:foryou' : 'explore:default',
            isActive: this.selectedTabUi === kind && this.pushStackUi.length === 0
          })
            .layoutWeight(1)
        } else {
          // Keep the login form in one dedicated Web surface, including on first launch.
          Column({ space: 18 }) {
            Text(kind === 'home' ? '登录后查看推文' : '登录后使用搜索')
              .fontSize(18).fontWeight(FontWeight.Medium).fontColor('#111827')
            Button('登录 X 账号')
              .height(44).padding({ left: 32, right: 32 }).backgroundColor('#1D9BF0')
              .onClick(() => { AppRouter.shared().requestLogin(kind === 'home' ? 'homeTimeline' : 'explore'); })
          }
          .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        }
      }
      .width('100%').height('100%')
      .visibility(this.selectedTabUi === kind ? Visibility.Visible : Visibility.Hidden)
    } else if (kind === 'downloads') {
      DownloadsView()
        .visibility(this.selectedTabUi === TabId.Downloads ? Visibility.Visible : Visibility.Hidden)
    } else {
      SettingsView({ loggedIn: this.loggedInUi })
        .visibility(this.selectedTabUi === TabId.Settings ? Visibility.Visible : Visibility.Hidden)
    }
  }

  private r(): AppRouter {
    return AppRouter.shared();
  }

  private fallbackLogin(): LoginPresentationModel {
    return { id: '', targetKind: 'homeTimeline', targetUrl: AppConstants.homeRoot, slotKey: 'login_empty' };
  }

  private fallbackDraft(): MediaPickerDraftModel {
    return { id: '', tweetId: '', tweetUrl: '', items: [], domItems: [], videoDomCount: 0, originTab: 'home', checkedIds: [] };
  }

  private fallbackViewer(): ImageViewerLaunchModel {
    return { items: [], initialIndex: 0, tweetId: '', tweetUrl: '' };
  }

  private fallbackPlayer(): PlayerSessionModel {
    return new PlayerSessionModel([], 1);
  }

  private fallbackConfirm(): ConfirmRequestModel {
    return {
      id: '', title: '', message: '', confirmTitle: '确认', isDestructive: false,
      showsDeleteOriginalToggle: false, deleteOriginalChecked: true, onConfirm: (_b: boolean) => {}
    };
  }

  private viewerOrEmpty(): ImageViewerLaunchModel {
    const v = this.r().imageViewer;
    return v !== undefined ? v : this.fallbackViewer();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Main 4-tab scaffold ONLY rendered after async RDB/engine init completes; NEVER tied to uiTick so WebViews never rebuild on ticks
      if (this.ready) {
        Column() {
          Stack() {
            this.tabContentLayer('home', this.r())
            this.tabContentLayer('search', this.r())
            this.tabContentLayer('downloads', this.r())
            this.tabContentLayer('settings', this.r())
          }
          .width('100%')
          .layoutWeight(1)

          Row() {
            this.tabItem('推文', TabId.Home, 0)
            this.tabItem('搜索', TabId.Search, 0)
            this.tabItem('下载', TabId.Downloads, this.badgeUi)
            this.tabItem('设置', TabId.Settings, 0)
          }
          .width('100%')
          .padding({ bottom: 6 })
          .backgroundColor(Color.White)
          .border({ width: { top: 1 }, color: '#E5E7EB' })
        }
        .width('100%')
        .height('100%')
        .backgroundColor(Color.White)
      }

      if (!this.ready) {
        Column({ space: 12 }) {
          LoadingProgress().width(36).height(36).color('#1D9BF0')
          Text('正在初始化内置解析引擎与本地数据库…').fontSize(13).fontColor('#6B7280')
        }
        .width('100%').height('100%')
        .backgroundColor('#F6F7F9')
        .justifyContent(FlexAlign.Center)
        .zIndex(50)
      } else {
        ForEach(this.pushStackUi, (p: PushPageItem) => {
          if (p.kind === 'settingsSub') {
            SettingsSubPageView({
              settingsKey: p.settingsKey,
              onBack: () => { this.r().handleBack(); }
            })
              .zIndex(20)
          } else {
            PushWebPageView({
              page: p,
              onBack: () => { this.r().handleBack(); }
            })
              .zIndex(20)
          }
        }, (p: PushPageItem) => p.id)

        if (this.loginOpenUi) {
          LoginOverlayView({ login: this.r().loginPresentation ?? this.fallbackLogin() })
            .zIndex(30)
        }

        if (this.pickerOpenUi) {
          MediaPickerOverlay({ draft: this.r().mediaPickerDraft ?? this.fallbackDraft() })
            .zIndex(35)
        }

        if (this.viewerOpenUi) {
          ImageViewerPage({
            items: this.viewerOrEmpty().items,
            initialIndex: this.viewerOrEmpty().initialIndex,
            tweetId: this.viewerOrEmpty().tweetId,
            tweetUrl: this.viewerOrEmpty().tweetUrl,
            onClose: () => { this.r().closeImageViewer(); },
            onDownloadOriginal: (item: UnifiedMediaItem) => { this.r().enqueueViewerOriginal(item); }
          })
            .zIndex(40)
        }

        if (this.playerSessionUi !== undefined) {
          PlayerPage({
            session: this.playerSessionUi,
            onCloseDone: () => { this.playerSessionUi = undefined; this.r().closePlayerOverlay(); },
            onToastExternal: (msg: string) => { this.r().showToast(msg); }
          })
            .zIndex(45)
        }

        if (this.confirmOpenUi) {
          ConfirmDialogOverlay({ request: this.r().activeConfirm ?? this.fallbackConfirm() })
            .zIndex(60)
        }

        if (this.hudVisibleUi) {
          Column() {
            Column({ space: 12 }) {
              LoadingProgress().width(34).height(34).color('#1D9BF0')
              Text(this.hudTextUi).fontSize(13).fontColor('#FFFFFF')
            }
            .padding({ left: 24, right: 24, top: 18, bottom: 18 })
            .backgroundColor('#E6111827')
            .borderRadius(16)
            .hitTestBehavior(HitTestMode.None)
          }
          .width('100%').height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .hitTestBehavior(HitTestMode.None)
          .zIndex(85)
        }

        if (this.toastTextUi.length > 0) {
          Column() {
            Row({ space: 12 }) {
              Text(this.toastTextUi)
                .fontSize(12).fontColor(Color.White)
                .layoutWeight(1)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.toastActionTitleUi.length > 0) {
                Text(this.toastActionTitleUi)
                  .fontSize(12).fontWeight(FontWeight.Bold).fontColor('#7DD3FC')
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .onClick(() => {
                    const act = this.r().toastAction;
                    this.r().dismissToast();
                    if (act !== undefined) act();
                  })
              }
            }
            .width('92%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .backgroundColor('#E6111827')
            .borderRadius(22)
          }
          .width('92%')
          .position({ x: '4%', y: '84%' })
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .zIndex(80)
        }
      }
    }
    .width('100%')
    .height('100%')
  }
}

import { AppConstants } from '../core/AppConstants';
import { SettingsStore } from '../persistence/SettingsStore';
import { SessionManager } from '../session/SessionManager';
import { StorageExporter } from '../download/StorageExporter';
import { DownloadDao } from '../persistence/DownloadDao';
import { SnapshotStore } from '../snapshot/SnapshotStore';
import { AppRouter } from './AppRouter';
import { DownloadScheduler } from '../download/DownloadScheduler';

@Component
export struct SettingsView {
  @Prop loggedIn: boolean = false;
  @State versionTapCount: number = 0;
  @State rootDirTick: number = 0;
  private lastVersionTapMs: number = 0;
  @State taskLimit: number = SettingsStore.shared().settings.maxConcurrentDownloads;
  @State threadLimit: number = SettingsStore.shared().settings.threadsPerDownload;
  private unsubscribeLimits?: () => void;

  aboutToAppear(): void {
    this.unsubscribeLimits = this.settings().subscribe(() => {
      this.taskLimit = this.settings().settings.maxConcurrentDownloads;
      this.threadLimit = this.settings().settings.threadsPerDownload;
    });
  }

  aboutToDisappear(): void {
    this.unsubscribeLimits?.();
  }

  private router(): AppRouter { return AppRouter.shared(); }
  private settings(): SettingsStore { return SettingsStore.shared(); }

  private qualityLabel(q: string): string {
    switch (q) {
      case '1080p': return '1080p';
      case '720p': return '720p';
      case '480p': return '480p';
      default: return '最高画质优先 (best)';
    }
  }

  private mbString(bytes: number): string {
    return `${(bytes / 1048576.0).toFixed(2)} MB`;
  }

  private handleVersionTap(): void {
    const now = Date.now();
    if (now - this.lastVersionTapMs > 2000) this.versionTapCount = 0;
    this.lastVersionTapMs = now;
    this.versionTapCount++;
    if (this.versionTapCount >= 5) {
      this.versionTapCount = 0;
      this.router().pushSettingsSub('developer');
      this.router().showToast('已进入开发者设置');
    } else if (this.versionTapCount >= 3) {
      this.router().showToast(`再点击 ${5 - this.versionTapCount} 次进入开发者设置`);
    }
  }

  private pickDownloadDir(): void {
    StorageExporter.shared().pickRootDirectory().then((uri) => {
      if (uri !== undefined) {
        this.rootDirTick++;
        this.router().showToast(`保存位置已更新：${StorageExporter.shared().displayDirLabel()}`);
        // Auto-export any previously completed pendingAuth items with zero traffic
        DownloadScheduler.shared().onAppBecameActive();
      }
    });
  }

  @Builder
  sectionHeader(title: string) {
    Text(title)
      .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#6B7280')
      .margin({ left: 18, top: 14, bottom: 6 })
  }

  @Builder
  chevronRow(title: string, value: string, onTap: () => void) {
    Row() {
      Text(title).fontSize(15).fontColor('#111827')
      Blank()
      if (value.length > 0) {
        Text(value).fontSize(13).fontColor('#6B7280').margin({ right: 6 })
      }
      Text('›').fontSize(20).fontColor('#9CA3AF')
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 13, bottom: 13 })
    .onClick(() => { onTap(); })
  }

  @Builder
  divider() {
    Divider().color('#EEF0F2').margin({ left: 16 })
  }

  build() {
    Scroll() {
      Column() {
        Text('设置')
          .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#111827')
          .width('100%').padding({ left: 16, top: 14, bottom: 2 })

        // Group 1: 账号与通知
        this.sectionHeader('账号与通知')
        Column() {
          this.chevronRow('X 通知', this.loggedIn ? '' : '需登录', () => {
            this.router().openNotificationsEntry();
          })
          this.divider()
          Row() {
            Column({ space: 3 }) {
              Text('当前账号').fontSize(15).fontColor('#111827')
              if (this.loggedIn) {
                Text(`${SessionManager.shared().screenName.length > 0 ? SessionManager.shared().screenName + ' · ' : ''}${SessionManager.shared().currentUserId.length > 0 ? 'UID ' + SessionManager.shared().currentUserId : ''}`)
                  .fontSize(11).fontColor('#6B7280')
              } else {
                Text('未登录').fontSize(12).fontColor('#9CA3AF')
              }
            }
            .alignItems(HorizontalAlign.Start)
            Blank()
            if (!this.loggedIn) {
              Button('去登录').fontSize(12).fontColor(Color.White).backgroundColor('#1D9BF0')
                .height(32).borderRadius(16)
                .onClick(() => { this.router().requestLogin('homeTimeline'); })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 14, top: 12, bottom: 12 })

          this.divider()
          if (this.loggedIn) {
            Row() {
              Text('退出登录 / 切换账号').fontSize(15).fontColor('#111827').layoutWeight(1)
              Button('切换').fontSize(12).backgroundColor('#F3F4F6').fontColor('#111827').height(32)
                .margin({ right: 8 })
                .onClick(() => { this.router().requestLogoutConfirm(true); })
              Button('退出').fontSize(12).backgroundColor('#1AE11D48').fontColor('#E11D48').height(32)
                .onClick(() => { this.router().requestLogoutConfirm(false); })
            }
            .width('100%')
            .padding({ left: 16, right: 14, top: 10, bottom: 10 })
          } else {
            Row() {
              Text('登录 X 账号').fontSize(15).fontColor('#1D9BF0')
            }
            .width('100%')
            .padding({ left: 16, right: 14, top: 13, bottom: 13 })
            .onClick(() => { this.router().requestLogin('homeTimeline'); })
          }
        }
        .width('100%').backgroundColor(Color.White).borderRadius(12).margin({ left: 14, right: 14 })

        // Group 2: 下载与存储
        this.sectionHeader('下载与存储')
        Column() {
          Column({ space: 4 }) {
            Row() {
              Text('是否立即下载').fontSize(15).fontColor('#111827').layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.settings().settings.autoDownload })
                .selectedColor('#1D9BF0')
                .onChange((isOn: boolean) => {
                  // D6 red line: setter persists flag only; scheduler never modifies existing rows on this signal
                  this.settings().setAutoDownload(isOn);
                })
            }
            .width('100%')
            Text('仅影响新加入的任务。关闭时，新任务以暂停状态入队，不自动下载，避免占用浏览网速；需要时在下载页手动开始。')
              .fontSize(11).fontColor('#6B7280').width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 14, top: 12, bottom: 10 })

          this.divider()
          this.chevronRow('默认下载清晰度', this.qualityLabel(this.settings().settings.defaultQuality), () => {
            this.router().pushSettingsSub('quality');
          })
          this.divider()
          this.chevronRow('同时下载任务数', `${this.taskLimit} 个任务`, () => {
            this.router().pushSettingsSub('concurrency');
          })
          this.divider()
          this.chevronRow('单任务下载线程数', this.threadLimit === 0 ? '智能分配' : `${this.threadLimit} 线程`, () => {
            this.router().pushSettingsSub('threads');
          })
          this.divider()

          Column({ space: 4 }) {
            Row() {
              Text('仅 Wi-Fi 下载').fontSize(15).fontColor('#111827').layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.settings().settings.wifiOnly })
                .selectedColor('#1D9BF0')
                .onChange((isOn: boolean) => { this.settings().setWifiOnly(isOn); })
            }
            .width('100%')
            Text('开启后使用移动数据时暂停自动下载，Wi-Fi 恢复后自动继续')
              .fontSize(11).fontColor('#6B7280').width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 14, top: 12, bottom: 10 })

          this.divider()
          Column({ space: 6 }) {
            Row() {
              Text('保存位置').fontSize(15).fontColor('#111827')
              Blank()
              Button('选择目录').fontSize(12).backgroundColor('#E8F5FE').fontColor('#1D9BF0').height(32)
                .onClick(() => { this.pickDownloadDir(); })
            }
            .width('100%')
            Text(StorageExporter.shared().displayDirLabel())
              .fontSize(12).fontColor('#1D9BF0')
              .width('100%')
            Text('默认保存到所选目录的「X download」子目录；若系统不支持子目录则降级到所选目录并如实显示上方路径')
              .fontSize(11).fontColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 14, top: 12, bottom: 12 })

          this.divider()
          this.chevronRow('存储占用明细',
            `快照 ${this.mbString(SnapshotStore.shared().storageBytes())} · 临时 ${this.mbString(DownloadDao.shared().partialStorageBytes())}`,
            () => { this.router().pushSettingsSub('storageDetail'); })

          this.divider()
          Row() {
            Text('清理浏览快照').fontSize(15).fontColor('#E11D48')
          }
          .width('100%')
          .padding({ left: 16, right: 14, top: 13, bottom: 13 })
          .onClick(() => { this.router().requestClearSnapshotsConfirm(); })

          this.divider()
          Column({ space: 6 }) {
            Row() {
              Text('内置解析引擎自检').fontSize(15).fontColor('#111827').layoutWeight(1)
              Button(this.router().engineSelfChecking ? '检测中…' : '检测')
                .fontSize(12).backgroundColor('#1D9BF0').fontColor(Color.White).height(32)
                .enabled(!this.router().engineSelfChecking)
                .onClick(() => { this.router().runEngineSelfCheck(); })
            }
            .width('100%')
            if (this.router().engineSelfCheckText.length > 0) {
              Text(this.router().engineSelfCheckText)
                .fontSize(12).fontColor('#374151').width('100%')
            }
            Text('解析模块内置于 App 进程内运行，直接连接上游公开解析站与 CDN，无自建后台服务')
              .fontSize(11).fontColor('#6B7280').width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 16, right: 14, top: 12, bottom: 12 })
        }
        .width('100%').backgroundColor(Color.White).borderRadius(12).margin({ left: 14, right: 14 })

        // Group 3: 关于与法律
        this.sectionHeader('关于与法律')
        Column() {
          this.chevronRow('开源许可证', '', () => { this.router().pushSettingsSub('licenses'); })
          this.divider()
          this.chevronRow('使用与版权说明', '', () => { this.router().pushSettingsSub('legal'); })
          this.divider()
          this.chevronRow('侧载与调试签名说明', '覆盖安装续签指南', () => { this.router().pushSettingsSub('renew'); })
          this.divider()
          Row() {
            Text('版本号与开发者设置').fontSize(15).fontColor('#111827')
            Blank()
            Text('1.1.2（202612300948）').fontSize(13).fontColor('#6B7280')
          }
          .width('100%')
          .padding({ left: 16, right: 14, top: 13, bottom: 13 })
          .onClick(() => { this.handleVersionTap(); })
        }
        .width('100%').backgroundColor(Color.White).borderRadius(12).margin({ left: 14, right: 14 })

        // Group 4: 第 15 项「签名有效期」仅在能从系统可靠读到有效期时显示（读不到绝不伪造展示）
        Text('X 网页专用媒体浏览器与下载器 · HarmonyOS API 12 原生实现\n解析引擎内置于 App 进程内，无自建后台服务器')
          .fontSize(11).fontColor('#9CA3AF')
          .textAlign(TextAlign.Center)
          .width('100%')
          .margin({ top: 22, bottom: 30 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F6F7F9')
    .scrollBar(BarState.Off)
    .opacity(this.rootDirTick >= 0 ? 1 : 1)
  }
}

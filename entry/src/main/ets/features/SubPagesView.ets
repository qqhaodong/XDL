import { fileIo, picker } from '@kit.CoreFileKit';
import { AppConstants } from '../core/AppConstants';
import { DownloadTask, UnifiedMediaItem, MediaKind, SourceKind, isItemSelectable, kindBadge } from '../core/Models';
import { SettingsStore } from '../persistence/SettingsStore';
import { DownloadDao } from '../persistence/DownloadDao';
import { SnapshotStore } from '../snapshot/SnapshotStore';
import { ParseEngine } from '../parse/ParseEngine';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';
import { DownloadScheduler } from '../download/DownloadScheduler';
import { utf8Decode, utf8Encode } from '../core/Utf8';
import { BusinessWebHost, ExternalWebHost, LoginWebHost, WebRegistry, X_LOGIN_URL } from '../web/WebHost';
import { AppRouter, PushPageItem, LoginPresentationModel, MediaPickerDraftModel, ConfirmRequestModel } from './AppRouter';

function loadRawLicense(fileName: string): string {
  try {
    const ctx = getContext();
    const bytes = ctx.resourceManager.getRawFileContentSync(`licenses/${fileName}`);
    return utf8Decode(bytes);
  } catch (e) {
    return `未找到内置许可证文本文件：${fileName}`;
  }
}

@Component
export struct SettingsSubPageView {
  @Prop settingsKey: string = '';
  onBack: () => void = () => {};

  @State statsTick: number = 0;
  @State taskLimit: number = SettingsStore.shared().settings.maxConcurrentDownloads;
  @State threadLimit: number = SettingsStore.shared().settings.threadsPerDownload;
  @State logText: string = '';
  @State showLogs: boolean = false;

  private router(): AppRouter { return AppRouter.shared(); }
  private settings(): SettingsStore { return SettingsStore.shared(); }

  private titleForKey(): string {
    const k = this.settingsKey;
    switch (k) {
      case 'quality': return '默认下载清晰度';
      case 'concurrency': return '同时下载任务数';
      case 'threads': return '单任务下载线程数';
      case 'licenses': return '开源许可证';
      case 'legal': return '使用与版权说明';
      case 'renew': return '侧载与调试签名说明';
      case 'developer': return '开发者设置';
      case 'storageDetail': return '存储占用明细';
      default:
        if (k.startsWith('licenseText:')) return '许可证全文';
        return '详情';
    }
  }

  @Builder
  topBar(title: string) {
    Row() {
      Button('‹ 返回')
        .fontSize(15).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
        .padding({ left: 4, right: 8, top: 8, bottom: 8 })
        .onClick(() => { this.onBack(); })
      Text(title).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#111827').layoutWeight(1).textAlign(TextAlign.Center)
      Text('').width(56)
    }
    .width('100%')
    .height(52)
    .padding({ left: 12, right: 12 })
    .backgroundColor(Color.White)
    .border({ width: { bottom: 1 }, color: '#EEF0F2' })
  }

  @Builder
  infoBlock(title: string, body: string) {
    Column({ space: 6 }) {
      Text(title).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#111827')
      Text(body).fontSize(13).fontColor('#4B5563').lineHeight(20)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .backgroundColor(Color.White)
    .borderRadius(12)
    .margin({ bottom: 12 })
  }

  @Builder
  radioOption(label: string, sub: string, selected: boolean, onTap: () => void) {
    Row() {
      Column({ space: 3 }) {
        Text(label).fontSize(15).fontColor('#111827')
        if (sub.length > 0) Text(sub).fontSize(12).fontColor('#6B7280')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(selected ? '●' : '○').fontSize(20).fontColor(selected ? '#1D9BF0' : '#9CA3AF')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .onClick(() => { onTap(); })
  }

  @Builder
  licenseRow(title: string, subtitle: string, file: string) {
    Row() {
      Column({ space: 4 }) {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#111827')
        Text(subtitle).fontSize(12).fontColor('#6B7280')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('›').fontSize(20).fontColor('#9CA3AF')
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 13, bottom: 13 })
    .backgroundColor(Color.White)
    .borderRadius(10)
    .margin({ bottom: 8 })
    .onClick(() => { this.router().pushSettingsSub('licenseText:' + file); })
  }

  private refreshStats(): void {
    this.statsTick++;
    this.logText = DiagnosticsKit.shared().recentEntries().join('\n');
  }

  private async exportLogToUserFolder(): Promise<void> {
    try {
      const ctx = getContext();
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = ['XDL-diagnostics.log'];
      const uris = await docPicker.save(opts);
      if (uris.length === 0) return;
      const content = DiagnosticsKit.shared().recentEntries().join('\n');
      const f = fileIo.openSync(uris[0], fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try { fileIo.writeSync(f.fd, utf8Encode(content).buffer); } finally { fileIo.closeSync(f); }
      this.router().showToast('脱敏日志已导出');
    } catch (e) {
      this.router().showToast('日志导出已取消');
    }
  }

  private clearLocalThumbCache(): void {
    // Playback temp files: HarmonyOS plays directly from exported destination (no re-export copy); clear any temp cache dir if present
    this.router().showToast('本地播放直接使用已导出文件，无额外临时转存');
  }

  @Builder
  subBody() {
    Column() {
      if (this.settingsKey === 'quality') {
        Column({ space: 8 }) {
          Column() {
            this.radioOption('最高画质优先 (best)', '自动选择上游解析出的最高分辨率档位', this.settings().settings.defaultQuality === 'best', () => {
              this.settings().setDefaultQuality('best');
            })
            this.radioOption('1080p', '优先 1080p，无则就近降档', this.settings().settings.defaultQuality === '1080p', () => {
              this.settings().setDefaultQuality('1080p');
            })
            this.radioOption('720p', '优先 720p，节省流量', this.settings().settings.defaultQuality === '720p', () => {
              this.settings().setDefaultQuality('720p');
            })
            this.radioOption('480p', '优先 480p 小体积', this.settings().settings.defaultQuality === '480p', () => {
              this.settings().setDefaultQuality('480p');
            })
          }
          .backgroundColor(Color.White).borderRadius(12)
          Text('默认下载清晰度仅影响视频档位，图片始终下载原图（name=orig）。')
            .fontSize(12).fontColor('#6B7280').margin({ left: 4, top: 4 })
        }
        .width('100%').padding(14)
      } else if (this.settingsKey === 'concurrency') {
        Column({ space: 8 }) {
          Column() {
            ForEach(AppConstants.maxConcurrentDownloadsOptions, (n: number) => {
              this.radioOption(`${n} 个任务`, '', this.taskLimit === n, () => {
                this.taskLimit = n;
                this.settings().setMaxConcurrent(n);
              })
            }, (n: number) => `${n}`)
          }
          .backgroundColor(Color.White).borderRadius(12)
          Text('超出并发上限的任务会进入排队，调小上限不会强行中断正在下载的任务。')
            .fontSize(12).fontColor('#6B7280').margin({ left: 4, top: 4 })
        }
        .width('100%').padding(14)
      } else if (this.settingsKey === 'threads') {
        Column({ space: 8 }) {
          Column() {
            ForEach(AppConstants.threadsPerDownloadOptions, (n: number) => {
              this.radioOption(n === 0 ? '智能分配' : `${n} 线程`, '', this.threadLimit === n, () => {
                this.threadLimit = n;
                this.settings().setThreadsPerDownload(n);
              })
            }, (n: number) => `${n}`)
          }
          .backgroundColor(Color.White).borderRadius(12)
          Text('智能分配会按文件大小选择 1～8 线程。所有任务合计最多 32 线程，不支持分片时使用单线程。')
            .fontSize(12).fontColor('#6B7280').margin({ left: 4, top: 4 })
        }
        .width('100%').padding(14)
      } else if (this.settingsKey === 'licenses') {
        Column({ space: 8 }) {
          this.licenseRow('CcPlayer 1.1.2', 'Apache License 2.0（API 12 兼容版本）', 'CcPlayer-Apache2-LICENSE.txt')
          this.licenseRow('IjkPlayer 2.0.13', 'LGPL v2.1 or later（内核解码器与 FFmpeg 声明）', 'IjkPlayer-LGPLv21-LICENSE.txt')
          this.licenseRow('IjkPlayer NOTICE', '第三方组件声明文件', 'IjkPlayer-NOTICE.txt')
          this.licenseRow('MobileVLCKit 3.7.3（iOS 端使用，随附声明）', 'LGPL v2.1', 'MobileVLCKit-LGPLv2.1-LICENSE.txt')
          this.licenseRow('MobileVLCKit NEWS（随附说明）', '变更记录文件', 'MobileVLCKit-NEWS.txt')
        }
        .width('100%').padding(14)
      } else if (this.settingsKey.startsWith('licenseText:')) {
        Scroll() {
          Text(loadRawLicense(this.settingsKey.substring('licenseText:'.length)))
            .fontSize(12).fontColor('#1F2937').fontFamily('monospace').width('100%').padding(14)
        }
        .width('100%').layoutWeight(1).padding(12)
      } else if (this.settingsKey === 'legal') {
        Column({ space: 12 }) {
          this.infoBlock('1. 个人侧载与调试用途', '本应用面向个人侧载与开发者调试签名场景。请仅下载你拥有版权或已获授权公开分享的媒体内容，遵守所在地法律法规与平台服务条款。')
          this.infoBlock('2. 内置解析引擎架构', '解析引擎原生内置于 App 进程内直接运行，直接连接上游公开解析页（twittervideodownloader.com）获取公开媒体直链，再由本机直连 CDN（video.twimg.com / pbs.twimg.com）传输文件；不含任何自建后台服务器，不上传你的 X Cookie。')
          this.infoBlock('3. 隐私与 Cookie 保护', '密码、短信/邮箱验证码、两步验证均在 x.com 官方网页内完成，原生不读取也不保存密码。登录 Cookie 仅加密存储于系统安全存储（Keychain / Asset Store）用于冷启动免登，退出登录时彻底清理。')
          Button('查看侧载与调试签名续签说明')
            .fontSize(14).fontColor('#1D9BF0').backgroundColor('#E8F5FE')
            .width('100%').height(44).borderRadius(10)
            .onClick(() => { this.router().pushSettingsSub('renew'); })
        }
        .width('100%').padding(14)
      } else if (this.settingsKey === 'renew') {
        Column({ space: 12 }) {
          this.infoBlock('核心原则：切勿卸载覆盖续签', '续签必须使用「相同的 Bundle ID / bundleName」进行覆盖安装，切勿先卸载 App。卸载会清空本机数据库（下载记录）、尚未导出的沙箱 .part 临时文件以及浏览快照。')
          this.infoBlock('iOS 侧载（iOS 16+，个人开发者证书 7 天有效期）',
            '1. 使用 Xcode 打开 apps/ios/XMediaDownloader.xcodeproj，在 Signing & Capabilities 勾选你的 Apple ID Team（Automatically manage signing）。\n' +
            '2. 保持固定 Bundle ID：com.personal.xdlbrowser（若你的个人账号对 Bundle ID 有冲突限制，可改一次自己的专属后缀后保持固定不再改）。\n' +
            '3. 连接 iPhone 点击 Run 真机安装；若电脑不在身边也可用 AltStore / SideStore / Sideloadly 用同一 .ipa 与同一 Apple ID 覆盖续签。\n' +
            '4. 到期前 3 天 App 会在首页和设置页给出提醒（读取 embedded.mobileprovision 的 ExpirationDate）。')
          this.infoBlock('HarmonyOS NEXT（API 12+，开发者调试签名 Profile）',
            '1. 用 DevEco Studio 打开 apps/harmony，进入 File → Project Structure → Signing Configs，登录华为开发者账号并勾选「Automatically generate signature」（自动调试签名）。\n' +
            '2. 保持固定 bundleName：com.personal.xdlbrowser（与 AppScope/app.json5 一致）。\n' +
            '3. 命令行覆盖安装：先执行 hvigorw assembleHap 生成签名 HAP，再执行 hdc install -r entry/build/default/outputs/default/entry-default-signed.hap。\n' +
            '4. 使用 -r（replace）参数即覆盖安装，保留应用沙箱、下载数据库与未完成任务；请勿先 hdc uninstall。')
        }
        .width('100%').padding(14)
      } else if (this.settingsKey === 'developer') {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Text('内置解析引擎运行统计（无后端服务器）').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#4B5563')
            Row() {
              Text('累计上游请求次数').fontSize(14).layoutWeight(1)
              Text(`${ParseEngine.shared().getStats().totalRequests}`).fontSize(14).fontColor('#6B7280')
            }
            Row() {
              Text('4 分钟缓存命中次数').fontSize(14).layoutWeight(1)
              Text(`${ParseEngine.shared().getStats().cacheHits}`).fontSize(14).fontColor('#6B7280')
            }
            Row() {
              Text('失败次数').fontSize(14).layoutWeight(1)
              Text(`${ParseEngine.shared().getStats().failures}`).fontSize(14).fontColor('#6B7280')
            }
            Row() {
              Text('最近一次上游耗时').fontSize(14).layoutWeight(1)
              Text(`${ParseEngine.shared().getStats().lastUpstreamLatencyMs} ms`).fontSize(14).fontColor('#6B7280')
            }
            Button('刷新统计').fontSize(13).backgroundColor('#F3F4F6').fontColor('#111827')
              .onClick(() => { this.refreshStats(); })
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)

          Column({ space: 10 }) {
            Button('清空解析缓存（4 分钟结果缓存）')
              .fontSize(13).backgroundColor('#F3F4F6').fontColor('#111827')
              .onClick(() => {
                ParseEngine.shared().clearCache();
                this.router().showToast('解析结果缓存已清空');
              })
            Row() {
              Column({ space: 3 }) {
                Text('模拟上游解析故障（upstream_error）').fontSize(14).fontColor('#111827')
                Text('开启后内置引擎在本地直接抛出 upstream_error，用于测试部分失败下图片仍可下载与视频重试链路')
                  .fontSize(11).fontColor('#6B7280')
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.settings().settings.devSimulateUpstreamFailure })
                .selectedColor('#E11D48')
                .onChange((on: boolean) => {
                  this.settings().setDevSimulateFailure(on);
                  this.statsTick++;
                })
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)

          Column({ space: 10 }) {
            Text('诊断与日志（已自动脱敏 Cookie/Token 参数）').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#4B5563')
            Row({ space: 10 }) {
              Button('查看最近日志').fontSize(12).backgroundColor('#F3F4F6').fontColor('#111827')
                .onClick(() => {
                  this.showLogs = !this.showLogs;
                  this.refreshStats();
                })
              Button('导出脱敏日志').fontSize(12).backgroundColor('#E8F5FE').fontColor('#1D9BF0')
                .onClick(() => { this.exportLogToUserFolder(); })
              Button('清理播放临时缓存').fontSize(12).backgroundColor('#F3F4F6').fontColor('#111827')
                .onClick(() => { this.clearLocalThumbCache(); })
            }
            if (this.showLogs) {
              Scroll() {
                Text(this.logText.length > 0 ? this.logText : '暂无诊断日志')
                  .fontSize(10).fontFamily('monospace').fontColor('#374151')
              }
              .width('100%').height(220).backgroundColor('#F9FAFB').borderRadius(8).padding(8)
            }
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)

          Row() {
            Text('当前架构').fontSize(14).layoutWeight(1)
            Text('App 内置解析引擎').fontSize(14).fontColor('#6B7280')
          }
          .width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)

          Text('解析模块已原生集成进 App 进程，不提供远程服务器 Base URL 或 API Key 配置。')
            .fontSize(11).fontColor('#9CA3AF')
        }
        .width('100%').padding(14)
      } else {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            Text('沙箱占用明细（不含已导出到设备目录的文件）').fontSize(13).fontWeight(FontWeight.Medium).fontColor('#4B5563')
            Row() {
              Text('浏览快照缓存').fontSize(14).layoutWeight(1)
              Text(`${(SnapshotStore.shared().storageBytes() / 1048576.0).toFixed(2)} MB`).fontSize(14).fontColor('#6B7280')
            }
            Row() {
              Text('下载临时文件（.part）').fontSize(14).layoutWeight(1)
              Text(`${(DownloadDao.shared().partialStorageBytes() / 1048576.0).toFixed(2)} MB`).fontSize(14).fontColor('#6B7280')
            }
          }
          .alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)

          Column() {
            Text('清理浏览快照').fontSize(15).fontColor('#E11D48')
          }
          .width('100%').padding(14).backgroundColor(Color.White).borderRadius(12)
          .onClick(() => { this.router().requestClearSnapshotsConfirm(); })
        }
        .width('100%').padding(14)
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      this.topBar(this.titleForKey())
      if (this.settingsKey.startsWith('licenseText:')) {
        this.subBody()
      } else {
        Scroll() {
          this.subBody()
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F6F7F9')
    .opacity(this.statsTick >= 0 ? 1 : 1)
  }
}

/**
 * Push page host for P-07 Notifications (business Web with bridge) and P-08 External (NO bridge, isolated).
 */
@Component
export struct PushWebPageView {
  @Prop page: PushPageItem = { id: '', kind: '', url: '', settingsKey: '', title: '' };
  onBack: () => void = () => {};

  aboutToDisappear(): void {
    if (this.page.kind === 'notifications') {
      WebRegistry.shared().remove(this.page.id);
    }
  }

  build() {
    Column() {
      Row() {
        Button('‹ 返回')
          .fontSize(15).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
          .onClick(() => {
            // Delegate to router so notifications sub-route goes back inside Web first (§3.3)
            this.onBack();
          })
        Text(this.page.kind === 'notifications' ? '通知' : this.page.title)
          .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#111827')
          .layoutWeight(1).textAlign(TextAlign.Center)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.page.kind === 'notifications') {
          Button('刷新').fontSize(13).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
            .onClick(() => { AppRouter.shared().manualRefreshAuxiliary(this.page.id); })
        } else {
          Button('关闭').fontSize(13).fontColor('#6B7280').backgroundColor(Color.Transparent)
            .onClick(() => { AppRouter.shared().popTopPushPage(); })
        }
      }
      .width('100%').height(50).padding({ left: 10, right: 10 })
      .backgroundColor(Color.White).border({ width: { bottom: 1 }, color: '#EEF0F2' })

      if (this.page.kind === 'notifications') {
        BusinessWebHost({
          slotKey: this.page.id,
          kind: 'notifications',
          startUrl: AppConstants.notificationsUrl,
          contextKey: 'notifications',
          isActive: true
        })
          .layoutWeight(1)
      } else {
        ExternalWebHost({
          slotKey: this.page.id,
          startUrl: this.page.url
        })
          .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.White)
  }
}

/**
 * P-05 Login overlay container.
 */
@Component
export struct LoginOverlayView {
  @State loginHint: string = '';
  @Prop login: LoginPresentationModel = { id: '', targetKind: '', targetUrl: '', slotKey: '' };

  aboutToDisappear(): void {
    WebRegistry.shared().remove(this.login.slotKey);
  }

  build() {
    Column() {
      Row() {
        Button('取消')
          .fontSize(14).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
          .onClick(() => {
            AppRouter.shared().showConfirm(
              '取消登录？',
              '取消后需要登录的功能将暂时不可用，可稍后重新登录。',
              '确认取消登录',
              true,
              false,
              (_c: boolean) => { AppRouter.shared().cancelLogin(); }
            );
          })
        Column({ space: 2 }) {
          Text('登录 X 账号').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#111827')
          Text('X 官方网页 · 原生不读取密码').fontSize(10).fontColor('#6B7280')
        }
        .alignItems(HorizontalAlign.Center).layoutWeight(1)
        Button('重新开始')
          .fontSize(13).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
          .onClick(() => {
            const slot = WebRegistry.shared().slots.get(this.login.slotKey);
            if (slot !== undefined) slot.navigateTo(X_LOGIN_URL);
          })
      }
      .width('100%').height(54).padding({ left: 10, right: 12 })
      .backgroundColor(Color.White).border({ width: { bottom: 1 }, color: '#EEF0F2' })

      LoginWebHost({
        slotKey: this.login.slotKey,
        onLoginHint: (hint: string) => { this.loginHint = hint; }
      })
        .layoutWeight(1)

      Text(this.loginHint || '「使用密码」没有反应？点「重新开始」，试用 X 用户名（@ 后的部分）登录。请按网页提示完成验证。')
        .fontSize(12).fontColor(this.loginHint ? '#B45309' : '#4B5563')
        .padding({ left: 14, right: 14, top: 8, bottom: 10 })
        .width('100%').backgroundColor('#F9FAFB')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.White)
  }
}

@Component
struct MediaPickerCardView {
  @Prop item: UnifiedMediaItem = {
    id: '', tweetId: '', tweetUrl: '', kind: MediaKind.Image, videoIndex: undefined, imageIndex: undefined,
    imageMediaKey: undefined, mediaOrder: 1, quality: '', qualityLabel: '', format: '', width: 0, height: 0,
    remoteUrl: '', thumbRemoteUrl: undefined, previewUrl: undefined, urlLarge: undefined,
    sourceKind: SourceKind.SelfMedia, originTab: 'home', isFailed: false, errorMessage: '',
    inActiveQueue: false, downloadedBefore: false, defaultChecked: false
  };
  @Prop isChecked: boolean = false;

  private canPick(): boolean {
    return !this.item.isFailed && !this.item.inActiveQueue;
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.item.thumbRemoteUrl !== undefined && (this.item.thumbRemoteUrl ?? '').length > 0) {
          Image(this.item.thumbRemoteUrl)
            .width('100%').height(120).objectFit(ImageFit.Cover)
        } else {
          Column().width('100%').height(120).backgroundColor('#E5E7EB')
        }

        // Selection indicator top-right (or left)
        Text(this.canPick() ? (this.isChecked ? '✓' : '') : '')
          .width(24).height(24).borderRadius(12)
          .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Color.White)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.canPick() ? (this.isChecked ? '#1D9BF0' : '#88FFFFFF') : '#667F7F7F')
          .margin(8)

        // Type badge bottom-left
        Text(kindBadge(this.item.kind) + (this.item.videoIndex !== undefined && this.item.kind !== MediaKind.Image ? ` ${this.item.videoIndex}` : ''))
          .fontSize(10).fontColor(Color.White)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor('#99000000').borderRadius(4)
          .margin({ left: 6, bottom: 6 })
      }
      .width('100%').height(120)

      if (this.item.isFailed) {
        Column({ space: 4 }) {
          Text('视频解析失败').fontSize(12).fontWeight(FontWeight.Medium).fontColor('#E11D48')
          Text(this.item.errorMessage.length > 0 ? this.item.errorMessage : '暂时无法获取片源')
            .fontSize(10).fontColor('#6B7280').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Button(this.item.qualityLabel === '重试解析中…' ? '解析中…' : '重试')
            .fontSize(11).fontColor(Color.White).backgroundColor('#1D9BF0')
            .height(28).borderRadius(14)
            .enabled(this.item.qualityLabel !== '重试解析中…')
            .onClick(() => { AppRouter.shared().retryFailedPickerItem(this.item.id); })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%').padding(8)
      } else {
        Row({ space: 6 }) {
          if (this.item.inActiveQueue) {
            Text('队列中').fontSize(9).fontColor(Color.White).backgroundColor('#1D9BF0').padding({ left: 4, right: 4, top: 1, bottom: 1 }).borderRadius(3)
          }
          if (this.item.downloadedBefore) {
            Text('已下载过').fontSize(9).fontColor('#16A34A').backgroundColor('#1A16A34A').padding({ left: 4, right: 4, top: 1, bottom: 1 }).borderRadius(3)
          }
          Text(this.item.qualityLabel).fontSize(11).fontColor('#4B5563')
        }
        .width('100%').padding({ left: 8, right: 8, top: 6, bottom: 8 })
      }
    }
    .width('100%')
    .backgroundColor(Color.White)
    .borderRadius(12)
    .clip(true)
    .border({ width: this.isChecked && this.canPick() ? 2 : 1, color: this.isChecked && this.canPick() ? '#1D9BF0' : '#E5E7EB' })
    .onClick(() => { AppRouter.shared().toggleDraftItem(this.item.id); })
  }
}

/**
 * M-01 Media picker modal sheet (multi-media or partial parse failure).
 */
@Component
export struct MediaPickerOverlay {
  @Prop draft: MediaPickerDraftModel = { id: '', tweetId: '', tweetUrl: '', items: [], domItems: [], videoDomCount: 0, originTab: 'home', checkedIds: [] };

  private selectableCount(): number {
    let c = 0;
    for (let i = 0; i < this.draft.items.length; i++) {
      if (isItemSelectable(this.draft.items[i])) c++;
    }
    return c;
  }

  private allSelectableChecked(): boolean {
    let sel = 0;
    for (let i = 0; i < this.draft.items.length; i++) {
      const it = this.draft.items[i];
      if (isItemSelectable(it)) {
        sel++;
        if (this.draft.checkedIds.indexOf(it.id) < 0) return false;
      }
    }
    return sel > 0;
  }

  private hasFailedItem(): boolean {
    for (let i = 0; i < this.draft.items.length; i++) {
      if (this.draft.items[i].isFailed) return true;
    }
    return false;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => {
          // Tapping outside card dismisses like cancel (0 tasks created)
          AppRouter.shared().mediaPickerDraft = undefined;
          AppRouter.shared().notify();
        })

      Column() {
        Row() {
          Column({ space: 3 }) {
            Text('选择要下载的文件').fontSize(17).fontWeight(FontWeight.Bold).fontColor('#111827')
            Text(`已选 ${this.draft.checkedIds.length} / 共 ${this.selectableCount()} 项`).fontSize(12).fontColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start).layoutWeight(1)
          Button(this.allSelectableChecked() ? '全不选' : '全选')
            .fontSize(13).fontColor('#1D9BF0').backgroundColor(Color.Transparent)
            .onClick(() => { AppRouter.shared().toggleDraftSelectAll(); })
          Button('✕')
            .fontSize(16).fontColor('#6B7280').backgroundColor(Color.Transparent)
            .onClick(() => { AppRouter.shared().mediaPickerDraft = undefined; AppRouter.shared().notify(); })
        }
        .width('100%').padding({ left: 16, right: 10, top: 14, bottom: 8 })

        if (this.hasFailedItem()) {
          Text('部分视频解析失败不影响其他图片下载；可点击失败卡片上的「重试」单独重新解析。')
            .fontSize(11).fontColor('#B45309')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor('#FEF3C7').borderRadius(8)
            .margin({ left: 16, right: 16, bottom: 8 })
        }

        Scroll() {
          Grid() {
            ForEach(this.draft.items, (it: UnifiedMediaItem) => {
              GridItem() {
                MediaPickerCardView({ item: it, isChecked: this.draft.checkedIds.indexOf(it.id) >= 0 })
              }
            }, (it: UnifiedMediaItem) => it.id)
          }
          .columnsTemplate('1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .padding({ left: 16, right: 16, bottom: 12 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)

        Row({ space: 12 }) {
          Button('取消')
            .fontSize(14).fontColor('#111827').backgroundColor('#F3F4F6')
            .layoutWeight(1).height(44).borderRadius(22)
            .onClick(() => { AppRouter.shared().mediaPickerDraft = undefined; AppRouter.shared().notify(); })
          Button(`下载 (${this.draft.checkedIds.length})`)
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
            .backgroundColor(this.draft.checkedIds.length > 0 ? '#1D9BF0' : '#A5D8F8')
            .layoutWeight(2).height(44).borderRadius(22)
            .enabled(this.draft.checkedIds.length > 0)
            .onClick(() => { AppRouter.shared().confirmMediaPicker(); })
        }
        .width('100%').padding({ left: 16, right: 16, top: 8, bottom: 26 })
        .backgroundColor(Color.White)
      }
      .width('100%')
      .height('86%')
      .backgroundColor('#F6F7F9')
      .borderRadius({ topLeft: 20, topRight: 20 })
    }
    .width('100%')
    .height('100%')
  }
}

/**
 * Unified confirmation modal (supports "同时删除已保存的原文件" toggle when deleting completed tasks).
 */
@Component
export struct ConfirmDialogOverlay {
  @Prop request: ConfirmRequestModel = {
    id: '', title: '', message: '', confirmTitle: '确认', isDestructive: false,
    showsDeleteOriginalToggle: false, deleteOriginalChecked: true, onConfirm: (_b: boolean) => {}
  };
  @State localDeleteOriginal: boolean = true;

  aboutToAppear(): void {
    this.localDeleteOriginal = this.request.deleteOriginalChecked;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%').height('100%').backgroundColor('#66000000')
        .onClick(() => {
          AppRouter.shared().activeConfirm = undefined;
          AppRouter.shared().notify();
        })

      Column({ space: 14 }) {
        Text(this.request.title).fontSize(17).fontWeight(FontWeight.Bold).fontColor('#111827')
        Scroll() {
          Text(this.request.message)
            .fontSize(13).fontColor('#4B5563').lineHeight(19)
        }
        .constraintSize({ maxHeight: 200 })
        .width('100%')

        if (this.request.showsDeleteOriginalToggle) {
          Row() {
            Text('同时删除已保存的原文件').fontSize(14).fontColor('#111827').layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.localDeleteOriginal })
              .selectedColor('#E11D48')
              .onChange((on: boolean) => { this.localDeleteOriginal = on; })
          }
          .width('100%')
          Text('关闭后仅移除 App 内记录，已保存到目录的原文件保留。')
            .fontSize(11).fontColor('#6B7280').width('100%')
        }

        Row({ space: 12 }) {
          Button('取消')
            .fontSize(14).fontColor('#111827').backgroundColor('#F3F4F6')
            .layoutWeight(1).height(42).borderRadius(21)
            .onClick(() => {
              AppRouter.shared().activeConfirm = undefined;
              AppRouter.shared().notify();
            })
          Button(this.request.confirmTitle)
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor(Color.White)
            .backgroundColor(this.request.isDestructive ? '#E11D48' : '#1D9BF0')
            .layoutWeight(1).height(42).borderRadius(21)
            .onClick(() => {
              const cb = this.request.onConfirm;
              const checked = this.localDeleteOriginal;
              AppRouter.shared().activeConfirm = undefined;
              AppRouter.shared().notify();
              cb(checked);
            })
        }
        .width('100%')
      }
      .width('84%')
      .padding(20)
      .backgroundColor(Color.White)
      .borderRadius(18)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }
}

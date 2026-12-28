import { DownloadTask, MediaKind, SourceKind } from '../core/Models';
import { DownloadScheduler } from '../download/DownloadScheduler';
import { StorageExporter } from '../download/StorageExporter';
import { SettingsStore } from '../persistence/SettingsStore';
import { DownloadDao } from '../persistence/DownloadDao';
import {
  taskStatusText, taskSizeText, taskByteString, taskMinuteTime, taskProgressFraction,
  taskProgressPercentText, taskCanPause, taskCanResumeOrRetry, taskCanStartFromList, taskIsVideoKind
} from '../core/TaskDisplay';
import { AppRouter } from './AppRouter';

function resumeWithWifiCheck(ids: string[]): void {
  if (ids.length === 0) return;
  const sched = DownloadScheduler.shared();
  if (sched.needsCellularConfirmation(ids)) {
    AppRouter.shared().showConfirm(
      '当前非 Wi-Fi 网络',
      `已开启「仅 Wi-Fi 下载」，是否仅本次使用移动网络下载这 ${ids.length} 项？`,
      '本次继续', false, false,
      (_c: boolean) => { sched.resumeManual(ids, true); }
    );
    return;
  }
  sched.resumeManual(ids);
}

@Component
struct DownloadTaskCard {
  @Prop task: DownloadTask = new DownloadTask();
  @Prop isCompleted: boolean = false;
  @Prop batchMode: boolean = false;
  @Prop isSelected: boolean = false;
  onToggleSelect: (id: string) => void = (_id: string) => {};
  onOpenMedia: (t: DownloadTask) => void = (_t: DownloadTask) => {};
  @State liveTick: number = 0;
  private liveTimer: number = -1;

  aboutToAppear(): void {
    this.syncLiveFields();
    this.liveTimer = setInterval(() => {
      this.syncLiveFields();
    }, 500);
  }

  aboutToDisappear(): void {
    if (this.liveTimer !== -1) {
      clearInterval(this.liveTimer);
      this.liveTimer = -1;
    }
  }

  private syncLiveFields(): void {
    const fresh = DownloadScheduler.shared().findTaskById(this.task.id);
    if (fresh !== undefined) {
      this.task.status = fresh.status;
      this.task.downloadedBytes = fresh.downloadedBytes;
      this.task.totalBytes = fresh.totalBytes;
      this.task.pauseReason = fresh.pauseReason;
      this.task.errorMessage = fresh.errorMessage;
      this.task.errorCode = fresh.errorCode;
      this.task.pendingSave = fresh.pendingSave;
    }
    this.liveTick++;
  }

  private statusColor(): string {
    const tick = this.liveTick; // subscribe card render scope to live timer ticks
    if (tick < 0) return '#6B7280';
    const s = this.task.status;
    if (s === 'downloading' || s === 'queued' || s === 'preparing') return '#1D9BF0';
    if (s === 'paused') return this.task.pauseReason === 'autoStartOff' ? '#E67E22' : '#6B7280';
    if (s === 'pendingAuth' || s === 'waitingWifi' || s === 'saving') return '#E67E22';
    if (s === 'failed') return '#E11D48';
    return '#16A34A';
  }

  private pauseTask(): void {
    DownloadScheduler.shared().pause([this.task.id]);
  }

  private authorizeSave(): void {
    const t = this.task;
    // Already authorized a download folder -> save directly with ZERO system picker prompts
    if (StorageExporter.shared().hasConfiguredRoot()) {
      AppRouter.shared().showToast('正在保存到已授权目录…');
      DownloadScheduler.shared().authorizeAndSave(t.id);
      return;
    }
    AppRouter.shared().showConfirm(
      '选择下载保存位置',
      '将为你打开系统目录选择器。默认保存到所选目录下的「X download」子目录（若系统不支持子目录会自动降级到所选目录并如实标注），已下载好的文件不会重复消耗流量。',
      '去选择目录',
      false,
      false,
      (_c: boolean) => {
        StorageExporter.shared().pickRootDirectory().then((picked) => {
          if (picked !== undefined) {
            DownloadScheduler.shared().authorizeAndSave(t.id);
          }
        });
      }
    );
  }

  private confirmDelete(): void {
    const t = this.task;
    const hasOriginal = t.isCompleted();
    AppRouter.shared().showConfirm(
      '删除该下载记录？',
      hasOriginal ? '已下载到设备的原文件由你决定是否一并删除。下载记录移除后不可恢复。' : '仅移除未完成的下载任务与沙箱临时文件，不影响已下载的其他文件。',
      '确认删除',
      true,
      hasOriginal,
      (checked: boolean) => {
        DownloadScheduler.shared().deleteTasks([t.id], hasOriginal && checked);
      }
    );
  }

  private thumbSource(): string {
    const u = this.task.thumbRemoteUrl ?? '';
    return u;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 10 }) {
        if (this.batchMode) {
          Text(this.isSelected ? '✓' : '')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Color.White)
            .width(22).height(22).borderRadius(11)
            .textAlign(TextAlign.Center)
            .backgroundColor(this.isSelected ? '#1D9BF0' : '#D1D5DB')
            .margin({ top: 12 })
        }

        Stack({ alignContent: Alignment.BottomEnd }) {
          if (this.thumbSource().length > 0) {
            Image(this.thumbSource())
              .width(66).height(66)
              .objectFit(ImageFit.Cover)
              .borderRadius(9)
              .backgroundColor('#E5E7EB')
          } else {
            Column()
              .width(66).height(66).borderRadius(9).backgroundColor('#E5E7EB')
          }
          Text(taskKindBadgeText(this.task.kind))
            .fontSize(9).fontColor(Color.White)
            .padding({ left: 4, right: 4, top: 2, bottom: 2 })
            .backgroundColor('#88000000')
            .borderRadius(5)
            .margin(3)
        }

        Column({ space: 4 }) {
          Text(this.task.fileName)
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor('#111827')
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })

          Row({ space: 6 }) {
            Text(taskMinuteTime(this.isCompleted ? this.task.completedAt : this.task.createdAt))
              .fontSize(11).fontColor('#6B7280')
            if (this.task.sourceKind === SourceKind.Quoted) {
              Text('引用媒体')
                .fontSize(9).fontColor('#1D9BF0')
                .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                .backgroundColor('#1A1D9BF0').borderRadius(3)
            }
          }

          if (this.isCompleted) {
            Text(taskByteString(this.task.fileSizeSaved !== undefined ? this.task.fileSizeSaved : this.task.downloadedBytes))
              .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#4B5563')
          } else {
            Row({ space: 4 }) {
              Text(`已下载 ${taskByteString(this.task.downloadedBytes)} / 总大小 ${this.task.totalBytes > 0 ? taskByteString(this.task.totalBytes) : '--'}`)
                .minFontSize(9).maxFontSize(11).maxLines(1).fontColor('#6B7280').layoutWeight(1)
              if (this.task.status === 'downloading') {
                Text(DownloadScheduler.shared().speedTextFor(this.task.id))
                  .minFontSize(9).maxFontSize(11).maxLines(1).fontColor('#1D9BF0').width(66).textAlign(TextAlign.End)
              }
            }
            .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .alignItems(VerticalAlign.Top)

      if (!this.isCompleted) {
        Row({ space: 8 }) {
          if (this.task.totalBytes > 0) {
            Progress({ value: taskProgressFraction(this.task) * 100, total: 100, type: ProgressType.Linear })
              .layoutWeight(1).color('#1D9BF0').height(6)
            Text(taskProgressPercentText(this.task))
              .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#1D9BF0').width(36)
          } else {
            LoadingProgress().width(18).height(18).color('#1D9BF0')
            Text(this.task.status === 'downloading' ? '连接中…' : '0%').fontSize(11).fontColor('#6B7280')
          }
        }

        Row({ space: 10 }) {
          Text(taskStatusText(this.task))
            .fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor(this.statusColor())
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor('#14' + this.statusColor().substring(1))
            .borderRadius(5)
        }

        if (this.task.errorMessage !== undefined && (this.task.errorMessage ?? '').length > 0 &&
            (this.task.status === 'failed' || this.task.status === 'pendingAuth')) {
          Text(this.task.errorMessage)
            .fontSize(11).fontColor('#D9363E').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }

        if (!this.batchMode) {
          Row({ space: 10 }) {
            if (this.task.status === 'pendingAuth' || (this.task.status === 'failed' && this.task.pendingSave)) {
              this.smallBtn(this.task.status === 'failed' ? '重新保存' : '授权并保存', true, false, () => { this.authorizeSave(); })
            } else {
              if (taskCanPause(this.task)) {
                this.smallBtn('暂停', false, false, () => { this.pauseTask(); })
              }
              if (taskCanResumeOrRetry(this.task)) {
                this.smallBtn(this.task.status === 'failed' ? '重试' : '继续', true, false, () => { resumeWithWifiCheck([this.task.id]); })
              }
            }
            Blank()
            this.smallBtn('删除', false, true, () => { this.confirmDelete(); })
          }
          .width('100%')
        }
      } else if (!this.batchMode) {
        Row() {
          Blank()
          Text(taskIsVideoKind(this.task.kind) ? '点击播放' : '点击查看大图')
            .fontSize(11).fontColor('#1D9BF0')
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(Color.White)
    .borderRadius(14)
    .margin({ bottom: 10 })
    .shadow({ radius: 3, color: '#0A000000', offsetY: 1 })
    .onClick(() => {
      if (this.batchMode) this.onToggleSelect(this.task.id);
      else if (this.isCompleted) this.onOpenMedia(this.task);
    })
  }

  @Builder
  smallBtn(title: string, primary: boolean, danger: boolean, action: () => void) {
    Button(title)
      .fontSize(12)
      .fontColor(danger ? '#E11D48' : (primary ? Color.White : '#111827'))
      .backgroundColor(danger ? '#1AE11D48' : (primary ? '#1D9BF0' : '#F3F4F6'))
      .padding({ left: 13, right: 13, top: 7, bottom: 7 })
      .borderRadius(8)
      .onClick((event?: ClickEvent) => {
        action();
      })
  }
}

function taskKindBadgeText(k: MediaKind): string {
  if (k === MediaKind.Video) return '视频';
  if (k === MediaKind.Gif) return '动图';
  return '图片';
}

@Component
export struct DownloadsView {
  @State batchMode: boolean = false;
  @State selectedIds: string[] = [];
  @State segUi: string = 'active';
  @State activeListUi: DownloadTask[] = [];
  @State completedListUi: DownloadTask[] = [];
  @State activeCountUi: number = 0;
  @State completedCountUi: number = 0;
  private unsubSched: (() => void) | undefined = undefined;
  private unsubSettings: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.segUi = SettingsStore.shared().settings.downloadSeg === 'completed' ? 'completed' : 'active';
    this.refreshLists();
    this.unsubSched = DownloadScheduler.shared().subscribe(() => {
      this.refreshLists();
    });
    this.unsubSettings = SettingsStore.shared().subscribe(() => {
      const s = SettingsStore.shared().settings.downloadSeg === 'completed' ? 'completed' : 'active';
      if (this.segUi !== s) {
        this.segUi = s;
        this.selectedIds = [];
      }
    });
  }

  aboutToDisappear(): void {
    if (this.unsubSched !== undefined) { this.unsubSched(); this.unsubSched = undefined; }
    if (this.unsubSettings !== undefined) { this.unsubSettings(); this.unsubSettings = undefined; }
  }

  private refreshLists(): void {
    // Read from the exact same canonical scheduler snapshot used by bottom tab badge (activeCount()).
    const act = this.sched().activeTasks().slice();
    const done = this.sched().completedTasks().slice();
    this.activeListUi = act;
    this.completedListUi = done;
    this.activeCountUi = this.sched().activeCount();
    this.completedCountUi = done.length;
  }

  private sched(): DownloadScheduler { return DownloadScheduler.shared(); }
  private router(): AppRouter { return AppRouter.shared(); }

  private currentSeg(): string {
    return this.segUi;
  }

  private setSeg(seg: string): void {
    this.segUi = seg === 'completed' ? 'completed' : 'active';
    SettingsStore.shared().setDownloadSegment(this.segUi);
    // Switching segment clears batch selection per red-line consistency rule
    this.selectedIds = [];
  }

  private toggleSelect(id: string): void {
    if (this.selectedIds.indexOf(id) >= 0) {
      this.selectedIds = this.selectedIds.filter((x: string) => x !== id);
    } else {
      this.selectedIds = this.selectedIds.concat([id]);
    }
  }

  private currentList(): DownloadTask[] {
    return this.currentSeg() === 'completed' ? this.completedListUi : this.activeListUi;
  }

  private isAllCurrentSelected(): boolean {
    const list = this.currentList();
    if (list.length === 0) return false;
    for (let i = 0; i < list.length; i++) {
      if (this.selectedIds.indexOf(list[i].id) < 0) return false;
    }
    return true;
  }

  private toggleSelectAll(): void {
    if (this.isAllCurrentSelected()) {
      this.selectedIds = [];
    } else {
      const ids: string[] = [];
      const list = this.currentList();
      for (let i = 0; i < list.length; i++) ids.push(list[i].id);
      this.selectedIds = ids;
    }
  }

  private batchPause(): void {
    this.sched().pause(this.selectedIds);
    this.batchMode = false;
    this.selectedIds = [];
  }

  private batchDownload(): void {
    const ids = this.selectedIds.slice();
    const summary = this.sched().summaryForSelection(ids);
    const msg = `已选 ${summary.selectedCount} 项，可开始 ${summary.actionableCount} 项，跳过 ${summary.skippedCount} 项（进行中或已完成项不会重复启动）。` +
      (summary.needsCellularConfirm ? '\n当前非 Wi-Fi 网络，是否仅本次使用移动数据继续？' : '');
    AppRouter.shared().showConfirm(
      '批量开始下载',
      msg,
      '确认开始',
      false,
      false,
      (_c: boolean) => {
        this.sched().resumeManual(ids, true);
        this.batchMode = false;
        this.selectedIds = [];
      }
    );
  }

  private batchDelete(): void {
    const ids = this.selectedIds.slice();
    if (ids.length === 0) {
      this.router().showToast('请先勾选要删除的任务');
      return;
    }
    const hasCompleted = this.currentSeg() === 'completed';
    AppRouter.shared().showConfirm(
      `批量删除 ${ids.length} 项记录？`,
      hasCompleted ? '默认会一并删除已保存的原文件（可关闭下方开关仅移除记录）。' : '将从队列中移除所选未完成任务并清理对应沙箱临时文件。',
      '确认删除',
      true,
      hasCompleted,
      (checked: boolean) => {
        this.sched().deleteTasks(ids, hasCompleted && checked).then(() => {
          this.batchMode = false;
          this.selectedIds = [];
        });
      }
    );
  }

  @Builder
  segmentButton(title: string, value: string) {
    Text(title)
      .fontSize(13)
      .fontWeight(this.currentSeg() === value ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.currentSeg() === value ? Color.White : '#111827')
      .backgroundColor(this.currentSeg() === value ? '#1D9BF0' : Color.Transparent)
      .padding({ left: 16, right: 16, top: 7, bottom: 7 })
      .borderRadius(8)
      .onClick(() => { this.setSeg(value); })
  }

  @Builder
  batchActionBtn(title: string, bg: string, fg: string, action: () => void) {
    Button(title)
      .fontSize(12).fontWeight(FontWeight.Medium)
      .fontColor(fg).backgroundColor(bg)
      .padding({ left: 14, right: 14, top: 9, bottom: 9 })
      .borderRadius(9)
      .onClick(() => { action(); })
  }

  @Builder
  taskListContent(isCompletedSeg: boolean) {
    Column() {
      if ((isCompletedSeg ? this.completedListUi : this.activeListUi).length === 0) {
        Column({ space: 10 }) {
          Text(isCompletedSeg ? '暂无已下载内容' : '当前没有进行中的下载任务')
            .fontSize(14).fontColor('#6B7280')
          Text(isCompletedSeg ? '下载完成的图片与视频会保存到本机目录并展示在这里' : '在推文页点击卡片下载按钮即可添加任务')
            .fontSize(12).fontColor('#9CA3AF')
        }
        .width('100%')
        .padding({ top: 80 })
        .alignItems(HorizontalAlign.Center)
      } else {
        List({ space: 0 }) {
          ForEach(isCompletedSeg ? this.completedListUi : this.activeListUi, (t: DownloadTask) => {
            ListItem() {
              DownloadTaskCard({
                task: t,
                isCompleted: isCompletedSeg,
                batchMode: this.batchMode,
                isSelected: this.selectedIds.indexOf(t.id) >= 0,
                onToggleSelect: (id: string) => { this.toggleSelect(id); },
                onOpenMedia: (task: DownloadTask) => { this.router().openCompletedTask(task); }
              })
            }
          }, (t: DownloadTask) => t.id)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 12, right: 12, top: 8 })
        .scrollBar(BarState.Auto)
      }

      if (this.batchMode) {
        Row({ space: 10 }) {
          if (this.currentSeg() === 'active') {
            this.batchActionBtn('批量暂停', '#F3F4F6', '#111827', () => { this.batchPause(); })
            this.batchActionBtn('批量下载', '#1D9BF0', '#FFFFFF', () => { this.batchDownload(); })
            Blank()
          }
          this.batchActionBtn('批量删除', '#1AE11D48', '#E11D48', () => { this.batchDelete(); })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 12 })
        .backgroundColor(Color.White)
        .border({ width: { top: 1 }, color: '#E5E7EB' })
      }
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column() {
      // Top header
      Row() {
        if (this.batchMode) {
          Button('取消').fontSize(14).backgroundColor(Color.Transparent).fontColor('#1D9BF0')
            .onClick(() => { this.batchMode = false; this.selectedIds = []; })
          Text(`已选 ${this.selectedIds.length} 项`)
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor('#111827').margin({ left: 8 })
          Blank()
          Button(this.isAllCurrentSelected() ? '取消全选' : '全选')
            .fontSize(14).backgroundColor(Color.Transparent).fontColor('#1D9BF0')
            .onClick(() => { this.toggleSelectAll(); })
        } else {
          Text('下载').fontSize(22).fontWeight(FontWeight.Bold).fontColor('#111827')
          Blank()
          Button('管理').fontSize(14).backgroundColor(Color.Transparent).fontColor('#1D9BF0')
            .onClick(() => {
              this.batchMode = true;
              this.selectedIds = [];
            })
          if (this.segUi === 'active') {
            Button('全部暂停')
              .fontSize(14).fontColor('#1D9BF0').backgroundColor('#E8F5FE')
              .padding({ left: 10, right: 10 }).margin({ right: 8 })
              .enabled(this.activeListUi.some(taskCanPause))
              .onClick(() => {
                const ids = this.sched().activeTasks().filter(taskCanPause).map((t: DownloadTask) => t.id);
                if (ids.length > 0) this.sched().pause(ids);
              })
            Button('开始下载')
              .fontSize(14).fontColor(Color.White).backgroundColor('#1D9BF0')
              .padding({ left: 10, right: 10 })
              .enabled(this.activeListUi.some(taskCanStartFromList))
              .onClick(() => {
                const ids = this.sched().activeTasks().filter(taskCanStartFromList).map((t: DownloadTask) => t.id);
                resumeWithWifiCheck(ids);
              })
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 12, top: 14, bottom: 10 })

      // Segmented control
      Row({ space: 4 }) {
        this.segmentButton(`正在下载 (${this.activeCountUi})`, 'active')
        this.segmentButton(`已下载 (${this.completedCountUi})`, 'completed')
      }
      .width('auto')
      .padding(3)
      .backgroundColor('#F3F4F6')
      .borderRadius(10)
      .margin({ left: 16, bottom: 6 })

      // Dual lists mounted simultaneously to preserve per-segment scroll position
      Stack() {
        Column() {
          this.taskListContent(false)
        }
        .width('100%').height('100%')
        .visibility(this.currentSeg() === 'active' ? Visibility.Visible : Visibility.Hidden)

        Column() {
          this.taskListContent(true)
        }
        .width('100%').height('100%')
        .visibility(this.currentSeg() === 'completed' ? Visibility.Visible : Visibility.Hidden)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F6F7F9')
  }
}

import { connection } from '@kit.NetworkKit';
import { AppConstants } from '../core/AppConstants';
import {
  DownloadTask, TaskStatus, PauseReason, MediaKind, UnifiedMediaItem, isItemSelectable
} from '../core/Models';
import { RangeSupport } from '../core/RangeSupport';
import { DownloadDao, BatchEnqueueResult } from '../persistence/DownloadDao';
import { SettingsStore } from '../persistence/SettingsStore';
import { SessionManager } from '../session/SessionManager';
import { ParseEngine } from '../parse/ParseEngine';
import { TransferWorker, TransferOutcome, WorkerOutcomeKind, probeSize } from './TransferEngine';
import { StorageExporter } from './StorageExporter';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';

export function isOnWiFiNow(): boolean {
  try {
    const handle = connection.getDefaultNetSync();
    if (!handle || handle.netId === 0) return false;
    const caps = connection.getNetCapabilitiesSync(handle);
    for (let i = 0; i < caps.bearerTypes.length; i++) {
      if (caps.bearerTypes[i] === connection.NetBearType.BEARER_WIFI) return true;
    }
    // When VPN is enabled, defaultNet is the VPN bearer; underlying physical Wi-Fi still exists.
    const allNets = connection.getAllNetsSync();
    for (let i = 0; i < allNets.length; i++) {
      try {
        const nc = connection.getNetCapabilitiesSync(allNets[i]);
        for (let j = 0; j < nc.bearerTypes.length; j++) {
          if (nc.bearerTypes[j] === connection.NetBearType.BEARER_WIFI) return true;
        }
      } catch (e2) {}
    }
    return false;
  } catch (e) {
    return false;
  }
}

export function isOnlineNow(): boolean {
  try {
    const handle = connection.getDefaultNetSync();
    if (!handle || handle.netId === 0) return false;
    const caps = connection.getNetCapabilitiesSync(handle);
    return caps.bearerTypes.length > 0;
  } catch (e) {
    return false;
  }
}

export interface BatchConfirmSummary {
  selectedCount: number;
  actionableCount: number;
  skippedCount: number;
  needsCellularConfirm: boolean;
}

export class DownloadScheduler {
  private static instance: DownloadScheduler = new DownloadScheduler();
  static shared(): DownloadScheduler { return DownloadScheduler.instance; }

  tasks: DownloadTask[] = [];
  private workers: Map<string, TransferWorker> = new Map<string, TransferWorker>();
  private activeLoops: Map<string, boolean> = new Map<string, boolean>();
  private speedMap: Map<string, number> = new Map<string, number>();
  private ignoreWifiOnceIds: Map<string, boolean> = new Map<string, boolean>();
  private pauseRequestedIds: Map<string, PauseReason> = new Map<string, PauseReason>();
  private started: boolean = false;
  private probed: Set<string> = new Set<string>();
  private probing: number = 0;

  private probeSizes(): void {
    if (!isOnlineNow() || (SettingsStore.shared().settings.wifiOnly && !isOnWiFiNow())) return;
    for (let i = 0; i < this.tasks.length && this.probing < 2; i++) {
      const task = this.tasks[i];
      if (task.status !== TaskStatus.Paused && task.status !== TaskStatus.Queued) continue;
      if (task.totalBytes > 0 || task.downloadedBytes > 0 || task.pendingSave ||
          this.probed.has(task.id) || this.activeLoops.has(task.id)) continue;
      this.probed.add(task.id);
      this.probing++;
      const url = task.kind === MediaKind.Image ? RangeSupport.imageFallbackLadder(task.remoteUrl)[0] : task.remoteUrl;
      probeSize(url).then((bytes: number) => {
        const current = DownloadDao.shared().fetchById(task.id);
        if (bytes > 0 && current && current.remoteUrl === task.remoteUrl && !this.activeLoops.has(task.id) &&
            (current.status === TaskStatus.Paused || current.status === TaskStatus.Queued) &&
            current.downloadedBytes === 0 && current.totalBytes <= 0 && !current.pendingSave) {
          DownloadDao.shared().updateProgress(task.id, 0, bytes);
          this.refreshFromDB();
        }
      }).catch(() => {}).finally(() => {
        this.probing--;
        this.probeSizes();
      });
    }
  }
  private netTimerId: number = -1;
  private listeners: Array<() => void> = [];
  private lastOnline: boolean = true;
  private lastWifi: boolean = true;

  onToast: ((msg: string) => void) | undefined = undefined;
  onTasksChangedForTweet: ((tweetIds: string[]) => void) | undefined = undefined;

  subscribe(l: () => void): () => void {
    this.listeners.push(l);
    return (): void => { this.listeners = this.listeners.filter((x: () => void) => x !== l); };
  }

  private emit(): void {
    for (let i = 0; i < this.listeners.length; i++) this.listeners[i]();
  }

  init(): void {
    if (this.started) return;
    this.started = true;
    const s = SettingsStore.shared().settings;
    DownloadDao.shared().reconcileOnLaunch(s.autoDownload, isOnlineNow() && (!s.wifiOnly || isOnWiFiNow()));
    this.refreshFromDB();
    this.kick();
    // Auto-resume tasks previously failed on transient network errors (resume from existing .part bytes)
    const netFailedIds: string[] = [];
    const allAfter = DownloadDao.shared().fetchAll();
    for (let i = 0; i < allAfter.length; i++) {
      if (allAfter[i].status === TaskStatus.Failed && allAfter[i].errorCode === 'network_error') netFailedIds.push(allAfter[i].id);
    }
    if (netFailedIds.length > 0) {
      DiagnosticsKit.shared().log('download', `自动恢复网络失败任务继续下载 count=${netFailedIds.length}`);
      this.resumeManual(netFailedIds, true);
    }
    // Clean up zombie pendingAuth rows whose .part file was already removed (no re-download needed unless user taps retry)
    const allNow = DownloadDao.shared().fetchAll();
    for (let i = 0; i < allNow.length; i++) {
      const t = allNow[i];
      if (t.status === TaskStatus.PendingAuth && DownloadDao.shared().partialBytes(t.id) <= 0) {
        DownloadDao.shared().updateStatus(t.id, TaskStatus.Failed, undefined, 'part_missing', '临时文件已清理；若仍需保存请点「重试」重新下载', false);
      }
    }
    this.refreshFromDB();

    SettingsStore.shared().subscribe(() => {
      // D6 red line: NEVER touch existing tasks when autoDownload flips!
      this.handleWifiOnlyChange();
      this.kick();
    });

    this.lastOnline = isOnlineNow();
    this.lastWifi = isOnWiFiNow();
    this.netTimerId = setInterval(() => {
      const online = isOnlineNow();
      const wifi = isOnWiFiNow();
      if (online !== this.lastOnline || wifi !== this.lastWifi) {
        const prevOnline = this.lastOnline;
        const prevWifi = this.lastWifi;
        this.lastOnline = online;
        this.lastWifi = wifi;
        this.handleNetworkChange(prevOnline, prevWifi, online, wifi);
      }
    }, 3500);
    // Self-heal watchdog: pick up any Queued or orphan Downloading task (DB says downloading but loop died) every 15s
    setInterval(() => {
      try { this.kick(); } catch (e) {}
    }, 15000);
  }

  refreshFromDB(): void {
    this.tasks = DownloadDao.shared().fetchAll();
    this.emit();
  }

  activeTasks(): DownloadTask[] {
    return this.tasks.filter((t: DownloadTask) => !t.isCompleted());
  }

  completedTasks(): DownloadTask[] {
    return this.tasks.filter((t: DownloadTask) => t.isCompleted());
  }

  activeCount(): number {
    // Unified with DownloadsView 'active' segment list (same canonical snapshot this.tasks, same predicate !isCompleted())
    let c = 0;
    for (let i = 0; i < this.tasks.length; i++) {
      if (!this.tasks[i].isCompleted()) c++;
    }
    return c;
  }

  findTaskById(id: string): DownloadTask | undefined {
    for (let i = 0; i < this.tasks.length; i++) {
      if (this.tasks[i].id === id) return this.tasks[i];
    }
    return DownloadDao.shared().fetchById(id);
  }

  speedForTask(id: string): number {
    return this.speedMap.get(id) ?? 0;
  }

  speedTextFor(id: string): string {
    const bps = this.speedForTask(id);
    if (bps < 0) return '重连等待中…';
    if (bps <= 1024) return bps > 32 ? `${Math.round(bps)} B/s` : '0 KB/s';
    if (bps < 1024 * 1024) return `${(bps / 1024).toFixed(bps >= 102400 ? 0 : 1)} KB/s`;
    return `${(bps / (1024 * 1024)).toFixed(1)} MB/s`;
  }

  debugState(): string {
    const s = SettingsStore.shared().settings;
    const nonDone = DownloadDao.shared().fetchAll().filter((t: DownloadTask) => !t.isCompleted());
    const brief: string[] = [];
    for (let i = 0; i < Math.min(nonDone.length, 8); i++) {
      const t = nonDone[i];
      brief.push(`${t.tweetId.slice(-6)}:${t.status}:${t.downloadedBytes}${t.pendingSave ? ':ps' : ''}`);
    }
    return `loops=${this.activeLoops.size} workers=${this.workers.size} maxC=${s.maxConcurrentDownloads} wifi=${isOnWiFiNow()} online=${isOnlineNow()} tasks=[${brief.join(', ')}]`;
  }

  summaryForSelection(ids: string[]): BatchConfirmSummary {
    const selected: DownloadTask[] = [];
    for (let i = 0; i < this.tasks.length; i++) {
      if (ids.indexOf(this.tasks[i].id) >= 0) selected.push(this.tasks[i]);
    }
    let actionable = 0;
    for (let i = 0; i < selected.length; i++) {
      const t = selected[i];
      if (t.pendingSave || t.canResumeOrRetry()) actionable++;
    }
    return {
      selectedCount: selected.length,
      actionableCount: actionable,
      skippedCount: selected.length - actionable,
      needsCellularConfirm: this.needsCellularConfirmation(ids)
    };
  }

  private handleWifiOnlyChange(): void {
    const wifiOnly = SettingsStore.shared().settings.wifiOnly;
    const wifi = isOnWiFiNow();
    if (wifiOnly && !wifi) {
      const active = this.activeTasks();
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        if ((t.status === TaskStatus.Queued || t.status === TaskStatus.Downloading || t.status === TaskStatus.Preparing) &&
            !this.ignoreWifiOnceIds.has(t.id)) {
          DownloadDao.shared().updateStatus(t.id, TaskStatus.WaitingWifi, PauseReason.Wifi);
          this.cancelWorkerOnly(t.id);
        }
      }
    } else if (!wifiOnly) {
      const active = this.activeTasks();
      for (let i = 0; i < active.length; i++) {
        if (active[i].status === TaskStatus.WaitingWifi) {
          DownloadDao.shared().updateStatus(active[i].id, TaskStatus.Queued, undefined);
        }
      }
    }
    this.refreshFromDB();
  }

  private handleNetworkChange(prevOnline: boolean, prevWifi: boolean, online: boolean, wifi: boolean): void {
    const s = SettingsStore.shared().settings;
    const active = this.activeTasks();
    if (!online || (s.wifiOnly && !wifi)) {
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        if (this.ignoreWifiOnceIds.has(t.id)) continue;
        if (t.status === TaskStatus.Downloading || t.status === TaskStatus.Queued || t.status === TaskStatus.Preparing) {
          if (!online) {
            DownloadDao.shared().updateStatus(t.id, TaskStatus.Paused, PauseReason.Network);
          } else {
            DownloadDao.shared().updateStatus(t.id, TaskStatus.WaitingWifi, PauseReason.Wifi);
          }
          this.cancelWorkerOnly(t.id);
        }
      }
    } else {
      // Network recovered: auto-resume ONLY auto-paused tasks (never manual pause `user` or `autoStartOff`)
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        if (t.status === TaskStatus.Paused && (t.pauseReason === PauseReason.Network || t.pauseReason === PauseReason.System)) {
          DownloadDao.shared().updateStatus(t.id, TaskStatus.Queued, undefined);
        } else if (t.status === TaskStatus.WaitingWifi && (!s.wifiOnly || wifi)) {
          DownloadDao.shared().updateStatus(t.id, TaskStatus.Queued, undefined);
        }
      }
      // Kick even if only Wi-Fi transition happened
      if (!prevOnline || !prevWifi) this.kick();
    }
    this.refreshFromDB();
    this.kick();
  }

  private cancelWorkerOnly(id: string): void {
    const w = this.workers.get(id);
    if (w !== undefined) w.requestCancel();
  }

  /** Enqueue new items: reads autoDownload ONLY once here (D6). */
  async enqueueItems(items: UnifiedMediaItem[], sourceToast: boolean = false): Promise<BatchEnqueueResult> {
    const selectable = items.filter((it: UnifiedMediaItem) => isItemSelectable(it));
    if (selectable.length === 0) {
      if (sourceToast && this.onToast !== undefined) this.onToast('所选媒体已在下载队列中');
      return { addedTasks: [], skippedCount: items.length, autoDownloadApplied: SettingsStore.shared().settings.autoDownload };
    }
    const auto = SettingsStore.shared().settings.autoDownload; // Read ONCE
    const uid = SessionManager.shared().currentUserId;
    const result = await DownloadDao.shared().enqueueBatch(selectable, new Date(), auto, uid);
    this.refreshFromDB();
    const tIds: string[] = [];
    for (let i = 0; i < result.addedTasks.length; i++) tIds.push(result.addedTasks[i].tweetId);
    if (this.onTasksChangedForTweet !== undefined) this.onTasksChangedForTweet(tIds);
    if (auto) this.kick();
    else this.probeSizes();
    if (sourceToast && result.addedTasks.length > 0 && this.onToast !== undefined) {
      this.onToast(auto ? `已开始下载（${result.addedTasks.length} 项）` : `已加入队列（暂停中）`);
    }
    return result;
  }

  pause(ids: string[]): void {
    for (let i = 0; i < ids.length; i++) {
      const t = DownloadDao.shared().fetchById(ids[i]);
      if (t === undefined || !t.canPause()) continue;
      this.pauseRequestedIds.set(t.id, PauseReason.User);
      DownloadDao.shared().updateStatus(t.id, TaskStatus.Paused, PauseReason.User);
      this.cancelWorkerOnly(t.id);
    }
    this.refreshFromDB();
    this.kick();
  }

  needsCellularConfirmation(ids: string[]): boolean {
    const s = SettingsStore.shared().settings;
    return s.wifiOnly && !isOnWiFiNow() && ids.length > 0;
  }

  /** Manual start/resume always works regardless of autoDownload=false (AC-24). */
  resumeManual(ids: string[], ignoreWifiOnce: boolean = false): void {
    for (let i = 0; i < ids.length; i++) {
      const id = ids[i];
      // Recheck after cellular confirmation before changing the queue or Wi-Fi policy.
      const t = DownloadDao.shared().fetchById(id);
      if (t === undefined || (!t.canResumeOrRetry() && t.status !== TaskStatus.PendingAuth)) continue;
      if (ignoreWifiOnce) this.ignoreWifiOnceIds.set(id, true);
      else this.ignoreWifiOnceIds.delete(id);

      this.pauseRequestedIds.delete(id);

      if (t.pendingSave || t.status === TaskStatus.PendingAuth) {
        DownloadDao.shared().updateStatus(id, TaskStatus.PendingAuth, undefined, undefined, undefined, true);
        this.exportTaskNow(id, false);
        continue;
      }
      if (t.status === TaskStatus.WaitingWifi && SettingsStore.shared().settings.wifiOnly && !isOnWiFiNow() && !ignoreWifiOnce) {
        continue; // Keep waiting until user confirms cellular override
      }
      DownloadDao.shared().updateStatus(id, TaskStatus.Queued, undefined, undefined, undefined, false);
    }
    this.refreshFromDB();
    this.kick();
  }

  /** Trigger save/export for pendingAuth task (0 traffic). Must be user-initiated when no folder chosen. */
  async authorizeAndSave(id: string): Promise<boolean> {
    return await this.exportTaskNow(id, true);
  }

  onAppBecameActive(): void {
    if (StorageExporter.shared().hasConfiguredRoot()) {
      const candidates = this.activeTasks().filter((t: DownloadTask) => t.pendingSave && t.status === TaskStatus.PendingAuth);
      for (let i = 0; i < candidates.length; i++) this.exportTaskNow(candidates[i].id, false);
    }
    if (isOnlineNow()) {
      const active = this.activeTasks();
      for (let i = 0; i < active.length; i++) {
        const t = active[i];
        if (t.status === TaskStatus.Paused && (t.pauseReason === PauseReason.Network || t.pauseReason === PauseReason.System)) {
          DownloadDao.shared().updateStatus(t.id, TaskStatus.Queued, undefined);
        }
      }
      this.refreshFromDB();
      this.kick();
    }
  }

  onAppBackground(): void {
    // Keep tasks running in foreground lifetime or let OS suspend naturally; reconcile bytes to DB on background
    this.activeLoops.forEach((_v: boolean, id: string) => {
      const bytes = DownloadDao.shared().partialBytes(id);
      if (bytes > 0) {
        const t = DownloadDao.shared().fetchById(id);
        if (t !== undefined) DownloadDao.shared().updateProgress(id, bytes, t.totalBytes);
      }
    });
  }

  async deleteTasks(ids: string[], deleteOriginalFiles: boolean): Promise<boolean> {
    const failedFiles: string[] = [];
    for (let i = 0; i < ids.length; i++) {
      const t = DownloadDao.shared().fetchById(ids[i]);
      if (t === undefined) continue;
      this.cancelWorkerOnly(t.id);
      this.probed.delete(t.id);
      if (deleteOriginalFiles && t.isCompleted()) {
        const ok = StorageExporter.shared().deleteExportedFile(t);
        if (!ok) failedFiles.push(t.fileName);
      }
    }
    await DownloadDao.shared().deleteRecords(ids, true);
    this.refreshFromDB();
    this.kick();
    if (failedFiles.length > 0 && this.onToast !== undefined) {
      this.onToast(`${failedFiles.length} 个原文件删除未获系统授权，仅移除了下载记录`);
    }
    return true;
  }

  private isEligibleForSlot(t: DownloadTask, wifiOnly: boolean, wifi: boolean): boolean {
    // Queued OR orphan Downloading (status downloading in DB but no active loop -> self-heal from .part offset).
    // Callers in kick() already skip activeLoops.has(t.id), so active downloads never get double-started.
    if (t.status !== TaskStatus.Queued && t.status !== TaskStatus.Downloading) return false;
    if (wifiOnly && !wifi && !this.ignoreWifiOnceIds.has(t.id)) {
      DownloadDao.shared().updateStatus(t.id, TaskStatus.WaitingWifi, PauseReason.Wifi);
      return false;
    }
    return true;
  }

  kick(): void {
    const s = SettingsStore.shared().settings;
    const wifi = isOnWiFiNow();
    const online = isOnlineNow();
    if (!online) return;

    // Find tasks currently in Queued ordered by createdAt ASC
    const fresh = DownloadDao.shared().fetchAll()
      .filter((t: DownloadTask) => !t.isCompleted())
      .sort((a: DownloadTask, b: DownloadTask) => a.createdAt - b.createdAt);

    let runningSlots = this.activeLoops.size;
    for (let i = 0; i < fresh.length; i++) {
      if (runningSlots >= Math.min(5, s.maxConcurrentDownloads)) break;
      const t = fresh[i];
      if (this.activeLoops.has(t.id)) continue;
      if (!this.isEligibleForSlot(t, s.wifiOnly, wifi)) continue;
      runningSlots++;
      this.runTaskLoop(t.id);
    }
    this.refreshFromDB();
    this.probeSizes();
  }

  private async runTaskLoop(id: string): Promise<void> {
    if (this.activeLoops.has(id)) return;
    this.activeLoops.set(id, true);
    let urlRefreshRetries = 0;
    let transientRetries = 0;
    let rangeResetDone = false;

    try {
      while (true) {
        const t = DownloadDao.shared().fetchById(id);
        if (t === undefined) break;
        if (t.status !== TaskStatus.Queued && t.status !== TaskStatus.Downloading) break;

        if (t.pendingSave) {
          await this.exportTaskNow(id, false);
          break;
        }

        DownloadDao.shared().updateStatus(id, TaskStatus.Downloading, undefined, undefined, undefined, false);
        this.refreshFromDB();
        if (transientRetries === 0 && urlRefreshRetries === 0) {
          DiagnosticsKit.shared().log('download', `进入下载 worker task=${id.substring(0, 8)} kind=${t.kind}`);
        }

        let fallbackUrls: string[] = [];
        let startTier = 0;
        if (t.kind === MediaKind.Image) {
          fallbackUrls = RangeSupport.imageFallbackLadder(t.remoteUrl);
        }

        let keepLooping = true;
        while (keepLooping) {
          const cur = DownloadDao.shared().fetchById(id);
          if (cur === undefined) return;
          const urlToUse = (t.kind === MediaKind.Image && fallbackUrls.length > 0) ? fallbackUrls[startTier] : cur.remoteUrl;
          const urlsToPass = (t.kind === MediaKind.Image) ? fallbackUrls : [];
          const worker = new TransferWorker(id, urlToUse, urlsToPass, startTier, (p) => {
            // UI progress in memory; DB already flushed per chunk by worker
            this.patchTaskInMemory(id, p.downloadedBytes, p.totalBytes, p.speedBytesPerSec);
          }, SettingsStore.shared().settings.threadsPerDownload, rangeResetDone);
          this.workers.set(id, worker);
          const outcome: TransferOutcome = await worker.run();
          this.workers.delete(id);

          // A resume can arrive while the cancelled request is unwinding. Restart from the saved .part offset.
          const afterPause = DownloadDao.shared().fetchById(id);
          if (outcome.kind === WorkerOutcomeKind.CancelledByPause) {
            if (afterPause !== undefined && (afterPause.status === TaskStatus.Queued || afterPause.status === TaskStatus.Downloading)) {
              this.pauseRequestedIds.delete(id);
              continue;
            }
            this.pauseRequestedIds.delete(id);
            keepLooping = false;
            break;
          }
          if (afterPause !== undefined && afterPause.status === TaskStatus.Paused && afterPause.pauseReason === PauseReason.User) {
            const reason = afterPause !== undefined && afterPause.pauseReason !== undefined ? afterPause.pauseReason : PauseReason.User;
            DownloadDao.shared().updateStatus(id, TaskStatus.Paused, reason, undefined, undefined, afterPause?.pendingSave ?? false);
            keepLooping = false;
            break;
          }

          if (outcome.kind === WorkerOutcomeKind.Finished) {
            DownloadDao.shared().updateProgress(id, DownloadDao.shared().partialBytes(id), outcome.httpStatus > 0 ? DownloadDao.shared().fetchById(id)?.totalBytes ?? -1 : -1);
            // Background download completion NEVER opens a system picker: allowPickerPrompt=false silently saves to chosen root or sandbox exports.
            const ok = await this.exportTaskNow(id, false);
            keepLooping = false;
            break;
          }

          if (outcome.kind === WorkerOutcomeKind.NeedImageFallback) {
            const newStartTier = outcome.nextImageTier;
            if (newStartTier === startTier && fallbackUrls.length > 0) {
              startTier = fallbackUrls.indexOf(outcome.nextImageUrl);
              if (startTier < 0) startTier = newStartTier;
            } else {
              startTier = newStartTier;
            }
            // Remove outcome signal from worker list by continuing inner loop with updated startTier/url:
            DownloadDao.shared().updateRemoteUrl(id, outcome.nextImageUrl);
            if (fallbackUrls.length > 0 && fallbackUrls[startTier] !== outcome.nextImageUrl) {
              fallbackUrls[startTier] = outcome.nextImageUrl;
            }
            continue;
          }

          if (outcome.kind === WorkerOutcomeKind.NeedUrlRefresh) {
            if (urlRefreshRetries >= AppConstants.directUrlRefreshMaxRetries) {
              DownloadDao.shared().updateStatus(id, TaskStatus.Failed, undefined, 'http_403', '视频直链多次刷新后仍返回 403，请稍后重试');
              keepLooping = false;
              break;
            }
            urlRefreshRetries++;
            try {
              const vi = cur.videoIndex ?? 1;
              const newUrl = await ParseEngine.shared().refreshedURL(cur.tweetUrl, vi, cur.quality);
              DownloadDao.shared().updateRemoteUrl(id, newUrl);
              // Resume from current `.part` byte offset (never truncate!)
              continue;
            } catch (e) {
              DownloadDao.shared().updateStatus(id, TaskStatus.Failed, undefined, 'http_403', '视频直链过期且刷新失败');
              keepLooping = false;
              break;
            }
          }

          if (outcome.kind === WorkerOutcomeKind.RangeMismatch && !rangeResetDone) {
            rangeResetDone = true;
            DownloadDao.shared().removePartialFile(id);
            DownloadDao.shared().updateProgress(id, 0, cur.totalBytes);
            continue;
          }

          if (outcome.kind === WorkerOutcomeKind.HttpError || outcome.kind === WorkerOutcomeKind.RangeMismatch || outcome.kind === WorkerOutcomeKind.TransientError) {
            if (outcome.httpStatus === 403) {
              // Image 403 on last tier -> attempt URL refresh once via refresh ladder? Images have static pbs URLs (no expiry); fail cleanly
              DownloadDao.shared().updateStatus(id, TaskStatus.Failed, undefined, 'http_403', 'HTTP 403');
              keepLooping = false;
              break;
            }
            if (transientRetries < AppConstants.httpRetryMaxCount) {
              const delay = AppConstants.httpRetryBackoffMs[Math.min(transientRetries, AppConstants.httpRetryBackoffMs.length - 1)];
              transientRetries++;
              await new Promise<void>((res: () => void) => { setTimeout(res, delay); });
              const still = DownloadDao.shared().fetchById(id);
              if (still === undefined || still.status === TaskStatus.Paused) {
                keepLooping = false;
                break;
              }
              continue;
            }
            const errCode = outcome.httpStatus === 429 ? 'http_429' : (outcome.httpStatus > 0 ? `http_${outcome.httpStatus}` : 'network_error');
            DiagnosticsKit.shared().log('download', `任务标记失败 task=${id.substring(0, 8)} code=${errCode} msg=${outcome.message} retries=${transientRetries}`);
            DownloadDao.shared().updateStatus(id, TaskStatus.Failed, undefined, errCode, outcome.message.length > 0 ? outcome.message : '网络下载失败，可点击重试');
            keepLooping = false;
            break;
          }
          keepLooping = false;
        }
        break;
      }
    } finally {
      this.activeLoops.delete(id);
      this.workers.delete(id);
      this.speedMap.delete(id);
      this.refreshFromDB();
      this.kick();
    }
  }

  private patchTaskInMemory(id: string, downloaded: number, total: number, speedBps: number = 0): void {
    const prevSpeed = this.speedMap.get(id) ?? 0;
    const nextSpeed = speedBps < 0 ? -1 : (speedBps > 0 ? (prevSpeed > 0 && prevSpeed > 0 ? prevSpeed * 0.35 + speedBps * 0.65 : speedBps) : (prevSpeed > 0 ? prevSpeed * 0.5 : 0));
    this.speedMap.set(id, nextSpeed);
    for (let i = 0; i < this.tasks.length; i++) {
      if (this.tasks[i].id === id) {
        this.tasks[i].downloadedBytes = downloaded;
        if (total > 0) this.tasks[i].totalBytes = total;
        break;
      }
    }
    this.emit();
  }

  private exportInflight: Map<string, Promise<boolean>> = new Map<string, Promise<boolean>>();

  exportTaskNow(id: string, allowPickerPrompt: boolean = false): Promise<boolean> {
    const existing = this.exportInflight.get(id);
    if (existing !== undefined) return existing;
    const p = this.doExportTaskNow(id, allowPickerPrompt);
    this.exportInflight.set(id, p);
    const cleanup = (): void => {
      if (this.exportInflight.get(id) === p) this.exportInflight.delete(id);
    };
    p.then(cleanup, cleanup);
    return p;
  }

  private async doExportTaskNow(id: string, allowPickerPrompt: boolean): Promise<boolean> {
    const t = DownloadDao.shared().fetchById(id);
    if (t === undefined) return false;
    if (t.status === TaskStatus.Completed) return true;
    DownloadDao.shared().updateStatus(id, TaskStatus.Saving, undefined, undefined, undefined, true);
    this.refreshFromDB();

    try {
      await StorageExporter.shared().exportTaskToFile(t, allowPickerPrompt);
      this.refreshFromDB();
      return true;
    } catch (e) {
      const msg = e instanceof Error ? e.message : '导出失败';
      const cur = DownloadDao.shared().fetchById(id);
      // Never downgrade a task already marked completed by another/concurrent export
      if (cur !== undefined && cur.status === TaskStatus.Completed) {
        this.refreshFromDB();
        return true;
      }
      if (msg.indexOf('PART_MISSING:') === 0) {
        DownloadDao.shared().updateStatus(id, TaskStatus.Failed, undefined, 'part_missing', '本地临时文件已丢失，请点「重试」重新下载（无需再授权）', false);
        this.refreshFromDB();
        return false;
      }
      DownloadDao.shared().updateStatus(id, TaskStatus.PendingAuth, PauseReason.User, 'export_pending', msg, true);
      this.refreshFromDB();
      if (allowPickerPrompt && this.onToast !== undefined) {
        this.onToast(`文件导出未完成：${msg}`);
      }
      return false;
    }
  }
}

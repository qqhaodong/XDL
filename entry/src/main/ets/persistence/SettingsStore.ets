import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppSettings } from '../core/Models';
import { AppConstants } from '../core/AppConstants';

export class SettingsStore {
  private static instance: SettingsStore = new SettingsStore();
  static shared(): SettingsStore { return SettingsStore.instance; }

  private pref: preferences.Preferences | undefined = undefined;
  private listeners: Array<() => void> = [];
  settings: AppSettings = new AppSettings();

  private readonly prefName = 'xdl_app_settings';
  private readonly keySettings = 'settings_json';

  init(context: common.UIAbilityContext): void {
    if (this.pref !== undefined) return;
    this.pref = preferences.getPreferencesSync(context, { name: this.prefName });
    try {
      const raw = this.pref.getSync(this.keySettings, '') as string;
      if (raw.length > 0) {
        const parsed = JSON.parse(raw) as AppSettings;
        const merged = new AppSettings();
        merged.autoDownload = parsed.autoDownload;
        merged.defaultQuality = parsed.defaultQuality;
        if (AppConstants.maxConcurrentDownloadsOptions.includes(parsed.maxConcurrentDownloads)) {
          merged.maxConcurrentDownloads = parsed.maxConcurrentDownloads;
        }
        if (AppConstants.threadsPerDownloadOptions.includes(parsed.threadsPerDownload)) {
          merged.threadsPerDownload = parsed.threadsPerDownload;
        }
        merged.wifiOnly = parsed.wifiOnly;
        merged.downloadSeg = parsed.downloadSeg;
        merged.devSimulateUpstreamFailure = parsed.devSimulateUpstreamFailure;
        merged.harmonyRootDirUri = parsed.harmonyRootDirUri;
        merged.harmonyUsingSubDir = parsed.harmonyUsingSubDir;
        this.settings = merged;
      }
    } catch (e) {
      // Use defaults
    }
  }

  subscribe(listener: () => void): () => void {
    this.listeners.push(listener);
    return (): void => {
      this.listeners = this.listeners.filter((l: () => void) => l !== listener);
    };
  }

  private persistAndNotify(): void {
    if (this.pref !== undefined) {
      this.pref.putSync(this.keySettings, JSON.stringify(this.settings));
      this.pref.flush().catch(() => {});
    }
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i]();
    }
  }

  /** D6 red line: setter ONLY persists flag; NEVER touches existing tasks. */
  setAutoDownload(on: boolean): void {
    this.settings.autoDownload = on;
    this.persistAndNotify();
  }

  setDefaultQuality(q: string): void {
    this.settings.defaultQuality = q;
    this.persistAndNotify();
  }

  setMaxConcurrent(n: number): void {
    this.settings.maxConcurrentDownloads = Math.max(1, Math.min(5, n));
    this.persistAndNotify();
  }

  setThreadsPerDownload(n: number): void {
    if (!AppConstants.threadsPerDownloadOptions.includes(n)) return;
    this.settings.threadsPerDownload = n;
    this.persistAndNotify();
  }

  setWifiOnly(on: boolean): void {
    this.settings.wifiOnly = on;
    this.persistAndNotify();
  }

  setDownloadSegment(seg: string): void {
    this.settings.downloadSeg = seg;
    this.persistAndNotify();
  }

  setDevSimulateFailure(on: boolean): void {
    this.settings.devSimulateUpstreamFailure = on;
    this.persistAndNotify();
  }

  setHarmonyRootDir(uri: string, usingSubDir: boolean): void {
    this.settings.harmonyRootDirUri = uri;
    this.settings.harmonyUsingSubDir = usingSubDir;
    this.persistAndNotify();
  }

  getHarmonyDefaultLabel(bundleName: string): string {
    return `Download/${bundleName}/${AppConstants.harmonySubDirName}`;
  }
}

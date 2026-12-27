import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { webview } from '@kit.ArkWeb';
import { fileIo } from '@kit.CoreFileKit';
import { AppRouter } from '../features/AppRouter';

/**
 * Recursively delete ONLY directories literally named "Service Worker" / "serviceworker" inside ArkWeb profile roots.
 * Never touches Cookies, Local Storage, IndexedDB, or CacheStorage of user accounts.
 */
function removeDirTree(dirPath: string): void {
  try {
    const names: string[] = fileIo.listFileSync(dirPath);
    for (let i = 0; i < names.length; i++) {
      const child = `${dirPath}/${names[i]}`;
      try {
        const st = fileIo.statSync(child);
        if (st.isDirectory()) removeDirTree(child);
        else fileIo.unlinkSync(child);
      } catch (e) {}
    }
  } catch (e) {}
  try { fileIo.rmdirSync(dirPath); } catch (e) {}
}

function scanAndPurgeSwDirs(dirPath: string, depth: number, counter: number[]): void {
  if (depth > 6) return;
  try {
    if (!fileIo.accessSync(dirPath)) return;
    const names: string[] = fileIo.listFileSync(dirPath);
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      const low = name.toLowerCase();
      const full = `${dirPath}/${name}`;
      if (low === 'service worker' || low === 'serviceworker' || low === 'service_worker') {
        removeDirTree(full);
        counter[0] = counter[0] + 1;
        hilog.warn(0x0001, 'XDL', 'Purged legacy Service Worker directory');
        continue;
      }
      try {
        const st = fileIo.statSync(full);
        if (st.isDirectory()) scanAndPurgeSwDirs(full, depth + 1, counter);
      } catch (e) {}
    }
  } catch (e) {}
}

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0001, 'XDL', 'EntryAbility onCreate (HarmonyOS API 12)');
    try {
      webview.WebviewController.setWebDebuggingAccess(true);
    } catch (e) {
      hilog.warn(0x0001, 'XDL', 'setWebDebuggingAccess failed');
    }

    // Purge persisted legacy sw.js registrations from sandbox BEFORE any WebView binds.
    // Why not enableAdvancedSecurityMode({disableServiceWorker:true}): that makes navigator.serviceWorker === null,
    // and ArkWeb document-start scripts race behind X's startup.js which crashes on e.controller when e is null.
    // With no SW registration on disk, real navigator.serviceWorker is non-null with controller === null on cold boot,
    // so javaScriptOnDocumentStart always runs and 00-bridge-adapter can block future register() calls cleanly.
    const counter: number[] = [0];
    try {
      const ctxFiles = this.context.filesDir;
      const ctxCache = this.context.cacheDir;
      const bundleFiles = ctxFiles.indexOf('/haps/entry/files') >= 0
        ? ctxFiles.substring(0, ctxFiles.indexOf('/haps/entry/files')) + '/files'
        : ctxFiles;
      const bundleCache = ctxCache.indexOf('/haps/entry/cache') >= 0
        ? ctxCache.substring(0, ctxCache.indexOf('/haps/entry/cache')) + '/cache'
        : ctxCache;
      scanAndPurgeSwDirs(`${bundleFiles}/__arkweb`, 0, counter);
      scanAndPurgeSwDirs(`${bundleCache}/web`, 0, counter);
      scanAndPurgeSwDirs(`${ctxFiles}/__arkweb`, 0, counter);
    } catch (e) {
      hilog.warn(0x0001, 'XDL', 'SW purge exception (ignored)');
    }
    try {
      (globalThis as ESObject)['__xdlSwPurgeCount'] = counter[0];
    } catch (e) {}
    hilog.warn(0x0001, 'XDL', `SW purge count=${counter[0]}`);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0001, 'XDL', `loadContent failed: ${err.message}`);
      }
    });
  }

  onForeground(): void {
    if (AppRouter.shared().isReady()) {
      AppRouter.shared().onAppForeground();
    }
  }

  onBackground(): void {
    if (AppRouter.shared().isReady()) {
      AppRouter.shared().onAppBackground();
    }
  }
}

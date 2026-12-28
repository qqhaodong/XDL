import { webview } from '@kit.ArkWeb';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppConstants } from '../core/AppConstants';
import { CookieVault, VaultCookie } from './CookieVault';
import { DiagnosticsKit } from '../diagnostics/DiagnosticsKit';
import { SessionStateStore } from '../persistence/DownloadDao';

export interface VaultCookieShape {
  name: string;
  value: string;
  domain: string;
  path: string;
  secure: boolean;
}

/**
 * Parses raw cookie header string ("a=1; b=2") into typed cookie entries.
 * Note: native fetchCookieSync returns name=value pairs without attributes; we assign domain from target host.
 */
export function parseCookieHeader(header: string, defaultDomain: string): VaultCookie[] {
  const out: VaultCookie[] = [];
  if (!header || header.trim().length === 0) return out;
  const parts = header.split(';');
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i].trim();
    if (p.length === 0) continue;
    const eq = p.indexOf('=');
    if (eq <= 0) continue;
    const name = p.substring(0, eq).trim();
    const value = p.substring(eq + 1).trim();
    if (name.length === 0) continue;
    out.push({ name: name, value: value, domain: defaultDomain, path: '/', secure: true });
  }
  return out;
}

export function parseUserIdFromTwid(rawTwid: string): string | undefined {
  if (!rawTwid) return undefined;
  let s = rawTwid;
  try { s = decodeURIComponent(rawTwid); } catch (e) {}
  const m = /u=(\d{1,25})/.exec(s);
  if (m) return m[1];
  return undefined;
}

export class SessionManager {
  private static instance: SessionManager = new SessionManager();
  static shared(): SessionManager { return SessionManager.instance; }

  isLoggedIn: boolean = false;
  currentUserId: string = '';
  screenName: string = '';
  lastCookieBackupMs: number = 0;

  private listeners: Array<() => void> = [];
  private pref: preferences.Preferences | undefined = undefined;
  private readonly prefName = 'xdl_session_meta';
  private readonly keyUid = 'xdl_session_user_id';
  private readonly keyHandle = 'xdl_session_screen_name';

  onSessionCleared: (() => void) | undefined = undefined;

  init(context: common.UIAbilityContext): void {
    if (this.pref !== undefined) return;
    this.pref = preferences.getPreferencesSync(context, { name: this.prefName });
    const u = this.pref.getSync(this.keyUid, '') as string;
    const h = this.pref.getSync(this.keyHandle, '') as string;
    this.currentUserId = u;
    this.screenName = h;
  }

  subscribe(l: () => void): () => void {
    this.listeners.push(l);
    return (): void => {
      this.listeners = this.listeners.filter((x: () => void) => x !== l);
    };
  }

  private notify(): void {
    for (let i = 0; i < this.listeners.length; i++) this.listeners[i]();
  }

  private persistMeta(): void {
    if (this.pref === undefined) return;
    this.pref.putSync(this.keyUid, this.currentUserId);
    this.pref.putSync(this.keyHandle, this.screenName);
    this.pref.flush().catch(() => {});
  }

  /** Restore cookies from Asset Vault before initial page load (cold start auto-login). */
  restoreCookiesFromVaultIfNeeded(): void {
    const backed = CookieVault.shared().loadCookies();
    if (backed.length > 0) {
      for (let i = 0; i < backed.length; i++) {
        const c = backed[i];
        const baseDomain = c.domain.indexOf('twitter.com') >= 0 ? '.twitter.com' : '.x.com';
        const cookieStr = `${c.name}=${c.value}; path=${c.path || '/'}; domain=${baseDomain}; secure`;
        try {
          webview.WebCookieManager.configCookieSync('https://x.com/', cookieStr);
          webview.WebCookieManager.configCookieSync('https://twitter.com/', cookieStr);
        } catch (e) {
          try { webview.WebCookieManager.setCookie('https://x.com/', `${c.name}=${c.value}`); } catch (e2) {}
        }
      }
      DiagnosticsKit.shared().log('session', `已从 Asset Store 回填 ${backed.length} 条 Cookie`);
    }
    this.refreshFromWebCookies(true);
  }

  refreshFromWebCookies(forceSave: boolean = false): void {
    try {
      const xHeader = webview.WebCookieManager.fetchCookieSync('https://x.com/');
      // ArkWeb may report a missing cookie for the legacy domain after an x.com-only sign-in.
      let tHeader = '';
      try { tHeader = webview.WebCookieManager.fetchCookieSync('https://twitter.com/'); } catch (e) {}
      const xCookies = parseCookieHeader(xHeader, '.x.com');
      const tCookies = parseCookieHeader(tHeader, '.twitter.com');
      this.updateAuthState(xCookies.concat(tCookies));

      const now = Date.now();
      if (this.isLoggedIn && (forceSave || now - this.lastCookieBackupMs >= AppConstants.cookieBackupThrottleMs)) {
        CookieVault.shared().saveCookies(xCookies.concat(tCookies));
        webview.WebCookieManager.saveCookieAsync().catch(() => {});
        this.lastCookieBackupMs = now;
      }
    } catch (e) {
      DiagnosticsKit.shared().log('session', '读取 WebCookieManager 失败');
    }
  }

  updateAuthState(cookies: VaultCookie[]): void {
    const relevant = cookies.filter((c: VaultCookie) => c.domain.indexOf('x.com') >= 0 || c.domain.indexOf('twitter.com') >= 0);
    let hasAuth = false;
    for (let i = 0; i < relevant.length; i++) {
      const c = relevant[i];
      if (c.name === 'auth_token' && c.value.length >= 10) hasAuth = true;
    }
    if (hasAuth !== this.isLoggedIn) {
      this.isLoggedIn = hasAuth;
      DiagnosticsKit.shared().log('session', `登录态变更: ${hasAuth ? '已登录' : '未登录'}`);
      this.notify();
    }

    let uid = '';
    for (let i = 0; i < relevant.length; i++) {
      if (relevant[i].name === 'twid') {
        const found = parseUserIdFromTwid(relevant[i].value);
        if (found !== undefined) uid = found;
      }
    }
    if (this.isLoggedIn) {
      if (uid.length > 0 && uid !== this.currentUserId) {
        this.currentUserId = uid;
        this.persistMeta();
        this.notify();
      }
    } else {
      if (this.currentUserId.length > 0 || this.screenName.length > 0) {
        this.currentUserId = '';
        this.screenName = '';
        this.persistMeta();
        this.notify();
      }
    }
  }

  noteAccountHandleFromUrl(urlStr: string): void {
    const idx = urlStr.indexOf('://');
    if (idx < 0) return;
    const rest = urlStr.substring(idx + 3);
    const slash = rest.indexOf('/');
    if (slash < 0) return;
    const path = rest.substring(slash).split('?')[0];
    const parts = path.split('/').filter((p: string) => p.length > 0);
    if (parts.length === 0) return;
    const first = parts[0];
    const reserved: string[] = ['home', 'explore', 'notifications', 'i', 'search', 'settings', 'messages', 'login', 'signup'];
    if (reserved.indexOf(first) >= 0) return;
    if (!/^[A-Za-z0-9_]{1,30}$/.test(first)) return;
    const handle = '@' + first;
    if (handle !== this.screenName) {
      this.screenName = handle;
      this.persistMeta();
      this.notify();
    }
  }

  /** D7 / M-04 atomic logout cleanup: clear X cookies + Asset vault + snapshots + session state. Preserves downloads. */
  performLogoutCleanup(clearSnapshotsFn: () => void): void {
    try {
      webview.WebCookieManager.clearAllCookiesSync();
      webview.WebCookieManager.clearSessionCookieSync();
      webview.WebCookieManager.deleteEntireCookie();
    } catch (e) {}
    CookieVault.shared().clear();
    clearSnapshotsFn();
    SessionStateStore.clearAll();
    this.isLoggedIn = false;
    this.currentUserId = '';
    this.screenName = '';
    this.persistMeta();
    this.notify();
    if (this.onSessionCleared !== undefined) this.onSessionCleared();
    DiagnosticsKit.shared().log('session', '已退出登录并清理 Cookie 与快照（保留下载记录与文件）');
  }
}

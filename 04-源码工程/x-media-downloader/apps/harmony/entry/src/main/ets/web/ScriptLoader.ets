import { utf8Decode } from '../core/Utf8';

/**
 * Loads shared JS scripts from resources/rawfile/scripts in explicit deterministic order.
 * Single combined ScriptItem avoids ArkWeb's lexicographic execution ordering quirk across array items.
 */
export class ScriptLoader {
  private static cachedBusiness: string | undefined = undefined;
  private static cachedLogin: string | undefined = undefined;
  private static cachedAdapterOnly: string = '';

  static readonly businessScriptNames: string[] = [
    '00-bridge-adapter.js',
    '10-css-guard.js',
    '20-tweet-dom.js',
    '30-media-hook.js',
    '40-snapshot-hook.js',
    '50-anchor.js',
    '15-nav-guard.js'
  ];

  private static loadRawFile(relPath: string): string {
    try {
      const ctx = getContext();
      if (!ctx) return '';
      const bytes = ctx.resourceManager.getRawFileContentSync(relPath);
      return utf8Decode(bytes);
    } catch (e) {
      return '';
    }
  }

  static businessBundle(): string {
    if (ScriptLoader.cachedBusiness !== undefined) return ScriptLoader.cachedBusiness;
    const parts: string[] = [];
    const names = ScriptLoader.businessScriptNames;
    for (let i = 0; i < names.length; i++) {
      const src = ScriptLoader.loadRawFile(`scripts/${names[i]}`);
      const tag = names[i];
      parts.push(`/* === ${tag} === */\ntry {\n${src}\n} catch (e) { try { window.__XDL_ERRORS__ = window.__XDL_ERRORS__ || []; window.__XDL_ERRORS__.push('${tag}: ' + String(e)); } catch (_) {} }`);
    }
    parts.push(
      '(function(){function applyInset(){if(window.__xdlSetBottomInset)window.__xdlSetBottomInset(14,0);}' +
      'function runUiGuards(){try{applyInset();}catch(_){}try{if(window.__xdlApplyCssGuard)window.__xdlApplyCssGuard();}catch(_){}' +
      'try{if(window.__xdlRescanDownloadButtons)window.__xdlRescanDownloadButtons();}catch(_){}}' +
      'applyInset();window.addEventListener("DOMContentLoaded",runUiGuards,{once:true});' +
      'setTimeout(runUiGuards,300);setTimeout(runUiGuards,1200);setTimeout(runUiGuards,3000);})();'
    );
    ScriptLoader.cachedBusiness = parts.join('\n\n');
    return ScriptLoader.cachedBusiness;
  }

  /** P-05 login container: only bridge adapter, NO download/media scripts injected. */
  static loginOnlyBundle(): string {
    if (ScriptLoader.cachedLogin !== undefined) return ScriptLoader.cachedLogin;
    ScriptLoader.cachedLogin = '/* === 00-bridge-adapter.js === */\n' + ScriptLoader.loadRawFile('scripts/00-bridge-adapter.js');
    return ScriptLoader.cachedLogin;
  }

  static adapterOnlyBundle(): string {
    if (ScriptLoader.cachedAdapterOnly.length === 0) {
      ScriptLoader.cachedAdapterOnly = ScriptLoader.loadRawFile('scripts/00-bridge-adapter.js');
    }
    return ScriptLoader.cachedAdapterOnly;
  }

  static trustedRules(): string[] {
    return [
      'https://x.com/*',
      'https://*.x.com/*',
      'https://twitter.com/*',
      'https://*.twitter.com/*'
    ];
  }

  static enableSnapshotReplayJS(contextKey: string): string {
    const safe = contextKey.split('\\').join('\\\\').split("'").join("\\'");
    return `window.__XDL__ && window.__XDL__.setSnapshotReplay && window.__XDL__.setSnapshotReplay(true, '${safe}');`;
  }

  static disableSnapshotReplayJS(): string {
    return "window.__XDL__ && window.__XDL__.setSnapshotReplay && window.__XDL__.setSnapshotReplay(false);";
  }

  static readonly captureAnchorJS: string =
    "(window.__XDL__ && window.__XDL__.capturePositionAnchor) ? JSON.stringify(window.__XDL__.capturePositionAnchor()) : ''";

  static restoreAnchorJS(anchorTweetId: string, anchorOffsetY: number, scrollTop: number): string {
    const idEsc = anchorTweetId.split('\\').join('').split('"').join('');
    return `(function(){
      if (!(window.__XDL__ && window.__XDL__.restorePositionAnchor)) { window.scrollTo(0, ${Math.max(0, scrollTop)}); return false; }
      return window.__XDL__.restorePositionAnchor({ anchorTweetId: "${idEsc}", anchorOffsetY: ${anchorOffsetY}, scrollTop: ${Math.max(0, scrollTop)} });
    })();`;
  }

  static pauseWebVideosJS(active: boolean): string {
    if (active) {
      return 'window.__xdlNativePlayerActive = true; window.__xdlPauseAllWebVideos && window.__xdlPauseAllWebVideos();';
    }
    return 'window.__xdlNativePlayerActive = false;';
  }
}

// 00-bridge-adapter.js — 双端统一 JSBridge Promise 适配层（iOS WKScriptMessageHandlerWithReply / HarmonyOS javaScriptProxy）
(function () {
  // 在所有容器文档最开头暴露「符合 Web 规范的 ServiceWorkerContainer 门面对象」，并尽力注销历史真实 SW。
  // 背景与约束（真机实证）：
  // 1) 不能保留真实 SW：ArkWeb 上旧 sw.js 一旦 controller 存在，既 unregister 不掉，又会拦截导航导致 javaScriptOnDocumentStart 不执行，
  //    整包注入脚本(__XDL__)直接丢失。因此鸿蒙原生侧配合 enableAdvancedSecurityMode({ disableServiceWorker: true }) 在引擎层禁用真实 SW。
  // 2) 但 ArkWeb 的 disableServiceWorker 会把 navigator.serviceWorker 置成 null（'serviceWorker' in navigator 仍为 true），
  //    X startup 执行 e.controller?.postMessage / e.addEventListener 会因 e=null 抛 TypeError 中断整个前端启动。
  // 3) 同样不能把属性 delete 掉或把 navigator.serviceWorker 赋值 undefined。正确做法：提供一个非 null 的标准形状门面，
  //    X 的 startup.js 与 entry-client（register/getRegistration/addEventListener/removeEventListener/dispatchEvent/controller）全部走其原生 try/catch 容错分支。
  try {
    var realSw = null;
    try { realSw = navigator.serviceWorker; } catch (_) { realSw = null; }
    if (realSw && typeof realSw.getRegistrations === 'function') {
      try {
        realSw.getRegistrations().then(function (regs) {
          regs.forEach(function (r) { try { r.unregister(); } catch (_) {} });
        }).catch(function () {});
      } catch (_) {}
    }

    // 首选方案：保留真实非空 ServiceWorkerContainer（controller 为 null），仅把 register 覆盖为拒绝 Promise。
    // 注意：绝不可在此 return（会跳过下方 window.__xdlBridgeSend 的定义！）。
    if (realSw && typeof realSw.addEventListener === 'function' && navigator.serviceWorker !== null) {
      var rejectReg = function () { return Promise.reject(new DOMException('ServiceWorker disabled by app container', 'SecurityError')); };
      try {
        Object.defineProperty(navigator.serviceWorker, 'register', { configurable: true, writable: true, value: rejectReg });
      } catch (_) {
        try { navigator.serviceWorker.register = rejectReg; } catch (__) {}
      }
      // Also override on ServiceWorkerContainer.prototype in case X calls prototype method directly
      try {
        var proto = Object.getPrototypeOf(realSw);
        if (proto && typeof proto.register === 'function') {
          try {
            Object.defineProperty(proto, 'register', { configurable: true, writable: true, value: rejectReg });
          } catch (_) {
            try { proto.register = rejectReg; } catch (__) {}
          }
        }
      } catch (_) {}
    } else {
      // 仅在真实容器不可用（为 null）时才安装门面兜底（防 X startup e.controller 空指针）
      var target = null;
      try { target = new EventTarget(); } catch (e) { target = null; }
      var swShim = {
        controller: null,
        ready: Promise.resolve(undefined),
        oncontrollerchange: null,
        onmessage: null,
        onmessageerror: null,
        register: function () { return Promise.reject(new DOMException('ServiceWorker disabled by app container', 'SecurityError')); },
        getRegistration: function () { return Promise.resolve(undefined); },
        getRegistrations: function () { return Promise.resolve([]); },
        startMessages: function () {}
      };
      if (target) {
        swShim.addEventListener = function (t, f, o) { target.addEventListener(t, f, o); };
        swShim.removeEventListener = function (t, f, o) { target.removeEventListener(t, f, o); };
        swShim.dispatchEvent = function (ev) { try { return target.dispatchEvent(ev); } catch (_) { return false; } };
      } else {
        swShim.addEventListener = function () {};
        swShim.removeEventListener = function () {};
        swShim.dispatchEvent = function () { return true; };
      }

      var installed = false;
      try {
        Object.defineProperty(navigator, 'serviceWorker', {
          configurable: true,
          enumerable: true,
          get: function () { return swShim; }
        });
        installed = (navigator.serviceWorker === swShim);
      } catch (_) {}
      if (!installed) {
        try {
          Object.defineProperty(Object.getPrototypeOf(navigator), 'serviceWorker', {
            configurable: true,
            enumerable: true,
            get: function () { return swShim; }
          });
          installed = (navigator.serviceWorker === swShim);
        } catch (_) {}
      }
    }
  } catch (_) {}

  if (window.__xdlBridgeSend) return;
  window.__XDL__ = window.__XDL__ || {};

  function uuid() {
    try {
      if (window.crypto && typeof window.crypto.randomUUID === 'function') return window.crypto.randomUUID();
    } catch (_) {}
    return 'xxxxxxxx-4xxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
      var r = Math.random() * 16 | 0, v = c === 'x' ? r : (r & 0x3 | 0x8);
      return v.toString(16);
    });
  }

  window.__xdlBridgePending = window.__xdlBridgePending || {};

  window.__xdlBridgeOnReply = function (id, payload) {
    var pending = window.__xdlBridgePending[id];
    if (!pending) return false;
    clearTimeout(pending.timer);
    delete window.__xdlBridgePending[id];
    var res = payload;
    try {
      if (typeof payload === 'string') res = JSON.parse(payload);
    } catch (_) {
      res = { ok: false, error: { code: 'BAD_BRIDGE_JSON', message: '桥返回非 JSON' } };
    }
    if (res && typeof res === 'object' && typeof res.ok !== 'boolean') {
      res = { ok: true, data: res };
    }
    pending.resolve(res || { ok: false, error: { code: 'EMPTY_REPLY', message: '桥空返回' } });
    return true;
  };

  window.__xdlBridgeSend = function (method, params) {
    var env = { v: 1, id: uuid(), method: method, params: params || {}, origin: location.origin, ts: Date.now() };

    // iOS：WKScriptMessageHandlerWithReply 原生返回 Promise，resolve 值即 replyHandler 回传的信封字典
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.xdlBridge) {
      try {
        return window.webkit.messageHandlers.xdlBridge.postMessage(env).then(function (res) {
          if (res && typeof res === 'object' && typeof res.ok === 'boolean') return res;
          return { ok: true, data: res };
        });
      } catch (e) {
        return Promise.resolve({ ok: false, error: { code: 'BRIDGE_EXCEPTION', message: String(e) } });
      }
    }

    // HarmonyOS ArkWeb：javaScriptProxy 同步返回或异步 runJavaScript 回调 window.__xdlBridgeOnReply
    if (window.xdlBridge && typeof window.xdlBridge.postMessage === 'function') {
      return new Promise(function (resolve) {
        var timer = setTimeout(function () {
          if (window.__xdlBridgePending[env.id]) {
            delete window.__xdlBridgePending[env.id];
            resolve({ ok: false, error: { code: 'BRIDGE_TIMEOUT', message: '桥响应超时' } });
          }
        }, 10000);
        window.__xdlBridgePending[env.id] = { resolve: resolve, timer: timer };
        var syncRet = null;
        try {
          syncRet = window.xdlBridge.postMessage(JSON.stringify(env));
        } catch (e) {
          clearTimeout(timer);
          delete window.__xdlBridgePending[env.id];
          resolve({ ok: false, error: { code: 'BRIDGE_EXCEPTION', message: String(e) } });
          return;
        }
        if (typeof syncRet === 'string' && syncRet.length > 0) {
          try {
            var obj = JSON.parse(syncRet);
            // 非明确 accepted/ok 的异步占位返回才走回调等待
            if (obj && (obj.ok === true || obj.ok === false || typeof obj.hit === 'boolean' || typeof obj.received === 'boolean')) {
              clearTimeout(timer);
              delete window.__xdlBridgePending[env.id];
              resolve(obj.ok === undefined ? { ok: true, data: obj } : obj);
            }
          } catch (_) { /* 非 JSON 字符串则忽略，继续等回调 */ }
        }
      });
    }

    return Promise.resolve({ ok: false, error: { code: 'BRIDGE_UNAVAILABLE', message: '原生桥不可用' } });
  };
})();

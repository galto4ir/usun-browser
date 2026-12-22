#pragma once

/// Chrome's extension APIs know the tabs of Chrome windows. Usun's tabs have a tab id there
/// too (chrome.tabs.get, sendMessage and scripting work with it), but belong to no window, so
/// asking which tab is active finds nothing. This answers those questions, in an extension's
/// pages shown in Usun and, while its popup is open, in its service worker.
///
/// `(info, open)`: info.id is the shown tab's id (0: not known), info.url and info.title are
/// that page's, which clicking an extension's button lets it know; info.popup: this page is
/// a popup; `open(url)` opens a tab.
/// Returns `() => Promise<id>`, the id of the tab whose sound Usun has just turned off (0:
/// none), which is how Usun finds a tab's id the first time.
constexpr char kExtensionShim[] = R"JS((function(info, open) {
  const chrome = globalThis.chrome;
  if (!chrome || !chrome.tabs || !chrome.runtime || !chrome.runtime.id) return null;
  const key = Symbol.for('usun.extension');
  if (globalThis[key]) { Object.assign(globalThis[key], info); return null; }
  globalThis[key] = info;
  const tabs = chrome.tabs, windows = chrome.windows;
  const get = tabs.get.bind(tabs), getCurrent = tabs.getCurrent && tabs.getCurrent.bind(tabs);
  const WINDOW = 1;
  const own = 'chrome-extension://' + chrome.runtime.id + '/';
  // Tab ids count up from a random start: every open tab is near any other.
  const scan = async () => {
    let base = info.id, self = 0;
    if (!base && getCurrent) { const me = await getCurrent(); base = self = me ? me.id : 0; }
    if (!base) return [];
    const near = [];
    for (let id = Math.max(1, base - 2000); id <= base + 500; id++) if (id !== self) near.push(get(id).catch(() => null));
    return (await Promise.all(near)).filter((t) => t && t.index < 0 && !(t.url || '').startsWith(own) && !(t.url || '').startsWith('devtools://'));
  };
  const list = async () => {
    const all = await scan();
    let active = all.find((t) => t.id === info.id);
    if (!active) active = all.reduce((a, b) => (!a || (b.lastAccessed || 0) > (a.lastAccessed || 0) ? b : a), null);
    return all.map((t, index) => {
      const isActive = t === active;
      const known = isActive && t.id === info.id && info.url ? { url: t.url || info.url, title: t.title || info.title } : {};
      return { ...t, ...known, index, windowId: WINDOW, active: isActive, highlighted: isActive, selected: isActive };
    });
  };
  const active = async () => (await list()).find((t) => t.active);
  const pattern = (p) => {
    if (p === '<all_urls>') return /^(https?|file|ftp):/;
    const m = /^(\*|[a-z-]+):\/\/([^/]*)(\/.*)$/.exec(p);
    if (!m) return /$^/;
    const esc = (s) => s.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*');
    const host = m[2] === '*' ? '[^/]*' : m[2].startsWith('*.') ? '([^/]*\\.)?' + esc(m[2].slice(2)) : esc(m[2]);
    return new RegExp('^' + (m[1] === '*' ? 'https?' : m[1]) + '://' + host + '(:\\d+)?' + esc(m[3]) + '$');
  };
  const query = async (q) => {
    q = q || {};
    const urls = q.url === undefined ? null : [].concat(q.url).map(pattern);
    return (await list()).filter((t) => {
      for (const k of ['active', 'highlighted', 'pinned', 'audible', 'discarded', 'status', 'groupId', 'index']) {
        if (q[k] !== undefined && q[k] !== null && t[k] !== q[k]) return false;
      }
      if (q.muted !== undefined && !!(t.mutedInfo && t.mutedInfo.muted) !== q.muted) return false;
      if (q.currentWindow === false || q.lastFocusedWindow === false) return false;
      if (q.windowId !== undefined && q.windowId !== WINDOW && q.windowId !== -2) return false;
      return !urls || (!!t.url && urls.some((u) => u.test(t.url)));
    });
  };
  const openTab = async (o) => {
    const target = [].concat((o && o.url) || [])[0];
    if (!open || !target) throw new Error('Usun could not open a tab.');
    const url = new URL(target, own).href;
    open(url);
    return { id: -1, index: 0, windowId: WINDOW, active: true, highlighted: true, pinned: false, incognito: false, url, pendingUrl: url };
  };
  const windowNow = async (o) => ({ id: WINDOW, focused: true, type: 'normal', state: 'normal', incognito: false, alwaysOnTop: false,
    top: 0, left: 0, width: (globalThis.screen || {}).availWidth || 1280, height: (globalThis.screen || {}).availHeight || 800,
    ...(o && o.populate ? { tabs: await list() } : {}) });
  const set = (object, name, make) => {
    if (!object) return;
    const native = object[name] && object[name].bind(object);
    const call = (...a) => {
      const done = typeof a[a.length - 1] === 'function' ? a.pop() : null;
      const result = Promise.resolve().then(() => make(native, ...a));
      if (!done) return result;
      result.then(done, (e) => { console.error('Usun: ' + name + ': ' + e.message); done(); });
    };
    try { object[name] = call; } catch (e) { /* read-only: stays Chrome's */ }
  };
  // "Is this page the popup?" (Bitwarden sets its size by the answer).
  if (info.popup && chrome.extension && chrome.extension.getViews) {
    const views = chrome.extension.getViews.bind(chrome.extension);
    try {
      chrome.extension.getViews = (o) => {
        const all = views(o && o.type ? {} : o);
        return !o || !o.type ? all : o.type === 'popup' ? [globalThis] : all.filter((w) => w !== globalThis);
      };
    } catch (e) { /* read-only: stays Chrome's */ }
  }
  const spaces = [chrome];
  if (globalThis.browser && globalThis.browser.tabs && globalThis.browser.tabs !== tabs) spaces.push(globalThis.browser);
  for (const c of spaces) {
    set(c.tabs, 'query', (n, q) => query(q));
    set(c.tabs, 'getSelected', () => active());
    set(c.tabs, 'create', (n, o) => openTab(o));
    // With no tab named, these mean the active one.
    for (const name of ['update', 'reload', 'getZoom', 'setZoom', 'detectLanguage', 'goBack', 'goForward']) {
      if (c.tabs[name]) set(c.tabs, name, async (n, ...a) => typeof a[0] === 'number' ? n(...a) : n((await active() || {}).id, ...a.filter((x) => x !== undefined && x !== null)));
    }
    for (const name of ['getCurrent', 'getLastFocused']) set(c.windows, name, (n, o) => windowNow(o));
    set(c.windows, 'get', (n, id, o) => id === WINDOW || id === -2 ? windowNow(o) : n(id, o));
    set(c.windows, 'getAll', async (n, o) => [await windowNow(o)]);
    set(c.windows, 'update', (n, id, o) => id === WINDOW || id === -2 ? windowNow() : n(id, o));
    set(c.windows, 'create', async (n, o) => ({ ...(await windowNow()), tabs: [await openTab(o)] }));
    if (c.runtime.openOptionsPage) set(c.runtime, 'openOptionsPage', async () => {
      const m = chrome.runtime.getManifest();
      await openTab({ url: (m.options_ui && m.options_ui.page) || m.options_page });
    });
  }
  return async () => ((await scan()).find((t) => t.mutedInfo && t.mutedInfo.muted) || { id: 0 }).id;
}))JS";

#pragma once

// The password manager's half inside a page. Both scripts run in the page's own world, so
// they are never trusted: what they report only decides what Usun *offers*. Which site a
// frame belongs to is always read by native code from the frame, and a password only
// arrives here after the user picked it for that site (UBRendererApp checks again).

/// Finding the username and password fields around an element, shared by both scripts.
#define UB_LOGIN_FIELDS_JS \
  "const visible = (e) => {" \
  "  const r = e.getBoundingClientRect();" \
  "  return r.width > 8 && r.height > 8 && getComputedStyle(e).visibility !== 'hidden';" \
  "};" \
  "const scopeOf = (e) => e.form || e.getRootNode();" \
  "const inputs = (scope) => [...(scope.elements || scope.querySelectorAll('input'))]" \
  "  .filter((e) => e instanceof HTMLInputElement);" \
  "const auto = (e) => (e.getAttribute('autocomplete') || '').toLowerCase();" \
  "const isText = (e) => ['text', 'email', 'tel'].includes(e.type);" \
  /* A field shown with an eye button turns into a text field: `known` remembers it. */ \
  "const isPassword = (e, known) => e.type === 'password' || !!(known && known.has(e));" \
  "const namedUser = (e) => /user|login|e-?mail/.test(((e.name || '') + ' ' + (e.id || '')).toLowerCase());" \
  "const usernameFor = (scope, password, known) => {" \
  "  const all = inputs(scope);" \
  "  const texts = all.filter((e) => isText(e) && !isPassword(e, known));" \
  "  const marked = texts.find((e) => /username|email/.test(auto(e)));" \
  "  if (marked) return marked;" \
  "  const before = password ? all.slice(0, all.indexOf(password)) : all;" \
  "  const shown = before.filter((e) => texts.includes(e) && visible(e));" \
  "  return shown.findLast(namedUser) || (password && shown[shown.length - 1]) || null;" \
  "};"

/// Run in every page frame before its own scripts, with the native `report(kind, username,
/// password, x, y, width, height, pixelRatio)`. Kinds:
///   focus     a username or password field has the keyboard: its place in the frame
///   blur      it no longer has it, was typed in, or moved
///   username  a form with only a username was submitted (sign-ins in two steps)
///   submit    a form with a password was submitted
///   gone      the submitted password field went away without a new page
///   page      the page has settled: width is 1 if it shows a password field
/// Only events the browser itself fired count (isTrusted).
constexpr char kLoginWatchScript[] =
    "(function(report) {"
    UB_LOGIN_FIELDS_JS
    "  const known = new WeakSet();"
    "  const send = (kind, user, pass, r) => report(kind, user || '', pass || '',"
    "    r ? r.x : 0, r ? r.y : 0, r ? r.width : 0, r ? r.height : 0, window.devicePixelRatio || 1);"
    "  let shown = false;"
    "  const hide = () => { if (shown) { shown = false; send('blur'); } };"
    "  const offer = (event) => {"
    "    const e = event.composedPath()[0];"
    "    if (!event.isTrusted || !(e instanceof HTMLInputElement)) return;"
    "    if (e.type === 'password') known.add(e);"
    "    if (e.readOnly || e.disabled || e.value) return hide();"
    "    if (isPassword(e, known)) {"
    "      if (auto(e).includes('new-password')) return hide();"
    "    } else {"
    "      if (!isText(e)) return hide();"
    "      const password = inputs(scopeOf(e)).find((i) => isPassword(i, known) && visible(i));"
    "      const user = usernameFor(scopeOf(e), password, known);"
    "      if (user !== e || (!password && !/username|email/.test(auto(e)) && e.type !== 'email' && !namedUser(e))) return hide();"
    "    }"
    "    shown = true;"
    "    send('focus', '', '', e.getBoundingClientRect());"
    "  };"
    "  let watching = 0;"
    "  let sent = false;"
    "  const watch = (field) => {"
    "    clearInterval(watching);"
    "    let left = 40;"
    "    watching = setInterval(() => {"
    "      if (!field.isConnected || !visible(field)) { clearInterval(watching); send('gone'); }"
    "      else if (--left <= 0) clearInterval(watching);"
    "    }, 400);"
    "  };"
    "  const submitted = (scope) => {"
    "    const filled = inputs(scope).filter((e) => isPassword(e, known) && e.value && visible(e));"
    "    let field = filled.find((e) => auto(e).includes('current-password')) || filled[0];"
    /*   Changing a password: the new one is typed twice, last. */
    "    const n = filled.length;"
    "    if (n > 1 && filled[n - 1].value === filled[n - 2].value) field = filled[n - 1];"
    "    const user = usernameFor(scope, field || null, known);"
    "    if (field) {"
    "      sent = true;"
    "      send('submit', user && user.value, field.value);"
    "      watch(field);"
    "    } else if (user && user.value) {"
    "      send('username', user.value);"
    "    }"
    "  };"
    "  addEventListener('focusin', offer, true);"
    "  addEventListener('click', (event) => {"
    "    if (!event.isTrusted) return;"
    "    offer(event);"
    "    const target = event.composedPath().find((e) => e instanceof Element"
    "      && e.matches('button, input[type=submit], input[type=button], [role=button]'));"
    /*   Without a form (or with a plain button) no submit event follows. */
    "    if (target && !(target.form && target.type === 'submit')) submitted(target.form || target.closest('form') || target.getRootNode());"
    "  }, true);"
    "  addEventListener('keydown', (event) => {"
    "    if (!event.isTrusted) return;"
    "    const e = event.composedPath()[0];"
    "    if (event.key === 'Escape') hide();"
    "    if (event.key === 'Enter' && e instanceof HTMLInputElement && !e.form) submitted(scopeOf(e));"
    "  }, true);"
    "  addEventListener('submit', (event) => {"
    "    if (event.isTrusted && event.target instanceof HTMLFormElement) submitted(event.target);"
    "  }, true);"
    "  for (const type of ['focusout', 'input', 'scroll', 'resize', 'blur', 'pagehide'])"
    "    addEventListener(type, (event) => { if (event.isTrusted) hide(); }, true);"
    "  document.addEventListener('visibilitychange', hide, true);"
    "  addEventListener('load', () => setTimeout(() => {"
    /* A login already sent from this page is judged by what comes next, not by this page. */
    "    if (sent) return;"
    "    const has = [...document.querySelectorAll('input[type=password]')].some(visible);"
    "    send('page', '', '', { x: 0, y: 0, width: has ? 1 : 0, height: 0 });"
    "  }, 1000), { once: true });"
    "})";

/// Fills a login into the form around the focused field (or the page's only login form):
/// (username, password). Set the way typing does, so frameworks notice.
constexpr char kLoginFillScript[] =
    "(function(username, password) {"
    UB_LOGIN_FIELDS_JS
    "  let active = document.activeElement;"
    "  while (active && active.shadowRoot && active.shadowRoot.activeElement) active = active.shadowRoot.activeElement;"
    "  if (!(active instanceof HTMLInputElement)) active = null;"
    "  const scope = active ? scopeOf(active) : document;"
    "  const field = active && active.type === 'password' ? active"
    "    : inputs(scope).find((e) => e.type === 'password' && visible(e) && !auto(e).includes('new-password'));"
    "  const user = usernameFor(scope, field || null, null);"
    "  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;"
    "  const fill = (e, value) => {"
    "    if (!e || e.readOnly || e.disabled || !value) return;"
    "    setter.call(e, value);"
    "    e.dispatchEvent(new Event('input', { bubbles: true, composed: true }));"
    "    e.dispatchEvent(new Event('change', { bubbles: true }));"
    "  };"
    "  if (user && visible(user)) fill(user, username);"
    "  fill(field, password);"
    "})";

// Local test of skin/page-shell.html (the shell page script) against a stand-in page.
// No browser, no network, no router.   node tools/test-shell-page.js
const fs = require('fs'), path = require('path');
const html = fs.readFileSync(process.env.SHELL_PAGE || path.join(__dirname, '..', 'skin', 'page-shell.html'), 'ascii');
const SRC = /<script>([\s\S]*?)<\/script>/.exec(html)[1];
let pass = 0, fail = 0;
function ok(name, cond) { if (cond) pass++; else { fail++; console.log('FAIL ' + name); } }

function world(opts) {
  opts = opts || {};
  let clock = 1766270000000, timers = [], tid = 0;
  const reqs = [], all = [], mos = [], w = {};
  function El(tag) {
    const e = { tagName: String(tag).toUpperCase(), nodeType: 1, className: '', attrs: {}, children: [], parentNode: null, textContent: '', title: '', style: {}, listeners: {},
      setAttribute(k, v) { this.attrs[k] = String(v); if (k === 'class') this.className = String(v); }, getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; },
      appendChild(c) { if (c.parentNode) c.parentNode.children.splice(c.parentNode.children.indexOf(c), 1); c.parentNode = this; this.children.push(c); return c; },
      insertBefore(c, ref) { if (c.parentNode) c.parentNode.children.splice(c.parentNode.children.indexOf(c), 1); const i = ref ? this.children.indexOf(ref) : -1; if (i < 0) this.children.push(c); else this.children.splice(i, 0, c); c.parentNode = this; return c; },
      get nextSibling() { const p = this.parentNode; return p ? p.children[p.children.indexOf(this) + 1] || null : null; },
      addEventListener(t, f) { (this.listeners[t] = this.listeners[t] || []).push(f); } };
    all.push(e); return e;
  }
  function Doc(pathname, kids) {
    const d = { listeners: {}, location: { pathname: pathname }, body: { children: kids || [] }, sub: [], readyState: 'complete', asked: 0,
      addEventListener(t, f, c) { (this.listeners[t] = this.listeners[t] || []).push(f); }, querySelectorAll() { return this.sub; },
      querySelector(sel) { this.asked++; return this.q ? this.q(sel) : null; } };
    return d;
  }
  function MO(cb) { this.cb = cb; this.targets = []; mos.push(this); }
  MO.prototype.observe = function (t, o) { this.targets.push({ t: t, o: o }); };
  const byId = {};
  function add(id, tag, parent) { const e = El(tag); e.id = id; byId[id] = e; if (parent) parent.appendChild(e); return e; }
  const body = El('body'), top = add('top', 'div', body), cell = El('td');
  top.appendChild(cell);
  if (!opts.noLogout) add('logout', 'button', cell).className = 'button-logout';
  add('firm_version', 'div', cell).className = 'firm_version';
  const bar = El('div'); top.appendChild(bar);
  add('lang_menu_li', 'div', bar).className = 'top_lang';
  const box1 = add('page_contain', 'div', body), box2 = add('page_contain2', 'div', body);
  const document = { readyState: 'complete', body: body, listeners: {},
    getElementById: (i) => byId[i] || null,
    createElement: (t) => El(t), createElementNS: (ns, t) => El(t), createTextNode: (t) => ({ text: t, parentNode: null }),
    addEventListener(t, f, c) { (this.listeners[t] = this.listeners[t] || []).push(f); },
    querySelectorAll(sel) {
      if (sel.indexOf('iframe') >= 0) return box1.children.concat(box2.children).filter((e) => e.tagName === 'IFRAME');
      if (sel === '.os-hold,.os-relay') return all.filter((e) => /(^|\s)os-(hold|relay)(\s|$)/.test(e.className));
      return [];
    } };
  const window = { location: {} };
  window.top = opts.framed ? {} : window;
  function XHR() { this.h = {}; }
  XHR.prototype.open = function (m, u) { this.m = m; this.u = u; };
  XHR.prototype.setRequestHeader = function (k, v) { this.h[k] = v; };
  XHR.prototype.send = function (b) {
    const r = { m: this.m, u: this.u, b: b, at: clock, type: this.h['Content-Type'] }; reqs.push(r);
    const ans = (w.answer || (() => [200, 'success']))(r);
    this.readyState = 4; this.status = ans[0]; this.responseText = ans[1];
    if (this.onreadystatechange) this.onreadystatechange();
  };
  const env = { window, document, XMLHttpRequest: XHR, MutationObserver: opts.noMO ? undefined : MO, Date: { now: () => clock },
    setInterval: (f, ms) => { timers.push({ id: ++tid, f, ms, at: clock + ms, every: true }); return tid; },
    setTimeout: (f, ms) => { timers.push({ id: ++tid, f, ms, at: clock + ms }); return tid; },
    clearInterval: (i) => { timers = timers.filter((t) => t.id !== i); }, clearTimeout: (i) => { timers = timers.filter((t) => t.id !== i); } };
  const src = SRC.replace('@OS_TIMEOUT_MIN@', opts.min === undefined ? '5' : String(opts.min));
  w.run = () => new Function(...Object.keys(env), src)(...Object.values(env));
  w.run();
  Object.assign(w, { document, window, top, cell, body, box1, box2, reqs, byId, all, mos, Doc, El,
    mutate(target) { mos.forEach((m) => m.cb([{ target: target }])); },
    advance(sec) { const end = clock + sec * 1000; for (;;) { const t = timers.filter((x) => x.at <= end).sort((a, b) => a.at - b.at)[0]; if (!t) break; clock = t.at; if (t.every) t.at += t.ms; else timers.splice(timers.indexOf(t), 1); t.f(); } clock = end; },
    jump(sec) { clock += sec * 1000; },
    fire(target, type, ev) { (target.listeners[type] || []).slice().forEach((f) => f(Object.assign({ isTrusted: true, target: target }, ev || {}))); },
    user(target) { w.fire(target || document, 'mousedown'); },
    frame(box, doc, id) { box.children.length = 0; const f = El('iframe'); f.id = id || 'page'; f.contentDocument = doc; box.appendChild(f); return f; },
    chip: () => all.filter((e) => /(^|\s)os-sess(\s|$)/.test(e.className) && e.tagName === 'BUTTON')[0],
    pop: () => all.filter((e) => /(^|\s)os-sess-pop(\s|$)/.test(e.className))[0],
    time: () => { const c = w.chip(); return c ? c.children.filter((k) => k.className === 'os-time')[0].textContent : null; },
    timers: () => timers.length, now: () => clock });
  return w;
}
const OUT = 'LGO_logout.htm#os-idle';

// ---- build
let a = world();
let row = a.top.children.filter((e) => e.className === 'os-acct-row')[0];
ok('controls row hangs on the header itself (tab line)', !!row && row.parentNode === a.top && a.top.className.indexOf('os-hdr') >= 0);
ok('row: chip, language, log-out', row && row.children.length === 3 && row.children[0] === a.chip() && row.children[1] === a.byId.lang_menu_li && row.children[2] === a.byId.logout);
ok('firmware version stays in its cell, alone', a.byId.firm_version.parentNode === a.cell && a.cell.children.length === 1);
ok('note is attached to the page body, closed', a.pop() && a.pop().parentNode === a.body && a.pop().className === 'os-sess-pop');
ok('starts at 04:50 for a 5 minute limit', a.time() === '04:50' && a.chip().title.indexOf('5') >= 0);
ok('chip is a plain button', a.chip().type === 'button');
a.run();
ok('a second run adds nothing', a.top.children.filter((e) => e.className === 'os-acct-row').length === 1 && a.all.filter((e) => e.className === 'os-sess-pop').length === 1);

// ---- idle user: counts down, warns, leaves, sends nothing
a = world();
a.advance(60); ok('03:50 after a minute', a.time() === '03:50' && a.chip().className === 'os-sess');
a.advance(169); ok('still calm at 01:01', a.time() === '01:01' && a.chip().className === 'os-sess' && a.pop().className === 'os-sess-pop');
a.advance(1); ok('warning at 01:00, note open', a.time() === '01:00' && a.chip().className === 'os-sess os-warn' && a.pop().className === 'os-sess-pop os-open');
a.advance(45); ok('last seconds marked', a.time() === '00:15' && a.chip().className === 'os-sess os-last');
ok('not gone before the time', a.window.location.href === undefined);
a.advance(15); ok('opens the stock log-out page at zero', a.window.location.href === OUT && a.timers() === 0);
ok('an idle page sent nothing at all', a.reqs.length === 0);
a.advance(600); ok('and stays quiet afterwards', a.reqs.length === 0);

// ---- activity resets; the router is told once, late, with the stock parameter
a = world();
a.advance(100); a.user();
ok('activity resets the display', a.time() === '04:50');
ok('nothing sent yet (the router limit is far)', a.reqs.length === 0);
a.advance(109); ok('still nothing at 209 s', a.reqs.length === 0);
a.advance(1);
ok('one request at 210 s', a.reqs.length === 1 && a.reqs[0].m === 'POST' && a.reqs[0].u === 'ajax/extend_access_time' && a.reqs[0].type === 'application/x-www-form-urlencoded');
ok('it carries the seconds since the activity', a.reqs[0].b === 'web_time_last_access=110');
a.advance(179); ok('no further request without new activity', a.reqs.length === 1 && a.window.location.href === undefined && a.time() === '00:01');
a.advance(1); ok('leaves 290 s after the last activity', a.window.location.href === OUT);

// ---- activity in the last minute: told at once
a = world();
a.advance(250); ok('note open at 00:40', a.time() === '00:40' && a.pop().className === 'os-sess-pop os-open');
a.user();
ok('request at once, zero seconds', a.reqs.length === 1 && a.reqs[0].b === 'web_time_last_access=0');
ok('note closed, full time', a.time() === '04:50' && a.pop().className === 'os-sess-pop' && a.chip().className === 'os-sess');
a.user(); a.advance(3); a.user();
ok('no second request right after', a.reqs.length === 1);

// ---- events made by scripts do not count
a = world();
a.advance(250); a.fire(a.document, 'mousedown', { isTrusted: false }); a.fire(a.document, 'keydown', { isTrusted: false });
ok('untrusted events are ignored', a.time() === '00:40' && a.reqs.length === 0);
a.advance(40); ok('and the page still leaves on time', a.window.location.href === OUT);

// ---- the router does not confirm
a = world(); a.answer = () => [200, '<html>login</html>'];
a.advance(250); a.user();
ok('marked as not confirmed, no log-out', a.reqs.length === 1 && a.time() === '\u2248 04:50' && a.window.location.href === undefined);
a.advance(120);
ok('no retry without new activity', a.reqs.length === 1);
a.user(); ok('retry with new activity', a.reqs.length === 2);
a.advance(10); a.user(); ok('but not within 30 s', a.reqs.length === 2);
a.answer = () => [200, ' success\n']; a.advance(25); a.user();
ok('confirmed later: mark gone', a.reqs.length === 3 && a.time() === '04:50');

// ---- no such entry on the router
a = world(); a.answer = () => [404, 'not found'];
a.advance(250); a.user(); a.advance(60); a.user(); a.advance(60); a.user();
ok('asked once, never again', a.reqs.length === 1 && a.time() === '\u2248 04:50');

// ---- activity inside the page frame
a = world();
let d1 = a.Doc('/DashBoard.htm'); a.frame(a.box1, d1);
a.advance(250); a.user(d1);
ok('frame activity counts', a.time() === '04:50' && a.reqs.length === 1);
let inner = a.Doc('/inner.htm'); d1.sub = [{ contentDocument: inner }];
a.advance(5); a.advance(240); ok('warning again', a.pop().className === 'os-sess-pop os-open');
a.user(inner); ok('nested frame activity counts', a.time() === '04:50');

// ---- pages that must not be interrupted
a = world();
let up = a.Doc('/UPG_upgrade.htm'); a.frame(a.box2, up);
a.advance(2); ok('paused on the firmware update page', a.chip().className === 'os-sess os-paused' && a.time() !== '04:48');
a.advance(1200); ok('20 minutes later: still here, nothing sent', a.window.location.href === undefined && a.reqs.length === 0);
a.frame(a.box2, a.Doc('/DashBoard.htm')); a.advance(1);
ok('resumes with a full window', a.time() === '04:50' || a.time() === '04:49');
a.advance(291); ok('then leaves as usual', a.window.location.href === OUT);
for (const n of ['BAK_backup.htm', 'DIG_reboot.htm', 'UPG_progress.htm', 'Orbi_sync_satellite_progress.htm', 'Reboot_confirm.htm', 'upgrade_check.cgi', 'restore.cgi']) {
  a = world(); a.frame(a.box2, a.Doc('/' + n)); a.advance(400);
  ok('paused on ' + n, a.window.location.href === undefined && a.chip().className === 'os-sess os-paused');
}
for (const n of ['DashBoard.htm', 'WLG_wireless.htm', 'ADVANCED_home1.htm', 'DEV_control.htm', 'BAS_ether.htm']) {
  a = world(); a.frame(a.box2, a.Doc('/' + n)); a.advance(290);
  ok('not paused on ' + n, a.window.location.href === OUT);
}
a = world();
let form = a.Doc('/SomeForm.htm'); a.frame(a.box2, form); a.advance(1);
a.fire(form, 'submit', { target: { enctype: 'multipart/form-data', ownerDocument: form } });
a.advance(600); ok('file upload in progress: paused', a.window.location.href === undefined && a.chip().className === 'os-sess os-paused');
a.frame(a.box2, a.Doc('/Done.htm')); a.advance(2); ok('released when another page arrives', a.chip().className === 'os-sess');
a = world(); form = a.Doc('/SomeForm.htm'); a.frame(a.box2, form); a.advance(1);
a.fire(form, 'submit', { target: { enctype: 'application/x-www-form-urlencoded', ownerDocument: form } });
a.advance(290); ok('an ordinary form does not pause', a.window.location.href === OUT);

// ---- computer asleep, tab in the background
a = world(); a.advance(30); a.jump(3600); a.fire(a.document, 'visibilitychange', { isTrusted: true });
ok('leaves as soon as the page wakes up late', a.window.location.href === OUT && a.reqs.length === 0);

// ---- ADVANCED tab entry: loading card kept through the relay page
a = world();
let relay = a.Doc('/ADVANCED_home.htm', [{ tagName: 'IMG', className: 'cover-image' }]);
let fr = a.frame(a.box2, relay);
a.fire(a.document, 'load', { target: fr });
ok('relay: frame hidden, card held', fr.className === 'os-relay' && a.box2.className === 'os-hold');
fr.contentDocument = a.Doc('/ADVANCED_home2.htm', [{ tagName: 'DIV', className: '' }, { tagName: 'IMG', className: 'cover-image' }]);
a.fire(a.document, 'load', { target: fr });
ok('real page: released', fr.className === '' && a.box2.className === '');
fr.contentDocument = relay; a.fire(a.document, 'load', { target: fr }); a.advance(19);
ok('held for a slow hand-over', fr.className === 'os-relay');
a.advance(2); ok('given up after 20 s, never stuck', fr.className === '' && a.box2.className === '');
a.fire(a.document, 'load', { target: { id: 'x', tagName: 'IMG' } });
ok('other load events are ignored', a.box2.className === '');
let other = a.frame(a.box1, a.Doc('/DashBoard.htm', [{ tagName: 'IMG', className: 'cover-image' }, { tagName: 'FORM', className: '' }]));
a.fire(a.document, 'load', { target: other }); ok('a normal page with a cover picture is not held', other.className === '' && a.box1.className === '');

// ---- the advanced pane's own frame (#page2): card up as soon as stock hides it, kept through both relays
a = world();
fr = a.frame(a.box2, a.Doc('/about:blank'), 'page2');
ok('both frame boxes are watched, for style changes only', a.mos.length === 1 && a.mos[0].targets.length === 2 &&
  a.mos[0].targets[0].t === a.box1 && a.mos[0].targets[1].t === a.box2 &&
  a.mos[0].targets.every((x) => x.o.attributes === true && x.o.subtree === true && x.o.attributeFilter.length === 1 && x.o.attributeFilter[0] === 'style'));
fr.style.visibility = 'hidden'; a.mutate(fr);
ok('stock hides the advanced frame: card up at once', fr.className === 'os-relay' && a.box2.className === 'os-hold');
a.mutate(fr); ok('a second change adds nothing', fr.className === 'os-relay' && a.box2.className === 'os-hold');
fr.contentDocument = a.Doc('/ADVANCED_home.htm', [{ tagName: 'IMG', className: 'cover-image' }]); fr.style.visibility = 'visible';
a.fire(a.document, 'load', { target: fr });
ok('first relay (cover picture): still held', fr.className === 'os-relay' && a.box2.className === 'os-hold');
fr.contentDocument = a.Doc('/ADVANCED_home1.htm', []);
a.fire(a.document, 'load', { target: fr });
ok('second relay (empty page, by name): still held', fr.className === 'os-relay' && a.box2.className === 'os-hold');
fr.contentDocument = a.Doc('/ADVANCED_home2.htm', [{ tagName: 'DIV', className: '' }]);
a.fire(a.document, 'load', { target: fr });
ok('the real page: released', fr.className === '' && a.box2.className === '');
a.mutate(fr); ok('a visible frame is not held', fr.className === '' && a.box2.className === '');
fr.style.visibility = 'hidden';
a.mutate(a.box2); ok('a change on the box itself is not a frame', fr.className === '' && a.box2.className === '');
a.mutate({ id: 'page2', tagName: 'DIV', className: '', style: { visibility: 'hidden' }, parentNode: a.box2 });
ok('only frames count', a.box2.className === '');
a.mutate({ id: 'other', tagName: 'IFRAME', className: '', style: { visibility: 'hidden' }, parentNode: a.box2 });
ok('only the two page frames count', a.box2.className === '');
a.mutate(fr); a.advance(15); ok('hidden again: held', fr.className === 'os-relay' && a.box2.className === 'os-hold');
a.mutate(fr); a.advance(4); ok('still held at 19 s', fr.className === 'os-relay');
a.advance(2); ok('given up 20 s after it was hidden, whatever else changed on it meanwhile', fr.className === '' && a.box2.className === '');
a = world();
let f1 = a.frame(a.box1, a.Doc('/a.htm'), 'page'), f2 = a.frame(a.box2, a.Doc('/b.htm'), 'page2');
f1.style.visibility = 'hidden'; a.mutate(f1); f2.style.visibility = 'hidden'; a.mutate(f2);
a.fire(a.document, 'load', { target: f2 });
ok('one frame arriving does not release the other', f2.className === '' && a.box2.className === '' && f1.className === 'os-relay' && a.box1.className === 'os-hold');
a.fire(a.document, 'load', { target: f1 }); ok('each is released by its own page', f1.className === '' && a.box1.className === '');
a = world({ noMO: true });
fr = a.frame(a.box2, a.Doc('/ADVANCED_home1.htm', []), 'page2');
ok('no MutationObserver in the browser: nothing breaks', a.mos.length === 0 && !!a.chip());
a.fire(a.document, 'load', { target: fr }); ok('the relays are still held on load', fr.className === 'os-relay' && a.box2.className === 'os-hold');

// ---- wait pages: a real bar in place of the field of "|"
const TXT = { left: '\u7d04\u5269 ', min: ' \u5206\u9418', sec: ' \u79d2', soon: '\u5373\u5c07\u5b8c\u6210', done: '\u5373\u5c07\u5b8c\u6210\uff0c\u7b49\u5019\u8def\u7531\u5668\u56de\u61c9\u2026' };
function waitDoc(a, pathname, o) {
  o = o || {};
  const d = a.Doc(pathname);
  const mk = (t) => { const e = a.El(t); e.querySelector = () => null; e.querySelectorAll = () => []; return e; };
  const html = mk('html'), head = mk('head'), body = mk('body'), form = mk('form'), table = mk('table'), td = mk('td'), h1 = mk('h1'), inp = mk('input');
  html.appendChild(head); html.appendChild(body); body.appendChild(form); form.appendChild(table); table.appendChild(td);
  h1.textContent = '  Rebooting the router...\n';
  let holder = td;
  if (o.container) { holder = mk('div'); holder.className = 'progress-container'; td.appendChild(holder); }
  holder.appendChild(inp);
  inp.type = o.type || 'text'; inp.name = 'progress'; inp.value = ''; inp.form = o.noForm ? null : { elements: o.resend ? { pgbarcount: {} } : {} };
  table.querySelector = (sel) => (sel === 'h1' && !o.noH1 ? h1 : null);
  table.querySelectorAll = () => new Array(1 + (o.extra || 0)).fill(inp);
  d.documentElement = html; d.head = head; d.body = body;
  d.createElement = (t) => mk(t); d.createTextNode = (t) => ({ text: t, parentNode: null });
  d.q = (sel) => (sel === 'input[name="progress"]' ? inp : sel.indexOf('link') === 0 ? (o.sheet ? {} : null) : null);
  d.defaultView = Object.assign({ getComputedStyle: (e) => ({ visibility: o.hidden && e === td ? 'hidden' : 'visible', display: o.gone && e === table ? 'none' : 'block' }) },
    o.win === undefined ? { maxchars: 50, pchar: '||' } : o.win);
  return { d, html, head, body, form, table, td, h1, inp, holder };
}
function parts(wp) {
  const card = wp.form.children[0];
  return { card: card, title: card.children[0], bar: card.children[1], fill: card.children[1].children[0], num: card.children[2].children[0], eta: card.children[2].children[1] };
}
a = world();
let wp = waitDoc(a, '/newgui_adv_home.cgi');
fr = a.frame(a.box2, wp.d, 'page2');
a.fire(a.document, 'load', { target: fr });
let pt = parts(wp);
ok('wait page: card put before the stock table', pt.card.className === 'os-wait-card' && wp.form.children.length === 2 && wp.form.children[1] === wp.table);
ok('stock table kept in the form, out of sight', wp.table.className === 'os-wait-src' && wp.table.parentNode === wp.form && wp.html.className === 'os-wait-bare');
ok('card: title, bar, numbers', pt.card.children.length === 3 && pt.title.className === 'os-wait-title' && pt.bar.className === 'os-prg' && pt.card.children[2].className === 'os-prg-meta');
ok('title is the page heading, trimmed', pt.title.textContent === 'Rebooting the router...');
ok('one style element in the page head, as text', wp.head.children.length === 1 && wp.head.children[0].tagName === 'STYLE' && /\.os-prg\b/.test(wp.head.children[0].children[0].text));
ok('stock field untouched', wp.inp.parentNode === wp.td && wp.inp.name === 'progress' && wp.inp.value === '' && wp.inp.className === '' && wp.inp.type === 'text');
ok('bar is labelled as a progress bar', pt.bar.attrs.role === 'progressbar' && pt.bar.attrs['aria-valuemin'] === '0' && pt.bar.attrs['aria-valuemax'] === '100' && pt.bar.attrs['aria-valuenow'] === '0');
ok('starts at 0%, no time yet', pt.num.textContent === '0%' && pt.fill.style.width === '0%' && pt.eta.textContent === '');
ok('nothing was sent for it', a.reqs.length === 0);
for (let i = 0; i < 5; i++) { wp.inp.value += '||'; a.advance(6); }
ok('10% after 30 s', pt.num.textContent === '10%' && pt.fill.style.width === '10%' && pt.bar.attrs['aria-valuenow'] === '10');
ok('time left in minutes, from the pace so far', pt.eta.textContent === TXT.left + '5' + TXT.min);
a = world(); wp = waitDoc(a, '/reboot_update.cgi'); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr }); pt = parts(wp);
for (let i = 0; i < 25; i++) { wp.inp.value += '||'; a.advance(2); }
ok('50% after 50 s', pt.num.textContent === '50%' && pt.fill.style.width === '50%');
ok('time left in seconds', pt.eta.textContent === TXT.left + '50' + TXT.sec);
for (let i = 0; i < 24; i++) { wp.inp.value += '||'; a.advance(2); }
ok('98%: nearly done', pt.num.textContent === '98%' && pt.eta.textContent === TXT.soon);
wp.inp.value += '||'; a.advance(2);
ok('full: 100%, waiting for the router', pt.num.textContent === '100%' && pt.fill.style.width === '100%' && pt.eta.textContent === TXT.done);
wp.inp.value += '||||||'; a.advance(2);
ok('never more than 100%', pt.num.textContent === '100%' && pt.fill.style.width === '100%');
wp.inp.value = '||'; a.advance(1);
ok('the bar starting over is followed', pt.num.textContent === '2%' && pt.eta.textContent === '');
for (let i = 0; i < 4; i++) { wp.inp.value += '||'; a.advance(1); }
ok('and the time left is counted from the new start', pt.num.textContent === '10%' && pt.eta.textContent.indexOf(TXT.left) === 0 && pt.eta.textContent.indexOf(TXT.sec) > 0);
wp.inp.value = '||';
wp.h1.textContent = 'Second phase'; a.advance(1); ok('a changed heading is followed', pt.title.textContent === 'Second phase');
wp.h1.textContent = ' \n'; a.advance(1); ok('an empty heading takes no room', pt.title.textContent === '' && pt.title.style.display === 'none');
wp.h1.textContent = 'Second phase'; a.advance(1); ok('and comes back', pt.title.textContent === 'Second phase' && pt.title.style.display === '');
ok('paused on a wait page, whatever its address', a.chip().className === 'os-sess os-paused');
a.advance(1200); ok('and stays, nothing sent', a.window.location.href === undefined && a.reqs.length === 0);
a.fire(a.document, 'load', { target: fr }); ok('a second look builds nothing twice', wp.form.children.length === 2 && wp.head.children.length === 1);
a.frame(a.box2, a.Doc('/DashBoard.htm'), 'page2'); a.advance(1);
ok('next page: countdown resumes', a.chip().className === 'os-sess' && (a.time() === '04:50' || a.time() === '04:49'));
wp.inp.value = '||||||||||||||||||||'; a.advance(3); ok('the page that left is no longer painted', pt.num.textContent === '2%');
a.advance(290); ok('and the log-out works again', a.window.location.href === OUT);
// the other kind: a field whose width grows
a = world(); wp = waitDoc(a, '/wireless.cgi', { container: true, win: {} }); fr = a.frame(a.box1, wp.d, 'page'); a.fire(a.document, 'load', { target: fr }); pt = parts(wp);
ok('width kind: card too', pt.card.className === 'os-wait-card' && wp.table.className === 'os-wait-src' && pt.num.textContent === '0%');
wp.inp.style.width = '40%'; a.advance(1); ok('follows the width', pt.num.textContent === '40%' && pt.fill.style.width === '40%');
wp.inp.style.width = '106.667%'; a.advance(1); ok('over 100% is 100%', pt.num.textContent === '100%' && pt.eta.textContent === TXT.done);
ok('paused while it is in the basic frame', a.chip().className === 'os-sess os-paused');
// a page that still has other controls keeps its layout: only the field is replaced
a = world(); wp = waitDoc(a, '/ver_write.cgi', { extra: 1 }); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr });
ok('other controls in the table: bar in place of the field', wp.form.children.length === 1 && wp.td.children.length === 2 && wp.td.children[0] === wp.inp &&
  wp.td.children[1].className === 'os-prg-inline' && wp.inp.className === 'os-wait-src' && wp.table.className === '' && wp.html.className === '');
wp.inp.value = '||||||||||||||||||||'; a.advance(1); ok('and it runs', wp.td.children[1].children[1].children[0].textContent === '20%');
a = world(); wp = waitDoc(a, '/x.cgi', { sheet: true }); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr });
ok('a page with its own stylesheet keeps its layout', wp.form.children.length === 1 && wp.td.children[1].className === 'os-prg-inline' && wp.html.className === '');
a = world(); wp = waitDoc(a, '/x.cgi', { noH1: true }); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr });
ok('no heading: bar in place', wp.form.children.length === 1 && wp.td.children[1].className === 'os-prg-inline');
a = world(); wp = waitDoc(a, '/x.cgi', { container: true, extra: 2, win: {} }); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr });
ok('width kind in place: its box is what goes out of sight', wp.holder.className === 'progress-container os-wait-src' && wp.td.children[1].className === 'os-prg-inline' && wp.inp.className === '');
// left alone
for (const [why, o] of [['re-sends itself (WPS, firmware check)', { resend: true }], ['field hidden by the page', { hidden: true }], ['table not shown', { gone: true }],
  ['no step count on the page', { win: {} }], ['step count is not a number', { win: { maxchars: '50', pchar: '|' } }], ['empty step text', { win: { maxchars: 50, pchar: '' } }],
  ['field is not a text field', { type: 'hidden' }], ['field outside a form', { noForm: true }]]) {
  a = world(); wp = waitDoc(a, '/x.cgi', o); fr = a.frame(a.box2, wp.d, 'page2'); a.fire(a.document, 'load', { target: fr }); wp.inp.value = '||||'; a.advance(3);
  ok('left as it is: ' + why, wp.form.children.length === 1 && wp.td.children.length === 1 && wp.head.children.length === 0 && wp.inp.className === '' && wp.table.className === '' && wp.html.className === '');
  ok('but still a wait page: ' + why, a.chip().className === 'os-sess os-paused');
}
// found by the once-a-second look as well, and only once the page is parsed
a = world(); wp = waitDoc(a, '/x.cgi'); wp.d.readyState = 'loading'; a.frame(a.box2, wp.d, 'page2'); a.advance(2);
ok('a page still loading is left for later', wp.form.children.length === 1 && wp.d.asked === 0);
wp.d.readyState = 'interactive'; a.advance(1);
ok('then picked up without a load event', wp.form.children.length === 2 && wp.form.children[0].className === 'os-wait-card');
a.advance(5); ok('and asked only once', wp.d.asked === 2);
a = world(); d1 = a.Doc('/DashBoard.htm'); a.frame(a.box1, d1, 'page'); a.advance(5);
ok('an ordinary page is asked once, nothing added', d1.asked === 1 && a.chip().className === 'os-sess');

// ---- limits and odd pages
a = world({ min: '@OS_TIMEOUT_MIN@' }); ok('placeholder left in: 5 minutes', a.time() === '04:50');
a = world({ min: 'abc' }); ok('nonsense: 5 minutes', a.time() === '04:50');
a = world({ min: 0 }); ok('zero: 5 minutes', a.time() === '04:50');
a = world({ min: 1 }); ok('1 minute limit starts at 00:50', a.time() === '00:50'); a.advance(50); ok('and leaves at 50 s', a.window.location.href === OUT);
a = world({ min: 30 }); ok('30 minute limit starts at 29:50', a.time() === '29:50'); a.advance(1700); a.user();
ok('30 min: told 90 s before the router limit only', a.reqs.length === 0); a.advance(10); ok('30 min: one request at 1710 s', a.reqs.length === 1 && a.reqs[0].b === 'web_time_last_access=10');
a = world({ noLogout: true }); ok('unknown shell: nothing built, no timer', !a.chip() && a.timers() === 0 && a.top.className === '');
a = world({ framed: true }); ok('inside a frame: does nothing', !a.chip() && a.timers() === 0 && !a.document.listeners.load);

console.log(pass + ' passed, ' + fail + ' failed');
process.exit(fail ? 1 : 0);

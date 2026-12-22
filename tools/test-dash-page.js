// Checks for the Armor tile script in skin/page-DashBoard.html (the BASIC home page).
// A stand-in page and clock: no browser, no network, no router.
//
//   node tools/test-dash-page.js            (DASH_PAGE=<file> tests another copy)
//
// What it covers: what the script builds and where (inside the stock status box,
// nothing laid over the tile), the texts for every state the watcher can
// publish, the switch and the "keep it off" link, the one-time file request that
// carries a command, the follow-up reads, and the rules every skin page script
// keeps (ASCII, no innerHTML, same-origin only, and here: GET only).
const fs = require('fs');
const path = require('path');
const ROOT = path.join(__dirname, '..');
const FILE = process.env.DASH_PAGE || path.join(ROOT, 'skin', 'page-DashBoard.html');
const raw = fs.readFileSync(FILE);
const html = raw.toString('latin1');
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
const src = scripts.find((s) => s.indexOf('orbi-skin: Armor tile') >= 0) || '';

let pass = 0, fail = 0;
function ok(name, cond) {
  if (cond) pass++; else { fail++; console.log('FAIL ' + name); }
}

const ON = 'a'.repeat(32), OFF = 'b'.repeat(32), ON2 = 'c'.repeat(32), OFF2 = 'd'.repeat(32);
const ctl = (s, o) => Object.assign({ v: 2, on: ON, off: OFF, s, b: 1, p: 0, c: '', r: '' }, o || {});
const line = (s, c, r, o) => {
  const d = ctl(s, Object.assign({ c, r }, o || {}));
  return 'x\n<script id="orbi-ctl-data">window.orbiCtl={v:2,on:"' + d.on + '",off:"' + d.off + '",s:"' + d.s + '",b:' + d.b + ',p:' + d.p + ',c:"' + d.c + '",r:"' + d.r + '"};</script>\n';
};
// the name in a request for a command file, and the answer the router gives for such a file
const used = (h) => h.u.slice(12, 44);
const FILE_OK = { status: 200, body: 'orbi-ctl ok\n' };
let others = 0; // requests that are not a plain GET, over the whole run

function page(opts) {
  let now = 1766270000000, timers = [], hits = [], gets = 0, asked = [];
  const mkEl = (id, cls) => ({
    id, className: cls || '', attrs: {}, style: {}, children: [], listeners: {}, disabled: false, textContent: '', title: '',
    setAttribute(k, v) { this.attrs[k] = v; }, getAttribute(k) { return this.attrs[k] || null; },
    appendChild(c) { this.children.push(c); c.parent = this; }, addEventListener(t, f) { this.listeners[t] = f; }
  });
  const els = { armor: mkEl('armor', 'icon_main basic_home_icon'), armor_stat: mkEl('armor_stat', 'icon_status Status-normal'), 'Armor-condition': mkEl('Armor-condition', 'Condition-normal') };
  (opts.without || []).forEach((i) => delete els[i]);
  const window = { orbiCtl: opts.ctl, confirm: (m) => { asked.push(m); return opts.confirm !== false; }, addEventListener() {} };
  const document = { readyState: 'complete', getElementById: (i) => els[i] || null, createElement: (t) => mkEl('', '<' + t + '>'), createTextNode: (t) => ({ text: t }) };
  function XMLHttpRequest() { this.h = {}; }
  XMLHttpRequest.prototype.open = function (m, u) { this.m = m; this.u = u; };
  XMLHttpRequest.prototype.setRequestHeader = function (k, v) { this.h[k] = v; };
  XMLHttpRequest.prototype.send = function (b) {
    this.readyState = 4;
    if (this.m !== 'GET' || (b !== null && b !== undefined)) others++;
    if (this.u === 'DashBoard.htm') { gets++; this.status = 200; this.responseText = typeof opts.page === 'function' ? opts.page(hits, now) : (opts.page || ''); }
    else { const h = { u: this.u }; hits.push(h); const r = opts.file ? opts.file(h, hits.length) : FILE_OK; this.status = r.status; this.responseText = r.body; }
    if (this.onreadystatechange) this.onreadystatechange();
  };
  const sandbox = { window, document, XMLHttpRequest, setTimeout: (f, ms) => { timers.push({ f, at: now + ms }); return timers.length; }, clearTimeout: () => {}, Date: { now: () => now }, String, RegExp };
  new Function(...Object.keys(sandbox), src)(...Object.values(sandbox));
  const stat = els.armor_stat, sw = stat ? stat.children[0] : undefined, hint = stat ? stat.children[1] : undefined;
  const ev = { stopPropagation() {} };
  return {
    tile: els.armor, stat, cond: els['Armor-condition'], sw, hint, note: hint && hint.children[0], more: hint && hint.children[1], hits, asked,
    click: () => sw.listeners.click(ev), keep: () => hint.children[1].listeners.click(ev),
    advance(ms) { const end = now + ms; for (;;) { const t = timers.filter((x) => x.at <= end).sort((a, b) => a.at - b.at)[0]; if (!t) break; timers.splice(timers.indexOf(t), 1); now = t.at; t.f(); } now = end; },
    gets: () => gets, pending: () => timers.length
  };
}
const shown = (a) => a.more.style.display !== 'none';
const has = (el, c) => (' ' + el.className + ' ').indexOf(' ' + c + ' ') >= 0;

// ---------------------------------------------------------------- the file itself
ok('file: ASCII only', raw.every((b) => b < 128));
ok('file: LF line ends', html.indexOf('\r') < 0);
ok('file: no template tag', html.indexOf('<%') < 0);
ok('file: two scripts, the Armor one found', scripts.length === 2 && src.length > 0);
const code = src.replace(/\/\*[\s\S]*?\*\//g, '');
ok('script: no innerHTML, eval, fetch, storage, cookie', !/innerHTML|outerHTML|insertAdjacent|document\.write|\beval\b|new Function|\bfetch\b|localStorage|sessionStorage|\.cookie|import\(/.test(code));
ok('script: two kinds of request, both GET: the page itself and a file of the command folder', (() => { const o = [...code.matchAll(/\.open\(([^)]*)\)/g)].map((m) => m[1]).sort().join(' | '); return o === "'GET', 'DashBoard.htm', true | 'GET', DIR + mine.n + end, true" && /DIR = 'luci-static\/'/.test(code); })());
ok('script: no POST, nothing sent in a body, the old armor.php entry is not used', !/POST|PUT|DELETE|armor\.php|never_remind/.test(code) && [...code.matchAll(/\.send\(([^)]*)\)/g)].every((m) => m[1] === 'null'));
ok('script: no address outside this router', !/https?:\/\/|wss?:\/\/|['"]\/\//.test(code));

// ---------------------------------------------------------------- when nothing is built
let a = page({ ctl: undefined });
ok('no watcher data: tile left as stock', a.sw === undefined && a.tile.children.length === 0 && a.tile.getAttribute('data-os-ctl') === null);
a = page({ ctl: ctl('running'), without: ['armor_stat'] });
ok('no status box in the page: nothing done', a.tile.children.length === 0 && a.tile.getAttribute('data-os-ctl') === null);
a = page({ ctl: ctl('running', { on: 'short' }) });
ok('a name of the wrong shape: nothing done', a.sw === undefined);
a = page({ ctl: ctl('running', { off: OFF.toUpperCase() }) });
ok('a name with other characters: nothing done', a.sw === undefined);
a = page({ ctl: ctl('running', { off: '../' + OFF.slice(3) }) });
ok('a name that is a path: nothing done', a.sw === undefined);
a = page({ ctl: ctl('running', { off: ON }) });
ok('the same name for on and off: nothing done', a.sw === undefined);
a = page({ ctl: ctl('running', { v: 1 }) });
ok('another data version: nothing done', a.sw === undefined);
a = page({ ctl: { v: 1, t: ON, s: 'running', b: 1, p: 0, c: '', r: '' } });
ok('data of the old watcher: nothing done', a.sw === undefined);

// ---------------------------------------------------------------- what is built, and where
a = page({ ctl: ctl('stopped', { p: 1 }) });
ok('built: switch and note row go into the status box', a.stat.children.length === 2 && a.sw.className.indexOf('os-armor-sw') >= 0 && a.hint.className === 'os-armor-hint');
ok('built: nothing is added to the tile itself', a.tile.children.length === 0 && a.tile.getAttribute('data-os-ctl') === '1');
ok('built: note row holds the note, then the link', a.hint.children.length === 2 && a.note.className === 'os-armor-note' && a.more.className === 'os-armor-more');
ok('built: both controls are buttons of type button', a.sw.type === 'button' && a.more.type === 'button' && a.sw.attrs.role === 'switch' && a.sw.attrs['aria-label'] === 'Armor 開關');
ok('built: link text', a.more.children.length === 1 && a.more.children[0].text === '改為不啟動');

// ---------------------------------------------------------------- every state
function state(name, d, want) {
  const x = page({ ctl: d });
  ok(name + ': state text', x.cond.textContent === want.text && x.cond.title === want.text);
  ok(name + ': note', x.note.textContent === want.note && x.note.title === want.note);
  ok(name + ': link ' + (want.link ? 'shown' : 'hidden'), shown(x) === !!want.link);
  ok(name + ': tile class', has(x.tile, 'os-armor-' + want.kind) && has(x.tile, 'os-armor-err') === !!want.err && ['on', 'off', 'busy'].filter((k) => has(x.tile, 'os-armor-' + k)).length === 1);
  ok(name + ': switch', x.sw.disabled === (want.kind === 'busy') && has(x.sw, 'os-off') === !want.on && has(x.sw, 'os-busy') === (want.kind === 'busy') && x.sw.attrs['aria-checked'] === (want.on ? 'true' : 'false'));
  ok(name + ': stock classes kept on the tile', has(x.tile, 'icon_main') && has(x.tile, 'basic_home_icon'));
}
state('running', ctl('running', { p: 1 }), { text: '執行中', note: '開機時自動啟動', kind: 'on', on: true });
state('running, not started at boot', ctl('running', { b: 0, p: 1 }), { text: '執行中', note: '開機時不會啟動', kind: 'on', on: true });
state('stopped until reboot, installed', ctl('stopped', { p: 1 }), { text: '已停止', note: '重開機後會再啟動', kind: 'off', link: true });
state('stopped until reboot, from RAM', ctl('stopped', { p: 0 }), { text: '已停止', note: '重開機後會再啟動', kind: 'off' });
state('kept off', ctl('stopped', { b: 0, p: 1 }), { text: '已停用', note: '開機時也不啟動', kind: 'off' });
state('stopping', ctl('stopping', { p: 1 }), { text: '停止中', note: '約需 1 分鐘', kind: 'busy', on: true });
state('starting', ctl('starting', { p: 1 }), { text: '啟動中', note: '約需 1 分鐘', kind: 'busy' });
state('in between', ctl('other', { p: 1 }), { text: '狀態轉換中', note: '請稍候', kind: 'busy' });
state('last command failed, running', ctl('running', { r: 'fail' }), { text: '操作未成功', note: '目前：執行中', kind: 'on', on: true, err: true });
state('last command failed, stopped', ctl('stopped', { r: 'fail', p: 1 }), { text: '操作未成功', note: '目前：已停止', kind: 'off', err: true, link: true });
state('old failure while a change is under way', ctl('stopping', { r: 'fail' }), { text: '停止中', note: '約需 1 分鐘', kind: 'busy', on: true });
ok('texts stay short enough for one row', (() => { const t = src.match(/var T = \{([\s\S]*?)\n  \};/)[1]; const v = {}; t.replace(/(\w+): '((?:[^'\\]|\\.)*)'/g, (m, k, s) => { v[k] = JSON.parse('"' + s + '"'); }); return ['running', 'stopped', 'disabled', 'stopping', 'starting', 'other', 'fail', 'lost', 'noack'].every((k) => v[k].length <= 6) && ['nBoot', 'nNoBoot', 'nBack', 'nKeep', 'nWait', 'nSoon', 'nRetry'].every((k) => v[k].length <= 8) && v.keep.length <= 5; })());

// ---------------------------------------------------------------- the switch
a = page({ ctl: ctl('running'), page: line('running', '', '') });
a.click();
ok('off: one request, for the file of "off"', a.hits.length === 1 && a.hits[0].u === 'luci-static/' + OFF + '.htm');
ok('off: asked first, with the until-reboot wording', a.asked.length === 1 && a.asked[0].indexOf('重開機後 Armor 會再啟動') > 0);
ok('off: busy at once', a.sw.disabled === true && a.cond.textContent === '停止中' && a.note.textContent === '約需 1 分鐘' && has(a.tile, 'os-armor-busy') && !shown(a));
a.advance(27000);
ok('not taken up: still waiting at 27 s', a.sw.disabled === true && a.cond.textContent === '停止中');
a.advance(6100);
ok('not taken up: reported at 33 s, with the answer code and the tick for "file came back"', a.cond.textContent === '指令未被接受' && a.note.textContent === '代碼 200 \u2713・點開關重新讀取' && has(a.tile, 'os-armor-err'));
ok('not taken up: switch usable again and shows the real state', a.sw.disabled === false && !has(a.sw, 'os-busy') && !has(a.sw, 'os-off') && a.pending() === 0);
a.click();
ok('not taken up: a click clears the note without sending', a.hits.length === 1 && a.cond.textContent === '執行中' && !has(a.tile, 'os-armor-err'));

a = page({ ctl: ctl('stopped'), page: line('stopped', '', ''), file: () => ({ status: 404, body: '<html>404 Not Found</html>' }) });
a.click();
ok('on: asks for the file of "on"; not found, so once more with the other ending', a.asked[0] === '要啟動 Armor 嗎？' && a.hits.length === 2 && a.hits[0].u === 'luci-static/' + ON + '.htm' && a.hits[1].u === 'luci-static/' + ON + '.gif');
a.advance(33100);
ok('on: both codes shown in the note, no third request', a.cond.textContent === '指令未被接受' && a.note.textContent === '代碼 404/404・點開關重新讀取' && a.hits.length === 2);

a = page({ ctl: ctl('stopped'), page: line('stopped', '', ''), file: (h, n) => n === 1 ? { status: 200, body: '<html>some other page</html>' } : FILE_OK });
a.click(); a.advance(33100);
ok('first answer is not the file: the other ending is asked, and the note tells which came back', a.hits.length === 2 && a.hits[1].u === 'luci-static/' + ON + '.gif' && a.note.textContent.indexOf('代碼 200/200 \u2713') === 0);
a = page({ ctl: ctl('stopped'), page: line('stopped', '', ''), file: () => ({ status: 0, body: '' }) });
a.click(); a.advance(33100);
ok('no answer at all: said so with code 0', a.hits.length === 2 && a.note.textContent.indexOf('代碼 0/0') === 0);

const taken = (first, mid, last, until) => (hits, now) => !hits.length ? first : now < until ? mid(used(hits[0])) : last(used(hits[0]));
a = page({ ctl: ctl('running', { p: 1 }), page: taken(line('running', '', '', { p: 1 }), (n) => line('stopping', n, '', { p: 1, on: ON2, off: OFF2 }), (n) => line('stopped', n, 'ok', { b: 0, p: 1, on: ON2, off: OFF2 }), 1766270040000) });
a.click();
ok('installed mode: the question says it stays off', a.asked[0].indexOf('重開機後也維持停用') > 0);
a.advance(36000);
ok('taken up: still busy at 36 s', a.sw.disabled === true && a.cond.textContent === '停止中');
a.advance(9000);
ok('taken up: done, kept off', a.cond.textContent === '已停用' && a.note.textContent === '開機時也不啟動' && a.sw.disabled === false && has(a.sw, 'os-off') && !shown(a) && a.pending() === 0);
ok('taken up: one request was enough', a.hits.length === 1);

// the watcher replaces both names after a command: the next one goes out with the new name
a = page({ ctl: ctl('running'), page: (hits) => hits.length === 0 ? line('running', '', '') : hits.length === 1 ? line('stopped', OFF, 'ok', { on: ON2, off: OFF2 }) : line('running', ON2, 'ok', { on: ON, off: OFF }) });
a.click(); a.advance(3100);
ok('first command done', a.cond.textContent === '已停止' && a.hits.length === 1 && used(a.hits[0]) === OFF);
a.click(); a.advance(3100);
ok('second command uses the name published after the first', a.hits.length === 2 && a.hits[1].u === 'luci-static/' + ON2 + '.htm' && a.cond.textContent === '執行中');

a = page({ ctl: ctl('running'), page: (hits) => hits.length ? line('stopping', used(hits[0]), '') : line('running', '', '') });
a.click(); a.advance(200000);
ok('never finishes: waiting at 200 s', a.sw.disabled === true);
a.advance(45000);
ok('never finishes: said so at 245 s', a.cond.textContent === '沒有回應' && a.note.textContent === '點開關重新讀取' && a.sw.disabled === false && has(a.tile, 'os-armor-err'));

a = page({ ctl: ctl('running'), page: line('running', '', ''), confirm: false });
a.click();
ok('question declined: nothing sent', a.hits.length === 0 && a.sw.disabled === false && a.cond.textContent === '執行中');

a = page({ ctl: ctl('stopping'), page: line('stopped', '', 'ok') });
ok('opened during a change: switch locked', a.sw.disabled === true);
a.click();
ok('opened during a change: a click sends nothing', a.hits.length === 0);
a.advance(3100);
ok('opened during a change: follows to the end', a.cond.textContent === '已停止' && a.sw.disabled === false && a.pending() === 0);

// ---------------------------------------------------------------- the names are read again before sending
a = page({ ctl: ctl('stopped'), page: line('stopped', '', '', { on: ON2, off: OFF2 }) });
a.click();
ok('old names on the page: the request goes out with the current one', a.hits.length === 1 && a.hits[0].u === 'luci-static/' + ON2 + '.htm');
ok('old names on the page: the page was read before the request', a.gets() >= 1);
a = page({ ctl: ctl('running'), page: '<html>login page, no data line</html>' });
a.click();
ok('page cannot be read (login over): nothing sent, said so', a.hits.length === 0 && a.cond.textContent === '沒有回應' && a.note.textContent === '點開關重新讀取' && a.sw.disabled === false && a.pending() === 0);
a = page({ ctl: ctl('running'), page: line('running', '', '', { off: ON }) });
a.click();
ok('page read again holds one name twice: treated as unreadable, nothing sent', a.hits.length === 0 && a.cond.textContent === '沒有回應');
a = page({ ctl: ctl('running'), page: line('running', '', '').replace('v:2', 'v:3') });
a.click();
ok('page read again is of another data version: nothing sent', a.hits.length === 0 && a.cond.textContent === '沒有回應');
a = page({ ctl: ctl('stopped'), page: line('running', '', '') });
a.click();
ok('already running when read again: nothing sent, state shown', a.hits.length === 0 && a.cond.textContent === '執行中' && a.sw.disabled === false && !has(a.tile, 'os-armor-err'));
a = page({ ctl: ctl('running'), page: (hits, now) => now < 1766270005000 ? line('stopping', '', '') : line('stopped', '', 'ok') });
a.click();
ok('a change already under way when read again: nothing sent, followed', a.hits.length === 0 && a.cond.textContent === '停止中' && a.sw.disabled === true);
a.advance(9100);
ok('a change already under way: ends by itself', a.cond.textContent === '已停止' && a.sw.disabled === false && a.pending() === 0);
a = page({ ctl: ctl('stopped', { p: 1 }), page: line('stopped', '', '', { b: 0, p: 1 }) });
a.keep();
ok('link: already kept off when read again: nothing sent', a.hits.length === 0 && a.cond.textContent === '已停用');

// ---------------------------------------------------------------- the "keep it off" link
a = page({ ctl: ctl('stopped', { p: 1 }), page: (hits) => hits.length ? line('stopped', used(hits[0]), 'ok', { b: 0, p: 1, on: ON2, off: OFF2 }) : line('stopped', '', '', { p: 1 }) });
a.keep();
ok('link: asks, then requests the file of "off"', a.asked.length === 1 && a.asked[0].indexOf('重開機後也維持停用') > 0 && a.hits.length === 1 && a.hits[0].u === 'luci-static/' + OFF + '.htm');
ok('link: hidden while the command runs', !shown(a) && a.sw.disabled === true);
a.advance(3100);
ok('link: afterwards kept off, link gone', a.cond.textContent === '已停用' && !shown(a) && a.sw.disabled === false);
a = page({ ctl: ctl('stopped', { p: 1 }), confirm: false });
a.keep();
ok('link: declined, nothing sent', a.hits.length === 0);
a = page({ ctl: ctl('running', { p: 1 }) });
a.keep();
ok('link: does nothing where it is not offered (running)', a.hits.length === 0 && a.asked.length === 0);
a = page({ ctl: ctl('stopped', { p: 0 }) });
a.keep();
ok('link: does nothing where it is not offered (run from RAM)', a.hits.length === 0 && a.asked.length === 0);
a = page({ ctl: ctl('running', { p: 1 }), page: line('running', '', '', { p: 1 }) });
a.click(); a.keep();
ok('link: does nothing while a command is pending', a.hits.length === 1);

ok('in all of the above, every request was a GET without a body', others === 0);

// ---------------------------------------------------------------- the styles that go with it
const css = fs.readFileSync(path.join(ROOT, 'skin', 'orbi-skin.css'), 'latin1');
const sec = (() => { const i = css.indexOf('/* ---- Home page: Armor tile'); const j = css.indexOf('/* ----', i + 10); return i < 0 ? '' : css.slice(i, j < 0 ? css.length : j); })();
const rule = (sel) => { const i = sec.indexOf('\n' + sel + '{'); return i < 0 ? '' : sec.slice(i + sel.length + 2, sec.indexOf('}', i)); };
ok('css: Armor section found', sec.length > 0);
ok('css: nothing in the tile is laid over something else', sec.indexOf('position:absolute') < 0 && sec.indexOf('position:fixed') < 0);
ok('css: status box is a two-row grid that fits the tile', /display:grid/.test(rule('#armor[data-os-ctl] #armor_stat')) && /grid-template-rows:24px 18px/.test(rule('#armor[data-os-ctl] #armor_stat')) && /height:48px!important/.test(rule('#armor[data-os-ctl] #armor_stat')) && /top:143px!important/.test(rule('#armor[data-os-ctl] #armor_stat')));
ok('css: the stock inline line-height is overridden', /line-height:1\.25!important/.test(rule('#armor[data-os-ctl] #armor_stat')));
ok('css: state row 1, switch beside it, note row 2 across', /grid-row:1/.test(rule('#armor[data-os-ctl] #Armor-status')) && /grid-column:2;grid-row:1/.test(rule('#armor[data-os-ctl] button.os-armor-sw')) && /grid-column:1\/-1;grid-row:2/.test(rule('#armor[data-os-ctl] .os-armor-hint')));
ok('css: long texts are cut with dots, not wrapped', /text-overflow:ellipsis/.test(rule('#armor[data-os-ctl] #Armor-condition')) && /text-overflow:ellipsis/.test(rule('#armor[data-os-ctl] .os-armor-note')));

console.log(pass + ' passed, ' + fail + ' failed');
process.exit(fail ? 1 : 0);

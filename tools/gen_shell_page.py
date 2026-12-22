"""Writes skin/page-shell.html: the shell page script with its zh-TW texts as \\uXXXX
escapes, so the file stays ASCII.  Edit the texts or the script here, then run:

  python -I tools/gen_shell_page.py
"""
import os, sys

TEXT = {
    "tail": "後登出",
    "paused": "暫停登出計時",
    "leaving": "登出中",
    "tip": "閒置 {m} 分鐘後自動登出。操作頁面會重新計時，點這裡也可以延長。",
    "tipPaused": "韌體更新、備份還原或重新啟動進行中，暫停自動登出。",
    "tipLoose": "（路由器沒有確認延長，時間僅供參考）",
    "label": "自動登出倒數",
    "popH": "即將自動登出",
    "popA": "閒置時間快到了，還有 ",
    "popB": " 秒就會登出。",
    "popGo": "繼續使用",
    "wBar": "進度",
    "wLeft": "約剩 ",
    "wMin": " 分鐘",
    "wSec": " 秒",
    "wSoon": "即將完成",
    "wDone": "即將完成，等候路由器回應…",
}

JS = r'''<script>
/* orbi-skin: shell page (the frame around every admin page).
   1. Account area, right side of the header: the time left until the automatic
      log-out, the language list and the log-out button in one row on the line of
      the BASIC / ADVANCED tabs; the firmware version stays above it.
   2. Session countdown. The router ends a web login after a set idle time
      (its "http_timeout" setting, written in below by orbi-skin.sh). This counts
      the same time from the last real key press, click, wheel or touch in the
      shell or in the page frame, shows it, and opens the stock log-out page
      (LGO_logout.htm) when it runs out. When there was activity it tells the
      router so through the firmware's own ajax/extend_access_time entry, shortly
      before the router's own limit would pass, as the stock timeout script does.
      Nothing is sent without real user input, so an unattended page still times
      out. Paused on firmware update, backup/restore and reboot pages, and on
      any page that shows a progress bar (whatever address it was served from).
   3. Loading card. Stock hides the page frame while the next page loads but,
      on the way into ADVANCED, shows nothing in its place, and the first two
      pages that arrive there (ADVANCED_home.htm, ADVANCED_home1.htm) are only
      relays. Whenever stock hides a frame this keeps the loading card up, and
      keeps it through the relays until the real page is there.
   4. Wait pages (reboot, "updating settings", ...). Stock draws their progress
      as a text field filling up with "|" characters. This reads that field
      once a second and shows a real bar with a percentage and the time left in
      its place; the field itself stays in the form, untouched and unseen. The
      styles are put into the wait page as a style element (most of these
      pages load no stylesheet at all). Pages that re-send themselves every
      few seconds (WPS, firmware check) are left as they are.
   Text only (no innerHTML), same-origin requests only, nothing stored. */
(function () {
  if (window.top !== window) return;
  var T = __TEXT__;
  var MIN = parseInt('@OS_TIMEOUT_MIN@', 10);
  if (!(MIN >= 1 && MIN <= 120)) MIN = 5;
  var LIMIT = MIN * 60, MARGIN = 10, SPAN = LIMIT - MARGIN, LEAD = Math.min(90, Math.floor(LIMIT / 3));
  var WARN = Math.min(60, Math.floor(SPAN / 3)), LAST = Math.min(15, Math.floor(WARN / 2));
  var HOLD = /(upg|upgrad|backup|restor|reboot|progress|wait|^BAK_|^DIG_)/i;
  var RELAY = /^ADVANCED_home1?\.htm$/i;
  var FONT = '"Segoe UI","Microsoft JhengHei UI","Microsoft JhengHei","PingFang TC","Noto Sans TC",system-ui,-apple-system,Arial,sans-serif';
  var WCSS = '.os-wait-src{position:absolute!important;left:-9999px!important;width:1px!important;height:1px!important;overflow:hidden!important;opacity:0!important;pointer-events:none!important}' +
    'html.os-wait-bare,html.os-wait-bare body{background:transparent!important}' +
    'html.os-wait-bare body{margin:0!important;padding:20px!important;font-family:' + FONT + '!important;color:#344054}' +
    '.os-wait-card{box-sizing:border-box;max-width:560px;padding:24px 26px 20px;background:#fff;border:1px solid #e4e7ec;border-radius:12px;box-shadow:0 1px 2px rgba(16,24,40,.05);font-family:' + FONT + '}' +
    '.os-wait-title{margin:0 0 18px;font-size:16px;font-weight:600;line-height:1.4;color:#18212f}' +
    '.os-prg{position:relative;height:8px;border-radius:99px;background:#e8ecf2;overflow:hidden}' +
    '.os-prg i{display:block;height:100%;width:0;min-width:8px;border-radius:99px;background:linear-gradient(90deg,#2563eb 0,#2563eb 35%,#6b9bf5 50%,#2563eb 65%,#2563eb 100%) 0 0/300% 100%;transition:width 1s linear;animation:os-wait-run 1.8s linear infinite}' +
    '.os-prg-meta{display:flex;justify-content:space-between;align-items:baseline;gap:12px;margin-top:10px;font-family:' + FONT + ';font-size:12.5px;line-height:1.4;color:#667085}' +
    '.os-prg-n{font-weight:600;color:#18212f;font-variant-numeric:tabular-nums}' +
    '.os-prg-inline{display:inline-block;vertical-align:middle;width:260px;max-width:100%;text-align:left}' +
    '@keyframes os-wait-run{from{background-position:100% 0}to{background-position:0 0}}' +
    '@media (prefers-reduced-motion:reduce){.os-prg i{animation:none;transition:none}}';
  var EV = ['mousedown', 'keydown', 'wheel', 'touchstart'], C = 2 * Math.PI * 8;
  var NS = 'http://www.w3.org/2000/svg';
  var base = Date.now(), lastAct = base, idleFrom = base, tried = base, sent = 0, busy = false, noApi = false, sync = 0, gone = false;
  var docs = [], upDoc = null, upUntil = 0, timer = null, relayT = null, ws = null;
  var chip, arc, timeEl, pop, popN, shownKey = '';

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text) e.appendChild(document.createTextNode(text));
    return e;
  }
  function two(n) { return (n < 10 ? '0' : '') + n; }
  function addClass(e, c) { if (e && (' ' + e.className + ' ').indexOf(' ' + c + ' ') < 0) e.className = (e.className ? e.className + ' ' : '') + c; }
  function delClass(e, c) { if (e) e.className = (' ' + e.className + ' ').replace(' ' + c + ' ', ' ').replace(/^\s+|\s+$/g, ''); }

  /* ---- activity ---- */
  function act(e) {
    if (gone || (e && e.isTrusted === false)) return;
    lastAct = idleFrom = Date.now();
    pump(lastAct);
    render(lastAct);
  }
  function onSubmit(e) {
    var f = e && e.target;
    if (f && /multipart/i.test(String(f.enctype || ''))) { upDoc = f.ownerDocument; upUntil = Date.now() + 1800000; }
  }
  function hook(doc) {
    var i;
    try {
      if (!doc || doc.__osAct) return;
      doc.__osAct = 1;
      for (i = 0; i < EV.length; i++) doc.addEventListener(EV[i], act, true);
      doc.addEventListener('submit', onSubmit, true);
    } catch (x) {}
  }
  function frames() {
    var fr = document.querySelectorAll('#page_contain iframe,#page_contain2 iframe'), i, j, d, sub, live = false;
    docs = [];
    for (i = 0; i < fr.length; i++) {
      try { d = fr[i].contentDocument; } catch (x) { d = null; }
      if (!d) continue;
      hook(d); wait(d); docs.push(d);
      if (ws && ws.d === d) live = true;
      try { sub = d.querySelectorAll('iframe,frame'); for (j = 0; j < sub.length; j++) hook(sub[j].contentDocument); } catch (x) {}
    }
    if (ws && !live) ws = null;
  }
  function nameOf(d) {
    try { return d && d.location ? String(d.location.pathname).split('/').pop() : ''; } catch (x) { return ''; }
  }
  /* the basic and the advanced pane each have a frame; work in either one counts */
  function held(now) {
    var i, h = false, up = false;
    for (i = 0; i < docs.length; i++) {
      if (HOLD.test(nameOf(docs[i])) || docs[i].__osWaitPage === 1) h = true;
      if (docs[i] === upDoc) up = true;
    }
    if (upUntil && (now > upUntil || (!up && !h))) upUntil = 0;
    return h || upUntil > 0;
  }

  /* ---- telling the router about activity (stock entry, stock parameter) ---- */
  function pump(now) {
    /* only for activity the router has not been told about, once per such activity */
    if (busy || noApi || gone || lastAct <= base || lastAct <= tried) return;
    if (now < base + (LIMIT - LEAD) * 1000) return;
    if (now - sent < (sync < 0 ? 30000 : 5000)) return;
    var at = lastAct, x = new XMLHttpRequest();
    busy = true; sent = now; tried = at;
    x.open('POST', 'ajax/extend_access_time', true);
    x.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
    x.onreadystatechange = function () {
      if (x.readyState !== 4) return;
      busy = false;
      if (x.status === 200 && /^\s*success\s*$/.test(x.responseText || '')) { base = at; sync = 1; }
      else { sync = -1; if (x.status === 404) noApi = true; }
    };
    x.send('web_time_last_access=' + Math.max(0, Math.round((now - at) / 1000)));
  }

  /* ---- display ---- */
  function render(now) {
    if (!chip || gone) return;
    var hold = held(now), left, key, m, s;
    if (hold) idleFrom = now;      /* display only: a paused page sends nothing to the router */
    left = Math.max(0, Math.ceil((idleFrom + SPAN * 1000 - now) / 1000));
    key = hold ? 'hold' : String(left) + (sync < 0 ? 'x' : '');
    if (key === shownKey) return;
    shownKey = key;
    m = Math.floor(left / 60); s = left % 60;
    timeEl.textContent = hold ? T.paused : (sync < 0 ? '\u2248 ' : '') + two(m) + ':' + two(s);
    arc.setAttribute('stroke-dashoffset', String(hold ? 0 : C * (1 - left / SPAN)));
    chip.className = 'os-sess' + (hold ? ' os-paused' : left <= LAST ? ' os-last' : left <= WARN ? ' os-warn' : '');
    chip.title = hold ? T.tipPaused : T.tip.replace('{m}', String(MIN)) + (sync < 0 ? T.tipLoose : '');
    popN.textContent = String(left);
    pop.className = 'os-sess-pop' + (!hold && left <= WARN ? ' os-open' : '');
  }
  function tick() {
    if (gone) return;
    var now = Date.now();
    frames();
    if (!held(now) && now >= idleFrom + SPAN * 1000) { leave(); return; }
    pump(now);
    render(now);
    paint(now);
  }
  function leave() {
    gone = true;
    clearInterval(timer);
    if (chip) { timeEl.textContent = T.leaving; chip.className = 'os-sess os-last'; pop.className = 'os-sess-pop'; }
    window.location.href = 'LGO_logout.htm#os-idle';   /* the mark only makes that page say why */
  }

  /* ---- loading card: up while stock keeps a frame hidden, and through the relay pages ---- */
  function isFrame(f) {
    return !!f && (f.id === 'page' || f.id === 'page2') && String(f.tagName).toUpperCase() === 'IFRAME';
  }
  function hold(f) {
    addClass(f, 'os-relay'); addClass(f.parentNode, 'os-hold');
    clearTimeout(relayT); relayT = setTimeout(release, 20000);
  }
  function release(f) {
    var a = f && f.parentNode ? [f, f.parentNode] : document.querySelectorAll('.os-hold,.os-relay'), i;
    for (i = 0; i < a.length; i++) { delClass(a[i], 'os-hold'); delClass(a[i], 'os-relay'); }
  }
  document.addEventListener('load', function (e) {
    var f = e.target, d = null, k, relay = false;
    if (!isFrame(f)) return;
    try {
      d = f.contentDocument; k = d && d.body ? d.body.children : null;
      relay = RELAY.test(nameOf(d)) || !!(k && k.length === 1 && String(k[0].tagName).toUpperCase() === 'IMG' && /(^|\s)cover-image(\s|$)/.test(k[0].className));
    } catch (x) {}
    if (relay) hold(f); else { release(f); wait(d); paint(Date.now()); }
  }, true);
  function watch() {
    var i, box, mo;
    if (typeof MutationObserver === 'undefined') return;
    mo = new MutationObserver(function (list) {
      var j, f;
      for (j = 0; j < list.length; j++) {
        f = list[j].target;
        if (isFrame(f) && f.style && f.style.visibility === 'hidden' && (' ' + f.className + ' ').indexOf(' os-relay ') < 0) hold(f);
      }
    });
    for (i = 0; i < 2; i++) {
      box = document.getElementById(i ? 'page_contain2' : 'page_contain');
      if (box) mo.observe(box, { attributes: true, subtree: true, attributeFilter: ['style'] });
    }
  }

  /* ---- wait pages: a real progress bar in place of the field of "|" characters ---- */
  function mk(d, tag, cls) {
    var e = d.createElement(tag);
    if (cls) e.className = cls;
    return e;
  }
  function wait(d) {
    var w, inp, f, p, cs, mode, tbl = null, h1, bare, st, bar, fill, num, eta, meta, box, title = null, src;
    try {
      if (!d || d.__osWaitSeen || !d.body || d.readyState === 'loading') return;
      d.__osWaitSeen = 1;
      inp = d.querySelector('input[name="progress"]');
      if (!inp) return;
      d.__osWaitPage = 1;
      w = d.defaultView; f = inp.form;
      if (!w || !f || (f.elements && f.elements.pgbarcount) || String(inp.type).toLowerCase() !== 'text') return;
      mode = (' ' + inp.parentNode.className + ' ').indexOf(' progress-container ') >= 0 ? 'w' :
             (typeof w.maxchars === 'number' && w.maxchars > 0 && typeof w.pchar === 'string' && w.pchar.length > 0) ? 'c' : '';
      if (!mode) return;
      for (p = inp.parentNode; p && p !== d.body && p.nodeType === 1; p = p.parentNode) {
        cs = w.getComputedStyle(p);
        if (cs && (cs.visibility === 'hidden' || cs.display === 'none')) return;
        if (!tbl && String(p.tagName).toUpperCase() === 'TABLE') tbl = p;
      }
      h1 = tbl ? tbl.querySelector('h1') : null;
      bare = !!h1 && tbl.querySelectorAll('input:not([type="hidden"]),button,select,textarea,a,img').length === 1 && !d.querySelector('link[rel~="stylesheet"]');
      st = mk(d, 'style', ''); st.appendChild(d.createTextNode(WCSS)); (d.head || d.documentElement).appendChild(st);
      bar = mk(d, 'div', 'os-prg'); fill = mk(d, 'i', ''); bar.appendChild(fill);
      bar.setAttribute('role', 'progressbar'); bar.setAttribute('aria-valuemin', '0'); bar.setAttribute('aria-valuemax', '100'); bar.setAttribute('aria-label', T.wBar);
      num = mk(d, 'span', 'os-prg-n'); eta = mk(d, 'span', 'os-prg-eta');
      meta = mk(d, 'div', 'os-prg-meta'); meta.appendChild(num); meta.appendChild(eta);
      if (bare) {
        box = mk(d, 'div', 'os-wait-card'); title = mk(d, 'p', 'os-wait-title');
        box.appendChild(title); box.appendChild(bar); box.appendChild(meta);
        tbl.parentNode.insertBefore(box, tbl); addClass(tbl, 'os-wait-src'); addClass(d.documentElement, 'os-wait-bare');
      } else {
        box = mk(d, 'span', 'os-prg-inline'); box.appendChild(bar); box.appendChild(meta);
        src = mode === 'w' ? inp.parentNode : inp;
        src.parentNode.insertBefore(box, src.nextSibling); addClass(src, 'os-wait-src');
      }
      ws = { d: d, w: w, inp: inp, mode: mode, fill: fill, num: num, eta: eta, bar: bar, h1: title ? h1 : null, title: title, t0: 0, r0: 0, r: -1, txt: null };
    } catch (x) {}
  }
  function paint(now) {
    var s = ws, r, n, left, t;
    if (!s) return;
    try {
      r = s.mode === 'w' ? parseFloat(s.inp.style.width) / 100 : String(s.inp.value || '').length / (s.w.maxchars * s.w.pchar.length);
      if (!(r >= 0)) r = 0;
      if (r > 1) r = 1;
      if (!s.t0 || r < s.r - 0.001) { s.t0 = now; s.r0 = r; }      /* first look, or the bar started over */
      s.r = r;
      if (s.h1) { t = String(s.h1.textContent || '').replace(/^\s+|\s+$/g, ''); if (t !== s.txt) { s.txt = t; s.title.textContent = t; s.title.style.display = t ? '' : 'none'; } }
      n = Math.floor(r * 100 + 0.0001);
      s.fill.style.width = (Math.round(r * 1000) / 10) + '%';
      s.num.textContent = n + '%';
      s.bar.setAttribute('aria-valuenow', String(n));
      left = (r < 1 && r - s.r0 >= 0.04 && now - s.t0 >= 3000) ? (1 - r) * (now - s.t0) / (r - s.r0) / 1000 : -1;
      s.eta.textContent = r >= 1 ? T.wDone : left < 0 ? '' : left < 5 ? T.wSoon :
                          left < 60 ? T.wLeft + (Math.ceil(left / 5) * 5) + T.wSec : T.wLeft + Math.ceil(left / 60) + T.wMin;
    } catch (x) {}
  }

  /* ---- build ---- */
  function start() {
    var top = document.getElementById('top'), out = document.getElementById('logout'), ver = document.getElementById('firm_version');
    var lang = document.getElementById('lang_menu_li'), row, svg, c1, i, go;
    if (!top || !out || !ver || !out.parentNode || (' ' + top.className + ' ').indexOf(' os-hdr ') >= 0) return;
    row = el('div', 'os-acct-row');
    chip = el('button', 'os-sess'); chip.type = 'button'; chip.setAttribute('aria-label', T.label);
    svg = document.createElementNS(NS, 'svg'); svg.setAttribute('class', 'os-ring'); svg.setAttribute('viewBox', '0 0 20 20'); svg.setAttribute('aria-hidden', 'true');
    c1 = document.createElementNS(NS, 'circle'); c1.setAttribute('class', 'os-track');
    arc = document.createElementNS(NS, 'circle'); arc.setAttribute('class', 'os-arc'); arc.setAttribute('stroke-dasharray', String(C));
    for (i = 0; i < 2; i++) { [c1, arc][i].setAttribute('cx', '10'); [c1, arc][i].setAttribute('cy', '10'); [c1, arc][i].setAttribute('r', '8'); }
    svg.appendChild(c1); svg.appendChild(arc);
    timeEl = el('span', 'os-time');
    chip.appendChild(svg); chip.appendChild(timeEl); chip.appendChild(el('span', 'os-tail', T.tail));
    row.appendChild(chip);
    if (lang) row.appendChild(lang);
    row.appendChild(out);
    top.appendChild(row);
    pop = el('div', 'os-sess-pop'); pop.setAttribute('role', 'status');
    pop.appendChild(el('p', 'os-pop-h', T.popH));
    go = el('p', 'os-pop-b', T.popA); popN = el('span', 'os-pop-n'); go.appendChild(popN); go.appendChild(document.createTextNode(T.popB));
    pop.appendChild(go);
    go = el('button', '', T.popGo); go.type = 'button'; pop.appendChild(go);
    document.body.appendChild(pop);
    addClass(top, 'os-hdr');
    hook(document);
    watch();
    document.addEventListener('visibilitychange', tick, false);
    timer = setInterval(tick, 1000);
    tick();
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start, false); else start();
})();
</script>
'''


def esc(s):
    return "".join(c if ord(c) < 128 else "\\u%04x" % ord(c) for c in s)


def main():
    obj = "{\n" + ",\n".join("    %s: '%s'" % (k, esc(v)) for k, v in TEXT.items()) + "\n  }"
    out = JS.replace("__TEXT__", obj)
    assert all(ord(c) < 128 for c in out) and "<%" not in out and "innerHTML" not in out.split("*/", 1)[1]
    dst = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "skin", "page-shell.html")
    open(dst, "w", encoding="ascii", newline="\n").write(out)
    print("wrote", os.path.normpath(dst), len(out))


main()

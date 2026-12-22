// Checks for skin/page-DEV_device2.html. See device-page.html for how to run.
// Everything here talks to the local stand-in server only (tools/skin_preview_server.py).
(async function () {
  var out = document.getElementById('out'), frame = document.getElementById('f');
  var withVariants = /[?&]variants=1/.test(location.search);
  var seq = 0, pass = 0, fails = [], failFast = false;
  function Stop(m) { this.message = m; }
  function Broken(m) { this.message = m; }
  function ok(name, cond) {
    if (cond) { pass++; return; }
    fails.push(name);
    if (failFast) throw new Stop(name);
  }
  function eq(name, got, want) { ok(name + ' (got ' + JSON.stringify(got) + ', want ' + JSON.stringify(want) + ')', JSON.stringify(got) === JSON.stringify(want)); }
  function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  async function until(fn, ms) {
    var end = Date.now() + ms;
    while (Date.now() < end) { try { if (fn()) return true; } catch (e) {} await sleep(40); }
    return false;
  }
  async function set(o) { return (await fetch('/__scenario?' + new URLSearchParams(o))).json(); }
  function D() { return frame.contentDocument; }
  function W() { return frame.contentWindow; }
  function vis(e) { return !!(e && e.offsetParent !== null); }
  function all(sel, root) { return [].slice.call((root || D()).querySelectorAll(sel)); }
  function rows() { return all('#device_table > tbody > tr'); }
  function nameOf(tr) { return tr.querySelector('span[name=rule_device_name]').textContent; }
  function shown() { return rows().filter(vis).map(nameOf); }
  function row(n) { return rows().filter(function (r) { return nameOf(r) === n; })[0]; }
  function net(n) { var e = row(n).querySelector('.os-dv-net'); return e.textContent + ' ' + e.className.replace('os-dv-net ', ''); }
  function band(n) { var e = row(n).querySelector('.os-dv-band'); return e.textContent + ' ' + e.className.replace('os-dv-band os-ac-tag ', ''); }
  function chip(label) { return all('.os-ac-chip').filter(function (b) { return b.firstChild.nodeValue === label; })[0]; }
  function chips() { return all('.os-ac-chip').filter(vis).map(function (b) { return b.firstChild.nodeValue + ' ' + b.querySelector('b').textContent + (/(^| )os-on( |$)/.test(b.className) ? ' *' : ''); }); }
  function tiles() { return all('.os-dv-tile').filter(vis).map(function (t) { return t.querySelector('.os-dv-k').textContent + ' ' + t.querySelector('.os-dv-v').textContent + (/os-dv-some/.test(t.className) ? ' !' : ''); }); }
  function count() { return D().querySelector('.os-ac-count').textContent; }
  function heads() { return all('#device_table thead th').filter(vis).map(function (h) { return h.id; }); }
  function settled() { var j = W().deviceUpdateJob; return j.queue.length === 0 && !j.running; }
  async function tick() { await sleep(220); }                       // the script waits 80 ms after a change
  async function click(label) { chip(label).click(); await sleep(30); }
  async function type(text) {
    var q = D().querySelector('input.os-ac-q');
    q.value = text;
    q.dispatchEvent(new (W().Event)('input', { bubbles: true }));
    await sleep(30);
  }
  async function load(o, expect) {
    await set(o);
    await new Promise(function (res) { frame.onload = res; frame.src = '/DEV_device2.htm?t=' + (++seq); });
    if (!D().getElementById('device_table')) throw new Broken('page not served: ' + (D().body ? D().body.textContent.slice(0, 200) : ''));
    await until(function () { return D().querySelector('.os-ac-count'); }, 3000);
    if (expect != null) await until(function () { return rows().length === expect && settled(); }, 8000);
    await tick();
  }
  async function poll(o, cond) {
    await set(o);
    await new Promise(function (res) { W().queryDevicesStatus(res); setTimeout(res, 4000); });
    await until(function () { return settled() && (!cond || cond()); }, 5000);
    await tick();
  }

  async function suite() {
    // ---- the usual list, access control on ----
    await load({ name: 'base', acl: '1', }, 14);
    ok('bar built once', all('.os-dv-tiles').length === 1 && all('.os-dv-bar').length === 1 && all('.os-dv-foot').length === 1 && all('.os-dv-none').length === 1);
    eq('rows', rows().length, 14);
    ok('one network tag and one band label per row', rows().every(function (r) { return all('.os-dv-net', r).length === 1 && all('.os-dv-band', r).length === 1; }));
    ok('tags hold text only', all('.os-dv-net, .os-dv-band').every(function (e) { return e.children.length === 0; }));
    eq('tiles', tiles(), ['連線中 14', '主網路 6', '訪客網路 8', '已封鎖 0']);
    eq('chips', chips(), ['全部 14 *', '主網路 6', '訪客 8', '有線 1', '2.4GHz 10', '5GHz 3', '6GHz 2']);
    eq('count line', count(), '顯示 14 台，共 14 台');
    ok('hint tells the refresh time', D().querySelector('.os-dv-hint').textContent.indexOf('每 10 秒自動更新') === 0);
    eq('columns shown', heads(), ['devNameColumn', 'ipColumn', 'macColumn', 'connTypeColumn']);
    ok('stock band text and picture hidden', rows().every(function (r) { return !vis(r.querySelector('span[name=rule_conn_type]')) && !vis(r.querySelector('img.conn_icon')); }));
    ok('stock text still in the page', row('Phone').querySelector('span[name=rule_conn_type]').textContent === '5GHz + 6GHz');
    eq('Phone', [net('Phone'), band('Phone')], ['主 os-n-main', '5GHz + 6GHz os-b-6']);
    eq('Laptop', band('Laptop-with-a-rather-long-name-to-see-the-cut'), '有線 os-b-w');
    eq('Console', band('Console'), '2.4GHz os-b-24');
    eq('TV box', band('TV box'), '5GHz os-b-5');
    eq('Vacuum', [net('Vacuum'), band('Vacuum')], ['訪客 os-n-guest', '2.4GHz + 5GHz os-b-5']);
    ok('no-match note hidden', !vis(D().querySelector('.os-dv-none')));

    await click('訪客');
    eq('guest chip: rows', shown(), ['Air purifier', 'Desk lamp', 'TV', 'Washer', 'Plug', 'Dehumidifier', 'Fan x & co', 'Vacuum']);
    eq('guest chip: count line', count(), '顯示 8 台，共 14 台');
    ok('guest chip: marked', /os-on/.test(chip('訪客').className) && !/os-on/.test(chip('全部').className));
    eq('guest chip: tiles unchanged', tiles(), ['連線中 14', '主網路 6', '訪客網路 8', '已封鎖 0']);
    await click('5GHz');
    eq('5GHz chip', shown(), ['Phone', 'TV box', 'Vacuum']);
    await click('2.4GHz');
    eq('2.4GHz chip', shown().length, 10);
    await click('6GHz');
    eq('6GHz chip', shown(), ['Phone', 'Tablet']);
    await click('有線');
    eq('wired chip', shown(), ['Laptop-with-a-rather-long-name-to-see-the-cut']);
    await click('主網路');
    eq('main chip', shown().length, 6);
    await click('全部');
    eq('all chip', shown().length, 14);

    await type('192.168.2.1');
    eq('search by address', shown().length, 8);
    await type('  02:00:00:00:00:03 ');
    eq('search by hardware address', shown(), ['Laptop-with-a-rather-long-name-to-see-the-cut']);
    await type('LAPTOP');
    eq('search ignores case', shown().length, 1);
    await type('zzz-nothing');
    eq('search without a match', shown(), []);
    ok('no-match note shown', vis(D().querySelector('.os-dv-none')));
    eq('no-match count line', count(), '顯示 0 台，共 14 台');
    await click('訪客');
    await type('tv');
    eq('chip and search together', shown(), ['TV']);
    await type('');
    await click('全部');
    ok('no-match note hidden again', !vis(D().querySelector('.os-dv-none')) && shown().length === 14);

    var q = D().querySelector('input.os-ac-q');
    var ev = new (W().KeyboardEvent)('keydown', { key: 'Enter', keyCode: 13, bubbles: true, cancelable: true });
    q.dispatchEvent(ev);
    ok('Enter in the search box is stopped', ev.defaultPrevented);
    ok('search box is not a form field', !q.name);
    await sleep(150);
    eq('nothing was sent so far', (await (await fetch('/__posts')).json()).length, 0);

    // a refresh with the same list: the stock script rewrites its rows, ours must not write at all
    var mine = 0, others = 0;
    var mo = new (W().MutationObserver)(function (list) {
      list.forEach(function (m) {
        var n = m.target.nodeType === 3 ? m.target.parentNode : m.target;
        var cls = n && typeof n.className === 'string' ? n.className : '';
        var added = [].some.call(m.addedNodes || [], function (a) { return a.nodeType === 1 && /os-dv-/.test(String(a.className)); });
        if (added || (m.type !== 'attributes' && /os-dv-(net|band|v|k)|os-ac-(chip|count)/.test(cls)) ||
          (m.type === 'attributes' && /os-/.test(cls + ' ' + (m.oldValue || '')) && cls !== (m.oldValue || ''))) mine++; else others++;
      });
    });
    mo.observe(D().body, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['class'], attributeOldValue: true });
    await poll({ name: 'base' });
    await poll({ name: 'base' });
    mo.disconnect();
    ok('the stock refresh did rewrite rows (' + others + ')', others > 20);
    eq('our parts untouched by a refresh of the same list', mine, 0);
    ok('still one tag and one label per row', rows().every(function (r) { return all('.os-dv-net', r).length === 1 && all('.os-dv-band', r).length === 1; }));

    // sorting by a column keeps working
    D().getElementById('connTypeColumn').click();
    await tick();
    ok('sorted by connection: main rows first, then guest', shown().length === 14 && shown().slice(0, 6).every(function (n) { return /os-n-main/.test(net(n)); }));
    ok('still one tag per row after sorting', rows().every(function (r) { return all('.os-dv-net', r).length === 1 && all('.os-dv-band', r).length === 1; }));

    // the stock edit link still works: a click on the name sends the stock form
    row('Tablet').querySelector('.DeviceInfo').click();
    var posted = [];
    await until(function () { fetch('/__posts').then(function (r) { return r.json(); }).then(function (j) { posted = j; }); return posted.length > 0; }, 2000);
    ok('click on a name sends the stock edit form', posted.length === 1 && /devices\.cgi$/.test(posted[0].path) && posted[0].hid_mac === '02:00:00:00:00:02');
    await fetch('/__posts?clear=1');

    // ---- the list changes while the page is open ----
    await load({ name: 'base', acl: '1' }, 14);
    await click('訪客');
    await poll({ name: 'changed' }, function () { return !!row('Camera') && !row('Vacuum'); });
    eq('after a change: rows', rows().length, 14);
    eq('after a change: chosen chip kept', shown(), ['Air purifier', 'Desk lamp', 'TV', 'Washer', 'Plug', 'Dehumidifier', 'Fan x & co', 'Camera']);
    eq('after a change: tiles', tiles(), ['連線中 14', '主網路 5', '訪客網路 8', 'IoT 網路 1', '已封鎖 0']);
    eq('after a change: chips', chips(), ['全部 14', '主網路 5', '訪客 8 *', 'IoT 1', '有線 1', '2.4GHz 9', '5GHz 3', '6GHz 3']);
    eq('new guest row', [net('Camera'), band('Camera')], ['訪客 os-n-guest', '5GHz + 6GHz os-b-6']);
    eq('new IoT row', [net('Sensor'), band('Sensor')], ['IoT os-n-iot', '2.4GHz os-b-24']);
    await click('IoT');
    eq('IoT chip', shown(), ['Sensor']);
    await poll({ name: 'base' }, function () { return !row('Sensor'); });
    eq('a chip that vanished gives way to "all"', [shown().length, chips()[0]], [14, '全部 14 *']);
    ok('IoT tile gone again', tiles().join().indexOf('IoT') < 0);

    // ---- a blocked device (the stock page reads that state when it loads) ----
    await load({ name: 'changed', acl: '1' }, 14);
    eq('blocked: tiles', tiles(), ['連線中 14', '主網路 5', '訪客網路 8', 'IoT 網路 1', '已封鎖 1 !']);
    eq('blocked: chips', chips(), ['全部 14 *', '主網路 5', '訪客 8', 'IoT 1', '有線 1', '2.4GHz 9', '5GHz 3', '6GHz 3', '已封鎖 1']);
    ok('blocked: status column back', heads().length === 5 && vis(D().querySelector('#device_table thead th')));
    eq('blocked: only that row is marked', all('#device_table [name=rule_status]').filter(vis).map(function (s) { return s.className; }), ['acl_blocked']);
    await click('已封鎖');
    eq('blocked chip', shown(), ['Tablet']);

    // ---- devices on a satellite ----
    await load({ name: 'mesh', acl: '1' }, 14);
    ok('with a satellite the Orbi column shows', heads().indexOf('connOrbiColumn') >= 0 && vis(row('TV').querySelector('span[name=rule_connected_orbi]')));
    eq('satellite list untouched', all('#satellite_table > tbody > tr').length, 1);
    ok('no tags outside the device list', all('#satellite_table .os-dv-net, #satellite_table .os-dv-band').length === 0);

    // ---- connection pictures this script does not know ----
    await load({ name: 'odd', acl: '1' }, 4);
    eq('unknown picture, band in the text', band('Unknown band'), 'Something 5GHz new os-b-5');
    eq('unknown picture, wired in the text', band('Unknown wired'), '有線 os-b-w');
    eq('unknown picture, no clue', band('No clue'), 'Mystery os-b-x');
    eq('text with markup characters stays text', band('Markup'), 'Odd <i>5GHz</i> type os-b-5');
    ok('no element was made from it', all('.os-dv-net, .os-dv-band').every(function (e) { return e.children.length === 0; }));
    eq('odd: chips', chips(), ['全部 4 *', '主網路 4', '訪客 0', '有線 1', '2.4GHz 0', '5GHz 2', '6GHz 0']);

    // ---- access control off ----
    await load({ name: 'plain', acl: '0' }, 14);
    eq('access control off: tiles', tiles(), ['連線中 14', '主網路 6', '訪客網路 8']);
    eq('access control off: columns', heads(), ['devNameColumn', 'ipColumn', 'macColumn', 'connTypeColumn']);
    await load({ name: 'base', acl: '0' }, 14);
    eq('access control off, states sent anyway: tiles', tiles(), ['連線中 14', '主網路 6', '訪客網路 8']);

    // ---- an empty list ----
    await load({ name: 'empty', acl: '1' }, null);
    eq('empty: waiting at first', [count(), tiles()[0]], ['讀取中…', '連線中 –']);
    await until(function () { return count() !== '讀取中…'; }, 9500);
    eq('empty: said so after a while', [count(), tiles()], ['顯示 0 台，共 0 台', ['連線中 0', '主網路 0', '訪客網路 0', '已封鎖 0']]);
    ok('empty: no no-match note', !vis(D().querySelector('.os-dv-none')));
  }

  async function run(variant, fast) {
    pass = 0; fails = []; failFast = fast;
    await set({ name: 'base', acl: '1', variant: variant });
    await fetch('/__posts?clear=1');
    var broken = '';
    try { await suite(); } catch (e) {
      if (e instanceof Broken) broken = e.message;
      else if (!(e instanceof Stop)) fails.push('exception: ' + (e && e.message));
    }
    return { pass: pass, fails: fails.slice(), broken: broken };
  }

  var lines = [], res = { done: false };
  window.__results = res;
  function show() { out.textContent = lines.join('\n'); }
  var t0 = Date.now();
  var base = await run('', false);
  res.pass = base.pass; res.fails = base.fails; res.broken = base.broken;
  lines.push('checks: ' + base.pass + ' passed, ' + base.fails.length + ' failed' + (base.broken ? ' - ' + base.broken : '') + ' (' + Math.round((Date.now() - t0) / 1000) + ' s)');
  base.fails.forEach(function (f) { lines.push('  FAIL ' + f); });
  show();
  if (withVariants && !base.fails.length && !base.broken) {
    var names = (await set({})).variants, missed = [], invalid = [];
    res.variants = names.length; res.caught = {};
    for (var i = 0; i < names.length; i++) {
      var r = await run(names[i], true);
      if (r.broken) invalid.push(names[i] + ': ' + r.broken);
      else if (!r.fails.length) missed.push(names[i]);
      else res.caught[names[i]] = r.fails[0];
      lines.push((r.broken ? 'INVALID  ' : r.fails.length ? 'caught   ' : 'NOT CAUGHT ') + names[i] + (r.fails.length ? '  <- ' + r.fails[0].slice(0, 90) : ''));
      show();
    }
    res.missed = missed; res.invalid = invalid;
    lines.push('faults: ' + names.length + ', not caught: ' + missed.length + ', invalid: ' + invalid.length + ' (' + Math.round((Date.now() - t0) / 1000) + ' s in all)');
  }
  await set({ name: 'base', acl: '1', variant: '' });
  res.done = true;
  show();
})();

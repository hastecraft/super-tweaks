// What the Super Auction House pictures share: the money format, tables and columns as S.Kit draws them (Kit.lua).
const SMALL = 10; // GameFontNormalSmall
const pad = n => String(n).padStart(2, '0');
// K.Money: every unit from the largest down, in colored letters.
function money(copper) {
  copper = Math.floor(Math.abs(copper) + 0.5);
  const g = Math.floor(copper / 10000), s = Math.floor(copper / 100) % 100, c = copper % 100;
  const G = '<b class="g">g</b>', S = '<b class="s">s</b>', C = '<b class="c">c</b>';
  if (g) return `${g.toLocaleString('en-US')}${G} ${pad(s)}${S} ${pad(c)}${C}`;
  return s ? `${s}${S} ${pad(c)}${C}` : `${c}${C}`;
}
// K.Percent.
function percent(change) {
  const p = Math.floor(Math.abs(change) * 100 + 0.5);
  return p === 0 ? '0%' : (change > 0 ? '+' : '-') + p + '%';
}
const pen = document.createElement('canvas').getContext('2d');
function textWidth(text, size) {
  pen.font = `${size}px Game`;
  return pen.measureText(text.replace(/<[^>]*>/g, '')).width;
}
const glyph = (art, size, style = '') => `<span class="glyph" style="--art:url(art/${art}.png);width:${size}px;height:${size}px;${style}"></span>`;
const pills = (names, on) => `<div class="pills">${names.map(n => `<span${n === on ? ' class="on"' : ''}>${n}</span>`).join('')}</div>`;
// K.Pills with its backdrop gliding from one choice to another, p of the way (W.Glide); lit: the one pointed at.
function glide(names, from, to, p, lit) {
  const w = names.map(n => Math.max(56, Math.floor(textWidth(n, 12) + 26))), x = n => w.slice(0, names.indexOf(n)).reduce((a, b) => a + b, 0);
  const mid = (a, b) => Math.round(a + (b - a) * p), width = n => w[names.indexOf(n)];
  return `<div class="pills glide"><i style="left:${mid(x(from), x(to))}px;width:${mid(width(from), width(to))}px"></i>`
    + names.map((n, i) => `<span style="width:${w[i]}px;${n === to ? 'color:var(--bright)' : n === lit ? 'color:var(--text)' : ''}">${n}</span>`).join('') + '</div>';
}
const at = (style, html, cls = '') => `<div class="abs ${cls}" style="${style}">${html}</div>`;

// K.Table with K.FitColumns' widths; exact: every width as the player dragged it. columns: { title, width | fill, right, icon(row), text(row), cls(row), sorted }. A row's pop is how strong its
// accent flash is (Render's rollAt).
function table(box, columns, rows, o = {}) {
  const width = box.w - 10, last = columns.length - 1;
  columns.forEach((c, i) => {
    c.need = Math.floor(textWidth(c.title.toUpperCase(), SMALL) + (i ? 8 : 12) + (i === last ? 12 : 8) + 18);
    if (!c.fill) c.w = o.exact ? c.width : Math.max(c.width, c.need);
  });
  const left = width - columns.reduce((n, c) => n + (c.fill ? 0 : c.w), 0), weight = columns.reduce((n, c) => n + (c.fill || 0), 0);
  let x = 0;
  for (const c of columns) { if (c.fill) c.w = Math.floor(left * c.fill / weight); c.x = x; x += c.w; }
  const span = (c, i) => [c.x + (i ? 8 : 12), c.w - (i ? 8 : 12) - (i === last ? 12 : 8)];
  let html = '<div class="th">';
  columns.forEach((c, i) => {
    const [l, w] = span(c, i), title = c.title.toUpperCase();
    html += `<div class="cell micro${c.right ? ' right' : ''}${c.sorted ? ' accent' : ''}" style="left:${l}px;width:${w}px;top:8px">${title}</div>`;
    if (c.sorted) html += `<div class="abs" style="left:${l + textWidth(title, SMALL) + 5}px;top:9px;line-height:0">${glyph('Chevron', 10, 'background:var(--accent);transform:rotate(-90deg)')}</div>`;
  });
  html += '</div><div class="body">';
  rows.forEach((r, n) => {
    html += `<div class="row${r.sel ? ' sel' : ''}${r.dim ? ' dim' : ''}" style="top:${n * 28}px">${r.pop ? `<div class="pop" style="opacity:${r.pop}"></div>` : ''}`;
    columns.forEach((c, i) => {
      let [l, w] = span(c, i);
      if (c.icon) {
        html += `<div class="ic" style="left:${l}px"><i style="background-image:url(art/${c.icon(r)}.jpg)"></i></div>`;
        l += 30; w -= 30;
      }
      html += `<div class="cell ${c.right ? 'right ' : ''}${c.cls ? c.cls(r) : ''}" style="left:${l}px;width:${w}px">${c.text(r)}</div>`;
    });
    html += '</div>';
  });
  html += '</div>';
  if (o.total) {
    const track = box.h - 33;
    html += `<div class="track"><div class="thumb" style="height:${Math.max(24, track * (box.h - 29) / (o.total * 28))}px"></div></div>`;
  }
  return `<div class="table" style="left:${box.x}px;top:${box.y}px;width:${box.w}px;height:${box.h}px">${html}</div>`;
}
// Anim.RollMoney and RollInt: a number counting to each of changes, [at, value], from what it shows then (Anim.lua).
function rolled(s, first, changes) {
  let seg = { at: -9, from: first, to: first };
  const now = t => Math.round(mix(seg.from, seg.to, outCubic((t - seg.at) / .52)));
  for (const [at, to] of changes) if (s >= at && to !== seg.to) seg = { at, from: now(at), to };
  return now(s);
}
// Writes an element only when it changed.
function put(e, html) { if (e.shown !== html) e.innerHTML = e.shown = html; }

// The whole window, 1060 by 633 units: inside its edge, and the gold in the title bar.
const W = 1058, H = 631, G = 10000, GOLD = 1284 * G + 3672;
const $ = id => document.getElementById(id);

// The tabs' places (Window.lua PlaceTabs), measured with the page's font once it's loaded.
function tabs() {
  let x = 32;
  return ['Desk', 'Buy', 'Upgrades', 'Sell', 'Auctions', 'Craft', 'Ledger'].map((name, i) => {
    const sep = name === 'Buy' || name === 'Ledger' ? x + 7 : 0;
    x = sep ? sep + 8 : x + (i ? 2 : 10);
    const tab = { name, sep, x, w: Math.floor(textWidth(name, 12) + 20) };
    x += tab.w;
    return tab;
  });
}
// The title bar (Window.lua Build, LayoutHeader): on, the tab that's up; from, the one the line under it glides from, p of
// the way (SyncTabBar); lit, the one pointed at.
function titleBar({ on, from = on, p = 1, lit, gold = GOLD }) {
  const all = tabs(), a = all.find(t => t.name === from), b = all.find(t => t.name === on), dot = 118 + textWidth(money(GOLD), 12) + 7;
  return '<div class="head">' + at('left:12px;top:10px;line-height:0', glyph('ah-logo', 20, 'background:var(--accent)'))
    + all.map(t => (t.sep ? `<div class="rule v" style="left:${t.sep}px;top:13px;height:14px"></div>` : '')
      + `<div class="tab" style="left:${t.x}px;width:${t.w}px;text-align:center;color:var(${t.name === on ? '--bright' : t.name === lit ? '--text' : '--muted'})">${t.name}</div>`).join('')
    + `<div class="abs" style="left:${Math.round(a.x + (b.x - a.x) * p) + 6}px;width:${Math.round(a.w + (b.w - a.w) * p) - 12}px;bottom:0;height:2px;background:var(--accent)"></div>`
    + at('right:14px;top:12px;line-height:0', glyph('ah-close', 16)) + at('right:46px;top:12px;line-height:0', glyph('Cog', 16))
    + at('right:80px;top:14px;line-height:0', glyph('Chevron', 12, 'transform:rotate(90deg)')) + '<div class="rule v" style="right:107px;top:13px;height:14px"></div>'
    + at('right:118px;top:13px', money(gold), 'bright') + at(`right:${dot}px;top:17px;width:6px;height:6px;border-radius:3px;background:var(--gain)`, '')
    + at(`right:${dot + 18}px;top:6px;width:244px;height:28px;border-radius:5px;background:var(--well);border:1px solid var(--input-rim);display:flex;align-items:center;padding:0 5px 0 9px`,
      glyph('Search', 13, 'background:var(--muted)') + '<span class="note" style="margin-left:7px">Search or run a command</span><span class="cap" style="margin-left:auto">Ctrl+K</span>') + '</div>';
}
// The bar along the bottom: what's going on, or the keys while nothing is (Win.Status).
const footer = status => `<div class="abs" style="left:0;right:0;bottom:0;height:32px;background:var(--titlebar)"><div class="rule" style="left:0;right:0;top:0"></div>`
  + at(`left:14px;top:10px;white-space:pre${status ? ';color:var(--text)' : ''}`, status || 'Ctrl+K Command  ·  Space Action  ·  Esc Back', 'note')
  + at('right:22px;top:5px;display:flex;align-items:center;gap:12px', '<span class="note">Scanned 12 minutes ago</span>'
    + `<div class="b" style="height:22px;padding-left:15px;gap:9px">Scan<span class="auto" style="width:28px">${glyph('ah-bolt', 10, 'background:var(--muted)')}</span></div>`)
  + at('right:5px;bottom:5px;line-height:0', glyph('Grip', 14)) + '</div>';

// The Desk (Desk.lua), with the preset picked and what's in the bags: still, what never changes; mapAt, the heatmap; screenerAt, the list under it.
function desk({ preset = 'Fair', bags = '18/21', worth = 236 * G + 4050 } = {}) {
  let h = '';

  // The 30 days (Desk.lua LedgerAnalytics): each day's net in gold, and what was spent and paid in fees over them all.
  const NET = [9.92, 0, 17.44, 30.8, 4.96, 0, 21.84, 43.92, 7.68, 2.48, 33.36, 14.56, 0, 57.92, 26.88, 7.12,
    19.6, 77.44, 12.24, 0, 37.76, 23.52, 9.36, 50.48, 94.88, 17.84, 4.64, 41.52, 113.88, 69.14];
  let cum = 0;
  const days = NET.map(n => { const net = Math.round(n * G); cum += net; return { net, cum }; });
  const SPENT = 846 * G + 1250, earned = cum + SPENT + 97 * G + 6418;
  const sold = '1,862 sold · ' + money(earned);

  // 1. The strip of figures (Build, Layout).
  const w = W - 36, col = [0, Math.floor(w * .28), Math.floor(w * .28) + Math.floor(w * .22)];
  col.push(col[2] + Math.floor(w * .25));
  const figure = (i, title, role, value, note, cls = '', noteCls = '') => {
    const l = 18 + col[i] + (i ? 12 : 0), top = 50;
    h += at(`left:${l}px;top:${top + 4}px`, title, 'micro') + at(`left:${l}px;top:${top + (i ? 20 : 17)}px`, value, role + ' ' + cls)
      + at(`left:${l}px;top:${top + 48}px`, note, 'note ' + noteCls);
    if (i) h += `<div class="rule v" style="left:${18 + col[i]}px;top:${top + 11}px;height:42px"></div>`;
  };
  figure(0, 'LIQUID GOLD', 'hero', money(GOLD), `Net worth ${money(2917 * G + 418)} (4 chars)`, '', 'gain');
  figure(1, 'EXPOSURE', 'kpi', money(412 * G + 7536), '6 sales in mail · 23 active', '', 'gain');
  figure(2, '30D P&amp;L', 'kpi', '+' + money(cum), sold, 'gain');
  figure(3, 'MARKET PULSE', 'kpi', '+3%', 'Scan 12m ago · 161 deals', 'gain', 'gain');
  { // K.Spark: the running total over the last 14 days.
    const v = days.slice(16).map(d => d.cum), lo = Math.min(...v), hi = Math.max(...v);
    const p = v.map((n, i) => [i * 58 / (v.length - 1), 21 - (n - lo) / (hi - lo) * 20]);
    h += `<svg class="abs" style="left:${18 + col[3] - 70}px;top:68px;overflow:visible" width="58" height="22"><polyline points="${p.join(' ')}" fill="none" stroke="var(--gain)" stroke-width="1.2"/><rect x="${p.at(-1)[0] - 1.5}" y="${p.at(-1)[1] - 1.5}" width="3" height="3" fill="var(--gain)"/></svg>`;
  }
  h += `<div class="rule" style="left:18px;right:18px;top:122px"></div>`;

  // 2. The action bar.
  const fit = (text, least) => Math.max(least, Math.floor(textWidth(text, 12) + 30));
  const button = (text, least, cls = '') => `<div class="b ${cls}" style="width:${fit(text, least)}px">${text}</div>`;
  h += at('left:18px;top:131px;display:flex;gap:8px;align-items:center', button('Post Scan', 92, 'primary') + pills(['Quick', 'Fair', 'Patient', 'Protected'], preset)
    + `<span class="note" style="margin-left:2px;color:var(--text);white-space:pre">${bags} bags  ·  ${money(worth)}</span>`);
  h += at('right:18px;top:131px;display:flex;gap:6px', button('Cancel Scan', 96) + button('Market Scan', 96) + button('Deal Radar', 88));
  h += `<div class="rule" style="left:18px;right:18px;top:167px"></div>`;

  // 3. The body: two columns.
  const topY = 178, bh = H - 32 - 10 - topY, lw = Math.floor((w - 28) * .56), rx = 18 + lw + 28, rw = w - lw - 28;
  const panel = Math.max(124, Math.min(200, Math.floor(bh * .40)));

  // The heatmap (NewModelState, HeatWash, HeatRim, LayoutHeatmap). move, items, deals, turnover in gold.
  const SECTORS = [['Herbs', .18, 63, 9, 22000], ['Alchemy', -.07, 288, 31, 32000], ['Ore &amp; Stone', -.16, 84, 17, 30000], ['Enchanting', .03, 58, 6, 33600],
    ['Cloth &amp; Leather', .06, 96, 8, 28000], ['Food &amp; Cooking', 0, 231, 14, 9000], ['Recipes', -.02, 812, 45, 1700],
    ['Gear &amp; BoEs', -.03, 412, 5, 7800], ['Materials', .09, 604, 26, 16000]]
    .map(([name, change, count, deals, gold]) => ({ name, change, count, deals, area: Math.sqrt(gold * G / 100000) + Math.sqrt(count) * 1.5 }))
    .sort((a, b) => b.area - a.area);
  const items = SECTORS.reduce((n, s) => n + s.count, 0).toLocaleString('en-US');
  console.assert(SECTORS.reduce((n, s) => n + s.deals, 0) === 161);
  h += at(`left:18px;top:${topY + 4}px`, 'MARKET HEATMAP', 'micro') + at(`left:18px;width:${lw}px;top:${topY + 4}px`, items + ' items · vs 14d avg', 'note right');
  const step = c => { const a = Math.abs(c); return a >= .15 ? [.34, .75] : a >= .05 ? [.22, .58] : a >= .015 ? [.12, .42] : null; };
  const topN = Math.ceil(SECTORS.length / 2), area = l => l.reduce((n, s) => n + s.area, 0);
  const topArea = area(SECTORS.slice(0, topN)), botArea = area(SECTORS.slice(topN));
  const topH = Math.floor(Math.max(panel * .48, Math.min(panel * .60, (panel - 4) * topArea / (topArea + botArea))));
  const place = (list, y, rowH, sum) => {
    let x = 18;
    list.forEach((s, i) => {
      const w = i === list.length - 1 ? 18 + lw - x : Math.floor((lw - 4 * (list.length - 1)) * s.area / sum);
      Object.assign(s, { x, y: topY + 26 + y, w, h: rowH });
      x += w + 4;
    });
  };
  place(SECTORS.slice(0, topN), 0, topH, topArea);
  place(SECTORS.slice(topN), topH + 4, panel - 4 - topH, botArea);
  // The tile picked has the accent's rim, one pointed at a brighter one of its own.
  const mapAt = (picked, over) => SECTORS.map(s => {
    const k = step(s.change), ink = s.change > 0 ? '--gain' : '--loss', big = s.w >= 115 && s.h >= 64;
    const rim = s === picked ? 'var(--accent)' : k ? `color-mix(in srgb, var(${ink}) ${s === over ? 100 : k[1] * 100}%, transparent)` : s === over ? 'var(--accent)' : '';
    return `<div class="tile" style="left:${s.x}px;top:${s.y}px;width:${s.w}px;height:${s.h}px;border-color:${rim}">`
      + `<div class="fill" style="${k ? `background:color-mix(in srgb, var(${ink}) ${k[0] * 100}%, transparent)` : ''}"></div>${s === over ? '<div class="hover"></div>' : ''}`
      + at('left:7px;top:6px', s.name, 'note bright') + at('left:7px;bottom:18px', percent(s.change), `${big ? 'kpi' : ''} ${k ? s.change > 0 ? 'gain' : 'loss' : 'm'}`)
      + at('left:7px;bottom:5px', `${s.deals} deals · ${s.count}`, 'micro') + '</div>';
  }).join('');

  // The screener's lists, best first: item, price, 14-day price, on sale, days since it was seen.
  const HERBS = SECTORS.find(s => s.name === 'Herbs'), GEAR = SECTORS.find(s => s.name.startsWith('Gear'));
  const read = rows => rows.map(([name, cls, icon, price, ref, avail, age = 0]) => ({ name, cls, icon, price: Math.round(price * G), avail, age, change: (price - ref) / ref }));
  GEAR.Deals = read([["Edgemaster's Handguards", 'epic', 'inv_gauntlets_30', 980, 1260, 1], ['Krol Blade', 'epic', 'inv_sword_18', 365, 540, 1],
    ['Skullflame Shield', 'epic', 'inv_shield_01', 790, 940, 1, 1], ["Uther's Strength", 'rare', 'inv_jewelry_talisman_06', 48.5, 71, 3], ['Assassination Blade', 'rare', 'inv_sword_42', 26, 38, 2]]);
  GEAR.Spikes = read([["Teebu's Blazing Longsword", 'epic', 'inv_sword_22', 995, 685, 1], ['Blade of Hanna', 'epic', 'inv_sword_10', 460, 325, 1],
    ['Freezing Band', 'epic', 'inv_jewelry_ring_07', 610, 465, 1, 1], ['The Black Knight', 'rare', 'inv_sword_13', 44, 32, 2], ['Elven Spirit Claws', 'rare', 'inv_gauntlets_07', 21.5, 17.2, 2]]);
  HERBS.Deals = read([['Black Lotus', 'uncommon', 'inv_misc_herb_blacklotus', 64, 82, 19], ['Plaguebloom', 'bright', 'inv_misc_herb_plaguebloom', 1.62, 2.1, 84],
    ['Mountain Silversage', 'bright', 'inv_misc_herb_mountainsilversage', .84, 1.06, 132], ['Golden Sansam', 'bright', 'inv_misc_herb_sansamroot', .58, .74, 96],
    ['Gromsblood', 'bright', 'inv_misc_herb_16', .97, 1.18, 41], ["Arthas' Tears", 'bright', 'inv_misc_herb_13', .46, .55, 58]]);
  HERBS.Spikes = read([['Dreamfoil', 'bright', 'inv_misc_herb_dreamfoil', 1.24, .81, 212], ['Icecap', 'bright', 'inv_misc_herb_icecap', 1.38, .92, 74],
    ['Purple Lotus', 'bright', 'inv_misc_herb_17', .58, .4, 118], ['Sungrass', 'bright', 'inv_misc_herb_18', .71, .52, 143],
    ['Ghost Mushroom', 'bright', 'inv_mushroom_08', .88, .66, 37], ['Blindweed', 'bright', 'inv_misc_herb_14', .49, .39, 52]]);
  HERBS.total = { Deals: 9, Spikes: 14 };

  const sy = topY + 26 + panel + 10, MODES = ['Deals', 'Spikes', 'Active', 'Watch'];
  const screenerAt = (sector, mode, from, p, lit) => at(`left:18px;top:${sy}px;display:flex;align-items:center;gap:10px`, '<span class="micro">SCREENER</span>' + glide(MODES, from, mode, p, lit))
    + at(`left:18px;width:${lw}px;top:${sy + 8}px;white-space:pre`, sector.name + '  ×', 'micro right accent')
    + table({ x: 18, y: sy + 34, w: lw, h: topY + bh - sy - 34 }, [
      { title: 'Item', fill: 2, icon: r => r.icon, text: r => r.name, cls: r => r.cls },
      { title: 'Price', width: 104, right: 1, text: r => money(r.price) },
      { title: 'vs 14d', width: 56, right: 1, text: r => percent(r.change), cls: r => r.change <= -.05 ? 'gain' : r.change >= .05 ? 'loss' : 'm' },
      { title: 'Vol', width: 52, right: 1, text: r => r.avail, cls: () => 'm' },
      { title: 'Rate', width: 48, right: 1, text: r => r.age ? r.age + 'd' : 'now', cls: () => 'm' },
    ], sector[mode], { exact: true, total: sector.total?.[mode] });

  h += `<div class="rule v" style="left:${18 + lw + 14}px;top:${topY}px;height:${bh}px"></div>`;

  // The chart (Chart.lua Range, Draw, DrawSeries): bars on the left scale, the running total on its own at the right.
  h += at(`left:${rx}px;top:${topY}px`, pills(['30D P&amp;L', 'Worth'], '30D P&amp;L')) + at(`left:${rx}px;width:${rw}px;top:${topY + 8}px`, sold, 'note right');
  const cw = rw - 12, ch = panel - 12;
  const range = key => {
    let lo = Math.min(0, ...days.map(d => d[key])), hi = Math.max(0, ...days.map(d => d[key]));
    const p = (hi - lo) * .08;
    return [lo ? lo - p : 0, hi ? hi + p : 0];
  };
  const [lo, hi] = range('net'), [rlo, rhi] = range('cum');
  const marks = [lo, (lo + hi) / 2, hi].map(v => money(v));
  const cl = Math.max(...marks.map(m => Math.floor(textWidth(m, SMALL) + 10))), pw = cw - cl - 8, ph = ch - 16 - 6;
  const Y = (v, a, b) => 6 + ph - (v - a) / (b - a) * ph, X = i => cl + (i + .5) * pw / 30;
  let svg = '', labels = '';
  marks.forEach((m, i) => {
    const y = 6 + ph - ph * i / 2;
    svg += `<rect x="${cl}" y="${y - .5}" width="${pw}" height="1" fill="var(--divider)"/>`;
    labels += at(`left:0;width:${cl - 6}px;top:${y - 6}px`, m, 'note right');
  });
  const bar = Math.floor(pw / 30 * .7), base = Y(0, lo, hi);
  days.forEach((d, i) => {
    if (!d.net) return;
    const y = Y(d.net, lo, hi);
    svg += `<rect x="${X(i) - bar / 2}" y="${Math.min(y, base)}" width="${bar}" height="${Math.max(1, Math.abs(y - base))}" fill="${d.net >= 0 ? 'var(--gain)' : 'var(--loss)'}"/>`;
  });
  svg += `<polyline points="${days.map((d, i) => X(i) + ',' + Y(d.cum, rlo, rhi)).join(' ')}" fill="none" stroke="var(--accent)" stroke-width="1.75"/>`
    + `<rect x="${cl}" y="${base - .5}" width="${pw}" height="1" fill="var(--line)"/>`;
  labels += at(`left:${cl}px;top:${ch - 13}px`, 'Nov 22', 'note') + at(`right:8px;top:${ch - 13}px`, 'Dec 21', 'note');
  h += at(`left:${rx}px;top:${topY + 34}px;width:${rw}px;height:${panel}px;border-radius:6px;background:var(--card);border:1px solid #333`,
    at(`left:5px;top:5px;width:${cw}px;height:${ch}px`, `<svg class="abs" width="${cw}" height="${ch}">${svg}</svg>${labels}`));

  // The trades.
  const ty = topY + 34 + panel + 10;
  h += at(`left:${rx}px;top:${ty}px`, pills(['Sales', 'Buys', 'Top Items'], 'Sales')) + at(`left:${rx}px;width:${rw}px;top:${ty + 8}px`, '±6.4% est · 87% sold', 'micro right');
  const sales = [['Runecloth', 'inv_fabric_purplefire_01', 60, 9.12, '4m'], ['Major Mana Potion', 'inv_potion_76', 10, 26.6, '9m'], ['Essence of Fire', 'spell_fire_volcano', 3, 32.775, '26m'],
    ['Large Brilliant Shard', 'inv_enchant_shardbrilliantlarge', 5, 21.375, '1h'], ['Dreamfoil', 'inv_misc_herb_dreamfoil', 40, 30.4, '2h']]
    .map(([name, icon, qty, gold, ago]) => ({ name, icon, qty, gold: gold * G, ago }));
  h += table({ x: rx, y: ty + 34, w: rw, h: topY + bh - ty - 34 }, [
    { title: 'Item', fill: 2, icon: r => r.icon, text: r => r.name },
    { title: 'Qty', width: 40, right: 1, text: r => r.qty },
    { title: 'Gold', width: 100, right: 1, text: r => money(r.gold), cls: () => 'gain' },
    { title: 'Info', width: 56, right: 1, text: r => r.ago, cls: () => 'm' },
  ], sales, { exact: true, total: 30 });
  return { still: h, SECTORS, HERBS, GEAR, sy, mapAt, screenerAt };
}

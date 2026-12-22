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
  pen.font = `600 ${size}px Inter`;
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

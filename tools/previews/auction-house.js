// What the Super Auction House pictures share: the money format, tables and columns as S.Kit draws them (Kit.lua).
const SMALL = 10.3; // the game's small font: 10, a touch larger so a whole window's small text reads at the README's width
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
  pen.font = `500 ${size}px Inter`;
  return pen.measureText(text.replace(/<[^>]*>/g, '')).width;
}
const glyph = (art, size, style = '') => `<span class="glyph" style="--art:url(art/${art}.png);width:${size}px;height:${size}px;${style}"></span>`;
const pills = (names, on) => `<div class="pills">${names.map(n => `<span${n === on ? ' class="on"' : ''}>${n}</span>`).join('')}</div>`;
const at = (style, html, cls = '') => `<div class="abs ${cls}" style="${style}">${html}</div>`;

// K.Table with K.FitColumns' widths; exact: every width as the player dragged it. columns: { title, width | fill, right, icon(row), text(row), cls(row), sorted }.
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
    html += `<div class="row${r.sel ? ' sel' : ''}${r.dim ? ' dim' : ''}" style="top:${n * 28}px">`;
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

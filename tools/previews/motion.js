// What the pages that move by the addon's own rules share: its easing (Settings/Widgets.lua), the game's pointer and the
// game's tooltip. Seconds throughout; everything is worked out from the time alone, so frames can be drawn in any order.
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const mix = (a, b, p) => a + (b - a) * p;
const outCubic = p => 1 - (1 - clamp(p)) ** 3; // W.Tween
// W.FadeIn: the opacity `s` seconds in.
const fadeIn = (s, time, from) => mix(from, 1, outCubic(s / time));
// W.Unroll: its height and opacity `s` seconds in.
const unroll = (s, height, time) => {
  const p = outCubic(s / time), from = Math.max(14, Math.floor(height * .24));
  return { height: Math.round(mix(from, height, p)), opacity: p < .72 ? .18 + .82 * p / .72 : 1 };
};
// W.Arrive: a row fading in after `delay`.
const arrive = (s, delay, time = .2) => {
  const wait = 1 - delay / (time + delay), crossed = 1 - wait ** 3;
  return clamp(mix(-crossed / (1 - crossed), 1, outCubic(s / (time + delay))));
};
// W.Roll: the whole number shown `s` seconds in, written 15 times a second and at the end.
const roll = (s, from, to) => s <= 0 ? from : s >= .45 ? to : Math.round(mix(from, to, outCubic(Math.floor(s * 15) / 15 / .45)));

// The game's pointer, its tip at x, y of the stage. moves: [leaves, arrives, x, y, swing]: a hand's travel, slow at both
// ends, bent `swing` to the side; it starts at the last one's place, so a loop closes.
const stage = document.querySelector('.stage');
stage.style.position = 'relative';
const hand = stage.appendChild(new Image());
hand.src = 'art/cursor_point.png'; hand.className = 'hand';
function pointAt(moves, s) {
  let [, , x, y] = moves[moves.length - 1];
  for (const [leave, there, toX, toY, swing = 0] of moves) {
    if (s < leave) break;
    const t = clamp((s - leave) / (there - leave)), p = t ** 3 * (10 - 15 * t + 6 * t * t), far = Math.hypot(toX - x, toY - y) || 1;
    const bend = swing * Math.sin(Math.PI * p);
    [x, y] = [mix(x, toX, p) - (toY - y) / far * bend, mix(y, toY, p) + (toX - x) / far * bend];
    if (t < 1) break;
  }
  hand.style.left = x + 'px'; hand.style.top = y + 'px';
  return [x, y];
}
// An element's box in the stage, and whether the pointer is over it.
function boxOf(e) {
  const o = stage.getBoundingClientRect(), r = e.getBoundingClientRect();
  return { x: r.x - o.x - stage.clientLeft, y: r.y - o.y - stage.clientTop, w: r.width, h: r.height };
}
const over = ([x, y], e) => { const b = boxOf(e); return x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h; };

// GameTooltip, by an owner's corner: 'right' (its bottom left at the owner's top right) or 'left' (its bottom right at the
// owner's top left), kept on the picture as the game keeps it on the screen. lines: html, or [left, right].
function tooltip(tip, owner, side, lines) {
  tip.style.display = owner ? '' : 'none';
  if (!owner) return;
  const html = lines.map(l => Array.isArray(l) ? `<div class="two"><span>${l[0]}</span><span>${l[1]}</span></div>` : `<div>${l || '&nbsp;'}</div>`).join('');
  if (tip.written !== html) tip.innerHTML = tip.written = html;
  const b = boxOf(owner), w = tip.offsetWidth, h = tip.offsetHeight;
  tip.style.left = Math.round(clamp(side === 'left' ? b.x - w : b.x + b.w, 2, stage.clientWidth - w - 2)) + 'px';
  tip.style.top = Math.round(Math.max(2, b.y - h)) + 'px';
}

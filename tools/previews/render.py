"""Draws the README's previews (.github/highlights) from the pages in this folder, with headless Chrome.

A page is NAME.html, showing one .stage: as NAME.png at twice its size, or, when its <html> has data-seconds, as NAME.gif
WIDTH wide, twice what the README shows (needs ffmpeg and ImageMagick). An animated page defines window.frame(t), t from 0 to 1 over one loop. The
banner (.github/banner.png) shows the other pictures, so draw it after them.

Usage: python tools/previews/render.py [NAME ...]     (CHROME: the browser, when it isn't in its usual place)
       python tools/previews/render.py --gallery DIR   draws the CurseForge gallery instead: 1920 x 1080 stills, numbered
"""
import asyncio
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parent.parent / '.github' / 'highlights'
CHROME = os.environ.get('CHROME', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
FPS = 20
WIDTH = 1680
# The gallery's pictures in order: the page, and when in its loop (t) it shows the most.
GALLERY = [('super-auction-house', 0), ('batch-post-scan', .44), ('group-finder', 0), ('flight-timer', 0), ('death-recap', 0),
           ('alt-dashboard', 0), ('better-cursor', 0), ('loot-window', 0), ('settings-window', 0), ('campfire-helper', 0), ('xp-tracker', 0),
           ('better-tooltips', 0), ('appearance-collector', 0), ('consumable-macros', 0), ('sell-junk-and-clutter', 0),
           ('better-scrolling-combat-text', 0)]
# Lays a page out as one: what's on its stage, without the pointer, as large as fits a 1600 x 900 view of the world.
STILL = """(t => {
  window.frame(t)
  const stage = document.querySelector('.stage'), at = stage.getBoundingClientRect()
  for (const e of stage.querySelectorAll('.hand')) e.style.display = 'none'
  let [l, r, u, d] = [1e9, 0, 1e9, 0]
  for (const e of stage.querySelectorAll('*')) {
    const b = e.getBoundingClientRect(), s = getComputedStyle(e)
    if (!b.width || !b.height || !e.checkVisibility({ opacityProperty: true })) continue
    if (!(e.matches('img, canvas') || s.backgroundColor !== 'rgba(0, 0, 0, 0)' || s.backgroundImage !== 'none'
      || [...e.childNodes].some(n => n.nodeType === 3 && n.data.trim()))) continue
    l = Math.min(l, Math.max(b.left, at.left)); r = Math.max(r, Math.min(b.right, at.right))
    u = Math.min(u, Math.max(b.top, at.top)); d = Math.max(d, Math.min(b.bottom, at.bottom))
  }
  const k = Math.min(1500 / (r - l), 830 / (d - u), 3)
  const world = getComputedStyle(stage).background
  document.body.style.cssText = `width: 1600px; height: 900px; overflow: hidden; background: ${world}; background-size: auto, 195% auto`
  stage.style.background = 'none'; stage.style.borderColor = 'transparent'; stage.style.position = 'absolute'
  stage.style.left = stage.style.top = 0; stage.style.margin = 0; stage.style.overflow = 'visible'
  stage.style.transformOrigin = '0 0'
  stage.style.transform = `translate(${800 - k * ((l + r) / 2 - at.left)}px, ${450 - k * ((u + d) / 2 - at.top)}px) scale(${k})`
  return k
})"""


async def draw(names, gallery=None):
    import websockets  # pip install websockets
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        chrome = subprocess.Popen([CHROME, '--headless=new', '--remote-debugging-port=0', '--hide-scrollbars',
                                   '--allow-file-access-from-files', f'--user-data-dir={profile}', 'about:blank'],
                                  stderr=subprocess.DEVNULL)
        try:
            for _ in range(100):
                try:
                    port = (Path(profile) / 'DevToolsActivePort').read_text().split()[0]
                    tabs = json.load(urllib.request.urlopen(f'http://127.0.0.1:{port}/json'))
                    break
                except (OSError, IndexError):
                    await asyncio.sleep(0.1)
            url = next(t for t in tabs if t['type'] == 'page')['webSocketDebuggerUrl']
            async with websockets.connect(url, max_size=None) as ws:
                count = 0

                async def call(method, **params):
                    nonlocal count
                    count += 1
                    await ws.send(json.dumps({'id': count, 'method': method, 'params': params}))
                    while True:
                        reply = json.loads(await ws.recv())
                        if reply.get('id') == count:
                            if 'error' in reply:
                                raise RuntimeError(reply['error'])
                            return reply['result']

                async def run(code):
                    result = await call('Runtime.evaluate', expression=code, awaitPromise=True, returnByValue=True)
                    if 'exceptionDetails' in result:
                        raise RuntimeError(result['exceptionDetails'])
                    return result['result'].get('value')

                await call('Page.enable')
                await call('Emulation.setDefaultBackgroundColorOverride', color={'r': 0, 'g': 0, 'b': 0, 'a': 0})
                for name in names:
                    page = HERE / f'{name}.html'
                    found = re.search(r'<html[^>]*data-seconds="([\d.]+)"', page.read_text(encoding='utf-8'))
                    seconds = float(found.group(1)) if found else 0
                    await call('Emulation.setDeviceMetricsOverride', width=1600, height=1400, deviceScaleFactor=2,
                               mobile=False)
                    await call('Page.navigate', url=page.as_uri())
                    await asyncio.sleep(0.6)
                    await run('document.fonts.ready.then(() => Promise.all([...document.images].map(i => i.decode())))'
                              '.then(() => true)')
                    box = await run('(() => { const r = document.querySelector(".stage").getBoundingClientRect();'
                                    'return { x: r.x, y: r.y, width: r.width, height: Math.ceil(r.height), scale: 1 } })()')

                    if gallery:
                        t = dict(GALLERY)[name]
                        scale = await run(f'{STILL}({t})')
                        box = {'x': 0, 'y': 0, 'width': 1600, 'height': 900, 'scale': 1}
                        await call('Emulation.setDeviceMetricsOverride', width=1600, height=900, deviceScaleFactor=1.2,
                                   mobile=False)
                        await asyncio.sleep(0.2)

                    async def shot():
                        data = (await call('Page.captureScreenshot', format='png', clip=box))['data']
                        return base64.b64decode(data)

                    if gallery:
                        file = gallery / f'{names.index(name) + 1:02}-{name}.png'
                        file.write_bytes(await shot())
                        print(f'Drew {file.name} at {scale:.2f}x')
                        continue
                    if seconds:
                        await call('Emulation.setDeviceMetricsOverride', width=1600, height=1400,
                                   deviceScaleFactor=WIDTH / box['width'], mobile=False)
                    if not seconds:
                        folder = OUT.parent if name == 'banner' else OUT
                        (folder / f'{name}.png').write_bytes(await shot())
                    else:
                        frames = Path(profile) / name
                        frames.mkdir()
                        total = round(seconds * FPS)
                        for i in range(total):
                            await run(f'window.frame({i / total}), true')
                            (frames / f'{i:04}.png').write_bytes(await shot())
                        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-framerate', str(FPS), '-i', str(frames / '%04d.png'),
                                        '-vf', 'split[a][b];[a]palettegen=max_colors=256[p];'
                                        '[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle', str(OUT / f'{name}.gif')],
                                       check=True)
                        # With see-through corners ffmpeg stores every frame whole: keep only what changes. Without
                        # +dither the colors shift.
                        subprocess.run(['magick', str(OUT / f'{name}.gif'), '-coalesce', '+dither', '-layers',
                                        'OptimizeFrame', '-layers', 'OptimizeTransparency', str(OUT / f'{name}.gif')],
                                       check=True)
                    print(f'Drew {name}')
        finally:
            chrome.terminate()
            chrome.wait()


if __name__ == '__main__':
    if sys.argv[1:2] == ['--gallery']:
        folder = Path(sys.argv[2])
        folder.mkdir(parents=True, exist_ok=True)
        asyncio.run(draw([name for name, _ in GALLERY], folder))
        sys.exit()
    asyncio.run(draw(sys.argv[1:] or sorted((p.stem for p in HERE.glob('*.html')), key=lambda n: (n == 'banner', n))))

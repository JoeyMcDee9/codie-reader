"""Generates the Codie Reader / Codie Bridge app icons (an original chibi
catgirl) from SVG, rendering with headless Chrome.

    python branding/catgirl.py

Writes:
  branding/out/*.png                         previews
  android/app/src/main/res/mipmap-*/          legacy + adaptive icon layers
  android/app/src/main/res/mipmap-anydpi-v26/ adaptive icon XML
  apps/codie_bridge/windows/runner/resources/app_icon.ico
"""
import os
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'branding', 'out')
CHROME = next(p for p in [
    r'C:\Program Files\Google\Chrome\Application\chrome.exe',
    r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
] if os.path.exists(p))

BG_TOP, BG_BOTTOM = '#1C1C21', '#000000'

# The character, drawn in a 512x512 box centred on (256, 256).
GIRL = '''
<defs>
  <linearGradient id="hair" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFB36B"/><stop offset="1" stop-color="#F08A3C"/>
  </linearGradient>
  <linearGradient id="hairDark" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#E9873F"/><stop offset="1" stop-color="#C9652A"/>
  </linearGradient>
  <linearGradient id="iris" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#1D5E54"/><stop offset="0.55" stop-color="#3FBF9F"/><stop offset="1" stop-color="#A6F4D6"/>
  </linearGradient>
  <radialGradient id="skin" cx="0.5" cy="0.4" r="0.65">
    <stop offset="0" stop-color="#FFF1E8"/><stop offset="1" stop-color="#FFDCC9"/>
  </radialGradient>
</defs>

<!-- back hair -->
<path fill="url(#hairDark)" d="M118 300 C110 182 180 120 256 120 C332 120 402 182 394 300
  C392 362 398 408 412 438 C384 456 352 446 336 420 L176 420 C160 446 128 456 100 438
  C114 408 120 362 118 300 Z"/>

<!-- ears -->
<path fill="url(#hair)" stroke="#C9652A" stroke-width="6" stroke-linejoin="round"
  d="M142 232 L160 92 Q166 78 178 88 L262 170 Z"/>
<path fill="url(#hair)" stroke="#C9652A" stroke-width="6" stroke-linejoin="round"
  d="M370 232 L352 92 Q346 78 334 88 L250 170 Z"/>
<path fill="#FFB3C7" d="M166 200 L174 118 L226 168 Z"/>
<path fill="#FFB3C7" d="M346 200 L338 118 L286 168 Z"/>

<!-- collar + bell -->
<path fill="#2E2A5A" d="M196 392 L316 392 L310 416 L202 416 Z"/>
<circle cx="256" cy="430" r="22" fill="#FFD34D" stroke="#C99A1A" stroke-width="5"/>
<path d="M240 432 L272 432" stroke="#C99A1A" stroke-width="5" stroke-linecap="round"/>
<circle cx="256" cy="440" r="4" fill="#8A6A10"/>

<!-- face -->
<ellipse cx="256" cy="292" rx="118" ry="108" fill="url(#skin)"/>

<!-- fringe -->
<path fill="url(#hair)" d="M134 290 C124 176 194 132 256 132 C318 132 388 176 378 290
  C370 262 362 248 350 238 C346 262 336 276 322 284 C326 256 318 232 304 218
  C296 246 280 262 262 268 C270 244 266 222 256 206 C246 222 242 244 250 268
  C232 262 216 246 208 218 C194 232 186 256 190 284 C176 276 166 262 162 238
  C150 248 142 262 134 290 Z"/>

<!-- side locks -->
<path fill="url(#hair)" d="M134 262 C118 312 122 360 140 396 C150 372 156 336 156 300 Z"/>
<path fill="url(#hair)" d="M378 262 C394 312 390 360 372 396 C362 372 356 336 356 300 Z"/>

<!-- eyes -->
<g>
  <ellipse cx="208" cy="306" rx="27" ry="34" fill="#FFFFFF"/>
  <ellipse cx="208" cy="310" rx="23" ry="30" fill="url(#iris)"/>
  <ellipse cx="208" cy="314" rx="10" ry="16" fill="#0F3A33"/>
  <circle cx="198" cy="298" r="8" fill="#FFFFFF"/>
  <circle cx="218" cy="324" r="4" fill="#FFFFFF" opacity="0.85"/>
  <path d="M180 300 Q181 272 208 271 Q234 271 237 294" fill="none" stroke="#3B2340" stroke-width="9" stroke-linecap="round"/>
  <path d="M182 290 L168 280" stroke="#3B2340" stroke-width="7" stroke-linecap="round"/>

  <ellipse cx="304" cy="306" rx="27" ry="34" fill="#FFFFFF"/>
  <ellipse cx="304" cy="310" rx="23" ry="30" fill="url(#iris)"/>
  <ellipse cx="304" cy="314" rx="10" ry="16" fill="#0F3A33"/>
  <circle cx="294" cy="298" r="8" fill="#FFFFFF"/>
  <circle cx="314" cy="324" r="4" fill="#FFFFFF" opacity="0.85"/>
  <path d="M275 294 Q278 271 304 271 Q331 272 332 300" fill="none" stroke="#3B2340" stroke-width="9" stroke-linecap="round"/>
  <path d="M330 290 L344 280" stroke="#3B2340" stroke-width="7" stroke-linecap="round"/>
</g>

<!-- blush -->
<ellipse cx="170" cy="346" rx="20" ry="11" fill="#FF8FA8" opacity="0.55"/>
<ellipse cx="342" cy="346" rx="20" ry="11" fill="#FF8FA8" opacity="0.55"/>

<!-- :3 mouth -->
<path d="M238 350 Q247 362 256 351 Q265 362 274 350" fill="none" stroke="#7A3B3B"
  stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>
'''

# Small "connection" badge for the bridge icon (bottom-right).
BADGE = '''
<circle cx="424" cy="424" r="66" fill="#1FB89A" stroke="#FFFFFF" stroke-width="12"/>
<g fill="none" stroke="#FFFFFF" stroke-width="11" stroke-linecap="round">
  <path d="M391 419 Q424 386 457 419"/>
  <path d="M404 435 Q424 415 444 435"/>
</g>
<circle cx="424" cy="452" r="8" fill="#FFFFFF"/>
'''


def background(rounded):
    rect = ('<rect x="0" y="0" width="512" height="512" rx="{}" fill="url(#bg)"/>'
            .format(112 if rounded else 0))
    return ('<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">'
            '<stop offset="0" stop-color="{}"/><stop offset="1" stop-color="{}"/>'
            '</linearGradient></defs>{}'.format(BG_TOP, BG_BOTTOM, rect))


def svg(body, size):
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="{0}" height="{0}" viewBox="0 0 512 512">'
            '{1}</svg>'.format(size, body))


def girl(scale=1.0, dy=0):
    """The character scaled about the centre (adaptive icons need margins)."""
    t = 'translate(256 {}) scale({}) translate(-256 -256)'.format(256 + dy, scale)
    return '<g transform="{}">{}</g>'.format(t, GIRL)


def full_icon(bridge=False, rounded=True):
    # She fills the tile (ear tips near the top, bell near the bottom) and is
    # clipped to its rounded shape so the hair never spills past the corners.
    clip = ('<defs><clipPath id="tile"><rect x="0" y="0" width="512" height="512" rx="{}"/></clipPath></defs>'
            .format(112 if rounded else 0))
    return (background(rounded) + clip + '<g clip-path="url(#tile)">' + girl(1.25, -12) + '</g>'
            + (BADGE if bridge else ''))


def adaptive_foreground():
    # 108dp layer; only the centre 66dp is guaranteed visible.
    return girl(0.82, 0)


def render(body, size, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, 'icon.html')
        with open(src, 'w', encoding='utf-8') as f:
            f.write('<html><body style="margin:0;background:transparent">{}</body></html>'
                    .format(svg(body, size)))
        subprocess.run([
            CHROME, '--headless=new', '--disable-gpu', '--hide-scrollbars',
            '--force-device-scale-factor=1', '--default-background-color=00000000',
            '--user-data-dir=' + os.path.join(tmp, 'profile'),
            '--window-size={0},{0}'.format(size), '--screenshot=' + path, 'file:///' + src.replace('\\', '/'),
        ], check=True, capture_output=True)


def write_ico(pngs, path):
    """ICO holding PNG images (supported since Windows Vista)."""
    data = [open(p, 'rb').read() for _, p in pngs]
    header = struct.pack('<HHH', 0, 1, len(pngs))
    offset = 6 + 16 * len(pngs)
    entries = b''
    for (size, _), blob in zip(pngs, data):
        s = 0 if size >= 256 else size
        entries += struct.pack('<BBBBHHII', s, s, 0, 0, 1, 32, len(blob), offset)
        offset += len(blob)
    with open(path, 'wb') as f:
        f.write(header + entries + b''.join(data))


def main():
    os.makedirs(OUT, exist_ok=True)
    render(full_icon(), 512, os.path.join(OUT, 'reader_512.png'))
    render(full_icon(bridge=True), 512, os.path.join(OUT, 'bridge_512.png'))
    if '--preview' in sys.argv:
        return

    res = os.path.join(ROOT, 'android', 'app', 'src', 'main', 'res')
    densities = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
    for name, k in densities.items():
        d = os.path.join(res, 'mipmap-' + name)
        render(full_icon(rounded=True), int(48 * k), os.path.join(d, 'ic_launcher.png'))
        render(adaptive_foreground(), int(108 * k), os.path.join(d, 'ic_launcher_foreground.png'))
    anydpi = os.path.join(res, 'mipmap-anydpi-v26')
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, 'ic_launcher.xml'), 'w', encoding='utf-8') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                '    <background android:drawable="@drawable/ic_launcher_background"/>\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                '</adaptive-icon>\n')
    with open(os.path.join(res, 'drawable', 'ic_launcher_background.xml'), 'w', encoding='utf-8') as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n'
                '    <gradient android:angle="270" android:startColor="{}" android:endColor="{}"/>\n'
                '</shape>\n'.format(BG_TOP, BG_BOTTOM))

    sizes = [16, 24, 32, 48, 64, 128, 256]
    pngs = []
    for s in sizes:
        p = os.path.join(OUT, 'ico', 'bridge_{}.png'.format(s))
        render(full_icon(bridge=True), s, p)
        pngs.append((s, p))
    write_ico(pngs, os.path.join(ROOT, 'apps', 'codie_bridge', 'windows', 'runner', 'resources', 'app_icon.ico'))
    print('done')


if __name__ == '__main__':
    main()

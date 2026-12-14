"""Renders the Codie Reader cover / banner image (1280x640, GitHub's social
preview size): Codie curled up in an armchair with a book, at night.

    python branding/cover.py [out.png] [scale]

Reuses the character from catgirl.py.
"""
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from catgirl import CHROME, GIRL, OUT, full_icon  # noqa: E402

W, H = 1280, 640

# Head placement: the icon's 512 box is centred on (HX, HY) at scale S.
HX, HY, S = 1010, 252, 0.6

SCENE = f'''
<defs>
  <radialGradient id="room" cx="0.78" cy="0.35" r="0.95">
    <stop offset="0" stop-color="#262131"/><stop offset="0.55" stop-color="#131218"/><stop offset="1" stop-color="#050507"/>
  </radialGradient>
  <radialGradient id="lampGlow" cx="0.5" cy="0.5" r="0.5">
    <stop offset="0" stop-color="#FFC27A" stop-opacity="0.55"/>
    <stop offset="0.45" stop-color="#FF9A4A" stop-opacity="0.16"/>
    <stop offset="1" stop-color="#FF9A4A" stop-opacity="0"/>
  </radialGradient>
  <radialGradient id="bookGlow" cx="0.5" cy="0.5" r="0.5">
    <stop offset="0" stop-color="#A6F4D6" stop-opacity="0.45"/>
    <stop offset="1" stop-color="#A6F4D6" stop-opacity="0"/>
  </radialGradient>
  <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#1B2447"/><stop offset="1" stop-color="#3A2F5C"/>
  </linearGradient>
  <linearGradient id="velvet" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#2A8C7A"/><stop offset="1" stop-color="#155247"/>
  </linearGradient>
  <linearGradient id="velvetDark" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#1E6D5F"/><stop offset="1" stop-color="#0F3A33"/>
  </linearGradient>
  <linearGradient id="sweater" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFF4E6"/><stop offset="1" stop-color="#EAD8C4"/>
  </linearGradient>
  <linearGradient id="title" x1="0" y1="0" x2="1" y2="0">
    <stop offset="0" stop-color="#A6F4D6"/><stop offset="1" stop-color="#3FBF9F"/>
  </linearGradient>
  <linearGradient id="tailGrad" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#FFB36B"/><stop offset="1" stop-color="#E07A34"/>
  </linearGradient>
  <filter id="soft" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="6"/></filter>
</defs>

<!-- room -->
<rect width="{W}" height="{H}" fill="url(#room)"/>

<!-- window with moon -->
<g>
  <path d="M640 330 L640 170 Q640 92 718 92 Q796 92 796 170 L796 330 Z" fill="url(#sky)"/>
  <circle cx="742" cy="160" r="26" fill="#FFF3C9"/>
  <circle cx="754" cy="152" r="24" fill="url(#sky)"/>
  <g fill="#FFF3C9">
    <circle cx="672" cy="142" r="2.2"/><circle cx="700" cy="208" r="1.6"/><circle cx="770" cy="236" r="2"/>
    <circle cx="664" cy="268" r="1.5"/><circle cx="726" cy="290" r="2.2"/><circle cx="782" cy="118" r="1.4"/>
  </g>
  <path d="M718 92 L718 330 M640 214 L796 214" stroke="#4A3B2E" stroke-width="8"/>
  <path d="M640 330 L640 170 Q640 92 718 92 Q796 92 796 170 L796 330 Z" fill="none" stroke="#5A4636" stroke-width="12"/>
  <rect x="626" y="326" width="184" height="16" rx="6" fill="#5A4636"/>
</g>

<!-- lamp glow -->
<ellipse cx="1206" cy="190" rx="330" ry="300" fill="url(#lampGlow)"/>

<!-- floor -->
<rect x="0" y="598" width="{W}" height="42" fill="#0C0B0F"/>
<ellipse cx="1010" cy="604" rx="230" ry="16" fill="#000" opacity="0.55"/>

<!-- side table with books + mug -->
<g>
  <rect x="690" y="470" width="130" height="14" rx="5" fill="#6B4E3A"/>
  <rect x="704" y="484" width="12" height="114" fill="#5A4130"/>
  <rect x="794" y="484" width="12" height="114" fill="#5A4130"/>
  <rect x="700" y="446" width="96" height="24" rx="3" fill="#C8475A"/>
  <rect x="708" y="424" width="84" height="22" rx="3" fill="#3F6FB5"/>
  <rect x="704" y="404" width="90" height="20" rx="3" fill="#E9B44C"/>
  <path d="M712 452 L788 452 M716 430 L784 430" stroke="#FFFFFF" stroke-opacity="0.35" stroke-width="3"/>
  <path d="M740 404 L742 372 Q744 362 754 362 L776 362 Q786 362 787 372 L789 404 Z" fill="#F4F0EA"/>
  <path d="M788 374 Q806 376 802 390 Q798 400 788 398" fill="none" stroke="#F4F0EA" stroke-width="6"/>
  <g fill="none" stroke="#FFFFFF" stroke-opacity="0.35" stroke-width="4" stroke-linecap="round">
    <path d="M756 352 Q748 340 756 328 Q764 316 756 304"/>
    <path d="M772 350 Q766 340 772 330"/>
  </g>
</g>

<!-- floor lamp -->
<g>
  <ellipse cx="1214" cy="598" rx="34" ry="7" fill="#2B2522"/>
  <rect x="1210" y="186" width="8" height="412" fill="#3A302A"/>
  <path d="M1166 186 L1262 186 L1242 122 L1186 122 Z" fill="#FFCF8A"/>
  <path d="M1166 186 L1262 186" stroke="#E8A458" stroke-width="5"/>
</g>

<!-- armchair: back -->
<path d="M872 520 L872 290 Q872 226 936 226 L1084 226 Q1148 226 1148 290 L1148 520 Z" fill="url(#velvet)"/>
<path d="M904 300 Q1010 270 1116 300" fill="none" stroke="#0F3A33" stroke-opacity="0.35" stroke-width="5"/>
<g fill="#0F3A33" opacity="0.45">
  <circle cx="940" cy="330" r="5"/><circle cx="1010" cy="318" r="5"/><circle cx="1080" cy="330" r="5"/>
</g>

<!-- tail curling up behind the right armrest -->
<path d="M1110 500 C1190 500 1216 430 1188 380 C1174 354 1150 360 1156 382"
  fill="none" stroke="url(#tailGrad)" stroke-width="24" stroke-linecap="round"/>
<path d="M1156 382 C1152 368 1160 356 1172 360" fill="none" stroke="#FFE2C4" stroke-width="20" stroke-linecap="round"/>

<!-- seat -->
<rect x="878" y="486" width="264" height="66" rx="22" fill="url(#velvet)"/>
<rect x="868" y="548" width="284" height="30" rx="10" fill="url(#velvetDark)"/>
<rect x="886" y="578" width="16" height="22" rx="4" fill="#3A2A20"/>
<rect x="1118" y="578" width="16" height="22" rx="4" fill="#3A2A20"/>

<!-- Codie: legs, skirt, torso -->
<g>
  <rect x="962" y="508" width="34" height="78" rx="16" fill="#FFE6D6"/>
  <rect x="1024" y="508" width="34" height="78" rx="16" fill="#FFE6D6"/>
  <rect x="960" y="540" width="38" height="46" rx="12" fill="#F4F0EA"/>
  <rect x="1022" y="540" width="38" height="46" rx="12" fill="#F4F0EA"/>
  <path d="M954 584 Q954 600 978 600 L994 600 Q1002 600 1000 588 Z" fill="#2E2A5A"/>
  <path d="M1020 588 Q1018 600 1026 600 L1042 600 Q1066 600 1066 584 Z" fill="#2E2A5A"/>
  <path d="M938 470 L1082 470 L1098 524 L922 524 Z" fill="#2E2A5A"/>
  <path d="M968 474 L958 524 M1010 474 L1010 524 M1052 474 L1062 524" stroke="#1F1B42" stroke-width="4"/>
  <path d="M946 476 Q940 400 966 366 L1054 366 Q1080 400 1074 476 Z" fill="url(#sweater)"/>
</g>
'''

BOOK = f'''
<ellipse cx="1010" cy="430" rx="150" ry="70" fill="url(#bookGlow)"/>
<!-- sleeves -->
<path d="M968 372 Q934 392 930 444" fill="none" stroke="#EAD8C4" stroke-width="30" stroke-linecap="round"/>
<path d="M1052 372 Q1086 392 1090 444" fill="none" stroke="#EAD8C4" stroke-width="30" stroke-linecap="round"/>
<!-- book -->
<path d="M1010 418 L916 398 L912 474 L1010 492 L1108 474 L1104 398 Z" fill="#B23A4E"/>
<path d="M1010 422 L924 404 L922 468 L1010 486 Z" fill="#FFF8EC"/>
<path d="M1010 422 L1096 404 L1098 468 L1010 486 Z" fill="#F6EDDD"/>
<path d="M1010 422 L1010 486" stroke="#D9C9B0" stroke-width="3"/>
<g stroke="#B9A88E" stroke-width="2.5" stroke-linecap="round">
  <path d="M936 418 L996 430 M936 430 L996 442 M936 442 L990 453 M936 454 L996 466"/>
  <path d="M1024 430 L1084 418 M1024 442 L1084 430 M1024 453 L1078 443 M1024 466 L1084 454"/>
</g>
<!-- hands -->
<ellipse cx="922" cy="446" rx="13" ry="16" fill="#FFE6D6"/>
<ellipse cx="1098" cy="446" rx="13" ry="16" fill="#FFE6D6"/>
<!-- sparkles rising from the pages -->
<g fill="#A6F4D6">
  <path d="M968 384 l4 10 l10 4 l-10 4 l-4 10 l-4 -10 l-10 -4 l10 -4 Z" opacity="0.9"/>
  <path d="M1060 376 l3 7 l7 3 l-7 3 l-3 7 l-3 -7 l-7 -3 l7 -3 Z" opacity="0.75"/>
  <circle cx="1088" cy="358" r="3" opacity="0.6"/><circle cx="940" cy="364" r="2.5" opacity="0.6"/>
</g>
<!-- armrests (in front of her sides) -->
<rect x="842" y="414" width="74" height="150" rx="34" fill="url(#velvet)"/>
<rect x="1104" y="414" width="74" height="150" rx="34" fill="url(#velvet)"/>
<path d="M852 430 Q879 418 906 430" fill="none" stroke="#3FBF9F" stroke-opacity="0.5" stroke-width="5" stroke-linecap="round"/>
<path d="M1114 430 Q1141 418 1168 430" fill="none" stroke="#3FBF9F" stroke-opacity="0.5" stroke-width="5" stroke-linecap="round"/>
'''

TEXT = '''
<g font-family="'Segoe UI', 'Segoe UI Variable Display', system-ui, sans-serif">
  <text x="182" y="146" font-size="22" font-weight="600" fill="#8E879E" letter-spacing="4">FOR CODE27</text>
  <text x="88" y="276" font-size="112" font-weight="800" fill="#FFF4E6" letter-spacing="-2">Codie</text>
  <text x="92" y="384" font-size="96" font-weight="800" fill="url(#title)" letter-spacing="-1">e-Reader</text>
  <rect x="94" y="424" width="96" height="6" rx="3" fill="#F08A3C"/>
  <text x="92" y="482" font-size="28" font-weight="500" fill="#C9C3D6">Read together with Codie,</text>
  <text x="92" y="520" font-size="28" font-weight="500" fill="#C9C3D6">wherever you are.</text>
</g>
'''


def cover():
    head = ('<g transform="translate({} {}) scale({}) translate(-256 -256)">{}</g>'
            .format(HX, HY, S, GIRL))
    # The app icon as a small tile above the title (its own 512 box, scaled).
    icon = ('<g transform="translate(92 92) scale(0.16)">'
            '<rect x="-10" y="-10" width="532" height="532" rx="120" fill="#FFFFFF" opacity="0.08"/>'
            + full_icon().replace('id="bg"', 'id="iconBg"').replace('url(#bg)', 'url(#iconBg)')
            .replace('id="tile"', 'id="iconTile"').replace('url(#tile)', 'url(#iconTile)')
            + '</g>')
    return SCENE + head + BOOK + TEXT + icon


def render(path, scale=1):
    w, h = W * scale, H * scale
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="{}" height="{}" viewBox="0 0 {} {}">{}</svg>'
           .format(w, h, W, H, cover()))
    with tempfile.TemporaryDirectory() as tmp:
        src = os.path.join(tmp, 'cover.html')
        with open(src, 'w', encoding='utf-8') as f:
            f.write('<html><body style="margin:0">{}</body></html>'.format(svg))
        subprocess.run([
            CHROME, '--headless=new', '--disable-gpu', '--hide-scrollbars',
            '--force-device-scale-factor=1', '--user-data-dir=' + os.path.join(tmp, 'profile'),
            '--window-size={},{}'.format(w, h), '--screenshot=' + path, 'file:///' + src.replace('\\', '/'),
        ], check=True, capture_output=True)


if __name__ == '__main__':
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(OUT, 'cover.png')
    scale = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    os.makedirs(os.path.dirname(out), exist_ok=True)
    render(out, scale)
    print(out)

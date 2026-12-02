# Draws the Setup step 1 window from the real control geometry (dumped by the wizard test). Approximation: DejaVu Sans stands in for Segoe UI.
import json, sys, re
from PIL import Image, ImageDraw, ImageFont
dump = json.load(open(sys.argv[1])); out = sys.argv[2]; S = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
FD = '/usr/share/fonts/truetype/dejavu/'
def f(sz, bold=False): return ImageFont.truetype(FD + ('DejaVuSans-Bold.ttf' if bold else 'DejaVuSans.ttf'), int(round(sz * S)))
def col(s):
    m = re.search(r'R=(\d+), G=(\d+), B=(\d+)', s)
    if m: return tuple(int(x) for x in m.groups())
    if 'White' in s: return (255, 255, 255)
    return None
W, H = 764, 610; im = Image.new('RGB', (int(W * S), int(H * S)), (245, 247, 250)); d = ImageDraw.Draw(im)
sc = lambda v: int(round(v * S))
NAVY = (24, 51, 75); TEAL = (14, 124, 134)
d.rectangle((0, 0, sc(W), sc(72)), fill=NAVY)
d.rounded_rectangle((sc(24), sc(9), sc(78), sc(63)), 8, fill=(255, 255, 255)); d.text((sc(36), sc(22)), 'Rx', font=f(18, True), fill=NAVY)
d.text((sc(96), sc(10)), 'RxOTG 2.0 - Persediaan', font=f(15, True), fill='white'); d.text((sc(98), sc(42)), 'Sediakan portal dan folder operasi untuk klinik anda dalam 4 langkah.', font=f(8.5), fill=(210, 218, 226))
d.rectangle((0, sc(72), sc(W), sc(124)), fill='white'); names = ['Maklumat farmasi', 'Portal Cloudflare', 'Semak portal', 'Siap']
for i, n in enumerate(names):
    t = ('%d. %s' % (i + 1, n)); fn = f(9.5, i == 0); wd = d.textlength(t, font=fn); d.text((sc(i * 191 + 95.5) - wd / 2, sc(90)), t, font=fn, fill=TEAL if i == 0 else (110, 120, 135))
d.rectangle((0, sc(121), sc(191), sc(124)), fill=TEAL); d.line((0, sc(124), sc(W), sc(124)), fill=(222, 228, 236))
d.rectangle((0, sc(125), sc(W), sc(125 + 421)), fill='white')
oy = 125
for c in dump:
    x, y, w, h = sc(c['l']), sc((c['tp'] + oy)), sc(c['w']), sc(c['h']); k = c['k']; n = c['n']
    if k == 'Label':
        small = n.startswith('hint_') or n == 'step1NoteText'
        fc = col(c['fc']) or (30, 41, 59)
        d.text((x, y + sc(1)), c['t'], font=f(8.5 if small else 9.5, not small and n.startswith('label_')), fill=fc)
    elif k == 'TextBox':
        if n == 'outputRoot': c['t'] = 'C:\\Users\\Pengguna\\Desktop'
        d.rectangle((x, y, x + w, y + h), fill='white', outline=(176, 186, 198)); d.text((x + sc(6), y + sc(5)), c['t'], font=f(9.5), fill=(30, 41, 59))
    elif k == 'Button':
        d.rectangle((x, y, x + w, y + h), fill='white', outline=(176, 186, 198)); tw = d.textlength(c['t'], font=f(9.5)); d.text((x + (w - tw) / 2, y + sc(7)), c['t'], font=f(9.5), fill=(30, 41, 59))
    elif k == 'Panel':
        d.rectangle((x, y, x + w, y + max(h, 1)), fill=(col(c['bc']) or (238, 242, 246)) if h > 2 else (222, 228, 236))
d.text((sc(36+14), sc(366+oy+12)), 'Seterusnya: Setup menjana kod Worker dan key portal. Anda akan menyalinnya ke Cloudflare pada langkah 2.', font=f(8.5), fill=(110, 120, 135))
d.rectangle((0, sc(546), sc(W), sc(610)), fill=(245, 247, 250)); d.line((0, sc(546), sc(W), sc(546)), fill=(222, 228, 236))
d.text((sc(24), sc(586)), 'Buka panduan PDF', font=f(8.5), fill=(0, 0, 238))
d.rectangle((sc(470), sc(560), sc(590), sc(596)), fill='white', outline=(176, 186, 198)); d.text((sc(504), sc(570)), 'Kembali', font=f(9.5), fill=(30, 41, 59))
d.rectangle((sc(600), sc(560), sc(740), sc(596)), fill=TEAL); d.text((sc(634), sc(570)), 'Seterusnya', font=f(9.5, True), fill='white')
im.save(out); print(out, im.size)

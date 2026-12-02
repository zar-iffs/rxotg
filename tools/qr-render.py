# Renders the QR matrix exactly as New-QRImages does (scale/margin), standing in for System.Drawing.
import sys
from PIL import Image
rows = [r.strip() for r in open(sys.argv[1]).read().split('\n') if r.strip()]
n = int(rows[0].split(':')[1]); rows = rows[1:]
for name, px, fmt in [('RxOTG-Poster-A4-1800px.png',1800,'PNG'),('RxOTG-Tiket-100px.bmp',100,'BMP'),('RxOTG-Tiket-140px.bmp',140,'BMP'),('RxOTG-Tiket-180px.bmp',180,'BMP')]:
    scale = px // (n + 8); assert scale >= 1
    margin = (px - n*scale)//2
    im = Image.new('RGB',(px,px),'white'); p = im.load()
    for y in range(n):
        for x in range(n):
            if rows[y][x]=='1':
                for yy in range(margin+y*scale, margin+(y+1)*scale):
                    for xx in range(margin+x*scale, margin+(x+1)*scale): p[xx,yy]=(0,0,0)
    im.save(sys.argv[2]+'/'+name, fmt)

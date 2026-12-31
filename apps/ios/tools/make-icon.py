# Erzeugt Mail42/Assets.xcassets/AppIcon.appiconset/AppIcon.png aus Mail42/AppIcon.svg.
# Aufruf aus apps/ios: python3 tools/make-icon.py (braucht cairosvg und Pillow).
import re, cairosvg, io
from PIL import Image, ImageFilter, ImageChops
svg=open('Mail42/AppIcon.svg').read()
# cairosvg kann keine Unschärfe: Schein-Ringe weglassen und mit PIL weich nachzeichnen.
base=re.sub(r'\s*<circle[^>]*(filter="url\(#glow\)"|stroke-opacity="0.25"|filter="url\(#soft\)")[^>]*/>','',svg)
img=Image.open(io.BytesIO(cairosvg.svg2png(bytestring=base.encode(),output_width=1024,output_height=1024))).convert('RGBA')
glow_svg='<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024"><g transform="translate(96 96) scale(5.2)" fill="none"><circle cx="80" cy="80" r="53" stroke="#FF8A1F" stroke-width="9"/><circle cx="117.5" cy="42.5" r="11" fill="#FF8A1F"/></g></svg>'
g=Image.open(io.BytesIO(cairosvg.svg2png(bytestring=glow_svg.encode()))).convert('RGBA').filter(ImageFilter.GaussianBlur(22))
r,gg,b,a=g.split(); a=a.point(lambda v:int(v*0.75)); g=Image.merge('RGBA',(r,gg,b,a))
bg=img.copy()
out=Image.alpha_composite(Image.alpha_composite(Image.new('RGBA',img.size,(0,0,0,255)),img),g)
# Linien und Punkt wieder scharf darüber
top=Image.open(io.BytesIO(cairosvg.svg2png(bytestring=re.sub(r'<rect[^>]*/>','',base).encode(),output_width=1024,output_height=1024))).convert('RGBA')
out=Image.alpha_composite(out,top).convert('RGB')
out.save('Mail42/Assets.xcassets/AppIcon.appiconset/AppIcon.png'); out.save('/tmp/ios-icon.png')

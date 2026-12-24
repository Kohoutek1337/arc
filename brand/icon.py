import cairocffi as cairo, math, sys
from PIL import Image, ImageDraw, ImageFont
exec(open(__import__('pathlib').Path(__file__).with_name('icon_shapes.py')).read().split("VS=[")[0])
OFF[:]=[0,168,336,0]
def sub(c,t,cx,y,size,col,fam='Barlow Condensed ExtraBold'):
    c.select_font_face(fam,cairo.FONT_SLANT_ITALIC,cairo.FONT_WEIGHT_NORMAL); c.set_font_size(size)
    e=c.text_extents(t); c.move_to(cx-e[2]/2-e[0],y); c.set_source_rgb(*col); c.show_text(t)
def plate(c):
    rr(c,8,8,496,496,80); c.set_source_rgb(*Y); c.fill_preserve(); c.set_source_rgb(*DK); c.set_line_width(12); c.stroke()
    checker(c,40,70,16,2,24,DK,Y,0)
def a(c,small):
    plate(c); word(c,58,336 if not small else 350,0.80,DK,letters=(0,1,2))
    c.rectangle(40,372,432,10); c.set_source_rgb(*DK); c.fill()
    if not small: sub(c,'AZEROTH RALLY CHAMPIONSHIP',256,438,38,DK)
def b(c,small):
    plate(c)
    c.select_font_face('Barlow Condensed Black',cairo.FONT_SLANT_ITALIC,cairo.FONT_WEIGHT_NORMAL); c.set_font_size(270 if not small else 300)
    e=c.text_extents('ARC'); y=345 if not small else 370
    c.move_to(256-e[2]/2-e[0],y); c.set_source_rgb(*DK); c.show_text('ARC')
    c.rectangle(40,372 if not small else 392,432,10); c.set_source_rgb(*DK); c.fill()
    if not small: sub(c,'AZEROTH RALLY CHAMPIONSHIP',256,438,38,DK)
for n,f in (('2a',a),('2b',b)):
    for S,small in ((512,False),(64,True)):
        sf=cairo.ImageSurface(cairo.FORMAT_ARGB32,S,S); c=cairo.Context(sf); c.scale(S/512,S/512); f(c,small); sf.write_to_png(f'v{n}_{S}.png')
sheet=Image.new('RGB',(660,330),(236,234,228)); d=ImageDraw.Draw(sheet); fnt=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf',20)
for k,(n,lab) in enumerate((('2a','2a  eigene Buchstaben'),('2b','2b  Schrift Barlow'))):
    x=k*330; A_=Image.open(f'v{n}_512.png').resize((240,240)); sheet.paste(A_,(x+10,y0:=40),A_); B_=Image.open(f'v{n}_64.png'); sheet.paste(B_,(x+260,40),B_); d.text((x+12,8),lab,fill=(30,36,32),font=fnt)
sheet.save('Icon_Auswahl_2.png')

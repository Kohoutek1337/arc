import cairocffi as cairo, math
from PIL import Image
A=[[(0,0),(50,-170),(100,-170),(150,0),(104,0),(92,-40),(58,-40),(46,0)],[(64,-80),(86,-80),(75,-118)]]
R=[[(0,0),(0,-170),(110,-170),(150,-130),(150,-92),(128,-64),(150,0),(102,0),(78,-60),(44,-60),(44,0)],[(44,-130),(94,-130),(106,-118),(106,-108),(94,-98),(44,-98)]]
C=[[(40,-170),(150,-170),(150,-126),(60,-126),(44,-110),(44,-60),(60,-44),(150,-44),(150,0),(40,0),(0,-40),(0,-130)]]
B=[[(94,-170),(152,-170),(152,-132),(108,-132)]]
OFF=[0,146,314,0]
W=464
def word(c,x,y,k,fill,shadow=None,skew=-0.24,letters=(0,1,2,3)):
    c.save(); c.translate(x,y); c.transform(cairo.Matrix(1,0,skew,1,0,0)); c.scale(k,k)
    c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)
    Ls=(A,R,C,B)
    def shape(i):
        c.new_path()
        for poly in Ls[i]:
            c.move_to(poly[0][0]+OFF[i],poly[0][1])
            for px,py in poly[1:]: c.line_to(px+OFF[i],py)
            c.close_path()
    if shadow:
        for i in letters:
            c.save(); c.translate(7,9); shape(i); c.set_source_rgb(*shadow); c.fill(); c.restore()
    for i in letters:
        shape(i); c.set_source_rgb(*fill); c.fill()
    c.restore()
def rr(c,x,y,w,h,r):
    c.new_path(); c.arc(x+r,y+r,r,math.pi,1.5*math.pi); c.arc(x+w-r,y+r,r,1.5*math.pi,0); c.arc(x+w-r,y+h-r,r,0,.5*math.pi); c.arc(x+r,y+h-r,r,.5*math.pi,math.pi); c.close_path()
def checker(c,x,y,cols,rows,q,a,b,skew=-0.24):
    c.save(); c.transform(cairo.Matrix(1,0,skew,1,-skew*y,0))
    for i in range(cols):
        for j in range(rows):
            c.rectangle(x+i*q,y+j*q,q,q); c.set_source_rgb(*(a if (i+j)%2==0 else b)); c.fill()
    c.restore()
def text(c,t,cx,y,size,col,font='DejaVu Sans Condensed'):
    c.select_font_face(font,cairo.FONT_SLANT_OBLIQUE,cairo.FONT_WEIGHT_BOLD); c.set_font_size(size)
    e=c.text_extents(t); c.move_to(cx-e[2]/2-e[0],y); c.set_source_rgb(*col); c.show_text(t)
Y=(1,0.82,0.29); WH=(0.97,0.96,0.92); DK=(0.09,0.11,0.10); RED=(0.85,0.22,0.17); BEI=(0.91,0.85,0.66)

def v2(c,small):  # yellow plate
    rr(c,8,8,496,496,80); c.set_source_rgb(*Y); c.fill_preserve(); c.set_source_rgb(*DK); c.set_line_width(12); c.stroke()
    checker(c,40,70,16,2,24,DK,Y,0)
    word(c,82,330 if not small else 340,0.72,DK)
    c.rectangle(40,370,432,10); c.set_source_rgb(*DK); c.fill()
    if not small: text(c,'AZEROTH RALLY CHAMPIONSHIP',256,430,25,DK)
def v3(c,small):  # gravel road
    rr(c,8,8,496,496,80); g=cairo.LinearGradient(0,0,0,512); g.add_color_stop_rgb(0,0.55,0.70,0.76); g.add_color_stop_rgb(0.45,0.86,0.80,0.62); g.add_color_stop_rgb(0.46,0.60,0.50,0.32); g.add_color_stop_rgb(1,0.40,0.32,0.20); c.set_source(g); c.fill()
    # road
    c.new_path(); c.move_to(170,512); c.curve_to(240,400,380,360,300,250); c.line_to(286,250); c.curve_to(340,360,200,400,40,512); c.close_path(); c.set_source_rgb(0.80,0.70,0.50); c.fill()
    rr(c,8,8,496,496,80); c.set_source_rgb(*DK); c.set_line_width(12); c.stroke()
    word(c,78,200,0.72,WH,DK)
    if not small: text(c,'AZEROTH RALLY CHAMPIONSHIP',256,250,24,DK)
def v4(c,small):  # shield with three stars
    c.new_path(); c.move_to(256,20); c.line_to(470,80); c.line_to(470,250); c.curve_to(470,380,360,460,256,500); c.curve_to(152,460,42,380,42,250); c.line_to(42,80); c.close_path()
    c.set_source_rgb(0.12,0.16,0.14); c.fill_preserve(); c.set_source_rgb(*Y); c.set_line_width(14); c.stroke()
    for i,x in enumerate((196,256,316)):
        cy=118 if i!=1 else 106; r=26 if i!=1 else 32
        c.new_path()
        for k in range(10):
            a=-math.pi/2+k*math.pi/5; rr_=r if k%2==0 else r*0.45
            c.line_to(x+rr_*math.cos(a),cy+rr_*math.sin(a))
        c.close_path(); c.set_source_rgb(*Y); c.fill()
    word(c,92,320,0.66,WH,(0,0,0))
    checker(c,150,348,10,2,20,WH,DK)
    if not small: text(c,'RALLY CHAMPIONSHIP',256,412,19,BEI)
def v5(c,small):  # rally door plate
    c.set_source_rgb(0.16,0.20,0.18); rr(c,8,8,496,496,80); c.fill()
    c.save(); c.translate(256,256); c.rotate(-0.08); c.translate(-256,-256)
    rr(c,40,130,432,250,40); c.set_source_rgb(*WH); c.fill_preserve(); c.set_source_rgb(*RED); c.set_line_width(14); c.stroke()
    rr(c,40,130,432,56,0); 
    c.rectangle(47,137,418,48); c.set_source_rgb(*RED); c.fill()
    if not small: text(c,'AZEROTH RALLY CHAMPIONSHIP',256,172,24,WH)
    word(c,84,340,0.66,DK)
    for sx,sy in ((62,208),(450,208),(62,356),(450,356)):
        c.arc(sx,sy,7,0,2*math.pi); c.set_source_rgb(0.6,0.6,0.6); c.fill()
    c.restore()
def v6(c,small):  # monogram A with checker bar
    rr(c,8,8,496,496,80); g=cairo.LinearGradient(0,0,0,512); g.add_color_stop_rgb(0,0.16,0.20,0.18); g.add_color_stop_rgb(1,0.09,0.11,0.10); c.set_source(g); c.fill()
    k=1.75 if not small else 2.0; y=380 if not small else 410
    word(c,256-75*k+30,y,k,Y,(0,0,0),letters=(0,))
    checker(c,256-75*k+20,y+18,8,2,12*k/1.75,WH,DK)
    if not small: text(c,'AZEROTH RALLY CHAMPIONSHIP',256,470,24,BEI)
VS=[('2_Startnummer',v2),('3_Schotterpiste',v3),('4_Wappen',v4),('5_Tuerschild',v5),('6_Monogramm',v6)]
if __name__ == '__main__':
  for name,f in VS:
    for S,small,suf in ((512,False,'512'),(64,True,'64')):
        sf=cairo.ImageSurface(cairo.FORMAT_ARGB32,S,S); c=cairo.Context(sf); c.scale(S/512,S/512); f(c,small); sf.write_to_png(f'v{name}_{suf}.png')
# sheet
items=[('1 Original','ARC_Icon_512.png','icon64.png')]+[(n.replace('_',' '),f'v{n}_512.png',f'v{n}_64.png') for n,_ in VS]
sheet=Image.new('RGB',(3*330,2*400),(236,234,228))
from PIL import ImageDraw, ImageFont
d=ImageDraw.Draw(sheet); fnt=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf',22)
for k,(lab,big,sm) in enumerate(items):
    x=(k%3)*330; y=(k//3)*400
    a=Image.open(big).resize((240,240)); sheet.paste(a,(x+10,y+40),a)
    b=Image.open(sm); sheet.paste(b,(x+260,y+40),b)
    d.text((x+12,y+8),lab,fill=(30,36,32),font=fnt)
sheet.save('Icon_Auswahl.png')

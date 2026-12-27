"""FGplay's valley, drawn in code pixel by pixel.

Everything the app's world is made of: skies, mountains, trees, the hero, the
critter in the tall grass, the wooden TV, the house and its furniture. No
image generator, stock art or game asset is involved; the only inputs are the
palettes and the hand-made grids in this folder.

One image pixel is one drawing pixel; the app shows it at 2 pt or more with
nearest-neighbour scaling. export.py writes the asset catalogue.
"""
import math
import pathlib
import random
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import logos
import make_font


def hx(s): s=s.lstrip('#'); return tuple(int(s[i:i+2],16) for i in (0,2,4))
INK='#2B1D3A'; Y='#FFC02E'; YL='#FFE08A'; YD='#D98A12'; CREAM='#FFF6DF'; CORAL='#F26B3A'; CORALD='#C9452B'; TEAL='#2E9E96'
BAYER=np.array([[0,8,2,10],[12,4,14,6],[3,11,1,9],[15,7,13,5]])/16+1/32
class Art:
    """Lienzo con transparencia en píxeles de dibujo."""
    def __init__(s,w,h,fill=None):
        s.w,s.h=w,h; s.a=np.zeros((h,w,4),np.uint8)
        if fill: s.a[:]=(*hx(fill),255)
    def px(s,x,y,c):
        x,y=int(x),int(y)
        if c and 0<=x<s.w and 0<=y<s.h: s.a[y,x]=(*hx(c),255)
    def rect(s,x,y,w,h,c):
        x,y,w,h=int(x),int(y),int(w),int(h); x0,y0=max(0,x),max(0,y)
        if x+w>x0 and y+h>y0: s.a[y0:max(y0,y+h),x0:max(x0,x+w)]=(*hx(c),255)
    def blit(s,o,x,y,flip=False):
        x,y=int(x),int(y); a=o.a[:,::-1] if flip else o.a
        x0,y0,x1,y1=max(0,x),max(0,y),min(s.w,x+o.w),min(s.h,y+o.h)
        if x1<=x0 or y1<=y0: return
        src=a[y0-y:y1-y,x0-x:x1-x]; m=src[...,3]>0; s.a[y0:y1,x0:x1][m]=src[m]
    def img(s): return Image.fromarray(s.a,'RGBA')
    def outline(s,c):
        m=s.a[...,3]>0; p=np.pad(m,1); n=p[:-2,1:-1]|p[2:,1:-1]|p[1:-1,:-2]|p[1:-1,2:]; s.a[n&~m]=(*hx(c),255); return s
class Tile(Art):
    """Un lienzo que se repite: lo que sale por un borde entra por el otro."""
    def px(s,x,y,c): super().px(int(x)%s.w,int(y)%s.h,c)
    def rect(s,x,y,w,h,c):
        for yy in range(int(y),int(y+h)):
            for xx in range(int(x),int(x+w)): s.px(xx,yy,c)
def sprite(rows,pal,flip=False):
    a=Art(max(map(len,rows)),len(rows))
    for y,r in enumerate(rows):
        for x,c in enumerate(r): 
            if c in pal: a.px(x,y,pal[c])
    return a
def mir(rows): return [r+r[::-1] for r in rows]
def mix(a,b,t): A,B=hx(a),hx(b); return '#%02x%02x%02x'%tuple(round(A[i]+(B[i]-A[i])*t) for i in range(3))
# ---------------------------------------------------------------- horas del día
TIMES={
'dia':dict(sky=['#3FA7B0','#5CBFBE','#86D5C8','#B7E7D0','#E4F4D3','#FFF3CF'],cloud=['#FFFDF3','#E3F3E4','#B5DDD3'],
  far=['#8FB9C4','#7399B0','#EAF6EC'],mid=['#5F8FA0','#4A7189','#DDEFE8'],wood=['#2F7E6A','#246453'],
  g=['#12473A','#1B6442','#2E8B49','#54B04A','#8FD04E','#C8E86B'],water=['#3E9FB4','#5FBEC6','#B9EBDD'],path=['#E8C583','#CFA462','#F8E2AE'],sun=('#FFF6DF','#FFE08A'),
  soil=['#6B4238','#5A3531','#7F5342','#3D2430'],amb=None),
'tarde':dict(sky=['#4A3270','#7C3F7B','#B94F78','#E76F5E','#F99B4C','#FFC76B'],cloud=['#FFD9A0','#F79A78','#C76486'],
  far=['#9A5A86','#7D4679','#FFC49A'],mid=['#6E3F72','#573164','#E88F84'],wood=['#4A3560','#3A2850'],
  g=['#2B2A45','#3B4A4C','#5C7447','#8E9A45','#CDB44C','#F6D568'],water=['#B4597C','#E98A6A','#FFD28A'],path=['#D9925E','#B5704F','#F4BC7C'],sun=('#FFF1C0','#FFD45E'),
  soil=['#5B3540','#4A2A3A','#70454A','#2F1C30'],amb=None),
'noche':dict(sky=['#14122E','#1D1B45','#2A2A60','#3A3E7C','#4D5796','#6A78AE'],cloud=['#5A679F','#454F88','#363D72'],
  far=['#3D467F','#30386C','#8C9BC8'],mid=['#2C3363','#232852','#6E7DB0'],wood=['#1B2B4A','#14203B'],
  g=['#0C1B2E','#12303B','#1B4A49','#2A6A55','#43906A','#7CC48A'],water=['#2B3A70','#445A97','#A9BCE0'],path=['#5C6390','#484E7A','#7F88B4'],sun=('#FFF6DF','#D9DCEB'),
  soil=['#3C2A3D','#302236','#4D3748','#1E1526'],amb='#1B1B4A')}
def sky(a,h,cols):
    n=len(cols)-1; ys=np.arange(h)[:,None]; xs=np.arange(a.w)[None,:]
    # bandas anchas con trama solo en el borde: cielo de cartucho, no degradado
    f=(ys/h)*len(cols); i=np.floor(f).astype(int); fr=f-i
    t=np.clip((fr-.62)/.38,0,1); up=(t>BAYER[ys%4,xs%4]); idx=np.clip(i+up,0,n)
    P=np.array([(*hx(c),255) for c in cols],np.uint8); a.a[:h]=P[np.broadcast_to(idx,(h,a.w))]
def cloud(w,seed,cols):
    r=random.Random(seed); h=max(8,int(w*.36)); a=Art(w,h+1); yy,xx=np.mgrid[:h+1,:w]; m=np.zeros((h+1,w),bool); hi=m.copy()
    n=max(3,round(w/11)); pk=r.uniform(.35,.6)
    for k in range(n):
        u=k/(n-1); cx=w*(.13+.74*u); e=max(0,1-abs(u-pk)*1.9); rr=max(2.5,min(h*.47,h*(.2+.3*e)*r.uniform(.85,1.1))); cy=h-1-max(rr*.55,h*.52*e)
        m|=(xx-cx)**2+(yy-cy)**2<=rr*rr; hi|=(xx-cx+rr*.18)**2+(yy-cy+rr*.28)**2<=(rr*.74)**2
        m[int(cy):h-1,max(0,int(cx-rr*.8)):int(cx+rr*.8)]=True
    c=np.where(m.any(0))[0]; m[h-3:h-1,c.min():c.max()+1]=True; m[h-1:,:]=False; m[h-1,c.min()+3:c.max()-2]=True
    for y in range(h+1):
        for x in range(w):
            if m[y,x]: a.px(x,y,cols[2] if y>=h-2 else cols[0] if hi[y,x] else cols[1])
    return a
def mountains(a,base,peaks,cols,seed,snow=.3):
    r=random.Random(seed); lit,dark,sn=cols
    for (px,ph,hw) in peaks:
        nz=[0]; 
        for _ in range(ph+4): nz.append(max(-4,min(4,nz[-1]+r.choice([-1,-1,0,1,1]))))
        el=[0];er=[0]
        for _ in range(ph+4): el.append(max(-2,min(2,el[-1]+r.choice([-1,0,1])))); er.append(max(-2,min(2,er[-1]+r.choice([-1,0,1]))))
        for y in range(ph):
            yy=base-ph+y; half=hw*y/ph; L=int(px-half+el[y]*(y>2)); R=int(px+half*1.06+er[y]*(y>2)); b=px+nz[y]+y*.16
            for x in range(L,R+1):
                c=lit if x<b else dark
                k=y/ph; z=snow+.07*math.sin(x*.9)+.05*math.sin(x*2.3+1)
                if k<z: c=sn if x<b else mix(sn,dark,.45)
                a.px(x,yy,c)
def pine(h,g,seed):
    r=random.Random(seed); w=int(h*.62)|1; a=Art(w+2,h+1); c=(w+2)//2; tiers=max(3,h//8); 
    a.rect(c-1,h-3,2,4,'#4A2E33')
    for t in range(tiers):
        top=int((h-3)*t/tiers*.86); bot=int((h-3)*(t+1.45)/(tiers+.45)); mw=(w/2)*(.42+.58*(t+1)/tiers)
        for y in range(top,min(h-2,bot+1)):
            k=(y-top)/max(1,bot-top); hw=mw*k; j=(y==bot)
            for x in range(int(c-hw),int(c+hw)+1):
                if j and (x+t)%3==0: continue
                d=(x-c)/max(1,hw); col=g[2] if d<-.25 else g[1] if d<.45 else g[0]
                if k>.82: col=g[0] if d>-.4 else g[1]
                if d<-.45 and r.random()<.25: col=g[3]
                a.px(x,y,col)
    return a.outline(g[0])
def tree(w,h,g,seed,fruit=None):
    r=random.Random(seed); a=Art(w+2,h+1); cw=w; ch=int(h*.74); c=w//2+1; tw=max(3,w//8)
    for y in range(ch-4,h):
        e=1 if y>h-3 else 0
        for x in range(-tw//2-e,tw//2+1+e): a.px(c+x,y,'#7B4B3A' if x<0 else '#5A3533')
    blobs=[(c,ch*.40,min(cw,ch)*.36)]
    for k in range(7):
        an=math.pi*2*k/7+r.uniform(-.2,.2); blobs.append((c+math.cos(an)*cw*.29,ch*.50+math.sin(an)*ch*.27,min(cw,ch)*r.uniform(.2,.27)))
    m=np.zeros((h+1,w+2),bool); lum=np.zeros((h+1,w+2)); yy,xx=np.mgrid[:h+1,:w+2]
    for bx,by,br in blobs:
        ins=(xx-bx)**2+(yy-by)**2<=br*br; l=-((xx-bx)*.55+(yy-by)*.85)/br; lum=np.where(ins,np.maximum(np.where(m,lum,-9),l*.7),lum); m|=ins
    glob=-((xx-c)*.5+(yy-ch*.48)*.9)/(ch*.5); lum=lum*.55+glob*.6
    for y in range(h+1):
        for x in range(w+2):
            if m[y,x]:
                v=lum[y,x]+((x*7+y*13+(x*y)%5)%7-3)*.045; col=g[4] if v>.52 else g[3] if v>.18 else g[2] if v>-.22 else g[1]
                a.px(x,y,col)
    for _ in range(int(w*h/38)):
        x,y=r.randrange(2,w),r.randrange(2,ch)
        if m[y,x] and m[y,min(w+1,x+1)] and y+1<=h and m[y+1,x]:
            v=lum[y,x]; col=g[4] if v>.1 else g[3] if v>-.25 else g[2]; a.px(x,y,col); a.px(x+1,y+1,col) if r.random()<.6 else a.px(x-1,y+1,col)
    if fruit:
        for _ in range(w//5):
            x,y=r.randrange(4,w-3),r.randrange(4,ch-3)
            if m[y,x]: a.rect(x,y,2,2,fruit); a.px(x,y,CREAM)
    return a.outline(g[0])
def bush(w,g,seed):
    r=random.Random(seed); h=int(w*.6); a=Art(w+2,h+1); yy,xx=np.mgrid[:h+1,:w+2]; m=np.zeros((h+1,w+2),bool); L=np.full((h+1,w+2),-9.)
    for cx,cy,rr in ((.24,.68,.2),(.5,.46,.27),(.76,.64,.21),(.38,.75,.2),(.62,.78,.2)):
        cx*=w; cy*=h; rr*=w*r.uniform(.94,1.06); i=((xx-cx)**2+(yy-cy)**2<=rr*rr)&(yy<h)&(yy>0); L=np.where(i,np.maximum(L,-((xx-cx)*.5+(yy-cy)*.9)/rr),L); m|=i
    for y in range(h+1):
        for x in range(w+2):
            if m[y,x]: v=L[y,x]+((x*5+y*11)%5-2)*.06; a.px(x,y,g[4] if v>.5 else g[3] if v>.05 else g[2] if v>-.4 else g[1])
    return a.outline(g[0])
FLOW=[(CREAM,Y),(CORAL,YL),('#F7A6B8',CREAM),(Y,CORAL)]
def ground(a,prof,bottom,g,seed,dens=1.0,flowers=True):
    """Prado: borde iluminado, matas dibujadas y manchas de sombra, nada de ruido suelto."""
    r=random.Random(seed)
    for x in range(a.w):
        t=int(prof(x)); 
        for y in range(max(0,t),bottom):
            d=y-t; c=g[4] if d<2 else g[3]
            if d>10+3*math.sin(x*.11+seed) and math.sin(x*.03+y*.11+seed)+.8*math.sin(x*.083-y*.05)+.6*math.sin(x*.05-y*.17+2)>1.45: c=mix(g[3],g[2],.45)
            a.px(x,y,c)
        if (x*7+seed)%5<2: a.px(x,t-1,g[4])
        if (x*7+seed)%11==0: a.px(x,t-2,g[4])
    for _ in range(int(a.w*max(0,bottom-min(prof(x) for x in range(0,a.w,4)))/95*dens)):
        x=r.randrange(a.w); t=int(prof(x))+4
        if t>=bottom-3: continue
        y=r.randrange(t,bottom-2); k=r.random()
        if k<.62:
            c=g[2] if r.random()<.7 else g[4]
            for dx,dy in ((0,0),(-1,-1),(1,-1),(-2,-2),(2,-2)): a.px(x+dx,y+dy,c)
            if r.random()<.5: a.px(x,y-2,c); a.px(x,y-1,c)
        elif k<.86: a.rect(x,y,3,1,mix(g[3],g[2],.6)); a.px(x+4,y+1,mix(g[3],g[2],.6))
        elif flowers:
            p,c=r.choice(FLOW)
            for q in range(r.choice([1,1,2,3])):
                fx,fy=x+q*5+r.randrange(-1,2),y+r.randrange(-2,3)
                for dx,dy in ((0,-1),(-1,0),(1,0),(0,1)): a.px(fx+dx,fy+dy,p)
                a.px(fx,fy,c); a.px(fx,fy+2,g[2])
def blades(w,h,g,seed,dens=1.0,tones=(0,1,2,3)):
    """Hierba alta en capas, de la más oscura a la más clara (como en el logo)."""
    r=random.Random(seed); a=Art(w,h)
    for li,tn in enumerate(tones):
        n=int(w*.17*dens); top=h*(.02+.17*li)
        for i in range(n):
            x=w*i/n+r.uniform(-3,3); bh=h-top-r.uniform(0,h*.26); lean=r.uniform(-.28,.28); bw=r.choice([4,5,6])
            for y in range(int(bh)):
                k=y/bh; cx=x+lean*bh*(1-k)**2; hw=max(.5,bw/2*min(1,k*1.5)); yy=h-bh+y
                for xx in range(int(round(cx-hw)),int(round(cx+hw))): a.px(xx,yy,g[tn] if xx<cx+hw*.2 else g[max(0,tn-1)])
                if k<.10: a.px(cx,yy,g[min(5,tn+1)])
    return a
# ---------------------------------------------------------------- personajes
HP={'O':INK,'L':'#FFE08A','Y':'#FFC02E','y':'#E8951B','W':'#FFF6DF','D':INK,'V':CORAL,'v':CORALD,'H':'#5A3148','h':'#7E4560','S':'#F7C59F','s':'#D9936F','E':INK,'R':'#EE8F78','M':'#B5563F','J':'#3D5BA9','j':'#2C4383','l':'#5E7FCB','K':'#EDE6D6','k':'#C9BDB0','P':'#4B3A5E','p':'#372A48','Z':'#E9E2D0','z':'#F26B3A','T':'#2E9E96','t':'#1F746F'}
def hero_rows():
    rows=mir(list(logos.hero)); put=logos.put
    for y in (21,22,23,24): put(rows,20,y,"EE")
    put(rows,20,22,"EW"); put(rows,13,26,"SMMMMS"); put(rows,18,25,"M")
    for y in range(20,26):
        r=rows[y]; i=max(k for k in range(32) if r[k]=="S"); rows[y]=r[:i]+"s"+r[i+1:]
    for i,t in enumerate(["DD....","DDDD..","DDDDDD","DDDDDD","DDDD..","DD...."]):
        for j,c in enumerate(t):
            if c!='.': put(rows,14+j,7+i,c)
    for y in range(5,15):
        r=rows[y]
        for x in range(23,32):
            if r[x] in 'YL': r=r[:x]+'y'+r[x+1:]
        rows[y]=r
    put(rows,24,19,"hHHHHO"); put(rows,25,24,"HHO"); put(rows,26,25,"O"); return rows
def standing_rows():
    """The hero looking at us: 27 rows of head and 14 of body."""
    body=["........OJJJJJOKKKKOJJJJJO......","......OOJJJJJJOKKKKOJJJJJJOO....",".....OlJJJJJJJJOKKOJJJJJJJJjO...","....OlJJOJJJJJJOKKOJJJJJJOJJjO..","....OJJOOJJJJJJJOOJJJJJjjOOJjO..","....OssO.OJJJJJJJJJJJJjjO.OssO..",".....OO..OYYYYYYYYYYYYyyO..OO...",".........OPPPPPPPPPPPPppO.......",".........OPPPPPPOOPPPPppO.......",".........OPPPPPO..OPPPppO.......","........OOOOOOO....OOOOOOO......","........OzzzzZO....OzzzzZO......",".......OzzzzZZO....OzzzzZZO.....",".......OOOOOOOO....OOOOOOOO....."]
    return hero_rows()[2:29]+[r[:32].ljust(32,'.') for r in body]
def standing(): return sprite(standing_rows(),HP)
def sitting_rows():
    """From behind, on the grass: 25 rows of head and 13 of body."""
    h=["................","................","............OOOO","..........OOLLLy","........OOLLYYYy",".......OLLYYYYYy","......OLYYYYYYYy",".....OLYYYYYYYYy",".....OLYYYYYYYYy","....OLYYYYYYYYYy","....OLYYYYYYYYYy","....OYYYYYYYYYYy","....OYYYYYYYYYYy","....OYYYYYYYYYYy","....OYYYYYOOOOOO","....OYYYYOHHHHHH","....OyYYYOHHhhHH","....OOyyyyVVVVVV","...OHHOOOOvvvvvv","..OHHHhHHHOOOOOO","..OHHhhHHHHhhHHH","..OHHHhHHHHHhHHH","...OHHHHhHHHHHHH","...OOHHHHHHhHHHH",".....OOHHHHHHHHH",".......OOOHHHHHH",".....OOJJJOOOOOO","....OlJJJJJJTTTT","...OlJJJJJJTTTTT","...OJJJJJJJJTTTT","..OlJJJOJJJJJJJJ","..OJJJJOJJJJJJJJ","..OJJJOOJJJJJJJJ","..OJJJO.OJJJJJJJ","...OOOPPOJJJJJJJ","...OPPPPPOJJJJJJ","..OPPPPPPPOOOOOO","..OOOOOOOOO....."]
    rows=mir(h); out=[]
    for y,r in enumerate(rows):
        r=list(r)
        for x in range(21,32):
            if y<18 and r[x]=='Y': r[x]='y' if x>22 else 'Y'
            if r[x]=='L': r[x]='Y'
            if r[x]=='l': r[x]='J'
            if y>26 and r[x]=='J' and x>22: r[x]='j'
            if y>17 and r[x]=='h': r[x]='H'
        out.append(''.join(r))
    # un mechón suelto y el botón de la gorra
    out[1]="..............OYyO..............."[:32]; return out
def sitting_back(): return sprite(sitting_rows(),HP)
def critter(leaf=True,blink=False,g=None):
    """El de la hierba alta: una bola de pelo oscuro con ojos enormes."""
    b='#0F2B2B'; m='#1B4442'; l='#2C6660'
    r=["............","......bbbbbb","....bbmmmmmm","...bmmmmmmmm","..bmmlmmmmmm","..bmlmmmmmmm",".bmmmmeeeemm",".bmlmeeeeeem",".bmmmeeeooem",".bmmmeeeooem","bmmmmeeeooem","bmmmmeeeooem","bmmmmmeeeemm","bmmmmmmmmmmm","bmmmpmmmmmbb","bmmmmmmmmmmm",".bmmmmmmmmmm",".bbmmmbmmmmm","..bbbbbbbbbb"]
    if blink: r=[x if not 6<=i<=12 else (x.replace('e','m').replace('o','m') if i!=10 else ".bmmmeeeeeem".replace('.','b')) for i,x in enumerate(r)]
    a=sprite(mir(r),{'b':b,'m':m,'l':l,'e':CREAM,'o':INK,'p':'#C96C6C'})
    # el brillo de los dos ojos mira al mismo lado
    if not blink:
        for x in (8,14): a.rect(x,8,2,4,INK); a.px(x,8,'#FFFFFF')
        for x in (9+1,15+1): a.rect(x,8,0,0,INK)
    if leaf:
        o=Art(a.w,a.h+7); o.blit(a,0,7)
        for x,y,c in [(12,7,'#1B6442'),(12,6,'#1B6442'),(12,5,'#2E8B49'),(11,5,'#54B04A'),(10,4,'#8FD04E'),(9,3,'#8FD04E'),(8,3,'#54B04A'),(9,4,'#54B04A'),(10,5,'#2E8B49'),(9,5,'#2E8B49'),(8,4,'#2E8B49'),(13,4,'#54B04A'),(14,3,'#8FD04E'),(15,2,'#C8E86B'),(16,2,'#8FD04E'),(15,3,'#54B04A'),(14,4,'#2E8B49'),(16,3,'#2E8B49'),(13,5,'#2E8B49')]: o.px(x,y,c)
        return o
    return a
# ---------------------------------------------------------------- cosas
WD=['#A8683F','#8A5037','#C98A54','#5E3430','#E3AE72']
def plank(w,h,seed=1,c=WD):
    r=random.Random(seed); a=Art(w,h,c[0]); a.rect(0,0,w,1,c[4]); a.rect(0,1,w,1,c[2]); a.rect(0,h-2,w,1,c[1]); a.rect(0,h-1,w,1,c[3])
    for _ in range(w*h//70):
        x,y=r.randrange(w),r.randrange(2,max(3,h-2)); a.rect(x,y,r.randrange(4,13),1,c[1] if r.random()<.7 else c[2])
    for _ in range(max(1,w//60)):
        x,y=r.randrange(4,max(5,w-6)),r.randrange(3,max(4,h-4)); a.rect(x,y,3,2,c[3]); a.px(x+1,y,c[1])
    return a
def tv(sw,sh,g=None):
    """Tele de madera con patas y antena. Devuelve dibujo y hueco de la pantalla."""
    side=6; bar=17; w=sw+side*2+4; h=sh+side+4+bar; ant=17; leg=8; a=Art(w+4,h+ant+leg)
    x0,y0=2,ant; cx=w//2
    for (tx,ty) in ((cx-24,0),(cx+22,3)):
        n=ant-ty
        for i in range(n): x=cx+(tx-cx)*(1-i/n); a.rect(x,ty+i,1 if i%2 else 2,1,'#8D86A0')
        a.rect(tx-1,ty,3,3,CORAL); a.px(tx-1,ty,'#FFC9A8')
    a.rect(cx-7,ant-3,14,3,INK); a.rect(cx-6,ant-2,12,1,'#8D86A0')
    for lx in (x0+9,x0+w-15):
        a.rect(lx,ant+h-1,6,leg,INK); a.rect(lx+1,ant+h-1,3,leg-1,WD[1])
    b=plank(w-2,h-2,4); a.rect(x0,y0+1,w,h-2,INK); a.rect(x0+1,y0,w-2,h,INK); a.blit(b,x0+1,y0+1)
    a.rect(x0+1,y0+1,1,h-2,WD[2]); a.rect(x0+w-2,y0+1,1,h-2,WD[3])
    sx,sy=x0+side+2,y0+side+1; a.rect(sx-3,sy-2,sw+6,sh+4,INK); a.rect(sx-2,sy-3,sw+4,sh+6,INK); a.rect(sx-1,sy-1,sw+2,sh+2,'#4B3A5E')
    ky=sy+sh+4; 
    for i in range(4): a.rect(x0+10,ky+1+i*2,34,1,WD[3]); a.rect(x0+10,ky+2+i*2,34,1,WD[2])
    for i,kx in enumerate((x0+w-20,x0+w-35)):
        for yy in range(9):
            for xx in range(9):
                if (xx-4)**2+(yy-4)**2<=19: a.px(kx+xx,ky+yy,INK if (xx-4)**2+(yy-4)**2>11 else CREAM if (xx+yy)<7 else '#D8C7A6')
        a.rect(kx+4,ky+2,1,3,INK) if i==0 else a.rect(kx+4,ky+4,3,1,INK)
    a.rect(x0+w-46,ky+3,3,3,CORAL); a.px(x0+w-46,ky+3,'#FFC9A8')
    return a,(sx,sy)
def house(lit=False,g=None):
    a=Art(66,62); wall='#F3E3BE' if not lit else '#8F89A8'; ws='#D9BE8E' if not lit else '#6F6A90'; R=['#E2583B','#B73C33','#F58A5B'] if not lit else ['#7E3A55','#5F2C4B','#A25368']
    a.rect(44,3,9,16,INK); a.rect(45,4,7,14,'#A9736B' if not lit else '#6A4D66'); a.rect(45,7,7,1,'#7F5054'); a.rect(45,12,7,1,'#7F5054'); a.rect(43,2,11,3,INK); a.rect(44,3,9,1,'#C79488')
    for y in range(26):
        hw=int(10+y*.9); 
        for x in range(33-hw,33+hw): a.px(x,6+y,R[0] if (y%5) else R[1])
        for x in range(33-hw+(y//5%2)*3,33+hw,6): 
            if y%5: a.px(x,6+y,R[1])
        a.px(33-hw,6+y,R[2]); a.px(33-hw+1,6+y,R[2]); a.px(33-hw-1,6+y,INK); a.px(33+hw,6+y,INK)
    a.rect(23,5,20,1,INK); a.rect(24,6,18,1,R[2]); a.rect(1,32,64,3,INK); a.rect(2,32,62,2,R[1])
    a.rect(8,35,50,25,INK); a.rect(9,35,48,24,wall); a.rect(9,35,48,2,ws); a.rect(51,35,6,24,ws)
    for x,y in ((12,41),(14,42),(40,55),(42,54),(28,39)): a.rect(x,y,3,1,ws)
    a.rect(26,41,13,19,INK); a.rect(27,42,11,18,WD[0]); a.rect(27,42,11,1,WD[2]); a.rect(31,42,1,18,WD[1]); a.rect(35,42,1,18,WD[1]); a.rect(35,51,2,2,Y)
    gl=Y if lit else '#8FD6D0'
    for wx in (12,43):
        a.rect(wx,42,11,11,INK); a.rect(wx+1,43,9,9,gl); a.rect(wx+5,43,1,9,INK); a.rect(wx+1,47,9,1,INK); a.rect(wx+1,43,3,1,CREAM); a.rect(wx-1,53,13,2,WD[1])
        for i in range(4): a.rect(wx+i*3,51,2,2,[CORAL,Y,'#F7A6B8',CREAM][i]); 
        a.rect(wx-1,53,13,1,'#2E8B49')
    a.rect(6,59,54,2,'#8D7F86' if not lit else '#4C4768'); return a
def signpost(text='FG'):
    y0=1; a=Art(30,30); a.rect(13,10,5,20,INK); a.rect(14,10,3,20,WD[1]); a.rect(14,10,1,20,WD[0]); a.rect(0,1,30,15,INK); a.rect(1,0,28,17,INK); a.blit(plank(28,15,7),1,1)
    x=15-sum(make_font.pixels(c,True)[1] for c in text)//2+1
    for c in text:
        cells,w=make_font.pixels(c,True)
        for cx,cy in cells: a.px(x+cx,y0+cy,INK)
        x+=w
    for x in (3,26): a.px(x,3,WD[3]); a.px(x,12,WD[3])
    return a
def fence(w,lit=False):
    a=Art(w,16); c=['#FFF6DF','#D8C7A6'] if not lit else ['#8F95BE','#6A6F9C']
    for y in (4,9): a.rect(0,y-1,w,4,INK); a.rect(0,y,w,1,c[0]); a.rect(0,y+1,w,1,c[1])
    for x in range(1,w,11): a.rect(x,1,6,15,INK); a.rect(x+1,0,4,1,INK); a.rect(x+1,1,3,14,c[0]); a.rect(x+4,2,1,13,c[1])
    return a
def lantern(on=True):
    a=Art(11,17); a.rect(5,0,1,4,INK); a.rect(3,4,5,1,INK); a.rect(2,5,7,1,INK); a.rect(1,6,9,9,INK); a.rect(2,7,7,7,Y); a.rect(3,8,5,5,YL); a.rect(4,9,3,4,'#FFFFFF'); a.rect(2,15,7,1,INK); a.rect(3,16,5,1,'#8D86A0'); a.rect(1,10,1,1,INK); return a
def glow(s,x,y,r,col,k=.5):
    yy,xx=np.mgrid[:s.h,:s.w]; d=np.sqrt((xx-x)**2+((yy-y)*1.1)**2)/r; lv=np.clip(1-d,0,1); q=np.floor(lv*5+BAYER[yy%4,xx%4]*.9)/5*k
    c=np.array(hx(col)); s.a[...,:3]=(s.a[...,:3]*(1-q[...,None])+c*q[...,None]).astype(np.uint8)
def soil(a,y0,prof,cols,seed,calm=()):
    """Tierra en corte: capas, piedras, raíces y algún hueso."""
    r=random.Random(seed)
    for x in range(a.w):
        t=int(prof(x))
        for y in range(t,a.h):
            d=y-t; w=3*math.sin(x*.05+y*.01)+2*math.sin(x*.13); c=cols[0]
            if (d+w)%46>33: c=cols[1]
            if (d+w)%46>=33 and (d+w)%46<34.2: c=cols[2]
            a.px(x,y,c)
    n=a.w*(a.h-y0)//260
    for _ in range(n):
        x,y=r.randrange(a.w),r.randrange(y0,a.h); k=r.random()
        if y<prof(x)+4 or (k>=.7 and any(c0-10<y<c1 for c0,c1 in calm)): continue
        if k<.45: a.rect(x,y,2,1,cols[2] if r.random()<.5 else cols[3])
        elif k<.7: a.px(x,y,cols[3]); a.px(x+1,y+1,cols[3])
        elif k<.88:
            w=r.randrange(4,9); h=max(3,int(w*.7)); s=Art(w,h)
            for yy in range(h):
                for xx in range(w):
                    if ((xx-w/2+.5)/(w/2))**2+((yy-h/2+.5)/(h/2))**2<=1.05: s.px(xx,yy,'#A99AA0' if yy<h*.35 else '#8A7A86' if yy<h*.7 else '#6B5C70')
            o=Art(w+2,h+2); o.blit(s,1,1); a.blit(o.outline(cols[3]),x,y)
def fossil():
    c='#F1E2C0'; d='#C9B08A'; a=Art(22,16)
    for t in range(0,100): 
        an=t*.16; rr=1+t*.072; x,y=8+math.cos(an)*rr,8+math.sin(an)*rr*.95; a.px(x,y,c); a.px(x+1,y,c if t%5 else d)
    return a.outline('#3D2430')
def bone():
    return sprite([".cc......cc.","cccc....cccc","ccccccccccccc","cdccccccccdc","cccc....cccc",".dc......cd."],{'c':'#F1E2C0','d':'#C9B08A'}).outline('#3D2430')
def crystal(c1='#7CE0D4',c2='#3BA7A7',c3='#D8FFF4'):
    return sprite(["....a......","...aba.....","...abb.a...","..aabbaba..","..aabbabb..",".aaabbabbb.",".aaabbabbb.","aaaabbabbbb","aaaabbabbbb"],{'a':c1,'b':c2}).outline('#3D2430')
def root_(h,seed):
    r=random.Random(seed); a=Art(26,h); x=13.
    for y in range(h):
        x+=r.choice([-.7,-.3,0,.3,.7]); w=max(1,round(4*(1-y/h))); a.rect(x-w/2,y,w+1,1,'#8A5B48'); a.rect(x-w/2,y,1,1,'#A8735A')
        if y%9==5:
            d=r.choice([-1,1])
            for k in range(6): a.px(x+d*(k+2),y+k*.7,'#8A5B48')
    return a
def vista(a,t,hz,seed=1,house_at=None,sun=(160,34),peaks=None,lake=True):
    """Cielo, montañas, bosque y lago hasta la línea del horizonte hz."""
    T=TIMES[t]; r=random.Random(seed); sky(a,hz+4,T['sky'])
    if t=='noche':
        for _ in range(a.w*hz//170):
            x,y=r.randrange(a.w),r.randrange(int(hz*.8)); a.px(x,y,r.choice(['#FFF6DF','#B9BEE6','#8A90CC']))
            if r.random()<.1:
                for d in ((1,0),(-1,0),(0,1),(0,-1)): a.px(x+d[0],y+d[1],'#8A90CC')
                a.px(x,y,'#FFFFFF')
    sx,sy=sun; R=11
    for y in range(-R-4,R+5):
        for x in range(-R-4,R+5):
            d=x*x+y*y
            if d<=R*R: a.px(sx+x,sy+y,T['sun'][0] if t!='noche' or (x+5)**2+(y+3)**2>60 or True else None)
            elif d<=(R+3)**2 and (x+y)%2==0: a.px(sx+x,sy+y,T['sun'][1])
    if t=='noche':
        for x,y,q in ((-4,-3,3),(3,2,2),(2,-6,1),(-2,5,2)):
            for yy in range(-q,q+1):
                for xx in range(-q,q+1):
                    if xx*xx+yy*yy<=q*q: a.px(sx+x+xx,sy+y+yy,'#D9D3C8')
    return T

def fondo(W,hz,t,seed=3,sun=None,clouds=((18,50,44),(118,64,34)),scale=1.0,lake=None,far_dx=0):
    """Cielo + montañas + bosque + lago. Devuelve un lienzo de alto hz+30."""
    T=TIMES[t]; a=Art(W,hz+40); vista(a,t,hz,seed,sun=sun or (int(W*.82),int(hz*.5)))
    for i,(x,y,w) in enumerate(clouds): a.blit(cloud(w,seed*7+i,T['cloud']),x,y)
    r=random.Random(seed)
    n=max(3,W//58); far=[(int(W*(k+.5)/n+r.randrange(-12,13)+far_dx),int(r.randrange(26,44)*scale),int(r.randrange(26,40)*scale)) for k in range(n)]
    mountains(a,hz-6,far,T['far'],seed,.36)
    n=max(3,W//44); mid=[(int(W*(k+.2)/n+r.randrange(-10,11)),int(r.randrange(14,26)*scale),int(r.randrange(20,34)*scale)) for k in range(n+1)]
    mountains(a,hz-1,mid,T['mid'],seed+5,.16)
    # línea de bosque lejano
    for x in range(-2,W+4,4):
        h=int((9+4*math.sin(x*.07+seed)+r.randrange(0,5))*scale); c=T['wood']
        for y in range(h):
            hw=1+int(y*.34)
            for xx in range(-hw,hw+1): a.px(x+xx,hz-h+y+2,c[0] if xx<0 else c[1])
    a.rect(0,hz+2,W,38,T['wood'][1])
    if lake:
        x0,x1=lake
        for y in range(hz+1,hz+16):
            k=(y-hz)/15
            for x in range(int(x0-10*k),int(x1+14*k)):
                m=(x*3+y*17)%29; c=T['water'][2] if m<5 and (y%3==0) else T['water'][1] if (y%2==0 and (x+y*5)%13<7) else T['water'][0]; a.px(x,y,c)
    return a,T

def ventana_casa(w,h,t='noche'):
    T=TIMES[t]; a=Art(w+12,h+14); v,_=fondo(w,int(h*.72),t,12,sun=(int(w*.74),int(h*.26)),clouds=((2,int(h*.3),20),),scale=.55); 
    ground(v,lambda x: h*.76+2*math.sin(x*.14),h+30,T['g'],3,.5,False); v.blit(pine(20,T['g'],2),4,int(h*.76)-14); v.blit(pine(15,T['g'],3),16,int(h*.76)-9)
    a.rect(0,0,w+12,h+9,INK); a.rect(1,1,w+10,h+7,WD[0]); a.rect(1,1,w+10,1,WD[4]); a.rect(4,4,w+4,h+2,INK); c=Art(w,h+0); c.blit(v,0,0); a.blit(c,6,5); a.rect(6+w//2-1,5,3,h,INK); a.rect(6+w//2,5,1,h,WD[2]); a.rect(6,5+h//2-1,w,3,INK); a.rect(6,5+h//2,w,1,WD[2])
    a.rect(0,h+8,w+12,5,INK); a.rect(1,h+9,w+10,3,WD[2]); 
    # cortinas
    for sx,d in ((0,1),(w+11,-1)):
        for y in range(1,h+3):
            n=int(9-5*math.sin(min(1,y/(h*.75))*math.pi/2)+ (2 if y>h*.8 else 0)); 
            for k in range(n): a.px(sx+d*k,y,CORALD if (k%4==3) else CORAL)
            a.px(sx+d*n,y,INK)
    a.rect(0,0,w+12,3,INK); a.rect(1,1,w+10,1,WD[4]); return a

def cuadro(w,h,draw):
    a=Art(w+6,h+6); a.rect(0,0,w+6,h+6,INK); a.rect(1,1,w+4,h+4,Y); a.rect(1,1,w+4,1,YL); a.rect(2,2,w+2,h+2,INK); i=Art(w,h,'#BFE6D9'); draw(i); a.blit(i,3,3); return a

def planta():
    g=TIMES['dia']['g']; a=Art(24,34); a.blit(blades(24,24,g,3,1.3),0,0); a.rect(5,21,14,12,INK); a.rect(6,22,12,10,CORAL); a.rect(6,22,12,3,'#FF9A70'); a.rect(16,25,2,7,CORALD); a.rect(4,20,16,4,INK); a.rect(5,21,14,2,'#FF9A70'); return a

def consola():
    a=Art(30,20); a.rect(1,0,28,20,INK); a.rect(0,1,30,18,INK); a.rect(1,1,28,18,CREAM); a.rect(1,16,28,3,'#D8C7A6'); a.rect(8,3,14,11,INK); a.rect(9,4,12,9,'#5FBEC6'); a.rect(10,10,10,3,'#54B04A'); a.rect(13,7,3,4,Y); a.rect(3,6,1,3,INK); a.rect(2,7,3,1,INK); a.rect(24,5,3,3,CORAL); a.rect(25,10,3,3,Y); return a

def lampara():
    a=Art(16,40)
    for y in range(12): a.rect(3-y//4,y,10+2*(y//4),1,Y if y<10 else YD); 
    a.outline(INK); a.rect(7,12,2,24,INK); a.rect(4,36,8,3,INK); return a

def alfombra(w,h):
    a=Art(w,h)
    for y in range(h):
        for x in range(w):
            d=((x-w/2)/(w/2))**2+((y-h/2)/(h/2))**2
            if d<1: a.px(x,y,CORALD if d>.86 else '#FFE3A0' if d>.7 else CORAL if d>.36 else '#FFE3A0' if d>.26 else TEAL)
    return a.outline(INK)

def fuego():
    r=["........O.......",".......OO.......","......OYO...O...",".....OYYO..OO...","....OYYYOOOYO...","...OCYYYYYYYYO..","...OCYLLYYYCO...","..OCYYLLLYYCCO..","..OCYLWWLLYCCO..","..OCYLWWWLYCCO..","...OCYLWWLYCO...","....OCYLLYCO....","..OOOOOOOOOOOO..",".OBBbOBBbOBBbbO.","OBbbOBBBBBOBbbbO",".OOOOOOOOOOOOOO."]
    return sprite(r,{'O':INK,'Y':Y,'L':YL,'W':'#FFFFFF','C':CORAL,'B':WD[0],'b':WD[1]})

def tienda():
    a=Art(84,54)
    for y in range(48):
        hw=int(4+y*.78)
        for x in range(42-hw,42+hw+1):
            k=((x-42)/max(1,hw)); band=int((k+1)*3.5)%2; c=(CORAL if band else CREAM) if k<.45 else (CORALD if band else '#D8C7A6'); a.px(x,4+y,c)
    for y in range(28):
        hw=int(y*.5)
        for x in range(36-hw,36+hw+1): a.px(x,24+y,'#372A48' if abs(x-36)<hw-1 else YD)
    a.outline(INK); a.rect(41,0,3,6,WD[1]); a.rect(44,0,9,5,INK); a.rect(44,1,8,3,Y); return a

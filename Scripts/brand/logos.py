#!/usr/bin/env python3
"""Draws the three FGplay logos, pixel by pixel, on a 32x32 grid.

    python3 Scripts/brand/logos.py <output-folder>

Writes a 1024 px master of each logo in its normal, dark and tinted
appearance. Scripts/generate-brand-assets.swift turns them into the app icons
and the marks used inside the app. Needs Pillow.
"""
from PIL import Image,ImageDraw
import math
def hx(s): s=s.lstrip('#'); return tuple(int(s[i:i+2],16) for i in (0,2,4))
def fromrows(rows,pal):
    im=Image.new('RGB',(32,32)); 
    for y,r in enumerate(rows):
        assert len(r)==32,(y,len(r),r)
        for x,c in enumerate(r): im.putpixel((x,y),hx(pal[c]))
    return im
def mirror(left): return [l+l[::-1] for l in left]
def put(rows,x,y,s):
    r=rows[y]; rows[y]=r[:x]+s+r[x+len(s):]
# ---------- 1. El protagonista
hero=[
"................",
"................",
"............OOOO",
"..........OOLLLL",
"........OOLLYYYY",
".......OLLYYYYYY",
"......OLYYYYWWWW",
".....OLYYYWWWWWW",
".....OYYYWWWWWWW",
"....OYYYYWWWWWWW",
"....OYYYYWWWWWWW",
"....OYYYYWWWWWWW",
"....OyYYYWWWWWWW",
"....OyYYYYWWWWWW",
"...OOyyYYYYYYYYY",
"..OvvvvvvvvvvvVV",
"..OvvvvvvvVVVVVV",
"..OOvvvvvvvvvvvv",
".OHHOOOOOOOOOOOO",
".OHHHHhsssssssss",
".OHHHhSSSSSSSSSS",
"..OHHHSSSSEESSSS",
"..OHHSSSSSEWSSSS",
"..OHHSSSSSEESSSS",
"...OOSSSSSEESSSS",
"....OSSRRSSSSSSS",
".....OSSSSSSSSSM",
"......OOsSSSSSSS",
".......OOOssssss",
".....OOJJJOOOOOO",
"....OJJJJJJKKKKK",
"...OJJJJJJJJKKKK",
]
def logo1(pal=None):
    rows=mirror(hero)
    # right eye highlight on the same side as the left one
    for y in (21,22,23,24): put(rows,20,y,"EE")
    put(rows,20,22,"EW")
    put(rows,13,26,"SMMMMS"); put(rows,18,25,"M")
    for y in range(20,26):
        r=rows[y]; i=max(k for k in range(32) if r[k]=="S") if "S" in r else None
        if i: rows[y]=r[:i]+"s"+r[i+1:]
    # play cursor on the cap badge
    tri=["DD....","DDDD..","DDDDDD","DDDDDD","DDDD..","DD...."]
    for i,t in enumerate(tri):
        for j,c in enumerate(t):
            if c!='.': put(rows,14+j,7+i,c)
    # light side / dark side of the cap
    for y in range(5,15):
        r=rows[y]
        for x in range(23,32):
            if r[x] in 'YL': r=r[:x]+'y'+r[x+1:]
        rows[y]=r
    # loose lock of hair to the right: sprites are never symmetric
    put(rows,24,19,"hHHHHO"); put(rows,25,24,"HHO"); put(rows,26,25,"O")
    p={'.':'#2E9E96','O':'#2B1D3A','L':'#FFE08A','Y':'#FFC02E','y':'#E8951B','W':'#FFF6DF','D':'#2B1D3A','V':'#F26B3A','v':'#C9452B',
       'H':'#5A3148','h':'#7E4560','S':'#F7C59F','s':'#D9936F','E':'#2B1D3A','R':'#EE8F78','M':'#B5563F','J':'#3D5BA9','K':'#EDE6D6'}
    if pal: p.update(pal)
    return fromrows(rows,p)
# ---------- 2. La hierba alta
def leaf(px,rows,x,y,m):
    for j,r in enumerate(rows):
        for i,c in enumerate(r):
            if c in m and 0<=x+i<32 and 0<=y+j<32: px[x+i,y+j]=hx(m[c])
UP=["....a...","....a...","...aab..","...aab..","...aab..","..aaabb.","..aaabb.","..aaabb.","..aaabb.",".aaaabbb",".aaaabbb",".aaaabbb",".aaaabbb","aaaaabbb","aaaaabbb","aaaaabbb"]
LE=["a.......","aa......",".aab....",".aaab...","..aab...","..aaab..","..aaabb.","...aabb.","...aaabb","...aaabb","...aaabb","...aaabb","...aaabb","...aaabb","...aaabb","...aaabb"]
RI=[r[::-1].replace('a','#').replace('b','a').replace('#','b') for r in LE]
def logo2(p=None):
    c=dict(bg='#124A3E',b1='#1D6B4A',b1e='#185A44',b2='#2F9B4E',b2e='#23804A',b3='#86CF4C',b3e='#55B34C',hole='#0B2A28',eye='#FFF1C2',pup='#0B2A28',glow='#FFC02E')
    if p: c.update(p)
    im=Image.new('RGB',(32,32),hx(c['bg'])); px=im.load()
    B={'a':c['b1'],'b':c['b1e']}; M={'a':c['b2'],'b':c['b2e']}; F={'a':c['b3'],'b':c['b3e']}
    for x,y,L in [(3,2,LE),(12,0,UP),(21,2,RI),(-3,4,UP),(27,4,UP)]: leaf(px,L,x,y,B)
    for y in range(8,27):
        for x in range(3,29):
            if ((x-15.5)/12.2)**2+((y-17.5)/8.8)**2<=1: px[x,y]=hx(c['hole'])
    for x,y,L in [(-3,9,UP),(27,9,UP),(1,12,LE),(23,12,RI)]: leaf(px,L,x,y,M)
    for y in range(25,32):
        for x in range(32): px[x,y]=hx(c['b2e'])
    for ex in (8,19):
        for y in range(13,19):
            for x in range(ex,ex+5):
                if y in(13,18) and x in(ex,ex+4): continue
                px[x,y]=hx(c['eye'])
        for y in range(14,18):
            for x in ((ex+2,ex+3) if ex<15 else (ex+1,ex+2)): px[x,y]=hx(c['pup'])
    for x,y,L in [(-2,19,LE),(3,21,UP),(8,24,UP),(13,22,UP),(18,24,UP),(22,21,UP),(27,19,RI)]: leaf(px,L,x,y,F)
    return im
# ---------- 3. FG
def logo3(p=None):
    c=dict(bg='#F4B62B',ink='#2B1D3A',sh='#CF8A1E',cur='#FFF8E6',curs='#E9C27A')
    if p: c.update(p)
    im=Image.new('RGB',(32,32),hx(c['bg'])); d=ImageDraw.Draw(im)
    def shape(oy,ink,cur):
        def R(x0,y0,x1,y1,k): d.rectangle([x0,y0+oy,x1,y1+oy],fill=hx(k))
        R(3,7,7,24,ink); R(3,7,14,11,ink)                                   # F: stem and top arm
        for j,w in enumerate([2,4,6,7,6,4,2]): R(8,14+j,7+w,14+j,cur)       # F: its middle arm is the menu cursor
        R(17,7,28,11,ink); R(17,7,21,24,ink); R(17,20,28,24,ink); R(24,15,28,24,ink); R(23,15,28,18,ink)
    shape(2,c['sh'],c['sh']); shape(0,c['ink'],c['cur'])
    return im,d,c

GRAY_LOW, GRAY_HIGH = 16, 236
def gray(color):
    """Luminance as a neutral gray: the tinted icon is coloured by the system."""
    r,g,b=hx(color); l=(.2126*r+.7152*g+.0722*b)/255
    v=round(GRAY_LOW+(GRAY_HIGH-GRAY_LOW)*l); return '#%02x%02x%02x'%(v,v,min(255,v+4))
def tinted(im,background):
    """Everything in gray; `background` maps ground colours to near black."""
    out=Image.new('RGB',im.size); table={}
    for y in range(im.height):
        for x in range(im.width):
            c='#%02x%02x%02x'%im.getpixel((x,y))
            if c not in table: table[c]=hx(background.get(c) or gray(c))
            out.putpixel((x,y),table[c])
    return out
def appearances():
    hero=logo1(); grass=logo2(); letters=logo3()[0]
    return {
        'hero':(hero,logo1({'.':'#17454A'}),tinted(hero,{'#2e9e96':'#242428','#2b1d3a':'#101014'})),
        'grass':(grass,logo2(dict(bg='#0A2B27',b1='#124A3B',b1e='#0F3F36')),
                 tinted(logo2(dict(bg='#0A2B27',b1='#124A3B',b1e='#0F3F36')),{'#0a2b27':'#101014','#0b2a28':'#101014'})),
        'letters':(letters,logo3(dict(bg='#2B1D3A',ink='#FFC02E',sh='#1B1126'))[0],
                   tinted(logo3(dict(bg='#2B1D3A',ink='#FFC02E',sh='#1B1126'))[0],{'#2b1d3a':'#1d1d21','#1b1126':'#101014'})),
    }
if __name__=='__main__':
    import os,sys
    if len(sys.argv)!=2: sys.exit(__doc__)
    os.makedirs(sys.argv[1],exist_ok=True)
    for name,images in appearances().items():
        for suffix,im in zip(('','-dark','-tinted'),images):
            im.resize((1024,1024),Image.NEAREST).save(os.path.join(sys.argv[1],f'{name}{suffix}.png'),optimize=True)

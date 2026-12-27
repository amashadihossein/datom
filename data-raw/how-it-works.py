# Draws the picture on the front page: one drawing, two sets of colors. It has no
# background and no fills, so the page shows through in light and in dark.
# From the repo root:
#   python3 data-raw/how-it-works.py light > man/figures/how-it-works.svg
#   python3 data-raw/how-it-works.py dark  > man/figures/how-it-works-dark.svg
import sys, random
INK,TEXT,BLUE,QUIET,LINE=dict(light=('#212529','#495057','#2F6690','#6C757D','#343A40'),
                              dark=('#F1F3F5','#CED4DA','#7DB4DE','#A3ABB3','#D5D9DD'))[sys.argv[1]]
random.seed(7); o=[]; a=o.append
j=lambda k=1.3: random.uniform(-k,k)
f=lambda v: f'{v:.1f}'
SANS="font-family=\"'Avenir Next','Nunito Sans','Segoe UI',Helvetica,Arial,sans-serif\""
MONO='font-family="SFMono-Regular,Menlo,Consolas,monospace"'
def text(x,y,s,size=17,fill=TEXT,w=400,anc='start',mono=False,it=False):
    a(f'<text x="{x}" y="{y}" {MONO if mono else SANS} font-size="{size}" font-weight="{w}" fill="{fill}" text-anchor="{anc}"'+(' font-style="italic"' if it else '')+f'>{s}</text>')
def path(d,col=LINE,sw=2.4): a(f'<path d="{d}" fill="none" stroke="{col}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"/>')
def seg(x1,y1,x2,y2,k=1.3):  # a line with a slight hand-drawn bow
    return f'Q{f((x1+x2)/2+j(k))} {f((y1+y2)/2+j(k))} {f(x2)} {f(y2)}'
def rect(x,y,w,h,r,sw,k=1.6,col=LINE):
    X,Y=x+w,y+h
    path(f'M{x+r} {y}'+seg(x+r,y,X-r,y,k)+f'Q{X} {y} {X} {y+r}'+seg(X,y+r,X,Y-r,k)+f'Q{X} {Y} {X-r} {Y}'+seg(X-r,Y,x+r,Y,k)+f'Q{x} {Y} {x} {Y-r}'+seg(x,Y-r,x,y+r,k)+f'Q{x} {y} {x+r} {y}Z',col,sw)
def table(x,y,w,h,col=LINE):
    rect(x,y,w,h,5,2.4,1.0,col); hd=14
    path(f'M{x} {y+hd}'+seg(x,y+hd,x+w,y+hd,.8),col,1.8)
    for q in (1/3,2/3): X=x+w*q; path(f'M{f(X)} {y+hd}'+seg(X,y+hd,X,y+h,.8),col,1.6)
    n=int(w//9)
    for i in range(1,n): X=x+i*w/n; path(f'M{f(X-3)} {y+hd-3}L{f(X+3)} {y+3.5}',QUIET,1.2)
def script(x,y,w,h,sw=2.4,col=LINE):  # a page with a folded corner and a few lines of code
    c=w*.28
    path(f'M{x+3} {y}'+seg(x+3,y,x+w-c,y,.7)+f'L{f(x+w)} {f(y+c)}'+seg(x+w,y+c,x+w,y+h,.7)+seg(x+w,y+h,x,y+h,.7)+seg(x,y+h,x,y+3,.7)+f'Q{x} {y} {x+3} {y}Z',col,sw)
    if w>30:
        path(f'M{f(x+w-c)} {y}V{f(y+c)}H{f(x+w)}',sw=1.6)
        for dy,a0,b0 in ((.40,.18,.62),(.56,.32,.80),(.72,.32,.68),(.88,.18,.50)): path(f'M{f(x+w*a0)} {f(y+h*dy)}H{f(x+w*b0)}',QUIET,1.8)
def arrow(x1,x2,y): path(f'M{x1} {y}C{x1+28} {y-9} {x2-34} {y-9} {x2} {y}M{x2-13} {y-10}L{x2} {y}L{x2-14} {y+7}',BLUE,2.6)
a('<svg xmlns="http://www.w3.org/2000/svg" viewBox="40 14 1030 344" role="img" aria-label="Your code and the history of your tables go to storage_code. The data goes to storage_data. Anyone can read any version of a table from there: here, version 1, shown with the code saved with it.">')
script(80,62,54,66); text(107,156,'your code',18,INK,600,'middle')
text(224,96,'save',17,BLUE,600,'middle',True); arrow(166,286,122)
table(70,222,74,62); text(107,312,'your table',18,INK,600,'middle')
text(224,254,'datom_write()',17,BLUE,600,'middle',True); arrow(166,286,280)
rect(305,26,490,150,14,2.6); rect(305,196,490,150,14,2.6)
text(328,57,'storage_code',19,INK,700,mono=True); text(772,57,'your code, and every change',16,QUIET,anc='end',it=True)
for k,(v,m,who) in enumerate([('v3','March extract','Ana'),('v2','February extract','Ben'),('v1','January extract','Ana')]):
    y=90+k*31; hit=v=='v1'; a(f'<circle cx="342" cy="{y-6}" r="6" fill="none" stroke="{BLUE if hit else LINE}" stroke-width="2.3"/>')
    if k<2: path(f'M342 {y+1}V{y+18}',sw=2.1)
    text(364,y,v,16,BLUE if hit else INK,700,mono=True); text(402,y,m,17,BLUE if hit else TEXT); script(566,y-13,12,15,1.5,BLUE if hit else LINE); text(588,y,'make_dm.R',15,BLUE if hit else TEXT,mono=True); text(772,y,who,16,QUIET,anc='end')
text(328,227,'storage_data',19,INK,700,mono=True); text(772,227,'the data, as Parquet files',16,QUIET,anc='end',it=True)
for k,v in enumerate(['v1','v2','v3']): x=372+k*140; hit=v=='v1'; table(x,246,70,56,BLUE if hit else LINE); text(x+35,328,v,16,BLUE if hit else INK,700,'middle',True)
# One read, from storage_data, where the data is. Version 1 is blue everywhere.
text(877,254,'datom_read()',17,BLUE,600,'middle',True); arrow(815,937,280)
table(958,250,74,62,BLUE); text(995,340,'last report: v1',18,BLUE,600,'middle')
a('</svg>'); print('\n'.join(o))

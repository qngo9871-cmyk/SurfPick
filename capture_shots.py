#!/usr/bin/env python3
"""SurfPick App Store screenshots (6.9"). Sets the sim to a real surf coast so the
app fetches LIVE conditions, then auto-navigates via -previewDetail/-previewInfo/-previewSettings."""
import os, subprocess, time
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter
DEVICE="18E476A5-B1C1-4FF8-A6A0-ECA76C8939D2"
BUNDLE="com.quyenngo.surfpick"
APP=Path("/Users/user/SurfPick/SurfPick/build/sim/Build/Products/Debug-iphonesimulator/SurfPick.app")
OUT=Path("/Users/user/SurfPick/screenshots/v2"); OUT.mkdir(parents=True, exist_ok=True)
LOC="-28.6474,153.6020"  # Byron Bay, NSW — plenty of nearby breaks
W,H=1320,2868; BAND=470
SHOTS=[
 ("01-list",    [],                     "Your best surf spot,\nranked right now", 13),
 ("02-detail",  ["-previewDetail","0"], "Live swell, wind\nand tide", 15),
 ("03-detail2", ["-previewDetail","1"], "Every break near you,\nranked by quality", 15),
 ("04-info",    ["-previewInfo"],       "Know how each\nspot is rated", 13),
 ("05-settings",["-previewSettings"],   "Directions in\none tap", 13),
]
def sh(*a,**k): return subprocess.run(a,check=True,capture_output=True,text=True,**k)
def font(s):
    for c in ["/System/Library/Fonts/SFNSDisplay.ttf","/System/Library/Fonts/SFNS.ttf","/System/Library/Fonts/Supplemental/Arial Bold.ttf","/System/Library/Fonts/Helvetica.ttc"]:
        if Path(c).exists():
            try: return ImageFont.truetype(c,s)
            except Exception: continue
    return ImageFont.load_default()
def lerp(a,b,t): return tuple(int(a[i]+(b[i]-a[i])*t) for i in range(3))
def fit(d,lines,mw,start=118):
    s=start
    while s>58:
        f=font(s)
        if all(d.textlength(l,font=f)<=mw for l in lines): return f,s
        s-=4
    return font(s),s
def compose(raw,headline,outp):
    shot=Image.open(raw).convert("RGB"); canvas=Image.new("RGB",(W,H)); d=ImageDraw.Draw(canvas)
    top,bot=(10,80,110),(6,44,72)  # ocean teal -> deep
    for y in range(H): d.line([(0,y),(W,y)],fill=lerp(top,bot,y/H))
    lines=headline.split("\n"); f,size=fit(d,lines,W-140); lh=int(size*1.14); y=(BAND-lh*len(lines))//2+6
    for l in lines:
        w=d.textlength(l,font=f); d.text(((W-w)/2,y),l,font=f,fill=(244,250,252)); y+=lh
    avail=H-BAND-70; sw=int(W*0.84); sh_=int(shot.height*sw/shot.width)
    if sh_>avail: sh_=avail; sw=int(shot.width*sh_/shot.height)
    shot=shot.resize((sw,sh_),Image.LANCZOS); rad=54
    m=Image.new("L",(sw,sh_),0); ImageDraw.Draw(m).rounded_rectangle([0,0,sw,sh_],radius=rad,fill=255)
    px=(W-sw)//2; py=BAND+(avail-sh_)//2+35
    shd=Image.new("RGBA",(W,H),(0,0,0,0)); ImageDraw.Draw(shd).rounded_rectangle([px,py+16,px+sw,py+sh_+16],radius=rad,fill=(0,0,0,150))
    shd=shd.filter(ImageFilter.GaussianBlur(28))
    canvas=Image.alpha_composite(canvas.convert("RGBA"),shd).convert("RGB"); canvas.paste(shot,(px,py),m); canvas.save(outp)
    print("  wrote",outp.name,"font",size)
def launch(extra):
    subprocess.run(["xcrun","simctl","terminate",DEVICE,BUNDLE],capture_output=True)
    subprocess.run(["xcrun","simctl","launch",DEVICE,BUNDLE]+extra,capture_output=True)
def main():
    subprocess.run(["xcrun","simctl","boot",DEVICE],capture_output=True)
    subprocess.run(["xcrun","simctl","bootstatus",DEVICE],capture_output=True)
    subprocess.run(["xcrun","simctl","status_bar",DEVICE,"override","--time","9:41","--batteryLevel","100","--batteryState","charged","--cellularBars","4","--wifiBars","3"],capture_output=True)
    subprocess.run(["xcrun","simctl","install",DEVICE,str(APP)],check=True)
    subprocess.run(["xcrun","simctl","privacy",DEVICE,"grant","location",BUNDLE],capture_output=True)
    subprocess.run(["xcrun","simctl","location",DEVICE,"set",LOC],capture_output=True)
    raw=OUT/"_raw.png"
    for name,extra,hl,dwell in SHOTS:
        launch(extra); time.sleep(dwell)
        sh("xcrun","simctl","io",DEVICE,"screenshot",str(raw)); compose(raw,hl,OUT/f"{name}.png")
    raw.unlink(missing_ok=True)
    subprocess.run(["xcrun","simctl","terminate",DEVICE,BUNDLE],capture_output=True); print("done ->",OUT)
if __name__=="__main__": main()

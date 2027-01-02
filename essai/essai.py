import subprocess, time, io, base64, re
from PIL import Image, ImageChops, ImageStat
def sh(c): return subprocess.run(['adb','shell',c],capture_output=True,text=True).stdout
def shot(): return Image.open(io.BytesIO(subprocess.run(['adb','exec-out','screencap','-p'],capture_output=True).stdout)).convert('RGB')
def bc(cmd,**k): sh(('' if cmd!='poste' else 'nohup ')+'am broadcast -n essai.bandeau/.R --es cmd '+cmd+''.join(f' --ei {a} {b}' for a,b in k.items())+(' >/dev/null 2>&1 &' if cmd=='poste' else ''))
def img(n,i):
    i=i.copy(); i.thumbnail((270,600)); b=io.BytesIO(); i.save(b,'JPEG',quality=45); print('IMG',n,base64.b64encode(b.getvalue()).decode(),flush=True)
W,H=map(int,re.findall(r'(\d+)x(\d+)',sh('wm size'))[-1])
def crop(i): return i.crop((0,int(H*.05),W,int(H*.17)))
def base():
    bc('vide'); sh('cmd statusbar collapse'); sh('input keyevent HOME'); time.sleep(3); return crop(shot())
def vu(i,b): return sum(ImageStat.Stat(ImageChops.difference(crop(i),b)).mean)>12
def trace(nom,s,dur,act=None,imgs=(),v=-1):
    b=base(); bc('poste',id=1,s=s,v=v); t0=time.time(); out=[]; done=set()
    while time.time()-t0<dur:
        t=time.time()-t0
        if act and t>=act[0] and 'a' not in done: done.add('a'); act[1]()
        i=shot(); out.append(f"{t:.0f}{'X' if vu(i,b) else '.'}")
        for q in imgs:
            if t>=q and q not in done: done.add(q); img(f'{nom}-{q}',i)
        time.sleep(.5)
    bc('etat'); print('==',nom,' '.join(out),'|',sh("logcat -d -s ESSAI | tail -1").strip(),flush=True)
sh('pm grant essai.bandeau android.permission.POST_NOTIFICATIONS'); sh('settings put global heads_up_notifications_enabled 1')
print(sh('getprop ro.build.version.release; getprop ro.build.version.sdk; cmd appops get essai.bandeau USE_FULL_SCREEN_INTENT; settings get global cached_apps_freezer'))
P=[None]
def bouton():
    x=subprocess.run('adb exec-out uiautomator dump --windows /dev/tty',shell=True,capture_output=True,text=True).stdout
    m=re.search(r'text="Répondre"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x); print('bouton',m and m.groups(),flush=True)
    if m: a=list(map(int,m.groups())); P[0]=((a[0]+a[2])//2,(a[1]+a[3])//2)
def repondre(): sh('input tap %d %d; sleep 1; input text bonjour'%P[0])
trace('chauffe',12,8)
trace('repere',12,10,(1,bouton))
while float(sh('cut -d" " -f1 /proc/uptime'))<210: time.sleep(5)  # Android retient les bandeaux 2 min apres un demarrage
trace('normal',0,9)
trace('tenu12',12,16)
trace('reponse14',14,20,(2,repondre),imgs=(8,18)); sh('input keyevent BACK; input keyevent BACK')
trace('balaye',12,16,(2.5,haut))
trace('relance',10,20,(5,lambda: bc('poste',id=1,s=10)))
trace('tenu30',30,34)
time.sleep(25)
sh('cmd appops set essai.bandeau USE_FULL_SCREEN_INTENT deny')
trace('refuse12',12,16)

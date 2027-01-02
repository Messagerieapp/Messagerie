import subprocess, time, io, base64, re
from PIL import Image, ImageChops, ImageStat
def sh(c): return subprocess.run(['adb','shell',c],capture_output=True,text=True).stdout
def shot(): return Image.open(io.BytesIO(subprocess.run(['adb','exec-out','screencap','-p'],capture_output=True).stdout)).convert('RGB')
def bc(cmd,**k): sh('am broadcast -n essai.bandeau/.R --es cmd '+cmd+''.join(f' --ei {a} {b}' for a,b in k.items()))
def img(n,i):
    i=i.copy(); i.thumbnail((270,600)); b=io.BytesIO(); i.save(b,'JPEG',quality=45); print('IMG',n,base64.b64encode(b.getvalue()).decode(),flush=True)
W,H=map(int,re.findall(r'(\d+)x(\d+)',sh('wm size'))[-1])
def crop(i): return i.crop((0,int(H*.05),W,int(H*.17)))
def base():
    bc('vide'); sh('cmd statusbar collapse'); sh('input keyevent HOME'); time.sleep(3); return crop(shot())
def vu(i,b): return sum(ImageStat.Stat(ImageChops.difference(crop(i),b)).mean)>12
def trace(nom,s,dur,act=None,imgs=()):
    b=base(); bc('poste',id=1,s=s); t0=time.time(); out=[]; done=set()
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
def repondre():
    x=subprocess.run('adb exec-out uiautomator dump --windows /dev/tty',shell=True,capture_output=True,text=True).stdout
    m=re.search(r'text="(?:Répondre|RÉPONDRE)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x) or re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"[^>]*text="Répondre"',x)
    print('bouton',m and m.groups(),flush=True)
    if m:
        a=list(map(int,m.groups())); sh(f'input tap {(a[0]+a[2])//2} {(a[1]+a[3])//2}'); time.sleep(1.5); sh('input text bonjour')
def haut(): sh(f'input swipe {W//2} {int(H*.12)} {W//2} 5 150')
trace('chauffe',12,8)
trace('normal',0,10)
trace('tenu12',12,17,imgs=(9,))
trace('tenu30',30,36)
trace('relance',12,23,(6,lambda: bc('poste',id=1,s=12)))
trace('reponse',12,26,(2,repondre),imgs=(6,11,16,24))
sh('input keyevent BACK')
sh('cmd appops set essai.bandeau USE_FULL_SCREEN_INTENT deny')
trace('refuse12',12,17,imgs=(9,))
sh('cmd appops set essai.bandeau USE_FULL_SCREEN_INTENT allow')
trace('balaye',12,20,(3,haut),imgs=(9,))
# verrouille : l'activite ne doit jamais s'ouvrir
sh('locksettings set-disabled false'); sh('logcat -c'); sh('input keyevent SLEEP'); time.sleep(3); bc('poste',id=2,s=10); time.sleep(3)
print('== verrou', sh('logcat -d -s ESSAI'), sh('dumpsys power | grep mWakefulness='),flush=True)

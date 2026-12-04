#!/usr/bin/env bash
# Sur le VPS : fait passer mautrix-meta et mautrix-instagram par la sortie maison du Pi.
#   bash vps-relais.sh activer   |   bash vps-relais.sh retirer
# Sauvegarde chaque config avant modification (config.yaml.avant-relais).
set -euo pipefail
P=/root/messagerie-unifiee; URL=socks5://10.77.0.2:1080
cmd=$(cat $P/vps/.compose-cmd)
edit() {  # $1 = fichier, $2 = activer|retirer
python3 - "$1" "$2" "$URL" <<'PY'
import sys,re
f,mode,url=sys.argv[1:4]; L=open(f).read().split('\n')
val = url if mode=='activer' else 'null'
out=[];i=0;found=False
while i<len(L):
    l=L[i]; out.append(l)
    if re.match(r'^proxy:\s*$',l):
        found=True; i+=1
        while i<len(L) and (L[i].startswith(' ') or L[i].strip()=='' ):
            m=re.match(r'^(\s+)url:\s*.*$',L[i])
            out.append(f"{m.group(1)}url: {val}" if m else L[i]); i+=1
        continue
    i+=1
if not found and mode=='activer':
    out += ['proxy:', f'    url: {val}', '    lookup_url: null']
txt='\n'.join(out)
b = 'true' if mode=='activer' else 'false'
txt=re.sub(r'(\n\s+proxy_e2ee:\s*)(true|false)', r'\g<1>'+b, txt)
txt=re.sub(r'(\n\s+proxy_messenger_lite:\s*)(true|false)', r'\g<1>true', txt)
txt=re.sub(r'(\n\s+proxy_other:\s*)(true|false)', r'\g<1>true', txt)
open(f,'w').write(txt)
PY
}
mode=${1:?activer|retirer}
if [ "$mode" = activer ]; then
  timeout 5 bash -c '</dev/tcp/10.77.0.2/1080' || { echo "Le relais du Pi ne répond pas : rien n'est changé."; exit 1; }
fi
for b in meta instagram; do
  f=$P/bridges/$b/config.yaml
  [ -f $f.avant-relais ] || cp -p $f $f.avant-relais
  edit $f $mode
  grep -nA2 '^proxy:' $f; grep -n 'proxy_e2ee' $f || true
done
(cd $P && $cmd restart mautrix-meta mautrix-instagram)
sleep 15
(cd $P && $cmd logs --since 1m mautrix-meta mautrix-instagram | grep -iE 'proxy|error|fatal' | tail -20) || true
echo "Fait ($mode)."

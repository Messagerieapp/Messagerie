#!/usr/bin/env python3
"""Secours automatique Pi -> VPS pour le serveur Messagerie.

Un seul fichier, deux rôles (config /etc/secours/config.json, clé "cote") :
  secours.py vigie        (VPS)  surveille le Pi, copie ses données, bascule, et rend la main au retour
  secours.py garde        (Pi)   démarre/arrête la pile selon le rôle, exporte volumes/certificat
  secours.py boot-passif  (Pi)   ExecStartPre de docker : rien ne redémarre seul avant l'avis de la garde
  secours.py etat                affiche l'état local
  secours.py reseed              recopie la base depuis l'autre côté (manuel)

Règle d'or : jamais les deux serveurs actifs en même temps.
  - Le VPS est l'arbitre : il écrit le rôle ("pi", "vps", "retour") et un numéro de génération.
  - Le Pi ne redevient actif que si le VPS dit "pi" (ou si le VPS est injoignable ET que le DNS pointe
    toujours vers la maison ET que le Pi était déjà actif avant).
  - La base du VPS est une réplique en continu de celle du Pi (réplication PostgreSQL par WireGuard).
Bibliothèque standard uniquement. Chaque étape est tolérante aux pannes : une erreur est journalisée,
la boucle continue.
"""
import json, os, re, socket, subprocess, sys, threading, time, glob, base64, urllib.request, urllib.error, ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CONF_PATH = os.environ.get("SECOURS_CONF", "/etc/secours/config.json")
ETAT_DIR = "/var/lib/secours"
RUN_DIR = "/run/secours"
LOG = "/var/log/secours.log"

DEFAUT = {
    "domaine": "",
    "duckdns_sous_domaine": "",
    "duckdns_token_file": "/etc/secours/duckdns-token",
    "port_public": 33443,
    "pi_wg": "10.77.0.2",
    "vps_wg": "10.77.0.1",
    "vps_ip4": "",
    "vps_ip6": "",
    "port_http": 8099,
    "projets": [],              # [{"nom","dossier","fichiers":[...],"env":[...]}]
    "env_vps": "/etc/secours/env-vps",
    "projet_pg": "messagerie-unifiee",
    "service_pg": "postgres",
    "image_pg": "postgres:17-alpine",
    "pg_user": "synapse",
    "pg_uid": "70",
    "repl_user": "replicateur",
    "repl_pass_file": "/etc/secours/repl-pass",
    "jamais_geres": ["postgres"],
    "exclus_vps": ["mautrix-meta", "mautrix-instagram", "llama", "lecteur"],
    "premiers": ["synapse"],
    "chemins_miroir": ["messagerie-unifiee/", "mcp-server/", "deployeur/", "cloud/", "secours-export/"],
    "exclusions_miroir": ["*.log", "backups-*", "app-web-ancien*", "*.tgz", "*.sql.gz", "*.avant-*"],
    "volumes_export": [],
    "acme": "/root/raspberry/pi/letsencrypt/acme.json",
    "tls_dir": "/root/secours/tls",
    "media_pi": "messagerie-unifiee/synapse/media_store/",
    "media_local": "/root/messagerie-unifiee/synapse/media_store/",
    "cle_lecture": "/root/.ssh/secours_lecture",
    "cle_media": "/root/.ssh/secours_media",
    "delai_bascule": 300,
    "stabilite_retour": 900,
    "pause_sans_internet": 120,
    "alerte_cmd": "",
    "relais_image": "alpine/socat:latest",
}


# ---------------------------------------------------------------- outils
def conf():
    c = dict(DEFAUT)
    try:
        with open(CONF_PATH) as f:
            c.update(json.load(f))
    except Exception as e:
        log(f"config illisible ({e}), valeurs par défaut")
    return c


def log(msg):
    ligne = time.strftime("%Y-%m-%d %H:%M:%S ") + msg
    print(ligne, flush=True)
    try:
        with open(LOG, "a") as f:
            f.write(ligne + "\n")
    except Exception:
        pass


def sh(cmd, timeout=120, ok=False, entree=None, env=None):
    """Lance une commande (liste). Renvoie (code, sortie). Ne lève jamais.
    env : variables en plus (secrets) — passées par l'environnement, jamais dans la ligne journalisée."""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, input=entree,
                           env={**os.environ, **env} if env else None)
        if r.returncode != 0 and not ok:
            log(f"  ! {' '.join(cmd)[:160]} -> {r.returncode}: {(r.stderr or r.stdout).strip()[:300]}")
        return r.returncode, (r.stdout or "").strip()
    except Exception as e:
        if not ok:
            log(f"  ! {' '.join(cmd)[:160]} -> {e}")
        return 99, ""


def lire_json(path, defaut):
    try:
        with open(path) as f:
            return json.load(f)
    except Exception:
        return defaut


def ecrire_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=1)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


def lire_fichier(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except Exception:
        return ""


def tcp_ok(hote, port, t=4):
    try:
        with socket.create_connection((hote, port), timeout=t):
            return True
    except Exception:
        return False


def internet_ok():
    return any(tcp_ok(h, p) for h, p in (("1.1.1.1", 443), ("8.8.8.8", 53), ("9.9.9.9", 443)))


def resoudre_ip4(nom):
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(nom, None, socket.AF_INET)})
    except Exception:
        return []


def http_get(url, t=6, hote=None):
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    req = urllib.request.Request(url)
    if hote:
        req.add_header("Host", hote)
    try:
        with urllib.request.urlopen(req, timeout=t, context=ctx) as r:
            return r.status, r.read(200000).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, ""
    except Exception:
        return 0, ""


def alerte(c, texte):
    log("ALERTE: " + texte)
    if c.get("alerte_cmd"):
        sh(["sh", "-c", c["alerte_cmd"]], timeout=60, entree=texte)


# ---------------------------------------------------------------- docker / compose
def conteneurs(projet=None, tous=True):
    """[(id, nom, projet, service, running)]"""
    cmd = ["docker", "ps", "--format",
           '{{.ID}}\t{{.Names}}\t{{.Label "com.docker.compose.project"}}\t{{.Label "com.docker.compose.service"}}\t{{.State}}']
    if tous:
        cmd.insert(2, "-a")
    if projet:
        cmd += ["--filter", f"label=com.docker.compose.project={projet}"]
    code, out = sh(cmd, ok=True)
    res = []
    for l in out.splitlines():
        p = l.split("\t")
        if len(p) == 5:
            res.append((p[0], p[1], p[2], p[3], p[4] == "running"))
    return res


def geres(c):
    noms = {p["nom"] for p in c["projets"]}
    return [x for x in conteneurs() if x[2] in noms and x[3] not in c["jamais_geres"]]


def pg_conteneur(c):
    for x in conteneurs(c["projet_pg"]):
        if x[3] == c["service_pg"]:
            return x
    return None


def psql(c, requete, t=30):
    pg = pg_conteneur(c)
    if not pg or not pg[4]:
        return 99, ""
    return sh(["docker", "exec", pg[0], "psql", "-U", c["pg_user"], "-d", "postgres", "-tAXc", requete],
              timeout=t, ok=True)


def pg_en_recuperation(c):
    code, out = psql(c, "select pg_is_in_recovery()")
    return None if code else out == "t"


def compose_base(c, p, vps=False):
    cmd = ["docker", "compose", "-p", p["nom"], "--project-directory", p["dossier"]]
    for e in p.get("env", []):
        cmd += ["--env-file", os.path.join(p["dossier"], e)]
    if vps and os.path.exists(c["env_vps"]):
        cmd += ["--env-file", c["env_vps"]]
    for f in p["fichiers"]:
        cmd += ["-f", os.path.join(p["dossier"], f)]
    if vps:
        # vps-<projet>.yml : réglages fixes propres au VPS (ex. groupe docker), jamais réécrits
        for sup in (f"/etc/secours/images-{p['nom']}.yml", f"/etc/secours/vps-{p['nom']}.yml"):
            if os.path.exists(sup):
                cmd += ["-f", sup]
    return cmd


def relais_pg(c, ip):
    """Petit relais TCP ip:5432 -> postgres, indépendant de la pile (survit aux 'compose up' des autres)."""
    nom = "secours-pg-relais"
    pg = pg_conteneur(c)
    if not pg:
        return
    etat = [x for x in conteneurs() if x[1] == nom]
    if etat and etat[0][4]:
        return
    if etat:
        if sh(["docker", "start", nom], ok=True)[0] == 0:
            return
        sh(["docker", "rm", "-f", nom], ok=True)
    code, reseau = sh(["docker", "inspect", "-f",
                       "{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}", pg[0]], ok=True)
    reseau = (reseau.split() or ["bridge"])[0]
    sh(["docker", "run", "-d", "--name", nom, "--restart", "unless-stopped", "--network", reseau,
        "-p", f"{ip}:5432:5432", c["relais_image"],
        "TCP-LISTEN:5432,fork,reuseaddr", f"TCP:{pg[1]}:5432"])


_dernier_reseed = [0.0]


def reseed_pg(c, source_ip, slot, force=False):
    """Vide la base locale (après archive) et la recopie depuis l'autre côté en réplique.
    Au plus une tentative toutes les 20 min (sauf force)."""
    if not force and time.time() - _dernier_reseed[0] < 1200:
        return False
    _dernier_reseed[0] = time.time()
    pg = pg_conteneur(c)
    if not pg:
        log("reseed: conteneur postgres introuvable")
        return False
    vol = sh(["docker", "inspect", "-f",
              '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Name}}{{end}}{{end}}', pg[0]])[1]
    if not vol:
        log("reseed: volume de données introuvable")
        return False
    mdp = lire_fichier(c["repl_pass_file"])
    if not mdp:
        log("reseed: mot de passe de réplication absent")
        return False
    if not tcp_ok(source_ip, 5432, 6):
        log(f"reseed: {source_ip}:5432 injoignable")
        return False
    log(f"reseed: copie de la base depuis {source_ip} (slot {slot})")
    sh(["docker", "stop", "-t", "60", pg[0]], timeout=90, ok=True)
    os.makedirs("/root/secours-ancien", exist_ok=True)
    archive = f"/root/secours-ancien/pg-{time.strftime('%Y%m%d-%H%M%S')}.tar.gz"
    sh(["docker", "run", "--rm", "-v", f"{vol}:/v:ro", "-v", "/root/secours-ancien:/a", c["image_pg"],
        "tar", "-C", "/v", "-czf", "/a/" + os.path.basename(archive), "."], timeout=1800)
    for vieux in sorted(glob.glob("/root/secours-ancien/pg-*.tar.gz"))[:-2]:
        os.remove(vieux)
    env = ["-e", "PGPASSWORD"]          # valeur passée par l'environnement : jamais dans le journal
    secret = {"PGPASSWORD": mdp}
    # le slot côté source peut exister d'une fois précédente : on le recrée
    sh(["docker", "run", "--rm", "--network", "host"] + env + [c["image_pg"], "psql", "-h", source_ip, "-U",
        c["repl_user"], "-d", "postgres", "-c",
        f"select pg_drop_replication_slot('{slot}') from pg_replication_slots where slot_name='{slot}' and not active"],
       timeout=60, ok=True, env=secret)
    code, _ = sh(["docker", "run", "--rm", "--network", "host", "-u", f"{c['pg_uid']}:{c['pg_uid']}",
                  "-v", f"{vol}:/var/lib/postgresql/data"] + env + [c["image_pg"], "sh", "-c",
                  "find /var/lib/postgresql/data -mindepth 1 -delete && "
                  f"pg_basebackup -h {source_ip} -U {c['repl_user']} -D /var/lib/postgresql/data "
                  f"-R -X stream -c fast -C -S {slot}"], timeout=3600, env=secret)
    if code != 0:
        log("reseed: ÉCHEC de pg_basebackup — restauration de l'archive")
        sh(["docker", "run", "--rm", "-v", f"{vol}:/v", "-v", "/root/secours-ancien:/a", c["image_pg"], "sh", "-c",
            f"find /v -mindepth 1 -delete && tar -C /v -xzf /a/{os.path.basename(archive)}"], timeout=1800)
        sh(["docker", "start", pg[0]])
        return False
    sh(["docker", "start", pg[0]])
    for _ in range(60):
        time.sleep(3)
        if pg_en_recuperation(c) is True:
            log("reseed: réplique en route")
            return True
    log("reseed: la réplique ne démarre pas")
    return False


def promouvoir(c):
    if pg_en_recuperation(c) is False:
        return True
    psql(c, "select pg_promote(true, 120)", t=150)
    for _ in range(40):
        if pg_en_recuperation(c) is False:
            log("base promue (primaire)")
            return True
        time.sleep(3)
    return False


def duckdns(c, ip4="", ip6="", effacer=False):
    tok = lire_fichier(c["duckdns_token_file"])
    if not tok:
        log("duckdns: jeton absent")
        return False
    base = f"https://www.duckdns.org/update?domains={c['duckdns_sous_domaine']}&token={tok}"
    if effacer:
        st, out = http_get(base + "&clear=true", t=15)
    url = base + f"&ip={ip4}" + (f"&ipv6={ip6}" if ip6 else "")
    for _ in range(5):
        st, out = http_get(url, t=15)
        if out.startswith("OK"):
            return True
        time.sleep(5)
    log(f"duckdns: échec ({st} {out[:40]})")
    return False


# ---------------------------------------------------------------- serveur HTTP (WireGuard seulement)
class Etat:
    donnees = {}


def serveur_http(ip, port):
    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            corps = json.dumps(Etat.donnees).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        def log_message(self, *a):
            pass

    def boucle():
        while True:
            try:
                ThreadingHTTPServer((ip, port), H).serve_forever()
            except Exception as e:
                log(f"http {ip}:{port} indisponible ({e}), nouvel essai")
                time.sleep(15)

    threading.Thread(target=boucle, daemon=True).start()


# ================================================================ PI : garde
PI_ETAT = ETAT_DIR + "/pi.json"


def boot_passif():
    """Avant le démarrage de docker : met 'restart=no' sur les conteneurs gérés pour qu'aucune passerelle
    ne se reconnecte avant que la garde ait vérifié qui est le serveur actif."""
    c = conf()
    noms = {p["nom"] for p in c["projets"]}
    n = 0
    for cfg in glob.glob("/var/lib/docker/containers/*/config.v2.json"):
        try:
            d = json.load(open(cfg))
            lab = (d.get("Config") or {}).get("Labels") or {}
            if lab.get("com.docker.compose.project") not in noms:
                continue
            if lab.get("com.docker.compose.service") in c["jamais_geres"]:
                continue
            hc_path = os.path.join(os.path.dirname(cfg), "hostconfig.json")
            hc = json.load(open(hc_path))
            if (hc.get("RestartPolicy") or {}).get("Name") != "no":
                hc["RestartPolicy"] = {"Name": "no", "MaximumRetryCount": 0}
                tmp = hc_path + ".tmp"
                json.dump(hc, open(tmp, "w"))
                os.replace(tmp, hc_path)
                n += 1
        except Exception as e:
            print(f"boot-passif: {cfg}: {e}")
    print(f"boot-passif: {n} conteneur(s) mis en attente de la garde")


def pi_activer(c, st):
    a_lancer = st.get("lances") or []
    tous = geres(c)
    if a_lancer:
        cibles = [x for x in tous if f"{x[2]}/{x[3]}" in a_lancer]
    else:
        cibles = tous
    premiers = [x for x in cibles if x[3] in c["premiers"]]
    reste = [x for x in cibles if x[3] not in c["premiers"]]
    for groupe in (premiers, reste):
        ids = [x[0] for x in groupe if not x[4]]
        if ids:
            sh(["docker", "start"] + ids, timeout=300)
        if groupe is premiers and ids:
            time.sleep(15)
    ids = [x[0] for x in cibles]
    if ids:
        sh(["docker", "update", "--restart", "unless-stopped"] + ids, ok=True)
    os.makedirs(RUN_DIR, exist_ok=True)
    open(RUN_DIR + "/actif", "w").close()
    log(f"Pi ACTIF ({len(cibles)} conteneurs)")


def pi_passiver(c, st, raison):
    try:
        os.remove(RUN_DIR + "/actif")
    except FileNotFoundError:
        pass
    tourne = [x for x in geres(c) if x[4]]
    if st.get("mode") == "actif" and tourne:
        st["lances"] = [f"{x[2]}/{x[3]}" for x in tourne]
    ids = [x[0] for x in tourne]
    if ids:
        sh(["docker", "update", "--restart", "no"] + ids, ok=True)
        sh(["docker", "stop", "-t", "30"] + ids, timeout=300)
    log(f"Pi PASSIF ({raison}), {len(ids)} conteneurs arrêtés")


def version_pont(cid):
    """Version exacte d'un pont mautrix (commit ou vX.Y) : le registre mau.dev efface les anciens 'latest'
    mais garde les étiquettes <commit>-amd64 : le VPS s'en sert pour prendre la même version."""
    code, out = sh(["docker", "exec", cid, "sh", "-c",
                    "for b in /usr/bin/mautrix-*; do $b --version; break; done"], timeout=30, ok=True)
    m = re.search(r"\+dev\.([0-9a-f]{7,40})", out)
    if m:
        return m.group(1)
    m = re.search(r" v(\d+\.\d+(?:\.\d+)?)[ \n]", out + " ")
    return ("v" + m.group(1)) if m else ""


def pi_exporter(c):
    """Prépare ce que le VPS vient chercher : volumes, versions des images, services lancés, certificat."""
    base = "/root/secours-export"
    os.makedirs(base + "/volumes", exist_ok=True)
    for v in c["volumes_export"]:
        src = f"/var/lib/docker/volumes/{v}/_data/"
        if os.path.isdir(src):
            sh(["rsync", "-a", "--delete", src, f"{base}/volumes/{v}/"], timeout=900)
    images, lances, versions = {}, [], {}
    for x in geres(c) + ([pg_conteneur(c)] if pg_conteneur(c) else []):
        if not x[4]:
            continue
        lances.append(f"{x[2]}/{x[3]}")
        code, dig = sh(["docker", "image", "inspect", "--format", "{{json .RepoDigests}}",
                        sh(["docker", "inspect", "-f", "{{.Image}}", x[0]], ok=True)[1]], ok=True)
        try:
            d = json.loads(dig)
            if d:
                images.setdefault(x[2], {})[x[3]] = d[0]
                if d[0].startswith("dock.mau.dev/"):
                    v = version_pont(x[0])
                    if v:
                        versions.setdefault(x[2], {})[x[3]] = v
        except Exception:
            pass
    ecrire_json(base + "/images.json", images)
    ecrire_json(base + "/versions.json", versions)
    ecrire_json(base + "/lances.json", lances)
    try:
        a = json.load(open(c["acme"]))
        for res in a.values():
            for cert in (res or {}).get("Certificates") or []:
                if cert.get("domain", {}).get("main") == c["domaine"]:
                    os.makedirs(base + "/tls", mode=0o700, exist_ok=True)
                    open(base + "/tls/cert.pem", "wb").write(base64.b64decode(cert["certificate"]))
                    fd = os.open(base + "/tls/key.pem", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                    os.write(fd, base64.b64decode(cert["key"]))
                    os.close(fd)
    except Exception as e:
        log(f"export certificat: {e}")


def filet():
    """Filet si la garde est en panne 10 min après le démarrage : on relance la pile comme avant,
    sauf si le DNS montre que le VPS a pris le relais."""
    c = conf()
    if os.path.exists(RUN_DIR + "/actif"):
        return
    if sh(["systemctl", "is-active", "--quiet", "secours-garde"], ok=True)[0] == 0:
        return
    if c["vps_ip4"] and c["vps_ip4"] in resoudre_ip4(c["domaine"]):
        log("filet: garde en panne mais le VPS est en charge : on ne démarre rien")
        return
    log("filet: garde en panne, démarrage de la pile comme avant")
    pi_activer(c, lire_json(PI_ETAT, {}))


def garde():
    c = conf()
    st = lire_json(PI_ETAT, {"mode": "actif", "gen": 0, "replique_gen": -1})
    st["mode_boot"] = "inconnu"     # après un démarrage : rien ne tourne tant qu'on n'a pas décidé
    os.makedirs(RUN_DIR, exist_ok=True)
    try:
        os.remove(RUN_DIR + "/actif")
    except FileNotFoundError:
        pass
    serveur_http(c["pi_wg"], c["port_http"])
    sans_internet_depuis = None
    dernier_export = 0
    decide = False
    docker_depuis = None
    log("garde Pi démarrée")
    while True:
        try:
            c = conf()
            code, corps = http_get(f"http://{c['vps_wg']}:{c['port_http']}/", t=4)
            vps = None
            if code == 200:
                try:
                    vps = json.loads(corps)
                except Exception:
                    vps = None
            net = internet_ok()
            dns = resoudre_ip4(c["domaine"])
            dns_vps = bool(c["vps_ip4"]) and c["vps_ip4"] in dns
            rec = pg_en_recuperation(c)
            voulu, raison = None, ""
            if vps and vps.get("role"):
                role, gen = vps["role"], int(vps.get("gen", 0))
                if role == "pi":
                    if rec is True and st.get("replique_gen") == gen:
                        log("le VPS rend la main : promotion de la base du Pi")
                        if promouvoir(c):
                            st["gen"] = gen
                            rec = False
                    if rec is False and st.get("gen", 0) == gen:
                        voulu, raison = "actif", "le VPS dit Pi"
                    elif rec is False and st.get("gen", 0) != gen:
                        voulu, raison = "passif", f"données du Pi d'une ancienne génération ({st.get('gen')}≠{gen})"
                        alerte(c, "Le Pi a des données périmées : il reste en attente (à vérifier).")
                    else:
                        voulu, raison = "passif", "base pas encore prête"
                else:
                    voulu, raison = "passif", f"le VPS est en charge ({role})"
                    if role == "vps" and st.get("replique_gen") != gen and net:
                        if st.get("mode") == "actif" or decide:
                            pi_passiver(c, st, raison)
                            st["mode"] = "passif"
                        if reseed_pg(c, c["vps_wg"], "pi"):
                            st["replique_gen"] = gen
                            ecrire_json(PI_ETAT, st)
            else:
                if dns_vps:
                    voulu, raison = "passif", "le DNS pointe vers le VPS"
                elif net and rec is False and st.get("mode") == "actif":
                    voulu, raison = "actif", "VPS injoignable, le Pi reste le serveur"
                elif net and rec is False and not decide and st.get("mode") == "actif":
                    voulu, raison = "actif", "démarrage, VPS injoignable"
            # pas d'Internet longtemps : on coupe les passerelles (inutiles) pour qu'elles ne se reconnectent
            # pas avant d'avoir revérifié qui est actif
            if not net:
                sans_internet_depuis = sans_internet_depuis or time.time()
                if time.time() - sans_internet_depuis > c["pause_sans_internet"] and st.get("mode") == "actif" \
                        and os.path.exists(RUN_DIR + "/actif"):
                    pi_passiver(c, st, "plus d'Internet")
                    st["mode"] = "actif"      # on était actif : on le redeviendra si personne n'a pris le relais
                    decide = False
                    time.sleep(10)
                    continue
            else:
                sans_internet_depuis = None

            actif_maintenant = os.path.exists(RUN_DIR + "/actif")
            # docker redémarré (mise à jour...) : boot-passif a mis restart=no, rien n'est reparti seul ;
            # on relance ce qui tournait (sinon la pile resterait arrêtée, "actif" existant déjà)
            dd = sh(["systemctl", "show", "docker", "-p", "ActiveEnterTimestampMonotonic", "--value"], ok=True)[1]
            if dd and dd != docker_depuis:
                if docker_depuis is None or voulu == "passif":
                    docker_depuis = dd
                elif voulu == "actif" and actif_maintenant:
                    log("docker a redémarré : relance des services")
                    pi_activer(c, st)
                    docker_depuis = dd
            if voulu == "actif" and not actif_maintenant:
                pi_activer(c, st)
                st["mode"] = "actif"
                decide = True
            elif voulu == "passif" and (actif_maintenant or not decide or any(x[4] for x in geres(c))):
                if any(x[4] for x in geres(c)) or actif_maintenant:
                    pi_passiver(c, st, raison)
                st["mode"] = "passif"
                decide = True
            elif voulu == "actif":
                st["lances"] = [f"{x[2]}/{x[3]}" for x in geres(c) if x[4]] or st.get("lances")
            relais_pg(c, c["pi_wg"])
            if st.get("mode") == "actif" and os.path.exists(RUN_DIR + "/actif") \
                    and time.time() - dernier_export > 600:
                pi_exporter(c)
                dernier_export = time.time()
            ecrire_json(PI_ETAT, st)
            lsn = psql(c, "select coalesce(pg_last_wal_replay_lsn(), pg_current_wal_lsn())"
                       if rec else "select pg_current_wal_lsn()")[1] if rec is not None else ""
            Etat.donnees = {"mode": st.get("mode"), "actif": os.path.exists(RUN_DIR + "/actif"),
                            "gen": st.get("gen"), "replique_gen": st.get("replique_gen"),
                            "pg_recuperation": rec, "lsn": lsn, "internet": net,
                            "demarre": int(open("/proc/uptime").read().split()[0].split(".")[0]),
                            "heure": int(time.time())}
        except Exception as e:
            log(f"garde: erreur {e!r}")
        time.sleep(10)


# ================================================================ VPS : vigie
VPS_ETAT = ETAT_DIR + "/vps.json"


def pi_sante(c):
    """Le Pi sert-il ? (par le tunnel OU par l'adresse publique de la maison)"""
    st, _ = http_get(f"https://{c['pi_wg']}:8443/_matrix/client/versions", t=6, hote=c["domaine"])
    if st == 200:
        return True
    dns = [i for i in resoudre_ip4(c["domaine"]) if i != c["vps_ip4"]]
    for ip in dns:
        try:
            ctx = ssl.create_default_context()
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
            with socket.create_connection((ip, c["port_public"]), timeout=6) as s:
                with ctx.wrap_socket(s, server_hostname=c["domaine"]) as t:
                    t.sendall(f"GET /_matrix/client/versions HTTP/1.1\r\nHost: {c['domaine']}\r\n"
                              "Connection: close\r\n\r\n".encode())
                    if b" 200 " in t.recv(64):
                        return True
        except Exception:
            pass
    return False


def pi_etat(c):
    code, corps = http_get(f"http://{c['pi_wg']}:{c['port_http']}/", t=5)
    if code != 200:
        return None
    try:
        return json.loads(corps)
    except Exception:
        return None


def rsync_pi(c, src, dst, cle, delete=True, extra=()):
    cmd = ["rsync", "-a", "--numeric-ids", "--timeout=120", "-e",
           f"ssh -i {cle} -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new"]
    if delete:
        cmd += ["--delete", "--max-delete=2000"]
    for e in c["exclusions_miroir"]:
        cmd += ["--exclude", e]
    cmd += list(extra) + [src, dst]
    return sh(cmd, timeout=3600)[0] == 0


def vps_copier(c):
    """Copie les fichiers du Pi (configs, photos, volumes exportés). Seulement quand le Pi est actif."""
    ok = True
    for chemin in c["chemins_miroir"]:
        dst = "/root/" + chemin
        os.makedirs(dst, exist_ok=True)
        ok &= rsync_pi(c, f"root@{c['pi_wg']}:{chemin}", dst, c["cle_lecture"])
    base = "/root/secours-export"
    for v in c["volumes_export"]:
        src = f"{base}/volumes/{v}/"
        if os.path.isdir(src):
            sh(["docker", "volume", "create", v], ok=True)
            sh(["rsync", "-a", "--delete", src, f"/var/lib/docker/volumes/{v}/_data/"], timeout=900)
    if os.path.exists(base + "/tls/cert.pem"):
        os.makedirs(c["tls_dir"], mode=0o700, exist_ok=True)
        sh(["cp", base + "/tls/cert.pem", base + "/tls/key.pem", c["tls_dir"] + "/"], ok=True)
        with open(c["tls_dir"] + "/tls.yml", "w") as f:
            f.write("tls:\n  certificates:\n    - certFile: /secours-tls/cert.pem\n"
                    "      keyFile: /secours-tls/key.pem\n")
    return ok


def vps_images(c):
    """Mêmes versions que sur le Pi (version amd64 de la même image), puis construction des images maison."""
    images = lire_json("/root/secours-export/images.json", {})
    versions = lire_json("/root/secours-export/versions.json", {})
    for p in c["projets"]:
        svcs = images.get(p["nom"], {})
        if svcs:
            lignes = ["services:"]
            for s, dig in sorted(svcs.items()):
                if s in c["exclus_vps"]:
                    continue
                if "@sha256:" in dig:
                    if sh(["docker", "pull", "-q", dig], timeout=900, ok=True)[0] == 0:
                        lignes += [f"  {s}:", f"    image: {dig}"]
                        continue
                    ver = versions.get(p["nom"], {}).get(s)
                    tag = tag_amd64(dig.split("@")[0], ver) if ver else ""
                    if tag and sh(["docker", "pull", "-q", tag], timeout=900)[0] == 0:
                        lignes += [f"  {s}:", f"    image: {tag}"]
                    elif not dig.split("@")[0].startswith(p["nom"] + "-"):
                        log(f"images: {s} : version du Pi introuvable ({dig[:60]} {ver or ''})")
            with open(f"/etc/secours/images-{p['nom']}.yml", "w") as f:
                f.write("\n".join(lignes) + "\n" if len(lignes) > 1 else "services: {}\n")
        if os.path.isdir(p["dossier"]):
            base = compose_base(c, p, vps=True)
            sh(base + ["pull", "-q", "--ignore-buildable", "--ignore-pull-failures"], timeout=1800, ok=True)
            sh(base + ["build", "-q"], timeout=3600, ok=True)


def tag_amd64(repo, ver):
    """Étiquette amd64 de la même version d'un pont (registre mau.dev)."""
    if ver.startswith("v"):
        return f"{repo}:{ver}"
    hote, chemin = repo.split("/", 1)
    try:
        urllib.request.urlopen(f"https://{hote}/v2/", timeout=15)
        return ""
    except urllib.error.HTTPError as e:
        auth = e.headers.get("WWW-Authenticate", "")
    except Exception:
        return ""
    try:
        realm = re.search(r'realm="([^"]+)"', auth).group(1)
        service = re.search(r'service="([^"]+)"', auth).group(1)
        with urllib.request.urlopen(f"{realm}?service={service}&scope=repository:{chemin}:pull", timeout=15) as r:
            jeton = json.load(r)["token"]
        req = urllib.request.Request(f"https://{hote}/v2/{chemin}/tags/list?n=100000")
        req.add_header("Authorization", "Bearer " + jeton)
        with urllib.request.urlopen(req, timeout=30) as r:
            tags = json.load(r).get("tags") or []
    except Exception as e:
        log(f"images: liste des étiquettes de {repo} illisible ({e})")
        return ""
    for t in tags:
        if t.startswith(ver) and t.endswith("-amd64"):
            return f"{repo}:{t}"
    return ""


def vps_services_a_lancer(c, p):
    lances = lire_json("/root/secours-export/lances.json", [])
    code, out = sh(compose_base(c, p, vps=True) + ["config", "--services"], ok=True)
    tous = out.split()
    voulus = [s for s in tous if f"{p['nom']}/{s}" in lances] if lances else tous
    return [s for s in voulus if s not in c["exclus_vps"]]


def vps_lancer_pile(c):
    for p in c["projets"]:
        if not os.path.isdir(p["dossier"]):
            continue
        svcs = vps_services_a_lancer(c, p)
        if p["nom"] == c["projet_pg"]:
            premiers = [s for s in svcs if s in c["premiers"] + [c["service_pg"]]]
            if premiers:
                sh(compose_base(c, p, vps=True) + ["up", "-d", "--no-deps"] + premiers, timeout=900)
                time.sleep(15)
        if svcs:
            sh(compose_base(c, p, vps=True) + ["up", "-d", "--no-deps"] + svcs, timeout=1800)


def vps_arreter_pile(c):
    for x in geres(c):
        if x[4]:
            sh(["docker", "update", "--restart", "no", x[0]], ok=True)
    ids = [x[0] for x in geres(c) if x[4]]
    if ids:
        sh(["docker", "stop", "-t", "30"] + ids, timeout=300)


def vps_bascule(c, st):
    log("=== BASCULE : le Pi ne répond plus, le VPS prend le relais ===")
    st["role"] = "vps"
    st["gen"] = int(st.get("gen", 0)) + 1
    st["depuis"] = int(time.time())
    ecrire_json(VPS_ETAT, st)
    Etat.donnees = {"role": st["role"], "gen": st["gen"]}
    if not promouvoir(c):
        alerte(c, "Secours : la copie de la base sur le VPS n'a pas pu être activée. Le VPS démarre quand même.")
    vps_lancer_pile(c)
    for _ in range(60):
        if sh(["sh", "-c", f"docker exec $(docker ps -qf label=com.docker.compose.service=synapse | head -1) "
               "curl -fsS http://localhost:8008/health"], ok=True)[0] == 0:
            break
        time.sleep(5)
    if not duckdns(c, c["vps_ip4"], c["vps_ip6"], effacer=not c["vps_ip6"]):
        alerte(c, "Secours : impossible de changer l'adresse DuckDNS vers le VPS.")
    alerte(c, "Le serveur de la maison ne répond plus (coupure de courant ?). Le secours a pris le relais : "
              "tout continue, sauf Messenger et Instagram en pause jusqu'au retour du Pi.")


def vps_retour(c, st, pi):
    log("=== RETOUR : le Pi est revenu et stable, on lui rend la main ===")
    st["role"] = "retour"
    ecrire_json(VPS_ETAT, st)
    Etat.donnees = {"role": st["role"], "gen": st["gen"]}
    vps_arreter_pile(c)
    # dernières photos arrivées sur le VPS -> Pi
    rsync_pi(c, c["media_local"], f"root@{c['pi_wg']}:.", c["cle_media"], delete=False)
    fin = None
    for _ in range(40):
        cible = psql(c, "select pg_current_wal_lsn()")[1]
        p = pi_etat(c) or {}
        if cible and p.get("lsn"):
            d = psql(c, f"select pg_wal_lsn_diff('{cible}', '{p['lsn']}')")[1]
            try:
                if float(d) <= 0:
                    fin = True
                    break
            except ValueError:
                pass
        time.sleep(3)
    if not fin:
        log("retour: la copie du Pi n'a pas rattrapé, on annule et on reste sur le VPS")
        st["role"] = "vps"
        ecrire_json(VPS_ETAT, st)
        Etat.donnees = {"role": st["role"], "gen": st["gen"]}
        vps_lancer_pile(c)
        return
    st["role"] = "pi"
    st["depuis"] = int(time.time())
    ecrire_json(VPS_ETAT, st)
    Etat.donnees = {"role": st["role"], "gen": st["gen"]}
    for _ in range(60):
        time.sleep(5)
        p = pi_etat(c) or {}
        if p.get("actif") and pi_sante(c):
            break
    else:
        log("retour: le Pi n'a pas repris en 5 min — le VPS reprend")
        alerte(c, "Le Pi n'a pas réussi à reprendre la main : le secours reste actif.")
        st["role"] = "vps"
        st["gen"] = int(st["gen"]) + 1
        ecrire_json(VPS_ETAT, st)
        Etat.donnees = {"role": st["role"], "gen": st["gen"]}
        promouvoir(c)
        vps_lancer_pile(c)
        return
    alerte(c, "Le serveur de la maison est revenu et a repris la main. Messenger et Instagram reprennent.")
    st["replique_gen"] = -1          # la vigie recopiera la base du Pi au tour suivant
    ecrire_json(VPS_ETAT, st)


def vps_travail(c, images):
    try:
        vps_copier(c)
        if images:
            vps_images(c)
    except Exception as e:
        log(f"copie: erreur {e!r}")


def verifier_replique(c, st):
    """Prévient (max 1 fois/24 h) si la copie de la base est en retard de plus d'une heure."""
    # réplication en cours = à jour, même si le Pi n'a rien écrit depuis 1 h (nuit calme)
    if psql(c, "select count(*) from pg_stat_wal_receiver where status='streaming'")[1] == "1":
        return
    code, out = psql(c, "select coalesce(extract(epoch from now()-pg_last_xact_replay_timestamp())::int, -1)")
    try:
        retard = int(out)
    except ValueError:
        retard = -1 if pg_en_recuperation(c) else 999999
    if retard > 3600 and time.time() - st.get("alerte_replique", 0) > 86400:
        st["alerte_replique"] = int(time.time())
        ecrire_json(VPS_ETAT, st)
        alerte(c, "Secours : la copie de sécurité sur le VPS n'est plus à jour. Je répare au prochain passage.")
        st["replique_gen"] = -1


def vigie():
    c = conf()
    st = lire_json(VPS_ETAT, {"role": "pi", "gen": 0, "replique_gen": -1})
    Etat.donnees = {"role": st["role"], "gen": st["gen"]}
    serveur_http(c["vps_wg"], c["port_http"])
    ko_depuis, ok_depuis = None, None
    derniere_copie, dernieres_images, dernier_dns = 0, 0, 0
    travail = threading.Thread(target=lambda: None)
    log(f"vigie VPS démarrée (rôle {st['role']}, génération {st['gen']})")
    while True:
        try:
            c = conf()
            Etat.donnees = {"role": st["role"], "gen": st["gen"]}
            relais_pg(c, c["vps_wg"])
            if st["role"] == "pi":
                # la pile du VPS doit rester éteinte (sauf la base, en réplique)
                if any(x[4] for x in geres(c)):
                    log("des services tournent sur le VPS alors que le Pi est actif : arrêt")
                    vps_arreter_pile(c)
                pi = pi_etat(c)
                sain = pi_sante(c)
                if sain:
                    ko_depuis = None
                    if pi and pi.get("actif"):
                        if st.get("replique_gen") != st["gen"] or pg_en_recuperation(c) is False:
                            if reseed_pg(c, c["pi_wg"], "vps"):
                                st["replique_gen"] = st["gen"]
                                ecrire_json(VPS_ETAT, st)
                        if not travail.is_alive() and time.time() - derniere_copie > 120:
                            faire_images = time.time() - dernieres_images > 6 * 3600
                            if faire_images:
                                dernieres_images = time.time()
                            travail = threading.Thread(target=vps_travail, args=(c, faire_images), daemon=True)
                            travail.start()
                            derniere_copie = time.time()
                        verifier_replique(c, st)
                elif internet_ok():
                    ko_depuis = ko_depuis or time.time()
                    attente = time.time() - ko_depuis
                    if int(attente) % 60 < 15:
                        log(f"Pi injoignable depuis {int(attente)} s")
                    if attente >= c["delai_bascule"]:
                        vps_bascule(c, st)
                        ko_depuis, ok_depuis = None, None
                else:
                    ko_depuis = None    # c'est le VPS qui est coupé du monde : on ne décide rien
            elif st["role"] == "vps":
                if time.time() - dernier_dns > 600:
                    duckdns(c, c["vps_ip4"], c["vps_ip6"])
                    dernier_dns = time.time()
                pi = pi_etat(c)
                if pi and pi.get("internet") and pi.get("pg_recuperation") is True \
                        and pi.get("replique_gen") == st["gen"] and not pi.get("actif"):
                    ok_depuis = ok_depuis or time.time()
                    if time.time() - ok_depuis >= c["stabilite_retour"]:
                        vps_retour(c, st, pi)
                        ok_depuis = None
                else:
                    ok_depuis = None
            elif st["role"] == "retour":     # interrompu au milieu (redémarrage) : on reste sur le VPS
                st["role"] = "vps"
                ecrire_json(VPS_ETAT, st)
                vps_lancer_pile(c)
        except Exception as e:
            log(f"vigie: erreur {e!r}")
        time.sleep(15)


# ================================================================ entrée
def main():
    os.makedirs(ETAT_DIR, exist_ok=True)
    cmd = sys.argv[1] if len(sys.argv) > 1 else "etat"
    c = conf()
    if cmd == "garde":
        garde()
    elif cmd == "vigie":
        vigie()
    elif cmd == "filet":
        filet()
    elif cmd == "boot-passif":
        boot_passif()
    elif cmd == "reseed":
        if c.get("cote") == "vps":
            ok = reseed_pg(c, c["pi_wg"], "vps", force=True)
            # la vigie saura que la copie est déjà faite (sinon elle la refait au démarrage)
            st = lire_json(VPS_ETAT, {"role": "pi", "gen": 0, "replique_gen": -1})
            if ok and st.get("role") == "pi":
                st["replique_gen"] = st.get("gen", 0)
                ecrire_json(VPS_ETAT, st)
            print(ok)
        else:
            print(reseed_pg(c, c["vps_wg"], "pi", force=True))
    elif cmd == "copie":
        print(vps_copier(c))
    elif cmd == "images":
        vps_images(c)
    elif cmd == "export":
        pi_exporter(c)
    elif cmd == "etat":
        print(json.dumps({"vps": lire_json(VPS_ETAT, None), "pi": lire_json(PI_ETAT, None),
                          "pg_recuperation": pg_en_recuperation(c)}, indent=1))
    else:
        print(__doc__)


if __name__ == "__main__":
    main()

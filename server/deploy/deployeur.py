"""Déployeur : reçoit chaque nouvelle version compilée par GitHub et la met en ligne sous /app/,
puis prévient l'utilisateur dans sa messagerie (compte « Messagerie »).

Sécurité : chaque envoi porte un jeton OIDC signé par GitHub Actions. On vérifie la signature,
le dépôt, la branche main et le workflow. Aucun secret partagé n'est stocké sur GitHub.

Résilience : un échec du message n'empêche pas la mise en ligne ; une version web absente
garde l'ancienne version web et ne remplace que l'APK ; l'ancienne version est gardée de côté.

Réglages (variables d'environnement, fichier .env du serveur, jamais dans le dépôt) :
  ALLOWED_REPO      propriétaire/dépôt autorisé (obligatoire)
  DEPLOY_AUDIENCE   audience attendue du jeton (défaut : messagerie-deploy)
  PUBLIC_URL        adresse publique du serveur, pour les liens du message
  BOT_TOKEN         jeton du compte « Messagerie » (facultatif : sans lui, pas de message)
  NOTIFY_ROOM       salon où écrire (facultatif) : seulement le salon privé du compte « Messagerie »
                    avec l'utilisateur ; tout autre salon (groupe, salon relié à WhatsApp/Messenger…) est refusé
  BOT_LOCALPART     nom du compte des annonces (défaut : messagerie) ; un autre compte est refusé
  MATRIX_URL        Synapse interne (défaut http://synapse:8008)
  APP_DIR           dossier servi sous /app/ (défaut /web/app)
  DIAG_USERS        comptes dont l'appli peut envoyer son journal technique (séparés par des virgules)

Journal technique : l'appli envoie ses anomalies (sans contenu de message) avec le jeton Matrix
de l'utilisateur ; gardé 14 jours dans /data/diag. Le contrôle de la nuit (controle.yml, signé GitHub)
en lit un résumé.
"""
import asyncio
import hashlib
import html
import json
import os
import re
import shutil
import tempfile
import time
import uuid
import zipfile
from pathlib import Path

import jwt
from aiohttp import ClientSession, ClientTimeout, web

ISSUER = "https://token.actions.githubusercontent.com"
ALLOWED_REPO = os.environ.get("ALLOWED_REPO", "").strip().lower()
AUDIENCE = os.environ.get("DEPLOY_AUDIENCE", "messagerie-deploy")
PUBLIC_URL = os.environ.get("PUBLIC_URL", "").rstrip("/")
BOT_TOKEN = os.environ.get("BOT_TOKEN", "")
NOTIFY_ROOM = os.environ.get("NOTIFY_ROOM", "")
BOT_LOCALPART = os.environ.get("BOT_LOCALPART", "messagerie").strip().lower()
# types d'état posés par les passerelles (mautrix…) : un tel salon part vers un vrai réseau
BRIDGE_STATE_TYPES = {"m.bridge", "uk.half-shot.bridge"}
MATRIX_URL = os.environ.get("MATRIX_URL", "http://synapse:8008").rstrip("/")
APP_DIR = Path(os.environ.get("APP_DIR", "/web/app"))
OLD_DIR = Path(os.environ.get("OLD_DIR", "/anciennes"))
DATA = Path(os.environ.get("DATA_DIR", "/data"))
KEEP_OLD = int(os.environ.get("KEEP_OLD", "3"))
MAX_BYTES = 400 * 1024 * 1024
DIAG_USERS = {u.strip() for u in os.environ.get("DIAG_USERS", "").split(",") if u.strip()}
DIAG_DIR = DATA / "diag"
DIAG_DAYS = 14

_jwks = jwt.PyJWKClient(f"{ISSUER}/.well-known/jwks", cache_keys=True, lifespan=3600)
_lock = asyncio.Lock()
_seen_jti: dict[str, float] = {}


def log(*a):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), *a, flush=True)


def vtuple(v: str) -> tuple[int, ...]:
    return tuple(int(x) if x.isdigit() else 0 for x in (v or "0").split("+")[0].split("."))


def check_token(request: web.Request, workflows: tuple[str, ...], main_only: bool = False) -> dict:
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        raise web.HTTPUnauthorized(text="jeton manquant")
    token = auth[7:]
    try:
        key = _jwks.get_signing_key_from_jwt(token).key
        c = jwt.decode(token, key, algorithms=["RS256"], audience=AUDIENCE, issuer=ISSUER,
                       options={"require": ["exp", "iat", "aud", "iss", "sub"]})
    except Exception as e:  # signature, expiration, audience…
        log("jeton refusé :", type(e).__name__)
        raise web.HTTPUnauthorized(text="jeton refusé")
    repo = str(c.get("repository", "")).lower()
    wf = str(c.get("job_workflow_ref", "")).lower()
    if not ALLOWED_REPO or repo != ALLOWED_REPO:
        raise web.HTTPForbidden(text="dépôt non autorisé")
    if not any(wf.startswith(f"{ALLOWED_REPO}/.github/workflows/{w}@") for w in workflows):
        raise web.HTTPForbidden(text="workflow non autorisé")
    if main_only and c.get("ref") != "refs/heads/main":
        raise web.HTTPForbidden(text="seule la branche main peut publier")
    jti = str(c.get("jti", ""))
    now = time.time()
    for k in [k for k, t in _seen_jti.items() if t < now]:
        _seen_jti.pop(k, None)
    if jti in _seen_jti:
        raise web.HTTPForbidden(text="jeton déjà utilisé")
    _seen_jti[jti] = float(c["exp"])
    return c


async def read_form(request: web.Request, tmp: Path) -> tuple[dict, dict]:
    fields, files, total = {}, {}, 0
    reader = await request.multipart()
    async for part in reader:
        if part.filename:
            dest = tmp / (part.name + ".bin")
            with open(dest, "wb") as f:
                while chunk := await part.read_chunk(1 << 20):
                    total += len(chunk)
                    if total > MAX_BYTES:
                        raise web.HTTPRequestEntityTooLarge(max_size=MAX_BYTES, actual_size=total)
                    f.write(chunk)
            files[part.name] = dest
        else:
            fields[part.name] = (await part.text())[:20000]
    return fields, files


def current_version() -> str:
    try:
        v = json.loads((APP_DIR / "version.json").read_text())
        return v.get("web") or v["version"]
    except Exception:
        return "0"


def safe_extract(zip_path: Path, dest: Path):
    with zipfile.ZipFile(zip_path) as z:
        for n in z.namelist():
            p = (dest / n).resolve()
            if not str(p).startswith(str(dest.resolve())):
                raise ValueError("chemin interdit dans le zip")
        z.extractall(dest)
    if not (dest / "index.html").exists():
        raise ValueError("version web sans index.html")


def install(version: str, notes: str, files: dict) -> list[str]:
    """Prépare la nouvelle version à côté, puis bascule d'un coup. Renvoie ce qui a été mis à jour."""
    web_root = APP_DIR.parent
    staging = web_root / f".nouvelle-{uuid.uuid4().hex[:8]}"
    done = []
    try:
        web_zip = files.get("web")
        if web_zip:
            try:
                staging.mkdir()
                safe_extract(web_zip, staging)
                done.append("web")
            except Exception as e:
                log("version web ignorée :", e)
                shutil.rmtree(staging, ignore_errors=True)
        if not staging.exists():
            if not APP_DIR.exists():
                raise RuntimeError("aucune version web et rien à garder")
            shutil.copytree(APP_DIR, staging)
        # garder ce qui a été ajouté à côté de la version web (APK, modèle vocal, config push…)
        if APP_DIR.exists():
            for item in APP_DIR.iterdir():
                if not (staging / item.name).exists():
                    (shutil.copytree if item.is_dir() else shutil.copy2)(item, staging / item.name)
        # « version » = version de l'APK réellement disponible : c'est elle que les téléphones comparent
        # pour proposer une mise à jour. Sans nouvel APK, on garde celle d'avant (sinon le bandeau
        # « Nouvelle version » reviendrait sans fin après chaque installation).
        apk_version = version
        apk = files.get("apk")
        if apk and apk.stat().st_size > 1_000_000 and open(apk, "rb").read(2) == b"PK":
            shutil.copy2(apk, staging / "Messagerie.apk")
            done.append("android")
        else:
            try:
                prev = json.loads((APP_DIR / "version.json").read_text())
                apk_version = prev.get("apk") or prev["version"]
            except Exception:
                pass
        # installateur Windows, à côté de l'APK : lien direct /app/Messagerie-Installation.exe
        exe = files.get("exe")
        if exe and exe.stat().st_size > 1_000_000 and open(exe, "rb").read(2) == b"MZ":
            shutil.copy2(exe, staging / "Messagerie-Installation.exe")
            done.append("windows")
        (staging / "version.json").write_text(json.dumps(
            {"app_name": "messagerie", "version": apk_version, "apk": apk_version, "web": version,
             "notes": notes, "date": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}, ensure_ascii=False))
        os.chmod(staging, 0o755)
        # bascule
        old = web_root / f".ancienne-{uuid.uuid4().hex[:8]}"
        if APP_DIR.exists():
            APP_DIR.rename(old)
        staging.rename(APP_DIR)
        if old.exists():
            OLD_DIR.mkdir(parents=True, exist_ok=True)
            shutil.move(str(old), str(OLD_DIR / f"app-{time.strftime('%Y%m%d-%H%M%S')}"))
            olds = sorted(OLD_DIR.glob("app-*"))
            for o in olds[:-KEEP_OLD]:
                shutil.rmtree(o, ignore_errors=True)
        return done
    finally:
        shutil.rmtree(staging, ignore_errors=True)


def md_to_html(text: str) -> str:
    out = []
    for line in text.splitlines():
        t = html.escape(line.strip())
        t = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", t)
        if t.startswith(("- ", "• ")):
            out.append(f"• {t[2:]}")
        else:
            out.append(t)
    return "<br>".join(out)


async def _safe_target() -> str | None:
    """Vérifie, avant CHAQUE annonce, qu'elle ne peut partir que dans le salon privé du compte « Messagerie » :
    le jeton est bien celui de ce compte (jamais celui d'une personne), le salon n'est relié à aucun réseau
    (pas d'état de passerelle) et ne compte que deux membres. Renvoie la raison du refus, sinon None."""
    h = {"Authorization": f"Bearer {BOT_TOKEN}"}
    room = NOTIFY_ROOM
    try:
        async with ClientSession(timeout=ClientTimeout(total=20)) as s:
            async with s.get(f"{MATRIX_URL}/_matrix/client/v3/account/whoami", headers=h) as r:
                if r.status != 200:
                    return f"jeton refusé ({r.status})"
                me = (await r.json()).get("user_id", "")
            if me.split(":")[0].lstrip("@").lower() != BOT_LOCALPART:
                return f"le jeton n'est pas celui du compte {BOT_LOCALPART} : {me.split(':')[0]}"
            async with s.get(f"{MATRIX_URL}/_matrix/client/v3/rooms/{room}/joined_members", headers=h) as r:
                if r.status != 200:
                    return f"salon inaccessible ({r.status})"
                members = list((await r.json()).get("joined", {}).keys())
            if len(members) > 2:
                return f"salon de {len(members)} membres (attendu : le compte Messagerie et l'utilisateur)"
            others = [m for m in members if m != me]
            # un membre « fantôme » de passerelle (@whatsapp_…, @meta_…) : salon relié à un réseau
            if any(re.match(r"@(whatsapp|meta|instagram|facebook|gmessages|telegram|signal|discord|slack|twitter|linkedin|bluesky)", m) for m in others):
                return "salon relié à une passerelle"
            async with s.get(f"{MATRIX_URL}/_matrix/client/v3/rooms/{room}/state", headers=h) as r:
                if r.status != 200:
                    return f"état du salon illisible ({r.status})"
                types = {ev.get("type") for ev in await r.json()}
            if types & BRIDGE_STATE_TYPES:
                return "salon relié à une passerelle (état m.bridge)"
    except Exception as e:
        return f"vérification impossible : {e}"
    return None


async def send_message(text: str) -> bool:
    if not (BOT_TOKEN and NOTIFY_ROOM):
        log("message non envoyé : compte Messagerie pas configuré")
        return False
    why = await _safe_target()
    if why:
        # jamais d'envoi au hasard : mieux vaut pas d'annonce qu'une annonce chez des amis
        log("ANNONCE BLOQUÉE :", why)
        return False
    url = f"{MATRIX_URL}/_matrix/client/v3/rooms/{NOTIFY_ROOM}/send/m.room.message/{uuid.uuid4().hex}"
    body = {"msgtype": "m.text", "body": text, "format": "org.matrix.custom.html",
            "formatted_body": md_to_html(text)}
    for attempt in range(3):
        try:
            async with ClientSession(timeout=ClientTimeout(total=20)) as s:
                async with s.put(url, json=body, headers={"Authorization": f"Bearer {BOT_TOKEN}"}) as r:
                    if r.status == 200:
                        return True
                    log("message refusé :", r.status, (await r.text())[:200])
        except Exception as e:
            log("message impossible :", e)
        await asyncio.sleep(5 * (attempt + 1))
    return False


def release_text(version: str, notes: str, done: list[str]) -> str:
    lines = [f"**Nouvelle version {version} disponible**", ""]
    notes = notes.strip()
    lines += [notes, ""] if notes else []
    if "android" in done and PUBLIC_URL:
        lines.append(f"Téléphone : {PUBLIC_URL}/app/Messagerie.apk")
    if "web" in done and PUBLIC_URL:
        lines.append(f"Version web : {PUBLIC_URL}/app/")
    if "windows" in done and PUBLIC_URL:
        lines.append(f"PC Windows : {PUBLIC_URL}/app/Messagerie-Installation.exe (ou mise à jour proposée au lancement)")
    else:
        lines.append("PC Windows : l'appli propose la mise à jour au prochain lancement.")
    return "\n".join(lines)


async def release(request: web.Request):
    check_token(request, ("build.yml",), main_only=True)
    with tempfile.TemporaryDirectory(dir=DATA) as d:
        fields, files = await read_form(request, Path(d))
        version = fields.get("version", "").strip()
        if not re.fullmatch(r"\d+\.\d+\.\d+", version):
            raise web.HTTPBadRequest(text="numéro de version invalide")
        notes = fields.get("notes", "")
        async with _lock:
            cur = current_version()
            if vtuple(version) <= vtuple(cur):
                log(f"{version} ignorée (déjà {cur} en ligne)")
                return web.json_response({"ok": True, "deja": cur})
            done = await asyncio.to_thread(install, version, notes, files)
        log(f"version {version} en ligne ({', '.join(done) or 'version.json'})")
    sent = await send_message(release_text(version, notes, done))
    return web.json_response({"ok": True, "version": version, "mis_a_jour": done, "message": sent})


async def notify(request: web.Request):
    """Message libre de la tâche de contrôle (ex. « problème trouvé, pas corrigé automatiquement »)."""
    check_token(request, ("rapport.yml",))
    data = await request.json()
    text = str(data.get("text", "")).strip()[:4000]
    if not text:
        raise web.HTTPBadRequest(text="message vide")
    return web.json_response({"ok": await send_message(text)})


async def _whoami(token: str) -> str | None:
    try:
        async with ClientSession(timeout=ClientTimeout(total=10)) as s:
            async with s.get(f"{MATRIX_URL}/_matrix/client/v3/account/whoami",
                             headers={"Authorization": f"Bearer {token}"}) as r:
                if r.status == 200:
                    return (await r.json()).get("user_id")
    except Exception as e:
        log("whoami impossible :", e)
    return None


def _user_dir(user: str) -> Path:
    return DIAG_DIR / hashlib.sha256(user.encode()).hexdigest()[:12]


async def diag_upload(request: web.Request):
    auth = request.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        raise web.HTTPUnauthorized(text="jeton manquant")
    user = await _whoami(auth[7:])
    if not user:
        raise web.HTTPUnauthorized(text="jeton refusé")
    if user not in DIAG_USERS:
        raise web.HTTPForbidden(text="journal non activé pour ce compte")
    raw = await request.read()
    if len(raw) > 512 * 1024:
        raise web.HTTPRequestEntityTooLarge(max_size=512 * 1024, actual_size=len(raw))
    try:
        body = json.loads(raw)
        assert isinstance(body, dict)
    except Exception:
        raise web.HTTPBadRequest(text="journal illisible")
    d = _user_dir(user)
    d.mkdir(parents=True, exist_ok=True)
    day = time.strftime("%Y-%m-%d", time.gmtime())
    with open(d / f"{day}.jsonl", "a") as f:
        f.write(json.dumps({"recu": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), **body}, ensure_ascii=False) + "\n")
    limit = time.time() - DIAG_DAYS * 86400
    for old in DIAG_DIR.glob("*/*.jsonl"):
        if old.stat().st_mtime < limit:
            old.unlink(missing_ok=True)
    return web.json_response({"ok": True})


def diag_summary(hours: int = 48) -> dict:
    """Résumé technique des dernières heures, tous comptes confondus (aucun identifiant de compte)."""
    since = time.time() - hours * 3600
    since_day = time.strftime("%Y-%m-%d", time.gmtime(since))
    counts, anomalies, versions, last, devices = {}, [], set(), 0.0, 0
    for d in DIAG_DIR.glob("*") if DIAG_DIR.exists() else []:
        got = False
        for f in sorted(d.glob("*.jsonl")):
            if f.stat().st_mtime < since:
                continue
            for line in f.read_text().splitlines():
                try:
                    e = json.loads(line)
                except Exception:
                    continue
                got = True
                last = max(last, f.stat().st_mtime)
                versions.add(str(e.get("v", "")))
                for part in (e.get("parts") or {}).values():
                    if not isinstance(part, dict):
                        continue
                    for k, n in (part.get("c") or {}).items():
                        day, _, ev = str(k).partition("|")
                        if day >= since_day and isinstance(n, (int, float)):
                            counts[ev] = counts.get(ev, 0) + n
                    for a in part.get("a") or []:
                        if isinstance(a, dict) and str(a.get("t", "")) >= since_day:
                            anomalies.append(a)
        devices += got
    anomalies.sort(key=lambda a: str(a.get("t", "")))
    return {"heures": hours, "appareils": devices, "versions": sorted(v for v in versions if v),
            "dernier_envoi_il_y_a_h": round((time.time() - last) / 3600, 1) if last else None,
            "compteurs": dict(sorted(counts.items())), "anomalies": anomalies[-40:]}


async def diag_resume(request: web.Request):
    check_token(request, ("controle.yml",), main_only=True)
    hours = min(int(request.query.get("heures", "48") or 48), DIAG_DAYS * 24)
    return web.json_response(await asyncio.to_thread(diag_summary, hours))


async def health(_):
    why = await _safe_target() if (BOT_TOKEN and NOTIFY_ROOM) else "pas configuré"
    return web.json_response({"ok": True, "version": current_version(),
                              "message": why is None, "message_bloque": why})


def main():
    DATA.mkdir(parents=True, exist_ok=True)
    app = web.Application(client_max_size=MAX_BYTES)
    app.router.add_post("/_deploy/v1/release", release)
    app.router.add_post("/_deploy/v1/notify", notify)
    app.router.add_get("/_deploy/v1/health", health)
    app.router.add_post("/_deploy/v1/diag", diag_upload)
    app.router.add_get("/_deploy/v1/diag/resume", diag_resume)
    log(f"déployeur prêt (dépôt autorisé : {'oui' if ALLOWED_REPO else 'NON CONFIGURÉ'})")
    web.run_app(app, port=int(os.environ.get("PORT", "8095")), print=None)


if __name__ == "__main__":
    main()

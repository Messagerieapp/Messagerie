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
  NOTIFY_ROOM       salon où écrire (facultatif)
  MATRIX_URL        Synapse interne (défaut http://synapse:8008)
  APP_DIR           dossier servi sous /app/ (défaut /web/app)
"""
import asyncio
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
MATRIX_URL = os.environ.get("MATRIX_URL", "http://synapse:8008").rstrip("/")
APP_DIR = Path(os.environ.get("APP_DIR", "/web/app"))
OLD_DIR = Path(os.environ.get("OLD_DIR", "/anciennes"))
DATA = Path(os.environ.get("DATA_DIR", "/data"))
KEEP_OLD = int(os.environ.get("KEEP_OLD", "3"))
MAX_BYTES = 400 * 1024 * 1024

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
        return json.loads((APP_DIR / "version.json").read_text())["version"]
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
        apk = files.get("apk")
        if apk and apk.stat().st_size > 1_000_000 and open(apk, "rb").read(2) == b"PK":
            shutil.copy2(apk, staging / "Messagerie.apk")
            done.append("android")
        (staging / "version.json").write_text(json.dumps(
            {"app_name": "messagerie", "version": version, "notes": notes,
             "date": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}, ensure_ascii=False))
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


async def send_message(text: str) -> bool:
    if not (BOT_TOKEN and NOTIFY_ROOM):
        log("message non envoyé : compte Messagerie pas configuré")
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


async def health(_):
    return web.json_response({"ok": True, "version": current_version(),
                              "message": bool(BOT_TOKEN and NOTIFY_ROOM)})


def main():
    DATA.mkdir(parents=True, exist_ok=True)
    app = web.Application(client_max_size=MAX_BYTES)
    app.router.add_post("/_deploy/v1/release", release)
    app.router.add_post("/_deploy/v1/notify", notify)
    app.router.add_get("/_deploy/v1/health", health)
    log(f"déployeur prêt (dépôt autorisé : {'oui' if ALLOWED_REPO else 'NON CONFIGURÉ'})")
    web.run_app(app, port=int(os.environ.get("PORT", "8095")), print=None)


if __name__ == "__main__":
    main()

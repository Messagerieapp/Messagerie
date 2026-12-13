"""Service « Cloud » de la Messagerie, sur le serveur de la maison (Raspberry).

Petit, à part, sans dépendance : s'il s'arrête, la messagerie et le Cloud (rangé dans Synapse)
continuent ; seuls la jauge du disque et les liens de partage manquent.

- GET  /_cloud/espace              (connecté) place libre / totale du disque des médias, liens actifs ou non
- GET  /_cloud/liens               (connecté) mes liens encore valables
- POST /_cloud/liens               (connecté) {room, item, days} -> lien public d'un fichier de MON Cloud
- DELETE /_cloud/liens/<jeton>     (connecté) annule un de mes liens
- GET  /_cloud/l/<jeton>           (public)   petite page : aperçu + Télécharger
- GET  /_cloud/l/<jeton>/fichier   (public)   le fichier (lecture seule, reprise / avance rapide vidéo)

Sécurité des liens : jeton aléatoire de 192 bits, lecture seule, fin obligatoire (1, 7 ou 30 jours),
annulable ; avant de créer un lien, le service vérifie AVEC LE JETON DE LA PERSONNE que le fichier est bien
une fiche de son propre salon Cloud. Les fichiers sont lus en lecture seule dans la médiathèque de Synapse.
Aucune donnée personnelle dans ce code : tout vient de l'environnement.
"""

import html
import json
import os
import re
import secrets
import shutil
import subprocess
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SYNAPSE_URL = os.environ.get("SYNAPSE_URL", "http://synapse:8008").rstrip("/")
MEDIA_DIR = os.environ.get("MEDIA_DIR", "/media")  # media_store_path de Synapse, monté en lecture seule
DATA_DIR = os.environ.get("DATA_DIR", "/data")
PORT = int(os.environ.get("PORT", "8095"))
LINKS_ON = os.environ.get("LINKS", "1") == "1"
CLOUD_ROOM_TYPE = "fr.louis.messagerie.cloud"
ITEM_TYPE = "fr.louis.messagerie.cloud.item"
ALLOWED_DAYS = {1, 7, 30}
MAX_LINKS_PER_USER = 200

# Base de Synapse (lecture seule) : vérifier qui a envoyé un fichier avant d'en faire un lien public.
# Absente = vérification sautée (le service marche quand même, comme avant).
PG = {k: os.environ.get("PG" + k, "") for k in ("HOST", "PORT", "USER", "PASSWORD", "DATABASE")}

_lock = threading.Lock()
_links_file = os.path.join(DATA_DIR, "liens.json")
_whoami_cache: dict = {}  # jeton -> (utilisateur, valable jusqu'à)


# ---------- Liens (fichier JSON, écrit de façon atomique) ----------

def _load() -> dict:
    try:
        with open(_links_file, encoding="utf-8") as f:
            data = json.load(f)
            return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _save(data: dict) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    tmp = _links_file + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f)
    os.replace(tmp, _links_file)


def _alive(data: dict) -> dict:
    now = time.time()
    return {k: v for k, v in data.items() if isinstance(v, dict) and v.get("expires", 0) / 1000 > now}


# ---------- Synapse ----------

def _synapse(path: str, token: str):
    req = urllib.request.Request(SYNAPSE_URL + path, headers={"Authorization": "Bearer " + token})
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode("utf-8") or "{}")


def _user_of(token: str):
    if not token:
        return None
    now = time.time()
    hit = _whoami_cache.get(token)
    if hit and hit[1] > now:
        return hit[0]
    try:
        user = _synapse("/_matrix/client/v3/account/whoami", token).get("user_id")
    except Exception:
        return None
    if user:
        if len(_whoami_cache) > 500:
            _whoami_cache.clear()
        _whoami_cache[token] = (user, now + 120)
    return user


_MEDIA_ID = re.compile(r"^[A-Za-z0-9_-]{8,}$")


def _uploader(media_id: str):
    """Compte qui a envoyé ce fichier (table local_media_repository), "" si inconnu, None si base injoignable."""
    if not PG["HOST"] or not _MEDIA_ID.match(media_id):
        return None
    env = dict(os.environ, PGPASSWORD=PG["PASSWORD"])
    try:
        out = subprocess.run(
            ["psql", "-h", PG["HOST"], "-p", PG["PORT"] or "5432", "-U", PG["USER"], "-d", PG["DATABASE"], "-At", "-c",
             f"SELECT user_id FROM local_media_repository WHERE media_id = '{media_id}'"],
            env=env, capture_output=True, text=True, timeout=10)
        return out.stdout.strip() if out.returncode == 0 else None
    except Exception:
        return None


def _media_path(mxc: str):
    """Fichier d'un mxc://serveur/identifiant dans la médiathèque locale (None si étranger ou bizarre)."""
    m = re.match(r"^mxc://([^/]+)/([^/]+)$", mxc or "")
    if not m or not _MEDIA_ID.match(m.group(2)):
        return None
    mid = m.group(2)
    p = os.path.join(MEDIA_DIR, "local_content", mid[0:2], mid[2:4], mid[4:])
    return p if os.path.isfile(p) else None


# ---------- Page publique ----------

_PAGE = """<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow">
<title>{title}</title><style>
body{{font-family:-apple-system,system-ui,Segoe UI,Roboto,sans-serif;margin:0;background:#f2f2f7;color:#1c1c1e;
display:flex;min-height:100vh;align-items:center;justify-content:center}}
.c{{background:#fff;border-radius:20px;padding:28px;max-width:560px;width:calc(100% - 32px);box-shadow:0 4px 24px #0001;text-align:center}}
h1{{font-size:19px;margin:8px 0 4px;word-break:break-word}} p{{color:#6e6e73;margin:4px 0 18px;font-size:14px}}
img,video{{max-width:100%;max-height:60vh;border-radius:12px;margin-bottom:16px}}
a.b{{display:inline-block;background:#0a84ff;color:#fff;text-decoration:none;padding:12px 26px;border-radius:12px;font-weight:600}}
.i{{font-size:48px}}
@media (prefers-color-scheme:dark){{body{{background:#000;color:#f2f2f7}}.c{{background:#1c1c1e}}}}
</style></head><body><div class="c">{body}</div></body></html>"""


def _fmt_size(n: int) -> str:
    if n < 1000:
        return f"{n} o"
    if n < 1_000_000:
        return f"{n / 1000:.0f} Ko"
    if n < 1_000_000_000:
        return f"{n / 1_000_000:.1f} Mo".replace(".", ",")
    return f"{n / 1_000_000_000:.1f} Go".replace(".", ",")


class Handler(BaseHTTPRequestHandler):
    server_version = "Cloud"
    sys_version = ""

    def log_message(self, fmt, *args):  # pas de journal des adresses ni des jetons
        pass

    # --- réponses ---
    def _headers(self, status: int, ctype: str, length=None, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        if length is not None:
            self.send_header("Content-Length", str(length))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Robots-Tag", "noindex, nofollow")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()

    def _json(self, status: int, obj):
        body = json.dumps(obj).encode("utf-8")
        self._headers(status, "application/json", len(body))
        self.wfile.write(body)

    def _html(self, status: int, title: str, inner: str):
        body = _PAGE.format(title=html.escape(title), body=inner).encode("utf-8")
        self._headers(status, "text/html; charset=utf-8", len(body),
                      {"Content-Security-Policy": "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'"})
        self.wfile.write(body)

    def _gone(self):
        self._html(404, "Lien expiré", '<div class="i">🔒</div><h1>Ce lien ne marche plus</h1>'
                   '<p>Il a expiré ou a été annulé. Demande un nouveau lien à la personne qui te l\'a envoyé.</p>')

    def _me(self):
        auth = self.headers.get("Authorization", "")
        return _user_of(auth[7:].strip() if auth.startswith("Bearer ") else "")

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > 10_000:
            return {}
        try:
            j = json.loads(self.rfile.read(n).decode("utf-8"))
            return j if isinstance(j, dict) else {}
        except ValueError:
            return {}

    def _base(self):
        host = self.headers.get("X-Forwarded-Host") or self.headers.get("Host") or ""
        return "https://" + host.split(",")[0].strip()

    # --- routes ---
    def do_GET(self):
        path = urllib.parse.urlparse(self.path).path
        if path == "/_cloud/sante":
            return self._json(200, {"ok": True})
        m = re.match(r"^/_cloud/l/([A-Za-z0-9_-]{20,64})(/fichier)?$", path)
        if m:
            return self._public(m.group(1), bool(m.group(2)))
        user = self._me()
        if not user:
            return self._json(401, {"errcode": "M_UNKNOWN_TOKEN", "error": "Connexion requise"})
        if path == "/_cloud/espace":
            try:
                du = shutil.disk_usage(MEDIA_DIR)
                return self._json(200, {"free": du.free, "total": du.total, "links": LINKS_ON})
            except OSError:
                return self._json(200, {"links": LINKS_ON})
        if path == "/_cloud/liens":
            with _lock:
                mine = [
                    {"token": t, "item": v["item"], "url": self._base() + "/_cloud/l/" + t, "expires": v["expires"]}
                    for t, v in _alive(_load()).items() if v.get("user") == user
                ]
            return self._json(200, {"links": mine})
        return self._json(404, {"errcode": "M_NOT_FOUND"})

    def do_HEAD(self):
        return self.do_GET()

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        user = self._me()
        if not user:
            return self._json(401, {"errcode": "M_UNKNOWN_TOKEN", "error": "Connexion requise"})
        if path != "/_cloud/liens":
            return self._json(404, {"errcode": "M_NOT_FOUND"})
        if not LINKS_ON:
            return self._json(403, {"errcode": "M_FORBIDDEN", "error": "Liens de partage désactivés"})
        b = self._body()
        room, item, days = b.get("room"), b.get("item"), b.get("days")
        if not isinstance(room, str) or not isinstance(item, str) or days not in ALLOWED_DAYS:
            return self._json(400, {"errcode": "M_BAD_JSON", "error": "room, item, days (1, 7 ou 30)"})
        token = self.headers.get("Authorization", "")[7:].strip()
        q = urllib.parse.quote
        try:
            create = _synapse(f"/_matrix/client/v3/rooms/{q(room, safe='')}/state/m.room.create/", token)
            fiche = _synapse(f"/_matrix/client/v3/rooms/{q(room, safe='')}/state/{ITEM_TYPE}/{q(item, safe='')}", token)
        except urllib.error.HTTPError:
            return self._json(403, {"errcode": "M_FORBIDDEN", "error": "Fichier introuvable dans ton Cloud"})
        except Exception:
            return self._json(502, {"errcode": "M_UNKNOWN", "error": "Serveur occupé, réessaie"})
        try:
            members = _synapse(f"/_matrix/client/v3/rooms/{q(room, safe='')}/joined_members", token).get("joined", {})
        except Exception:
            members = {}
        # mon Cloud = salon du Cloud dont je suis le SEUL membre
        if create.get("type") != CLOUD_ROOM_TYPE or list(members) != [user]:
            return self._json(403, {"errcode": "M_FORBIDDEN", "error": "Ce n'est pas ton Cloud"})
        mxc = fiche.get("mxc")
        if fiche.get("kind") != "file" or fiche.get("trashed") or not _media_path(mxc):
            return self._json(404, {"errcode": "M_NOT_FOUND", "error": "Fichier introuvable"})
        # le fichier doit avoir été envoyé par moi (une fiche est écrite par l'appli, donc modifiable : on vérifie)
        owner = _uploader(mxc.rsplit("/", 1)[-1])
        if owner is not None and owner != user:
            return self._json(403, {"errcode": "M_FORBIDDEN", "error": "Ce fichier n'est pas à toi"})
        new = secrets.token_urlsafe(24)
        expires = int((time.time() + days * 86400) * 1000)
        with _lock:
            data = _alive(_load())
            if sum(1 for v in data.values() if v.get("user") == user) >= MAX_LINKS_PER_USER:
                return self._json(429, {"errcode": "M_LIMIT_EXCEEDED", "error": "Trop de liens actifs"})
            data[new] = {
                "user": user, "item": item, "mxc": mxc,
                "name": str(fiche.get("name") or "fichier")[:200],
                "mime": str(fiche.get("mime") or "application/octet-stream")[:100],
                "expires": expires, "created": int(time.time() * 1000),
            }
            _save(data)
        return self._json(200, {"token": new, "item": item, "url": self._base() + "/_cloud/l/" + new, "expires": expires})

    def do_DELETE(self):
        path = urllib.parse.urlparse(self.path).path
        user = self._me()
        if not user:
            return self._json(401, {"errcode": "M_UNKNOWN_TOKEN", "error": "Connexion requise"})
        m = re.match(r"^/_cloud/liens/([A-Za-z0-9_-]{20,64})$", path)
        if not m:
            return self._json(404, {"errcode": "M_NOT_FOUND"})
        with _lock:
            data = _alive(_load())
            if data.get(m.group(1), {}).get("user") == user:
                del data[m.group(1)]
            _save(data)
        return self._json(200, {})

    # --- public ---
    def _public(self, token: str, raw: bool):
        if not LINKS_ON:
            return self._gone()
        with _lock:
            link = _alive(_load()).get(token)
        path = _media_path(link["mxc"]) if link else None
        if not link or not path:
            return self._gone()
        name, mime = link["name"], link["mime"]
        size = os.path.getsize(path)
        if not raw:
            esc = html.escape(name)
            url = "/_cloud/l/" + token + "/fichier"
            preview = ""
            if mime.startswith("image/") and mime not in ("image/heic", "image/heif"):
                preview = f'<img src="{url}" alt="">'
            elif mime in ("video/mp4", "video/webm", "video/quicktime"):
                preview = f'<video src="{url}" controls playsinline preload="metadata"></video>'
            else:
                preview = '<div class="i">📄</div>'
            until = time.strftime("%d/%m/%Y", time.localtime(link["expires"] / 1000))
            return self._html(200, name, f'{preview}<h1>{esc}</h1><p>{_fmt_size(size)} · lien valable jusqu\'au {until}</p>'
                              f'<a class="b" href="{url}?telecharger=1" download="{esc}">Télécharger</a>')
        dl = "telecharger=1" in (urllib.parse.urlparse(self.path).query or "")
        safe = name.encode("ascii", "replace").decode().replace('"', "")
        disp = ("attachment" if dl else "inline") + f'; filename="{safe}"; filename*=UTF-8\'\'{urllib.parse.quote(name)}'
        start, end = 0, size - 1
        rng = re.match(r"^bytes=(\d*)-(\d*)$", self.headers.get("Range", ""))
        status = 200
        if rng and size > 0:
            a, b = rng.groups()
            if a:
                start, end = int(a), min(int(b), size - 1) if b else size - 1
            elif b:
                start = max(0, size - int(b))
            if start > end or start >= size:
                self._headers(416, mime, 0, {"Content-Range": f"bytes */{size}"})
                return
            status = 206
        extra = {"Content-Disposition": disp, "Accept-Ranges": "bytes",
                 "Content-Security-Policy": "default-src 'none'; sandbox"}
        if status == 206:
            extra["Content-Range"] = f"bytes {start}-{end}/{size}"
        self._headers(status, mime, end - start + 1, extra)
        if self.command == "HEAD":
            return
        with open(path, "rb") as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                chunk = f.read(min(1 << 16, left))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return
                left -= len(chunk)


if __name__ == "__main__":
    os.makedirs(DATA_DIR, exist_ok=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()

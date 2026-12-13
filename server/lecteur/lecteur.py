"""Lecteur de listes écrites à la main, sur le serveur de la maison (Raspberry).

POST /_lire_liste  (Authorization: Bearer <jeton Matrix>)  corps : {"image": "<jpeg en base64>"}
  -> {"title": "Courses", "items": ["Lait", "Pain", ...]}

Le modèle (libre, gratuit) tourne dans le conteneur « llama » à côté (llama.cpp + Qwen2.5-VL 3B) :
la photo ne quitte pas la maison et n'est gardée nulle part. Une lecture à la fois (le Pi est modeste).
S'il est arrêté, lent ou en panne : l'appli lit la photo sur le téléphone. Python seul, sans dépendance.
"""

import json
import os
import re
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SYNAPSE_URL = os.environ.get("SYNAPSE_URL", "http://synapse:8008").rstrip("/")
LLAMA_URL = os.environ.get("LLAMA_URL", "http://llama:8080").rstrip("/")
PORT = int(os.environ.get("PORT", "8096"))
TIMEOUT = int(os.environ.get("READ_TIMEOUT", "240"))
PER_HOUR = int(os.environ.get("READ_PER_HOUR", "30"))

PROMPT = (
    "Voici la photo d'une liste écrite à la main (liste de courses, choses à faire…), en français. "
    "Recopie chaque élément de la liste, dans l'ordre, un élément par ligne, sans numéro ni tiret. "
    "Corrige seulement l'orthographe évidente, n'invente rien, ignore les éléments barrés et les dessins. "
    "Si un titre est écrit tout en haut, écris-le sur la première ligne précédé de « TITRE: ». "
    "Réponds uniquement avec la liste."
)

_busy = threading.Lock()
_who: dict = {}
_quota: dict = {}


def _user(token: str):
    hit = _who.get(token)
    if hit and hit[1] > time.time():
        return hit[0]
    try:
        req = urllib.request.Request(SYNAPSE_URL + "/_matrix/client/v3/account/whoami",
                                     headers={"Authorization": "Bearer " + token})
        with urllib.request.urlopen(req, timeout=10) as r:
            u = json.loads(r.read()).get("user_id")
    except Exception:
        return None
    if u:
        if len(_who) > 500:
            _who.clear()
        _who[token] = (u, time.time() + 600)
    return u


def parse(text: str):
    """Réponse du modèle -> (titre, éléments) propres."""
    title, items, seen = "", [], set()
    for line in (text or "").splitlines():
        line = line.strip()
        if not line:
            continue
        m = re.match(r"^\**\s*titre\s*:\s*(.+)$", line, re.I)
        if m and not items:
            title = m.group(1).strip(" *")[:80]
            continue
        line = re.sub(r"^\s*([-–—*•·]|\d{1,2}[.)])\s*", "", line).strip(" *")
        if len(re.sub(r"[^\w]", "", line)) < 2 or line.lower() in seen:
            continue
        seen.add(line.lower())
        items.append(line[0].upper() + line[1:])
    return title, items[:200]


def read(image_b64: str):
    body = {
        "messages": [{"role": "user", "content": [
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image_b64}},
            {"type": "text", "text": PROMPT},
        ]}],
        "temperature": 0,
        "max_tokens": 400,
    }
    req = urllib.request.Request(LLAMA_URL + "/v1/chat/completions", data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
        out = json.loads(r.read())
    return parse(out["choices"][0]["message"]["content"])


class Handler(BaseHTTPRequestHandler):
    server_version = "Lecteur"
    sys_version = ""

    def log_message(self, fmt, *args):
        pass

    def _json(self, status, obj):
        b = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        if self.path.rstrip("/") == "/_lire_liste/sante":
            try:
                with urllib.request.urlopen(LLAMA_URL + "/health", timeout=5) as r:
                    ok = r.status == 200
            except Exception:
                ok = False
            return self._json(200, {"ok": True, "modele": ok})
        self._json(404, {"error": "not_found"})

    def do_POST(self):
        if self.path.rstrip("/") != "/_lire_liste":
            return self._json(404, {"error": "not_found"})
        auth = self.headers.get("Authorization", "")
        user = _user(auth[7:].strip()) if auth.startswith("Bearer ") else None
        if not user:
            return self._json(401, {"error": "unauthorized"})
        now = time.time()
        recent = [t for t in _quota.get(user, []) if t > now - 3600]
        if len(recent) >= PER_HOUR:
            return self._json(429, {"error": "quota"})
        _quota[user] = recent + [now]
        n = int(self.headers.get("Content-Length") or 0)
        if n <= 0 or n > 8_000_000:
            return self._json(413, {"error": "too_large"})
        try:
            img = json.loads(self.rfile.read(n)).get("image") or ""
        except ValueError:
            return self._json(400, {"error": "bad_json"})
        if not _busy.acquire(timeout=5):
            return self._json(503, {"error": "busy"})  # une lecture déjà en cours : le téléphone lit
        try:
            t0 = time.time()
            title, items = read(img)
            print(f"lecture : {len(items)} éléments en {time.time() - t0:.0f} s", flush=True)
            return self._json(200, {"title": title, "items": items})
        except Exception as e:
            print("lecture impossible :", type(e).__name__, str(e)[:200], flush=True)
            return self._json(502, {"error": "upstream"})
        finally:
            _busy.release()


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()

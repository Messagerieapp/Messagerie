"""Connexion OAuth pour ajouter la Messagerie à Claude comme « connecteur personnalisé ».

Claude ne voit jamais le mot de passe : la personne le tape sur une page servie par ce serveur.
Le serveur ouvre alors une session Matrix dédiée (« Accès IA (Claude) », visible et révocable dans
l'appli : Réglages > Connexion IA) et donne à Claude un jeton opaque qui ne sert qu'ici.

Rien de personnel dans ce fichier : l'adresse publique et la liste des comptes autorisés viennent
de l'environnement (MCP_PUBLIC_URL, MCP_ALLOWED_USERS).
"""

from __future__ import annotations

import base64
import hashlib
import html
import json
import os
import secrets
import threading
import time
from urllib.parse import urlencode, urlparse

import httpx

SYNAPSE = os.environ.get("SYNAPSE_URL", "http://synapse:8008").rstrip("/")
DATA_FILE = os.environ.get("MCP_DATA", "/data/oauth.json")
ALLOWED = {u.strip() for u in os.environ.get("MCP_ALLOWED_USERS", "").split(",") if u.strip()}
DEVICE_NAME = "Accès IA (Claude)"
ACCESS_TTL = 24 * 3600
REFRESH_TTL = 365 * 24 * 3600
CODE_TTL = 300
MAX_CLIENTS = 200

_lock = threading.Lock()
_codes: dict[str, dict] = {}
_fails: dict[str, list[float]] = {}


def public_url(scope: dict) -> str:
    env = os.environ.get("MCP_PUBLIC_URL", "").rstrip("/")
    if env:
        return env
    headers = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
    proto = headers.get("x-forwarded-proto", "https")
    host = headers.get("x-forwarded-host") or headers.get("host", "localhost")
    return f"{proto}://{host}"


# ------------------------------------------------------------------ stockage (fichier JSON, droits 600)


def _load() -> dict:
    try:
        with open(DATA_FILE, encoding="utf-8") as f:
            d = json.load(f)
    except (OSError, ValueError):
        d = {}
    for k in ("clients", "grants", "access", "refresh"):
        d.setdefault(k, {})
    return d


def _save(d: dict) -> None:
    now = time.time()
    d["access"] = {k: v for k, v in d["access"].items() if v["exp"] > now}
    d["refresh"] = {k: v for k, v in d["refresh"].items() if v["exp"] > now}
    live = {v["grant"] for v in d["refresh"].values()} | {v["grant"] for v in d["access"].values()}
    d["grants"] = {k: v for k, v in d["grants"].items() if k in live or now - v.get("created", 0) < 600}
    if len(d["clients"]) > MAX_CLIENTS:
        keep = sorted(d["clients"].items(), key=lambda kv: -kv[1].get("created", 0))[:MAX_CLIENTS]
        d["clients"] = dict(keep)
    os.makedirs(os.path.dirname(DATA_FILE) or ".", exist_ok=True)
    tmp = DATA_FILE + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(d, f)
    os.replace(tmp, DATA_FILE)


def _h(tok: str) -> str:
    return hashlib.sha256(tok.encode()).hexdigest()


def matrix_token_for(bearer: str) -> str | None:
    """Jeton Claude -> jeton Matrix (None si inconnu ou expiré)."""
    with _lock:
        d = _load()
        a = d["access"].get(_h(bearer))
        if not a or a["exp"] < time.time():
            return None
        g = d["grants"].get(a["grant"])
        return g["matrix"] if g else None


def _issue(d: dict, grant: str, client_id: str) -> dict:
    now = time.time()
    access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(48)
    d["access"][_h(access)] = {"grant": grant, "client": client_id, "exp": now + ACCESS_TTL}
    d["refresh"][_h(refresh)] = {"grant": grant, "client": client_id, "exp": now + REFRESH_TTL}
    return {"access_token": access, "token_type": "Bearer", "expires_in": ACCESS_TTL,
            "refresh_token": refresh, "scope": "messagerie"}


# ------------------------------------------------------------------ petites aides HTTP


async def _send(send, status: int, body: bytes, ctype: str = "application/json", extra: list | None = None) -> None:
    headers = [(b"content-type", ctype.encode()), (b"cache-control", b"no-store"),
               (b"access-control-allow-origin", b"*"),
               (b"access-control-allow-headers", b"authorization, content-type, mcp-protocol-version")]
    headers += extra or []
    await send({"type": "http.response.start", "status": status, "headers": headers})
    await send({"type": "http.response.body", "body": body})


async def _json(send, status: int, obj: dict, extra: list | None = None) -> None:
    await _send(send, status, json.dumps(obj).encode(), "application/json", extra)


async def _read_body(receive) -> bytes:
    body, more = b"", True
    while more:
        msg = await receive()
        body += msg.get("body", b"")
        more = msg.get("more_body", False)
        if len(body) > 64_000:
            break
    return body


def _form(body: bytes, ctype: str) -> dict:
    if "json" in ctype:
        try:
            return {k: str(v) if not isinstance(v, list) else v for k, v in json.loads(body or b"{}").items()}
        except ValueError:
            return {}
    from urllib.parse import parse_qsl
    return dict(parse_qsl(body.decode("utf-8", "replace")))


def _client_ip(scope: dict) -> str:
    headers = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
    fwd = headers.get("x-forwarded-for", "")
    return fwd.split(",")[0].strip() if fwd else (scope.get("client") or ("?",))[0]


def www_authenticate(base: str, error: bool = False) -> list:
    v = f'Bearer resource_metadata="{base}/.well-known/oauth-protected-resource/mcp"'
    if error:
        v += ', error="invalid_token"'
    return [(b"www-authenticate", v.encode())]


# ------------------------------------------------------------------ page de connexion


_PAGE = """<!doctype html><html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Connecter Claude à Messagerie</title>
<style>
:root{{--bg:#f2f2f7;--card:#fff;--txt:#1c1c1e;--sub:#6e6e73;--acc:#007aff;--err:#ff3b30;--line:#d1d1d6}}
@media (prefers-color-scheme:dark){{:root{{--bg:#000;--card:#1c1c1e;--txt:#f2f2f7;--sub:#98989d;--acc:#0a84ff;--line:#38383a}}}}
*{{box-sizing:border-box}}body{{margin:0;background:var(--bg);color:var(--txt);font:17px -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;
display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}}
.card{{background:var(--card);border-radius:20px;padding:28px 24px;max-width:400px;width:100%;box-shadow:0 8px 30px rgba(0,0,0,.08)}}
.logo{{width:56px;height:56px;border-radius:14px;background:linear-gradient(135deg,#34c759,#007aff);display:flex;align-items:center;justify-content:center;color:#fff;font-size:28px;margin:0 auto 14px}}
h1{{font-size:22px;text-align:center;margin:0 0 6px}}p{{color:var(--sub);text-align:center;margin:0 0 20px;font-size:15px;line-height:1.4}}
label{{display:block;font-size:13px;color:var(--sub);margin:12px 4px 6px}}
input{{width:100%;padding:13px 14px;border:1px solid var(--line);border-radius:12px;font-size:17px;background:transparent;color:var(--txt)}}
input:focus{{outline:none;border-color:var(--acc)}}
button{{width:100%;margin-top:20px;padding:14px;border:0;border-radius:12px;background:var(--acc);color:#fff;font-size:17px;font-weight:600;cursor:pointer}}
.err{{color:var(--err);text-align:center;font-size:15px;margin:14px 0 0}}
ul{{color:var(--sub);font-size:14px;padding-left:20px;margin:18px 0 0;line-height:1.5}}
</style></head><body><form class="card" method="post" action="authorize">
<div class="logo">💬</div><h1>Connecter Claude</h1>
<p>Claude pourra lire, chercher et résumer tes messages et e-mails. Il n'enverra <b>rien</b> sans ton « oui ».</p>
{hidden}
<label for="u">Identifiant Messagerie</label><input id="u" name="username" autocomplete="username" value="{user}" required autofocus>
<label for="p">Mot de passe</label><input id="p" name="password" type="password" autocomplete="current-password" required>
{error}<button type="submit">Autoriser</button>
<ul><li>Ton mot de passe reste ici : Claude ne le voit jamais.</li>
<li>Pour couper l'accès : appli Messagerie, Réglages, Connexion IA.</li></ul>
</form></body></html>"""


def _page(params: dict, user: str = "", error: str = "") -> bytes:
    keep = ("client_id", "redirect_uri", "state", "code_challenge", "code_challenge_method", "scope", "resource")
    hidden = "".join(f'<input type="hidden" name="{k}" value="{html.escape(params.get(k, ""))}">' for k in keep)
    err = f'<div class="err">{html.escape(error)}</div>' if error else ""
    return _PAGE.format(hidden=hidden, user=html.escape(user), error=err).encode()


def _too_many(ip: str) -> bool:
    now = time.time()
    _fails[ip] = [t for t in _fails.get(ip, []) if now - t < 900]
    return len(_fails[ip]) >= 5


async def _matrix_login(username: str, password: str) -> tuple[str, str, str] | None:
    user = username.strip()
    ident = {"type": "m.id.user", "user": user.split(":")[0].lstrip("@") if user.startswith("@") else user}
    async with httpx.AsyncClient(timeout=30) as c:
        r = await c.post(SYNAPSE + "/_matrix/client/v3/login", json={
            "type": "m.login.password", "identifier": ident, "password": password,
            "initial_device_display_name": DEVICE_NAME})
    if r.status_code != 200:
        return None
    j = r.json()
    return j["user_id"], j["access_token"], j.get("device_id", "")


async def _matrix_logout(token: str) -> None:
    try:
        async with httpx.AsyncClient(timeout=15) as c:
            await c.post(SYNAPSE + "/_matrix/client/v3/logout", headers={"Authorization": f"Bearer {token}"}, json={})
    except httpx.HTTPError:
        pass


# ------------------------------------------------------------------ point d'entrée ASGI


def _redirect_ok(uri: str) -> bool:
    try:
        u = urlparse(uri)
    except ValueError:
        return False
    if u.fragment:
        return False
    if u.scheme == "https":
        return True
    return u.scheme == "http" and u.hostname in ("localhost", "127.0.0.1", "::1")


async def handle(scope, receive, send) -> bool:
    """Gère les adresses OAuth. Renvoie False si l'adresse n'est pas pour nous."""
    path = scope["path"].rstrip("/") or "/"
    method = scope.get("method", "GET")
    base = public_url(scope)

    if method == "OPTIONS" and (path.startswith("/.well-known/oauth") or path.startswith("/mcp-auth")):
        await _send(send, 204, b"", extra=[(b"access-control-allow-methods", b"GET, POST, OPTIONS")])
        return True

    if path.startswith("/.well-known/oauth-protected-resource"):
        await _json(send, 200, {"resource": base + "/mcp", "authorization_servers": [base],
                                "bearer_methods_supported": ["header"], "resource_name": "Messagerie",
                                "scopes_supported": ["messagerie"]})
        return True

    if path.startswith("/.well-known/oauth-authorization-server") or path.startswith("/.well-known/openid-configuration/mcp-auth"):
        await _json(send, 200, {
            "issuer": base,
            "authorization_endpoint": base + "/mcp-auth/authorize",
            "token_endpoint": base + "/mcp-auth/token",
            "registration_endpoint": base + "/mcp-auth/register",
            "revocation_endpoint": base + "/mcp-auth/revoke",
            "response_types_supported": ["code"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "code_challenge_methods_supported": ["S256"],
            "token_endpoint_auth_methods_supported": ["none", "client_secret_post", "client_secret_basic"],
            "scopes_supported": ["messagerie"],
        })
        return True

    if not path.startswith("/mcp-auth/"):
        return False
    hdrs = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
    ctype = hdrs.get("content-type", "")

    # --- enregistrement dynamique du client (Claude le fait tout seul)
    if path == "/mcp-auth/register" and method == "POST":
        req = _form(await _read_body(receive), "json")
        uris = req.get("redirect_uris") or []
        if not isinstance(uris, list) or not uris or not all(isinstance(u, str) and _redirect_ok(u) for u in uris):
            await _json(send, 400, {"error": "invalid_redirect_uri"})
            return True
        method_ = req.get("token_endpoint_auth_method") or "none"
        if method_ not in ("none", "client_secret_post", "client_secret_basic"):
            method_ = "none"
        cid = "mcp-" + secrets.token_urlsafe(16)
        rec = {"redirect_uris": uris, "name": str(req.get("client_name", ""))[:80], "created": time.time(),
               "auth": method_}
        out = {"client_id": cid, "client_id_issued_at": int(time.time()), "redirect_uris": uris,
               "token_endpoint_auth_method": method_, "grant_types": ["authorization_code", "refresh_token"],
               "response_types": ["code"], "client_name": rec["name"]}
        if method_ != "none":
            secret = secrets.token_urlsafe(32)
            rec["secret"] = _h(secret)
            out["client_secret"] = secret
            out["client_secret_expires_at"] = 0
        with _lock:
            d = _load()
            d["clients"][cid] = rec
            _save(d)
        await _json(send, 201, out)
        return True

    # --- page « Autoriser »
    if path == "/mcp-auth/authorize":
        if method == "POST":
            params = _form(await _read_body(receive), ctype)
        else:
            from urllib.parse import parse_qsl
            params = dict(parse_qsl(scope.get("query_string", b"").decode()))
        with _lock:
            client = _load()["clients"].get(params.get("client_id", ""))
        ruri = params.get("redirect_uri", "")
        if not client or (ruri and ruri not in client["redirect_uris"]):
            await _send(send, 400, "Lien de connexion invalide. Recommence depuis Claude.".encode(), "text/plain; charset=utf-8")
            return True
        ruri = ruri or client["redirect_uris"][0]
        params["redirect_uri"] = ruri
        if params.get("code_challenge_method", "S256") != "S256" or not params.get("code_challenge"):
            q = urlencode({"error": "invalid_request", "error_description": "PKCE S256 requis",
                           "state": params.get("state", "")})
            await _send(send, 302, b"", extra=[(b"location", f"{ruri}{'&' if '?' in ruri else '?'}{q}".encode())])
            return True
        if method != "POST":
            await _send(send, 200, _page(params), "text/html; charset=utf-8")
            return True
        ip = _client_ip(scope)
        if _too_many(ip):
            await _send(send, 429, _page(params, params.get("username", ""),
                                         "Trop d'essais. Réessaie dans 15 minutes."), "text/html; charset=utf-8")
            return True
        res = await _matrix_login(params.get("username", ""), params.get("password", ""))
        if not res:
            _fails.setdefault(ip, []).append(time.time())
            await _send(send, 200, _page(params, params.get("username", ""),
                                         "Identifiant ou mot de passe incorrect."), "text/html; charset=utf-8")
            return True
        mxid, mtoken, device = res
        if ALLOWED and mxid not in ALLOWED:
            await _matrix_logout(mtoken)
            await _send(send, 403, _page(params, params.get("username", ""),
                                         "Ce compte n'est pas autorisé à se connecter à Claude."), "text/html; charset=utf-8")
            return True
        _fails.pop(ip, None)
        grant = secrets.token_urlsafe(16)
        with _lock:
            d = _load()
            d["grants"][grant] = {"user": mxid, "matrix": mtoken, "device": device, "created": time.time(),
                                  "client": params["client_id"]}
            _save(d)
        code = secrets.token_urlsafe(32)
        _codes[code] = {"grant": grant, "client": params["client_id"], "redirect_uri": ruri,
                        "challenge": params["code_challenge"], "exp": time.time() + CODE_TTL}
        q = urlencode({"code": code, "state": params.get("state", "")})
        await _send(send, 302, b"", extra=[(b"location", f"{ruri}{'&' if '?' in ruri else '?'}{q}".encode())])
        return True

    # --- échange code / renouvellement
    if path == "/mcp-auth/token" and method == "POST":
        f = _form(await _read_body(receive), ctype)
        cid, csecret = f.get("client_id", ""), f.get("client_secret", "")
        auth = hdrs.get("authorization", "")
        if auth.lower().startswith("basic "):
            try:
                from urllib.parse import unquote
                cid_b, _, sec_b = base64.b64decode(auth[6:]).decode().partition(":")
                cid, csecret = unquote(cid_b), unquote(sec_b)
            except (ValueError, UnicodeDecodeError):
                pass
        with _lock:
            d = _load()
            client = d["clients"].get(cid)
            if not client or (client.get("secret") and not secrets.compare_digest(client["secret"], _h(csecret))):
                await _json(send, 401, {"error": "invalid_client"})
                return True
            gt = f.get("grant_type")
            if gt == "authorization_code":
                c = _codes.pop(f.get("code", ""), None)
                verifier = f.get("code_verifier", "")
                calc = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
                if (not c or c["exp"] < time.time() or c["client"] != cid
                        or (f.get("redirect_uri") and f["redirect_uri"] != c["redirect_uri"])
                        or not secrets.compare_digest(calc, c["challenge"])):
                    await _json(send, 400, {"error": "invalid_grant"})
                    return True
                out = _issue(d, c["grant"], cid)
            elif gt == "refresh_token":
                r = d["refresh"].pop(_h(f.get("refresh_token", "")), None)
                if not r or r["exp"] < time.time() or r["client"] != cid or r["grant"] not in d["grants"]:
                    await _json(send, 400, {"error": "invalid_grant"})
                    return True
                out = _issue(d, r["grant"], cid)
            else:
                await _json(send, 400, {"error": "unsupported_grant_type"})
                return True
            _save(d)
        await _json(send, 200, out)
        return True

    # --- révocation (déconnexion depuis Claude)
    if path == "/mcp-auth/revoke" and method == "POST":
        f = _form(await _read_body(receive), ctype)
        tok = _h(f.get("token", ""))
        mtoken = None
        with _lock:
            d = _load()
            rec = d["access"].pop(tok, None) or d["refresh"].pop(tok, None)
            if rec:
                g = d["grants"].pop(rec["grant"], None)
                mtoken = g and g["matrix"]
                d["access"] = {k: v for k, v in d["access"].items() if v["grant"] != rec["grant"]}
                d["refresh"] = {k: v for k, v in d["refresh"].items() if v["grant"] != rec["grant"]}
                _save(d)
        if mtoken:
            await _matrix_logout(mtoken)
        await _send(send, 200, b"{}")
        return True

    await _send(send, 404, b"{}")
    return True

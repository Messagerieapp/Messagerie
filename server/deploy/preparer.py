#!/usr/bin/env python3
"""Prépare le déployeur une fois, sur le serveur (Python 3, sans module à installer).

  python3 preparer.py <dossier de la messagerie> <dossier du déployeur> <propriétaire/dépôt> <utilisateur à prévenir>

Crée le compte « Messagerie » (s'il n'existe pas), son salon avec l'utilisateur à prévenir,
y fait entrer l'utilisateur, et écrit le fichier .env du déployeur (droits 600).
Idempotent : relancé, il réutilise le compte et le salon existants.
"""
import hashlib
import hmac
import json
import re
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

base, deploy_dir, repo, target = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3], sys.argv[4]
env_file = deploy_dir / ".env"
server_name = target.split(":", 1)[1]
bot = f"@messagerie:{server_name}"


def read_env(p: Path) -> dict:
    out = {}
    if p.exists():
        for line in p.read_text().splitlines():
            if "=" in line and not line.startswith("#"):
                k, v = line.split("=", 1)
                out[k.strip()] = v.strip()
    return out


main_env = read_env(base / ".env")
domain = main_env.get("DOMAIN") or sys.exit("DOMAIN absent du .env de la messagerie")
hs = f"https://{domain}"
hs_yaml = (base / "synapse" / "homeserver.yaml").read_text()
m = re.search(r"^registration_shared_secret:\s*['\"]?([^'\"\n]+)", hs_yaml, re.M)
shared = m.group(1).strip() if m else ""
dp = (base / "synapse" / "doublepuppet-registration.yaml").read_text()
as_token = re.search(r"^as_token:\s*['\"]?([^'\"\n]+)", dp, re.M).group(1).strip()


def call(method, path, body=None, token=None, as_user=None):
    url = hs + path
    if as_user:
        url += ("&" if "?" in url else "?") + "user_id=" + urllib.parse.quote(as_user)
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json", **({"Authorization": f"Bearer {token}"} if token else {})})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


old = read_env(env_file)
token = old.get("BOT_TOKEN", "")
if token and call("GET", "/_matrix/client/v3/account/whoami", token=token)[0] != 200:
    token = ""

if not token:
    password = secrets.token_urlsafe(32)
    exists = call("GET", f"/_synapse/admin/v2/users/{urllib.parse.quote(bot)}", token=as_token, as_user=target)[0] == 200
    if exists or not shared:
        # compte déjà là (ou pas de secret d'inscription) : on (re)définit son mot de passe en administrateur
        s, r = call("PUT", f"/_synapse/admin/v2/users/{urllib.parse.quote(bot)}",
                    {"password": password, "displayname": "Messagerie", "admin": False}, token=as_token, as_user=target)
        if s not in (200, 201):
            sys.exit(f"création du compte impossible : {s} {r}")
    else:
        nonce = call("GET", "/_synapse/admin/v1/register")[1]["nonce"]
        mac = hmac.new(shared.encode(), b"\x00".join([nonce.encode(), b"messagerie", password.encode(), b"notadmin"]),
                       hashlib.sha1).hexdigest()
        s, r = call("POST", "/_synapse/admin/v1/register", {"nonce": nonce, "username": "messagerie",
                    "password": password, "displayname": "Messagerie", "admin": False, "mac": mac})
        if s != 200:
            sys.exit(f"inscription impossible : {s} {r}")
    s, r = call("POST", "/_matrix/client/v3/login", {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": bot},
                "password": password, "initial_device_display_name": "Annonces des nouvelles versions"})
    if s != 200:
        sys.exit(f"connexion du compte impossible : {s} {r}")
    token = r["access_token"]
    call("PUT", f"/_matrix/client/v3/profile/{urllib.parse.quote(bot)}/displayname", {"displayname": "Messagerie"}, token=token)

room = old.get("NOTIFY_ROOM", "")
if room and call("GET", f"/_matrix/client/v3/rooms/{urllib.parse.quote(room)}/joined_members", token=token)[0] != 200:
    room = ""
if not room:
    s, r = call("POST", "/_matrix/client/v3/createRoom", {"preset": "trusted_private_chat", "is_direct": True,
                "name": "Messagerie", "topic": "Nouvelles versions de l'appli", "invite": [target]}, token=token)
    if s != 200:
        sys.exit(f"salon impossible : {s} {r}")
    room = r["room_id"]

# l'utilisateur entre dans le salon et le voit comme une conversation directe
call("POST", f"/_matrix/client/v3/join/{urllib.parse.quote(room)}", {}, token=as_token, as_user=target)
q = urllib.parse.quote(target)
s, direct = call("GET", f"/_matrix/client/v3/user/{q}/account_data/m.direct", token=as_token, as_user=target)
direct = direct if s == 200 and isinstance(direct, dict) else {}
if room not in direct.get(bot, []):
    direct.setdefault(bot, []).append(room)
    call("PUT", f"/_matrix/client/v3/user/{q}/account_data/m.direct", direct, token=as_token, as_user=target)

deploy_dir.mkdir(parents=True, exist_ok=True)
env_file.write_text("\n".join([f"ALLOWED_REPO={repo}", f"PUBLIC_URL={hs}", f"BOT_TOKEN={token}", f"NOTIFY_ROOM={room}", ""]))
env_file.chmod(0o600)
print("OK : compte", bot, "salon", room, "→", env_file)

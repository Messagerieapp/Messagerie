"""Serveur MCP de la Messagerie : donne à une IA (Claude, ChatGPT...) un accès à tes conversations unifiées.

Adresse : https://<serveur>/mcp/<jeton>
Le jeton est un accès Matrix dédié créé depuis l'appli (Réglages > Connexion IA) et révocable à tout moment.
Le serveur ne stocke rien : il relaie les demandes de l'IA vers Synapse avec ce jeton.
"""

from __future__ import annotations

import contextvars
import json
import os
import re
import time
import unicodedata
import uuid
from typing import Any

import httpx
import uvicorn
from mcp.server.fastmcp import FastMCP
from mcp.server.transport_security import TransportSecuritySettings

SYNAPSE = os.environ.get("SYNAPSE_URL", "http://synapse:8008").rstrip("/")
CONTACTS_TYPE = "fr.louis.messagerie.contacts"
BOTS = {"@whatsappbot", "@gmessagesbot", "@metabot", "@instagrambot", "@facebookbot"}

_token: contextvars.ContextVar[str] = contextvars.ContextVar("token", default="")
_cache: dict[str, tuple[float, dict]] = {}
_pending: dict[str, dict] = {}  # envois en attente de confirmation

mcp = FastMCP(
    "Messagerie",
    instructions=(
        "Accès aux conversations WhatsApp, Messenger, Instagram et SMS de l'utilisateur, regroupées par personne. "
        "Réponds en français. N'envoie jamais un message sans l'accord explicite de l'utilisateur : "
        "prepare_message montre d'abord le message, puis confirm_send l'envoie seulement après son « oui »."
    ),
    stateless_http=True,
    json_response=True,
    streamable_http_path="/mcp",
    transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False),
)


# ---------------------------------------------------------------- Matrix


async def _api(method: str, path: str, **kw: Any) -> dict:
    async with httpx.AsyncClient(timeout=60) as c:
        r = await c.request(method, SYNAPSE + path, headers={"Authorization": f"Bearer {_token.get()}"}, **kw)
    if r.status_code == 401:
        raise RuntimeError("Accès IA révoqué ou invalide : recrée un accès dans l'appli (Réglages > Connexion IA).")
    r.raise_for_status()
    return r.json() if r.content else {}


async def _state() -> dict:
    """Instantané des salons (mis en cache 30 s)."""
    tok = _token.get()
    hit = _cache.get(tok)
    if hit and time.time() - hit[0] < 30:
        return hit[1]
    flt = json.dumps({
        "room": {"timeline": {"limit": 5}, "state": {"lazy_load_members": True}, "ephemeral": {"not_types": ["*"]}},
        "presence": {"not_types": ["*"]},
    })
    data = await _api("GET", "/_matrix/client/v3/sync", params={"filter": flt, "timeout": "0"})
    me = (await _api("GET", "/_matrix/client/v3/account/whoami"))["user_id"]
    contacts_data: dict = {}
    for ev in data.get("account_data", {}).get("events", []):
        if ev.get("type") == CONTACTS_TYPE:
            contacts_data = ev.get("content", {})
    rooms = {}
    for rid, r in data.get("rooms", {}).get("join", {}).items():
        info = {"id": rid, "names": {}, "heroes": r.get("summary", {}).get("m.heroes", []),
                "joined": r.get("summary", {}).get("m.joined_member_count", 0), "name": None, "protocol": None,
                "members": set(), "last": [], "unread": r.get("unread_notifications", {}).get("notification_count", 0)}
        for ev in r.get("state", {}).get("events", []) + r.get("timeline", {}).get("events", []):
            _apply_state(info, ev)
        info["last"] = [e for e in r.get("timeline", {}).get("events", []) if e.get("type") == "m.room.message"]
        rooms[rid] = info
    st = {"me": me, "rooms": rooms, "data": contacts_data}
    _cache[tok] = (time.time(), st)
    return st


def _apply_state(info: dict, ev: dict) -> None:
    c = ev.get("content") or {}
    t = ev.get("type")
    if t == "m.room.member" and ev.get("state_key"):
        info["members"].add(ev["state_key"])
        if c.get("displayname"):
            info["names"][ev["state_key"]] = c["displayname"]
    elif t == "m.room.name" and c.get("name"):
        info["name"] = c["name"]
    elif t in ("m.bridge", "uk.half-shot.bridge") and isinstance(c.get("protocol"), dict):
        info["protocol"] = c["protocol"].get("id")


# ------------------------------------------------- Regroupement (même logique que l'appli)


def _network(info: dict) -> str | None:
    p = (info["protocol"] or "").lower()
    for key, label in (("whatsapp", "WhatsApp"), ("gmessages", "SMS"), ("instagram", "Instagram"),
                       ("facebook", "Messenger"), ("messenger", "Messenger"), ("meta", "Messenger")):
        if key in p:
            return label
    locs = [u.split(":")[0] for u in set(info["heroes"]) | info["members"]]
    for prefix, label in (("@whatsapp_", "WhatsApp"), ("@gmessages_", "SMS"), ("@instagram_", "Instagram"),
                          ("@meta_", "Messenger"), ("@facebook_", "Messenger")):
        if any(l.startswith(prefix) for l in locs):
            return label
    if any(l in BOTS for l in locs):
        return None
    return "Matrix"


def _clean(n: str) -> str:
    return re.sub(r"\s*\((WA|WhatsApp|SMS|Messenger|Facebook|Instagram)\)\s*$", "", n, flags=re.I).strip()


def _others(info: dict, me: str) -> list[str]:
    ids = info["heroes"] or list(info["members"])
    return [u for u in ids if u != me and u.split(":")[0] not in BOTS]


def _room_name(info: dict, me: str) -> str:
    if info["name"]:
        return _clean(info["name"])
    others = _others(info, me)
    if others:
        return _clean(", ".join(info["names"].get(u, u.split(":")[0][1:]) for u in others))
    return "Conversation"


def _normalize(s: str) -> str:
    s = unicodedata.normalize("NFKD", s.lower())
    s = "".join(ch for ch in s if not unicodedata.combining(ch)).replace("œ", "oe").replace("æ", "ae")
    return re.sub(r"[^a-z0-9]+", " ", s).strip()


def _phone_key(s: str) -> str | None:
    d = re.sub(r"[\s.\-()]", "", s)
    if not re.fullmatch(r"\+?\d{8,15}", d):
        return None
    return "tel:" + d.replace("+", "")[-9:]


def _key(info: dict, me: str, links: dict) -> str:
    if info["id"] in links:
        return links[info["id"]]
    if len(_others(info, me)) > 1 or info["joined"] > 3:
        return "room:" + info["id"]
    name = _room_name(info, me)
    return _phone_key(name) or ("name:" + _normalize(name) if _normalize(name) else "room:" + info["id"])


def _contacts(st: dict) -> list[dict]:
    me, data = st["me"], st["data"]
    links, names = data.get("links", {}), data.get("names", {})
    hidden = set(data.get("blocked", {})) | set(data.get("trash", {}))
    out: dict[str, dict] = {}
    for info in st["rooms"].values():
        net = _network(info)
        if not net:
            continue
        k = _key(info, me, links)
        if k in hidden:
            continue
        c = out.setdefault(k, {"key": k, "rooms": [], "names": []})
        c["rooms"].append((info, net))
        c["names"].append(_room_name(info, me))
    for c in out.values():
        real = [n for n in c["names"] if not _phone_key(n)] or c["names"]
        c["name"] = names.get(c["key"]) or sorted(real, key=lambda n: (not any(ord(ch) > 127 for ch in n), -len(n)))[0]
        c["last_ts"] = max((e.get("origin_server_ts", 0) for info, _ in c["rooms"] for e in info["last"]), default=0)
    return sorted(out.values(), key=lambda c: -c["last_ts"])


def _find(st: dict, contact: str) -> dict:
    q = _normalize(contact)
    cs = _contacts(st)
    for c in cs:
        if _normalize(c["name"]) == q:
            return c
    matches = [c for c in cs if q and q in _normalize(c["name"])]
    if not matches:
        raise ValueError(f"Aucun contact ne correspond à « {contact} ». Utilise list_conversations pour voir les noms.")
    return matches[0]


def _fmt_time(ts: int) -> str:
    return time.strftime("%d/%m %H:%M", time.localtime(ts / 1000))


def _body(ev: dict) -> str:
    c = ev.get("content") or {}
    return {"m.image": "[photo]", "m.audio": "[message vocal]", "m.video": "[vidéo]", "m.file": "[fichier]"}.get(
        c.get("msgtype"), c.get("body", ""))


# ---------------------------------------------------------------- Outils MCP


@mcp.tool()
async def list_conversations(limit: int = 30) -> str:
    """Liste les conversations les plus récentes (une par personne, tous réseaux regroupés), avec le dernier message
    et le nombre de messages non lus."""
    st = await _state()
    lines = []
    for c in _contacts(st)[: max(1, min(limit, 100))]:
        nets = ", ".join(sorted({n for _, n in c["rooms"]}))
        last = max((e for info, _ in c["rooms"] for e in info["last"]), key=lambda e: e.get("origin_server_ts", 0), default=None)
        unread = sum(info["unread"] for info, _ in c["rooms"])
        preview = ""
        if last:
            who = "moi" if last["sender"] == st["me"] else c["name"]
            preview = f" — {who} ({_fmt_time(last['origin_server_ts'])}) : {_body(last)[:120]}"
        lines.append(f"• {c['name']} [{nets}]{f' ({unread} non lus)' if unread else ''}{preview}")
    return "\n".join(lines) or "Aucune conversation."


@mcp.tool()
async def read_conversation(contact: str, limit: int = 40) -> str:
    """Lit les derniers messages échangés avec une personne (tous réseaux mélangés, du plus ancien au plus récent).
    `contact` est le nom affiché dans list_conversations."""
    st = await _state()
    c = _find(st, contact)
    events = []
    for info, net in c["rooms"]:
        res = await _api("GET", f"/_matrix/client/v3/rooms/{info['id']}/messages",
                         params={"dir": "b", "limit": str(min(limit, 100)),
                                 "filter": json.dumps({"types": ["m.room.message"], "lazy_load_members": True})})
        for ev in res.get("state", []):
            _apply_state(info, ev)
        for ev in res.get("chunk", []):
            events.append((ev, net, info))
    events.sort(key=lambda x: x[0].get("origin_server_ts", 0))
    out = [f"Conversation avec {c['name']} :"]
    for ev, net, info in events[-limit:]:
        who = "Moi" if ev["sender"] == st["me"] else _clean(info["names"].get(ev["sender"], c["name"]))
        out.append(f"[{_fmt_time(ev['origin_server_ts'])} · {net}] {who} : {_body(ev)}")
    return "\n".join(out)


@mcp.tool()
async def search_messages(query: str) -> str:
    """Cherche un mot ou une phrase dans tous les messages, tous réseaux confondus."""
    st = await _state()
    res = await _api("POST", "/_matrix/client/v3/search", json={
        "search_categories": {"room_events": {"search_term": query, "order_by": "recent", "filter": {"limit": 30}}}})
    by_room = {}
    for c in _contacts(st):
        for info, net in c["rooms"]:
            by_room[info["id"]] = (c["name"], net)
    out = []
    for r in res.get("search_categories", {}).get("room_events", {}).get("results", []):
        ev = r.get("result", {})
        name, net = by_room.get(ev.get("room_id"), ("?", "?"))
        who = "Moi" if ev.get("sender") == st["me"] else name
        out.append(f"[{_fmt_time(ev.get('origin_server_ts', 0))} · {net}] {name} — {who} : {_body(ev)[:200]}")
    return "\n".join(out) or f"Aucun message ne contient « {query} »."


@mcp.tool()
async def prepare_message(contact: str, text: str, network: str | None = None) -> str:
    """Prépare un message à envoyer (ne l'envoie PAS). Montre le résultat à l'utilisateur et demande-lui de confirmer.
    `network` : WhatsApp, Messenger, Instagram ou SMS (par défaut, le dernier réseau utilisé par la personne)."""
    st = await _state()
    c = _find(st, contact)
    rooms = c["rooms"]
    if network:
        rooms = [x for x in rooms if x[1].lower() == network.lower()] or rooms
    else:
        rooms = sorted(rooms, key=lambda x: -max((e.get("origin_server_ts", 0) for e in x[0]["last"] if e["sender"] != st["me"]), default=0))
    info, net = rooms[0]
    code = uuid.uuid4().hex[:6]
    _pending[code] = {"room": info["id"], "text": text, "to": c["name"], "net": net, "ts": time.time(), "tok": _token.get()}
    return (f"Message prêt (pas encore envoyé) :\nÀ : {c['name']} via {net}\nTexte : {text}\n\n"
            f"Demande à l'utilisateur s'il confirme. S'il dit oui, appelle confirm_send avec le code {code}.")


@mcp.tool()
async def confirm_send(code: str) -> str:
    """Envoie un message préparé avec prepare_message, UNIQUEMENT après le « oui » explicite de l'utilisateur."""
    p = _pending.pop(code, None)
    if not p or p["tok"] != _token.get() or time.time() - p["ts"] > 900:
        return "Code inconnu ou expiré : prépare à nouveau le message."
    await _api("PUT", f"/_matrix/client/v3/rooms/{p['room']}/send/m.room.message/{uuid.uuid4().hex}",
               json={"msgtype": "m.text", "body": p["text"]})
    _cache.pop(_token.get(), None)
    return f"Envoyé à {p['to']} via {p['net']}."


# ---------------------------------------------------------------- Application HTTP


def build_app():
    inner = mcp.streamable_http_app()

    async def app(scope, receive, send):
        # /mcp/<jeton>[/...]  ->  /mcp, le jeton est gardé pour les appels au serveur Matrix
        if scope["type"] == "http":
            m = re.match(r"^/mcp/([A-Za-z0-9_\-.~]+)/?$", scope["path"])
            if not m:
                body = b"Adresse MCP invalide. Cree un acces dans l'appli Messagerie (Reglages > Connexion IA)."
                await send({"type": "http.response.start", "status": 404, "headers": [(b"content-type", b"text/plain")]})
                await send({"type": "http.response.body", "body": body})
                return
            _token.set(m.group(1))
            scope = dict(scope, path="/mcp", raw_path=b"/mcp")
        await inner(scope, receive, send)

    return app


if __name__ == "__main__":
    uvicorn.run(build_app(), host="0.0.0.0", port=int(os.environ.get("PORT", "8090")), proxy_headers=True)

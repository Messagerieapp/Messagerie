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
_refs: dict[str, dict[int, tuple[str, str, str]]] = {}  # jeton -> n° de message -> (salon, événement, texte)

mcp = FastMCP(
    "Messagerie",
    instructions=(
        "Accès aux conversations WhatsApp, Messenger, Instagram et SMS de l'utilisateur, regroupées par personne. "
        "Tu vois ce que l'utilisateur voit et tu peux faire ce qu'il fait dans l'appli : lire, chercher, résumer, "
        "répondre, réagir, ranger (favoris, corbeille, blocage, regroupement). Réponds en français. "
        "Tout ce qui part vers quelqu'un (message, réponse, réaction) ou qui est irréversible passe par prepare_* "
        "puis confirm_send, seulement après le « oui » explicite de l'utilisateur."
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
        if info.get("cloud"):
            continue  # salon du Cloud (fichiers, listes) : pas une conversation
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
    elif t == "m.room.create" and c.get("type") == "fr.louis.messagerie.cloud":
        info["cloud"] = True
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


def _contacts(st: dict, hidden_too: bool = False) -> list[dict]:
    me, data = st["me"], st["data"]
    links, names = data.get("links", {}), data.get("names", {})
    hidden = set() if hidden_too else set(data.get("blocked", {})) | set(data.get("trash", {}))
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


def _find(st: dict, contact: str, hidden_too: bool = False) -> dict:
    q = _normalize(contact)
    cs = _contacts(st, hidden_too)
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
    out = [f"Conversation avec {c['name']} (#n = numéro à donner pour répondre ou réagir à un message) :"]
    refs = _refs.setdefault(_token.get(), {})
    for ev, net, info in events[-limit:]:
        n = len(refs) + 1
        refs[n] = (info["id"], ev["event_id"], _body(ev)[:80])
        who = "Moi" if ev["sender"] == st["me"] else _clean(info["names"].get(ev["sender"], c["name"]))
        out.append(f"#{n} [{_fmt_time(ev['origin_server_ts'])} · {net}] {who} : {_body(ev)}")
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
async def prepare_message(contact: str, text: str, network: str | None = None, reply_to: int | None = None) -> str:
    """Prépare un message à envoyer (ne l'envoie PAS). Montre le résultat à l'utilisateur et demande-lui de confirmer.
    `network` : WhatsApp, Messenger, Instagram ou SMS (par défaut, le dernier réseau utilisé par la personne).
    `reply_to` : numéro #n d'un message lu avec read_conversation, pour y répondre (sur le même réseau)."""
    st = await _state()
    c = _find(st, contact)
    if reply_to is not None:
        ref = _refs.get(_token.get(), {}).get(int(reply_to))
        if not ref:
            return "Numéro de message inconnu : relis la conversation avec read_conversation."
        room, ev_id, quote = ref
        net = next((n for i, n in c["rooms"] if i["id"] == room), "?")
        code = uuid.uuid4().hex[:6]
        _pending[code] = {"kind": "message", "room": room, "text": text, "to": c["name"], "net": net, "ts": time.time(),
                          "tok": _token.get(), "reply": ev_id}
        return (f"Réponse prête (pas encore envoyée) :\nÀ : {c['name']} via {net}\nEn réponse à : « {quote} »\n"
                f"Texte : {text}\n\nDemande confirmation ; si oui, appelle confirm_send avec le code {code}.")
    rooms = c["rooms"]
    if network:
        rooms = [x for x in rooms if x[1].lower() == network.lower()] or rooms
    else:
        rooms = sorted(rooms, key=lambda x: -max((e.get("origin_server_ts", 0) for e in x[0]["last"] if e["sender"] != st["me"]), default=0))
    info, net = rooms[0]
    code = uuid.uuid4().hex[:6]
    _pending[code] = {"kind": "message", "room": info["id"], "text": text, "to": c["name"], "net": net, "ts": time.time(), "tok": _token.get()}
    return (f"Message prêt (pas encore envoyé) :\nÀ : {c['name']} via {net}\nTexte : {text}\n\n"
            f"Demande à l'utilisateur s'il confirme. S'il dit oui, appelle confirm_send avec le code {code}.")


@mcp.tool()
async def confirm_send(code: str) -> str:
    """Envoie un message préparé avec prepare_message, UNIQUEMENT après le « oui » explicite de l'utilisateur."""
    p = _pending.pop(code, None)
    if not p or p["tok"] != _token.get() or time.time() - p["ts"] > 900:
        return "Code inconnu ou expiré : prépare à nouveau le message."
    if p.get("kind") == "reaction":
        await _api("PUT", f"/_matrix/client/v3/rooms/{p['room']}/send/m.reaction/{uuid.uuid4().hex}",
                   json={"m.relates_to": {"rel_type": "m.annotation", "event_id": p["event"], "key": p["emoji"]}})
        return f"Réaction {p['emoji']} envoyée à {p['to']}."
    if p.get("kind") == "delete_forever":
        for room in p["rooms"]:
            await _api("POST", f"/_matrix/client/v3/rooms/{room}/leave", json={})
            await _api("POST", f"/_matrix/client/v3/rooms/{room}/forget", json={})
        _cache.pop(_token.get(), None)
        return f"Conversation avec {p['to']} supprimée définitivement."
    content: dict = {"msgtype": "m.text", "body": p["text"]}
    if p.get("reply"):
        content["m.relates_to"] = {"m.in_reply_to": {"event_id": p["reply"]}}
    await _api("PUT", f"/_matrix/client/v3/rooms/{p['room']}/send/m.room.message/{uuid.uuid4().hex}", json=content)
    _cache.pop(_token.get(), None)
    return f"Envoyé à {p['to']} via {p['net']}."


@mcp.tool()
async def prepare_reaction(message: int, emoji: str = "❤️") -> str:
    """Prépare une réaction (❤️ 😂 👍…) à un message #n lu avec read_conversation. Ne l'envoie PAS : demande
    confirmation puis appelle confirm_send."""
    ref = _refs.get(_token.get(), {}).get(int(message))
    if not ref:
        return "Numéro de message inconnu : relis la conversation avec read_conversation."
    room, ev_id, quote = ref
    st = await _state()
    to = next((c["name"] for c in _contacts(st, True) for i, _ in c["rooms"] if i["id"] == room), "?")
    code = uuid.uuid4().hex[:6]
    _pending[code] = {"kind": "reaction", "room": room, "event": ev_id, "emoji": emoji, "to": to,
                      "ts": time.time(), "tok": _token.get()}
    return f"Réaction {emoji} à « {quote} » ({to}) prête. Si l'utilisateur confirme, appelle confirm_send avec le code {code}."


async def _save_data(st: dict) -> None:
    await _api("PUT", f"/_matrix/client/v3/user/{st['me']}/account_data/{CONTACTS_TYPE}", json=st["data"])
    _cache.pop(_token.get(), None)


def _rename_key(data: dict, old: str, new: str) -> None:
    if old == new:
        return
    for field in ("names", "avatars", "trash", "blocked"):
        m = data.setdefault(field, {})
        if old in m:
            m.setdefault(new, m.pop(old))
    favs = data.setdefault("favorites", [])
    if old in favs:
        favs.remove(old)
        if new not in favs:
            favs.append(new)


@mcp.tool()
async def organize_contact(contact: str, action: str, value: str | None = None) -> str:
    """Range une conversation, comme dans l'appli (réversible, sans rien envoyer à personne).
    `action` : favorite, unfavorite, rename (value = nouveau nom), trash (corbeille), restore (sortir de la corbeille),
    block (bloquer : pubs, harcèlement), unblock."""
    st = await _state()
    c = _find(st, contact, hidden_too=action in ("restore", "unblock"))
    d, k, now = st["data"], c["key"], int(time.time() * 1000)
    if action == "favorite":
        d.setdefault("favorites", []).append(k) if k not in d.get("favorites", []) else None
    elif action == "unfavorite":
        d["favorites"] = [x for x in d.get("favorites", []) if x != k]
    elif action == "rename":
        if value:
            d.setdefault("names", {})[k] = value
        else:
            d.get("names", {}).pop(k, None)
    elif action == "trash":
        d.setdefault("trash", {})[k] = now
    elif action == "restore":
        d.get("trash", {}).pop(k, None)
    elif action == "block":
        d.setdefault("blocked", {})[k] = now
        d["favorites"] = [x for x in d.get("favorites", []) if x != k]
    elif action == "unblock":
        d.get("blocked", {}).pop(k, None)
        d.get("trash", {}).pop(k, None)
    else:
        return "Action inconnue."
    await _save_data(st)
    return f"C'est fait ({action}) pour {c['name']}."


@mcp.tool()
async def merge_contacts(contacts: list[str], name: str = "") -> str:
    """Regroupe plusieurs conversations (par ex. « Loïc » sur WhatsApp et « Loïc M. » sur Messenger) en un seul contact."""
    st = await _state()
    found = [_find(st, x) for x in contacts]
    if len(found) < 2:
        return "Donne au moins deux contacts."
    d = st["data"]
    key = next((c["key"] for c in found if c["key"].startswith("contact:")), f"contact:{int(time.time() * 1000)}")
    for c in found:
        for info, _ in c["rooms"]:
            d.setdefault("links", {})[info["id"]] = key
        _rename_key(d, c["key"], key)
    if name.strip():
        d.setdefault("names", {})[key] = name.strip()
    await _save_data(st)
    return f"Regroupé : {', '.join(c['name'] for c in found)} → « {name or found[0]['name']} »."


@mcp.tool()
async def list_hidden() -> str:
    """Liste les conversations à la corbeille et les conversations bloquées."""
    st = await _state()
    d = st["data"]
    cs = _contacts(st, True)
    trash = [c["name"] for c in cs if c["key"] in d.get("trash", {}) and c["key"] not in d.get("blocked", {})]
    blocked = [c["name"] for c in cs if c["key"] in d.get("blocked", {})]
    return f"Corbeille : {', '.join(trash) or 'vide'}\nBloquées : {', '.join(blocked) or 'aucune'}"


@mcp.tool()
async def prepare_delete_forever(contact: str) -> str:
    """Prépare la suppression DÉFINITIVE d'une conversation (irréversible). Demande confirmation, puis confirm_send."""
    st = await _state()
    c = _find(st, contact, hidden_too=True)
    code = uuid.uuid4().hex[:6]
    _pending[code] = {"kind": "delete_forever", "rooms": [i["id"] for i, _ in c["rooms"]], "to": c["name"],
                      "ts": time.time(), "tok": _token.get()}
    return (f"Attention : supprimer définitivement la conversation avec {c['name']} est irréversible. "
            f"Si l'utilisateur confirme clairement, appelle confirm_send avec le code {code}.")


# ---------------------------------------------------------------- Application HTTP


# ---------------------------------------------------------------- Réponses suggérées par Claude
# POST /_suggest  (Authorization: Bearer <jeton Matrix de l'appli>)
# corps : {"name": "Benoit", "messages": [{"me": false, "text": "..."}, ...]}  ->  {"replies": ["...", "...", "..."]}
# La clé Anthropic reste sur le serveur (variable ANTHROPIC_API_KEY) ; sans elle, 503 et l'appli garde ses réponses rapides.

SUGGEST_MODEL = os.environ.get("SUGGEST_MODEL", "claude-opus-5-5")
SUGGEST_PER_HOUR = int(os.environ.get("SUGGEST_PER_HOUR", "120"))
# comptes autorisés, séparés par des virgules (ex. « @louis:messagerie.local ») ; vide = tous les comptes du serveur
SUGGEST_USERS = {u.strip() for u in os.environ.get("SUGGEST_USERS", "").split(",") if u.strip()}
_whoami: dict[str, tuple[float, str]] = {}
_quota: dict[str, list[float]] = {}
_claude = None

SUGGEST_SYSTEM = (
    "Tu proposes des réponses courtes qu'une personne pourrait envoyer, dans une messagerie, au dernier message reçu. "
    "Écris exactement comme elle : même langue, même tutoiement ou vouvoiement, même ton, même longueur habituelle, "
    "mêmes emojis ou absence d'emojis (inspire-toi de ses propres messages, notés « Moi »). "
    "Donne 3 réponses vraiment différentes (par exemple : oui, non ou plus tard, une question), chacune en une phrase "
    "courte, sans guillemets ni signature. N'invente aucun fait précis (heure, lieu, montant) absent de la conversation."
)


async def _matrix_user(token: str) -> str | None:
    hit = _whoami.get(token)
    if hit and hit[0] > time.time():
        return hit[1]
    async with httpx.AsyncClient(timeout=10) as c:
        r = await c.get(f"{SYNAPSE}/_matrix/client/v3/account/whoami", headers={"Authorization": f"Bearer {token}"})
    if r.status_code != 200:
        return None
    user = r.json().get("user_id")
    _whoami[token] = (time.time() + 600, user)
    return user


async def _suggest(body: dict) -> list[str]:
    global _claude
    from anthropic import AsyncAnthropic

    if _claude is None:
        _claude = AsyncAnthropic()
    msgs = [m for m in body.get("messages") or [] if isinstance(m, dict) and str(m.get("text", "")).strip()][-30:]
    name = str(body.get("name") or "le contact")[:80]
    lines = "\n".join(f"{'Moi' if m.get('me') else name} : {str(m['text'])[:600]}" for m in msgs)
    kw: dict[str, Any] = {}
    if not SUGGEST_MODEL.startswith("claude-haiku"):
        kw = {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}
    r = await _claude.beta.messages.create(
        model=SUGGEST_MODEL,
        max_tokens=2000,
        system=SUGGEST_SYSTEM,
        output_config={
            "effort": "low",
            "format": {
                "type": "json_schema",
                "schema": {
                    "type": "object",
                    "properties": {"replies": {"type": "array", "items": {"type": "string"}}},
                    "required": ["replies"],
                    "additionalProperties": False,
                },
            },
        },
        messages=[{"role": "user", "content": f"Conversation avec {name} :\n{lines}\n\nPropose mes 3 réponses."}],
        **kw,
    )
    if r.stop_reason == "refusal":
        return []
    text = next((b.text for b in r.content if b.type == "text"), "")
    replies = json.loads(text).get("replies") or []
    return [str(x).strip() for x in replies if str(x).strip()][:3]


# POST /_lire_liste  (même accès que /_suggest)  corps : {"image": "<jpeg en base64>"}
#   ->  {"title": "Courses", "items": ["Lait", "Pain", ...]}
# Lit une liste écrite à la main (photo du frigo). La photo n'est gardée nulle part sur le serveur.
LIST_MODEL = os.environ.get("LIST_MODEL", "claude-sonnet-5-5")
LIST_SYSTEM = (
    "Tu lis la photo d'une liste écrite à la main (liste de courses, choses à faire…), souvent en français, "
    "parfois mal écrite. Recopie chaque élément de la liste, dans l'ordre, un élément par ligne, en corrigeant "
    "l'orthographe évidente (« tomate » et non « tornate ») sans rien inventer. Ignore les éléments barrés, "
    "les dessins et le décor. Mets une majuscule au début. Si un titre est écrit en haut, donne-le, sinon titre vide."
)


async def _read_list(body: dict) -> dict:
    global _claude
    from anthropic import AsyncAnthropic

    if _claude is None:
        _claude = AsyncAnthropic()
    img = str(body.get("image") or "")
    if not img:
        return {"title": "", "items": []}
    kw: dict[str, Any] = {}
    if not LIST_MODEL.startswith("claude-haiku"):
        kw = {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}
    r = await _claude.beta.messages.create(
        model=LIST_MODEL,
        max_tokens=2000,
        system=LIST_SYSTEM,
        output_config={
            "effort": "low",
            "format": {
                "type": "json_schema",
                "schema": {
                    "type": "object",
                    "properties": {"title": {"type": "string"}, "items": {"type": "array", "items": {"type": "string"}}},
                    "required": ["title", "items"],
                    "additionalProperties": False,
                },
            },
        },
        messages=[{"role": "user", "content": [
            {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": img}},
            {"type": "text", "text": "Recopie cette liste."},
        ]}],
        **kw,
    )
    if r.stop_reason == "refusal":
        return {"title": "", "items": []}
    data = json.loads(next((b.text for b in r.content if b.type == "text"), "{}"))
    items = [str(x).strip() for x in data.get("items") or [] if str(x).strip()][:200]
    return {"title": str(data.get("title") or "").strip()[:80], "items": items}


async def _suggest_http(scope, receive, send) -> None:
    async def reply(status: int, data: dict) -> None:
        await send({"type": "http.response.start", "status": status,
                    "headers": [(b"content-type", b"application/json"), (b"cache-control", b"no-store")]})
        await send({"type": "http.response.body", "body": json.dumps(data, ensure_ascii=False).encode()})

    if scope.get("method") != "POST":
        await reply(405, {"error": "POST"})
        return
    if not os.environ.get("ANTHROPIC_API_KEY"):
        await reply(503, {"error": "not_configured"})
        return
    auth = dict(scope.get("headers") or []).get(b"authorization", b"").decode()
    token = auth[7:] if auth.lower().startswith("bearer ") else ""
    user = await _matrix_user(token) if token else None
    if not user:
        await reply(401, {"error": "unauthorized"})
        return
    if SUGGEST_USERS and user not in SUGGEST_USERS:
        await reply(503, {"error": "not_enabled"})
        return
    now = time.time()
    recent = [t for t in _quota.get(user, []) if t > now - 3600]
    if len(recent) >= SUGGEST_PER_HOUR:
        await reply(429, {"error": "quota"})
        return
    _quota[user] = recent + [now]
    reading = scope["path"].rstrip("/") == "/_lire_liste"
    raw = b""
    while True:
        ev = await receive()
        raw += ev.get("body", b"")
        if len(raw) > (8_000_000 if reading else 200_000):
            await reply(413, {"error": "too_large"})
            return
        if not ev.get("more_body"):
            break
    if reading:
        try:
            await reply(200, await _read_list(json.loads(raw or b"{}")))
        except Exception as e:  # noqa: BLE001 - l'appli lit alors la photo elle-même
            print("lire_liste:", type(e).__name__, str(e)[:200], flush=True)
            await reply(502, {"error": "upstream"})
        return
    try:
        replies = await _suggest(json.loads(raw or b"{}"))
    except Exception as e:  # noqa: BLE001 - l'appli garde ses réponses rapides
        print("suggest:", type(e).__name__, str(e)[:200], flush=True)
        await reply(502, {"error": "upstream"})
        return
    await reply(200, {"replies": replies})


def build_app():
    inner = mcp.streamable_http_app()

    async def app(scope, receive, send):
        if scope["type"] == "http" and scope["path"].rstrip("/") in ("/_suggest", "/_lire_liste"):
            await _suggest_http(scope, receive, send)
            return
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

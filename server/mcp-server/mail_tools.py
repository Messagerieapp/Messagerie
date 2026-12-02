"""Outils e-mail du serveur MCP : lire, chercher, préparer un e-mail (envoyé seulement après confirmation).

Utilise les comptes que la personne a ajoutés dans l'appli (Réglages > E-mails), rangés dans ses données
de compte Matrix (fr.louis.messagerie.mail). Rien n'est stocké ici. Module indépendant : s'il échoue,
les outils de messagerie continuent de marcher.
"""

from __future__ import annotations

import asyncio
import email
import email.policy
import imaplib
import re
import smtplib
import ssl
import time
import uuid
from email.header import decode_header, make_header
from email.message import EmailMessage
from email.utils import make_msgid, parseaddr, parsedate_to_datetime
from typing import Any, Awaitable, Callable

MAIL_TYPE = "fr.louis.messagerie.mail"

PRESETS = {
    "gmail.com": ("imap.gmail.com", 993, "smtp.gmail.com", 465, True),
    "googlemail.com": ("imap.gmail.com", 993, "smtp.gmail.com", 465, True),
    "laposte.net": ("imap.laposte.net", 993, "smtp.laposte.net", 465, True),
    "orange.fr": ("imap.orange.fr", 993, "smtp.orange.fr", 465, True),
    "wanadoo.fr": ("imap.orange.fr", 993, "smtp.orange.fr", 465, True),
    "free.fr": ("imap.free.fr", 993, "smtp.free.fr", 465, True),
    "sfr.fr": ("imap.sfr.fr", 993, "smtp.sfr.fr", 465, True),
    "yahoo.fr": ("imap.mail.yahoo.com", 993, "smtp.mail.yahoo.com", 465, True),
    "yahoo.com": ("imap.mail.yahoo.com", 993, "smtp.mail.yahoo.com", 465, True),
    "icloud.com": ("imap.mail.me.com", 993, "smtp.mail.me.com", 587, False),
}


def register(mcp, api: Callable[..., Awaitable[dict]], token_var, pending: dict) -> Callable[[dict], Awaitable[str]]:
    """Ajoute les outils e-mail à `mcp`. Renvoie la fonction d'envoi appelée par confirm_send."""
    refs: dict[str, dict[int, tuple[str, str, str]]] = {}  # jeton -> n° -> (compte, dossier, uid)

    async def accounts() -> list[dict]:
        me = (await api("GET", "/_matrix/client/v3/account/whoami"))["user_id"]
        try:
            data = await api("GET", f"/_matrix/client/v3/user/{me}/account_data/{MAIL_TYPE}")
        except Exception:  # noqa: BLE001 — pas de compte e-mail configuré
            data = {}
        accs = data.get("accounts")
        if not accs and data.get("email"):
            accs = [{"email": data["email"], "password": data.get("password", "")}]
        out = []
        for a in accs or []:
            if not a.get("email") or not a.get("password"):
                continue
            dom = a["email"].split("@")[-1].lower()
            p = PRESETS.get(dom, (f"imap.{dom}", 993, f"smtp.{dom}", 465, True))
            out.append({
                "email": a["email"], "password": a["password"], "label": a.get("label") or a["email"],
                "imapHost": a.get("imapHost") or p[0], "imapPort": int(a.get("imapPort") or p[1]),
                "smtpHost": a.get("smtpHost") or p[2], "smtpPort": int(a.get("smtpPort") or p[3]),
                "smtpSsl": a.get("smtpSsl", p[4]) if a.get("smtpHost") else p[4],
            })
        return out

    async def pick(account: str) -> list[dict]:
        accs = await accounts()
        if not accs:
            raise ValueError("Aucune boîte e-mail n'est ajoutée. Dans l'appli : Réglages > E-mails > Ajouter.")
        if account:
            q = account.lower()
            sel = [a for a in accs if q in a["email"].lower() or q in a["label"].lower()]
            if sel:
                return sel
        return accs

    def _dec(v: Any) -> str:
        try:
            return str(make_header(decode_header(v or "")))
        except Exception:  # noqa: BLE001
            return str(v or "")

    def _text(msg: email.message.Message) -> str:
        plain, htm = None, None
        for part in msg.walk() if msg.is_multipart() else [msg]:
            if part.get_content_maintype() == "multipart" or part.get_filename():
                continue
            try:
                payload = part.get_payload(decode=True) or b""
                txt = payload.decode(part.get_content_charset() or "utf-8", "replace")
            except Exception:  # noqa: BLE001
                continue
            if part.get_content_type() == "text/plain" and plain is None:
                plain = txt
            elif part.get_content_type() == "text/html" and htm is None:
                htm = txt
        if plain is None and htm:
            t = re.sub(r"(?is)<(script|style).*?</\1>", "", htm)
            t = re.sub(r"(?i)<br\s*/?>|</p>|</div>|</tr>", "\n", t)
            t = re.sub(r"<[^>]+>", "", t)
            import html as _h
            plain = _h.unescape(t)
        return re.sub(r"\n{3,}", "\n\n", (plain or "").strip())

    def _imap(a: dict) -> imaplib.IMAP4_SSL:
        m = imaplib.IMAP4_SSL(a["imapHost"], a["imapPort"], ssl_context=ssl.create_default_context(), timeout=25)
        m.login(a["email"], a["password"])
        return m

    def _q(s: str) -> str:
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

    def _list_sync(a: dict, folder: str, criteria: list[str], limit: int, gmail_raw: str = "") -> list[dict]:
        m = _imap(a)
        try:
            m.select(_q(folder), readonly=True)
            if gmail_raw and "gmail" in a["imapHost"]:
                m.literal = gmail_raw.encode()
                typ, data = m.uid("SEARCH", "CHARSET", "UTF-8", "X-GM-RAW")
            elif gmail_raw:
                m.literal = gmail_raw.encode()
                typ, data = m.uid("SEARCH", "CHARSET", "UTF-8", "TEXT")
            else:
                typ, data = m.uid("SEARCH", *criteria)
            uids = (data[0] or b"").split()[-limit:][::-1]
            out = []
            if uids:
                typ, rows = m.uid("FETCH", b",".join(uids).decode(),
                                  "(FLAGS BODY.PEEK[HEADER.FIELDS (FROM TO SUBJECT DATE)])")
                for row in rows:
                    if not isinstance(row, tuple):
                        continue
                    meta = row[0].decode(errors="replace")
                    uid = re.search(r"UID (\d+)", meta)
                    h = email.message_from_bytes(row[1])
                    out.append({"uid": uid.group(1) if uid else "", "seen": "\\Seen" in meta,
                                "from": _dec(h.get("From")), "subject": _dec(h.get("Subject")) or "(sans objet)",
                                "date": h.get("Date", "")})
            out.sort(key=lambda x: _ts(x["date"]), reverse=True)
            return out
        finally:
            try:
                m.logout()
            except Exception:  # noqa: BLE001
                pass

    def _ts(d: str) -> float:
        try:
            return parsedate_to_datetime(d).timestamp()
        except Exception:  # noqa: BLE001
            return 0

    def _fmt(d: str) -> str:
        t = _ts(d)
        return time.strftime("%d/%m %H:%M", time.localtime(t)) if t else "?"

    def _fetch_sync(a: dict, folder: str, uid: str) -> email.message.Message:
        m = _imap(a)
        try:
            m.select(_q(folder), readonly=True)
            typ, rows = m.uid("FETCH", uid, "(BODY.PEEK[])")
            raw = next((r[1] for r in rows if isinstance(r, tuple)), None)
            if raw is None:
                raise ValueError("E-mail introuvable (peut-être supprimé).")
            return email.message_from_bytes(raw, policy=email.policy.default)
        finally:
            try:
                m.logout()
            except Exception:  # noqa: BLE001
                pass

    def _remember(entries: list[tuple[dict, dict]], folder: str) -> list[str]:
        r = refs.setdefault(token_var.get(), {})
        lines = []
        for a, e in entries:
            n = len(r) + 1
            r[n] = (a["email"], folder, e["uid"])
            dot = "" if e["seen"] else "● "
            lines.append(f"E{n} {dot}[{_fmt(e['date'])} · {a['label']}] {e['from']} — {e['subject']}")
        return lines

    async def _gather(accs: list[dict], fn) -> tuple[list[tuple[dict, dict]], list[str]]:
        results = await asyncio.gather(*(asyncio.to_thread(fn, a) for a in accs), return_exceptions=True)
        entries, errors = [], []
        for a, res in zip(accs, results):
            if isinstance(res, Exception):
                errors.append(f"(Boîte {a['label']} injoignable : {str(res)[:120]})")
            else:
                entries += [(a, e) for e in res]
        entries.sort(key=lambda x: _ts(x[1]["date"]), reverse=True)
        return entries, errors

    @mcp.tool()
    async def list_emails(unread_only: bool = False, limit: int = 20, account: str = "", folder: str = "INBOX") -> str:
        """Liste les derniers e-mails reçus (toutes les boîtes ajoutées dans l'appli, ou `account`).
        ● = non lu. Le code En sert à lire (read_email) ou répondre (prepare_email reply_to)."""
        limit = max(1, min(limit, 50))
        accs = await pick(account)
        entries, errors = await _gather(accs, lambda a: _list_sync(a, folder, ["UNSEEN"] if unread_only else ["ALL"], limit))
        lines = _remember(entries[:limit], folder)
        return "\n".join(lines + errors) or ("Aucun e-mail non lu." if unread_only else "Boîte vide.")

    @mcp.tool()
    async def search_emails(query: str, limit: int = 20, account: str = "") -> str:
        """Cherche dans les e-mails (expéditeur, objet, texte). Pour Gmail, la syntaxe Gmail marche aussi
        (ex. « from:banque after:2026/11/01 »)."""
        limit = max(1, min(limit, 50))
        accs = await pick(account)
        entries, errors = await _gather(accs, lambda a: _list_sync(a, "INBOX", [], limit, gmail_raw=query))
        lines = _remember(entries[:limit], "INBOX")
        return "\n".join(lines + errors) or f"Aucun e-mail ne correspond à « {query} »."

    async def _ref(code: str) -> tuple[dict, str, str]:
        n = int(re.sub(r"\D", "", str(code)) or 0)
        ref = refs.get(token_var.get(), {}).get(n)
        if not ref:
            raise ValueError("Code d'e-mail inconnu : relance list_emails ou search_emails.")
        acc = next((a for a in await accounts() if a["email"] == ref[0]), None)
        if not acc:
            raise ValueError("Cette boîte e-mail n'est plus dans l'appli.")
        return acc, ref[1], ref[2]

    @mcp.tool()
    async def read_email(email_code: str) -> str:
        """Lit un e-mail en entier (code En donné par list_emails ou search_emails). Ne le marque pas comme lu."""
        a, folder, uid = await _ref(email_code)
        msg = await asyncio.to_thread(_fetch_sync, a, folder, uid)
        att = [p.get_filename() for p in msg.walk() if p.get_filename()]
        body = _text(msg)
        if len(body) > 8000:
            body = body[:8000] + "\n[… suite coupée]"
        return (f"De : {_dec(msg.get('From'))}\nÀ : {_dec(msg.get('To'))}\n"
                + (f"Cc : {_dec(msg.get('Cc'))}\n" if msg.get("Cc") else "")
                + f"Date : {_fmt(msg.get('Date', ''))}\nObjet : {_dec(msg.get('Subject'))}\n"
                + (f"Pièces jointes : {', '.join(_dec(x) for x in att)}\n" if att else "")
                + f"Boîte : {a['label']}\n\n{body}")

    @mcp.tool()
    async def prepare_email(to: str = "", subject: str = "", body: str = "", reply_to: str = "",
                            cc: str = "", account: str = "") -> str:
        """Prépare un e-mail (ne l'envoie PAS). Montre-le à l'utilisateur et demande confirmation, puis confirm_send.
        `reply_to` : code En d'un e-mail pour y répondre (destinataire, objet et fil remplis tout seuls).
        `account` : boîte d'envoi (par défaut la première, ou celle qui a reçu l'e-mail auquel on répond)."""
        headers: dict[str, str] = {}
        if reply_to:
            a, folder, uid = await _ref(reply_to)
            orig = await asyncio.to_thread(_fetch_sync, a, folder, uid)
            to = to or (orig.get("Reply-To") or orig.get("From") or "")
            s = _dec(orig.get("Subject"))
            subject = subject or (s if s.lower().startswith(("re:", "re :")) else f"Re: {s}")
            mid = orig.get("Message-ID", "")
            if mid:
                headers["In-Reply-To"] = mid
                headers["References"] = (orig.get("References", "") + " " + mid).strip()
        else:
            a = (await pick(account))[0]
        to_list = [parseaddr(x)[1] for x in re.split(r"[,;]", _dec(to)) if parseaddr(x)[1]]
        cc_list = [parseaddr(x)[1] for x in re.split(r"[,;]", cc) if parseaddr(x)[1]]
        if not to_list or not all("@" in x for x in to_list + cc_list):
            return "Adresse du destinataire manquante ou invalide."
        code = uuid.uuid4().hex[:6]
        pending[code] = {"kind": "email", "account": a["email"], "to": to_list, "cc": cc_list, "subject": subject,
                         "body": body, "headers": headers, "ts": time.time(), "tok": token_var.get()}
        return (f"E-mail prêt (pas encore envoyé) :\nDe : {a['email']}\nÀ : {', '.join(to_list)}\n"
                + (f"Cc : {', '.join(cc_list)}\n" if cc_list else "")
                + f"Objet : {subject}\n\n{body}\n\n"
                f"Demande à l'utilisateur s'il confirme. S'il dit oui, appelle confirm_send avec le code {code}.")

    def _send_sync(a: dict, p: dict) -> None:
        msg = EmailMessage()
        msg["From"] = a["email"]
        msg["To"] = ", ".join(p["to"])
        if p["cc"]:
            msg["Cc"] = ", ".join(p["cc"])
        msg["Subject"] = p["subject"]
        msg["Message-ID"] = make_msgid(domain=a["email"].split("@")[-1])
        msg["Date"] = email.utils.formatdate(localtime=True)
        for k, v in p["headers"].items():
            msg[k] = v
        msg.set_content(p["body"])
        ctx = ssl.create_default_context()
        if a["smtpSsl"]:
            s = smtplib.SMTP_SSL(a["smtpHost"], a["smtpPort"], context=ctx, timeout=30)
        else:
            s = smtplib.SMTP(a["smtpHost"], a["smtpPort"], timeout=30)
            s.starttls(context=ctx)
        try:
            s.login(a["email"], a["password"])
            s.send_message(msg, to_addrs=p["to"] + p["cc"])
        finally:
            try:
                s.quit()
            except Exception:  # noqa: BLE001
                pass
        if "gmail" in a["imapHost"]:
            return  # Gmail range déjà l'envoi dans « Messages envoyés »
        try:  # copie dans « Envoyés », au mieux
            m = _imap(a)
            typ, boxes = m.list()
            sent = next((re.search(r'"([^"]+)"$|(\S+)$', b.decode()).group(0).strip('"')
                         for b in boxes or [] if b and b"\\Sent" in b), None)
            if sent:
                m.append(_q(sent), "\\Seen", imaplib.Time2Internaldate(time.time()), msg.as_bytes())
            m.logout()
        except Exception:  # noqa: BLE001
            pass

    async def send(p: dict) -> str:
        acc = next((a for a in await accounts() if a["email"] == p["account"]), None)
        if not acc:
            return "Cette boîte e-mail n'est plus dans l'appli : rien n'a été envoyé."
        await asyncio.to_thread(_send_sync, acc, p)
        return f"E-mail envoyé à {', '.join(p['to'])} depuis {acc['email']}."

    return send

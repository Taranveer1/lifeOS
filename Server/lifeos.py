"""LifeOS list service. Run behind HTTPS for remote access."""
import hashlib
import hmac
import json
import os
import math
import secrets
import sqlite3
import uuid
import time
from contextlib import closing
from datetime import datetime, timezone
from urllib.parse import parse_qs, urlsplit
from wsgiref.simple_server import make_server

SCHEMA = """
CREATE TABLE IF NOT EXISTS history (account TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, UNIQUE(account,id));
CREATE TABLE IF NOT EXISTS private_lists (account TEXT NOT NULL, folder TEXT NOT NULL, list TEXT NOT NULL, PRIMARY KEY(account,folder));
CREATE TABLE IF NOT EXISTS accounts (id TEXT PRIMARY KEY, email TEXT NOT NULL UNIQUE, salt BLOB NOT NULL, password BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS sessions (token TEXT PRIMARY KEY, account TEXT NOT NULL, expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS invites (list TEXT NOT NULL, token TEXT NOT NULL, PRIMARY KEY(list,token));
CREATE TABLE IF NOT EXISTS memberships (account TEXT NOT NULL, list TEXT NOT NULL, role TEXT NOT NULL, PRIMARY KEY(account,list));
CREATE TABLE IF NOT EXISTS attempts (email TEXT PRIMARY KEY, count INTEGER NOT NULL, until INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS lists (id TEXT PRIMARY KEY, name TEXT NOT NULL, owner TEXT NOT NULL, editor TEXT NOT NULL, hook TEXT);
CREATE TABLE IF NOT EXISTS tasks (list TEXT NOT NULL, id TEXT NOT NULL, version INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY(list,id));
CREATE TABLE IF NOT EXISTS hook_errors (list TEXT NOT NULL, at INTEGER NOT NULL, detail TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS deliveries (list TEXT NOT NULL, key TEXT NOT NULL, task TEXT NOT NULL, PRIMARY KEY(list,key));
"""


class Failure(Exception):
    def __init__(self, status, message):
        self.status, self.message = status, message


def token():
    return secrets.token_urlsafe(32)


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def new_service(database, admin):
    with closing(sqlite3.connect(database)) as db:
        db.executescript(SCHEMA)
    def app(env, start):
        if (env["REQUEST_METHOD"] == "GET" and "text/html" in env.get("HTTP_ACCEPT", "")
                and env["PATH_INFO"].startswith("/lists/") and not env.get("HTTP_AUTHORIZATION")):
            page = b"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="referrer" content="no-referrer">
            <meta name="viewport" content="width=device-width,initial-scale=1"><title>LifeOS list invitation</title>
            <style>body{font:18px system-ui;background:#171817;color:white;max-width:32em;margin:16vh auto;padding:2em}
            a{display:inline-block;background:#99e7c0;color:#12221a;padding:.7em 1em;border-radius:.7em;text-decoration:none}</style>
            <main><h1>Shared list invitation</h1><p>Open this invitation in LifeOS to join the list.</p>
            <a id="join">Open LifeOS</a></main><script>if(location.hash.length>1){document.getElementById("join").href=
            "lifeos://join?invite="+encodeURIComponent(location.href)}</script></html>"""
            start("200 OK", [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-store"),
                             ("Referrer-Policy", "no-referrer"), ("X-Frame-Options", "DENY")])
            return [page]
        try:
            length = int(env.get("CONTENT_LENGTH") or 0)
            if not 0 <= length <= 262144:
                raise Failure("413 Payload Too Large", "Task is too large.")
            body = json.loads(env["wsgi.input"].read(length)) if length else {}
            if not isinstance(body, dict):
                raise ValueError()
            parts = env["PATH_INFO"].strip("/").split("/")
            method = env["REQUEST_METHOD"]
            header = env.get("HTTP_AUTHORIZATION", "")
            credential = header[7:] if header.startswith("Bearer ") else ""
            with closing(sqlite3.connect(database, timeout=8)) as db, db:
                db.row_factory = sqlite3.Row
                if method != "GET":
                    db.execute("BEGIN IMMEDIATE")
                result = route(db, parts, method, body, credential, admin, env)
            status = "200 OK"
        except Failure as e:
            status, result = e.status, {"error": e.message}
        except (ValueError, TypeError, KeyError, AttributeError, OverflowError):
            status, result = "400 Bad Request", {"error": "Invalid request fields."}
        if not status.startswith("2") and env["PATH_INFO"].startswith("/hooks/"):
            ident = env["PATH_INFO"].split("/")[-1]
            secret = env.get("HTTP_X_BLITZIT_SECRET") or env.get("HTTP_X_SIGNING_SECRET") or env.get("HTTP_AUTHORIZATION", "").removeprefix("Bearer ")
            with closing(sqlite3.connect(database)) as db, db:
                row = db.execute("SELECT hook FROM lists WHERE id=?", (ident,)).fetchone()
                if row and row[0] and hmac.compare_digest(digest(secret), row[0]):
                    db.execute("INSERT INTO hook_errors VALUES (?,?,?)", (ident, int(time.time()), result["error"]))
                    db.execute("DELETE FROM hook_errors WHERE list=? AND rowid NOT IN (SELECT rowid FROM hook_errors WHERE list=? ORDER BY rowid DESC LIMIT 20)", (ident, ident))
        data = json.dumps(result).encode()
        start(status, [("Content-Type", "application/json"), ("Cache-Control", "no-store"), ("Content-Length", str(len(data)))])
        return [data]
    return app


def validate_fields(data):
    if not isinstance(data, dict) or not isinstance(data.get("title"), str) or not data["title"].strip():
        raise ValueError()
    for key in ("completed", "deleted"):
        if type(data.get(key)) is not bool:
            raise ValueError()
    if not isinstance(data.get("body"), str):
        raise ValueError()
    for key in ("estimatedMinutes", "priority"):
        if key in data and (type(data[key]) is not int or abs(data[key]) > 2147483647):
            raise ValueError()
    for key in ("date", "archivedAt", "completedAt"):
        if key in data and (type(data[key]) not in (int, float) or not math.isfinite(data[key])):
            raise ValueError()
    if "repeatRule" in data and data["repeatRule"] not in ("none", "daily", "weekly", "monthly", "yearly"):
        raise ValueError()
    if "allDay" in data and type(data["allDay"]) is not bool:
        raise ValueError()
    for key in ("dueDay", "plannedDay"):
        if key in data:
            datetime.strptime(data[key], "%Y-%m-%d")
    for key in ("tags", "referenceURLs"):
        if key in data and (not isinstance(data[key], list) or not all(isinstance(x, str) for x in data[key])):
            raise ValueError()
    if "subtasks" in data:
        if not isinstance(data["subtasks"], list):
            raise ValueError()
        for task in data["subtasks"]:
            uuid.UUID(task["id"])
            if not isinstance(task["title"], str) or type(task["done"]) is not bool:
                raise ValueError()
    if "boardPlacement" in data:
        placement = data["boardPlacement"]
        if not isinstance(placement, dict) or len(placement) != 1:
            raise ValueError()
        kind, value = next(iter(placement.items()))
        if kind == "week":
            datetime.strptime(value["_0"], "%Y-%m-%d")
        elif kind not in ("backlog", "todayFirst", "todayLater") or value != {}:
            raise ValueError()


def matches_editor(db, ident, primary, secret):
    hashed = digest(secret)
    return hmac.compare_digest(hashed, primary) or db.execute("SELECT 1 FROM invites WHERE list=? AND token=?", (ident, hashed)).fetchone()


def route(db, parts, method, body, credential, admin, env):
    now = int(time.time())
    session = db.execute("SELECT account FROM sessions WHERE token=? AND expires>?", (digest(credential), now)).fetchone() if credential else None
    account = session[0] if session else None
    if parts in (["accounts"], ["sessions"]) and method == "POST":
        email = body["email"].strip().casefold()
        password = body["password"].encode()
        if not email or "@" not in email or len(email) > 254 or not 12 <= len(password) <= 1024:
            raise Failure("400 Bad Request", "Enter an email address and a password of at least 12 characters.")
        if parts == ["accounts"]:
            invited_list = body.get("list")
            invited = False
            if invited_list:
                candidate = db.execute("SELECT editor FROM lists WHERE id=?", (invited_list,)).fetchone()
                invited = candidate and matches_editor(db, invited_list, candidate["editor"], body.get("invitation", ""))
            if not invited and not hmac.compare_digest(digest(credential), digest(admin)):
                raise Failure("403 Forbidden", "A server creation key or a valid list invitation is required.")
            salt = secrets.token_bytes(16)
            hashed = hashlib.pbkdf2_hmac("sha256", password, salt, 600000)
            account = str(uuid.uuid4())
            try:
                db.execute("INSERT INTO accounts VALUES (?,?,?,?)", (account, email, salt, hashed))
                if invited:
                    db.execute("INSERT INTO memberships VALUES (?,?,?)", (account, invited_list, "editor"))
            except sqlite3.IntegrityError:
                raise Failure("409 Conflict", "Account already registered.")
        else:
            attempt = db.execute("SELECT count,until FROM attempts WHERE email=?", (email,)).fetchone()
            if attempt and attempt[1] > now and attempt[0] >= 10:
                raise Failure("429 Too Many Requests", "Try again in 15 minutes.")
            user = db.execute("SELECT * FROM accounts WHERE email=?", (email,)).fetchone()
            hashed = hashlib.pbkdf2_hmac("sha256", password, user["salt"] if user else bytes(16), 600000)
            if not user or not hmac.compare_digest(hashed, user["password"]):
                count = attempt[0]+1 if attempt and attempt[1] > now else 1
                db.execute("INSERT OR REPLACE INTO attempts VALUES (?,?,?)", (email, count, now+900))
                db.commit()
                raise Failure("403 Forbidden", "Invalid sign-in.")
            account = user["id"]
            db.execute("DELETE FROM attempts WHERE email=?", (email,))
        access = token()
        db.execute("DELETE FROM sessions WHERE expires<=?", (now,))
        db.execute("INSERT INTO sessions VALUES (?,?,?)", (digest(access), account, now+30*86400))
        return {"token": access, "email": email}
    if parts == ["sessions"] and method == "DELETE" and account:
        db.execute("DELETE FROM sessions WHERE token=?", (digest(credential),))
        return {}
    if parts == ["history"] and account:
        if method == "POST":
            records = body["sessions"]
            if not isinstance(records, list) or len(records) > 100:
                raise ValueError()
            for entry in records:
                ident = str(uuid.UUID(entry["id"]))
                if entry.get("taskID"):
                    uuid.UUID(entry["taskID"])
                if (not isinstance(entry["title"], str) or entry["phase"] not in ("Focus", "Short break", "Long break")
                        or not all(type(entry[k]) in (float, int) and math.isfinite(entry[k]) for k in ("started", "ended", "seconds"))
                        or entry["seconds"] < 0):
                    raise ValueError()
                db.execute("INSERT OR IGNORE INTO history VALUES (?,?,?)", (account, ident, json.dumps(entry)))
            return {}
        if method == "GET":
            cursor = int(parse_qs(env.get("QUERY_STRING", "")).get("after", ["0"])[0])
            rows = db.execute("SELECT rowid,data FROM history WHERE account=? AND rowid>? ORDER BY rowid LIMIT 100", (account, cursor)).fetchall()
            return {"sessions": [json.loads(r["data"]) for r in rows], "cursor": rows[-1]["rowid"] if rows else cursor}
    if parts == ["memberships"] and method == "GET" and account:
        rows = db.execute("SELECT lists.id,name,role,private_lists.folder AS personalFolder FROM lists JOIN memberships ON lists.id=memberships.list LEFT JOIN private_lists ON private_lists.list=lists.id AND private_lists.account=memberships.account WHERE memberships.account=?", (account,))
        return {"lists": [dict(r) for r in rows]}
    if parts == ["private-lists"] and method == "POST" and account:
        folder = body["folder"]
        if not isinstance(folder, str) or len(folder) > 200:
            raise ValueError()
        existing = db.execute("SELECT list FROM private_lists WHERE account=? AND folder=?", (account, folder)).fetchone()
        if existing:
            return {"id": existing[0]}
        ident = str(uuid.uuid4())
        db.execute("INSERT INTO lists VALUES (?,?,?,?,NULL)", (ident, folder or "Unfiled", digest(token()), digest(token())))
        db.execute("INSERT INTO private_lists VALUES (?,?,?)", (account, folder, ident))
        db.execute("INSERT INTO memberships VALUES (?,?,?)", (account, ident, "owner"))
        return {"id": ident}
    if parts == ["lists"] and method == "POST":
        if not account and (not credential or not hmac.compare_digest(digest(credential), digest(admin))):
            raise Failure("403 Forbidden", "Invalid server creation key.")
        name = body["name"].strip()
        if not name or len(name) > 200:
            raise ValueError()
        ident, owner, editor = str(uuid.uuid4()), token(), token()
        db.execute("INSERT INTO lists VALUES (?,?,?,?,NULL)", (ident, name, digest(owner), digest(editor)))
        if account:
            db.execute("INSERT INTO memberships VALUES (?,?,?)", (account, ident, "owner"))
        return dict(id=ident, name=name, owner=owner, editor=editor)
    if len(parts) < 2 or parts[0] not in ("lists", "hooks"):
        raise Failure("404 Not Found", "Unknown endpoint.")
    ident = parts[1]
    row = db.execute("SELECT * FROM lists WHERE id=?", (ident,)).fetchone()
    if parts[0] == "hooks" and len(parts) == 2 and method == "POST":
        secret = env.get("HTTP_X_BLITZIT_SECRET", "") or env.get("HTTP_X_SIGNING_SECRET", "") or credential
        if not row or not row["hook"] or not hmac.compare_digest(digest(secret), row["hook"]):
            raise Failure("403 Forbidden", "Webhook disabled or invalid secret.")
        if body.get("action", "create") != "create":
            raise Failure("400 Bad Request", "Supported action: create.")
        source = body.get("id")
        key = "source:" + str(source) if source is not None else env.get("HTTP_IDEMPOTENCY_KEY", "")
        if len(key) > 512:
            raise ValueError()
        if key:
            existing = db.execute("SELECT task FROM deliveries WHERE list=? AND key=?", (ident, key)).fetchone()
            if existing:
                return {"id": existing[0]}
        title = body["title"].strip()
        if not title or len(title) > 2000:
            raise ValueError()
        item = str(uuid.uuid4())
        data = {"title": title, "body": str(body.get("description", body.get("notes", body.get("body", "")))), "completed": False, "deleted": False}
        estimate = body.get("estimate", body.get("estimatedMinutes"))
        if estimate is not None:
            data["estimatedMinutes"] = max(1, int(estimate))
        if body.get("url"):
            url = urlsplit(body["url"])
            if url.scheme not in ("http", "https") or not url.hostname:
                raise ValueError()
            data["referenceURLs"] = [body["url"]]
        if body.get("due_date"):
            due = body["due_date"]
            parsed = datetime.fromisoformat(due.replace("Z", "+00:00"))
            if len(due) == 10:
                data.update(allDay=True, dueDay=parsed.date().isoformat())
            elif parsed.tzinfo:
                data["date"] = (parsed - datetime(2001, 1, 1, tzinfo=timezone.utc)).total_seconds()
            else:
                raise ValueError()
        db.execute("INSERT INTO tasks VALUES (?,?,1,?)", (ident, item, json.dumps(data)))
        if key:
            db.execute("INSERT INTO deliveries VALUES (?,?,?)", (ident, key, item))
        return {"id": item}
    if parts[0] == "lists" and parts[2:] == ["join"] and method == "POST" and row and account:
        if not matches_editor(db, ident, row["editor"], body["invitation"]):
            raise Failure("403 Forbidden", "Invalid invitation.")
        db.execute("INSERT OR IGNORE INTO memberships VALUES (?,?,?)", (account, ident, "editor"))
        return {"name": row["name"]}
    membership = db.execute("SELECT role FROM memberships WHERE list=? AND account=?", (ident, account)).fetchone() if account else None
    owner = bool(row and (hmac.compare_digest(digest(credential), row["owner"]) or (membership and membership[0] == "owner")))
    if parts[0] != "lists" or not row or not (owner or membership or matches_editor(db, ident, row["editor"], credential)):
        raise Failure("403 Forbidden", "List access denied.")
    if parts[2:] == ["members"] and owner:
        if method == "GET":
            members = db.execute("SELECT email,role FROM accounts JOIN memberships ON accounts.id=memberships.account WHERE list=? ORDER BY email", (ident,))
            return {"members": [dict(member) for member in members]}
        if method in ("POST", "DELETE"):
            email = body["email"].strip().casefold()
            user = db.execute("SELECT id FROM accounts WHERE email=?", (email,)).fetchone()
            if not user:
                raise Failure("404 Not Found", "Ask this person to register an account on this server first.")
            if method == "POST":
                db.execute("INSERT OR IGNORE INTO memberships VALUES (?,?,?)", (user[0], ident, "editor"))
            else:
                db.execute("DELETE FROM memberships WHERE account=? AND list=? AND role='editor'", (user[0], ident))
            return {}
    if len(parts) == 2 and method == "GET":
        tasks = [dict(id=r["id"], version=r["version"], data=json.loads(r["data"])) for r in
                 db.execute("SELECT id,version,data FROM tasks WHERE list=?", (ident,))]
        return dict(name=row["name"], tasks=tasks)
    if parts[2:] == ["webhook"] and method == "GET" and owner:
        errors = db.execute("SELECT at,detail FROM hook_errors WHERE list=? ORDER BY rowid DESC", (ident,))
        return {"enabled": bool(row["hook"]), "errors": [dict(r) for r in errors]}
    if parts[2:] == ["invites"] and method == "POST" and owner:
        key = token()
        db.execute("INSERT INTO invites VALUES (?,?)", (ident, digest(key)))
        return {"editor": key}
    if len(parts) == 3 and parts[2] in ("webhook", "invitation") and method == "POST":
        if not owner:
            raise Failure("403 Forbidden", "Only the owner can change list access.")
        key = token()
        if parts[2] == "webhook":
            enabled = body.get("enabled") is True
            db.execute("UPDATE lists SET hook=? WHERE id=?", (digest(key) if enabled else None, ident))
            return {"secret": key if enabled else ""}
        db.execute("DELETE FROM invites WHERE list=?", (ident,))
        db.execute("DELETE FROM memberships WHERE list=? AND role='editor'", (ident,))
        db.execute("UPDATE lists SET editor=? WHERE id=?", (digest(key), ident))
        return {"editor": key}
    if len(parts) == 4 and parts[2] == "tasks" and method == "PUT":
        key = str(uuid.UUID(parts[3]))
        current = db.execute("SELECT version,data FROM tasks WHERE list=? AND id=?", (ident, key)).fetchone()
        version = current["version"] if current else 0
        data = body["data"]
        validate_fields(data)
        if current and data == json.loads(current["data"]):
            return {"version": version}
        if body["version"] != version:
            raise Failure("409 Conflict", "Another device edited this task.")
        db.execute("INSERT OR REPLACE INTO tasks VALUES (?,?,?,?)", (ident, key, version+1, json.dumps(data)))
        return {"version": version+1}
    raise Failure("404 Not Found", "Unknown endpoint.")


if __name__ == "__main__":
    admin = os.environ.get("LIFEOS_CREATE_KEY")
    if not admin:
        raise SystemExit("Set LIFEOS_CREATE_KEY to a strong random server creation key.")
    os.umask(0o077)
    service = new_service(os.environ.get("LIFEOS_DB", "lifeos.sqlite"), admin)
    with make_server("127.0.0.1", int(os.environ.get("PORT", "8765")), service) as server:
        print(f"Listening on http://127.0.0.1:{server.server_port}", flush=True)
        server.serve_forever()

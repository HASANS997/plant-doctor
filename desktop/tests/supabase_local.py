"""
A local stand-in for a Supabase project, for testing cloud sync without an account.

    .sync_test/venv/bin/python tests/supabase_local.py [--port 54321] [--reset]

What is real and what is not:
  * Database: a real PostgreSQL 16 (pip package pgserver) running the real cloud migration
    (db/cloud/*.sql, copied from the phone repo's supabase/migrations). Row level security, the
    conflict trigger and the grants are enforced by Postgres, exactly as on Supabase.
  * REST API (/rest/v1): the real PostgREST server (Supabase uses the same program).
  * Sign-in (/auth/v1) and file storage (/storage/v1): small imitations of the Supabase endpoints the
    apps call. Storage permission checks run the real storage.objects policies inside Postgres.
  * Only the bits of Supabase's auth and storage schemas that the migration needs exist (shims below).

Test switches: create the file .sync_test/offline and every request is dropped (looks like no internet).
Writes .sync_test/local_supabase.json with the URL and the public anon key.
"""
import argparse
import base64
import hashlib
import hmac
import json
import os
import secrets
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import pgserver
import psycopg2

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, ".sync_test")
PGDATA = os.path.join(WORK, "pgdata")
FILES = os.path.join(WORK, "storage")
OFFLINE_FLAG = os.path.join(WORK, "offline")
INFO = os.path.join(WORK, "local_supabase.json")
JWT_SECRET = "local-test-secret-not-for-production-0123456789"
ACCESS_TTL = 3600

SHIMS = r"""
-- Supabase's built-in roles, auth and storage schemas (only what the migration and the app use)
do $$ begin
  if not exists (select from pg_roles where rolname = 'anon') then create role anon nologin noinherit; end if;
  if not exists (select from pg_roles where rolname = 'authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select from pg_roles where rolname = 'authenticator') then
    create role authenticator login password 'authenticator' noinherit;
  end if;
end $$;
grant anon, authenticated to authenticator;
grant usage on schema public to anon, authenticated;

create schema if not exists auth;
create table if not exists auth.users (
  id uuid primary key default gen_random_uuid(),
  email text unique not null,
  encrypted_password text not null,
  created_at timestamptz not null default now()
);
create table if not exists auth.refresh_tokens (
  token text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  revoked boolean not null default false
);
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
$$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;

create schema if not exists storage;
create table if not exists storage.buckets (
  id text primary key, name text not null, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[]
);
create table if not exists storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets (id),
  name text not null,
  owner uuid,
  metadata jsonb,
  created_at timestamptz default now(),
  unique (bucket_id, name)
);
create or replace function storage.foldername(name text) returns text[] language sql immutable as $$
  select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1]
$$;
alter table storage.objects enable row level security;
grant usage on schema storage to anon, authenticated;
grant select, insert on storage.objects to authenticated;
grant select on storage.buckets to authenticated;
grant execute on function storage.foldername(text) to anon, authenticated;
"""


# ------------------------------------------------------------------ JWT (HS256, like Supabase)
def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def unb64(s):
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def jwt_encode(claims):
    head = b64(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
    body = b64(json.dumps(claims).encode())
    sig = b64(hmac.new(JWT_SECRET.encode(), f"{head}.{body}".encode(), hashlib.sha256).digest())
    return f"{head}.{body}.{sig}"


def jwt_decode(token):
    try:
        head, body, sig = token.split(".")
        good = b64(hmac.new(JWT_SECRET.encode(), f"{head}.{body}".encode(), hashlib.sha256).digest())
        if not hmac.compare_digest(sig, good):
            return None
        claims = json.loads(unb64(body))
        return claims if claims.get("exp", 0) > time.time() else None
    except (ValueError, json.JSONDecodeError):
        return None


ANON_KEY = jwt_encode({"role": "anon", "iss": "supabase-local", "exp": 4102444800})


def hash_password(pw, salt=None):
    salt = salt or secrets.token_hex(16)
    return f"{salt}${hashlib.pbkdf2_hmac('sha256', pw.encode(), salt.encode(), 100_000).hex()}"


# ------------------------------------------------------------------ server
class Backend:
    def __init__(self, port, rest_port, reset=False):
        if reset:
            shutil.rmtree(PGDATA, ignore_errors=True)
            shutil.rmtree(FILES, ignore_errors=True)
        os.makedirs(FILES, exist_ok=True)
        self.port, self.rest_port = port, rest_port
        self.pg = pgserver.get_server(PGDATA, cleanup_mode=None)
        self.uri = self.pg.get_uri()
        self.lock = threading.Lock()
        with self.conn() as c, c.cursor() as cur:
            cur.execute(SHIMS)
            for name in sorted(os.listdir(os.path.join(ROOT, "db", "cloud"))):
                with open(os.path.join(ROOT, "db", "cloud", name), encoding="utf-8") as f:
                    cur.execute(f.read())
        host = parse_qs(urlparse(self.uri).query)["host"][0]
        conf = os.path.join(WORK, "postgrest.conf")
        with open(conf, "w") as f:
            f.write(f'db-uri = "postgresql://authenticator:authenticator@/postgres?host={host}"\n'
                    f'db-schemas = "public"\ndb-anon-role = "anon"\njwt-secret = "{JWT_SECRET}"\n'
                    f'server-host = "127.0.0.1"\nserver-port = {rest_port}\nlog-level = "error"\n')
        self.rest = subprocess.Popen([os.path.join(WORK, "postgrest"), conf])
        for _ in range(100):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{rest_port}/", timeout=1)
                break
            except urllib.error.HTTPError:
                break
            except OSError:
                time.sleep(0.1)

    def conn(self):
        c = psycopg2.connect(self.uri)
        c.autocommit = True
        return c

    def as_user(self, claims, sql, args):
        """SQL as the signed-in user: role authenticated + JWT claims, so RLS policies apply."""
        with self.conn() as c, c.cursor() as cur:
            cur.execute("begin")
            cur.execute("set local role authenticated")
            cur.execute("select set_config('request.jwt.claims', %s, true)", (json.dumps(claims),))
            try:
                cur.execute(sql, args)
                rows = cur.fetchall() if cur.description else []
                cur.execute("commit")
                return rows
            except Exception:
                cur.execute("rollback")
                raise

    # ---------------- auth
    def session(self, user_id, email):
        token = secrets.token_urlsafe(32)
        with self.conn() as c, c.cursor() as cur:
            cur.execute("insert into auth.refresh_tokens (token, user_id) values (%s, %s)", (token, user_id))
        exp = int(time.time()) + ACCESS_TTL
        access = jwt_encode({"sub": str(user_id), "role": "authenticated", "aud": "authenticated",
                             "email": email, "exp": exp})
        return {"access_token": access, "token_type": "bearer", "expires_in": ACCESS_TTL, "expires_at": exp,
                "refresh_token": token, "user": {"id": str(user_id), "email": email}}

    def signup(self, email, password):
        email = (email or "").strip().lower()
        if "@" not in email or len(password or "") < 6:
            return 422, {"msg": "Password should be at least 6 characters", "error_code": "weak_password"}
        with self.conn() as c, c.cursor() as cur:
            cur.execute("select 1 from auth.users where email = %s", (email,))
            if cur.fetchone():
                return 422, {"msg": "User already registered", "error_code": "user_already_exists"}
            cur.execute("insert into auth.users (email, encrypted_password) values (%s, %s) returning id",
                        (email, hash_password(password)))
            uid = cur.fetchone()[0]
        return 200, self.session(uid, email)

    def password_login(self, email, password):
        email = (email or "").strip().lower()
        with self.conn() as c, c.cursor() as cur:
            cur.execute("select id, encrypted_password from auth.users where email = %s", (email,))
            row = cur.fetchone()
        if not row or not hmac.compare_digest(hash_password(password or "", row[1].split("$")[0]), row[1]):
            return 400, {"error": "invalid_grant", "error_description": "Invalid login credentials"}
        return 200, self.session(row[0], email)

    def refresh(self, token):
        with self.conn() as c, c.cursor() as cur:
            cur.execute("update auth.refresh_tokens set revoked = true where token = %s and not revoked "
                        "returning user_id", (token,))
            row = cur.fetchone()
            if not row:
                return 400, {"error": "invalid_grant", "error_description": "Invalid Refresh Token"}
            cur.execute("select email from auth.users where id = %s", (row[0],))
            email = cur.fetchone()[0]
        return 200, self.session(row[0], email)

    def logout(self, claims):
        with self.conn() as c, c.cursor() as cur:
            cur.execute("update auth.refresh_tokens set revoked = true where user_id = %s", (claims["sub"],))
        return 204, None

    # ---------------- storage
    def upload(self, claims, bucket, name, data, upsert):
        path = os.path.join(FILES, bucket, name)
        try:
            self.as_user(claims, "insert into storage.objects (bucket_id, name, owner, metadata) values (%s, %s, %s, %s)",
                         (bucket, name, claims["sub"], json.dumps({"size": len(data)})))
        except psycopg2.errors.UniqueViolation:
            if not upsert:
                return 400, {"statusCode": "409", "error": "Duplicate", "message": "The resource already exists"}
        except psycopg2.Error as e:
            return 400, {"statusCode": "403", "error": "Unauthorized",
                         "message": f"new row violates row-level security policy ({e.pgcode})"}
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
        return 200, {"Key": f"{bucket}/{name}"}

    def download(self, claims, bucket, name):
        rows = self.as_user(claims, "select 1 from storage.objects where bucket_id = %s and name = %s", (bucket, name))
        path = os.path.join(FILES, bucket, name)
        if not rows or not os.path.exists(path):
            return 400, {"statusCode": "404", "error": "not_found", "message": "Object not found"}
        with open(path, "rb") as f:
            return 200, f.read()


def make_handler(be):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def _json(self, code, body, extra=None):
            data = b"" if body is None else json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            for k, v in (extra or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(data)

        def _body(self):
            n = int(self.headers.get("Content-Length") or 0)
            return self.rfile.read(n) if n else b""

        def _claims(self):
            auth = self.headers.get("Authorization", "")
            token = auth[7:] if auth.lower().startswith("bearer ") else ""
            return jwt_decode(token) if token else None

        def _dispatch(self, method):
            if os.path.exists(OFFLINE_FLAG):
                self.close_connection = True
                try:
                    self.connection.shutdown(2)
                except OSError:
                    pass
                return
            url = urlparse(self.path)
            if self.headers.get("apikey") != ANON_KEY:
                return self._json(401, {"message": "Invalid API key"})
            if url.path.startswith("/rest/v1/"):
                return self._proxy(method, url)
            if url.path.startswith("/auth/v1/"):
                return self._auth(method, url)
            if url.path.startswith("/storage/v1/object/"):
                return self._storage(method, url)
            return self._json(404, {"message": "not found"})

        def _proxy(self, method, url):
            target = f"http://127.0.0.1:{be.rest_port}{url.path[len('/rest/v1'):]}" + (f"?{url.query}" if url.query else "")
            headers = {k: v for k, v in self.headers.items() if k.lower() in
                       ("authorization", "content-type", "prefer", "accept", "range")}
            if "authorization" not in {k.lower() for k in headers}:
                headers["Authorization"] = f"Bearer {ANON_KEY}"
            req = urllib.request.Request(target, data=self._body() or None, method=method, headers=headers)
            try:
                with urllib.request.urlopen(req, timeout=30) as r:
                    code, data, ctype = r.status, r.read(), r.headers.get("Content-Type", "application/json")
            except urllib.error.HTTPError as e:
                code, data, ctype = e.code, e.read(), e.headers.get("Content-Type", "application/json")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _auth(self, method, url):
            path, q = url.path[len("/auth/v1"):], parse_qs(url.query)
            body = json.loads(self._body() or b"{}") if method == "POST" else {}
            if method == "POST" and path == "/signup":
                return self._json(*be.signup(body.get("email"), body.get("password")))
            if method == "POST" and path == "/token":
                grant = q.get("grant_type", [""])[0]
                if grant == "password":
                    return self._json(*be.password_login(body.get("email"), body.get("password")))
                if grant == "refresh_token":
                    return self._json(*be.refresh(body.get("refresh_token", "")))
            claims = self._claims()
            if claims is None or claims.get("role") != "authenticated":
                return self._json(401, {"msg": "invalid JWT", "error_code": "bad_jwt"})
            if method == "POST" and path == "/logout":
                return self._json(*be.logout(claims))
            if method == "GET" and path == "/user":
                return self._json(200, {"id": claims["sub"], "email": claims.get("email")})
            return self._json(404, {"msg": "not found"})

        def _storage(self, method, url):
            claims = self._claims()
            if claims is None or claims.get("role") != "authenticated":
                return self._json(400, {"statusCode": "403", "error": "Unauthorized", "message": "invalid JWT"})
            rest = url.path[len("/storage/v1/object/"):]
            if method == "GET" and rest.startswith("authenticated/"):
                rest = rest[len("authenticated/"):]
            bucket, _, name = rest.partition("/")
            if method == "POST":
                code, body = be.upload(claims, bucket, name, self._body(),
                                       self.headers.get("x-upsert", "false").lower() == "true")
                return self._json(code, body)
            if method == "GET":
                code, body = be.download(claims, bucket, name)
                if code != 200:
                    return self._json(code, body)
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            return self._json(405, {"message": "method not allowed"})

        def do_GET(self):
            self._dispatch("GET")

        def do_POST(self):
            self._dispatch("POST")

        def do_PATCH(self):
            self._dispatch("PATCH")

        def do_DELETE(self):
            self._dispatch("DELETE")

    return Handler


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=54321)
    ap.add_argument("--rest-port", type=int, default=54329)
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--reset", action="store_true", help="start from an empty database and storage")
    args = ap.parse_args()
    if os.path.exists(OFFLINE_FLAG):
        os.remove(OFFLINE_FLAG)
    be = Backend(args.port, args.rest_port, reset=args.reset)
    url = f"http://localhost:{args.port}"
    with open(INFO, "w") as f:
        json.dump({"supabase_url": url, "anon_key": ANON_KEY}, f)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(be))
    server.daemon_threads = True

    def stop(*_):
        be.rest.terminate()
        threading.Thread(target=server.shutdown).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    print(f"local supabase ready: {url}", flush=True)
    server.serve_forever()
    be.rest.wait(5)


if __name__ == "__main__":
    sys.exit(main())

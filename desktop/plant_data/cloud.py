"""
عميل Supabase صغير (تسجيل الدخول، الجداول عن طريق PostgREST، وتخزين الصور) للمزامنة السحابية.
نفس الطلبات اللي بيعملها الموبايل (lib/data/cloud.dart). ما في أي مفتاح سرّي هون: بس رابط المشروع
والمفتاح العام (anon key) اللي بيدخّلهم المستخدم، والصلاحيات كلها من Row Level Security بالسيرفر.
"""
import json
import os
import time
from urllib.parse import quote, urlparse

import requests

LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1", "10.0.2.2"}  # سيرفر اختبار على نفس الجهاز بس


class CloudError(Exception):
    def __init__(self, message, status=None, retryable=True):
        super().__init__(message)
        self.status, self.retryable = status, retryable


class Offline(CloudError):
    """ما في إنترنت (أو السيرفر مش واصل)."""


class AuthRequired(CloudError):
    """لازم تسجيل دخول من جديد."""

    def __init__(self, message="Sign in again to sync"):
        super().__init__(message, 401, False)


def check_url(url):
    """الرابط لازم يكون https (إلا سيرفر اختبار محلي). بيرجّعه بدون / بالآخر."""
    url = (url or "").strip().rstrip("/")
    u = urlparse(url)
    if u.scheme == "https" and u.hostname:
        return url
    if u.scheme == "http" and u.hostname in LOCAL_HOSTS:
        return url
    raise ValueError("The Supabase URL must start with https://")


class SessionStore:
    """الجلسة (access + refresh token) بملف جوا مجلد البيانات، ما حدا غير صاحب الحساب بيقدر يقراه."""

    def __init__(self, path):
        self.path = path

    def load(self):
        try:
            with open(self.path, encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return None

    def save(self, session):
        if session is None:
            try:
                os.remove(self.path)
            except FileNotFoundError:
                pass
            return
        tmp = self.path + ".tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(session, f)
        os.replace(tmp, self.path)


class SupabaseClient:
    def __init__(self, url, anon_key, store, timeout=20):
        self.url, self.key, self.store, self.timeout = check_url(url), anon_key.strip(), store, timeout
        self.http = requests.Session()
        self.session = store.load()

    # ------------------------------------------------------------ الحساب
    @property
    def user_id(self):
        return (self.session or {}).get("user", {}).get("id")

    @property
    def email(self):
        return (self.session or {}).get("user", {}).get("email")

    def _set_session(self, s):
        if "expires_at" not in s and "expires_in" in s:
            s["expires_at"] = int(time.time()) + int(s["expires_in"])
        self.session = s
        self.store.save(s)

    def _auth_call(self, path, body):
        r = self._send("POST", f"{self.url}/auth/v1{path}", json=body, auth=False)
        data = r.json() if r.content else {}
        if r.status_code >= 400:
            msg = data.get("msg") or data.get("error_description") or data.get("message") or r.reason
            raise CloudError(msg, r.status_code, retryable=r.status_code >= 500)
        return data

    def sign_up(self, email, password):
        """حساب جديد. بيرجّع False إذا لازم يأكّد الإيميل أول (ما في جلسة لسا)."""
        data = self._auth_call("/signup", {"email": email.strip(), "password": password})
        if "access_token" not in data:
            return False
        self._set_session(data)
        return True

    def sign_in(self, email, password):
        self._set_session(self._auth_call("/token?grant_type=password", {"email": email.strip(), "password": password}))

    def sign_out(self):
        if self.session:
            try:
                self._send("POST", f"{self.url}/auth/v1/logout", auth=True, refresh=False)
            except CloudError:
                pass  # حتى بدون إنترنت منطلع من الحساب على هالجهاز
        self.session = None
        self.store.save(None)

    def refresh(self):
        if not self.session or not self.session.get("refresh_token"):
            raise AuthRequired()
        try:
            data = self._auth_call("/token?grant_type=refresh_token", {"refresh_token": self.session["refresh_token"]})
        except Offline:
            raise
        except CloudError as e:
            if e.status and 400 <= e.status < 500:
                self.session = None
                self.store.save(None)
                raise AuthRequired() from e
            raise
        self._set_session(data)

    def ensure_fresh(self):
        if not self.session:
            raise AuthRequired()
        if self.session.get("expires_at", 0) - 60 < time.time():
            self.refresh()

    # ------------------------------------------------------------ HTTP
    def _send(self, method, url, auth=True, refresh=True, headers=None, **kw):
        h = {"apikey": self.key}
        if auth:
            if refresh:
                self.ensure_fresh()
            h["Authorization"] = f"Bearer {self.session['access_token']}"
        h.update(headers or {})
        try:
            r = self.http.request(method, url, headers=h, timeout=self.timeout, **kw)
        except (requests.ConnectionError, requests.Timeout) as e:
            raise Offline(f"No connection to {urlparse(self.url).hostname}") from e
        if auth and refresh and r.status_code == 401:
            self.refresh()  # التوكن انتهى بين الفحص والطلب
            h["Authorization"] = f"Bearer {self.session['access_token']}"
            try:
                r = self.http.request(method, url, headers=h, timeout=self.timeout, **kw)
            except (requests.ConnectionError, requests.Timeout) as e:
                raise Offline(str(e)) from e
            if r.status_code == 401:
                raise AuthRequired()
        return r

    def _check(self, r):
        if r.status_code < 400:
            return r
        try:
            body = r.json()
            msg = body.get("message") or body.get("msg") or r.reason
        except ValueError:
            body, msg = {}, r.text[:200] or r.reason
        raise CloudError(f"{r.status_code}: {msg}", r.status_code, retryable=r.status_code >= 500 or r.status_code == 429)

    # ------------------------------------------------------------ الجداول
    def upsert(self, table, rows, on_conflict):
        """بيرجّع الصفوف مثل ما انحفظت بالسيرفر (ممكن نسخة أحدث إذا تعديلنا كان أقدم)."""
        r = self._send("POST", f"{self.url}/rest/v1/{table}?on_conflict={on_conflict}", json=rows,
                       headers={"Prefer": "resolution=merge-duplicates,return=representation"})
        return self._check(r).json()

    def select(self, table, params):
        r = self._send("GET", f"{self.url}/rest/v1/{table}", params=params)
        return self._check(r).json()

    def patch(self, table, filters, body):
        r = self._send("PATCH", f"{self.url}/rest/v1/{table}", params=filters, json=body,
                       headers={"Prefer": "return=representation"})
        return self._check(r).json()

    # ------------------------------------------------------------ الصور
    def upload(self, bucket, name, data, content_type):
        """بيرجّع "uploaded" أو "exists" (نفس الملف موجود: الاسم هو بصمة المحتوى)."""
        r = self._send("POST", f"{self.url}/storage/v1/object/{bucket}/{quote(name)}", data=data,
                       headers={"Content-Type": content_type, "x-upsert": "false", "cache-control": "max-age=31536000"})
        if r.status_code < 300:
            return "uploaded"
        text = r.text.lower()
        if r.status_code == 409 or "duplicate" in text or "already exists" in text:
            return "exists"
        self._check(r)

    def download(self, bucket, name):
        r = self._send("GET", f"{self.url}/storage/v1/object/authenticated/{bucket}/{quote(name)}")
        return self._check(r).content

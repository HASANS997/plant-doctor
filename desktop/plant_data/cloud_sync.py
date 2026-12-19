"""
المزامنة السحابية (Supabase) بين الكمبيوتر والموبايل. نفس الخطوات بالموبايل (lib/data/cloud_sync.dart):

  1. سحب (pull): كل اللي تغيّر بالسحابة من آخر مرة (server_updated_at)، جدول جدول بترتيب الأب قبل الابن.
  2. رفع (push): طابور sync_queue (التغييرات المحلية، حتى اللي صارت بدون إنترنت)، مع الصور قبل السجل.
  3. تنزيل الصور الناقصة اللي بتستعملها السجلات.

القواعد:
  * السجل بنفس الـ UUID بالجهازين. التعديل الأحدث (updated_at) بيربح؛ النسخة اللي خسرت بتنحفظ بـ
    sync_conflicts، فما في شي بيروح بدون أثر.
  * المسح نهائي ودايماً بيربح (علامة tombstoned_at بالسحابة)، فالسجل الممسوح ما بيرجع.
  * فحص مستني "تراجع" (deleted_at) ما بينرفع ولا بتنرفع صورته؛ إذا انمسح نهائياً بينرفع المسح.
  * التغييرات اللي جاية من السحابة ما بترجع للطابور (meta.sync_applying).
"""
import hashlib
import json
import os
import sqlite3
import threading
import time
from datetime import timedelta

from .cloud import AuthRequired, CloudError, Offline, SessionStore, SupabaseClient, check_url
from .entities import new_id, now, parse_ts, ts

SERVER_FIELDS = ("user_id", "version", "server_updated_at", "tombstoned_at", "predictions")
CONTENT_TYPES = {".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png", ".webp": "image/webp"}


def backoff(attempts):
    """5 ثواني، 10، 20... لحد 10 دقايق."""
    return timedelta(seconds=min(600, 5 * 2 ** max(0, attempts - 1)))


def same_time(a, b):
    return a is not None and b is not None and parse_ts(a) == parse_ts(b)


class CloudSync:
    """خطوة مزامنة وحدة (sync_once). الواجهة ما بتحكي معها مباشرة، بس مع SyncService."""

    def __init__(self, pd, client):
        self.pd, self.client = pd, client
        cfg = pd.spec.cloud
        self.bucket = cfg.get("bucket", "plant-images")
        self.overlap = timedelta(seconds=cfg.get("pull_overlap_seconds", 15))
        self.page = int(cfg.get("page_size", 500))
        self.local_only = {t: set(v) for t, v in cfg.get("local_only_fields", {}).items()}
        self.tables = list(pd.spec.sync_tables)

    # ------------------------------------------------------------ مساعدات
    def _meta(self, key, value=None, delete=False):
        if delete:
            self.pd.execute("DELETE FROM meta WHERE key = ?", (key,))
        elif value is not None:
            self.pd.execute("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", (key, value))
        else:
            rows = self.pd.select("SELECT value FROM meta WHERE key = ?", (key,))
            return rows[0]["value"] if rows else None

    def _fields(self, table):
        return self.pd.entity(table).fields

    def _key(self, table):
        return self.pd.key(table)

    def _image_fields(self, table):
        return [n for n, f in self._fields(table).items() if f["type"] == "path"]

    def to_cloud(self, table, row):
        out = {}
        for name, f in self._fields(table).items():
            if name in self.local_only.get(table, ()):
                continue
            v = row.get(name)
            out[name] = bool(v) if f["type"] == "bool" and v is not None else v
        if table == "scans":
            out["predictions"] = [[r["class_id"], r["probability"]] for r in self.pd.select(
                "SELECT class_id, probability FROM scan_predictions WHERE scan_id = ? ORDER BY rank", (row["scan_id"],))]
        out["tombstoned_at"] = None
        return out

    def from_cloud(self, table, crow):
        """صف السحابة → صف محلي (نفس صيغة الوقت والـ 0/1)."""
        out = {}
        for name, f in self._fields(table).items():
            if name in self.local_only.get(table, ()) or name not in crow:
                continue
            v = crow[name]
            if v is not None:
                if f["type"] == "timestamp":
                    v = ts(parse_ts(v))
                elif f["type"] == "bool":
                    v = 1 if v else 0
                elif f["type"] == "real":
                    v = float(v)
                elif f["type"] == "int":
                    v = int(v)
            out[name] = v
        return out

    def _same_content(self, table, local, crow):
        mine = self.from_cloud(table, self.to_cloud(table, local))
        theirs = self.from_cloud(table, crow)
        if mine != theirs:
            return False
        if table == "scans":
            return [list(p) for p in self.to_cloud(table, local)["predictions"]] == \
                [[c, float(p)] for c, p in crow.get("predictions") or []]
        return True

    def _conflict(self, table, rid, kept, local=None, remote=None):
        self.pd.execute("INSERT INTO sync_conflicts VALUES (?, ?, ?, ?, ?, ?, ?)",
                        (new_id(), table, rid, kept, None if local is None else json.dumps(local),
                         None if remote is None else json.dumps(remote), ts(now())))

    def _record(self, table, rid, crow):
        self.pd.execute("INSERT OR REPLACE INTO sync_records VALUES (?, ?, ?, ?)",
                        (table, rid, int(crow["version"]), ts(parse_ts(crow["updated_at"]))))

    def _dequeue(self, table, rid, queued_at=None):
        if queued_at is None:
            self.pd.execute("DELETE FROM sync_queue WHERE table_name = ? AND record_id = ?", (table, rid))
        else:  # بس إذا ما تغيّر شي من وقت ما قريناه (تعديل جديد صار بنص الرفع → بيضل بالطابور)
            self.pd.execute("DELETE FROM sync_queue WHERE table_name = ? AND record_id = ? AND queued_at = ?",
                            (table, rid, queued_at))

    def _retry(self, item, err):
        n = item["attempts"] + 1
        self.pd.execute("UPDATE sync_queue SET attempts = ?, next_attempt_at = ?, last_error = ? "
                        "WHERE table_name = ? AND record_id = ? AND queued_at = ?",
                        (n, ts(now() + backoff(n)), str(err)[:300], item["table_name"], item["record_id"], item["queued_at"]))

    def _applying(self, rid):
        """جوا transaction: التغييرات على هالسجل جاية من السحابة، فما بترجع للطابور."""
        self._meta("sync_applying", rid)

    def _apply_upsert(self, table, crow):
        row = self.from_cloud(table, crow)
        key = self._key(table)
        cols = list(row)
        with self.pd.transaction():
            self._applying(row[key])
            try:
                self.pd.execute(
                    f"INSERT INTO {table} ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))}) "
                    f"ON CONFLICT({key}) DO UPDATE SET {', '.join(f'{c} = excluded.{c}' for c in cols if c != key)}",
                    [row[c] for c in cols])
                if table == "scans":
                    self.pd.execute("DELETE FROM scan_predictions WHERE scan_id = ?", (row[key],))
                    for i, (c, p) in enumerate(crow.get("predictions") or [], 1):
                        self.pd.execute("INSERT INTO scan_predictions VALUES (?, ?, ?, ?)", (row[key], i, c, float(p)))
                for f in self._image_fields(table):
                    if row.get(f):
                        self.pd.execute("INSERT OR IGNORE INTO sync_images (path) VALUES (?)", (row[f],))
            finally:
                self._meta("sync_applying", delete=True)

    def _apply_delete(self, table, rid):
        """مسح جاي من السحابة. الأولاد (CASCADE) بينمسحوا كمان وبينرفع مسحهم، والصور اللي ما عاد إلها لزوم بتنمسح."""
        with self.pd.transaction():
            before = self.pd.images.referenced_paths()
            self._applying(rid)
            try:
                self.pd.execute(f"DELETE FROM {table} WHERE {self._key(table)} = ?", (rid,))
            finally:
                self._meta("sync_applying", delete=True)
            gone = before - self.pd.images.referenced_paths()
        self.pd.images.delete_unreferenced(gone)

    # ------------------------------------------------------------ مسح وتعديل على نفس السجل: الأحدث بيربح
    def _kept(self, table, row, dead):
        """هل أبو السجل (CASCADE) رجع بعد ما انمسح بهالوقت بالذات؟ يعني هالسجل انمسح معه، ولازم يرجع معه."""
        return any(row.get(name) and self._meta(f"sync_kept:{f['references']}:{row[name]}") == dead
                   for name, f in self._fields(table).items()
                   if f.get("references") and f.get("on_delete") == "cascade")

    def _undelete(self, table, crow, dead, report):
        """انمسح هون، بس بالسحابة تعديل أحدث من المسح (أو أبوه رجع): منرجّعه هون بدل ما نمسحه هونيك."""
        rid = crow[self._key(table)]
        if parse_ts(crow["updated_at"]) > parse_ts(dead):
            self._conflict(table, rid, "remote", local={self._key(table): rid, "deleted_at": dead}, remote=crow)
            report["conflicts"] += 1
        self._dequeue(table, rid)
        try:
            self._apply_upsert(table, crow)
        except sqlite3.IntegrityError as e:  # أبوه ممسوح: بينمسح معه (بوقت جديد)
            self._parent_missing(table, crow, e, report)
            return
        self._meta(f"sync_kept:{table}:{rid}", dead)
        self._record(table, rid, crow)

    # ------------------------------------------------------------ الحساب
    def check_account(self):
        """أول مزامنة بحساب (أو حساب تاني): كل البيانات المحلية بتنرفع لهالحساب."""
        uid = self.client.user_id
        if self._meta("sync_user") == uid:
            return
        with self.pd.transaction():
            self.pd.execute("DELETE FROM sync_records")
            self.pd.execute("DELETE FROM sync_deferred")
            self.pd.execute("UPDATE sync_images SET uploaded_sha256 = NULL, remote_sha256 = NULL")
            self.pd.execute("DELETE FROM meta WHERE key LIKE 'sync_cursor:%'")
            for t in self.tables:
                self.pd.execute(f"INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) "
                                f"SELECT ?, {self._key(t)}, 'upsert', ? FROM {t}", (t, ts(now())))
            self._meta("sync_user", uid)

    # ------------------------------------------------------------ الصور
    def _sha(self, path):
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 16), b""):
                h.update(chunk)
        return h.hexdigest(), os.path.getsize(path)

    def _object_name(self, rel, sha):
        ext = os.path.splitext(rel)[1].lower() or ".jpg"
        return f"{self.client.user_id}/{sha}{ext}"

    def ensure_uploaded(self, rel):
        """بيرفع الصورة (إذا مش مرفوعة) وبيسجّل مكانها بجدول images. صورة ناقصة محلياً: ما منوقف السجل."""
        path = self.pd.images.file(rel)
        if not os.path.exists(path):
            return False
        sha, size = self._sha(path)
        rows = self.pd.select("SELECT uploaded_sha256 FROM sync_images WHERE path = ?", (rel,))
        if rows and rows[0]["uploaded_sha256"] == sha:
            return False
        ext = os.path.splitext(rel)[1].lower()
        ctype = CONTENT_TYPES.get(ext, "image/jpeg")
        name = self._object_name(rel, sha)
        with open(path, "rb") as f:
            self.client.upload(self.bucket, name, f.read(), ctype)
        crow = self.client.upsert("images", [{"path": rel, "sha256": sha, "size_bytes": size, "content_type": ctype,
                                              "storage_path": name, "updated_at": ts(now()), "tombstoned_at": None}],
                                  "user_id,path")
        remote = crow[0]["sha256"] if crow else sha
        self.pd.execute("INSERT INTO sync_images (path, sha256, size_bytes, uploaded_sha256, remote_sha256) "
                        "VALUES (?, ?, ?, ?, ?) ON CONFLICT(path) DO UPDATE SET sha256 = excluded.sha256, "
                        "size_bytes = excluded.size_bytes, uploaded_sha256 = excluded.uploaded_sha256, "
                        "remote_sha256 = excluded.remote_sha256, attempts = 0, next_attempt_at = NULL, last_error = NULL",
                        (rel, sha, size, sha, remote))
        return True

    def download_missing(self):
        """الصور اللي بتستعملها سجلات ونازلة من السحابة بس مش موجودة هون. بيرجّع كم وحدة نزلت."""
        refs = self.pd.images.referenced_paths()
        due = ts(now())
        rows = self.pd.select("SELECT * FROM sync_images WHERE remote_sha256 IS NOT NULL "
                              "AND (next_attempt_at IS NULL OR next_attempt_at <= ?)", (due,))
        n = 0
        for r in rows:
            rel = r["path"]
            if rel not in refs or os.path.exists(self.pd.images.file(rel)):
                continue
            try:
                data = self.client.download(self.bucket, self._object_name(rel, r["remote_sha256"]))
                if hashlib.sha256(data).hexdigest() != r["remote_sha256"]:
                    raise CloudError("downloaded image does not match its hash")
                self.pd.images.save(data, rel.split("/", 1)[1])
                self.pd.execute("UPDATE sync_images SET sha256 = remote_sha256, uploaded_sha256 = remote_sha256, "
                                "size_bytes = ?, attempts = 0, next_attempt_at = NULL, last_error = NULL WHERE path = ?",
                                (len(data), rel))
                n += 1
            except Offline:
                raise
            except (CloudError, OSError) as e:
                k = r["attempts"] + 1
                self.pd.execute("UPDATE sync_images SET attempts = ?, next_attempt_at = ?, last_error = ? WHERE path = ?",
                                (k, ts(now() + backoff(k)), str(e)[:300], rel))
        return n

    # ------------------------------------------------------------ سحب
    def pull(self):
        report = {"pulled": 0, "conflicts": 0, "deferred": 0}
        for table in self.tables + ["images"]:
            cursor = self._meta(f"sync_cursor:{table}")
            since = ts(parse_ts(cursor) - self.overlap) if cursor else "1970-01-01T00:00:00.000Z"
            key = "path" if table == "images" else self._key(table)
            offset, newest = 0, cursor
            while True:
                rows = self.client.select(table, {"server_updated_at": f"gte.{since}",
                                                  "order": f"server_updated_at.asc,{key}.asc",
                                                  "limit": self.page, "offset": offset})
                for crow in rows:
                    if table == "images":
                        self._apply_image_row(crow)
                    else:
                        self._apply_remote(table, crow, report)
                    t = ts(parse_ts(crow["server_updated_at"]))
                    newest = t if newest is None or parse_ts(t) > parse_ts(newest) else newest
                if len(rows) < self.page:
                    break
                offset += self.page
            if newest:
                self._meta(f"sync_cursor:{table}", newest)
        self._retry_deferred(report)
        return report

    def _apply_image_row(self, crow):
        if crow.get("tombstoned_at"):
            return
        self.pd.execute("INSERT INTO sync_images (path, remote_sha256) VALUES (?, ?) "
                        "ON CONFLICT(path) DO UPDATE SET remote_sha256 = excluded.remote_sha256",
                        (crow["path"], crow["sha256"]))

    def _apply_remote(self, table, crow, report):
        key = self._key(table)
        rid = crow[key]
        known = self.pd.select("SELECT version FROM sync_records WHERE table_name = ? AND record_id = ?", (table, rid))
        if known and known[0]["version"] >= int(crow["version"]):
            return  # عنّا هالنسخة من قبل
        items = self.pd.select("SELECT * FROM sync_queue WHERE table_name = ? AND record_id = ?", (table, rid))
        item = items[0] if items else None
        local = self.pd.row_by_id(table, rid)
        if crow.get("tombstoned_at"):
            dead = ts(parse_ts(crow["tombstoned_at"]))
            if local is not None:
                newer = bool(item) and item["op"] == "upsert" and parse_ts(local["updated_at"]) > parse_ts(dead)
                if newer or self._kept(table, local, dead):  # تعديلنا أحدث من المسح: بيضل، وبيرجّع السجل بالرفع
                    if newer:
                        self._conflict(table, rid, "local", local=local, remote=crow)
                        report["conflicts"] += 1
                    else:
                        self.pd.execute(f"UPDATE {table} SET updated_at = ? WHERE {key} = ?",
                                        (ts(max(now(), parse_ts(dead) + timedelta(milliseconds=1))), rid))
                    self._meta(f"sync_kept:{table}:{rid}", dead)
                    self._record(table, rid, crow)
                    report["pulled"] += 1
                    return
            if local is not None and item and item["op"] == "upsert" and not self._same_content(table, local, crow):
                self._conflict(table, rid, "remote", local=local, remote=crow)  # تعديلنا خسر قدّام المسح
                report["conflicts"] += 1
            if local is not None:
                self._apply_delete(table, rid)
            self._dequeue(table, rid)
            self._record(table, rid, crow)
            report["pulled"] += 1
            return
        if item:
            if item["op"] == "delete":
                if parse_ts(crow["updated_at"]) > parse_ts(item["queued_at"]):  # التعديل هونيك أحدث من مسحنا
                    self._undelete(table, crow, item["queued_at"], report)
                    report["pulled"] += 1
                    return
                # مسحنا أحدث: بيربح وبينرفع بعد شوي
                self._conflict(table, rid, "local", remote=crow)
                report["conflicts"] += 1
                self._record(table, rid, crow)
                return
            if local is not None and parse_ts(local["updated_at"]) >= parse_ts(crow["updated_at"]):
                if not self._same_content(table, local, crow):
                    self._conflict(table, rid, "local", local=local, remote=crow)
                    report["conflicts"] += 1
                self._record(table, rid, crow)  # تعديلنا أحدث: بيضل بالطابور وبيربح بالرفع
                return
            if local is not None and not self._same_content(table, local, crow):
                self._conflict(table, rid, "remote", local=local, remote=crow)
                report["conflicts"] += 1
        try:
            self._apply_upsert(table, crow)
        except sqlite3.IntegrityError as e:
            self._parent_missing(table, crow, e, report)
            return
        self._dequeue(table, rid)
        self._record(table, rid, crow)
        self.pd.execute("DELETE FROM sync_deferred WHERE table_name = ? AND record_id = ?", (table, rid))
        report["pulled"] += 1

    def _parent_missing(self, table, crow, err, report):
        """الأب مش هون: إذا انمسح هون، هالسجل لازم ينمسح كمان (بالسحابة)؛ وإلا منستناه (sync_deferred)."""
        rid = crow[self._key(table)]
        for name, f in self._fields(table).items():
            parent = f.get("references")
            pid = crow.get(name)
            if not parent or not pid or self.pd.row_by_id(parent, pid) is not None:
                continue
            gone = self.pd.select("SELECT 1 FROM deleted_records WHERE table_name = ? AND record_id = ?", (parent, pid))
            if gone and f.get("on_delete") == "cascade":
                self._record(table, rid, crow)
                self.pd.execute("INSERT OR REPLACE INTO sync_queue (table_name, record_id, op, queued_at) "
                                "VALUES (?, ?, 'delete', ?)", (table, rid, ts(now())))
                return
            if gone:  # SET NULL: منحطه بدون الأب
                crow = dict(crow, **{name: None})
                try:
                    self._apply_upsert(table, crow)
                    self._record(table, rid, crow)
                    self.pd.execute("INSERT OR REPLACE INTO sync_queue (table_name, record_id, op, queued_at) "
                                    "VALUES (?, ?, 'upsert', ?)", (table, rid, ts(now())))
                    return
                except sqlite3.IntegrityError:
                    continue
        self.pd.execute("INSERT OR REPLACE INTO sync_deferred VALUES (?, ?, ?, ?)",
                        (table, rid, json.dumps(crow), ts(now())))
        report["deferred"] += 1

    def _retry_deferred(self, report):
        for _ in range(3):  # سجل ممكن يستنى سجل تاني مستني
            rows = self.pd.select("SELECT * FROM sync_deferred ORDER BY received_at")
            if not rows:
                return
            before = len(rows)
            for r in sorted(rows, key=lambda r: self.tables.index(r["table_name"])):
                self.pd.execute("DELETE FROM sync_deferred WHERE table_name = ? AND record_id = ?",
                                (r["table_name"], r["record_id"]))
                self.pd.execute("DELETE FROM sync_records WHERE table_name = ? AND record_id = ?",
                                (r["table_name"], r["record_id"]))
                self._apply_remote(r["table_name"], json.loads(r["row"]), report)
            if len(self.pd.select("SELECT 1 FROM sync_deferred")) >= before:
                return

    # ------------------------------------------------------------ رفع
    def push(self):
        report = {"pushed": 0, "conflicts": 0, "failed": 0}
        due = ts(now())
        items = self.pd.select("SELECT * FROM sync_queue WHERE next_attempt_at IS NULL OR next_attempt_at <= ?", (due,))
        for table in self.tables:
            mine = [i for i in items if i["table_name"] == table]
            batch = []
            for item in [i for i in mine if i["op"] == "upsert"]:
                local = self.pd.row_by_id(table, item["record_id"])
                if local is None:
                    continue  # انمسح بعد ما قرينا الطابور: المسح بيجي بالدورة الجاية
                if table == "scans" and local.get("deleted_at"):
                    continue  # مستني "تراجع": ما بيطلع من الجهاز لحد ما ينمسح نهائياً أو يرجع
                try:
                    for f in self._image_fields(table):
                        if local.get(f):
                            self.ensure_uploaded(local[f])
                except Offline:
                    raise
                except (CloudError, OSError) as e:
                    self._retry(item, e)
                    report["failed"] += 1
                    continue
                batch.append((item, local, self.to_cloud(table, local)))
            for i in range(0, len(batch), 100):
                self._push_rows(table, batch[i:i + 100], report)
            for item in [i for i in mine if i["op"] == "delete"]:
                self._push_delete(table, item, report)
        return report

    def _push_rows(self, table, batch, report):
        key = self._key(table)
        try:
            got = self.client.upsert(table, [c for _, _, c in batch], key)
        except Offline:
            raise
        except AuthRequired:
            raise
        except CloudError as e:
            if len(batch) > 1 and not e.retryable:  # سجل واحد خربان ما لازم يوقف الباقي
                for one in batch:
                    self._push_rows(table, [one], report)
                return
            for item, _, _ in batch:
                self._retry(item, e)
                report["failed"] += 1
            return
        by_id = {r[key]: r for r in got}
        for item, local, sent in batch:
            rid = item["record_id"]
            crow = by_id.get(rid)
            if crow is None:
                self._retry(item, CloudError("not saved"))
                report["failed"] += 1
                continue
            if crow.get("tombstoned_at"):  # انمسح بجهاز تاني بعد تعديلنا: المسح بيربح، وتعديلنا بينحفظ بالتعارضات
                self._conflict(table, rid, "remote", local=local, remote=crow)
                report["conflicts"] += 1
                self._apply_delete(table, rid)
                self._dequeue(table, rid)
            elif same_time(crow["updated_at"], sent["updated_at"]):
                self._dequeue(table, rid, item["queued_at"])
            else:  # بالسحابة نسخة أحدث: هي بتربح، ونسختنا بتنحفظ
                self._conflict(table, rid, "remote", local=local, remote=crow)
                report["conflicts"] += 1
                self._dequeue(table, rid)
                self._apply_upsert(table, crow)
            self._record(table, rid, crow)
            report["pushed"] += 1

    def _push_delete(self, table, item, report):
        rid = item["record_id"]
        key = self._key(table)
        known = self.pd.select("SELECT 1 FROM sync_records WHERE table_name = ? AND record_id = ?", (table, rid))
        if not known:
            # ما وصل للسحابة أبداً... إلا إذا وصل من جهاز تاني وما سحبناه لسا، فمنتأكد
            try:
                exists = self.client.select(table, {key: f"eq.{rid}", "select": f"{key},updated_at,version,tombstoned_at"})
            except Offline:
                raise
            except CloudError as e:
                self._retry(item, e)
                return
            if not exists:
                self._dequeue(table, rid, item["queued_at"])
                return
        when = item["queued_at"]  # وقت المسح نفسه (نفس deleted_records)، مش وقت الرفع
        try:
            current = self.client.select(table, {key: f"eq.{rid}"})
            alive = bool(current) and not current[0].get("tombstoned_at")
            if alive and (parse_ts(current[0]["updated_at"]) > parse_ts(when) or self._kept(table, current[0], when)):
                self._undelete(table, current[0], when, report)  # مسح قديم ما بيمحي تعديل أحدث منه
                return
            got = self.client.patch(table, {key: f"eq.{rid}"}, {"tombstoned_at": when, "updated_at": when})
        except Offline:
            raise
        except AuthRequired:
            raise
        except CloudError as e:
            self._retry(item, e)
            report["failed"] += 1
            return
        if got and not got[0].get("tombstoned_at"):  # وصل تعديل أحدث بين السؤال والمسح، والسيرفر رفض المسح
            self._undelete(table, got[0], when, report)
            return
        if got:
            self._record(table, rid, got[0])
        self._dequeue(table, rid, item["queued_at"])
        report["pushed"] += 1

    # ------------------------------------------------------------ كل شي
    def sync_once(self):
        self.client.ensure_fresh()
        self.check_account()
        report = self.pull()
        pushed = self.push()
        report["pushed"] = pushed["pushed"]
        report["failed"] = pushed["failed"]
        report["conflicts"] += pushed["conflicts"]
        report["images_downloaded"] = self.download_missing()
        return report

    def pending(self):
        """التغييرات اللي لسا ما انرفعت (بدون الفحوصات المستنية "تراجع")."""
        return self.pd.select(
            "SELECT COUNT(*) n FROM sync_queue q WHERE NOT (q.table_name = 'scans' AND q.op = 'upsert' AND "
            "EXISTS (SELECT 1 FROM scans s WHERE s.scan_id = q.record_id AND s.deleted_at IS NOT NULL))")[0]["n"]


# ------------------------------------------------------------------ الخدمة (thread بالخلفية)
class SyncService:
    """بتشغّل المزامنة لحالها: أول ما يفتح التطبيق، بعد كل تغيير (خلال ثانيتين)، كل 30 ثانية، ولما يرجع
    الإنترنت (منجرّب كل شوي لما نكون Offline). الواجهة بتقرا status() وبتنادي sync_now()/sign_in()."""

    CONFIG = "sync_config.json"
    SESSION = "sync_session.json"

    def __init__(self, pd, pull_every=30.0, tick=1.0, debounce=1.5, env=os.environ):
        self.pd = pd
        self.pull_every, self.tick, self.debounce = pull_every, tick, debounce
        self.lock = threading.Lock()
        self.wake = threading.Event()
        self.stopped = threading.Event()
        self.thread = None
        self.state = "signed_out"
        self.error = None
        self.last_sync_at = self._last_sync()
        self.last_report = {}
        self.changes = 0  # كم مرة إجت تغييرات من السحابة (الواجهة بتحدّث حالها لما يتغيّر)
        self._next_try = 0.0
        self._fails = 0
        self._last_full = 0.0
        self._seen_queue = None
        self._queue_since = 0.0
        cfg = self._read_config()
        url = env.get("PLANT_DOCTOR_SUPABASE_URL") or cfg.get("supabase_url")
        key = env.get("PLANT_DOCTOR_SUPABASE_ANON_KEY") or cfg.get("anon_key")
        self.client = None
        if url and key:
            try:
                self.client = SupabaseClient(url, key, SessionStore(os.path.join(pd.dir, self.SESSION)))
            except ValueError as e:
                self.error = str(e)
        self.engine = CloudSync(pd, self.client) if self.client else None
        if self.client and self.client.session:
            self.state = "syncing"

    # ------------------------------------------------------------ الإعدادات
    def _read_config(self):
        try:
            with open(os.path.join(self.pd.dir, self.CONFIG), encoding="utf-8") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def _last_sync(self):
        rows = self.pd.select("SELECT value FROM meta WHERE key = 'sync_last_success'")
        return rows[0]["value"] if rows else None

    @property
    def configured(self):
        return self.client is not None

    @property
    def signed_in(self):
        return bool(self.client and self.client.session)

    def configure(self, url, anon_key):
        """رابط مشروع Supabase والمفتاح العام (anon). بينحفظوا بمجلد البيانات، مش بالكود."""
        url = check_url(url)
        if not (anon_key or "").strip():
            raise ValueError("The anon key is required")
        with self.lock:
            path = os.path.join(self.pd.dir, self.CONFIG)
            with open(path, "w", encoding="utf-8") as f:
                json.dump({"supabase_url": url, "anon_key": anon_key.strip()}, f)
            if self.client and (self.client.url != url or self.client.key != anon_key.strip()):
                self.client.store.save(None)
            self.client = SupabaseClient(url, anon_key, SessionStore(os.path.join(self.pd.dir, self.SESSION)))
            self.engine = CloudSync(self.pd, self.client)

    def sign_in(self, email, password, create=False):
        """بيرجّع رسالة للمستخدم، أو بيرمي CloudError."""
        if not self.client:
            raise ValueError("Enter the Supabase URL and anon key first")
        if create:
            if not self.client.sign_up(email, password):
                return "confirm_email"
        else:
            self.client.sign_in(email, password)
        self.state, self.error = "syncing", None
        self.sync_now()
        return "ok"

    def sign_out(self):
        if self.client:
            self.client.sign_out()
        self.state, self.error = "signed_out", None

    # ------------------------------------------------------------ التشغيل
    def start(self):
        if self.thread is None:
            self.thread = threading.Thread(target=self._loop, name="cloud-sync", daemon=True)
            self.thread.start()
        return self

    def stop(self):
        self.stopped.set()
        self.wake.set()
        if self.thread:
            self.thread.join(10)

    def sync_now(self):
        self._next_try = 0.0
        self._last_full = 0.0
        self.wake.set()

    def _loop(self):
        while not self.stopped.is_set():
            self.wake.wait(self.tick)
            asked = self.wake.is_set()
            self.wake.clear()
            if self.stopped.is_set():
                break
            if not self.signed_in:
                if self.state != "signed_out" and self.client and not self.client.session:
                    self.state = "signed_out"
                continue
            t = time.monotonic()
            if t < self._next_try and not asked:
                continue
            if asked or self._due(t):
                self.run_once()

    def _due(self, t):
        if t - self._last_full >= self.pull_every:
            return True
        n = self.engine.pending()
        if n != self._seen_queue:  # تغيير جديد: منستنى شوي (debounce) لحد ما يخلص المستخدم
            self._seen_queue, self._queue_since = n, t
            return False
        return n > 0 and t - self._queue_since >= self.debounce and \
            bool(self.pd.select("SELECT 1 FROM sync_queue WHERE next_attempt_at IS NULL OR next_attempt_at <= ? LIMIT 1",
                                (ts(now()),)))

    def run_once(self):
        """دورة وحدة (بتستعملها الاختبارات كمان). ما بترمي: الحالة بتبيّن بـ status()."""
        if not self.signed_in:
            self.state = "signed_out"
            return None
        with self.lock:
            self.state = "syncing"
            try:
                report = self.engine.sync_once()
            except Offline as e:
                self._fail("offline", str(e))
                return None
            except AuthRequired as e:
                self.state, self.error = "signed_out", str(e)
                return None
            except Exception as e:  # noqa: BLE001 — أي خطأ: منكمّل نشتغل محلياً ومنجرّب بعدين
                self._fail("error", f"{type(e).__name__}: {e}")
                return None
            self._fails, self._next_try = 0, 0.0
            self._last_full = time.monotonic()
            self._seen_queue = self.engine.pending()
            self.last_report = report
            if report.get("pulled") or report.get("images_downloaded"):
                self.changes += 1
            self.last_sync_at = ts(now())
            self.pd.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('sync_last_success', ?)", (self.last_sync_at,))
            failed = report.get("failed", 0)
            self.state = "error" if failed else "synced"
            self.error = f"{failed} change(s) will be retried" if failed else None
            return report

    def _fail(self, state, msg):
        self._fails += 1
        self.state, self.error = state, msg
        self._next_try = time.monotonic() + min(60.0, 5.0 * 2 ** (self._fails - 1))

    def status(self):
        pending = self.engine.pending() if self.engine else \
            self.pd.select("SELECT COUNT(*) n FROM sync_queue")[0]["n"]
        conflicts = self.pd.select("SELECT COUNT(*) n FROM sync_conflicts")[0]["n"]
        return {"state": self.state if self.configured else "signed_out", "configured": self.configured,
                "email": self.client.email if self.signed_in else None, "last_sync_at": self.last_sync_at,
                "pending": pending, "error": self.error, "conflicts": conflicts, "changes": self.changes,
                "url": self.client.url if self.client else None}

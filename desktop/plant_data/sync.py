"""
دمج نسخة تانية من الداتابيز (مثلاً من الموبايل) بهالنسخة. ما في سيرفر: المجلد لازم يوصل بإيدك
(نسخ، مجلد متزامن...). القواعد نفسها بالموبايل (lib/data/sync.dart):
 - السجل بنفس الـ UUID: الأحدث updated_at بيربح؛ إذا متساويين بتضل النسخة المحلية.
 - سجل انمسح بالنسخة التانية (deleted_records) بعد آخر تعديل إله هون: بينمسح هون كمان.
 - سجل انمسح هون بعد آخر تعديل إله هناك: ما بيرجع.
 - سجل ما بينحط لأنو أبوه مش موجود (مثلاً النبتة انمسحت هون) بينعدّ بـ skipped وما بيوقف الدمج.
 - الفحوصات اللي مستنية "تراجع" ما بتنقل.
 - الصور بتنسخ إذا مش موجودة هون؛ إذا مش موجودة هناك كمان السجل بينحفظ والواجهة بتعرض مربع مكانها.
"""
import os
import shutil
import sqlite3

from .repository import FILE_NAME, IMAGE_COLUMNS
from .schema import ValidationError


def merge_from(pd, other_dir):
    other = sqlite3.connect(f"file:{os.path.join(other_dir, FILE_NAME)}?mode=ro", uri=True)
    other.row_factory = sqlite3.Row
    report = {"inserted": 0, "updated": 0, "deleted": 0, "skipped": 0, "images_copied": 0}
    try:
        theirs_v = other.execute("PRAGMA user_version").fetchone()[0]
        ours_v = pd.conn.execute("PRAGMA user_version").fetchone()[0]
        if theirs_v > ours_v:
            raise RuntimeError(f"The other database (v{theirs_v}) is newer than this app (v{ours_v}).")
        with pd.transaction():
            for table in pd.spec.sync_tables:
                key = pd.key(table)
                cols = list(pd.entity(table).fields)
                where = "WHERE deleted_at IS NULL" if table == "scans" else ""
                for r in other.execute(f"SELECT {', '.join(cols)} FROM {table} {where}").fetchall():
                    row = {c: r[c] for c in cols}
                    rid, theirs = row[key], row["updated_at"]
                    local = pd.select(f"SELECT updated_at FROM {table} WHERE {key} = ?", (rid,))
                    try:
                        if not local:
                            tomb = pd.select("SELECT deleted_at FROM deleted_records WHERE table_name = ? AND record_id = ?",
                                             (table, rid))
                            if tomb and tomb[0]["deleted_at"] >= theirs:
                                continue
                            report["images_copied"] += _copy_images(pd, other_dir, row)
                            with _savepoint(pd):
                                pd.insert_row(table, row)
                                if table == "scans":
                                    _copy_predictions(pd, other, rid)
                            report["inserted"] += 1
                        elif theirs > local[0]["updated_at"]:
                            old = pd.row_by_id(table, rid)
                            report["images_copied"] += _copy_images(pd, other_dir, row)
                            with _savepoint(pd):
                                if table == "scans":
                                    row["deleted_at"] = old["deleted_at"]  # "تراجع" محلي بيضل
                                pd.update_row(table, row)
                                if table == "scans":
                                    _copy_predictions(pd, other, rid)
                            pd.images.delete_unreferenced([old.get(c) for c in IMAGE_COLUMNS])
                            report["updated"] += 1
                    except (sqlite3.DatabaseError, ValidationError):
                        report["skipped"] += 1  # مثلاً أبوه انمسح هون
            for t in other.execute("SELECT table_name, record_id, deleted_at FROM deleted_records").fetchall():
                table = t["table_name"]
                if table not in pd.spec.sync_tables:
                    continue
                key = pd.key(table)
                local = pd.select(f"SELECT updated_at FROM {table} WHERE {key} = ?", (t["record_id"],))
                if not local or local[0]["updated_at"] > t["deleted_at"]:
                    continue
                repo = {"plants": pd.plants, "scans": pd.scans, "plant_progress": pd.progress}.get(table)
                if repo:
                    repo.delete(t["record_id"])
                else:
                    pd.execute(f"DELETE FROM {table} WHERE {key} = ?", (t["record_id"],))
                report["deleted"] += 1
    finally:
        other.close()
    return report


class _savepoint:
    def __init__(self, pd):
        self.pd = pd

    def __enter__(self):
        self.pd.execute("SAVEPOINT row")

    def __exit__(self, exc_type, exc, tb):
        if exc_type:
            self.pd.execute("ROLLBACK TO row")
        self.pd.execute("RELEASE row")
        return False


def _copy_predictions(pd, other, scan_id):
    pd.execute("DELETE FROM scan_predictions WHERE scan_id = ?", (scan_id,))
    for p in other.execute("SELECT scan_id, rank, class_id, probability FROM scan_predictions WHERE scan_id = ?",
                           (scan_id,)).fetchall():
        pd.insert_row("scan_predictions", dict(p))


def _copy_images(pd, other_dir, row):
    n = 0
    for c in IMAGE_COLUMNS:
        rel = row.get(c)
        if not rel or ".." in rel:
            continue
        dst, src = pd.images.file(rel), os.path.join(other_dir, *rel.split("/"))
        if not os.path.exists(dst) and os.path.exists(src):
            shutil.copyfile(src, dst)
            n += 1
    return n

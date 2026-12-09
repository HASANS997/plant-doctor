"""
طبقة البيانات المشتركة: داتابيز SQLite واحدة (plant_doctor.db) + مجلد صور (images/)،
بنفس الجداول والقواعد اللي بيستعملها تطبيق الموبايل (lib/data/database.dart).
الواجهة (app.py) بتحكي مع الـ repositories بس، وما في SQL برّا هالمجلد.
"""
import os
import sqlite3
import threading
import time
from contextlib import contextmanager
from datetime import timedelta

from .entities import (FarmProfile, Plant, PlantProgress, Reminder, Scan, Treatment, TreatmentTask, apply_plant_species, date_only, normalize_block,
                       now, ts)
from .schema import SchemaSpec, check_row, load_migrations, migrate

FILE_NAME = "plant_doctor.db"
IMAGE_COLUMNS = ("image_path", "thermal_image_path")


class CorruptDatabaseError(sqlite3.DatabaseError):
    """الملف انفتح بس فحص السلامة (quick_check) فشل."""


# SQLITE_CORRUPT و SQLITE_NOTADB: بس هدول معناهن إنو الملف نفسه خربان
_CORRUPT_CODES = {11, 26}


def is_corruption(e):
    """True بس للخراب الحقيقي ("file is not a database"، "malformed"، quick_check فشل).
    "database is locked" و "unable to open database file" وأغلاط الـ I/O (OperationalError) مش خراب."""
    if isinstance(e, CorruptDatabaseError):
        return True
    if isinstance(e, sqlite3.OperationalError):
        return False
    code = getattr(e, "sqlite_errorcode", None)
    if code is not None:
        return (code & 0xFF) in _CORRUPT_CODES
    return type(e) is sqlite3.DatabaseError


class Repository:
    """CRUD موحّد: get / all / insert / update / delete."""

    table = None
    entity = None

    def __init__(self, pd):
        self.pd = pd

    def get(self, id_):
        r = self.pd.row_by_id(self.table, id_)
        return None if r is None else self.entity.from_row(r)

    def all(self):
        raise NotImplementedError

    def insert(self, e):
        self.pd.insert_row(self.table, e.to_row())
        return e

    def update(self, e):
        e.updated_at = now()
        if not self.pd.update_row(self.table, e.to_row()):
            raise LookupError(f"No {self.table} {getattr(e, self.pd.key(self.table))}")
        return e

    def delete(self, id_):
        self.pd.execute(f"DELETE FROM {self.table} WHERE {self.pd.key(self.table)} = ?", (id_,))


class PlantDoctorDb:
    def __init__(self, conn, folder, spec):
        self.conn = conn
        self.dir = folder
        self.spec = spec
        self.lock = threading.RLock()  # Gradio بيشغّل الطلبات بأكتر من thread
        self.images = ImageStore(self)
        self.farm = FarmRepository(self)
        self.plants = PlantRepository(self)
        self.scans = ScanRepository(self)
        self.treatments = TreatmentRepository(self)
        self.progress = ProgressRepository(self)
        self.reminders = ReminderRepository(self)
        self.stats = StatsRepository(self)

    @property
    def undo_seconds(self):
        return self.spec.undo_seconds

    @classmethod
    def open(cls, folder, spec=None, migrations=None, timeout=5.0):
        """بيفتح (أو بيعمل) الداتابيز وبيشغّل الـ migrations. إذا الملف خربان فعلاً، منحطه على جنب
        (plant_doctor.db.corrupt-…) ومنبدأ واحد جديد بدل ما يوقف التطبيق.
        إذا الملف مقفول أو ما انفتح (برنامج تاني فاتحه، backup…) منعيد المحاولة شوي وبعدين منرمي
        الغلط: الملف ما بينلمس أبداً."""
        folder = os.path.abspath(folder)
        os.makedirs(os.path.join(folder, "images"), exist_ok=True)
        spec = spec or SchemaSpec.load()
        migrations = migrations if migrations is not None else load_migrations()
        path = os.path.join(folder, FILE_NAME)
        try:
            conn = cls._open_retrying(path, migrations, timeout)
        except sqlite3.DatabaseError as e:
            if not is_corruption(e):
                raise
            stamp = int(time.time() * 1000)
            print(f"⚠️ {path} خربان ({e})، رح أحطه على جنب وأبدأ واحد جديد.")
            for suffix in ("", "-wal", "-shm"):
                if os.path.exists(path + suffix):
                    os.replace(path + suffix, f"{path}.corrupt-{stamp}{suffix}")
            conn = cls._open_retrying(path, migrations, timeout)
        pd = cls(conn, folder, spec)
        pd.scans.purge_expired()  # فحوصات انمسحت والتطبيق تسكّر قبل ما يخلص وقت "تراجع"
        return pd

    @classmethod
    def _open_retrying(cls, path, migrations, timeout, attempts=3, pause=0.2):
        # الأغلاط المؤقتة (مقفول / ما انفتح) منعيد عليها كم مرة؛ غير هيك منرميها فوراً
        for i in range(attempts):
            try:
                return cls._open_checked(path, migrations, timeout)
            except sqlite3.OperationalError:
                if i == attempts - 1:
                    raise
                time.sleep(pause)

    @staticmethod
    def _open_checked(path, migrations, timeout=5.0):
        # isolation_level=None: منتحكم بالـ transactions بإيدنا (متل الموبايل)
        conn = sqlite3.connect(path, timeout=timeout, isolation_level=None, check_same_thread=False)
        try:
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA foreign_keys = ON")
            conn.execute("PRAGMA journal_mode = WAL")
            ok = conn.execute("PRAGMA quick_check").fetchone()[0]
            if ok != "ok":
                raise CorruptDatabaseError(f"quick_check: {ok}")
            try:
                migrate(conn, migrations)
            except sqlite3.DatabaseError as e:
                # الملف سليم بس التحديث ما زبط: ما منحطه على جنب (فيه بيانات المستخدم)، منوقف ومنقول ليش
                raise RuntimeError(f"Database upgrade failed: {e}") from e
            return conn
        except Exception:
            conn.close()
            raise

    def close(self):
        self.conn.close()

    @contextmanager
    def transaction(self):
        """كل الكتابات المتعلقة ببعض بتصير سوا أو ما بتصير أبداً (جوا transaction تانية: بتصير جزء منها)."""
        with self.lock:
            if self.conn.in_transaction:
                yield
                return
            self.conn.execute("BEGIN IMMEDIATE")
            try:
                yield
                self.conn.execute("COMMIT")
            except BaseException:
                self.conn.execute("ROLLBACK")
                raise

    # ------------------------------------------------------------ مساعدات SQL عامة
    def execute(self, sql, args=()):
        with self.lock:
            return self.conn.execute(sql, args)

    def select(self, sql, args=()):
        with self.lock:
            return [dict(r) for r in self.conn.execute(sql, args).fetchall()]

    def entity(self, table):
        return self.spec.entities[table]

    def key(self, table):
        return self.entity(table).key[0]

    def insert_row(self, table, row):
        check_row(self.entity(table), row)
        cols = list(row)
        self.execute(f"INSERT INTO {table} ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})",
                     [row[c] for c in cols])

    def update_row(self, table, row):
        """بيرجّع False إذا الصف مش موجود."""
        check_row(self.entity(table), row)
        key = self.key(table)
        cols = [c for c in row if c != key]
        cur = self.execute(f"UPDATE {table} SET {', '.join(f'{c} = ?' for c in cols)} WHERE {key} = ?",
                           [row[c] for c in cols] + [row[key]])
        return cur.rowcount > 0

    def row_by_id(self, table, id_):
        rows = self.select(f"SELECT * FROM {table} WHERE {self.key(table)} = ?", (id_,))
        return rows[0] if rows else None

    def integrity_problems(self):
        """مشاكل بالداتابيز أو بالصور (فاضية إذا كله تمام). صور ناقصة ما بتعتبر خراب: الواجهة بتعرض مكانها مربع."""
        out = []
        ic = [r[0] for r in self.conn.execute("PRAGMA integrity_check").fetchall()]
        if ic != ["ok"]:
            out += [f"integrity: {x}" for x in ic]
        for r in self.conn.execute("PRAGMA foreign_key_check").fetchall():
            out.append(f"foreign key: {r[0]} row {r[1]} -> {r[2]}")
        for p in sorted(self.images.referenced_paths()):
            if not os.path.exists(self.images.file(p)):
                out.append(f"missing image: {p}")
        return out


# ------------------------------------------------------------------ الصور
class ImageStore:
    """الصور بمجلد images/ والداتابيز فيها مسارها النسبي (images/<id>.jpg). الصورة وحدة ممكن يستعملها
    أكتر من سجل (الفحص، التقدّم، صورة النبتة)، فما بتنمسح إلا إذا ما حدا بيستعملها."""

    REFS_SQL = ("SELECT (SELECT COUNT(*) FROM plants WHERE image_path = :p)"
                " + (SELECT COUNT(*) FROM scans WHERE image_path = :p OR thermal_image_path = :p)"
                " + (SELECT COUNT(*) FROM plant_progress WHERE image_path = :p) AS n")

    def __init__(self, pd):
        self.pd = pd

    def file(self, rel):
        return os.path.join(self.pd.dir, *rel.split("/"))

    def save(self, data, name):
        rel = f"images/{name}"
        tmp = self.file(rel) + ".tmp"
        with open(tmp, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, self.file(rel))
        return rel

    def ref_count(self, rel):
        return self.pd.select(self.REFS_SQL, {"p": rel})[0]["n"]

    def referenced_paths(self):
        rows = self.pd.select("SELECT image_path p FROM plants UNION SELECT image_path FROM scans"
                              " UNION SELECT thermal_image_path FROM scans UNION SELECT image_path FROM plant_progress")
        return {r["p"] for r in rows if r["p"]}

    def delete_unreferenced(self, paths):
        """بيمسح الصور اللي ما عاد حدا بيستعملها."""
        for p in {p for p in paths if p}:
            if self.ref_count(p) > 0:
                continue
            try:
                os.remove(self.file(p))
            except FileNotFoundError:
                pass
            except OSError as e:
                print(f"⚠️ ما قدرت امسح {p}: {e}")  # منتركها لـ clean_orphans

    def clean_orphans(self):
        """صور بالمجلد ما إلها سجل (مثلاً التطبيق تسكّر بنص الحفظ). بيرجّع كم وحدة انمسحت."""
        refs = self.referenced_paths()
        n = 0
        folder = os.path.join(self.pd.dir, "images")
        for name in os.listdir(folder):
            rel = f"images/{name}"
            if rel in refs or not os.path.isfile(self.file(rel)):
                continue
            try:
                os.remove(self.file(rel))
                n += 1
            except OSError:
                pass
        return n


# ------------------------------------------------------------------ النباتات
class SpotTakenError(ValueError):
    """في شجرة تانية بهالمكان."""

    def __init__(self, other):
        super().__init__(f"Spot {other.field_code} is taken by {other.plant_id}")
        self.other = other


class PlantRepository(Repository):
    table, entity = "plants", Plant

    def _check_spot(self, p):
        """القطعة والصف والموقع سوا أو ولا شي، وما في شجرتين (من المزرعة) بنفس المكان."""
        p.block = normalize_block(p.block)
        parts = [p.block is not None, p.row_no is not None, p.position_no is not None]
        if any(parts) and not all(parts):
            raise ValueError("block, row and position go together")
        if p.field_code is None or p.archived_at is not None:
            return
        other = self.at_spot(p.block, p.row_no, p.position_no)
        if other is not None and other.plant_id != p.plant_id:
            raise SpotTakenError(other)

    def at_spot(self, block, row, pos):
        rs = self.pd.select("SELECT * FROM plants WHERE block = ? AND row_no = ? AND position_no = ? AND archived_at IS NULL"
                            " ORDER BY rowid LIMIT 1", (normalize_block(block), row, pos))
        return Plant.from_row(rs[0]) if rs else None

    def update(self, e):
        self._check_spot(e)
        return super().update(e)

    def set_confirmed(self, p, class_id):
        """المزارع أكّد التشخيص (رقم صنف)، أو None = شيل التأكيد."""
        p.confirmed_class = class_id or None
        p.confirmed_at = now() if p.confirmed_class else None
        return self.update(p)

    def all(self):
        """المفضّلة أول، وبعدين حسب آخر فحص."""
        return [Plant.from_row(r) for r in self.pd.select(
            "SELECT p.* FROM plants p LEFT JOIN (SELECT plant_id, MAX(scan_date) d FROM scans"
            " WHERE deleted_at IS NULL GROUP BY plant_id) s ON s.plant_id = p.plant_id WHERE p.archived_at IS NULL"
            " ORDER BY p.is_favorite DESC, COALESCE(s.d, p.date_added) DESC, p.name")]

    def delete(self, id_):
        """بيمسح النبتة مع فحوصاتها وعلاجاتها وتقدّمها وتذكيراتها (ON DELETE CASCADE)، والصور اللي ما عاد إلها لزوم."""
        with self.pd.transaction():
            paths = [r["p"] for r in self.pd.select(
                "SELECT image_path p FROM plants WHERE plant_id = :p UNION ALL SELECT image_path FROM scans WHERE plant_id = :p"
                " UNION ALL SELECT thermal_image_path FROM scans WHERE plant_id = :p"
                " UNION ALL SELECT image_path FROM plant_progress WHERE plant_id = :p", {"p": id_})]
            self.pd.execute("DELETE FROM plants WHERE plant_id = ?", (id_,))
            self.pd.images.delete_unreferenced(paths)

    def insert(self, e):
        """النبتة بتاخد أول رقم بعد آخر رقم بنوعها إذا ما إلها رقم."""
        with self.pd.transaction():
            if e.plant_no is None:
                e.plant_no = self.next_number(e.species)
            self._check_spot(e)
            return super().insert(e)

    def next_number(self, species):
        return (self.pd.select("SELECT MAX(plant_no) n FROM plants WHERE species = ? AND archived_at IS NULL", (species,))[0]["n"] or 0) + 1

    def of_species(self, species):
        """نباتات نوع واحد حسب رقمها."""
        return [Plant.from_row(r) for r in self.pd.select(
            "SELECT * FROM plants WHERE species = ? AND archived_at IS NULL ORDER BY plant_no IS NULL, plant_no, date_added, rowid", (species,))]

    def counts_by_species(self):
        return {r["species"]: r["n"] for r in self.pd.select("SELECT species, COUNT(*) n FROM plants WHERE archived_at IS NULL GROUP BY species")}

    def is_empty(self, id_):
        """ما إلها فحوصات ولا علاج ولا تقدّم ولا تذكيرات؟"""
        return self.pd.select(
            "SELECT (SELECT COUNT(*) FROM scans WHERE plant_id = :p) + (SELECT COUNT(*) FROM treatments WHERE plant_id = :p)"
            " + (SELECT COUNT(*) FROM plant_progress WHERE plant_id = :p) + (SELECT COUNT(*) FROM reminders WHERE plant_id = :p) n",
            {"p": id_})[0]["n"] == 0

    def set_count(self, species, count, name):
        """المزارع بيحدد قديش عنده من هالنوع: منضيف بالأرقام الجاية، أو منشيل آخر النباتات الفاضية بس.
        بيرجّع النباتات اللي ضلّت لأن فيها بيانات."""
        kept = []
        with self.pd.transaction():
            have = self.of_species(species)
            for _ in range(len(have), count):
                self.insert(Plant(name=name, species=species))
            extra = len(have) - count
            for p in reversed(have):
                if extra <= 0:
                    break
                if self.is_empty(p.plant_id):
                    self.delete(p.plant_id)
                else:
                    kept.append(p)
                extra -= 1
        return kept

    def latest_of_species(self, species):
        rows = self.pd.select(
            "SELECT p.* FROM plants p LEFT JOIN scans s ON s.plant_id = p.plant_id AND s.deleted_at IS NULL"
            " WHERE p.species = ? AND p.archived_at IS NULL GROUP BY p.plant_id ORDER BY COALESCE(MAX(s.scan_date), p.date_added) DESC, p.rowid DESC LIMIT 1",
            (species,))
        return Plant.from_row(rows[0]) if rows else None

    def archived(self):
        """نباتات الأرشيف (من قبل ما تتجهّز المزرعة)."""
        return [Plant.from_row(r) for r in self.pd.select(
            "SELECT * FROM plants WHERE archived_at IS NOT NULL ORDER BY species, plant_no, rowid")]

    def archive(self, ids):
        """هالنباتات بتروح عالأرشيف مع فحوصاتها (ما بينمسح شي)، وتذكيراتها بتوقف."""
        when = now()
        with self.pd.transaction():
            for id_ in ids:
                p = self.get(id_)
                if p is None or p.archived_at is not None:
                    continue
                p.archived_at = when
                self.update(p)
                for r in self.pd.reminders.for_plant(id_):
                    if r.is_enabled:
                        r.is_enabled = False
                        self.pd.reminders.update(r)

    def for_species(self, species, name):
        """النبتة اللي بينحفظ فيها فحص جديد من هالنوع: آخر وحدة من نفس النوع، أو وحدة جديدة باسم name."""
        with self.pd.transaction():
            return self.latest_of_species(species) or self.insert(Plant(name=name, species=species))

    def display_image(self, p):
        """صورة النبتة: اللي اخترتها، أو صورة آخر فحص."""
        if p.image_path:
            return p.image_path
        rows = self.pd.select("SELECT image_path FROM scans WHERE plant_id = ? AND deleted_at IS NULL"
                              " ORDER BY scan_date DESC, rowid DESC LIMIT 1", (p.plant_id,))
        return rows[0]["image_path"] if rows else None


# ------------------------------------------------------------------ الفحوصات
class FarmRepository(Repository):
    table, entity = "farm_profile", FarmProfile

    def get(self, id_=None):
        """المزرعة (آخر وحدة انعدّلت)، أو None إذا لسا ما تجهّزت."""
        if id_ is not None:
            return super().get(id_)
        rows = self.pd.select("SELECT * FROM farm_profile ORDER BY updated_at DESC LIMIT 1")
        return FarmProfile.from_row(rows[0]) if rows else None

    def save(self, f):
        f.updated_at = now()
        if self.pd.row_by_id("farm_profile", f.profile_id) is None:
            self.pd.insert_row("farm_profile", f.to_row())
        else:
            self.pd.update_row("farm_profile", f.to_row())
        return f

    def set_up(self, farmer_name, counts, old_plant_ids, kind_name, farm_name=None):
        """تجهيز المزرعة: النباتات القديمة بالأرشيف، ونباتات المزرعة بالعدد اللي حدّده المزارع لكل نوع،
        وبينحفظ الحساب. كله سوا أو ولا شي."""
        with self.pd.transaction():
            self.pd.plants.archive(old_plant_ids)
            for sp, n in counts.items():
                self.pd.plants.set_count(sp, n, kind_name(sp))
            f = self.get() or FarmProfile(farmer_name=farmer_name)
            f.farmer_name = farmer_name.strip()
            f.farm_name = (farm_name or "").strip() or None
            return self.save(f)


class ScanRepository(Repository):
    table, entity = "scans", Scan

    def _predictions(self, scan_id):
        return [(r["class_id"], r["probability"]) for r in self.pd.select(
            "SELECT class_id, probability FROM scan_predictions WHERE scan_id = ? ORDER BY rank", (scan_id,))]

    def _from_row(self, r):
        preds = self._predictions(r["scan_id"]) or [(r["disease_name"], r["confidence_score"])]
        return Scan.from_row(r, preds)

    def _query(self, where, args=(), limit=""):
        return [self._from_row(r) for r in self.pd.select(
            f"SELECT * FROM scans WHERE {where} ORDER BY scan_date DESC, rowid DESC {limit}", args)]

    def get(self, id_):
        """حتى لو مستني "تراجع"."""
        r = self.pd.row_by_id("scans", id_)
        return None if r is None else self._from_row(r)

    def all(self):
        """سجل الفحوصات: الأحدث أول، بدون اللي انمسحوا."""
        return self._query("deleted_at IS NULL")

    def for_plant(self, plant_id):
        return self._query("deleted_at IS NULL AND plant_id = ?", (plant_id,))

    def latest(self):
        rows = self._query("deleted_at IS NULL", (), "LIMIT 1")
        return rows[0] if rows else None

    def _write_predictions(self, s):
        self.pd.execute("DELETE FROM scan_predictions WHERE scan_id = ?", (s.scan_id,))
        for row in s.prediction_rows():
            self.pd.insert_row("scan_predictions", row)

    def _fit(self, s):
        """النتيجة حسب نوع النبتة اللي انحفظ فيها الفحص (entities.apply_plant_species)."""
        plant = self.pd.plants.get(s.plant_id)
        if plant is not None:
            apply_plant_species(s, plant.species)

    def insert(self, s):
        with self.pd.transaction():
            self._fit(s)
            self.pd.insert_row("scans", s.to_row())
            self._write_predictions(s)
        return s

    def create(self, build, jpeg):
        """فحص جديد مع صورته. build(scan_id, image_path) → Scan. الصورة بتنكتب أول، فإذا الحفظ ما زبط بتنمسح."""
        from .entities import new_id
        sid = new_id()
        rel = self.pd.images.save(jpeg, f"{sid}.jpg")
        try:
            return self.insert(build(sid, rel))
        except Exception:
            self.pd.images.delete_unreferenced([rel])
            raise

    def update(self, s):
        s.updated_at = now()
        with self.pd.transaction():
            self._fit(s)
            if not self.pd.update_row("scans", s.to_row()):
                raise LookupError(f"No scan {s.scan_id}")
            self._write_predictions(s)
        return s

    def replace(self, old, build, jpeg):
        """بدّل فحص بنتيجة أحدث لنفس الصورة (صور إضافية): نفس الرقم، صورة جديدة. build(image_path) → Scan."""
        rel = self.pd.images.save(jpeg, f"{old.scan_id}-{int(time.time() * 1000)}.jpg")
        with self.pd.transaction():
            s = self.update(build(rel))
            self.pd.images.delete_unreferenced([old.image_path])
        return s

    def delete(self, id_):
        """مسح نهائي فوري (مع الصور اللي ما حدا تاني بيستعملها). النبتة بتضل."""
        with self.pd.transaction():
            s = self.get(id_)
            if s is None:
                return
            self.pd.execute("DELETE FROM scans WHERE scan_id = ?", (id_,))
            self.pd.images.delete_unreferenced([s.image_path, s.thermal_image_path])

    def mark_deleted(self, id_, at=None):
        """مسح مع "تراجع": الفحص بيختفي من السجل فوراً، بس الصف والصور بيضلّوا لحد purge."""
        self.pd.execute("UPDATE scans SET deleted_at = ? WHERE scan_id = ? AND deleted_at IS NULL", (ts(at or now()), id_))

    def restore(self, id_):
        """"تراجع": نفس الرقم، الصورة، المعلومات ومكانه بالسجل (الترتيب حسب وقت الفحص)."""
        return self.pd.execute("UPDATE scans SET deleted_at = NULL WHERE scan_id = ?", (id_,)).rowcount > 0

    def purge(self, id_):
        """خلص وقت "تراجع": منمسحه نهائياً (إلا إذا رجع)."""
        if self.pd.select("SELECT 1 FROM scans WHERE scan_id = ? AND deleted_at IS NOT NULL", (id_,)):
            self.delete(id_)

    def pending_deletes(self):
        return self._query("deleted_at IS NOT NULL")

    def purge_expired(self, older_than=None, when=None):
        """بيمسح كل الفحوصات اللي خلص وقت "تراجع" تبعها (افتراضياً كلها). بيرجّع كم واحد."""
        cutoff = ts((when or now()) - (older_than or timedelta(0)))
        ids = [r["scan_id"] for r in self.pd.select(
            "SELECT scan_id FROM scans WHERE deleted_at IS NOT NULL AND deleted_at <= ?", (cutoff,))]
        for i in ids:
            self.delete(i)
        return len(ids)

    def clear(self):
        """بيمسح كل السجل (النباتات بتضل)."""
        with self.pd.transaction():
            for s in self._query("1"):
                self.delete(s.scan_id)


# ------------------------------------------------------------------ العلاج
class TreatmentRepository(Repository):
    table, entity = "treatments", Treatment

    def _list(self, where, args=()):
        return [Treatment.from_row(r) for r in self.pd.select(
            f"SELECT * FROM treatments WHERE {where} ORDER BY status IN ('pending', 'in_progress') DESC, start_date DESC", args)]

    def all(self):
        """النشطة أول، وبعدين الأحدث."""
        return self._list("1")

    def for_plant(self, plant_id):
        return self._list("plant_id = ?", (plant_id,))

    def for_scan(self, scan_id):
        return self._list("scan_id = ?", (scan_id,))

    def delete(self, id_):
        with self.pd.transaction():
            t = self.get(id_)
            self.pd.execute("DELETE FROM treatments WHERE treatment_id = ?", (id_,))
            if t and t.scan_id:
                self._sync_scan_status(t.scan_id)

    def tasks(self, treatment_id):
        return [TreatmentTask.from_row(r) for r in self.pd.select(
            "SELECT * FROM treatment_tasks WHERE treatment_id = ? ORDER BY sort_order, rowid", (treatment_id,))]

    def get_task(self, task_id):
        r = self.pd.row_by_id("treatment_tasks", task_id)
        return None if r is None else TreatmentTask.from_row(r)

    def add_task(self, task):
        with self.pd.transaction():
            self.pd.insert_row("treatment_tasks", task.to_row())
            self._refresh_status(task.treatment_id)
        return task

    def update_task(self, task):
        task.updated_at = now()
        with self.pd.transaction():
            if not self.pd.update_row("treatment_tasks", task.to_row()):
                raise LookupError(f"No task {task.task_id}")
            self._refresh_status(task.treatment_id)
        return task

    def delete_task(self, task):
        with self.pd.transaction():
            self.pd.execute("DELETE FROM treatment_tasks WHERE task_id = ?", (task.task_id,))
            self._refresh_status(task.treatment_id)

    def set_task_done(self, task, done):
        task.is_completed = bool(done)
        task.completed_at = now() if done else None
        return self.update_task(task)

    def start_from_scan(self, scan, name, steps, rescan_title, description=None, rescan_days=7):
        """خطة علاج من فحص: المهام بالترتيب، و"افحص مرة تانية" بعد rescan_days يوم مع تذكير. الفحص بيصير "عم يتعالج"."""
        return self.create_plan(scan.plant_id, name, steps, description=description, rescan_title=rescan_title,
                                rescan_days=rescan_days, scan_id=scan.scan_id)

    def create_plan(self, plant_id, name, steps, description=None, rescan_title=None, rescan_days=7, scan_id=None):
        """خطة علاج لنبتة (من فحص أو يدوية): المهام بالترتيب، ومع rescan_title مهمة "افحص مرة تانية" بعد
        rescan_days يوم مع تذكير. إذا في فحص، بيصير "عم يتعالج"."""
        name = (name or "").strip()
        steps = [s.strip() for s in steps if s and s.strip()]
        if not name:
            raise ValueError("A treatment plan needs a name")
        t = Treatment(plant_id=plant_id, scan_id=scan_id, treatment_name=name, description=description)
        due = date_only(now()) + timedelta(days=rescan_days or 0)
        with self.pd.transaction():
            self.insert(t)
            for i, s in enumerate(steps):
                self.pd.insert_row("treatment_tasks", TreatmentTask(treatment_id=t.treatment_id, title=s, sort_order=i).to_row())
            if rescan_title:
                self.pd.insert_row("treatment_tasks", TreatmentTask(treatment_id=t.treatment_id, title=rescan_title,
                                                                    due_date=due, sort_order=len(steps)).to_row())
                self.pd.reminders.insert(Reminder(plant_id=plant_id, treatment_id=t.treatment_id, title=rescan_title,
                                                  reminder_type="re_scan", scheduled_at=due))
            if scan_id:
                self._sync_scan_status(scan_id)
        return self.get(t.treatment_id)

    def add_step(self, treatment_id, title, due_days=None):
        """مهمة جديدة بآخر الخطة (due_days: بعد كم يوم من اليوم، أو بلا موعد)."""
        title = (title or "").strip()
        if not title:
            raise ValueError("A task needs a title")
        tasks = self.tasks(treatment_id)
        due = date_only(now()) + timedelta(days=int(due_days)) if due_days not in (None, "") else None
        return self.add_task(TreatmentTask(treatment_id=treatment_id, title=title, due_date=due,
                                           sort_order=max((x.sort_order for x in tasks), default=-1) + 1))

    def set_status(self, t, status):
        """بيغيّر الحالة يدوياً (مثلاً إلغاء)، وبيحدّث حالة الفحص المرتبط."""
        t.status = status
        if status == "completed" and t.end_date is None:
            t.end_date = now()
        with self.pd.transaction():
            self.update(t)
            if t.scan_id:
                self._sync_scan_status(t.scan_id)
        return t

    def _refresh_status(self, treatment_id):
        """الحالة من المهام: ولا وحدة خالصة = pending، بعضها = in_progress، كلها = completed. الملغاة بتضل ملغاة."""
        t = self.get(treatment_id)
        if t is None or t.status == "cancelled":
            return
        tasks = self.tasks(treatment_id)
        done = sum(x.is_completed for x in tasks)
        status = "pending" if not tasks or done == 0 else ("completed" if done == len(tasks) else "in_progress")
        if status == t.status:
            return
        t.status = status
        if status == "completed" and t.end_date is None:
            t.end_date = now()
        self.update(t)
        if t.scan_id:
            self._sync_scan_status(t.scan_id)

    def _sync_scan_status(self, scan_id):
        """حالة الفحص المريض من علاجاته: في علاج نشط = treating، كلها خلصت = resolved، غير هيك active."""
        s = self.pd.scans.get(scan_id)
        if s is None or s.status in ("healthy", "uncertain"):
            return
        ts_ = [t for t in self.for_scan(scan_id) if t.status != "cancelled"]
        if any(t.is_active for t in ts_):
            status = "treating"
        elif ts_ and all(t.status == "completed" for t in ts_):
            status = "resolved"
        else:
            status = "active"
        if status != s.status:
            s.status = status
            self.pd.scans.update(s)


# ------------------------------------------------------------------ التقدّم
class ProgressRepository(Repository):
    table, entity = "plant_progress", PlantProgress

    def _list(self, where, args=()):
        return [PlantProgress.from_row(r) for r in self.pd.select(
            f"SELECT * FROM plant_progress WHERE {where} ORDER BY record_date, rowid", args)]

    def all(self):
        return self._list("1")

    def for_plant(self, plant_id):
        """الأقدم أول (للمقارنة مع الوقت)."""
        return self._list("plant_id = ?", (plant_id,))

    def delete(self, id_):
        with self.pd.transaction():
            p = self.get(id_)
            self.pd.execute("DELETE FROM plant_progress WHERE progress_id = ?", (id_,))
            if p:
                self.pd.images.delete_unreferenced([p.image_path])

    def add_from_scan(self, s, notes=None):
        """بيحفظ فحص كنقطة بسجل التقدّم: نفس الصورة (مشتركة، ما بتنسخ) ونفس علامة الصحة."""
        return self.insert(PlantProgress(plant_id=s.plant_id, scan_id=s.scan_id, image_path=s.image_path,
                                         record_date=s.scan_date, notes=notes,
                                         health_score=None if s.status == "uncertain" else round(s.health_score, 1)))

    def add_photo(self, plant_id, jpeg, health_score=None, notes=None):
        p = PlantProgress(plant_id=plant_id, health_score=health_score, notes=notes)
        rel = self.pd.images.save(jpeg, f"{p.progress_id}.jpg")
        p.image_path = rel
        try:
            return self.insert(p)
        except Exception:
            self.pd.images.delete_unreferenced([rel])
            raise


# ------------------------------------------------------------------ التذكيرات
class ReminderRepository(Repository):
    table, entity = "reminders", Reminder

    def _list(self, where, args=()):
        return [Reminder.from_row(r) for r in self.pd.select(
            f"SELECT * FROM reminders WHERE {where} ORDER BY is_enabled DESC, scheduled_at, rowid", args)]

    def all(self):
        return self._list("1")

    def for_plant(self, plant_id):
        return self._list("plant_id = ?", (plant_id,))

    def due_within(self, days, when=None):
        """المفعّلة اللي موعدها خلال days يوم (مع المتأخرة)."""
        return [r for r in self._list("is_enabled = 1") if r.days_left(when) <= days]

    def snooze(self, r, days=1, when=None):
        """بيأجّل التذكير: الموعد الجاي بعد days يوم من اليوم."""
        r.scheduled_at = date_only(when or now()) + timedelta(days=max(1, int(days)))
        r.is_enabled = True
        return self.update(r)

    def mark_done(self, r, when=None):
        """خلص: إذا بيتكرر، الموعد الجاي بعد كم يوم من اليوم؛ إذا لأ، بيتوقف."""
        t = when or now()
        r.last_triggered_at = t
        if r.every_days:
            r.scheduled_at = date_only(t) + timedelta(days=r.every_days)
        else:
            r.is_enabled = False
        return self.update(r)


# ------------------------------------------------------------------ الإحصائيات
class StatsRepository:
    """كل الأرقام بتنحسب من الداتابيز وقت الطلب (stats_queries.json، نفس استعلامات الموبايل)."""

    def __init__(self, pd):
        self.pd = pd

    def _count(self, name):
        return self.pd.select(self.pd.spec.queries[name])[0]["n"]

    def dashboard(self, recent=10, trend_days=14, diseases=5):
        q = self.pd.spec.queries
        return {
            "total_plants": self._count("total_plants"),
            "total_scans": self._count("total_scans"),
            "healthy_plants": self._count("healthy_plants"),
            "plants_with_active_diagnoses": self._count("plants_with_active_diagnoses"),
            "active_treatments": self._count("active_treatments"),
            "completed_treatments": self._count("completed_treatments"),
            "recent_scans": [self.pd.scans.get(r["scan_id"]) for r in self.pd.select(q["recent_scans"], (recent,))],
            "health_trend": list(reversed(self.pd.select(q["health_trend"], (trend_days,)))),
            "disease_frequency": self.pd.select(q["disease_frequency"], (diseases,)),
        }

    def plant_trend(self, plant_id):
        """صحة نبتة وحدة مع الوقت (الأقدم أول)."""
        return self.pd.select(self.pd.spec.queries["plant_health_trend"], (plant_id,))

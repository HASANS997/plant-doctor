"""
تعريف الكيانات (db/entities.json)، التحقق من الصفوف قبل الكتابة، وتشغيل الـ migrations (db/migrations/NNN_*.sql).
نفس الملفات ونفس القواعد بالموبايل (lib/data/schema.dart). db/ بيجي من الموبايل بـ sync_phone_texts.py.
"""
import glob
import json
import os
import re
from dataclasses import dataclass

DB_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "db")

UUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")
TS_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$")


class ValidationError(ValueError):
    """صف ما بيمشي مع entities.json."""

    def __init__(self, table, errors):
        super().__init__(f"Invalid {table}: {'; '.join(errors)}")
        self.table = table
        self.errors = errors


@dataclass
class EntitySpec:
    table: str
    key: list
    fields: dict  # name → dict من entities.json


@dataclass
class SchemaSpec:
    version: int
    undo_seconds: int
    entities: dict
    sync_tables: list
    queries: dict

    @classmethod
    def load(cls, db_dir=DB_DIR):
        with open(os.path.join(db_dir, "entities.json"), encoding="utf-8") as f:
            j = json.load(f)
        with open(os.path.join(db_dir, "stats_queries.json"), encoding="utf-8") as f:
            q = json.load(f)
        entities = {name: EntitySpec(name, e["key"] if isinstance(e["key"], list) else [e["key"]], e["fields"])
                    for name, e in j["entities"].items()}
        spec = cls(j["schema_version"], j["undo_seconds"], entities, j["sync_tables"],
                   {k: v for k, v in q.items() if not k.startswith("_")})
        spec.cloud = j.get("cloud", {})  # إعدادات المزامنة السحابية (cloud_sync.py)
        return spec


def load_migrations(db_dir=DB_DIR):
    """[(رقم, SQL)] بالترتيب."""
    out = []
    for path in sorted(glob.glob(os.path.join(db_dir, "migrations", "*.sql"))):
        version = int(re.match(r"(\d+)_", os.path.basename(path)).group(1))
        with open(path, encoding="utf-8") as f:
            out.append((version, f.read()))
    return out


def validate_row(spec, row):
    """الأخطاء بالصف (فاضية إذا كله تمام)."""
    errors = [f"unknown field {k}" for k in row if k not in spec.fields]
    for name, f in spec.fields.items():
        v = row.get(name)
        if v is None:
            if f.get("required"):
                errors.append(f"{name} is required")
            continue
        t = f["type"]

        def bad(why, name=name):
            errors.append(f"{name} {why}")

        if t == "uuid" and not (isinstance(v, str) and UUID_RE.match(v)):
            bad("must be a lowercase UUID")
        elif t == "timestamp" and not (isinstance(v, str) and TS_RE.match(v)):
            bad("must be a UTC timestamp")
        elif t == "path" and not (isinstance(v, str) and v and not v.startswith("/") and "\\" not in v and ".." not in v):
            bad("must be a relative path with / separators")
        elif t == "bool" and (v not in (0, 1) or isinstance(v, float)):
            bad("must be 0 or 1")
        elif t == "int" and (not isinstance(v, int) or isinstance(v, bool)):
            bad("must be an integer")
        elif t == "real" and (not isinstance(v, (int, float)) or isinstance(v, bool)):
            bad("must be a number")
        elif t == "text" and not isinstance(v, str):
            bad("must be text")
        if isinstance(v, str):
            n = len(v.strip()) if t == "text" else len(v)
            if "min_length" in f and n < f["min_length"]:
                bad("is too short")
            if "max_length" in f and len(v) > f["max_length"]:
                bad(f"is too long (max {f['max_length']})")
            if "enum" in f and v not in f["enum"]:
                bad(f"must be one of {', '.join(f['enum'])}")
            if "pattern" in f and not re.search(f["pattern"], v):
                bad("has an invalid format")
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            if "min" in f and v < f["min"]:
                bad(f"must be >= {f['min']}")
            if "max" in f and v > f["max"]:
                bad(f"must be <= {f['max']}")
        other = f.get("not_before")
        if other and isinstance(v, str) and isinstance(row.get(other), str) and v < row[other]:
            bad(f"must not be before {other}")
    return errors


def check_row(spec, row):
    errors = validate_row(spec, row)
    if errors:
        raise ValidationError(spec.table, errors)


def migrate(conn, migrations):
    """بيشغّل اللي ما اشتغل لسا، كل وحدة بـ transaction. بيرجّع النسخة الأخيرة.
    إذا الداتابيز أحدث من التطبيق منرفض نكتب عليها."""
    current = conn.execute("PRAGMA user_version").fetchone()[0]
    latest = max((v for v, _ in migrations), default=0)
    if current > latest:
        raise RuntimeError(f"Database schema v{current} is newer than this app (v{latest}). Update the app.")
    for version, sql in sorted(migrations):
        if version <= current:
            continue
        # executescript بيعمل COMMIT قبل ما يبلّش، فمنحط BEGIN جوا السكربت نفسه
        try:
            conn.executescript(f"BEGIN;\n{sql}\nPRAGMA user_version = {int(version)};\nCOMMIT;")
        except Exception:
            if conn.in_transaction:
                conn.execute("ROLLBACK")
            raise
        current = version
    return current

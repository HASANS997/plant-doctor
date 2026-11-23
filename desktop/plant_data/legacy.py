"""
نقل سجل الفحوصات القديم (scan_history/history.json + صورها) للداتابيز المشتركة، مرة وحدة.
الملفات القديمة ما بتنمسح: history.json بيصير history.json.imported والصور بتنسخ.
الأرقام الجديدة UUID v5 من الرقم القديم، فإذا انعاد النقل ما بيتكرر شي (نفس القاعدة بالموبايل).
"""
import json
import os
import shutil
import uuid
from datetime import datetime

from .entities import Plant, Scan, Reminder, every_days_rule, species_of

# namespace ثابت للأرقام المحوّلة (نفسه بـ lib/data/legacy_import.dart)
LEGACY_NAMESPACE = uuid.UUID("0f3d8a52-6c1e-4b7a-9d2f-5e8c1a7b3d40")

LEGACY_REMINDER_TYPES = {"water": "watering", "fertilize": "fertilizing", "treat": "treatment", "check": "re_scan"}


def legacy_id(kind, old_id):
    return str(uuid.uuid5(LEGACY_NAMESPACE, f"{kind}:{old_id}"))


def _time(s):
    d = datetime.fromisoformat(s)
    return d if d.tzinfo else d.astimezone()  # بدون منطقة زمنية = وقت محلي


def import_legacy(pd, history_dir, plant_name, reminders_file=None, reminder_title=None):
    """plant_name(species) → اسم النبتة الجديدة. بيرجّع {"scans", "reminders", "skipped"}."""
    report = {"scans": 0, "reminders": 0, "skipped": 0}
    path = os.path.join(history_dir, "history.json")
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as f:
                records = json.load(f)
        except (OSError, ValueError):
            records = []  # ملف خربان: ما في شي ننقله
        for rec in reversed(records if isinstance(records, list) else []):  # الأقدم أول
            try:
                if _import_scan(pd, rec, history_dir, plant_name):
                    report["scans"] += 1
            except Exception as e:  # سجل خربان ما بيوقف الباقي
                report["skipped"] += 1
                print(f"⚠️ ما قدرت انقل فحص قديم: {e}")
        os.replace(path, path + ".imported")
    if reminders_file and os.path.exists(reminders_file):
        try:
            with open(reminders_file, encoding="utf-8") as f:
                items = json.load(f)
        except (OSError, ValueError):
            items = []
        for item in items if isinstance(items, list) else []:
            try:
                if _import_reminder(pd, item, plant_name, reminder_title):
                    report["reminders"] += 1
            except Exception:
                report["skipped"] += 1
        os.replace(reminders_file, reminders_file + ".imported")
    return report


def _import_scan(pd, rec, history_dir, plant_name):
    old = rec["id"]
    sid = legacy_id("scan", old)
    if pd.scans.get(sid):
        return False
    preds = [(t["id"], min(1.0, max(0.0, float(t["p"])))) for t in rec["top"]]
    if not preds:
        return False
    when = _time(rec["time"])
    species = species_of(preds[0][0])
    with pd.transaction():
        plant = pd.plants.latest_of_species(species) or pd.plants.insert(
            Plant(name=plant_name(species), species=species, date_added=when))
        rel = f"images/{sid}.jpg"
        src = os.path.join(history_dir, f"{old}.jpg")
        if os.path.exists(src) and not os.path.exists(pd.images.file(rel)):
            shutil.copyfile(src, pd.images.file(rel))
        ratio = rec.get("plantRatio")
        pd.scans.insert(Scan(
            scan_id=sid, plant_id=plant.plant_id, scan_date=when, image_path=rel, predictions=preds,
            plant_ratio=None if ratio is None else min(1.0, max(0.0, float(ratio))),
            looks_like_leaf=bool(rec.get("leaf", True)),
            photo_count=max(1, int(rec.get("photos", 1))), agree_count=max(0, int(rec.get("agree", 1))),
            model_ms=rec.get("modelMs"), total_ms=rec.get("totalMs"), device=rec.get("device") or None,
            image_hash=rec.get("img") or None, session_hash=rec.get("main") or None, updated_at=when))
    return True


def _import_reminder(pd, item, plant_name, reminder_title):
    rid = legacy_id("reminder", item["id"])
    if pd.reminders.get(rid):
        return False
    rtype = LEGACY_REMINDER_TYPES.get(item.get("type"), "re_scan")
    species = item.get("plantId")
    every = item.get("everyDays")
    with pd.transaction():
        plant = None
        if species:
            plant = pd.plants.latest_of_species(species) or pd.plants.insert(Plant(name=plant_name(species), species=species))
        pd.reminders.insert(Reminder(
            reminder_id=rid, plant_id=plant.plant_id if plant else None,
            title=reminder_title(rtype) if reminder_title else rtype, reminder_type=rtype,
            scheduled_at=_time(item["nextDue"]), repeat_rule=every_days_rule(every) if every and every >= 1 else None))
    return True

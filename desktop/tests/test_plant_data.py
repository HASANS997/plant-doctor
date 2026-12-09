"""
طبقة البيانات المشتركة على الكمبيوتر (نفس اختبارات test/data_layer_test.dart بالموبايل).

    python -m unittest discover -s tests -v
"""
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import unittest
from unittest import mock
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from plant_data import (Plant, PlantDoctorDb, PlantProgress, Reminder, Scan, SchemaSpec, Treatment,  # noqa: E402
                        TreatmentTask, ValidationError, every_days_rule, load_migrations, merge_from, new_id, now,
                        parse_ts, ts, validate_row)
from plant_data.entities import date_only  # noqa: E402
from plant_data.legacy import import_legacy, legacy_id  # noqa: E402

JPEG = b"\xff\xd8\xff\xe0fake-jpeg"


def add_plant(pd, species, name=None):
    return pd.plants.insert(Plant(name=name or species, species=species))


def add_scan(pd, plant, class_id, p=0.9, at=None, leaf=True, more=()):
    return pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=plant.plant_id, image_path=rel,
                                                 scan_date=at or now(), predictions=[(class_id, p), *more],
                                                 looks_like_leaf=leaf), JPEG)


def local(*a):
    return datetime(*a).astimezone()


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pd_data")
        self.pd = PlantDoctorDb.open(os.path.join(self.tmp, "a"))

    def tearDown(self):
        self.pd.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def reopen(self, name="a"):
        self.pd.close()
        self.pd = PlantDoctorDb.open(os.path.join(self.tmp, name))


class SchemaTest(Base):
    def test_tables_and_columns_match_entities_json(self):
        spec = SchemaSpec.load()
        for e in spec.entities.values():
            cols = {r["name"]: r for r in self.pd.select(f"PRAGMA table_info({e.table})")}
            self.assertEqual(set(cols), set(e.fields), e.table)
            for name, f in e.fields.items():
                c = cols[name]
                self.assertEqual(c["notnull"] == 1 or c["pk"] > 0, bool(f.get("required")), f"{e.table}.{name}")
                want = {"int": "INTEGER", "bool": "INTEGER", "real": "REAL"}.get(f["type"], "TEXT")
                self.assertEqual(c["type"], want, f"{e.table}.{name}")
            fks = {r["from"]: r for r in self.pd.select(f"PRAGMA foreign_key_list({e.table})")}
            refs = {n: f for n, f in e.fields.items() if "references" in f}
            self.assertEqual(set(fks), set(refs), e.table)
            for n, f in refs.items():
                self.assertEqual(fks[n]["table"], f["references"])
                self.assertEqual(fks[n]["on_delete"], "CASCADE" if f["on_delete"] == "cascade" else "SET NULL")
        self.assertEqual(self.pd.conn.execute("PRAGMA user_version").fetchone()[0], spec.version)

    def test_entity_classes_cover_every_column(self):
        spec = SchemaSpec.load()
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___healthy")
        t = Treatment(plant_id=p.plant_id, treatment_name="x")
        for obj in (p, s, t, TreatmentTask(treatment_id=t.treatment_id, title="x"), PlantProgress(plant_id=p.plant_id),
                    Reminder(title="x", reminder_type="watering", scheduled_at=now())):
            self.assertEqual(set(obj.to_row()), set(spec.entities[obj.TABLE].fields), obj.TABLE)

    def test_shared_files_match_the_phone_app(self):
        phone = "/mnt/c/Users/Owner/AndroidStudioProjects/plant_doctor/assets/db"
        if not os.path.isdir(phone):
            self.skipTest("phone project not found")
        here = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "db")
        for name in ["entities.json", "stats_queries.json"] + [f"migrations/{n}" for n in os.listdir(f"{phone}/migrations")]:
            with open(f"{phone}/{name}", "rb") as a, open(f"{here}/{name}", "rb") as b:
                self.assertEqual(a.read(), b.read(), f"{name}: run python sync_phone_texts.py")

    def test_migrations_run_once_and_keep_data(self):
        add_plant(self.pd, "Tomato")
        self.reopen()
        self.assertEqual(len(self.pd.plants.all()), 1)
        self.assertEqual([v for v, _ in load_migrations()], list(range(1, len(load_migrations()) + 1)))

    def test_a_database_from_a_newer_app_is_not_touched(self):
        self.pd.conn.execute("PRAGMA user_version = 99")
        self.pd.close()
        with self.assertRaises(RuntimeError):
            PlantDoctorDb.open(os.path.join(self.tmp, "a"))
        self.pd = PlantDoctorDb.open(os.path.join(self.tmp, "b"))

    def test_a_corrupt_file_is_moved_aside(self):
        d = os.path.join(self.tmp, "c")
        os.makedirs(d)
        with open(os.path.join(d, "plant_doctor.db"), "w") as f:
            f.write("this is not a database")
        self.pd.close()
        self.pd = PlantDoctorDb.open(d)
        self.assertEqual(self.pd.plants.all(), [])
        self.assertTrue(any(".corrupt-" in n for n in os.listdir(d)))


    def _assert_kept(self, folder, plant_name):
        names = os.listdir(folder)
        self.assertIn("plant_doctor.db", names)
        self.assertFalse(any(".corrupt-" in n for n in names), names)
        self.pd = PlantDoctorDb.open(folder)
        self.assertEqual([p.name for p in self.pd.plants.all()], [plant_name])

    def test_a_locked_database_is_not_moved_aside(self):
        # برنامج تاني (نافذة تانية، backup…) ماسك الملف: لازم نرمي الغلط وما نلمس الملف
        add_plant(self.pd, "Tomato", "Keep me")
        self.pd.close()
        folder = os.path.join(self.tmp, "a")
        holder = sqlite3.connect(os.path.join(folder, "plant_doctor.db"), isolation_level=None)
        try:
            holder.execute("PRAGMA locking_mode = EXCLUSIVE")
            holder.execute("BEGIN EXCLUSIVE")
            holder.execute("UPDATE plants SET name = name")
            with self.assertRaises(sqlite3.OperationalError):
                PlantDoctorDb.open(folder, timeout=0.05)
            self.assertFalse(any(".corrupt-" in n for n in os.listdir(folder)))
        finally:
            holder.close()
        self._assert_kept(folder, "Keep me")

    def test_an_open_error_is_not_mistaken_for_corruption(self):
        # متل اللي صار على /mnt/c: "unable to open database file" لما عملية تانية فاتحة الملف
        add_plant(self.pd, "Tomato", "Keep me")
        self.pd.close()
        folder = os.path.join(self.tmp, "a")
        err = sqlite3.OperationalError("unable to open database file")
        with mock.patch.object(PlantDoctorDb, "_open_checked", side_effect=err) as opened:
            with self.assertRaises(sqlite3.OperationalError):
                PlantDoctorDb.open(folder)
        self.assertGreater(opened.call_count, 1)  # جرّب كم مرة قبل ما يستسلم
        self._assert_kept(folder, "Keep me")

    def test_only_real_corruption_counts(self):
        from plant_data.repository import CorruptDatabaseError, is_corruption
        self.assertTrue(is_corruption(CorruptDatabaseError("quick_check: x")))
        self.assertFalse(is_corruption(sqlite3.OperationalError("database is locked")))
        self.assertFalse(is_corruption(sqlite3.OperationalError("unable to open database file")))


class ValidationTest(Base):
    def test_rejects_bad_rows(self):
        spec = SchemaSpec.load().entities
        row = {**Plant(name="Basil", species="Basil").to_row(), "plant_id": "X1", "name": "  ", "date_added": "2026-10-31",
               "colour": "g"}
        e = "|".join(validate_row(spec["plants"], row))
        for part in ("plant_id", "name", "date_added", "unknown field colour"):
            self.assertIn(part, e)
        p = add_plant(self.pd, "Tomato")
        s = Scan(plant_id=p.plant_id, image_path="images/x.jpg", predictions=[("Tomato___healthy", 0.9)])
        bad = {**s.to_row(), "confidence_score": 1.5, "status": "great", "image_path": "/abs/x.jpg"}
        e = "|".join(validate_row(spec["scans"], bad))
        for part in ("confidence_score", "status", "image_path"):
            self.assertIn(part, e)
        with self.assertRaises(ValidationError):
            self.pd.insert_row("scans", bad)
        with self.assertRaises(ValidationError):
            self.pd.treatments.insert(Treatment(plant_id=p.plant_id, treatment_name="x", start_date=local(2026, 10, 2),
                                                end_date=local(2026, 10, 1)))
        with self.assertRaises(ValidationError):
            self.pd.reminders.insert(Reminder(title="x", reminder_type="watering", scheduled_at=now(), repeat_rule="weekly"))

    def test_the_database_itself_refuses_what_slips_past(self):
        p = add_plant(self.pd, "Tomato")
        with self.assertRaises(sqlite3.IntegrityError):
            self.pd.execute("UPDATE plants SET is_favorite = 7 WHERE plant_id = ?", (p.plant_id,))
        with self.assertRaises(sqlite3.IntegrityError):
            self.pd.execute("INSERT INTO scans (scan_id, plant_id, scan_date, image_path, disease_name, confidence_score,"
                            " severity, status, updated_at) VALUES ('x', 'nope', 'd', 'p', 'c', 0.5, 'low', 'active', 'u')")

    def test_timestamps(self):
        self.assertEqual(ts(datetime(2026, 10, 31, 14, 3, 22, 123456, tzinfo=timezone.utc)), "2026-10-31T14:03:22.123Z")
        d = local(2026, 1, 2, 3, 4, 5, 6000)
        self.assertEqual(parse_ts(ts(d)), d)


class CrudTest(Base):
    def test_plants(self):
        p = add_plant(self.pd, "Tomato", "Balcony tomato")
        p.location, p.is_favorite, p.notes = "Balcony", True, "May"
        self.pd.plants.update(p)
        back = self.pd.plants.get(p.plant_id)
        self.assertEqual((back.name, back.location, back.is_favorite, back.notes), ("Balcony tomato", "Balcony", True, "May"))
        self.pd.plants.delete(p.plant_id)
        self.assertIsNone(self.pd.plants.get(p.plant_id))

    def test_scans(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight", 0.8, more=[("Tomato___healthy", 0.15), ("Potato___Late_blight", 0.05)])
        back = self.pd.scans.get(s.scan_id)
        self.assertEqual([c for c, _ in back.predictions], ["Tomato___Late_blight", "Tomato___healthy", "Potato___Late_blight"])
        self.assertEqual((back.status, back.severity), ("active", "high"))
        self.assertAlmostEqual(back.health_score, 15)
        back.diagnosis_notes = "spots"
        self.pd.scans.update(back)
        self.assertEqual(self.pd.scans.get(s.scan_id).diagnosis_notes, "spots")
        self.pd.scans.delete(s.scan_id)
        self.assertIsNone(self.pd.scans.get(s.scan_id))
        self.assertFalse(os.path.exists(self.pd.images.file(s.image_path)))
        self.assertIsNotNone(self.pd.plants.get(p.plant_id), "deleting a scan keeps its plant")

    def test_treatments_tasks_progress_reminders(self):
        p = add_plant(self.pd, "Tomato")
        t = self.pd.treatments.insert(Treatment(plant_id=p.plant_id, treatment_name="Neem"))
        task = self.pd.treatments.add_task(TreatmentTask(treatment_id=t.treatment_id, title="Spray"))
        task.description = "Every 7 days"
        self.pd.treatments.update_task(task)
        self.assertEqual(self.pd.treatments.tasks(t.treatment_id)[0].description, "Every 7 days")
        self.pd.treatments.delete_task(task)
        self.assertEqual(self.pd.treatments.tasks(t.treatment_id), [])
        self.pd.treatments.delete(t.treatment_id)
        self.assertIsNone(self.pd.treatments.get(t.treatment_id))

        pr = self.pd.progress.add_photo(p.plant_id, JPEG, health_score=80)
        pr.health_score = 85
        self.pd.progress.update(pr)
        self.assertEqual(self.pd.progress.for_plant(p.plant_id)[0].health_score, 85)
        self.pd.progress.delete(pr.progress_id)
        self.assertFalse(os.path.exists(self.pd.images.file(pr.image_path)))

        r = self.pd.reminders.insert(Reminder(plant_id=p.plant_id, title="Water", reminder_type="watering",
                                              scheduled_at=local(2026, 11, 1), repeat_rule=every_days_rule(3)))
        self.assertEqual(self.pd.reminders.get(r.reminder_id).every_days, 3)
        self.assertEqual(r.days_left(local(2026, 10, 30, 23)), 2)
        self.pd.reminders.mark_done(r, local(2026, 11, 1, 9))
        self.assertEqual(date_only(self.pd.reminders.get(r.reminder_id).scheduled_at), local(2026, 11, 4))
        once = self.pd.reminders.insert(Reminder(title="Re-scan", reminder_type="re_scan", scheduled_at=now()))
        self.pd.reminders.mark_done(once)
        self.assertFalse(self.pd.reminders.get(once.reminder_id).is_enabled)
        self.pd.reminders.delete(r.reminder_id)
        self.assertIsNone(self.pd.reminders.get(r.reminder_id))

    def test_deleting_a_plant_cascades_and_leaves_tombstones(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        t = self.pd.treatments.start_from_scan(s, "x", ["a"], "again")
        self.pd.progress.add_from_scan(s)
        self.pd.plants.delete(p.plant_id)
        for table in ("scans", "scan_predictions", "treatments", "treatment_tasks", "plant_progress", "reminders"):
            self.assertEqual(self.pd.select(f"SELECT COUNT(*) n FROM {table}")[0]["n"], 0, table)
        tombs = {f"{r['table_name']}:{r['record_id']}" for r in self.pd.select("SELECT * FROM deleted_records")}
        self.assertTrue({f"plants:{p.plant_id}", f"scans:{s.scan_id}", f"treatments:{t.treatment_id}"} <= tombs)


class UndoTest(Base):
    def test_undo_restores_id_image_and_place(self):
        p = add_plant(self.pd, "Tomato")
        add_scan(self.pd, p, "Tomato___healthy", at=local(2026, 10, 1))
        s = add_scan(self.pd, p, "Tomato___Late_blight", at=local(2026, 10, 2))
        add_scan(self.pd, p, "Tomato___healthy", at=local(2026, 10, 3))
        before = [x.scan_id for x in self.pd.scans.all()]
        self.pd.scans.mark_deleted(s.scan_id)
        self.assertNotIn(s.scan_id, [x.scan_id for x in self.pd.scans.all()])
        self.assertEqual(self.pd.stats.dashboard()["total_scans"], 2)
        self.assertTrue(self.pd.scans.restore(s.scan_id))
        self.assertEqual([x.scan_id for x in self.pd.scans.all()], before)
        self.pd.scans.purge(s.scan_id)
        self.assertIsNotNone(self.pd.scans.get(s.scan_id))

    def test_expired_scans_are_deleted_with_their_files(self):
        p = add_plant(self.pd, "Tomato")
        a, b = add_scan(self.pd, p, "Tomato___healthy"), add_scan(self.pd, p, "Tomato___healthy")
        t = now()
        self.pd.scans.mark_deleted(a.scan_id, t - timedelta(seconds=10))
        self.pd.scans.mark_deleted(b.scan_id, t)
        self.assertEqual(self.pd.scans.purge_expired(timedelta(seconds=self.pd.undo_seconds), t), 1)
        self.assertIsNone(self.pd.scans.get(a.scan_id))
        self.assertFalse(os.path.exists(self.pd.images.file(a.image_path)))
        self.assertIsNotNone(self.pd.scans.get(b.scan_id))
        self.reopen()  # التطبيق تسكّر بوقت "تراجع"
        self.assertIsNone(self.pd.scans.get(b.scan_id))
        self.assertIsNotNone(self.pd.plants.get(p.plant_id))

    def test_shared_images_are_kept(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        pr = self.pd.progress.add_from_scan(s)
        self.pd.scans.mark_deleted(s.scan_id)
        self.pd.scans.purge(s.scan_id)
        self.assertTrue(os.path.exists(self.pd.images.file(s.image_path)))
        self.assertIsNone(self.pd.progress.get(pr.progress_id).scan_id)
        self.pd.progress.delete(pr.progress_id)
        self.assertFalse(os.path.exists(self.pd.images.file(s.image_path)))


class TreatmentFlowTest(Base):
    def test_statuses_follow_tasks(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        t = self.pd.treatments.start_from_scan(s, "Treat", ["Remove leaves", "Spray"], "Scan again")
        self.assertEqual((t.status, self.pd.scans.get(s.scan_id).status), ("pending", "treating"))
        tasks = self.pd.treatments.tasks(t.treatment_id)
        self.assertEqual([x.title for x in tasks], ["Remove leaves", "Spray", "Scan again"])
        r = self.pd.reminders.for_plant(p.plant_id)[0]
        self.assertEqual((r.reminder_type, r.treatment_id), ("re_scan", t.treatment_id))
        self.pd.treatments.set_task_done(tasks[0], True)
        self.assertEqual(self.pd.treatments.get(t.treatment_id).status, "in_progress")
        for x in self.pd.treatments.tasks(t.treatment_id):
            self.pd.treatments.set_task_done(x, True)
        self.assertEqual(self.pd.treatments.get(t.treatment_id).status, "completed")
        self.assertEqual(self.pd.scans.get(s.scan_id).status, "resolved")
        self.pd.treatments.set_status(self.pd.treatments.get(t.treatment_id), "cancelled")
        self.assertEqual(self.pd.scans.get(s.scan_id).status, "active")
        self.pd.treatments.delete(t.treatment_id)
        self.assertIsNone(self.pd.reminders.get(r.reminder_id).treatment_id)


class PlantSpeciesTest(Base):
    """النتيجة بتتبع نوع النبتة اللي انحفظ فيها الفحص (fit_to_species، نفس الموبايل)."""
    PEACH_ON_TOMATO = [("Peach___Bacterial_spot", 0.36), ("Tomato___Septoria_leaf_spot", 0.24),
                       ("Apple___Cedar_apple_rust", 0.20)]

    def scan_on(self, plant, preds, leaf=True):
        return self.pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=plant.plant_id, image_path=rel,
                                                          predictions=preds, looks_like_leaf=leaf), JPEG)

    def test_best_guess_of_the_plant_type_wins(self):
        tomato = add_plant(self.pd, "Tomato")
        s = self.pd.scans.get(self.scan_on(tomato, self.PEACH_ON_TOMATO).scan_id)
        self.assertEqual(s.disease_name, "Tomato___Septoria_leaf_spot")
        self.assertEqual(s.status, "active")
        self.assertTrue(s.adjusted)
        self.assertEqual(s.model_top, ("Peach___Bacterial_spot", 0.36))
        self.assertEqual(len(s.predictions), 3)  # ما في شي انحذف

    def test_no_guess_of_the_plant_type_is_uncertain(self):
        grape = add_plant(self.pd, "Grape")
        s = self.pd.scans.get(self.scan_on(grape, self.PEACH_ON_TOMATO).scan_id)
        self.assertEqual(s.disease_name, "Peach___Bacterial_spot")  # ترتيب الموديل بيضل
        self.assertEqual(s.status, "uncertain")

    def test_moving_a_scan_refits_both_ways(self):
        peach, tomato = add_plant(self.pd, "Peach"), add_plant(self.pd, "Tomato")
        s = self.scan_on(peach, self.PEACH_ON_TOMATO)
        self.assertFalse(self.pd.scans.get(s.scan_id).adjusted)
        s.plant_id = tomato.plant_id
        self.pd.scans.update(s)
        self.assertEqual(self.pd.scans.get(s.scan_id).disease_name, "Tomato___Septoria_leaf_spot")
        s.plant_id = peach.plant_id
        self.pd.scans.update(s)
        back = self.pd.scans.get(s.scan_id)
        self.assertEqual((back.disease_name, back.adjusted), ("Peach___Bacterial_spot", False))

    def test_treating_and_not_a_leaf_keep_their_status(self):
        tomato, grape = add_plant(self.pd, "Tomato"), add_plant(self.pd, "Grape")
        s = add_scan(self.pd, tomato, "Tomato___Late_blight")
        self.pd.treatments.start_from_scan(s, "Treat", ["Spray"], "Scan again")
        s = self.pd.scans.get(s.scan_id)
        s.plant_id = grape.plant_id
        self.pd.scans.update(s)
        self.assertEqual(self.pd.scans.get(s.scan_id).status, "treating")
        leafless = self.pd.scans.get(self.scan_on(tomato, self.PEACH_ON_TOMATO, leaf=False).scan_id)
        self.assertEqual(leafless.status, "uncertain")

    def test_healthy_guess_of_the_plant_type(self):
        apple = add_plant(self.pd, "Apple")
        s = self.pd.scans.get(self.scan_on(apple, [("Peach___healthy", 0.5), ("Apple___healthy", 0.3)]).scan_id)
        self.assertEqual((s.disease_name, s.status), ("Apple___healthy", "healthy"))


class FieldLayoutTest(Base):
    """مكان الشجرة بالأرض، الصنف والتشخيص المؤكّد (schema v5)، نفس field_layout_test.dart."""

    def test_spot_variety_confirmed_roundtrip(self):
        from plant_data.entities import field_code, normalize_block
        self.assertEqual(field_code("B", 3, 12), "B-03-12")
        self.assertEqual(normalize_block(" b 2 "), "B2")
        p = add_plant(self.pd, "Apple")
        p.block, p.row_no, p.position_no, p.variety = "b", 3, 12, "Golden"
        self.pd.plants.update(p)
        self.pd.plants.set_confirmed(p, "Apple___Apple_scab")
        back = self.pd.plants.get(p.plant_id)
        self.assertEqual(back.field_code, "B-03-12")
        self.assertEqual(back.variety, "Golden")
        self.assertEqual(back.confirmed_class, "Apple___Apple_scab")
        self.assertIsNotNone(back.confirmed_at)

    def test_one_tree_per_spot(self):
        from plant_data.repository import SpotTakenError
        a, b = add_plant(self.pd, "Apple"), add_plant(self.pd, "Apple")
        a.block, a.row_no, a.position_no = "A", 1, 1
        self.pd.plants.update(a)
        b.block, b.row_no, b.position_no = "A", 1, 1
        with self.assertRaises(SpotTakenError):
            self.pd.plants.update(b)
        b.row_no = None
        with self.assertRaises(ValueError):
            self.pd.plants.update(b)


class StatsTest(Base):
    def test_dashboard(self):
        tomato, apple, grape = (add_plant(self.pd, s) for s in ("Tomato", "Apple", "Grape"))
        add_plant(self.pd, "Corn")
        add_scan(self.pd, tomato, "Tomato___Late_blight", at=local(2026, 10, 1))
        add_scan(self.pd, tomato, "Tomato___healthy", 0.8, at=local(2026, 10, 5))
        apple_scan = add_scan(self.pd, apple, "Apple___Apple_scab", at=local(2026, 10, 6))
        add_scan(self.pd, apple, "Apple___healthy", at=local(2026, 10, 7), leaf=False)
        add_scan(self.pd, grape, "Grape___Black_rot", at=local(2026, 10, 7))
        t = self.pd.treatments.start_from_scan(apple_scan, "x", ["a"], "again")
        self.pd.treatments.insert(Treatment(plant_id=grape.plant_id, treatment_name="old", status="completed",
                                            start_date=local(2026, 1, 1)))
        st = self.pd.stats.dashboard(recent=3)
        self.assertEqual((st["total_plants"], st["total_scans"], st["healthy_plants"], st["plants_with_active_diagnoses"],
                          st["active_treatments"], st["completed_treatments"]), (4, 5, 1, 2, 1, 1))
        self.assertEqual(len(st["recent_scans"]), 3)
        self.assertEqual({d["disease_name"]: d["n"] for d in st["disease_frequency"]},
                         {"Tomato___Late_blight": 1, "Apple___Apple_scab": 1, "Grape___Black_rot": 1})
        self.assertEqual([round(d["avg_health"]) for d in self.pd.stats.plant_trend(tomato.plant_id)], [0, 80])
        for x in self.pd.treatments.tasks(t.treatment_id):
            self.pd.treatments.set_task_done(x, True)
        st = self.pd.stats.dashboard()
        self.assertEqual((st["healthy_plants"], st["plants_with_active_diagnoses"], st["active_treatments"],
                          st["completed_treatments"]), (2, 1, 0, 2))


class IntegrityAndLegacyTest(Base):
    def test_missing_images_reported_orphans_cleaned(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___healthy")
        self.assertEqual(self.pd.integrity_problems(), [])
        os.remove(self.pd.images.file(s.image_path))
        self.assertEqual(self.pd.integrity_problems(), [f"missing image: {s.image_path}"])
        self.pd.images.save(JPEG, "stray.jpg")
        self.assertEqual(self.pd.images.clean_orphans(), 1)

    def test_old_scan_history_moves_in_once(self):
        hist = os.path.join(self.tmp, "scan_history")
        os.makedirs(hist)
        with open(os.path.join(hist, "20261022-161227-140546.jpg"), "wb") as f:
            f.write(JPEG)
        recs = [
            {"id": "20261022-162832-229803", "time": "2026-10-22T16:28:32", "top": [{"id": "Apple___Apple_scab", "p": 0.9},
             {"id": "Apple___healthy", "p": 0.05}], "plantRatio": 0.79, "leaf": True, "modelMs": 164.3, "totalMs": 175.7,
             "device": "GPU", "img": "2b83", "main": "6cc0", "photos": 2, "agree": 2},
            {"id": "20261022-161227-140546", "time": "2026-10-22T16:12:27", "top": [{"id": "Apple___healthy", "p": 0.95}],
             "plantRatio": 0.6},
            {"id": "broken"},
        ]
        with open(os.path.join(hist, "history.json"), "w") as f:
            json.dump(recs, f)
        r = import_legacy(self.pd, hist, lambda s: f"My {s}")
        self.assertEqual(r, {"scans": 2, "reminders": 0, "skipped": 1})
        plants = self.pd.plants.all()
        self.assertEqual([p.name for p in plants], ["My Apple"])
        scans = self.pd.scans.all()
        self.assertEqual([s.disease_name for s in scans], ["Apple___Apple_scab", "Apple___healthy"])
        self.assertEqual((scans[0].scan_id, scans[0].photo_count, scans[0].device),
                         (legacy_id("scan", "20261022-162832-229803"), 2, "GPU"))
        self.assertTrue(os.path.exists(self.pd.images.file(scans[1].image_path)))
        self.assertTrue(os.path.exists(os.path.join(hist, "history.json.imported")))
        self.assertTrue(os.path.exists(os.path.join(hist, "20261022-161227-140546.jpg")))
        self.assertEqual(import_legacy(self.pd, hist, str), {"scans": 0, "reminders": 0, "skipped": 0})


class MergeTest(Base):
    def test_newer_wins_deletions_travel_images_copied(self):
        other = PlantDoctorDb.open(os.path.join(self.tmp, "b"))
        p = add_plant(self.pd, "Tomato", "Tomato A")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        r = merge_from(other, self.pd.dir)
        self.assertEqual((r["inserted"], r["images_copied"]), (2, 1))
        self.assertEqual(other.scans.get(s.scan_id).predictions, [("Tomato___Late_blight", 0.9)])
        there = other.plants.get(p.plant_id)
        there.name = "Tomato B"
        other.plants.update(there)
        self.assertEqual(merge_from(self.pd, other.dir)["updated"], 1)
        self.assertEqual(self.pd.plants.get(p.plant_id).name, "Tomato B")
        here = self.pd.plants.get(p.plant_id)
        here.name = "Tomato C"
        self.pd.plants.update(here)
        other.execute("UPDATE plants SET notes = 'stale', updated_at = '2000-01-01T00:00:00.000Z' WHERE plant_id = ?",
                      (p.plant_id,))
        merge_from(self.pd, other.dir)
        self.assertEqual(self.pd.plants.get(p.plant_id).name, "Tomato C")
        other.scans.delete(s.scan_id)
        self.assertEqual(merge_from(self.pd, other.dir)["deleted"], 1)
        self.assertIsNone(self.pd.scans.get(s.scan_id))
        self.assertIsNotNone(self.pd.plants.get(p.plant_id))
        other.close()

    def test_missing_parent_is_skipped(self):
        other = PlantDoctorDb.open(os.path.join(self.tmp, "b"))
        p = add_plant(other, "Tomato")
        merge_from(self.pd, other.dir)
        self.pd.plants.delete(p.plant_id)
        add_scan(other, other.plants.get(p.plant_id), "Tomato___healthy")
        other.execute("UPDATE plants SET updated_at = '2000-01-01T00:00:00.000Z' WHERE plant_id = ?", (p.plant_id,))
        self.assertEqual(merge_from(self.pd, other.dir)["skipped"], 1)
        self.assertEqual(self.pd.scans.all(), [])
        self.assertEqual(self.pd.integrity_problems(), [])
        other.close()


if __name__ == "__main__":
    unittest.main()

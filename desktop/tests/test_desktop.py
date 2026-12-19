"""
مزايا الكمبيوتر: خطط العلاج اليدوية وخطواتها، تأجيل التذكيرات، الأرقام (insights)، الاقتراحات الذكية،
وتقارير PDF.

    python -m unittest tests.test_desktop -v
"""
import os
import shutil
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone

import cv2
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import notify  # noqa: E402
import reports  # noqa: E402
import ui_style  # noqa: E402
from plant_data import Plant, PlantDoctorDb, Reminder, Scan, every_days_rule, insights, now  # noqa: E402
from plant_data.entities import date_only  # noqa: E402

ok, buf = cv2.imencode(".jpg", np.full((64, 64, 3), (40, 160, 60), np.uint8))
JPEG = buf.tobytes()
TEXTS = ui_style.PhoneTexts(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "phone_texts.json"))


def add_plant(pd, species, name=None, **kw):
    return pd.plants.insert(Plant(name=name or species, species=species, **kw))


def add_scan(pd, plant, class_id, p=0.9, at=None, leaf=True, more=()):
    return pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=plant.plant_id, image_path=rel,
                                                 scan_date=at or now(), predictions=[(class_id, p), *more],
                                                 looks_like_leaf=leaf), JPEG)


def dtype(class_id):
    return None if class_id.endswith("___healthy") else "fungus"


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pd_desk")
        self.pd = PlantDoctorDb.open(os.path.join(self.tmp, "a"))

    def tearDown(self):
        self.pd.close()
        shutil.rmtree(self.tmp, ignore_errors=True)


class TreatmentPlanTest(Base):
    def test_manual_plan_with_steps_and_rescan(self):
        p = add_plant(self.pd, "Tomato")
        t = self.pd.treatments.create_plan(p.plant_id, "  Copper spray ", ["Remove leaves", "", " Spray "],
                                           rescan_title="Scan again", rescan_days=5)
        self.assertEqual(t.treatment_name, "Copper spray")
        self.assertIsNone(t.scan_id)
        self.assertEqual([x.title for x in self.pd.treatments.tasks(t.treatment_id)], ["Remove leaves", "Spray", "Scan again"])
        rem = [r for r in self.pd.reminders.for_plant(p.plant_id) if r.reminder_type == "re_scan"]
        self.assertEqual(len(rem), 1)
        self.assertEqual(rem[0].days_left(), 5)

    def test_plan_from_sick_scan_marks_scan_treating(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        self.pd.treatments.create_plan(p.plant_id, "Plan", ["A"], scan_id=s.scan_id)
        self.assertEqual(self.pd.scans.get(s.scan_id).status, "treating")

    def test_plan_without_name_is_refused(self):
        p = add_plant(self.pd, "Tomato")
        with self.assertRaises(ValueError):
            self.pd.treatments.create_plan(p.plant_id, "  ", ["A"])
        self.assertEqual(self.pd.treatments.for_plant(p.plant_id), [])

    def test_add_step_goes_last_and_reopens_completed_plan(self):
        p = add_plant(self.pd, "Tomato")
        t = self.pd.treatments.create_plan(p.plant_id, "Plan", ["A"])
        self.pd.treatments.set_task_done(self.pd.treatments.tasks(t.treatment_id)[0], True)
        self.assertEqual(self.pd.treatments.get(t.treatment_id).status, "completed")
        step = self.pd.treatments.add_step(t.treatment_id, "B", 3)
        self.assertEqual([x.title for x in self.pd.treatments.tasks(t.treatment_id)], ["A", "B"])
        self.assertEqual((date_only(step.due_date) - date_only(now())).days, 3)
        self.assertEqual(self.pd.treatments.get(t.treatment_id).status, "in_progress")
        with self.assertRaises(ValueError):
            self.pd.treatments.add_step(t.treatment_id, " ")

    def test_progress_and_recovery(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight", 0.8, at=now() - timedelta(days=3),
                     more=[("Tomato___healthy", 0.2)])
        t = self.pd.treatments.start_from_scan(s, "Plan", ["A", "B"], "Again")
        g = insights.treatment_progress(self.pd, t)
        self.assertEqual((g["done"], g["total"], g["pct"]), (0, 3, 0))
        self.assertEqual(g["start_health"], 20.0)
        self.assertIsNone(g["latest_health"])
        add_scan(self.pd, p, "Tomato___healthy", 0.9, more=[("Tomato___Late_blight", 0.1)])
        self.pd.treatments.set_task_done(self.pd.treatments.tasks(t.treatment_id)[0], True)
        g = insights.treatment_progress(self.pd, self.pd.treatments.get(t.treatment_id))
        self.assertEqual((g["done"], g["pct"], g["latest_health"]), (1, 33, 90.0))


class ReminderTest(Base):
    def test_snooze_moves_to_tomorrow_and_reenables(self):
        p = add_plant(self.pd, "Tomato")
        r = self.pd.reminders.insert(Reminder(plant_id=p.plant_id, title="Water", reminder_type="watering",
                                              scheduled_at=date_only(now()) - timedelta(days=2), is_enabled=False))
        self.pd.reminders.snooze(r)
        r = self.pd.reminders.get(r.reminder_id)
        self.assertEqual(r.days_left(), 1)
        self.assertTrue(r.is_enabled)

    def test_agenda_lists_overdue_first_with_plant_names(self):
        p = add_plant(self.pd, "Tomato", "Big tomato")
        for d, title in ((3, "Later"), (-1, "Late"), (10, "Far")):
            self.pd.reminders.insert(Reminder(plant_id=p.plant_id, title=title, reminder_type="watering",
                                              scheduled_at=date_only(now()) + timedelta(days=d)))
        a = insights.agenda(self.pd, 7)
        self.assertEqual([(x["reminder"].title, x["plant"], x["days_left"]) for x in a],
                         [("Late", "Big tomato", -1), ("Later", "Big tomato", 3)])


class SmartReminderTest(Base):
    JULY = datetime(2026, 7, 15, 12).astimezone()
    JAN = datetime(2026, 1, 15, 12).astimezone()

    def keys(self, plant, when=None):
        return {s.key: s for s in insights.suggestions(self.pd, plant.plant_id, dtype, when)}

    def test_new_plant_gets_check_water_and_feed(self):
        p = add_plant(self.pd, "Tomato")
        s = self.keys(p, self.JULY)
        self.assertEqual(set(s), {"check", "water", "feed"})
        self.assertEqual(s["water"].every_days, 1)  # بندورة كل يومين، وبالصيف أقرب
        self.assertEqual(self.keys(p, self.JAN)["water"].every_days, 4)
        self.assertEqual(s["check"].reason, "smartWhyNeverScanned")

    def test_sick_plant_gets_treatment_not_feeding(self):
        p = add_plant(self.pd, "Tomato")
        add_scan(self.pd, p, "Tomato___Late_blight")
        s = self.keys(p)
        self.assertIn("treat", s)
        self.assertNotIn("feed", s)
        self.assertNotIn("check", s)  # انفحصت هلق
        self.assertEqual(s["treat"].every_days, 7)

    def test_existing_reminders_are_not_suggested_again(self):
        p = add_plant(self.pd, "Tomato")
        add_scan(self.pd, p, "Tomato___Late_blight")
        for sug in insights.suggestions(self.pd, p.plant_id, dtype):
            insights.apply_suggestion(self.pd, p.plant_id, sug, sug.reminder_type)
        self.assertEqual(insights.suggestions(self.pd, p.plant_id, dtype), [])
        water = [r for r in self.pd.reminders.for_plant(p.plant_id) if r.reminder_type == "watering"][0]
        self.assertEqual(water.repeat_rule, every_days_rule(water.every_days))

    def test_resolved_plant_gets_a_confirmation_check(self):
        p = add_plant(self.pd, "Tomato")
        s = add_scan(self.pd, p, "Tomato___Late_blight")
        t = self.pd.treatments.start_from_scan(s, "Plan", ["A"], "Again")
        for r in self.pd.reminders.for_plant(p.plant_id):
            self.pd.reminders.delete(r.reminder_id)
        for x in self.pd.treatments.tasks(t.treatment_id):
            self.pd.treatments.set_task_done(x, True)
        self.assertEqual(self.pd.scans.get(s.scan_id).status, "resolved")
        self.assertEqual(self.keys(p)["confirm"].start_in_days, 7)

    def test_old_scan_needs_a_check(self):
        p = add_plant(self.pd, "Tomato")
        add_scan(self.pd, p, "Tomato___healthy", at=now() - timedelta(days=20))
        self.assertEqual(self.keys(p)["check"].reason, "smartWhyNotScanned")


class OverviewTest(Base):
    def test_overview_states_and_health(self):
        a = add_plant(self.pd, "Tomato", "A")
        b = add_plant(self.pd, "Potato", "B")
        add_plant(self.pd, "Grape", "C")
        add_scan(self.pd, a, "Tomato___healthy", 0.8)
        add_scan(self.pd, b, "Potato___Early_blight", 0.7, more=[("Potato___healthy", 0.3)])
        add_scan(self.pd, b, "Potato___Early_blight", 0.5, leaf=False)  # مش ورقة: ما بتغيّر الحالة
        ov = insights.plant_overview(self.pd)
        by = {o["plant"].name: o for o in ov}
        self.assertEqual({k: v["state"] for k, v in by.items()}, {"A": "healthy", "B": "sick", "C": "unknown"})
        self.assertEqual(insights.state_counts(ov), {"healthy": 1, "sick": 1, "unknown": 1})
        self.assertEqual(insights.overall_health(ov), 55)
        self.assertEqual(insights.monthly_scans(self.pd)[-1]["sick"], 1)

    def test_day_labels_add_the_time_only_for_same_day_points(self):
        d = datetime(2026, 12, 3, 12, 0, tzinfo=timezone.utc)
        one, two, three = insights.day_labels([d, d + timedelta(days=3), d + timedelta(days=3, minutes=5)])
        self.assertEqual(one, "2026-12-03")
        self.assertTrue(two.startswith("2026-12-06 ") and three.startswith("2026-12-06 ") and two != three)

    def test_recovery_series_mixes_scans_and_progress_photos(self):
        p = add_plant(self.pd, "Tomato")
        add_scan(self.pd, p, "Tomato___Late_blight", 0.9, at=now() - timedelta(days=5), more=[("Tomato___healthy", 0.1)])
        self.pd.progress.add_photo(p.plant_id, JPEG, health_score=60, notes="better")
        self.pd.progress.add_photo(p.plant_id, JPEG)  # بدون علامة: مش بالرسمة
        pts = insights.recovery_series(self.pd, p.plant_id)
        self.assertEqual([(x["source"], x["health"]) for x in pts], [("scan", 10.0), ("progress", 60.0)])


class NotifyTest(Base):
    """إشعارات التذكيرات: إشعار واحد باليوم بعد الساعة 9، للمهام اللي موعدها اليوم أو متأخرة (لأسبوع)."""

    def setUp(self):
        super().setUp()
        self.shown = []
        self.n = notify.Notifier(self.pd, TEXTS, lang="en", show=lambda t, b: self.shown.append((t, b)) or True)

    def rem(self, days, plant=None, enabled=True):
        return self.pd.reminders.insert(Reminder(title="x", reminder_type="watering", is_enabled=enabled,
                                                 plant_id=plant.plant_id if plant else None,
                                                 scheduled_at=date_only(now()) + timedelta(days=days)))

    def test_off_by_default_and_nothing_without_bell(self):
        self.rem(0)
        self.assertFalse(self.n.enabled)
        self.assertFalse(self.n.check(datetime.combine(date_only(now()), datetime.min.time()).replace(hour=10)))
        self.assertEqual(self.shown, [])

    def test_once_a_day_after_nine_with_plant_names(self):
        p = add_plant(self.pd, "Tomato", name="Balcony tomato")
        self.rem(0, p)
        self.rem(-2)
        self.rem(3)                 # بعدين
        self.rem(-10)               # متأخر كتير
        self.rem(0, enabled=False)  # موقّف
        self.n.toggle("en", check_now=False)
        self.shown.clear()          # إشعار التأكيد
        today = datetime.combine(date_only(now()), datetime.min.time())
        self.assertFalse(self.n.check(today.replace(hour=8)))
        self.assertTrue(self.n.check(today.replace(hour=10)))
        title, body = self.shown[-1]
        self.assertIn("2", title)
        self.assertIn("Balcony tomato", body)
        self.assertIn("⚠️", body)
        self.assertFalse(self.n.check(today.replace(hour=15)))  # مرة وحدة باليوم
        # الإعداد محفوظ
        again = notify.Notifier(self.pd, TEXTS, show=lambda t, b: True)
        self.assertTrue(again.enabled)
        self.assertEqual(again.settings["last_day"], today.strftime("%Y-%m-%d"))

    def test_toggle_off(self):
        self.n.toggle("en", check_now=False)
        self.assertIn("off", self.n.toggle("en", check_now=False).lower())
        self.assertFalse(self.n.enabled)


class HistoryFilterTest(Base):
    """فلتر السجل بالكمبيوتر: حسب النبتة (مع العدد) وحسب المرض عند هالنبتة."""

    def test_filter_by_plant_and_disease_with_counts(self):
        import app
        t1 = add_plant(self.pd, "Tomato", name="Tomato 1")
        t2 = add_plant(self.pd, "Tomato", name="Tomato 2")
        add_scan(self.pd, t1, "Tomato___Early_blight")
        add_scan(self.pd, t1, "Tomato___Early_blight")
        add_scan(self.pd, t1, "Tomato___healthy")
        add_scan(self.pd, t2, "Tomato___Late_blight")
        tx = lambda lg, k: TEXTS(lg, k)  # noqa: E731
        every = self.pd.scans.all()
        plants, diseases, sel = app.filter_choices(self.pd, every, t1.plant_id, "en", tx)
        labels = dict((v, l) for l, v in plants)
        self.assertIn("(4)", labels[app.ALL])
        self.assertIn("Tomato #1", labels[t1.plant_id])
        self.assertIn("(3)", labels[t1.plant_id])
        self.assertIn("(1)", labels[t2.plant_id])
        self.assertEqual(sel, t1.plant_id)
        # أمراض Tomato 1 بس: لفحة مبكرة مرتين (أول)، وسليمة مرة
        self.assertEqual([v for _, v in diseases], [app.ALL, "Tomato___Early_blight", "Tomato___healthy"])
        self.assertIn("(2)", diseases[1][0])
        self.assertEqual(len(app.filter_scans(every, t1.plant_id, "Tomato___Early_blight")), 2)
        self.assertEqual(len(app.filter_scans(every, app.ALL, "Tomato___Late_blight")), 1)
        # نبتة انمسحت فحوصاتها: الفلتر بيرجع للكل
        self.assertEqual(app.filter_choices(self.pd, every, "missing", "en", tx)[2], app.ALL)


class PlantNumberTest(Base):
    """كل نبتة إلها رقم بنوعها (تفاح #1، #2...)، والمزارع بيحدد قديش عنده من كل نوع."""

    def test_numbers_titles_and_counts(self):
        from plant_data.entities import plant_title
        a1 = add_plant(self.pd, "Apple")
        a2 = add_plant(self.pd, "Apple", name="By the well")
        self.assertEqual((a1.plant_no, a2.plant_no, add_plant(self.pd, "Tomato").plant_no), (1, 2, 1))
        self.assertEqual(plant_title(a1, "Apple", ("تفاح", "Apple", "Elma")), "Apple #1")
        self.assertEqual(plant_title(a2, "تفاح", ("تفاح", "Apple", "Elma")), "تفاح #2 · By the well")
        self.assertEqual(self.pd.plants.set_count("Apple", 4, "Apple"), [])
        self.assertEqual([p.plant_no for p in self.pd.plants.of_species("Apple")], [1, 2, 3, 4])
        add_scan(self.pd, self.pd.plants.of_species("Apple")[3], "Apple___healthy")
        kept = self.pd.plants.set_count("Apple", 2, "Apple")
        self.assertEqual([p.plant_no for p in kept], [4])
        self.assertEqual([p.plant_no for p in self.pd.plants.of_species("Apple")], [1, 2, 4])
        self.assertEqual(self.pd.plants.counts_by_species(), {"Apple": 3, "Tomato": 1})


class ReportTest(Base):
    def make(self):
        p = add_plant(self.pd, "Tomato", "بندورة الحديقة", location="Garden", notes="south side")
        s = add_scan(self.pd, p, "Tomato___Late_blight", 0.8, at=now() - timedelta(days=4),
                     more=[("Tomato___healthy", 0.15), ("Potato___Late_blight", 0.05)])
        t = self.pd.treatments.start_from_scan(s, "Copper", ["Remove leaves", "Spray"], "Scan again")
        self.pd.treatments.set_task_done(self.pd.treatments.tasks(t.treatment_id)[0], True)
        self.pd.progress.add_from_scan(s)
        self.pd.progress.add_photo(p.plant_id, JPEG, health_score=70, notes="new leaves")
        add_scan(self.pd, p, "Tomato___healthy", 0.9)
        add_plant(self.pd, "Grape", "Empty grape")
        return p

    def check_pdf(self, path):
        self.assertTrue(os.path.exists(path))
        with open(path, "rb") as f:
            data = f.read()
        self.assertTrue(data.startswith(b"%PDF"))
        self.assertGreater(len(data), 5000)
        os.remove(path)

    def test_garden_and_plant_reports_in_every_language(self):
        p = self.make()
        for lang in ("en", "ar", "tr"):
            self.check_pdf(reports.garden_report(self.pd, TEXTS, lang, lambda c: c.replace("___", " — "), str))
            self.check_pdf(reports.plant_report(self.pd, TEXTS, lang, p.plant_id, lambda c: c, str,
                                                {"diseases": {"Late_blight": {"symptoms": {"en": "Dark spots."}}}}))

    def test_reports_for_an_empty_garden(self):
        self.check_pdf(reports.garden_report(self.pd, TEXTS, "en", str, str))
        p = add_plant(self.pd, "Grape")
        self.check_pdf(reports.plant_report(self.pd, TEXTS, "en", p.plant_id, str, str))
        with self.assertRaises(LookupError):
            reports.plant_report(self.pd, TEXTS, "en", "missing", str, str)


class FarmAccountTest(Base):
    """حساب المزارع: تجهيز المزرعة بيحط النباتات القديمة بالأرشيف (بدون مسح) وبيعمل نباتات المزرعة بالعدد."""

    def test_setup_archives_old_and_makes_farm_plants(self):
        self.assertIsNone(self.pd.farm.get())
        old = add_plant(self.pd, "Apple")
        grape = add_plant(self.pd, "Grape")
        scan = add_scan(self.pd, old, "Apple___healthy")
        f = self.pd.farm.set_up(" Hasan ", {"Apple": 3, "Tomato": 2}, [old.plant_id, grape.plant_id],
                                lambda sp: sp, farm_name=" ")
        self.assertEqual((f.farmer_name, f.farm_name), ("Hasan", None))
        self.assertEqual(self.pd.farm.get().profile_id, f.profile_id)
        self.assertEqual({p.species for p in self.pd.plants.all()}, {"Apple", "Tomato"})
        self.assertEqual([p.plant_no for p in self.pd.plants.of_species("Apple")], [1, 2, 3])
        self.assertEqual(self.pd.plants.counts_by_species(), {"Apple": 3, "Tomato": 2})
        self.assertEqual({p.plant_id for p in self.pd.plants.archived()}, {old.plant_id, grape.plant_id})
        self.assertIsNotNone(self.pd.scans.get(scan.scan_id))
        self.assertIsNone(self.pd.plants.latest_of_species("Apple").archived_at)
        f.farm_name = "North field"
        self.pd.farm.save(f)
        self.assertEqual(self.pd.farm.get().farm_name, "North field")
        self.assertEqual(self.pd.select("SELECT COUNT(*) n FROM farm_profile")[0]["n"], 1)


    def test_desktop_setup_panel_and_archive_filter(self):
        import app
        import farm_ui
        from ui_style import PhoneTexts
        texts = PhoneTexts(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "phone_texts.json"))
        old = add_plant(self.pd, "Apple")
        s_old = add_scan(self.pd, old, "Apple___healthy")
        farm = farm_ui.FarmSetup(None, self.pd, texts, None, app.PLANTS, app.plant_label)
        farm.order = sorted(app.PLANTS)
        counts = [2 if sp == "Apple" else 0 for sp in farm.order]
        self.assertEqual(farm.finish("en", " ", "", *counts), ("Enter your name", False))
        self.assertEqual(farm.finish("en", "Hasan", "", *[0] * len(counts))[1], False)
        self.assertEqual(farm.finish("en", "Hasan", "North", *counts), ("Your farm is ready", True))
        self.assertEqual(self.pd.farm.get().farm_name, "North")
        self.assertEqual([p.plant_no for p in self.pd.plants.of_species("Apple")], [1, 2])
        new = self.pd.plants.of_species("Apple")[0]
        s_new = add_scan(self.pd, new, "Apple___healthy")
        archived = app.archived_ids(self.pd)
        every = self.pd.scans.all()
        self.assertEqual([s.scan_id for s in app.filter_scans(every, archived=archived)], [s_new.scan_id])
        self.assertEqual([s.scan_id for s in app.filter_scans(every, app.ARCHIVE, archived=archived)], [s_old.scan_id])
        plants, _, _ = app.filter_choices(self.pd, every, app.ARCHIVE, "en", texts)
        self.assertEqual(plants[-1], ("📦 Archive (1)", app.ARCHIVE))


if __name__ == "__main__":
    unittest.main()

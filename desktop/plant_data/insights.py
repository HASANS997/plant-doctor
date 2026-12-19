"""
أرقام وقوائم لواجهة الكمبيوتر، محسوبة من الداتابيز المشتركة وقت الطلب (ما في عدّادات مخزّنة):
نظرة على النباتات، تقدّم خطط العلاج، الصحة مع الوقت، جدول العناية، واقتراحات التذكيرات الذكية.
كله قراية، إلا apply_suggestion اللي بيعمل التذكير المقترح.
"""
from dataclasses import dataclass
from datetime import timedelta

from .entities import Reminder, date_only, every_days_rule, now

SICK = ("active", "treating")

# كل قديش منسقي كل نوع (أيام، بالربيع والخريف). بالصيف أقرب، وبالشتا أبعد.
WATER_EVERY = {"Apple": 7, "Blueberry": 3, "Cherry_(including_sour)": 7, "Corn_(maize)": 3, "Grape": 5,
               "Orange": 5, "Peach": 7, "Pepper,_bell": 2, "Potato": 3, "Raspberry": 3, "Soybean": 3,
               "Squash": 2, "Strawberry": 2, "Tomato": 2}
# كل قديش منرشّ العلاج حسب نوع المرض
TREAT_EVERY = {"fungus": 7, "oomycete": 5, "bacteria": 5, "pest": 4, "virus": 7}
RESCAN_AFTER_DAYS = 14  # نبتة ما انفحصت من هالقد: منقترح فحص


def season(when=None):
    m = (when or now()).astimezone().month
    return "summer" if m in (6, 7, 8) else "winter" if m in (12, 1, 2) else "mild"


def water_every(species, when=None):
    base = WATER_EVERY.get(species, 3)
    s = season(when)
    return max(1, base - 1) if s == "summer" else base + 2 if s == "winter" else base


# ------------------------------------------------------------------ النباتات
def latest_scan(pd, plant_id):
    """آخر فحص لنبتة كان شكله ورقة (المش أكيدة ما بتحكي عن الصحة)."""
    for s in pd.scans.for_plant(plant_id):
        if s.status != "uncertain":
            return s
    return None


def plant_state(pd, plant_id):
    """healthy / sick / unknown (بدون فحص واضح)."""
    s = latest_scan(pd, plant_id)
    if s is None:
        return "unknown"
    return "sick" if s.status in SICK else "healthy"


def treatment_progress(pd, t):
    """قديش خلص من الخطة، والصحة قبل وبعد (للتعافي)."""
    tasks = pd.treatments.tasks(t.treatment_id)
    done = sum(x.is_completed for x in tasks)
    start = pd.scans.get(t.scan_id) if t.scan_id else None
    if start is None or start.status == "uncertain":
        before = [p for p in recovery_series(pd, t.plant_id) if p["date"] <= t.start_date]
        start_health = before[-1]["health"] if before else None
    else:
        start_health = start.health_score
    after = [p for p in recovery_series(pd, t.plant_id) if p["date"] > t.start_date]
    latest_health = after[-1]["health"] if after else None
    return {"done": done, "total": len(tasks), "pct": round(100 * done / len(tasks)) if tasks else 0,
            "start_health": None if start_health is None else round(start_health, 1),
            "latest_health": None if latest_health is None else round(latest_health, 1)}


def recovery_series(pd, plant_id):
    """صحة النبتة مع الوقت من الفحوصات وصور التقدّم اللي إلها علامة (الأقدم أول)."""
    pts = [{"date": s.scan_date, "health": round(s.health_score, 1), "source": "scan"}
           for s in pd.scans.for_plant(plant_id) if s.status != "uncertain"]
    pts += [{"date": p.record_date, "health": round(p.health_score, 1), "source": "progress"}
            for p in pd.progress.for_plant(plant_id) if p.health_score is not None and p.scan_id is None]
    return sorted(pts, key=lambda p: p["date"])


def day_labels(dates):
    """نص لكل نقطة بالرسم: التاريخ، ومعه الساعة إذا في أكتر من نقطة بنفس اليوم. (محور الوقت بمكتبة الرسم بيكتب
    أسماء الأيام بالإنجليزي مهما كانت لغة الواجهة، فمنكتب التاريخ نحنا.)"""
    days = [d.astimezone().strftime("%Y-%m-%d") for d in dates]
    return [x if days.count(x) == 1 else d.astimezone().strftime("%Y-%m-%d %H:%M") for x, d in zip(days, dates)]


def next_reminder(pd, plant_id):
    rems = [r for r in pd.reminders.for_plant(plant_id) if r.is_enabled]
    return min(rems, key=lambda r: r.scheduled_at) if rems else None


def plant_overview(pd):
    """سطر لكل نبتة: الحالة، آخر صحة، آخر فحص، العلاج النشط وقديش خلص منه، والتذكير الجاي."""
    rows = []
    for p in pd.plants.all():
        s = latest_scan(pd, p.plant_id)
        active = [t for t in pd.treatments.for_plant(p.plant_id) if t.is_active]
        prog = treatment_progress(pd, active[0]) if active else None
        rows.append({"plant": p, "state": plant_state(pd, p.plant_id), "scan": s,
                     "health": None if s is None else round(s.health_score),
                     "treatment": active[0] if active else None, "progress": prog,
                     "next": next_reminder(pd, p.plant_id)})
    return rows


def state_counts(overview):
    out = {"healthy": 0, "sick": 0, "unknown": 0}
    for r in overview:
        out[r["state"]] += 1
    return out


def overall_health(overview):
    """متوسط آخر صحة للنباتات اللي إلها فحص واضح (0-100)، أو None."""
    hs = [r["health"] for r in overview if r["health"] is not None]
    return round(sum(hs) / len(hs)) if hs else None


def health_trend(pd, days=60):
    """متوسط الصحة لكل يوم بآخر days يوم فيه فحوصات (نفس health_trend بالموبايل، بس أطول)."""
    return list(reversed(pd.select(pd.spec.queries["health_trend"], (days,))))


def disease_frequency(pd, limit=10):
    return pd.select(pd.spec.queries["disease_frequency"], (limit,))


def monthly_scans(pd, months=12):
    """كم فحص سليم / مريض بكل شهر."""
    rows = pd.select(
        "SELECT substr(scan_date, 1, 7) AS month, SUM(status = 'healthy') AS healthy, "
        "SUM(status IN ('active', 'treating', 'resolved')) AS sick FROM scans "
        "WHERE deleted_at IS NULL AND status != 'uncertain' GROUP BY month ORDER BY month DESC LIMIT ?", (months,))
    return list(reversed(rows))


# ------------------------------------------------------------------ جدول العناية والتذكيرات الذكية
def agenda(pd, days=7, when=None, name_of=None):
    """التذكيرات المفعّلة المتأخرة وخلال days يوم، الأقرب أول، مع اسم النبتة (name_of(plant) إذا انعطى، متل "تفاح #2")."""
    names = {p.plant_id: (name_of(p) if name_of else p.name) for p in pd.plants.all()}
    rems = sorted(pd.reminders.due_within(days, when), key=lambda r: (r.scheduled_at, r.title))
    return [{"reminder": r, "plant": names.get(r.plant_id), "days_left": r.days_left(when)} for r in rems]


@dataclass
class Suggestion:
    key: str             # ثابت لكل اقتراح (لنعرف أي واحد انختار)
    reminder_type: str   # watering / fertilizing / treatment / re_scan
    every_days: int      # 0 = مرة وحدة
    start_in_days: int
    reason: str          # مفتاح نص السبب
    treatment_id: str = None


def suggestions(pd, plant_id, disease_type=None, when=None):
    """تذكيرات مقترحة لنبتة من حالتها وتذكيراتها الحالية (ما بتتكرر إذا في تذكير مفعّل من نفس النوع).
    disease_type(class_id) → fungus / virus / ... أو None."""
    plant = pd.plants.get(plant_id)
    if plant is None:
        return []
    when = when or now()
    have = {r.reminder_type for r in pd.reminders.for_plant(plant_id) if r.is_enabled}
    s = latest_scan(pd, plant_id)
    active = [t for t in pd.treatments.for_plant(plant_id) if t.is_active]
    out = []
    if s is not None and s.status in SICK and "treatment" not in have:
        kind = disease_type(s.disease_name) if disease_type else None
        out.append(Suggestion("treat", "treatment", TREAT_EVERY.get(kind, 7), 0,
                              "smartWhyTreat" if active or s.status == "treating" else "smartWhySick",
                              active[0].treatment_id if active else None))
    last = s.scan_date if s else None
    if "re_scan" not in have:
        if s is not None and s.status == "resolved":
            out.append(Suggestion("confirm", "re_scan", 0, 7, "smartWhyConfirm"))
        elif last is None or (date_only(when) - date_only(last)).days >= RESCAN_AFTER_DAYS:
            out.append(Suggestion("check", "re_scan", RESCAN_AFTER_DAYS, 0,
                                  "smartWhyNeverScanned" if last is None else "smartWhyNotScanned"))
    if "watering" not in have:
        out.append(Suggestion("water", "watering", water_every(plant.species, when), 0,
                              "smartWhyWaterSummer" if season(when) == "summer" else
                              "smartWhyWaterWinter" if season(when) == "winter" else "smartWhyWater"))
    if "fertilizing" not in have and (s is None or s.status not in SICK):
        out.append(Suggestion("feed", "fertilizing", 30 if season(when) == "winter" else 14, 3, "smartWhyFeed"))
    return out


def apply_suggestion(pd, plant_id, sug, title, when=None):
    """بيعمل التذكير المقترح."""
    start = date_only(when or now()) + timedelta(days=sug.start_in_days)
    return pd.reminders.insert(Reminder(plant_id=plant_id, treatment_id=sug.treatment_id, title=title,
                                        reminder_type=sug.reminder_type, scheduled_at=start,
                                        repeat_rule=every_days_rule(sug.every_days) if sug.every_days else None))


__all__ = ["Suggestion", "agenda", "apply_suggestion", "disease_frequency", "health_trend", "latest_scan",
           "monthly_scans", "next_reminder", "overall_health", "plant_overview", "plant_state",
           "recovery_series", "season", "state_counts", "suggestions", "treatment_progress", "water_every"]

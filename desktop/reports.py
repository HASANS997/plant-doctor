"""
تقارير PDF من واجهة الكمبيوتر: تقرير الحديقة كلها، وتقرير نبتة وحدة (المعلومات، آخر تشخيص، خطط العلاج
ومهامها، التقدّم مع الوقت، التذكيرات). بلغة الواجهة (العربي من اليمين لليسار)، وبألوان التطبيق.
الأرقام من plant_data/insights.py، والرسومات بـ matplotlib.
"""
import io
import os
import tempfile
from datetime import datetime

import matplotlib
from fpdf import FPDF
from fpdf.enums import XPos, YPos

from plant_data import insights

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import MaxNLocator  # noqa: E402

FONT_DIR = os.path.join(os.path.dirname(matplotlib.__file__), "mpl-data", "fonts", "ttf")
GREEN, ORANGE, AMBER, GREY = (46, 125, 50), (230, 81, 0), (178, 135, 4), (110, 110, 110)
TKEY = {"pending": "tPending", "in_progress": "tInProgress", "completed": "tCompleted", "cancelled": "tCancelled"}
STATE_COLOR = {"healthy": GREEN, "sick": ORANGE, "unknown": GREY}


def local(d, fmt="%Y-%m-%d"):
    return d.astimezone().strftime(fmt) if d else ""


class Report(FPDF):
    def __init__(self, lang, title, app_name="Plant Doctor"):
        super().__init__(format="A4")
        self.app_name = app_name  # اسم التطبيق بلغة التقرير
        self.lang, self.rtl, self.title_text = lang, lang == "ar", title
        self.add_font("pd", "", os.path.join(FONT_DIR, "DejaVuSans.ttf"))
        self.add_font("pd", "B", os.path.join(FONT_DIR, "DejaVuSans-Bold.ttf"))
        self.set_text_shaping(use_shaping_engine=True, direction="rtl" if self.rtl else "ltr")
        self.set_auto_page_break(True, margin=16)
        self.set_margins(16, 16, 16)
        self.add_page()

    @property
    def align(self):
        return "R" if self.rtl else "L"

    def footer(self):
        self.set_y(-12)
        self.set_font("pd", "", 8)
        self.set_text_color(*GREY)
        self.cell(0, 6, f"{self.app_name} · {self.title_text} · {self.page_no()}", align="C")

    def h1(self, text, sub=""):
        self.set_fill_color(*GREEN)
        self.rect(0, 0, self.w, 4, "F")
        self.set_font("pd", "B", 20)
        self.set_text_color(*GREEN)
        self.multi_cell(0, 10, text, align=self.align, new_x=XPos.LMARGIN, new_y=YPos.NEXT)
        if sub:
            self.set_font("pd", "", 9)
            self.set_text_color(*GREY)
            self.multi_cell(0, 5, sub, align=self.align, new_x=XPos.LMARGIN, new_y=YPos.NEXT)
        self.ln(3)

    def h2(self, text, need=0):
        """عنوان قسم؛ need = طول اللي جاي بعده (رسمة مثلاً) حتى ما يضل العنوان لحاله بآخر الصفحة."""
        if self.get_y() > self.h - max(50, need + 30):
            self.add_page()
        self.ln(3)
        self.set_font("pd", "B", 13)
        self.set_text_color(*GREEN)
        self.multi_cell(0, 7, text, align=self.align, new_x=XPos.LMARGIN, new_y=YPos.NEXT)
        self.set_draw_color(*GREEN)
        self.line(self.l_margin, self.get_y(), self.w - self.r_margin, self.get_y())
        self.ln(2)

    def para(self, text, size=10, bold=False, color=(30, 30, 30)):
        self.set_font("pd", "B" if bold else "", size)
        self.set_text_color(*color)
        self.multi_cell(0, size * 0.5 + 1, text, align=self.align, new_x=XPos.LMARGIN, new_y=YPos.NEXT)

    def tiles(self, items):
        """مربعات أرقام: [(رقم، عنوان، لون)]."""
        n = len(items)
        w = (self.w - self.l_margin - self.r_margin - (n - 1) * 3) / n
        y = self.get_y()
        for i, (value, label, color) in enumerate(reversed(items) if self.rtl else items):
            x = self.l_margin + i * (w + 3)
            self.set_fill_color(240, 246, 240)
            self.rect(x, y, w, 20, "F")
            self.set_xy(x, y + 2)
            self.set_font("pd", "B", 15)
            self.set_text_color(*color)
            self.cell(w, 8, str(value), align="C")
            self.set_xy(x, y + 11)
            self.set_font("pd", "", 7.5)
            self.set_text_color(*GREY)
            self.cell(w, 6, label, align="C")
        self.set_xy(self.l_margin, y + 24)

    def table(self, headers, rows, widths, colors=None):
        """جدول بسيط (colors: لون نص كل سطر أو None)."""
        if self.rtl:
            headers, widths = headers[::-1], widths[::-1]
            rows = [r[::-1] for r in rows]
        total = self.w - self.l_margin - self.r_margin
        widths = [total * w / sum(widths) for w in widths]
        self.set_font("pd", "B", 8.5)
        self.set_fill_color(*GREEN)
        self.set_text_color(255, 255, 255)
        for h, w in zip(headers, widths):
            self.cell(w, 7, h, border=0, align="C", fill=True)
        self.ln()
        self.set_font("pd", "", 8.5)
        for i, r in enumerate(rows):
            if self.get_y() > self.h - 22:
                self.add_page()
            self.set_fill_color(*((246, 250, 246) if i % 2 == 0 else (255, 255, 255)))
            self.set_text_color(*((colors[i] if colors and colors[i] else (30, 30, 30))))
            for v, w in zip(r, widths):
                text = str(v)
                while text and self.get_string_width(text) > w - 2:
                    text = text[:-2] + "…" if len(text) > 2 else ""
                self.cell(w, 6.5, text, align="C", fill=True)
            self.ln()
        self.ln(2)

    def chart(self, fig, height=55):
        buf = io.BytesIO()
        fig.savefig(buf, format="png", dpi=160, bbox_inches="tight")
        plt.close(fig)
        buf.seek(0)
        if self.get_y() + height > self.h - 18:
            self.add_page()
        self.image(buf, x=self.l_margin, w=self.w - self.l_margin - self.r_margin, h=height, keep_aspect_ratio=True)
        self.ln(2)

    def photo(self, path, w=55):
        if path and os.path.exists(path):
            if self.get_y() + w > self.h - 18:
                self.add_page()
            x = self.w - self.r_margin - w if self.rtl else self.l_margin
            self.image(path, x=x, w=w, h=w, keep_aspect_ratio=True)
            self.ln(2)


def _line_chart(points, color="#2E7D32"):
    """الصحة (0-100) مع الوقت. points: [(datetime أو نص، رقم)]."""
    fig, ax = plt.subplots(figsize=(8, 2.6))
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    ax.plot(xs, ys, marker="o", color=color, linewidth=2)
    ax.fill_between(xs, ys, alpha=.12, color=color)
    ax.set_ylim(0, 105)
    ax.grid(alpha=.25)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    fig.autofmt_xdate()
    return fig


def _bar_chart(labels, values, color="#E65100"):
    fig, ax = plt.subplots(figsize=(8, 0.45 * len(labels) + 0.8))
    ys = list(range(len(labels)))[::-1]
    ax.barh(ys, values, color=color)
    ax.set_yticks(ys)
    ax.set_yticklabels([str(i + 1) for i in range(len(labels))])  # الأسامي بالجدول تحت (الخط بالرسمة ما بيدعم العربي)
    ax.xaxis.set_major_locator(MaxNLocator(integer=True))  # عدد فحوصات: أرقام صحيحة بس
    ax.grid(axis="x", alpha=.25)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    return fig


def _out_path(name):
    folder = os.path.join(tempfile.gettempdir(), "plant_doctor_reports")
    os.makedirs(folder, exist_ok=True)
    safe = "".join(c if c.isalnum() or c in "-_" else "_" for c in name)[:60] or "report"
    return os.path.join(folder, f"{safe}_{datetime.now():%Y%m%d_%H%M%S}.pdf")


def garden_report(pd, tx, lang, label, plant_label, name_of=None):
    """تقرير الحديقة كلها. name_of(plant): الاسم مع الرقم ("تفاح #2")، وبلاه الاسم لحاله. label(class_id) و plant_label(species) بلغة التقرير. بيرجّع مسار الملف."""
    name_of = name_of or (lambda p: p.name)
    title = tx(lang, "reportGardenTitle")
    r = Report(lang, title, tx(lang, "appTitle"))
    r.h1(title, tx(lang, "reportGenerated", t=datetime.now().strftime("%Y-%m-%d %H:%M")))
    stats = pd.stats.dashboard()
    ov = insights.plant_overview(pd)
    counts = insights.state_counts(ov)
    health = insights.overall_health(ov)
    r.tiles([(stats["total_plants"], tx(lang, "statPlants"), GREEN),
             (counts["sick"], tx(lang, "statSick"), ORANGE),
             (counts["healthy"], tx(lang, "statHealthy"), GREEN),
             (stats["total_scans"], tx(lang, "statScans"), GREEN),
             (stats["active_treatments"], tx(lang, "statActiveTreatments"), AMBER),
             ("—" if health is None else f"{health}%", tx(lang, "overallHealth"), GREEN)])

    trend = insights.health_trend(pd, 60)
    if len(trend) > 1:
        r.h2(tx(lang, "healthTrend"), need=55)
        r.chart(_line_chart([(datetime.strptime(d["day"], "%Y-%m-%d"), d["avg_health"]) for d in trend]))

    r.h2(tx(lang, "reportPlants"))
    if ov:
        rows, colors = [], []
        for o in ov:
            p, prog = o["plant"], o["progress"]
            rows.append([name_of(p), plant_label(p.species), tx(lang, "state_" + o["state"]),
                         "—" if o["health"] is None else f"{o['health']}%",
                         local(o["scan"].scan_date) if o["scan"] else "—",
                         f"{prog['done']}/{prog['total']}" if prog else "—",
                         local(o["next"].scheduled_at) if o["next"] else "—"])
            colors.append(STATE_COLOR[o["state"]])
        r.table([tx(lang, "plantName"), tx(lang, "colSpecies"), tx(lang, "colStatus"), tx(lang, "colHealth"),
                 tx(lang, "colLastScan"), tx(lang, "colTreatment"), tx(lang, "colNextCare")],
                rows, [20, 15, 16, 10, 15, 11, 19], colors)
    else:
        r.para(tx(lang, "gardenEmpty"))

    freq = insights.disease_frequency(pd, 10)
    if freq:
        r.h2(tx(lang, "commonDiseases"), need=min(70, 8 * len(freq) + 12))
        r.chart(_bar_chart([label(d["disease_name"]) for d in freq], [d["n"] for d in freq]),
                height=min(70, 8 * len(freq) + 12))
        r.table(["#", tx(lang, "colDisease"), tx(lang, "colCount")],
                [[i + 1, label(d["disease_name"]), d["n"]] for i, d in enumerate(freq)], [4, 30, 8])

    active = [t for t in pd.treatments.all() if t.is_active]
    if active:
        r.h2(tx(lang, "activeTreatments"))
        names = {o["plant"].plant_id: name_of(o["plant"]) for o in ov}
        rows = []
        for t in active:
            g = insights.treatment_progress(pd, t)
            rows.append([names.get(t.plant_id, "—"), t.treatment_name, local(t.start_date), f"{g['pct']}%",
                         "—" if g["start_health"] is None else f"{g['start_health']:.0f}%",
                         "—" if g["latest_health"] is None else f"{g['latest_health']:.0f}%"])
        r.table([tx(lang, "plantName"), tx(lang, "colTreatment"), tx(lang, "colStarted"), tx(lang, "colDone"),
                 tx(lang, "colHealthBefore"), tx(lang, "colHealthNow")], rows, [17, 24, 12, 8, 13, 12])

    due = insights.agenda(pd, 7, name_of=name_of)
    if due:
        r.h2(tx(lang, "careAgenda"))
        r.table([tx(lang, "colDate"), tx(lang, "plantName"), tx(lang, "colReminder")],
                [[local(a["reminder"].scheduled_at), a["plant"] or "—", a["reminder"].title] for a in due], [10, 20, 30],
                [ORANGE if a["days_left"] < 0 else None for a in due])
    r.ln(4)
    r.para(tx(lang, "reportDisclaimer"), size=8, color=GREY)
    path = _out_path("garden_report")
    r.output(path)
    return path


def plant_report(pd, tx, lang, plant_id, label, plant_label, info=None, disease_type=None, name_of=None):
    """تقرير نبتة وحدة. بيرجّع مسار الملف (أو بيرمي LookupError إذا النبتة مش موجودة)."""
    p = pd.plants.get(plant_id)
    if p is None:
        raise LookupError(plant_id)
    title = tx(lang, "reportPlantTitle", p=(name_of or (lambda x: x.name))(p))
    r = Report(lang, title, tx(lang, "appTitle"))
    r.h1(title, tx(lang, "reportGenerated", t=datetime.now().strftime("%Y-%m-%d %H:%M")))
    img = pd.plants.display_image(p)
    r.photo(pd.images.file(img) if img else None, w=48)
    facts = [f"{tx(lang, 'colSpecies')}: {plant_label(p.species)}"]
    if p.location:
        facts.append(f"{tx(lang, 'plantLocation')}: {p.location}")
    facts.append(f"{tx(lang, 'colAdded')}: {local(p.date_added)}")
    facts.append(f"{tx(lang, 'colStatus')}: {tx(lang, 'state_' + insights.plant_state(pd, plant_id))}")
    for f in facts:
        r.para(f)
    if p.notes:
        r.para(f"{tx(lang, 'plantNotes')}: {p.notes}")

    s = insights.latest_scan(pd, plant_id)
    r.h2(tx(lang, "reportDiagnosis"))
    if s:
        r.para(f"{label(s.disease_name)} — {s.confidence:.0%}", size=12, bold=True,
               color=GREEN if s.status in ("healthy", "resolved") else ORANGE)
        r.para(f"{tx(lang, 'colDate')}: {local(s.scan_date, '%Y-%m-%d %H:%M')} · {tx(lang, 'colHealth')}: "
               f"{s.health_score:.0f}% · {tx(lang, 'colSeverity')}: {tx(lang, 'sev_' + s.severity)}")
        r.table(["#", tx(lang, "colDisease"), tx(lang, "confidence")],
                [[i + 1, label(c), f"{pr:.1%}"] for i, (c, pr) in enumerate(s.predictions[:3])], [4, 30, 10])
        key = s.disease_name.split("___", 1)[-1]
        d = (info or {}).get("diseases", {}).get(key, {})
        sym = d.get("symptoms", {})
        desc = sym.get(lang) or sym.get("en")
        if desc:
            r.para(desc, size=9)
        tips = d.get("tips", {}).get(lang) or d.get("tips", {}).get("en") or []
        for tip in tips[:4]:
            r.para(f"• {tip}", size=9)
        if s.image_path != img:  # صورة النبتة نفسها صورة الفحص؟ ما منكررها
            r.photo(pd.images.file(s.image_path), w=45)
    else:
        r.para(tx(lang, "reportNoScan"))

    series = insights.recovery_series(pd, plant_id)
    if len(series) > 1:
        r.h2(tx(lang, "recoveryOverTime"), need=55)
        r.chart(_line_chart([(x["date"].astimezone(), x["health"]) for x in series]))

    plans = pd.treatments.for_plant(plant_id)
    r.h2(tx(lang, "treatmentPlans"))
    if not plans:
        r.para(tx(lang, "noTreatments"))
    for t in plans:
        g = insights.treatment_progress(pd, t)
        r.para(f"{t.treatment_name} — {tx(lang, TKEY[t.status])} · {g['pct']}%", bold=True)
        span = local(t.start_date) + (f" → {local(t.end_date)}" if t.end_date else "")
        rec = ""
        if g["start_health"] is not None and g["latest_health"] is not None:
            rec = f" · {tx(lang, 'recovery')}: {g['start_health']:.0f}% → {g['latest_health']:.0f}%"
        r.para(span + rec, size=9, color=GREY)
        if t.description:
            r.para(t.description, size=9)
        tasks = pd.treatments.tasks(t.treatment_id)
        if tasks:
            r.table([tx(lang, "colTask"), tx(lang, "colDue"), tx(lang, "colDone")],
                    [[x.title, local(x.due_date) or "—", ("✓ " + local(x.completed_at)) if x.is_completed else "—"]
                     for x in tasks], [30, 10, 12], [GREEN if x.is_completed else None for x in tasks])
        if t.notes:
            r.para(f"{tx(lang, 'plantNotes')}: {t.notes}", size=9)

    recs = pd.progress.for_plant(plant_id)
    if recs:
        r.h2(tx(lang, "progress"))
        r.table([tx(lang, "colDate"), tx(lang, "colHealth"), tx(lang, "plantNotes")],
                [[local(x.record_date), "—" if x.health_score is None else f"{x.health_score:.0f}%", x.notes or "—"]
                 for x in recs], [10, 8, 34])
        first, last = recs[0], recs[-1]
        if first is not last:
            y = r.get_y()
            if y + 50 > r.h - 18:
                r.add_page()
                y = r.get_y()
            w = (r.w - r.l_margin - r.r_margin - 6) / 2
            for i, x in enumerate((first, last) if not r.rtl else (last, first)):
                path = pd.images.file(x.image_path) if x.image_path else None
                if path and os.path.exists(path):
                    r.image(path, x=r.l_margin + i * (w + 6), y=y, w=w, h=45, keep_aspect_ratio=True)
            r.set_y(y + 47)
            r.para(f"{tx(lang, 'before')}: {local(first.record_date)}   ·   {tx(lang, 'after')}: {local(last.record_date)}",
                   size=9, color=GREY)

    rems = [x for x in pd.reminders.for_plant(plant_id) if x.is_enabled]
    if rems:
        r.h2(tx(lang, "reminders"))
        r.table([tx(lang, "colReminder"), tx(lang, "colDate"), tx(lang, "colRepeat")],
                [[x.title, local(x.scheduled_at), tx(lang, "everyNDays", n=x.every_days) if x.every_days else tx(lang, "once")]
                 for x in rems], [26, 10, 14])
    r.ln(4)
    r.para(tx(lang, "reportDisclaimer"), size=8, color=GREY)
    path = _out_path(f"plant_{p.name}")
    r.output(path)
    return path

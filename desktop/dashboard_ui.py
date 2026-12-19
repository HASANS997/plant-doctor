"""
لوحة الكمبيوتر: أرقام الحديقة، جدول العناية (مع "خلص" و"أجّل")، آخر الفحوصات، الإحصائيات برسومات
تفاعلية (الصحة مع الوقت، الأمراض الأكثر، الفحوصات بالشهر، حالة النباتات، تقدّم العلاج، تعافي نبتة)،
وتقارير PDF. الأرقام من plant_data/insights.py، والتقارير من reports.py.
"""
import pandas

import reports

NAME_OF = None  # (plant, lang) → "تفاح #2"، بتعبّيه app.py


def _name(p, lg):
    return NAME_OF(p, lg) if NAME_OF else p.name
import ui_style
from garden_ui import every_text
from plant_data import insights


class Dashboard:
    def __init__(self, gr, pd, texts, start, class_label, plant_label, info, disease_type):
        self.gr, self.pd, self.texts = gr, pd, texts
        self.class_label, self.plant_label = class_label, plant_label
        self.info, self.disease_type = info, disease_type
        t = lambda k, **f: texts(start, k, **f)  # noqa: E731

        self.kpi = gr.HTML("", elem_classes=["pd-html"])
        with gr.Row(equal_height=False):
            with gr.Column(scale=3):
                self.agenda_title = gr.Markdown(f"### 🗓️ {t('careAgenda')}")
                self.agenda = gr.HTML("", elem_classes=["pd-html", "pd-agenda-box"])
                with gr.Row():
                    self.agenda_pick = gr.Dropdown(show_label=False, interactive=True, filterable=False, scale=3)
                    self.done_btn = gr.Button(t("markDone"), size="sm", scale=1)
                    self.snooze_btn = gr.Button(f"💤 {t('snooze')}", size="sm", scale=1)
                self.agenda_note = gr.Markdown("")
            with gr.Column(scale=2):
                self.recent_title = gr.Markdown(f"### 🕒 {t('recentScans')}")
                self.recent = gr.Gallery(columns=3, height=300, allow_preview=False, show_label=False,
                                         object_fit="cover", interactive=False)

        self.stats_title = gr.Markdown(f"### 📈 {t('statsTitle')}")
        with gr.Row():
            self.trend = gr.LinePlot(x="day", y="health", y_lim=[0, 100], height=260, label=t("healthTrend"),
                                     x_title=" ", y_title="%", x_label_angle=-30, tooltip="all")
            self.diseases = gr.BarPlot(x="disease", y="count", height=260, label=t("commonDiseases"),
                                       x_title=" ", y_title=t("colCount"), sort="-y", x_label_angle=-30, tooltip="all")
        with gr.Row():
            self.monthly = gr.BarPlot(x="month", y="count", color="kind", color_title=" ", height=260, label=t("chartMonthly"),
                                      x_title=" ", y_title=t("colCount"), tooltip="all",
                                      color_map=None)
            self.states = gr.BarPlot(x="state", y="count", color="state", color_title=" ", height=260, label=t("chartStates"),
                                     x_title=" ", y_title=t("colCount"), tooltip="all")
        with gr.Row():
            self.treat = gr.BarPlot(x="plan", y="done", height=260, label=t("chartTreatments"), x_title=" ",
                                    y_title="%", y_lim=[0, 100], x_label_angle=-20, tooltip="all")
            with gr.Column():
                self.rec_plant = gr.Dropdown(label=t("recoveryOverTime"), interactive=True, filterable=False)
                self.recovery = gr.LinePlot(x="date", y="health", color="source", color_title=" ", y_lim=[0, 100], height=210,
                                            show_label=False, x_title=" ", y_title="%", x_label_angle=-30, tooltip="all")
        self.empty_stats = gr.Markdown("")

        self.report_title = gr.Markdown(f"### 📄 {t('reportsTitle')}")
        # تقرير الحديقة كلها لحاله، وتقرير نبتة: اختيار النبتة وزرها جنب بعض
        with gr.Row(equal_height=False):
            with gr.Column(scale=1):
                self.garden_pdf = gr.Button(f"📄 {t('reportGarden')}", variant="primary", size="sm")
            with gr.Column(scale=2):
                with gr.Row():
                    self.report_plant = gr.Dropdown(label=t("myGarden"), interactive=True, filterable=False, scale=2)
                    self.plant_pdf = gr.Button(f"🌿 {t('reportPlant')}", size="sm")
        self.pdf = gr.File(label=t("reportReady"), visible=False, interactive=False)
        self.report_note = gr.Markdown("")

    # ------------------------------------------------------------------ قراية
    def _plants(self, lg="en"):
        return [(_name(p, lg), p.plant_id) for p in self.pd.plants.all()]

    def _recovery(self, plant_id, lg):
        series = insights.recovery_series(self.pd, plant_id) if plant_id else []
        src = {"scan": self.texts(lg, "srcScan"), "progress": self.texts(lg, "srcProgress")}
        return pandas.DataFrame({"date": insights.day_labels([p["date"] for p in series]),
                                 "health": [p["health"] for p in series],
                                 "source": [src[p["source"]] for p in series]})

    def render(self, lg, rec_plant=None, report_plant=None, note=""):
        gr, tx, pd = self.gr, self.texts, self.pd
        out = {self.agenda_note: note,
               self.agenda_title: f"### 🗓️ {tx(lg, 'careAgenda')}", self.recent_title: f"### 🕒 {tx(lg, 'recentScans')}",
               self.stats_title: f"### 📈 {tx(lg, 'statsTitle')}", self.report_title: f"### 📄 {tx(lg, 'reportsTitle')}",
               self.done_btn: tx(lg, "markDone"), self.snooze_btn: f"💤 {tx(lg, 'snooze')}",
               self.garden_pdf: f"📄 {tx(lg, 'reportGarden')}", self.plant_pdf: f"🌿 {tx(lg, 'reportPlant')}"}
        try:
            stats = pd.stats.dashboard(recent=9)
            ov = insights.plant_overview(pd)
        except Exception as e:
            print(f"⚠️ {e}")
            out[self.kpi] = f"⚠️ {tx(lg, 'dataError')}"
            return out
        counts = insights.state_counts(ov)
        health = insights.overall_health(ov)
        due = insights.agenda(pd, 7, name_of=lambda p: _name(p, lg))
        overdue = sum(a["days_left"] < 0 for a in due)
        out[self.kpi] = ui_style.kpi_html(tx, lg, [
            ("statPlants", stats["total_plants"], "healthy"),
            ("statSick", counts["sick"], "disease" if counts["sick"] else "healthy"),
            ("statHealthy", counts["healthy"], "healthy"),
            ("state_unknown", counts["unknown"], "warning"),
            ("overallHealth", "—" if health is None else f"{health}%",
             "healthy" if health is None or health >= 70 else "warning" if health >= 40 else "disease"),
            ("statScans", stats["total_scans"], "healthy"),
            ("statActiveTreatments", stats["active_treatments"], "warning"),
            ("statOverdue", overdue, "disease" if overdue else "healthy")])

        # جدول العناية
        out[self.agenda] = ui_style.agenda_html(tx, lg, due, lambda d: every_text(tx, lg, d))
        out[self.agenda_pick] = gr.update(
            choices=[(f"{a['reminder'].title}" + (f" · {a['plant']}" if a["plant"] else ""), a["reminder"].reminder_id)
                     for a in due], value=due[0]["reminder"].reminder_id if due else None, visible=bool(due))
        out[self.done_btn] = gr.update(value=tx(lg, "markDone"), visible=bool(due))
        out[self.snooze_btn] = gr.update(value=f"💤 {tx(lg, 'snooze')}", visible=bool(due))

        # آخر الفحوصات
        recent = []
        for s in stats["recent_scans"]:
            path = pd.images.file(s.image_path) if s and s.image_path else None
            if path:
                recent.append((path, f"{self.class_label(s.disease_name, lg)} · {s.confidence:.0%}"))
        out[self.recent] = recent or None

        # الرسومات
        trend = insights.health_trend(pd, 90)
        out[self.trend] = gr.update(value=pandas.DataFrame({"day": [d["day"] for d in trend],
                                                            "health": [d["avg_health"] for d in trend],
                                                            "scans": [d["scans"] for d in trend]}),
                                    label=tx(lg, "healthTrend"))
        freq = insights.disease_frequency(pd, 10)
        out[self.diseases] = gr.update(value=pandas.DataFrame({"disease": [self.class_label(d["disease_name"], lg) for d in freq],
                                                               "count": [d["n"] for d in freq]}),
                                       label=tx(lg, "commonDiseases"), y_title=tx(lg, "colCount"),
                                       y_lim=[0, max([d["n"] for d in freq], default=1)])  # الأعمدة من الصفر
        months = insights.monthly_scans(pd, 12)
        mrows = [{"month": m["month"], "kind": tx(lg, "state_healthy"), "count": m["healthy"] or 0} for m in months] + \
                [{"month": m["month"], "kind": tx(lg, "state_sick"), "count": m["sick"] or 0} for m in months]
        out[self.monthly] = gr.update(value=pandas.DataFrame(mrows, columns=["month", "kind", "count"]),
                                      label=tx(lg, "chartMonthly"), y_title=tx(lg, "colCount"),
                                      color_map={tx(lg, "state_healthy"): "#2E7D32", tx(lg, "state_sick"): "#E65100"})
        out[self.states] = gr.update(
            value=pandas.DataFrame({"state": [tx(lg, "state_" + k) for k in ("healthy", "sick", "unknown")],
                                    "count": [counts[k] for k in ("healthy", "sick", "unknown")]}),
            label=tx(lg, "chartStates"), y_title=tx(lg, "colCount"),
            y_lim=[0, max(max(counts[k] for k in ("healthy", "sick", "unknown")), 1)],   # بلاها بيفضى الرسم إذا التلاتة متساويين
            color_map={tx(lg, "state_healthy"): "#2E7D32", tx(lg, "state_sick"): "#E65100",
                       tx(lg, "state_unknown"): "#9E9E9E"})
        names = {o["plant"].plant_id: _name(o["plant"], lg) for o in ov}
        plans = [t for t in pd.treatments.all() if t.is_active]
        out[self.treat] = gr.update(
            value=pandas.DataFrame({"plan": [f"{names.get(t.plant_id, '')} · {t.treatment_name}"[:40] for t in plans],
                                    "done": [insights.treatment_progress(pd, t)["pct"] for t in plans]}),
            label=tx(lg, "chartTreatments"), visible=bool(plans))
        plants = self._plants(lg)
        ids = [v for _, v in plants]
        rec_plant = rec_plant if rec_plant in ids else (ids[0] if ids else None)
        report_plant = report_plant if report_plant in ids else (ids[0] if ids else None)
        out[self.rec_plant] = gr.update(choices=plants, value=rec_plant, label=tx(lg, "recoveryOverTime"),
                                        visible=bool(plants))
        out[self.recovery] = gr.update(value=self._recovery(rec_plant, lg), visible=bool(plants))
        out[self.empty_stats] = "" if stats["total_scans"] else tx(lg, "noStatsYet")
        out[self.report_plant] = gr.update(choices=plants, value=report_plant, label=tx(lg, "myGarden"),
                                           visible=bool(plants))
        out[self.plant_pdf] = gr.update(value=f"🌿 {tx(lg, 'reportPlant')}", visible=bool(plants))
        return out

    def outputs(self):
        return [self.kpi, self.agenda_title, self.agenda, self.agenda_pick, self.done_btn, self.snooze_btn,
                self.agenda_note, self.recent_title, self.recent, self.stats_title, self.trend, self.diseases,
                self.monthly, self.states, self.treat, self.rec_plant, self.recovery, self.empty_stats,
                self.report_title, self.garden_pdf, self.report_plant, self.plant_pdf]

    # ------------------------------------------------------------------ أفعال
    def wire(self, lang, tab, refresh_also=()):
        gr, pd, tx = self.gr, self.pd, self.texts
        outs = self.outputs()

        def show(lg, rp, pp):
            return self.render(lg, rp, pp)

        tab.select(show, inputs=[lang, self.rec_plant, self.report_plant], outputs=outs)
        lang.change(show, inputs=[lang, self.rec_plant, self.report_plant], outputs=outs)
        self.rec_plant.input(lambda pid, lg: self._recovery(pid, lg), inputs=[self.rec_plant, lang],
                             outputs=[self.recovery])

        def act(action):
            def fn(rid, lg, rp, pp):
                note = ""
                try:
                    r = pd.reminders.get(rid) if rid else None
                    if r is not None:
                        if action == "done":
                            pd.reminders.mark_done(r)
                            note = f"✅ {tx(lg, 'markDone')}: {r.title}"
                        else:
                            pd.reminders.snooze(r, 1)
                            note = f"💤 {tx(lg, 'snoozed')}"
                except Exception as e:
                    print(f"⚠️ {e}")
                    note = f"⚠️ {tx(lg, 'dataError')}"
                return self.render(lg, rp, pp, note)
            return fn

        for btn, action in ((self.done_btn, "done"), (self.snooze_btn, "snooze")):
            ev = btn.click(act(action), inputs=[self.agenda_pick, lang, self.rec_plant, self.report_plant], outputs=outs)
            for f, f_outs in refresh_also:
                ev = ev.then(f, inputs=[lang], outputs=f_outs)

        def make_pdf(kind):
            def fn(lg, pid):
                try:
                    if kind == "garden":
                        path = reports.garden_report(pd, tx, lg, lambda c: self.class_label(c, lg),
                                                     lambda s: self.plant_label(s, lg), name_of=lambda p: _name(p, lg))
                    else:
                        if not pid:
                            return gr.update(visible=False), f"⚠️ {tx(lg, 'gardenEmpty')}"
                        path = reports.plant_report(pd, tx, lg, pid, lambda c: self.class_label(c, lg),
                                                    lambda s: self.plant_label(s, lg), self.info, self.disease_type,
                                                    name_of=lambda p: _name(p, lg))
                    return gr.update(value=path, visible=True, label=tx(lg, "reportReady")), f"✅ {tx(lg, 'reportReady')}"
                except Exception as e:
                    print(f"⚠️ PDF: {e}")
                    return gr.update(visible=False), f"⚠️ {tx(lg, 'reportFailed')}"
            return fn

        self.garden_pdf.click(make_pdf("garden"), inputs=[lang, self.report_plant], outputs=[self.pdf, self.report_note])
        self.plant_pdf.click(make_pdf("plant"), inputs=[lang, self.report_plant], outputs=[self.pdf, self.report_note])


def build(gr, pd, texts, start, class_label, plant_label, info, disease_type):
    return Dashboard(gr, pd, texts, start, class_label, plant_label, info, disease_type)

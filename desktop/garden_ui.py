"""
صفحة "حديقتي" بواجهة الكمبيوتر: إدارة النباتات (إضافة، بحث وفلترة وترتيب، تعديل / مفضّلة / مسح) وشاشة
النبتة (نفس plant_page.dart بالموبايل، بس مرتّبة للشاشة الكبيرة): الصحة مع الوقت، صور التقدّم والمقارنة،
خطط العلاج ومهامها، والتذكيرات مع اقتراحات ذكية. كل شي بينقرا ويتكتب من الداتابيز المشتركة (plant_data)،
والأرقام من plant_data/insights.py، والواجهة هون بس.
"""
import json
import os
from datetime import timedelta

import cv2
import pandas

import ui_style
from plant_data import Plant, Reminder, date_only, every_days_rule, insights, now
from plant_data.entities import is_auto_name, normalize_block, plant_title
from plant_data.repository import SpotTakenError

with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "class_names.json"), encoding="utf-8") as _f:
    CLASS_IDS = json.load(_f)

STATUS_KEY = {"healthy": "statusHealthy", "active": "scanActive", "treating": "scanTreating",
              "resolved": "scanResolved", "uncertain": "scanUncertain"}
TREATMENT_KEY = {"pending": "tPending", "in_progress": "tInProgress", "completed": "tCompleted",
                 "cancelled": "tCancelled"}
REMINDER_KEY = {"watering": "reminderWater", "fertilizing": "reminderFertilize", "treatment": "reminderTreat",
                "re_scan": "reminderCheck"}
DEFAULT_EVERY = {"watering": 3, "fertilizing": 14, "treatment": 7, "re_scan": 7}
FILTERS = ("all", "sick", "healthy", "unknown", "fav")
# أعمدة جدول النباتات وعرض كل واحد (المجموع 100%)
TABLE_KEYS = ("plantName", "colSpecies", "plantLocation", "colStatus", "colHealth", "colLastScan", "colTreatment",
              "colNextCare")
TABLE_WIDTHS = ["13%", "10%", "10%", "12%", "7%", "10%", "21%", "17%"]
SORTS = ("name", "recent", "health")
# عناوين أقسام الطيّ اللي بالكمبيوتر بس
LOCAL = {"editPlan": {"ar": "✏️ عدّل الخطة (خطوة، ملاحظات)", "en": "✏️ Edit plan (steps, notes)",
                      "tr": "✏️ Planı düzenle (adım, not)"},
         "kind": {"ar": "النوع", "en": "Type", "tr": "Tür"}}


def local(lang, key):
    return LOCAL[key].get(lang, LOCAL[key]["en"])


def status_label(texts, lang, status):
    return texts(lang, STATUS_KEY.get(status, "scanUncertain"))


def local_date(d):
    return d.astimezone().strftime("%Y-%m-%d") if d else ""


def start_treatment(pd, texts, lang, scan, class_label, disease_type):
    """خطة علاج من فحص (نفس startTreatment بالموبايل): الخطوات الطبيعية مهام، والكيميائية بالوصف."""
    kind = disease_type or "fungus"
    chemical = texts.treatment(kind, "chemical", lang)
    desc = None
    if chemical:
        desc = f"{texts(lang, 'chemical')}:\n" + "\n".join(f"• {s}" for s in chemical) + f"\n\n{texts(lang, 'chemicalNote')}"
    try:
        pd.treatments.start_from_scan(scan, texts(lang, "treatmentOf", d=class_label(scan.disease_name, lang)),
                                      texts.treatment(kind, "natural", lang), texts(lang, "rescanTask"), description=desc)
        return f"✅ {texts(lang, 'treatmentStarted')}"
    except Exception as e:
        print(f"⚠️ {e}")
        return f"⚠️ {texts(lang, 'dataError')}"


def due_text(texts, lang, r):
    d = r.days_left()
    if d < 0:
        return texts(lang, "overdue")
    if d == 0:
        return texts(lang, "dueToday")
    if d == 1:
        return texts(lang, "dueTomorrow")
    return texts(lang, "dueInDays", n=d)


def every_text(texts, lang, days):
    if not days:
        return texts(lang, "once")
    return texts(lang, "everyDay") if days == 1 else texts(lang, "everyNDays", n=days)


class Garden:
    def __init__(self, gr, pd, texts, start, class_label, plant_label, info, disease_type, species=()):
        self.gr, self.pd, self.texts = gr, pd, texts
        self.class_label, self.plant_label, self.start = class_label, plant_label, start
        self.info, self.disease_type, self.species = info, disease_type, list(species)
        t = lambda k, **f: texts(start, k, **f)  # noqa: E731

        # ---------------- إدارة النباتات: جدول فيه بحث وفلترة وترتيب (بعرض الصفحة لأنو أعمدته كتير)
        with gr.Accordion(f"🗂️ {t('plantsTable')}", open=True) as self.table_acc:
            with gr.Row():
                self.search = gr.Textbox(label=t("search"), max_lines=1, scale=2)
                self.filter = gr.Radio(choices=self._filter_choices(start), value="all", label=t("filterBy"), scale=3)
                self.sort = gr.Dropdown(choices=self._sort_choices(start), value="name", label=t("sortBy"),
                                        interactive=True, filterable=False, scale=1)
            self.table = gr.Dataframe(interactive=False, wrap=True, max_height=320, show_label=False,
                                      column_widths=TABLE_WIDTHS)
        self.table_ids = gr.State([])

        # اختيار النبتة وإضافة نبتة جنب بعض
        with gr.Row(equal_height=False):
            with gr.Column(scale=2):
                self.plant = gr.Dropdown(choices=self._plant_choices(start), label=t("myGarden"), interactive=True,
                                         filterable=False)
                self.empty = gr.Markdown(t("gardenEmpty"))
            with gr.Column(scale=3):
                with gr.Accordion(f"➕ {t('addPlant')}", open=False) as self.add_acc:
                    with gr.Row():
                        self.new_name = gr.Textbox(label=t("plantNickname"), max_lines=1)
                        self.new_species = gr.Dropdown(choices=self._species_choices(start), label=t("colSpecies"),
                                                       interactive=True, filterable=False)
                    with gr.Row():
                        self.new_location = gr.Textbox(label=t("plantLocation"), max_lines=1)
                        self.new_notes = gr.Textbox(label=t("plantNotes"), max_lines=1)
                    self.add_btn = gr.Button(t("addPlant"), variant="primary", size="sm")
                # قديش عندي من كل نوع: كل نبتة بتاخد رقمها (تفاح #1، تفاح #2...)
                with gr.Accordion(f"🔢 {t('plantCounts')}", open=False) as self.counts_acc:
                    self.counts_md = gr.Markdown("")
                    with gr.Row():
                        self.count_species = gr.Dropdown(choices=self._species_choices(start), label=t("colSpecies"),
                                                         interactive=True, filterable=False)
                        self.count_num = gr.Number(value=0, minimum=0, maximum=99, precision=0, label=t("colCount"))
                        self.count_btn = gr.Button(t("save"), variant="primary", size="sm")

        # ---------------- شاشة النبتة: الراس، وتحته شبكة من عمودين
        with gr.Column(visible=False) as self.body:
            with gr.Row():
                with gr.Column(scale=1, min_width=200):
                    self.photo = gr.Image(interactive=False, show_label=False, height=220, buttons=[])
                with gr.Column(scale=2):
                    self.header = gr.HTML("")
                    self.trend = gr.HTML("")
            with gr.Row(equal_height=False):
                # العمود الكبير: العلاج والتقدّم
                with gr.Column(scale=3, min_width=360):
                    self._build_treatments(gr, t)
                    self._build_progress(gr, t)
                # العمود الصغير: التذكيرات، تعديل النبتة، فحوصاتها
                with gr.Column(scale=2, min_width=300):
                    self._build_reminders(gr, t, start)
                    with gr.Accordion(t("editPlant"), open=False) as self.edit_acc:
                        with gr.Row():
                            self.name = gr.Textbox(label=t("plantNickname"), max_lines=1)
                            self.location = gr.Textbox(label=t("plantLocation"), max_lines=1)
                        # الصنف ومكان الشجرة بالأرض (القطعة، الصف، رقمها) والتشخيص اللي أكّده المزارع
                        with gr.Row():
                            self.variety = gr.Textbox(label=t("variety"), max_lines=1, scale=2)
                            self.block = gr.Textbox(label=t("fieldBlock"), max_lines=1, max_length=8, scale=1)
                            self.row_no = gr.Number(label=t("fieldRow"), minimum=1, precision=0, scale=1)
                            self.pos_no = gr.Number(label=t("fieldPos"), minimum=1, precision=0, scale=1)
                        self.confirmed = gr.Dropdown(label=t("confirmedDx"), interactive=True, filterable=False)
                        self.notes = gr.Textbox(label=t("plantNotes"), lines=2)
                        self.fav = gr.Checkbox(label=t("favorite"))
                        with gr.Row():
                            self.save_btn = gr.Button(t("save"), variant="primary", size="sm")
                            self.del_btn = gr.Button(t("deletePlant"), variant="stop", size="sm")
                            self.confirm_btn = gr.Button(f"🗑️ {t('deletePlant')}", variant="stop", size="sm",
                                                         visible=False)
                    with gr.Accordion(t("scans"), open=False) as self.scans_acc:
                        self.scans = gr.Markdown("")
        self.note = gr.Markdown("")
        self.prog_sel = gr.State(None)

    def _build_treatments(self, gr, t):
        """خطط العلاج: الخطة المختارة (تقدّم، تعافي، مهام، ملاحظات) وخطة جديدة."""
        with gr.Accordion(t("treatmentPlans"), open=True) as self.tr_acc:
            self.tr = gr.Dropdown(show_label=False, interactive=True, filterable=False)
            self.tr_bar = gr.HTML("")
            self.tr_info = gr.Markdown("")
            self.tasks = gr.CheckboxGroup(show_label=False, interactive=True)
            with gr.Row():
                self.complete_btn = gr.Button(f"✅ {t('completePlan')}", size="sm")
                self.cancel_btn = gr.Button(t("cancelTreatment"), size="sm")
                self.tr_del = gr.Button(t("deleteTreatment"), size="sm", variant="stop")
            with gr.Accordion(local(self.start, "editPlan"), open=False, visible=False) as self.tr_edit_acc:
                with gr.Row():
                    self.step_title = gr.Textbox(label=t("stepTitle"), max_lines=1, scale=3)
                    self.step_due = gr.Number(label=t("stepDueDays"), minimum=0, maximum=365, precision=0,
                                              elem_classes=["pd-narrow"])
                    self.step_btn = gr.Button(t("addStep"), size="sm")
                with gr.Row():
                    self.tr_notes = gr.Textbox(label=t("planNotes"), lines=1, scale=4)
                    self.tr_notes_btn = gr.Button(t("save"), size="sm")
            with gr.Accordion(f"➕ {t('newPlan')}", open=False) as self.np_acc:
                with gr.Row():
                    self.np_name = gr.Textbox(label=t("planName"), max_lines=1, scale=3)
                    self.np_rescan = gr.Number(value=7, label=t("planRescanDays"), minimum=0, maximum=90,
                                               precision=0, elem_classes=["pd-narrow"])
                with gr.Row():
                    self.np_steps = gr.Textbox(label=t("planSteps"), placeholder=t("planStepsHint"), lines=4)
                    self.np_desc = gr.Textbox(label=t("planDescription"), lines=4)
                self.np_btn = gr.Button(t("createPlan"), variant="primary", size="sm")

    def _build_progress(self, gr, t):
        """التقدّم: صور مع علامة صحة وملاحظات، المقارنة، والتعافي مع الوقت."""
        with gr.Accordion(t("progress"), open=True) as self.prog_acc:
            self.recovery = gr.LinePlot(x="date", y="health", color="source", color_title=" ", y_lim=[0, 100], height=220,
                                        label=t("recoveryOverTime"), x_title=" ", y_title="%", x_label_angle=-30, visible=False)
            self.prog = gr.Gallery(columns=5, height=190, allow_preview=False, show_label=False, object_fit="cover")
            self.prog_del = gr.Button(t("delete"), size="sm", visible=False)
            with gr.Row():
                self.before = gr.Dropdown(label=t("before"), interactive=True, filterable=False)
                self.after = gr.Dropdown(label=t("after"), interactive=True, filterable=False)
            self.compare = gr.HTML("")
            with gr.Accordion(f"➕ {t('addProgressPhoto')}", open=False) as self.prog_add_acc:
              with gr.Row():
                self.prog_img = gr.Image(type="numpy", image_mode="RGB", label=t("addProgressPhoto"), height=160,
                                         sources=["upload", "clipboard"], scale=2)
                with gr.Column(scale=2):
                    self.prog_score = gr.Number(label=t("healthScoreOptional"), minimum=0, maximum=100, precision=0)
                    self.prog_notes = gr.Textbox(label=t("progressNote"), lines=2)
                    self.prog_btn = gr.Button(t("addProgressPhoto"), size="sm")

    def _build_reminders(self, gr, t, start):
        """التذكيرات مع اقتراحات ذكية."""
        with gr.Accordion(t("reminders"), open=True) as self.rem_acc:
            self.rem_list = gr.Markdown("")
            self.rem = gr.Dropdown(show_label=False, interactive=True, filterable=False)
            with gr.Row():
                self.rem_done = gr.Button(t("markDone"), size="sm")
                self.snooze_btn = gr.Button(f"💤 {t('snooze')}", size="sm")
                self.rem_del = gr.Button(t("delete"), size="sm", variant="stop")
            with gr.Accordion(f"➕ {t('addReminder')}", open=False) as self.rem_add_acc:
              with gr.Row():
                self.rem_type = gr.Dropdown(choices=self._type_choices(start), value="watering",
                                            label=local(start, "kind"), interactive=True, filterable=False, scale=2)
                self.rem_every = gr.Number(value=3, minimum=0, maximum=365, precision=0, label=t("reminderRepeat"),
                                           elem_classes=["pd-narrow"])
              self.rem_add = gr.Button(t("addReminder"), size="sm")
            with gr.Column(visible=False) as self.smart_box:
                self.smart_title = gr.Markdown(f"**💡 {t('smartTitle')}**")
                self.smart_pick = gr.CheckboxGroup(show_label=False, interactive=True)
                self.smart_btn = gr.Button(t("smartAdd"), size="sm", variant="primary")

    # ------------------------------------------------------------------ قراية
    def _species_choices(self, lg):
        return sorted(((self.plant_label(s, lg), s) for s in self.species), key=lambda c: c[0])

    def _filter_choices(self, lg):
        return [(self.texts(lg, "filter_" + f), f) for f in FILTERS]

    def _sort_choices(self, lg):
        return [(self.texts(lg, "sort_" + s), s) for s in SORTS]

    def title(self, p, lg):
        """"تفاح #2" أو "تفاح #2 · جنب البير"."""
        return plant_title(p, self.plant_label(p.species, lg), self.kinds(p.species))

    def kinds(self, species):
        return [self.plant_label(species, l) for l in ("ar", "en", "tr")]

    def _order(self, plants, lg):
        """المفضّلة أول، وبعدين حسب النوع ورقم النبتة."""
        return sorted(plants, key=lambda p: (not p.is_favorite, self.plant_label(p.species, lg).lower(),
                                             p.plant_no or 10 ** 6, p.name.lower()))

    def _plant_choices(self, lg):
        return [(f"{'★ ' if p.is_favorite else ''}{self.title(p, lg)}", p.plant_id)
                for p in self._order(self.pd.plants.all(), lg)]

    def counts_text(self, lg):
        """كل نوع عنده نباتات: العدد والأرقام."""
        counts = self.pd.plants.counts_by_species()
        lines = [self.texts(lg, "plantCountsHint"), ""]
        for sp in sorted(counts, key=lambda s: self.plant_label(s, lg)):
            plants = self.pd.plants.of_species(sp)
            nums = ", ".join(f"#{p.plant_no}" + ("" if is_auto_name(p, self.kinds(sp)) else f" {p.name}")
                             for p in plants)
            lines.append(f"- **{self.plant_label(sp, lg)}**: {counts[sp]} ({nums})")
        return "\n".join(lines)

    def _type_choices(self, lg):
        return [(self.texts(lg, k), v) for v, k in REMINDER_KEY.items()]

    def _url(self, rel):
        path = self.pd.images.file(rel) if rel else None
        return f"/gradio_api/file={path}" if path and os.path.exists(path) else ""

    def _image(self, rel):
        path = self.pd.images.file(rel) if rel else None
        return path if path and os.path.exists(path) else None

    def _dtype(self, class_id):
        return self.disease_type(self.info, class_id)

    def _compare(self, lg, plant_id, before_id, after_id):
        recs = {r.progress_id: r for r in self.pd.progress.for_plant(plant_id)} if plant_id else {}
        b, a = recs.get(before_id), recs.get(after_id)
        if not b or not a or b is a:
            return ""

        def side(r):
            return {"date": local_date(r.record_date), "image_path": r.image_path, "health": r.health_score}
        return ui_style.compare_html(self.texts, lg, side(b), side(a), self._url)

    def listing(self, search, flt, sort, lg):
        """جدول النباتات مع البحث والفلترة والترتيب: (الجدول، أرقام النباتات بنفس الترتيب)."""
        tx = self.texts
        try:
            rows = insights.plant_overview(self.pd)
        except Exception as e:
            print(f"⚠️ {e}")
            return self.gr.update(value=self._message_table(lg, f"⚠️ {tx(lg, 'dataError')}")), []
        q = (search or "").strip().lower()
        if q:
            rows = [r for r in rows if q in " ".join([self.title(r["plant"], lg), r["plant"].location or "", r["plant"].notes or "",
                                                       self.plant_label(r["plant"].species, lg)]).lower()]
        if flt == "fav":
            rows = [r for r in rows if r["plant"].is_favorite]
        elif flt in ("sick", "healthy", "unknown"):
            rows = [r for r in rows if r["state"] == flt]
        if sort == "recent":
            rows.sort(key=lambda r: r["scan"].scan_date if r["scan"] else r["plant"].date_added, reverse=True)
        elif sort == "health":
            rows.sort(key=lambda r: (r["health"] is None, r["health"] if r["health"] is not None else 0))
        else:
            order = {p.plant_id: i for i, p in enumerate(self._order([r["plant"] for r in rows], lg))}
            rows.sort(key=lambda r: order[r["plant"].plant_id])
        state = {"healthy": "🟢", "sick": "🟠", "unknown": "⚪"}
        data = []
        for r in rows:
            p, prog, nxt = r["plant"], r["progress"], r["next"]
            data.append({
                tx(lg, "plantName"): f"{'★ ' if p.is_favorite else ''}{self.title(p, lg)}",
                tx(lg, "colSpecies"): self.plant_label(p.species, lg),
                tx(lg, "plantLocation"): p.location or "",
                tx(lg, "colStatus"): f"{state[r['state']]} {tx(lg, 'state_' + r['state'])}",
                tx(lg, "colHealth"): "" if r["health"] is None else f"{r['health']}%",
                tx(lg, "colLastScan"): local_date(r["scan"].scan_date) if r["scan"] else "",
                tx(lg, "colTreatment"): f"{r['treatment'].treatment_name} · {prog['pct']}%" if prog else "",
                tx(lg, "colNextCare"): f"{nxt.title} · {due_text(tx, lg, nxt)}" if nxt else "",
            })
        if not data:
            return self._message_table(lg, tx(lg, "noMatches")), []
        return pandas.DataFrame(data, columns=self._table_columns(lg)), [r["plant"].plant_id for r in rows]

    def _table_columns(self, lg):
        return [self.texts(lg, k) for k in TABLE_KEYS]

    def _message_table(self, lg, text):
        """رسالة بأول خانة، بنفس أعمدة الجدول (حتى تضل عروض الأعمدة مزبوطة)."""
        cols = self._table_columns(lg)
        return pandas.DataFrame([[text] + [""] * (len(cols) - 1)], columns=cols)

    def _suggestions(self, pid):
        return insights.suggestions(self.pd, pid, self._dtype)

    def _suggestion_label(self, lg, s):
        tx = self.texts
        when = tx(lg, "dueToday") if not s.start_in_days else tx(lg, "dueInDays", n=s.start_in_days)
        return f"{tx(lg, REMINDER_KEY[s.reminder_type])} · {every_text(tx, lg, s.every_days)} · {when} — {tx(lg, s.reason)}"

    def render(self, plant_id, lg, note="", treatment_id=None, before=None, after=None):
        """كل الصفحة لنبتة وحدة (dict: مكوّن → تحديث)."""
        gr, tx, pd = self.gr, self.texts, self.pd
        plants = self._plant_choices(lg)
        ids = [v for _, v in plants]
        plant = pd.plants.get(plant_id) if plant_id in ids else (pd.plants.get(ids[0]) if ids else None)
        out = {self.note: note, self.prog_sel: None,
               self.plant: gr.update(choices=plants, value=plant.plant_id if plant else None, label=tx(lg, "myGarden")),
               self.empty: gr.update(value=tx(lg, "gardenEmpty"), visible=plant is None),
               self.body: gr.update(visible=plant is not None),
               self.confirm_btn: gr.update(value=f"🗑️ {tx(lg, 'deletePlant')}", visible=False),
               self.prog_del: gr.update(visible=False, value=tx(lg, "delete"))}
        labels = {self.edit_acc: "editPlant", self.prog_acc: "progress", self.tr_acc: "treatmentPlans",
                  self.rem_acc: "reminders", self.scans_acc: "scans"}
        out.update({c: gr.update(label=tx(lg, k)) for c, k in labels.items()})
        out.update({self.counts_acc: gr.update(label=f"🔢 {tx(lg, 'plantCounts')}"),
                    self.counts_md: self.counts_text(lg),
                    self.count_species: gr.update(choices=self._species_choices(lg), label=tx(lg, "colSpecies")),
                    self.count_num: gr.update(label=tx(lg, "colCount")),
                    self.count_btn: tx(lg, "save"),
                    self.new_name: gr.update(label=tx(lg, "plantNickname"))})
        out.update({self.add_acc: gr.update(label=f"➕ {tx(lg, 'addPlant')}"),
                    self.table_acc: gr.update(label=f"🗂️ {tx(lg, 'plantsTable')}"),
                    self.np_acc: gr.update(label=f"➕ {tx(lg, 'newPlan')}")})
        out.update({self.save_btn: tx(lg, "save"), self.del_btn: tx(lg, "deletePlant"),
                    self.prog_btn: tx(lg, "addProgressPhoto"), self.cancel_btn: tx(lg, "cancelTreatment"),
                    self.tr_del: tx(lg, "deleteTreatment"), self.rem_done: tx(lg, "markDone"),
                    self.rem_del: tx(lg, "delete"), self.rem_add: tx(lg, "addReminder"),
                    self.add_btn: tx(lg, "addPlant"), self.np_btn: tx(lg, "createPlan"),
                    self.step_btn: tx(lg, "addStep"), self.tr_notes_btn: tx(lg, "save"),
                    self.smart_btn: tx(lg, "smartAdd"), self.smart_title: f"**💡 {tx(lg, 'smartTitle')}**"})
        out[self.rem_type] = gr.update(choices=self._type_choices(lg), label=local(lg, "kind"))
        out[self.rem_add_acc] = gr.update(label=f"➕ {tx(lg, 'addReminder')}")
        out[self.prog_add_acc] = gr.update(label=f"➕ {tx(lg, 'addProgressPhoto')}")
        out[self.rem_every] = gr.update(label=tx(lg, "reminderRepeat"))
        out[self.prog_img] = gr.update(label=tx(lg, "addProgressPhoto"))
        out[self.prog_score] = gr.update(label=tx(lg, "healthScoreOptional"))
        out[self.prog_notes] = gr.update(label=tx(lg, "progressNote"))
        out[self.new_name] = gr.update(label=tx(lg, "plantName"))
        out[self.new_species] = gr.update(choices=self._species_choices(lg), label=tx(lg, "colSpecies"))
        out[self.new_location] = gr.update(label=tx(lg, "plantLocation"))
        out[self.new_notes] = gr.update(label=tx(lg, "plantNotes"))
        out[self.search] = gr.update(label=tx(lg, "search"))
        out[self.filter] = gr.update(choices=self._filter_choices(lg), label=tx(lg, "filterBy"))
        out[self.sort] = gr.update(choices=self._sort_choices(lg), label=tx(lg, "sortBy"))
        out[self.np_name] = gr.update(label=tx(lg, "planName"))
        out[self.np_rescan] = gr.update(label=tx(lg, "planRescanDays"))
        out[self.np_steps] = gr.update(label=tx(lg, "planSteps"), placeholder=tx(lg, "planStepsHint"))
        out[self.np_desc] = gr.update(label=tx(lg, "planDescription"))
        out[self.step_title] = gr.update(label=tx(lg, "stepTitle"))
        out[self.step_due] = gr.update(label=tx(lg, "stepDueDays"))
        if plant is None:
            return out
        pid = plant.plant_id

        # الراس: الصورة، الحالة، الصحة مع الوقت
        scans = pd.scans.for_plant(pid)
        latest = scans[0] if scans else None
        out[self.photo] = self._image(pd.plants.display_image(plant))
        status = ""
        if latest:
            k = "healthy" if latest.status in ("healthy", "resolved") else \
                "warning" if latest.status == "uncertain" else "disease"
            status = (f'<span class="pd-chip pd-k-{k}">{ui_style.esc(status_label(tx, lg, latest.status))}</span> '
                      f'{ui_style.esc(self.class_label(latest.disease_name, lg))}')
        rows = [f"<h3>{'★ ' if plant.is_favorite else ''}{ui_style.esc(self.title(plant, lg))}</h3>",
                f"<div>🌱 {ui_style.esc(self.plant_label(plant.species, lg))}"
                + (f" · {ui_style.esc(plant.variety)}" if plant.variety else "")
                + (f" · ▦ <b>{ui_style.esc(plant.field_code)}</b>" if plant.field_code else "")
                + (f" · 📍 {ui_style.esc(plant.location)}" if plant.location else "") + "</div>",
                (f'<div><span class="pd-chip pd-k-{"healthy" if plant.confirmed_class.endswith("___healthy") else "disease"}">'
                 f'✔ {ui_style.esc(tx(lg, "confirmedDx"))}</span> {ui_style.esc(self.class_label(plant.confirmed_class, lg))}</div>'
                 if plant.confirmed_class else f"<div>{ui_style.esc(tx(lg, 'notConfirmed'))}</div>"),
                f"<div>{status}</div>" if status else "",
                f"<div>{ui_style.esc(tx(lg, 'scansCount', n=len(scans)) or len(scans))}"
                + (f" · {ui_style.esc(tx(lg, 'lastScan', t=local_date(latest.scan_date)))}" if latest else "") + "</div>",
                f"<div>📝 {ui_style.esc(plant.notes)}</div>" if plant.notes else ""]
        out[self.header] = f'<div dir="{"rtl" if lg == "ar" else "ltr"}" class="pd-card">{"".join(rows)}</div>'
        out[self.trend] = ""
        out[self.name] = gr.update(value="" if is_auto_name(plant, self.kinds(plant.species)) else plant.name,
                                   label=tx(lg, "plantNickname"))
        out[self.location] = gr.update(value=plant.location or "", label=tx(lg, "plantLocation"))
        out[self.notes] = gr.update(value=plant.notes or "", label=tx(lg, "plantNotes"))
        out[self.fav] = gr.update(value=plant.is_favorite, label=tx(lg, "favorite"))
        out[self.variety] = gr.update(value=plant.variety or "", label=tx(lg, "variety"))
        out[self.block] = gr.update(value=plant.block or "", label=tx(lg, "fieldBlock"))
        out[self.row_no] = gr.update(value=plant.row_no, label=tx(lg, "fieldRow"))
        out[self.pos_no] = gr.update(value=plant.position_no, label=tx(lg, "fieldPos"))
        own = [c for c in CLASS_IDS if c.split("___")[0] == plant.species]
        own.sort(key=lambda c: not c.endswith("___healthy"))
        out[self.confirmed] = gr.update(
            choices=[(tx(lg, "notConfirmed"), "")] + [(self.class_label(c, lg), c) for c in own],
            value=plant.confirmed_class or "", label=tx(lg, "confirmedDx"))

        # التقدّم: الأقدم أول، المقارنة افتراضياً أول وآخر صورة
        recs = pd.progress.for_plant(pid)
        out[self.prog] = [(self._image(r.image_path) or "", local_date(r.record_date)
                           + ("" if r.health_score is None else f" · {tx(lg, 'healthScore', n=round(r.health_score))}")
                           + (f" · {r.notes}" if r.notes else ""))
                          for r in recs if self._image(r.image_path)] or None
        choices = [(f"{local_date(r.record_date)}"
                    + ("" if r.health_score is None else f" · {round(r.health_score)}%"), r.progress_id) for r in recs]
        ids = [v for _, v in choices]
        before = before if before in ids else (ids[0] if ids else None)
        after = after if after in ids else (ids[-1] if ids else None)
        out[self.before] = gr.update(choices=choices, value=before, label=tx(lg, "before"), visible=len(ids) > 1)
        out[self.after] = gr.update(choices=choices, value=after, label=tx(lg, "after"), visible=len(ids) > 1)
        out[self.compare] = self._compare(lg, pid, before, after)
        series = insights.recovery_series(pd, pid)
        src = {"scan": tx(lg, "srcScan"), "progress": tx(lg, "srcProgress")}
        out[self.recovery] = gr.update(
            value=pandas.DataFrame({"date": insights.day_labels([p["date"] for p in series]),
                                    "health": [p["health"] for p in series],
                                    "source": [src[p["source"]] for p in series]}),
            visible=len(series) > 1, label=tx(lg, "recoveryOverTime"))

        # خطط العلاج
        plans = pd.treatments.for_plant(pid)
        tr_choices = [(f"{p.treatment_name} · {tx(lg, TREATMENT_KEY[p.status])}", p.treatment_id) for p in plans]
        ids = [v for _, v in tr_choices]
        if treatment_id not in ids:
            active = [p.treatment_id for p in plans if p.is_active]
            treatment_id = active[0] if active else (ids[0] if ids else None)
        plan = next((p for p in plans if p.treatment_id == treatment_id), None)
        out[self.tr] = gr.update(choices=tr_choices, value=treatment_id, visible=bool(plans))
        if plan:
            tasks = pd.treatments.tasks(plan.treatment_id)
            prog = insights.treatment_progress(pd, plan)
            out[self.tr_bar] = ui_style.progress_html(tx, lg, prog)
            info = [f"**{plan.treatment_name}** — `{tx(lg, TREATMENT_KEY[plan.status])}`",
                    f"🗓️ {local_date(plan.start_date)}" + (f" → {local_date(plan.end_date)}" if plan.end_date else "")]
            if plan.description:
                info.append(plan.description.replace("\n", "  \n"))
            out[self.tr_info] = "\n\n".join(info)
            out[self.tasks] = gr.update(choices=[(x.title + (f" ({local_date(x.due_date)})" if x.due_date else ""), x.task_id)
                                                 for x in tasks], value=[x.task_id for x in tasks if x.is_completed],
                                        visible=bool(tasks), interactive=plan.status != "cancelled")
        else:
            out[self.tr_bar] = ""
            out[self.tr_info] = tx(lg, "noTreatments")
            out[self.tasks] = gr.update(choices=[], value=[], visible=False)
        editable = bool(plan and plan.status != "cancelled")
        out[self.tr_edit_acc] = gr.update(label=local(lg, "editPlan"), visible=editable)
        out[self.step_title] = gr.update(label=tx(lg, "stepTitle"), visible=editable)
        out[self.step_due] = gr.update(label=tx(lg, "stepDueDays"), visible=editable)
        out[self.tr_notes] = gr.update(value=plan.notes or "" if plan else "", label=tx(lg, "planNotes"), visible=editable)
        out[self.step_btn] = gr.update(value=tx(lg, "addStep"), visible=editable)
        out[self.tr_notes_btn] = gr.update(value=tx(lg, "save"), visible=editable)
        out[self.complete_btn] = gr.update(value=f"✅ {tx(lg, 'completePlan')}", visible=bool(plan and plan.is_active))
        out[self.cancel_btn] = gr.update(value=tx(lg, "cancelTreatment"), visible=bool(plan and plan.is_active))
        out[self.tr_del] = gr.update(value=tx(lg, "deleteTreatment"), visible=plan is not None)
        out[self.np_acc] = gr.update(label=f"➕ {tx(lg, 'newPlan')}", open=not plans)
        out[self.np_name] = gr.update(label=tx(lg, "planName"),
                                      value=tx(lg, "treatmentOf", d=self.class_label(latest.disease_name, lg))
                                      if latest and latest.status in insights.SICK else "")

        # التذكيرات (المفعّلة بس، متل الموبايل) والاقتراحات
        rems = [r for r in pd.reminders.for_plant(pid) if r.is_enabled]
        lines = []
        for r in rems:
            kind = tx(lg, REMINDER_KEY[r.reminder_type])
            flag = "🔴 " if r.days_left() < 0 else ""
            lines.append(f"- ⏰ {flag}**{r.title}**" + ("" if kind == r.title else f" · {kind}")
                         + f" · {due_text(tx, lg, r)} · {every_text(tx, lg, r.every_days)}")
        out[self.rem_list] = "\n".join(lines) or tx(lg, "remindersEmpty")
        out[self.rem] = gr.update(choices=[(f"{r.title} · {due_text(tx, lg, r)}", r.reminder_id) for r in rems],
                                  value=rems[0].reminder_id if rems else None, visible=bool(rems))
        out[self.rem_done] = gr.update(value=tx(lg, "markDone"), visible=bool(rems))
        out[self.snooze_btn] = gr.update(value=f"💤 {tx(lg, 'snooze')}", visible=bool(rems))
        out[self.rem_del] = gr.update(value=tx(lg, "delete"), visible=bool(rems))
        sugs = self._suggestions(pid)
        out[self.smart_pick] = gr.update(choices=[(self._suggestion_label(lg, s), s.key) for s in sugs],
                                         value=[], visible=bool(sugs))
        out[self.smart_btn] = gr.update(value=tx(lg, "smartAdd"), visible=bool(sugs))
        out[self.smart_title] = f"**💡 {tx(lg, 'smartTitle')}**"
        out[self.smart_box] = gr.update(visible=bool(sugs))

        # الفحوصات (الأحدث أول)
        out[self.scans] = "\n".join(
            f"- 🕒 {local_date(s.scan_date)} · **{self.class_label(s.disease_name, lg)}** {s.confidence:.0%} · "
            f"`{status_label(tx, lg, s.status)}`" for s in scans) or "—"
        return out

    # ------------------------------------------------------------------ كتابة
    def _guarded(self, lg, body):
        """بيشغّل تعديل على الداتابيز، وإذا فشل بيرجّع رسالة بدل ما توقف الصفحة."""
        try:
            return body() or ""
        except ValueError as e:
            return f"⚠️ {e}"
        except Exception as e:
            print(f"⚠️ {e}")
            return f"⚠️ {self.texts(lg, 'dataError')}"

    def outputs(self):
        return [self.plant, self.empty, self.body, self.photo, self.header, self.trend, self.edit_acc,
                self.name, self.location, self.notes, self.fav, self.variety, self.block, self.row_no, self.pos_no,
                self.confirmed, self.save_btn, self.del_btn, self.confirm_btn,
                self.prog_acc, self.recovery, self.prog, self.prog_del, self.before, self.after, self.compare,
                self.prog_img, self.prog_score, self.prog_notes, self.prog_btn,
                self.tr_acc, self.tr, self.tr_bar, self.tr_info, self.tasks, self.step_title, self.step_due,
                self.step_btn, self.tr_notes, self.tr_notes_btn, self.complete_btn, self.cancel_btn, self.tr_del,
                self.np_acc, self.np_name, self.np_rescan, self.np_steps, self.np_desc, self.np_btn,
                self.rem_acc, self.rem_list, self.rem, self.rem_done, self.snooze_btn, self.rem_del, self.rem_type,
                self.rem_every, self.rem_add, self.smart_title, self.smart_pick, self.smart_btn,
                self.tr_edit_acc, self.prog_add_acc, self.rem_add_acc, self.smart_box,
                self.scans_acc, self.scans, self.note, self.prog_sel,
                self.add_acc, self.table_acc, self.new_name, self.new_species, self.new_location, self.new_notes,
                self.add_btn, self.search, self.filter, self.sort,
                self.counts_acc, self.counts_md, self.count_species, self.count_num, self.count_btn]

    def wire(self, lang, tab, refresh_also=()):
        """refresh_also: [(fn(lang), outputs)] بيتحدّثوا بعد كل تعديل (الراس، السجل، لوحة الأرقام)."""
        gr, pd, tx = self.gr, self.pd, self.texts
        outs = self.outputs()
        list_in = [self.search, self.filter, self.sort, lang]
        list_out = [self.table, self.table_ids]

        def on(event, fn, inputs, also=True):
            """تعديل: بيرسم الصفحة، وبعدين بيحدّث الجدول (وباقي الواجهة إذا also)."""
            ev = event(fn, inputs=inputs, outputs=outs).then(self.listing, inputs=list_in, outputs=list_out)
            if also:
                for f, f_outs in refresh_also:
                    ev = ev.then(f, inputs=[lang], outputs=f_outs)
            return ev

        def show(pid, lg):
            return self.render(pid, lg)

        on(tab.select, show, [self.plant, lang], also=False)
        on(lang.change, show, [self.plant, lang], also=False)
        self.plant.input(show, inputs=[self.plant, lang], outputs=outs)
        for c in (self.search, self.sort):
            c.change(self.listing, inputs=list_in, outputs=list_out)
        self.filter.input(self.listing, inputs=list_in, outputs=list_out)

        def pick_row(ids, lg, evt: gr.SelectData):
            i = evt.index[0] if isinstance(evt.index, (list, tuple)) else evt.index
            pid = ids[i] if isinstance(i, int) and 0 <= i < len(ids) else None
            return self.render(pid, lg) if pid else {}

        self.table.select(pick_row, inputs=[self.table_ids, lang], outputs=outs)

        # النباتات
        def add_plant(name, species, location, notes, lg):
            # الاسم اختياري: النبتة بتاخد رقم بنوعها (تفاح #3)
            name = (name or "").strip() or (self.plant_label(species, lg) if species else "")
            if not name or not species:
                return {**self.render(None, lg, f"⚠️ {tx(lg, 'plantNeedsNameSpecies')}"),
                        self.add_acc: gr.update(open=True)}
            try:
                p = pd.plants.insert(Plant(name=name, species=species, location=(location or "").strip() or None,
                                           notes=(notes or "").strip() or None))
            except Exception as e:
                print(f"⚠️ {e}")
                return self.render(None, lg, f"⚠️ {tx(lg, 'dataError')}")
            return {**self.render(p.plant_id, lg, f"✅ {tx(lg, 'plantAdded', p=self.title(p, lg))}"),
                    self.new_name: "", self.new_location: "", self.new_notes: "", self.new_species: None,
                    self.add_acc: gr.update(open=False)}

        on(self.add_btn.click, add_plant, [self.new_name, self.new_species, self.new_location, self.new_notes, lang])

        def set_count(species, n, pid, lg):
            if not species:
                return self.render(pid, lg, f"⚠️ {tx(lg, 'colSpecies')}")
            n = max(0, min(99, int(n or 0)))

            def body():
                kept = pd.plants.set_count(species, n, self.plant_label(species, lg))
                if kept:
                    return f"⚠️ {tx(lg, 'countKept', p='، '.join(self.title(p, lg) for p in kept))}"
                return f"✅ {self.plant_label(species, lg)}: {n}"
            note = self._guarded(lg, body)
            first = next(iter(pd.plants.of_species(species)), None)
            return {**self.render(pid if pd.plants.get(pid or "") else (first.plant_id if first else None), lg, note),
                    self.counts_acc: gr.update(open=True)}

        on(self.count_btn.click, set_count, [self.count_species, self.count_num, self.plant, lang])
        self.count_species.input(lambda sp: pd.plants.counts_by_species().get(sp, 0),
                                 inputs=[self.count_species], outputs=[self.count_num])

        def save(pid, name, location, notes, fav, variety, block, row_no, pos_no, confirmed, lg):
            name = (name or "").strip()

            def body():
                p = pd.plants.get(pid)
                b = normalize_block(block)
                r = int(row_no) if row_no not in (None, "") else None
                ps = int(pos_no) if pos_no not in (None, "") else None
                if len({b is None, r is None, ps is None}) > 1:
                    return f"⚠️ {tx(lg, 'spotIncomplete')}"
                p.name = name or self.plant_label(p.species, lg)  # الاسم اختياري
                p.location, p.notes, p.is_favorite = (location or "").strip() or None, \
                    (notes or "").strip() or None, bool(fav)
                p.variety = (variety or "").strip() or None
                p.block, p.row_no, p.position_no = b, r, ps
                if (confirmed or None) != p.confirmed_class:
                    p.confirmed_class = confirmed or None
                    p.confirmed_at = now() if p.confirmed_class else None
                try:
                    pd.plants.update(p)
                except SpotTakenError as e:
                    return f"⚠️ {tx(lg, 'spotTaken', p=self.title(e.other, lg))}"
                return f"✅ {tx(lg, 'save')}"
            return self.render(pid, lg, self._guarded(lg, body))

        on(self.save_btn.click, save, [self.plant, self.name, self.location, self.notes, self.fav, self.variety,
                                       self.block, self.row_no, self.pos_no, self.confirmed, lang])
        self.del_btn.click(lambda lg: (gr.update(visible=True), f"⚠️ {tx(lg, 'deletePlantConfirm')}"),
                           inputs=[lang], outputs=[self.confirm_btn, self.note])
        on(self.confirm_btn.click, lambda pid, lg: self.render(None, lg, self._guarded(lg, lambda: pd.plants.delete(pid))),
           [self.plant, lang])

        # التقدّم
        def add_photo(pid, img, score, notes, lg):
            if img is None:
                return self.render(pid, lg, f"⚠️ {tx(lg, 'photoRequired')}")

            def body():
                ok, buf = cv2.imencode(".jpg", cv2.cvtColor(img, cv2.COLOR_RGB2BGR), [cv2.IMWRITE_JPEG_QUALITY, 85])
                if not ok:
                    raise OSError("JPEG encoding failed")
                health = None if score in (None, "") else max(0.0, min(100.0, float(score)))
                pd.progress.add_photo(pid, buf.tobytes(), health_score=health, notes=(notes or "").strip() or None)
                return f"✅ {tx(lg, 'addedToProgress')}"
            msg = self._guarded(lg, body)
            out = self.render(pid, lg, msg)
            if msg.startswith("✅"):
                out.update({self.prog_img: None, self.prog_score: None, self.prog_notes: ""})
            return out

        on(self.prog_btn.click, add_photo, [self.plant, self.prog_img, self.prog_score, self.prog_notes, lang])

        def pick_progress(pid, evt: gr.SelectData):
            recs = [r for r in pd.progress.for_plant(pid) if self._image(r.image_path)] if pid else []
            i = evt.index[0] if isinstance(evt.index, (list, tuple)) else evt.index
            rid = recs[i].progress_id if isinstance(i, int) and 0 <= i < len(recs) else None
            return rid, gr.update(visible=rid is not None)

        self.prog.select(pick_progress, inputs=[self.plant], outputs=[self.prog_sel, self.prog_del])
        on(self.prog_del.click, lambda pid, rid, lg: self.render(pid, lg, self._guarded(lg, lambda: pd.progress.delete(rid))),
           [self.plant, self.prog_sel, lang])
        for dd in (self.before, self.after):
            dd.input(lambda pid, b, a, lg: self._compare(lg, pid, b, a), inputs=[self.plant, self.before, self.after, lang],
                     outputs=[self.compare])

        # العلاج
        self.tr.input(lambda pid, t, lg: self.render(pid, lg, treatment_id=t), inputs=[self.plant, self.tr, lang],
                      outputs=outs)

        def set_tasks(pid, t, done, lg):
            def body():
                done_ids = set(done or [])
                for task in pd.treatments.tasks(t):
                    if task.is_completed != (task.task_id in done_ids):
                        pd.treatments.set_task_done(task, task.task_id in done_ids)
            return self.render(pid, lg, self._guarded(lg, body), treatment_id=t)

        on(self.tasks.input, set_tasks, [self.plant, self.tr, self.tasks, lang])

        def add_step(pid, t, title, due, lg):
            if not (title or "").strip():
                return self.render(pid, lg, f"⚠️ {tx(lg, 'stepRequired')}", treatment_id=t)
            msg = self._guarded(lg, lambda: pd.treatments.add_step(t, title, due) and f"✅ {tx(lg, 'stepAdded')}")
            out = self.render(pid, lg, msg, treatment_id=t)
            if msg.startswith("✅"):
                out.update({self.step_title: "", self.step_due: None})
            return out

        on(self.step_btn.click, add_step, [self.plant, self.tr, self.step_title, self.step_due, lang])

        def save_plan_notes(pid, t, notes, lg):
            def body():
                plan = pd.treatments.get(t)
                plan.notes = (notes or "").strip() or None
                pd.treatments.update(plan)
                return f"✅ {tx(lg, 'save')}"
            return self.render(pid, lg, self._guarded(lg, body), treatment_id=t)

        on(self.tr_notes_btn.click, save_plan_notes, [self.plant, self.tr, self.tr_notes, lang])

        def set_plan_status(status, msg_key):
            def fn(pid, t, lg):
                def body():
                    pd.treatments.set_status(pd.treatments.get(t), status)
                    return f"✅ {tx(lg, msg_key)}"
                return self.render(pid, lg, self._guarded(lg, body), treatment_id=t)
            return fn

        on(self.complete_btn.click, set_plan_status("completed", "planCompleted"), [self.plant, self.tr, lang])
        on(self.cancel_btn.click, set_plan_status("cancelled", "tCancelled"), [self.plant, self.tr, lang])
        on(self.tr_del.click, lambda pid, t, lg: self.render(pid, lg, self._guarded(lg, lambda: pd.treatments.delete(t))),
           [self.plant, self.tr, lang])

        def new_plan(pid, name, rescan, steps, desc, lg):
            if not (name or "").strip():
                return {**self.render(pid, lg, f"⚠️ {tx(lg, 'planNameRequired')}"), self.np_acc: gr.update(open=True)}
            # الفحص المريض الأخير (إذا ما إلو علاج نشط) بينربط بالخطة، فحالته بتصير "عم يتعالج"
            s = insights.latest_scan(pd, pid)
            scan_id = s.scan_id if s and s.status == "active" else None
            days = int(rescan or 0)
            holder = {}

            def body():
                holder["t"] = pd.treatments.create_plan(
                    pid, name, (steps or "").splitlines(), description=(desc or "").strip() or None,
                    rescan_title=tx(lg, "rescanTask") if days else None, rescan_days=days, scan_id=scan_id)
                return f"✅ {tx(lg, 'treatmentStarted')}"
            msg = self._guarded(lg, body)
            out = self.render(pid, lg, msg, treatment_id=holder["t"].treatment_id if "t" in holder else None)
            if "t" in holder:
                out.update({self.np_steps: "", self.np_desc: "", self.np_acc: gr.update(open=False)})
            return out

        on(self.np_btn.click, new_plan, [self.plant, self.np_name, self.np_rescan, self.np_steps, self.np_desc, lang])

        # التذكيرات
        self.rem_type.input(lambda k: DEFAULT_EVERY.get(k, 7), inputs=[self.rem_type], outputs=[self.rem_every])

        def add_reminder(pid, kind, every, lg):
            def body():
                days = int(every or 0)
                pd.reminders.insert(Reminder(plant_id=pid, title=tx(lg, REMINDER_KEY[kind]), reminder_type=kind,
                                             scheduled_at=date_only(now()) + timedelta(days=days),
                                             repeat_rule=every_days_rule(days) if days else None))
                return f"✅ {tx(lg, 'scheduleReminder')}"
            return self.render(pid, lg, self._guarded(lg, body))

        on(self.rem_add.click, add_reminder, [self.plant, self.rem_type, self.rem_every, lang])

        def reminder_action(action):
            def fn(pid, r, lg):
                def body():
                    rem = pd.reminders.get(r)
                    if rem is None:
                        return ""
                    if action == "done":
                        pd.reminders.mark_done(rem)
                    elif action == "snooze":
                        pd.reminders.snooze(rem, 1)
                        return f"💤 {tx(lg, 'snoozed')}"
                    else:
                        pd.reminders.delete(r)
                return self.render(pid, lg, self._guarded(lg, body))
            return fn

        on(self.rem_done.click, reminder_action("done"), [self.plant, self.rem, lang])
        on(self.snooze_btn.click, reminder_action("snooze"), [self.plant, self.rem, lang])
        on(self.rem_del.click, reminder_action("delete"), [self.plant, self.rem, lang])

        def add_suggested(pid, keys, lg):
            if not keys:
                return self.render(pid, lg, f"⚠️ {tx(lg, 'smartPickOne')}")

            def body():
                n = 0
                for s in self._suggestions(pid):
                    if s.key in keys:
                        insights.apply_suggestion(pd, pid, s, tx(lg, REMINDER_KEY[s.reminder_type]))
                        n += 1
                return f"✅ {tx(lg, 'smartAdded', n=n)}"
            return self.render(pid, lg, self._guarded(lg, body))

        on(self.smart_btn.click, add_suggested, [self.plant, self.smart_pick, lang])


def build(gr, pd, texts, start, class_label, plant_label, info, disease_type, species=()):
    return Garden(gr, pd, texts, start, class_label, plant_label, info, disease_type, species)


__all__ = ["Garden", "Plant", "build", "start_treatment", "status_label"]

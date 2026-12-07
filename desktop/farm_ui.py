"""حساب المزارع على الكمبيوتر: لوحة تجهيز المزرعة (أول تشغيل) و"مزرعتي".

متل معالج الموبايل: الحساب (لوحة المزامنة ☁️ فوق) ← اسم المزارع والمزرعة ← عدد النباتات من كل نوع.
لما تتجهّز، النباتات اللي كانت قبل (وفحوصاتها) بتروح عالأرشيف بدون ما ينمسح شي، وبتنعمل نباتات
المزرعة بالعدد اللي حدّده المزارع (تفاح #1، #2...). عدد النباتات بعدين بيتعدّل من 🪴 الحديقة.
"""


class FarmSetup:
    MAX = 99

    def __init__(self, gr, pd, texts, sync, species, kind_name):
        self.gr, self.pd, self.texts, self.sync = gr, pd, texts, sync
        self.species = list(species)
        self.kind_name = kind_name  # fn(species, lang)

    def tx(self, lg, key, **fmt):
        return self.texts(lg, key, **fmt)

    def profile(self):
        try:
            return self.pd.farm.get()
        except Exception as e:  # الداتابيز ما بتوقّف الواجهة
            print(f"⚠️ ما قدرت اقرأ المزرعة: {e}")
            return None

    # ------------------------------------------------------------ البناء
    def button_label(self, lg):
        f = self.profile()
        return f"🧑‍🌾 {f.farmer_name}" if f else f"🧑‍🌾 {self.tx(lg, 'farmSetupTitle')}"

    def build_button(self, start):
        self.open_btn = self.gr.Button(self.button_label(start), size="sm",
                                       variant="secondary" if self.profile() else "primary")
        return self.open_btn

    def build_panel(self, start):
        gr = self.gr
        f = self.profile()
        with gr.Column(visible=f is None, elem_classes=["pd-card"]) as self.panel:
            self.title = gr.Markdown(self._title(start, f))
            self.account = gr.Markdown(self._account(start), visible=f is None)
            with gr.Row():
                self.farmer = gr.Textbox(label=self.tx(start, "farmerName"), value=f.farmer_name if f else "",
                                         max_lines=1, max_length=80)
                self.farm_name = gr.Textbox(label=self.tx(start, "farmName"), value=(f.farm_name or "") if f else "",
                                            max_lines=1, max_length=120)
            with gr.Column(visible=f is None) as self.counts_box:
                self.counts_hint = gr.Markdown(self.tx(start, "plantCountsHint"))
                self.counts = []
                kinds = sorted(self.species, key=lambda sp: self.kind_name(sp, start).lower())
                self.order = kinds
                for i in range(0, len(kinds), 4):
                    with gr.Row():
                        for sp in kinds[i:i + 4]:
                            self.counts.append(gr.Number(value=0, minimum=0, maximum=self.MAX, precision=0, step=1,
                                                         label=self.kind_name(sp, start), min_width=120))
                self.archive_note = gr.Markdown(self._archive_note(start))
            self.counts_later = gr.Markdown(self._counts_later(start), visible=f is not None)
            with gr.Row():
                self.finish_btn = gr.Button(self._finish_label(start, f), variant="primary")
                self.later_btn = gr.Button(self.tx(start, "farmLater"), variant="secondary")
        return self.panel

    def _title(self, lg, f):
        return f"### 🧑‍🌾 {self.tx(lg, 'farmProfile' if f else 'farmSetupTitle')}\n{'' if f else self.tx(lg, 'farmSetupSub')}"

    def _account(self, lg):
        s = self.sync
        if s and s.signed_in:
            return "☁️ " + self.tx(lg, "farmAccountSignedIn", e=getattr(s.client, "email", "") or "")
        return f"☁️ {self.tx(lg, 'farmAccountHint')}\n\n_{self.tx(lg, 'farmAccountSkip')}_"

    def _archive_note(self, lg):
        old = self.pd.plants.all()
        if not old:
            return ""
        scans = sum(len(self.pd.scans.for_plant(p.plant_id)) for p in old)
        return "📦 " + self.tx(lg, "farmArchiveNote", p=len(old), s=scans)

    def _counts_later(self, lg):
        n = sum(self.pd.plants.counts_by_species().values())
        return f"{self.tx(lg, 'farmSummary', n=n)} · 🪴 {self.tx(lg, 'plantCounts')}"

    def _finish_label(self, lg, f):
        return self.tx(lg, "save" if f else "farmFinish") or "Save"

    # ------------------------------------------------------------ الحالة
    def outputs(self):
        return [self.open_btn, self.panel, self.title, self.account, self.farmer, self.farm_name, self.counts_box,
                self.counts_hint, self.archive_note, self.counts_later, self.finish_btn, self.later_btn] + self.counts

    def render(self, lg, visible=None, reset_counts=False):
        gr = self.gr
        f = self.profile()
        if visible is None:
            visible = f is None
        ups = [gr.update(value=self.button_label(lg), variant="secondary" if f else "primary"),
               gr.update(visible=visible),
               self._title(lg, f),
               gr.update(value=self._account(lg), visible=f is None),
               gr.update(label=self.tx(lg, "farmerName"), **({"value": f.farmer_name} if f else {})),
               gr.update(label=self.tx(lg, "farmName"), **({"value": f.farm_name or ""} if f else {})),
               gr.update(visible=f is None),
               self.tx(lg, "plantCountsHint"),
               self._archive_note(lg),
               gr.update(value=self._counts_later(lg), visible=f is not None),
               gr.update(value=self._finish_label(lg, f)),
               gr.update(value=self.tx(lg, "farmLater"))]
        ups += [gr.update(label=self.kind_name(sp, lg), **({"value": 0} if reset_counts else {})) for sp in self.order]
        return ups

    def finish(self, lg, farmer, farm_name, *counts):
        """تجهيز المزرعة (أو حفظ اسم المزارع إذا مجهّزة). بيرجّع (رسالة، تمام؟)."""
        farmer = (farmer or "").strip()
        if not farmer:
            return self.tx(lg, "farmerNameRequired"), False
        f = self.profile()
        if f:
            f.farmer_name, f.farm_name = farmer, (farm_name or "").strip() or None
            self.pd.farm.save(f)
            self._push()
            return "✅", True
        counts = {sp: int(n or 0) for sp, n in zip(self.order, counts) if int(n or 0) > 0}
        old = [p.plant_id for p in self.pd.plants.all()]
        # إذا مسجّل دخول: يمكن المزرعة موجودة بالحساب (من الموبايل)
        if self.sync and self.sync.signed_in:
            self.sync.run_once()
            if self.pd.farm.get() is not None:
                self.pd.plants.archive(old)
                self._push()
                return self.tx(lg, "farmFound"), True
        if not counts:
            return self.tx(lg, "farmNoCounts"), False
        self.pd.farm.set_up(farmer, counts, old, lambda sp: self.kind_name(sp, lg), farm_name=farm_name)
        self._push()
        return self.tx(lg, "farmDone"), True

    def _push(self):
        if self.sync and self.sync.signed_in:
            try:
                self.sync.sync_now()
            except Exception as e:
                print(f"⚠️ مزامنة: {e}")

    # ------------------------------------------------------------ الأحداث
    def wire(self, lang, refresh_also=()):
        gr = self.gr
        outs = self.outputs()
        shown = {"on": self.profile() is None}

        def toggle(lg):
            shown["on"] = not shown["on"]
            shown["manual"] = shown["on"]
            return self.render(lg, visible=shown["on"])

        def later(lg):
            shown["on"] = False
            return self.render(lg, visible=False)

        def on_finish(lg, farmer, farm_name, *counts):
            msg, ok = self.finish(lg, farmer, farm_name, *counts)
            if ok:
                gr.Info(msg)
                shown["on"] = False
                return self.render(lg, visible=False, reset_counts=True)
            gr.Warning(msg)
            return [gr.update() for _ in outs]

        def relabel(lg):
            return self.render(lg, visible=shown["on"])

        def on_remote(lg):
            # المزرعة وصلت من الحساب (اتجهّزت عالموبايل): لوحة التجهيز بتتسكّر لحالها
            if shown["on"] and not shown.get("manual") and self.profile() is not None:
                shown["on"] = False
            return relabel(lg)

        self.open_btn.click(toggle, inputs=[lang], outputs=outs)
        self.later_btn.click(later, inputs=[lang], outputs=outs)
        ev = self.finish_btn.click(on_finish, inputs=[lang, self.farmer, self.farm_name] + self.counts, outputs=outs)
        for fn, f_outs in refresh_also:
            ev = ev.then(fn, inputs=[lang], outputs=f_outs)
        lang.change(relabel, inputs=[lang], outputs=outs)
        return on_remote

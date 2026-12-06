"""
مؤشّر المزامنة السحابية بواجهة الكمبيوتر (نفس SyncIndicator بالموبايل): الحالة، آخر مزامنة، كم تغيير
مستني، والخطأ إذا في. ولوحة صغيرة لتسجيل الدخول وزر "زامن هلق". المنطق كله بـ plant_data.cloud_sync.
"""
import ui_style
from plant_data import parse_ts
from plant_data.cloud import CloudError

STATE = {"synced": ("syncSynced", "healthy", "☁️"), "syncing": ("syncSyncing", "healthy", "🔄"),
         "offline": ("syncOffline", "warning", "📴"), "error": ("syncError", "disease", "⚠️"),
         "signed_out": ("syncSignedOut", "warning", "☁️")}

CSS = """
.pd-sync { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; font-size: 12px; }
.pd-sync small { opacity: .75; }
.pd-sync .pd-err { color: #C62828; opacity: 1; }
.dark .pd-sync .pd-err { color: #EF9A9A; }
/* لوحة المزامنة فوق: قسمين (الخادم والحساب) جنب بعض، والأزرار تحتهم */
#pd_sync_acc { margin: 4px 0 10px; }
#pd_sync_acc .pd-sync-sec { border-radius: 14px; padding: 12px 14px 6px; background: rgba(127,127,127,.06);
  border: 1px solid rgba(127,127,127,.18); }
#pd_sync_acc .pd-sync-head { background: transparent !important; border: none !important; box-shadow: none !important;
  backdrop-filter: none !important; -webkit-backdrop-filter: none !important;
  padding: 0 4px !important; min-height: 0 !important; }
#pd_sync_acc .pd-sync-head h4 { margin: 0; font-size: 15px; opacity: .9; }
#pd_sync_acc .pd-sync-btns { margin-top: 6px; gap: 8px; }
#pd_sync_acc .pd-sync-btns button { max-width: 220px; }
"""

# نصوص صغيرة خاصة بلوحة الكمبيوتر (مو موجودة بنصوص الموبايل)
LOCAL = {"show": {"ar": "👁️ إظهار كلمة المرور والمفتاح", "en": "👁️ Show password and key",
                  "tr": "👁️ Şifreyi ve anahtarı göster"},
         "server": {"ar": "🖥️ الخادم (Supabase)", "en": "🖥️ Server (Supabase)", "tr": "🖥️ Sunucu (Supabase)"},
         "account": {"ar": "👤 الحساب", "en": "👤 Account", "tr": "👤 Hesap"}}


def local(lang, key):
    return LOCAL[key].get(lang, LOCAL[key]["en"])


def rtl(text, lang):
    # نفس wrap_dir بـ app.py: العربي من اليمين لليسار
    return f'<div dir="rtl" style="text-align:right">\n\n{text}\n\n</div>' if lang == "ar" else text


def when(iso):
    return parse_ts(iso).strftime("%Y-%m-%d %H:%M") if iso else ""


def chip_html(texts, lang, st):
    key, kind, icon = STATE.get(st["state"], STATE["error"])
    parts = [f'<span class="pd-chip pd-k-{kind}">{icon} {ui_style.esc(texts(lang, key))}</span>']
    if st["state"] != "signed_out" or st["last_sync_at"]:
        parts.append(f"<small>{ui_style.esc(texts(lang, 'syncLast', t=when(st['last_sync_at'])) if st['last_sync_at'] else texts(lang, 'syncNever'))}</small>")
    if st["pending"]:
        parts.append(f"<small>{ui_style.esc(texts(lang, 'syncPending', n=st['pending']))}</small>")
    if st["error"] and st["state"] in ("error", "offline", "signed_out"):
        parts.append(f'<small class="pd-err">{ui_style.esc(st["error"])}</small>')
    return f'<div dir="{"rtl" if lang == "ar" else "ltr"}" class="pd-sync">{"".join(parts)}</div>'


class SyncPanel:
    def __init__(self, gr, svc, texts, start):
        self.gr, self.svc, self.texts = gr, svc, texts
        t = lambda k, **f: texts(start, k, **f)  # noqa: E731
        st = svc.status()
        self.chip = gr.HTML(chip_html(texts, start, st))
        self.timer = gr.Timer(2.0)
        self.seen = gr.State(st["changes"])

    def build_panel(self, start):
        gr, t = self.gr, (lambda k, **f: self.texts(start, k, **f))
        st = self.svc.status()
        with gr.Accordion(f"☁️ {t('syncTitle')}", open=False, elem_id="pd_sync_acc") as self.acc:
            self.info = gr.Markdown(self._info(start, st))
            with gr.Row(equal_height=True):
                with gr.Column(elem_classes=["pd-sync-sec"]):
                    self.server_head = gr.Markdown(rtl(f"#### {local(start, 'server')}", start), elem_classes=["pd-sync-head"])
                    self.url = gr.Textbox(value=st["url"] or "", label=t("syncUrl"), max_lines=1,
                                          placeholder="https://<project>.supabase.co")
                    self.key = gr.Textbox(label=t("syncKey"), type="password", max_lines=1,
                                          placeholder="••••" if st["configured"] else "")
                with gr.Column(elem_classes=["pd-sync-sec"]):
                    self.account_head = gr.Markdown(rtl(f"#### {local(start, 'account')}", start), elem_classes=["pd-sync-head"])
                    self.email = gr.Textbox(label=t("syncEmail"), max_lines=1)
                    self.password = gr.Textbox(label=t("syncPassword"), type="password", max_lines=1)
                    with gr.Row():
                        self.show = gr.Checkbox(label=local(start, "show"), value=False)
                        self.create = gr.Checkbox(label=t("syncCreate"), value=False)
            with gr.Row(elem_classes=["pd-sync-btns"]):
                self.sign_in_btn = gr.Button(t("syncSignIn"), variant="primary", size="sm")
                self.sync_btn = gr.Button(f"🔄 {t('syncNow')}", size="sm", visible=self.svc.signed_in)
                self.sign_out_btn = gr.Button(t("syncSignOut"), size="sm", visible=self.svc.signed_in)
            self.note = gr.Markdown("")

    def _info(self, lg, st):
        lines = [self.texts(lg, "syncSignedInAs", e=st["email"]) if st["email"] else self.texts(lg, "syncSetupHint")]
        if st["conflicts"]:
            lines.append(self.texts(lg, "syncConflicts", n=st["conflicts"]))
        return rtl("\n\n".join(lines), lg)

    def labels(self, lg):
        gr, t = self.gr, (lambda k, **f: self.texts(lg, k, **f))
        st = self.svc.status()
        signed = self.svc.signed_in
        return {self.acc: gr.update(label=f"☁️ {t('syncTitle')}"), self.info: self._info(lg, st),
                self.url: gr.update(label=t("syncUrl")), self.key: gr.update(label=t("syncKey")),
                self.email: gr.update(label=t("syncEmail"), visible=not signed),
                self.password: gr.update(label=t("syncPassword"), visible=not signed, value=""),
                self.create: gr.update(label=t("syncCreate"), visible=not signed),
                self.show: gr.update(label=local(lg, "show")),
                self.server_head: rtl(f"#### {local(lg, 'server')}", lg), self.account_head: rtl(f"#### {local(lg, 'account')}", lg),
                self.sign_in_btn: gr.update(value=t("syncSignIn"), visible=not signed),
                self.sync_btn: gr.update(value=f"🔄 {t('syncNow')}", visible=signed),
                self.sign_out_btn: gr.update(value=t("syncSignOut"), visible=signed),
                self.chip: chip_html(self.texts, lg, st)}

    def wire(self, lang, on_remote_change=None):
        """on_remote_change: [(fn(lang), outputs)] تتحدّث لما توصل تغييرات من السحابة."""
        gr, svc, tx = self.gr, self.svc, self.texts
        outs = [self.acc, self.info, self.url, self.key, self.email, self.password, self.create, self.sign_in_btn,
                self.sync_btn, self.sign_out_btn, self.chip, self.show, self.server_head, self.account_head]

        # 👁️ إظهار/إخفاء كلمة المرور والمفتاح (بيغيّر طريقة العرض بس، وكلمة المرور ما بتنبعت)
        def toggle_show(on):
            kind = "text" if on else "password"
            return gr.update(type=kind), gr.update(type=kind)

        self.show.change(toggle_show, inputs=[self.show], outputs=[self.password, self.key], show_progress="hidden")

        def sign_in(url, key, email, password, create, lg):
            note = ""
            try:
                if url.strip() and (key.strip() or not svc.configured or url.strip().rstrip("/") != svc.status()["url"]):
                    svc.configure(url, key if key.strip() else (svc.client.key if svc.client else ""))
                res = svc.sign_in(email, password, create=create)
                note = f"✅ {tx(lg, 'syncSynced')}" if res == "ok" else f"📧 {tx(lg, 'syncConfirmEmail')}"
            except ValueError as e:
                note = f"⚠️ {tx(lg, 'syncBadUrl') if 'https' in str(e) else e}"
            except CloudError as e:
                note = f"⚠️ {e}"
            return {**self.labels(lg), self.note: note}

        self.sign_in_btn.click(sign_in, inputs=[self.url, self.key, self.email, self.password, self.create, lang],
                               outputs=outs + [self.note])

        def sync_now(lg):
            svc.sync_now()
            return {**self.labels(lg), self.note: ""}

        self.sync_btn.click(sync_now, inputs=[lang], outputs=outs + [self.note])

        def sign_out(lg):
            svc.sign_out()
            return {**self.labels(lg), self.note: ""}

        self.sign_out_btn.click(sign_out, inputs=[lang], outputs=outs + [self.note])
        lang.change(self.labels, inputs=[lang], outputs=outs)

        extra = [o for _, fn_outs in (on_remote_change or []) for o in fn_outs]

        def tick(seen, lg):
            st = svc.status()
            out = {self.chip: chip_html(tx, lg, st), self.seen: st["changes"]}
            if st["changes"] != seen:
                for fn, fn_outs in on_remote_change or []:
                    res = fn(lg)
                    out.update(res if isinstance(res, dict) else dict(zip(fn_outs, res)))
            return out

        self.timer.tick(tick, inputs=[self.seen, lang], outputs=[self.chip, self.seen] + extra,
                        show_progress="hidden")

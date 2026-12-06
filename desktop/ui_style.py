"""
شكل واجهة الكمبيوتر متل تطبيق الموبايل: نفس الأخضر، ألواح زجاجية (glassmorphism)، زوايا مدوّرة، فاتح وغامق،
وبطاقات النتيجة نفسها (التشخيص مع حلقة الثقة، خطر المرض، العلاج طبيعي/كيميائي) ونصيحة الموسم بالراس.

النصوص من phone_texts.json (بيطلع من sync_phone_texts.py، من ملفات تطبيق الموبايل نفسه).
إذا الملف مش موجود، الواجهة بتشتغل عادي بس بدون هالبطاقات الإضافية.
"""
import html
import json
import os
from datetime import datetime

BRAND = "#2E7D32"
COLORS = {  # نفس StatusColors بـ lib/theme.dart: (فاتح، غامق)
    "healthy": ("#2E7D32", "#81C784"),
    "disease": ("#E65100", "#FFB74D"),
    "warning": ("#B28704", "#FFE082"),
}


DESKTOP_TEXTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "desktop_texts.json")


class PhoneTexts:
    """نصوص الموبايل (phone_texts.json)، ومعها نصوص الكمبيوتر بس (desktop_texts.json: اللوحة، التقارير...)."""

    def __init__(self, path, desktop=DESKTOP_TEXTS):
        self.data = {}
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                self.data = json.load(f)
        else:
            print(f"ℹ️ ما لقيت {path} (شغّل sync_phone_texts.py)، الواجهة رح تشتغل بدون بطاقات الموبايل.")
        self.desktop = {}
        if desktop and os.path.exists(desktop):
            with open(desktop, encoding="utf-8") as f:
                self.desktop = json.load(f).get("strings", {})

    def __bool__(self):
        return bool(self.data)

    def __call__(self, lang, key, **fmt):
        s, d = self.data.get("strings", {}), self.desktop
        text = (s.get(lang, {}).get(key) or d.get(lang, {}).get(key)
                or s.get("en", {}).get(key) or d.get("en", {}).get(key) or "")
        for k, v in fmt.items():
            text = text.replace("{" + k + "}", str(v))
        return text

    def season_tip(self, lang, now=None):
        """نصيحة اليوم: نفس seasonalTipFor بالموبايل (بتتغيّر كل يوم ضمن نصايح الموسم)."""
        now = now or datetime.now()
        season = {3: "spring", 4: "spring", 5: "spring", 6: "summer", 7: "summer", 8: "summer",
                  9: "autumn", 10: "autumn", 11: "autumn"}.get(now.month, "winter")
        tips = self.data.get("seasonal", {}).get(season, {})
        lst = tips.get(lang) or tips.get("en") or []
        return lst[(now.timetuple().tm_yday - 1) % len(lst)] if lst else ""

    def treatment(self, kind_type, kind, lang):
        by_lang = self.data.get("treatments", {}).get(kind_type, {}).get(kind, {})
        return by_lang.get(lang) or by_lang.get("en") or []


def _dir(lang):
    return "rtl" if lang == "ar" else "ltr"


def esc(s):
    return html.escape(str(s), quote=True)


# ------------------------------------------------------------------ الثيم
def make_theme(gr):
    """ثيم Gradio بألوان الموبايل (lib/theme.dart)، فاتح وغامق."""
    green = gr.themes.Color(c50="#EAF5E9", c100="#D3EBD0", c200="#A9D8A3", c300="#7EC277", c400="#55AB4E",
                            c500="#3C9136", c600="#2E7D32", c700="#256628", c800="#1D5120", c900="#153B17",
                            c950="#0D260F", name="plant_green")
    theme = gr.themes.Soft(primary_hue=green, secondary_hue=green, neutral_hue=gr.themes.colors.stone,
                           radius_size=gr.themes.sizes.radius_lg,
                           font=["Segoe UI", "system-ui", "-apple-system", "Roboto", "Tahoma", "sans-serif"])
    values = dict(
        body_background_fill="linear-gradient(180deg, #DDEFD8 0px, #F5F9F3 460px)",
        body_background_fill_dark="linear-gradient(180deg, #1B3A24 0px, #0F1712 460px)",
        background_fill_primary="#F5F9F3",
        background_fill_primary_dark="#0F1712",
        block_background_fill="rgba(255, 255, 255, 0.62)",
        block_background_fill_dark="rgba(23, 34, 27, 0.62)",
        block_border_color="rgba(255, 255, 255, 0.55)",
        block_border_color_dark="rgba(255, 255, 255, 0.08)",
        block_radius="24px",
        block_shadow="0 8px 28px rgba(30, 70, 35, 0.08)",
        block_shadow_dark="0 8px 28px rgba(0, 0, 0, 0.35)",
        block_label_background_fill="rgba(46, 125, 50, 0.10)",
        block_label_background_fill_dark="rgba(129, 199, 132, 0.12)",
        block_label_radius="12px",
        input_radius="16px",
        button_large_radius="16px",
        button_small_radius="12px",
        button_primary_background_fill=BRAND,
        button_primary_background_fill_hover="#256628",
        button_primary_background_fill_dark="#81C784",
        button_primary_background_fill_hover_dark="#A5D6A7",
        button_primary_text_color="#FFFFFF",
        button_primary_text_color_dark="#0F1712",
        color_accent=BRAND,
        color_accent_soft="rgba(46, 125, 50, 0.12)",
        color_accent_soft_dark="rgba(129, 199, 132, 0.16)",
    )
    try:
        return theme.set(**values)
    except (AttributeError, TypeError):  # إصدار Gradio ما فيه كل المتغيرات: منحط اللي بيقبله
        for k, v in values.items():
            try:
                theme = theme.set(**{k: v})
            except (AttributeError, TypeError):
                pass
        return theme


CSS = """
.gradio-container { max-width: 1240px !important; }
/* ألواح زجاجية: خلفية مغبّشة ونص شفافة */
.gradio-container .block, .gradio-container .form { backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px); }
/* بس مش حول القوائم المنسدلة: الـ blur بيخلّي قائمة الخيارات (position: fixed) تنحسب من اللوح وتنقص، فما بتبيّن */
.gradio-container .block:has([role=combobox]), .gradio-container .form:has([role=combobox]) {
  backdrop-filter: none !important; -webkit-backdrop-filter: none !important; }
.gradio-container button.lg { min-height: 52px; font-weight: 700; }
.gradio-container h1, .gradio-container h2, .gradio-container h3 { letter-spacing: -0.3px; }
/* صناديق gr.HTML بلا لوح: البطاقات جوّاها إلها خلفيتها (Gradio بيحط الكلاس على الصندوق وعلى الـ prose جوّاه) */
.block.pd-html { background: none !important; border: none !important; box-shadow: none !important;
  padding: 0 !important; backdrop-filter: none !important; -webkit-backdrop-filter: none !important; }
.prose.pd-html { padding: 0 !important; }
/* النص كان لازق بحافة اللوح وأول حرف بينقص */
.gradio-container .prose:not(.pd-html) { padding-inline: 4px; }

.pd-hero { display: grid; gap: 14px; grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr); align-items: stretch; }
@media (max-width: 860px) { .pd-hero { grid-template-columns: 1fr; } }
.pd-hero .pd-greet { font-size: 15px; font-weight: 600; opacity: .75; margin: 0 0 2px; }
.pd-hero h1 { font-size: 30px; font-weight: 800; margin: 0 0 6px; }
.pd-hero p { margin: 0; opacity: .8; line-height: 1.5; }
.pd-panel { border-radius: 24px; padding: 18px 20px; background: rgba(255,255,255,.6);
  border: 1px solid rgba(255,255,255,.55); box-shadow: 0 8px 28px rgba(30,70,35,.08);
  backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px); }
.dark .pd-panel { background: rgba(23,34,27,.6); border-color: rgba(255,255,255,.08); box-shadow: 0 8px 28px rgba(0,0,0,.35); }
.pd-row { display: flex; gap: 12px; align-items: center; }
.pd-icon { flex: none; width: 44px; height: 44px; border-radius: 14px; display: grid; place-items: center;
  font-size: 22px; background: rgba(46,125,50,.12); }
.dark .pd-icon { background: rgba(129,199,132,.14); }
.pd-label { font-size: 13px; font-weight: 700; opacity: .7; margin-bottom: 2px; }
.pd-big { font-size: 18px; font-weight: 800; }
.pd-chips { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
.pd-chip { border-radius: 999px; padding: 5px 12px; font-size: 13px; font-weight: 700;
  background: color-mix(in srgb, var(--pd-c) 14%, transparent); color: var(--pd-c); }

.pd-card { border-radius: 24px; padding: 18px 20px; margin-bottom: 12px; background: rgba(255,255,255,.7);
  border: 1px solid rgba(46,125,50,.14); }
.dark .pd-card { background: rgba(23,34,27,.7); border-color: rgba(255,255,255,.08); }
.pd-card h4 { margin: 0 0 12px; font-size: 15px; font-weight: 800; }
.pd-diag { display: flex; gap: 16px; align-items: center; }
.pd-diag .pd-name { font-size: 22px; font-weight: 800; line-height: 1.25; margin: 6px 0 0; }
.pd-ring { flex: none; width: 84px; height: 84px; border-radius: 50%; display: grid; place-items: center;
  background: conic-gradient(var(--pd-c) calc(var(--pd-p) * 1%), rgba(127,127,127,.18) 0); }
.pd-ring > span { width: 66px; height: 66px; border-radius: 50%; display: grid; place-items: center;
  font-weight: 800; font-size: 16px; background: #fff; color: var(--pd-c); }
.dark .pd-ring > span { background: #17221B; }
.pd-ring small { display: block; font-size: 10px; font-weight: 600; opacity: .7; margin-top: -6px; }
.pd-risk-bar { position: relative; height: 12px; border-radius: 6px; margin: 4px 0 8px;
  background: linear-gradient(90deg, #43A047, #FDD835 50%, #E65100); }
[dir=rtl] .pd-risk-bar { background: linear-gradient(270deg, #43A047, #FDD835 50%, #E65100); }
.pd-risk-bar i { position: absolute; top: -5px; width: 22px; height: 22px; border-radius: 50%; background: #fff;
  border: 4px solid var(--pd-c); box-shadow: 0 2px 6px rgba(0,0,0,.25); transform: translateX(-50%); }
[dir=rtl] .pd-risk-bar i { transform: translateX(50%); }
.pd-head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.pd-head h4 { margin: 0; }

/* علاج طبيعي / كيميائي: تبويبين بدون JavaScript */
.pd-tabs input { position: absolute; opacity: 0; pointer-events: none; }
.pd-tabs .pd-seg { display: grid; grid-template-columns: 1fr 1fr; gap: 4px; padding: 4px; border-radius: 16px;
  background: rgba(127,127,127,.12); margin-bottom: 12px; }
.pd-tabs label { text-align: center; padding: 10px; border-radius: 12px; cursor: pointer; font-weight: 700; }
.pd-tabs .pd-pane { display: none; }
/* كل قاعدة لحالها: Gradio بيزبّط .dark بس بأول selector من قائمة مفصولة بفواصل */
.pd-tabs .pd-in-n:checked ~ .pd-seg .pd-lb-n { background: #fff; color: #2E7D32; box-shadow: 0 2px 8px rgba(0,0,0,.08); }
.pd-tabs .pd-in-c:checked ~ .pd-seg .pd-lb-c { background: #fff; color: #2E7D32; box-shadow: 0 2px 8px rgba(0,0,0,.08); }
.dark .pd-tabs .pd-in-n:checked ~ .pd-seg .pd-lb-n { background: #2A3A2F; color: #81C784; }
.dark .pd-tabs .pd-in-c:checked ~ .pd-seg .pd-lb-c { background: #2A3A2F; color: #81C784; }
.pd-tabs .pd-in-n:checked ~ .pd-pane-n { display: block; }
.pd-tabs .pd-in-c:checked ~ .pd-pane-c { display: block; }
.pd-steps { margin: 0; padding: 0; list-style: none; counter-reset: s; }
.pd-steps li { counter-increment: s; display: flex; gap: 10px; margin: 0 0 10px; line-height: 1.5; }
.pd-steps li::before { content: counter(s); flex: none; width: 24px; height: 24px; border-radius: 50%;
  display: grid; place-items: center; font-size: 12px; font-weight: 800; color: #fff; background: #2E7D32; }
.pd-note { font-size: 13px; opacity: .8; display: flex; gap: 6px; margin-top: 4px; }

/* نظرة عالحديقة وصفحة النبتة */
.pd-stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(110px, 1fr)); gap: 10px; }
.pd-stat { text-align: center; padding: 12px 6px; border-radius: 18px; background: color-mix(in srgb, var(--pd-c) 10%, transparent); }
.pd-stat b { display: block; font-size: 26px; font-weight: 800; color: var(--pd-c); }
.pd-stat span { font-size: 12px; font-weight: 700; opacity: .8; }
.pd-freq { display: flex; justify-content: space-between; gap: 8px; padding: 6px 0; border-bottom: 1px solid rgba(127,127,127,.15); }
.pd-chart { width: 100%; height: 110px; color: #2E7D32; }
.dark .pd-chart { color: #81C784; }
.pd-cmp { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }
.pd-cmp img { width: 100%; aspect-ratio: 1; object-fit: cover; border-radius: 16px; background: rgba(127,127,127,.15); }
.pd-delta { text-align: center; font-size: 24px; font-weight: 800; margin-top: 8px; color: var(--pd-c); }
/* تقدّم خطة العلاج، وجدول العناية */
.pd-bar { height: 12px; border-radius: 999px; background: rgba(127,127,127,.18); overflow: hidden; margin: 6px 0; }
.pd-bar i { display: block; height: 100%; border-radius: 999px; background: var(--pd-c); }
.pd-row-between { display: flex; justify-content: space-between; align-items: baseline; gap: 10px; flex-wrap: wrap; }
.pd-agenda { list-style: none; margin: 0; padding: 0; }
.pd-agenda li { display: flex; gap: 10px; align-items: center; padding: 8px 0; border-bottom: 1px solid rgba(127,127,127,.15); }
.pd-agenda li:last-child { border-bottom: none; }
.pd-agenda .pd-when { min-width: 92px; font-weight: 700; color: var(--pd-c); }
.pd-agenda small { opacity: .7; }
.pd-agenda-box .pd-card { max-height: 300px; overflow-y: auto; padding-top: 6px; padding-bottom: 6px; scrollbar-width: thin; }
.pd-agenda-box .pd-agenda li { padding: 6px 0; }
"""


KIND_CSS = "".join(
    f".pd-k-{k} {{ --pd-c: {l}; }} .dark .pd-k-{k} {{ --pd-c: {d}; }}" for k, (l, d) in COLORS.items())
CSS += KIND_CSS


# ------------------------------------------------------------------ الراس
def hero_html(texts, lang, title, desc, stats, now=None):
    """stats: pd.stats.dashboard() (الأرقام من الداتابيز، نفس الموبايل)."""
    now = now or datetime.now()
    if not texts:
        return f'<div dir="{_dir(lang)}" class="pd-hero"><div><h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>'
    h = now.hour
    greet = texts(lang, "greetMorning" if h < 12 else ("greetAfternoon" if h < 18 else "greetEvening"))
    healthy, care = stats["healthy_plants"], stats["plants_with_active_diagnoses"]
    if healthy + care:
        summary = texts(lang, "gardenSummary", h=healthy, d=care)
    else:
        summary = texts(lang, "gardenSummaryEmpty")
    chips = ""
    if stats["total_scans"]:
        chips = (f'<div class="pd-chips"><span class="pd-chip pd-k-healthy">🌱 {esc(texts(lang, "scansCount", n=stats["total_scans"]))}</span>'
                 + (f'<span class="pd-chip pd-k-disease">⚠️ {care}</span>' if care else "") + "</div>")
    tip = texts.season_tip(lang, now)
    return f"""<div dir="{_dir(lang)}" class="pd-hero">
  <div class="pd-panel">
    <div class="pd-greet">{esc(greet)} 👋</div>
    <h1>{esc(title)}</h1>
    <p>{esc(desc)}</p>
  </div>
  <div style="display:grid;gap:14px">
    <div class="pd-panel pd-row"><div class="pd-icon">🪴</div><div>
      <div class="pd-label">{esc(texts(lang, "gardenHealth"))}</div><div class="pd-big">{esc(summary)}</div>{chips}</div></div>
    <div class="pd-panel pd-row"><div class="pd-icon">🍂</div><div>
      <div class="pd-label">{esc(texts(lang, "seasonalTip"))}</div><div>{esc(tip)}</div></div></div>
  </div>
</div>"""


# ------------------------------------------------------------------ بطاقات النتيجة
def disease_risk(top):
    """مجموع احتمالات الأصناف المريضة (نفس diseaseRisk بالموبايل)."""
    return min(1.0, sum(p for c, p in top if not c.endswith("___healthy")))


def risk_key(risk):
    return "riskLow" if risk < 0.3 else ("riskMedium" if risk < 0.7 else "riskHigh")


def diagnosis_html(texts, lang, top, label, verdict):
    """بطاقة التشخيص (حلقة الثقة) + بطاقة خطر المرض."""
    if not texts or not top:
        return ""
    best, conf = top[0]
    healthy = best.endswith("___healthy")
    kind = "healthy" if healthy else "disease"
    kind_ring = "warning" if conf < 0.6 else kind
    risk = disease_risk(top)
    rk = risk_key(risk)
    rkind = {"riskLow": "healthy", "riskMedium": "warning", "riskHigh": "disease"}[rk]
    side = "right" if lang == "ar" else "left"
    pct = round(conf * 100)
    return f"""<div dir="{_dir(lang)}">
  <div class="pd-card">
    <h4>{esc(texts(lang, "diagnosis"))}</h4>
    <div class="pd-diag">
      <div class="pd-ring pd-k-{kind_ring}" style="--pd-p:{pct}"><span><b>{pct}%<small>{esc(texts(lang, "confidence"))}</small></b></span></div>
      <div>
        <span class="pd-chip pd-k-{kind}">{esc(verdict)}</span>
        <div class="pd-name">{esc(label)}</div>
      </div>
    </div>
  </div>
  <div class="pd-card">
    <div class="pd-head"><h4>{esc(texts(lang, "diseaseRisk"))}</h4><span class="pd-chip pd-k-{rkind}">{esc(texts(lang, rk))}</span></div>
    <div class="pd-risk-bar"><i class="pd-k-{rkind}" style="{side}:{risk * 100:.1f}%"></i></div>
    <div style="display:flex;justify-content:space-between;font-size:12px;opacity:.7">
      <span>{esc(texts(lang, "riskLow"))}</span><span>{esc(texts(lang, "riskHigh"))}</span></div>
  </div>
</div>"""


_tab_id = [0]


def treatment_html(texts, lang, disease_type):
    """خطوات العلاج السريعة: طبيعي / كيميائي (نفس TreatmentCard بالموبايل)."""
    if not texts or not disease_type:
        return ""
    natural = texts.treatment(disease_type, "natural", lang)
    chemical = texts.treatment(disease_type, "chemical", lang)
    if not natural and not chemical:
        return ""
    _tab_id[0] += 1
    name = f"pd-tr-{_tab_id[0]}"

    def steps(items):
        return '<ol class="pd-steps">' + "".join(f"<li><span>{esc(s)}</span></li>" for s in items) + "</ol>"

    return f"""<div dir="{_dir(lang)}" class="pd-card pd-tabs">
  <h4>{esc(texts(lang, "treatment"))}</h4>
  <input type="radio" class="pd-in-n" name="{name}" id="{name}-n" checked>
  <input type="radio" class="pd-in-c" name="{name}" id="{name}-c">
  <div class="pd-seg"><label class="pd-lb-n" for="{name}-n">🌿 {esc(texts(lang, "natural"))}</label><label class="pd-lb-c" for="{name}-c">🧪 {esc(texts(lang, "chemical"))}</label></div>
  <div class="pd-pane pd-pane-n">{steps(natural)}</div>
  <div class="pd-pane pd-pane-c">{steps(chemical)}<div class="pd-note">🛡️ <span>{esc(texts(lang, "chemicalNote"))}</span></div></div>
</div>"""


# ------------------------------------------------------------------ نظرة عالحديقة، الصحة مع الوقت، المقارنة
def health_svg(points):
    """خط علامة الصحة (0–100) مع الوقت، متل HealthChart بالموبايل."""
    if len(points) < 2:
        return ""
    w, h = 300, 100
    xy = [(w * i / (len(points) - 1), h * (1 - min(100, max(0, v)) / 100)) for i, v in enumerate(points)]
    line = " ".join(f"{x:.1f},{y:.1f}" for x, y in xy)
    dots = "".join(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="3.5" fill="currentColor"/>' for x, y in xy)
    grid = "".join(f'<line x1="0" x2="{w}" y1="{h * (1 - v / 100)}" y2="{h * (1 - v / 100)}" stroke="rgba(127,127,127,.25)"/>'
                   for v in (0, 50, 100))
    return (f'<svg class="pd-chart" viewBox="-4 -4 {w + 8} {h + 8}" preserveAspectRatio="none">{grid}'
            f'<polyline points="{line}" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"'
            f' stroke-linejoin="round" vector-effect="non-scaling-stroke"/>{dots}</svg>')


def dashboard_html(texts, lang, stats, label):
    """الإحصائيات (نفس DashboardCard بالموبايل). label(class_id) → اسم المرض."""
    if not texts or not stats["total_scans"]:
        return ""
    tiles = [("statPlants", stats["total_plants"], "healthy"), ("statScans", stats["total_scans"], "healthy"),
             ("statHealthy", stats["healthy_plants"], "healthy"), ("statSick", stats["plants_with_active_diagnoses"], "disease"),
             ("statActiveTreatments", stats["active_treatments"], "warning"),
             ("statCompletedTreatments", stats["completed_treatments"], "healthy")]
    out = [f'<div dir="{_dir(lang)}" class="pd-card"><h4>📊 {esc(texts(lang, "dashboard"))}</h4><div class="pd-stats">']
    out += [f'<div class="pd-stat pd-k-{k}"><b>{n}</b><span>{esc(texts(lang, key))}</span></div>' for key, n, k in tiles]
    out.append("</div>")
    trend = stats["health_trend"]
    if len(trend) > 1:
        out.append(f'<div class="pd-label" style="margin-top:14px">{esc(texts(lang, "healthTrend"))}</div>'
                   + health_svg([d["avg_health"] for d in trend]))
    if stats["disease_frequency"]:
        out.append(f'<div class="pd-label" style="margin-top:14px">{esc(texts(lang, "commonDiseases"))}</div>')
        out += [f'<div class="pd-freq"><span>{esc(label(d["disease_name"]))}</span><b>{d["n"]}</b></div>'
                for d in stats["disease_frequency"]]
    out.append("</div>")
    return "".join(out)


def compare_html(texts, lang, before, after, url):
    """صورتين جنب بعض (قبل / بعد) مع التاريخ والصحة والفرق. before/after: dict فيه date, image_path, health."""
    def side(key, e):
        img = f'<img src="{esc(url(e["image_path"]))}" alt="">' if e.get("image_path") else '<img alt="">'
        health = "" if e.get("health") is None else \
            f'<div class="pd-big">{esc(texts(lang, "healthScore", n=round(e["health"])))}</div>'
        return f'<div><div class="pd-label">{esc(texts(lang, key))}</div>{img}<div>{esc(e["date"])}</div>{health}</div>'

    delta = ""
    if before.get("health") is not None and after.get("health") is not None:
        d = round(after["health"] - before["health"])
        delta = f'<div class="pd-delta pd-k-{"healthy" if d >= 0 else "disease"}">{"▲" if d >= 0 else "▼"} {abs(d)}</div>'
    return f'<div dir="{_dir(lang)}" class="pd-card"><div class="pd-cmp">{side("before", before)}{side("after", after)}</div>{delta}</div>'


# ------------------------------------------------------------------ لوحة الكمبيوتر
def kpi_html(texts, lang, tiles):
    """مربعات أرقام اللوحة: [(مفتاح النص، الرقم، healthy/disease/warning)]."""
    out = [f'<div dir="{_dir(lang)}" class="pd-card"><div class="pd-stats">']
    out += [f'<div class="pd-stat pd-k-{k}"><b>{esc(n)}</b><span>{esc(texts(lang, key))}</span></div>' for key, n, k in tiles]
    return "".join(out) + "</div></div>"


def progress_html(texts, lang, prog):
    """شريط تقدّم خطة العلاج مع الصحة قبل وهلق (التعافي)."""
    k = "healthy" if prog["pct"] == 100 else "warning"
    rec = ""
    if prog["start_health"] is not None and prog["latest_health"] is not None:
        d = round(prog["latest_health"] - prog["start_health"])
        rk = "healthy" if d >= 0 else "disease"
        rec = (f'<span class="pd-chip pd-k-{rk}">{esc(texts(lang, "recovery"))}: {prog["start_health"]:.0f}% → '
               f'{prog["latest_health"]:.0f}% ({"+" if d >= 0 else ""}{d})</span>')
    elif prog["start_health"] is not None:
        rec = f'<span class="pd-chip pd-k-warning">{esc(texts(lang, "recoveryWaiting"))}</span>'
    return (f'<div dir="{_dir(lang)}" class="pd-card"><div class="pd-row-between"><b>'
            f'{esc(texts(lang, "tasksDone", k=prog["done"], n=prog["total"]))} · {prog["pct"]}%</b>{rec}</div>'
            f'<div class="pd-bar pd-k-{k}"><i style="width:{prog["pct"]}%"></i></div></div>')


def agenda_html(texts, lang, items, every_text, empty_key="agendaEmpty"):
    """جدول العناية: items من insights.agenda (المتأخر بالأحمر). every_text(days) → "كل 3 أيام"."""
    if not items:
        return f'<div dir="{_dir(lang)}" class="pd-card">{esc(texts(lang, empty_key))}</div>'
    rows = []
    for a in items:
        r, d = a["reminder"], a["days_left"]
        k = "disease" if d < 0 else "warning" if d == 0 else "healthy"
        when = texts(lang, "overdue") if d < 0 else texts(lang, "dueToday") if d == 0 else \
            texts(lang, "dueTomorrow") if d == 1 else texts(lang, "dueInDays", n=d)
        plant = f" · {esc(a['plant'])}" if a["plant"] else ""
        rows.append(f'<li class="pd-k-{k}"><span class="pd-when">{esc(when)}</span><span><b>{esc(r.title)}</b>'
                    f'{plant}<br><small>{esc(every_text(r.every_days))}</small></span></li>')
    return f'<div dir="{_dir(lang)}" class="pd-card"><ul class="pd-agenda">{"".join(rows)}</ul></div>'

"""
الكيانات المشتركة بين تطبيق الكمبيوتر وتطبيق الموبايل (نفس db/entities.json ونفس lib/data/entities.dart).
كل كيان بيتحوّل لصف بالداتابيز (to_row) ومنه (from_row)، بنفس أسماء الأعمدة.
"""
import re
import uuid
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone


def new_id():
    """UUID جديد (v4، أحرف صغيرة) — نفس الشكل بالموبايل."""
    return str(uuid.uuid4())


_clock = None  # ساعة بديلة (للاختبارات)، None = الساعة الحقيقية


def set_clock(fn):
    """fn() → وقت aware، أو None للساعة الحقيقية."""
    global _clock
    _clock = fn


def now():
    return _clock() if _clock is not None else datetime.now().astimezone()


def ts(d):
    """الوقت بصيغة الداتابيز: UTC، ISO 8601 بالملي ثانية وآخره Z (2026-10-31T14:03:22.123Z).
    وقت بدون منطقة زمنية بيعتبر وقت محلي، متل Dart."""
    u = d.astimezone(timezone.utc)
    return u.strftime("%Y-%m-%dT%H:%M:%S.") + f"{u.microsecond // 1000:03d}Z"


def ts_or_none(d):
    return None if d is None else ts(d)


def parse_ts(s):
    """من نص الداتابيز لوقت محلي (aware)."""
    return datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone()


def parse_ts_or_none(s):
    return None if s is None else parse_ts(s)


def date_only(d):
    """بداية اليوم المحلي."""
    d = d.astimezone()
    return d.replace(hour=0, minute=0, second=0, microsecond=0)


def is_healthy_class(class_id):
    """الأصناف السليمة اسمها بيخلص بـ ___healthy (نفس القاعدة بالموبايل وبـ stats_queries.json)."""
    return class_id.endswith("___healthy")


def species_of(class_id):
    """Tomato___Late_blight → Tomato"""
    return class_id.split("___")[0]


SEVERITIES = ("none", "low", "medium", "high")
SCAN_STATUSES = ("healthy", "active", "treating", "resolved", "uncertain")
TREATMENT_STATUSES = ("pending", "in_progress", "completed", "cancelled")
REMINDER_TYPES = ("watering", "fertilizing", "treatment", "re_scan")
THERMAL_TYPES = ("actual", "estimated")


def health_score_of(preds):
    """احتمال إنها سليمة × 100 (preds: [(class_id, p), ...])."""
    return min(100.0, max(0.0, 100 * sum(p for c, p in preds if is_healthy_class(c))))


def severity_of(preds):
    if is_healthy_class(preds[0][0]):
        return "none"
    risk = sum(p for c, p in preds if not is_healthy_class(c))
    return "low" if risk < 0.3 else ("medium" if risk < 0.7 else "high")


def status_for(preds, looks_like_leaf):
    if not looks_like_leaf:
        return "uncertain"
    return "healthy" if is_healthy_class(preds[0][0]) else "active"


def fit_to_species(preds, species):
    """التشخيص حسب نوع النبتة اللي انحفظ فيها الفحص (نفس fitToSpecies بالموبايل).
    أحسن صنف من نوع النبتة بيصير الأول، والباقي حسب الاحتمال؛ ما في شي بينحذف، فأعلى احتمال
    بيضل هو تخمين الموديل الأصلي. بيرجّع (preds, match)؛ match=False يعني ولا صنف من الـ3 من نوع النبتة."""
    by_p = sorted(preds, key=lambda x: -x[1])
    if not species:
        return by_p, True
    best = next((x for x in by_p if species_of(x[0]) == species), None)
    if best is None:
        return by_p, False
    return [best] + [x for x in by_p if x is not best], True


def apply_plant_species(scan, species):
    """بيرتّب نتايج الفحص حسب نوع نبتته، وبيعدّل الحالة: إذا ولا تخمين من نوع النبتة، الفحص "غير مؤكد"
    (فما بينعرض بدء علاج). "عم يتعالج" و"تعافت" ما بيتغيّروا إذا في تطابق، و"مش ورقة" بيضل غير مؤكد."""
    scan.predictions, match = fit_to_species(scan.predictions, species)
    if not scan.looks_like_leaf or scan.status in ("treating", "resolved"):
        return scan
    scan.status = status_for(scan.predictions, True) if match else "uncertain"
    return scan


def every_days_rule(days):
    """"كل n يوم" بصيغة RFC 5545 (نفس الصيغة بالموبايل)."""
    return f"FREQ=DAILY;INTERVAL={int(days)}"


def interval_days(rule):
    m = re.fullmatch(r"FREQ=DAILY;INTERVAL=(\d+)", rule or "")
    return int(m.group(1)) if m else None


def _b(v):
    return 1 if v else 0


@dataclass
class Plant:
    name: str
    species: str
    plant_id: str = field(default_factory=new_id)
    image_path: str = None
    location: str = None
    date_added: datetime = field(default_factory=now)
    notes: str = None
    is_favorite: bool = False
    updated_at: datetime = field(default_factory=now)
    plant_no: int = None  # رقم النبتة جوا نوعها (تفاح #1، تفاح #2...)، بينعطى لحاله وقت الإضافة
    archived_at: datetime = None  # بالأرشيف (من قبل ما تتجهّز المزرعة)، أو None = نبتة من المزرعة
    # مكان الشجرة بالأرض (القطعة، الصف، رقمها بالصف): الكل سوا أو ولا شي. "B-03-12"
    block: str = None
    row_no: int = None
    position_no: int = None
    variety: str = None  # الصنف (غولدن، ستاركن...)
    # التشخيص اللي أكّده المزارع (رقم صنف)، ووقتها. الحالة الرسمية للشجرة، مش آخر فحص.
    confirmed_class: str = None
    confirmed_at: datetime = None

    TABLE = "plants"

    @classmethod
    def from_row(cls, r):
        return cls(plant_id=r["plant_id"], name=r["name"], species=r["species"], image_path=r["image_path"],
                   location=r["location"], date_added=parse_ts(r["date_added"]), notes=r["notes"],
                   is_favorite=bool(r["is_favorite"]), updated_at=parse_ts(r["updated_at"]),
                   plant_no=r["plant_no"] if "plant_no" in r.keys() else None,
                   archived_at=parse_ts_or_none(r["archived_at"]) if "archived_at" in r.keys() else None,
                   **{k: r[k] for k in ("block", "row_no", "position_no", "variety", "confirmed_class") if k in r.keys()},
                   confirmed_at=parse_ts_or_none(r["confirmed_at"]) if "confirmed_at" in r.keys() else None)

    @property
    def field_code(self):
        return field_code(self.block, self.row_no, self.position_no)

    def to_row(self):
        return {"plant_id": self.plant_id, "name": self.name, "species": self.species, "plant_no": self.plant_no,
                "image_path": self.image_path,
                "location": self.location, "date_added": ts(self.date_added), "notes": self.notes,
                "is_favorite": _b(self.is_favorite), "updated_at": ts(self.updated_at),
                "archived_at": ts_or_none(self.archived_at),
                "block": self.block, "row_no": self.row_no, "position_no": self.position_no, "variety": self.variety,
                "confirmed_class": self.confirmed_class, "confirmed_at": ts_or_none(self.confirmed_at)}


def field_code(block, row, pos):
    """رمز المكان: القطعة-الصف-الموقع (B-03-12)، أو None. نفس fieldCodeOf بالموبايل."""
    if block is None or row is None or pos is None:
        return None
    return f"{block}-{row:02d}-{pos:02d}"


def normalize_block(s):
    """القطعة بلا فراغات وبالحرف الكبير (b → B)، أو None. نفس normalizeBlock بالموبايل."""
    v = re.sub(r"[\s-]+", "", (s or "").strip()).upper()
    return v[:8] or None


PLANT_QR_PREFIX = "plantdoctor:plant:"


@dataclass
class FarmProfile:
    """المزارع ومزرعته (حساب المزارع). صف واحد، بيتزامن مع الحساب السحابي."""
    farmer_name: str
    farm_name: str = None
    profile_id: str = field(default_factory=new_id)
    setup_done_at: datetime = field(default_factory=now)
    updated_at: datetime = field(default_factory=now)

    TABLE = "farm_profile"

    @classmethod
    def from_row(cls, r):
        return cls(profile_id=r["profile_id"], farmer_name=r["farmer_name"], farm_name=r["farm_name"],
                   setup_done_at=parse_ts(r["setup_done_at"]), updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"profile_id": self.profile_id, "farmer_name": self.farmer_name, "farm_name": self.farm_name,
                "setup_done_at": ts(self.setup_done_at), "updated_at": ts(self.updated_at)}


@dataclass
class Scan:
    plant_id: str
    image_path: str
    predictions: list  # [(class_id, p), ...] أعلى 3، الأول هو النتيجة
    scan_id: str = field(default_factory=new_id)
    scan_date: datetime = field(default_factory=now)
    symptoms: str = None
    diagnosis_notes: str = None
    thermal_image_path: str = None
    thermal_type: str = None
    status: str = None  # None = من النتيجة (status_for)
    plant_ratio: float = None
    looks_like_leaf: bool = True
    photo_count: int = 1
    agree_count: int = 1
    model_ms: float = None
    total_ms: float = None
    device: str = None
    image_hash: str = None
    session_hash: str = None
    deleted_at: datetime = None
    updated_at: datetime = field(default_factory=now)

    TABLE = "scans"

    def __post_init__(self):
        if not self.predictions:
            raise ValueError("a scan needs at least one prediction")
        self.predictions = [(str(c), float(p)) for c, p in self.predictions]
        if self.status is None:
            self.status = status_for(self.predictions, self.looks_like_leaf)

    @property
    def disease_name(self):
        return self.predictions[0][0]

    @property
    def confidence(self):
        return self.predictions[0][1]

    @property
    def species(self):
        return species_of(self.disease_name)

    @property
    def model_top(self):
        """تخمين الموديل الأصلي (أعلى احتمال)، حتى لو النتيجة انعدّلت حسب نوع النبتة."""
        return max(self.predictions, key=lambda x: x[1])

    @property
    def adjusted(self):
        """النتيجة مش أول تخمين للموديل، لأنو النبتة من نوع تاني."""
        return self.model_top[0] != self.disease_name

    @property
    def health_score(self):
        return health_score_of(self.predictions)

    @property
    def severity(self):
        return severity_of(self.predictions)

    @classmethod
    def from_row(cls, r, predictions):
        return cls(scan_id=r["scan_id"], plant_id=r["plant_id"], scan_date=parse_ts(r["scan_date"]),
                   image_path=r["image_path"], predictions=predictions, symptoms=r["symptoms"],
                   diagnosis_notes=r["diagnosis_notes"], thermal_image_path=r["thermal_image_path"],
                   thermal_type=r["thermal_type"], status=r["status"], plant_ratio=r["plant_ratio"],
                   looks_like_leaf=bool(r["looks_like_leaf"]), photo_count=r["photo_count"],
                   agree_count=r["agree_count"], model_ms=r["model_ms"], total_ms=r["total_ms"],
                   device=r["device"], image_hash=r["image_hash"], session_hash=r["session_hash"],
                   deleted_at=parse_ts_or_none(r["deleted_at"]), updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"scan_id": self.scan_id, "plant_id": self.plant_id, "scan_date": ts(self.scan_date),
                "image_path": self.image_path, "disease_name": self.disease_name,
                "confidence_score": self.confidence, "severity": self.severity, "symptoms": self.symptoms,
                "diagnosis_notes": self.diagnosis_notes, "thermal_image_path": self.thermal_image_path,
                "thermal_type": self.thermal_type, "status": self.status, "plant_ratio": self.plant_ratio,
                "looks_like_leaf": _b(self.looks_like_leaf), "photo_count": int(self.photo_count),
                "agree_count": int(self.agree_count), "model_ms": self.model_ms, "total_ms": self.total_ms,
                "device": self.device, "image_hash": self.image_hash, "session_hash": self.session_hash,
                "deleted_at": ts_or_none(self.deleted_at), "updated_at": ts(self.updated_at)}

    def prediction_rows(self):
        return [{"scan_id": self.scan_id, "rank": i, "class_id": c, "probability": p}
                for i, (c, p) in enumerate(self.predictions, 1)]


@dataclass
class Treatment:
    plant_id: str
    treatment_name: str
    treatment_id: str = field(default_factory=new_id)
    scan_id: str = None
    description: str = None
    start_date: datetime = field(default_factory=now)
    end_date: datetime = None
    status: str = "pending"
    notes: str = None
    updated_at: datetime = field(default_factory=now)

    TABLE = "treatments"

    @property
    def is_active(self):
        return self.status in ("pending", "in_progress")

    @classmethod
    def from_row(cls, r):
        return cls(treatment_id=r["treatment_id"], plant_id=r["plant_id"], scan_id=r["scan_id"],
                   treatment_name=r["treatment_name"], description=r["description"],
                   start_date=parse_ts(r["start_date"]), end_date=parse_ts_or_none(r["end_date"]),
                   status=r["status"], notes=r["notes"], updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"treatment_id": self.treatment_id, "plant_id": self.plant_id, "scan_id": self.scan_id,
                "treatment_name": self.treatment_name, "description": self.description,
                "start_date": ts(self.start_date), "end_date": ts_or_none(self.end_date), "status": self.status,
                "notes": self.notes, "updated_at": ts(self.updated_at)}


@dataclass
class TreatmentTask:
    treatment_id: str
    title: str
    task_id: str = field(default_factory=new_id)
    description: str = None
    due_date: datetime = None
    is_completed: bool = False
    completed_at: datetime = None
    sort_order: int = 0
    updated_at: datetime = field(default_factory=now)

    TABLE = "treatment_tasks"

    @classmethod
    def from_row(cls, r):
        return cls(task_id=r["task_id"], treatment_id=r["treatment_id"], title=r["title"],
                   description=r["description"], due_date=parse_ts_or_none(r["due_date"]),
                   is_completed=bool(r["is_completed"]), completed_at=parse_ts_or_none(r["completed_at"]),
                   sort_order=r["sort_order"], updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"task_id": self.task_id, "treatment_id": self.treatment_id, "title": self.title,
                "description": self.description, "due_date": ts_or_none(self.due_date),
                "is_completed": _b(self.is_completed), "completed_at": ts_or_none(self.completed_at),
                "sort_order": int(self.sort_order), "updated_at": ts(self.updated_at)}


@dataclass
class PlantProgress:
    plant_id: str
    progress_id: str = field(default_factory=new_id)
    scan_id: str = None
    image_path: str = None
    record_date: datetime = field(default_factory=now)
    health_score: float = None
    notes: str = None
    updated_at: datetime = field(default_factory=now)

    TABLE = "plant_progress"

    @classmethod
    def from_row(cls, r):
        return cls(progress_id=r["progress_id"], plant_id=r["plant_id"], scan_id=r["scan_id"],
                   image_path=r["image_path"], record_date=parse_ts(r["record_date"]),
                   health_score=r["health_score"], notes=r["notes"], updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"progress_id": self.progress_id, "plant_id": self.plant_id, "scan_id": self.scan_id,
                "image_path": self.image_path, "record_date": ts(self.record_date),
                "health_score": self.health_score, "notes": self.notes, "updated_at": ts(self.updated_at)}


@dataclass
class Reminder:
    title: str
    reminder_type: str
    scheduled_at: datetime
    reminder_id: str = field(default_factory=new_id)
    plant_id: str = None  # None = تذكير عام، مش لنبتة وحدة
    treatment_id: str = None
    description: str = None
    repeat_rule: str = None
    is_enabled: bool = True
    last_triggered_at: datetime = None
    updated_at: datetime = field(default_factory=now)

    TABLE = "reminders"

    @property
    def every_days(self):
        return interval_days(self.repeat_rule)

    def days_left(self, when=None):
        """كم يوم باقي (سالب = متأخر)."""
        return (date_only(self.scheduled_at) - date_only(when or now())).days

    @classmethod
    def from_row(cls, r):
        return cls(reminder_id=r["reminder_id"], plant_id=r["plant_id"], treatment_id=r["treatment_id"],
                   title=r["title"], description=r["description"], reminder_type=r["reminder_type"],
                   scheduled_at=parse_ts(r["scheduled_at"]), repeat_rule=r["repeat_rule"],
                   is_enabled=bool(r["is_enabled"]), last_triggered_at=parse_ts_or_none(r["last_triggered_at"]),
                   updated_at=parse_ts(r["updated_at"]))

    def to_row(self):
        return {"reminder_id": self.reminder_id, "plant_id": self.plant_id, "treatment_id": self.treatment_id,
                "title": self.title, "description": self.description, "reminder_type": self.reminder_type,
                "scheduled_at": ts(self.scheduled_at), "repeat_rule": self.repeat_rule,
                "is_enabled": _b(self.is_enabled), "last_triggered_at": ts_or_none(self.last_triggered_at),
                "updated_at": ts(self.updated_at)}


ENTITY_CLASSES = (Plant, Scan, Treatment, TreatmentTask, PlantProgress, Reminder)

__all__ = ["new_id", "now", "set_clock", "ts", "parse_ts", "date_only", "is_healthy_class", "species_of", "health_score_of",
           "severity_of", "status_for", "every_days_rule", "interval_days", "Plant", "Scan", "Treatment",
           "TreatmentTask", "PlantProgress", "Reminder", "ENTITY_CLASSES", "timedelta", "date"]


# ------------------------------------------------------------------ اسم النبتة اللي بيبيّن
def is_auto_name(plant, kinds=()):
    """الاسم أوتوماتيكي (اسم النوع بأي لغة، أو "النوع 2")، يعني المزارع ما سمّاها. kinds: اسم النوع بكل اللغات."""
    n = (plant.name or "").strip().lower()
    for k in {*(k.lower() for k in kinds if k), plant.species.lower(), plant.species.replace("_", " ").lower()}:
        if n == k or re.fullmatch(re.escape(k) + r" *#?[0-9]+", n):
            return True
    return False


def plant_title(plant, kind, kinds=()):
    """"تفاح #2" أو "تفاح #2 · جنب البير". kind: اسم النوع بلغة الشاشة، kinds: بكل اللغات."""
    base = f"{kind} #{plant.plant_no}" if plant.plant_no else kind
    return base if is_auto_name(plant, kinds or (kind,)) else f"{base} · {plant.name}"

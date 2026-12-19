"""إشعارات تذكيرات العناية على الكمبيوتر (إشعار ويندوز).

زر الجرس بالراس بيشغّلها ويوقّفها، والإعداد بينحفظ بـ notifications.json بمجلد البيانات.
خيط بالخلفية بيفحص كل 5 دقايق: إذا الساعة 9 الصبح أو بعد، وفي مهام موعدها اليوم أو متأخرة
(لأسبوع)، بيطلع إشعار واحد باليوم. نفس قاعدة الموبايل (lib/care_notifications.dart).
التطبيق شغّال بـ WSL، فالإشعار بيطلع عن طريق powershell.exe بويندوز.
"""
import base64
import json
import os
import shutil
import subprocess
import threading
from datetime import datetime
from xml.sax.saxutils import escape

from plant_data.entities import now

REMINDER_KEY = {"watering": "reminderWater", "fertilizing": "reminderFertilize", "treatment": "reminderTreat",
                "re_scan": "reminderCheck"}
HOUR = 9           # من أي ساعة بيطلع إشعار اليوم
OVERDUE_DAYS = 7   # المتأخرة منذكّر فيها لهالقد أيام بس
CHECK_SECONDS = 300
# هوية PowerShell نفسها، فما بدنا نسجّل تطبيق بويندوز
APP_ID = r"{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
POWERSHELL_PATHS = ("/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe",)


def due_today(pd, when=None):
    """المهام المفعّلة اللي موعدها اليوم أو متأخرة بأقل من أسبوع."""
    return [r for r in pd.reminders.all()
            if r.is_enabled and -OVERDUE_DAYS < r.days_left(when) <= 0]


def message(pd, texts, lang, items, name_of=None):
    """(العنوان، النص) للإشعار. name_of(plant, lang): اسم النبتة اللي بيبيّن (تفاح #2)."""
    title = (texts(lang, "notifTitleOne") if len(items) == 1
             else texts(lang, "notifTitle").replace("{n}", str(len(items))))
    lines = []
    for r in items:
        plant = pd.plants.get(r.plant_id) if r.plant_id else None
        parts = (["⚠️"] if r.days_left() < 0 else []) + [texts(lang, REMINDER_KEY.get(r.reminder_type, "reminders"))]
        if plant:
            parts.append(f"· {name_of(plant, lang) if name_of else plant.name}")
        lines.append(" ".join(parts))
    return title, "\n".join(lines)


def windows_toast(title, body):
    """إشعار ويندوز (بيرجّع True إذا انبعت)."""
    exe = shutil.which("powershell.exe") or next((p for p in POWERSHELL_PATHS if os.path.exists(p)), None)
    if not exe:
        return False
    xml = ("<toast><visual><binding template='ToastGeneric'>"
           f"<text>{escape(title)}</text><text>{escape(body)}</text>"
           "</binding></visual></toast>")
    script = (
        "[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null;"
        "[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null;"
        "$x = New-Object Windows.Data.Xml.Dom.XmlDocument;"
        f"$x.LoadXml('{xml.replace(chr(39), chr(39) * 2)}');"
        "$t = New-Object Windows.UI.Notifications.ToastNotification $x;"
        f"[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{APP_ID}').Show($t)"
    )
    enc = base64.b64encode(script.encode("utf-16-le")).decode()
    try:
        r = subprocess.run([exe, "-NoProfile", "-NonInteractive", "-EncodedCommand", enc],
                           capture_output=True, timeout=30)
        return r.returncode == 0
    except Exception as e:
        print(f"⚠️ الإشعار ما طلع: {e}")
        return False


class Notifier:
    def __init__(self, pd, texts, lang="en", show=windows_toast, name_of=None):
        self.pd = pd
        self.name_of = name_of
        self.texts = texts
        self.lang = lang
        self.show = show
        self.path = os.path.join(pd.dir, "notifications.json")
        self.settings = {"enabled": False, "last_day": None}
        try:
            with open(self.path, encoding="utf-8") as f:
                self.settings.update(json.load(f))
        except (OSError, ValueError):
            pass
        self._stop = threading.Event()
        self._lock = threading.Lock()

    @property
    def enabled(self):
        return bool(self.settings.get("enabled"))

    def _save(self):
        try:
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump(self.settings, f)
        except OSError as e:
            print(f"⚠️ ما قدرت احفظ إعداد الإشعارات: {e}")

    def toggle(self, lang, check_now=True):
        """زر الجرس. بيرجّع النص اللي بيبيّن للمستخدم."""
        self.lang = lang
        with self._lock:
            self.settings["enabled"] = not self.enabled
            self._save()
        if self.enabled:
            self.show("🌱 " + self.texts(lang, "appTitle"), self.texts(lang, "notifEnabled"))
            if check_now:  # مهام اليوم فوراً (مش لازم نستنّى الفحص الجاي)
                threading.Thread(target=self.check, daemon=True).start()
            return self.texts(lang, "notifEnabled")
        return self.texts(lang, "notifDisabled")

    def check(self, when=None):
        """بيطلّع إشعار اليوم إذا لازم. بيرجّع True إذا طلع."""
        t = when or now()
        day = t.strftime("%Y-%m-%d")
        with self._lock:
            if not self.enabled or t.hour < HOUR or self.settings.get("last_day") == day:
                return False
            try:
                items = due_today(self.pd, t)
            except Exception as e:
                print(f"⚠️ ما قدرت إقرا التذكيرات: {e}")
                return False
            if not items:
                return False
            title, body = message(self.pd, self.texts, self.lang, items, self.name_of)
            if not self.show(title, body):
                return False
            self.settings["last_day"] = day
            self._save()
            return True

    def start(self):
        def loop():
            while not self._stop.wait(5 if not getattr(self, "_ran", False) else CHECK_SECONDS):
                self._ran = True
                self.check()
        threading.Thread(target=loop, daemon=True, name="care-notifications").start()

    def stop(self):
        self._stop.set()

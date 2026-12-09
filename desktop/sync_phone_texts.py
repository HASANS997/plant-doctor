"""
بيجيب نصوص تطبيق الموبايل (الواجهة، نصايح الموسم، خطوات العلاج) لـ phone_texts.json،
حتى واجهة الكمبيوتر تحكي نفس الكلام بالزبط، وتعريف الداتابيز المشتركة (assets/db) لـ db/.
شغّله بعد أي تعديل على هالملفات بالموبايل:

    python sync_phone_texts.py
    python sync_phone_texts.py --app /mnt/c/Users/Owner/AndroidStudioProjects/plant_doctor
"""
import argparse
import ast
import json
import os
import re
import shutil

# مفاتيح النصوص اللي بتستعملها واجهة الكمبيوتر
KEYS = [
    # حساب المزارع وتجهيز المزرعة
    "farmSetupTitle", "farmSetupSub", "farmAccountHint", "farmAccountSignedIn", "farmAccountSkip", "farmerName",
    "farmName", "farmerNameRequired", "farmSummary", "farmArchiveNote", "farmNoCounts", "farmFinish", "farmLater",
    "farmDone", "farmFound", "farmProfile", "farmArchive", "filterArchive",
    "scanAgain", "rescanRecommended", "lowConfidenceRescan",
    "notifEnabled", "notifDisabled", "notifTitle", "notifTitleOne",
    "reanalyzeHere", "filterPlant", "filterDisease", "filterAll", "filterNoPlant", "filterEmpty",
    "plantNickname", "plantCounts", "plantCountsHint", "countKept", "whichPlantOf", "whichPlantHint",
    "appTitle", "subtitle", "greetMorning", "greetAfternoon", "greetEvening", "gardenHealth", "gardenSummary",
    "gardenSummaryEmpty", "seasonalTip", "diagnosis", "diseaseRisk", "riskLow", "riskMedium", "riskHigh",
    "breakdown", "treatment", "natural", "chemical", "chemicalNote", "confidence", "scansCount",
    # النباتات، العلاج، التقدّم، التذكيرات والإحصائيات (نفس الكلمات بالتطبيقين)
    "myGarden", "gardenEmpty", "statusHealthy", "needsCare", "lastScan", "savedToPlant", "changePlant", "newPlant",
    "speciesAdjusted", "speciesMismatch",
    "plantName", "plantLocation", "plantNotes", "editPlant", "favorite", "deletePlant", "deletePlantConfirm",
    "nameRequired", "scans", "treatmentPlans", "noTreatments", "startTreatment", "treatmentStarted", "treatmentOf",
    "rescanTask", "tasksDone", "tPending", "tInProgress", "tCompleted", "tCancelled", "cancelTreatment",
    "deleteTreatment", "scanActive", "scanTreating", "scanResolved", "scanUncertain", "progress", "progressEmpty",
    "addToProgress", "addedToProgress", "addProgressPhoto", "usePlantPhoto", "healthScore", "healthTrend", "compare",
    "before", "after", "dashboard", "statPlants", "statScans", "statHealthy", "statSick", "statActiveTreatments",
    "statCompletedTreatments", "commonDiseases", "dataError", "reminders", "addReminder", "remindersEmpty",
    "reminderWater", "reminderFertilize", "reminderTreat", "reminderCheck", "reminderRepeat", "everyDay",
    "everyNDays", "once", "dueToday", "dueTomorrow", "dueInDays", "overdue", "markDone", "otherPlant", "save",
    "delete", "cancel", "undo", "scanDeleted", "scheduleReminder",
    # مكان الشجرة بالأرض، الصنف، التشخيص المؤكّد
    "treeSpot", "fieldBlock", "fieldRow", "fieldPos", "variety", "spotTaken", "spotIncomplete", "confirmedDx",
    "notConfirmed", "confirmDx", "clearDxConfirm", "lastScanSays",
    # المزامنة السحابية
    "syncTitle", "syncSynced", "syncSyncing", "syncOffline", "syncError", "syncSignedOut", "syncLast", "syncNever",
    "syncPending", "syncNow", "syncSignIn", "syncCreate", "syncSignOut", "syncEmail", "syncPassword", "syncUrl", "syncKey",
    "syncConfirmEmail", "syncConflicts", "syncSetupHint", "syncSignedInAs", "syncBadUrl",
]


def strip_comments(src):
    """بيشيل تعليقات // (برّا النصوص)."""
    out, i, quote = [], 0, None
    while i < len(src):
        c = src[i]
        if quote:
            out.append(c)
            if c == "\\":
                out.append(src[i + 1])
                i += 1
            elif c == quote:
                quote = None
        elif c in "'\"":
            quote = c
            out.append(c)
        elif src.startswith("//", i):
            while i < len(src) and src[i] != "\n":
                i += 1
            continue
        else:
            out.append(c)
        i += 1
    return "".join(out)


def dart_map(path, name):
    """const ... name = { ... }; → dict (Dart literals متل بايثون، بس Season.x بتصير "x")."""
    src = strip_comments(open(path, encoding="utf-8").read())
    m = re.search(rf"\b{name}\s*=\s*{{", src)
    if not m:
        raise SystemExit(f"❌ ما لقيت {name} بـ {path}")
    start, depth, quote = m.end() - 1, 0, None
    for j in range(start, len(src)):
        c = src[j]
        if quote:
            if c == "\\":
                continue
            if c == quote and src[j - 1] != "\\":
                quote = None
        elif c in "'\"":
            quote = c
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                body = re.sub(r"\bSeason\.(\w+)", r"'\1'", src[start:j + 1])
                return ast.literal_eval(body)
    raise SystemExit(f"❌ {name} بـ {path} مش مسكّر")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", default="/mnt/c/Users/Owner/AndroidStudioProjects/plant_doctor")
    ap.add_argument("--out", default="phone_texts.json")
    ap.add_argument("--db", default="db", help="وين ينحط تعريف الداتابيز المشتركة")
    args = ap.parse_args()
    lib = os.path.join(args.app, "lib")
    strings = dart_map(os.path.join(lib, "strings.dart"), "_strings")
    data = {
        "strings": {lang: {k: v for k, v in s.items() if k in KEYS} for lang, s in strings.items()},
        "seasonal": dart_map(os.path.join(lib, "seasonal.dart"), "seasonalTips"),
        "treatments": dart_map(os.path.join(lib, "treatments.dart"), "treatments"),
    }
    missing = {lang: sorted(set(KEYS) - set(s)) for lang, s in data["strings"].items()}
    missing = {k: v for k, v in missing.items() if v}
    if missing:
        print(f"ℹ️ نصوص مش موجودة بالموبايل (رح تطلع بالإنجليزي أو ما تطلع): {missing}")
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    print(f"✅ {args.out}: {len(data['seasonal'])} مواسم، {len(data['treatments'])} أنواع علاج")
    copy_shared_db(os.path.join(args.app, "assets", "db"), args.db)
    copy_cloud_migrations(os.path.join(args.app, "supabase", "migrations"), os.path.join(args.db, "cloud"))


def copy_shared_db(src, dst):
    """تعريف الداتابيز المشتركة (entities.json، stats_queries.json، migrations/) من الموبايل لـ db/،
    حتى التطبيقين يستعملوا نفس الجداول بالزبط. الـ migrations القديمة ما بتتغيّر، بس منتأكد."""
    os.makedirs(os.path.join(dst, "migrations"), exist_ok=True)
    names = ["entities.json", "stats_queries.json"] + [
        f"migrations/{n}" for n in sorted(os.listdir(os.path.join(src, "migrations"))) if n.endswith(".sql")]
    for name in names:
        with open(os.path.join(src, name), "rb") as f:
            data = f.read()
        out = os.path.join(dst, name)
        if name.startswith("migrations/") and os.path.exists(out):
            with open(out, "rb") as f:
                if f.read() != data:
                    raise SystemExit(f"❌ {name} تغيّرت بعد ما انشحنت. ضيف migration جديدة بدل ما تعدّل القديمة.")
        with open(out, "wb") as f:
            f.write(data)
    print(f"✅ {dst}/: {len(names)} ملفات للداتابيز المشتركة")


def copy_cloud_migrations(src, dst):
    """مخطط الداتابيز السحابية (Supabase) لـ db/cloud/: بيستعمله سيرفر الاختبار المحلي (tests/supabase_local.py)."""
    if not os.path.isdir(src):
        return
    os.makedirs(dst, exist_ok=True)
    names = sorted(n for n in os.listdir(src) if n.endswith(".sql"))
    for name in names:
        shutil.copyfile(os.path.join(src, name), os.path.join(dst, name))
    print(f"✅ {dst}/: {len(names)} ملف للداتابيز السحابية")


if __name__ == "__main__":
    main()

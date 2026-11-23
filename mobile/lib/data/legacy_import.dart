// نقل البيانات القديمة (history/history.json + صورها، reminders.json) للداتابيز المشتركة، مرة وحدة.
// الملفات القديمة ما بتنمسح: history.json بيصير history.json.imported والصور بتنسخ.
// الأرقام الجديدة UUID v5 من الرقم القديم، فإذا انعاد النقل ما بيتكرر شي (نفس القاعدة بالكمبيوتر).

import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'database.dart';

/// namespace ثابت للأرقام المحوّلة (نفسه بـ plant_data/legacy.py).
const legacyNamespace = '0f3d8a52-6c1e-4b7a-9d2f-5e8c1a7b3d40';

String legacyId(String kind, String oldId) => const Uuid().v5(legacyNamespace, '$kind:$oldId');

const _legacyReminderTypes = {
  'water': ReminderType.watering,
  'fertilize': ReminderType.fertilizing,
  'treat': ReminderType.treatment,
  'check': ReminderType.reScan,
};

typedef LegacyReport = ({int scans, int reminders, int skipped});

/// [plantName]: اسم النبتة الجديدة من نوعها (Tomato → Tomato / بندورة).
/// [reminderTitle]: عنوان التذكير من نوعه.
LegacyReport importLegacy(
  PlantDoctorDb pd, {
  required String historyDir,
  String? remindersFile,
  required String Function(String species) plantName,
  required String Function(ReminderType type) reminderTitle,
}) {
  var scans = 0, reminders = 0, skipped = 0;
  final historyFile = File('$historyDir/history.json');
  if (historyFile.existsSync()) {
    List<dynamic> list;
    try {
      list = jsonDecode(historyFile.readAsStringSync()) as List;
    } on FormatException {
      list = const []; // ملف خربان: ما في شي ننقله
    }
    // الأقدم أول، عشان أول نبتة من كل نوع تكون أقدم وحدة
    for (final e in list.reversed) {
      try {
        if (_importScan(pd, e as Map<String, dynamic>, historyDir, plantName)) scans++;
      } catch (err) {
        skipped++;
      }
    }
    historyFile.renameSync('${historyFile.path}.imported');
  }
  final rf = remindersFile == null ? null : File(remindersFile);
  if (rf != null && rf.existsSync()) {
    List<dynamic> list;
    try {
      list = jsonDecode(rf.readAsStringSync()) as List;
    } on FormatException {
      list = const [];
    }
    for (final e in list) {
      try {
        if (_importReminder(pd, e as Map<String, dynamic>, plantName, reminderTitle)) reminders++;
      } catch (err) {
        skipped++;
      }
    }
    rf.renameSync('${rf.path}.imported');
  }
  return (scans: scans, reminders: reminders, skipped: skipped);
}

bool _importScan(PlantDoctorDb pd, Map<String, dynamic> j, String historyDir, String Function(String) plantName) {
  final oldId = j['id'] as String;
  final id = legacyId('scan', oldId);
  if (pd.scans.get(id) != null) return false;
  final preds = [
    for (final t in j['top'] as List) (classId: (t as Map)['id'] as String, p: ((t['p'] as num).toDouble()).clamp(0.0, 1.0)),
  ];
  if (preds.isEmpty) return false;
  final species = speciesOf(preds.first.classId);
  final time = DateTime.parse(j['time'] as String);
  return pd.transaction(() {
    final plant = pd.plants.latestOfSpecies(species) ??
        pd.plants.insert(Plant(id: newId(), name: plantName(species), species: species, dateAdded: time));
    // الصورة بتنسخ (الأصلية بتضل نسخة احتياطية)؛ إذا مش موجودة الفحص بينحفظ، والشاشة بتعرض أيقونة
    final rel = 'images/$id.jpg';
    final src = File('$historyDir/$oldId.jpg');
    if (src.existsSync() && !pd.images.file(rel).existsSync()) src.copySync(pd.images.file(rel).path);
    final ratio = (j['plantRatio'] as num?)?.toDouble();
    pd.scans.insert(Scan(
      id: id,
      plantId: plant.id,
      scanDate: time,
      imagePath: rel,
      predictions: preds,
      plantRatio: ratio?.clamp(0.0, 1.0),
      looksLikeLeaf: j['leaf'] as bool? ?? true,
      photoCount: ((j['photos'] as num?)?.toInt() ?? 1).clamp(1, 1000),
      agreeCount: ((j['agree'] as num?)?.toInt() ?? 1).clamp(0, 1000),
      modelMs: (j['modelMs'] as num?)?.toDouble(),
      totalMs: (j['totalMs'] as num?)?.toDouble(),
      device: j['device'] as String?,
      imageHash: j['img'] as String?,
      sessionHash: j['main'] as String?,
      updatedAt: time,
    ));
    return true;
  });
}

bool _importReminder(PlantDoctorDb pd, Map<String, dynamic> j, String Function(String) plantName,
    String Function(ReminderType) reminderTitle) {
  final id = legacyId('reminder', j['id'] as String);
  if (pd.reminders.get(id) != null) return false;
  final type = _legacyReminderTypes[j['type']] ?? ReminderType.reScan;
  final species = j['plantId'] as String?;
  final every = (j['everyDays'] as num?)?.toInt();
  return pd.transaction(() {
    final plant = species == null
        ? null
        : pd.plants.latestOfSpecies(species) ??
            pd.plants.insert(Plant(id: newId(), name: plantName(species), species: species, dateAdded: DateTime.now()));
    pd.reminders.insert(Reminder(
      id: id,
      plantId: plant?.id,
      title: reminderTitle(type),
      type: type,
      scheduledAt: DateTime.parse(j['nextDue'] as String),
      repeatRule: every == null || every < 1 ? null : everyDaysRule(every),
    ));
    return true;
  });
}

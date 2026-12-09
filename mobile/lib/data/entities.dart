// الكيانات المشتركة بين تطبيق الموبايل وتطبيق الكمبيوتر (نفس assets/db/entities.json).
// كل كيان بيتحوّل لصف بالداتابيز (toRow) ومنه (fromRow)، بنفس أسماء الأعمدة.

import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// UUID جديد (v4، أحرف صغيرة) — نفس الشكل بالموبايل والكمبيوتر.
String newId() => _uuid.v4();

DateTime Function()? _clock;

/// ساعة بديلة (للاختبارات). null = الساعة الحقيقية.
void setClock(DateTime Function()? fn) => _clock = fn;

/// "هلق" لكل التطبيق (بدل clockNow()).
DateTime clockNow() => _clock?.call() ?? DateTime.now();

/// الوقت بصيغة الداتابيز: UTC، ISO 8601 بالملي ثانية وآخره Z (2026-10-31T14:03:22.123Z).
String ts(DateTime d) {
  final u = d.toUtc();
  String p(int n, [int w = 2]) => n.toString().padLeft(w, '0');
  return '${p(u.year, 4)}-${p(u.month)}-${p(u.day)}T${p(u.hour)}:${p(u.minute)}:${p(u.second)}.${p(u.millisecond, 3)}Z';
}

String? tsOrNull(DateTime? d) => d == null ? null : ts(d);

/// من نص الداتابيز لوقت محلي.
DateTime parseTs(String s) => DateTime.parse(s).toLocal();

DateTime? parseTsOrNull(Object? s) => s == null ? null : parseTs(s as String);

bool _bool(Object? v) => v == 1 || v == true;

int _int(bool b) => b ? 1 : 0;

double? _real(Object? v) => (v as num?)?.toDouble();

/// الأصناف السليمة اسمها بيخلص بـ ___healthy (نفس القاعدة بالكمبيوتر وبـ stats_queries.json).
bool isHealthyClass(String classId) => classId.endsWith('___healthy');

/// نوع النبتة من رقم الصنف (Tomato___Late_blight → Tomato).
String speciesOf(String classId) => classId.split('___').first;

// ------------------------------------------------------------------ القيم المسموحة

enum Severity { none, low, medium, high }

enum ScanStatus { healthy, active, treating, resolved, uncertain }

enum TreatmentStatus {
  pending('pending'),
  inProgress('in_progress'),
  completed('completed'),
  cancelled('cancelled');

  const TreatmentStatus(this.value);
  final String value;
  static TreatmentStatus parse(String v) => values.firstWhere((s) => s.value == v);
}

enum ReminderType {
  watering('watering'),
  fertilizing('fertilizing'),
  treatment('treatment'),
  reScan('re_scan');

  const ReminderType(this.value);
  final String value;
  static ReminderType parse(String v) => values.firstWhere((s) => s.value == v);
}

enum ThermalType { actual, estimated }

// ------------------------------------------------------------------ الكيانات

class Plant {
  Plant({
    required this.id,
    required this.name,
    required this.species,
    required this.dateAdded,
    this.number,
    this.imagePath,
    this.location,
    this.notes,
    this.isFavorite = false,
    this.archivedAt,
    this.block,
    this.rowNo,
    this.positionNo,
    this.variety,
    this.confirmedClass,
    this.confirmedAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory Plant.fromRow(Map<String, Object?> r) => Plant(
        id: r['plant_id']! as String,
        name: r['name']! as String,
        species: r['species']! as String,
        number: r['plant_no'] as int?,
        imagePath: r['image_path'] as String?,
        location: r['location'] as String?,
        dateAdded: parseTs(r['date_added']! as String),
        notes: r['notes'] as String?,
        isFavorite: _bool(r['is_favorite']),
        updatedAt: parseTs(r['updated_at']! as String),
        archivedAt: parseTsOrNull(r['archived_at']),
        block: r['block'] as String?,
        rowNo: r['row_no'] as int?,
        positionNo: r['position_no'] as int?,
        variety: r['variety'] as String?,
        confirmedClass: r['confirmed_class'] as String?,
        confirmedAt: parseTsOrNull(r['confirmed_at']),
      );

  final String id;
  String name;

  /// مكان الشجرة بالأرض: القطعة (A، B...)، الصف، ورقمها بالصف. الكل سوا أو ولا شي.
  String? block;
  int? rowNo;
  int? positionNo;

  /// الصنف (غولدن، ستاركن...).
  String? variety;

  /// التشخيص اللي أكّده المزارع (رقم صنف متل Apple___Apple_scab)، ووقتها. الموديل ممكن يغلط،
  /// فالحالة الرسمية للشجرة هي هاي، مش آخر فحص.
  String? confirmedClass;
  DateTime? confirmedAt;

  /// "B-03-12"، أو null إذا الشجرة مش محطوطة بمكان.
  String? get fieldCode => fieldCodeOf(block, rowNo, positionNo);
  final String species;

  /// بالأرشيف (من قبل ما تتجهّز المزرعة)، أو null = نبتة من المزرعة.
  DateTime? archivedAt;

  /// رقم النبتة جوا نوعها (تفاح #1، تفاح #2...). بينعطى لحاله وقت الإضافة.
  int? number;
  String? imagePath;
  String? location;
  final DateTime dateAdded;
  String? notes;
  bool isFavorite;
  DateTime updatedAt;

  Map<String, Object?> toRow() => {
        'plant_id': id,
        'name': name,
        'species': species,
        'plant_no': number,
        'image_path': imagePath,
        'location': location,
        'date_added': ts(dateAdded),
        'notes': notes,
        'is_favorite': _int(isFavorite),
        'updated_at': ts(updatedAt),
        'archived_at': tsOrNull(archivedAt),
        'block': block,
        'row_no': rowNo,
        'position_no': positionNo,
        'variety': variety,
        'confirmed_class': confirmedClass,
        'confirmed_at': tsOrNull(confirmedAt),
      };
}

/// رمز المكان: القطعة-الصف-الموقع (B-03-12). نفس القاعدة بالكمبيوتر (field_code).
String? fieldCodeOf(String? block, int? row, int? pos) {
  if (block == null || row == null || pos == null) return null;
  String p(int n) => n.toString().padLeft(2, '0');
  return '$block-${p(row)}-${p(pos)}';
}

/// القطعة بالشكل اللي بينحفظ: بلا فراغات وبالحرف الكبير (b → B)، أو null.
String? normalizeBlock(String? s) {
  final v = (s ?? '').trim().replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();
  return v.isEmpty ? null : (v.length > 8 ? v.substring(0, 8) : v);
}

/// اللي بينكتب بالـ QR على الشجرة: plantdoctor:plant:ID. الـ id نفسه عالتلفون والكمبيوتر والسحابة.
const plantQrPrefix = 'plantdoctor:plant:';

String plantQr(Plant p) => '$plantQrPrefix${p.id}';

/// الـ id من نص QR، أو null إذا مش ملصق شجرة.
String? plantIdFromQr(String text) {
  final t = text.trim();
  if (!t.startsWith(plantQrPrefix)) return null;
  final id = t.substring(plantQrPrefix.length).toLowerCase();
  return RegExp(r'^[0-9a-f-]{36}$').hasMatch(id) ? id : null;
}

/// المزارع ومزرعته (حساب المزارع). صف واحد، بيتزامن مع الحساب السحابي.
class FarmProfile {
  FarmProfile({
    required this.id,
    required this.farmerName,
    this.farmName,
    required this.setupDoneAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory FarmProfile.fromRow(Map<String, Object?> r) => FarmProfile(
        id: r['profile_id']! as String,
        farmerName: r['farmer_name']! as String,
        farmName: r['farm_name'] as String?,
        setupDoneAt: parseTs(r['setup_done_at']! as String),
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  String farmerName;
  String? farmName;
  DateTime setupDoneAt;
  DateTime updatedAt;

  Map<String, Object?> toRow() => {
        'profile_id': id,
        'farmer_name': farmerName,
        'farm_name': farmName,
        'setup_done_at': ts(setupDoneAt),
        'updated_at': ts(updatedAt),
      };
}

typedef ScanPrediction = ({String classId, double p});

class Scan {
  Scan({
    required this.id,
    required this.plantId,
    required this.scanDate,
    required this.imagePath,
    required this.predictions,
    this.symptoms,
    this.diagnosisNotes,
    this.thermalImagePath,
    this.thermalType,
    ScanStatus? status,
    this.plantRatio,
    this.looksLikeLeaf = true,
    this.photoCount = 1,
    this.agreeCount = 1,
    this.modelMs,
    this.totalMs,
    this.device,
    this.imageHash,
    this.sessionHash,
    this.deletedAt,
    DateTime? updatedAt,
  })  : assert(predictions.isNotEmpty),
        status = status ?? statusFor(predictions, looksLikeLeaf),
        updatedAt = updatedAt ?? clockNow();

  factory Scan.fromRow(Map<String, Object?> r, List<ScanPrediction> predictions) => Scan(
        id: r['scan_id']! as String,
        plantId: r['plant_id']! as String,
        scanDate: parseTs(r['scan_date']! as String),
        imagePath: r['image_path']! as String,
        predictions: predictions,
        symptoms: r['symptoms'] as String?,
        diagnosisNotes: r['diagnosis_notes'] as String?,
        thermalImagePath: r['thermal_image_path'] as String?,
        thermalType: r['thermal_type'] == null ? null : ThermalType.values.byName(r['thermal_type']! as String),
        status: ScanStatus.values.byName(r['status']! as String),
        plantRatio: _real(r['plant_ratio']),
        looksLikeLeaf: _bool(r['looks_like_leaf']),
        photoCount: r['photo_count']! as int,
        agreeCount: r['agree_count']! as int,
        modelMs: _real(r['model_ms']),
        totalMs: _real(r['total_ms']),
        device: r['device'] as String?,
        imageHash: r['image_hash'] as String?,
        sessionHash: r['session_hash'] as String?,
        deletedAt: parseTsOrNull(r['deleted_at']),
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  String plantId;
  final DateTime scanDate;
  final String imagePath;

  /// أعلى 3 أصناف، الأول هو النتيجة (مرتّبة حسب نوع النبتة، شوف fitToSpecies).
  List<ScanPrediction> predictions;
  String? symptoms;
  String? diagnosisNotes;
  String? thermalImagePath;
  ThermalType? thermalType;
  ScanStatus status;
  final double? plantRatio;
  final bool looksLikeLeaf;
  final int photoCount;
  final int agreeCount;
  final double? modelMs;
  final double? totalMs;
  final String? device;
  final String? imageHash;
  final String? sessionHash;
  DateTime? deletedAt;
  DateTime updatedAt;

  String get diseaseName => predictions.first.classId;
  double get confidence => predictions.first.p;
  String get species => speciesOf(diseaseName);
  bool get isHealthy => isHealthyClass(diseaseName);

  /// تخمين الموديل الأصلي (أعلى احتمال)، حتى لو النتيجة انعدّلت حسب نوع النبتة.
  ScanPrediction get modelTop => predictions.reduce((a, b) => b.p > a.p ? b : a);

  /// النتيجة مش أول تخمين للموديل، لأنو النبتة من نوع تاني.
  bool get adjusted => modelTop.classId != diseaseName;

  /// احتمال إنها سليمة × 100 (من الأصناف المحفوظة).
  double get healthScore => healthScoreOf(predictions);
  Severity get severity => severityOf(predictions);

  Map<String, Object?> toRow() => {
        'scan_id': id,
        'plant_id': plantId,
        'scan_date': ts(scanDate),
        'image_path': imagePath,
        'disease_name': diseaseName,
        'confidence_score': confidence,
        'severity': severity.name,
        'symptoms': symptoms,
        'diagnosis_notes': diagnosisNotes,
        'thermal_image_path': thermalImagePath,
        'thermal_type': thermalType?.name,
        'status': status.name,
        'plant_ratio': plantRatio,
        'looks_like_leaf': _int(looksLikeLeaf),
        'photo_count': photoCount,
        'agree_count': agreeCount,
        'model_ms': modelMs,
        'total_ms': totalMs,
        'device': device,
        'image_hash': imageHash,
        'session_hash': sessionHash,
        'deleted_at': tsOrNull(deletedAt),
        'updated_at': ts(updatedAt),
      };

  List<Map<String, Object?>> predictionRows() => [
        for (var i = 0; i < predictions.length; i++)
          {'scan_id': id, 'rank': i + 1, 'class_id': predictions[i].classId, 'probability': predictions[i].p},
      ];
}

/// نفس القواعد بالكمبيوتر (plant_data/entities.py).
double healthScoreOf(List<ScanPrediction> preds) =>
    (100 * preds.where((p) => isHealthyClass(p.classId)).fold(0.0, (a, p) => a + p.p)).clamp(0.0, 100.0).toDouble();

Severity severityOf(List<ScanPrediction> preds) {
  if (isHealthyClass(preds.first.classId)) return Severity.none;
  final risk = preds.where((p) => !isHealthyClass(p.classId)).fold(0.0, (a, p) => a + p.p);
  return risk < 0.3 ? Severity.low : (risk < 0.7 ? Severity.medium : Severity.high);
}

ScanStatus statusFor(List<ScanPrediction> preds, bool looksLikeLeaf) {
  if (!looksLikeLeaf) return ScanStatus.uncertain;
  return isHealthyClass(preds.first.classId) ? ScanStatus.healthy : ScanStatus.active;
}

/// التشخيص حسب نوع النبتة اللي انحفظ فيها الفحص (نفس fit_to_species بالكمبيوتر).
/// أحسن صنف من نوع النبتة بيصير الأول، والباقي حسب الاحتمال؛ ما في شي بينحذف، فأعلى احتمال بيضل
/// تخمين الموديل الأصلي. match=false يعني ولا صنف من نوع النبتة.
({List<T> list, bool match}) fitToSpecies<T>(List<T> preds, String? species,
    {required String Function(T) classOf, required double Function(T) probOf}) {
  final byP = [...preds]..sort((a, b) => probOf(b).compareTo(probOf(a)));
  if (species == null || species.isEmpty) return (list: byP, match: true);
  final fitted = [
    ...byP.where((x) => speciesOf(classOf(x)) == species),
    ...byP.where((x) => speciesOf(classOf(x)) != species),
  ];
  return (list: fitted, match: speciesOf(classOf(fitted.first)) == species);
}

/// بيرتّب نتايج الفحص حسب نوع نبتته وبيعدّل الحالة: ولا تخمين من نوع النبتة = "غير مؤكد" (فما في بدء علاج).
/// "عم يتعالج" و"تعافت" ما بيتغيّروا، و"مش ورقة" بيضل غير مؤكد.
Scan applyPlantSpecies(Scan s, String? species) {
  final fit = fitToSpecies<ScanPrediction>(s.predictions, species, classOf: (x) => x.classId, probOf: (x) => x.p);
  s.predictions = fit.list;
  if (!s.looksLikeLeaf || s.status == ScanStatus.treating || s.status == ScanStatus.resolved) return s;
  s.status = fit.match ? statusFor(s.predictions, true) : ScanStatus.uncertain;
  return s;
}

class Treatment {
  Treatment({
    required this.id,
    required this.plantId,
    required this.name,
    required this.startDate,
    this.scanId,
    this.description,
    this.endDate,
    this.status = TreatmentStatus.pending,
    this.notes,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory Treatment.fromRow(Map<String, Object?> r) => Treatment(
        id: r['treatment_id']! as String,
        plantId: r['plant_id']! as String,
        scanId: r['scan_id'] as String?,
        name: r['treatment_name']! as String,
        description: r['description'] as String?,
        startDate: parseTs(r['start_date']! as String),
        endDate: parseTsOrNull(r['end_date']),
        status: TreatmentStatus.parse(r['status']! as String),
        notes: r['notes'] as String?,
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  final String plantId;
  String? scanId;
  String name;
  String? description;
  DateTime startDate;
  DateTime? endDate;
  TreatmentStatus status;
  String? notes;
  DateTime updatedAt;

  bool get isActive => status == TreatmentStatus.pending || status == TreatmentStatus.inProgress;

  Map<String, Object?> toRow() => {
        'treatment_id': id,
        'plant_id': plantId,
        'scan_id': scanId,
        'treatment_name': name,
        'description': description,
        'start_date': ts(startDate),
        'end_date': tsOrNull(endDate),
        'status': status.value,
        'notes': notes,
        'updated_at': ts(updatedAt),
      };
}

class TreatmentTask {
  TreatmentTask({
    required this.id,
    required this.treatmentId,
    required this.title,
    this.description,
    this.dueDate,
    this.isCompleted = false,
    this.completedAt,
    this.sortOrder = 0,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory TreatmentTask.fromRow(Map<String, Object?> r) => TreatmentTask(
        id: r['task_id']! as String,
        treatmentId: r['treatment_id']! as String,
        title: r['title']! as String,
        description: r['description'] as String?,
        dueDate: parseTsOrNull(r['due_date']),
        isCompleted: _bool(r['is_completed']),
        completedAt: parseTsOrNull(r['completed_at']),
        sortOrder: r['sort_order']! as int,
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  final String treatmentId;
  String title;
  String? description;
  DateTime? dueDate;
  bool isCompleted;
  DateTime? completedAt;
  int sortOrder;
  DateTime updatedAt;

  Map<String, Object?> toRow() => {
        'task_id': id,
        'treatment_id': treatmentId,
        'title': title,
        'description': description,
        'due_date': tsOrNull(dueDate),
        'is_completed': _int(isCompleted),
        'completed_at': tsOrNull(completedAt),
        'sort_order': sortOrder,
        'updated_at': ts(updatedAt),
      };
}

class PlantProgress {
  PlantProgress({
    required this.id,
    required this.plantId,
    required this.recordDate,
    this.scanId,
    this.imagePath,
    this.healthScore,
    this.notes,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory PlantProgress.fromRow(Map<String, Object?> r) => PlantProgress(
        id: r['progress_id']! as String,
        plantId: r['plant_id']! as String,
        scanId: r['scan_id'] as String?,
        imagePath: r['image_path'] as String?,
        recordDate: parseTs(r['record_date']! as String),
        healthScore: _real(r['health_score']),
        notes: r['notes'] as String?,
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  final String plantId;
  String? scanId;
  String? imagePath;
  DateTime recordDate;
  double? healthScore;
  String? notes;
  DateTime updatedAt;

  Map<String, Object?> toRow() => {
        'progress_id': id,
        'plant_id': plantId,
        'scan_id': scanId,
        'image_path': imagePath,
        'record_date': ts(recordDate),
        'health_score': healthScore,
        'notes': notes,
        'updated_at': ts(updatedAt),
      };
}

/// "كل n يوم" بصيغة RFC 5545 (نفس الصيغة بالكمبيوتر).
String everyDaysRule(int days) => 'FREQ=DAILY;INTERVAL=$days';

int? intervalDays(String? rule) {
  final m = RegExp(r'^FREQ=DAILY;INTERVAL=(\d+)$').firstMatch(rule ?? '');
  return m == null ? null : int.parse(m.group(1)!);
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

class Reminder {
  Reminder({
    required this.id,
    required this.title,
    required this.type,
    required this.scheduledAt,
    this.plantId,
    this.treatmentId,
    this.description,
    this.repeatRule,
    this.isEnabled = true,
    this.lastTriggeredAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? clockNow();

  factory Reminder.fromRow(Map<String, Object?> r) => Reminder(
        id: r['reminder_id']! as String,
        plantId: r['plant_id'] as String?,
        treatmentId: r['treatment_id'] as String?,
        title: r['title']! as String,
        description: r['description'] as String?,
        type: ReminderType.parse(r['reminder_type']! as String),
        scheduledAt: parseTs(r['scheduled_at']! as String),
        repeatRule: r['repeat_rule'] as String?,
        isEnabled: _bool(r['is_enabled']),
        lastTriggeredAt: parseTsOrNull(r['last_triggered_at']),
        updatedAt: parseTs(r['updated_at']! as String),
      );

  final String id;
  String? plantId;
  String? treatmentId;
  String title;
  String? description;
  ReminderType type;
  DateTime scheduledAt;
  String? repeatRule;
  bool isEnabled;
  DateTime? lastTriggeredAt;
  DateTime updatedAt;

  /// كل قديش (بالأيام)، أو null إذا ما بيتكرر.
  int? get everyDays => intervalDays(repeatRule);

  /// كم يوم باقي (سالب = متأخر).
  int daysLeft(DateTime now) => dateOnly(scheduledAt).difference(dateOnly(now)).inDays;

  Map<String, Object?> toRow() => {
        'reminder_id': id,
        'plant_id': plantId,
        'treatment_id': treatmentId,
        'title': title,
        'description': description,
        'reminder_type': type.value,
        'scheduled_at': ts(scheduledAt),
        'repeat_rule': repeatRule,
        'is_enabled': _int(isEnabled),
        'last_triggered_at': tsOrNull(lastTriggeredAt),
        'updated_at': ts(updatedAt),
      };
}

// فتح بيانات التطبيق على الموبايل: الملفات المشتركة من assets/db، والمجلد الخاص بالتطبيق،
// ونقل السجل والتذكيرات القديمة (JSON) أول مرة.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../native.dart';
import 'database.dart';
import 'legacy_import.dart';

const entitiesAsset = 'assets/db/entities.json';
const statsQueriesAsset = 'assets/db/stats_queries.json';

/// بالترتيب. لما تضيف migration جديدة، ضيفها هون وبـ pubspec (الاختبار بيتأكد إنو القائمة كاملة).
const migrationAssets = [
  'assets/db/migrations/001_init.sql',
  'assets/db/migrations/002_sync.sql',
  'assets/db/migrations/003_plant_no.sql',
  'assets/db/migrations/004_farm.sql',
  'assets/db/migrations/005_field_layout.sql',
];

Future<SchemaSpec> loadSchemaSpec(AssetBundle bundle) async =>
    SchemaSpec.parse(await bundle.loadString(entitiesAsset), await bundle.loadString(statsQueriesAsset));

Future<List<Migration>> loadMigrations(AssetBundle bundle) async => [
      for (final a in migrationAssets) (version: migrationVersion(a), sql: await bundle.loadString(a)),
    ];

/// [plantName] و[reminderTitle]: أسماء للبيانات القديمة (بلغة التطبيق الحالية).
Future<PlantDoctorDb> openAppData({
  required String Function(String species) plantName,
  required String Function(ReminderType type) reminderTitle,
  AssetBundle? bundle,
}) async {
  final b = bundle ?? rootBundle;
  final base = await NativeBridge.filesDir() ?? Directory.systemTemp.path;
  final pd = PlantDoctorDb.open(
    dir: '$base/plant_doctor',
    spec: await loadSchemaSpec(b),
    migrations: await loadMigrations(b),
  );
  try {
    final r = importLegacy(
      pd,
      historyDir: '$base/history',
      remindersFile: '$base/reminders.json',
      plantName: plantName,
      reminderTitle: reminderTitle,
    );
    if (r.scans + r.reminders + r.skipped > 0) {
      debugPrint('Imported old data: ${r.scans} scans, ${r.reminders} reminders, ${r.skipped} skipped');
    }
  } catch (e) {
    debugPrint('Old data import failed: $e'); // الملفات القديمة بتضل، والتطبيق بيكمّل
  }
  pd.images.cleanOrphans();
  // بقايا الحديقة التجريبية من نسخة تجريبية قديمة (المزرعة الذكية انشالت)
  final demo = Directory('$base/plant_doctor_demo');
  if (demo.existsSync()) {
    try {
      demo.deleteSync(recursive: true);
    } catch (e) {
      debugPrint('Old demo data cleanup failed: $e');
    }
  }
  return pd;
}


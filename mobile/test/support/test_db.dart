// داتابيز للاختبارات بمجلد مؤقت، من نفس ملفات assets/db اللي بيستعملها التطبيق.

import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:plant_doctor/data/app_data.dart';
import 'package:plant_doctor/data/database.dart';

SchemaSpec testSpec() =>
    SchemaSpec.parse(File(entitiesAsset).readAsStringSync(), File(statsQueriesAsset).readAsStringSync());

List<Migration> testMigrations() => [
      for (final a in migrationAssets) (version: migrationVersion(a), sql: File(a).readAsStringSync()),
    ];

PlantDoctorDb openTestDb(String dir) => PlantDoctorDb.open(dir: dir, spec: testSpec(), migrations: testMigrations());

final tinyJpeg = img.encodeJpg(img.Image(width: 8, height: 8));

/// فحص جاهز لنبتة (الصورة بتنكتب بمجلد images).
Scan addScan(PlantDoctorDb pd, Plant plant, String classId,
    {double p = 0.9, DateTime? at, bool leaf = true, List<ScanPrediction>? more}) {
  return pd.scans.create(
    jpeg: tinyJpeg,
    build: (path) => Scan(
      id: newId(),
      plantId: plant.id,
      scanDate: at ?? DateTime.now(),
      imagePath: path,
      predictions: [(classId: classId, p: p), ...?more],
      looksLikeLeaf: leaf,
    ),
  );
}

Plant addPlant(PlantDoctorDb pd, String species, {String? name}) =>
    pd.plants.insert(Plant(id: newId(), name: name ?? species, species: species, dateAdded: DateTime.now()));

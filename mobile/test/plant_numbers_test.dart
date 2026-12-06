import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/plant_names.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_numbers');
    pd = openTestDb(dir.path);
    PlantNames.register(const [
      PlantClass(
          id: 'Apple___healthy', healthy: true, plant: {'en': 'Apple', 'ar': 'تفاح'}, disease: {'en': 'Healthy'}),
    ]);
  });
  tearDown(() {
    pd.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // ويندوز
    }
  });

  test('each plant gets its own number inside its type', () {
    final a1 = addPlant(pd, 'Apple');
    final a2 = addPlant(pd, 'Apple', name: 'By the well');
    final t1 = addPlant(pd, 'Tomato');
    expect([a1.number, a2.number, t1.number], [1, 2, 1]);
    expect(pd.plants.get(a2.id)!.number, 2);
    expect(PlantNames.title(a1, 'en'), 'Apple #1');
    expect(PlantNames.title(a1, 'ar'), 'تفاح #1');
    expect(PlantNames.title(a2, 'en'), 'Apple #2 · By the well');
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 2]);
  });

  test('farmer sets how many plants of a type; plants with data are kept', () {
    expect(pd.plants.setCount('Apple', 3, name: 'Apple'), isEmpty);
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 2, 3]);
    final third = pd.plants.ofSpecies('Apple').last;
    addScan(pd, third, 'Apple___healthy');
    // من 3 لـ 1: #3 فيها فحص فبتضل، #2 فاضية فبتنشال
    final kept = pd.plants.setCount('Apple', 1, name: 'Apple');
    expect(kept.map((p) => p.number), [3]);
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 3]);
    // نبتة جديدة بتاخد الرقم بعد آخر رقم
    pd.plants.setCount('Apple', 3, name: 'Apple');
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 3, 4]);
    expect(pd.plants.countsBySpecies()['Apple'], 3);
  });

  test('old plants get numbers from the migration, in the order they were added', () {
    final old = Directory('${dir.path}/old')..createSync();
    final v2 = PlantDoctorDb.open(dir: old.path, spec: testSpec(), migrations: testMigrations().take(2).toList());
    for (final (id, at) in [('b', '2026-01-02'), ('a', '2026-01-01'), ('c', '2026-01-03')]) {
      v2.db.execute("INSERT INTO plants (plant_id, name, species, date_added, updated_at) VALUES (?, 'x', 'Apple', ?, ?)",
          [id, '${at}T00:00:00.000Z', '${at}T00:00:00.000Z']);
    }
    v2.close();
    final v3 = openTestDb(old.path);
    expect([for (final id in ['a', 'b', 'c']) v3.plants.get(id)!.number], [1, 2, 3]);
    v3.close();
  });
}

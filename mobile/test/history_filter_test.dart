import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/history_page.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_filter');
    pd = openTestDb(dir.path);
  });
  tearDown(() {
    pd.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // ويندوز
    }
  });

  test('history filter by plant and disease, with counts', () {
    final t1 = addPlant(pd, 'Tomato', name: 'Tomato 1');
    final t2 = addPlant(pd, 'Tomato', name: 'Tomato 2');
    addScan(pd, t1, 'Tomato___Early_blight');
    addScan(pd, t1, 'Tomato___Early_blight');
    addScan(pd, t1, 'Tomato___healthy');
    addScan(pd, t2, 'Tomato___Late_blight');
    final all = pd.scans.all();

    final perPlant = countBy(all, (s) => s.plantId);
    expect(perPlant.first.key, t1.id);
    expect(perPlant.first.value, 3);
    expect(perPlant.last.value, 1);

    final ofT1 = filterScans(all, plant: t1.id);
    expect(ofT1, hasLength(3));
    final diseases = countBy(ofT1, (s) => s.diseaseName);
    expect(diseases.map((e) => e.key), ['Tomato___Early_blight', 'Tomato___healthy']);
    expect(diseases.first.value, 2);

    expect(filterScans(all, plant: t1.id, disease: 'Tomato___Early_blight'), hasLength(2));
    expect(filterScans(all, disease: 'Tomato___Late_blight').single.plantId, t2.id);
    expect(filterScans(all), hasLength(4));
  });
}

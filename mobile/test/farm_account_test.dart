import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_farm');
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

  test('no farm before setup', () {
    expect(pd.farm.get(), isNull);
  });

  test('setup archives the old plants (with their scans) and makes the farm plants', () {
    final oldApple = addPlant(pd, 'Apple');
    final oldGrape = addPlant(pd, 'Grape');
    final scan = addScan(pd, oldApple, 'Apple___healthy');
    final f = pd.farm.setUp(
      farmerName: '  Hasan ',
      farmName: ' ',
      counts: {'Apple': 3, 'Tomato': 2},
      oldPlantIds: [oldApple.id, oldGrape.id],
      kindName: (s) => s,
    );
    expect(f.farmerName, 'Hasan');
    expect(f.farmName, isNull);
    expect(pd.farm.get()!.id, f.id);
    // نباتات المزرعة بس، والترقيم من جديد
    expect(pd.plants.all().map((p) => p.species).toSet(), {'Apple', 'Tomato'});
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 2, 3]);
    expect(pd.plants.countsBySpecies(), {'Apple': 3, 'Tomato': 2});
    // القديم بالأرشيف وما انمسح شي
    expect(pd.plants.archived().map((p) => p.id).toSet(), {oldApple.id, oldGrape.id});
    expect(pd.plants.get(oldApple.id)!.archivedAt, isNotNull);
    expect(pd.scans.get(scan.id), isNotNull);
    // فحص جديد للتفاح بيروح لنبتة من المزرعة، مش للقديمة
    expect(pd.plants.latestOfSpecies('Apple')!.archivedAt, isNull);
  });

  test('saving the profile again updates it', () {
    final f = pd.farm.setUp(farmerName: 'A', counts: const {}, oldPlantIds: const [], kindName: (s) => s);
    pd.farm.save(f..farmName = 'North field');
    expect(pd.farm.get()!.farmName, 'North field');
    expect(pd.db.select('SELECT COUNT(*) n FROM farm_profile').first['n'], 1);
  });
}

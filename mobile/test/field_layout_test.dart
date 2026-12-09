import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/field_page.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_field');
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

  test('field code, block normalising and QR text', () {
    expect(fieldCodeOf('B', 3, 12), 'B-03-12');
    expect(fieldCodeOf('B', null, 12), isNull);
    expect(normalizeBlock(' b 2 '), 'B2');
    expect(normalizeBlock('  '), isNull);
    final p = addPlant(pd, 'Apple');
    expect(plantIdFromQr(plantQr(p)), p.id);
    expect(plantIdFromQr('https://example.com'), isNull);
    expect(plantIdFromQr('plantdoctor:plant:not-an-id'), isNull);
  });

  test('spot, variety and confirmed diagnosis are saved and read back', () {
    final p = addPlant(pd, 'Apple')
      ..block = 'b'
      ..rowNo = 3
      ..positionNo = 12
      ..variety = 'Golden';
    pd.plants.update(p);
    pd.plants.setConfirmed(p, 'Apple___Apple_scab');
    final back = pd.plants.get(p.id)!;
    expect(back.fieldCode, 'B-03-12');
    expect(back.variety, 'Golden');
    expect(back.confirmedClass, 'Apple___Apple_scab');
    expect(back.confirmedAt, isNotNull);
    expect(pd.plants.atSpot('B', 3, 12)!.id, p.id);
    pd.plants.setConfirmed(back, null);
    expect(pd.plants.get(p.id)!.confirmedAt, isNull);
  });

  test('two trees can not share a spot, and the spot goes all together', () {
    final a = addPlant(pd, 'Apple');
    pd.plants.update(a
      ..block = 'A'
      ..rowNo = 1
      ..positionNo = 1);
    final b = addPlant(pd, 'Apple')
      ..block = 'A'
      ..rowNo = 1
      ..positionNo = 1;
    expect(() => pd.plants.update(b), throwsA(isA<SpotTakenException>()));
    b
      ..rowNo = null
      ..positionNo = null;
    expect(() => pd.plants.update(b), throwsArgumentError);
  });

  test('fill a row uses trees without a spot first, then adds new ones, and skips taken spots', () {
    final first = addPlant(pd, 'Apple'); // #1، بلا مكان
    addPlant(pd, 'Grape'); // نوع تاني، ما بينحط
    final taken = addPlant(pd, 'Apple');
    pd.plants.update(taken
      ..block = 'C'
      ..rowNo = 2
      ..positionNo = 2);
    final r = pd.plants.fillRow(species: 'Apple', name: 'Apple', block: 'c', row: 2, count: 4, variety: 'Starking');
    expect(r, (placed: 1, created: 2, skipped: 1));
    expect(pd.plants.get(first.id)!.fieldCode, 'C-02-01');
    expect(pd.plants.get(first.id)!.variety, 'Starking');
    final row = [for (final p in pd.plants.placed()) if (p.block == 'C') p.positionNo];
    expect(row, [1, 2, 3, 4]);
    expect(pd.plants.unplaced().map((p) => p.species), ['Grape']);
    expect(pd.plants.countsBySpecies()['Apple'], 4);
  });

  test('tree state: the confirmed diagnosis wins over the last scan', () {
    final p = addPlant(pd, 'Apple');
    expect(treeState(p, pd.plants.latestScans()[p.id]), TreeState.noScan);
    addScan(pd, p, 'Apple___Apple_scab');
    expect(treeState(p, pd.plants.latestScans()[p.id]), TreeState.unconfirmedSick);
    pd.plants.setConfirmed(p, 'Apple___healthy');
    expect(treeState(pd.plants.get(p.id)!, pd.plants.latestScans()[p.id]), TreeState.healthy);
  });

  test('field layout groups by block, row and spot', () {
    pd.plants.fillRow(species: 'Apple', name: 'Apple', block: 'A', row: 1, count: 3);
    pd.plants.fillRow(species: 'Apple', name: 'Apple', block: 'A', row: 2, count: 2);
    pd.plants.fillRow(species: 'Grape', name: 'Grape', block: 'B', row: 1, count: 1);
    final l = fieldLayout(pd.plants.placed());
    expect(l.keys, ['A', 'B']);
    expect(l['A']!.keys, [1, 2]);
    expect(l['A']![1]!.keys, [1, 2, 3]);
  });

  testWidgets('label sheet: 21 labels a page, PNG pages', (tester) async {
    pd.plants.fillRow(species: 'Apple', name: 'Apple', block: 'A', row: 1, count: 25, variety: 'Golden');
    final pages = await tester.runAsync(() => renderLabelPages(pd.plants.placed(), 'ar'));
    expect(pages, hasLength(2));
    // PNG
    expect(pages![0].sublist(1, 4), [0x50, 0x4E, 0x47]);
    expect(labelText(pd.plants.placed().first, 'en').big, 'A-01-01');
  });

  testWidgets('labels page shows the sheet', (tester) async {
    pd.plants.fillRow(species: 'Apple', name: 'Apple', block: 'A', row: 1, count: 3);
    await tester.pumpWidget(MaterialApp(home: LabelsPage(data: pd, lang: 'en')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    expect(find.text('1 pages · 3 labels'), findsOneWidget);
    expect(find.text('Print'), findsOneWidget);
  });
}

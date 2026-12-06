// طبقة البيانات المشتركة: الجداول متل entities.json، التحقق، CRUD لكل كيان، "تراجع"،
// الصور المشتركة، العلاج، الإحصائيات، نقل البيانات القديمة، والدمج بين نسختين.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/app_data.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/data/legacy_import.dart';
import 'package:plant_doctor/data/schema.dart';
import 'package:plant_doctor/data/sync.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/test_db.dart';

void main() {
  late Directory tmp;
  late PlantDoctorDb pd;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pd_data');
    pd = openTestDb('${tmp.path}/a');
  });
  tearDown(() {
    pd.close();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // ويندوز: ملف لسا مفتوح
    }
  });

  group('schema', () {
    test('tables and columns match entities.json', () {
      final spec = testSpec();
      for (final e in spec.entities.values) {
        final cols = {for (final r in pd.db.select('PRAGMA table_info(${e.table})')) r['name'] as String: r};
        expect(cols.keys.toSet(), e.fields.keys.toSet(), reason: e.table);
        for (final f in e.fields.values) {
          final c = cols[f.name]!;
          expect(c['notnull'] == 1 || c['pk'] as int > 0, f.required, reason: '${e.table}.${f.name} NOT NULL');
          final sqlType = switch (f.type) { 'int' || 'bool' => 'INTEGER', 'real' => 'REAL', _ => 'TEXT' };
          expect(c['type'], sqlType, reason: '${e.table}.${f.name} type');
        }
        final fks = {for (final r in pd.db.select('PRAGMA foreign_key_list(${e.table})')) r['from'] as String: r};
        for (final f in e.fields.values.where((f) => f.references != null)) {
          expect(fks[f.name]?['table'], f.references, reason: '${e.table}.${f.name} FK');
          expect(fks[f.name]?['on_delete'], f.onDelete == 'cascade' ? 'CASCADE' : 'SET NULL');
        }
        expect(fks.length, e.fields.values.where((f) => f.references != null).length, reason: '${e.table} FKs');
      }
      expect(pd.db.userVersion, spec.version);
      // كل عمود مفتاح خارجي عليه index
      final indexed = <String>{};
      for (final t in spec.entities.keys) {
        for (final i in pd.db.select('PRAGMA index_list($t)')) {
          final first = pd.db.select('PRAGMA index_info(${i['name']})').first['name'];
          indexed.add('$t.$first');
        }
      }
      for (final e in spec.entities.values) {
        for (final f in e.fields.values.where((f) => f.references != null)) {
          expect(indexed.contains('${e.table}.${f.name}') || e.key.first == f.name, isTrue, reason: '${e.table}.${f.name} index');
        }
      }
    });

    test('every migration file is listed, in order', () {
      final files = Directory('assets/db/migrations').listSync().map((f) => 'assets/db/migrations/${f.uri.pathSegments.last}').toList()
        ..sort();
      expect(migrationAssets, files);
      expect([for (final a in migrationAssets) migrationVersion(a)], List.generate(files.length, (i) => i + 1));
    });

    test('migrations run once and keep data', () {
      addPlant(pd, 'Tomato');
      pd.close();
      pd = openTestDb('${tmp.path}/a');
      expect(pd.plants.all(), hasLength(1));
      expect(pd.db.userVersion, migrationAssets.length);
    });

    test('a database from a newer app is not touched', () {
      pd.db.userVersion = 99;
      pd.close();
      expect(() => openTestDb('${tmp.path}/a'), throwsStateError);
      pd = openTestDb('${tmp.path}/b'); // للـ tearDown
    });

    test('a corrupt file is moved aside and a new database starts', () {
      pd.close();
      final dir = '${tmp.path}/c';
      Directory(dir).createSync();
      File('$dir/${PlantDoctorDb.fileName}').writeAsStringSync('this is not a database');
      pd = openTestDb(dir);
      expect(pd.plants.all(), isEmpty);
      expect(Directory(dir).listSync().any((f) => f.path.contains('.corrupt-')), isTrue);
    });

    test('a locked database is not moved aside', () {
      // برنامج تاني (نافذة تانية، backup…) ماسك الملف: لازم نرمي الغلط وما نلمس الملف
      addPlant(pd, 'Tomato', name: 'Keep me');
      pd.close();
      final dir = '${tmp.path}/a';
      final holder = sqlite3.open('$dir/${PlantDoctorDb.fileName}');
      try {
        holder.execute('PRAGMA locking_mode = EXCLUSIVE');
        holder.execute('BEGIN EXCLUSIVE');
        holder.execute('UPDATE plants SET name = name');
        expect(
          () => PlantDoctorDb.open(
              dir: dir, spec: testSpec(), migrations: testMigrations(), busyTimeout: const Duration(milliseconds: 50)),
          throwsA(isA<SqliteException>()),
        );
        expect(Directory(dir).listSync().any((f) => f.path.contains('.corrupt-')), isFalse);
      } finally {
        holder.close();
      }
      expect(File('$dir/${PlantDoctorDb.fileName}').existsSync(), isTrue);
      pd = openTestDb(dir);
      expect(pd.plants.all().map((p) => p.name), ['Keep me']);
      expect(Directory(dir).listSync().any((f) => f.path.contains('.corrupt-')), isFalse);
    });

    test('only real corruption counts', () {
      SqliteException err(int code) => SqliteException(extendedResultCode: code, message: 'x');
      expect(PlantDoctorDb.isCorruption(err(11)), isTrue); // malformed / quick_check
      expect(PlantDoctorDb.isCorruption(err(26)), isTrue); // file is not a database
      expect(PlantDoctorDb.isCorruption(err(5)), isFalse); // database is locked
      expect(PlantDoctorDb.isCorruption(err(14)), isFalse); // unable to open database file
      expect(PlantDoctorDb.isCorruption(err(266)), isFalse); // SQLITE_IOERR_READ
    });
  });

  group('validation', () {
    final spec = testSpec();
    Map<String, Object?> plantRow() => Plant(id: newId(), name: 'Basil', species: 'Basil', dateAdded: DateTime.now()).toRow();

    test('accepts a good row', () => expect(validateRow(spec.entities['plants']!, plantRow()), isEmpty));

    test('rejects bad ids, empty names, bad timestamps and unknown fields', () {
      final e = validateRow(spec.entities['plants']!, {...plantRow(), 'plant_id': 'X1', 'name': '  ', 'date_added': '2026-10-31', 'colour': 'g'});
      expect(e.join('|'), allOf(contains('plant_id'), contains('name'), contains('date_added'), contains('unknown field colour')));
    });

    test('rejects values outside enums and ranges', () {
      final plant = addPlant(pd, 'Tomato');
      final s = Scan(id: newId(), plantId: plant.id, scanDate: DateTime.now(), imagePath: 'images/x.jpg', predictions: [(classId: 'Tomato___healthy', p: 0.9)]);
      final row = {...s.toRow(), 'confidence_score': 1.5, 'status': 'great', 'image_path': '/abs/x.jpg'};
      final e = validateRow(spec.entities['scans']!, row);
      expect(e.join('|'), allOf(contains('confidence_score'), contains('status'), contains('image_path')));
      expect(() => pd.insertRow('scans', row), throwsA(isA<ValidationException>()));
    });

    test('end date before start and bad repeat rules are refused', () {
      final plant = addPlant(pd, 'Tomato');
      final t = Treatment(id: newId(), plantId: plant.id, name: 'x', startDate: DateTime(2026, 10, 2), endDate: DateTime(2026, 10, 1));
      expect(() => pd.treatments.insert(t), throwsA(isA<ValidationException>()));
      final r = Reminder(id: newId(), title: 'x', type: ReminderType.watering, scheduledAt: DateTime.now(), repeatRule: 'weekly');
      expect(() => pd.reminders.insert(r), throwsA(isA<ValidationException>()));
    });

    test('the database itself refuses what slips past the app', () {
      final plant = addPlant(pd, 'Tomato');
      expect(
        () => pd.db.execute("UPDATE plants SET is_favorite = 7 WHERE plant_id = ?", [plant.id]),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => pd.db.execute("INSERT INTO scans (scan_id, plant_id, scan_date, image_path, disease_name, confidence_score, severity, status, updated_at) "
            "VALUES ('x', 'no-such-plant', 'd', 'p', 'c', 0.5, 'low', 'active', 'u')"),
        throwsA(isA<SqliteException>()),
      );
    });

    test('timestamps are UTC with milliseconds', () {
      expect(ts(DateTime.utc(2026, 10, 31, 14, 3, 22, 123, 456)), '2026-10-31T14:03:22.123Z');
      final local = DateTime(2026, 1, 2, 3, 4, 5, 6);
      expect(parseTs(ts(local)), local);
    });
  });

  group('CRUD', () {
    test('plants', () {
      final p = addPlant(pd, 'Tomato', name: 'Balcony tomato');
      expect(pd.plants.get(p.id)!.name, 'Balcony tomato');
      pd.plants.update(p
        ..location = 'Balcony'
        ..isFavorite = true
        ..notes = 'Planted in May');
      final back = pd.plants.get(p.id)!;
      expect((back.location, back.isFavorite, back.notes), ('Balcony', true, 'Planted in May'));
      expect(back.updatedAt.isAfter(back.dateAdded) || back.updatedAt == back.dateAdded, isTrue);
      pd.plants.delete(p.id);
      expect(pd.plants.get(p.id), isNull);
    });

    test('scans keep all their fields', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___Late_blight', p: 0.8, more: [(classId: 'Tomato___healthy', p: 0.15), (classId: 'Potato___Late_blight', p: 0.05)]);
      final back = pd.scans.get(s.id)!;
      expect(back.predictions.map((x) => x.classId), ['Tomato___Late_blight', 'Tomato___healthy', 'Potato___Late_blight']);
      expect(back.diseaseName, 'Tomato___Late_blight');
      expect(back.status, ScanStatus.active);
      expect(back.severity, Severity.high);
      expect(back.healthScore, closeTo(15, 1e-9));
      expect(pd.images.file(back.imagePath).existsSync(), isTrue);
      pd.scans.update(back..diagnosisNotes = 'spots on lower leaves');
      expect(pd.scans.get(s.id)!.diagnosisNotes, 'spots on lower leaves');
      pd.scans.delete(s.id);
      expect(pd.scans.get(s.id), isNull);
      expect(pd.images.file(back.imagePath).existsSync(), isFalse);
      expect(pd.plants.get(p.id), isNotNull, reason: 'deleting a scan keeps its plant');
    });

    test('treatment plans and tasks', () {
      final p = addPlant(pd, 'Tomato');
      final t = pd.treatments.insert(Treatment(id: newId(), plantId: p.id, name: 'Neem oil', startDate: DateTime.now()));
      final task = pd.treatments.addTask(TreatmentTask(id: newId(), treatmentId: t.id, title: 'Spray'));
      pd.treatments.updateTask(task..description = 'Every 7 days');
      expect(pd.treatments.tasks(t.id).single.description, 'Every 7 days');
      pd.treatments.update(t..notes = 'bought neem');
      expect(pd.treatments.get(t.id)!.notes, 'bought neem');
      pd.treatments.deleteTask(task);
      expect(pd.treatments.tasks(t.id), isEmpty);
      pd.treatments.delete(t.id);
      expect(pd.treatments.get(t.id), isNull);
    });

    test('progress records', () {
      final p = addPlant(pd, 'Tomato');
      final pr = pd.progress.addPhoto(p.id, tinyJpeg, healthScore: 80, notes: 'new leaves');
      pd.progress.update(pr..healthScore = 85);
      expect(pd.progress.forPlant(p.id).single.healthScore, 85);
      pd.progress.delete(pr.id);
      expect(pd.progress.forPlant(p.id), isEmpty);
      expect(pd.images.file(pr.imagePath!).existsSync(), isFalse);
    });

    test('reminders', () {
      final p = addPlant(pd, 'Tomato');
      final r = pd.reminders.insert(Reminder(
          id: newId(), plantId: p.id, title: 'Water', type: ReminderType.watering, scheduledAt: DateTime(2026, 11, 1), repeatRule: everyDaysRule(3)));
      expect(pd.reminders.get(r.id)!.everyDays, 3);
      expect(r.daysLeft(DateTime(2026, 10, 30, 23)), 2);
      pd.reminders.markDone(r, now: DateTime(2026, 11, 1, 9));
      final back = pd.reminders.get(r.id)!;
      expect(dateOnly(back.scheduledAt), DateTime(2026, 11, 4));
      expect(back.lastTriggeredAt, isNotNull);
      // تذكير مرة وحدة بيتوقف بعد ما يخلص
      final once = pd.reminders.insert(Reminder(id: newId(), title: 'Re-scan', type: ReminderType.reScan, scheduledAt: DateTime.now()));
      pd.reminders.markDone(once);
      expect(pd.reminders.get(once.id)!.isEnabled, isFalse);
      pd.reminders.delete(r.id);
      expect(pd.reminders.get(r.id), isNull);
    });

    test('deleting a plant removes everything linked to it, and leaves tombstones', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___Late_blight');
      final t = pd.treatments.startFromScan(s, name: 'x', steps: ['a'], rescanTitle: 'again');
      pd.progress.addFromScan(s);
      pd.plants.delete(p.id);
      for (final table in ['scans', 'scan_predictions', 'treatments', 'treatment_tasks', 'plant_progress', 'reminders']) {
        expect(pd.db.select('SELECT COUNT(*) n FROM $table').first['n'], 0, reason: table);
      }
      final tombs = {for (final r in pd.db.select('SELECT table_name, record_id FROM deleted_records')) '${r['table_name']}:${r['record_id']}'};
      expect(tombs, containsAll(['plants:${p.id}', 'scans:${s.id}', 'treatments:${t.id}']));
      expect(pd.images.file(s.imagePath).existsSync(), isFalse);
    });
  });

  group('undo', () {
    test('a deleted scan is hidden, and Undo brings it back with the same id, image and place', () {
      final p = addPlant(pd, 'Tomato');
      final older = addScan(pd, p, 'Tomato___healthy', at: DateTime(2026, 10, 1));
      final s = addScan(pd, p, 'Tomato___Late_blight', at: DateTime(2026, 10, 2));
      addScan(pd, p, 'Tomato___healthy', at: DateTime(2026, 10, 3));
      final before = pd.scans.all().map((x) => x.id).toList();
      pd.scans.markDeleted(s.id);
      expect(pd.scans.all().map((x) => x.id), isNot(contains(s.id)));
      expect(pd.stats.dashboard().totalScans, 2);
      expect(pd.images.file(s.imagePath).existsSync(), isTrue);
      expect(pd.scans.restore(s.id), isTrue);
      expect(pd.scans.all().map((x) => x.id), before);
      final back = pd.scans.get(s.id)!;
      expect((back.imagePath, back.diseaseName, back.scanDate), (s.imagePath, s.diseaseName, s.scanDate));
      pd.scans.purge(s.id); // بعد "تراجع" ما بيمسح شي
      expect(pd.scans.get(s.id), isNotNull);
      expect(pd.scans.get(older.id), isNotNull);
    });

    test('when the time runs out the scan and its files are deleted, but the plant stays', () {
      final p = addPlant(pd, 'Tomato');
      final s = pd.scans.setThermal(addScan(pd, p, 'Tomato___Late_blight'), tinyJpeg);
      pd.scans.markDeleted(s.id);
      pd.scans.purge(s.id);
      expect(pd.scans.get(s.id), isNull);
      expect(pd.images.file(s.imagePath).existsSync(), isFalse);
      expect(pd.images.file(s.thermalImagePath!).existsSync(), isFalse);
      expect(pd.plants.get(p.id), isNotNull);
    });

    test('an image still used by progress or the plant photo is kept', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___Late_blight');
      final pr = pd.progress.addFromScan(s);
      pd.scans.markDeleted(s.id);
      pd.scans.purge(s.id);
      expect(pd.images.file(s.imagePath).existsSync(), isTrue);
      expect(pd.progress.get(pr.id)!.scanId, isNull, reason: 'progress keeps its image but loses the link');
      final s2 = addScan(pd, p, 'Tomato___healthy');
      pd.plants.update(p..imagePath = s2.imagePath);
      pd.scans.delete(s2.id);
      expect(pd.images.file(s2.imagePath).existsSync(), isTrue);
      pd.progress.delete(pr.id);
      expect(pd.images.file(s.imagePath).existsSync(), isFalse);
    });

    test('scans left waiting when the app closed are deleted on the next start', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___healthy');
      pd.scans.markDeleted(s.id);
      pd.close();
      pd = openTestDb('${tmp.path}/a');
      expect(pd.scans.get(s.id), isNull);
      expect(pd.images.file(s.imagePath).existsSync(), isFalse);
    });

    test('purgeExpired only takes scans older than the undo time', () {
      final p = addPlant(pd, 'Tomato');
      final a = addScan(pd, p, 'Tomato___healthy'), b = addScan(pd, p, 'Tomato___healthy');
      final now = DateTime.now();
      pd.scans.markDeleted(a.id, at: now.subtract(const Duration(seconds: 10)));
      pd.scans.markDeleted(b.id, at: now);
      expect(pd.scans.purgeExpired(olderThan: pd.undoDuration, now: now), 1);
      expect(pd.scans.get(a.id), isNull);
      expect(pd.scans.get(b.id), isNotNull);
    });
  });

  group('treatment flow', () {
    test('a plan from a scan: tasks, re-scan reminder, and statuses follow the tasks', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___Late_blight');
      final t = pd.treatments.startFromScan(s, name: 'Treat late blight', steps: ['Remove leaves', 'Spray'], rescanTitle: 'Scan again');
      expect(t.status, TreatmentStatus.pending);
      expect(pd.scans.get(s.id)!.status, ScanStatus.treating);
      final tasks = pd.treatments.tasks(t.id);
      expect(tasks.map((x) => x.title), ['Remove leaves', 'Spray', 'Scan again']);
      expect(tasks.last.dueDate, isNotNull);
      final r = pd.reminders.forPlant(p.id).single;
      expect((r.type, r.treatmentId), (ReminderType.reScan, t.id));

      pd.treatments.setTaskDone(tasks.first, true);
      expect(pd.treatments.get(t.id)!.status, TreatmentStatus.inProgress);
      for (final x in pd.treatments.tasks(t.id)) {
        pd.treatments.setTaskDone(x, true);
      }
      final done = pd.treatments.get(t.id)!;
      expect(done.status, TreatmentStatus.completed);
      expect(done.endDate, isNotNull);
      expect(pd.scans.get(s.id)!.status, ScanStatus.resolved);

      pd.treatments.setTaskDone(pd.treatments.tasks(t.id).first, false);
      expect(pd.treatments.get(t.id)!.status, TreatmentStatus.inProgress);
      expect(pd.scans.get(s.id)!.status, ScanStatus.treating);

      pd.treatments.setStatus(pd.treatments.get(t.id)!, TreatmentStatus.cancelled);
      expect(pd.scans.get(s.id)!.status, ScanStatus.active);
      // حذف الخطة: التذكير بيضل بس بدون رابط
      pd.treatments.delete(t.id);
      expect(pd.reminders.get(r.id)!.treatmentId, isNull);
    });
  });

  // النتيجة بتتبع نوع النبتة اللي انحفظ فيها الفحص (نفس PlantSpeciesTest بالكمبيوتر)
  group('plant type check', () {
    const tomatoGuess = <ScanPrediction>[
      (classId: 'Tomato___Septoria_leaf_spot', p: 0.24),
      (classId: 'Apple___Cedar_apple_rust', p: 0.20),
    ];
    Scan peachOn(Plant plant, {bool leaf = true}) =>
        addScan(pd, plant, 'Peach___Bacterial_spot', p: 0.36, more: tomatoGuess, leaf: leaf);

    test('the best guess of the plant type wins, nothing is dropped', () {
      final s = pd.scans.get(peachOn(addPlant(pd, 'Tomato')).id)!;
      expect(s.diseaseName, 'Tomato___Septoria_leaf_spot');
      expect(s.status, ScanStatus.active);
      expect(s.adjusted, isTrue);
      expect(s.modelTop.classId, 'Peach___Bacterial_spot');
      expect(s.predictions, hasLength(3));
    });

    test('no guess of the plant type makes the scan uncertain', () {
      final s = pd.scans.get(peachOn(addPlant(pd, 'Grape')).id)!;
      expect(s.diseaseName, 'Peach___Bacterial_spot');
      expect(s.status, ScanStatus.uncertain);
    });

    test('moving a scan refits it both ways', () {
      final peach = addPlant(pd, 'Peach'), tomato = addPlant(pd, 'Tomato');
      final s = peachOn(peach);
      expect(pd.scans.get(s.id)!.adjusted, isFalse);
      pd.scans.update(s..plantId = tomato.id);
      expect(pd.scans.get(s.id)!.diseaseName, 'Tomato___Septoria_leaf_spot');
      pd.scans.update(s..plantId = peach.id);
      final back = pd.scans.get(s.id)!;
      expect((back.diseaseName, back.adjusted), ('Peach___Bacterial_spot', false));
    });

    test('treating and not-a-leaf keep their status', () {
      final tomato = addPlant(pd, 'Tomato'), grape = addPlant(pd, 'Grape');
      final s = addScan(pd, tomato, 'Tomato___Late_blight');
      pd.treatments.startFromScan(s, name: 'Treat', steps: ['Spray'], rescanTitle: 'Scan again');
      pd.scans.update(pd.scans.get(s.id)!..plantId = grape.id);
      expect(pd.scans.get(s.id)!.status, ScanStatus.treating);
      expect(pd.scans.get(peachOn(tomato, leaf: false).id)!.status, ScanStatus.uncertain);
    });

    test('a healthy guess of the plant type', () {
      final apple = addPlant(pd, 'Apple');
      final s = addScan(pd, apple, 'Peach___healthy', p: 0.5, more: [(classId: 'Apple___healthy', p: 0.3)]);
      final got = pd.scans.get(s.id)!;
      expect((got.diseaseName, got.status), ('Apple___healthy', ScanStatus.healthy));
    });
  });

  group('statistics', () {
    test('are computed from the records', () {
      final tomato = addPlant(pd, 'Tomato'), apple = addPlant(pd, 'Apple'), grape = addPlant(pd, 'Grape');
      addPlant(pd, 'Corn'); // ما انفحصت
      addScan(pd, tomato, 'Tomato___Late_blight', at: DateTime(2026, 10, 1));
      addScan(pd, tomato, 'Tomato___healthy', p: 0.8, at: DateTime(2026, 10, 5)); // آخر فحص سليم
      final appleScan = addScan(pd, apple, 'Apple___Apple_scab', at: DateTime(2026, 10, 6));
      addScan(pd, apple, 'Apple___healthy', at: DateTime(2026, 10, 7), leaf: false); // مش ورقة: ما بينحسب
      addScan(pd, grape, 'Grape___Black_rot', at: DateTime(2026, 10, 7));
      final t = pd.treatments.startFromScan(appleScan, name: 'x', steps: ['a'], rescanTitle: 'again');
      final done = pd.treatments.insert(Treatment(id: newId(), plantId: grape.id, name: 'old', startDate: DateTime(2026, 1, 1), status: TreatmentStatus.completed));

      final st = pd.stats.dashboard(recent: 3);
      expect(st.totalPlants, 4);
      expect(st.totalScans, 5);
      expect(st.healthyPlants, 1);
      expect(st.plantsWithActiveDiagnoses, 2);
      expect(st.activeTreatments, 1);
      expect(st.completedTreatments, 1);
      expect(st.recentScans, hasLength(3));
      expect(st.recentScans.first.scanDate.isAfter(st.recentScans.last.scanDate), isTrue);
      expect({for (final d in st.diseaseFrequency) d.diseaseName: d.count},
          {'Tomato___Late_blight': 1, 'Apple___Apple_scab': 1, 'Grape___Black_rot': 1});
      expect(st.healthTrend.map((d) => d.day).toList(), [...st.healthTrend.map((d) => d.day)]..sort());
      expect(pd.stats.plantTrend(tomato.id).map((d) => d.avgHealth.round()), [0, 80]);

      // بعد ما يخلص العلاج، التفاح بيصير "تعالج" وبينعدّ سليم
      for (final x in pd.treatments.tasks(t.id)) {
        pd.treatments.setTaskDone(x, true);
      }
      final after = pd.stats.dashboard();
      expect((after.healthyPlants, after.plantsWithActiveDiagnoses, after.activeTreatments, after.completedTreatments), (2, 1, 0, 2));
      pd.treatments.delete(done.id);
      expect(pd.stats.dashboard().completedTreatments, 1);
    });
  });

  group('integrity', () {
    test('missing images are reported, orphan files cleaned', () {
      final p = addPlant(pd, 'Tomato');
      final s = addScan(pd, p, 'Tomato___healthy');
      expect(pd.integrityProblems(), isEmpty);
      pd.images.file(s.imagePath).deleteSync();
      expect(pd.integrityProblems(), ['missing image: ${s.imagePath}']);
      pd.images.save(tinyJpeg, 'stray.jpg');
      expect(pd.images.cleanOrphans(), 1);
    });
  });

  group('old data', () {
    test('history.json and reminders.json move into the database once', () {
      final base = Directory('${tmp.path}/old')..createSync();
      final hist = Directory('${base.path}/history')..createSync();
      File('${hist.path}/1700000000000001.jpg').writeAsBytesSync(tinyJpeg);
      File('${hist.path}/history.json').writeAsStringSync(jsonEncode([
        {'id': '1700000000000002', 'time': '2026-10-02T10:00:00.000', 'top': [{'id': 'Tomato___Late_blight', 'p': 0.7}, {'id': 'Tomato___healthy', 'p': 0.2}], 'plantRatio': 0.5, 'modelMs': 40, 'photos': 2, 'agree': 2, 'leaf': true},
        {'id': '1700000000000001', 'time': '2026-10-01T10:00:00.000', 'top': [{'id': 'Tomato___healthy', 'p': 0.9}], 'plantRatio': 0.6},
        {'id': 'broken'},
      ]));
      File('${base.path}/reminders.json').writeAsStringSync(jsonEncode([
        {'id': '9', 'type': 'water', 'everyDays': 3, 'nextDue': '2026-11-01T00:00:00.000', 'plantId': 'Tomato'},
        {'id': '10', 'type': 'check', 'everyDays': 7, 'nextDue': '2026-11-02T00:00:00.000'},
      ]));
      LegacyReport run() => importLegacy(pd,
          historyDir: hist.path, remindersFile: '${base.path}/reminders.json', plantName: (s) => 'My $s', reminderTitle: (t) => t.value);
      final r = run();
      expect((r.scans, r.reminders, r.skipped), (2, 2, 1));
      final plants = pd.plants.all();
      expect(plants.single.name, 'My Tomato');
      final scans = pd.scans.all();
      expect(scans.map((s) => s.diseaseName), ['Tomato___Late_blight', 'Tomato___healthy']);
      expect(scans.first.photoCount, 2);
      expect(scans.first.id, legacyId('scan', '1700000000000002'));
      expect(pd.images.file(scans.last.imagePath).existsSync(), isTrue); // الصورة انتقلت
      expect(pd.images.file(scans.first.imagePath).existsSync(), isFalse); // ما كان إلها صورة: أيقونة
      final rem = pd.reminders.all();
      expect(rem.map((x) => (x.type, x.everyDays, x.plantId)), [(ReminderType.watering, 3, plants.single.id), (ReminderType.reScan, 7, null)]);
      // الملفات القديمة بتضل كنسخة احتياطية، والنقل ما بيتكرر
      expect(File('${hist.path}/history.json.imported').existsSync(), isTrue);
      expect(File('${hist.path}/1700000000000001.jpg').existsSync(), isTrue);
      expect(run(), (scans: 0, reminders: 0, skipped: 0));
    });
  });

  group('merge', () {
    test('newer edits win, deletions travel, images are copied', () {
      final other = openTestDb('${tmp.path}/b');
      final p = addPlant(pd, 'Tomato', name: 'Tomato A');
      final s = addScan(pd, p, 'Tomato___Late_blight');
      // النسخة التانية بتاخد كل شي
      var r = mergeFrom(other, pd.dir);
      expect((r.inserted, r.imagesCopied), (2, 1)); // النبتة والفحص (الأصناف مع الفحص)
      expect(other.scans.get(s.id)!.predictions.single.classId, 'Tomato___Late_blight');
      expect(other.images.file(s.imagePath).existsSync(), isTrue);

      // تعديل هناك أحدث من هون
      final there = other.plants.get(p.id)!;
      other.plants.update(there..name = 'Tomato B');
      r = mergeFrom(pd, other.dir);
      expect(r.updated, 1);
      expect(pd.plants.get(p.id)!.name, 'Tomato B');

      // تعديل أقدم ما بيغلب الأحدث
      pd.plants.update(pd.plants.get(p.id)!..name = 'Tomato C');
      final stale = other.plants.get(p.id)!..notes = 'stale';
      other.db.execute('UPDATE plants SET notes = ?, updated_at = ? WHERE plant_id = ?', [stale.notes, '2000-01-01T00:00:00.000Z', p.id]);
      mergeFrom(pd, other.dir);
      expect(pd.plants.get(p.id)!.name, 'Tomato C');

      // مسح هناك بيمسح هون
      other.scans.delete(s.id);
      r = mergeFrom(pd, other.dir);
      expect(r.deleted, 1);
      expect(pd.scans.get(s.id), isNull);
      expect(pd.plants.get(p.id), isNotNull);

      // وما بيرجع من نسخة لسا فيها
      final copy = openTestDb('${tmp.path}/c');
      final p2 = addPlant(copy, 'Apple');
      mergeFrom(pd, copy.dir);
      pd.plants.delete(p2.id);
      expect(mergeFrom(pd, copy.dir).inserted, 0);
      expect(pd.plants.get(p2.id), isNull);
      other.close();
      copy.close();
    });

    test('a record whose parent is gone here is skipped, not fatal', () {
      final other = openTestDb('${tmp.path}/b');
      final p = addPlant(other, 'Tomato');
      mergeFrom(pd, other.dir);
      pd.plants.delete(p.id);
      // هناك ضاف فحص للنبتة بعد ما انمسحت هون (والنبتة نفسها ما تعدّلت)
      addScan(other, other.plants.get(p.id)!, 'Tomato___healthy');
      other.db.execute('UPDATE plants SET updated_at = ? WHERE plant_id = ?', ['2000-01-01T00:00:00.000Z', p.id]);
      final r = mergeFrom(pd, other.dir);
      expect(r.skipped, 1);
      expect(pd.scans.all(), isEmpty);
      expect(pd.integrityProblems(), isEmpty);
      other.close();
    });
  });
}

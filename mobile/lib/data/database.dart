// طبقة البيانات المشتركة: داتابيز SQLite واحدة (plant_doctor.db) + مجلد صور (images/)،
// بنفس الجداول والقواعد اللي بيستعملها تطبيق الكمبيوتر (plant_data/repository.py).
// الشاشات بتحكي مع الـ repositories بس، وما في SQL برّا هالمجلد.

import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'entities.dart';
import 'schema.dart';

export 'entities.dart';
export 'schema.dart' show SchemaSpec, ValidationException, Migration, migrationVersion;

/// CRUD موحّد لكل كيان.
abstract interface class Repository<T> {
  T? get(String id);
  List<T> all();
  T insert(T entity);
  T update(T entity);
  void delete(String id);
}

class PlantDoctorDb {
  PlantDoctorDb._(this.db, this.dir, this.spec) {
    images = ImageStore(this);
    farm = FarmRepository(this);
    plants = PlantRepository(this);
    scans = ScanRepository(this);
    treatments = TreatmentRepository(this);
    progress = ProgressRepository(this);
    reminders = ReminderRepository(this);
    stats = StatsRepository(this);
  }

  static const fileName = 'plant_doctor.db';

  final Database db;

  /// مجلد البيانات (فيه plant_doctor.db و images/).
  final String dir;
  final SchemaSpec spec;

  late final ImageStore images;
  late final FarmRepository farm;
  late final PlantRepository plants;
  late final ScanRepository scans;
  late final TreatmentRepository treatments;
  late final ProgressRepository progress;
  late final ReminderRepository reminders;
  late final StatsRepository stats;

  Duration get undoDuration => Duration(seconds: spec.undoSeconds);

  /// بيفتح (أو بيعمل) الداتابيز وبيشغّل الـ migrations. إذا الملف خربان فعلاً، منحطه على جنب
  /// (plant_doctor.db.corrupt-…) ومنبدأ واحد جديد بدل ما يوقف التطبيق.
  /// إذا الملف مقفول أو ما انفتح (برنامج تاني فاتحه، backup…) منعيد المحاولة شوي وبعدين منرمي
  /// الغلط: الملف ما بينلمس أبداً.
  static PlantDoctorDb open({
    required String dir,
    required SchemaSpec spec,
    required List<Migration> migrations,
    Duration busyTimeout = const Duration(seconds: 5),
  }) {
    Directory('$dir/images').createSync(recursive: true);
    final path = '$dir/$fileName';
    Database db;
    try {
      db = _openRetrying(path, migrations, busyTimeout);
    } on SqliteException catch (e) {
      if (!isCorruption(e)) rethrow;
      final stamp = clockNow().millisecondsSinceEpoch;
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('$path$suffix');
        if (f.existsSync()) f.renameSync('$path.corrupt-$stamp$suffix');
      }
      db = _openRetrying(path, migrations, busyTimeout);
    }
    final pd = PlantDoctorDb._(db, dir, spec);
    pd.scans.purgeExpired(); // فحوصات انمسحت والتطبيق تسكّر قبل ما يخلص وقت "تراجع"
    return pd;
  }

  /// True بس للخراب الحقيقي: SQLITE_CORRUPT (11، وفيه quick_check فشل) و SQLITE_NOTADB (26).
  /// "database is locked" و "unable to open database file" وأغلاط الـ I/O مش خراب.
  static bool isCorruption(SqliteException e) => e.resultCode == 11 || e.resultCode == 26;

  // SQLITE_BUSY، SQLITE_LOCKED، SQLITE_CANTOPEN: أغلاط مؤقتة منعيد عليها كم مرة
  static const _transientCodes = {5, 6, 14};

  static Database _openRetrying(String path, List<Migration> migrations, Duration busyTimeout,
      {int attempts = 3, Duration pause = const Duration(milliseconds: 200)}) {
    for (var i = 1;; i++) {
      try {
        return _openChecked(path, migrations, busyTimeout);
      } on SqliteException catch (e) {
        if (i >= attempts || !_transientCodes.contains(e.resultCode)) rethrow;
        sleep(pause);
      }
    }
  }

  static Database _openChecked(String path, List<Migration> migrations, Duration busyTimeout) {
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA journal_mode = WAL');
      final ok = db.select('PRAGMA quick_check').first.values.first;
      if (ok != 'ok') throw SqliteException(extendedResultCode: 11, message: 'quick_check: $ok');
      try {
        migrate(db, migrations);
      } on SqliteException catch (e) {
        // the file is fine but the upgrade failed: keep it (it holds the user's data) and stop with the reason
        throw StateError('Database upgrade failed: ${e.message}');
      }
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void close() => db.close();

  /// كل الكتابات المتعلقة ببعض بتصير سوا أو ما بتصير أبداً.
  T transaction<T>(T Function() body) {
    if (!db.autocommit) return body(); // جوا transaction أصلاً
    db.execute('BEGIN IMMEDIATE');
    try {
      final r = body();
      db.execute('COMMIT');
      return r;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---------------------------------------------------------------- مساعدات SQL عامة

  EntitySpec entity(String table) => spec.entities[table]!;

  void insertRow(String table, Map<String, Object?> row) {
    checkRow(entity(table), row);
    final cols = row.keys.toList();
    db.execute(
      'INSERT INTO $table (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')})',
      [for (final c in cols) row[c]],
    );
  }

  /// بيرجّع false إذا الصف مش موجود.
  bool updateRow(String table, Map<String, Object?> row) {
    final e = entity(table);
    checkRow(e, row);
    final key = e.key.single;
    final cols = row.keys.where((c) => c != key).toList();
    db.execute(
      'UPDATE $table SET ${cols.map((c) => '$c = ?').join(', ')} WHERE $key = ?',
      [for (final c in cols) row[c], row[key]],
    );
    return db.updatedRows > 0;
  }

  Map<String, Object?>? rowById(String table, String id) {
    final rs = db.select('SELECT * FROM $table WHERE ${entity(table).key.single} = ?', [id]);
    return rs.isEmpty ? null : Map.of(rs.first);
  }

  /// مشاكل بالداتابيز أو بالصور (فاضية إذا كله تمام). صور ناقصة ما بتعتبر خراب:
  /// الشاشات بتعرض مكانها أيقونة.
  List<String> integrityProblems() {
    final out = <String>[];
    final ic = db.select('PRAGMA integrity_check').map((r) => r.values.first).toList();
    if (ic.length != 1 || ic.first != 'ok') out.addAll(ic.map((e) => 'integrity: $e'));
    for (final r in db.select('PRAGMA foreign_key_check')) {
      out.add('foreign key: ${r['table']} row ${r['rowid']} -> ${r['parent']}');
    }
    for (final p in images.referencedPaths()) {
      if (!images.file(p).existsSync()) out.add('missing image: $p');
    }
    return out;
  }
}

// ------------------------------------------------------------------ الصور

/// الصور بمجلد images/ والداتابيز فيها مسارها النسبي (`images/<id>.jpg`). الصورة وحدة
/// ممكن يستعملها أكتر من سجل (الفحص، التقدّم، صورة النبتة)، فما بتنمسح إلا إذا ما حدا بيستعملها.
class ImageStore {
  ImageStore(this._pd);

  final PlantDoctorDb _pd;

  File file(String relPath) => File('${_pd.dir}/$relPath');

  String save(Uint8List bytes, String name) {
    final rel = 'images/$name';
    file(rel).writeAsBytesSync(bytes, flush: true);
    return rel;
  }

  static const _refsSql = 'SELECT (SELECT COUNT(*) FROM plants WHERE image_path = ?1)'
      ' + (SELECT COUNT(*) FROM scans WHERE image_path = ?1 OR thermal_image_path = ?1)'
      ' + (SELECT COUNT(*) FROM plant_progress WHERE image_path = ?1) AS n';

  int refCount(String relPath) => _pd.db.select(_refsSql, [relPath]).first['n'] as int;

  Set<String> referencedPaths() => {
        for (final r in _pd.db.select('SELECT image_path p FROM plants UNION SELECT image_path FROM scans'
            ' UNION SELECT thermal_image_path FROM scans UNION SELECT image_path FROM plant_progress'))
          if (r['p'] != null) r['p'] as String,
      };

  /// بيمسح الصور اللي ما عاد حدا بيستعملها. إذا الملف مقفول (ويندوز) منتركه للتنظيف الجاي.
  void deleteUnreferenced(Iterable<String?> relPaths) {
    for (final p in relPaths.whereType<String>().toSet()) {
      if (refCount(p) > 0) continue;
      try {
        final f = file(p);
        if (f.existsSync()) f.deleteSync();
      } on FileSystemException {
        // منتركها لـ cleanOrphans
      }
    }
  }

  /// صور بالمجلد ما إلها سجل (مثلاً التطبيق تسكّر بنص الحفظ). بيرجّع كم وحدة انمسحت.
  int cleanOrphans() {
    final refs = referencedPaths();
    var n = 0;
    final d = Directory('${_pd.dir}/images');
    if (!d.existsSync()) return 0;
    for (final f in d.listSync().whereType<File>()) {
      final rel = 'images/${f.uri.pathSegments.last}';
      if (refs.contains(rel)) continue;
      try {
        f.deleteSync();
        n++;
      } on FileSystemException {
        // مقفولة، المرة الجاية
      }
    }
    return n;
  }
}

// ------------------------------------------------------------------ النباتات

/// في شجرة تانية بهالمكان.
class SpotTakenException implements Exception {
  SpotTakenException(this.other);

  final Plant other;

  @override
  String toString() => 'Spot ${other.fieldCode} is taken by ${other.id}';
}

class PlantRepository implements Repository<Plant> {
  PlantRepository(this._pd);

  final PlantDoctorDb _pd;

  @override
  Plant? get(String id) {
    final r = _pd.rowById('plants', id);
    return r == null ? null : Plant.fromRow(r);
  }

  /// المفضّلة أول، وبعدين حسب آخر فحص.
  @override
  List<Plant> all() => [
        for (final r in _pd.db.select('SELECT p.* FROM plants p LEFT JOIN (SELECT plant_id, MAX(scan_date) d FROM scans'
            ' WHERE deleted_at IS NULL GROUP BY plant_id) s ON s.plant_id = p.plant_id WHERE p.archived_at IS NULL'
            ' ORDER BY p.is_favorite DESC, COALESCE(s.d, p.date_added) DESC, p.name'))
          Plant.fromRow(r),
      ];

  /// النبتة بتاخد أول رقم بعد آخر رقم بنوعها إذا ما إلها رقم.
  @override
  Plant insert(Plant p) {
    p.number ??= nextNumber(p.species);
    _checkSpot(p);
    _pd.insertRow('plants', p.toRow());
    return p;
  }

  /// مكان الشجرة: القطعة والصف والموقع سوا أو ولا شي، وما في شجرتين (من المزرعة) بنفس المكان.
  void _checkSpot(Plant p) {
    p.block = normalizeBlock(p.block);
    final set = [p.block != null, p.rowNo != null, p.positionNo != null];
    if (set.contains(true) && set.contains(false)) throw ArgumentError('block, row and position go together');
    if (p.fieldCode == null || p.archivedAt != null) return;
    final other = atSpot(p.block!, p.rowNo!, p.positionNo!);
    if (other != null && other.id != p.id) throw SpotTakenException(other);
  }

  /// الشجرة (من المزرعة) اللي بهالمكان، أو null.
  Plant? atSpot(String block, int row, int pos) {
    final rs = _pd.db.select(
      'SELECT * FROM plants WHERE block = ? AND row_no = ? AND position_no = ? AND archived_at IS NULL ORDER BY rowid LIMIT 1',
      [normalizeBlock(block), row, pos],
    );
    return rs.isEmpty ? null : Plant.fromRow(rs.first);
  }

  /// شجر المزرعة اللي إلها مكان، حسب القطعة والصف والموقع.
  List<Plant> placed() => [
        for (final r in _pd.db.select('SELECT * FROM plants WHERE archived_at IS NULL AND block IS NOT NULL'
            ' AND row_no IS NOT NULL AND position_no IS NOT NULL ORDER BY block, row_no, position_no, rowid'))
          Plant.fromRow(r),
      ];

  /// شجر المزرعة اللي ما إلها مكان لسا.
  List<Plant> unplaced() => [
        for (final r in _pd.db.select('SELECT * FROM plants WHERE archived_at IS NULL'
            ' AND (block IS NULL OR row_no IS NULL OR position_no IS NULL) ORDER BY species, plant_no IS NULL, plant_no, rowid'))
          Plant.fromRow(r),
      ];

  /// المزارع أكّد التشخيص (رقم صنف)، أو null = شيل التأكيد.
  Plant setConfirmed(Plant p, String? classId) => update(p
    ..confirmedClass = classId
    ..confirmedAt = classId == null ? null : clockNow());

  /// صف كامل بخطوة وحدة: المواقع من [start] لـ start+count-1 بالقطعة والصف.
  /// كل موقع فاضي بياخد أول شجرة من هالنوع ما إلها مكان (حسب رقمها)، وإذا خلصوا بتنضاف شجرة جديدة.
  /// المواقع المحجوزة بتضل متل ما هي.
  ({int placed, int created, int skipped}) fillRow({
    required String species,
    required String name,
    required String block,
    required int row,
    required int count,
    int start = 1,
    String? variety,
  }) {
    var placedN = 0, created = 0, skipped = 0;
    _pd.transaction(() {
      final free = [for (final p in unplaced()) if (p.species == species) p];
      for (var pos = start; pos < start + count; pos++) {
        if (atSpot(block, row, pos) != null) {
          skipped++;
          continue;
        }
        if (free.isNotEmpty) {
          final p = free.removeAt(0)
            ..block = block
            ..rowNo = row
            ..positionNo = pos;
          if (variety != null) p.variety = variety;
          update(p);
          placedN++;
        } else {
          insert(Plant(
              id: newId(), name: name, species: species, dateAdded: clockNow(),
              block: block, rowNo: row, positionNo: pos, variety: variety));
          created++;
        }
      }
    });
    return (placed: placedN, created: created, skipped: skipped);
  }

  /// آخر فحص لكل شجرة: (الصنف، الحالة).
  Map<String, ({String classId, ScanStatus status})> latestScans() => {
        for (final r in _pd.db.select('SELECT plant_id, disease_name, status, MAX(scan_date) d FROM scans'
            ' WHERE deleted_at IS NULL GROUP BY plant_id'))
          r['plant_id'] as String: (classId: r['disease_name'] as String, status: ScanStatus.values.byName(r['status'] as String)),
      };

  /// الرقم الجاي بهالنوع (أكبر رقم + 1).
  int nextNumber(String species) =>
      ((_pd.db.select('SELECT MAX(plant_no) n FROM plants WHERE species = ? AND archived_at IS NULL', [species]).first['n']
              as int?) ??
          0) +
      1;

  /// نباتات نوع واحد حسب رقمها.
  List<Plant> ofSpecies(String species) => [
        for (final r in _pd.db.select(
            'SELECT * FROM plants WHERE species = ? AND archived_at IS NULL ORDER BY plant_no IS NULL, plant_no, date_added, rowid',
            [species]))
          Plant.fromRow(r),
      ];

  /// عدد كل نوع (للأنواع اللي إلها نباتات).
  Map<String, int> countsBySpecies() => {
        for (final r in _pd.db.select('SELECT species, COUNT(*) n FROM plants WHERE archived_at IS NULL GROUP BY species'))
          r['species'] as String: r['n'] as int,
      };

  /// نبتة فاضية (ما إلها فحوصات ولا علاج ولا تقدّم ولا تذكيرات)؟
  bool isEmpty(String id) => _pd.db.select(
        'SELECT (SELECT COUNT(*) FROM scans WHERE plant_id = ?1) + (SELECT COUNT(*) FROM treatments WHERE plant_id = ?1)'
        ' + (SELECT COUNT(*) FROM plant_progress WHERE plant_id = ?1) + (SELECT COUNT(*) FROM reminders WHERE plant_id = ?1) n',
        [id],
      ).first['n'] == 0;

  /// المزارع بيحدد قديش عنده من هالنوع: بنضيف نباتات بالأرقام الجاية، أو بنشيل آخر النباتات الفاضية.
  /// بيرجّع النباتات اللي ما انشالت لأن فيها بيانات (لازم تنمسح من صفحتها إذا بدك).
  List<Plant> setCount(String species, int count, {required String name}) {
    final kept = <Plant>[];
    _pd.transaction(() {
      final have = ofSpecies(species);
      for (var i = have.length; i < count; i++) {
        insert(Plant(id: newId(), name: name, species: species, dateAdded: clockNow()));
      }
      // منشيل من الآخر (أكبر رقم)، الفاضية بس
      var extra = have.length - count;
      for (final p in have.reversed) {
        if (extra <= 0) break;
        if (isEmpty(p.id)) {
          delete(p.id);
        } else {
          kept.add(p);
        }
        extra--;
      }
    });
    return kept;
  }

  @override
  Plant update(Plant p) {
    _checkSpot(p);
    p.updatedAt = clockNow();
    if (!_pd.updateRow('plants', p.toRow())) throw StateError('No plant ${p.id}');
    return p;
  }

  /// بيمسح النبتة مع فحوصاتها وعلاجاتها وتقدّمها وتذكيراتها (ON DELETE CASCADE)، والصور اللي ما عاد إلها لزوم.
  @override
  void delete(String id) {
    _pd.transaction(() {
      final paths = [
        for (final r in _pd.db.select(
            'SELECT image_path p FROM plants WHERE plant_id = ?1 UNION ALL SELECT image_path FROM scans WHERE plant_id = ?1'
            ' UNION ALL SELECT thermal_image_path FROM scans WHERE plant_id = ?1'
            ' UNION ALL SELECT image_path FROM plant_progress WHERE plant_id = ?1',
            [id]))
          r['p'] as String?,
      ];
      _pd.db.execute('DELETE FROM plants WHERE plant_id = ?', [id]);
      _pd.images.deleteUnreferenced(paths);
    });
  }

  /// آخر نبتة من هالنوع انفحصت (أو انضافت)، أو null.
  Plant? latestOfSpecies(String species) {
    final rs = _pd.db.select(
      'SELECT p.* FROM plants p LEFT JOIN scans s ON s.plant_id = p.plant_id AND s.deleted_at IS NULL'
      ' WHERE p.species = ? AND p.archived_at IS NULL GROUP BY p.plant_id ORDER BY COALESCE(MAX(s.scan_date), p.date_added) DESC, p.rowid DESC LIMIT 1',
      [species],
    );
    return rs.isEmpty ? null : Plant.fromRow(rs.first);
  }

  /// نباتات الأرشيف (من قبل ما تتجهّز المزرعة).
  List<Plant> archived() => [
        for (final r in _pd.db.select('SELECT * FROM plants WHERE archived_at IS NOT NULL ORDER BY species, plant_no, rowid'))
          Plant.fromRow(r),
      ];

  /// هالنباتات بتروح عالأرشيف مع فحوصاتها (ما بينمسح شي)، وتذكيراتها بتوقف.
  void archive(Iterable<String> ids) {
    final when = clockNow();
    _pd.transaction(() {
      for (final id in ids) {
        final p = get(id);
        if (p == null || p.archivedAt != null) continue;
        update(p..archivedAt = when);
        for (final r in _pd.reminders.forPlant(id)) {
          if (r.isEnabled) _pd.reminders.update(r..isEnabled = false);
        }
      }
    });
  }

  /// النبتة اللي بينحفظ فيها فحص جديد من هالنوع: آخر وحدة من نفس النوع، أو وحدة جديدة باسم [name].
  Plant forSpecies(String species, {required String name}) =>
      latestOfSpecies(species) ?? insert(Plant(id: newId(), name: name, species: species, dateAdded: clockNow()));

  /// صورة النبتة: الصورة اللي اخترتها، أو صورة آخر فحص.
  String? displayImage(Plant p) {
    if (p.imagePath != null) return p.imagePath;
    final rs = _pd.db.select(
        'SELECT image_path FROM scans WHERE plant_id = ? AND deleted_at IS NULL ORDER BY scan_date DESC, rowid DESC LIMIT 1',
        [p.id]);
    return rs.isEmpty ? null : rs.first['image_path'] as String;
  }
}

// ------------------------------------------------------------------ حساب المزارع

class FarmRepository {
  FarmRepository(this._pd);

  final PlantDoctorDb _pd;

  /// المزرعة (آخر وحدة انعدّلت إذا جهازين جهّزوها سوا)، أو null إذا لسا ما تجهّزت.
  FarmProfile? get() {
    final rs = _pd.db.select('SELECT * FROM farm_profile ORDER BY updated_at DESC LIMIT 1');
    return rs.isEmpty ? null : FarmProfile.fromRow(rs.first);
  }

  FarmProfile save(FarmProfile f) {
    f.updatedAt = clockNow();
    if (_pd.rowById('farm_profile', f.id) == null) {
      _pd.insertRow('farm_profile', f.toRow());
    } else {
      _pd.updateRow('farm_profile', f.toRow());
    }
    return f;
  }

  /// تجهيز المزرعة: النباتات القديمة ([oldPlantIds]) بتروح عالأرشيف، وبتنعمل نباتات المزرعة بالعدد
  /// اللي حدّده المزارع لكل نوع (كل وحدة برقمها)، وبينحفظ الحساب. كله سوا أو ولا شي.
  FarmProfile setUp({
    required String farmerName,
    String? farmName,
    required Map<String, int> counts,
    required Iterable<String> oldPlantIds,
    required String Function(String species) kindName,
  }) =>
      _pd.transaction(() {
        _pd.plants.archive(oldPlantIds);
        for (final e in counts.entries) {
          _pd.plants.setCount(e.key, e.value, name: kindName(e.key));
        }
        final f = get() ?? FarmProfile(id: newId(), farmerName: farmerName, setupDoneAt: clockNow());
        return save(f
          ..farmerName = farmerName.trim()
          ..farmName = (farmName ?? '').trim().isEmpty ? null : farmName!.trim());
      });
}

// ------------------------------------------------------------------ الفحوصات

class ScanRepository implements Repository<Scan> {
  ScanRepository(this._pd);

  final PlantDoctorDb _pd;

  List<ScanPrediction> _predictions(String scanId) => [
        for (final r in _pd.db.select('SELECT class_id, probability FROM scan_predictions WHERE scan_id = ? ORDER BY rank', [scanId]))
          (classId: r['class_id'] as String, p: (r['probability'] as num).toDouble()),
      ];

  Scan _fromRow(Map<String, Object?> r) {
    final preds = _predictions(r['scan_id']! as String);
    // فحص بدون أصناف (داتابيز من نسخة غلط): منستعمل النتيجة الأساسية
    return Scan.fromRow(r, preds.isEmpty ? [(classId: r['disease_name']! as String, p: (r['confidence_score']! as num).toDouble())] : preds);
  }

  List<Scan> _query(String where, [List<Object?> args = const [], String limit = '']) => [
        for (final r in _pd.db.select('SELECT * FROM scans WHERE $where ORDER BY scan_date DESC, rowid DESC $limit', args))
          _fromRow(r),
      ];

  /// حتى لو مستني "تراجع" (عشان الشاشة تقدر ترجّعه).
  @override
  Scan? get(String id) {
    final r = _pd.rowById('scans', id);
    return r == null ? null : _fromRow(r);
  }

  /// سجل الفحوصات: الأحدث أول، بدون اللي انمسحوا.
  @override
  List<Scan> all() => _query('deleted_at IS NULL');

  List<Scan> forPlant(String plantId) => _query('deleted_at IS NULL AND plant_id = ?', [plantId]);

  Scan? latest() {
    final l = _query('deleted_at IS NULL', const [], 'LIMIT 1');
    return l.isEmpty ? null : l.first;
  }

  void _writePredictions(Scan s) {
    _pd.db.execute('DELETE FROM scan_predictions WHERE scan_id = ?', [s.id]);
    for (final row in s.predictionRows()) {
      _pd.insertRow('scan_predictions', row);
    }
  }

  /// النتيجة حسب نوع النبتة اللي انحفظ فيها الفحص (applyPlantSpecies).
  void _fit(Scan s) {
    final plant = _pd.plants.get(s.plantId);
    if (plant != null) applyPlantSpecies(s, plant.species);
  }

  @override
  Scan insert(Scan s) {
    _pd.transaction(() {
      _fit(s);
      _pd.insertRow('scans', s.toRow());
      _writePredictions(s);
    });
    return s;
  }

  /// فحص جديد مع صورته (الصورة بتنكتب أول، فإذا الحفظ ما زبط بتنمسح).
  Scan create({required Scan Function(String imagePath) build, required Uint8List jpeg}) {
    final id = newId();
    final rel = _pd.images.save(jpeg, '$id.jpg');
    try {
      return insert(build(rel));
    } catch (_) {
      _pd.images.deleteUnreferenced([rel]);
      rethrow;
    }
  }

  @override
  Scan update(Scan s) {
    s.updatedAt = clockNow();
    _pd.transaction(() {
      _fit(s);
      if (!_pd.updateRow('scans', s.toRow())) throw StateError('No scan ${s.id}');
      _writePredictions(s);
    });
    return s;
  }

  /// بدّل فحص بنتيجة أحدث لنفس الصورة (لما تنضاف صور إضافية): نفس الرقم، صورة جديدة.
  Scan replace(Scan old, Scan Function(String imagePath) build, Uint8List jpeg) {
    final rel = _pd.images.save(jpeg, '${old.id}-${clockNow().millisecondsSinceEpoch}.jpg');
    final s = build(rel);
    _pd.transaction(() {
      update(s);
      _pd.images.deleteUnreferenced([old.imagePath]);
    });
    return s;
  }

  /// مسح نهائي فوري (مع الصور اللي ما حدا تاني بيستعملها). النبتة بتضل.
  @override
  void delete(String id) {
    _pd.transaction(() {
      final s = get(id);
      if (s == null) return;
      _pd.db.execute('DELETE FROM scans WHERE scan_id = ?', [id]);
      _pd.images.deleteUnreferenced([s.imagePath, s.thermalImagePath]);
    });
  }

  /// مسح مع "تراجع": الفحص بيختفي من السجل فوراً، بس الصف والصور بيضلّوا لحد [purge].
  void markDeleted(String id, {DateTime? at}) =>
      _pd.db.execute('UPDATE scans SET deleted_at = ? WHERE scan_id = ? AND deleted_at IS NULL', [ts(at ?? clockNow()), id]);

  /// "تراجع": نفس الرقم، الصورة، المعلومات ومكانه بالسجل (الترتيب حسب وقت الفحص).
  bool restore(String id) {
    _pd.db.execute('UPDATE scans SET deleted_at = NULL WHERE scan_id = ?', [id]);
    return _pd.db.updatedRows > 0;
  }

  /// خلص وقت "تراجع": منمسحه نهائياً (إلا إذا رجع).
  void purge(String id) {
    final r = _pd.db.select('SELECT 1 FROM scans WHERE scan_id = ? AND deleted_at IS NOT NULL', [id]);
    if (r.isNotEmpty) delete(id);
  }

  /// بيمسح كل الفحوصات اللي خلص وقت "تراجع" تبعها (افتراضياً كلها). بيرجّع كم واحد.
  int purgeExpired({Duration? olderThan, DateTime? now}) {
    final cutoff = ts((now ?? clockNow()).subtract(olderThan ?? Duration.zero));
    final ids = [
      for (final r in _pd.db.select('SELECT scan_id FROM scans WHERE deleted_at IS NOT NULL AND deleted_at <= ?', [cutoff]))
        r['scan_id'] as String,
    ];
    ids.forEach(delete);
    return ids.length;
  }

  /// بيمسح كل السجل (النباتات بتضل).
  void clear() {
    _pd.transaction(() {
      for (final s in _query('1')) {
        delete(s.id);
      }
    });
  }

  /// صورة العرض الحراري لفحص (estimated: محسوبة من ألوان الصورة، مش كاميرا حرارية).
  Scan setThermal(Scan s, Uint8List image, {ThermalType type = ThermalType.estimated, String ext = 'jpg'}) {
    final old = s.thermalImagePath;
    s
      ..thermalImagePath = _pd.images.save(image, '${s.id}-thermal.$ext')
      ..thermalType = type;
    update(s);
    if (old != null && old != s.thermalImagePath) _pd.images.deleteUnreferenced([old]);
    return s;
  }
}

// ------------------------------------------------------------------ العلاج

class TreatmentRepository implements Repository<Treatment> {
  TreatmentRepository(this._pd);

  final PlantDoctorDb _pd;

  @override
  Treatment? get(String id) {
    final r = _pd.rowById('treatments', id);
    return r == null ? null : Treatment.fromRow(r);
  }

  /// النشطة أول، وبعدين الأحدث.
  @override
  List<Treatment> all() => _list('1');

  List<Treatment> forPlant(String plantId) => _list('plant_id = ?', [plantId]);

  List<Treatment> forScan(String scanId) => _list('scan_id = ?', [scanId]);

  List<Treatment> _list(String where, [List<Object?> args = const []]) => [
        for (final r in _pd.db.select(
            "SELECT * FROM treatments WHERE $where ORDER BY status IN ('pending', 'in_progress') DESC, start_date DESC", args))
          Treatment.fromRow(r),
      ];

  @override
  Treatment insert(Treatment t) {
    _pd.insertRow('treatments', t.toRow());
    return t;
  }

  @override
  Treatment update(Treatment t) {
    t.updatedAt = clockNow();
    if (!_pd.updateRow('treatments', t.toRow())) throw StateError('No treatment ${t.id}');
    return t;
  }

  @override
  void delete(String id) => _pd.transaction(() {
        final t = get(id);
        _pd.db.execute('DELETE FROM treatments WHERE treatment_id = ?', [id]);
        if (t?.scanId != null) _syncScanStatus(t!.scanId!);
      });

  List<TreatmentTask> tasks(String treatmentId) => [
        for (final r in _pd.db.select('SELECT * FROM treatment_tasks WHERE treatment_id = ? ORDER BY sort_order, rowid', [treatmentId]))
          TreatmentTask.fromRow(r),
      ];

  TreatmentTask addTask(TreatmentTask task) {
    _pd.transaction(() {
      _pd.insertRow('treatment_tasks', task.toRow());
      _refreshStatus(task.treatmentId);
    });
    return task;
  }

  TreatmentTask updateTask(TreatmentTask task) {
    task.updatedAt = clockNow();
    _pd.transaction(() {
      if (!_pd.updateRow('treatment_tasks', task.toRow())) throw StateError('No task ${task.id}');
      _refreshStatus(task.treatmentId);
    });
    return task;
  }

  void deleteTask(TreatmentTask task) => _pd.transaction(() {
        _pd.db.execute('DELETE FROM treatment_tasks WHERE task_id = ?', [task.id]);
        _refreshStatus(task.treatmentId);
      });

  TreatmentTask setTaskDone(TreatmentTask task, bool done) {
    task
      ..isCompleted = done
      ..completedAt = done ? clockNow() : null;
    return updateTask(task);
  }

  /// خطة علاج من فحص: المهام بالترتيب، و"افحص مرة تانية" بعد [rescanDays] يوم مع تذكير.
  /// الفحص بيصير "عم يتعالج".
  Treatment startFromScan(
    Scan scan, {
    required String name,
    required List<String> steps,
    String? description,
    required String rescanTitle,
    int rescanDays = 7,
  }) {
    final now = clockNow();
    final t = Treatment(id: newId(), plantId: scan.plantId, scanId: scan.id, name: name, description: description, startDate: now);
    final due = dateOnly(now).add(Duration(days: rescanDays));
    _pd.transaction(() {
      insert(t);
      var i = 0;
      for (final s in steps) {
        _pd.insertRow('treatment_tasks', TreatmentTask(id: newId(), treatmentId: t.id, title: s, sortOrder: i++).toRow());
      }
      _pd.insertRow('treatment_tasks',
          TreatmentTask(id: newId(), treatmentId: t.id, title: rescanTitle, dueDate: due, sortOrder: i).toRow());
      _pd.reminders.insert(Reminder(
        id: newId(),
        plantId: scan.plantId,
        treatmentId: t.id,
        title: rescanTitle,
        type: ReminderType.reScan,
        scheduledAt: due,
      ));
      _syncScanStatus(scan.id);
    });
    return get(t.id)!;
  }

  /// بيغيّر الحالة يدوياً (مثلاً إلغاء)، وبيحدّث حالة الفحص المرتبط.
  Treatment setStatus(Treatment t, TreatmentStatus status) {
    t.status = status;
    if (status == TreatmentStatus.completed) t.endDate ??= clockNow();
    _pd.transaction(() {
      update(t);
      if (t.scanId != null) _syncScanStatus(t.scanId!);
    });
    return t;
  }

  /// الحالة من المهام: ولا وحدة خالصة = pending، بعضها = in_progress، كلها = completed.
  /// الملغاة بتضل ملغاة.
  void _refreshStatus(String treatmentId) {
    final t = get(treatmentId);
    if (t == null || t.status == TreatmentStatus.cancelled) return;
    final list = tasks(treatmentId);
    final done = list.where((x) => x.isCompleted).length;
    final status = list.isEmpty || done == 0
        ? TreatmentStatus.pending
        : (done == list.length ? TreatmentStatus.completed : TreatmentStatus.inProgress);
    if (status == t.status) return;
    t
      ..status = status
      ..endDate = status == TreatmentStatus.completed ? (t.endDate ?? clockNow()) : t.endDate;
    update(t);
    if (t.scanId != null) _syncScanStatus(t.scanId!);
  }

  /// حالة الفحص المريض من علاجاته: في علاج نشط = treating، كلها خلصت = resolved، غير هيك active.
  void _syncScanStatus(String scanId) {
    final s = _pd.scans.get(scanId);
    if (s == null || s.status == ScanStatus.healthy || s.status == ScanStatus.uncertain) return;
    final list = forScan(scanId).where((t) => t.status != TreatmentStatus.cancelled).toList();
    final status = list.any((t) => t.isActive)
        ? ScanStatus.treating
        : (list.isNotEmpty && list.every((t) => t.status == TreatmentStatus.completed) ? ScanStatus.resolved : ScanStatus.active);
    if (status != s.status) _pd.scans.update(s..status = status);
  }
}

// ------------------------------------------------------------------ التقدّم

class ProgressRepository implements Repository<PlantProgress> {
  ProgressRepository(this._pd);

  final PlantDoctorDb _pd;

  @override
  PlantProgress? get(String id) {
    final r = _pd.rowById('plant_progress', id);
    return r == null ? null : PlantProgress.fromRow(r);
  }

  @override
  List<PlantProgress> all() => _list('1');

  /// الأقدم أول (للمقارنة مع الوقت).
  List<PlantProgress> forPlant(String plantId) => _list('plant_id = ?', [plantId]);

  List<PlantProgress> _list(String where, [List<Object?> args = const []]) => [
        for (final r in _pd.db.select('SELECT * FROM plant_progress WHERE $where ORDER BY record_date, rowid', args))
          PlantProgress.fromRow(r),
      ];

  @override
  PlantProgress insert(PlantProgress p) {
    _pd.insertRow('plant_progress', p.toRow());
    return p;
  }

  @override
  PlantProgress update(PlantProgress p) {
    p.updatedAt = clockNow();
    if (!_pd.updateRow('plant_progress', p.toRow())) throw StateError('No progress ${p.id}');
    return p;
  }

  @override
  void delete(String id) => _pd.transaction(() {
        final p = get(id);
        _pd.db.execute('DELETE FROM plant_progress WHERE progress_id = ?', [id]);
        _pd.images.deleteUnreferenced([p?.imagePath]);
      });

  /// بيحفظ فحص كنقطة بسجل التقدّم: نفس الصورة (مشتركة، ما بتنسخ) ونفس علامة الصحة.
  PlantProgress addFromScan(Scan s, {String? notes}) => insert(PlantProgress(
        id: newId(),
        plantId: s.plantId,
        scanId: s.id,
        imagePath: s.imagePath,
        recordDate: s.scanDate,
        healthScore: s.status == ScanStatus.uncertain ? null : double.parse(s.healthScore.toStringAsFixed(1)),
        notes: notes,
      ));

  /// صورة جديدة للتقدّم (بدون فحص).
  PlantProgress addPhoto(String plantId, Uint8List jpeg, {double? healthScore, String? notes}) {
    final id = newId();
    final rel = _pd.images.save(jpeg, '$id.jpg');
    try {
      return insert(PlantProgress(
          id: id, plantId: plantId, imagePath: rel, recordDate: clockNow(), healthScore: healthScore, notes: notes));
    } catch (_) {
      _pd.images.deleteUnreferenced([rel]);
      rethrow;
    }
  }
}

// ------------------------------------------------------------------ التذكيرات

class ReminderRepository implements Repository<Reminder> {
  ReminderRepository(this._pd);

  final PlantDoctorDb _pd;

  @override
  Reminder? get(String id) {
    final r = _pd.rowById('reminders', id);
    return r == null ? null : Reminder.fromRow(r);
  }

  /// الأقرب موعداً أول (المفعّلة قبل الموقّفة).
  @override
  List<Reminder> all() => _list('1');

  List<Reminder> forPlant(String plantId) => _list('plant_id = ?', [plantId]);

  List<Reminder> _list(String where, [List<Object?> args = const []]) => [
        for (final r in _pd.db.select('SELECT * FROM reminders WHERE $where ORDER BY is_enabled DESC, scheduled_at, rowid', args))
          Reminder.fromRow(r),
      ];

  /// المفعّلة اللي موعدها خلال [days] يوم (مع المتأخرة).
  List<Reminder> dueWithin(int days, DateTime now) => [
        for (final r in _list('is_enabled = 1'))
          if (r.daysLeft(now) <= days) r,
      ];

  @override
  Reminder insert(Reminder r) {
    _pd.insertRow('reminders', r.toRow());
    return r;
  }

  @override
  Reminder update(Reminder r) {
    r.updatedAt = clockNow();
    if (!_pd.updateRow('reminders', r.toRow())) throw StateError('No reminder ${r.id}');
    return r;
  }

  @override
  void delete(String id) => _pd.db.execute('DELETE FROM reminders WHERE reminder_id = ?', [id]);

  /// خلص: إذا بيتكرر، الموعد الجاي بعد كم يوم من اليوم؛ إذا لأ، بيتوقف.
  Reminder markDone(Reminder r, {DateTime? now}) {
    final t = now ?? clockNow();
    final every = r.everyDays;
    r.lastTriggeredAt = t;
    if (every != null) {
      r.scheduledAt = dateOnly(t).add(Duration(days: every));
    } else {
      r.isEnabled = false;
    }
    return update(r);
  }
}

// ------------------------------------------------------------------ الإحصائيات

typedef DayHealth = ({String day, double avgHealth, int scans});

class DashboardStats {
  const DashboardStats({
    required this.totalPlants,
    required this.totalScans,
    required this.healthyPlants,
    required this.plantsWithActiveDiagnoses,
    required this.activeTreatments,
    required this.completedTreatments,
    required this.recentScans,
    required this.healthTrend,
    required this.diseaseFrequency,
  });

  final int totalPlants, totalScans, healthyPlants, plantsWithActiveDiagnoses, activeTreatments, completedTreatments;
  final List<Scan> recentScans;

  /// معدّل الصحة لكل يوم (الأقدم أول).
  final List<DayHealth> healthTrend;
  final List<({String diseaseName, int count})> diseaseFrequency;
}

/// كل الأرقام بتنحسب من الداتابيز وقت الطلب (stats_queries.json، نفس استعلامات الكمبيوتر).
class StatsRepository {
  StatsRepository(this._pd);

  final PlantDoctorDb _pd;

  String _q(String name) => _pd.spec.queries[name]!;

  int _count(String name) => _pd.db.select(_q(name)).first['n'] as int;

  List<DayHealth> _days(ResultSet rs) => [
        for (final r in rs) (day: r['day'] as String, avgHealth: (r['avg_health'] as num).toDouble(), scans: r['scans'] as int),
      ];

  DashboardStats dashboard({int recent = 10, int trendDays = 14, int diseases = 5}) => DashboardStats(
        totalPlants: _count('total_plants'),
        totalScans: _count('total_scans'),
        healthyPlants: _count('healthy_plants'),
        plantsWithActiveDiagnoses: _count('plants_with_active_diagnoses'),
        activeTreatments: _count('active_treatments'),
        completedTreatments: _count('completed_treatments'),
        recentScans: [
          for (final r in _pd.db.select(_q('recent_scans'), [recent])) _pd.scans.get(r['scan_id'] as String)!,
        ],
        healthTrend: _days(_pd.db.select(_q('health_trend'), [trendDays])).reversed.toList(),
        diseaseFrequency: [
          for (final r in _pd.db.select(_q('disease_frequency'), [diseases]))
            (diseaseName: r['disease_name'] as String, count: r['n'] as int),
        ],
      );

  /// صحة نبتة وحدة مع الوقت (الأقدم أول).
  List<DayHealth> plantTrend(String plantId) => _days(_pd.db.select(_q('plant_health_trend'), [plantId]));
}

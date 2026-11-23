// دمج نسخة تانية من الداتابيز (مثلاً من الكمبيوتر) بهالنسخة. ما في سيرفر: الملفات لازم توصل
// بإيدك (نسخ، مجلد متزامن...). القواعد نفسها بالكمبيوتر (plant_data/sync.py):
//  - السجل بنفس الـ UUID: الأحدث updated_at بيربح؛ إذا متساويين بتضل النسخة المحلية.
//  - سجل انمسح بالنسخة التانية (deleted_records) بعد آخر تعديل إله هون: بينمسح هون كمان.
//  - سجل انمسح هون بعد آخر تعديل إله هناك: ما بيرجع.
//  - سجل ما بينحط لأنو أبوه مش موجود (مثلاً النبتة انمسحت هون) بينعدّ بـ skipped وما بيوقف الدمج.
//  - الفحوصات اللي مستنية "تراجع" ما بتنقل.
//  - الصور بتنسخ إذا مش موجودة هون؛ إذا مش موجودة هناك كمان السجل بينحفظ والشاشة بتعرض أيقونة.

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'database.dart';

typedef MergeReport = ({int inserted, int updated, int deleted, int skipped, int imagesCopied});

const _imageColumns = ['image_path', 'thermal_image_path'];

MergeReport mergeFrom(PlantDoctorDb pd, String otherDir) {
  final other = sqlite3.open('$otherDir/${PlantDoctorDb.fileName}', mode: OpenMode.readOnly);
  var inserted = 0, updated = 0, deleted = 0, skipped = 0, images = 0;
  try {
    final otherVersion = other.userVersion;
    if (otherVersion > pd.db.userVersion) {
      throw StateError('The other database (v$otherVersion) is newer than this app (v${pd.db.userVersion}).');
    }
    pd.transaction(() {
      for (final table in pd.spec.syncTables) {
        final key = pd.entity(table).key.single;
        final cols = pd.entity(table).fields.keys.toList();
        final where = table == 'scans' ? 'WHERE deleted_at IS NULL' : '';
        for (final r in other.select('SELECT ${cols.join(', ')} FROM $table $where')) {
          final row = {for (final c in cols) c: r[c]};
          final id = row[key]! as String;
          final local = pd.db.select('SELECT updated_at FROM $table WHERE $key = ?', [id]);
          final theirs = row['updated_at']! as String;
          try {
            if (local.isEmpty) {
              final tomb = pd.db.select('SELECT deleted_at FROM deleted_records WHERE table_name = ? AND record_id = ?', [table, id]);
              if (tomb.isNotEmpty && (tomb.first['deleted_at'] as String).compareTo(theirs) >= 0) continue;
              images += _copyImages(pd, otherDir, row);
              pd.db.execute('SAVEPOINT row');
              try {
                pd.insertRow(table, row);
                if (table == 'scans') _copyPredictions(pd, other, id);
                pd.db.execute('RELEASE row');
              } catch (_) {
                pd.db.execute('ROLLBACK TO row');
                pd.db.execute('RELEASE row');
                rethrow;
              }
              inserted++;
            } else if (theirs.compareTo(local.first['updated_at']! as String) > 0) {
              final old = pd.rowById(table, id)!;
              images += _copyImages(pd, otherDir, row);
              pd.db.execute('SAVEPOINT row');
              try {
                if (table == 'scans') row['deleted_at'] = old['deleted_at']; // "تراجع" محلي بيضل
                pd.updateRow(table, row);
                if (table == 'scans') _copyPredictions(pd, other, id);
                pd.db.execute('RELEASE row');
              } catch (_) {
                pd.db.execute('ROLLBACK TO row');
                pd.db.execute('RELEASE row');
                rethrow;
              }
              pd.images.deleteUnreferenced([for (final c in _imageColumns) old[c] as String?]);
              updated++;
            }
          } on SqliteException {
            skipped++; // مثلاً أبوه انمسح هون
          } on ValidationException {
            skipped++;
          }
        }
      }
      // المسح من النسخة التانية (الأولاد قبل الأهل ما بيفرق: CASCADE)
      for (final t in other.select('SELECT table_name, record_id, deleted_at FROM deleted_records')) {
        final table = t['table_name'] as String;
        if (!pd.spec.syncTables.contains(table)) continue;
        final key = pd.entity(table).key.single;
        final local = pd.db.select('SELECT updated_at FROM $table WHERE $key = ?', [t['record_id']]);
        if (local.isEmpty || (local.first['updated_at'] as String).compareTo(t['deleted_at'] as String) > 0) continue;
        final id = t['record_id'] as String;
        switch (table) {
          case 'plants':
            pd.plants.delete(id);
          case 'scans':
            pd.scans.delete(id);
          case 'plant_progress':
            pd.progress.delete(id);
          default:
            pd.db.execute('DELETE FROM $table WHERE $key = ?', [id]);
        }
        deleted++;
      }
    });
  } finally {
    other.close();
  }
  return (inserted: inserted, updated: updated, deleted: deleted, skipped: skipped, imagesCopied: images);
}

void _copyPredictions(PlantDoctorDb pd, Database other, String scanId) {
  pd.db.execute('DELETE FROM scan_predictions WHERE scan_id = ?', [scanId]);
  for (final p in other.select('SELECT scan_id, rank, class_id, probability FROM scan_predictions WHERE scan_id = ?', [scanId])) {
    pd.insertRow('scan_predictions', Map.of(p));
  }
}

int _copyImages(PlantDoctorDb pd, String otherDir, Map<String, Object?> row) {
  var n = 0;
  for (final c in _imageColumns) {
    final rel = row[c] as String?;
    if (rel == null || rel.contains('..')) continue;
    final dst = pd.images.file(rel);
    final src = File('$otherDir/$rel');
    if (!dst.existsSync() && src.existsSync()) {
      src.copySync(dst.path);
      n++;
    }
  }
  return n;
}

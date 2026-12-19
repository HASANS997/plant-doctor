// المزامنة السحابية (Supabase) بين الموبايل والكمبيوتر. نفس الخطوات والقواعد بالكمبيوتر
// (plant_data/cloud_sync.py):
//
//  1. سحب: كل اللي تغيّر بالسحابة من آخر مرة (server_updated_at)، بترتيب الأب قبل الابن.
//  2. رفع: طابور sync_queue (التغييرات المحلية، حتى اللي صارت بدون إنترنت)، والصور قبل السجل.
//  3. تنزيل الصور الناقصة اللي بتستعملها السجلات.
//
// * التعديل الأحدث (updated_at) بيربح؛ النسخة اللي خسرت بتنحفظ بـ sync_conflicts.
// * المسح نهائي ودايماً بيربح (tombstoned_at بالسحابة)، فالسجل الممسوح ما بيرجع.
// * فحص مستني "تراجع" (deleted_at) ما بينرفع ولا بتنرفع صورته.
// * التغييرات اللي جاية من السحابة ما بترجع للطابور (meta.sync_applying).

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'cloud.dart';
import 'database.dart';

const _contentTypes = {'.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.webp': 'image/webp'};

/// 5 ثواني، 10، 20... لحد 10 دقايق.
Duration syncBackoff(int attempts) => Duration(seconds: math.min(600, 5 * (1 << math.max(0, attempts - 1).clamp(0, 20))));

class SyncReport {
  int pulled = 0, pushed = 0, conflicts = 0, failed = 0, deferred = 0, imagesDownloaded = 0;

  @override
  String toString() => 'pulled $pulled, pushed $pushed, conflicts $conflicts, failed $failed, '
      'deferred $deferred, images $imagesDownloaded';
}

class CloudSync {
  CloudSync(this.pd, this.client)
      : bucket = pd.spec.cloud['bucket'] as String? ?? 'plant-images',
        overlap = Duration(seconds: (pd.spec.cloud['pull_overlap_seconds'] as num?)?.toInt() ?? 15),
        page = (pd.spec.cloud['page_size'] as num?)?.toInt() ?? 500,
        localOnly = {
          for (final e in ((pd.spec.cloud['local_only_fields'] as Map?) ?? const {}).entries)
            e.key as String: (e.value as List).cast<String>().toSet(),
        };

  final PlantDoctorDb pd;
  final SupabaseClient client;
  final String bucket;
  final Duration overlap;
  final int page;
  final Map<String, Set<String>> localOnly;

  List<String> get tables => pd.spec.syncTables;
  Database get db => pd.db;

  // ---------------------------------------------------------------- مساعدات
  String? meta(String key) {
    final r = db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  void setMeta(String key, String? value) => value == null
      ? db.execute('DELETE FROM meta WHERE key = ?', [key])
      : db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [key, value]);

  List<Map<String, Object?>> rows(String sql, [List<Object?> args = const []]) =>
      [for (final r in db.select(sql, args)) Map.of(r)];

  String keyOf(String table) => pd.entity(table).key.single;

  List<String> imageFields(String table) =>
      [for (final f in pd.entity(table).fields.values) if (f.type == 'path') f.name];

  static String norm(Object? t) => ts(DateTime.parse(t as String));

  static bool sameTime(Object? a, Object? b) =>
      a != null && b != null && DateTime.parse(a as String).isAtSameMomentAs(DateTime.parse(b as String));

  Map<String, dynamic> toCloud(String table, Map<String, Object?> row) {
    final out = <String, dynamic>{};
    for (final f in pd.entity(table).fields.values) {
      if (localOnly[table]?.contains(f.name) ?? false) continue;
      final v = row[f.name];
      out[f.name] = f.type == 'bool' && v != null ? v == 1 : v;
    }
    if (table == 'scans') {
      out['predictions'] = [
        for (final r in db.select(
            'SELECT class_id, probability FROM scan_predictions WHERE scan_id = ? ORDER BY rank', [row['scan_id']]))
          [r['class_id'], r['probability']],
      ];
    }
    out['tombstoned_at'] = null;
    return out;
  }

  /// صف السحابة → صف محلي (نفس صيغة الوقت والـ 0/1).
  Map<String, Object?> fromCloud(String table, Map<String, dynamic> c) {
    final out = <String, Object?>{};
    for (final f in pd.entity(table).fields.values) {
      if ((localOnly[table]?.contains(f.name) ?? false) || !c.containsKey(f.name)) continue;
      var v = c[f.name] as Object?;
      if (v != null) {
        v = switch (f.type) {
          'timestamp' => norm(v),
          'bool' => v == true ? 1 : 0,
          'real' => (v as num).toDouble(),
          'int' => (v as num).toInt(),
          _ => v,
        };
      }
      out[f.name] = v;
    }
    return out;
  }

  bool sameContent(String table, Map<String, Object?> local, Map<String, dynamic> c) {
    final mine = toCloud(table, local);
    final a = fromCloud(table, mine), b = fromCloud(table, c);
    if (jsonEncode(a) != jsonEncode({for (final k in a.keys) k: b[k]}) || a.length != b.length) return false;
    if (table == 'scans') {
      final theirs = [
        for (final p in (c['predictions'] as List? ?? const [])) [(p as List)[0], (p[1] as num).toDouble()],
      ];
      return jsonEncode(mine['predictions']) == jsonEncode(theirs);
    }
    return true;
  }

  void conflict(String table, String id, String kept, {Map<String, Object?>? local, Map<String, dynamic>? remote}) =>
      db.execute('INSERT INTO sync_conflicts VALUES (?, ?, ?, ?, ?, ?, ?)', [
        newId(), table, id, kept,
        local == null ? null : jsonEncode(local),
        remote == null ? null : jsonEncode(remote),
        ts(DateTime.now()),
      ]);

  void record(String table, String id, Map<String, dynamic> c) => db.execute(
      'INSERT OR REPLACE INTO sync_records VALUES (?, ?, ?, ?)', [table, id, (c['version'] as num).toInt(), norm(c['updated_at'])]);

  void dequeue(String table, String id, [String? queuedAt]) => queuedAt == null
      ? db.execute('DELETE FROM sync_queue WHERE table_name = ? AND record_id = ?', [table, id])
      // بس إذا ما تغيّر شي من وقت ما قريناه (تعديل جديد بنص الرفع → بيضل بالطابور)
      : db.execute('DELETE FROM sync_queue WHERE table_name = ? AND record_id = ? AND queued_at = ?', [table, id, queuedAt]);

  void retry(Map<String, Object?> item, Object err) {
    final n = (item['attempts'] as int) + 1;
    final msg = '$err';
    db.execute(
        'UPDATE sync_queue SET attempts = ?, next_attempt_at = ?, last_error = ? '
        'WHERE table_name = ? AND record_id = ? AND queued_at = ?',
        [n, ts(DateTime.now().add(syncBackoff(n))), msg.substring(0, math.min(300, msg.length)),
         item['table_name'], item['record_id'], item['queued_at']]);
  }

  /// جوا transaction: التغييرات على هالسجل جاية من السحابة، فما بترجع للطابور.
  T applying<T>(String id, T Function() body) => pd.transaction(() {
        setMeta('sync_applying', id);
        try {
          return body();
        } finally {
          setMeta('sync_applying', null);
        }
      });

  void applyUpsert(String table, Map<String, dynamic> c) {
    final row = fromCloud(table, c);
    final key = keyOf(table);
    final cols = row.keys.toList();
    applying(row[key] as String, () {
      db.execute(
          'INSERT INTO $table (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
          'ON CONFLICT($key) DO UPDATE SET ${cols.where((x) => x != key).map((x) => '$x = excluded.$x').join(', ')}',
          [for (final x in cols) row[x]]);
      if (table == 'scans') {
        db.execute('DELETE FROM scan_predictions WHERE scan_id = ?', [row[key]]);
        var i = 1;
        for (final p in (c['predictions'] as List? ?? const [])) {
          db.execute('INSERT INTO scan_predictions VALUES (?, ?, ?, ?)', [row[key], i++, (p as List)[0], (p[1] as num).toDouble()]);
        }
      }
      for (final f in imageFields(table)) {
        if (row[f] != null) db.execute('INSERT OR IGNORE INTO sync_images (path) VALUES (?)', [row[f]]);
      }
    });
  }

  /// مسح جاي من السحابة. الأولاد (CASCADE) بينمسحوا كمان وبينرفع مسحهم، والصور اللي ما عاد إلها لزوم بتنمسح.
  void applyDelete(String table, String id) {
    final gone = applying(id, () {
      final before = pd.images.referencedPaths();
      db.execute('DELETE FROM $table WHERE ${keyOf(table)} = ?', [id]);
      return before.difference(pd.images.referencedPaths());
    });
    pd.images.deleteUnreferenced(gone);
  }

  // ---------------------------------------------------------------- مسح وتعديل على نفس السجل: الأحدث بيربح
  /// هل أبو السجل (CASCADE) رجع بعد ما انمسح بهالوقت بالذات؟ يعني هالسجل انمسح معه، ولازم يرجع معه.
  bool parentKept(String table, Map<String, dynamic> row, String dead) => pd.entity(table).fields.values.any((f) =>
      f.references != null && f.onDelete == 'cascade' && row[f.name] != null &&
      meta('sync_kept:${f.references}:${row[f.name]}') == dead);

  static bool after(Object? a, Object? b) => DateTime.parse(a as String).isAfter(DateTime.parse(b as String));

  /// انمسح هون، بس بالسحابة تعديل أحدث من المسح (أو أبوه رجع): منرجّعه هون بدل ما نمسحه هونيك.
  void undelete(String table, Map<String, dynamic> c, String dead, SyncReport report) {
    final id = c[keyOf(table)] as String;
    if (after(c['updated_at'], dead)) {
      conflict(table, id, 'remote', local: {keyOf(table): id, 'deleted_at': dead}, remote: c);
      report.conflicts++;
    }
    dequeue(table, id);
    try {
      applyUpsert(table, c);
    } on SqliteException catch (e) {
      parentMissing(table, c, e, report); // أبوه ممسوح: بينمسح معه (بوقت جديد)
      return;
    }
    setMeta('sync_kept:$table:$id', dead);
    record(table, id, c);
  }

  // ---------------------------------------------------------------- الحساب
  /// أول مزامنة بحساب (أو حساب تاني): كل البيانات المحلية بتنرفع لهالحساب.
  void checkAccount() {
    final uid = client.userId;
    if (meta('sync_user') == uid) return;
    pd.transaction(() {
      db.execute('DELETE FROM sync_records');
      db.execute('DELETE FROM sync_deferred');
      db.execute('UPDATE sync_images SET uploaded_sha256 = NULL, remote_sha256 = NULL');
      db.execute("DELETE FROM meta WHERE key LIKE 'sync_cursor:%'");
      for (final t in tables) {
        db.execute("INSERT OR IGNORE INTO sync_queue (table_name, record_id, op, queued_at) "
            "SELECT ?, ${keyOf(t)}, 'upsert', ? FROM $t", [t, ts(DateTime.now())]);
      }
      setMeta('sync_user', uid);
    });
  }

  // ---------------------------------------------------------------- الصور
  String objectName(String rel, String sha) {
    final dot = rel.lastIndexOf('.');
    final ext = dot < 0 ? '.jpg' : rel.substring(dot).toLowerCase();
    return '${client.userId}/$sha$ext';
  }

  /// بيرفع الصورة (إذا مش مرفوعة) وبيسجّل مكانها بجدول images. صورة ناقصة محلياً: ما منوقف السجل.
  Future<bool> ensureUploaded(String rel) async {
    final f = pd.images.file(rel);
    if (!f.existsSync()) return false;
    final bytes = f.readAsBytesSync();
    final sha = sha256.convert(bytes).toString();
    final r = rows('SELECT uploaded_sha256 FROM sync_images WHERE path = ?', [rel]);
    if (r.isNotEmpty && r.first['uploaded_sha256'] == sha) return false;
    final dot = rel.lastIndexOf('.');
    final ctype = _contentTypes[dot < 0 ? '' : rel.substring(dot).toLowerCase()] ?? 'image/jpeg';
    final name = objectName(rel, sha);
    await client.upload(bucket, name, bytes, ctype);
    final got = await client.upsert('images', [
      {'path': rel, 'sha256': sha, 'size_bytes': bytes.length, 'content_type': ctype, 'storage_path': name,
       'updated_at': ts(DateTime.now()), 'tombstoned_at': null},
    ], 'user_id,path');
    final remote = got.isEmpty ? sha : got.first['sha256'] as String;
    db.execute(
        'INSERT INTO sync_images (path, sha256, size_bytes, uploaded_sha256, remote_sha256) VALUES (?, ?, ?, ?, ?) '
        'ON CONFLICT(path) DO UPDATE SET sha256 = excluded.sha256, size_bytes = excluded.size_bytes, '
        'uploaded_sha256 = excluded.uploaded_sha256, remote_sha256 = excluded.remote_sha256, attempts = 0, '
        'next_attempt_at = NULL, last_error = NULL',
        [rel, sha, bytes.length, sha, remote]);
    return true;
  }

  /// الصور اللي بتستعملها سجلات ونازلة من السحابة بس مش موجودة هون.
  Future<int> downloadMissing() async {
    final refs = pd.images.referencedPaths();
    var n = 0;
    for (final r in rows('SELECT * FROM sync_images WHERE remote_sha256 IS NOT NULL '
        'AND (next_attempt_at IS NULL OR next_attempt_at <= ?)', [ts(DateTime.now())])) {
      final rel = r['path'] as String;
      if (!refs.contains(rel) || pd.images.file(rel).existsSync()) continue;
      try {
        final data = await client.download(bucket, objectName(rel, r['remote_sha256'] as String));
        if (sha256.convert(data).toString() != r['remote_sha256']) {
          throw CloudException('downloaded image does not match its hash');
        }
        pd.images.save(data, rel.substring(rel.indexOf('/') + 1));
        db.execute(
            'UPDATE sync_images SET sha256 = remote_sha256, uploaded_sha256 = remote_sha256, size_bytes = ?, '
            'attempts = 0, next_attempt_at = NULL, last_error = NULL WHERE path = ?',
            [data.length, rel]);
        n++;
      } on OfflineException {
        rethrow;
      } catch (e) {
        final k = (r['attempts'] as int) + 1;
        db.execute('UPDATE sync_images SET attempts = ?, next_attempt_at = ?, last_error = ? WHERE path = ?',
            [k, ts(DateTime.now().add(syncBackoff(k))), '$e', rel]);
      }
    }
    return n;
  }

  // ---------------------------------------------------------------- سحب
  Future<void> pull(SyncReport report) async {
    for (final table in [...tables, 'images']) {
      final cursor = meta('sync_cursor:$table');
      final since = cursor == null ? '1970-01-01T00:00:00.000Z' : ts(DateTime.parse(cursor).subtract(overlap));
      final key = table == 'images' ? 'path' : keyOf(table);
      var offset = 0;
      var newest = cursor;
      while (true) {
        final got = await client.select(table, {
          'server_updated_at': 'gte.$since',
          'order': 'server_updated_at.asc,$key.asc',
          'limit': '$page',
          'offset': '$offset',
        });
        for (final c in got) {
          if (table == 'images') {
            applyImageRow(c);
          } else {
            applyRemote(table, c, report);
          }
          final t = norm(c['server_updated_at']);
          if (newest == null || DateTime.parse(t).isAfter(DateTime.parse(newest))) newest = t;
        }
        if (got.length < page) break;
        offset += page;
      }
      if (newest != null) setMeta('sync_cursor:$table', newest);
    }
    retryDeferred(report);
  }

  void applyImageRow(Map<String, dynamic> c) {
    if (c['tombstoned_at'] != null) return;
    db.execute(
        'INSERT INTO sync_images (path, remote_sha256) VALUES (?, ?) '
        'ON CONFLICT(path) DO UPDATE SET remote_sha256 = excluded.remote_sha256',
        [c['path'], c['sha256']]);
  }

  void applyRemote(String table, Map<String, dynamic> c, SyncReport report) {
    final key = keyOf(table);
    final id = c[key] as String;
    final known = rows('SELECT version FROM sync_records WHERE table_name = ? AND record_id = ?', [table, id]);
    if (known.isNotEmpty && (known.first['version'] as int) >= (c['version'] as num).toInt()) return;
    final items = rows('SELECT * FROM sync_queue WHERE table_name = ? AND record_id = ?', [table, id]);
    final item = items.isEmpty ? null : items.first;
    final local = pd.rowById(table, id);
    if (c['tombstoned_at'] != null) {
      final dead = norm(c['tombstoned_at']);
      if (local != null) {
        final newer = item != null && item['op'] == 'upsert' && after(local['updated_at'], dead);
        if (newer || parentKept(table, local, dead)) {
          // تعديلنا أحدث من المسح: بيضل، وبيرجّع السجل بالرفع
          if (newer) {
            conflict(table, id, 'local', local: local, remote: c);
            report.conflicts++;
          } else {
            final least = DateTime.parse(dead).add(const Duration(milliseconds: 1)), t = DateTime.now();
            db.execute('UPDATE $table SET updated_at = ? WHERE $key = ?', [ts(t.isAfter(least) ? t : least), id]);
          }
          setMeta('sync_kept:$table:$id', dead);
          record(table, id, c);
          report.pulled++;
          return;
        }
      }
      if (local != null && item != null && item['op'] == 'upsert' && !sameContent(table, local, c)) {
        conflict(table, id, 'remote', local: local, remote: c); // تعديلنا خسر قدّام المسح
        report.conflicts++;
      }
      if (local != null) applyDelete(table, id);
      dequeue(table, id);
      record(table, id, c);
      report.pulled++;
      return;
    }
    if (item != null) {
      if (item['op'] == 'delete') {
        if (after(c['updated_at'], item['queued_at'])) {
          undelete(table, c, item['queued_at'] as String, report); // التعديل هونيك أحدث من مسحنا
          report.pulled++;
          return;
        }
        // مسحنا أحدث: بيربح وبينرفع بعد شوي
        conflict(table, id, 'local', remote: c);
        report.conflicts++;
        record(table, id, c);
        return;
      }
      if (local != null && !DateTime.parse(local['updated_at'] as String).isBefore(DateTime.parse(c['updated_at'] as String))) {
        if (!sameContent(table, local, c)) {
          conflict(table, id, 'local', local: local, remote: c);
          report.conflicts++;
        }
        record(table, id, c); // تعديلنا أحدث: بيضل بالطابور وبيربح بالرفع
        return;
      }
      if (local != null && !sameContent(table, local, c)) {
        conflict(table, id, 'remote', local: local, remote: c);
        report.conflicts++;
      }
    }
    try {
      applyUpsert(table, c);
    } on SqliteException catch (e) {
      parentMissing(table, c, e, report);
      return;
    }
    dequeue(table, id);
    record(table, id, c);
    db.execute('DELETE FROM sync_deferred WHERE table_name = ? AND record_id = ?', [table, id]);
    report.pulled++;
  }

  /// الأب مش هون: إذا انمسح هون، هالسجل لازم ينمسح كمان (بالسحابة)؛ وإلا منستناه (sync_deferred).
  void parentMissing(String table, Map<String, dynamic> c, Object err, SyncReport report) {
    final id = c[keyOf(table)] as String;
    for (final f in pd.entity(table).fields.values) {
      final parent = f.references;
      final pid = c[f.name] as String?;
      if (parent == null || pid == null || pd.rowById(parent, pid) != null) continue;
      final gone = rows('SELECT 1 FROM deleted_records WHERE table_name = ? AND record_id = ?', [parent, pid]).isNotEmpty;
      if (gone && f.onDelete == 'cascade') {
        record(table, id, c);
        db.execute("INSERT OR REPLACE INTO sync_queue (table_name, record_id, op, queued_at) VALUES (?, ?, 'delete', ?)",
            [table, id, ts(DateTime.now())]);
        return;
      }
      if (gone) {
        final c2 = {...c, f.name: null};
        try {
          applyUpsert(table, c2);
          record(table, id, c2);
          db.execute("INSERT OR REPLACE INTO sync_queue (table_name, record_id, op, queued_at) VALUES (?, ?, 'upsert', ?)",
              [table, id, ts(DateTime.now())]);
          return;
        } on SqliteException {
          continue;
        }
      }
    }
    db.execute('INSERT OR REPLACE INTO sync_deferred VALUES (?, ?, ?, ?)', [table, id, jsonEncode(c), ts(DateTime.now())]);
    report.deferred++;
  }

  void retryDeferred(SyncReport report) {
    for (var round = 0; round < 3; round++) {
      final waiting = rows('SELECT * FROM sync_deferred ORDER BY received_at');
      if (waiting.isEmpty) return;
      waiting.sort((a, b) => tables.indexOf(a['table_name'] as String).compareTo(tables.indexOf(b['table_name'] as String)));
      for (final r in waiting) {
        db.execute('DELETE FROM sync_deferred WHERE table_name = ? AND record_id = ?', [r['table_name'], r['record_id']]);
        db.execute('DELETE FROM sync_records WHERE table_name = ? AND record_id = ?', [r['table_name'], r['record_id']]);
        applyRemote(r['table_name'] as String, jsonDecode(r['row'] as String) as Map<String, dynamic>, report);
      }
      if (rows('SELECT 1 FROM sync_deferred').length >= waiting.length) return;
    }
  }

  // ---------------------------------------------------------------- رفع
  Future<void> push(SyncReport report) async {
    final items = rows('SELECT * FROM sync_queue WHERE next_attempt_at IS NULL OR next_attempt_at <= ?', [ts(DateTime.now())]);
    for (final table in tables) {
      final mine = items.where((i) => i['table_name'] == table).toList();
      final batch = <(Map<String, Object?>, Map<String, Object?>, Map<String, dynamic>)>[];
      for (final item in mine.where((i) => i['op'] == 'upsert')) {
        final local = pd.rowById(table, item['record_id'] as String);
        if (local == null) continue; // انمسح بعد ما قرينا الطابور: المسح بيجي بالدورة الجاية
        if (table == 'scans' && local['deleted_at'] != null) continue; // مستني "تراجع"
        try {
          for (final f in imageFields(table)) {
            if (local[f] != null) await ensureUploaded(local[f] as String);
          }
        } on OfflineException {
          rethrow;
        } on AuthRequiredException {
          rethrow;
        } catch (e) {
          retry(item, e);
          report.failed++;
          continue;
        }
        batch.add((item, local, toCloud(table, local)));
      }
      for (var i = 0; i < batch.length; i += 100) {
        await pushRows(table, batch.sublist(i, math.min(batch.length, i + 100)), report);
      }
      for (final item in mine.where((i) => i['op'] == 'delete')) {
        await pushDelete(table, item, report);
      }
    }
  }

  Future<void> pushRows(
      String table, List<(Map<String, Object?>, Map<String, Object?>, Map<String, dynamic>)> batch, SyncReport report) async {
    final key = keyOf(table);
    List<Map<String, dynamic>> got;
    try {
      got = await client.upsert(table, [for (final b in batch) b.$3], key);
    } on OfflineException {
      rethrow;
    } on AuthRequiredException {
      rethrow;
    } on CloudException catch (e) {
      if (batch.length > 1 && !e.retryable) {
        for (final one in batch) {
          await pushRows(table, [one], report); // سجل واحد خربان ما لازم يوقف الباقي
        }
        return;
      }
      for (final b in batch) {
        retry(b.$1, e);
        report.failed++;
      }
      return;
    }
    final byId = {for (final r in got) r[key] as String: r};
    for (final (item, local, sent) in batch) {
      final id = item['record_id'] as String;
      final c = byId[id];
      if (c == null) {
        retry(item, 'not saved');
        report.failed++;
        continue;
      }
      if (c['tombstoned_at'] != null) {
        // انمسح بجهاز تاني بعد تعديلنا: المسح بيربح، وتعديلنا بينحفظ بالتعارضات
        conflict(table, id, 'remote', local: local, remote: c);
        report.conflicts++;
        applyDelete(table, id);
        dequeue(table, id);
      } else if (sameTime(c['updated_at'], sent['updated_at'])) {
        dequeue(table, id, item['queued_at'] as String);
      } else {
        // بالسحابة نسخة أحدث: هي بتربح، ونسختنا بتنحفظ
        conflict(table, id, 'remote', local: local, remote: c);
        report.conflicts++;
        dequeue(table, id);
        applyUpsert(table, c);
      }
      record(table, id, c);
      report.pushed++;
    }
  }

  Future<void> pushDelete(String table, Map<String, Object?> item, SyncReport report) async {
    final id = item['record_id'] as String;
    final key = keyOf(table);
    try {
      final known = rows('SELECT 1 FROM sync_records WHERE table_name = ? AND record_id = ?', [table, id]).isNotEmpty;
      final current = await client.select(table, {key: 'eq.$id'});
      if (!known && current.isEmpty) {
        dequeue(table, id, item['queued_at'] as String); // ما وصل للسحابة أبداً
        return;
      }
      final when = item['queued_at'] as String; // وقت المسح نفسه (نفس deleted_records)، مش وقت الرفع
      if (current.isNotEmpty && current.first['tombstoned_at'] == null &&
          (after(current.first['updated_at'], when) || parentKept(table, current.first, when))) {
        undelete(table, current.first, when, report); // مسح قديم ما بيمحي تعديل أحدث منه
        return;
      }
      final got = await client.patch(table, {key: 'eq.$id'}, {'tombstoned_at': when, 'updated_at': when});
      if (got.isNotEmpty && got.first['tombstoned_at'] == null) {
        undelete(table, got.first, when, report); // وصل تعديل أحدث بين السؤال والمسح، والسيرفر رفض المسح
        return;
      }
      if (got.isNotEmpty) record(table, id, got.first);
      dequeue(table, id, item['queued_at'] as String);
      report.pushed++;
    } on OfflineException {
      rethrow;
    } on AuthRequiredException {
      rethrow;
    } on CloudException catch (e) {
      retry(item, e);
      report.failed++;
    }
  }

  // ---------------------------------------------------------------- كل شي
  Future<SyncReport> syncOnce() async {
    await client.ensureFresh();
    checkAccount();
    final report = SyncReport();
    await pull(report);
    await push(report);
    report.imagesDownloaded = await downloadMissing();
    return report;
  }

  /// التغييرات اللي لسا ما انرفعت (بدون الفحوصات المستنية "تراجع").
  int pending() => db.select("SELECT COUNT(*) n FROM sync_queue q WHERE NOT (q.table_name = 'scans' AND q.op = 'upsert' "
      'AND EXISTS (SELECT 1 FROM scans s WHERE s.scan_id = q.record_id AND s.deleted_at IS NOT NULL))').first['n'] as int;
}

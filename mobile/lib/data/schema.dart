// تعريف الكيانات (entities.json)، التحقق من الصفوف قبل الكتابة، وتشغيل الـ migrations.
// نفس الملفات ونفس القواعد بالكمبيوتر (plant_data/schema.py).

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

class FieldSpec {
  FieldSpec(this.name, Map<String, dynamic> j)
      : type = j['type'] as String,
        required = j['required'] as bool? ?? false,
        enumValues = (j['enum'] as List?)?.cast<String>(),
        min = (j['min'] as num?)?.toDouble(),
        max = (j['max'] as num?)?.toDouble(),
        minLength = j['min_length'] as int?,
        maxLength = j['max_length'] as int?,
        pattern = j['pattern'] == null ? null : RegExp(j['pattern'] as String),
        references = j['references'] as String?,
        onDelete = j['on_delete'] as String?,
        notBefore = j['not_before'] as String?;

  final String name, type;
  final bool required;
  final List<String>? enumValues;
  final double? min, max;
  final int? minLength, maxLength;
  final RegExp? pattern;
  final String? references, onDelete, notBefore;
}

class EntitySpec {
  EntitySpec(this.table, Map<String, dynamic> j)
      : key = j['key'] is List ? (j['key'] as List).cast<String>() : [j['key'] as String],
        fields = {
          for (final e in (j['fields'] as Map<String, dynamic>).entries)
            e.key: FieldSpec(e.key, e.value as Map<String, dynamic>),
        };

  final String table;
  final List<String> key;
  final Map<String, FieldSpec> fields;
}

class SchemaSpec {
  SchemaSpec._(this.version, this.undoSeconds, this.entities, this.syncTables, this.queries, this.cloud);

  factory SchemaSpec.parse(String entitiesJson, String queriesJson) {
    final j = jsonDecode(entitiesJson) as Map<String, dynamic>;
    final q = jsonDecode(queriesJson) as Map<String, dynamic>;
    return SchemaSpec._(
      j['schema_version'] as int,
      j['undo_seconds'] as int,
      {
        for (final e in (j['entities'] as Map<String, dynamic>).entries)
          e.key: EntitySpec(e.key, e.value as Map<String, dynamic>),
      },
      (j['sync_tables'] as List).cast<String>(),
      {
        for (final e in q.entries)
          if (!e.key.startsWith('_')) e.key: e.value as String,
      },
      (j['cloud'] as Map<String, dynamic>?) ?? const {},
    );
  }

  final int version;
  final int undoSeconds;
  final Map<String, EntitySpec> entities;
  final List<String> syncTables;

  /// استعلامات الإحصائيات (stats_queries.json).
  final Map<String, String> queries;

  /// إعدادات المزامنة السحابية (cloud بـ entities.json، بيستعملها cloud_sync.dart).
  final Map<String, dynamic> cloud;
}

/// صف ما بيمشي مع entities.json (الرسالة بالإنجليزي، للسجلات والاختبارات).
class ValidationException implements Exception {
  ValidationException(this.table, this.errors);

  final String table;
  final List<String> errors;

  @override
  String toString() => 'Invalid $table: ${errors.join('; ')}';
}

final _uuidRe = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
final _tsRe = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$');

/// الأخطاء بالصف (فاضية إذا كله تمام).
List<String> validateRow(EntitySpec spec, Map<String, Object?> row) {
  final errors = <String>[];
  for (final name in row.keys) {
    if (!spec.fields.containsKey(name)) errors.add('unknown field $name');
  }
  for (final f in spec.fields.values) {
    final v = row[f.name];
    if (v == null) {
      if (f.required) errors.add('${f.name} is required');
      continue;
    }
    void bad(String why) => errors.add('${f.name} $why');
    switch (f.type) {
      case 'uuid':
        if (v is! String || !_uuidRe.hasMatch(v)) bad('must be a lowercase UUID');
      case 'timestamp':
        if (v is! String || !_tsRe.hasMatch(v) || DateTime.tryParse(v) == null) bad('must be a UTC timestamp');
      case 'path':
        if (v is! String || v.isEmpty || v.startsWith('/') || v.contains('\\') || v.contains('..')) {
          bad('must be a relative path with / separators');
        }
      case 'bool':
        if (v != 0 && v != 1) bad('must be 0 or 1');
      case 'int':
        if (v is! int) bad('must be an integer');
      case 'real':
        if (v is! num) bad('must be a number');
      case 'text':
        if (v is! String) bad('must be text');
    }
    if (v is String) {
      final len = f.type == 'text' ? v.trim().length : v.length;
      if (f.minLength != null && len < f.minLength!) bad('is too short');
      if (f.maxLength != null && v.length > f.maxLength!) bad('is too long (max ${f.maxLength})');
      if (f.enumValues != null && !f.enumValues!.contains(v)) bad('must be one of ${f.enumValues!.join(', ')}');
      if (f.pattern != null && !f.pattern!.hasMatch(v)) bad('has an invalid format');
    }
    if (v is num) {
      if (f.min != null && v < f.min!) bad('must be >= ${f.min}');
      if (f.max != null && v > f.max!) bad('must be <= ${f.max}');
    }
    if (f.notBefore != null && v is String && row[f.notBefore] is String && v.compareTo(row[f.notBefore]! as String) < 0) {
      bad('must not be before ${f.notBefore}');
    }
  }
  return errors;
}

void checkRow(EntitySpec spec, Map<String, Object?> row) {
  final errors = validateRow(spec, row);
  if (errors.isNotEmpty) throw ValidationException(spec.table, errors);
}

/// migration: (رقمها من اسم الملف، الـ SQL).
typedef Migration = ({int version, String sql});

int migrationVersion(String fileName) => int.parse(RegExp(r'(\d+)_').firstMatch(fileName.split('/').last)!.group(1)!);

/// بيشغّل الـ migrations اللي ما اشتغلت لسا، كل وحدة بـ transaction. بيرجّع النسخة الأخيرة.
/// إذا الداتابيز أحدث من التطبيق (انفتحت بنسخة أجدد) منرفض نكتب عليها.
int migrate(Database db, List<Migration> migrations) {
  final sorted = [...migrations]..sort((a, b) => a.version.compareTo(b.version));
  var current = db.userVersion;
  final latest = sorted.isEmpty ? 0 : sorted.last.version;
  if (current > latest) {
    throw StateError('Database schema v$current is newer than this app (v$latest). Update the app.');
  }
  for (final m in sorted) {
    if (m.version <= current) continue;
    db.execute('BEGIN');
    try {
      db.execute(m.sql);
      db.userVersion = m.version;
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    current = m.version;
  }
  return current;
}

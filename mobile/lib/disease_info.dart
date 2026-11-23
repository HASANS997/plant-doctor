// معلومات عن كل مرض: نوعه، أعراضه، ونصايح عامة (بالثلاث لغات).

import 'dart:convert';

import 'package:flutter/services.dart';

import 'classifier.dart';

class DiseaseInfo {
  const DiseaseInfo({required this.type, required this.symptoms, required this.tips});

  final String type; // fungus, oomycete, bacteria, virus, pest, healthy
  final Map<String, String> symptoms;
  final Map<String, List<String>> tips;

  String symptomsIn(String lang) => symptoms[lang] ?? symptoms['en'] ?? '';

  List<String> tipsIn(String lang) => tips[lang] ?? tips['en'] ?? const [];
}

class DiseaseInfoBook {
  DiseaseInfoBook._(this._types, this._diseases);

  final Map<String, Map<String, String>> _types;
  final Map<String, DiseaseInfo> _diseases;

  static const asset = 'assets/disease_info.json';

  static Future<DiseaseInfoBook> load() async {
    final json = jsonDecode(await rootBundle.loadString(asset)) as Map<String, dynamic>;
    final types = <String, Map<String, String>>{
      for (final e in (json['types'] as Map<String, dynamic>).entries)
        e.key: Map<String, String>.from(e.value as Map),
    };
    final diseases = <String, DiseaseInfo>{};
    for (final e in (json['diseases'] as Map<String, dynamic>).entries) {
      final m = e.value as Map<String, dynamic>;
      diseases[e.key] = DiseaseInfo(
        type: m['type'] as String,
        symptoms: Map<String, String>.from(m['symptoms'] as Map),
        tips: {
          for (final t in (m['tips'] as Map<String, dynamic>).entries)
            t.key: List<String>.from(t.value as List),
        },
      );
    }
    return DiseaseInfoBook._(types, diseases);
  }

  DiseaseInfo? forClass(PlantClass c) => _diseases[c.diseaseId];

  String typeName(String type, String lang) => _types[type]?[lang] ?? _types[type]?['en'] ?? type;
}

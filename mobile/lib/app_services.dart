// كل اللي بتحتاجه الشاشات بعد ما يجهز الموديل، بمكان واحد بدل ما ننقل كل شي لحاله.

import 'dart:typed_data';

import 'classifier.dart';
import 'data/database.dart';
import 'disease_info.dart';
import 'plant_names.dart';
import 'strings.dart';
import 'sync_service.dart';

class AppServices {
  AppServices({required this.classifier, required this.info, this.data, this.sync});

  final Classifier classifier;
  final DiseaseInfoBook info;

  /// النباتات، الفحوصات، العلاج، التقدّم والتذكيرات. null إذا ما قدرنا نفتحها (التطبيق بيشتغل عادي بدونها).
  final PlantDoctorDb? data;

  /// المزامنة السحابية (null إذا ما في داتابيز).
  final SyncService? sync;

  /// فحص تاني من شاشة تفاصيل فحص قديم: صورة = منحلّلها من جديد، null = الكاميرا.
  /// الشاشة الرئيسية بتعبّيها.
  Future<void> Function(Uint8List? bytes)? rescan;

  late final Map<String, PlantClass> classesById = {for (final c in classifier.classes) c.id: c};

  /// اسم نوع النبتة (مثلاً Tomato → بندورة).
  String plantName(String species, String lang) {
    for (final c in classifier.classes) {
      if (c.plantId == species) return c.plantName(lang);
    }
    return species.replaceAll('_', ' ');
  }

  /// اسم النبتة اللي سمّاها المستخدم، أو "أي نبتة".
  String plantLabel(String? plantId, String lang) {
    final p = plantId == null ? null : data?.plants.get(plantId);
    return p == null ? tr(lang, 'otherPlant') : PlantNames.title(p, lang);
  }
}

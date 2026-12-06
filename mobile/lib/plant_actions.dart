// أفعال بتنعمل من أكتر من شاشة: خطة علاج من فحص، إضافة للتقدّم، اختيار/تسمية نبتة،
// ونصوص الحالات. الكتابة نفسها بالـ repositories (data/database.dart).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'classifier.dart';
import 'data/database.dart';
import 'disease_info.dart';
import 'plant_names.dart';
import 'strings.dart';
import 'treatments.dart';

const scanStatusKey = {
  ScanStatus.healthy: 'statusHealthy',
  ScanStatus.active: 'scanActive',
  ScanStatus.treating: 'scanTreating',
  ScanStatus.resolved: 'scanResolved',
  ScanStatus.uncertain: 'scanUncertain',
};

const treatmentStatusKey = {
  TreatmentStatus.pending: 'tPending',
  TreatmentStatus.inProgress: 'tInProgress',
  TreatmentStatus.completed: 'tCompleted',
  TreatmentStatus.cancelled: 'tCancelled',
};

/// بيشغّل [body] وإذا صار خطأ بالداتابيز بيبيّن رسالة بدل ما يوقف الشاشة. بيرجّع null إذا فشل.
T? guardData<T>(BuildContext context, String lang, T Function() body) {
  try {
    return body();
  } catch (e) {
    debugPrint('Data error: $e');
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(lang, 'dataError'))));
    return null;
  }
}

/// متل [guardData] لكتابة ما بترجّع شي: true إذا زبطت.
bool runData(BuildContext context, String lang, void Function() body) => guardData(context, lang, () {
      body();
      return true;
    }) ??
    false;

/// في خطة علاج شغّالة لهالفحص؟
bool hasActiveTreatment(PlantDoctorDb data, Scan scan) => data.treatments.forScan(scan.id).any((t) => t.isActive);

/// خطة علاج من فحص مريض: الخطوات الطبيعية كمهام، والكيميائية بالوصف، و"افحص مرة تانية" بعد أسبوع.
Treatment? startTreatment(
  BuildContext context, {
  required PlantDoctorDb data,
  required Scan scan,
  required PlantClass cls,
  required DiseaseInfoBook? info,
  required String lang,
}) {
  final type = info?.forClass(cls)?.type ?? 'fungus';
  final chemical = treatmentSteps(type, 'chemical', lang);
  final t = guardData(
    context,
    lang,
    () => data.treatments.startFromScan(
      scan,
      name: tr(lang, 'treatmentOf').replaceAll('{d}', cls.label(lang)),
      steps: treatmentSteps(type, 'natural', lang),
      description: chemical.isEmpty
          ? null
          : '${tr(lang, 'chemical')}:\n${chemical.map((s) => '• $s').join('\n')}\n\n${tr(lang, 'chemicalNote')}',
      rescanTitle: tr(lang, 'rescanTask'),
    ),
  );
  if (t != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(lang, 'treatmentStarted'))));
  return t;
}

void addScanToProgress(BuildContext context, PlantDoctorDb data, Scan scan, String lang) {
  if (guardData(context, lang, () => data.progress.addFromScan(scan)) != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(lang, 'addedToProgress'))));
  }
}

/// نافذة الاسم والمكان والملاحظات. بترجع النبتة بعد الحفظ، أو null.
Future<Plant?> editPlantSheet(BuildContext context, {required PlantDoctorDb data, required Plant plant, required String lang}) {
  // الاسم اختياري: النبتة إلها رقم (تفاح #2)، والاسم بس للتمييز (مثلاً "جنب البير")
  final name = TextEditingController(text: PlantNames.nickname(plant) ?? '');
  final location = TextEditingController(text: plant.location ?? '');
  final notes = TextEditingController(text: plant.notes ?? '');
  final formKey = GlobalKey<FormState>();
  return showModalBottomSheet<Plant>(
    context: context,
    isScrollControlled: true,
    builder: (context) => Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20,
          20 + math.max(MediaQuery.viewInsetsOf(context).bottom, MediaQuery.viewPaddingOf(context).bottom)),
      child: Form(
        key: formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr(lang, 'editPlant'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextFormField(
              controller: name,
              maxLength: 80,
              decoration: InputDecoration(
                labelText: tr(lang, 'plantNickname'),
                prefixText: plant.number == null ? null : '${PlantNames.kind(plant.species, lang)} #${plant.number}  ',
              ),
            ),
            TextFormField(controller: location, maxLength: 120, decoration: InputDecoration(labelText: tr(lang, 'plantLocation'))),
            TextFormField(
              controller: notes,
              maxLength: 4000,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: tr(lang, 'plantNotes')),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
                  plant
                    ..name = name.text.trim().isEmpty ? PlantNames.kind(plant.species, lang) : name.text.trim()
                    ..location = opt(location)
                    ..notes = opt(notes);
                  final saved = guardData(context, lang, () => data.plants.update(plant));
                  if (saved != null) Navigator.pop(context, saved);
                },
                child: Text(tr(lang, 'save')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// "غيّر النبتة": كل النباتات (نفس نوع التشخيص أول)، أو نبتة جديدة. بترجع النبتة اللي اختارها.
/// إذا الموديل غلط بالنوع، المستخدم بينقل الفحص للنبتة الصح والنتيجة بتتعدّل حسب نوعها (fitToSpecies).
Future<Plant?> choosePlantSheet(
  BuildContext context, {
  required PlantDoctorDb data,
  required String species,
  required String currentId,
  required String newName,
  required String lang,
  String Function(String species)? speciesName,
  String? title,
  String? hint,
}) {
  final options = [
    ...data.plants.ofSpecies(species),
    ...data.plants.all().where((p) => p.species != species),
  ];
  return showModalBottomSheet<Plant>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(title ?? tr(lang, 'changePlant'), style: Theme.of(context).textTheme.titleLarge),
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(hint, style: Theme.of(context).textTheme.bodyMedium),
            ),
          for (final p in options)
            ListTile(
              leading: Icon(p.id == currentId ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(PlantNames.title(p, lang)),
              subtitle: () {
                final parts = [if (p.location != null) p.location!];
                return parts.isEmpty ? null : Text(parts.join(' · '));
              }(),
              onTap: () => Navigator.pop(context, p),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: Text(tr(lang, 'newPlant')),
            onTap: () {
              final p = guardData(
                context,
                lang,
                () => data.plants.insert(Plant(id: newId(), name: newName, species: species, dateAdded: clockNow())),
              );
              Navigator.pop(context, p);
            },
          ),
        ],
      ),
    ),
  );
}

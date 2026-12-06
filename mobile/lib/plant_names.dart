// اسم النبتة اللي بيبيّن: النوع ورقمها (تفاح #2)، والاسم اللي حطّه المزارع إذا في (تفاح #2 · جنب البير).

import 'classifier.dart';
import 'data/entities.dart';

class PlantNames {
  PlantNames._();

  /// النوع ← (اللغة ← الاسم). بتنعبّى وقت يحمّل الموديل.
  static final Map<String, Map<String, String>> _kinds = {};

  static void register(List<PlantClass> classes) {
    for (final c in classes) {
      _kinds[c.plantId] = c.plant;
    }
  }

  /// كل الأنواع اللي بيعرفها الموديل (بالترتيب).
  static List<String> get species => _kinds.keys.toList();

  /// اسم النوع باللغة.
  static String kind(String species, String lang) =>
      _kinds[species]?[lang] ?? _kinds[species]?['en'] ?? species.replaceAll('_', ' ').replaceAll(',', '');

  /// الاسم أوتوماتيكي (اسم النوع بأي لغة، أو "النوع 2")، يعني المزارع ما سمّاها.
  static bool isAutoName(Plant p) {
    final n = p.name.trim().toLowerCase();
    final kinds = {
      ...?_kinds[p.species]?.values.map((v) => v.toLowerCase()),
      p.species.toLowerCase(),
      p.species.replaceAll('_', ' ').toLowerCase(),
    };
    for (final k in kinds) {
      if (n == k || RegExp('^${RegExp.escape(k)} *#?[0-9]+\$').hasMatch(n)) return true;
    }
    return false;
  }

  /// الاسم اللي سمّاها المزارع، أو null.
  static String? nickname(Plant p) => isAutoName(p) ? null : p.name;

  /// "تفاح #2" أو "تفاح #2 · جنب البير".
  static String title(Plant p, String lang) {
    final base = p.number == null ? kind(p.species, lang) : '${kind(p.species, lang)} #${p.number}';
    final nick = nickname(p);
    return nick == null ? base : '$base · $nick';
  }
}

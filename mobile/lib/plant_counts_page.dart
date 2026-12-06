// "قديش عندي من كل نوع": المزارع بيحدد عدد نباتاته من كل نوع من الـ 14 نوع اللي بيعرفها الموديل.
// كل نبتة بتاخد رقمها (تفاح #1، تفاح #2...). الزيادة بتضيف نباتات بالأرقام الجاية، والتنقيص بيشيل
// آخر النباتات الفاضية بس (اللي فيها فحوصات أو علاج بتضل، ومنقول للمزارع).

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'plant_actions.dart';
import 'plant_names.dart';
import 'strings.dart';
import 'widgets.dart';

class PlantCountsPage extends StatefulWidget {
  const PlantCountsPage({super.key, required this.data, required this.lang});

  final PlantDoctorDb data;
  final String lang;

  static const max = 99;

  @override
  State<PlantCountsPage> createState() => _PlantCountsPageState();
}

class _PlantCountsPageState extends State<PlantCountsPage> {
  String t(String key) => tr(widget.lang, key);

  void _set(String species, int count) {
    final kept = guardData(context, widget.lang,
        () => widget.data.plants.setCount(species, count, name: PlantNames.kind(species, widget.lang)));
    setState(() {});
    if (kept != null && kept.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(t('countKept').replaceAll('{p}', kept.map((p) => PlantNames.title(p, widget.lang)).join('، '))),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final counts = widget.data.plants.countsBySpecies();
    final kinds = PlantNames.species.toList()
      ..sort((a, b) => PlantNames.kind(a, widget.lang).compareTo(PlantNames.kind(b, widget.lang)));
    final total = counts.values.fold(0, (a, b) => a + b);
    return Scaffold(
      appBar: AppBar(title: Text(t('plantCounts'))),
      body: ListView(
        padding: padBottom(context, const EdgeInsets.fromLTRB(16, 8, 16, 16)),
        children: [
          Text(t('plantCountsHint'), style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 8),
          Text('${t('filterAll')}: $total', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          for (final sp in kinds)
            () {
              final n = counts[sp] ?? 0;
              final plants = n == 0 ? const <Plant>[] : widget.data.plants.ofSpecies(sp);
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(PlantNames.kind(sp, widget.lang), style: theme.textTheme.titleMedium),
                            if (plants.isNotEmpty)
                              Text(
                                plants
                                    .map((p) => p.number == null
                                        ? (PlantNames.nickname(p) ?? '?')
                                        : '#${p.number}${PlantNames.nickname(p) == null ? '' : ' ${PlantNames.nickname(p)}'}')
                                    .join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: n > 0 ? () => _set(sp, n - 1) : null,
                      ),
                      SizedBox(
                        width: 32,
                        child: Text('$n', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                      ),
                      IconButton(
                        icon: Icon(Icons.add_circle_outline, color: scheme.primary),
                        onPressed: n < PlantCountsPage.max ? () => _set(sp, n + 1) : null,
                      ),
                    ],
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}

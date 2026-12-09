// "حديقتي": النباتات (من الداتابيز)، المفضّلة أول، مع حالة آخر فحص لكل وحدة.

import 'package:flutter/material.dart';

import 'app_services.dart';
import 'data/database.dart';
import 'field_page.dart';
import 'history_page.dart';
import 'plant_counts_page.dart';
import 'plant_names.dart';
import 'plant_page.dart';
import 'reminders_page.dart';
import 'strings.dart';
import 'theme.dart';

/// نبتة بالحديقة: آخر فحص إلها (اللي بيشبه ورقة) وكم مرة انفحصت.
typedef GardenPlant = ({Plant plant, Scan? latest, int scans});

extension GardenStatus on GardenPlant {
  /// null: ما في فحص أكيد لسا. التشخيص اللي أكّده المزارع أقوى من آخر فحص.
  bool? get healthy => plant.confirmedClass != null
      ? isHealthyClass(plant.confirmedClass!)
      : latest == null
          ? null
          : (latest!.status == ScanStatus.healthy || latest!.status == ScanStatus.resolved);
}

/// المفضّلة أول، وبعدين حسب النوع ورقم النبتة (تفاح #1، تفاح #2...) لتلاقي النبتة اللي ببالك بسهولة.
List<GardenPlant> gardenFrom(PlantDoctorDb data, [String lang = 'en']) => [
      for (final p in data.plants.all()
        ..sort((a, b) {
          if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
          final k = PlantNames.kind(a.species, lang).compareTo(PlantNames.kind(b.species, lang));
          return k != 0 ? k : (a.number ?? 1 << 20).compareTo(b.number ?? 1 << 20);
        }))
        () {
          final scans = data.scans.forPlant(p.id);
          final sure = scans.where((s) => s.status != ScanStatus.uncertain);
          return (plant: p, latest: sure.isEmpty ? null : sure.first, scans: scans.length);
        }(),
    ];

class GardenPage extends StatefulWidget {
  const GardenPage({super.key, required this.services, required this.lang});

  final AppServices services;
  final String lang;

  @override
  State<GardenPage> createState() => _GardenPageState();
}

class _GardenPageState extends State<GardenPage> {
  String t(String key) => tr(widget.lang, key);

  Future<void> _open(GardenPlant p) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => PlantPage(services: widget.services, plantId: p.plant.id, lang: widget.lang)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openCounts() async {
    final data = widget.services.data;
    if (data == null) return;
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => PlantCountsPage(data: data, lang: widget.lang)));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = widget.services.data;
    final plants = data == null ? <GardenPlant>[] : gardenFrom(data, widget.lang);

    return Scaffold(
      appBar: AppBar(
        title: Text(t('myGarden')),
        actions: [
          if (data != null) ...[
            IconButton(
              icon: const Icon(Icons.qr_code_scanner),
              tooltip: t('scanLabel'),
              onPressed: () async {
                await openTreeFromLabel(context, widget.services, widget.lang);
                if (mounted) setState(() {});
              },
            ),
            IconButton(
              icon: const Icon(Icons.grid_view),
              tooltip: t('fieldMap'),
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) => FieldMapPage(services: widget.services, lang: widget.lang)));
                if (mounted) setState(() {});
              },
            ),
          ],
          if (data != null)
            IconButton(
              icon: const Icon(Icons.format_list_numbered),
              tooltip: t('plantCounts'),
              onPressed: _openCounts,
            ),
        ],
      ),
      body: plants.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.local_florist_outlined, size: 64, color: scheme.primary),
                    const SizedBox(height: 12),
                    Text(t('gardenEmpty'),
                        textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
                    if (data != null) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _openCounts,
                        icon: const Icon(Icons.format_list_numbered),
                        label: Text(t('plantCounts')),
                      ),
                    ],
                  ],
                ),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.72,
              ),
              itemCount: plants.length,
              itemBuilder: (context, i) {
                final p = plants[i];
                final healthy = p.healthy;
                final color = healthy == null
                    ? scheme.outline
                    : (healthy ? StatusColors.healthy(theme.brightness) : StatusColors.disease(theme.brightness));
                final last = data!.scans.forPlant(p.plant.id);
                return Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _open(p),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              StoredImage(data: data, path: data.plants.displayImage(p.plant), iconSize: 40),
                              if (healthy != null)
                                PositionedDirectional(
                                  top: 8,
                                  start: 8,
                                  child: Glass(
                                    radius: 14,
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    child: Text(
                                      t(healthy ? 'statusHealthy' : 'needsCare'),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: color, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ),
                              if (p.plant.isFavorite)
                                const PositionedDirectional(
                                    top: 8, end: 8, child: Icon(Icons.star, color: Colors.amber)),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(PlantNames.title(p.plant, widget.lang),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall),
                                    Text(
                                      t('scansCount').replaceAll('{n}', '${p.scans}'),
                                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.alarm_add_outlined),
                                tooltip: t('scheduleReminder'),
                                onPressed: () => showReminderSheet(
                                  context,
                                  data: data,
                                  services: widget.services,
                                  lang: widget.lang,
                                  plantId: p.plant.id,
                                  suggested: healthy == false ? ReminderType.treatment : ReminderType.watering,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
                          child: Text(
                            p.plant.fieldCode != null
                                ? [p.plant.fieldCode!, if (p.plant.variety != null) p.plant.variety!].join(' · ')
                                : last.isEmpty
                                    ? (p.plant.variety ?? p.plant.location ?? '')
                                    : t('lastScan').replaceAll('{t}', formatTime(last.first.scanDate)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

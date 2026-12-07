// حساب المزارع: معالج أول تشغيل (الحساب ← المزارع ← عدد النباتات من كل نوع ← الملخّص)، وصفحة "مزرعتي".
// لما تتجهّز المزرعة، النباتات اللي كانت قبل (وفحوصاتها) بتروح عالأرشيف بدون ما ينمسح شي،
// وبتنعمل نباتات المزرعة بالعدد اللي حدّده المزارع لكل نوع (تفاح #1، #2، #3...).

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'plant_actions.dart';
import 'plant_counts_page.dart';
import 'plant_names.dart';
import 'strings.dart';
import 'sync_service.dart';
import 'sync_widgets.dart';
import 'widgets.dart';

/// معالج تجهيز المزرعة. بيرجّع true إذا المزرعة تجهّزت (هون أو لقيناها بالحساب).
class FarmSetupPage extends StatefulWidget {
  const FarmSetupPage({super.key, required this.data, required this.sync, required this.lang});

  final PlantDoctorDb data;
  final SyncService? sync;
  final String lang;

  static Future<bool> open(BuildContext context, PlantDoctorDb data, SyncService? sync, String lang) async =>
      await Navigator.push<bool>(
          context, MaterialPageRoute(builder: (_) => FarmSetupPage(data: data, sync: sync, lang: lang))) ==
      true;

  @override
  State<FarmSetupPage> createState() => _FarmSetupPageState();
}

class _FarmSetupPageState extends State<FarmSetupPage> {
  static const steps = ['farmStepAccount', 'farmStepFarmer', 'farmStepCounts', 'farmStepSummary'];

  // النباتات اللي كانت قبل المعالج: هي اللي بتروح عالأرشيف
  late final List<String> _old = [for (final p in widget.data.plants.all()) p.id];
  late final _farmer = TextEditingController(text: widget.data.farm.get()?.farmerName ?? '');
  late final _farmName = TextEditingController(text: widget.data.farm.get()?.farmName ?? '');
  final _counts = <String, int>{};
  int _step = 0;
  bool _busy = false;
  String? _error;

  String t(String k) => tr(widget.lang, k);

  @override
  void dispose() {
    _farmer.dispose();
    _farmName.dispose();
    super.dispose();
  }

  int get _total => _counts.values.fold(0, (a, b) => a + b);

  int get _oldScans => _old.fold(0, (n, id) => n + widget.data.scans.forPlant(id).length);

  Future<void> _next() async {
    setState(() => _error = null);
    if (_step == 0) {
      // إذا مسجّل دخول: منزامن، وإذا المزرعة موجودة بالحساب (من جهاز تاني) ما في داعي نكمّل
      final sync = widget.sync;
      if (sync != null && sync.signedIn) {
        setState(() => _busy = true);
        await sync.runOnce();
        if (!mounted) return;
        setState(() => _busy = false);
        if (widget.data.farm.get() != null) {
          final old = [for (final id in _old) if (widget.data.plants.get(id)?.archivedAt == null) id];
          guardData(context, widget.lang, () => widget.data.plants.archive(old));
          sync.syncNow();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('farmFound'))));
          Navigator.pop(context, true);
          return;
        }
      }
    } else if (_step == 1 && _farmer.text.trim().isEmpty) {
      setState(() => _error = t('farmerNameRequired'));
      return;
    } else if (_step == 2 && _total == 0) {
      setState(() => _error = t('farmNoCounts'));
      return;
    } else if (_step == 3) {
      _finish();
      return;
    }
    setState(() => _step++);
  }

  void _finish() {
    final f = guardData(
      context,
      widget.lang,
      () => widget.data.farm.setUp(
        farmerName: _farmer.text,
        farmName: _farmName.text,
        counts: _counts,
        oldPlantIds: _old,
        kindName: (sp) => PlantNames.kind(sp, widget.lang),
      ),
    );
    if (f == null) return;
    if (widget.sync?.signedIn ?? false) widget.sync!.syncNow();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('farmDone'))));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('farmSetupTitle')),
        actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('farmLater')))],
      ),
      body: Column(
        children: [
          // شريط الخطوات
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                for (var i = 0; i < steps.length; i++)
                  Expanded(
                    child: Column(
                      children: [
                        Container(
                          height: 4,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: i <= _step ? scheme.primary : scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(t(steps[i]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                                color: i == _step ? scheme.primary : scheme.onSurfaceVariant,
                                fontWeight: i == _step ? FontWeight.bold : null)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _body(theme)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  if (_step > 0)
                    OutlinedButton(onPressed: _busy ? null : () => setState(() => _step--), child: Text(t('farmBack'))),
                  const Spacer(),
                  FilledButton(
                    key: const Key('farmNext'),
                    onPressed: _busy ? null : _next,
                    child: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(t(_step == steps.length - 1 ? 'farmFinish' : 'farmNext')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme) {
    final scheme = theme.colorScheme;
    final hint = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    switch (_step) {
      case 0:
        final sync = widget.sync;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Icon(Icons.account_circle_outlined, size: 64, color: scheme.primary),
            const SizedBox(height: 12),
            Text(t('farmSetupSub'), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(t('farmAccountHint'), style: hint),
            const SizedBox(height: 16),
            if (sync == null)
              Notice(icon: Icons.cloud_off_outlined, text: t('farmAccountLocal'), color: scheme.onSurfaceVariant)
            else
              ListenableBuilder(
                listenable: sync,
                builder: (context, _) => sync.signedIn
                    ? Card(
                        child: ListTile(
                          leading: Icon(Icons.verified_user_outlined, color: scheme.primary),
                          title: Text(t('farmAccountSignedIn').replaceAll('{e}', sync.email ?? '')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => showSyncSheet(context, sync, widget.lang),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.tonalIcon(
                            key: const Key('farmSignIn'),
                            onPressed: () => showSyncSheet(context, sync, widget.lang),
                            icon: const Icon(Icons.login),
                            label: Text(t('farmAccountOpen')),
                          ),
                          if (!sync.configured) ...[
                            const SizedBox(height: 12),
                            Text(t('farmAccountLocal'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                          const SizedBox(height: 8),
                          Text(t('farmAccountSkip'), style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                        ],
                      ),
              ),
          ],
        );
      case 1:
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              key: const Key('farmerName'),
              controller: _farmer,
              textCapitalization: TextCapitalization.words,
              maxLength: 80,
              decoration: InputDecoration(labelText: t('farmerName'), prefixIcon: const Icon(Icons.person_outline)),
            ),
            TextField(
              controller: _farmName,
              maxLength: 120,
              decoration: InputDecoration(labelText: t('farmName'), prefixIcon: const Icon(Icons.agriculture_outlined)),
            ),
          ],
        );
      case 2:
        final kinds = PlantNames.species.toList()
          ..sort((a, b) => PlantNames.kind(a, widget.lang).compareTo(PlantNames.kind(b, widget.lang)));
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(t('plantCountsHint'), style: hint),
            const SizedBox(height: 8),
            Text(t('farmSummary').replaceAll('{n}', '$_total'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            for (final sp in kinds)
              CountRow(
                key: Key('count_$sp'),
                title: PlantNames.kind(sp, widget.lang),
                count: _counts[sp] ?? 0,
                onChanged: (n) => setState(() => _counts[sp] = n),
              ),
          ],
        );
      default:
        final chosen = _counts.entries.where((e) => e.value > 0).toList()
          ..sort((a, b) => PlantNames.kind(a.key, widget.lang).compareTo(PlantNames.kind(b.key, widget.lang)));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: Icon(Icons.person, color: scheme.primary),
                title: Text(_farmer.text.trim()),
                subtitle: _farmName.text.trim().isEmpty ? null : Text(_farmName.text.trim()),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t('farmSummary').replaceAll('{n}', '$_total'), style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    for (final e in chosen)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                            '${PlantNames.kind(e.key, widget.lang)} × ${e.value}  (#1${e.value > 1 ? ' … #${e.value}' : ''})'),
                      ),
                  ],
                ),
              ),
            ),
            if (_old.isNotEmpty)
              Notice(
                icon: Icons.inventory_2_outlined,
                text: t('farmArchiveNote').replaceAll('{p}', '${_old.length}').replaceAll('{s}', '$_oldScans'),
                color: scheme.onSurfaceVariant,
              ),
          ],
        );
    }
  }
}

/// سطر عدد نوع واحد (− العدد +).
class CountRow extends StatelessWidget {
  const CountRow({super.key, required this.title, required this.count, required this.onChanged, this.subtitle});

  final String title;
  final String? subtitle;
  final int count;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
                  Text(title, style: theme.textTheme.titleMedium),
                  if (subtitle != null)
                    Text(subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: count > 0 ? () => onChanged(count - 1) : null,
            ),
            SizedBox(width: 32, child: Text('$count', textAlign: TextAlign.center, style: theme.textTheme.titleLarge)),
            IconButton(
              icon: Icon(Icons.add_circle_outline, color: scheme.primary),
              onPressed: count < PlantCountsPage.max ? () => onChanged(count + 1) : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// صفحة "مزرعتي": المزارع، الحساب، عدد النباتات، والأرشيف.
class FarmProfilePage extends StatefulWidget {
  const FarmProfilePage({super.key, required this.data, required this.sync, required this.lang, required this.openArchive});

  final PlantDoctorDb data;
  final SyncService? sync;
  final String lang;
  final VoidCallback openArchive;

  @override
  State<FarmProfilePage> createState() => _FarmProfilePageState();
}

class _FarmProfilePageState extends State<FarmProfilePage> {
  String t(String k) => tr(widget.lang, k);

  Future<void> _edit(FarmProfile f) async {
    final farmer = TextEditingController(text: f.farmerName);
    final farm = TextEditingController(text: f.farmName ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('farmEdit')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: farmer, maxLength: 80, decoration: InputDecoration(labelText: t('farmerName'))),
            TextField(controller: farm, maxLength: 120, decoration: InputDecoration(labelText: t('farmName'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('save'))),
        ],
      ),
    );
    if (ok == true && farmer.text.trim().isNotEmpty && mounted) {
      guardData(context, widget.lang, () {
        widget.data.farm.save(f
          ..farmerName = farmer.text.trim()
          ..farmName = farm.text.trim().isEmpty ? null : farm.text.trim());
      });
      if (widget.sync?.signedIn ?? false) widget.sync!.syncNow();
      setState(() {});
    }
    farmer.dispose();
    farm.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final f = widget.data.farm.get();
    final total = widget.data.plants.countsBySpecies().values.fold(0, (a, b) => a + b);
    final archived = widget.data.plants.archived();
    final sync = widget.sync;
    return Scaffold(
      appBar: AppBar(title: Text(t('farmProfile'))),
      body: ListView(
        padding: padBottom(context, const EdgeInsets.all(16)),
        children: [
          if (f != null)
            Card(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: scheme.primaryContainer,
                  child: Text(f.farmerName.characters.first.toUpperCase(),
                      style: TextStyle(color: scheme.onPrimaryContainer)),
                ),
                title: Text(f.farmerName, style: theme.textTheme.titleMedium),
                subtitle: f.farmName == null ? null : Text(f.farmName!),
                trailing: IconButton(icon: const Icon(Icons.edit_outlined), tooltip: t('farmEdit'), onPressed: () => _edit(f)),
              ),
            ),
          if (sync != null)
            ListenableBuilder(
              listenable: sync,
              builder: (context, _) => Card(
                child: ListTile(
                  leading: Icon(sync.signedIn ? Icons.cloud_done_outlined : Icons.cloud_off_outlined, color: scheme.primary),
                  title: Text(t('farmStepAccount')),
                  subtitle: Text(sync.signedIn ? t('farmAccountSignedIn').replaceAll('{e}', sync.email ?? '') : t('farmAccountOpen')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showSyncSheet(context, sync, widget.lang),
                ),
              ),
            ),
          Card(
            child: ListTile(
              leading: Icon(Icons.format_list_numbered, color: scheme.primary),
              title: Text(t('plantCounts')),
              subtitle: Text(t('farmSummary').replaceAll('{n}', '$total')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(context,
                    MaterialPageRoute<void>(builder: (_) => PlantCountsPage(data: widget.data, lang: widget.lang)));
                if (widget.sync?.signedIn ?? false) widget.sync!.syncNow();
                if (mounted) setState(() {});
              },
            ),
          ),
          if (archived.isNotEmpty)
            Card(
              child: ListTile(
                leading: Icon(Icons.inventory_2_outlined, color: scheme.primary),
                title: Text('${t('farmArchive')} (${archived.length})'),
                subtitle: Text(t('farmArchiveHint')),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.openArchive,
              ),
            ),
        ],
      ),
    );
  }
}

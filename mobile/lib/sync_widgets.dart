// مؤشّر المزامنة السحابية (الحالة، آخر مزامنة، التغييرات المستنية، الخطأ) ولوحة تسجيل الدخول.
// الواجهة بس: المنطق كله بـ sync_service.dart و data/cloud_sync.dart.

import 'package:flutter/material.dart';

import 'data/cloud.dart';
import 'strings.dart';
import 'sync_service.dart';

String _fill(String s, Map<String, Object> v) {
  var out = s;
  v.forEach((k, x) => out = out.replaceAll('{$k}', '$x'));
  return out;
}

String _when(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

({String key, IconData icon, Color Function(ColorScheme) color}) _look(SyncState s) => switch (s) {
      SyncState.synced => (key: 'syncSynced', icon: Icons.cloud_done_outlined, color: (c) => c.primary),
      SyncState.syncing => (key: 'syncSyncing', icon: Icons.cloud_sync_outlined, color: (c) => c.primary),
      SyncState.offline => (key: 'syncOffline', icon: Icons.cloud_off_outlined, color: (c) => c.tertiary),
      SyncState.error => (key: 'syncError', icon: Icons.error_outline, color: (c) => c.error),
      SyncState.signedOut => (key: 'syncSignedOut', icon: Icons.cloud_outlined, color: (c) => c.onSurfaceVariant),
    };

/// شريحة صغيرة: ☁️ متزامن · آخر مزامنة · كم تغيير مستني. الضغط بيفتح لوحة المزامنة.
class SyncIndicator extends StatelessWidget {
  const SyncIndicator({super.key, required this.sync, required this.lang});

  final SyncService sync;
  final String lang;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final look = _look(sync.state);
        final color = look.color(scheme);
        final pending = sync.pending;
        final details = [
          if (sync.lastSyncAt != null)
            _fill(tr(lang, 'syncLast'), {'t': _when(sync.lastSyncAt!)})
          else if (sync.state != SyncState.signedOut)
            tr(lang, 'syncNever'),
          if (pending > 0) _fill(tr(lang, 'syncPending'), {'n': pending}),
        ].join(' · ');
        return Semantics(
          button: true,
          label: '${tr(lang, 'syncTitle')}: ${tr(lang, look.key)}',
          child: InkWell(
            key: const Key('syncIndicator'),
            borderRadius: BorderRadius.circular(999),
            onTap: () => showSyncSheet(context, sync, lang),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (sync.state == SyncState.syncing)
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                  else
                    Icon(look.icon, size: 18, color: color),
                  const SizedBox(width: 6),
                  Text(tr(lang, look.key), style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
                  if (details.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(details,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> showSyncSheet(BuildContext context, SyncService sync, String lang) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SyncSheet(sync: sync, lang: lang),
      ),
    );

class SyncSheet extends StatefulWidget {
  const SyncSheet({super.key, required this.sync, required this.lang});

  final SyncService sync;
  final String lang;

  @override
  State<SyncSheet> createState() => _SyncSheetState();
}

class _SyncSheetState extends State<SyncSheet> {
  late final _url = TextEditingController(text: widget.sync.url ?? '');
  final _key = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _create = false, _busy = false;
  String? _note;

  String t(String k) => tr(widget.lang, k);

  @override
  void dispose() {
    for (final c in [_url, _key, _email, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _signIn() async {
    final sync = widget.sync;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final url = _url.text.trim();
      if (url.isNotEmpty && (_key.text.trim().isNotEmpty || !sync.configured || checkUrl(url) != sync.url)) {
        sync.configure(url, _key.text.trim().isNotEmpty ? _key.text : (sync.client?.key ?? ''));
      }
      final res = await sync.signIn(_email.text, _password.text, create: _create);
      _password.clear();
      _note = res == 'ok' ? null : t('syncConfirmEmail');
    } on FormatException catch (e) {
      _note = (e.message).contains('https') ? t('syncBadUrl') : e.message;
    } on CloudException catch (e) {
      _note = e.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.sync,
      builder: (context, _) {
        final sync = widget.sync;
        final conflicts = sync.conflicts;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(t('syncTitle'), style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                Align(alignment: AlignmentDirectional.centerStart, child: SyncIndicatorBody(sync: sync, lang: widget.lang)),
                if (sync.error != null && sync.state != SyncState.synced) ...[
                  const SizedBox(height: 8),
                  Text(sync.error!, style: TextStyle(color: theme.colorScheme.error)),
                ],
                if (conflicts > 0) ...[
                  const SizedBox(height: 8),
                  Text(_fill(t('syncConflicts'), {'n': conflicts}), style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 16),
                if (sync.signedIn) ...[
                  Text(_fill(t('syncSignedInAs'), {'e': sync.email ?? ''})),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('syncNow'),
                    onPressed: sync.state == SyncState.syncing ? null : sync.syncNow,
                    icon: const Icon(Icons.sync),
                    label: Text(t('syncNow')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: sync.signOut, child: Text(t('syncSignOut'))),
                ] else ...[
                  Text(t('syncSetupHint'), style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(labelText: t('syncUrl'), hintText: 'https://<project>.supabase.co'),
                  ),
                  TextField(
                    controller: _key,
                    obscureText: true,
                    decoration: InputDecoration(labelText: t('syncKey'), hintText: sync.configured ? '••••' : null),
                  ),
                  TextField(
                    key: const Key('syncEmail'),
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: InputDecoration(labelText: t('syncEmail')),
                  ),
                  TextField(
                    key: const Key('syncPassword'),
                    controller: _password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(labelText: t('syncPassword')),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _create,
                    onChanged: (v) => setState(() => _create = v ?? false),
                    title: Text(t('syncCreate')),
                  ),
                  FilledButton(
                    key: const Key('syncSignIn'),
                    onPressed: _busy ? null : _signIn,
                    child: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(t('syncSignIn')),
                  ),
                ],
                if (_note != null) ...[
                  const SizedBox(height: 12),
                  Text(_note!, style: TextStyle(color: theme.colorScheme.error)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// نفس الشريحة بدون الضغط (جوا اللوحة).
class SyncIndicatorBody extends StatelessWidget {
  const SyncIndicatorBody({super.key, required this.sync, required this.lang});

  final SyncService sync;
  final String lang;

  @override
  Widget build(BuildContext context) => IgnorePointer(child: SyncIndicator(sync: sync, lang: lang));
}

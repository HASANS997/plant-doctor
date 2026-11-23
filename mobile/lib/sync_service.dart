// بيشغّل المزامنة السحابية لحالها (نفس SyncService بالكمبيوتر): أول ما يفتح التطبيق، بعد كل تغيير
// (خلال ثانيتين)، كل 30 ثانية، لما يرجع الإنترنت، ولما يرجع التطبيق من الخلفية. الشاشات بتسمع
// للحالة (ChangeNotifier) وبتنادي syncNow / signIn / signOut. المنطق كله بـ data/cloud_sync.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'data/cloud.dart';
import 'data/cloud_sync.dart';
import 'data/database.dart';

enum SyncState { signedOut, syncing, synced, offline, error }

class SyncService extends ChangeNotifier with WidgetsBindingObserver {
  SyncService(this.pd, {this.pullEvery = const Duration(seconds: 30), this.tick = const Duration(seconds: 1),
      this.debounce = const Duration(milliseconds: 1500), Stream<bool>? online, Map<String, String>? config}) {
    _configFile = File('${pd.dir}/sync_config.json');
    _store = SessionStore(File('${pd.dir}/sync_session.json'));
    final cfg = config ?? _readConfig();
    final url = cfg['supabase_url'], key = cfg['anon_key'];
    if (url != null && key != null) {
      try {
        _setClient(SupabaseClient(url, key, _store));
      } on FormatException catch (e) {
        error = e.message;
      }
    }
    final last = pd.db.select("SELECT value FROM meta WHERE key = 'sync_last_success'");
    lastSyncAt = last.isEmpty ? null : DateTime.parse(last.first['value'] as String).toLocal();
    if (signedIn) state = SyncState.syncing;
    _onlineSub = online?.listen((up) {
      if (up && signedIn) syncNow(); // رجع الإنترنت
    });
  }

  final PlantDoctorDb pd;
  final Duration pullEvery, tick, debounce;
  late final File _configFile;
  late final SessionStore _store;
  SupabaseClient? client;
  CloudSync? engine;
  StreamSubscription<bool>? _onlineSub;
  Timer? _timer;
  bool _asked = false, _disposed = false, _observing = false;
  Future<SyncReport?>? _inflight;
  DateTime _nextTry = DateTime.fromMillisecondsSinceEpoch(0), _lastFull = DateTime.fromMillisecondsSinceEpoch(0);
  int _fails = 0;
  int? _seenQueue;
  DateTime _queueSince = DateTime.now();

  SyncState state = SyncState.signedOut;
  String? error;
  DateTime? lastSyncAt;
  SyncReport? lastReport;

  /// بيزيد كل ما توصل تغييرات من السحابة (الشاشات بتحدّث حالها).
  int remoteChanges = 0;

  bool get configured => client != null;
  bool get signedIn => client?.session != null;
  String? get email => signedIn ? client!.email : null;
  String? get url => client?.url;
  int get pending => engine?.pending() ?? (pd.db.select('SELECT COUNT(*) n FROM sync_queue').first['n'] as int);
  int get conflicts => pd.db.select('SELECT COUNT(*) n FROM sync_conflicts').first['n'] as int;

  Map<String, String> _readConfig() {
    try {
      return (jsonDecode(_configFile.readAsStringSync()) as Map).cast<String, String>();
    } catch (_) {
      return const {};
    }
  }

  void _setClient(SupabaseClient c) {
    client?.close();
    client = c;
    engine = CloudSync(pd, c);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ---------------------------------------------------------------- الحساب والإعدادات
  /// رابط مشروع Supabase والمفتاح العام (anon). بينحفظوا بمجلد التطبيق، مش بالكود.
  void configure(String url, String anonKey) {
    final u = checkUrl(url);
    if (anonKey.trim().isEmpty) throw const FormatException('The anon key is required');
    _configFile.writeAsStringSync(jsonEncode({'supabase_url': u, 'anon_key': anonKey.trim()}));
    if (client != null && (client!.url != u || client!.key != anonKey.trim())) _store.save(null);
    _setClient(SupabaseClient(u, anonKey, _store));
    _changed();
  }

  /// "ok" أو "confirm_email". بيرمي CloudException / FormatException.
  Future<String> signIn(String email, String password, {bool create = false}) async {
    final c = client;
    if (c == null) throw const FormatException('Enter the Supabase URL and anon key first');
    if (create) {
      if (!await c.signUp(email, password)) return 'confirm_email';
    } else {
      await c.signIn(email, password);
    }
    state = SyncState.syncing;
    error = null;
    _changed();
    syncNow();
    return 'ok';
  }

  Future<void> signOut() async {
    await client?.signOut();
    state = SyncState.signedOut;
    error = null;
    _changed();
  }

  // ---------------------------------------------------------------- التشغيل
  SyncService start() {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _timer ??= Timer.periodic(tick, (_) => _onTick());
    syncNow();
    return this;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) syncNow();
  }

  void syncNow() {
    _asked = true;
    _nextTry = DateTime.fromMillisecondsSinceEpoch(0);
    _onTick();
  }

  void _onTick() {
    if (_inflight != null || _disposed) return;
    if (!signedIn) {
      if (state != SyncState.signedOut) {
        state = SyncState.signedOut;
        _changed();
      }
      _asked = false;
      return;
    }
    final now = DateTime.now();
    if (!_asked && now.isBefore(_nextTry)) return;
    if (_asked || _due(now)) runOnce();
  }

  bool _due(DateTime now) {
    if (now.difference(_lastFull) >= pullEvery) return true;
    final n = engine!.pending();
    if (n != _seenQueue) {
      // تغيير جديد: منستنى شوي لحد ما يخلص المستخدم
      _seenQueue = n;
      _queueSince = now;
      return false;
    }
    return n > 0 && now.difference(_queueSince) >= debounce &&
        pd.db.select('SELECT 1 FROM sync_queue WHERE next_attempt_at IS NULL OR next_attempt_at <= ? LIMIT 1',
            [ts(now)]).isNotEmpty;
  }

  /// دورة وحدة (إذا في وحدة شغّالة، منستناها وبعدين منبلّش). ما بترمي: الحالة بتبيّن بـ state و error.
  Future<SyncReport?> runOnce() async {
    while (_inflight != null) {
      await _inflight;
    }
    final f = _run();
    _inflight = f;
    try {
      return await f;
    } finally {
      _inflight = null;
    }
  }

  Future<SyncReport?> _run() async {
    _asked = false;
    if (!signedIn) {
      state = SyncState.signedOut;
      _changed();
      return null;
    }
    state = SyncState.syncing;
    _changed();
    try {
      final report = await engine!.syncOnce();
      _fails = 0;
      _nextTry = DateTime.fromMillisecondsSinceEpoch(0);
      _lastFull = DateTime.now();
      _seenQueue = engine!.pending();
      lastReport = report;
      if (report.pulled > 0 || report.imagesDownloaded > 0) remoteChanges++;
      lastSyncAt = DateTime.now();
      pd.db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('sync_last_success', ?)", [ts(lastSyncAt!)]);
      state = report.failed > 0 ? SyncState.error : SyncState.synced;
      error = report.failed > 0 ? '${report.failed} change(s) will be retried' : null;
      return report;
    } on OfflineException catch (e) {
      _fail(SyncState.offline, e.message);
    } on AuthRequiredException catch (e) {
      state = SyncState.signedOut;
      error = e.message;
    } catch (e) {
      _fail(SyncState.error, '$e'); // منكمّل نشتغل محلياً ومنجرّب بعدين
    } finally {
      _changed();
    }
    return null;
  }

  void _fail(SyncState s, String msg) {
    _fails++;
    state = s;
    error = msg;
    _nextTry = DateTime.now().add(Duration(seconds: math.min(60, 5 * (1 << math.min(_fails - 1, 4)))));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _onlineSub?.cancel();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    client?.close();
    super.dispose();
  }
}

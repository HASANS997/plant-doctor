// 🌿 طبيب النبات — كشف أمراض النبات من صورة ورقة، بدون إنترنت.


import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'app_services.dart';
import 'camera_page.dart';
import 'care_notifications.dart';
import 'classifier.dart';
import 'data/app_data.dart';
import 'data/database.dart';
import 'disease_info.dart';
import 'farm_page.dart';
import 'garden_page.dart';
import 'history_page.dart';
import 'native.dart';
import 'plant_names.dart';
import 'plant_page.dart';
import 'reminders.dart';
import 'reminders_page.dart';
import 'result_page.dart';
import 'saved_language.dart';
import 'seasonal.dart';
import 'splash.dart';
import 'strings.dart';
import 'sync_service.dart';
import 'sync_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(PlantDoctorApp(lang: await SavedLanguage.load() ?? defaultLang));
}

/// لغة أول تشغيل (متل تطبيق الكمبيوتر). بعد ما تختار لغة من القائمة، بتنحفظ وبيفتح التطبيق فيها
/// (شاشة البداية كمان).
const defaultLang = 'en';

class PlantDoctorApp extends StatefulWidget {
  const PlantDoctorApp({super.key, this.lang = defaultLang});

  final String lang;

  @override
  State<PlantDoctorApp> createState() => _PlantDoctorAppState();
}

class _PlantDoctorAppState extends State<PlantDoctorApp> {
  late String _lang = widget.lang;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: tr(_lang, 'appTitle'),
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      // العربي من اليمين لليسار. وكل التطبيق (صفحات، قوائم، نوافذ) بيوقف فوق بار التلفون السفلي
      builder: (context, child) => Directionality(
        textDirection: _lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: AboveSystemBar(child: child!),
      ),
      home: HomePage(
        lang: _lang,
        onLanguageChanged: (lang) {
          setState(() => _lang = lang);
          SavedLanguage.save(lang);
        },
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.lang, required this.onLanguageChanged});

  final String lang;
  final ValueChanged<String> onLanguageChanged;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _picker = ImagePicker();
  AppServices? _services;
  bool _modelFailed = false;
  bool _opening = false; // شاشة نتيجة مفتوحة أو عم تنفتح
  Uint8List? _pendingShared; // صورة انشاركت قبل ما يجهز الموديل
  bool _minSplashDone = false; // شاشة البداية بتضل شوي حتى لو الموديل جهز بسرعة
  int _seenRemote = 0;

  String t(String key) => tr(widget.lang, key);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // إشعارات التذكيرات: الإعداد المحفوظ (زر الجرس)
    CareNotifications.init().then((_) {
      if (mounted) setState(() {});
    });
    Future.delayed(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _minSplashDone = true);
    });
    // صورة انشاركت والتطبيق مفتوح
    NativeBridge.onSharedImage((bytes) {
      if (_services == null || _opening) {
        _pendingShared = bytes;
      } else {
        _openImage(bytes);
      }
    });
    _loadModel();
  }

  Future<void> _loadModel() async {
    final Classifier classifier;
    final DiseaseInfoBook info;
    try {
      classifier = await Classifier.load();
      info = await DiseaseInfoBook.load();
      PlantNames.register(classifier.classes); // أسماء الأنواع لعناوين النباتات (تفاح #2)
    } catch (e) {
      debugPrint('Model load failed: $e');
      if (mounted) setState(() => _modelFailed = true);
      return;
    }
    if (!mounted) {
      classifier.close();
      return;
    }

    // البيانات (النباتات، السجل، العلاج، التذكيرات) اختيارية: التطبيق بيشتغل بدونها
    PlantDoctorDb? data;
    try {
      String speciesName(String species) {
        for (final c in classifier.classes) {
          if (c.plantId == species) return c.plantName(widget.lang);
        }
        return species.replaceAll('_', ' ');
      }

      data = await openAppData(
        plantName: speciesName,
        reminderTitle: (type) => tr(widget.lang, reminderTypeKey[type]!),
      );
    } catch (e) {
      debugPrint('Data load failed: $e');
    }
    if (!mounted) {
      classifier.close();
      data?.close();
      return;
    }
    // المزامنة السحابية بالخلفية: بتشتغل بس إذا المستخدم سجّل دخول، والتطبيق بيشتغل عادي بدونها
    final sync = data == null
        ? null
        : SyncService(data,
                online: Connectivity().onConnectivityChanged.map((r) => !r.contains(ConnectivityResult.none)))
            .start();
    sync?.addListener(() {
      // تغييرات وصلت من جهاز تاني: الشاشة الرئيسية بتتحدّث
      if (mounted && sync.remoteChanges != _seenRemote) setState(() => _seenRemote = sync.remoteChanges);
    });
    final services = AppServices(classifier: classifier, info: info, data: data, sync: sync)
      ..rescan = ((bytes) => bytes == null ? _scan() : _openImage(bytes));
    setState(() => _services = services);
    var hasFarm = true;
    try {
      hasFarm = data == null || data.farm.get() != null;
    } catch (e) {
      debugPrint('Farm read failed: $e');
    }

    // إذا التطبيق انفتح من "مشاركة"
    Uint8List? shared;
    try {
      shared = await NativeBridge.sharedImage();
    } catch (e) {
      debugPrint('Shared image read failed: $e');
    }
    shared ??= _pendingShared;
    _pendingShared = null;
    if (shared != null && shared.isNotEmpty) {
      await _openImage(shared);
    } else if (!hasFarm && mounted) {
      // أول تشغيل بعد التحديث: معالج تجهيز المزرعة (فيك تأجّله بـ "بعدين")
      await _openFarmSetup();
    }
  }

  Future<void> _openFarmSetup() async {
    final s = _services;
    if (s?.data == null) return;
    await FarmSetupPage.open(context, s!.data!, s.sync, widget.lang);
    if (mounted) setState(() {});
  }

  void _openFarm() {
    final s = _services;
    if (s?.data == null) return;
    if (s!.data!.farm.get() == null) {
      _openFarmSetup();
      return;
    }
    _push(FarmProfilePage(
      data: s.data!,
      sync: s.sync,
      lang: widget.lang,
      openArchive: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HistoryPage(
              data: s.data!,
              classes: s.classifier.classes,
              info: s.info,
              lang: widget.lang,
              onRescan: s.rescan,
              initialPlant: archiveFilter),
        ),
      ),
    ));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _services?.classifier.close();
    _services?.sync?.dispose();
    _services?.data?.close();
    super.dispose();
  }

  /// بيفتح شاشة النتيجة لصورة، وإذا ضغط "افحص مرة تانية" منرجع للكاميرا.
  Future<void> _openImage(Uint8List bytes) async {
    final services = _services;
    if (services == null || _opening) return;
    _opening = true;
    final action = await Navigator.push<ResultAction>(
      context,
      MaterialPageRoute<ResultAction>(builder: (_) => ResultPage(bytes: bytes, services: services, lang: widget.lang)),
    );
    _opening = false;
    if (!mounted) return;
    setState(() {}); // السجل والتذكيرات ممكن يكونوا تغيّروا
    // صورة انشاركت وهو بشاشة النتيجة
    final next = _pendingShared;
    _pendingShared = null;
    if (next != null) {
      await _openImage(next);
    } else if (action == ResultAction.rescan) {
      await _scan();
    }
  }

  bool _scanning = false; // الكاميرا مفتوحة (لتما تنفتح مرتين بضغطتين سريعتين)

  Future<void> _scan() async {
    final services = _services;
    if (services == null || _opening || _scanning) return;
    _scanning = true;
    final bytes = await LiveCameraPage.open(context, services.classifier, widget.lang);
    _scanning = false;
    if (bytes != null && mounted) await _openImage(bytes);
  }

  Future<void> _pickGallery() async {
    if (_services == null || _opening) return;
    final picked = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1280, maxHeight: 1280, imageQuality: 95);
    if (picked == null) return;
    await _openImage(await picked.readAsBytes());
  }

  /// صورة منسوخة (مثلاً من المتصفح: ضغطة مطوّلة ← نسخ الصورة).
  Future<void> _paste() async {
    if (_services == null || _opening) return;
    Uint8List? bytes;
    try {
      bytes = await NativeBridge.clipboardImage();
    } catch (e) {
      debugPrint('Clipboard read failed: $e');
    }
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('noClipboardImage'))));
      return;
    }
    await _openImage(bytes);
  }

  Future<void> _push(Widget page) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) setState(() {});
  }

  void _openHistory() {
    final s = _services;
    if (s?.data == null) return;
    _push(HistoryPage(data: s!.data!, classes: s.classifier.classes, info: s.info, lang: widget.lang, onRescan: s.rescan));
  }

  void _openGarden() {
    final s = _services;
    if (s == null) return;
    _push(GardenPage(services: s, lang: widget.lang));
  }

  void _openReminders() {
    final s = _services;
    if (s?.data == null) return;
    _push(RemindersPage(data: s!.data!, services: s, lang: widget.lang));
  }

  void _showSupported() {
    final services = _services;
    if (services == null) return;
    // نجمّع الأصناف حسب النبتة، بنفس الترتيب
    final byPlant = <String, List<PlantClass>>{};
    for (final c in services.classifier.classes) {
      byPlant.putIfAbsent(c.plantId, () => []).add(c);
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        // SelectionArea: الكلام بينحدد وبينسخ (ضغطة مطوّلة على اسم المرض)
        builder: (context, controller) => SelectionArea(
          child: ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text(t('supported'), style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(t('supportedIntro')),
              const SizedBox(height: 12),
              for (final entry in byPlant.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.eco_outlined),
                  title: Text(entry.value.first.plantName(widget.lang)),
                  // كل مرض كبسة: بتفتح صور Google لورقة هالمرض (للمقارنة مع ورقتك)
                  subtitle: Wrap(
                    spacing: 6,
                    runSpacing: 0,
                    children: [
                      for (final c in entry.value)
                        ActionChip(
                          avatar: const Icon(Icons.image_search, size: 16),
                          label: Text(c.diseaseName(widget.lang)),
                          visualDensity: VisualDensity.compact,
                          tooltip: googleImagesQuery(c),
                          onPressed: () => openGoogleImages(context, c, widget.lang),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _showSplash => !_minSplashDone || (_services == null && !_modelFailed);

  @override
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // رجعنا من الخلفية: ممكن يكون صار يوم جديد، فمنحدّث الإشعارات
    if (state == AppLifecycleState.resumed) CareNotifications.sync(_services?.data, widget.lang);
  }

  @override
  Widget build(BuildContext context) {
    // الإشعارات بتتحدّث بعد كل تغيير (بتنبعت لـ Android بس إذا الخطة تغيّرت)
    WidgetsBinding.instance.addPostFrameCallback((_) => CareNotifications.sync(_services?.data, widget.lang));
    // شاشة البداية لحد ما يجهز الموديل، وبعدين الشاشة الرئيسية بتظهر تدريجياً
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: _showSplash
          ? SplashView(
              key: const ValueKey('splash'),
              title: t('appTitle'),
              status: t('loadingModel'),
              tagline: t('splashTagline'),
            )
          : KeyedSubtree(key: const ValueKey('home'), child: _buildHome(context)),
    );
  }

  String get _greeting {
    final h = clockNow().hour;
    return t(h < 12 ? 'greetMorning' : (h < 18 ? 'greetAfternoon' : 'greetEvening'));
  }

  Widget _buildHome(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = _services;
    final ready = s != null;
    final data = s?.data;
    final now = clockNow();
    // كل الأرقام بتنحسب من الداتابيز هلق (ما في عدّادات محفوظة)
    DashboardStats? stats;
    try {
      stats = data?.stats.dashboard();
    } catch (e) {
      debugPrint('Stats failed: $e');
    }
    final healthyPlants = stats?.healthyPlants ?? 0;
    final sickPlants = stats?.plantsWithActiveDiagnoses ?? 0;
    final checked = healthyPlants + sickPlants;
    final due = data?.reminders.dueWithin(2, now) ?? const <Reminder>[];
    final recent = stats?.recentScans ?? const <Scan>[];
    final season = seasonOf(now);
    FarmProfile? farm;
    try {
      farm = data?.farm.get();
    } catch (e) {
      debugPrint('Farm read failed: $e');
    }

    return Scaffold(
      body: NatureBackground(
        child: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              // العنوان
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(farm == null ? _greeting : '$_greeting${widget.lang == 'ar' ? '،' : ','} ${farm.farmerName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant)),
                        const SizedBox(height: 2),
                        Text(t('homeHeadline'), style: theme.textTheme.headlineMedium),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('farmButton'),
                    icon: const Icon(Icons.agriculture_outlined),
                    tooltip: t('farmProfile'),
                    onPressed: data != null ? _openFarm : null,
                  ),
                  NotificationBell(data: data, lang: widget.lang),
                  IconButton(
                    icon: const Icon(Icons.history),
                    tooltip: t('history'),
                    onPressed: data != null ? _openHistory : null,
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.translate),
                    tooltip: t('language'),
                    initialValue: widget.lang,
                    onSelected: widget.onLanguageChanged,
                    itemBuilder: (context) => [
                      for (final l in supportedLangs) PopupMenuItem(value: l, child: Text(langNames[l]!)),
                    ],
                  ),
                ],
              ),
              if (s?.sync != null) ...[
                const SizedBox(height: 8),
                // المزامنة السحابية: الحالة، آخر مزامنة، التغييرات المستنية
                Align(alignment: AlignmentDirectional.centerStart, child: SyncIndicator(sync: s!.sync!, lang: widget.lang)),
              ],
              const SizedBox(height: 16),

              // صحة الحديقة
              Glass(
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(16)),
                      child: Icon(Icons.spa, color: scheme.onPrimaryContainer),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t('gardenHealth'), style: theme.textTheme.labelLarge),
                          const SizedBox(height: 2),
                          Text(
                            checked == 0
                                ? t('gardenSummaryEmpty')
                                : t('gardenSummary').replaceAll('{h}', '$healthyPlants').replaceAll('{d}', '$sickPlants'),
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (checked > 0)
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: CircularProgressIndicator(
                          value: healthyPlants / checked,
                          strokeWidth: 6,
                          strokeCap: StrokeCap.round,
                          color: StatusColors.healthy(theme.brightness),
                          backgroundColor: StatusColors.disease(theme.brightness).withValues(alpha: 0.3),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // المزرعة لسا ما تجهّزت
              if (data != null && farm == null) ...[
                Card(
                  color: scheme.primaryContainer,
                  child: ListTile(
                    key: const Key('farmSetupCard'),
                    leading: Icon(Icons.agriculture, color: scheme.onPrimaryContainer),
                    title: Text(t('farmSetupTitle'), style: TextStyle(color: scheme.onPrimaryContainer)),
                    subtitle: Text(t('farmSetupSub'), style: TextStyle(color: scheme.onPrimaryContainer)),
                    trailing: Icon(Icons.chevron_right, color: scheme.onPrimaryContainer),
                    onTap: _openFarmSetup,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_modelFailed) Notice(icon: Icons.error_outline, text: t('loadError'), color: scheme.error),

              // الأزرار السريعة: افحص نبتة (كبير)، حديقتي، التذكيرات
              _ScanHero(title: t('scanPlant'), subtitle: t('scanPlantSub'), onTap: ready ? _scan : null),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _QuickAction(
                      icon: Icons.local_florist_outlined,
                      title: t('myGarden'),
                      subtitle: t('myGardenSub').replaceAll('{n}', '${stats?.totalPlants ?? 0}'),
                      onTap: ready ? _openGarden : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _QuickAction(
                      icon: Icons.notifications_active_outlined,
                      title: t('reminders'),
                      subtitle: t('remindersSub').replaceAll('{n}', '${due.length}'),
                      badge: due.any((r) => r.daysLeft(now) <= 0),
                      onTap: data != null ? _openReminders : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: ready ? _pickGallery : null,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: Text(t('gallery')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: ready ? _paste : null,
                      icon: const Icon(Icons.content_paste),
                      label: Text(t('paste'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),

              // العناية الجاية
              if (due.isNotEmpty && s != null) ...[
                SectionTitle(t('upcomingCare'), action: t('seeAll'), onAction: _openReminders),
                for (final r in due.take(3))
                  ReminderTile(
                    reminder: r,
                    services: s,
                    lang: widget.lang,
                    onDone: () {
                      data!.reminders.markDone(r);
                      setState(() {});
                    },
                  ),
              ],

              // آخر الفحوصات
              SectionTitle(
                t('recentScans'),
                action: recent.isEmpty ? null : t('seeAll'),
                onAction: _openHistory,
              ),
              if (recent.isEmpty || s == null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Icon(Icons.eco_outlined, color: scheme.primary, size: 32),
                        const SizedBox(width: 14),
                        Expanded(child: Text(t('gardenSummaryEmpty'), style: TextStyle(color: scheme.onSurfaceVariant))),
                      ],
                    ),
                  ),
                )
              else
                SizedBox(
                  height: 178,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recent.length,
                    separatorBuilder: (context, i) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => _RecentCard(record: recent[i], services: s, lang: widget.lang),
                  ),
                ),

              // نظرة عالحديقة: إحصائيات من الداتابيز
              if (stats != null && stats.totalScans > 0) ...[
                SectionTitle(t('dashboard')),
                DashboardCard(stats: stats, services: s!, lang: widget.lang),
              ],

              // نصيحة الموسم
              SectionTitle(t('seasonalTip')),
              _SeasonCard(season: season, title: t(season.name), tip: seasonalTipFor(now, widget.lang)),

              const SizedBox(height: 16),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: ready ? _showSupported : null,
                  icon: const Icon(Icons.info_outline),
                  label: Text(t('supported')),
                ),
              ),
              Text(t('disclaimer'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

/// زر "افحص نبتة" الكبير.
class _ScanHero extends StatelessWidget {
  const _ScanHero({required this.title, required this.subtitle, required this.onTap});

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: onTap == null
                ? [Colors.grey.shade500, Colors.grey.shade600]
                : const [Color(0xFF43A047), Color(0xFF1B5E20)],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              PositionedDirectional(
                end: -18,
                bottom: -24,
                child: Icon(Icons.eco, size: 150, color: Colors.white.withValues(alpha: 0.12)),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.headlineSmall?.copyWith(color: Colors.white)),
                          const SizedBox(height: 4),
                          Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70)),
                        ],
                      ),
                    ),
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      child: const Icon(Icons.center_focus_strong, color: Colors.white, size: 30),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Badge(
                isLabelVisible: badge,
                smallSize: 10,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: scheme.onSecondaryContainer),
                ),
              ),
              const SizedBox(height: 12),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({required this.record, required this.services, required this.lang});

  final Scan record;
  final AppServices services;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preds = predictionsOf(record, services.classesById);
    final best = preds.isEmpty ? null : preds.first;
    final healthy = best?.cls.healthy ?? false;
    final color = healthy ? StatusColors.healthy(theme.brightness) : StatusColors.disease(theme.brightness);
    final data = services.data!;
    return SizedBox(
      width: 140,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: best == null
              ? null
              : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => ScanDetailPage(
                        scan: record,
                        predictions: preds,
                        data: data,
                        info: services.info,
                        lang: lang,
                        onRescan: services.rescan,
                      ),
                    ),
                  ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: StoredImage(data: data, path: record.imagePath, width: double.infinity),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      best?.cls.diseaseName(lang) ?? record.diseaseName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${best?.cls.plantName(lang) ?? ''} · ${percent(record.confidence)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SeasonCard extends StatelessWidget {
  const _SeasonCard({required this.season, required this.title, required this.tip});

  final Season season;
  final String title;
  final String tip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (IconData icon, Color a, Color b) = switch (season) {
      Season.spring => (Icons.local_florist, const Color(0xFFA5D6A7), const Color(0xFFF8BBD0)),
      Season.summer => (Icons.wb_sunny, const Color(0xFFFFE082), const Color(0xFFA5D6A7)),
      Season.autumn => (Icons.forest, const Color(0xFFFFCC80), const Color(0xFFBCAAA4)),
      Season.winter => (Icons.ac_unit, const Color(0xFFB3E5FC), const Color(0xFFC5CAE9)),
    };
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [a.withValues(alpha: dark ? 0.25 : 0.6), b.withValues(alpha: dark ? 0.2 : 0.5)],
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: dark ? 0.12 : 0.6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: dark ? Colors.white : const Color(0xFF33691E)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(tip, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// الإحصائيات: عدد النباتات والفحوصات، السليمة واللي بدها علاج، العلاج، الصحة مع الوقت وأكتر المشاكل.
class DashboardCard extends StatelessWidget {
  const DashboardCard({super.key, required this.stats, required this.services, required this.lang});

  final DashboardStats stats;
  final AppServices services;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final b = theme.brightness;
    Widget tile(String key, int n, Color color) => SizedBox(
          width: 96,
          child: Column(
            children: [
              Text('$n', style: theme.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w800)),
              Text(tr(lang, key), textAlign: TextAlign.center, style: theme.textTheme.labelSmall),
            ],
          ),
        );
    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceAround,
            runSpacing: 12,
            children: [
              tile('statPlants', stats.totalPlants, scheme.primary),
              tile('statScans', stats.totalScans, scheme.primary),
              tile('statHealthy', stats.healthyPlants, StatusColors.healthy(b)),
              tile('statSick', stats.plantsWithActiveDiagnoses, StatusColors.disease(b)),
              tile('statActiveTreatments', stats.activeTreatments, StatusColors.warning(b)),
              tile('statCompletedTreatments', stats.completedTreatments, StatusColors.healthy(b)),
            ],
          ),
          if (stats.healthTrend.length > 1) ...[
            const SizedBox(height: 16),
            Text(tr(lang, 'healthTrend'), style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            SizedBox(height: 80, child: HealthChart(points: [for (final d in stats.healthTrend) d.avgHealth])),
          ],
          if (stats.diseaseFrequency.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(tr(lang, 'commonDiseases'), style: theme.textTheme.labelLarge),
            for (final d in stats.diseaseFrequency)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(services.classesById[d.diseaseName]?.label(lang) ?? d.diseaseName,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    Text('${d.count}', style: theme.textTheme.titleSmall),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// نصايح الموسم للشاشة الرئيسية (مواسم نصف الكرة الشمالي، متل سوريا ولبنان وتركيا).

enum Season { spring, summer, autumn, winter }

Season seasonOf(DateTime d) => switch (d.month) {
      3 || 4 || 5 => Season.spring,
      6 || 7 || 8 => Season.summer,
      9 || 10 || 11 => Season.autumn,
      _ => Season.winter,
    };

const Map<Season, Map<String, List<String>>> seasonalTips = {
  Season.spring: {
    'en': [
      'New leaves are tender: check them weekly for spots and aphids.',
      'Start feeding with a balanced fertilizer as growth picks up.',
      'Space new seedlings well so air can move between them.',
    ],
    'ar': [
      'الأوراق الجديدة طرية: افحصها كل أسبوع إذا فيها بقع أو من.',
      'بلّش سمّد بسماد متوازن لما النمو يقوى.',
      'باعد بين الشتلات الجديدة ليتحرك الهوا بيناتها.',
    ],
    'tr': [
      'Yeni yapraklar hassastır: her hafta leke ve yaprak biti açısından kontrol edin.',
      'Büyüme hızlanınca dengeli bir gübreyle beslemeye başlayın.',
      'Aralarında hava dolaşsın diye yeni fideleri geniş aralıklarla dikin.',
    ],
  },
  Season.summer: {
    'en': [
      'Water early in the morning at the base; wet leaves at night invite fungus.',
      'Hot, dry weeks favour spider mites: look under the leaves.',
      'Mulch the soil to keep roots cool and stop soil splashing onto leaves.',
    ],
    'ar': [
      'اسقِ الصبح بكير عند القاعدة؛ الأوراق المبلولة بالليل بتجيب الفطريات.',
      'الأسابيع الحامية والناشفة بتناسب الحلم: شوف تحت الأوراق.',
      'غطّي التربة لتضل الجذور باردة ولتما يطرطش التراب عالأوراق.',
    ],
    'tr': [
      'Sabah erkenden dibine sulayın; geceleri ıslak kalan yapraklar mantarı davet eder.',
      'Sıcak ve kuru haftalar kırmızı örümceği sever: yaprakların altına bakın.',
      'Kökleri serin tutmak ve toprağın yapraklara sıçramasını önlemek için malç kullanın.',
    ],
  },
  Season.autumn: {
    'en': [
      'Rake up fallen leaves: many diseases spend the winter on them.',
      'Cut back on fertilizer so plants can harden before the cold.',
      'Cool, wet nights bring blight and mildew: keep an eye on tomatoes and potatoes.',
    ],
    'ar': [
      'لمّ الأوراق اللي وقعت: أمراض كتير بتقضي الشتا عليها.',
      'خفّف السماد لتقوى النباتات قبل البرد.',
      'الليالي الباردة والرطبة بتجيب اللفحة والبياض: انتبه عالبندورة والبطاطا.',
    ],
    'tr': [
      'Dökülen yaprakları toplayın: birçok hastalık kışı onların üzerinde geçirir.',
      'Bitkiler soğuktan önce sertleşebilsin diye gübreyi azaltın.',
      'Serin ve nemli geceler yanıklık ve külleme getirir: domates ve patateslere dikkat edin.',
    ],
  },
  Season.winter: {
    'en': [
      'Water indoor plants less often; soggy soil rots roots in winter.',
      'Prune fruit trees while they are dormant and remove infected branches.',
      'Clean pots and tools now, before the spring planting.',
    ],
    'ar': [
      'خفّف سقاية نباتات البيت؛ التربة المبلولة كتير بتعفّن الجذور بالشتا.',
      'قلّم الأشجار المثمرة وهي نايمة، وشيل الأغصان المصابة.',
      'نضّف القصاري والأدوات هلق، قبل زراعة الربيع.',
    ],
    'tr': [
      'İç mekân bitkilerini daha seyrek sulayın; kışın çamurlu toprak kökleri çürütür.',
      'Meyve ağaçlarını dinlenme dönemindeyken budayın ve enfekte dalları kesin.',
      'İlkbahar dikiminden önce saksıları ve aletleri şimdi temizleyin.',
    ],
  },
};

/// نصيحة اليوم: بتتغيّر كل يوم ضمن نصايح الموسم.
String seasonalTipFor(DateTime d, String lang) {
  final tips = seasonalTips[seasonOf(d)]!;
  final list = tips[lang] ?? tips['en']!;
  final day = DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(d.year)).inDays;
  return list[day % list.length];
}

// خطوات علاج سريعة حسب نوع المرض: طبيعي وكيميائي، بالثلاث لغات.
// عامة عن قصد (حسب النوع مش حسب المرض)، ونصايح المرض نفسه موجودة بـ disease_info.json.

/// نوع المرض (من disease_info.json) → طبيعي/كيميائي → لغة → خطوات.
const Map<String, Map<String, Map<String, List<String>>>> treatments = {
  'fungus': {
    'natural': {
      'en': [
        'Remove infected leaves and throw them away; do not compost them.',
        'Water at the base in the morning so the leaves dry quickly.',
        'Spray neem oil or a baking-soda solution (1 teaspoon per litre with a few drops of soap) every 7–10 days.',
      ],
      'ar': [
        'شيل الأوراق المصابة وكبّها بالزبالة، لا تحطها بالسماد.',
        'اسقِ عند قاعدة النبتة الصبح لتنشف الأوراق بسرعة.',
        'رش زيت النيم أو محلول بيكربونات الصودا (معلقة صغيرة لكل ليتر مع كم نقطة صابون) كل 7–10 أيام.',
      ],
      'tr': [
        'Enfekte yaprakları koparıp atın; kompost yapmayın.',
        'Yaprakların çabuk kuruması için sabahları bitkinin dibine sulayın.',
        'Her 7–10 günde bir neem yağı ya da karbonat çözeltisi (litre başına 1 çay kaşığı ve birkaç damla sabun) püskürtün.',
      ],
    },
    'chemical': {
      'en': [
        'Use a fungicide registered for this crop (for example copper, sulfur, mancozeb or chlorothalonil).',
        'Start at the first signs and repeat at the interval on the label.',
        'Rotate between active ingredients so the fungus does not become resistant.',
      ],
      'ar': [
        'استعمل مبيد فطري مسجّل لهالمحصول (مثل النحاس، الكبريت، المانكوزيب أو الكلوروثالونيل).',
        'بلّش من أول ما تبيّن الأعراض، وعيد الرش حسب المدة المكتوبة عالعبوة.',
        'بدّل بين المواد الفعالة لتما يصير الفطر مقاوم.',
      ],
      'tr': [
        'Bu ürün için ruhsatlı bir fungisit kullanın (örneğin bakır, kükürt, mankozeb veya klorotalonil).',
        'İlk belirtilerde başlayın ve etikette yazan aralıklarla tekrarlayın.',
        'Mantarın direnç kazanmaması için etken maddeleri dönüşümlü kullanın.',
      ],
    },
  },
  'oomycete': {
    'natural': {
      'en': [
        'Remove infected leaves at once, and pull out badly infected plants.',
        'Avoid wetting the leaves, improve air flow, and do not work among wet plants.',
        'Mulch the soil so rain does not splash it onto the leaves.',
      ],
      'ar': [
        'شيل الأوراق المصابة فوراً، واقلع النباتات اللي إصابتها قوية.',
        'لا تبلّل الأوراق، خلّي الهوا يتحرك منيح، ولا تشتغل بين النباتات وهي مبلولة.',
        'غطّي التربة (ملش) لتما المطر يطرطش التراب عالأوراق.',
      ],
      'tr': [
        'Enfekte yaprakları hemen koparın, ağır enfekte bitkileri sökün.',
        'Yaprakları ıslatmayın, hava akışını artırın ve bitkiler ıslakken aralarında çalışmayın.',
        'Yağmurun toprağı yapraklara sıçratmaması için toprağı malçlayın.',
      ],
    },
    'chemical': {
      'en': [
        'Copper-based fungicides help protect the healthy leaves.',
        'In serious outbreaks, use a product registered against blight or downy mildew, following the label.',
        'Spray before rainy periods: these products protect healthy tissue, they do not heal infected leaves.',
      ],
      'ar': [
        'المبيدات النحاسية بتساعد تحمي الأوراق السليمة.',
        'إذا الإصابة قوية، استعمل مبيد مسجّل ضد اللفحة أو البياض الزغبي، وحسب تعليمات العبوة.',
        'رش قبل فترات المطر: هالمبيدات بتحمي السليم، وما بتشفي الأوراق المصابة.',
      ],
      'tr': [
        'Bakır bazlı fungisitler sağlıklı yaprakları korumaya yardımcı olur.',
        'Ciddi salgınlarda, mildiyö veya yanıklığa karşı ruhsatlı bir ürünü etikete uyarak kullanın.',
        'Yağmurlu dönemlerden önce ilaçlayın: bu ürünler sağlıklı dokuyu korur, enfekte yaprakları iyileştirmez.',
      ],
    },
  },
  'bacteria': {
    'natural': {
      'en': [
        'Remove infected leaves and clean your tools between plants.',
        'Keep the leaves dry and do not handle the plants when they are wet.',
        'Rotate crops and use clean, certified seed next season.',
      ],
      'ar': [
        'شيل الأوراق المصابة، ونضّف أدواتك بين نبتة والتانية.',
        'خلّي الأوراق ناشفة، ولا تلمس النباتات وهي مبلولة.',
        'بدّل المحصول بالأرض، واستعمل بذار نضيف ومعتمد بالموسم الجاي.',
      ],
      'tr': [
        'Enfekte yaprakları koparın ve aletlerinizi bitkiler arasında temizleyin.',
        'Yaprakları kuru tutun, bitkiler ıslakken onlara dokunmayın.',
        'Ekim nöbeti uygulayın ve gelecek sezon temiz, sertifikalı tohum kullanın.',
      ],
    },
    'chemical': {
      'en': [
        'Copper-based sprays can slow the spread to healthy leaves.',
        'Apply early and after rain, following the label.',
        'Sprays do not cure infected leaves, so combine them with removing those leaves.',
      ],
      'ar': [
        'الرش بالنحاس بيبطّئ انتشار المرض عالأوراق السليمة.',
        'رش بكير وبعد المطر، حسب تعليمات العبوة.',
        'الرش ما بيشفي الأوراق المصابة، فلازم كمان تشيلها.',
      ],
      'tr': [
        'Bakır bazlı ilaçlar hastalığın sağlıklı yapraklara yayılmasını yavaşlatabilir.',
        'Etikete uyarak erken dönemde ve yağmurdan sonra uygulayın.',
        'İlaçlar enfekte yaprakları iyileştirmez; bu yaprakları koparmakla birlikte uygulayın.',
      ],
    },
  },
  'virus': {
    'natural': {
      'en': [
        'There is no cure: remove and destroy infected plants to protect the others.',
        'Control the insects that spread it (whiteflies, aphids) with sticky traps, insect nets, or insecticidal soap.',
        'Wash your hands and tools, and remove weeds around the plants.',
      ],
      'ar': [
        'ما في علاج: اقلع النباتات المصابة وأتلفها لتحمي الباقي.',
        'كافح الحشرات اللي بتنقله (الذبابة البيضا، المن) بالمصايد اللاصقة، الشبك، أو الصابون الزراعي.',
        'اغسل إيديك وأدواتك، وشيل الأعشاب الضارة حوالين النباتات.',
      ],
      'tr': [
        'Tedavisi yoktur: diğerlerini korumak için enfekte bitkileri söküp imha edin.',
        'Virüsü taşıyan böcekleri (beyaz sinek, yaprak biti) yapışkan tuzaklar, böcek tülü veya böcek sabunuyla kontrol edin.',
        'Ellerinizi ve aletlerinizi yıkayın, bitkilerin çevresindeki yabani otları temizleyin.',
      ],
    },
    'chemical': {
      'en': [
        'No chemical cures a plant virus.',
        'An insecticide registered against whiteflies or aphids can reduce the spread; rotate products.',
        'Choose resistant varieties next season.',
      ],
      'ar': [
        'ما في أي مبيد بيشفي فيروس النبات.',
        'مبيد حشري مسجّل ضد الذبابة البيضا أو المن بيخفف الانتشار؛ بدّل بين المبيدات.',
        'اختار أصناف مقاومة بالموسم الجاي.',
      ],
      'tr': [
        'Hiçbir kimyasal bitki virüsünü tedavi etmez.',
        'Beyaz sinek veya yaprak bitine karşı ruhsatlı bir insektisit yayılmayı azaltabilir; ürünleri dönüşümlü kullanın.',
        'Gelecek sezon dayanıklı çeşitler seçin.',
      ],
    },
  },
  'pest': {
    'natural': {
      'en': [
        'Spray the undersides of the leaves with a strong jet of water every few days.',
        'Use insecticidal soap or neem oil, covering the undersides well.',
        'Keep the plant well watered: mites love hot, dry, dusty conditions.',
      ],
      'ar': [
        'رش تحت الأوراق بمي قوية كل كم يوم.',
        'استعمل الصابون الزراعي أو زيت النيم، وغطّي تحت الأوراق منيح.',
        'خلّي النبتة مسقية منيح: الحلم بيحب الحر والنشفان والغبرة.',
      ],
      'tr': [
        'Birkaç günde bir yaprakların alt yüzeyine güçlü bir su jeti püskürtün.',
        'Alt yüzeyleri iyice kaplayarak böcek sabunu veya neem yağı kullanın.',
        'Bitkiyi iyi sulayın: akarlar sıcak, kuru ve tozlu ortamı sever.',
      ],
    },
    'chemical': {
      'en': [
        'Use a miticide (acaricide) registered for this crop; ordinary insecticides often do not work on mites.',
        'Repeat as the label says, to catch newly hatched mites.',
        'Rotate products to avoid resistance and to protect helpful predatory mites.',
      ],
      'ar': [
        'استعمل مبيد أكاروسي مسجّل لهالمحصول؛ المبيدات الحشرية العادية غالباً ما بتأثر عالحلم.',
        'عيد الرش حسب العبوة، لتلحق الحلم اللي فقس جديد.',
        'بدّل بين المبيدات لتما يصير مقاوم، ولتحمي الحلم المفترس المفيد.',
      ],
      'tr': [
        'Bu ürün için ruhsatlı bir akarisit kullanın; sıradan insektisitler akarlarda çoğu zaman işe yaramaz.',
        'Yeni çıkan akarları da yakalamak için etikette yazdığı gibi tekrarlayın.',
        'Direnci önlemek ve faydalı avcı akarları korumak için ürünleri dönüşümlü kullanın.',
      ],
    },
  },
};

/// خطوات [kind] ("natural" أو "chemical") لنوع المرض [type]، أو قائمة فاضية (مثلاً للسليمة).
List<String> treatmentSteps(String type, String kind, String lang) {
  final byLang = treatments[type]?[kind];
  if (byLang == null) return const [];
  return byLang[lang] ?? byLang['en'] ?? const [];
}

[English](README.md) | [العربية](README.ar.md) | **Türkçe**

# 🌿 Bitki Doktoru (Plant Doctor)

**Derin öğrenme tabanlı bitki hastalığı teşhisi ve bahçe yönetimi; Android ve Windows'ta, tamamen çevrim dışı çalışır.**

Bitirme çalışması, Sakarya Uygulamalı Bilimler Üniversitesi, Teknoloji Fakültesi, Bilgisayar Mühendisliği Bölümü (2026).
Ahmad Al Sahmarany · Hasan Ifreitekh. Danışman: Dr. Öğr. Üyesi A F M Suaib Akhter

![Mimari](docs/images/architecture.jpg)

## Öne çıkanlar

- **MobileNetV2 ile transfer öğrenme**: 38 sınıf / 14 bitki türü, ilk model: **%96,99 test doğruluğu**, makro F1 0,964 (PlantVillage, 8.146 test görüntüsü).
- **Güncel model (iki uygulamada da kullanılan):** aynı PlantVillage test kümesinde %96,11 (makro F1 0,950), PlantDoc tarla fotoğraflarında **%59,6** (bitki türü: %79,1).
- **Gerçek tarla fotoğrafları:** PlantDoc ile ince ayar, tarla fotoğraflarındaki doğruluğu %31,6'dan **%60,0**'a çıkardı (bitki türü: %60,0 → %80,4). Yalnızca tür etiketiyle kullanılan iNaturalist fotoğraflarıyla yapılan ikinci ince ayar, eğitimde kullanılmayan 407 iNaturalist fotoğrafında tür doğruluğunu %38,6'dan %67,6'ya çıkardı; PlantDoc sınıf doğruluğu hemen hemen aynı kaldı (225 görüntüde bir görüntü fark).
- **Cihaz üzerinde çıkarım**: Android'de TensorFlow Lite, Windows'ta Keras; teşhis için internet gerekmez.
- **Yaprak denetleyicisi**, **Grad-CAM** açıklamaları, isteğe bağlı otomatik yakınlaştırma, elle bölge seçimi, çok fotoğraflı oylama.
- **Bahçe yönetimi:** bitkiler, tedavi planları, akıllı hatırlatıcılar, ilerleme takibi, istatistikler, grafikler ve PDF raporlar.
- İki uygulama arasında isteğe bağlı Supabase projesiyle **yerel öncelikli eşitleme** (yalnızca anon anahtar + satır düzeyinde güvenlik).

| Masaüstü (Windows) | Mobil (Android) |
|---|---|
| ![Teşhis](docs/images/desktop_diagnose.jpg) | ![Ana ekran](docs/images/phone_home.jpg) ![Tarama](docs/images/phone_scan.jpg) |
| ![Pano](docs/images/desktop_dashboard.jpg) | ![Termal](docs/images/phone_thermal.jpg) ![Bahçem](docs/images/phone_garden.jpg) |

## Depo yapısı

| Klasör | İçerik |
|---|---|
| [`mobile/`](mobile) | Flutter / Dart Android uygulaması (`assets/plant_disease.tflite` modeli, SQLite, canlı kamera taraması, termal görünüm) |
| [`desktop/`](desktop) | Python uygulaması (Gradio arayüzü, TensorFlow/Keras, WSL2'de çalışır), eğitim not defteri, ince ayar ve değerlendirme betikleri, testler |
| [`launcher/`](launcher) | `Plant Doctor.exe` dosyasını oluşturan C# başlatıcı (masaüstü uygulamasını WSL'de başlatır ve tarayıcıda açar) |
| [`docs/`](docs) | Bitirme raporu (PDF/DOCX) ve sunum |

## Çalıştırma

- **Masaüstü:** [`desktop/README.md`](desktop/README.md) dosyasına bakın (WSL2 + Ubuntu 24.04, `pip install -r requirements.txt`, `python app.py`). Ardından başlatıcıyı [`launcher/build.bat`](launcher/build.bat) ile derleyin.
- **Mobil:** `cd mobile && flutter pub get && flutter run` (veya `flutter build apk --release`).
- **Bulut eşitlemesi (isteğe bağlı):** [`mobile/SYNC.md`](mobile/SYNC.md) dosyasına bakın. `mobile/supabase/migrations/*.sql` dosyalarını kendi Supabase projenize uygulayın ve uygulamaya projenin URL'sini ve **anon** anahtarını girin. Bu depoda ve derlenmiş uygulamalarda hiçbir anahtar bulunmaz.

## Veri setleri (dahil değildir)

- [PlantVillage](https://github.com/spMohanty/PlantVillage-Dataset): 54.305 laboratuvar görüntüsü, 38 sınıf.
- [PlantDoc](https://github.com/pratikkayal/PlantDoc-Dataset): gerçek tarla fotoğrafları; ince ayar ve gerçek ortam değerlendirmesi için kullanıldı.
- [iNaturalist](https://www.inaturalist.org): yalnızca tür etiketiyle kullanılan tarla fotoğrafları; bkz. [`desktop/TRAINING_DATA.md`](desktop/TRAINING_DATA.md).

Yeniden eğitmek veya değerlendirmek için bunları `desktop/PlantVillage-Dataset/` ve `desktop/PlantDoc-Dataset/` klasörlerine koyun.

## Testler

Sürümler ve kurulum: [`desktop/TEST_ENVIRONMENT.md`](desktop/TEST_ENVIRONMENT.md).

```bash
cd desktop && python -m unittest tests.test_plant_data tests.test_desktop   # 56 test
cd mobile && flutter test                                                    # 104 test (3'ü eşitleme sunucusu gerektirir, atlanır)
```

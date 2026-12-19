**English** | [العربية](README.ar.md) | [Türkçe](README.tr.md)

# 🌿 Plant Doctor (Bitki Doktoru)

**Deep-learning plant disease diagnosis and garden management — Android + Windows, fully offline.**

Graduation project — Sakarya University of Applied Sciences, Faculty of Technology, Computer Engineering (2026).
Ahmad Al Sahmarany · Hasan Ifreitekh — Supervisor: Dr. Öğr. Üyesi A F M Suaib Akhter

![Architecture](docs/images/architecture.jpg)

## Highlights

- **MobileNetV2 transfer learning**, 38 classes / 14 plant species, first model: **96.99 % test accuracy**, macro F1 0.964 (PlantVillage, 8,146 test images).
- **Current model (used in both apps):** 96.11 % on the same PlantVillage test set (macro F1 0.950) and **59.6 %** on PlantDoc field photos (plant species: 79.1 %).
- **Real-world photos:** fine-tuning on PlantDoc raised accuracy on field photos from 31.6 % to **60.0 %** (plant species: 60.0 % → 80.4 %). A second fine-tuning with iNaturalist photos, used as species-only labels, raised species accuracy on 407 held-out iNaturalist photos from 38.6 % to 67.6 %, with PlantDoc class accuracy almost unchanged (one image of 225).
- **On-device inference** — TensorFlow Lite on Android, Keras on Windows; no internet needed for diagnosis.
- **Leaf detector**, **Grad-CAM** explanations, optional auto-zoom, manual region selection, multi-photo voting.
- **Garden management:** plants, treatment plans, smart reminders, progress tracking, statistics, charts and PDF reports.
- **Local-first sync** between the two apps through an optional Supabase project (anon key + row-level security only).

| Desktop (Windows) | Mobile (Android) |
|---|---|
| ![Diagnosis](docs/images/desktop_diagnose.jpg) | ![Home](docs/images/phone_home.jpg) ![Scan](docs/images/phone_scan.jpg) |
| ![Dashboard](docs/images/desktop_dashboard.jpg) | ![Thermal](docs/images/phone_thermal.jpg) ![Garden](docs/images/phone_garden.jpg) |

## Repository layout

| Folder | Contents |
|---|---|
| [`mobile/`](mobile) | Flutter / Dart Android app (`assets/plant_disease.tflite` model, SQLite, live camera scan, thermal view) |
| [`desktop/`](desktop) | Python app (Gradio UI, TensorFlow/Keras, runs in WSL2), training notebook, fine-tuning and evaluation scripts, tests |
| [`launcher/`](launcher) | C# launcher that builds `Plant Doctor.exe` (starts the desktop app in WSL and opens it in the browser) |
| [`docs/`](docs) | Graduation report (PDF/DOCX, Turkish) and presentation |

## Running

- **Desktop:** see [`desktop/README.md`](desktop/README.md) (WSL2 + Ubuntu 24.04, `pip install -r requirements.txt`, `python app.py`). Then build the launcher with [`launcher/build.bat`](launcher/build.bat).
- **Mobile:** `cd mobile && flutter pub get && flutter run` (or `flutter build apk --release`).
- **Cloud sync (optional):** see [`mobile/SYNC.md`](mobile/SYNC.md). Apply `mobile/supabase/migrations/*.sql` to your own Supabase project and enter its URL and **anon** key in the app. No keys are stored in this repository or in the builds.

## Datasets (not included)

- [PlantVillage](https://github.com/spMohanty/PlantVillage-Dataset) — 54,305 lab images, 38 classes.
- [PlantDoc](https://github.com/pratikkayal/PlantDoc-Dataset) — real field photos, used for fine-tuning and real-world evaluation.
- [iNaturalist](https://www.inaturalist.org) — field photos used with species labels only; see [`desktop/TRAINING_DATA.md`](desktop/TRAINING_DATA.md).

Place them as `desktop/PlantVillage-Dataset/` and `desktop/PlantDoc-Dataset/` to retrain or re-evaluate.

## Tests

Versions and setup: [`desktop/TEST_ENVIRONMENT.md`](desktop/TEST_ENVIRONMENT.md).

```bash
cd desktop && python -m unittest tests.test_plant_data tests.test_desktop   # 56 tests
cd mobile && flutter test                                                    # 104 tests (3 need a sync server and are skipped)
```

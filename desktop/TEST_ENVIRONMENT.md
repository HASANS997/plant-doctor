# Test environment

Where every number in the report comes from, and how to run it again.

## Machine

| | |
|---|---|
| CPU | Intel Core i7-13650HX, 20 threads |
| GPU | NVIDIA GeForce RTX 3050 Laptop, 6 GB, driver 617.71 |
| Windows | Windows 11 Pro |
| Linux | Ubuntu 24.04 on WSL2, kernel 6.18.58.1, 11 GB RAM for WSL |
| Phone | Samsung Galaxy S24 Ultra (on-device times only) |

## Versions

| Part | Version | Pinned in |
|---|---|---|
| Python | 3.12.3 | - |
| TensorFlow / Keras | 2.21.0 / 3.15.1 | `requirements.txt` |
| NumPy, OpenCV, pandas, scikit-learn ... | see file | `requirements.txt` (direct), `tests/requirements-lock.txt` (all 174) |
| Flutter / Dart | 3.47.4 / 3.13.3 | packages in `mobile/pubspec.lock` |
| PostgreSQL / PostgREST (local Supabase for tests) | 16.2 / 16.5 | `tests/requirements-supabase-local.txt` |

## Commands

```bash
cd ~/plant-disease
python3 -m venv .venv && source .venv/bin/activate   # activating is needed for the GPU
pip install -r requirements.txt                      # or tests/requirements-lock.txt for the exact set
```

| What | Command | Needs |
|---|---|---|
| Desktop data and UI tests | `python -m unittest tests.test_plant_data tests.test_desktop` | CPU |
| Sync tests | `python -m unittest tests.test_cloud_sync` | local PostgreSQL + PostgREST |
| Phone and computer sync together | `bash tests/run_cloud_interop.sh` | the same, and Flutter |
| Phone tests | `flutter analyze` and `flutter test` in `mobile/` | Flutter |
| iNaturalist label experiment | `python label_noise_ablation.py --train`, then `CUDA_VISIBLE_DEVICES=-1 python label_noise_ablation.py --eval` | GPU for training, CPU for evaluation |
| TFLite size, accuracy, time | `python benchmark_tflite.py --build --accuracy --time` | CPU, nothing else running |
| Auto-zoom significance | `CUDA_VISIBLE_DEVICES=-1 python eval_significance.py --models plant_disease_model_v2_plantdoc.keras plant_disease_model.keras` | CPU |

## What is local and what is real

- The report numbers were computed on the **CPU**. On the GPU one PlantDoc photo out of 225 sits exactly on the edge and can change
  class, so an accuracy can move by 0.4 points.
- The sync tests use a **local** PostgreSQL and PostgREST with the same SQL migrations (`db/cloud`). They do not prove
  anything about a particular Supabase project: run the migrations there first.
- Times measured on the computer (TFLite on x86 CPU) are only for comparing models with each other. Phone times come from the
  phone.
- Datasets are not in the repository: PlantVillage, PlantDoc and the iNaturalist photos must be downloaded (see
  `TRAINING_DATA.md`).

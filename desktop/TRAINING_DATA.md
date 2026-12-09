# Training data: real field photos

The current model (`plant_disease_model.keras`) was fine-tuned on:

- PlantVillage (lab photos) and PlantDoc (field photos), as before (`finetune_plantdoc.py`).
- Synthetic photos: PlantVillage leaves cut out and placed on real PlantDoc backgrounds (`finetune_cherry.py`).
- 1554 real leaf photos from iNaturalist, research-grade observations (`inat_download.py`, `inat_filter.py`).

| Species | Photos |
|---|---|
| Prunus avium | 468 |
| Rubus idaeus | 247 |
| Vaccinium corymbosum | 229 |
| Vitis vinifera | 207 |
| Prunus persica | 146 |
| Solanum lycopersicum | 136 |
| Malus domestica | 121 |

| License | Photos |
|---|---|
| CC-BY-NC | 1158 |
| CC-BY | 294 |
| CC0 | 75 |
| CC-BY-SA | 27 |

Each photo keeps its own license; the photographer and source of every photo are in `inat_training_credits.json`.
CC-BY-NC photos may only be used for non-commercial purposes. The photos themselves are not included in this repository.

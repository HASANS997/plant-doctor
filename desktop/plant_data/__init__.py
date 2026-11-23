"""
طبقة البيانات المشتركة بين Plant Doctor على الكمبيوتر وعلى الموبايل: نفس الجداول (db/migrations)،
نفس تعريف الكيانات (db/entities.json) ونفس الإحصائيات (db/stats_queries.json).

    from plant_data import PlantDoctorDb
    pd = PlantDoctorDb.open("plant_data_store")
    pd.plants.all(), pd.scans.all(), pd.stats.dashboard() ...

    python -m plant_data check plant_data_store        # فحص الداتابيز والصور
    python -m plant_data merge plant_data_store OTHER  # دمج نسخة تانية (مثلاً من الموبايل)
"""
from .entities import *  # noqa: F401,F403
from .repository import FILE_NAME, PlantDoctorDb
from .schema import SchemaSpec, ValidationError, load_migrations, validate_row
from .sync import merge_from

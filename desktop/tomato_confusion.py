import collections, json, os
os.environ["TF_CPP_MIN_LOG_LEVEL"]="3"
import numpy as np, finetune_plantdoc as F, keras
classes=json.load(open("class_names.json")); idx={c:i for i,c in enumerate(classes)}
m=keras.models.load_model("plant_disease_model.keras")
short=lambda c:c.replace("Tomato___","").replace("Tomato_","")[:22]
for name,items in (("PlantDoc test (real)",F.plantdoc_test("PlantDoc-Dataset",idx)),):
    items=[(p,y) for p,y in items if classes[y].startswith("Tomato")]
    x,y=F.load_all(items,224); p=m.predict(x.astype(np.float32),verbose=0).argmax(1)
    print("\n==",name)
    for c in sorted(set(y)):
        k=y==c; cnt=collections.Counter(short(classes[i]) for i in p[k])
        print(f"  {short(classes[c]):22s} n={k.sum():2d} ok={cnt[short(classes[c])]/k.sum():4.0%}  {cnt.most_common(3)}")
# PlantDoc train counts
tr=F.plantdoc_files("PlantDoc-Dataset","train",idx)
print("\nPlantDoc train counts:",{short(classes[c]):n for c,n in collections.Counter(y for _,y in tr).items() if classes[c].startswith("Tomato")})

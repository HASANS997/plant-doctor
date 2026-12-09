import collections, csv, json, os, sys
import numpy as np
os.environ["TF_CPP_MIN_LOG_LEVEL"]="3"
import finetune_plantdoc as F
import keras
classes=json.load(open("class_names.json")); idx={c:i for i,c in enumerate(classes)}
model=keras.models.load_model(sys.argv[1] if len(sys.argv)>1 else "plant_disease_model.keras")
S=model.input_shape[1]
plant=lambda c:c.split("___")[0]
def run(name, items):
    x,y=F.load_all(items,S); p=model.predict(x.astype(np.float32),batch_size=64,verbose=0).argmax(1)
    return name,y,p
sets=[]
pd=F.plantdoc_test("PlantDoc-Dataset",idx)
sets.append(run("PlantDoc test",pd))
_,pv=F.plantvillage_split("PlantVillage-Dataset/raw/color")
sets.append(run("PlantVillage test (tomato+grape)",[(a,b) for a,b in pv if plant(classes[b]) in ("Tomato","Grape")]))
for f,lab in [("vitis","Grape___healthy"),("solanum","Tomato___healthy")]:
    d="iNaturalist-others/"+f
    sel=[r for r in csv.DictReader(open(d+"/selected.csv")) if r["split"]=="test"]
    sets.append(run("iNat "+f,[(d+"/images/"+r["file"],idx[lab]) for r in sel]))
B,S_="Tomato___Bacterial_spot","Tomato___Septoria_leaf_spot"
for name,y,p in sets:
    print("\n==",name,"n=",len(y))
    for t in (B,S_):
        m=y==idx[t]
        if m.sum()==0: continue
        c=collections.Counter(classes[i] for i in p[m])
        print(f"  {t}: n={m.sum()} correct={c[t]/m.sum():.0%}  ->",c.most_common(4))
    for a,b in [("Grape","Tomato"),("Tomato","Grape")]:
        m=np.array([plant(classes[i])==a for i in y])
        if m.sum()==0: continue
        wrong=sum(plant(classes[i])==b for i in p[m])
        print(f"  {a} leaves called {b}: {wrong}/{m.sum()} ({wrong/m.sum():.0%})")

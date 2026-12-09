"""
بينزّل صور ورق الكرز من iNaturalist (ملاحظات research grade) مع مصدر ورخصة وصاحب كل صورة (credits.csv).

    python inat_download.py --out iNaturalist-cherry
"""
import argparse
import csv
import json
import os
import time
import urllib.request

API = "https://api.inaturalist.org/v1/observations"
UA = {"User-Agent": "plant-disease-research-script/1.0"}
TAXA = {61964: "Prunus avium", 68763: "Prunus cerasus"}
# ورق أخضر، أو بلا زهر ولا ثمر (يعني الصورة غالباً للورق)
FILTERS = [(36, 38), (12, 21)]
LICENSES = "cc0,cc-by,cc-by-sa,cc-by-nc"


def get(url):
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def observations(taxon, term, value):
    id_above = 0
    while True:
        url = (f"{API}?taxon_id={taxon}&quality_grade=research&photo_license={LICENSES}"
               f"&term_id={term}&term_value_id={value}&per_page=200&order_by=id&order=asc&id_above={id_above}")
        res = json.loads(get(url))["results"]
        if not res:
            return
        yield from res
        id_above = res[-1]["id"]
        time.sleep(1.2)  # iNaturalist بيطلب طلب وحدة بالثانية تقريباً


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="iNaturalist-cherry")
    ap.add_argument("--size", default="large", choices=["medium", "large"])
    ap.add_argument("--taxon", action="append", default=None,
                    help="id=الاسم (ممكن أكتر من وحدة)، الافتراضي الكرز")
    ap.add_argument("--max-photos", type=int, default=0, help="أكتر شي هالقد صورة (0 = كلها)")
    ap.add_argument("--existing-only", action="store_true", help="ما بينزّل شي جديد: بس بيكتب credits.csv للصور الموجودة")
    args = ap.parse_args()
    img_dir = os.path.join(args.out, "images")
    os.makedirs(img_dir, exist_ok=True)
    ok_lic = set(LICENSES.split(","))
    seen, rows = set(), []
    taxa = dict((int(t.split("=")[0]), t.split("=", 1)[1]) for t in args.taxon) if args.taxon else TAXA
    for taxon, name in taxa.items():
        for term, value in FILTERS:
            if args.max_photos and len(rows) >= args.max_photos:
                break
            for o in observations(taxon, term, value):
                if args.max_photos and len(rows) >= args.max_photos:
                    break
                if o["id"] in seen:
                    continue
                seen.add(o["id"])
                for p in o.get("photos", []):
                    lic = (p.get("license_code") or "").lower()
                    if lic not in ok_lic:
                        continue
                    rows.append({"file": f"{o['id']}_{p['id']}.jpg", "observation": f"https://www.inaturalist.org/observations/{o['id']}",
                                 "photo_id": p["id"], "license": lic, "attribution": p.get("attribution", ""),
                                 "taxon": name, "url": p["url"].replace("/square.", f"/{args.size}.")})
        print(f"{name}: {len(seen)} ملاحظة لحد هلق، {len(rows)} صورة")
    done = 0
    for r in rows:
        path = os.path.join(img_dir, r["file"])
        if args.existing_only and not os.path.exists(path):
            r["file"] = ""
            continue
        if not os.path.exists(path):
            try:
                data = get(r["url"])
                with open(path, "wb") as f:
                    f.write(data)
            except Exception as e:
                print(f"⚠️ {r['url']}: {e}")
                r["file"] = ""
                continue
            time.sleep(0.2)
        done += 1
        if done % 100 == 0:
            print(f"  {done}/{len(rows)}")
    rows = [r for r in rows if r["file"]]
    with open(os.path.join(args.out, "credits.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    with open(os.path.join(args.out, "README.txt"), "w", encoding="utf-8") as f:
        f.write(f"Leaf photos from iNaturalist (research-grade observations of {', '.join(taxa.values())}).\n"
                "Each photo keeps its own license (CC0, CC-BY, CC-BY-SA or CC-BY-NC) and attribution: see credits.csv.\n"
                "CC-BY-NC photos: non-commercial use only.\n")
    print(f"✅ {len(rows)} صورة بـ {img_dir}")


if __name__ == "__main__":
    main()

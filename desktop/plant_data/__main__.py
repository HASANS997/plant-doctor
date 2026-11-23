"""python -m plant_data check|stats|merge — أدوات صغيرة للداتابيز المشتركة."""
import argparse
import json
import sys

from . import PlantDoctorDb, merge_from


def main():
    ap = argparse.ArgumentParser(prog="python -m plant_data")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("check", "stats"):
        sub.add_parser(name).add_argument("data", help="مجلد البيانات (فيه plant_doctor.db و images/)")
    m = sub.add_parser("merge", help="دمج نسخة تانية بهالنسخة")
    m.add_argument("data")
    m.add_argument("other", help="مجلد النسخة التانية (فيه plant_doctor.db و images/)")
    args = ap.parse_args()

    pd = PlantDoctorDb.open(args.data)
    try:
        if args.cmd == "check":
            problems = pd.integrity_problems()
            print("\n".join(problems) or "ok")
            sys.exit(1 if any(not p.startswith("missing image") for p in problems) else 0)
        if args.cmd == "stats":
            st = pd.stats.dashboard()
            st["recent_scans"] = [s.scan_id for s in st["recent_scans"]]
            print(json.dumps(st, indent=1, ensure_ascii=False))
        if args.cmd == "merge":
            print(json.dumps(merge_from(pd, args.other)))
    finally:
        pd.close()


if __name__ == "__main__":
    main()

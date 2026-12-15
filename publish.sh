#!/usr/bin/env bash
# Copies the latest project files into this repo, checks for secrets, then commits and pushes.
# Run through publish.bat (double-click). Usage: publish.sh "message" [--dry-run]
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
MOBILE_SRC="/c/Users/Owner/AndroidStudioProjects/plant_doctor"
DESKTOP_SRC="~/plant-disease"            # inside WSL (Ubuntu-24.04)
LAUNCHER_SRC="/c/Users/Owner/Downloads/PlantDoctorLauncher"
DOCS_SRC="/c/Users/Owner/Downloads/war2"
MSG="${1:-}"
DRY=0; [ "${2:-}" = "--dry-run" ] && DRY=1
[ -z "$MSG" ] && MSG="Update $(date '+%Y-%m-%d %H:%M')"

cd "$REPO"
fail() { echo; echo "XX  $1"; echo "    Nothing was uploaded."; exit 1; }
git diff --quiet HEAD -- || fail "The repo has uncommitted edits made by hand. Commit or discard them first."

echo "==> 1/4 Copying the mobile app"
[ -d "$MOBILE_SRC/lib" ] || fail "Mobile project not found: $MOBILE_SRC"
rm -rf mobile && mkdir mobile
( cd "$MOBILE_SRC" && tar cf - --exclude=./build --exclude=./.dart_tool --exclude=./.idea --exclude='*.iml' \
    --exclude=./android/local.properties --exclude=./.flutter-plugins-dependencies --exclude=./android/.gradle \
    --exclude=./android/app/.cxx --exclude='*.jks' --exclude='*.keystore' --exclude=key.properties . ) | tar xf - -C mobile

echo "==> 2/4 Copying the desktop app (WSL)"
rm -rf desktop && mkdir desktop
MSYS_NO_PATHCONV=1 wsl.exe -d Ubuntu-24.04 -- bash -c "cd $DESKTOP_SRC && tar cf - --exclude=__pycache__ \
    *.py *.json *.md requirements.txt plant_disease_detection.ipynb plant_disease_model.keras plant_data tests db" \
    | tar xf - -C desktop
[ -f desktop/app.py ] || fail "Desktop project could not be copied from WSL ($DESKTOP_SRC)."

echo "==> 3/4 Copying the launcher and documents"
rm -rf launcher && mkdir launcher
cp "$LAUNCHER_SRC"/PlantDoctorLauncher.cs "$LAUNCHER_SRC"/build.bat "$LAUNCHER_SRC"/plant_doctor.ico "$LAUNCHER_SRC"/splash.png launcher/
for f in Bitki_Doktoru_Bitirme_Raporu_v2.pdf Bitki_Doktoru_Bitirme_Raporu_v2.docx \
         Bitki_Doktoru_Bitirme_Raporu_v3.pdf Bitki_Doktoru_Bitirme_Raporu_v3.docx Bitki_Doktoru_Sunum.pdf; do
  [ -f "$DOCS_SRC/$f" ] && cp "$DOCS_SRC/$f" docs/
done

echo "==> 4/4 Safety checks"
# local settings files that hold Supabase keys must never be in the repo
bad=$(find mobile desktop launcher \( -name 'sync_config.json' -o -name 'sync_session.json' -o -name '.env*' \
      -o -name '*.jks' -o -name '*.keystore' -o -name 'key.properties' \) | head -5)
[ -z "$bad" ] || fail "Secret/settings files found: $bad"
# real keys or tokens inside any text file (notebook images are skipped)
hits=$(grep -rIlE "eyJhbGci|[a-z0-9]{20}\.supabase\.co|sb_(publishable|secret)_[A-Za-z0-9_-]{6,}|ghp_[A-Za-z0-9]{20}|github_pat_|AKIA[0-9A-Z]{12}" \
       --exclude='*.ipynb' mobile desktop launcher || true)
[ -z "$hits" ] || fail "Possible key or token in: $hits"
big=$(find . -path ./.git -prune -o -type f -size +95M -print)
[ -z "$big" ] || fail "File too big for GitHub (over 95 MB): $big"

git add -A
if git diff --cached --quiet; then
  echo; echo "OK  No changes since the last upload. Nothing to publish."; exit 0
fi
echo; echo "Changed files:"; git diff --cached --stat | tail -25

if [ $DRY -eq 1 ]; then
  git reset -q; git checkout -q -- . ; git clean -fdq -- mobile desktop launcher docs
  echo; echo "OK  Dry run only: nothing was committed or uploaded."; exit 0
fi

git commit -q -m "$MSG"
git push -q
echo; echo "OK  Uploaded to GitHub: $(git log --oneline -1)"
echo "    https://github.com/HASANS997/plant-doctor"

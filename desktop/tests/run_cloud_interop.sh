#!/usr/bin/env bash
# اختبار المزامنة السحابية بين الموبايل (كود Dart تبع الـ APK، عن طريق flutter test على ويندوز) والكمبيوتر
# (plant_data بـ WSL)، على نفس الحساب ونفس سيرفر Supabase. بيشتغل من Git Bash على ويندوز:
#
#   bash //wsl.localhost/Ubuntu-24.04/home/owner/plant-disease/tests/run_cloud_interop.sh [URL ANON_KEY]
#
# بدون URL: سيرفر الاختبار المحلي (tests/supabase_local.py لازم يكون شغّال)، ومنه منقطع الإنترنت
# (الملف .sync_test/offline) للسيناريو 6. مع مشروع Supabase حقيقي، سيناريو 6 بيحتاج تقطع الإنترنت بإيدك.
set -euo pipefail
export MSYS_NO_PATHCONV=1
APP=${PD_APP:-C:/Users/Owner/AndroidStudioProjects/plant_doctor}
PCDIR=/home/owner/plant-disease
WIN_DIR=$(mktemp -d "${TMPDIR:-/tmp}/pd_cloud_XXXX")
WIN_DIR=$(cygpath -m "$WIN_DIR")
WSL_DIR=$(wsl.exe -d Ubuntu-24.04 -- wslpath -u "$WIN_DIR" | tr -d '\r')
INFO=$(wsl.exe -d Ubuntu-24.04 -- cat $PCDIR/.sync_test/local_supabase.json 2>/dev/null | tr -d '\r' || true)
URL=${1:-$(echo "$INFO" | sed 's/.*"supabase_url": "\([^"]*\)".*/\1/')}
KEY=${2:-$(echo "$INFO" | sed 's/.*"anon_key": "\([^"]*\)".*/\1/')}
EMAIL="interop-$(date +%s)@test.local"
PASS="pw-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
printf '{"url": "%s", "anon_key": "%s", "email": "%s", "password": "%s"}' "$URL" "$KEY" "$EMAIL" "$PASS" > "$WIN_DIR/state.json"
echo "work dir: $WIN_DIR"

phone() { (cd "$APP" && PD_CLOUD_DIR="$WIN_DIR" PD_CLOUD_STEP=$1 flutter test test/cloud_interop_test.dart -r compact 2>&1 | tail -3); grep -q "phone $1: ok" "$WIN_DIR/log.txt" || { echo "phone $1 FAILED"; cat "$WIN_DIR/log.txt"; exit 1; }; }
pc() { wsl.exe -d Ubuntu-24.04 -- bash -c "cd $PCDIR && .venv/bin/python tests/cloud_interop.py $WSL_DIR $1" || { echo "pc $1 FAILED"; cat "$WIN_DIR/log.txt"; exit 1; }; }
offline() { wsl.exe -d Ubuntu-24.04 -- bash -c "$1 $PCDIR/.sync_test/offline"; }

phone phone_1
pc pc_1
phone phone_2
offline touch
phone phone_3
offline "rm -f"
phone phone_4
pc pc_2
phone phone_5
pc pc_3
phone phone_6
pc pc_4
phone phone_7
phone phone_8
pc pc_5
phone phone_9
pc pc_6
phone phone_10
pc pc_7
phone phone_11
echo "ALL STEPS PASSED"
cat "$WIN_DIR/log.txt"

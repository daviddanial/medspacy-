#!/usr/bin/env bash
# Fix 12 — build the WEB app (iPhone / any browser) for one brand.
#
#   scripts/build-web.sh <brand> [output-dir]
#     <brand>       folder under brands/ (e.g. bet)
#     [output-dir]  where to put the finished web app (default: build/web). The API serves it at /app/
#                   when WEB_APP_DIR points to this folder (docker: infra/web-app/current; the parent
#                   folder infra/web-app is mounted read-only, so the swap below is seen by the container).
#
# Needs: Flutter (same version as the Android build), bash, sed. No internet needed after `flutter pub get`
# (CanvasKit, fonts and sqlite3.wasm are bundled: nothing is loaded from Google's CDNs).
set -euo pipefail

BRAND="${1:?usage: scripts/build-web.sh <brand> [output-dir]}"
OUT="${2:-build/web}"
cd "$(dirname "$0")/.."
ENVF="brands/$BRAND/brand.env"
[ -f "$ENVF" ] || { echo "no $ENVF" >&2; exit 1; }

# --- 1. read KEY="value" lines from brand.env (comments after the value are ignored) --------------
declare -A B
while IFS= read -r line; do
  if [[ "$line" =~ ^([A-Z_]+)=\"([^\"]*)\" ]]; then B[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"; fi
done < "$ENVF"
APP_NAME="${B[APP_NAME]:-Moving Ops}"
APP_SHORT="${B[APP_SHORT]:-$APP_NAME}"
PRIMARY="${B[BRAND_PRIMARY]:-#26405A}"
PAPER="${B[BRAND_PAPER]:-#F0E7DD}"

DEFINES=(--dart-define=ENV=prod --dart-define="COMPANY_NAME=$APP_NAME")
for k in BRAND_PRIMARY BRAND_ACCENT BRAND_POSITIVE BRAND_NEGATIVE BRAND_PAPER MAP_TILE_URL; do
  [ -n "${B[$k]:-}" ] && DEFINES+=(--dart-define="$k=${B[$k]}")
done
# API_BASE_URL is NOT passed: the web app calls the server it was opened from (same address).

# --- 2. brand icons -> web/ ----------------------------------------------------------------------
if [ -d "brands/$BRAND/web" ]; then
  mkdir -p web/icons
  cp brands/"$BRAND"/web/Icon-*.png brands/"$BRAND"/web/apple-touch-icon.png brands/"$BRAND"/web/splash-logo.png web/icons/
  cp brands/"$BRAND"/web/favicon.png web/favicon.png
else
  echo "warning: brands/$BRAND/web/ missing — run: python3 brands/make_web_icons.py $BRAND (needs Pillow)" >&2
fi
# the company logo shown in the app (login screen, menu); without it the app shows a truck icon
[ -f "brands/$BRAND/logo.png" ] && cp "brands/$BRAND/logo.png" assets/branding/logo.png

# --- 3. SQLite for the browser (offline queue) ---------------------------------------------------
flutter pub get
[ -f web/sqlite3.wasm ] || dart run sqflite_common_ffi_web:setup --force

# --- 4. build -----------------------------------------------------------------------------------
flutter build web --release --base-href /app/ --no-web-resources-cdn --no-wasm-dry-run "${DEFINES[@]}"

# --- 5. name + colours into index.html / manifest.json ------------------------------------------
esc() { printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'; }
for f in build/web/index.html build/web/manifest.json; do
  sed -i -e "s|__APP_NAME__|$(esc "$APP_NAME")|g" -e "s|__APP_SHORT__|$(esc "$APP_SHORT")|g" \
         -e "s|__THEME_COLOR__|$PRIMARY|g" -e "s|__PAPER_COLOR__|$PAPER|g" "$f"
done
# debug symbol files are not needed on the server
find build/web -name '*.symbols' -delete
rm -f build/web/flutter.js.map

# --- 6. publish -----------------------------------------------------------------------------------
if [ "$OUT" != "build/web" ]; then
  mkdir -p "$OUT"
  # copy to a temp folder next to OUT, then swap the folders (renames: phones never get half a build).
  # Docker: mount OUT's PARENT folder — a bind mount of OUT itself would keep showing the old folder.
  TMP="$OUT.new.$$"; rm -rf "$TMP"; cp -r build/web "$TMP"
  rm -rf "$OUT.old"; [ -d "$OUT" ] && mv "$OUT" "$OUT.old"; mv "$TMP" "$OUT"; rm -rf "$OUT.old"
fi
echo "web app built for '$APP_NAME' -> $OUT  (open https://<your server>/app/)"

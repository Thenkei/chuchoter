#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_ICON="$ROOT_DIR/Sources/ChuchoterApp/Resources/icon.svg"
ASSET_CATALOG="$ROOT_DIR/Sources/ChuchoterApp/Resources/Assets.xcassets"
APP_ICON_SET="$ASSET_CATALOG/AppIcon.appiconset"
STATUS_ICON_SET="$ASSET_CATALOG/AppStatusIcon.imageset"
HUD_ICON_SET="$ASSET_CATALOG/AppHUDIcon.imageset"

if [[ ! -f "$SOURCE_ICON" ]]; then
  echo "Missing source icon: $SOURCE_ICON" >&2
  exit 1
fi

mkdir -p "$APP_ICON_SET" "$STATUS_ICON_SET" "$HUD_ICON_SET"

cat > "$ASSET_CATALOG/Contents.json" <<'EOF'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF

render_png() {
  local size="$1"
  local output="$2"
  sips -s format png -z "$size" "$size" "$SOURCE_ICON" --out "$output" >/dev/null
}

write_app_icon_contents() {
  cat > "$APP_ICON_SET/Contents.json" <<'EOF'
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF
}

write_status_contents() {
  cat > "$STATUS_ICON_SET/Contents.json" <<'EOF'
{
  "images" : [
    { "filename" : "status.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "status@2x.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  },
  "properties" : {
    "template-rendering-intent" : "template"
  }
}
EOF
}

write_hud_contents() {
  cat > "$HUD_ICON_SET/Contents.json" <<'EOF'
{
  "images" : [
    { "filename" : "hud.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "hud@2x.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
EOF
}

render_png 16 "$APP_ICON_SET/icon_16x16.png"
render_png 32 "$APP_ICON_SET/icon_16x16@2x.png"
render_png 32 "$APP_ICON_SET/icon_32x32.png"
render_png 64 "$APP_ICON_SET/icon_32x32@2x.png"
render_png 128 "$APP_ICON_SET/icon_128x128.png"
render_png 256 "$APP_ICON_SET/icon_128x128@2x.png"
render_png 256 "$APP_ICON_SET/icon_256x256.png"
render_png 512 "$APP_ICON_SET/icon_256x256@2x.png"
render_png 512 "$APP_ICON_SET/icon_512x512.png"
render_png 1024 "$APP_ICON_SET/icon_512x512@2x.png"
render_png 18 "$STATUS_ICON_SET/status.png"
render_png 36 "$STATUS_ICON_SET/status@2x.png"
render_png 56 "$HUD_ICON_SET/hud.png"
render_png 112 "$HUD_ICON_SET/hud@2x.png"

write_app_icon_contents
write_status_contents
write_hud_contents

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WEB="${TAPPY_WEB_ROOT:-$ROOT/../tappy-web}"
SRC="$ROOT/logo.png"
if [[ ! -f "$SRC" ]]; then
  SRC="$ROOT/logo.jpeg"
fi
TMP="$ROOT/.icon-build"
ICONSET="$TMP/AppIcon.iconset"
AT="$(printf '@')"

mkdir -p "$ICONSET" "$ROOT/Resources" "$WEB/public"

# Make corner background transparent (JPEG/PNG gray canvas → alpha).
python3 - "$SRC" "$TMP/icon-transparent.png" <<'PY'
import sys
from collections import deque
from PIL import Image

src, dst = sys.argv[1], sys.argv[2]
im = Image.open(src).convert("RGBA").resize((1024, 1024), Image.Resampling.LANCZOS)
w, h = im.size
px = im.load()

def near_gray_bg(rgb, seed, tol=20):
    r, g, b, a = rgb
    sr, sg, sb, _ = seed
    return (
        a > 0
        and abs(r - sr) <= tol
        and abs(g - sg) <= tol
        and abs(b - sb) <= tol
        and max(r, g, b) - min(r, g, b) <= 14
    )

seeds = [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3)]
visited = [[False] * h for _ in range(w)]
q = deque()
for x, y in seeds:
    seed = px[x, y]
    if near_gray_bg(seed, seed, tol=24):
        q.append((x, y, seed))
        visited[x][y] = True

while q:
    x, y, seed = q.popleft()
    if near_gray_bg(px[x, y], seed, tol=20):
        px[x, y] = (0, 0, 0, 0)
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < w and 0 <= ny < h and not visited[nx][ny]:
                visited[nx][ny] = True
                q.append((nx, ny, seed))

# Trim empty margins so the mark fills menu-bar / favicon canvases.
bbox = im.getbbox()
if bbox:
    im = im.crop(bbox)
im.save(dst)
print(f"transparent master → {dst} size={im.size}")
PY

ICON="$TMP/icon-transparent.png"

make_png() {
  local size="$1"
  local name="$2"
  magick "$ICON" -background none -resize "${size}x${size}" PNG32:"$ICONSET/$name"
}

make_png 16   "icon_16x16.png"
make_png 32   "icon_16x16${AT}2x.png"
make_png 32   "icon_32x32.png"
make_png 64   "icon_32x32${AT}2x.png"
make_png 128  "icon_128x128.png"
make_png 256  "icon_128x128${AT}2x.png"
make_png 256  "icon_256x256.png"
make_png 512  "icon_256x256${AT}2x.png"
make_png 512  "icon_512x512.png"
make_png 1024 "icon_512x512${AT}2x.png"

iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"

# Menu bar: monochrome template glyph (system tints it like other status icons).
python3 - "$ROOT/Resources" <<'PY'
from pathlib import Path
import sys
from PIL import Image, ImageDraw, ImageFilter

out_dir = Path(sys.argv[1])

def make_template(size: int) -> Image.Image:
    s = size * 8
    mask = Image.new("L", (s, s), 0)
    d = ImageDraw.Draw(mask)
    m = int(s * 0.05)
    x0, y0, x1, y1 = m, m, s - m - 1, s - m - 1
    r = int(s * 0.22)
    d.rounded_rectangle([x0, y0, x1, y1], radius=r, fill=255)
    scoop_w = (x1 - x0) * 0.52
    scoop_h = (y1 - y0) * 0.28
    cx = (x0 + x1) / 2
    d.ellipse(
        [cx - scoop_w / 2, y1 - scoop_h * 0.25, cx + scoop_w / 2, y1 + scoop_h],
        fill=0,
    )
    tcx, tcy = s / 2, s / 2 - s * 0.03
    outer_r, hole_r, dot_r = s * 0.20, s * 0.125, s * 0.085
    d.ellipse([tcx - outer_r, tcy - outer_r, tcx + outer_r, tcy + outer_r], fill=255)
    d.ellipse([tcx - hole_r, tcy - hole_r, tcx + hole_r, tcy + hole_r], fill=0)
    d.ellipse([tcx - dot_r, tcy - dot_r, tcx + dot_r, tcy + dot_r], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(radius=max(1, s * 0.008)))
    mask = mask.resize((size, size), Image.Resampling.LANCZOS)
    alpha = mask.point(lambda p: 255 if p > 140 else (int(p * 1.4) if p > 40 else 0))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out.paste((0, 0, 0, 255), (0, 0), alpha)
    return out

for size, name in [(18, "StatusBarIcon.png"), (36, "StatusBarIcon@2x.png")]:
    path = out_dir / name
    make_template(size).save(path)
    print("template", path.name)
PY

cp "$ICON" "$ROOT/Resources/AppIcon.png"
cp "$ICON" "$WEB/public/logo.png"
magick "$ICON" -background none -resize 32x32 PNG32:"$WEB/public/favicon-32x32.png"
magick "$ICON" -background none -resize 16x16 PNG32:"$WEB/public/favicon-16x16.png"
magick "$ICON" -background none -resize 180x180 PNG32:"$WEB/public/apple-touch-icon.png"
magick "$ICON" -background none -resize 192x192 PNG32:"$WEB/public/logo-192.png"
magick "$ICON" -background none -resize 512x512 PNG32:"$WEB/public/logo-512.png"
magick "$ICON" -background none -define icon:auto-resize=16,32,48 "$WEB/public/favicon.ico"

echo "Generated:"
ls -la "$ROOT/Resources"
file "$ROOT/Resources/StatusBarIcon.png"

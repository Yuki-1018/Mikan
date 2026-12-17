#!/bin/sh
# Icons are stored as base64 text in the repository; decode before building.
set -eu
cd "$(dirname -- "$0")/.."
for f in Resources/Icon-*.png.b64 Resources/mikan-test.3dsx.b64; do
    out=${f%.b64}
    if [ ! -f "$out" ]; then
        base64 -d "$f" > "$out" 2>/dev/null || base64 -D -i "$f" -o "$out"
    fi
done
echo "icons decoded"

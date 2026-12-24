#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build/airscan-test"
PORT=28132
OUT="$BUILD/out"
mkdir -p "$BUILD/swift" "$OUT"

clang -Wall -Wextra -Werror -mmacosx-version-min=13.0 \
  -c "$ROOT/scanner/bonjour-local.c" -o "$BUILD/bonjour-local.o"
cp "$ROOT/scanner/m1132-escl.swift" "$BUILD/main.swift"
xcrun swiftc -module-cache-path "$BUILD/swift" -swift-version 5 -O \
  -target arm64-apple-macos13.0 "$BUILD/main.swift" "$BUILD/bonjour-local.o" \
  -framework IOUSBHost -framework CoreGraphics -framework ImageIO -framework Network \
  -o "$BUILD/m1132-escl"
xcrun swiftc -module-cache-path "$BUILD/swift" -swift-version 5 \
  -target arm64-apple-macos13.0 "$ROOT/tests/test_scanner_discovery.swift" \
  -framework ImageCaptureCore -o "$BUILD/test-scanner-discovery"

"$BUILD/m1132-escl" --port "$PORT" --simulate >"$BUILD/service.log" 2>&1 &
SERVICE_PID=$!
cleanup() {
  kill "$SERVICE_PID" >/dev/null 2>&1 || true
  wait "$SERVICE_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

READY=0
for _ in {1..50}; do
  if curl -fsS "http://127.0.0.1:$PORT/eSCL/ScannerCapabilities" -o "$BUILD/capabilities.xml" 2>/dev/null; then
    READY=1
    break
  fi
  sleep 0.1
done
[[ "$READY" == 1 ]] || { cat "$BUILD/service.log" >&2; exit 1; }
curl -fsS "http://127.0.0.1:$PORT/eSCL/ScannerStatus" -o "$BUILD/status.xml"
python3 - "$BUILD/capabilities.xml" "$BUILD/status.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

caps = ET.parse(sys.argv[1]).getroot()
status = ET.parse(sys.argv[2]).getroot()
local = lambda node: node.tag.rsplit("}", 1)[-1]
values = {local(node): (node.text or "") for node in caps.iter()}
assert values["MaxWidth"] == "2550"
assert values["MaxHeight"] == "3508"
assert values["SerialNumber"].startswith("M1132-")
assert values["UUID"] == "4d313133-3200-4e61-b769-766561726d36"
formats = {node.text for node in caps.iter() if local(node) == "DocumentFormatExt"}
assert formats == {"image/jpeg", "image/png", "application/pdf"}
assert any(local(node) == "State" and node.text == "Idle" for node in status.iter())
PY

BAD_XML='<scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"><scan:XResolution>150</scan:XResolution></scan:ScanSettings>'
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -H 'Content-Type: text/xml' \
  --data-binary "$BAD_XML" "http://127.0.0.1:$PORT/eSCL/ScanJobs")"
[[ "$CODE" == 400 ]]

cat >"$BUILD/ScanSettings.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03">
  <scan:XResolution>1200</scan:XResolution><scan:YResolution>1200</scan:YResolution>
  <scan:ColorMode>RGB24</scan:ColorMode><scan:XOffset>0</scan:XOffset>
  <scan:YOffset>0</scan:YOffset><scan:Width>300</scan:Width><scan:Height>300</scan:Height>
</scan:ScanSettings>
XML
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -H 'Content-Type: text/xml' \
  --data-binary "@$BUILD/ScanSettings.xml" "http://127.0.0.1:$PORT/eSCL/ScanJobs")"
[[ "$CODE" == 400 ]]

for format in image/png application/pdf; do
  extension=png
  [[ "$format" == application/pdf ]] && extension=pdf
  cat >"$BUILD/ScanSettings-$extension.xml" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03">
  <scan:XResolution>150</scan:XResolution><scan:YResolution>150</scan:YResolution>
  <scan:ColorMode>Grayscale8</scan:ColorMode><scan:XOffset>0</scan:XOffset>
  <scan:YOffset>0</scan:YOffset><scan:Width>300</scan:Width><scan:Height>300</scan:Height>
  <scan:DocumentFormatExt>$format</scan:DocumentFormatExt>
</scan:ScanSettings>
XML
  code="$(curl -sS -D "$BUILD/headers-$extension.txt" -o /dev/null -w '%{http_code}' \
    -H 'Content-Type: text/xml' --data-binary "@$BUILD/ScanSettings-$extension.xml" \
    "http://127.0.0.1:$PORT/eSCL/ScanJobs")"
  [[ "$code" == 201 ]]
  location="$(awk 'tolower($1)=="location:" {gsub("\\r", "", $2); print $2}' "$BUILD/headers-$extension.txt")"
  [[ "$location" == /eSCL/ScanJobs/* ]]
  curl -fsS "http://127.0.0.1:$PORT$location/NextDocument" -o "$BUILD/test.$extension"
  [[ "$(curl -sS -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT$location/NextDocument")" == 404 ]]
done
python3 - "$BUILD/test.png" "$BUILD/test.pdf" <<'PY'
import sys
assert open(sys.argv[1], "rb").read(8) == b"\x89PNG\r\n\x1a\n"
assert open(sys.argv[2], "rb").read(5) == b"%PDF-"
PY

rm -f "$OUT/m1132-airscan-probe.jpeg"
"$BUILD/test-scanner-discovery" --scan --prototype-test --dpi 150 --mode rgb "$OUT"
[[ -s "$OUT/m1132-airscan-probe.jpeg" ]]
sips -g pixelWidth -g pixelHeight "$OUT/m1132-airscan-probe.jpeg" | grep -Eq 'pixelWidth: 1240'
sips -g pixelWidth -g pixelHeight "$OUT/m1132-airscan-probe.jpeg" | grep -Eq 'pixelHeight: 1754'

echo "Scanner AirScan discovery, HTTP, A4 geometry and ImageCaptureCore transfer passed."

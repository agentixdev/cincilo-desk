#!/usr/bin/env bash
# End-to-end check of "Cincilo Help" (Android) in an emulator on the CI runner:
# install -> open from a session link -> start sharing -> the session sees the app ->
# a controller asks to connect -> the accept prompt appears -> accept -> the
# controller shows the phone's screen.
# Everything captured here is the emulator's screen (a throw-away device), never a
# person's device. Usage: cincilo-android-e2e.sh <apk> <session-code> <accept|decline>
set -uo pipefail
APK="$1"; CODE="$2"; ANSWER="${3:-accept}"
OUT="$PWD/e2e-out"; mkdir -p "$OUT"
PKG=com.cincilo.help
N=0
shot() { N=$((N+1)); adb exec-out screencap -p > "$OUT/$(printf '%02d' $N)-$1.png" 2>/dev/null || true; }
dump() { adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb exec-out cat /sdcard/ui.xml 2>/dev/null > "$OUT/ui.xml"; }
# tap the first node whose text or content-desc matches the (case-insensitive) regex
tap() {
  dump
  local xy
  xy=$(python3 - "$OUT/ui.xml" "$1" <<'PY'
import re, sys
import xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
except Exception:
    sys.exit(0)
rx = re.compile(sys.argv[2], re.I)
for n in root.iter('node'):
    label = (n.get('text') or '') + '\n' + (n.get('content-desc') or '')
    if any(rx.fullmatch(part.strip()) for part in label.split('\n') if part.strip()):
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds') or '')
        if m:
            x1, y1, x2, y2 = map(int, m.groups())
            print((x1 + x2) // 2, (y1 + y2) // 2)
            break
PY
)
  if [ -n "$xy" ]; then echo "tap '$1' at $xy"; adb shell input tap $xy; return 0; fi
  return 1
}
labels() { dump; python3 - "$OUT/ui.xml" <<'PY'
import sys
import xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
except Exception as e:
    print('no ui dump:', e); sys.exit(0)
seen = []
for n in root.iter('node'):
    for v in (n.get('text'), n.get('content-desc')):
        if v and v.strip() and v.strip() not in seen:
            seen.append(v.strip())
print(' | '.join(s.replace('\n', ' / ') for s in seen)[:1500])
PY
}
wait_tap() { # wait_tap <regex> <seconds>
  local end=$(( $(date +%s) + $2 ))
  while [ "$(date +%s)" -lt "$end" ]; do tap "$1" && return 0; sleep 3; done
  echo "::warning::did not find '$1'"; return 1
}

adb install -r "$APK" || { echo "::error::install failed"; exit 1; }
adb shell pm list packages | grep -q "$PKG" || { echo "::error::package $PKG missing"; exit 1; }
# Notification permission (Android 13+) so the sharing notification can show.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS 2>/dev/null || true

echo "== open the app from the session link"
adb shell am start -W -a android.intent.action.VIEW -d "cincilo-help://session/$CODE" "$PKG" | tail -3
sleep 15
shot opened; echo "screen: $(labels)"

echo "== start sharing"
wait_tap 'Start' 40
sleep 4; shot after-start; echo "screen: $(labels)"
# Android's own screen-capture consent (wording differs by version).
for i in 1 2 3 4; do
  tap 'Start now|Allow|Share screen|Start recording|Start sharing|Entire screen|Share entire screen|Next' || break
  sleep 3
done
sleep 6; shot sharing; echo "screen: $(labels)"

echo "== wait for the app to say it is ready"
for i in $(seq 1 20); do
  L=$(labels)
  case "$L" in *"You are ready"*) echo "app says: You are ready"; break;; esac
  sleep 4
done
shot ready; echo "screen: $(labels)"

echo "== read this device's ID (root is available on this emulator image)"
RID=""
for i in 1 2 3 4 5; do
  adb root >/dev/null 2>&1; adb wait-for-device; sleep 3
  RID=$(adb shell "grep -rhs '^id *= *' /data/data/$PKG /data/user/0/$PKG 2>/dev/null" | head -1 | sed -E "s/.*= *'?([0-9A-Za-z]+)'?.*/\1/" | tr -d '\r')
  [ -n "$RID" ] && break
  echo "id not readable yet (adb runs as: $(adb shell id -un | tr -d '\r'))"; sleep 4
done
[ -n "$RID" ] || { echo "::error::could not read the device ID"; adb shell "ls -R /data/data/$PKG | head -40"; exit 1; }
echo "device id has ${#RID} characters"

echo "== controller asks to connect"
mkdir -p ~/.config/rustdesk
printf "rendezvous_server = 'srv1674808.hstgr.cloud:21116'\nnat_type = 1\nserial = 0\n\n[options]\ncustom-rendezvous-server = 'srv1674808.hstgr.cloud'\nkey = 'kMBhblWIU3babGxlLGv47oekooynKvAsmxr13gZ6ey4='\n" > ~/.config/rustdesk/RustDesk2.toml
Xvfb :99 -screen 0 1280x800x24 >/dev/null 2>&1 &
sleep 2
export DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1
touch "$OUT/CONNECTING"   # marker: the operator's side now calls "I am connecting"
( timeout 420 dbus-launch rustdesk --connect "$RID" > "$OUT/controller.log" 2>&1 || true ) &

echo "== wait for the accept prompt on the phone"
FOUND=0
for i in $(seq 1 50); do
  L=$(labels)
  case "$L" in *"Accept"*) FOUND=1; break;; esac
  sleep 4
done
shot prompt; echo "prompt: $(labels)"
import -window root "$OUT/controller-before.png" 2>/dev/null || true
[ "$FOUND" = 1 ] || { echo "::error::the accept prompt never appeared"; sed -E 's/[0-9]{1,3}(\.[0-9]{1,3}){3}/x.x.x.x/g' "$OUT/controller.log" | tail -30; exit 1; }

if [ "$ANSWER" = decline ]; then
  tap 'Decline'; sleep 5; shot declined; echo "after decline: $(labels)"
  exit 0
fi

echo "== accept"
tap 'Accept' || { echo "::error::could not tap Accept"; exit 1; }
sleep 25
shot accepted; echo "phone after accept: $(labels)"
import -window root "$OUT/controller-connected.png" 2>/dev/null || true
# Change what the phone shows; the controller must follow.
adb shell input keyevent KEYCODE_HOME; sleep 8
shot phone-home
import -window root "$OUT/controller-after-home.png" 2>/dev/null || true
sed -E 's/[0-9]{1,3}(\.[0-9]{1,3}){3}/x.x.x.x/g' "$OUT/controller.log" | grep -v "onFocusChange\|isMaximized" | tail -25
echo done

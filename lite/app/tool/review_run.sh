#!/bin/sh
# On the CI emulator: install the ROOM_REVIEW build of the app, and take a
# screenshot each time it logs 'REVIEW shot N name' (the room, then the
# music store from its review views), plus the GPU renderer's log lines.
# The emulator draws with SwiftShader (a CPU stand-in for a GPU): this
# checks the picture, not the speed.
set -x
out=${1:-out}
mkdir -p "$out"
adb install -r "$out/monitor-app-review.apk"
adb logcat -c
adb shell monkey -p app.monitor.selfhosted -c android.intent.category.LAUNCHER 1
sleep 15; adb exec-out screencap -p > "$out/app-start.png"
for i in 0 1 2 3 4 5 6 7 8 9 10 11; do
  for _ in $(seq 1 60); do
    line=$(adb logcat -d | grep -m1 "REVIEW shot $i ")
    [ -n "$line" ] && break
    sleep 2
  done
  name=$(echo "$line" | sed -n "s/.*REVIEW shot $i \([a-z0-9-]*\).*/\1/p")
  [ -n "$name" ] && adb exec-out screencap -p > "$out/$name.png"
done
adb logcat -d > "$out/logcat.txt"
grep -iE "REVIEW|GPU room|impeller|flutter|validation|vulkan|opengl|exception" "$out/logcat.txt" | head -200 > "$out/review-log.txt"
ls -la "$out"

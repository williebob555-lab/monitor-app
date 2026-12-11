#!/bin/sh
# On the CI emulator: install the AUTO build, let it walk 32 s (x1, x2, x4
# copies of the store), take three screenshots and keep the logged frame
# times. The emulator draws with SwiftShader (a CPU stand-in for a GPU), so
# its times are far slower than a phone; this checks the picture and that
# it runs, not the speed.
set -x
out=${1:-out}
mkdir -p "$out"
adb install -r "$out/gpu-store-spike-auto.apk"
adb logcat -c
adb shell am start -n art.monitorapp.gpu_store/.MainActivity
sleep 8; adb exec-out screencap -p > "$out/emulator-x1.png"
sleep 10; adb exec-out screencap -p > "$out/emulator-x2.png"
sleep 12; adb exec-out screencap -p > "$out/emulator-x4.png"
# The review shots: the app logs 'SPIKE shot N name' once each is on
# screen; take each as it comes (up to 3 minutes in all).
for i in 0 1 2 3 4 5 6 7; do
  for _ in $(seq 1 90); do
    line=$(adb logcat -d | grep -m1 "SPIKE shot $i ")
    [ -n "$line" ] && break
    sleep 2
  done
  name=$(echo "$line" | sed -n "s/.*SPIKE shot $i \([a-z0-9-]*\).*/\1/p")
  [ -n "$name" ] && adb exec-out screencap -p > "$out/$name.png"
done
adb logcat -d > "$out/logcat.txt"
grep -iE "SPIKE|impeller|flutter|validation|vulkan|opengl|gpu_store" "$out/logcat.txt" | head -150 > "$out/emulator-log.txt"
ls -la "$out"

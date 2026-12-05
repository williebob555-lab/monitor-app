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
sleep 8; adb exec-out screencap -p > "$out/view-1-corner.png"
sleep 6; adb exec-out screencap -p > "$out/view-2-guitar-wall.png"
sleep 6; adb exec-out screencap -p > "$out/view-3-case.png"
adb logcat -d > "$out/logcat.txt"
grep -iE "SPIKE|impeller|flutter|validation|vulkan|opengl|gpu_store" "$out/logcat.txt" | head -150 > "$out/emulator-log.txt"
ls -la "$out"

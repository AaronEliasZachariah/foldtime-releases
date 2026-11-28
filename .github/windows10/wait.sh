#!/usr/bin/env bash
set -euo pipefail
cd "$GUEST_WORK"
marker=$1
limit=$2
pid=$(cat vm.pid)
for ((tick=0; tick<limit*4; tick++)); do
    if grep -q '^QA_RESULT FAIL' serial.log; then cat serial.log; exit 1; fi
    if grep -q "^$marker" serial.log; then cat serial.log; exit 0; fi
    if ! kill -0 "$pid"; then echo 'Guest exited unexpectedly'; exit 1; fi
    if (( tick % 4 == 0 )); then
        du -h disk.qcow2
        echo "screendump $GUEST_WORK/screen.ppm" | socat - UNIX-CONNECT:monitor.sock >/dev/null || true
        if [[ -s screen.ppm ]]; then
            # Only display the Windows installer's recognised progress messages.
            tesseract screen.ppm stdout 2>/dev/null | grep -Eio 'Getting (files|devices) ready|Installing Windows|[0-9]{1,3}%|Windows Setup|Just a moment|Getting ready|Windows could not|unattend|Where do you want to install Windows|Operating System not found|Press any key|use a different|is this the right|operating system|licen[cs]e|error code|Copying Windows|ready|language|next|install now' | paste -sd ' ' - || true
        fi
    fi
    sleep 15
done
if [[ "$marker" == QA_SETUP_STARTED && -s screen.ppm ]] && ! grep -q QA_DESKTOP serial.log; then
    python3 - "$RUNNER_TEMP/windows-setup.png" <<'PY'
from PIL import Image
import sys
Image.open('screen.ppm').save(sys.argv[1])
PY
    echo 'Setup frame at timeout:'
    tesseract screen.ppm stdout 2>/dev/null | head -c 800 | sed -E 's/[[:alnum:]]{32,}/[redacted]/g' || true
fi
echo "Timed out before $marker"
cat serial.log
exit 1

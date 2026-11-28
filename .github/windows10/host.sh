#!/usr/bin/env bash
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted && -c /dev/kvm ]]
repo="$PWD"
work=$(mktemp -d "$RUNNER_TEMP/desktop-eval.XXXXXX")
cd "$work"
umask 077
sudo setfacl -m "u:$USER:rw" /dev/kvm
if (( $(df --output=avail -k . | tail -1) < 30000000 )); then
    # This is an ephemeral ubuntu-24.04 Actions image; the Android SDK is unused.
    sudo rm -rf /usr/local/lib/android/sdk
fi
df -h .
sudo apt-get -qq update
sudo apt-get -qq install --no-install-recommends -y qemu-system-x86 qemu-utils genisoimage mtools socat tesseract-ocr > /dev/null
mkdir -p media/assets
cp -r "$repo/.github/tests" media/tests
cp "$repo/.github/windows10/guest-qa.ps1" media/
curl -fLsS --retry 3 -o windows.iso 'https://go.microsoft.com/fwlink/p/?LinkID=2195404&clcid=0x409&country=US&culture=en-us'
echo 'e4ab2e3535be5748252a8d5d57539a6e59be8d6726345ee10e7afd2cb89fefb5  windows.iso' | sha256sum -c -
for record in Foldtime=1.3.0 Modus=0.25.0; do
    product=$(cut -d= -f1 <<< "$record")
    version=$(cut -d= -f2 <<< "$record")
    base="https://github.com/AaronEliasZachariah/$(tr '[:upper:]' '[:lower:]' <<< "$product")-releases/releases/download/v$version"
    for suffix in .exe .exe.sha256; do
        file="$product"Setup-"$version$suffix"
        curl -fLsS --retry 3 "$base/$file" -o "media/assets/$file"
    done
done
python3 - "$repo/.github/windows10/answer.xml" <<'PY'
from pathlib import Path
import secrets, sys, xml.etree.ElementTree as ET
answer = Path(sys.argv[1]).read_text().replace('PER_JOB_PASSWORD', secrets.token_hex(24) + 'Aa1!')
ET.fromstring(answer)
Path('media/Autounattend.xml').write_text(answer, encoding='utf-8')
PY
truncate -s 1440K answer.img
mformat -i answer.img -f 1440 ::
mcopy -i answer.img media/Autounattend.xml ::/Autounattend.xml
genisoimage -quiet -J -r -V PLATFORMQA -o qa.iso media/
qemu-img create -q -f qcow2 disk.qcow2 48G
touch serial.log
qemu-system-x86_64 -machine pc,accel=kvm -cpu host -m 5120 -smp 3 \
    -display none -nic none -vga std \
    -drive file=disk.qcow2,format=qcow2,if=ide,index=0 \
    -drive file=windows.iso,format=raw,media=cdrom,readonly=on,if=ide,index=2 \
    -drive file=qa.iso,format=raw,media=cdrom,readonly=on,if=ide,index=3 \
    -drive file=answer.img,format=raw,if=floppy \
    -boot order=c,once=d,menu=off -rtc base=localtime \
    -serial file:serial.log -monitor unix:monitor.sock,server,nowait -pidfile vm.pid -daemonize
pid=$(cat vm.pid)
trap 'kill "$pid" 2>/dev/null || true' EXIT
# The empty hard disk normally skips the "press a key" prompt.
for i in 1 2 3; do sleep 1; echo 'sendkey spc' | socat - UNIX-CONNECT:monitor.sock >/dev/null || true; done
lines=0
for ((tick=0; tick<255; tick++)); do
    if [[ -s serial.log ]]; then
        count=$(wc -l < serial.log)
        if (( count > lines )); then sed -n "$((lines+1)),${count}p" serial.log; lines=$count; fi
        if grep -q '^QA_RESULT PASS' serial.log; then exit 0; fi
        if grep -q '^QA_RESULT FAIL' serial.log; then exit 1; fi
    fi
    if ! kill -0 "$pid"; then echo 'Guest stopped before reporting a test result'; exit 1; fi
    if (( tick % 8 == 0 )); then
        du -h disk.qcow2
        echo "screendump $work/screen.ppm" | socat - UNIX-CONNECT:monitor.sock >/dev/null || true
        if [[ -s screen.ppm ]]; then
            # Log only setup stages. Never print free-form screen text or credentials.
            tesseract screen.ppm stdout 2>/dev/null | grep -Eio 'Getting (files|devices) ready|Installing Windows|[0-9]{1,3}%|Windows Setup|Just a moment|Getting ready|Windows could not|unattend|Where do you want to install Windows|Operating System not found|Press any key' | paste -sd ' ' - || true
        fi
    fi
    sleep 15
done
echo 'Desktop failed to return its completion marker'
exit 1

#!/usr/bin/env bash
set -euo pipefail
[[ "$GITHUB_ACTIONS" == true && "$RUNNER_ENVIRONMENT" == github-hosted && -c /dev/kvm ]]
repo="$PWD"
work=$(mktemp -d "$RUNNER_TEMP/desktop-eval.XXXXXX")
echo "GUEST_WORK=$work" >> "$GITHUB_ENV"
cd "$work"
umask 077
sudo setfacl -m "u:$USER:rw" /dev/kvm
if (( $(df --output=avail -k . | tail -1) < 30000000 )); then
    # This is an ephemeral ubuntu-24.04 Actions image; the Android SDK is unused.
    sudo rm -rf /usr/local/lib/android/sdk
fi
df -h .
sudo apt-get -qq update
sudo apt-get -qq install --no-install-recommends -y qemu-system-x86 qemu-utils genisoimage mtools socat tesseract-ocr wimtools > /dev/null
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
Path('media/desktop-answer.xml').write_text(answer, encoding='utf-8')
PY
if [[ "${WINPE_BOOT_MODE:-custom}" == stock ]]; then
    for file in deploy-qa.cmd partition-qa.txt; do
        sed 's/\r$//;s/$/\r/' "$repo/.github/windows10/$file" > "media/$file"
    done
else
    # Microsoft's WinPE image deploys the untouched evaluation WIM with DISM.
    mkdir -p setup-media pe/sources
    sudo mount -o ro,loop windows.iso setup-media
    cp -r setup-media/boot pe/
    cp setup-media/bootmgr pe/
    cp setup-media/sources/boot.wim pe/sources/boot.wim
    sudo umount setup-media
    chmod u+w pe/sources/boot.wim
    for file in deploy-qa.cmd partition-qa.txt winpeshl.ini; do
        sed 's/\r$//;s/$/\r/' "$repo/.github/windows10/$file" > "$file"
    done
    printf '%s\n' 'add deploy-qa.cmd /Windows/System32/deploy-qa.cmd' 'add partition-qa.txt /Windows/System32/partition-qa.txt' 'add winpeshl.ini /Windows/System32/winpeshl.ini' | wimlib-imagex update pe/sources/boot.wim 2
    genisoimage -quiet -iso-level 3 -J -V QADEPLOY -b boot/etfsboot.com -no-emul-boot -boot-load-size 8 -o pe.iso pe/
fi
genisoimage -quiet -J -r -V PLATFORMQA -o qa.iso media/
qemu-img create -q -f qcow2 disk.qcow2 48G
truncate -s 32M report.img
mformat -i report.img -v QAOUTPUT ::
echo 'Disposable guest test results' > qa-volume.id
mcopy -i report.img qa-volume.id ::/qa-volume.id
touch empty.log
mcopy -i report.img empty.log ::/QA.LOG
touch serial.log
if [[ "${WINPE_BOOT_MODE:-custom}" == stock ]]; then
  drives=(
    -drive file=disk.qcow2,format=qcow2,if=ide,index=0
    -drive file=windows.iso,format=raw,media=cdrom,readonly=on,if=ide,index=2
    -drive file=qa.iso,format=raw,media=cdrom,readonly=on,if=ide,index=3
    -device qemu-xhci -drive file=report.img,format=raw,if=none,cache=writethrough,id=report -device usb-storage,drive=report,removable=on
    -boot order=c,once=d,menu=off -rtc base=localtime
  )
else
  drives=(
    -drive file=disk.qcow2,format=qcow2,if=none,id=osdisk -device ide-hd,bus=ide.0,unit=0,drive=osdisk,bootindex=1
    -drive file=pe.iso,format=raw,media=cdrom,readonly=on,if=none,id=winpe -device ide-cd,bus=ide.1,unit=0,drive=winpe,bootindex=2
    -drive file=windows.iso,format=raw,media=cdrom,readonly=on,if=none,id=msiso -device ide-cd,bus=ide.1,unit=1,drive=msiso
    -drive file=qa.iso,format=raw,media=cdrom,readonly=on,if=none,id=qaassets -device ide-cd,bus=ide.0,unit=1,drive=qaassets
    -device qemu-xhci -drive file=report.img,format=raw,if=none,cache=writethrough,id=report -device usb-storage,drive=report,removable=on
    -boot menu=off -rtc base=localtime
  )
fi
qemu-system-x86_64 -machine pc,accel=kvm -cpu host -m 5120 -smp 3 \
    -display none -nic none -vga std -smbios type=1,manufacturer=ReleaseQA,product=ISOLATED-W10-EVAL \
    "${drives[@]}" \
    -serial file:serial.log -monitor unix:monitor.sock,server,nowait -pidfile vm.pid -daemonize
# Allow Windows Setup to boot the optical installation media only on first launch.
for i in 1 2 3; do sleep 1; echo 'sendkey spc' | socat - UNIX-CONNECT:monitor.sock >/dev/null || true; done
echo "Started the network-isolated Windows guest under KVM."

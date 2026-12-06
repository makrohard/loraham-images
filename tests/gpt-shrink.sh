#!/usr/bin/env bash
# The pc (GPT) disk through the builder's grow + shrink: lib.sh gpt_fix and builder/shrink.sh on a sparse
# file in the Debian cloud layout (p14 BIOS boot, p15 EFI vfat, p1 ext4 LAST). A GPT keeps a backup table after
# its last partition, and `sgdisk -e` gives the end the same reserve as the front (the table's first-lba: 2048
# on the Debian base, 34 on a plain table), so a truncate that leaves less, or no `sgdisk -e` after it, leaves
# a disk whose backup table is gone or in the wrong place: `sgdisk -v` reports it. Both headers are run.
# Needs root (loop devices) + sgdisk, parted, sfdisk, e2fsprogs, dosfstools. CI: the lint job (sudo).
# EXIT: 0 = all cases passed, 1 = a failure.
set -o nounset -o pipefail
cd "$(dirname "$0")/.." || exit 1
[ "$(id -u)" -eq 0 ] || { echo "gpt-shrink: needs root (loop devices)"; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/gpt-shrink.XXXXXX")"
trap 'umount "$T/m" 2>/dev/null; losetup -j "$T/disk.img" -O NAME -n 2>/dev/null | xargs -r -n1 losetup -d; rm -rf "$T"' EXIT
FAILS=0
ok()  { echo "  ok: $1"; }
bad() { echo "  FAIL: $1"; FAILS=$((FAILS + 1)); }

# case FIRST_LBA: build the layout with that header, grow, shrink, check.
case_run(){
local first="$1"
echo "== pc disk, first-lba $first: build the Debian layout, grow (truncate + gpt_fix + parted), shrink.sh =="
IMG="$T/disk.img"
rm -f "$IMG"; truncate -s 512M "$IMG"
sgdisk -o -n 14:2048:+3M -t 14:EF02 -n 15:8192:+124M -t 15:EF00 -n 1:262144:0 -t 1:8300 "$IMG" >/dev/null
# the header's first usable sector, as the base image has it (sgdisk -o writes 34)
sfdisk -d "$IMG" | sed "s/^first-lba: .*/first-lba: $first/" | sfdisk -q --no-reread "$IMG" >/dev/null
[ "$(sfdisk -d "$IMG" | sed -n 's/^first-lba: *//p')" = "$first" ] || bad "fixture: first-lba is not $first"
L="$(losetup --find --show --partscan "$IMG")"; udevadm settle 2>/dev/null || sleep 1
mkfs.vfat "${L}p15" >/dev/null && mkfs.ext4 -q -F "${L}p1"
mkdir -p "$T/m"; mount "${L}p1" "$T/m"; head -c 8M /dev/urandom > "$T/m/payload"; sha_in="$(sha256sum < "$T/m/payload")"
umount "$T/m"; losetup -d "$L"
partuuid_in="$(sgdisk -i 1 "$IMG" | sed -n 's/^Partition unique GUID: //p')"

# grow, as build.sh does it
truncate -s +256M "$IMG"
# shellcheck disable=SC2016  # the child shell expands its own $1
env -i PATH="$PATH" bash -c '. builder/lib.sh; platform_load pc; gpt_fix "$1"' _ "$IMG" || bad "gpt_fix after the grow failed"
parted -s "$IMG" resizepart 1 100% && ok "parted grows p1 after gpt_fix" || bad "parted cannot grow p1 after gpt_fix"

# shrink, as build.sh does it (shrink.sh runs on the raw image, nothing mounted)
env -i PATH="$PATH" PLATFORM=pc bash builder/shrink.sh "$IMG" > "$T/shrink.log" 2>&1 \
  && ok "shrink.sh on the pc disk exits 0" || { bad "shrink.sh on the pc disk failed: $(tail -1 "$T/shrink.log")"; }

v="$(sgdisk -v "$IMG" 2>&1)"
printf '%s\n' "$v" | grep -q 'No problems found' && ok "sgdisk -v: no problems" || bad "sgdisk -v: $(printf '%s' "$v" | tr '\n' ' ')"
total=$(( $(stat -c %s "$IMG") / 512 ))
p1_end="$(sgdisk -i 1 "$IMG" | sed -n 's/^Last sector: \([0-9]*\).*/\1/p')"
[ "$p1_end" = $(( total - 1 - first )) ] && ok "p1 ends $first sectors (the table's first-lba) before the disk's end" \
  || bad "p1 ends at $p1_end, want $(( total - 1 - first )) (disk $total sectors)"
[ "$(sgdisk -i 1 "$IMG" | sed -n 's/^Partition unique GUID: //p')" = "$partuuid_in" ] \
  && ok "p1's PARTUUID is kept (root=PARTUUID= still names it)" || bad "p1's PARTUUID changed"
L="$(losetup --find --show --partscan "$IMG")"; udevadm settle 2>/dev/null || sleep 1
e2fsck -fn "${L}p1" >/dev/null 2>&1 && ok "e2fsck -fn p1 clean" || bad "e2fsck -fn p1 reports errors"
mount -o ro "${L}p1" "$T/m"
[ "$(sha256sum < "$T/m/payload")" = "$sha_in" ] && ok "the files on p1 are intact" || bad "a file on p1 changed"
umount "$T/m"; losetup -d "$L"

# the pc boot test's config writer (lib.sh esp_config_write) puts lhpc-config.txt on the ESP, nowhere else
# shellcheck disable=SC2016  # the child shell expands its own $1
env -i PATH="$PATH" TMPDIR="$T" bash -c '. builder/lib.sh; platform_load pc; esp_config_write "$1" "HOSTNAME=bt
PASSWORD=pw1
"' _ "$IMG" >/dev/null 2>&1 || bad "esp_config_write failed"
L="$(losetup --find --show --partscan "$IMG")"; udevadm settle 2>/dev/null || sleep 1
mount -o ro "${L}p15" "$T/m"
[ "$(cat "$T/m/lhpc-config.txt" 2>&1)" = "$(printf 'HOSTNAME=bt\nPASSWORD=pw1')" ] && ok "esp_config_write: lhpc-config.txt on the ESP (p15)" \
  || bad "esp_config_write: the ESP holds no lhpc-config.txt with the written text"
umount "$T/m"; mount -o ro "${L}p1" "$T/m"
[ ! -e "$T/m/lhpc-config.txt" ] && ok "esp_config_write: nothing written to the root partition" || bad "esp_config_write wrote to p1"
umount "$T/m"
# a write that fails after the mount (lhpc-config.txt is a directory): the build's EXIT trap unmounts the ESP
mount "${L}p15" "$T/m"; rm "$T/m/lhpc-config.txt"; mkdir "$T/m/lhpc-config.txt"; umount "$T/m"; losetup -d "$L"
# shellcheck disable=SC2016  # the child shell expands its own $1
env -i PATH="$PATH" TMPDIR="$T" bash -c '. builder/lib.sh; platform_load pc; trap cleanup_image EXIT
esp_config_write "$1" "HOSTNAME=bt"' _ "$IMG" >/dev/null 2>&1 && bad "esp_config_write: a failed write returned 0"
left="$(findmnt -rn -o TARGET | grep -c "^$T/esp\\." || true)"
[ "$left" = 0 ] && ok "esp_config_write: a failed write leaves no ESP mount behind" \
  || { bad "esp_config_write: a failed write leaves $left ESP mount(s) behind"; findmnt -rn -o TARGET | grep "^$T/esp\\." | xargs -r -n1 umount; }
losetup -j "$IMG" -O NAME -n | xargs -r -n1 losetup -d
}
case_run 2048
case_run 34

if [ "$FAILS" -eq 0 ]; then echo "gpt-shrink tests passed"; exit 0; fi
echo "gpt-shrink: $FAILS FAILED"; exit 1

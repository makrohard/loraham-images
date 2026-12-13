#!/usr/bin/env bash
# The per-platform builder values (builder/lib.sh platform_load) and the hard size gate
# (size_gate). Every partition, arch and size user in the builder reads these values, so a
# wrong one builds a broken image or publishes an oversized one. The real functions are
# sourced from lib.sh and called in a child shell; nothing is mounted or built.
# shellcheck disable=SC2016  # the child shells expand their own variables
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }

# $1 = PLATFORM env value ('-' = unset), $2 = argument to platform_load ('' = none).
# Prints the eight values, or the die message with "DIED".
load(){
  env -i PATH="$PATH" P="$1" A="$2" bash -c '
    [ "$P" = - ] || export PLATFORM="$P"
    . builder/lib.sh
    platform_load ${A:+"$A"} 2>&1 || exit 9
    echo "$ARCH $UNAME_M $ROOT_PART $BOOT_PART $BOOT_DIR $BOOT_FILE $CAP $PTABLE"' 2>&1 || echo "DIED"
}

echo "== platform_load: the values per platform =="
want_pi="arm64 aarch64 2 1 /boot/firmware cmdline.txt 2147483648 mbr"
want_pc="amd64 x86_64 1 15 /boot/efi EFI/debian/grubx64.efi 1900000000 gpt"
for c in "pi||$want_pi" "pc||$want_pc" "-||$want_pi" "||$want_pi" "-|pc|$want_pc" "pc|pi|$want_pi"; do
  env_v="${c%%|*}"; rest="${c#*|}"; arg="${rest%%|*}"; want="${rest#*|}"
  got="$(load "$env_v" "$arg")"
  [ "$got" = "$want" ] && ok "PLATFORM='$env_v' arg='$arg' -> $got" || bad "PLATFORM='$env_v' arg='$arg': want '$want', got '$got'"
done

echo "== platform_load: an unknown platform dies =="
got="$(load x86 '')"
case "$got" in *"unknown PLATFORM 'x86'"*DIED) ok "PLATFORM=x86 dies with its name";; *) bad "PLATFORM=x86: want a die naming it, got '$got'";; esac

echo "== size_gate: the cap is inclusive, one byte over dies =="
# $1 platform, $2 bytes -> PASS | DIED
gate(){
  env -i PATH="$PATH" P="$1" S="$2" bash -c '. builder/lib.sh; platform_load "$P"; size_gate "$S" && echo PASS' 2>/dev/null || echo DIED
}
for c in "pc 1900000000 PASS" "pc 1900000001 DIED" "pi 2147483648 PASS" "pi 2147483649 DIED"; do
  read -r plat bytes want <<<"$c"
  got="$(gate "$plat" "$bytes")"
  [ "$got" = "$want" ] && ok "$plat $bytes bytes -> $got" || bad "$plat $bytes bytes: want $want, got $got"
done
msg="$(env -i PATH="$PATH" bash -c '. builder/lib.sh; VARIANT=pc-headless; platform_load pc; size_gate 1900000001' 2>&1 || true)"
case "$msg" in *"pc-headless asset 1900000001 bytes EXCEEDS the cap of 1900000000 bytes"*) ok "die text names the bytes and the cap";;
  *) bad "die text: got '$msg'";; esac

echo "== base_fetch (pc): the pinned sha512 decides, BASE_SHA256 = the verified download =="
# No network, no root: a small fake base served as file://, a qemu-img stub first on PATH that writes a marker
# to the raw path. --norc: with env -i and stdin a socket, bash reads ~/.bashrc as if run by sshd, and its
# $HOME/.local/bin:$HOME/bin (HOME unset) lands before the stub. $1 = BASE_SHA512 value -> rc, then BASE_SHA256 (or the die text), on two lines.
bf_dir="$(mktemp -d "${TMPDIR:-/tmp}/platform-bf.XXXXXX")"
trap 'rm -rf "$bf_dir"' EXIT
mkdir -p "$bf_dir/bin"; printf 'fake qcow2 %s\n' "$$" > "$bf_dir/base.qcow2"
printf '#!/bin/sh\n# qemu-img convert -O raw SRC DST: records its argv, writes a marker to DST\necho "$*" > "%s/argv"; eval "dst=\\${$#}"; echo RAW > "$dst"\n' "$bf_dir" > "$bf_dir/bin/qemu-img"; chmod +x "$bf_dir/bin/qemu-img"
bf_sha512="$(sha512sum "$bf_dir/base.qcow2" | cut -d' ' -f1)"; bf_sha256="$(sha256sum "$bf_dir/base.qcow2" | cut -d' ' -f1)"
bf(){
  rm -f "$bf_dir/disk.img"
  env -i PATH="$bf_dir/bin:$PATH" PLATFORM=pc BASE_URL="file://$bf_dir/base.qcow2" BASE_SHA512="$1" bash --norc -c \
    '. builder/lib.sh; platform_load pc; base_fetch "$1" && echo "SHA256=$BASE_SHA256"' _ "$bf_dir/disk.img" 2>&1
}
out="$(bf "$bf_sha512")"
case "$out" in *"SHA256=$bf_sha256"*) ok "true sha512: verified, BASE_SHA256 = sha256 of the download";; *) bad "true sha512: got '$out'";; esac
[ "$(cat "$bf_dir/disk.img" 2>/dev/null)" = RAW ] && ok "true sha512: the raw image is written" || bad "true sha512: no raw image"
[ "$(cat "$bf_dir/argv" 2>/dev/null)" = "convert -O raw $bf_dir/disk.img.qcow2 $bf_dir/disk.img" ] \
  && ok "true sha512: qemu-img converts the download to raw" || bad "qemu-img argv: '$(cat "$bf_dir/argv" 2>/dev/null)'"
if [ "${bf_sha512:0:1}" = 0 ]; then wrong="1${bf_sha512:1}"; else wrong="0${bf_sha512:1}"; fi
out="$(bf "$wrong" || true)"
case "$out" in *"base sha512 verification failed"*) ok "one hex digit changed: dies";; *) bad "wrong sha512: want the verify die, got '$out'";; esac
[ ! -e "$bf_dir/disk.img" ] && ok "wrong sha512: no raw image" || bad "wrong sha512: a raw image was written"
out="$(bf "${bf_sha512:0:64}" || true)"
case "$out" in *"BASE_SHA512 is not 128 hex digits"*) ok "a 64-hex value dies by its length";; *) bad "64-hex BASE_SHA512: got '$out'";; esac

echo "== gpt_fix: sgdisk -e on a GPT (pc), nothing on the Pi's MBR =="
printf '#!/bin/sh\necho "$*" >> "%s/sgdisk.calls"\n' "$bf_dir" > "$bf_dir/bin/sgdisk"; chmod +x "$bf_dir/bin/sgdisk"
for c in "pi|" "pc|-e $bf_dir/disk.img"; do
  plat="${c%%|*}"; want="${c#*|}"; rm -f "$bf_dir/sgdisk.calls"
  env -i PATH="$bf_dir/bin:$PATH" P="$plat" D="$bf_dir/disk.img" bash --norc -c '. builder/lib.sh; platform_load "$P"; gpt_fix "$D"' \
    || bad "gpt_fix on $plat failed"
  got="$(cat "$bf_dir/sgdisk.calls" 2>/dev/null || true)"
  [ "$got" = "$want" ] && ok "gpt_fix on $plat: sgdisk called with '${got:-nothing}'" || bad "gpt_fix on $plat: sgdisk got '$got', want '$want'"
done

echo "== call sites: each hook runs once, unconditionally (column 0), in its place =="
# $1 file, $2 ERE of the line -> its line numbers (an if-wrap indents it, a guard changes it: no match)
at(){ { grep -n -E -- "$2" "$1" || true; } | cut -d: -f1 | tr '\n' ' ' | sed 's/ $//'; }
one_between(){ # $1 what, $2 file, $3 line ERE, $4 ERE before it, $5 ERE after it ('' = end of file)
  local l b a; l="$(at "$2" "$3")"; b="$(at "$2" "$4" | cut -d' ' -f1)"; a="${5:+$(at "$2" "$5" | cut -d' ' -f1)}"
  if [ -n "$l" ] && [ "${l// /}" = "$l" ] && [ -n "$b" ] && [ "$l" -gt "$b" ] && { [ -z "$5" ] || { [ -n "$a" ] && [ "$l" -lt "$a" ]; }; }; then
    ok "$1 (line $l)"; else bad "$1: at '$l', after '$b', before '${a:-EOF}'"; fi
}
one_between 'build.sh: base_fetch once, in the fetch group' builder/build.sh '^base_fetch "\$IMG"$' '^group_begin "fetch \+ verify base"' '^group_begin "grow"'
one_between 'build.sh: gpt_fix once, after the grow truncate, before parted' builder/build.sh '^gpt_fix "\$IMG"( +#.*)?$' '^truncate -s "\+\$\{GROW_MB\}M" "\$IMG"$' '^parted -s "\$IMG" resizepart'
one_between 'shrink.sh: gpt_fix once, after the shrink truncate' builder/shrink.sh '^gpt_fix "\$IMG"$' '^truncate -s \$\(\( final_sectors \* sec \)\) "\$IMG"$' ''
one_between 'build.sh: size_gate once, after the compress' builder/build.sh '^size_gate "\$sz"$' '^group_begin "compress \+ size report"' ''
one_between 'build.sh: the pc /dev/kvm preflight once, after the host arch check, before any download' builder/build.sh '^  \[ -c /dev/kvm \] && \[ -w /dev/kvm \] \|\| die ' '^assert_host_arch$' '^group_begin "resolve lhpc"'
one_between 'build.sh: the pc boot test once, after Gate A2, before the compress' builder/build.sh '^  "\$_here/pc/boot-test.sh" "\$IMG" "\$OUT/logs-\$VARIANT"$' '^"\$_here/gate-a2.sh" "\$IMG" "\$VARIANT"$' '^group_begin "compress \+ size report"'
# qemu -daemonize sets umask 027, so a serial log qemu creates is root 0640 and the logs upload fails on it
one_between 'boot-test.sh: the serial log created 0644 once, after the OVMF vars copy, before qemu starts' builder/pc/boot-test.sh '^install -T -m 0644 /dev/null "\$LOGS/boottest-serial\.log" \|\| \{ warn "[^"]*"; ser=null; \}$' '^cp /usr/share/OVMF/OVMF_VARS_4M\.fd ' '^qemu-system-x86_64 '

echo "== every truncate of a disk image in builder/ is followed by gpt_fix on that file =="
# A grow or shrink of a pc (GPT) disk leaves its backup table behind until gpt_fix moves it: parted and
# sgdisk then refuse the disk. Any `truncate` command line in any builder script (indented or not), the
# next line must be `gpt_fix <the same file>` (a no-op on the Pi's MBR). Exempt: a truncate line that ends with
# the tag below, where the backup table is left behind on purpose (the boot test proves the box's growpart
# moves it, as on a real disk bigger than the image).
tag='# no gpt_fix: boot test proves growpart'
n=0
while IFS=: read -r f l line; do
  n=$((n + 1))
  if [[ "$line" == *" $tag" ]]; then ok "$f:$l: exempt ($tag)"; continue; fi
  target="${line##* }"
  read -r cmd arg _ < <(sed -n "$((l + 1))p" "$f") || true   # a truncate on the file's last line: no next line
  [ "${cmd:-}" = gpt_fix ] && [ "${arg//\"/}" = "${target//\"/}" ] \
    && ok "$f:$l: gpt_fix $target after the truncate" || bad "$f:$l: '$line' is not followed by gpt_fix $target"
done < <(grep -rn --include='*.sh' -E '^[[:space:]]*truncate[[:space:]]' builder/ | sort -t: -k1,1 -k2,2n)
[ "$n" -gt 0 ] || bad "no truncate found in builder/: the scan itself broke"

echo "== image_env_write: the Pi text is the base's byte for byte; pc adds BOOT_DIR + PLATFORM =="
# Goldens: tests/golden/README (rendered from the 0420efe heredoc body, never from image_env_write).
iew(){ # $1 = fixture case, $2 = PLATFORM ('-' = unset) -> writes $iew_file, prints the writer's own output
  rm -rf "$bf_dir/root"; mkdir -p "$bf_dir/root/etc/lhpc"
  # shellcheck disable=SC2046  # one KEY=value word per fixture line, by design
  env -i PATH="$PATH" P="$2" $(cat "tests/fixtures/image-env-$1.env") bash --norc -c '
    [ "$P" = - ] || export PLATFORM="$P"
    . builder/lib.sh; platform_load; image_env_write "$1"' _ "$bf_dir/root" </dev/null 2>&1
}
iew_file="$bf_dir/root/etc/lhpc/image.env"
for c in pi-defaults pi-set; do
  for pl in - pi; do
    out="$(iew "$c" "$pl")"
    if [ -z "$out" ] && cmp -s "$iew_file" "tests/golden/image-env-$c.txt"; then ok "$c, PLATFORM=$pl: == golden"
    else bad "$c, PLATFORM=$pl: output '$out' or the file differs from tests/golden/image-env-$c.txt"; fi
  done
  { cat "tests/golden/image-env-$c.txt"; printf 'BOOT_DIR=/boot/efi\nPLATFORM=pc\n'; } > "$bf_dir/image-env-pc.want"
  out="$(iew "$c" pc)"
  if [ -z "$out" ] && cmp -s "$iew_file" "$bf_dir/image-env-pc.want"; then
    ok "$c, PLATFORM=pc: golden + BOOT_DIR=/boot/efi + PLATFORM=pc"
  else bad "$c, PLATFORM=pc: output '$out', got '$(cat "$iew_file" 2>/dev/null)'"; fi
done

echo "== pc_binaries_held: daemon + MeshCom on the binary channel, by id and named fields =="
bin_line(){ printf '  %-24s %-17s binary@9edd8a067 built_from=133e4e11a562 pin=133e4e11a562\n' "$1" "binary, unchecked"; }
src_line(){ printf '  %-24s %-17s pin=133e4e11a562 tag=v1.7.3\n' "$1" "current"; }
pbh(){ # $1 = PLATFORM, stdin = the versions report -> the function's output, "DIED" on die
  cat > "$bf_dir/versions.log"
  env -i PATH="$PATH" PLATFORM="$1" bash --norc -c '. builder/lib.sh; pc_binaries_held "$1"' _ "$bf_dir/versions.log" \
    </dev/null 2>&1 || echo DIED
}
out="$({ bin_line loraham-daemon; bin_line radiolib; bin_line meshcom-qemu; } | pbh pc)"
case "$out" in *DIED*) bad "both binary: got '$out'";; *) ok "pc, daemon + MeshCom binary: passes";; esac
out="$({ src_line loraham-daemon; bin_line meshcom-qemu; } | pbh pc)"
case "$out" in *"loraham-daemon is not installed from a prebuilt binary"*DIED*) ok "pc, daemon from source: dies";; *) bad "daemon source: got '$out'";; esac
out="$({ bin_line loraham-daemon; bin_line meshcom-bridge; } | pbh pc)"
case "$out" in *"meshcom-qemu is missing"*DIED*) ok "pc, MeshCom absent: dies";; *) bad "MeshCom absent: got '$out'";; esac
out="$(: | pbh pc)"
case "$out" in *"missing or empty"*DIED*) ok "pc, empty report: dies";; *) bad "empty report: got '$out'";; esac
out="$(: | pbh pi)"
case "$out" in *DIED*) bad "pi: got '$out'";; *) ok "pi: not checked (empty report passes)";; esac
one_between 'build.sh: pc_binaries_held once, after the provisioning marker' builder/build.sh '^pc_binaries_held "\$ROOT/var/log/lhpc-versions\.log"( +#.*)?$' '^log "provisioning marker present"$' '^# ---- build-time assertion: AP DHCP/NAT deps present'
one_between 'build.sh: image_env_write once, in the baked-config block' builder/build.sh '^image_env_write "\$ROOT"( +#.*)?$' '^cp "\$_repo/config/onboarding-defaults\.env"' '^render_doc\(\)'

echo "== step_regdomain: pc sets the domain best-effort; the Pi path still demands raspi-config =="
if command -v raspi-config >/dev/null 2>&1; then
  bad "this host has raspi-config on PATH: the regdomain rows need a host without it"
else
  rd="$bf_dir/regdomain"; mkdir -p "$rd/iw" "$rd/rc"
  awk '/^step_regdomain\(\)/{p=1} p{print} /^}/{if(p) exit}' overlay/usr/local/sbin/lhpc-firstboot > "$rd/fn"
  # iw: records its argv; `reg set` exits $IW_SET_RC, `reg get` prints the domain and exits 0.
  printf '#!/bin/sh\necho "$*" >> "%s/iw.argv"\n[ "$1 $2" = "reg get" ] && { echo "country DE: DFS-ETSI"; exit 0; }\nexit "${IW_SET_RC:-0}"\n' "$rd" > "$rd/iw/iw"
  printf '#!/bin/sh\necho "$*" >> "%s/rc.argv"\nexit 0\n' "$rd" > "$rd/rc/raspi-config"
  cp "$rd/iw/iw" "$rd/rc/iw"; chmod +x "$rd/iw/iw" "$rd/rc/iw" "$rd/rc/raspi-config"
  rdr(){ # $1 = PLATFORM ('-' = unset), $2 = stub dir (iw | rc), $3 = iw reg set rc
    rm -f "$rd/iw.argv" "$rd/rc.argv"
    env -i PATH="$rd/$2:/usr/bin:/bin" P="$1" IW_SET_RC="$3" bash --norc -c '
      set -o errexit -o nounset -o pipefail
      [ "$P" = - ] || PLATFORM="$P"
      CI=0 COUNTRY=DE
      say(){ echo "say: $*"; }
      fail(){ echo "fail: $*"; exit 1; }
      . "$1"
      step_regdomain
      echo PASS' _ "$rd/fn" </dev/null 2>&1 || true
  }
  out="$(rdr pc iw 1 || true)"
  case "$out" in *"not persisted"*PASS*) ok "(a) pc, no wireless device, no raspi-config: passes";; *) bad "(a) pc: got '$out'";; esac
  out="$(rdr pc rc 0 || true)"
  case "$out" in *PASS*) ok "(b) pc with raspi-config present: passes";; *) bad "(b) pc: got '$out'";; esac
  [ ! -e "$rd/rc.argv" ] && ok "(b) pc never calls raspi-config" || bad "(b) raspi-config called: '$(cat "$rd/rc.argv")'"
  out="$(rdr - iw 0 || true)"
  case "$out" in *PASS*) bad "(c) pi without raspi-config passed: '$out'";; *"raspi-config unavailable"*) ok "(c) pi, no raspi-config: fails, as today";; *) bad "(c) pi: got '$out'";; esac
  out="$(rdr - rc 0 || true)"
  case "$out" in *PASS*) ok "(d) pi with raspi-config: passes";; *) bad "(d) pi: got '$out'";; esac
  [ "$(cat "$rd/rc.argv" 2>/dev/null)" = "nonint do_wifi_country DE" ] && ok "(d) pi persists through raspi-config" \
    || bad "(d) raspi-config argv: '$(cat "$rd/rc.argv" 2>/dev/null)'"
fi

[ "$fails" -eq 0 ] || { echo "platform tests FAILED"; exit 1; }
echo "platform tests passed"

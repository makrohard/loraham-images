#!/usr/bin/env bash
# Exercise the REAL lhpc-config.txt parser (extracted from lhpc-firstboot) with valid input,
# misspelled keys and invalid values. Guards the primary onboarding failure mode: a typo'd key
# silently leaving the box on the public defaults.
# stubs (say/cfg_reject/fail) and BOOTCFG are used by parse_bootcfg, sourced dynamically below,
# so shellcheck cannot see the uses.
# shellcheck disable=SC2317,SC2034
set -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
FB=overlay/usr/local/sbin/lhpc-firstboot
fn="$(mktemp)"
# Fixture xkb symbols dir: the KEYBOARD case checks layout names against $XKB_SYMBOLS_DIR, and a
# bare CI runner has no xkb-data. Pointing it here keeps the test hermetic AND still exercises the
# real "does this layout exist" branch rather than stubbing it out.
xkb="$(mktemp -d)"; : > "$xkb/de"; : > "$xkb/us"; : > "$xkb/gb"
export XKB_SYMBOLS_DIR="$xkb"
trap 'rm -rf "$fn" "$xkb"' EXIT
# extract the parse_bootcfg() function body (up to its closing brace at column 0)
awk '/^parse_bootcfg\(\)/{p=1} p{print} /^}/{if(p) exit}' "$FB" > "$fn"
grep -q 'parse_bootcfg' "$fn" || { echo "could not extract parse_bootcfg"; exit 1; }

run(){ # $1 = config-file text -> echoes "REJECT: <reason>" or a sorted CFG dump
  local cf; cf="$(mktemp)"; printf '%s\n' "$1" > "$cf"
  (
    set +e
    say(){ :; }
    cfg_reject(){ echo "REJECT: $1"; exit 7; }
    fail(){ echo "REJECT: $*"; exit 7; }
    declare -A CFG=()
    BOOTCFG="$cf"
    # shellcheck source=/dev/null
    . "$fn"
    parse_bootcfg
    { for k in "${!CFG[@]}"; do echo "$k=${CFG[$k]}"; done; } | sort | tr '\n' ';'; echo
  )
  rm -f "$cf"
}

fails=0
expect(){ case "$3" in *"$2"*) echo "  ok: $1";; *) echo "  FAIL: $1 — want '$2' in '$3'"; fails=1;; esac; }

expect "valid config accepted"       "AP_PSK=abcdefgh" "$(run $'HOSTNAME=lab\nPASSWORD=secret1\nAP_PSK=abcdefgh\nWIFI_COUNTRY=de\nCALL=N0CALL')"
expect "country upper-cased"         "WIFI_COUNTRY=DE" "$(run 'WIFI_COUNTRY=de')"
expect "inline comment stripped"     "AP_PSK=abcdefgh;" "$(run 'AP_PSK=abcdefgh   # note')"
expect "misspelled key rejected"     "REJECT: line 1: unknown key (typo?) — supported: HOSTNAME PASSWORD" "$(run 'PASSWROD=secret')"
# The global callsign takes the BARE base call: LHPC refuses an SSID/portable suffix there, so a
# CALL that carries one must be caught in the config file, not by a failed `lhpc config` mid-boot.
expect "CALL with an SSID rejected"  "REJECT: CALL must be your bare base callsign" "$(run 'CALL=N0CALL-10')"
expect "CALL portable rejected"      "REJECT: CALL must be your bare base callsign" "$(run 'CALL=N0CALL/P')"
expect "CALL too long rejected"      "REJECT: CALL must be 3-6 characters" "$(run 'CALL=TOOLONGCALL')"
expect "bare CALL accepted"          "CALL=N0CALL" "$(run 'CALL=N0CALL')"
expect "empty CALL accepted"         "CALL=;" "$(run 'CALL=')"
expect "bad country rejected"        "REJECT: WIFI_COUNTRY must be two letters" "$(run 'WIFI_COUNTRY=Germany')"
expect "redacted password rejected"   "REJECT: PASSWORD=REDACTED is the placeholder" "$(run 'PASSWORD=REDACTED')"
expect "redacted AP key rejected"     "REJECT: AP_PSK=REDACTED is the placeholder"   "$(run 'AP_PSK=REDACTED')"
expect "timezone accepted"           "TIMEZONE=Europe/Berlin" "$(run 'TIMEZONE=Europe/Berlin')"
expect "unknown timezone rejected"   "REJECT: TIMEZONE 'Europe/Atlantis' is not a known zone" "$(run 'TIMEZONE=Europe/Atlantis')"
expect "timezone traversal rejected" "REJECT: TIMEZONE must be a zone name" "$(run 'TIMEZONE=../../etc/shadow')"
expect "absolute timezone rejected"  "REJECT: TIMEZONE must be a zone name" "$(run 'TIMEZONE=/usr/share/zoneinfo/Europe/Berlin')"
expect "short PSK rejected"          "REJECT: AP_PSK must be 8" "$(run 'AP_PSK=short')"
expect "bad hostname rejected"       "REJECT: HOSTNAME may contain" "$(run 'HOSTNAME=bad host')"
expect "malformed line rejected"     "REJECT: line 1 is not KEY=VALUE" "$(run 'this is not valid')"
expect "single layout accepted"      "KEYBOARD=us"     "$(run 'KEYBOARD=us')"
expect "dual layout accepted"        "KEYBOARD=de,us"  "$(run 'KEYBOARD=de,us')"
expect "unknown layout rejected"     "REJECT: KEYBOARD layout 'xx' is not a known xkb layout" "$(run 'KEYBOARD=xx')"
expect "unknown 2nd layout rejected" "REJECT: KEYBOARD layout 'zz' is not a known xkb layout" "$(run 'KEYBOARD=de,zz')"
expect "bad chars rejected"          "REJECT: KEYBOARD must be comma-separated" "$(run 'KEYBOARD=de us')"
expect "empty entry rejected"        "REJECT: KEYBOARD has an empty layout entry" "$(run 'KEYBOARD=de,,us')"
expect "trailing comma rejected"     "REJECT: KEYBOARD has an empty layout entry" "$(run 'KEYBOARD=de,')"
expect "empty KEYBOARD rejected"     "REJECT: KEYBOARD must be comma-separated" "$(run 'KEYBOARD=')"
expect "too many layouts rejected"   "REJECT: KEYBOARD accepts at most 4 layouts" "$(run 'KEYBOARD=de,us,gb,de,us')"

# The boot partition comes from image.env (a pc image names its ESP as BOOT_DIR): the REAL load_kv,
# BOOTCFG line and cfg_reject run against a fixture boot dir, so a path still fixed to /boot/firmware
# finds no config there and writes no error file there.
echo "== boot dir from image.env =="
bd="$(mktemp -d)"; trap 'rm -rf "$fn" "$xkb" "$bd"' EXIT
mkdir -p "$bd/esp"; printf 'BOOT_DIR=%s\n' "$bd/esp" > "$bd/image.env"
for f in load_kv cfg_reject; do awk "/^$f\\(\\)/{p=1} p{print} /^}/{if(p) exit}" "$FB"; done > "$bd/fns"
grep -E '^BOOTCFG=' "$FB" > "$bd/bootcfg"
[ "$(grep -c . "$bd/bootcfg")" = 1 ] || { echo "could not extract the BOOTCFG line"; exit 1; }
bootdir_run(){ # $1 = lhpc-config.txt text in the fixture boot dir -> a CFG dump or REJECT
  printf '%s\n' "$1" > "$bd/esp/lhpc-config.txt"; rm -f "$bd/esp/lhpc-config-error.txt"
  (
    set +e
    say(){ :; }
    fail(){ echo "REJECT: $*"; exit 7; }
    declare -A CFG=()
    # shellcheck source=/dev/null
    . "$bd/fns"; load_kv "$bd/image.env"
    # shellcheck source=/dev/null
    . "$bd/bootcfg"
    # shellcheck source=/dev/null
    . "$fn"
    parse_bootcfg
    { for k in "${!CFG[@]}"; do echo "$k=${CFG[$k]}"; done; } | sort | tr '\n' ';'; echo
  )
}
expect "config read from BOOT_DIR"      "HOSTNAME=lab;" "$(bootdir_run 'HOSTNAME=lab')"
expect "bad key rejected from BOOT_DIR" "REJECT: lhpc-config.txt invalid: line 1: unknown key" "$(bootdir_run 'PASSWROD=x')"
expect "error file written in BOOT_DIR" "line 1: unknown key" "$(cat "$bd/esp/lhpc-config-error.txt" 2>/dev/null)"
# A mistyped password line: the error file and the log name the line of the file, never its text.
echo "== a refused line is named by its number, never quoted =="
refused(){ # $1 = line 3 of the file, $2 = the reason wanted in the output and in the error file
  local out err; out="$(bootdir_run $'# first line\n\n'"$1")"
  err="$(cat "$bd/esp/lhpc-config-error.txt" 2>/dev/null)"
  if [[ "$out" = *"$2"* && "$err" = *"$2"* && "$out$err" != *hunter* ]]; then echo "  ok: $2 (${1@Q})"
  else echo "  FAIL: want '$2' in both and no 'hunter' in '$out' and '$err'"; fails=1; fi
}
refused 'PASSWORD hunter22'         'line 3 is not KEY=VALUE'
refused 'PASSWORD hunter=hunter'    'line 3: unknown key'
refused 'hunter=hunter'             'line 3: unknown key'
refused 'PASSWORDhunter=hunter'     'line 3: unknown key'
refused $'PASSWORD hunter=hunter\t2' 'line 3: non-printable value'
expect "a key given twice" $'line 3: duplicate key\nFix it' "$(bootdir_run $'HOSTNAME=lab\nPASSWORD=hunter1\nPASSWORD=hunter2' >/dev/null
  cat "$bd/esp/lhpc-config-error.txt" 2>/dev/null)"
# Position: BOOTCFG is set only after image.env is loaded (before it, BOOT_DIR is still unset).
fb_line(){ grep -n -E -- "$1" "$FB" | head -1 | cut -d: -f1; }
# shellcheck disable=SC2016  # the patterns match the literal text $IMGENV in firstboot
[ "$(fb_line '^BOOTCFG=')" -gt "$(fb_line '^load_kv "\$IMGENV"$')" ] \
  && echo "  ok: BOOTCFG set after image.env is loaded" || { echo "  FAIL: BOOTCFG set before load_kv \"\$IMGENV\""; fails=1; }

[ "$fails" -eq 0 ] && echo "PARSER TESTS PASSED" || { echo "PARSER TESTS FAILED"; exit 1; }

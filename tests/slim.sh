#!/usr/bin/env bash
# Drive the REAL builder/slim.sh on a scratch root (LHPC_SLIM_ROOT) with stubbed dpkg-query and
# apt-get first on PATH, so its variant gate, its list filter and its keep sets are run, not read.
# The stubs give only the answers the purge path needs: every package is installed (status query),
# a size of 1 KiB (size query; nounset would abort on a word there), and a simulated purge removes
# exactly its arguments and installs nothing. Every stub call is recorded in $CALLS.
# Expected values come from the tables below, never from slim.sh itself.
set -o errexit -o nounset -o pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0
ok(){ echo "  ok: $1"; }
bad(){ echo "  FAIL: $1"; fails=1; }
t(){ local what="$1"; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/dpkg-query" <<'EOF'
#!/bin/sh
echo "dpkg-query $*" >> "$CALLS"
case "$2" in *Status*) printf installed ;; *) printf 1 ;; esac
EOF
cat > "$TMP/bin/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get $*" >> "$CALLS"
if [ "$1" = -s ]; then shift 2; for p in "$@"; do echo "Remv $p [1]"; done; fi
EOF
chmod +x "$TMP/bin/dpkg-query" "$TMP/bin/apt-get"

R="$TMP/root"; LOG="$R/var/log/lhpc-slim.log"
export CALLS="$TMP/calls"
cat > "$TMP/list" <<'EOF'
# variant action packages
lite    purge litepkg
desktop purge deskpkg1 deskpkg2
both    purge bothpkg
EOF

# A fresh scratch root: locale dirs, chromium paks, wallpapers and one /etc file naming a wallpaper
# by its REAL path (slim.sh reads /etc text unprefixed).
mkroot(){
  rm -rf "$R" "$CALLS"; : > "$CALLS"
  mkdir -p "$R/var/log" "$R/etc/xdg/pcmanfm" "$R/usr/lib/chromium/locales" "$R/usr/share/rpd-wallpaper"
  for d in de en fr; do mkdir -p "$R/usr/share/locale/$d/LC_MESSAGES"; echo x > "$R/usr/share/locale/$d/LC_MESSAGES/a.mo"; done
  echo x > "$R/usr/share/locale/locale.alias"
  for p in de en-US fr; do echo x > "$R/usr/lib/chromium/locales/$p.pak"; done
  for w in fjord.jpg sunrise.jpg RPiSystem.png RPiSystem_dark.png old.jpg; do echo x > "$R/usr/share/rpd-wallpaper/$w"; done
  echo "wallpaper=/usr/share/rpd-wallpaper/fjord.jpg" > "$R/etc/xdg/pcmanfm/desktop.conf"
}
slim(){ PATH="$TMP/bin:$PATH" LHPC_SLIM_ROOT="$R" LHPC_SLIM_LIST="$1" bash builder/slim.sh "$2" > "$TMP/out" 2>&1; }
tree(){ (cd "$R" && find . ! -path ./var/log/lhpc-slim.log | sort); }
has_line(){ grep -qF -- "$2" "$1" 2>/dev/null; }      # a missing log fails too
no_match(){ grep -q -- "$1" "$2" && return 1; [ $? = 1 ]; }   # 2 = unreadable: fails
no_calls(){ [ -f "$CALLS" ] && [ ! -s "$CALLS" ]; }
row_applied(){ grep -qF -- "$(printf '%-46s %-9s ' "$1" applied)" "$LOG" 2>/dev/null; }

echo "== slim.sh: lite is untouched =="
mkroot; before="$(tree)"
if slim "$TMP/list" lite; then ok "lite exits 0"; else bad "lite exit $?"; fi
t "lite logs its no-op line" has_line "$LOG" "variant=lite — nothing to do"
t "lite calls no dpkg-query/apt-get" no_calls
t "lite changes no file (the log aside)" [ "$(tree)" = "$before" ]

echo "== slim.sh: desktop without a list =="
mkroot
if slim "$TMP/no-such-list" desktop; then ok "no list exits 0"; else bad "no list exit $?"; fi
t "no list logs 'no slim list'" has_line "$LOG" "no slim list at $TMP/no-such-list — nothing to do"
t "no list calls no dpkg-query/apt-get" no_calls

echo "== slim.sh: desktop with a list =="
mkroot
if slim "$TMP/list" desktop; then ok "desktop exits 0"; else bad "desktop exit $?"; sed 's/^/    /' "$TMP/out"; fi
want=$'apt-get -y purge deskpkg1 deskpkg2\napt-get -y purge bothpkg'
got="$(grep '^apt-get -y purge' "$CALLS" || [ $? = 1 ])"
t "purged exactly the desktop and both groups (got: ${got//$'\n'/; })" [ "$got" = "$want" ]
t "the lite entry is never asked about" no_match litepkg "$CALLS"
for k in usr/share/locale/de usr/share/locale/en usr/share/locale/locale.alias \
         usr/lib/chromium/locales/de.pak usr/lib/chromium/locales/en-US.pak \
         usr/share/rpd-wallpaper/fjord.jpg usr/share/rpd-wallpaper/sunrise.jpg; do
  t "kept $k" [ -e "$R/$k" ]
done
for g in usr/share/locale/fr usr/lib/chromium/locales/fr.pak usr/share/rpd-wallpaper/old.jpg; do
  t "pruned $g" [ ! -e "$R/$g" ]
done
for r in "purge deskpkg1 deskpkg2" "purge bothpkg" "locales (keep de*, en*)" \
         "chromium UI translations (keep de, en-US)" "wallpapers (keep referenced)"; do
  t "report row '$r' applied" row_applied "$r"
done

echo "== build-images.yml: both publish steps check the desktop slim report =="
WF=.github/workflows/build-images.yml
[ -r "$WF" ] || { echo "  FAIL: $WF is missing"; exit 1; }
# shellcheck disable=SC2016  # the pattern matches the literal text $v in the workflow
n="$(grep -xE -A1 '[[:space:]]*if \[ "\$v" = desktop \]; then' "$WF" \
     | grep -cF '[ -s "dl/logs-desktop/lhpc-slim.log" ]')" || [ $? = 1 ]
t "2 publish steps run the desktop -s slim-report check (found $n)" [ "$n" = 2 ]
# shellcheck disable=SC2016
n="$(grep -xE -A2 '[[:space:]]*if \[ "\$v" = desktop \]; then' "$WF" \
     | grep -cF '|| { echo "::error::desktop image is missing its slim report"; exit 1; }')" || [ $? = 1 ]
t "2 publish steps stop when the desktop slim report is missing (found $n)" [ "$n" = 2 ]

[ "$fails" -eq 0 ] || { echo "slim tests FAILED"; exit 1; }
echo "slim tests passed"

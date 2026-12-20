# loraham-images — maintenance

A checklist for the repo owner. What CI enforces vs. what is manual, plus the honest limits.

## What the build gates enforce (per variant, in CI)
- base verified before use (Pi: its published sha256; pc: the sha512 pinned in `config/pc-headless.env`);
  codename=trixie + the platform's arch (arm64 on the Pi variants) + layout
  verified on the mount
- `bootstrap-deps.sh --dry-run` (headless variants, lite and pc-headless: any nonzero fails; exit 6 = GUI leaked)
- headless variants (lite, pc-headless): GUI package count == 0 in the sealed rootfs
- `auto-install` reported no failed/blocked stack (GUI/optional skips allowed)
- provisioning marker `/var/lib/lhpc/.provisioned` + `/etc/lhpc-image.json` populated
- **AP DHCP/NAT deps present** (`dnsmasq-base` + nftables/iptables) — else the headless Pi image hands out no address
- seal: no private-key PEM block anywhere, and every key-named file (`*.key`, `id_*`, `.p12`, …) still
  carries the bytes its package shipped (dpkg's checksums); no pip cache; fio, rpcbind and saned not enabled, wayvnc
  on loopback; Debian's `nftables.service` not enabled; LHPC PKI/device secrets (`config/secrets/` contents,
  `secrets.toml`)/host-keys/machine-id gone; account hash ==
  documented onboarding password; `lhpc-growroot.service` armed + `growpart` present (both
  hard-asserted), firstboot `Requires=` it, and the base's systemd `rpi-resize.service` not armed
  beside it
- Gate A2 (throwaway copy, `--private-network`): out-of-box journey — user units, `/healthz`, web
  GUI loads, recovery sshd on all interfaces wherever `SSH_ENABLE=on` (every variant today),
  no stack web-UI page proxied (console listener only; pages are set per radio after Hardware setup), daemon start refused, fresh device PKI + web session key,
  swap fixture, firstboot idempotent, first boot's firewall apply script rendered by root-owned code
  (`bash -n` checked, and that `SocketUser` names the operator's UID; that code root:root, not group/other-writable) — plus the **cold-reboot** gate +
  host-netns-unchanged; on a pc image also: the three NetworkManager profile directories
  (/etc/NetworkManager/system-connections,
  /usr/lib/NetworkManager/system-connections, /run/NetworkManager/system-connections) hold no entry
  and can be inspected, no Wi-Fi panel polkit rule, no desktop-only packages or files (a path or
  package it cannot check fails too), no AP address in the console certificate, the console on
  loopback only; on a desktop image also: the desktop composition (chromium, chromium-common, lightdm, labwc,
  wayvnc) and Chromium as the default browser (`x-www-browser`); every `ok` line that
  `builder/gate-a2-expect.txt` lists for the variant and boot must be in the assert log
- pc boot test (`builder/pc/boot-test.sh`, pc-headless only, after Gate A2; a pc build refuses to start
  without a writable `/dev/kvm`): a sparse copy of the final raw image boots under KVM with OVMF (UEFI),
  with `lhpc-config.txt` (hostname + a random password) on its ESP and the copy grown by 2 GiB with the
  backup GPT left behind, as on a disk bigger than the image; within a 600 s budget (checked between SSH
  calls, each stopped after 60 s, killed 5 s later) the operator logs in over SSH with that password and
  `.firstboot-done` exists, and the root file system is bigger than the raw image
  (`lhpc-growroot` grew the GPT and the filesystem); then the box powers off. Serial console:
  `logs-pc-headless/boottest-serial.log`; a failed login or first-boot check adds `boottest-ssh.err` (the
  final SSH attempt's stderr, possibly empty) and, when they can be read, `boottest-firstboot.log` and
  `boottest-journal.log` (read from the copy once QEMU has exited); every log is best effort and never changes
  the result
- seal: no build-boot state ships: `/var/log/journal` empty (the persistent journal would keep the
  build boot's), no `/var/lib/systemd/timers/stamp-*`, no `chrony.drift`, no `/etc/vnc/updateid`, no LHPC
  console records (`state/` at its baseline, on desktop with Sideband's `sideband/`: no
  maintenance/selfupdate/stackupdates/webserver.json, no web socket, no console locks, `run/` 0700; no
  `config/nginx/lhpc.conf.staged`)
- seal: root has no password login (an empty root field is locked to `!`, then the field must start
  with `!` or `*`); `systemd-networkd-wait-online` masked on the Pi variants, and on pc-headless kept with
  the `--any` drop-in equal to `builder/pc/wait-online-any.conf`; pc-headless also: cloud-init disabled
  with no instance state, root named by `UUID=`/`PARTUUID=` in every grub `linux` line and the fstab `/`
  line, the netplan DHCP default `builder/pc/90-lhpc-default.yaml` present (mode 0600), and password
  login over SSH as on the Pi images: `/etc/ssh/sshd_config.d/50-lhpc-password.conf` equal to
  `builder/pc/sshd-password.conf` (only `PasswordAuthentication yes`), included before the base's own
  `PasswordAuthentication no`, and no other drop-in naming `PasswordAuthentication`
- static gate: `overlay/etc/systemd/journald.conf.d/90-lhpc-persistent.conf` sorts after the vendor's
  `40-rpi-volatile-storage.conf` and holds exactly `Storage=persistent`, `SystemMaxUse=128M`,
  `SystemMaxFileSize=16M`; Gate A2's cold boot still lists the first boot's journal (≥ 2 boots)
- seal also asserts: all four overlay programs executable, and `lhpc-recovery` +
  `lhpc-recovery-ap` armed and requiring nothing (a failed expansion must still leave a way in)
- static gate (`tests/static.sh`, before any build): shellcheck + `bash -n`; the real
  `lhpc-config.txt` parser against valid/misspelled/invalid input; strict phase-boundary detach
  under injected unmount/losetup failures; recovery-AP persisted-profile handling; the
  device-suffix derivation being identical in `lhpc-firstboot` and `lhpc-recovery-ap`; the
  per-platform builder values + size cap, the Pi `image.env` text against `tests/golden/`, the pc
  prebuilt-binary check and the regulatory-domain step per platform (`tests/platform.sh`); the seal's account, platform and
  network checks on fixture roots (`tests/seal-asserts.sh`); and every condition and every option
  passed to another program in the builder, overlay and workflows that reads a variant or platform
  config key or value, and every value or effect that depends on one (given to a program outside
  the scan, written to a file, a pipe or a child environment, or run only in a branch or after an
  early success exit that depends on one), being a reviewed row naming its holder, or `OPEN` for a
  known gap, their number fixed so that a new gap fails the check (`tests/variant-gates.py` against
  `tests/data/variant-gates.txt`; a statement the scan does not follow there fails the scan unless its
  statement is a reviewed row; the script's own diagnostic log,
  `exec > >(tee -a FILE)` (with or without `2>&1`), is not followed (no line reads it back for a decision); any
  other `exec` that redirects output to a file or a pipe, and a line whose output is taken that runs files it does
  not name, stop the scan)
- final compressed size ≤ the platform's cap (hard, fail-closed): 2 GiB (2147483648 bytes) on `pi`,
  1.9 GB (1900000000 bytes, GB = 10^9) on `pc`; a **soft warning** fires below 250 MiB of headroom

## Platform key

`PLATFORM=pi|pc` in `config/<variant>.env` (absent = `pi`) selects the builder's per-platform values:
architecture, root and boot partition numbers, boot mount and the boot file the base must carry there,
size cap and partition table (`mbr` | `gpt`). They live in one place, `platform_load` in `builder/lib.sh`;
build, shrink, Gate A2 and the base check read them from there. Two `lib.sh` hooks hold what differs in
behaviour: `base_fetch` (Pi: the newest published image + its sha256; pc: the pinned Debian cloud image +
sha512, converted to raw) and `gpt_fix` (pc: moves the backup GPT to the disk's new end after a grow or
shrink; a no-op on the Pi's MBR).

## Version numbers

**An image tag and the controller release it carries must be the same version.** `v0.5.1` is the
one exception, an image-only release older than this rule. An image that changes without the
controller changing still takes the controller's next version, so the two lines never drift.

Each image file carries that version in its name, `lhpc-<IMAGE_NAME>-<version>.img.xz` (`IMAGE_NAME` from
`config/<variant>.env`: `pi-headless`, `pi-desktop`, `pc-headless`). `builder/image_names.py` is the only code that
spells the format; the build names the image after the controller version inside it, and a tag release refuses an
image whose version is not the tag's.

## Desktop image slimming

The Desktop image is slimmed at build time so it keeps room under that cap: optional applications
are purged (`builder/slim-packages.list`) and unused message catalogues, Chromium UI translations
and wallpapers are removed (`builder/slim.sh`, Desktop only — headless images are untouched). Both files are
staged into the guest for the build and deleted again at disarm: **nothing of it ships**, no dpkg
rule and no apt pin, so a deployed box keeps normal upgrade behaviour and may legitimately regain
some of it on a later `apt full-upgrade`.

Every group is fail-soft **up to the point where something is actually removed**. A package that
is not installed, a purge that would drag a second package out or quietly install a replacement, a
simulation that fails, a missing keep-anchor, or a wallpaper referenced from `/etc` that is outside
the keep set all mark that group `STALE`/`SKIPPED`: it ships **unpruned and intact** and the build
stays green. Upstream drift costs savings, never function.

Past that point the rule inverts and the build fails. Once a purge or a deletion has begun, a
failure can leave the group half-removed, so "ships intact" is no longer true of anything and the
image cannot be described. `dpkg --audit` is not a substitute: it proves the dpkg database is
consistent, which it would also be after one member was purged and the next one's removal failed.

**When the base OS changes, read `slim-report-desktop.txt`** (published with every Desktop
release, from both the tag and the refresh publisher). `STALE` or `SKIPPED` lines mean upstream
moved something and that saving is gone until the anchors or the package list are updated; the
appended final line gives the real `.img.xz` size and the headroom. Raw bytes freed inside the
guest are **not** compressed bytes saved — text compresses roughly six to one, images barely at
all — so judge the result by that final line, not by the per-entry numbers.

## Honest limits — hardware Gate B only (never claimed CI-proven)
- real Raspberry Pi firmware/device-tree boot, SPI/GPIO, radio operation
- **real rootfs expansion** — CI grows a throwaway copy to *simulate* it, so a broken resize passes CI.
  On a Pi two steps run one after the other, never together. The base's initramfs grows partition 2
  when `cmdline.txt` carries ` resize` (the shipped one does), gives the card a new disk ID and
  removes the token — all before systemd starts. `lhpc-growroot.service` (early oneshot,
  fail-closed) then grows the partition if that did not happen, grows the filesystem and checks the
  size; firstboot `Requires=` it. The base's systemd `rpi-resize.service` is what stays disabled: it
  self-disables during our build boot, so relying on it left the filesystem unexpanded and firstboot
  out of space. **A real Pi first boot must still be smoke-tested after base rolls.**
- **on-radio AP activation + live client DHCP** (nspawn has no wifi device; CI proves the
  address-dependent half and package presence, see R17)
- **the console starting under the unit configuration we actually ship.** Gate A2 injects a
  CI-only drop-in relaxing `ProtectKernelModules` / `ProtectKernelTunables` /
  `ProtectControlGroups` on `lhpc-web` and `lhpc-nginx`, because a non-root user manager cannot
  drop bounding-set capabilities under nspawn (218/CAPABILITIES). So "the console comes up" —
  the product promise — is validated against a *modified* unit set. The shipped hardening is
  never exercised until a real boot.
- **the managed firewall's live ruleset and AP-source filtering** (nspawn has no nftables; the
  first-boot step configures and applies, but only hardware proves what is actually reachable)
- **fallback recovery AP** (`lhpc-recovery-ap`): force `lhpc-growroot` to fail on a real Zero and
  confirm from another device that `lhpc-recovery-<suffix>` appears, SSH answers, firstboot stays
  blocked, and the handover is clean once expansion is restored.
- **`step_timezone`** on real hardware (CI asserts the parser, not `/etc/localtime`)
- **pc-headless:** the boot test proves a UEFI boot under KVM with OVMF, a virtio disk and network
  card, DHCP, password login over SSH, first boot with the ESP's `lhpc-config.txt`, and the GPT and
  file system growth. Real PC firmware, disks and network cards, radios on a PC, VirtualBox and
  VMware are unproven.

## First boot: resume and re-run
`run_step` marks each step done under `/var/lib/lhpc/firstboot.d`, so a failed boot resumes
rather than repeating work. The resolved `lhpc-config.txt` overrides are fingerprinted: when they
change, the markers are dropped and the whole sequence re-runs, so an operator's correction to
`PASSWORD`/`HOSTNAME`/etc. takes effect instead of being silently skipped.

Root runs no firewall code the operator account can change. `lhpc` runs as the operator, so root
takes only the candidate (the rules, JSON) from `lhpc firewall --script`, checks it and renders the apply
script itself, for the operator's user id so that LHPC may apply its later changes, with
`/usr/local/lib/lhpc-firstboot/fw-render.py` and LHPC's own firewall code, which the
build copies root-owned from the installed LHPC commit (a release build checks that commit against
the release's; provision refuses a working tree that differs in the firewall files). Gate A2 checks
both (list above).

Completion is a guarded transaction. Redaction of `PASSWORD=`/`AP_PSK=` must happen *before*
`.firstboot-done` — otherwise an interruption between them leaves those credentials in plaintext
on the FAT partition and the unit condition guarantees nothing ever returns to clean them. But
that ordering alone would strand a box: the next boot finds `REDACTED`, which the parser refuses.
So `/var/lib/lhpc/.firstboot-finalizing` is written first, and a boot that finds it finishes the
transaction (idempotent redaction, marker, disable) **without replaying any step** — every step
had already succeeded. `.firstboot-done` is written before the finalizing marker is removed, so a
power loss after that point is harmless. Each transition is `sync`ed — the transaction spans
the FAT boot config and the ext4 markers, and unsynced writes can persist out of order in
either direction — and the redaction is verified by reading the file back rather than
trusting `sed`'s exit status. On the headless Pi image the finalizer also hands the radio back (delete
`lhpc-recovery-ap`, activate `lhpc-ap`) before declaring completion, because
`lhpc-recovery-ap` runs first and only stands down when `.firstboot-done` already exists.

Re-running first boot on a COMMISSIONED box is not a supported operation, and the obvious
recipe is a trap. `lhpc-firstboot.service` disables itself on success and carries
`ConditionPathExists=!/var/lib/lhpc/.firstboot-done`, so deleting state files alone does nothing.
If you force it anyway: completion has already rewritten `PASSWORD=`/`AP_PSK=` in
`lhpc-config.txt` to `REDACTED` (the parser now refuses that value rather than setting your
password to the literal word); the headless Pi image recreates its AP unconditionally, resetting an operator key
set later with `nmcli`; and a missing `device_pki.done` reissues both CAs, invalidating every
client certificate already in a browser. Change settings on a live box with the ordinary tools —
`lhpc config`, `lhpc webserver …`, `passwd`, `nmcli` — not by replaying first boot.

Because a rerun replays the WHOLE sequence, the steps must be convergent, not just skippable:
- `device_pki.done` is the one marker PRESERVED across a config-change rerun. `webserver init`
  over an existing PKI is refused (exit 1 — recreating the CAs is destructive), so replaying the
  step would loop forever; if the first attempt never got that far there is no marker and
  initialisation still runs. Do NOT gate this on `lhpc webserver verify`: that command also
  validates nginx config, the console unit and the exposure plan, so an attempt that died at
  expose/console would fail it *with* the PKI present and run init anyway. An existing PKI is
  kept as-is, so changing `HOSTNAME` later leaves the old `<host>.local` SAN — access by IP is
  unaffected; reissue deliberately with `lhpc webserver init --confirm-recreate`. When the marker
  IS absent the step inits with `--confirm-recreate`, because creation and the marker are not
  atomic: a power cut in between leaves CA material that a plain init would refuse forever. Safe
  only in that bounded case — the sealed image ships no PKI, so anything present came from an
  interrupted, uncommitted attempt.
- `expose` restores a loopback-only console when the resolved scope is not `ap`, and `callsign`
  clears a previously applied callsign when `CALL` is empty or `N0CALL`. Both are required
  convergence operations, so a failure fails the step — it must not be marked done while the old
  exposure or callsign is still live.
- `ap`/`confirm_ap` are deliberately NOT marker-tracked: radio ownership is re-established on
  every incomplete boot, otherwise an unchanged retry could finish while `lhpc-recovery-ap` still
  held the radio and leave a "complete" box advertising the recovery SSID.

## Repairing images built before the ownership fix

Images built before the overlay copy was corrected shipped `/`, `/etc`, `/etc/systemd`,
`/etc/systemd/system`, `/usr`, `/usr/local`, `/usr/local/sbin` **and every overlay file inside
them** owned by the operator account (uid 1001), not root. `cp -a` preserved the CI checkout's
uid, and uid 1001 is the operator inside the image. Owning a directory means being able to create,
rename and unlink its entries, so the operator could replace anything in `/etc` without sudo.

Fresh images are fixed at the source (`build.sh` copies with `--no-preserve=ownership,mode`, and
`seal.sh` fails the build if any overlay-mapped object is not root-owned). An already-flashed box
cannot heal itself — repair it from a checkout of this repo at the matching commit:

```bash
cd loraham-images
sudo chown -h root:root /
while IFS= read -r -d '' rel; do sudo chown -h root:root "/$rel"; done \
  < <(find overlay -mindepth 1 -printf '%P\0')
```

That walks the same source tree the image was built from, so it repairs exactly the objects that
were affected — files and symlinks included, which a fixed list of directories would miss. Do
**not** use `chown -R root:root /etc` or `/usr`: those trees legitimately contain non-root-owned
files, and a recursive chown would destroy that.

Verify:

```bash
stat -c '%U:%G %n' / /etc /usr /usr/local/sbin/lhpc-firstboot   # all root:root
```

`assets/desktop` is deliberately not part of the walk: those files are newer than the defect and
are installed explicitly root-owned, so they were never affected.

## Routine release
- Re-run the workflow (dispatch or tag `v*`); artifacts + logs upload. A HAND-MADE `v*` tag
  publishes per variant **independently** (the headless image can release while Desktop is still red/oversized).
- **An automated release is all or nothing.** A tag whose annotation starts with `auto-release:`
  must also carry a `lhpc-commit: <40 hex>` line — the controller release it stands for — or the
  run fails at `precheck` rather than falling back to hand-made behaviour. The build then refuses
  unless the resolved AND installed controller is exactly that commit (no "main advanced"
  tolerance), every variant of the run (all three, minus the withheld ones) must be present with its
  evidence, and the release is staged as a
  **draft**, its assets read back and compared byte for byte, and only then published and marked
  latest. The annotation is uploaded as the `AUTO-RELEASE` asset: that marker, not the tag name,
  is what identifies a release as automated.
- **`withhold:`** An automated tag may carry one `withhold: <variant> ...` line: the images the
  release bot's per-image gate withheld. `precheck` reads it and leaves those variants out of the
  build matrix (`builder/tag-matrix.sh`); a name this repository does not build is ignored. The
  bot withholds only the PC image.
- **Variants and runners:** a release tag and a repair of one build every variant (lite, desktop,
  pc-headless) minus the withheld ones; a dispatch builds the `variant` it names (`both` = the Pi
  pair, `all` = all three); a refresh builds the Pi pair. Each variant builds on the native runner
  of its platform (`builder/tag-matrix.sh`): `ubuntu-24.04-arm` for `pi`, `ubuntu-24.04` for `pc`.
- **Retention:** after a complete publish — automated or hand-made, since the rule is about a
  release's position in the series — `builder/prune-releases.py` keeps the three
  newest patches of the CURRENT minor line and deletes the rest of that line. Deletion stops at
  the `.0` that opens the line: neither it nor anything below it is ever a candidate, so a minor
  stays answerable however many patches come and go above it. The boundary is read from every
  published release, because a `.0` is normally a maintainer's; drafts do not move it.
  Complete means the publisher's whole asset set, so an incomplete attempt neither counts toward
  the three nor is deleted — it is what a retry looks for. Who cut a release does not decide
  this: a hand-made patch inside the range goes like any other. It never touches a draft
  (somebody's retry) or any tag — a tag is how "image v0.3.1 carried controller c54a90f" stays
  answerable after the assets are gone. A prune failure is a warning, not a failed release, and
  says so, because a step that only reddens is a step nobody opens. It reads the releases through the REST
  endpoint: `gh release list` has no `assets` field, and asking for one fails the call. Retention is bounded per line, not overall: an older line keeps every release
  it had, so total storage grows with the number of minors rather than staying at three.
- **Repairing a published attempt:** dispatch with `publish_to_tag: vX.Y.Z` (and optionally
  `expected_lhpc_sha` as a cross-check). The tag is never moved and the controller identity
  never changes. By default the builder is checked out AT that tag, so the repair rebuilds what
  the tag describes. A repair that exists BECAUSE the builder was broken needs the fix, so
  `builder_ref` selects a different builder revision — and whichever is chosen is both the one
  that runs and the one recorded as `image_build_commit`. Recording a revision the build did not
  execute would make the provenance a claim about code that never ran. A tag whose builder has no
  PC image build (every tag up to v0.14.8) builds the Pi pair; `builder_ref=main` on such a tag adds
  a pc-headless row on a controller no PC image was proven on (v0.14.8's fails the composition
  check), so a builder fix for such a repair goes on a branch off the tag's own builder. A tag up to
  v0.15.0 publishes unversioned image names: repair it with that tag's own builder, and check its asset
  list by hand, since the release bot checks the versioned names only.
  A tag up to v0.16.14 publishes `components-lite.txt` and `components-desktop.txt`. Start its repair from the
  tag itself: `gh workflow run build-images.yml --ref vX.Y.Z -f publish_to_tag=vX.Y.Z`. Started from `main`, it
  adds the new names beside the old ones.
- **Composition is checked inside the image**, not inferred here: `builder/check-composition.py`
  runs against the lhpc the image installed and asks LHPC's own code both questions — which
  components may legitimately be absent (`gui_unavailable_components`, so a headless image may lack
  Sideband and the Voice GTK variant and nothing else) and whether each installed component
  really is its pinned commit (the source-registry and binary-receipt verifiers). The readable
  `components-*.txt` stays as evidence beside it; it is not the check.
- **The changelog entry is proportional to the change.** When the only changed input is the
  `loraham-pi-control` commit — pins, binaries, base and this repo all unchanged — one line is the
  whole entry: *Rebuild on `loraham-pi-control` vX.Y.Z (`<sha>`); see that repo's changelog.* Write
  a paragraph only when an image input actually moved (a pin, a republished binary, a base roll or
  a change here), and say which. The published release bodies are empty by design; this file is
  milestones, not a second copy of the controller's changelog.
- **`precheck` refuses a binary index that cannot satisfy the manifest**, before the build starts
  (`builder/check-binary-index.py`, run offline against fixtures by `tests/static.sh`). It is driven
  FROM the manifest on `loraham-pi-control` `main` — the same source the build resolves — so a
  missing binary stack or a missing covered component fails too, not only a drifted sha. It reads
  the index the manifest's `[stack.binary] index_url` names (index.json when none is named), schema
  2 or 3. It checks each CPU type the run builds (a Pi image `aarch64-trixie`, the PC image
  `amd64-trixie`, from the variant's `PLATFORM`) against that type's entries only, and any of a
  stack's entries for that type may match. The failure costs seconds at the top of the run instead
  of an hour into provisioning.

## Base image roll
- `BASE_URL`/`BASE_SHA256` are RESOLVED each run (latest official build) and verified together; a
  base roll is the one change that can break provisioning silently — read the logs.
- **Brittle external dependency (fail-closed):** `resolve-base.sh` scrapes the Raspberry Pi OS
  autoindex HTML with two `curl | grep -oE` passes and has **no fallback** (the `*_REF` values were
  deliberately removed). If Raspberry Pi changes that page's format, **every build stops** until the
  scraper is rewritten. This is intentional (a wrong base is far worse than no build), but it is the
  single most fragile upstream coupling — check here first if all builds suddenly fail to resolve a base.
- **Kernel/bootloader/firmware are PINNED to the base image**, not separately upgraded. They are held
  during the in-container `apt full-upgrade` (nspawn cannot regenerate an initramfs), so they stay at
  the base version and advance only when the base rolls. All other packages ARE brought current. The
  build fails closed if any hold survives or `update-initramfs` isn't restored to the real binary.

## Monthly OS refresh (dated releases)
- **Why it exists:** every build resolves the latest official base and runs a full-upgrade, so any
  build produces a current image. Between releases nothing triggered one. The release bot only
  tags when an eligible **pin** moves, so a quiet month left the image on the download page ageing
  on its security updates. `schedule: '0 4 1 * *'` closes that; `refresh: true` on a dispatch does
  the same on demand.
- **What it publishes:** a **dated** release, `img-YYYY.MM.DD-HHMM` — never a `v*` one — and only
  when `builder/signature.py` says the full signature (base + packages + controller + component
  composition) differs from the newest existing release. Identical means finish green, no
  duplicate.
- **"Changed" is currently broader than "the OS changed", and that is a live decision.**
  `signature.py` also signs `image_build_commit`, deliberately. The consequence: a
  month in which this repository received **any** commit, a documentation one included, makes the
  next refresh publish a dated release even when the base, packages, controller and composition
  are all identical. Measured, not assumed: an identical rebuild produces an identical signature
  and publishes nothing; a rolled base changes it; a changed builder revision alone also changes
  it. That is bounded waste, not a correctness problem, and narrowing it would mean undoing an
  audited decision — so it is recorded here rather than quietly changed.
- **This is the deliberate exception to "an automated publication is a controller release or
  nothing".** A refresh IS complete and identified — both variants, the full evidence set, and a
  provenance record naming the controller commit and the builder revision that ran. What it is
  not is a controller *release*, and its tag must never look like one.
- **The Pi pair only.** A refresh builds controller `main` with no release gate verdict, so it
  never carries a PC image; the install pages send PC users to the newest release that lists one.
- **Both variants or none.** The dated release can become GitHub's `latest`, and the install pages
  send people to `/releases/latest`, so a headless-only refresh would advertise a Desktop image that is not
  there — and its signature would differ from the previous two-image one purely because Desktop
  was missing, i.e. a failed build would read as "something changed". `publish-tag` keeps its
  per-variant independence for hand-made tags; the refresh does not get it.
- **It cannot disturb the release bot.** `prune-releases.py` reads `v<major>.<minor>.<patch>` and
  skips everything else, so a dated release is neither deletable by retention nor able to move the
  minor line retention protects. The bot addresses images **by tag** and finds its own build by
  `head_branch == <tag>`; a refresh runs on `main` and matches nothing it looks for.
- **Known interaction, accepted:** a refresh and a bot release use different concurrency groups,
  so in principle both could build at once. The schedules make it near-impossible (bot: Mondays
  21:30 UTC; refresh: the 1st at 04:00 UTC) and correctness does not depend on it — the bot waits
  on its own run id. Serialising them was rejected: it could park the bot's image behind a
  five-hour refresh and burst its stage bound.

## LHPC + binary channel (pin-of-pins)
- Each run resolves `loraham-pi-control` `main` and records the installed SHA in
  `/etc/lhpc-image.json`; that commit pins daemon/bridge/meshcom-qemu/firmware, and the binary
  channel pins artifact shas.
- The recorded SHA is only as durable as the commit it names. If that commit is later amended or
  force-pushed in `loraham-pi-control`, an already-published image cites something unreachable
  from `main` — and a provenance SHA that will not resolve is the first thing anyone reaches for
  on a bug report. Nothing here can prevent it (the SHA is resolved at job start; the rewrite
  happens afterwards), so the rule is simply: do not build against a commit you intend to rewrite.
- **Cross-repo dependency:** the binary stacks only install when `lhpc-binaries` has artifacts
  matching the resolved `main` manifest pins. If `main` outruns the channel the run fails those
  stacks by design (no `--source pinned` workaround) — rebuild `lhpc-binaries`, then re-run.
- **Every controller release is followed by an image:** the artifacts and the pins are baked in,
  so a release without its image would leave new users on an older controller. Minor and patch
  alike.

## Dependencies to keep an eye on
- `INVOCATION_ID`-unset operator path (delta-7 focused test): revalidate against new LHPC SHAs.
- The base's first-user mechanism (userconf/custom.toml) — inspected per base, not hardcoded.

## Upstream asks (not implemented here)
- `install.sh --ref <sha|tag>` for pinned-not-recorded reproducibility.
- Gate B: self-hosted Pi runner + Zero-2W DUT for the hardware-only properties above.

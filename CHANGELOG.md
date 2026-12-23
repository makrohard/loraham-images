# Changelog

Milestones only. Full detail is in the commits and in [`docs/maintenance.md`](docs/maintenance.md).

## v0.17.2
- Rebuild on `loraham-pi-control` **v0.17.2** (`6a336fc`); see that repo's changelog.

- Headless: the Pi's own Wi-Fi (and the recovery one) is WPA2 only. A Pi Zero 2 W refused to let devices join.
- Headless: the first start finishes with a network cable plugged in. It stopped before the console opened.

## v0.17.1

- Rebuild on `loraham-pi-control` **v0.17.1** (`5338cd4`); see that repo's changelog.

## v0.17.0
- Rebuild on `loraham-pi-control` **v0.17.0** (`12927f8`); see that repo's changelog.
- mdview blocks form submissions from documents, including fake login forms.
- A fresh image needs no firewall command: LHPC applies its own firewall changes from the first boot on.

## v0.16.15
- Rebuild on `loraham-pi-control` **v0.16.15** (`ba33c5d`); see that repo's changelog.
- The component reports of new releases are named like their images: `components-pi-headless.txt` (was
  `components-lite.txt`) and `components-pi-desktop.txt` (was `components-desktop.txt`).

## v0.16.14
- Rebuild on `loraham-pi-control` **v0.16.14** (`b55bbb6`); see that repo's changelog.

- mdview runs no script from a document. Malformed configuration lines, unknown keys and non-printable values are
  reported by line number without reproducing the offending input.
- SSH that you switched off stays off after a reboot (the recovery start ends with the first setup).

## v0.16.13
- Rebuild on `loraham-pi-control` **v0.16.13** (`727e18c`); see that repo's changelog.
- First boot applies the firewall through root-owned code only: it takes just the rules from the
  operator's `lhpc` output and renders the apply script itself.
- The image build checks the binary index per CPU type (Pi `aarch64-trixie`, PC `amd64-trixie`): a PC image
  whose amd64 binaries are missing now stops before the build, not an hour into provisioning.
- mdview renders into a private per-user folder instead of /tmp; first boot writes its config fingerprint
  root-only (0600) and the operator's own labwc keyboard file as the operator.

## v0.15.3
- Rebuild on `loraham-pi-control` **v0.15.3** (`147c47a`); see that repo's changelog.

- **Breaking:** images are named `lhpc-pi-headless-<version>.img.xz`, `lhpc-pi-desktop-…` and `lhpc-pc-headless-…`
  (+ `.sha256`); scripts using the old `loraham-lhpc-*` names take the new ones or link the latest release page.
- The install guide moved to `docs/install-pi-image.md` and `docs/install-pc-image.md`; the PC page adds VMs on any
  hypervisor, the web GUIs from your computer with a client certificate, and a USB radio in the VM.

## v0.15.0

- Rebuild on `loraham-pi-control` **v0.15.0** (`0b7f732`); see that repo's changelog.

## v0.14.9

- Rebuild on `loraham-pi-control` **v0.14.9** (`6a925eb`); see that repo's changelog.
- An automated release tag's `withhold:` line leaves the images the release bot's gate withheld out of the build.
- Release tags now also build and publish a PC image (x86, headless); before it is published it boots in a virtual
  machine and answers SSH with the password from its config file.

## v0.14.8

- Rebuild on `loraham-pi-control` **v0.14.8** (`3b1528d`); see that repo's changelog.

## v0.14.7

- Rebuild on `loraham-pi-control` **v0.14.7** (`aff87f5`); see that repo's changelog.

## v0.14.6

- Rebuild on `loraham-pi-control` **v0.14.6** (`0a2c8fc`); see that repo's changelog.

## v0.14.5

- Rebuild on `loraham-pi-control` **v0.14.5** (`7bfb490`); see that repo's changelog.

## v0.14.4

- Rebuild on `loraham-pi-control` **v0.14.4** (`389920c`); see that repo's changelog.

## v0.14.3

- Rebuild on `loraham-pi-control` **v0.14.3** (`85ebe80`); see that repo's changelog.

## v0.14.2

- Rebuild on `loraham-pi-control` **v0.14.2** (`dcda0cd`); see that repo's changelog.

## v0.14.1

- Rebuild on `loraham-pi-control` **v0.14.1** (`1995d68`); see that repo's changelog.
- First boot proxies no stack web page: since LHPC 0.14 a page is per radio and a fresh image has none yet; set pages
  in the console after Hardware setup. The docs' commands name the instance (`<stack>@<rid>`).

## v0.14.0

- Rebuild on `loraham-pi-control` **v0.14.0** (`96669e2`); see that repo's changelog.

## v0.13.8

- Rebuild on `loraham-pi-control` **v0.13.8** (`0a4ba47`); see that repo's changelog.

## v0.13.7

- Rebuild on `loraham-pi-control` **v0.13.7** (`ab39ddc`); see that repo's changelog.

## v0.13.6

- Rebuild on `loraham-pi-control` **v0.13.6** (`b7b47cf`); see that repo's changelog.

## v0.13.5

- Rebuild on `loraham-pi-control` **v0.13.5** (`05b970d`); see that repo's changelog.

## v0.13.4
- Rebuild on `loraham-pi-control` **v0.13.4** (`646e2f5`); see that repo's changelog.

## v0.13.2
- Rebuild on `loraham-pi-control` **v0.13.2** (`c6b2fbc`); see that repo's changelog.

- The pre-build binary index check reads the index the manifest names (`index-v3.json`, schema 3, since
  `loraham-pi-control` 0.12.11); it refused the v0.12.11 build.

## v0.12.11

- Rebuild on `loraham-pi-control` **v0.12.11** (`f580e4a`); see that repo's changelog.

## v0.12.10

- Rebuild on `loraham-pi-control` **v0.12.10** (`84f1b46`): MeshCom runs the stock firmware under QEMU, and kernel
  chip selects serialise the SPI bus. See that repo's changelog.
- The system journal is kept across reboots, capped at 128 MiB (`sudo journalctl -b -1` shows the previous boot); no
  journal, timer stamp, clock drift or VNC id from the image build ships.

## v0.12.9

- Rebuild on `loraham-pi-control` **v0.12.9** (`eb9673a`): `lhpc update <stack>` also updates the stack's
  installed optional components. See that repo's changelog.

## v0.12.8

- Rebuild on `loraham-pi-control` **v0.12.8** (`1f6aaf9`): the controller waits briefly for a just-started
  component's process identity, and the release check no longer reads an exited program as stalled. See that
  repo's changelog.

## v0.12.7

- Rebuild on `loraham-pi-control` **v0.12.7** (`482da2f`); see that repo's changelog.

## v0.12.6

- Rebuild on `loraham-pi-control` **v0.12.6** (`b5d651d`): a test-helper fix, no change on the box. See that
  repo's changelog.

## v0.12.5

- Rebuild on `loraham-pi-control` **v0.12.5** (`a9f23a0`): test-lab and test fixes, no change on the box. See
  that repo's changelog.

## v0.12.4

- Rebuild on `loraham-pi-control` **v0.12.4** (`2825823`): after a binary install the console's task banner
  says "Next: Start.". See that repo's changelog.

## v0.12.3

- Rebuild on `loraham-pi-control` **v0.12.3** (`d5fe3a0`): the console's update says "Already up to date" when
  nothing is new, and the dependency note names what a headless box can skip. See that repo's changelog.

## v0.12.2

- Rebuild on `loraham-pi-control` **v0.12.2** (`3f2a8c2`): fixes from the live matrix (band conflicts, the
  console's shared-SPI warning, a console Stop survives a reboot) and the firewall no longer flags the access
  point's NetworkManager table. See that repo's changelog.

## v0.12.1

- Rebuild on `loraham-pi-control` **v0.12.1** (`744c069`): boot restore accepts the next release's units;
  the MeshCore CLI's dependencies move to meshcore 2.3.15. See that repo's changelog.

## v0.12.0

- Rebuild on `loraham-pi-control` **v0.12.0** (`83d6367`), the consolidation release: updates rebuild what they
  change and say what is still needed; clearer refusals with their remedy; the shared-SPI warning for daemon 433 +
  Meshtastic 868. See that repo's changelog.

## v0.11.11

- Rebuild on `loraham-pi-control` **v0.11.11** (`35923b8`), the full code-review bundle: build steps end on a stall,
  not on the clock; a firewall re-apply notice after an update that changes the helper; recovery and PKI fixes. See
  that repo's changelog.

## v0.11.10

- Rebuild on `loraham-pi-control` **v0.11.10** (`e5187f7`); see that repo's changelog.

## v0.11.9

- Rebuild on `loraham-pi-control` **v0.11.9** (`c60028f`); see that repo's changelog.

## v0.11.8

- Rebuild on `loraham-pi-control` **v0.11.8** (`220179c`); see that repo's changelog.

## v0.11.7

- Rebuild on `loraham-pi-control` **v0.11.7** (`2f44c74`); see that repo's changelog.

## v0.11.6

- Rebuild on `loraham-pi-control` **v0.11.6** (`ffa7c11`); see that repo's changelog.

## v0.11.5

- Rebuild on `loraham-pi-control` **v0.11.5** (`1c4c7b3`); see that repo's changelog.

## v0.11.4

- Rebuild on `loraham-pi-control` **v0.11.4** (`18b04ed`); see that repo's changelog.

## v0.11.3

- Rebuild on `loraham-pi-control` **v0.11.3** (`9a6359f`); see that repo's changelog.

## v0.11.2

- Rebuild on `loraham-pi-control` **v0.11.2** (`799b6f4`); see that repo's changelog.

## v0.11.1

- Rebuild on `loraham-pi-control` **v0.11.1** (`498e174`); see that repo's changelog.

## v0.11.0

- Rebuild on `loraham-pi-control` **v0.11.0**; see that repo's changelog.
- First boot's error messages say "(staying armed)" once instead of twice.
- README (EN+DE): how to change the MeshCore repeater's admin password (and that an over-the-air admin login
  wrote it into the node's log from 0.2.8 up to 0.10.0), why Meshtastic peers stop reaching the box after a
  re-flash, and `lhpc doctor`'s clock line to check before issuing the first client certificate.

## v0.10.0

- The seal removes RealVNC's server key, which the build left in `/root/.vnc/private.key` (the
  same key on every card), and fails on any key-named file whose bytes are not the bytes its
  package shipped.
- The build's pip cache no longer ships: the CI builds came out about 160 MB smaller on Desktop and
  60 MB smaller on Lite.
- Desktop: fio's job server, rpcbind and saned are disabled, and wayvnc listens on 127.0.0.1 only.
- Debian's `nftables.service` is disabled on both variants, so a fresh box no longer reports
  "foreign rules".
- Desktop's firewall carries no access-point rules; only Lite, which makes an AP, gets them.
- First boot no longer logs a failed `lhpc-nginx` start before the device certificate exists.
- `ssh lhpc@<box> lhpc …` finds `lhpc` without a login shell.
- MeshCom: the firmware is built from the temporary fork's `lhpc-speed` branch (two speed fixes
  offered upstream); the README names Espressif QEMU (GPL-2.0), which ships inside the MeshCom
  artifact, and where its complete source is published.

## v0.9.2

- Rebuild on `loraham-pi-control` **v0.9.2** (`71c0d39`): the MeshCom QEMU build now fetches the
  firmware **pin** (`80b85a5` = v4.35t.09.20) — the first real MeshCom firmware change since 0.2.10
  (every earlier artifact contained a hardcoded 674413c); the QEMU overlay was rebased and the
  meshcom binary republished. `lhpc stack restart` brings optional components back. See that
  repo's changelog and its live-test proof.

## v0.9.1

- Rebuild on `loraham-pi-control` **v0.9.1**: the Reticulum LoRa interface's short-term airtime
  guard defaults to 33 % (was 5 %/10 %), after a live test against a real RNode showed the box
  could receive but not send multi-frame transfers at the old default; see that repo's changelog.
  Pins unchanged since v0.8.3; no binary rebuilt.

## v0.9.0

- Rebuild on `loraham-pi-control` **v0.9.0** (`1dfc5e8`) — the openHop plugin manager runs as
  part of the MeshCore repeater; see that repo's changelog. Pins unchanged since v0.8.3, so the
  binaries published there satisfy this manifest and no binary is rebuilt for this tag.

## v0.8.3

- Rebuild on `loraham-pi-control` **v0.8.3** (`8f44ff3`); see that repo's changelog.

## v0.8.1

- Rebuild on `loraham-pi-control` **v0.8.1** (`d3233b4`): chat is an ordinary pinned source. The
  v0.8.0 image build failed its composition check because chat's `artifact` flag installed the
  daemon repository's branch tip (a documentation commit past the pin); this image is the first
  built from 0.8.x. Pins unchanged since v0.7.0; no binary rebuilt.

## v0.8.0

- Rebuild on `loraham-pi-control` **v0.8.0** (`89e5c4a`) — GPS Monitor under Position (GPS); see
  that repo's changelog. Pins unchanged since v0.7.0, so the three binary artifacts published at
  cd7e1f3 still satisfy the manifest and no binary is rebuilt for this tag.

## v0.7.0

- Rebuild on `loraham-pi-control` **v0.7.0** (`cd7e1f3`) — LoRaHAM daemon **1.1.1**, MeshCom QEMU
  overlay at 17 dBm, the firstboot clock gate (a Lite box commissions without a verified clock and
  normalises its PKI when time arrives — proven by Gate A2 on this builder and from zero on hardware),
  and build-input records for lhpc-shipped assets; see that repo's changelog. All three binary
  artifacts (daemon, meshtastic, meshcom) are rebuilt at the tagged controller commit.

## v0.6.2

- Rebuild on `loraham-pi-control` **v0.6.2** (`e074424`): LoRaHAM daemon **1.0.0** and the KISS TNC
  0.6.2; see that repo's changelog.

## v0.6.0

- Rebuild on `loraham-pi-control` **v0.6.0** (`73a997b`) — GPS time source; see that repo's
  changelog. First image with chrony and gpsd instead of `systemd-timesyncd`.

## v0.5.1

- Desktop image slimmed at build time: **−306 MiB**, headroom to the 2 GiB cap 81 → 387 MiB.
  Nothing persistent ships; each Desktop release carries a `slim-report-desktop.txt`.
  Same controller as v0.5.0 (`35ed070`). Lite unchanged.

## v0.5.0

- Rebuild on `loraham-pi-control` **v0.5.0** (`35ed070`); see that repo's changelog.

## v0.4.4

- Rebuild on `loraham-pi-control` **v0.4.4** (`950a888`); see that repo's changelog.

## v0.4.1

- Rebuild on `loraham-pi-control` **v0.4.1** (`97fd1c4`); see that repo's changelog.

## v0.4.0

- Rebuild on `loraham-pi-control` **v0.4.0** (`c3f8d0a`); see that repo's changelog. The daemon and
  the shared chat source move to `82c82c3` (the restructured daemon repository), the KISS TNC to
  `e7646c1` and openhop-repeater to `c02b3cb`; the daemon binary was republished from the tagged
  v0.3.16 commit before this image. v0.4.0 is the release whose full test matrix ran on the
  reference box.

## v0.3.15

- Rebuild on `loraham-pi-control` **v0.3.15** (`f3db4aa`); see that repo's changelog.

## v0.3.14

- Rebuild on `loraham-pi-control` **v0.3.14** (`4afef73`); see that repo's changelog.

## v0.3.12

- Rebuild on `loraham-pi-control` **v0.3.12** (`ac5497c`): the Meshtastic artifact now records
  the web-client and CLI versions it was built with, in a file beside its completion marker, and
  the controller refuses to call an artifact current when they do not match the manifest. The
  Meshtastic binary was republished from the tagged commit before this image. No other product
  change on the box; source pins otherwise unchanged since v0.3.7.

## v0.3.11

- Rebuild on `loraham-pi-control` **v0.3.11** (`b2b92e2`): CI lints the test lab, matching the
  gate CONTRIBUTING already documented. No product change on the box. Source pins and binaries
  unchanged since v0.3.7.

## v0.3.10

- Rebuild on `loraham-pi-control` **v0.3.10** (`dce430f`): Voice is an ordinary pinned source, so
  an install lands on and verifies the manifest pin instead of the branch tip. Source pins and
  binaries unchanged since v0.3.7.

## v0.3.9

- Rebuild on `loraham-pi-control` **v0.3.9** (`26c073e`): files a user or a stack adds to a
  managed source checkout now survive `lhpc update` instead of blocking it. Source pins and
  binaries unchanged since v0.3.7.

## v0.3.8

- Rebuild on `loraham-pi-control` **v0.3.8** (`a59312a`): the release-verification lane's
  assertions, no product change on the box. Source pins and binaries unchanged since v0.3.7.
- An image repair now RUNS the builder revision it records: `builder_ref` selects it, the job
  checks that revision out and `image_build_commit` is what actually ran. It used to check out
  the tag's builder while recording the dispatch revision, so a repair could never contain the
  fix it was dispatched for.
- Retention reads the releases through the REST endpoint. `gh release list` has no `assets`
  field, so asking for one failed the call and no pruning happened at all. Completeness now
  means the publisher's whole asset set, so an incomplete attempt neither counts toward the
  three retained nor is deleted.
- The GUI omission allowance is Lite's alone. Desktop may omit nothing, must have its toolkit,
  and must have BUILT its GUI components — Voice's GTK app shares a checkout with the terminal
  variant, so a matching source never proved it.

## v0.3.7

- Rebuild on `loraham-pi-control` **v0.3.7** (`76b6ad2`); see that repo's changelog.

## v0.3.6

- Rebuild on `loraham-pi-control` **v0.3.6** (`063a475`): a default install now lands on the
  release's pins, so this image ships the pinned composition instead of the branch tips of the
  day. Source pins and binaries unchanged.
- An image is cut for every controller release and for nothing else: the monthly schedule and its
  dated `img-*` releases are gone. A month in which only Debian packages moved produces no image;
  those updates reach existing boxes through `apt`.
- A release tag whose annotation says `auto-release:` must name the controller commit it stands
  for (`lhpc-commit: <sha>`). The build then refuses any other controller, publishes only with
  BOTH variants and their evidence, stages the release as a draft, reads its assets back and
  compares them, and only then publishes it as latest.
- `builder/check-composition.py` runs inside the image and asks LHPC's own code what may be
  absent here (its GUI predicate) and whether every component really is its pinned commit (its
  identity verifiers), instead of reading the human-readable component report.
- Retention: the three newest complete automated releases are kept; hand-made releases, drafts
  and all tags are never touched.
- A published attempt can be repaired without a new controller release: dispatch with
  `publish_to_tag`.

## v0.3.5

- Rebuild on `loraham-pi-control` **v0.3.5** (`b4ad26a`): test-suite rework only — no product
  behaviour change. Source pins and binaries unchanged since v0.3.1.
- `precheck` fails the build when the published binary index cannot satisfy the manifest on
  `loraham-pi-control` `main` — a missing binary stack, a missing covered component, a drifted sha
  or an unreadable index schema — instead of dying an hour later inside `auto-install`.
- The changelog entry for a rebuild whose only changed input is the LHPC commit is one line.

## v0.3.3

- Rebuild on `loraham-pi-control` **v0.3.3** (`f113028`): documentation only — one canonical owner
  per subject and the release-matrix rule. Source pins and binaries unchanged since v0.3.1.

## v0.3.2

- Rebuild on `loraham-pi-control` **v0.3.2** (`b57fa3f`): internal restructuring of the controller
  (core service coupling reduced, no behaviour change), CI coverage measurement on. Source pins and
  binaries unchanged since v0.3.1.

## v0.3.1

- Rebuild on `loraham-pi-control` **v0.3.1** (`c54a90f`): Meshtastic serves the newest web client
  (meshtastic/web v2.7.2, pinned and sha256-verified by the controller) from the republished
  meshtastic binary; source pins unchanged. An image is re-cut whenever a binary is republished.

## v0.3.0

- Rebuild on `loraham-pi-control` **v0.3.0** (`af819f5`): the `igate` stack is gone and Graywolf is the
  APRS station, so the image ships **nine** stacks; source pins and the published binaries are
  unchanged since v0.2.10 (Reticulum 1.5.2, MeshCom firmware 674413c with the QEMU overlay 579e463,
  Meshtastic v2.7.26). The controller's from-zero install, cross-cutting checks and boot restore were
  measured on a Zero 2 W before the tag (`docs/live-test.md` in that repo). Image docs ground-truthed
  (regional settings after first boot, the replayed first boot, the deferred webserver Apply, the
  prebuilt daemon and meshtasticd, Gate A2 scope).

## v0.2.10

- Rebuild on `loraham-pi-control` v0.2.10: **pins moved** — Reticulum 1.5.2, the MeshCom firmware
  `dev` tip 674413c with the QEMU overlay rebased onto it (meshcom-qemu-raspi 579e463: `setup.sh`
  fetches by ref, and the overlay bounds the tip's new per-loop GPS UART drain that starved the
  firmware loop under QEMU), Meshtastic on the stable release tag v2.7.26 (the known-working line
  follows stable tags, `dev` follows master); both binaries republished before this tag. Also the
  known-working fix for headless boxes (a skipped GUI sidecar no longer blocks the composition).
  Proven by the release test matrix (`docs/test-matrix.md`) on a Zero 2 W. The seal is unchanged

## v0.2.9

- Rebuild on `loraham-pi-control` v0.2.9: **Start means start** — a web Start or Restart runs the
  saved configuration (Settings is the only place configuration changes), runs detached with the
  task banner following it, and only a consequential choice (a stack to stop, dependents a restart
  takes down) asks for confirmation; pages read their evidence once per request (about half the
  render time on a Pi); the stack page shows the stored web-UI passwords; the Meshtastic CLI is an
  on-demand component listed on the Dashboard. No pins moved; the seal is unchanged

## v0.2.8

- Rebuild on `loraham-pi-control` v0.2.8: the MeshCore stack can run the **openHop repeater**
  (chat node, repeater, or both in one process; `lhpc config meshcore mode …`), proxied web pages
  are per component, proxy deny lists are spelling-tolerant. The openHop repeater and its
  RepeaterUI are added to the licence section (MIT). Re-cut on the final v0.2.8 head (the Stacks
  list no longer shows a version twice; denied proxy paths answer 404 so the openHop dashboard
  keeps its session); the seal strips CherryPy's public test key

## v0.2.6

- Rebuild on `loraham-pi-control` v0.2.6. The v0.2.2 and v0.2.4 images shipped as rebuild-only
  tags with no changelog entry of their own; v0.2.3 and v0.2.5 had no image release. This entry
  therefore also covers what those LHPC versions brought (MeshCore persistent identity + startup
  position, the guarded `lhpc meshtastic` passthrough, Voice on headless/Lite boxes, the
  Stacks-WebGUI proxy panel) alongside **coherent identities**
- **First boot: `CALL` must be your bare base callsign.** The global operator callsign takes no
  SSID and no `/P` — LHPC refuses one — so `lhpc-config.txt` now rejects it while naming the file
  and key, instead of failing mid-boot with "callsign set failed". Per-stack variants (Graywolf's
  APRS `-SSID`, MeshCom's `-1`…`-99`) are set after first boot
- **A stack without a resolvable identity refuses to start.** Licensed stacks inherit the global
  callsign while their own field is empty; Meshtastic and MeshCore never inherit one and need
  their own node names. README/first-steps corrected in both languages — the old instruction to
  enter the station callsign *with an APRS SSID* as the global setting would now be refused
- README: **Licenses & attribution** section — per-project licenses and source links for the
  binaries the images ship prebuilt (graywolf, Meshtastic web)
- The `v0.2.6` tag was moved twice before the published build (a first build failed on a stale
  openHop patch, then the baked docs were corrected). A clone that fetched an earlier `v0.2.6`
  keeps the old commit until `git fetch --tags --force`; the release assets are the final build

## v0.2.1

- Rebuild on `loraham-pi-control` v0.2.1 (`c9ae725`): the Network panel's **"Back to AP mode"**
  works on fresh images — the installed polkit rule now grants the NetworkManager `wifi.share.*`
  actions that re-activating the box's own (shared) AP requires

## v0.2.0

- Rebuild on `loraham-pi-control` v0.2.0 (`fbdec79`), version aligned to LHPC's. **On-device
  behavior is unchanged from the v0.1.17-based image**: LHPC 0.2.0's headline additions — the
  interactive in-browser **Pages demo** and the **Codespaces test lab** — ship nothing into the
  wheel or the image; the cloned LHPC source now also carries their `demo/` and `testlab/` trees,
  inert on the Pi
- README rebuilt around a browser-first **Install** walkthrough (12 steps, CLI collapsed per step);
  the on-device first-steps no longer tell a Lite box to update the OS while on its own
  AP, where it has no internet

## v0.1.15

- Rebuild on `loraham-pi-control` v0.1.17 (`50dcb4b`): **Network** panel on lite images —
  join an existing Wi-Fi from the console with the box's own AP as automatic fallback and
  an optional preferred network; power-button visibility fixed on fresh images

## v0.1.14

- Rebuild on `loraham-pi-control` v0.1.16 (`03b1804`): dashboard **Reboot / Shut down**
  buttons (polkit rule installed by bootstrap, so fresh images have them working out of
  the box); stopping a stack tears down the dependency chain it alone used; the
  Start-confirm page shows and edits dependency-stack parameters

## v0.1.13

- Rebuild on `loraham-pi-control` v0.1.15 (`4832aa3`): graywolf's 433 TX defaults to
  433.775 (single-channel, heard by stock ESP32 trackers; the RX/TX split stays
  available by config)

## v0.1.12

- Rebuild on `loraham-pi-control` v0.1.14 (`6e1d1e6`): the Certificates panel's `scp`
  fetch copyboxes render in every serving mode again, so a plain no-auth box can bootstrap
  cert auth from them (they carry the box's live IP and only active certs)

## v0.1.11

- Rebuild on `loraham-pi-control` v0.1.13 (`4abcefc`): graywolf gains an upstream-release
  check and a one-click update to the latest `.deb` (verified against upstream's own
  checksums.txt); the default pinned/reviewed fetch is unchanged

## v0.1.10

- Rebuild on `loraham-pi-control` v0.1.12 (`1735e2f`): boot-restore honors an explicit
  operator stop across reboots, the Certificates panel gains scp/download fetch helpers
  for the trust material, and fetched packages (graywolf) show their version with an
  Update offer when the pin moves

## v0.1.9

- Rebuild on `loraham-pi-control` v0.1.11 (`819e392`): graywolf replaces the deprecated igate
  (fetched `.deb`, own web login), GPS works out of the box (source `auto` + per-stack
  `use_gps` on — a box without gpsd simply runs without position), and the Stacks page no
  longer jumps when using the accordion

- Proxies the new `graywolf` stack's web UI: AP-only on Lite (`10.42.0.1:8446`), loopback-only on
  Desktop, following the existing `PROXY_MODE`. The proxy is no-auth like the others, but graywolf
  has its own generated login — the console shows where to read it. Appended to `PROXY_STACKS` so
  MeshCom (8444) and Meshtastic (8445) keep their ports

## v0.1.8

- Rebuild only — nothing in this repo changed. Picks up `loraham-pi-control` `f79da61`: the LoRaHAM daemon, chat and iGate are plain GPLv3 (the extra non-commercial and reporting conditions are gone, with the author's permission), and a finished task banner dated in the future no longer sticks on a box whose clock lags the build

## v0.1.7

- Image objects are root-owned again (the overlay copy handed `/`, `/etc` and `/usr` to the operator account); keyboard follows `KEYBOARD=` (default `de,us`, console + labwc); Desktop gains a Markdown viewer, console/README launchers, the console CA trusted in Chromium and a wallpaper; the build-time LHPC clone is dropped

## v0.1.6

- **Recovery no longer depends on a successful first boot.** SSH comes up before the rootfs
  expansion, and a distinct `lhpc-recovery-<suffix>` access point is raised while first boot is
  incomplete — a Wi-Fi-only box whose expansion failed is reachable instead of needing the card
  pulled.
- **First boot is convergent and interruption-safe.** A corrected `lhpc-config.txt` re-runs the
  affected steps and they now undo as well as apply; completion is a guarded, flushed transaction
  that survives a power cut; an existing device PKI is never recreated.
- **The shipped filesystem has real free space.** The safety margin used to be unallocated
  partition space, so images went out at their minimum size; ext4 is now grown into it and the
  build fails below 48 MiB free.
- **Destructive image steps fail closed.** A failed unmount or loop detach stops the build before
  repartitioning or truncation, instead of risking a second loop device over a mounted filesystem.
- **Per-variant posture is declared, not inferred.** Lite proxies the stack web UIs on its access
  point with no password; Desktop keeps them on loopback. Both apply the managed firewall, block
  the stacks' own ports, and ship SSH on every interface.
- **Lite no longer ships a graphical application.** Sideband is a desktop app but declared no
  graphical package to gate on, so it was installed on the headless image; it is now excluded like
  Voice and the Node Manager GUI, and Lite is roughly 300 MiB smaller (1058 -> 756 MiB).
- Timezone is configurable and defaults to `Europe/Berlin`; `tmux` and `btop` are included.
- Documentation rewritten around one zero-to-hero path, with the first-boot settings, the hardware
  table and the certificate flow.

## v0.1.5

- `lhpc-growroot.service` owns rootfs expansion as a fail-closed early oneshot, after the base's
  own resizer was found to disable itself during the build and ship an unexpanded filesystem.

## v0.1.0 – v0.1.4

- First releases: Lite and Desktop images built in CI on native arm64, sealed and gated by a
  throwaway first-boot plus cold-reboot run.

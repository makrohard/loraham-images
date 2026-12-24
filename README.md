# loraham-images

Ready-to-use **Raspberry Pi OS (Trixie, 64-bit)** images with
[LHPC](https://github.com/makrohard/loraham-pi-control) preinstalled. Flash it, boot it, and set it up
from your phone or a browser. A headless **PC image** (Debian 13,
x86-64) carries the same: [PC (x86, headless)](docs/install-pc-image.md).

## What's in the image

LHPC plus **nine stacks, already installed and built** — eight applications and the LoRaHAM radio
daemon they share. The applications fall into two families, and the difference matters legally:

- **Amateur radio** — LoRaHAM **Chat**, **Voice**, the **KISS adapter**, **Graywolf** (LoRa-APRS),
  and **MeshCom**.
  These run on amateur bands, identify with your callsign, and are normally **not encrypted**.
  They need an amateur radio licence.
- **Licence-free / encrypted** — **Meshtastic**, **MeshCore**, **Reticulum**. These are designed for
  licence-free ISM use and normally **encrypt** their traffic. No licence, but power and duty-cycle
  limits apply.

> **Your responsibility.** Which bands, power levels, duty cycles and encryption are lawful depends
> on your country and on whether you hold a licence — and the same radio can be used either way.
> LHPC will not decide this for you. Nothing transmits until you choose your hardware and start a
> stack, so check your local rules first.

> [!WARNING]
> **The defaults are public, and every image has the same ones.** Login `lhpc` / `lhpc`, Wi-Fi key
> `lorahampi`, and SSH answers on every network the Pi joins. They exist so a fresh card is usable
> at all — anyone who knows them owns the box. **Change them in
> [step 8](docs/install-pi-image.md#8--change-the-two-shipped-defaults) before it leaves your
> desk**, and before you put it on a network you share.

## Contents

- [What's in the image](#whats-in-the-image)
- [Install](#install)
- [Licenses & attribution](#licenses--attribution)

## Install

- **Raspberry Pi** (headless or Desktop): [Raspberry Pi image](docs/install-pi-image.md)
- **PC or virtual machine** (x86-64, headless): [PC image](docs/install-pc-image.md)

## Licenses & attribution

The images are distributed free of charge and non-commercially. They aggregate the software
below; each project remains under its own license (notice files ship inside the image).

- **LoRaHAM daemon, chat and Voice** — © **Alexander Walter**
  ([LoRaHAM project](https://github.com/LoRaHAM)) · GPL-3.0 · the daemon shipped as the prebuilt
  `lhpc-binaries` artifact over its source tree, Chat and Voice built from source on the box — from
  the maintained forks: [LoRaHAM_Daemon](https://github.com/makrohard/LoRaHAM_Daemon) (daemon and chat) and
  [LoRaHAM_Voice](https://github.com/makrohard/LoRaHAM_Voice).
- **[graywolf](https://github.com/chrissnell/graywolf)** — © Chris Snell, NW5W · GPL-2.0.
  Shipped as the unmodified upstream package; source for the pinned version is at the link.
- **[Meshtastic firmware](https://github.com/meshtastic/firmware)** — © Meshtastic contributors ·
  GPL-3.0 · shipped as the prebuilt `lhpc-binaries` artifact, built from the pinned source (whose
  tree ships in the image).
  **[Meshtastic web client](https://github.com/meshtastic/web)** — GPL-3.0 · shipped as the
  upstream build; source at the link.
- **[Sideband](https://github.com/markqvist/Sideband)** — © Mark Qvist ·
  [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/) · unmodified · Desktop
  image only.
- **[Reticulum](https://github.com/markqvist/Reticulum)** and
  **[LXMF](https://github.com/markqvist/LXMF)** — © Mark Qvist · Reticulum License;
  **[NomadNet](https://github.com/markqvist/NomadNet)** — © Mark Qvist · GPL-3.0.
- **[Reticulum MeshChat](https://github.com/liamcottle/reticulum-meshchat)** — © Liam Cottle · MIT · the browser client for the Reticulum stack, shipped with its
  prebuilt web bundle; source for the pinned version is at the link.
- **[MeshCom firmware](https://github.com/icssw-org/MeshCom-Firmware)** — © ICSSW · MIT · built from
  the upstream commit LHPC pins, with the overlay of
  [meshcom-qemu-raspi](https://github.com/makrohard/meshcom-qemu-raspi).
- **[Espressif QEMU](https://github.com/espressif/qemu)** (`qemu-system-xtensa`, the emulator the
  MeshCom firmware runs in) — © QEMU contributors and Espressif · GPL-2.0 · shipped built, inside
  the prebuilt MeshCom artifact; source is the Espressif tag and commit pinned in
  [meshcom-qemu-raspi](https://github.com/makrohard/meshcom-qemu-raspi)'s `scripts/build-qemu.sh`,
  plus any patch that repository carries. The complete corresponding source of the QEMU this image
  ships is published beside its MeshCom artifact in the
  [lhpc-binaries `binaries` release](https://github.com/makrohard/lhpc-binaries/releases/tag/binaries)
  as `meshcom-qemu-source-<sha256>.tar.zst`; the artifact's `share/doc/qemu/SOURCE` names the file.
- **[openHop](https://github.com/openhop-dev)** — © Lloyd Newton · MIT. The MeshCore
  implementation this image runs: **[openHop Core](https://github.com/openhop-dev/openhop_core)**,
  the node, built from source; **[openHop repeater](https://github.com/openhop-dev/openhop_repeater)**,
  the repeater daemon, built from source; and its bundled dashboard
  **[openHop RepeaterUI](https://github.com/openhop-dev/openHop_RepeaterUI)**, shipped prebuilt with
  the source at the link.
- **MeshCore clients** — MIT · [meshcore-webui](https://github.com/adradr/meshcore-webui), the
  browser client; [meshcore-cli](https://github.com/meshcore-dev/meshcore-cli).
- **[RadioLib](https://github.com/jgromes/RadioLib)** — © Jan Gromeš · MIT.
- **[libch341-spi-userspace](https://github.com/makrohard/libch341-spi-userspace)** — GPL-2.0-or-later ·
  inside the daemon's USB-stick library; a fork of
  [pine64's library](https://github.com/pine64/libch341-spi-userspace).
- **[loraham-meshtastic-bridge](https://github.com/makrohard/loraham-meshtastic-bridge)** —
  © makrohard · GPL-3.0.
- **[LoRaHAM Pi Control](https://github.com/makrohard/loraham-pi-control)**, the KISS TNC, the
  MeshCom bridge and QEMU tooling, the Reticulum LoRa interface — © makrohard · MIT.
- Base system: Raspberry Pi OS / Debian — package licenses in `/usr/share/doc/` on the Pi.

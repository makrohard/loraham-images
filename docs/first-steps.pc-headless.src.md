# LoRaHAM PC (headless) — first steps

Flashed from a **loraham-images** release. Values below come from the image's onboarding defaults.

## Get in

This image has no screen setup and no Wi-Fi access point: it takes an address on your wired network
(DHCP) and you work on it over SSH.

1. Connect Ethernet and power on. First boot runs once by itself.
2. Find its address: your router's DHCP list shows it as **lhpc-<device-suffix>** (or the
   `HOSTNAME` you set); on its own screen, log in and run `ip -br addr`.
3. SSH: `ssh @OPERATOR_USER@@<address>` — user **@OPERATOR_USER@**, password **@OPERATOR_PASSWORD@**.
4. The console listens on this PC only. Reach it through SSH from your own machine:
   `ssh -L @CONSOLE_PORT@:127.0.0.1:@CONSOLE_PORT@ @OPERATOR_USER@@<address>`, then open
   **https://127.0.0.1:@CONSOLE_PORT@/** there and accept the certificate warning.

SSH answers even when first boot did not finish; read `/var/log/lhpc-firstboot.log`.

## Do these first

- **Change the password** (`passwd`). It is a public default, and SSH answers on **every** network
  the PC joins.
- **Pick your radio hardware** (`lhpc hardware`) and **set your callsign**
  (`lhpc config operator --callsign YOURCALL` — the bare base call, no SSID). Without a
  resolvable identity a stack refuses to start, so nothing can transmit until you do.
- **Name the licence-free nodes** — Meshtastic and MeshCore never inherit the callsign:
  `lhpc config meshtastic@<rid> node_name "<name>"`, `lhpc config meshtastic@<rid> node_short <=4 bytes>`
  and `lhpc config meshcore@<rid> node_name "<name>"`. They refuse to start until you do.
- **Update the OS:** `sudo apt update && sudo apt full-upgrade`.

Step by step: https://github.com/makrohard/loraham-images/blob/main/docs/install-pc-image.md

## What is already set up

- Console on **https://127.0.0.1:@CONSOLE_PORT@** — on this PC only, no password. No stack web UI
  is proxied yet: pages are set per radio in the console after Hardware setup (`lhpc hardware`
  lists the radio ids). The stacks are not exposed to any network.
  Graywolf has a login of its own, shown on its stack page after you start it once.
- The managed firewall is **already applied**; the stacks' own ports are blocked. SSH stays
  reachable everywhere.
- Regional defaults are **German**: timezone **@TIMEZONE@**, keyboard **@KEYBOARD@**
  (`Alt+Shift` switches layout). Set them in `lhpc-config.txt` on the EFI partition before the
  first boot; afterwards change them by hand (`sudo timedatectl set-timezone …`,
  `/etc/default/keyboard`). Wi-Fi country **@WIFI_COUNTRY@** is set at first boot for a Wi-Fi
  radio that may be present, and not kept across a reboot.
- **The stacks are already installed and built** — except the two parts that need a desktop
  (LoRaHAM Voice's GTK app and Reticulum's Sideband), which this headless image skips on purpose.
  None is running and nothing transmits just from booting; start what you want with
  `lhpc stack start <stack>@<rid>`.
- Boot auto-restore is **on**: whatever is running when you reboot comes back by itself
  (`lhpc autostart` to see or change it).

## Reaching the console from another machine without SSH

Expose it deliberately, with a client certificate: "Open the web GUIs from your computer" in the
step-by-step page above.

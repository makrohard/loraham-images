# PC image (x86, headless)

**Download:** all image files are on the [releases page](https://github.com/makrohard/loraham-images/releases).

## Contents

- [Install](#install)
  - [Run it in a virtual machine](#run-it-in-a-virtual-machine)
  - [Get in](#get-in)
  - [Open the web GUIs from your computer](#open-the-web-guis-from-your-computer)
  - [A USB radio in the VM](#a-usb-radio-in-the-vm)
  - [All stack web GUIs](#all-stack-web-guis)

## Install

**`pc-headless`** carries the same LHPC and stacks as the headless Pi image (the two desktop-only parts skipped) on
**Debian 13 for x86-64**: UEFI boot, wired Ethernet with DHCP, no Wi-Fi access point, no desktop.
It replaces steps 1–4 of the [Raspberry Pi image](install-pi-image.md#install); after it, carry
on at [step 5](install-pi-image.md#5--hardware--callsign). Step 8's AP key and steps 9–10 do not
apply. Where a later step uses `10.42.0.1` or `lhpc-XXXX.local`, use the PC's address from
**Address** below: the PC has no access point and no `.local` name.

**Download.** The PC image is on the newest release that lists `lhpc-pc-headless-<version>.img.xz`
— a release can come without it when its PC checks failed, and the dated OS refreshes never carry
it: **→ [releases](https://github.com/makrohard/loraham-images/releases)**. Check it as in step 1.

**Proven in a virtual machine only:** every PC image boots under KVM with UEFI firmware before it
is published ([build gates](maintenance.md#what-the-build-gates-enforce-per-variant-in-ci)).
Real PC hardware, VirtualBox and VMware are untested; a USB radio in a libvirt VM was tested by
hand.

### Run it in a virtual machine

Any hypervisor with UEFI firmware. Unpack the download first; a VM cannot boot the
`.xz` (on Windows, 7-Zip unpacks it):

```bash
xz -dk lhpc-pc-headless-<version>.img.xz
```

<details><summary><em>Optional: pre-configure before the first boot</em></summary>

`lhpc-config.txt` (the keys of step 2; `AP_PSK` does not apply) goes onto the image's EFI
partition. Write it into the downloaded image after `xz -dk` and before `qemu-img convert`
(needs `mtools`):

```bash
off=$(( $(partx -g -o START -n 15 lhpc-pc-headless-0.15.1.img) * 512 ))
```
```bash
mcopy -i "lhpc-pc-headless-0.15.1.img@@$off" lhpc-config.txt ::
```
</details>

Then convert the `.img` to your hypervisor's disk format and grow the disk to 16 GB; first boot grows the file
system to the disk size.

<details><summary><em>QEMU / KVM, VirtualBox, VMware, Hyper-V</em></summary>

- **QEMU / KVM** (libvirt, virt-manager) — qcow2:
  ```bash
  qemu-img convert -f raw -O qcow2 lhpc-pc-headless-<version>.img lhpc-pc.qcow2
  ```
  ```bash
  qemu-img resize lhpc-pc.qcow2 16G
  ```
- **VirtualBox** — VDI:
  ```bash
  VBoxManage convertfromraw lhpc-pc-headless-<version>.img lhpc-pc.vdi --format VDI
  ```
  ```bash
  VBoxManage modifymedium disk lhpc-pc.vdi --resize 16384
  ```
- **VMware** — VMDK:
  ```bash
  qemu-img convert -f raw -O vmdk lhpc-pc-headless-<version>.img lhpc-pc.vmdk
  ```
  ```bash
  vmware-vdiskmanager -x 16GB lhpc-pc.vmdk
  ```
- **Hyper-V** — VHDX (PowerShell for the resize):
  ```bash
  qemu-img convert -f raw -O vhdx -o subformat=dynamic lhpc-pc-headless-<version>.img lhpc-pc.vhdx
  ```
  ```powershell
  Resize-VHD -Path lhpc-pc.vhdx -SizeBytes 16GB
  ```
</details>

**Create the VM** from that existing disk: OS Linux / Debian 13 (64-bit), **UEFI firmware without Secure Boot**
(Hyper-V: Generation 2, Secure Boot off), 2 GB memory, 2 CPUs, one network adapter. Start it.

- **NAT:** only this computer (and its other VMs) reaches the box.
- **Bridged:** your LAN reaches it.

<details><summary><em>Example: virt-manager / virt-install</em></summary>

**File → New Virtual Machine → Import existing disk image** → `lhpc-pc.qcow2`, OS **Debian 13** → 2048 MB, 2 CPUs →
name `lhpc-pc`, tick **Customize configuration before install**, network **Virtual network 'default' : NAT** →
**Overview → Firmware: UEFI** (not *secboot*) → **Begin Installation**.

If `virsh -c qemu:///system net-list --all` shows the `default` network inactive, start it once and keep it on:

```bash
virsh -c qemu:///system net-start default
```
```bash
virsh -c qemu:///system net-autostart default
```

The same VM from the command line (the disk in libvirt's own folder, which its VMs can always read):

```bash
sudo mv lhpc-pc.qcow2 /var/lib/libvirt/images/
```
```bash
virt-install --connect qemu:///system --name lhpc-pc --memory 2048 --vcpus 2 --boot uefi \
  --import --disk /var/lib/libvirt/images/lhpc-pc.qcow2 \
  --network network=default --osinfo debian13 --noautoconsole
```
</details>

**Address:** the one the VM gets by DHCP — in your hypervisor's VM details or your router's list. libvirt:

```bash
virsh -c qemu:///system domifaddr lhpc-pc
```

### Get in

Log in and change the password first
([step 8](install-pi-image.md#8--change-the-two-shipped-defaults); the PC has no AP key):

```bash
ssh lhpc@<address>      # password: lhpc, or your PASSWORD
```
```bash
passwd
```

### Open the web GUIs from your computer

`<net>` is the box's network — with NAT the VM's, e.g. `192.168.122.0/24`
for libvirt's `default`. No authentication: only where that network is yours alone.

```bash
lhpc webserver expose --cidr <net> --access-mode no-auth --confirm-phrase enable-remote-danger
```
```bash
lhpc webserver apply
```

`expose` asks to replace the server certificate (it adds the box's address): answer `y`. The first `apply` stops at
the firewall and prints these three; run them:

```bash
sudo bash ~/loraham-pi-control/config/files/firewall/firewall-apply.sh
```
```bash
sudo systemctl start lhpc-firewall-check.service
```
```bash
lhpc webserver apply
```

Then open **`https://<address>:8443`** and accept the certificate warning.

<details><summary><em>With a client certificate — any network you share</em></summary>

1. Issue a certificate named after the box, so two boxes never offer two identical ones, and record the one-time
   passphrase:
   ```bash
   lhpc webserver cert issue lhpc-laptop-<hostname>
   ```
2. On your computer:
   ```bash
   scp lhpc@<address>:loraham-pi-control/config/tls/exports/lhpc-laptop-<hostname>.p12 .
   ```
   ```bash
   scp lhpc@<address>:loraham-pi-control/config/tls/server-ca/ca.crt lhpc-server-ca.crt
   ```
3. Install both in your browser: the CA as an authority, the `.p12` as your own certificate
   ([how-tos in step 7](install-pi-image.md#73--activate--on-the-box-over-ssh)).
4. On the box:
   ```bash
   lhpc webserver expose --cidr <net> --access-mode local-open-remote-auth --confirm-phrase enable-remote
   ```
   ```bash
   lhpc webserver apply
   ```
5. Reload `https://<address>:8443` and pick that certificate. Without one the box answers `403`.
6. Delete the stored bundle on the box (the certificate stays valid):
   ```bash
   lhpc webserver cert discard-export lhpc-laptop-<hostname>
   ```

- **`400 Bad Request — The SSL certificate error`:** the box did not accept the certificate this browser sent;
  with certificates of several boxes, pick the one labelled for this box ([more](https://github.com/makrohard/loraham-pi-control/blob/main/docs/webserver.md#install-the-client-certificate-in-a-browser)).
- **`403` with the right one installed:** the browser kept "no certificate" for this site. Firefox:
  **Ctrl+Shift+Del → Active logins → Clear**, or restart it.
</details>

### A USB radio in the VM

Pass the stick through to the VM in your hypervisor's USB settings. The three CH341
sticks (PINE64, Meshstick, self-built) all report USB id `1a86:5512`, listed as
`QinHeng Electronics CH341 in EPP/MEM/I2C mode`
([USB radios](https://github.com/makrohard/loraham-pi-control/blob/main/docs/usb-radios.md)).

<details><summary><em>Where the USB passthrough is</em></summary>

| Hypervisor | Path |
|---|---|
| virt-manager | the VM's **Show virtual hardware details** → **Add Hardware → USB Host Device** → the stick |
| VirtualBox | VM **Settings → USB** → add a filter for the stick |
| VMware | **VM → Removable Devices** → the stick → **Connect** |
| Hyper-V | no USB passthrough built in |

libvirt from the command line:

```bash
printf '%s\n' "<hostdev mode='subsystem' type='usb' managed='yes'><source><vendor id='0x1a86'/><product id='0x5512'/></source></hostdev>" > radio.xml
```
```bash
virsh -c qemu:///system attach-device lhpc-pc radio.xml --live --config
```
</details>

Then add it in the console: **Hardware** (`https://<address>:8443/hardware`) → **Add Hardware** → the stick
(without a serial it shows its USB port) → **Add**, with its model. `lhpc hardware` lists it once it is added.
Callsign and node names: [step 5](install-pi-image.md#5--hardware--callsign).

### All stack web GUIs

Once a radio is added: **Apps → LoRaHAM Pi Control → Webserver and mTLS proxy → Web Proxies
All Stacks** — the fields as in [step 7.2](install-pi-image.md#72--expose--the-stack-uis-then-the-console), with
your `<net>` as the only CIDR → **Apply to all stack web proxies**. New ports wait for the firewall:

```bash
sudo bash ~/loraham-pi-control/config/files/firewall/firewall-apply.sh
```
```bash
lhpc webserver apply
```

Each page has its own port; one 868 MHz stick (`r1`) gives:

| Page | Port |
|---|---|
| Graywolf APRS | 8444 |
| MeshCore Web UI | 8446 |
| Meshtastic | 8447 |
| Reticulum MeshChat | 8448 |
| MeshCore repeater dashboard | 8449 |

A page answers `502` until its stack runs (**Apps → *stack* → Start**).

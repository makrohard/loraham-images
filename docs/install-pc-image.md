# PC image (x86, headless)

## Contents

- [Install](#install)

## Install

**`pc-headless`** carries the same LHPC and stacks as Lite (the two desktop-only parts skipped) on
**Debian 13 for x86-64**: UEFI boot, wired Ethernet with DHCP, no Wi-Fi access point, no desktop.
It replaces steps 1–4 of the [Raspberry Pi image](install-pi-image.md#install); after it, carry
on at [step 5](install-pi-image.md#5--hardware--callsign). Step 8's AP key and steps 9–10 do not
apply. Where a later step uses `10.42.0.1` or `lhpc-XXXX.local`, use the PC's address from
**Get in** below: the PC has no access point and no `.local` name.

**Download.** The PC image is on the newest release that lists `lhpc-pc-headless-<version>.img.xz`
— a release can come without it when its PC checks failed, and the dated OS refreshes never carry
it: **→ [releases](https://github.com/makrohard/loraham-images/releases)**. Check it as in step 1.

**Proven in a virtual machine only:** every PC image boots under KVM with UEFI firmware before it
is published ([build gates](maintenance.md#what-the-build-gates-enforce-per-variant-in-ci)).
Real PC hardware, radios on a PC, VirtualBox and VMware are untested.

**Run it in a virtual machine** (Linux with libvirt, your user in the `libvirt` group). If
`virsh -c qemu:///system net-list --all` shows the `default` network inactive (as on a fresh
Debian 13), start it once and keep it on:

```bash
virsh -c qemu:///system net-start default
```
```bash
virsh -c qemu:///system net-autostart default
```

Then, in the folder with the download (the commands say 0.15.1: use your download's version; the
disk goes to libvirt's own folder, which its VMs can always read):

```bash
xz -dk lhpc-pc-headless-0.15.1.img.xz
```
```bash
qemu-img convert -f raw -O qcow2 lhpc-pc-headless-0.15.1.img lhpc-pc.qcow2
```
```bash
qemu-img resize lhpc-pc.qcow2 16G
```
```bash
sudo mv lhpc-pc.qcow2 /var/lib/libvirt/images/
```
```bash
virt-install --connect qemu:///system --name lhpc-pc --memory 2048 --vcpus 2 --boot uefi \
  --import --disk /var/lib/libvirt/images/lhpc-pc.qcow2 \
  --network network=default --osinfo debian13 --noautoconsole
```
```bash
virsh -c qemu:///system domifaddr lhpc-pc
```

First boot grows the file system to the disk size. The last command prints the VM's address once
it has one; run it again after a minute if the list is empty.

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

**Get in** with the address from above:

```bash
ssh lhpc@<address>      # password: lhpc, or your PASSWORD
```
```bash
passwd                  # new user password: do this first
```

The console listens on the PC only, with no password. Reach it from your machine through SSH:

```bash
ssh -L 8443:127.0.0.1:8443 lhpc@<address>
```

then open **`https://127.0.0.1:8443`** and accept the certificate warning (installing the box's CA
removes it:
[step 7.1](install-pi-image.md#71--authentication--issue-and-install-your-certificate),
points 2–3). To reach it without SSH, see
[step 7](install-pi-image.md#7--make-the-web-guis-reachable-from-other-hosts).

# Kernel 53 / ROM3 b19 candidate

Status: **host-validated, hardware qualification pending**

This is a testing candidate. It is not the stable ROM3 stack and must not be
published to the stable override channel until the live-system checks below
pass and a subsequent cold boot is clean.

## Contents

| Component | Version |
|---|---|
| Kernel | `linux-rom3 7.3.0.aurora1-53` |
| Kernel release | `7.3.0-1-53-ARCH` |
| Bootloader | `rom3 1.0.0b19-2` |
| Userpages | `rom3-userpages 7.3.0.aurora1-53` |
| Meta package | `rom3-j613-meta 1-15` |

The kernel pin is `ac0201f5287ab86dde65087f6698c60ac4ced08d`. The bootloader
pin is `b226aae125ac8ada2a227a786d1c57aeb9ac99f4`.

## Integrated upstream work

- T8122 media scaler and camera data path.
- J613 software camera indicator.
- T8122 ISP DART filter replay after deep sleep.
- T8122 SIO AES with the correct 42-bit DMA aperture.
- T8122 H15 Neural Engine and firmware-preload handoff.
- Firmware-driven suspend-to-RAM, enabled by default on J613.
- TAS2764 speaker amplifier restore across firmware sleep.
- NVMe, PCIe and Bluetooth resume hardening.

The ROM3 kernel patch retains the bounded retry for a transient `EBUSY`
trackpad click waveform during resume, and carries the J613-tested fix that
stops the Bluetooth core PM notifier racing `bcm4377_power_lost_work()` after
sleep. The ROM3 bootloader patch retains the J613 TDM idle-mask rule that
prevents unsafe speaker-sense configuration.

## Host validation completed

- Kernel, headers and userpages built successfully with LLVM.
- Required modules are present: ANE, Apple ISP, Apple scaler, Apple AES,
  `nvme-apple`, `hci_bcm4377`, TAS2764 and the Aurora GPU driver.
- The J613 Bluetooth resume-notifier regression test passes, and its
  `drop-quirk` negative control fails as expected.
- `t8122-j613.dtb` contains the ANE and DART nodes, camera indicator,
  AES, scaler and `apple,sleep-tested`.
- Bootloader audio tests pass: 54 scenarios plus the no-space atomicity test.
- The ROM3 bootloader still carries and verifies the ROM3 logos.
- A temporary-root Stage 2 build completed for `7.3.0-1-53-ARCH`; the
  generated candidate SHA-256 was
  `4d6329e2f7ea35f2275b87c49066f504c3ead384bd50bcb2b966be782a42250c`.

## First live test

Keep the existing Stage 2 and packages recoverable. The candidate installer
creates a Btrfs snapshot, handles the active swapfile, backs up Stage 2 and
only arms `boot.bin.next`; it does not replace the live `boot.bin`. It also
temporarily lifts the ROM3 update guard for this one Stage 2 build, preserves
the exact old `linux-aurora` boot images in the transaction backup, restores
the guard afterwards and regenerates GRUB:

```bash
sudo /home/adi/ROM3-j613-candidate/scripts/install-kernel-53-candidate.sh
```

Before rebooting, retain copies of:

```text
/boot/efi/m1n1/boot.bin
/boot/efi/m1n1/boot.bin.next
/boot/efi/m1n1/boot.bin.next.json
/etc/m1n1.conf
/etc/default/update-m1n1
```

After reboot:

```bash
sudo /usr/share/rom3-j613/verify-live-system.sh
test -e /dev/accel/accel0
cat /sys/power/mem_sleep
```

Then test, in order: display and GPU; speaker playback and speaker safety;
camera; V4L2 scaler; AES self-test and `dm-crypt`; ANE fixture; one S2R cycle;
NVMe I/O and Bluetooth after wake. Repeat S2R at least three times before
promoting the stack.

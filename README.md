# INOI A75 dual boot guide

**English** · [Bahasa Indonesia](README.id.md)

Turn an INOI A75 (MediaTek MT6789, 512 GB) into a dual-boot phone:

| | Slot A | Slot B |
|---|---|---|
| System | Stock INOI Android 14 (V6), **factory Triada malware removed** | Same clean stock Android, ready for your experiments (custom kernels, ROM ports, ...) |
| `super` (system, vendor, ...) | `super` 9 GiB | `super_b` 24 GiB |
| Internal storage (`/data`) | `userdata` about 314 GiB | `userdata_b` about 128 GiB |
| Recovery | TWRP | TWRP |

The two slots do not share apps, settings or files. Breaking slot B never touches slot A.
Switching takes one command: `./dualboot.sh slot a` or `./dualboot.sh slot b`.

> ⚠️ **Read this first.**
> - This **erases everything** on the phone (photos, apps, internal storage). Back up your files first.
> - A mistake while changing partitions can brick the phone or destroy IMEI/calibration data.
>   The script checks every step and stops on anything unexpected, but you use it **at your own risk**.
> - Made and tested on **one** INOI A75 512 GB with stock firmware V6
>   (`UP1A.231005.007/50826`, 2025-08-28). Other storage sizes or firmware versions are refused or untested.
> - Every step was done and verified by hand on that phone, and `build` reproduces the tested images
>   byte for byte. A full unattended run of `dualboot.sh install` on a phone has not been done yet.

## What you need

1. **INOI A75** with an **unlocked bootloader**. Usually: Settings → About phone → tap *Build number* 7 times →
   Developer options → enable **OEM unlocking** and **USB debugging**, then `adb reboot bootloader` and
   `fastboot flashing unlock` (confirm on the phone; this wipes the phone).
2. A **Linux PC** (Ubuntu/Debian/Fedora/Arch ...) with about **30 GB free disk space**, and a good USB cable.
3. The **INOI A75 V6 stock firmware** (SP Flash Tool package, folder `INOI_A75-V6_NEEA` containing
   `super.img`, `boot.img`, `vbmeta.img`, ...). It is not included here: search for it yourself (Google, INOI Telegram groups). Unzip it anywhere.
4. Battery above 50 %.

Install the tools (Ubuntu/Debian):
```sh
sudo apt install git adb fastboot python3 android-sdk-libsparse-utils e2fsprogs
```
Fedora: `sudo dnf install git android-tools python3 e2fsprogs`. Arch: `sudo pacman -S git android-tools python e2fsprogs`.
If your distribution's `fastboot` is very old, use Google's
[platform-tools](https://developer.android.com/tools/releases/platform-tools) instead
(unzip to `~/android/platform-tools`; the script picks it up automatically).

## Quick install (one command)

```sh
git clone https://github.com/idabgsram/inoi-a75-dualboot-repartition.git
cd inoi-a75-dualboot-repartition
./dualboot.sh check
./dualboot.sh install ~/Downloads/INOI_A75-V6_NEEA     # path to the unzipped stock firmware
```

Connect the phone first, booted into Android with USB debugging allowed (or already in fastboot mode).
The script does everything below in order and asks you to type a word (`TWRP`, `WIPE`, `WIPE-A`,
`WIPE-B`) before every step that changes the phone. Total time: about 45 to 60 minutes.
When it finishes, the phone boots slot B. Run `./dualboot.sh slot a` to go to slot A.

If anything stops, read the red `STOP:` message, fix the cause, and run the same command again:
finished steps are detected and skipped where possible.

## Step by step (same thing, one command at a time)

| # | Command | Where the phone must be | What it does |
|---|---|---|---|
| 1 | `./dualboot.sh check` | anywhere | Checks PC tools, free space and the phone connection |
| 2 | `./dualboot.sh build ~/Downloads/INOI_A75-V6_NEEA` | not needed | Builds all images on the PC (about 5 min). Checks the firmware is exactly V6 and that the result matches the tested build byte for byte |
| 3 | `./dualboot.sh install-twrp` | Android or fastboot | Flashes the bundled TWRP into `vendor_boot_a`, disables verified boot, reboots into TWRP |
| 4 | `./dualboot.sh backup` | TWRP | Saves every partition (except your data) to `backups/DATE/`, checked with sha256 |
| 5 | `./dualboot.sh repartition` | TWRP | Shrinks `userdata` and adds `super_b`, `metadata_b`, `userdata_b`. Dry run first; asks for `WIPE` |
| 6 | `./dualboot.sh flash-a` | fastboot | Stock clean Android + TWRP on slot A |
| 7 | `./dualboot.sh flash-b` | anything | Copies slot A firmware (incl. preloader) to slot B, flashes slot B, verifies, boots slot B |

The script moves the phone between Android, TWRP and fastboot by itself.

> 🔒 **Keep `backups/` private and safe** (copy it to another disk or the cloud).
> It holds your IMEI and calibration data (`nvram`, `nvdata`, `proinfo`). Never upload or share it.

## Daily use

| Task | How |
|---|---|
| Switch to slot A / B | `./dualboot.sh slot a` / `./dualboot.sh slot b` (needs USB debugging allowed on the running system, or the phone in TWRP/fastboot) |
| Without a PC | Boot TWRP (`adb reboot recovery` or the key combo), **Reboot** → choose **Slot A** or **Slot B** → **System** |
| Which slot am I on? | `./dualboot.sh status`, or `adb shell getprop ro.boot.slot_suffix` |
| If slot B does not boot | The bootloader falls back to slot A after failed attempts; if not, `./dualboot.sh slot a` from fastboot |

**Can an app switch slots?** Not on stock without root. Switching uses the system `boot_control`
service, which normal apps cannot call. With root (for example Magisk on slot B only), an app or
terminal can run `bootctl set-active-boot-slot 0` (A) or `1` (B) and reboot.

## Putting something else on slot B

Slot B is yours to break. Rules:
- Flash slot B images only to `_b` partitions: `boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`, and the
  dynamic partitions into **`super_b`**, never `super` (that is slot A).
- Slot B finds `super_b` because `vendor_boot_b` has `androidboot.super_partition=super` on its kernel
  command line (Android adds the `_b` suffix itself). Keep that if you replace `vendor_boot_b`.
- Slot B mounts `metadata_b` and `userdata_b` because its **fstab** says so: in `vendor_boot_b`
  (first stage) and in `vendor_b` (`/etc/fstab.mt6789`). A ROM that ships its own vendor or fstab needs
  the same change (`by-name/metadata` → `by-name/metadata_b`, `by-name/userdata` → `by-name/userdata_b`),
  and SELinux labels for `super_b|metadata_b|userdata_b` in `vendor_file_contexts`.
  `tools/build_images.py` shows how; it edits files in place with the same length.
- A super image for slot B must be made for a 24 GiB device named `super_b` with partitions ending in `_b`
  (for example `lpmake --device super_b:25769803776 --group main_b:... --partition system_b:...`).
- Installers that write to `/dev/block/by-name/super` overwrite **slot A**. Don't use them on slot B.

## Undo everything

```sh
./dualboot.sh undo-repartition
```
Restores the original partition table from the plan saved during `repartition`
(also copied into `backups/DATE/gpt-plan/`), erases data and boots slot A.
Slot B is gone afterwards. Slot A keeps the clean stock system.

Last resort if nothing boots: SP Flash Tool with the stock scatter file in **Firmware Upgrade** mode
(not *Format All*, which can erase IMEI data). It restores the stock layout; `nvram`, `nvdata`,
`proinfo`, `protect1/2` can then be restored from your backup if needed.

## Troubleshooting

| Message / symptom | What to do |
|---|---|
| `phone not found` | Check the cable; in Android allow the USB debugging prompt; `adb devices` / `fastboot devices` must list it. On Linux you may need udev rules (`sudo apt install android-sdk-platform-tools-common`) |
| `... is not the INOI A75 V6 build` | You have a different firmware version. Get V6 exactly |
| `output differs from the reference build` | A tool on your PC behaves differently; do not flash. Report it |
| `active slot is 'b'` at install-twrp | `fastboot --set-active=a`, `fastboot reboot bootloader`, run again |
| `bootloader still sees userdata=...` | `fastboot reboot-bootloader` and run `./dualboot.sh repartition` again (it continues) |
| `super_b region ... does not match` | Run `./dualboot.sh flash-b` again. Slot B was not activated, slot A is fine |
| Bootloader says `sparse image write failure` for `super_b` | Expected on this bootloader for the last (empty) chunk; the script verifies the data afterwards |
| TWRP does not start after install-twrp | `fastboot flash boot_a work/boot.img` (stock kernel), then `fastboot reboot recovery` |
| Phone stuck on boot logo after flash-a | First boot takes up to 5 min. Otherwise boot TWRP and **Wipe → Format Data** |

## How it works (short)

- **Partition table:** `userdata` is shrunk from its end; `super_b` (24 GiB), `metadata_b` (32 MiB) and
  `userdata_b` (the rest, about 128 GiB) are added in the freed space. Nothing else moves. Uses
  `tools/gpt_tool.py`, which works only on dumps, verifies the plan independently and refuses to touch any
  other partition. The on-phone script checks the disk still holds the dumped table before writing, and
  reads it back after.
- **Malware removal:** the INOI A75 stock firmware ships with a Triada loader inside
  `/system/lib*/libandroid_runtime.so` ([research](https://github.com/chiptuneXT/INOI-Triada)).
  `tools/patch_libandroid_runtime.py` turns the two hook calls into NOPs and makes the injected functions
  return immediately. It checks the exact original bytes first. Both slots get the patched system.
- **Slot B:** physical `_b` partitions get a copy of slot A's firmware (including the preloader, LU `sdb`
  becomes identical to `sda`) and the stock boot images. `vendor_boot_b` = the bundled TWRP vendor_boot +
  `androidboot.super_partition=super` + fstabs pointing at `metadata_b`/`userdata_b`. `super_b` has its own
  LP metadata (block device `super_b`, group `main_b`, partitions `*_b`).
- **Verified boot** is disabled (`vbmeta` flags = 3) because the images are modified.

## Files

| Path | Content |
|---|---|
| `dualboot.sh` | The script |
| `tools/build_images.py` | Builds `super_a.raw`, `super_b.raw`, `vbmeta_disabled.img` from the stock package |
| `tools/patch_libandroid_runtime.py` | Triada neutralizer (refuses unknown builds) |
| `tools/gpt_tool.py` | Offline GPT planner / verifier |
| `prebuilt/vendor_boot_twrp.img` | TWRP for INOI A75 inside the stock V6 vendor_boot (for slot A) |
| `prebuilt/vendor_boot_b.img` | Same TWRP vendor_boot, set up for slot B |
| `work/` | Created by `build` (large, not part of the repo) |
| `backups/` | Created by `backup` (**private**, not part of the repo) |

TWRP source: [recovery-device_inoi_INOI_A75](https://github.com/idabgsram/recovery-device_inoi_INOI_A75).

## Disclaimer

Unofficial, not affiliated with INOI. Provided as is, without any warranty. You alone are responsible
for what happens to your device.

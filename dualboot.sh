#!/usr/bin/env bash
# INOI A75 (MT6789, 512 GB UFS) dual boot: stock clean Android on slot A, a second
# independent system on slot B (own super_b, metadata_b, userdata_b).
#
#   ./dualboot.sh check                  check PC tools and the phone
#   ./dualboot.sh build STOCK_DIR        build all images from the stock V6 package (PC only)
#   ./dualboot.sh install-twrp           flash bundled TWRP to vendor_boot_a, boot into it
#   ./dualboot.sh backup                 [TWRP] back up every partition (except userdata)
#   ./dualboot.sh repartition            [TWRP] add super_b/metadata_b/userdata_b (WIPES userdata)
#   ./dualboot.sh flash-a                stock clean Android on slot A (WIPES userdata)
#   ./dualboot.sh flash-b                set up slot B and boot it (WIPES userdata_b)
#   ./dualboot.sh install STOCK_DIR      all of the above, in order, with confirmations
#   ./dualboot.sh slot a|b               switch slot and reboot
#   ./dualboot.sh status                 show mode, slot and /data size
#   ./dualboot.sh undo-repartition       [TWRP] restore the original partition table
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HERE/work}
BACKUPS=$HERE/backups
PRE=$HERE/prebuilt
GPT=$WORK/gpt
DISK=sdc
SS=4096
SUPER_B=24GiB
SUPER_B_BYTES=25769803776
METADATA_B=32MiB
USERDATA_B_GIB=${USERDATA_B_GIB:-128}
MIN_USERDATA_GIB=32
FW="lk tee gz scp sspm mcupm spmfw dpm pi_img md1img"
[ -d "$HOME/android/platform-tools" ] && PATH=$HOME/android/platform-tools:$PATH

# ------------------------------------------------------------------ helpers
say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m  OK\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  !! %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mSTOP: %s\033[0m\n' "$*" >&2; exit 1; }
confirm() {
  local word=$1; shift
  printf '\n\033[1;33m%s\033[0m\n' "$*"
  if [ "${YES:-}" = "$word" ] || [ "${YES:-}" = all ]; then echo "(confirmed by YES=${YES})"; return; fi
  read -rp "Type $word to continue: " a
  [ "$a" = "$word" ] || die "not confirmed; nothing was changed in this step"
}
# Never aborts the script: callers always check the output itself.
rsh() { adb shell "$1" </dev/null | tr -d '\r' || true; }

mode() {
  if fastboot devices 2>/dev/null | grep -q .; then echo fastboot; return; fi
  local s; s=$(adb devices 2>/dev/null | awk 'NR>1 && NF {print $2; exit}')
  echo "${s:-none}"
}
wait_mode() {
  local want=$1 t=${2:-300} i=0
  while [ $i -lt "$t" ]; do
    [ "$(mode)" = "$want" ] && return 0
    sleep 2; i=$((i + 2))
  done
  die "the phone did not show up in $want mode within ${t}s"
}
to_fastboot() {
  case $(mode) in
    fastboot) ;;
    device|recovery) adb reboot bootloader ;;
    unauthorized) die "allow USB debugging on the phone screen, then run again" ;;
    *) die "phone not found. Connect it and boot Android (USB debugging on), TWRP, or fastboot" ;;
  esac
  wait_mode fastboot 120
}
to_recovery() {
  case $(mode) in
    recovery) ;;
    fastboot) fastboot reboot recovery >/dev/null 2>&1 ;;
    device) adb reboot recovery ;;
    unauthorized) die "allow USB debugging on the phone screen, then run again" ;;
    *) die "phone not found" ;;
  esac
  wait_mode recovery 240
  sleep 3
  [ "$(rsh 'id -u')" = 0 ] || die "TWRP adb shell is not root"
}
need_build() { [ -f "$WORK/BUILD_OK" ] || die "run ./dualboot.sh build STOCK_DIR first"; }
check_prebuilt() { (cd "$PRE" && sha256sum -c --quiet SHA256SUMS) || die "prebuilt images are damaged (re-download the repo)"; }
check_disk() {
  [ "$(rsh "readlink -f /dev/block/by-name/super")" = "/dev/block/${DISK}59" ] || die "unexpected partition layout (super is not ${DISK}59): not an INOI A75?"
  [ "$(rsh "cat /sys/block/$DISK/queue/logical_block_size")" = $SS ] || die "sector size is not $SS"
}
has_part() { [ -n "$(rsh "ls /dev/block/by-name/$1 2>/dev/null")" ]; }
fb_flash() {
  local part=$1 img=$2
  [ -f "$img" ] || die "$img missing"
  printf '  flash %-16s ' "$part"
  fastboot flash "$part" "$img" >"$WORK/fastboot.log" 2>&1 || { echo; cat "$WORK/fastboot.log"; die "flashing $part failed"; }
  echo OK
}
latest_backup() { ls -d "$BACKUPS"/*/ 2>/dev/null | sort | tail -1 || true; }

# ------------------------------------------------------------------ commands
cmd_check() {
  say "PC tools"
  local miss=0
  for t in adb fastboot python3 simg2img debugfs e2fsck sha256sum; do
    if command -v $t >/dev/null; then ok "$t"; else warn "$t missing"; miss=1; fi
  done
  [ $miss = 0 ] || die "install missing tools, e.g. Debian/Ubuntu: sudo apt install adb fastboot python3 android-sdk-libsparse-utils e2fsprogs"
  local fv; fv=$(fastboot --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
  ok "fastboot version ${fv:-unknown} (Google platform-tools 34 or newer recommended)"
  mkdir -p "$WORK"
  local free; free=$(df -BG --output=avail "$WORK" | tail -1 | tr -dc 0-9)
  [ "$free" -ge 30 ] && ok "${free} GB free in $WORK" || warn "only ${free} GB free in $WORK (need about 30 GB)"
  check_prebuilt && ok "prebuilt images"
  say "Phone"
  local m; m=$(mode); echo "  mode: $m"
  case $m in
    fastboot) echo "  slot: $(fastboot getvar current-slot 2>&1 | sed -n 's/^current-slot: *//p')" ;;
    device|recovery) echo "  model: $(rsh 'getprop ro.product.model')  slot: $(rsh 'getprop ro.boot.slot_suffix')" ;;
  esac
}

cmd_build() {
  local stock=${1:-}
  [ -n "$stock" ] && [ -d "$stock" ] || die "usage: ./dualboot.sh build /path/to/INOI_A75-V6_NEEA"
  say "Building images in $WORK (takes a few minutes, about 30 GB disk)"
  rm -f "$WORK/BUILD_OK"
  python3 -I "$HERE/tools/build_images.py" "$stock" "$WORK" | grep -vE '^0x|sha256 '
  [ -f "$WORK/BUILD_OK" ] || die "build failed"
}

cmd_install_twrp() {
  need_build; check_prebuilt
  say "Install TWRP into vendor_boot_a"
  to_fastboot
  local slot; slot=$(fastboot getvar current-slot 2>&1 | sed -n 's/^current-slot: *//p')
  [ "$slot" = a ] || die "active slot is '$slot'; this guide starts from slot A (fastboot --set-active=a)"
  confirm TWRP "This replaces vendor_boot_a with TWRP and disables verified boot (vbmeta_a)."
  fb_flash vendor_boot_a "$PRE/vendor_boot_twrp.img"
  fb_flash vbmeta_a "$WORK/vbmeta_disabled.img"
  fastboot reboot recovery >/dev/null 2>&1
  say "Waiting for TWRP"
  wait_mode recovery 240
  ok "TWRP is running"
}

cmd_backup() {
  to_recovery; check_disk
  local out; out=$BACKUPS/$(date +%Y%m%d-%H%M%S); mkdir -p "$out"
  say "Backup to $out (about 12 GB, 10-20 minutes)"
  local parts; parts=$(rsh 'cd /dev/block/by-name && for p in *; do [ -e "$p" ] && echo $p; done' | grep -vxE 'userdata|userdata_b|sd[a-z]')
  : >"$out/SHA256SUMS"
  for p in $parts; do
    adb exec-out "dd if=/dev/block/by-name/$p bs=4194304 2>/dev/null" >"$out/$p.img"
    local r l; r=$(rsh "sha256sum /dev/block/by-name/$p" | cut -d' ' -f1); l=$(sha256sum "$out/$p.img" | cut -d' ' -f1)
    [ "$r" = "$l" ] || die "backup of $p does not match the phone; run backup again"
    echo "$l  $p.img" >>"$out/SHA256SUMS"; printf '  %s\n' "$p"
  done
  for lu in sda sdb; do
    adb exec-out "dd if=/dev/block/$lu bs=4194304 2>/dev/null" >"$out/LU_$lu.img"
    [ "$(rsh "sha256sum /dev/block/$lu" | cut -d' ' -f1)" = "$(sha256sum "$out/LU_$lu.img" | cut -d' ' -f1)" ] || die "backup of $lu mismatch"
    echo "$(sha256sum "$out/LU_$lu.img" | cut -d' ' -f1)  LU_$lu.img" >>"$out/SHA256SUMS"
  done
  touch "$out/BACKUP_OK"
  ok "backup complete. Copy $out to another disk or cloud. It contains your IMEI/calibration (nvram, nvdata, proinfo): never share it."
}

gpt_userdata_mib() {  # size of userdata in MiB from the primary dump
  python3 -I - "$1" <<'EOF'
import struct, sys
d = open(sys.argv[1], 'rb').read(); ss = 4096
lba, n, esz = struct.unpack_from('<QII', d, ss + 72)
for i in range(n):
    e = d[lba * ss + i * esz: lba * ss + (i + 1) * esz]
    if e[56:56 + 72].decode('utf-16-le').split('\0')[0] == 'userdata':
        first, last = struct.unpack_from('<QQ', e, 32)
        print((last - first + 1) * ss // (1 << 20)); break
EOF
}

cmd_repartition() {
  to_recovery; check_disk
  if has_part super_b; then ok "already repartitioned (super_b exists)"; return; fi
  [ -n "$(latest_backup)" ] && [ -f "$(latest_backup)/BACKUP_OK" ] || die "make a backup first: ./dualboot.sh backup"
  local T="python3 -I $HERE/tools/gpt_tool.py" R=/data/local/tmp/gpt
  rsh 'umount /data /sdcard /data/media 2>/dev/null; true' >/dev/null
  rsh "mkdir -p $R" >/dev/null
  say "Dump the partition table"
  rm -rf "$GPT"; mkdir -p "$GPT"; cd "$GPT"
  local size512; size512=$(rsh "cat /sys/block/$DISK/size")
  rsh "dd if=/dev/block/$DISK of=$R/head.bin bs=$SS count=34 2>/dev/null"
  adb pull $R/head.bin head.bin >/dev/null
  $T dumpcmds --head-dump head.bin --sector $SS --dev /dev/block/$DISK --disk-size-512 "$size512" >dumpcmds.txt || { cat dumpcmds.txt; die "dumpcmds failed"; }
  grep '^adb shell su -c' dumpcmds.txt | sed -E 's/^adb shell su -c "(.*)"$/\1/' | while read -r c; do rsh "$c" >/dev/null; done
  adb pull $R/gpt-primary.bin gpt-primary.bin >/dev/null
  adb pull $R/gpt-backup.bin gpt-backup.bin >/dev/null
  $T show gpt-primary.bin gpt-backup.bin --sector $SS | tail -2
  local ud new; ud=$(gpt_userdata_mib gpt-primary.bin)
  new=$((ud - 24576 - 32 - USERDATA_B_GIB * 1024))
  [ "$new" -ge $((MIN_USERDATA_GIB * 1024)) ] || die "not enough space: userdata would be ${new} MiB"
  say "Plan: userdata ${ud} MiB -> ${new} MiB, + super_b $SUPER_B, metadata_b $METADATA_B, userdata_b ~${USERDATA_B_GIB} GiB"
  $T plan --primary gpt-primary.bin --backup gpt-backup.bin --sector $SS --dev /dev/block/$DISK --out plan \
     --shrink-end userdata:${new}MiB --add super_b:$SUPER_B --add metadata_b:$METADATA_B --add userdata_b:rest | tail -12
  $T verify --orig-primary gpt-primary.bin --orig-backup gpt-backup.bin --new-primary plan/new-primary.bin \
     --new-backup plan/new-backup.bin --sector $SS --expect-changed userdata --expect-added super_b,metadata_b,userdata_b | tail -1
  adb push plan/new-primary.bin plan/new-backup.bin plan/write-gpt.sh plan/restore-gpt.sh $R/ >/dev/null
  rsh "sh $R/write-gpt.sh" | tail -1 | grep -q 'CHECKS OK' || die "on-phone checks failed: $(rsh "sh $R/write-gpt.sh" | tail -1)"
  ok "dry run passed (nothing written yet)"
  confirm WIPE "Write the new partition table? ALL DATA ON THE PHONE (photos, apps, internal storage) WILL BE ERASED."
  local res; res=$(rsh "sh $R/write-gpt.sh --write" | tail -1)
  if [ "$res" != "WRITE OK" ]; then
    warn "write failed: $res. Restoring the original table NOW."
    rsh "sh $R/restore-gpt.sh --write" | tail -1
    die "partition table was not changed; do not reboot before reading the message above"
  fi
  ok "new partition table written"
  adb reboot bootloader; wait_mode fastboot 120
  local want got
  want=$(sed -n 's/^  partition-size:userdata: \(0x[0-9a-f]*\).*/\1/p' plan/plan.txt)
  got=0x$(fastboot getvar partition-size:userdata 2>&1 | sed -n 's/^partition-size:userdata: *//p' | sed 's/^0x//')
  [ "$got" = "$want" ] || die "bootloader still sees userdata=$got (want $want). Run: fastboot reboot-bootloader, then ./dualboot.sh repartition again"
  ok "bootloader sees the new layout"
  fastboot erase userdata >/dev/null 2>&1 && fastboot erase metadata >/dev/null 2>&1 || die "erase failed"
  ok "userdata and metadata erased"
  cp -r "$GPT" "$(latest_backup)/gpt-plan"
}

cmd_flash_a() {
  need_build; check_prebuilt; to_fastboot
  confirm WIPE-A "Flash stock clean Android to slot A? Slot A data (userdata) will be erased."
  say "Flash slot A"
  fastboot --set-active=a >/dev/null 2>&1
  fb_flash super "$WORK/super_a.raw"
  fb_flash boot_a "$WORK/boot.img"
  fb_flash dtbo_a "$WORK/dtbo.img"
  fb_flash vendor_boot_a "$PRE/vendor_boot_twrp.img"
  fb_flash vbmeta_a "$WORK/vbmeta_disabled.img"
  fb_flash vbmeta_system_a "$WORK/vbmeta_system.img"
  fb_flash vbmeta_vendor_a "$WORK/vbmeta_vendor.img"
  fastboot erase userdata >/dev/null 2>&1 && fastboot erase metadata >/dev/null 2>&1 || die "erase failed"
  ok "slot A done"
  if [ "${NO_REBOOT:-}" != 1 ]; then fastboot reboot >/dev/null 2>&1; ok "rebooting into slot A (first boot takes a few minutes)"; fi
}

verify_super_b() {
  say "Verify super_b on the phone (a few minutes)"
  while read -r off len want; do
    got=$(rsh "dd if=/dev/block/by-name/super_b bs=4096 skip=$((off / 4096)) count=$(((len + 4095) / 4096)) 2>/dev/null | head -c $len | sha256sum" | cut -d' ' -f1)
    [ "$got" = "$want" ] || die "super_b region at $off does not match. Slot B is NOT activated; slot A is untouched. Run ./dualboot.sh flash-b again."
    printf '  region %-11s OK\n' "$off"
  done <"$WORK/super_b.regions"
}

cmd_flash_b() {
  need_build; check_prebuilt; to_recovery; check_disk
  for p in super_b metadata_b userdata_b preloader_raw_a preloader_raw_b; do has_part $p || die "$p not found; run ./dualboot.sh repartition first"; done
  [ "$(rsh 'blockdev --getsize64 /dev/block/by-name/super_b')" = $SUPER_B_BYTES ] || die "super_b is not 24 GiB"
  confirm WIPE-B "Set up slot B? Everything on slot B (userdata_b) will be erased. Slot A is not touched."
  mkdir -p "$WORK/fw"
  say "Copy slot A firmware from the phone"
  for p in $FW; do
    adb exec-out "dd if=/dev/block/by-name/${p}_a bs=4194304 2>/dev/null" >"$WORK/fw/${p}.img"
    [ "$(rsh "sha256sum /dev/block/by-name/${p}_a" | cut -d' ' -f1)" = "$(sha256sum "$WORK/fw/$p.img" | cut -d' ' -f1)" ] || die "reading ${p}_a failed; run again"
    printf '  %s\n' "$p"
  done
  say "Preloader: copy slot A preloader to slot B"
  [ "$(rsh 'head -c 4096 /dev/block/sda | sha256sum')" = "$(rsh 'head -c 4096 /dev/block/sdb | sha256sum')" ] || die "boot LU headers differ; not the layout this guide was tested on"
  local pa; pa=$(rsh 'sha256sum /dev/block/by-name/preloader_raw_a' | cut -d' ' -f1)
  rsh 'dd if=/dev/block/by-name/preloader_raw_a of=/tmp/pl.img bs=4096 2>/dev/null'
  [ "$(rsh 'sha256sum /tmp/pl.img' | cut -d' ' -f1)" = "$pa" ] || die "preloader copy failed (nothing written)"
  rsh 'dd if=/tmp/pl.img of=/dev/block/by-name/preloader_raw_b bs=4096 conv=fsync 2>/dev/null; sync; echo 3 > /proc/sys/vm/drop_caches'
  [ "$(rsh 'sha256sum /dev/block/by-name/preloader_raw_b' | cut -d' ' -f1)" = "$pa" ] || die "preloader_raw_b readback mismatch. Do NOT switch to slot B. Restore with: adb push backups/.../preloader_raw_b.img /tmp/ and dd it back"
  ok "preloader_raw_b = preloader_raw_a"
  say "Erase metadata_b and userdata_b"
  rsh 'dd if=/dev/zero of=/dev/block/by-name/metadata_b bs=1048576 count=32 conv=fsync 2>/dev/null; dd if=/dev/zero of=/dev/block/by-name/userdata_b bs=1048576 count=64 conv=fsync 2>/dev/null; sync'
  ok "done"
  say "Flash slot B (fastboot)"
  to_fastboot
  for p in $FW; do fb_flash ${p}_b "$WORK/fw/$p.img"; done
  fb_flash boot_b "$WORK/boot.img"
  fb_flash dtbo_b "$WORK/dtbo.img"
  fb_flash vbmeta_b "$WORK/vbmeta_disabled.img"
  fb_flash vbmeta_system_b "$WORK/vbmeta_system.img"
  fb_flash vbmeta_vendor_b "$WORK/vbmeta_vendor.img"
  fb_flash vendor_boot_b "$PRE/vendor_boot_b.img"
  printf '  flash %-16s ' super_b
  if fastboot flash super_b "$WORK/super_b.raw" >"$WORK/fastboot.log" 2>&1; then echo OK
  else echo "(bootloader reported an error on the last chunk; this is expected, checking the data instead)"; fi
  to_recovery
  verify_super_b
  say "Activate slot B and boot it"
  to_fastboot
  fastboot --set-active=b >/dev/null 2>&1
  fastboot reboot >/dev/null 2>&1
  ok "slot B is booting (first boot takes a few minutes). Switch back any time: ./dualboot.sh slot a"
}

cmd_slot() {
  local s=${1:-}; case $s in a|b) ;; *) die "usage: ./dualboot.sh slot a|b" ;; esac
  to_fastboot
  fastboot --set-active=$s >/dev/null 2>&1 || die "set-active failed"
  fastboot reboot >/dev/null 2>&1
  ok "booting slot $s"
}

cmd_status() {
  local m; m=$(mode); echo "mode: $m"
  case $m in
    fastboot) echo "slot: $(fastboot getvar current-slot 2>&1 | sed -n 's/^current-slot: *//p')" ;;
    device|recovery)
      echo "slot: $(rsh 'getprop ro.boot.slot_suffix')"
      echo "super: $(rsh 'getprop ro.boot.super_partition')"
      rsh 'df -h /data 2>/dev/null | tail -1' ;;
  esac
}

cmd_undo() {
  local plan; plan=$(ls -d "$GPT/plan" "$BACKUPS"/*/gpt-plan/plan 2>/dev/null | head -1 || true)
  [ -n "$plan" ] || die "no saved partition plan found (work/gpt/plan or backups/*/gpt-plan/plan)"
  to_recovery; check_disk
  local R=/data/local/tmp/gpt
  rsh 'umount /data /sdcard /data/media 2>/dev/null; true' >/dev/null
  rsh "mkdir -p $R" >/dev/null
  adb push "$plan/gpt-primary.bin" "$plan/gpt-backup.bin" "$plan/restore-gpt.sh" $R/ >/dev/null
  rsh "sh $R/restore-gpt.sh" | tail -1
  confirm RESTORE "Restore the original partition table? Slot B and ALL data will be erased."
  [ "$(rsh "sh $R/restore-gpt.sh --write" | tail -1)" = "RESTORE OK" ] || die "restore failed; do not reboot, ask for help"
  adb reboot bootloader; wait_mode fastboot 120
  fastboot --set-active=a >/dev/null 2>&1
  fastboot erase userdata >/dev/null 2>&1; fastboot erase metadata >/dev/null 2>&1
  ok "original layout restored"
  if [ "${NO_REBOOT:-}" != 1 ]; then fastboot reboot >/dev/null 2>&1; ok "booting slot A"; fi
}

cmd_install() {
  local stock=${1:-}; [ -n "$stock" ] || die "usage: ./dualboot.sh install /path/to/INOI_A75-V6_NEEA"
  cmd_check
  [ -f "$WORK/BUILD_OK" ] || cmd_build "$stock"
  if [ "$(mode)" != recovery ]; then cmd_install_twrp; fi
  [ -n "$(latest_backup)" ] && [ -f "$(latest_backup)/BACKUP_OK" ] || cmd_backup
  cmd_repartition
  NO_REBOOT=1 cmd_flash_a
  cmd_flash_b
  say "ALL DONE. Slot B is booting now. Switch with ./dualboot.sh slot a / slot b"
}

c=${1:-}; shift || true
case $c in
  check) cmd_check ;;
  build) cmd_build "$@" ;;
  install-twrp) cmd_install_twrp ;;
  backup) cmd_backup ;;
  repartition) cmd_repartition ;;
  flash-a) cmd_flash_a ;;
  flash-b) cmd_flash_b ;;
  install) cmd_install "$@" ;;
  slot) cmd_slot "$@" ;;
  status) cmd_status ;;
  undo-repartition) cmd_undo ;;
  *) sed -n '2,17p' "$0"; exit 1 ;;
esac

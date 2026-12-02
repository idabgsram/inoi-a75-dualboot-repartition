# Panduan dual boot INOI A75

[English](README.md) · **Bahasa Indonesia**

Ubah INOI A75 (MediaTek MT6789, 512 GB) jadi HP dual boot:

| | Slot A | Slot B |
|---|---|---|
| Sistem | Android 14 stock INOI (V6), **malware Triada bawaan pabrik sudah dibuang** | Android stock bersih yang sama, siap untuk eksperimen (kernel custom, ROM port, dll.) |
| `super` (system, vendor, ...) | `super` 9 GiB | `super_b` 24 GiB |
| Penyimpanan internal (`/data`) | `userdata` sekitar 314 GiB | `userdata_b` sekitar 128 GiB |
| Recovery | TWRP | TWRP |

Kedua slot tidak berbagi aplikasi, pengaturan, atau file. Kalau slot B rusak, slot A tidak ikut kena.
Pindah slot cukup satu perintah: `./dualboot.sh slot a` atau `./dualboot.sh slot b`.

> ⚠️ **Baca dulu.**
> - Proses ini **menghapus semua isi HP** (foto, aplikasi, penyimpanan internal). Backup file-mu dulu.
> - Kesalahan saat mengubah partisi bisa membuat HP brick atau menghapus data IMEI/kalibrasi.
>   Script ini mengecek setiap langkah dan berhenti kalau ada yang tidak sesuai, tapi **risiko ditanggung sendiri**.
> - Dibuat dan diuji di **satu** INOI A75 512 GB dengan firmware stock V6
>   (`UP1A.231005.007/50826`, 28-08-2025). Ukuran memori atau versi firmware lain ditolak atau belum diuji.
> - Setiap langkah sudah dikerjakan dan diverifikasi manual di HP tersebut, dan `build` menghasilkan image yang
>   sama persis byte-per-byte dengan yang diuji. Menjalankan `dualboot.sh install` penuh dari awal sampai akhir belum pernah diuji.

## Yang dibutuhkan

1. **INOI A75** dengan **bootloader sudah di-unlock**. Biasanya: Setelan → Tentang ponsel → ketuk
   *Nomor versi* 7 kali → Opsi developer → aktifkan **OEM unlocking** dan **USB debugging**, lalu
   `adb reboot bootloader` dan `fastboot flashing unlock` (konfirmasi di HP; ini menghapus isi HP).
2. **PC Linux** (Ubuntu/Debian/Fedora/Arch ...) dengan ruang kosong sekitar **30 GB**, dan kabel USB yang bagus.
3. **Firmware stock INOI A75 V6** (paket SP Flash Tool, folder `INOI_A75-V6_NEEA` berisi `super.img`,
   `boot.img`, `vbmeta.img`, ...). Tidak disertakan di sini: cari sendiri (Google, grup Telegram INOI). Ekstrak di mana saja.
4. Baterai di atas 50 %.

Pasang tools-nya (Ubuntu/Debian):
```sh
sudo apt install git adb fastboot python3 android-sdk-libsparse-utils e2fsprogs
```
Fedora: `sudo dnf install git android-tools python3 e2fsprogs`. Arch: `sudo pacman -S git android-tools python e2fsprogs`.
Kalau `fastboot` dari distro-mu sudah sangat lama, pakai
[platform-tools](https://developer.android.com/tools/releases/platform-tools) dari Google
(ekstrak ke `~/android/platform-tools`; script otomatis memakainya).

## Pasang cepat (satu perintah)

```sh
git clone https://github.com/idabgsram/inoi-a75-dualboot-repartition.git
cd inoi-a75-dualboot-repartition
./dualboot.sh check
./dualboot.sh install ~/Downloads/INOI_A75-V6_NEEA     # lokasi firmware stock yang sudah diekstrak
```

Sambungkan HP dulu dalam keadaan menyala di Android dengan USB debugging diizinkan (atau sudah di mode fastboot).
Script menjalankan semua langkah di bawah secara berurutan, dan meminta kamu mengetik sebuah kata (`TWRP`,
`WIPE`, `WIPE-A`, `WIPE-B`) sebelum setiap langkah yang mengubah HP. Total waktu: sekitar 45 sampai 60 menit.
Setelah selesai, HP boot ke slot B. Jalankan `./dualboot.sh slot a` untuk pindah ke slot A.

Kalau ada yang berhenti, baca pesan merah `STOP:`, perbaiki penyebabnya, lalu jalankan perintah yang sama lagi.
Langkah yang sudah selesai akan dikenali dan dilewati kalau memungkinkan.

## Langkah demi langkah (sama saja, satu perintah per langkah)

| # | Perintah | HP harus di mana | Fungsinya |
|---|---|---|---|
| 1 | `./dualboot.sh check` | di mana saja | Cek tools di PC, ruang kosong, dan koneksi HP |
| 2 | `./dualboot.sh build ~/Downloads/INOI_A75-V6_NEEA` | tidak perlu | Membuat semua image di PC (sekitar 5 menit). Mengecek firmware benar-benar V6 dan hasilnya sama persis byte-per-byte dengan build yang sudah diuji |
| 3 | `./dualboot.sh install-twrp` | Android atau fastboot | Flash TWRP bawaan repo ke `vendor_boot_a`, mematikan verified boot, lalu reboot ke TWRP |
| 4 | `./dualboot.sh backup` | TWRP | Menyimpan semua partisi (kecuali data pribadi) ke `backups/TANGGAL/`, dicek sha256 |
| 5 | `./dualboot.sh repartition` | TWRP | Memperkecil `userdata` dan menambah `super_b`, `metadata_b`, `userdata_b`. Ada uji coba (dry run) dulu; minta ketik `WIPE` |
| 6 | `./dualboot.sh flash-a` | fastboot | Android stock bersih + TWRP di slot A |
| 7 | `./dualboot.sh flash-b` | di mana saja | Menyalin firmware slot A (termasuk preloader) ke slot B, flash slot B, verifikasi, lalu boot slot B |

Script memindahkan HP antara Android, TWRP, dan fastboot sendiri.

> 🔒 **Simpan folder `backups/` baik-baik dan jangan dibagikan** (salin ke disk lain atau cloud pribadi).
> Isinya data IMEI dan kalibrasi HP-mu (`nvram`, `nvdata`, `proinfo`). Jangan pernah di-upload ke publik.

## Pemakaian sehari-hari

| Mau apa | Caranya |
|---|---|
| Pindah ke slot A / B | `./dualboot.sh slot a` / `./dualboot.sh slot b` (butuh USB debugging diizinkan di sistem yang sedang jalan, atau HP sedang di TWRP/fastboot) |
| Tanpa PC | Masuk TWRP (`adb reboot recovery` atau kombinasi tombol), **Reboot** → pilih **Slot A** atau **Slot B** → **System** |
| Sedang di slot mana? | `./dualboot.sh status`, atau `adb shell getprop ro.boot.slot_suffix` |
| Slot B tidak mau boot | Bootloader kembali ke slot A setelah beberapa kali gagal; kalau tidak, `./dualboot.sh slot a` dari fastboot |

**Bisa pindah slot lewat aplikasi?** Tidak bisa di stock tanpa root. Pindah slot memakai service sistem
`boot_control` yang tidak boleh dipanggil aplikasi biasa. Dengan root (misalnya Magisk hanya di slot B),
aplikasi atau terminal bisa menjalankan `bootctl set-active-boot-slot 0` (A) atau `1` (B), lalu reboot.

## Memasang sistem lain di slot B

Slot B bebas dipakai eksperimen. Aturannya:
- Image untuk slot B hanya di-flash ke partisi `_b`: `boot_b`, `vendor_boot_b`, `dtbo_b`, `vbmeta_b`, dan
  partisi dinamis ke **`super_b`**, jangan ke `super` (itu milik slot A).
- Slot B memakai `super_b` karena `vendor_boot_b` punya `androidboot.super_partition=super` di cmdline kernel
  (akhiran `_b` ditambahkan Android sendiri). Pertahankan ini kalau mengganti `vendor_boot_b`.
- Slot B memakai `metadata_b` dan `userdata_b` karena **fstab**-nya menunjuk ke sana: di `vendor_boot_b`
  (first stage) dan di `vendor_b` (`/etc/fstab.mt6789`). ROM yang membawa vendor atau fstab sendiri perlu
  perubahan yang sama (`by-name/metadata` → `by-name/metadata_b`, `by-name/userdata` → `by-name/userdata_b`),
  plus label SELinux untuk `super_b|metadata_b|userdata_b` di `vendor_file_contexts`.
  Contohnya ada di `tools/build_images.py` (mengedit file langsung dengan panjang yang sama).
- Image super untuk slot B harus dibuat untuk device 24 GiB bernama `super_b` dengan partisi berakhiran `_b`
  (misalnya `lpmake --device super_b:25769803776 --group main_b:... --partition system_b:...`).
- Installer yang menulis ke `/dev/block/by-name/super` akan menimpa **slot A**. Jangan dipakai di slot B.

## Mengembalikan semuanya

```sh
./dualboot.sh undo-repartition
```
Mengembalikan tabel partisi asli dari plan yang disimpan saat `repartition` (juga disalin ke
`backups/TANGGAL/gpt-plan/`), menghapus data, lalu boot slot A. Setelah itu slot B hilang.
Slot A tetap berisi sistem stock yang bersih.

Jalan terakhir kalau tidak ada yang bisa boot: SP Flash Tool dengan scatter file stock, mode
**Firmware Upgrade** (jangan *Format All*, karena bisa menghapus data IMEI). Cara ini mengembalikan layout
stock; `nvram`, `nvdata`, `proinfo`, `protect1/2` bisa dikembalikan dari backup kalau perlu.

## Kalau ada masalah

| Pesan / gejala | Yang harus dilakukan |
|---|---|
| `phone not found` | Cek kabel; di Android izinkan dialog USB debugging; `adb devices` / `fastboot devices` harus menampilkan HP. Di Linux mungkin perlu udev rules (`sudo apt install android-sdk-platform-tools-common`) |
| `... is not the INOI A75 V6 build` | Versi firmware-mu berbeda. Harus persis V6 |
| `output differs from the reference build` | Ada tool di PC-mu yang hasilnya beda; jangan di-flash. Laporkan |
| `active slot is 'b'` saat install-twrp | `fastboot --set-active=a`, `fastboot reboot bootloader`, lalu ulangi |
| `bootloader still sees userdata=...` | `fastboot reboot-bootloader`, lalu jalankan `./dualboot.sh repartition` lagi (akan melanjutkan) |
| `super_b region ... does not match` | Jalankan `./dualboot.sh flash-b` lagi. Slot B belum diaktifkan, slot A aman |
| Bootloader menampilkan `sparse image write failure` untuk `super_b` | Normal di bootloader ini untuk chunk terakhir (yang kosong); script mengecek datanya setelah itu |
| TWRP tidak muncul setelah install-twrp | `fastboot flash boot_a work/boot.img` (kernel stock), lalu `fastboot reboot recovery` |
| HP diam di logo setelah flash-a | Boot pertama bisa sampai 5 menit. Kalau lebih, masuk TWRP lalu **Wipe → Format Data** |

## Cara kerjanya (singkat)

- **Tabel partisi:** `userdata` diperkecil dari ujungnya; `super_b` (24 GiB), `metadata_b` (32 MiB) dan
  `userdata_b` (sisanya, sekitar 128 GiB) ditambahkan di ruang yang kosong. Partisi lain tidak bergeser.
  Memakai `tools/gpt_tool.py` yang hanya bekerja pada hasil dump, memverifikasi plan secara terpisah, dan menolak
  menyentuh partisi lain. Script di HP mengecek bahwa disk masih berisi tabel yang di-dump sebelum menulis,
  lalu membaca ulang setelahnya.
- **Pembersihan malware:** firmware stock INOI A75 membawa loader Triada di dalam
  `/system/lib*/libandroid_runtime.so` ([riset](https://github.com/chiptuneXT/INOI-Triada)).
  `tools/patch_libandroid_runtime.py` mengubah dua pemanggilan hook jadi NOP dan membuat fungsi sisipan langsung
  return. Byte aslinya dicek dulu. Kedua slot memakai system yang sudah di-patch.
- **Slot B:** partisi fisik `_b` diisi salinan firmware slot A (termasuk preloader; LU `sdb` jadi identik dengan
  `sda`) dan image boot stock. `vendor_boot_b` = vendor_boot TWRP bawaan + `androidboot.super_partition=super`
  + fstab yang menunjuk `metadata_b`/`userdata_b`. `super_b` punya metadata LP sendiri (block device `super_b`,
  grup `main_b`, partisi `*_b`).
- **Verified boot** dimatikan (flag `vbmeta` = 3) karena image-nya dimodifikasi.

## Isi repo

| Path | Isi |
|---|---|
| `dualboot.sh` | Script utama |
| `tools/build_images.py` | Membuat `super_a.raw`, `super_b.raw`, `vbmeta_disabled.img` dari paket stock |
| `tools/patch_libandroid_runtime.py` | Penetral Triada (menolak build yang tidak dikenal) |
| `tools/gpt_tool.py` | Perencana / pemeriksa GPT (offline) |
| `prebuilt/vendor_boot_twrp.img` | TWRP INOI A75 di dalam vendor_boot stock V6 (untuk slot A) |
| `prebuilt/vendor_boot_b.img` | vendor_boot TWRP yang sama, disiapkan untuk slot B |
| `work/` | Dibuat oleh `build` (besar, bukan bagian repo) |
| `backups/` | Dibuat oleh `backup` (**pribadi**, bukan bagian repo) |

Source TWRP: [recovery-device_inoi_INOI_A75](https://github.com/idabgsram/recovery-device_inoi_INOI_A75).

## Disclaimer

Tidak resmi dan tidak berafiliasi dengan INOI. Disediakan apa adanya, tanpa garansi apa pun.
Segala akibat pada perangkatmu menjadi tanggung jawabmu sendiri.

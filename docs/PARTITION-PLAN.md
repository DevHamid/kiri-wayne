# M3 - Kiri's disk layout on wayne's GPT

Decision record for card **t_70a8ae13**: where Kiri's partitions live on the Xiaomi
Mi 6X (`wayne`, eMMC HCG8a4, 58.2 GiB, serial 884402d).

**Verdict:** do **not** touch the phone's GPT. Keep the four KIRI labels inside a
**nested GPT written into `p61` (`system`)**, the same container cheip-os already
uses there, and let `kiri-initd` resolve device paths from `/proc/cmdline`
(`kiri.disk=`, `kiri.boot=`, `kiri.state=`, `kiri.root_a=`, `kiri.root_b=`).
M4 (RAM boot) needs **no partition at all**. Details and the code changes are below.

## 1. What wayne's disk really looks like

Read-only facts recorded on this handset (cheip-os repo, `devices/xiaomi-wayne/`):

| Partition | Label / role | Size | How it was measured |
|---|---|---|---|
| whole disk | eMMC HCG8a4 | 58.2 GiB | `fdisk` (`research/BOOT-ROOT-UUID-MISMATCH.md:31`) |
| `p56` | `modem` firmware | 192 MiB | `TECHNICAL.md:75-83` |
| `p58` | `boot` - Android boot.img, the cheip-os / Kiri boot slot | 64 MiB exact (`67,108,864 B`) | boot backup size, `PROGRESS.md:1200` |
| `p61` | `system` - holds a **nested GPT** | 6064.6 MiB (`12,420,214` sectors) | `/sys/class/block/mmcblk0p61/size = 12420214`, `/proc/partitions = 6210107 KiB` |
| `p61` inner `p1` | `pmOS_boot` (ext2) | 487 MiB, sectors 2048-999423 | `fdisk -l /dev/mmcblk1p61` |
| `p61` inner `p2` | `pmOS_root` (ext4, ~2.2 G free) | 5576 MiB, sectors 999424-12420180 | same |
| `p62` | `vendor` - firmware loader mount, read-only | (size TODO from probe) | `PROGRESS.md:5274` |
| `p64` | `userdata` - Android `/data` (ext4, label `waydroid-data`) | ~48 GiB (49.2 GB), 1 % used | `PROGRESS.md:2996-3001`, `TECHNICAL.md:82` |
| `cache` | unused by cheip-os | 256 MiB | cheip-os skill notes |

Other facts that constrain the design:

- **No `KIRI_*` partition label exists** on this phone; the layout is Android single-slot
  (non-A/B), 64+ small partitions, no unallocated gap.
- **The eMMC device name differs from the bootloader's:** the bootloader cmdline says
  `mmcblk0p61`, the mainline kernel exposes the eMMC as **`mmcblk1p61`**. Anything passed
  on the kernel cmdline as `/dev/mmcblk0p61` is wrong on the running system.
- The phone has **no UEFI/GRUB** (ABL -> lk2nd -> Android-format `boot.img`), so Kiri's
  `BIOS_BOOT` + `kiri/slot-a|b` FAT32 bundle boot model is not used here: the slot the
  phone boots is the `boot.img` itself, selected by `fastboot boot` / `p58`.

### Not captured this run

The probe for the **full 64-partition table** (`sgdisk -p /dev/mmcblk1`) did not run:
at 22:30-22:55 UTC the PC hop answered but the phone was not attached
(`ip -br -4 addr` on 100.86.22.114 shows no `172.16.42.x` gadget NIC, `adb devices`
empty). `tools/partition-probe.sh` is committed here; run it when the phone is plugged
in and paste the table into section 6:

```sh
sh tools/partition-probe.sh            # root-free, reads only /proc and /sys
sgdisk -p /dev/mmcblk1                 # optional, needs root, gives LBAs
```

The script was dry-run offline against a synthetic sysfs built from the measured values
above and prints:

```
NAME         PARTNAME            SECTORS          BYTES        MiB
mmcblk0p56   modem                393216      201326592      192.0
mmcblk0p58   boot                 131072       67108864       64.0
mmcblk0p61   system             12420214     6359149568     6064.6
mmcblk0p64   userdata          100663240    51539578880    49152.0
mmcblk0     122054240 sectors       58.20 GiB
```

## 2. Why editing the phone's GPT is rejected

The card lists "relabel/allocate a spare partition" as an option. It is ruled out:

1. **There is no spare space.** The last usable LBA sits inside `p64`'s extent -
   `userdata` runs to the end of the disk, and the **backup GPT header is the last LBA**.
   Adding or resizing a partition rewrites that header, i.e. writes a sector inside the
   `userdata` extent. The owner's hard rule ("never write the userdata partition") is
   violated by the GPT edit itself, before any partition content is touched.
2. **It needs a partition-table flash.** ABL only accepts the stock GPT / signed images;
   a changed partition table is a `fastboot flash` operation, outside this project's
   "fastboot boot only" rule.
3. **Kiri matches labels exactly** (`KIRI_BOOT`, `ROOT_A|KIRI_ROOT_A`, `ROOT_B|KIRI_ROOT_B`,
   `KIRI_STATE`, `hw.rs:16-24`, `hw.rs:103-125`), and relabelling an existing wayne
   partition means destroying whatever cheip-os keeps in it anyway - no cheaper than
   reusing `p61`.
4. The 3-partition cloud layout (`BIOS_BOOT` + `KIRI_BOOT` + `KIRI_STATE`) does not apply:
   `BIOS_BOOT` is x86 Legacy-BIOS/GRUB, and wayne has neither BIOS nor UEFI.

## 3. Recommended option - cmdline paths + nested GPT in `p61`

The phone GPT stays exactly as it is. Kiri gets its own labelled GPT **inside `p61`
(`system`, 6064.6 MiB)** - the pattern cheip-os already uses on this phone: `p61` carries a
nested GPT (`pmOS_boot` 487 MiB + `pmOS_root` 5576 MiB) that the initramfs reaches with
`losetup --show -Pf /dev/mmcblk1p61`. Kiri does the same, with its own four labels.

### Staging

| Stage | Disk writes | What runs | Needs |
|---|---|---|---|
| **S0 - RAM boot (M4)** | none | `fastboot boot` a boot.img whose `/init` is `kiri-initd`. `ensure_pivotable_root()` (`pid1.rs:389`) already supports initramfs-as-root. | The cmdline override so the 6 s `wait_for_disks()` poll and the label scan can be skipped (`pid1.rs:121-147`). Without `KIRI_STATE`, `mount_state_disk` returns `(false, false)` and boot continues (`pid1.rs:341-383`, `pid1.rs:463`) - non-fatal. |
| **S1 - persistent Kiri on the phone** | `p61` only, by `dd` from the cheip-os install path (`fastboot flash system` or the recovery zip's stream, never `p64`) | `p61` holds the Kiri 4-partition nested GPT; boot is still `p58` / `fastboot boot`. | `kiri-initd` learns to `LOOP_CONFIGURE(LO_FLAGS_PARTSCAN)` the container before label discovery (section 5). |
| **S2 - A/B updates** | `p61` inner `ROOT_B`/`KIRI_BOOT` | `ab.rs` `resolve_slot_device()` (`ab.rs:243`) now finds `ROOT_A`/`ROOT_B` inside the loop GPT, so the existing trial-boot/rollback path works unchanged. | nothing extra |

Trade-off is the one cheip-os already accepted: writing `p61` replaces the cheip-os
rootfs (`/home` lives inside it), it is recoverable by re-flashing `system` from the
cheip-os image or the stock ROM, and `p64` is never opened.

### Partition table to write inside `p61` (verified arithmetic)

`p61` = 12,420,214 sectors. Nested GPT: primary header LBA 1, entries LBA 2-33, first
usable LBA 34; **start aligned at 1 MiB (LBA 2048)**; last usable = 12,420,180; end
aligned down to a 2048 boundary.

| # | Label | FS | Start LBA | End LBA | Sectors | Size |
|---|---|---|---|---|---|---|
| 1 | `KIRI_BOOT` | FAT32 (`mkfs.vfat -F 32 -n KIRI_BOOT`) | 2048 | 264191 | 262144 | 128.0 MiB |
| 2 | `ROOT_A` | ext4 or erofs (`ROOT_A`) | 264192 | 2361343 | 2097152 | 1024.0 MiB |
| 3 | `ROOT_B` | ext4 or erofs (`ROOT_B`) | 2361344 | 4458495 | 2097152 | 1024.0 MiB |
| 4 | `KIRI_STATE` | ext4 (`-L KIRI_STATE`), mounted `/var/lib/kiri` | 4458496 | 12419071 | 7960576 | 3887.0 MiB |

Sizing rationale: Kiri's own `ab-disk`/ThinkPad defaults are `KIRI_BOOT` 32 MiB,
`ROOT_A`/`ROOT_B` 64 MiB, `KIRI_STATE` remainder (`kiri-imgbuild/src/cmd/thinkpad_usb.rs:97-98`,
`secure_iso.rs:38`). On wayne a slot must hold a real aarch64 userspace and a k3s-carrying
initramfs may be `BUNDLE_MAX_FILE_BYTES` = 1 GiB class (`ab.rs:440-442`), so the plan
uses 1024 MiB slots; kernel+initramfs for both slots fits in 128 MiB FAT32 (each
`boot.img` is ~24 MB: 24,076,288 B measured). `KIRI_STATE` keeps the rest (3.8 GiB) for
the OCI store and k3s data.

Smaller alternative if state matters more than slot size: `KIRI_BOOT` 64 / `ROOT_A` 512 /
`ROOT_B` 512 / `KIRI_STATE` 4975 MiB. Both fit; pick one and keep it in the image builder.

Optional cheap stopgap for a first persistent smoke test without rewriting `p61`:
`cache` (256 MiB, unused by cheip-os) could hold a minimal `KIRI_STATE`. It is small,
and whether cheip-os leaves it unmounted should be confirmed in `/proc/mounts` first.
Not recommended as the real home.

## 4. What Kiri must NOT be given on wayne

- `kiri.install=/dev/mmcblk1` (or any `/dev/mmcblk*`) - the installer targets a whole disk
  and would wipe the phone's partition table, `p64` included. Only ever
  `kiri.install=/dev/loop0` (the `p61` container) if ever at all.
- `kiri.encrypt_state=1` / TPM 2.0 sealing - wayne exposes no `/dev/tpmrm0`
  (`luks.rs:121`), so an encrypted state would need `kiri.state_keyfile=` on `p58` or
  stay plain ext4 for now.
- PID 1 also needs `/etc/kiri/node.toml` inside the initramfs (see this repo's README: unreadable while PID 1 -> `exit(1)`, a kernel panic). Layout-independent, but S0 does not boot without it.
- `kiri.slot=b` on the phone cmdline: `ab.rs:445` strips `kiri.slot=` from persisted
  cmdlines; on wayne the slot comes from whichever `boot.img` was booted.

## 5. What must change in `kiri-initd` for the cmdline route

`fleet::parse_cmdline_params()` (`fleet.rs:119-129`) already returns every `kiri.*=...`
token as a `BTreeMap` keyed **with** the `kiri.` prefix (`"kiri.k8s"` etc.), so no parser
change is needed. The work is an override layer on discovery:

**New cmdline keys (all optional):**

| Key | Value | Meaning |
|---|---|---|
| `kiri.disk=` | `/dev/mmcblk1p61` or `partlabel:system` | container partition to `losetup -P` before discovery |
| `kiri.boot=` | `/dev/loop0p1` or `partlabel:KIRI_BOOT` | overrides `boot_part` (`/boot/kiri`) |
| `kiri.state=` | `/dev/loop0p4` or `partlabel:KIRI_STATE` | overrides `state_part` (`/var/lib/kiri`) |
| `kiri.root_a=` / `kiri.root_b=` | `/dev/loop0p2`, `/dev/loop0p3` | overrides A/B root slots |
| `kiri.disk_wait_ms=0` | integer | skip the `wait_for_disks()` 6 s poll (S0) |

Prefer the `partlabel:<NAME>` form for anything on the eMMC: it is resolved through
`/sys/class/block/*/uevent` `PARTNAME=` (`hw.rs:202-216`), so it survives the
bootloader-`mmcblk0` vs kernel-`mmcblk1` renumbering that already bit this port.

**Code changes (file:line against libracoder/kiri-linux @ current tree):**

1. `hw.rs` - add `pub fn apply_cmdline_overrides(disks: &mut DiscoveredDisks, params: &BTreeMap<String,String>, exists: impl Fn(&str)->bool)`:
   for each of `kiri.boot=`, `kiri.state=`, `kiri.root_a=`, `kiri.root_b=` resolve
   `partlabel:X` -> `/dev/<devname>` by scanning `scan_partition_uevents()` (`hw.rs:202`),
   or accept a `/dev/...` path only if `exists(path)`; log every accepted override
   (`pid1: cmdline override KIRI_STATE -> /dev/loop0p4`). Reject anything that is a
   whole disk (`Path` has no partition suffix) - this is the write guard for
   `ab.rs`'s raw slot writes.
2. `hw.rs` - add `pub fn attach_container_disk(dev: &str) -> Option<String>`: open
   `/dev/loop-control`, `LOOP_CTL_GET_FREE`, open the container, `LOOP_CONFIGURE` (or
   `LOOP_SET_FD` + `LOOP_SET_STATUS64`) with `LO_FLAGS_PARTSCAN | LO_FLAGS_AUTOCLEAR`,
   sleep-wait until `/sys/class/block/loopNp4` (or `PARTNAME=KIRI_STATE` in uevent)
   appears, return `/dev/loopN`. kiri-initd is a static musl binary with no udev, so
   this has to be an ioctl, not a `losetup` shell-out.
3. `pid1.rs` - `wait_for_disks()` (`pid1.rs:121`) becomes `wait_for_disks(params: &BTreeMap<String,String>)`:
   - earlier in `bootstrap_early()` (`pid1.rs:410-422`) after module load:
     if `kiri.disk=` is set, call `attach_container_disk()` and log;
   - short-circuit the poll when `kiri.state=` is present, and honour
     `kiri.disk_wait_ms=0`;
   - after `hw::discover_gpt_partitions()`, call `apply_cmdline_overrides(...)` on every
     iteration result before returning it.
4. `pid1.rs` - `mount_state_disk()` (`pid1.rs:341`) already takes `params`; no signature
   change, it just receives the overridden `disks`.
5. `ab.rs` - `resolve_slot_device(slot)` (`ab.rs:243`) is the only other caller of
   `discover_gpt_partitions()`. It must apply the same overrides (read `/proc/cmdline`
   and call the helper) so a slot write targets the overridden `ROOT_A`/`ROOT_B`; its
   fail-closed behaviour for missing labels (`ab.rs:243-266`) then stays intact and the
   3-partition cloud layout still refuses raw writes.
6. `ab.rs` - add the new `kiri.*` keys to `STALE_CMDLINE_PREFIXES` (`ab.rs:445-452`) if
   they should not be persisted into generated GRUB entries (wayne has no GRUB, but a
   `kiri.disk=` left in a persisted cmdline would point at the wrong device if the
   image ever moves).
7. Unit tests, in the existing style (`hw.rs:895-1135`): `partlabel:` resolution against
   fake uevent text, override precedence over GPT labels, rejection of a whole-disk value,
   and `kiri.disk_wait_ms=0` skipping the poll.

Estimated diff: ~120 lines of production code + ~80 lines of tests, one new libc ioctl
wrapper, no new dependencies.

## 6. Verification checklist (when the phone is next attached)

1. Read-only: `sh tools/partition-probe.sh`, compare `p64` start/size with the table above,
   fill the TODO rows, record `sgdisk -p /dev/mmcblk1` output in this file.
2. Before any `p61` write: `dd if=/dev/mmcblk1p64 bs=512 count=1 | md5sum` and
   `dd if=/dev/mmcblk1p64 bs=512 skip=$((<p64 sectors>-1)) count=1 | md5sum` (first and last
   sector of userdata), to be re-checked unchanged afterwards.
3. Write `p61` only (nested GPT image), read back `head -c <size> | md5sum`, compare to
   the local image before rebooting.
4. Boot with `fastboot boot <boot.img>` (RAM boot first - `fastboot boot` writes nothing).
5. In the boot log confirm: `pid1: mounted boot partition /dev/loop0p1 (vfat, rw) at
   /boot/kiri`, `pid1: mounted GPT state partition /dev/loop0p4 at /var/lib/kiri`,
   and the cmdline override lines.

## 7. Sources

- `libracoder/kiri-linux` (Apache-2.0), sparse clone at `crates/kiri-initd/src/`:
  `hw.rs:16-24,45-56,103-125,178-236`, `pid1.rs:119-147,175-201,341-383,385-422`,
  `ab.rs:243-266,431-452`, `fleet.rs:119-129`, `luks.rs:119-128,200-217`;
  `crates/kiri-imgbuild/src/cmd/thinkpad_usb.rs:97-99,239-263`, `secure_iso.rs:38`.
- cheip-os `devices/xiaomi-wayne/`: `TECHNICAL.md:75-103`, `PROGRESS.md:455,1200,1207,2996-3001,5274`,
  `research/BOOT-ROOT-UUID-MISMATCH.md:31-60`, `PARITY-MATRIX.md:108`.
- Live probe attempt 2026-12-31 22:30-22:55 UTC: PC hop `100.86.22.114:22` reachable,
  `172.16.42.1` ping 100 % loss, no `172.16.42.x` NIC on the PC, `adb devices` empty -
  phone not attached, no read-only on-device numbers this run.

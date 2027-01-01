# Kiri Linux on wayne (Xiaomi Mi 6X)

Bringing [Kiri Linux](https://github.com/libracoder/kiri-linux) (Apache-2.0) userspace up on the
Xiaomi Mi 6X (`wayne`, SDM660) on top of the mainline kernel and boot chain we already run.

## Status

Staged. No code yet - milestone 0 is the first card on the board.

## What already exists on wayne (verified in the cheip-os tree)

- Kernel: `7.2.15-sdm660` (`linux-xiaomi-wayne` = postmarketOS sdm660 kernel + 18 patches in
  `devices/xiaomi-wayne/kernel/` + `config-additions`), built in CI.
- Boot chain: ABL -> lk2nd -> Android-format `boot.img` (`deviceinfo_generate_bootimg="true"`,
  `deviceinfo_append_dtb="true"`, flashed to `boot`). No UEFI, no GRUB, no Limine.
- Kernel bits measured on the phone (serial 884402d, 7.2.15-sdm660 #3): `CONFIG_ANDROID_BINDER_IPC=y`,
  `CONFIG_PSI=y`, `CONFIG_MEMCG=y`, `CONFIG_CGROUP_BPF=y`; Waydroid runs on cgroup v2 + namespaces.
- Known non-starter: KVM. It needs EL2 and QHEE holds EL2 on SDM660, so `kiri-vmm` cannot work here.
- BPF CO-RE is off on purpose (`CONFIG_DEBUG_INFO_BTF` is unset in our tree).

## What Kiri's PID 1 expects (read from kiri-initd source)

`crates/kiri-initd/src/pid1.rs` `bootstrap_early()` runs only when PID 1. It mounts
proc/sys/devtmpfs/tmpfs/cgroup2/devpts, loads `/lib/modules` if present, reads `/proc/cmdline`, then
discovers disks by **GPT partition label**: `KIRI_BOOT` (FAT32, slot-a/slot-b bundles), `KIRI_STATE`
(ext4, `/var/lib/kiri`), and optional `ROOT_A`/`KIRI_ROOT_A`, `ROOT_B`/`KIRI_ROOT_B`.
`ensure_pivotable_root()` handles being started from a Linux initramfs, so initramfs-as-root is a
supported path.
If `/etc/kiri/node.toml` is unreadable while PID 1 it logs and calls `exit(1)` - which is a kernel
panic. A config file has to be inside the image.

## Disk layout (M3)

Decision: the phone's GPT is left untouched; see [docs/PARTITION-PLAN.md](docs/PARTITION-PLAN.md)
for the nested-GPT-in-`p61` layout, the real measured wayne sizes, and the `kiri.*` cmdline
keys `kiri-initd` needs.

## Milestones

| Card | What | Who |
|---|---|---|
| M0 | build `kiri-initd` static aarch64-musl in CI | dbg-build |
| M1 | wayne initramfs + `boot.img` with `kiri-initd` as `/init` | dbg-build |
| M2 | kernel config audit (cgroup2, nftables, WireGuard, overlayfs, seccomp) | dbg-kernel |
| M3 | map Kiri's A/B disk layout onto wayne's GPT | default |
| M4 | RAM-boot via `fastboot boot` and collect logs | default |

Board: `kiri-wayne` in the Hermes Kanban (`hermes kanban --board kiri-wayne ls`).

## Rules for this project

- `fastboot boot` only. No `fastboot flash` without the owner saying so.
- The **userdata partition is never written**.
- Only the cheip-os phone (serial 884402d); the ImmortalWrt phone is off-limits.
- Builds in GitHub Actions, not on the dev box.

## M0: kiri-initd static aarch64-musl CI

Pipeline: `.github/workflows/kiri-musl-build.yml` (builds libracoder/kiri-linux@main).

- Source: `crates/kiri-initd` (PID 1) + `crates/kiri-node-ctl` (PKI / node.toml generator)
- Target: `aarch64-unknown-linux-musl`, fully static (`file(1)`: statically linked, no interpreter)
- Toolchain: rust stable + `aarch64-unknown-linux-musl` target; zig cc 0.17.0 as `aarch64-linux-musl` cross compiler/linker for ring C bits (musl.cc unreachable from CI runners)
- Artifacts: GitHub Release `kiri-musl-<date>-<run_id>` with `kiri-initd-aarch64-musl`, `kiri-node-aarch64-musl`, `kirictl-aarch64-musl`, `SHA256SUMS`, `sizes.txt`
- Status: done - first successful CI run 2026-12-31 (run 53057339371)
- Release: https://github.com/DevHamid/kiri-wayne/releases/tag/kiri-musl-20261231-53057339371
  Artifacts: kiri-initd-aarch64-musl (5360424 B, sha256 9543d20b2048fa7f3bb4003147f5b8e131209e7ad1cad32866ed0dc1e9a88e5b), kiri-node-aarch64-musl (3677896 B, sha256 62eded31726f31c63525136b51c732e8e6a44e2fb03ce3059cdff2c10d3c6a5c), kirictl-aarch64-musl (3677896 B, sha256 982ed01677e826b67c2b5e8a8c2bbcf83ce030d74cf7f94287494072fb12acb2), plus SHA256SUMS and sizes.txt
- file(1): ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, stripped - no interpreter - for all three binaries

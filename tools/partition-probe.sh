#!/bin/sh
# partition-probe.sh - read-only wayne (Xiaomi Mi 6X) partition inventory.
#
# Reads ONLY /proc and /sys (plus optional /dev/by-name listings). No root, no
# writes, no ioctls: safe to run on a live phone. Run it through the two-hop
# access path (see cheip-os AGENTS.md) and paste the output into
# docs/PARTITION-PLAN.md, replacing the "measured so far" rows that are marked
# TODO in that document.
#
# Usage:  sh tools/partition-probe.sh [SYSROOT]
#   SYSROOT defaults to /sys; pass another directory only to dry-run the script
#   offline against a synthetic sysfs.
#
# Optional root-only extras (not run here, because they need root):
#   sgdisk -p /dev/mmcblk1          # prints the whole GPT with LBAs
#   sgdisk -i <N> /dev/mmcblk1      # one partition's name, type, GUID
set -u

SYS=${1:-/sys}
BLK="$SYS/class/block"

echo "== identity"
echo "kernel : $(uname -r 2>/dev/null || echo '?')"
echo "build  : $(uname -v 2>/dev/null || echo '?')"
echo "cmdline: $(cat /proc/cmdline 2>/dev/null || echo '(unreadable)')"

echo
echo "== eMMC partitions (sector = 512 B; sizes read from sysfs)"
printf "%-12s %-14s %12s %14s %10s\n" "NAME" "PARTNAME" "SECTORS" "BYTES" "MiB"
for d in "$BLK"/mmcblk*p[0-9]*; do
	[ -d "$d" ] || continue
	name=${d##*/}
	part=$(sed -n 's/^PARTNAME=//p' "$d/uevent" 2>/dev/null | tr -d '\r')
	[ -n "$part" ] || part="-"
	sz=$(cat "$d/size" 2>/dev/null || echo 0)
	printf '%s %s %s %s\n' "${name##*p}" "$name" "$part" "$sz"
done | sort -n -k1,1 | while read -r num name part sz; do
	awk -v n="$name" -v p="$part" -v s="$sz" 'BEGIN {
		printf "%-12s %-14s %12d %14d %10.1f\n", n, p, s, s * 512, s * 512 / 1048576
	}'
done

echo
echo "== whole disks"
for d in "$BLK"/mmcblk[0-9] "$BLK"/mmcblk[0-9]boot[01]; do
	[ -d "$d" ] || continue
	name=${d##*/}
	sz=$(cat "$d/size" 2>/dev/null || echo 0)
	awk -v n="$name" -v s="$sz" 'BEGIN {
		printf "%-14s %12d sectors  %10.2f GiB\n", n, s, s * 512 / 1073741824
	}'
done

echo
echo "== by-name / by-partlabel links"
for base in /dev/block/by-name /dev/disk/by-partlabel /dev/disk/by-partuuid; do
	if [ -d "$base" ]; then
		echo "-- $base"
		ls -l "$base" 2>/dev/null | sed -n '2,80p'
	fi
done

echo
echo "== mounts touching eMMC or loop devices"
grep -E 'mmcblk|loop' /proc/mounts 2>/dev/null | head -40 || echo "(none)"

echo
echo "== nested GPT candidates (partitions holding a pmOS/Kiri image)"
# A container partition (p61 on wayne) carries its own GPT. Its superblock or
# partition array is NOT visible in sysfs, so list the container's own uevent
# and leave the inner parse to a rooted `losetup -Pf` + `lsblk -f` on the phone.
for d in "$BLK"/mmcblk*p[0-9]*; do
	[ -d "$d" ] || continue
	name=${d##*/}
	part=$(sed -n 's/^PARTNAME=//p' "$d/uevent" 2>/dev/null | tr -d '\r')
	case "$part" in
	system|vendor|boot|userdata)
		echo "$name PARTNAME=$part"
		;;
	esac
done

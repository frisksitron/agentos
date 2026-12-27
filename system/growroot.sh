#!/usr/bin/bash
# Grow the partition and filesystem behind /sysroot to fill the disk. Safe to repeat.
set -euo pipefail
src=$(findmnt -nvo SOURCE /sysroot)
fs=$(findmnt -nvo FSTYPE /sysroot)
part=$(lsblk -no PARTN "$src" | head -1 | tr -d ' ')
disk=$(lsblk -no PKNAME "$src" | head -1)
[ -n "$part" ] && [ -n "$disk" ] || { echo "agentos-growroot: not a plain partition: $src"; exit 0; }
growpart "/dev/$disk" "$part" || [ $? -eq 1 ]
unshare -m bash -c 'mount -o remount,rw /sysroot; case "$1" in xfs) xfs_growfs /sysroot;; btrfs) btrfs filesystem resize max /sysroot;; ext4) resize2fs "$2";; esac' _ "$fs" "$src"

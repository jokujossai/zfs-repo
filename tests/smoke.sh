#!/bin/bash
# Functional ZFS smoke test, run as root inside a throwaway VM (virtme-ng).
# Usage: smoke.sh <expected zfs version, e.g. 2.4.5>
set -euxo pipefail

expected="$1"
work=/tmp/zfs-smoke
pool=smoke

modprobe zfs
version="$(cat /sys/module/zfs/version)"
[[ "$version" == "$expected"-* ]] || { echo "module version $version != $expected"; exit 1; }
zfs version

mkdir -p "$work"
truncate -s 512M "$work/d1" "$work/d2"
# The VM root is read-only; keep mountpoints under /tmp.
zpool create -f -m "$work/mnt" "$pool" mirror "$work/d1" "$work/d2"
zfs create -o compression=lz4 "$pool/fs"
echo "smoketestpass" | zfs create -o encryption=on -o keyformat=passphrase "$pool/enc"

for fs in fs enc; do
  dd if=/dev/urandom of="$work/mnt/$fs/data" bs=1M count=64 status=none
done
zfs snapshot -r "$pool@snap"
(cd "$work/mnt" && sha256sum fs/data enc/data) > "$work/sums"

zpool scrub -w "$pool"
zpool export "$pool"
zpool import -d "$work" "$pool"
echo "smoketestpass" | zfs load-key "$pool/enc"
zfs mount -a
(cd "$work/mnt" && sha256sum -c "$work/sums")

zfs send "$pool/fs@snap" | zfs recv "$pool/recv"
cmp "$work/mnt/fs/data" "$work/mnt/recv/data"

zpool status -v "$pool"
zpool status -x "$pool" | grep -q "is healthy"
zpool destroy "$pool"

echo SMOKE_OK

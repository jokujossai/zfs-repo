#!/bin/bash
# Run the ZFS Test Suite inside a throwaway VM (virtme-ng), as root.
# zfs-tests.sh refuses to run as root, so it runs as the 'zts' user with
# passwordless sudo (user created in the container, sudo rule set up here).
# Usage: zts.sh <runfile, e.g. sanity> [results dir]
set -uxo pipefail

runfile="$1"
results="${2:-}"

modprobe zfs || exit 1
# ZTS layers loop devices on sparse files; loop is a module on Fedora kernels.
modprobe loop || exit 1
ls -l /dev/loop-control
# Tests add users/groups; writing /etc/shadow over virtiofs fails, so put a
# tmpfs-backed overlay on /etc.
mkdir -p /run/etc-ovl
mount -t tmpfs tmpfs /run/etc-ovl
mkdir -p /run/etc-ovl/upper /run/etc-ovl/work
mount -t overlay overlay \
  -o lowerdir=/etc,upperdir=/run/etc-ovl/upper,workdir=/run/etc-ovl/work /etc || exit 1
# virtme-ng replaces /etc/sudoers in the guest (without sudoers.d), so add
# the rule to that file directly.
echo 'zts ALL=(ALL) NOPASSWD: ALL' >> /etc/sudoers
runuser -u zts -- sudo -n id -un || {
  grep sudoers /proc/mounts
  cat /etc/sudoers
  exit 1
}
# Use the virtio disks attached with vng --disk (the root is virtiofs,
# so every block disk here is a test disk).
lsblk -d -o NAME,TYPE,SIZE,DISC-GRAN,DISC-MAX
disks="$(lsblk -dn -o NAME,TYPE | awk '$2 == "disk" && $1 !~ /^(loop|zram|zd)/ {print $1}' | xargs)"
[ "$(echo $disks | wc -w)" -ge 3 ] || { echo "expected 3 test disks, got: $disks"; exit 1; }

# Tests that cannot pass on these VM disks, dropped from a copy of the runfile:
# - zpool_trim_start_and_cancel_pos: the virtio disks take whole-metaslab
#   discards, so the rate-limited trim finishes before 'zpool trim -c' runs.
skip_tests=(zpool_trim_start_and_cancel_pos)
src="/usr/share/zfs/runfiles/$runfile.run"
[ -f "$src" ] || src="$runfile"
filtered="/var/tmp/zts-$(basename "$src" .run).run"
cp "$src" "$filtered" || exit 1
for t in "${skip_tests[@]}"; do
  sed -i -e "s/'$t', *//" -e "s/, *'$t'//" "$filtered"
  if grep -q "'$t'" "$filtered"; then
    echo "failed to drop $t from $src"
    exit 1
  fi
done

rc=0
runuser -u zts -- env DISKS="$disks" /usr/share/zfs/zfs-tests.sh -vKR -r "$filtered" || rc=$?
if [ -n "$results" ]; then
  # Log paths contain ':' which upload-artifact rejects; ship a tarball.
  tar -C /var/tmp -czf "$results/zts-results.tar.gz" test_results || true
fi
echo "ZTS_EXIT=$rc"
exit "$rc"

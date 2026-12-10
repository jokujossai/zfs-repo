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
rc=0
runuser -u zts -- /usr/share/zfs/zfs-tests.sh -vKR -s 3G -r "$runfile" || rc=$?
if [ -n "$results" ]; then
  # Log paths contain ':' which upload-artifact rejects; ship a tarball.
  tar -C /var/tmp -czf "$results/zts-results.tar.gz" test_results || true
fi
echo "ZTS_EXIT=$rc"
exit "$rc"

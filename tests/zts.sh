#!/bin/bash
# Run the ZFS Test Suite inside a throwaway VM (virtme-ng), as root.
# zfs-tests.sh refuses to run as root, so it runs as the 'zts' user with
# passwordless sudo (user created in the container, sudo rule set up here).
# Usage: zts.sh <runfile, e.g. sanity> [results dir]
set -uxo pipefail

runfile="$1"
results="${2:-}"

modprobe zfs || exit 1
# Write the sudo rule inside the VM; a rule written in the container is not
# picked up by sudo in the guest.
echo 'zts ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/zts
chmod 0440 /etc/sudoers.d/zts
runuser -u zts -- sudo -n id -un || exit 1
rc=0
runuser -u zts -- /usr/share/zfs/zfs-tests.sh -vKR -s 3G -r "$runfile" || rc=$?
if [ -n "$results" ]; then
  cp -r /var/tmp/test_results/. "$results"/ || true
fi
echo "ZTS_EXIT=$rc"
exit "$rc"

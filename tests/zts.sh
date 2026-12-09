#!/bin/bash
# Run the ZFS Test Suite inside a throwaway VM (virtme-ng), as root.
# zfs-tests.sh refuses to run as root, so it runs as the 'zts' user with
# passwordless sudo (set up in the container before booting the VM).
# Usage: zts.sh <runfile, e.g. sanity> [results dir]
set -uxo pipefail

runfile="$1"
results="${2:-}"

modprobe zfs || exit 1
rc=0
runuser -u zts -- /usr/share/zfs/zfs-tests.sh -vKR -s 3G -r "$runfile" || rc=$?
if [ -n "$results" ]; then
  cp -r /var/tmp/test_results/. "$results"/ || true
fi
echo "ZTS_EXIT=$rc"
exit "$rc"

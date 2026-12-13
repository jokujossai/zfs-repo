#!/bin/bash
# Run the ZFS Test Suite inside a throwaway VM (virtme-ng), as root.
# zfs-tests.sh refuses to run as root, so it runs as the 'zts' user with
# passwordless sudo (user created in the container, sudo rule set up here).
# Usage: zts.sh <runfile(s), e.g. sanity> [results dir] [timeout scale]
# The timeout scale multiplies the per-test timeouts of the runfile(s), for
# VMs that run under emulation (TCG) and are several times slower.
set -uxo pipefail

runfile="$1"
results="${2:-}"
timeout_scale="${3:-1}"

if [ "$timeout_scale" != 1 ]; then
  [[ "$timeout_scale" =~ ^[1-9][0-9]*$ ]] || { echo "invalid timeout scale: $timeout_scale"; exit 1; }
  # Readable by the zts user.
  install -d -m 755 /tmp/zts-runfiles
  scaled=()
  IFS=, read -ra names <<< "$runfile"
  for name in "${names[@]}"; do
    name="${name%.run}"
    src="/usr/share/zfs/runfiles/$name.run"
    [ -f "$src" ] || src="$name.run"
    [ -f "$src" ] || { echo "runfile not found: $name"; exit 1; }
    dst="/tmp/zts-runfiles/$(basename "$name").run"
    # 'timeout = N' -> 'timeout = N*scale' (0 means no timeout and stays 0).
    awk -v s="$timeout_scale" '
      /^timeout[ \t]*=[ \t]*[0-9]+[ \t]*$/ { split($0, kv, "="); printf "timeout = %d\n", kv[2] * s; next }
      { print }' "$src" > "$dst" || exit 1
    grep '^timeout' "$dst"
    scaled+=("$dst")
  done
  runfile="$(IFS=,; echo "${scaled[*]}")"
fi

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

rc=0
runuser -u zts -- env DISKS="$disks" /usr/share/zfs/zfs-tests.sh -vKR -r "$runfile" || rc=$?
if [ -n "$results" ]; then
  # Log paths contain ':' which upload-artifact rejects; ship a tarball.
  tar -C /var/tmp -czf "$results/zts-results.tar.gz" test_results || true
fi
echo "ZTS_EXIT=$rc"
exit "$rc"

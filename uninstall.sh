#!/bin/bash
# Remove the deep-sleep (S3) fix and revert to s2idle.
# Run as root (sudo ./uninstall.sh).
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Please run as root:  sudo ./uninstall.sh" >&2
    exit 1
fi

HOOK_DST="/usr/lib/systemd/system-sleep/thunderbolt-s3-fix"
TMPFILES_DST="/etc/tmpfiles.d/10-mem-sleep-deep.conf"

echo "==> Removing $HOOK_DST"
rm -f "$HOOK_DST"

echo "==> Removing $TMPFILES_DST"
rm -f "$TMPFILES_DST"

echo "==> Reverting runtime sleep state to s2idle"
if grep -qw s2idle /sys/power/mem_sleep; then
    echo s2idle > /sys/power/mem_sleep || true
fi

echo
echo "Done. Current sleep state selector:"
echo "  $(cat /sys/power/mem_sleep)"
echo "(A reboot fully restores defaults, since mem_sleep_default is set on the kernel cmdline.)"

#!/bin/bash
# Install the deep-sleep (S3) fix for 2013 Haswell MacBooks on Linux.
# Copies two drop-in files into place and activates them. Reversible with
# ./uninstall.sh. Run as root (sudo ./install.sh).
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Please run as root:  sudo ./install.sh" >&2
    exit 1
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

HOOK_SRC="$HERE/system-sleep/thunderbolt-s3-fix"
HOOK_DST="/usr/lib/systemd/system-sleep/thunderbolt-s3-fix"
TMPFILES_SRC="$HERE/tmpfiles.d/10-mem-sleep-deep.conf"
TMPFILES_DST="/etc/tmpfiles.d/10-mem-sleep-deep.conf"

echo "==> Checking that this kernel offers 'deep' (S3) sleep..."
if ! grep -qw deep /sys/power/mem_sleep; then
    echo "WARNING: /sys/power/mem_sleep does not list 'deep':" >&2
    echo "  $(cat /sys/power/mem_sleep)" >&2
    echo "  Your firmware/kernel may not support S3 on this machine. Continuing anyway." >&2
fi

echo "==> Installing sleep hook -> $HOOK_DST"
install -m 0755 "$HOOK_SRC" "$HOOK_DST"

echo "==> Installing tmpfiles drop-in -> $TMPFILES_DST"
install -m 0644 "$TMPFILES_SRC" "$TMPFILES_DST"

echo "==> Applying mem_sleep=deep now (systemd-tmpfiles --create)"
systemd-tmpfiles --create "$TMPFILES_DST"

echo
echo "Done. Current sleep state selector:"
echo "  $(cat /sys/power/mem_sleep)    (the [bracketed] entry is active; should be [deep])"
echo
echo "Test without closing the lid:"
echo "  sudo rtcwake -m mem -s 20      # suspend to S3, auto-wake in 20s"
echo "Then confirm it was a real suspend (same boot, low power) — see README."

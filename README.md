# Deep sleep (S3) fix for 2013 Haswell MacBooks on Linux

Make a 2013 MacBook Air (and similar Haswell-era Macs) **actually use real
S3 "deep" suspend-to-RAM on Linux** instead of the power-hungry `s2idle`
fallback — without the system hanging on resume.

On these machines Linux falls back to `s2idle` ("shallow" sleep), which draws
**several watts** and flattens the battery in a handful of hours. The reason it
falls back is that real S3 *hangs on resume*. This repo fixes the hang, so you
get true S3:

| Sleep mode | Idle draw (this machine) | Standby from a full ~41 Wh battery |
|---|---|---|
| `s2idle` (default fallback) | several watts | ~5–7 hours |
| `deep` / S3 (**with this fix**) | ~0.24 W | **~7 days** |

That's roughly a **25–40× improvement** in standby life — enough that you can
just close the lid overnight or for days without hibernating.

---

## Does this apply to me?

This is aimed at **Haswell (2013) Macs whose real S3 resume hangs because of the
Thunderbolt host controller.** Best-confirmed on:

- **MacBookAir6,1 / MacBookAir6,2** (2013 MacBook Air 11"/13")

It very likely helps other 2013/2014 Macs with the same "Cactus Ridge"
Thunderbolt controller (some MacBookPro11,x). It is **not** for T2 (2018+) Macs
or USB4/Thunderbolt 3 models — those have different suspend issues.

**Quick test for whether you have this exact problem:**

```bash
# 1) Does your kernel even offer S3 ("deep")?
cat /sys/power/mem_sleep          # if it lists 'deep', you can use S3

# 2) Force real S3 and try a timed wake (will hang/hard-reset if you have the bug):
echo deep | sudo tee /sys/power/mem_sleep
sudo rtcwake -m mem -s 20         # suspends; should auto-wake after 20s
```

If step 2 **hangs / never wakes / hard-resets**, and you have a Thunderbolt
port, you almost certainly have the bug this repo fixes. (Reset back with
`echo s2idle | sudo tee /sys/power/mem_sleep` or just reboot.)

---

## What the fix does

Two tiny, fully reversible drop-in files:

1. **`system-sleep/thunderbolt-s3-fix`** → installed to
   `/usr/lib/systemd/system-sleep/`
   A systemd sleep hook that **unloads the `thunderbolt` kernel module just
   before sleep** and reloads it (best-effort) on resume. This is the actual
   fix for the resume hang.

2. **`tmpfiles.d/10-mem-sleep-deep.conf`** → installed to `/etc/tmpfiles.d/`
   Writes `deep` to `/sys/power/mem_sleep` at boot, so the system uses real S3
   instead of `s2idle`. (A runtime write wins over the
   `mem_sleep_default=s2idle` that may be on your kernel cmdline, so you don't
   have to touch GRUB.)

Neither file touches firmware, GRUB, or your bootloader. Removing them (or
rebooting, for the `mem_sleep` part) fully reverts the change.

> **Heads up:** after waking, the Thunderbolt controller usually stays powered
> off until your next reboot (the reload is best-effort and often can't bring
> it back — see [Why](#why-it-works-the-diagnosis)). If you **actively use
> Thunderbolt** (docks, eGPU, TB Ethernet/display), this fix in its default
> form is **not** for you: it trades a working-after-resume TB port for deep
> sleep. If you don't use Thunderbolt, you lose nothing.

---

## Install

```bash
git clone https://github.com/<you>/macbookair-2013-linux-deep-sleep.git
cd macbookair-2013-linux-deep-sleep
sudo ./install.sh
```

The installer copies both files into place, sets permissions, and activates
`mem_sleep=deep` immediately (no reboot needed). Verify:

```bash
cat /sys/power/mem_sleep          # expect:  s2idle [deep]   (deep is active)
```

## Verify it actually works

```bash
# Timed S3 round-trip without touching the lid:
journalctl -k | tail -1           # note the time
sudo rtcwake -m mem -s 20         # suspend to S3, auto-wake in 20s

# After it wakes, confirm it was a REAL suspend (not a no-op) and the same boot:
journalctl -k | grep -i "PM: suspend entry (deep)"   # should show 'deep'
cat /proc/sys/kernel/random/boot_id                  # unchanged across the cycle
```

Then check standby draw the honest way — close the lid for ~1 hour and compare
battery energy before/after with `upower -i $(upower -e | grep BAT)`. You should
see well under 1 %/hour.

## Uninstall

```bash
sudo ./uninstall.sh
```

Removes both files and reverts the runtime sleep mode to `s2idle`. A reboot
restores all defaults regardless.

---

## Why it works (the diagnosis)

The earlier popular theory — "Apple firmware is broken, you must use s2idle" —
is **wrong** for this machine. The real story:

- The culprit is the **Thunderbolt host controller** (Cactus Ridge DSL3510,
  PCIe `07:00.0`). On real S3 it drops to **D3cold and never comes back**; the
  bound `thunderbolt` driver then hangs on resume (`timeout resetting host
  router`, `cannot enable MSI`), wedging wakeup into a hard reset.
- Proof it's the device and not the firmware: with the `thunderbolt` module
  unloaded, real `deep` S3 resumes cleanly every time (verified via `rtcwake`
  and full lid-close suspend, same `boot_id`). The kernel's `pm_test=core`
  passes, confirming firmware `_PTS`/NVS/wake paths are all fine.
- So the fix is simply: **don't have the driver bound across the sleep
  transition.** Unload it before sleep; the controller can power-gate harmlessly
  and resume no longer hangs.

### Why can't software just turn Thunderbolt back on after wake?

It can't, on this hardware — tested exhaustively. The controller's power rail is
gated by the SMC via ACPI GPIO methods (`SXIO`/`SXFP`/`SXLV`) with no
`_PS0`/`_ON` wrapper. Replaying Apple's power-on quirk (in-kernel and manually
via `acpi_call`) runs the ACPI methods but the rail line-level (`SXIL`) never
rises — it needs a cold boot. macOS only succeeds because it drives the rail
through Apple's **closed IOThunderbolt driver + SMC handshake** that isn't
exposed through ACPI.

### "But isn't this the well-known `acpi_osi`/Darwin bug?"

No — and it's worth stating because it's the first thing people try. On Apple
firmware, an `OSYS` ACPI variable selects the Thunderbolt power path: answering
`_OSI("Darwin")` selects the macOS path; *also* answering `_OSI("Windows ...")`
overwrites it with the Windows path, after which "all the Thunderbolt ACPI calls
stop doing anything and the controller gets powered down after resume"
([mjg59](https://mjg59.dreamwidth.org/29954.html)). That description matches the
symptom, **but modern kernels already handle it**: on Apple hardware the kernel
auto-sets `_OSI("Darwin")` and *disables all Windows `_OSI` vendors*, so `OSYS`
is already the macOS value. You can confirm on your own machine:

```bash
sudo journalctl -k -b | grep -iE '_OSI|darwin|disabled all'
# expect:  ACPI: DMI detected to setup _OSI("Darwin"): Apple hardware
#          ACPI: Disabled all _OSI OS vendors
```

So no `acpi_osi=` tweak changes anything here — we already run the exact ACPI
path macOS uses, and S3 *still* needs the driver unloaded. The D3cold→D0 failure
is a genuine hardware/firmware quirk of this unit (its 2023 BIOS is the final
Apple release for the model, so no firmware fix is coming).

---

## Notes & caveats

- **Thunderbolt users:** see the heads-up above; this default config leaves TB
  off after the first resume until reboot.
- **Hibernate (S4)** is a separate matter and is *not* addressed here — on this
  machine hibernate *resume* has its own unrelated failure (`PM: Image not
  found`). This repo is about S3 only.
- Tested on Ubuntu (kernel 7.0.x) on a MacBookAir6,1. Other distros/kernels that
  use systemd sleep hooks and `/sys/power/mem_sleep` should work the same way.
- Cosmetic, harmless log noise you can ignore: a post-resume `thunderbolt`
  reload that fails with `-22`/D3cold, and i915 `assert_plane`/`hsw_crtc_disable`
  warnings on successful resumes.

## License

MIT — see [LICENSE](LICENSE).

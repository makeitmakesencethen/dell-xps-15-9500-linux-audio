# Dell XPS 15 9500 – Full 4-Speaker Audio Fix on Linux

Makes all four speakers (2 tweeters + 2 woofers) work on the XPS 15 9500
(Realtek ALC289, subsystem `1028:097d`) with a balanced volume control —
**without building a kernel module.**

- **Machine:** Dell XPS 15 9500 (same board family as the Precision 5550)
- **Codec:** ALC289 · **Subsystem ID:** `0x1028097d`
- **Tested on:** Fedora 43, kernel 6.18.13

## The problem

The XPS 15 9500 has four speakers, but the woofers (bass, node `0x17`) are
silent on Linux. Two things are wrong on this unit:

1. The codec's pin default for node `0x17` is `0x411111f0` (N/A) instead of
   `0x90170130` (internal speaker).
2. Node `0x17` has no usable hardware volume of its own, so when both pairs
   are active the bass dominates at low volume.

## Quick install

```bash
curl -fsSL https://raw.githubusercontent.com/makeitmakesencethen/dell-xps-15-9500-linux-audio/main/install.sh | bash
```

This installs, with sudo prompts:

1. A **codec firmware patch** (`/lib/firmware/alc289-xps15.fw` +
   `/etc/modprobe.d/alc289-xps15.conf`) that enables node `0x17` at the
   codec level (pin config + pin-control/verb writes).
2. A **balanced volume sink** (`PCM_Master`, loaded via
   `module-remap-sink` and re-created at every login by an autostart entry)
   that controls all four speakers digitally and proportionally.
3. Regenerates the initramfs (dracut) so the firmware patch is available
   from early boot.

**Reboot after installing**, then verify:

```bash
sudo dmesg | grep -iE "alc289|097d|patch"
# expect:
#   snd_hda_intel: Applying patch firmware 'alc289-xps15.fw'
#   snd_hda_codec_alc269: ALC289: picked fixup for PCI SSID 1028:097d
#   snd_hda_codec_alc269: autoconfig for ALC289: line_outs=2 (0x14/0x17/0x0/0x0/0x0) type:speaker

speaker-test -c 2 -t wav    # you should hear bass now
```

## Why no kernel rebuild?

Stock kernels ≥ 6.18 already ship a quirk for `1028:097d`
(`ALC289_FIXUP_DUAL_SPK` → `alc285_fixup_speaker2_to_dac1`, chained to
`ALC289_FIXUP_DELL_SPK2`, which sets node `0x17` to `0x90170130`).
The remaining delta on this machine is the node-`0x17` pin-control/verb
state, which the firmware patch handles — no module compile, no Secure Boot
signing, and the fix survives kernel updates.

> ⚠️ If you are on a kernel older than 6.18, or your unit still has silent
> woofers after this install, see
> [docs/kernel-module-build.md](docs/kernel-module-build.md) for the legacy
> module-build route and an A/B test that tells you whether you actually
> need it.

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/makeitmakesencethen/dell-xps-15-9500-linux-audio/main/uninstall.sh | bash
```

Removes the firmware patch, modprobe option, volume sink and autostart
entry, and restores the stock kernel module if the legacy build was used.

## Notes

- Requires PipeWire (default on Fedora GNOME).
- The volume sink is created a few seconds after login; the helper resolves
  the current default sink at runtime, so it survives sink-name changes.
- Tested on Fedora 43 / kernel 6.18.13. Other distros: same files, adjust
  the initramfs regeneration to your tool (mkinitcpio, initramfs-tools).

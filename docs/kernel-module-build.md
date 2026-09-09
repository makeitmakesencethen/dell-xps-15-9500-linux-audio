# Legacy route: building a patched `snd-hda-codec-alc269` module

**Read this first — you probably do not need it.**

Mainline kernels ≥ 6.18 already map this laptop's subsystem ID
(`0x1028:0x097d`) to `ALC289_FIXUP_DUAL_SPK`, whose chain is:

```c
[ALC289_FIXUP_DUAL_SPK] = {
        .type = HDA_FIXUP_FUNC,
        .v.func = alc285_fixup_speaker2_to_dac1,   /* node 0x17 -> DAC1 (0x02) */
        .chained = true,
        .chain_id = ALC289_FIXUP_DELL_SPK2          /* 0x17 pincfg -> 0x90170130 */
},
```

That is functionally identical to the custom `ALC289_FIXUP_XPS15_9500`
used in earlier versions of this repo. If you are on a stock kernel ≥ 6.18,
the quirk is already applied — you can see it in dmesg:

```
snd_hda_codec_alc269: ALC289: picked fixup for PCI SSID 1028:097d
```

So before building anything, run the A/B test below.

## A/B test: does the firmware patch alone fix it?

Goal: stock kernel module + firmware patch from `install.sh` (no rebuild).

1. If you previously replaced the module, restore the stock one:

   ```bash
   MODROOT=/lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek
   sudo mv "$MODROOT/snd-hda-codec-alc269.ko.xz.bak" "$MODROOT/snd-hda-codec-alc269.ko.xz"
   sudo rm -f "$MODROOT/snd-hda-codec-alc269.ko"
   sudo depmod -a
   ```

2. Make sure the firmware patch is installed (run `install.sh` from the
   repo root, or place the files by hand per the main README).
3. Reboot, then check:

   ```bash
   sudo dmesg | grep -iE "alc289|097d|patch"
   speaker-test -c 2 -t wav
   ```

If the woofers now work (dmesg shows `line_outs=2 (0x14/0x17/...)` and you
hear bass), you are done — no module build needed, and the fix survives
kernel updates.

If the woofers are *still* silent on the stock module, only then continue
below. Also report that result upstream — it means the stock fixup chain is
not engaging on your unit and the kernel needs a real fix.

## Building the patched module (only for the case above / kernels < 6.18)

This adds a quirk entry for subsystem ID `0x1028:0x097d` to the
`snd-hda-codec-alc269` module. Requires kernel source matching your running
kernel and a toolchain — this is why the firmware-patch route is preferred.

> **Secure Boot:** Fedora ships with Secure Boot enabled and only loads
> signed modules. An unsigned self-built module will be refused. Either
> disable Secure Boot in the firmware, or sign the module with a key you
> enroll via `mokutil` (`mokutil --import` + `pesign`/`sbsign`).
>
> **Kernel updates:** the module below lives in
> `/lib/modules/$(uname -r)/...` and **silently disappears on the next
> `dnf update`**. You will need to rebuild for every new kernel, or wrap
> it in DKMS.

### 1. Install dependencies

```bash
sudo dnf install kernel-devel kernel-headers gcc make koji rpm-build kernel-rpm-macros alsa-tools
```

### 2. Download the kernel source matching your running kernel

```bash
cd ~
koji download-build --arch=src kernel-$(uname -r | sed 's/\.fc.*/.fc43/')
rpm -ivh kernel-*.src.rpm
curl -4 -O "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.tar.xz"
```

(Adjust the version to your kernel. The source files below come from the
mainline tarball; the 6.18 layout is used.)

### 3. Extract the codec sources

```bash
mkdir -p ~/build-alc269
tar -xvf linux-6.18.tar.xz linux-6.18/sound/hda/codecs/realtek/alc269.c
tar -xvf linux-6.18.tar.xz linux-6.18/sound/hda/codecs/realtek/realtek.h
tar -xvf linux-6.18.tar.xz linux-6.18/sound/hda/codecs/generic.h
tar -xvf linux-6.18.tar.xz linux-6.18/sound/hda/codecs/helpers/
tar -xvf linux-6.18.tar.xz linux-6.18/sound/hda/codecs/side-codecs/

cp linux-6.18/sound/hda/codecs/realtek/alc269.c ~/build-alc269/
cp linux-6.18/sound/hda/codecs/realtek/realtek.h ~/build-alc269/
cp linux-6.18/sound/hda/codecs/generic.h ~/build-alc269/
cp -r linux-6.18/sound/hda/codecs/helpers ~/build-alc269/
cp -r linux-6.18/sound/hda/codecs/side-codecs ~/build-alc269/
cp -r linux-6.18/sound/hda/common ~/build-alc269/
```

### 4. Add the quirk

Add an enum entry after `ALC289_FIXUP_DUAL_SPK`:

```bash
sed -i 's/\tALC289_FIXUP_RTK_AMP_DUAL_SPK,/\tALC289_FIXUP_XPS15_9500,\n\tALC289_FIXUP_RTK_AMP_DUAL_SPK,/' ~/build-alc269/alc269.c
```

Add the fixup implementation before the `ALC289_FIXUP_RTK_AMP_DUAL_SPK` block:

```bash
sed -i 's/\t\[ALC289_FIXUP_RTK_AMP_DUAL_SPK\] = {/\t[ALC289_FIXUP_XPS15_9500] = {\n\t\t.type = HDA_FIXUP_FUNC,\n\t\t.v.func = alc285_fixup_speaker2_to_dac1,\n\t\t.chained = true,\n\t\t.chain_id = ALC289_FIXUP_DELL_SPK2\n\t},\n\t[ALC289_FIXUP_RTK_AMP_DUAL_SPK] = {/' ~/build-alc269/alc269.c
```

Point the existing subsystem entry at the new fixup:

```bash
sed -i 's/SND_PCI_QUIRK(0x1028, 0x097d, "Dell Precision", ALC289_FIXUP_DUAL_SPK)/SND_PCI_QUIRK(0x1028, 0x097d, "Dell XPS 15 9500", ALC289_FIXUP_XPS15_9500)/' ~/build-alc269/alc269.c
```

Verify:

```bash
grep -n "097d\|XPS15_9500" ~/build-alc269/alc269.c
```

### 5. Makefile

```bash
cat > ~/build-alc269/Makefile << 'EOF'
obj-m := snd-hda-codec-alc269.o
snd-hda-codec-alc269-y := alc269.o
ccflags-y := -I$(src)/common -I$(src)

all:
	make -C /usr/src/kernels/$(shell uname -r) M=$(PWD) modules

clean:
	make -C /usr/src/kernels/$(shell uname -r) M=$(PWD) clean
EOF
```

### 6. Build and install

```bash
cd ~/build-alc269
make clean && make

# Backup the original module
sudo cp /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz.bak

# Remove the compressed original (the kernel loads a plain .ko over .xz)
sudo rm /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz

# Install the patched module
sudo cp ~/build-alc269/snd-hda-codec-alc269.ko \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/

sudo depmod -a
sudo dracut --force
systemctl reboot -i
```

### Rollback / recovery

Restore the original module:

```bash
sudo cp /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz.bak \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz
sudo rm /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko
sudo depmod -a && sudo dracut --force && systemctl reboot -i
```

(The `uninstall.sh` script in the repo root does this automatically when it
finds the `.ko.xz.bak` backup.)

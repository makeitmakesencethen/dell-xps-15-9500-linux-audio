# Dell XPS 15 9500 – Full 4-Speaker Audio Fix on Linux (Fedora 43)

> **First known working solution for all 4 speakers + balanced volume control on the XPS 15 9500.**

## The Problem

The Dell XPS 15 9500 has four speakers (2 tweeters + 2 woofers), but Linux only recognizes stereo output. The woofers (bass speakers) are completely silent. This is because:

1. The kernel is missing a quirk entry for subsystem ID `0x1028097d` (XPS 15 9500)
2. Node `0x17` (woofers) has the wrong pin default value (`0x411111f0` = N/A) instead of `0x90170130` (internal speaker)

Similar machines (9510, 9520, 9530) have been fixed in the mainline kernel, but the 9500 was missed.

---

## System Info

- **Machine:** Dell XPS 15 9500
- **Subsystem ID:** `0x1028097d`
- **Codec:** ALC289 (Realtek)
- **OS:** Fedora 43
- **Kernel:** 6.18.13-200.fc43.x86_64

---

## Part 1 – Build a Patched Kernel Module

This adds the missing quirk for the XPS 15 9500 to the `snd-hda-codec-alc269` kernel module.

### 1.1 Install dependencies

```bash
sudo dnf install kernel-devel kernel-headers gcc make git koji rpm-build kernel-rpm-macros alsa-tools
```

### 1.2 Download kernel source

```bash
cd ~
koji download-build --arch=src kernel-$(uname -r | sed 's/\.fc.*/\.fc43/')
rpm -ivh kernel-*.src.rpm
curl -4 -O "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.18.tar.xz"
```

### 1.3 Extract source files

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

### 1.4 Add the XPS 15 9500 quirk

Add a new enum entry after `ALC289_FIXUP_DUAL_SPK`:

```bash
sed -i 's/\tALC289_FIXUP_RTK_AMP_DUAL_SPK,/\tALC289_FIXUP_XPS15_9500,\n\tALC289_FIXUP_RTK_AMP_DUAL_SPK,/' ~/build-alc269/alc269.c
```

Add the fixup implementation after the `ALC289_FIXUP_DUAL_SPK` block:

```bash
sed -i 's/\t\[ALC289_FIXUP_RTK_AMP_DUAL_SPK\] = {/\t[ALC289_FIXUP_XPS15_9500] = {\n\t\t.type = HDA_FIXUP_FUNC,\n\t\t.v.func = alc285_fixup_speaker2_to_dac1,\n\t\t.chained = true,\n\t\t.chain_id = ALC289_FIXUP_DELL_SPK2\n\t},\n\t[ALC289_FIXUP_RTK_AMP_DUAL_SPK] = {/' ~/build-alc269/alc269.c
```

Add the PCI quirk entry for subsystem ID `0x097d`:

```bash
sed -i 's/SND_PCI_QUIRK(0x1028, 0x097d, "Dell Precision", ALC289_FIXUP_DUAL_SPK)/SND_PCI_QUIRK(0x1028, 0x097d, "Dell XPS 15 9500", ALC289_FIXUP_XPS15_9500)/' ~/build-alc269/alc269.c
```

Verify:

```bash
grep -n "097d\|XPS15_9500" ~/build-alc269/alc269.c
```

### 1.5 Create Makefile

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

### 1.6 Build and install

```bash
cd ~/build-alc269
make clean && make

# Backup original module
sudo cp /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz.bak

# Remove compressed original (kernel loads .ko over .xz)
sudo rm /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz

# Install patched module
sudo cp ~/build-alc269/snd-hda-codec-alc269.ko \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/

sudo depmod -a
sudo dracut --force
systemctl reboot -i
```

---

## Part 2 – Fix Pin Configuration via Firmware Patch

This sets the correct pin value for node 0x17 (woofers) so the kernel recognizes them as internal speakers.

```bash
sudo tee /lib/firmware/alc289-xps15.fw << 'EOF'
[codec]
0x10ec0289 0x1028097d 0

[pincfg]
0x17 0x90170130

[verb]
0x17 0x707 0x40
0x17 0x300 0xb000
EOF

echo 'options snd-hda-intel patch=alc289-xps15.fw' | sudo tee /etc/modprobe.d/alc289.conf
sudo dracut --force
systemctl reboot -i
```

### Verify it works

After reboot, check dmesg:

```bash
sudo dmesg | grep -i "alc289\|097d\|patch"
```

You should see:
```
snd_hda_intel: Applying patch firmware 'alc289-xps15.fw'
snd_hda_codec_alc269: ALC289: picked fixup for PCI SSID 1028:097d
snd_hda_codec_alc269: autoconfig for ALC289: line_outs=2 (0x14/0x17/0x0/0x0/0x0) type:speaker
```

Both `0x14` (tweeters) and `0x17` (woofers) are now active!

---

## Part 3 – Fix Volume Control

The bass speaker (node 0x17) has no hardware volume control, so at lower volumes the bass dominates. The solution is to create a software PCM master sink via PipeWire that controls all channels digitally – just like a media player's volume slider.

### 3.1 Create autostart entry

```bash
mkdir -p ~/.config/autostart
tee ~/.config/autostart/pcm-master.desktop << 'EOF'
[Desktop Entry]
Type=Application
Name=PCM Master Volume
Exec=bash -c 'sleep 8 && pactl load-module module-remap-sink sink_name=PCM_Master sink_properties=device.description="Volume" master=alsa_output.pci-0000_00_1f.3.analog-stereo channels=2 && sleep 2 && pactl set-default-sink PCM_Master'
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
```

### 3.2 Load it now without rebooting

```bash
pactl load-module module-remap-sink sink_name=PCM_Master sink_properties=device.description="Volume" master=alsa_output.pci-0000_00_1f.3.analog-stereo channels=2
sleep 2
pactl set-default-sink PCM_Master
```

The volume control now shows "Volume" in GNOME and controls all 4 speakers digitally and proportionally.

---

## Rollback / Recovery

If anything goes wrong, restore the original kernel module:

```bash
sudo cp /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz.bak \
        /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko.xz
sudo rm /lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek/snd-hda-codec-alc269.ko
sudo rm /etc/modprobe.d/alc289.conf
sudo rm /lib/firmware/alc289-xps15.fw
sudo depmod -a && sudo dracut --force && systemctl reboot -i
```



*Discovered and documented by Fabian, 2026-03-01*
*Special thanks to the Linux ALSA community*

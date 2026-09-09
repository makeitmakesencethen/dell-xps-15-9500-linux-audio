#!/usr/bin/env bash
# Dell XPS 15 9500 (ALC289, 1028:097d) — 4-speaker fix installer.
# Parts: (1) codec firmware patch enabling woofer node 0x17,
#        (2) balanced software volume sink (PipeWire/pulse), autostart.
# No kernel rebuild required on kernels >= 6.18.
set -euo pipefail

FW_FILE="/lib/firmware/alc289-xps15.fw"
MODPROBE_CONF="/etc/modprobe.d/alc289-xps15.conf"
HELPER="/usr/local/bin/xps-pcm-master"
DESKTOP_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
DESKTOP_FILE="$DESKTOP_DIR/xps-pcm-master.desktop"

log() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] && die "Do not run as root — run as your normal user (sudo is used internally)."
command -v sudo >/dev/null 2>&1 || die "sudo is required."

# --- 1/3 codec firmware patch -------------------------------------------------
log "1/3 Installing codec firmware patch ($FW_FILE)"
if ! sudo tee "$FW_FILE" >/dev/null <<'EOF'
[codec]
0x10ec0289 0x1028097d 0

[pincfg]
0x17 0x90170130

[verb]
0x17 0x707 0x40
0x17 0x300 0xb000
EOF
then
    die "Failed to write $FW_FILE"
fi
sudo test -s "$FW_FILE" || die "$FW_FILE is empty — aborting."

# --- 2/3 modprobe option ------------------------------------------------------
log "2/3 Enabling the patch via $MODPROBE_CONF"
echo 'options snd-hda-intel patch=alc289-xps15.fw' | sudo tee "$MODPROBE_CONF" >/dev/null

# Initramfs: make the firmware available from early boot if the audio
# module loads from the initrd (Fedora/Arch use dracut or mkinitcpio).
if command -v dracut >/dev/null 2>&1; then
    log "Regenerating initramfs (dracut --force) — this can take a minute"
    sudo dracut --force
elif command -v mkinitcpio >/dev/null 2>&1; then
    log "Regenerating initramfs (mkinitcpio -P)"
    sudo mkinitcpio -P
elif command -v update-initramfs >/dev/null 2>&1; then
    log "Regenerating initramfs (update-initramfs -u)"
    sudo update-initramfs -u
else
    log "No known initramfs tool found — if snd-hda-intel loads from an"
    log "initramfs you must regenerate it yourself or the patch may not apply."
fi

# --- 3/3 balanced volume sink --------------------------------------------------
log "3/3 Installing the balanced volume sink"
sudo tee "$HELPER" >/dev/null <<'EOF'
#!/usr/bin/env bash
# Re-creates the PCM_Master remap sink on the current default sink.
# Idempotent: safe to run at every login.
set -euo pipefail

SINK=$(pactl info 2>/dev/null | sed -n 's/^Default Sink: //p')
if [ -z "$SINK" ] || [ "$SINK" = "PCM_Master" ]; then
    SINK=$(pactl list short sinks 2>/dev/null | awk '$2 != "PCM_Master" {print $2; exit}')
fi
[ -n "$SINK" ] || { echo "xps-pcm-master: no audio sink found yet"; exit 1; }

if pactl list short modules 2>/dev/null | grep -q 'sink_name=PCM_Master'; then
    pactl set-default-sink PCM_Master 2>/dev/null || true
    exit 0
fi

pactl load-module module-remap-sink sink_name=PCM_Master \
    sink_properties=device.description="Volume" master="$SINK" channels=2 || exit 1
sleep 1
pactl set-default-sink PCM_Master
EOF
sudo chmod 755 "$HELPER"

mkdir -p "$DESKTOP_DIR"
cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=PCM Master Volume (XPS fix)
Exec=bash -c 'sleep 8 && for i in 1 2 3; do $HELPER && break; sleep 4; done'
Hidden=false
NoDisplay=false
X-GNOME-Autostart-enabled=true
EOF
chmod 700 "$DESKTOP_FILE"

log "Loading the volume sink now (no reboot needed for this part)"
if ! "$HELPER"; then
    log "Could not load the sink right now (no audio session yet?) —"
    log "the autostart entry will retry after your next login."
fi
printf '\nCurrent sinks:\n'
pactl list short sinks 2>/dev/null || true

# --- done -----------------------------------------------------------------------
cat <<EOF

Done. Reboot for the firmware patch to take effect, then verify:

  sudo dmesg | grep -iE "alc289|097d|patch"
      # expect: Applying patch firmware 'alc289-xps15.fw'
      #         ALC289: picked fixup for PCI SSID 1028:097d
      #         autoconfig for ALC289: line_outs=2 (0x14/0x17/...) type:speaker

  speaker-test -c 2 -t wav     # you should hear bass from the woofers

Uninstall:
  curl -fsSL https://raw.githubusercontent.com/makeitmakesencethen/dell-xps-15-9500-linux-audio/main/uninstall.sh | bash
EOF

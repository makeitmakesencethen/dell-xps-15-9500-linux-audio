#!/usr/bin/env bash
# Dell XPS 15 9500 — 4-speaker fix uninstaller.
# Removes everything install.sh added and restores the stock kernel module
# if the legacy module build (docs/kernel-module-build.md) was used.
set -euo pipefail

FW_FILE="/lib/firmware/alc289-xps15.fw"
MODPROBE_CONF="/etc/modprobe.d/alc289-xps15.conf"
HELPER="/usr/local/bin/xps-pcm-master"
DESKTOP_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/xps-pcm-master.desktop"

log() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] && die "Do not run as root — run as your normal user (sudo is used internally)."
command -v sudo >/dev/null 2>&1 || die "sudo is required."

# --- unload the volume sink if loaded -------------------------------------------
if pactl list short modules 2>/dev/null | grep -q 'sink_name=PCM_Master'; then
    MODID=$(pactl list short modules 2>/dev/null | awk '/sink_name=PCM_Master/{print $1; exit}')
    log "Unloading PCM_Master sink (module $MODID)"
    pactl unload-module "$MODID" 2>/dev/null || true
fi

# --- remove installed files -------------------------------------------------------
if [ -e "$DESKTOP_FILE" ]; then log "Removing $DESKTOP_FILE"; rm -f "$DESKTOP_FILE"; fi

for f in "$HELPER" "$FW_FILE" "$MODPROBE_CONF"; do
    if sudo test -e "$f"; then log "Removing $f (sudo)"; sudo rm -f "$f"; fi
done

# --- restore stock kernel module if the legacy build replaced it ------------------
MODROOT="/lib/modules/$(uname -r)/kernel/sound/hda/codecs/realtek"
STOCK="$MODROOT/snd-hda-codec-alc269.ko.xz"
STOCK_BAK="$STOCK.bak"
CUSTOM="$MODROOT/snd-hda-codec-alc269.ko"

if sudo test -f "$STOCK_BAK"; then
    log "Restoring stock kernel module (from $STOCK_BAK)"
    sudo mv -f "$STOCK_BAK" "$STOCK"
    if sudo test -f "$CUSTOM"; then sudo rm -f "$CUSTOM"; fi
    sudo depmod -a
fi

# --- regenerate initramfs so the old firmware patch is dropped ---------------------
if command -v dracut >/dev/null 2>&1; then
    log "Regenerating initramfs (dracut --force)"
    sudo dracut --force
elif command -v mkinitcpio >/dev/null 2>&1; then
    sudo mkinitcpio -P
elif command -v update-initramfs >/dev/null 2>&1; then
    sudo update-initramfs -u
fi

cat <<EOF

Done. Reboot to fully unload the codec patch:

  systemctl reboot -i

After reboot verify with:  sudo dmesg | grep -iE "alc289|097d|patch"
EOF

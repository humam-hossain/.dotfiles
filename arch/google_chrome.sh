#!/usr/bin/env bash
set -euo pipefail
set -x


echo "[INSTALL] google-chrome-stable"
yay -Sy --noconfirm --needed google-chrome

echo "[CHECK] version"
google-chrome-stable --version

echo "[INSTALL] libraries to set default browser"
sudo pacman -Sy --noconfirm --needed xdg-utils xdg-desktop-portal xdg-desktop-portal-hyprland

echo "[CONFIG] set default browser"
xdg-settings set default-web-browser google-chrome-stable.desktop
xdg-mime default google-chrome.desktop x-scheme-handler/http
xdg-mime default google-chrome.desktop x-scheme-handler/https
xdg-mime default google-chrome.desktop text/plain

for type in $(grep "image/" /usr/share/mime/types | cut -d' ' -f1); do
    xdg-mime default google-chrome.desktop "$type"
done

echo "[VERIFY] default browser"
xdg-settings get default-web-browser
xdg-mime query default x-scheme-handler/http
xdg-mime query default x-scheme-handler/https


# ──────────────────────────────────────────────────────────────
# Chrome RAM Optimization & Session Restore
# ──────────────────────────────────────────────────────────────

CHROME_FLAGS="$HOME/.config/chrome-flags.conf"
CHROME_DIR="$HOME/.config/google-chrome"
PREFS="$CHROME_DIR/Default/Preferences"
LOCAL_STATE="$CHROME_DIR/Local State"

echo "[CONFIG] chrome-flags.conf — launch flags for RAM optimization"
cat > "$CHROME_FLAGS" << 'EOF'
# === Platform / Wayland ===
--password-store=gnome-libsecret
--ozone-platform-hint=wayland
--gtk-version=4
--ignore-gpu-blocklist
--enable-wayland-ime

# === Memory Optimization Flags ===

# Cap renderer processes — same-site tabs share processes
--renderer-process-limit=4

# Stop background network activity when idle
--disable-background-networking

# Offload rasterization to GPU, freeing CPU-side RAM
--enable-gpu-rasterization
--enable-zero-copy

# Enable memory reclaimer, lazy commit, tab discarding, memory saver
--enable-features=TouchpadOverscrollHistoryNavigation,TabDiscardingExceptions,HighEfficiencyModeAvailable,BatterySaverModeAvailable,PartitionAllocMemoryReclaimer,PartitionAllocLazyCommit

# Disable heavy/unused features
--disable-features=ExtensionManifestV2Unsupported,MediaRouter,ReadLater,TabHoverCardImages,SidePanelPinning,OptimizationGuideModelDownloading,HeavyAdIntervention
EOF

echo "[CONFIG] session restore — continue where you left off"
if pgrep -f '/opt/google/chrome/chrome ' > /dev/null 2>&1; then
    echo "  ⚠ Chrome is running — Preferences will be overwritten on exit."
    echo "  Close Chrome first, then re-run this section."
else
    # Ensure Default profile directory exists (first run guard)
    mkdir -p "$CHROME_DIR/Default"

    # --- Preferences ---
    if [ -f "$PREFS" ]; then
        python3 -c "
import json, sys
with open('$PREFS') as f:
    d = json.load(f)

# Session restore: 1 = continue where you left off
d.setdefault('session', {})['restore_on_startup'] = 1
d.setdefault('profile', {})['exit_type'] = 'Normal'

# Disable speculative preloading (saves RAM)
d.setdefault('net', {})['network_prediction_options'] = 2
d.setdefault('dns_prefetching', {})['enabled'] = False
d['prefetch'] = {}

with open('$PREFS', 'w') as f:
    json.dump(d, f)
print('  Preferences updated')
"
    else
        echo "  Preferences file not found (first run?) — skipping, Chrome will create it."
    fi

    # --- Local State ---
    if [ -f "$LOCAL_STATE" ]; then
        python3 -c "
import json
with open('$LOCAL_STATE') as f:
    d = json.load(f)

# Memory Saver: state=2 (on), aggressiveness=3 (maximum — discard after ~1 min)
d.setdefault('performance_tuning', {})['high_efficiency_mode'] = {
    'state': 2,
    'aggressiveness': 3
}

with open('$LOCAL_STATE', 'w') as f:
    json.dump(d, f)
print('  Local State updated — Memory Saver: Maximum')
"
    else
        echo "  Local State not found (first run?) — skipping."
    fi
fi

echo "[DONE] google-chrome setup complete"

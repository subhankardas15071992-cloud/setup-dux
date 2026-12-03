#!/bin/bash
set -e

# 1. Force full system PATH and non-interactive APT
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive

if [ "$(id -u)" -ne 0 ]; then
  echo "Error: Run as root using: su -"
  exit 1
fi

# Detect regular user (UID >= 1000)
TARGET_USER=$(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1; exit}' /etc/passwd)
if [ -z "$TARGET_USER" ]; then
  read -rp "Enter your regular Debian username: " TARGET_USER
fi
TARGET_HOME=$(eval echo "~$TARGET_USER")

echo "==> Setting up barebones Debian 13 + labwc + Dux Shell + greetd/wlgreet for: $TARGET_USER"

# 2. Install missing low-level base utilities (since 'standard system utilities' was unchecked)
apt update && apt upgrade -y
apt install -y --no-install-recommends \
  ca-certificates \
  curl \
  wget \
  gnupg \
  udev \
  dbus \
  dbus-user-session \
  libpam-systemd \
  polkitd \
  locales \
  procps \
  psmisc \
  less

# Generate en_US.UTF-8 locale so terminals & Wayland shells don't fail on UTF-8
sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
update-locale LANG=en_US.UTF-8

# 3. Clean up any broken repo files
rm -f /etc/apt/sources.list.d/dux* /etc/apt/sources.list.d/home-duxlabs* /etc/apt/sources.list.d/trixie-backports.list
rm -f /etc/apt/keyrings/duxlabs.gpg /etc/apt/keyrings/home-duxlabs*

# 4. Add Dux Labs OBS APT repositories & BOTH official signing keys
mkdir -p /etc/apt/keyrings

curl -fsSL "https://download.opensuse.org/repositories/home:duxlabs-dev:dux-repo/Debian_13/Release.key" | \
  gpg --batch --yes --dearmor -o /etc/apt/keyrings/home-duxlabs-dev-dux-repo.gpg

echo "deb [signed-by=/etc/apt/keyrings/home-duxlabs-dev-dux-repo.gpg] https://download.opensuse.org/repositories/home:/duxlabs-dev:/dux-repo/Debian_13/ /" > /etc/apt/sources.list.d/home-duxlabs-dev-dux-repo.list

curl -fsSL "https://download.opensuse.org/repositories/home:duxlabs-dev:dms/Debian_13/Release.key" | \
  gpg --batch --yes --dearmor -o /etc/apt/keyrings/home-duxlabs-dev-dms.gpg

echo "deb [signed-by=/etc/apt/keyrings/home-duxlabs-dev-dms.gpg] https://download.opensuse.org/repositories/home:/duxlabs-dev:/dms/Debian_13/ /" > /etc/apt/sources.list.d/home-duxlabs-dev-dms.list

# 5. Install Virtio-GPU Mesa drivers, labwc, Dux Shell (dms), greetd, wlgreet, terminal, audio & fonts
apt update
apt install -y \
  dms \
  labwc \
  greetd \
  wlgreet \
  foot \
  xwayland \
  mesa-utils \
  libgl1-mesa-dri \
  libegl-mesa0 \
  libgbm1 \
  libinput10 \
  xkb-data \
  xdg-desktop-portal \
  xdg-desktop-portal-wlr \
  xdg-desktop-portal-gtk \
  wl-clipboard \
  pipewire \
  wireplumber \
  pipewire-pulse \
  network-manager \
  fonts-dejavu-core \
  fonts-noto-color-emoji

# 6. Configure greetd + wlgreet (using labwc as the greeter compositor so sway is not needed)
GREETD_USER=$(awk -F: '$1 ~ /^_?greetd$/ {print $1; exit}' /etc/passwd)
GREETD_USER=${GREETD_USER:-_greetd}

mkdir -p /etc/greetd/labwc

cat << 'WLGREET' > /etc/greetd/wlgreet.toml
command = "labwc"
output_mode = "all"
scale = 1
WLGREET

cat << 'GREET_AUTO' > /etc/greetd/labwc/autostart
wlgreet --config /etc/greetd/wlgreet.toml; labwc --exit
GREET_AUTO
chmod +x /etc/greetd/labwc/autostart

cat << 'GREET_RC' > /etc/greetd/labwc/rc.xml
<?xml version="1.0"?>
<labwc_config>
  <keyboard>
    <default />
  </keyboard>
</labwc_config>
GREET_RC

cat << GREET_CONF > /etc/greetd/config.toml
[terminal]
vt = 1

[default_session]
command = "labwc -C /etc/greetd/labwc"
user = "$GREETD_USER"
GREET_CONF

chown -R "$GREETD_USER:$GREETD_USER" /etc/greetd

# 7. Configure labwc for the normal user (MacBook Option-key shortcuts)
mkdir -p "$TARGET_HOME/.config/labwc"

cat << 'ENV' > "$TARGET_HOME/.config/labwc/environment"
XKB_DEFAULT_LAYOUT=us
MOZ_ENABLE_WAYLAND=1
ENV

cat << 'AUTO' > "$TARGET_HOME/.config/labwc/autostart"
dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP=wlroots &
dms run &
AUTO
chmod +x "$TARGET_HOME/.config/labwc/autostart"

cat << 'RC' > "$TARGET_HOME/.config/labwc/rc.xml"
<?xml version="1.0"?>
<labwc_config>
  <keyboard>
    <default />
    <!-- Option + Return: Open Foot Terminal -->
    <keybind key="A-Return"><action name="Execute" command="foot" /></keybind>
    <!-- Option + Space: Toggle Dux Shell App Launcher / Spotlight -->
    <keybind key="A-space"><action name="Execute" command="dms ipc call spotlight toggle" /></keybind>
    <!-- Option + L: Lock Screen via Dux Shell -->
    <keybind key="A-l"><action name="Execute" command="dms ipc call lock lock" /></keybind>
    <!-- Option + Q: Close Active Window (avoids macOS Cmd+Q quitting UTM) -->
    <keybind key="A-q"><action name="Close" /></keybind>
    <!-- Option + Shift + E: Exit labwc -->
    <keybind key="A-S-e"><action name="Exit" /></keybind>
  </keyboard>
</labwc_config>
RC

chown -R "$TARGET_USER:$TARGET_USER" "$TARGET_HOME/.config"

# 8. Hand off networking from /etc/network/interfaces to NetworkManager cleanly
if [ -f /etc/network/interfaces ]; then
  sed -i '/allow-hotplug\|dhcp/s/^/#/' /etc/network/interfaces
fi
systemctl enable --now NetworkManager
systemctl enable greetd

echo "========================================================"
echo "Barebones Debian + labwc + Dux Shell + greetd/wlgreet setup complete!"
echo "Type: reboot"
echo "========================================================"

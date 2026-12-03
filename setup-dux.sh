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

echo "==> Installing full desktop stack on barebones Debian 13 for: $TARGET_USER"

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

# 4. Enable Debian 13 trixie-backports for native quickshell (required by Dux Labs)
echo "deb http://deb.debian.org/debian trixie-backports main" > /etc/apt/sources.list.d/trixie-backports.list
apt update
apt install -y -t trixie-backports quickshell

# 5. Add Dux Labs OBS APT repositories & BOTH signing keys (IPv4 forced)
mkdir -p /etc/apt/keyrings

wget -4 -qO /tmp/dux-repo.key "https://opensuse.org"
gpg --batch --yes --dearmor -o /etc/apt/keyrings/home-duxlabs-dev-dux-repo.gpg /tmp/dux-repo.key
rm -f /tmp/dux-repo.key

echo "deb [signed-by=/etc/apt/keyrings/home-duxlabs-dev-dux-repo.gpg] https://download.opensuse.org/repositories/home:/duxlabs-dev:/dux-repo/Debian_13/ /" > /etc/apt/sources.list.d/home-duxlabs-dev-dux-repo.list

wget -4 -qO /tmp/dux-dms.key "https://download.opensuse.org/repositories/home:/duxlabs-dev:/dms/Debian_13/Release.key"
gpg --batch --yes --dearmor -o /etc/apt/keyrings/home-duxlabs-dev-dms.gpg /tmp/dux-dms.key
rm -f /tmp/dux-dms.key

echo "deb [signed-by=/etc/apt/keyrings/home-duxlabs-dev-dms.gpg] https://download.opensuse.org/repositories/home:/duxlabs-dev:/dms/Debian_13/ /" > /etc/apt/sources.list.d/home-duxlabs-dev-dms.list

# 6. Install Virtio-GPU Mesa drivers, labwc, Dux Shell (dms), greetd, terminal, audio & fonts
apt update
apt install -y \
  dms \
  labwc \
  greetd \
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

# Install dux-greeter if available in the OBS repo
if apt-cache show dux-greeter >/dev/null 2>&1; then
  apt install -y dux-greeter
fi

# 7. Configure greetd display manager
GREETD_USER=$(awk -F: '$1 ~ /^_?greetd$/ {print $1; exit}' /etc/passwd)
GREETD_USER=${GREETD_USER:-_greetd}

if command -v dux-greeter >/dev/null 2>&1; then
  cat << GREET > /etc/greetd/config.toml
[terminal]
vt = 1

[default_session]
command = "dux-greeter --compositor labwc"
user = "$GREETD_USER"
GREET
else
  cat << GREET > /etc/greetd/config.toml
[terminal]
vt = 1

[default_session]
command = "agreety --cmd labwc"
user = "$GREETD_USER"
GREET
fi

# 8. Configure labwc with MacBook Option-key (A-) shortcuts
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

# 9. Hand off networking from /etc/network/interfaces to NetworkManager cleanly
if [ -f /etc/network/interfaces ]; then
  sed -i '/allow-hotplug\|dhcp/s/^/#/' /etc/network/interfaces
fi
systemctl enable --now NetworkManager
systemctl enable greetd

echo "========================================================"
echo "Barebones Debian + labwc + Dux Shell setup complete!"
echo "Type: reboot"
echo "========================================================"

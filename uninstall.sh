#!/bin/sh
# Reverts the reboot-persistent Avahi SMB fix on WD My Cloud OS 3.
# Run as root on the NAS:
#   ssh -o HostKeyAlgorithms=+ssh-dss root@<NAS-IP> 'tr -d "\r" | sh -s' < uninstall.sh

set -e

if [ ! -d /usr/local/config ] || [ ! -f /etc/NAS_CFG/config.xml ]; then
    echo "ERROR: This script must be run on a WD My Cloud OS 3 device." >&2
    exit 1
fi

write_flash() {
    if command -v access_mtd >/dev/null 2>&1; then
        access_mtd "$1"
    else
        sh -c "$1"
    fi
}

echo "[1/4] Restoring config.xml..."
if [ -f /usr/local/config/config.xml.bak-avahi ]; then
    write_flash "cp -f /usr/local/config/config.xml.bak-avahi /usr/local/config/config.xml"
    cp -f /usr/local/config/config.xml /etc/NAS_CFG/config.xml
    if command -v xmldbc >/dev/null 2>&1; then
        xmldbc -l /etc/NAS_CFG/config.xml || true
    fi
    sync
    echo "      Restored from /usr/local/config/config.xml.bak-avahi"
elif command -v xmldbc >/dev/null 2>&1; then
    echo "      Backup not found; removing fix_avahi_smb entries via xmldbc..."
    i=1
    while [ "$i" -le 32 ]; do
        VAL="$(xmldbc -g "/system_mgr/crond/list/name:$i")"
        if [ "$VAL" = "fix_avahi_smb" ]; then
            xmldbc -d "/system_mgr/crond/list/name:$i" || true
        fi
        i=$((i + 1))
    done
    xmldbc -d /system_mgr/crond/fix_avahi_smb || true
    xmldbc -D /etc/NAS_CFG/config.xml
    write_flash "cp -f /etc/NAS_CFG/config.xml /usr/local/config/"
    sync
fi

echo "[2/4] Removing /usr/local/config/fix_avahi_smb.sh and /etc/avahi/services/smb.service..."
write_flash "rm -f /usr/local/config/fix_avahi_smb.sh"
rm -f /etc/avahi/services/smb.service

echo "[3/4] Removing active crontab entry..."
if crontab -l 2>/dev/null | grep -q 'fix_avahi_smb.sh'; then
    (crontab -l 2>/dev/null | grep -v 'fix_avahi_smb.sh') | crontab -
fi

echo "[4/4] Restarting avahi-daemon..."
avahi-daemon -k 2>/dev/null || true
sleep 1
avahi-daemon -D
sleep 1

echo "=== /etc/avahi/services/ ==="
ls -la /etc/avahi/services/
echo "=== avahi-daemon ==="
ps | grep '[a]vahi' || true
echo "Uninstall complete. (Backup file /usr/local/config/config.xml.bak-avahi kept if present.)"

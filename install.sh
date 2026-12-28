#!/bin/sh
# Installs a reboot-persistent, self-healing Avahi SMB fix on WD My Cloud OS 3.
# Run as root on the NAS:
#   ssh -o HostKeyAlgorithms=+ssh-dss root@<NAS-IP> 'tr -d "\r" | sh -s' < install.sh

set -e

if [ ! -d /usr/local/config ] || [ ! -f /etc/NAS_CFG/config.xml ] || ! command -v xmldbc >/dev/null 2>&1; then
    echo "ERROR: This script must be run on a WD My Cloud OS 3 device (/usr/local/config, /etc/NAS_CFG/config.xml, xmldbc required)." >&2
    exit 1
fi

write_flash() {
    if command -v access_mtd >/dev/null 2>&1; then
        access_mtd "$1"
    else
        sh -c "$1"
    fi
}

echo "[1/5] Checking persistent flash space..."
df -h /usr/local/config

echo "[2/5] Backing up /usr/local/config/config.xml..."
if [ ! -f /usr/local/config/config.xml.bak-avahi ]; then
    write_flash "cp -f /usr/local/config/config.xml /usr/local/config/config.xml.bak-avahi"
    echo "      Created /usr/local/config/config.xml.bak-avahi"
else
    echo "      Backup already exists, keeping original."
fi

echo "[3/5] Installing /usr/local/config/fix_avahi_smb.sh..."
cat <<'EOF' > /tmp/fix_avahi_smb.sh
#!/bin/sh
# Replaces broken WD My Cloud OS 3 AFP Avahi advertisement with SMB (_smb._tcp:445).
# Designed to run periodically from persistent flash (/usr/local/config) without waking HDDs.

CHANGED=0

if [ -f /etc/avahi/services/afp.service ]; then
    rm -f /etc/avahi/services/afp.service
    CHANGED=1
fi

if [ ! -f /etc/avahi/services/smb.service ]; then
    cat <<'XMLEOF' > /etc/avahi/services/smb.service
<?xml version="1.0" standalone='no'?><!--*-nxml-*-->
<!DOCTYPE service-group SYSTEM "avahi-service.dtd">
<service-group>
  <name replace-wildcards="yes">%h</name>
  <service>
    <type>_smb._tcp</type>
    <port>445</port>
  </service>
</service-group>
XMLEOF
    chmod 644 /etc/avahi/services/smb.service
    CHANGED=1
fi

if [ "$CHANGED" = "1" ]; then
    avahi-daemon -k 2>/dev/null || true
    sleep 1
    avahi-daemon -D
fi
EOF
write_flash "cp -f /tmp/fix_avahi_smb.sh /usr/local/config/fix_avahi_smb.sh && chmod 755 /usr/local/config/fix_avahi_smb.sh"
rm -f /tmp/fix_avahi_smb.sh

echo "[4/5] Registering native crond job in config.xml..."
SLOT=""
i=1
while [ "$i" -le 32 ]; do
    VAL="$(xmldbc -g "/system_mgr/crond/list/name:$i")"
    if [ "$VAL" = "fix_avahi_smb" ]; then
        SLOT="$i"
        break
    fi
    if [ -z "$VAL" ] && [ -z "$SLOT" ]; then
        SLOT="$i"
    fi
    i=$((i + 1))
done

if [ -z "$SLOT" ]; then
    echo "ERROR: No free crond slot found in /system_mgr/crond/list (1..32)." >&2
    exit 1
fi

CUR_COUNT="$(xmldbc -g /system_mgr/crond/list/count)"
case "$CUR_COUNT" in
    ''|*[!0-9]*) CUR_COUNT=0 ;;
esac
if [ "$SLOT" -gt "$CUR_COUNT" ]; then
    xmldbc -s /system_mgr/crond/list/count "$SLOT"
fi

xmldbc -s "/system_mgr/crond/list/name:$SLOT" "fix_avahi_smb"
xmldbc -s /system_mgr/crond/fix_avahi_smb/count "1"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/method "3"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/1 "*"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/2 "*"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/3 "*"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/4 "*"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/5 "*"
xmldbc -s /system_mgr/crond/fix_avahi_smb/item:1/run "/usr/local/config/fix_avahi_smb.sh &"

xmldbc -D /etc/NAS_CFG/config.xml
write_flash "cp -f /etc/NAS_CFG/config.xml /usr/local/config/"
sync

echo "      Registered in crond slot name:$SLOT"

if ! crontab -l 2>/dev/null | grep -q 'fix_avahi_smb.sh'; then
    (crontab -l 2>/dev/null; echo '* * * * * /usr/local/config/fix_avahi_smb.sh &') | crontab -
    echo "      Added to active crontab."
else
    echo "      Already present in active crontab."
fi

echo "[5/5] Applying fix now..."
/usr/local/config/fix_avahi_smb.sh
sleep 2

echo "=== /etc/avahi/services/ ==="
ls -la /etc/avahi/services/
echo "=== avahi-daemon ==="
ps | grep '[a]vahi' || true
echo "Done."

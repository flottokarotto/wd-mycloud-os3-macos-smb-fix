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

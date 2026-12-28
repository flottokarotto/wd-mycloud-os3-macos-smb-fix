# WD My Cloud OS 3 — macOS Finder SMB Fix (Avahi/mDNS)

Reboot-persistent, self-healing fix for Western Digital **My Cloud OS 3** devices (e.g., My Cloud Mirror, EX2, Gen 2) that advertise a dead **AFP** service (`_afpovertcp._tcp:548`) over mDNS/Bonjour instead of **SMB** (`_smb._tcp:445`), breaking macOS Finder network browsing.

## Symptoms

- Clicking the WD My Cloud in **macOS Finder → Network** fails with *"Connection Failed"*.
- Connecting manually with **Cmd + K** → `smb://<NAS-IP>` or `smb://WDMyCloudMirror.local` works fine.
- Both **AFP** and **Time Machine** are disabled in the WD Dashboard.
- Checking macOS logs while clicking the NAS in Finder reveals macOS keeps attempting **AFP**:
  ```sh
  log stream --level info --predicate 'process == "NetAuthSysAgent" OR subsystem == "com.apple.smb" OR subsystem == "com.apple.NetAuth"'
  ```

## Root Cause

This is a combination of modern macOS behavior and a WD My Cloud OS 3 firmware bug:

1. **macOS prefers AFP over SMB** when a device advertises `_afpovertcp._tcp` via Bonjour/mDNS, even though modern macOS (Sequoia / Tahoe+) removed AFP client support.
2. **WD OS 3 leaves a stale `afp.service` behind** even when both AFP and Time Machine are disabled in `/etc/NAS_CFG/config.xml`:
   ```xml
   <afp>
       <enable>0</enable>
   </afp>
   <time_machine>
       <enable>0</enable>
       <merge_srv>1</merge_srv>
   </time_machine>
   ```
   `netatalk`/`afpd` is stopped and TCP port `548` is closed (`smbd` listens only on `139` and `445`), yet `/etc/avahi/services/afp.service` still exists (and is recreated by the firmware):
   ```xml
   <type>_afpovertcp._tcp</type>
   <port>548</port>
   ```
   At the same time, **no `smb.service` (`_smb._tcp`, port `445`)** exists in `/etc/avahi/services/`.
3. **Volatile root filesystem:** On WD OS 3, `/` (`%root%`) is a RAM filesystem, so manually deleting `/etc/avahi/services/afp.service` does not survive a reboot or dashboard change.

## How This Fix Works

- Installs a tiny, idempotent script [`fix_avahi_smb.sh`](fix_avahi_smb.sh) into WD's persistent internal UBIFS flash (`/usr/local/config/fix_avahi_smb.sh`) — **zero HDD spin-up**, **zero firmware modification**.
- Registers a native `<crond>` job in `/usr/local/config/config.xml` via `xmldbc` (the exact same mechanism WD's own firmware scripts use) running every minute:
  - If `afp.service` reappears, it removes it.
  - If `smb.service` is missing, it creates it (`_smb._tcp`, port `445`).
  - Only if something changed, it restarts `avahi-daemon`.
  - When everything is already correct, it exits immediately without touching Avahi or waking sleeping drives.
- Backs up your original `/usr/local/config/config.xml` to `/usr/local/config/config.xml.bak-avahi`.

## Prerequisites

- **Enable SSH** in the WD Dashboard: **Settings → Network → SSH**.
- **Legacy SSH host key:** WD OS 3 only offers `ssh-dss` host keys, which modern OpenSSH disables by default. Pass `-o HostKeyAlgorithms=+ssh-dss` when connecting.

## Installation

### Quick Install (recommended)

Clone or download this repo, then pipe [`install.sh`](install.sh) to your NAS (replace `<NAS-IP>` with your NAS IPv4 address, e.g. `192.168.1.100`):

```sh
ssh -o HostKeyAlgorithms=+ssh-dss root@<NAS-IP> 'tr -d "\r" | sh -s' < install.sh
```

> On Windows PowerShell:
> ```powershell
> Get-Content -Raw .\install.sh | ssh -o HostKeyAlgorithms=+ssh-dss root@<NAS-IP> "tr -d '\r' | sh -s"
> ```

The script is idempotent — running it again safely reuses the existing `crond` slot and preserves the original `.bak-avahi` backup.

### Manual Installation

1. Copy [`fix_avahi_smb.sh`](fix_avahi_smb.sh) to `/usr/local/config/fix_avahi_smb.sh` and make it executable (`chmod 755`).
2. Back up `/usr/local/config/config.xml` to `/usr/local/config/config.xml.bak-avahi`.
3. Register a `fix_avahi_smb` entry under `/system_mgr/crond/` with `xmldbc`, dump to `/etc/NAS_CFG/config.xml`, and persist with `access_mtd "cp -f /etc/NAS_CFG/config.xml /usr/local/config/" && sync` (see [`install.sh`](install.sh) for exact commands).
4. Add `* * * * * /usr/local/config/fix_avahi_smb.sh &` to the active crontab (`crontab -l` / `crontab -`).
5. Run `/usr/local/config/fix_avahi_smb.sh`.

## Verification

### On the NAS

```sh
ls -la /etc/avahi/services/
cat /etc/avahi/services/smb.service
crontab -l | grep fix_avahi_smb
ps | grep '[a]vahi'
```

Expected: `afp.service` is gone, `smb.service` is present, `fix_avahi_smb.sh` is in crontab, and `avahi-daemon` is running.

### On macOS

Flush the mDNS cache so Finder forgets the old AFP advertisement:

```sh
sudo killall -HUP mDNSResponder
```

Verify Bonjour advertisements (press `Ctrl + C` after a couple of seconds):

```sh
dns-sd -B _smb._tcp         # WDMyCloudMirror should appear
dns-sd -B _afpovertcp._tcp  # WDMyCloudMirror should NOT appear
```

Now click the NAS under **Finder → Network** — it connects directly via **SMB**.

## Bonus Troubleshooting: IPv6 DNS / `.lan` Hostnames on macOS

If local `.lan` hostnames also fail to resolve on macOS (separately from the Finder AFP issue), check `scutil --dns` on your Mac. Some routers advertise an ISP's IPv6 DNS server via IPv6 Router Advertisements (RDNSS) while handing out the router itself over IPv4 DHCP — causing `.lan` lookups to return `NXDOMAIN`.

For a MikroTik RouterOS example fix (using Deutsche Glasfaser FTTH), see [mikrotik-deutsche-glasfaser](https://github.com/flottokarotto/mikrotik-deutsche-glasfaser).

## Uninstall / Rollback

Run [`uninstall.sh`](uninstall.sh) on the NAS:

```sh
ssh -o HostKeyAlgorithms=+ssh-dss root@<NAS-IP> 'tr -d "\r" | sh -s' < uninstall.sh
```

This restores `/usr/local/config/config.xml` from `/usr/local/config/config.xml.bak-avahi` (or removes the `fix_avahi_smb` `xmldbc` entries if no backup exists), deletes `/usr/local/config/fix_avahi_smb.sh` and `/etc/avahi/services/smb.service`, cleans the active crontab, and restarts `avahi-daemon`.

## Tested Environment

- **NAS:** WD My Cloud Mirror (OS 3, Linux `3.2.40 armv7l`)
- **Client:** macOS (Finder network browsing)

Should also apply to other WD My Cloud OS 3 models that use `/usr/local/config` and `xmldbc` (e.g., My Cloud EX2 / EX4 / Mirror Gen 2).

## License

[MIT](LICENSE)

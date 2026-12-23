# 05 – Hardening

Script: [`scripts/07-harden.sh`](../scripts/07-harden.sh)

| Item | Setting | Why |
|---|---|---|
| SSH | key only (`PasswordAuth off`, `RootPasswordAuth off`), listen on `lan` only | No password guessing; not reachable from Guest/IoT/TV/internet |
| Web UI | HTTPS redirect, `rfc1918_filter`; firewall only allows it from lan/remote | Admin page never exposed |
| Wi-Fi PMF | `ieee80211w=1` (optional) on WPA2/WPA3-mixed, `2` (required) on WPA3-only | Stops forged deauth/disassoc frames |
| UPnP | not installed / disabled | No device can open ports on your router |
| Internet-facing | only DHCP client and the WireGuard UDP port | WireGuard stays silent to anything without a valid key, so scans see nothing |

## Do these by hand

1. **Add your SSH key before disabling passwords.** LuCI → System → Administration → SSH-Keys. Keep the private key on one trusted machine.
   - If SSH doesn't come back after the script restarts dropbear, use LuCI → System → Startup → dropbear → Start.
2. **Wi-Fi passwords:** 16+ random characters on every network, *especially* IoT and TV, because they use your real IP. A 10-character WPA2 password can be cracked offline from one captured handshake.
3. **WPA3-only** (`sae`, PMF required) on networks where every device supports it.
4. **Stable firmware.** SNAPSHOT builds are development builds without a security-update stream. Use the latest stable release, and check for updates monthly (Attended Sysupgrade in LuCI keeps your packages).
5. **Secrets hygiene.** These all contain your VPN private key, Wi-Fi passwords and/or DuckDNS token:
   - `/etc/config/*` backups, `sysupgrade -b` archives, and the "Generate archive" download in LuCI.
   - Keep them encrypted off-router and delete old copies in `/root`.
   - Never paste keys, tokens or QR codes into chats, issues or screenshots.
6. **Know your devices.** Check `cat /tmp/dhcp.leases` now and then. Main LAN has no client isolation, so anything on it can see other devices' plain DNS on the wire.
7. **Phone tunnel = home access.** Keep a screen lock on the phone. If it's lost, delete its peer (see [04](04-phone-vpn-home.md)).
8. `07-harden.sh` stops the router announcing "OpenWrt" as its DHCP hostname to your ISP (`network.wan.hostname='*'`).

## Monitoring (scripts/08-monitoring.sh)

Small routers have no room for an IDS or SIEM agent, and the default log is a 128 KB RAM buffer that's lost on reboot. `sec-monitor` runs every 5 minutes and appends a few high-value events to `/root/security.log` (flash, capped at 64 KB, kept across upgrades):

| Event | Why it matters |
|---|---|
| `NEW DEVICE mac=… ip=… net=…` | Unknown device joined a network (asset inventory, cracked Wi-Fi password) |
| `AUTH FAILURE` | SSH/LuCI login attempts |
| `LOW MEMORY` | Blocklist/dnsmasq near out-of-memory, which would take DNS down for everyone |
| `VPN tunnel stale, restarted` | Tunnel instability (kill switch engaged) |

Better still, send logs to an always-on host: `uci set system.@system[0].log_ip=<host>`.

## Lockdown (scripts/11-lockdown.sh)

Run it last, from the wired admin computer. Firewall and DHCP changes roll back after 5 minutes unless you confirm with `touch /tmp/lockdown-ok`.

| Direction | Control |
|---|---|
| Ingress, internet | WAN input DROP. Only ISP DHCP and the WireGuard port (+ UDP 443 redirect). Stock IPv6, IPsec, ping and IGMP openings disabled. |
| Ingress, wired LAN | Zone input REJECT. DHCP, DNS and ping for everyone. SSH/HTTP/HTTPS **only** from the admin workstation (IP + MAC, pinned with a DHCP reservation). |
| Egress, router itself | `wan` zone output REJECT. Only the VPN endpoint (UDP), phone-tunnel replies and DHCP. Updates, NTP and blocklist downloads must go through the tunnel. Verified: `ping -I wan 1.1.1.1` fails. |
| Egress, all networks | Telnet, SMTP 25, MSRPC, NetBIOS, SMB, TFTP, SNMP, SSDP and memcached are rejected towards the internet. |
| Egress + ingress, threat intel | banIP with Feodo (botnet C2), Spamhaus DROP (hijacked netblocks) and ET compromised hosts, applied on **`wan` and the VPN interface**. banIP's outbound chain only checks the devices in `ban_dev`, so with the default (WAN only), anything routed into the VPN would be **unchecked**. |

banIP on a 128 MB router:

- While loading, `nft` peaks around 15 MB. With ~17k entries (threatview included), the OOM killer fired during testing. The script uses ~3.3k entries, `ban_splitsize=256`, one core, no log monitor, and a 180 s boot delay so it doesn't load at the same time as the DNS blocklist.
- `oom-protect` (cron, every 2 min) gives dnsmasq, hostapd, netifd, dropbear, ubusd and odhcpd `oom_score_adj -900`. If memory runs out, a bulk loader is killed instead of DNS (which would take every network offline, because DNS fails closed). **Don't add `procd`**: children inherit the value, which would shield every loader too.
- ThreatFox and URLhaus need an abuse.ch API key (`ban_authkey`).
- Outbound hits are logged and appear in `/root/security.log` as `THREAT BLOCKED (outbound, <feed>): SRC=<device> DST=<ip>`. Treat one as an incident: that device tried to reach known-malicious infrastructure.
- Changed VPN server? Re-run step 01. It updates the router-egress rule and banIP allowlist for the new endpoint.

## Wi-Fi names

Add `_nomap` to the end of every SSID (e.g. `Home_nomap`). Google excludes those access points from its location database. Unique network names otherwise get mapped to your street address by public Wi-Fi databases.

## Wi-Fi can't reach the router (scripts/10-wifi-no-admin.sh)

Guest, IoT, TV and the phone tunnel are already limited to DNS/DHCP by their zones. With `SPLIT_MAIN_WIFI=1` (step 02), Main Wi-Fi is its own zone and is already blocked as well. Step 10 adds a second, port-based layer: it also works with `SPLIT_MAIN_WIFI=0`, where Main Wi-Fi shares `br-lan` with the Ethernet ports, and it catches any SSID later attached to `lan` by mistake. Afterwards, **only wired devices can manage the router**.

- A `bridge`-family nftables hook (`/usr/share/nftables.d/ruleset-post/40-wifi-tag.nft`) sees the real ingress port (`phy0-ap0`, ...) and sets mark bit `0x01000000`. pbr uses `0x00ff0000`, so the two don't collide.
- fw4's input chain (`chain-pre/input/40-wifi-no-admin.nft`) accepts marked traffic only for DHCP (67) and DNS (53), plus the WireGuard port from Main Wi-Fi only (never Guest, IoT or TV), and rejects everything else. Forwarded internet traffic isn't affected.
- This needs `kmod-nft-bridge`, which the script installs. Add it to your package list when you build new firmware.
- nftables only allows `*` at the **end** of an interface name: `"phy*-ap*"` silently matches nothing. The script writes one line per radio.
- The script refuses to run if your SSH session comes from a Wi-Fi client.
- Check it: from a phone on Wi-Fi, `http://192.168.1.1` must fail while websites still load. The counter on the `wifi: no router access` rule (`nft list chain inet fw4 input`) goes up.
- Undo: `rm /usr/share/nftables.d/ruleset-post/40-wifi-tag.nft /usr/share/nftables.d/chain-pre/input/40-wifi-no-admin.nft && fw4 reload`

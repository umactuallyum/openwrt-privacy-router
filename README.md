# OpenWrt Privacy Router

Turn an OpenWrt router into a privacy gateway:

- **Whole-home VPN with a kill switch.** Every device on the trusted networks goes out through a commercial WireGuard VPN (NordVPN in this guide; any WireGuard provider works). If the tunnel drops, their internet stops instead of leaking.
- **Network segmentation.** Separate Wi-Fi networks for Main, Guest, IoT and TV, isolated from each other by firewall zones.
- **Selective VPN bypass.** IoT and TV networks skip the VPN, because streaming services and smart devices often block VPN addresses.
- **Router-wide ad and tracker blocking** for every network, using [adblock-lean](https://github.com/lynxthecat/adblock-lean) with HaGeZi lists.
- **DNS that can't be bypassed.** Plain DNS is forced to the router. DNS-over-TLS and the well-known DNS-over-HTTPS resolvers are blocked, so devices can't skip the ad blocker.
- **Phone VPN to home.** A WireGuard server on the router lets your phone join the home network from anywhere, over cellular or any Wi-Fi.
- **Hardening:** SSH by key only, Wi-Fi management frame protection, no open ports except one WireGuard UDP port.

Everything here was built and tested on a real router: a MediaTek MT7621 with 128 MB of RAM and 8 MB of flash, running OpenWrt with `apk` and fw4/nftables. It works on low-end hardware.

## Architecture

```
                                   ┌──────────────── Router (OpenWrt) ────────────────┐
 Main LAN  192.168.1.0/24  ──┐     │                                                   │
 Guest     192.168.10.0/24 ──┼──►  │ zone → vpn ═══ WireGuard (NordVPN) ═══════════════╪══► Internet
 Phone     192.168.40.0/24 ──┘     │  (no route to wan = kill switch)                  │   (VPN exit IP)
   (WireGuard server)              │                                                   │
 IoT       192.168.20.0/24 ──┐     │                                                   │
 TV        192.168.30.0/24 ──┴──►  │ zone → wan  (pbr policy: bypass VPN) ─────────────╪──► Internet
                                   │                                                   │   (home IP)
 All networks: DNS → dnsmasq on router (forced) → adblock-lean → VPN provider DNS      │
                                   └───────────────────────────────────────────────────┘
```

| Network | Subnet | Internet via | Kill switch | Can reach |
|---|---|---|---|---|
| Main (Wi-Fi + all Ethernet ports) | 192.168.1.0/24 | VPN | Yes | Everything, router admin |
| Guest (client isolation) | 192.168.10.0/24 | VPN | Yes | Internet only |
| IoT (client isolation) | 192.168.20.0/24 | Home ISP | n/a | Internet only |
| TV | 192.168.30.0/24 | Home ISP | n/a | Internet only |
| Phone tunnel (WireGuard server) | 192.168.40.0/24 | VPN | Yes | Internet only, like Guest (optional: admin + Main LAN) |

## Requirements

- An OpenWrt router (23.05+ or a snapshot; works with both `opkg` and `apk`) using fw4/nftables.
- About 4 MB of free flash, and 128 MB of RAM or more.
- A WireGuard-capable VPN subscription. [docs/01-vpn-killswitch.md](docs/01-vpn-killswitch.md) shows how to get NordVPN's WireGuard keys.
- For the phone tunnel: a **real public IPv4** on the router's WAN (not CGNAT), plus a free [DuckDNS](https://www.duckdns.org) name.
- SSH access to the router (`ssh root@192.168.1.1`).

## Quick start

Run the scripts **on the router**, in order. Each one is safe to read first, and they're meant to be read. Edit the variables at the top of each script before running it.

```sh
# from your computer
ssh root@192.168.1.1 mkdir -p /tmp/privacy-router
scp -O -r scripts files root@192.168.1.1:/tmp/privacy-router/
ssh root@192.168.1.1
cd /tmp/privacy-router/scripts

sh 00-backup.sh            # ALWAYS first: backs up /etc/config to /root/backup-<date>
sh 01-vpn-killswitch.sh    # WireGuard VPN client + kill switch + VPN watchdog
sh 02-segmentation.sh      # Guest / IoT / TV networks, Wi-Fi, firewall zones, VPN bypass
sh 03-dns-adblock.sh       # Forced DNS, DoT/DoH blocking, adblock-lean + lists
sh 04-wg-server.sh         # Phone → home WireGuard server
sh 05-phone-qr.sh          # Shows the phone config as a QR code (run in YOUR terminal)
sh 06-ddns-duckdns.sh      # Keeps a DuckDNS name pointed at your home IP
sh 07-harden.sh            # SSH key-only, Wi-Fi PMF, cleanup
sh 08-monitoring.sh        # Persistent security log: new devices, auth failures, low RAM, VPN restarts
sh 09-ios-always-on-profile.sh  # iPhone: always-on, all-traffic tunnel incl. Wi-Fi Calling
sh audit.sh                # Read-only check of everything above
```

Before running `07-harden.sh`, add your SSH public key at LuCI → System → Administration → SSH-Keys, or you'll lock yourself out of SSH. LuCI still works with the password.

## Documentation

| Doc | What it covers |
|---|---|
| [01 – VPN + kill switch](docs/01-vpn-killswitch.md) | WireGuard client, why the firewall *is* the kill switch, the watchdog |
| [02 – Segmentation](docs/02-segmentation.md) | Bridges, Wi-Fi networks, zones, `pbr` bypass for IoT/TV |
| [03 – DNS, ad and tracker blocking](docs/03-dns-adblock.md) | Forced DNS, DoT/DoH blocking, adblock-lean list choices on low-RAM routers |
| [04 – Phone VPN to home](docs/04-phone-vpn-home.md) | WireGuard server, **the reply-routing trap** when the router itself is on a VPN, DuckDNS, CGNAT, IPv6-only carriers |
| [05 – Hardening](docs/05-hardening.md) | SSH, Wi-Fi security, firmware, secrets hygiene |
| [06 – Verify and test](docs/06-verify.md) | How to prove each piece works, and what Wireshark on your LAN cable will (and won't) show |
| [Troubleshooting](docs/troubleshooting.md) | Problems we actually hit and how they were fixed |

## What this does NOT do

- **It doesn't encrypt the cable or Wi-Fi between your device and the router beyond normal Wi-Fi WPA2/WPA3.** The VPN starts *at the router*. A Wireshark capture on your PC's Ethernet port shows plain DNS lookups going to the router. That's expected. See [06-verify](docs/06-verify.md).
- IoT and TV traffic leaves with your **real home IP**. That's the whole point of the bypass, so keep their Wi-Fi passwords strong.
- DNS-based blocking can't remove ads served from the same domain as the content, such as YouTube video ads.

## License

MIT. Use at your own risk. Always back up your config first (`00-backup.sh`).

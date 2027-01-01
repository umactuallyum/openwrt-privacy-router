# OpenWrt Privacy Router

Turn an OpenWrt router into a privacy gateway:

> **Use at your own risk.** These scripts change your router's firewall, Wi-Fi and SSH access, and can lock you out or break your connection. Read the [Disclaimer](#disclaimer) first.

> **New to this? Start with [docs/00-start-here.md](docs/00-start-here.md).** It walks you through everything from installing OpenWrt to checking that the VPN works, with no networking knowledge needed. A guided script asks plain questions and does the rest.

- **Whole-home VPN with a kill switch.** Every device on the trusted networks goes out through a commercial WireGuard VPN (NordVPN in this guide; any WireGuard provider works). If the tunnel drops, their internet stops instead of leaking.
- **Network segmentation.** Wired LAN, Main Wi-Fi, Guest, IoT and TV are separate subnets, isolated from each other by firewall zones. Only wired devices can manage the router.
- **Selective VPN bypass.** IoT and TV networks skip the VPN, because streaming services and smart devices often block VPN addresses.
- **Router-wide ad and tracker blocking** for every network, using [adblock-lean](https://github.com/lynxthecat/adblock-lean) with HaGeZi lists.
- **DNS that can't be bypassed.** Plain DNS is forced to the router. DNS-over-TLS and the well-known DNS-over-HTTPS resolvers are blocked, so devices can't skip the ad blocker.
- **Phone VPN to home.** A WireGuard server on the router lets your phone join the home network from anywhere, over cellular or any Wi-Fi.
- **Hardening:** SSH by key only, Wi-Fi management frame protection, no open ports except one WireGuard UDP port.

Everything here was built and tested on a real router (TP-Link Archer AX21 v4): a MediaTek MT7621 with 128 MB of RAM and 8 MB of flash, running OpenWrt with `apk` and fw4/nftables. It works on low-end hardware.

## Architecture

```
                                   ┌──────────────── Router (OpenWrt) ────────────────┐
 Wired LAN 192.168.1.0/24  ──┐     │                                                   │
 Main WiFi 192.168.50.0/24 ──┤     │                                                   │
 Guest     192.168.10.0/24 ──┼──►  │ zone → vpn ═══ WireGuard (NordVPN) ═══════════════╪══► Internet
 Phone     192.168.40.0/24 ──┘     │  (no route to wan = kill switch)                  │   (VPN exit IP)
   (WireGuard server)              │                                                   │
 IoT       192.168.20.0/24 ──┐     │                                                   │
 TV        192.168.30.0/24 ──┴──►  │ zone → wan  (pbr policy: bypass VPN) ─────────────╪──► Internet
                                   │                                                   │   (home IP)
                                   │ No zone forwards to another zone.                 │
                                   │ DNS: forced → dnsmasq → adblock-lean → VPN DNS    │
                                   └───────────────────────────────────────────────────┘
```

| Network | Subnet | Internet via | Kill switch | Can reach |
|---|---|---|---|---|
| Wired LAN (Ethernet ports) | 192.168.1.0/24 | VPN | Yes | Internet, other wired devices, router admin |
| Main Wi-Fi (`SPLIT_MAIN_WIFI=1`) | 192.168.50.0/24 | VPN | Yes | Internet + other Main Wi-Fi devices; no router admin, no wired devices |
| Guest (client isolation) | 192.168.10.0/24 | VPN | Yes | Internet only |
| IoT (client isolation) | 192.168.20.0/24 | Home ISP | n/a | Internet only |
| TV | 192.168.30.0/24 | Home ISP | n/a | Internet only |
| Phone tunnel (WireGuard server) | 192.168.40.0/24 | VPN | Yes | Internet only, like Guest (optional: admin + Main LAN) |

All SSIDs default to a `_nomap` suffix (opts out of Google's Wi-Fi location database).

## Requirements

- An OpenWrt router (23.05+ or a snapshot; works with both `opkg` and `apk`) using fw4/nftables.
- About 4 MB of free flash, and 128 MB of RAM or more.
- A WireGuard-capable VPN subscription. [docs/01-vpn-killswitch.md](docs/01-vpn-killswitch.md) shows how to get NordVPN's WireGuard keys.
- For the phone tunnel: a **real public IPv4** on the router's WAN (not CGNAT), plus a free [DuckDNS](https://www.duckdns.org) name.
- SSH access to the router (`ssh root@192.168.1.1`) from a computer with `ssh` and `tar`.

## Quick start

From a Linux, macOS or Windows (WSL) computer **plugged into a LAN port** of a freshly installed OpenWrt router (first time? follow [Start here](docs/00-start-here.md) instead):

```sh
git clone https://github.com/<owner>/openwrt-privacy-router.git && cd openwrt-privacy-router
./setup.sh
```

Private copy? Use `gh repo clone <owner>/openwrt-privacy-router`, or *Code → Download ZIP* on GitHub.

`setup.sh` asks plain questions, about 3 minutes' worth. Press Enter to accept a default:

| It asks | Notes |
|---|---|
| Router address, Wi-Fi country | defaults `192.168.1.1`, `US` |
| SSH key | creates one and installs it on the router if needed (step 07 turns password logins off) |
| VPN | **NordVPN**: paste an access token and the keys + nearest server are fetched for you. **Any other provider**: point it at your WireGuard `.conf`. Or type the values in. |
| Main Wi-Fi | kept as it is if it already has a password; on a fresh OpenWrt (no Wi-Fi yet) it asks for a name and password. An open Main network is never switched on. |
| Guest / IoT / TV Wi-Fi | names (`_nomap` suffix recommended) and passwords. Press Enter to **generate** strong, TV-remote-friendly passwords. Short passwords are refused or flagged. |
| Ad blocking level | Standard / Strict / Light, plus telemetry blocks for Apple, Windows, Roku, Amazon, Samsung, LG |
| Phone VPN (optional) | DuckDNS name + token, iPhone (always-on profile) or Android (QR code) |
| Lockdown | banIP threat feeds (defaults are sized for 128 MB routers) |

It then writes `settings.env` (`chmod 600`, git-ignored), **validates** it, offers a read-only audit, and deploys:

```text
backup → VPN + kill switch → segmentation → DNS/ad blocking → phone VPN server → DuckDNS
→ hardening → monitoring → Wi-Fi-can't-admin → lockdown (auto-confirmed after a fresh SSH login proves you're not locked out)
```

Then it offers to set up your phone.

Prefer editing by hand? `cp settings.example.env settings.env`, edit, then `./deploy.sh --check && ./deploy.sh all`.

`deploy.sh` copies the scripts and your `settings.env` to the router's **RAM** (`/tmp`), runs the steps, then deletes them. A backup (`00-backup.sh`) runs automatically before any step that changes the router. Steps that restart networking run detached on the router, so a dropped SSH session can't leave a half-applied change. Settings are validated before anything is touched, so placeholders and invalid keys, IPs or passwords stop the run up front.

Run single steps any time: `./deploy.sh 03`, and do a dry run with `./deploy.sh -n all`.

| Step | Script | What it does |
|---|---|---|
| 00 | `00-backup.sh` | Backs up `/etc/config` plus a full sysupgrade archive to `/root/backup-<date>` |
| 01 | `01-vpn-killswitch.sh` | WireGuard VPN client, kill switch, no ISP DNS, no IPv6, watchdog |
| 02 | `02-segmentation.sh` | Guest / IoT / TV Wi-Fi + subnets + zones; pbr VPN bypass for IoT/TV |
| 03 | `03-dns-adblock.sh` | Forced DNS, DoT/DoH blocking, adblock-lean + HaGeZi lists |
| 04 | `04-wg-server.sh` | Phone → home WireGuard server (isolated like Guest), reply-routing fix, UDP 443 fallback |
| 05 | `05-phone-qr.sh` | Phone config as a QR code |
| 06 | `06-ddns-duckdns.sh` | DuckDNS name kept pointed at your **home** IP (not the VPN's) |
| 07 | `07-harden.sh` | SSH key-only, Wi-Fi PMF, no DHCP hostname to ISP, no UPnP |
| 08 | `08-monitoring.sh` | Persistent security log: new devices, auth failures, OOM, VPN restarts |
| 09 | `09-ios-always-on-profile.sh` | iPhone profile: always-on, all traffic, optional home-Wi-Fi exception |
| 10 | `10-wifi-no-admin.sh` | No Wi-Fi device (any network, including Main) can reach the router's admin: LuCI, SSH, ping. Only DHCP/DNS, plus the WireGuard port from Main Wi-Fi only. **Run from a wired PC.** |
| 11 | `11-lockdown.sh` | Ingress/egress lockdown: admin from one workstation only, router can't talk to the WAN except the VPN handshake, legacy protocols blocked outbound, banIP threat-intel on WAN **and** tunnel, OOM shield. 5-min auto-rollback. |
| – | `device-login.sh` | List, add or remove a device's own WireGuard login (second phone, tablet, travel router, lost phone) |
| – | `audit.sh` | Read-only report of everything above |

**SSH key:** step 07 turns password logins off. `setup.sh` installs your key first. If you skip `setup.sh`, add your public key under LuCI → System → Administration → SSH-Keys **before** step 07, or you'll lock yourself out of SSH (LuCI still works with the password).

**Prefer doing it by hand?** Every script runs standalone on the router: copy `scripts/`, `files/` and `settings.env` to `/tmp/privacy-router/`, then run `sh scripts/NN-*.sh`.

### Rollback

- One file: `cp /root/backup-<date>/config/<file> /etc/config/ && reload_config`
- Everything: `sysupgrade -r /root/backup-<date>/full.tar.gz && reboot`

Backups contain private keys and passwords. Copy them off the router and delete them there.

## Documentation

| Doc | What it covers |
|---|---|
| **[Start here](docs/00-start-here.md)** | **Beginner walkthrough: install OpenWrt, run setup, connect devices, check it works, recover if locked out** |
| [Topology](docs/topology.md) | Diagram of every network, its egress and what it can reach |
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

## Disclaimer

- **No warranty.** This project is provided "as is", without warranty of any kind (see [LICENSE](LICENSE)). You are responsible for what you run on your router. The authors aren't liable for lockouts, bricked devices, lost data, downtime, traffic leaks or any other damage.
- **No guarantee of privacy, anonymity or security.** A VPN moves trust from your ISP to your VPN provider; it doesn't make you anonymous. Leaks can still happen through misconfiguration, bugs or updates. IoT and TV traffic bypasses the VPN by design. Test your own setup ([06-verify](docs/06-verify.md)) and don't rely on this project where your safety depends on it.
- **Tested on one router model.** Other hardware or OpenWrt versions may behave differently. Back up first and know how to use failsafe mode.
- **Only use it on equipment and networks you own or have permission to manage**, and follow your local laws, your ISP's terms and your VPN provider's terms.
- **Not affiliated.** This is an independent project, not affiliated with or endorsed by OpenWrt, NordVPN, TP-Link, DuckDNS, WireGuard, HaGeZi, adblock-lean or any other project or company named here. Names and trademarks belong to their owners.

## License

MIT. Use at your own risk. Always back up your config first (`00-backup.sh`).

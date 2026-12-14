# 03 – DNS, ad and tracker blocking

Script: [`scripts/03-dns-adblock.sh`](../scripts/03-dns-adblock.sh)

## The DNS path

```
any device ──(port 53, any destination)──► DNAT to router dnsmasq
                                             ├─ blocked by adblock-lean? → NXDOMAIN
                                             └─ else → VPN provider DNS (through the tunnel)
```

Every zone (lan, guest, iot, tv, remote) has a `*-Force-DNS` redirect. A smart TV with `8.8.8.8` hardcoded still talks to your router without knowing it.

## Closing the bypasses

| Bypass | Blocked by |
|---|---|
| Plain DNS to another server | `Force-DNS` DNAT on port 53 |
| DNS-over-TLS / DNS-over-QUIC (853) | `Block-DoT-<zone>` reject rules |
| DNS-over-HTTPS by hostname (`dns.google`, `cloudflare-dns.com`, …) | `hagezi:doh` list (~3.6k resolver hostnames) |
| DNS-over-HTTPS by hardcoded IP (`https://1.1.1.1/dns-query`) | `Block-DoH-known-IPs` firewall rule (Cloudflare, Google, Quad9, AdGuard, OpenDNS, NextDNS, CleanBrowsing, ControlD) on 443 |
| Firefox's automatic DoH | `use-application-dns.net` blocked (the official canary domain) |

Limits: a determined app can use an unknown DoH server or a VPN. iCloud Private Relay also bypasses router DNS. Turn it off for your home Wi-Fi on iPhones (Settings → Wi-Fi → (i) → Limit IP Address Tracking / Private Relay), or block `mask.icloud.com` and `mask-h2.icloud.com` to force it off network-wide.

## adblock-lean

[adblock-lean](https://github.com/lynxthecat/adblock-lean) downloads lists, merges and deduplicates them, stores the result gzipped, and has dnsmasq load it directly. That's very light on RAM and flash compared to other OpenWrt ad blockers. It refreshes at 05:00 daily from cron.

### Choosing lists on a small router

Measured on a 128 MB router: dnsmasq used about 14.5 MB with ~240k entries, leaving about 3–6 MB of RAM available. Don't go much higher on 128 MB.

| List | Size | Notes |
|---|---|---|
| `hagezi:pro` | ~200k | Recommended base: ads, trackers, malware, low breakage |
| `hagezi:doh` | ~3.6k | Stops DoH bypass |
| `hagezi:native.roku` | ~50 | Roku / Roku TV telemetry |
| `hagezi:native.apple` | ~100 | Apple telemetry (doesn't break iCloud/App Store) |
| `hagezi:native.winoffice` | ~400 | Windows / Office telemetry |
| `hagezi:native.amazon` / `.samsung` / `.lgwebos` / `.xiaomi` | 200–500 | Add the ones matching your devices |
| `hagezi:pro.plus` | ~250k+ | More aggressive; 256 MB+ RAM |
| `hagezi:tif.mini` | ~125k | Threat intel; 256 MB+ RAM |

### Custom additions

`/etc/adblock-lean/blocklist` (one domain per line, subdomains included automatically):

```
doubleclick.net
googleadservices.com
googlesyndication.com
adservice.google.com
googletagservices.com
use-application-dns.net
imasdk.googleapis.com      # Google IMA video-ad SDK (may break some embedded video players)
c.amazon-adsystem.com      # Amazon header-bidding (apstag.js)
```

**Can I block `ads.js` / `pagead.js`?** Not at the router. Those are URL *paths*; with HTTPS the router only sees the domain (DNS + SNI), never the path. Blocking paths would need TLS interception (a MITM CA on every device), which weakens security. Instead:
- Block the domains that serve them. `pagead2.googlesyndication.com`, `securepubads.g.doubleclick.net`, `googletagservices.com`, `imasdk.googleapis.com` etc. are all blocked by the lists above.
- For first-party scripts (a site hosting its own `/ads.js`), use a browser content blocker such as **uBlock Origin** (Firefox, Chromium) or a Safari content blocker on iOS. Path rules like `||*/ads.js` and `/pagead.js` are in its default lists.

HaGeZi Pro **intentionally allows** `doubleclick.net` and `googleadservices.com`, because blocking them breaks clicks on "Sponsored" Google results and some shopping and coupon links. We block them anyway. If a link breaks, long-press it and copy the real URL, or remove the line.

To allow a domain, put it in `/etc/adblock-lean/allowlist` and run `service adblock-lean start`.

`/etc/adblock-lean/` is added to `/etc/sysupgrade.conf` so your lists survive firmware upgrades.

## Test

```sh
nslookup doubleclick.net 192.168.1.1     # NXDOMAIN = blocked
nslookup google.com 192.168.1.1          # resolves
curl -m5 https://1.1.1.1/dns-query       # fails = DoH-by-IP blocked
```
Clients cache DNS answers. If something still resolves right after a change, wait for the TTL or flush the client's cache.

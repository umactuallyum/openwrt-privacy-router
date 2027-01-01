# 04 – Phone VPN to home (WireGuard server)

Scripts: [`04-wg-server.sh`](../scripts/04-wg-server.sh), [`05-phone-qr.sh`](../scripts/05-phone-qr.sh), [`06-ddns-duckdns.sh`](../scripts/06-ddns-duckdns.sh)

With the WireGuard app on, your phone acts as if it's at home wherever it is. By default the phone tunnel is isolated like Guest: it gets internet through the VPN and DNS from the router, but can't reach the admin page or home devices (set `ISOLATE=0` to allow them). Its DNS goes through the ad blocker, and its internet leaves through the home VPN with the kill switch.

```
phone (cellular/hotel Wi-Fi) ══ WireGuard :51821 ══► router (192.168.40.1) ──► Main LAN
                                                        └══ commercial VPN ══► internet
```

Why WireGuard and not Tailscale: Tailscale needs ~20 MB+ of flash, and an 8 MB-flash router has about 4 MB free. WireGuard is already installed for the VPN client.

## Before you start

1. **CGNAT check.** Your router's WAN IP (`ubus call network.interface.wan status`) must be a public address. `100.64–127.x.x`, `10.x`, `172.16–31.x` and `192.168.x` mean your ISP shares the address (CGNAT) and inbound connections are impossible. The script checks this.
2. **Your real public IP.** From a network that bypasses the VPN (IoT or TV Wi-Fi), open https://ifconfig.me. From any other network you'll see the VPN's IP, not yours.

## Steps

1. `sh 04-wg-server.sh` creates the keys, interface `vpnserver` (192.168.40.1/24, UDP 51821), zone `remote` (→ lan, → vpn), the WAN port rule, DNS rules and the reply-routing fix.
2. `sh 06-ddns-duckdns.sh` creates a stable name for your home IP (below).
3. `sh 05-phone-qr.sh`. **Run it in your own terminal.** The QR code contains the phone's private key. Scan it in the official WireGuard app (+ → Scan from QR code).
4. Once the phone has connected, delete `/root/wg-server/phone.key`.
5. Test on **cellular** (Wi-Fi off): `https://192.168.1.1` loads, and https://ifconfig.me shows the VPN's IP.

## ⚠️ The trap: replies leaving through the VPN

The symptom: the tunnel works on home Wi-Fi but **nothing loads on cellular**. `wg show vpnserver` shows the phone's packets arriving, and `conntrack` shows the flow as `[UNREPLIED]` with the reply source set to the VPN address (`10.5.0.2`).

The cause: the router's own default route goes into the commercial VPN. The WireGuard server's replies to the phone's cellular IP follow that route and leave via the VPN, with the VPN's address as source. The phone expects replies from your home IP and drops them.

Fixes that **don't** work:
- A `pbr` policy on the output chain for `sport 51821`. The source address has already been chosen by the time pbr's mark is applied, so replies still carry the VPN source. pbr restarts also flush non-pbr rules in its priority range.

The fix that works (`files/etc/hotplug.d/iface/99-wgserver-wan`):
```sh
ip route replace default via <wan-gateway> dev wan table 151
ip rule add pref 100 ipproto udp sport 51821 lookup 151
```
The rule matches on the **first** route lookup, so the kernel picks the WAN address as source from the start. Priority 100 sits outside pbr's range, so restarting pbr doesn't remove it. The script runs on every WAN `ifup`, every 2 minutes from cron (self-healing), and is listed in `/etc/sysupgrade.conf`. After adding it, clear stale flows: `conntrack -D -p udp --orig-port-dst 51821`.

## Restrictive networks: UDP 443 fallback and MTU

Some hotel, airport and corporate Wi-Fi only allow web ports. By default `04-wg-server.sh` also forwards **UDP 443 → 51821** (`WG_ALT_PORT`). To the network it looks like QUIC/HTTP/3. If the tunnel won't connect somewhere, change the phone's Endpoint port to `443`. The reply-routing rule still matches, because the reply is routed before NAT rewrites the port back.

The server interface uses **MTU 1280** (`WG_MTU`). That avoids fragmentation on cellular and IPv6-only (464XLAT) carriers, which shows up as "connected but pages hang".

## DuckDNS: why and the gotcha

**Pick a random name** (e.g. `k7qz94xm2p`): anyone who knows it can look up your home IP.

Your ISP can change your home IP. DuckDNS gives it a fixed name (`yourname.duckdns.org`) that the router keeps updated.

**Gotcha:** if you create the name from a browser on your VPN-routed network, DuckDNS records the **VPN's** IP. Likewise, the ddns-scripts default ("check IP via a web service") also sees the VPN IP. The script sets `ip_source=network`, `ip_network=wan`, so the router reports the WAN interface address. It also needs `ca-bundle` and `cacert=/etc/ssl/certs/ca-certificates.crt` for HTTPS updates.

## Phone shows an IPv6 endpoint?

On IPv6-only mobile carriers (e.g. T-Mobile US), the phone's DNS turns your IPv4-only DuckDNS name into a synthesized address like `64:ff9b::cb00:7105` (NAT64/464XLAT; `cb00:7105` is the example IP 203.0.113.5 in hex). That's normal: the carrier translates it back, and the router sees ordinary IPv4.

## Split vs full tunnel

`AllowedIPs = 0.0.0.0/0` (default) sends everything home, giving you ad blocking and the home VPN everywhere. For home access only, set `FULL_TUNNEL=0` → `192.168.1.0/24, 192.168.40.0/24`.

## Always-on, all traffic, including Wi-Fi Calling (iPhone)

`scripts/09-ios-always-on-profile.sh` builds a configuration profile for the WireGuard app with:

| Setting | Effect |
|---|---|
| On-Demand: Connect | Tunnel comes up automatically on every network |
| `IncludeAllNetworks` | iOS-level kill switch: if the tunnel is down, nothing goes out |
| `ExcludeCellularServices = false` | **Wi-Fi Calling**, MMS and visual voicemail go *through* the tunnel. iOS excludes them by default |
| `ExcludeLocalNetworks = false` | Devices on hotel/café Wi-Fi can't talk to your phone outside the tunnel |
| `ExcludeAPNs = false` | Push notifications also go through the tunnel |
| `AllowedIPs = 0.0.0.0/0, ::/0` | IPv6 is captured too (and dropped at home), so nothing leaks over IPv6 |

Result: on public Wi-Fi, a Wi-Fi call goes phone → (WireGuard) → home router → (commercial VPN) → carrier. The hotel network sees only WireGuard packets to your home IP.

Caveats:
- **Cellular voice (VoLTE) isn't IP traffic to the internet** and can't be tunneled. Only *data* and *Wi-Fi Calling* can.
- **Captive portals** (hotel or airline login pages) can't load while `IncludeAllNetworks` is on. Delete the profile (or switch it off in Settings → VPN), log in, then turn it back on.
- Your carrier sees Wi-Fi Calls arriving from the VPN's country. Most carriers allow international Wi-Fi Calling, but the **emergency (911) address** comes from your saved E911 address, not your location.
- AirDrop, CarPlay and other device-to-device links stay local (`ExcludeDeviceCommunication` is left at the iOS default).
- This needs the 99-priority rule in `99-wgserver-wan`, because the always-on tunnel also connects while you're at home.

## More devices: one login each

Never share one login between two devices: they keep knocking each other offline. [`device-login.sh`](../scripts/device-login.sh) adds a login from the device's **public** key, so its private key never leaves it. Nobody else is disconnected.

```sh
ssh root@192.168.1.1 'sh -s list' < scripts/device-login.sh
ssh root@192.168.1.1 'sh -s add tablet 192.168.40.7 PUBLIC_KEY' < scripts/device-login.sh
```

## Travel router

A phone's own VPN can leak: iOS may send some Apple traffic outside it, and nothing protects you if it's switched off. A small travel router between your devices and a hotspot fixes both, because it forwards only into the tunnel:

```
your devices ))) travel router ══ WireGuard ══> hotspot phone → carrier → home router → commercial VPN
```

Give it its own login as above. Three things that cost us time:

- **Don't name its WireGuard interface `home`.** `ip link show home` reports success even when no such device exists, so netifd never creates it and logs `Cannot find device "home"`. Any other name, such as `wghome`, works.
- **Allow only WireGuard, DHCP, NTP and the one DNS lookup of your home name** out of the hotspot side. NTP matters: a Raspberry Pi has no clock battery, and WireGuard rejects handshakes from the past.
- **Keep its Ethernet port off your home network** if it runs its own DHCP server.

## Lost or replaced device

```sh
ssh root@192.168.1.1 'sh -s remove phone' < scripts/device-login.sh
```

Do this after wiping or replacing a phone too: the old key keeps working until you remove it.

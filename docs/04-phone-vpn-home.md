# 04 – Phone VPN to home (WireGuard server)

Scripts: [`04-wg-server.sh`](../scripts/04-wg-server.sh), [`05-phone-qr.sh`](../scripts/05-phone-qr.sh), [`06-ddns-duckdns.sh`](../scripts/06-ddns-duckdns.sh)

With the WireGuard app on, your phone acts as if it's at home wherever it is. It can reach the router's admin page (and the whole Main LAN if you set `LAN_ACCESS=1`), its DNS goes through the ad blocker, and its internet leaves through the home VPN with the kill switch.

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

## DuckDNS: why and the gotcha

Your ISP can change your home IP. DuckDNS gives it a fixed name (`yourname.duckdns.org`) that the router keeps updated.

**Gotcha:** if you create the name from a browser on your VPN-routed network, DuckDNS records the **VPN's** IP. Likewise, the ddns-scripts default ("check IP via a web service") also sees the VPN IP. The script sets `ip_source=network`, `ip_network=wan`, so the router reports the WAN interface address. It also needs `ca-bundle` and `cacert=/etc/ssl/certs/ca-certificates.crt` for HTTPS updates.

## Phone shows an IPv6 endpoint?

On IPv6-only mobile carriers (e.g. T-Mobile US), the phone's DNS turns your IPv4-only DuckDNS name into a synthesized address like `64:ff9b::cb00:7105` (NAT64/464XLAT; `cb00:7105` is the example IP 203.0.113.5 in hex). That's normal: the carrier translates it back, and the router sees ordinary IPv4.

## Split vs full tunnel

`AllowedIPs = 0.0.0.0/0` (default) sends everything home, giving you ad blocking and the home VPN everywhere. For home access only, set `FULL_TUNNEL=0` → `192.168.1.0/24, 192.168.40.0/24`.

## Wi-Fi Calling

Wi-Fi Calling only works on Wi-Fi, and the tunnel never affects normal cellular or VoLTE calls. On iPhone, Wi-Fi Calling bypasses the WireGuard tunnel automatically. If Wi-Fi Calling misbehaves on your *home* Wi-Fi because it exits via a foreign VPN server, add a pbr policy sending UDP 500 and 4500 from the LAN to `wan`. Those calls are IPsec-encrypted to your carrier anyway.

## Lost phone

Remove its peer: `uci delete network.@wireguard_vpnserver[N]; uci commit network; ifup vpnserver`.

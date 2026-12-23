# 02 – Network segmentation

Script: [`scripts/02-segmentation.sh`](../scripts/02-segmentation.sh)

## Layout

| Network | Bridge | Subnet | Wi-Fi isolation | Internet | Reaches router |
|---|---|---|---|---|---|
| Wired LAN | br-lan (all Ethernet ports) | 192.168.1.0/24 | no | VPN | everything (admin network) |
| Main Wi-Fi | br-wlan | 192.168.50.0/24 | no | VPN | DHCP + DNS + WireGuard port only |
| Guest | br-guest | 192.168.10.0/24 | yes | VPN | DHCP + DNS only |
| IoT | br-iot | 192.168.20.0/24 | yes | ISP direct | DHCP + DNS only |
| TV | br-tv | 192.168.30.0/24 | no (casting) | ISP direct | DHCP + DNS only |

Each network gets its own bridge (`bridge_empty=1` so it comes up without ports), static interface, DHCP pool, Wi-Fi AP and firewall zone. The zone has `input=REJECT` and `forward=REJECT`, and one rule allows UDP/TCP 53 and 67 to the router. No zone forwards to `lan`, so Guest, IoT and TV can never reach your PCs or the admin page.

## Why IoT and TV bypass the VPN

- Streaming apps (Netflix, Hulu, Roku channels…) often block VPN IP ranges.
- Smart-home cloud services sometimes break or get flagged from datacenter IPs.
- Bandwidth: the VPN costs CPU on a small router.

## How the bypass works (pbr)

The router's **main** default route points into the VPN. Without policy routing, IoT and TV traffic would go into the tunnel and then get rejected by the firewall (`iot → wan` is allowed, `iot → vpn` isn't). That fails safe, but they'd have no internet.

`pbr` marks packets from `192.168.20.0/24` and `192.168.30.0/24` and routes them through a `pbr_wan` table whose default route is the real WAN. With `strict_enforcement=1`, if the WAN is down they get nothing rather than falling back to some other path.

## Trade-offs to understand

- IoT and TV leave with your **real home IP**, and your ISP sees their DNS-resolved destinations. Their DNS lookups themselves still go through the router, the ad blocker and the VPN DNS.
- Anyone who cracks the IoT or TV Wi-Fi password gets internet that looks like *you*. Use 16+ random characters.
- Client isolation on IoT stops a compromised camera from attacking your plugs. Leave it off on TV if you cast from phones on the same network.

## Tip: use both radios

Many guides (and this script) put everything on the 2.4 GHz radio because IoT needs it. If your 5 GHz radio is idle, move Main (and TV) to it for much better speed:
`uci set wireless.default_radio1.network=lan; uci set wireless.default_radio1.ssid=...; uci set wireless.default_radio1.encryption=sae-mixed; uci set wireless.default_radio1.key=...; uci set wireless.default_radio1.disabled=0; uci commit wireless; wifi reload`

## Main Wi-Fi name and password (MAIN_SSID, MAIN_KEY)

A fresh OpenWrt install ships a Main network called `OpenWrt` with **no password**, on radios that are switched off. Step 02 switches radios on, so it first deals with every SSID on `lan`/`wlan`:

- `MAIN_SSID` and `MAIN_KEY` set: each one gets that name and password (`MAIN_ENC`, default `sae-mixed` = WPA2/WPA3) and its radio is enabled.
- Not set, and the network has a password: left exactly as it is.
- Not set, and the network has **no** password: it's turned off rather than left open.

`setup.sh` checks the router and only asks for a Main name and password when there isn't a protected one already.

## Main Wi-Fi split from the Ethernet ports (SPLIT_MAIN_WIFI=1)

By default OpenWrt bridges Main Wi-Fi and the LAN ports into one network (`br-lan`). Any Wi-Fi device, such as a guest's laptop someone gave the Main password to, or a compromised phone, can then reach every wired PC, NAS and printer, and the router's admin page.

With `SPLIT_MAIN_WIFI=1`, step 02 moves every SSID that was on `lan` to a new bridge `br-wlan`, subnet 192.168.50.0/24 and zone `wlan`:

- **Same controls as Main.** Internet only through the VPN (zone forwards only to `vpn`, so the kill switch applies), forced DNS, DoT/DoH blocking and ad blocking (step 03 includes `wlan`).
- **Not connected to the wired LAN.** There's no forwarding `wlan ↔ lan` in either direction.
- **No router admin.** Only DHCP, DNS and the WireGuard port. Manage the router from an Ethernet port. Step 10 adds a second, port-based layer for the same rule.
- DHCP reservations for Wi-Fi devices must move to 192.168.50.x.
- Run step 02 from a **wired** computer. Wi-Fi devices drop and reconnect with new addresses.

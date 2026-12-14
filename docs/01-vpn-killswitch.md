# 01 – Whole-home VPN with a kill switch

Script: [`scripts/01-vpn-killswitch.sh`](../scripts/01-vpn-killswitch.sh)

## What it builds

```
LAN device ──► router ══ WireGuard tunnel (interface "nordvpn", zone "vpn") ══► VPN server ──► internet
```

- A WireGuard **client** interface on the router, with `route_allowed_ips=1` and `0.0.0.0/0`, so the router's **main default route goes into the tunnel**. netifd automatically adds a host route to the VPN server through the WAN, so the tunnel can still reach its server.
- Firewall zone `vpn` (input DROP, masquerade, MSS clamping).
- `lan → vpn` forwarding, and **no** `lan → wan` forwarding.

## Why the firewall *is* the kill switch

A kill switch normally means "if the VPN drops, block traffic". Here no rule has to kick in, because there's never a path to the WAN in the first place:

| Zone | Allowed to forward to |
|---|---|
| lan | vpn only |
| guest | vpn only |
| remote (phone tunnel) | lan, vpn |
| iot / tv | wan (deliberate bypass) |

If the tunnel goes down, the `nordvpn` interface and its default route disappear, and packets from `lan` have no permitted destination, so fw4 rejects them. Nothing leaks to your ISP.

## Leak prevention

| Leak | Prevention |
|---|---|
| DNS to the ISP | `wan.peerdns=0`; dnsmasq `noresolv=1` with only the VPN provider's DNS servers, which are reached *through* the tunnel |
| IPv6 around an IPv4 tunnel | IPv6 off on WAN and LAN, `wan6` disabled, RA/DHCPv6 off, pbr `ipv6_enabled=0` |
| Clients using their own DNS | Forced DNS redirect, see [03](03-dns-adblock.md) |

## Watchdog

WireGuard has no "connected" state. If the server goes away, the interface stays up but passes nothing. `/root/vpn-watchdog.sh` runs every 2 minutes from cron and runs `ifup nordvpn` if the last handshake is older than 3 minutes.

## Getting NordVPN WireGuard (NordLynx) credentials

NordVPN doesn't hand out `.conf` files directly:

1. NordVPN dashboard → **Manual setup** → generate an **access token**.
2. Private key:
   `curl -s -u token:<TOKEN> https://api.nordvpn.com/v1/users/services/credentials` → `nordlynx_private_key`
3. Server:
   `curl -s "https://api.nordvpn.com/v1/servers/recommendations?filters\[servers_technologies\]\[identifier\]=wireguard_udp&limit=1"`
   → `station` is the endpoint IP. The server public key is in `technologies[] → metadata[] → value`.
4. Address `10.5.0.2`, port `51820`, DNS `103.86.96.100` and `103.86.99.100`.

Any other WireGuard provider (Mullvad, Proton, IVPN…) gives you a `.conf`. Copy the values from it.

**Treat the private key like a password.** It's stored in `/etc/config/network`, and it ends up in every backup.

## MTU

`1380` avoids fragmentation issues on most links. Clients will see TCP MSS around 1340, which is a handy sign that a tunnel is in the path.

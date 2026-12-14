# 06 – Verify and test

Run `sh scripts/audit.sh` on the router for a one-shot report. Then check from devices:

| Test | Where | Expected |
|---|---|---|
| https://ifconfig.me | Main or Guest device | VPN provider IP, **not** your home IP |
| https://ifconfig.me | IoT or TV device | Your home IP |
| Kill switch | `ifdown nordvpn` on router, then browse from Main | Nothing loads (then `ifup nordvpn`) |
| DNS leak | https://dnsleaktest.com (extended) on Main | Only VPN provider resolvers |
| IPv6 leak | https://test-ipv6.com | "No IPv6", no home IPv6 address |
| Ad blocking | `nslookup doubleclick.net` | NXDOMAIN |
| DoH bypass | `curl -m5 https://1.1.1.1/dns-query` | Fails / refused |
| Segmentation | From Guest/IoT/TV: `ping 192.168.1.1`, open `https://192.168.1.1` | Fails |
| Phone tunnel | Phone on **cellular**, tunnel on: open `https://192.168.1.1`, then ifconfig.me | Router page loads, VPN IP |
| Exposure | From outside (phone on cellular, tunnel off), port scan your home IP | Nothing open (UDP 51821 stays silent) |
| Handshakes | `wg show` | Recent `latest handshake` on both interfaces |

## "Wireshark shows my traffic unencrypted!"

That's expected, and it's the most common confusion. The VPN runs **on the router**:

```
PC ──cable/Wi-Fi (not VPN-encrypted)──► router ══VPN (encrypted)══► VPN server ──► internet
```

A capture on your PC's NIC or the LAN cable shows:
- Plain DNS queries to the router (readable site names).
- TLS handshakes with readable site names (SNI). The HTTPS content itself stays encrypted.
- Plain HTTP fully readable (rare now).

Your **ISP** only sees encrypted WireGuard packets to one VPN server IP. To verify *that*, capture on the router's WAN port:
```sh
apk add tcpdump   # or opkg install tcpdump
tcpdump -ni wan -c 50 'not port 51820 and not arp'
```
With a working kill switch, you'll see almost nothing except DHCP, plus IoT/TV traffic (by design).

To protect the LAN hop too: use DoH in the browser (only if you remove the DoH blocking), run the VPN on the device itself, or treat your LAN as trusted and keep untrusted devices on Guest/IoT.

### Qubes OS note
In Qubes, `tcpdump`/Wireshark in an app qube sees traffic *before* it reaches `sys-net`. Capture in `sys-net` on the physical NIC to see what actually goes on the wire.

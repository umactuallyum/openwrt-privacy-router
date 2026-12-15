# Topology

What `./deploy.sh all` builds (default addresses). Green = internet only through the VPN (kill switch). Amber = direct ISP (VPN bypass, for streaming/IoT that block VPNs).

```mermaid
flowchart TB
    NET((Internet))
    subgraph ISP["ISP / modem"]
        WAN["WAN port<br/>public IP (DuckDNS name)<br/>inbound: UDP 51821 + UDP 443 → WireGuard only"]
    end
    VPN["Commercial VPN<br/>WireGuard client 'nordvpn'<br/>exit IP ≠ home IP"]

    subgraph R["OpenWrt router (fw4 / nftables)"]
        FW["Zones: default forward DROP<br/>no zone → zone forwarding<br/>kill switch = no lan/wlan/guest/remote → wan"]
        DNS["dnsmasq (noresolv → VPN DNS)<br/>adblock-lean ~240k domains<br/>port 53 forced, DoT 853 + DoH IPs blocked"]
        PBR["pbr: IoT + TV → WAN"]
        TAG["bridge hook: Wi-Fi frames tagged<br/>→ no router admin from any SSID"]
    end

    LAN["Wired LAN — Ethernet ports<br/>192.168.1.0/24<br/>ADMIN network (SSH key-only, LuCI HTTPS)"]
    WLAN["Main Wi-Fi<br/>192.168.50.0/24<br/>DHCP/DNS/WG only to router"]
    GUEST["Guest Wi-Fi<br/>192.168.10.0/24<br/>client isolation"]
    IOT["IoT Wi-Fi<br/>192.168.20.0/24<br/>client isolation, WPA2"]
    TV["TV Wi-Fi<br/>192.168.30.0/24"]
    PHONE["Phone tunnel (WireGuard server)<br/>192.168.40.0/24<br/>DNS only to router"]
    CELL["Phone on cellular / public Wi-Fi<br/>iOS always-on profile"]

    LAN & WLAN & GUEST & PHONE --> R
    IOT & TV --> R
    R ==>|"encrypted tunnel"| VPN ==> NET
    R -->|"pbr bypass"| WAN --> NET
    CELL -.->|"WireGuard UDP 51821 / 443"| WAN

    classDef vpn fill:#e3f4e8,stroke:#2e7d4f;
    classDef direct fill:#fdf0d9,stroke:#b7791f;
    class LAN,WLAN,GUEST,PHONE,VPN vpn;
    class IOT,TV,WAN direct;
```

| Network | Subnet | Egress | Router access | Reaches other networks |
|---|---|---|---|---|
| Wired LAN | 192.168.1.0/24 | VPN | Full (admin) | No |
| Main Wi-Fi | 192.168.50.0/24 | VPN | DHCP, DNS, WG port | No |
| Guest | 192.168.10.0/24 | VPN | DHCP, DNS | No (clients isolated) |
| IoT | 192.168.20.0/24 | ISP | DHCP, DNS | No (clients isolated) |
| TV | 192.168.30.0/24 | ISP | DHCP, DNS | No |
| Phone tunnel | 192.168.40.0/24 | VPN | DNS | No |

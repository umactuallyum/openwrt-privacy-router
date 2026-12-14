# Troubleshooting (real problems we hit)

### Phone tunnel works on home Wi-Fi, nothing loads on cellular
The router sent the WireGuard replies out through the commercial VPN. See "The trap" in [04](04-phone-vpn-home.md). Check:
```sh
ip rule | grep sport            # expect: 100: from all ipproto udp sport 51821 lookup 151
grep 51821 /proc/net/nf_conntrack   # [UNREPLIED] with src=10.5.x.x = broken
sh /etc/hotplug.d/iface/99-wgserver-wan; conntrack -D -p udp --orig-port-dst 51821
```
Then toggle the tunnel on the phone.

### Restarting pbr broke the phone tunnel
pbr flushes ip rules in its own priority range (around 29990–30000). Keep custom rules at a low priority (we use 100). The cron entry re-adds the rule within 2 minutes anyway.

### DuckDNS points to the VPN's IP
You created the name from a VPN-routed browser, or ddns uses a web IP check. Set `ip_source=network`, `ip_network=wan`. If the log says `No valid certificate file`, install `ca-bundle` and set `cacert=/etc/ssl/certs/ca-certificates.crt`.

### SSH refused connections after changing dropbear settings
The restart got cut off when the SSH session that ran it closed. Use LuCI → System → Startup → dropbear → Start (or Restart). Run restarts detached: `( sleep 2; /etc/init.d/dropbear restart ) </dev/null >/dev/null 2>&1 &`.

### A blocked domain still resolves on a client
Client-side or OS DNS cache (Qubes `sys-net`, systemd-resolved, browsers). Wait for the TTL or flush it. Test against the router directly: `nslookup domain 192.168.1.1`.

### A site broke after enabling the ad blocker
```sh
echo broken-domain.com >> /etc/adblock-lean/allowlist && service adblock-lean start
```
Find the culprit with `logread -f` after temporarily setting `option logqueries '1'` in dnsmasq. Turn it back off afterward.

### adblock-lean fails or the router runs out of RAM
Use smaller lists (`hagezi:light`), lower `max_blocklist_file_size_KB`, or keep `unload_blocklist_before_update=auto`. Check `free`: under ~2 MB available is too tight.

### Running remote commands over SSH: quoting bites
An apostrophe inside a `ssh router '...'` command (even in a comment) ends the quoted string, and the rest runs on **your PC**. Write scripts to a file and pipe them in instead: `ssh router 'sh -s' < script.sh`.

### Streaming app on the TV says "VPN detected"
Confirm the TV is on the TV network and that the pbr policy exists (`/etc/init.d/pbr status`). From the TV network, ifconfig.me should show your home IP.

### Phone tunnel works on cellular but not on home Wi-Fi
The WAN reply rule (priority 100) also caught replies to the phone's LAN address and sent them out the WAN. Add the LAN exception, which the current `99-wgserver-wan` already does:
`ip rule add pref 99 to 192.168.0.0/16 ipproto udp sport 51821 lookup main`

### All networks blip for ~5 s when the VPN reconnects
pbr briefly pauses forwarding while it rebuilds routing tables on every interface change, IoT and TV included. That's expected.

### Image Builder / ASU fails with `openwrt:section (no such package)`
That's an upstream packaging issue in the release's package indexes, not your package list (it affects stock builds too). Wait for a fixed point release, and don't flash a stock image and plan to `apk add` afterwards, because the same index problem can leave you without WireGuard or pbr, and therefore without internet behind the kill switch.

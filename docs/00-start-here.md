# Start here: a beginner's walkthrough

No networking experience needed. Follow the steps in order. Plan on about an hour, most of it in step 2.

If a word is unfamiliar, check the [glossary](#glossary) at the bottom.

---

## What you need

| Item | Notes |
|---|---|
| **A router that can run OpenWrt** | Look up your exact model and version (on the sticker under the router, e.g. "Archer AX21 **v4**") in the [OpenWrt Table of Hardware](https://openwrt.org/toh/start). You want **128 MB RAM or more** and **16 MB flash or more** if you can choose. This project was built on a TP-Link Archer AX21 v4. Buying a router for this? Pick one the Table of Hardware lists as supported on the current release. |
| **A computer with an Ethernet port** (or a USB-Ethernet adapter) and an **Ethernet cable** | Linux, macOS, or Windows 10/11. Wi-Fi is not enough: the setup turns off router admin over Wi-Fi. |
| **A WireGuard VPN subscription** | NordVPN is the easiest (setup fetches everything for you). Any provider that gives you a WireGuard `.conf` file also works (Mullvad, Proton VPN, IVPN, ...). |
| *(optional)* A free [DuckDNS](https://www.duckdns.org) account | Only if you want your phone to tunnel back home. |
| Your modem/ISP connection | The router's **WAN** (internet) port plugs into your modem. |

---

## Step 1: Get a terminal on your computer

You type commands in a **terminal**. Copy and paste them exactly.

- **macOS:** open *Terminal* (Applications → Utilities). Everything needed is built in.
- **Linux:** open your terminal app. If `git` is missing: `sudo apt install git` (Ubuntu/Debian) or `sudo dnf install git` (Fedora).
- **Windows 10/11:** install WSL (Windows Subsystem for Linux):
  1. Right-click *Start* → *Terminal (Admin)* and run: `wsl --install`
  2. Restart, then open **Ubuntu** from the Start menu and choose a username and password.
  3. Run **all** commands below inside that Ubuntu window, not in PowerShell.
  4. In Ubuntu: `sudo apt update && sudo apt install -y git openssh-client curl`

Check it works: `ssh -V` should print a version number.

---

## Step 2: Install OpenWrt on the router

This replaces the router's original software. It's the only step that can damage ("brick") a router if done wrong, so **follow your router's own OpenWrt page exactly**.

1. Open the [OpenWrt Firmware Selector](https://firmware-selector.openwrt.org/) and type your model **and version**.
2. Read the model's wiki page linked there. It says whether to use the **factory** image (first install, from the original firmware) or **sysupgrade** (when OpenWrt is already installed).
3. **Recommended:** before downloading, click *Customize installed packages* and add these to the list, so the router never needs to download them later:
   ```
   wireguard-tools kmod-wireguard luci-proto-wireguard pbr luci-app-pbr ddns-scripts luci-app-ddns ca-bundle qrencode kmod-nft-bridge banip luci-app-banip
   ```
   Then click *Request build*. If the build fails, use the standard image; the scripts install what's missing.
4. Upload the image through the original router's *Firmware Upgrade* page (or as the wiki describes). **Don't unplug the power while it flashes.**
5. When it reboots, plug your computer into one of the router's **LAN** ports (not WAN) and open <http://192.168.1.1>. You should see the OpenWrt login page (*LuCI*).
6. Log in as `root` with an empty password, and set a **strong password** when it asks (System → Administration). Write it down.
7. Plug the router's **WAN** port into your modem. Under *Network → Interfaces* the **wan** interface should get an address within a minute.

A fresh OpenWrt has **Wi-Fi switched off**. That's normal: the setup creates your Wi-Fi networks for you.

---

## Step 3: Get your VPN details ready

- **NordVPN:** log in at nordaccount.com → *NordVPN* → *Manual setup* → **Generate new token**. Copy the token. That's all; setup fetches the keys and the nearest server.
- **Other providers:** in your provider's account page, generate a **WireGuard configuration file** (`.conf`) for a server near you and download it. Remember where you saved it. *(WSL users: Windows' Downloads folder is `/mnt/c/Users/<your Windows name>/Downloads/` inside Ubuntu.)*

*(Optional, phone tunnel)* sign in at [duckdns.org](https://www.duckdns.org), add a domain with a **random** name (setup suggests one), and copy your **token**.

---

## Step 4: Download this project

In the terminal:

```sh
git clone https://github.com/<owner>/openwrt-privacy-router.git
cd openwrt-privacy-router
```

If the repository is private, sign in first with `gh auth login` ([GitHub CLI](https://cli.github.com)), then `gh repo clone <owner>/openwrt-privacy-router`. Or download the ZIP from the GitHub page (*Code → Download ZIP*), unzip it and `cd` into the folder.

---

## Step 5: Run the guided setup

Your computer must be **plugged into a LAN port** of the router.

```sh
./setup.sh
```

It asks questions; **press Enter to accept the suggestion in [brackets]**. In order:

1. **Router address**: press Enter (`192.168.1.1`).
2. **SSH key**: answer `y` to create one and `y` to install it. Type the router password from step 2 once when asked. After this, your computer logs in to the router with the key, no password.
3. **VPN**: choose `1` and paste your NordVPN token, or `2` and type the path to your `.conf` file.
4. **Wi-Fi**: if the router has no Main Wi-Fi yet, it asks for a name and password for your **everyday** network. Then Guest, IoT (smart plugs, cameras) and TV (streaming). Press Enter at a password prompt to have a strong one generated. **Write the generated passwords down**, they're shown once at the end (and saved in `settings.env`).
5. **Ad blocking**: Enter for *Standard* is right for most routers.
6. **Phone VPN**: answer `n` if you don't want it. You can add it later by re-running `./setup.sh`.
7. **Lockdown**: press Enter.

It then checks your answers, offers a read-only check of the router (say `y`), and asks to deploy. Say `y`.

Deploying takes 5-15 minutes. Wi-Fi drops and comes back a few times. **Leave the cable plugged in and the terminal open** until it prints `Done.`

---

## Step 6: Connect your devices

| Network | Put on it |
|---|---|
| **Main** (your everyday name) | Phones, laptops, tablets |
| **Guest** | Visitors' devices |
| **IoT** | Smart plugs, cameras, speakers, appliances |
| **TV** | Smart TVs, Roku, Fire TV, game consoles (streaming services often block VPNs) |

Forget the old network on each device and join the new one.

## Step 7: Check that it works

- On a phone on **Main** Wi-Fi, open <https://ifconfig.me>. The address should be your **VPN's**, not your home one.
- On a device on **TV**, the same page shows your **home** address. That's intended.
- Visit a site full of ads: most ads should be gone.
- Full checklist: [06 – Verify and test](06-verify.md).
- Any time: `./deploy.sh audit` (read-only, changes nothing).

---

## Afterwards: things to know

- **Manage the router only from the wired computer you set it up from.** Wi-Fi devices (even on Main) can no longer open the router's admin page. That's a security feature.
- **If the VPN goes down, Main/Guest have no internet** (the kill switch). IoT and TV keep working. Usually it reconnects by itself within a few minutes; if not, see [Troubleshooting](troubleshooting.md) or switch server by re-running `./setup.sh`.
- **Changing a setting**: re-run `./setup.sh` (your previous answers are the defaults), or edit `settings.env` and run `./deploy.sh all`.
- **Keep `settings.env` private.** It contains your VPN key and Wi-Fi passwords. Never upload it.
- **Updates**: check [openwrt.org](https://openwrt.org) for new releases every few months. Upgrade with a **sysupgrade** image that includes the packages from step 2, then run `./deploy.sh all` again.

## If something goes wrong

| Problem | What to do |
|---|---|
| `Permission denied` or `Connection refused` from ssh | Check the cable is in a **LAN** port and that <http://192.168.1.1> opens. Re-run `./setup.sh` and let it install the key again. |
| A step failed during deploy | Read the message above `failed`. Fix it (often a typo in a setting) and run `./deploy.sh all` again; it's safe to repeat. |
| No internet on Main/Guest | The VPN isn't connected. Check your subscription and VPN details, then re-run `./setup.sh` → choose a VPN option again. |
| Undo one change | Every run makes a backup first: see *Rollback* in the [README](../README.md#rollback). |
| **Locked out completely** | Use OpenWrt's **failsafe mode**: power the router off, power it on, and as soon as a light starts blinking, press the **reset** button repeatedly for a few seconds. Set your computer's Ethernet to the fixed address `192.168.1.2`, then `ssh root@192.168.1.1` (no password). Run `firstboot && reboot now` to wipe back to a fresh OpenWrt, and start again at step 2.5. The exact button timing differs per model; see [OpenWrt failsafe mode](https://openwrt.org/docs/guide-user/troubleshooting/failsafe_and_factory_reset). |

---

## Glossary

- **OpenWrt**: free, open-source router software that replaces the manufacturer's.
- **LuCI**: OpenWrt's web admin page at <http://192.168.1.1>.
- **SSH**: a secure way to type commands on the router from your computer. The setup uses it for you.
- **SSH key**: a pair of files on your computer that replaces the router password for SSH logins.
- **VPN / WireGuard**: an encrypted tunnel to your VPN provider. Websites see the VPN's address instead of your home address. WireGuard is the fast, modern VPN protocol used here.
- **Kill switch**: if the VPN drops, traffic stops instead of leaking out unprotected.
- **WAN / LAN**: WAN is the port to your modem (the internet). LAN ports are for your devices.
- **SSID**: a Wi-Fi network's name.
- **`_nomap`**: ending a Wi-Fi name with this tells Google not to add it to its location map.
- **DNS**: the internet's phone book (turns names like `example.com` into addresses). The router does it for every device and drops ad and tracker names.
- **DuckDNS**: a free service that gives your home a name your phone can find, even when your home address changes.
- **Terminal**: the text window where you type commands.

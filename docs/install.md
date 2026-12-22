# Installation

English | [繁體中文](install.zh-TW.md)

For the **RBE971 router only**, firmware V12.1.11.24_5.4.17. Never upload the image to a
satellite. Read the warnings in the [README](../README.md#read-this-first) first.

## 1. Build the stock + SSH image

### Windows: one click

1. Download this repository (Code > Download ZIP) and unzip it.
2. Download firmware V12.1.11.24 from NETGEAR's support site, unzip it, and put
   `RBE971-V12.1.11.24_5.4.17.chk` in the same folder as `build.cmd`.
3. Double-click **`build.cmd`**.

It first checks your PC and lists what is missing. **Nothing is installed until you type `Y`.**
After installing, it checks again and builds only when everything is there.

| Needed | How it is installed if missing |
|---|---|
| Windows 10 2004 or later, 64-bit; 2 GB free | You have to provide this |
| Stock firmware file, checked by SHA-256 | You have to download it |
| Python 3.9 or later | `winget`, for the current user |
| OpenSSH client | Windows feature, asks for administrator consent |
| WSL with Ubuntu | `wsl --install -d Ubuntu`, asks for administrator consent |
| squashfs-tools in Ubuntu | `sudo apt-get install`, asks for your Ubuntu password |

If WSL was just installed, Windows may need a restart. Open Ubuntu once from the Start menu,
create your account, then run `build.cmd` again.

The build creates an SSH key if you have none at `%USERPROFILE%\.ssh\orbi_ed25519`, compares
the result with stock file by file, and writes
`build-out\RBE971-STOCKSSH-V12.1.11.24.chk` only if every check passes. It never touches the
router. The file contains your public key and NETGEAR firmware: do not share it. Continue with
[Flash it](#2-flash-it).

To check your PC without installing or building, run this in PowerShell:

```powershell
.\build.cmd -CheckOnly
```

### By hand, or on Linux

You need Windows with WSL (Ubuntu) or a Linux PC, Python 3.9 or later, and `squashfs-tools`
(`sudo apt install squashfs-tools`). On Linux, run every command in the same shell and use
`python3`.

Download the firmware from NETGEAR's support site and put
`RBE971-V12.1.11.24_5.4.17.chk` in the root of this repository.

Create a key and copy the **public** half into the overlay (PowerShell):

```powershell
ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\orbi_ed25519
New-Item -ItemType Directory -Force overlay-ssh\etc\dropbear, overlay-ssh\root\.ssh
Copy-Item $env:USERPROFILE\.ssh\orbi_ed25519.pub overlay-ssh\etc\dropbear\authorized_keys
Copy-Item $env:USERPROFILE\.ssh\orbi_ed25519.pub overlay-ssh\root\.ssh\authorized_keys
```

Unpack the firmware:

```powershell
python -I tools/chk_fit.py RBE971-V12.1.11.24_5.4.17.chk extract-v12/fit
```

Rebuild the root filesystem and compare it with stock (WSL):

```bash
bash tools/wsl-build-image.sh
ORBI_IMG=$PWD/build-out/rootfs-stockssh-v12.sqfs bash tools/wsl-verify-image.sh
```

The comparison must list only the files from `overlay-ssh/`. Then pack and check the image:

```powershell
python -I tools/pad_rootfs.py build-out/rootfs-stockssh-v12.sqfs build-out/rootfs-stockssh-v12.img
python -I tools/repack.py RBE971-V12.1.11.24_5.4.17.chk build-out/RBE971-STOCKSSH-v12.1.11.24.chk rootfs=build-out/rootfs-stockssh-v12.img
python -I tools/check_image.py RBE971-V12.1.11.24_5.4.17.chk build-out/RBE971-STOCKSSH-v12.1.11.24.chk
```

The last line must start with `OK`. If anything fails, stop.

## 2. Flash it

1. Save a settings backup. It contains passwords, so keep it private.
2. Run stock V12.1.11.24 first and make sure everything works.
3. Turn off automatic firmware updates.
4. From a **wired** computer: ADVANCED > Administration > Firmware Update > Manual Update.
   Choose your image for the router only.
5. Do not cut the power until the router is back.

## 3. Connect

```powershell
ssh -i $env:USERPROFILE\.ssh\orbi_ed25519 -p 2222 root@10.0.0.1
```

`10.0.0.1` is the address used throughout this guide; replace it if yours differs. If port
2222 does not answer, try 22022.

## 4. Install the add-ons

The settings area is shared by both firmware slots and survives firmware updates, so try
each part from `/tmp` before installing it.

**Admin UI**

```powershell
python -I tools/build_skin.py
scp -O -P 2222 -i $env:USERPROFILE\.ssh\orbi_ed25519 build-out/orbi-skin-v2.tar.gz root@10.0.0.1:/tmp/
```

On the router:

```sh
mkdir -p /tmp/orbi-skin && tar xzf /tmp/orbi-skin-v2.tar.gz -C /tmp/orbi-skin
sh /tmp/orbi-skin/orbi-skin.sh on         # try it; a reboot undoes this
sh /tmp/orbi-skin/orbi-skin.sh install    # keep it across reboots
```

**Traffic monitor, IoT isolation, IPv6 filter**

```powershell
scp -O -P 2222 -i $env:USERPROFILE\.ssh\orbi_ed25519 tools/router/orbi-traffic.sh tools/router/orbi-iotwall.sh tools/router/orbi-wan6.sh root@10.0.0.1:/tmp/
```

On the router, for the parts you want:

```sh
sh /tmp/orbi-traffic.sh start      # then: install
sh /tmp/orbi-iotwall.sh on         # then: install
sh /tmp/orbi-wan6.sh on            # then: install
```

`install` only sets up the start at boot. For the traffic monitor, switch to the installed
copy so that history goes to flash:

```sh
sh /tmp/orbi-traffic.sh stop
sh /tmp/orbi-traffic.sh install
sh /etc/orbi-traffic/orbi-traffic.sh start
```

The traffic page needs both the admin UI and the collector.

## 5. Undo

```sh
sh /etc/orbi-skin/orbi-skin.sh off;       sh /etc/orbi-skin/orbi-skin.sh uninstall
sh /etc/orbi-traffic/orbi-traffic.sh stop; sh /etc/orbi-traffic/orbi-traffic.sh uninstall
sh /etc/orbi-iotwall/orbi-iotwall.sh off; sh /etc/orbi-iotwall/orbi-iotwall.sh uninstall
sh /etc/orbi-wan6/orbi-wan6.sh off;       sh /etc/orbi-wan6/orbi-wan6.sh uninstall
```

Remove the add-ons **before** going back to stock firmware, which has no SSH. Then upload the
stock `.chk` through the same web page.

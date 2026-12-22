# Perigee

English | [繁體中文](README.zh-TW.md)

Perigee is a set of tools and add-ons for the NETGEAR Orbi **RBE971** router: a cleaner admin UI, per-device
traffic monitoring, IoT isolation, and a pipeline that adds key-only SSH to your own copy of
the stock firmware. (The perigee is the point of an orbit closest to Earth.)

![Per-device traffic page, made-up data](docs/images/traffic.png)

> **Unofficial.** Not affiliated with or endorsed by NETGEAR. This repository contains no
> NETGEAR firmware and no prebuilt images: you download the firmware from NETGEAR and build
> locally.

## Read this first

- **You can brick your router.** Developed and used on one RBE971 with firmware
  **V12.1.11.24_5.4.17**. Other models and versions are untested.
- **No proven recovery path.** On that unit nmrpflash got no answer, and there was no sign of
  automatic fallback after a failed boot. The remaining option is a serial console.
- Flashing modified firmware may affect your warranty.
- The panels this project adds to the admin UI are in **Traditional Chinese only** for now.
  Translations are welcome.

## What is inside

| Feature | Files | Status |
|---|---|---|
| Restyled admin UI, session countdown, attached-devices view | `skin/` | In use on the router |
| Per-device traffic: hour / day / month, alerts | `tools/router/orbi-traffic.sh`, `skin/page-traffic_meter*.html` | In use on the router |
| IoT WiFi isolation from the main LAN | `tools/router/orbi-iotwall.sh` | In use on the router |
| Block IPv6 access to the router itself from the WAN port | `tools/router/orbi-wan6.sh` | In use on the router |
| Stop / start NETGEAR Armor | `tools/router/orbi-armor.sh`, `skin/orbi-ctl.sh` | In use on the router |
| Quick guest / IoT switch and rename | `skin/page-ADVANCED_home2.html` | Installed; no real change applied yet |
| Read-only reports: WiFi, performance, exposure, processes | `tools/router/orbi-*-{survey,check,exposure,inventory}.sh` | Run on the router |
| Unpack / rebuild firmware, add SSH | `build.cmd`, `tools/*.py`, `tools/wsl-*.sh`, `overlay-ssh/` | The SSH image boots on the router |
| Boot-time WiFi / mesh tuning hooks | `overlay/` | Experimental, never run on hardware |

## Getting started

1. [Build the stock + SSH image and flash it](docs/install.md#1-build-the-stock--ssh-image).
   On Windows, put the stock firmware next to `build.cmd` and double-click it: it checks your
   PC, lists what is missing, installs it after you agree, then builds.
2. [Install the add-ons over SSH](docs/install.md#4-install-the-add-ons)

Everything can be tried from `/tmp` first; a reboot then undoes it. See
[Features](docs/features.md) for how each part works and its limits, and
[Firmware parameters](docs/firmware-parameters.md) for settings the stock UI does not show.

## Security and privacy

- SSH accepts keys only and listens on the LAN address only.
- The add-ons open no port and contact no outside server. The one exception is
  `orbi-perf-check.sh`, which pings 1.1.1.1 and looks up `example.*` (use `noping` to skip).
- Traffic history stays on the router. Outside addresses are held in memory for the current
  hour to count them, and are never written to storage.
- Before posting output in an issue, remove passwords, network names, MAC addresses, public
  IPs and device names. **Never post a settings backup or your private key.**

## Contributing

Issues and pull requests are welcome, especially UI translations, reports from other
firmware versions, and recovery methods. State your model and firmware version, and run the
relevant test in `tools/` ([Development](docs/development.md)). Do not submit NETGEAR
firmware, web pages or binaries.

## License

[MIT](LICENSE) for the code in this repository. NETGEAR and Orbi are trademarks of NETGEAR,
Inc. The firmware you download, and Dropbear and dnsmasq if you build them, keep their own
licenses.

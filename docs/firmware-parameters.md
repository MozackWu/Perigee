# Orbi RBE971 — firmware parameters the stock UI does not show

> Read from an unpacked **V9.12.3.3** image. The rest of this project targets V12.1.11.24,
> where names and defaults may differ: check on your own router first. Most of these have not
> been tried on a device.

A catalog of knobs the firmware **supports** but the stock Orbi web UI (450 `.htm`
pages, yet only a thin slice of the config system) either hides or locks. Sourced
from the unpacked rootfs (`etc/config/*`, the QCA Wi-Fi tooling, and
the NVRAM store). Values shown are the **stock defaults** found in the image.

## Where config actually lives (read this first)

Three overlapping stores, in rough order of authority on this box:

1. **NVRAM** (`nvram get/set/commit`, `libntgrnvram.so`) — NETGEAR's master store.
   The UI reads/writes this via `genie.cgi`. On boot, apply scripts regenerate
   parts of UCI *from* NVRAM.
2. **UCI** (`/etc/config/*`, `uci get/set/commit`) — OpenWrt-style. `wireless.init`,
   `repacd`, `network`, etc. Some files are authoritative, some are regenerated.
3. **Runtime Wi-Fi** (`cfg80211tool <vap> <cmd> <val>`) — live radio knobs, not
   persisted unless written back into a config/boot script.

> ⚠️ **Caveat:** because NETGEAR's apply path can rewrite UCI from NVRAM at boot,
> a `uci set` that works live may be reverted on reboot. The durable way to make a
> change stick is usually to set it in NVRAM **and/or** bake it into the rootfs /
> a boot hook (`/etc/rc.local`, an init script). Verify persistence across a reboot
> before trusting any single store. This is exactly what the repack pipeline is for.

---

## 1. Wi-Fi radio / RF  (`etc/config/wireless.init`, `cfg80211tool`)

The UI gives you SSID, band on/off, a channel picker and little else. The radios
expose far more:

| Knob | Where | Stock | What it does |
|---|---|---|---|
| `htmode` | wireless.init per wifi-device | `EHT320`(6G) / `EHT160`(5G) / `EHT40+`(2G) | Channel width incl. **320 MHz** on 6 GHz. Force a width instead of auto. |
| `mloenabled` | wireless.init | `1` on wifi1/wifi3 | **Multi-Link Operation** (Wi-Fi 7) per radio. |
| `dbdc_enable` | wireless.init | `0` | Dual-band-dual-concurrent split of a radio. |
| `channel` | wireless.init | `auto` / fixed | Lock a specific channel (incl. 6 GHz PSC). |
| `country` / `regdomain` | wireless.init | `US4` / commented | Regulatory domain — governs allowed channels & **tx power ceiling**. Set by law where you live; do not change it to exceed local limits. |
| `setNxtRadarFreq` | wireless.init | `5745` | DFS post-radar fallback frequency. |
| `rts` / `frag` | NVRAM `*.rts` / `*.frag` | `64` / `2346` | RTS and fragmentation thresholds. |
| `hidden` | wireless.init per iface | `0` | Hide SSID. |
| `sae` / `sae_pwe` / `encryption` | wireless.init | `psk2+ccmp`, `sae 1` | WPA3-SAE / transition-mode tuning per VAP. |
| `en_6g_sec_comp` | wireless.init | — | 6 GHz security-compatibility (WPA3 enforcement) toggle. |
| EMA (`ema_ap_*`) | wireless.init `qcawifi` | set | Enhanced Multiple BSSID beacon tuning for 6 GHz. |

**QCA runtime RF knobs** (`cfg80211tool <vap> <cmd>` — none of these are in the UI):
`dcs_enable` (dynamic channel selection), `bw_reduceEn` / `set_dcs_bw_reduction_ctrl`
(auto bandwidth reduction), `mcastenhance` (multicast-to-unicast), `get/set_amsdu`,
`get/set_ampdu`, `hlos_tidoverride` (QoS TID override), `g_chanutil` (channel-util
readout), plus the wider QCA iwpriv namespace: **tx power, OFDMA (UL/DL), MU-MIMO,
BSS color, beamforming, chainmask/NSS, A-MPDU/A-MSDU limits, airtime fairness,
coverage class**. Enumerate on-device with `cfg80211tool <vap> --help` / `iwpriv`.

---

## 2. Mesh / backhaul / client-steering  (`etc/config/repacd`, `ssid-steering`, `ezmesh`)

The Orbi app shows "good/fair/poor" and an auto mode. The actual steering engine
(`repacd`, 351 lines) is a wall of thresholds — all editable:

| Knob | Stock | What it does |
|---|---|---|
| `EnableSteering` | `1` | Master band/AP steering on/off. |
| `RSSIThresholdFar` / `RSSIThresholdNear` | `-75` / `-60` | When a client is pushed off / allowed onto a band. Tightening these changes roaming aggressiveness. |
| `RSSIThresholdMin` | `-75` | Minimum RSSI before forced steer. |
| `EnableSNRBasedPrefer2GBackhaul` + `SNRThresholdPrefer2GBackhaul` | `1`, `5` | When satellites fall back to a 2.4 GHz backhaul. |
| `RateThresholdMin5GInPercent` / `Max5GInPercent` | `40` / `70` | 5 GHz backhaul rate band before switching. |
| `5GBackhaulEvalTimeShort` / `Long` | `1800` / `7200` | How often backhaul is re-evaluated (seconds). |
| `2GBackhaulSwitchDownTime` | `10` | Debounce before dropping to 2G backhaul. |
| `BackhaulRSSIThreshold_2` / `_5` / `_offset` | — | Per-band backhaul association thresholds. |
| `2GIndependentChannelSelection*` | `-70`, `10`, `60`… | Let the 2.4 GHz radio pick its own channel independently. |
| `BlockDFSChannels` | — | Keep the mesh off DFS channels entirely. |
| `EnableMLO` / `BackhaulMld` | — | Wi-Fi 7 MLO on the backhaul. |
| `DaisyChain` / `SelectOneBackHaulInterfaceInDaisy` | `0` | Wired/daisy-chain backhaul topology control. |
| `EnableEthernetMonitoring` | — | Wired-backhaul link monitoring. |
| LED: `Brightness_1/2`, `DelayOn/Off_1/2` | — | LED brightness / blink timing. |

`ssid-steering` adds band-steer VAP pairing (`enable`, `private_vaps`, `public_vaps`).

---

## 3. Whole features present but disabled / not in the UI

All of these ship in the firmware with working config files; the consumer UI just
doesn't surface them:

| Feature | Config | Stock | Note |
|---|---|---|---|
| **OpenVPN server** | `etc/config/openvpn` (408 lines) | `enabled 0` | Full server: port 1194/udp, `tun`, `10.8.0.0/24`, selectable cipher. A ready VPN server the UI never shows. |
| **Multi-WAN** (failover / load-balance) | `etc/config/mwan3` (150 lines) | `enabled 0` | Dual-WAN policies, health checks. |
| **SSH server** | `etc/config/dropbear` | PasswordAuth `on`, RootPasswordAuth `on`, port 22 | Present; gated at boot. |
| **Dynamic DNS** | `etc/config/ddns` | template | dyndns.org etc., per-WAN. |
| **UPnP IGD** | `etc/config/upnpd` | `enabled 0` | |
| **IGMP/MLD proxy & mcast** | `igmpproxy`, `mcproxy` (`disabled 1`) | off | IPTV / multicast routing. |
| **RIP routing** | `etc/config/ripd` | `enable 0` | Quagga RIP daemon. |
| **DHCP relay** | `etc/config/dhcrelay` | present | |

---

## 4. System  (`etc/config/system`, `dhcp`)

| Knob | Stock | What it does |
|---|---|---|
| NTP **server** mode | `enable_server 0` | Serve time to the LAN, not just sync. |
| `log_size` | `1024` | Ring-buffer log size (KB). |
| `hostname` / `timezone` | `OpenWrt` / `UTC` | |
| dnsmasq options (`etc/config/dhcp`) | — | Static leases, custom DNS, DHCP options the UI limits. |

---

## How to change each store

```sh
# NVRAM (NETGEAR master store)
nvram get  repacd.RSSIThresholdFar
nvram set  repacd.RSSIThresholdFar=-78
nvram commit

# UCI (OpenWrt config)                 # may be regenerated from NVRAM on boot
uci get  repacd.@repacd[0].RSSIThresholdFar
uci set  repacd.@repacd[0].RSSIThresholdFar='-78'
uci commit repacd

# Runtime Wi-Fi knob (not persistent)
cfg80211tool ath31 dcs_enable 1
```

For anything that must survive a reboot, confirm which store wins, then bake the
change into the rootfs (or a boot hook) via the repack pipeline ([install.md](install.md)).

> Every value here is the stock default read from the image; nothing has been
> changed on a device. Treat regulatory knobs (country/regdomain/tx power) as your
> legal responsibility.

# Features and limits

English | [繁體中文](features.zh-TW.md)

Each script prints its own help in the comment block at the top of the file. `status` is
always read-only.

## Admin UI (`skin/`)

`orbi-skin.sh on` builds "this firmware's own page + our addition" in RAM and mounts the
result over the original. No stock file is changed or copied into this repository.

- The session countdown is extended only by real user input, so an unattended page still
  logs out.
- WiFi passwords on the home page are masked until you click.
- The guest / IoT card hands your change to the stock settings page and asks for confirmation
  first. **Applying it may restart all WiFi networks.** This step has not been used for a real
  change yet.

## Traffic monitor (`orbi-traffic.sh`)

Reads the connection table every 5 seconds and adds the growth of each connection to the home
device it belongs to. It adds no firewall rule and changes no setting. In use it took about
1 % of one CPU core, and device totals matched the WAN port counters to about 99 %.

- **Not live:** the page data is written about once a minute, and the page updates when you
  reload it. "Current rate" is the average of the last 5-second sample.
- History: hours for 8 days, days for 400 days, months for 36 months.
- "Needs a look" is a hint, not malware detection, and nothing is blocked. Over the last
  24 hours it flags, per hour: connections to ports often used by malware, inbound
  connections, 300 or more outside addresses, 3,000 or more new connections, or uploads of
  100 MB or more that are over three times the download.
- Traffic between devices at home is counted only where the router can see it.

## IoT isolation (`orbi-iotwall.sh`)

On this firmware, the stock "IoT network" is a second WiFi name on the **same LAN**. This
script stops IoT devices from opening connections to other home devices and to the router's
admin pages. Internet access, replies, and local discovery by phone apps keep working.

- Only covers devices connected to the router itself, **not to a satellite**.
- Filters IP traffic; it does not stop ARP spoofing.
- Two devices on the same IoT WiFi can still reach each other.
- Anything an IoT device must start towards the main network stops working, such as a TV
  playing from a NAS.
- If the stock firewall rebuilds its rules, they are missing for up to 10 seconds.

## IPv6 filter (`orbi-wan6.sh`)

The stock IPv6 input rules end in "accept", so a device on the WAN side of the cable can reach
the router's admin login. This drops such traffic to the router itself. It does not affect
IPv6 traffic passing through to your devices.

## Armor switch (`orbi-armor.sh`, `orbi-ctl.sh`)

Stops or starts NETGEAR Armor through the firmware's own service tool. Turning it off removes
that protection; only do so if you do not use it.

## Reports

Read-only scripts for WiFi, performance, exposure and running programs. They mask addresses
and leave out network names, but check the output yourself before sharing it.
`orbi-wifi-survey.sh scan` and `orbi-perf-check.sh load` can briefly affect WiFi or need you
to load the line.

## Regulatory settings

Country, channel and transmit power limits are set by law where you live. This project does
not raise them, and pull requests that do will not be accepted.

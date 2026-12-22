# overlay (experimental, never run on hardware)

Boot-time tuning hooks for a fuller custom image: `orbi-rf` (WiFi and mesh knobs) and
`orbi-iot` (address reservations, VLAN separation). They were only checked on a PC.
The VLAN mode reconfigures the whole mesh; do not try it without a serial console.

For IoT isolation on a running router use `tools/router/orbi-iotwall.sh` instead.

實驗性內容,**從未在實機上執行過**。要做 IoT 隔離請改用 `tools/router/orbi-iotwall.sh`。

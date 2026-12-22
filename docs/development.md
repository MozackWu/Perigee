# Development

English | [繁體中文](development.zh-TW.md)

## Layout

| Path | Contents |
|---|---|
| `skin/` | CSS, page additions, and the scripts that apply them |
| `tools/router/` | Scripts that run on the router (BusyBox `sh`, some Lua) |
| `build.cmd`, `build.ps1` | One-click Windows build (keep `build.ps1` UTF-8 with BOM) |
| `tools/*.py` | Unpack, rebuild and check firmware; build the UI pack |
| `tools/wsl-test-*.sh`, `tools/test-*.js` | Tests that run on a PC with stand-in tools |
| `overlay-ssh/`, `overlay/` | Files added to a firmware image |

`skin/page-shell.html` and `skin/page-LGO_logout.html` are generated: edit
`tools/gen_shell_page.py` and `tools/gen_logout_page.py`. The two `page-traffic_meter*.html`
files are the same script; change both.

## Tests

Most tests compare against the unpacked stock firmware or run the router's own BusyBox and Lua
through `qemu-arm` (`sudo apt install qemu-user`). Unpack it first:

```bash
pip install -r requirements.txt
python3 tools/chk_fit.py RBE971-V12.1.11.24_5.4.17.chk extract-v12/fit
python3 tools/sqfs_extract.py extract-v12/fit/rootfs-* extract-v12/rootfs
```

Then, in WSL or Linux:

```bash
bash tools/wsl-test-skin.sh
bash tools/wsl-test-traffic.sh
bash tools/wsl-test-iotwall.sh
node tools/test-shell-page.js
```

`VARIANTS=1 bash tools/wsl-test-traffic.sh` also runs deliberately broken copies of the script
to prove that the tests notice. It takes much longer.

## Rules for changes

- Try new parts from `/tmp`, where a reboot undoes them. The settings area is shared by both
  firmware slots, so a boot-breaking file there breaks both.
- Added pages must not send requests without user input.
- Use made-up data in tests and screenshots (`02:00:00:…` MACs, documentation IP ranges).
- Never commit firmware, stock pages, keys or settings backups.

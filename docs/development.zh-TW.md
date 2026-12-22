# 開發說明

[English](development.md) | 繁體中文

## 目錄

| 路徑 | 內容 |
|---|---|
| `skin/` | CSS、頁面附加內容,以及套用它們的腳本 |
| `tools/router/` | 在路由器上執行的腳本(BusyBox `sh`,部分使用 Lua) |
| `build.cmd`、`build.ps1` | Windows 一鍵打包(`build.ps1` 請維持 UTF-8 含 BOM) |
| `tools/*.py` | 韌體解包、重建與檢查;打包介面 |
| `tools/wsl-test-*.sh`、`tools/test-*.js` | 在電腦上以替身工具執行的測試 |
| `overlay-ssh/`、`overlay/` | 要加入韌體映像檔的檔案 |

`skin/page-shell.html` 與 `skin/page-LGO_logout.html` 是產生出來的,請改
`tools/gen_shell_page.py` 與 `tools/gen_logout_page.py`。兩個 `page-traffic_meter*.html` 是同一份程式,
要改就兩個一起改。

## 測試

多數測試會和解開的原廠韌體比對,或透過 `qemu-arm`(`sudo apt install qemu-user`)執行路由器自己的
BusyBox 與 Lua,所以要先解包:

```bash
pip install -r requirements.txt
python3 tools/chk_fit.py RBE971-V12.1.11.24_5.4.17.chk extract-v12/fit
python3 tools/sqfs_extract.py extract-v12/fit/rootfs-* extract-v12/rootfs
```

接著在 WSL 或 Linux 執行:

```bash
bash tools/wsl-test-skin.sh
bash tools/wsl-test-traffic.sh
bash tools/wsl-test-iotwall.sh
node tools/test-shell-page.js
```

`VARIANTS=1 bash tools/wsl-test-traffic.sh` 會另外執行多份故意改壞的腳本,確認測試真的抓得到問題,
所需時間長很多。

## 修改原則

- 新功能先在 `/tmp` 試用,重開機就能還原。設定區由兩組韌體共用,放入會影響開機的檔案,兩組都會壞。
- 新增的頁面不得在沒有使用者操作時送出請求。
- 測試與截圖一律使用虛構資料(`02:00:00:…` 的 MAC、文件專用 IP 範圍)。
- 絕對不要提交韌體、原廠頁面、金鑰或設定備份。

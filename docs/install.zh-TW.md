# 安裝

[English](install.md) | 繁體中文

**只適用 RBE971 路由器**,韌體 V12.1.11.24_5.4.17。絕對不要把映像檔上傳到衛星。開始前請先看
[README 的注意事項](../README.zh-TW.md#使用前請先看)。

你需要 Windows 加上 WSL(Ubuntu),或一台 Linux 電腦;另需 Python 3 與 `squashfs-tools`
(`sudo apt install squashfs-tools`)。在 Linux 上,所有指令都在同一個 shell 執行,並改用
`python3`。

## 1. 建置「原廠 + SSH」映像檔

從 NETGEAR 支援網站下載韌體,把 `RBE971-V12.1.11.24_5.4.17.chk` 放到本儲存庫的根目錄。

產生金鑰,並把**公鑰**複製到 overlay(PowerShell):

```powershell
ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\orbi_ed25519
New-Item -ItemType Directory -Force overlay-ssh\etc\dropbear, overlay-ssh\root\.ssh
Copy-Item $env:USERPROFILE\.ssh\orbi_ed25519.pub overlay-ssh\etc\dropbear\authorized_keys
Copy-Item $env:USERPROFILE\.ssh\orbi_ed25519.pub overlay-ssh\root\.ssh\authorized_keys
```

解開韌體:

```powershell
python -I tools/chk_fit.py RBE971-V12.1.11.24_5.4.17.chk extract-v12/fit
```

重建系統分割區,並和原廠比對(WSL):

```bash
bash tools/wsl-build-image.sh
ORBI_IMG=$PWD/build-out/rootfs-stockssh-v12.sqfs bash tools/wsl-verify-image.sh
```

比對結果只能出現 `overlay-ssh/` 裡的檔案。接著打包並檢查:

```powershell
python -I tools/pad_rootfs.py build-out/rootfs-stockssh-v12.sqfs build-out/rootfs-stockssh-v12.img
python -I tools/repack.py RBE971-V12.1.11.24_5.4.17.chk build-out/RBE971-STOCKSSH-v12.1.11.24.chk rootfs=build-out/rootfs-stockssh-v12.img
python -I tools/chk_fit.py build-out/RBE971-STOCKSSH-v12.1.11.24.chk
```

每個映像都必須顯示 `crc OK`。只要有任何不同,就不要繼續。

## 2. 刷入

1. 先備份設定。備份檔含有密碼,請妥善保管。
2. 先使用原廠 V12.1.11.24,確認一切正常。
3. 關閉韌體自動更新。
4. 用**網路線**連接的電腦,進入 ADVANCED > Administration > Firmware Update > Manual Update,
   只對路由器選擇你的映像檔。
5. 路由器恢復之前不要斷電。

## 3. 連線

```powershell
ssh -i $env:USERPROFILE\.ssh\orbi_ed25519 -p 2222 root@10.0.0.1
```

本文一律以 `10.0.0.1` 為例,位址不同請自行替換。2222 沒有回應時改試 22022。

## 4. 安裝擴充功能

設定區由兩組韌體共用,更新韌體後仍會保留,所以每一項都請先在 `/tmp` 試用再安裝。

**管理介面**

```powershell
python -I tools/build_skin.py
scp -O -P 2222 -i $env:USERPROFILE\.ssh\orbi_ed25519 build-out/orbi-skin-v2.tar.gz root@10.0.0.1:/tmp/
```

在路由器上執行:

```sh
mkdir -p /tmp/orbi-skin && tar xzf /tmp/orbi-skin-v2.tar.gz -C /tmp/orbi-skin
sh /tmp/orbi-skin/orbi-skin.sh on         # 試用,重開機就還原
sh /tmp/orbi-skin/orbi-skin.sh install    # 開機自動套用
```

**流量監控、IoT 隔離、IPv6 過濾**

```powershell
scp -O -P 2222 -i $env:USERPROFILE\.ssh\orbi_ed25519 tools/router/orbi-traffic.sh tools/router/orbi-iotwall.sh tools/router/orbi-wan6.sh root@10.0.0.1:/tmp/
```

在路由器上執行你要的項目:

```sh
sh /tmp/orbi-traffic.sh start      # 確認後再 install
sh /tmp/orbi-iotwall.sh on         # 確認後再 install
sh /tmp/orbi-wan6.sh on            # 確認後再 install
```

`install` 只負責設定開機啟動。流量監控要改用安裝後的那一份,歷史紀錄才會存到快閃記憶體:

```sh
sh /tmp/orbi-traffic.sh stop
sh /tmp/orbi-traffic.sh install
sh /etc/orbi-traffic/orbi-traffic.sh start
```

流量頁面需要管理介面和收集程式兩者都在。

## 5. 還原

```sh
sh /etc/orbi-skin/orbi-skin.sh off;       sh /etc/orbi-skin/orbi-skin.sh uninstall
sh /etc/orbi-traffic/orbi-traffic.sh stop; sh /etc/orbi-traffic/orbi-traffic.sh uninstall
sh /etc/orbi-iotwall/orbi-iotwall.sh off; sh /etc/orbi-iotwall/orbi-iotwall.sh uninstall
sh /etc/orbi-wan6/orbi-wan6.sh off;       sh /etc/orbi-wan6/orbi-wan6.sh uninstall
```

原廠韌體沒有 SSH,所以請**先移除擴充功能**,再從同一個網頁上傳原廠 `.chk`。

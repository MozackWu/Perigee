# Perigee

[English](README.md) | 繁體中文

Perigee(近地點,軌道上離地球最近的一點)是給 NETGEAR Orbi **RBE971** 路由器的工具與擴充功能:更好看好用的管理介面、逐台裝置流量監控、
IoT 隔離,以及在你自己下載的原廠韌體中加入「只接受金鑰登入的 SSH」的打包流程。

![各裝置流量頁面,圖中為虛構資料](docs/images/traffic.png)

> **非官方專案。** 與 NETGEAR 無關,也未經其認可。本儲存庫不含 NETGEAR 韌體,也不提供
> 已打包好的映像檔;韌體請自行從 NETGEAR 官網下載,並在自己的電腦上建置。

## 使用前請先看

- **有可能讓路由器變磚。** 本專案在一台 RBE971、韌體 **V12.1.11.24_5.4.17** 上開發與使用,
  其他型號與版本都沒有測試過。
- **目前沒有已證實的救援方法。** 在那台機器上 nmrpflash 沒有回應,也沒有看到開機失敗會自動
  退回舊版的跡象,剩下的辦法是拆機接序列埠。
- 刷入修改過的韌體可能影響保固。
- 本專案加進管理介面的面板目前**只有繁體中文**,歡迎協助翻譯。

## 內容

| 功能 | 檔案 | 狀態 |
|---|---|---|
| 管理介面改版、自動登出倒數、已連接裝置檢視 | `skin/` | 實機使用中 |
| 逐台裝置流量:時/日/月、異常提醒 | `tools/router/orbi-traffic.sh`、`skin/page-traffic_meter*.html` | 實機使用中 |
| IoT WiFi 與主網路隔離 | `tools/router/orbi-iotwall.sh` | 實機使用中 |
| 阻擋從 WAN 埠以 IPv6 連入路由器本身 | `tools/router/orbi-wan6.sh` | 實機使用中 |
| 停用/啟用 NETGEAR Armor | `tools/router/orbi-armor.sh`、`skin/orbi-ctl.sh` | 實機使用中 |
| 訪客/IoT 網路快速開關與改名 | `skin/page-ADVANCED_home2.html` | 已安裝,尚未實際套用過變更 |
| 唯讀報告:WiFi、效能、對外暴露、執行程式 | `tools/router/orbi-*-{survey,check,exposure,inventory}.sh` | 已在實機執行 |
| 韌體解包、重新打包、加入 SSH | `build.cmd`、`tools/*.py`、`tools/wsl-*.sh`、`overlay-ssh/` | SSH 版映像檔可在實機開機 |
| 開機時套用 WiFi/mesh 調校 | `overlay/` | 實驗性,從未在實機執行 |

## 開始使用

1. [建置「原廠 + SSH」映像檔並刷入](docs/install.zh-TW.md#1-建置原廠--ssh映像檔)。
   Windows 使用者把原廠韌體放到 `build.cmd` 旁邊,雙擊它即可:它會檢查環境、列出缺少的套件,
   經你同意後安裝,全部齊全才開始打包。
2. [透過 SSH 安裝擴充功能](docs/install.zh-TW.md#4-安裝擴充功能)

所有功能都可以先在 `/tmp` 試用,重開機就會還原。各功能的做法與限制請看
[功能說明](docs/features.zh-TW.md);原廠介面沒有顯示的設定請看
[韌體參數](docs/firmware-parameters.md)(英文)。

## 安全與隱私

- SSH 只接受金鑰登入,而且只在區網位址上監聽。
- 擴充功能不會開啟任何連接埠,也不會連到外部伺服器。唯一例外是 `orbi-perf-check.sh`,它會
  ping 1.1.1.1 並查詢 `example.*` 網域(加上 `noping` 可略過)。
- 流量紀錄只存在路由器上。外部位址只在記憶體中保留當下這一小時,用來計數,不會寫入儲存空間。
- 在 issue 貼出內容前,請先移除密碼、網路名稱、MAC 位址、公開 IP 與裝置名稱。
  **絕對不要貼出設定備份檔或私鑰。**

## 參與貢獻

歡迎提出 issue 與 pull request,特別是介面翻譯、其他韌體版本的測試結果與救援方法。請註明型號
與韌體版本,並執行 `tools/` 中相關的測試([開發說明](docs/development.zh-TW.md))。
請勿提交 NETGEAR 的韌體、網頁或執行檔。

## 授權

本儲存庫的程式碼採用 [MIT](LICENSE) 授權。NETGEAR 與 Orbi 是 NETGEAR, Inc. 的商標。你自行下載的
韌體,以及自行編譯的 Dropbear 與 dnsmasq,各自適用其原有授權。

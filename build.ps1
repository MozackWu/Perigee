<#
  Perigee one-click build for Windows (Windows PowerShell 5.1 or PowerShell 7).

  1. checks what the build needs          2. lists what is missing
  3. installs it after you say yes        4. checks again
  5. only then builds the "stock + SSH" image with your own key

  .\build.cmd                  check, install, build
  .\build.cmd -CheckOnly       only check; installs and builds nothing
  Options: -Firmware <file>  -KeyPath <private key file>  -Distro <WSL name>  -Lang zh|en

  It never touches the router. Exit codes: 0 done, 1 failed, 2 something is missing.
#>
param(
    [switch]$CheckOnly,
    [string]$Firmware,
    [string]$KeyPath,
    [string]$Distro,
    [ValidateSet('', 'zh', 'en')][string]$Lang = ''
)

$ErrorActionPreference = 'Continue'
$env:WSL_UTF8 = '1'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
$Root = $PSScriptRoot
$FwName = 'RBE971-V12.1.11.24_5.4.17.chk'
$FwHash = 'BBDD2D4E95E9CDE8E8FEA0353C692A22C2277FEFFC6C390CE187B17ADB5E5090'
if ($Firmware) { $Firmware = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Firmware) } else { $Firmware = Join-Path $Root $FwName }
if ($KeyPath) { $KeyPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($KeyPath) } else { $KeyPath = Join-Path $HOME '.ssh\orbi_ed25519' }
Set-Location -LiteralPath $Root
if (-not $Lang) { if ((Get-UICulture).Name -like 'zh*' -or (Get-Culture).Name -like 'zh*') { $Lang = 'zh' } else { $Lang = 'en' } }

function T([string]$zh, [string]$en) { if ($Lang -eq 'zh') { $zh } else { $en } }
function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Head([string]$text) { Write-Host ''; Write-Host "== $text" -ForegroundColor Cyan }
function Have([string]$name) { [bool](Get-Command $name -CommandType Application -ErrorAction SilentlyContinue) }

function Get-Sha256([string]$path) {
    # not Get-FileHash: Windows PowerShell cannot load it when started from PowerShell 7
    $sha = [Security.Cryptography.SHA256]::Create(); $stream = [IO.File]::OpenRead($path)
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') } finally { $stream.Dispose(); $sha.Dispose() }
}

function Update-Path {
    # programs that were just installed are not in this window's PATH yet
    $all = @($env:Path) + [Environment]::GetEnvironmentVariable('Path', 'Machine') + [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (($all -join ';') -split ';' | Where-Object { $_ } | Select-Object -Unique) -join ';'
}

function Find-Python {
    # the Microsoft Store placeholder "python" prints no version, so ask for one
    foreach ($c in @(@('python'), @('py', '-3'), @('python3'))) {
        if (-not (Have $c[0])) { continue }
        $rest = @($c | Select-Object -Skip 1)
        $v = & $c[0] @rest -I -c 'import sys, zlib; print(sys.version_info[0] * 100 + sys.version_info[1])' 2>$null
        if ($LASTEXITCODE -eq 0 -and "$v" -match '^\d+$' -and [int]"$v" -ge 309) { return ,$c }
    }
    return $null
}

function Find-Distro {
    if (-not (Have 'wsl')) { return $null }
    $names = @(& wsl -l -q 2>$null | ForEach-Object { "$_".Replace("`0", '').Trim() } | Where-Object { $_ -and $_ -notlike 'docker-desktop*' })
    if ($LASTEXITCODE -ne 0) { return $null }
    if ($Distro) { $names = @($names | Where-Object { $_ -eq $Distro }) }
    foreach ($n in $names) {
        $null = & wsl -d $n -e bash -c 'command -v apt-get' 2>$null
        if ($LASTEXITCODE -eq 0) { return $n }
    }
    return $null
}

function Get-Checks {
    $list = @()

    $build = [Environment]::OSVersion.Version.Build
    $list += [pscustomobject]@{ Id = 'windows'; Ok = ($build -ge 19041 -and [Environment]::Is64BitOperatingSystem)
        Name = (T 'Windows 10 2004 以上(64 位元)' 'Windows 10 2004 or later (64-bit)'); Detail = "build $build"
        Fix = (T '請先更新 Windows。' 'Update Windows first.'); Auto = $false }

    $script:Python = Find-Python
    $list += [pscustomobject]@{ Id = 'python'; Ok = [bool]$script:Python; Name = (T 'Python 3.9 以上' 'Python 3.9 or later'); Detail = "$($script:Python)"
        Fix = (T '用 winget 安裝 Python 3.13(只裝給目前使用者)' 'install Python 3.13 with winget (for the current user only)'); Auto = $true }

    $list += [pscustomobject]@{ Id = 'ssh'; Ok = (Have 'ssh-keygen'); Name = (T 'OpenSSH 用戶端' 'OpenSSH client'); Detail = ''
        Fix = (T '安裝 Windows 內建的 OpenSSH 用戶端(需要系統管理員同意)' "install Windows' own OpenSSH client (asks for administrator consent)"); Auto = $true }

    $script:Linux = Find-Distro
    $list += [pscustomobject]@{ Id = 'wsl'; Ok = [bool]$script:Linux; Name = (T 'WSL 與 Ubuntu' 'WSL with Ubuntu'); Detail = "$($script:Linux)"
        Fix = (T '執行 wsl --install -d Ubuntu(需要系統管理員同意,可能要重新開機)' 'run wsl --install -d Ubuntu (asks for administrator consent, may need a restart)'); Auto = $true }

    $sq = $false
    if ($script:Linux) {
        $null = & wsl -d $script:Linux -e bash -c 'command -v mksquashfs && command -v unsquashfs' 2>$null
        $sq = ($LASTEXITCODE -eq 0)
    }
    $list += [pscustomobject]@{ Id = 'squashfs'; Ok = $sq; Name = (T 'squashfs-tools(在 Ubuntu 裡)' 'squashfs-tools (inside Ubuntu)'); Detail = ''
        Fix = (T '在 Ubuntu 執行 sudo apt-get install squashfs-tools(會要你輸入 Ubuntu 密碼)' 'run sudo apt-get install squashfs-tools in Ubuntu (asks for your Ubuntu password)'); Auto = $true }

    $free = $null
    try { $free = [math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Root))).AvailableFreeSpace / 1GB, 1) } catch { }
    $list += [pscustomobject]@{ Id = 'disk'; Ok = ($null -eq $free -or $free -ge 2); Name = (T '可用空間 2 GB 以上' '2 GB of free space'); Detail = "$free GB"
        Fix = (T '請先清出磁碟空間。' 'Free some disk space.'); Auto = $false }

    $fwOk = $false; $d = ''
    $fix = (T "請從 NETGEAR 官網下載 RBE971 韌體 V12.1.11.24,解壓縮後把 $FwName 放到:$Root" "Download RBE971 firmware V12.1.11.24 from NETGEAR's support site, unzip it, and put $FwName in: $Root")
    if (Test-Path -LiteralPath $Firmware -PathType Leaf) {
        $fwOk = ((Get-Sha256 $Firmware) -eq $FwHash)
        if (-not $fwOk) {
            $d = (T '檔案內容不符' 'wrong contents')
            $fix = (T '這不是預期的原廠檔(下載不完整、版本不同或被改過)。請重新下載 V12.1.11.24。' 'This is not the expected stock file (incomplete, another version, or modified). Download V12.1.11.24 again.')
        }
    }
    $list += [pscustomobject]@{ Id = 'firmware'; Ok = $fwOk; Name = (T '原廠韌體 V12.1.11.24' 'Stock firmware V12.1.11.24'); Detail = $d; Fix = $fix; Auto = $false }
    return $list
}

function Show-Checks($list) {
    foreach ($c in $list) {
        $extra = ''; if ($c.Detail) { $extra = "  ($($c.Detail))" }
        if ($c.Ok) { Say ('  [OK] ' + $c.Name + $extra) 'Green' } else { Say ((T '  [缺] ' '  [--] ') + $c.Name + $extra) 'Yellow' }
    }
}

function Install-Item([string]$id) {
    switch ($id) {
        'python' {
            if (-not (Have 'winget')) { Say (T '  找不到 winget。請從 https://www.python.org/downloads/ 自行安裝 Python。' '  winget was not found. Install Python yourself from https://www.python.org/downloads/') 'Yellow'; return }
            & winget install --exact --id Python.Python.3.13 --source winget --scope user
        }
        'ssh' {
            try { Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', 'Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0' -ErrorAction Stop }
            catch { Say (T '  沒有取得系統管理員同意,略過。' '  No administrator consent; skipped.') 'Yellow' }
        }
        'wsl' {
            Say (T '  會開啟另一個視窗。Ubuntu 裝好後請在那裡建立帳號與密碼,再輸入 exit 關閉。' '  Another window opens. When Ubuntu is installed, create your user name and password there, then type exit.')
            try { Start-Process wsl.exe -Verb RunAs -Wait -ArgumentList '--install', '-d', 'Ubuntu' -ErrorAction Stop }
            catch { Say (T '  沒有完成 WSL 安裝(未同意,或這台電腦沒有 wsl.exe)。' '  WSL was not installed (no consent, or this PC has no wsl.exe).') 'Yellow' }
        }
        'squashfs' {
            if (-not $script:Linux) { $script:Linux = Find-Distro }
            if (-not $script:Linux) { Say (T '  要先有 Ubuntu 才能安裝,這次略過。' '  Needs Ubuntu first; skipped this time.') 'Yellow'; return }
            & wsl -d $script:Linux -e bash -c 'sudo apt-get update && sudo apt-get install -y squashfs-tools'
        }
    }
}

function Stop-Build([string]$text, $output) {
    if ($output) { Say (T '-- 最後的輸出:' '-- last output:'); $output | Select-Object -Last 25 | ForEach-Object { Say "   $_" } }
    Say ''; Say ((T '打包失敗:' 'Build failed: ') + $text) 'Red'
    Say (T '沒有產生可以刷入的檔案,路由器也沒有被更動。' 'No flashable file was made and the router was not touched.')
    exit 1
}

function Invoke-Py([string[]]$arguments) {
    $rest = @($script:Python | Select-Object -Skip 1)
    & $script:Python[0] @rest -I @arguments 2>&1 | ForEach-Object { "$_" }
}

# ---- 1-4: environment ----------------------------------------------------------
Head (T '環境檢查' 'Checking the environment')
$checks = Get-Checks
Show-Checks $checks
$missing = @($checks | Where-Object { -not $_.Ok })

if ($missing.Count) {
    Head (T '缺少的項目' 'Missing')
    foreach ($m in $missing) { Say "  - $($m.Name)" 'Yellow'; Say "      $($m.Fix)" }
    if ($CheckOnly) { exit 2 }
    if (($missing | Where-Object { $_.Id -eq 'windows' })) { exit 2 }
    $auto = @($missing | Where-Object { $_.Auto })
    if ($auto.Count) {
        Say ''
        $answer = Read-Host (T "要現在安裝這 $($auto.Count) 項嗎?輸入 Y 開始安裝,其他鍵取消" "Install these $($auto.Count) item(s) now? Type Y to install, anything else to cancel")
        if ("$answer".Trim() -notmatch '^[Yy]') { Say (T '已取消,沒有安裝任何東西。' 'Cancelled. Nothing was installed.'); exit 2 }
        foreach ($m in $auto) { Head ((T '安裝:' 'Installing: ') + $m.Name); Install-Item $m.Id; Update-Path }

        Head (T '重新檢查' 'Checking again')
        $checks = Get-Checks
        Show-Checks $checks
        $missing = @($checks | Where-Object { -not $_.Ok })
    }
    if ($missing.Count) {
        Head (T '還不能開始打包,仍缺少' 'Cannot build yet, still missing')
        foreach ($m in $missing) { Say "  - $($m.Name)" 'Yellow'; Say "      $($m.Fix)" }
        if ($missing | Where-Object { $_.Id -eq 'wsl' }) { Say (T '  剛裝好 WSL 的話:重新開機,從開始功能表打開一次 Ubuntu 並建立帳號。' '  If WSL was just installed: restart Windows, open Ubuntu once from the Start menu and create your account.') }
        Say (T '處理好後再執行一次 build.cmd。' 'Then run build.cmd again.')
        exit 2
    }
}
Say ''; Say (T '環境檢查全部通過。' 'Everything needed is here.') 'Green'
if ($CheckOnly) { exit 0 }

# ---- 5: build ------------------------------------------------------------------
$out = Join-Path $Root 'build-out'
$final = Join-Path $out 'RBE971-STOCKSSH-V12.1.11.24.chk'
$null = New-Item -ItemType Directory -Force -Path $out
if (Test-Path -LiteralPath $final) { Remove-Item -LiteralPath $final -Force }
$part = Join-Path $out 'unchecked.tmp'

Head (T '1/5 SSH 金鑰' '1/5 SSH key')
if (Test-Path -LiteralPath $KeyPath) {
    Say ((T '  使用現有的金鑰:' '  Using your existing key: ') + $KeyPath)
} else {
    Say ((T '  建立新的金鑰:' '  Creating a new key: ') + $KeyPath)
    Say (T '  接著會問密碼片語(passphrase):它保護你的私鑰檔,可以直接按 Enter 留空。' '  You are asked for a passphrase: it protects the key file. Press Enter for none.')
    $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $KeyPath)
    & ssh-keygen -q -t ed25519 -C orbi -f $KeyPath
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $KeyPath)) { Stop-Build (T '沒有建立金鑰。' 'the key was not created.') }
}
if (Test-Path -LiteralPath "$KeyPath.pub") { $pub = Get-Content -LiteralPath "$KeyPath.pub" -TotalCount 1 } else { $pub = & ssh-keygen -y -f $KeyPath }
$f = @("$pub".Trim() -split '\s+')
if ($f.Count -lt 2 -or $f[0] -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-\S+)$' -or $f[1] -notmatch '^[A-Za-z0-9+/=]{40,}$') { Stop-Build (T '讀不到可用的公鑰。' 'no usable public key was found.') }
foreach ($rel in 'overlay-ssh\etc\dropbear', 'overlay-ssh\root\.ssh') {
    $dir = Join-Path $Root $rel
    $null = New-Item -ItemType Directory -Force -Path $dir
    # only the key itself goes in, not its comment (often "user@computer")
    [IO.File]::WriteAllText((Join-Path $dir 'authorized_keys'), "$($f[0]) $($f[1]) orbi`n", (New-Object Text.ASCIIEncoding))
}

Head (T '2/5 解開原廠韌體' '2/5 Unpacking the stock firmware')
$o = Invoke-Py @('tools/chk_fit.py', $Firmware, 'extract-v12/fit')
if ($LASTEXITCODE -ne 0 -or ($o -match 'CRC MISMATCH')) { Stop-Build (T '無法解開韌體。' 'the firmware could not be unpacked.') $o }

Head (T '3/5 重建系統分割區(需要幾分鐘,請勿關閉視窗)' '3/5 Rebuilding the root filesystem (takes some minutes, keep this window open)')
$o = & wsl -d $script:Linux --cd $Root -e bash tools/wsl-build-image.sh 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0) { Stop-Build (T '重建系統分割區時出錯。' 'rebuilding the root filesystem.') $o }

Head (T '4/5 和原廠逐檔比對' '4/5 Comparing with stock, file by file')
$o = & wsl -d $script:Linux --cd $Root -e env ORBI_STRICT=1 ORBI_IMG=build-out/rootfs-stockssh-v12.sqfs bash tools/wsl-verify-image.sh 2>&1 | ForEach-Object { "$_" }
if ($LASTEXITCODE -ne 0 -or -not ($o -match '^STRICT OK')) { Stop-Build (T '除了 SSH 的檔案,還有其他地方和原廠不同。' 'something besides the SSH files differs from stock.') $o }
Say (T '  只多出 SSH 的檔案,其餘和原廠相同。' '  Only the SSH files were added; the rest is stock.') 'Green'

Head (T '5/5 打包並檢查' '5/5 Packing and checking')
$o = Invoke-Py @('tools/pad_rootfs.py', 'build-out/rootfs-stockssh-v12.sqfs', 'build-out/rootfs-stockssh-v12.img')
if ($LASTEXITCODE -ne 0) { Stop-Build 'pad_rootfs.py' $o }
$o = Invoke-Py @('tools/repack.py', $Firmware, $part, 'rootfs=build-out/rootfs-stockssh-v12.img')
if ($LASTEXITCODE -ne 0) { Stop-Build 'repack.py' $o }
$o = Invoke-Py @('tools/check_image.py', $Firmware, $part)
if ($LASTEXITCODE -ne 0) { Stop-Build (T '完成的檔案沒有通過檢查。' 'the finished file did not pass the check.') $o }
# the file gets its real name only after every check has passed
Move-Item -LiteralPath $part -Destination $final -Force
if (-not (Test-Path -LiteralPath $final)) { Stop-Build (T '無法寫入完成的檔案。' 'the finished file could not be written.') }

Head (T '打包完成' 'Build finished')
Say "  $final" 'Green'
Say "  SHA-256: $(Get-Sha256 $final)"
Say ''
Say (T '刷入前請注意:' 'Before you flash it:') 'Yellow'
Say (T '  - 還沒有刷入任何東西。刷韌體有變磚風險,目前沒有已證實的救援方法。' '  - Nothing was flashed. Flashing can brick the router and there is no proven recovery path.')
Say (T '  - 只適用 RBE971 路由器,不要用在衛星或其他型號。' '  - Only for the RBE971 router, not for satellites or other models.')
Say (T '  - 這個檔案含有你的公鑰與 NETGEAR 韌體,請不要分享給別人。' '  - The file holds your public key and NETGEAR firmware. Do not share it.')
Say ((T '  - 登入要用的私鑰請備份好,也不要給任何人:' '  - Back up the private key you log in with, and never give it to anyone: ') + $KeyPath)
Say (T '下一步:docs\install.zh-TW.md 的「刷入」。' 'Next: "Flash it" in docs\install.md.')
exit 0

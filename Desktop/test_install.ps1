# Installs the finished program the way a user gets it, checks what it left behind, and removes it again.
$ErrorActionPreference = "Stop"
# Wait-Process, not -Wait: that would also wait for the program the installer starts, which never ends.
$fail = 0
function check($what, $ok) { if ($ok) { "ok    $what" } else { "WRONG $what"; $script:fail = 1 } }
$exe = "$env:LOCALAPPDATA\PhotoWise Backup\PhotoWise Backup.exe"
Start-Process -FilePath (Resolve-Path out/PhotoWise-Backup-Setup.exe) -ArgumentList "--quiet-install" -PassThru | Wait-Process -Timeout 90
Start-Sleep 5
check "copied" (Test-Path $exe)
check "running" (Get-Process "PhotoWise Backup" -ErrorAction SilentlyContinue)
check "starts with Windows" ((Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run)."PhotoWise Backup" -like "*--background")
$rule = Get-NetFirewallRule -DisplayName "PhotoWise Backup" -ErrorAction SilentlyContinue
check "firewall rule" ($rule -and $rule.Action -eq "Allow" -and $rule.Direction -eq "Inbound")
if ($rule) { ($rule | Get-NetFirewallAddressFilter | Format-List RemoteAddress | Out-String).Trim(); ($rule | Get-NetFirewallApplicationFilter | Format-List Program | Out-String).Trim() }
foreach ($d in "Programs", "Desktop") { check "shortcut in $d" (Test-Path (Join-Path ([Environment]::GetFolderPath($d)) "PhotoWise Backup.lnk")) }
check "answers on this computer" ((Invoke-WebRequest http://127.0.0.1:47801/ping -UseBasicParsing).Content -eq "photowise")
$page = (Invoke-WebRequest http://127.0.0.1:47801/ -UseBasicParsing).Content
$token = [regex]::Match($page, 'token="([0-9a-f]+)"').Groups[1].Value
$s = Invoke-RestMethod http://127.0.0.1:47801/api/state -Method Post -Headers @{ "X-Token" = $token } -Body "{}"
$s | ConvertTo-Json -Depth 4
check "knows the Videos folder" ($s.folder -like "*\Videos\PhotoWise" -and $s.folderOK -and $s.free -gt 0)
check "says it starts with Windows, and that the firewall is open" ($s.autostart -and $s.firewall)
Get-NetTCPConnection -State Listen -LocalPort 47800, 47801 | Format-Table LocalAddress, LocalPort
Copy-Item "$env:LOCALAPPDATA\PhotoWise Backup\log.txt" out/log.txt
# A second install over the running one, as with an update.
Start-Process -FilePath (Resolve-Path out/PhotoWise-Backup-Setup.exe) -ArgumentList "--quiet-install" -PassThru | Wait-Process -Timeout 90
Start-Sleep 4
check "one copy runs after an update" (@(Get-Process "PhotoWise Backup" -ErrorAction SilentlyContinue).Count -eq 1)
$page = (Invoke-WebRequest http://127.0.0.1:47801/ -UseBasicParsing).Content
$token = [regex]::Match($page, 'token="([0-9a-f]+)"').Groups[1].Value
Invoke-RestMethod http://127.0.0.1:47801/api/remove -Method Post -Headers @{ "X-Token" = $token } -Body "{}" | Out-Null
Start-Sleep 9
check "removed: not running" (-not (Get-Process "PhotoWise Backup" -ErrorAction SilentlyContinue))
check "removed: program" (-not (Test-Path $exe))
check "removed: start with Windows" (-not (Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run)."PhotoWise Backup")
check "removed: firewall rule" (-not (Get-NetFirewallRule -DisplayName "PhotoWise Backup" -ErrorAction SilentlyContinue))
exit $fail

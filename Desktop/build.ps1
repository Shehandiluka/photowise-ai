# Builds the program on Windows. GitHub's machines have windres from MinGW.
$ErrorActionPreference = "Stop"
windres app.rc -O coff -o app_windows_amd64.syso
if ($LASTEXITCODE) { exit 1 }
New-Item -ItemType Directory -Force out | Out-Null
$env:CGO_ENABLED = "0"
go build -trimpath -ldflags "-H windowsgui -s -w" -o out/PhotoWise-Backup-Setup.exe .
if ($LASTEXITCODE) { exit 1 }
Get-Item out/*.exe | Select-Object -ExpandProperty VersionInfo | Format-List

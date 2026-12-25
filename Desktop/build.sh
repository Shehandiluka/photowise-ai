#!/bin/sh
# Builds the Windows program on Linux. Needs Go and x86_64-w64-mingw32-windres.
set -e
cd "$(dirname "$0")"
x86_64-w64-mingw32-windres --preprocessor=gcc --preprocessor-arg=-E --preprocessor-arg=-xc-header --preprocessor-arg=-DRC_INVOKED app.rc -O coff -o app_windows_amd64.syso
mkdir -p out
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags "-H windowsgui -s -w" -o out/PhotoWise-Backup-Setup.exe .
ls -la out

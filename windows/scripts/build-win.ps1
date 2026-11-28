# One-click Windows build script for TokenPulse
# Outputs:
#   windows\dist\TokenPulse-1.1.0-x64-Setup.exe     (NSIS installation wizard with custom icon)
#   windows\dist\TokenPulse-1.1.0-x64-Portable.exe  (Single-file portable executable with custom icon)
#
# Usage on Windows 10/11:
#   Double-click windows\build-win.bat
#   OR in PowerShell: cd windows; .\scripts\build-win.ps1

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Assert-LastExit([string]$Step) {
    if ($LASTEXITCODE -ne 0) {
        throw "$Step failed with exit code $LASTEXITCODE"
    }
}

Write-Host "[1/5] Checking Node.js & npm..." -ForegroundColor Cyan
node -v; Assert-LastExit "node -v"
npm -v; Assert-LastExit "npm -v"

Write-Host "[2/5] Verifying custom Windows icon (build\icon.ico)..." -ForegroundColor Cyan
if (-not (Test-Path "$Root\build\icon.ico")) {
    throw "Missing windows\build\icon.ico"
}

Write-Host "[3/5] Installing Electron & electron-builder..." -ForegroundColor Cyan
npm install
Assert-LastExit "npm install"

Write-Host "[4/5] Running Windows core regression tests..." -ForegroundColor Cyan
npm test
Assert-LastExit "npm test"

Write-Host "[5/5] Packaging NSIS Setup .exe & Portable .exe..." -ForegroundColor Cyan
npm run dist:win
Assert-LastExit "npm run dist:win"

Write-Host "`nBuild succeeded! Executables ready in $Root\dist\:" -ForegroundColor Green
Get-ChildItem "$Root\dist\*.exe" | Format-Table Name, @{Label="Size(MB)";Expression={[math]::Round($_.Length/1MB, 1)}}, LastWriteTime

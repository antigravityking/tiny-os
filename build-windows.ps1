# Tiny OS Windows Build Helper
# Checks for Docker and builds out\tiny-os.iso

$ErrorActionPreference = "Stop"
$ProjectDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$OutDir = Join-Path $ProjectDir "out"

if (-not (Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir | Out-Null
}

Write-Host "=== Tiny OS Build Helper ===" -ForegroundColor Cyan

$Docker = Get-Command docker -ErrorAction SilentlyContinue
if ($Docker) {
    Write-Host "Docker found. Building Tiny OS inside Alpine container..." -ForegroundColor Green
    docker build -t tinyos-builder "$ProjectDir"
    docker run --rm --privileged -v "${OutDir}:/workspace/out" tinyos-builder
    Write-Host "`nDone! Flash this file with Rufus: $(Join-Path $OutDir 'tiny-os.iso')" -ForegroundColor Green
    exit 0
}

Write-Host ""
Write-Host "Docker Desktop is not installed on this PC." -ForegroundColor Yellow
Write-Host "To generate your downloadable tiny-os.iso:" -ForegroundColor White
Write-Host ""
Write-Host "  Option A (Fastest - cloud download, no install):" -ForegroundColor Cyan
Write-Host "    Push this folder to GitHub -> Actions -> 'Build Tiny OS ISO' -> download 'tiny-os-iso'."
Write-Host ""
Write-Host "  Option B (Local build with Docker Desktop):" -ForegroundColor Cyan
Write-Host "    1. Install Docker Desktop (https://www.docker.com/products/docker-desktop/)"
Write-Host "    2. Re-run: powershell -ExecutionPolicy Bypass -File .\build-windows.ps1"
Write-Host ""
exit 1

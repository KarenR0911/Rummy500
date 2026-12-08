# Rommy 500 (frontend) - servidor LAN para crear/unir salas entre dispositivos
# Uso:
#   powershell -ExecutionPolicy Bypass -File .\iniciar_servidor.ps1
#   powershell -ExecutionPolicy Bypass -File .\iniciar_servidor.ps1 -Port 8765

param(
    [int]$Port = 8765
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$server = Join-Path $root "server"
$python = Join-Path $server ".venv\Scripts\python.exe"
$requirements = Join-Path $server "requirements.txt"

if (-not (Test-Path $python)) {
    Write-Host "Creando entorno virtual del servidor..." -ForegroundColor Yellow
    python -m venv (Join-Path $server ".venv")
    if ($LASTEXITCODE -ne 0) {
        Write-Host "No se pudo crear el entorno. Instala Python 3.11+ y vuelve a intentar." -ForegroundColor Red
        exit 1
    }
    Write-Host "Instalando dependencias..." -ForegroundColor Yellow
    & $python -m pip install --quiet --upgrade pip
    & $python -m pip install --quiet -r $requirements
}

$lanIp = & $python -c "import sys; sys.path.insert(0, r'$server'); from rommy.config import detect_lan_ip; print(detect_lan_ip())"
$ruleName = "Rommy500 LAN $Port"

$rule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
if (-not $rule) {
    try {
        New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Private | Out-Null
        Write-Host "Regla de firewall creada: $ruleName" -ForegroundColor Green
    } catch {
        Write-Host "No se pudo crear la regla de firewall (requiere permisos de administrador)." -ForegroundColor Yellow
        Write-Host "Ejecuta PowerShell como administrador o permite el puerto TCP $Port manualmente." -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  ROMMY 500 - SERVIDOR LAN (CREAR / UNIRSE A SALA)" -ForegroundColor Cyan
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  IP LAN de esta PC : $lanIp"
Write-Host "  URL para clientes : ws://${lanIp}:$Port/ws" -ForegroundColor Green
Write-Host "  Localhost         : ws://127.0.0.1:$Port/ws"
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host "  En cada dispositivo abre Multijugador y escribe la URL LAN."
Write-Host "  Si escribes solo la IP, el juego agrega :$Port/ws automaticamente."
Write-Host "  Pulsa Ctrl+C para detener el servidor."
Write-Host "================================================================" -ForegroundColor Cyan
Write-Host ""

& $python (Join-Path $server "scripts\run_dev.py") --port $Port

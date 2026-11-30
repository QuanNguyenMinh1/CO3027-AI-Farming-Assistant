@echo off
cd /d "%~dp0"
title Khoi dong He thong Nong Tro AI

echo ===================================================
echo   1. DON DEP TIEN TRINH CU
echo ===================================================
taskkill /f /im ngrok.exe >nul 2>&1
taskkill /f /fi "WINDOWTITLE eq SmartFarm Gateway*" >nul 2>&1
taskkill /f /fi "WINDOWTITLE eq Nong Tro AI Tunnel*" >nul 2>&1

echo ===================================================
echo   2. KHOI DONG DOCKER SERVICES (NONG TRO AI)
echo ===================================================
docker compose -f "D:\TMDT\AI_Farming_Assistant\src\docker\docker-compose.yml" up -d --remove-orphans

echo ===================================================
echo   3. CHO BACKEND & GIAO DIEN WEB SAN SANG (PORT 8000)
echo ===================================================
:WAIT_BACKEND
timeout /t 2 /nobreak >nul
powershell -Command "try { $r = Invoke-WebRequest -Uri 'http://127.0.0.1:8000/docs' -UseBasicParsing -TimeoutSec 2; exit 0 } catch { exit 1 }"
if errorlevel 1 (
    echo    Dang cho FastAPI Backend khoi dong...
    goto WAIT_BACKEND
)
echo    [OK] Backend & Web da san sang tai http://localhost:8000

echo ===================================================
echo   4. KHOI DONG NGROK TUNNEL (PORT 8000)
echo ===================================================
start "Nong Tro AI Tunnel" /min ngrok http --url=tracing-frame-backup.ngrok-free.dev 8000
timeout /t 3 /nobreak >nul

echo ===================================================
echo   5. MO UNG DUNG NONG TRO AI TREN TRINH DUYET
echo ===================================================
start http://localhost:8000
start https://tracing-frame-backup.ngrok-free.dev/

echo.
echo Hoan tat! Ban co the thu nho cua so nay.
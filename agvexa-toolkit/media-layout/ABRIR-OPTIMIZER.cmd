@echo off
rem AG Vexa Toolkit - abre o AG Vexa Windows Optimizer como administrador.
rem A politica de execucao "Bypass" vale apenas para esta janela: nada fica
rem alterado no Windows. O Optimizer comeca no modo somente analise.
setlocal
set "AGV_SELF=%~f0"
fltmc >nul 2>&1
if not errorlevel 1 goto :admin
if /i "%~1"=="--elevado" goto :semadmin
echo Pedindo permissao de administrador...
powershell.exe -NoProfile -Command "Start-Process -FilePath $env:AGV_SELF -ArgumentList '--elevado' -Verb RunAs" 2>nul
if errorlevel 1 goto :negado
exit /b

:negado
echo.
echo Permissao de administrador negada.
echo O Optimizer vai abrir mesmo assim, com menos informacoes
echo (sem BitLocker, Secure Boot, TPM, saude do disco e saude do sistema).
echo.
pause
goto :executar

:semadmin
echo O Windows nao concedeu privilegio de administrador. Abrindo sem ele.
goto :executar

:admin
:executar
cd /d "%~dp0AGVexa\windows-optimizer"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\AGVexa-Optimizer.ps1"
echo.
pause

@echo off
setlocal EnableExtensions

rem Build memtree.exe, then package it with Inno Setup 6 into build\installer\memtree-<version>-setup.exe.
cd /d "%~dp0"
call "%~dp0build.cmd"
if errorlevel 1 exit /b 1

set "ISCC="
for %%D in ("%LOCALAPPDATA%\Programs\Inno Setup 6" "%ProgramFiles(x86)%\Inno Setup 6" "%ProgramFiles%\Inno Setup 6") do (
    if not defined ISCC if exist "%%~D\ISCC.exe" set "ISCC=%%~D\ISCC.exe"
)
if not defined ISCC (
    where ISCC.exe >nul 2>&1 && for /f "delims=" %%I in ('where ISCC.exe') do if not defined ISCC set "ISCC=%%I"
)
if not defined ISCC (
    echo ISCC.exe was not found. Install Inno Setup 6: winget install JRSoftware.InnoSetup
    exit /b 1
)

"%ISCC%" /Q "%~dp0installer\memtree.iss"
exit /b %ERRORLEVEL%

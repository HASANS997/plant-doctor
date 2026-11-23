@echo off
rem Double-click to upload the latest version of Plant Doctor to GitHub (private repo).
title Plant Doctor - publish to GitHub
cd /d "%~dp0"
echo.
echo  Plant Doctor: upload the latest changes to GitHub
echo  -------------------------------------------------
set "MSG="
set /p "MSG=Describe what you changed (or just press Enter): "
"C:\Program Files\Git\bin\bash.exe" "%~dp0publish.sh" "%MSG%" %1
echo.
pause

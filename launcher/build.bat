@echo off
rem Builds "Plant Doctor.exe" with the C# compiler that comes with Windows (.NET Framework 4).
cd /d "%~dp0"
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" (
  echo Could not find csc.exe. .NET Framework 4 is missing on this PC.
  pause
  exit /b 1
)
"%CSC%" /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 ^
  /win32icon:plant_doctor.ico ^
  /resource:splash.png,PlantDoctor.splash.png ^
  /reference:System.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll ^
  /out:"Plant Doctor.exe" PlantDoctorLauncher.cs
if errorlevel 1 (
  echo.
  echo Build FAILED. Copy the messages above and send them to Claude.
  pause
  exit /b 1
)
echo.
echo Done: "Plant Doctor.exe" is ready in this folder.
echo Double-click it to start the app. You can copy it to your Desktop.
pause

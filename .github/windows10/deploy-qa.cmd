@echo off
setlocal EnableExtensions
if /i "%~d0"=="X:" wpeinit
set "report="
set "source="
set "qa="
for %%D in (C D E F G H I J K L M N) do (
    if exist %%D:\sources\install.wim set "source=%%D:"
    if exist %%D:\guest-qa.ps1 set "qa=%%D:"
    if exist %%D:\qa-volume.id set "report=%%D:\QA.LOG"
)
if not defined report exit /b 2
echo QA_SETUP_STARTED >>"%report%"
if not defined source goto failed
if not defined qa goto failed
reg query HKLM\HARDWARE\DESCRIPTION\System\BIOS /v SystemProductName | findstr /i "ISOLATED-W10-EVAL" >nul
if errorlevel 1 goto failed
echo QA_FOUND_INSTALL_MEDIA >>"%report%"
diskpart /s "%~dp0partition-qa.txt" > X:\partition-result.txt
if errorlevel 1 goto failed
if not exist W:\ goto failed
echo QA_APPLYING_WINDOWS >>"%report%"
dism /Apply-Image /ImageFile:"%source%\sources\install.wim" /Index:1 /ApplyDir:W:\
if errorlevel 1 goto failed
echo QA_IMAGE_APPLIED >>"%report%"
if not exist W:\Windows\Panther mkdir W:\Windows\Panther
copy /Y "%qa%\desktop-answer.xml" W:\Windows\Panther\unattend.xml
if errorlevel 1 goto failed
W:\Windows\System32\bcdboot.exe W:\Windows /s W: /f BIOS
if errorlevel 1 goto failed
"%source%\boot\bootsect.exe" /nt60 W: /mbr
if errorlevel 1 goto failed
echo QA_BOOT_CONFIGURED >>"%report%"
wpeutil reboot
exit /b 0
:failed
echo QA_DEPLOYMENT_ERROR %ERRORLEVEL% >>"%report%"
echo QA_RESULT FAIL >>"%report%"
pause

@echo off
setlocal EnableExtensions
wpeinit
echo QA_SETUP_STARTED >COM1
set "source="
set "qa="
for %%D in (D E F G H I J K) do (
    if exist %%D:\sources\install.wim set "source=%%D:"
    if exist %%D:\guest-qa.ps1 set "qa=%%D:"
)
if not defined source goto failed
if not defined qa goto failed
reg query HKLM\HARDWARE\DESCRIPTION\System\BIOS /v SystemProductName | findstr /i "ISOLATED-W10-EVAL" >nul
if errorlevel 1 goto failed
echo QA_FOUND_INSTALL_MEDIA >COM1
diskpart /s X:\Windows\System32\partition-qa.txt > X:\partition-result.txt
if errorlevel 1 goto failed
if not exist W:\ goto failed
echo QA_APPLYING_WINDOWS >COM1
dism /Apply-Image /ImageFile:"%source%\sources\install.wim" /Index:1 /ApplyDir:W:\
if errorlevel 1 goto failed
echo QA_IMAGE_APPLIED >COM1
if not exist W:\Windows\Panther mkdir W:\Windows\Panther
copy /Y "%qa%\Autounattend.xml" W:\Windows\Panther\unattend.xml
if errorlevel 1 goto failed
W:\Windows\System32\bcdboot.exe W:\Windows /s W: /f BIOS
if errorlevel 1 goto failed
"%source%\boot\bootsect.exe" /nt60 W: /mbr
if errorlevel 1 goto failed
echo QA_BOOT_CONFIGURED >COM1
wpeutil reboot
exit /b 0
:failed
echo QA_DEPLOYMENT_ERROR %ERRORLEVEL% >COM1
echo QA_RESULT FAIL >COM1
pause

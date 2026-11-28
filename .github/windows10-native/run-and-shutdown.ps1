$ErrorActionPreference = 'Stop'
if ($env:COMPUTERNAME -ne 'QA-W10-LTSC') { throw 'Run inside the disposable test desktop only.' }
try {
    & "$PSScriptRoot\guest-qa.ps1"
} finally {
    shutdown.exe /s /t 6 /f
}

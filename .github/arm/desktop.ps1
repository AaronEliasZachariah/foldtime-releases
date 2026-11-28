$ErrorActionPreference = 'Stop'
$native = 'using System; using System.Runtime.InteropServices; public static class ShellState { [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string className, string caption); }'
Add-Type -TypeDefinition $native
function Show-Shell {
    $current = Get-Process -Id $PID
    $taskbar = [ShellState]::FindWindow('Shell_TrayWnd',$null) -ne [IntPtr]::Zero
    $explorer = @(Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { $_.SessionId })
    Write-Host "Test session $($current.SessionId); interactive $([Environment]::UserInteractive); taskbar $taskbar; Explorer sessions: $($explorer -join ',')"
}
Show-Shell
try {
    . "$PSScriptRoot\..\tests\release.ps1" -Product Modus -Architecture $env:PACKAGE_ARCH
    exit 0
} catch { Write-Host "Default desktop result: $($_.Exception.Message)" }
$events = @(Get-WinEvent -FilterHashtable @{LogName='Application';ProviderName='.NET Runtime';Id=1026;StartTime=(Get-Date).AddMinutes(-6)} -ErrorAction SilentlyContinue | Where-Object { $_.Message -match '(?i)Modus\.exe' })
if ($events) {
    $event = $events[0]
    $frames = [regex]::Matches($event.Message,'(?m)^\s*at\s+([A-Za-z0-9_.+]+)\(')
    foreach ($frame in @($frames | Select-Object -First 18)) { Write-Host "Managed frame: $($frame.Groups[1].Value)" }
}
$log = Get-ChildItem "$env:LOCALAPPDATA\Modus\logs" -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($log) {
    $lines = Get-Content -LiteralPath $log.FullName
    $filter = [regex]'(?i)H\.NotifyIcon|TryCreate failed|TaskbarIcon|taskbar|resident shell|single-instance|front door|Win32Exception|software rendering'
    $tokens = $filter.Matches(($lines -join ' ')) | ForEach-Object Value | Sort-Object -Unique
    Write-Host "Startup log markers: $($tokens -join ', ')"
}
if ([ShellState]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero) {
    Write-Host 'Starting the standard Windows shell in the test session'
    Start-Process -FilePath "$env:WINDIR\explorer.exe"
    foreach ($attempt in 1..30) {
        Start-Sleep -Seconds 1
        if ([ShellState]::FindWindow('Shell_TrayWnd',$null) -ne [IntPtr]::Zero) { break }
    }
}
Show-Shell
if ([ShellState]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero) { throw 'No notification area in the test session' }
# Continue through the same assertions with the same shipped binary.
$app = Join-Path $env:LOCALAPPDATA 'Programs\Modus\Modus.exe'
foreach ($mode in 'system','software') {
    if ($mode -eq 'software') {
        $wpf = 'HKCU:\Software\Microsoft\Avalon.Graphics'
        New-Item -Path $wpf -Force | Out-Null
        New-ItemProperty -Path $wpf -Name DisableHWAcceleration -PropertyType DWord -Value 1 -Force | Out-Null
    }
    Test-Release $app
    Write-Host "PASS actual Explorer desktop, $mode rendering preference"
}
Install-Quietly (Join-Path (Split-Path $app) 'unins000.exe')
if (Test-Path $app) { throw 'Uninstall left the executable in place.' }
Write-Host 'PASS uninstall after Explorer workflow'


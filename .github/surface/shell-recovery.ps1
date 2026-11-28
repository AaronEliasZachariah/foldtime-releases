$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'This test requires an isolated GitHub-hosted runner.'}
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Security.Cryptography;
public static class QaTray {
    [StructLayout(LayoutKind.Sequential)] struct Id {public uint Size;public IntPtr Window;public uint IdNumber;public Guid Guid;}
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int L,T,R,B;}
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
    [DllImport("shell32.dll")] static extern int Shell_NotifyIconGetRect(ref Id id,out Rect rect);
    public static bool HasIcon(string executable) {
        byte[] bytes;
        using(var sha=SHA256.Create()){bytes=sha.ComputeHash(Encoding.UTF8.GetBytes(executable+"_"));}
        Array.Resize(ref bytes,16);
        var id=new Id{Size=(uint)Marshal.SizeOf(typeof(Id)),Guid=new Guid(bytes)}; Rect r;
        return Shell_NotifyIconGetRect(ref id,out r)==0 && r.R>r.L && r.B>r.T;
    }
}
'@
function Wait([scriptblock]$op,[string]$label,[int]$sec=45){
    $end=[DateTime]::UtcNow.AddSeconds($sec)
    do{if(& $op){return};Start-Sleep -Milliseconds 250}while([DateTime]::UtcNow -lt $end)
    throw "Timed out waiting for $label"
}
function Setup([string]$exe){$p=Start-Process $exe -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-','/TASKS=' -PassThru -Wait;if($p.ExitCode -ne 0){throw "Installer exit $($p.ExitCode)"}}
$version='0.25.0-qa.tray.20261128.1'
$name="ModusSetup-$version.exe"
$setup=Join-Path $env:RUNNER_TEMP $name
Invoke-WebRequest -UseBasicParsing "https://github.com/AaronEliasZachariah/modus-releases/releases/download/v$version/$name" -OutFile $setup
if((Get-FileHash $setup).Hash -ne 'B691EB09BD4B58FAC9F69005A8D3892BAA17977EF5C8E20D010B7EF041CFEBC2'){throw 'QA package checksum mismatch'}
$dir=Join-Path $env:LOCALAPPDATA 'Programs\Modus'
$app=Join-Path $dir 'Modus.exe'
$cli=Join-Path $dir 'cli\modus.exe'
$env:MODUS_DATA_DIR=[IO.Directory]::CreateDirectory((Join-Path $env:RUNNER_TEMP 'recovery-data')).FullName
$env:MODUS_CONFIG=Join-Path $env:MODUS_DATA_DIR 'workflows.json'
$env:MODUS_LICENSE_DIR=[IO.Directory]::CreateDirectory((Join-Path $env:MODUS_DATA_DIR 'licence')).FullName
'{"version":1,"askOnArrival":false,"checkForUpdates":false,"workflows":[{"id":"recovery","name":"Sample","targets":[]}]}'|Set-Content $env:MODUS_CONFIG -Encoding ASCII
$winlogon='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$original=(Get-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -ErrorAction SilentlyContinue).AutoRestartShell
$session=(Get-Process -Id $pid).SessionId
if($session -eq 0 -or (Test-Path $dir)){throw 'Unexpected hosted desktop or pre-existing app'}
$explorer=Join-Path $env:WINDIR 'explorer.exe'
Setup $setup
try {
    foreach($p in @(Get-Process Modus -ErrorAction SilentlyContinue)){if($p.Path -eq $app){$p.Kill();$p.WaitForExit()}}
    if([QaTray]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero){Start-Process $explorer; Wait { [QaTray]::FindWindow('Shell_TrayWnd',$null) -ne [IntPtr]::Zero } 'initial taskbar'}
    # Only the disposable hosted shell in this job's session is restarted.
    New-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -Value 0 -PropertyType DWord -Force|Out-Null
    $owners=@(Get-Process explorer -ErrorAction Stop|Where-Object {$_.SessionId -eq $session -and $_.Path -eq $explorer})
    if(!$owners.Count){throw 'No matching hosted session shell'}
    foreach($owner in $owners){$owner.Kill();$owner.WaitForExit()}
    Wait {[QaTray]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero} 'taskbar teardown'
    $resident=Start-Process $app '--tray' -PassThru
    $listing=& $cli list --json | ConvertFrom-Json
    if($LASTEXITCODE -ne 0 -or $listing.workflows[0].id -ne 'recovery' -or $resident.HasExited){throw 'Resident did not answer without Explorer'}
    $logs=Join-Path $env:MODUS_DATA_DIR 'logs\modus*.log'
    if(!(Select-String -Path $logs -SimpleMatch 'Notification area unavailable' -Quiet)){throw 'Windows did not reject initial registration'}
    if([QaTray]::HasIcon($app)){throw 'Unexpected taskbar icon before shell returned'}
    Start-Process $explorer
    Wait {[QaTray]::FindWindow('Shell_TrayWnd',$null) -ne [IntPtr]::Zero} 'restored Explorer taskbar'
    Wait {[QaTray]::HasIcon($app)} 'Windows returning a non-empty rectangle for the Modus notification icon' 60
    $after=& $cli list --json|ConvertFrom-Json
    if($LASTEXITCODE -ne 0 -or $after.workflows[0].id -ne 'recovery' -or $resident.HasExited){throw 'Resident was replaced or failed after Explorer recovered'}
    Write-Host 'PASS the same Modus process served CLI during shell absence and its own notification icon reappeared after Explorer returned'
} finally {
    if($null -eq $original){Remove-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -ErrorAction SilentlyContinue}
    else {Set-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -Value $original}
    if([QaTray]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero){Start-Process $explorer}
    foreach($p in @(Get-Process Modus -ErrorAction SilentlyContinue)){if($p.Path -eq $app){$p.Kill();$p.WaitForExit()}}
    Setup (Join-Path $dir 'unins000.exe')
}

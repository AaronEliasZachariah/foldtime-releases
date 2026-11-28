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
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,IntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flags,IntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    public static bool HasIcon(string executable) {return IconBounds(executable)!=null;}
    public static void Click(int x,int y,bool right) {
        if(!SetCursorPos(x,y))throw new InvalidOperationException("Cursor could not be placed");
        System.Threading.Thread.Sleep(150);
        mouse_event(right?8u:2u,0,0,0,IntPtr.Zero);
        mouse_event(right?16u:4u,0,0,0,IntPtr.Zero);
    }
    public static int[] IconBounds(string executable) {
        byte[] bytes;
        using(var sha=SHA256.Create()){bytes=sha.ComputeHash(Encoding.UTF8.GetBytes(executable+"_"));}
        Array.Resize(ref bytes,16);
        var id=new Id{Size=(uint)Marshal.SizeOf(typeof(Id)),Guid=new Guid(bytes)}; Rect r;
        if(Shell_NotifyIconGetRect(ref id,out r)!=0 || r.R<=r.L || r.B<=r.T)return null;
        return new[] {r.L,r.T,r.R,r.B};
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
    Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
    [void][QaTray]::SetProcessDPIAware()
    $root=[Windows.Automation.AutomationElement]::RootElement
    $children=[Windows.Automation.TreeScope]::Descendants
    function MenuVisible {
        $byName=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Minimize all windows')
        foreach($item in $root.FindAll($children,$byName)){
            if($item.Current.ProcessId -eq $resident.Id -and !$item.Current.IsOffscreen -and $item.Current.ControlType -eq [Windows.Automation.ControlType]::MenuItem){return $true}
        }
        return $false
    }
    function ClickIcon {
        $r=[QaTray]::IconBounds($app)
        if(!$r){throw 'Windows no longer recognises the notification icon.'}
        [QaTray]::Click([int](($r[0]+$r[2])/2),[int](($r[1]+$r[3])/2),$true)
        Start-Sleep -Milliseconds 900
    }
    function EscapeMenu {
        [QaTray]::keybd_event(27,0,0,[IntPtr]::Zero)
        [QaTray]::keybd_event(27,0,2,[IntPtr]::Zero)
        Start-Sleep -Milliseconds 200
    }
    ClickIcon
    if(!(MenuVisible)){
        EscapeMenu
        $buttons=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
        $expand=$root.FindAll($children,$buttons)|Where-Object {
            !$_.Current.IsOffscreen -and ($_.Current.Name -match 'hidden icons|hidden icon menu|notification chevron' -or $_.Current.AutomationId -match 'Chevron|OverflowButton')
        }|Select-Object -First 1
        if(!$expand){throw 'Recovered icon registered but overflow control not exposed.'}
        $r=$expand.Current.BoundingRectangle
        [QaTray]::Click([int]($r.Left+$r.Width/2),[int]($r.Top+$r.Height/2),$false)
        Start-Sleep -Milliseconds 500
        $icon=$root.FindAll($children,$buttons)|Where-Object {!$_.Current.IsOffscreen -and $_.Current.Name -match '^Modus(?:$|[ :])'}|Select-Object -First 1
        if($icon){
            $r=$icon.Current.BoundingRectangle
            [QaTray]::Click([int]($r.Left+$r.Width/2),[int]($r.Top+$r.Height/2),$true)
        }else{ClickIcon}
    }
    Wait { MenuVisible } 'the recovered native tray menu item' 8
    Write-Host 'PASS real pointer opened the restored Modus menu and exposed its Minimize all windows item'
    [QaTray]::Click(10,10,$false)
    EscapeMenu
    Wait {!(MenuVisible)} 'closing the recovered menu' 5
    Write-Host 'PASS real mouse input opened the recovered Modus notification menu and its Minimize all windows item was visible, then dismissed'
} finally {
    if($null -eq $original){Remove-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -ErrorAction SilentlyContinue}
    else {Set-ItemProperty -LiteralPath $winlogon -Name AutoRestartShell -Value $original}
    if([QaTray]::FindWindow('Shell_TrayWnd',$null) -eq [IntPtr]::Zero){Start-Process $explorer}
    foreach($p in @(Get-Process Modus -ErrorAction SilentlyContinue)){if($p.Path -eq $app){$p.Kill();$p.WaitForExit()}}
    Setup (Join-Path $dir 'unins000.exe')
}

param([ValidateSet('capture','hotkey','second-profile','custom-root')][string]$Feature)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Requires a disposable GitHub-hosted guest.'}
$base='https://github.com/AaronEliasZachariah/modus-releases/releases/download/v0.25.0'
$installer=Join-Path $env:RUNNER_TEMP 'ModusSetup-0.25.0.exe'
Invoke-WebRequest -UseBasicParsing "$base/ModusSetup-0.25.0.exe" -OutFile $installer
if ((Get-FileHash $installer).Hash -ne 'A4AC1CE78C846EB2FBBD4795189BD54203481E7702A75BDAB8D0C83BFE9523E0'){throw 'Installer checksum mismatch.'}
function Setup([string]$path) {
    $p=Start-Process $path -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-','/TASKS=','/NOCANCEL' -PassThru -Wait
    if ($p.ExitCode -ne 0){throw "Setup exit $($p.ExitCode)"}
}
function Wait-For([scriptblock]$test,[string]$label) {
    $limit=[DateTime]::UtcNow.AddSeconds(40)
    do {$v=& $test;if($v){return $v};Start-Sleep -Milliseconds 180} while([DateTime]::UtcNow -lt $limit)
    throw "Timed out waiting for $label."
}
function FindControl($root,[string]$id){
    $c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
    $root.FindFirst([Windows.Automation.TreeScope]::Descendants,$c)
}
function Invoke-Control($root,[string]$id){
    $button=Wait-For {$b=FindControl $root $id;if($b -and $b.Current.IsEnabled){$b}} $id
    $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function MainHandle($proc){$proc.Refresh();if($proc.MainWindowHandle -ne [IntPtr]::Zero){$proc.MainWindowHandle}}
Add-Type -AssemblyName System.Windows.Forms,UIAutomationClient,UIAutomationTypes
$env:MODUS_DATA_DIR=[IO.Directory]::CreateDirectory((Join-Path $env:RUNNER_TEMP 'modus-qa')).FullName
$env:MODUS_CONFIG=Join-Path $env:MODUS_DATA_DIR 'workflows.json'
$env:MODUS_LICENSE_DIR=[IO.Directory]::CreateDirectory((Join-Path $env:MODUS_DATA_DIR 'licence')).FullName
$install=Join-Path $env:LOCALAPPDATA 'Programs/Modus'
$app=Join-Path $install 'Modus.exe'
$cli=Join-Path $install 'cli/modus.exe'
if(Test-Path $install){throw 'Unexpected existing Modus installation.'}
Setup $installer
try {
    # Setup can launch the app. Terminate only the installation just created on this empty runner.
    foreach($p in @(Get-Process Modus -ErrorAction SilentlyContinue)){if($p.Path -eq $app){$p.Kill();$p.WaitForExit()}}
    if($Feature -eq 'hotkey'){
        $source='using System; using System.Windows.Forms; public class QaSample { [STAThread] public static void Main() { Application.Run(new Form {Text="QA sample window",Width=330,Height=210}); } }'
        $sampleExe=Join-Path $env:RUNNER_TEMP 'ModusQaSample.exe'
        Add-Type $source -ReferencedAssemblies System.Windows.Forms -OutputAssembly $sampleExe -OutputType WindowsApplication
        Add-Type 'using System;using System.Runtime.InteropServices;public static class QaKey { [DllImport("user32.dll")]public static extern void keybd_event(byte k,byte s,uint f,IntPtr m); [DllImport("user32.dll")]public static extern bool IsZoomed(IntPtr h); }'
        $sample=Start-Process $sampleExe -PassThru
        try {
            $h=Wait-For {MainHandle $sample} 'new sample window'
            $workflow=@{id='keys';name='Keyboard fixture';hotkey='Ctrl+Shift+F8';targets=@(@{name='QA sample';match=@{titleRegex='^QA sample window$'};placement=@{monitor='primary';rect=@(0,0,1,1)};state='maximized'})}
            @{version=1;hideOthers='off';askOnArrival=$false;checkForUpdates=$false;monitors=@{primary=@{id=[Windows.Forms.Screen]::PrimaryScreen.DeviceName}};workflows=@($workflow)}|ConvertTo-Json -Depth 8|Set-Content $env:MODUS_CONFIG -Encoding UTF8
            $resident=Start-Process $app '--tray' -PassThru
            $listing=& $cli list --json|ConvertFrom-Json
            if($listing.license -ne 'trial' -or $listing.workflows[0].hotkey -ne 'Ctrl+Shift+F8' -or [QaKey]::IsZoomed($h)){throw 'Invalid initial fixture.'}
            foreach($key in 17,16,119){[QaKey]::keybd_event($key,0,0,[IntPtr]::Zero)}
            foreach($key in 119,16,17){[QaKey]::keybd_event($key,0,2,[IntPtr]::Zero)}
            [void](Wait-For {[QaKey]::IsZoomed($h)} 'registered shortcut maximising the existing window')
            $listing=& $cli list --json|ConvertFrom-Json
            if($listing.activeWorkflow -ne 'keys'){throw 'Shortcut did not activate the intended workflow.'}
            Write-Host 'PASS OS global shortcut maximised the same native window and set active workflow'
        } finally {if($sample -and !$sample.HasExited){$sample.Kill();$sample.WaitForExit()}}
    } else {
        $chromeExe=@($env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),$env:LOCALAPPDATA)|ForEach-Object {Join-Path $_ 'Google/Chrome/Application/chrome.exe'}|Where-Object {Test-Path $_}|Select-Object -First 1
        if(!$chromeExe){throw 'No installed Google Chrome on hosted runner.'}
        $web=[IO.Directory]::CreateDirectory((Join-Path $env:RUNNER_TEMP 'qa-pages')).FullName
        foreach($i in 1..3){"<title>QA capture $i</title><h1>QA capture $i</h1>"|Set-Content (Join-Path $web "$i.html") -Encoding ASCII}
        $port=19832
        $server=Start-Process python -WindowStyle Hidden -PassThru -ArgumentList '-m','http.server',"$port",'--bind','127.0.0.1','--directory',('"'+$web+'"')
        $urls=@(1..3|ForEach-Object {"http://127.0.0.1:$port/$_.html"})
        try {
            [void](Wait-For {try{(Invoke-WebRequest -UseBasicParsing -TimeoutSec 1 $urls[0]).StatusCode -eq 200}catch{$false}} 'local sample pages')
            if(Get-Process chrome -ErrorAction SilentlyContinue){throw 'Unexpected existing Chrome on a disposable hosted runner.'}
            $arguments=@('--profile-directory=Default','--no-first-run','--no-default-browser-check','--disable-sync','--disable-background-mode','--force-renderer-accessibility','--new-window')+$urls
            $expectedProfile='Default'
            if($Feature -eq 'second-profile'){
                $expectedProfile='Profile 1'
                $arguments[0]='--profile-directory="Profile 1"'
            } elseif($Feature -eq 'custom-root'){
                $arguments[0]='--user-data-dir="'+(Join-Path $env:RUNNER_TEMP 'custom-chrome-data')+'"'
            }
            $browser=Start-Process $chromeExe -ArgumentList $arguments -PassThru
            $h=Wait-For {MainHandle $browser} 'isolated Chrome profile window'
            $chrome=[Windows.Automation.AutomationElement]::FromHandle($h)
            $title=Wait-For {$s=$chrome.Current.Name;if($s -match 'QA capture [123]'){$s}} 'first synthetic page'
            '{"version":1,"hideOthers":"off","workflows":[{"id":"capture","name":"Capture sample","targets":[]}]}'|Set-Content $env:MODUS_CONFIG -Encoding UTF8
            $before=(Get-FileHash $env:MODUS_CONFIG).Hash
            $editor=Start-Process $app '--editor' -PassThru
            $root=[Windows.Automation.AutomationElement]::FromHandle((Wait-For {MainHandle $editor} 'Modus editor'))
            Invoke-Control $root 'CaptureButton'
            [void](Wait-For {$m=FindControl $root 'SaveBarMessage';$m -and $m.Current.Name -like 'Captured *'} 'Capture completion')
            if((Get-FileHash $env:MODUS_CONFIG).Hash -ne $before){throw 'Capture changed saved settings before Save.'}
            Invoke-Control $root 'UndoButton'
            Invoke-Control $root 'RedoButton'
            if($Feature -eq 'custom-root'){
                Invoke-Control $root 'ChromeRow'
                $inspector=Wait-For {FindControl $root 'InspectorScroll'} 'Chrome inspector'
                $edits=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Edit)
                $profileField=Wait-For {
                    foreach($field in $inspector.FindAll([Windows.Automation.TreeScope]::Descendants,$edits)){
                        $pattern=$field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                        if($pattern.Current.Value -eq ''){return $pattern}
                    }
                } 'unresolved custom profile directory'
                $profileField.SetValue('Default')
            }
            Invoke-Control $root 'SaveButton'
            try { [void](Wait-For {(Get-FileHash $env:MODUS_CONFIG).Hash -ne $before} 'Save changes') }
            catch {
                $errors=FindControl $root 'SaveErrorBand'
                if($errors -and !$errors.Current.IsOffscreen){
                    $c=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Text)
                    $messages=@($errors.FindAll([Windows.Automation.TreeScope]::Descendants,$c)|ForEach-Object {$_.Current.Name})
                    Write-Host ("Editor validation: "+($messages -join ' | '))
                }
                throw
            }
            $saved=(Get-Content $env:MODUS_CONFIG -Raw|ConvertFrom-Json).workflows[0]
            if(@($saved.chrome).Count -ne 1 -or @($saved.chrome)[0].profileDirectory -ne $expectedProfile){throw "Captured wrong Chrome profile; expected $expectedProfile."}
            Write-Host "PASS saved Chrome profile $expectedProfile ($Feature)"
            $captured=@($saved.chrome|ForEach-Object {$_.urls})
            $count=@($captured|Where-Object {$_ -in $urls}).Count
            $ordered=($captured -join '|') -eq ($urls -join '|')
            $original=$title -eq $chrome.Current.Name
            Write-Host "Chrome $((Get-Item $chromeExe).VersionInfo.ProductVersion), captured $count/3 URLs, order $ordered, original selected tab $original."
            if(!$ordered -or !$original){throw 'Captured Chrome workflow failed acceptance.'}
            Write-Host 'PASS captured 3 real Chrome tabs in order, original selection restored, undo/redo/save'
        } finally {
            foreach($p in @($editor,$browser,$server)){if($p -and !$p.HasExited){$p.Kill();$p.WaitForExit()}}
        }
    }
} finally {
    foreach($p in @(Get-Process Modus -ErrorAction SilentlyContinue)){if($p.Path -eq $app){$p.Kill();$p.WaitForExit()}}
    Setup (Join-Path $install 'unins000.exe')
}

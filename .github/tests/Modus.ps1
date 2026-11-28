function Test-Release([string]$app) {
    $env:MODUS_DATA_DIR = Join-Path $env:RUNNER_TEMP 'ModusData'
    $configDir = Join-Path $env:APPDATA 'Modus'
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    $primary = [System.Windows.Forms.Screen]::PrimaryScreen
    $sample = @{
        version=1
        hideOthers='off'
        monitors=@{ primary=@{id=$primary.DeviceName;note='Primary display'} }
        workflows=@(@{
            id='sample';name='Window placement sample'
            targets=@(@{
                name='Sample window'; match=@{titleRegex='^Published workflow sample$'}
                placement=@{monitor='primary';rect=@(0.1,0.1,0.8,0.8)}
                state='maximized'
            })
        })
    }
    $sample | ConvertTo-Json -Depth 9 | Set-Content (Join-Path $configDir 'workflows.json') -Encoding UTF8
    $cli = Join-Path (Split-Path $app) 'cli\modus.exe'
    $sampleExe = Join-Path $env:RUNNER_TEMP 'WorkflowSample.exe'
    if (!(Test-Path $sampleExe)) {
        $source = 'using System; using System.Windows.Forms; public class WorkflowSample { [STAThread] public static void Main() { Application.Run(new Form { Text="Published workflow sample", Width=370, Height=241 }); } }'
        Add-Type -TypeDefinition $source -ReferencedAssemblies System.Windows.Forms -OutputAssembly $sampleExe -OutputType WindowsApplication
    }
    $sampleWindow = Start-Process -FilePath $sampleExe -PassThru
    try {
        $version = & $cli --version
        if ($LASTEXITCODE -ne 0 -or "$version" -notmatch '0\.25\.0') { throw "Unexpected installed CLI version: $version" }
        $rows = & $cli list --json | ConvertFrom-Json
        if ($rows.status -eq 'unreachable') {
            Write-Host 'Cold-start CLI did not establish a connection. Checking the explicit desktop launch.'
            $started = Start-Process -FilePath $app -ArgumentList '--tray' -PassThru
            Start-Sleep -Seconds 12
            $started.Refresh()
            Write-Host "Manual launch exited: $($started.HasExited); code: $($started.ExitCode)"
            $events = @(Get-WinEvent -FilterHashtable @{LogName='Application';StartTime=(Get-Date).AddMinutes(-4)} -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -in '.NET Runtime','Application Error','Windows Error Reporting' -and $_.Message -match '(?i)Modus' })
            foreach ($ev in $events) {
                $facts = $ev.Message -split '\r?\n' | Where-Object { $_ -match '(?i)^Exception|^Description|^Faulting (application name|module name)|^Framework Version|^CoreCLR Version|^.*Exception:' } | Select-Object -First 6
                Write-Host "Event $($ev.Id): $($facts -join ' / ')"
            }
            $log = Get-ChildItem "$env:MODUS_DATA_DIR\logs" -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($log) {
                $exceptions = Select-String -Path $log.FullName -Pattern '(?:[a-zA-Z0-9_]+\.)*[a-zA-Z0-9_]+Exception' -AllMatches | ForEach-Object { $_.Matches.Value } | Select-Object -Unique
                Write-Host "Desktop log created; exception types: $($exceptions -join ', ')"
            } else { Write-Host 'No desktop log was created' }
            $retry = & $cli list --json | ConvertFrom-Json
            Write-Host "CLI status after explicit launch: $($retry.status)"
            throw 'Cold CLI launch did not start the resident app in time'
        }
        if ($LASTEXITCODE -ne 0 -or $rows.product -ne 'Modus' -or $rows.license -ne 'trial' -or $rows.workflows.id -notcontains 'sample') { throw "Installed CLI did not return the trial and sample workflow: $($rows.status) $($rows.message)" }
        Write-Host 'PASS installed CLI version, trial and sample workflow listing'
        $form = Wait-For {
            $sampleWindow.Refresh()
            if ($sampleWindow.HasExited) { throw "Synthetic window exited $($sampleWindow.ExitCode)" }
            if ($sampleWindow.MainWindowHandle -ne 0) { [System.Windows.Automation.AutomationElement]::FromHandle($sampleWindow.MainWindowHandle) }
        } 'synthetic form'
        if ($form.Current.Name -ne 'Published workflow sample') { throw 'Wrong form window' }
        $state = $form.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern)
        if ("$($state.Current.WindowVisualState)" -ne 'Normal') { throw 'Sample form was already maximized' }
        $activated = & $cli activate sample --json | ConvertFrom-Json
        if ($activated.status -notin 'activated','activated-with-issues') {
            throw "Activation failed: $($activated.status) $($activated.message)"
        }
        if ($activated.status -eq 'activated-with-issues') {
            $details = $activated.issues | ConvertTo-Json -Compress
            if ($details -notmatch 'display|primary|monitor') { throw "Unexpected activation issue: $details" }
            Write-Host "Live primary display fallback: $details"
        }
        [void](Wait-For { "$($state.Current.WindowVisualState)" -eq 'Maximized' } 'workflow maximising the sample form')
        $rows = & $cli list --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $rows.activeWorkflow -ne 'sample') { throw 'Active workflow mismatch' }
        Write-Host 'PASS real sample window maximised and active workflow confirmed'
    } finally {
        if (!$sampleWindow.HasExited) { [void]$sampleWindow.CloseMainWindow(); if (!$sampleWindow.WaitForExit(5000)) { $sampleWindow.Kill(); $sampleWindow.WaitForExit() } }
        foreach ($process in @(Get-Process -Name 'Modus' -ErrorAction SilentlyContinue)) {
            if ($process.Path -eq $app) { $process.Kill(); $process.WaitForExit() }
        }
    }
}

function Test-Release([string]$app) {
    $configDir = Join-Path $env:APPDATA 'Modus'
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    $sample = @{version=1;workflows=@(@{id='sample';name='Window placement sample';targets=@(@{name='Sample window';match=@{titleRegex='^Published workflow sample$'};state='maximized'})})}
    $sample | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $configDir 'workflows.json') -Encoding UTF8
    $sampleFile = Join-Path $env:RUNNER_TEMP 'workflow-sample.ps1'
    $fixture = 'Add-Type -AssemblyName System.Windows.Forms; $form=[Windows.Forms.Form]::new(); $form.Text="Published workflow sample"; $form.Width=370; $form.Height=241; [void]$form.ShowDialog()'
    $fixture | Set-Content $sampleFile -Encoding UTF8
    $sampleWindow = Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile','-STA','-File',('"' + $sampleFile + '"') -PassThru
    $cli = Join-Path (Split-Path $app) 'cli\modus.exe'
    try {
        $top = [System.Windows.Automation.AutomationElement]::RootElement
        $nameProperty = [System.Windows.Automation.AutomationElement]::NameProperty
        $form = Wait-For { Find-Element $top $nameProperty 'Published workflow sample' } 'synthetic form'
        $version = & $cli --version
        if ($LASTEXITCODE -ne 0 -or "$version" -notmatch '0\.25\.0') { throw "Unexpected installed CLI version: $version" }
        $rows = & $cli list --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $rows.product -ne 'Modus' -or $rows.license -ne 'trial' -or $rows.workflows.id -notcontains 'sample') { throw 'Installed CLI did not return the trial and sample workflow' }
        $state = $form.GetCurrentPattern([System.Windows.Automation.WindowPattern]::Pattern)
        if ("$($state.Current.WindowVisualState)" -ne 'Normal') { throw 'Sample form was already maximized' }
        $activated = & $cli activate sample --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or !$activated.ok) { throw "Activation failed: $($activated.status) $($activated.message)" }
        [void](Wait-For { "$($state.Current.WindowVisualState)" -eq 'Maximized' } 'workflow maximising the sample form')
        $rows = & $cli list --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $rows.activeWorkflow -ne 'sample') { throw 'Active workflow mismatch' }
        Write-Host 'PASS CLI version, trial, workflow list, actual window activation and active workflow'
    } finally {
        if (!$sampleWindow.HasExited) { $sampleWindow.Kill(); $sampleWindow.WaitForExit() }
        foreach ($process in @(Get-Process -Name 'Modus' -ErrorAction SilentlyContinue)) {
            if ($process.Path -eq $app) { $process.Kill(); $process.WaitForExit() }
        }
    }
}


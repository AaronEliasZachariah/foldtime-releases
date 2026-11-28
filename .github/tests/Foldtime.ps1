function Test-Release([string]$app) {
    $p = Start-Process -FilePath $app -PassThru
    try {
        $window = Wait-For { $p.Refresh(); if ($p.HasExited) { throw 'Foldtime closed on launch' }; if ($p.MainWindowHandle -ne 0) { [System.Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle) } } 'installed clock window'
        $id = [System.Windows.Automation.AutomationElement]::AutomationIdProperty
        function Button([string]$key) {
            Wait-For { Find-Element $window $id $key } $key
        }
        function Invoke-Button([string]$key) {
            (Button $key).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        }
        Invoke-Button 'ResetButton'
        [void](Wait-For { (Button 'StartButton').Current.Name -eq 'Start timer' } 'ready timer')
        Invoke-Button 'StartButton'
        [void](Wait-For { (Button 'StartButton').Current.Name -eq 'Pause timer' } 'running timer')
        Start-Sleep -Seconds 2
        Invoke-Button 'StartButton'
        [void](Wait-For { (Button 'StartButton').Current.Name -eq 'Resume timer' } 'paused timer')
        Invoke-Button 'ModeButton'
        [void](Wait-For { (Button 'ModeButton').Current.Name -eq 'Show countdown' } '24-hour clock')
        Invoke-Button 'ModeButton'
        [void](Wait-For { (Button 'ModeButton').Current.Name -eq 'Show 24-hour clock' } 'countdown mode')
        Invoke-Button 'FullScreenButton'
        [void](Wait-For { (Button 'FullScreenButton').Current.Name -eq 'Exit full screen' } 'fullscreen')
        Invoke-Button 'FullScreenButton'
        [void](Wait-For { (Button 'FullScreenButton').Current.Name -eq 'Full screen' } 'restored window')
        Write-Host 'PASS timer start, pause, wall clock, countdown and fullscreen'
    } finally {
        if (!$p.HasExited) { [void]$p.CloseMainWindow(); if (!$p.WaitForExit(12000)) { $p.Kill(); throw 'Clock did not close normally' } }
    }
}


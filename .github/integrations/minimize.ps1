$ErrorActionPreference = 'Stop'
# These operations change the desktop, so keep the fixture on a disposable hosted Windows VM.
. "$PSScriptRoot\..\tests\release.ps1" -Product Modus -Architecture x64
Install-Quietly $setup
$cli = Join-Path $installDir 'cli\modus.exe'
$fixture = Start-Process -FilePath (Join-Path $env:RUNNER_TEMP 'WorkflowSample.exe') -PassThru
$tray = Start-Process -FilePath $app -ArgumentList '--tray' -PassThru
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class FixtureWindow { [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd); [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd); }'
try {
    $handle = Wait-For { $fixture.Refresh(); if ($fixture.MainWindowHandle -ne 0) { $fixture.MainWindowHandle } } 'sample window'
    function Wait-Minimised([bool]$value) {
        [void](Wait-For { $fixture.Refresh(); !$fixture.HasExited -and [FixtureWindow]::IsWindow($handle) -and [FixtureWindow]::IsIconic($handle) -eq $value } "original fixture minimised=$value")
    }
    $listing = & $cli list --json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $listing.workflows.id -notcontains 'sample') { throw 'The synthetic workflow is missing' }
    foreach ($entry in 'CLI','MCP') {
        Wait-Minimised $false
        if ($entry -eq 'CLI') {
            $reply = & $cli minimize-all --json | ConvertFrom-Json
            if ($LASTEXITCODE -ne 0 -or $reply.status -ne 'minimized') { throw "CLI minimisation returned $($reply.status)" }
        } else {
            & python "$PSScriptRoot\mcp.py" $cli
            if ($LASTEXITCODE -ne 0) { throw 'MCP minimisation failed' }
        }
        Wait-Minimised $true
        $reply = & $cli activate sample --json | ConvertFrom-Json
        if ($reply.status -notin 'activated','activated-with-issues') { throw "Could not restore fixture: $($reply.status)" }
        Wait-Minimised $false
        Write-Host "PASS $entry minimised the original live window; reactivation restored the same window and process"
    }
} finally {
    if (!$fixture.HasExited) { [void]$fixture.CloseMainWindow(); $fixture.WaitForExit(4000) | Out-Null }
    foreach ($process in @(Get-Process -Name Modus -ErrorAction SilentlyContinue)) {
        if ($process.Path -eq $app) { $process.Kill(); $process.WaitForExit() }
    }
    Install-Quietly (Join-Path $installDir 'unins000.exe')
}

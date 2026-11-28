$ErrorActionPreference = 'Stop'
$volume = Get-CimInstance Win32_LogicalDisk -Filter "VolumeName='QAOUTPUT'"
if (!$volume) { throw 'QA output volume is missing' }
$report = Join-Path ($volume.DeviceID + '\') 'QA.LOG'
function Write-Result([string]$message) { [IO.File]::AppendAllText($report, $message + [Environment]::NewLine) }
$ok = $true
try {
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Result ("QA_DESKTOP $($os.Caption) $($os.Version) build $($os.BuildNumber)")
    $env:RUNNER_TEMP = Join-Path $env:TEMP 'ReleaseChecks'
    $env:RUNNER_ARCH = $env:PROCESSOR_ARCHITECTURE
    New-Item -ItemType Directory -Force -Path $env:RUNNER_TEMP | Out-Null
    if ($env:COMPUTERNAME -ne 'QA-W10-LTSC' -or $os.BuildNumber -ne '19044' -or $os.ProductType -ne 1) { throw 'Incorrect test desktop' }
    foreach ($product in 'Foldtime','Modus') {
        try {
            Write-Result ("QA_BEGIN $product")
            & "$PSScriptRoot\tests\release.ps1" -Product $product -Architecture x64 -InstallerDirectory "$PSScriptRoot\assets" *>&1 | ForEach-Object { Write-Result ($_.ToString()) }
            Write-Result ("QA_PRODUCT_PASS $product")
        } catch {
            Write-Result ("QA_PRODUCT_FAIL $product $($_.Exception.Message) $($_.InvocationInfo.ScriptLineNumber)")
            $ok = $false
        }
    }
} catch {
    Write-Result ("QA_ERROR $($_.Exception.Message)")
    $ok = $false
} finally {
    if ($ok) { Write-Result ('QA_RESULT PASS') } else { Write-Result ('QA_RESULT FAIL') }
}

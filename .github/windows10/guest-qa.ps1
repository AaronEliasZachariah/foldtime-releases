$ErrorActionPreference = 'Stop'
$serial = [System.IO.Ports.SerialPort]::new('COM1',115200,'None',8,'One')
$serial.Open()
$ok = $true
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $serial.WriteLine("QA_DESKTOP $($os.Caption) $($os.Version) build $($os.BuildNumber)")
    $env:RUNNER_TEMP = Join-Path $env:TEMP 'ReleaseChecks'
    $env:RUNNER_ARCH = $env:PROCESSOR_ARCHITECTURE
    New-Item -ItemType Directory -Force -Path $env:RUNNER_TEMP | Out-Null
    if ($env:COMPUTERNAME -ne 'QA-W10-LTSC' -or $os.BuildNumber -ne '19044' -or $os.ProductType -ne 1) { throw 'Incorrect test desktop' }
    foreach ($product in 'Foldtime','Modus') {
        try {
            $serial.WriteLine("QA_BEGIN $product")
            & "$PSScriptRoot\tests\release.ps1" -Product $product -Architecture x64 -InstallerDirectory "$PSScriptRoot\assets" *>&1 | ForEach-Object { $serial.WriteLine($_.ToString()) }
            $serial.WriteLine("QA_PRODUCT_PASS $product")
        } catch {
            $serial.WriteLine("QA_PRODUCT_FAIL $product $($_.Exception.Message) $($_.InvocationInfo.ScriptLineNumber)")
            $ok = $false
        }
    }
} catch {
    $serial.WriteLine("QA_ERROR $($_.Exception.Message)")
    $ok = $false
} finally {
    if ($ok) { $serial.WriteLine('QA_RESULT PASS') } else { $serial.WriteLine('QA_RESULT FAIL') }
    $serial.Close()
}


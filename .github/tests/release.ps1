[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Foldtime','Modus')][string]$Product,
    [Parameter(Mandatory)][ValidateSet('arm64','x64')][string]$Architecture,
    [string]$InstallerDirectory,
    [switch]$Candidate
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($InstallerDirectory) {
    $drive = (Get-Item -LiteralPath $InstallerDirectory).PSDrive.Name + ':'
    $volume = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$drive'"
    if ($env:COMPUTERNAME -ne 'QA-W10-LTSC' -or $volume.DriveType -ne 5 -or $volume.VolumeName -ne 'PLATFORMQA') { throw 'Incorrect offline test guest or release CD' }
} elseif ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Use a clean, disposable GitHub-hosted Windows runner.'
}
$release = @{
    Foldtime = @{ version='1.3.0'; x64='8e2dd9962d94c73b2fa2a8b283c9026a5985a3364f41c8d520adf2d398665807'; arm64='13375185023a2601f23e10001ec252de9dbc4c557de7b18eebe88765a0230c0a' }
    Modus = @{ version='0.25.1'; x64='8764d01fd358c2eb839ce403cf17c3bb4e39a416fbaa27a5f499bbdfca6f4b55'; arm64='30c143e97f86d9d6e6a8ec1b14f460408f28028d499bb5d5cef62f6b5be5a684' }
}[$Product]
if ($Candidate) {
    if ($Product -ne 'Modus' -or $InstallerDirectory) { throw 'Invalid candidate selection' }
    $release = Import-PowerShellDataFile "$PSScriptRoot\..\arm-candidate\candidate.psd1"
}
$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpu = @(Get-CimInstance Win32_VideoController | ForEach-Object { "$($_.Name) / $($_.DriverVersion)" })
Write-Host "Environment: $($os.Caption), build $($os.BuildNumber); runner $env:RUNNER_ARCH; CPU $($cpu.Name); display $($gpu -join ', ')"
$base = "https://github.com/AaronEliasZachariah/$($Product.ToLowerInvariant())-releases/releases/download/v$($release.version)"
$suffix = if ($Architecture -eq 'arm64') { 'Arm64Setup' } else { 'Setup' }
$name = "$Product$suffix-$($release.version).exe"
if ($InstallerDirectory) {
    $setup = Join-Path $InstallerDirectory $name
    $sidecar = Get-Content -LiteralPath "$setup.sha256" -Raw
} else {
    $setup = Join-Path $env:RUNNER_TEMP $name
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$name" -OutFile $setup
    $sidecar = (Invoke-WebRequest -UseBasicParsing -Uri "$base/$name.sha256").Content
}
if ($sidecar -is [byte[]]) { $sidecar = [Text.Encoding]::UTF8.GetString($sidecar) }
$digest = (Get-FileHash $setup).Hash
if ($digest -ne $release[$Architecture] -or $sidecar.Trim() -notmatch ('^'+$digest+'\s+\*?'+[regex]::Escape($name)+'$')) { throw 'Installer checksum mismatch' }
Write-Host "PASS checksum $digest; installer Authenticode: $((Get-AuthenticodeSignature $setup).Status)"
function Install-Quietly([string]$file) {
    $p = Start-Process $file -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-' -PassThru -Wait
    if ($p.ExitCode -ne 0) { throw "Setup or uninstall exited $($p.ExitCode)" }
}
function Wait-For([scriptblock]$test, [string]$label) {
    $limit = [DateTime]::UtcNow.AddSeconds(35)
    do {
        $value = & $test
        if ($value) { return $value }
        Start-Sleep -Milliseconds 250
    } until ([DateTime]::UtcNow -gt $limit)
    throw "Timed out waiting for $label"
}
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, PresentationCore, System.Windows.Forms
function Find-Element($root, $property, [string]$value) {
    $condition = [System.Windows.Automation.PropertyCondition]::new($property,$value)
    return $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
}
$installDir = Join-Path $env:LOCALAPPDATA "Programs\$Product"
if (Test-Path -LiteralPath $installDir) { throw 'The runner already contains an installation.' }
Install-Quietly $setup
$app = Join-Path $installDir "$Product.exe"
$pe = [IO.BinaryReader]::new([IO.File]::OpenRead($app))
try {
    $pe.BaseStream.Position = 60
    $pe.BaseStream.Position = $pe.ReadInt32() + 4
    $machine = $pe.ReadUInt16()
} finally { $pe.Dispose() }
$expected = if ($Architecture -eq 'arm64') { 0xAA64 } else { 0x8664 }
if ($machine -ne $expected) { throw "Unexpected installed PE machine $machine" }
Write-Host "PASS installed PE architecture $Architecture; executable Authenticode: $((Get-AuthenticodeSignature $app).Status)"
if ($Candidate) {
    $version = (Get-Item $app).VersionInfo
    if ($version.ProductVersion -ne $release.productVersion -or $version.FileVersion -ne $release.fileVersion) {
        throw "Installed candidate identity mismatch: $($version.ProductVersion) / $($version.FileVersion)"
    }
    Write-Host "PASS installed candidate identity $($version.ProductVersion) / $($version.FileVersion)"
}
. "$PSScriptRoot\$Product.ps1"
$wpf = 'HKCU:\Software\Microsoft\Avalon.Graphics'
if ($InstallerDirectory -and (Test-Path $wpf)) {
    Remove-ItemProperty $wpf -Name DisableHWAcceleration -ErrorAction SilentlyContinue
}
foreach ($renderMode in 'system','software') {
    if ($renderMode -eq 'software') {
        New-Item -Path $wpf -Force | Out-Null
        New-ItemProperty -Path $wpf -Name DisableHWAcceleration -PropertyType DWord -Value 1 -Force | Out-Null
        if ((Get-ItemProperty $wpf).DisableHWAcceleration -ne 1) { throw 'Software rendering preference was not set' }
    }
    Test-Release $app
    Write-Host "PASS $Product $($release.version) $Architecture with $renderMode rendering preference"
}
Install-Quietly (Join-Path $installDir 'unins000.exe')
if (Test-Path $app) { throw 'Uninstall left the executable in place.' }
Write-Host 'PASS uninstall'

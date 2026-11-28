$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:GITHUB_REPOSITORY -ne 'AaronEliasZachariah/foldtime-releases') {
    throw 'This job only provisions its disposable public GitHub Actions runner.'
}
function Run-Native([string]$file, [string[]]$arguments) {
    & $file @arguments
    if ($LASTEXITCODE -ne 0) { throw "$file failed with exit $LASTEXITCODE" }
}
function Get-OwnDisk([string]$image) {
    if (!$env:QA_ROOT -or ![IO.Path]::IsPathFullyQualified($image)) { throw 'The ephemeral image root is missing.' }
    $wanted = Join-Path $env:QA_ROOT 'evaluation.vhd'
    if ([IO.Path]::GetFullPath($image) -ne $wanted) { throw 'Incorrect test file.' }
    $diskImage = Get-DiskImage -ImagePath $wanted -ErrorAction Stop
    if (!$diskImage.Attached -or $diskImage.ImagePath -ne $wanted) { throw 'Wrong virtual disk image.' }
    $volumeDisk = @($diskImage | Get-Disk)
    if ($volumeDisk.Count -ne 1 -or $volumeDisk[0].IsBoot -or $volumeDisk[0].IsSystem -or $volumeDisk[0].Number -eq 0 -or $volumeDisk[0].BusType -ne 'File Backed Virtual') {
        throw 'Could not identify a unique non-system attached file-backed disk.'
    }
    return $volumeDisk[0]
}
function Get-OwnVolume($disk, [string]$label) {
    $volumes = @($disk | Get-Partition | Get-Volume -ErrorAction SilentlyContinue | Where-Object FileSystemLabel -eq $label)
    if ($volumes.Count -ne 1) { throw "Expected one $label partition on test image." }
    if (!$volumes[0].DriveLetter) {
        $part = $volumes[0] | Get-Partition
        $part | Add-PartitionAccessPath -AssignDriveLetter
        $volumes = @($part | Get-Volume)
    }
    return "$($volumes[0].DriveLetter):\"
}

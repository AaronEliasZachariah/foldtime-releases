. "$PSScriptRoot\common.ps1"
if (!$env:QA_ROOT) { throw 'No staged image.' }
$vhd = Join-Path $env:QA_ROOT 'evaluation.vhd'
if (!(Test-Path -LiteralPath $vhd)) { throw 'No disposable disk to inspect.' }
if ((Get-DiskImage -ImagePath $vhd).Attached) { Dismount-DiskImage -ImagePath $vhd }
$null = Mount-DiskImage -ImagePath $vhd -Access ReadOnly
try {
    $disk = Get-OwnDisk $vhd
    $result = Join-Path (Get-OwnVolume $disk QAOUTPUT) 'QA.LOG'
    if (Test-Path -LiteralPath $result) { $lines = @(Get-Content -LiteralPath $result) } else { $lines = @() }
    $lines | ForEach-Object { Write-Host $_ }
    if (!$lines.Contains('QA_RESULT PASS') -or !$lines.Contains('QA_PRODUCT_PASS Foldtime') -or !$lines.Contains('QA_PRODUCT_PASS Modus') -or -not ($lines -match '^QA_DESKTOP .*19044')) {
        $win = Get-OwnVolume $disk QAWINDOWS
        foreach ($sub in 'Windows\Panther\setuperr.log','Windows\Panther\setupact.log','Windows\Panther\UnattendGC\setuperr.log','Windows\Panther\UnattendGC\setupact.log') {
            $log = Join-Path $win $sub
            if (Test-Path -LiteralPath $log) {
                Write-Host "$sub, $((Get-Item $log).Length) bytes"
                Get-Content -LiteralPath $log -Tail 100 | Where-Object { $_ -match 'error|failed|oobe|specialize' -and $_ -notmatch 'pass(word)?|account|logon|unattend\.xml' } | Select-Object -Last 5
            }
        }
        throw 'Windows 10 desktop acceptance has no complete passing result.'
    }
} finally { Dismount-DiskImage -ImagePath $vhd }

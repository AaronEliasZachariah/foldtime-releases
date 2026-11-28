. "$PSScriptRoot\common.ps1"
if (!$env:QA_ROOT) { throw 'Prepared image missing.' }
$vhd = Join-Path $env:QA_ROOT 'evaluation.vhd'
$iso = Join-Path $env:QA_ROOT 'fixtures.iso'
Get-Item -LiteralPath $vhd,$iso | Select-Object Name,Length
$hyper = Get-Service vmms -ErrorAction SilentlyContinue
$vm = $null
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Write-Host "Disposable host CPU: $($cpu.Name); virtualisation exposed: $($cpu.VirtualizationFirmwareEnabled)"
if ($hyper -and $hyper.Status -eq 'Running' -and (Get-Command New-VM -ErrorAction SilentlyContinue)) {
    $vmName = 'ReleaseQA-' + [guid]::NewGuid().ToString('N')
    try {
        $vm = New-VM -Name $vmName -Generation 1 -MemoryStartupBytes 4GB -VHDPath $vhd -Path $env:QA_ROOT
        Set-VM -VM $vm -AutomaticCheckpointsEnabled $false
        Set-VMProcessor -VM $vm -Count 2
        $dvd = Get-VMDvdDrive -VM $vm
        if ($dvd) { Set-VMDvdDrive -VMDvdDrive $dvd -Path $iso }
        else { Add-VMDvdDrive -VM $vm -Path $iso }
        Start-VM -VM $vm -ErrorAction Stop
    } catch {
        Write-Warning ('Hyper-V was unavailable on the ephemeral runner: ' + $_.Exception.Message)
        if ($vm) { Remove-VM -VM $vm -Force }
        $vm = $null
    }
}
if ($vm) {
    try {
        $limit = [DateTime]::UtcNow.AddMinutes(30)
        do {
            Start-Sleep 25
            $vm = Get-VM -Id $vm.Id
            Write-Host "Guest state $($vm.State), uptime $($vm.Uptime)"
        } while ($vm.State -ne 'Off' -and [DateTime]::UtcNow -lt $limit)
        if ($vm.State -ne 'Off') { throw 'Guest did not finish its acceptance tests in time.' }
    } finally {
        if ((Get-VM -Id $vm.Id).State -ne 'Off') { Stop-VM -VM $vm -TurnOff -Force }
        Remove-VM -VM $vm -Force
    }
    return
}
# Intel/AMD instruction emulation works even if nested Hyper-V is unavailable.
$qemuSetup = Join-Path $env:QA_ROOT 'qemu.exe'
Run-Native curl.exe @('-fLsS','--retry','3','https://qemu.weilnetz.de/w64/2026/qemu-w64-setup-20260811.exe','-o',$qemuSetup)
if ((Get-FileHash -LiteralPath $qemuSetup).Hash -ne 'F98A8AEB5F7FAEA9765B6DEE28316C266CD179D80354A2FED8E50176F9A2E59F') { throw 'QEMU package hash mismatch.' }
$qemuDir = Join-Path $env:QA_ROOT 'qemu'
# Extract the signed-hash-pinned NSIS package for this runner only.
Run-Native 7z.exe @('x','-y','-bso0','-bsp0',"-o$qemuDir",$qemuSetup)
$qemu = Get-ChildItem -LiteralPath $qemuDir -Recurse -Filter 'qemu-system-x86_64.exe' | Select-Object -First 1
if (!$qemu) { throw 'Could not extract QEMU.' }
$launchArgs = @('-machine','pc,accel=whpx:tcg','-cpu','max','-smp','2','-m','4096',
    '-display','none','-vga','std','-nic','none','-serial','none','-boot','c',
    '-drive',"file=$vhd,format=vpc,if=ide,index=0",'-drive',"file=$iso,media=cdrom,if=ide,index=2,readonly=on",
    '-monitor','tcp:127.0.0.1:32481,server,nowait')
$errlog = Join-Path $env:QA_ROOT 'qemu-stderr.txt'
$process = Start-Process $qemu.FullName -ArgumentList $launchArgs -PassThru -WindowStyle Hidden -RedirectStandardError $errlog
try {
    $limit = [DateTime]::UtcNow.AddMinutes(47)
    do {
        if ($process.WaitForExit(30000)) { break }
        Write-Host "Booting/working. QEMU CPU seconds $([math]::Round($process.TotalProcessorTime.TotalSeconds)); allocated VHD $([math]::Round((Get-Item $vhd).Length / 1MB)) MiB"
        Get-Content -LiteralPath $errlog -Tail 3 -ErrorAction SilentlyContinue
    } until ([DateTime]::UtcNow -gt $limit)
    if (!$process.HasExited) { throw 'Timed out waiting for the Windows 10 guest tests and shutdown.' }
    Get-Content -LiteralPath $errlog -Tail 20
    if ($process.ExitCode -ne 0) { throw "QEMU failed, exit $($process.ExitCode)" }
} finally {
    if (!$process.HasExited) { $process.Kill(); $null = $process.WaitForExit(15000) }
}

. "$PSScriptRoot\common.ps1"
$target = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Z]:\\$' -and $_.Free -gt 13GB } | Sort-Object Free -Descending | Select-Object -First 1
if (!$target) { throw 'Insufficient disk space to apply Windows.' }
$env:QA_ROOT = (New-Item -ItemType Directory -Path (Join-Path $target.Root ('ReleaseQA-' + [guid]::NewGuid().ToString('N')))).FullName
"QA_ROOT=$env:QA_ROOT" >> $env:GITHUB_ENV
Write-Host "Image scratch drive $($target.Name) has $([math]::Round($target.Free / 1GB)) GiB free."
$iso = Join-Path $env:QA_ROOT 'windows.iso'
$vhd = Join-Path $env:QA_ROOT 'evaluation.vhd'
$media = Join-Path $env:QA_ROOT 'media'
New-Item -ItemType Directory -Path $media,(Join-Path $media 'assets') | Out-Null
Copy-Item -LiteralPath "$PSScriptRoot\..\tests" -Destination $media -Recurse
Copy-Item -LiteralPath "$PSScriptRoot\..\windows10\guest-qa.ps1","$PSScriptRoot\run-and-shutdown.ps1" -Destination $media
foreach ($item in @{ Foldtime = '1.3.0'; Modus = '0.25.0' }.GetEnumerator()) {
    $stem = "$($item.Key)Setup-$($item.Value).exe"
    foreach ($suffix in '', '.sha256') {
        $file = $stem + $suffix
        $url = "https://github.com/AaronEliasZachariah/$($item.Key.ToLowerInvariant())-releases/releases/download/v$($item.Value)/$file"
        Run-Native curl.exe @('-fLsS','--retry','3',$url,'-o',(Join-Path $media "assets\$file"))
    }
}
Run-Native python @('-m','pip','install','--disable-pip-version-check','pycdlib==1.14.0')
Run-Native python @("$PSScriptRoot\iso.py",$media,(Join-Path $env:QA_ROOT 'fixtures.iso'))
Run-Native curl.exe @('-fLsS','--retry','3','https://go.microsoft.com/fwlink/p/?LinkID=2195404&clcid=0x409&country=US&culture=en-us','-o',$iso)
if ((Get-Item -LiteralPath $iso).Length -ne 4898582528 -or (Get-FileHash -LiteralPath $iso).Hash -ne 'e4ab2e3535be5748252a8d5d57539a6e59be8d6726345ee10e7afd2cb89fefb5') { throw 'Unexpected Microsoft evaluation image.' }
Write-Host 'PASS verified Microsoft Windows 10 LTSC evaluation ISO.'
$diskScript = Join-Path $env:QA_ROOT 'create-image.txt'
@("create vdisk file=`"$vhd`" maximum=38912 type=expandable","select vdisk file=`"$vhd`"", 'attach vdisk', 'exit') | Set-Content -Encoding ascii -LiteralPath $diskScript
Run-Native diskpart.exe @('/s',$diskScript)
$disk = Get-OwnDisk $vhd
if ($disk.PartitionStyle -ne 'RAW') { throw 'Fresh disk already has a partition table.' }
$null = $disk | Initialize-Disk -PartitionStyle MBR -PassThru
$disk = Get-OwnDisk $vhd
$small = $disk | New-Partition -Size 64MB -AssignDriveLetter
$null = $small | Format-Volume -FileSystem FAT32 -NewFileSystemLabel QAOUTPUT -Confirm:$false
$part = $disk | New-Partition -UseMaximumSize -AssignDriveLetter -IsActive
$null = $part | Format-Volume -FileSystem NTFS -NewFileSystemLabel QAWINDOWS -Confirm:$false
$output = Get-OwnVolume $disk QAOUTPUT
$windows = Get-OwnVolume $disk QAWINDOWS
if ($windows -eq $env:SystemDrive + '\' -or !$part.IsActive) { throw 'Incorrect destination.' }
Set-Content -LiteralPath (Join-Path $output 'qa-volume.id') -Value 'Disposable QA result volume'
$mounted = Mount-DiskImage -ImagePath $iso -PassThru
try {
    $dvd = "$(($mounted | Get-Volume).DriveLetter):"
    $wim = "$dvd\sources\install.wim"
    $edition = Get-WindowsImage -ImagePath $wim -Index 1
    Write-Host "Verified WIM edition $($edition.ImageName), Windows version $($edition.Version)"
    if ($edition.ImageName -notmatch 'Enterprise.*(LTSC|Evaluation)') { throw 'Wrong deployment edition.' }
    Run-Native dism.exe @('/English','/Apply-Image',"/ImageFile:$wim",'/Index:1',"/ApplyDir:$windows",'/Compact')
    Run-Native "$dvd\boot\bootsect.exe" @('/nt60',$windows.Substring(0,2),'/mbr')
    Run-Native bcdboot.exe @((Join-Path $windows 'Windows'),'/s',$windows.Substring(0,2),'/f','BIOS')
    $panther = Join-Path $windows 'Windows\Panther'
    $null = New-Item -Force -ItemType Directory -Path $panther
    $answer = [IO.File]::ReadAllText("$PSScriptRoot\..\windows10\answer.xml")
    $answer = $answer.Replace('PER_JOB_PASSWORD',([guid]::NewGuid().ToString('N')+'Aa3!')).Replace('guest-qa.ps1','run-and-shutdown.ps1')
    [IO.File]::WriteAllText((Join-Path $panther 'unattend.xml'),$answer)
    foreach ($file in 'bootmgr','Boot\BCD','Windows\System32\winload.exe') {
        if (!(Test-Path -LiteralPath (Join-Path $windows $file))) { throw "Missing $file on deployed image." }
    }
    Write-Host 'PASS Windows image deployed, independent boot sector and BCD verified.'
} finally {
    Dismount-DiskImage -ImagePath $iso
    Dismount-DiskImage -ImagePath $vhd
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Use a clean, disposable GitHub-hosted Windows runner.'
}
if (-not $env:RUNNER_TEMP) {
    throw 'RUNNER_TEMP is not set.'
}

$expectedRunningVersion = '0.25.0'
$expectedTargetVersion = '0.25.1'
$expectedTagName = "v$expectedTargetVersion"
$installerName = "ModusSetup-$expectedRunningVersion.exe"
$expectedSha256 = 'a4ac1ce78c846eb2fbbd4795189bd54203481e7702a75bdab8d0c83bfe9523e0'
$releaseDownloadBase = "https://github.com/AaronEliasZachariah/modus-releases/releases/download/v$expectedRunningVersion"
$latestApiUrl = 'https://api.github.com/repos/AaronEliasZachariah/modus-releases/releases/latest'
$requiredLatestAssets = @(
    "ModusSetup-$expectedTargetVersion.exe",
    "ModusSetup-$expectedTargetVersion.exe.sha256"
)
$pollTimeoutSeconds = 180

function Read-LogLines {
    param(
        [Parameter(Mandatory)][string]$Path
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $shareMode = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
    $stream = [System.IO.FileStream]::new(
        $Path,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        $shareMode
    )
    try {
        $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8, $true)
        try {
            while ($null -ne ($line = $reader.ReadLine())) {
                $lines.Add($line)
            }
        } finally {
            $reader.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
    return ,$lines.ToArray()
}

function Find-ModusLogs {
    param(
        [string]$Filter = 'modus-*.log'
    )
    $roots = @(
        (Join-Path $env:LOCALAPPDATA 'Modus'),
        (Join-Path $env:APPDATA 'Modus')
    )
    $seen = @{}
    $results = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) {
            continue
        }
        $items = @(Get-ChildItem -LiteralPath $root -Filter $Filter -File -Recurse -ErrorAction SilentlyContinue)
        foreach ($item in $items) {
            $key = $item.FullName.ToLowerInvariant()
            if (-not $seen.ContainsKey($key)) {
                $seen[$key] = $true
                $results.Add($item)
            }
        }
    }
    if ($results.Count -eq 0) {
        return ,@()
    }
    $sorted = @($results | Sort-Object LastWriteTimeUtc -Descending)
    return ,$sorted
}

function Write-FailureDiagnostics {
    param(
        [System.Diagnostics.Process]$StartedProcess
    )
    Write-Host '--- Failure diagnostics: Modus process list ---'
    if ($null -ne $StartedProcess) {
        try {
            $StartedProcess.Refresh()
            if ($StartedProcess.HasExited) {
                Write-Host "Started Modus.exe (PID $($StartedProcess.Id)) exited with code $($StartedProcess.ExitCode)."
            } else {
                Write-Host "Started Modus.exe (PID $($StartedProcess.Id)) is still running."
            }
        } catch {
            Write-Host "Could not inspect started Modus.exe process: $_"
        }
    }
    $procs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -match '(?i)modus' -or ($_.ExecutablePath -and $_.ExecutablePath -match '(?i)\\modus\\')
    })
    if ($procs.Count -eq 0) {
        Write-Host 'No running Modus processes found.'
    } else {
        foreach ($p in $procs) {
            Write-Host "PID=$($p.ProcessId) Name=$($p.Name) Path=$($p.ExecutablePath) CommandLine=$($p.CommandLine)"
        }
    }

    Write-Host '--- Failure diagnostics: Modus logs (last 80 lines each) ---'
    $allLogs = Find-ModusLogs -Filter '*.log'
    if ($allLogs.Count -eq 0) {
        Write-Host "No Modus logs found under $(Join-Path $env:LOCALAPPDATA 'Modus') or $(Join-Path $env:APPDATA 'Modus')."
    } else {
        foreach ($logFile in $allLogs) {
            Write-Host "=== Log: $($logFile.FullName) (Size: $($logFile.Length) bytes, LastWriteTimeUtc: $($logFile.LastWriteTimeUtc.ToString('o'))) ==="
            try {
                $lines = Read-LogLines -Path $logFile.FullName
                $tail = @($lines | Select-Object -Last 80)
                if ($tail.Count -eq 0) {
                    Write-Host '(empty file)'
                } else {
                    foreach ($line in $tail) {
                        Write-Host $line
                    }
                }
            } catch {
                Write-Host "Failed to read log file: $_"
            }
        }
    }
}

$installDir = Join-Path $env:LOCALAPPDATA 'Programs\Modus'
$appPath = Join-Path $installDir 'Modus.exe'
$cliPath = Join-Path $installDir 'cli\modus.exe'
$modusProc = $null

try {
    $os = Get-CimInstance Win32_OperatingSystem
    Write-Host "Environment: $($os.Caption), build $($os.BuildNumber); runner $env:RUNNER_ARCH"

    # Query the live GitHub latest release API and verify v0.25.1 and its x64 assets
    Write-Host "Querying latest release API: $latestApiUrl"
    $apiHeaders = @{
        'User-Agent' = 'modus-update-check'
        'Accept'     = 'application/vnd.github+json'
    }
    $latestRelease = Invoke-RestMethod -UseBasicParsing -Uri $latestApiUrl -Headers $apiHeaders
    $latestTag = [string]$latestRelease.tag_name
    $latestAssetNames = @($latestRelease.assets | ForEach-Object { [string]$_.name })
    Write-Host "Latest release tag_name: $latestTag"
    Write-Host "Latest release assets ($($latestAssetNames.Count)):"
    foreach ($assetName in $latestAssetNames) {
        Write-Host "  - $assetName"
    }
    if ($latestTag -ne $expectedTagName) {
        throw "Expected latest release tag_name '$expectedTagName', got '$latestTag'."
    }
    foreach ($requiredAsset in $requiredLatestAssets) {
        if ($latestAssetNames -notcontains $requiredAsset) {
            throw "Required asset '$requiredAsset' was not found in release '$latestTag'."
        }
    }
    Write-Host "PASS latest release API reports $expectedTagName with required x64 assets"

    # (1) Download ModusSetup-0.25.0.exe and its .sha256 into RUNNER_TEMP and verify SHA-256
    $setupPath = Join-Path $env:RUNNER_TEMP $installerName
    $sha256Path = Join-Path $env:RUNNER_TEMP "$installerName.sha256"
    Write-Host "Downloading $installerName and $installerName.sha256 into $env:RUNNER_TEMP"
    Invoke-WebRequest -UseBasicParsing -Uri "$releaseDownloadBase/$installerName" -OutFile $setupPath
    Invoke-WebRequest -UseBasicParsing -Uri "$releaseDownloadBase/$installerName.sha256" -OutFile $sha256Path

    $actualSha256 = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $sidecarContent = (Get-Content -LiteralPath $sha256Path -Raw).Trim()
    if ($actualSha256 -ne $expectedSha256) {
        throw "SHA-256 mismatch for $installerName. Expected $expectedSha256, got $actualSha256."
    }
    if ($sidecarContent -notmatch ('(?i)^' + [regex]::Escape($expectedSha256) + '\s+\*?' + [regex]::Escape($installerName) + '$')) {
        throw "Sidecar .sha256 content did not match expected digest and filename: $sidecarContent"
    }
    Write-Host "PASS checksum $actualSha256"

    # (2) Silent install and assert installed CLI reports 0.25.0
    if (Test-Path -LiteralPath $installDir) {
        throw "The runner already contains an installation at $installDir."
    }
    Write-Host "Installing $installerName silently..."
    $installerProc = Start-Process -FilePath $setupPath -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/SP-' -PassThru -Wait
    if ($installerProc.ExitCode -ne 0) {
        throw "Installer exited with code $($installerProc.ExitCode)."
    }
    if (-not (Test-Path -LiteralPath $cliPath)) {
        throw "Installed CLI not found at $cliPath."
    }
    if (-not (Test-Path -LiteralPath $appPath)) {
        throw "Installed application not found at $appPath."
    }

    $cliVersionOutput = (@(& $cliPath --version) -join "`n").Trim()
    if ($LASTEXITCODE -ne 0 -or $cliVersionOutput -notmatch '(?<![0-9])0\.25\.0(?![0-9])') {
        throw "Unexpected installed CLI version (exit code $LASTEXITCODE): $cliVersionOutput"
    }
    Write-Host "PASS installed CLI version: $cliVersionOutput"

    # (3) Start Modus.exe --tray with default settings so the real GitHub update feed is used
    Write-Host "Starting $appPath --tray with default settings..."
    $modusProc = Start-Process -FilePath $appPath -ArgumentList '--tray' -PassThru

    # (4) Poll %LOCALAPPDATA%\Modus recursively and %APPDATA%\Modus for modus-*.log up to 180s
    Write-Host "Polling modus-*.log files for up to $pollTimeoutSeconds seconds..."
    $deadline = [DateTime]::UtcNow.AddSeconds($pollTimeoutSeconds)
    $matchedEntries = New-Object System.Collections.Generic.List[object]

    while ([DateTime]::UtcNow -lt $deadline) {
        $logFiles = Find-ModusLogs -Filter 'modus-*.log'
        foreach ($logFile in $logFiles) {
            try {
                $lines = Read-LogLines -Path $logFile.FullName
            } catch {
                continue
            }
            foreach ($line in $lines) {
                if ($line.IndexOf('Update check:', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and
                    $line.IndexOf('is available', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $matchedEntries.Add([PSCustomObject]@{
                        Path = $logFile.FullName
                        Line = $line
                    })
                }
            }
        }
        if ($matchedEntries.Count -gt 0) {
            break
        }
        Start-Sleep -Seconds 2
    }

    if ($matchedEntries.Count -eq 0) {
        throw "Timed out after $pollTimeoutSeconds seconds waiting for a modus-*.log line containing 'Update check:' and 'is available'."
    }

    # (5) Assert the matched line mentions 0.25.1 and 0.25.0, and print matching log lines
    Write-Host 'Matching log line(s):'
    foreach ($entry in $matchedEntries) {
        Write-Host "[$($entry.Path)] $($entry.Line)"
    }

    $verifiedMatch = $matchedEntries | Where-Object {
        $_.Line -match '(?<![0-9])0\.25\.1(?![0-9])' -and
        $_.Line -match '(?<![0-9])0\.25\.0(?![0-9])'
    } | Select-Object -First 1

    if (-not $verifiedMatch) {
        throw "Matching 'Update check:' / 'is available' log line did not mention both 0.25.1 and 0.25.0."
    }

    Write-Host "PASS Modus $expectedRunningVersion detected available update $expectedTargetVersion"
} catch {
    Write-FailureDiagnostics -StartedProcess $modusProc
    throw
} finally {
    if ($null -ne $modusProc) {
        try {
            $modusProc.Refresh()
            if (-not $modusProc.HasExited) {
                $modusProc.Kill()
                $modusProc.WaitForExit(5000) | Out-Null
            }
        } catch {
            # Ignore cleanup errors on already-exited processes
        }
    }
    foreach ($process in @(Get-Process -Name 'Modus' -ErrorAction SilentlyContinue)) {
        try {
            if ($process.Path -eq $appPath) {
                $process.Kill()
                $process.WaitForExit(5000) | Out-Null
            }
        } catch {
            # Ignore cleanup errors on already-exited processes
        }
    }
}

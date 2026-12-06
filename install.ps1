$ErrorActionPreference = 'Stop'

function Fail($message) {
    Write-Host "hyperagent install: $message"
    exit 1
}

if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
    Fail "Claude Code CLI not found on PATH; install it first from https://docs.claude.com/en/docs/claude-code/setup and rerun this command"
}

function Remove-Junction($path) {
    if (Test-Path -LiteralPath $path) {
        cmd /c rmdir "$path"
        if ($LASTEXITCODE -ne 0) { Fail "could not remove junction $path" }
    }
}

function Validate-Release {
    param([string]$ManifestPath, [string]$ChecksumPath, [string]$ExpectedSha)
    $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
    if ($manifest.sha -ne $ExpectedSha) { Fail "partial release: manifest SHA $($manifest.sha) does not match $ExpectedSha" }
    $targets = @('arm64-linux', 'arm64-macos', 'x64-linux', 'x64-macos', 'x64-windows')
    $manifestTargets = @($manifest.targets.PSObject.Properties.Name | Sort-Object)
    if (($manifestTargets -join ',') -ne ($targets -join ',')) { Fail "partial release: expected five targets, found $($manifestTargets -join ',')" }
    if (-not $manifest.build) { Fail 'partial release: manifest has no build' }
    $stable = @()
    $versioned = @()
    foreach ($target in $targets) {
        $ext = if ($target -eq 'x64-windows') { 'zip' } else { 'tar.gz' }
        $stable += "hyperagent-$target.$ext"
        $asset = $manifest.targets.$target.asset
        if (-not $asset) { Fail "partial release: missing asset for $target" }
        $versioned += $asset
    }
    $names = @()
    foreach ($line in Get-Content -LiteralPath $ChecksumPath) {
        $parts = $line -split '\s+'
        if ($parts.Count -ge 2) { $names += $parts[1] }
    }
    $expectedNames = $stable + $versioned
    foreach ($name in $expectedNames) {
        if ($names -notcontains $name) { Fail "partial release: missing checksum for $name" }
    }
    if ($names.Count -ne 10 -or (@($names | Sort-Object -Unique).Count -ne 10)) { Fail "partial release: expected ten checksum lines, found $($names.Count)" }
}

$releaseBase = if ($env:HYPERAGENT_RELEASE_BASE) { $env:HYPERAGENT_RELEASE_BASE } else { 'https://github.com/AnEntrypoint/hyperagent/releases/download/latest' }
$expectedVersion = if ($env:HYPERAGENT_EXPECTED_VERSION) { $env:HYPERAGENT_EXPECTED_VERSION } else { '' }
$expectedSourceSha = if ($env:HYPERAGENT_EXPECTED_SOURCE_SHA) { $env:HYPERAGENT_EXPECTED_SOURCE_SHA } elseif ($env:HYPERAGENT_SOURCE_SHA) { $env:HYPERAGENT_SOURCE_SHA } else { '132d50d1dd9e9a0bc79f814af22e6c44f74c23db' }
$templatesDir = if ($env:HYPERAGENT_TEMPLATES) { $env:HYPERAGENT_TEMPLATES } else { '' }

if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    Fail "unsupported architecture $env:PROCESSOR_ARCHITECTURE; only Windows x64 is published"
}

$target = 'x64-windows'
$archive = "hyperagent-$target.zip"
$installRoot = Join-Path $env:LOCALAPPDATA 'hyperagent'
$versionsDir = Join-Path $installRoot 'versions'
$currentLink = Join-Path $installRoot 'current'
$scratchRoot = if ($env:HYPERAGENT_SCRATCH) { Join-Path $env:HYPERAGENT_SCRATCH 'hyperagent-install' } else { Join-Path $env:LOCALAPPDATA 'hyperagent-install-scratch' }
New-Item -ItemType Directory -Force -Path $scratchRoot | Out-Null
$scratch = Join-Path $scratchRoot ([IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $scratch | Out-Null
$versionDir = ''
$previous = $null
$committed = $false
$pathChanged = $false

try {
    Write-Host "downloading $archive from $releaseBase"
    Invoke-WebRequest -UseBasicParsing -Uri "$releaseBase/manifest.json" -OutFile (Join-Path $scratch 'manifest.json')
    Invoke-WebRequest -UseBasicParsing -Uri "$releaseBase/SHA256SUMS" -OutFile (Join-Path $scratch 'SHA256SUMS')
    Validate-Release (Join-Path $scratch 'manifest.json') (Join-Path $scratch 'SHA256SUMS') $expectedSourceSha
    $entry = Get-Content (Join-Path $scratch 'SHA256SUMS') | Where-Object { ($_ -split '\s+')[1] -eq $archive } | Select-Object -First 1
    if (-not $entry) { Fail "SHA256SUMS has no entry for $archive" }
    $expected = ($entry -split '\s+')[0]
    Invoke-WebRequest -UseBasicParsing -Uri "$releaseBase/$archive" -OutFile (Join-Path $scratch $archive)
    $actual = (Get-FileHash -Algorithm SHA256 (Join-Path $scratch $archive)).Hash.ToLowerInvariant()
    if ($expected.ToLowerInvariant() -ne $actual) { Fail "sha256 mismatch for ${archive}: expected $expected, got $actual; nothing was installed" }

    $unpacked = Join-Path $scratch 'unpacked'
    Expand-Archive -Path (Join-Path $scratch $archive) -DestinationPath $unpacked
    $source = Join-Path $unpacked "hyperagent-$target"
    $exeName = 'hyperagent.exe'
    $exeSource = Join-Path $source (Join-Path 'bin' $exeName)
    if (-not (Test-Path $exeSource)) {
        $exeName = 'hyperagent.cmd'
        $exeSource = Join-Path $source (Join-Path 'bin' $exeName)
    }
    if (-not (Test-Path $exeSource)) { Fail 'the archive has no bin\hyperagent.exe or bin\hyperagent.cmd' }
    $ccbridgeCandidates = @('bin\ccbridge.exe', 'bin\ccbridge.cmd')
    if (-not ($ccbridgeCandidates | Where-Object { Test-Path (Join-Path $source $_) })) { Fail 'the archive has no bin\ccbridge.exe or bin\ccbridge.cmd' }
    foreach ($resource in @('share\ccbridge\templates', 'share\ccbridge\web', 'share\hyperagent\gui\public', '.mcp.json', 'scripts', 'docs', 'tools')) {
        if (-not (Test-Path (Join-Path $source $resource))) { Fail "the archive has no $resource" }
    }

    $versionName = (Get-Date).ToUniversalTime().ToString('yyyyMMddHHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $versionDir = Join-Path $versionsDir $versionName
    New-Item -ItemType Directory -Force -Path $versionsDir | Out-Null
    Move-Item -LiteralPath $source -Destination $versionDir

    if (Test-Path $currentLink) {
        $previous = (Get-Item -LiteralPath $currentLink).Target
        Remove-Junction $currentLink
    }
    $newLink = Join-Path $installRoot 'current.new'
    if (Test-Path $newLink) { Remove-Junction $newLink }
    New-Item -ItemType Junction -Path $newLink -Target $versionDir | Out-Null
    Rename-Item -LiteralPath $newLink -NewName 'current'

    $binDir = Join-Path $currentLink 'bin'
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { $userPath = '' }
    if (($userPath -split ';') -notcontains $binDir) {
        [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $binDir), 'User')
        $pathChanged = $true
    }

    $exe = Join-Path $binDir $exeName
    $versionOutput = (& $exe --version | Out-String).Trim()
    if ($expectedVersion -and $versionOutput -ne $expectedVersion) { Fail "installed version $versionOutput does not match expected $expectedVersion" }
    Write-Host "installed $versionName"
    Write-Host $versionOutput

    $stateHome = if ($env:HYPERAGENT_HOME) { $env:HYPERAGENT_HOME } else { Join-Path $installRoot '.orch' }
    $projectParent = if ($env:HYPERAGENT_PARENT) { $env:HYPERAGENT_PARENT } else { Join-Path $installRoot 'projects' }
    $journal = if ($env:HYPERAGENT_JOURNAL) { $env:HYPERAGENT_JOURNAL } else { Join-Path $stateHome 'projects' }
    $templates = if ($templatesDir) { $templatesDir } else { Join-Path $currentLink 'share\ccbridge\templates' }
    $preferredPort = if ($env:HYPERAGENT_PORT) { $env:HYPERAGENT_PORT } else { '8787' }
    $env:CCBRIDGE_TEMPLATES = $templates
    $setupArgs = @('setup', '--parent', $projectParent, '--home', $stateHome, '--journal', $journal, '--templates', $templates, '--port', $preferredPort)
    $setupOutput = & $exe @setupArgs 2>&1 | Out-String
    $setupCode = $LASTEXITCODE
    Write-Host $setupOutput.TrimEnd()
    if ($setupCode -ne 0) { Fail "setup failed with exit code $setupCode" }

    $doctorOutput = & $exe doctor 2>&1 | Out-String
    $doctorCode = $LASTEXITCODE
    if ($doctorCode -ne 0) {
        $checkOutput = & $exe setup --check 2>&1 | Out-String
        $checkCode = $LASTEXITCODE
        if ($checkCode -ne 0) {
            Write-Error $doctorOutput.TrimEnd()
            Write-Error $checkOutput.TrimEnd()
            Fail 'doctor report failed'
        }
        Write-Host $checkOutput.TrimEnd()
    } else {
        Write-Host $doctorOutput.TrimEnd()
    }

    Get-ChildItem -LiteralPath $versionsDir -Directory | Where-Object { $_.FullName -ne $versionDir -and $_.FullName -ne $previous } | Remove-Item -Recurse -Force
    $committed = $true

    Write-Host ''
    Write-Host 'Restart Claude Code so the hyperagent MCP registration reloads.'
    if ($pathChanged) { Write-Host 'Open a new terminal so the updated PATH applies.' }
    Write-Host 'Set CCBRIDGE_TEMPLATES before setup for a chlaude-compatible harness and keep --model default.'
}
finally {
    if (-not $committed) {
        $newLink = Join-Path $installRoot 'current.new'
        if (Test-Path $newLink) { Remove-Junction $newLink }
        if (Test-Path $currentLink) { Remove-Junction $currentLink }
        if ($previous) { New-Item -ItemType Junction -Path $currentLink -Target $previous -ErrorAction SilentlyContinue | Out-Null }
        if ($versionDir -and (Test-Path $versionDir)) { Remove-Item -LiteralPath $versionDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}

#!/usr/bin/env pwsh
# Hermetic Windows twin test: S3 pin belongs to raw EXE; GitHub ZIP is fallback.
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([System.IO.Path]::GetTempPath()) "exakit-s3-ps-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$env:EXAKIT_HOME = Join-Path $work "home"
$env:EXAKIT_BIN_DIR = Join-Path $work "bin"
$env:EXAKIT_PERSONAL_VERSION = "2.3.0"
$env:EXAKIT_FORCE_COMPONENT_INSTALL = "1"
. (Join-Path $repo "setup/lib/exakit-common.ps1")
. (Join-Path $repo "setup/lib/runtime-personal.ps1")
# The REAL Get-ExakitFile -Soft, before the stub below replaces it, against a
# loopback listener that accepts the connection and never answers: the only
# thing that can end the call is the HEAD probe's 10 s cap, so one $false in
# about ten seconds proves the cap (a refused port would answer instantly with
# or without the probe). Nothing leaves the machine.
$script:silent = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
$script:silent.Start()
$script:silentPort = $script:silent.LocalEndpoint.Port
$script:softWatch = [System.Diagnostics.Stopwatch]::StartNew()
$script:softAnswer = @(Get-ExakitFile -Url "http://127.0.0.1:$($script:silentPort)/personal/exasol.exe" -Dest (Join-Path $work "probe.exe") -Soft)
$script:softWatch.Stop()
$script:silent.Stop()
$script:BinDir = Join-Path $work "bin"
$script:PersonalBinPath = Join-Path $script:BinDir "exasol.exe"
$script:PASS = 0
$script:FAIL = 0
function Check($label, $expected, $actual) {
    if ("$expected" -eq "$actual") { $script:PASS++ }
    else { $script:FAIL++; Write-Host "FAIL $($label): expected <$expected>, got <$actual>" }
}
function Get-ExakitVersionsValue {
    param([string]$Path)
    switch ($Path) {
        "components.personal.version" { return "2.3.0" }
        "components.personal.s3.base_url" { return "https://example.test/personal" }
        "components.personal.s3.sha256.windows-x86_64" { return ('a' * 64) }
    }
}
function Info { param($Text) }
function Ok { param($Text) }
function Warn2 { param($Text) }
function Fail { param($Text) throw "FAIL: $Text" }
function OkStep { param($Text) }
function Write-ExakitLog { param($Kind, $Text) }
function Set-ExakitReusedOwnership { param($Id, $OwnedPath) } # fixture launcher belongs to the kit
function Test-ExakitComponentManaged { param($Id) return $true }
function Set-ExakitComponentOwnership { param($Id, $Ownership, $OwnedPath) }
function Test-ExakitStdoutIsTerminal { return $false }
function Get-ExakitTilde { param($Path) return $Path }
function Get-ExakitSha256 {
    param($Path)
    if ((Get-Content $Path -Raw) -eq 'good-s3') { return ('a' * 64) }
    return ('b' * 64)
}
function Test-ExakitSha256 { param($Path, $Expected) }
function Expand-Archive {
    param($Path, $DestinationPath, [switch]$Force)
    New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null
    Set-Content -NoNewline -Path (Join-Path $DestinationPath "exasol.exe") -Value 'github-bin'
}
$script:mode = 'success'
$script:s3Calls = 0
$script:githubCalls = 0
function Get-ExakitFile {
    param($Url, $Dest, [switch]$Soft)
    if ($Soft) {
        $script:s3Calls++
        if ($script:mode -eq 'fail') { return $false }
        $payload = if ($script:mode -eq 'mismatch') { 'bad-s3' } else { 'good-s3' }
        Set-Content -NoNewline -Path $Dest -Value $payload
        return $true
    }
    $script:githubCalls++
    if ($Dest -like '*checksums.txt') {
        Set-Content -Path $Dest -Value (('c' * 64) + '  exasol-personal_Windows_x86_64.zip')
    } else { Set-Content -NoNewline -Path $Dest -Value 'archive' }
}

try {
    Check 'a missed soft download is one $false' $true ($script:softAnswer.Count -eq 1 -and $script:softAnswer[0] -eq $false)
    Check '...ended by the probe cap, about ten seconds' $true ($script:softWatch.Elapsed.TotalSeconds -ge 8 -and $script:softWatch.Elapsed.TotalSeconds -lt 15)
    $source = Get-PersonalS3Source -Version '2.3.0'
    Check 'versioned S3 URL' 'https://example.test/personal/windows/x86_64/2.3.0/exasol.exe' $source.Url
    Check 'override does not reuse old pin' $null (Get-PersonalS3Source -Version '2.4.0')
    $env:EXAKIT_PERSONAL_S3 = "0"
    Check 'EXAKIT_PERSONAL_S3=0 builds no S3 source' $null (Get-PersonalS3Source -Version '2.3.0')
    $script:mode = 'success'
    $s3Before = $script:s3Calls
    Install-PersonalLauncher
    Check 'EXAKIT_PERSONAL_S3=0 never touches S3' $s3Before $script:s3Calls
    Check '...and installs the verified GitHub binary' 'github-bin' (Get-Content $script:PersonalBinPath -Raw)
    Remove-Item Env:EXAKIT_PERSONAL_S3
    $script:githubCalls = 0

    Install-PersonalLauncher
    Check 'S3 success avoids GitHub' 0 $script:githubCalls
    Check 'raw S3 executable installed' 'good-s3' (Get-Content $script:PersonalBinPath -Raw)

    $script:mode = 'mismatch'
    Set-Content -Path $script:PersonalBinPath -Value 'previous' -NoNewline
    $failed = ""
    try { Install-PersonalLauncher } catch { $failed = "$_" }
    Check 'S3 mismatch stops the install (SEC-03)' $true ($failed -like "FAIL:*does not match the checksum*")
    Check '...without falling back to GitHub' 0 $script:githubCalls
    Check 'mismatched S3 EXE not installed' 'previous' (Get-Content $script:PersonalBinPath -Raw)

    $script:mode = 'fail'
    Install-PersonalLauncher
    Check 'S3 transfer failure downloads ZIP and checksum' 2 $script:githubCalls
    Check 'verified fallback installed' 'github-bin' (Get-Content $script:PersonalBinPath -Raw)

    # The spinner line while the launcher downloads (tests/personal-s3.sh
    # replays it on a terminal): the words of each phase, the size forms, and
    # the live label gone once the download is over, however it ended.
    $mid = [string][char]0x00B7
    Check 'size, total and speed' "Downloading Exasol launcher v2.5.0 $mid 96 / 227 MB $mid 11.2 MB/s" (Get-ExakitLiveText "Downloading Exasol launcher v2.5.0" 96400000 227401034 112 $mid)
    Check '...no total known' "D $mid 96 MB $mid 11.2 MB/s" (Get-ExakitLiveText "D" 96400000 $null 112 $mid)
    Check '...no speed yet' "D $mid 96 / 227 MB" (Get-ExakitLiveText "D" 96400000 227401034 $null $mid)
    Check '...decimal megabytes, rounded, and tenths' "D $mid 0 / 1 MB $mid 0.5 MB/s" (Get-ExakitLiveText "D" 499999 500000 5 $mid)
    $script:phases = @()
    function Start-ExakitSpinner([string]$Label) {
        $say = "-"
        if ($null -ne $script:UiSpinLive) { $say = "" + $script:UiSpinLive.Say + "|" + $script:UiSpinLive.Base }
        $script:phases += $say
    }
    function Stop-ExakitSpinner { }
    $script:mode = 'success'
    Install-PersonalLauncher
    Check 'S3: the download, then verifying checksum, under the live label' "|Downloading Exasol launcher v2.3.0,verifying checksum|Downloading Exasol launcher v2.3.0" ($script:phases -join ",")
    Check '...the live label ends with it' $true ($null -eq $script:UiSpinLive)
    $script:phases = @()
    $script:mode = 'fail'
    Install-PersonalLauncher
    Check 'GitHub: the archive, the checksums file, the hash, then extracting' "|Downloading Exasol launcher v2.3.0,|Downloading Exasol launcher v2.3.0,verifying checksum|Downloading Exasol launcher v2.3.0,verifying checksum|Downloading Exasol launcher v2.3.0,extracting|Downloading Exasol launcher v2.3.0" ($script:phases -join ",")
    Check '...the live label ends with it' $true ($null -eq $script:UiSpinLive)
    $script:mode = 'mismatch'
    try { Install-PersonalLauncher } catch { }
    Check '...and with a refused download too' $true ($null -eq $script:UiSpinLive)
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
Write-Host "$($script:PASS) passed, $($script:FAIL) failed"
if ($script:FAIL) { exit 1 }

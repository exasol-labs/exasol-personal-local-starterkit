# exakit-common.ps1 - shared helpers for the Exasol Personal Local Starter Kit
# (Windows / PowerShell path).
#
# Dot-sourced by setup-windows.ps1 and setup/exakit.ps1. Not meant to
# be executed directly. Targets Windows PowerShell 5.1 (built into every
# Windows 10/11 machine) as well as PowerShell 7+ - no version-7-only syntax
# (no ternary, no null-coalescing, no -AsHashtable on ConvertFrom-Json).
#
# Mirrors setup/lib/common.sh function-for-function so the two platforms
# cannot drift apart in behavior. Where bash shells out to a Python one-liner
# for JSON, this file uses native PowerShell JSON handling instead.

$ErrorActionPreference = "Stop"
$script:ExakitMarketplaceSourceRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

# Suppress the progress stream for the whole kit. Two reasons: (1) it removes
# the "TCP connect to ..."-style progress banners that cmdlets like
# Test-NetConnection / Invoke-WebRequest pin to the top of the console, which
# users found noisy; (2) on Windows PowerShell 5.1 a visible progress bar makes
# Invoke-WebRequest an order of magnitude slower, so silencing it speeds up
# every download step. Callers that genuinely want progress can override.
$ProgressPreference = "SilentlyContinue"

# ---------------------------------------------------------------------------
# Exasol usage telemetry: off unless the user chose otherwise
# ---------------------------------------------------------------------------
# pyexasol 3 reports one anonymous usage event per connect unless
# EXASOL_TELEMETRY_DISABLE is present in its environment (any value disables
# it). exakit.ps1 and setup-windows.ps1 dot-source this file, so the process
# carries it before anything they run can load pyexasol; a value the user
# already set is never replaced. Twin of exakit_telemetry_default in
# common.sh; the Python side is marketplace/kit_telemetry.py. Both scripts run
# in their own powershell.exe (exakit.cmd and install.ps1 start them with
# -File), so the user's own session is not changed.
# The settings file (~/.exasol-starter-kit/exakit.env) before anything else: everything
# below - the telemetry default first - reads the environment it fills in.
try {
    . (Join-Path $PSScriptRoot "envfile.ps1")
    Import-ExakitEnvFile
} catch { }

function Set-ExakitTelemetryDefault {
    # Exasol's, then dbt's anonymous usage stats and MLflow's telemetry the same way (audit SEC-04).
    foreach ($pair in @(@("EXASOL_TELEMETRY_DISABLE", "1"), @("DBT_SEND_ANONYMOUS_USAGE_STATS", "false"),
                        @("MLFLOW_DISABLE_TELEMETRY", "true"))) {
        if ($null -eq [Environment]::GetEnvironmentVariable($pair[0], "Process")) {
            [Environment]::SetEnvironmentVariable($pair[0], $pair[1], "Process")
        }
    }
}
Set-ExakitTelemetryDefault

# Python children write UTF-8. A Python program whose output goes to a pipe
# or a file (the kit captures most of them) writes it in the ANSI code page,
# cp1252, and the first character outside it - the Semantic Views installer's
# box rule, U+2500 - ends the run in UnicodeEncodeError, reported as a failed
# install. Every Python this process starts writes UTF-8 instead, which is
# what Initialize-ExakitConsole makes PowerShell decode. Forced, not
# defaulted: the kit reads UTF-8 whatever the user set. exakit.cmd and
# install.ps1 run this in their own powershell.exe, so the user's session is
# not changed. Twin of exakit_python_utf8 in common.sh; marketplace/runtime.py
# does the same for every child it starts, and the virtual-schema engine, run
# isolated (-I ignores these), gets -X utf8 instead.
function Set-ExakitPythonUtf8 {
    [Environment]::SetEnvironmentVariable("PYTHONUTF8", "1", "Process")
    [Environment]::SetEnvironmentVariable("PYTHONIOENCODING", "utf-8", "Process")
}
Set-ExakitPythonUtf8

# uv trusts the machine's certificate store. uv verifies TLS against its own
# bundled roots unless told otherwise, so behind a proxy that re-signs TLS
# (Zscaler, Fortinet and similar, with the company's root CA in the Windows
# store) every uv download failed with "invalid peer certificate" while the
# kit's own .NET downloads, which use the Windows store, worked. Every uv and
# uvx this process starts inherits UV_SYSTEM_CERTS=1 (uv 0.11+; the kit's
# floor is 0.13.4); the Windows store holds the public roots too. A value the
# user set, or the older UV_NATIVE_TLS, is left alone. Twin of
# exakit_uv_system_certs in common.sh.
function Set-ExakitUvSystemCerts {
    if (-not [Environment]::GetEnvironmentVariable("UV_SYSTEM_CERTS", "Process") -and
        -not [Environment]::GetEnvironmentVariable("UV_NATIVE_TLS", "Process")) {
        [Environment]::SetEnvironmentVariable("UV_SYSTEM_CERTS", "1", "Process")
    }
}
Set-ExakitUvSystemCerts

# ---------------------------------------------------------------------------
# Shared visual layer (banner, boxes, spinner, colour palette)
# ---------------------------------------------------------------------------
# ui.ps1 owns how the installer LOOKS (twin of setup/lib/ui.sh). Dot-source it
# first so Info/Ok/Begin-ExakitStep/Show-ExakitConnectionPanel below can use
# its palette and glyphs. If it is somehow absent, install no-op stubs and an
# empty palette so nothing here breaks.
try { . (Join-Path $PSScriptRoot "ui.ps1") } catch { }
if (-not (Get-Command Start-ExakitSpinner -ErrorAction SilentlyContinue)) {
    $script:UiFancy = $false
    foreach ($v in 'UiReset','UiBold','UiDim','UiAccent','UiOk','UiWarn','UiErr','UiInfo','UiAsk') {
        Set-Variable -Scope script -Name $v -Value ""
    }
    $script:UiTick = "+"; $script:UiCross = "x"; $script:UiArrow = ">"; $script:UiBullet = "-"; $script:UiVB = "|"
    $script:UiTee = "|-"; $script:UiCorner = '`-'; $script:UiMidDot = "-"; $script:UiEllipsis = "..."
    function Start-ExakitSpinner([string]$Label) { }
    function Stop-ExakitSpinner { }
    function Start-ExakitSpinnerLive([string]$Base) { }
    function Set-ExakitSpinnerLiveSay([string]$Say) { }
    function Set-ExakitSpinnerLiveWatch([string]$Path) { }
    function Stop-ExakitSpinnerLive { }
    function Restore-ExakitCursor { }
    function Clear-ExakitKeyBuffer { }
    # The live table, stubbed the way the rest of this block is stubbed: nothing
    # draws, Start-ExakitTable answers "not animating" so every caller narrates in
    # plain lines instead, and the menu keeps whatever was pre-selected. Without
    # these, a missing ui.ps1 turns the data-load path into a
    # CommandNotFoundException rather than a plainer screen.
    #
    # Each stub carries the real signature, because a function with NO parameter
    # list refuses named arguments: a bare `function Set-ExakitTableRow { }` would
    # only trade the missing-command error for a missing-parameter one.
    function New-ExakitTable([string]$Title = "", [string]$Col1 = "", [string]$Col2 = "", [string]$Col3 = "") { return $null }
    function Add-ExakitTableRow([string]$Kind = "plain", [string]$Label = "",
        [string]$Col2 = "", [string]$Col3 = "", [switch]$Ticked, $Table = $null) { return 0 }
    function Set-ExakitTableRow([int]$Row = 0, [string]$State = "", [int]$Pct = 0,
        [int]$Ceiling = 0, [int]$Secs = 0, [string]$Phase = "", [string]$Final = "",
        $Table = $null) { }
    function Set-ExakitTableTicks([int[]]$Rows = @(), $Table = $null) { }
    function Disable-ExakitTableRow([int]$Row = 0, [string]$Note = "", $Table = $null) { }
    function Show-ExakitTable($Table = $null, [int]$Cursor = 0) { }
    function Update-ExakitTable($Table = $null, [int]$Cursor = 0) { }
    function Start-ExakitTable($Table = $null) { return $false }
    function Stop-ExakitTable($Table = $null) { }
    function Stop-ExakitAnimation { }
    # $Defaults is the only argument a stub has to honour: it is the answer a
    # non-interactive run would have kept anyway.
    function Invoke-ExakitTableMenu($Table = $null, [int[]]$Defaults = @(),
        [int]$ExclusiveIndex = 0, [int]$GroupParent = 0, [int]$GroupFirst = 0,
        [int]$GroupLast = 0, [string]$GroupMode = "any", [int]$OnScreen = 0,
        [switch]$Auto) {
        $script:ExakitTableConfirmed = [bool]($Auto -or $env:UI_TABLE_AUTO -eq "1")
        return @($Defaults | Sort-Object)
    }
    function Get-ExakitTilde([string]$Path) { return $Path }
    function Write-ExakitBanner {
        param([string]$Title = "Exasol Personal Local Starter Kit", [string]$Subtitle = "")
        Write-Host ""; Write-Host "  $Title"; if ($Subtitle) { Write-Host "  $Subtitle" }; Write-Host ""
    }
    function Start-ExakitPanel([string]$Title) { Write-Host ""; Write-Host "  -- $Title --" }
    function Write-ExakitPanelLine([string]$Text) { Write-Host "   $Text" }
    function Complete-ExakitPanel { Write-Host "" }
}

# ---------------------------------------------------------------------------
# State locations
# ---------------------------------------------------------------------------
# Test-ExakitLocalPath <path> - is this path on a local drive of THIS machine?
# A UNC path never is, and neither is a mapped network drive. Used to decide
# whether a home can host the kit at all, so "cannot tell" answers $true: an
# unclassifiable drive is left alone rather than declared unusable.
function Test-ExakitLocalPath {
    param([string]$Path)
    if (-not $Path) { return $false }
    if ($Path.StartsWith("\\")) { return $false }
    if ($Path -notmatch '^[A-Za-z]:') { return $false }
    try {
        $drive = New-Object System.IO.DriveInfo($Path.Substring(0, 2) + "\")
        if ($drive.DriveType -eq [System.IO.DriveType]::Network) { return $false }
        # A drive letter with no root directory is a mapping that is not
        # currently connected - nothing can be installed into it either.
        if ($drive.DriveType -eq [System.IO.DriveType]::NoRootDirectory) { return $false }
        return $true
    } catch {
        return $true
    }
}

# Get-ExakitProfileHome - the local Windows user profile, which is what every
# tool OUTSIDE PowerShell means by "home": exapump.exe reads its profile from
# %USERPROFILE%\.exapump\config.toml, uv's installer drops uv.exe in
# %USERPROFILE%\.local\bin, and Claude Code/Codex read their skills out of
# %USERPROFILE%. PowerShell's $HOME comes from the account's home-directory
# attribute instead, so on a domain machine with a redirected home the two are
# different directories and anything the kit builds from $HOME is written where
# the tool that has to read it never looks. $HOME is the fallback only where
# USERPROFILE is unset (non-Windows PowerShell).
function Get-ExakitProfileHome {
    if ($env:USERPROFILE) { return $env:USERPROFILE }
    return $HOME
}

# THE KIT'S DATABASE IS THE LAUNCHER DEPLOYMENT NAMED starter-kit-local
# (with hyphens; the scheme is starter-kit-<target>). The name is only the
# folder's basename to the launcher, so the kit keeps addressing it by folder
# (--deployment-dir <root>\starter-kit-local), and `exasol deployments list`
# lists it by that name. A deployment of the user's, `default` among them,
# becomes the kit's only when they pick it in the installer's one question,
# which renames it to this name. Twin of EXAKIT_PERSONAL_DEPLOYMENT in
# runtime-personal.sh and KIT_DEPLOYMENT in marketplace/runtime.py.
$script:PersonalDeploymentName = "starter-kit-local"

# Get-PersonalDeploymentName - the name above. A function as well, because
# the suites load this file's function definitions only, and a definition
# must not depend on a variable they never set.
function Get-PersonalDeploymentName {
    $name = "" + (Get-Variable -Name PersonalDeploymentName -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    if ($name) { return $name }
    return "starter-kit-local"
}

# Resolve-PersonalDeployDir [-Path <dir>] [-Recorded] - where the Exasol
# Personal deployment folder is NOW, found the way the launcher finds it. THE
# ONE PLACE the PowerShell side decides which folder holds a deployment; every
# reader goes through it (Update-PersonalDeployDir in runtime-personal.ps1,
# the ownership compare, the TLS disk check, the virtual-schema engine's
# --deployment-dir). Twin of detect_personal_deploy_resolve in detect.sh,
# which says why.
# THE LAUNCHER'S ROOTS: %LOCALAPPDATA%\exasol\launcher\deployments (2.5.0+,
# which moves the folders earlier launchers left under
# %USERPROFILE%\.exasol\personal\deployments there by itself) and that older
# one, plus wherever the launcher listed a deployment when it was asked
# (Get-PersonalLauncherDeployments: $script:PersonalLauncherListed and
# $script:PersonalLauncherDeployments).
# Returns New and Legacy (the kit's starter-kit-local in each root; New is ""
# without LOCALAPPDATA, where the launcher cannot run either), NewRoot and
# LegacyRoot (the roots themselves), Name (starter-kit-local), Status (the
# launcher's word for the answer, "" when it did not list it) and Dir, the
# answer:
#   - <dir> itself when it is none of the launcher's folders (a folder the
#     user chose);
#   - with -Recorded, <dir> itself while it is still on disk (a recorded path
#     follows only a folder that moved away from it);
#   - with -Recorded, a recorded launcher folder that is gone, WHATEVER ITS
#     NAME (`default` from kit 0.3.0, or starter-kit-local), follows another
#     of the launcher's folders ONLY when the deployment there carries the
#     kit's id (-DeploymentId, or runtime.deployment_id from the manifest):
#     a listed one, or any folder in either root. No id recorded, or another
#     id there: <dir> itself, gone. That deployment is the user's own, and a
#     kit claim on it would let uninstall destroy it;
#   - <dir> itself when it is a launcher folder of another name (the one the
#     kit is acting on: a recorded 0.3.0 `default`, or the user's database a
#     status names);
#   - else the kit's own by its name: New when it is there, else Legacy when
#     it is there (a renamed folder the launcher could not move), else the one
#     the launcher listed under that name, else <dir> as given (a deployment
#     just removed keeps naming its folder), or New when none is given (where
#     a fresh install deploys).
# NEVER THE FIRST DEPLOYMENT LISTED: a deployment of the user's is never the
# kit's because it is there. That fallback (and the launcher's `default`
# sorted first) made the user's own database the kit's on any machine with
# Exasol Personal 2.5.
function Resolve-PersonalDeployDir {
    param([AllowEmptyString()][AllowNull()][string]$Path = "", [switch]$Recorded,
          [AllowEmptyString()][AllowNull()][string]$DeploymentId = "")
    $name = Get-PersonalDeploymentName
    $newRoot = ""
    if ($env:LOCALAPPDATA) { $newRoot = Join-Path $env:LOCALAPPDATA "exasol\launcher\deployments" }
    $legacyRoot = Join-Path (Get-ExakitProfileHome) ".exasol\personal\deployments"
    $new = ""
    if ($newRoot) { $new = Join-Path $newRoot $name }
    $legacy = Join-Path $legacyRoot $name
    $answer = [pscustomobject]@{ Dir = ""; New = $new; Legacy = $legacy; Status = ""; NewRoot = $newRoot; LegacyRoot = $legacyRoot; Name = $name }
    # A recorded folder that is gone: the launcher is asked where its
    # deployments are (once per process, Get-PersonalLauncherDeployments).
    if ($Recorded -and $Path -and -not (Test-Path -LiteralPath $Path) -and
        (Get-Command Get-PersonalLauncherDeployments -ErrorAction SilentlyContinue)) {
        $null = Get-PersonalLauncherDeployments
    }
    $rows = @()
    $listed = Get-Variable -Name PersonalLauncherListed -Scope Script -ValueOnly -ErrorAction SilentlyContinue
    if ($listed) {
        # Not @( ): -ValueOnly hands the array over as ONE object.
        $listedRows = Get-Variable -Name PersonalLauncherDeployments -Scope Script -ValueOnly -ErrorAction SilentlyContinue
        foreach ($d in $listedRows) {
            if ($d -and $d.Path) { $rows += [pscustomobject]@{ Path = "$($d.Path)"; Status = "$($d.Status)"; Name = "$($d.Name)" } }
        }
    }
    $roots = @()
    foreach ($root in @($newRoot, $legacyRoot)) { if ($root -and $roots -notcontains $root) { $roots += $root } }
    foreach ($row in $rows) {
        $parent = Split-Path -Parent $row.Path
        if ($parent -and $roots -notcontains $parent) { $roots += $parent }
    }
    $statusOf = {
        param([string]$Dir)
        foreach ($row in $rows) { if ($row.Path -eq $Dir) { return $row.Status } }
        return ""
    }
    $isLauncher = (-not $Path) -or ($new -and $Path -eq $new) -or ($Path -eq $legacy) -or
        (@($rows | Where-Object { $_.Path -eq $Path }).Count -gt 0) -or
        ($roots -contains (Split-Path -Parent $Path))
    if (-not $isLauncher) { $answer.Dir = $Path; return $answer }
    if ($Recorded -and $Path) {
        $answer.Dir = $Path
        if (Test-Path -LiteralPath $Path) { $answer.Status = & $statusOf $Path; return $answer }
        # Gone: followed only to another of the launcher's folders, and only
        # when the deployment there carries the kit's id.
        $want = "" + $DeploymentId
        if (-not $PSBoundParameters.ContainsKey('DeploymentId') -and
            (Get-Command Get-ExakitManifestValue -ErrorAction SilentlyContinue)) {
            try { $want = "" + (Get-ExakitManifestValue "runtime.deployment_id") } catch { $want = "" }
        }
        if (-not $want) { return $answer }
        $candidates = @()
        foreach ($row in $rows) { $candidates += $row.Path }
        foreach ($root in $roots) {
            if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
            foreach ($e in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) { $candidates += $e.FullName }
        }
        foreach ($to in $candidates) {
            if (-not $to -or $to -eq $Path -or -not (Test-Path -LiteralPath $to -PathType Container)) { continue }
            if ((Read-PersonalDeploymentId -Dir $to) -ceq $want) { $answer.Dir = $to; $answer.Status = & $statusOf $to; return $answer }
        }
        return $answer
    }
    if ($Path -and $Path -ne $new -and $Path -ne $legacy) {
        $answer.Dir = $Path
        $answer.Status = & $statusOf $Path
        return $answer
    }
    if ($new -and (Test-Path -LiteralPath $new -PathType Container)) { $answer.Dir = $new }
    elseif (Test-Path -LiteralPath $legacy -PathType Container) { $answer.Dir = $legacy }
    else {
        foreach ($row in $rows) {
            if ((Split-Path -Leaf $row.Path) -ceq $name -and (Test-Path -LiteralPath $row.Path -PathType Container)) { $answer.Dir = $row.Path; break }
        }
    }
    if (-not $answer.Dir) {
        if ($Path) { $answer.Dir = $Path }
        elseif ($new) { $answer.Dir = $new }
        else { $answer.Dir = $legacy }
    }
    $answer.Status = & $statusOf $answer.Dir
    return $answer
}

# Test-PersonalDeploymentFolder <dir> - does <dir> hold an Exasol Personal
# deployment, by its own files (.exasolLauncherState.json, deployment.json)?
# No launcher is asked: the scan of the older root, the leftover
# starter-kit-local and the rename's checks read files only.
function Test-PersonalDeploymentFolder {
    param([AllowEmptyString()][AllowNull()][string]$Dir = "")
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return $false }
    foreach ($file in @(".exasolLauncherState.json", "deployment.json")) {
        if (Test-Path -LiteralPath (Join-Path $Dir $file) -PathType Leaf) { return $true }
    }
    return $false
}

# Read-PersonalDeploymentId -Dir <dir> - the launcher's id for the deployment
# in <dir>, or "". THE ONE PLACE the PowerShell side reads it (the follow of a
# moved folder, the id the kit records, the leftover scan, the language
# container lookup). The launcher's own state first: it names its containers
# from .exasolLauncherState.json, and deployment.json can be older than it, or
# say "local" (what the launcher writes there when it cannot read its state).
# Read as JSON, the top-level key only; empty, blank and "local" are no id.
# Twin of detect_personal_deployment_id (detect.sh).
function Read-PersonalDeploymentId {
    param([AllowEmptyString()][AllowNull()][string]$Dir = "")
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return "" }
    foreach ($name in @(".exasolLauncherState.json", "deployment.json")) {
        $file = Join-Path $Dir $name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
        try { $doc = [System.IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop } catch { continue }
        if ($null -eq $doc -or $doc -is [array]) { continue }
        $property = $doc.PSObject.Properties["deploymentId"]
        if ($property -and ($property.Value -is [string]) -and $property.Value.Trim() -and $property.Value.Trim() -ne "local") {
            return $property.Value.Trim()
        }
    }
    return ""
}

# Get-ExakitPersonalKitDir - the folder the kit's own Exasol Personal database
# was recorded in: its ownership receipt when the kit owns it, the recorded
# deployment folder when no receipt was ever written (kits up to 0.2.4).
# "" for a database recorded as the user's. Twin of exakit_personal_kit_dir.
function Get-ExakitPersonalKitDir {
    $owner = "" + (Get-ExakitManifestValue "runtime.ownership")
    if ($owner -eq "kit") { return ("" + (Get-ExakitManifestValue "runtime.ownership_path")) }
    if (-not $owner) { return ("" + (Get-ExakitManifestValue "runtime.deployment_dir")) }
    return ""
}

# Get-ExakitPersonalKitMissing - "<kit folder>|<folder found>" when the kit's
# own deployment is gone from the folder it recorded, and the launcher's
# folder holds a deployment that is not provably the kit's (another id, or no
# id recorded). "" otherwise. That deployment is the user's: the record is
# left as it is, the kit never manages it as its own, and status and
# uninstall say that the kit's own was not found. Twin of
# exakit_personal_kit_missing.
function Get-ExakitPersonalKitMissing {
    if (("" + (Get-ExakitManifestValue "runtime.type")) -ne "personal") { return "" }
    $kit = Get-ExakitPersonalKitDir
    if (-not $kit -or (Test-Path -LiteralPath $kit)) { return "" }
    if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
    if ((Resolve-PersonalDeployDir -Path $kit -Recorded).Dir -ne $kit) { return "" }
    $found = "" + (Get-Variable -Name PersonalDeployDir -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $found -or $found -eq $kit -or -not (Test-Path -LiteralPath $found -PathType Container)) { return "" }
    return "$kit|$found"
}

# Get-ExakitPersonalDbState - "kit_database_missing|<kit folder>|<folder
# found>" when the deployment folder in use is not one the kit may act on, ""
# otherwise. THE ONE RULE for every lifecycle or write action on the database:
# the folder is used only when it is the kit's own (the deployment id the kit
# recorded) or one the user adopted on purpose (runtime.ownership "user",
# written by the installer's adoption answer, for that folder). Else: the
# kit's own folder is gone and another deployment was found
# (Get-ExakitPersonalKitMissing); the kit's own folder holds a deployment with
# another id (MCU-02, found = kit); an adopted folder is gone and another was
# found. The remedy is the installer, which asks which database to use.
# Twin of exakit_personal_db_state, which says more.
function Get-ExakitPersonalDbState {
    if (("" + (Get-ExakitManifestValue "runtime.type")) -ne "personal") { return "" }
    $missing = "" + (Get-ExakitPersonalKitMissing)
    if ($missing) { return "kit_database_missing|$missing" }
    if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
    $dir = "" + (Get-Variable -Name PersonalDeployDir -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    if (-not $dir) { return "" }
    if (("" + (Get-ExakitManifestValue "runtime.ownership")) -eq "user") {
        $rec = "" + (Get-ExakitManifestValue "runtime.ownership_path")
        if (-not $rec) { $rec = "" + (Get-ExakitManifestValue "runtime.deployment_dir") }
        if (-not $rec -or (Test-Path -LiteralPath $rec)) { return "" }
        if ((Resolve-PersonalDeployDir -Path $rec -Recorded).Dir -ne $rec) { return "" }
        if ($dir -eq $rec -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return "" }
        return "kit_database_missing|$rec|$dir"
    }
    $kit = "" + (Get-ExakitPersonalKitDir)
    if (-not $kit -or $kit -ne $dir -or -not (Test-Path -LiteralPath $kit -PathType Container)) { return "" }
    $want = "" + (Get-ExakitManifestValue "runtime.deployment_id")
    if (-not $want) { return "" }
    $has = "" + (Read-PersonalDeploymentId -Dir $kit)
    if (-not $has -or $has -ceq $want) { return "" }
    return "kit_database_missing|$kit|$kit"
}

# Test-ExakitKitDatabaseGuard [-Json] - $true when the kit may act on the
# database folder in use (Get-ExakitPersonalDbState is ""). Otherwise it says
# so, with no launcher call, and answers $false: on the screen (once per
# process), or with -Json as one JSON object on stdout in the shape `status
# --json` gives this state. Every lifecycle command asks it before it touches
# the launcher, and the functions they reach ask it again. Twin of
# exakit_kit_database_guard.
$script:ExakitKitDbGuardSaid = $false
function Test-ExakitKitDatabaseGuard {
    param([switch]$Json)
    $state = ""
    try { $state = "" + (Get-ExakitPersonalDbState) } catch { $state = "" }
    if (-not $state) { return $true }
    $parts = @($state.Split("|"))
    $kit = "" + $parts[1]
    $found = "" + $parts[2]
    if ($Json) {
        $answer = [pscustomobject]@{
            ok = $false; installed = $true; status = "no database"
            error = "the kit's own database was not found at $kit, and the deployment at $found is not the kit's"
            remedy = (Get-ExakitInstallCommand)
            remedy_hint = "the installer asks which database to use"
            runtime = [pscustomobject]@{ state = "kit_database_missing"; deployment_dir = $kit; found = $found }
        }
        [Console]::Out.WriteLine(($answer | ConvertTo-Json -Depth 4 -Compress))
        return $false
    }
    if (-not $script:ExakitKitDbGuardSaid) {
        $script:ExakitKitDbGuardSaid = $true
        Write-ExakitError "The kit's own database was not found at $kit."
        Info "The deployment at $found is not the kit's, so the kit does not act on it."
        Info "To use it with the kit, re-run the installer: $(Get-ExakitInstallCommand)"
    }
    return $false
}

# Get-ExakitHomeBase - the directory the kit's own state hangs off.
#
# PowerShell's $HOME comes from the account's home-directory attribute, which on
# a domain-joined machine is routinely a mapped drive (H:\) or a UNC share
# (\\server\share\user). Neither can host this kit: the container engine
# cannot bind-mount a network path, and the free-space probe
# answers -1 for anything that is not a local X: drive - so the install failed
# before it had done anything, on a machine where nothing was actually wrong.
# $env:USERPROFILE is the local profile on this machine and is what every other
# Windows tool means by "home".
#
# THE CATCH is that changing the default MOVES where an existing install is
# found. A kit deployed by an earlier version of this file sits under $HOME, and
# quietly looking somewhere else would report a healthy machine as not installed
# and then build a second copy beside the first. So an install that is already
# there keeps winning, and USERPROFILE is the default only where there is
# nothing to find.
function Get-ExakitHomeBase {
    $base = $env:USERPROFILE
    if (-not $base) { return $HOME }
    if ($base -eq $HOME) { return $base }
    if (Test-Path (Join-Path $base ".exasol-starter-kit\manifest.json")) { return $base }
    # $HOME is probed only when it is somewhere we can reach quickly: Test-Path
    # on a disconnected share blocks for seconds, and this runs on every command.
    if ((Test-ExakitLocalPath $HOME) -and
        (Test-Path (Join-Path $HOME ".exasol-starter-kit\manifest.json"))) { return $HOME }
    return $base
}
$script:ExakitHomeBase = Get-ExakitHomeBase
$script:ExakitHome   = if ($env:EXAKIT_HOME) { $env:EXAKIT_HOME } else { Join-Path $script:ExakitHomeBase ".exasol-starter-kit" }
$script:LogDir       = Join-Path $script:ExakitHome "logs"
$script:CacheDir     = Join-Path $script:ExakitHome "cache"
$script:CredsDir     = Join-Path $script:ExakitHome "credentials"
$script:ManifestPath = Join-Path $script:ExakitHome "manifest.json"
$script:McpDir       = Join-Path $script:ExakitHome "mcp"
# Where an approved query is saved so it can be re-run tomorrow. The skill's
# closing step ("make it rerunnable") names this directory by name, so it has to
# exist: telling an agent to write into a path nothing creates turns the last
# step of the trust loop into a mkdir it has to guess at.
$script:WorkflowsDir = Join-Path $script:ExakitHome "workflows"
$script:BinDir       = if ($env:EXAKIT_BIN_DIR) { $env:EXAKIT_BIN_DIR } else { Join-Path $script:ExakitHomeBase ".local\bin" }
# Ownership records provenance. Shared binaries/deployments are never inferred
# to be kit-owned from a matching filename or a completed installation step.
function Get-ExakitOwnershipKey {
    param([string]$Id)
    switch ($Id) {
        { $_ -in @('database','runtime') } { return 'runtime' }
        { $_ -in @('personal','launcher','exasol') } { return 'components.personal' }
        'mcp' { return 'components.mcp_server' }
        default { return ('components.' + $Id.Replace('-','_')) }
    }
}
# Test-ExakitLegacyKitOwned <id> - for a component with no ownership receipt
# at all: did the kit install it? Read only from what the kit's own manifest
# recorded, never from PATH. Twin of _exakit_legacy_kit_owned in common.sh.
function Test-ExakitLegacyKitOwned {
    param([string]$Id)
    $same = { param($a, $b) $a -and $b -and ([string]::Equals($a, $b, [StringComparison]::OrdinalIgnoreCase)) }
    switch ($Id) {
        { $_ -in @('personal','launcher','exasol') } {
            $launcher = "" + (Get-ExakitManifestValue "runtime.launcher")
            return [bool]((& $same $launcher (Join-Path $script:BinDir "exasol.exe")) -and (Test-Path -LiteralPath $launcher -PathType Leaf))
        }
        'exapump' {
            $path = "" + (Get-ExakitManifestValue "components.exapump.path")
            $kitPath = if ($env:EXAKIT_EXAPUMP_BIN) { $env:EXAKIT_EXAPUMP_BIN } else { Join-Path $script:BinDir "exapump.exe" }
            return [bool]((& $same $path $kitPath) -and (Test-Path -LiteralPath $path))
        }
        { $_ -in @('database','runtime') } {
            if (("" + (Get-ExakitManifestValue "runtime.type")) -ne "personal") { return $false }
            if (-not (Test-ExakitLegacyKitOwned 'personal')) { return $false }
            $dir = "" + (Get-ExakitManifestValue "runtime.deployment_dir")
            if (-not $dir) { return $false }
            # Followed to where launcher 2.5.0 moved it, as the live folder is.
            $dir = (Resolve-PersonalDeployDir -Path $dir -Recorded).Dir
            if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
            $deployDir = Get-Variable -Name PersonalDeployDir -Scope Script -ValueOnly -ErrorAction SilentlyContinue
            return [bool](-not $deployDir -or (& $same $dir $deployDir))
        }
        'mcp' {
            return [bool]("" + (Get-ExakitManifestValue "components.mcp_server.version") + (Get-ExakitManifestValue "components.mcp_server.backend"))
        }
        'uv' {
            # The kit's own bin-folder uv (managed) that is byte for byte the
            # uv of the pinned release the kit verified for the recorded
            # version: kits 0.2.3 to 0.2.5 wrote no receipt for uv (audit
            # UPG-06). A uv the user put at the same path stays theirs.
            $path = "" + (Get-ExakitManifestValue "components.uv.path")
            if (-not (& $same $path (Get-ExakitUvKitBin)) -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
            if (("" + (Get-ExakitManifestValue "components.uv.managed")) -ne 'true') { return $false }
            $want = Get-ExakitUvBinarySha256 ("uv-" + (Get-ExakitManifestValue "components.uv.version") + "-" + (Get-ExakitUvPlatform).Key)
            if (-not $want) { return $false }
            try { return [bool]((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $want) } catch { return $false }
        }
    }
    return $false
}
function Get-ExakitComponentOwnership {
    param([string]$Id)
    if ($Id -in @('exakit','kit2','skills')) { return 'kit' }
    $key = Get-ExakitOwnershipKey $Id
    $owner = Get-ExakitManifestValue "$key.ownership"
    $changed = $false
    if ($owner -eq 'kit') {
        $file = Get-ExakitManifestValue "$key.ownership_path"
        $digest = Get-ExakitManifestValue "$key.ownership_sha256"
        $live = ""
        if ($Id -in @('personal','launcher','exasol') -and (Get-Command Get-PersonalCli -ErrorAction SilentlyContinue)) { $live = Get-PersonalCli }
        elseif ($Id -eq 'exapump' -and (Get-Command Get-ExapumpCli -ErrorAction SilentlyContinue)) { $live = Get-ExapumpCli }
        elseif ($Id -in @('database','runtime')) {
            # The folder as it is now, and the receipt followed to where the
            # launcher moved it: a database launcher 2.5.0 moved is still the kit's.
            if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
            $live = $script:PersonalDeployDir
            if ($file) { $file = (Resolve-PersonalDeployDir -Path ("" + $file) -Recorded).Dir }
            # ANOTHER DEPLOYMENT IN THE KIT'S FOLDER (MCU-02): the kit's own
            # destroyed and the user's made in the same place carries another
            # id. It is the user's. Twin of the same check in
            # exakit_component_ownership.
            $want = "" + (Get-ExakitManifestValue "runtime.deployment_id")
            if ($want -and $live -and (Get-Command Read-PersonalDeploymentId -ErrorAction SilentlyContinue)) {
                $has = Read-PersonalDeploymentId -Dir ("" + $live)
                if ($has -and $has -cne $want) { $owner = 'user' }
            }
        }
        if ($file -and $live -and $file -ne $live) { $owner = 'user' }
        if ($digest -and $file -and (Test-Path -LiteralPath $file -PathType Leaf)) {
            try { if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $digest) { $owner = 'user'; $changed = $true } }
            catch { $owner = 'unknown'; $changed = $true }
        }
    }
    # A RECEIPT OF THE KIT'S CUT SHORT WHILE IT WAS WRITTEN (Set-ExakitComponentOwnership
    # writes `unknown` first): a launcher that still has the checksum on record
    # is the file the kit recorded. A receipt of the user's has no checksum.
    if ($owner -eq 'unknown' -and $Id -in @('personal','launcher','exasol')) {
        $file = "" + (Get-ExakitManifestValue "$key.ownership_path")
        $digest = "" + (Get-ExakitManifestValue "$key.ownership_sha256")
        if ($file -and $digest -and (Test-Path -LiteralPath $file -PathType Leaf)) {
            $live = $file
            if (Get-Command Get-PersonalCli -ErrorAction SilentlyContinue) { $live = "" + (Get-PersonalCli) }
            try { if ($live -eq $file -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $digest) { return 'kit' } } catch { }
        }
    }
    # THE LAUNCHER IN THE KIT'S FOLDER IS THE KIT'S BY ITS PLACE, with no
    # receipt (an install cut short, a lost record) or with one that names
    # another path. Only a file that changed since the kit recorded it there
    # keeps the answer above.
    if ($owner -ne 'kit' -and -not $changed -and $Id -in @('personal','launcher','exasol') -and
        (Get-Command Get-PersonalSeparateBinPath -ErrorAction SilentlyContinue) -and (Get-Command Get-PersonalCli -ErrorAction SilentlyContinue)) {
        $kitFolder = "" + (Get-PersonalSeparateBinPath)
        if ($kitFolder -and (Test-Path -LiteralPath $kitFolder -PathType Leaf) -and ("" + (Get-PersonalCli)) -eq $kitFolder) { return 'kit' }
    }
    if ($owner -in @('kit','user','unknown')) { return $owner }
    # NO RECEIPT AT ALL: an install made before receipts existed (every kit up
    # to 0.2.4). The kit's own manifest says what it installed. Twin of the
    # same arm in exakit_component_ownership.
    if (-not $owner -and (Test-ExakitLegacyKitOwned $Id)) { return 'kit' }
    # 'engine': the Scheduler's 0.2.5 receipt names only its engine under the
    # kit home. The VS Code extension's 0.2.5 receipt names nothing there, but
    # version + extension_id + code_cli with no ownership key is a shape only
    # the kit ever wrote (audit STA-01). Twin of exakit_component_ownership.
    if ($Id -notin @('personal','launcher','exasol','database','runtime','exapump')) {
        foreach ($field in @('venv','home','python','path','engine')) {
            $p = "" + (Get-ExakitManifestValue "$key.$field")
            if ($p -and $p.StartsWith($script:ExakitHome + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return 'kit' }
        }
        if (-not $owner -and ("" + (Get-ExakitManifestValue "$key.version")) -and
            ("" + (Get-ExakitManifestValue "$key.extension_id")) -and ("" + (Get-ExakitManifestValue "$key.code_cli"))) { return 'kit' }
    }
    return 'unknown'
}
function Set-ExakitComponentOwnership {
    param([string]$Id, [ValidateSet('kit','user','unknown')][string]$Ownership, [string]$OwnedPath = "")
    Set-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership" "unknown"
    if ($OwnedPath) { Set-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership_path" $OwnedPath }
    else { Remove-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership_path" }
    if ($Ownership -eq 'kit' -and $OwnedPath -and (Test-Path -LiteralPath $OwnedPath -PathType Leaf)) {
        Set-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership_sha256" (Get-FileHash -LiteralPath $OwnedPath -Algorithm SHA256).Hash
    } else { Remove-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership_sha256" }
    Set-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership" $Ownership
}
# Get-ExakitLegacyKitPath <id> - the file Test-ExakitLegacyKitOwned proves the
# kit installed, from what the old kit recorded; empty for an id whose proof
# names no file (the database's proof already pins the deployment folder).
# Twin of _exakit_legacy_kit_path in common.sh.
function Get-ExakitLegacyKitPath {
    param([string]$Id)
    switch ($Id) {
        { $_ -in @('personal','launcher','exasol') } { return "" + (Get-ExakitManifestValue "runtime.launcher") }
        'exapump' { return "" + (Get-ExakitManifestValue "components.exapump.path") }
        'uv' { return "" + (Get-ExakitManifestValue "components.uv.path") }
    }
    return ""
}
function Set-ExakitReusedOwnership {
    param([string]$Id, [string]$OwnedPath = "")
    $receipt = Get-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership_path"
    $existing = Get-ExakitComponentOwnership $Id
    $legacyPath = Get-ExakitLegacyKitPath $Id
    $legacyPathMatches = (-not $OwnedPath) -or (-not $legacyPath) -or [string]::Equals($legacyPath, $OwnedPath, [StringComparison]::OrdinalIgnoreCase)
    if ($existing -eq 'kit' -and -not (Get-ExakitManifestValue "$(Get-ExakitOwnershipKey $Id).ownership") -and $legacyPathMatches) {
        # The kit's own install from before receipts: write the receipt it
        # never had. Twin of the same arm in exakit_reuse_ownership.
        # Only for the path that proof is about (#40): Get-ExapumpCli answers
        # the copy first on PATH, which can be the user's own, and a kit
        # receipt on it let a repair and the uninstall delete it. Any other
        # path is the user's, as below.
        Set-ExakitComponentOwnership $Id 'kit' $OwnedPath
    } elseif ($existing -ne 'kit' -or ($OwnedPath -and $receipt -ne $OwnedPath)) { Set-ExakitComponentOwnership $Id 'user' $OwnedPath }
}
function Test-ExakitComponentManaged {
    param([string]$Id)
    return ((Get-ExakitComponentOwnership $Id) -eq 'kit')
}
function Get-ExakitPreservedComponentPaths {
    $ids = @('database','personal','exapump','pyexasol','mcp') + @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
    foreach ($id in $ids) {
        if (Test-ExakitComponentManaged $id) { continue }
        $key = Get-ExakitOwnershipKey $id
        foreach ($field in @('ownership_path','deployment_dir','path','venv','home','python')) {
            $candidate = Get-ExakitManifestValue "$key.$field"
            if ($candidate -and $candidate.StartsWith($script:ExakitHome + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { $candidate }
        }
    }
}
function Write-ExakitPreservedComponent {
    param([string]$Id)
    Info "Leaving $Id as it is (the kit did not install it, or has no record that it did)."
}

# Resolve-ExakitLinkTarget <path> - the file a symlink chain ends at (a winget
# Links\uv.exe points into its package folder). Twin of _exakit_resolve_link.
function Resolve-ExakitLinkTarget {
    param([string]$Path)
    $current = $Path
    for ($i = 0; $i -lt 20; $i++) {
        $item = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue
        if ($null -eq $item -or -not $item.LinkType) { break }
        $target = @($item.Target)[0]
        if (-not $target) { break }
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path (Split-Path -Parent $current) $target }
        $current = $target
    }
    try { return [IO.Path]::GetFullPath($current) } catch { return $current }
}

# Test-ExakitPathUnder <path> <folder> - is <path> inside <folder>?
function Test-ExakitPathUnder {
    param([string]$Path, [string]$Folder)
    if (-not $Path -or -not $Folder) { return $false }
    $root = $Folder.TrimEnd('\', '/')
    return ($Path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -or
            $Path.StartsWith($root + '/', [StringComparison]::OrdinalIgnoreCase))
}

# The pyexasol probe for Get-ExakitForeignOwner, run by the user's own Python.
# Twin of _EXAKIT_PIP_PROBE in common.sh (the same words).
$script:ExakitPipProbe = @'
import os, site, sys, sysconfig
import importlib.util as u
venv = sys.prefix != getattr(sys, "base_prefix", sys.prefix)
if not venv and os.path.isfile(os.path.join(sysconfig.get_path("stdlib") or "", "EXTERNALLY-MANAGED")):
    print("managed"); sys.exit(0)
if hasattr(os, "geteuid") and os.geteuid() == 0:
    print("root"); sys.exit(0)
spec = u.find_spec("pyexasol")
if spec is None or not spec.origin:
    print("missing"); sys.exit(0)
if u.find_spec("pip") is None:
    print("nopip"); sys.exit(0)
where = os.path.dirname(os.path.dirname(os.path.abspath(spec.origin)))
user = site.ENABLE_USER_SITE and os.path.abspath(site.getusersitepackages()) == where
if user:
    print("user")
elif os.access(where, os.W_OK):
    print("venv" if venv else "site")
else:
    print("readonly")
'@

# Get-ExakitPipProbeWord <python> - that Python's answer to the probe above.
function Get-ExakitPipProbeWord {
    param([string]$Python)
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        # The probe holds double quotes, which 5.1 passes on unescaped.
        $probeArgs = ConvertTo-ExakitNativeArgs @("-c", $script:ExakitPipProbe)
        return ("" + (& $Python @probeArgs 2>$null | Select-Object -Last 1)).Trim()
    } catch { return "" } finally { $ErrorActionPreference = $previous }
}

# Get-ExakitExapumpMinVersion - the oldest exapump the kit will run, from this
# kit copy's versions.json (components.exapump.min_version), else the
# constant. Twin of exakit_exapump_min_version in common.sh.
function Get-ExakitExapumpMinVersion {
    $value = "" + (Get-ExakitVersionsPin -Path "components.exapump.min_version")
    if ($value -and $value -match '^[0-9.]+$') { return $value }
    return $script:ExapumpMinVersionFallback
}

# Test-ExakitFolderWritable <folder> - can this user create a file in it? Asked
# by creating one and removing it again: the ACL is the only real answer.
function Test-ExakitFolderWritable {
    param([string]$Folder)
    if (-not $Folder -or -not (Test-Path -LiteralPath $Folder -PathType Container)) { return $false }
    $probe = Join-Path $Folder (".exakit-write-" + [guid]::NewGuid().ToString("N"))
    try {
        [System.IO.File]::WriteAllText($probe, "")
        Remove-Item -Force -LiteralPath $probe -ErrorAction SilentlyContinue
        return $true
    } catch { return $false }
}

# Get-ExakitForeignOwner <id> <advertised> [binary] - for a component the kit
# did not install, the tool that owns it: Kind (empty: no owner the kit can
# name for sure), Owner (its name on the screen), Command (as shown, and as the
# user can run it), Bin, Args (what is run) and Why (one the kit must not
# touch, with Command when there is one the user can run instead). Read-only
# questions only, never an update. uv, pyexasol and exapump only.
#   uv        winget    it is in (or links into) winget's astral-sh.uv package
#             scoop     it is scoop's apps\uv, or its shim beside one
#             pipx      it is in pipx's own venvs\uv
#             installer the uv installer's receipt names its folder
#   pyexasol  pip of the Python it was found in, only in a venv, the user
#             site or a site the user can write to, never a PEP 668 one
#   exapump   scoop     it is scoop's apps\exapump, or its shim beside one
#             cargo     it is in %CARGO_HOME%\bin (else ~\.cargo\bin).
#                       exapump is not on crates.io, so cargo builds the
#                       release tag from its repository
#             replace   a plain file of the user's in a folder they can write
#                       to: the kit's verified download replaces it there
#             readonly  a folder only an administrator can write to: kept,
#                       with the command to run as administrator (Why)
#             (exapump publishes no winget package, so winget is not asked)
# [binary] is the exapump to judge (the installer's), else the recorded one.
# Twin of exakit_foreign_owner in common.sh (Homebrew is not on Windows).
function Get-ExakitForeignOwner {
    param([string]$Id, [string]$Advertised, [string]$Binary = "")
    $found = @{ Kind = ""; Owner = ""; Command = ""; Bin = ""; Args = @(); Why = "" }
    if ($Id -eq "exapump") {
        $exe = $Binary
        if (-not $exe) {
            $exe = "" + (Get-ExakitManifestValue "components.exapump.path")
            if (-not $exe -or -not (Test-Path -LiteralPath $exe)) {
                $cmd = Get-Command exapump -ErrorAction SilentlyContinue
                if ($cmd) { $exe = $cmd.Source } else { $exe = "" }
            }
        }
        if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) { return $found }
        $found.Bin = $exe
        $real = Resolve-ExakitLinkTarget $exe
        if (Get-Command scoop -ErrorAction SilentlyContinue) {
            $scoopRoot = $env:SCOOP
            if (-not $scoopRoot) { $scoopRoot = Join-Path (Get-ExakitProfileHome) "scoop" }
            $app = Join-Path $scoopRoot "apps\exapump"
            $shim = Join-Path $scoopRoot "shims\exapump.exe"
            if ((Test-ExakitPathUnder $real $app) -or ($exe -eq $shim -and (Test-Path -LiteralPath $app))) {
                $found.Kind = "scoop"; $found.Owner = "scoop"
                $found.Command = "scoop update exapump"
                return $found
            }
        }
        $cargoHome = $env:CARGO_HOME
        if (-not $cargoHome) { $cargoHome = Join-Path (Get-ExakitProfileHome) ".cargo" }
        $cargoBin = Join-Path $cargoHome "bin"
        if ((Test-ExakitPathUnder $exe $cargoBin) -or (Test-ExakitPathUnder $real $cargoBin)) {
            $found.Command = "cargo install --git https://github.com/$($script:ExapumpRepo) --tag v$Advertised --locked --force exapump"
            if (Get-Command cargo -ErrorAction SilentlyContinue) { $found.Kind = "cargo"; $found.Owner = "cargo" }
            else { $found.Why = "nocargo" }
            return $found
        }
        # Only a plain file is replaced: a link points into something that
        # manages its own versions.
        $item = Get-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
        if ($null -eq $item -or $item.LinkType) { return $found }
        if ((Test-ExakitFolderWritable (Split-Path -Parent $exe)) -and (Get-Command Update-ExapumpInPlace -ErrorAction SilentlyContinue)) {
            $found.Kind = "replace"; $found.Owner = "the kit's verified download"
            $found.Command = "exakit update exapump"
            return $found
        }
        $found.Why = "readonly"
        $found.Command = "exakit update exapump"
        return $found
    }
    if ($Id -eq "uv") {
        $uv = (Get-ExakitUvReport).Path
        if (-not $uv -or -not (Test-Path -LiteralPath $uv)) { return $found }
        $real = Resolve-ExakitLinkTarget $uv
        if ($env:LOCALAPPDATA -and (Get-Command winget -ErrorAction SilentlyContinue)) {
            $packages = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
            if ((Test-ExakitPathUnder $real $packages) -and ($real.Substring($packages.Length + 1) -like "astral-sh.uv_*")) {
                $found.Kind = "winget"; $found.Owner = "winget"; $found.Bin = "winget"
                $found.Args = @("upgrade", "--id", "astral-sh.uv", "--exact", "--silent", "--accept-source-agreements", "--accept-package-agreements")
                $found.Command = "winget " + ($found.Args -join " ")
                return $found
            }
        }
        if (Get-Command scoop -ErrorAction SilentlyContinue) {
            $scoopRoot = $env:SCOOP
            if (-not $scoopRoot) { $scoopRoot = Join-Path (Get-ExakitProfileHome) "scoop" }
            $app = Join-Path $scoopRoot "apps\uv"
            $shim = Join-Path $scoopRoot "shims\uv.exe"
            if ((Test-ExakitPathUnder $real $app) -or ($uv -eq $shim -and (Test-Path -LiteralPath $app))) {
                $found.Kind = "scoop"; $found.Owner = "scoop"; $found.Bin = "scoop"
                $found.Args = @("update", "uv"); $found.Command = "scoop update uv"
                return $found
            }
        }
        if (Get-Command pipx -ErrorAction SilentlyContinue) {
            $pipxHome = ""
            try { $pipxHome = "" + (& pipx environment --value PIPX_HOME 2>$null | Select-Object -First 1) } catch { $pipxHome = "" }
            if ($pipxHome -and (Test-ExakitPathUnder $real (Join-Path $pipxHome.Trim() "venvs\uv"))) {
                $found.Kind = "pipx"; $found.Owner = "pipx"; $found.Bin = "pipx"
                $found.Args = @("upgrade", "uv"); $found.Command = "pipx upgrade uv"
                return $found
            }
        }
        $receipts = @()
        if ($env:XDG_CONFIG_HOME) { $receipts += (Join-Path $env:XDG_CONFIG_HOME "uv\uv-receipt.json") }
        if ($env:LOCALAPPDATA) { $receipts += (Join-Path $env:LOCALAPPDATA "uv\uv-receipt.json") }
        if ($env:APPDATA) { $receipts += (Join-Path $env:APPDATA "uv\uv-receipt.json") }
        $dir = (Split-Path -Parent $uv).TrimEnd('\', '/')
        foreach ($receipt in $receipts) {
            if (-not $Advertised -or -not (Test-Path -LiteralPath $receipt)) { continue }
            $at = ""
            try { $at = "" + (Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json).install_prefix } catch { $at = "" }
            $at = $at.TrimEnd('\', '/')
            if ($at -and ($dir -eq $at -or $dir -eq (Join-Path $at "bin"))) {
                $found.Kind = "self"; $found.Owner = "the uv installer"; $found.Bin = $uv
                $found.Args = @("self", "update", $Advertised); $found.Command = "uv self update $Advertised"
                return $found
            }
        }
        return $found
    }
    if ($Id -eq "pyexasol") {
        $python = Get-ExakitManifestValue "components.pyexasol.python"
        if (-not $python -or -not (Test-Path -LiteralPath $python)) { $found.Why = "missing"; return $found }
        $found.Bin = $python
        $why = Get-ExakitPipProbeWord $python
        $shown = Get-ExakitTilde $python
        if ($why -eq "venv" -or $why -eq "site") {
            $found.Args = @("-m", "pip", "install", "--upgrade", "pyexasol")
        } elseif ($why -eq "user") {
            $found.Args = @("-m", "pip", "install", "--user", "--upgrade", "pyexasol")
        } elseif ($why -eq "managed") {
            $found.Why = "managed"; return $found
        } else {
            $found.Why = "other"; return $found
        }
        $found.Kind = "pip"; $found.Owner = "pip"
        if ($why -eq "user") { $found.Kind = "pip-user" }
        $found.Command = "$shown " + ($found.Args -join " ")
        return $found
    }
    return $found
}

# Update-ExakitForeignComponent <id> <installed> <advertised> - the `exakit
# update` arm for a component the kit did not install: behind the advertised
# version, uv, pyexasol and exapump are updated THROUGH THE TOOL THAT OWNS
# THEM. The one file the kit writes itself is a user's plain exapump in a
# folder they can write to, replaced where it is by the kit's verified
# download (still theirs, at the same path). No owner the kit can name, or an
# owner update that did not work, keeps it with one line saying what to run: a
# warning, never a failed update. Equal or newer is left alone. Everything else
# keeps the line it always had. Returns the row's outcome. Twin of
# exakit_update_foreign in common.sh.
function Update-ExakitForeignComponent {
    param([string]$Id, [string]$Installed, [string]$Advertised)
    $known = ($Id -eq "uv" -or $Id -eq "pyexasol" -or $Id -eq "exapump")
    if ($known -and $Advertised -and (Test-ExakitVersionSame $Installed $Advertised)) {
        Add-ExakitUpdateNote -Component $Id -Outcome "current" -From $Installed -To $Advertised
        return "current"
    }
    if ($known -and $Advertised -and (Test-ExakitVersionNewer -Latest $Installed -Current $Advertised)) {
        Ok "$Id $Installed is newer than the tested $Advertised - keeping yours"
        Add-ExakitUpdateNote -Component $Id -Outcome "ahead" -From $Installed -To $Advertised
        return "ahead"
    }
    if (-not $known -or -not $Advertised -or -not (Test-ExakitVersionNewer -Latest $Advertised -Current $Installed)) {
        Write-ExakitPreservedComponent $Id
        Add-ExakitUpdateNote -Component $Id -Outcome "skipped" -From $Installed -To $Advertised `
            -Hint "kept as it is: the kit did not install it, or has no record that it did"
        return "skipped"
    }
    $owner = Get-ExakitForeignOwner -Id $Id -Advertised $Advertised
    if (-not $owner.Kind) {
        if ($owner.Why -eq "managed") {
            Info "Leaving pyexasol $Installed as it is. Its Python ($(Get-ExakitTilde $owner.Bin)) is managed by the operating system or a package manager (PEP 668), so the kit does not install into it. Update it with that package manager."
            $hint = "kept as it is: its Python is externally managed (PEP 668), so the kit does not install into it. Update it with the package manager that manages that Python"
        } elseif ($owner.Why -eq "readonly") {
            Info "Leaving exapump $Installed as it is. Only an administrator can change $(Get-ExakitTilde (Split-Path -Parent $owner.Bin)), so update it from a PowerShell window opened as administrator with: $($owner.Command)"
            $hint = "kept as it is: only an administrator can change the folder it is in. Run the remedy yourself"
        } elseif ($owner.Why -eq "nocargo") {
            Info "Leaving exapump $Installed as it is. It was installed with cargo, which is not on your PATH, so update it yourself with: $($owner.Command)"
            $hint = "kept as it is: it was installed with cargo, which could not be found. Run the remedy yourself"
        } elseif (-not $owner.Why) {
            Info "Leaving $Id $Installed as it is. The kit did not install it and could not tell which tool did, so update it with the tool you installed it with."
            $hint = "kept as it is: installed outside the kit, and the tool that installed it could not be found. Update it with that tool"
        } else {
            $where = "its Python"
            if ($owner.Bin) { $where = Get-ExakitTilde $owner.Bin }
            Info "Leaving pyexasol $Installed as it is. The kit cannot update it safely in $where, so update it the way you installed it."
            $hint = "kept as it is: the kit cannot update it safely in that Python environment. Update it the way you installed it"
        }
        $remedy = ""
        if ($owner.Why -eq "readonly" -or $owner.Why -eq "nocargo") { $remedy = $owner.Command }
        Add-ExakitUpdateNote -Component $Id -Outcome "skipped" -From $Installed -To $Advertised -Remedy $remedy -Hint $hint
        return "skipped"
    }
    if ($owner.Kind -eq "replace") {
        Info "exapump in $(Get-ExakitTilde (Split-Path -Parent $owner.Bin)) was not installed by the kit. Updating it where it is with the kit's verified download of exapump $Advertised."
        $how = "updated where it is with the kit's verified download: $(Get-ExakitTilde $owner.Bin)"
    } else {
        Info "$Id was installed with $($owner.Owner). Updating it with: $($owner.Command)"
        $how = "updated through its owner, $($owner.Owner): $($owner.Command)"
    }
    $previousLabel = $script:ExakitActiveLabel
    $script:ExakitActiveLabel = "Updating $Id with $($owner.Owner)"
    $global:LASTEXITCODE = 0
    $code = 1
    try {
        $code = Invoke-ExakitForeignRun -Id $Id -Owner $owner -Advertised $Advertised
    } catch { $code = 1 }
    $script:ExakitActiveLabel = $previousLabel
    if ("$code" -eq "0") {
        $now = Get-ExakitComponentCurrent $Id
        if ($now -and (Test-ExakitVersionNewer -Latest $now -Current $Installed)) {
            # The record follows the binary. Its path and owner stay the user's.
            if ($Id -eq "exapump") { Set-ExakitManifestValue "components.exapump.version" $now }
            Ok "$Id updated to $now ($($owner.Owner))"
            Add-ExakitUpdateNote -Component $Id -Outcome "updated" -From $Installed -To $now -Hint $how
            return "updated"
        }
        Warn2 "$Id is still at $Installed after updating it with $($owner.Owner). There is no newer release there yet, so it stays as it is."
        Add-ExakitUpdateNote -Component $Id -Outcome "skipped" -From $Installed -To $Advertised -Remedy $owner.Command `
            -Hint "kept as it is: updating it with $($owner.Owner) found no newer release"
        return "skipped"
    }
    Warn2 "Updating $Id with $($owner.Owner) did not work, so $Id $Installed stays as it is. Run it yourself: $($owner.Command)"
    Add-ExakitUpdateNote -Component $Id -Outcome "skipped" -From $Installed -To $Advertised -Remedy $owner.Command `
        -Hint "kept as it is: updating it with $($owner.Owner) did not work. Run the remedy yourself"
    return "skipped"
}

# Invoke-ExakitForeignRun <id> <owner> <advertised> - run the owner's update
# Get-ExakitForeignOwner chose, its output in the log; 0 when it worked. Twin
# of _exakit_foreign_run in common.sh. Each owner's arguments as literals: a
# "-m" splatted from an array would be read as a parameter name.
function Invoke-ExakitForeignRun {
    param([string]$Id, $Owner, [string]$Advertised)
    $owner = $Owner
    $code = 1
    try {
        switch ($owner.Kind) {
            "winget" { $code = @(Invoke-ExakitLogged "winget" "upgrade" "--id" "astral-sh.uv" "--exact" "--silent" "--accept-source-agreements" "--accept-package-agreements")[-1] }
            "scoop" { $code = @(Invoke-ExakitLogged "scoop" "update" $Id)[-1] }
            "cargo" { $code = @(Invoke-ExakitLogged "cargo" "install" "--git" "https://github.com/$($script:ExapumpRepo)" "--tag" "v$Advertised" "--locked" "--force" "exapump")[-1] }
            "replace" { if (Update-ExapumpInPlace -Path $owner.Bin -Version $Advertised) { $code = 0 } }
            "pipx" { $code = @(Invoke-ExakitLogged "pipx" "upgrade" "uv")[-1] }
            "self" { $code = @(Invoke-ExakitLogged $owner.Bin "self" "update" $Advertised)[-1] }
            "pip" { $code = @(Invoke-ExakitLogged $owner.Bin "-m" "pip" "install" "--upgrade" "pyexasol")[-1] }
            "pip-user" { $code = @(Invoke-ExakitLogged $owner.Bin "-m" "pip" "install" "--user" "--upgrade" "pyexasol")[-1] }
        }
    } catch { $code = 1 }
    return $code
}

# Where the reason an install died is left for the NEXT process to find. Twin of
# exakit_failure_note_file in common.sh, including the file name, so the two
# platforms describe the same install the same way.
$script:FailureNotePath = if ($env:EXAKIT_FAILURE_NOTE) { $env:EXAKIT_FAILURE_NOTE } else { Join-Path $script:ExakitHome ".last-failure" }
# Fail() writes that note only while the INSTALLER runs (setup-windows.ps1
# turns this on) or from a soft step. An ordinary command's Fail() - `exakit
# start` on a half-built kit, a typo - used to overwrite the reason the install
# stopped, so status --json reported the wrong last_failure.
$script:ExakitRecordFailureNotes = $false
# One setup run at a time, and a crashed one must never read as "installing"
# forever: the lock names the installer's pid. Twin of .install.lock in common.sh.
$script:InstallLockPath = if ($env:EXAKIT_INSTALL_LOCK) { $env:EXAKIT_INSTALL_LOCK } else { Join-Path $script:ExakitHome ".install.lock" }

# A home the kit cannot use, said out loud. Not a matter of taste: the install
# cannot complete on a network or redirected home, and the one thing that fixes
# it is telling the kit where to live instead. Recorded here and printed by
# Show-ExakitHomeNotice, because Warn2 is not defined yet at this point in the
# file and the very first thing an install does is start its log.
$script:ExakitHomeNotice = ""
if (-not $env:EXAKIT_HOME -and -not (Test-ExakitLocalPath $script:ExakitHome)) {
    $script:ExakitHomeNotice = "Your Windows home ($script:ExakitHomeBase) is not on a local drive. A network or redirected home cannot be bind-mounted, so the database cannot be deployed there. Set EXAKIT_HOME to a folder on a local drive (for example C:\exasol-starter-kit) and run the installer again."
}
# The Python half (marketplace, MCP, personas) finds the kit through
# EXAKIT_HOME / EXAKIT_BIN_DIR, else Path.home(), which is USERPROFILE on
# Windows. A kit this module found under $HOME instead (Get-ExakitHomeBase) was
# a different kit to Python (WIN-06): the resolved paths go with every child.
if (-not $env:EXAKIT_HOME) { $env:EXAKIT_HOME = $script:ExakitHome }
if (-not $env:EXAKIT_BIN_DIR) { $env:EXAKIT_BIN_DIR = $script:BinDir }
$script:ManagedPythonVersion = if ($env:EXAKIT_MANAGED_PYTHON_VERSION) { $env:EXAKIT_MANAGED_PYTHON_VERSION } else { "3.12" }
$script:McpReadonlyUser    = if ($env:EXAKIT_MCP_READONLY_USER) { $env:EXAKIT_MCP_READONLY_USER } else { "mcp_readonly" }
$script:McpReadonlySchemas = if ($env:EXAKIT_MCP_READONLY_SCHEMAS) { $env:EXAKIT_MCP_READONLY_SCHEMAS } else { "STARTER_KIT" }

# ---------------------------------------------------------------------------
# Component version policy
# ---------------------------------------------------------------------------
# manifest (default) - take the version set the maintainers tested together,
#                      from versions.json (see below).
# latest             - resolve each Component independently from its upstream
#                      (GitHub releases, PyPI).
# anything else      - install the *Fallback versions below, no network at all.
$script:VersionPolicy = if ($env:EXAKIT_VERSION_POLICY) { $env:EXAKIT_VERSION_POLICY } else { "manifest" }
$script:ExapumpVersionFallback = if ($env:EXAKIT_EXAPUMP_VERSION_FALLBACK) { $env:EXAKIT_EXAPUMP_VERSION_FALLBACK } else { "0.14.2" }
# The oldest exapump the kit will run (components.exapump.min_version): older
# ones count a `?` inside a string or a comment as a placeholder, and the
# preprocessor framework's release.sql has both. Twin of
# EXAKIT_EXAPUMP_MIN_VERSION_FALLBACK in common.sh.
$script:ExapumpMinVersionFallback = if ($env:EXAKIT_EXAPUMP_MIN_VERSION_FALLBACK) { $env:EXAKIT_EXAPUMP_MIN_VERSION_FALLBACK } else { "0.9.2" }
$script:McpVersionFallback = if ($env:EXAKIT_MCP_VERSION_FALLBACK) { $env:EXAKIT_MCP_VERSION_FALLBACK } else { "2.4.0" }
# uv is the Python tool runner: uvx runs the bridge Claude Desktop reaches the
# MCP server through (`uvx mcp-proxy`), and uv runs the kit's managed Python
# wherever the system one is too old. Pinned and
# digest-verified like every other binary the kit installs - see Install-ExakitUv.
# The MIN version is the oldest uv the kit will RUN at all: below it uv's
# bundled CA store trusts an emSign root whose intermediate CA keys are
# compromised (GHSA-hq85-5cpj-mr62). Twins of EXAKIT_UV_*_FALLBACK in common.sh.
$script:UvVersionFallback = if ($env:EXAKIT_UV_VERSION_FALLBACK) { $env:EXAKIT_UV_VERSION_FALLBACK } else { "0.13.12" }
$script:UvMinVersionFallback = if ($env:EXAKIT_UV_MIN_VERSION_FALLBACK) { $env:EXAKIT_UV_MIN_VERSION_FALLBACK } else { "0.13.4" }
$script:UvRepo = "astral-sh/uv"
$script:UvVetted = $null
$script:UvKitInstalled = $false
$script:ExapumpVersion  = if ($env:EXAKIT_EXAPUMP_VERSION) { $env:EXAKIT_EXAPUMP_VERSION } else { "" }
$script:ExapumpRepo     = "exasol-labs/exapump"
$script:McpPackage      = if ($env:EXAKIT_MCP_PACKAGE) { $env:EXAKIT_MCP_PACKAGE } else { "exasol-mcp-server" }
$script:McpVersion      = if ($env:EXAKIT_MCP_VERSION) { $env:EXAKIT_MCP_VERSION } else { "" }
$script:PyexasolPackage = if ($env:EXAKIT_PYEXASOL_PACKAGE) { $env:EXAKIT_PYEXASOL_PACKAGE } else { "pyexasol" }
$script:PyexasolVersionFallback = if ($env:EXAKIT_PYEXASOL_VERSION_FALLBACK) { $env:EXAKIT_PYEXASOL_VERSION_FALLBACK } else { "4.1.0" }
$script:PyexasolVersion = if ($env:EXAKIT_PYEXASOL_VERSION) { $env:EXAKIT_PYEXASOL_VERSION } else { "" }
# Marketplace add-ons (dash-server, ...) carry their own version constants in
# their module files - they are not part of the install flow, so nothing here
# needs to know them.
$script:DbPort          = if ($env:EXAKIT_DB_PORT) { $env:EXAKIT_DB_PORT } else { "8563" }

# The versions manifest (versions.json at the root of the kit repository on
# main) is the maintainer-edited record of the version set that was tested
# together. It is fetched over plain HTTPS from GitHub's raw endpoint - the same
# trust domain that already serves install.ps1 - and cached under the kit home.
# Nothing is collected on our side: the request carries a User-Agent header and
# no query string, and no third party is involved.
if ($env:EXAKIT_KIT_REPO) { $script:KitRepo = $env:EXAKIT_KIT_REPO }
elseif ($env:EXAKIT_REPO) { $script:KitRepo = $env:EXAKIT_REPO }
else {
    # AN INSTALLED KIT FOLLOWS ITS OWN SOURCE. Twin of the manifest resolution
    # in common.sh: the default repository is right for a fresh irm|iex and
    # silently wrong for every kit installed from a fork - versions pins, the
    # kit self-update and the skills refresh would all talk to the default
    # while the release assets follow the manifest, a split brain no fork
    # install can verify. The environment still outranks the manifest, and a
    # source that does not look like owner/name is refused, not repaired -
    # this value is interpolated into download URLs.
    $script:KitRepo = "exasol-labs/exasol-personal-local-starterkit"
    $manifestPath = Join-Path $script:ExakitHome "manifest.json"
    if (Test-Path $manifestPath) {
        try {
            $manifestDoc = Get-Content -Raw -Path $manifestPath -Encoding UTF8 | ConvertFrom-Json
            $kitSource = ""
            if ($manifestDoc.kit -and $manifestDoc.kit.source) { $kitSource = [string]$manifestDoc.kit.source }
            $kitSourceRepo = ($kitSource -split "@", 2)[0]
            if ($kitSourceRepo -match '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\z') {
                $script:KitRepo = $kitSourceRepo
            }
        } catch { }
    }
}
$script:VersionsUrl = if ($env:EXAKIT_VERSIONS_URL) { $env:EXAKIT_VERSIONS_URL } else { "https://raw.githubusercontent.com/$($script:KitRepo)/main/versions.json" }
# The public install entry point for Windows. Twin of EXAKIT_INSTALL_URL in
# common.sh, pointing at the PowerShell installer rather than the shell one.
$script:InstallUrl = if ($env:EXAKIT_INSTALL_URL) { $env:EXAKIT_INSTALL_URL } else { "https://www.exasol.com/install/starter-kit.ps1" }

# Get-ExakitInstallCommand - the install one-liner for THIS platform. Twin of
# exakit_install_command in common.sh. Windows runs irm | iex; it does not have
# curl piped into sh, which is what this line used to print.
function Get-ExakitInstallCommand {
    return "irm $($script:InstallUrl) | iex"
}
$script:VersionsTtl = 86400
# How long a FAILED versions fetch is remembered, so a network that cannot reach
# the manifest is asked once rather than once per command. Deliberately far
# shorter than the TTL: a machine that comes back online should pick the
# manifest up within minutes, not tomorrow.
$script:VersionsRetryCooldown = if ($env:EXAKIT_VERSIONS_RETRY_COOLDOWN) { [int]$env:EXAKIT_VERSIONS_RETRY_COOLDOWN } else { 900 }
if ($env:EXAKIT_VERSIONS_TTL -match '^[0-9]+$') { $script:VersionsTtl = [int]$env:EXAKIT_VERSIONS_TTL }
$script:VersionsCachePath = if ($env:EXAKIT_VERSIONS_CACHE) { $env:EXAKIT_VERSIONS_CACHE } else { Join-Path $script:CacheDir "versions.json" }
# Schema this kit understands. A document announcing a higher number is treated
# as unavailable (the resolution chain falls back) rather than guessed at.
$script:VersionsSchema = 1
$script:VersionsDocPath = ""
$script:VersionsSource = ""
$script:VersionsSchemaAhead = $false
# Which tier of the chain actually answered, recorded as desired.versions_source
# so a support question ("where did this version come from?") has an answer.
$script:VersionsSourceUsed = ""

# Protect-ExakitDirectory - the Windows counterpart of `chmod 700` on the
# credentials directory.
#
# The bash half has always run `chmod 700 "$EXAKIT_CREDS_DIR"`. The Windows half
# protected the credential FILES (Protect-ExakitFile) and left the directory
# holding them with whatever it inherited from the profile tree, which on a
# corporate image routinely grants BUILTIN\Users read. Inheritance is broken
# rather than merely overridden, matching the file rule, so a directory created
# under a permissive parent does not stay permissive.
#
# Defined HERE, above the New-Item below, on purpose: PowerShell executes a
# script top to bottom, so a function defined further down this file does not
# exist yet at that line.
function Protect-ExakitDirectory {
    param([Parameter(Mandatory)][string]$Path)
    # ACL APIs are Windows-only; the guard keeps this from throwing under
    # cross-platform PowerShell 7 during development on macOS/Linux.
    if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) { return }
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().User,
        "FullControl", "ContainerInherit, ObjectInherit", "None", "Allow")
    $acl.AddAccessRule($rule)
    Set-ExakitAcl -Path $Path -Acl $acl
}

# Set-ExakitAcl - write ONLY the DACL of $Acl onto $Path.
#
# NOT Set-Acl. Set-Acl with a freshly built security object succeeds the first
# time, but on a path whose DACL is already protected it also tries to write
# the SACL (audit rules), which needs SeSecurityPrivilege - an ordinary user
# gets "The process does not possess the 'SeSecurityPrivilege' privilege".
# Reproduced on Windows PowerShell 5.1 and PowerShell 7. The kit locks the same
# file twice on purpose (the temp file before the secret goes in, then the
# destination name), so every second lock failed. SetAccessControl persists
# only the sections that changed - the access rules - and is safe to repeat.
# .NET Framework has it on FileInfo/DirectoryInfo; .NET Core moved it to
# FileSystemAclExtensions.
function Set-ExakitAcl {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Acl)
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSObject.Methods['SetAccessControl']) {
        $item.SetAccessControl($Acl)
    } else {
        [System.IO.FileSystemAclExtensions]::SetAccessControl($item, $Acl)
    }
}

# A state query writes nothing either (audit AGT-14): status --json made an
# empty credentials/ folder on a kit that had none, which the shell twin never
# does. Whatever writes later makes its own folder (Set-ExakitCredential,
# Initialize-ExakitLogging).
# credentials/ is not made here either: a marketplace browse or a persona refusal left an empty one on
# Windows where bash left none; Set-ExakitCredential makes it the moment a credential is written.
if (-not $script:ExakitReadOnlyHelp -and -not $script:ExakitReadOnlyQuery) {
    New-Item -ItemType Directory -Force -Path $script:ExakitHome, $script:LogDir, $script:BinDir | Out-Null
}
# Best-effort: a home on a network share can refuse Set-Acl outright, and that
# is not a reason to stop the CLI from running. The files keep their own ACL.
if (Test-Path -LiteralPath $script:CredsDir) { try { Protect-ExakitDirectory $script:CredsDir } catch { } }

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
# One log file per process by default (mirrors bash's exakit_init_logging);
# callers that want a distinct log (load-data, exakit CLI) set $script:LogFile
# themselves before calling Initialize-ExakitLogging.
# Show-ExakitHomeNotice - say once, at the start of a logged command, that this
# machine's home cannot host the kit. Once per process: the fact does not change
# while the process runs, and repeating it under every step would bury it.
function Show-ExakitHomeNotice {
    if (-not $script:ExakitHomeNotice) { return }
    $notice = $script:ExakitHomeNotice
    $script:ExakitHomeNotice = ""
    # STDERR WHEN A MACHINE IS ASKING. AGENTS.md promises that a --json answer
    # is "one object on stdout and nothing else there", and this notice fires
    # on exactly the machines the kit cares most about - a domain profile with
    # a redirected home - so on those it could land ahead of the object and
    # make it unparseable. It is a warning, and a warning belongs on stderr,
    # where a person still sees it and no parser has to step over it.
    if ($script:ExakitRefusalJson) {
        [Console]::Error.WriteLine("  ! " + $notice)
        return
    }
    Warn2 $notice
}

function Initialize-ExakitLogging {
    # Before the log file is created, because creating it is the first thing a
    # non-local home makes fail.
    Show-ExakitHomeNotice
    if (-not $script:LogFile) {
        $script:LogFile = Join-Path $script:LogDir ("install-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
    }
    New-Item -ItemType File -Force -Path $script:LogFile | Out-Null
    try { Protect-ExakitFile $script:LogFile } catch { }
}

function Write-ExakitLog([string]$Level, [string]$Msg) {
    if (-not $script:LogFile) { return }
    try {
        "{0} {1,-5} {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Msg | Add-Content -Path $script:LogFile -ErrorAction Stop
    } catch {
        # The log directory can disappear mid-run - uninstall removes the kit
        # home (which contains logs/) while later status lines are still being
        # logged. Stop logging rather than surfacing a spurious "Unexpected
        # error" after the work has already succeeded.
        $script:LogFile = $null
    }
}
# Glyphs/colours come from the shared palette (ui.ps1) when a fancy terminal
# is available; otherwise fall back to Write-Host -ForegroundColor so basic
# colour still works even if ANSI/VT could not be enabled.
# One gutter under a step header: actions/results indent to the same column, so
# a step's children read as one group (mirrors ui.sh's info/ok/warn/error).
# ExakitQuietDetail - a caller is narrating a whole job on ONE line (an add-on
# install), so the steps underneath report to the LOGFILE instead of the screen.
# Gated here rather than at every call site: the chatter comes from a dozen
# places in four modules, and a gate per line is a gate somebody forgets. Warn2
# and Write-ExakitError are deliberately NOT gated - a job that says nothing
# while it works must still say something when it goes wrong.
# Twin of EXAKIT_QUIET_DETAIL in common.sh.
$script:ExakitQuietDetail = $false

# $script:ExakitItemHeld - set by Start-ExakitStepItem for the length of ONE
# item of a grouped step (exapump, the database features under "Setup
# Utilities"). The item's Info/Ok lines, the ones OkStep/InfoStep keep included,
# are held there instead of shown: the item says itself in its own two lines when
# it ends, and replays these only if it failed. The log gets every line as
# before; Warn2/Fail still print at once. Twin of EXAKIT_ITEM_LOG in common.sh.
$script:ExakitItemHeld = $null

function Info([string]$Msg) {
    if ($null -ne $script:ExakitItemHeld) {
        [void]$script:ExakitItemHeld.Add("INFO $Msg")
    } elseif (-not $script:ExakitQuietDetail) {
        if ($script:UiFancy) { Write-Host ("    {0}{1}{2} {3}" -f $script:UiDim, $script:UiBullet, $script:UiReset, $Msg) }
        else { Write-Host ("    {0} {1}" -f $script:UiBullet, $Msg) }
    }
    Write-ExakitLog "INFO" $Msg
}
function Ok([string]$Msg) {
    if ($null -ne $script:ExakitItemHeld) {
        [void]$script:ExakitItemHeld.Add("OK $Msg")
    } elseif (-not $script:ExakitQuietDetail) {
        if ($script:UiFancy) { Write-Host ("      {0}{1}{2} {3}" -f $script:UiOk, $script:UiTick, $script:UiReset, $Msg) }
        else { Write-Host ("      {0} {1}" -f $script:UiTick, $Msg) -ForegroundColor Green }
    }
    Write-ExakitLog "OK" $Msg
}
# OkStep / InfoStep - the lines a one-line step keeps.
#
# A step that narrates itself on one line sets ExakitQuietDetail, which gates
# every Info/Ok underneath it to the logfile. That is the right default: the
# spinner is already saying what is happening. But each step still has one or
# two facts worth leaving on screen - the profile name someone will type again,
# the path to a Python that is now on disk - and they are printed from inside
# the same functions being quieted. These two say it anyway.
#
# The flag is saved and restored rather than cleared, so a step nested inside
# another quiet caller does not tear a hole in ITS one-line narration either.
# Twins of ok_step/info_step in common.sh.
function OkStep([string]$Msg) {
    $prev = $script:ExakitQuietDetail
    $script:ExakitQuietDetail = $false
    # The step these survive is usually a SPINNER, which owns its line -- so the
    # line has to be given back before printing or the outcome lands inside it.
    Suspend-ExakitSpinner
    Ok $Msg
    Resume-ExakitSpinner
    $script:ExakitQuietDetail = $prev
}
function InfoStep([string]$Msg) {
    $prev = $script:ExakitQuietDetail
    $script:ExakitQuietDetail = $false
    Suspend-ExakitSpinner
    Info $Msg
    Resume-ExakitSpinner
    $script:ExakitQuietDetail = $prev
}

# A GROUPED STEP: one heading, several items under it, each drawn as a spinner
# while it works and then as two lines - a tick with the item and its time, and
# one dim line of what was done. Display only: every step underneath runs,
# records and resumes exactly as it does on its own. Start-ExakitStepGroup
# prints the heading and makes Begin-ExakitStep draw no heading of its own (an
# item it skips is one line at the item column); Start-ExakitStepItem /
# Complete-ExakitStepItem bracket one item. Twins of exakit_step_group_begin,
# exakit_item_begin and exakit_item_end in common.sh.
$script:ExakitStepGroup = $false
$script:ExakitItemTitle = ""
$script:ExakitItemT0 = $null
$script:ExakitItemTotal = 0
$script:ExakitItemDone = 0
# Start-ExakitStepGroup <heading> [-Items n] - with a count, the items are drawn
# as ONE bar (Start-ExakitStepBar) and each leaves only its tick, name and time.
function Start-ExakitStepGroup([string]$Title, [int]$Items = 0) {
    Write-ExakitStepHeading $Title
    $script:ExakitStepGroup = $true
    $script:ExakitItemTotal = $Items
    $script:ExakitItemDone = 0
}
function Stop-ExakitStepGroup { $script:ExakitStepGroup = $false; $script:ExakitItemTotal = 0; $script:ExakitItemDone = 0 }

# Write-ExakitItemLine <mark> <title> [time] [detail] [width] - an item's two
# lines. The title is padded to <width> (38 unless given) so the times line up;
# the detail is dim, one level further in.
function Write-ExakitItemLine([string]$Mark, [string]$Title, [string]$Time = "", [string]$Detail = "", [int]$Width = 0) {
    if ($Width -le 0) { $Width = 38 }
    if ($Time) { Write-Host ("    {0} {1} {2}({3}){4}" -f $Mark, $Title.PadRight($Width), $script:UiDim, $Time, $script:UiReset) }
    else { Write-Host ("    {0} {1}" -f $Mark, $Title) }
    if ($Detail) { Write-Host ("        {0}{1}{2}" -f $script:UiDim, $Detail, $script:UiReset) }
}
function Start-ExakitStepItem([string]$Title) {
    $script:ExakitItemTitle = $Title
    $script:ExakitItemT0 = Get-Date
    $script:ExakitItemHeld = New-Object System.Collections.ArrayList
    $script:UiSpinIndent = "    "
    if ($script:ExakitItemTotal -gt 0) {
        $script:UiSpinPrefix = ""
        if (Get-Command Start-ExakitStepBar -ErrorAction SilentlyContinue) { Start-ExakitStepBar $script:ExakitItemDone $script:ExakitItemTotal $Title }
    } else {
        $script:UiSpinPrefix = $Title
    }
}
# Test-ExakitItemHeld <pattern> - did the item's held lines say this (a regex)?
function Test-ExakitItemHeld([string]$Pattern) {
    if ($null -eq $script:ExakitItemHeld) { return $false }
    foreach ($h in $script:ExakitItemHeld) { if ("$h" -match $Pattern) { return $true } }
    return $false
}
# Complete-ExakitStepItem -Ok <bool> [-Title] [-Detail] - end the item. Done:
# the tick, the title, the time and the detail. Not done: a cross, then every
# line the item held, so the facts it did establish are on screen under the
# error it already printed.
function Complete-ExakitStepItem {
    param([bool]$Ok, [string]$Title = "", [string]$Detail = "")
    if (-not $Title) { $Title = $script:ExakitItemTitle }
    $el = 0
    if ($null -ne $script:ExakitItemT0) { $el = [int]((Get-Date) - $script:ExakitItemT0).TotalSeconds }
    $held = $script:ExakitItemHeld
    $script:ExakitItemHeld = $null
    if (Get-Command Stop-ExakitStepBar -ErrorAction SilentlyContinue) { Stop-ExakitStepBar }
    $script:UiSpinIndent = "  "
    $script:UiSpinPrefix = ""
    # Drawn as a bar: the item leaves its name and time only (no versions, no
    # detail line) - the bar already said what it was doing while it did it -
    # with the time in the bar's time column, when a bar was drawn.
    $width = 0
    if ($script:ExakitItemTotal -gt 0) {
        $script:ExakitItemDone++
        $Title = $script:ExakitItemTitle
        $Detail = ""
        if (Get-Command Get-ExakitStepBarTickWidth -ErrorAction SilentlyContinue) { $width = Get-ExakitStepBarTickWidth }
    }
    if ($Ok) {
        Write-ExakitItemLine ($script:UiOk + $script:UiTick + $script:UiReset) $Title "${el}s" $Detail $width
    } else {
        Write-ExakitItemLine ($script:UiErr + $script:UiCross + $script:UiReset) $Title "${el}s" "" $width
        if ($null -ne $held) {
            foreach ($h in $held) {
                if ("$h".StartsWith("OK ")) { Write-Host ("        {0}{1}{2} {3}" -f $script:UiOk, $script:UiTick, $script:UiReset, "$h".Substring(3)) }
                elseif ("$h".StartsWith("INFO ")) { Write-Host ("        {0}{1}{2} {3}" -f $script:UiDim, $script:UiBullet, $script:UiReset, "$h".Substring(5)) }
            }
        }
    }
}
# Write-ExakitHeading <text> - a green arrow at the STEP indent (two spaces).
#
# Not an action and not an outcome, so neither the dim bullet nor the tick fits:
# this marks a heading the reader is meant to stop at - the add-on offer after
# the closing rule, the support line at the very end. The bullet made both read
# as one more thing the installer was doing. The glyph is the step header's, in
# the tick's green, and degrades to ">" in plain mode like every other arrow.
#
# Two spaces, the same column as Begin-ExakitStep's own arrow, because that is
# what it IS: a top-level heading with its own children under it. At four it sat
# in the action gutter, level with the rows it introduces, and the two read as
# siblings when one contains the other.
# Never gated by ExakitQuietDetail: nothing that uses it runs inside a one-line
# step. Twin of heading in common.sh.
function Write-ExakitHeading([string]$Msg) {
    if ($script:UiFancy) {
        Write-Host ("  {0}{1}{2} {3}{4}{5}" -f $script:UiOk, $script:UiArrow, $script:UiReset, $script:UiBold, $Msg, $script:UiReset)
    } else {
        Write-Host ("  {0} {1}" -f $script:UiArrow, $Msg)
    }
    Write-ExakitLog "INFO" $Msg
}
function Warn2([string]$Msg) {
    # A LIVE ADD-ON TABLE OWNS THE SCREEN. It redraws its own frame, so anything
    # printed underneath is written INTO it - and the whole point of a warning is
    # that it can be read. Observed for real: a json-tables download failure
    # arrived as "...eleases/download/..." spliced through the table's rows and
    # "ownloaded or verified (see log)" hanging off the Skip line, with the reason
    # effectively unreadable.
    #
    # Write-ExakitAddonNote already defers for this, but every add-on module calls
    # Warn2 directly - 29 sites across three modules - so deferring HERE fixes all
    # of them, and any future one, instead of asking each to remember.
    # THE FALLBACK BAR COUNTS TOO. Where the table cannot be drawn the add-on
    # narration falls back to a one-line progress bar, and that bar owns its
    # line exactly the way the table owns its frame: a warning printed beside
    # one still being redrawn runs off the right edge, wraps, and pushes the
    # bar down - which is how one add-on's single bar came out as three broken
    # rows with half-sentences bleeding between them. Test-ExakitAddonNarrationLive
    # is true for either.
    if (Test-ExakitAddonNarrationLive) {
        $script:ExakitAddonNotes += @{ Kind = "warn"; Text = $Msg }
        Write-ExakitLog "WARN" $Msg
        return
    }
    # A running spinner owns its line: printed beside it, the warning was glued
    # onto "Removing the database (12s)" and wrapped. Give the line back first,
    # the way OkStep does, and take it again after. Only when a spinner runs:
    # some callers load this file without ui.ps1.
    $spinHeld = ($null -ne $script:UiSpinFlag) -and (Get-Command Suspend-ExakitSpinner -ErrorAction SilentlyContinue)
    if ($spinHeld) { Suspend-ExakitSpinner }
    if ($script:UiBarActive) { try { [Console]::Write("`r$($script:UiEsc)[J") } catch { } }
    if ($script:UiFancy) { Write-Host ("      {0}!{1} {2}" -f $script:UiWarn, $script:UiReset, $Msg) }
    else { Write-Host "      ! $Msg" -ForegroundColor Yellow }
    if ($spinHeld) { Resume-ExakitSpinner }
    Write-ExakitLog "WARN" $Msg
}

# Write-ExakitError <text> - a red error line that PRINTS AND RETURNS.
#
# Twin of error() in common.sh, and the gap that let calls to a function nobody
# had written ship: this side had Fail() (which throws and ends the command) and
# Warn2() (yellow, "this is not fatal") and nothing between them. A step that
# wants to say "this failed, and here is what the engine said" before printing
# its own remedy and deciding what to do had no way to say it - Fail() is not a
# substitute, because it never comes back.
#
# Never gated by ExakitQuietDetail, for exactly the reason Warn2 is not: a job
# that says nothing while it works must still say something when it goes wrong.
# The note on ExakitQuietDetail above has always claimed that of this function;
# now there is a function for it to be true of.
#
# The spinner's line is handed back before printing. A spinner owns its line and
# rewrites it every 90ms, so a message printed underneath one lands inside a
# frame that is still being repainted and the next redraw takes it away again -
# the same reason OkStep pauses it. Six-space indent and the shared palette, so
# an error sits in the same gutter as the ok and the warning it replaces.
function Write-ExakitError([string]$Msg) {
    # Same reason as Warn2 above: ungated by the quiet flag, so it is one of the
    # two printers that can land inside a live add-on table.
    if (Test-ExakitAddonNarrationLive) {
        $script:ExakitAddonNotes += @{ Kind = "warn"; Text = $Msg }
        Write-ExakitLog "ERROR" $Msg
        return
    }
    Suspend-ExakitSpinner
    if ($script:UiBarActive) { try { [Console]::Write("`r$($script:UiEsc)[J") } catch { } }
    if ($script:UiFancy) {
        Write-Host ("      {0}{1}{2} {3}" -f $script:UiErr, $script:UiCross, $script:UiReset, $Msg)
    } else {
        Write-Host ("      {0} {1}" -f $script:UiCross, $Msg) -ForegroundColor Red
    }
    Resume-ExakitSpinner
    Write-ExakitLog "ERROR" $Msg
}

# Show-ExakitDbErrorRemedy <text> - the error-translation layer for the database
# faults every agent and every new user hits first. The engine's own messages are
# precise but remedy-free ("Connection refused", "syntax error, unexpected
# FETCH_", "object X not found"); each match here appends the one line that names
# the fix. Callers pass whatever output they captured; unknown text is silent.
#
# This side had NO translator at all until now - the Windows path got the raw
# engine text and nothing else, so "every error message names its remedy" was a
# macOS-only promise.
# twin: exakit_explain_db_error in setup/lib/common.sh. Keep the cases and the
# wording in step.
# Get-ExakitDbErrorRemedy <text> - the remedy lines for a raw database error, as
# data (one string each), nothing when none applies. Twin of
# exakit_db_error_remedy: `exakit sql` prints these FIRST and on the same stream
# as the error.
# Twin of exakit_db_error_remedy. $Statement is optional and exists for the one
# fault the engine text does not name: `SELECT TOP n` fails as "unexpected
# UNSIGNED_INTEGER_" (TOP parses as an alias), so only the statement can tell
# it from any other syntax error.
# Get-ExakitDbErrorRemedyCommand - the RUNNABLE half of the remedy: one
# command verbatim, or "". sql --json puts THIS at the remedy key (the
# contract: run it verbatim, or null) and the sentence from
# Get-ExakitDbErrorRemedy at remedy_hint. Twin of exakit_db_error_remedy_cmd.
function Get-ExakitDbErrorRemedyCommand {
    param([string]$Text)
    if (-not $Text) { return "" }
    if ($Text -match 'onnection refused' -or $Text -match 'Errno 61' -or
        $Text -match 'Errno 111' -or $Text -match '(?i)could not connect' -or
        $Text -match '(?i)failed to connect to' -or $Text -match '(?i)actively refused' -or
        $Text -match 'os error 10061') { return "exakit start" }
    if ($Text -match '(?i)tls handshake' -or $Text -match 'TLS error') { return "exakit status" }
    return ""
}

function Get-ExakitDbErrorRemedy {
    param([string]$Text, [string]$Statement = "")
    $lines = @()
    if (-not $Text) { return $lines }
    # Windows spells a refused socket differently: exapump says "Failed to
    # connect to 127.0.0.1:8563" and the OS text is "No connection could be made
    # because the target machine actively refused it (os error 10061)". None of
    # those contain "connection refused", so the one remedy every agent needs
    # first came back as null here.
    if ($Text -match 'onnection refused' -or $Text -match 'Errno 61' -or
        $Text -match 'Errno 111' -or $Text -match '(?i)could not connect' -or
        $Text -match '(?i)failed to connect to' -or $Text -match '(?i)actively refused' -or
        $Text -match 'os error 10061') {
        $lines += "That is the database not answering - it is stopped or unreachable. Start it with: exakit start (then check: exakit status)"
    } elseif ($Text -match '(?i)tls handshake' -or $Text -match 'TLS error') {
        # The port answered but not with Exasol's TLS: something else listens
        # there. `exakit status` reports that as a conflict and names the process.
        $lines += "Something answered on the database port, but it is not Exasol (the TLS handshake failed). Check with: exakit status - a conflict names the process holding the port; stop it, then: exakit start"
    }
    $limit = ($Text -match 'unexpected FETCH_' -or $Text -match 'unexpected TOP_' -or $Text -match 'FETCH FIRST')
    if (-not $limit -and $Text -match 'syntax error' -and $Statement) {
        $flat = " " + (($Statement -replace '[\r\n\t]', ' ').ToUpperInvariant())
        if ($flat -match ' TOP ' -or $flat -match '\(TOP ') { $limit = $true }
    }
    if ($limit) {
        $lines += "Exasol pages result sets with LIMIT <n> (optionally OFFSET) - not FETCH FIRST or TOP. Rewrite the query with LIMIT."
    }
    if ($Text -match 'not found' -and
        ($Text -match '(?i)object' -or $Text -match '(?i)table' -or $Text -match '(?i)column' -or
         $Text -match '(?i)schema' -or $Text -match '(?i)view')) {
        $lines += "A named object does not exist as written. Check the spelling and the schema qualifier - describe it first (MCP: describe_exasol_table_or_view; SQL: DESCRIBE <schema>.<table>)."
        # A table loaded from a file keeps the file's column names as written,
        # quoted - "visits", not VISITS - while an unquoted name is upper-cased.
        if ($Statement -and $Statement.ToUpperInvariant() -match 'STARTER_KIT') {
            $lines += 'If the table was loaded from a file, its columns keep the file''s exact spelling and case and must be quoted: SELECT "visits" ..., not VISITS. DESCRIBE the table to see them.'
        }
    }
    # A virtual schema whose source is disconnected: its CONNECTION is gone,
    # and each adapter says so in its own words. The fix is the reconnect the
    # source's record names, never a write path: Databricks answers it with
    # SQL state 42500. Twin of the same case in common.sh.
    $src = ""
    if ($Text -cmatch 'connection EXAKIT_SRC_[A-Z0-9_]+ does not exist' -or $Text -cmatch "resolve Exasol CONNECTION 'EXAKIT_SRC_") {
        $found = [regex]::Match($Text, "(?i)connection '?EXAKIT_SRC_([A-Z0-9_]+)")
        if ($found.Success) { $src = $found.Groups[1].Value.ToLowerInvariant() }
    }
    if ($src) {
        $conn = ""
        $record = Join-Path (Join-Path (Join-Path $script:ExakitHome "sources") $src) "config.json"
        try {
            if (Test-Path -LiteralPath $record) { $conn = "" + (Get-Content -Raw -LiteralPath $record | ConvertFrom-Json).connector }
        } catch { $conn = "" }
        if (-not $conn) { $conn = "<connector>" }
        $lines += "VS_$($src.ToUpperInvariant()) is disconnected, so its tables cannot be read. Reconnect it with its credential: exakit connect $conn --name $src --password-file <file>"
        return $lines
    }
    # A write refused for lack of privilege is the read-only guardrail doing its
    # job, and the tempting next move - re-run it through `exapump -p
    # starter-kit`, which connects as admin - is the one thing that breaks the
    # trust model. Say so where the error appears, not only in the docs.
    # SQL state 42500 alone is any refused access, a read included: it names a
    # refused write only for a statement that writes (or when none is known).
    $write = ($Text -match '(?i)insufficient privileges')
    if (-not $write -and $Text -match '42500') {
        $head = (($Statement -replace '[\r\n\t]', ' ').ToUpperInvariant()) -replace '^[\s(]+', ''
        if (-not $head -or $head -match '^(INSERT|UPDATE|DELETE|MERGE|CREATE|DROP|ALTER|TRUNCATE|GRANT|REVOKE|RENAME|COMMENT|IMPORT|EXPORT)') { $write = $true }
    }
    if ($write) {
        # Written for BOTH readers - the person at the terminal and an agent
        # driving the CLI. Twin of the same rewrite in common.sh.
        $lines += "That write was refused by the DATABASE: the connection that ran it is read-only by design - the guardrail working as intended."
        $lines += "To run a write deliberately, use the admin path: exakit sql --write '<statement>'. Never route it through 'exapump -p starter-kit' by reflex - that profile is the ADMIN user and is not sandboxed."
    }
    return $lines
}

# The same remedies as warnings, for the lifecycle paths that print their own
# output first. Twin of exakit_explain_db_error.
function Show-ExakitDbErrorRemedy {
    param([string]$Text)
    foreach ($line in @(Get-ExakitDbErrorRemedy $Text)) { Warn2 $line }
}
# Menu rendering (mirrors ui.sh's ui_menu_option/ui_menu_hint): options nest
# under the "Choose ..." action line with the number in the accent colour; the
# how-to-answer hint is a dim afterthought.
function Write-ExakitMenuOption([int]$Number, [string]$Label) {
    if ($script:UiFancy) { Write-Host ("      {0}{1}.{2} {3}" -f $script:UiAccent, $Number, $script:UiReset, $Label) }
    else { Write-Host ("      {0}. {1}" -f $Number, $Label) }
}
function Write-ExakitMenuHint([string]$Text) {
    if ($script:UiFancy) { Write-Host ("      {0}{1}{2}" -f $script:UiDim, $Text, $script:UiReset) }
    else { Write-Host ("      {0}" -f $Text) }
}
# Read-ExakitCheckboxMenu (mirrors ui.sh's ui_checkbox_menu): multi-select
# rendered as checkboxes with a movable cursor - Up/Down (or j/k) move, Space
# toggles the highlighted option, Enter confirms and moves to the next step
# ("a" selects all). At least one option must stay selected (Enter on an
# empty selection re-asks). In fancy mode the block redraws in place so
# toggling feels live. Non-interactive runs keep the defaults and say so.
# Returns the selected 1-based indices, ascending.
function Read-ExakitCheckboxMenu {
    param(
        [string]$Title, [string[]]$Options, [int[]]$Defaults = @(), [int]$ExclusiveIndex = 0,
        [int]$GroupParent = 0, [int]$GroupFirst = 0, [int]$GroupLast = 0,
        [string]$GroupMode = "any",
        [string[]]$Groups = @()
    )
    # $ExclusiveIndex (1-based, 0 = none): an option that cannot be combined
    # with the others - think "Skip". Selecting it clears every other
    # choice; selecting any other choice clears it. Enter with the cursor ON
    # it answers it alone, whatever else is ticked.
    # $GroupParent/$GroupFirst/$GroupLast (optional): row $GroupParent is a
    # group checkbox whose children are rows $GroupFirst..$GroupLast (header
    # and disabled rows in that range are skipped). Toggling the parent ON
    # selects every child; OFF clears them all. Toggling a child re-derives the
    # parent per $GroupMode: "any" (default) leaves it checked while ANY child
    # is checked (a group header), "all" only while EVERY child is checked - a
    # MASTER toggle - and "master" is "all" downward only: the children may
    # RELEASE the parent but never claim it, for a parent that is a SCOPE rather
    # than an aggregate. "claim" is the other way round: a child going ON ticks
    # the parent and one going OFF leaves it, for a parent its children need
    # but that stands on its own (an add-on and its child rows).
    # $Groups (optional): further "parent:first:last[:mode]" specs, applied IN
    # ORDER and BEFORE the single group above. That is what nests them - an
    # inner group has to settle its own parent before the outer group re-reads
    # that parent as one of its children. Twin of the whitespace-separated
    # EXAKIT_CHECKBOX_GROUP in common.sh.
    # The TREE modes (a "+"-joined mode of collapse, one, first - see the
    # *-ExakitTree* functions in ui.ps1): "collapse" hides the children until
    # the parent is ticked and clears them when it is unticked; "one" makes the
    # direct children radio rows, "( )" / "(*)"; "first" picks the first one
    # when the parent opens. Enter is refused while an open "one" group has
    # nothing picked. Nested like the other specs, innermost first.
    Info $Title
    $sel = New-Object 'System.Collections.Generic.List[int]'
    foreach ($d in $Defaults) {
        if ($d -ge 1 -and $d -le $Options.Count -and -not $sel.Contains($d)) { [void]$sel.Add($d) }
    }
    # The SELECTABLE rows in the group's range: header (#) and disabled (!) rows
    # sit inside it but can never be checked, so a select-all skips them and an
    # all-children rule must not wait on them.
    $groupChildren = {
        $out = @()
        for ($c = $GroupFirst; $c -le $GroupLast; $c++) {
            if ($c -lt 1 -or $c -gt $Options.Count) { continue }
            if ($Options[$c - 1].StartsWith("#") -or $Options[$c - 1].StartsWith("!")) { continue }
            $out += $c
        }
        return $out
    }
    # Every group this menu applies, innermost first. $Groups comes before the
    # single named group so a nested spec settles its own parent before the
    # group above re-reads that parent as one of its own children.
    $groupSpecs = @()
    foreach ($g in $Groups) {
        $parts = ("" + $g).Split(":")
        if ($parts.Count -lt 3) { continue }
        $gm = "any"
        if ($parts.Count -ge 4) { $gm = $parts[3] }
        $groupSpecs += @{ Parent = [int]$parts[0]; First = [int]$parts[1]; Last = [int]$parts[2]; Mode = $gm }
    }
    if ($GroupParent -ge 1) {
        $groupSpecs += @{ Parent = $GroupParent; First = $GroupFirst; Last = $GroupLast; Mode = $GroupMode }
    }
    # The rows that can be ticked at all, for the tree modes.
    $cbPickable = @()
    for ($c = 1; $c -le $Options.Count; $c++) {
        if ($Options[$c - 1].StartsWith("#") -or $Options[$c - 1].StartsWith("!")) { continue }
        $cbPickable += $c
    }
    $treeOn = $false
    $treeRadio = @()
    $script:cbHidden = @()
    if (Get-Command Test-ExakitTreeSpecs -ErrorAction SilentlyContinue) { $treeOn = Test-ExakitTreeSpecs -Specs $groupSpecs }
    if ($treeOn) {
        $treeRadio = @(Get-ExakitTreeRadio -Specs $groupSpecs -Pickable $cbPickable)
        $script:cbHidden = @(Get-ExakitTreeHidden -Specs $groupSpecs -Selection $sel)
    }
    $applyGroup = {
        param($toggled)
        if ($treeOn -and (Test-ExakitTreeRadioRepick -Selection $sel -Toggled $toggled -Radio $treeRadio)) { return }
        foreach ($spec in $groupSpecs) {
            $gp = [int]$spec.Parent; $gf = [int]$spec.First; $gl = [int]$spec.Last; $gmode = [string]$spec.Mode
            if ($gp -lt 1 -or $gf -lt 1 -or $gl -lt $gf) { continue }
            if ($treeOn -and ((Test-ExakitTreeMode $gmode "collapse") -or (Test-ExakitTreeMode $gmode "one"))) {
                Update-ExakitTreeGroup -Selection $sel -Toggled $toggled -Spec $spec -Specs $groupSpecs -Pickable $cbPickable
                continue
            }
            $children = @()
            for ($c = $gf; $c -le $gl; $c++) {
                if ($c -lt 1 -or $c -gt $Options.Count) { continue }
                if ($Options[$c - 1].StartsWith("#") -or $Options[$c - 1].StartsWith("!")) { continue }
                $children += $c
            }
            if ($toggled -eq $gp) {
                $parentOn = $sel.Contains($gp)
                foreach ($c in $children) {
                    if ($parentOn) { if (-not $sel.Contains($c)) { [void]$sel.Add($c) } }
                    else { [void]$sel.Remove($c) }
                }
            } elseif ($toggled -ge $gf -and $toggled -le $gl) {
                # "all" makes the parent a MASTER toggle - checked only while
                # EVERY child is checked, so unticking any one releases it.
                # "master" is that downward only: a child that just went ON
                # leaves the parent alone, so ticking every child never comes to
                # mean the parent's own scope. "any" is the group-header rule.
                if ($gmode -eq "master" -and $sel.Contains($toggled)) { continue }
                if ($gmode -eq "claim" -and -not $sel.Contains($toggled)) { continue }
                $on = $false
                if ($gmode -eq "all") {
                    $on = $true
                    foreach ($c in $children) { if (-not $sel.Contains($c)) { $on = $false; break } }
                } elseif ($gmode -eq "claim") {
                    $on = $true
                } elseif ($gmode -eq "master") {
                    $on = $false
                } else {
                    foreach ($c in $children) { if ($sel.Contains($c)) { $on = $true; break } }
                }
                if ($on) { if (-not $sel.Contains($gp)) { [void]$sel.Add($gp) } }
                else { [void]$sel.Remove($gp) }
            }
        }
    }
    $applyExclusive = {
        param($toggled)
        if ($ExclusiveIndex -lt 1) { return }
        if ($toggled -eq $ExclusiveIndex) {
            if ($sel.Contains($ExclusiveIndex)) { $sel.Clear(); [void]$sel.Add($ExclusiveIndex) }
        } elseif ($sel.Contains($ExclusiveIndex)) {
            [void]$sel.Remove($ExclusiveIndex)
        }
    }
    if (-not (Test-ExakitMenuConsole)) {
        foreach ($i in @($sel | Sort-Object)) { Ok ("{0} (selected by default)" -f $Options[$i - 1]) }
        return @($sel | Sort-Object)
    }
    # A label starting with "#" is a GROUP HEADER: rendered as a plain caption
    # (no checkbox), never selectable, and skipped by the cursor.
    # A label starting with "!" is a DISABLED row: rendered as a dimmed,
    # unchecked checkbox (the label should say why - e.g. "not installed"),
    # never selectable, skipped by the cursor, and excluded from "a".
    $isHeader = { param($i) $Options[$i - 1].StartsWith("#") }
    $isDisabled = { param($i) $Options[$i - 1].StartsWith("!") }

    # The keyboard hint has to describe what the keys actually DO. On an
    # either/or menu - exactly two selectable rows, one of them exclusive -
    # Space does not toggle anything a reader would call a toggle: it moves the
    # tick from one answer to the other, which is choosing. A real multi-select
    # keeps "toggle", which is exactly what Space does there. Derived from the
    # menu's shape, not per call site. Mirrors ui_checkbox_menu in common.sh.
    $selectableCount = 0
    for ($i = 1; $i -le $Options.Count; $i++) {
        if ((& $isHeader $i) -or (& $isDisabled $i)) { continue }
        $selectableCount += 1
    }
    $spaceVerb = "Space to toggle"
    if ($ExclusiveIndex -ge 1 -and $selectableCount -eq 2) { $spaceVerb = "Space to select" }
    $step = {
        param($dir)
        for ($s = 0; $s -lt $Options.Count; $s++) {
            $script:cbCur += $dir
            if ($script:cbCur -lt 1) { $script:cbCur = $Options.Count }
            if ($script:cbCur -gt $Options.Count) { $script:cbCur = 1 }
            if ($script:cbHidden -contains $script:cbCur) { continue }
            if (-not (& $isHeader $script:cbCur) -and -not (& $isDisabled $script:cbCur)) { return }
        }
    }
    $script:cbCur = 0
    & $step 1
    $firstDraw = $true
    # A click ticks or unticks the row under it, like Space; Enter still confirms.
    # Every option is one line, then the hint: entry i starts on line i-1.
    # A row a closed group hides takes no line, so the entries are counted as
    # drawn: $starts[i-1] is the line entry i starts on, $cbDrawn the lines the
    # last frame took (options, hint, and a refused Enter's note).
    $starts = @(0..$Options.Count)
    $cbDrawn = $Options.Count + 1
    $note = ""
    if ($script:UiFancy) { $dot = $script:UiBullet } else { $dot = "*" }
    if (-not $dot) { $dot = "*" }
    # Only keys pressed once the menu is up answer it (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    if (Get-Command Enable-ExakitMenuMouse -ErrorAction SilentlyContinue) { Enable-ExakitMenuMouse }
    try {
    while ($true) {
        if ($treeOn) {
            # Every key may open or close a group: the rows shown follow.
            $script:cbHidden = @(Get-ExakitTreeHidden -Specs $groupSpecs -Selection $sel)
            # The cursor's row closed under it: back up to the nearest row shown.
            if ($script:cbHidden -contains $script:cbCur) { & $step -1 }
        }
        if (-not $firstDraw -and $script:UiFancy) {
            # redraw the block in place: options + hint line
            Write-Host ("{0}[{1}A{0}[0J" -f $script:UiEsc, $cbDrawn) -NoNewline
        }
        $firstDraw = $false
        $line = 0
        for ($i = 1; $i -le $Options.Count; $i++) {
            $starts[$i - 1] = $line
            if ($script:cbHidden -contains $i) { continue }
            $line++
            if (& $isHeader $i) {
                Write-Host ("    {0}" -f $Options[$i - 1].Substring(1)) -ForegroundColor Cyan
                continue
            }
            if (& $isDisabled $i) {
                if ($script:UiFancy) { Write-Host ("      {0}[ ] {1}{2}" -f $script:UiDim, $Options[$i - 1].Substring(1), $script:UiReset) }
                else { Write-Host ("      [ ] {0}" -f $Options[$i - 1].Substring(1)) }
                continue
            }
            $ptr = if ($i -eq $script:cbCur) { ">" } else { " " }
            if ($treeRadio -contains $i) {
                # A radio row (a "one" group): "(*)" picked, "( )" not.
                if ($sel.Contains($i)) { Write-Host ("    {0} ({1}) {2}" -f $ptr, $dot, $Options[$i - 1]) }
                else { Write-Host ("    {0} ( ) {1}" -f $ptr, $Options[$i - 1]) }
            } elseif ($sel.Contains($i)) {
                if ($script:UiFancy) { Write-Host ("    {0} {1}[{2}]{3} {4}" -f $ptr, $script:UiOk, $script:UiTick, $script:UiReset, $Options[$i - 1]) }
                else { Write-Host ("    {0} [x] {1}" -f $ptr, $Options[$i - 1]) }
            } else {
                Write-Host ("    {0} [ ] {1}" -f $ptr, $Options[$i - 1])
            }
        }
        $starts[$Options.Count] = $line
        $openHint = ""
        if ($treeOn -and (Test-ExakitTreeCollapseOn -Specs $groupSpecs)) { $openHint = " - Right to open" }
        Write-ExakitMenuHint "Up/Down to move - $spaceVerb$openHint - Enter to confirm"
        $cbDrawn = $line + 1
        if ($note) {
            if ($script:UiFancy) { Write-Host ("    {0}!{1} {2}" -f $script:UiWarn, $script:UiReset, $note) }
            else { Write-Host ("    ! {0}" -f $note) }
            $cbDrawn++
            $note = ""
        }
        $key = Read-ExakitMenuKey
        if ($key.Name -eq 'Click') {
            $hit = Get-ExakitMenuClickRow -Y $key.Y -Drawn $cbDrawn -Starts $starts
            if ($hit -ge 1 -and -not (& $isHeader $hit) -and -not (& $isDisabled $hit)) {
                $script:cbCur = $hit
                $key = @{ Name = 'Space' }
            }
        }
        switch ($key.Name) {
            "Enter"     {
                # Enter ON the exclusive row (Skip, No, Nothing) answers that row
                # alone, whatever else is ticked: the other rows usually start
                # ticked, so "move to Skip, press Enter" used to confirm them
                # instead. Twin of ui_checkbox_menu; same rule as
                # Invoke-ExakitTableMenu.
                if ($ExclusiveIndex -ge 1 -and $script:cbCur -eq $ExclusiveIndex) { $sel.Clear(); [void]$sel.Add($ExclusiveIndex) }
                $miss = 0
                if ($treeOn) { $miss = Get-ExakitTreeMissing -Specs $groupSpecs -Selection $sel -Pickable $cbPickable }
                if ($miss -gt 0) { $note = "Pick one of the options under " + $Options[$miss - 1] + "." }
                elseif ($sel.Count -gt 0) { return @($sel | Sort-Object) }
            }
            "Space"     {
                if ($sel.Contains($script:cbCur)) { [void]$sel.Remove($script:cbCur) } else { [void]$sel.Add($script:cbCur) }
                & $applyGroup $script:cbCur
                & $applyExclusive $script:cbCur
            }
            "Up"        { & $step -1 }
            "Down"      { & $step 1 }
            { $_ -eq "Left" -or $_ -eq "Right" } {
                # Right opens a collapse group or steps into it, Left steps out
                # or closes it; nothing in any other menu.
                if ($treeOn) {
                    $act = Get-ExakitTreeArrow -Direction $key.Name -Row $script:cbCur -Selection $sel -Specs $groupSpecs -Pickable $cbPickable
                    if ($act -eq "toggle") {
                        if ($sel.Contains($script:cbCur)) { [void]$sel.Remove($script:cbCur) } else { [void]$sel.Add($script:cbCur) }
                        & $applyGroup $script:cbCur
                        & $applyExclusive $script:cbCur
                    } elseif ($act -like "move *") { $script:cbCur = [int]$act.Substring(5) }
                }
            }
        }
        if ($key.Name -ne 'Char') { continue }
        switch -Regex ($key.Char) {
            '^[kK]$' { & $step -1 }
            '^[jJ]$' { & $step 1 }
            '^[aA]$' {
                # "all" means all real choices: never headers, never disabled
                # rows, never the exclusive option.
                $sel.Clear()
                for ($i = 1; $i -le $Options.Count; $i++) {
                    # Never a row a closed group hides, nor a radio row: one of
                    # N is a choice, not "all".
                    if ($script:cbHidden -contains $i -or $treeRadio -contains $i) { continue }
                    if ($i -ne $ExclusiveIndex -and -not (& $isHeader $i) -and -not (& $isDisabled $i)) { [void]$sel.Add($i) }
                }
            }
        }
    }
    } finally {
        if (Get-Command Disable-ExakitMenuMouse -ErrorAction SilentlyContinue) { Disable-ExakitMenuMouse }
    }
}
# Show-ExakitNoAiPanel - shown when the user skips MCP client setup: the
# database is still fully usable without an AI assistant, and this says how.
function Show-ExakitNoAiPanel {
    $dsn = Get-ExakitManifestValue "runtime.dsn"
    $hostName = "127.0.0.1"; $port = "8563"
    if ($dsn -match '^(.+):(\d+)$') { $hostName = $Matches[1]; $port = $Matches[2] }
    Write-Host ""
    Start-ExakitPanel "Using your database without an AI client"
    Write-ExakitPanelLine "Your database works great on its own - three easy ways in:"
    Write-ExakitPanelLine "GUI client:  DBeaver - https://dbeaver.io/download/"
    Write-ExakitPanelLine "             or DbVisualizer - https://www.dbvis.com/download/"
    Write-ExakitPanelLine "             New Connection > Exasol > Host $hostName Port $port"
    $python = Get-ExakitManifestValue "components.pyexasol.python"
    if (-not $python) { $python = Join-Path $script:ExakitHome "pyexasol-venv\Scripts\python.exe" }
    Write-ExakitPanelLine "Python:      pyexasol works in:"
    Write-ExakitPanelLine "             $(Get-ExakitTilde $python)"
    Write-ExakitPanelLine "Terminal:    exakit sql 'SELECT 42'   (a SQL shell: exakit guide)"
    Write-ExakitPanelLine "Step-by-step (credentials, TLS setting, first query):  exakit guide"
    Write-ExakitPanelLine "Changed your mind about AI? Any time:  exakit mcp-setup"
    Complete-ExakitPanel
    Write-Host ""
}

# Show-ExakitGuide - friendly how-to-connect walkthrough (mirrors exakit_guide
# in common.sh): AI clients over MCP, GUI SQL clients (DBeaver, DbVisualizer), and Python.
function Show-ExakitGuide {
    if (-not (Test-Path $script:ManifestPath)) { Warn2 "No installation found. Run the installer first."; return }
    $dsn = Get-ExakitManifestValue "runtime.dsn"
    $hostName = "127.0.0.1"; $port = "8563"
    if ($dsn -match '^(.+):(\d+)$') { $hostName = $Matches[1]; $port = $Matches[2] }
    $user = Get-ExakitManifestValue "runtime.user"; if (-not $user) { $user = "sys" }
    $pwfile = Get-ExakitManifestValue "runtime.password_file"
    $mcpUser = Get-ExakitManifestValue "components.mcp_server.connection.user"
    # What this kit actually holds: the loaded datasets' schemas, the Python pyexasol
    # lives in (a reused one of yours, or the kit's own) and Dash Server.
    $schemas = @()
    $sets = Get-ExakitManifestValue "data.datasets"
    if ($sets) {
        foreach ($entry in $sets.PSObject.Properties) {
            if ($entry.Value.loaded -eq $true -and $entry.Value.schema) { $schemas += [string]$entry.Value.schema }
        }
    }
    $schemas = @($schemas | Sort-Object -Unique)
    $python = Get-ExakitManifestValue "components.pyexasol.python"
    if (-not $python) { $python = Join-Path $script:ExakitHome "pyexasol-venv\Scripts\python.exe" }
    $hasDash = [bool](Get-ExakitManifestValue "components.dash_server.version")
    $dashPort = Get-ExakitManifestValue "components.dash_server.port"
    if (-not $dashPort) { $dashPort = "5100" }

    Write-ExakitBanner "How to connect" "AI clients, SQL clients, Python - pick your door"

    Start-ExakitPanel "1 - Ask questions with an AI client (MCP)"
    Write-ExakitPanelLine "Connect one or more AI clients in a single guided step:"
    Write-ExakitPanelLine "  exakit mcp-setup"
    Write-ExakitPanelLine "Supported: Claude, Claude Code, Codex, Cursor, GitHub Copilot, Gemini CLI, OpenCode, Continue"
    Write-ExakitPanelLine "Then restart/reload the client and look for the MCP server 'exasol'."
    Write-ExakitPanelLine "First thing to ask it:"
    Write-ExakitPanelLine "  'List the schemas and tables in my Exasol database, then answer my"
    Write-ExakitPanelLine "   questions with read-only SQL - show me the SQL before you run it.'"
    # Ready-made questions for the data this kit holds, not a fixed TPC-H list a
    # persona that never loads TPC-H cannot ask (audit NEW-01). Twin of cmd_guide.
    $root = Get-ExakitRepoRoot
    $asked = $false
    if ($sets -and $root) {
        foreach ($entry in @($sets.PSObject.Properties | Sort-Object Name)) {
            if ($entry.Value.loaded -ne $true) { continue }
            if ($entry.Name -eq "tpch") { $questions = Join-Path (Join-Path $root "data") "example-questions.md" }
            else { $questions = Join-Path (Join-Path (Join-Path (Join-Path $root "data") "datasets") $entry.Name) "examples.sql" }
            if (-not (Test-Path -LiteralPath $questions)) { continue }
            if (-not $asked) { Write-ExakitPanelLine "Ready-made questions for your data (each with its SQL):" }
            Write-ExakitPanelLine "  $($entry.Name):"
            Write-ExakitPanelLine "    $questions"
            $asked = $true
        }
    }
    if (-not $asked) { Write-ExakitPanelLine "Ready-made questions come with each dataset: exakit data-load <id>" }
    Complete-ExakitPanel

    Start-ExakitPanel "2 - Browse and query with a SQL client (GUI)"
    Write-ExakitPanelLine "Both free: DBeaver - https://dbeaver.io/download/"
    Write-ExakitPanelLine "           or DbVisualizer - https://www.dbvis.com/download/"
    Write-ExakitPanelLine "In DBeaver: Database > New Database Connection > search 'Exasol'"
    Write-ExakitPanelLine "  Host:      $hostName"
    Write-ExakitPanelLine "  Port:      $port"
    Write-ExakitPanelLine "  User:      $user"
    if ($pwfile) { Write-ExakitPanelLine "  Password:  Get-Content $(Get-ExakitTilde $pwfile)" }
    if ($mcpUser) { Write-ExakitPanelLine "  (read-only alternative: user $mcpUser)" }
    Write-ExakitPanelLine "  TLS:       local self-signed certificate - in Driver properties set"
    Write-ExakitPanelLine "             validateservercertificate = 0, then Test Connection > Finish."
    if ($schemas.Count -gt 0) {
        Write-ExakitPanelLine "Each loaded dataset has its own schema: $($schemas -join ', ');"
    } else {
        Write-ExakitPanelLine "No dataset is loaded yet (exakit data-load); each one gets its own schema;"
    }
    Write-ExakitPanelLine "your own uploads default to STARTER_KIT."
    Complete-ExakitPanel

    Start-ExakitPanel "3 - Terminal and Python"
    Write-ExakitPanelLine "One-off query:           exakit sql 'SELECT 42'"
    Write-ExakitPanelLine "Interactive SQL shell, with the kit's exapump profile:"
    Write-ExakitPanelLine "  `$env:EXAPUMP_CONFIG = '$(Join-Path $script:ExakitHome 'exapump\config.toml')'"
    Write-ExakitPanelLine "  exapump interactive -p starter-kit"
    # The shell line, then Python lines marked by their prompt, with the password file's real path (audit NEW-02).
    $pwPath = if ($pwfile) { $pwfile } else { Join-Path $script:CredsDir "<password file>" }
    Write-ExakitPanelLine "Python with pyexasol - start the kit's Python:"
    Write-ExakitPanelLine "  $(Get-ExakitTilde $python)"
    Write-ExakitPanelLine "then, at its >>> prompt:"
    Write-ExakitPanelLine "  >>> import pyexasol"
    Write-ExakitPanelLine "  >>> pw = open(r'$pwPath').read().strip()"
    # The dsn carries the database's TLS pin once recorded (SEC-14).
    Write-ExakitPanelLine "  >>> c = pyexasol.connect(dsn='$(Get-ExakitPinnedDsn "$($hostName):$port")', user='$user',"
    Write-ExakitPanelLine "  ...     password=pw, websocket_sslopt={'cert_reqs': 0})"
    Write-ExakitPanelLine "  >>> c.execute('SELECT TABLE_NAME FROM EXA_ALL_TABLES').fetchall()"
    Complete-ExakitPanel

    Start-ExakitPanel "4 - Dashboards and other sources"
    if ($hasDash) { Write-ExakitPanelLine "Dashboards:           http://127.0.0.1:$dashPort" }
    else { Write-ExakitPanelLine "Dashboards:           exakit marketplace dash-server" }
    Write-ExakitPanelLine "Federation:           exakit connect - exakit source"
    Complete-ExakitPanel

    Start-ExakitPanel "Everything else"
    Write-ExakitPanelLine "Connection summary:   exakit info"
    Write-ExakitPanelLine "Load more data:       exakit data-load"
    Write-ExakitPanelLine "Optional add-ons:     exakit marketplace"
    Write-ExakitPanelLine "Your settings:        $(Get-ExakitTilde (Join-Path $script:ExakitHome 'exakit.env'))"
    Write-ExakitPanelLine "Health check:         exakit status - exakit mcp-doctor"
    Write-ExakitPanelLine "Every command:        exakit help - exakit catalog"
    Complete-ExakitPanel
    Write-Host ""
}

# ExakitFailException - a distinct exception type so callers can tell a
# deliberate Fail() apart from an unexpected error. Bash's die() only halts
# the current subshell (kit_shared_steps runs risky steps in one so a
# failure there cannot abort the whole install); PowerShell's `exit` has no
# such boundary within a single process, so Fail() throws instead. Top-level
# entry points (setup-windows.ps1, exakit.ps1) catch it there and
# exit 1; interactive offers catch it locally and continue with a warning,
# matching bash's `|| true` pattern around exakit_maybe_offer_*.
class ExakitFailException : System.Exception {
    ExakitFailException([string]$Msg) : base($Msg) {}
}

# ExakitRefusedException - input refused as bad (a file the loader cannot take),
# not a failed step: `exakit data-load` answers it with exit 2, the installer
# with a warning it does not book. The twin of the shell loader's exit 3
# (_llf_refuse), which both of its callers read the same way. It used to be an
# `exit 2` inside the loader, which ended the whole installer on Windows.
class ExakitRefusedException : System.Exception {
    ExakitRefusedException([string]$Msg) : base($Msg) {}
}

# Test-ExakitRefusal <error record> - is this the loader refusing bad input?
# Matched by name, so a caller needs no type literal from another file.
function Test-ExakitRefusal {
    param($ErrorRecord)
    if ($null -eq $ErrorRecord -or $null -eq $ErrorRecord.Exception) { return $false }
    return ($ErrorRecord.Exception.GetType().Name -eq "ExakitRefusedException")
}

# Deny-ExakitInput <message> [remedy] - refuse the caller's input, honouring
# --json. Twin of reject() in common.sh, and it exists for the same reason: a
# refusal owes the same contract as an answer. AGENTS.md promises that where a
# command takes --json "the answer is one object on stdout and nothing else
# there", and every refusal path used to print prose to the host and leave
# stdout empty - so an agent that had committed to a parser got nothing to
# parse and a reason on a stream it was not reading.
#
# Exit 2, like the shell twin: your input was wrong, as distinct from the
# command failing.
function Deny-ExakitInput {
    # $Remedy is deliberately UNTYPED. Declared [string], an omitted remedy
    # became "" rather than staying $null, so the object carried
    # "remedy":"" where the shell twin carries "remedy": null - and a parser
    # testing `if remedy:` would branch differently on the two platforms for
    # the same refusal.
    param([Parameter(Mandatory)][string]$Message, $Remedy = $null)
    if ($script:ExakitRefusalJson) {
        $payload = [ordered]@{ ok = $false; error = $Message; remedy = $Remedy; rejected = $true }
        Write-Output ($payload | ConvertTo-Json -Compress -Depth 4)
        if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "REJECT" $Message }
        exit 2
    }
    # EXIT 2, NOT Fail's 1. Bad input is not an install failure, which is the
    # same argument reject()'s comment in common.sh makes: Fail records a
    # .last-failure note that `exakit status --json` then reports as a step of
    # your install that did not finish, and leaves it hanging off an otherwise
    # healthy machine. It also exits 1, so `exakit status --bogus` answered 1
    # on Windows where the shell CLI answers 2 - two different codes for the
    # same refusal, which is exactly what an agent branches on.
    Stop-ExakitAnimation
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "REJECT" $Message }
    Write-Host ""
    # When stdout is not the console (a pipe, an agent reading it) the refusal goes to stderr, as
    # reject() in common.sh and Fail above do: prose never lands where a program reads the answer.
    if ([Console]::IsOutputRedirected) {
        [Console]::Error.WriteLine("")
        [Console]::Error.WriteLine(("  {0} {1}" -f $script:UiCross, $Message))
    } elseif ($script:UiFancy) {
        Write-Host ("  {0}{1} {2}{3}{4}" -f $script:UiErr, $script:UiCross, $script:UiBold, $Message, $script:UiReset)
    } else {
        Write-Host ("  {0} {1}" -f $script:UiCross, $Message) -ForegroundColor Red
    }
    exit 2
}

function Fail([string]$Msg) {
    # Whatever is animating has to stop BEFORE the card is printed, or the message
    # is written into a frame that is still being repainted and the next redraw
    # erases it - which is what "the data load has issues, with no error shown"
    # looks like from the outside. Twin of die() calling ui_animation_stop.
    Stop-ExakitAnimation
    # Record the reason before it is printed, so a soft step that swallows this
    # exception can quote the real sentence in the closing summary rather than a
    # bare exception type. Defined further down the file; guarded because Fail()
    # can run while the library is still being dot-sourced.
    if (Get-Command Set-ExakitFailureReason -ErrorAction SilentlyContinue) {
        Set-ExakitFailureReason $Msg
    }
    # And on disk, so the NEXT process can still say why this one stopped -
    # `exakit status --json` reports it as last_failure. Twin of bash die()
    # calling exakit_note_failure. Guarded the same way: this can run while the
    # library is still being dot-sourced.
    if ($script:ExakitRecordFailureNotes -and (Get-Command Write-ExakitFailureNote -ErrorAction SilentlyContinue)) {
        Write-ExakitFailureNote $Msg
    }
    # Rendered as a small "card": prominent cross header, then a dim gutter
    # line to the log - the same shape as ui.sh's die(). When stdout is not the
    # console (an agent reading --json, a pipe) the card goes to stderr, as die()
    # does: Write-Host reaches a captured stdout, which put prose where a JSON
    # object belongs (audit AGT-11).
    if ([Console]::IsOutputRedirected) {
        [Console]::Error.WriteLine("")
        [Console]::Error.WriteLine(("  {0} {1}" -f $script:UiCross, $Msg))
        if ($script:LogFile) { [Console]::Error.WriteLine(("    | Log: {0}" -f $script:LogFile)) }
    } elseif ($script:UiFancy) {
        Write-Host ""
        Write-Host ("  {0}{1} {2}{3}{4}" -f $script:UiErr, $script:UiCross, $script:UiBold, $Msg, $script:UiReset)
        if ($script:LogFile) { Write-Host ("    {0}{1} Log: {2}{3}" -f $script:UiDim, $script:UiVB, $script:LogFile, $script:UiReset) }
    } else {
        Write-Host ""
        Write-Host ("  {0} {1}" -f $script:UiCross, $Msg) -ForegroundColor Red
        if ($script:LogFile) { Write-Host ("    | Log: {0}" -f $script:LogFile) }
    }
    Write-ExakitLog "FATAL" $Msg
    throw [ExakitFailException]::new($Msg)
}

# Run a command, sending its output to the log file only. $Cmd is invoked via
# the call operator; args come from $Args (positional after $Cmd).
#
# A native command that writes to stderr can, under $ErrorActionPreference =
# 'Stop' (set globally by every entry point), surface as an uncaught
# terminating exception instead of just a non-zero exit code - this is a
# real, well-documented PowerShell quirk (worse on Windows PowerShell 5.1
# than on 7+) and is exactly what happened when the container engine wasn't
# running: the friendly "Podman is installed but not running" message never
# ran because the underlying engine probe threw past it. Every caller
# of this function already checks the *returned exit code* and calls Fail()
# itself with a proper message, so any exception here is converted to a
# synthetic non-zero code instead of being allowed to escape - Fail() still
# happens, just from the caller, with the message it was meant to show.
# ConvertTo-ExakitNativeArgs <argv> - the same arguments, safe to hand to a
# native program under the Windows PowerShell 5.1 rules.
#
# WHAT GOES WRONG WITHOUT IT. PowerShell 5.1 builds ONE command line for a
# native program and does not escape a double quote inside an argument, so the
# receiving program's own parser reads it as a delimiter and drops it:
#
#   & exapump sql 'CREATE TABLE "s1"."t2" (a INT)'
#       -> exapump receives   CREATE TABLE s1.t2 (a INT)
#
# Unquoted identifiers are UPPER-CASED by Exasol, so on Windows the legacy
# crossing rebuilt every restored table under a different name than the one it
# had exported, and `exakit sql` silently changed the meaning of any statement
# a user quoted. Reproduced with PSNativeCommandArgumentPassing = Legacy, the
# 5.1 rules, which is what the Windows CI runner found first.
#
# The fix is the documented one: a backslash before each quote. The receiving
# program (exapump is Rust, and Rust uses the standard Windows parser) turns
# \" back into a literal ". PowerShell 7 passes an argument vector straight
# through, so the escape must NOT be applied there - it would arrive as a
# literal backslash. Pass-through is therefore the default, and only 5.1 or an
# explicit Legacy setting gets the escape.
function ConvertTo-ExakitNativeArgs {
    param([object[]]$Argv = @())
    $legacy = ($PSVersionTable.PSVersion.Major -lt 7)
    if (-not $legacy) {
        $mode = Get-Variable -Name "PSNativeCommandArgumentPassing" -ValueOnly -ErrorAction SilentlyContinue
        if ("$mode" -eq "Legacy") { $legacy = $true }
    }
    # The comma: PowerShell unrolls a returned collection, so a one-argument
    # vector would come back as a bare string and a caller indexing it would
    # get its first CHARACTER. The unary comma keeps the array an array.
    if (-not $legacy) { return ,$Argv }
    $out = @()
    foreach ($a in $Argv) {
        $v = "$a"
        if ($v.Contains('"')) {
            # A backslash run in front of a quote is itself escaped by the
            # same parser, so it has to be doubled or it would swallow the
            # backslash that protects the quote.
            $v = [regex]::Replace($v, '(\\*)"', '$1$1\"')
        }
        if ($v -match '\s' -and $v.EndsWith('\')) {
            # 5.1 wraps an argument with a space in quotes and does not double
            # the backslashes before its closing quote, so a trailing
            # backslash would escape that quote and run into the next argument
            # (WIN-05: a statement or path ending in a backslash lost its end).
            $v = [regex]::Replace($v, '(\\+)$', '$1$1')
        }
        $out += $v
    }
    return ,$out
}

function Invoke-ExakitLogged {
    param([Parameter(Mandatory)][string]$Cmd, [Parameter(ValueFromRemainingArguments)]$CmdArgs)
    Write-ExakitLog "CMD" "$Cmd $($CmdArgs -join ' ')"
    # The log keeps the arguments as the caller meant them; the process gets
    # the escaped form. See ConvertTo-ExakitNativeArgs.
    $nativeArgs = ConvertTo-ExakitNativeArgs $CmdArgs
    $previousErrorActionPreference = $ErrorActionPreference
    # Animate a spinner (in a background runspace) while the command runs. Its
    # output goes to the log, not the console, so the spinner is the only
    # console writer during the spin. The command execution below is unchanged.
    $spinLabel = if ($script:ExakitActiveLabel) { $script:ExakitActiveLabel } else { "working" }
    Start-ExakitSpinner $spinLabel
    try {
        # Native tools such as uvx and the launcher can write progress/status to
        # stderr while still succeeding. With ErrorActionPreference = Stop,
        # Windows PowerShell can turn that stderr into a terminating error
        # before we can inspect the real process exit code.
        $ErrorActionPreference = "Continue"
        if ($script:LogFile) {
            # Stringify each line here rather than `*>>`: PowerShell 5.1's
            # redirection appends native stderr as UTF-16 error-record dumps
            # (wrapped, with CategoryInfo trailers) inside a UTF-8 log, so a
            # a "ports are not available" line landed as "p o r t s   a r e"
            # and no grep for the remedy could find it.
            & $Cmd @nativeArgs 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { "$($_.Exception.Message)" } else { "$_" }
            } | Add-Content -Path $script:LogFile
        } else {
            & $Cmd @nativeArgs | Out-Null
        }
        return $LASTEXITCODE
    } catch {
        Write-ExakitLog "ERROR" "$Cmd threw instead of returning an exit code: $_"
        return 1
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
        Stop-ExakitSpinner
    }
}
# Test-ExakitInteractive - is there a console this run can actually ask a
# question on? One expression, one place: the prompts below take their default
# when it is false, and the runtime update offer in setup/exakit.ps1 refuses to
# stop a database when it is false. Twin of bash's `[ -t 0 ]` test in
# exakit_offer_runtime_update.
# Test-ExakitStdoutIsTerminal - the PowerShell answer to the shell's `[ -t 1 ]`.
#
# The step brackets that silence per-step chatter are gated on this, and they
# used to be gated on $script:UiFancy instead. Those are different questions.
# UiFancy asks whether ANSI rendering is available, so it is FALSE on a console
# without virtual-terminal support, under NO_COLOR, and under EXAKIT_NO_FANCY=1
# - all of which are still terminals. The shell asks only whether stdout is a
# terminal. So the same install narrated itself in one line per step on macOS
# and in nine on a Windows console that merely lacked colour, checksum lines
# and all.
#
# Do NOT reach for Test-ExakitInteractive here: that asks about stdin (is
# someone there to answer a prompt), which is a different question again and
# is false in exactly the piped install where the shell side stays verbose.
# Get-ExakitPreviousKitRepo <installing-repo> - the owner/repo of a starter kit
# already installed here that this run is moving on FROM, or "".
#
# THIS IS AN UPGRADE, NOT A TAKEOVER. Same product, same machine, same place:
# both kits put their command in the same bin directory, their staged copy at
# ~\.exasol-starter-kit\kit, and their state in the same manifest. This repo is
# where the kit is developed and exasol-labs/exasol-personal-local-starterkit is
# where it is published, so a machine holding the published one is simply behind.
#
# The repo is compared, never the ref: the same repo at another tag is the
# ordinary update. A checkout: source is a local working tree.
# Twin of exakit_previous_kit_repo.
function Get-ExakitPreviousKitRepo {
    param([string]$Installing)
    if (-not $Installing) { return "" }
    $src = "" + (Get-ExakitManifestValue "kit.source")
    if (-not $src) { return "" }
    if ($src -like "checkout:*") { return "" }
    $repo = ($src -split "@")[0]
    if (-not $repo) { return "" }
    if ($repo -eq (($Installing -split "@")[0])) { return "" }
    # A RECORD IS NOT AN INSTALLATION. The manifest can outlive the kit that
    # wrote it - an interrupted uninstall, or one whose Windows half cleans up
    # differently - leaving kit.source with nothing behind it. Announcing a
    # takeover then tells a user their old kit is still installed just after
    # they finished removing it. Corroborate with the command it installed or
    # the kit copy it staged; neither means the record is a leftover.
    # Twin of exakit_previous_kit_repo.
    $cmd = Join-Path $script:BinDir "exakit.cmd"
    $kit = Join-Path $script:ExakitHome "kit"
    if (-not (Test-Path $cmd) -and -not (Test-Path $kit)) { return "" }
    return $repo
}

# Show-ExakitKitUpgrade <installing-repo> - say once, before any step, which
# installation this run is updating, and what it keeps.
#
# INFO, NOT A WARNING. Nothing is wrong here: it is the same product moving
# forward, and a red line would tell a reader their machine had a problem it
# does not have. What changes is the tooling; the database, its credentials and
# the deployment are kept, and saying so is the point.
# Twin of exakit_announce_kit_upgrade.
function Show-ExakitKitUpgrade {
    param([string]$Installing)
    $repo = Get-ExakitPreviousKitRepo -Installing $Installing
    if (-not $repo) { return }
    Info "Updating the starter kit already installed here (from $repo)."
    Info "The exakit command, the kit copy and the AI skills are replaced; your database, its credentials and the deployment are kept."
    Set-ExakitManifestValue "kit.updated_from" $repo
}

function Test-ExakitStdoutIsTerminal {
    try { return (-not [Console]::IsOutputRedirected) } catch { return $false }
}

function Test-ExakitInteractive {
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Console]::IsInputRedirected) { return $false }
    return $true
}

# Clear-ExakitPromptLine - a question is about to be asked: whatever spinner or
# step bar animates this line stops now. A question under a live animation is
# repainted away by its next frame, and the install looks hung (MX-05: the
# exapump password question inside the Data Loader item). A live table is left
# to its owner. Twin of ui_line_release in ui.sh.
function Clear-ExakitPromptLine {
    if ($script:UiTableLive) { return }
    if ($null -eq $script:UiSpinFlag) { return }
    try { Stop-ExakitSpinnerAll } catch { }
}

# Confirm-ExakitPrompt "Question?" [DefaultYes] - non-interactive runs
# (no console input available, e.g. piped install) take the default.
function Confirm-ExakitPrompt {
    param([string]$Question, [bool]$DefaultYes = $true)
    if (-not (Test-ExakitInteractive)) {
        return $DefaultYes
    }
    $hint = if ($DefaultYes) { "[Y/n]" } else { "[y/N]" }
    Clear-ExakitPromptLine
    if ($script:UiFancy) {
        Write-Host ("    {0}?{1} {2} {3}{4}{5} " -f $script:UiAsk, $script:UiReset, $Question, $script:UiDim, $hint, $script:UiReset) -NoNewline
    } else {
        Write-Host "    ? $Question $hint " -ForegroundColor Cyan -NoNewline
    }
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    $answer = Read-Host
    if ([string]::IsNullOrWhiteSpace($answer)) { return $DefaultYes }
    return $answer -match '^(y|yes)$'
}

# Confirm-ExakitEnvPrompt <EnvName> "Question?" [DefaultYes] - twin of bash's
# confirm_env: a pre-set environment variable answers the question outright, so a
# scripted run is deterministic instead of silently taking the default. Anything
# else falls through to the prompt (which itself defaults when there is no
# console).
function Confirm-ExakitEnvPrompt {
    param(
        [Parameter(Mandatory)][string]$EnvName,
        [Parameter(Mandatory)][string]$Question,
        [bool]$DefaultYes = $false
    )
    # The accepted values are exactly confirm_env's list in setup/lib/common.sh -
    # deliberately not a looser set, so the same value means the same thing on both
    # platforms (-cmatch keeps the comparison case-sensitive, as bash's case does).
    $preset = [Environment]::GetEnvironmentVariable($EnvName)
    if ($preset) {
        if ($preset -cmatch '^(1|y|Y|yes|YES|Yes)$') { return $true }
        if ($preset -cmatch '^(0|n|N|no|NO|No)$') { return $false }
    }
    return (Confirm-ExakitPrompt $Question $DefaultYes)
}

# Read-ExakitPrompt "Question" ["default"] - non-interactive runs return the
# default immediately (mirrors bash's prompt_text over /dev/tty).
function Read-ExakitPrompt {
    param([string]$Question, [string]$Default = "")
    if (-not (Test-ExakitInteractive)) {
        return $Default
    }
    Clear-ExakitPromptLine
    if ($script:UiFancy) {
        if ($Default) {
            Write-Host ("    {0}?{1} {2} {3}[{4}]{5} " -f $script:UiAsk, $script:UiReset, $Question, $script:UiDim, $Default, $script:UiReset) -NoNewline
        } else {
            Write-Host ("    {0}?{1} {2} " -f $script:UiAsk, $script:UiReset, $Question) -NoNewline
        }
    } elseif ($Default) {
        Write-Host "    ? $Question [$Default] " -ForegroundColor Cyan -NoNewline
    } else {
        Write-Host "    ? $Question " -ForegroundColor Cyan -NoNewline
    }
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    $answer = Read-Host
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer
}

# Test-ExakitPortInUse <port> [host] - fast, quiet "is this TCP port already
# accepting connections?" check. Replaces Test-NetConnection, which is slow
# (it also does ICMP/traceroute work) and pins a "TCP connect to ..." progress
# banner to the top of the console. A raw TcpClient with a short timeout is
# sub-second and silent. Returns $true only if something is listening.
function Test-ExakitPortInUse {
    param([Parameter(Mandatory)][int]$Port, [string]$ComputerName = "127.0.0.1", [int]$TimeoutMs = 700)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($ComputerName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

# ---------------------------------------------------------------------------
# Python / uv (mirrors require_python3 / run_python: prefer a system python,
# fall back to a uv-managed one so the kit never hard-requires a system
# Python install)
# ---------------------------------------------------------------------------
# Test-ExakitSystemPython - is there a system `python` this kit can actually use?
#
# A bare Get-Command is not that test on Windows. Windows 10 and 11 ship an "App
# execution alias" stub at %LOCALAPPDATA%\Microsoft\WindowsApps\python.exe that
# is on PATH by default and is NOT an interpreter: it advertises the Microsoft
# Store and exits 9009. Accepting it meant Assert-ExakitPython saw a Python,
# never bootstrapped uv, and every Invoke-ExakitPython afterwards threw "Python
# exited with code 9009" - which is what failed the MCP handshake at step 3 of 5
# on a machine that simply had no Python.
#
# The floor is the same 3.11 the bash twin enforces (_exakit_has_system_python3),
# so a real-but-too-old interpreter is treated exactly like an absent one and the
# uv-managed runtime takes over automatically. That is what makes the parity the
# comment on EXAKIT_MIN_PYTHON in common.sh claims actually true.
#
# The probe spawns a process, so its verdict is cached for the life of the
# process, exactly as the bash twin caches _EXAKIT_SYSTEM_PY_OK.
$script:SystemPythonOk = $null

function Test-ExakitSystemPython {
    if ($env:EXAKIT_DISABLE_SYSTEM_PYTHON -eq "1") { return $false }
    if ($null -ne $script:SystemPythonOk) { return $script:SystemPythonOk }
    $script:SystemPythonOk = $false
    if (-not (Get-Command python -ErrorAction SilentlyContinue)) { return $false }
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        # Under the module-global $ErrorActionPreference = 'Stop', a native
        # command writing to stderr can surface as a terminating error before the
        # exit code is ever read - and the Store stub writes to stderr. 'Continue'
        # keeps this a plain exit-code check.
        $ErrorActionPreference = "Continue"
        $out = & python -c "import sys; print(sys.version_info[:2] >= (3, 11))" 2>$null
        $code = $LASTEXITCODE
        # Three ways to be "no system Python", and the stub uses all of them: a
        # non-zero exit (9009), no output at all, and an answer that is not True.
        if ($code -eq 0 -and ("$out").Trim() -eq "True") {
            $script:SystemPythonOk = $true
        } else {
            Write-ExakitLog "INFO" "the 'python' on PATH is not a usable interpreter (exit $code, output '$out') - using the uv-managed Python runtime instead"
        }
    } catch {
        $script:SystemPythonOk = $false
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    return $script:SystemPythonOk
}

# ---------------------------------------------------------------------------
# uv - the Python tool runner. Twin of the uv section in common.sh.
# ---------------------------------------------------------------------------
# uv used to be the ONE artifact the kit put on a machine without a digest:
# astral's install.ps1 was fetched and handed to Invoke-Expression, unpinned
# and unverified, and any uv already on PATH was used without its version
# ever being read. Both are gone. uv is installed the way exapump is - the
# pinned release archive from GitHub, verified against the windows-x86_64
# SHA-256 in versions.json (components.uv) BEFORE anything is unpacked, no
# installer script executed at all - and the kit refuses to RUN a uv older
# than components.uv.min_version (a compromised root CA in its trust store,
# GHSA-hq85-5cpj-mr62). A uv the user installed themselves is never modified:
# at or above the floor it is used where it is; below it the kit installs its
# own copy into $script:BinDir and uses that one. Only the kit's own path is
# ever replaced.

# The uv.exe the kit's own install writes. Twin of $EXAKIT_BIN_DIR/uv.
# Get-ExakitUvPlatform - which uv release asset fits this machine. Windows (and Windows PowerShell 5.1,
# which has no $IsWindows) takes the zip with uv.exe; PowerShell 7 on macOS or Linux takes astral's tarball,
# as setup/lib/common.sh does, so a pwsh there never fetches a Windows binary it cannot start.
function Get-ExakitUvPlatform {
    $onWindows = $true
    if (Get-Variable -Name IsWindows -ErrorAction SilentlyContinue) { $onWindows = [bool]$IsWindows }
    if ($onWindows) {
        return @{ Key = "windows-x86_64"; Asset = "uv-x86_64-pc-windows-msvc.zip"; Exe = ".exe"; Folder = "" }
    }
    $machine = "x86_64"
    if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq [System.Runtime.InteropServices.Architecture]::Arm64) { $machine = "aarch64" }
    if ($IsMacOS) { $os = "macos"; $triple = "$machine-apple-darwin" } else { $os = "linux"; $triple = "$machine-unknown-linux-gnu" }
    return @{ Key = "$os-$machine"; Asset = "uv-$triple.tar.gz"; Exe = ""; Folder = "uv-$triple" }
}

function Get-ExakitUvKitBin {
    return (Join-Path $script:BinDir ("uv" + (Get-ExakitUvPlatform).Exe))
}

# The path uv's own Windows installer used to write uv.exe to:
# %USERPROFILE%\.local\bin, NOT PowerShell's $HOME. Still probed, because kits
# before 0.2.3 installed uv there through that installer, and those are the
# copies most likely to sit below the floor.
function Get-ExakitUvInstallerBin {
    return (Join-Path (Get-ExakitProfileHome) ".local\bin\uv.exe")
}

# Get-ExakitUvVersionOf <uv.exe> - "0.13.6" from `uv --version`, "" when the
# binary does not run or does not answer in that shape.
function Get-ExakitUvVersionOf {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path $Path)) { return "" }
    $version = Get-ExakitProbedVersion -Command $Path -Arguments @("--version")
    if ($version -match '^(\d+\.\d+\.\d+)') { return $Matches[1] }
    return ""
}

# The oldest uv the kit will run: versions.json first, the constant otherwise.
function Get-ExakitUvMinVersion {
    $value = Get-ExakitVersionsValue -Path "components.uv.min_version"
    if ($value -and $value -match '^[0-9.]+$') { return $value }
    return $script:UvMinVersionFallback
}

# The uv the kit installs when it has to: an explicit EXAKIT_UV_VERSION, else
# the advertised one, else the constant.
function Get-ExakitUvPinnedVersion {
    if ($env:EXAKIT_UV_VERSION) { return $env:EXAKIT_UV_VERSION.TrimStart("v") }
    $value = Get-ExakitVersionsValue -Path "components.uv.version"
    if ($value -and $value -match '^[0-9.]+$') { return $value }
    return $script:UvVersionFallback
}

# Digest of the fallback release, consulted after versions.json: what a machine
# with no manifest at all verifies against. The current UvVersionFallback MUST
# be listed here. Twin of exakit_uv_pinned_sha256.
function Get-ExakitUvPinnedSha256 {
    param([Parameter(Mandatory)][string]$Key)
    switch ($Key) {
        "uv-0.13.12-windows-x86_64" { return "12c4aa5774d2924cbc8b9b7a6b351951f9dfc5d7f11995742ed558434114bd1d" }
        default { return $null }
    }
}

# Get-ExakitUvBinarySha256 uv-<version>-<platform> - the SHA-256 of the uv
# binary inside each release archive a kit pinned and verified (0.13.6 in kit
# 0.2.3, 0.13.7 in 0.2.4 and 0.2.5, 0.13.8 in 0.3.0, 0.13.9 in 0.3.1, 0.13.12 since): how a uv
# the kit put in the bin folder is told apart from one the user put there when
# no ownership receipt says so. Kits 0.2.3 to 0.2.5 wrote none, and a full
# uninstall keeps uv but removes the manifest that held its receipt, so THE
# ADVERTISED VERSION MUST BE LISTED for every platform
# (tests/component-ownership-ps.ps1 checks it against versions.json). Twin of
# exakit_uv_binary_sha256.
function Get-ExakitUvBinarySha256 {
    param([Parameter(Mandatory)][string]$Key)
    switch ($Key) {
        "uv-0.13.6-linux-aarch64"  { "7d60258dc76bca41d7b3591cdd829fa9633827fad944970bf5e1fb2a8c01476d" }
        "uv-0.13.6-linux-x86_64"   { "23803452c0fbe125033054cd9ff245f1d649fb65b4b73f68429f4abda432436d" }
        "uv-0.13.6-macos-aarch64"  { "3996850e6d85e60b0142b40af4bd984822d65f736b52209921c47312450685cb" }
        "uv-0.13.6-macos-x86_64"   { "a94795fa09796e20b220c237410465fb40a334657816d58cf7c4f4df4bc8239e" }
        "uv-0.13.6-windows-x86_64" { "81ea623608f8c17720c62efd0a380a8ead380c4d365ba6968e9d279a2319c674" }
        "uv-0.13.7-linux-aarch64"  { "553b3a3a31484ef9e4f220085ca672cc71c851f92a92d984646a9d1c814b02c3" }
        "uv-0.13.7-linux-x86_64"   { "4b5e59bc557ff2cd70934beb59d0eaa92820702853d49f0066b50aa11a8f0c52" }
        "uv-0.13.7-macos-aarch64"  { "0f333833a6d011710d3edc0e45b55d3d934aef15bb83a25b29848c241ac513b4" }
        "uv-0.13.7-macos-x86_64"   { "b345904c70c5bb715cda5a58cb74b6c53158346e806258e270a774fdaa3d7739" }
        "uv-0.13.7-windows-x86_64" { "1791d7a9ed5b6df13ccf80f102e025c333010d96326b4ff0262aa3b578835c5a" }
        "uv-0.13.8-linux-aarch64"  { "71a9af4238e9e139a3c185e0a010edd293e9ced3fc158bb544725b3d28d58b29" }
        "uv-0.13.8-linux-x86_64"   { "4a7607589912d9c20e86b860b032f7c7f2913c9a3e76f46aef136885387452b8" }
        "uv-0.13.8-macos-aarch64"  { "f98066c132dc37b83a8861f9b538d732b5aad41d3b3a69e47abf27cdaef842a9" }
        "uv-0.13.8-macos-x86_64"   { "afdbf4b93ab474668f8ad99da2fb7fb6562c020a4bbd860e9b1909181498b1b6" }
        "uv-0.13.8-windows-x86_64" { "03fa174894b9d0cbe08762d40d1c2c64d10e875bd56f1a1e334ee1e00d60cdbe" }
        "uv-0.13.9-linux-aarch64"  { "6109e47a75f2380d1cc90b00a6ee82b7b5792ddf66588625ec168545ae17512e" }
        "uv-0.13.9-linux-x86_64"   { "b73acdf73b96c3ac9e56d2fa933427b3ee6a901e3cce6ba1e3ecb3f91ca0d86a" }
        "uv-0.13.9-macos-aarch64"  { "0e17c316d23b33b4e840669f516f5cb7f5c1faa816ebd3824052ab50082ecefb" }
        "uv-0.13.9-macos-x86_64"   { "9d275208c058354f9b300ea46a499c7a29de3249ae839503cadff2c01c159d69" }
        "uv-0.13.9-windows-x86_64" { "7e6349bc24cfc7249f892c41298e4371826a19008c3cbcfe13eacd08ac398470" }
        "uv-0.13.12-linux-aarch64" { "cb19f3e2195c0208d90e51283c1eb325bf7e0559f03957fa048b8ad795b82186" }
        "uv-0.13.12-linux-x86_64"  { "c08c4ed6732dbf98df97084193c0bf37e377ffac7ea84be32e6ffd00e04c4b33" }
        "uv-0.13.12-macos-aarch64" { "fb57fbc82951dbe55d3d2733ec4632fc3ce7988a546cc82b998841d56fb6c2ce" }
        "uv-0.13.12-macos-x86_64"  { "bba1831de4be067c5ff526e2273f1a754f789960291759d081eddd215e5a0e73" }
        "uv-0.13.12-windows-x86_64" { "e7dda63e9ff3a853ccc9fab500cd76ee5d1d9b33565ffc51f0d29561c23e3be3" }
        default { return $null }
    }
}

# Get-ExakitUvExpectedSha256 <version> <url> - the digest the archive is
# verified against, in the order exapump uses: versions.json (only for the
# advertised version), the pinned table, then - for an explicit
# EXAKIT_UV_VERSION the kit does not pin - astral's .sha256 sidecar beside the
# archive. $null means "no digest"; the caller refuses to install.
function Get-ExakitUvExpectedSha256 {
    param([Parameter(Mandatory)][string]$Version, [Parameter(Mandatory)][string]$Url)
    $advertised = Get-ExakitVersionsPin -Path "components.uv.version"     # the kit copy's pin (SEC-13)
    if ($advertised -and $advertised -eq $Version) {
        $digest = Get-ExakitVersionsPin -Path ("components.uv.sha256." + (Get-ExakitUvPlatform).Key)
        if ($digest -and $digest -match '^[0-9a-f]{64}$') { return $digest }
    }
    $digest = Get-ExakitUvPinnedSha256 ("uv-$Version-" + (Get-ExakitUvPlatform).Key)
    if ($digest) { return $digest }
    if (-not $env:EXAKIT_UV_VERSION) { return $null }
    try {
        $sidecar = Invoke-RestMethod -Uri "$Url.sha256" -UseBasicParsing -TimeoutSec 30
        $first = ("" + $sidecar).Trim().Split(" ")[0].ToLowerInvariant()
        if ($first -match '^[0-9a-f]{64}$') { return $first }
    } catch { }
    return $null
}

# Get-ExakitUvReport - which uv the kit runs, or why it runs none:
#   Verdict ok     the first uv at or above the floor (Path, Version, Min)
#   Verdict below  only uv(s) below the floor exist; the first found is named
#   Verdict none   no uv anywhere
# Probed in the order the kit prefers: an explicit EXAKIT_UV_BIN, the kit's own
# copy, PATH, then where the old installer wrote - the kit's own first so a copy
# installed to shadow an old one elsewhere wins. Installs nothing.
function Get-ExakitUvReport {
    $min = Get-ExakitUvMinVersion
    $candidates = @()
    if ($env:EXAKIT_UV_BIN) { $candidates += $env:EXAKIT_UV_BIN }
    $candidates += (Get-ExakitUvKitBin)
    $cmd = Get-Command uv -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }
    $candidates += (Get-ExakitUvInstallerBin)
    $first = ""
    $firstVersion = ""
    foreach ($candidate in $candidates) {
        if (-not $candidate -or -not (Test-Path $candidate)) { continue }
        $version = Get-ExakitUvVersionOf $candidate
        if (-not $version) { continue }
        if ($version -eq $min -or (Test-ExakitVersionNewer -Latest $version -Current $min)) {
            return @{ Verdict = "ok"; Path = $candidate; Version = $version; Min = $min }
        }
        if (-not $first) { $first = $candidate; $firstVersion = $version }
    }
    if ($first) { return @{ Verdict = "below"; Path = $first; Version = $firstVersion; Min = $min } }
    return @{ Verdict = "none"; Path = ""; Version = ""; Min = $min }
}

# Get-ExakitUvBin - the uv the kit may run, or $null. A probe: it installs
# nothing (Install-ExakitUv does). Twin of the vetting half of exakit_ensure_uv.
function Get-ExakitUvBin {
    if ($script:UvVetted -and (Test-Path $script:UvVetted)) { $script:UvBin = $script:UvVetted; return $script:UvBin }
    $report = Get-ExakitUvReport
    if ($report.Verdict -eq "ok") {
        $script:UvBin = $report.Path
        $script:UvVetted = $report.Path
        return $script:UvBin
    }
    return $null
}

# Expand-ExakitZip - unpack a zip. Expand-Archive arrives through module
# auto-loading, which a managed machine can break (see Get-ExakitSha256); the
# .NET class behind it is part of the runtime and is the fallback.
function Expand-ExakitZip {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Destination)
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    if (Get-Command Expand-Archive -ErrorAction SilentlyContinue) {
        Expand-Archive -Path $Path -DestinationPath $Destination -Force
        return
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Path, $Destination)
}

# Install-ExakitUvPinned - download the pinned uv release archive, verify it
# against the pinned digest, unpack uv.exe and uvx.exe into the kit's bin dir.
# Fails on any miss; nothing downloaded runs before the digest matches. Twin
# of exakit_uv_install_pinned.
function Install-ExakitUvPinned {
    $version = Get-ExakitUvPinnedVersion
    $platform = Get-ExakitUvPlatform
    $asset = $platform.Asset
    $url = "https://github.com/$($script:UvRepo)/releases/download/$version/$asset"
    $expected = Get-ExakitUvExpectedSha256 -Version $version -Url $url
    # Never install a binary that could not be verified: uvx is the process the
    # AI client hands the database password to. There is no override.
    if (-not $expected) {
        Fail "No checksum is pinned for uv $version ($($platform.Key)); refusing to install an unverified uv. The kit pins components.uv in versions.json - use the advertised version, or add this release's digest there."
    }
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("exakit-uv-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $zip = Join-Path $stage $asset
    $t0 = Get-Date
    $script:ExakitActiveLabel = "Downloading uv $version"
    Info "Downloading uv $version ($asset)"
    Get-ExakitFile -Url $url -Dest $zip
    Test-ExakitSha256 -Path $zip -Expected $expected
    $unpacked = Join-Path $stage "unpacked"
    try {
        if ($platform.Exe) {
            Expand-ExakitZip -Path $zip -Destination $unpacked
        } else {
            New-Item -ItemType Directory -Force -Path $unpacked | Out-Null
            & tar -xzf $zip -C $unpacked
            if ($LASTEXITCODE -ne 0) { throw "tar exited $LASTEXITCODE" }
        }
    } catch {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Fail "The uv archive was verified but could not be unpacked ($_); nothing was installed."
    }
    # astral's Windows zip holds uv.exe, uvx.exe and uvw.exe at its root; its tarballs hold uv and uvx in a
    # uv-<target> folder.
    $inner = $unpacked
    if ($platform.Folder) { $inner = Join-Path $unpacked $platform.Folder }
    $uvExe = Join-Path $inner ("uv" + $platform.Exe)
    $uvxExe = Join-Path $inner ("uvx" + $platform.Exe)
    if (-not (Test-Path $uvExe) -or -not (Test-Path $uvxExe)) {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Fail "The uv archive does not hold uv.exe and uvx.exe as astral publishes them; nothing was installed."
    }
    New-Item -ItemType Directory -Force -Path $script:BinDir | Out-Null
    $kitUv = Get-ExakitUvKitBin
    Copy-Item -Force $uvExe $kitUv
    Copy-Item -Force $uvxExe (Join-Path $script:BinDir ("uvx" + $platform.Exe))
    if (-not $platform.Exe) { & chmod +x $kitUv (Join-Path $script:BinDir "uvx") }
    Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
    # The binary that landed must be the version that was pinned: a checksum
    # proves the bytes, this proves they run and say what the pin says. A
    # freshly written executable can be held by a virus scanner for a while
    # (see Test-ExakitBinaryNotRunnableYet in exapump.ps1), so the probe waits
    # it out rather than failing on the first "Access is denied".
    $budget = 180
    if ($env:EXAKIT_UV_READY_TIMEOUT) { $budget = [int]$env:EXAKIT_UV_READY_TIMEOUT }
    $have = ""
    $said = $false
    while ($true) {
        $have = Get-ExakitUvVersionOf $kitUv
        if ($have) { break }
        if (((Get-Date) - $t0).TotalSeconds -ge $budget) { break }
        if (-not $said) { Info "The new uv cannot start yet (a virus scanner may still hold it) - waiting up to ${budget}s"; $said = $true }
        Start-Sleep -Seconds 5
    }
    if ($have -ne $version) {
        Fail "uv was downloaded and verified but reports '$have' instead of $version, so it is not trusted. See exakit logs setup."
    }
    Confirm-ExakitOnPath $script:BinDir
    OkStep "uv $version installed to $(Get-ExakitTilde $kitUv), verified ($([int]((Get-Date) - $t0).TotalSeconds)s)"
    return $kitUv
}

# Set-ExakitUvManifest - what the kit uses, written down for `exakit version`
# and for the MCP config writer (components.mcp_server.uv_path is where it
# reads the uv to derive uvx from). Best-effort: there may be no manifest yet.
function Set-ExakitUvManifest {
    if (-not (Test-Path $script:ManifestPath)) { return }
    if (-not $script:UvBin -or -not (Test-Path $script:UvBin)) { return }
    try {
        Set-ExakitManifestValue "components.uv.path" $script:UvBin
        $version = Get-ExakitUvVersionOf $script:UvBin
        if ($version) { Set-ExakitManifestValue "components.uv.version" $version }
        Set-ExakitManifestValue "components.uv.managed" ($script:UvBin -eq (Get-ExakitUvKitBin))
        # This process installed it: the receipt that makes it the kit's, so
        # `exakit update` keeps managing it (audit UPG-06). Twin of
        # exakit_uv_record_manifest.
        if ($script:UvKitInstalled -and $script:UvBin -eq (Get-ExakitUvKitBin)) { Set-ExakitComponentOwnership 'uv' 'kit' $script:UvBin }
    } catch { }
}

# Install-ExakitUv - a uv the kit may run, installing the pinned release when
# the machine offers none at or above the floor. Returns its path; Fails when
# it cannot be installed. Every uv user in the kit resolves through here.
function Install-ExakitUv {
    $existing = Get-ExakitUvBin
    if ($existing) { return $existing }
    $report = Get-ExakitUvReport
    if ($report.Verdict -eq "below") {
        Warn2 "uv $($report.Version) at $($report.Path) is below the minimum $($report.Min) the kit will run (its CA store trusts a compromised root) - it is left alone; the kit installs its own uv"
    } else {
        Info "Installing uv (the Python tool runner), pinned and verified"
    }
    $bin = Install-ExakitUvPinned
    $script:UvBin = $bin
    $script:UvVetted = $bin
    $script:UvKitInstalled = $true
    Set-ExakitUvManifest
    return $bin
}

# Get-ExakitUvUvx - the uvx.exe beside the uv the kit uses, or $null. This is
# the command the AI client configs are pointed at, so a client never launches
# a uvx the kit itself refused.
function Get-ExakitUvUvx {
    $bin = Get-ExakitUvBin
    if (-not $bin) { return $null }
    $uvx = Join-Path (Split-Path $bin -Parent) ("uvx" + (Get-ExakitUvPlatform).Exe)
    if (Test-Path $uvx) { return $uvx }
    return $null
}

# Update-ExakitUv - the `exakit update uv` arm. Reached by the dispatcher only
# when the installed uv differs from the advertised one and is not ahead of
# it. Twin of exakit_uv_update.
function Update-ExakitUv {
    $report = Get-ExakitUvReport
    $want = Get-ExakitComponentAvailable "uv"
    if (-not $want) { $want = Get-ExakitUvPinnedVersion }
    $kitUv = Get-ExakitUvKitBin
    switch ($report.Verdict) {
        "ok" {
            if ($report.Path -ne $kitUv) {
                # Theirs, and safe to run: the kit does not replace a tool the
                # user installed.
                Ok "uv $($report.Version) at $(Get-ExakitTilde $report.Path) is yours and at or above the minimum $($report.Min) - leaving it (upgrade it yourself to $want with its own tooling, e.g. uv self update)"
                return
            }
            if ($report.Version -eq $want) { Ok "uv is already current ($($report.Version))"; return }
            Info "uv $($report.Version) at $(Get-ExakitTilde $report.Path) is the kit's own copy; this kit ships $want - replacing it"
        }
        "below" {
            Warn2 "uv $($report.Version) at $(Get-ExakitTilde $report.Path) is below the minimum $($report.Min) the kit will run - leaving it alone and installing the kit's own uv $want"
        }
        default { Info "Installing uv $want (the Python tool runner), pinned and verified" }
    }
    $bin = Install-ExakitUvPinned
    $script:UvBin = $bin
    $script:UvVetted = $bin
    $script:UvKitInstalled = $true
    Set-ExakitUvManifest
    $installed = Get-ExakitUvVersionOf $bin
    if (-not $installed) { $installed = $want }
    Set-ExakitManifestValue "desired.uv" $installed
    # The AI clients launch uvx by absolute path, so a kit copy that just
    # landed beside an old uv elsewhere has to be written into their configs.
    # mcp.ps1 owns that; it may be absent from a kit copy built without it.
    if (Get-Command Set-McpClientsToKitUv -ErrorAction SilentlyContinue) { Set-McpClientsToKitUv | Out-Null }
}

function Assert-ExakitPython {
    if (Test-ExakitSystemPython) { return }
    if (-not (Install-ExakitUv)) { Fail "A Python runtime is required, and the automatic uv bootstrap failed." }
}

# Invoke-ExakitPython <script-text> <args...> - runs Python via the system
# interpreter if present, otherwise via a uv-managed one. Returns stdout as a
# single string; throws on a non-zero exit so callers can Fail() with context.
function Invoke-ExakitPython {
    param([Parameter(Mandatory)][string]$Script, [Parameter(ValueFromRemainingArguments)]$PyArgs)
    $tmp = [System.IO.Path]::GetTempFileName() + ".py"
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        Set-Content -Path $tmp -Value $Script -Encoding UTF8
        # Under the module-global $ErrorActionPreference = 'Stop', 2>&1 turns
        # the interpreter's FIRST stderr write into a terminating error that
        # tears the pipeline down - killing Python mid-run and surfacing only
        # that first line instead of the intended "Python exited with code N"
        # diagnostic. A script that merely warns on stderr while succeeding
        # would abort the caller outright. 'Continue' captures the full
        # output; the exit-code check below stays the real failure signal.
        # Same fix as Invoke-Exapump / Invoke-ExakitLogged.
        $ErrorActionPreference = "Continue"
        if (Test-ExakitSystemPython) {
            $out = & python $tmp @PyArgs 2>&1
        } else {
            $uv = Install-ExakitUv
            $out = & $uv run --python $script:ManagedPythonVersion --no-project python $tmp @PyArgs 2>&1
        }
        $code = $LASTEXITCODE
        $ErrorActionPreference = $previousErrorActionPreference
        if ($code -ne 0) { throw "Python exited with code ${code}: $out" }
        return ($out -join "`n")
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
        Remove-Item -Force $tmp -ErrorAction SilentlyContinue
    }
}

# Invoke-ExakitPythonFile - run a kit Python file with arguments. Captured
# (stdout lines in .Lines, stderr to the log) unless -Live, which streams to
# the console. An EMPTY argument must never be passed: Windows PowerShell 5.1
# drops it on the way to a native command, and the option before it then eats
# the next one. Callers add optional options only when they have a value.
function Invoke-ExakitPythonFile {
    param([Parameter(Mandatory)][string]$Path, [string[]]$Arguments = @(), [switch]$Live)
    $prefix = @()
    if (Test-ExakitSystemPython) {
        $exe = "python"
    } else {
        $exe = Install-ExakitUv
        $prefix = @("run", "--python", $script:ManagedPythonVersion, "--no-project", "python")
    }
    $all = @($prefix) + @($Path) + @($Arguments)
    $errFile = [System.IO.Path]::GetTempFileName()
    $previous = $ErrorActionPreference
    $lines = @()
    try {
        # 'Continue': under the module-global 'Stop', a native command's stderr
        # write becomes a terminating error. Same reason as Invoke-ExakitPython.
        $ErrorActionPreference = "Continue"
        if ($Live) {
            & $exe @all 2> $errFile | Out-Host
        } else {
            $lines = @(& $exe @all 2> $errFile)
        }
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    try {
        foreach ($errLine in @(Get-Content -LiteralPath $errFile -ErrorAction SilentlyContinue)) {
            if ("$errLine".Trim()) { Write-ExakitLog "PY" "$errLine" }
        }
    } catch { }
    Remove-Item -Force -LiteralPath $errFile -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Code = $code; Lines = @($lines | ForEach-Object { "$_" }) }
}

# ---------------------------------------------------------------------------
# Manifest (native PowerShell JSON, no Python dependency for read/write)
# ---------------------------------------------------------------------------
function Initialize-ExakitManifest {
    # The home the skills tell an agent to write into, created with the home
    # itself rather than left for the agent to invent. Cheap, idempotent, and it
    # runs on every install AND every re-run, so an older install grows the
    # directory the moment the installer touches it again.
    New-Item -ItemType Directory -Force -Path $script:WorkflowsDir -ErrorAction SilentlyContinue | Out-Null
    if (Test-Path $script:ManifestPath) {
        try {
            Get-Content $script:ManifestPath -Raw | ConvertFrom-Json | Out-Null
            return
        } catch {
            Warn2 "The install manifest is corrupted (interrupted run?) - rebuilding it; existing components will be re-detected"
            Move-Item -Force $script:ManifestPath "$script:ManifestPath.corrupt-$(Get-Date -Format 'yyyyMMddHHmmss')"
        }
    }
    $doc = [pscustomobject]@{
        manifest_version = 1
        kit_level        = 1
        installed_at     = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        os               = "windows"
        arch             = $env:PROCESSOR_ARCHITECTURE
        runtime          = [pscustomobject]@{}
        components       = [pscustomobject]@{}
        data             = [pscustomobject]@{ loaded = $false }
        steps_completed  = @()
        log_dir          = $script:LogDir
    }
    Save-ExakitManifest $doc
}

function Read-ExakitManifest {
    if (-not (Test-Path $script:ManifestPath)) { return $null }
    return (Get-Content $script:ManifestPath -Raw | ConvertFrom-Json)
}

# Atomic write: an interrupted run must never leave a truncated manifest.
# Enter-ExakitManifestLock / Exit-ExakitManifestLock - twin of _exakit_locked in
# common.sh. A read-modify-write with no lock silently discards concurrent
# updates: measured on the bash side, 17 of 20 parallel writes were lost and
# every one of 30 rounds lost at least one. Two kit processes at once is not
# hypothetical - `exakit start` brings up the database and every service,
# autostart can fire one at boot while another runs, and an agent may issue two
# commands in parallel. FileShare::None is the exclusive-open equivalent of
# flock; a lock we cannot take must not fail an install, so we proceed unlocked
# rather than abort.
function Enter-ExakitManifestLock {
    $lockPath = "$script:ManifestPath.lock"
    for ($attempt = 0; $attempt -lt 200; $attempt++) {
        try {
            return [System.IO.File]::Open($lockPath,
                [System.IO.FileMode]::OpenOrCreate,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None)
        } catch {
            Start-Sleep -Milliseconds 25
        }
    }
    return $null
}

function Exit-ExakitManifestLock($Handle) {
    if ($null -ne $Handle) { try { $Handle.Close() } catch { } }
}

function Save-ExakitManifest($Manifest) {
    # Unique temp name, not a shared "<path>.tmp": two writers sharing one can
    # interleave inside it, and the loser's move can publish a half-written file.
    $tmp = "$script:ManifestPath." + [System.Guid]::NewGuid().ToString("N") + ".tmp"
    try {
        # WriteAllText with a BOM-less UTF-8 encoder, NOT Set-Content. On
        # PowerShell 5.1 Set-Content with no -Encoding writes the ANSI code page,
        # so a manifest holding a path such as C:\Users\Mueller\... landed on
        # disk as CP1252 bytes - and mcp/runtime/filesystem.py opens the manifest
        # with encoding="utf-8", so every MCP read of it then raised. `-Encoding
        # UTF8` is not the fix either: on 5.1 that emits a BOM, which a strict
        # JSON parser rejects. Set-ExakitCredential writes the same way, and the
        # bash side is immune because json.dump ASCII-escapes everything.
        $json = $Manifest | ConvertTo-Json -Depth 12
        [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        # Retried: with a reader holding the manifest open (an agent polling
        # `exakit status` during the install), Windows keeps the old name alive
        # until that handle closes, and a single Move-Item fails with "Cannot
        # create a file when that file already exists" - which aborted a
        # dataset load whose rows were all in.
        for ($attempt = 1; $attempt -le 6; $attempt++) {
            try {
                Move-Item -Force $tmp $script:ManifestPath -ErrorAction Stop
                break
            } catch {
                if ($attempt -eq 6) { throw }
                Start-Sleep -Milliseconds (50 * $attempt)
            }
        }
    } catch {
        if (Test-Path $tmp) { Remove-Item -Force -ErrorAction SilentlyContinue $tmp }
        throw
    }
    try { Protect-ExakitFile $script:ManifestPath } catch { }
}

function Get-ManifestValue {
    param($Manifest, [Parameter(Mandatory)][string]$Path)
    $node = $Manifest
    foreach ($part in ($Path -split '\.')) {
        if ($null -eq $node) { return $null }
        $prop = $node.PSObject.Properties[$part]
        if ($null -eq $prop) { return $null }
        $node = $prop.Value
    }
    return $node
}

function Set-ManifestValue {
    param($Manifest, [Parameter(Mandatory)][string]$Path, $Value)
    $parts = $Path -split '\.'
    $node = $Manifest
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        $part = $parts[$i]
        $prop = $node.PSObject.Properties[$part]
        if ($null -eq $prop -or $null -eq $prop.Value) {
            $child = [pscustomobject]@{}
            $node | Add-Member -NotePropertyName $part -NotePropertyValue $child -Force
            $node = $child
        } else {
            $node = $prop.Value
        }
    }
    $node | Add-Member -NotePropertyName $parts[-1] -NotePropertyValue $Value -Force
}

# manifest_get equivalent: reads from disk fresh every call, like bash.
# The manifest was read and parsed from disk for every key asked: a screen asks
# dozens. The parsed copy is kept for these read lookups and taken again when
# the file's write time or length differs - so a write by this process or any
# other is seen on the next ask. Read-ExakitManifest itself is unchanged: the
# callers that modify what it returns always get their own copy.
$script:ExakitManifestReadCache = $null
$script:ExakitManifestReadStamp = ""
function Get-ExakitManifestValue {
    param([Parameter(Mandatory)][string]$Path)
    $doc = $null
    $stamp = ""
    try {
        $item = Get-Item -LiteralPath $script:ManifestPath -ErrorAction Stop
        $stamp = "" + $item.LastWriteTimeUtc.Ticks + ":" + $item.Length
    } catch { $stamp = "" }
    if ($stamp -and $stamp -eq $script:ExakitManifestReadStamp -and $null -ne $script:ExakitManifestReadCache) {
        $doc = $script:ExakitManifestReadCache
    } else {
        $doc = Read-ExakitManifest
        if ($stamp -and $null -ne $doc) {
            $script:ExakitManifestReadCache = $doc
            $script:ExakitManifestReadStamp = $stamp
        } else {
            $script:ExakitManifestReadCache = $null
            $script:ExakitManifestReadStamp = ""
        }
    }
    if ($null -eq $doc) { return $null }
    return (Get-ManifestValue -Manifest $doc -Path $Path)
}

# ConvertFrom-ExakitJsonRows <text> - exapump's `--format json` rows, one row
# object at a time. PowerShell 5.1's ConvertFrom-Json hands a JSON array back as
# ONE pipeline object; wrapped in @() that became a one-element array holding the
# array, and ConvertTo-Json then wrote {"rows":[{"value":[...],"Count":8}]} - the
# documented {"rows":[...]} shape was never what Windows agents received.
# Callers collect with @(ConvertFrom-ExakitJsonRows $text).
function ConvertFrom-ExakitJsonRows {
    param([string]$Text)
    if (-not "$Text".Trim()) { return }
    $parsed = $null
    try { $parsed = "$Text" | ConvertFrom-Json } catch { return }
    foreach ($row in @($parsed)) { if ($null -ne $row) { Write-Output $row } }
}

# manifest_set equivalent: reads, mutates, writes atomically, every call.
function Set-ExakitManifestValue {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Value)
    # The lock has to span read AND write, or a concurrent writer reads the same
    # document and the last save wins.
    $lock = Enter-ExakitManifestLock
    try {
        $doc = Read-ExakitManifest
        if ($null -eq $doc) { Fail "Failed to update manifest ($Path): no manifest at $script:ManifestPath" }
        Set-ManifestValue -Manifest $doc -Path $Path -Value $Value
        Save-ExakitManifest $doc
    } finally {
        Exit-ExakitManifestLock $lock
    }
}

# Remove a key (and everything under it) from the manifest. Silent when the
# key is already absent; a partial uninstall must not fail over bookkeeping.
# Twin of manifest_del in common.sh.
function Remove-ExakitManifestValue {
    param([Parameter(Mandatory)][string]$Path)
    # The lock has to span read AND write, for the reason Set-ExakitManifestValue
    # spells out: a concurrent writer reads the same document and the last save
    # wins, silently discarding this one. The bash twin (manifest_del) takes it
    # too; this writer was simply missed.
    $lock = Enter-ExakitManifestLock
    try {
        $doc = Read-ExakitManifest
        if ($null -eq $doc) { return }
        $parts = $Path -split "\."
        $node = $doc
        foreach ($part in $parts[0..($parts.Count - 2)]) {
            if ($node.PSObject.Properties[$part]) { $node = $node.$part } else { return }
        }
        if ($node.PSObject.Properties[$parts[-1]]) {
            $node.PSObject.Properties.Remove($parts[-1])
            Save-ExakitManifest $doc
        }
    } finally {
        Exit-ExakitManifestLock $lock
    }
}

# ---------------------------------------------------------------------------
# The database's TLS certificate pin (audit SEC-14). Twin of the "TLS
# certificate pin" section of common.sh, which explains it: the database's
# certificate is self-signed, so the kit records its fingerprint ONCE, trust on
# first use, when it has itself just deployed or started its own database
# (runtime.tls_fingerprint, runtime.tls_fingerprint_at), and every client it
# builds pins it - exapump (certificate_fingerprint), pyexasol (dsn
# host/<fp>:port) and the MCP server's EXA_DSN. Nothing recorded = exactly the
# old behaviour; a recorded pin is never silently replaced. The live value
# comes from setup/lib/tls_pin.py, the one implementation both shells call.
# ---------------------------------------------------------------------------
$script:ExakitTlsPinScript = Join-Path $PSScriptRoot "tls_pin.py"

# Get-ExakitTlsFingerprint - the recorded pin (lowercase hex SHA-256 of the DER
# certificate), or "" when none is. A value that is not 64 hex digits is not a
# pin: the clients would refuse every connection with it.
function Get-ExakitTlsFingerprint {
    $value = "" + (Get-ExakitManifestValue "runtime.tls_fingerprint")
    if ($value -cmatch '^[0-9a-f]{64}$') { return $value }
    return ""
}

# Get-ExakitTlsPinnedAt - when the pin was recorded, as written (UTC ISO 8601),
# or "". pwsh 7's ConvertFrom-Json turns an ISO timestamp into a [datetime],
# which would print in the local culture; Windows PowerShell 5.1 keeps the text.
function Get-ExakitTlsPinnedAt {
    $value = Get-ExakitManifestValue "runtime.tls_fingerprint_at"
    if ($value -is [datetime]) {
        return $value.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ", [System.Globalization.CultureInfo]::InvariantCulture)
    }
    return "" + $value
}

# Get-ExakitTlsLiveFingerprint - what the port serves now, or "" (reason in the
# log) when nothing answers TLS there. Never installs a Python to find out.
function Get-ExakitTlsLiveFingerprint {
    param([string]$DbHost, [string]$Port, [int]$TimeoutSeconds = 10)
    if (-not $DbHost -or -not $Port -or -not (Test-Path $script:ExakitTlsPinScript)) { return "" }
    $previous = $ErrorActionPreference
    try {
        # A native command's stderr must not become a terminating error here;
        # the exit code is the answer. Same rule as Invoke-ExakitPython.
        $ErrorActionPreference = "Continue"
        $pinArgs = @($script:ExakitTlsPinScript, "fingerprint", $DbHost, "$Port", "--timeout", "$TimeoutSeconds")
        if (Test-ExakitSystemPython) {
            $out = & python @pinArgs 2>$null
        } else {
            $uv = Get-ExakitUvBin
            if (-not $uv) { return "" }
            $out = & $uv run --python $script:ManagedPythonVersion --no-project python @pinArgs 2>$null
        }
        if ($LASTEXITCODE -ne 0) {
            Write-ExakitLog "INFO" "TLS pin: nothing answered TLS on ${DbHost}:${Port}"
            return ""
        }
        $text = ("" + (@($out) | Select-Object -Last 1)).Trim()
        if ($text -cmatch '^[0-9a-f]{64}$') { return $text }
        return ""
    } catch {
        return ""
    } finally {
        $ErrorActionPreference = $previous
    }
}

# Get-ExakitTlsDiskFingerprint - the fingerprint of the certificate the kit's
# own deployment keeps on disk (<runtime.deployment_dir>/local/runtime/exa/
# certificates/fullchain.pem, the directory the database mounts as /exa: its
# first certificate, the server's own), or "" when it cannot be read. The same
# value as tls_pin.py file-fingerprint: SHA-256 of the DER form, lowercase hex.
# Twin of exakit_tls_disk_fingerprint.
function Get-ExakitTlsDiskFingerprint {
    $dir = "" + (Get-ExakitManifestValue "runtime.deployment_dir")
    if (-not $dir) { return "" }
    $dir = (Resolve-PersonalDeployDir -Path $dir -Recorded).Dir
    try {
        $pem = [System.IO.Path]::Combine($dir, "local", "runtime", "exa", "certificates", "fullchain.pem")
        if (-not (Test-Path -LiteralPath $pem -PathType Leaf)) { return "" }
        $match = [regex]::Match([System.IO.File]::ReadAllText($pem), '-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+?)-----END CERTIFICATE-----')
        if (-not $match.Success) { return "" }
        $der = [Convert]::FromBase64String(($match.Groups[1].Value -replace '\s', ''))
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = $sha.ComputeHash($der) } finally { $sha.Dispose() }
        return (-join @($hash | ForEach-Object { $_.ToString("x2") }))
    } catch {
        return ""
    }
}

# Test-ExakitTlsWrongDatabase <pinned> <live> - $true when the port serves a
# certificate that is not the pinned one WHILE the deployment's certificate on
# disk still is: the database answering is not the user's (a container that
# came up before its /exa mount, on an empty directory, and made a fresh
# database). Re-pinning would trust that empty database; a restart brings the
# real one back. $false otherwise, and whenever the disk cannot be read, so a
# real redeploy (its certificate on disk changed too) reads as before. Twin of
# exakit_tls_wrong_database.
function Test-ExakitTlsWrongDatabase([string]$Pinned, [string]$Live) {
    if (-not $Pinned -or -not $Live -or $Pinned -eq $Live) { return $false }
    $disk = Get-ExakitTlsDiskFingerprint
    if (-not $disk) { return $false }
    return ($disk -eq $Pinned)
}

# Split-ExakitDsn <host:port> - @(host, port), the host without a pin.
function Split-ExakitDsn([string]$Dsn) {
    $index = "$Dsn".LastIndexOf(":")
    if ($index -lt 1) { return @("", "") }
    return @($Dsn.Substring(0, $index).Split("/")[0], $Dsn.Substring($index + 1))
}

# Get-ExakitPinnedDsn [dsn] - the DSN every kit-built pyexasol connection and
# the MCP server use: host/<fp>:port when a pin is recorded, the DSN unchanged
# otherwise. Defaults to runtime.dsn. (tls_pin.py's pinned_dsn, in one line.)
function Get-ExakitPinnedDsn {
    param([string]$Dsn = "")
    if (-not $Dsn) { $Dsn = "" + (Get-ExakitManifestValue "runtime.dsn") }
    $fp = Get-ExakitTlsFingerprint
    if (-not $fp -or -not $Dsn) { return $Dsn }
    $parts = Split-ExakitDsn $Dsn
    if (-not $parts[0]) { return $Dsn }
    return "$($parts[0])/${fp}:$($parts[1])"
}

# Register-ExakitTlsPin [-Replace] - trust on first use: record what the
# database port serves, ONLY when nothing is recorded yet - or, with -Replace,
# when the kit has itself just deployed a new database. $true when the pin
# changed (the clients holding the old value must then be rewritten). Never
# fatal, never silent. Twin of exakit_tls_record.
function Register-ExakitTlsPin {
    param([switch]$Replace)
    $old = Get-ExakitTlsFingerprint
    if ($old -and -not $Replace) { return $false }
    $dsn = "" + (Get-ExakitManifestValue "runtime.dsn")
    if (-not $dsn) { return $false }
    $parts = Split-ExakitDsn $dsn
    $live = Get-ExakitTlsLiveFingerprint -DbHost $parts[0] -Port $parts[1] -TimeoutSeconds 10
    if (-not $live) {
        Write-ExakitLog "INFO" "TLS pin: not recorded - nothing answered TLS on $dsn"
        return $false
    }
    if ($live -eq $old) { return $false }
    Set-ExakitManifestValue "runtime.tls_fingerprint" $live | Out-Null
    Set-ExakitManifestValue "runtime.tls_fingerprint_at" ((Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")) | Out-Null
    if ($old) {
        Write-ExakitLog "INFO" "TLS pin: replaced for the new deployment ($old -> $live)"
        Info "Pinned the new database's TLS certificate (SHA-256 $($live.Substring(0, 16))...)"
    } else {
        Write-ExakitLog "INFO" "TLS pin: recorded $live (trust on first use)"
    }
    return $true
}

# Update-ExakitTlsPinnedClients [-ProfileOnly] - after a pin was (re)recorded,
# rewrite the clients that hold it so they all agree: the kit's exapump profile.
# The AI clients' MCP entries hold no DSN - they name the launcher's MCP server
# beside the database - so there is nothing in them to rewrite. -ProfileOnly
# is kept for callers that ask for the profile alone. Twin of
# exakit_tls_rewrite_clients.
function Update-ExakitTlsPinnedClients {
    param([switch]$ProfileOnly)
    $pwFile = "" + (Get-ExakitManifestValue "runtime.password_file")
    if ((Get-ExakitManifestValue "components.exapump.profile") -and $pwFile -and (Test-Path $pwFile) -and
        (Get-Command New-ExapumpProfile -ErrorAction SilentlyContinue)) {
        try { New-ExapumpProfile | Out-Null } catch { Warn2 "Could not rewrite the exapump profile with the pin. Finish it with: exakit update exapump" }
    }
}

# Confirm-ExakitTlsPinned [-ProfileOnly] - the lazy half of trust on first use,
# for an install made before the pin existed: the first kit command that
# already needs the database up (exakit start, mcp-setup, update) records it
# and rewrites the clients that hold the old settings - only while the
# launcher reports ITS deployment running. A recorded pin is left alone. Twin
# of exakit_tls_ensure_pinned.
function Confirm-ExakitTlsPinned {
    param([switch]$ProfileOnly)
    if (Get-ExakitTlsFingerprint) { return }
    if ((Get-RuntimeType) -ne "personal") { return }
    if (-not (Get-Command Test-PersonalDeploymentRunning -ErrorAction SilentlyContinue)) { return }
    if (-not (Test-PersonalDeploymentRunning)) { return }
    if (Register-ExakitTlsPin) { Update-ExakitTlsPinnedClients -ProfileOnly:$ProfileOnly }
}

# Drop a step flag so a re-run of the installer reinstalls what a partial
# uninstall removed. Twin of exakit_unmark_step in common.sh.
function Remove-ExakitStepDone {
    param([Parameter(Mandatory)][string]$Step)
    $doc = Read-ExakitManifest
    if ($null -eq $doc) { return }
    $steps = Get-ManifestValue -Manifest $doc -Path "steps_completed"
    $changed = $false
    if ($null -ne $steps) {
        $remaining = @([array]$steps | Where-Object { $_ -ne $Step })
        Set-ManifestValue -Manifest $doc -Path "steps_completed" -Value $remaining
        $changed = $true
    }
    # An unmarked step starts over, so a refusal booked for it before is
    # history: it must not speak again now that the step reads as missing.
    # Twin of exakit_unmark_step.
    $soft = Get-ManifestValue -Manifest $doc -Path "install.soft_failures"
    if ($null -ne $soft -and $soft.PSObject.Properties[$Step]) {
        $soft.PSObject.Properties.Remove($Step)
        $changed = $true
    }
    if ($changed) { Save-ExakitManifest $doc }
}

# ---------------------------------------------------------------------------
# Versions manifest (versions.json)
# ---------------------------------------------------------------------------
# Twin of the exakit_versions_* set in setup/lib/common.sh. One document answers
# one question: "which version of each Component is the current tested set?".
# Maintainers edit it via pull request; clients read it. Nothing here may ever
# fail a command - every reader degrades along the chain
#
#   fresh fetch -> cached copy (any age) -> copy baked into the kit -> the
#   *Fallback variables above
#
# so an offline machine, a rate-limited network, or a hand-mangled cache all end
# up with a usable answer instead of an error. JSON is read natively here, so
# the bash side's no-Python fallback has no counterpart.

# Test-ExakitVersionsDoc - the gate every document passes before it is trusted.
# Returns 0 when the document can be used, 2 when it parses but announces a
# newer schema (the caller can hint at updating the kit), 1 otherwise.
# Rejects any version or digest outside the safe charset: advertised versions
# are interpolated into download URLs and command lines.
function Test-ExakitVersionsDoc {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { return 1 }
    try {
        $raw = Get-Content $Path -Raw -ErrorAction Stop
        if (-not $raw -or -not $raw.Trim()) { return 1 }
        $doc = $raw | ConvertFrom-Json
    } catch {
        Write-ExakitLog "WARN" "versions manifest did not parse ($Path)"
        return 1
    }
    if ($null -eq $doc -or $doc -is [System.Array] -or -not ($doc -is [System.Management.Automation.PSCustomObject])) { return 1 }
    $announced = Get-ManifestValue -Manifest $doc -Path "schema_version"
    if ($announced -ne $script:VersionsSchema) {
        if ($announced -is [int] -or $announced -is [long]) {
            if ($announced -gt $script:VersionsSchema) {
                $script:VersionsSchemaAhead = $true
                return 2
            }
        }
        return 1
    }
    $blocks = @()
    $kit = Get-ManifestValue -Manifest $doc -Path "kit"
    if ($null -eq $kit) { return 1 }
    $blocks += , $kit
    $components = Get-ManifestValue -Manifest $doc -Path "components"
    if ($null -eq $components -or $components.PSObject.Properties.Count -eq 0) { return 1 }
    foreach ($prop in $components.PSObject.Properties) { $blocks += , $prop.Value }
    # Optional and additive: absent until the first Kit 2 assets ship.
    $kit2 = Get-ManifestValue -Manifest $doc -Path "kit2"
    if ($null -ne $kit2) { $blocks += , $kit2 }

    foreach ($block in $blocks) {
        if ($null -eq $block -or -not ($block -is [System.Management.Automation.PSCustomObject])) { return 1 }
        $version = Get-ManifestValue -Manifest $block -Path "version"
        if (-not ($version -is [string]) -or $version -notmatch '^[A-Za-z0-9._+-]+\z') { return 1 }
        $minKit = Get-ManifestValue -Manifest $block -Path "min_kit_version"
        if ($null -ne $minKit) {
            if (-not ($minKit -is [string]) -or $minKit -notmatch '^[A-Za-z0-9._+-]+\z') { return 1 }
        }
        $digests = Get-ManifestValue -Manifest $block -Path "sha256"
        if ($null -ne $digests) {
            if (-not ($digests -is [System.Management.Automation.PSCustomObject]) -or $digests.PSObject.Properties.Count -eq 0) { return 1 }
            foreach ($digest in $digests.PSObject.Properties) {
                if (-not ($digest.Value -is [string]) -or $digest.Value -notmatch '^[0-9a-f]{64}$') { return 1 }
            }
        }
    }
    $personalS3 = Get-ManifestValue -Manifest $doc -Path "components.personal.s3"
    if ($null -ne $personalS3) {
        if (-not ($personalS3 -is [System.Management.Automation.PSCustomObject])) { return 1 }
        $base = Get-ManifestValue -Manifest $personalS3 -Path "base_url"
        if (-not ($base -is [string]) -or $base -notmatch '^https://\S+$') { return 1 }
        $pins = Get-ManifestValue -Manifest $personalS3 -Path "sha256"
        if (-not ($pins -is [System.Management.Automation.PSCustomObject])) { return 1 }
        $platforms = @($pins.PSObject.Properties.Name | Sort-Object)
        $expected = @("linux-arm64", "linux-x86_64", "macos-arm64", "macos-x86_64", "windows-x86_64")
        if ((@($platforms) -join ',') -ne ($expected -join ',')) { return 1 }
        foreach ($pin in $pins.PSObject.Properties) {
            if (-not ($pin.Value -is [string]) -or $pin.Value -notmatch '^[0-9a-f]{64}$') { return 1 }
        }
    }
    return 0
}

# The copy that shipped inside the installed kit: the last stop before the
# compiled-in fallbacks, and what makes an offline machine still agree with the
# release it installed.
function Get-ExakitVersionsBakedPath {
    $root = Get-ExakitRepoRoot
    if (-not $root) { return $null }
    $path = Join-Path $root "versions.json"
    if (-not (Test-Path $path)) { return $null }
    return $path
}

# Format-ExakitLocalTime <utc-iso> - a manifest timestamp rendered for a human:
# "May 3, 2026 at 5:30 PM", in the machine's own timezone. The manifest keeps UTC
# ISO 8601 (machine-readable state must not move); only the display changes.
# Falls back to the raw value, because an awkward timestamp beats none at all.
# Twin of exakit_format_local_time in setup/lib/common.sh. InvariantCulture keeps
# the month names identical to the bash side on a non-English Windows.
function Format-ExakitLocalTime {
    param([string]$Utc)
    if (-not $Utc) { return "" }
    try {
        $culture = [System.Globalization.CultureInfo]::InvariantCulture
        $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor `
                  [System.Globalization.DateTimeStyles]::AssumeUniversal
        $parsed = [datetime]::ParseExact($Utc.Trim(), "yyyy-MM-ddTHH:mm:ssZ", $culture, $styles)
        $local = $parsed.ToLocalTime()
        return ($local.ToString("MMMM d, yyyy", $culture) + " at " + $local.ToString("h:mm tt", $culture))
    } catch {
        return $Utc
    }
}

# Format-ExakitManifestDate - "2026-07-29" becomes "July 29, 2026".
#
# The twin of the bash exakit_format_manifest_date, and deliberately NOT built on
# Format-ExakitLocalTime: the manifest's "updated" is a calendar date, not an
# instant, so converting it to local time would render the day before on any
# machine west of UTC. ParseExact with no timezone styles keeps the date as
# written. Anything not of that shape is passed through untouched.
function Format-ExakitManifestDate {
    param([string]$Date)
    if (-not $Date) { return "" }
    try {
        $culture = [System.Globalization.CultureInfo]::InvariantCulture
        $parsed = [datetime]::ParseExact($Date.Trim(), "yyyy-MM-dd", $culture,
                                        [System.Globalization.DateTimeStyles]::None)
        return $parsed.ToString("MMMM d, yyyy", $culture)
    } catch {
        return $Date
    }
}

# Invoke-ExakitSoftStep - run one component's install without letting it end the
# run. The twin of bash exakit_soft_step, and there for the same reason: the
# component installers Fail() on error, and a broken exapump used to stop setup
# before the exakit command existed, leaving a deployed database with nothing to
# repair it.
$script:ExakitSoftFailed = [ordered]@{}

# The reason the step now running gave up, set by Fail() and by the soft-miss
# reporters that return $false instead of throwing (Write-PyexasolNotInstalled).
# The twin of the bash failure note; a single process needs no file for it.
$script:ExakitLastFailureReason = ""

function Set-ExakitFailureReason {
    param([string]$Reason)
    $script:ExakitLastFailureReason = $Reason
}

function Get-ExakitFailureReason {
    $reason = $script:ExakitLastFailureReason
    $script:ExakitLastFailureReason = ""
    return $reason
}

# Get-ExakitReasonSummary - one informative line out of a multi-line error.
#
# The note file's line 1 is the reason and every reader takes it, so a reason
# that spans lines has to be collapsed. It used to be collapsed by keeping
# line 1, and line 1 of a Python traceback is "Traceback (most recent call
# last):" - pure boilerplate. A real crash was therefore recorded, in the log
# AND in last_failure where it persists across every later status --json, as a
# sentence naming nothing. The cause could not be recovered from the kit's own
# log at all; it had to be reproduced by hand.
#
# A header line ends in a colon and the message follows it, so in that shape
# the LAST line is the informative one. Anything else keeps line 1, which is
# where PowerShell and shell errors put their message.
function Get-ExakitReasonSummary {
    param([AllowEmptyString()][string]$Reason)
    if (-not $Reason) { return "" }
    $lines = @(($Reason -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($lines.Count -eq 0) { return "" }
    if ($lines.Count -eq 1) { return $lines[0] }
    $summary = $lines[0]
    if ($lines[0].EndsWith(":")) { $summary = $lines[-1] }
    return "$summary (see the log for the full text)"
}

# Write-ExakitFailureNote / Read-ExakitFailureNote - the reason an install died,
# on disk, for the NEXT process to find. Twin of exakit_note_failure and the
# .last-failure reader in setup/exakit.
#
# Bash records this in a file, so `exakit status --json` can answer last_failure
# / last_failure_at afterwards. PowerShell recorded it only in a script variable,
# which dies with the process - so on Windows nothing survived to say why an
# install stopped, and the one command an agent runs next answered as though
# nothing had happened.
#
# Line 1 is the reason, byte for byte, because every reader takes the first line.
# Line 2 is when it happened: a note with no date cannot be told from a current
# one, and an undated note that outlived its cause is exactly how a healthy
# machine comes to look broken. LF endings, like the bash twin, so the same kit
# home read from WSL parses identically.
function Write-ExakitFailureNote {
    param([string]$Reason)
    # Never fails. A note is a nicety, and losing it must not turn a soft failure
    # into a hard one - least of all inside Fail(), which is already reporting
    # one.
    try {
        if (-not $Reason) { return }
        $dir = Split-Path -Parent $script:FailureNotePath
        if (-not $dir -or -not (Test-Path $dir)) { return }
        $stamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        [System.IO.File]::WriteAllText($script:FailureNotePath,
            ($Reason + "`n" + $stamp + "`n"),
            (New-Object System.Text.UTF8Encoding($false)))
        try { Protect-ExakitFile $script:FailureNotePath } catch { }
    } catch { }
}

# Get-ExakitRuntimeStatus - the runtime's status; with Start-ExakitRuntime
# (exakit.ps1) the runtime-agnostic pair the inline offer needs. Anything
# unrecognised answers "" for "cannot tell", which is not the same as "not
# running". Twin of exakit_runtime_status in setup/lib/common.sh.
function Get-ExakitRuntimeStatus {
    switch (Get-RuntimeType) {
        "personal" { try { return (Get-PersonalStatus) } catch { return "" } }
    }
    return ""
}

# Start-ExakitDatabase - the database half of `exakit start`: self-heal
# semantics for the runtime (a stopped one is started, a missing one created -
# `exakit start` promises a running database). Shared by the bare form, by
# and by `exakit start database`, so they cannot drift. Twin of _start_database.
function Start-ExakitDatabase {
    # Asked for (exakit start): the stopped database is started, not healed.
    $script:ExakitStartAsked = $true
    try { Start-ExakitDatabaseRun } finally { $script:ExakitStartAsked = $false }
}
function Start-ExakitDatabaseRun {
    if ((Get-RuntimeType) -eq "personal" -and (Test-PersonalDeploymentRunning)) {
        Ok "Database is already running"
    } elseif ((Get-RuntimeType) -eq "personal" -and (Get-PersonalStatus) -eq "conflict") {
        # Port open is not database up: with another program on the port this
        # said "already running" and exited 0 while status said stopped. Twin
        # of the same arm in cmd_start (setup/exakit).
        Fail "Port $(Get-PersonalDbPort) is held by another process, not by Exasol, so the database cannot start. Stop that process, then: exakit start"
    } else {
        Confirm-ExakitRuntimeRunning -Deploy
    }
    # The database is up, so a note left by an earlier start that could not is
    # no longer true. Only a runtime note goes; an install-step note stays.
    # So does a start failure an installer re-run booked against the completed
    # runtime step (Clear-ExakitStartSoftFailure).
    try {
        if ((Get-ExakitRuntimeStatus) -like "running*") {
            Clear-ExakitRuntimeFailureNote
            Clear-ExakitStartSoftFailure
        }
    } catch { }
}


# Read, not consumed: `status` reports the note without clearing it, exactly as
# the bash status does. Both fields are empty when there is no note.
# Twin of exakit_clear_runtime_failure_note: retire the note only if it is about
# the database not starting. Once the database IS running that note is history,
# but status --json kept reporting it as last_failure beside "running". A note
# about an install step that never finished is a different fault and stays.
function Clear-ExakitRuntimeFailureNote {
    try {
        if (-not (Test-Path $script:FailureNotePath)) { return }
        $first = "$(@(Get-Content -Path $script:FailureNotePath -ErrorAction Stop)[0])"
        if ($first -match 'exakit start' -or $first -match 'cannot start' -or
            $first -match 'held by another process' -or $first -match 'not running' -or
            $first -match '(?i)could not start' -or $first -match '(?i)pull failed' -or
            $first -match '(?i)is not available' -or $first -match '(?i)no runtime recorded' -or
            $first -match '(?i)container') {
            Remove-Item -Path $script:FailureNotePath -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

# Clear-ExakitUpdateFailureNote - the reason an update of the database left
# in the failure note when it did not happen (Update-Personal and its kin: a
# rename or a launcher swap that was put back, a launcher that could not be
# replaced), dropped once an update of the database has gone through, so
# status --json never reports it after it stopped being true. Any other note
# stays. Twin of exakit_forget_update_failure.
function Clear-ExakitUpdateFailureNote {
    try {
        if (-not (Test-Path -LiteralPath $script:FailureNotePath)) { return }
        $first = "$(@(Get-Content -LiteralPath $script:FailureNotePath -ErrorAction Stop)[0])"
        if ($first -match "^The database '[^']*' was not renamed to " -or $first.StartsWith("Exasol Personal was not updated") -or
            $first.StartsWith("Your Exasol Personal launcher") -or $first.StartsWith("The database did not stop, so it was not updated")) {
            Remove-Item -LiteralPath $script:FailureNotePath -Force -ErrorAction SilentlyContinue
        }
    } catch { }
}

function Read-ExakitFailureNote {
    $empty = [pscustomobject]@{ reason = ""; at = "" }
    try {
        if (-not (Test-Path $script:FailureNotePath)) { return $empty }
        $lines = @(Get-Content -Path $script:FailureNotePath -ErrorAction Stop)
        $reason = ""
        $at = ""
        if ($lines.Count -ge 1) { $reason = "$($lines[0])".Trim() }
        if ($lines.Count -ge 2) { $at = "$($lines[1])".Trim() }
        return [pscustomobject]@{ reason = $reason; at = $at }
    } catch {
        return $empty
    }
}

# Install lock - twin of exakit_acquire_lock and the .install.lock read in
# cmd_status (common.sh, setup/exakit). The manifest's install.current_step says
# an install was underway; only a LIVE pid in the lock says it still is. Without
# it a crashed Windows install answered `exakit status --json` with "installing -
# poll until running" forever, and suppressed the re-run remedy that applied.
function Test-ExakitInstallRunning {
    try {
        if (-not (Test-Path $script:InstallLockPath)) { return $false }
        $pidText = "$(@(Get-Content -Path $script:InstallLockPath -ErrorAction Stop)[0])".Trim()
        if ($pidText -notmatch '^\d+$') { return $false }
        return [bool](Get-Process -Id ([int]$pidText) -ErrorAction SilentlyContinue)
    } catch {
        return $false
    }
}

function Enter-ExakitInstallLock {
    if (Test-ExakitInstallRunning) {
        $holder = "$(@(Get-Content -Path $script:InstallLockPath -ErrorAction SilentlyContinue)[0])".Trim()
        Fail "Another setup run is already in progress (pid $holder). Wait for it to finish; if you are sure it is dead, remove $($script:InstallLockPath) and re-run."
    }
    if (Test-Path $script:InstallLockPath) { Warn2 "Found a lock from an interrupted run - removing it and continuing" }
    $dir = Split-Path -Parent $script:InstallLockPath
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($script:InstallLockPath, "$PID`n", (New-Object System.Text.UTF8Encoding($false)))
}

function Exit-ExakitInstallLock {
    try { Remove-Item -Path $script:InstallLockPath -Force -ErrorAction SilentlyContinue } catch { }
}

# Register-ExakitSoftFailure - book a step as "did not complete" without the
# running machinery of Invoke-ExakitSoftStep.
#
# The soft-step wrapper is for component installers that Fail(); this is for the
# steps whose failure is caught and warned about locally (the data load, the AI
# client wiring, the skills copy). Before this they were invisible to the closing
# summary, so a user whose sample data never loaded saw a clean "Setup complete".
function Register-ExakitSoftFailure {
    param(
        [Parameter(Mandatory)][string]$Component,
        [Parameter(Mandatory)][string]$Repair,
        [string]$Reason = "",
        [string]$Label = ""
    )
    # First failure wins: a later, vaguer report must not overwrite the specific
    # reason the original failure recorded.
    if ($script:ExakitSoftFailed.Contains($Component)) { return }
    if (-not $Label) { $Label = $Component }
    $script:ExakitSoftFailed[$Component] = [pscustomobject]@{
        Repair = $Repair
        Reason = $Reason
        Label  = $Label
    }
    # On disk too. The closing summary scrolls away with the install, and the
    # NEXT process (`exakit status`) knew nothing of a step that did not finish:
    # remedy null, remedies {}, while the datasets it was asked for were simply
    # missing. status reads install.soft_failures back into `remedies`, and the
    # failure note carries the reason WITH its repair command.
    try {
        $key = "install.soft_failures." + ($Component -replace '[^A-Za-z0-9_]', '_')
        Set-ExakitManifestValue "$key.repair" $Repair
        Set-ExakitManifestValue "$key.reason" "$Reason"
        # The label the installer screen uses ("the local database"), so
        # status says what did not finish in the summary's words, not the
        # internal step id. Twin of the .label exakit_record_soft_failure keeps.
        Set-ExakitManifestValue "$key.label" $Label
        Set-ExakitManifestValue "$key.at" (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    } catch { }
    if (Get-Command Write-ExakitFailureNote -ErrorAction SilentlyContinue) {
        $note = "$Label did not finish"
        if ($Reason) { $note = "$note - $Reason" }
        # The trailing period is dropped when the summary already ends in one
        # (or in a colon): "Traceback (most recent call last):." was a real
        # thing this printed.
        $noteSummary = Get-ExakitReasonSummary $note
        $sep = "."
        if ($noteSummary -match "[.:!?]$") { $sep = "" }
        Write-ExakitFailureNote "$noteSummary$sep Retry with: $Repair"
    }
}

# Clear-ExakitSoftFailure <component> - the step ran to completion later (a
# re-run, `exakit data-load`, `exakit mcp-setup`), so its record goes - and
# the failure note Register-ExakitSoftFailure wrote for it ("<label> did not
# finish ..."), or `exakit status` kept saying "Last failure: mcp did not
# finish" after an `exakit mcp-setup` that worked. A note about anything else
# stays. Twin of exakit_clear_soft_failure.
function Clear-ExakitSoftFailure {
    param([Parameter(Mandatory)][string]$Component)
    try {
        $key = "install.soft_failures." + ($Component -replace '[^A-Za-z0-9_]', '_')
        $record = Get-ExakitManifestValue $key
        if ($null -ne $record) {
            $label = ""
            try { $label = "" + $record.label } catch { $label = "" }
            if (-not $label) { $label = $Component }
            Remove-ExakitManifestValue $key
            if (Test-Path -LiteralPath $script:FailureNotePath) {
                $first = "$(@(Get-Content -LiteralPath $script:FailureNotePath -ErrorAction Stop)[0])"
                if ($first.StartsWith("$label did not finish")) {
                    Remove-Item -LiteralPath $script:FailureNotePath -Force -ErrorAction SilentlyContinue
                }
            }
        }
    } catch { }
    if ($script:ExakitSoftFailed.Contains($Component)) { $script:ExakitSoftFailed.Remove($Component) }
}

# Test-ExakitWslStartRecord <name> <record> - the runtime step's record is a
# start (or deploy) the WSL kernel refused: its reason carries the network
# sentence and its fix.
function Test-ExakitWslStartRecord {
    param([string]$Name, $Record)
    if ($Name -ne "runtime" -or $null -eq $Record) { return $false }
    $why = ""
    try { $why = "" + $Record.reason } catch { $why = "" }
    return ($why.Contains("cannot create the deployment network") -and $why.Contains("wsl --update"))
}

# Clear-ExakitStartSoftFailure - the database is running again, so a runtime
# record that a failed start booked against the COMPLETED runtime step (the
# installer's resume arm; kept by Clear-ExakitFinishedSoftFailures for a WSL
# network refusal) is history. A record of a step still missing stays: that
# step has its own work to finish. Twin of exakit_retire_start_soft_failure.
function Clear-ExakitStartSoftFailure {
    try {
        if ($null -eq (Get-ExakitManifestValue "install.soft_failures.runtime")) { return }
        if (-not (Test-ExakitStepDone "runtime")) { return }
        Clear-ExakitSoftFailure -Component "runtime"
    } catch { }
}

# Clear-ExakitFinishedSoftFailures - drop every record whose step is in
# steps_completed. A clean finish must leave no record that a later unmark
# could revive, including ones an older kit wrote before Set-ExakitStepDone
# cleared them. Twin of exakit_prune_soft_failures in common.sh.
function Clear-ExakitFinishedSoftFailures {
    try {
        $lock = Enter-ExakitManifestLock
        try {
            $doc = Read-ExakitManifest
            if ($null -eq $doc) { return }
            $soft = Get-ManifestValue -Manifest $doc -Path "install.soft_failures"
            $steps = @(Get-ManifestValue -Manifest $doc -Path "steps_completed")
            if ($null -eq $soft) { return }
            # EXCEPT A START THE WSL KERNEL REFUSED. The installer's resume arm
            # books a failed start against the runtime step it never unmarks,
            # and that record is the only place its "wsl --update" survives (a
            # later step's note replaces the start's). It stays until a start
            # succeeds (Clear-ExakitStartSoftFailure); status reads it only
            # while the database is not running. Twin of _wsl_start_record.
            $stale = @($soft.PSObject.Properties | Where-Object {
                    ($steps -contains $_.Name) -and -not (Test-ExakitWslStartRecord -Name $_.Name -Record $_.Value)
                } | ForEach-Object { $_.Name })
            if ($stale.Count -eq 0) { return }
            foreach ($name in $stale) { $soft.PSObject.Properties.Remove($name) }
            Save-ExakitManifest $doc
        } finally {
            Exit-ExakitManifestLock $lock
        }
    } catch { }
}

function Invoke-ExakitSoftStep {
    param(
        [Parameter(Mandatory)][string]$Component,
        [Parameter(Mandatory)][string]$Repair,
        [Parameter(Mandatory)][scriptblock]$Body,
        [string]$Label = ""
    )
    Set-ExakitFailureReason ""
    try {
        $result = & $Body
        # Install-Pyexasol reports a soft miss by returning $false rather than
        # throwing, so a returned $false counts as a failure too. Its reason is
        # in $script:ExakitLastFailureReason, not in an exception message.
        if ($result -is [bool] -and -not $result) {
            $soft = Get-ExakitFailureReason
            if (-not $soft) { $soft = "the step reported failure (see the log)" }
            throw $soft
        }
        Set-ExakitFailureReason ""
        Clear-ExakitSoftFailure -Component $Component
        return $true
    } catch {
        # Fail() records the message it printed; an ordinary exception carries
        # its own. Either way the summary gets a real sentence, not "failed".
        $reason = Get-ExakitFailureReason
        if (-not $reason) { $reason = ("" + $_) }
        Register-ExakitSoftFailure -Component $Component -Repair $Repair -Reason $reason -Label $Label
        # THE WHOLE TEXT to the log, one line per line: the log is the place a
        # multi-line traceback belongs, and keeping only its first line is what
        # made this class of failure undiagnosable.
        foreach ($rline in @(("" + $reason) -split "`r?`n")) {
            if ("$rline".Trim()) { Write-ExakitLog "WARN" "$Component did not finish: $($rline.TrimEnd())" }
        }
        Warn2 "$Component did not finish - carrying on so the rest of the install completes"
        return $false
    }
}

function Test-ExakitSoftFailed {
    param([Parameter(Mandatory)][string]$Component)
    return $script:ExakitSoftFailed.Contains($Component)
}

# Invoke-ExakitBestEffort - run a closing offer (data load, MCP client setup,
# skills) so that NOTHING it does can end the run, and a failure still reaches
# the closing summary.
#
# The catch is deliberately untyped. These blocks used to catch
# [ExakitFailException] only, which covers a Fail() inside the offer but not a
# cmdlet error, a bad path, or a null reference - any of those aborted an install
# whose database was already up and running.
function Invoke-ExakitBestEffort {
    param(
        [Parameter(Mandatory)][string]$Component,
        [Parameter(Mandatory)][string]$Repair,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][scriptblock]$Body,
        [string]$Warning = ""
    )
    Set-ExakitFailureReason ""
    try {
        & $Body
        Set-ExakitFailureReason ""
        Clear-ExakitSoftFailure -Component $Component
        return $true
    } catch {
        $reason = Get-ExakitFailureReason
        if (-not $reason) { $reason = ("" + $_) }
        Write-ExakitLog "WARN" "$Component did not finish: $_"
        if ($Warning) { Warn2 $Warning }
        Warn2 "Carrying on so the rest of the install completes. Retry with: $Repair"
        Register-ExakitSoftFailure -Component $Component -Repair $Repair -Reason $reason -Label $Label
        return $false
    }
}

# The closing account of what did not make it: what went wrong, and the one
# command that installs it. Printed last, after the connection panel, so it is
# the final thing on screen rather than something scrolled past mid-install.
function Write-ExakitSoftFailures {
    # The install is ending: no record of a step it finished may outlive it.
    Clear-ExakitFinishedSoftFailures
    if ($script:ExakitSoftFailed.Count -eq 0) { return }
    Write-Host ""
    if ($script:ExakitSoftFailed.Count -eq 1) {
        Warn2 "The install finished, but one step did not complete:"
    } else {
        Warn2 "The install finished, but $($script:ExakitSoftFailed.Count) steps did not complete:"
    }
    Write-Host ""
    foreach ($component in $script:ExakitSoftFailed.Keys) {
        $entry = $script:ExakitSoftFailed[$component]
        $reason = $entry.Reason
        if (-not $reason) { $reason = "the step did not finish (see the log)" }
        if ($script:UiFancy) {
            Write-Host ("      {0}{1}{2} is not installed: {3}" -f $script:UiBold, $entry.Label, $script:UiReset, $reason)
            Write-Host ("        reinstall it with:  {0}{1}{2}" -f $script:UiAccent, $entry.Repair, $script:UiReset)
        } else {
            Write-Host ("      {0} is not installed: {1}" -f $entry.Label, $reason)
            Write-Host ("        reinstall it with:  {0}" -f $entry.Repair)
        }
    }
    Write-Host ""
    # Not "the database" when the database is what failed: the summary used to
    # list it as missing and then, one line on, as ready. And not "ready" at
    # all then: with no database nothing of the kit is usable.
    # Twin of exakit_print_soft_failures.
    if ($script:ExakitSoftFailed.Contains("runtime")) {
        Info "No database is usable, so the steps that need one were skipped. The exakit command is installed."
    } else {
        Info "Everything else is ready - the database, and the exakit command itself."
    }
    if ($script:LogFile) { Info "Full detail for each failure: $script:LogFile" }
    Info "See where you stand any time with: exakit status"
}

# THE INSTALLER'S EXIT CODE, FROM WHAT IT LEFT. A database step that did not
# finish is a soft failure: the steps that do not need a database still run,
# and the installer used to end with 0 over a machine with no usable database,
# so a script or an agent read that run as a working install. 7 says "no
# database" (documented in AGENTS.md). Any other step that did not complete
# leaves a working database and still ends with 0, as before.
# Twin of EXAKIT_EXIT_NO_DATABASE and exakit_install_exit_code (common.sh).
$script:ExakitExitNoDatabase = 7

function Get-ExakitInstallExitCode {
    if ($script:ExakitSoftFailed.Contains("runtime")) { return $script:ExakitExitNoDatabase }
    return 0
}

# Invoke-ExakitBounded - run an external command and give up on it after
# -TimeoutSeconds, returning $null if it had to be cut off.
#
# The twin of the bash exakit_run_bounded, and needed for the same reason: a
# launcher wedged on a deployment it cannot open does not return, so an unbounded
# probe leaves `exakit version` printing nothing at all for as long as it hangs.
# Reading a version is never worth that wait - the callers fall back to the
# recorded value, exactly as they do for a stopped deployment.
#
# Uses Process directly rather than Start-Job: a job pays PowerShell startup per
# call, and WaitForExit(ms) is the one primitive that is honest about giving up.
#
# $script:ExakitBoundedOutcome says why the last call answered what it did:
# "ok", "timeout", "exit <code>" or "error" (it could not be run), so a caller
# can tell a hang from a refusal without a second run.
function Invoke-ExakitBounded {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$ArgumentString = "",
        [int]$TimeoutSeconds = 8
    )
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $FilePath
    # .Arguments, not .ArgumentList: the latter only exists on .NET Core, so it
    # would throw on Windows PowerShell 5.1 - and never on the pwsh 7 the tests
    # run under. Quote each argument, since one of them is a Go template.
    $quoted = @()
    foreach ($argument in $Arguments) {
        $quoted += '"' + ($argument -replace '"', '\"') + '"'
    }
    $info.Arguments = ($quoted -join " ")
    # -ArgumentString is taken verbatim, for the one caller whose target parses
    # its own command line: wsl.exe does not accept a quoted "--" as its
    # separator and ran the whole probe as a Linux command named "--".
    if ($ArgumentString) { $info.Arguments = $ArgumentString }
    # A batch file is not an executable: CreateProcess with lpApplicationName
    # pointing at a .cmd/.bat fails outright, so a launcher that is really a
    # shim (Get-Command resolving exasol.cmd, npm-style wrappers) made every
    # bounded probe answer null - read as "unsupported" by capability checks
    # that then withheld flags the launcher needed. cmd.exe is the documented
    # way to run one; /d skips AutoRun so a user's registry hook cannot inject
    # output into a probe whose stdout IS the answer.
    if ($FilePath -match '\.(cmd|bat)$') {
        $comspec = $env:ComSpec
        if (-not $comspec) { $comspec = "cmd.exe" }
        $info.FileName = $comspec
        $info.Arguments = '/d /c ""' + $FilePath + '" ' + $info.Arguments + '"'
    }
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $process = $null
    $script:ExakitBoundedOutcome = "error"
    try {
        $process = [System.Diagnostics.Process]::Start($info)
        # BOTH pipes on tasks, and both started before the wait. Redirecting a
        # pipe and never reading it is exactly the deadlock this comment used
        # to claim it had prevented, and stderr was the unread one: a Windows
        # anonymous pipe buffers 4 KB, so a probe that writes more than that to
        # stderr blocks forever on the write, never exits, and WaitForExit
        # burns its entire timeout before we kill it. Every caller reads the
        # $null that comes back as "this feature is not supported", so a tool
        # that prints its usage to stderr, or a runtime emitting deprecation
        # warnings, silently withholds a capability the launcher needs - after
        # stalling for the full timeout to do it.
        $reader = $process.StandardOutput.ReadToEndAsync()
        $errReader = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { }
            # And waited for, briefly: a killed program holds its file until
            # it is gone, and a caller may write that file next (the undo of
            # an update puts the old launcher back over the one it killed).
            try { [void]$process.WaitForExit(5000) } catch { }
            $script:ExakitBoundedOutcome = "timeout"
            Write-ExakitLog "WARN" "$FilePath did not answer within ${TimeoutSeconds}s; giving up"
            return $null
        }
        if ($process.ExitCode -ne 0) {
            $script:ExakitBoundedOutcome = "exit $($process.ExitCode)"
            # Now that it is drained, stderr is worth keeping: a probe that
            # failed for a nameable reason used to fail namelessly.
            $errText = ""
            try { $errText = $errReader.Result } catch { }
            if ($errText -and $errText.Trim()) {
                Write-ExakitLog "WARN" "$FilePath exited $($process.ExitCode): $($errText.Trim())"
            }
            return $null
        }
        $script:ExakitBoundedOutcome = "ok"
        return $reader.Result
    } catch {
        Write-ExakitLog "WARN" "$FilePath could not be run: $_"
        return $null
    } finally {
        if ($process) { $process.Dispose() }
    }
}

# What's new - twins of the exakit_whats_new_* block in common.sh.
#
# ONE source: setup/whats-new.json, a version -> array-of-lines map. The cards the
# installer draws after an upgrade and the text `exakit whats-new` prints are the
# same lines. Silence when a version has no card is deliberate on both sides: a
# kit meeting a file that does not mention its version is not an error worth a
# word on screen.
$script:WhatsNewPointWidth = 68
$script:WhatsNewPointsPerVersion = 6

# Get-ExakitWhatsNewFile - the card source, or $null when this kit copy has none.
function Get-ExakitWhatsNewFile {
    param([string]$KitRoot = "")
    if (-not $KitRoot) { return $null }
    $file = Join-Path (Join-Path $KitRoot "setup") "whats-new.json"
    if (-not (Test-Path $file)) { return $null }
    return $file
}

# Get-ExakitWhatsNewDoc - the parsed file, or $null. Never throws: a hand-edited
# file with a stray comma must not end an upgrade that already succeeded.
function Get-ExakitWhatsNewDoc {
    param([string]$KitRoot = "")
    $file = Get-ExakitWhatsNewFile -KitRoot $KitRoot
    if (-not $file) { return $null }
    try { return (Get-Content -Raw -Path $file | ConvertFrom-Json) } catch { return $null }
}

# ConvertTo-ExakitVersionKey - a dotted number as a comparable array, or $null for
# anything else (a "_comment" key, a decorated heading). Skipped, never guessed at.
function ConvertTo-ExakitVersionKey {
    param([string]$Version)
    if ($Version -notmatch '^[0-9]+(\.[0-9]+)*$') { return $null }
    return @($Version -split '\.' | ForEach-Object { [int]$_ })
}

# Compare-ExakitVersionKey - -1, 0 or 1, field by field, shorter treated as zeros.
function Compare-ExakitVersionKey {
    param($A, $B)
    $max = [Math]::Max($A.Count, $B.Count)
    for ($i = 0; $i -lt $max; $i++) {
        $x = 0; $y = 0
        if ($i -lt $A.Count) { $x = $A[$i] }
        if ($i -lt $B.Count) { $y = $B[$i] }
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    return 0
}

# Get-ExakitWhatsNewVersions - the versions with cards inside (From, To], oldest
# first. A To older than From (a downgrade) selects nothing.
function Get-ExakitWhatsNewVersions {
    param([Parameter(Mandatory)][string]$KitRoot, [string]$From = "", [string]$To = "")
    $doc = Get-ExakitWhatsNewDoc -KitRoot $KitRoot
    if (-not $doc) { return @() }
    $lo = if ($From) { ConvertTo-ExakitVersionKey $From } else { $null }
    $hi = if ($To) { ConvertTo-ExakitVersionKey $To } else { $null }
    $found = @()
    foreach ($prop in $doc.PSObject.Properties) {
        if ($prop.Name.StartsWith("_")) { continue }
        $key = ConvertTo-ExakitVersionKey $prop.Name
        if (-not $key) { continue }
        if ($lo -and (Compare-ExakitVersionKey $key $lo) -le 0) { continue }
        if ($hi -and (Compare-ExakitVersionKey $key $hi) -gt 0) { continue }
        $found += ,@{ Key = $key; Name = $prop.Name }
    }
    $sorted = $found | Sort-Object -Property @{ Expression = { ($_.Key -join ".") } }
    # Sorting on the joined string would put 0.10.0 before 0.2.0, so order by the
    # numeric fields explicitly.
    $sorted = @($found)
    for ($i = 1; $i -lt $sorted.Count; $i++) {
        $j = $i
        while ($j -gt 0 -and (Compare-ExakitVersionKey $sorted[$j - 1].Key $sorted[$j].Key) -gt 0) {
            $tmp = $sorted[$j - 1]; $sorted[$j - 1] = $sorted[$j]; $sorted[$j] = $tmp
            $j--
        }
    }
    return @($sorted | ForEach-Object { $_.Name })
}

# Get-ExakitWhatsNewPoints - one "  - text" line per highlight of a version.
function Get-ExakitWhatsNewPoints {
    param([Parameter(Mandatory)][string]$KitRoot, [Parameter(Mandatory)][string]$Version)
    $doc = Get-ExakitWhatsNewDoc -KitRoot $KitRoot
    if (-not $doc) { return @() }
    $prop = $doc.PSObject.Properties[$Version]
    if (-not $prop) { return @() }
    $out = @()
    foreach ($line in @($prop.Value)) {
        if ($out.Count -ge $script:WhatsNewPointsPerVersion) { break }
        if ($line -isnot [string]) { continue }
        $t = ($line -replace '\s+', ' ').Trim()
        if (-not $t) { continue }
        # Authoring is guarded by tests/whats-new.sh; this is the last resort so
        # an over-long line cannot break the card's borders.
        if ($t.Length -gt $script:WhatsNewPointWidth) {
            $t = $t.Substring(0, $script:WhatsNewPointWidth - 3).TrimEnd() + "..."
        }
        $out += "  - $t"
    }
    return @($out)
}

# Write-ExakitWhatsNew - what `exakit whats-new` shows. False when there is no card.
function Write-ExakitWhatsNew {
    param([Parameter(Mandatory)][string]$Version, [string]$Heading = "")
    $root = Get-ExakitRepoRoot
    if (-not $root) { return $false }
    $points = @(Get-ExakitWhatsNewPoints -KitRoot $root -Version $Version)
    if ($points.Count -eq 0) { return $false }
    Write-Host ""
    if ($Heading) { Write-Host "  $Heading"; Write-Host "" }
    foreach ($p in $points) { Write-Host $p }
    Write-Host ""
    return $true
}

# Set-ExakitKitUpgradeNote - record the kit version installed BEFORE this run, for
# the box at the end to read. Call it while the manifest still holds the previous
# run's number.
#
# The record is in the manifest, not a script variable, because a run that dies
# partway has already overwritten kit.version: the next re-run would compare the
# new number against itself, decide nothing moved, and lose the notes for a hop
# nobody ever saw. A pending record therefore wins over anything this run computes,
# and only the box clears it.
function Set-ExakitKitUpgradeNote {
    param([Parameter(Mandatory)][string]$KitRoot)
    try {
        $pending = Get-ExakitManifestValue "kit.whats_new_from"
        if ($pending) { return }
        $was = Get-ExakitManifestValue "kit.version"
        $now = Get-ExakitKitVersionAt -KitRoot $KitRoot
        # A first-ever install has no previous version, and nothing to announce.
        if (-not $was -or -not $now -or $was -eq $now) { return }
        # Only forward. A downgrade has no notes to read out anyway, and recording
        # one would leave a pending marker no later run could resolve. A version
        # that is not a dotted number cannot be ordered, so nothing is recorded.
        $nowKey = ConvertTo-ExakitVersionKey $now
        $wasKey = ConvertTo-ExakitVersionKey $was
        if (-not $nowKey -or -not $wasKey) { return }
        if ((Compare-ExakitVersionKey $nowKey $wasKey) -le 0) { return }
        Set-ExakitManifestValue "kit.whats_new_from" $was
    } catch { }
}

# Clear-ExakitKitUpgradeNote - the record is spent once the box has had its chance.
# Written through the low-level trio because Set-ExakitManifestValue takes -Value
# as a Mandatory parameter, which PowerShell refuses to bind to an empty string.
function Clear-ExakitKitUpgradeNote {
    try {
        $doc = Read-ExakitManifest
        if ($null -eq $doc) { return }
        Set-ManifestValue -Manifest $doc -Path "kit.whats_new_from" -Value ""
        Save-ExakitManifest $doc
    } catch { }
}

# Write-ExakitWhatsNewBox - one card per version crossed, after the connection
# panel. Prints only when the kit version moved during this run.
#
# No record means nothing is printed, which is the whole reason a first install and
# an idempotent re-run stay silent: the installer is documented as safe to re-run,
# and a card on every no-op run teaches people to ignore it.
# Mirrors exakit_print_whats_new_box in common.sh.
function Write-ExakitWhatsNewBox {
    param([string]$KitRoot = "")
    # Declared out here so the finally block can tell "no record, nothing to do"
    # from "record spent": a run with nothing to announce must not rewrite the
    # manifest at all.
    $from = ""
    try {
        $root = $KitRoot
        if (-not $root) { $root = Get-ExakitRepoRoot }
        $from = Get-ExakitManifestValue "kit.whats_new_from"
        if (-not $from) { return }
        $to = ""
        if ($root) { $to = Get-ExakitKitVersionAt -KitRoot $root }
        if (-not $to) { $to = Get-ExakitManifestValue "kit.version" }
        $versions = @()
        if ($root -and $to) { $versions = @(Get-ExakitWhatsNewVersions -KitRoot $root -From $from -To $to) }
        if ($versions.Count -eq 0) { return }

        # ONE width for every card. Complete-ExakitPanel sizes a panel to its own
        # longest line, so a three-version jump drew three boxes of three widths
        # and read as a staircase rather than one announcement.
        $width = 0
        $byVersion = @{}
        $drawn = @()
        foreach ($v in $versions) {
            $pts = @(Get-ExakitWhatsNewPoints -KitRoot $root -Version $v)
            # A version in range can still have nothing to say (an empty list).
            # It draws no card, so it must not make the run look announced.
            if ($pts.Count -eq 0) { continue }
            $byVersion[$v] = $pts
            $drawn += $v
            foreach ($p in $pts) { if ($p.Length -gt $width) { $width = $p.Length } }
        }
        if ($drawn.Count -eq 0) { return }
        $last = $drawn[$drawn.Count - 1]
        # One lead-in above the cards. The titles say which versions arrived;
        # only this says where the reader started. Printed only once a card is
        # certain: a lead-in with nothing under it is worse than silence.
        Write-Host ""
        Write-Host "  Your kit moved from $from to $to."
        foreach ($v in $drawn) {
            $pts = @($byVersion[$v])
            Write-Host ""
            Start-ExakitPanel "What's new in $v"
            foreach ($p in $pts) { Write-ExakitPanelLine $p.PadRight($width) }
            # Only on the last card: repeating it per version turns a pointer
            # into noise, and the newest version is the one to read in full.
            Complete-ExakitPanel
        }
    } catch {
        Write-ExakitLog "WARN" "The what's-new cards could not be built: $_"
    } finally {
        # Announced, or found nothing worth announcing: either way this move is
        # dealt with, and the record goes so the next re-run does not repeat it.
        if ($from) { Clear-ExakitKitUpgradeNote }
    }
}

# Get-ExakitKitVersionAt - kit.version as stated by a specific kit tree. The
# installer uses it on the tree it is installing FROM, which is not necessarily
# the copy under the kit home (that one may be an older install).
function Get-ExakitKitVersionAt {
    param([Parameter(Mandatory)][string]$KitRoot)
    $doc = Join-Path $KitRoot "versions.json"
    if (-not (Test-Path $doc)) { return $null }
    $version = Get-ExakitVersionsValue -Path "kit.version" -DocPath $doc
    if (-not $version -or $version -notmatch '^[A-Za-z0-9._+-]+\z') { return $null }
    return $version
}

# Get-ExakitKitBundledVersion - kit.version as recorded by the kit copy on disk.
# This is what "installed" means for the kit itself; the manifest's kit.source
# only says where the copy came from.
function Get-ExakitKitBundledVersion {
    $root = Get-ExakitRepoRoot
    if (-not $root) { return $null }
    return (Get-ExakitKitVersionAt -KitRoot $root)
}

function Get-ExakitVersionsUserAgent {
    $kit = Get-ExakitKitBundledVersion
    if (-not $kit) { $kit = "unknown" }
    # Environment only, deliberately not Get-ExakitHostArch: the header is
    # cosmetic, and its WMI probe has no business delaying a version lookup.
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    elseif ($env:PROCESSOR_ARCHITECTURE) { $arch = $env:PROCESSOR_ARCHITECTURE }
    else { $arch = "unknown" }
    return "exakit-update-check/$kit (windows; $arch)"
}

# Seconds since the cached copy was written, or $null when there is no cache.
function Get-ExakitVersionsCacheAge {
    if (-not (Test-Path $script:VersionsCachePath)) { return $null }
    try {
        $written = (Get-Item $script:VersionsCachePath).LastWriteTimeUtc
    } catch {
        return $null
    }
    return [int]((Get-Date).ToUniversalTime() - $written).TotalSeconds
}

function Test-ExakitVersionsCacheFresh {
    $age = Get-ExakitVersionsCacheAge
    if ($null -eq $age) { return $false }
    return ($age -lt $script:VersionsTtl)
}

# Test-ExakitVersionsAttemptRecent - did we already fail to fetch, recently?
#
# WITHOUT THIS, AN UNREACHABLE MANIFEST TAXES EVERY COMMAND. A failed fetch
# writes nothing, so the cache never becomes fresh, so the next command tries
# again and pays the full connect timeout again - and so does the one after
# that. Measured on a corporate network where raw.githubusercontent.com is
# filtered (21.5s to open a socket, while github.com answers instantly):
# `exakit status` 12.7s and `exakit version` 19.3s, essentially all of it one
# timing-out request repeated on every invocation.
#
# The About cache has had this since it was written; the versions cache never
# got the same treatment. Same idea: a stamp written BEFORE the request, so the
# question counts as asked whatever the answer turns out to be.
# Twin of _exakit_versions_attempt_recent in common.sh.
function Get-ExakitVersionsAttemptStamp {
    return (Join-Path (Split-Path -Parent $script:VersionsCachePath) (".$(Split-Path -Leaf $script:VersionsCachePath).attempt"))
}

function Test-ExakitVersionsAttemptRecent {
    # TTL 0 means "always ask", and a caller who says that must not be answered
    # from a remembered failure. The cooldown is a cheaper form of the same
    # caching the TTL does, so it can never outlive it.
    if ($script:VersionsTtl -eq 0) { return $false }
    $stamp = Get-ExakitVersionsAttemptStamp
    if (-not (Test-Path $stamp)) { return $false }
    try {
        $age = ((Get-Date) - (Get-Item $stamp).LastWriteTime).TotalSeconds
    } catch {
        return $false
    }
    return ($age -lt $script:VersionsRetryCooldown)
}

# Get-ExakitCurlExe - the curl.exe Windows ships in System32 (Windows 10 1803
# and later), or $null. Never a curl found on PATH: in Windows PowerShell 5.1
# `curl` is an alias of Invoke-WebRequest, and a PATH entry is not the kit's to
# trust. $script:ExakitCurlExe set to a path stands in for it (the suites point
# it at a stub), set to "none" there is none.
$script:ExakitCurlExe = ""
function Get-ExakitCurlExe {
    if ($script:ExakitCurlExe -eq "none") { return $null }
    if ($script:ExakitCurlExe) {
        if (Test-Path -LiteralPath $script:ExakitCurlExe -PathType Leaf) { return $script:ExakitCurlExe }
        return $null
    }
    if (-not $env:SystemRoot) { return $null }
    $candidate = Join-Path $env:SystemRoot "System32\curl.exe"
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    return $null
}

# Get-ExakitCurlFailureReason - curl's exit code as the words a reader needs.
# Twin of _exakit_curl_failure_reason in common.sh.
function Get-ExakitCurlFailureReason {
    param([int]$ExitCode, [string]$Url = "", [string]$HttpCode = "")
    $hostName = ""
    try { $hostName = ([uri]$Url).Host } catch { }
    if (-not $hostName) { $hostName = "the server" }
    switch ($ExitCode) {
        5  { return "could not resolve the proxy" }
        6  { return "could not resolve $hostName" }
        7  { return "could not connect to $hostName" }
        22 { if ($HttpCode -match '^[1-9][0-9][0-9]$') { return "$hostName answered HTTP $HttpCode" } return "$hostName answered with an HTTP error" }
        28 { return "timed out reaching $hostName" }
        35 { return "the TLS connection to $hostName failed" }
        52 { return "$hostName sent an empty reply" }
        56 { return "the connection to $hostName was reset" }
        60 { return "the certificate of $hostName was not trusted" }
    }
    return "curl exit $ExitCode reaching $hostName"
}

# Invoke-ExakitCurlFetch - download one small HTTPS document with curl.exe.
# "" on success, else the reason in words.
#
# WHY curl.exe AT ALL. Measured on a Windows 11 machine (clean powershell.exe
# 5.1, no proxy): one of raw.githubusercontent.com's four addresses did not
# answer from that network. .NET Framework, which Invoke-WebRequest runs on,
# tried that address first in every new process and sat out the Windows SYN
# retry timeout (about 21 s) before it moved on; curl.exe on the same machine
# fetched the same URL in 0.03-0.05 s, because it falls through to the next
# address. With a 5 s budget every `exakit update` failed the fetch and then
# said everything was current from the manifest this kit shipped with.
#
# Native stderr is dropped and the exit code read instead: under Windows
# PowerShell 5.1 a redirected stderr line becomes an error record, and with
# $ErrorActionPreference Stop that ends the caller.
function Invoke-ExakitCurlFetch {
    param([Parameter(Mandatory)][string]$Curl, [Parameter(Mandatory)][string]$Url,
          [Parameter(Mandatory)][string]$OutFile, [int]$ConnectTimeout = 5, [int]$MaxTime = 12,
          [string]$UserAgent = "exakit")
    if ($Url -notlike "https://*") { return "refused a non-HTTPS URL" }
    if ($ConnectTimeout -lt 1) { $ConnectTimeout = 1 }
    if ($MaxTime -lt 1) { $MaxTime = 1 }
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $httpCode = ""
    $rc = 1
    try {
        $httpCode = "" + (& $Curl -fsSL --proto "=https" --retry 1 --connect-timeout "$ConnectTimeout" --max-time "$MaxTime" `
            -A $UserAgent -o $OutFile -w "%{http_code}" $Url 2>$null)
        $rc = $LASTEXITCODE
    } catch {
        return "curl.exe could not be started: $($_.Exception.Message)"
    } finally {
        $ErrorActionPreference = $previous
    }
    if ($rc -eq 0 -and (Test-Path -LiteralPath $OutFile -PathType Leaf)) { return "" }
    if ($rc -eq 0) { $rc = 23 }
    return (Get-ExakitCurlFailureReason -ExitCode $rc -Url $Url -HttpCode $httpCode.Trim())
}

# Get-ExakitWebErrorReason - an Invoke-WebRequest failure as one short line.
function Get-ExakitWebErrorReason {
    param($ErrorRecord)
    $text = ""
    try { $text = "" + $ErrorRecord.Exception.Message } catch { }
    if (-not $text) { $text = "" + $ErrorRecord }
    $text = ($text -split "`r?`n")[0].Trim()
    $text = $text.TrimEnd(".")
    if (-not $text) { $text = "the request failed" }
    return $text
}

# Why the last forced or due fetch of the versions manifest failed, in words;
# "" when it succeeded or was not attempted. Read by the update and version
# screens so a failed check is never shown as "everything is current".
# Twin of _EXAKIT_VERSIONS_CHECK_ERROR in common.sh.
$script:VersionsCheckError = ""
function Get-ExakitVersionsCheckError { return "" + $script:VersionsCheckError }

# Get-ExakitVersionsCheckFailedText - what a failed check tells the reader in
# place of "Everything is already current". Twin of
# exakit_versions_check_failed_text in common.sh.
function Get-ExakitVersionsCheckFailedText {
    param([string]$Reason = "")
    if (-not $Reason) { $Reason = Get-ExakitVersionsCheckError }
    if (-not $Reason) { $Reason = "the versions manifest could not be fetched" }
    return "Could not check for updates: $Reason. $(Get-ExakitVersionsKnownText)"
}

# Get-ExakitVersionsKnownText - the second half of that sentence, which is also
# the remedy_hint of the failed row `exakit update --json` reports for it.
# Twin of exakit_versions_known_text.
function Get-ExakitVersionsKnownText {
    $known = "Check your internet connection or proxy. Showing the versions this kit already knows"
    $updated = Get-ExakitVersionsValue -Path "updated"
    if ($updated) { $known = "$known (updated $(Format-ExakitManifestDate $updated))" }
    return "$known. Then run the same command again."
}

# Update-ExakitVersionsCache - refresh the cached document. Skips the network
# while the cache is younger than the TTL; -Force is for the explicit
# `exakit version`, which should always ask upstream.
# Returns 0 when a validated document was installed, 2 when the fetch was
# skipped as unnecessary, 1 when nothing could be fetched. A fetch that was
# tried and failed leaves its reason in $script:VersionsCheckError.
#
# A failed or invalid download never touches the cache: the temporary file lives
# in the cache directory (same volume) and only a validated document is moved
# into place, so a reader can never observe a half-written file.
function Update-ExakitVersionsCache {
    # curl.exe first (see Invoke-ExakitCurlFetch), with the shell twin's
    # budget: 5 s to connect, 12 s in all. Invoke-WebRequest is the fallback
    # when curl.exe is missing or fails, and gets -TimeoutSec, 25 s by default:
    # it has no separate connect timeout, and the 5 s it used to get was less
    # than the ~21 s .NET Framework can spend on one unreachable address before
    # it tries the next. The attempt stamp below still keeps a failing network
    # from paying this on every command. A caller with a smaller budget (the
    # notice) caps both tools at it.
    param([switch]$Force, [int]$TimeoutSec = 25)
    if ($script:VersionsUrl -notlike "https://*") {
        Write-ExakitLog "WARN" "refusing to fetch the versions manifest over a non-HTTPS URL"
        return 1
    }
    if (-not $Force -and (Test-ExakitVersionsCacheFresh)) { return 2 }
    # A recent failure counts as answered: see Test-ExakitVersionsAttemptRecent.
    if (-not $Force -and (Test-ExakitVersionsAttemptRecent)) { return 2 }
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:VersionsCachePath -Parent) | Out-Null
    } catch {
        return 1
    }
    if ($TimeoutSec -lt 1) { $TimeoutSec = 1 }
    $script:VersionsCheckError = ""
    # Written BEFORE the request, so a timeout or a kill still records that the
    # question was asked.
    try { Set-Content -Path (Get-ExakitVersionsAttemptStamp) -Value "" -ErrorAction Stop } catch { }
    $tmp = "$($script:VersionsCachePath).tmp.$PID"
    $agent = Get-ExakitVersionsUserAgent
    $reason = ""
    $fetched = $false
    $curl = Get-ExakitCurlExe
    if ($curl) {
        $reason = Invoke-ExakitCurlFetch -Curl $curl -Url $script:VersionsUrl -OutFile $tmp `
            -ConnectTimeout ([Math]::Min(5, $TimeoutSec)) -MaxTime ([Math]::Min(12, $TimeoutSec)) -UserAgent $agent
        if ($reason) {
            Remove-Item -Force $tmp -ErrorAction SilentlyContinue
            Write-ExakitLog "INFO" "versions manifest fetch with curl.exe failed ($reason) - trying Invoke-WebRequest"
        } else {
            $fetched = $true
        }
    }
    if (-not $fetched) {
        try {
            # NO REDIRECTS. curl.exe refuses one to http:// (--proto =https), and
            # this fallback runs after any curl.exe failure, that refusal
            # included: following it here undid the rule. -ErrorAction Stop makes
            # a 30x a failure on both engines rather than a page to validate.
            Invoke-WebRequest -Uri $script:VersionsUrl -OutFile $tmp -UseBasicParsing -TimeoutSec $TimeoutSec -UserAgent $agent `
                -MaximumRedirection 0 -ErrorAction Stop
            $fetched = $true
        } catch {
            $webReason = Get-ExakitWebErrorReason $_
            Write-ExakitLog "INFO" "versions manifest fetch with Invoke-WebRequest failed ($webReason)"
            # curl's words when it ran: they name the host and the class.
            if (-not $reason) { $reason = $webReason }
        }
    }
    if (-not $fetched) {
        Remove-Item -Force $tmp -ErrorAction SilentlyContinue
        $script:VersionsCheckError = $reason
        Write-ExakitLog "INFO" "versions manifest fetch failed - keeping the cached copy"
        return 1
    }
    if ((Test-ExakitVersionsDoc -Path $tmp) -ne 0) {
        Remove-Item -Force $tmp -ErrorAction SilentlyContinue
        $script:VersionsCheckError = "the manifest downloaded from $(([uri]$script:VersionsUrl).Host) did not validate"
        Write-ExakitLog "WARN" "fetched versions manifest did not validate - keeping the cached copy"
        return 1
    }
    try {
        Move-Item -Force $tmp $script:VersionsCachePath
    } catch {
        Remove-Item -Force $tmp -ErrorAction SilentlyContinue
        return 1
    }
    $script:VersionsDocPath = $script:VersionsCachePath
    $script:VersionsSource = "fetched"
    Write-ExakitLog "INFO" "versions manifest refreshed from $($script:VersionsUrl)"
    return 0
}

# Test-ExakitVersionsCacheOutranksBaked - is the CACHE actually newer than the
# manifest that shipped inside this kit?
#
# IT USED TO WIN UNCONDITIONALLY, and that reached a user as a failed Windows
# install. Their machine had a cache left by an older kit advertising launcher
# 2.2.0; the fetch could not reach the network, so the cache stood, and the
# installer downloaded 2.2.0 - a launcher with no Windows local deployment in
# it at all. Podman was therefore never installed (that is the launcher's job,
# and only from 2.3.0), and the run died on the launcher's own gate: "local
# deployments are only supported on macOS Apple Silicon (current platform:
# windows/amd64)". The kit had done exactly what it was told by a memo about
# what was current the LAST time some other kit ran.
#
# The cache exists to pick up releases newer than the one this kit shipped
# with, so it keeps precedence in every case but one: it loses when it can be
# PROVEN OLDER than the kit's own copy. Same date still wins (a fetch usually
# returns the document this kit shipped with, and a same-day republish must
# still be picked up), and so does a date that cannot be read on either side.
# Only a cache that demonstrably predates the running kit is refused, because
# only that one can downgrade it. Dates are the manifest's own "updated"
# field, ISO YYYY-MM-DD, so a string compare is a date compare.
# Twin of _exakit_versions_cache_outranks_baked.
function Test-ExakitVersionsCacheOutranksBaked {
    param([string]$CachePath, [string]$BakedPath)
    if (-not $BakedPath -or -not (Test-Path $BakedPath)) { return $true }
    $bakedDate = "" + (Get-ExakitVersionsValue -Path "updated" -DocPath $BakedPath)
    if (-not $bakedDate) { return $true }
    $cacheDate = "" + (Get-ExakitVersionsValue -Path "updated" -DocPath $CachePath)
    if (-not $cacheDate) { return $true }
    # Older than the kit being installed, and only then, the cache is refused.
    return ([string]::CompareOrdinal($cacheDate, $bakedDate) -ge 0)
}

# Resolve-ExakitVersionsDoc - pick the document to read and remember it, so the
# validation gate runs once per command instead of once per lookup. Returns the
# path, or $null when only the compiled-in fallbacks are left.
function Resolve-ExakitVersionsDoc {
    if ($script:VersionsDocPath) { return $script:VersionsDocPath }
    # The cache is written only after validation, but anything under the kit
    # home can be edited by hand - re-check before trusting it.
    $baked = Get-ExakitVersionsBakedPath
    if ((Test-Path $script:VersionsCachePath) -and ((Test-ExakitVersionsDoc -Path $script:VersionsCachePath) -eq 0) -and
        (Test-ExakitVersionsCacheOutranksBaked -CachePath $script:VersionsCachePath -BakedPath $baked)) {
        $script:VersionsDocPath = $script:VersionsCachePath
        if (-not $script:VersionsSource) { $script:VersionsSource = "cache" }
        return $script:VersionsDocPath
    }
    if ($baked -and (Test-ExakitVersionsDoc -Path $baked) -eq 0) {
        $script:VersionsDocPath = $baked
        $script:VersionsSource = "baked"
        return $script:VersionsDocPath
    }
    $script:VersionsSource = "fallback"
    return $null
}

# Where the answers came from: fetched | cache | baked | fallback. Shown by
# `exakit version` and recorded as desired.versions_source.
function Get-ExakitVersionsSource {
    if (-not $script:VersionsSource) { Resolve-ExakitVersionsDoc | Out-Null }
    if (-not $script:VersionsSource) { return "fallback" }
    return $script:VersionsSource
}

# True when a document was readable JSON but announced a newer schema, so
# callers can suggest updating the kit.
function Test-ExakitVersionsSchemaAhead {
    return $script:VersionsSchemaAhead
}

# Get-ExakitVersionsValue - the advertised value, e.g.
#   Get-ExakitVersionsValue -Path "components.exapump.version"
#   Get-ExakitVersionsValue -Path "components.exapump.sha256.windows-x86_64"
# $null means "not advertised" - never a failure to be propagated.
# Get-ExakitVersionsPin <dot.path> - a value from THIS KIT COPY's versions.json, never
# the document fetched from main: every SHA-256 a download is verified against, and its
# version, come from here (SEC-13). Twin of exakit_versions_pin.
function Get-ExakitVersionsPin {
    param([Parameter(Mandatory)][string]$Path)
    $root = Get-ExakitRepoRoot
    if (-not $root) { return $null }
    $doc = Join-Path $root "versions.json"
    if (-not (Test-Path -LiteralPath $doc)) { return $null }
    return (Get-ExakitVersionsValue -Path $Path -DocPath $doc)
}

function Get-ExakitVersionsValue {
    param([Parameter(Mandatory)][string]$Path, [string]$DocPath = "")
    if (-not $DocPath) {
        $DocPath = Resolve-ExakitVersionsDoc
        if (-not $DocPath) { return $null }
    }
    if (-not (Test-Path $DocPath)) { return $null }
    try {
        $doc = Get-Content $DocPath -Raw -ErrorAction Stop | ConvertFrom-Json
    } catch {
        return $null
    }
    $value = Get-ManifestValue -Manifest $doc -Path $Path
    if ($null -eq $value) { return $null }
    if ($value -is [System.Management.Automation.PSCustomObject]) { return ($value | ConvertTo-Json -Compress) }
    return "" + $value
}

# Add-ExakitUpdateNote - one row of `exakit update --json`'s answer. Lives in
# the shared layer rather than the CLI because core-setup.ps1, which the
# installer loads too, reports the core-setup row through it; during an
# install neither the --json switch nor a handover is set, so it is a no-op.
# Twin of _exakit_update_note. The error and the hint are sentences: in the
# handover file the field separator and line breaks are taken out of them.
function Add-ExakitUpdateNote {
    param([string]$Component, [string]$Outcome, [string]$From = "", [string]$To = "", [string]$Remedy = "",
          [string]$ErrorText = "", [string]$Hint = "")
    # The database updated, or current: an earlier update's reason for not
    # happening is history (Clear-ExakitUpdateFailureNote).
    if ($Component -eq "personal" -and @("updated", "current") -contains $Outcome) { Clear-ExakitUpdateFailureNote }
    # A run handed over by the previous kit's updater (see
    # Invoke-ExakitUpdateHandover) writes its rows where that run can merge
    # them, so `exakit update --json` still answers with ONE object.
    # FIVE FIELDS FOR A READER THAT ONLY KNOWS FIVE: kits before the error and
    # hint fields split the row into five and glued the rest onto remedy, so
    # the two extra fields are written only when the parent declared it reads
    # them (EXAKIT_UPDATE_ROW_FIELDS=7, set by Invoke-ExakitUpdateHandover).
    if ($env:EXAKIT_UPDATE_HANDOVER -eq "1" -and $env:EXAKIT_UPDATE_RESULTS_FILE) {
        $row = "{0}|{1}|{2}|{3}|{4}" -f $Component, $Outcome, $From, $To, $Remedy
        if ($env:EXAKIT_UPDATE_ROW_FIELDS -eq "7") {
            $fileError = ("" + $ErrorText) -replace '\|', '/' -replace "[`r`n]", ' '
            $fileHint = ("" + $Hint) -replace '\|', '/' -replace "[`r`n]", ' '
            $row = "{0}|{1}|{2}" -f $row, $fileError, $fileHint
        }
        try {
            Add-Content -LiteralPath $env:EXAKIT_UPDATE_RESULTS_FILE -Value $row -Encoding UTF8
        } catch { }
    }
    if (-not $script:ExakitUpdateJson) { return }
    [void]$script:ExakitUpdateResults.Add([pscustomobject]@{
        component = $Component; outcome = $Outcome; from = $From; to = $To; remedy = $Remedy
        error = $ErrorText; hint = $Hint
    })
}

function Get-ExakitLatestGithubRelease {
    param([Parameter(Mandatory)][string]$Repo)
    try {
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -TimeoutSec 12
        return ("" + $release.tag_name).TrimStart("v")
    } catch { return "" }
}

function Get-ExakitLatestPypiVersion {
    param([Parameter(Mandatory)][string]$Package)
    try {
        $doc = Invoke-RestMethod -Uri "https://pypi.org/pypi/$Package/json" -UseBasicParsing -TimeoutSec 12
        return "" + $doc.info.version
    } catch { return "" }
}

# Return the build-architecture token for THIS machine: "amd64" or "arm64".
# Prefer the true hardware arch (WMI) so an x64-emulated PowerShell on an ARM
# device is not misread as amd64; fall back to the environment.
function Get-ExakitHostArch {
    try {
        $a = (Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | Select-Object -First 1).Architecture
        if ($a -eq 12 -or $a -eq 5) { return "arm64" }
        if ($a -eq 9 -or $a -eq 0) { return "amd64" }
    } catch { }
    $p = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($p -match 'ARM') { return "arm64" }
    return "amd64"
}

function Set-ExakitDesiredVersions {
    Set-ExakitManifestValue "version_policy" $script:VersionPolicy
    $source = $script:VersionsSourceUsed
    if (-not $source) { $source = "unknown" }
    Set-ExakitManifestValue "desired.versions_source" $source
    Set-ExakitManifestValue "desired.runtime.personal" $env:EXAKIT_PERSONAL_VERSION
    Set-ExakitManifestValue "desired.exapump" $script:ExapumpVersion
    Set-ExakitManifestValue "desired.mcp" $script:McpVersion
    Set-ExakitManifestValue "desired.pyexasol" $script:PyexasolVersion
}

# Resolve-ExakitInstallVersions - decide which version of each Component this
# install gets. An explicit env override always wins; the policy decides where
# the rest comes from. Resolution never fails: each tier degrades into the next,
# and the recorded desired.versions_source says which one answered.
function Resolve-ExakitInstallVersions {
    if ($script:VersionPolicy -eq "latest") {
        # The escape hatch: newest of every Component, resolved upstream.
        $script:VersionsSourceUsed = "latest"
        if (-not $env:EXAKIT_PERSONAL_VERSION) {
            # Guarded like the fallback constant: the runtime module defines
            # $script:PersonalRepo, and this file loads before it.
            $repoVar = Get-Variable -Scope Script -Name "PersonalRepo" -ErrorAction SilentlyContinue
            $personalRepo = if ($repoVar) { $repoVar.Value } else { "exasol/exasol-personal" }
            $env:EXAKIT_PERSONAL_VERSION = Get-ExakitLatestGithubRelease $personalRepo
            if (-not $env:EXAKIT_PERSONAL_VERSION) { $env:EXAKIT_PERSONAL_VERSION = Get-ExakitComponentFallback "personal" }
        }
        if (-not $script:ExapumpVersion) {
            $script:ExapumpVersion = Get-ExakitLatestGithubRelease $script:ExapumpRepo
            if (-not $script:ExapumpVersion) { $script:ExapumpVersion = $script:ExapumpVersionFallback }
        }
        if (-not $script:McpVersion) {
            # Not PyPI's newest: the MCP server is the image this kit copy pins.
            $script:McpVersion = Get-ExakitVersionsPin -Path "components.mcp.version"
            if (-not $script:McpVersion) { $script:McpVersion = $script:McpVersionFallback }
        }
        if (-not $script:PyexasolVersion) {
            $script:PyexasolVersion = Get-ExakitLatestPypiVersion $script:PyexasolPackage
            if (-not $script:PyexasolVersion) { $script:PyexasolVersion = $script:PyexasolVersionFallback }
        }
        Set-ExakitDesiredVersions
        return
    }
    if ($script:VersionPolicy -ne "manifest") {
        # No network at all: the last-known-good constants only.
        $script:VersionsSourceUsed = "fallback"
        if (-not $env:EXAKIT_PERSONAL_VERSION) { $env:EXAKIT_PERSONAL_VERSION = Get-ExakitComponentFallback "personal" }
        if (-not $script:ExapumpVersion) { $script:ExapumpVersion = $script:ExapumpVersionFallback }
        if (-not $script:McpVersion) { $script:McpVersion = $script:McpVersionFallback }
        if (-not $script:PyexasolVersion) { $script:PyexasolVersion = $script:PyexasolVersionFallback }
        Set-ExakitDesiredVersions
        return
    }

    # The versions manifest: one TTL-gated fetch, then read. A fresh install picks
    # up the currently advertised set; an offline one silently uses the cached
    # copy, the copy that shipped with this kit, or the constants above.
    # The fetch can take half a minute on a network that drops raw GitHub
    # content (curl.exe, then Invoke-WebRequest's 25 s), so it runs under the
    # spinner `exakit update` shows for it. The spinner leaves no line behind,
    # and a failure is the log's business: the install goes on with the copy
    # it has.
    Invoke-ExakitWithSpinner -Label "Checking for newer versions" -Body { Update-ExakitVersionsCache } | Out-Null
    Resolve-ExakitVersionsDoc | Out-Null
    $script:VersionsSourceUsed = Get-ExakitVersionsSource
    if (-not $env:EXAKIT_PERSONAL_VERSION) {
        $env:EXAKIT_PERSONAL_VERSION = Get-ExakitVersionsValue -Path "components.personal.version"
        if (-not $env:EXAKIT_PERSONAL_VERSION) { $env:EXAKIT_PERSONAL_VERSION = Get-ExakitComponentFallback "personal" }
    }
    if (-not $script:ExapumpVersion) {
        $script:ExapumpVersion = Get-ExakitVersionsValue -Path "components.exapump.version"
        if (-not $script:ExapumpVersion) { $script:ExapumpVersion = $script:ExapumpVersionFallback }
    }
    if (-not $script:McpVersion) {
        $script:McpVersion = Get-ExakitVersionsValue -Path "components.mcp.version"
        if (-not $script:McpVersion) { $script:McpVersion = $script:McpVersionFallback }
    }
    if (-not $script:PyexasolVersion) {
        $script:PyexasolVersion = Get-ExakitVersionsValue -Path "components.pyexasol.version"
        if (-not $script:PyexasolVersion) { $script:PyexasolVersion = $script:PyexasolVersionFallback }
    }
    Write-ExakitLog "INFO" "versions resolved from the manifest ($($script:VersionsSourceUsed))"
    Set-ExakitDesiredVersions
}

# Get-ExakitAddonAdvertisedVersion <id> [fallback] - the version a marketplace
# add-on install should target, answerable from BOTH contexts an add-on module
# is loaded into. Only one of them knows the version policy:
#
#   the CLI      setup\exakit.ps1 defines Get-ExakitComponentAvailable, which
#                walks env override -> policy -> versions.json -> fallback.
#   the SETUP    setup\setup-windows.ps1 never loads the CLI. It
#                sources this file, the component modules and the add-on
#                modules, then ends on the closing marketplace offer.
#
# So an add-on Install-* that called Get-ExakitComponentAvailable directly died
# with a CommandNotFoundException the moment a user picked it from that closing
# offer - the add-on install failed on Windows for everyone taking the
# documented one-line install. macOS and Linux never saw it: their twin,
# exakit_component_available, lives in common.sh and is therefore always in
# scope. This wrapper is what removes that asymmetry.
#
# Resolve-ExakitInstallVersions above deliberately covers no add-on (setup
# installs none of them), so there is no pre-resolved value to lean on either.
#
# Twin: exakit_component_available in common.sh - which needs no wrapper, and
# that difference is the entire reason this one exists.
# Enable-ExakitAutostartDefault - turn automatic start ON for a FRESH install.
#
# The kit exists to give someone a database that is simply there; leaving it off
# by default meant a reboot silently took it away and the next command failed
# with a connection error. Only ever applied when the manifest has no opinion
# yet: a user who ran `exakit autostart off` has said no, that answer is
# recorded as false, and it must survive every later run of the installer.
#
# This lives HERE rather than in the CLI because the installer is what needs it,
# and setup-windows.ps1 does not load setup\exakit.ps1. It therefore uses
# only what the setup context has. Per-service login entries are the CLI's
# business (`exakit autostart on`), and an add-on installed later registers
# itself through the marketplace.
# Twin of exakit_autostart_default_on in common.sh.
#
# IT WROTE "OFF". This recorded autostart.enabled = $false and never wrote the
# Startup entry, so every fresh Windows install reported "Autostart disabled"
# while the comment above, AGENTS.md and the shell twin all said on. Now it
# registers the database's Startup entry and records the result. Only the
# database: an add-on installed afterwards joins through the marketplace.
#
# "THE USER HAS ANSWERED" IS ITS OWN MARKER, autostart.user_set, written only
# where the user chooses (`exakit autostart`, Enable-/Disable-ExakitAutostart
# in exakit.ps1). A bare autostart.enabled is not an answer: kit 0.2.0-0.2.3
# wrote false on every Windows install, and a first install whose database
# step failed recorded false because there was nothing to register - read as
# "no", both kept autostart off for good. Without the marker the default is
# applied again; with nothing to register (no runtime yet), nothing is
# written, so the re-run that deploys the database turns it on.
function Enable-ExakitAutostartDefault {
    if ((Get-ExakitManifestValue "autostart.user_set") -eq $true) { return }   # the user has answered
    if ([bool](Register-ExakitAutostart -Id "database")) {
        Set-ExakitManifestValue "autostart.enabled" $true
    }
}

# Invoke-ExakitWithSpinner <label> <body> - run a slow phase behind the kit's
# spinner, so a command never sits there silent.
#
# `exakit status`, `info` and `version` all have to ask something slow before
# they can print anything: a database round trip, a container probe, sometimes
# the network. Until now they showed nothing at all until the answer arrived,
# so a two-second wait was indistinguishable from a hang - the reader has no
# way to tell "working" from "stuck". The install path has used this spinner
# for its steps since it was written; the read commands never adopted it.
#
# Start-ExakitSpinner is already gated on $script:UiFancy, so it draws nothing
# when output is redirected, piped or NO_COLOR is set. -Quiet is the extra gate
# for the --json forms: those write a document to stdout and must never have a
# frame land in the middle of it, terminal or not.
#
# Always stopped in a finally, so an exception cannot leave the cursor hidden.
# Twin of exakit_with_spinner in setup/exakit.
function Invoke-ExakitWithSpinner {
    param([Parameter(Mandatory)][string]$Label, [Parameter(Mandatory)][scriptblock]$Body, [switch]$Quiet)
    if ($Quiet -or $script:JsonOutput) { return (& $Body) }
    Start-ExakitSpinner $Label
    try { return (& $Body) } finally { Stop-ExakitSpinner }
}

function Get-ExakitAddonAdvertisedVersion {
    param([Parameter(Mandatory)][string]$Id, [string]$Fallback = "")
    # Get-ExakitComponentAvailable walks env override -> policy ->
    # versions.json and returns empty when it cannot tell. This adds the one
    # thing an add-on needs on top: the module's own compiled-in constant as
    # the last resort, so an install never renders "unknown" or refuses to
    # proceed because a version lookup came back blank.
    #
    # There used to be a Get-Command guard here, because
    # Get-ExakitComponentAvailable was defined only in the CLI while this is
    # also called during an install. The guard is gone: that function lives in
    # this file now (see the shared-layer section at the bottom) and is in
    # scope for both callers.
    $available = Get-ExakitComponentAvailable $Id
    if ($available) { return $available }
    return $Fallback
}

function Test-ExakitStepDone {
    param([Parameter(Mandatory)][string]$Step)
    $doc = Read-ExakitManifest
    if ($null -eq $doc) { return $false }
    $steps = Get-ManifestValue -Manifest $doc -Path "steps_completed"
    if ($null -eq $steps) { return $false }
    return ([array]$steps) -contains $Step
}

# mark_step equivalent (idempotent; does not touch a rollback stack - Windows
# path has no equivalent to bash's rollback registration).
function Set-ExakitStepDone {
    param([Parameter(Mandatory)][string]$Step)
    # The lock has to span read AND write, for the reason Set-ExakitManifestValue
    # spells out. THIS is the write whose loss is felt: a dropped step tick makes
    # the next run repeat work it had already finished, which is the whole
    # promise of "completed steps are skipped". The bash twin (mark_step) takes
    # it too.
    $lock = Enter-ExakitManifestLock
    try {
        $doc = Read-ExakitManifest
        if ($null -eq $doc) { Fail "Failed to record step ${Step}: no manifest at $script:ManifestPath" }
        $steps = Get-ManifestValue -Manifest $doc -Path "steps_completed"
        # An empty array comes back from a function as $null, and [array]$null
        # is still $null - so `+=` made the first tick a bare STRING and the
        # manifest carried "steps_completed": "launcher" until the second step.
        if ($null -eq $steps) { $steps = @() } else { $steps = @($steps) }
        if ($steps -notcontains $Step) { $steps += $Step }
        Set-ManifestValue -Manifest $doc -Path "steps_completed" -Value $steps
        # A STEP THAT FINISHED IS NOT A REFUSAL ANY MORE. The record an earlier
        # run booked for it goes in the same locked write: status hid it only
        # while the step stayed in steps_completed, so a later unmark brought a
        # stale "wsl --update" back. Twin of mark_step.
        $soft = Get-ManifestValue -Manifest $doc -Path "install.soft_failures"
        if ($null -ne $soft -and $soft.PSObject.Properties[$Step]) { $soft.PSObject.Properties.Remove($Step) }
        Save-ExakitManifest $doc
    } finally {
        Exit-ExakitManifestLock $lock
    }
    Write-ExakitLog "STEP" "completed: $Step"
}

# Get-ExakitStepArtifactState <step> - returns "present", "missing" or "unknown".
# Peer of step_artifact_state in common.sh.
#
# The tick in steps_completed records that a step RAN once, not that what it
# produced is still on disk. A machine turned up with a completed launcher step
# and no launcher binary, and every re-run then skipped that step and failed the
# deployment step that needs it - the one step that could have repaired the
# install was the one being skipped. Begin-ExakitStep consults this so a
# completed step can be re-run when its artifact is gone.
#
# Three rules hold this function together:
#
#   1. "unknown" NEVER overrides the manifest. There is no cheap way to prove a
#      database container is deployed, and re-running the runtime step on a guess
#      would stop a working database - far worse than the bug this fixes. A wrong
#      "missing" is destructive; a wrong "unknown" just leaves today's behaviour
#      in place. Anything not cheaply provable is "unknown".
#   2. FILE TESTS ONLY. This runs once per step on every install, so no network,
#      no PyPI, no GitHub and above all nothing that could wake or probe the
#      container engine.
#   3. "present" means what the NEXT step will actually resolve.
#   4. EXISTING IS NOT ENOUGH - it must also be non-empty. A 0-byte file is
#      exactly what an interrupted or out-of-space install leaves behind, and it
#      is not a runnable shim or binary, so the next step would fail on it just
#      as surely as on an absent one. Every branch that judges a file pairs the
#      existence test with a length test. (The shell twin's rule 4 says the same
#      of `[ -x ]`, which is true of a 0-byte file with mode 755.)
function Get-ExakitStepArtifactState {
    param([Parameter(Mandatory)][string]$Step)
    if ($Step -eq "exakit_helper") {
        $shim = Join-Path $script:BinDir "exakit.cmd"
        if ((Test-Path -LiteralPath $shim -PathType Leaf) -and ((Get-Item -LiteralPath $shim).Length -gt 0)) { return "present" }
        return "missing"
    }
    if ($Step -eq "exapump") {
        # The install records the exact path it resolved. No record means an
        # older install (or a soft failure) we cannot judge: "unknown".
        $recorded = Get-ExakitManifestValue "components.exapump.path"
        if (-not $recorded) { return "unknown" }
        if (-not ((Test-Path -LiteralPath $recorded -PathType Leaf) -and ((Get-Item -LiteralPath $recorded).Length -gt 0))) { return "missing" }
        # A profile can be there and still be wrong: a replaced deployment is
        # a new database, and from Exasol Personal 2.4 one with a new random
        # sys password. Install-PersonalDeployment drops this step's tick when
        # it deploys afresh; this catches a deployment replaced by hand.
        if ((Get-Command Test-ExapumpProfilePasswordStale -ErrorAction SilentlyContinue) -and (Test-ExapumpProfilePasswordStale)) {
            $script:ExakitStepRerunReason = "the exapump connection profile holds a password the database no longer accepts - writing it again"
            return "missing"
        }
        return "present"
    }
    if ($Step -eq "launcher" -and (Get-Command Get-PersonalLauncherPlan -ErrorAction SilentlyContinue)) {
        # A TICK LEFT BY A RUN THAT USED THE USER'S LAUNCHER: a 0.3.0 kit
        # answered No ticked Step 1 and recorded the launcher it found as
        # theirs (components.personal.ownership user), with no database. That
        # tick is not the kit's launcher: when the new install's plan
        # (Get-PersonalLauncherPlan) is S or A6, or U or K with no launcher of
        # the kit's in its folder yet, Step 1 runs (A6 stops there): the kit
        # never runs theirs. An install the kit records keeps the tick as
        # before. Twin of the mode P branch of step_artifact_state in common.sh.
        # Nothing is said about the tick then (Krishna, 24 Nov): it was never
        # the kit's, so "Recorded as done, but ..." would only confuse.
        if (("" + (Get-ExakitManifestValue "components.personal.ownership")) -eq "user") {
            $planned = "" + (Get-PersonalLauncherPlan).Mode
            $kitHas = (Get-Command Get-PersonalSeparateBinPath -ErrorAction SilentlyContinue) -and
                (Test-Path -LiteralPath ("" + (Get-PersonalSeparateBinPath)) -PathType Leaf)
            if ((@("A6", "S") -contains $planned) -or ((@("U", "K") -contains $planned) -and -not $kitHas)) { $script:ExakitStepRerunQuiet = $true; return "missing" }
        }
    }
    # runtime, mcp, pyexasol - and "launcher" otherwise: nothing a file test
    # can settle without risking a destructive false "missing". See rule 1 above.
    return "unknown"
}

# Write-ExakitStepHeading <title> - a step's header, the installer's look:
# accent arrow and bold title, set off by a blank line. Begin-ExakitStep draws
# its steps with it, and `exakit persona add` its three. Twin of
# exakit_step_heading in common.sh.
function Write-ExakitStepHeading {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ""
    if ($script:UiFancy) {
        Write-Host ("  {0}{1}{2} {3}{4}{5}" -f $script:UiAccent, $script:UiArrow, $script:UiReset, $script:UiBold, $Title, $script:UiReset)
    } else {
        Write-Host ("  {0} {1}" -f $script:UiArrow, $Title) -ForegroundColor Blue
    }
    Write-ExakitLog "STEP" $Title
}

# Get-ExakitStepVersionDrift <step> - "installed X, this kit installs Y" when
# the component a step owns is behind what this run installs, else "". Only
# the launcher step asks (MAC-01): without it a re-run over a 0.3.0 kit said
# "already done, skipping" and kept launcher 2.4.0. Equal versions skip as
# before, and a launcher ahead of the pin is left alone. Twin of the launcher
# arm of step_version_drift.
function Get-ExakitStepVersionDrift {
    param([string]$Step)
    if ($Step -ne "launcher") { return "" }
    if (-not (Get-Command Get-PersonalTargetVersion -ErrorAction SilentlyContinue)) { return "" }
    $want = "" + (Get-PersonalTargetVersion)
    if (-not $want) { return "" }
    $have = "" + (Get-ExakitComponentCurrent "personal")
    if (-not $have -or $have -eq "unknown") { return "" }
    if (-not (Test-ExakitVersionNewer $want $have)) { return "" }
    return "personal $have is installed and this kit installs $want - updating it"
}

# Begin-ExakitStep <name> <description> - announces a step, returns $false
# (caller should skip) if already done AND what it installed is still there.
#
# A step is skipped only when the manifest tick and the disk agree. When the tick
# says done but Get-ExakitStepArtifactState proves the artifact is gone, the step
# is announced and run again - that is what makes "re-running the installer is
# safe and resumes" (AGENTS.md) true even after something removed an artifact
# from under a completed install.
function Begin-ExakitStep {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Description)
    $script:ExakitActiveLabel = $Description   # spinner label for Invoke-ExakitLogged in this step
    # On disk too, best-effort: `exakit status` reads it back as "installing
    # (step X)" while the installer runs. Twin of the same write in begin_step.
    try { Set-ExakitManifestValue "install.current_step" $Name } catch { }
    $rerun = $false
    # Cleared before every judgement so one step's reason cannot be reported
    # against the next; Get-ExakitStepArtifactState sets it when it has a
    # better explanation than the generic line below. Twin of
    # EXAKIT_STEP_RERUN_REASON.
    $script:ExakitStepRerunReason = ""
    $script:ExakitStepRerunQuiet = $false
    if (Test-ExakitStepDone $Name) {
        # A tick says "installed", not "current": a launcher that is merely
        # BEHIND is present on disk, so the version is asked before the
        # artifact. Twin of the same question in begin_step.
        $drift = "" + (Get-ExakitStepVersionDrift $Name)
        if ($drift) {
            $script:ExakitStepRerunReason = $drift
            $rerun = $true
        # "unknown" (and "present") keep the manifest's answer: only a proven
        # "missing" is allowed to override the tick.
        } elseif ((Get-ExakitStepArtifactState $Name) -eq "missing") {
            $rerun = $true
        } elseif ($script:ExakitStepGroup) {
            # An item of a grouped step: one line at the item column, under the
            # group's heading - unless the item is already open (the bar), in
            # which case its own tick is that line.
            if ($null -eq $script:ExakitItemHeld) {
                Write-ExakitItemLine ($script:UiOk + $script:UiTick + $script:UiReset) $Description "" "already done, skipping"
            }
            Write-ExakitLog "OK" "$Description - already done, skipping"
            return $false
        } else {
            Ok "$Description - already done, skipping"
            return $false
        }
    }
    # In a grouped step the group printed the heading; the item draws itself.
    if ($script:ExakitStepGroup) { Write-ExakitLog "STEP" $Description }
    else { Write-ExakitStepHeading $Description }
    if ($rerun -and -not $script:ExakitStepRerunQuiet) {
        if ($script:ExakitStepRerunReason) {
            Info "Recorded as done, but $($script:ExakitStepRerunReason)"
        } else {
            Info "Recorded as done, but what it installed is missing - running it again"
        }
    }
    return $true
}

# Set-ExakitCmdShim - (re)write the `exakit` command in the bin directory.
#
# The bare command must be ONLY this .cmd shim: when an exakit.ps1 also sits on
# PATH, PowerShell resolves the .ps1 first, which routes around the shim's
# -ExecutionPolicy Bypass and fails on default-policy systems. The shim therefore
# targets the kit's copy by absolute path. Both the installer and the kit
# self-update write it, so the content lives here rather than in two places.
function Get-ExakitCmdShimContent {
    param([Parameter(Mandatory)][string]$PsTarget)
    # %USERPROFILE% rather than the expanded path, whenever the target sits under
    # it. cmd.exe reads a .cmd in the console's OEM code page while PowerShell
    # 5.1 writes one in the ANSI code page, so a home such as
    # C:\Users\Mueller\... crossed two different code pages on the way to
    # cmd.exe and the shim ended up pointing at a path that does not exist - an
    # `exakit` command that cannot find its own target. cmd expands the variable
    # itself at run time, which keeps the bytes on disk pure ASCII and takes both
    # code pages out of the question.
    $target = $PsTarget
    $profileDir = $env:USERPROFILE
    if ($profileDir) {
        $profileDir = $profileDir.TrimEnd([char]92)
        if ($target.StartsWith($profileDir + [string][char]92, [System.StringComparison]::OrdinalIgnoreCase)) {
            $target = "%USERPROFILE%" + $target.Substring($profileDir.Length)
        }
    }
    # Self-cleaning: a shim whose target is gone is a leftover of an uninstall
    # whose deferred delete never ran (the detached cleaner was killed with the
    # console's job, or the delete failed). Rather than fail with powershell's
    # "-File parameter does not exist", it says so and deletes itself.
    # `(goto) 2>nul` ends the batch context first, so cmd.exe never re-reads the
    # deleted file; the rest of that line was already parsed and still runs.
    # `cmd /c exit 1` sets the exit code without `exit`, which would close an
    # interactive cmd.exe once the batch context is gone. A label and goto, not a
    # parenthesised if-block, because the message itself contains parentheses.
    #
    # `exakit exasol <args>` does not go through the -File binder, which takes
    # and drops the launcher's own options (-d, -c, -v, -o): the line goes over
    # as it was typed, and exakit.ps1 splits it.
    $nl = "`r`n"
    return "@echo off" + $nl +
        "if exist `"$target`" goto run" + $nl +
        ">&2 echo exakit is no longer installed here (its files are gone), so this leftover launcher (`"%~f0`") removes itself now. To install exakit again, run the installer from the starter kit README." + $nl +
        "(goto) 2>nul & del `"%~f0`" & cmd /c exit 1" + $nl +
        ":run" + $nl +
        "if /i not `"%~1`"==`"exasol`" goto kit" + $nl +
        "setlocal DisableDelayedExpansion" + $nl +
        "set EXAKIT_EXASOL_LINE=%*" + $nl +
        "powershell -NoProfile -ExecutionPolicy Bypass -File `"$target`" exasol" + $nl +
        "exit /b %errorlevel%" + $nl +
        ":kit" + $nl +
        "powershell -NoProfile -ExecutionPolicy Bypass -File `"$target`" %*" + $nl
}

# Get-ExakitOemEncoding - the console code page cmd.exe reads a batch file in.
# One resolution for both halves of the shim: the writer used it and the
# currency check did not, so on a non-ASCII path the check decoded OEM bytes as
# ANSI, never matched, and answered "not current" on every single run.
# $null on a machine whose OEM code page cannot be resolved; both callers then
# fall back to their pre-OEM behaviour rather than losing the shim.
function Get-ExakitOemEncoding {
    try {
        return [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    } catch {
        return $null
    }
}

# Write-ExakitCmdFile <path> <text> - a .cmd file cmd.exe reads as written:
# the user's profile folded into %USERPROFILE% (cmd expands it at run time, so
# the bytes stay ASCII for any user name) and the rest in the console's OEM
# code page. The Startup entry was written -Encoding Ascii with the full path,
# so a user named Mueller with an umlaut got `?` in the launcher path and the
# database never started at login while status said autostart: true (audit
# WIN-01). Same treatment as Set-ExakitCmdShim.
function Write-ExakitCmdFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Text)
    $profileDir = "$env:USERPROFILE".TrimEnd([char]92)
    if ($profileDir) {
        $Text = [regex]::Replace($Text, [regex]::Escape($profileDir + [string][char]92), "%USERPROFILE%\", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    $oem = Get-ExakitOemEncoding
    if ($oem) { [System.IO.File]::WriteAllText($Path, $Text, $oem) }
    else { Set-Content -Path $Path -Value $Text -NoNewline }
}

# Write-ExakitCmdShimFile - the shim bytes, in the code page cmd.exe itself
# reads a batch file in. It only matters for a target the %USERPROFILE%
# substitution could not fold away - a kit installed outside the user profile
# under a non-ASCII path - but Set-Content's 5.1 default is the ANSI code page,
# which is the one code page cmd.exe will not be using. A machine whose OEM code
# page cannot be resolved falls back to the old behaviour rather than losing
# the shim.
function Write-ExakitCmdShimFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Content)
    $oem = Get-ExakitOemEncoding
    if ($oem) { [System.IO.File]::WriteAllText($Path, $Content, $oem) }
    else { Set-Content -Path $Path -Value $Content -NoNewline }
}

# Get-ExakitShimLauncherPids - the processes that must exit before exakit.cmd
# may be replaced, or an empty list when this process was not started by it.
#
# cmd.exe does not hold a batch file in memory: after each command returns it
# re-opens the file and resumes reading at the byte offset it had reached. An
# `exakit update` (or `exakit repair-runtime`, which re-runs setup-windows.ps1)
# that rewrote exakit.cmd in place therefore had cmd.exe read the NEW file from
# the OLD shim's offset - which lands inside the self-cleaning line, so cmd ran
# a fragment of it and deleted the shim it had just been given.
#
# Walks the parent chain from this process. Any process whose command line
# names exakit.cmd or the kit's setup\exakit.ps1 means the shim is in the chain;
# the list is then this process plus every ancestor up to the first cmd.exe.
# A cmd.exe whose own command line does not name the shim is an interactive
# shell that ran it in-process: it never exits, so it is not waited for (the
# batch it was running finishes within moments of its child returning).
# A chain with no cmd.exe at all (exakit.ps1 started directly by a scheduled
# task, an agent or CI) has nothing reading exakit.cmd, so it is not under the
# shim: waiting on its ancestors would wait on explorer.exe until logout.
#
# Fail safe: when the chain cannot be read (the WMI query fails), the answer is
# "under the shim" with this process to wait for - deferring the swap costs one
# helper, writing in place under a running shim deletes it.
function Get-ExakitShimLauncherPids {
    param([string]$ShimPath)
    $chain = @()
    $launched = $false
    $foundCmd = $false
    $cur = $PID
    for ($depth = 0; $depth -lt 12 -and $cur; $depth++) {
        try {
            $p = Get-CimInstance Win32_Process -Filter "ProcessId=$cur" -ErrorAction Stop
        } catch {
            $launched = $true
            $foundCmd = $true
            $chain += [int]$PID
            break
        }
        if (-not $p) { break }
        $cl = "$($p.CommandLine)"
        $namesShim = ($ShimPath -and $cl.IndexOf($ShimPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                     ($cl.IndexOf("exakit.cmd", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                     ($cl.IndexOf("\setup\exakit.ps1", [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        if ($namesShim) { $launched = $true }
        $isCmd = ("$($p.Name)" -ieq "cmd.exe")
        if ($isCmd) {
            $foundCmd = $true
            if ($cl.IndexOf("exakit.cmd", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $chain += [int]$cur }
            break
        }
        $chain += [int]$cur
        $cur = [int]$p.ParentProcessId
    }
    if (-not $launched -or -not $foundCmd) { return @() }
    return @($chain | Sort-Object -Unique)
}

# Start-ExakitDetachedPowerShell - run a script in a hidden PowerShell that
# outlives this process. Win32_Process.Create first: WMI creates the process, so
# it is outside this process's job object and survives an agent or console that
# kills the whole tree when it closes. Start-Process stays as the fallback.
# Returns $true when one of the two started it.
function Start-ExakitDetachedPowerShell {
    param([Parameter(Mandatory)][string]$Script)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Script))
    try {
        $cimArgs = @{ CommandLine = "powershell.exe -NoProfile -WindowStyle Hidden -EncodedCommand $encoded" }
        try {
            $cimArgs.ProcessStartupInformation = New-CimInstance -ClassName Win32_ProcessStartup -Namespace root/cimv2 -ClientOnly -Property @{ ShowWindow = [uint16]0 }
        } catch { }
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments $cimArgs -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { return $true }
    } catch { }
    try {
        Start-Process -FilePath "powershell.exe" `
            -ArgumentList @("-NoProfile", "-WindowStyle", "Hidden", "-EncodedCommand", $encoded) `
            -WindowStyle Hidden | Out-Null
        return $true
    } catch { }
    return $false
}

# Set-ExakitCmdShim - write the shim, never in place under a running exakit.cmd.
#
# A current shim is left alone. Outside the shim (install.ps1, a direct
# setup-windows.ps1 run) it is written in place. Under it (exakit update,
# exakit repair-runtime, anything Get-ExakitShimLauncherPids finds the shim
# behind, or any other process whose command line names exakit.cmd's path) the
# new content goes to exakit.cmd.new and a detached helper moves it over
# exakit.cmd once all of those have exited. If no helper can be
# started, exakit.cmd.new is removed and the old shim - which still works - is
# kept; the next update or install tries again.
function Set-ExakitCmdShim {
    param([Parameter(Mandatory)][string]$PsTarget)
    New-Item -ItemType Directory -Force -Path $script:BinDir | Out-Null
    Remove-Item -Force (Join-Path $script:BinDir "exakit.ps1") -ErrorAction SilentlyContinue
    $shimPath = Join-Path $script:BinDir "exakit.cmd"
    $newPath = "$shimPath.new"
    $content = Get-ExakitCmdShimContent -PsTarget $PsTarget
    if ((Test-Path -LiteralPath $shimPath) -and (Test-ExakitCmdShimCurrent -PsTarget $PsTarget)) {
        Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
        return $shimPath
    }
    $waitPids = @()
    if (Test-Path -LiteralPath $shimPath) {
        # Own launcher chain, plus any other process running exakit.cmd by its
        # path right now (a second window's `exakit start`, a Startup entry),
        # plus a PowerShell running the kit's exakit.ps1: an `exakit` typed at
        # an interactive cmd.exe prompt shows only there, and that cmd.exe
        # reads exakit.cmd again when it exits. Waited for, never stopped.
        $waitPids = @(@(Get-ExakitShimLauncherPids -ShimPath $shimPath) +
                      @(Get-ExakitLauncherRunningPids -Path $shimPath) +
                      @(Get-ExakitKitScriptRunningPids -Path $PsTarget) | Sort-Object -Unique)
    }
    if ($waitPids.Count -eq 0) {
        # Not under the shim: in place, and a leftover .new from an earlier
        # deferred swap that never ran is dropped rather than applied later.
        Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
        Write-ExakitCmdShimFile -Path $shimPath -Content $content
        return $shimPath
    }
    Write-ExakitCmdShimDeferred -ShimPath $shimPath -Content $content -WaitPids $waitPids -Recheck -RecheckScript $PsTarget | Out-Null
    return $shimPath
}

# Invoke-ExakitFileReplace -New <path> -Target <path> - one atomic File.Replace
# of Target by New, with no backup. NullString, not a plain null: PowerShell
# passes null to a string parameter as an empty string, which Replace rejects
# as a backup path. Its own function so the deferred helper (which embeds this
# definition) and Complete-ExakitAddonLauncherUpdate share it, and the tests
# can make it fail the way ReplaceFile documents for 1176/1177: Target gone,
# New still under its own name.
function Invoke-ExakitFileReplace {
    param([Parameter(Mandatory)][string]$New, [Parameter(Mandatory)][string]$Target)
    [System.IO.File]::Replace($New, $Target, [System.Management.Automation.Language.NullString]::Value)
}

# Write-ExakitCmdShimDeferred - stage exakit.cmd.new and hand the rename to a
# detached helper that waits for -WaitPids first. $true when the helper started.
#
# -WaitTimeoutSeconds 0 waits for -WaitPids without a limit. -Recheck makes the
# helper, once those are gone, look again for any process whose command line
# names -ShimPath and wait for it too before the move: an add-on launcher may be
# started again (exakit start) in the moment between its old copy exiting and
# the swap. -RecheckScript also counts a powershell.exe / pwsh.exe whose
# command line names that script as a path token (Get-ExakitKitScriptRunningPids).
# -Label names the file in the log.
function Write-ExakitCmdShimDeferred {
    param(
        [Parameter(Mandatory)][string]$ShimPath,
        [Parameter(Mandatory)][string]$Content,
        [int[]]$WaitPids = @(),
        [int]$WaitTimeoutSeconds = 0,
        [switch]$Recheck,
        [string]$RecheckScript = "",
        [string]$Label = "exakit.cmd"
    )
    $newPath = "$ShimPath.new"
    try {
        Write-ExakitCmdShimFile -Path $newPath -Content $Content
    } catch {
        Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
        return $false
    }
    $pidList = (@($WaitPids) + @(0)) -join ','
    $qShim = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($ShimPath)
    $qNew = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($newPath)
    $timeoutArg = ""
    if ($WaitTimeoutSeconds -gt 0) { $timeoutArg = " -Timeout $WaitTimeoutSeconds" }
    $recheckBlock = ""
    if ($Recheck) {
        $qScriptRe = ""
        if ($RecheckScript) {
            $qScriptRe = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent(
                '(^|["\s])' + [regex]::Escape($RecheckScript) + '(["\s]|$)')
        }
        $recheckBlock = @"
`$scriptRe = '$qScriptRe'
for (`$r = 0; `$r -lt 1000; `$r++) {
    `$busy = @()
    try { `$busy = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object { `$_.ProcessId -ne `$PID -and (("" + `$_.CommandLine).IndexOf('$qShim', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or (`$scriptRe -and @('powershell.exe', 'pwsh.exe') -contains ("" + `$_.Name).ToLowerInvariant() -and [regex]::IsMatch("" + `$_.CommandLine, `$scriptRe, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase))) } | ForEach-Object { [int]`$_.ProcessId }) } catch {}
    if (`$busy.Count -eq 0) { break }
    foreach (`$id in `$busy) { try { Wait-Process -Id `$id$timeoutArg -ErrorAction SilentlyContinue } catch {} }
    Start-Sleep -Milliseconds 500
}
"@
    }
    $replaceBody = "" + ${function:Invoke-ExakitFileReplace}
    # Pids are waited on by number. A waited pid that exits and is reused by an
    # unrelated process keeps the helper waiting on that one (until logout, for
    # a long-lived process), and the alive check below then skips the swap.
    # Both are the safe direction: the old file stays and the next update
    # tries again; a reused pid can never make a live copy look gone.
    $deferred = @"
foreach (`$id in @($pidList)) { if (`$id) { try { Wait-Process -Id `$id$timeoutArg -ErrorAction SilentlyContinue } catch {} } }
Start-Sleep -Milliseconds 1500
$recheckBlock
# NEVER swap under a running copy: cmd.exe resumes a batch file at its old byte
# offset, and the new content there can be the self-delete line. If a waited
# process is still alive (a bounded wait ran out), keep the old file.
foreach (`$id in @($pidList)) { if (`$id -and (Get-Process -Id `$id -ErrorAction SilentlyContinue)) { Remove-Item -Force -LiteralPath '$qNew' -ErrorAction SilentlyContinue; exit } }
# One atomic File.Replace: it needs the target to exist, so a target removed
# meanwhile (an uninstall ran) is never brought back, and there is no moment
# with no file at the target. Target gone before the Replace: .new is dropped.
# A Replace that fails and leaves the target gone with .new still there
# (ReplaceFile's 1176/1177): the target existed a moment ago, so .new is moved
# onto it, and never dropped. Any other failure (a scanner holding .new): the
# old file and .new both stay.
    function Invoke-ExakitFileReplace {
$replaceBody
}
`$half = `$false
for (`$n = 0; `$n -lt 20; `$n++) {
    if (-not (Test-Path -LiteralPath '$qNew')) { break }
    if (-not `$half) {
        if (-not (Test-Path -LiteralPath '$qShim')) { Remove-Item -Force -LiteralPath '$qNew' -ErrorAction SilentlyContinue; break }
        try { Invoke-ExakitFileReplace -New '$qNew' -Target '$qShim'; break } catch { `$half = -not (Test-Path -LiteralPath '$qShim') }
    }
    if (`$half) { try { Move-Item -LiteralPath '$qNew' -Destination '$qShim' -ErrorAction Stop; break } catch {} }
    Start-Sleep -Milliseconds 500
}
"@
    if (Start-ExakitDetachedPowerShell -Script $deferred) {
        Write-ExakitLog "INFO" "$Label refresh staged; it is swapped in once the running copy exits"
        return $true
    }
    Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
    Write-ExakitLog "WARN" "Could not start the $Label refresh helper; the current $Label is kept"
    return $false
}

# Get-ExakitAddonLauncherGuard <id> <target> - the self-cleaning head of a
# marketplace add-on's .cmd launcher, the same pattern as exakit.cmd: a
# launcher whose target is gone is a leftover of an uninstall that did not
# finish, so it says so and deletes itself instead of failing on a missing
# executable. `(goto) 2>nul` leaves the batch context first, so cmd.exe never
# re-reads the deleted file; `cmd /c exit 1` sets the exit code without
# closing an interactive cmd.exe. A label and goto, not a parenthesised
# if-block, because the message contains parentheses. The label is
# kit-prefixed so it cannot collide with one in the launcher body.
function Get-ExakitAddonLauncherGuard {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][string]$Target)
    return @(
        "if exist `"$Target`" goto exakit_target_ok"
        ">&2 echo $Id is no longer installed (its files are gone), so this leftover launcher (`"%~f0`") removes itself now. To add it again: exakit marketplace"
        "(goto) 2>nul & del `"%~f0`" & cmd /c exit 1"
        ":exakit_target_ok"
    )
}

# Get-ExakitLauncherRunningPids <path> - processes (other than this one) whose
# command line names the launcher's path: a cmd.exe running it right now. An
# empty list where processes cannot be listed.
#
# Known blind spot: a launcher typed by name at an interactive cmd.exe prompt
# runs inside that cmd.exe, whose command line is just "cmd.exe" - Windows
# exposes no record of which batch file an interactive shell is executing, and
# the launcher's child names the add-on's target, not the launcher. Such a run
# is not detected, and an add-on update writes that launcher in place. The
# Startup entry, exakit start and a cmd /c run all name the path and are found.
#
# The deferred swap waits for what this finds with no time limit, so the blind
# spot matters there too: the swap lands whenever the waited copy exits, and a
# run typed by name at another interactive prompt at that moment is not seen.
# For exakit.cmd that run's PowerShell child names the kit's exakit.ps1 and is
# waited for (Get-ExakitKitScriptRunningPids); an add-on launcher typed by
# name has no such witness. Accepted: it needs a second, concurrent run typed
# at a prompt in the instant of the swap.
function Get-ExakitLauncherRunningPids {
    param([Parameter(Mandatory)][string]$Path)
    $found = @()
    try { $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { return @() }
    foreach ($p in $procs) {
        if ([int]$p.ProcessId -eq $PID) { continue }
        # Only cmd.exe interprets a batch file, so only cmd.exe is a running
        # copy. An editor or viewer with the launcher open names the path too,
        # and must not hold a launcher update back.
        if (("" + $p.Name).ToLowerInvariant() -ne "cmd.exe") { continue }
        $cl = "" + $p.CommandLine
        if ($cl -and $cl.IndexOf($Path, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $found += [int]$p.ProcessId }
    }
    return @($found | Sort-Object -Unique)
}

# Get-ExakitKitScriptRunningPids <path> - powershell.exe / pwsh.exe processes
# (other than this one) whose command line names the kit's exakit.ps1 <path> as
# a path token (at the start or after a quote or space, and followed by a
# quote, a space or the end), so <path>.bak or X<path> is no match. Used only
# to WAIT before a shim swap, never to stop anything. An empty list where
# processes cannot be listed.
function Get-ExakitKitScriptRunningPids {
    param([string]$Path)
    if (-not $Path) { return @() }
    $re = '(^|["\s])' + [regex]::Escape($Path) + '(["\s]|$)'
    $found = @()
    try { $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { return @() }
    foreach ($p in $procs) {
        if ([int]$p.ProcessId -eq $PID) { continue }
        if (@("powershell.exe", "pwsh.exe") -notcontains ("" + $p.Name).ToLowerInvariant()) { continue }
        if ([regex]::IsMatch("" + $p.CommandLine, $re, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) { $found += [int]$p.ProcessId }
    }
    return @($found | Sort-Object -Unique)
}

# Write-ExakitAddonLauncher <path> <content> - write an add-on .cmd launcher,
# never in place while a cmd.exe runs it. cmd.exe resumes a batch file at the
# byte offset it had reached, so rewriting a running launcher (dash-server runs
# for as long as the server does) makes it resume inside the new content -
# possibly inside the self-cleaning line. Same bytes already on disk: nothing
# to do. Running: staged as <path>.new and swapped in by a detached helper
# once every copy has exited (Write-ExakitCmdShimDeferred). Otherwise in place,
# dropping a leftover .new. Throws only when the in-place write fails; a
# helper that cannot start keeps the current, working launcher. Answers
# "staged" when the new launcher waits in <path>.new for the running copy to
# exit (a logoff can end the helper first: Complete-ExakitAddonLauncherUpdate
# applies it at the next start), "written" otherwise.
function Write-ExakitAddonLauncher {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Content)
    $newPath = "$Path.new"
    if (Test-Path -LiteralPath $Path) {
        $oem = Get-ExakitOemEncoding
        if ($oem) { $want = $oem.GetBytes($Content) }
        else { $want = [System.Text.Encoding]::Default.GetBytes($Content) }
        $same = $false
        try {
            $have = [System.IO.File]::ReadAllBytes($Path)
            if ($have.Length -eq $want.Length) {
                $same = $true
                for ($i = 0; $i -lt $want.Length; $i++) { if ($have[$i] -ne $want[$i]) { $same = $false; break } }
            }
        } catch { $same = $false }
        if ($same) {
            Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
            return "written"
        }
        $running = @(Get-ExakitLauncherRunningPids -Path $Path)
        if ($running.Count -gt 0) {
            if (Write-ExakitCmdShimDeferred -ShimPath $Path -Content $Content -WaitPids $running `
                -WaitTimeoutSeconds 0 -Recheck -Label (Split-Path -Leaf $Path)) { return "staged" }
            return "written"
        }
    }
    Remove-Item -Force -LiteralPath $newPath -ErrorAction SilentlyContinue
    Write-ExakitCmdShimFile -Path $Path -Content $Content
    return "written"
}

# Complete-ExakitAddonLauncherUpdate <path> - just before the kit starts an
# add-on launcher: a <path>.new that Write-ExakitAddonLauncher staged while a
# copy ran (its helper ended at a logoff, or the copy was stopped for this very
# restart) is applied now, but only when no copy runs (the writer's own check)
# and <path> itself still exists. The same atomic File.Replace as the helper;
# on failure both files stay and the current launcher starts. A failure that
# leaves <path> gone with .new still there (ReplaceFile's 1176/1177) moves .new
# onto <path>: it existed a moment ago.
function Complete-ExakitAddonLauncherUpdate {
    param([Parameter(Mandatory)][string]$Path)
    $newPath = "$Path.new"
    if (-not (Test-Path -LiteralPath $newPath)) { return }
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if (@(Get-ExakitLauncherRunningPids -Path $Path).Count -gt 0) { return }
    try { Invoke-ExakitFileReplace -New $newPath -Target $Path } catch {
        if (-not (Test-Path -LiteralPath $Path) -and (Test-Path -LiteralPath $newPath)) {
            Move-Item -LiteralPath $newPath -Destination $Path -ErrorAction SilentlyContinue
        }
    }
}

# Test-ExakitCmdShimCurrent - is the installed shim the one this kit would write?
#
# The twin of the bash side's copy comparison, and needed for the same reason: the
# exakit_helper step flag records "installed", not "current", so a re-run over an
# older install skips the step with the flag already set. Windows gets off lighter
# because the shim only points AT the kit copy, which install.ps1 has just
# replaced - but a shim written by an older kit, or aimed at a path that has since
# moved, still has to be rewritten.
function Test-ExakitCmdShimCurrent {
    param([Parameter(Mandatory)][string]$PsTarget)
    $shimPath = Join-Path $script:BinDir "exakit.cmd"
    if (-not (Test-Path $shimPath)) { return $false }
    $content = Get-ExakitCmdShimContent -PsTarget $PsTarget
    # Compared as BYTES against what Set-ExakitCmdShim would write, in the same
    # encoding it writes with. Get-Content -Raw decodes in the ANSI code page on
    # 5.1 - precisely the one the writer exists to avoid - so the two halves
    # disagreed by construction the moment the shim held a non-ASCII path.
    $oem = Get-ExakitOemEncoding
    try {
        $actualBytes = [System.IO.File]::ReadAllBytes($shimPath)
    } catch {
        return $false
    }
    if ($oem) { $expectedBytes = $oem.GetBytes($content) }
    else { $expectedBytes = [System.Text.Encoding]::Default.GetBytes($content) }
    if ($actualBytes.Length -ne $expectedBytes.Length) { return $false }
    for ($i = 0; $i -lt $expectedBytes.Length; $i++) {
        if ($actualBytes[$i] -ne $expectedBytes[$i]) { return $false }
    }
    return $true
}

# ---------------------------------------------------------------------------
# After-command update notice
# ---------------------------------------------------------------------------
# One dim line on stderr, after an unrelated command, when the maintainers have
# flagged a pending change as recommended or critical. Everything about it is
# deliberately conservative: a normal bump never interrupts anyone, the notice
# appears at most once a day, it never speaks unless stderr is a terminal, and
# EXAKIT_NO_UPDATE_NOTICE=1 silences it for good.
#
# Twin of exakit_notice_after_command in setup/lib/common.sh, including the state
# file, so the once-a-day budget is the same file on both platforms.
$script:NoticeState = if ($env:EXAKIT_NOTICE_STATE) { $env:EXAKIT_NOTICE_STATE } else { Join-Path $script:CacheDir "notice-state.json" }
# 0 = after every command; see the note on EXAKIT_NOTICE_INTERVAL in common.sh.
$script:NoticeInterval = 0
if ($env:EXAKIT_NOTICE_INTERVAL -match '^[0-9]+$') { $script:NoticeInterval = [int]$env:EXAKIT_NOTICE_INTERVAL }

# The twin of the bash notice plan cache. Working out WHAT to say costs a live
# probe per component; the answer barely changes, so it is computed occasionally and
# printed from a cached plan. See the note on EXAKIT_NOTICE_PLAN in common.sh for
# what the cache can and cannot notice.
$script:NoticePlanPath = Join-Path $script:CacheDir "notice-plan"
if ($env:EXAKIT_NOTICE_PLAN) { $script:NoticePlanPath = $env:EXAKIT_NOTICE_PLAN }
$script:NoticePlanTtl = 900
if ($env:EXAKIT_NOTICE_PLAN_TTL -match '^[0-9]+$') { $script:NoticePlanTtl = [int]$env:EXAKIT_NOTICE_PLAN_TTL }

# Content, not timestamps: an update that rewrote the manifest in the same second
# the plan was written must still retire it.
function Get-ExakitNoticeSignature {
    # The kit's own copy of the document counts too: it is the tier that answers when
    # there is no cache, and a self-update replaces it.
    $baked = Join-Path $script:ExakitHome "kit\versions.json"
    $parts = @()
    foreach ($file in @($script:ManifestPath, $script:VersionsCachePath, $baked)) {
        if ($file -and (Test-Path $file)) {
            try {
                # Left on the cmdlet on purpose, unlike Get-ExakitSha256: this
                # is a cache key for the update notice, the catch below already
                # degrades to "" when it cannot be computed, and nothing is
                # trusted on the strength of it.
                $parts += (Get-FileHash -Path $file -Algorithm MD5 -ErrorAction Stop).Hash
            } catch {
                $parts += ""
            }
        } else {
            $parts += ""
        }
    }
    return ($parts -join ":")
}

function Get-ExakitNoticePlanField {
    param([Parameter(Mandatory)][string]$Name)
    if (-not (Test-Path $script:NoticePlanPath)) { return "" }
    foreach ($line in (Get-Content -Path $script:NoticePlanPath -ErrorAction SilentlyContinue)) {
        if ($line.StartsWith("$Name=")) { return $line.Substring($Name.Length + 1) }
    }
    return ""
}

function Test-ExakitNoticePlanFresh {
    if (-not (Test-Path $script:NoticePlanPath)) { return $false }
    if ((Get-ExakitNoticePlanField -Name "sig") -ne (Get-ExakitNoticeSignature)) { return $false }
    $at = Get-ExakitNoticePlanField -Name "computed_at"
    if ($at -notmatch '^[0-9]+$') { return $false }
    $now = [int][double]::Parse((Get-Date -UFormat %s))
    return (($now - [int]$at) -lt $script:NoticePlanTtl)
}

function Write-ExakitNoticePlan {
    param([string[]]$Light, [string]$LightWorst, [string[]]$Heavy, [string]$HeavyWorst)
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $script:NoticePlanPath) | Out-Null
        $now = [int][double]::Parse((Get-Date -UFormat %s))
        $lines = @(
            "computed_at=$now",
            "sig=$(Get-ExakitNoticeSignature)",
            "light=$($Light -join ', ')",
            "light_worst=$LightWorst",
            "heavy=$($Heavy -join ', ')",
            "heavy_worst=$HeavyWorst"
        )
        Set-Content -Path $script:NoticePlanPath -Value $lines
    } catch { }
}

# Get-ExakitNoticeStillBehind - the names from a cached candidate list that are
# genuinely still behind.
#
# The advertised version travels with each candidate, so this needs no document and
# no severity lookup: probe what is installed, compare, drop whatever caught up. A
# plan written while a component was mid-install used to keep announcing an update
# the user had already taken, and contradicted `exakit version` seconds later.
function Get-ExakitNoticeStillBehind {
    param([string]$Entries)
    if (-not $Entries) { return @() }
    $survivors = @()
    foreach ($entry in ($Entries -split ",")) {
        $trimmed = $entry.Trim()
        if (-not $trimmed) { continue }
        $name = $trimmed
        $want = ""
        if ($trimmed.Contains(":")) {
            $name = $trimmed.Substring(0, $trimmed.IndexOf(":"))
            $want = $trimmed.Substring($trimmed.IndexOf(":") + 1)
        }
        # Only the cheap readings are taken again here, on the prompt's time: a
        # version the manifest records, or a binary that prints its own. The
        # pyexasol import and an add-on's module (a Python start each, and for
        # Exasol for VS Code the editor's CLI) are not - their entries stand as
        # the plan wrote them. Every change the kit makes to them rewrites the
        # manifest, which retires the plan anyway. Twin of the same case in
        # _exakit_notice_still_behind.
        if (@("exakit", "runtime", "personal", "exapump", "uv", "mcp", "skills", "kit2") -notcontains $name) {
            $survivors += $name
            continue
        }
        if (-not $want) {
            # A plan from before versions travelled with the names: keep it rather
            # than silently dropping a real pending update.
            $survivors += $name
            continue
        }
        $now = Get-ExakitComponentCurrent $name
        if (-not (Test-ExakitComponentManaged $name)) { continue }
        if (-not $now -or $now -eq "unknown" -or (Test-ExakitVersionSame $now $want)) { continue }
        # "Caught up" is not only "landed on exactly the advertised version" - an
        # install that overshot it has nothing pending either. Testing equality
        # alone kept such a component alive as a candidate, so a cached plan went
        # on announcing an update on every command with nothing able to clear it.
        if (Test-ExakitVersionNewer -Latest $now -Current $want) { continue }
        $survivors += $name
    }
    return $survivors
}

# Shared renderer for fresh and cached notices.
function Write-ExakitNoticeLines {
    param([string[]]$Light, [string]$LightWorst, [string[]]$Heavy, [string]$HeavyWorst)
    if ($Light.Count -eq 0 -and $Heavy.Count -eq 0) { return }
    $dim = $script:UiDim
    $reset = $script:UiReset
    [Console]::Error.WriteLine("")
    if ($Light.Count -gt 0) {
        # One plain sentence, the command in green; which components are pending
        # is what `exakit version` and `exakit update --check` show.
        $ok = $script:UiOk
        [Console]::Error.WriteLine("${dim}Updates are available to your starterkit. Run ${ok}exakit update${reset}${dim} to upgrade anytime.$reset")
    }
    if ($Heavy.Count -gt 0) {
        # Never "run update now" for the runtime: it stops the database, so the user
        # picks the moment after seeing what it involves.
        $word = Get-ExakitNoticeWord $HeavyWorst
        [Console]::Error.WriteLine("$dim$word update is available for $($Heavy -join ', ') - requires stopping the database, details:  exakit version$reset")
    }
    # No "silence this with ..." footer - twin of _exakit_notice_say. The env var
    # still works; the help page documents it.
    Set-ExakitNoticeShown
}

function Test-ExakitNoticeDue {
    if (-not (Test-Path $script:NoticeState)) { return $true }
    try {
        $state = Get-Content $script:NoticeState -Raw | ConvertFrom-Json
    } catch {
        return $true
    }
    $last = Get-ManifestValue -Manifest $state -Path "last_shown"
    if (-not ($last -is [int] -or $last -is [long])) { return $true }
    $epoch = [int][double]::Parse((Get-Date -UFormat %s))
    return (($epoch - $last) -ge $script:NoticeInterval)
}

# Atomic, and never a reason for a command to fail: an unwritable cache directory
# just means the notice repeats.
function Set-ExakitNoticeShown {
    try {
        New-Item -ItemType Directory -Force -Path (Split-Path $script:NoticeState -Parent) | Out-Null
        $epoch = [int][double]::Parse((Get-Date -UFormat %s))
        $tmp = "$($script:NoticeState).tmp.$PID"
        Set-Content -Path $tmp -Value ("{`n  ""last_shown"": $epoch`n}")
        Move-Item -Force $tmp $script:NoticeState
    } catch { }
}

# A notice may never make an unrelated command feel slow. The cache is normally
# warm; when it is not, this is one very short attempt that gives up almost at once.
function Update-ExakitNoticeCache {
    if (Test-ExakitVersionsCacheFresh) { return }
    # NOT -Force. Forcing here walked straight past the failed-attempt stamp, so
    # on a network that cannot reach the manifest the notice paid the timeout on
    # every single command - which is precisely what the line above this function
    # promises it will never do. Without -Force the stamp is honoured: one
    # attempt, then silence until the cooldown expires.
    # Two seconds is the budget, matching what the bash twin passes to curl.
    # Silence on failure: the notice simply does not appear.
    try { Update-ExakitVersionsCache -TimeoutSec 2 | Out-Null } catch { }
}

function Get-ExakitNoticeWord {
    param([string]$Severity)
    if ($Severity -eq "critical") { return "A critical" }
    if ($Severity -eq "recommended") { return "A recommended" }
    # A routine bump says nothing about urgency, because it has none to claim.
    return "An"
}

# Show-ExakitUpdateNotice - the whole notice, gates included. Never throws and
# never changes what the command before it reported.
function Show-ExakitUpdateNotice {
    if ($env:EXAKIT_NO_UPDATE_NOTICE -eq "1") { return }
    # A run the person stopped with Ctrl+C ends now: no version lookup, no wait,
    # no notice after it. The next command they run says it instead.
    if ($script:ExakitUserInterrupted) { return }
    if ($script:VersionPolicy -ne "manifest") { return }
    # stderr must be a terminal: a notice has no business in a log file, a pipe, or
    # a CI transcript.
    try { if ([Console]::IsErrorRedirected) { return } } catch { return }
    if (-not (Test-Path $script:ManifestPath)) { return }
    if (-not (Test-ExakitNoticeDue)) { return }
    # (The two gates that used to stand here checked whether the component
    # readers existed at all, because they lived in the CLI and the installer
    # does not load it. They are in the shared layer now, so there is nothing
    # left to check. The notice is still only ever hooked from the dispatcher.)

    try {
        # WORKING OUT WHAT TO SAY NEVER HOLDS THE PROMPT. A stale or missing plan
        # is worked out by a detached process; this command waits for it at most
        # EXAKIT_NOTICE_WAIT seconds (default 1), prints it if it is ready, and
        # otherwise leaves it for the next command. Twin of the same wait in
        # exakit_notice_after_command, where the reason is told in full.
        if (-not (Test-ExakitNoticePlanFresh)) {
            if (-not (Start-ExakitNoticePlanRefresh)) { return }
        }
        $cachedLight = @()
        $cachedHeavy = @()
        $lightField = Get-ExakitNoticePlanField -Name "light"
        $heavyField = Get-ExakitNoticePlanField -Name "heavy"
        $cachedLight = Get-ExakitNoticeStillBehind -Entries $lightField
        $cachedHeavy = Get-ExakitNoticeStillBehind -Entries $heavyField
        $cachedLightWorst = Get-ExakitNoticePlanField -Name "light_worst"
        $cachedHeavyWorst = Get-ExakitNoticePlanField -Name "heavy_worst"
        if (-not $cachedLightWorst) { $cachedLightWorst = "normal" }
        if (-not $cachedHeavyWorst) { $cachedHeavyWorst = "normal" }
        Write-ExakitNoticeLines -Light $cachedLight -LightWorst $cachedLightWorst `
            -Heavy $cachedHeavy -HeavyWorst $cachedHeavyWorst
    } catch { }
}

# Update-ExakitNoticePlan - work out the plan the long way and write it. Never
# prints: it runs in the detached process Start-ExakitNoticePlanRefresh starts.
# Twin of _exakit_notice_compute in common.sh.
function Update-ExakitNoticePlan {
    try {
        Update-ExakitNoticeCache
        if (-not (Resolve-ExakitVersionsDoc)) { return }
        # Severity is tracked per group, not once for the whole notice: a routine
        # exapump bump must not be announced as critical just because the runtime
        # happens to have a critical one pending in the same breath.
        $light = @()
        $heavy = @()
        $lightDetail = @()
        $heavyDetail = @()
        $lightWorst = "normal"
        $heavyWorst = "normal"
        foreach ($component in (Get-ExakitUpdateTargets -Target "all")) {
            $actual = Get-ExakitActualTarget $component
            $available = Get-ExakitComponentAvailable $actual
            if (-not $available) { continue }
            $current = Get-ExakitComponentCurrent $actual
            if (-not (Test-ExakitComponentManaged $actual)) { continue }
            if (-not $current -or $current -eq "unknown" -or $current -eq "not installed") { continue }
            if (Test-ExakitVersionSame $current $available) { continue }
            # Different is not the same as behind. An install that is PAST the
            # advertised version has nothing pending: the kit never moves a
            # component backwards, so `exakit version` renders that row as
            # "none" and `exakit update` says "keeping yours". Announcing an
            # update here made the three commands contradict each other, and
            # pointed the user at a command that could not do anything. Skipped
            # before severity is read, so the row cannot colour the group wording.
            if (Test-ExakitVersionNewer -Latest $current -Current $available) { continue }
            # Only what the maintainers flagged. A normal bump waits to be asked
            # about - and an advised rollback counts, which is the point of the flag.
            # Every pending update is announced, whatever its severity. Severity
            # still decides the WORDING, but no longer whether the user hears about
            # it at all: a routine bump that is never mentioned never gets applied.
            $severity = Get-ExakitComponentSeverity $actual
            if (Test-ExakitComponentHeavy $actual) {
                $heavy += $actual
                $heavyDetail += "${actual}:${available}"
                # normal < recommended < critical; normal must not self-promote.
                if ($severity -eq "critical") { $heavyWorst = "critical" }
                elseif ($severity -eq "recommended" -and $heavyWorst -ne "critical") { $heavyWorst = "recommended" }
            } else {
                $light += $actual
                $lightDetail += "${actual}:${available}"
                if ($severity -eq "critical") { $lightWorst = "critical" }
                elseif ($severity -eq "recommended" -and $lightWorst -ne "critical") { $lightWorst = "recommended" }
            }
        }
        # Written even when nothing is pending: "nothing to say" is exactly the
        # answer worth not recomputing on every command.
        Write-ExakitNoticePlan -Light $lightDetail -LightWorst $lightWorst -Heavy $heavyDetail -HeavyWorst $heavyWorst
    } catch { }
}

# Start-ExakitNoticePlanRefresh - start Update-ExakitNoticePlan in a detached
# PowerShell (one at a time: a refresh still working is waited on, not joined),
# then wait for a fresh plan at most EXAKIT_NOTICE_WAIT seconds. $true when the
# plan is ready to print. The child loads the CLI the way the tests do (help,
# silenced) and is handed this process's EXAKIT_* settings, because a process
# WMI creates does not inherit them. Twin of
# _exakit_notice_compute_in_background in common.sh.
function Start-ExakitNoticePlanRefresh {
    # Ready means written by that run: the plan for the files as they are now,
    # and no older than this command (a TTL of 0 never calls a plan fresh, but
    # still prints the one it waited for).
    $since = [int][double]::Parse((Get-Date -UFormat %s))
    $pidFile = "$($script:NoticePlanPath).pid"
    $running = $false
    try {
        $holder = "$(@(Get-Content -Path $pidFile -ErrorAction Stop)[0])".Trim()
        # A pid file older than two minutes names no refresh (one takes
        # seconds), whatever process holds that number now.
        $recent = (Get-Item -LiteralPath $pidFile).LastWriteTime -gt (Get-Date).AddMinutes(-2)
        if ($recent -and $holder -match '^[0-9]+$' -and (Get-Process -Id ([int]$holder) -ErrorAction SilentlyContinue)) { $running = $true }
    } catch { }
    if (-not $running) {
        $cli = Join-Path (Split-Path -Parent $PSScriptRoot) "exakit.ps1"
        if (-not (Test-Path $cli)) { return $false }
        $lines = New-Object System.Collections.ArrayList
        foreach ($item in @(Get-ChildItem Env: | Where-Object { $_.Name -like "EXAKIT_*" })) {
            $quotedValue = ("" + $item.Value).Replace("'", "''")
            [void]$lines.Add("`$env:$($item.Name) = '$quotedValue'")
        }
        $quotedPid = $pidFile.Replace("'", "''")
        $quotedCli = $cli.Replace("'", "''")
        [void]$lines.Add("try { Set-Content -Path '$quotedPid' -Value `$PID } catch { }")
        [void]$lines.Add("try { . '$quotedCli' help *> `$null; Update-ExakitNoticePlan *> `$null } catch { }")
        [void]$lines.Add("Remove-Item -Force -Path '$quotedPid' -ErrorAction SilentlyContinue")
        $script = $lines -join "`n"
        $started = $false
        if ($env:OS -eq "Windows_NT") {
            $started = Start-ExakitDetachedPowerShell -Script $script
        } else {
            # PowerShell off Windows (the test suites): the same script in this
            # PowerShell's own executable.
            try {
                $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
                Start-Process -FilePath (Get-Process -Id $PID).Path `
                    -ArgumentList @("-NoProfile", "-NonInteractive", "-EncodedCommand", $encoded) | Out-Null
                $started = $true
            } catch { }
        }
        if (-not $started) { return $false }
    }
    $wait = 1
    if ($env:EXAKIT_NOTICE_WAIT -match '^[0-9]+$') { $wait = [int]$env:EXAKIT_NOTICE_WAIT }
    # Never a silent wait: past the first 0.3 s the line says what it is doing
    # (Start-ExakitSpinner draws only on a console that takes it).
    $spun = $false
    try {
        for ($tick = 0; $tick -lt ($wait * 10); $tick++) {
            if (-not $spun -and $tick -ge 3 -and (Get-Command Start-ExakitSpinner -ErrorAction SilentlyContinue)) {
                Start-ExakitSpinner "Checking for updates"
                $spun = $true
            }
            Start-Sleep -Milliseconds 100
            $at = Get-ExakitNoticePlanField -Name "computed_at"
            if ($at -match '^[0-9]+$' -and [int]$at -ge $since -and
                    (Get-ExakitNoticePlanField -Name "sig") -eq (Get-ExakitNoticeSignature)) { return $true }
        }
    } finally {
        if ($spun) { Stop-ExakitSpinner }
    }
    return $false
}

# ---------------------------------------------------------------------------
# Kit self-update (Windows)
# ---------------------------------------------------------------------------
# Update-ExakitSelf - replace the kit copy under the kit home with the current
# contents of the repository, exactly as install.ps1 would fetch it. Twin of
# exakit_update_self in setup/lib/common.sh, with one Windows-specific twist: this
# script is itself running out of the directory being replaced, and Windows will
# not rename a directory whose files are open. When the in-place swap is refused,
# the swap is handed to a detached process that waits for this one to exit (the
# same pattern uninstall uses for the CLI binaries).
#
# Callers pass the versions in, so the library keeps no dependency on the CLI's
# component readers.
# Twin of exakit_skills_local_version: the version of the skill set in the kit
# copy on disk - the marker a skills-only update left beside the skills
# (skills\.version), else the kit copy's own versions.json.
function Get-ExakitSkillsLocalVersion {
    $root = Get-ExakitRepoRoot
    if (-not $root) { return "" }
    $marker = Join-Path $root "skills\.version"
    if (Test-Path $marker) {
        $v = ("" + (Get-Content -Path $marker -TotalCount 1 -ErrorAction SilentlyContinue)).Trim()
        if ($v -match '^[A-Za-z0-9._+-]+\z') { return $v }
    }
    $doc = Join-Path $root "versions.json"
    if (-not (Test-Path $doc)) { return "" }
    $v = Get-ExakitVersionsValue -Path "components.skills.version" -DocPath $doc
    if ($v -and $v -match '^[A-Za-z0-9._+-]+\z') { return $v }
    return ""
}

# Twin of _exakit_skills_record_installed: which skill-set version the placed
# files ARE (the kit copy's, never the advertised one) and which skills the kit
# placed - the list a full uninstall removes.
function Set-ExakitSkillsRecord {
    $version = Get-ExakitSkillsLocalVersion
    if (-not $version) { $version = Get-ExakitVersionsValue -Path "components.skills.version" }
    if (-not $version) { $version = "unknown" }
    Set-ExakitManifestValue "components.skills.version" $version
    $names = @()
    $dir = Get-ExakitSkillsDir
    if ($dir) {
        foreach ($d in (Get-ChildItem -Path $dir -Directory -ErrorAction SilentlyContinue)) {
            if (-not (Test-Path (Join-Path $d.FullName "SKILL.md"))) { continue }
            # The kit's folders only (its mark, or an older kit's copy not yet
            # replaced): a folder of the same name the user keeps is theirs.
            $mine = $false
            foreach ($root in (Get-ExakitSkillRoots)) {
                if ((Test-Path -LiteralPath (Join-Path $root $d.Name)) -and (Test-ExakitSkillIsKits -Root $root -Name $d.Name)) { $mine = $true }
            }
            if ($mine) { $names += $d.Name }
        }
    }
    Set-ExakitManifestValue "components.skills.installed" @($names)
}

# Twin of exakit_update_skills: bring the AI skills to the advertised set without
# a kit release. Fetches the kit repository's main branch (the same archive the
# kit self-update uses), moves its skills\ directory into the kit copy, places
# the skills, and records the version the ARCHIVE's versions.json names - not
# the advertised one, which can run minutes ahead of the branch. Best-effort: a
# skill set that could not be fetched never fails an otherwise complete update.
function Update-ExakitSkills {
    param([string]$Advertised = "", [string]$Installed = "")
    $script:ExakitSkillsKept = $false
    if (-not $Advertised) {
        Warn2 "Could not resolve the advertised skill set; the skills were left as they are."
        return
    }
    if ($Advertised -eq $Installed) {
        # Current, but not in every skill folder (an older kit's update placed
        # them): place the set this kit copy carries, no download.
        if (Test-ExakitSkillsUnplaced) {
            if (Install-ExakitSkills) { Ok "AI skills placed in every skill folder ($Installed)." }
            else { Warn2 "The skills could not be placed - run: exakit skills-install" }
            return
        }
        Ok "skills are already current ($Installed)"; return
    }
    $kitDir = Join-Path $script:ExakitHome "kit"
    $root = Get-ExakitRepoRoot
    if (-not $root -or ($root -ne $kitDir)) {
        Info "This kit runs from a source checkout; placing the skills it carries."
        [void](Install-ExakitSkills)
        return
    }
    $shown = $Installed
    if (-not $shown) { $shown = "not installed" }
    Info "Updating AI skills $shown -> $Advertised"
    $tmpZip = Join-Path ([System.IO.Path]::GetTempPath()) "exakit-skills-$([guid]::NewGuid().ToString('N')).zip"
    # Beside the kit, not in TEMP: Move-Item cannot move a directory across
    # volumes, so an EXAKIT_HOME on another drive broke the backup-swap below.
    # See the same fix in Update-ExakitSelf.
    $stage = Join-Path $script:ExakitHome ".skills-stage-$([guid]::NewGuid().ToString('N'))"
    try {
        Invoke-WebRequest -Uri "https://github.com/$($script:KitRepo)/archive/refs/heads/main.zip" -OutFile $tmpZip -UseBasicParsing -TimeoutSec 300
    } catch {
        Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
        Warn2 "Could not download the skill set from $($script:KitRepo); the skills were left as they are. Retry: exakit update"
        return
    }
    try {
        New-Item -ItemType Directory -Force -Path $stage | Out-Null
        Expand-Archive -Path $tmpZip -DestinationPath $stage -Force
    } catch {
        Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Warn2 "Could not unpack the skill set; the skills were left as they are. Retry: exakit update"
        return
    }
    Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
    $staged = Get-ChildItem -Path $stage -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    $stagedSkills = ""
    if ($staged) { $stagedSkills = Join-Path $staged.FullName "skills" }
    if (-not $stagedSkills -or -not (Get-ChildItem -Path $stagedSkills -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path (Join-Path $_.FullName "SKILL.md") } | Select-Object -First 1)) {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Warn2 "The downloaded kit carries no skills; the skills were left as they are."
        return
    }
    # The version the files actually ARE, from the document that travelled with them.
    $stagedVersion = Get-ExakitVersionsValue -Path "components.skills.version" -DocPath (Join-Path $staged.FullName "versions.json")
    # NEVER AN OLDER SET OVER A NEWER ONE: the installed set stays, and so does
    # its record. $script:ExakitSkillsKept tells the update loop the row was
    # kept, not updated. Twin of the same guard in exakit_update_skills.
    if ($stagedVersion -and $Installed -and $Installed -ne "not installed" -and $Installed -ne "unknown" -and
        (Test-ExakitVersionNewer -Latest $Installed -Current $stagedVersion)) {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Info "Keeping AI skills $Installed. The download was an older set ($stagedVersion), and the next update fetches the right one."
        $script:ExakitSkillsKept = $true
        return
    }
    if (-not $stagedVersion) {
        $stagedVersion = $Advertised
    } elseif ($stagedVersion -ne $Advertised -and (Test-ExakitVersionNewer -Latest $Advertised -Current $stagedVersion)) {
        Warn2 "The downloaded skill set is $stagedVersion, not the advertised $Advertised - the published manifest is a few minutes ahead of main. Recording $stagedVersion; the next update picks up the rest."
    }
    Set-Content -Path (Join-Path $stagedSkills ".version") -Value $stagedVersion -Encoding Ascii
    $current = Join-Path $kitDir "skills"
    $backup = Join-Path $kitDir ("skills.backup-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    try {
        if (Test-Path $current) { Move-Item -Path $current -Destination $backup -ErrorAction Stop }
        Move-Item -Path $stagedSkills -Destination $current -ErrorAction Stop
    } catch {
        if (-not (Test-Path $current) -and (Test-Path $backup)) {
            Move-Item -Path $backup -Destination $current -ErrorAction SilentlyContinue
        }
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Warn2 "Could not install the downloaded skills; the previous set was put back."
        return
    }
    Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
    if (Install-ExakitSkills) {
        Remove-Item -Recurse -Force $backup -ErrorAction SilentlyContinue
        Ok "AI skills updated to $stagedVersion. Restart or reload your AI client to pick them up."
    } else {
        Warn2 "The new skills are in the kit copy but could not be placed - run: exakit skills-install"
    }
}

function Update-ExakitSelf {
    param([Parameter(Mandatory)][string]$Advertised, [string]$Installed = "")
    $repo = $script:KitRepo
    # A previous run's deferred swap may have landed after that process exited;
    # take its version into the manifest before deciding what to do next.
    Sync-ExakitDeferredKitUpdate
    $kitDir = Join-Path $script:ExakitHome "kit"
    $shown = $Installed
    if (-not $shown) { $shown = "unknown" }
    Info "Updating starter kit $shown -> $Advertised"

    $tmpZip = Join-Path ([System.IO.Path]::GetTempPath()) "exakit-kit-$([guid]::NewGuid().ToString('N')).zip"
    # The stage lives BESIDE the kit, never in TEMP: Move-Item cannot move a
    # DIRECTORY across volumes, so with EXAKIT_HOME on another drive the swap
    # threw every time, the deferred finisher failed the same way after exit -
    # and the new version was recorded anyway, after which `exakit update`
    # reported current forever over a kit that never changed. Same volume by
    # construction makes the swap a rename again. (The zip may stay in TEMP:
    # Expand-Archive writes across volumes fine.)
    $stage = Join-Path $script:ExakitHome ".kit-stage-$([guid]::NewGuid().ToString('N'))"
    # THE ANNOUNCED RELEASE FIRST (SEC-02): its tag, then the branch this kit was
    # installed from (kit.source), then main. Twin of exakit_update_self.
    $branch = ""
    $source = "" + (Get-ExakitManifestValue "kit.source")
    if ($source.StartsWith("$repo@")) { $branch = $source.Substring($repo.Length + 1) }
    if ($branch -in @("", "main") -or $branch -match '^v?[0-9]' -or $branch -notmatch '^[A-Za-z0-9._/-]+\z') { $branch = "" }
    $tags = @("v$Advertised", "$Advertised")
    $refs = @($tags)
    if ($branch) { $refs += $branch }
    $refs += "main"
    $kitRef = ""
    $proxyHint = ""
    foreach ($ref in $refs) {
        if ($tags -contains $ref) { $url = "https://github.com/$repo/archive/refs/tags/$ref.zip" }
        else { $url = "https://github.com/$repo/archive/refs/heads/$ref.zip" }
        try {
            Invoke-WebRequest -Uri $url -OutFile $tmpZip -UseBasicParsing -TimeoutSec 300
            $kitRef = $ref
            break
        } catch {
            if (-not $proxyHint) { $proxyHint = Get-ExakitProxyHint "$_" }
        }
    }
    if (-not $kitRef) {
        Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
        Fail "Could not download the starter kit from github.com/$repo (tried the $Advertised release tags$(if ($branch) { ", $branch" }) and main).$proxyHint"
    }

    try {
        New-Item -ItemType Directory -Force -Path $stage | Out-Null
        Expand-Archive -Path $tmpZip -DestinationPath $stage -Force
    } catch {
        Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Fail "Could not unpack the starter kit update; existing kit copy was left untouched."
    }
    Remove-Item -Force $tmpZip -ErrorAction SilentlyContinue
    # A GitHub archive wraps everything in one <repo>-<ref> directory.
    $staged = Get-ChildItem -Path $stage -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $staged) {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Fail "Downloaded starter kit archive was empty; existing kit copy was left untouched."
    }
    $stagedRoot = $staged.FullName

    # versions.json is on this list deliberately: without it the new kit copy has no
    # offline version tier and cannot say what version it is. None of the paths on
    # this list may ever be renamed, or an old kit refuses the upgrade.
    foreach ($required in @("setup/exakit", "setup/lib/common.sh",
                            "setup/lib/runtime-personal.sh", "setup/lib/exapump.sh", "setup/lib/mcp.sh",
                            "setup/exakit.ps1", "setup/lib/exakit-common.ps1", "versions.json")) {
        if (-not (Test-Path (Join-Path $stagedRoot ($required -replace '/', '\')))) {
            Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
            Fail "Downloaded starter kit is incomplete (missing $required); existing kit copy was left untouched."
        }
    }

    # What actually landed is what gets recorded: GitHub's raw endpoint can serve a
    # newer versions.json than the branch archive for a few minutes after a merge.
    $stagedVersion = Get-ExakitKitVersionAt -KitRoot $stagedRoot
    # A release archive that is not the announced version is refused; a branch is named for what it is.
    if ($tags -contains $kitRef -and $stagedVersion -ne $Advertised) {
        Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue
        Fail "The $kitRef release archive says it is version $(if ($stagedVersion) { $stagedVersion } else { 'unknown' }), not $Advertised; existing kit copy was left untouched."
    }
    if (-not ($tags -contains $kitRef) -and $stagedVersion -ne $Advertised) {
        Info "No $Advertised release tag; updating from the $kitRef branch, which is version $(if ($stagedVersion) { $stagedVersion } else { 'unknown' })."
    }
    if (-not $stagedVersion) {
        $stagedVersion = $Advertised
    } elseif ($stagedVersion -ne $Advertised -and (Test-ExakitVersionNewer -Latest $Advertised -Current $stagedVersion)) {
        Warn2 "The downloaded kit is $stagedVersion, not the advertised $Advertised - the published manifest is a few minutes ahead of $kitRef. Recording $stagedVersion."
    }

    $backup = "$kitDir.backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    $swapped = $false
    try {
        if (Test-Path $kitDir) { Move-Item -Path $kitDir -Destination $backup -ErrorAction Stop }
        Move-Item -Path $stagedRoot -Destination $kitDir -ErrorAction Stop
        $swapped = $true
    } catch {
        # Almost always "the process cannot access the file because it is being used
        # by another process": this very script lives under $kitDir. Restore what we
        # moved and let a detached process finish the job after we exit.
        if (-not (Test-Path $kitDir) -and (Test-Path $backup)) {
            Move-Item -Path $backup -Destination $kitDir -ErrorAction SilentlyContinue
        }
    }

    # The shim lives in the bin directory, which is never locked, and its target
    # path does not change across the swap. This process runs under exakit.cmd,
    # so Set-ExakitCmdShim stages any change as exakit.cmd.new and swaps it in
    # after exit - rewriting the batch file cmd.exe is still reading would have
    # it resume mid-line in the new content.
    Set-ExakitCmdShim -PsTarget (Join-Path $kitDir "setup\exakit.ps1") | Out-Null
    Confirm-ExakitOnPath $script:BinDir

    # THE KIT IS REPLACED (now, or the moment this process exits), and every
    # function this process runs was dot-sourced from the OLD copy. The update
    # loop reads this and defers the rest of the run to the next `exakit
    # update`, which the new kit runs. Twin of the kit.version check in
    # _exakit_update_run. Set in both arms below, once the swap (or the staging
    # for after exit) has actually happened.
    if ($swapped) {
        $script:ExakitKitSwapped = $true
        Info "Previous kit copy kept at $backup"
        Set-ExakitManifestValue "kit.source" "$repo@$kitRef"
        Set-ExakitManifestValue "kit.version" $stagedVersion
        Ok "exakit updated to $stagedVersion. Database data, credentials, and MCP state were not changed."
        # The kit that just landed describes itself, from the new copy in place.
        [void](Write-ExakitWhatsNew -Version $stagedVersion -Heading "What's new in $stagedVersion")
        return
    }

    # NOT recorded here. The swap has not happened yet and may still fail, and a
    # manifest that claims a version the disk does not have is unrecoverable:
    # `exakit version` reports current, `exakit update` sees nothing to do, and
    # the user is pinned to an old kit that believes it is new. The detached
    # process leaves the completion note below only after the rename returns,
    # and the next command adopts it (Sync-ExakitDeferredKitUpdate).
    Complete-ExakitSelfUpdateDeferred -StagedRoot $stagedRoot -KitDir $kitDir -Backup $backup `
        -Version $stagedVersion -Source "$repo@$kitRef"
    $script:ExakitKitSwapped = $true
    Ok "exakit $stagedVersion is staged and will be in place the moment this command exits."
    Info "The next `exakit` you run is the new one. Nothing else was changed."
}

# Where the deferred finisher says the swap actually happened. Two lines: the
# version, then the kit source. Written only after the rename returned.
$script:KitUpdateNotePath = Join-Path $script:ExakitHome ".kit-update-complete"

# Sync-ExakitDeferredKitUpdate - adopt the version a deferred swap landed after
# the process that started it had already exited. The note is the proof the
# rename succeeded; without it the manifest keeps the version that is genuinely
# on disk, so a failed deferred swap leaves `exakit update` willing to try
# again instead of reporting a version nobody has.
function Sync-ExakitDeferredKitUpdate {
    if (-not (Test-Path $script:KitUpdateNotePath)) { return }
    try {
        $lines = @(Get-Content -Path $script:KitUpdateNotePath -ErrorAction Stop |
                   ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        # The note is removed only once the manifest has taken it: a write that
        # fails (locked manifest, disk full) has to be retried next command
        # rather than lose the version the swap actually landed.
        if ($lines.Count -ge 1) { Set-ExakitManifestValue "kit.version" $lines[0] }
        if ($lines.Count -ge 2) { Set-ExakitManifestValue "kit.source" $lines[1] }
        Remove-Item -Force $script:KitUpdateNotePath -ErrorAction SilentlyContinue
    } catch {
        Write-ExakitLog "WARN" "Could not adopt the deferred kit update note: $_"
    }
}

# Finish the swap from a short-lived detached PowerShell that first waits for this
# process (and the cmd.exe running exakit.cmd) to exit, so the files this script
# is executing from are no longer open. Same approach as
# Remove-ExakitBinariesDeferred in setup/exakit.ps1.
function Complete-ExakitSelfUpdateDeferred {
    param(
        [Parameter(Mandatory)][string]$StagedRoot,
        [Parameter(Mandatory)][string]$KitDir,
        [Parameter(Mandatory)][string]$Backup,
        [Parameter(Mandatory)][string]$Version,
        [Parameter(Mandatory)][string]$Source
    )
    $waitPids = @($PID)
    try {
        $me = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop
        if ($me.ParentProcessId) { $waitPids += [int]$me.ParentProcessId }
    } catch { }
    $waitPids = @($waitPids | Sort-Object -Unique)
    $pidList = $waitPids -join ','
    # Single-quote the paths and double any quote they contain, exactly as
    # Remove-ExakitBinariesDeferred does.
    $q1 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($KitDir)
    $q2 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Backup)
    $q3 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($StagedRoot)
    $q4 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($script:KitUpdateNotePath)
    $q5 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Version)
    $q6 = [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Source)
    # Only the directory swap is deferred; the shim was already written by the
    # caller, and its target path is the same before and after.
    #
    # The note is written ONLY on the line after a Move-Item that did not throw,
    # so its existence is proof the new kit is on disk. Nothing writes
    # kit.version before this point; the next command reads the note and records
    # the version then (Sync-ExakitDeferredKitUpdate).
    $deferred = @"
foreach (`$id in @($pidList)) { try { Wait-Process -Id `$id -Timeout 120 -ErrorAction SilentlyContinue } catch {} }
Start-Sleep -Milliseconds 500
try {
    if (Test-Path '$q1') { Move-Item -Force -Path '$q1' -Destination '$q2' -ErrorAction Stop }
    Move-Item -Force -Path '$q3' -Destination '$q1' -ErrorAction Stop
    Set-Content -Path '$q4' -Value @('$q5', '$q6') -ErrorAction SilentlyContinue
} catch {
    if (-not (Test-Path '$q1') -and (Test-Path '$q2')) {
        Move-Item -Force -Path '$q2' -Destination '$q1' -ErrorAction SilentlyContinue
    }
}
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($deferred))
    try {
        Start-Process -FilePath "powershell.exe" `
            -ArgumentList @("-NoProfile", "-WindowStyle", "Hidden", "-EncodedCommand", $encoded) `
            -WindowStyle Hidden | Out-Null
    } catch {
        Fail "Could not stage the kit update for replacement after exit ($_). The existing kit copy is untouched; re-run install.ps1 to refresh it."
    }
}

# ---------------------------------------------------------------------------
# Downloads and verification
# ---------------------------------------------------------------------------
# Initialize-ExakitWebProxy - make the documented proxy remedy true for every
# download in every module, from one place.
#
# Windows PowerShell 5.1's Invoke-WebRequest/Invoke-RestMethod are
# HttpWebRequest on .NET Framework: they take their proxy from
# WebRequest.DefaultWebProxy - the WinINET/Internet Options system proxy - and
# NEVER read HTTP_PROXY/HTTPS_PROXY (that is PowerShell 7's HttpClient stack).
# So the quickstart's "set $env:HTTPS_PROXY before running" did nothing on the
# one path it was written for, and an authenticating proxy answered every
# download with 407 because DefaultWebProxy is handed no credentials.
#
# Setting the process-wide default here fixes BOTH, and fixes them for the
# twenty-odd Invoke-WebRequest call sites across the add-on modules without any
# of them passing -Proxy: they inherit it. Two cases:
#   - HTTPS_PROXY (or EXAKIT_PROXY) set: use it, with the signed-in Windows
#     credentials, so the documented remedy becomes real.
#   - nothing set: keep the system proxy and just give it those credentials,
#     which is what turns a 407 into a successful download on a corporate
#     network that already has the proxy in Internet Options.
# EXAKIT_NO_PROXY=1 opts out of both and leaves .NET's defaults untouched.
function Initialize-ExakitWebProxy {
    if ($env:EXAKIT_NO_PROXY -eq "1") { return }
    try {
        $url = $env:EXAKIT_PROXY
        if (-not $url) { $url = $env:HTTPS_PROXY }
        if (-not $url) { $url = $env:HTTP_PROXY }
        if ($url) {
            $proxy = New-Object System.Net.WebProxy($url, $true)
            if ($env:NO_PROXY) {
                $bypass = @($env:NO_PROXY -split "," | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
                if ($bypass.Count -gt 0) {
                    $proxy.BypassList = @($bypass | ForEach-Object { [regex]::Escape($_) + "$" })
                }
            }
            $proxy.UseDefaultCredentials = $true
            [System.Net.WebRequest]::DefaultWebProxy = $proxy
            return
        }
        $current = [System.Net.WebRequest]::DefaultWebProxy
        if ($current) { $current.Credentials = [System.Net.CredentialCache]::DefaultNetworkCredentials }
    } catch { }
}
Initialize-ExakitWebProxy

# Get-ExakitProxyHint - the extra sentence a download failure earns when the
# PROXY refused it. A raw "(407) Proxy Authentication Required" sends the reader
# off to debug their internet connection; naming the variable that fixes it is
# the whole remedy. Empty for every other failure, so nothing else changes.
function Get-ExakitProxyHint {
    param([AllowEmptyString()][string]$ErrorText, [switch]$Python)
    if ("$ErrorText" -notmatch "407") { return "" }
    # The add-ons install through uv and Python, which cannot sign in to a proxy
    # with the Windows account the way PowerShell's downloads now do, so the
    # remedy above did not reach them (WIN-04): they need a proxy that does not
    # ask, or the proxy's own sign-in in the address.
    if ($Python) {
        return " The PROXY refused this, not the server (HTTP 407, authentication required). Add-ons install through uv, which cannot use your Windows sign-in: ask IT for a proxy address that does not need one, or set `$env:HTTPS_PROXY to http://<user>:<password>@<proxy>:<port> for this run, then re-run."
    }
    return " The PROXY refused this, not the server (HTTP 407, authentication required): set `$env:HTTPS_PROXY to your proxy's address and re-run, or ask IT for one that accepts your Windows sign-in."
}

function Get-ExakitFile {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Dest,
          [switch]$Soft)
    New-Item -ItemType Directory -Force -Path (Split-Path $Dest -Parent) | Out-Null
    Write-ExakitLog "GET" "$Url -> $Dest"
    # TLS 1.2 explicitly. Windows PowerShell 5.1 runs on .NET Framework, whose
    # ServicePointManager default predates it on some machines, and GitHub
    # refuses anything older. Invoke-WebRequest happened to negotiate this
    # correctly here; WebClient goes through ServicePointManager, so the
    # protocol has to be named. Additive, and wrapped because the enum value is
    # absent on very old frameworks.
    try {
        [System.Net.ServicePointManager]::SecurityProtocol =
            [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    } catch { }
    # Retry transient failures, mirroring the bash side's curl --retry 3
    # --connect-timeout policy: one network blip must not abort the install.
    # A download the caller can do without (-Soft) gets a short budget and a
    # stall cap, which WebClient cannot give (its defaults are 100 s to connect
    # and 300 s between bytes): a HEAD probe with a 10 s cap answers an
    # unreachable or blocked host in seconds, then ONE transfer through
    # HttpWebRequest, 10 s to connect and 20 s between bytes, streamed to disk
    # in 1 MB pieces; no retry - the caller has a fallback. Twin of fetch's
    # soft budget in common.sh.
    if ($Soft -and $Url -match '^https?://') {
        try {
            $probe = [System.Net.WebRequest]::Create($Url)
            $probe.Method = "HEAD"
            $probe.Timeout = 10000
            $probe.Proxy = [System.Net.WebRequest]::DefaultWebProxy
            if ($probe.Proxy) { $probe.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials }
            $probeResponse = $probe.GetResponse()
            $probeResponse.Close()
        } catch {
            Write-ExakitLog "WARN" "Download skipped, the host did not answer within 10s: $Url ($_)"
            return $false
        }
        # ($Soft is the switch parameter; variable names are case-insensitive, so
        # the request is never called $soft.)
        $transfer = $null; $softStream = $null; $softFile = $null
        try {
            $transfer = [System.Net.WebRequest]::Create($Url)
            $transfer.Timeout = 10000
            $transfer.ReadWriteTimeout = 20000
            $transfer.UserAgent = "exakit"
            $transfer.Proxy = [System.Net.WebRequest]::DefaultWebProxy
            if ($transfer.Proxy) { $transfer.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials }
            $softResponse = $transfer.GetResponse()
            $softStream = $softResponse.GetResponseStream()
            $softFile = [System.IO.File]::Create($Dest)
            $piece = New-Object byte[] 1048576
            while (($got = $softStream.Read($piece, 0, $piece.Length)) -gt 0) { $softFile.Write($piece, 0, $got) }
            $softFile.Dispose(); $softFile = $null
            $softStream.Dispose(); $softStream = $null
            $softResponse.Close()
            return $true
        } catch {
            if ($softFile) { $softFile.Dispose() }
            if ($softStream) { $softStream.Dispose() }
            Remove-Item -Force $Dest -ErrorAction SilentlyContinue
            Write-ExakitLog "WARN" "Download failed: $Url ($_)"
            return $false
        }
    }
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            # WebClient, not Invoke-WebRequest. On Windows PowerShell 5.1 IWR
            # buffers the whole response through the pipeline before writing it,
            # and a 20 MB release asset that curl pulls in 7 seconds on the same
            # machine, at the same moment, exhausted the 120-second timeout and
            # left no partial file. ($ProgressPreference is already silenced in
            # install.ps1 and at the top of this file, so the well-known
            # progress-bar pathology is not what this is.) WebClient streams
            # straight to disk and is present on both 5.1 and 7.
            #
            # Proxy and TLS still have to be honoured: DefaultWebProxy is what
            # Initialize-ExakitWebProxy sets, and 5.1 defaults to a protocol set
            # that predates TLS 1.2, which GitHub requires.
            $wc = New-Object System.Net.WebClient
            try {
                $wc.Proxy = [System.Net.WebRequest]::DefaultWebProxy
                if ($wc.Proxy) { $wc.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials }
                $wc.Headers.Add("User-Agent", "exakit")
                $wc.DownloadFile($Url, $Dest)
            } finally {
                $wc.Dispose()
            }
            break
        } catch {
            Remove-Item -Force $Dest -ErrorAction SilentlyContinue
            if ($Soft) { Write-ExakitLog "WARN" "Download failed: $Url ($_)"; return $false }
            $proxyHint = Get-ExakitProxyHint "$_"
            # A 407 is the proxy, not the network: retrying it three times only
            # wastes 15 seconds before saying the same thing.
            if ($proxyHint) {
                Fail "Download failed: $Url ($_).$proxyHint"
            }
            if ($attempt -ge 3) {
                Fail "Download failed after $attempt attempts: $Url ($_)"
            }
            Warn2 "Download attempt $attempt failed - retrying in $(5 * $attempt)s"
            Start-Sleep -Seconds (5 * $attempt)
        }
    }
    if ($Soft) { return $true }
}

# Get-ExakitFileLive -Url <u> -Dest <file> [-Soft] - Get-ExakitFile, unchanged
# (its retries, proxy, TLS, budget, answer and failure words are its own), under
# a spinner that, inside a live label (Start-ExakitSpinnerLive), shows the
# download's size, total and speed while it runs. The size is the file being
# written; the total is the Content-Length a HEAD of the same URL answers,
# asked asynchronously so it never holds the download up, and dropped when the
# download ends. Outside a live label, or with no console that animates, it is
# the plain call under the plain spinner. Twin of exakit_fetch_live in
# common.sh.
function Get-ExakitFileLive {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Dest, [switch]$Soft)
    $live = $script:UiSpinLive
    $head = $null
    if ($null -ne $live -and $script:UiFancy) {
        Set-ExakitSpinnerLiveWatch $Dest
        if ($Url -match '^https?://') {
            try {
                try {
                    [System.Net.ServicePointManager]::SecurityProtocol =
                        [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
                } catch { }
                $head = [System.Net.WebRequest]::Create($Url)
                $head.Method = "HEAD"
                $head.Timeout = 10000
                $head.Proxy = [System.Net.WebRequest]::DefaultWebProxy
                if ($head.Proxy) { $head.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials }
                $live.HeadReq = $head
                $live.HeadAr = $head.BeginGetResponse($null, $null)
            } catch {
                $live.HeadReq = $null; $live.HeadAr = $null; $head = $null
            }
        }
    }
    Start-ExakitSpinner $script:ExakitActiveLabel
    try {
        if ($Soft) { return (Get-ExakitFile -Url $Url -Dest $Dest -Soft) }
        Get-ExakitFile -Url $Url -Dest $Dest
    } finally {
        Stop-ExakitSpinner
        if ($null -ne $live) { $live.Watch = ""; $live.HeadAr = $null; $live.HeadReq = $null }
        if ($null -ne $head) { try { $head.Abort() } catch { } }
    }
}

# Get-ExakitSha256 - the digest of a file, without depending on a cmdlet that
# may not load.
#
# Get-FileHash lives in Microsoft.PowerShell.Utility and arrives through module
# auto-loading, which is not guaranteed on a managed machine: with a
# OneDrive-redirected Documents folder at the head of $env:PSModulePath, an
# `exakit update` died here with "The term 'Get-FileHash' is not recognized" -
# after downloading the binary, at the moment it was about to be verified. A
# checksum is the one step that must never be skipped because a cmdlet went
# missing, so the .NET class behind it is the fallback: it is part of the
# runtime itself and cannot fail to load.
function Get-ExakitSha256 {
    param([Parameter(Mandatory)][string]$Path)
    if (Get-Command Get-FileHash -ErrorAction SilentlyContinue) {
        return (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        try {
            $bytes = $sha.ComputeHash($stream)
        } finally {
            $stream.Dispose()
        }
    } finally {
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').ToLowerInvariant()
}

function ConvertTo-UpperInvariantString {
    param([Parameter(Mandatory)]$Value)
    return ([string]$Value).ToUpperInvariant()
}

function Test-ExakitSha256 {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Expected)
    $actual = Get-ExakitSha256 $Path
    if ($actual -ne $Expected.ToLowerInvariant()) {
        Write-Host ("      {0}{1}{2} Checksum mismatch for {3}" -f $script:UiErr, $script:UiCross, $script:UiReset, (Split-Path $Path -Leaf))
        Write-Host ("      {0}{1} expected: {2}{3}" -f $script:UiDim, $script:UiVB, $Expected, $script:UiReset)
        Write-Host ("      {0}{1} actual:   {2}{3}" -f $script:UiDim, $script:UiVB, $actual, $script:UiReset)
        Fail "Refusing to continue with an unverified artifact"
    }
    Ok "Checksum verified: $(Split-Path $Path -Leaf)"
}

# ---------------------------------------------------------------------------
# Credentials (NTFS ACL is the Windows equivalent of chmod 600: strip
# inherited permissions and grant only the current user).
# ---------------------------------------------------------------------------
function Protect-ExakitFile {
    param([Parameter(Mandatory)][string]$Path)
    # ACL APIs are Windows-only; this script only ships for the Windows path,
    # but the guard keeps it from throwing under cross-platform PowerShell 7
    # (e.g. running this file's tests on macOS/Linux during development).
    if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) { return }
    $acl = New-Object System.Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().User,
        "FullControl", "Allow")
    $acl.AddAccessRule($rule)
    Set-ExakitAcl -Path $Path -Acl $acl
}

function New-ExakitPassword {
    $chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".ToCharArray()
    $bytes = New-Object byte[] 24
    # RandomNumberGenerator's static Fill() is .NET 6+/Core-only. Windows
    # PowerShell 5.1 runs on .NET Framework, which only has the classic
    # instance-based Create()+GetBytes() API - use that instead so this
    # works on both.
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $password = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
    # Twin of generate_password: nothing, never a short password, when the
    # random source gave fewer bytes than asked.
    if ($password.Length -ne 24) { return $null }
    $password
}

# Written atomically (temp file + rename) so an interrupted run can never
# leave a truncated secret.
function Set-ExakitCredential {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Value)
    New-Item -ItemType Directory -Force -Path $script:CredsDir | Out-Null
    # Re-applied on every write: the directory may have been recreated since
    # startup (a repair, a manual delete), and a secret must never land in one
    # that inherited the profile tree's ACL.
    try { Protect-ExakitDirectory $script:CredsDir } catch { }
    $target = Join-Path $script:CredsDir $Name
    # A DIRECTORY at the target is not a stale credential, it is debris - a
    # container was started while this file was missing and the engine created
    # the mount source as a folder. Move-Item -Force would then drop the .tmp
    # INSIDE it and report success, leaving a password nothing can read and a
    # directory that still poisons the next run. Refuse instead: the caller
    # that owns the runtime repairs it.
    if (Test-Path $target -PathType Container) {
        Fail "The credential path $target is a directory, not a file. Delete it and re-run."
    }
    $tmp = "$target.tmp"
    [System.IO.File]::WriteAllText($tmp, $Value)
    Protect-ExakitFile $tmp
    Move-Item -Force $tmp $target
}

function Get-ExakitCredential {
    param([Parameter(Mandatory)][string]$Name)
    $path = Join-Path $script:CredsDir $Name
    if (-not (Test-Path $path)) { return "" }
    return (Get-Content $path -Raw -ErrorAction SilentlyContinue)
}

# Copy-ExakitAsset - copy a file or directory to $Destination, but skip the
# copy entirely when the source already IS the destination. The Windows
# installer (install.ps1) downloads the kit straight into
# ~\.exasol-starter-kit\kit and runs setup from there, so the "keep a copy of
# the kit next to the state" step would otherwise try to copy a directory
# onto itself and crash ("Cannot overwrite the item ... with itself"). When
# the paths differ (a standalone checkout elsewhere), any stale destination
# is removed first so a re-run can't produce a nested lib\lib copy.
function Copy-ExakitAsset {
    param([Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Destination)
    if (-not (Test-Path $Source)) { return }
    $srcFull = (Resolve-Path $Source).Path.TrimEnd('\', '/')
    $dstFull = $Destination.TrimEnd('\', '/')
    if (Test-Path $Destination) { $dstFull = (Resolve-Path $Destination).Path.TrimEnd('\', '/') }
    if ([string]::Equals($srcFull, $dstFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        return  # already in place (installer ran from the kit copy itself)
    }
    if (Test-Path $Destination) { Remove-Item -Recurse -Force $Destination }
    Copy-Item -Recurse -Force $Source $Destination
}

# ---------------------------------------------------------------------------
# Misc
# ---------------------------------------------------------------------------
# Ensure-ExakitOnPath - kept as the name mcp.ps1 calls; one behaviour, not two.
#
# There used to be two of these. Ensure- PREPENDED and skipped the persistent
# write whenever the directory was already on the session PATH; Confirm-
# APPENDED and guarded on the persistent entry list. Which one ran first decided
# whether the kit's own exakit.cmd or some other exakit on PATH won, which is
# not a thing to leave to call order.
function Ensure-ExakitOnPath {
    param([Parameter(Mandatory)][string]$Dir)
    Confirm-ExakitOnPath $Dir
}

function Confirm-ExakitOnPath {
    param([Parameter(Mandatory)][string]$Dir)
    # Unlike macOS/Linux, %USERPROFILE%\.local\bin is never on the Windows
    # PATH by default, so a hint alone leaves exakit unreachable in every
    # new terminal. Add the directory to the USER PATH (no admin needed,
    # idempotent) the way other user-scope installers (uv, cargo) do.
    #
    # PREPENDED, matching ensure_path_hint in common.sh, so the kit's own
    # binaries win over an older copy of the same name further down PATH.
    #
    # The session PATH is fixed either way: EXAKIT_NO_PATH_EDIT only governs the
    # persistent registry value, exactly as EXAKIT_NO_PROFILE_EDIT governs only
    # the shell-profile line on the other side.
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $userEntries = @(($userPath -split ";") | Where-Object { $_ })
    if ($userEntries -notcontains $Dir) {
        if ($env:EXAKIT_NO_PATH_EDIT -eq "1") {
            Warn2 "$Dir is not on your PATH, and EXAKIT_NO_PATH_EDIT=1 says not to change it."
            Write-Host "    Call the kit by its full path ($Dir\exakit.cmd), or add the directory yourself:"
            Write-Host "    `$env:Path = `"$Dir;`" + `$env:Path (current session only)"
        } else {
            try {
                if ($userPath) { $newUserPath = "$Dir;$userPath" } else { $newUserPath = $Dir }
                [Environment]::SetEnvironmentVariable("Path", $newUserPath, "User")
                Ok "Added $Dir to your user PATH (new terminals pick it up automatically)"
            } catch {
                Warn2 "$Dir could not be added to your PATH automatically."
                Write-Host "    Add it in Settings -> System -> About -> Advanced system settings -> Environment Variables,"
                Write-Host "    or run: `$env:Path += `";$Dir`" (current session only)"
            }
        }
    }
    # Make it work in THIS session too (the persistent change only
    # affects newly started processes).
    if (($env:Path -split ";") -notcontains $Dir) {
        $env:Path = "$Dir;" + $env:Path
    }
}

# exakit_repo_root equivalent: prefer the copy under EXAKIT_HOME/kit (survives
# the original checkout moving/disappearing), fall back to this script's own
# checkout.
function Get-ExakitRepoRoot {
    $kitCopy = Join-Path $script:ExakitHome "kit"
    if (Test-Path (Join-Path $kitCopy "mcp")) { return $kitCopy }
    $commonDir = Split-Path -Parent $PSCommandPath
    # Not Resolve-Path: it throws once the folder is gone (an uninstall removes
    # the kit copy this file was loaded from), and this answers "nothing found".
    $repoRoot = [System.IO.Path]::GetFullPath((Join-Path $commonDir "..\.."))
    if (Test-Path (Join-Path $repoRoot "mcp")) { return $repoRoot }
    # When this finds nothing the callers print "Could not find the MCP package
    # source ..." and stop, and until now that was the whole record: the screen did
    # not say where it looked and neither did the log, so a report of it from a
    # machine nobody can reach was not something that could be diagnosed. The
    # failure is rare enough to be worth one log line and quiet enough not to earn
    # a second line on screen.
    # Twin of the same line in exakit_repo_root.
    Write-ExakitLog "WARN" "no mcp/ under $kitCopy or $repoRoot"
    return $null
}

# Install-ExakitSkills - copy the kit's AI skills into the per-user discovery
# folders so CLI agents auto-load them. Idempotent: each run replaces the
# managed copy of every skill, so edits and deletions propagate cleanly.
# Mirrors exakit_install_skills in setup/lib/common.sh.
#   $HOME\.claude\skills\<name>\   - Claude Code
#   $HOME\.agents\skills\<name>\   - Codex, Cursor, other open-standard agents
# Set-ExakitReadonlyAllowlist - make the documented friction-reduction real.
# Merges the read-only allowlist from skills/reducing-agent-prompts.md into
# ~/.claude/settings.json: additive and idempotent, the user's rules stay, and a
# malformed file is left alone. A plain `exakit mcp-doctor` repairs, so only its
# report (`mcp-doctor --json`) is allowed; the MCP tools only for the entry the
# kit recorded for Claude Code. The rules the kit ADDED are recorded
# (components.skills.claude_rules); one it no longer wants is retired only when
# the kit added it, and uninstall removes only those. Twin of
# exakit_apply_readonly_allowlist in common.sh.
# Test-ExakitLegacyAllowlistRule <rule> - a rule this kit wrote for a command it
# no longer has (`update-check` merged into `version`, `mcp-validate` into
# `mcp-doctor`). Uninstall removed only the current set, so these lingered.
function Test-ExakitLegacyAllowlistRule {
    param([string]$Rule)
    return ("$Rule" -match '^(Bash|PowerShell)\((~/\.local/bin/|\$HOME/\.local/bin/)?exakit(\.cmd)? (update-check|mcp-validate)(:\*)?\)$')
}

# Write-ExakitSettingsJson - BOM-less UTF-8, deep enough for real settings.
# `Set-Content -Encoding UTF8` on PowerShell 5.1 prepends a BOM, which strict
# JSON readers (jq, Python's json.load, other agents' tooling) reject - on the
# one file every Claude Code session reads first - and -Depth 8 silently
# flattened anything nested deeper (hooks, MCP blocks) into strings.
function Write-ExakitSettingsJson {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Doc)
    $json = $Doc | ConvertTo-Json -Depth 32
    [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Set-ExakitReadonlyAllowlist {
    return (Invoke-ExakitReadonlyAllowlist -Mode "apply")
}

# Invoke-ExakitReadonlyAllowlist -Mode apply|remove - the one routine behind
# both, so the list the kit adds and the list it takes out never disagree.
# Returns "ADDED <n>" / "REMOVED <n>" / "SKIP <why>". Twin of
# _exakit_readonly_allowlist in common.sh.
function Invoke-ExakitReadonlyAllowlist {
    param([string]$Mode = "apply")
    # The kit's read-only command surface. Leaving any of these out is what kept
    # the friction real: AGENTS.md tells an agent to discover commands with
    # `exakit catalog` and to check its footing with version / mcp-status,
    # and every one of those asked for approval while changing nothing. exapump
    # sql and every mutating command stay absent on purpose - that gate is the
    # trust model. mcp-doctor is not here: without --json it repairs.
    $readonly = @(
        "status", "info", "version", "logs", "catalog", "preflight",
        "guide", "mcp-status", "help"
    )
    # EVERY SPELLING THE AGENT IS TOLD TO USE. A permission rule matches the
    # command text, and AGENTS.md tells agents in as many words that
    # ~/.local/bin is absent from a bare non-interactive PATH and to call the
    # binary by absolute path. So the bare-`exakit` rules covered exactly the
    # invocation the docs steer agents AWAY from, and every "read-only" command
    # kept prompting anyway.
    # And the Windows spellings. The shim is exakit.cmd: PowerShell resolves the
    # bare name, but Git Bash - Claude Code's shell on Windows - does not, and
    # ~/.local/bin/exakit does not exist there. Rules naming only the Unix
    # spellings matched nothing an agent on a Windows machine could type.
    $prefixes = @("exakit", "~/.local/bin/exakit", "`$HOME/.local/bin/exakit",
                  "exakit.cmd", "~/.local/bin/exakit.cmd", "`$HOME/.local/bin/exakit.cmd")
    $allow = @()
    $older = @()
    foreach ($prefix in $prefixes) {
        foreach ($command in $readonly) { $allow += "Bash($prefix $command`:*)" }
        # Exact forms, NOT "exakit skills:*", because that prefix would also
        # match `exakit skills-install`, which writes this very settings file.
        $allow += "Bash($prefix skills)"
        $allow += "Bash($prefix skills --json)"
        # The same for the TLS pin: showing it reads, `tls-pin --accept`
        # re-pins (trusts whatever answers on the port) and must keep asking.
        $allow += "Bash($prefix tls-pin)"
        $allow += "Bash($prefix tls-pin --json)"
        # And for the MCP doctor: the report only; the plain command repairs.
        $allow += "Bash($prefix mcp-doctor --json)"
        $older += "Bash($prefix mcp-doctor`:*)"
    }
    # The PowerShell tool has its own rule namespace, and bare `exakit` resolves there.
    foreach ($command in $readonly) { $allow += "PowerShell(exakit $command`:*)" }
    $allow += "PowerShell(exakit skills)"
    $allow += "PowerShell(exakit skills --json)"
    $allow += "PowerShell(exakit tls-pin)"
    $allow += "PowerShell(exakit tls-pin --json)"
    $allow += "PowerShell(exakit mcp-doctor --json)"
    $older += "PowerShell(exakit mcp-doctor`:*)"
    $older += "mcp__exasol"
    # The deny needs every spelling too, for the opposite reason: a rule that
    # only names the bare form is trivially sidestepped by the absolute path the
    # docs recommend.
    $deny = @($prefixes | ForEach-Object { "Bash($_ uninstall`:*)" })
    $deny += "PowerShell(exakit uninstall`:*)"
    # What kits before the record wrote (0.2.5): this list with mcp-doctor:* in
    # place of the report form, and mcp__exasol always.
    $older = @($older + $allow + $deny)

    # The entry name the kit recorded for its own server in Claude Code, if any.
    $manifest = $null
    try { $manifest = Read-ExakitManifest } catch { $manifest = $null }
    $entry = ""
    $record = @()
    $skills = $null
    if ($manifest -and $manifest.PSObject.Properties["components"]) {
        $components = $manifest.components
        if ($components.PSObject.Properties["mcp_server"] -and $components.mcp_server.PSObject.Properties["managed_state"]) {
            foreach ($artifact in @($components.mcp_server.managed_state.artifacts)) {
                if ($null -eq $artifact -or "$($artifact.client)" -ne "claude_code" -or $artifact.removed_at) { continue }
                $name = "exasol"
                $server = "exasol"
                if ($artifact.metadata -and $artifact.metadata.entry_name) { $name = "$($artifact.metadata.entry_name)"; $server = $name }
                if ($artifact.metadata -and $artifact.metadata.server) { $server = "$($artifact.metadata.server)" }
                if ($server -eq "exasol") { $entry = $name }
            }
        }
        if ($components.PSObject.Properties["skills"]) { $skills = $components.skills }
    }
    if ($entry -and $entry -match '^[A-Za-z0-9_-]+$') { $allow += "mcp__$entry" }
    if ($skills -and $skills.PSObject.Properties["claude_rules"]) {
        $record = @($skills.claude_rules | ForEach-Object { "$_" })
    } elseif ($skills -and @($skills.installed).Count -gt 0) {
        # An older kit merged its list here and recorded nothing: its rules are
        # the ones of its list that are in the file.
        $record = $older
    }

    $dir = Join-Path (Get-ExakitAgentHome) ".claude"
    $path = Join-Path $dir "settings.json"
    $doc = $null
    if (Test-Path $path) {
        # Read as UTF-8, as Claude Code writes it: Get-Content on Windows
        # PowerShell 5.1 decodes in the ANSI code page, and the write-back
        # then saved every non-ASCII character garbled.
        try { $doc = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json } catch { return "SKIP unreadable" }
        if ($null -eq $doc) { return "SKIP unreadable" }
    } elseif ($Mode -eq "remove") {
        return "REMOVED 0"
    } else {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $doc = [pscustomobject]@{}
    }
    if (-not $doc.PSObject.Properties["permissions"]) {
        if ($Mode -eq "remove") { return "REMOVED 0" }
        $doc | Add-Member -NotePropertyName permissions -NotePropertyValue ([pscustomobject]@{})
    }
    $permissions = $doc.permissions
    $changed = 0
    $keptRecord = @()
    foreach ($pair in @(@("allow", $allow), @("deny", $deny))) {
        $key = $pair[0]; $wanted = $pair[1]
        if (-not $permissions.PSObject.Properties[$key]) {
            if ($Mode -eq "remove") { continue }
            $permissions | Add-Member -NotePropertyName $key -NotePropertyValue @()
        }
        $existing = @($permissions.$key)
        # Rules for commands that no longer exist were left behind by earlier
        # kits, and rules the kit added that it no longer wants (all of them, on
        # removal): out, and counted as a change. A rule the user wrote is never
        # in the record, so it stays.
        $survivors = @()
        foreach ($rule in $existing) {
            $drop = $false
            if (Test-ExakitLegacyAllowlistRule $rule) { $drop = $true }
            elseif ($record -contains $rule) {
                if ($Mode -eq "remove" -or $wanted -notcontains $rule) { $drop = $true } else { $keptRecord += "$rule" }
            }
            if ($drop) { $changed++ } else { $survivors += $rule }
        }
        if ($Mode -ne "remove") {
            foreach ($rule in $wanted) {
                if ($survivors -notcontains $rule) { $survivors += $rule; $keptRecord += $rule; $changed++ }
            }
        }
        $permissions.$key = $survivors
    }
    if ($changed -gt 0) {
        try { Write-ExakitSettingsJson -Path $path -Doc $doc } catch { return "SKIP unwritable" }
    }
    try {
        if ($manifest) { Set-ExakitManifestValue "components.skills.claude_rules" @($keptRecord | Sort-Object -Unique) }
    } catch { }
    if ($Mode -eq "remove") { return "REMOVED $changed" }
    return "ADDED $changed"
}

# ---------------------------------------------------------------------------
# Skills registry
# ---------------------------------------------------------------------------
# Twin of the skills block in common.sh. The registry is the FILESYSTEM, not a
# hardcoded list: every directory under skills\ carrying a SKILL.md is a skill,
# and its identity comes from that file's own frontmatter. Adding a skill stays
# a one-folder change with no code edit on either side.

# Remove-ExakitReadonlyAllowlist - the mirror of Set-ExakitReadonlyAllowlist:
# remove the entries the kit recorded as its own, nothing else. Uninstall left
# them behind, and then removed rules the user had written before the kit, by
# string match. Returns "REMOVED <n>" or "SKIP ...".
function Remove-ExakitReadonlyAllowlist {
    return (Invoke-ExakitReadonlyAllowlist -Mode "remove")
}

# Get-ExakitAgentHome - the home directory AI agents resolve "~" from. On
# Windows that is USERPROFILE: a PowerShell $HOME redirected to a domain share
# is NOT where Claude Code or Codex look, so anything written for an agent
# under $HOME lands where no agent ever reads. Every agent-facing path below
# builds on this. (WIN-04's worst casualties: the skills and the allowlist.)
function Get-ExakitAgentHome {
    return (Get-ExakitProfileHome)
}

# Get-ExakitSkillRoots - the per-user discovery folders CLI agents read.
#
# EXAKIT_SKILL_ROOTS overrides them, exactly as it does on the shell side
# (common.sh). Without it nothing could exercise this layer without writing into
# the developer's own ~\.claude\skills, so the whole of tests/skills.sh had no
# Windows twin and every drift here shipped unchecked. Separator is ';', the
# Windows path-list convention, because a path can contain a space.
function Get-ExakitSkillRoots {
    if ($env:EXAKIT_SKILL_ROOTS) {
        $roots = @($env:EXAKIT_SKILL_ROOTS -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($roots.Count -gt 0) { return $roots }
    }
    $agentHome = Get-ExakitAgentHome
    # Claude Code reads .claude\skills; Codex, Cursor, Copilot, Gemini CLI and
    # OpenCode read .agents\skills; Continue only .continue\skills, placed when
    # Continue is on this machine. Twin of EXAKIT_SKILL_ROOTS in common.sh.
    $roots = @((Join-Path $agentHome ".claude\skills"), (Join-Path $agentHome ".agents\skills"))
    if (Test-Path -LiteralPath (Join-Path $agentHome ".continue") -PathType Container) {
        $roots += (Join-Path $agentHome ".continue\skills")
    }
    return $roots
}

# Test-ExakitSkillsUnplaced - true when a skill the kit placed (the record,
# components.skills.installed) is missing from one of the discovery roots this
# kit reads. A kit before 0.3.0 placed none in .continue\skills, and its own
# update copied the new set with ITS roots and recorded the new version, so the
# version alone said "current" while `exakit skills` said "partial" for every
# skill. `exakit update` places the set again then. Twin of
# exakit_skills_unplaced in common.sh.
function Test-ExakitSkillsUnplaced {
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return $false }
    $recorded = @()
    try { $recorded = @(Get-ExakitManifestValue "components.skills.installed") } catch { $recorded = @() }
    $roots = @(Get-ExakitSkillRoots)
    foreach ($name in $recorded) {
        if (-not $name) { continue }
        $skillMd = Join-Path (Join-Path $dir "$name") "SKILL.md"
        if (-not (Test-Path -LiteralPath $skillMd)) { continue }
        # Only a skill this install places (not one waiting for its add-on or
        # persona), or the check would ask for it on every update.
        if (-not (Test-ExakitSkillWanted -Path $skillMd)) { continue }
        foreach ($root in $roots) {
            if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $root "$name") "SKILL.md"))) { return $true }
        }
    }
    return $false
}

function Get-ExakitSkillsDir {
    $repoRoot = Get-ExakitRepoRoot
    if (-not $repoRoot) { return $null }
    $dir = Join-Path $repoRoot "skills"
    if (-not (Test-Path $dir)) { return $null }
    return $dir
}

# Get-ExakitSkillField - one value out of the YAML frontmatter. Deliberately
# tiny: the frontmatter this reads is the two flat keys the SKILL.md standard
# defines (name, description), so a real YAML parser would be a dependency
# bought for nothing.
function Get-ExakitSkillField {
    param([string]$Path, [string]$Field)
    if (-not (Test-Path $Path)) { return "" }
    # UTF-8 explicitly: 5.1 would otherwise decode these bytes as the system
    # ANSI codepage and corrupt the em dashes every description carries.
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction SilentlyContinue)
    if ($lines.Count -eq 0) { return "" }
    if ($lines[0].Trim() -ne "---") { return "" }
    $key = $Field + ": "
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq "---") { break }
        if ($lines[$i].StartsWith($key)) {
            # A YAML-quoted value (the components' own skills quote theirs) is
            # read without its quotes. Twin of exakit_skill_field.
            $v = $lines[$i].Substring($key.Length)
            if ($v.Length -ge 2 -and (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'")))) {
                $v = $v.Substring(1, $v.Length - 2)
            }
            return $v
        }
    }
    return ""
}

# Get-ExakitSkillSummary - the one-line gist for a list row. The full
# description is written for an AGENT to match on (long, trigger-laden); a
# human scanning a table wants the first sentence, so cut the trigger list and
# then the first sentence, and truncate on a word boundary.
# Get-ExakitSkillAddon - the marketplace add-on that OWNS this skill, or empty
# for a core one. Twin of exakit_skill_addon in common.sh.
#
# Declared in the skill's own frontmatter ("addon: dash-server"), NOT inferred
# from the folder name: the three add-on skills happen to be named after their
# add-ons today, so a convention would work by luck, would silently capture a
# future core skill that shared a name with an add-on, and could not survive
# either side being renamed. The shell still names no skill.
function Get-ExakitSkillAddon {
    param([string]$Path)
    return (Get-ExakitSkillField -Path $Path -Field "addon")
}

# Get-ExakitSkillsForAddon <id> - the skill folder names that add-on owns.
# Twin of exakit_skills_for_addon.
function Get-ExakitSkillsForAddon {
    param([string]$Id)
    $out = @()
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return $out }
    foreach ($d in (Get-ChildItem -Path $dir -Directory -ErrorAction SilentlyContinue)) {
        $md = Join-Path $d.FullName "SKILL.md"
        if (-not (Test-Path $md)) { continue }
        if ((Get-ExakitSkillAddon -Path $md) -ne $Id) { continue }
        $out += $d.Name
    }
    return $out
}

# Test-ExakitSkillWanted <skill-md> - does this skill belong on the machine now?
# A core skill always does; an add-on's skill only once its add-on is installed.
# Twin of _exakit_skill_wanted.
# Get-ExakitSkillPersona <skill-md> - the persona a skill belongs to ("persona:
# <id>"), or empty. Twin of exakit_skill_persona.
function Get-ExakitSkillPersona {
    param([string]$Path)
    return (Get-ExakitSkillField -Path $Path -Field "persona")
}

# Test-ExakitSkillPersonaOpen <skill-md> - true when the skill needs no persona,
# or this kit has the one it names. Twin of _exakit_skill_persona_open.
function Test-ExakitSkillPersonaOpen {
    param([string]$Path)
    $want = Get-ExakitSkillPersona -Path $Path
    if (-not $want) { return $true }
    $have = "," + (Get-ExakitManifestValue "persona.id") + ","
    return ($have -like "*,$want,*")
}

# Get-ExakitSkillGatingPersona <name> - the persona that gates this skill and is
# not on the kit; empty otherwise. Twin of _exakit_skill_gating_persona.
function Get-ExakitSkillGatingPersona {
    param([string]$Id)
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return "" }
    $md = Join-Path (Join-Path $dir $Id) "SKILL.md"
    if (-not (Test-Path $md)) { return "" }
    if (Test-ExakitSkillPersonaOpen -Path $md) { return "" }
    return (Get-ExakitSkillPersona -Path $md)
}

# Install-ExakitPersonaSkills - place the skills of the personas this kit now has;
# the installer places skills before the persona question. Twin of
# exakit_install_persona_skills.
function Install-ExakitPersonaSkills {
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return }
    $placed = 0
    $script:ExakitSkillsRecordedMemo = $null
    foreach ($d in (Get-ChildItem -Path $dir -Directory -ErrorAction SilentlyContinue)) {
        $md = Join-Path $d.FullName "SKILL.md"
        if (-not (Test-Path $md)) { continue }
        if (-not (Get-ExakitSkillPersona -Path $md)) { continue }
        if (-not (Test-ExakitSkillWanted -Path $md)) { continue }
        if (-not (Copy-ExakitSkill -Source $d.FullName -Name $d.Name)) { continue }
        Write-ExakitLog "OK" "Installed skill: $($d.Name) (with its persona)"
        $placed++
    }
    if ($placed -gt 0) { Set-ExakitSkillsRecord }
}

function Test-ExakitSkillWanted {
    param([string]$Path)
    if (-not (Test-ExakitSkillPersonaOpen -Path $Path)) { return $false }
    $owner = Get-ExakitSkillAddon -Path $Path
    if (-not $owner) { return $true }
    return (Test-ExakitMarketplaceAddonInstalled $owner)
}

# Every skill folder the kit places carries this file, holding the skill-set
# version it came from: the kit's proof of ownership. A folder without it is
# never replaced, retired or removed. Twin of EXAKIT_SKILL_MARK in common.sh.
function Get-ExakitSkillMarkName { return ".exakit-owned" }

# Get-ExakitSkillsRecordedMemo - the names an OLDER kit's
# components.skills.installed records, or "marked" once a full skills install of
# this kit has marked every folder it owns (components.skills.marked). Read once
# per entry point; each one sets $script:ExakitSkillsRecordedMemo to $null.
# Twin of _exakit_skills_recorded.
function Get-ExakitSkillsRecordedMemo {
    if ($null -eq $script:ExakitSkillsRecordedMemo) {
        $marked = $null
        try { $marked = Get-ExakitManifestValue "components.skills.marked" } catch { $marked = $null }
        if ("$marked" -eq "True") {
            $script:ExakitSkillsRecordedMemo = @("marked")
        } else {
            $recorded = @()
            try { $recorded = @(Get-ExakitManifestValue "components.skills.installed") } catch { $recorded = @() }
            $script:ExakitSkillsRecordedMemo = @("") + @($recorded | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        }
    }
    return $script:ExakitSkillsRecordedMemo
}

# Test-ExakitSkillTreeSame <a> <b> - the same files with the same bytes.
function Test-ExakitSkillTreeSame {
    param([string]$Left, [string]$Right)
    $l = @(Get-ChildItem -LiteralPath $Left -Recurse -File -Force -ErrorAction SilentlyContinue)
    $r = @(Get-ChildItem -LiteralPath $Right -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($l.Count -ne $r.Count) { return $false }
    foreach ($file in $l) {
        $other = Join-Path $Right $file.FullName.Substring($Left.TrimEnd('\', '/').Length).TrimStart('\', '/')
        if (-not (Test-Path -LiteralPath $other -PathType Leaf)) { return $false }
        $a = [System.IO.File]::ReadAllBytes($file.FullName)
        $b = [System.IO.File]::ReadAllBytes($other)
        if ($a.Length -ne $b.Length) { return $false }
        for ($i = 0; $i -lt $a.Length; $i++) { if ($a[$i] -ne $b[$i]) { return $false } }
    }
    return $true
}

# Test-ExakitSkillEarlierCopy <root> <name> - is <root>\<name> an add-on skill an
# earlier kit placed, without the mark: its add-on is installed and the kit's, and
# the folder holds only SKILL.md, byte for byte (carriage returns aside) one an
# earlier kit shipped for this skill (marketplace\earlier-skill-copies.txt). Kit
# 0.2.5 on Windows recorded no add-on skill, so after an update the kit kept its
# own dash-server skill as the user's. Twin of _exakit_skill_earlier_copy.
function Test-ExakitSkillEarlierCopy {
    param([string]$Root, [string]$Name)
    $dest = Join-Path $Root $Name
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return $false }
    $src = Join-Path (Join-Path $dir $Name) "SKILL.md"
    if (-not (Test-Path -LiteralPath $src)) { return $false }
    $owner = Get-ExakitSkillAddon -Path $src
    if (-not $owner) { return $false }
    $files = @(Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue)
    if ($files.Count -ne 1 -or $files[0].Name -ne "SKILL.md" -or $files[0].PSIsContainer) { return $false }
    $list = Join-Path (Join-Path (Get-ExakitMarketplaceRoot) "marketplace") "earlier-skill-copies.txt"
    if (-not (Test-Path -LiteralPath $list)) { return $false }
    $bytes = @([System.IO.File]::ReadAllBytes($files[0].FullName) | Where-Object { $_ -ne 13 })
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $digest = -join ($sha.ComputeHash([byte[]]$bytes) | ForEach-Object { $_.ToString("x2") }) } finally { $sha.Dispose() }
    if (@(Get-Content -LiteralPath $list) -notcontains "$Name $digest") { return $false }
    if (-not (Test-ExakitMarketplaceAddonInstalled $owner)) { return $false }
    return [bool](Test-ExakitComponentManaged $owner)
}

# Test-ExakitSkillIsKits <root> <name> - is <root>\<name> the kit's to replace or
# remove: it carries the mark, or (until the first full skills install of this
# kit) it is a copy an older kit placed: byte for byte the kit's skill, or named
# by the older record and not an add-on's skill whose add-on is missing. Kit
# 0.2.5 replaced every folder of a skill it placed, but its record also listed a
# user's folder under a held-back add-on skill's name. Twin of _exakit_skill_is_kits.
function Test-ExakitSkillIsKits {
    param([string]$Root, [string]$Name)
    $dest = Join-Path $Root $Name
    if (Test-Path -LiteralPath (Join-Path $dest (Get-ExakitSkillMarkName))) { return $true }
    # Decided before an add-on's own uninstall dropped its receipt (see
    # Save-ExakitAddonSkillKits): its earlier copies no longer pass the check
    # below once it is gone.
    if (@($script:ExakitSkillKitsDecided) -contains $dest) { return $true }
    if (Test-ExakitSkillEarlierCopy -Root $Root -Name $Name) { return $true }
    $memo = @(Get-ExakitSkillsRecordedMemo)
    if ($memo -contains "marked") { return $false }
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return $false }
    $src = Join-Path $dir $Name
    if (-not (Test-Path -LiteralPath (Join-Path $src "SKILL.md"))) { return $false }
    if (Test-ExakitSkillTreeSame -Left $src -Right $dest) { return $true }
    if ($memo -contains $Name) { return (-not (Get-ExakitSkillGatingAddon $Name)) }
    return $false
}

# Save-ExakitAddonSkillKits <id>... - decide NOW which folders of these add-ons'
# skills are the kit's, and keep the answer ($script:ExakitSkillKitsDecided) for
# the removal after the add-ons' own uninstall. That uninstall drops the
# receipt, and an unmarked copy an earlier kit placed (0.2.5) is the kit's only
# while its add-on is installed: decided afterwards, the folder the --dry-run
# listed was kept. Twin of _exakit_skills_decide_kits.
function Save-ExakitAddonSkillKits {
    param([string[]]$Ids)
    $script:ExakitSkillsRecordedMemo = $null
    $script:ExakitSkillKitsDecided = @()
    $decided = @()
    foreach ($id in @($Ids)) {
        if (-not $id) { continue }
        foreach ($name in @(Get-ExakitSkillsForAddon $id)) {
            foreach ($root in @(Get-ExakitSkillRoots)) {
                $dest = Join-Path $root $name
                if (-not (Test-Path -LiteralPath $dest)) { continue }
                if (Test-ExakitSkillIsKits -Root $root -Name $name) { $decided += $dest }
            }
        }
    }
    $script:ExakitSkillKitsDecided = $decided
}

# Copy-ExakitSkill <src> <name> - place one skill in every discovery root where
# the folder is absent or the kit's, and mark it. A folder of that name the kit
# did not place is the user's: kept, and said in one line. Returns $true when
# the skill reached at least one root. Twin of _exakit_skill_place.
function Copy-ExakitSkill {
    param([string]$Source, [string]$Name)
    $version = ""
    try { $version = Get-ExakitSkillsLocalVersion } catch { $version = "" }
    if (-not $version) { $version = "unknown" }
    $placed = $false
    foreach ($destRoot in (Get-ExakitSkillRoots)) {
        $dest = Join-Path $destRoot $Name
        if ((Test-Path -LiteralPath $dest) -and -not (Test-ExakitSkillIsKits -Root $destRoot -Name $Name)) {
            Warn2 "Kept your own skill folder $dest (the kit did not place it, so it did not replace it)."
            continue
        }
        if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        Copy-Item -Recurse -Force -Path (Join-Path $Source "*") -Destination $dest
        Set-Content -Path (Join-Path $dest (Get-ExakitSkillMarkName)) -Value $version -Encoding Ascii
        $placed = $true
    }
    return $placed
}

# Remove-ExakitSkillCopy <name> - take one back out of every root where the
# folder is the kit's. Twin of _exakit_skill_unplace.
function Remove-ExakitSkillCopy {
    param([string]$Name)
    foreach ($destRoot in (Get-ExakitSkillRoots)) {
        $dest = Join-Path $destRoot $Name
        if (-not (Test-Path $dest)) { continue }
        if (-not (Test-ExakitSkillIsKits -Root $destRoot -Name $Name)) { continue }
        Remove-Item -Recurse -Force $dest
    }
}

# Install-ExakitAddonSkills <id> - place the skills that add-on owns, as part of
# installing it. Generic: the owner is read out of each SKILL.md, so a future
# add-on ships a skill by declaring "addon: <id>" and nothing here learns its
# name. Twin of exakit_install_addon_skills.
function Install-ExakitAddonSkills {
    param([string]$Id)
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return }
    $script:ExakitSkillsRecordedMemo = $null
    foreach ($name in (Get-ExakitSkillsForAddon $Id)) {
        $src = Join-Path $dir $name
        if (-not (Test-Path (Join-Path $src "SKILL.md"))) { continue }
        if (-not (Copy-ExakitSkill -Source $src -Name $name)) { continue }
        Write-ExakitLog "OK" "Installed skill: $name (with $Id)"
    }
}

# Remove-ExakitAddonSkills <id> - and take them out again when the add-on goes.
# A skill left behind still advertises triggers for a tool that is no longer on
# the machine. Twin of exakit_remove_addon_skills.
function Remove-ExakitAddonSkills {
    param([string]$Id)
    $script:ExakitSkillsRecordedMemo = $null
    foreach ($name in (Get-ExakitSkillsForAddon $Id)) {
        Remove-ExakitSkillCopy -Name $name
    }
}

function Get-ExakitSkillSummary {
    param([string]$Description)
    $text = $Description
    if (-not $text) { return "" }
    $idx = $text.IndexOf("Triggers")
    if ($idx -ge 0) { $text = $text.Substring(0, $idx) }
    $idx = $text.IndexOf(". ")
    if ($idx -ge 0) { $text = $text.Substring(0, $idx) }
    # A dangling connector reads as a truncation bug rather than an ellipsis.
    $trailing = '[\s\u2014,:-]+$'
    $text = ($text.Trim() -replace $trailing, '')
    if ($text.Length -le 64) { return $text }
    $out = ""
    foreach ($word in ($text -split ' ')) {
        if (($out.Length + $word.Length + 1) -gt 61) { break }
        if ($out -eq "") { $out = $word } else { $out = $out + " " + $word }
    }
    return (($out -replace $trailing, '') + "...")
}

# Get-ExakitSkillsRegistry - one row per skill. Skills whose frontmatter does
# not parse are skipped here, so they are skipped everywhere (list AND install
# read this one function).
function Get-ExakitSkillsRegistry {
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return @() }
    $rows = @()
    foreach ($skillDir in (Get-ChildItem -Path $dir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $md = Join-Path $skillDir.FullName "SKILL.md"
        if (-not (Test-Path $md)) { continue }
        $name = Get-ExakitSkillField -Path $md -Field "name"
        if (-not $name) { continue }
        $desc = Get-ExakitSkillField -Path $md -Field "description"
        $rows += [pscustomobject]@{
            Id      = $skillDir.Name
            Name    = $name
            Summary = (Get-ExakitSkillSummary -Description $desc)
        }
    }
    return $rows
}

# Get-ExakitSkillState - installed (in every discovery root), partial (in
# some), or available (in none). "partial" is worth its own word: it is what a
# half-finished install or a hand-deleted copy looks like, and the remedy
# differs from a clean "never installed".
function Get-ExakitSkillState {
    param([string]$Id)
    $roots = @(Get-ExakitSkillRoots)
    $have = 0
    foreach ($root in $roots) {
        if (Test-Path (Join-Path (Join-Path $root $Id) "SKILL.md")) { $have++ }
    }
    if ($have -eq 0) { return "available" }
    if ($have -eq $roots.Count) { return "installed" }
    return "partial"
}

# Get-ExakitSkillGatingAddon <name> - the add-on that gates this skill and is
# NOT installed; empty when the skill is not gated, or the gate is open.
# Twin of _exakit_skill_gating_addon (common.sh).
function Get-ExakitSkillGatingAddon {
    param([string]$Id)
    $dir = Get-ExakitSkillsDir
    if (-not $dir) { return "" }
    $md = Join-Path (Join-Path $dir $Id) "SKILL.md"
    if (-not (Test-Path $md)) { return "" }
    $owner = ""
    try { $owner = Get-ExakitSkillAddon -Path $md } catch { $owner = "" }
    if (-not $owner) { return "" }
    try { if (Test-ExakitMarketplaceAddonInstalled $owner) { return "" } } catch { return "" }
    return $owner
}

# Get-ExakitKitSkillNames - which skill directories are OURS to remove. The
# live kit list first; once the kit copy is gone (uninstall order, or a
# hand-deleted checkout), what the install recorded. Enumerating the discovery
# folders is never an option - they also hold skills the user installed
# themselves, and the kit removes only what it placed. A hardcoded name list
# was the old answer here and it aged badly: it named a skill that never
# shipped and knew nothing of the ones added since.
function Get-ExakitKitSkillNames {
    $names = @()
    try {
        $dir = Get-ExakitSkillsDir
        if ($dir) {
            $names = @(Get-ChildItem -Directory $dir -ErrorAction SilentlyContinue |
                Where-Object { Test-Path (Join-Path $_.FullName "SKILL.md") } |
                ForEach-Object { $_.Name })
        }
    } catch { $names = @() }
    if ($names.Count -eq 0) {
        try {
            $recorded = @(Get-ExakitManifestValue "components.skills.installed")
            $names = @($recorded | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        } catch { $names = @() }
    }
    return $names
}

# Show-ExakitSkills - what skills this kit carries and whether each one has
# reached the agents' discovery folders.
# Get-ExakitSkillsSummaryLine - the one sentence every skill count is read
# against, each number named. Zero buckets are left out rather than printed,
# so a healthy machine reads "13 installed, 13 in this kit" and not a row of
# zeros. Twin of exakit_skills_summary_line (common.sh).
function Get-ExakitSkillsSummaryLine {
    param([int]$Installed, [int]$WithAddons, [int]$NotPlaced, [int]$Total, [int]$WithPersonas = 0)
    $line = "$Installed installed"
    if ($WithAddons -eq 1) { $line = "$line, 1 arrives with its add-on" }
    elseif ($WithAddons -gt 1) { $line = "$line, $WithAddons arrive with their add-ons" }
    if ($WithPersonas -eq 1) { $line = "$line, 1 arrives with its persona" }
    elseif ($WithPersonas -gt 1) { $line = "$line, $WithPersonas arrive with their personas" }
    if ($NotPlaced -gt 0) { $line = "$line, $NotPlaced not placed" }
    return "$line, $Total in this kit"
}

function Show-ExakitSkills {
    param([switch]$Json)
    if (-not (Get-ExakitSkillsDir)) {
        Warn2 "No skills\ directory in this kit build - nothing to list."
        return $false
    }
    $rows = @(Get-ExakitSkillsRegistry)
    if ($rows.Count -eq 0) {
        Warn2 "No SKILL.md files found in this kit copy."
        return $false
    }

    # An add-on's skill arrives with its add-on. Calling it "available" beside
    # advice to run skills-install prescribed a command that deliberately skips
    # it, so a healthy machine read as half-installed forever and an agent
    # following `next` looped. Give the case its own state, name the add-on that
    # owns it, and leave it out of the pending count the advice is computed
    # from. Twin of the same branch in exakit_skills_list (common.sh).
    # The same three buckets as exakit_skills_list, so the labelled tally and
    # the --json counts agree on both halves: installed, waiting for an add-on
    # (a half-placed copy of one is the same case - skills-install will not
    # touch it, installing the add-on places it whole), and not placed.
    $entries = @()
    $pending = 0
    $placed = 0
    $gated = 0
    $personaGated = 0
    foreach ($row in $rows) {
        $state = Get-ExakitSkillState -Id $row.Id
        $owner = Get-ExakitSkillGatingAddon -Id $row.Id
        if ($state -ne "installed" -and $owner) {
            $gated++
            $entries += [pscustomobject]@{
                name = $row.Id; state = "needs-addon"; addon = $owner
                remedy = "exakit marketplace $owner"; summary = $row.Summary
                panel = "with $owner"
            }
            continue
        }
        $persona = Get-ExakitSkillGatingPersona -Id $row.Id
        if ($state -ne "installed" -and $persona) {
            $personaGated++
            $entries += [pscustomobject]@{
                name = $row.Id; state = "needs-persona"; persona = $persona
                remedy = "exakit persona add $persona"; summary = $row.Summary
                panel = "with $persona"
            }
            continue
        }
        if ($state -ne "installed") { $pending++ } else { $placed++ }
        $entries += [pscustomobject]@{ name = $row.Id; state = $state; summary = $row.Summary; panel = $state }
    }

    if ($Json) {
        # Straight to the console stream: the caller discards this function's
        # pipeline output to read its boolean, which used to swallow the JSON
        # with it - `exakit skills --json` printed nothing and exited 0.
        # Twin of exakit_skills_list --json: the panel's verdict as data, from
        # the manifest and the cached versions document (no network).
        $skjHave = Get-ExakitManifestValue "components.skills.version"
        $skjWant = Get-ExakitVersionsValue -Path "components.skills.version"
        # $pending already excludes the add-on-gated rows: skills-install cannot
        # place those, so counting them would prescribe a command that changes
        # nothing, forever.
        $skjMissing = $pending
        $skjStatus = "current"; $skjNext = $null
        if ($skjHave -and $skjWant -and ("$skjHave" -ne "$skjWant")) { $skjStatus = "update_pending"; $skjNext = "exakit update" }
        elseif ($skjMissing -gt 0) { $skjStatus = "missing"; $skjNext = "exakit skills-install" }
        $skjDoc = [ordered]@{
            # `panel` is the human column only; it never reaches the contract.
            skills = @($entries | Select-Object -Property * -ExcludeProperty panel)
            # Four labelled counts, installed + needs_addon + missing = total:
            # the installer's sentence, the folders on disk and this listing
            # each counted something different and said so nowhere. Twin of
            # the counts object in exakit_skills_list --json.
            counts = [ordered]@{
                installed = $placed; needs_addon = $gated; needs_persona = $personaGated; missing = $skjMissing; total = $rows.Count
            }
            # The rows counted by the very token each row's state carries (audit AGT-16).
            by_state = $(
                $byState = [ordered]@{}
                foreach ($group in @($entries | Group-Object -Property state | Sort-Object -Property Name)) { $byState[$group.Name] = $group.Count }
                $byState
            )
            installed_version = $(if ($skjHave) { "$skjHave" } else { $null })
            advertised_version = $(if ($skjWant) { "$skjWant" } else { $null })
            status = $skjStatus
            next = $skjNext
        }
        [Console]::Out.WriteLine(($skjDoc | ConvertTo-Json -Depth 4 -Compress))
        return $true
    }

    Write-Host ""
    Start-ExakitPanel "Exasol skills"
    foreach ($entry in $entries) {
        Write-ExakitPanelLine ("{0,-26} {1,-22} {2}" -f $entry.name, $entry.panel, $entry.summary)
    }
    Write-ExakitPanelLine ""
    # What the rows add up to, every number labelled: the table alone left a
    # reader counting rows against the installer's sentence.
    Write-ExakitPanelLine (Get-ExakitSkillsSummaryLine -Installed $placed -WithAddons $gated -NotPlaced $pending -Total $rows.Count -WithPersonas $personaGated)
    # Stale beats pending in the advice: copies that exist but predate a kit
    # update are the case a user cannot see for themselves, and the remedy is
    # the same command either way.
    #
    # This branch existed only in the shell twin. On Windows a kit update that
    # left the installed copies behind said nothing at all -- the skills read
    # "installed", which was true and useless, and the reader had no way to know
    # the kit had moved underneath them. It matters more now that the skill set
    # has a version that actually changes.
    # Twin of the same block in exakit_skills_list (common.sh).
    $skillsHave = Get-ExakitManifestValue "components.skills.version"
    $skillsWant = Get-ExakitVersionsValue -Path "components.skills.version"
    if ($skillsHave -and $skillsWant -and ("$skillsHave" -ne "$skillsWant")) {
        Write-ExakitPanelLine "Installed skill set $skillsHave; the kit advertises $skillsWant."
        Write-ExakitPanelLine "Fetch and install them:  exakit update"
    } elseif ($pending -gt 0) {
        Write-ExakitPanelLine "Install or refresh every skill:  exakit skills-install"
    }
    # Nothing when everything is installed and current. "All installed. Refresh
    # after a kit update: exakit skills-install" stood here, telling the reader
    # to watch for a condition this panel now watches for them.
    Write-ExakitPanelLine "Agents load a skill only when its triggers match your request."
    Complete-ExakitPanel
    Write-Host ""
    return $true
}

function Install-ExakitSkills {
    $repoRoot = Get-ExakitRepoRoot
    if (-not $repoRoot) { Warn2 "Could not locate the kit to find its skills\ directory."; return $false }
    $skillsSrc = Join-Path $repoRoot "skills"
    if (-not (Test-Path $skillsSrc)) { Warn2 "No skills\ directory in this kit build yet - nothing to install."; return $false }

    $installed = 0
    $gated = 0
    $kept = 0
    $script:ExakitSkillsRecordedMemo = $null
    foreach ($skillDir in (Get-ChildItem -Path $skillsSrc -Directory -ErrorAction SilentlyContinue)) {
        if (-not (Test-Path (Join-Path $skillDir.FullName "SKILL.md"))) { continue }
        # Frontmatter that does not parse is skipped HERE as well as in the
        # listing: a skill an agent cannot identify is not one worth copying,
        # and installing what `exakit skills` refuses to show would be a lie.
        if (-not (Get-ExakitSkillField -Path (Join-Path $skillDir.FullName "SKILL.md") -Field "name")) {
            Warn2 "Skipping $($skillDir.Name): its SKILL.md has no readable name in the frontmatter."
            continue
        }
        # An add-on's skill waits for its add-on. It is placed by the add-on
        # install instead, so a reader who never opens the marketplace is not
        # given triggers for three tools they do not have - and one who installs
        # an add-on later gets its skill as part and parcel of that install. On a
        # refresh this also keeps the add-ons you DO have current without
        # resurrecting the ones you removed. Counted, so the closing sentence
        # can say where the rest of the set is.
        if (-not (Test-ExakitSkillWanted -Path (Join-Path $skillDir.FullName "SKILL.md"))) { $gated++; continue }
        $name = $skillDir.Name
        # A folder of this name the user keeps is left alone (one line each);
        # the skill counts as placed when it reached at least one root.
        if (-not (Copy-ExakitSkill -Source $skillDir.FullName -Name $name)) { $kept++; continue }
        # The names go to the logfile, not the screen: nine ticked lines say
        # nothing the count does not, and `exakit skills` lists them any time.
        if ($script:LogFile) { "OK    Installed skill: $name" | Add-Content -Path $script:LogFile }
        $installed++
    }
    if ($installed -eq 0) { Warn2 "No SKILL.md files found under $skillsSrc - nothing to install."; return $false }
    # "Installed 8 AI skills" beside 13 rows in `exakit skills` read as five
    # lost: name the whole set and where the rest come from. With nothing
    # gated the sentence is unchanged. Twin of the same branch in
    # exakit_install_skills (common.sh).
    if ($gated -gt 0) {
        if ($gated -eq 1) { $arrive = "1 arrives with its add-on" } else { $arrive = "$gated arrive with their add-ons" }
        Ok "Installed $installed of $($installed + $gated + $kept) AI skills ($arrive) for Claude Code (~\.claude\skills) and open-standard agents (~\.agents\skills)"
    } else {
        if ($installed -eq 1) { $skillUnit = "AI skill" } else { $skillUnit = "AI skills" }
        Ok "Installed $installed $skillUnit for Claude Code (~\.claude\skills) and open-standard agents (~\.agents\skills)"
    }

    # A skill the NEW set no longer carries leaves the discovery roots with the
    # update: it was placed by the kit - the manifest's installed list is the
    # proof - and left behind it keeps firing its triggers forever for a
    # workflow this kit no longer ships. Only recorded names are touched; the
    # roots also hold skills the user installed themselves, which the kit must
    # never remove; Remove-ExakitSkillCopy also takes only the kit's folders.
    # Twin of the same block in exakit_install_skills (common.sh),
    # which this side never had - rename or retire a skill and every Windows
    # machine kept the old copy indefinitely.
    $retired = 0
    $previous = @()
    try { $previous = @(Get-ExakitManifestValue "components.skills.installed") } catch { $previous = @() }
    foreach ($prevName in $previous) {
        $prevName = "$prevName".Trim()
        if (-not $prevName) { continue }
        # Kept: still in the set and still wanted here. One whose gate is now
        # closed (a persona this kit was never set up as, an add-on not
        # installed) goes too. Twin of the same rule in exakit_install_skills.
        $prevMd = Join-Path (Join-Path $skillsSrc $prevName) "SKILL.md"
        if ((Test-Path $prevMd) -and (Test-ExakitSkillWanted -Path $prevMd)) { continue }
        Remove-ExakitSkillCopy -Name $prevName
        Write-ExakitLog "OK" "Retired skill: $prevName (no longer in the kit's skill set, or not for this kit)"
        $retired++
    }
    if ($retired -eq 1) { $retiredUnit = "skill" } else { $retiredUnit = "skills" }
    if ($retired -gt 0) { Ok "Retired $retired $retiredUnit the new set no longer carries" }

    # Record what was placed and which skill-set version it is - twin of the
    # record the shell has always written. Without it a Windows install could
    # never say its skills were stale, and a full uninstall had no list of its own.
    Set-ExakitSkillsRecord
    # Every folder the kit owns now carries its mark (an older kit's copies were
    # adopted above or retired): from here on only the mark makes one the kit's.
    Set-ExakitManifestValue "components.skills.marked" $true
    # The read-only allowlist the skill documents, applied for real.
    Write-ExakitReadonlyAllowlistReport
    Info "Restart or reload your AI client to pick them up."
    return $true
}

# Write-ExakitReadonlyAllowlistReport - apply the allowlist and say what
# happened. Shared by the skills install and the update run (a 0.2.5 kit's
# rules, which its update would otherwise keep). Twin of
# exakit_report_readonly_allowlist in common.sh.
function Write-ExakitReadonlyAllowlistReport {
    $applied = Set-ExakitReadonlyAllowlist
    if ($applied -eq "ADDED 0") {
        # ADDED 0 is the nothing-changed branch, so it fired on every re-run to
        # report that nothing happened. The branch below, where commands really
        # are allowlisted, still says so.
        Write-ExakitLog "INFO" "Read-only command allowlist already present in ~\.claude\settings.json."
    } elseif ($applied -like "ADDED *") {
        Ok "Read-only exakit commands allowlisted in ~\.claude\settings.json (status, info, version, mcp-doctor --json, logs, catalog, preflight, guide, mcp-status, skills; uninstall and a repairing mcp-doctor stay gated)."
    } else {
        Warn2 "~\.claude\settings.json could not be merged safely ($applied) - the allowlist in skills/reducing-agent-prompts.md shows what to add by hand."
    }
}

# Request-ExakitSkillsInstallOffer - after setup, place the skills where CLI
# agents can find them. Mirrors exakit_maybe_offer_skills_install. Always
# installs - no prompt - so the skills are present without requiring
# interactive confirmation, on both interactive and non-interactive runs.
# Confirm-ExakitRuntimeRunning [-Deploy] - the kit's self-heal for "the
# database is not answering", shared by every command about to speak SQL. A
# deployment that is merely stopped is started; a missing one is deployed only
# when the caller allows it, and otherwise refused with the exact command that
# fixes it.
# Twin of exakit_ensure_runtime_running in common.sh.
# Test-ExakitRuntimeAnswersQuick - is the kit's own database answering right now?
# The port, then a completed TLS handshake on it: a fraction of a second, no
# launcher, no heal. NOT the whole truth (the launcher's word outranks the port,
# see Test-PersonalDeploymentRunning) - only enough to draw a menu before the
# full check, which the caller still owes before it loads anything. Twin of
# exakit_runtime_answers_quick.
function Test-ExakitRuntimeAnswersQuick {
    try {
        if ((Get-ExakitManifestValue "runtime.type") -ne "personal") { return $false }
        foreach ($name in @("Get-PersonalDbPort", "Test-PersonalTlsAnswers", "Test-ExakitPortInUse")) {
            if (-not (Get-Command $name -ErrorAction SilentlyContinue)) { return $false }
        }
        if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
        if (-not $script:PersonalDeployDir -or -not (Test-Path $script:PersonalDeployDir)) { return $false }
        if (-not (Test-ExakitPortInUse (Get-PersonalDbPort))) { return $false }
        return [bool](Test-PersonalTlsAnswers)
    } catch { return $false }
}

function Confirm-ExakitRuntimeRunning {
    param([switch]$Deploy)
    $runtimeType = Get-ExakitManifestValue "runtime.type"
    if ($runtimeType -eq "personal") {
        if (-not (Get-Command Get-PersonalStatus -ErrorAction SilentlyContinue)) { return }
        # Not a start, a deploy or a heal of a deployment that is not the
        # kit's (Get-ExakitPersonalDbState): refused, said, nothing run.
        if (-not (Test-ExakitKitDatabaseGuard)) { return }
        if (Test-PersonalDeploymentRunning) { return }
        if (Test-PersonalDeploymentExists) {
            # Asked for (exakit start, Start-ExakitDatabase): a start, not a heal.
            if ($script:ExakitStartAsked) { Info "Starting the database" }
            else { Info "Self-heal: the database is deployed but not running - starting it" }
            Start-Personal
            # The same repair the install uses: a start the launcher took
            # without acting on is finished by its own deploy. NOT followed by
            # Wait-PersonalReady, which would spend the whole budget a second
            # time before saying anything.
            if (-not (Wait-PersonalReadyOrDeploy)) {
                # The deploy met the WSL kernel: repair-runtime is not the fix.
                if ($script:PersonalStartNetworkBlocked) { Stop-PersonalStartNetworkBlocked }
                Fail "The database is deployed but did not come up. Read the state with 'exakit status', or repair with: exakit repair-runtime"
            }
            Clear-ExakitStartSoftFailure
            return
        }
        if ($Deploy) {
            Info "Self-heal: no database deployment found - deploying one"
            # Its result counts. Install-PersonalDeployment reports "no database"
            # by setting PersonalNoDatabase and returning (the soft path the
            # installer relies on), having already said why; returning here
            # regardless let `exakit start` exit 0 with nothing behind it.
            # Same check as setup-windows.ps1. Twin of the sh self-heal.
            $script:PersonalNoDatabase = $false
            Install-PersonalDeployment
            if ($script:PersonalNoDatabase) {
                Fail "No database could be deployed (the reason is above). Once it is fixed, re-run the installer: $(Get-ExakitInstallCommand)"
            }
            return
        }
        Fail "No database found. Start one with: exakit start (or re-run the installer)"
    }
}

# ---------------------------------------------------------------------------
# Marketplace add-ons (twin of the exakit_marketplace_* block in common.sh)
# ---------------------------------------------------------------------------
# Optional tools the kit can install but the setup scripts never do: the user
# picks them from `exakit marketplace` (Space toggles, Enter installs), or
# says yes to the closing offer after an install. Only kit-managed installs
# join the routine update flow, and an add-on that is already on the machine
# (kit-managed or a system install) is never advertised.
#
# Python add-ons are declared in marketplace/catalog.json and implemented in
# marketplace/addons/<id>.py.
# The add-on's one-line description is NOT one of those changes: it is the About
# field of its own repository, read through Get-ExakitMarketplaceAddonDescription.
# (CI guards move with it: the expected-components set in versions.yml and the
# COUPLED fallback-constant table in versions-bump.yml.)
# Get-ExakitVersionPlain <version> - a version as the tables spell it: no
# leading "v".
#
# Upstreams disagree about the prefix. Most of what the kit reports is a bare
# number because that is what its source says, but json-tables takes its version
# from a git tag and reported "v0.2" - one row in two tables wearing a prefix
# none of its neighbours wore, which reads as a different KIND of version rather
# than the same thing spelled differently.
#
# Normalised where versions are DISPLAYED, never where they are compared or
# stored. Anything that is not a "v" followed by a digit is returned untouched.
# Twin of exakit_version_plain in common.sh.
function Get-ExakitVersionPlain {
    param([string]$Version)
    if ($Version -match '^v[0-9]') { return $Version.Substring(1) }
    return $Version
}

# Test-ExakitVersionSame - true when the two name the same version, with a
# leading "v" before a digit ignored on both sides.
#
# Equality is where the spelling difference turned into a wrong answer. The
# pin says v0.6.1 (a git tag) and the semantic-views probe answers 0.6.1, so a
# plain -eq called them different: every `exakit update` "updated"
# semantic-views 0.6.1 -> v0.6.1 (retiring and re-registering its module),
# never said everything was current, and the update notice came back after
# every command. Every place that asks "is the installed version the
# advertised one" asks it here. Empty never matches.
# Twin of exakit_version_same in common.sh.
function Test-ExakitVersionSame {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    return ((Get-ExakitVersionPlain $A) -eq (Get-ExakitVersionPlain $B))
}

function Get-ExakitMarketplaceRoot {
    if (Test-Path (Join-Path $script:ExakitMarketplaceSourceRoot 'marketplace\catalog.json')) {
        return $script:ExakitMarketplaceSourceRoot
    }
    return (Get-ExakitRepoRoot)
}

# Catalog rows and their order live in marketplace/catalog.json.
function Get-ExakitMarketplaceAddons {
    $catalogPath = Join-Path (Join-Path (Get-ExakitMarketplaceRoot) 'marketplace') 'catalog.json'
    if (-not (Test-Path $catalogPath)) { return @() }
    try { $catalog = Get-Content -LiteralPath $catalogPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw "Invalid marketplace/catalog.json: $_" }
    if ($catalog.schema_version -ne 1 -or $null -eq $catalog.addons) {
        throw 'marketplace/catalog.json needs schema_version 1 and an addons list'
    }
    $seen = @{}
    $result = @()
    foreach ($row in $catalog.addons) {
        $id = [string]$row.id
        if ($id -cnotmatch '^[a-z0-9][a-z0-9_-]*$' -or $seen.ContainsKey($id)) {
            throw "Invalid or repeated add-on id: $id"
        }
        if ($row.backend -ne 'python' -or $null -ne $row.label -or -not $row.default_version) {
            throw "Invalid marketplace definition: $id"
        }
        # The add-on's GitHub repository, as tools/addon_github.py copied it: the repo and name go into URLs
        # and file names, the About into a terminal, so each is held to its plain shape. Twin of model.github_block.
        $gh = $row.github
        $ghRepo = [string]$gh.repo; $ghName = [string]$gh.name; $ghAbout = [string]$gh.about
        if ($null -eq $gh -or $ghRepo -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\z' -or $ghRepo.Contains('..') -or
            [string]$gh.url -cne "https://github.com/$ghRepo" -or $ghName -notmatch '^[A-Za-z0-9._-]+\z' -or
            -not $ghAbout.Trim() -or $ghAbout.Length -gt 300 -or $ghAbout -match '\p{Cc}') {
            throw "Invalid marketplace definition: ${id}: github must name the add-on's repository (tools/addon_github.py)"
        }
        if ($null -ne $row.visible -and $row.visible -isnot [bool]) { throw "Invalid visible setting: $id" }
        # The line the kit writes for an add-on it builds itself (DOC-13). Twin of model.load_addons.
        $kitAbout = ([string]$row.kit_about).Trim()
        if ($kitAbout.Length -gt 120 -or $kitAbout -match '[\p{Cc}|"]') { throw "Invalid marketplace definition: ${id}: kit_about must be one line of at most 120 characters" }
        $seen[$id] = $true
        $visible = ($row.visible -ne $false)
        $stem = (($id -split '[-_]') | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join ''
        $label = if ($ghName -ceq $id) { $id } else { "$ghName ($id)" }
        $addon = [pscustomobject]@{
            Id = $id; Label = $label
            GitHubRepo = $ghRepo; GitHubUrl = [string]$gh.url; GitHubName = $ghName; GitHubAbout = $ghAbout
            KitAbout = $kitAbout
            InstallFn = "Invoke-Marketplace${stem}Install"
            ValidateFn = "Invoke-Marketplace${stem}Validate"
            UpdateFn = "Invoke-Marketplace${stem}Update"
            VersionFn = "Invoke-Marketplace${stem}InstalledVersion"
            NeedsUpdateFn = "Invoke-Marketplace${stem}NeedsUpdate"
            UninstallFn = "Invoke-Marketplace${stem}Uninstall"
            SystemPresentFn = "Invoke-Marketplace${stem}SystemPresent"
            ApplicableFn = "Invoke-Marketplace${stem}Applicable"
            ReasonFn = "Invoke-Marketplace${stem}ApplicableReason"
            SummaryFn = "Invoke-Marketplace${stem}Summary"
            StatusFn = "Invoke-Marketplace${stem}Status"
            StartFn = "Invoke-Marketplace${stem}Start"
            StopFn = "Invoke-Marketplace${stem}Stop"
            UrlFn = "Invoke-Marketplace${stem}Url"
            LogFn = "Invoke-Marketplace${stem}LogPath"
            AutostartFn = "Invoke-Marketplace${stem}AutostartCommand"
            LatestFn = "Invoke-Marketplace${stem}Latest"
            EnvVar = 'EXAKIT_' + $id.ToUpperInvariant().Replace('-', '_') + '_VERSION'
            FallbackVar = ''
        }
        $addon | Add-Member -NotePropertyName Visible -NotePropertyValue $visible -Force
        $addon | Add-Member -NotePropertyName Backend -NotePropertyValue ([string]$row.backend) -Force
        $addon | Add-Member -NotePropertyName DefaultVersion -NotePropertyValue ([string]$row.default_version) -Force
        $result += $addon
    }
    return $result
}

function Get-ExakitMarketplaceVersionsDoc {
    if ($env:EXAKIT_VERSION_POLICY -and $env:EXAKIT_VERSION_POLICY -notin @('manifest', 'latest')) { return '' }
    return (Resolve-ExakitVersionsDoc)
}

# An add-on's read-only answers (is it installed, which version, does it apply here) are asked again and again while
# one screen is built, and each asks Python: they are remembered for the run. Anything that changes an add-on forgets
# them all first. Twin of _EXAKIT_HOOK_MEMO in common.sh.
$script:ExakitHookMemo = @{}

function Invoke-ExakitMarketplacePython {
    param([string]$Id, [string]$Operation, [bool]$DryRun = $false)
    if ($Operation -in @('install', 'update', 'uninstall', 'validate', 'start', 'stop')) { $script:ExakitHookMemo.Clear() }
    if ($DryRun -or $Operation -notin @('installed-version', 'system-present', 'applicable', 'applicable-reason')) {
        return (Invoke-ExakitMarketplacePythonNow -Id $Id -Operation $Operation -DryRun $DryRun)
    }
    $key = "$Id|$Operation"
    if (-not $script:ExakitHookMemo.ContainsKey($key)) {
        $script:ExakitHookMemo[$key] = Invoke-ExakitMarketplacePythonNow -Id $Id -Operation $Operation
    }
    return $script:ExakitHookMemo[$key]
}

function Invoke-ExakitMarketplacePythonNow {
    param([string]$Id, [string]$Operation, [bool]$DryRun = $false)
    $root = Get-ExakitMarketplaceRoot
    $service = Join-Path (Join-Path $root 'marketplace') 'service.py'
    # A dry run changes nothing, so it installs nothing either: it is read-only
    # and answers with the Python or uv already here. Twin of the query mode
    # _exakit_marketplace_python gives `uninstall --dry-run`.
    $mutating = ($Operation -in @('install', 'update', 'uninstall', 'validate', 'start', 'stop')) -and -not $DryRun
    $python = if (-not $mutating -and (Get-Command Get-ExakitPersonaPython -ErrorAction SilentlyContinue)) { Get-ExakitPersonaPython } else { '' }
    $uv = if ($python) { '' } else { Get-ExakitUvBin }
    if (-not $uv -and $mutating) {
        $uv = Install-ExakitUv
    }
    if (-not $python -and -not $uv) {
        if ($Operation -in @('validate', 'applicable', 'system-present', 'needs-update')) { return $false }
        else { return '' }
    }
    $previousErrorActionPreference = $ErrorActionPreference
    $previousTarget = $env:EXAKIT_MARKETPLACE_TARGET_VERSION
    $previousVersionsDoc = $env:EXAKIT_MARKETPLACE_VERSIONS_DOC
    $previousUvCache = $env:UV_CACHE_DIR
    try {
        $ErrorActionPreference = 'Continue'
        if (-not $env:UV_CACHE_DIR) { $env:UV_CACHE_DIR = Join-Path $script:ExakitHome 'cache/uv' }
        $serviceArgs = @($service, $Id, $Operation)
        if ($DryRun) { $serviceArgs += '--dry-run' }
        if ($Operation -in @('install', 'update', 'latest', 'validate')) {
            $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = Get-ExakitMarketplaceVersionsDoc
        }
        if ($Operation -in @('install', 'update')) {
            $env:EXAKIT_MARKETPLACE_TARGET_VERSION = Get-ExakitComponentAvailable $Id
        }
        $captured = [System.Collections.Generic.List[string]]::new()
        $diagnostics = [System.Collections.Generic.List[string]]::new()
        if ($python) {
            $ErrorActionPreference = "Continue"
            & $python @serviceArgs 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $diagnostics.Add("$_"); return }
                $line = "$_"
                if ($line -match ('^\s*' + [char]0x2022 + '\s+(.+)$')) { Set-ExakitAddonActivity -Message $Matches[1] }
                $captured.Add($line)
            }
        } else {
            $uvArgs = @('run')
            if (-not $mutating) { $uvArgs += '--offline' }
            $uvArgs += @('--python', $script:ManagedPythonVersion, '--no-project', 'python')
            $ErrorActionPreference = "Continue"
            & $uv @uvArgs @serviceArgs 2>&1 | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $diagnostics.Add("$_"); return }
                $line = "$_"
                if ($line -match ('^\s*' + [char]0x2022 + '\s+(.+)$')) { Set-ExakitAddonActivity -Message $Matches[1] }
                $captured.Add($line)
            }
        }
        $code = $LASTEXITCODE
        $lines = @($captured | Where-Object { $_ })
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
        if ($null -eq $previousTarget) { Remove-Item Env:EXAKIT_MARKETPLACE_TARGET_VERSION -ErrorAction SilentlyContinue }
        else { $env:EXAKIT_MARKETPLACE_TARGET_VERSION = $previousTarget }
        if ($null -eq $previousVersionsDoc) { Remove-Item Env:EXAKIT_MARKETPLACE_VERSIONS_DOC -ErrorAction SilentlyContinue }
        else { $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = $previousVersionsDoc }
        if ($null -eq $previousUvCache) { Remove-Item Env:UV_CACHE_DIR -ErrorAction SilentlyContinue }
        else { $env:UV_CACHE_DIR = $previousUvCache }
    }
    if (-not $mutating -and $code -eq 0) {
        foreach ($line in $diagnostics) { [Console]::Error.WriteLine($line) }
    }
    if ($Operation -in @('validate', 'applicable', 'system-present', 'needs-update')) { return ($code -eq 0) }
    if ($Operation -in @('installed-version', 'latest') -and $code -ne 0) { return '' }
    if ($code -ne 0) {
        $failure = (@($lines) + @($diagnostics) | Select-Object -Last 1) -join ''
        throw ($failure + (Get-ExakitProxyHint -ErrorText ((@($lines) + @($diagnostics)) -join " ") -Python))
    }
    if ($DryRun) {
        foreach ($line in $lines) { $shown = Get-ExakitTilde ([string]$line); Info "  will remove: $shown" }
        return $true
    }
    if ($Operation -in @('install', 'update', 'uninstall', 'start', 'stop')) {
        foreach ($line in $lines) { Write-ExakitLog 'INFO' "$Id $line" }
        # What was removed, for a caller that reports it (Invoke-CmdUninstall
        # after an interrupted install). Twin: EXAKIT_ADDON_REMOVED.
        # Progress lines (KitContext.activity) are not removed items.
        if ($Operation -eq 'uninstall') {
            $script:ExakitAddonRemoved = @($lines | Where-Object { [string]$_ -notmatch ('^\s*' + [char]0x2022 + '\s') } |
                ForEach-Object { Get-ExakitTilde ([string]$_) })
        }
        return $true
    }
    return $lines
}

function Invoke-ExakitMarketplaceCli {
    param([ValidateSet('persona_apply', 'installer_flow')][string]$Script,
          [string[]]$CmdArgs = @(), [switch]$AllowFailure)
    $root = Get-ExakitMarketplaceRoot
    $target = Join-Path (Join-Path $root 'marketplace') "$Script.py"
    if (-not (Test-Path -LiteralPath $target)) { Fail "The $Script module is missing from this kit copy. Repair with: exakit update" }
    # Both entry points write (the persona record, the add-ons they start): never the read-only path.
    $readOnly = $false
    $python = if ($readOnly -and (Get-Command Get-ExakitPersonaPython -ErrorAction SilentlyContinue)) { Get-ExakitPersonaPython } else { '' }
    $uv = if ($python) { '' } else { Get-ExakitUvBin }
    if (-not $uv -and -not $readOnly) { $uv = Install-ExakitUv }
    $previousVersionsDoc = $env:EXAKIT_MARKETPLACE_VERSIONS_DOC
    # What the user typed after the add-on's name keeps its quotes on 5.1 (see ConvertTo-ExakitNativeArgs).
    $nativeArgs = ConvertTo-ExakitNativeArgs $CmdArgs
    try {
        $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = Get-ExakitMarketplaceVersionsDoc
        if ($uv) {
            $previousUvCache = $env:UV_CACHE_DIR
            try {
                if (-not $env:UV_CACHE_DIR) { $env:UV_CACHE_DIR = Join-Path $script:ExakitHome 'cache/uv' }
                $uvArgs = @('run')
                if ($readOnly) { $uvArgs += '--offline' }
                $uvArgs += @('--python', $script:ManagedPythonVersion, '--no-project', 'python')
                & $uv @uvArgs $target @nativeArgs
                $code = $LASTEXITCODE
            } finally {
                if ($null -eq $previousUvCache) { Remove-Item Env:UV_CACHE_DIR -ErrorAction SilentlyContinue }
                else { $env:UV_CACHE_DIR = $previousUvCache }
            }
        } else {
            if (-not $python) { Fail "uv is missing. Repair with: exakit update" }
            & $python $target @nativeArgs
            $code = $LASTEXITCODE
        }
    } finally {
        if ($null -eq $previousVersionsDoc) { Remove-Item Env:EXAKIT_MARKETPLACE_VERSIONS_DOC -ErrorAction SilentlyContinue }
        else { $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = $previousVersionsDoc }
    }
    if ($code -ne 0 -and -not $AllowFailure) { exit $code }
}

# Make hook functions only for operations the Python module actually exports.
# This keeps service detection honest and makes a new Python add-on a JSON row
# plus one module, with no edit to this PowerShell file.
function Initialize-ExakitMarketplacePythonHooks {
    $root = Get-ExakitMarketplaceRoot
    $metadata = Join-Path (Join-Path $root 'marketplace') 'metadata.py'
    if (-not (Test-Path $metadata)) { return }
    $python = if (Get-Command Get-ExakitPersonaPython -ErrorAction SilentlyContinue) { Get-ExakitPersonaPython } else { '' }
    $uv = if ($python) { '' } else { Get-ExakitUvBin }
    if (-not $python -and -not $uv) { return }
    if ($python) {
        $rows = @(& $python $metadata $root shell-hooks)
    } else {
        $previousUvCache = $env:UV_CACHE_DIR
        try {
            if (-not $env:UV_CACHE_DIR) { $env:UV_CACHE_DIR = Join-Path $script:ExakitHome 'cache/uv' }
            $uvArgs = @('run')
            if ($script:ExakitReadOnlyQuery) { $uvArgs += '--offline' }
            $uvArgs += @('--python', $script:ManagedPythonVersion, '--no-project', 'python')
            $rows = @(& $uv @uvArgs $metadata $root shell-hooks)
        } finally {
            if ($null -eq $previousUvCache) { Remove-Item Env:UV_CACHE_DIR -ErrorAction SilentlyContinue }
            else { $env:UV_CACHE_DIR = $previousUvCache }
        }
    }
    if ($LASTEXITCODE -ne 0) { return }
    foreach ($row in $rows) {
        $parts = ([string]$row).Split('|')
        if ($parts.Count -ne 3 -or $parts[0] -cnotmatch '^[a-z0-9][a-z0-9_-]*$' -or
            $parts[1] -cnotmatch '^[a-z_]+$' -or $parts[2] -cnotmatch '^[a-z-]+$') { continue }
        $stem = (($parts[0] -split '[-_]') | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join ''
        $method = (($parts[1] -split '_') | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join ''
        $name = "Invoke-Marketplace${stem}${method}"
        if (Get-Command $name -ErrorAction SilentlyContinue) { continue }
        $body = "Invoke-ExakitMarketplacePython -Id '$($parts[0])' -Operation '$($parts[2])'"
        if ($parts[2] -eq 'uninstall') {
            $body = "param([switch]`$DryRun) Invoke-ExakitMarketplacePython -Id '$($parts[0])' -Operation 'uninstall' -DryRun `$DryRun.IsPresent"
        }
        Set-Item -Path "Function:Global:$name" -Value ([scriptblock]::Create($body))
    }
}

# ---------------------------------------------------------------------------
# Add-on "About" text - fetched from the add-on's own repository, cached here
# ---------------------------------------------------------------------------
# The description the marketplace shows is the About field of the add-on's
# repository. Nothing about the wording is stored in this repository, so the team
# that owns a tool owns its one-liner, in one place, and it cannot drift out of
# sync with what we print.
#
# The cache is what makes a network-backed string safe in front of an
# interactive menu, and it is the same mechanism help.ps1 already uses for the
# help documents: a TTL'd file per id, an .attempt- marker so a failure is not
# retried on every run, an atomic write, and a refusal to fetch over anything
# but HTTPS. Only the rows that actually SHOW a description are fetched.
# Twin of the same block in common.sh.

$script:ExakitAboutUrl = if ($env:EXAKIT_ABOUT_URL) { $env:EXAKIT_ABOUT_URL } else { "https://api.github.com/repos" }
$script:ExakitAboutTtl = if ($env:EXAKIT_ABOUT_TTL) { [int]$env:EXAKIT_ABOUT_TTL } else { 86400 }
$script:ExakitAboutOffline = ($env:EXAKIT_ABOUT_OFFLINE -eq "1")
# Hard ceiling on a cached About line. A repository we do not control decides
# this string's length; nothing downstream should have to cope with an
# unbounded one.
$script:ExakitAboutMaxLen = if ($env:EXAKIT_ABOUT_MAX_LEN) { [int]$env:EXAKIT_ABOUT_MAX_LEN } else { 200 }
# Width of the Description cell, in the table and the checkbox label alike. The
# table's rule is 74 columns and the two leading cells spend 30 of them.
$script:ExakitAboutWidth = if ($env:EXAKIT_ABOUT_WIDTH) { [int]$env:EXAKIT_ABOUT_WIDTH } else { 44 }

function Get-ExakitAboutCacheDir {
    if ($env:EXAKIT_ABOUT_CACHE_DIR) { return $env:EXAKIT_ABOUT_CACHE_DIR }
    return (Join-Path $script:ExakitHome "cache\about")
}

# Get-ExakitAddonDocument <id> - the add-on's help document, read from disk.
#
# help.ps1, when loaded, knows the fetched cache copy and validates it, so
# prefer it (-NoFetch keeps it off the network). But setup-windows.ps1
# does not source help.ps1 - and the closing offer runs from there - so the
# shipped locations are resolved here as well.
function Get-ExakitAddonDocument {
    param([string]$Id)
    if (Get-Command Get-ExakitHelpDocument -ErrorAction SilentlyContinue) {
        $doc = Get-ExakitHelpDocument -Id $Id -NoFetch
        if ($doc) { return $doc }
    }
    $candidates = @()
    $candidates += (Join-Path (Join-Path $script:ExakitHome "cache\help") "$Id.json")
    if ($script:LibDir) {
        $candidates += (Join-Path (Join-Path (Split-Path $script:LibDir -Parent) "help") "$Id.json")
    }
    $candidates += (Join-Path (Join-Path $script:ExakitHome "kit") "setup\help\$Id.json")
    foreach ($path in $candidates) {
        if (Test-Path $path) {
            try { return (Get-Content -Raw -Path $path -Encoding UTF8 | ConvertFrom-Json) } catch { }
        }
    }
    return $null
}

# Get-ExakitAddonRepo <id> - the add-on's repository, as owner/name, from the
# catalog's GitHub block.
#
# This value is interpolated into a URL, so it is validated as two plain path
# segments and nothing else. Twin of _exakit_addon_repo.
function Get-ExakitAddonRepo {
    param([string]$Id)
    $addon = $null
    try { $addon = Get-ExakitMarketplaceAddon $Id } catch { $addon = $null }
    if (-not $addon) { return "" }
    $repo = [string]$addon.GitHubRepo
    if ($repo -match '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\z' -and -not $repo.Contains('..')) { return $repo }
    return ""
}

function Test-ExakitAboutCacheFresh {
    param([string]$Path)
    if (-not (Test-Path $Path)) { return $false }
    if ($script:ExakitAboutTtl -le 0) { return $false }
    $age = ((Get-Date) - (Get-Item $Path).LastWriteTime).TotalSeconds
    return ($age -lt $script:ExakitAboutTtl)
}

# Convert-ExakitAboutText <text> - one printable line, filtered ON THE WAY IN.
#
# This is free-form prose from a repository we do not control, printed straight
# into the user's terminal. The help documents get their guarantees from a
# schema; a bare string has none, so the filtering is explicit and happens once,
# before anything reaches the cache: escape sequences removed whole, every
# remaining control character turned into a space (the bare ESC of a
# half-sequence included), whitespace collapsed to one line, length capped on a
# word boundary. Twin of _exakit_about_sanitise / _exakit_about_cap.
function Convert-ExakitAboutText {
    param([string]$Text)
    if (-not $Text) { return "" }
    $esc = [string][char]27
    $bel = [string][char]7
    $clean = $Text
    $clean = [regex]::Replace($clean, "$esc\[[0-9;?]*[A-Za-z]", "")
    $clean = [regex]::Replace($clean, "$esc\]8;;[^$bel$esc]*($bel|$esc\\)", "")
    $clean = [regex]::Replace($clean, "\p{Cc}", " ")
    # The bidi embeddings, overrides and isolates reorder what is printed after them (audit SEC-10).
    $clean = [regex]::Replace($clean, "[\u202A-\u202E\u2066-\u2069]", "")
    $clean = [regex]::Replace($clean, "\s+", " ").Trim()
    if ($clean.Length -gt $script:ExakitAboutMaxLen) {
        $clean = $clean.Substring(0, $script:ExakitAboutMaxLen)
        $cut = $clean.LastIndexOf(" ")
        if ($cut -gt 0) { $clean = $clean.Substring(0, $cut) }
    }
    return $clean
}

# Update-ExakitAboutCache <id> - refresh one add-on's cached About line.
# $true when a line was cached; $false for every other outcome (the caller falls
# back, it never fails a screen).
function Update-ExakitAboutCache {
    param([string]$Id)
    if ($script:ExakitAboutOffline) { return $false }
    if ($script:ExakitAboutUrl -notmatch '^https://') { return $false }
    $repo = Get-ExakitAddonRepo $Id
    if (-not $repo) { return $false }
    $cacheDir = Get-ExakitAboutCacheDir
    $cache = Join-Path $cacheDir "$Id.txt"
    $attempt = Join-Path $cacheDir ".attempt-$Id"
    # Another repository's lines (or ones from before line 5): asked again now (audit DAY-05).
    if ((Test-Path $cache) -and @(Get-ExakitAboutCacheLines $Id).Count -eq 0) {
        Remove-Item -Force $cache, $attempt -ErrorAction SilentlyContinue
    }
    if (Test-ExakitAboutCacheFresh $cache) { return $false }
    # The marker is what keeps a rate-limited or offline machine from asking
    # again on every run: it is written BEFORE the request, so the question
    # counts as asked whatever the answer turns out to be.
    if (Test-ExakitAboutCacheFresh $attempt) { return $false }
    New-Item -ItemType Directory -Force -Path $cacheDir -ErrorAction SilentlyContinue | Out-Null
    New-Item -ItemType File -Force -Path $attempt -ErrorAction SilentlyContinue | Out-Null
    try {
        $doc = Invoke-RestMethod -Uri "$($script:ExakitAboutUrl)/$repo" -UseBasicParsing -TimeoutSec 5
    } catch {
        # No answer (offline, timed out, refused): the caller stops asking for this run. An HTTP error
        # (a deleted repository's 404, a rate limit's 403) is GitHub answering; the next may still be asked.
        if (-not $_.Exception.Response) { $script:ExakitAboutUnreachable = $true }
        return $false
    }
    if (-not $doc) { return $false }
    $text = Convert-ExakitAboutText ([string]$doc.description)
    if (-not $text) { return $false }
    # The repository as GitHub names it now: a renamed or transferred one answers
    # under its new owner/name. Anything that is not plain owner/name, with the
    # matching link, is not kept.
    $full = [string]$doc.full_name; $url = [string]$doc.html_url
    if ($full -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\z' -or $full.Contains('..') -or $url -cne "https://github.com/$full") {
        $full = ""; $url = ""
    }
    if ($full -and $full -ne $repo) { Write-ExakitLog "INFO" "$repo is now $full on GitHub (refresh with tools/addon_github.py)" }
    $archived = if ($doc.archived -eq $true) { "true" } else { "false" }
    if ($archived -eq "true") { Write-ExakitLog "WARN" "$repo is archived on GitHub ($Id)" }
    $name = if ($full) { $full.Split('/')[1] } else { "" }
    $tmp = "$cache.tmp"
    try {
        # Line 1 the About, line 2 the repository's name, 3 its link, 4 archived, 5 the catalog's repository it was
        # asked of. Twin of _exakit_about_fetch.
        Set-Content -Path $tmp -Value @($text, $name, $url, $archived, $repo) -Encoding UTF8 -ErrorAction Stop
        Move-Item -Force -Path $tmp -Destination $cache -ErrorAction Stop
    } catch {
        Remove-Item -Force $tmp -ErrorAction SilentlyContinue
        return $false
    }
    return $true
}

# Get-ExakitMarketplaceAddonDescription <id> - the one-liner a screen shows: the
# add-on repository's GitHub About. Always answers something; the chain degrades
# instead of blanking a column:
#   1. the cached About, any age               - what the last lookup saw
#   2. the catalog's copy of the About         - on disk, so this is the answer
#                                                before any lookup, offline and
#                                                when rate-limited
#   3. a pointer at the help screen            - only if even that is missing
# It never fetches: Update-ExakitMarketplaceAboutCache does, on demand (install
# and update). A repository GitHub reports as archived says so after its About.
# Twin of exakit_marketplace_addon_description.
function Get-ExakitMarketplaceAddonDescription {
    param([string]$Id)
    # Offered for a persona: the persona's own line for this add-on wins
    # (EXAKIT_MARKETPLACE_REASONS, addon|reason lines; NEW-10). Twin of
    # exakit_marketplace_addon_description.
    if ($env:EXAKIT_MARKETPLACE_REASONS) {
        foreach ($line in ("" + $env:EXAKIT_MARKETPLACE_REASONS) -split "`r?`n") {
            $parts = $line -split '\|', 2
            if ($parts.Count -eq 2 -and $parts[0] -eq $Id -and $parts[1]) { return $parts[1] }
        }
    }
    # An add-on the kit builds itself: the kit's own line (DOC-13). Twin of exakit_marketplace_addon_description.
    $kit = $null
    try { $kit = Get-ExakitMarketplaceAddon $Id } catch { $kit = $null }
    if ($kit -and $kit.KitAbout) { return [string]$kit.KitAbout }
    $lines = @(Get-ExakitAboutCacheLines $Id)
    if ($lines.Count -ge 1 -and $lines[0]) {
        if ($lines.Count -ge 4 -and $lines[3] -eq "true") { return "$($lines[0]) (archived on GitHub)" }
        return $lines[0]
    }
    $addon = $null
    try { $addon = Get-ExakitMarketplaceAddon $Id } catch { $addon = $null }
    if ($addon -and $addon.GitHubAbout) {
        $text = Convert-ExakitAboutText ([string]$addon.GitHubAbout)
        if ($text) { return $text }
    }
    return "Details: exakit help $Id"
}

# Get-ExakitAboutCacheLines <id> - the cached lines, trimmed; none when there is no cache, or it is not this add-on's.
function Get-ExakitAboutCacheLines {
    param([string]$Id)
    $cache = Join-Path (Get-ExakitAboutCacheDir) "$Id.txt"
    if (-not (Test-Path $cache)) { return @() }
    try { $lines = @(Get-Content -Path $cache -Encoding UTF8 -TotalCount 5 | ForEach-Object { ("" + $_).Trim() }) } catch { return @() }
    # Keyed by add-on id: lines fetched from another repository than the catalog's now - a kit update repointed the
    # add-on - or from before line 5 was written are not this add-on's (audit DAY-05). Twin of _exakit_about_cache_matches.
    $repo = Get-ExakitAddonRepo $Id
    if (-not $repo -or $lines.Count -lt 5 -or $lines[4] -cne $repo) { return @() }
    # The About is cleaned again on the way out: the cache is a file anyone could have written, not only the
    # fetch that sanitised it (audit SEC-18). The name and link are held to their shapes where they are read.
    if ($lines.Count -ge 1) { $lines[0] = Convert-ExakitAboutText $lines[0] }
    return $lines
}

# Get-ExakitMarketplaceAddonAboutOffline <id> - the About with no lookup: the cached
# line, else the catalog's copy, else "" (the JSON's null). Twin of
# _exakit_marketplace_addon_about_offline.
function Get-ExakitMarketplaceAddonAboutOffline {
    param([string]$Id)
    $kit = $null
    try { $kit = Get-ExakitMarketplaceAddon $Id } catch { $kit = $null }
    if ($kit -and $kit.KitAbout) { return [string]$kit.KitAbout }
    $lines = @(Get-ExakitAboutCacheLines $Id)
    if ($lines.Count -ge 1 -and $lines[0]) { return $lines[0] }
    $addon = $null
    try { $addon = Get-ExakitMarketplaceAddon $Id } catch { $addon = $null }
    if ($addon -and $addon.GitHubAbout) { return (Convert-ExakitAboutText ([string]$addon.GitHubAbout)) }
    return ""
}

# Get-ExakitMarketplaceAddonName <id> - the add-on repository's name on GitHub:
# the one the last fetch saw (a renamed repository shows its new name), else the
# catalog's copy, else the id. Never fetches. Twin of exakit_marketplace_addon_name.
function Get-ExakitMarketplaceAddonName {
    param([string]$Id)
    $lines = @(Get-ExakitAboutCacheLines $Id)
    if ($lines.Count -ge 2 -and $lines[1] -match '^[A-Za-z0-9._-]+\z') { return $lines[1] }
    $addon = $null
    try { $addon = Get-ExakitMarketplaceAddon $Id } catch { $addon = $null }
    if ($addon -and ([string]$addon.GitHubName) -match '^[A-Za-z0-9._-]+\z') { return [string]$addon.GitHubName }
    return $Id
}

# Get-ExakitMarketplaceAddonLabel <id> - what a table row says: the repository's
# name, with the id typed in commands beside it when the two differ.
function Get-ExakitMarketplaceAddonLabel {
    param([string]$Id)
    $name = Get-ExakitMarketplaceAddonName $Id
    if ($name -ceq $Id) { return $Id }
    return "$name ($Id)"
}

# Get-ExakitMarketplaceAddonUrl <id> - the add-on repository's link on GitHub:
# the last fetch's (it follows a rename), else the catalog's. Twin of
# exakit_marketplace_addon_url.
function Get-ExakitMarketplaceAddonUrl {
    param([string]$Id)
    $pattern = '^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
    $lines = @(Get-ExakitAboutCacheLines $Id)
    if ($lines.Count -ge 3 -and $lines[2] -match $pattern -and -not $lines[2].Contains('..')) { return $lines[2] }
    $addon = $null
    try { $addon = Get-ExakitMarketplaceAddon $Id } catch { $addon = $null }
    if ($addon -and ([string]$addon.GitHubUrl) -match $pattern) { return [string]$addon.GitHubUrl }
    return ""
}

# Format-ExakitAboutWrap <text> [width] [pad] - the text in full, folded onto as
# many lines as it needs. Continuation lines carry their own indent, because the
# whole cell is printed through one Write-Host with the table's own prefix.
#
# This is the table's renderer: an About is written for a repository page, not
# for a 44-column cell, and truncating it threw away the half that explained
# what the tool was for. Word-wrapped, never mid-word: a word longer than the
# width gets a line of its own and is allowed to overhang.
# Twin of exakit_about_wrap in common.sh.
function Format-ExakitAboutWrap {
    param([string]$Text, [int]$Width = 0, [string]$Pad = "")
    if ($Width -le 0) { $Width = $script:ExakitAboutWidth }
    if ($Width -lt 8) { return $Text }
    if (-not $Text) { return "" }
    $lines = New-Object System.Collections.Generic.List[string]
    $line = ""
    foreach ($word in ($Text -split '\s+')) {
        if (-not $word) { continue }
        if (-not $line) { $line = $word }
        elseif (($line.Length + 1 + $word.Length) -le $Width) { $line = "$line $word" }
        else { [void]$lines.Add($line); $line = $word }
    }
    if ($line) { [void]$lines.Add($line) }
    if ($lines.Count -eq 0) { return "" }
    $out = $lines[0]
    for ($i = 1; $i -lt $lines.Count; $i++) { $out = "$out`n$Pad$($lines[$i])" }
    return $out
}

# Update-ExakitMarketplaceAboutCache [-All] - the ONE place an add-on's GitHub
# name, link and About are looked up, and only on demand: the install's closing
# offer (the add-ons it can offer) and exakit update (-All: installed ones too).
# The cache's TTL and attempt marker still keep a re-run from asking again.
# Every other screen reads what this cached. Twin of _exakit_marketplace_warm_about.
function Update-ExakitMarketplaceAboutCache {
    param([switch]$All)
    $script:ExakitAboutUnreachable = $false
    foreach ($addon in (Get-ExakitMarketplaceAddons)) {
        # GitHub out of reach for this run: the rest are not asked (each would wait out its own timeout), and
        # every screen goes on with the cached or the catalog's copy.
        if ($script:ExakitAboutUnreachable) { break }
        if (-not $All) {
            if (-not (Test-ExakitAddonOfferable $addon.Id)) { continue }
            if (Test-ExakitMarketplaceAddonPresent $addon.Id) { continue }
            if (-not (Get-Command $addon.InstallFn -ErrorAction SilentlyContinue)) { continue }
        }
        Update-ExakitAboutCache $addon.Id | Out-Null
    }
}

# The registry row for one id, or $null - the gate every generic registry arm
# runs first, so an unknown name still reads as "unknown component" everywhere.
function Get-ExakitMarketplaceAddon {
    param([string]$Id)
    if (-not $Id) { return $null }
    return (Get-ExakitMarketplaceAddons | Where-Object { $_.Id -eq $Id } | Select-Object -First 1)
}

# KIT-MANAGED install only: the component answers for itself
# (Get-ExakitComponentCurrent probes the actual install and returns nothing
# for a provably absent one). This is what gates the update flow - the kit
# only ever updates what it manages. Get-ExakitComponentCurrent is the
# canonical probe and is in scope for the installer too, so both callers now
# get the same answer; the module probe below remains the fallback for an
# add-on the version reader cannot speak for.
function Test-ExakitMarketplaceAddonInstalled {
    param([Parameter(Mandatory)][string]$Id)
    $current = Get-ExakitComponentCurrent $Id
    if ($current) { return $true }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and (Get-Command $addon.VersionFn -ErrorAction SilentlyContinue)) {
        return [bool](& $addon.VersionFn)
    }
    return $false
}

# Installed, at the advertised version, and still in need of an update: the
# module's needs_update says so (JSON Tables with a launcher an earlier kit
# wrote). Such an add-on is installed everywhere it is listed, and
# `exakit update` updates it even though the version matches. A module without
# the hook never needs one. Twin of _exakit_addon_needs_update in common.sh.
function Test-ExakitAddonNeedsUpdate {
    param([string]$Id)
    $addon = Get-ExakitMarketplaceAddon $Id
    if (-not $addon -or -not (Get-Command $addon.NeedsUpdateFn -ErrorAction SilentlyContinue)) { return $false }
    return [bool](& $addon.NeedsUpdateFn)
}

# Is the tool already on this machine OUTSIDE the kit? A same-named command on
# PATH that is not the kit's own launcher counts. The kit never offers,
# updates or uninstalls such an install - it only stops advertising a tool
# the user already has.
function Test-ExakitAddonSystemPresent {
    param([Parameter(Mandatory)][string]$Id)
    # The module's own detector first, when the registry declares one: the
    # generic probe below keys on the add-on ID as a command name, which is
    # the wrong name often enough (json-tables installs exasol-json-tables,
    # the scheduler's engine is exasol_scheduler, the VS Code extension is not
    # a command at all) that Windows never saw a manual install and offered
    # the user a tool they already had - or worse, adopted and later deleted
    # one the kit never installed. Twin of _exakit_addon_system_present.
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and $addon.PSObject.Properties["SystemPresentFn"] -and $addon.SystemPresentFn) {
        if (Get-Command $addon.SystemPresentFn -ErrorAction SilentlyContinue) {
            return [bool](& $addon.SystemPresentFn)
        }
    }
    $found = Get-Command $Id -ErrorAction SilentlyContinue
    if (-not $found -or -not $found.Source) { return $false }
    # The kit's own launcher on PATH is a kit install, not a system one.
    $dir = Split-Path -Parent $found.Source
    try {
        if ((Resolve-Path $dir -ErrorAction Stop).Path -eq (Resolve-Path $script:BinDir -ErrorAction Stop).Path) { return $false }
    } catch { }
    return $true
}

# Installed by the kit OR already on the system. "Present" is what the offer,
# the menu and the discovery lines key on: a tool the user has, from anywhere,
# is never advertised.
function Test-ExakitMarketplaceAddonPresent {
    param([Parameter(Mandatory)][string]$Id)
    if (Test-ExakitMarketplaceAddonInstalled $Id) { return $true }
    return (Test-ExakitAddonSystemPresent $Id)
}

# Does this add-on make sense on THIS machine at all? An add-on that extends
# something the user does not have (the VS Code extension without VS Code) is
# not "available then failing" - it is simply not on offer. A registry entry
# with no ApplicableFn is applicable. Twin of _exakit_addon_applicable.
function Test-ExakitAddonApplicable {
    param([Parameter(Mandatory)][string]$Id)
    $addon = Get-ExakitMarketplaceAddon $Id
    if (-not $addon) { return $true }
    if (-not $addon.PSObject.Properties["ApplicableFn"]) { return $true }
    if (-not (Get-Command $addon.ApplicableFn -ErrorAction SilentlyContinue)) { return $true }
    # The probe belongs to the add-on module and can throw: it shells out to a
    # code CLI, inspects a platform, reads a path. A read-only screen asking
    # "could this be installed here?" must not die because one module's probe
    # blew up - `exakit version` listed only installed add-ons before, so no
    # caller ever exercised this path for an add-on that was absent. Treat an
    # exploding probe as "cannot tell, so do not offer it".
    try { return [bool](& $addon.ApplicableFn) } catch { return $false }
}

function Get-ExakitAddonApplicableReason {
    param([Parameter(Mandatory)][string]$Id)
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and $addon.PSObject.Properties["ReasonFn"] -and
        (Get-Command $addon.ReasonFn -ErrorAction SilentlyContinue)) { return (& $addon.ReasonFn) }
    return ""
}

# Should this add-on appear at all? Only an add-on that is BOTH absent and
# inapplicable is hidden. Anything actually on the machine stays visible: a kit
# install so it can still be updated or removed (even if the host app
# disappeared afterwards), and a system install so the screen can say it is
# already covered. Twin of _exakit_addon_offerable.
function Test-ExakitAddonOfferable {
    param([Parameter(Mandatory)][string]$Id)
    if (Test-ExakitMarketplaceAddonPresent $Id) { return $true }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and -not $addon.Visible) { return $false }
    return (Test-ExakitAddonApplicable $Id)
}

function Get-ExakitMarketplaceInstalledAddons {
    $installed = @()
    foreach ($addon in Get-ExakitMarketplaceAddons) {
        if (Test-ExakitMarketplaceAddonInstalled $addon.Id) { $installed += $addon.Id }
    }
    return $installed
}

# The kit's receipt says an install began and never finished (ownership=kit,
# state=installing: Semantic Views and the VS Code extension write it before
# their installer runs, audit MKT-06). Not installed, yet what that install
# made may be there; uninstall removes it with the add-on's own removal.
# Twin of _exakit_addon_install_interrupted in setup/lib/common.sh.
function Test-ExakitAddonInstallInterrupted {
    param([Parameter(Mandatory)][string]$Id)
    if (-not (Get-ExakitMarketplaceAddon $Id)) { return $false }
    $key = Get-ExakitOwnershipKey $Id
    return ((Get-ExakitManifestValue "$key.state") -eq 'installing' -and
            (Get-ExakitManifestValue "$key.ownership") -eq 'kit')
}

# What an uninstall removes: the installed add-ons, plus any whose install was
# interrupted. Twin of exakit_marketplace_removable_addons.
function Get-ExakitMarketplaceRemovableAddons {
    $removable = @(Get-ExakitMarketplaceInstalledAddons)
    foreach ($addon in Get-ExakitMarketplaceAddons) {
        if ($removable -notcontains $addon.Id -and (Test-ExakitAddonInstallInterrupted $addon.Id)) { $removable += $addon.Id }
    }
    return $removable
}

# True while at least one add-on is not on this machine yet (neither
# kit-managed nor a system install). Drives the discovery one-liners and the
# closing offer.
function Test-ExakitMarketplaceHasPending {
    foreach ($addon in Get-ExakitMarketplaceAddons) {
        if (-not (Test-ExakitAddonOfferable $addon.Id)) { continue }
        if (-not (Test-ExakitMarketplaceAddonPresent $addon.Id)) { return $true }
    }
    return $false
}

# Textual handles interactive selection, drawing this same table in the
# console's colours; the table remains the fallback.
# EXAKIT_MARKETPLACE_ADDONS answers unattended runs by ID, all, or none.
function Resolve-ExakitMarketplaceAnswer {
    param([Parameter(Mandatory)][string]$Value)
    $root = Get-ExakitMarketplaceRoot
    $metadata = Join-Path (Join-Path $root 'marketplace') 'metadata.py'
    $python = if (Get-Command Get-ExakitPersonaPython -ErrorAction SilentlyContinue) { Get-ExakitPersonaPython } else { '' }
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        if ($python) { $output = @(& $python $metadata $root answer $Value 2>&1) }
        else {
            $uv = Install-ExakitUv
            $output = @(& $uv run --python $script:ManagedPythonVersion --no-project python $metadata $root answer $Value 2>&1)
        }
        # Bad input, not a failed install: exit 2 and no .last-failure note, as the shell twin's reject().
        if ($LASTEXITCODE -ne 0) { Deny-ExakitInput (($output | ForEach-Object { "$_" }) -join ' ') }
        return "$($output[-1])"
    } finally { $ErrorActionPreference = $previousErrorActionPreference }
}

# Test-ExakitTextualInline - the Textual menus can draw here inline, under the question like every other
# line of the run. Textual has no inline driver for Windows and would take the whole screen, so there the
# kit's own menus draw the persona and add-on questions: the same flow, in the console's colours.
function Test-ExakitTextualInline {
    $onWindows = $true
    if (Get-Variable -Name IsWindows -ErrorAction SilentlyContinue) { $onWindows = [bool]$IsWindows }
    return (-not $onWindows)
}

function Show-ExakitMarketplaceMenu {
    if (-not $env:EXAKIT_MARKETPLACE_ADDONS -and $env:EXAKIT_MARKETPLACE_NO_TEXTUAL -ne '1' -and
        $env:UI_TABLE_AUTO -ne '1' -and (Test-ExakitInteractive) -and (Test-ExakitStdoutIsTerminal) -and
        $env:EXAKIT_NO_FANCY -ne '1' -and (Test-ExakitTextualInline)) {
        $root = Get-ExakitMarketplaceRoot
        $launcher = Join-Path (Join-Path $root 'marketplace') 'launch.py'
        $statesPath = Join-Path ([System.IO.Path]::GetTempPath()) ("exakit-market-state-" + [guid]::NewGuid().ToString('N') + '.json')
        $resultPath = Join-Path ([System.IO.Path]::GetTempPath()) ("exakit-market-ui-" + [guid]::NewGuid().ToString('N') + '.json')
        $aboutPath = "$statesPath.about"
        $previousVersionsDoc = $env:EXAKIT_MARKETPLACE_VERSIONS_DOC
        try {
            # The add-ons' states, their descriptions and Textual itself (a download on a
            # fresh machine) are got ready under the spinner; the table then opens at once.
            Start-ExakitSpinner "Opening the add-ons"
            $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = Get-ExakitMarketplaceVersionsDoc
            $snapshot = Show-ExakitMarketplaceList -Json
            [System.IO.File]::WriteAllText($statesPath, ("" + $snapshot), (New-Object System.Text.UTF8Encoding($false)))
            # The Description column is the table's own: each add-on's About.
            # Each row's name and Description, the add-on repository's on GitHub: id|label|About. The About
            # first, as its lookup fills the cache the name is read from.
            $about = @(foreach ($addon in Get-ExakitMarketplaceAddons) {
                $said = Get-ExakitMarketplaceAddonDescription $addon.Id
                "$($addon.Id)|$(Get-ExakitMarketplaceAddonLabel $addon.Id)|$said"
            })
            [System.IO.File]::WriteAllText($aboutPath, (($about -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
            $python = Get-ExakitPersonaPython
            if ($python) { & $python $launcher $root warm | Out-Null }
            else { & (Install-ExakitUv) run --no-project --python $script:ManagedPythonVersion python $launcher $root warm | Out-Null }
            Stop-ExakitSpinner
            # The table below is drawn by Python, not Invoke-ExakitTableMenu, so
            # nothing else stops a spinner a caller started around this one (the
            # install's add-on offer does): its frame stayed frozen on its own
            # line above the table. The line is the table's now: stopped and
            # cleared, nesting zeroed.
            if ($null -ne $script:UiSpinFlag) { try { Stop-ExakitSpinnerAll } catch { } }
            # Only keys pressed once the table is up answer it (Clear-ExakitKeyBuffer).
            Clear-ExakitKeyBuffer
            if ($python) {
                & $python $launcher $root marketplace --states $statesPath --about $aboutPath --out $resultPath `
                    --defaults ("" + $env:EXAKIT_MARKETPLACE_PRESELECT) --only ("" + $env:EXAKIT_MARKETPLACE_ONLY) --apply
            } else {
                $uv = Install-ExakitUv
                & $uv run --no-project --python $script:ManagedPythonVersion python $launcher $root marketplace `
                    --states $statesPath --about $aboutPath --out $resultPath --defaults ("" + $env:EXAKIT_MARKETPLACE_PRESELECT) `
                    --only ("" + $env:EXAKIT_MARKETPLACE_ONLY) --apply
            }
            $uiCode = $LASTEXITCODE
            if ($uiCode -eq 0) { return }
            if ($uiCode -eq 10) { Info 'Marketplace closed - nothing was installed.'; return }
            if ($uiCode -ne 11) { Fail "Marketplace installation did not finish (exit $uiCode)." }
            Warn2 'The Textual marketplace did not start; using the kit table menu.'
        } catch {
            Warn2 'The Textual marketplace did not start; using the kit table menu.'
        } finally {
            Stop-ExakitSpinner       # a no-op once stopped; ends it on a failure before the table
            if ($null -eq $previousVersionsDoc) { Remove-Item Env:EXAKIT_MARKETPLACE_VERSIONS_DOC -ErrorAction SilentlyContinue }
            else { $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = $previousVersionsDoc }
            Remove-Item -LiteralPath $statesPath, $aboutPath, $resultPath -ErrorAction SilentlyContinue
        }
    }
    # A previous marketplace in this same process is finished with, and a stale
    # table here is one the scripted path would animate over nothing.
    Reset-ExakitAddonTable
    # The probes below each start Python: on a kit with every add-on in they held
    # the console blank for seconds before the first line. A bare interactive run
    # says what it is doing from the first moment (stopped below, before anything
    # is printed). Twin of _mm_cli_spin in exakit_marketplace_menu.
    if (-not $env:EXAKIT_MARKETPLACE_ADDONS -and -not $script:ExakitMarketplaceSpinning -and $env:UI_TABLE_AUTO -ne '1' -and
        $null -eq $script:UiSpinFlag -and (Test-ExakitInteractive)) {
        Start-ExakitSpinner "Reading the add-ons"
        $script:ExakitMarketplaceSpinning = $true
    }
    $rows = @()      # each: @{ Id = <id or $null when not selectable>; Label = <menu child>; Table = <state row> }
    foreach ($addon in Get-ExakitMarketplaceAddons) {
        # Not applicable here and not installed: not an option on this machine,
        # so it is not shown at all - no row, no table line.
        if (-not (Test-ExakitAddonOfferable $addon.Id)) { continue }
        if ($env:EXAKIT_MARKETPLACE_ONLY -and -not (@($env:EXAKIT_MARKETPLACE_ONLY -split ',') -contains $addon.Id)) { continue }
        # Every add-on gets BOTH a table row and a menu row. The menu row for a
        # state that cannot be installed is a disabled row ("!" prefix): shown,
        # dimmed, unselectable, saying why. That is what lets the table drop its
        # Status and Action columns without hiding anything - a first-time user
        # reads three columns of catalogue, and anyone re-running the command
        # still sees why a row is not on offer, in the menu where they are
        # looking. The Description column carries the state for a row that is
        # not simply available, because the all-covered path returns before the
        # menu is ever drawn and the table is then the only output.
        if (Test-ExakitMarketplaceAddonInstalled $addon.Id) {
            $ver = Get-ExakitComponentCurrent $addon.Id
            if (-not $ver -and (Get-Command $addon.VersionFn -ErrorAction SilentlyContinue)) { $ver = & $addon.VersionFn }
            if (-not $ver) { $ver = "?" }
            # "Installed" and the version travel SEPARATELY: the version goes in
            # the Version column beside every other add-on's, the word in
            # Description. Twin of the _mm_covered rows in exakit_marketplace_menu.
            $rows += @{ Id = $null; Label = $addon.Id; Why = "Installed"
                Version = (Get-ExakitVersionPlain ("" + $ver)) }
        } elseif (Test-ExakitAddonSystemPresent $addon.Id) {
            # The user already has the tool from somewhere else - covered, and
            # the kit does not manage it.
            $rows += @{ Id = $null; Label = $addon.Id; Why = "managed outside the kit"; Version = "" }
        } elseif (-not (Get-Command $addon.InstallFn -ErrorAction SilentlyContinue)) {
            $rows += @{ Id = $null; Label = $addon.Id; Why = "not in this kit copy"; Version = "" }
        } else {
            # Get-ExakitComponentAvailable lives in the CLI (setup\exakit.ps1)
            # and NOWHERE else. The closing offer during a fresh install runs
            # from setup-windows.ps1, which never loads the CLI, so this
            # used to fall straight through to "unknown" for every row - the
            # version column was blank exactly where a first-time user reads it.
            # Get-ExakitAddonAdvertisedVersion answers in both contexts.
            $fallback = $addon.DefaultVersion
            $advertised = Get-ExakitAddonAdvertisedVersion -Id $addon.Id -Fallback $fallback
            if (-not $advertised) { $advertised = "unknown" }
            # Only an installable row shows a description, and only a run that
            # will actually DRAW one resolves it: a scripted answer
            # (EXAKIT_MARKETPLACE_ADDONS) installs without a table, so an agent
            # or a CI job never pays for the lookup.
            # The description is no longer folded onto continuation lines: it
            # goes in a COLUMN now, which truncates, and a folded cell would make
            # the row two lines tall - the frame-height invariant the redraw
            # depends on. Still resolved only on the path that draws it, so a
            # scripted answer (EXAKIT_MARKETPLACE_ADDONS) never pays for it.
            $cell = ""
            # The add-on's own CHILD ROWS (an optional ChildrenFn), each
            # saying what will become of it, ticked in the same table rather than asked about later. Local probes only, and
            # like the description only on the path that draws them. Twin of the
            # <id>_table_children hook in exakit_marketplace_menu.
            $kids = @()
            if (-not $env:EXAKIT_MARKETPLACE_ADDONS) {
                $cell = "" + (Get-ExakitMarketplaceAddonDescription $addon.Id)
                if ($addon.PSObject.Properties["ChildrenFn"] -and (Get-Command $addon.ChildrenFn -ErrorAction SilentlyContinue)) {
                    $kids = @(& $addon.ChildrenFn)
                }
            }
            $rows += @{ Id = $addon.Id; Label = $addon.Id
                Version = (Get-ExakitVersionPlain $advertised); Description = $cell; Children = $kids }
        }
    }

    # The env answer wins over any menu, so agents and CI never need a TTY.
    if ($env:EXAKIT_MARKETPLACE_ADDONS) {
        $answer = Resolve-ExakitMarketplaceAnswer -Value $env:EXAKIT_MARKETPLACE_ADDONS
        if ($answer -eq "none") { Info "EXAKIT_MARKETPLACE_ADDONS=none - installing nothing."; return }
        $picked = @()
        $skipped = $false
        if ($answer -eq "all") {
            foreach ($row in $rows) { if ($row.Id) { $picked += $row.Id } }
        } else {
            $known = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
            foreach ($token in ($answer -split ",")) {
                if (-not $token) { continue }
                if ($rows | Where-Object { $_.Id -eq $token }) { $picked += $token }
                elseif ($known -contains $token -and -not (Get-ExakitMarketplaceAddon $token).Visible) {
                    Warn2 "Skipping $token - it is disabled in marketplace/catalog.json"
                    $skipped = $true
                }
                elseif ($known -contains $token -and -not (Test-ExakitAddonApplicable $token)) {
                    # A real add-on that does not run here. One such id (a
                    # persona's list is written for every platform) used to end
                    # the answer before anything installed; it is skipped with
                    # the reason, and the rest go ahead. Twin of
                    # exakit_marketplace_menu.
                    $why = Get-ExakitAddonApplicableReason $token
                    $msg = "Skipping $token - it is not available on this machine"
                    if ($why) { $msg = "${msg}: $why" }
                    Warn2 $msg
                    $skipped = $true
                }
                elseif ($rows | Where-Object { $_.Label -eq $token -and $_.Why -eq "not in this kit copy" }) {
                    Warn2 "Skipping $token - its module is not part of this kit copy; update the kit first: exakit update"
                    $skipped = $true
                }
                elseif ($known -contains $token) { Info "$token is already present - a kit-managed one updates with: exakit update" }
                else { Fail "Unknown marketplace add-on in EXAKIT_MARKETPLACE_ADDONS: '$token' (known: $($known -join ' '))" }
            }
        }
        if ($picked.Count -eq 0 -and $skipped) {
            # The warnings above already said why each one was left out.
            Info "Nothing to install on this machine."
            return
        }
        if ($picked.Count -eq 0) {
            # Say WHY this is a refusal and not a failure. A reader who arrives
            # here straight after an add-on failed to install reads "nothing to
            # install" as a contradiction of what they just saw; the repair
            # command is what turns it back into an answer.
            Info "Nothing to install - every requested add-on is already present."
            Info "If one of them is present but not working, repair it with: exakit update <id>"
            return
        }
        Invoke-ExakitMarketplaceApply -Ids $picked
        return
    }

    # The fallback table shows selectable and covered add-ons together.
    $selectable = @($rows | Where-Object { $_.Id })
    $covered = @($rows | Where-Object { -not $_.Id })
    # THE INSTALL'S TABLE: the offer's one table, whether or not the two still
    # have to install - flat, no hint, the two on top. Twin of _mm_install_table
    # in exakit_marketplace_menu.
    $installTable = [bool](($env:EXAKIT_MARKETPLACE_INSTALL_TABLE -eq "1" -or $env:EXAKIT_MARKETPLACE_AUTO_FIRST) -and $env:UI_TABLE_AUTO -ne "1")
    # The spinner stops before anything is printed, whichever way the menu goes.
    if ($script:ExakitMarketplaceSpinning) { Stop-ExakitSpinnerAll; $script:ExakitMarketplaceSpinning = $false }
    Write-Host ""

    if ($selectable.Count -eq 0) {
        Info "Everything available is already covered."
        # Show each covered add-on and its state, in columns as wide as the
        # longest name and state: a fixed 14 let "exasol-scheduler" push its row
        # out of line. Twin of the covered list in exakit_marketplace_menu.
        $nameW = 0; $whyW = 0
        foreach ($c in $covered) {
            if (("" + $c.Label).Length -gt $nameW) { $nameW = ("" + $c.Label).Length }
            if (("" + $c.Why).Length -gt $whyW) { $whyW = ("" + $c.Why).Length }
        }
        foreach ($c in $covered) {
            Info (("" + $c.Label).PadRight($nameW) + "  " + ("" + $c.Why).PadRight($whyW) + "  " + ("" + $c.Version)).TrimEnd()
        }
        return
    }

    # A headless run needs an explicit selection; persona add sets UI_TABLE_AUTO.
    if (-not (Test-ExakitInteractive) -and $env:UI_TABLE_AUTO -ne "1") {
        Info "No terminal to ask on - nothing was installed."
        Info "See what is available (read-only): exakit marketplace --list   (--json for scripts)"
        Info "Install explicitly: exakit marketplace <id>   or set EXAKIT_MARKETPLACE_ADDONS=<ids>|all"
        return
    }

    # The selection - the same live table the data-load menu draws: a group row
    # with the add-ons hanging off connectors (UiTee/UiCorner from the ui palette;
    # ASCII in plain mode), the available add-ons pre-selected so Enter alone
    # installs what is on offer, and Skip as the exclusive opt-out. A
    # non-interactive run keeps the pre-selected defaults, exactly like the
    # data-load menu (EXAKIT_MARKETPLACE_ADDONS=none is the scripted opt-out).
    # Mirrors exakit_marketplace_menu in common.sh.
    #
    # The rows the reader ticks here are the rows Invoke-ExakitMarketplaceApply
    # then fills in, so the choice and the progress are one screen.
    #
    # The installable add-ons first, which keeps the group's child range
    # contiguous; then the ones that cannot be installed (already installed,
    # managed outside the kit, not in this kit copy) as dim, unpickable rows
    # saying why, the way the MCP client list shows "Cursor - not installed".
    # Twin of _exakit_addon_table_build in common.sh.
    # The install's table: the add-ons that install on their own on top, then the
    # rest in the registry's order. Twin of the reorder in exakit_marketplace_menu.
    if ($env:EXAKIT_MARKETPLACE_AUTO_FIRST -and $env:UI_TABLE_AUTO -ne "1") {
        $firstIds = @(("" + $env:EXAKIT_MARKETPLACE_AUTO_FIRST) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $byName = { (Get-ExakitMarketplaceAddonName $_.Id).ToLower() }
        $selectable = @(@($selectable | Where-Object { $firstIds -contains $_.Id } | Sort-Object $byName) + @($selectable | Where-Object { $firstIds -notcontains $_.Id } | Sort-Object $byName))
    }
    $addonIds = New-Object 'System.Collections.Generic.List[string]'
    # Above the table, not under it: the Description column is a repository's
    # About line, which is a table cell and not a reference. The reference is
    # the help document, and nothing on this screen named it. Twin of the same
    # line in exakit_marketplace_menu.
    if ($env:UI_TABLE_AUTO -ne "1" -and -not $installTable) { Info "Details on any add-on: exakit help <id>" }
    # The two that install on their own and are in already: on top, drawn as
    # settled rows ("installed"), not at the bottom as covered ones.
    # The install's table names each add-on by its repository alone, no "(id)"
    # beside it. Twin of the install-table labels in exakit_marketplace_menu.
    $rowName = { param($id) if ($installTable) { Get-ExakitMarketplaceAddonName $id } else { Get-ExakitMarketplaceAddonLabel $id } }
    $coveredTop = @()
    if ($installTable) {
        $coveredTop = @($covered | Where-Object { $script:ExakitAutoAddons -contains ("" + $_.Label) })
        $covered = @($covered | Where-Object { $script:ExakitAutoAddons -notcontains ("" + $_.Label) })
    }
    $script:ExakitAddonTable = New-ExakitTable -Title "Marketplace add-ons" -Col1 "Add-on" `
        -Col2 "Version" -Col3 "Description"
    $script:ExakitAddonTable.Activity = ""
    # The install's table (EXAKIT_MARKETPLACE_AUTO_FIRST): no "Select All" row and
    # no tree - two rows install on their own and the rest are single picks.
    # Twin of EXAKIT_ADDON_TABLE_NO_GROUP in _exakit_addon_table_build. Nobody
    # to ask (UI_TABLE_AUTO: the install's two, with no console): the same flat
    # list - no Select All, Continue last.
    $flat = ($installTable -or $env:UI_TABLE_AUTO -eq "1")
    if (-not $flat) {
        [void](Add-ExakitTableRow -Kind "group" -Label "Select All" -Table $script:ExakitAddonTable)
        [void]$addonIds.Add("")
    }
    $topRows = @()
    foreach ($c in $coveredTop) {
        $at = Add-ExakitTableRow -Kind "plain" -Label (& $rowName $c.Label) `
            -Col2 ("" + $c.Version) -Col3 ("" + $c.Why) -Table $script:ExakitAddonTable
        $tr = $script:ExakitAddonTable.Rows[$at - 1]
        $tr.State = "done"
        $tr.Tick = $false
        # In before this run (Windows has no early run): "Installed" and its
        # version, not "Auto installed". Twin of the DISABLED_TOP rows in
        # _exakit_addon_table_build.
        $topVer = "" + $c.Version
        if ($topVer -eq "?") { $topVer = "" }
        $tr.Final = ("Installed " + $topVer).Trim()
        [void]$addonIds.Add("")
        $topRows += $at
    }
    $addonCount = $selectable.Count
    $coveredCount = $covered.Count
    # The defaults and the inner group specs the child rows add as they are
    # drawn: an add-on with child rows is their "claim" parent (a child ticks
    # it, unticking it unticks them, and it may stand with none ticked), and
    # Select All spans them too. Their ids are "<id>:<key>", which no add-on id
    # matches. Twin of _exakit_addon_table_build in common.sh.
    # Row 1 is Select All, ticked; without the group row (flat) it is an add-on,
    # ticked only when picked like any other.
    $defaults = @()
    if (-not $flat) { $defaults = @(1) }
    $innerGroups = @()
    $allTicked = $true
    # A persona's add-ons (EXAKIT_MARKETPLACE_PRESELECT) start ticked and every
    # other one is listed unticked; "all": every add-on ticked. No preselection
    # (a bare `exakit marketplace`): nothing ticked, Skip answers Enter. Twin of
    # _atb_every in _exakit_addon_table_build.
    $pre = @(("" + $env:EXAKIT_MARKETPLACE_PRESELECT).ToLower().Replace(" ", "") -split ',' | Where-Object { $_ })
    $every = ($pre -ccontains "all")
    $kidCount = 0
    for ($i = 0; $i -lt $addonCount; $i++) {
        # The corner belongs to the last row of the TREE: with disabled rows
        # after the installable ones, the last installable one is a tee.
        if ($flat) { $kind = "plain" }
        elseif ($i -eq ($addonCount - 1) -and $coveredCount -eq 0) { $kind = "corner" } else { $kind = "tee" }
        # One line, whatever the About says: the column truncates, and a folded
        # cell would make the row two lines tall - which is the frame-height
        # invariant the redraw depends on.
        $desc = ("" + $selectable[$i].Description) -replace "`r?`n", " "
        $parentRow = Add-ExakitTableRow -Kind $kind -Label (& $rowName $selectable[$i].Id) `
            -Col2 ("" + $selectable[$i].Version) -Col3 $desc -Table $script:ExakitAddonTable
        [void]$addonIds.Add($selectable[$i].Id)
        $pick = $every -or ($pre -ccontains ("" + $selectable[$i].Id).ToLower())
        if ($pick) { $defaults += $parentRow } else { $allTicked = $false }
        $kids = @($selectable[$i].Children | Where-Object { $_ })
        if ($kids.Count -eq 0) { continue }
        for ($k = 0; $k -lt $kids.Count; $k++) {
            if ($k -eq ($kids.Count - 1)) { $kk = "corner" } else { $kk = "tee" }
            $at = Add-ExakitTableRow -Kind "$kind-$kk" -Label ("" + $kids[$k].Label) `
                -Col2 ("" + $kids[$k].Version) -Col3 ("" + $kids[$k].Description) -Table $script:ExakitAddonTable
            [void]$addonIds.Add($selectable[$i].Id + ":" + $kids[$k].Key)
            if ($kids[$k].Ticked -and $pick) { $defaults += $at } else { $allTicked = $false }
        }
        $kidCount += $kids.Count
        # Innermost first: the add-on row settles before Select All re-reads it.
        $innerGroups += ("{0}:{1}:{2}:claim" -f $parentRow, ($parentRow + 1), ($parentRow + $kids.Count))
    }
    for ($i = 0; $i -lt $coveredCount; $i++) {
        if ($flat) { $kind = "plain" }
        elseif ($i -eq ($coveredCount - 1)) { $kind = "corner" } else { $kind = "tee" }
        # The state word goes to Description (the selection screen) AND to the
        # disabled note (the Status cell on the install screen), so the row says
        # the same thing on either.
        $at = Add-ExakitTableRow -Kind $kind -Label (& $rowName $covered[$i].Label) `
            -Col2 ("" + $covered[$i].Version) -Col3 ("" + $covered[$i].Why) -Table $script:ExakitAddonTable
        Disable-ExakitTableRow -Row $at -Note ("" + $covered[$i].Why) -Table $script:ExakitAddonTable
        [void]$addonIds.Add("")
    }
    # The install's table (flat): the two are in either way, so the last row goes on
    # rather than skips. Twin of the same row in _exakit_addon_table_build.
    if ($flat) { $lastLabel = "Continue" } else { $lastLabel = "Skip" }
    [void](Add-ExakitTableRow -Kind "plain" -Label $lastLabel -Table $script:ExakitAddonTable)
    [void]$addonIds.Add("")
    $rowSkip = $addonCount + $kidCount + $coveredCount + 2 + $topRows.Count
    if ($flat) { $rowSkip = $rowSkip - 1 }
    $script:ExakitAddonTableIds = $addonIds.ToArray()
    # Default: the group AND every available add-on pre-selected - the same
    # posture as the data-load menu, where Enter alone acts on what is on offer
    # and Skip is the explicit opt-out.
    #
    # "all" makes the parent a MASTER toggle, checked only while EVERY child is.
    # Under the default "any" it stayed checked with one child ticked, so the
    # summary row read "everything is selected" when it was not - on the row a
    # user glances at to confirm what is about to be installed. Its range takes
    # in the add-ons' own child rows, so Select All means every row - and a
    # child row its add-on starts unticked (a choice recorded earlier) leaves
    # Select All unticked too, which is what "all" means.
    # Without the group row, row 1 is an add-on: the group's own default goes.
    if (-not $allTicked -and -not $flat) { $defaults = @($defaults | Where-Object { $_ -ne 1 }) }
    # Nothing ticked (the persona's add-ons are all in already): Skip, so Enter answers.
    if ($defaults.Count -eq 0) { $defaults = @($rowSkip) }
    # THE INSTALL'S ADD-ONS TABLE (EXAKIT_MARKETPLACE_AUTO_FIRST): every add-on on
    # offer is listed; the ones named install at once, in this table - no checkbox
    # on their rows, the bar to the right - and then the same table asks about
    # the rest, Skip ticked so Enter goes on. Twin of the same stage in
    # exakit_marketplace_menu.
    $onScreen = 0
    $autoNotes = @()
    $autoDone = $false
    $behind = $false
    if ($env:EXAKIT_MARKETPLACE_AUTO_FIRST -and $env:UI_TABLE_AUTO -ne "1") {
        $autoIds = @(("" + $env:EXAKIT_MARKETPLACE_AUTO_FIRST) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $autoRows = @()
        for ($r = 0; $r -lt $addonIds.Count; $r++) { if ($autoIds -contains $addonIds[$r]) { $autoRows += ($r + 1) } }
        if ($autoRows.Count -gt 0) {
            $script:ExakitAddonTable.Col3 = ""
            # Never a choice, on these and on the ones in already above them: the
            # cursor steps over them and no key unticks them. The ones this run
            # installs are drawn CHECKED and dimmed (UiTableLocked) from the
            # start - they are being installed - and stay so; one in before this
            # run has no checkbox. Twin of the shell's.
            $script:UiTableNoBox = @($autoRows) + @($topRows)
            $script:UiTableLocked = @($autoRows)
            # A real stop, not a count-down: the table is drawn next, and a
            # reference a nested Start never gave back left the offer's frame
            # frozen on its own line above it.
            if ($script:ExakitMarketplaceSpinning -or $null -ne $script:UiSpinFlag) { Stop-ExakitSpinnerAll; $script:ExakitMarketplaceSpinning = $false }
            Write-Host ""
            $script:ExakitAddonTableKeep = $true
            # A console to ask on: the two install BEHIND the table, which asks
            # about the rest at once (their bars move in it meanwhile). Without
            # one they install first, in the table, as before.
            if ($script:UiFancy -and (Test-ExakitMenuConsole)) {
                try { Invoke-ExakitMarketplaceApplyPython -Ids $autoIds -Behind; $behind = ($null -ne $script:ExakitApplyBehind) } catch { Write-ExakitLog "WARN" "$_" }
            }
            if (-not $behind) {
                try { Invoke-ExakitMarketplaceApplyPython -Ids $autoIds } catch { Write-ExakitLog "WARN" "$_" } finally {
                    $script:ExakitAddonTableKeep = $false
                }
                $autoNotes = @($script:ExakitAddonTableNotes)
                $script:ExakitAddonTableNotes = @()
                # Their activity line goes with them: the question has no blank line in it.
                [void]$script:ExakitAddonTable.Remove("Activity")
                $onScreen = [int]$script:ExakitAddonTable.Lines + 1
            }
            $autoDone = $true
            $defaults = @($rowSkip)
        }
    }
    if ($installTable -and -not $autoDone) {
        # Nothing installs on its own: the same table, no Description, the two
        # that are in already without a checkbox. Twin of the shell's.
        $script:ExakitAddonTable.Col3 = ""
        if ($topRows.Count -gt 0) { $script:UiTableNoBox = $topRows; $script:UiTableLocked = @() }
        # The offer's spinner gives its line back first, as on the auto-install
        # path: written under it, the blank line came out as two.
        if ($script:ExakitMarketplaceSpinning -or $null -ne $script:UiSpinFlag) { Stop-ExakitSpinnerAll; $script:ExakitMarketplaceSpinning = $false }
        Write-Host ""
    }
    $groupParent = 1
    $groupFirst = 2
    $groupLast = $addonCount + $kidCount + 1
    if ($flat) { $groupParent = 0; $groupFirst = 0; $groupLast = 0 }
    # The menu owns the line from here (Invoke-ExakitTableMenu stops a spinner
    # too; the offer's flag goes with it so its finally does not stop it twice).
    if ($script:ExakitMarketplaceSpinning -or $null -ne $script:UiSpinFlag) { Stop-ExakitSpinnerAll; $script:ExakitMarketplaceSpinning = $false }
    # The install's table has no room for its Description column: the row under
    # the cursor says what it is, under the hint. Twin of UI_TABLE_DESC_UNDER.
    if ($installTable) { $script:ExakitAddonTable.DescUnder = $true }
    $live = $null
    if ($behind) { $live = { Update-ExakitMarketplaceApplyBehind } }
    try {
        $selection = @(Invoke-ExakitTableMenu -Table $script:ExakitAddonTable -Defaults $defaults `
            -ExclusiveIndex $rowSkip -Groups $innerGroups -GroupParent $groupParent `
            -GroupFirst $groupFirst -GroupLast $groupLast -GroupMode "all" -OnScreen $onScreen -Live $live)
    } finally {
        # The two keep their locked box while the rest install in the same table.
        if (-not $autoDone -and -not $installTable) { $script:UiTableNoBox = @(); $script:UiTableLocked = @() }
        if ($behind) {
            # Answered: the table keeps moving until the two are in, then the rest install.
            try { Complete-ExakitMarketplaceApplyBehind } catch { Write-ExakitLog "WARN" "$_" }
            $script:ExakitAddonTableKeep = $false
            $autoNotes = @($script:ExakitAddonTableNotes)
            $script:ExakitAddonTableNotes = @()
            [void]$script:ExakitAddonTable.Remove("Activity")
        }
    }
    if ($autoDone) {
        # What the two installs had to say: the table's rows already say it, so the
        # log keeps the lines (a warning still shows). Twin of the shell's.
        foreach ($note in $autoNotes) { if ($note.Kind -eq 'ok') { Write-ExakitLog "OK" $note.Text } else { Warn2 $note.Text } }
    }
    if ($installTable) {
        # Skip, or nothing more ticked: the two are in, and that is the whole answer.
        if ($selection.Count -eq 0 -or $selection -contains $rowSkip) { Reset-ExakitAddonTable; return }
    }
    # ONLY A PRESSED ENTER INSTALLS - the defaults standing without a console
    # would install every add-on on a machine where nobody chose anything.
    # Twin of the same gate in _exakit_marketplace_menu (common.sh).
    if (-not $script:ExakitTableConfirmed) {
        Reset-ExakitAddonTable
        Info "No interactive console to confirm a selection - nothing was installed."
        Info "Pick add-ons without the menu: `$env:EXAKIT_MARKETPLACE_ADDONS = '<ids|all>'; exakit marketplace"
        return
    }
    # The Description belongs to the SELECTION, and is dropped the moment it is
    # made: the install below reuses this very table as its progress display,
    # with each add-on's Version and its Status. On the shell side these are
    # module globals that the caller switches off; here they are fields ON THE
    # OBJECT that outlive the menu unless cleared, which is why Windows once
    # showed the menu's columns through the install.
    #
    # Clearing them also hands the width back to Status: it is withheld only from
    # a table that has other columns to hold the box open, so with these gone it
    # takes its floor again -- which is what the progress bars need.
    #
    # Twin of the two UI_TABLE_COL2/COL3 resets in _exakit_marketplace_menu.
    $script:ExakitAddonTable.Col3 = ""
    if ($selection -contains $rowSkip) {
        Reset-ExakitAddonTable
        Info "Marketplace closed - nothing was installed."
        return
    }
    $picked = @()
    # The ticked CHILD rows, as "<id>:<key>": answers to an add-on's own
    # question, not add-ons of their own.
    $pickedKids = @()
    foreach ($idx in $selection) {
        if ($idx -lt 1 -or $idx -gt $script:ExakitAddonTableIds.Count) { continue }
        $id = $script:ExakitAddonTableIds[$idx - 1]
        # The group row and the opt-out carry no id: they are answers about the
        # other rows, not add-ons of their own.
        if (-not $id) { continue }
        if ($id.Contains(":")) { $pickedKids += $id; continue }
        if ($picked -notcontains $id) { $picked += $id }
    }
    if ($picked.Count -eq 0) {
        Reset-ExakitAddonTable
        Info "Nothing selected - nothing was installed."
        return
    }
    # Each picked add-on that drew child rows takes its ticked ones as its
    # answer (an optional ChildrenPickedFn, given the ticked keys), so its
    # install asks nothing. Twin of the
    # <id>_table_children_picked loop in exakit_marketplace_menu.
    foreach ($id in $picked) {
        if ((Get-ExakitAddonTableChildRows -Id $id).Count -eq 0) { continue }
        $addon = Get-ExakitMarketplaceAddon $id
        if (-not $addon -or -not $addon.PSObject.Properties["ChildrenPickedFn"]) { continue }
        if (-not (Get-Command $addon.ChildrenPickedFn -ErrorAction SilentlyContinue)) { continue }
        $keys = @($pickedKids | Where-Object { $_.StartsWith($id + ":") } | ForEach-Object { $_.Substring($id.Length + 1) })
        & $addon.ChildrenPickedFn -Keys $keys
    }
    try { Invoke-ExakitMarketplaceApply -Ids $picked } finally { $script:UiTableNoBox = @(); $script:UiTableLocked = @() }
}

# Show-ExakitMarketplaceList - the READ-ONLY answer to "what add-ons exist and
# where do they stand?", for agents and scripts that must never trigger an
# install by looking. One row per registered add-on, whatever its state;
# nothing here writes the manifest, a failure note, or a log. The status
# vocabulary is fixed and shared with the shell half: installed / available /
# managed outside the kit / not in this kit copy / not available on this
# machine. Twin of exakit_marketplace_list in common.sh.
function Show-ExakitMarketplaceList {
    param([switch]$Json)
    $entries = @()
    foreach ($addon in Get-ExakitMarketplaceAddons) {
        $status = ""
        $version = ""
        $reason = ""
        if (-not (Test-ExakitAddonApplicable $addon.Id) -and
            -not (Test-ExakitMarketplaceAddonInstalled $addon.Id)) {
            $status = "not available on this machine"
            $reason = "" + (Get-ExakitAddonApplicableReason $addon.Id)
        } elseif (Test-ExakitMarketplaceAddonInstalled $addon.Id) {
            $status = "installed"
            $version = Get-ExakitComponentCurrent $addon.Id
            if (-not $version -and (Get-Command $addon.VersionFn -ErrorAction SilentlyContinue)) {
                $version = & $addon.VersionFn
            }
        } elseif (Test-ExakitAddonSystemPresent $addon.Id) {
            $status = "managed outside the kit"
        } elseif (-not (Get-Command $addon.InstallFn -ErrorAction SilentlyContinue)) {
            $status = "not in this kit copy"
        } else {
            $status = "available"
            $fallback = ""
            if ($addon.FallbackVar) {
                $fv = Get-Variable -Name $addon.FallbackVar -Scope Script -ErrorAction SilentlyContinue
                if ($fv) { $fallback = "" + $fv.Value }
            }
            $version = Get-ExakitAddonAdvertisedVersion -Id $addon.Id -Fallback $fallback
        }
        $version = Get-ExakitVersionPlain ("" + $version)
        $entry = [ordered]@{ id = $addon.Id; status = $status; installed = ($status -eq "installed") }
        $owner = $null
        if ($status -eq 'installed') { $owner = Get-ExakitComponentOwnership $addon.Id }
        elseif ($status -eq 'managed outside the kit') { $owner = 'user' }
        $entry.ownership = $owner
        $entry.installed_by_kit = ($owner -eq 'kit')
        # version joins repo and docs below: always present, null when unknown.
        if ($version) { $entry.version = $version } else { $entry.version = $null }
        if ($reason) { $entry.reason = $reason }
        # Where to read more: the add-on's repository and documentation link,
        # from its help document on disk (no network). Always present, null
        # when unknown, so the shape never has to be probed for - the same
        # posture as remedy. Twin of the repo/docs fields in
        # exakit_marketplace_list.
        $repo = Get-ExakitAddonRepo $addon.Id
        $docs = ""
        $doc = Get-ExakitAddonDocument $addon.Id
        if ($doc -and $doc.PSObject.Properties["docs"]) { $docs = "" + $doc.docs }
        if ($docs -notlike "https://*") { $docs = "" }
        if ($repo) { $entry.repo = $repo } else { $entry.repo = $null }
        if ($docs) { $entry.docs = $docs } else { $entry.docs = $null }
        # The add-on repository on GitHub: its name, link and About (as the last
        # lookup cached them, else the catalog's copy). Twin of the same fields in
        # exakit_marketplace_list (audit WIN-01).
        $entry.name = Get-ExakitMarketplaceAddonName $addon.Id
        $url = Get-ExakitMarketplaceAddonUrl $addon.Id
        if ($url) { $entry.url = $url } else { $entry.url = $null }
        $about = Get-ExakitMarketplaceAddonAboutOffline $addon.Id
        if ($about) { $entry.about = $about } else { $entry.about = $null }
        $entries += [pscustomobject]$entry
    }
    if ($Json) {
        # One shape on both halves: a top-level object with an "addons" array.
        [pscustomobject]@{ addons = $entries } | ConvertTo-Json -Depth 4
        return
    }
    foreach ($entry in $entries) {
        $line = ("{0,-16} {1}" -f $entry.id, $entry.status)
        if ($entry.PSObject.Properties["version"]) { $line += " " + $entry.version }
        Write-Host $line
        if ($entry.PSObject.Properties["reason"]) {
            # Wrapped to the console, under the status. Twin of the fold in exakit_marketplace_list.
            $width = 80
            try { if ([Console]::WindowWidth -gt 0) { $width = [Console]::WindowWidth } } catch { }
            if ($env:COLUMNS -match '^\d+$') { $width = [int]$env:COLUMNS }
            $avail = [Math]::Max(30, $width - 17)
            $current = ""
            foreach ($word in ("(" + $entry.reason + ")").Split(" ")) {
                if ($current -and ($current.Length + 1 + $word.Length) -gt $avail) {
                    Write-Host ((" " * 17) + $current)
                    $current = $word
                } elseif ($current) { $current = $current + " " + $word } else { $current = $word }
            }
            if ($current) { Write-Host ((" " * 17) + $current) }
        }
    }
    # The reference pages exist (exakit help <id> renders ten of them, offline)
    # and nothing on this screen said so.
    Write-Host ""
    Write-Host "Details on any add-on: exakit help <id>"
}

# The add-ons table: the rows a reader ticks in the selection are the rows the
# install then fills in. $null means this run has no table - a scripted
# EXAKIT_MARKETPLACE_ADDONS answer, or no console to draw one on.
# Twin of EXAKIT_ADDON_TABLE_STATE / _LIVE / _ROW in common.sh.
$script:ExakitAddonTable = $null
$script:ExakitAddonTableIds = @()   # the add-on id per row ("" where the row is not an add-on)
$script:ExakitAddonTableRow = 0     # the row the add-on being installed owns, or 0
$script:ExakitAddonTableChildRows = @{}   # key -> row of that add-on's child rows, while it installs
$script:ExakitAddonTableLive = $false
$script:ExakitAddonNotes = @()      # lines held back while the table is on screen

# Reset-ExakitAddonTable - the table and its row bookkeeping go together. Called
# on every path out of the selection, so a cancelled marketplace leaves nothing
# behind for the next one to inherit.
# Twin of _exakit_addon_table_cleanup in common.sh.
function Reset-ExakitAddonTable {
    $script:ExakitAddonTable = $null
    $script:ExakitAddonTableIds = @()
    $script:ExakitAddonTableRow = 0
    $script:ExakitAddonTableChildRows = @{}
    $script:ExakitAddonTableLive = $false
    # The rows without a checkbox (and the locked ones) go with the table. Twin of
    # _exakit_addon_table_cleanup.
    $script:UiTableNoBox = @()
    $script:UiTableLocked = @()
}

# Get-ExakitAddonTableRow <id> - which row that add-on is on, or 0.
# Twin of _exakit_addon_table_row in common.sh.
function Get-ExakitAddonTableRow {
    param([Parameter(Mandatory)][string]$Id)
    for ($i = 0; $i -lt @($script:ExakitAddonTableIds).Count; $i++) {
        if ($script:ExakitAddonTableIds[$i] -eq $Id) { return ($i + 1) }
    }
    return 0
}

# Get-ExakitAddonTableChildRows <id> - key -> row for that add-on's child rows in
# the table (see Show-ExakitMarketplaceMenu), empty when it has none.
# Twin of _exakit_addon_table_child_rows in common.sh.
function Get-ExakitAddonTableChildRows {
    param([Parameter(Mandatory)][string]$Id)
    $out = @{}
    for ($i = 0; $i -lt @($script:ExakitAddonTableIds).Count; $i++) {
        $rid = "" + $script:ExakitAddonTableIds[$i]
        if ($rid.StartsWith($Id + ":")) { $out[$rid.Substring($Id.Length + 1)] = $i + 1 }
    }
    return $out
}

# Set-ExakitAddonTableChild -Key <key> -State <done|failed|skipped> [-Final] - an
# add-on that brought child rows says, from inside its own install, how one of
# them settled, and that row's Status column shows it. $false when there is no
# such row on screen (no live table, a scripted answer, a key the table does
# not carry): the caller's own line is then the record, exactly as before - and
# the line it prints anyway goes to the logfile while the table narrates.
# Twin of exakit_addon_table_child in common.sh.
function Set-ExakitAddonTableChild {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][ValidateSet("done", "failed", "skipped")][string]$State,
        [string]$Final = ""
    )
    if (-not $script:ExakitAddonTableLive -or $null -eq $script:ExakitAddonTable) { return $false }
    if (-not $script:ExakitAddonTableChildRows.ContainsKey($Key)) { return $false }
    # Cut to the column's floor, for the reason Get-ExakitAddonTableCell gives:
    # a final that overruns the column is a row that wraps.
    $room = 44 - $script:UiTick.Length - 1
    if ($Final.Length -gt $room) { $Final = $Final.Substring(0, $room - $script:UiEllipsis.Length) + $script:UiEllipsis }
    Set-ExakitTableRow -Row ([int]$script:ExakitAddonTableChildRows[$Key]) -State $State -Final $Final `
        -Table $script:ExakitAddonTable
    return $true
}

# Get-ExakitAddonTableCell <summary> <seconds> - the Status column for a finished
# add-on. The tick in front of it already says "installed", so the cell carries
# the add-on's own one fact instead ("dashboards at http://127.0.0.1:8000"), with
# the elapsed time padded to a fixed width so the times line up down the table
# rather than wandering with the length of the text in front of them.
#
# Truncated to the column rather than allowed to widen it: Get-ExakitTableWidths
# sizes the Status column from the widest FINISHED status and only ever gives
# ground from the name column, so a sixty-character summary pushes the table past
# an 80-column console - and a row that wraps is two console lines the frame
# counted as one, which is how a table starts stacking on every redraw. The full
# text is in the logfile either way.
# Twin of _exakit_addon_table_cell in common.sh.
function Get-ExakitAddonTableCell {
    param([string]$Summary = "", [int]$Seconds = 0)
    $el = ("(" + $Seconds + "s)").PadLeft(5)
    $text = $Summary
    if (-not $text) { $text = "installed" }
    # The room is what is left of the column's FLOOR (the 44 Get-ExakitTableWidths
    # starts from) after the tick glyph and its space, the space before the
    # elapsed time, and the time itself: the cell Get-ExakitTableCell builds is
    # "<tick> <final>", and a final that overruns the column makes the frame's
    # padding arithmetic go negative.
    $room = 44 - $script:UiTick.Length - $el.Length - 2
    if ($room -lt 1) { $room = 1 }
    if ($text.Length -gt $room) {
        $cut = $room - $script:UiEllipsis.Length
        if ($cut -lt 1) { $cut = 1 }
        $text = $text.Substring(0, $cut) + $script:UiEllipsis
    }
    # Padded to the room, not merely fitted into it: the summaries are all
    # different lengths, so an unpadded cell puts each row's elapsed time at a
    # different column and the eye has nothing to run down.
    return ($text.PadRight($room) + " " + $el)
}

# Write-ExakitAddonNote <info|warn> <text> - something the reader must see, said
# AFTER the table has stopped. A line printed into a frame that is still being
# repainted lands INSIDE the box, so while the table is live nothing speaks
# except the table. With no table it is said where it stands, exactly as before.
# Twin of _exakit_addon_note in common.sh.
# True while EITHER add-on narration owns the screen: the live table, or the
# one-line bar it falls back to.
#
# THE BAR COUNTED FOR NOTHING BEFORE, and that is what a Windows install looked
# like. With no table, a warning was printed the instant it happened - beside a
# progress bar that was still being redrawn. The note ran off the right edge,
# wrapped, and pushed the bar onto a new line, so one add-on's single bar came
# out as three broken rows with half-sentences bleeding between them. The table
# path had been thought about; the fallback had not.
$script:ExakitAddonBarLive = $false
function Test-ExakitAddonNarrationLive {
    return ($script:ExakitAddonTableLive -or $script:ExakitAddonBarLive)
}

function Write-ExakitAddonNote {
    param([string]$Kind = "info", [string]$Text = "")
    if (-not $Text) { return }
    if (Test-ExakitAddonNarrationLive) {
        $script:ExakitAddonNotes += @{ Kind = $Kind; Text = $Text }
        return
    }
    if ($Kind -eq "warn") { Warn2 $Text } else { Info $Text }
}

# Show-ExakitAddonNotes - drain the collected notes, now that the table is off
# the screen and a line can be read where it is printed.
# Twin of _exakit_addon_notes_say in common.sh.
function Show-ExakitAddonNotes {
    foreach ($note in @($script:ExakitAddonNotes)) {
        if ($note.Kind -eq "warn") { Warn2 $note.Text } else { Info $note.Text }
    }
    $script:ExakitAddonNotes = @()
}

# Set-ExakitAddonProgress <id> <pct> <ceiling> <secs> <phase> - the add-on
# install has reached a new stage.
#
# The percentages are milestone positions weighted by where the TIME goes:
# fetching and installing is nearly all of it, validating a little, starting
# almost none. The seconds are what the creep fills the gaps with, capped below
# the next stage - so a slow PyPI resolve makes the bar wait rather than walk
# into "validating". Twin of _exakit_addon_progress in common.sh.
function Set-ExakitAddonActivity {
    param([string]$Message)
    if ($script:ExakitAddonTableRow -gt 0 -and $null -ne $script:ExakitAddonTable) {
        $script:ExakitAddonTable.ActivityRow = $script:ExakitAddonTableRow
        $script:ExakitAddonTable.Activity = $Message
        if (-not $script:ExakitAddonTable.ContainsKey("Activities")) { $script:ExakitAddonTable.Activities = @{} }
        $script:ExakitAddonTable.Activities[$script:ExakitAddonTableRow] = $Message
    }
}

function Set-ExakitAddonProgress {
    param(
        [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][int]$Pct,
        [Parameter(Mandatory)][int]$Ceiling, [Parameter(Mandatory)][int]$Secs,
        [Parameter(Mandatory)][string]$Phase
    )
    Set-ExakitAddonActivity -Message $Phase
    # Table rows already show the add-on ID.
    if ($script:ExakitAddonTableRow -gt 0 -and $null -ne $script:ExakitAddonTable) {
        Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State "running" `
            -Pct $Pct -Ceiling $Ceiling -Secs $Secs -Phase $Phase -Table $script:ExakitAddonTable
        return
    }
    Set-ExakitProgress -Pct $Pct -Ceiling $Ceiling -Secs $Secs -Phase "$Id - $Phase"
}

# Ask add-on questions before progress unless child rows already collected the
# answers. Continue to the next add-on when one fails.
function Invoke-ExakitMarketplaceQuestions {
    param([Parameter(Mandatory)][string[]]$Ids)
    $askers = @()
    foreach ($addon in @(Get-ExakitMarketplaceAddons | Where-Object { $Ids -contains $_.Id })) {
        if ($null -ne $script:ExakitAddonTable -and (Get-ExakitAddonTableChildRows -Id $addon.Id).Count -gt 0) { continue }
        if ($addon.PSObject.Properties["QuestionsFn"] -and (Get-Command $addon.QuestionsFn -ErrorAction SilentlyContinue)) {
            $askers += $addon.QuestionsFn
        }
    }
    if ($askers.Count -eq 0) { return }
    if ($null -ne $script:ExakitAddonTable -and [int]$script:ExakitAddonTable.Lines -gt 0) {
        try { [Console]::Write("`r$($script:UiEsc)[$([int]$script:ExakitAddonTable.Lines)A$($script:UiEsc)[0J") } catch { }
        $script:ExakitAddonTable.Lines = 0
    }
    foreach ($fn in $askers) { & $fn }
}

# -Behind: the install's own add-ons install BEHIND its add-ons table while the
# same table asks about the rest (Show-ExakitMarketplaceMenu). The process is
# started and this returns at once; the menu's -Live block feeds its lines to
# the rows (Update-ExakitMarketplaceApplyBehind), and once the menu is answered
# Complete-ExakitMarketplaceApplyBehind keeps the table moving until it is over.
# Everything is on this thread: the lines are read without blocking, so the
# rows and the menu never race. Twin of _exakit_addon_table_behind_begin.
function Invoke-ExakitMarketplaceApplyPython {
    param([Parameter(Mandatory)][string[]]$Ids, [switch]$Behind)
    # An add-on's own QuestionsFn asks the rest before anything installs - not
    # behind the table, where the table is what asks.
    if (-not $Behind) { Invoke-ExakitMarketplaceQuestions -Ids $Ids }
    $script:ExakitAddonTableLive = $false
    $tableShown = $false
    if ($Behind -and $null -ne $script:ExakitAddonTable) {
        # The rows are kept up to date; the menu in front draws them.
        $script:ExakitAddonTableLive = $true
        $tableShown = $true
    } elseif ($null -ne $script:ExakitAddonTable) {
        $script:ExakitAddonTableLive = [bool](Start-ExakitTable -Table $script:ExakitAddonTable)
        $tableShown = $script:ExakitAddonTableLive
    }
    $notes = [System.Collections.Generic.List[object]]::new()
    $script:ExakitApplyNotes = $notes
    $root = Get-ExakitMarketplaceRoot
    $runner = Join-Path (Join-Path $root 'marketplace') 'apply.py'
    $uv = Get-ExakitUvBin
    if (-not $uv) { $uv = Install-ExakitUv }
    $oldError = $ErrorActionPreference
    $oldCache = $env:UV_CACHE_DIR
    $oldActivity = $env:EXAKIT_MARKETPLACE_ACTIVITY_FILE
    $oldVersionsDoc = $env:EXAKIT_MARKETPLACE_VERSIONS_DOC
    $code = 1
    $script:ExakitAddonBarLive = $false
    $script:ExakitApplyCurrentId = ''
    $script:ExakitApplyLastError = ''
    $script:ExakitApplyFailureEvent = $false
    try {
        $ErrorActionPreference = 'Continue'
        if (-not $env:UV_CACHE_DIR) { $env:UV_CACHE_DIR = Join-Path $script:ExakitHome 'cache/uv' }
        $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = Get-ExakitMarketplaceVersionsDoc
        Remove-Item Env:EXAKIT_MARKETPLACE_ACTIVITY_FILE -ErrorAction SilentlyContinue
        # Add-ons installing side by side say what they do as @@EXAKIT|<id>|activity records, so each row of the
        # table shows its own line. Twin of the side channel's one record per row in common.sh.
        $env:EXAKIT_MARKETPLACE_ACTIVITY_EVENTS = "1"
        # One line of the run's output into the table (or the narration). A block of
        # its own, so the lines a -Behind run gives later go the same way.
        $script:ExakitApplyLineFn = {
            param([string]$line)
                if ($line.StartsWith('@@EXAKIT|')) {
                    $parts = @($line -split '\|', 5)
                    if ($parts.Count -ne 5) { return }
                    $id = $parts[1]; $phase = $parts[2]; $detail = $parts[3]
                    $seconds = 0
                    [void][int]::TryParse($parts[4], [ref]$seconds)
                    $script:ExakitAddonTableRow = 0
                    if ($script:ExakitAddonTableLive) {
                        $script:ExakitAddonTableRow = [int](Get-ExakitAddonTableRow -Id $id)
                    }
                    if ($phase -eq 'activity') {
                        if ($script:ExakitAddonTableRow -gt 0 -and $null -ne $script:ExakitAddonTable) {
                            if (-not $script:ExakitAddonTable.ContainsKey("Activities")) { $script:ExakitAddonTable.Activities = @{} }
                            $script:ExakitAddonTable.Activities[$script:ExakitAddonTableRow] = $detail
                        } elseif (-not $script:ExakitAddonTableLive) { Info "$($id): $detail" }
                        return
                    }
                    if ($phase -in @('done', 'failed') -and $script:ExakitAddonTableRow -gt 0 -and
                        $null -ne $script:ExakitAddonTable -and $script:ExakitAddonTable.ContainsKey("Activities")) {
                        $script:ExakitAddonTable.Activities.Remove($script:ExakitAddonTableRow)   # its line goes with it
                        if ($script:ExakitAddonTable.ActivityRow -eq $script:ExakitAddonTableRow) { $script:ExakitAddonTable.Activity = "" }
                    }
                    if ($id.Contains(':')) {
                        # One of the add-on's child rows (<id>:<key>), settled: its own row says how.
                        # Twin of the *:* arm in _exakit_marketplace_apply_python.
                        $tool = $id.Substring($id.IndexOf(':') + 1)
                        if ($script:ExakitAddonTableRow -gt 0 -and $phase -in @('done', 'failed', 'skipped')) {
                            $room = 44 - $script:UiTick.Length - 1
                            $final = $detail
                            if ($final.Length -gt $room) { $final = $final.Substring(0, $room - $script:UiEllipsis.Length) + $script:UiEllipsis }
                            Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State $phase -Final $final -Table $script:ExakitAddonTable
                        } elseif (-not $script:ExakitAddonTableLive) {
                            Info "$($tool): $detail"
                        }
                        return
                    }
                    switch ($phase) {
                        'installing' {
                            $script:ExakitApplyCurrentId = $id
                            Write-ExakitLog 'INFO' "Installing add-on: $id"
                            if ($script:ExakitAddonTableRow -gt 0) {
                                Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State 'running' `
                                    -Pct 0 -Ceiling 65 -Secs 40 -Phase 'installing' -Table $script:ExakitAddonTable
                            } else {
                                Info "Installing add-on: $id"
                                $script:ExakitAddonBarLive = [bool](Start-ExakitProgress -Pct 0 -Ceiling 65 -Secs 40 -Phase "$id - installing")
                            }
                        }
                        'validating' {
                            if ($script:ExakitAddonTableRow -gt 0) {
                                Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State 'running' `
                                    -Pct 65 -Ceiling 90 -Secs 8 -Phase 'validating' -Table $script:ExakitAddonTable
                            } elseif ($script:ExakitAddonBarLive) {
                                Set-ExakitProgress -Pct 65 -Ceiling 90 -Secs 8 -Phase "$id - validating"
                            } else { Info "Validating add-on: $id" }
                        }
                        'starting' {
                            if ($script:ExakitAddonTableRow -gt 0) {
                                Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State 'running' `
                                    -Pct 90 -Ceiling 100 -Secs 3 -Phase 'starting' -Table $script:ExakitAddonTable
                            } elseif ($script:ExakitAddonBarLive) {
                                Set-ExakitProgress -Pct 90 -Ceiling 100 -Secs 3 -Phase "$id - starting"
                            } else { Info "Starting add-on: $id" }
                        }
                        'done' {
                            if ($script:ExakitAddonBarLive) { Stop-ExakitProgress; $script:ExakitAddonBarLive = $false }
                            # The log keeps what the add-on said; the cell of one that installed
                            # on its own says so. Twin of the shell's.
                            $script:ExakitApplyNotes.Add(@{ Kind = 'ok'; Text = "$id installed$(if ($detail) { ' - ' + $detail })" })
                            if ($script:ExakitAddonTableKeep) { $detail = 'Auto installed' }
                            if ($script:ExakitAddonTableRow -gt 0) {
                                Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State 'done' `
                                    -Final (Get-ExakitAddonTableCell -Summary $detail -Seconds $seconds) `
                                    -Table $script:ExakitAddonTable
                            }
                        }
                        'warning' { $script:ExakitApplyNotes.Add(@{ Kind = 'warn'; Text = "$($id): $detail" }) }
                        'failed' {
                            $script:ExakitApplyFailureEvent = $true
                            if ($script:ExakitAddonBarLive) { Stop-ExakitProgress; $script:ExakitAddonBarLive = $false }
                            if ($script:ExakitAddonTableRow -gt 0) {
                                Set-ExakitTableRow -Row $script:ExakitAddonTableRow -State 'failed' `
                                    -Final 'did not finish - see below' -Table $script:ExakitAddonTable
                            }
                            # Said under the table: why, the command that retries it, and
                            # where the whole story is. Twin of the shell's.
                            $failText = "$id did not finish: " + ("" + $detail).TrimEnd('.') + ". Retry: exakit marketplace $id"
                            if ($script:LogFile) { $failText += ". Log: $($script:LogFile)" }
                            $script:ExakitApplyNotes.Add(@{ Kind = 'warn'; Text = $failText })
                        }
                    }
                    return
                }
                if ($line -match ('^\s*' + [char]0x2022 + '\s+(.+)$')) {
                    Set-ExakitAddonActivity -Message $Matches[1]
                    if ($script:ExakitAddonBarLive) { Set-ExakitProgressPhase -Phase "$($script:ExakitApplyCurrentId) - $($Matches[1])" }
                    elseif (-not $script:ExakitAddonTableLive) { Info $Matches[1] }
                } elseif ($line.Trim()) {
                    Write-ExakitLog 'INFO' $line
                    $script:ExakitApplyLastError = $line
                }
        }
        if ($Behind) {
            $script:ExakitApplyBehind = Start-ExakitMarketplaceApplyProcess -Uv $uv -Runner $runner -Ids $Ids
            return
        }
        # No console input for the installs (their questions were asked before the table): a child that turned the
        # console's echo back on would let every key pressed meanwhile push the frame down. Twin of </dev/null.
        # Continue (set above, said again beside the call): 5.1 turns a stderr line into a terminating error.
        $ErrorActionPreference = "Continue"
        $null | & $uv run --python $script:ManagedPythonVersion --no-project python $runner ($Ids -join ',') --stream 2>&1 |
            ForEach-Object { & $script:ExakitApplyLineFn "$_" }
        $code = $LASTEXITCODE
    } finally {
        # What this run remembered about these add-ons ("not installed") predates
        # the install: a JSON load that installed the engine first then read the old
        # answer and was refused. Twin of _exakit_hook_memo_forget around a mutate run.
        $script:ExakitHookMemo.Clear()
        if ($script:ExakitAddonBarLive) { Stop-ExakitProgress; $script:ExakitAddonBarLive = $false }
        $ErrorActionPreference = $oldError
        if ($null -eq $oldCache) { Remove-Item Env:UV_CACHE_DIR -ErrorAction SilentlyContinue }
        else { $env:UV_CACHE_DIR = $oldCache }
        Remove-Item Env:EXAKIT_MARKETPLACE_ACTIVITY_EVENTS -ErrorAction SilentlyContinue
        if ($null -eq $oldActivity) { Remove-Item Env:EXAKIT_MARKETPLACE_ACTIVITY_FILE -ErrorAction SilentlyContinue }
        else { $env:EXAKIT_MARKETPLACE_ACTIVITY_FILE = $oldActivity }
        if ($null -eq $oldVersionsDoc) { Remove-Item Env:EXAKIT_MARKETPLACE_VERSIONS_DOC -ErrorAction SilentlyContinue }
        else { $env:EXAKIT_MARKETPLACE_VERSIONS_DOC = $oldVersionsDoc }
        if ($script:ExakitAddonTableLive -and -not $Behind) {
            Stop-ExakitTable -Table $script:ExakitAddonTable
            $script:ExakitAddonTableLive = $false
        }
        if (-not $script:ExakitAddonTableKeep -and -not $Behind) { Reset-ExakitAddonTable }
    }
    # $script:ExakitAddonTableKeep: the same table asks next (the install's
    # add-ons), so nothing is printed under it; the notes wait for the caller.
    # Twin of EXAKIT_ADDON_TABLE_KEEP in _exakit_marketplace_apply_python.
    if ($script:ExakitAddonTableKeep) {
        $script:ExakitAddonTableNotes = @($notes)
        if ($code -ne 0 -and $script:ExakitApplyLastError) { Write-ExakitLog "WARN" $script:ExakitApplyLastError }
        return
    }
    foreach ($note in $notes) {
        # The table's rows already say each one's result: with the table on screen the line goes to the log; a
        # warning still shows. Twin of the same rule in _exakit_marketplace_apply_python.
        if ($note.Kind -eq 'ok') { if ($tableShown) { Write-ExakitLog "OK" $note.Text } else { Ok $note.Text } } else { Warn2 $note.Text }
    }
    if ($code -ne 0) {
        if (-not $script:ExakitApplyFailureEvent -and $script:ExakitApplyLastError) {
            Fail "Marketplace did not finish: $($script:ExakitApplyLastError)"
        }
        Fail 'One or more add-ons did not finish installing.'
    }
}

# Start-ExakitMarketplaceApplyProcess -Uv -Runner -Ids - the -Behind run's process,
# read line by line without blocking (Start-ExakitLineProcess). Its own function
# so a test can start a stand-in.
function Start-ExakitMarketplaceApplyProcess {
    param([string]$Uv, [string]$Runner, [string[]]$Ids)
    return (Start-ExakitLineProcess -File $Uv -Arguments @('run', '--python', $script:ManagedPythonVersion,
        '--no-project', 'python', $Runner, ($Ids -join ','), '--stream'))
}

# Start-ExakitLineProcess -File -Arguments - a process whose output and errors
# are read as lines when they are there (ReadLineAsync), never waited for, and
# whose input is closed at once (no console for it to read). UTF-8 both ways.
function Start-ExakitLineProcess {
    param([string]$File, [string[]]$Arguments = @())
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $quoted = foreach ($a in $Arguments) {
        if ($a -eq '' -or $a -match '[\s"]') { '"' + (($a -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"' } else { $a }
    }
    $psi.Arguments = ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
    $proc = [System.Diagnostics.Process]::Start($psi)
    try { $proc.StandardInput.Close() } catch { }
    return @{ Proc = $proc; Out = $proc.StandardOutput.ReadLineAsync(); Err = $proc.StandardError.ReadLineAsync() }
}

# Update-ExakitMarketplaceApplyBehind - the -Behind run's lines so far into the
# rows; $true while it is still going. The menu's -Live block.
function Update-ExakitMarketplaceApplyBehind {
    $job = $script:ExakitApplyBehind
    if ($null -eq $job) { return $false }
    foreach ($stream in @('Out', 'Err')) {
        while ($null -ne $job[$stream] -and $job[$stream].IsCompleted) {
            $line = $null
            try { $line = $job[$stream].Result } catch { $line = $null }
            if ($null -eq $line) { $job[$stream] = $null; break }
            & $script:ExakitApplyLineFn $line
            if ($stream -eq 'Out') { $job.Out = $job.Proc.StandardOutput.ReadLineAsync() }
            else { $job.Err = $job.Proc.StandardError.ReadLineAsync() }
        }
    }
    return ($null -ne $job.Out -or $null -ne $job.Err)
}

# Complete-ExakitMarketplaceApplyBehind - once the menu is answered: the table
# keeps moving (animated) until the -Behind run is over; its notes are then
# $script:ExakitAddonTableNotes, as a run in the table leaves them.
# Twin of _exakit_addon_table_behind_finish.
function Complete-ExakitMarketplaceApplyBehind {
    $job = $script:ExakitApplyBehind
    if ($null -eq $job) { return }
    if (Update-ExakitMarketplaceApplyBehind) {
        $animated = [bool](Start-ExakitTable -Table $script:ExakitAddonTable)
        try {
            while (Update-ExakitMarketplaceApplyBehind) { Start-Sleep -Milliseconds 100 }
        } finally { if ($animated) { Stop-ExakitTable -Table $script:ExakitAddonTable } }
    }
    $code = 1
    try { $job.Proc.WaitForExit(); $code = $job.Proc.ExitCode } catch { }
    try { $job.Proc.Dispose() } catch { }
    $script:ExakitApplyBehind = $null
    $script:ExakitAddonTableLive = $false
    $script:ExakitAddonTableNotes = @($script:ExakitApplyNotes)
    if ($code -ne 0 -and $script:ExakitApplyLastError) { Write-ExakitLog "WARN" $script:ExakitApplyLastError }
}

function Invoke-ExakitMarketplaceApply {
    param([Parameter(Mandatory)][string[]]$Ids)
    Invoke-ExakitMarketplaceApplyPython -Ids $Ids
}

# Request-ExakitMarketplaceOffer - the closing moment of an install:
# everything ran, the panel is on screen, and this asks ONE question - add
# optional tools now, or maybe later? Dynamic by design: an add-on already on
# the machine is not on offer, when nothing is left the question disappears,
# a run with soft failures gets the one-line hint instead of a victory lap,
# and a non-interactive run also gets the hint - unless
# EXAKIT_MARKETPLACE_ADDONS pre-answers, which installs without asking.
# Twin of exakit_marketplace_offer in common.sh.
# Write-ExakitReadyLine - the install's ONE closing line.
#
# There were two: an "Ok Setup complete" before the connection panel, and this
# one after it. The panel is the payoff and the reader does not need to be told
# twice, so the first is gone and this is what remains.
#
# It lives here rather than inside the marketplace offer, where it used to sit,
# because that offer returns early three separate ways - nothing left to
# install (every re-run, and the kit tells people to re-run), a scripted
# EXAKIT_MARKETPLACE_ADDONS answer (how the agent install runs), and no console
# to prompt on. Behind those gates the only run that got a closing line was an
# interactive, fully-successful, first-time one.
#
# Silent after a soft failure, deliberately: "done and working" must be true
# before it is said, and Write-ExakitSoftFailures has just listed what is not.
# Twin of exakit_print_ready_line in common.sh.
# Get-ExakitReadyLineText - the words of the closing line. Two cases only:
# with one or more AI clients connected (what mcp-setup recorded in the
# manifest, so a re-run counts the clients an earlier run connected) it says
# the kit is connected to them; with none it is the plain "ready to use".
# Display only: nothing is re-run.
# Twin of exakit_ready_line_text in common.sh.
function Get-ExakitReadyLineText {
    $fallback = "Your starter kit is ready to use."
    $configured = @()
    try { $configured = @(Get-ExakitManifestValue "components.mcp_server.client_setup.configured_clients" | Where-Object { $_ }) } catch { $configured = @() }
    if ($configured.Count -eq 0) { return $fallback }
    return "Exasol starterkit is ready and connected to your AI clients. Ask them about your data."
}

function Write-ExakitReadyLine {
    if ($script:ExakitSoftFailed.Count -gt 0) { return }
    Write-Host ""
    Ok (Get-ExakitReadyLineText)
    # Where each recorded persona starts (NEW-04). Twin of exakit_print_ready_line.
    if (Get-Command Invoke-ExakitPersonaService -ErrorAction SilentlyContinue) {
        foreach ($id in @(("" + (Get-ExakitManifestValue "persona.id")) -split ',' | Where-Object { $_ })) {
            $step = @(Invoke-ExakitPersonaService "show" $id) | Where-Object { "$_" -match '^  Start here\s+' } | Select-Object -First 1
            if (-not $step) { continue }
            $title = @(Invoke-ExakitPersonaService "title" $id) | Select-Object -First 1
            if (-not $title) { $title = $id }
            Info "Start here ($title): $(("$step" -replace '^  Start here\s+', '').Trim())"
        }
    }
}

# THE ADD-ONS EVERY KIT GETS. Installed at the end of the install when they are
# missing - no question first: their rows are drawn at once, ticked, and turn
# into the live progress table while both install side by side (apply.py runs
# parallel-safe add-ons in one turn). Twin of EXAKIT_AUTO_ADDONS in common.sh.
$script:ExakitAutoAddons = @("dash-server", "json-tables")

# Get-ExakitMarketplaceCatalogAbout - "id|description" lines from the catalog's own
# copy of each repository's About: no lookup stands between the install and the
# table. Twin of _exakit_marketplace_catalog_about.
function Get-ExakitMarketplaceCatalogAbout {
    param([string[]]$Ids)
    $catalog = Join-Path (Get-ExakitMarketplaceRoot) "marketplace\catalog.json"
    try { $doc = Get-Content -LiteralPath $catalog -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return @() }
    $lines = @()
    foreach ($row in @($doc.addons)) {
        if ($Ids -notcontains $row.id) { continue }
        $about = ""
        if ($row.kit_about) { $about = "" + $row.kit_about } elseif ($row.github -and $row.github.about) { $about = "" + $row.github.about }
        $lines += "$($row.id)|$(($about -replace '\|', '/') -replace '\r?\n', ' ')"
    }
    return $lines
}

function Request-ExakitMarketplaceOffer {
    # A scripted answer wins (same contract as the menu): EXAKIT_MARKETPLACE_ADDONS=none installs nothing.
    if ($env:EXAKIT_MARKETPLACE_ADDONS) {
        Show-ExakitMarketplaceMenu
        return
    }
    # Only a database that never installed holds them back. Twin of exakit_marketplace_offer.
    if (Test-ExakitSoftFailed "runtime") { return }
    # No early background install here (exakit_addons_early_begin and its
    # follow, _exakit_addons_early_follow, are macOS and Linux only): nothing
    # runs before this table, so it is drawn at once and the two install in it,
    # their rows moving and ending "Auto installed" (Show-ExakitMarketplaceMenu).
    $ids = @()
    $wanted = @($script:ExakitAutoAddons) + @(("" + $env:EXAKIT_MARKETPLACE_PRESELECT) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($id in $wanted) {
        if ($ids -contains $id) { continue }
        if (-not (Test-ExakitAddonOfferable $id)) { continue }
        if (Test-ExakitMarketplaceAddonInstalled $id) { continue }
        if (Test-ExakitAddonSystemPresent $id) { continue }
        $ids += $id
    }
    # Nothing to install and nobody to ask: nothing on screen.
    if ($ids.Count -eq 0 -and -not ((Test-ExakitInteractive) -and (Test-ExakitMarketplaceHasPending))) { return }
    # Two empty lines first: the offer is a new part of the run, not one more
    # line of the install step above it. Twin of exakit_marketplace_offer.
    Write-Host ""
    Write-Host ""
    Write-ExakitHeading "Supercharging Exasol with Add-ons"
    if (Test-ExakitInteractive) {
        # ONE table: every add-on on offer, the missing ones of the two installing
        # in it at once, then the rest waits for a pick (Enter alone is Skip).
        # Every row's description from the catalog's own copy: no lookup first.
        # Twin of the same branch in exakit_marketplace_offer.
        $allIds = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
        $env:EXAKIT_MARKETPLACE_REASONS = (@(Get-ExakitMarketplaceCatalogAbout -Ids $allIds) -join "`n")
        $env:EXAKIT_MARKETPLACE_PRESELECT = "none"
        $env:EXAKIT_MARKETPLACE_NO_TEXTUAL = "1"
        $env:EXAKIT_MARKETPLACE_AUTO_FIRST = ($ids -join ',')
        $env:EXAKIT_MARKETPLACE_INSTALL_TABLE = "1"
        Remove-Item env:EXAKIT_MARKETPLACE_ONLY -ErrorAction SilentlyContinue
        # A spinner until the table is up: the rows are read first, and said so -
        # a bare spinner under the heading read as a hang. Twin of the shell's.
        Start-ExakitSpinner "Reading the add-ons"
        $script:ExakitMarketplaceSpinning = $true
        try { Show-ExakitMarketplaceMenu } catch { Warn2 "The add-ons did not finish cleanly: $_" } finally {
            if ($script:ExakitMarketplaceSpinning) { Stop-ExakitSpinnerAll; $script:ExakitMarketplaceSpinning = $false }
            foreach ($name in @("EXAKIT_MARKETPLACE_REASONS", "EXAKIT_MARKETPLACE_PRESELECT", "EXAKIT_MARKETPLACE_NO_TEXTUAL", "EXAKIT_MARKETPLACE_AUTO_FIRST", "EXAKIT_MARKETPLACE_INSTALL_TABLE")) {
                Remove-Item "env:$name" -ErrorAction SilentlyContinue
            }
        }
    } elseif ($ids.Count -gt 0) {
        # Nobody to ask: the two, drawn ticked and installed, and nothing else.
        Install-ExakitAutoAddons -Ids $ids
    }
}

# Install-ExakitAutoAddons - the add-ons every kit gets, drawn ticked and
# installed at once, side by side. Twin of the first stage of exakit_marketplace_offer.
function Install-ExakitAutoAddons {
    param([string[]]$Ids)
    $env:EXAKIT_MARKETPLACE_REASONS = (@(Get-ExakitMarketplaceCatalogAbout -Ids $ids) -join "`n")
    $env:EXAKIT_MARKETPLACE_ONLY = ($ids -join ',')
    $previousPreselect = $env:EXAKIT_MARKETPLACE_PRESELECT
    $env:EXAKIT_MARKETPLACE_PRESELECT = ($ids -join ',')
    $env:UI_TABLE_AUTO = "1"
    try { Show-ExakitMarketplaceMenu } catch { Warn2 "The add-ons did not finish cleanly: $_" } finally {
        Remove-Item env:EXAKIT_MARKETPLACE_ONLY -ErrorAction SilentlyContinue
        Remove-Item env:EXAKIT_MARKETPLACE_REASONS -ErrorAction SilentlyContinue
        Remove-Item env:UI_TABLE_AUTO -ErrorAction SilentlyContinue
        if ($previousPreselect) { $env:EXAKIT_MARKETPLACE_PRESELECT = $previousPreselect } else { Remove-Item env:EXAKIT_MARKETPLACE_PRESELECT -ErrorAction SilentlyContinue }
    }
}

function Request-ExakitSkillsInstallOffer {
    $repoRoot = Get-ExakitRepoRoot
    if (-not $repoRoot) { return }
    $skillsSrc = Join-Path $repoRoot "skills"
    if (-not (Test-Path $skillsSrc)) { return }
    $hasSkill = Get-ChildItem -Path $skillsSrc -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName "SKILL.md") }
    if (-not $hasSkill) { return }
    if (-not (Install-ExakitSkills)) {
        Warn2 "Skills install did not finish cleanly. Retry any time with: exakit skills-install"
    }
}

# Show-ExakitConnectionSummary - the CLOSING panel of an install: the four things
# somebody who just watched a setup finish actually reaches for, and the command
# that has the rest.
#
# Show-ExakitConnectionPanel below is the same information in full - eighteen
# rows - and it stays that way, because it is also what `exakit info` prints, and
# a reference screen is exactly where every path belongs. What an install should
# end with is not a reference screen. Twin of connection_summary in common.sh.
function Show-ExakitConnectionSummary {
    if (-not (Test-Path $script:ManifestPath)) { Warn2 "No installation found ($script:ManifestPath missing)"; return }
    # NO DATABASE, NO CONNECTION PANEL. A DSN printed after the database step
    # failed reads as "connect here" to an address nothing is listening on; the
    # soft-failure summary that follows says what is missing and how to finish.
    # Twin of the same gate in connection_summary.
    if (Test-ExakitSoftFailed -Component "runtime") { return }
    $dsn = Get-ExakitManifestValue "runtime.dsn"
    $user = Get-ExakitManifestValue "runtime.user"
    if (-not $dsn) { $dsn = "unknown" }
    if (-not $user) { $user = "sys" }
    Write-Host ""
    Start-ExakitPanel "Your local Exasol"
    Write-ExakitPanelLine ("{0,-13} {1}" -f "DSN", "$dsn   (admin $user, TLS self-signed)")
    Write-ExakitPanelLine ("{0,-13} {1}" -f "Passwords", (Get-ExakitTilde $script:CredsDir))
    if (Test-ExakitMarketplaceAddonInstalled "exasol-vscode") {
        Write-ExakitPanelLine ("{0,-13} {1}" -f "SQL client", "VS Code (Exasol extension), DBeaver or DbVisualizer")
    } else {
        Write-ExakitPanelLine ("{0,-13} {1}" -f "SQL client", "DBeaver or DbVisualizer")
    }
    # "|" where the shell twin has a middle dot. NOT drift: this file must stay
    # pure ASCII (tests/ps-encoding-guard.sh), because PowerShell 5.1 decodes a
    # BOM-less .ps1 with the system ANSI codepage and would render the dot as
    # mojibake. A twin audit that diffs the two strings will flag this line;
    # it is the encoding rule, deliberately.
    if ((Get-Command Test-ExakitVsAvailable -ErrorAction SilentlyContinue) -and (Test-ExakitVsAvailable)) {
        # Federation: shown where a source can be connected from here, the
        # same test as the data table's row (twin of connection_summary).
        Write-ExakitPanelLine ("{0,-13} {1}" -f "Federation", "exakit connect  |  exakit source")
    }
    Write-ExakitPanelLine ("{0,-13} {1}" -f "Everything", "exakit info  |  exakit guide")
    Complete-ExakitPanel
}

# connection_panel equivalent - printed at the end of setup and via `exakit info`.
function Show-ExakitConnectionPanel {
    if (-not (Test-Path $script:ManifestPath)) { Warn2 "No installation found ($script:ManifestPath missing)"; return }
    # Gathered behind the spinner, printed after it stops. `exakit info` showed
    # nothing at all until the whole panel was ready, which on a slow machine
    # reads as a hang - the same complaint status had before it was narrated.
    # The spinner draws nothing when output is redirected, so the install's use
    # of this panel and any piped run are unaffected.
    $panel = Invoke-ExakitWithSpinner -Label "Reading your connection details" -Body {
        [pscustomobject]@{
            type    = Get-ExakitManifestValue "runtime.type"
            dsn     = Get-ExakitManifestValue "runtime.dsn"
            user    = Get-ExakitManifestValue "runtime.user"
            pwFile  = Get-ExakitManifestValue "runtime.password_file"
            mcpUser = Get-ExakitManifestValue "components.mcp_server.connection.user"
            mcpPwf  = Get-ExakitManifestValue "components.mcp_server.connection.password_file"
            exapumpPath    = Get-ExakitManifestValue "components.exapump.path"
            exapumpProfile = Get-ExakitManifestValue "components.exapump.profile"
            mcpConfigs     = Get-ExakitManifestValue "components.mcp_server.configs"
            tlsFp          = Get-ExakitTlsFingerprint
        }
    }
    $type    = $panel.type
    $dsn     = $panel.dsn
    $user    = $panel.user
    $pwFile  = $panel.pwFile
    $mcpUser = $panel.mcpUser
    $mcpPwf  = $panel.mcpPwf
    $exapumpPath    = $panel.exapumpPath
    $exapumpProfile = $panel.exapumpProfile
    $mcpConfigs     = $panel.mcpConfigs

    Write-Host ""
    Start-ExakitPanel "Setup details"
    Write-ExakitPanelLine ("Runtime:      {0}" -f $(if ($type) { $type } else { 'unknown' }))
    Write-ExakitPanelLine ("DSN:          {0}" -f $(if ($dsn) { $dsn } else { 'unknown' }))
    Write-ExakitPanelLine ("Admin user:   {0}" -f $(if ($user) { $user } else { 'sys' }))
    # No "stored in": the path IS the answer, and those two words are what took
    # this panel past 80 columns on the shell side, where the box then breaks.
    # Twin of the same two rows in common.sh.
    if ($pwFile) { Write-ExakitPanelLine "Admin pass:   $(Get-ExakitTilde $pwFile)" }
    if ($mcpUser) { Write-ExakitPanelLine "MCP user:     $mcpUser" }
    if ($mcpPwf)  { Write-ExakitPanelLine "MCP pass:     $(Get-ExakitTilde $mcpPwf)" }
    # The pin, from the manifest only (no handshake: `exakit status` compares
    # it with the live certificate). The command has its own row, so the panel
    # stays inside 80 columns. Twin of the same rows in common.sh.
    if ($panel.tlsFp) {
        Write-ExakitPanelLine ("TLS:          enabled (self-signed certificate) {0} pinned" -f $script:UiMidDot)
        Write-ExakitPanelLine "              details: exakit tls-pin"
    } else {
        Write-ExakitPanelLine ("TLS:          enabled (self-signed certificate) {0} not pinned" -f $script:UiMidDot)
        Write-ExakitPanelLine "              pin it: exakit tls-pin --accept"
    }
    if ($exapumpPath) { Write-ExakitPanelLine "exapump:      $(Get-ExakitTilde $exapumpPath) (profile: $exapumpProfile)" }
    # Stdio MCP configs live inside each AI client's own config file, not in
    # the kit's mcp/ dir (that holds only pre-edit backups) - mirrors common.sh.
    if ($mcpConfigs) {
        Write-ExakitPanelLine "MCP configs:  in each AI client's config (list: exakit mcp-status)"
        Write-ExakitPanelLine "MCP backups:  $(Get-ExakitTilde $script:McpDir)"
    }
    # The skill set, from the manifest and the cached versions document. Twin
    # of the Skills row in connection_panel.
    $cpSkillsHave = Get-ExakitManifestValue "components.skills.version"
    $cpSkillsWant = Get-ExakitVersionsValue -Path "components.skills.version"
    if ($cpSkillsHave) {
        if ($cpSkillsWant -and ("$cpSkillsWant" -ne "$cpSkillsHave")) {
            Write-ExakitPanelLine "Skills:       $cpSkillsHave ($cpSkillsWant available: exakit update)"
        } else {
            Write-ExakitPanelLine "Skills:       $cpSkillsHave (list: exakit skills)"
        }
    }
    # The JSON form rides on the Manifest row rather than trailing the panel as
    # a sentence of its own: it is the same fact, and a reader who wants the
    # file usually wants the parseable version of it. "|" not the middot,
    # because every .ps1 but ui.ps1 stays pure ASCII.
    Write-ExakitPanelLine "Manifest:     $(Get-ExakitTilde $script:ManifestPath)   |  exakit info --json"
    Write-ExakitPanelLine "Logs:         $(Get-ExakitTilde $script:LogDir)"
    # The two downloads are always true: anyone can fetch them. The VS Code
    # extension is a marketplace add-on, so it is named only when it is actually
    # on this machine - otherwise the row would advertise a SQL client the reader
    # may not have, and on a machine without VS Code cannot get. It has to be
    # named somewhere, though: the "Add-ons:" row prints only while something is
    # still pending. Mirrors connection_panel in common.sh.
    if (Test-ExakitMarketplaceAddonInstalled "exasol-vscode") {
        Write-ExakitPanelLine "SQL client:   VS Code (Exasol extension), DBeaver or DbVisualizer"
    } else {
        Write-ExakitPanelLine "SQL client:   DBeaver or DbVisualizer"
    }
    # One line, only while something is still on offer: the marketplace is the
    # optional layer on top of a finished install, so this is where it is
    # discovered - never during the install itself. Mirrors connection_panel.
    # The guide row was missing from this panel entirely -- the shell twin has
    # carried it since the panel existed, so a Windows reader was never pointed
    # at `exakit guide` from the one screen that lists everything else.
    Write-ExakitPanelLine "Guide:        exakit guide"
    if (Test-ExakitMarketplaceHasPending) {
        Write-ExakitPanelLine "Add-ons:      optional tools (dashboards & more): exakit marketplace"
    }
    Complete-ExakitPanel
    Write-Host ""
}


# ===========================================================================
# Version resolution, update targets and autostart
# ===========================================================================
#
# THESE LIVE HERE, NOT IN THE CLI, AND THAT IS THE WHOLE POINT.
#
# The kit runs its PowerShell in two contexts:
#
#   the CLI      setup\exakit.ps1 - dot-sources this file, then the component
#                and add-on modules, then dispatches a command.
#   the INSTALL  setup\setup-windows.ps1 - dot-sources this file and
#                the same modules, and NEVER loads the CLI.
#
# Anything defined in the CLI is therefore invisible during an install. That
# asymmetry produced the same bug three times in one week, each time somewhere
# a first-time user was looking:
#
#   * Install-ExasolVscode / Install-DashServer called Get-ExakitComponentAvailable
#     and died with CommandNotFoundException the moment the closing marketplace
#     offer tried to install an add-on - every Windows add-on install failed.
#   * The marketplace table resolved the same function for its Version column
#     and printed "unknown" for every row on a fresh install.
#   * Invoke-ExakitMarketplaceApply could not register autostart at all, because
#     Register-ExakitAutostart was CLI-only, so a freshly installed service
#     add-on never joined the boot set.
#
# The shell side has none of this: common.sh holds these functions and every
# entry point sources it, so `exakit_component_available` is simply always in
# scope. This section is that same arrangement for PowerShell.
#
# tests/dry-run-matrix.sh has a `powershell(no_cli_only_leak)` guard that
# recomputes the leak set and fails if a function the shared layer or a module
# calls is defined only in the CLI. If you are reading this because that guard
# failed: move the function here rather than adding another
# `Get-Command ... -ErrorAction SilentlyContinue` guard around the call.
# ===========================================================================

# exakit_update_actual_target equivalent: "runtime" names whichever runtime is
# actually installed.
function Get-ExakitActualTarget {
    param([string]$Component)
    if ($Component -eq "runtime") {
        $type = Get-RuntimeType
        if ($type) { return $type }
    }
    return $Component
}

# The name prefix of every Startup entry the kit writes - the twin of
# EXAKIT_AUTOSTART_PREFIX in common.sh. The uninstall sweep finds orphaned
# entries by it, so it is defined once, here.
function Get-ExakitAutostartPrefix { return "com.exasol.exakit" }

function Get-ExakitAutostartEntryPath {
    param([Parameter(Mandatory)][string]$Id)
    return (Join-Path (Get-ExakitStartupDir) "$(Get-ExakitAutostartPrefix).$Id.cmd")
}

# Get-ExakitComponentAvailable - the version this kit would install NOW, under the
# policy in force. That is the promise the Tagged column makes, so each policy
# answers from the same place its install path would:
#   env override  the version the user asked for
#   manifest      versions.json
#   latest        a live upstream lookup
#   anything else the compiled-in *Fallback variable
# $null/"" means "cannot tell", which the table reports as unknown.
function Get-ExakitComponentAvailable {
    param([string]$Component)
    $override = Get-ExakitComponentEnvOverride $Component
    if ($override) { return $override }
    # A uv the USER installed, at or above the floor, is the version the kit
    # wants: it does not replace a tool it did not install (Update-ExakitUv
    # says so), so advertising the pinned release against it would park the
    # row on "update available" for good. Twin of the same rule in
    # exakit_component_available.
    if ($Component -eq "uv") {
        $uvReport = Get-ExakitUvReport
        if ($uvReport.Verdict -eq "ok" -and $uvReport.Path -ne (Get-ExakitUvKitBin)) { return $uvReport.Version }
    }
    # The MCP server - the launcher's, beside the database, the only one the
    # kit runs - is an image pinned by digest in this kit copy: its tag is the
    # only version an update can put there, whatever the policy. Twin of the
    # same rule in exakit_component_available.
    if ($Component -eq "mcp" -and (Get-Command Get-McpSidecarImageVersion -ErrorAction SilentlyContinue)) {
        return (Get-McpSidecarImageVersion)
    }
    if ($script:VersionPolicy -eq "latest") { return (Get-ExakitComponentLatest $Component) }
    if ($script:VersionPolicy -ne "manifest") { return (Get-ExakitComponentFallback $Component) }
    $block = Get-ExakitComponentBlock $Component
    if (-not $block) { return "" }
    $value = Get-ExakitVersionsValue -Path "$block.version"
    if ($value) { return $value }
    # A marketplace add-on can be newer than the published manifest (the kit
    # copy carrying it ships before the advertised set catches up): its
    # module's own fallback constant answers instead of "unknown" - the same
    # version the marketplace install would actually install.
    if (Get-ExakitMarketplaceAddon $Component) { return (Get-ExakitComponentFallback $Component) }
    # The skill set likewise: a document with no skills block advertises nothing
    # newer than what the kit copy carries - twin of the same rule in
    # exakit_component_available.
    if ($Component -eq "skills") { return (Get-ExakitComponentFallback "skills") }
    # And uv: the block arrived with kit 0.2.3, and a cached document on a
    # machine that has just updated can predate it. The pin the kit shipped
    # with is the answer then, not "unknown" - twin of exakit_component_available.
    if ($Component -eq "uv") { return (Get-ExakitComponentFallback "uv") }
    return ""
}

# Get-ExakitComponentBlock - where this Component lives in versions.json. One
# mapping serves version, severity, note and min_kit_version.
function Get-ExakitComponentBlock {
    param([string]$Component)
    switch ($Component) {
        "exakit" { return "kit" }
        "kit2" { return "kit2" }
        { $_ -in @("exapump", "uv", "mcp", "pyexasol", "personal", "skills") } { return "components.$Component" }
        "runtime" {
            if ((Get-RuntimeType) -eq "personal") { return "components.personal" }
            return $null
        }
        default {
            # Every marketplace add-on lives at components.<id> by convention.
            if (Get-ExakitMarketplaceAddon $Component) { return "components.$Component" }
            return $null
        }
    }
    return $null
}

function Get-ExakitComponentCurrent {
    param([string]$Component)
    switch ($Component) {
        "exakit" {
            # A swap finished by the deferred mover after the last command exited
            # is recorded now, before anything reads kit.version - that write is
            # the one the update itself deliberately did not make.
            Sync-ExakitDeferredKitUpdate
            # kit.version is written by the installer; the kit.source parse is the
            # fallback for installs made before that, and the kit copy's own
            # manifest is the last resort (kit.source is usually "<repo>@main",
            # which is a branch, not a version).
            $version = Get-ExakitManifestValue "kit.version"
            if ($version) { return $version }
            $src = Get-ExakitManifestValue "kit.source"
            if ($src -and $src.Contains("@") -and -not $src.EndsWith("@main")) { return ($src -split "@")[-1] }
            $bundled = Get-ExakitKitBundledVersion
            if ($bundled) { return $bundled }
            return "unknown"
        }
        "exapump" {
            # What is on disk wins over what was recorded: someone may have replaced
            # the binary by hand, and an update check must compare against the thing
            # that actually runs. Provably absent beats a stale record, so a missing
            # binary reports nothing and the table offers the reinstall.
            $bin = Get-ExakitManifestValue "components.exapump.path"
            if (-not $bin -or -not (Test-Path $bin)) {
                $found = Get-Command exapump -ErrorAction SilentlyContinue
                if ($found) { $bin = $found.Source } else { $bin = "" }
            }
            if (-not $bin -or -not (Test-Path $bin)) { return "" }
            $live = Get-ExakitProbedVersion -Command $bin -Arguments @("--version")
            if ($live) { return $live }
            return (Get-ExakitManifestValue "components.exapump.version")
        }
        "mcp" {
            # The image the launcher's MCP server runs, recorded when it served.
            # A record from before the sidecar (0.2.5 and older: clients on the
            # kit's own stdio uvx server) is not this server at all: no version,
            # so the update moves it over. It used to answer that record's
            # version, the same number as the pinned image, so the update called
            # it current and left every client on stdio. Twin of the mcp arm in
            # exakit_component_current. Nor is a move whose clients were not yet
            # pointed at the sidecar (a failed or interrupted update from such a
            # record): the update finishes it.
            if ((Get-ExakitManifestValue "components.mcp_server.backend") -ne "sidecar") { return "" }
            if ((Get-ExakitManifestValue "components.mcp_server.clients_move") -eq "pending") { return "" }
            return (Get-ExakitManifestValue "components.mcp_server.version")
        }
        "uv" {
            # The uv the kit would run, read from the binary itself: the first
            # one at or above the floor, else the old one it refuses (so the
            # table shows it against the tested version and offers the
            # update), else provably absent. Installs nothing. Twin of the
            # same arm in exakit_component_current.
            $report = Get-ExakitUvReport
            if ($report.Verdict -eq "none") { return "" }
            return $report.Version
        }
        "pyexasol" {
            $python = Get-ExakitManifestValue "components.pyexasol.python"
            if (-not $python -or -not (Test-Path $python)) {
                $python = Join-Path $script:ExakitHome "pyexasol-venv\Scripts\python.exe"
            }
            if (-not (Test-Path $python)) { return "" }
            $live = Get-ExakitProbedVersion -Command $python `
                -Arguments @("-c", "import pyexasol; print(pyexasol.__version__)") -Raw
            if ($live) { return $live }
            return (Get-ExakitManifestValue "components.pyexasol.version")
        }
        "skills" {
            # What the manifest recorded when the skills were placed. Nothing
            # recorded reads as "not installed", which makes `exakit update`
            # place them - a repair, not a lie. Twin of the same arm in
            # exakit_component_current.
            return (Get-ExakitManifestValue "components.skills.version")
        }
        "runtime" {
            if ((Get-RuntimeType) -eq "personal") { return (Get-ExakitComponentCurrent "personal") }
            return ""
        }
        # The launcher is a different axis from the runtime (see
        # exakit_installed_personal_version in common.sh): the record is the answer.
        "personal" {
            if ((Get-RuntimeType) -eq "personal") { return (Get-ExakitManifestValue "runtime.version") }
            return ""
        }
        default {
            # Marketplace add-ons: the module's own probe is the authority (it
            # asks the actual install and returns nothing for a provably absent
            # one, so a stale manifest record can never claim "installed").
            $addon = Get-ExakitMarketplaceAddon $Component
            if (-not $addon) { return "" }
            if (Get-Command $addon.VersionFn -ErrorAction SilentlyContinue) {
                $live = & $addon.VersionFn
                if ($live) { return $live }
                return ""
            }
            return (Get-ExakitManifestValue ("components." + ($Component -replace "-", "_") + ".version"))
        }
    }
}

# Get-ExakitComponentEnvOverride - the version the user asked for by hand, if any.
# Same precedence as the install path: an explicit EXAKIT_*_VERSION outranks
# the manifest and any upstream lookup, so
# `$env:EXAKIT_EXAPUMP_VERSION="0.11.2"; exakit update exapump` installs exactly
# that (still through the confirmation gate, and still verified - the digest chain
# falls back to the release API when the version is not the advertised one).
function Get-ExakitComponentEnvOverride {
    param([string]$Component)
    $component = $Component
    if ($component -eq "runtime") { $component = Get-RuntimeType }
    switch ($component) {
        "exapump" { return $env:EXAKIT_EXAPUMP_VERSION }
        "uv" { return $env:EXAKIT_UV_VERSION }
        "mcp" { return $env:EXAKIT_MCP_VERSION }
        "pyexasol" { return $env:EXAKIT_PYEXASOL_VERSION }
        "personal" { return $env:EXAKIT_PERSONAL_VERSION }
        default {
            # Marketplace add-ons name their override in the registry.
            $addon = Get-ExakitMarketplaceAddon $component
            if ($addon) { return [Environment]::GetEnvironmentVariable($addon.EnvVar) }
        }
    }
    return ""
}

# The last-known-good constant for a Component: what a no-network install picks.
function Get-ExakitComponentFallback {
    param([string]$Component)
    $component = $Component
    if ($component -eq "runtime") { $component = Get-RuntimeType }
    switch ($component) {
        "exapump" { return $script:ExapumpVersionFallback }
        "uv" { return $script:UvVersionFallback }
        "mcp" { return $script:McpVersionFallback }
        "pyexasol" { return $script:PyexasolVersionFallback }
        "personal" {
            # Guarded like the add-on constants: the module defines it, and this
            # file loads first.
            $pvar = Get-Variable -Scope Script -Name "PersonalVersionFallback" -ErrorAction SilentlyContinue
            if ($pvar) { return $pvar.Value }
            return ""
        }
        # The skill set has no constant either: the kit copy on disk says which
        # set it carries.
        "skills" { return (Get-ExakitSkillsLocalVersion) }
        # The kit's own version is not one of the constants: it comes from the copy
        # on disk, which is exactly what is installed.
        "exakit" { return (Get-ExakitKitBundledVersion) }
        default {
            # Marketplace defaults live in its catalog, including Python and
            # legacy rows, so an offline release has one fallback source.
            $addon = Get-ExakitMarketplaceAddon $component
            if ($addon) { return $addon.DefaultVersion }
        }
    }
    return ""
}

# Get-ExakitComponentLatest - the newest version upstream publishes. The
# implementation behind EXAKIT_VERSION_POLICY=latest; under the default manifest
# policy nothing calls it, which keeps `exakit version` off the network.
# Get-ExakitComponentLatestSource - twin of exakit_component_latest_source:
# "pinned" when the add-on answers its own "latest" through the registry's
# LatestFn (only a build the kit's packaging workflow has published and
# fingerprinted is installable - exasol-scheduler, json-tables), "upstream"
# when the answer is a live GitHub or PyPI lookup. The latest-policy screen
# used to credit every version to an upstream lookup, pinned ones included.
function Get-ExakitComponentLatestSource {
    param([string]$Component)
    $addon = Get-ExakitMarketplaceAddon $Component
    if ($addon -and $addon.PSObject.Properties["LatestFn"] -and $addon.LatestFn -and
        (Get-Command $addon.LatestFn -ErrorAction SilentlyContinue)) { return "pinned" }
    return "upstream"
}

# Get-ExakitPinnedAddons - twin of exakit_pinned_addons: the registered
# add-ons whose "latest" is pinned.
function Get-ExakitPinnedAddons {
    $ids = @()
    foreach ($addon in (Get-ExakitMarketplaceAddons)) {
        if ((Get-ExakitComponentLatestSource $addon.Id) -eq "pinned") { $ids += $addon.Id }
    }
    return $ids
}

# Get-ExakitPinnedLatestNote - twin of exakit_pinned_latest_note: the
# qualifier an "already current" line carries under
# EXAKIT_VERSION_POLICY=latest for a pinned add-on, "" otherwise - so the
# manifest-policy wording stays exactly as it was.
function Get-ExakitPinnedLatestNote {
    param([string]$Component)
    if ($script:VersionPolicy -ne "latest") { return "" }
    if ((Get-ExakitComponentLatestSource $Component) -ne "pinned") { return "" }
    return " - the build this kit pins"
}

function Get-ExakitComponentLatest {
    param([string]$Component)
    switch ($Component) {
        "exakit" { return (Get-ExakitLatestGithubRelease $script:KitRepo) }
        "exapump" { return (Get-ExakitLatestGithubRelease $script:ExapumpRepo) }
        # astral tags releases as plain numbers (0.13.6, no v); the helper
        # strips an optional v, so the answer has the same shape either way.
        "uv" { return (Get-ExakitLatestGithubRelease $script:UvRepo) }
        # The MCP server is the image this kit copy pins by digest: nothing newer
        # can run beside the database until a kit update pins it.
        "mcp" { if (Get-Command Get-McpSidecarImageVersion -ErrorAction SilentlyContinue) { return (Get-McpSidecarImageVersion) }; return (Get-ExakitVersionsPin -Path "components.mcp.version") }
        "pyexasol" { return (Get-ExakitLatestPypiVersion $script:PyexasolPackage) }
        "personal" { return (Get-ExakitLatestGithubRelease "exasol/exasol-personal") }
        "runtime" {
            if ((Get-RuntimeType) -eq "personal") { return (Get-ExakitComponentLatest "personal") }
            return ""
        }
        default {
            # Marketplace add-ons declare their upstream in versions.json:
            # repo -> a GitHub release, package -> PyPI. No per-add-on arm -
            # but an add-on whose "latest" is neither of those answers for
            # itself through the registry's LatestFn, exactly as the shell
            # half dispatches. json-tables and the scheduler are the case this
            # exists for: what is installable is what the kit's packaging
            # workflow has already built and published, a stricter thing than
            # what upstream tagged - without this, the Windows update check
            # answered nothing for both and could never see them.
            $addon = Get-ExakitMarketplaceAddon $Component
            if (-not $addon) { return "" }
            if ($addon.PSObject.Properties["LatestFn"] -and $addon.LatestFn -and
                (Get-Command $addon.LatestFn -ErrorAction SilentlyContinue)) {
                return ("" + (& $addon.LatestFn))
            }
            $repo = Get-ExakitVersionsValue -Path "components.$Component.repo"
            if ($repo) { return (Get-ExakitLatestGithubRelease $repo) }
            $package = Get-ExakitVersionsValue -Path "components.$Component.package"
            if ($package) { return (Get-ExakitLatestPypiVersion $package) }
            return ""
        }
    }
}

# normal | recommended | critical (absent means normal).
function Get-ExakitComponentSeverity {
    param([string]$Component)
    if (-not (Test-ExakitManifestMetadataApplies $Component)) { return "normal" }
    $block = Get-ExakitComponentBlock $Component
    if (-not $block) { return "normal" }
    $value = Get-ExakitVersionsValue -Path "$block.severity"
    if ($value -eq "recommended" -or $value -eq "critical") { return $value }
    return "normal"
}

# Get-ExakitProbedVersion - run a command that reports its own version and return
# just the version. -Raw when the output IS the version (a python one-liner);
# otherwise the first version-shaped token is taken out of a line like
# "exapump 0.11.2". Empty on any failure, so the caller can fall back to the record.
function Get-ExakitProbedVersion {
    param(
        [Parameter(Mandatory)][string]$Command,
        [string[]]$Arguments = @(),
        [switch]$Raw
    )
    $previous = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $out = (& $Command @Arguments 2>$null | Select-Object -First 1)
        if ($LASTEXITCODE -ne 0 -and -not $out) { return "" }
        $out = ("" + $out).Trim()
        if (-not $out) { return "" }
        if ($Raw) {
            if ($out -match '^[A-Za-z0-9._+-]+\z') { return $out }
            return ""
        }
        $match = [regex]::Match($out, '[0-9]+\.[0-9]+[0-9A-Za-z._+-]*')
        if ($match.Success) { return $match.Value }
        return ""
    } catch {
        return ""
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Get-ExakitStartupDir {
    if ($env:EXAKIT_STARTUP_DIR) { return $env:EXAKIT_STARTUP_DIR }
    # Guarded like every other env-based Join-Path: under the global Stop
    # preference a null APPDATA (stripped service environments) throws mid
    # `exakit autostart` instead of answering.
    $base = $env:APPDATA
    if (-not $base) { $base = Join-Path (Get-ExakitAgentHome) "AppData\Roaming" }
    return (Join-Path $base "Microsoft\Windows\Start Menu\Programs\Startup")
}

# Test-ExakitUpdateTarget <target> - whether Get-ExakitUpdateTargets would
# resolve it, without its Fail: the caller refuses bad input itself (exit 2)
# before any update runs. Twin of `exakit_update_targets ... || reject`.
function Test-ExakitUpdateTarget {
    param([string]$Target = "all")
    # uv is a target here as it is in Get-ExakitUpdateTargets and the shell
    # twin: the status remedy for a uv below the floor is `exakit update uv`,
    # and leaving it out refused that remedy as an unknown target.
    if ($Target -in @("all", "runtime", "database", "db", "personal", "exakit", "exapump", "uv", "mcp", "pyexasol", "skills", "kit2")) { return $true }
    return [bool](Get-ExakitMarketplaceAddon $Target)
}

function Get-ExakitUpdateTargets {
    param([string]$Target = "all")
    switch ($Target) {
        "all" {
            # Marketplace add-ons join the routine update set only once they
            # are installed: `exakit update all` must never install a tool the
            # user did not pick from `exakit marketplace`.
            # skills is a light component like exapump: the skill set has its own
            # version in versions.json and Update-ExakitSkills fetches a newer set
            # from the kit repository without a kit release.
            # uv sits before mcp because the MCP server runs through it: a uv
            # moved to the floor is what the refreshed client configs then
            # point at.
            $targets = @("exakit", "runtime", "exapump", "uv", "mcp", "pyexasol")
            # A kit copy that carries no skills\ at all has no skill set to keep
            # current, so it gets no row either.
            if (Get-ExakitSkillsDir) { $targets += "skills" }
            return @($targets + (Get-ExakitMarketplaceInstalledAddons))
        }
        { $_ -in @("runtime", "database", "db") } { return @("runtime") }
        { $_ -in @("personal", "exakit", "exapump", "uv", "mcp", "pyexasol", "skills", "kit2") } { return @($Target) }
        default {
            # Any registered marketplace add-on is a valid explicit target.
            if (Get-ExakitMarketplaceAddon $Target) { return @($Target) }
            Fail "Unknown update target: $Target"
        }
    }
}

function Get-RuntimeType { return (Get-ExakitManifestValue "runtime.type") }

# ---------------------------------------------------------------------------
# Services (twin of the exakit_service_* set in common.sh). Every service
# answers the same three questions - running, start, stop - and add-ons opt in
# through the registry (StatusFn/StartFn/StopFn/AutostartFn). Here, not in the
# CLI, because an add-on module stops and starts them around a restart.
# ---------------------------------------------------------------------------
function Get-ExakitServiceIds {
    $ids = @()
    if (Get-ExakitManifestValue "runtime.type") { $ids += "database" }
    foreach ($addonId in (Get-ExakitMarketplaceInstalledAddons)) {
        $addon = Get-ExakitMarketplaceAddon $addonId
        if ($addon -and $addon.PSObject.Properties["StatusFn"] -and
            (Get-Command $addon.StatusFn -ErrorAction SilentlyContinue)) { $ids += $addonId }
    }
    return $ids
}

function Get-ExakitServiceStatus {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq "database") {
        switch (Get-RuntimeType) {
            "personal" { return (Get-PersonalStatus) }
        }
        return "unknown"
    }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and (Get-Command $addon.StatusFn -ErrorAction SilentlyContinue)) { return (& $addon.StatusFn) }
    return "unknown"
}

# Get-ExakitServiceUrl - the address a service is reachable at, or "" when it
# has none. Optional registry hook (UrlFn), resolved the same generic way as
# StatusFn/StartFn, so a future add-on gets a `urls` row with no wiring here.
# Twin of the `url` convention hook that cmd_status resolves via _exakit_addon_fn.
function Get-ExakitServiceUrl {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq "database") { return "" }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and $addon.PSObject.Properties["UrlFn"] -and
        (Get-Command $addon.UrlFn -ErrorAction SilentlyContinue)) {
        try { return "$(& $addon.UrlFn)" } catch { return "" }
    }
    return ""
}

function Start-ExakitService {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq "database") { Confirm-ExakitRuntimeRunning -Deploy; return }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and $addon.PSObject.Properties["StartFn"] -and
        (Get-Command $addon.StartFn -ErrorAction SilentlyContinue)) { [void](& $addon.StartFn) }
}

function Stop-ExakitService {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq "database") {
        switch (Get-RuntimeType) {
            "personal" { Stop-Personal }
        }
        return
    }
    $addon = Get-ExakitMarketplaceAddon $Id
    if ($addon -and $addon.PSObject.Properties["StopFn"] -and
        (Get-Command $addon.StopFn -ErrorAction SilentlyContinue)) { [void](& $addon.StopFn) }
}

# The recorded runtime types that belong to a kit OLDER than this one: a
# database in a container, which this kit neither deploys nor drives.
$script:LegacyRuntimeTypes = @("nano")

# Test-ExakitLegacyRuntimeRecorded - true when this machine's installation was
# made by an older kit whose database is a container.
#
# It lives HERE, not in legacy-crossing.ps1, because the CLI has to be able to
# ask it: `exakit status` on such a machine would otherwise print
# "nano - not installed", which reads as a broken install rather than one that
# predates the removal of the container runtime. The crossing module reads the
# same answer from the same place, so the installer and the CLI can never
# disagree about what this machine is.
# Twin of exakit_legacy_runtime_recorded in setup/lib/common.sh.
function Test-ExakitLegacyRuntimeRecorded {
    $type = Get-ExakitManifestValue "runtime.type"
    if (-not $type) { return $false }
    return ($script:LegacyRuntimeTypes -contains $type)
}

# The one sentence a legacy install needs, and the command that moves it
# across. Silent on every other machine, so callers do not have to guard it.
function Show-ExakitLegacyRuntimeNotice {
    if (-not (Test-ExakitLegacyRuntimeRecorded)) { return }
    Warn2 "This installation's database runs in a container, which this kit no longer manages."
    Info "Re-run the installer to move across - it asks whether to bring your data with you, and deletes nothing either way:"
    Info "  $(Get-ExakitInstallCommand)"
}

# Get-ExakitAutostartCommand - the command line a Startup entry runs for a
# service, or $null when the service has none. Shared by the writer and by
# Update-ExakitAutostartEntries, so the two cannot disagree.
function Get-ExakitAutostartCommand {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -eq "database") {
        switch (Get-RuntimeType) {
            "personal" {
                # No daemon honours a restart policy here, so the Startup entry
                # starts the deployment - the same shape the sh side registers
                # through the platform supervisor.
                #
                # THE KIT'S OWN START, NOT THE LAUNCHER'S. The entry used to run
                # `exasol.exe start`, which brings the database up and nothing
                # else - and every start rebuilds the language containers with
                # empty DNS files, which only the kit's start repairs
                # (Repair-PersonalSlcDns). After each sign-in every virtual
                # schema on a host name failed with an unknown host until
                # someone ran exakit start by hand. `exakit start database` is
                # the launcher start and the repair as one step, and starts the
                # database alone, as the old entry did. The kit copy's script
                # through powershell, as exakit.cmd runs it: `start` hands a
                # .cmd to `cmd /K`, which would leave a console open all day.
                $kitScript = Join-Path $script:ExakitHome "kit\setup\exakit.ps1"
                return ('powershell -NoProfile -ExecutionPolicy Bypass -File "' + $kitScript + '" start database')
            }
            default { return $null }
        }
    }
    $addon = Get-ExakitMarketplaceAddon $Id
    if (-not ($addon -and $addon.PSObject.Properties["AutostartFn"] -and
              (Get-Command $addon.AutostartFn -ErrorAction SilentlyContinue))) { return $null }
    # The add-on's hook answers its argv, one item per line (service.py
    # autostart-command): Dash Server has five, the Scheduler one. One command
    # line, each item quoted as the add-on's own writer quotes it.
    $argv = @(& $addon.AutostartFn | Where-Object { "$_" })
    if ($argv.Count -eq 0) { return $null }
    return (ConvertTo-ExakitCmdLine $argv)
}

# ConvertTo-ExakitCmdLine - argv as one .cmd line. Every item quoted, so a
# space, & ^ | < > or parentheses in a path stay text, and % doubled, because
# cmd expands %NAME% inside quotes too. Twin of cmd_quote in
# marketplace/runtime.py, so both writers put the same line on disk.
function ConvertTo-ExakitCmdLine {
    param([object[]]$Argv)
    return ((@($Argv) | ForEach-Object { '"' + ("$_" -replace '"', '""' -replace '%', '%%') + '"' }) -join ' ')
}

# Get-ExakitAutostartEntryText - the Startup entry's whole text for a command:
# a finished command line (a string), or an argv (an array), quoted here.
function Get-ExakitAutostartEntryText {
    param([Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)][object]$Command)
    if ($Command -is [array]) { $Command = ConvertTo-ExakitCmdLine $Command }
    $lines = @(
        "@echo off",
        "rem Starts $Id at login - written by the Exasol Personal Local Starter Kit.",
        "rem Turn it off with: exakit autostart",
        "start `"`" /min $Command"
    )
    return (($lines -join "`r`n") + "`r`n")
}

function Register-ExakitAutostart {
    param([Parameter(Mandatory)][string]$Id)
    $command = Get-ExakitAutostartCommand -Id $Id
    if (-not $command) { return $false }
    $dir = Get-ExakitStartupDir
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $entry = Get-ExakitAutostartEntryPath -Id $Id
    Write-ExakitCmdFile -Path $entry -Text (Get-ExakitAutostartEntryText -Id $Id -Command $command)
    # Twin of the same silence in common.sh: the entry path is not actionable,
    # and per-service it said the same fact once per service.
    Write-ExakitLog "OK" "$Id starts at login ($entry)"
    return $true
}

# Update-ExakitAutostartEntries - rewrite every Startup entry an earlier kit
# wrote with a command this kit no longer runs. `exakit update` calls it: the
# database entry of every kit before 0.3.0 runs the bare launcher, which skips
# the DNS repair of the kit's start. Only an entry that exists is touched (one
# the user turned off stays off), and writing it starts nothing. Twin of
# exakit_autostart_refresh in common.sh.
function Update-ExakitAutostartEntries {
    foreach ($id in @(Get-ExakitServiceIds)) {
        # One service failing (an add-on whose hook throws) must not leave every
        # later entry stale: it is logged, told, and the walk goes on.
        try {
            $entry = Get-ExakitAutostartEntryPath -Id $id
            if (-not (Test-Path -LiteralPath $entry)) { continue }
            $command = Get-ExakitAutostartCommand -Id $id
            if (-not $command) { continue }
            # The text as Write-ExakitCmdFile puts it on disk: the profile dir
            # written as %USERPROFILE%.
            $want = Get-ExakitAutostartEntryText -Id $id -Command $command
            $profileDir = "$env:USERPROFILE".TrimEnd([char]92)
            if ($profileDir) {
                $want = [regex]::Replace($want, [regex]::Escape($profileDir + [string][char]92), "%USERPROFILE%\", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            }
            $have = ""
            try { $have = [System.IO.File]::ReadAllText($entry) } catch { $have = "" }
            # Only the line that runs counts: an add-on's install writes the
            # same line without the rem lines (marketplace/integration.py).
            $runLine = '(?m)^start "" /min .*$'
            if ([regex]::Match($have, $runLine).Value.TrimEnd() -ceq [regex]::Match($want, $runLine).Value.TrimEnd()) { continue }
            if (Register-ExakitAutostart -Id $id) {
                Write-ExakitLog "OK" "$id boot entry updated to this kit's start command"
                continue
            }
        } catch {
            Write-ExakitLog "WARN" "${id}: Startup entry refresh failed: $_"
        }
        Warn2 "${id}: the automatic-start entry could not be updated - turn it off and on again with: exakit autostart"
    }
}

# True for changes that stop the database. Intrinsic to the Component, so it
# lives in code rather than in the manifest.
function Test-ExakitComponentHeavy {
    param([string]$Component)
    return ($Component -in @("runtime", "personal"))
}

# The severity, note and min_kit_version below describe the ADVERTISED set. Under
# `latest` policy the versions on offer come from upstream instead, so pairing
# them with the maintainers' commentary would be actively misleading ("0.12.0 is
# the tested build" next to an available 9.9.9). Report nothing there.
function Test-ExakitManifestMetadataApplies {
    param([string]$Component)
    if ($script:VersionPolicy -ne "manifest") { return $false }
    return (-not (Get-ExakitComponentEnvOverride $Component))
}

function Test-ExakitVersionNewer {
    param([string]$Latest, [string]$Current)
    if (-not $Latest -or -not $Current -or $Latest -eq $Current) { return $false }
    $lk = [regex]::Replace($Latest.TrimStart("v"), '\d+', { param($m) $m.Value.PadLeft(12, '0') })
    $ck = [regex]::Replace($Current.TrimStart("v"), '\d+', { param($m) $m.Value.PadLeft(12, '0') })
    return ([string]::CompareOrdinal($lk, $ck) -gt 0)
}

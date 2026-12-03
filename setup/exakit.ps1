# exakit.ps1 - lifecycle helper for the Exasol Personal Local Starter Kit
# (Windows / PowerShell path). Mirrors setup/exakit function-for-function.
#
# usage: exakit <command> [args]
#
#   preflight            check this machine's requirements, install nothing
#   status                show what is installed and whether it is healthy
#   version               kit source, install date, and every component's
#                         installed version beside the advertised one
#   update [what] [-Yes]  apply the advertised versions without deleting database
#                         data. A runtime change stops the database, updates it
#                         and starts it again with no question.
#                         EXAKIT_CONFIRM_RUNTIME_UPDATE=0 keeps it back, and so
#                         does -Json without -Yes
#   info [--json]         print the connection details panel; --json prints the
#                         install record (manifest.json) plus the state keys
#                         installed / status / remedy / skills, nothing else
#   guide                 friendly walkthrough: connect AI clients (MCP), SQL
#                         clients (DBeaver, DbVisualizer), and Python (pyexasol)
#   start [<service>]     start the local database and every add-on service,
#                         or one of them by id
#   stop [<service>]      stop them again, or one of them by id
#   autostart             whether everything comes back after a restart; shows
#                         the current state and asks whether to change it
#   data-load [-Force] [<path>|<dataset>]
#                         open focused data loading options; a file path loads that
#                         file, a FOLDER path bulk-loads every CSV/Parquet file in
#                         it (one table each); -Force drops and rebuilds bundled datasets
#   migrate docker-nano [--container NAME] [--engine docker|podman]
#                         [--dsn HOST:PORT] [--user USER] [--password-file PATH]
#                         [--yes] [--json]
#                         copy the tables of an older kit's container database
#                         (Exasol Nano in Docker or Podman) into this database;
#                         the kit's own sample data is left out and the
#                         container is never removed
#   sql '<statement>' [--file PATH] [--write] [--json]
#                         run one SQL statement and translate the error into a
#                         remedy; reads only unless --write. Uses the ADMIN
#                         connection (the read-only boundary is the MCP user)
#   tls-pin [--accept [--yes]] [--json]
#                         the database's pinned TLS certificate against the
#                         one its port serves now; --accept records the live
#                         one after a confirmation (a redeploy made outside the
#                         kit), --yes answers it for a script, and the clients
#                         that hold the pin are rewritten
#   repair-runtime [--yes] [--json]
#                         rebuild the database from empty when it will not
#                         start. DESTROYS every table in it; the bundled sample
#                         datasets are reloaded afterwards, anything you loaded
#                         is not. Declining exits 5 and changes nothing
#   mcp-setup             permanently configure MCP in supported AI clients
#   mcp-doctor [clients]  check MCP config, connectivity, and managed state
#   mcp-status [clients]  show managed MCP state for the supported AI clients
#   mcp-remove <client> [<client>...]
#                         take the kit's managed MCP entries out of the named
#                         clients and forget them, so mcp-doctor stops
#                         reporting a client that is no longer on this machine
#   skills [--json]       list the kit's AI skills and whether each one has
#                         reached the agents' discovery folders
#   skills-install        install the kit's AI skills for CLI agents
#                         (~\.claude\skills, ~\.agents\skills)
#   marketplace           browse optional add-ons (dash-server, ...) and install
#                         the ones you select; installed add-ons then update
#                         through `exakit update` like every other component
#   persona               list | show <id> | plan [<id>] | add <id>: a named set of
#                         datasets, AI clients and add-ons (general, ...);
#                         add joins the ones this kit has and brings theirs in
#   upgrade-kit2          add the Kit 2 trust assets (bash paths only for now)
#   rollback-kit2         remove what upgrade-kit2 added (bash paths only for now)
#   uninstall [<addon-id>] [-Yes] [-DryRun]
#                         with no add-on id: remove EVERYTHING the kit
#                         installed - database + all data, MCP client configs,
#                         skills, exapump, the kit home and the CLI binaries.
#                         Name a marketplace add-on to remove just that one
#                         (its service, binary and credential; user content
#                         such as dash-server dashboards is kept).
#                         -DryRun previews; -Yes skips the typed confirmation
#   whats-new [version]   what changed in this kit version
#   logs [target]         every log the kit can show; no target lists them
#                         (-f follows, --lines N, --path prints the path)
#   catalog [search]      browse/search every exakit, exapump & exasol command
#   help                  this text
#
# Installed to %USERPROFILE%\.local\bin by setup-windows.ps1; also
# runs straight from a repo checkout (setup\exakit.ps1).

# THE TWO PARAMETERS HAVE NAMES NO OPTION CAN SPELL. The binder takes any prefix
# of a parameter's name, before the script runs: with -Command and -RestArgs
# here, `exakit exasol -c` ended in "Missing an argument for parameter
# 'Command'" and `-c uninstall` became the kit's own command (Windows PowerShell
# 5.1 and pwsh alike). Nothing is ever given to them by name.
param(
    [Parameter(Position = 0)][string]${!Command} = "help",
    [Parameter(Position = 1, ValueFromRemainingArguments)][string[]]${!RestArgs} = @()
)
[string]$Command = ${!Command}
[string[]]$RestArgs = @(${!RestArgs})

$ErrorActionPreference = "Stop"

# `exakit exasol <args>` HANDS ITS ARGUMENTS TO THE LAUNCHER EXACTLY AS TYPED,
# and the param block above cannot: it takes -d for -Debug and -v for -Verbose,
# refuses -o and -i as ambiguous, and splits --x=C:\y at the
# colon. So they are read from the line itself, before anything reads $Command:
#   - exakit.cmd puts the whole line in EXAKIT_EXASOL_LINE and passes only the
#     word exasol (Get-ExakitCmdShimContent)
#   - started as `powershell -File exakit.ps1 exasol ...` (an older exakit.cmd,
#     an agent), the process's own argument list has them unbound
#   - run inside a PowerShell session there is neither: a line the binder took
#     something from is refused, never run as something else
# Split-ExakitCommandLine <line> - a Windows command line as its arguments, by
# the rules programs there use (quotes, and backslashes before a quote).
function Split-ExakitCommandLine {
    param([AllowEmptyString()][string]$Line)
    $out = New-Object System.Collections.Generic.List[string]
    $n = $Line.Length
    $i = 0
    while ($i -lt $n) {
        while ($i -lt $n -and ($Line[$i] -eq ' ' -or $Line[$i] -eq "`t")) { $i++ }
        if ($i -ge $n) { break }
        $word = New-Object System.Text.StringBuilder
        $quoted = $false
        while ($i -lt $n) {
            $c = $Line[$i]
            if (-not $quoted -and ($c -eq ' ' -or $c -eq "`t")) { break }
            if ($c -eq '\') {
                $slashes = 0
                while ($i -lt $n -and $Line[$i] -eq '\') { $slashes++; $i++ }
                if ($i -lt $n -and $Line[$i] -eq '"') {
                    [void]$word.Append('\', [int][math]::Floor($slashes / 2))
                    if ($slashes % 2) { [void]$word.Append('"'); $i++ }
                } else { [void]$word.Append('\', $slashes) }
                continue
            }
            if ($c -eq '"') {
                if ($quoted -and $i + 1 -lt $n -and $Line[$i + 1] -eq '"') { [void]$word.Append('"'); $i += 2; continue }
                $quoted = -not $quoted
                $i++
                continue
            }
            [void]$word.Append($c)
            $i++
        }
        $out.Add($word.ToString())
    }
    return ,$out.ToArray()
}
$exasolArgs = $null
$exasolLine = "" + $env:EXAKIT_EXASOL_LINE
Remove-Item -LiteralPath Env:EXAKIT_EXASOL_LINE -ErrorAction SilentlyContinue
if ($exasolLine -and $Command -eq "exasol" -and @($RestArgs).Count -eq 0) {
    $exasolWords = Split-ExakitCommandLine $exasolLine
    if ($exasolWords.Count -gt 0 -and $exasolWords[0] -eq "exasol") { $exasolArgs = @($exasolWords | Select-Object -Skip 1) }
} elseif (-not $MyInvocation.PSCommandPath) {
    $exasolWords = @([Environment]::GetCommandLineArgs())
    for ($at = 1; $at -lt $exasolWords.Count - 1; $at++) {
        $here = ""
        try { $here = [System.IO.Path]::GetFullPath($exasolWords[$at]) } catch { continue }
        if ($here -ne [System.IO.Path]::GetFullPath($PSCommandPath)) { continue }
        # This script is what the process runs: right after -File, or first.
        if ($at -gt 1 -and $exasolWords[$at - 1] -notmatch '^[-/]f(i(l(e)?)?)?$') { break }
        if ($exasolWords[$at + 1] -eq "exasol") { $exasolArgs = @($exasolWords | Select-Object -Skip ($at + 2)) }
        break
    }
}
if ($null -ne $exasolArgs) {
    $Command = "exasol"
    $RestArgs = [string[]]@($exasolArgs)
    # What the binder took (-d as -Debug, -v as -Verbose, -w as -WarningAction)
    # set these for the whole script: the launcher has the arguments, and the
    # kit's own output stays as it is.
    $DebugPreference = "SilentlyContinue"
    $VerbosePreference = "SilentlyContinue"
    $InformationPreference = "SilentlyContinue"
    $WarningPreference = "Continue"
    $ErrorActionPreference = "Stop"
} elseif ($Command -eq "exasol" -and
          (@($PSBoundParameters.Keys | Where-Object { @("!Command", "!RestArgs") -notcontains $_ }).Count -gt 0 -or
           @($RestArgs | Where-Object { "$_" -like "-*:" }).Count -gt 0)) {
    [Console]::Error.WriteLine("exakit exasol: run it as the exakit command, so the launcher gets its arguments exactly as typed.")
    exit 2
}

# Set by the machine-readable paths (`info --json`) so the update notice at the
# bottom of the dispatcher stays off stdout and the output remains parseable.
$script:JsonOutput = $false
# An exit code a command decided on but must not exit with yet - the update
# notice at the bottom of the dispatcher still has to print. 0 means "nothing
# pending"; see the `info` arm.
$script:PendingExitCode = 0

# --- locate the kit's lib directory -----------------------------------------
$scriptDir = Split-Path -Parent $PSCommandPath
if (Test-Path (Join-Path $scriptDir "lib\exakit-common.ps1")) {
    $libDir = Join-Path $scriptDir "lib"
} else {
    $fallbackHome = if ($env:EXAKIT_HOME) { $env:EXAKIT_HOME } else { Join-Path $HOME ".exasol-starter-kit" }
    $fallbackLib = Join-Path $fallbackHome "kit\setup\lib"
    if (Test-Path (Join-Path $fallbackLib "exakit-common.ps1")) {
        $libDir = $fallbackLib
    } else {
        Write-Host "exakit: cannot find the kit library (looked in $scriptDir\lib and $fallbackHome\kit)" -ForegroundColor Red
        exit 1
    }
}

# Discovery reads shipped documents and must not create an installation merely
# by importing common helpers. SQL arguments are text, so do not scan them.
$script:ExakitReadOnlyHelp = (@('help','catalog','--help','-h','-?') -contains $Command) -or
    ($Command -ne 'sql' -and $Command -ne 'exasol' -and ($RestArgs -contains '--help' -or $RestArgs -contains '-h')) -or
    ($Command -eq 'uninstall' -and ($RestArgs -contains '-DryRun' -or $RestArgs -contains '--dry-run' -or $RestArgs -contains '-n'))
$script:ExakitReadOnlyQuery = $Command -in @('status','version','info','mcp-status','mcp-doctor','skills','catalog','logs','help','whats-new','--help','-h','-?')

# DRAW FIRST, LOAD SECOND. Loading the libraries below takes seconds before any
# command can print (most of it ui.ps1's Add-Type, which compiles C#, then the
# marketplace hooks' Python), and a console that shows nothing that long reads
# as a hang. So a spinner of its own goes up first and is erased before the
# command's first line. It cannot be ui.ps1's spinner: loading ui.ps1 IS the
# slow part, and whether the console takes escape codes is not known until it
# has run, so this one writes a carriage return and plain text only. A console
# only: redirected output, --json, NO_COLOR and EXAKIT_NO_FANCY draw nothing.
$script:ExakitBootSpin = $null
function Stop-ExakitBootSpinner {
    $boot = $script:ExakitBootSpin
    if ($null -eq $boot) { return }
    $script:ExakitBootSpin = $null
    try { $boot.Flag.Run = $false; $boot.Ps.Stop(); $boot.Ps.Dispose(); $boot.Rs.Close(); $boot.Rs.Dispose() } catch { }
    try {
        $width = 40
        # A width the console does not report (0 on a bare pty) keeps the 40.
        try { $cols = [Console]::BufferWidth; if ($cols -gt 1) { $width = [Math]::Min(40, $cols - 1) } } catch { }
        [Console]::Write("`r" + (" " * $width) + "`r")
        [Console]::CursorVisible = $true
    } catch { }
}
try {
    $bootJson = (@($RestArgs) -contains '--json') -or (@($RestArgs) -contains '-j') -or (@($RestArgs) -contains '-Json')
    if ($Host.Name -eq 'ConsoleHost' -and -not [Console]::IsOutputRedirected -and -not $bootJson -and
        -not $env:NO_COLOR -and $env:EXAKIT_NO_FANCY -ne '1') {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
        $bootFlag = [hashtable]::Synchronized(@{ Run = $true })
        # An EMPTY session: no cmdlets to load, so the spinner's thread takes no
        # time from the loading it is covering (it calls .NET only).
        $bootIss = [System.Management.Automation.Runspaces.InitialSessionState]::Create()
        $bootIss.LanguageMode = 'FullLanguage'
        $bootRs = [runspacefactory]::CreateRunspace($bootIss)
        $bootRs.Open()
        $bootRs.SessionStateProxy.SetVariable('flag', $bootFlag)
        $bootPs = [powershell]::Create()
        $bootPs.Runspace = $bootRs
        [void]$bootPs.AddScript({
            # The frames every exakit spinner draws (ui.ps1), as code points:
            # this file stays ASCII.
            $frames = @(0x280B, 0x2819, 0x2839, 0x2838, 0x283C, 0x2834, 0x2826, 0x2827, 0x2807, 0x280F)
            $t0 = [DateTime]::UtcNow
            $i = 0
            while ($flag.Run) {
                $el = [int]([DateTime]::UtcNow - $t0).TotalSeconds
                [Console]::Write("`r  " + [char]$frames[$i] + " Starting exakit (" + $el + "s)")
                $i = ($i + 1) % 10
                [System.Threading.Thread]::Sleep(90)
            }
        })
        try { [Console]::CursorVisible = $false } catch { }
        [void]$bootPs.BeginInvoke()
        $script:ExakitBootSpin = @{ Flag = $bootFlag; Ps = $bootPs; Rs = $bootRs }
    }
} catch { Stop-ExakitBootSpinner }

. (Join-Path $libDir "exakit-common.ps1")
# The settings-file note prints here; it gets a line of its own.
if ($script:ExakitEnvFileRefused) { Stop-ExakitBootSpinner }
if (Get-Command Write-ExakitEnvFileNote -ErrorAction SilentlyContinue) { Write-ExakitEnvFileNote }
# `exakit connect` at a console waits seconds for its connector menu (the
# libraries below, the engine's catalog with this computer's public IP, the
# database clock): a spinner says so from here, and the menu replaces it
# (Start-ExakitVsWait). Not with --json, --yes, --dry-run or --help, and not
# off a console. Twin of the same block in setup/exakit.
if ($Command -eq 'connect' -and $script:UiFancy -and (Test-Path $script:ManifestPath) -and (Test-ExakitInteractive)) {
    $quietConnect = $false
    foreach ($a in @('--json', '-j', '--yes', '-y', '--dry-run', '-n', '--help', '-h')) { if ($RestArgs -contains $a) { $quietConnect = $true } }
    $outRedirected = $true
    try { $outRedirected = [Console]::IsOutputRedirected } catch { }
    # The boot spinner hands the line over first: two animators on one line
    # wrote "Starting exakit (2s)" over "Loading the source list (2s)" (it
    # clears nothing after its text), leaving "Starting exakit (2s)ist (2s)".
    if (-not $quietConnect -and -not $outRedirected) {
        Stop-ExakitBootSpinner
        Start-ExakitSpinner "Loading the source list"
    }
}
. (Join-Path $libDir "runtime-personal.ps1")
. (Join-Path $libDir "exapump.ps1")
# The crossing module: `exakit migrate docker-nano` is its after-the-install
# road, and `exakit status` reads what it remembered about the old database.
if (Test-Path (Join-Path $libDir "legacy-crossing.ps1")) { . (Join-Path $libDir "legacy-crossing.ps1") }
. (Join-Path $libDir "mcp.ps1")
# pyexasol is an update target of its own (and its own repair command), so the
# CLI needs the module even though it takes no part in the runtime commands.
. (Join-Path $libDir "pyexasol.ps1")
# Core setup tasks: `exakit update` compares the kit's task list with this
# machine and reruns the installer once when one is pending.
if (Test-Path (Join-Path $libDir "core-setup.ps1")) { . (Join-Path $libDir "core-setup.ps1") }
# `exakit connect` and `exakit source`: external sources as virtual schemas.
if (Test-Path (Join-Path $libDir "virtual-schemas.ps1")) { . (Join-Path $libDir "virtual-schemas.ps1") }
if (Test-Path (Join-Path $libDir "persona.ps1")) { . (Join-Path $libDir "persona.ps1") }
# Load add-on hooks from the Python catalog.
if (Test-Path (Join-Path $libDir "help.ps1")) { . (Join-Path $libDir "help.ps1") }
Initialize-ExakitMarketplacePythonHooks
$env:EXAKIT_MARKETPLACE_PYTHON_APPLY = '1'
# Loaded: the command draws from here on.
Stop-ExakitBootSpinner


# Assert-ExakitInstalled [-Json] - the install gate every command runs first.
# Twin of _require_install, INCLUDING THE EXIT CODES: 4 when there is no
# install record and 3 when there is one with no runtime yet, the same pair
# every state query answers with. A bare Fail exited 1, a code the contract
# does not document at all, and left stdout empty on the -Json path.
function Assert-ExakitInstalled {
    param([switch]$Json)
    if (-not (Test-Path $script:ManifestPath)) {
        if ($Json) {
            Write-Output ([pscustomobject]@{
                ok = $false; installed = $false; status = "not installed"
                manifest = $script:ManifestPath; reason = "no install record"
                error = "no installation found"; remedy = (Get-ExakitInstallCommand)
            } | ConvertTo-Json -Compress)
        } else {
            Write-Host "No installation found. Run the installer first: $(Get-ExakitInstallCommand)"
        }
        exit 4
    }
    if (-not (Get-RuntimeType)) {
        # `status --json` answers installed: true / "no database" / exit 3 for
        # this same machine state; two state queries may not disagree on it.
        if ($Json) {
            Write-Output ([pscustomobject]@{
                ok = $false; installed = $true; status = "no database"
                error = "no runtime recorded in the manifest yet"
                remedy = (Get-ExakitInstallCommand)
                remedy_hint = "the installer resumes at the unfinished step"
            } | ConvertTo-Json -Compress)
        } else {
            Write-Host "No runtime recorded in the manifest yet - re-run the installer, it resumes at the unfinished step: $(Get-ExakitInstallCommand)"
        }
        exit 3
    }
}

# Get-ExakitLoadedDatasets - the bundled datasets that are loaded. Twin of
# exakit_loaded_datasets.
#
# THE DATABASE IS ASKED FIRST. The manifest alone reported three loaded datasets
# against a database with zero schemas after a destroy+redeploy - the worst
# possible answer for an agent rebuilding its bearings after a context reset,
# because it sends it straight into "object not found" with the real cause
# recorded nowhere. Get-ExakitVerifiedDatasets checks the marker tables and heals
# the flags; it lives in exapump.ps1, which the CLI loads conditionally, and it
# returns $null when the database is unreachable. Either way the manifest read
# below is the fallback, never the first answer.
function Get-ExakitLoadedDatasets {
    # Which source answered: "database" when the marker tables were checked,
    # "manifest" when the database could not be reached and the record stood in.
    # status --json carries it as datasets_source, so a list answered off the
    # manifest while the database is down is not mistaken for a verified one.
    $script:ExakitDatasetsSource = "manifest"
    if (Get-Command Get-ExakitVerifiedDatasets -ErrorAction SilentlyContinue) {
        $limit = 20
        if ($env:EXAKIT_STATUS_SQL_TIMEOUT -match '^[0-9]+$') { $limit = [int]$env:EXAKIT_STATUS_SQL_TIMEOUT }
        $verified = Get-ExakitVerifiedDatasets -TimeoutSeconds $limit
        if ($null -ne $verified) { $script:ExakitDatasetsSource = "database"; return @($verified) }
    }
    $datasets = Get-ExakitManifestValue "data.datasets"
    if (-not $datasets) { return @() }
    $loaded = @()
    foreach ($property in $datasets.PSObject.Properties) {
        if ($property.Value -and $property.Value.loaded) { $loaded += $property.Name }
    }
    return ($loaded | Sort-Object)
}

# Invoke-CmdStatus [-Json] - what is installed and whether it is up. Twin of
# cmd_status, including THE EXIT CODE CONTRACT (agents branch on it, not on
# prose): 0 running, 3 installed but not running, 4 not installed.

# Get-ExakitPlatformName - the `platform` AGENTS.md tells agents to branch on before
# running a remedy: windows here (macos or linux when this CLI runs under pwsh for
# development). wsl_version, its partner, is always null on this side. Twin of
# _exakit_platform_json_fields (audit WIN-02, AGT-10).
function Get-ExakitPlatformName {
    if ([System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT) { return "windows" }
    if ($IsMacOS) { return "macos" }
    return "linux"
}

# Write-ExakitNotInstalledAnswer [-Json] - the not-installed answer for a STATE
# QUERY, and it exits 4. Twin of _not_installed_answer. A bare Fail here fails
# an agent twice over: it exits 1 where the documented contract says 4, and it
# leaves stdout empty, so a caller piping -Json into a parser gets a decode
# error on precisely the path where structured signal decides the next action.
function Write-ExakitNotInstalledAnswer {
    param([switch]$Json)
    if ($Json) {
        Write-Output ([pscustomobject]@{
            installed = $false
            status    = "not installed"
            manifest  = $script:ManifestPath
            reason    = "no install record"
            # A RUNNABLE COMMAND, never a sentence: AGENTS.md tells the agent to
            # run whatever `remedy` holds, and "run the installer" is not
            # something a shell can execute. Twin of the same key in
            # _not_installed_answer.
            remedy    = (Get-ExakitInstallCommand)
            platform    = (Get-ExakitPlatformName)
            wsl_version = $null
        } | ConvertTo-Json -Compress)
    } else {
        Write-Host "Not installed (no manifest at $script:ManifestPath). Run the installer first: $(Get-ExakitInstallCommand)"
    }
    exit 4
}

function Invoke-CmdStatus {
    param([switch]$Json)
    if (-not (Test-Path $script:ManifestPath)) {
        Write-ExakitNotInstalledAnswer -Json:$Json
    }
    # Each phase names what it is waiting on. The database round trip is the
    # slow one, and "Checking the database" is a different experience from a
    # blank line for two seconds.
    $type = Get-RuntimeType
    # THE KIT'S OWN DATABASE GONE, another deployment in its place
    # (Get-ExakitPersonalDbState): no database of the kit's, whatever that one
    # answers - "not installed", the installer as the remedy, runtime.state
    # and runtime.found naming the case. Its launcher is not asked. Twin of
    # _cs_state in cmd_status.
    $kitDbState = ""
    if ($type -eq "personal" -and (Get-Command Get-ExakitPersonalDbState -ErrorAction SilentlyContinue)) {
        try { $kitDbState = "" + (Get-ExakitPersonalDbState) } catch { $kitDbState = "" }
    }
    $kitDbParts = @(($kitDbState + "||").Split("|"))
    $status = Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking the database" -Body {
        if ($kitDbState) { return "not installed" }
        # NO RUNTIME RECORDED is a state the kit knows exactly, not an unknown:
        # the installer has not reached its runtime step, so no database is
        # deployed. "unknown" is in no documented status vocabulary and matched
        # none of the arms downstream, so the screen fell through to "Start it:
        # exakit start" - a command that in this state can only fail. Twin of
        # the same case in cmd_status.
        switch ($type) { "personal" { Get-PersonalStatus } default { "not installed" } }
    }
    $running = "$status".StartsWith("running")
    # A FIRST BOOT THE LAUNCHER GAVE UP ON reads as "stopped" - its port is
    # silent - and "stopped" alone sends the reader to `exakit start` with no
    # word of why it failed. The status word stays; the reason rides beside
    # it: the launcher's own record, and the container's error when podman kept
    # one. Asked only for a stopped personal deployment. Twin of _cs_failed in
    # cmd_status.
    $failedDetail = ""
    if ($type -eq "personal" -and "$status" -eq "stopped") {
        $failedDetail = Invoke-ExakitWithSpinner -Quiet:$Json -Label "Asking the launcher why it is stopped" -Body {
            $detail = ""
            if ((Get-PersonalLauncherState) -eq "deployment_failed") {
                $detail = "the launcher records this deployment as failed (it never finished starting)"
                $containerError = Get-PersonalContainerError
                if ($containerError) { $detail = "$detail; the database container could not start: $(Get-PersonalShortText $containerError)" }
            }
            $detail
        }
    }
    # WHICH ENGINE, AND WHETHER IT IS UP. A Docker deployment whose Docker was
    # down read as plain "stopped" with "exakit start" as its remedy, and that
    # start then named repair-runtime. Docker is probed only for a stopped
    # Docker deployment. Twin of _cs_engine / _cs_engine_down in cmd_status.
    $runtimeEngine = Get-ExakitRuntimeEngine
    $engineDown = ""
    if ($runtimeEngine -eq "docker" -and "$status" -eq "stopped" -and -not (Test-PersonalDockerUsable)) {
        $engineDown = "$($script:PersonalDockerSaid)"
        if (-not $engineDown) { $engineDown = "Docker is not usable" }
    }
    $steps = @(Get-ExakitManifestValue "steps_completed")
    # An install in progress is its own state: Begin-ExakitStep records the step
    # and the setup script clears it when done. Twin of the same read in cmd_status.
    $installStep = "$(Get-ExakitManifestValue 'install.current_step')"
    # Both have to agree - the step in the manifest AND a live pid in the lock -
    # or a crashed install reads as "installing" forever, with the re-run remedy
    # suppressed. Twin of cmd_status.
    $installing = ($installStep -ne "" -and -not ($steps -contains "exakit_helper") -and (Test-ExakitInstallRunning))
    # A step recorded with no live installer behind it: the install stopped there.
    $installStopped = ($installStep -ne "" -and -not $installing -and -not ($steps -contains "exakit_helper"))
    # Steps the installer recorded as not finished (a failed data load, a skipped
    # client wiring), each with the command that finishes it.
    $softRecords = Get-ExakitManifestValue "install.soft_failures"
    # The runtime step's record speaks while its step is missing, like every
    # record, AND - while the database is not running - when its step is
    # complete but the record is a start the WSL kernel refused: the
    # installer's resume arm books a failed start there, and a later step's
    # note replaces the start's, so status said `exakit start` for a round.
    # A successful start retires it (Clear-ExakitStartSoftFailure). Any other
    # record of a completed runtime step is left out here. Twin of rt_record
    # in cmd_status.
    $rtRecord = $null
    if ($softRecords -and $softRecords.PSObject.Properties["runtime"]) {
        $rtRecord = $softRecords.runtime
        if (($steps -contains "runtime") -and ($running -or -not (Test-ExakitWslStartRecord -Name "runtime" -Record $rtRecord))) {
            $rtRecord = $null
            $keptRecords = New-Object PSObject
            foreach ($property in @($softRecords.PSObject.Properties)) {
                if ($property.Name -ne "runtime") {
                    $keptRecords | Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value
                }
            }
            $softRecords = $null
            if (@($keptRecords.PSObject.Properties).Count -gt 0) { $softRecords = $keptRecords }
        }
    }
    $datasets = @(Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking which datasets are loaded" -Body {
        ,@(Get-ExakitLoadedDatasets)
    })
    # The database's clock against this computer's: one query. A sleeping
    # laptop can leave it behind, and nothing else on this screen would show
    # it. Twin of _cs_skew in cmd_status.
    $clockSkew = $null
    if ($running -and (Get-Command Get-ExakitDbClockSkew -ErrorAction SilentlyContinue)) {
        # Under a spinner, like every probe before the first panel: the screen
        # never sits blank. Twin of the spinners in cmd_status.
        $clockSkew = Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking the database" -Body { Get-ExakitDbClockSkew }
    }
    # Only asked when the probe above answered, so the helper is loaded.
    $clockSkewed = ($null -ne $clockSkew) -and (Test-ExakitClockSkewed $clockSkew)
    # Starting the driver's Python to read its version takes seconds on a busy
    # machine: a spinner over it and the uv probe. Twin of cmd_status.
    # Which uv the kit runs, or why it runs none. A probe, not an install:
    # status is a read-only query, so a uv under the floor is reported with
    # its remedy and nothing is downloaded here. Twin of _cs_uv in cmd_status.
    $pyProbe = Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking the Python driver" -Body {
        @{ Pyexasol = (Get-ExakitComponentCurrent "pyexasol"); Uv = (Get-ExakitUvReport) }
    }
    $pyexasol = $pyProbe.Pyexasol
    $uvReport = $pyProbe.Uv
    # Why the last run stopped, read off disk rather than out of this process:
    # the install that failed was a different process, and its reason is the one
    # an agent needs here. Twin of the .last-failure read in cmd_status.
    $failureNote = Read-ExakitFailureNote
    # What the crossing remembered about an older kit's container database, if
    # anything: where it is, what was answered, whether its tables landed.
    $legacyContainer = "" + (Get-ExakitManifestValue "legacy.container")
    $legacyEngine = "" + (Get-ExakitManifestValue "legacy.engine")
    $legacyChoice = "" + (Get-ExakitManifestValue "legacy.choice")
    $legacyRestored = "" + (Get-ExakitManifestValue "legacy.restored")
    $legacySample = "" + (Get-ExakitManifestValue "legacy.sample_left_out")
    # THE TLS PIN (SEC-14): the recorded certificate fingerprint against what
    # the port serves now, asked whatever the status word says - a changed
    # certificate makes every pinned client refuse the database, so it is
    # exactly when it reads as unreachable that this is the reason. Nothing
    # recorded asks nothing. Twin of _cs_tls_fp / _cs_tls_live in cmd_status.
    $tlsFp = Get-ExakitTlsFingerprint
    $tlsLive = ""
    if ($tlsFp) {
        $tlsParts = Split-ExakitDsn ("" + (Get-ExakitManifestValue "runtime.dsn"))
        $tlsLive = Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking the database" -Body {
            Get-ExakitTlsLiveFingerprint -DbHost $tlsParts[0] -Port $tlsParts[1] -TimeoutSeconds 3
        }
    }
    $tlsMatches = $null
    if ($tlsFp -and $tlsLive) { $tlsMatches = ($tlsFp -eq $tlsLive) }
    # A changed certificate while the deployment's own one on disk is still the
    # pinned one: the database answering is not the user's (see
    # Test-ExakitTlsWrongDatabase). Twin of _cs_tls_wrong in cmd_status.
    $tlsWrong = Test-ExakitTlsWrongDatabase $tlsFp $tlsLive
    $services = @{}
    # A service that knows its address says so through the registry's UrlFn, and
    # the JSON carries it - an agent could not get dash-server's URL from any
    # machine-readable surface before this. Twin of the `urls` map in cmd_status.
    $serviceUrls = @{}
    Invoke-ExakitWithSpinner -Quiet:$Json -Label "Checking the add-on services" -Body {
        foreach ($svcId in (Get-ExakitServiceIds)) {
            if ($svcId -eq "database") { continue }
            $services[$svcId] = (Get-ExakitServiceStatus -Id $svcId)
            $svcUrl = Get-ExakitServiceUrl -Id $svcId
            if ($svcUrl) { $serviceUrls[$svcId] = $svcUrl }
        }
    } | Out-Null

    if ($Json) {
        $installCmd = Get-ExakitInstallCommand
        # "installed: true" beside "status: not installed" was one object
        # contradicting itself: `installed` answers for the KIT, the runtime
        # string answers for the DATABASE. The kit-level word is "no database";
        # the verbatim runtime string stays under runtime.status. Twin of
        # top_status in cmd_status.
        $statusWord = $status
        if ($installing) { $statusWord = "installing" }
        elseif ("$status".StartsWith("not installed")) { $statusWord = "no database" }
        # Remedies are additive, one per component that needs one. Twin of the
        # map in cmd_status: a step the installer never finished names its
        # repair here, so a session that picks the machine up after a crashed
        # install sees more than "running".
        #
        # EVERY REMEDY IS A RUNNABLE COMMAND. AGENTS.md says "when remedy is not
        # null, run it", so an English sentence at that key breaks the contract
        # the same document promises. The prose moves to remedy_hints, same keys.
        $remedies = [ordered]@{}
        $remedyHints = [ordered]@{}
        if (-not $pyexasol) { $remedies["pyexasol"] = "exakit update" }
        # A uv below the floor is always a remedy. NO uv is one only once the
        # MCP step has run: before that the install has not reached it yet.
        if ($uvReport.Verdict -eq "below" -or ($uvReport.Verdict -eq "none" -and @($steps) -contains "mcp")) {
            $remedies["uv"] = "exakit update uv"
            if ($uvReport.Version) {
                $remedyHints["uv"] = "uv $($uvReport.Version) at $($uvReport.Path) is below the minimum $($uvReport.Min) the kit will run (its CA store trusts a compromised root, GHSA-hq85-5cpj-mr62); the remedy installs the kit's own pinned uv beside it and points the AI clients at that one"
            } else {
                $remedyHints["uv"] = "no uv is installed; the MCP server and the managed Python run through it"
            }
        }
        # A replace refused because the WSL release could not be read: the
        # remedy is `wsl --version`, and this is what comes after it. Used by
        # the database arm and the runtime step's record. Twin of
        # WSL_UNREAD_HINT in cmd_status.
        $wslUnreadHint = "If it shows 2.7 or newer, re-run with EXAKIT_WSL_CHECKED=1; otherwise run wsl --update first. The re-run is exakit repair-runtime, which DESTROYS the database and its data - ask the user, then pass --yes"
        if (-not $running) {
            # With NO runtime deployed, "exakit start" has nothing to start and
            # fails identically every time - only the installer creates one.
            # REFUSED FOR THE WSL KERNEL (Stop-PersonalStartNetworkBlocked, or
            # the replace check's "older than 2.7" note): the fix is the WSL
            # update. Checked in the interrupted arm too: repair-runtime there
            # is refused by the same check after the user consented to deleting
            # the data. Twin of wsl_refused in cmd_status.
            #
            # THE NOTE OR THE RUNTIME STEP'S RECORD ($rtRecord, above): a
            # later step's note can replace the start's, and the record is
            # then the only place the refusal survives.
            $startNote = "" + $failureNote.reason
            $rtReason = ""
            if ($rtRecord) { $rtReason = "" + $rtRecord.reason }
            $wslRefused = ($startNote.Contains("cannot create the deployment network") -and $startNote.Contains("wsl --update")) -or
                ($rtReason.Contains("cannot create the deployment network") -and $rtReason.Contains("wsl --update"))
            # The release could not be read: wsl --update may not be needed,
            # and only EXAKIT_WSL_CHECKED=1 lets the replace through, so the
            # remedy is the command that reads the release - as repair-runtime
            # --json answers it.
            $wslUnread = (-not $wslRefused) -and ($startNote.Contains("WSL release could not be read") -or $rtReason.Contains("WSL release could not be read"))
            if ("$status".StartsWith("interrupted")) {
                $remedies["database"] = "exakit repair-runtime"
                $remedyHints["database"] = "this DESTROYS the database and its data - ask the user, then pass --yes"
                if ($wslRefused) {
                    $remedies["database"] = "wsl --update"
                    $remedyHints["database"] = "this WSL kernel cannot create the deployment network, so neither a start nor a rebuild can work. Run 'wsl --update' in PowerShell, then 'wsl --shutdown', and re-run: exakit start"
                } elseif ($wslUnread) {
                    # Same remedy as repair-runtime --json's refused object:
                    # only the user's own read of the release clears this one.
                    $remedies["database"] = "wsl --version"
                    $remedyHints["database"] = $wslUnreadHint
                }
            } elseif ("$status".StartsWith("not installed") -and $kitDbState) {
                $remedies["database"] = $installCmd
                $remedyHints["database"] = "the kit's own database was not found at $($kitDbParts[1]), and the deployment at $($kitDbParts[2]) is not the kit's, so no kit command acts on it. The installer asks which database to use"
            } elseif ("$status".StartsWith("not installed")) {
                $remedies["database"] = $installCmd
                $remedyHints["database"] = "no database is deployed; the installer resumes at the unfinished step"
            } elseif ("$status".StartsWith("not deployed")) {
                # The launcher exists, the deployment does not. repair-runtime
                # re-runs setup-windows.ps1 from the deployment step, which
                # deploys one. Twin of the same arm in cmd_status.
                $remedies["database"] = "exakit repair-runtime"
                $remedyHints["database"] = "the launcher is installed but no database is deployed; this deploys one"
            } elseif ($engineDown) {
                # Docker is down under a Docker deployment: `exakit start`
                # cannot start it, and no command the kit can name does
                # (Docker Desktop is an app), so no remedy - the hint says what
                # to do. Twin of the engine_down arm in cmd_status.
                $remedyHints["database"] = "the deployment runs on Docker, and ${engineDown}: start Docker Desktop, then run: exakit start"
            } else {
                $remedies["database"] = "exakit start"
                # The remedy stays the command that retries it; the hint says why.
                if ($failedDetail) { $remedyHints["database"] = "$failedDetail - exakit start retries the launcher's deploy" }
                # `exakit start` WAS REFUSED FOR THE WSL KERNEL
                # (Stop-PersonalStartNetworkBlocked, recorded as the failure
                # note): handing it back as the remedy is a loop. The fix is
                # the WSL update. Twin of the same arm in cmd_status.
                if ($wslRefused) {
                    $remedies["database"] = "wsl --update"
                    $remedyHints["database"] = "exakit start was refused: this WSL kernel cannot create the deployment network. Run 'wsl --update' in PowerShell, then 'wsl --shutdown', and re-run: exakit start"
                } elseif ($wslUnread) {
                    $remedies["database"] = "wsl --version"
                    $remedyHints["database"] = $wslUnreadHint
                }
            }
        }
        # A step the installer REFUSED, with a reason, is not "never finished":
        # re-running the installer meets the same refusal. The reason goes in
        # the hint for EVERY refusal (an unusable EXAKIT_CONTAINER_ENGINE=docker,
        # a launcher that cannot be told which engine), not only a WSL one - the
        # bare installer remedy with the "resumes at the unfinished step" hint
        # sent an agent straight back into it. A reason whose fix is a WSL update
        # names that command. Only for an install step still missing, so a
        # record a later run outlived never speaks. Twin of the soft-record arm
        # in cmd_status.
        $softStepIds = @("launcher", "runtime", "exapump", "mcp", "pyexasol", "exakit_helper")
        $softNote = ""
        $softAt = ""
        if ($softRecords -and -not $installing) {
            foreach ($property in @($softRecords.PSObject.Properties)) {
                if (-not ($softStepIds -contains $property.Name)) { continue }
                # A completed step's record stays silent - except the runtime
                # record $rtRecord kept above (a start the WSL kernel refused).
                if (($steps -contains $property.Name) -and -not ($property.Name -eq "runtime" -and $rtRecord)) { continue }
                $softReason = "$($property.Value.reason)"
                $softRepair = "$($property.Value.repair)"
                if (-not $softRepair) { $softRepair = $installCmd }
                if (-not $softNote) {
                    # The installer's own label for the step ("the local
                    # database"), as the summary says it; the id only for a
                    # record an older kit wrote without one.
                    $softLabel = "$($property.Value.label)"
                    if (-not $softLabel) { $softLabel = $property.Name }
                    $softNote = "$softLabel did not finish"
                    if ($softReason) { $softNote = "$softNote - $($softReason.TrimEnd('.'))" }
                    $softNote = "$softNote. Retry with: $softRepair"
                    $softAt = "$($property.Value.at)"
                }
                if ($softReason -match 'wsl --update') {
                    $remedies[$property.Name] = "wsl --update"
                    $remedyHints[$property.Name] = "$($softReason.TrimEnd('.')). Run 'wsl --update' in PowerShell, then 'wsl --shutdown', and re-run: $softRepair"
                } elseif ($softReason.Contains("WSL release could not be read")) {
                    # The replace refused on an unreadable release: re-running
                    # meets the same refusal (repair-runtime --json, same remedy).
                    $remedies[$property.Name] = "wsl --version"
                    $remedyHints[$property.Name] = "$($softReason.TrimEnd('.')). $wslUnreadHint"
                } elseif ($softReason) {
                    $remedies[$property.Name] = $softRepair
                    $remedyHints[$property.Name] = "this step was refused: $($softReason.TrimEnd('.')). Fix that, then run the remedy (it resumes at this step)"
                }
                if ($remedies.Contains($property.Name)) {
                    if ($property.Name -eq "runtime" -and ("$status".StartsWith("not installed") -or "$status".StartsWith("not deployed"))) {
                        $remedies["database"] = $remedies[$property.Name]
                        $remedyHints["database"] = $remedyHints[$property.Name]
                    }
                }
            }
        }
        if ($clockSkewed) {
            # A RESTART RESYNCS IT, and the remedy is its first half: once the
            # database is stopped, status names `exakit start`. Not hoisted into
            # the top-level remedy: the database answers, and stopping it ends
            # whatever is running. Twin of remedies["clock"] in cmd_status.
            $remedies["clock"] = "exakit stop"
            $remedyHints["clock"] = "the database clock is $(Format-ExakitClockSkew $clockSkew) this computer (a laptop that slept or hibernated leaves it behind); remote sources' certificates and scheduled jobs go by it. A restart resyncs it: run the remedy when nothing is running, then exakit start"
        }
        # A certificate that no longer matches the pin: the remedy SHOWS both
        # values and changes nothing - re-pinning is the user's call. Twin of
        # the tls block in cmd_status.
        # Unless the deployment's certificate on disk is still the pinned one:
        # then the database answering is not the user's, and re-pinning would
        # trust it. A restart brings the user's back; its first half is the
        # remedy, as for the clock.
        if (($tlsMatches -eq $false) -and $tlsWrong) {
            $remedies["tls"] = "exakit stop"
            $remedyHints["tls"] = "a different database answers on the port: the deployment's certificate on disk is still the pinned one, so this is not the user's database and re-pinning would trust the wrong one. Never run exakit tls-pin --accept here. Restart it: run the remedy, then exakit start"
        } elseif ($tlsMatches -eq $false) {
            $remedies["tls"] = "exakit tls-pin"
            $remedyHints["tls"] = "the certificate on the database port is not the one the kit pinned - a database redeployed outside the kit, or another process answering on the port; every kit client refuses it. The remedy shows both fingerprints; re-pin with exakit tls-pin --accept only once the user has confirmed this is their own database"
        }
        if ($installing) {
            $remedies["install"] = "exakit status --json"
            $remedyHints["install"] = "the installer is still running (step: $installStep) - poll the remedy until status is running"
            # Nothing else may run under a live installer (audit AGK-03). Twin
            # of the same lines in cmd_status.
            if (-not $running) {
                $remedies["database"] = "exakit status --json"
                $remedyHints["database"] = "the installer is deploying the database - poll the remedy until status is running"
            }
        } elseif ($installStopped) {
            $remedies["install"] = $installCmd
            $remedyHints["install"] = "the installer died at step '$installStep' - re-running resumes there"
        }
        if ($softRecords) {
            foreach ($property in @($softRecords.PSObject.Properties)) {
                $repair = "$($property.Value.repair)"
                if ($repair -and -not $remedies.Contains($property.Name)) { $remedies[$property.Name] = $repair }
            }
        }
        $stepsMissing = @()
        if (-not $installing) {
            # $null means "the installer's own command", resolved below, with the
            # resume note as the HINT rather than inside the remedy.
            $stepRemedies = @(
                @("launcher", $null),
                @("runtime", $null),
                @("exapump", $null),
                @("mcp", "exakit mcp-setup"),
                @("pyexasol", "exakit update"),
                @("exakit_helper", $null)
            )
            foreach ($pair in $stepRemedies) {
                if (-not ($steps -contains $pair[0])) {
                    $stepsMissing += $pair[0]
                    if (-not $remedies.Contains($pair[0])) {
                        if ($null -eq $pair[1]) {
                            $remedies[$pair[0]] = $installCmd
                            $remedyHints[$pair[0]] = "this install step never finished; the installer resumes at it"
                        } else {
                            $remedies[$pair[0]] = $pair[1]
                        }
                    }
                }
            }
        }
        # The SQL preprocessor framework as its core task left it. "declined":
        # the user's own preprocessor holds the database's slot - a choice the
        # kit records and leaves alone, so no remedy; opt_in sets the framework
        # up once the slot is cleared. Twin of `preprocessor` in cmd_status.
        $ppRecord = Get-ExakitManifestValue "components.preprocessor"
        $ppStatus = $null
        if ($null -ne $ppRecord) {
            $ppDeclined = [bool]$ppRecord.declined
            $ppState = $null
            if ($ppDeclined) { $ppState = "declined" } elseif ($ppRecord.state) { $ppState = "$($ppRecord.state)" }
            $ppStatus = [ordered]@{ state = $ppState; slot_holder = $null; opt_in = $null; opt_in_hint = $null }
            if ($ppDeclined) {
                if ($ppRecord.slot_holder) { $ppStatus.slot_holder = "$($ppRecord.slot_holder)" }
                $ppStatus.opt_in = $installCmd
                $ppStatus.opt_in_hint = ("your own SQL preprocessor $($ppRecord.slot_holder) holds the database's slot, so the kit's framework is off. " +
                    "To use the framework, clear the slot first (ALTER SYSTEM SET sql_preprocessor_script = NULL), then run opt_in")
            }
        }
        $topRemedy = $null
        $topHint = $null
        if ($remedies.Contains("install")) { $topRemedy = $remedies["install"]; $topHint = $remedyHints["install"] }
        elseif ($remedies.Contains("database") -or $engineDown) { $topRemedy = $remedies["database"]; $topHint = $remedyHints["database"] }
        elseif ($stepsMissing.Count -gt 0) { $topRemedy = $remedies[$stepsMissing[0]]; $topHint = $remedyHints[$stepsMissing[0]] }
        elseif ($softRecords) {
            foreach ($property in @($softRecords.PSObject.Properties)) {
                if (-not $topRemedy -and $property.Value.repair) { $topRemedy = "$($property.Value.repair)" }
            }
        }
        $statusOwner = $null; $statusDeployDir = $null; $statusLauncherVersion = $null; $statusLauncherPin = $null
        if ($type -eq "personal") {
            try { $statusOwner = "" + (Get-ExakitComponentOwnership "database") } catch { $statusOwner = $null }
            if ($kitDbState) { $statusDeployDir = $kitDbParts[1] }
            else { Update-PersonalDeployDir; $statusDeployDir = "" + $script:PersonalDeployDir }
            try { $statusLauncherVersion = Get-PersonalLauncherVersion } catch { $statusLauncherVersion = $null }
            $statusLauncherPin = Get-PersonalTargetVersion
            if (-not $statusOwner) { $statusOwner = $null }
            if (-not $statusDeployDir) { $statusDeployDir = $null }
            if (-not $statusLauncherVersion) { $statusLauncherVersion = $null }
            if (-not $statusLauncherPin) { $statusLauncherPin = $null }
        }
        $payload = [ordered]@{
            installed       = $true
            status          = $statusWord
            installing      = $installing
            install_step    = $(if ($installing -or $installStopped) { $installStep } else { $null })
            remedy          = $topRemedy
            remedy_hint     = $topHint
            kit_level       = "$(Get-ExakitManifestValue 'kit_level')"
            # engine: the container engine the deployment runs on, null with no
            # runtime; engine_running is false only for a stopped Docker
            # deployment whose Docker is down. Twin of cmd_status.
            runtime         = [ordered]@{
                type           = $type
                status         = $status
                engine         = $(if ($runtimeEngine) { $runtimeEngine } else { $null })
                engine_running = $(if ($engineDown) { $false } else { $null })
                # "kit_database_missing" when the kit's own database is gone
                # and another deployment is in its place (found), null otherwise.
                state          = $(if ($kitDbState) { $kitDbParts[0] } else { $null })
                found          = $(if ($kitDbState) { $kitDbParts[2] } else { $null })
                # Whose database (the computed answer, not the raw receipt), the
                # deployment folder (the kit's own while it is missing), the
                # launcher's own version and the release the kit is tested
                # with (AGT-05). Twin of the same fields in cmd_status.
                ownership      = $statusOwner
                deployment_dir = $statusDeployDir
                launcher_version = $statusLauncherVersion
                launcher_tested_version = $statusLauncherPin
            }
            running         = $running
            # Seconds the database's clock is from this computer's (negative:
            # behind); null when the database could not be asked.
            clock_skew_seconds = $clockSkew
            services        = $services
            # Per-service addresses, from each module's own UrlFn hook: the JSON
            # key an agent reads for "where is dash-server?" instead of scraping
            # the human screen. Twin of `urls` in cmd_status.
            urls            = $serviceUrls
            # REALITY, NOT THE RECORDED INTENT - see Test-ExakitAutostartAll.
            autostart       = (Test-ExakitAutostartAll)
            datasets_loaded = $datasets
            datasets_source = $script:ExakitDatasetsSource
            steps_completed = $steps
            steps_missing   = $stepsMissing
            pyexasol        = $(if ($pyexasol) { "$pyexasol" } else { $null })
            # Twin of the `uv` object in cmd_status: ok false with a version
            # means "present but refused", the one state an agent must act on.
            uv              = [ordered]@{
                ok          = ($uvReport.Verdict -eq "ok")
                path        = $(if ($uvReport.Path) { "$($uvReport.Path)" } else { $null })
                version     = $(if ($uvReport.Version) { "$($uvReport.Version)" } else { $null })
                min_version = $(if ($uvReport.Min) { "$($uvReport.Min)" } else { $null })
            }
            # Twin of `tls` in cmd_status: pinned says a fingerprint is
            # recorded, matches whether the port serves it now (null when
            # nothing answers TLS, or nothing is pinned).
            tls             = [ordered]@{ pinned = [bool]$tlsFp; matches = $tlsMatches }
            preprocessor    = $ppStatus
            remedies        = $remedies
            # Prose that EXPLAINS a remedy, same keys: the remedy itself stays a
            # runnable command, per the AGENTS.md contract. Twin of remedy_hints.
            remedy_hints    = $remedyHints
            # Both keys, always. A reason with no date cannot be told from a
            # current one, and an undated note that outlived its cause is exactly
            # how a healthy machine comes to look broken - which is why the note
            # carries the timestamp on its second line.
            # The note first; with none, the refused step's own record, dated by
            # its `at` so a months-old refusal never reads as current. Twin of
            # cmd_status.
            last_failure    = $(if ($failureNote.reason) { $failureNote.reason } elseif ($softNote) { $softNote } else { $null })
            last_failure_at = $(if ($failureNote.reason) { $(if ($failureNote.at) { $failureNote.at } else { $null }) } elseif ($softAt) { $softAt } else { $null })
            manifest        = $script:ManifestPath
            platform        = (Get-ExakitPlatformName)
            wsl_version     = $null
        }
        # An older kit's container database, as the crossing recorded it. Only
        # present when there is one: `copied` says whether its tables are in this
        # database, and `command` is the runnable way to bring them across while
        # they are not. Not a remedy - nothing is broken - so it lives here rather
        # than in `remedies`. Twin of legacy_database in cmd_status.
        if ($legacyContainer) {
            # `copied` is what has LANDED, not what was chosen: a migrate answered
            # mid-install has its tables copied out but not restored until the
            # run's end. The command is the one that finishes it - the installer's
            # own re-run for a copy the install still owes, migrate for a skip.
            $legacyCopied = [bool]$legacyRestored
            $legacyCommand = $null
            if (-not $legacyCopied -and $legacyChoice -eq "skip") { $legacyCommand = "exakit migrate docker-nano" }
            elseif (-not $legacyCopied -and $legacyChoice -eq "migrate") { $legacyCommand = $installCmd }
            $payload["legacy_database"] = [ordered]@{
                container       = $legacyContainer
                engine          = $(if ($legacyEngine) { $legacyEngine } else { $null })
                choice          = $(if ($legacyChoice) { $legacyChoice } else { $null })
                copied          = $legacyCopied
                restored_tables = $(if ("$legacyRestored" -match '^[0-9]+$') { [int]$legacyRestored } else { $null })
                sample_left_out = @($legacySample -split "," | Where-Object { $_ })
                command         = $legacyCommand
            }
        }
        $payload | ConvertTo-Json -Depth 4
        # 0 means healthy AND complete: while the installer runs, a poller that
        # reads the exit code must not see success off a half-built kit.
        if ($installing) { exit 3 }
        if ($running) { exit 0 } else { exit 3 }
    }

    # One label column for the whole screen. The pad was a hardcoded 11, but
    # "dash-server:" is 12, so every service row sat a column out of line - and
    # the registry can add longer ids than that. Measure instead of guessing.
    $lw = 12
    foreach ($svcId in $services.Keys) {
        if ($svcId -eq "database") { continue }
        if (($svcId.Length + 1) -gt $lw) { $lw = $svcId.Length + 1 }
    }
    function Write-StatusRow([string]$Label, [string]$Value) {
        Write-Host ($Label.PadRight($script:statusLabelWidth) + " " + $Value)
    }
    $script:statusLabelWidth = $lw

    # FOUR PANELS, NOT ONE LIST OF LABELS. Twin of cmd_status in setup/exakit.
    #
    # status answers "what is true right now". It used to answer that for the
    # runtime and nothing else: which add-ons are installed, which AI clients
    # are actually wired to the database, and how much data is in it were all
    # invisible, even though the manifest records every one of them.
    #
    # NOTHING HERE QUERIES THE DATABASE. Every value is read from the manifest
    # or from the service probes status already ran - process launches are what
    # made this screen slow, so the landscape got wider without getting slower.
    #
    # Versions are NOT here and paths are NOT here: `exakit version` owns the
    # first, `exakit info` owns the second.
    #
    # 17 fits the widest label printed, "Claude Code (CLI)".
    function Write-StatusPanelRow([string]$Label, [string]$Value) {
        Write-ExakitPanelLine ($Label.PadRight(17) + " " + $Value)
    }

    Start-ExakitPanel "Kit"
    $engine = Get-ExakitManifestValue "runtime.engine"
    $runtimeText = $(if ($type) { $type } else { "none" })
    if ($engine) { $runtimeText = "$runtimeText ($engine)" }
    # A runtime this kit does not have is not the same as a missing one, and
    # "nano - not installed" reads like a broken install rather than an
    # installation that predates the removal of the container runtime.
    if (Test-ExakitLegacyRuntimeRecorded) {
        Write-StatusPanelRow "Runtime" "$runtimeText - from an older kit, not managed here"
    } else {
        Write-StatusPanelRow "Runtime" "$runtimeText - $status"
    }
    # An older kit's container database that was copied out but not restored.
    # One that was skipped is NOT named: it is the user's answer, not an
    # unfinished job, and status is no place to keep re-asking it. `exakit
    # migrate docker-nano` still copies it when wanted. Twin of cmd_status.
    if ($legacyContainer -and -not $legacyRestored) {
        if ($legacyChoice -eq "migrate") {
            # Copied out, not yet restored: the install's second half does that,
            # so a re-run of the installer is what finishes it.
            Write-StatusPanelRow "Old database" "container '$legacyContainer' ($legacyEngine) - copied out, not yet restored; finish with: $(Get-ExakitInstallCommand)"
        }
    }
    $dsn = Get-ExakitManifestValue "runtime.dsn"
    if (-not $dsn) { $dsn = "unknown" }
    if ($running) { $reach = "reachable" } elseif ($failedDetail) { $reach = "not reachable - $failedDetail" } else { $reach = "not reachable" }
    Write-StatusPanelRow "Database" "$dsn - $reach"
    if ($clockSkewed) {
        Write-StatusPanelRow "Clock" "$(Format-ExakitClockSkew $clockSkew) this computer - restart: exakit stop, then exakit start"
    }
    # The TLS pin, only where it says something. Twin of the TLS row in cmd_status.
    if ($tlsFp) {
        if (-not $tlsLive) { Write-StatusPanelRow "TLS" "pinned (SHA-256 $($tlsFp.Substring(0, 16))...)" }
        elseif ($tlsMatches) { Write-StatusPanelRow "TLS" "pinned - certificate matches" }
        elseif ($tlsWrong) { Write-StatusPanelRow "TLS" "certificate CHANGED - a different database answers on the port. Your database's certificate on disk is still the pinned one. Restart it: exakit stop, then exakit start" }
        else { Write-StatusPanelRow "TLS" "certificate CHANGED - not the pinned one: a redeploy outside the kit, or another process on the port. Clients refuse it. Compare: exakit tls-pin" }
    } elseif ($running) {
        Write-StatusPanelRow "TLS" "not pinned - pin it with: exakit tls-pin --accept"
    }
    # The install state, which the JSON has carried since the poll contract was
    # written and this screen never showed: it said "Start it: exakit start"
    # under a live installer.
    if ($installing) {
        Write-StatusPanelRow "Install" "in progress - step: $installStep (poll: exakit status --json)"
    } elseif ($installStopped) {
        Write-StatusPanelRow "Install" "did not finish at step: $installStep - re-run the installer"
    }
    if ($failureNote.reason) {
        $noteText = "$($failureNote.reason)"
        if ($noteText.Length -gt 60) { $noteText = $noteText.Substring(0, 57) + "..." }
        Write-StatusPanelRow "Last failure" "$noteText ($($failureNote.at))"
    }
    # "enabled"/"disabled", not "on"/"off": this row reports a STATE, and on/off
    # reads as the switch you flip rather than the position it is in. The
    # The command itself takes no verb: it shows this state and asks.
    if (Test-ExakitAutostartAll) {
        Write-StatusPanelRow "Autostart" "enabled"
    } else {
        Write-StatusPanelRow "Autostart" "disabled - change it with: exakit autostart"
    }
    # "Kit level" is an internal schema number. It means nothing to the person
    # reading this screen, and `exakit version` carries what they do want.
    # NOT the install date: `exakit version` already prints it.
    Complete-ExakitPanel
    Write-Host ""

    # --- add-ons ------------------------------------------------------------
    Start-ExakitPanel "Add-ons"
    $installedAddons = @()
    $absentAddons = @()
    foreach ($entry in (Get-ExakitMarketplaceAddons)) {
        # The PowerShell registry yields HASHTABLES with an Id field - it is NOT
        # the "id|label" string its bash twin returns. Stringifying one and
        # splitting on "|" produced the whole hashtable as the id, which matched
        # no add-on, so a kit with three installed reported none and printed the
        # entire registry as "available".
        $addonId = "$($entry.Id)"
        if (-not $addonId) { continue }
        if (Test-ExakitMarketplaceAddonInstalled $addonId) {
            $state = "installed"
            # A service add-on reports the state it is really in.
            foreach ($svcId in $services.Keys) {
                if ($svcId -ne $addonId) { continue }
                $state = $services[$svcId]
                $port = Get-ExakitManifestValue ("components." + ($addonId -replace '-', '_') + ".port")
                if ($port) { $state = "$state - http://127.0.0.1:$port" }
            }
            $installedAddons += @{ Id = $addonId; State = $state }
        } else {
            $absentAddons += $addonId
        }
    }
    if ($installedAddons.Count -gt 0) {
        foreach ($a in $installedAddons) { Write-StatusPanelRow $a.Id $a.State }
    } else {
        Write-StatusPanelRow "none" "add one with: exakit marketplace"
    }
    # What you could add is half of "what is my kit".
    if ($absentAddons.Count -gt 0) {
        Write-StatusPanelRow "available" ($absentAddons -join ", ")
    }
    Complete-ExakitPanel
    Write-Host ""

    # --- AI clients ---------------------------------------------------------
    # The whole point of the kit is an AI client that can query the database,
    # and status never said whether one was connected.
    Start-ExakitPanel "AI clients (MCP)"
    $labels = @(
        @("claude_desktop", "Claude"), @("claude_code", "Claude Code (CLI)"),
        @("cursor", "Cursor"), @("codex", "Codex"),
        @("vscode_copilot", "GitHub Copilot"), @("gemini_cli", "Gemini CLI"),
        @("opencode", "OpenCode"), @("continue", "Continue")
    )
    $configured = @(Get-ExakitManifestValue "components.mcp_server.client_setup.configured_clients")
    if ($configured.Count -gt 0 -and $configured[0]) {
        # Only the clients that ARE connected. Eight rows of which five said
        # "not installed" answered a question nobody asked of a status screen -
        # what this machine does not have - and buried the three that matter.
        # `exakit mcp-setup` is where the full roster belongs, because there the
        # list IS the choice.
        $anyClient = $false
        foreach ($pair in $labels) {
            if ($configured -contains $pair[0]) {
                Write-StatusPanelRow $pair[1] "configured"
                $anyClient = $true
            }
        }
        # A record of configured clients that yields no configured ROW means
        # every one of them was skipped: say so rather than draw an empty panel.
        if (-not $anyClient) {
            Write-StatusPanelRow "none" "connect one with: exakit mcp-setup"
        }
    } else {
        Write-StatusPanelRow "none" "connect one with: exakit mcp-setup"
    }
    Complete-ExakitPanel
    Write-Host ""

    # --- data ---------------------------------------------------------------
    # Table and row counts come from the manifest, written when the dataset was
    # LOADED (the loader computes them anyway). Counting live would put two more
    # exapump launches on every status, and launches are what made it slow.
    Start-ExakitPanel "Data"
    if ($datasets.Count -gt 0) {
        foreach ($ds in $datasets) {
            $dsSchema = Get-ExakitManifestValue "data.datasets.$ds.schema"
            if (-not $dsSchema) { $dsSchema = $ds.ToUpper() }
            $dsTables = Get-ExakitManifestValue "data.datasets.$ds.tables"
            $dsRows = Get-ExakitManifestValue "data.datasets.$ds.rows"
            $detail = "loaded"
            if ($dsTables) {
                if ("$dsTables" -eq "1") { $unit = "table" } else { $unit = "tables" }
                $detail = "$dsTables $unit"
                if ($dsRows) { $detail = "$detail, $(Get-ExakitGroupedDigits $dsRows) rows" }
            }
            Write-ExakitPanelLine ("$ds".PadRight(11) + " " + "$dsSchema".PadRight(11) + " " + $detail)
        }
        # No "last load" row: the rows above already say what is in the
        # database, which is the question. Which of them arrived most recently
        # is not something anyone acts on.
    } else {
        Write-ExakitPanelLine "none loaded - load some with: exakit data-load"
    }
    Complete-ExakitPanel
    Write-Host ""

    # Every SOFT component, not just one. exapump, the MCP server and pyexasol
    # all install through the soft-step path, so ANY of them can be missing from
    # an install that finished, and the install-time report is long gone by the
    # time anyone types `exakit status`. This screen used to give pyexasol a
    # dedicated line and say nothing about the other two.
    #
    # steps_completed is gone from the human screen: raw data that reported
    # trouble only by omission. `status --json` still carries it untouched.
    # Mirrors cmd_status in setup/exakit.
    $softRows = @()
    foreach ($soft in @(
        @{ Id = "exapump";  Key = "components.exapump.validated";    Fix = "exakit update" },
        @{ Id = "mcp";      Key = "components.mcp_server.validated"; Fix = "exakit update" },
        @{ Id = "pyexasol"; Key = "components.pyexasol.validated";   Fix = "exakit update" }
    )) {
        # A manifest record is what says "this install attempted the component".
        if ($null -eq (Get-ExakitManifestValue $soft.Key)) { continue }
        if (Get-ExakitComponentCurrent $soft.Id) { continue }
        $softRows += ($soft.Id.PadRight(9) + " repair: " + $soft.Fix)
    }
    $softLabel = "Missing:"
    foreach ($row in $softRows) {
        Write-StatusRow $softLabel $row
        $softLabel = ""
    }
    # A uv the kit refuses to run is said in plain words, with the remedy: a
    # user who installed uv themselves has no other way of learning that the
    # kit is about to install its own copy beside theirs - or that theirs is
    # the vulnerable one. Twin of the uv row in cmd_status.
    if ($uvReport.Verdict -eq "below") {
        Write-StatusRow "uv:" ("$($uvReport.Version) at $(Get-ExakitTilde $uvReport.Path) is below the minimum $($uvReport.Min) the kit will run (compromised root CA) - repair: exakit update uv")
    } elseif ($uvReport.Verdict -eq "none" -and $null -ne (Get-ExakitManifestValue "components.mcp_server.validated")) {
        Write-StatusRow "uv:" "not installed - the MCP server runs through it - repair: exakit update uv"
    }
    if ($softRecords) {
        $softLabel = "Unfinished:"
        foreach ($property in @($softRecords.PSObject.Properties)) {
            Write-StatusRow $softLabel ("$($property.Name)".PadRight(11) + " retry: " + "$($property.Value.repair)")
            $softLabel = ""
        }
    }
    if ($installing) {
        Write-Host "Installing: step $installStep - poll: exakit status --json"
        exit 3
    }
    if ($installStopped) {
        Write-Host "Finish it:  $(Get-ExakitInstallCommand)   (it stopped at step: $installStep; completed steps are skipped)"
        # No "Start it" underneath: with no runtime recorded yet, `exakit start`
        # can only answer "No runtime recorded in the manifest yet" - the
        # installer is the one command that finishes this.
        if (-not $type) { exit 3 }
    }
    # No "Manifest:" row: an internal file path, on the last line of the screen,
    # that nothing on this screen asks the reader to open.
    # The kit's own database gone from the folder it recorded, and a
    # deployment that is not provably the kit's in the launcher's folder: said
    # plainly, with both folders. Twin of the 'Not found:' row in cmd_status.
    $kitGone = ""
    if ($kitDbState) { $kitGone = $kitDbParts[1] + "|" + $kitDbParts[2] }
    if ($kitGone) {
        $kitGoneParts = $kitGone -split '\|', 2
        Write-StatusRow "Not found:" "the kit's own database, at $(Get-ExakitTilde $kitGoneParts[0])"
        Write-StatusRow "" "The deployment at $(Get-ExakitTilde $kitGoneParts[1]) is not the kit's, and the kit leaves it alone."
    }
    if (-not $running) {
        # THE SCREEN NAMES THE SAME COMMAND THE JSON HOISTS INTO `remedy`. An
        # interrupted deployment cannot be started and a runtime that was never
        # deployed has nothing to start, so prescribing `exakit start` for
        # either is the loop the reader is already in. Twin of the case arms at
        # the end of cmd_status.
        if ("$status".StartsWith("interrupted")) {
            Write-Host "Repair it:  exakit repair-runtime   (replaces the database; its data is not recoverable)"
        } elseif ("$status".StartsWith("conflict")) {
            Write-Host "Free the port: another process is listening on the database port - stop it, then: exakit start"
        } elseif ("$status".StartsWith("not installed") -and $kitDbState) {
            Write-Host "Use it:     $(Get-ExakitInstallCommand)   (the installer asks which database to use)"
        } elseif ("$status".StartsWith("not installed")) {
            Write-Host "Deploy it:  $(Get-ExakitInstallCommand)   (it resumes at the unfinished step)"
        } elseif ("$status".StartsWith("not deployed")) {
            Write-Host "Deploy it:  exakit repair-runtime   (the launcher is installed but no database is deployed; this deploys one)"
        } elseif ($engineDown) {
            # `exakit start` cannot start Docker. Twin of the 'Start Docker:' row.
            Write-Host "Start Docker: the deployment runs on Docker, and $engineDown - start Docker Desktop, then: exakit start"
        } else {
            Write-Host "Start it:   exakit start"
        }
        exit 3
    }
    exit 0
}

# ---------------------------------------------------------------------------
# Services and autostart (twin of the exakit_service_* set in common.sh)
# ---------------------------------------------------------------------------
# Every service answers the same three questions - running, start, stop - and
# add-ons opt in through the registry (StatusFn/StartFn/StopFn/AutostartFn), so
# `exakit start|stop|status` and the boot entry pick a new one up with no
# wiring here. Windows registers a Startup-folder entry per service.
# Get-ExakitServiceIds, Get-ExakitServiceStatus, Get-ExakitServiceUrl,
# Start-ExakitService and Stop-ExakitService live in lib/exakit-common.ps1: a
# module may be loaded by the installer, where this file is not.


function Unregister-ExakitAutostart {
    param([Parameter(Mandatory)][string]$Id)
    $entry = Get-ExakitAutostartEntryPath -Id $Id
    if (Test-Path $entry) {
        Remove-Item -Force -ErrorAction SilentlyContinue $entry
        Ok "$Id`: no longer starts at login"
    }
}

# Test-ExakitAutostartAll - will this machine bring the kit back after a
# reboot? REALITY, NOT THE RECORDED INTENT.
#
# `status --json` and the status panel read the manifest's autostart.enabled,
# which is what the user last ASKED for. A machine whose boot entry had since
# gone therefore reported "autostart: true" for a database nothing would
# restart. On the container path that is routine rather than exotic:
# recreating the container drops its restart policy, so a stop/start cycle was
# enough to turn autostart off with the manifest still saying it was on.
#
# Same rule as Invoke-CmdAutostart: on means EVERY service is registered,
# because a partly-registered set will not bring the kit back. Twin of the
# loop in cmd_status (setup/exakit).
# Get-ExakitOrphanAutostartEntries - every Startup entry the kit owns (by its
# name prefix) that step 0a of the uninstall left behind, as {Id, Path}. Non-kit
# entries never match: the prefix ends in a dot and the suffix is .cmd.
function Get-ExakitOrphanAutostartEntries {
    param([switch]$DryRun)
    $dir = Get-ExakitStartupDir
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return @() }
    $prefix = (Get-ExakitAutostartPrefix) + "."
    $known = @(Get-ExakitServiceIds)
    $found = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Filter "$prefix*.cmd" -ErrorAction SilentlyContinue)) {
        $name = $f.Name
        if (-not $name.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not $name.EndsWith(".cmd", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $id = $name.Substring($prefix.Length, $name.Length - $prefix.Length - 4)
        if (-not $id) { continue }
        # Step 0a already listed a registered service's entry in a dry run;
        # anything it left behind in a real run is a leftover all the same.
        if ($DryRun -and ($known -contains $id) -and (Test-ExakitAutostartRegistered -Id $id)) { continue }
        $found += [pscustomobject]@{ Id = $id; Path = $f.FullName }
    }
    return $found
}

# Get-ExakitOrphanAutostartPids <id> <entry> - processes still running from an
# orphaned entry. The entry runs `start "" /min <bindir>\<id>.cmd ...` and
# exits at once, so what is left running names the launcher, not the entry.
# Two proofs count, nothing looser: a command line that names the entry's full
# path, or one that names the launcher's exact full path <BinDir>\<id>.cmd as a
# path token (at the start or after a quote or space, and followed by a quote,
# a space or the end). The bin dir and the id on their own are no proof: a
# C:\other\<id>.cmd, or <id>.cmd.bak, is not the kit's launcher. Both proofs
# count only for a cmd.exe: an editor or viewer (notepad.exe, Code.exe) that
# has the entry or the launcher open names the same path and is never stopped.
function Get-ExakitOrphanAutostartPids {
    param([string]$Id, [string]$Entry)
    $ours = @()
    if (-not $Entry) { return @() }
    $launcherRe = $null
    if ($Id -and $script:BinDir) {
        $launcher = Join-Path $script:BinDir "$Id.cmd"
        $launcherRe = '(^|["\s])' + [regex]::Escape($launcher) + '(["\s]|$)'
    }
    foreach ($p in @(Get-ExakitProcessList)) {
        $cmd = "" + $p.CommandLine
        if (-not $cmd) { continue }
        if ([int]$p.ProcessId -eq $PID) { continue }
        if (-not (("" + $p.Name) -ieq "cmd.exe")) { continue }
        if ($cmd.IndexOf($Entry, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $ours += [int]$p.ProcessId; continue }
        if ($launcherRe -and [regex]::IsMatch($cmd, $launcherRe, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) { $ours += [int]$p.ProcessId }
    }
    return @($ours | Sort-Object -Unique)
}

# Invoke-ExakitUninstallOrphanAutostart - remove (or, in a dry run, list) every
# orphaned kit Startup entry, and stop a launcher cmd.exe still running from
# one. Only that cmd.exe is stopped, never what it started: Windows has no
# process-group stop, so the add-on server below it (or a launcher that is not
# a .cmd, such as exasol-scheduler's PowerShell one) may keep running until
# logout or a reboot, and both runs say so. Twin of
# _exakit_uninstall_orphan_autostart.
function Invoke-ExakitUninstallOrphanAutostart {
    param([switch]$DryRun)
    foreach ($o in @(Get-ExakitOrphanAutostartEntries -DryRun:$DryRun)) {
        $pids = @(Get-ExakitOrphanAutostartPids -Id $o.Id -Entry $o.Path)
        $note = "a $($o.Id) server already started from it may keep running until logout or a reboot"
        if ($DryRun) {
            Info "  will remove: the leftover automatic-start entry for $($o.Id) ($(Get-ExakitTilde $o.Path))"
            if ($pids.Count -gt 0) { Info "  will stop: the leftover $($o.Id) launcher (pids $($pids -join ' '))" }
            Info "  note: $note"
            continue
        }
        Remove-Item -LiteralPath $o.Path -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $o.Path) { Warn2 "Could not remove the leftover automatic-start entry $($o.Path)" }
        else { Ok "$($o.Id): leftover automatic-start entry removed" }
        foreach ($procId in $pids) {
            if (-not (Stop-ExakitPidQuiet -Id $procId)) {
                Warn2 "A leftover $($o.Id) process (pid $procId) is still running; it stops at the next logout."
            }
        }
        Info "  $note"
    }
}

function Test-ExakitAutostartAll {
    $ids = @(Get-ExakitServiceIds)
    if ($ids.Count -eq 0) { return $false }
    foreach ($id in $ids) {
        if (-not (Test-ExakitAutostartRegistered -Id $id)) { return $false }
    }
    return $true
}

function Test-ExakitAutostartRegistered {
    param([Parameter(Mandatory)][string]$Id)
    if (Test-Path (Get-ExakitAutostartEntryPath -Id $Id)) { return $true }
    return $false
}

# Write-ExakitAddonRemovalPreview <id> - the part of removing an add-on that is
# the same for every add-on (Invoke-ExakitUninstallComponent): its boot entry
# and the skills it placed, as plan lines, so a preview names them as the
# removal removes them. Twin of _exakit_addon_removal_preview in common.sh.
function Write-ExakitAddonRemovalPreview {
    param([Parameter(Mandatory)][string]$Id)
    if (Test-ExakitAutostartRegistered -Id $Id) { Info "  will remove: the automatic-start entry for $Id" }
    foreach ($name in @(Get-ExakitSkillsForAddon $Id)) {
        foreach ($root in @(Get-ExakitSkillRoots)) {
            if (-not (Test-Path (Join-Path $root $name))) { continue }
            if (-not (Test-ExakitSkillIsKits -Root $root -Name $name)) { continue }
            Info "  will remove: AI skill $(Get-ExakitTilde (Join-Path $root $name))"
        }
    }
}

# Both write autostart.user_set: they run only on the user's own answer to
# `exakit autostart`, and that marker is what keeps the installer's default
# (Enable-ExakitAutostartDefault) from overriding it.
function Enable-ExakitAutostart {
    $any = $false
    foreach ($id in (Get-ExakitServiceIds)) {
        if (Register-ExakitAutostart -Id $id) { $any = $true }
    }
    Set-ExakitManifestValue "autostart.enabled" $any
    Set-ExakitManifestValue "autostart.user_set" $true
    # One line, whatever the service count - the twin of the sentence
    # Disable-ExakitAutostart has always printed, and of the one in
    # exakit_autostart_enable.
    if ($any) { Ok "Automatic start after a restart is on." }
}

function Disable-ExakitAutostart {
    foreach ($id in (Get-ExakitServiceIds)) { Unregister-ExakitAutostart -Id $id }
    Set-ExakitManifestValue "autostart.enabled" $false
    Set-ExakitManifestValue "autostart.user_set" $true
    Ok "Automatic start after a restart is off."
}

function Show-ExakitAutostart {
    # The same panel every other table in the kit uses, so the screens read as
    # one family. Box glyphs come from the ui palette - never spelled here,
    # because every .ps1 but ui.ps1 must stay pure ASCII.
    Write-Host ""
    # The name column is MEASURED, not assumed: service ids come from the
    # registry and an add-on may be added with a longer one. Twin of the _ap_w
    # walk in exakit_autostart_print.
    $w = 7
    foreach ($id in (Get-ExakitServiceIds)) { if ($id.Length -gt $w) { $w = $id.Length } }
    Start-ExakitPanel "Automatic start after a restart"
    Write-ExakitPanelLine (("{0,-$w}  {1}") -f "Service", "Status")
    foreach ($id in (Get-ExakitServiceIds)) {
        $state = if (Test-ExakitAutostartRegistered -Id $id) { "enabled" } else { "disabled" }
        Write-ExakitPanelLine (("{0,-$w}  {1}") -f $id, $state)
    }
    Complete-ExakitPanel
    Write-Host ""
    # No "turn it on with ..." line: the question that follows this panel IS the
    # way to change it, and naming two commands that no longer exist was how
    # this screen used to end.
}

# Invoke-CmdAutostart - one command: show where it stands, then offer to flip it.
#
# It was three ("on", "off", and a bare form that only reported), which made the
# reader pick the verb before being told what the current state even was - and
# the bare form then closed by explaining the other two. Now the answer comes
# first and the only decision left is yes or no.
#
# EXAKIT_AUTOSTART_CHANGE pre-answers it for automation, the same contract every
# other prompt in the kit uses; without a console the default is NO CHANGE, so a
# scripted run can never silently flip a boot setting.
# Twin of cmd_autostart in setup/exakit.
function Invoke-CmdAutostart {
    param([string]$Action = "")
    # Bad input first, before the install check. Twin of cmd_autostart.
    if ($Action) {
        # Deny, not Fail: this is bad input, and the shell twin answers it with
        # reject() - exit 2. Through Fail it exited 1, which AGENTS.md reserves
        # for a command that failed rather than a command that was misused, so
        # an agent scripting `exakit autostart off` from a document could not
        # even classify the refusal. Fail also recorded a .last-failure note,
        # which `exakit status --json` then reported as an unfinished install
        # step on a machine where nothing was wrong.
        Deny-ExakitInput "autostart takes no arguments - run 'exakit autostart' and answer the question."
    }
    Assert-ExakitInstalled
    Initialize-ExakitLogging
    Show-ExakitAutostart

    $ids = @(Get-ExakitServiceIds)
    if ($ids.Count -eq 0) { return }
    $on = @($ids | Where-Object { Test-ExakitAutostartRegistered -Id $_ }).Count

    # "Everything is on" is the only state that offers to turn things off;
    # anything else - none of it, or some of it - offers to turn it all on,
    # because a partly-registered set is the one a reader wants made whole.
    if ($on -eq $ids.Count) {
        if (Confirm-ExakitEnvPrompt "EXAKIT_AUTOSTART_CHANGE" "Turn it off?" $false) {
            Disable-ExakitAutostart
        }
    } else {
        if (Confirm-ExakitEnvPrompt "EXAKIT_AUTOSTART_CHANGE" "Turn it on?" $false) {
            Enable-ExakitAutostart
        }
    }
}

# Resolve-ExakitServiceScope - the optional service id a `exakit start|stop`
# was given, validated BEFORE anything runs: "" for the bare form, else the
# id. Twin of _service_scope in setup/exakit.
#
# Shape first, then the install check, then the registry: bad input answers 2
# on any machine (Invoke-CmdAutostart makes the same argument), and only an
# installed kit can say which services it has. An id that is a known add-on
# gets the reason it cannot be acted on rather than "unknown".
function Resolve-ExakitServiceScope {
    param([Parameter(Mandatory)][string]$Verb, [string[]]$Arguments = @())
    $args2 = @($Arguments | Where-Object { "$_" -ne "" })
    if ($args2.Count -eq 0) { return "" }
    if ($args2.Count -gt 1) {
        Deny-ExakitInput "$Verb takes at most one service id - exakit $Verb <service>"
    }
    $id = "$($args2[0])"
    Assert-ExakitInstalled
    $ids = @(Get-ExakitServiceIds)
    if ($ids -contains $id) { return $id }
    if (Get-ExakitMarketplaceAddon $id) {
        if (Test-ExakitMarketplaceAddonInstalled $id) {
            Deny-ExakitInput "$id is installed but runs no service, so there is nothing to $Verb."
        }
        Deny-ExakitInput "$id is not installed, so there is nothing to $Verb. Add it with: exakit marketplace $id"
    }
    Deny-ExakitInput "Unknown service '$id' for $Verb (services on this machine: $($ids -join ', '))."
}

# Start-ExakitServiceReported - start one add-on service and say what happened,
# the way the database says "Database started". The add-on's own answer only
# reached the log, so `exakit start exasol-scheduler` printed nothing at all.
# A failure in the bare form is said and the next service still starts; asked
# for by name it fails the command. Twin of _start_addon_reported in setup/exakit.
function Start-ExakitServiceReported {
    param([Parameter(Mandatory)][string]$Id, [switch]$Scoped)
    if ((Get-ExakitServiceStatus -Id $Id) -eq "running") { Ok "$Id is already running"; return }
    try {
        Start-ExakitService -Id $Id
    } catch {
        $why = "$($_.Exception.Message)".Trim().TrimEnd('.')
        $line = "$Id did not start"
        if ($why) { $line += ": $why" }
        $line += ". Diagnose: exakit logs $Id"
        if ($Scoped) { Fail $line }
        Warn2 $line
        return
    }
    Ok "$Id started"
}

# Stop-ExakitServiceReported - stop one add-on service and say so, the way
# Start-ExakitServiceReported says a start: `exakit stop` named only the
# database. -Scoped (exakit stop <id>) fails on an error; the bare form warns
# and goes on to the next. Twin of _stop_addon_reported.
function Stop-ExakitServiceReported {
    param([Parameter(Mandatory)][string]$Id, [switch]$Scoped)
    $was = ""
    try { $was = "$(Get-ExakitServiceStatus -Id $Id)" } catch { }
    try {
        Stop-ExakitService -Id $Id
    } catch {
        $why = "$($_.Exception.Message)".Trim().TrimEnd('.')
        $line = "$Id did not stop"
        if ($why) { $line += ": $why" }
        $line += ". Diagnose: exakit logs $Id"
        if ($Scoped) { Fail $line }
        Warn2 $line
        return
    }
    if ($was.StartsWith("stopped")) { Ok "$Id is already stopped" } else { Ok "$Id stopped" }
}

function Invoke-CmdStart {
    param([string[]]$Scope = @())
    $id = Resolve-ExakitServiceScope -Verb "start" -Arguments $Scope
    Assert-ExakitInstalled
    if ((-not $id -or $id -eq "database") -and -not (Test-ExakitKitDatabaseGuard)) { exit 3 }
    # Logging first: launcher output belongs in the logfile, not interleaved
    # with the [ok] lines on stdout. Twin of the same fix in cmd_start.
    Initialize-ExakitLogging
    if ($id) {
        Write-ExakitLog "INFO" "start scoped to $id"
        if ($id -eq "database") { Start-ExakitDatabase; Confirm-ExakitTlsPinned; return }
        # One add-on was asked for, so only that one is touched: the database
        # is NOT started on its behalf. Started against a stopped database an
        # add-on would only sit there failing to connect, so say what is
        # missing and name the command that brings everything up - and record
        # nothing: this is a refusal, not a failed step. Twin of cmd_start.
        if ((Get-RuntimeType) -eq "personal" -and -not (Test-PersonalDeploymentRunning)) {
            Deny-ExakitInput "The database is not running, and $id needs it. Start everything with: exakit start"
        }
        Start-ExakitServiceReported -Id $id -Scoped
        return
    }
    # Everything the kit runs, database first, then every add-on service.
    Start-ExakitDatabase
    # An install from before the TLS pin records it now, the database being up
    # and the launcher's (SEC-14); a no-op once one is recorded. Twin of cmd_start.
    Confirm-ExakitTlsPinned
    foreach ($sid in (Get-ExakitServiceIds)) {
        if ($sid -eq "database") { continue }
        Start-ExakitServiceReported -Id $sid
    }
}

# Stop-ExakitDatabaseScoped - `exakit stop database`. Twin of
# _stop_database_scoped in setup/exakit: the add-on services need the database,
# so ask before taking it from under them. Yes stops the running ones first, as
# the bare form does; no stops the database alone and names the start command
# each needs once the database is back. EXAKIT_STOP_ADDONS=1|0 answers for a
# script; no console and no answer stops them too.
function Stop-ExakitDatabaseScoped {
    $running = @()
    foreach ($sid in (Get-ExakitServiceIds)) {
        if ($sid -eq "database") { continue }
        if ((Get-ExakitServiceStatus -Id $sid) -eq "running") { $running += $sid }
    }
    if ($running.Count -gt 0) {
        $list = $running -join ", "
        Info "Running add-on services need the database: $list"
        if (Confirm-ExakitEnvPrompt -EnvName "EXAKIT_STOP_ADDONS" -Question "Stop them too, before the database" -DefaultYes $true) {
            foreach ($sid in $running) { Stop-ExakitServiceReported -Id $sid }
        } else {
            Warn2 "Stopping only the database. Still running without it: $list"
            foreach ($sid in $running) {
                Info "Once you start the database again (exakit start database), you must also start it: exakit start $sid"
            }
        }
    }
    Stop-ExakitService -Id "database"
}

function Invoke-CmdStop {
    param([string[]]$Scope = @())
    $id = Resolve-ExakitServiceScope -Verb "stop" -Arguments $Scope
    Assert-ExakitInstalled
    if ((-not $id -or $id -eq "database") -and -not (Test-ExakitKitDatabaseGuard)) { exit 3 }
    Initialize-ExakitLogging
    # One named service, and only that one: the bare form below is the only
    # one that touches the database without naming it. Twin of cmd_stop.
    if ($id) {
        Write-ExakitLog "INFO" "stop scoped to $id"
        if ($id -eq "database") { Stop-ExakitDatabaseScoped; return }
        Stop-ExakitServiceReported -Id $id -Scoped
        return
    }
    # Add-on services first: they talk to the database, so they should be down
    # before it goes.
    foreach ($sid in (Get-ExakitServiceIds)) {
        if ($sid -eq "database") { continue }
        Stop-ExakitServiceReported -Id $sid
    }
    switch (Get-RuntimeType) { "personal" { Stop-Personal } }
}

# Invoke-CmdRepairRuntime [-Yes] - rebuild a database that cannot be started.
#
# THE ESCAPE FROM A WEDGE. When a runtime is deployed but refuses to start, the
# installer used to skip its step as already done, fail at start, and close by
# advising a re-run that behaved the same way - a loop with no exit, and
# EXAKIT_REUSE_DB=0 never got a say because the skip happened first. Re-running
# the platform setup script IS the repair: the deployment step already knows how
# to try a start, watch it fail, and replace the deployment. Dropping the
# `runtime` tick first is what lets it be reached.
#
# DESTRUCTIVE: the deployment is replaced and its data is gone. Interactive runs
# are asked; -Yes and EXAKIT_CONFIRM_RUNTIME_REPAIR=1 pre-answer it.
# twin: cmd_repair_runtime in setup/exakit.
#
# EXIT 5 MEANS "NOT CONFIRMED, NOTHING WAS TOUCHED". Declining used to exit 0,
# so an agent handed remedies.database "exakit repair-runtime" ran it with no
# terminal, read a success code off a command that had deliberately done
# nothing, and re-polled status to find `interrupted` again - the loop AGENTS.md
# warns about, one command over. Twin of the same code in cmd_repair_runtime.
# Every bundled dataset's "loaded" record set to false, both keys, before a
# rebuild empties the database. Twin of exakit_reset_dataset_flags.
function Reset-ExakitDatasetFlags {
    if (-not (Get-Command Get-ExakitBundledDatasets -ErrorAction SilentlyContinue)) { return }
    foreach ($ds in @(Get-ExakitBundledDatasets -IncludeHidden)) {
        try {
            Set-ExakitManifestValue $ds.Flag $false
            Set-ExakitManifestValue "data.datasets.$($ds.Id).loaded" $false
        } catch { }
    }
}

function Invoke-CmdRepairRuntime {
    param([switch]$Yes, [switch]$Json)
    Assert-ExakitInstalled -Json:$Json
    $confirmed = [bool]$Yes
    if ($env:EXAKIT_CONFIRM_RUNTIME_REPAIR -eq "1") { $confirmed = $true }

    # A DATABASE OF THE USER'S IS REBUILT LIKE THE KIT'S OWN (Krishna, Q19):
    # once they let the kit use it as starter-kit-local, the kit may do
    # anything with it but remove it at uninstall. Same warning, question and
    # exit codes. The deploy step is told so in this process alone
    # ($global:ExakitRebuildOwner), and the record says `user` throughout: a
    # window closed halfway never leaves it recorded as the kit's, which an
    # uninstall would remove. Twin of the same rule in cmd_repair_runtime.
    $repairUserDb = (("" + (Get-ExakitManifestValue "runtime.type")) -eq "personal" -and ("" + (Get-ExakitManifestValue "runtime.ownership")) -eq "user")

    # A RUNNING DATABASE IS STOPPED FIRST, the user's as the kit's own: said
    # before the warning and the question, with nothing re-run and nothing
    # recorded. The deploy step says the same words to a run that gets there.
    if (("" + (Get-ExakitManifestValue "runtime.type")) -eq "personal" -and
        (Get-Command Test-PersonalDeploymentRunning -ErrorAction SilentlyContinue) -and (Test-PersonalDeploymentRunning)) {
        $repairRuns = "An Exasol database is already running on port $(Get-PersonalDbPort)."
        $repairStop = "Stop it first ('exakit stop'), then re-run the installer to deploy a fresh one - port $(Get-PersonalDbPort) stays in use while it is running: $(Get-ExakitInstallCommand)"
        if ($Json) {
            [ordered]@{
                ok = $false; status = "refused"; changed = $false
                reason = $repairRuns
                remedy = "exakit stop"
                remedy_hint = $repairStop
            } | ConvertTo-Json -Compress | Write-Output
            exit 3
        }
        Info $repairRuns
        Info $repairStop
        exit 7
    }

    $kit = Get-ExakitRepoRoot
    if (-not $kit) { Fail "Could not find the kit copy to re-run setup from. Re-run the installer instead." }
    $setup = Join-Path $kit "setup\setup-windows.ps1"
    if (-not (Test-Path $setup)) { Fail "The kit copy at $kit has no setup\setup-windows.ps1. Re-run the installer instead." }

    # Narration never shares stdout with the JSON object.
    if ($Json) {
        [Console]::Error.WriteLine("  ! This rebuilds your database from empty. Every table in it is deleted and cannot be recovered.")
    } else {
        Warn2 "This rebuilds your database from empty. Every table in it is deleted and cannot be recovered."
        Info "The bundled sample datasets are reloaded afterwards. Anything you loaded yourself is not."
        # A format the kit can load back - see the note on the shell twin.
        # `exakit sql --json` emits an {"ok","rows","row_count"} envelope that
        # nothing here ingests, so the one rescue instruction printed before a
        # command that destroys the database produced a file its owner could
        # not restore from.
        Info "If the database still answers, copy out anything you want to keep first, one table at a time:"
        Info "  exapump sql -p $($script:ExapumpProfile) -f csv 'SELECT * FROM <SCHEMA>.<TABLE>' > <TABLE>.csv"
        Info "  ...and load it back afterwards with: exakit data-load <TABLE>.csv  (the file name becomes the table name, so keep it)"
    }
    if (-not $confirmed) {
        if (-not (Confirm-ExakitPrompt "Delete everything in the database and rebuild it empty?" $false)) {
            # DECLINING A DESTRUCTIVE PROMPT IS THE SAFE ANSWER, not an error.
            # Fail() rendered it as a red error card and exited 1 - and it
            # records the reason as the last failure, so `exakit status --json`
            # then reported one on a machine where nothing had gone wrong.
            # Nothing is recorded here either - but the code is 5, not 0: "you
            # did not confirm" is not "it is repaired". Twin of the same branch
            # in cmd_repair_runtime (setup/exakit).
            if ($Json) {
                [ordered]@{
                    ok = $false; status = "declined"; reason = "not confirmed"; changed = $false
                    remedy = "exakit repair-runtime --yes"
                    remedy_hint = "this DESTROYS the database and its data - ask the user before running it"
                } | ConvertTo-Json -Compress | Write-Output
            } else {
                Info "Repair cancelled - nothing was changed."
                Info "When you are ready: exakit repair-runtime --yes (or set EXAKIT_CONFIRM_RUNTIME_REPAIR=1)"
            }
            exit 5
        }
    }

    Initialize-ExakitLogging
    # Drop the tick so the deployment step runs even on a runtime whose wedged
    # state the kit cannot yet recognise on its own.
    Remove-ExakitStepDone "runtime"
    # AND THE DATASET FLAGS: the rebuilt database is empty, and the data step
    # trusts the record whenever the database cannot be asked - which a database
    # that came up seconds ago sometimes cannot. Twin of exakit_reset_dataset_flags.
    Reset-ExakitDatasetFlags
    Info "Re-running setup\setup-windows.ps1 to rebuild the database"
    $env:EXAKIT_BANNER_SHOWN = "1"
    # The deployment step must NOT reuse what is there: it starts the kit's
    # own stopped database with no question, so a repair the user had just
    # confirmed as destructive answered itself with "keep the existing
    # database". EXAKIT_REUSE_DB=0 is "a new database": the kit's own goes to
    # the replace question below, and so does a database of the user's in this
    # confirmed rebuild. Twin of the same export in cmd_repair_runtime
    # (setup/exakit).
    $env:EXAKIT_REUSE_DB = "0"
    # AND THE DELETION'S OWN CONSENT. Declining reuse is harmless on purpose:
    # the deployment step then asks a separate DELETE question, default no -
    # so without this the repair the user had just confirmed as destructive
    # answered that second question with "no" in an unattended run and
    # repaired nothing. This command may answer it because it just asked its
    # own. Twin of the same export in cmd_repair_runtime.
    $env:EXAKIT_REPLACE_DB = "1"
    # A database of the user's: said to the deploy step, for this run alone
    # (see above).
    if ($repairUserDb) { $global:ExakitRebuildOwner = "user" }
    if ($Json) {
        # One object on stdout and nothing else: the rebuild's own narration is
        # routed to stderr. Twin of the --json branch in cmd_repair_runtime.
        # The rebuild narrates to stderr by design, and under
        # $ErrorActionPreference = "Stop" a native command's stderr is a
        # TERMINATING error before $LASTEXITCODE can be read - so a repair that
        # printed one warning and then succeeded would have surfaced as an
        # unhandled crash, on the one command whose whole job is answering
        # ok/changed as JSON. Same window as Invoke-ExakitLogged.
        $repairCode = 1
        $prevRepairEap = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            & $setup 2>&1 | ForEach-Object { [Console]::Error.WriteLine("$_") }
            $repairCode = $LASTEXITCODE
        } catch {
            [Console]::Error.WriteLine("$_")
            $repairCode = 1
        } finally {
            $ErrorActionPreference = $prevRepairEap
            $global:ExakitRebuildOwner = ""
        }
        # EXIT 0 IS NOT A DATABASE. The setup script finishes with 0 when the
        # database step was recorded as not finished (a Podman that cannot run
        # it, a deploy that failed) - the rest of the kit still installs - so
        # "repaired" is claimed only when the runtime step completed again.
        # Twin of the same check in cmd_repair_runtime.
        if ($repairCode -eq 0 -and (Test-ExakitStepDone "runtime")) {
            [ordered]@{ ok = $true; status = "repaired"; changed = $true; remedy = $null } |
                ConvertTo-Json -Compress | Write-Output
            exit 0
        }
        # REFUSED BY THE WSL CHECK BEFORE THE DESTROY: nothing was deleted, so
        # "changed": true told an agent the database was gone, and the
        # installer remedy meets the same refusal. The check's reason is the
        # runtime step's soft-failure record (Remove-ExakitStepDone above
        # cleared any older one). Twin of the same arm in cmd_repair_runtime.
        $repairWhy = "" + (Get-ExakitManifestValue "install.soft_failures.runtime.reason")
        #
        # THE REMEDY BY CAUSE, under remedy_hint like every other object: a
        # release READ below 2.7 is cleared by the WSL update; a release that
        # could not be read is not - only the user's own 'wsl --version' and
        # EXAKIT_WSL_CHECKED=1 clear it, and "wsl --update" there looped an
        # agent on a WSL already at 2.7. Same remedies as status --json.
        if ($repairWhy.Contains("WSL release could not be read") -or ($repairWhy.Contains("older than 2.7") -and $repairWhy.Contains("wsl --update"))) {
            $repairRemedy = "wsl --update"
            $repairHint = "Nothing was deleted. Run 'wsl --update' in PowerShell, then 'wsl --shutdown', and run: exakit start (if the database still does not come up, re-run: exakit repair-runtime)"
            if ($repairWhy.Contains("could not be read")) {
                $repairRemedy = "wsl --version"
                $repairHint = "If it shows 2.7 or newer, re-run with EXAKIT_WSL_CHECKED=1; otherwise run wsl --update first."
            }
            [ordered]@{
                ok = $false; status = "refused"; changed = $false
                reason = $repairWhy
                remedy = $repairRemedy
                remedy_hint = $repairHint
            } | ConvertTo-Json -Compress | Write-Output
            exit 3
        }
        if ($repairWhy) { $repairWhy = "the database was not rebuilt: $repairWhy" }
        else { $repairWhy = "the rebuild did not finish (see exakit logs)" }
        [ordered]@{
            ok = $false; status = "failed"; changed = $true
            reason = $repairWhy
            remedy = (Get-ExakitInstallCommand)
        } | ConvertTo-Json -Compress | Write-Output
        exit 3
    }
    # Same window as the --json branch above: the rebuild narrates, some of it
    # to stderr, and under "Stop" that ends the CLI with "Unexpected error"
    # instead of the setup script's own exit code.
    $prevRepairEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        & $setup
        $repairCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevRepairEap
        $global:ExakitRebuildOwner = ""
    }
    exit $repairCode
}

# $script:ExakitExasolDeployCommands - the launcher's command paths that act on
# one deployment and take --deployment-dir, from the help of launcher 2.5.0:
# every one but init and install, which create a deployment (with the kit's
# folder added they would initialize or install into the kit's own database).
# A static list, not the launcher's help asked at run time: no second
# launcher run before every command. The same list as
# EXAKIT_EXASOL_DEPLOY_COMMANDS in exakit, pinned by
# tests/personal-scenario-x-ps.ps1.
$script:ExakitExasolDeployCommands = @(
    "connect", "status", "start", "stop", "info", "deploy", "destroy", "remove",
    "config get", "config reset", "config set",
    "diag info", "diag local", "diag unlock",
    "mcp disable", "mcp enable", "mcp instructions", "mcp status",
    "shell container", "shell host",
    "sidecar config get", "sidecar config reset", "sidecar config set",
    "sidecar disable", "sidecar enable", "sidecar list", "sidecar status",
    "slc custom install", "slc custom update", "slc install", "slc list", "slc remove", "slc update")

# Get-ExasolDeployDirAt <args> - where `exakit exasol` puts the kit's
# --deployment-dir in the launcher's arguments: the number of words before it
# (the launcher-wide --auto-approve and --log-level in front, then the command
# path). -1 when the command is not one of $script:ExakitExasolDeployCommands
# (version, presets, cache, completion, help, no command at all), or when the
# user named a deployment themselves (-d, --deployment, --deployment-dir, with
# a space or =) before a `--`, which starts the words of `shell host`'s own
# command. Twin of exasol_deploy_dir_at in exakit.
function Get-ExasolDeployDirAt {
    param([string[]]$Arguments = @())
    $words = @($Arguments | ForEach-Object { "" + $_ })
    $i = 0
    while ($i -lt $words.Count) {
        $w = $words[$i]
        if ($w -ceq "--auto-approve" -or $w -clike "--auto-approve=*" -or $w -clike "--log-level=*") { $i++; continue }
        if ($w -ceq "--log-level") {
            if ($i + 1 -ge $words.Count) { return -1 }
            $i += 2
            continue
        }
        break
    }
    $len = 0
    $path = ""
    for ($k = 0; $k -lt 3 -and ($i + $k) -lt $words.Count; $k++) {
        $w = $words[$i + $k]
        if ($w -eq "" -or $w.StartsWith("-")) { break }
        if ($path) { $path = $path + " " + $w } else { $path = $w }
        if ($script:ExakitExasolDeployCommands -ccontains $path) { $len = $k + 1 }
    }
    if ($len -eq 0) { return -1 }
    for ($j = $i; $j -lt $words.Count; $j++) {
        $w = $words[$j]
        if ($w -ceq "--") { break }
        if ($w -cmatch '^(-d|--deployment(-dir)?$|--deployment(-dir)?=)') { return -1 }
    }
    return ($i + $len)
}

# Invoke-CmdExasol <args...> - `exakit exasol <args...>`: the kit's own
# Exasol Personal launcher, run with the arguments as given. That is
# the kit's own in its folder (never on PATH) in every mode, and, until its
# update, the one a 0.3.0 kit's launcher receipt names. Its output and its
# exit code are its own. Windows PowerShell 5.1 (and Legacy argument passing)
# drops an empty argument to a native program and splits on embedded quotes,
# so those are passed in a form it keeps.
# THE KIT'S OWN DATABASE BY DEFAULT: a command that acts on a deployment and
# names none (Get-ExasolDeployDirAt) gets --deployment-dir with the kit's
# folder, where it is now (Update-PersonalDeployDir), so `exakit exasol
# connect` reaches the kit's database, never the launcher's `default`. With
# no deployment recorded (no kit database yet) the arguments go as typed.
# Twin of cmd_exasol.
function Invoke-CmdExasol {
    param([string[]]$Arguments = @())
    $cli = "" + (Get-ExakitManifestValue "components.personal.ownership_path")
    $owner = "" + (Get-ExakitManifestValue "components.personal.ownership")
    # The launcher in the kit's folder is the kit's by its place, also with no
    # receipt (Sync-PersonalBinPath).
    if (Get-Command Sync-PersonalBinPath -ErrorAction SilentlyContinue) {
        Sync-PersonalBinPath
        if ($script:PersonalSeparate -and (Test-Path -LiteralPath $script:PersonalBinPath -PathType Leaf)) { $cli = "" + $script:PersonalBinPath; $owner = "kit" }
    }
    if (-not $cli -or @("kit", "user") -notcontains $owner -or -not (Test-Path -LiteralPath $cli -PathType Leaf)) {
        [Console]::Error.WriteLine("The starter kit has no Exasol launcher of its own yet. Run the installer first.")
        exit 1
    }
    $legacy = ($PSVersionTable.PSVersion.Major -lt 7) -or
        ("" + (Get-Variable -Name PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue)) -eq "Legacy"
    $at = Get-ExasolDeployDirAt -Arguments @($Arguments)
    if ($at -ge 0 -and ("" + (Get-ExakitManifestValue "runtime.deployment_dir")) -and
        (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue)) {
        Update-PersonalDeployDir
        $dir = "" + $script:PersonalDeployDir
        if ($dir) {
            $all = @($Arguments)
            $Arguments = @($all | Select-Object -First $at) + @("--deployment-dir", $dir) + @($all | Select-Object -Skip $at)
        }
    }
    $pass = @()
    foreach ($a in @($Arguments)) {
        $v = "" + $a
        if ($legacy) {
            if ($v -eq "") { $v = '""' }
            elseif ($v.Contains('"') -or ($v -match '\s' -and $v.EndsWith('\'))) { $v = '"' + ($v -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }
        }
        $pass += $v
    }
    & $cli @pass
    exit $LASTEXITCODE
}

# Invoke-CmdMigrate docker-nano [options] - the after-the-install road of the
# legacy crossing (setup\lib\legacy-crossing.ps1, Invoke-LegacyMigrateNow).
#
# Twin of cmd_migrate in setup/exakit; its header carries the whole rationale.
# The short version: the installer asks about an older kit's container database
# once, and this is for the machine that answered "skip" and wants the data
# after all, or whose container the installer never saw. What is not named on
# the command line comes from the record the crossing kept (legacy.*), then the
# old install's own record, then the machine, then an older kit's defaults.
#
# THE PASSWORD NEVER TRAVELS ON A COMMAND LINE: a file (--password-file, or the
# one an older kit recorded), EXAKIT_LEGACY_PASSWORD for a scripted run, or a
# prompt on a console. Exit codes: 0 done, 1 the copy did not finish, 2 bad
# input, 3 no deployment or no exapump, 4 not installed, 5 not confirmed.
# Invoke-CmdTlsPin [-Accept] [-Yes] [-Json] - the database's TLS pin (SEC-14):
# the fingerprint the kit recorded (trust on first use, when it deployed or
# started its own database) against the certificate the port serves now.
# Showing changes nothing. A certificate that no longer matches is a database
# redeployed outside the kit or something else answering on the port, and only
# the user can say which - so -Accept asks first (default no when replacing a
# pin, yes for a first one, no without a console), -Yes answers for a script
# that has the user's word, and the clients holding the old pin are rewritten.
# Exit codes: 0 pinned and matching, nothing pinned yet, or recorded; 2 bad
# arguments; 3 nothing answers TLS on the port; 4 not installed; 5 not
# confirmed; 6 the live certificate is not the pinned one. Twin of cmd_tls_pin.
function Invoke-CmdTlsPin {
    param([switch]$Accept, [switch]$Yes, [switch]$Json)
    if ($Yes -and -not $Accept) { Deny-ExakitInput "--yes answers the question --accept asks, and does nothing on its own: exakit tls-pin --accept --yes" }
    if ($Json) { Assert-ExakitInstalled -Json } else { Assert-ExakitInstalled }
    $dsn = "" + (Get-ExakitManifestValue "runtime.dsn")
    $script:TlsPinFp = Get-ExakitTlsFingerprint
    $script:TlsPinAt = ""
    if ($script:TlsPinFp) { $script:TlsPinAt = Get-ExakitTlsPinnedAt }
    $live = ""
    if ($dsn) {
        $parts = Split-ExakitDsn $dsn
        $live = Get-ExakitTlsLiveFingerprint -DbHost $parts[0] -Port $parts[1] -TimeoutSeconds 10
    }
    $script:TlsPinMatches = $null
    if ($script:TlsPinFp -and $live) { $script:TlsPinMatches = ($script:TlsPinFp -eq $live) }
    $orNull = { param($v) if ("$v") { "$v" } else { $null } }
    $answer = {
        param([bool]$Ok, [bool]$Changed, [string]$Status, [string]$Remedy, [string]$Hint, [int]$Code)
        if ($Json) {
            [ordered]@{
                ok          = $Ok
                status      = $Status
                pinned      = [bool]$script:TlsPinFp
                fingerprint = (& $orNull $script:TlsPinFp)
                recorded_at = (& $orNull $script:TlsPinAt)
                live        = (& $orNull $live)
                matches     = $script:TlsPinMatches
                changed     = $Changed
                dsn         = (& $orNull $dsn)
                remedy      = (& $orNull $Remedy)
                remedy_hint = (& $orNull $Hint)
            } | ConvertTo-Json -Depth 3 | Write-Output
        }
        exit $Code
    }
    if (-not $Json) {
        $pinnedText = "nothing pinned yet"
        if ($script:TlsPinFp) { $pinnedText = $script:TlsPinFp; if ($script:TlsPinAt) { $pinnedText = "$pinnedText  (since $($script:TlsPinAt))" } }
        $liveText = "nothing answers TLS on the port"
        if ($live) { $liveText = $live }
        $dsnText = "none recorded"
        if ($dsn) { $dsnText = $dsn }
        Write-Host ("  {0} {1}" -f "Database".PadRight(9), $dsnText)
        Write-Host ("  {0} {1}" -f "Pinned".PadRight(9), $pinnedText)
        Write-Host ("  {0} {1}" -f "Live".PadRight(9), $liveText)
        Write-Host ""
    }
    if (-not $live) {
        if (-not $Json) {
            $where = "the database port"
            if ($dsn) { $where = $dsn }
            Write-Host "  [x] Nothing answers TLS on ${where}: the database is not running."
            Info "Start it, then compare again: exakit start"
        }
        & $answer $false $false "not reachable" "exakit start" "the database must be up to read its certificate" 3
    }
    # The live certificate is not the pinned one, but the deployment's own on
    # disk still is: the database answering is not the user's (a container that
    # came up before its /exa mount, on an empty directory). Re-pinning would
    # trust it, so neither the comparison nor -Accept, with or without -Yes,
    # offers that. A restart brings the user's database back. Twin of the
    # same refusal in cmd_tls_pin.
    if (Test-ExakitTlsWrongDatabase $script:TlsPinFp $live) {
        if (-not $Json) {
            $portText = (Split-ExakitDsn $dsn)[1]
            Write-Host "  [x] The database answering on port $portText is not the one on disk. Its certificate on disk is still the pinned one, so re-pinning would trust the wrong database. Nothing was changed. Restart it: exakit stop, then exakit start"
        }
        & $answer $false $false "wrong database" "exakit stop" "the database answering on the port is not the one on disk: its certificate on disk is still the pinned one, so re-pinning would trust the wrong database. Nothing was changed. Restart it: run the remedy, then exakit start" 6
    }
    if (-not $Accept) {
        if (-not $script:TlsPinFp) {
            if (-not $Json) { Info "Nothing is pinned yet; clients connect without checking the certificate. Pin this one with: exakit tls-pin --accept" }
            & $answer $true $false "not pinned" "exakit tls-pin --accept" "records the certificate the port serves now (trust on first use)" 0
        }
        if ($script:TlsPinMatches) {
            if (-not $Json) { Ok "The database serves the pinned certificate." }
            & $answer $true $false "pinned" "" "" 0
        }
        if (-not $Json) {
            Write-Host "  [x] The certificate on $dsn is NOT the pinned one. Every kit client refuses it."
            Info "Either the database was redeployed outside the kit, or another process answers on the port."
            Info "Only if this is your own database, re-pin it with: exakit tls-pin --accept"
        }
        & $answer $false $false "mismatch" "exakit tls-pin --accept" "re-pin only once the user has confirmed this is their own database (a redeploy outside the kit); otherwise find what holds the port" 6
    }
    if ($script:TlsPinMatches) {
        if (-not $Json) { Ok "Already pinned to this certificate; nothing changed." }
        & $answer $true $false "pinned" "" "" 0
    }
    if (-not $Yes) {
        $confirmed = $false
        if (-not $Json) {
            if ($script:TlsPinFp) {
                Warn2 "Replacing a pin: do this only for your own database (one redeployed outside the kit), never for a process you do not recognise on the port."
                $confirmed = Confirm-ExakitPrompt "Trust the certificate the port serves now, and rewrite the clients?" $false
            } else {
                $confirmed = Confirm-ExakitPrompt "Pin the certificate the port serves now?" $true
            }
        }
        if (-not $confirmed) {
            if (-not $Json) { Info "Nothing was changed. With the user's confirmation, a script re-pins with: exakit tls-pin --accept --yes" }
            & $answer $false $false "declined" "exakit tls-pin --accept --yes" "only after the user has confirmed the certificate is their own database's" 5
        }
    }
    try { Initialize-ExakitLogging } catch { }
    $previousPin = $script:TlsPinFp
    Set-ExakitManifestValue "runtime.tls_fingerprint" $live | Out-Null
    $script:TlsPinAt = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Set-ExakitManifestValue "runtime.tls_fingerprint_at" $script:TlsPinAt | Out-Null
    $previousText = "none"
    if ($previousPin) { $previousText = $previousPin }
    Write-ExakitLog "INFO" "TLS pin: accepted by the user ($previousText -> $live)"
    $script:TlsPinFp = $live
    $script:TlsPinMatches = $true
    if ($Json) {
        $quiet = $script:ExakitQuietDetail
        $script:ExakitQuietDetail = $true
        try { & { Update-ExakitTlsPinnedClients } *> $null } finally { $script:ExakitQuietDetail = $quiet }
    } else {
        Update-ExakitTlsPinnedClients
        Ok "Pinned. The kit's clients now accept only this certificate."
    }
    & $answer $true $true "pinned" "" "" 0
}

function Invoke-CmdMigrate {
    param([string[]]$Arguments = @())
    $argv = @($Arguments)
    $json = ($argv -contains "--json" -or $argv -contains "-j")
    $usage = "exakit migrate docker-nano [--container NAME] [--engine docker|podman] [--dsn HOST:PORT] [--user USER] [--password-file PATH] [--yes] [--json]"
    # A refusal in JSON is an object with rejected: true and exit 2, the shape
    # `exakit sql` already answers with, so one parser reads both.
    function Deny-MigrateInput([string]$Msg) {
        if ($json) {
            [ordered]@{ ok = $false; error = $Msg; remedy = $null; rejected = $true } | ConvertTo-Json -Compress | Write-Output
            exit 2
        }
        Write-Host ""; Write-Host "  [x] $Msg"; exit 2
    }
    $source = ""
    if ($argv.Count -gt 0) { $source = "" + $argv[0] }
    $rest = @()
    if ($source -eq "docker-nano") { $rest = @($argv | Select-Object -Skip 1) }
    elseif (-not $source -or $source.StartsWith("-")) { Deny-MigrateInput "migrate needs a source. The one there is: $usage" }
    else { Deny-MigrateInput "Unknown migration source '$source' (known: docker-nano)." }

    $yes = $false; $container = ""; $engine = ""; $dsn = ""; $user = ""; $pwFile = ""
    for ($i = 0; $i -lt $rest.Count; $i++) {
        $a = "" + $rest[$i]
        $name = $a; $value = $null
        if ($a -match '^(--[a-z-]+)=(.*)$') { $name = $Matches[1]; $value = $Matches[2] }
        # A value flag takes the next token when it was not written as --flag=value.
        $takesValue = ($name -in @("--container", "--engine", "--dsn", "--user", "--password-file"))
        if ($takesValue -and $null -eq $value) { $i++; if ($i -lt $rest.Count) { $value = "" + $rest[$i] } else { $value = "" } }
        switch ($name) {
            "--container"     { if (-not $value) { Deny-MigrateInput "--container needs the container's name." }; $container = $value }
            "--engine"        { if (-not $value) { Deny-MigrateInput "--engine needs docker or podman." }; $engine = $value }
            "--dsn"           { if (-not $value) { Deny-MigrateInput "--dsn needs HOST:PORT." }; $dsn = $value }
            "--user"          { if (-not $value) { Deny-MigrateInput "--user needs a database user." }; $user = $value }
            "--password-file" { if (-not $value) { Deny-MigrateInput "--password-file needs a path." }; $pwFile = $value }
            "--password"      { Deny-MigrateInput "A password does not go on the command line, where every process can read it. Put it in a file and pass --password-file <path>, set EXAKIT_LEGACY_PASSWORD, or answer the prompt." }
            "--yes"           { $yes = $true }
            "-y"              { $yes = $true }
            "-Yes"            { $yes = $true }
            "--json"          { }
            "-j"              { }
            default           { Deny-MigrateInput "Unknown option '$a' for migrate (supported: --container, --engine, --dsn, --user, --password-file, --yes, --json)." }
        }
    }
    if ($engine -and $engine -notin @("docker", "podman")) { Deny-MigrateInput "--engine must be docker or podman, not '$engine'." }
    if ($dsn -and $dsn -notmatch ':[0-9]+$') { Deny-MigrateInput "--dsn must be HOST:PORT, e.g. 127.0.0.1:8563." }
    function Test-NonEmptyFile([string]$Path) { return ($Path -and (Test-Path $Path) -and (Get-Item $Path).Length -gt 0) }
    if ($pwFile -and -not (Test-NonEmptyFile $pwFile)) { Deny-MigrateInput "--password-file: $pwFile is missing or empty." }

    Assert-ExakitInstalled -Json:$json
    # One answer for a failure BEFORE the copy: the same three keys every state
    # query carries, exit 3 - the code for "installed, but not usable for this".
    function Deny-MigrateState([string]$Status, [string]$Msg, [string]$Remedy) {
        if ($json) {
            [ordered]@{ ok = $false; installed = $true; status = $Status; error = $Msg; remedy = $Remedy } | ConvertTo-Json -Compress | Write-Output
            exit 3
        }
        Write-ExakitError $Msg
        Info "Then: $Remedy"
        exit 3
    }
    if ((Get-RuntimeType) -ne "personal") {
        Deny-MigrateState "no database" "This install has no Exasol Personal deployment to copy into yet." (Get-ExakitInstallCommand)
    }
    if (-not (Get-Command Invoke-LegacyMigrateNow -ErrorAction SilentlyContinue)) {
        Fail "This kit copy has no setup\lib\legacy-crossing.ps1, which migrate runs. Re-run the installer to repair the copy."
    }

    # What was named, then what the crossing remembered (legacy.*), then the old
    # install's own record - runtime.* is only the OLD database's when the
    # record still says the runtime is a container - then the machine.
    $legacyRt = Test-ExakitLegacyRuntimeRecorded
    function Get-Remembered([string]$Key) { return "" + (Get-ExakitManifestValue "legacy.$Key") }
    function Get-OldRecord([string]$Key) { if ($legacyRt) { return "" + (Get-ExakitManifestValue "runtime.$Key") }; return "" }
    if (-not $container) { $container = Get-Remembered "container" }
    if (-not $container) { $container = Get-OldRecord "container" }
    if (-not $container) { $container = "exasol-nano" }
    $volume = Get-Remembered "volume"
    if (-not $volume) { $volume = Get-OldRecord "volume" }
    if (-not $user) { $user = Get-Remembered "user" }
    if (-not $user) { $user = Get-OldRecord "user" }
    if (-not $user) { $user = "sys" }
    $probeTimeout = 20
    if ($env:EXAKIT_ENGINE_PROBE_TIMEOUT) { $probeTimeout = [int]$env:EXAKIT_ENGINE_PROBE_TIMEOUT }
    if (-not $engine) { $engine = Get-Remembered "engine" }
    if (-not $engine) { $engine = Get-OldRecord "engine" }
    if (-not $engine) {
        # Whichever engine on this machine knows a container by that name.
        foreach ($candidate in @("docker", "podman")) {
            $bin = Get-Command $candidate -ErrorAction SilentlyContinue
            if (-not $bin) { continue }
            $probe = Invoke-ExakitBounded -FilePath $bin.Source -Arguments @("container", "inspect", $container) -TimeoutSeconds $probeTimeout
            if ($null -ne $probe -and "$probe".Trim() -ne "") { $engine = $candidate; break }
        }
        if (-not $engine) {
            Deny-MigrateState "no container" "Neither docker nor podman on this machine has a container named '$container'." "exakit migrate docker-nano --engine docker --container <name>   (list them with: docker ps -a, or podman ps -a)"
        }
    }
    if (-not $dsn) { $dsn = Get-Remembered "dsn" }
    if (-not $dsn) { $dsn = Get-OldRecord "dsn" }
    if (-not $dsn) {
        # The port the container publishes for 8563, as the engine reports it
        # ("127.0.0.1:8563", or "0.0.0.0:8563" - either way the host is local).
        $port = "8563"
        $engineBin = Get-Command $engine -ErrorAction SilentlyContinue
        if ($engineBin) {
            $portOut = "" + (Invoke-ExakitBounded -FilePath $engineBin.Source -Arguments @("port", $container, "8563/tcp") -TimeoutSeconds $probeTimeout)
            foreach ($line in ($portOut -split "`n")) {
                $line = $line.Trim()
                if ($line -and -not $line.StartsWith("[")) { $port = $line.Substring($line.LastIndexOf(":") + 1); break }
            }
        }
        if ($port -notmatch '^[0-9]+$') { $port = "8563" }
        $dsn = "127.0.0.1:$port"
    }
    # The password: a named file, the environment, the recorded file, the
    # credential an older kit kept, and last a prompt - on a console only.
    $script:LegacyPassword = ""
    $passwordFile = ""
    if ($pwFile) {
        $passwordFile = $pwFile
    } elseif (-not $env:EXAKIT_LEGACY_PASSWORD) {
        $pf = Get-Remembered "password_file"
        if (-not (Test-NonEmptyFile $pf)) { $pf = Get-OldRecord "password_file" }
        if (-not (Test-NonEmptyFile $pf)) { $pf = Join-Path $script:CredsDir "nano_sys_password" }
        if (Test-NonEmptyFile $pf) {
            $passwordFile = $pf
        } elseif ((-not $json) -and (Test-ExakitInteractive)) {
            Write-Host ("    ? Password of the {0} user in the old database (not shown): " -f $user) -NoNewline
            # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
            Clear-ExakitKeyBuffer
            $secure = Read-Host -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
            try { $script:LegacyPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
            if (-not $script:LegacyPassword) { Deny-MigrateInput "No password was given." }
        } else {
            Deny-MigrateState "no password" "The old database's password is not on file, and there is no console to ask on." "exakit migrate docker-nano --password-file <path>   (a file holding only the password; or set EXAKIT_LEGACY_PASSWORD)"
        }
    }
    # The module reads these; names and paths only, never the password itself.
    $env:EXAKIT_LEGACY_CONTAINER = $container
    $env:EXAKIT_LEGACY_ENGINE = $engine
    $env:EXAKIT_LEGACY_DSN = $dsn
    $env:EXAKIT_LEGACY_USER = $user
    if ($volume) { $env:EXAKIT_LEGACY_VOLUME = $volume }
    if ($passwordFile) { $env:EXAKIT_LEGACY_PASSWORD_FILE = $passwordFile }

    Initialize-ExakitLogging
    # The module returns its code on the success stream and narrates through the
    # host; the last integer is the code. Under --json the narration is routed
    # to stderr so stdout carries one object and nothing else.
    $prevEap = $ErrorActionPreference
    $rc = 1
    try {
        $ErrorActionPreference = "Continue"
        if ($json) {
            $items = @(Invoke-LegacyMigrateNow -Yes:$yes 6>&1)
            foreach ($item in $items) {
                if ($item -is [int]) { $rc = $item } else { [Console]::Error.WriteLine("$item") }
            }
        } else {
            foreach ($item in @(Invoke-LegacyMigrateNow -Yes:$yes)) { if ($item -is [int]) { $rc = $item } }
        }
    } finally {
        $ErrorActionPreference = $prevEap
        $script:LegacyPassword = ""
    }
    if ($json) {
        $st = $script:LegacyMigrateStatus
        if (-not $st) { $st = "failed" }
        $remedy = $null
        if ($script:LegacyMigrateRemedy) { $remedy = $script:LegacyMigrateRemedy }
        if ($st -eq "declined") { $remedy = "exakit migrate docker-nano --yes" }
        [ordered]@{
            ok              = ($st -in @("done", "nothing"))
            installed       = $true
            status          = $st
            container       = $container
            engine          = $engine
            dsn             = $dsn
            copied_out      = [int]$script:LegacyExported
            restored        = [int]$script:LegacyRestored
            left_alone      = [int]$script:LegacySkipped
            failed          = [int]$script:LegacyRestoreFailed
            sample_left_out = @($script:LegacySampleIds -split "," | Where-Object { $_ })
            reason          = $(if ($script:LegacyMigrateReason) { $script:LegacyMigrateReason } else { $null })
            remedy          = $remedy
        } | ConvertTo-Json -Compress | Write-Output
    }
    exit $rc
}

# Get-ExakitExapumpProfileDirs - every directory an exapump profile store could
# be sitting in on this machine, newest convention first.
#
# THE WRITER AND THE REMOVER USED TO DISAGREE. exapump.ps1 resolves its config
# from Get-ExakitProfileHome (%USERPROFILE%), because that is where exapump.exe
# itself looks; uninstall deleted $HOME\.exapump, because PowerShell's $HOME is
# what it had always used. On an ordinary machine the two are the same path and
# nothing showed. On a domain-joined machine with a redirected home they are
# not, and `exakit uninstall` reported success while leaving config.toml -- a
# file holding an ADMIN connection string -- on disk.
#
# Both are returned, deduplicated: the current location, and the legacy one an
# older kit on this same machine may have written. Twin note: the sh side has no
# equivalent, because $HOME is the only home a POSIX shell has.
function Get-ExakitExapumpProfileDirs {
    $dirs = @()
    foreach ($base in @((Get-ExakitProfileHome), $HOME)) {
        if (-not $base) { continue }
        $candidate = Join-Path $base ".exapump"
        if ($dirs -notcontains $candidate) { $dirs += $candidate }
    }
    return $dirs
}

# Invoke-ExakitUninstallRun -DryRun - remove every artifact the kit installs, in
# dependency order: the local database and ALL its data, the managed MCP client
# configs, the installed AI skills, the exapump profile, the kit home, and the
# CLI binaries. With -DryRun it prints the plan and changes nothing. Mirrors
# exakit_uninstall_run in setup/lib/common.sh. uv/uvx (a shared tool) and the
# PATH entry are intentionally left in place and only reported.
# Test-ExakitSafeUninstallTarget <path> - is this a path the uninstall may
# delete? Twin of _un_safe_target in common.sh.
#
# EXAKIT_HOME IS TAKEN FROM THE ENVIRONMENT, and this side handed it straight
# to Remove-Item -Recurse -Force with no check at all. The kit's own OneDrive
# notice tells people to "set EXAKIT_HOME to a folder on a local drive", so
# EXAKIT_HOME=D:\ or EXAKIT_HOME=D:\work is one literal reading away, and
# -Yes skips the only prompt. The same questions as the shell side: fully
# qualified (not "C:x" or "\x", which depend on the current drive or
# directory), not a drive or share root, not the user's home, and
# recognisable as a directory this kit built - or empty.
function Test-ExakitSafeUninstallTarget([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ([System.IO.Path]::DirectorySeparatorChar -eq '\') {
        if ($Path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\/]+[\\/][^\\/]+)') { return $false }
    } elseif (-not $Path.StartsWith('/')) {
        # pwsh on macOS/Linux (the CI legs and the tests): rooted means "/...".
        return $false
    }
    try { $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/') } catch { return $false }
    $root = [System.IO.Path]::GetPathRoot($full)
    if ((-not $root) -or ($full -ieq $root.TrimEnd('\', '/'))) { return $false }
    foreach ($homeDir in @($HOME, $env:USERPROFILE, $script:ExakitHomeBase)) {
        if (-not $homeDir) { continue }
        try { $homeFull = [System.IO.Path]::GetFullPath($homeDir).TrimEnd('\', '/') } catch { continue }
        if ($full -ieq $homeFull) { return $false }
    }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return $false }
    foreach ($marker in @("manifest.json", "logs", "cache", "credentials", "kit", "mcp", "backups",
                          "libexec", "workflows", "migration", ".last-failure", ".install.lock")) {
        if (Test-Path -LiteralPath (Join-Path $full $marker)) { return $true }
    }
    # Nothing of ours in it. Empty is still fine, and so is a home holding only
    # the work an earlier uninstall kept (step 5: notebooks, mlflow,
    # dash-server\instance); anything else is not.
    $anyEntry = Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.PSIsContainer -and $_.Name -in @("notebooks", "mlflow", "dash-server")) } | Select-Object -First 1
    return ($null -eq $anyEntry)
}

# Test-ExakitUninstallKeepsNotebooks - a full uninstall keeps the user's own work
# in the kit home, not the kit's: their notebooks (notebooks), their MLflow runs,
# registry and artifacts (mlflow) and their dashboards (dash-server\instance). A
# reinstall picks all three up again. EXAKIT_UNINSTALL_NOTEBOOKS=remove takes them
# too. Not $script:ExakitUninstallFull: that only tells add-on hooks a full
# uninstall is under way. Twin of _un_keep_notebooks in exakit_uninstall_run.
function Test-ExakitUninstallKeepsNotebooks {
    if ("$env:EXAKIT_UNINSTALL_NOTEBOOKS".ToLower() -eq "remove") { return $false }
    foreach ($work in @("notebooks", "mlflow", "dash-server\instance")) {
        if (Test-Path -LiteralPath (Join-Path $script:ExakitHome $work) -PathType Container) { return $true }
    }
    return $false
}

# Get-ExakitUninstallKeptWork - the kept folders that exist, as a reader names them.
function Get-ExakitUninstallKeptWork {
    $said = @()
    if (Test-Path -LiteralPath (Join-Path $script:ExakitHome "notebooks") -PathType Container) { $said += "notebooks" }
    if (Test-Path -LiteralPath (Join-Path $script:ExakitHome "mlflow") -PathType Container) { $said += "MLflow runs and models" }
    if (Test-Path -LiteralPath (Join-Path $script:ExakitHome "dash-server\instance") -PathType Container) { $said += "dashboards" }
    return ($said -join ", ")
}

# Write-ExakitUninstallLeftoverReport - say what of the database survived a
# teardown, and the one command that removes it (Remove-Personal leaves both in
# $script:PersonalTeardownLeftovers / $script:PersonalTeardownRemedy). Twin of
# _exakit_uninstall_leftover_report in common.sh.
function Write-ExakitUninstallLeftoverReport {
    Write-Host "      [x] The database was NOT removed. Still on this machine:" -ForegroundColor Red
    Write-ExakitLog "ERROR" "The database was NOT removed."
    $left = @($script:PersonalTeardownLeftovers)
    if ($left.Count -eq 0) { $left = @("the local Exasol Personal deployment") }
    foreach ($line in $left) { Info "  $line" }
    # Only a remedy that removes the deployment folder deletes data: a
    # container alone is stopped by it and the files stay. Twin of
    # _exakit_uninstall_leftover_report.
    if ($script:PersonalTeardownRemedy) {
        if ("$($script:PersonalTeardownRemedy)".Contains("Remove-Item -Recurse")) {
            Info "Remove it with this PowerShell command (it deletes the database and all its data):"
        } else {
            Info "Stop it with this PowerShell command, only if it is yours to stop (it deletes no data):"
        }
        Info "  $($script:PersonalTeardownRemedy)"
    }
}

# Invoke-ExakitUninstallKitImages -DryRun - the container images the database
# used. Twin of _exakit_uninstall_kit_images in common.sh.
#
# The launcher deploys the database into Docker or Podman, and the engine keeps
# what it pulled: exasol/nano (~800 MB) was still on a Windows machine after a
# full uninstall, and nothing on screen said so. Only that repository is ever
# touched (podman spells it docker.io/exasol/...; rmi gets the exact reference
# the engine listed), every tag of it including <none>, and `rmi` runs
# WITHOUT -f: an image a container still uses stays, with the one command that
# removes it later. Every engine call is bounded, so a hung engine cannot stall
# the uninstall.
# The Federation kit pulls two more through the launcher, into the same
# engine: the MCP server beside the database (exasol/mcp-server, pulled by
# digest, so it is listed as <none>) and the script language containers a
# first `exakit connect` installs (exasol/script-language-container, ~1 GB for
# Java). Both were left behind. Only these exact repositories, the same rules.
# And only the images THIS deployment ran from, on its own engine (audit
# LNX-01): another installation can share the engine (a WSL kit and this one on
# one Docker Desktop), so only the engine the kit recorded is asked, and only
# the images Get-ExakitUninstallKitImageIds found the deployment using before
# its teardown are removed. Any other image of these repositories is kept, and
# said so.
#
# Get-ExakitUninstallKitImageIds - the images this deployment ran from, read
# while it is still there: @{ Engine; Ids }. The ids are those of its own
# containers (exasol-db-<id> and its sidecars, running or stopped) and of every
# image its launcher state names (installedSlcs in .exasolLauncherState.json,
# the sidecars in sidecars.yaml). Read-only; every engine call is bounded.
# Twin of _exakit_uninstall_kit_image_ids in common.sh.
function Get-ExakitUninstallKitImageIds {
    $record = @{ Engine = ""; Ids = @() }
    if (Get-Command Get-PersonalEngineRecorded -ErrorAction SilentlyContinue) { $record.Engine = "" + (Get-PersonalEngineRecorded) }
    else { $record.Engine = "" + (Get-ExakitManifestValue "runtime.engine") }
    if ($record.Engine -ne "docker" -and $record.Engine -ne "podman") { $record.Engine = ""; return $record }
    $engine = Get-Command $record.Engine -ErrorAction SilentlyContinue | Select-Object -First 1
    if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
    $dir = "" + $script:PersonalDeployDir
    if (-not $engine -or -not $dir -or -not (Test-Path -LiteralPath $dir)) { return $record }
    $raw = @()
    $id = Read-PersonalDeploymentId -Dir $dir
    if ($id -and $id -ne "local") {
        $names = Invoke-ExakitBounded -FilePath $engine.Source -TimeoutSeconds 30 `
            -Arguments @("ps", "-a", "--filter", "name=exasol-db-$id", "--format", "{{.Names}}")
        foreach ($ctr in @(("" + $names) -split "`r?`n")) {
            $ctr = $ctr.Trim()
            # The filter matches a part of the name: exasol-db-<id>2 is another deployment's.
            if ($ctr -ne "exasol-db-$id" -and -not $ctr.StartsWith("exasol-db-$id-sidecar-")) { continue }
            $raw += ("" + (Invoke-ExakitBounded -FilePath $engine.Source -TimeoutSeconds 30 -Arguments @("inspect", "--format", "{{.Image}}", $ctr)))
        }
    }
    $refs = @()
    $state = Join-Path $dir ".exasolLauncherState.json"
    if (Test-Path -LiteralPath $state) {
        $text = "" + (Get-Content -Raw -LiteralPath $state -ErrorAction SilentlyContinue)
        foreach ($m in [regex]::Matches($text, '"image"\s*:\s*"([^"]+)"')) { $refs += $m.Groups[1].Value }
    }
    $sidecars = Join-Path $dir "sidecars.yaml"
    if (Test-Path -LiteralPath $sidecars) {
        foreach ($line in @(Get-Content -LiteralPath $sidecars -ErrorAction SilentlyContinue)) {
            if ($line -match '^\s*image:\s*["'']?([^"'' ]+)') { $refs += $Matches[1] }
        }
    }
    foreach ($ref in $refs) {
        if (-not $ref) { continue }
        $raw += ("" + (Invoke-ExakitBounded -FilePath $engine.Source -TimeoutSeconds 30 -Arguments @("image", "inspect", "--format", "{{.Id}}", $ref)))
    }
    $ids = @()
    foreach ($line in @(($raw -join "`n") -split "`r?`n")) {
        $one = $line.Trim()
        if ($one.StartsWith("sha256:")) { $one = $one.Substring(7) }
        if ($one -cmatch '^[0-9a-z]+$' -and $ids -notcontains $one) { $ids += $one }
    }
    $record.Ids = $ids
    return $record
}

# Invoke-ExakitUninstallKitImages -DryRun -Record - -Record is what
# Get-ExakitUninstallKitImageIds answered before the teardown.
function Invoke-ExakitUninstallKitImages {
    param([switch]$DryRun, $Record = $null)
    $kitRepos = @("exasol/nano", "exasol/mcp-server", "exasol/script-language-container")
    $recordedEngine = ""
    $recordedIds = @()
    if ($Record) { $recordedEngine = "" + $Record.Engine; $recordedIds = @($Record.Ids) }
    $anyEngine = $false
    foreach ($engineName in @($recordedEngine | Where-Object { $_ })) {
        $engine = Get-Command $engineName -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $engine) { continue }
        $anyEngine = $true
        $list = Invoke-ExakitBounded -FilePath $engine.Source -TimeoutSeconds 30 `
            -Arguments @("images", "--format", "{{.Repository}}|{{.Tag}}|{{.ID}}|{{.Size}}")
        if ($null -eq $list) {
            Info "Could not ask $engineName for the kit's container images (is it running?); check later with: $engineName images exasol/*"
            continue
        }
        $gone = @()
        $kept = @()
        $keptRefs = @()
        $seenIds = @{}
        # Tagged rows first, then <none> rows: every tag of an image is removed
        # by its own name (an image with two tags needs both, or it stays), and
        # a <none> row whose id a tag already covered is skipped (podman lists
        # one image twice when it carries a tag AND a <none> row).
        $allLines = @(("" + $list) -split "`r?`n")
        $taggedLines = @($allLines | Where-Object { $p = $_.Trim() -split '\|'; $p.Count -ge 2 -and $p[1] -and $p[1] -ne "<none>" })
        $noneLines = @($allLines | Where-Object { $p = $_.Trim() -split '\|'; $p.Count -ge 2 -and (-not $p[1] -or $p[1] -eq "<none>") })
        foreach ($line in ($taggedLines + $noneLines)) {
            $parts = $line.Trim() -split '\|'
            if ($parts.Count -lt 3) { continue }
            $listed = $parts[0]
            $repo = $listed
            if ($repo.StartsWith("docker.io/")) { $repo = $repo.Substring(10) }
            if ($kitRepos -notcontains $repo) { continue }
            # podman lists one image twice when it carries a tag AND a <none>
            # row; one rmi handles it, and the second row is not "kept".
            $isNone = (-not $parts[1]) -or ($parts[1] -eq "<none>")
            if ($isNone -and $parts[2] -and $seenIds.ContainsKey($parts[2])) { continue }
            if ($parts[2]) { $seenIds[$parts[2]] = $true }
            $tag = $parts[1]
            $size = ""
            if ($parts.Count -ge 4) { $size = $parts[3] }
            $name = "${repo}:$tag"
            # A dangling image has no tag to name it by; its id is the handle.
            # Otherwise the exact reference the engine listed (docker.io/...
            # under podman).
            $ref = "${listed}:$tag"
            if ((-not $tag) -or ($tag -eq "<none>")) { $ref = $parts[2] }
            # A <none> row whose id another repository also names (the user
            # tagged the kit's image): podman's rmi by id deletes an image
            # with a single name, the user's tag with it. Kept.
            if ($ref -eq $parts[2]) {
                $foreign = @($allLines | Where-Object {
                    $q = $_.Trim() -split '\|'
                    $qr = $q[0]
                    if ($qr.StartsWith("docker.io/")) { $qr = $qr.Substring(10) }
                    $q.Count -ge 3 -and $q[2] -eq $parts[2] -and ($kitRepos -notcontains $qr) })
                if ($foreign.Count -gt 0) {
                    Info "Kept image $name (id $($parts[2])): it also carries another repository's tag."
                    continue
                }
            }
            # Not one this deployment ran from: it may be another
            # installation's on the same engine. Kept.
            $ours = $false
            if ($parts[2]) { foreach ($rid in $recordedIds) { if ($rid.StartsWith($parts[2])) { $ours = $true; break } } }
            if (-not $ours) {
                Info "Kept image ${name}: the kit has no record that its database used it, so it may be another installation's. If nothing uses it, remove it with: $engineName rmi $ref"
                continue
            }
            if ($DryRun) {
                $sizeNote = ""
                if ($size) { $sizeNote = " ($size)" }
                Info "  will remove: $engineName image $name$sizeNote"
                continue
            }
            $rmi = Invoke-ExakitBounded -FilePath $engine.Source -TimeoutSeconds 60 -Arguments @("rmi", $ref)
            if ($null -ne $rmi) {
                # One name per repository on the ok line, however many tags went.
                $label = $repo
                if ($repo -eq "exasol/script-language-container") { $label = "script-language-container" }
                if ($gone -notcontains $label) { $gone += $label }
            }
            else {
                Info "Kept image ${name}: $engineName did not remove it (a container may still use it, or $engineName did not answer). Remove it later with: $engineName rmi $ref"
                $label = $repo
                if ($repo -eq "exasol/script-language-container") { $label = "script-language-container" }
                if ($kept -notcontains $label) { $kept += $label }
                $keptRefs += $ref
            }
        }
        if ((-not $DryRun) -and $gone.Count -gt 0) {
            # In the fixed repository order, whatever order the engine listed them.
            $ordered = @($kitRepos | ForEach-Object { if ($_ -eq "exasol/script-language-container") { "script-language-container" } else { $_ } } | Where-Object { $gone -contains $_ })
            OkStep "Container images removed ($engineName): $($ordered -join ', ')"
        }
        # THE ONES IT KEPT ARE SAID TOO, on one line that outlives the quiet
        # run. The dry run listed them as "will remove"; the real run's "Kept
        # image" lines above go only to the log, which leaves with the kit
        # home, so an image another container still used (the WSL kit on the
        # same Docker Desktop) stayed without a word (W1-03). Twin of
        # _kim_kept in _exakit_uninstall_kit_images.
        if ((-not $DryRun) -and $kept.Count -gt 0) {
            InfoStep "Container images kept ($engineName): $($kept -join ', '). $engineName did not remove them (a container may still use them, or $engineName did not answer). Remove them later with: $engineName rmi $($keptRefs -join ' ')"
        }
    }
    if (-not $anyEngine) {
        if (-not (Get-Command docker -ErrorAction SilentlyContinue) -and -not (Get-Command podman -ErrorAction SilentlyContinue)) {
            Info "Neither Docker nor Podman was found, so the kit's container images were not checked."
        } elseif ($recordedEngine) {
            Info "$recordedEngine, the engine the database ran on, was not found, so the kit's container images were not checked."
        } else {
            Info "The kit has no record of the engine the database ran on, so its container images were kept. Check them with: docker images exasol/* (or podman images exasol/*)"
        }
    }
}

# Get-ExakitUninstallOtherRuns - every OTHER exakit run of this kit still
# alive, as objects with Pid and Command. Twin of _exakit_uninstall_other_runs.
#
# An `exakit connect` left open in another window kept running while a full
# uninstall deleted the kit from under it, and nothing said it was there. A
# run is this kit's when a PowerShell's command line names the kit's own
# exakit.ps1 (exakit.cmd starts one). An idle cmd.exe naming exakit.cmd is not
# a run, nor is an editor with the file open. This process, its parents (the
# exakit.cmd -> powershell chain) and its own children are not "other".
# Read-only: nothing is ever stopped.
function Get-ExakitUninstallOtherRuns {
    $targets = @((Join-Path $script:ExakitHome "kit\setup\exakit.ps1"))
    if ($PSCommandPath) { $targets += $PSCommandPath }
    try { $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop) } catch { return @() }
    $byId = @{}
    foreach ($p in $procs) { $byId[[int]$p.ProcessId] = $p }
    $mine = @{}
    $cur = [int]$PID
    for ($k = 0; $k -lt 64 -and $cur -and -not $mine.ContainsKey($cur); $k++) {
        $mine[$cur] = $true
        if (-not $byId.ContainsKey($cur)) { break }
        $cur = [int]$byId[$cur].ParentProcessId
    }
    $out = @()
    foreach ($p in $procs) {
        $id = [int]$p.ProcessId
        if ($mine.ContainsKey($id)) { continue }
        $name = ("" + $p.Name).ToLowerInvariant()
        if ($name -ne "powershell.exe" -and $name -ne "pwsh.exe") { continue }
        $cl = "" + $p.CommandLine
        $at = -1
        $hit = ""
        foreach ($t in $targets) {
            if (-not $t) { continue }
            $i = $cl.IndexOf($t, [System.StringComparison]::OrdinalIgnoreCase)
            if ($i -ge 0) { $at = $i; $hit = $t; break }
        }
        if ($at -lt 0) { continue }
        $q = [int]$p.ParentProcessId
        $child = $false
        for ($k = 0; $k -lt 64 -and $q; $k++) {
            if ($q -eq [int]$PID) { $child = $true; break }
            if (-not $byId.ContainsKey($q)) { break }
            $q = [int]$byId[$q].ParentProcessId
        }
        if ($child) { continue }
        $rest = $cl.Substring($at + $hit.Length).Trim().Trim('"').Trim()
        $words = @($rest -split '\s+' | Where-Object { $_ } | Select-Object -First 3)
        $out += [pscustomobject]@{ Pid = $id; Command = ((@("exakit") + $words) -join " ") }
    }
    return $out
}

# Test-ExakitUninstallBlocked - name every other exakit run still alive;
# $true when there is one (the uninstall must not start).
function Test-ExakitUninstallBlocked {
    $runs = @(Get-ExakitUninstallOtherRuns)
    foreach ($r in $runs) {
        Warn2 "exakit is still running in another window: $($r.Command) (pid $($r.Pid)). Close it, then run exakit uninstall again."
    }
    return ($runs.Count -gt 0)
}

# Get-ExakitUninstallOwnerUserDb - the folder name of the database the user let
# the kit use (runtime.ownership "user"), when the uninstall keeps it and the
# kit may still act on it: the recorded folder is the one in use
# (Get-ExakitPersonalDbState is "") and it is on disk. "" for every other
# database: the kit's own (destroyed), one with no receipt, or a deployment of
# the user's found where the kit's was, whose logins the kit never made. Twin
# of _exakit_uninstall_owner_user_db in common.sh.
function Get-ExakitUninstallOwnerUserDb {
    if (("" + (Get-ExakitManifestValue "runtime.type")) -ne "personal") { return "" }
    if (("" + (Get-ExakitManifestValue "runtime.ownership")) -ne "user") { return "" }
    $state = "unknown"
    try { $state = "" + (Get-ExakitPersonalDbState) } catch { $state = "unknown" }
    if ($state) { return "" }
    if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
    $dir = "" + $script:PersonalDeployDir
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return "" }
    return (Split-Path -Leaf $dir)
}

# Invoke-ExakitUninstallKitLogins -Database <name> [-DryRun] - SEC-01: what the
# kit made inside a database the user let it use goes, the database stays. The
# SQL lives once, in marketplace\kit_logins.py (its own comment says what it
# drops, keeps and prints); this renders its lines with the kit's marks. A dry
# run lists the steps and asks no database. A database that is not running is
# never started: the module prints the statements to run later. Never fatal:
# the uninstall goes on either way. Twin of _exakit_uninstall_kit_logins in
# common.sh.
function Invoke-ExakitUninstallKitLogins {
    param([Parameter(Mandatory)][string]$Database, [switch]$DryRun)
    $module = Join-Path (Join-Path (Get-ExakitMarketplaceRoot) "marketplace") "kit_logins.py"
    if (-not (Test-Path -LiteralPath $module)) { return }
    if ($DryRun) { $arguments = @("plan") } else { $arguments = @("drop") }
    $arguments += @("--home", $script:ExakitHome, "--database", $Database)
    $result = $null
    try { $result = Invoke-ExakitPythonFile -Path $module -Arguments $arguments } catch { $result = $null }
    $lines = @()
    $code = -1
    if ($result) { $lines = @($result.Lines); $code = $result.Code }
    foreach ($line in $lines) {
        $text = "$line"
        $space = $text.IndexOf(" ")
        if ($space -lt 1) { continue }
        $body = $text.Substring($space + 1)
        switch -CaseSensitive ($text.Substring(0, $space)) {
            "PLAN" { Info "  will remove: $body" }
            "OK"   { OkStep $body }
            "WARN" { Warn2 $body }
            "INFO" { if ($DryRun) { Info "  $body" } else { InfoStep $body } }
        }
    }
    if ($code -notin @(0, 1, 3) -and $lines.Count -eq 0) {
        Warn2 "The kit's logins in your database '$Database' could not be checked, so they were not removed."
    }
}

# Get-ExakitUninstallLauncherUsers - the deployments beside the kit's own that
# use the kit's Exasol Personal launcher, by folder name (D4). Read before
# anything is destroyed: once the kit's own is gone, the folder in use can
# resolve to one of the user's. A deployment is a folder holding the
# launcher's state (.exasolLauncherState.json, or deployment.json): a stray
# file or an empty folder needs no launcher to go. Twin of
# _exakit_uninstall_launcher_users bin in common.sh (Windows has no private
# launcher).
function Get-ExakitUninstallLauncherUsers {
    $names = @()
    $others = @()
    if (Get-Command Get-PersonalOtherDeployments -ErrorAction SilentlyContinue) {
        try { $others = @(Get-PersonalOtherDeployments) } catch { $others = @() }
    }
    foreach ($entry in $others) {
        $path = "" + $entry
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Container)) { continue }
        if (-not ((Test-Path -LiteralPath (Join-Path $path ".exasolLauncherState.json") -PathType Leaf) -or
                  (Test-Path -LiteralPath (Join-Path $path "deployment.json") -PathType Leaf))) { continue }
        $name = Split-Path -Leaf $path
        if ($names -notcontains $name) { $names += $name }
    }
    return $names
}

# Get-ExakitLauncherKeptLine <names> - why the kit's launcher stays (D4). ""
# for none. Twin of _exakit_launcher_kept_line in common.sh.
function Get-ExakitLauncherKeptLine {
    param([string[]]$Names = @())
    $quoted = @(@($Names) | Where-Object { $_ } | ForEach-Object { "'$_'" })
    if ($quoted.Count -eq 0) { return "" }
    if ($quoted.Count -eq 1) { return "Keeping the Exasol Personal launcher: your deployment $($quoted[0]) still uses it." }
    $head = @($quoted[0..($quoted.Count - 2)]) -join ", "
    return "Keeping the Exasol Personal launcher: your deployments $head and $($quoted[$quoted.Count - 1]) still use it."
}

# Test-ExakitUninstallUserLauncher <kit launcher> - can a launcher of the
# user's open the deployments the kit's launcher runs: the one on PATH, or the
# one the install recorded as theirs (components.personal.user_launcher), its
# version readable and on the pinned release line (2.5) or newer? A 2.4 does
# not find a deployment in the 2.5 folder, and one that answers no version
# proves nothing: neither counts. A link to the kit's own launcher is not
# theirs. It is asked `version` only, time-bounded, and never changed. Twin of
# _exakit_uninstall_user_launcher in common.sh.
function Test-ExakitUninstallUserLauncher {
    param([string]$KitLauncher)
    foreach ($helper in @('Get-PersonalTargetVersion', 'Get-PersonalVersionLine', 'Test-PersonalVersionOutranks', 'Invoke-ExakitBounded')) {
        if (-not (Get-Command $helper -ErrorAction SilentlyContinue)) { return $false }
    }
    $pinLine = Get-PersonalVersionLine ("" + (Get-PersonalTargetVersion))
    if (-not $pinLine) { return $false }
    $onPath = Get-Command exasol -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $found = @()
    if ($onPath) { $found += "" + $onPath.Source }
    $found += "" + (Get-ExakitManifestValue 'components.personal.user_launcher')
    $kitRoot = ("" + $script:ExakitHome).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    foreach ($cli in $found) {
        if (-not $cli -or $cli -eq $KitLauncher -or -not (Test-Path -LiteralPath $cli -PathType Leaf)) { continue }
        $kits = $cli.StartsWith($kitRoot, [StringComparison]::OrdinalIgnoreCase)
        try {
            $link = Get-Item -LiteralPath $cli -Force -ErrorAction Stop
            foreach ($target in @($link.Target)) {
                if (-not $target) { continue }
                $full = [IO.Path]::GetFullPath([IO.Path]::Combine((Split-Path -Parent $cli), "" + $target))
                if ($full.StartsWith($kitRoot, [StringComparison]::OrdinalIgnoreCase)) { $kits = $true }
            }
        } catch { }
        if ($kits) { continue }
        $seconds = [int]("0" + (Get-Variable -Name PersonalProbeTimeout -Scope Script -ValueOnly -ErrorAction SilentlyContinue))
        if ($seconds -le 0) { $seconds = 10 }
        $raw = (("" + (Invoke-ExakitBounded -FilePath $cli -Arguments @("version") -TimeoutSeconds $seconds)) -split "`n")[0].Trim() -replace '^v', ''
        if ($raw -notmatch '^[0-9][0-9A-Za-z.+_-]*$') { continue }
        # The release line: 2.5.3 is 2.5, 2.6.0 is 2.6.
        $line = Get-PersonalVersionLine $raw
        if ($line -and -not (Test-PersonalVersionOutranks "$pinLine.0" "$line.0")) { return $true }
    }
    return $false
}

function Invoke-ExakitUninstallRun {
    param([switch]$DryRun)
    # Set when the database survived the teardown; the caller must not print
    # success over it. Twin of EXAKIT_UNINSTALL_DB_LEFT.
    $script:ExakitUninstallDbLeft = $false

    # THE GUARD RUNS BEFORE ANYTHING IS REMOVED, so "Nothing was removed" is
    # true when it fires. Twin of the check at the top of exakit_uninstall_run.
    if ((Test-Path -LiteralPath $script:ExakitHome) -and -not (Test-ExakitSafeUninstallTarget $script:ExakitHome)) {
        Info "EXAKIT_HOME must be a full path (for example C:\exasol-starter-kit) holding the kit's manifest.json. It cannot be a drive root or your home folder."
        Info "Nothing was removed. Check EXAKIT_HOME, or clear it to use the default $(Join-Path $script:ExakitHomeBase '.exasol-starter-kit')."
        Fail "Refusing to remove $($script:ExakitHome): it is not a full path to a kit home the kit created (unsafe EXAKIT_HOME)."
    }

    # A real run narrates itself on ONE line. Every path it touches was printed
    # as its own bullet, around twenty lines for a command whose whole result is
    # "it is gone". The paths go to the LOGFILE, which is the right place for an
    # account of what a destructive command touched.
    #
    # THE OUTCOMES DO NOT GO WITH THEM. Quieting the paths through
    # ExakitQuietDetail also quieted every Info() that named WHAT was gone, so a
    # run that removed a database, a container, a volume, three add-ons, five
    # AI-client configs, two virtual environments and the launcher printed six
    # lines and named none of them. And step 5 below deletes the logfile the
    # detail was routed into, so afterwards there was no record anywhere, on
    # screen or on disk. Each area therefore promotes ONE durable line through
    # RecordRemoved (OkStep, which survives the quiet bracket), naming
    # what it removed; the closing line says that those lines are the whole
    # record, because by then they are.
    #
    # NOT in a dry run: there, listing every path IS the output. Twin of
    # exakit_uninstall_run in common.sh.
    #
    # Quiet on EVERY real run, not only in a fancy console: an agent's shell has
    # no spinner to read, so there the record lines are the whole output.
    # Start-ExakitSpinner draws nothing in plain mode.
    $unPrevQuiet = $script:ExakitQuietDetail
    if (-not $DryRun) {
        $script:ExakitQuietDetail = $true
        Start-ExakitSpinner "Removing the kit"
    }
    # The spinner line names the phase under way. Display only. No Verb-Noun
    # name, for the same reason as RecordRemoved below.
    function UninstallPhase([string]$Label) {
        if (-not $DryRun -and (Get-Command Set-ExakitSpinnerLabel -ErrorAction SilentlyContinue)) { Set-ExakitSpinnerLabel $Label }
    }
    # Real runs only: a dry run removed nothing, so a line in the past tense
    # would be a lie, and the plan lines above already say what it would do.
    #
    # No Verb-Noun hyphen, and not by accident: this helper is nested inside the
    # function that uses it, and tests/lib/ps-uninstall-calls.sh resolves every
    # Verb-Noun call in here against the file's TOP-LEVEL definitions - a nested
    # one is invisible to it, so a hyphenated name would read as a call to a
    # helper that does not exist. OkStep and Warn2 are spelled the same way.
    function RecordRemoved([string]$Message) {
        if (-not $DryRun) { OkStep $Message }
    }
    try {

    $preservedComponentPaths = @(Get-ExakitPreservedComponentPaths)
    $protectedBinNames = @()
    # THE KIT'S LAUNCHER BY ITS PLACE, with no receipt of its own:
    # the one in the kit's folder, never a file of the user's at .local\bin (#41).
    $ownedExasol = "" + (Get-ExakitManifestValue 'components.personal.ownership_path')
    if (("" + (Get-ExakitManifestValue 'components.personal.ownership')) -ne 'kit' -and
        (Get-Command Get-PersonalSeparateBinPath -ErrorAction SilentlyContinue) -and (Get-Command Get-PersonalCli -ErrorAction SilentlyContinue)) {
        $byPlace = "" + (Get-PersonalSeparateBinPath)
        if ($byPlace -and (Test-Path -LiteralPath $byPlace -PathType Leaf) -and ("" + (Get-PersonalCli)) -eq $byPlace) { $ownedExasol = $byPlace }
    }
    $ownedCoreBinPaths = @{
        'exasol.exe' = $ownedExasol
        'exapump.exe' = Get-ExakitManifestValue 'components.exapump.ownership_path'
    }
    # Read once, here: the registry is marketplace/catalog.json under the kit
    # copy, and the kit home (that copy included) is gone by the time step 6
    # sweeps the add-on launchers - asked again there, it threw "Cannot find
    # path ...\.exasol-starter-kit\kit" and the uninstall stopped before the
    # CLI binaries were handed to the deferred delete.
    $uninstallAddonIds = @()
    if (Get-Command Get-ExakitMarketplaceAddons -ErrorAction SilentlyContinue) {
        $uninstallAddonIds = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
    }
    foreach ($id in (@('exasol','exapump') + $uninstallAddonIds)) {
        if (-not (Test-ExakitComponentManaged $id)) { $protectedBinNames += $id }
    }
    function Test-PreservedEntry([string]$Entry) {
        foreach ($kept in $preservedComponentPaths) {
            if ($kept -eq $Entry -or $kept.StartsWith($Entry + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
                $Entry.StartsWith($kept + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }

    # 0) A DATABASE THE USER LET THE KIT USE (owner user) is never destroyed,
    #    and it keeps the name it has (D5): nothing renames it back. The one
    #    change made inside it is SEC-01 (Invoke-ExakitUninstallKitLogins):
    #    the kit's own logins and roles go, each schema they own handed to SYS
    #    first. First, while the add-ons' receipts still name their logins;
    #    the add-ons' own removal below then leaves the database alone
    #    (EXAKIT_UNINSTALL_KEEP_DATABASE) and takes only what they put on this
    #    computer. Any other database the kit does not own is left as it is.
    #    Twin of step 0 in exakit_uninstall_run.
    $unUserDb = "" + (Get-ExakitUninstallOwnerUserDb)
    if ($unUserDb) {
        Info "Keeping your database '$unUserDb' and all its data. It keeps the name '$unUserDb'."
        UninstallPhase "Removing the kit's logins from your database"
        Invoke-ExakitUninstallKitLogins -Database $unUserDb -DryRun:$DryRun
    }

    # 0a) Boot entries first: a Startup entry left behind would try to start
    #     something that no longer exists at the next login.
    foreach ($svcId in (Get-ExakitServiceIds)) {
        if (Test-ExakitAutostartRegistered -Id $svcId) {
            if ($DryRun) { Info "  will remove: the automatic-start entry for $svcId" }
            else { Unregister-ExakitAutostart -Id $svcId }
        }
    }
    # 0a') Orphaned boot entries: every Startup entry carrying the kit's
    #      prefix, whatever the registry says. An add-on whose files or
    #      manifest record were already gone is no longer a service id, so
    #      the loop above never saw its entry, and it ran at every login,
    #      pointing at a target that no longer exists.
    Invoke-ExakitUninstallOrphanAutostart -DryRun:$DryRun

    UninstallPhase "Removing add-ons"
    # 0b) Kit-managed marketplace add-ons that live OUTSIDE the kit home (the
    #    VS Code extension). Registry-driven: a new add-on ships its own
    #    UninstallFn and appears here with no edits. A system-installed copy
    #    the kit never managed is not touched (each hook enforces that).
    $addonsGone = @()
    # Tells an add-on hook that the kit home goes next, so it does not promise
    # to keep something step 5 is about to delete (dash-server's instance).
    $script:ExakitUninstallFull = $true
    # A database the user let the kit use stays whole (step 0): each add-on's
    # removal leaves it alone (runtime.uninstall_keeps_database). Never left
    # set from anywhere else.
    if ($unUserDb) { $env:EXAKIT_UNINSTALL_KEEP_DATABASE = "1" }
    else { Remove-Item -LiteralPath Env:EXAKIT_UNINSTALL_KEEP_DATABASE -ErrorAction SilentlyContinue }
    # Which add-on skill folders are the kit's, decided before the add-ons go
    # (their uninstall drops the receipt the decision reads); step 3 removes them.
    if (-not $DryRun) {
        try { Save-ExakitAddonSkillKits -Ids @(Get-ExakitMarketplaceRemovableAddons) } catch { }
    }
    foreach ($addonId in (Get-ExakitMarketplaceRemovableAddons)) {
        if (-not (Test-ExakitComponentManaged $addonId)) { Write-ExakitPreservedComponent $addonId; continue }
        $addonEntry = Get-ExakitMarketplaceAddon $addonId
        if ($addonEntry -and $addonEntry.PSObject.Properties["UninstallFn"] -and
            (Get-Command $addonEntry.UninstallFn -ErrorAction SilentlyContinue)) {
            try { [void](& $addonEntry.UninstallFn -DryRun:$DryRun); $addonsGone += $addonId }
            catch {
                # THE ADD-ON'S OWN REASON GOES ON THE WARNING. The logs leave
                # with the kit home in this same run, so a bare "reported
                # issues" left nothing anywhere that said why (W1-01). The
                # hook's error is the module's last line ("<id>: <reason>").
                # Twin of _un_why in exakit_uninstall_run.
                $unWhy = @(("" + $_.Exception.Message) -split "`r?`n" | Where-Object { "$_".Trim() } | Select-Object -First 1)
                $unWhy = if ($unWhy.Count) { "$($unWhy[0])".Trim() } else { "" }
                if ($unWhy.StartsWith("${addonId}: ")) { $unWhy = $unWhy.Substring($addonId.Length + 2) }
                if ($unWhy.Length -gt 300) { $unWhy = $unWhy.Substring(0, 300) }
                if ($unWhy) { Warn2 "Removing the $addonId add-on reported issues (continuing uninstall): $unWhy" }
                else { Warn2 "Removing the $addonId add-on reported issues (continuing uninstall)" }
            }
        }
    }
    $script:ExakitUninstallFull = $false
    Remove-Item -LiteralPath Env:EXAKIT_UNINSTALL_KEEP_DATABASE -ErrorAction SilentlyContinue
    if ($addonsGone.Count -gt 0) { RecordRemoved "Add-ons removed: $($addonsGone -join ', ')" }

    if (-not $unUserDb) { UninstallPhase "Removing the database" }
    # 1) Database + all data.
    $type = Get-RuntimeType
    # Only a run that found a deployment may remove the engine's images (step
    # 1c): a sandboxed home (the test suites) must never reach the real ones.
    if (Get-Command Update-PersonalDeployDir -ErrorAction SilentlyContinue) { Update-PersonalDeployDir }
    $unHadDeploy = [bool]($script:PersonalDeployDir -and (Test-Path -LiteralPath $script:PersonalDeployDir))
    # The images the deployment runs from, read now: the teardown removes its
    # containers, and step 1c removes only these.
    $unKitImages = $null
    if ($unHadDeploy -and $type -eq "personal" -and (Test-ExakitComponentManaged "database")) { $unKitImages = Get-ExakitUninstallKitImageIds }
    # The kit's own deployment gone, and one that is not provably the kit's
    # in the launcher's folder: that one is the user's, and nothing below
    # removes it or anything in it. Twin of _un_kit_gone.
    $unKitGone = ""
    if ($type -eq "personal" -and (Get-Command Get-ExakitPersonalKitMissing -ErrorAction SilentlyContinue)) {
        try { $unKitGone = "" + (Get-ExakitPersonalKitMissing) } catch { $unKitGone = "" }
    }
    # The deployments beside the kit's that use the kit's own launcher (D4),
    # read now, before anything is destroyed (Get-ExakitUninstallLauncherUsers).
    $unOtherUsers = @()
    if ($type -eq "personal" -and $protectedBinNames -notcontains 'exasol') { $unOtherUsers = @(Get-ExakitUninstallLauncherUsers) }
    # The deployment this run keeps (a database the kit does not own): it uses
    # the launcher too.
    $unDbKept = ""
    if ($type -and -not (Test-ExakitComponentManaged "database")) {
        # A database the user let the kit use was kept, and said, at step 0.
        if (-not $unUserDb) { Write-ExakitPreservedComponent "database" }
        if ($unKitGone) {
            $unKitParts = $unKitGone -split '\|', 2
            Info "The kit's own database was not found at $($unKitParts[0])."
            Info "The Exasol Personal deployment at $($unKitParts[1]) is not the kit's, so it is not removed."
        }
        if ($script:PersonalDeployDir -and (Test-Path -LiteralPath $script:PersonalDeployDir -PathType Container)) {
            $unDbKept = Split-Path -Leaf $script:PersonalDeployDir
        }
        # A database the kit does not own keeps the images it runs from.
        $unHadDeploy = $false
    } elseif ($type) {
        if ($DryRun) {
            Info "  will remove: local Exasol $type deployment and ALL its data"
        } else {
            Info "Removing the local Exasol $type deployment and all data"
            switch ($type) {
                "personal" {
                    # Still best-effort for the REST of the run, but no longer
                    # for the answer: what survived is reported at the end and
                    # the caller does not print success.
                    $script:PersonalTeardownLeftovers = @()
                    $script:PersonalTeardownRemedy = ""
                    $script:PersonalTeardownWarnings = @()
                    try { Remove-Personal } catch {
                        Warn2 "Database removal reported errors (continuing uninstall)"
                        # CHECKED ALL THE SAME. A Remove-Personal that threw
                        # before its own end-state check left the leftovers
                        # empty, and "Database removed" was printed over a
                        # deployment nobody had looked at.
                        try { Find-PersonalTeardownLeftovers -Id ("" + (Get-ExakitManifestValue "runtime.deployment_id")) } catch { }
                    }
                    if (@($script:PersonalTeardownLeftovers).Count -gt 0) { $script:ExakitUninstallDbLeft = $true }
                }
                default { Warn2 "Unknown runtime type '$type'; skipping database removal" }
            }
            if (-not $script:ExakitUninstallDbLeft) {
                RecordRemoved "Database removed: the local deployment and all its data"
            }
            # A container check that could not run is said right under that
            # line, never folded into it.
            foreach ($tw in @($script:PersonalTeardownWarnings)) { if ($tw) { Warn2 $tw } }
        }
        # 1b) What the launcher leaves beside the deployment: its download cache
        #     and the state folders the deployment lived in. Only once the
        #     deployment is gone, never while another deployment shares them;
        #     the dry run lists the same paths. Twin of step 1b in
        #     exakit_uninstall_run.
        if ($type -eq "personal" -and -not $script:ExakitUninstallDbLeft -and
            (Get-Command Get-PersonalLauncherLeftovers -ErrorAction SilentlyContinue)) {
            $launcherLeft = Get-PersonalLauncherLeftovers
            if ($launcherLeft.Cache) {
                $cacheLabel = "$(Get-ExakitTilde $launcherLeft.Cache) ($($launcherLeft.CacheSize))"
                if ($DryRun) { Info "  will remove: Exasol launcher download cache $cacheLabel" }
                else {
                    Info "Removing the Exasol launcher download cache $cacheLabel"
                    try {
                        Remove-Item -LiteralPath $launcherLeft.Cache -Recurse -Force -ErrorAction Stop
                        RecordRemoved "Launcher download cache removed: $(Get-ExakitTilde $launcherLeft.Cache) ($($launcherLeft.CacheSize))"
                        # 2.5.0's cache is <cache root>\exasol\launcher\resources: its
                        # two parents stayed behind empty (U-01). Each goes only while
                        # empty, never recursively. Twin of the same lines in
                        # exakit_uninstall_run.
                        if ($launcherLeft.Cache -match '[\\/]exasol[\\/]launcher[\\/]resources$') {
                            $cacheParent = Split-Path -Parent $launcherLeft.Cache
                            foreach ($emptyParent in @($cacheParent, (Split-Path -Parent $cacheParent))) {
                                try { [System.IO.Directory]::Delete($emptyParent, $false) } catch { break }
                            }
                        }
                    } catch { Warn2 "Could not remove the launcher download cache $($launcherLeft.Cache) (continuing uninstall)" }
                }
            }
            foreach ($stateDir in @($launcherLeft.Dirs)) {
                if ($DryRun) { Info "  will remove: empty launcher folder $(Get-ExakitTilde $stateDir)"; continue }
                # Non-recursive: a folder that is not empty stays.
                try { [System.IO.Directory]::Delete($stateDir, $false) } catch { break }
            }
        }
    } elseif (-not $DryRun -and $script:PersonalDeployDir -and (Test-Path -LiteralPath $script:PersonalDeployDir)) {
        # No runtime recorded, but the deployment is on disk: nothing below
        # removes it, so the run must not end on "complete". Twin of the same
        # arm in exakit_uninstall_run.
        $script:ExakitUninstallDbLeft = $true
        $script:PersonalTeardownLeftovers = @("the deployment directory $($script:PersonalDeployDir) (the database and ALL its data)")
        $script:PersonalTeardownRemedy = "Remove-Item -Recurse -Force '" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($script:PersonalDeployDir) + "'"
    }

    # 1c) The container images the deployment ran from, once its containers
    #     are gone (a full uninstall only; removing just the database keeps
    #     them, so a re-install does not pull them again). Same guards as 1b:
    #     never while the database is still there or another deployment still
    #     runs from the same image. Twin of step 1c in exakit_uninstall_run.
    if ($type -eq "personal" -and $unHadDeploy -and -not $script:ExakitUninstallDbLeft) {
        $otherDeploys = @()
        if (Get-Command Get-PersonalOtherDeployments -ErrorAction SilentlyContinue) { $otherDeploys = @(Get-PersonalOtherDeployments) }
        if ($otherDeploys.Count -eq 0) { UninstallPhase "Removing container images"; Invoke-ExakitUninstallKitImages -DryRun:$DryRun -Record $unKitImages }
    }

    # 1d) The kit's own launcher stays while another deployment uses it (D4):
    #     one beside the kit's (read before the destroy, above), or the
    #     database this run keeps. Said once, here; step 6 leaves it in place.
    #     A launcher that is not the kit's is kept by step 6 as before. Twin of
    #     step 1d in exakit_uninstall_run.
    $launcherUsers = @()
    $kitLauncher = "" + $ownedCoreBinPaths['exasol.exe']
    if (-not $kitLauncher) { $kitLauncher = Join-Path $script:BinDir 'exasol.exe' }
    # The kit's launcher in the kit's folder next to a launcher of the user's
    # own that can open them (2.5 or newer): their deployments run with
    # theirs, so the kit's goes. Next to a 2.4 of theirs (mode S) it stays.
    $kitSeparate = ""
    if (Get-Command Get-PersonalSeparateBinPath -ErrorAction SilentlyContinue) { $kitSeparate = "" + (Get-PersonalSeparateBinPath) }
    if (-not $kitSeparate) { $kitSeparate = ("" + (Get-Variable -Name PersonalSeparateBinPath -Scope Script -ValueOnly -ErrorAction SilentlyContinue)) }
    if ($protectedBinNames -notcontains 'exasol' -and (Test-Path -LiteralPath $kitLauncher)) {
        $launcherUsers = @($unOtherUsers)
        if ($unDbKept -and $launcherUsers -notcontains $unDbKept) { $launcherUsers += $unDbKept }
        if ($launcherUsers.Count -gt 0 -and $kitSeparate -and $kitLauncher -eq $kitSeparate -and
            (Test-ExakitUninstallUserLauncher $kitLauncher)) { $launcherUsers = @() }
    }
    if ($launcherUsers.Count -gt 0) {
        InfoStep (Get-ExakitLauncherKeptLine -Names $launcherUsers)
    }

    UninstallPhase "Removing AI client settings"
    # 2) Managed MCP configuration in the AI clients. Best-effort.
    if (Get-Command Invoke-McpOperation -ErrorAction SilentlyContinue) {
        # The client list comes from the table that owns it (mcp.ps1) rather than
        # being spelled out here: the dry-run line named three clients while the
        # operation covered eight, so five configs were edited that nothing on
        # screen ever mentioned. Twin of the exakit_mcp_clients_from_args call in
        # exakit_uninstall_run.
        $mcpClientList = "all managed clients"
        if ($script:McpClientLabels) { $mcpClientList = (@($script:McpClientLabels.Keys) | Sort-Object) -join ' ' }
        if ($DryRun) {
            Info "  will remove: managed MCP configuration in the AI clients ($mcpClientList)"
        } else {
            Info "Removing managed MCP configuration from AI clients"
            # 6>$null: the operation prints its own summary panel (MCP operation
            # summary / Operation / Clients / Status / Summary) with Write-Host,
            # which landed under the spinner as five raw lines; the one line
            # below is the record. Twin of `exakit_mcp_operation uninstall
            # >/dev/null 2>&1` in exakit_uninstall_run.
            try { [void](Invoke-McpOperation -Operation "uninstall" -InputArgs @() 6>$null) }
            catch { Warn2 "Removing the managed AI client config reported issues (continuing uninstall)" }
            foreach ($untouched in @($script:McpLastUntouched)) { if ($untouched) { Warn2 $untouched } }
        }
        RecordRemoved "MCP entry removed from the AI clients: $mcpClientList"
    }
    if (-not $unKitGone -and (Get-Command Remove-McpSidecar -ErrorAction SilentlyContinue)) { Remove-McpSidecar -DryRun:$DryRun }
    # THE MOVE OF A KEPT LAUNCHER (1d), ONLY NOW: the MCP server above is
    # removed with the kit's launcher, at its path (OWN-05). The kit's folder
    # goes: a launcher kept for their deployments moves to
    # %USERPROFILE%\.local\bin\exasol.exe when nothing is there (Krishna,
    # 24 Nov). With a file there, it stays in the kit's folder, which the
    # sweep below then leaves.
    if ($launcherUsers.Count -gt 0 -and $kitSeparate -and $kitLauncher -eq $kitSeparate) {
        $keptAt = Join-Path $script:BinDir 'exasol.exe'
        $moved = $false
        if (-not $DryRun -and -not (Test-Path -LiteralPath $keptAt)) {
            try {
                New-Item -ItemType Directory -Force -Path $script:BinDir | Out-Null
                Move-Item -LiteralPath $kitLauncher -Destination $keptAt -ErrorAction Stop
                $moved = $true
            } catch { Write-ExakitLog "WARN" "uninstall: the kept launcher stays at ${kitLauncher}: $($_.Exception.Message)" }
        }
        if (-not $moved -and -not $DryRun) { $preservedComponentPaths += $kitLauncher }
    }
    # 2b) MCP servers an open AI client still runs are NOT stopped here.
    #     Windows does not expose another process's environment, so the bash
    #     side's EXA_USER/EXA_DSN proof of ownership is unavailable, and a
    #     command-line match cannot prove a server is the kit's. The closing
    #     hints ask the user to restart any AI client that was open instead.

    # 3) Installed AI skills: the live kit list, or what the install recorded
    #    once the checkout is gone. One helper, shared with the selectable
    #    uninstall below, so the two paths can never disagree about which
    #    skills belong to the kit.
    # One line per FOLDER, not per skill: nine skills across two discovery
    # folders printed eighteen near-identical lines in the middle of an
    # uninstall. The individual paths go to the log, where a reader looks when
    # they want them. Mirrors _exakit_remove_installed_skills in common.sh.
    $skillNames = @(Get-ExakitKitSkillNames)
    $script:ExakitSkillsRecordedMemo = $null
    foreach ($root in (Get-ExakitSkillRoots)) {
        $found = 0
        foreach ($name in $skillNames) {
            $p = Join-Path $root $name
            if (-not (Test-Path $p)) { continue }
            # Only a folder the kit placed: one of the same name the user keeps is theirs.
            if (-not (Test-ExakitSkillIsKits -Root $root -Name $name)) { Write-ExakitLog "INFO" "kept $p`: not placed by the kit"; continue }
            $found += 1
            Write-ExakitLog "INFO" "AI skill $p"
            if (-not $DryRun) { Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $p }
        }
        if ($found -eq 0) { continue }
        $word = if ($found -eq 1) { "skill" } else { "skills" }
        if ($DryRun) { Info "  will remove: $found AI $word from $(Get-ExakitTilde $root)" }
        else { Info "$found AI $word from $root" }
    }
    $script:ExakitSkillKitsDecided = @()
    # The permission rules skills-install merged into ~\.claude\settings.json go
    # with the skills; only the kit's own entries. Twin of the same step in
    # _exakit_remove_installed_skills.
    if ($DryRun) { Info "  will remove: the exakit permission rules from ~\.claude\settings.json" }
    else {
        $removedRules = Remove-ExakitReadonlyAllowlist
        if ("$removedRules" -match '^REMOVED ([1-9]\d*)$') { Info "exakit permission rules removed from ~\.claude\settings.json" }
    }

    # Only kit-private profiles are removed; shared user profiles are preserved.
    $kitProfileDir = Join-Path $script:ExakitHome "exapump"
    if ((Test-Path $kitProfileDir) -and -not (Test-PreservedEntry $kitProfileDir)) {
        if ($DryRun) { Info "  will remove: kit exapump profiles at $(Get-ExakitTilde $kitProfileDir)" }
        else { Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $kitProfileDir }
    }

    UninstallPhase "Removing kit files"
    # 5) Kit home: credentials, logs, manifest, cached kit copy, MCP snapshots.
    if (Test-Path $script:ExakitHome) {
        # The MCP snapshots taken in step 2 are the only copy of each client
        # config as it was BEFORE this uninstall edited it. Keep them beside the
        # home, not inside it. Twin of the same move in exakit_uninstall_run.
        $backupsDir = Join-Path $script:ExakitHome "backups"
        if (-not $DryRun -and (Test-Path $backupsDir) -and @(Get-ChildItem -Path $backupsDir -Force -ErrorAction SilentlyContinue).Count -gt 0) {
            $keep = "$($script:ExakitHome)-backups-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            try {
                Move-Item -Path $backupsDir -Destination $keep -ErrorAction Stop
                # The configs hold the kit's MCP password and other servers' keys:
                # yours alone, and only the newest - the one that restores the
                # configs as this uninstall found them (audit SEC-16).
                if (Get-Command Protect-ExakitDirectory -ErrorAction SilentlyContinue) { Protect-ExakitDirectory -Path $keep }
                $parent = Split-Path -Parent $keep
                $prefix = (Split-Path -Leaf $script:ExakitHome) + "-backups-"
                foreach ($old in @(Get-ChildItem -LiteralPath $parent -Directory -Force -ErrorAction SilentlyContinue)) {
                    if ($old.Name.StartsWith($prefix) -and $old.FullName -ne $keep) {
                        Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
                # On screen even in a quiet run: a folder holding a password,
                # left behind on purpose, is the one thing to read here.
                InfoStep "AI client config snapshots kept at $keep (they hold the MCP password). Delete once your AI clients work: Remove-Item -Recurse -Force '$keep'"
            } catch { }
        }
        if ((Test-ExakitUninstallKeepsNotebooks) -or $preservedComponentPaths.Count -gt 0) {
            # Everything in the kit home but the user's work; the home is left
            # holding only that, which Test-ExakitSafeUninstallTarget accepts as
            # a kit home later.
            $keepWork = Test-ExakitUninstallKeepsNotebooks
            $keptSaid = if ($keepWork) { Get-ExakitUninstallKeptWork } else { "" }
            if ($DryRun) { Info "  will remove: kit home $(Get-ExakitTilde $script:ExakitHome) (credentials, logs, manifest, snapshots) - all but your work" }
            if ($keepWork) { Info "  your work stays in $(Get-ExakitTilde $script:ExakitHome): $keptSaid (EXAKIT_UNINSTALL_NOTEBOOKS=remove removes it too)" }
            if ($preservedComponentPaths.Count -gt 0) { Info "  reused component files under the kit home are preserved" }
            if (-not $DryRun) {
                foreach ($entry in @(Get-ChildItem -LiteralPath $script:ExakitHome -Force -ErrorAction SilentlyContinue)) {
                    if ($keepWork -and $entry.PSIsContainer -and $entry.Name -in @("notebooks", "mlflow")) { continue }
                    if ($keepWork -and $entry.PSIsContainer -and $entry.Name -eq "dash-server" -and
                        (Test-Path -LiteralPath (Join-Path $entry.FullName "instance") -PathType Container)) {
                        # The server goes; its instance (the dashboards) stays.
                        foreach ($sub in @(Get-ChildItem -LiteralPath $entry.FullName -Force -ErrorAction SilentlyContinue)) {
                            if ($sub.Name -eq "instance" -or (Test-PreservedEntry $sub.FullName)) { continue }
                            Remove-Item -LiteralPath $sub.FullName -Recurse -Force -ErrorAction SilentlyContinue
                        }
                        continue
                    }
                    if (Test-PreservedEntry $entry.FullName) { continue }
                    Remove-Item -LiteralPath $entry.FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            if ($keptSaid) { RecordRemoved "Kit files removed from $(Get-ExakitTilde $script:ExakitHome); your $keptSaid stay there" }
            else { RecordRemoved "Kit files removed from $(Get-ExakitTilde $script:ExakitHome); files other tools reuse stay there" }
        } else {
            if ($DryRun) { Info "  will remove: kit home $(Get-ExakitTilde $script:ExakitHome) (credentials, logs, manifest, snapshots)" }
            else { Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $script:ExakitHome }
            RecordRemoved "Kit home removed: $(Get-ExakitTilde $script:ExakitHome)"
        }
    }

    UninstallPhase "Removing commands"
    # 6) CLI binaries. Removed last so earlier steps can still call them.
    #    exakit.cmd is the wrapper cmd.exe is still executing right now; deleting
    #    it in-process makes cmd.exe print "The batch file cannot be found." when
    #    it re-reads the file after we exit. So collect the binaries and hand
    #    their removal to a detached process that waits for us to exit first.
    $binPaths = @()
    # Marketplace add-on launchers are swept by registry id - a new add-on
    # needs no edit here.
    $binNames = @("exakit.cmd", "exapump.exe", "exasol.exe", "exakit.ps1")
    foreach ($addonId in $uninstallAddonIds) { $binNames += "$addonId.cmd" }
    # A staged <launcher>.cmd.new (the deferred shim writer's) whose swap has
    # not run yet goes too: it is the kit's file, and left behind it is a
    # stray launcher nobody removes.
    foreach ($bin in @($binNames)) {
        if ($bin.EndsWith(".cmd", [System.StringComparison]::OrdinalIgnoreCase)) { $binNames += "$bin.new" }
    }
    foreach ($bin in $binNames) {
        $p = Join-Path $script:BinDir $bin
        if (([IO.Path]::GetFileNameWithoutExtension($p)) -in $protectedBinNames) { if (Test-Path -LiteralPath $p) { Info "Keeping $(Get-ExakitTilde $p) (not installed by this kit)." }; continue }
        # Kept while another deployment uses it (D4, said at step 1d).
        if ($bin -eq 'exasol.exe' -and $launcherUsers.Count -gt 0) { continue }
        if ($ownedCoreBinPaths.ContainsKey($bin) -and $ownedCoreBinPaths[$bin]) { $p = $ownedCoreBinPaths[$bin] }
        if (Test-Path $p) {
            # An add-on's own dry run (step 0b) already listed its launcher:
            # listed once, on the add-on's row.
            if ($DryRun) {
                $listedByAddon = $false
                foreach ($gone in $addonsGone) { if ($bin -ieq "$gone.cmd" -or $bin -ieq "$gone.cmd.new") { $listedByAddon = $true } }
                if (-not $listedByAddon) { Info "  will remove: CLI binary $(Get-ExakitTilde $p)" }
            }
            else { $binPaths += $p }
        }
    }
    if (-not $DryRun -and $binPaths.Count -gt 0) {
        Remove-ExakitBinariesDeferred -Paths $binPaths
        $binNamesGone = @($binPaths | ForEach-Object { Split-Path -Leaf $_ })
        # "as this window closes", not "removed": the delete runs after this
        # process exits, so at this point it has been arranged, not done. A shim
        # it misses still cleans itself up on its next run.
        RecordRemoved "Commands are removed when you close this window: $($binNamesGone -join ', ')"
    }
    } finally {
        Stop-ExakitSpinner
        $script:ExakitQuietDetail = $unPrevQuiet
        Remove-Item -LiteralPath Env:EXAKIT_UNINSTALL_KEEP_DATABASE -ErrorAction SilentlyContinue
    }
    Write-ExakitUninstallClosingHints -DryRun:$DryRun
    # The one step that is not best-effort for the answer: a database left on
    # the machine is said last, with the command that removes it.
    if (-not $DryRun -and $script:ExakitUninstallDbLeft) {
        Write-Host ""
        Write-ExakitUninstallLeftoverReport
    }
}

# Get-ExakitProcessList - every process as {ProcessId, ParentProcessId, Name,
# CommandLine}. Its own function so the uninstall suites can hand in a fixed
# list; nothing else here enumerates processes.
function Get-ExakitProcessList {
    try {
        return @(Get-CimInstance Win32_Process -ErrorAction Stop |
            Select-Object ProcessId, ParentProcessId, Name, CommandLine)
    } catch { return @() }
}

function Stop-ExakitPidQuiet {
    param([int]$Id)
    try { Stop-Process -Id $Id -ErrorAction Stop; return $true } catch { return $false }
}

# Write-ExakitUninstallClosingHints - what uninstall leaves on purpose: open AI
# clients still hold the removed MCP entry, and uv keeps the MCP server package
# in its own cache, which is uv's to clean. Twin of
# _exakit_uninstall_closing_hints. Silent on a dry run: they are advice for
# after a real removal, the same on both sides.
function Write-ExakitUninstallClosingHints {
    param([switch]$DryRun)
    if ($DryRun) { return }
    $uv = "uv"
    if (-not (Get-Command uv -ErrorAction SilentlyContinue)) {
        $kitUv = Join-Path $script:BinDir "uv.exe"
        if (Test-Path -LiteralPath $kitUv) { $uv = "& '" + $kitUv + "'" }
    }
    Info "Restart any AI client that was open so it drops the Exasol MCP server; free uv's cached copy (in PowerShell) with: $uv cache clean exasol-mcp-server"
}

# Delete the CLI binaries from a short-lived detached PowerShell that first
# waits for this process (and the cmd.exe running exakit.cmd) to exit. Deleting
# exakit.cmd while cmd.exe is still executing it is what makes the shell print
# "The batch file cannot be found."; deferring avoids that entirely.
function Remove-ExakitBinariesDeferred {
    param([string[]]$Paths)
    $waitPids = @($PID)
    try {
        $me = Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop
        # The parent is the cmd.exe running exakit.cmd - the one that re-reads
        # the batch file after we return. Wait for it too, but not its parent
        # (the user's interactive shell, which never exits).
        if ($me.ParentProcessId) { $waitPids += [int]$me.ParentProcessId }
    } catch { }
    $waitPids = @($waitPids | Sort-Object -Unique)
    $pidList = $waitPids -join ','
    $quoted  = ($Paths | ForEach-Object { "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($_) + "'" }) -join ','
    $deferred = @"
foreach (`$id in @($pidList)) { try { Wait-Process -Id `$id -Timeout 60 -ErrorAction SilentlyContinue } catch {} }
Start-Sleep -Milliseconds 250
foreach (`$f in @($quoted)) {
    for (`$n = 0; `$n -lt 10; `$n++) {
        try { Remove-Item -LiteralPath `$f -Force -ErrorAction Stop } catch {}
        if (-not (Test-Path -LiteralPath `$f)) { break }
        Start-Sleep -Milliseconds 500
    }
}
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($deferred))
    # Win32_Process.Create first: WMI creates the process, so it is outside this
    # process's job object and survives an agent or console that kills the whole
    # tree when it closes - Start-Process children die with that tree, which is
    # how exakit.cmd was left behind. Start-Process stays as the fallback.
    $started = $false
    try {
        $cimArgs = @{ CommandLine = "powershell.exe -NoProfile -WindowStyle Hidden -EncodedCommand $encoded" }
        try {
            $cimArgs.ProcessStartupInformation = New-CimInstance -ClassName Win32_ProcessStartup -Namespace root/cimv2 -ClientOnly -Property @{ ShowWindow = [uint16]0 }
        } catch { }
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments $cimArgs -ErrorAction Stop
        if ($r -and $r.ReturnValue -eq 0) { $started = $true }
    } catch { }
    if (-not $started) {
        try {
            Start-Process -FilePath "powershell.exe" `
                -ArgumentList @("-NoProfile", "-WindowStyle", "Hidden", "-EncodedCommand", $encoded) `
                -WindowStyle Hidden | Out-Null
            $started = $true
        } catch { }
    }
    if (-not $started) {
        # If we cannot spawn the detached cleaner, fall back to deleting inline.
        # The batch-file message may reappear, but the binaries are still gone.
        foreach ($f in $Paths) { Remove-Item -Force -ErrorAction SilentlyContinue $f }
    }
}

function Invoke-CmdUninstall {
    param([switch]$AssumeYes, [switch]$DryRun, [string]$Addon = "")
    # A preview changes nothing on disk, its log included.
    if ($DryRun) { Show-ExakitHomeNotice } else { Initialize-ExakitLogging }

    if (-not (Test-Path $script:ManifestPath) -and
        -not (Test-Path (Join-Path $script:BinDir "exakit.cmd")) -and
        -not (Test-Path $script:ExakitHome)) {
        Info "Nothing to uninstall - no manifest, kit home, or installed binaries were found."
        return
    }

    # A marketplace add-on by name: selective removal an agent or a script can
    # call, instead of the TTY-only menu being the sole route to removing one
    # piece. Twin of the same branch in cmd_uninstall (setup/exakit).
    if ($Addon) {
        $known = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
        if ($known -notcontains $Addon) {
            Write-Host ""
            Write-Host "  [x] Unknown uninstall target '$Addon' (known add-ons: $($known -join ' '); bare 'exakit uninstall' removes the kit)."
            exit 2
        }
        # AN INTERRUPTED FIRST INSTALL (receipt state=installing) is not
        # installed, yet it may have left schemas or an extension behind: the
        # add-on's own removal takes what is there and skips the rest (audit
        # MKT-06). Twin of cmd_uninstall.
        $partial = $false
        if (-not (Test-ExakitMarketplaceAddonInstalled $Addon)) {
            if (Test-ExakitAddonInstallInterrupted $Addon) {
                $partial = $true
            } else {
                Info "$Addon is not installed - nothing to remove."
                return
            }
        }
        # NOT THE KIT'S: kept, and kept is "something remains" - exit 1, never
        # a silent 0 (audit STA-01). A preview is still exit 0. Twin of
        # cmd_uninstall.
        if (-not (Test-ExakitComponentManaged $Addon)) {
            Write-ExakitPreservedComponent $Addon
            if ($DryRun) {
                Info "Nothing would be removed: the kit did not install $Addon, so its owner removes it."
                return
            }
            Info "Nothing was removed: the kit did not install $Addon, so its owner removes it."
            exit 1
        }
        if ($DryRun) {
            # The add-on's own hook narrates its plan. Twin of cmd_uninstall.
            if ($partial) { Info "Dry run - the $Addon install was interrupted; removing what it created would:" }
            else { Info "Dry run - removing the $Addon add-on would:" }
            $addonEntry = Get-ExakitMarketplaceAddon $Addon
            if ($addonEntry -and $addonEntry.PSObject.Properties["UninstallFn"] -and
                (Get-Command $addonEntry.UninstallFn -ErrorAction SilentlyContinue)) {
                [void](& $addonEntry.UninstallFn -DryRun)
            }
            # ...and what the removal does for every add-on (Invoke-ExakitUninstallComponent):
            # its boot entry and the skills it placed. Twin of _exakit_addon_removal_preview.
            Write-ExakitAddonRemovalPreview -Id $Addon
            # The staged launcher refresh goes too (Invoke-ExakitUninstallComponent).
            $stagedLauncher = Join-Path $script:BinDir "$Addon.cmd.new"
            if (Test-Path -LiteralPath $stagedLauncher) { Info "  will remove: staged launcher $(Get-ExakitTilde $stagedLauncher)" }
            return
        }
        if (-not $AssumeYes) {
            if (-not (Confirm-ExakitPrompt "Remove the $Addon add-on?" -DefaultYes:$false)) {
                Info "Nothing was removed."
                Info "When you are ready: exakit uninstall $Addon --yes"
                exit 5
            }
        }
        $script:ExakitAddonRemoved = @()
        try {
            Invoke-ExakitUninstallComponent -Key $Addon
        } catch {
            # Fail() already printed its card: pass it on.
            if ($_.Exception.GetType().Name -eq 'ExakitFailException') { throw }
            # An add-on that refuses its own removal (semantic-views with a
            # semantic model defined, say) says why: that sentence is the
            # answer, a failure line as bash's die prints it, not an
            # "Unexpected error" from the top-level handler. Still exit 1.
            $refusal = "$($_.Exception.Message)".Trim()
            Fail $refusal
        }
        if ($partial) {
            $what = @($script:ExakitAddonRemoved) -join ', '
            if (-not $what) { $what = 'nothing was left' }
            Ok "Removed what the interrupted $Addon install had created: $what. Install it any time with: exakit marketplace $Addon"
            return
        }
        Ok "$Addon removed. Reinstall any time with: exakit marketplace $Addon"
        return
    }

    # ANOTHER exakit RUN OF THIS KIT STILL ALIVE (an `exakit connect` left open
    # in another window) blocks every full uninstall: it is named, never
    # stopped, and the run exits 1 with nothing removed. A dry run lists it as
    # the blocker and still shows the plan. Twin of cmd_uninstall.
    $blocked = Test-ExakitUninstallBlocked
    if ($blocked -and -not $DryRun) {
        Info "Nothing was removed."
        exit 1
    }

    # -DryRun previews the FULL plan; -Yes is the scripted full uninstall.
    # Everything else goes through the selectable menu: pick what goes, see
    # what that means, type the word. Twin of cmd_uninstall in setup/exakit.
    if ($DryRun) {
        Write-Host ""
        Warn2 "exakit uninstall PERMANENTLY removes the Exasol Personal Local Starter Kit."
        Info "A full uninstall (the EVERYTHING row, or -Yes) removes:"
        Invoke-ExakitUninstallRun -DryRun
        Write-Host ""
        Info "Not touched: uv/uvx (shared tool), any PATH entry in your profile, and anything the kit did not install."
        Info "Dry run only - nothing was removed. Pick individual pieces interactively with: exakit uninstall"
        if ($blocked) { Info "The uninstall refuses to start until the exakit run named above is closed." }
        return
    }

    if ($AssumeYes) {
        Write-Host ""
        # The warning names the data only when the run removes it (W-01): a
        # database that is not the kit's, or no runtime recorded at all, is
        # left in place. Twin of the same arm in cmd_uninstall.
        if ((Get-RuntimeType) -and (Test-ExakitComponentManaged "database")) {
            Warn2 "Removes the full kit, including all database data."
            Info "Your tables are not exported. To see every item first: exakit uninstall -DryRun"
        } else {
            Warn2 "Removes the starter kit. Your own Exasol database and its data stay."
            Info "To see every item first: exakit uninstall -DryRun"
        }
        Invoke-ExakitUninstallRun
        Write-Host ""
        if ($script:ExakitUninstallDbLeft) {
            # "Uninstall complete" here was the bug: exit 0 over a database
            # still on disk. Twin of the same arm in cmd_uninstall.
            Write-Host "      [x] Uninstall did not finish: the database is still on this machine (see above)." -ForegroundColor Red
            exit 1
        }
        Ok "Uninstall complete."
        Write-ExakitUninstallLeftovers
        return
    }

    $script:ExakitUninstallDbLeft = $false
    Show-ExakitUninstallMenu
    if ($script:ExakitUninstallDbLeft) { exit 1 }
}

# The interactive `exakit uninstall`: pick exactly what goes, see exactly what
# that means, then type the word. Registry-driven for add-ons - a new add-on
# ships its own UninstallFn and appears here with no edits. Twin of
# exakit_uninstall_menu in setup/lib/common.sh.
function Show-ExakitUninstallMenu {
    $tee = $script:UiTee; $corner = $script:UiCorner
    $labels = New-Object System.Collections.Generic.List[string]
    $keys = New-Object System.Collections.Generic.List[string]
    [void]$labels.Add("Skip - uninstall nothing")
    [void]$keys.Add("__skip__")

    # The BUILT-IN components are deliberately NOT rows here. Twin of the
    # comment in exakit_uninstall_menu: the database, its MCP configs, exapump's
    # profile and the pyexasol venv are one working installation, so removing
    # one of them leaves a kit that looks installed and does not work. The two
    # honest choices for the core are keep it (Skip) or remove it (EVERYTHING).
    # Add-ons are optional by construction and nothing depends on them, so they
    # are the only individually selectable rows. There is no by-name form: this
    # menu is the whole interface. The hint that used to sit under it named a
    # syntax neither side accepts -- and where the shell at least answered
    # "Unknown option", this dispatch tests only for flags, so a component name
    # was silently ignored and the menu opened as if nothing had been typed.

    # Kit-managed add-ons, each removable on its own (registry-driven).
    $addons = @(Get-ExakitMarketplaceRemovableAddons)
    if ($addons.Count -gt 0) {
        # The scope row, and the caption at the same time. A separate
        # "Add-ons (kit-managed)" caption said the word twice and left the sweep
        # floating above the tree it acts on. Both scope rows say what SURVIVES.
        # Mirrors exakit_uninstall_menu in common.sh.
        [void]$labels.Add("Add-ons only - keeps: starter-kit")
        [void]$keys.Add("__all_addons__")
        for ($i = 0; $i -lt $addons.Count; $i++) {
            $conn = if ($i -eq $addons.Count - 1) { $corner } else { $tee }
            # Indented a level further than the scope row above them.
            [void]$labels.Add("  $conn $($addons[$i])")
            [void]$keys.Add($addons[$i])
        }
    }

    [void]$labels.Add("EVERYTHING - keeps: nothing")
    [void]$keys.Add("everything")
    $everyIdx = $labels.Count

    Write-Host ""

    # EVERYTHING is a MASTER toggle over every row above it: picking it ticks
    # them all, and unticking any single row releases it - so the screen can
    # never claim "everything" while something sits unticked. Skip stays the
    # exclusive opt-out.
    if ($everyIdx -gt 2) {
        # "Add-ons only" is itself a master over the add-ons drawn under it, so
        # the row and its tree agree: ticking it ticks them, and ticking the last
        # of them ticks it. Listed in -Groups because it nests INSIDE EVERYTHING,
        # and an inner group must settle before the outer one reads its parent.
        $innerGroups = @()
        if ($everyIdx -gt 3) { $innerGroups = @("2:3:$($everyIdx - 1):all") }
        # EVERYTHING is "master", not "all": it removes the database, which no
        # row above it represents, so ticking every add-on must never come to
        # mean "remove the kit". It still ticks them all when picked, and still
        # releases the moment one is unticked.
        $selection = Read-ExakitCheckboxMenu -Title "Select what to uninstall" `
            -Options $labels.ToArray() -Defaults @(1) -ExclusiveIndex 1 `
            -Groups $innerGroups `
            -GroupParent $everyIdx -GroupFirst 2 -GroupLast ($everyIdx - 1) -GroupMode "master"
    } else {
        $selection = Read-ExakitCheckboxMenu -Title "Select what to uninstall" `
            -Options $labels.ToArray() -Defaults @(1) -ExclusiveIndex 1
    }
    if ($selection -contains 1) { Info "Nothing was uninstalled."; return }

    $picked = @()
    $pickedLabels = @()
    foreach ($idx in $selection) {
        if ($idx -lt 2) { continue }
        $key = $keys[$idx - 1]
        # BEFORE the "__" skip: the sweep key is spelled like the placeholder
        # keys that skip exists to drop, so checking it afterwards silently
        # discarded the pick and the menu answered "Nothing selected" with the
        # row plainly ticked.
        if ($key -eq "__all_addons__") {
            foreach ($a in $addons) {
                if ($picked -contains $a) { continue }
                $picked += $a
                $pickedLabels += $a
            }
            continue
        }
        if ($key.StartsWith("__")) { continue }
        if ($key -eq "everything") {
            # EVERYTHING swallows any other pick - the full run covers it all.
            $picked = @("everything")
            $pickedLabels = @("EVERYTHING - the full kit (database + data, MCP configs, skills, exapump, pyexasol, add-ons, kit home, exakit)")
            break
        }
        $picked += $key
        $pickedLabels += ($labels[$idx - 1].TrimStart() -replace ("^" + [regex]::Escape($tee) + " "), "" -replace ("^" + [regex]::Escape($corner) + " "), "")
    }
    if ($picked.Count -eq 0) { Info "Nothing selected - nothing was uninstalled."; return }

    # The informed consent: exactly what was picked, then the typed gate.
    Write-Host ""
    Start-ExakitPanel "This will PERMANENTLY remove"
    foreach ($line in $pickedLabels) { Write-ExakitPanelLine $line }
    Complete-ExakitPanel
    Write-Host ""
    Warn2 "This is IRREVERSIBLE. Removed data cannot be recovered."
    if ($picked -contains "database" -or $picked -contains "everything") {
        Warn2 "The database selection deletes ALL local database data."
    }
    if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) {
        Fail "uninstall needs an interactive terminal to confirm; use -Yes for the scripted full uninstall."
    }
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    $answer = Read-Host "  ! Type UNINSTALL to remove the items above (anything else cancels)"
    if ($answer -cne "UNINSTALL") { Info "Uninstall cancelled - nothing was removed."; return }

    Write-Host ""
    foreach ($key in $picked) { Invoke-ExakitUninstallComponent -Key $key }
    Write-Host ""
    # The database survived (the report above names it and the command that
    # removes it): "Done" would be the one false line of the run.
    if ($script:ExakitUninstallDbLeft) {
        Write-Host "      [x] Uninstall did not finish: the database is still on this machine (see above)." -ForegroundColor Red
        return
    }
    # A full uninstall has just deleted the exakit command, so pointing at
    # `exakit info` ends the run with an instruction that cannot be followed.
    # Anything short of EVERYTHING leaves the CLI in place.
    if ($picked -contains "everything") {
        Ok "Done. The kit is gone."
        Info "Install it again any time: $(Get-ExakitInstallCommand)"
    } else {
        Ok "Done. See where you stand with: exakit info"
    }
}

# One selectable piece of the kit, removed on its own. Twin of
# _exakit_uninstall_component in setup/lib/common.sh.
function Invoke-ExakitUninstallComponent {
    param([Parameter(Mandatory)][string]$Key)
    if ($Key -in @('database','launcher','personal','exapump','pyexasol') -or (Get-ExakitMarketplaceAddon $Key)) {
        if (-not (Test-ExakitComponentManaged $Key)) { Write-ExakitPreservedComponent $Key; return }
    }
    switch ($Key) {
        "database" {
            # THE OWNER RULE, in this arm too, not only at the top of this
            # function: only the kit's own database is ever destroyed. One the
            # user let the kit use (owner user), or one with no receipt, stays.
            # Twin of the same check in _exakit_uninstall_component.
            if (-not (Test-ExakitComponentManaged "database")) { Write-ExakitPreservedComponent "database"; return }
            # NO shared-engine warning here any more: by this line the user has
            # typed UNINSTALL and the removal is under way. The hazard is stated
            # before the gate instead (Show-ExakitSharedEngineDbWarning, called
            # from Show-ExakitUninstallMenu), which is the only place saying it
            # can still change the answer. Twin of the same move in
            # _exakit_uninstall_component.
            Info "Removing the local Exasol Personal deployment and all data"
            $script:PersonalTeardownLeftovers = @()
            $script:PersonalTeardownRemedy = ""
            $script:PersonalTeardownWarnings = @()
            try { Remove-Personal } catch { Warn2 "Database removal reported errors" }
            if (@($script:PersonalTeardownLeftovers).Count -gt 0) {
                # Not best-effort: the deployment is still there, so the step
                # stays marked and the caller is told.
                $script:ExakitUninstallDbLeft = $true
                Write-ExakitUninstallLeftoverReport
            } else {
                Remove-ExakitStepDone "runtime"
            }
            # A container check that could not run is said here too, as the
            # full run does (Invoke-ExakitUninstallRun step 1).
            foreach ($tw in @($script:PersonalTeardownWarnings)) { if ($tw) { Warn2 $tw } }
        }
        "mcp_configs" {
            Info "Removing the managed MCP configuration from the AI clients"
            try { [void](Invoke-McpOperation -Operation "uninstall" -InputArgs @() 6>$null) }
            catch { Warn2 "Removing the managed AI client config reported issues" }
            foreach ($untouched in @($script:McpLastUntouched)) { if ($untouched) { Warn2 $untouched } }
            # Nobody is pointed at the launcher's MCP server any more: it goes too.
            if (Get-Command Remove-McpSidecar -ErrorAction SilentlyContinue) { Remove-McpSidecar }
        }
        "skills" {
            $script:ExakitSkillsRecordedMemo = $null
            foreach ($root in (Get-ExakitSkillRoots)) {
                foreach ($name in (Get-ExakitKitSkillNames)) {
                    $p = Join-Path $root $name
                    if ((Test-Path $p) -and (Test-ExakitSkillIsKits -Root $root -Name $name)) {
                        Info "AI skill $p"
                        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $p
                    }
                }
            }
        }
        "exapump" {
            Info "Removing exapump and its profiles"
            $ownedBin = Get-ExakitManifestValue 'components.exapump.ownership_path'
            if (-not $ownedBin) { $ownedBin = Join-Path $script:BinDir 'exapump.exe' }
            Remove-Item -Force -ErrorAction SilentlyContinue $ownedBin
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $script:ExakitHome "exapump")
            Remove-ExakitManifestValue "components.exapump"
            Remove-ExakitStepDone "exapump"
        }
        "pyexasol" {
            Info "Removing the pyexasol venv"
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue (Join-Path $script:ExakitHome "pyexasol-venv")
            Remove-ExakitManifestValue "components.pyexasol"
            Remove-ExakitStepDone "pyexasol"
        }
        "everything" {
            Invoke-ExakitUninstallRun
            Write-ExakitUninstallLeftovers
        }
        default {
            # A marketplace add-on: its module owns the removal.
            $addonEntry = Get-ExakitMarketplaceAddon $Key
            if ($addonEntry -and $addonEntry.PSObject.Properties["UninstallFn"] -and
                (Get-Command $addonEntry.UninstallFn -ErrorAction SilentlyContinue)) {
                # Which of its skill folders are the kit's, decided while it is
                # still installed (the uninstall drops its receipt).
                try { Save-ExakitAddonSkillKits -Ids @($Key) } catch { }
                try { [void](& $addonEntry.UninstallFn) } catch { $script:ExakitSkillKitsDecided = @(); throw }
                # ...and the skills it owns go with it. Here rather than in the
                # module, so every add-on gets it without writing a line.
                try { Remove-ExakitAddonSkills $Key } catch { }
                $script:ExakitSkillKitsDecided = @()
                # ...and so does its BOOT ENTRY - left behind, it kept firing a
                # launcher that no longer exists on every login, forever.
                try { Unregister-ExakitAutostart -Id $Key } catch { }
                # ...and a staged <id>.cmd.new whose refresh helper never ran
                # (logoff, reboot): the full run removes it, so this one does.
                Remove-Item -Force -LiteralPath (Join-Path $script:BinDir "$Key.cmd.new") -ErrorAction SilentlyContinue
            } else {
                if ($addonEntry) { throw "The $Key module carries no uninstall - update the kit: exakit update" }
                Warn2 "The $Key module carries no uninstall - update the kit: exakit update"
            }
        }
    }
}

# Invoke-CmdVersion - one screen for "what have I got, and is any of it out of
# date?"
#
# This used to be two commands. `exakit version` listed what was installed and
# `exakit update-check` compared it against the advertised set, so answering the
# only question either was ever asked meant running both and reading one screen
# against the other. The Kit panel is the part with no component/version/status
# shape; everything under it is the table.
#
# Three columns, because the third answers the question the other two raise:
#   Component  what to name in `exakit update <component>`
#   Version    what is on this machine right now
#   Status     current, or the advertised version
# The tagged version, the maintainer's severity and the action all live in
# Status: each is only ever interesting for a row that is behind, and four
# mostly-empty columns pushed the card past 80 columns to say nothing.
#
# Someone who asks explicitly gets fresh data: the TTL exists for the readers
# that run behind other commands, not for this one.
# Twin of cmd_version in setup/exakit and exakit_print_version_table in
# setup/lib/common.sh.
function Invoke-CmdVersion {
    param([switch]$Json)
    if (-not (Test-Path $script:ManifestPath)) {
        if ($Json) { Write-ExakitNotInstalledAnswer -Json }
        Write-Host "Not installed (no manifest at $script:ManifestPath)"; exit 4
    }

    if (-not $Json) {
        Start-ExakitPanel "Kit"
        Write-ExakitPanelLine ("{0,-14} {1}" -f "Version",   "$(Get-ExakitComponentCurrent 'exakit')")
        # No "Level" row: an internal schema number, meaningless to the reader.
        # No "Source" row either: an absolute path to the kit's own copy of itself,
        # which answers a question nobody asks of a version screen.
        Write-ExakitPanelLine ("{0,-14} {1}" -f "Installed", "$(Format-ExakitLocalTime (Get-ExakitManifestValue 'installed_at'))")
        Complete-ExakitPanel
        Write-Host ""
    }

    if ($script:VersionPolicy -eq "manifest") {
        # The one phase that can reach the network, so the one most worth
        # narrating: on a network that cannot reach the manifest it is also the
        # longest wait in the command.
        Invoke-ExakitWithSpinner -Label "Checking for newer versions" -Body {
            Update-ExakitVersionsCache -Force | Out-Null
            Resolve-ExakitVersionsDoc | Out-Null
        } | Out-Null
    }

    # Rows are collected before anything is drawn, so every column is measured
    # from what it actually holds. A fixed width fits the built-in component
    # names and nothing else: dash-server (11), json-tables (11) and
    # exasol-vscode (13) each overflow it, and an overflowing cell pushes every
    # column after it right ON THAT ROW ONLY - so the table lost its alignment
    # exactly when a user had add-ons installed, and only for their rows.
    $rows = New-Object System.Collections.Generic.List[object]
    $compWidth = 9
    $verWidth = 7
    # One counter, not three. The table used to sort what was waiting into quick,
    # heavy and staged so it could print a different closing line for each, and
    # the three lines said the same thing three ways. `exakit update` already
    # knows a runtime change needs the database stopped and asks at the moment it
    # matters; this screen only has to say that something is waiting.
    $pending = 0

    # Each component is probed on disk, and several of those probes start a
    # process. Narrated per component so the reader can see it advancing
    # rather than guessing whether it has stalled.
    # Get-ExakitVersionTableTargets decides which rows exist, and deciding that
    # probes each add-on for whether it is present at all - which for the VS
    # Code extension means asking VS Code. It runs BEFORE the per-component
    # spinners below, so without this the screen sat silent right after the Kit
    # box, which is exactly where it was reported.
    $versionTargets = Invoke-ExakitWithSpinner -Label "Working out which components to check" -Body {
        ,@(Get-ExakitVersionTableTargets)
    }
    # Under the default policy "current" means current against the manifest, not upstream: a pin the manifest has
    # fallen behind on read as current (#46). The row says which manifest; the latest policy keeps the plain word.
    # Twin of exakit_print_version_table.
    $checkedAgainst = ""
    if ($script:VersionPolicy -ne "latest") {
        $updatedOn = "" + (Get-ExakitVersionsValue -Path "updated")
        if ($updatedOn.Length -ge 10) { $checkedAgainst = $updatedOn.Substring(0, 10) }
    }
    foreach ($component in $versionTargets) {
        $actual = Get-ExakitActualTarget $component
        $installed = Invoke-ExakitWithSpinner -Label "Checking $actual" -Body {
            Get-ExakitComponentCurrent $actual
        }
        if (-not $installed) { $installed = "not installed" }
        $available = Get-ExakitComponentAvailable $actual
        if (-not $available) { $available = "unknown" }
        # Spelled the way every other row spells it - see Get-ExakitVersionPlain.
        $installed = Get-ExakitVersionPlain $installed
        $available = Get-ExakitVersionPlain $available
        $rowNote = ""
        $severity = Get-ExakitComponentSeverity $actual
        $status = "current"

        if (-not (Test-ExakitComponentSupported $actual)) {
            # Nothing to offer and nothing wrong: there is simply no build for
            # this machine, and an update command that cannot succeed must not be
            # printed.
            $installed = "not available"
            $status = "-"
            $severity = ""
            $rowNote = "no $actual build exists for this platform"
        } elseif ($installed -eq "not installed" -and (Get-ExakitMarketplaceAddon $actual)) {
            # An add-on nobody has installed is not behind on anything: it is an
            # offer. The marketplace is the only path that installs one, so that
            # is the whole status - naming a version here would read as a pending
            # update to something that is not on the machine.
            $status = "exakit marketplace"
            $severity = ""
        } elseif ($installed -ne "not installed" -and -not (Test-ExakitComponentManaged $actual)) {
            $status = "external"
            $severity = ""
            $rowNote = "Reused; updates and removal stay with the owner."
        } elseif ($available -eq "unknown" -or $installed -eq "unknown") {
            $status = "unknown - check: exakit status"
        } elseif ($installed -eq "not installed" -and (Test-ExakitComponentHeavy $actual)) {
            # A runtime that is not installed is not a runtime this machine
            # wants: offering to deploy a database onto a machine that never
            # had one is actively wrong. (A missing light component, by
            # contrast, is exactly the repair case below.)
            $status = "not installed - re-run the installer"
        } elseif ($installed -ne "not installed" -and (Test-ExakitVersionNewer -Latest $installed -Current $available)) {
            # Installed is ahead of the published set. The kit never moves a
            # component backwards, so there is nothing to offer: lowering a
            # version in versions.json is not a rollback lever, and a user who
            # upgraded a component themselves keeps what they chose.
            #
            # The row says "ahead (manifest <date>)", the twin of "current (manifest <date>)" (the raw status stays
            # "none", which the JSON reports as "ahead"); a bare "none" read as a missing value (#46), and
            # "nothing to do" did not say why. Not "yours is newer than tested", which
            # apologised for the install and made the tested set sound abandoned;
            # not the tagged number either, which invites the reader to go looking
            # for a way back to it. There is nothing to do, so the row says so and
            # stops. The severity goes with it - a severity rates the advertised
            # version, and there is nothing to recommend to someone already past it.
            $status = "none"
            $severity = ""
        } elseif ($installed -eq $available -and (Test-ExakitAddonNeedsUpdate $actual)) {
            # Installed at the advertised version, and the add-on says it still
            # needs an update (a launcher an earlier kit wrote): `exakit update`
            # applies it, so it is pending like any other update (not "repair",
            # which says the component is missing). Twin of the same arm in
            # _exakit_version_row.
            $status = "refresh available"
            $pending += 1
        } elseif ($installed -ne $available) {
            $minKit = Get-ExakitComponentMinKit $actual
            if ($minKit -and -not (Test-ExakitMinKitSatisfied -Required $minKit)) {
                # Waiting, but not on this reader: `exakit update` cannot apply it
                # until the kit itself moves, so it must not be counted into the
                # closing line that promises it can.
                $status = "update exakit first (needs kit >= $minKit)"
            } elseif ($installed -eq "not installed") {
                # Not an upgrade: the component the manifest says belongs here is
                # missing, and `exakit update` puts it back.
                $status = "$available available (repair)"
                $pending += 1
            } else {
                # No "(heavy)" or "(major)" suffix: what applying a component
                # involves is `exakit update`'s to explain, at the point where it
                # asks. Saying it here warned about a cost on a screen that cannot
                # charge it, and left the Status column reading like a set of
                # caveats rather than a set of versions.
                $status = "$available available"
                $pending += 1
            }
        }

        if ($status -eq "current" -and $checkedAgainst) { $status = "current (manifest $checkedAgainst)" }
        if ($actual.Length -gt $compWidth) { $compWidth = $actual.Length }
        if ($installed.Length -gt $verWidth) { $verWidth = $installed.Length }
        $rows.Add(@{
            C = $actual
            V = $installed
            S = $(if ($status -eq "none") { if ($checkedAgainst) { "ahead (manifest $checkedAgainst)" } else { "ahead" } } else { Get-ExakitStatusCell -Status $status -Severity $severity })
            N = $rowNote
            M = "$(Get-ExakitComponentNote $actual)"
            A = $available
            R = $status
            Sev = $(if ($severity) { $severity } else { "normal" })
        })
    }

    if ($Json) {
        # The same rows as one object - twin of the --json form of
        # exakit_print_version_table. `exakit version --json` used to print the
        # decorated table and exit 0.
        $components = @()
        # WHICH ROWS ARE OPTIONAL. Nothing in a component object said whether it
        # is part of the kit or an add-on someone chose, so an agent reading
        # `status: "available"` could not tell "you have not installed this
        # optional tool" from "a piece of your kit is missing". The registry is
        # the source, never a hand-written set. Twin of addon_ids in
        # exakit_print_version_table --json.
        $addonIds = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
        foreach ($r in $rows) {
            # The raw cell doubles as the HUMAN Action column, so it carried
            # whatever a person should do next - "exakit marketplace",
            # "2.2.0 available (repair)" - which is a command or a sentence, not
            # a status. An agent branching on `status` (current vs everything
            # else) saw neither, and one that copied the field into a message
            # told the user their scheduler's status was "exakit marketplace".
            # The JSON key gets the fixed vocabulary a parser can switch on, and
            # the action moves to a per-row remedy that is runnable as-is.
            # Twin of the same mapping in exakit_print_version_table --json.
            $rowStatus = "$($r.R)"
            $rowRemedy = $null
            $rowChecked = $null
            if ($rowStatus.StartsWith("current (manifest ") -and $rowStatus.EndsWith(")")) {
                $rowChecked = "manifest " + $rowStatus.Substring(18, $rowStatus.Length - 19)
                $rowStatus = "current"
            }
            if ($rowStatus -eq "current") { $rowStatus = "current" }
            elseif ($rowStatus -eq "none") { $rowStatus = "ahead" }
            elseif ($rowStatus -eq "-") { $rowStatus = "unsupported" }
            elseif ($rowStatus -eq "exakit marketplace") { $rowStatus = "available"; $rowRemedy = "exakit marketplace $($r.C)" }
            elseif ($rowStatus.StartsWith("unknown")) { $rowStatus = "unknown" }
            elseif ($rowStatus.StartsWith("not installed")) { $rowStatus = "unknown" }
            elseif ($rowStatus.StartsWith("update exakit first")) { $rowStatus = "blocked_on_kit"; $rowRemedy = "exakit update exakit" }
            elseif ($rowStatus.EndsWith("available (repair)")) { $rowStatus = "missing"; $rowRemedy = "exakit update $($r.C)" }
            elseif ($rowStatus.EndsWith("available")) { $rowStatus = "update_available"; $rowRemedy = "exakit update $($r.C)" }
            $components += [ordered]@{
                component       = $r.C
                addon           = ($addonIds -contains $r.C)
                ownership       = $(if ($r.V -in @("not installed", "not available", "")) { $null } else { Get-ExakitComponentOwnership $r.C })
                installed_by_kit = ($r.V -notin @("not installed", "not available", "") -and (Test-ExakitComponentManaged $r.C))
                installed       = $(if ($r.V -in @("not installed", "not available", "")) { $null } else { $r.V })
                installed_label = $r.V
                advertised      = $(if ($r.A -in @("unknown", "")) { $null } else { $r.A })
                status          = $rowStatus
                checked_against = $rowChecked
                remedy          = $rowRemedy
                severity        = $r.Sev
                note            = $(if ($r.M) { $r.M } else { $null })
                platform_note   = $(if ($r.N) { $r.N } else { $null })
            }
        }
        $statusWord = "current"
        $remedy = $null
        if ($pending -gt 0) { $statusWord = "update_pending"; $remedy = "exakit update" }
        [ordered]@{
            installed       = $true
            status          = $statusWord
            remedy          = $remedy
            pending         = $pending
            kit             = [ordered]@{ version = "$(Get-ExakitComponentCurrent 'exakit')"; installed_at = "$(Get-ExakitManifestValue 'installed_at')" }
            # Which runtime, and which container engine its deployment runs on:
            # the same runtime.engine status --json reports. Twin of the runtime
            # object in exakit_print_version_table.
            runtime         = [ordered]@{
                type   = $(if (Get-RuntimeType) { "$(Get-RuntimeType)" } else { $null })
                engine = $(if (Get-ExakitRuntimeEngine) { "$(Get-ExakitRuntimeEngine)" } else { $null })
            }
            versions_source = "$(Get-ExakitVersionsSource)"
            components      = $components
        } | ConvertTo-Json -Depth 5
        if ($script:NoticePlanPath -and (Test-Path $script:NoticePlanPath)) {
            Remove-Item -Force $script:NoticePlanPath -ErrorAction SilentlyContinue
        }
        return
    }

    # A card, like every other framed answer the kit gives. Complete-ExakitPanel
    # measures with Get-ExakitVisibleLength, so the coloured severity suffix does
    # not throw the border off the way a byte count would.
    Start-ExakitPanel "Components"
    Write-ExakitPanelLine ("{0} {1} {2} {3}" -f "Component".PadRight($compWidth), "Version".PadRight($verWidth), "Owner".PadRight(7), "Status")
    foreach ($r in $rows) {
        $owner = if ($r.V -in @("not installed", "not available", "")) { "-" } else { Get-ExakitComponentOwnership $r.C }
        Write-ExakitPanelLine ("{0} {1} {2} {3}" -f $r.C.PadRight($compWidth), $r.V.PadRight($verWidth), $owner.PadRight(7), $r.S)
        Write-ExakitVersionNote $r.N
        Write-ExakitVersionNote $r.M
    }
    Complete-ExakitPanel
    Write-Host ""

    # This screen just worked out the truth the long way. Retire the cached plan
    # so the next notice cannot repeat something the table above has just
    # contradicted.
    if ($script:NoticePlanPath -and (Test-Path $script:NoticePlanPath)) {
        Remove-Item -Force $script:NoticePlanPath -ErrorAction SilentlyContinue
    }
    Write-ExakitVersionsSourceLine
    # One command is promoted, and it is the one that handles everything:
    # `exakit update`. Per-component commands still work and the rows name the
    # components, so anyone who wants one has it - but a screen that listed a
    # command per row taught the long way round to the reader who least needed it.
    # The add-on rows carry their own `exakit marketplace`, so the discovery line
    # that used to repeat it here is gone too.
    $unfinishedStep = "$(Get-ExakitManifestValue 'install.current_step')"
    if ($unfinishedStep -ne "") {
        # A half-finished install is repaired by the installer, not by update:
        # update assumes a runtime to update.
        Info "The install did not finish (step: $unfinishedStep) - re-run the installer; it resumes there."
    } elseif ($pending -gt 0) { Info "Bring everything up to date with: exakit update" }
}

# Get-ExakitVersionTableTargets - every row the table shows.
#
# The update set (what `exakit update` would act on) plus the add-ons this
# machine COULD install: a row saying "not installed" is only worth printing when
# `exakit marketplace` can actually fix it, so an add-on that cannot run here is
# left out entirely rather than dangling an install that would be refused. Same
# filter, and so the same list, as the marketplace screen itself.
# Twin of exakit_version_table_targets in setup/lib/common.sh.
function Get-ExakitVersionTableTargets {
    $targets = @(Get-ExakitUpdateTargets -Target "all")
    foreach ($addon in (Get-ExakitMarketplaceAddons)) {
        if (-not (Test-ExakitAddonOfferable $addon.Id)) { continue }
        # PRESENT, not kit-installed: a tool the user installed themselves is
        # already on the machine, and the kit refuses to manage that copy - so a
        # row telling them to run `exakit marketplace` for it advertises an
        # install that would be declined.
        if (Test-ExakitMarketplaceAddonPresent $addon.Id) { continue }
        $targets += $addon.Id
    }
    return $targets
}

# Get-ExakitStatusCell - the Status cell, with the maintainer's severity appended
# when it is not the normal one.
#
# Only a flagged row shows a severity, so it stays the one thing on the screen
# that draws the eye. Colour goes on last and only on the suffix:
# Complete-ExakitPanel measures with Get-ExakitVisibleLength, so the escapes cost
# the border nothing.
# Twin of _exakit_status_cell in setup/lib/common.sh.
function Get-ExakitStatusCell {
    param([string]$Status, [string]$Severity)
    if ($Severity -eq "critical") {
        $suffix = "(critical)"
        if ($script:UiFancy) { $suffix = "$($script:UiWarn)$suffix$($script:UiReset)" }
        return "$Status $suffix"
    }
    if ($Severity -eq "recommended") {
        $suffix = "(recommended)"
        if ($script:UiFancy) { $suffix = "$($script:UiOk)$suffix$($script:UiReset)" }
        return "$Status $suffix"
    }
    return $Status
}

# Write-ExakitVersionNote - one note, wrapped and indented inside the card. A
# maintainer note is free text, and one long enough to blow the card past 80
# columns would wrap in the terminal instead, taking the border with it. Silent
# on an empty note, so no caller has to test first.
# Twin of _exakit_version_note_lines in setup/lib/common.sh.
function Write-ExakitVersionNote {
    param([string]$Text)
    if (-not $Text) { return }
    $line = ""
    foreach ($word in ($Text -split '\s+')) {
        if (-not $word) { continue }
        if (-not $line) {
            $line = $word
        } elseif (($line.Length + 1 + $word.Length) -le 68) {
            $line = "$line $word"
        } else {
            Write-ExakitPanelLine "  $line"
            $line = $word
        }
    }
    if ($line) { Write-ExakitPanelLine "  $line" }
}


# Invoke-CmdPersona - `exakit persona list [--json] | show <id> [--json] |
# plan [<id>] [--json] | add <id>[,<id>]`; `apply` is the old name of add, kept
# as an alias. A wrong or missing persona is bad input: exit 2 and nothing
# recorded (Deny-ExakitInput), one object on stdout under --json. Twin of
# cmd_persona.
# Write-ExakitUninstallLeftovers - after a full uninstall, what is still on the machine because it is not the kit's
# alone to remove: a PATH entry, and the Python uv downloaded for the kit's environments, in uv's shared folder
# (another project may use it). Said with the command that removes each, never removed (audit DAY-09). Twin of
# exakit_uninstall_leftovers.
function Write-ExakitUninstallLeftovers {
    # One line, not two paragraphs. Twin of exakit_uninstall_leftovers.
    $more = ""
    $uv = Get-Command uv -ErrorAction SilentlyContinue
    if ($uv) {
        $dir = ""
        try { $dir = ("" + (& $uv.Source python dir 2>$null)).Trim() } catch { $dir = "" }
        $version = $script:ManagedPythonVersion
        if ($dir -and (Test-Path -LiteralPath $dir) -and @(Get-ChildItem -LiteralPath $dir -Directory -Filter "cpython-$version.*" -ErrorAction SilentlyContinue).Count) {
            $more = "; uv's Python $version (if nothing else uses it: uv python uninstall $version)"
        }
    }
    # The ~ form, like the uninstall's other lines (twin: ui_tilde in common.sh).
    $binShown = $script:BinDir
    if (Get-Command Get-ExakitTilde -ErrorAction SilentlyContinue) { $binShown = Get-ExakitTilde $script:BinDir }
    Info "Left for you: any PATH entry for $binShown in your profile$more"
}

function Invoke-CmdPersona {
    param([string[]]$CmdArgs = @())
    $verb = if ($CmdArgs.Count) { $CmdArgs[0] } else { "list" }
    $asJson = ($CmdArgs -contains "--json") -or ($CmdArgs -contains "-j")
    switch ($verb) {
        "list" {
            foreach ($arg in @($CmdArgs | Select-Object -Skip 1)) {
                if ($arg -notin @("--json", "-j")) { Deny-ExakitInput "Unknown option for persona list: $arg (supported: --json)" }
            }
            if ($asJson) {
                # Each persona with what it brings, and the ones this kit was set up as.
                $doc = Invoke-ExakitPersonaJson "list-json"
                if ($null -eq $doc) { Fail "No persona can be read from this kit copy - the persona service needs Python 3. Repair with: exakit update" }
                Write-Output $doc
                return
            }
            $ids = @(Get-ExakitPersonaIds)
            if ($ids.Count -eq 0) { Fail "No persona can be read from this kit copy ($((@(Invoke-ExakitPersonaService 'problems') | Select-Object -First 1) -replace '\|', ':')) - the persona service needs Python 3. Repair with: exakit update" }
            foreach ($id in $ids) {
                Write-Host ("  {0,-16} {1}" -f $id, (Get-ExakitPersonaValue $id "title"))
                Write-Host ("  {0,-16} {1}" -f "", (Get-ExakitPersonaValue $id "summary"))
            }
            $current = Get-ExakitManifestValue "persona.id"
            if ($current) {
                $currentTitle = (@(Invoke-ExakitPersonaService "title" $current) -join "")
                if (-not $currentTitle) { $currentTitle = $current }
                Info "This kit was set up as: $currentTitle"
            }
            Info "Add one with: exakit persona add (a menu), or exakit persona add <id>"
        }
        "show" {
            $id = ""
            foreach ($arg in @($CmdArgs | Select-Object -Skip 1)) {
                if ($arg -in @("--json", "-j")) { }
                elseif ($arg.StartsWith("-")) { Deny-ExakitInput "Unknown option for persona show: $arg (supported: --json)" }
                elseif ($id) { Deny-ExakitInput "Name one persona: exakit persona show <id>" }
                else { $id = $arg }
            }
            if (-not (Get-ExakitPersona $id)) { Deny-ExakitInput $script:ExakitPersonaProblem }
            if ($asJson) {
                $doc = Invoke-ExakitPersonaJson "show-json" $id
                if ($null -eq $doc) { Deny-ExakitInput "Name one persona: exakit persona show <id>" }
                Write-Output $doc
                return
            }
            $lines = Invoke-ExakitPersonaService "show" $id
            if ($null -eq $lines) { Deny-ExakitInput "Name one persona: exakit persona show <id>" }
            foreach ($line in @($lines)) { Write-Host $line }
        }
        "plan" {
            $id = ""; $json = $false
            foreach ($arg in @($CmdArgs | Select-Object -Skip 1)) {
                if ($arg -eq "--json") { $json = $true }
                elseif ($arg.StartsWith("-")) { Stop-ExakitBadOption "Unknown option for persona plan: $arg (supported: --json)" }
                else { $id = $arg }
            }
            if (-not $id) { $id = Get-ExakitManifestValue "persona.id" }
            if (-not $id) { Deny-ExakitInput "No persona is recorded for this kit - name one: exakit persona plan <id> (exakit persona list shows them)" }
            if (-not (Get-ExakitPersona $id)) { Deny-ExakitInput $script:ExakitPersonaProblem }
            Show-ExakitPersonaPlan -Ids $id -Json:$json
        }
        "remove" {
            if ($CmdArgs.Count -ne 2 -or $CmdArgs[1].StartsWith("-")) { Fail "Name one persona: exakit persona remove <id>" }
            $beforeHome = $env:EXAKIT_HOME
            try {
                $env:EXAKIT_HOME = $script:ExakitHome
                $lines = Invoke-ExakitPersonaService "remove" $CmdArgs[1]
            } finally {
                $env:EXAKIT_HOME = $beforeHome
            }
            if ($null -eq $lines) { Fail "Could not remove persona $($CmdArgs[1]) from the kit record: $script:ExakitPersonaServiceError" }
            foreach ($line in @($lines)) { Write-Host $line }
        }
        default { Fail "Unknown persona command: $verb (use: exakit persona list | show <id> | plan [<id>] | add <id> | remove <id>)" }
    }
}

# The marketplace core (registry, menu, apply, offer) lives in
# setup/lib/exakit-common.ps1 so the installer's closing offer can use it too
# - mirroring the bash side, where it all lives in common.sh. This file only
# carries the command entry point.
# Invoke-CmdMarketplace [--list [--json]] [<addon-id>...] - bare, it browses
# (and without a terminal it installs NOTHING; the menu says how to ask
# explicitly). --list is the read-only surface an agent can always call;
# --json makes it machine-readable. Ids are a targeted install: `exakit
# marketplace dash-server` installs dash-server and nothing else - it used to
# silently DISCARD the id and install the other pending add-ons instead.
# Twin of cmd_marketplace in setup/exakit.
function Invoke-CmdMarketplace {
    param([string[]]$Arguments = @())
    # No kit: exit 4 and the installer's command, one object under --json - the
    # answer every state query gives, with nothing recorded as a failure.
    if (-not (Test-Path $script:ManifestPath)) { Assert-ExakitInstalled -Json:$script:ExakitRefusalJson }
    $list = $false
    $json = $false
    $ids = @()
    $known = @(Get-ExakitMarketplaceAddons | ForEach-Object { $_.Id })
    # Bad input is refused with the bad-input code, the same style
    # Assert-ExakitKnownOptions uses - exit 2, nothing runs, no failure note.
    foreach ($arg in $Arguments) {
        switch -Regex ($arg) {
            '^(--list|-List)$' { $list = $true; continue }
            '^(--json|-Json)$' { $json = $true; continue }
            '^-' {
                Write-Host ""
                Write-Host "  [x] Unknown option '$arg' for marketplace (supported: --list, --json, or add-on ids to install)."
                exit 2
            }
            default {
                if ($known -contains $arg) { $ids += $arg }
                else {
                    Write-Host ""
                    Write-Host "  [x] Unknown marketplace add-on '$arg' (known: $($known -join ' '))."
                    exit 2
                }
            }
        }
    }
    if ($list -or $json) {
        if ($ids.Count -gt 0) {
            Write-Host ""
            Write-Host "  [x] marketplace --list is read-only and cannot be combined with add-on ids to install."
            exit 2
        }
        Show-ExakitMarketplaceList -Json:$json
        return
    }
    Initialize-ExakitLogging
    if ($ids.Count -gt 0) {
        $previous = $env:EXAKIT_MARKETPLACE_ADDONS
        try {
            $env:EXAKIT_MARKETPLACE_ADDONS = ($ids -join ",")
            Show-ExakitMarketplaceMenu
        } finally {
            if ($null -ne $previous) { $env:EXAKIT_MARKETPLACE_ADDONS = $previous }
            else { Remove-Item Env:\EXAKIT_MARKETPLACE_ADDONS -ErrorAction SilentlyContinue }
        }
    } else {
        Show-ExakitMarketplaceMenu
    }
}


# The upstream lookup helpers (Get-ExakitLatestGithubRelease,
# Get-ExakitLatestPypiVersion) deliberately live ONLY in
# setup/lib/exakit-common.ps1. This file used to redefine them, and because it
# is dot-sourced afterwards its copies won - including one that was not
# architecture-aware, so an x86_64 host could be told an arm64 build was the
# newest one. One definition, in the library, for both entry points.


function Get-ExakitComponentNote {
    param([string]$Component)
    if (-not (Test-ExakitManifestMetadataApplies $Component)) { return "" }
    $block = Get-ExakitComponentBlock $Component
    if (-not $block) { return "" }
    return (Get-ExakitVersionsValue -Path "$block.note")
}

function Get-ExakitComponentMinKit {
    param([string]$Component)
    if (-not (Test-ExakitManifestMetadataApplies $Component)) { return "" }
    $block = Get-ExakitComponentBlock $Component
    if (-not $block) { return "" }
    return (Get-ExakitVersionsValue -Path "$block.min_kit_version")
}

# Test-ExakitComponentSupported - false when no build of it exists for THIS machine.
# The kit must never offer an update for something that cannot be installed here:
# exapump publishes no Windows ARM64 binary (Get-ExapumpAssetName returns $null, and
# the installer skips the step through its own $exapumpSupported gate).
# Twin of exakit_component_supported in setup/lib/common.sh.
function Test-ExakitComponentSupported {
    param([string]$Component)
    # PROCESSOR_ARCHITECTURE is a Windows variable. It is empty when this file runs
    # under PowerShell on macOS or Linux (tests, cross-platform checks), and an empty
    # value must not be read as "some other architecture".
    # uv is pinned for windows-x86_64 only, the one Windows build the kit ships for.
    if (($Component -eq "exapump" -or $Component -eq "uv") -and $env:PROCESSOR_ARCHITECTURE `
            -and $env:PROCESSOR_ARCHITECTURE -ne "AMD64") { return $false }
    return $true
}


# Can this kit run the advertised Component? An unknown kit version never blocks.
function Test-ExakitMinKitSatisfied {
    param([string]$Required)
    $kit = Get-ExakitComponentCurrent "exakit"
    if (-not $kit -or $kit -eq "unknown") { return $true }
    if ($kit -eq $Required) { return $true }
    return (Test-ExakitVersionNewer -Latest $kit -Current $Required)
}

# Is the installed version newer than the one the manifest publishes?
#
# The kit never moves a component backwards: not on request, not with a
# confirmation, not behind an env override. A user who upgraded pyexasol or
# exapump themselves keeps what they chose, and a maintainer who lowers a version
# in versions.json does not drag anyone back with it - to withdraw a bad release,
# publish a higher version. Returns $true when installed is ahead, so the caller
# can leave the component alone.
function Test-ExakitComponentAhead {
    param([string]$Component)
    $current = Get-ExakitComponentCurrent $Component
    $available = Get-ExakitComponentAvailable $Component
    if (-not $current -or -not $available) { return $false }
    if ($current -eq "unknown" -or $current -eq "not installed") { return $false }
    return (Test-ExakitVersionNewer -Latest $current -Current $available)
}

# Where the Tagged column came from, so nobody has to guess whether a stale
# answer is being shown.
# Write-ExakitPinnedLine - twin of _exakit_print_pinned_line: the add-ons the
# "live upstream lookups" line does NOT describe, named on their own line so
# "already current" is not read as upstream's word. Silent when none is pinned.
function Write-ExakitPinnedLine {
    $ids = @(Get-ExakitPinnedAddons)
    if ($ids.Count -eq 0) { return }
    Info ("Pinned by this kit, not looked up upstream: " + ($ids -join ", ") + " (newer versions come with a kit update)")
}

function Write-ExakitVersionsSourceLine {
    if ($script:VersionPolicy -eq "latest") {
        Info "Available versions come from live upstream lookups (EXAKIT_VERSION_POLICY=latest)"
        Write-ExakitPinnedLine
        Write-ExakitOverrideLine
        return
    }
    if ($script:VersionPolicy -ne "manifest") {
        Info "Available versions come from this kit's built-in fallbacks (EXAKIT_VERSION_POLICY=$($script:VersionPolicy), no network)"
        Write-ExakitOverrideLine
        return
    }
    # A check that could not reach the manifest says so, and never passes the
    # versions this kit already had off as the answer. Twin of the same arm in
    # exakit_print_versions_source_line.
    if (Get-ExakitVersionsCheckError) {
        Warn2 (Get-ExakitVersionsCheckFailedText)
        Write-ExakitOverrideLine
        return
    }
    $source = Get-ExakitVersionsSource
    if ($source -ne "fetched" -and $source -ne "cache" -and $source -ne "baked") {
        # Nothing readable anywhere: the rows say "unknown" rather than inventing a
        # number, so say that plainly instead of crediting a source.
        Info "The versions manifest could not be read, so the available versions are unknown"
        Write-ExakitOverrideLine
        return
    }
    switch ($source) {
        "fetched" { $text = "the published versions manifest, fetched just now" }
        "cache"   { $text = "the cached copy of the versions manifest" }
        "baked"   { $text = "the versions manifest that shipped with this kit (no network)" }
    }
    $updated = Get-ExakitVersionsValue -Path "updated"
    if ($updated) { $text = "$text, updated $(Format-ExakitManifestDate $updated)" }
    Info "Available versions from $text"
    if (Test-ExakitVersionsSchemaAhead) {
        Info "This kit is older than the published manifest - update it first: exakit update"
    }
    Write-ExakitOverrideLine
}

# An env override outranks every source above, so say so rather than letting the
# line above take credit for a version the user picked.
function Write-ExakitOverrideLine {
    foreach ($component in @("exapump", "mcp", "pyexasol", "personal")) {
        if (Get-ExakitComponentEnvOverride $component) {
            Info "Some versions come from EXAKIT_* environment overrides and not from the manifest"
            return
        }
    }
}

# --- the heavy (runtime) update, offered inline instead of handed back --------
#
# `exakit update` used to refuse the heavy part outright: it printed "needs the
# database stopped, so it is not part of a routine update" and left the user to
# run `exakit update runtime` themselves, after stopping nothing and updating
# nothing. The work was never the problem - the second command was. On a console
# the offer is now made where the user already is, and one "y" runs the whole
# sequence: stop the database, update the runtime, bring it back up, say so.
#
# Both entry points run the SAME implementation:
# Invoke-ExakitRuntimeComponentUpdate below is what the update loop's runtime
# branch calls and what the inline offer calls.

# Invoke-ExakitRuntimeComponentUpdate - the runtime component updater itself, in
# one place. Twin of the runtime/personal arms of exakit_update_component in
# setup/lib/common.sh.
function Invoke-ExakitRuntimeComponentUpdate {
    param([Parameter(Mandatory)][string]$Component, [string]$Advertised)
    # Defence in depth, mirroring exakit_update_component. The updaters below
    # install whatever version they are handed, so the refusal lives here too and
    # not only in the caller: there is no downgrade in this kit, by any route.
    if (Test-ExakitComponentAhead $Component) {
        Ok "$Component is newer than the tested version - keeping yours"
        return
    }
    switch ($Component) {
        "runtime" {
            if ((Get-RuntimeType) -eq "personal" -and $Advertised) { Update-Personal -Advertised $Advertised }
        }
        "personal" {
            if ($Advertised) { Update-Personal -Advertised $Advertised }
        }
    }
}

# Start-ExakitRuntime - with Get-ExakitRuntimeStatus (lib/exakit-common.ps1),
# the runtime-agnostic pair the inline offer needs to keep its promise ("the
# database is running again afterwards"). Twin of exakit_runtime_start in
# setup/lib/common.sh.
function Start-ExakitRuntime {
    switch (Get-RuntimeType) {
        # AND THEN WAIT FOR IT. The launcher's start exits 0 without acting in
        # more than one state, so `exakit start` reported success over a
        # database that never came up; Wait-PersonalReadyOrDeploy asks the
        # database instead of the record and runs the launcher's own deploy
        # when nothing answers. The wait lives here rather than inside
        # Start-Personal, which other callers run as a best-effort nudge.
        # A deploy that met the WSL kernel ends with the WSL fix named, as a
        # start that met it does (Stop-PersonalStartNetworkBlocked).
        "personal" {
            Start-Personal
            if (-not (Wait-PersonalReadyOrDeploy) -and $script:PersonalStartNetworkBlocked) {
                Stop-PersonalStartNetworkBlocked
            }
        }
    }
}

# Test-ExakitRuntimeUpdateStaged - true for an Exasol Personal MAJOR upgrade: a
# data migration with its own backup-gated three-step flow (--plan, --backup,
# --apply), which a single y/N is not informed consent for.
# Twin of exakit_runtime_update_is_staged in setup/lib/common.sh.
function Test-ExakitRuntimeUpdateStaged {
    param([string]$Installed, [string]$Advertised)
    if ((Get-RuntimeType) -ne "personal") { return $false }
    $installedMajor = Get-ExakitMajorVersion $Installed
    $advertisedMajor = Get-ExakitMajorVersion $Advertised
    if (-not $installedMajor -or -not $advertisedMajor) { return $false }
    return ($installedMajor -ne $advertisedMajor)
}

# Get-ExakitMajorVersion - "2.1.0" -> "2", "v2026.2.0" -> "2026". Empty when
# the string does not start with a number.
# Twin of exakit_major_version in setup/lib/common.sh.
function Get-ExakitMajorVersion {
    param([string]$Version)
    if (-not $Version) { return "" }
    $match = [regex]::Match($Version.TrimStart("v"), '^\d+')
    if ($match.Success) { return $match.Value }
    return ""
}

# Get-ExakitRuntimeUpdatePreanswer - "yes", "no", or "" when nobody has answered
# yet. Two ways to answer without a prompt, and they are the ways this kit already
# uses: `exakit update -Yes` (the uninstall flag spelling, and -y/--yes too) and
# EXAKIT_CONFIRM_RUNTIME_UPDATE, the variable that already pre-answers
# `exakit update runtime`. One opt-in, both entry points.
# Twin of exakit_runtime_update_preanswer in setup/lib/common.sh.
function Get-ExakitRuntimeUpdatePreanswer {
    param([bool]$AssumeYes = $false)
    if ($AssumeYes) { return "yes" }
    $preset = [Environment]::GetEnvironmentVariable("EXAKIT_CONFIRM_RUNTIME_UPDATE")
    if ($preset) {
        if ($preset -cmatch '^(1|y|Y|yes|YES|Yes)$') { return "yes" }
        if ($preset -cmatch '^(0|n|N|no|NO|No)$') { return "no" }
    }
    return ""
}

# Write-ExakitRuntimeUpdateExplanation - what the user is about to agree to,
# before they agree to it: that the database goes down, roughly for how long, that
# it comes back up, and what happens to the data. Stopping a database is
# disruptive and outward-facing; a bare "[y/N]" is not enough to consent to it.
# Twin of exakit_runtime_update_explain in setup/lib/common.sh.
function Write-ExakitRuntimeUpdateExplanation {
    param([string]$Actual, [string]$Installed, [string]$Advertised)
    Warn2 "$Actual $Installed -> $Advertised needs the database stopped."
    # Said: the updater that stops it (Update-Personal) does not say it again.
    $script:ExakitRuntimeUpdateSaid = $true
    switch ($Actual) {
        "personal" {
            Info "The launcher is replaced; the database is checked afterwards and started again if it ends up down - usually under a minute."
            Info "Your data is kept: this update neither deletes nor migrates the tables in your database."
        }
        default {
            Info "The database goes down for the update and is started again afterwards."
            Info "Your data is kept."
        }
    }
}

# Invoke-ExakitRuntimeUpdateApply - stop, update, start, report. Update-Personal
# owns the sequence itself, and it is called here exactly as
# `exakit update runtime` calls it. What this adds is the one thing the prompt
# promises: a database that was up before this command is up after it.
# An update that did not happen ($script:PersonalUpdateResult "undone": said,
# and put back) is never reported as updated.
# Twin of exakit_apply_runtime_update in setup/lib/common.sh.
function Invoke-ExakitRuntimeUpdateApply {
    param([Parameter(Mandatory)][string]$Component, [string]$Advertised)
    $wasRunning = ((Get-ExakitRuntimeStatus) -eq "running")
    # The offer above IS the confirmation the runtime updater asks for. Asking one
    # question twice is not a safety feature, so the answer is passed down.
    $env:EXAKIT_CONFIRM_RUNTIME_UPDATE = "1"
    # An updater that stops the database itself starts it again itself, once
    # (Update-Personal: the one restart of the update to 2.5), and says so in
    # $script:PersonalUpdateRestarted: it is never started a second time here.
    $script:PersonalUpdateResult = ""
    $script:PersonalUpdateRestarted = $false
    Invoke-ExakitRuntimeComponentUpdate -Component $Component -Advertised $Advertised
    $script:ExakitRuntimeUpdateSaid = $false
    # NOT UPDATED is never reported as updated: the updater said why and put
    # back what it had changed, and the next update tries again.
    if ($script:PersonalUpdateResult -eq "undone") { return }
    $status = Get-ExakitRuntimeStatus
    if ($wasRunning -and -not $script:PersonalUpdateRestarted -and $status -and $status -ne "running" -and $status -ne "starting") {
        Info "Bringing the database back up"
        Start-ExakitRuntime
        $status = Get-ExakitRuntimeStatus
    }
    if ($status -eq "running") {
        Ok "Runtime updated and the database is running again."
    } elseif ($status -eq "starting") {
        Ok "Runtime updated; the database is still coming up - check it with: exakit status"
    } elseif (-not $status) {
        Ok "Runtime updated."
    } else {
        Warn2 "Runtime updated, but the database reports '$status' - start it with: exakit start"
    }
}

# Invoke-ExakitRuntimeUpdateOffer - the heavy part of a routine `exakit update`,
# done here instead of being handed to the user as homework, with no question.
# Returns $true when it was applied, $false when it was deferred (a major
# upgrade, or EXAKIT_CONFIRM_RUNTIME_UPDATE=0, and then prints the command),
# "undone" when it did not happen and what it had changed was put back (said
# by the updater: the next `exakit update` tries again).
#
# On backups: the kit has no data-export facility, and a minor launcher update
# needs none - it replaces the launcher and leaves the deployment's data alone.
# The one runtime change that IS a data migration is the Exasol Personal major
# upgrade, which already has a real backup inside its own three-step flow -
# which is why this function refuses to start it from a y/N.
# Twin of exakit_offer_runtime_update in setup/lib/common.sh.
function Invoke-ExakitRuntimeUpdateOffer {
    param(
        [Parameter(Mandatory)][string]$Component,
        [string]$Actual,
        [string]$Installed,
        [string]$Advertised,
        [bool]$AssumeYes = $false
    )
    if (Test-ExakitRuntimeUpdateStaged -Installed $Installed -Advertised $Advertised) {
        Warn2 "$Actual $Installed -> $Advertised is a major upgrade: it needs a backup and a data migration, so a routine update does not start it."
        return $false
    }
    # The runtime update is the point of the update, so it asks nothing: with
    # or without a console or -Yes, the database is stopped, updated and
    # started again, and the run says so first. Only a deliberate
    # EXAKIT_CONFIRM_RUNTIME_UPDATE=0 keeps the database as it is.
    if ((Get-ExakitRuntimeUpdatePreanswer -AssumeYes $AssumeYes) -eq "no") {
        Warn2 "$Actual $Installed -> $Advertised was left alone: the database update is answered 'no' (EXAKIT_CONFIRM_RUNTIME_UPDATE)."
        Info "Apply it when convenient:  exakit update --yes"
        return $false
    }
    Write-ExakitRuntimeUpdateExplanation -Actual $Actual -Installed $Installed -Advertised $Advertised
    Invoke-ExakitRuntimeUpdateApply -Component $Component -Advertised $Advertised
    if ($script:PersonalUpdateResult -eq "undone") { return "undone" }
    return $true
}

# Invoke-ExakitUpdateSessionLimit - the 20-session limit a 2.4 launcher set
# on the kit's database, removed by an update whose launcher is already
# current (U1-alt). Update-Personal lifts it after a launcher swap, and only
# then: a 2.4-made deployment already driven by launcher 2.5.0 kept the limit
# through every `exakit update`. Test-PersonalSessionLimitPending holds every
# guard (the kit's own database, or one the user let the kit use, never in
# kit_database_missing), so a second update does nothing at all. Removing the
# limit is the point of the update to 2.5, so it asks nothing: a running
# database restarts once, with or without a console or -Yes. Only
# EXAKIT_CONFIRM_RUNTIME_UPDATE=0 holds it back (`exakit update --json` without
# -Yes sets it), and then the remedy is `exakit update --yes`. A 0.3.0 database
# still named `default` under such a launcher is renamed to starter-kit-local
# in that same restart (Update-PersonalCurrent). "lifted" (or nothing to do)
# or "failed" (the rename or the lift failed or was held back, said;
# $script:ExakitUpdateLimitRemedy is then the command that applies it). Twin of exakit_update_session_limit.
function Invoke-ExakitUpdateSessionLimit {
    $script:ExakitUpdateLimitRemedy = "exakit update"
    if (-not (Get-Command Test-PersonalSessionLimitPending -ErrorAction SilentlyContinue)) { return "lifted" }
    # A 0.3.0 kit's database still named `default`, under a launcher that is
    # current: renamed to starter-kit-local and its limit lifted, in the one
    # restart of the update to 2.5 (Update-PersonalCurrent).
    if ((Get-Command Update-PersonalCurrent -ErrorAction SilentlyContinue) -and ("" + (Get-PersonalUpdateRenameSource))) {
        if (@(Update-PersonalCurrent)[-1] -ne $true) {
            # Held back by a deliberate no: the row names the command that applies it.
            if ($script:PersonalUpdateKept) { $script:ExakitUpdateLimitRemedy = "exakit update --yes" }
            return "failed"
        }
    }
    # [-1]: the verdict is the last thing it returns; a launcher call inside
    # can put objects of its own on the pipeline.
    if ((Test-PersonalSessionLimitPending) -and (@(Remove-PersonalSessionLimit)[-1] -ne $true)) {
        if ($script:PersonalUpdateKept) { $script:ExakitUpdateLimitRemedy = "exakit update --yes" }
        return "failed"
    }
    # What an update cut short left to do: the kit's old launcher it retires,
    # and the start at its end (Q8).
    if (-not (Get-Command Complete-PersonalUpdateStart -ErrorAction SilentlyContinue)) { return "lifted" }
    $null = Complete-PersonalRetire
    if (@(Complete-PersonalUpdateStart)[-1] -eq $true) { return "lifted" }
    if ($script:PersonalUpdateKept) { $script:ExakitUpdateLimitRemedy = "exakit update --yes" }
    else { $script:ExakitUpdateLimitRemedy = "exakit start" }
    return "failed"
}

# Invoke-ExakitUpdateForeignPersonal <target> <installed> <advertised> - the
# personal row of `exakit update` when the launcher is not the kit's (its
# bytes no longer match the receipt: a 2.4 launcher the user replaced by hand
# with 2.5.0 at the kit's own path). The launcher is left exactly as it is
# (#41), but the database it drives can still be the kit's, with the
# 20-session limit on it (U1-alt follow-up): the foreign arm ran before the
# "current" arms, so the lift never did. Invoke-ExakitUpdateSessionLimit
# decides, with every guard of the lift, and renames a 0.3.0 database still
# named `default` when that launcher is 2.5.0 or later. "" when there is no
# limit to remove and nothing to rename: the caller then runs
# Update-ExakitForeignComponent as before.
# Otherwise it writes the row and returns "deferred" (the lift failed: remedy
# exakit update, as the "current" arms) or "current" (lifted, the launcher at the advertised version). A
# launcher at another version, lifted, returns "" and keeps the row
# Update-ExakitForeignComponent writes. Twin of
# _exakit_update_foreign_personal.
function Invoke-ExakitUpdateForeignPersonal {
    param([string]$Target = "all", [string]$Installed = "", [string]$Advertised = "", [bool]$AssumeYes = $false)
    if (-not (Get-Command Test-PersonalSessionLimitPending -ErrorAction SilentlyContinue)) { return "" }
    # The limit to remove, or a 0.3.0 database still named `default` to rename
    # (Invoke-ExakitUpdateSessionLimit does both, in one restart).
    if (-not (Test-PersonalSessionLimitPending)) {
        if (-not (Get-Command Get-PersonalUpdateRenameSource -ErrorAction SilentlyContinue)) { return "" }
        if (-not ("" + (Get-PersonalUpdateRenameSource))) { return "" }
    }
    if (@(Invoke-ExakitUpdateSessionLimit)[-1] -ne "lifted") {
        Write-ExakitPreservedComponent "personal"
        Add-ExakitUpdateNote -Component "personal" -Outcome "deferred" -From $Installed -To $Advertised -Remedy $script:ExakitUpdateLimitRemedy
        return "deferred"
    }
    if (-not $Advertised -or -not (Test-ExakitVersionSame $Installed $Advertised)) { return "" }
    Write-ExakitPreservedComponent "personal"
    Add-ExakitUpdateNote -Component "personal" -Outcome "current" -From $Installed -To $Advertised
    return "current"
}

# Invoke-ExakitUpdateUserPersonal <installed> <advertised> - the personal row
# of `exakit update` for a database the user let the 0.3.0 kit use
# (runtime.ownership user), run by THEIR launcher, behind the pin: the update
# to 2.5 with that permission (Update-PersonalUser). Their launcher is never
# touched: the kit's own goes into its folder, and the database is renamed to
# starter-kit-local and its limit lifted, in one restart. "" when that is not
# this row: the caller goes on as before (the limit alone,
# Invoke-ExakitUpdateForeignPersonal, else Update-ExakitForeignComponent).
# Otherwise it writes the row and returns "updated", "deferred" (it did not
# happen: said and put back, remedy exakit update, the reason in the row
# under --json; or EXAKIT_CONFIRM_RUNTIME_UPDATE=0, remedy exakit update
# --yes) or "failed" (a Fail under --json). Twin of
# _exakit_update_user_personal.
function Invoke-ExakitUpdateUserPersonal {
    param([string]$Installed = "", [string]$Advertised = "")
    if (-not (Get-Command Update-PersonalUser -ErrorAction SilentlyContinue)) { return "" }
    # The kit's own database on the user's launcher too (Q15): the same update.
    if (@("user", "kit") -notcontains ("" + (Get-ExakitManifestValue "runtime.ownership"))) { return "" }
    $script:PersonalUpdateResult = ""
    $script:PersonalUpdateWhy = ""
    try {
        $null = Update-PersonalUser -Installed $Installed -Advertised $Advertised
    } catch {
        if (-not $script:ExakitUpdateJson) { throw }
        $userError = "" + $_.Exception.Message
        if (-not $userError) { $userError = "the update did not finish (see exakit logs)" }
        $userFix = Get-ExakitUpdateFailureRemedy -Component "personal" -Reason $userError
        Add-ExakitUpdateNote -Component "personal" -Outcome "failed" -From $Installed -To $Advertised `
            -Remedy $userFix.Remedy -ErrorText $userError -Hint $userFix.Hint
        return "failed"
    }
    switch ("" + $script:PersonalUpdateResult) {
        "updated" {
            Add-ExakitUpdateNote -Component "personal" -Outcome "updated" -From $Installed -To $Advertised
            return "updated"
        }
        "undone" {
            Add-ExakitUpdateNote -Component "personal" -Outcome "deferred" -From $Installed -To $Advertised -Remedy "exakit update" `
                -ErrorText $script:PersonalUpdateWhy -Hint "Run exakit update again once that is solved."
            return "deferred"
        }
        "kept" {
            Add-ExakitUpdateNote -Component "personal" -Outcome "deferred" -From $Installed -To $Advertised -Remedy "exakit update --yes"
            return "deferred"
        }
    }
    return ""
}

# Invoke-CmdUpdate - apply the advertised versions. Prints its work plan, not the
# full table. A pending runtime change stops the database, so it is applied only
# for an answer this run was given: the console is asked, -AssumeYes and
# EXAKIT_CONFIRM_RUNTIME_UPDATE answer without asking, and an unattended run with
# neither defers it with the exact command that applies it later.
# Twin of exakit_update in setup/lib/common.sh.
# Get-ExakitRuntimeEngine - the container engine the deployment runs on
# ("docker" or "podman"), or "" with no Personal runtime recorded. Windows is
# always an engine platform. Twin of exakit_runtime_engine in common.sh.
function Get-ExakitRuntimeEngine {
    if ((Get-RuntimeType) -ne "personal") { return "" }
    if (-not (Get-Command Get-PersonalEngineRecorded -ErrorAction SilentlyContinue)) { return "" }
    return "" + (Get-PersonalEngineRecorded)
}

# Add-ExakitUpdateNote (one row of the --json result) lives in
# lib/exakit-common.ps1: core-setup.ps1 reports through it too.

# Get-ExakitUpdateFailureRemedy <component> <reason> - @{ Remedy; Hint } for a
# failed update: "exakit update <component>" unless the reason names a fix that
# re-running cannot reach. A WSL kernel does not change by itself: the update
# does not check WSL, but it restarts a database that was running once the
# launcher is swapped, and on WSL older than 2.7 that start fails at the 2.4
# deployment network (Stop-PersonalStartNetworkBlocked). The launcher WAS
# updated then, so re-running the update answers "current" and never starts
# the database: the next step is the WSL fix, then a start. Twin of
# _exakit_update_failure_remedy.
function Get-ExakitUpdateFailureRemedy {
    param([string]$Component = "", [string]$Reason = "")
    $remedy = "exakit update"
    if ($Component) { $remedy = "exakit update $Component" }
    $hint = ""
    if ("$Reason" -match 'wsl --update') {
        $remedy = "wsl --update"
        $hint = "The launcher was updated, but the database could not start: this WSL kernel cannot create the deployment network. Run wsl --update, then wsl --shutdown, then exakit start."
    }
    return [pscustomobject]@{ Remedy = $remedy; Hint = $hint }
}

# Write-ExakitUpdateJsonReport - the one object `exakit update --json` prints:
# what was updated, deferred, left current, skipped or failed, and the one
# command that resolves what is left. Twin of _exakit_update_json_report.
function Write-ExakitUpdateJsonReport {
    param([bool]$RunFailed = $false, [string]$RunError = "")
    $updated = @(); $deferred = @(); $blocked = @(); $current = @()
    $skipped = @(); $ahead = @(); $failed = @()
    $runRow = $null
    $versionsRow = $null
    foreach ($row in @($script:ExakitUpdateResults)) {
        # A row with no component is a run-level failure: a handed-over run's
        # own reason for ending outside every component row (see
        # Invoke-CmdUpdate). It stands in for the anonymous run entry below,
        # and like that entry only when no component row failed.
        # Or it is the "versions" row: the manifest the run read and why its
        # check failed. The last one stands - a handed-over run asked again.
        if (-not $row.component) {
            if ($row.outcome -eq "failed" -and $null -eq $runRow) { $runRow = $row }
            if ($row.outcome -eq "versions") { $versionsRow = $row }
            continue
        }
        $entry = [ordered]@{ component = $row.component }
        $entry.from = $(if ($row.from) { $row.from } else { $null })
        $entry.to = $(if ($row.to) { $row.to } else { $null })
        if ($row.remedy) { $entry.remedy = $row.remedy }
        if ($row.error) { $entry.error = $row.error }
        if ($row.hint) { $entry.remedy_hint = $row.hint }
        switch ($row.outcome) {
            "updated"  { $updated += [pscustomobject]$entry }
            "deferred" { $deferred += [pscustomobject]$entry }
            "blocked"  { $blocked += [pscustomobject]$entry }
            "current"  { $current += $row.component }
            "skipped"  { $skipped += [pscustomobject]$entry }
            "ahead"    { $ahead += [pscustomobject]$entry }
            "failed"   { $failed += [pscustomobject]$entry }
        }
    }
    # A check that could not reach the manifest is a failed run, never
    # "current": what was compared is only what this kit already knew.
    $manifestSource = $null
    $checkFailed = $false
    if ($null -ne $versionsRow) {
        if ($versionsRow.from) { $manifestSource = "" + $versionsRow.from }
        if ($versionsRow.error) { $checkFailed = $true }
    }
    # The network row is always there when the check failed, and first:
    # offline, downloads usually fail too, and the reason the check failed is
    # the one to fix. Twin of the same row in _exakit_update_json_report.
    if ($checkFailed) {
        $checkHint = $(if ($versionsRow.hint) { "" + $versionsRow.hint } else { "Retry: exakit update" })
        $failed = @([pscustomobject]([ordered]@{ component = $null; from = $null; to = $null; remedy = "exakit update"
            error = "could not check for updates (network): $($versionsRow.error)"
            remedy_hint = $checkHint })) + @($failed)
    }
    if ($failed.Count -eq 0 -and $null -ne $runRow) {
        $runEntry = [ordered]@{ component = $null; from = $null; to = $null
            remedy = $(if ($runRow.remedy) { $runRow.remedy } else { "exakit update" })
            error = $(if ($runRow.error) { $runRow.error } else { "the update did not finish (see exakit logs)" }) }
        if ($runRow.hint) { $runEntry.remedy_hint = $runRow.hint }
        $failed += [pscustomobject]$runEntry
    } elseif ($RunFailed -and $failed.Count -eq 0) {
        $msg = $(if ($RunError) { $RunError } else { "the update did not finish (see exakit logs)" })
        $runFix = Get-ExakitUpdateFailureRemedy -Component "" -Reason $RunError
        $runEntry = [ordered]@{ component = $null; from = $null; to = $null; remedy = $runFix.Remedy; error = $msg }
        if ($runFix.Hint) { $runEntry.remedy_hint = $runFix.Hint }
        $failed += [pscustomobject]$runEntry
    }
    $hint = $null
    if ($failed.Count -gt 0) {
        $status = "failed"; $remedy = $(if ($failed[0].remedy) { $failed[0].remedy } else { "exakit update" })
        if ($failed[0].PSObject.Properties["remedy_hint"]) { $hint = $failed[0].remedy_hint }
    } elseif ($deferred.Count -gt 0) {
        $status = "deferred"; $remedy = $(if ($deferred[0].remedy) { $deferred[0].remedy } else { "exakit update --yes" })
        # A row that says why it waits says it best. New kit setup that waits
        # for a STOPPED database is deferred too, and its remedy says so: no
        # hint. Twin of the same conditions in _exakit_update_json_report.
        if ($deferred[0].PSObject.Properties["remedy_hint"] -and $deferred[0].remedy_hint) {
            $hint = $deferred[0].remedy_hint
        } elseif ($deferred[0].component -eq "core-setup") {
            $hint = $null
        } elseif ($remedy -eq "exakit update") {
            $hint = "the starter kit itself was updated; run 'exakit update' again so the rest is updated by the new kit"
        } else {
            $hint = "a database change needs the database stopped; --yes (or EXAKIT_CONFIRM_RUNTIME_UPDATE=1) applies it unattended"
        }
    } elseif ($blocked.Count -gt 0) {
        $status = "blocked"; $remedy = "exakit update"
    } elseif ($updated.Count -gt 0) {
        $status = "updated"; $remedy = $null
    } else {
        $status = "current"; $remedy = $null
    }
    # A component behind its advertised version that was KEPT (not the kit's)
    # is not "current": the top-level hint names them. Twin of the `kept`
    # line in _exakit_update_json_report.
    $kept = @($skipped | Where-Object { $_.PSObject.Properties["remedy_hint"] -and $_.from -and $_.to -and $_.from -ne $_.to })
    if ($kept.Count -gt 0 -and -not $hint) {
        $hint = "kept as they are, behind the advertised version: " + (($kept | ForEach-Object { "$($_.component) $($_.from) -> $($_.to)" }) -join ", ") + " - installed outside the kit, so their owner updates them"
    }
    $payload = [ordered]@{
        ok = ($failed.Count -eq 0); status = $status
        updated = @($updated); deferred = @($deferred); blocked = @($blocked); current = @($current)
        skipped = @($skipped); ahead = @($ahead); failed = @($failed)
        remedy = $remedy; remedy_hint = $hint
        manifest_source = $manifestSource; check_failed = $checkFailed
    }
    Write-Output ($payload | ConvertTo-Json -Depth 5)
    if ($failed.Count -gt 0) { exit 1 }
}

function Invoke-CmdUpdate {
    param([string]$Target = "all", [string[]]$More = @(), [bool]$AssumeYes = $false, [bool]$Json = $false)
    if ($Json) { Assert-ExakitInstalled -Json } else { Assert-ExakitInstalled }
    Initialize-ExakitLogging
    # Showing updates is one of the two moments the add-ons' GitHub names, links
    # and Abouts are looked up (the other is the install's offer).
    if (Get-Command Update-ExakitMarketplaceAboutCache -ErrorAction SilentlyContinue) {
        try { Update-ExakitMarketplaceAboutCache -All } catch { }
    }
    # AN EMPTY ID IS BAD INPUT, NEVER "EVERYTHING": `exakit update dash-server
    # $extra` with an empty $extra, or a leading "", was read as no id and so
    # as the whole kit. Each id is named by its position among the words left
    # once the options are taken out. Twin of the same check in exakit_update.
    $idList = @($More)
    if ($PSBoundParameters.ContainsKey("Target")) { $idList = @($Target) + $idList }
    for ($idPos = 0; $idPos -lt $idList.Count; $idPos++) {
        if ("" -eq "$($idList[$idPos])") {
            Deny-ExakitInput "Component id $($idPos + 1) of 'exakit update' is empty. Name each component to update, or run 'exakit update' alone to update everything."
        }
    }
    if (-not $Target) { $Target = "all" }
    # An unknown target is bad input: refused before anything runs, exit 2,
    # as JSON under --json - what exakit_update's reject does. Resolved out
    # here, not inside the silenced run below, where Get-ExakitUpdateTargets'
    # Fail would be swallowed with the screen and the object would blame an
    # updater that never ran.
    if (-not (Test-ExakitUpdateTarget $Target)) {
        Deny-ExakitInput "Unknown update target '$Target' (see: exakit version)"
    }
    # A RUN HANDED OVER BY A --json RUN IS A --json RUN. Its rows go to the
    # parent's results file (Add-ExakitUpdateNote), and only in JSON mode is a
    # failed updater a failed row with its reason while the rest are still
    # tried; without it the first Fail ended the run and the parent reported
    # an anonymous exit code. Kits that hand over without --json still set the
    # results file, so the file is the signal. Twin of the inherited
    # EXAKIT_UPDATE_JSON=1 in the shell's handover.
    if (-not $Json -and $env:EXAKIT_UPDATE_HANDOVER -eq "1" -and $env:EXAKIT_UPDATE_RESULTS_FILE) {
        $Json = $true
    }
    $components = $null
    $More = @($More | Where-Object { $_ })
    if ($More.Count -gt 0) {
        if ($Target -eq "all") {
            Deny-ExakitInput "'exakit update' with no id updates everything; name components instead of 'all' to update only those."
        }
        $components = New-Object System.Collections.ArrayList
        foreach ($id in @($Target) + $More) {
            if ($id -eq "all") { Deny-ExakitInput "'all' cannot be named beside other components: 'exakit update' alone updates everything." }
            if (-not (Test-ExakitUpdateTarget $id)) { Deny-ExakitInput "Unknown update target '$id' (see: exakit version)" }
            foreach ($resolved in @(Get-ExakitUpdateTargets -Target $id)) {
                if (-not $components.Contains($resolved)) { [void]$components.Add($resolved) }
            }
        }
        $Target = (@($Target) + $More) -join " "
    }
    # ONE UPDATE AT A TIME: a second run waits for the first and says so, or
    # stops with exit 1 and the reason. Twin of exakit_update_lock_acquire.
    if (-not (Enter-ExakitUpdateLock -Json $Json)) { exit 1 }
    try {
        Invoke-CmdUpdateLocked -Target $Target -Components $components -AssumeYes $AssumeYes -Json $Json
    } finally {
        Exit-ExakitUpdateLock
    }
}

# Enter-ExakitUpdateLock - take $EXAKIT_HOME\.update.lock, or wait for the run
# that holds it (EXAKIT_UPDATE_LOCK_WAIT seconds, default 900) with a line that
# names it and a spinner. $false when the wait ran out: the reason is printed
# (as the one JSON object under --json) and the caller exits 1. The lock holds
# the pid and the process start time, so a killed run's lock is recognised as
# dead and taken over. A run handed over by the previous kit's updater is part
# of the run that holds it and takes none. Twin of exakit_update_lock_acquire
# in common.sh.
$script:ExakitUpdateLockHeld = $false
function Enter-ExakitUpdateLock {
    param([bool]$Json = $false)
    if ($env:EXAKIT_UPDATE_HANDOVER -eq "1") { return $true }
    $lock = Join-Path $script:ExakitHome ".update.lock"
    $limit = 900
    if ($env:EXAKIT_UPDATE_LOCK_WAIT -match '^[0-9]+$') { $limit = [int]$env:EXAKIT_UPDATE_LOCK_WAIT }
    $me = Get-Process -Id $PID
    $mine = "$PID`n$($me.StartTime.ToString('o'))`n"
    $waited = 0
    $said = $false
    $spun = $false
    $holder = ""
    # The two lock lines are info lines, the bullet Info draws, on stderr as
    # info >&2 in the twin: under --json stdout is the one object.
    $sayInfo = {
        param([string]$Text)
        $bullet = $script:UiBullet
        if (-not $bullet) { $bullet = "-" }
        if ($script:UiFancy) { [Console]::Error.WriteLine(("    {0}{1}{2} {3}" -f $script:UiDim, $bullet, $script:UiReset, $Text)) }
        else { [Console]::Error.WriteLine(("    {0} {1}" -f $bullet, $Text)) }
        Write-ExakitLog "INFO" $Text
    }
    try {
        while ($true) {
            try {
                New-Item -ItemType Directory -Force -Path $script:ExakitHome | Out-Null
                # CreateNew: creating the file is the test, so two runs can never
                # both see "free" and both go ahead.
                $stream = [System.IO.File]::Open($lock, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
                try {
                    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($mine)
                    $stream.Write($bytes, 0, $bytes.Length)
                } finally { $stream.Dispose() }
                $script:ExakitUpdateLockHeld = $true
                # The spinner owns its line until it is stopped: a line printed
                # under it lands on the end of its last frame.
                if ($spun) { Stop-ExakitSpinner; $spun = $false }
                if ($said) { & $sayInfo "The other update finished - continuing" }
                return $true
            } catch [System.IO.IOException] { }
            $lines = @(Get-Content -Path $lock -ErrorAction SilentlyContinue)
            $holder = ""
            $holderStart = ""
            if ($lines.Count -ge 1) { $holder = ("" + $lines[0]).Trim() }
            if ($lines.Count -ge 2) { $holderStart = ("" + $lines[1]).Trim() }
            # This process already holds it (a second update in the same run).
            if ($holder -eq "$PID") { $script:ExakitUpdateLockHeld = $true; return $true }
            $alive = $false
            if ($holder -match '^[0-9]+$') {
                $proc = Get-Process -Id ([int]$holder) -ErrorAction SilentlyContinue
                if ($proc) {
                    $alive = $true
                    try { if ($holderStart -and $proc.StartTime.ToString('o') -ne $holderStart) { $alive = $false } } catch { }
                }
            }
            if ($holder -and -not $alive) {
                # A run that died without its finally (killed, a closed lid).
                Remove-Item -Force -Path $lock -ErrorAction SilentlyContinue
                continue
            }
            if ($alive -and -not $said) {
                & $sayInfo "Another exakit update is running (pid $holder) - waiting for it to finish"
                $said = $true
                if (-not $Json -and (Get-Command Start-ExakitSpinner -ErrorAction SilentlyContinue)) {
                    Start-ExakitSpinner "Waiting for the other exakit update (pid $holder) to finish"
                    $spun = $true
                }
            }
            if ($waited -ge $limit) {
                if ($spun) { Stop-ExakitSpinner; $spun = $false }
                $why = "another exakit update (pid $holder) is still running after ${limit}s"
                if ($Json) {
                    Write-Output ([ordered]@{ ok = $false; status = "failed"; remedy = "exakit update"
                        remedy_hint = "$why; let it finish, then run exakit update again" } | ConvertTo-Json)
                } else {
                    Write-Host "  x Not updating: $why. Let it finish, then run exakit update again." -ForegroundColor Red
                    Write-ExakitLog "ERROR" "Not updating: $why"
                }
                return $false
            }
            Start-Sleep -Seconds 1
            $waited += 1
        }
    } finally {
        if ($spun) { Stop-ExakitSpinner }
    }
}

function Exit-ExakitUpdateLock {
    if (-not $script:ExakitUpdateLockHeld) { return }
    $script:ExakitUpdateLockHeld = $false
    Remove-Item -Force -Path (Join-Path $script:ExakitHome ".update.lock") -ErrorAction SilentlyContinue
}

# Invoke-CmdUpdateLocked - the update itself, under the lock Invoke-CmdUpdate
# took.
function Invoke-CmdUpdateLocked {
    param([string]$Target = "all", $Components = $null, [bool]$AssumeYes = $false, [bool]$Json = $false)
    $components = $Components
    # An install from before the TLS pin records it first, once the arguments are known good, (SEC-14), so every
    # client this update rewrites carries it. Silent under --json, whose
    # stdout is one object. Twin of cmd_update.
    if ($Json) { & { Confirm-ExakitTlsPinned } *> $null } else { Confirm-ExakitTlsPinned }
    if (-not $Json) {
        Invoke-ExakitUpdateRun -Target $Target -Components $components -AssumeYes $AssumeYes
        return
    }
    # --json: the same run with every screen line discarded (the log keeps
    # them) and ONE object on stdout at the end. Nothing may prompt under
    # --json, so a database change that was not pre-answered is deferred and
    # named in remedy. An updater's Fail throws, so the run ends in the
    # object rather than a bare exit. Twin of exakit_update's --json arm.
    $script:ExakitUpdateJson = $true
    $script:ExakitUpdateResults = New-Object System.Collections.ArrayList
    # The caller's own answer stands: EXAKIT_CONFIRM_RUNTIME_UPDATE=1 (or
    # -AssumeYes) applies the database change, 0 defers it. Only a missing or
    # unreadable answer defaults to "no", so the run can never reach a prompt.
    # Twin of the case arm in exakit_update.
    if (-not $AssumeYes) {
        $confirmAnswer = "" + $env:EXAKIT_CONFIRM_RUNTIME_UPDATE
        if ($confirmAnswer -cnotmatch '^(1|y|Y|yes|YES|Yes|0|n|N|no|NO|No)$') { $env:EXAKIT_CONFIRM_RUNTIME_UPDATE = "0" }
    }
    $runFailed = $false
    $runError = ""
    try {
        # A loader while the run is silent; the spinner stops before the
        # object prints. Twin of the ui_spin_begin around _exakit_update_run.
        Invoke-ExakitWithSpinner -Label "Applying updates (every line goes to the log: exakit logs)" -Body {
            & { Invoke-ExakitUpdateRun -Target $Target -Components $components -AssumeYes $AssumeYes } *> $null
        } | Out-Null
    } catch {
        $runFailed = $true
        $runError = "" + $_.Exception.Message
        # A HANDED-OVER RUN'S REASON GOES BACK TO THE RUN THAT STARTED IT. Its
        # own object is discarded with its screen, so a failure outside every
        # component row (a Fail in the run body, a throw from the new-setup
        # check) is written to the parent's results file as a run-level row:
        # no component, the reason, and the remedy and hint THAT reason calls
        # for. The parent used to answer only "the updated kit's update run did
        # not finish". No component is also what keeps older parents safe:
        # every reader before this one skips a row without one. Bash needs no
        # row: its parent reads the failure note the new run's die() left
        # (_exakit_update_note_end).
        if ($runError -and $env:EXAKIT_UPDATE_HANDOVER -eq "1" -and $env:EXAKIT_UPDATE_RESULTS_FILE) {
            $runFix = Get-ExakitUpdateFailureRemedy -Component "" -Reason $runError
            Add-ExakitUpdateNote -Component "" -Outcome "failed" -Remedy $runFix.Remedy -ErrorText $runError -Hint $runFix.Hint
        }
    }
    Write-ExakitUpdateJsonReport -RunFailed $runFailed -RunError $runError
}

# Get-ExakitHandoverTarget - what the new kit is handed after this process
# updated the kit itself. "all" stays all: the new kit's list may hold
# components this one does not know. Named ids hand over the kit and the ids
# after it - the ones before it are done, and handing them over again listed
# them under both updated and current. The kit stays in the list so the new
# run makes its new-setup check; it skips the kit itself. Twin of
# _exakit_update_handover_target in common.sh.
function Get-ExakitHandoverTarget {
    param([string]$Target = "all", [string[]]$Targets = @(), [string]$Kit = "exakit")
    if ($Target -eq "all") { return "all" }
    $after = New-Object System.Collections.ArrayList
    $seen = $false
    foreach ($t in $Targets) {
        if ($seen) { [void]$after.Add($t) }
        elseif ($t -eq $Kit) { $seen = $true }
    }
    return ((@("exakit") + @($after)) -join " ")
}

# Invoke-ExakitUpdateRun - the body of `exakit update`: one pass over the
# targets, applying what is advertised. Twin of _exakit_update_run.
function Invoke-ExakitUpdateRun {
    param([string]$Target = "all", $Components = $null, [bool]$AssumeYes = $false)
    if ($AssumeYes) {
        # -Yes answers the only question this command asks: may it stop the
        # database. The runtime updater reads the same variable, so an
        # explicit `exakit update runtime -Yes` is unprompted for the same reason.
        $env:EXAKIT_CONFIRM_RUNTIME_UPDATE = "1"
    }
    # An explicit update applies what is advertised RIGHT NOW.
    if ($script:VersionPolicy -eq "manifest") {
        # The one phase that can reach the network, so the one most worth
        # narrating: on a network that cannot reach the manifest it is also the
        # longest wait in the command.
        Invoke-ExakitWithSpinner -Label "Checking for newer versions" -Body {
            Update-ExakitVersionsCache -Force | Out-Null
            Resolve-ExakitVersionsDoc | Out-Null
        } | Out-Null
    }
    Write-ExakitVersionsSourceLine
    # Which manifest this run reads, and why the check failed when it did: one
    # row with no component, read by Write-ExakitUpdateJsonReport (older
    # readers skip a row without a component). A failed check ends the run
    # with exit 1 below, whatever else it did. Twin of the same row in
    # _exakit_update_run.
    $checkError = ""
    if ($script:VersionPolicy -eq "manifest") {
        $checkError = Get-ExakitVersionsCheckError
        $checkHint = ""
        if ($checkError) { $checkHint = Get-ExakitVersionsKnownText }
        Add-ExakitUpdateNote -Component "" -Outcome "versions" -From (Get-ExakitVersionsSource) `
            -To ("" + (Get-ExakitVersionsValue -Path "updated")) -ErrorText $checkError -Hint $checkHint
    }
    $deferred = 0
    $acted = 0
    $doneList = @()
    $refreshedList = @()
    $missingList = @()
    # Explicit updates of the database that did not happen and were put back
    # (exakit update personal): failed, as on macOS and Linux.
    $putBackFailed = 0
    $script:ExakitKitSwapped = $false
    # Several ids (exakit update exapump dbt-exasol) arrive already resolved in
    # -Components, and $Target holds them joined by spaces for the handover and
    # the messages: resolving the joined string again was "Unknown update
    # target: exapump dbt-exasol". Twin of the <targets> list _exakit_update_run
    # takes.
    if ($null -ne $Components) { $targets = @($Components) } else { $targets = @(Get-ExakitUpdateTargets -Target $Target) }
    foreach ($component in $targets) {
        # A run handed over by the previous kit's updater: that run already
        # updated the kit, and listing it again would report it twice.
        if ($component -eq "exakit" -and $env:EXAKIT_UPDATE_HANDOVER -eq "1") { continue }
        $actual = Get-ExakitActualTarget $component
        $current = Get-ExakitComponentCurrent $actual
        $available = Get-ExakitComponentAvailable $actual
        # THE KIT WAS REPLACED UNDER THIS PROCESS (in place, or staged for the
        # moment it exits), so nothing after it runs here: every function
        # below was dot-sourced from the OLD kit, and carrying on ran the old
        # Update-Personal against the new launcher - a kit release's own update
        # checks skipped on the very update they were written for. The rest is
        # deferred to the next `exakit update`, which the new kit runs. This
        # only protects the hops AFTER the kit that carries it. Twin of the
        # same arm in _exakit_update_run.
        if ($script:ExakitKitSwapped) {
            Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy "exakit update"
            continue
        }
        # A database that ran on the user's own launcher, already at the
        # advertised version: the kit's own launcher goes into the kit's folder
        # (Install-PersonalKitCopy), and the row goes on as the kit's own.
        # Theirs is not touched. Twin of the same step in _exakit_update_run.
        if ($actual -eq "personal" -and $current -and $available -and (Get-Command Install-PersonalKitCopy -ErrorAction SilentlyContinue)) {
            $null = Install-PersonalKitCopy -Version $available
        }
        # A component the kit did not install (ownership receipt) is never
        # written by the kit: behind the advertised version it is updated
        # through the tool that owns it, or kept with the command to run (see
        # Update-ExakitForeignComponent). Twin of the same arm in _exakit_update_run.
        if ($current -and $current -ne "not installed" -and -not (Test-ExakitComponentManaged $actual)) {
            # A database the user let the 0.3.0 kit use, run by their own
            # launcher behind the pin: the kit gets its own launcher, and theirs
            # is not touched (Invoke-ExakitUpdateUserPersonal).
            # A launcher the kit did not install can still drive the kit's own
            # database with the 20-session limit on it: the launcher stays as
            # it is, the limit is removed (Invoke-ExakitUpdateForeignPersonal).
            if ($actual -eq "personal") {
                $userRow = "" + @(Invoke-ExakitUpdateUserPersonal -Installed $current -Advertised $available)[-1]
                if ($userRow) {
                    if ($userRow -eq "updated") { $acted += 1; $doneList += $actual }
                    elseif ($userRow -eq "deferred") { $deferred += 1 }
                    continue
                }
                $foreignLimit = "" + @(Invoke-ExakitUpdateForeignPersonal -Target $Target -Installed $current -Advertised $available -AssumeYes $AssumeYes)[-1]
                if ($foreignLimit -eq "deferred") { $deferred += 1 }
                if ($foreignLimit) { continue }
            }
            $foreign = @(Update-ExakitForeignComponent -Id $actual -Installed $current -Advertised $available)[-1]
            if ($foreign -eq "updated") {
                $acted += 1
                $doneList += $actual
            }
            continue
        }
        # No build for this machine: a routine update stays quiet about it (there is
        # nothing the user can do), and an explicit target says why rather than
        # failing deep inside the installer.
        if (-not (Test-ExakitComponentSupported $actual)) {
            Add-ExakitUpdateNote -Component $actual -Outcome "skipped" -From $current -To $available
            if ($Target -eq "all") { continue }
            Fail "$actual has no build for this platform, so there is nothing to update."
        }
        # A NAMED ADD-ON THAT WAS NEVER INSTALLED. Only an explicit id reaches
        # here (all lists installed add-ons only). Its module refused with "not
        # kit-owned; its owner manages updates" and the row's remedy was this
        # same command, so an agent obeying remedy looped on it. With no kit
        # receipt and nothing of the user's on the machine, the answer is the
        # install. Twin of the same arm in _exakit_update_run.
        if (-not $current -and (Get-ExakitMarketplaceAddon $actual) -and
                -not (Get-ExakitManifestValue (Get-ExakitOwnershipKey $actual)) -and
                -not (Test-ExakitAddonSystemPresent $actual)) {
            Warn2 "$actual is not installed, so there is nothing to update. Install it with: exakit marketplace $actual"
            Add-ExakitUpdateNote -Component $actual -Outcome "failed" -From "" -To $available `
                -Remedy "exakit marketplace $actual" -ErrorText "$actual is not installed, so there is nothing to update." `
                -Hint "Install it with: exakit marketplace $actual"
            $missingList += $actual
            $acted += 1
            continue
        }
        # Nothing advertised for this component (unreadable manifest, or a
        # component this kit knows nothing about): a routine update says so and
        # moves on. An explicit single target still runs, so its updater can
        # report the real reason.
        if ($Target -eq "all" -and -not $available) {
            Warn2 "No advertised version for $actual - skipping it. Details: exakit version"
            Add-ExakitUpdateNote -Component $actual -Outcome "skipped" -From $current -To ""
            continue
        }
        # Never backwards, and this has to be settled BEFORE the heavy branch.
        # That branch gates on $current -ne $available and then continues, so it
        # used to reach the runtime offer with the installed version AHEAD of the
        # tested one and ask to stop the database for a downgrade - while
        # `exakit version` rendered the same row as "none" and every light
        # component said "keeping yours". Different is not behind. Asked once
        # here, for every component, so no later branch can reach an update path
        # by skipping the question.
        if (Test-ExakitComponentAhead $actual) {
            $shown = $current
            if (-not $shown) { $shown = "unknown" }
            Ok "$actual $shown is newer than the tested $available - keeping yours"
            Add-ExakitUpdateNote -Component $actual -Outcome "ahead" -From $current -To $available
            continue
        }
        # A blanket update stops the database only for an answer it was given: on a
        # console it asks, with -AssumeYes or the env var it was already told, and
        # with neither it defers exactly as it always did. See
        # Invoke-ExakitRuntimeUpdateOffer.
        if ($Target -eq "all" -and (Test-ExakitComponentHeavy $actual)) {
            if ($current -and $available -and $current -ne "unknown" -and -not (Test-ExakitVersionSame $current $available)) {
                # [-1]: the verdict is the LAST thing the offer returns. The
                # updaters it calls can put objects on the pipeline of their own,
                # and an array is truthy no matter what it holds.
                # Under --json a Fail inside the offer (a launcher swap that
                # failed, or the restart after it meeting the WSL kernel, under
                # -Yes) is THIS component's failed row with its reason and
                # remedy, not an anonymous end of run. Twin of the offer
                # subshell in _exakit_update_run.
                try {
                    $applied = @(Invoke-ExakitRuntimeUpdateOffer -Component $component -Actual $actual `
                        -Installed $current -Advertised $available -AssumeYes $AssumeYes)[-1]
                } catch {
                    if (-not $script:ExakitUpdateJson) { throw }
                    $offerError = "" + $_.Exception.Message
                    $offerFix = Get-ExakitUpdateFailureRemedy -Component $component -Reason $offerError
                    Add-ExakitUpdateNote -Component $actual -Outcome "failed" -From $current -To $available `
                        -Remedy $offerFix.Remedy -ErrorText $offerError -Hint $offerFix.Hint
                    continue
                }
                if ($applied -eq $true) {
                    $acted += 1
                    $doneList += $actual
                    Add-ExakitUpdateNote -Component $actual -Outcome "updated" -From $current -To $available
                } elseif ("$applied" -eq "undone") {
                    # It did not happen and was put back, the reason said: the
                    # row waits for the next update. Twin of the offer's 11.
                    $deferred += 1
                    Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy "exakit update" `
                        -ErrorText $script:PersonalUpdateWhy -Hint "Run exakit update again once that is solved."
                } else {
                    $deferred += 1
                    Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy "exakit update --yes"
                }
            } elseif ($actual -eq "personal" -and (@(Invoke-ExakitUpdateSessionLimit)[-1] -ne "lifted")) {
                # The launcher is current and removing the 20-session limit
                # failed (said): the row waits for the next update, as in
                # _exakit_update_run.
                $deferred += 1
                Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy $script:ExakitUpdateLimitRemedy
            } else {
                Add-ExakitUpdateNote -Component $actual -Outcome "current" -From $current -To $available
            }
            continue
        }
        # Only the components this run will actually touch are reported: the work
        # plan, not a status table. `exakit version` is where everything is
        # listed, including what is already current.
        # An add-on that says it needs an update (Test-ExakitAddonNeedsUpdate: a
        # launcher an earlier kit wrote) is updated although the version
        # matches. Twin of _upd_needs in _exakit_update_run.
        # The skill set at the advertised version, but missing from a skill
        # folder this kit reads (Test-ExakitSkillsUnplaced): placed again.
        # A marketplace add-on named EXPLICITLY (exakit update json-tables) runs
        # its update step even at the same version, and the module decides what
        # that run does. Some repair there (a launcher an earlier kit wrote).
        # dash-server moves to a changed EXAKIT_DASH_SERVER_PORT and otherwise
        # changes nothing: it does not restart a running server, which is
        # `exakit stop dash-server`, then `exakit start dash-server`. Only
        # `update all` skips a current one; its row still says current. Twin of
        # the same arm in _exakit_update_run.
        $atVersion = (Test-ExakitVersionSame $current $available) -and -not (Test-ExakitAddonNeedsUpdate $actual) -and
            -not ($actual -eq "skills" -and (Test-ExakitSkillsUnplaced))
        if ($atVersion -and ($Target -eq "all" -or -not (Get-ExakitMarketplaceAddon $component))) {
            # A current launcher can still leave the 20-session limit on the
            # kit's database: `exakit update personal` removes it, as it does
            # after a launcher swap (Invoke-ExakitUpdateSessionLimit).
            if ($actual -eq "personal" -and (@(Invoke-ExakitUpdateSessionLimit)[-1] -ne "lifted") -and
                $script:ExakitUpdateLimitRemedy -eq "exakit update --yes") {
                $deferred += 1
                Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy $script:ExakitUpdateLimitRemedy
                continue
            }
            Add-ExakitUpdateNote -Component $actual -Outcome "current" -From $current -To $available
            continue
        }
        # The table's "update exakit first" verdict has to hold here too, or the
        # manifest's only hard compatibility lever would be advice nobody applies.
        $minKit = Get-ExakitComponentMinKit $actual
        if ($minKit -and -not (Test-ExakitMinKitSatisfied -Required $minKit)) {
            Warn2 "$actual $available needs kit >= $minKit - update the kit first: exakit update"
            Add-ExakitUpdateNote -Component $actual -Outcome "blocked" -From $current -To $available -Remedy "exakit update"
            if ($Target -eq "all") { continue }
            Fail "Refusing to install $actual $available on kit $(Get-ExakitComponentCurrent 'exakit')."
        }
        if ($available) {
            $shown = $current
            if (-not $shown) { $shown = "not installed" }
            Info "$actual $shown -> $available"
        }
        # Under --json each updater's Fail is caught here, recorded as failed,
        # and the rest still run; on the screen it stops the run as before.
        $componentFailed = $false
        $script:PersonalUpdateResult = ""
        $script:PersonalUpdateInUse = $false
        try {
        switch ($component) {
            "exakit" {
                Update-ExakitSelf -Advertised $available -Installed $current
            }
            "runtime" { Invoke-ExakitRuntimeComponentUpdate -Component "runtime" -Advertised $available }
            "personal" { Invoke-ExakitRuntimeComponentUpdate -Component "personal" -Advertised $available }
            "skills" { Update-ExakitSkills -Advertised $available -Installed $current }
            "uv" {
                if ($available) { Update-ExakitUv | Out-Null }
            }
            "exapump" {
                if ($available) {
                    $script:ExapumpVersion = $available
                    Install-Exapump
                    New-ExapumpProfile
                    Set-ExakitManifestValue "desired.exapump" $script:ExapumpVersion
                    # $current above came from Get-ExakitComponentCurrent, i.e. the
                    # version the binary on disk reports - never the manifest record.
                    # Install-Exapump writes that record from the version this run
                    # asked for, so it can name a version that is not what ended up
                    # on disk. Confirm from the binary; exapump_update in
                    # setup/lib/exapump.sh keeps the same order.
                    Confirm-ExapumpInstalledVersion | Out-Null
                }
            }
            "mcp" {
                if ($available) {
                    if ((Get-McpSidecarImageVersion) -ne $available) {
                        # The image is the version: writing the one this kit copy
                        # pins and calling that $available was an update that never
                        # happened. Twin of the same guard in mcp_update.
                        Fail "This kit pins no launcher image of MCP server $available (it pins $(Get-McpSidecarImageVersion)), so the MCP server beside your database stays as it is. A kit update brings newer images: exakit update"
                    }
                    # A kit from before had its clients start their own server:
                    # once the one beside the database serves, they move to it.
                    # The move is marked pending BEFORE the sidecar is set up: a
                    # failure records backend=sidecar, and without the mark the
                    # next update read "current" and left the clients on the old
                    # server for good. The mark goes once they say the URL. Twin
                    # of the clients_move mark in mcp_update.
                    if ((Get-ExakitManifestValue "components.mcp_server.backend") -ne "sidecar") {
                        Set-ExakitManifestValue "components.mcp_server.clients_move" "pending"
                    }
                    if (-not (Set-McpSidecar)) {
                        Fail "The MCP server beside your database could not take the update. Finish it with: exakit mcp-doctor"
                    }
                    if ((Get-ExakitManifestValue "components.mcp_server.clients_move") -eq "pending") {
                        if (Update-McpClients) { Remove-ExakitManifestValue "components.mcp_server.clients_move" }
                    }
                    Set-ExakitManifestValue "desired.mcp" $available
                    # The receipt a 0.2.3 install's move never wrote (audit LCY-04).
                    # Twin of the same line in mcp_update.
                    Set-ExakitComponentOwnership "mcp" "kit"
                    Ok "MCP server updated; database data was not changed"
                }
            }
            "pyexasol" {
                if ($available) { Update-Pyexasol | Out-Null }
            }
            "kit2" { Write-ExakitKit2NotAvailable }
            default {
                # Marketplace add-ons dispatch to their module's update function.
                $addon = Get-ExakitMarketplaceAddon $component
                if ($addon -and $available) {
                    if (Get-Command $addon.UpdateFn -ErrorAction SilentlyContinue) { & $addon.UpdateFn | Out-Null }
                    else { Fail "The $component module is not available in this version." }
                }
            }
        }
        } catch {
            if (-not $script:ExakitUpdateJson) { throw }
            $componentFailed = $true
            # The reason the updater gave, and the remedy THAT reason calls for
            # (Get-ExakitUpdateFailureRemedy). The row used to carry no error at
            # all, where the shell twin's row carries the die() reason.
            $componentError = "" + $_.Exception.Message
            if (-not $componentError) { $componentError = "the update did not finish (see exakit logs)" }
            $componentFix = Get-ExakitUpdateFailureRemedy -Component $component -Reason $componentError
            Add-ExakitUpdateNote -Component $actual -Outcome "failed" -From $current -To $available `
                -Remedy $componentFix.Remedy -ErrorText $componentError -Hint $componentFix.Hint
        }
        # An update of the database that did not happen (said, and what it had
        # changed put back) waits for the next update, with its reason: it is
        # never called updated.
        $putBack = (-not $componentFailed -and @("runtime", "personal") -contains $component -and $script:PersonalUpdateResult -eq "undone")
        if ($putBack -and $script:PersonalUpdateInUse) {
            # WINDOWS ONLY: another program runs the launcher, and Windows does
            # not replace a program file while it runs. The update itself is
            # sound: the row waits for the next `exakit update`, once that
            # program is closed, as the update said.
            $deferred += 1
            Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy "exakit update" `
                -ErrorText $script:PersonalUpdateWhy -Hint "Run exakit update again once that is solved."
        } elseif (-not $componentFailed -and @("runtime", "personal") -contains $component -and $script:PersonalUpdateResult -eq "kept") {
            # Held back by a deliberate no (Update-Personal said it).
            $deferred += 1
            Add-ExakitUpdateNote -Component $actual -Outcome "deferred" -From $current -To $available -Remedy "exakit update --yes"
        } elseif ($putBack) {
            # ANY OTHER PUT-BACK OF AN EXPLICIT TARGET FAILED, for the same
            # event the same row and exit code as on macOS and Linux: the
            # updater said why and what it put back, the row is failed with
            # that reason, and the run ends with exit 1. A routine `exakit
            # update` defers it instead (the heavy arm above), on both. Twin of
            # the "did not update" arm in _exakit_update_run.
            $putBackFailed += 1
            if (-not $script:ExakitUpdateJson) { Warn2 "$actual did not update. Details: exakit logs" }
            $putBackError = "" + $script:PersonalUpdateWhy
            if (-not $putBackError) { $putBackError = "the update did not finish (see exakit logs)" }
            $putBackFix = Get-ExakitUpdateFailureRemedy -Component $component -Reason $putBackError
            Add-ExakitUpdateNote -Component $actual -Outcome "failed" -From $current -To $available `
                -Remedy $putBackFix.Remedy -ErrorText $putBackError -Hint $putBackFix.Hint
        } elseif (-not $componentFailed -and $component -eq "skills" -and $script:ExakitSkillsKept) {
            # The installed skills were kept over an older download
            # (Update-ExakitSkills): not a failure, and not an update either.
            # Twin of the return-3 arm in _exakit_update_run.
            $script:ExakitSkillsKept = $false
            Add-ExakitUpdateNote -Component $actual -Outcome "current" -From $current -To $available
        } elseif (-not $componentFailed -and $atVersion) {
            $refreshedList += $actual
            Add-ExakitUpdateNote -Component $actual -Outcome "current" -From $current -To $available
        } elseif (-not $componentFailed) {
            $doneList += $actual
            Add-ExakitUpdateNote -Component $actual -Outcome "updated" -From $current -To $available
        }
        $acted += 1
        # CHECK 1: did this run just download a newer kit? Then the NEW
        # exakit.ps1 finishes the run - the remaining components and its own
        # task list. This process is still executing the old library, which
        # knows neither. Never from a handed-over run, so the two cannot loop.
        # Twin of the same check in _exakit_update_run.
        if ($component -eq "exakit" -and -not $componentFailed -and $env:EXAKIT_UPDATE_HANDOVER -ne "1" -and
            (Get-Command Invoke-ExakitUpdateHandover -ErrorAction SilentlyContinue)) {
            $kitNow = Get-ExakitManifestValue "kit.version"
            if ($kitNow -and $kitNow -ne $current) {
                $handoverCode = Invoke-ExakitUpdateHandover -Target (Get-ExakitHandoverTarget -Target $Target -Targets $targets -Kit $component) -AssumeYes $AssumeYes
                if ($null -ne $handoverCode) {
                    if ($handoverCode -ne 0) {
                        if ($script:ExakitUpdateJson) { throw "the updated kit's update run did not finish (exit $handoverCode)" }
                        exit $handoverCode
                    }
                    return
                }
                Warn2 "The updated exakit command was not found - the rest of this update waits for the next 'exakit update'"
            }
        }
        # No handover (the new command is missing, or the swap is staged for
        # the moment this process exits): nothing after the kit runs on the old
        # code (see the $script:ExakitKitSwapped skip at the top of this loop).
        # Said once, and only when something is left.
        if ($component -eq "exakit" -and $script:ExakitKitSwapped -and $targets[-1] -ne $component) {
            Info "The starter kit itself was updated; run 'exakit update' again so the rest is updated by the new kit."
        }
    }
    # The MCP server's definition as this kit copy writes it: a whole-kit
    # update only, never on the old code after a swap. Twin of the
    # mcp_sidecar_refresh call in _exakit_update_run.
    $refreshIds = @("$Target" -split ' ' | Where-Object { $_ })
    if (-not $script:ExakitKitSwapped -and ($refreshIds -contains "all" -or $refreshIds -contains "exakit") -and
            (Get-Command Update-McpSidecarDefinition -ErrorAction SilentlyContinue)) {
        $refreshed = $false
        try { $refreshed = Update-McpSidecarDefinition } catch { Write-ExakitLog "WARN" "MCP sidecar refresh: $_" }
        if (-not $refreshed) { Warn2 "The MCP server could not take this kit's settings - run: exakit mcp-setup" }
    }
    # The Startup entries as this kit copy writes them, on the same terms: an
    # entry an earlier kit wrote with another command is rewritten in place.
    # Twin of the exakit_autostart_refresh call in _exakit_update_run.
    if (-not $script:ExakitKitSwapped -and ($refreshIds -contains "all" -or $refreshIds -contains "exakit") -and
            (Get-Command Update-ExakitAutostartEntries -ErrorAction SilentlyContinue)) {
        try { Update-ExakitAutostartEntries } catch { Write-ExakitLog "WARN" "Startup entry refresh: $_" }
    }
    # The Claude Code allowlist as this kit copy writes it, once, for a kit
    # whose skills an earlier kit placed without the rule record (0.2.5): its
    # update reads the skills as current and skips the skills install, the
    # only other caller, so the wide mcp-doctor:* rule would stay for good.
    # The apply keeps the user's own rules and writes the record, so this runs
    # once. Twin of the exakit_report_readonly_allowlist call in _exakit_update_run.
    if (-not $script:ExakitKitSwapped -and ($refreshIds -contains "all" -or $refreshIds -contains "exakit") -and
            $script:ManifestPath -and (Test-Path -LiteralPath $script:ManifestPath)) {
        $rulesSkills = (Read-ExakitManifest).components.skills
        if ($rulesSkills -and @($rulesSkills.installed).Count -gt 0 -and -not $rulesSkills.PSObject.Properties["claude_rules"]) {
            try { Write-ExakitReadonlyAllowlistReport } catch { Write-ExakitLog "WARN" "Claude Code allowlist refresh: $_" }
        }
    }
    # CHECK 2: does this kit ask for setup this machine has not completed?
    # Only the installer holds that setup, so a pending task reruns it once.
    # Not after a kit swap that was not handed over (in place with no new
    # command, or staged for the moment this process exits): this process
    # holds the OLD task list and would rerun the OLD installer from a kit
    # directory the after-exit finisher is about to rename. The next
    # `exakit update`, which the new kit runs, makes this check itself.
    # Twin of the same check in _exakit_update_run.
    $script:ExakitCoreUpdateActed = $false
    $coreOk = $true
    if (-not $script:ExakitKitSwapped -and (Get-Command Invoke-ExakitCoreUpdateCheck -ErrorAction SilentlyContinue)) {
        $coreOk = @(Invoke-ExakitCoreUpdateCheck -Target $Target)[-1]
    }
    # CHECK 3: the SQL preprocessor framework's verify pass, on every whole-kit
    # update (see Invoke-ExakitCorePreprocessorVerify); the rerun above ran it.
    # Twin of the same check in _exakit_update_run.
    $preprocOk = $true
    if (-not $script:ExakitKitSwapped -and -not $script:ExakitCoreUpdateActed -and
            (Get-Command Invoke-ExakitCorePreprocessorVerify -ErrorAction SilentlyContinue)) {
        $preprocOk = @(Invoke-ExakitCorePreprocessorVerify -Target $Target)[-1]
    }
    # "Everything is already current" only for a check that reached the
    # manifest: after a failed one this run compared against the versions the
    # kit already had, and the warning above says so.
    if ($acted -eq 0 -and $deferred -eq 0 -and -not $script:ExakitCoreUpdateActed -and -not $checkError) {
        Ok "Everything is already current."
    }
    if ($deferred -gt 0) {
        Info "See everything, including the deferred runtime change: exakit version"
    }
    # EVERY RUN ENDS WITH A LINE THAT SAYS HOW IT ENDED: a run that updated
    # something used to stop after the last updater's own output. A Fail ends
    # the run with its own card; the --json object is that line for an agent.
    # Twin of the closing line in _exakit_update_run.
    if (-not $script:ExakitUpdateJson) {
        $doneText = ($doneList -join ", ")
        if ($coreOk -ne $true -or $putBackFailed -gt 0) {
            $suffix = ""
            if ($doneText) { $suffix = " (updated: $doneText)" }
            Warn2 "Update finished with problems$suffix. Retry with: exakit update"
        } elseif ($missingList.Count -gt 0) {
            # Only add-ons that are not installed went wrong: running the
            # update again cannot help, installing them does.
            $suffix = ""
            if ($doneText) { $suffix = " (updated: $doneText)" }
            Warn2 "Update finished with problems$suffix. Install what is missing with: exakit marketplace $($missingList -join ' ')"
        } elseif ($doneText) {
            $refreshedText = ""
            if ($refreshedList.Count -gt 0) { $refreshedText = "; refreshed at the same version: " + ($refreshedList -join ", ") }
            Ok "Update finished - updated: $doneText$refreshedText"
        } elseif ($refreshedList.Count -gt 0) {
            Ok "Update finished - refreshed at the same version: $($refreshedList -join ', ')"
        }
    }
    # The warning above already named what is left and the retry; the exit
    # code is what a script reads. Under --json the failed row does both.
    if ($coreOk -ne $true -and -not $script:ExakitUpdateJson) { exit 1 }
    if ($putBackFailed -gt 0 -and -not $script:ExakitUpdateJson) { exit 1 }
    if ($missingList.Count -gt 0 -and -not $script:ExakitUpdateJson) { exit 1 }
    if ($preprocOk -ne $true -and -not $script:ExakitUpdateJson) { exit 1 }
    if ($checkError -and -not $script:ExakitUpdateJson) { exit 1 }
}

# Kit 2 is delivered by the bash upgrade scripts (upgrade/upgrade-kit2.sh), which
# apply SQL through exapump and stage the semantic assets. That pipeline has no
# Windows counterpart yet, so the commands exist here only to answer clearly
# rather than to fail with "unknown command" - the same treatment the Windows path
# gave kit self-update until it was implemented.
function Write-ExakitKit2NotAvailable {
    param([string]$Command = "")
    # The command is echoed back only when the reader named one that does not
    # exist here. The update path reaches this with nothing to echo: bare
    # `exakit update` IS available on Windows, and naming it in this sentence
    # would say the opposite.
    if ($Command) { Warn2 "Kit 2 is not available on the Windows path yet ($Command)." }
    else { Warn2 "Kit 2 is not available on the Windows path yet." }
    Info "The Kit 2 add-on ships with the macOS, Linux and WSL paths; it is planned for Windows."
}

# Defaults to the version actually installed rather than the newest section in the
# file: a user asking what is new wants their own release notes, not a preview of a
# release they do not have.
function Invoke-CmdWhatsNew {
    param([string]$Version = "")
    if (-not $Version) { $Version = Get-ExakitKitBundledVersion }
    if (-not $Version) { $Version = Get-ExakitManifestValue "kit.version" }
    if (-not $Version) {
        Fail "Could not tell which kit version this is. Name one: exakit whats-new 0.2.0"
    }
    if (-not (Write-ExakitWhatsNew -Version $Version -Heading "What's new in $Version")) {
        $root = Get-ExakitRepoRoot
        $file = Get-ExakitWhatsNewFile -KitRoot $root
        if ($file) {
            Info "No notes for $Version. Versions covered:"
            foreach ($v in (Get-ExakitWhatsNewVersions -KitRoot $root)) { Write-Host ("      " + $v) }
        } else {
            Info "This kit copy does not carry setup/whats-new.json."
        }
    }
}

# ---------------------------------------------------------------------------
# Logs (twin of the exakit_log_targets / exakit_logs_* set in common.sh)
# ---------------------------------------------------------------------------
# One command reaches every log the kit can show. Add-ons opt in with a LogFn
# in their registry entry, so a new one is viewable with no wiring here.
function Get-ExakitLogTargets {
    $targets = @()
    # The newest run that WROTE something: every exakit command opens a log,
    # this `exakit logs` too, so the newest file was nearly always the empty
    # one just created (L-02). Only when every file is empty is the newest one
    # shown. Twin of exakit_log_targets.
    $setupLogs = @(Get-ChildItem -Path $script:LogDir -Filter "install-*.log" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)
    $setup = $setupLogs | Where-Object { $_.Length -gt 0 } | Select-Object -First 1
    if (-not $setup) { $setup = $setupLogs | Select-Object -First 1 }
    if ($setup) {
        $targets += [pscustomobject]@{ Id = "setup"; Label = "Installer and setup runs"; Kind = "file"; Source = $setup.FullName }
    }
    # `exakit connect` and `exakit source`: the engine's day log, every SQL
    # statement it sent and every event, secrets redacted (engine/vslog.py).
    $vsLog = Get-ChildItem -Path $script:LogDir -Filter "virtual-schemas-*.log" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($vsLog) {
        $targets += [pscustomobject]@{ Id = "virtual-schemas"; Label = "connect and source runs"; Kind = "file"; Source = $vsLog.FullName }
    }
    foreach ($addonId in (Get-ExakitMarketplaceInstalledAddons)) {
        $addon = Get-ExakitMarketplaceAddon $addonId
        if (-not ($addon -and $addon.PSObject.Properties["LogFn"] -and
                  (Get-Command $addon.LogFn -ErrorAction SilentlyContinue))) { continue }
        # A LogFn returns a path (the target is the add-on's id), or for an
        # add-on with more than one log, one "target|what|path" string each -
        # the target being the id or "<id>-<name>". Twin of exakit_log_targets.
        foreach ($path in @(& $addon.LogFn)) {
            if (-not $path) { continue }
            $parts = @("$path" -split '\|', 3)
            if ($parts.Count -eq 3) {
                if ($parts[0] -ne $addonId -and -not $parts[0].StartsWith("$addonId-")) { continue }
                $targets += [pscustomobject]@{ Id = $parts[0]; Label = $parts[1]; Kind = "file"; Source = $parts[2] }
            } else {
                $targets += [pscustomobject]@{ Id = $addonId; Label = "$addonId service"; Kind = "file"; Source = "$path" }
            }
        }
    }
    return $targets
}

# Show-ExakitLogsOverviewJson - the same listing, machine-readable, so an agent
# can pick a target and its path without parsing a column-aligned table. Always
# an object, including when there are no logs at all, so a parser never gets
# empty stdout (the rule every other -Json surface follows).
# twin: exakit_logs_overview_json in setup/lib/common.sh.
function Show-ExakitLogsOverviewJson {
    $targets = Get-ExakitLogTargets
    $rows = @()
    foreach ($target in $targets) {
        $size = "-"; $updated = "-"
        if ($target.Kind -eq "cmd") {
            $size = "live"; $updated = "kept by the engine"
        } elseif (Test-Path $target.Source) {
            $item = Get-Item $target.Source
            $size = if ($item.Length -ge 1MB) { "$([int]($item.Length / 1MB))M" }
                    elseif ($item.Length -ge 1KB) { "$([int]($item.Length / 1KB))K" }
                    else { "$($item.Length)B" }
            $updated = $item.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
        }
        $rows += [pscustomobject]@{
            target  = $target.Id
            what    = $target.Label
            kind    = $target.Kind
            # A command-backed target has no file; null is the honest answer and
            # is what tells a caller to use `exakit logs <target>` instead.
            path    = if ($target.Kind -eq "cmd") { $null } else { $target.Source }
            command = if ($target.Kind -eq "cmd") { $target.Source } else { $null }
            size    = $size
            updated = $updated
        }
    }
    [pscustomobject]@{ count = $rows.Count; targets = @($rows) } | ConvertTo-Json -Depth 6
}

function Show-ExakitLogsOverview {
    $targets = Get-ExakitLogTargets
    if ($targets.Count -eq 0) {
        Info "No logs yet. They appear here after an install or once a service has run."
        return
    }
    Write-Host ""
    Write-Host "  Component logs"
    Write-Host "  --------------"
    # The Target column is as wide as its longest name (at least 22), so a
    # name such as autostart-exasol-scheduler never pushes its row out of line.
    # Twin of exakit_logs_overview.
    $w = 22
    foreach ($target in $targets) { if (("" + $target.Id).Length -gt $w) { $w = ("" + $target.Id).Length } }
    $row = "{0,-" + $w + "} {1,-26} {2,-8} {3}"
    Write-Host ($row -f "Target", "What", "Size", "Updated")
    foreach ($target in $targets) {
        if ($target.Kind -eq "cmd") {
            Write-Host ($row -f $target.Id, $target.Label, "live", "kept by the engine")
            continue
        }
        $size = "-"; $updated = "-"
        if (Test-Path $target.Source) {
            $item = Get-Item $target.Source
            $size = if ($item.Length -ge 1MB) { "$([int]($item.Length / 1MB))M" }
                    elseif ($item.Length -ge 1KB) { "$([int]($item.Length / 1KB))K" }
                    else { "$($item.Length)B" }
            $updated = $item.LastWriteTime.ToString("yyyy-MM-dd HH:mm")
        }
        Write-Host ($row -f $target.Id, $target.Label, $size, $updated)
    }
    Write-Host ""
    Info "View one:  exakit logs <target>        (add -f to follow it live)"
    Info "Its path:  exakit logs <target> --path"
}

function Show-ExakitLog {
    param([Parameter(Mandatory)][string]$Target, [switch]$Follow, [int]$Lines = 200, [switch]$PathOnly)
    $entry = Get-ExakitLogTargets | Where-Object { $_.Id -eq $Target } | Select-Object -First 1
    if (-not $entry) {
        $known = ((Get-ExakitLogTargets | ForEach-Object { $_.Id }) -join " ")
        Fail ("No log called '$Target'." + $(if ($known) { " Available: $known" } else { "" }))
    }
    if ($entry.Kind -eq "cmd") {
        if ($PathOnly) { Write-Host "$($entry.Source) logs $($entry.Container)"; return }
        $engineArgs = @("logs", "--tail", $Lines, $entry.Container)
        if ($Follow) { $engineArgs += "-f" }
        & $entry.Source @engineArgs
        return
    }
    if ($PathOnly) { Write-Host $entry.Source; return }
    if (-not (Test-Path $entry.Source)) {
        Fail "The $Target log has not been written yet ($($entry.Source))."
    }
    # COLOUR CODES ONLY WHERE THE KIT DRAWS COLOUR. An engine writes its log
    # lines with ANSI colour (exasol-scheduler's do), so a piped
    # `exakit logs exasol-scheduler` printed raw escapes. Off a colour console
    # (redirected, NO_COLOR, no VT: $script:UiFancy) the SGR codes are dropped
    # from what is printed; the file keeps them. Twin of exakit_logs_show.
    $plain = -not $script:UiFancy
    $sgr = ([string][char]27) + '\[[0-9;]*m'   # ESC [ digits and semicolons m
    if ($Follow) {
        Info "Following $($entry.Source) - Ctrl-C to stop"
        if ($plain) { Get-Content -Path $entry.Source -Tail $Lines -Wait | ForEach-Object { $_ -replace $sgr, '' } }
        else { Get-Content -Path $entry.Source -Tail $Lines -Wait }
    } elseif ($plain) {
        Get-Content -Path $entry.Source -Tail $Lines | ForEach-Object { $_ -replace $sgr, '' }
    } else {
        Get-Content -Path $entry.Source -Tail $Lines
    }
}

# exakit logs [target] [-f] [--lines N] [--path] - every log the kit can show,
# in one place. No target lists what is available; a target tails it.
function Invoke-CmdLogs {
    param([string[]]$LogArgs = @())
    $target = ""
    $follow = $false
    $pathOnly = $false
    $json = $false
    $lines = 200
    for ($i = 0; $i -lt $LogArgs.Count; $i++) {
        switch ($LogArgs[$i]) {
            { $_ -in @("-f", "--follow", "-Follow") } { $follow = $true }
            { $_ -in @("--path", "-Path") }           { $pathOnly = $true }
            { $_ -in @("--json", "-j", "-Json") }     { $json = $true }
            { $_ -in @("--lines", "-n", "-Lines") }   { $i++; $lines = [int]$LogArgs[$i] }
            default {
                if ($LogArgs[$i].StartsWith("-")) {
                    Stop-ExakitBadOption "Unknown option '$($LogArgs[$i])' for logs (supported: -f/--follow, --lines N, --path, --json)."
                }
                if ($target) { Fail "Only one log target at a time (got '$target' and '$($LogArgs[$i])')." }
                $target = $LogArgs[$i]
            }
        }
    }
    if (-not $target) {
        if ($json) { Show-ExakitLogsOverviewJson; return }
        Show-ExakitLogsOverview; return
    }
    if ($json) {
        Fail "--json lists the log targets; it does not apply to one target's contents. Use: exakit logs --json, then exakit logs $target --path"
    }
    Show-ExakitLog -Target $target -Follow:$follow -Lines $lines -PathOnly:$pathOnly
}

# Invoke-CmdDataLoad [-Arguments <--force|-Force> <file-or-folder|dataset>] -
# the arguments in either order. -Argument (one word) is kept for the callers
# that pass a single one.
function Invoke-CmdDataLoad {
    param([string]$Argument = "", [string[]]$Arguments = @())
    Assert-ExakitInstalled
    # data-load takes -Force, a PATH, or a dataset id - -Force together with a
    # dataset id, in either order. A path names what to load without walking the
    # menu to type it in - and a folder path is the bulk load: every CSV/Parquet
    # file in it, one table each. Twin of cmd_data_load in exakit.
    $ForceFlag = ""
    $loadPath = ""
    $target = ""
    $all = @()
    if ($Argument) { $all += $Argument }
    foreach ($a in @($Arguments)) { if ($a) { $all += ("" + $a) } }
    foreach ($a in $all) {
        if ($a -eq "-Force" -or $a -eq "--force") {
            $ForceFlag = $a
        } elseif ($a.StartsWith("-")) {
            Stop-ExakitBadOption "Unknown option '$a' for data-load (pass -Force, a file or folder path, or a dataset id)."
        } elseif ($target) {
            Stop-ExakitBadOption "data-load takes one file, folder or dataset at a time (got '$target' and '$a'); several datasets: `$env:EXAKIT_DATASETS = 'tpch,energy'; exakit data-load"
        } else {
            $target = $a
        }
    }
    if ($target) {
        # Case-sensitive, like the shell side's grep -qx: "TPCH" is not "tpch".
        if (-not (Test-Path $target) -and (@(Get-ExakitBundledDatasets | ForEach-Object { $_.Id }) -ccontains $target)) {
            # A bundled dataset's id (exakit data-load retail_sales) is the same
            # answer as EXAKIT_DATASETS=retail_sales - a file or folder of that
            # name wins. Named on the command line it is THE answer: it replaces
            # an EXAKIT_DATASETS and an EXAKIT_DATA_FILE left in the environment,
            # which would otherwise load something else instead. Twin of
            # cmd_data_load.
            $env:EXAKIT_DATASETS = $target
            Remove-Item Env:EXAKIT_DATA_FILE -ErrorAction SilentlyContinue
        } else {
            # -Force drops and rebuilds BUNDLED datasets. A file or folder has its
            # own answer for a table that already holds rows, and it is not this.
            if ($ForceFlag) {
                Stop-ExakitBadOption "-Force drops and rebuilds a bundled dataset, not a file or folder. For a table that already holds rows: `$env:EXAKIT_ON_EXISTING = 'replace'; exakit data-load $target"
            }
            $loadPath = Get-ExakitNormalizedPath $target
            if (-not (Test-Path $loadPath)) { Fail "No such file, folder or dataset: $target (datasets: $((@(Get-ExakitBundledDatasets | ForEach-Object { $_.Id })) -join ' '))" }
            # Naming a path IS choosing the local-file row, which is exactly what
            # EXAKIT_DATA_FILE already means - so one contract covers the
            # argument and the variable, and the menu never draws for either.
            $env:EXAKIT_DATA_FILE = $loadPath
        }
    }
    Initialize-ExakitLogging
    # Loading data needs a database that answers - a stopped one used to make
    # the dataset checks silently trust the manifest and the load itself fail.
    #
    # THE MENU DOES NOT WAIT FOR THE LAUNCHER. The full check asks the launcher
    # for its state, seconds before the table could draw, to confirm a database
    # that was answering all along. With a console and nothing named, the quick
    # proof (the port, then the TLS handshake) is enough to draw the table; the
    # full check - and its self-heal - runs once something is picked
    # (Show-ExakitDataLoadMenu), or here when the quick proof fails. Twin of the
    # same block in setup/exakit.
    $script:ExakitRuntimeCheckDeferred = $false
    if (-not $ForceFlag -and -not $env:EXAKIT_DATASETS -and -not $env:EXAKIT_DATA_FILE -and
        (Test-ExakitInteractive) -and (Get-Command Test-ExakitRuntimeAnswersQuick -ErrorAction SilentlyContinue) -and
        (Test-ExakitRuntimeAnswersQuick)) {
        $script:ExakitRuntimeCheckDeferred = $true
    } else {
        if (-not (Test-ExakitKitDatabaseGuard)) { exit 3 }
        Confirm-ExakitRuntimeRunning -Deploy
    }
    if ($ForceFlag) {
        $kitRoot = Get-ExakitRepoRoot
        if (-not $kitRoot) { Fail "Could not find the kit's sql/ and data/ files to load." }
        # EXAKIT_DATASETS names WHICH datasets; -Force says "reload them even
        # though they are already there". They compose. -Force used to ignore the
        # variable outright and reload the bundled sample alone, so an unattended
        # reload silently restored one of three datasets and reported success.
        if ($env:EXAKIT_DATASETS) {
            $known = @(Get-ExakitBundledDatasets | ForEach-Object { $_.Id })
            $any = $false
            $external = $false
            foreach ($id in ($env:EXAKIT_DATASETS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
                if ($known -ccontains $id) {
                    $any = $true
                    Info "Reloading dataset '$id' (EXAKIT_DATASETS, -Force)"
                    Invoke-ExakitDatasetLoad -KitRoot $kitRoot -Id $id -Force
                } elseif ($id -ceq "external") {
                    # The menu's external-source row: nothing to reload, and
                    # never the wizard. As plain data-load: the hint, exit 0.
                    $any = $true
                    $external = $true
                } else {
                    Warn2 "Unknown dataset id '$id' in EXAKIT_DATASETS (available: $($known -join ', '))."
                }
            }
            if (-not $any) {
                Fail "EXAKIT_DATASETS='$($env:EXAKIT_DATASETS)' matched no bundled dataset - nothing was reloaded."
            }
            if ($external) { Write-ExakitDataExternalHint }
            return
        }
        Info "Reloading the bundled sample dataset (log: $script:LogFile)"
        Invoke-ExakitSampleDataLoad -KitRoot $kitRoot -Force
    } elseif ($env:EXAKIT_DATASETS -and -not $env:EXAKIT_DATA_FILE) {
        # Named datasets, unattended: load the ones not yet loaded, say so for
        # the rest, exit 0. This used to fall through to the interactive menu,
        # whose non-interactive default row is the local file. Twin of the same
        # branch in cmd_data_load.
        $kitRoot = Get-ExakitRepoRoot
        if (-not $kitRoot) { Fail "Could not find the kit's sql/ and data/ files to load." }
        $known = @(Get-ExakitBundledDatasets | ForEach-Object { $_.Id })
        $pendingIds = @(Get-ExakitPendingDatasets | ForEach-Object { $_.Id })
        $any = $false
        $failed = $false
        $external = $false
        foreach ($id in ($env:EXAKIT_DATASETS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            if ($known -ccontains $id) {
                $any = $true
                if ($pendingIds -ccontains $id) {
                    Info "Loading dataset '$id' (EXAKIT_DATASETS)."
                    try { Invoke-ExakitDatasetLoad -KitRoot $kitRoot -Id $id } catch { $failed = $true; Warn2 "Dataset '$id' did not load: $_" }
                } else {
                    Ok "Dataset '$id' is already loaded - nothing to do (replace it with: exakit data-load --force $id, which drops and rebuilds its tables)"
                }
            } elseif ($id -ceq "external") {
                # The menu's external-source row, named. An answer, never the
                # wizard: that asks its own questions. Twin of cmd_data_load.
                $any = $true
                $external = $true
            } else {
                Warn2 "Unknown dataset id '$id' in EXAKIT_DATASETS (available: $($known -join ', '))."
            }
        }
        if (-not $any) { Fail "EXAKIT_DATASETS='$($env:EXAKIT_DATASETS)' matched no bundled dataset - nothing was loaded." }
        if ($external) { Write-ExakitDataExternalHint }
        if ($failed) { exit 1 }
    } else {
        # A file named (the argument or EXAKIT_DATA_FILE) is the whole answer:
        # loading datasets too would make every `exakit data-load <path>` also
        # load an EXAKIT_DATASETS left in the shell or exakit.env. Said, not
        # silent. Twin of cmd_data_load.
        if ($env:EXAKIT_DATASETS -and $env:EXAKIT_DATA_FILE) {
            Warn2 "EXAKIT_DATASETS is ignored when a file is named; load them with a separate exakit data-load"
        }
        Show-ExakitDataLoadMenu
    }
}

function Invoke-CmdMcpSetup {
    Assert-ExakitInstalled
    Initialize-ExakitLogging
    # Before the clients are written, so they carry the TLS pin (SEC-14) on an
    # install that predates it; the AI clients are this command's own output.
    Confirm-ExakitTlsPinned -ProfileOnly
    if (-not (Invoke-McpSetup)) { Fail "Could not complete AI client setup." }
}

function Invoke-CmdMcpOperation {
    param([Parameter(Mandatory)][string]$Operation, [string[]]$OpArgs = @())
    Assert-ExakitInstalled
    Initialize-ExakitLogging
    if (-not (Invoke-McpOperation -Operation $Operation -InputArgs $OpArgs)) {
        # In --json mode the report IS the answer: the Fail card would land on
        # stdout after the object (the host writes Write-Host there when
        # redirected) and break every parser with "extra data". Exit 1 quietly;
        # the report's status and remedy already say what is wrong.
        if ($env:EXAKIT_MCP_RESULT_JSON -eq "1") { exit 1 }
        Fail "Could not complete MCP $Operation"
    }
}

function Invoke-CmdCatalog {
    param([string]$Search = "", [switch]$Json)
    # Rendered from the same help documents every other screen uses
    # (setup/help/*.json - see help.ps1). -Json keeps its original shape: one
    # object whose "commands" array carries tool/command/options/description.
    if ($Json) {
        Show-ExakitHelpJson -Which $Search -CatalogSearch
        return
    }
    Show-ExakitHelpCatalog -Search $Search | Out-Null
}

function Invoke-CmdSkillsInstall {
    Initialize-ExakitLogging
    if (-not (Install-ExakitSkills)) { Fail "Could not install the kit's AI skills" }
}

function Invoke-CmdSkills {
    param([switch]$Json)
    if ($Json) { [void](Show-ExakitSkills -Json) } else { [void](Show-ExakitSkills) }
}

# Invoke-CmdInfoJson - the install record plus the state keys, on stdout. Mirrors cmd_info_json.
#
# manifest.json is what every other command reads: which runtime, which versions,
# which paths, what the last data load did. `exakit info --json` hands that to a
# script or a support thread without anyone having to know where the file lives.
#
# Printed as read rather than through ConvertFrom-Json/ConvertTo-Json: this is a
# copy of the file, and a round trip could only make it disagree with the file
# (PowerShell 5.1's converter also flattens deep nesting and reorders nothing
# predictably). Read as UTF-8 explicitly - 5.1 would otherwise decode the bytes
# as the system ANSI codepage and corrupt any non-ASCII path in there.
#
# Nothing else may reach stdout on this path - no banner, no update notice, no
# hint - or the output stops being JSON. The caller sets $script:JsonOutput so the
# notice gate at the bottom of the dispatcher skips it, and Fail writes to stderr.
#
# Secrets are not a concern here: the manifest stores password *file paths*
# (runtime.password_file, components.mcp_server.connection.password_file), never a
# password. Keep it that way.
function Invoke-CmdInfoJson {
    if (-not (Test-Path $script:ManifestPath)) {
        Write-ExakitNotInstalledAnswer -Json
    }
    $raw = Get-Content -Raw -Encoding UTF8 -Path $script:ManifestPath
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Write-ExakitNotInstalledAnswer -Json
    }
    # THE SAME TRI-STATE AS `status`, in the exit code AND in the document.
    # AGENTS.md promises `installed`, `status` and `remedy` in every --json
    # answer; this one printed the raw manifest, so a parser branching on
    # .status the way it was told hit a KeyError on exactly the state worth
    # branching on. Twin of cmd_info_json.
    $running = ((Get-ExakitRuntimeStatus) -eq "running")
    # The kit's own database gone, another deployment in its place: not the
    # kit's database, whether that one runs or not (Get-ExakitPersonalDbState).
    $kitDbState = ""
    if ((Get-RuntimeType) -eq "personal") {
        try { $kitDbState = "" + (Get-ExakitPersonalDbState) } catch { $kitDbState = "" }
    }
    if ($kitDbState) { $running = $false }
    try {
        $doc = $raw | ConvertFrom-Json
        # A one-element list was written by PowerShell 5.1 as a bare string
        # ("steps_completed": "launcher"); hand parsers the array they were promised.
        if ($doc.PSObject.Properties["steps_completed"]) { $doc.steps_completed = @($doc.steps_completed | Where-Object { $null -ne $_ }) }
        $doc | Add-Member -NotePropertyName "installed" -NotePropertyValue $true -Force
        # "stopped" - one word per state across all five queries; see the note
        # in the shell twin's cmd_mcp_doctor.
        $statusText = "stopped"
        $remedyText = "exakit start"
        $remedyHint = $null
        $notDeployed = $false
        # runtime.ownership is the COMPUTED owner (AGT-05): the raw receipt
        # said "kit" for a folder that now holds the user's deployment. The
        # receipt as written stays under runtime.ownership_recorded. Twin of
        # the same step in cmd_info_json.
        if ((Get-RuntimeType) -eq "personal" -and $doc.PSObject.Properties["runtime"] -and $doc.runtime) {
            $computedOwner = ""
            try { $computedOwner = "" + (Get-ExakitComponentOwnership "database") } catch { $computedOwner = "" }
            if ($computedOwner) {
                $recordedOwner = $null
                if ($doc.runtime.PSObject.Properties["ownership"]) { $recordedOwner = $doc.runtime.ownership }
                $doc.runtime | Add-Member -NotePropertyName "ownership_recorded" -NotePropertyValue $recordedOwner -Force
                $doc.runtime | Add-Member -NotePropertyName "ownership" -NotePropertyValue $computedOwner -Force
            }
        }
        if ($kitDbState) {
            $kitDbParts = @(($kitDbState + "||").Split("|"))
            $statusText = "no database"
            $notDeployed = $true
            $remedyText = (Get-ExakitInstallCommand)
            $remedyHint = "the kit's own database was not found at $($kitDbParts[1]), and the deployment at $($kitDbParts[2]) is not the kit's, so no kit command acts on it. The installer asks which database to use"
            if ($doc.PSObject.Properties["runtime"] -and $doc.runtime) {
                $doc.runtime | Add-Member -NotePropertyName "state" -NotePropertyValue $kitDbParts[0] -Force
                $doc.runtime | Add-Member -NotePropertyName "found" -NotePropertyValue $kitDbParts[2] -Force
            }
        }
        elseif ($running) { $statusText = "running"; $remedyText = $null }
        elseif (-not (Get-RuntimeType)) {
            # No runtime recorded means no database exists yet, so "exakit
            # start" is the one command that cannot help. `status --json`
            # answers "no database" with the installer's own command for this
            # same machine state, and two state queries may not disagree.
            $statusText = "no database"
            $remedyText = (Get-ExakitInstallCommand)
            $remedyHint = "no runtime is recorded yet; the installer resumes at the unfinished step"
        } elseif ((Get-RuntimeType) -eq "personal" -and (Test-PersonalDeploymentWedged)) {
            # INTERRUPTED, as status says it (audit AGK-01): `exakit start` fails
            # here every time. Twin of the same arm in cmd_info_json.
            $statusText = "interrupted"
            $remedyText = "exakit repair-runtime"
            $remedyHint = "this DESTROYS the database and its data - ask the user, then pass --yes"
        } elseif ((Get-RuntimeType) -eq "personal" -and "$(Get-ExakitRuntimeStatus)".StartsWith("not deployed")) {
            # The launcher is there, the deployment is not: the same answer as
            # status --json. Twin of the same arm in cmd_info_json.
            $statusText = "no database"
            $notDeployed = $true
            $remedyText = "exakit repair-runtime"
            $remedyHint = "the launcher is installed but no database is deployed; this deploys one"
        }
        # The same installing state `status --json` answers. Mid-install this said
        # "database not running - exakit start": the one command that must not
        # run underneath a live installer.
        $installStep = "$(Get-ExakitManifestValue 'install.current_step')"
        $installing = ($installStep -ne "" -and (Test-ExakitInstallRunning))
        if ($installing -and -not $kitDbState) {
            $statusText = "installing"
            # A RUNNABLE command; the sentence moves to remedy_hint.
            $remedyText = "exakit status --json"
            $remedyHint = "the installer is still running (step: $installStep) - poll the remedy until status is running"
        }
        $doc | Add-Member -NotePropertyName "status" -NotePropertyValue $statusText -Force
        # Kept for callers written against the older shape, the same way the
        # shell twin keeps it.
        if ($statusText -in @("stopped", "interrupted", "installing") -or $notDeployed) {
            $doc | Add-Member -NotePropertyName "database" -NotePropertyValue "not running" -Force
        }
        $doc | Add-Member -NotePropertyName "remedy" -NotePropertyValue $remedyText -Force
        if ($remedyHint) { $doc | Add-Member -NotePropertyName "remedy_hint" -NotePropertyValue $remedyHint -Force }
        # The skill set's verdict, from the manifest and the cached versions
        # document (no network). Twin of the skills block in cmd_info_json.
        $ijHave = Get-ExakitManifestValue "components.skills.version"
        $ijWant = Get-ExakitVersionsValue -Path "components.skills.version"
        $ijPending = ($ijHave -and $ijWant -and ("$ijHave" -ne "$ijWant"))
        $doc | Add-Member -NotePropertyName "skills" -NotePropertyValue ([ordered]@{
            installed_version = $(if ($ijHave) { "$ijHave" } else { $null })
            advertised_version = $(if ($ijWant) { "$ijWant" } else { $null })
            status = $(if ($ijPending) { "update_pending" } else { "current" })
            next = $(if ($ijPending) { "exakit update" } else { $null })
        }) -Force
        Write-Output ($doc | ConvertTo-Json -Depth 8)
    } catch {
        Write-Output $raw.TrimEnd("`r", "`n")
    }
    if ($installing -or -not $running) { exit 3 }
    exit 0
}

# Invoke-CmdConnect - `exakit connect [source] [--name N] [--url STRING]
# [--set KEY=VALUE]... [--password-file F | --password-stdin] [--dry-run] [--yes] [--json]`.
# Twin of cmd_connect.
# --json: stdout carries one JSON object and nothing else - the engine's plan
# (--dry-run), its connect result, or a failure of the engine's one shape,
# whoever refused. It never prompts; the credential comes from --password-file
# or --password-stdin (all of standard input; a console or nothing on it is
# refused, Read-ExakitVsStdinSecret). The engine's events go to the log, the
# bridge's own lines to stderr.
function Invoke-CmdConnect {
    param([string[]]$Arguments = @())
    # The spinner exakit's start began is paused while the command line is
    # read, so a refusal stands on a line of its own; Start-ExakitVsWait takes
    # it up again on the way to the menu. Twin of the same lines in cmd_connect.
    try { Suspend-ExakitSpinner } catch { }
    $source = ""; $name = ""; $pwFile = ""; $dry = $false; $json = $false; $sets = @(); $given = @(); $url = ""
    $pwStdin = $false; $setUri = ""; $pastedSecret = ""; $storageFile = ""
    $script:ExakitVsStorageFile = ""
    $script:ExakitVsAssumeYes = $false
    # This command's own public IP only: an earlier command's answer reaches
    # later ones through the processes it started, and could name a network
    # this computer has left.
    Remove-Item Env:_EXAKIT_VS_PUBLIC_IP -ErrorAction SilentlyContinue
    # Known before anything is refused, so every refusal answers in its shape.
    $script:ExakitVsJson = ((@($Arguments) -contains "--json") -or (@($Arguments) -contains "-j"))
    for ($i = 0; $i -lt $Arguments.Count; $i++) {
        $arg = $Arguments[$i]
        if ($arg -eq "--name") { $i++; $name = "" + $Arguments[$i] }
        elseif ($arg -like "--name=*") { $name = $arg.Substring(7) }
        elseif ($arg -eq "--url" -or $arg -like "--url=*") {
            if ($arg -eq "--url") { $i++; $url = "" + $Arguments[$i] } else { $url = $arg.Substring(6) }
            if (-not $url) { Deny-ExakitVsInput "--url takes a connection string (exakit help connect)" "--url was given without a connection string" "give the source's connection string after --url, e.g. --url 'postgres://reader@db.example.com/sales'" }
        }
        elseif ($arg -eq "--set") {
            $i++; $pair = "" + $Arguments[$i]
            if ($pair -notlike "*=*") { Deny-ExakitVsInput "--set takes KEY=VALUE (exakit help connect)" "--set was not followed by KEY=VALUE" "give each input as --set KEY=VALUE (a connector's inputs: exakit help connect)" }
            # A connector's credential input by name: refused before anything
            # runs, the value never repeated (engine: plan.py).
            $key = $pair.Split("=")[0]
            if ($key -in @("password", "passwd", "pwd", "secret", "token", "key_file", "storage_secret")) {
                Deny-ExakitVsInput "--set $key=... is a credential given as an argument (other users can read the process list). Use --password-file or --password-stdin." "--set $key gives a credential as an argument, where other users can read it in the process list" "give it with --password-file <file> or pipe it in with --password-stdin"
            }
            # A URI with user[:password]@ is a connection string: read as
            # --url is, its credential taken out and used.
            if ($key -eq "uri" -and $pair.Substring(4).Contains("@")) { $setUri = $pair.Substring(4) }
            else { $sets += @("--set", $pair); $given += $key }
        }
        elseif ($arg -eq "--password-file") { $i++; $pwFile = "" + $Arguments[$i] }
        elseif ($arg -eq "--password-stdin") { $pwStdin = $true }
        # The second secret of a lakehouse combination with two: a file only
        # (stdin carries the first), never a value on the line.
        elseif ($arg -eq "--storage-secret-file") {
            $i++; $storageFile = "" + $Arguments[$i]
            if (-not $storageFile) { Deny-ExakitVsInput "--storage-secret-file takes the path of a file holding only the storage secret." "--storage-secret-file was given without a file" "give the path of a file holding only the storage secret after --storage-secret-file" }
        }
        elseif ($arg -like "--storage-secret*") { Deny-ExakitVsCredentialArgument }
        elseif ($arg -in @("--dry-run", "-n")) { $dry = $true }
        elseif ($arg -in @("--yes", "-y")) { $script:ExakitVsAssumeYes = $true }
        elseif ($arg -in @("--json", "-j")) { $json = $true }
        # After the exact --password-file and --password-stdin: anything else
        # like a credential option is one given as an argument, and only an
        # option's name is ever repeated, never what follows an =.
        elseif ($arg -like "--password*" -or $arg -like "--passwd*" -or $arg -like "--secret*" -or $arg -like "--token*") { Deny-ExakitVsCredentialArgument }
        elseif ($arg -like "-*") { $opt = ($arg -split "=", 2)[0]; Deny-ExakitVsInput "Unknown option '$opt' for connect (exakit help connect)." "unknown option '$opt' for connect" "leave it out; the options are listed by: exakit help connect" }
        # The extra word is not repeated: it may be a credential typed in the wrong place.
        elseif ($source) { Deny-ExakitVsInput "connect takes one source; got more than one word for it." "connect takes one source; got more than one word for it" "connect one source per command" }
        else { $source = $arg }
    }
    if ($pwStdin -and $pwFile) { Deny-ExakitVsInput "--password-stdin and --password-file both give the credential; use one." "--password-stdin and --password-file were both given" "give the credential one way: --password-stdin or --password-file <file>" }
    if ($setUri -and $url) { Deny-ExakitVsInput "--url and --set uri=... both give the connection string; use one." "--url and --set uri were both given" "give the connection string one way: --url or --set uri=..." }
    # A credential from the command line's own options wins over one in a
    # connection string (Invoke-ExakitVsPaste -Given).
    $pwGiven = ($pwStdin -or [bool]$pwFile)
    $script:ExakitVsStorageFile = $storageFile
    if ($json) { Assert-ExakitInstalled -Json } else { Assert-ExakitInstalled }
    Assert-ExakitVsKitDatabase -Json $json
    Initialize-ExakitLogging
    $script:ExakitVsLogMark = Get-ExakitVsLogMark
    # Read before anything runs or asks: nothing else can take it off stdin,
    # and a console or nothing on it is refused before any work is done.
    $stdinSecret = ""
    if ($pwStdin) { $stdinSecret = Read-ExakitVsStdinSecret }
    # A pasted connection string fills what it names, for every path below. It
    # goes to the engine on stdin (base64, as a secret does), never as an
    # argument; its pairs go BEFORE the command line's --set, so those win. The
    # credential it holds where the connector's stands is used, not asked again
    # (unless --password-file or --password-stdin gives one); given on the
    # command line it is in the shell history, and a line says so.
    $pasteAs = ""
    if ($setUri) { $url = $setUri; $setUri = $null; $pasteAs = "uri" }
    if ($url) {
        if (-not $source) { Deny-ExakitVsInput "--url needs the source it is for, e.g. exakit connect postgresql --url 'postgres://reader@db.example.com/sales'" "--url needs the source it is for" "name the source before it, e.g. exakit connect postgresql --url 'postgres://reader@db.example.com/sales'" }
        if ($json) {
            # Its notes go to the log; a refusal is the answer, as it stands.
            $pasted = Invoke-ExakitVsPaste -Connector $source -Text $url -As $pasteAs -Given:$pwGiven -Json
            $url = $null
            if ($pasted.Code -ne 0) { foreach ($line in $pasted.Lines) { Write-Output $line }; Exit-ExakitVs $pasted.Code }
            $answer = (@($pasted.Lines) -join "`n") | ConvertFrom-Json
            # stdout is the one JSON object: the shell-history line goes to stderr.
            if ($pasted.Secret) { [Console]::Error.WriteLine("      ! The password from the command line is now in your shell history - next time paste it at the prompt or use --password-file.") }
        } else {
            $pasted = Invoke-ExakitVsPaste -Connector $source -Text $url -As $pasteAs -Given:$pwGiven
            $url = $null
            $answer = Show-ExakitVsLines -Lines $pasted.Lines
            if ($pasted.Code -ne 0) { Exit-ExakitVs $pasted.Code }
        }
        $pastedSecret = $pasted.Secret; $pasted = $null
        $urlSets = @()
        if ($answer -and $answer.values) {
            foreach ($p in @($answer.values.PSObject.Properties)) { $urlSets += @("--set", "$($p.Name)=$($p.Value)"); $given += $p.Name }
        }
        $sets = $urlSets + $sets
    }
    # A name that is a source already is re-pointed in place, left as it is,
    # or - disconnected - connected again with its recorded inputs: on the
    # line-by-line path, which asks nothing the record holds (the form would
    # ask every input again, each at its default).
    $live = Test-ExakitVsSourceExists -Name $name
    # A person at a console gets the menu and the panels; a pipe, --yes,
    # --dry-run and --json keep the line-by-line path below, unchanged.
    if (-not $dry -and -not $json -and -not $live -and (Test-ExakitVsTuiOk)) {
        Start-ExakitVsWait
        Exit-ExakitVs (Invoke-ExakitVsTui -Source $source -Name $name -PasswordFile $pwFile -Sets $sets -Secret $pastedSecret)
    }
    # --json never asks: a console is as good as none.
    $interactive = (-not $json) -and (Test-ExakitInteractive)
    # A person at a console (or --yes): what
    # the source needs first - a language container, a restart - is said, not
    # asked (Test-ExakitVsInteractive). Without one, the contract stands.
    $script:ExakitVsInteractive = $interactive
    # Someone answering at a console: a required question ends in a red *
    # (the legend says so), and a connection string can stand for the fields. --yes,
    # --dry-run and --json ask exactly as they always did.
    $ask = ($interactive -and -not $dry -and -not $json -and -not $script:ExakitVsAssumeYes -and -not $live)
    if (-not $source) {
        if (-not $interactive) { Deny-ExakitVsInput "Name the source to connect, e.g. exakit connect postgresql (see: exakit source catalog)." "no source was named" "name the source to connect, e.g. exakit connect postgresql; every connector: exakit source catalog" "exakit source catalog" }
        # The wizard's first line, as above the menu: this computer's public IP.
        [void](Get-ExakitVsCatalog)
        Show-ExakitVsClockCheck
        $source = Read-ExakitPrompt "Which source? (name or alias, e.g. postgresql, mysql, mssql, oracle, snowflake, bigquery, databricks, mongodb, lakehouse, s3, azure)" ""
    }
    # With --json the plan below resolves the source (an unknown or gated one
    # is its refusal), so every answer is a plan or connect object.
    $connector = $source
    if (-not $json) {
        $resolved = Invoke-ExakitVsEngine -Arguments @("resolve", $source)
        if ($resolved.Code -ne 0) { [void](Show-ExakitVsLines -Lines $resolved.Lines); exit $resolved.Code }
        $connector = ((@($resolved.Lines) | Where-Object { $_ -like "RESULT *" } | Select-Object -First 1).Substring(7) | ConvertFrom-Json).connector
    }
    if ($interactive) { $script:ExakitVsFor = Get-ExakitVsLabel $connector }
    if ($ask -and $given.Count -eq 0) {
        $pasted = Read-ExakitVsLinePaste -Connector $connector -Given:$pwGiven
        $sets = @($pasted.Sets) + $sets; $given += @($pasted.Names)
        if ($pasted.Secret) { $pastedSecret = $pasted.Secret }
        $pasted = $null
    }
    if ($ask) { Write-ExakitVsLegend }
    # With --json a missing name is the plan's refusal, after the gate, as
    # resolve orders them here without it.
    if (-not $name -and -not $json) {
        if (-not $interactive) { Deny-ExakitInput "Give the connection a name with --name (lower case, e.g. sales)." }
        $name = Read-ExakitVsLineName -Marks $ask -Connector $connector
        # A name typed here can be a source already too: its record answers.
        $live = Test-ExakitVsSourceExists -Name $name
    }
    # A connected source's inputs are its record's: only what was given changes.
    if ($interactive -and -not $live) {
        # The questions are the engine's (inputs), asked again after each
        # answer: a connector with settings (lakehouse) asks its catalog, then
        # files, then that combination's inputs only. Twin of _exakit_vs_ask_inputs.
        $asked = @()
        while ($true) {
            $doc = Get-ExakitVsInputs -Connector $connector -Sets $sets
            if ($null -eq $doc) { break }
            $spec = @($doc.inputs) | Where-Object { $_.kind -notin @("secret", "secret-file", "source-name") -and $given -notcontains $_.name -and $asked -notcontains $_.name } | Select-Object -First 1
            if ($null -eq $spec) { break }
            $asked += $spec.name
            $label = "" + $spec.label
            $short = $label
            foreach ($cut in @(" - ", " (", "; ")) { $short = $short.Split(@($cut), [StringSplitOptions]::None)[0] }
            # The words of the question when it has them, and the lines said above it.
            if ($spec.prompt) { $label = "" + $spec.prompt }
            foreach ($line in @($spec.hint)) { if ($line) { Write-Host ("  " + $script:UiDim + $line + $script:UiReset) } }
            if (@($spec.choices).Count -gt 0) { $label = "$label ($((@($spec.choices)) -join '/'))" }
            $default = ""
            if ($null -ne $spec.default) { $default = "" + $spec.default }
            $value = Read-ExakitVsLineAnswer -Question $label -Default $default -Required ([bool]$spec.required) -Marks $ask -Label $short
            if ($value) { $sets += @("--set", "$($spec.name)=$value") }
        }
    }
    $base = @($connector, "--name", $name) + $sets
    # A connected source with nothing else given and a credential to come is a
    # re-point of the credential alone, not "unchanged": the plan is told.
    $givenFlag = @()
    if ($live -and ($pwStdin -or $pwFile -or $pastedSecret)) { $givenFlag = @("--secret-given") }
    $action = ""
    if ($json) {
        # The plan checks every input before the credential is read; a refusal,
        # or with --dry-run the plan itself, is the answer. --name=VALUE: an
        # empty name stays one argument (5.1 drops an empty one).
        $base = @($connector, "--name=$name") + $sets
        $planned = Invoke-ExakitVsEngine -Arguments (@("--json", "plan") + $base + $givenFlag)
        if ($planned.Code -ne 0 -or $dry) { foreach ($line in $planned.Lines) { Write-Output $line }; Exit-ExakitVs $planned.Code }
        $planDoc = (@($planned.Lines) -join "`n") | ConvertFrom-Json
        $connector = "" + $planDoc.connector
        if ($planDoc.PSObject.Properties["action"]) { $action = "" + $planDoc.action }
        if ($action -eq "repoint" -and -not $script:ExakitVsAssumeYes) {
            # --json never asks, and asking is how a person agrees: without
            # --yes nothing changes (exit 5), as source disconnect and remove.
            # The --yes form is named only with the credential it needs.
            $cmd = "" + $planDoc.command
            if (-not $cmd) { $cmd = "exakit connect $connector --name $name" }
            $fix = "preview it with --dry-run, then confirm it with --yes"
            if ($pwFile) { $cmd = "$cmd --password-file " + (Format-ExakitVsWord $pwFile) + " --yes --json" }
            elseif ($pwStdin) { $cmd = "$cmd --password-stdin --yes --json" }
            else {
                $cmd = ""
                $fix = "preview it with --dry-run, then run it with --yes and the credential (--password-file <file> or --password-stdin): a re-point always takes it again"
            }
            if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "DECLINED" "connect $($name): a re-point, --json without --yes" }
            Write-Output (New-ExakitVsFailureJson -Kind "declined" -Problem "re-pointing $name was not confirmed; nothing was changed" -Remedy $fix -Command $cmd)
            exit 5
        }
        $base = @($connector, "--name=$name") + $sets
    } else {
        $planned = Invoke-ExakitVsEngine -Arguments (@("plan") + $base + $givenFlag)
        $plan = Show-ExakitVsLines -Lines $planned.Lines
        if ($planned.Code -ne 0) { Exit-ExakitVs $planned.Code }
        if ($null -ne $plan -and $plan.PSObject.Properties["action"]) { $action = "" + $plan.action }
        # Nothing to change: the connect below says so, without the plan.
        if (-not ($action -eq "unchanged" -and -not $dry)) { Show-ExakitVsPlan $plan }
        if ($dry) { exit 0 }
    }
    if ($action -eq "unchanged") {
        # Nothing to change and no credential: connect settles what an
        # interrupted re-point left, then answers with the source's real
        # state (exit 1 when it is not ready). Nothing is asked.
        $code = Invoke-ExakitVsRun -Arguments (@("connect") + $base)
        if ($json) { foreach ($line in $script:ExakitVsLastLines) { Write-Output $line } }
        Exit-ExakitVs $code
    }
    if ($action -eq "repoint") {
        # Asked at a console (no by default); without one only --yes agrees.
        if (-not (Confirm-ExakitVs "Re-point $name now?")) { Info "Nothing was changed. Confirm it with --yes."; exit 5 }
    }
    $definition = Get-Content -Raw -LiteralPath (Join-ExakitCorePath (Get-ExakitVsDefs) "connectors" $connector "connector.json") | ConvertFrom-Json
    $secretSpec = @($definition.inputs) | Where-Object { $_.kind -in @("secret", "secret-file") } | Select-Object -First 1
    # The combination's own secrets (engine inputs): a lakehouse source can
    # have two, the second on --storage-secret-file or asked hidden.
    $labels = Get-ExakitVsSecretLabels -Connector $connector -Sets $sets -Name $name
    if ($labels.Credential) { $secretSpec = [pscustomobject]@{ label = $labels.Credential; kind = "secret" } }
    if (-not $labels.Storage -and $storageFile) {
        Deny-ExakitVsInput "--storage-secret-file is for a lakehouse source with a catalog login and storage keys; this one has one secret." "--storage-secret-file was given, but this source has one secret" "leave --storage-secret-file out and give the credential with --password-file or --password-stdin"
    }
    # A re-point takes the credential as a connect does: the database never
    # returns a stored one, and moving a CONNECTION clears it.
    $secret = ""
    if ($secretSpec) {
        $what = ("" + $secretSpec.label).ToLower()
        if ($pwStdin) { $secret = $stdinSecret }
        # Taken out of the pasted connection string: not asked again.
        elseif (-not $pwFile -and $pastedSecret) { $secret = $pastedSecret }
        else { $secret = Read-ExakitVsSecret -Label $secretSpec.label -PasswordFile $pwFile -Kind ("" + $secretSpec.kind) }
        if (-not $secret) { Deny-ExakitVsInput "No $what was given (use --password-file or --password-stdin)." "no $what was given" "give it with --password-file <file>, or pipe it in with --password-stdin" }
        $storage = ""
        if ($labels.Storage) {
            $swhat = $labels.Storage.ToLower()
            $storage = Read-ExakitVsStorageSecret -Label "$($labels.Storage) (storage)" -File $storageFile
            if (-not $storage) { Deny-ExakitVsInput "This source also needs the storage's $($swhat): give it with --storage-secret-file <file>." "no storage $swhat was given" "give it with --storage-secret-file <file> (a file holding only the $swhat), or answer the hidden prompt at a console" }
        }
        $code = Invoke-ExakitVsRun -Arguments (@("connect") + $base + @("--secret-stdin")) -Secret $secret -StorageSecret $storage
        $storage = $null
    } else {
        $code = Invoke-ExakitVsRun -Arguments (@("connect") + $base)
    }
    $secret = $null; $stdinSecret = $null; $pastedSecret = $null
    if ($json) {
        foreach ($line in $script:ExakitVsLastLines) { Write-Output $line }
        Exit-ExakitVs $code
    }
    if ($code -eq 0) {
        Show-ExakitVsQueryHints -Result $script:ExakitVsResult -Name $name
        Info "Manage with: exakit source show $name | check | reauth | refresh | disconnect | remove"
    }
    Exit-ExakitVs $code
}

# Invoke-CmdSource - `exakit source <action> [name] [options]`. Twin of cmd_source.
function Invoke-CmdSource {
    param([string[]]$Arguments = @())
    $action = "list"
    $rest = @($Arguments)
    # An option where the action goes (`exakit source --json`) means the
    # default action, list, with that option.
    # A word that is no action but names a source opens that source; any other
    # word stays an unknown action, refused below as it always was.
    $bare = $true
    $actions = @("list", "issues", "catalog", "show", "describe", "check", "reauth", "refresh", "disconnect", "remove")
    if ($rest.Count -gt 0 -and -not ("" + $rest[0]).StartsWith("-")) {
        $bare = $false
        if (($actions -notcontains ("" + $rest[0])) -and (Test-ExakitVsSourceExists ("" + $rest[0]))) { $action = "open" }
        else { $action = $rest[0]; $rest = @($rest | Select-Object -Skip 1) }
    }
    $json = $false; $dry = $false; $all = $false; $name = ""; $status = ""; $pwFile = ""
    $table = ""; $ddl = $false; $into = ""; $pwStdin = $false; $details = $false; $storageFile = ""
    $script:ExakitVsAssumeYes = $false
    # This command's own public IP only: an earlier command's answer reaches
    # later ones through the processes it started, and could name a network
    # this computer has left.
    Remove-Item Env:_EXAKIT_VS_PUBLIC_IP -ErrorAction SilentlyContinue
    # --json is known before anything is refused: the bridge's own refusals
    # and failures then come in the engine's shape, and nothing is asked.
    $script:ExakitVsJson = ((@($rest) -contains "--json") -or (@($rest) -contains "-j"))
    for ($i = 0; $i -lt $rest.Count; $i++) {
        $arg = $rest[$i]
        if ($arg -in @("--json", "-j")) { $json = $true }
        elseif ($arg -in @("--dry-run", "-n")) { $dry = $true }
        elseif ($arg -in @("--yes", "-y")) { $script:ExakitVsAssumeYes = $true }
        elseif ($arg -in @("--all", "-a")) { $all = $true }
        elseif ($arg -eq "--status") { $i++; $status = "" + $rest[$i] }
        elseif ($arg -eq "--password-file") { $i++; $pwFile = "" + $rest[$i] }
        elseif ($arg -eq "--password-stdin") { $pwStdin = $true }
        elseif ($arg -eq "--storage-secret-file") {
            $i++; $storageFile = "" + $rest[$i]
            if (-not $storageFile) { Deny-ExakitVsInput "--storage-secret-file takes the path of a file holding only the storage secret." "--storage-secret-file was given without a file" "give the path of a file holding only the storage secret after --storage-secret-file" }
            if ($action -ne "reauth") { Deny-ExakitVsInput "--storage-secret-file is for exakit source reauth (and exakit connect)." "--storage-secret-file was given to source $action, which takes no credential" "leave --storage-secret-file out" }
        }
        elseif ($arg -like "--password*" -or $arg -like "--passwd*" -or $arg -like "--secret*" -or $arg -like "--token*" -or $arg -like "--storage-secret*") { Deny-ExakitVsCredentialArgument }
        elseif ($arg -eq "--ddl") { $ddl = $true }
        elseif ($arg -eq "--details") { $details = $true }
        elseif ($arg -eq "--schema") { $i++; $into = "" + $rest[$i] }
        elseif ($arg -like "--schema=*") { $into = $arg.Substring(9) }
        elseif ($arg -like "-*") { $opt = ($arg -split "=", 2)[0]; Deny-ExakitVsInput "Unknown option '$opt' for source $action (exakit help source)." "unknown option '$opt' for source $action" "leave it out; the options are listed by: exakit help source" }
        elseif (-not $name) { $name = $arg }
        elseif ($action -eq "describe" -and -not $table) { $table = $arg }
        else { Deny-ExakitVsInput "source $action takes one name." "source $action takes one name; got more than one" "name one source per command" }
    }
    if ($pwStdin) {
        # Only reauth takes a credential: a pipe given to another action would
        # be dropped unread. Twin of cmd_source.
        if ($action -ne "reauth") { Deny-ExakitVsInput "--password-stdin is for exakit source reauth (and exakit connect)." "--password-stdin was given to source $action, which takes no credential" "leave --password-stdin out" }
        if ($pwFile) { Deny-ExakitVsInput "--password-stdin and --password-file both give the credential; use one." "--password-stdin and --password-file were both given" "give the credential one way: --password-stdin or --password-file <file>" }
    }
    if ($json) { Assert-ExakitInstalled -Json } else { Assert-ExakitInstalled }
    if ($action -in @("describe", "check", "reauth", "refresh", "disconnect", "remove")) { Assert-ExakitVsKitDatabase -Json $json }
    Initialize-ExakitLogging
    $script:ExakitVsLogMark = Get-ExakitVsLogMark
    # `exakit source <name>`: --json is show's answer, a pipe the card, a person
    # the card and its menu; `exakit source` alone at a console the picker.
    # Twin of the same step in cmd_source.
    $script:ExakitVsSelf = $PSCommandPath
    if ($action -eq "open") {
        $action = "show"
        if (-not $json -and (Test-ExakitVsMenuOk)) { [void](Invoke-ExakitVsSourceMenu -Name $name); exit 0 }
    }
    if ($bare -and -not $json -and -not $name -and (Test-ExakitVsMenuOk)) { Invoke-ExakitVsSourcePicker; exit 0 }
    if ($action -notin $actions) {
        Deny-ExakitVsInput "Unknown source action '$action' (list, issues, show, describe, check, reauth, refresh, disconnect, remove, catalog)." "unknown source action '$action'" "use one of list, issues, show, describe, check, reauth, refresh, disconnect, remove, catalog (exakit help source)"
    }
    if ($action -in @("show", "describe", "reauth", "refresh", "disconnect", "remove") -and -not $name) {
        Deny-ExakitVsInput "exakit source $action needs a source name (see: exakit source list)." "exakit source $action needs a source name" "name the source; the sources are listed by: exakit source list" "exakit source list"
    }
    if ($action -eq "check" -and -not $name -and -not $all) { Deny-ExakitVsInput "exakit source check needs a name or --all." "exakit source check needs a name or --all" "name the source, or give --all to check every one" "exakit source check --all" }
    $argv = @()
    if ($json) { $argv += "--json" }
    switch ($action) {
        "issues" { $argv += "issues"; if ($status) { $argv += @("--status", $status) } }
        "check" { if ($all) { $argv += @("check", "--all") } else { $argv += @("check", $name) } }
        { $_ -in @("show", "refresh") } { $argv += @($action, $name) }
        "describe" {
            $argv += @("describe", $name)
            if ($table) { $argv += $table }
            if ($ddl) { $argv += "--ddl" }
            if ($into) { $argv += @("--into", $into) }
        }
        { $_ -in @("list", "catalog") } { $argv += $action }
        { $_ -in @("disconnect", "remove") } {
            $argv += @($action, $name)
            if ($dry) { $argv += "--dry-run" }
            elseif ($json) {
                # --json never asks, and asking is how a person agrees: without
                # --yes nothing is dropped (exit 5). Twin of cmd_source.
                if (-not $script:ExakitVsAssumeYes) {
                    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "DECLINED" "source $action $($name): --json without --yes" }
                    Write-Output (New-ExakitVsFailureJson -Kind "declined" -Problem "$action $name was not confirmed; nothing was changed" `
                        -Remedy "preview it with --dry-run, then confirm it with --yes" -Command "exakit source $action $name --yes --json")
                    exit 5
                }
            }
            else {
                $preview = Invoke-ExakitVsEngine -Arguments @($action, $name, "--dry-run")
                $p = Show-ExakitVsLines -Lines $preview.Lines
                if ($null -ne $p) {
                    Show-ExakitVsDropPlan $p
                }
                $verb = "Remove"
                if ($action -eq "disconnect") { $verb = "Disconnect" }
                if (-not (Confirm-ExakitVs "$verb $name?")) { Info "Nothing was changed. Confirm it with --yes."; exit 5 }
            }
        }
        "reauth" {
            # The name before the credential. Twin of the check in cmd_source.
            $shown = Invoke-ExakitVsEngine -Arguments ($argv + @("show", $name))
            if ($shown.Code -ne 0) {
                if ($json) { foreach ($line in $shown.Lines) { Write-Output $line } } else { [void](Show-ExakitVsLines -Lines $shown.Lines) }
                Exit-ExakitVs $shown.Code
            }
            $shownConnector = ""; $shownDoc = $null
            if ($json) {
                try { $shownDoc = (@($shown.Lines) -join "`n") | ConvertFrom-Json } catch { }
            } else {
                foreach ($line in $shown.Lines) { if ("$line" -like "RESULT *") { $shownDoc = "$line".Substring(7) | ConvertFrom-Json } }
            }
            if ($null -ne $shownDoc) { $shownConnector = "" + $shownDoc.connector }
            # A lakehouse source with two secrets: reauth writes its JSON whole, so both.
            $storageLabel = ""
            if ($null -ne $shownDoc -and $shownDoc.PSObject.Properties["storage_secret"] -and $shownDoc.storage_secret) { $storageLabel = "" + $shownDoc.storage_secret }
            if (-not $storageLabel -and $storageFile) { Deny-ExakitVsInput "$name has one secret; --storage-secret-file is for a lakehouse source with a catalog login and storage keys." "--storage-secret-file was given, but $name has one secret" "leave --storage-secret-file out" }
            if ($pwStdin) { $secret = Read-ExakitVsStdinSecret }
            else { $secret = Read-ExakitVsSecret -Label "New credential for $name" -PasswordFile $pwFile -Kind (Get-ExakitVsSecretKind -Connector $shownConnector) }
            if (-not $secret) { Deny-ExakitVsInput "No credential was given." "no credential was given" "give it with --password-file <file>, or pipe it in with --password-stdin" }
            $storage = ""
            if ($storageLabel) {
                $storage = Read-ExakitVsStorageSecret -Label "New $storageLabel (storage) for $name" -File $storageFile
                if (-not $storage) { Deny-ExakitVsInput "$name has two secrets, and reauth writes both: give the storage secret too with --storage-secret-file <file>." "reauth of $name needs the storage secret as well" "give both: --password-file <file> (or --password-stdin) and --storage-secret-file <file>" }
            }
            if ($json) {
                # Twin of cmd_source: the engine's one object, as it answers.
                $run = Invoke-ExakitVsEngine -Arguments ($argv + @("reauth", $name, "--secret-stdin")) -Secret $secret -StorageSecret $storage
                $secret = $null; $storage = $null
                foreach ($line in $run.Lines) { Write-Output $line }
                Exit-ExakitVs $run.Code
            }
            $code = Invoke-ExakitVsRun -Arguments ($argv + @("reauth", $name, "--secret-stdin")) -Secret $secret -StorageSecret $storage
            $secret = $null; $storage = $null
            if ($code -eq 0) { Ok "$name is ready again with the new credential" }
            Exit-ExakitVs $code
        }
    }
    if ($json) {
        $run = Invoke-ExakitVsEngine -Arguments $argv
        foreach ($line in $run.Lines) { Write-Output $line }
        Exit-ExakitVs $run.Code
    }
    if ($action -eq "show") {
        # The card: labelled rows, never the record's JSON (that is --json's;
        # the object names and pins are --details'). Twin of cmd_source.
        $cardArgs = @("card", $name); if ($details) { $cardArgs += "--details" }
        $code = Invoke-ExakitVsRun -Arguments $cardArgs
        if ($code -eq 0 -and $null -ne $script:ExakitVsResult) { Show-ExakitVsCard -Card $script:ExakitVsResult }
        Exit-ExakitVs $code
    }
    $code = Invoke-ExakitVsRun -Arguments $argv
    if ($action -eq "catalog") {
        if ($code -eq 0 -and $null -ne $script:ExakitVsResult) { Show-ExakitVsCatalogBox -Catalog $script:ExakitVsResult }
        Exit-ExakitVs $code
    }
    if ($action -eq "describe") {
        # --ddl prints only the statements, so they can go straight to a file.
        # Twin of the describe renderer in cmd_source.
        $r = $script:ExakitVsResult
        if ($null -ne $r) {
            if (@($r.tables).Count -eq 0) { Write-Host ("  {0} shows no tables. If the source has some now: exakit source refresh {1}" -f $r.schema, $r.name) }
            foreach ($t in @($r.tables)) {
                if ($t.PSObject.Properties["ddl"]) { Write-Output $t.ddl; continue }
                $cols = @($t.columns)
                $plural = "s"; if ($cols.Count -eq 1) { $plural = "" }
                Write-Host ("  {0}.{1} ({2} column{3})" -f $r.schema, $t.name, $cols.Count, $plural)
                $width = 6
                foreach ($c in $cols) { if (("" + $c.name).Length -gt $width) { $width = ("" + $c.name).Length } }
                foreach ($c in $cols) {
                    $nn = ""; if (-not $c.nullable) { $nn = "  NOT NULL" }
                    Write-Host ("    {0}  {1}{2}" -f ("" + $c.name).PadRight($width), $c.type, $nn)
                }
                Write-Host ""
            }
        }
        Exit-ExakitVs $code
    }
    if ($code -eq 0 -and -not $dry) {
        if ($action -eq "disconnect") { Ok ("$name disconnected: VS_" + $name.ToUpper() + " stays, its queries fail until you connect it again with --name $name"); exit 0 }
        if ($action -eq "remove") { Ok "$name removed"; exit 0 }
    }
    $r = $script:ExakitVsResult
    if ($null -ne $r) {
        $rows = $null
        if ($r.PSObject.Properties["sources"]) { $rows = @($r.sources) } elseif ($r.PSObject.Properties["issues"]) { $rows = @($r.issues) }
        if ($null -ne $rows) {
            # One table inside the console (COLUMNS, else its width, else 80; the
            # last column left unwritten). Too wide, SCHEMA goes first - it is
            # always VS_<NAME> - then LAST CHECK (exakit source show has it), then
            # HOST is cut, never below 10. An issue's fix goes on its own line.
            # Twin of the rows block of the renderer in cmd_source (virtual-schemas.sh).
            if ($rows.Count -eq 0) { Write-Host "  (none)" }
            $heads = @("NAME", "SOURCE", "SCHEMA", "HOST", "TLS", "STATUS", "LAST CHECK")
            $cells = @()
            foreach ($s in $rows) {
                $at = "never"
                if ($s.last_check -and $s.last_check.at) {
                    $v = $s.last_check.at
                    # PowerShell 7's ConvertFrom-Json reads an ISO time as a DateTime; 5.1 keeps the string.
                    if ($v -is [DateTime]) { $at = $v.ToUniversalTime().ToString("yyyy-MM-dd HH:mm", [Globalization.CultureInfo]::InvariantCulture) }
                    else { $at = "" + $v; if ($at.Length -gt 16) { $at = $at.Substring(0, 16) }; $at = $at.Replace("T", " ") }
                }
                $hostCell = "-"; if ($s.PSObject.Properties["host"] -and $s.host) { $hostCell = "" + $s.host }
                $tlsCell = "n/a"; if ($s.PSObject.Properties["tls"] -and $s.tls) { $tlsCell = "" + $s.tls }
                $cells += , @(("" + $s.name), ("" + $s.connector), ("" + $s.schema), $hostCell, $tlsCell, ("" + $s.status), $at)
            }
            $width = @()
            for ($i = 0; $i -lt $heads.Count; $i++) {
                $w = $heads[$i].Length
                foreach ($c in $cells) { if ($c[$i].Length -gt $w) { $w = $c[$i].Length } }
                $width += $w
            }
            $cols = 0
            if ("$env:COLUMNS" -match '^[0-9]+$') { $cols = [int]$env:COLUMNS }
            if ($cols -lt 20) { try { $cols = [Console]::WindowWidth } catch { $cols = 0 } }
            if ($cols -lt 20) { $cols = 80 }
            $shown = New-Object System.Collections.ArrayList
            foreach ($i in 0..6) { [void]$shown.Add($i) }
            foreach ($i in @(2, 6)) {
                $total = 2 * $shown.Count; foreach ($j in $shown) { $total += $width[$j] }
                if ($total -gt ($cols - 1)) { $shown.Remove($i) }
            }
            $total = 2 * $shown.Count; foreach ($j in $shown) { $total += $width[$j] }
            if ($total -gt ($cols - 1)) { $width[3] = [Math]::Max(10, $width[3] - ($total - ($cols - 1))) }
            $line = {
                param($c)
                $out = @()
                foreach ($j in $shown) {
                    $v = $c[$j]
                    if ($v.Length -gt $width[$j]) { $v = $v.Substring(0, $width[$j] - 3) + "..." }
                    $out += $v.PadRight($width[$j])
                }
                ("  " + ($out -join "  ")).TrimEnd()
            }
            if ($rows.Count -gt 0) { Write-Host (& $line $heads) }
            for ($k = 0; $k -lt $rows.Count; $k++) {
                Write-Host (& $line $cells[$k])
                if ($rows[$k].PSObject.Properties["remedy"] -and $rows[$k].remedy) { Write-Host ("    fix: " + $rows[$k].remedy) }
            }
        } elseif ($r.PSObject.Properties["connectors"]) {
            foreach ($c in @($r.connectors)) { Write-Host ("  {0,-12} {1,-18} {2,-5} {3,-10} aliases: {4}" -f $c.id, $c.name, $c.tier, $c.status, (@($c.aliases) -join ", ")) }
        } elseif ($r.PSObject.Properties["drop"]) {
            Show-ExakitVsDropPlan $r
        } elseif ($r.PSObject.Properties["checks"]) {
            if (@($r.checks).Count -eq 0) { Write-Host "  (none)" }
            foreach ($c in @($r.checks)) { $why = $c.evidence; if (-not $why) { $why = $c.remedy }; Write-Host ("  {0,-16} {1} {2}" -f $c.name, $c.status, $why) }
        } else {
            foreach ($k in @("name", "connector", "status", "objects", "inputs", "pins", "needs_refresh", "tables", "last_check", "evidence", "remedy")) {
                if ($r.PSObject.Properties[$k] -and $null -ne $r.$k -and "$($r.$k)" -ne "") {
                    $v = $r.$k
                    if ($v -is [System.Management.Automation.PSCustomObject]) { $v = $v | ConvertTo-Json -Compress -Depth 4 }
                    Write-Host ("  {0,-11} {1}" -f $k, $v)
                }
            }
            $first = $true
            foreach ($t in @($r.tips)) {
                if (-not $t) { continue }
                $label = ""; if ($first) { $label = "tips" }
                Write-Host ("  {0,-11} {1}" -f $label, $t); $first = $false
            }
        }
    }
    Exit-ExakitVs $code
}

# Invoke-CmdSql <statement> [-Write] - run one SQL statement and translate the
# error. Twin of cmd_sql in setup/exakit; see there for why it exists (the error
# translator was wired only into the kit's own internal SQL, never the path an
# agent actually runs) and why the statement gate is a seatbelt rather than a
# sandbox - the starter-kit profile is the ADMIN connection, and the real
# boundary is the read-only MCP user.
function Invoke-CmdSql {
    param([string]$Statement, [switch]$Write, [string]$File = "", [switch]$Json)
    # Twin of _sql_reject: in --json mode a refusal is one JSON object on stdout
    # (exit 2 either way, nothing recorded as a failure).
    function Write-ExakitSqlReject([string]$Msg) {
        if ($Json) {
            [ordered]@{ ok = $false; error = $Msg; remedy = $null; rejected = $true } | ConvertTo-Json -Compress | Write-Output
            exit 2
        }
        Write-Host ""; Write-Host "  [x] $Msg"; exit 2
    }
    # In -Json mode the install gate answers in JSON too: the other order left
    # stdout empty on the one path where a parser most needs an answer.
    Assert-ExakitInstalled -Json:$Json
    # The saved-workflow path the skill teaches: `exakit sql --file <path>`.
    # A file's leading "-- comment" line used to be parsed as an option, so the
    # only way to rerun a saved statement was exapump on the admin connection.
    # Twin of the same handling in cmd_sql.
    if ($File) {
        if ($Statement) { Write-ExakitSqlReject "Pass either a statement or --file, not both." }
        if (-not (Test-Path $File)) { Write-ExakitSqlReject "No such file: $File" }
        $Statement = Get-Content -Raw -Encoding UTF8 -Path $File
    }
    if ($Statement) {
        $kept = @(($Statement -split "`r?`n") | Where-Object { $_ -notmatch '^\s*--' -and $_ -notmatch '^\s*$' })
        $Statement = ($kept -join "`n") -replace ';\s*$', ''
    }
    if (-not $Statement) { Write-ExakitSqlReject "Nothing to run. Usage: exakit sql 'SELECT ...'   or   exakit sql --file <path>   [--write]" }

    if (-not $Write) {
        $probe = ($Statement -replace '[\r\n\t]', ' ').TrimStart()
        $word = (($probe -replace '[^A-Za-z].*$', '')).ToUpperInvariant()
        if ($word -in @("SELECT", "WITH", "DESCRIBE", "DESC", "EXPLAIN", "SHOW")) {
            # a read
        } elseif ($word -in @("INSERT", "UPDATE", "DELETE", "MERGE", "CREATE", "DROP", "ALTER", "TRUNCATE", "GRANT", "REVOKE", "COMMIT", "ROLLBACK", "IMPORT", "EXPORT", "EXECUTE", "CALL", "SET", "OPEN", "CLOSE", "KILL", "FLUSH", "RENAME", "COMMENT", "RECOMPRESS", "REORGANIZE", "PRELOAD", "ENFORCE")) {
            Write-ExakitSqlReject "That is not a read statement, and 'exakit sql' defaults to reads. Re-run with --write if you mean it - and note the profile it uses is the ADMIN connection, not the read-only MCP user."
        } else {
            # Neither a read nor a known write is almost always a typo. This used
            # to be reported as a write attempt and pointed at --write, the one
            # hint that sends an agent to the admin connection.
            if (-not $word) { $word = $probe.Substring(0, [Math]::Min(12, $probe.Length)) }
            Write-ExakitSqlReject "'$word' is not an SQL statement this command recognises - check the spelling. Reads start with SELECT, WITH, DESCRIBE, EXPLAIN or SHOW; a write needs --write."
        }
        # Reject a second statement outright. The MCP tool gate lets
        # "SELECT 1; DROP TABLE T" through because it only inspects the opening
        # keyword; refusing it here costs nothing and removes the same footgun.
        if (($probe -replace ';*\s*$', '') -match ';') {
            Write-ExakitSqlReject "Only one statement at a time. A trailing ';' is fine; a second statement is not."
        }
    }

    if ($Json) {
        # One JSON object on stdout, nothing else there. exapump's own
        # `--format json` puts the rows on stdout and every "[1/1] ..." and
        # "1 statement executed" line on stderr, so the two are separable
        # without parsing. Twin of the --json branch in cmd_sql:
        #   {"ok": true,  "rows": [...]}
        #   {"ok": false, "error": "<engine text>", "remedy": "<...>" | null}
        # stdout and stderr kept apart in one pass, each line as its TEXT. The
        # old `2>$errFile` had PowerShell format every stderr line as an error
        # record wrapped at console width, so the engine text in `error` was cut
        # mid-sentence ("... not found [line 1, column 8] (Session:") and the SQL
        # state never made it into the object.
        $outLines = @()
        $errLines = @()
        $code = 1
        $previousEap = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            # The statement on stdin, never as an argument (see
            # Invoke-ExapumpSqlText): a secret in it stays out of the process
            # list, and its double quotes need no 5.1 escaping (WIN-05).
            $run = Invoke-ExapumpSqlText -Sql $Statement -Json
            $code = $run.ExitCode
            $outLines = @(($run.Stdout -split "`r?`n") | Where-Object { $_ -ne "" })
            $errLines = @(($run.Stderr -split "`r?`n") | Where-Object { $_ -ne "" })
        } catch {
            $errLines += "$_"
        } finally {
            $ErrorActionPreference = $previousEap
        }
        $rowsText = ($outLines -join "`n")
        $errText = ($errLines -join "`n")
        if ($code -eq 0) {
            # One row object per row - see ConvertFrom-ExakitJsonRows for the
            # {"value":[...],"Count":n} wrapper this used to print on PowerShell 5.1.
            $rows = @(ConvertFrom-ExakitJsonRows -Text $rowsText)
            [ordered]@{ ok = $true; rows = $rows } | ConvertTo-Json -Depth 6 -Compress | Write-Output
            exit 0
        }
        $remedyLines = @(Get-ExakitDbErrorRemedy -Text $errText -Statement $Statement)
        $errLines = @(("$errText" -split "`r?`n") | Where-Object { $_.Trim() })
        # exapump ends a failed run with one "Error: <engine text>" line; that
        # is the message. Failing that, the first failure-looking line that is
        # not exapump's own framing ("Error in statement 1:", "Hint: ...").
        $detail = "query failed"
        $summary = @($errLines | Where-Object { $_.Trim().StartsWith("Error: ") })
        if ($summary.Count -gt 0) {
            $detail = $summary[$summary.Count - 1].Trim().Substring(7)
        } else {
            foreach ($l in $errLines) {
                $t = $l.Trim()
                if (($t -match 'rror' -or $t -match 'failed') -and $t -notlike 'Hint:*' -and $t -notlike 'Error in statement*') { $detail = $t; break }
            }
            if ($detail -eq "query failed" -and $errLines.Count -gt 0) { $detail = $errLines[0].Trim() }
        }
        # The COMMAND and the SENTENCE travel separately: remedy is runnable
        # verbatim or null, and the prose the human path prints is remedy_hint.
        $remedyHint = $null
        if ($remedyLines.Count -gt 0) { $remedyHint = ($remedyLines -join " ") }
        $remedyCmd = Get-ExakitDbErrorRemedyCommand -Text $errText
        if (-not $remedyCmd) { $remedyCmd = $null }
        [ordered]@{ ok = $false; error = $detail; remedy = $remedyCmd; remedy_hint = $remedyHint } | ConvertTo-Json -Depth 3 -Compress | Write-Output
        exit 1
    }
    $result = Invoke-ExapumpSqlText -Sql $Statement
    if (-not $result.Success) {
        # The whole point: say what to do about it - FIRST, and on the output
        # stream with the error, not as a warning after it. When the kit has a
        # specific remedy, exapump's generic "Hint:" line is noise and is dropped.
        $remedy = @(Get-ExakitDbErrorRemedy -Text $result.Output -Statement $Statement)
        if ($remedy.Count -gt 0) {
            foreach ($line in $remedy) { Write-Output "! $line" }
            if ($result.Output) {
                Write-Output ((($result.Output -split "`r?`n") | Where-Object { $_ -notmatch '^\s*Hint: ' }) -join "`n")
            }
        } elseif ($result.Output) {
            Write-Output $result.Output
        }
        exit 1
    }
    if ($result.Output) { Write-Output $result.Output }
    exit 0
}

# Test-ExakitMcpDoctorFailedRecordAnswers - true when the launcher records the
# deployment as deployment_failed, yet its database answers the probe AND the
# port is provably held by this deployment's own runner. mcp-doctor then checks
# against that database and names the stale record in one warning; the status
# itself (Test-PersonalDeploymentRunning) is unchanged. The runner proof is
# Test-PersonalPortHeldByOwnRunner, the twin of
# _personal_port_held_by_own_runner; where no such proof exists on this side,
# nothing is proven and the answer is false. Twin of
# _mcp_doctor_failed_record_but_answers in setup/exakit.
function Test-ExakitMcpDoctorFailedRecordAnswers([string]$RuntimeType) {
    if ($RuntimeType -ne "personal") { return $false }
    if ((Get-PersonalLauncherState) -ne "deployment_failed") { return $false }
    # The runner proof first: on this side it is a constant no, and the
    # database probe it saves is a network round trip. The bash twin probes
    # first; the answer is the same either way.
    if (-not (Test-PersonalPortHeldByOwnRunner)) { return $false }
    return [bool](Test-PersonalDbAnswers)
}

# Stop-ExakitBadOption <message> - refuse an unknown option as BAD INPUT: exit 2,
# the code AGENTS.md documents and the bash twin returns. These arms used Fail,
# which exits 1 and records a failure note, so an agent reading the exit code
# saw a broken kit where there was only a typo. Same output as
# Assert-ExakitKnownOptions.
function Stop-ExakitBadOption([string]$Msg) {
    # Delegates rather than duplicating. This function and Deny-ExakitInput
    # were written independently for the same defect - a bad option answered
    # with Fail's exit 1, where the shell CLI answers reject()'s 2 - and kept
    # side by side they would drift, which is the failure mode this repo has
    # been bitten by often enough to have a name for. Deny-ExakitInput is the
    # one with the fuller behaviour: it also honours --json, so a refusal
    # reaches an agent as one object on stdout rather than prose on a stream it
    # is not reading. The name is kept because it reads well at the call sites
    # that use it, and because keeping it costs nothing once it is a delegate.
    Deny-ExakitInput $Msg
}

function Show-ExakitUsage {
    param([string]$Topic = "", [switch]$All, [switch]$Json)
    # Every help screen comes from setup/help/*.json - see help.ps1. Twin of
    # usage() in the bash CLI, including -Json, which hands the underlying
    # document to a script instead of drawing it.
    if ($Topic -eq "--all" -or $Topic -eq "-a") { $All = $true; $Topic = "" }
    if ($Json) {
        if ($Topic) { Show-ExakitHelpJson -Which $Topic -CommandHelp } else { Show-ExakitHelpJson -Which "all" }
        if ($script:ExakitHelpExitCode) { exit $script:ExakitHelpExitCode }
        return
    }
    if ($All) { Show-ExakitHelpAll | Out-Null; return }
    if (-not $Topic) { Show-ExakitHelpOverview | Out-Null; return }
    if (Test-ExakitHelpId $Topic) { Show-ExakitHelpComponent -Id $Topic | Out-Null; return }
    # `exakit help <connector>` (or `help connect <connector>`) is `exakit
    # connect <connector> --help`. Twin of usage() in the bash CLI.
    $vsWord = ""
    if ($Topic -like "connect *") { $vsWord = $Topic.Substring(8) }
    elseif ($Topic -ne "connect" -and $Topic -notlike "* *") { $vsWord = $Topic }
    if ($vsWord -and (Get-Command Show-ExakitVsGuide -ErrorAction SilentlyContinue)) {
        $guideCode = Show-ExakitVsGuide -Connector $vsWord -Exact
        if ($guideCode -ne 10) { if ($guideCode) { exit $guideCode }; return }
    }
    $helpResult = Show-ExakitHelpCommand -Name $Topic
    if ($helpResult) { exit $helpResult }
}

# `exakit <thing> --help` answers from the help documents - the same single
# source of truth `exakit catalog` renders - so every subcommand AND every
# component supports the flag. Twin of the bash pre-dispatch block.
#
# Did this caller ask for a machine answer? Set once, so the paths that REFUSE
# can honour --json and not only the paths that succeed. `sql` is excluded for
# the same reason it is excluded from the help hook below: its argument is
# arbitrary SQL, and a statement containing --json is a query.
# `exasol` too: what follows it is the launcher's.
$script:ExakitRefusalJson = ($Command -ne "sql") -and ($Command -ne "exasol") -and
    ((@($RestArgs) -contains "--json") -or (@($RestArgs) -contains "-j"))

# `sql` is excluded on purpose: its argument is arbitrary SQL text. So is
# `exasol`: its --help and -h are the launcher's (`exakit help exasol` is the
# kit's page).
#
# So is help itself. The -File binder pushes a leading `--help` into $RestArgs
# and leaves $Command at its "help" default, so `exakit --help --json` arrived
# here looking like "the help command, asked for its own help page" and was
# answered with the human page for `help` - swallowing the --json an agent
# asked for. A help flag on the help command is the help command.
#
# Keep the complete command path and use the same registry for human and JSON
# help. Child action help must be intercepted before anything executes.
$_helpSelf = @("help", "--help", "-h", "-?") -contains "$Command"
if ($Command -and $Command -ne "sql" -and $Command -ne "exasol" -and -not $_helpSelf -and ($RestArgs -contains "--help" -or $RestArgs -contains "-h")) {
    $helpWords = @($Command)
    foreach ($word in $RestArgs) {
        if ("$word" -like '-*') { break }
        $helpWords += $word
    }
    # `exakit connect [<connector>] --help`: the connector guide
    # (Show-ExakitVsGuide); --json keeps the help document, and
    # `exakit help connect` the command's whole page. Twin of the bash hook.
    $helpJson = ($RestArgs -contains '--json' -or $RestArgs -contains '-j')
    # At a console, `exakit connect --help` is the guide picker
    # (Invoke-ExakitVsGuidePicker): tick connectors, read each guide, c
    # connects one - $RestArgs becomes that connector and the command goes on
    # below as `exakit connect <id>` does. A pipe, --json, CI or an agent gets
    # the list, byte for byte as before. Twin of the bash hook.
    $guideConnect = ""
    $guidePicker = ($Command -eq "connect" -and -not $helpJson -and $helpWords.Count -eq 1 -and
        (Get-Command Invoke-ExakitVsGuidePicker -ErrorAction SilentlyContinue) -and (Test-ExakitVsGuidePickerOk))
    if ($guidePicker) {
        $guideConnect = "" + (Invoke-ExakitVsGuidePicker)
        if (-not $guideConnect) { exit 0 }
        $RestArgs = @($guideConnect)
        # No longer a help page: a connect writes, as it does when typed.
        $script:ExakitReadOnlyHelp = $false
        try { New-Item -ItemType Directory -Force -Path $script:ExakitHome, $script:LogDir, $script:BinDir | Out-Null } catch { }
    } else {
        if ($Command -eq "connect" -and -not $helpJson -and (Get-Command Show-ExakitVsGuide -ErrorAction SilentlyContinue)) {
            $guideCode = Show-ExakitVsGuide -Connector (@($helpWords | Select-Object -Skip 1) -join ' ')
            exit $guideCode
        }
        Show-ExakitUsage -Topic ($helpWords -join ' ') -Json:$helpJson
        exit 0
    }
}

try {
    # Twin of _exakit_refuse_unknown_options: the ONE rule for options a command
    # does not take - exit 2, nothing runs. Commands with their own option
    # parser (sql, status, version, logs, autostart, data-load, mcp-setup,
    # mcp-status, uninstall) keep it; this covers the rest.
    function Assert-ExakitKnownOptions {
        param([string]$CommandName, [string[]]$Allowed, [string[]]$Arguments)
        foreach ($a in @($Arguments)) {
            if ("$a" -like "-*" -and ($Allowed -notcontains "$a")) {
                if ($Allowed.Count -gt 0) { $msg = "Unknown option '$a' for $CommandName (supported: $($Allowed -join ' '))." }
                else { $msg = "Unknown option '$a' for $CommandName (it takes none)." }
                # --json gets one object on stdout; everyone else gets the card.
                if ($script:ExakitRefusalJson) { Deny-ExakitInput $msg }
                Write-Host ""
                Write-Host "  [x] $msg"
                exit 2
            }
        }
    }
    # THE -File BINDER EATS LEADING-DASH ARGUMENTS, so `exakit --version` never
    # reached the arm written for it.
    #
    # The .cmd shim runs `powershell -File exakit.ps1 %*`, and that binder never
    # lets a "-"-prefixed token fill a positional parameter: `--version` lands
    # in $RestArgs while $Command keeps its "help" default, so the CLI printed
    # the help screen and exited 0. Two things wrong at once - --version is the
    # commonest way anything asks a CLI its version, and a script that asked got
    # a success code with the wrong output and no way to tell.
    #
    # Recovered here rather than in the shim: rewriting the shim to use
    # -Command would put every argument through a second round of cmd.exe and
    # PowerShell quoting, and `exakit sql "SELECT ..."` has to survive intact.
    #
    # `-v` cannot be recovered at all - that binder discards it before the
    # script runs, so it does not even appear in $RestArgs - which is why it is
    # no longer advertised on this side.
    if ($Command -eq "help" -and @($RestArgs).Count -gt 0 -and "$($RestArgs[0])".StartsWith("-")) {
        $leading = "$($RestArgs[0])"
        $rest = @($RestArgs | Select-Object -Skip 1)
        switch ($leading) {
            "--version" { $Command = "version"; $RestArgs = $rest }
            "--help"    { $Command = "help";    $RestArgs = $rest }
            "-h"        { $Command = "help";    $RestArgs = $rest }
            "-?"        { $Command = "help";    $RestArgs = $rest }
            # help's OWN options, left in $RestArgs for the help arm to read.
            #
            # This block cannot tell a $Command that defaulted to "help" from
            # one the user typed, so `exakit help --json` - the documented
            # agent contract, and what the bash CLI answers with a 37-command
            # document - arrived here as an unknown top-level option and was
            # refused outright. Same for --all, which every help screen
            # advertises. They are options of the command, not of the CLI.
            "--json"    { }
            "-j"        { }
            "--all"     { }
            "-a"        { }
            default {
                # An unknown COMMAND already exits 2 with the help screen; an
                # unknown leading OPTION used to exit 0 with it, which is the
                # one shape a caller cannot detect.
                Stop-ExakitBadOption "Unknown option '$leading' (there is no top-level option by that name). Run 'exakit help' for the command list, or 'exakit version' for versions."
            }
        }
    }
    switch ($Command) {
        "preflight"    {
            Assert-ExakitKnownOptions -CommandName "preflight" -Allowed @() -Arguments $RestArgs
            Test-PersonalRequirements -Preflight
        }
        "status"       {
            $statusJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            $statusUnknown = @($RestArgs | Where-Object { $_ -notin @("--json", "-j") })
            if ($statusUnknown.Count -gt 0) { Stop-ExakitBadOption "Unknown option '$($statusUnknown[0])' for status (supported: --json)." }
            Invoke-CmdStatus -Json:$statusJson
        }
        "version"      {
            $versionJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            $versionUnknown = @($RestArgs | Where-Object { $_ -notin @("--json", "-j") })
            if ($versionUnknown.Count -gt 0) { Stop-ExakitBadOption "Unknown option '$($versionUnknown[0])' for version (supported: --json)." }
            if ($versionJson) { $script:JsonOutput = $true }
            Invoke-CmdVersion -Json:$versionJson
        }
        # Reachable when the script is invoked directly (pwsh setup\exakit.ps1
        # --version) rather than through the shim; the block above covers the
        # shim's path. "-v" is deliberately absent: see that block.
        "--version"    { Invoke-CmdVersion }
        "update"        {
            # THE STAGED MAJOR-UPGRADE ROUTE IS NOT ON THIS PLATFORM, and the
            # generic refusal made that look like a typo. The shell CLI
            # implements --plan/--backup/--apply and its header advertised them
            # with no platform qualifier, so a Windows user meeting a Personal
            # MAJOR upgrade was pointed at a migration route and then told
            # "Unknown option '--plan'" - a blocked upgrade and nothing to do
            # about it. Naming the real route costs one arm and is the whole
            # difference between stuck and moving.
            foreach ($_upArg in @($RestArgs)) {
                if (@("--plan", "--backup", "--apply") -contains "$_upArg") {
                    Deny-ExakitInput ("$_upArg is part of the staged major-upgrade route, which the Windows CLI does not implement (it is macOS, Linux and WSL only). " +
                        "To take a major Exasol Personal upgrade here, re-run the installer: irm https://www.exasol.com/install/starter-kit.ps1 | iex")
                }
            }
            Assert-ExakitKnownOptions -CommandName "update" -Allowed @("--yes", "-y", "-Yes", "--json", "-j") -Arguments $RestArgs
            # -y/--yes/-Yes answers the runtime offer, and --json asks for one
            # object; neither may be mistaken for the target when it is the
            # only argument given.
            $updateYes = ($RestArgs -contains "-Yes" -or $RestArgs -contains "--yes" -or $RestArgs -contains "-y")
            $updateJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            $updateArgs = @($RestArgs | Where-Object { $_ -notin @("-Yes", "--yes", "-y", "--json", "-j") })
            # Every id, not the first (#47): `exakit update exapump dbt-exasol` updates both, as
            # `exakit marketplace` installs several. Twin of exakit_update.
            # No id at all is "everything" (the default target). An empty one is
            # handed on as it is, so Invoke-CmdUpdate refuses it rather than
            # reading it as everything.
            if ($updateArgs.Count -eq 0) {
                Invoke-CmdUpdate -AssumeYes $updateYes -Json $updateJson
            } else {
                Invoke-CmdUpdate -Target ("" + $updateArgs[0]) -More @($updateArgs | Select-Object -Skip 1) -AssumeYes $updateYes -Json $updateJson
            }
        }
        "info"         {
            Assert-ExakitKnownOptions -CommandName "info" -Allowed @("--json", "-j") -Arguments $RestArgs
            if ($RestArgs -contains "--json" -or $RestArgs -contains "-j") {
                $script:JsonOutput = $true
                Invoke-CmdInfoJson
            } else {
                # THE SAME EXIT CODE AS `info --json` FOR THE SAME MACHINE
                # STATE. AGENTS.md lists `exakit info` in its "Verify the
                # install" block, and the plain form answered 0 off a kit whose
                # database was not running while `info --json` answered 3 - so
                # an agent cross-checking two state queries got two verdicts for
                # one machine. Twin of cmd_info.
                if (-not (Test-Path $script:ManifestPath)) { Write-ExakitNotInstalledAnswer }
                Show-ExakitConnectionPanel
                # The --json form was reachable only from `exakit help`. The hint
                # lives here rather than in Show-ExakitConnectionPanel because the
                # install ends with that same panel, and someone finishing an
                # install is not looking for a JSON dump.
                Write-Host ""
                # Recorded, not exited: the update notice below still runs, the
                # way `_with_notice cmd_info` keeps it on the shell side.
                if ((Get-ExakitRuntimeStatus) -ne "running") { $script:PendingExitCode = 3 }
            }
        }
        "guide"        { Assert-ExakitKnownOptions -CommandName "guide" -Allowed @() -Arguments $RestArgs; Show-ExakitGuide }
        # The arguments travel on: the option guard lets a plain word through,
        # and dropping it here is how `exakit stop exasol-scheduler` ran the
        # bare form and stopped the database. Twin of the same arms in
        # setup/exakit; Invoke-CmdStart/Stop validate the id themselves.
        "start"        { Assert-ExakitKnownOptions -CommandName "start" -Allowed @() -Arguments $RestArgs; Invoke-CmdStart -Scope @($RestArgs) }
        "stop"         { Assert-ExakitKnownOptions -CommandName "stop" -Allowed @() -Arguments $RestArgs; Invoke-CmdStop -Scope @($RestArgs) }
        "connect" { Invoke-CmdConnect -Arguments @($RestArgs) }
        "source"  { Invoke-CmdSource -Arguments @($RestArgs) }
        "sql" {
            # A lone --help is unambiguous; a statement may contain the text.
            if (@($RestArgs).Count -eq 1 -and ($RestArgs[0] -eq "--help" -or $RestArgs[0] -eq "-h")) { Show-ExakitUsage -Topic "sql"; break }
            $sqlWrite = ($RestArgs -contains "--write" -or $RestArgs -contains "-Write")
            $sqlJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            $sqlBad = ""
            $sqlFile = ""
            $sqlRest = @()
            $expectFile = $false
            # Everything after a bare `--` is the statement, never a flag.
            $endOpts = $false
            foreach ($a in @($RestArgs)) {
                if ($expectFile) { $sqlFile = $a; $expectFile = $false; continue }
                if ($endOpts) { $sqlRest += $a; continue }
                # A STATEMENT WHOSE FIRST LINE IS AN SQL COMMENT IS SQL, NOT A
                # FLAG. "-- monthly revenue<newline>SELECT 1" was refused as
                # "Unknown option" with the whole statement echoed into the
                # option slot - and commented SQL is the normal shape of
                # anything an agent shows a user before running, and of anything
                # read out of the workflows folder. Options are single tokens:
                # one that carries a newline, or opens with the "-- " of a
                # comment, is the query. Twin of the same arms in cmd_sql.
                if ($a -like "-- *" -or $a -match "`n") { $sqlRest += $a; continue }
                if ($a -eq "--") { $endOpts = $true; continue }
                if ($a -in @("--write", "-Write", "--json", "-j")) { continue }
                if ($a -in @("--file", "-f", "-File")) { $expectFile = $true; continue }
                if ($a -like "--file=*") { $sqlFile = $a.Substring(7); continue }
                if ($a -like "--*") { $sqlBad = "Unknown option '$a' for sql (supported: --file <path>, --json, --write, --help). If that was your SQL, its first line is a '--' comment: put a space after the dashes, pass the statement after a bare '--', or save it and use exakit sql --file <path>."; break }
                $sqlRest += $a
            }
            if (-not $sqlBad -and $expectFile) { $sqlBad = "--file needs a path: exakit sql --file ~\.exasol-starter-kit\workflows\query.sql" }
            if (-not $sqlBad -and $sqlRest.Count -gt 1) { $sqlBad = "Pass ONE statement, quoted: exakit sql 'SELECT 1'" }
            if ($sqlBad) {
                if ($sqlJson) { [ordered]@{ ok = $false; error = $sqlBad; remedy = $null; rejected = $true } | ConvertTo-Json -Compress | Write-Output; exit 2 }
                Write-Host ""; Write-Host "  [x] $sqlBad"; exit 2
            }
            $sqlText = ""
            if ($sqlRest.Count -eq 1) { $sqlText = $sqlRest[0] }
            if (-not $sqlText -and -not $sqlFile -and [Console]::IsInputRedirected) {
                # The statement on stdin, as cmd_sql takes it. From Windows
                # PowerShell 5.1 this is the way to keep a double quote: 5.1
                # drops it from an ARGUMENT before exakit.cmd ever runs (WIN-05),
                # but a piped or redirected statement arrives as written. A BOM
                # the pipe adds is not part of the statement.
                $sqlText = ([Console]::In.ReadToEnd()).TrimStart([char]0xFEFF)
            }
            Invoke-CmdSql -Statement $sqlText -Write:$sqlWrite -File $sqlFile -Json:$sqlJson
        }
        "migrate" {
            # Its own option parser (values follow their flags), so the generic
            # unknown-option assertion does not apply. Twin of cmd_migrate.
            Invoke-CmdMigrate -Arguments @($RestArgs)
        }
        "tls-pin" {
            Assert-ExakitKnownOptions -CommandName "tls-pin" -Allowed @("--accept", "--yes", "-y", "--json", "-j") -Arguments $RestArgs
            $tlsJson = [bool]($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            if ($tlsJson) { $script:JsonOutput = $true }
            Invoke-CmdTlsPin -Accept:([bool]($RestArgs -contains "--accept")) `
                -Yes:([bool]($RestArgs -contains "--yes" -or $RestArgs -contains "-y")) -Json:$tlsJson
        }
        "repair-runtime" {
            Assert-ExakitKnownOptions -CommandName "repair-runtime" -Allowed @("--yes", "-y", "-Yes", "--json", "-j") -Arguments $RestArgs
            if ($RestArgs -contains "--json" -or $RestArgs -contains "-j") { $script:JsonOutput = $true }
            Invoke-CmdRepairRuntime `
                -Yes:([bool]($RestArgs -contains "--yes" -or $RestArgs -contains "-y" -or $RestArgs -contains "-Yes")) `
                -Json:([bool]($RestArgs -contains "--json" -or $RestArgs -contains "-j"))
        }
        "exasol"       { Invoke-CmdExasol -Arguments @($RestArgs) }
        "autostart"    { Invoke-CmdAutostart -Action (($RestArgs | Select-Object -First 1)) }
        "data-load"    { Invoke-CmdDataLoad -Arguments @($RestArgs) }
        "mcp-setup"    {
            # Options are refused, not ignored: `mcp-setup --clients x` used to run
            # the plain setup, say "already connected" and exit 0. Twin of cmd_mcp_setup.
            foreach ($a in @($RestArgs)) {
                if ("$a" -like "-*") { Write-Host ""; Write-Host "  [x] Unknown option '$a' for mcp-setup (it takes none; name clients with `$env:EXAKIT_MCP_CLIENTS = 'claude,codex'; exakit mcp-setup)."; exit 2 }
                Write-Host ""; Write-Host "  [x] mcp-setup takes no arguments; name clients with `$env:EXAKIT_MCP_CLIENTS = '$a'; exakit mcp-setup"; exit 2
            }
            Invoke-CmdMcpSetup
        }
        "mcp-doctor"   {
            # Diagnosis order: a stopped database is diagnosed as exactly that
            # (exit 3, remedy named) before anything that needs it runs - the
            # first downstream failure used to headline as a broken MCP user.
            # Parse BEFORE asserting: the assertion's own answer has to honour
            # --json and exit 4 rather than 1. Reversing these two lines is what
            # made `mcp-doctor --json` print nothing on an uninstalled machine.
            $doctorJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            Assert-ExakitKnownOptions -CommandName "mcp-doctor" -Allowed @("--json", "-j") -Arguments $RestArgs
            # Mid-install the runtime is not recorded yet, and this answered "not
            # installed", exit 4 - which sends an agent to start a SECOND install.
            # `status` knows the installing state; say the same thing here.
            $doctorStep = "$(Get-ExakitManifestValue 'install.current_step')"
            if ((Test-Path $script:ManifestPath) -and $doctorStep -ne "" -and (Test-ExakitInstallRunning)) {
                if ($doctorJson) {
                    # A RUNNABLE remedy; the sentence lives in remedy_hint.
                    [ordered]@{ installed = $true; status = "installing"; remedy = "exakit status --json"; remedy_hint = "the installer is still running (step: $doctorStep) - poll the remedy until status is running" } | ConvertTo-Json
                } else {
                    Info "The installer is still running (step: $doctorStep) - MCP diagnostics wait for it. Poll: exakit status"
                }
                exit 3
            }
            if (-not (Test-Path $script:ManifestPath)) {
                Write-ExakitNotInstalledAnswer -Json:$doctorJson
            }
            if (-not (Get-RuntimeType)) {
                # A manifest with no runtime is an INCOMPLETE install, not "not
                # installed". This arm used to answer installed: false / exit 4
                # for the exact machine state `status --json` calls installed:
                # true / exit 3 - so an agent cross-checking the two state
                # queries got opposite answers to "is the kit installed?".
                # Twin of the same arm in cmd_mcp_doctor.
                if ($doctorJson) {
                    [ordered]@{
                        installed = $true; status = "no database"; database = "not installed"
                        remedy = (Get-ExakitInstallCommand)
                        remedy_hint = "no runtime is recorded yet; the installer resumes at the unfinished step"
                    } | ConvertTo-Json
                } else {
                    Warn2 "No runtime is recorded in the manifest yet, so there is no database to diagnose against."
                    Info "Finish the install first: $(Get-ExakitInstallCommand)"
                }
                exit 3
            }
            # The kit's own database gone, another deployment in its place
            # (Get-ExakitPersonalDbState): nothing to diagnose, nothing
            # repaired on it. Twin of the same arm in cmd_mcp_doctor.
            $doctorKitDb = ""
            try { $doctorKitDb = "" + (Get-ExakitPersonalDbState) } catch { $doctorKitDb = "" }
            if ($doctorKitDb) {
                $doctorKitParts = @(($doctorKitDb + "||").Split("|"))
                if ($doctorJson) {
                    [ordered]@{
                        installed = $true; status = "no database"; database = "not installed"
                        remedy = (Get-ExakitInstallCommand)
                        remedy_hint = "the kit's own database was not found at $($doctorKitParts[1]), and the deployment at $($doctorKitParts[2]) is not the kit's, so no kit command acts on it. The installer asks which database to use"
                        runtime = [ordered]@{ state = "kit_database_missing"; found = $doctorKitParts[2] }
                    } | ConvertTo-Json
                } else {
                    [void](Test-ExakitKitDatabaseGuard)
                }
                exit 3
            }
            $doctorArgs = @($RestArgs | Where-Object { $_ -notin @("--json", "-j") })
            $doctorType = Get-RuntimeType
            $doctorUp = ($doctorType -eq "personal" -and (Get-PersonalStatus) -eq "running")
            if (-not $doctorUp -and (Test-ExakitMcpDoctorFailedRecordAnswers -RuntimeType $doctorType)) {
                $doctorStale = "Exasol marked this database as failed, but it is running. To clear that, run: exakit start (it restarts the database; your data is kept)."
                # --json keeps stdout one object: the warning goes to stderr
                # there, as the shell twin's warn() does everywhere.
                if ($doctorJson) { [Console]::Error.WriteLine("      ! $doctorStale"); Write-ExakitLog "WARN" $doctorStale }
                else { Warn2 $doctorStale }
                $doctorUp = $true
            }
            if (-not $doctorUp) {
                if ($doctorJson) {
                    # The same three keys every --json state answer carries.
                    # "stopped", matching status --json and the shell twin.
                    # INSTALLING AND INTERRUPTED as status says them (audit
                    # AGK-01). Twin of the same arms in cmd_mcp_doctor.
                    $doctorStep = "$(Get-ExakitManifestValue 'install.current_step')"
                    if ($doctorStep -ne "" -and (Test-ExakitInstallRunning)) {
                        [ordered]@{ installed = $true; status = "installing"; remedy = "exakit status --json"; database = "not running"
                                    remedy_hint = "the installer is still running - poll the remedy until status is running" } | ConvertTo-Json
                    } elseif ($doctorType -eq "personal" -and (Test-PersonalDeploymentWedged)) {
                        [ordered]@{ installed = $true; status = "interrupted"; remedy = "exakit repair-runtime"; database = "not running"
                                    remedy_hint = "this DESTROYS the database and its data - ask the user, then pass --yes" } | ConvertTo-Json
                    } else {
                        [ordered]@{ installed = $true; status = "stopped"; remedy = "exakit start"; database = "not running" } | ConvertTo-Json
                    }
                } else {
                    Warn2 "The database is not running - fix that first: exakit start"
                    Info "MCP diagnostics need a live database (the read-only user and its grants are checked against it)."
                }
                exit 3
            }
            if ($doctorJson) { $env:EXAKIT_MCP_RESULT_JSON = "1" }
            Invoke-CmdMcpOperation -Operation "doctor" -OpArgs $doctorArgs
        }
        "mcp-remove"   {
            # Twin of cmd_mcp_remove: the kit's managed entries out of the named
            # clients, and forgotten. The remedy doctor prints for a client that
            # is gone names this command.
            Assert-ExakitKnownOptions -CommandName "mcp-remove" -Allowed @() -Arguments $RestArgs
            if (@($RestArgs).Count -eq 0) { Write-Host ""; Write-Host "  [x] Name the client(s) to remove the kit's MCP entries from: exakit mcp-remove cursor (see: exakit mcp-status)"; exit 2 }
            if ($RestArgs -contains "all") { Write-Host ""; Write-Host "  [x] mcp-remove takes client names, not 'all' - the full removal is: exakit uninstall"; exit 2 }
            Invoke-CmdMcpOperation -Operation "uninstall" -OpArgs $RestArgs
        }
        "mcp-status"   {
            # The JSON form existed behind an env var the doctor sets for itself;
            # here "--json" was read as a client name.
            $mcpStatusJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j")
            $mcpStatusArgs = @($RestArgs | Where-Object { $_ -notin @("--json", "-j") })
            foreach ($a in $mcpStatusArgs) { if ($a -like "-*") { Stop-ExakitBadOption "Unknown option '$a' for mcp-status (supported: --json)." } }
            if ($mcpStatusJson) { $env:EXAKIT_MCP_RESULT_JSON = "1"; $script:JsonOutput = $true }
            Invoke-CmdMcpOperation -Operation "status" -OpArgs $mcpStatusArgs
        }
        "skills"       {
            Assert-ExakitKnownOptions -CommandName "skills" -Allowed @("--json", "-j") -Arguments $RestArgs
            if ($RestArgs -contains "--json" -or $RestArgs -contains "-j") {
                # Same reason as `info --json`: a trailing update notice would
                # stop the output being parseable JSON.
                $script:JsonOutput = $true
                Invoke-CmdSkills -Json
            } else {
                Invoke-CmdSkills
            }
        }
        "skills-install" { Assert-ExakitKnownOptions -CommandName "skills-install" -Allowed @() -Arguments $RestArgs; Invoke-CmdSkillsInstall }
        "marketplace"  { Invoke-CmdMarketplace -Arguments $RestArgs }
        "upgrade-kit2"  { Write-ExakitKit2NotAvailable -Command "exakit upgrade-kit2" }
        "rollback-kit2" { Write-ExakitKit2NotAvailable -Command "exakit rollback-kit2" }
        "uninstall"    {
            # EVERY OPTION IS CHECKED BEFORE ANYTHING IS REMOVED. This arm used to
            # read only the switches it knew and drop the rest, so a misspelt
            # `--dry-rnu` or another tool's `-WhatIf` ran the real, complete
            # uninstall with exit 0. Refused with exit 2 and nothing touched,
            # as cmd_uninstall (setup/exakit) refuses it.
            Assert-ExakitKnownOptions -CommandName "uninstall" -Allowed @("--yes", "-y", "-Yes", "--dry-run", "-n", "-DryRun") -Arguments $RestArgs
            # One optional positional: a marketplace add-on id for selective
            # removal; validated inside Invoke-CmdUninstall.
            $unIds = @($RestArgs | Where-Object { "$_" -notlike "-*" })
            if ($unIds.Count -gt 1) { Deny-ExakitInput "uninstall takes at most one add-on id." }
            $unAddon = "" + ($unIds | Select-Object -First 1)
            Invoke-CmdUninstall -Addon $unAddon -AssumeYes:($RestArgs -contains "-Yes" -or $RestArgs -contains "--yes" -or $RestArgs -contains "-y") -DryRun:($RestArgs -contains "-DryRun" -or $RestArgs -contains "--dry-run" -or $RestArgs -contains "-n") }
        "whats-new"    { Assert-ExakitKnownOptions -CommandName "whats-new" -Allowed @() -Arguments $RestArgs; Invoke-CmdWhatsNew -Version ($RestArgs | Select-Object -First 1) }
        "logs"         { Invoke-CmdLogs -LogArgs $RestArgs }
        "persona"      {
            if ($RestArgs.Count -gt 0 -and $RestArgs[0] -in @('add', 'apply')) {
                # Refused before anything is fetched: adding needs the kit's own
                # Python, and on a machine without it that is a download, so a
                # missing kit (4) and a persona that does not exist (2) are told
                # first, on whatever Python 3 is there.
                if (-not (Test-Path $script:ManifestPath)) { Assert-ExakitInstalled -Json:$script:ExakitRefusalJson }
                if ($RestArgs.Count -gt 1) {
                    $paId = ""
                    foreach ($paArg in @($RestArgs | Select-Object -Skip 1)) {
                        if ($paArg -in @('--yes', '-y')) { }
                        elseif ("$paArg".StartsWith('-')) { Deny-ExakitInput "Unknown option for persona add: $paArg (it asks nothing; --yes is accepted)" }
                        elseif ($paId) { Deny-ExakitInput "Name the personas once, joined by commas: exakit persona add $paId,$paArg" }
                        else { $paId = $paArg }
                    }
                    if ((Get-ExakitPersonaPython) -and -not (Get-ExakitPersona $paId)) { Deny-ExakitInput $script:ExakitPersonaProblem }
                }
            }
            # No id: the persona question, as the install asks it.
            if ($RestArgs.Count -eq 1 -and $RestArgs[0] -eq 'add') {
                Invoke-ExakitPersonaAddMenu -Cli $PSCommandPath
            } elseif ($RestArgs.Count -gt 0 -and $RestArgs[0] -in @('add', 'apply')) {
                Invoke-ExakitMarketplaceCli -Script persona_apply -CmdArgs (@($RestArgs) + @('--cli', $PSCommandPath, '--host', (Get-Process -Id $PID).Path))
            } else {
                Invoke-CmdPersona -CmdArgs $RestArgs
            }
        }
        "catalog"      {
            Assert-ExakitKnownOptions -CommandName "catalog" -Allowed @("--json", "-j") -Arguments $RestArgs
            $catJson = ($RestArgs -contains "--json" -or $RestArgs -contains "-j" -or $RestArgs -contains "-Json")
            $catSearch = @($RestArgs | Where-Object { $_ -notin @("--json", "-j", "-Json") }) | Select-Object -First 1
            Invoke-CmdCatalog -Search $catSearch -Json:$catJson
        }
        { $_ -in @("help", "-h", "--help") } {
            # Keep the complete command path, including unquoted child words.
            $helpTopic = (@($RestArgs | Where-Object { $_ -notlike '-*' }) -join ' ')
            Show-ExakitUsage -Topic $helpTopic `
                -All:($RestArgs -contains "--all" -or $RestArgs -contains "-a") `
                -Json:($RestArgs -contains "--json" -or $RestArgs -contains "-j")
        }
        default {
            # One object on stdout for a machine, and the whole usage screen
            # NOT dumped into the middle of it.
            if ($script:ExakitRefusalJson) {
                Deny-ExakitInput "Unknown command '$Command'." "exakit catalog --json"
            }
            Write-Host "exakit: unknown command '$Command'" -ForegroundColor Red
            Show-ExakitUsage
            exit 2
        }
    }
    # Only these commands carry the update notice. `version` and `update` render
    # version state themselves, uninstall is a farewell, and help/catalog are
    # reference screens that stay instant and
    # clean. A command that failed reaches the catch below instead, so the notice
    # never talks over an error - and $script:JsonOutput excludes `info --json`,
    # where a notice on stdout would stop the output being parseable JSON.
    if (-not $script:JsonOutput -and
        @("status", "info", "guide", "start", "stop", "data-load", "preflight",
          "skills", "skills-install", "marketplace", "autostart", "logs", "mcp-setup", "mcp-doctor",
          "mcp-status") -contains $Command) {
        Show-ExakitUpdateNotice
    }
    # A state query whose answer IS its exit code, set before the notice so the
    # notice still prints. `exakit info` is the one that uses it today.
    if ($script:PendingExitCode -ne 0) { exit $script:PendingExitCode }
} catch [ExakitFailException] {
    # Fail() already printed the error and the log path; just set the exit code.
    exit 1
} catch {
    # Input the loader refused (Stop-ExakitLocalFileRefused) already said why:
    # bad input, exit 2, as every refusal answers.
    if (Test-ExakitRefusal $_) { exit 2 }
    Write-Host "  x Unexpected error: $_" -ForegroundColor Red
    exit 1
}

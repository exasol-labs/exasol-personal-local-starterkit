# virtual-schemas.ps1 - `exakit connect` and `exakit source <action>`: query an
# external database from the local one through an Exasol virtual schema.
#
# Twin of virtual-schemas.sh. Dot-sourced by exakit.ps1 after
# exakit-common.ps1, runtime-personal.ps1 and pyexasol.ps1. The work is the
# shared Python engine in setup\virtual-schemas\engine, run with the kit's
# pyexasol interpreter; this file supplies the deployment, asks the questions,
# keeps secrets off the command line, and repairs what the engine reports but
# cannot fix from inside the database:
#
#   exit 20  Java in the database has no DNS resolver -> Repair-PersonalSlcDns, retry once
#            (Docker: the fix is in the image - one restart, then the retry)
#   exit 21  the Java language container is missing   -> `exasol slc install java`, retry once
#
# A person connecting at a console is not asked before either: picking the
# source was the permission, so the step is said and made
# (Test-ExakitVsInteractive). A script (--json, or no console) keeps its
# contract: --yes, else the exit code and its remedy.

# The one rule of Get-ExakitPersonalDbState (exakit-common.ps1). A caller
# that loaded this file without exakit-common.ps1 (a test of one function)
# gets a guard that lets everything through, as before the rule;
# exakit-common.ps1, loaded first or later, defines the real one.
# Assigned, not declared: a suite that loads this file's function
# definitions one by one must never take these for the real ones.
if (-not (Get-Command Test-ExakitKitDatabaseGuard -ErrorAction SilentlyContinue)) {
    ${function:Test-ExakitKitDatabaseGuard} = { param([switch]$Json) return $true }
}
if (-not (Get-Command Get-ExakitPersonalDbState -ErrorAction SilentlyContinue)) {
    ${function:Get-ExakitPersonalDbState} = { return "" }
}

function Get-ExakitVsDefs {
    $root = Get-ExakitRepoRoot
    if ($root) {
        $defs = Join-ExakitCorePath $root "setup" "virtual-schemas"
        if (Test-Path -LiteralPath (Join-Path $defs "catalog.json")) { return $defs }
    }
    $here = Join-Path (Split-Path -Parent $PSScriptRoot) "virtual-schemas"
    if (Test-Path -LiteralPath (Join-Path $here "catalog.json")) { return $here }
    return $null
}

# Show-ExakitVsGuide - `exakit connect <connector> --help` (and `exakit help
# <connector>`): the connector's guide, drawn by engine\guide.py from
# docs\virtual-schemas\<connector>.md, coloured here. Without a connector,
# every connector on one line each. -Exact returns 10 and prints nothing for a
# word that is no connector's id or alias, so the caller's own help answers
# it. No credential is read, so any python runs it when the kit's own is not
# installed yet. Returns the exit code. Twin of exakit_vs_guide.
function Show-ExakitVsGuide {
    param([string]$Connector = "", [switch]$Exact)
    $width = 80
    try { if ([Console]::WindowWidth -gt 0) { $width = [Console]::WindowWidth } } catch { }
    $raw = Get-ExakitVsGuideRaw -Connector $Connector -Width $width -Exact:$Exact
    if ($raw.Code -eq 97) {
        Write-Host "This kit copy has no setup\virtual-schemas. Update it: exakit update" -ForegroundColor Red
        return 2
    }
    if ($raw.Code -eq 98) {
        Write-Host "Python 3 is needed to show the connector guide." -ForegroundColor Red
        return 2
    }
    foreach ($line in @($raw.Lines)) { Write-Host (Format-ExakitVsGuideLine -Line $line) }
    return $raw.Code
}

# Get-ExakitVsGuideRaw -Connector -Width [-Exact] - guide.py's "<style>|<text>"
# lines and its exit code: @{ Code; Lines }. Code 97 without the definitions,
# 98 without a python (10 for both with -Exact). Twin of _exakit_vs_guide_raw.
function Get-ExakitVsGuideRaw {
    param([string]$Connector = "", [int]$Width = 80, [switch]$Exact)
    $defs = Get-ExakitVsDefs
    if (-not $defs) {
        if ($Exact) { return @{ Code = 10; Lines = @() } }
        return @{ Code = 97; Lines = @() }
    }
    $python = ""
    if (Get-Command Get-PyexasolVenvPython -ErrorAction SilentlyContinue) {
        $venv = "" + (Get-PyexasolVenvPython)
        if ($venv -and (Test-Path -LiteralPath $venv)) { $python = $venv }
    }
    if (-not $python -and (Get-Command Get-ExakitPersonaPython -ErrorAction SilentlyContinue)) { $python = "" + (Get-ExakitPersonaPython) }
    if (-not $python) {
        if ($Exact) { return @{ Code = 10; Lines = @() } }
        return @{ Code = 98; Lines = @() }
    }
    # -X utf8: the UTF-8 output -I still honours (see Invoke-ExakitVsEngine).
    $argv = @("-I", "-X", "utf8", (Join-ExakitCorePath $defs "engine" "guide.py"), "--defs", $defs, "--width", "$Width", "--shell", "powershell")
    if ($Exact) { $argv += "--exact" }
    # An empty value is never passed: 5.1 drops it.
    if ($Connector) { $argv += $Connector }
    $previous = $ErrorActionPreference
    $previousExecutable = $env:PYTHONEXECUTABLE
    $previousLauncher = $env:__PYVENV_LAUNCHER__
    try {
        $ErrorActionPreference = "Continue"
        Remove-Item Env:\PYTHONEXECUTABLE, Env:\__PYVENV_LAUNCHER__ -ErrorAction SilentlyContinue
        $lines = @(& $python @argv 2>$null)
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
        if ($null -ne $previousExecutable) { $env:PYTHONEXECUTABLE = $previousExecutable }
        if ($null -ne $previousLauncher) { $env:__PYVENV_LAUNCHER__ = $previousLauncher }
    }
    return @{ Code = $code; Lines = $lines }
}

# Format-ExakitVsGuideLine -Line [-Width] - one guide line coloured: "<style>|<text>",
# T title, F the Federation title (bold, accented), H heading, D dimmed, A a
# command. With -Width (the full-window reader's rows are one console row
# each) a longer line is never cut: it goes on over as many rows as it takes,
# returned as several strings. Twin of _exakit_vs_guide_paint.
function Format-ExakitVsGuideLine {
    param([string]$Line, [int]$Width = 0)
    $line = "" + $Line
    $style = ""
    $text = $line
    if ($line.Length -ge 2 -and $line[1] -eq '|') { $style = $line.Substring(0, 1); $text = $line.Substring(2) }
    $on = ""
    switch ($style) {
        "T" { $on = $script:UiBold }
        "F" { $on = $script:UiBold + $script:UiAccent }
        "H" { $on = $script:UiDim }
        "D" { $on = $script:UiDim }
        "A" { $on = $script:UiAccent }
    }
    $off = ""
    if ($on) { $off = $script:UiReset }
    $rows = @()
    if ($Width -gt 0) {
        while ($text.Length -gt $Width) {
            $rows += ("{0}{1}{2}" -f $on, $text.Substring(0, $Width), $off)
            $text = $text.Substring($Width)
        }
    }
    $rows += ("{0}{1}{2}" -f $on, $text, $off)
    if ($rows.Count -eq 1) { return $rows[0] }
    return $rows
}

# Get-ExakitVsGuideUrl -Lines - the guide's own page on GitHub, from its
# "Guide on GitHub" (or the list's "Full guides") line; "" without one.
# Twin of _exakit_vs_guide_url.
function Get-ExakitVsGuideUrl {
    param([string[]]$Lines = @())
    foreach ($l in @($Lines)) {
        $m = [regex]::Match(("" + $l), '^D\|(Guide on GitHub|  Full guides) +(https://\S+)')
        if ($m.Success) { return $m.Groups[2].Value }
    }
    return ""
}

# Get-ExakitVsGuideDoc -Connector - the guide's own file on this computer,
# docs\virtual-schemas\<id>.md (its README when the id has none), or "".
# Twin of _exakit_vs_guide_doc.
function Get-ExakitVsGuideDoc {
    param([string]$Connector)
    $defs = Get-ExakitVsDefs
    if (-not $defs) { return "" }
    $docs = Join-Path (Join-Path (Split-Path -Parent (Split-Path -Parent $defs)) "docs") "virtual-schemas"
    $one = Join-Path $docs ($Connector + ".md")
    if ($Connector -and (Test-Path -LiteralPath $one -PathType Leaf)) { return $one }
    $readme = Join-Path $docs "README.md"
    if (Test-Path -LiteralPath $readme -PathType Leaf) { return $readme }
    return ""
}

# Show-ExakitVsGuideScreen -Connector -Footer [-Keys] - one connector's guide
# (guide.py, as `exakit connect <id> --help` prints it) in the full-window
# reader (Show-ExakitPager): it disappears again, the screen under it as it
# was. o opens the guide's .md on this computer, g its page on GitHub; each
# says where it is when it cannot open it. Returns the key that closed it, ""
# when it cannot be shown. Twin of _exakit_vs_guide_screen.
function Show-ExakitVsGuideScreen {
    param([string]$Connector, [string]$Footer, [string]$Keys = "")
    $cols = 80; try { if ([Console]::WindowWidth -gt 0) { $cols = [Console]::WindowWidth } } catch { }
    if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
    $raw = Get-ExakitVsGuideRaw -Connector $Connector -Width $cols
    if ($raw.Code -ne 0) { return "" }
    $lines = @()
    foreach ($line in @($raw.Lines)) { $lines += @(Format-ExakitVsGuideLine -Line $line -Width ($cols - 1)) }
    return (Show-ExakitPager -Lines $lines -Footer $Footer -Keys $Keys -OpenPath (Get-ExakitVsGuideDoc -Connector $Connector) -OpenUrl (Get-ExakitVsGuideUrl -Lines @($raw.Lines)))
}

# Show-ExakitVsGuideBack -Connector - the guide from inside exakit connect (? in
# the menu or in a source's panel): Enter, q or Esc go back to where ? was
# pressed. Twin of _exakit_vs_guide_back.
function Show-ExakitVsGuideBack {
    param([string]$Connector)
    [void](Show-ExakitVsGuideScreen -Connector $Connector -Footer ("Enter/q back {0} o open offline guide {0} g open on GitHub" -f $script:UiMidDot))
}

# Get-ExakitVsGuideName -Connector - its name in the catalog (PostgreSQL), the
# id itself when the catalog does not say. Twin of _exakit_vs_guide_name.
function Get-ExakitVsGuideName {
    param([string]$Connector)
    $defs = Get-ExakitVsDefs
    if ($defs) {
        try {
            $doc = Get-Content -LiteralPath (Join-Path $defs "catalog.json") -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($e in @($doc.connectors)) { if (("" + $e.id) -eq $Connector -and $e.name) { return ("" + $e.name) } }
        } catch { }
    }
    return $Connector
}

# Test-ExakitVsGuidePickerOk - does `exakit connect --help` open the guide
# picker here? A person at a console: input and output not redirected, colour
# and glyphs on, not CI. Everything else (a pipe, --json, an agent) prints the
# list as it always has. Twin of exakit_vs_guide_picker_ok.
function Test-ExakitVsGuidePickerOk {
    if (-not $script:UiFancy) { return $false }
    if ($env:CI) { return $false }
    if (-not (Test-ExakitMenuConsole)) { return $false }
    try { if ([Console]::IsOutputRedirected) { return $false } } catch { return $false }
    if (-not (Get-ExakitVsDefs)) { return $false }
    return $true
}

# Invoke-ExakitVsGuidePicker - `exakit connect --help` at a console: the connect
# menu itself (Invoke-ExakitVsPick -Guides: the same keys and rows), titled
# "Connector guides"; each ticked connector's guide in turn in the full-window
# reader. Enter the next guide, o its full .md, c connect that source now, q
# (or Esc) done. Returns the connector c chose ("" for none), which the caller
# connects as `exakit connect <id>` does. Twin of exakit_vs_guide_picker.
function Invoke-ExakitVsGuidePicker {
    $picked = @(Invoke-ExakitVsPick -Guides)
    $count = $picked.Count
    for ($i = 0; $i -lt $count; $i++) {
        $id = "" + $picked[$i]
        $next = "Enter next guide"
        if ($i -eq $count - 1) { $next = "Enter done" }
        $d = $script:UiMidDot
        $foot = "{0} {1} o offline guide {1} g GitHub {1} c connect {2} now {1} q quit" -f $next, $d, (Get-ExakitVsGuideName -Connector $id)
        $key = Show-ExakitVsGuideScreen -Connector $id -Footer $foot -Keys "c"
        if ($key -eq "") { continue }
        if ($key -eq "c") { return $id }
        if ($key -ne "enter") { return "" }
    }
    return ""
}

# Test-ExakitVsAvailable - can a source be connected from here? Twin of
# exakit_vs_available: the definitions are present and the kit's pyexasol,
# which runs the engine, is installed.
function Test-ExakitVsAvailable {
    if (-not (Get-ExakitVsDefs)) { return $false }
    if (-not (Get-Command Get-PyexasolVenvPython -ErrorAction SilentlyContinue)) { return $false }
    return (Test-Path -LiteralPath (Get-PyexasolVenvPython))
}

# Get-ExakitVsUnavailableReason - why Test-ExakitVsAvailable said no, in the few
# words the data table's disabled row has room for (the whole label stays
# inside the name column of an 80-column table). Twin of
# exakit_vs_unavailable_reason.
function Get-ExakitVsUnavailableReason {
    if (-not (Get-ExakitVsDefs)) { return "unavailable" }
    return "no pyexasol"
}

# Get-ExakitVsCli - the kit's own command beside this library (setup\exakit.ps1).
# It loads THIS library (its lib\ comes first), so it is the same kit version as
# the installer that dot-sourced it, whatever the kit home holds yet. Twin of
# _exakit_vs_cli.
function Get-ExakitVsCli {
    $cli = Join-Path (Split-Path -Parent $PSScriptRoot) "exakit.ps1"
    if (Test-Path -LiteralPath $cli) { return $cli }
    return $null
}

# Ctrl+C while the wizard runs. The console sends it to every process attached
# to it: the wizard's child ends, and this PowerShell, on its own handler, would
# stop its pipeline as soon as the child returned - in the installer that is
# step 7, the closing panel and the summary of what did not finish, all lost,
# and Invoke-ExakitBestEffort cannot catch a stopped pipeline. While the child
# runs, a Console.CancelKeyPress handler (registered after PowerShell's own, so
# asked first) answers Cancel = true for this process only; the child still
# gets its Ctrl+C. C# 5 and ASCII, for Windows PowerShell 5.1's compiler.
$script:ExakitVsCtrlCSource = @"
using System;
public static class ExakitConnectCtrlC {
    private static ConsoleCancelEventHandler handler = null;
    public static bool Held { get { return handler != null; } }
    public static void Hold() {
        if (handler != null) { return; }
        handler = new ConsoleCancelEventHandler(OnCancel);
        Console.CancelKeyPress += handler;
    }
    public static void Release() {
        if (handler == null) { return; }
        Console.CancelKeyPress -= handler;
        handler = null;
    }
    private static void OnCancel(object sender, ConsoleCancelEventArgs e) {
        e.Cancel = true;
    }
}
"@

# Get-ExakitVsCtrlC - the helper type, compiled once per process; $null when it
# cannot be (the wizard then runs without it, as it did before).
function Get-ExakitVsCtrlC {
    $type = 'ExakitConnectCtrlC' -as [type]
    if ($type) { return $type }
    try {
        Add-Type -TypeDefinition $script:ExakitVsCtrlCSource -Language CSharp -ErrorAction Stop
    } catch {
        Write-ExakitLog "WARN" "Ctrl+C guard for exakit connect not available: $_"
        return $null
    }
    return ('ExakitConnectCtrlC' -as [type])
}

# Start-ExakitVsChild <cli> - the command beside this library, `connect`, on the
# PowerShell running this one, started straight on this console (nothing
# redirected) rather than through the pipeline: a caller that captures output -
# the installer's data step runs inside [void](...) - would redirect the
# child's output, and ui.ps1 then turns its menus off (IsOutputRedirected).
# Returns its exit code; throws when it cannot be started.
function Start-ExakitVsChild {
    param([Parameter(Mandatory)][string]$Cli)
    $exe = (Get-Process -Id $PID).Path
    if (-not $exe) { throw "the path of this PowerShell is not known" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$Cli`" connect"
    $psi.UseShellExecute = $false
    $child = [System.Diagnostics.Process]::Start($psi)
    $child.WaitForExit()
    return $child.ExitCode
}

# Invoke-ExakitVsConnectWizard - the data-load row: `exakit connect` asking for
# everything, the same as typed with no arguments. Always a child: the command
# exits when it is done, and the installer does not have Invoke-CmdConnect at
# all. Ctrl+C ends the child only (see above). Never throws: a child that
# cannot be started is a connect that did not finish (exit 1). Returns the
# child's exit code - -1073741510 (0xC000013A) when Ctrl+C ended it, which
# Test-ExakitConnectCancelled reads as a cancel. Twin of
# exakit_vs_connect_wizard.
function Invoke-ExakitVsConnectWizard {
    $cli = Get-ExakitVsCli
    if (-not $cli) {
        Warn2 "This kit copy has no exakit command beside its library."
        return 2
    }
    $guard = Get-ExakitVsCtrlC
    try {
        if ($guard) { $guard::Hold() }
        return [int](Start-ExakitVsChild -Cli $cli)
    } catch {
        Write-ExakitLog "WARN" "exakit connect could not be started: $_"
        return 1
    } finally {
        if ($guard) { $guard::Release() }
    }
}

# Invoke-ExakitVsEngine - the engine with this installation's context. The
# secret, when there is one, goes to its stdin base64-encoded (and
# --secret-stdin becomes --secret-stdin-base64): Windows PowerShell 5.1
# re-encodes what it pipes to a native program - measured on CI, a
# byte-order mark added and every non-ASCII character turned into '?' even
# with $OutputEncoding set to UTF-8 - and plain ASCII survives every code
# page. Returns @{ Code; Lines }. Every engine run (catalog, resolve, inputs,
# field, paste, plan, connect, the source commands, the terminal form) comes
# through here. Python runs isolated (-I), which ignores every PYTHON*
# variable (PYTHONPATH, PYTHONHOME, PYTHONSTARTUP, ...), the user's
# site-packages and the script's own folder. It does NOT stop a macOS
# framework build taking its program path from PYTHONEXECUTABLE (or
# __PYVENV_LAUNCHER__), which decides sys.prefix - another venv's
# site-packages and its .pth files - so both are taken out of the child's
# environment for the run. cli.py puts its own folder on sys.path. Twin of
# exakit_vs_engine and _exakit_vs_python.
function Invoke-ExakitVsEngine {
    param([string[]]$Arguments = @(), [string]$Secret = "", [string]$StorageSecret = "")
    # Asked for JSON, the bridge's own failures come in the engine's shape too.
    $asJson = @($Arguments) -contains "--json"
    $defs = Get-ExakitVsDefs
    if (-not $defs) {
        if ($asJson) { return [pscustomobject]@{ Code = 2; Lines = @(New-ExakitVsFailureJson -Kind "setup" -Problem "this kit copy has no setup\virtual-schemas" -Remedy "update the kit: exakit update" -Command "exakit update") } }
        return [pscustomobject]@{ Code = 2; Lines = @("FAIL This kit copy has no setup\virtual-schemas. Update it: exakit update") }
    }
    $python = Get-PyexasolVenvPython
    if (-not (Test-Path -LiteralPath $python)) {
        if ($asJson) { return [pscustomobject]@{ Code = 2; Lines = @(New-ExakitVsFailureJson -Kind "setup" -Problem "virtual schemas run with the kit's pyexasol, which is not installed" -Remedy "repair it: exakit update pyexasol" -Command "exakit update pyexasol") } }
        return [pscustomobject]@{ Code = 2; Lines = @("FAIL Virtual schemas run with the kit's pyexasol, which is not installed. Repair it: exakit update pyexasol") }
    }
    # -X utf8 is the one setting -I still honours that makes the engine
    # write UTF-8 into the pipe PowerShell reads (the console decodes UTF-8,
    # Initialize-ExakitConsole): left in the ANSI code page (cp1252) a line
    # with a character outside it ends the run in UnicodeEncodeError, and
    # PYTHONUTF8/PYTHONIOENCODING never reach an isolated child.
    $argv = @("-I", "-X", "utf8", (Join-ExakitCorePath $defs "engine" "cli.py"), "--defs", $defs, "--kit-home", $script:ExakitHome)
    # An empty value is never passed: 5.1 drops it and the option before it
    # would swallow the next one.
    foreach ($pair in @(@("--deployment-dir", "runtime.deployment_dir"), @("--dsn", "runtime.dsn"),
                        @("--user", "runtime.user"), @("--password-file", "runtime.password_file"))) {
        $value = "" + (Get-ExakitManifestValue $pair[1])
        # Followed to where launcher 2.5.0 moved it: the bucket files are in there.
        # Guarded as mcp.ps1 guards Update-PersonalDeployDir: the resolver lives in
        # exakit-common.ps1, which a caller that loads this file alone has not loaded.
        if ($value -and $pair[0] -eq "--deployment-dir" -and (Get-Command Resolve-PersonalDeployDir -ErrorAction SilentlyContinue)) {
            $value = (Resolve-PersonalDeployDir -Path $value -Recorded).Dir
        }
        if ($value) { $argv += @($pair[0], $value) }
    }
    # Two secrets (a lakehouse catalog login and storage keys): one pipe,
    # base64 "." base64 (--secret-pair-base64), as the bash bridge sends them.
    if ($Secret -and $StorageSecret) {
        $argv += @($Arguments | ForEach-Object { if ($_ -eq "--secret-stdin") { "--secret-pair-base64" } else { $_ } })
    } elseif ($Secret) {
        $argv += @($Arguments | ForEach-Object { if ($_ -eq "--secret-stdin") { "--secret-stdin-base64" } else { $_ } })
    } else {
        $argv += $Arguments
    }
    # Today's log exists and is owner-only BEFORE the engine writes a line to
    # it: content written under the inherited ACL would stay readable to
    # others if the run were stopped (Ctrl+C) before the step after it.
    Protect-ExakitVsLog -Today
    try { $errFile = [System.IO.Path]::GetTempFileName() }
    catch {
        if (-not $asJson) { throw }
        return [pscustomobject]@{ Code = 1; Lines = @(New-ExakitVsFailureJson -Kind "setup" -Problem "could not create a temporary file" -Remedy "check that the temporary folder exists, is writable and has space, then run the same command again") }
    }
    $previous = $ErrorActionPreference
    $previousEncoding = $OutputEncoding
    $previousExecutable = $env:PYTHONEXECUTABLE
    $previousLauncher = $env:__PYVENV_LAUNCHER__
    $previousEngine = $env:EXAKIT_PERSONAL_ENGINE
    $previousQuote = $env:EXAKIT_VS_QUOTE
    # This run's engine choice, where Get-PersonalSlcDnsEngine falls back to
    # it, so the engine (plan.py recorded_engine) falls back the same way.
    $runEngine = "" + (Get-Variable -Name PersonalEngine -Scope Script -ValueOnly -ErrorAction SilentlyContinue)
    try {
        $ErrorActionPreference = "Continue"
        Remove-Item Env:\PYTHONEXECUTABLE, Env:\__PYVENV_LAUNCHER__, Env:\EXAKIT_PERSONAL_ENGINE -ErrorAction SilentlyContinue
        if ($runEngine) { $env:EXAKIT_PERSONAL_ENGINE = $runEngine }
        # A command the engine names is run from this shell: quoted for it.
        $env:EXAKIT_VS_QUOTE = "powershell"
        if ($Secret) {
            $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
            $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Secret))
            if ($StorageSecret) { $encoded = $encoded + "." + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($StorageSecret)) }
            $lines = @($encoded | & $python @argv 2> $errFile)
            $encoded = $null
        } else {
            $lines = @(& $python @argv 2> $errFile)
        }
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
        $OutputEncoding = $previousEncoding
        if ($null -ne $previousExecutable) { $env:PYTHONEXECUTABLE = $previousExecutable }
        if ($null -ne $previousLauncher) { $env:__PYVENV_LAUNCHER__ = $previousLauncher }
        Remove-Item Env:\EXAKIT_PERSONAL_ENGINE, Env:\EXAKIT_VS_QUOTE -ErrorAction SilentlyContinue
        if ($null -ne $previousEngine) { $env:EXAKIT_PERSONAL_ENGINE = $previousEngine }
        if ($null -ne $previousQuote) { $env:EXAKIT_VS_QUOTE = $previousQuote }
    }
    foreach ($line in @(Get-Content -LiteralPath $errFile -ErrorAction SilentlyContinue)) {
        if ("$line".Trim()) { Write-ExakitLog "VS" "$line" }
    }
    Remove-Item -Force -LiteralPath $errFile -ErrorAction SilentlyContinue
    # Again after it: a run that crossed midnight wrote a new day's file.
    Protect-ExakitVsLog
    return [pscustomobject]@{ Code = $code; Lines = @($lines | ForEach-Object { "$_" }) }
}

# Get-ExakitVsLogFolder - the kit's log folder, where the engine writes its
# day log (--kit-home + logs, as engine/cli.py names it); "" when unknown.
function Get-ExakitVsLogFolder {
    $folder = $script:LogDir
    if (-not $folder -and $script:ExakitHome) { $folder = Join-Path $script:ExakitHome "logs" }
    if (-not $folder) { return "" }
    return $folder
}

# Protect-ExakitVsLog [-Today] - the engine's day log owner-only. The engine
# creates it mode 600 on macOS and Linux; on Windows that is the file's ACL,
# which this side sets, as it does for the install log (Initialize-ExakitLogging).
# -Today creates today's file first, so the ACL is on it before the engine
# writes; without it, the newest file is protected.
function Protect-ExakitVsLog {
    param([switch]$Today)
    if (-not (Get-Command Protect-ExakitFile -ErrorAction SilentlyContinue)) { return }
    $path = ""
    if ($Today) {
        $folder = Get-ExakitVsLogFolder
        if (-not $folder) { return }
        # The local Gregorian date in digits, as the engine names the file
        # (vslog.day_name): the invariant culture, since th-TH or ar-SA would
        # format another calendar's year and make ready a file nobody writes.
        $path = Join-Path $folder ("virtual-schemas-{0}.log" -f (Get-Date).ToString("yyyyMMdd", [Globalization.CultureInfo]::InvariantCulture))
        try {
            if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Force -Path $folder | Out-Null }
            if (-not (Test-Path -LiteralPath $path)) { New-Item -ItemType File -Path $path | Out-Null }
        } catch { return }
    } else {
        $path = Get-ExakitVsLogPath
    }
    if ($path) { try { Protect-ExakitFile $path } catch { } }
}

# Get-ExakitVsLogPath - the engine's day log (virtual-schemas-YYYYMMDD.log in
# the kit's log folder, written by engine/vslog.py: every statement it sent
# and every event, secrets redacted), the newest one; "" when there is none.
# Twin of exakit_vs_log_path.
function Get-ExakitVsLogPath {
    $folder = Get-ExakitVsLogFolder
    if (-not $folder) { return "" }
    $newest = Get-ChildItem -LiteralPath $folder -Filter "virtual-schemas-*.log" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($newest) { return $newest.FullName }
    return ""
}

# Get-ExakitVsLogMark - what that log is now (path:size), so the end of the
# command can tell whether this run wrote to it: a lookup or a refusal the
# engine never logged points at no log. Twin of _exakit_vs_log_mark.
function Get-ExakitVsLogMark {
    $path = Get-ExakitVsLogPath
    if (-not $path) { return "" }
    $size = 0
    try { $size = (Get-Item -LiteralPath $path -ErrorAction Stop).Length } catch { }
    return ("{0}:{1}" -f $path, $size)
}

# Exit-ExakitVs - end a connect or source command. A failure (not 5, a
# question not confirmed or a gated source) that the engine logged names the
# log once, so the statements it sent are one command away; with --json on
# stderr, which no parser reads. An empty file (made ready by
# Protect-ExakitVsLog for a command the engine does not log) names nothing.
# Twin of _exakit_vs_exit.
function Exit-ExakitVs {
    param([int]$Code)
    if ($Code -ne 0 -and $Code -ne 5) {
        $mark = Get-ExakitVsLogMark
        if ($mark -and $mark -ne $script:ExakitVsLogMark -and -not $mark.EndsWith(":0")) {
            $line = "Log (every SQL statement, secrets redacted): " + (Get-ExakitVsLogPath)
            if ($script:ExakitVsJson) { [Console]::Error.WriteLine($line) } else { Info $line }
        }
    }
    exit $Code
}

# New-ExakitVsFailureJson - the engine's failure shape (cli.py) for what the
# bridge refuses or cannot run itself, so --json is one object of one shape
# whoever said no: what happened, its class, the fix in words, the one exakit
# command that is the fix or null; rejected and public_ip as the other
# refusals and plan/connect carry them. Twin of _exakit_vs_json_failure.
function New-ExakitVsFailureJson {
    param([string]$Kind, [string]$Problem, [string]$Remedy, [string]$Command = "")
    $cmd = $null
    if ($Command) { $cmd = $Command }
    $payload = [ordered]@{ ok = $false; error = $Problem; kind = $Kind; remedy = $Remedy; command = $cmd; rejected = $true; public_ip = $null }
    return ($payload | ConvertTo-Json -Depth 4)
}

# Deny-ExakitVsInput - the bridge says no before the engine runs: the message
# as Deny-ExakitInput says it (exit 2), with --json the failure object instead.
# Twin of _exakit_vs_refuse.
function Deny-ExakitVsInput {
    param([string]$Message, [string]$Problem, [string]$Remedy, [string]$Command = "")
    if ($script:ExakitVsJson) {
        if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "REJECT" $Message }
        Write-Output (New-ExakitVsFailureJson -Kind "input" -Problem $Problem -Remedy $Remedy -Command $Command)
        exit 2
    }
    Deny-ExakitInput $Message
}

# Assert-ExakitVsKitDatabase -Json:<bool> - a source is made, checked or
# changed only in the kit's own database. With the kit's own gone and the
# user's deployment in its place (Get-ExakitPersonalDbState), refused before
# anything runs: exit 22 and kind unreachable_db, the remedy naming the
# installer. Twin of _exakit_vs_kit_database.
function Assert-ExakitVsKitDatabase {
    param([bool]$Json = $false)
    $state = ""
    try { $state = "" + (Get-ExakitPersonalDbState) } catch { $state = "" }
    if (-not $state) { return }
    if ($Json) {
        $parts = @($state.Split("|"))
        if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "REJECT" "the kit's own database was not found at $($parts[1])" }
        Write-Output (New-ExakitVsFailureJson -Kind "unreachable_db" `
            -Problem "the kit's own database was not found at $($parts[1]), and the deployment at $($parts[2]) is not the kit's" `
            -Remedy "re-run the installer, which asks which database to use: $(Get-ExakitInstallCommand)")
        exit 22
    }
    [void](Test-ExakitKitDatabaseGuard)
    exit 22
}

# Deny-ExakitVsCredentialArgument - a credential given as an option on the
# command line (--password=..., --passwd ..., --secret..., --token...):
# refused without repeating any of it, since every local user can read a
# process's arguments. Twin of _exakit_vs_credential_argument.
function Deny-ExakitVsCredentialArgument {
    Deny-ExakitVsInput "A credential is never taken as an argument (other users can read the process list). Use the hidden prompt, --password-file, or --password-stdin." "a credential was given as an argument, where other users can read it in the process list" "pipe it in with --password-stdin or give it with --password-file <file>"
}

# Invoke-ExakitVsAside - a step of the bridge's own (a DNS repair, a language
# container install) whose lines are for a person: on the console as always,
# with --json on stderr, where no parser reads them. Returns the step's answer.
function Invoke-ExakitVsAside {
    param([scriptblock]$Step)
    if (-not $script:ExakitVsJson) { return (& $Step) }
    $answer = $null
    & $Step 6>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.InformationRecord]) { [Console]::Error.WriteLine("$_") }
        else { $answer = $_ }
    }
    return $answer
}

# Show-ExakitVsLines - the engine's event lines in the kit's own marks; the
# RESULT object is returned, parsed, or $null.
function Show-ExakitVsLines {
    param([string[]]$Lines = @())
    $result = $null
    foreach ($line in $Lines) {
        if ($line -like "OK *") { Ok $line.Substring(3) }
        elseif ($line -like "INFO *") { Info $line.Substring(5) }
        elseif ($line -like "WARN *") { Warn2 $line.Substring(5) }
        elseif ($line -like "FAIL *") { Write-Host ("  {0} {1}" -f $script:UiCross, $line.Substring(5)) -ForegroundColor Red; Write-ExakitLog "ERROR" $line.Substring(5) }
        elseif ($line -like "RESULT *") { try { $result = $line.Substring(7) | ConvertFrom-Json } catch { } }
        elseif ("$line".Trim()) { Write-Host $line }
    }
    return $result
}

# ConvertFrom-ExakitVsSecretBytes - a credential's bytes as text: UTF-16
# little or big endian by its byte-order mark, else UTF-8 with or without
# one, and no NUL anywhere; one trailing line ending (CRLF or LF) dropped, as
# the shell's reader does (the engine drops any others). $null when the bytes
# are not such text: a credential read in the wrong code page is another
# credential, so it is refused, never guessed. The engine and the shell read
# by the same rules (engine/cli.py decode_secret, _exakit_vs_secret_text);
# NUL is refused on all three because a shell variable drops it without a
# word. Get-Content without an encoding read a BOM-less UTF-8 file in the
# ANSI code page on Windows PowerShell 5.1, and a non-ASCII password became
# another one.
function ConvertFrom-ExakitVsSecretBytes {
    param([byte[]]$Bytes = @())
    $n = $Bytes.Length
    $skip = 0
    # Decoded without throwing (a caught decode error keeps a byte of the
    # credential in $Error: "Unable to translate bytes [E4]"), then encoded
    # back: an invalid byte became U+FFFD, which does not encode to what was read.
    $encoding = New-Object System.Text.UTF8Encoding($false, $false)
    if ($n -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) {
        $encoding = New-Object System.Text.UnicodeEncoding($false, $false, $false); $skip = 2
    } elseif ($n -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) {
        $encoding = New-Object System.Text.UnicodeEncoding($true, $false, $false); $skip = 2
    } elseif ($n -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        $skip = 3
    }
    $text = $encoding.GetString($Bytes, $skip, $n - $skip)
    $back = $encoding.GetBytes($text)
    $same = ($back.Length -eq ($n - $skip))
    for ($i = 0; $same -and $i -lt $back.Length; $i++) { if ($back[$i] -ne $Bytes[$skip + $i]) { $same = $false } }
    [Array]::Clear($back, 0, $back.Length)
    if (-not $same -or $text.IndexOf([char]0) -ge 0) { return $null }
    # Ordinal: a culture comparison ignores a soft hyphen after the newline
    # and would cut that instead.
    if ($text.EndsWith("`r`n", [StringComparison]::Ordinal)) { $text = $text.Substring(0, $text.Length - 2) }
    elseif ($text.EndsWith("`n", [StringComparison]::Ordinal)) { $text = $text.Substring(0, $text.Length - 1) }
    return $text
}

# Get-ExakitVsSecretFileBytes - a credential file's bytes, read whole: a
# stream, not a length, so a pipe given as the file is read too (once - it
# cannot be opened again). $null when it is not there or cannot be read.
function Get-ExakitVsSecretFileBytes {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        # The full path: .NET resolves a relative one against the process's
        # folder, not PowerShell's current location.
        $stream = [System.IO.File]::OpenRead((Get-Item -LiteralPath $Path -ErrorAction Stop).FullName)
        $buffer = New-Object System.IO.MemoryStream
        try { $stream.CopyTo($buffer) } finally { $stream.Dispose() }
        # The comma keeps an empty file's empty array from unrolling to $null.
        return ,$buffer.ToArray()
    } catch { return $null }
}

# Get-ExakitVsSecretFileText - a credential file's text
# (ConvertFrom-ExakitVsSecretBytes); $null when it cannot be read, or is
# neither UTF-8 nor UTF-16 text.
function Get-ExakitVsSecretFileText {
    param([string]$Path)
    $bytes = Get-ExakitVsSecretFileBytes -Path $Path
    if ($null -eq $bytes) { return $null }
    return (ConvertFrom-ExakitVsSecretBytes -Bytes $bytes)
}

# Read-ExakitVsSecretFile - the file's text, or the refusal (exit 2; with
# --json the one object) saying which: it cannot be read (a missing file is
# the same refusal), or it is not text this side reads.
function Read-ExakitVsSecretFile {
    param([string]$Path)
    $bytes = Get-ExakitVsSecretFileBytes -Path $Path
    if ($null -eq $bytes) { Deny-ExakitVsInput "Cannot read $Path" "cannot read $Path" "give a file this user can read with --password-file" }
    $text = ConvertFrom-ExakitVsSecretBytes -Bytes $bytes
    if ($null -eq $text) { Deny-ExakitVsInput "The credential in $Path is not UTF-8 or UTF-16 text (another encoding, or a NUL byte): save it as UTF-8 (UTF-16 needs its byte-order mark)." "the credential is not UTF-8 or UTF-16 text" "save the file as UTF-8 (UTF-16 needs its byte-order mark), then run the same command again" }
    return $text
}

# Test-ExakitVsMsysPtyName <name> - is this pipe a Git Bash / MSYS2 / Cygwin
# terminal (\msys-<hex>-pty<n>-from-master, or cygwin-)?
function Test-ExakitVsMsysPtyName {
    param([string]$Name)
    return ($Name -match '^\\(msys|cygwin)-[0-9a-fA-F]+-pty[0-9]+-(from|to)-master')
}

# Get-ExakitVsStdinPipeName - the name of the pipe behind standard input on
# Windows, "" elsewhere or when there is none: GetFileInformationByHandleEx
# (FileNameInfo), as Git for Windows and go-isatty tell a mintty terminal
# from a pipe.
function Get-ExakitVsStdinPipeName {
    if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) { return "" }
    try {
        if (-not ("ExakitVsStdinName" -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ExakitVsStdinName {
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int which);
    [DllImport("kernel32.dll")] static extern bool GetFileInformationByHandleEx(IntPtr handle, int infoClass, IntPtr info, int size);
    public static string Get() {
        int size = 4 + 2 * 1024;
        IntPtr info = Marshal.AllocHGlobal(size);
        try {
            if (!GetFileInformationByHandleEx(GetStdHandle(-10), 2, info, size)) { return ""; }
            int length = Marshal.ReadInt32(info);
            if (length <= 0 || length > size - 4) { return ""; }
            return Marshal.PtrToStringUni(new IntPtr(info.ToInt64() + 4), length / 2);
        } finally { Marshal.FreeHGlobal(info); }
    }
}
'@
        }
        return [ExakitVsStdinName]::Get()
    } catch { return "" }
}

# Test-ExakitVsStdinTerminal - is a person's terminal on standard input? The
# console (nothing piped or redirected into it), or Git Bash's mintty, which
# hands a Windows program its terminal as a named pipe: "redirected", yet
# what is typed there echoes and nothing ever ends it.
function Test-ExakitVsStdinTerminal {
    if (-not [Console]::IsInputRedirected) { return $true }
    return (Test-ExakitVsMsysPtyName (Get-ExakitVsStdinPipeName))
}

# Read-ExakitVsStdinSecret - --password-stdin: ALL of standard input (a JSON
# key file has line breaks), decoded and trimmed as a --password-file is
# (ConvertFrom-ExakitVsSecretBytes). Its bytes, not [Console]::In, which
# decodes in the console's input code page and turns a UTF-8 credential's
# non-ASCII characters into others. Refuses (exit 2; with --json the one
# object) a console on stdin - the flag means a pipe or a file - and nothing
# read. It reaches the engine as every secret does: base64 on its stdin.
# Never echoed, logged or passed as an argument. Twin of _exakit_vs_stdin_secret.
function Read-ExakitVsStdinSecret {
    if (Test-ExakitVsStdinTerminal) {
        # Not a PowerShell pipe as the way out: Windows PowerShell 5.1 pipes only ASCII to a command.
        Deny-ExakitVsInput '--password-stdin reads the credential from standard input, which is a terminal here: give it with --password-file <file>, or redirect the file in cmd.exe (cmd /c "exakit ... --password-stdin < key.json"), or leave --password-stdin out to be asked.' "--password-stdin was given, but standard input is a terminal" "give it with --password-file <file>, or redirect a file into the command from cmd.exe (exakit ... --password-stdin < key.json)"
    }
    $buffer = New-Object System.IO.MemoryStream
    $stdin = [Console]::OpenStandardInput()
    try { $stdin.CopyTo($buffer) } finally { $stdin.Dispose() }
    $bytes = $buffer.ToArray()
    $buffer.Dispose()
    # A .NET Framework caller under code page 65001 (Windows PowerShell 5.1's
    # Process.StandardInput) writes a UTF-8 BOM before what it was given: a UTF-16
    # secret then arrives as EF BB BF FF FE ... The UTF-8 mark is not the secret's.
    if ($bytes.Length -ge 5 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF -and
        (($bytes[3] -eq 0xFF -and $bytes[4] -eq 0xFE) -or ($bytes[3] -eq 0xFE -and $bytes[4] -eq 0xFF))) {
        $bytes = $bytes[3..($bytes.Length - 1)]
    }
    $text = ConvertFrom-ExakitVsSecretBytes -Bytes ([byte[]]$bytes)
    if ($null -eq $text) { Deny-ExakitVsInput "--password-stdin: the credential on standard input is not UTF-8 or UTF-16 text (another encoding, or a NUL byte)." "the credential is not UTF-8 or UTF-16 text" "send it as UTF-8 (UTF-16 needs its byte-order mark), or give it with --password-file <file>" }
    if (-not $text) { Deny-ExakitVsInput "--password-stdin read nothing: standard input was empty." "--password-stdin was given, but standard input was empty" "pipe the credential into the command and close the pipe once it is written, or give it with --password-file <file>" }
    return $text
}

function Read-ExakitVsSecret {
    param([string]$Label, [string]$PasswordFile = "", [string]$Kind = "secret")
    if ($PasswordFile) { return (Read-ExakitVsSecretFile -Path $PasswordFile) }
    # --json never prompts: without --password-file there is no credential.
    if ($script:ExakitVsJson) { return "" }
    if (-not (Test-ExakitInteractive)) { Deny-ExakitInput "No $Label was given: use --password-file (a credential is never taken as an argument)." }
    if ($Kind -eq "secret-file") {
        # A key file is asked for by its path - nobody pastes a JSON key into a hidden prompt.
        $path = Read-ExakitPrompt "$Label - path to the file" ""
        if ($path -like "~*") { $path = $HOME + $path.Substring(1) }
        if (-not $path -or -not (Test-Path -LiteralPath $path)) { Deny-ExakitInput "Cannot read $path" }
        return (Read-ExakitVsSecretFile -Path $path)
    }
    return (Read-ExakitVsHidden $Label)
}

# Read-ExakitVsHidden - one line from the console, never echoed: the
# credential, and the connection string (it often holds one). The prompt ends
# in its note, "(input hidden)" unless the caller says another. A key that
# sends an escape sequence (an arrow, Delete) is no character here: the host's
# secure read takes none. Twin of exakit_read_hidden.
# Read-ExakitVsStorageSecret <label> <file> - the second secret of a lakehouse
# combination with two (a catalog login and storage keys): from
# --storage-secret-file, else asked hidden at a console; "" when neither can
# give it (--json, no console), which the caller refuses. Never from stdin:
# that carries the first one. Twin of _exakit_vs_read_storage.
function Read-ExakitVsStorageSecret {
    param([string]$Label, [string]$File = "")
    if ($File) { return (Read-ExakitVsSecretFile -Path $File) }
    if ($script:ExakitVsJson) { return "" }
    if (-not (Test-ExakitInteractive)) { return "" }
    return (Read-ExakitVsSecret -Label $Label)
}

# Get-ExakitVsSecretLabels <connector> <sets> [<name>] - @{ Credential; Storage }:
# the labels of the secrets of the combination the --set pairs so far choose
# (engine inputs), the settings source <name> was connected with standing
# where no --set gives them; Storage "" with one secret. Twin of _exakit_vs_secret_labels.
function Get-ExakitVsSecretLabels {
    param([string]$Connector, [string[]]$Sets = @(), [string]$Name = "")
    $out = @{ Credential = ""; Storage = "" }
    $named = @()
    if ($Name) { $named = @("--name=$Name") }
    $run = Invoke-ExakitVsEngine -Arguments (@("inputs", $Connector) + $named + @($Sets))
    if ($run.Code -ne 0) { return $out }
    $line = @($run.Lines) | Where-Object { "$_" -like "RESULT *" } | Select-Object -First 1
    if (-not $line) { return $out }
    $doc = "$line".Substring(7) | ConvertFrom-Json
    foreach ($f in @($doc.inputs)) {
        $isStorage = ($f.PSObject.Properties["storage"] -and $f.storage)
        if ($isStorage -and -not $out.Storage) { $out.Storage = "" + $f.label }
        elseif (-not $isStorage -and $f.kind -in @("secret", "secret-file") -and -not $out.Credential) { $out.Credential = "" + $f.label }
    }
    return $out
}

# Get-ExakitVsInputs <connector> <sets> - the engine's inputs for the --set
# pairs so far: a connector with settings (lakehouse) answers its catalog,
# then files, then that combination's own. $null when the engine refused.
function Get-ExakitVsInputs {
    param([string]$Connector, [string[]]$Sets = @())
    $run = Invoke-ExakitVsEngine -Arguments (@("inputs", $Connector) + @($Sets))
    if ($run.Code -ne 0) { return $null }
    $line = @($run.Lines) | Where-Object { "$_" -like "RESULT *" } | Select-Object -First 1
    if (-not $line) { return $null }
    return ("$line".Substring(7) | ConvertFrom-Json)
}

# Add-ExakitVsPreset <connector> <setting> <value> - the picker's interface to
# the form: a setting chosen before the form opens (the lakehouse tree's
# catalog and files), answered and not asked. Invoke-ExakitVsTuiForm takes the
# presets of its connector as if given with --set. Call it before the forms
# open (after the pick). Twin of exakit_vs_preset.
function Add-ExakitVsPreset {
    param([string]$Connector, [string]$Key, [string]$Value)
    if ($null -eq $script:ExakitVsPreset) { $script:ExakitVsPreset = @() }
    $script:ExakitVsPreset += ,@($Connector, "$Key=$Value")
}

function Read-ExakitVsHidden {
    param([string]$Label, [string]$Note = "input hidden", [string]$Question = "")
    # -Question is the whole question, for one that says more than "(note)".
    if ($Question) {
        Write-Host ("    {0}?{1} {2}: " -f $script:UiAsk, $script:UiReset, $Question) -NoNewline
    } else {
        Write-Host ("    {0}?{1} {2} ({3}): " -f $script:UiAsk, $script:UiReset, $Label, $Note) -NoNewline
    }
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    $secure = Read-Host -AsSecureString
    # The rest of a multi-line paste answers no later question.
    Clear-ExakitVsPendingKeys
    $ptr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

# Clear-ExakitVsPendingKeys - after a hidden answer, the keys still pending (the
# rest of a multi-line paste) are read and dropped, until a tenth of a second
# passes with none: they would otherwise answer the next question, and a
# visible one would echo them. Twin of the drain in _exakit_vs_hidden_line.
function Clear-ExakitVsPendingKeys {
    try {
        do {
            Start-Sleep -Milliseconds 100
            $any = $false
            while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); $any = $true }
        } while ($any)
    } catch { }
}

# Read-ExakitVsKey - one key from the console, nothing echoed: "enter", "esc",
# "eof" (Ctrl-D, or Ctrl-Z, the Windows console's) or the character typed. An
# arrow or another key with no character (KeyChar 0) is not a key here: the
# next one is read. What is still pending after it - the rest of a paste typed
# at the question - is discarded. A console that cannot read single keys
# answers "enter". Twin of _exakit_vs_key.
function Read-ExakitVsKey {
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    try {
        while ($true) {
            $key = [Console]::ReadKey($true)
            $code = [int]$key.KeyChar
            $answer = ""
            if ($key.Key -eq [ConsoleKey]::Enter -or $code -eq 13 -or $code -eq 10) { $answer = "enter" }
            elseif ($key.Key -eq [ConsoleKey]::Escape -or $code -eq 27) { $answer = "esc" }
            elseif ($code -eq 4 -or $code -eq 26) { $answer = "eof" }
            elseif ($code -ge 32) { $answer = "" + $key.KeyChar }
            if ($answer) {
                Clear-ExakitVsPendingKeys
                return $answer
            }
        }
    } catch { return "enter" }
}

# Get-ExakitVsSecretKind - the kind of a connector's credential input (secret
# or secret-file), empty when it has none. Twin of _exakit_vs_secret_kind.
function Get-ExakitVsSecretKind {
    param([string]$Connector)
    $defs = Get-ExakitVsDefs
    if (-not $defs -or -not $Connector) { return "" }
    $file = Join-ExakitCorePath $defs "connectors" $Connector "connector.json"
    if (-not (Test-Path -LiteralPath $file)) { return "" }
    $spec = @((Get-Content -Raw -LiteralPath $file | ConvertFrom-Json).inputs) | Where-Object { $_.kind -in @("secret", "secret-file") } | Select-Object -First 1
    if ($spec) { return "" + $spec.kind }
    return ""
}

function Confirm-ExakitVs {
    param([string]$Question)
    if ($script:ExakitVsAssumeYes) { return $true }
    # --json never asks: without --yes the answer is no.
    if ($script:ExakitVsJson) { return $false }
    if (-not (Test-ExakitInteractive)) { return $false }
    $answer = Read-ExakitPrompt "$Question [y/N]" "N"
    return ($answer -match '^(y|yes)$')
}

# Test-ExakitVsInteractive - is a person connecting at a console? Set by
# Invoke-CmdConnect (a console, no --json) and the terminal flow
# ($script:ExakitVsInteractive). Picking the source was their permission to
# prepare the database for it, so a language container or a restart is said
# and made, never asked. Anything else keeps Confirm-ExakitVs: --yes, a y at a
# console (exakit source), and no for --json or no console - the exit code and
# remedy. Twin of _exakit_vs_interactive.
function Test-ExakitVsInteractive {
    return ([bool]$script:ExakitVsInteractive -and -not $script:ExakitVsJson)
}

# Join-ExakitVsAnd - "a", "a and b", "a, b and c": the sources a step is for, in
# the line that says it. Twin of _exakit_vs_and.
function Join-ExakitVsAnd {
    param([string[]]$Words = @())
    $w = @($Words | Where-Object { $_ })
    if ($w.Count -le 1) { return ($w -join "") }
    return ((@($w[0..($w.Count - 2)]) -join ", ") + " and " + $w[$w.Count - 1])
}

# Get-ExakitVsLabel - a connector's name in the catalog ("PostgreSQL"), for the
# line that says what a step is for; the id when the catalog cannot be read.
# Twin of _exakit_vs_label.
function Get-ExakitVsLabel {
    param([string]$Connector)
    try {
        $file = Join-ExakitCorePath (Get-ExakitVsDefs) "catalog.json"
        $entry = @((Get-Content -Raw -LiteralPath $file | ConvertFrom-Json).connectors) | Where-Object { $_.id -eq $Connector } | Select-Object -First 1
        if ($entry -and $entry.name) { return "" + $entry.name }
    } catch { }
    return $Connector
}

# Get-ExakitVsFor - what $script:ExakitVsFor names, or "this source".
function Get-ExakitVsFor {
    if ($script:ExakitVsFor) { return "" + $script:ExakitVsFor }
    return "this source"
}

# Install-ExakitVsJava - the Java language container, with consent: about 250
# MiB and one restart, through the exakit command's own stop/start so add-on
# services come back. A person connecting at a console gave it by picking the
# source: one line says what happens and why, and nothing is asked. Twin of
# _exakit_vs_install_java.
# Install-ExakitVsRust - the Rust language container a native adapter
# (Profile D) runs in, with consent (said, not asked, at a console, as Java's
# is): the exasol-labs build pinned for this CPU in profiles\rust-native, size-
# and SHA-256-checked, registered as the RUST alias, then one restart. Twin of
# _exakit_vs_install_rust.
function Install-ExakitVsRust {
    $defs = Get-ExakitVsDefs
    $custom = (Get-Content -Raw -LiteralPath (Join-ExakitCorePath $defs "profiles" "rust-native" "profile.json") | ConvertFrom-Json).slc.custom
    $arch = "x86_64"
    if ("$env:PROCESSOR_ARCHITECTURE" -eq "ARM64") { $arch = "aarch64" }
    $pin = $custom.arch.$arch
    if (-not $pin) { Write-Host "  There is no Rust language container build for this CPU ($arch)." -ForegroundColor Red; return $false }
    $mib = [int]([double]$pin.size / 1048576)
    if (-not (Test-ExakitVsPrepareSaid)) {
        # The screen says what it is for; the log keeps which container and its size.
        if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" ("The Rust language container is not installed; installing it downloads {0} {1} (about {2} MiB, checksum-pinned) and restarts the database once (add-on services restart with it)." -f $custom.upstream, $custom.version, $mib) }
        Info "This source needs connector support set up in the database first (one time; the database restarts once)."
        if (-not (Confirm-ExakitVs "Set up connector support now?")) {
            Info "Nothing was installed. Run the same exakit connect again when you are ready."
            return $false
        }
    }
    $script:EvrPin = $pin
    # The screen says what it is for; the log keeps which container it was.
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" ("Installing the Rust language container ({0} {1}, about {2} MiB)" -f $custom.upstream, $custom.version, $mib) }
    if (-not (Invoke-ExakitVsPrepStep -Doing "Setting up connector support" -Done "Database configured for your sources" -Action { Add-ExakitVsRust -Pin $script:EvrPin })) { return $false }
    return (Invoke-ExakitVsPrepStep -Doing "Restarting the database" -Done "Database restarted" -Action { Restart-ExakitVsDatabase })
}

# Add-ExakitVsRust - the pinned Rust build downloaded, size- and SHA-256-
# checked, and registered as the RUST alias; the database sees it from its
# next start. Twin of _exakit_vs_rust_add.
function Add-ExakitVsRust {
    param($Pin)
    if (-not (Test-ExakitKitDatabaseGuard)) { return $false }
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("exakit-rust-" + [guid]::NewGuid().ToString("N"))
    $file = Join-Path $dir $Pin.asset
    try {
        Get-ExakitFile -Url $Pin.url -Dest $file
        $size = (Get-Item -LiteralPath $file).Length
        if ("$size" -ne "$($Pin.size)") {
            Write-Host ("  The Rust language container download is {0} bytes, not the pinned {1}; nothing was installed." -f $size, $Pin.size) -ForegroundColor Red
            return $false
        }
        if ((Get-ExakitSha256 -Path $file) -ne "$($Pin.sha256)") {
            Write-Host "  The Rust language container download does not match its pinned checksum; nothing was installed." -ForegroundColor Red
            return $false
        }
        $slcArgs = @("slc", "custom", "install", "--source", $file, "--alias", "RUST", "--language", "rust", "--no-restart")
        $flag = Get-PersonalAutoApproveFlag "slc"
        if ($flag) { $slcArgs += $flag }
        $slcArgs += Get-PersonalDeployDirArgs
        if ((Invoke-ExakitLogged (Get-PersonalCli) @slcArgs) -ne 0) {
            Write-Host ("  {0} The Rust language container did not install. Details: exakit logs" -f $script:UiCross) -ForegroundColor Red
            return $false
        }
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $dir -ErrorAction SilentlyContinue
    }
    return $true
}

# Test-ExakitVsPrepareSaid - is the database prepared without a question? A
# person connecting at a console (picking the source was the permission) or
# --yes. Then each step is one spinner line that its tick replaces, under the
# "Enabling Federation" header its caller printed. Twin of
# _exakit_vs_prepare_said.
function Test-ExakitVsPrepareSaid {
    return ((Test-ExakitVsInteractive) -or [bool]$script:ExakitVsAssumeYes)
}

# Write-ExakitVsStepHeading - the installer's step header
# (Write-ExakitStepHeading), or a plain one in a copy without it.
function Write-ExakitVsStepHeading {
    param([string]$Title)
    if (Get-Command Write-ExakitStepHeading -ErrorAction SilentlyContinue) { Write-ExakitStepHeading -Title $Title }
    else { Write-Host ""; Write-Host ("  > " + $Title) }
}

# Invoke-ExakitVsPrepStep - one step of preparing the database: the kit's
# spinner says Doing while the action runs, its detail lines kept for the
# log, and a tick line saying Done replaces it. $true when the action
# returned $true. Twin of _exakit_vs_prep_step.
function Invoke-ExakitVsPrepStep {
    param([string]$Doing, [string]$Done, [scriptblock]$Action)
    $previousQuiet = $script:ExakitQuietDetail
    # The spinner is ui.ps1's; a copy without it runs the step unanimated.
    $spin = [bool](Get-Command Start-ExakitSpinner -ErrorAction SilentlyContinue)
    # The spinner sits where its tick line will: under the heading, not at the margin.
    $script:UiSpinIndent = '      '
    if ($spin) { Start-ExakitSpinner $Doing }
    $fine = $false
    try {
        $script:ExakitQuietDetail = $true
        $fine = [bool](@(& $Action) | Select-Object -Last 1)
    } finally {
        $script:ExakitQuietDetail = $previousQuiet
        if ($spin) { Stop-ExakitSpinner }
        $script:UiSpinIndent = '  '
    }
    if ($fine) { Ok $Done }
    return $fine
}

function Install-ExakitVsJava {
    if (-not (Test-ExakitVsPrepareSaid)) {
        # The screen says what it is for; the log keeps which container and its size.
        if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" "The Java language container is not installed; installing it downloads about 250 MiB and restarts the database once (add-on services restart with it)." }
        Info "This source needs connector support set up in the database first (one time; the database restarts once)."
        if (-not (Confirm-ExakitVs "Set up connector support now?")) {
            # The kit's own command, never a bare launcher one: `exasol slc
            # install` acts on the launcher's default deployment, which can be
            # the user's (WSL-04). Twin of the same line in _exakit_vs_install_java.
            $javaFor = "<connector>"
            if ($script:ExakitVsConnector) { $javaFor = $script:ExakitVsConnector }
            Write-ExakitVsInfoCmds "Install it later with: exakit connect $javaFor --yes. It installs the Java language container and restarts the database once."
            return $false
        }
    }
    # The screen says what it is for; the log keeps which container it was.
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" "Installing the Java language container (about 250 MiB)" }
    if (-not (Invoke-ExakitVsPrepStep -Doing "Setting up connector support" -Done "Database configured for your sources" -Action { Add-ExakitVsJava })) { return $false }
    return (Invoke-ExakitVsPrepStep -Doing "Restarting the database" -Done "Database restarted" -Action { Restart-ExakitVsForJava })
}

# Add-ExakitVsJava - the Java language container installed, not yet seen by
# the database (it restarts next). Docker: the download the start would make,
# made now, and the image linked to the deployment's DNS before the start
# mounts it read-only - so that start is the only one (Initialize-PersonalSlcDns).
function Add-ExakitVsJava {
    if (-not (Test-ExakitKitDatabaseGuard)) { return $false }
    $slcArgs = @("slc", "install", "java", "--no-restart")
    $flag = Get-PersonalAutoApproveFlag "slc"
    if ($flag) { $slcArgs += $flag }
    $slcArgs += Get-PersonalDeployDirArgs
    if ((Invoke-ExakitLogged (Get-PersonalCli) @slcArgs) -ne 0) {
        Write-Host ("  {0} The Java language container did not install. Details: exakit logs" -f $script:UiCross) -ForegroundColor Red
        return $false
    }
    try { Initialize-PersonalSlcDns -Pull } catch { }
    return $true
}

# Restart-ExakitVsForJava - the restart that makes Java usable. An installed
# kit's start repairs DNS; this kit copy may be newer than it. Docker: linked
# in the image after an older kit's start mounted it - one more start mounts it.
function Restart-ExakitVsForJava {
    if (-not (Restart-ExakitVsDatabase)) {
        Write-Host ("  {0} The database did not come back after installing Java. Run: exakit start" -f $script:UiCross) -ForegroundColor Red
        return $false
    }
    try { [void](Repair-PersonalSlcDns) } catch { }
    if ($script:PersonalSlcDnsNeedsStart -and -not (Restart-ExakitVsDatabase)) {
        Write-Host ("  {0} The database did not come back after installing Java. Run: exakit start" -f $script:UiCross) -ForegroundColor Red
        return $false
    }
    return $true
}

# Restart-ExakitVsDatabase - exakit stop (add-on services with it), then
# exakit start, through the installed kit: its start brings add-on services
# back and gives the language containers the deployment's DNS. What the
# start says goes to the log: the step's tick says "Database restarted".
# $true when that start succeeded: a caller must not go on with a database
# that is down.
function Restart-ExakitVsDatabase {
    $exakit = Join-Path $script:BinDir "exakit.cmd"
    $previousStop = $env:EXAKIT_STOP_ADDONS
    # Under the run's "Stop", Windows PowerShell 5.1 turns any stderr line of
    # a redirected native command into a terminating error; the exit code
    # alone says whether the start worked.
    $previousEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        try {
            $env:EXAKIT_STOP_ADDONS = "1"
            & $exakit stop *> $null
        } finally { $env:EXAKIT_STOP_ADDONS = $previousStop }
        $log = [bool](Get-Command Write-ExakitLog -ErrorAction SilentlyContinue)
        & $exakit start 2>&1 | ForEach-Object { if ($log) { Write-ExakitLog "INFO" ("start: " + "$_") } }
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previousEap }
    return ($code -eq 0)
}

# Restart-ExakitVsForDns - Docker: the DNS fix is in the language container
# image, and the database mounts an image only when it starts - one restart.
# Said and made for a person connecting at a console; otherwise asked
# (Confirm-ExakitVs: --yes makes it, --json and no console do not). $true when
# the database came back. Twin of _exakit_vs_dns_restart.
function Restart-ExakitVsForDns {
    if (Test-ExakitVsInteractive) {
        Info ("Restarting the database once, so Java in it can resolve host names for {0} (add-on services restart with it)." -f (Get-ExakitVsFor))
    } else {
        Info "The database sees it from its next start: one restart (add-on services restart with it)."
        if (-not (Confirm-ExakitVs "Restart the database now?")) {
            Write-Host "  Java in the database resolves host names from its next start. Run: exakit stop, then exakit start - and try again." -ForegroundColor Red
            return $false
        }
    }
    if (-not (Invoke-ExakitVsPrepStep -Doing "Restarting the database" -Done "Database restarted" -Action { Restart-ExakitVsDatabase })) {
        Write-Host "  The database did not come back. Run: exakit start" -ForegroundColor Red
        return $false
    }
    return $true
}

# Repair-ExakitVsForRetry - what the bridge does about exit 20 (DNS repaired),
# 21 (Java installed) or 23 (Rust installed) before its one retry; $false when
# it could not, or was not allowed to. Twin of _exakit_vs_repair.
function Repair-ExakitVsForRetry {
    param([int]$Code)
    if ($Code -eq 20) {
        Info "Giving the database's language containers the deployment's DNS, then trying again"
        if (Repair-PersonalSlcDns) { return $true }
        if ($script:PersonalSlcDnsNeedsStart) { return [bool](Restart-ExakitVsForDns) }
        Write-Host "  DNS could not be repaired. Restart the database (exakit stop, exakit start) and try again." -ForegroundColor Red
        return $false
    }
    if ($Code -eq 21) { return [bool](Install-ExakitVsJava) }
    if ($Code -eq 23) { return [bool](Install-ExakitVsRust) }
    return $false
}

# Invoke-ExakitVsRun - the engine once, repairing DNS (exit 20) or installing
# Java (exit 21) and retrying once. Twin of _exakit_vs_run. With --json
# ($script:ExakitVsJson) the engine answers in JSON, its events to the log; the
# last run's lines are kept in $script:ExakitVsLastLines for the caller to
# print, and what the bridge says while it repairs goes to stderr.
function Invoke-ExakitVsRun {
    param([string[]]$Arguments, [string]$Secret = "", [string]$StorageSecret = "")
    $script:ExakitVsResult = $null
    $script:ExakitVsLastLines = @()
    # The connector a `connect` names, for the Java line's own command.
    # Twin of _EXAKIT_VS_CONNECTOR in _exakit_vs_run.
    $script:ExakitVsConnector = ""
    $vsArgs = @($Arguments)
    for ($i = 0; $i -lt $vsArgs.Count - 1; $i++) {
        if ($vsArgs[$i] -eq "connect" -and -not ("" + $vsArgs[$i + 1]).StartsWith("-")) { $script:ExakitVsConnector = "" + $vsArgs[$i + 1]; break }
    }
    # Once: a caller that built its arguments with --json already has it.
    if ($script:ExakitVsJson -and (@($Arguments) -notcontains "--json")) { $Arguments = @("--json") + @($Arguments) }
    for ($try = 1; $try -le 2; $try++) {
        $run = Invoke-ExakitVsEngine -Arguments $Arguments -Secret $Secret -StorageSecret $StorageSecret
        if ($script:ExakitVsJson) { $script:ExakitVsLastLines = @($run.Lines) }
        elseif ($try -eq 1 -and @(21, 23) -contains $run.Code -and (Test-ExakitVsPrepareSaid)) {
            # A language container installed now, without a question, is a
            # step of the run, not its failure: its FAIL line goes to the log.
            if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) {
                foreach ($l in @($run.Lines | Where-Object { $_ -like "FAIL *" })) { Write-ExakitLog "INFO" $l.Substring(5) }
            }
            $script:ExakitVsResult = Show-ExakitVsLines -Lines @($run.Lines | Where-Object { $_ -notlike "FAIL *" })
            Write-ExakitVsStepHeading "Enabling Federation"
        }
        else { $script:ExakitVsResult = Show-ExakitVsLines -Lines $run.Lines }
        if ($try -eq 2) { break }
        if (@(20, 21, 23) -notcontains $run.Code) { break }
        $code = $run.Code
        if ($script:ExakitVsJson) {
            # A repair that throws (a download, an install) ends the repair,
            # not the command: the first run's object is still the answer.
            $fixed = $false
            try { $fixed = Invoke-ExakitVsAside { Repair-ExakitVsForRetry -Code $code } }
            catch {
                [Console]::Error.WriteLine("  " + $_.Exception.Message)
                if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "ERROR" $_.Exception.Message }
            }
            if (-not $fixed) { break }
        } elseif (-not (Invoke-ExakitVsAside { Repair-ExakitVsForRetry -Code $code })) { break }
    }
    return $run.Code
}

# Format-ExakitVsSqlLine - the exakit sql line for a query, for PowerShell:
# a query with a double quote in it is piped ('<query>' | exakit sql), as
# PowerShell 5.1 drops an argument's inner double quotes on the way to
# exakit.cmd and keeps them in a pipe; any other is an argument. Either way
# the query is one single-quoted word, each ' in it written ''.
function Format-ExakitVsSqlLine {
    param([string]$Query)
    $word = "'" + $Query.Replace("'", "''") + "'"
    if ($Query.Contains('"')) { return ($word + " | exakit sql") }
    return ("exakit sql " + $word)
}

# Show-ExakitVsQueryList - how to query what was connected: one exakit sql
# line per source (Items: @{ Name; Result }), a first query on one of its
# real tables (Format-ExakitVsSqlLine). How each kind of source names and
# types what it sends (the connector's tips) is exakit source show's. Twin of
# _exakit_vs_query_list.
function Show-ExakitVsQueryList {
    param([object[]]$Items = @())
    $all = @($Items)
    Info "Query:"
    foreach ($it in $all) {
        $q = ""
        $r = $it.Result
        if ($null -ne $r -and $r.PSObject.Properties["example"] -and $r.example) { $q = "" + $r.example }
        if (-not $q) { $q = "SELECT * FROM VS_" + ("" + $it.Name).ToUpperInvariant() + ".<table> LIMIT 10" }
        Write-Host ("        " + (Format-ExakitVsSqlLine -Query $q))
    }
}

# Show-ExakitVsQueryHints - the one source's query line, for the line-by-line
# connect. Twin of _exakit_vs_query_hints.
function Show-ExakitVsQueryHints {
    param($Result, [string]$Name)
    Show-ExakitVsQueryList -Items @(@{ Name = $Name; Result = $Result })
}

# Show-ExakitVsDropPlan - what disconnect or remove drops, keeps and deletes.
# Twin of the "drop" branch of the renderer in cmd_source.
function Show-ExakitVsDropPlan {
    param($Plan)
    Write-Host ("  drops: " + (@($Plan.drop) -join ", "))
    if ($Plan.keep) { Write-Host ("  keeps: " + (@($Plan.keep) -join ", ")) }
    if ($Plan.PSObject.Properties["delete_files"]) {
        Write-Host ("  deletes {0} unused file(s); keeps {1} still shared" -f @($Plan.delete_files).Count, @($Plan.keep_files).Count)
    }
    Write-Host ("  note: " + $Plan.note)
}

function Show-ExakitVsPlan {
    param($Plan)
    if ($null -eq $Plan) { return }
    $repoint = ($Plan.PSObject.Properties["action"] -and $Plan.action -eq "repoint")
    $title = "Plan for"
    if ($repoint) { $title = "Re-point" }
    Write-Host ("  {0} {1} ({2}, {3}, {4})" -f $title, $Plan.name, $Plan.connector, $Plan.tier, $Plan.status)
    if ($Plan.PSObject.Properties["changes"]) {
        foreach ($c in @($Plan.changes)) {
            if ($null -eq $c) { continue }
            $from = "(none)"; $to = "(none)"
            if ($null -ne $c.from) { $from = "" + $c.from }
            if ($null -ne $c.to) { $to = "" + $c.to }
            Write-Host ("    {0}: {1} -> {2}" -f $c.input, $from, $to)
        }
    }
    if ($Plan.PSObject.Properties["action"] -and $Plan.action -eq "unchanged") { Write-Host ("  " + $Plan.note) }
    if ($repoint) {
        if (@($Plan.changes | Where-Object { $null -ne $_ }).Count -eq 0) { Write-Host "    Address: as it is - only the credential is replaced" }
        Write-Host "    Credential: required - give it again (the database never returns a stored one); it is tried with the new address before anything changes"
    }
    foreach ($d in @($Plan.downloads)) {
        $verb = "download"
        if ($d.cached) { $verb = "reuse" }
        Write-Host ("    {0} {1} {2} ({3:N1} MB, {4})" -f $verb, $d.role, $d.version, ($d.bytes / 1e6), $d.license)
    }
    foreach ($step in @($Plan.steps)) { Write-Host "    - $step" }
    Write-Host "    Exposure: $($Plan.exposure)"
    foreach ($w in @($Plan.warnings)) { if ($w) { Write-Host "    Warning: $w" } }
    if ($Plan.gate) { Write-Host "    Not available yet: $($Plan.gate)" }
}

# --- exakit source and exakit source <name>: the card and the menus ---------
# The engine decides the words (engine/card.py: card, cards), this draws them;
# --json of every sub-command stays the engine's own answer. Twins of the
# block of the same name in virtual-schemas.sh. Every glyph comes from the
# palette (ui.ps1): this file stays ASCII.

# Test-ExakitVsSourceExists - a source the kit connected, disconnected or not:
# `exakit source <name>` opens it, and `exakit connect` takes its record on
# the line-by-line path. Twin of _exakit_vs_source_exists.
function Test-ExakitVsSourceExists {
    param([string]$Name)
    if (-not $Name -or $Name -cnotmatch '^[a-z0-9][a-z0-9_]{0,39}$') { return $false }
    $folder = Join-Path (Join-Path $script:ExakitHome "sources") $Name
    return (Test-Path -LiteralPath (Join-Path $folder "config.json") -PathType Leaf)
}

# Test-ExakitVsMenuOk - a person at a console: input and output not
# redirected, a fancy console (the picker redraws in place), and not --yes.
# Twin of _exakit_vs_menu_ok.
function Test-ExakitVsMenuOk {
    if (-not $script:UiFancy -or $script:ExakitVsAssumeYes) { return $false }
    if (-not (Test-ExakitMenuConsole)) { return $false }
    try { if ([Console]::IsOutputRedirected) { return $false } } catch { return $false }
    return $true
}

# Get-ExakitVsCard <name> [-Details] - the engine's card for one source; its
# failure said, $null then.
function Get-ExakitVsCard {
    param([string]$Name, [switch]$Details)
    $argv = @("card", $Name); if ($Details) { $argv += "--details" }
    $run = Invoke-ExakitVsEngine -Arguments $argv
    $card = Show-ExakitVsLines -Lines $run.Lines
    if ($run.Code -ne 0) { return $null }
    return $card
}

# Show-ExakitVsCard <card> [-Menu] - the source card: a box of labelled rows
# (never raw JSON, never a secret), the connector's notes, a first query and,
# without -Menu (the menu is under it then), how to manage it. A row wider
# than the console is wrapped inside the box. Twin of _exakit_vs_card.
function Show-ExakitVsCard {
    param($Card, [switch]$Menu)
    if ($null -eq $Card) { return }
    $cols = 80; try { $cols = [Console]::WindowWidth } catch { }
    if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
    if ($cols -lt 40) { $cols = 80 }
    $mid = $script:UiMidDot
    $rows = @($Card.rows)
    $width = 0
    foreach ($r in $rows) { if (("" + $r[0]).Length -gt $width) { $width = ("" + $r[0]).Length } }
    $width += 2
    Start-ExakitPanel ("{0} {1} {2}" -f $Card.name, $mid, $Card.connector_name)
    $inner = $cols - 8 - $width
    foreach ($r in $rows) {
        $label = "" + $r[0]; $value = "" + $r[1]
        if ($label -eq "Status") {
            $glyph = $script:UiOk + $script:UiTick + $script:UiReset
            if (-not $Card.ready) { $glyph = $script:UiErr + $script:UiCross + $script:UiReset }
            $value = $glyph + " " + (@($Card.status_parts) -join " $mid ")
            Write-ExakitPanelLine ($label.PadRight($width) + $value)
            continue
        }
        $parts = @($value)
        if ($inner -ge 20 -and $value.Length -gt $inner) { $parts = @(Split-ExakitWrap -Text $value -Width $inner) }
        $first = $true
        foreach ($p in $parts) {
            if ($first) { Write-ExakitPanelLine ($label.PadRight($width) + $p); $first = $false }
            else { Write-ExakitPanelLine ((" " * $width) + $p) }
        }
    }
    Complete-ExakitPanel
    $notes = @($Card.notes | Where-Object { $_ })
    if ($notes.Count -gt 0) {
        Write-Host ("  " + $script:UiBold + "Notes" + $script:UiReset)
        foreach ($n in $notes) {
            $first = $true
            foreach ($l in @(Split-ExakitWrap -Text ("" + $n) -Width ($cols - 9))) {
                if ($first) { Write-Host ("    " + $script:UiDim + $script:UiBullet + $script:UiReset + " " + $l); $first = $false }
                else { Write-Host ("      " + $l) }
            }
        }
    }
    if ($Card.remedy) { Write-Host ("  " + $script:UiBold + "Fix:" + $script:UiReset + "    " + $Card.remedy) }
    Write-Host ("  " + $script:UiBold + "Try:" + $script:UiReset + "    " + (Format-ExakitVsSqlLine -Query ("" + $Card.example)))
    if (-not $Menu) { Write-Host ("  " + $script:UiBold + "Manage:" + $script:UiReset + " exakit source " + $Card.name + "   (menu)") }
}

# Invoke-ExakitVsRepoint <name> <connector> <card> - "Move to a new host": each
# input that says where the source is, asked again with its value as the
# default, then the re-point connect, which shows the change and asks for the
# credential before anything moves. Twin of _exakit_vs_repoint.
function Invoke-ExakitVsRepoint {
    param([string]$Name, [string]$Connector, $Card)
    $argv = @($Connector, "--name", $Name)
    foreach ($a in @($Card.address)) {
        $old = "" + $a.value
        $new = Read-ExakitPrompt ("" + $a.label + " (Enter keeps it)") $old
        if ($new -and $new -ne $old) { $argv += @("--set", ("" + $a.input + "=" + $new)) }
    }
    Invoke-ExakitVsMenuChild "connect" $argv
}

# Invoke-ExakitVsMenuChild <command> <arguments> [-Capture] - one action of the
# menu, run as `exakit <command> ...` in a child: the sub-commands end with
# exit, and the menu goes on after it. -Capture returns what it printed, as
# lines, instead of showing it. Twin of the ( cmd_source ... ) subshells.
function Invoke-ExakitVsMenuChild {
    param([string]$Command, [string[]]$Arguments = @(), [switch]$Capture)
    # exakit.ps1, which Invoke-CmdSource names before it opens a menu.
    $self = "" + $script:ExakitVsSelf
    if (-not $self) { $self = Join-Path (Split-Path -Parent $PSScriptRoot) "exakit.ps1" }
    $shell = (Get-Process -Id $PID).Path
    if ($Capture) {
        # Its error lines too, as text: under Stop, 5.1 would end the menu on
        # the first one.
        $previous = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $out = @(& $shell -NoProfile -ExecutionPolicy Bypass -File $self $Command @Arguments 2>&1)
        } finally { $ErrorActionPreference = $previous }
        return @($out | ForEach-Object { "$_" })
    }
    & $shell -NoProfile -ExecutionPolicy Bypass -File $self $Command @Arguments
}

# --- one screen at a time -----------------------------------------------------
# At a console that can draw, the picker and a source's menu draw one screen at
# a time in the console's alternate screen (Enter-ExakitAltScreen), as less
# does: each list, each card with its menu and each action's result on a clean
# screen of its own, and the person's own screen back as it was when they
# leave. Without one they print as they always have. Twin of the block of the
# same name in virtual-schemas.sh.

# Test-ExakitVsScreenOk - a person at a console that can draw: both ends a
# console. Twin of _exakit_vs_screen_ok.
function Test-ExakitVsScreenOk {
    if (-not $script:UiFancy) { return $false }
    if (-not (Test-ExakitMenuConsole)) { return $false }
    try { if ([Console]::IsOutputRedirected) { return $false } } catch { return $false }
    return $true
}

# Show-ExakitVsScreenTitle <label> <name> - an action's own screen: clean, and
# its title (a right-pointing triangle, the label, a middle dot, the name),
# above what the action says. Twin of _exakit_vs_screen_title.
function Show-ExakitVsScreenTitle {
    param([string]$Label, [string]$Name)
    Clear-ExakitScreen
    Write-Host ""
    Write-Host ("  " + $script:UiBold + [string][char]0x25B8 + " " + $Label + " " + $script:UiMidDot + " " + $Name + $script:UiReset)
    Write-Host ""
}

# Wait-ExakitVsScreenBack <where> - the result stays on screen until Enter (or
# q), the dim line under it says where Enter goes. Only keys pressed once the
# line is up count (Clear-ExakitKeyBuffer). Twin of _exakit_vs_screen_back.
function Wait-ExakitVsScreenBack {
    param([string]$Where)
    Write-Host ""
    Write-Host ("  " + $script:UiDim + "Enter: back to " + $Where + $script:UiReset) -NoNewline
    Clear-ExakitKeyBuffer
    while ($true) {
        $key = Read-ExakitMenuKey
        if ($null -eq $key -or $key.Name -eq "Enter") { break }
        if ($key.Name -eq "Char" -and $key.Char -match '^[qQ]$') { break }
    }
    Write-Host ""
}

# Format-ExakitVsScreenPage <lines> <label> <name> - the reader's lines for an
# action's output (Show-ExakitPager): its title first, then each line as one
# console row, cut to the console. Twin of _exakit_vs_screen_page.
function Format-ExakitVsScreenPage {
    param([string[]]$Lines = @(), [string]$Label, [string]$Name)
    $cols = 80; try { $cols = [Console]::WindowWidth } catch { }
    if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
    if ($cols -lt 20) { $cols = 80 }
    $w = $cols - 1
    $page = @("", ("  " + $script:UiBold + [string][char]0x25B8 + " " + $Label + " " + $script:UiMidDot + " " + $Name + $script:UiReset), "")
    $body = @($Lines | ForEach-Object { ("" + $_).TrimEnd("`r") })
    while ($body.Count -gt 0 -and -not $body[$body.Count - 1].Trim()) { $body = @($body | Select-Object -First ($body.Count - 1)) }
    foreach ($l in $body) {
        if ($l.Length -gt $w) { $l = $l.Substring(0, $w - 1) + $script:UiEllipsis }
        $page += $l
    }
    return $page
}

# Invoke-ExakitVsSourceMenu <name> [-Back <where>] - exakit source <name> at a
# console: the card, then what to do with it; a source that is not ready has
# its fix first. After each action the card again, as the source is now; q
# quits (back to the list when the picker opened it: -Back is "Sources" then).
# $true when the source is gone (removed). One screen at a time
# (Test-ExakitVsScreenOk): the card and its menu on a clean screen, the cursor
# on the action used last; an action's output on its own screen under its
# title, until Enter; Tables and columns in the reader (Show-ExakitPager).
# Twin of _exakit_vs_source_menu.
function Invoke-ExakitVsSourceMenu {
    param([string]$Name, [string]$Back = "")
    $screen = [bool](Test-ExakitVsScreenOk)
    $own = $false
    if ($screen) { $own = [bool](Enter-ExakitAltScreen) }
    try {
        $last = ""
        while ($true) {
            if ($screen) { Clear-ExakitScreen }
            $card = Get-ExakitVsCard -Name $Name
            if ($null -eq $card) {
                if ($screen) {
                    # What the engine said, where the person will still see it.
                    if ($own) { Exit-ExakitAltScreen; [void](Get-ExakitVsCard -Name $Name) }
                    elseif ($Back) { Wait-ExakitVsScreenBack $Back }
                }
                return $false
            }
            Write-Host ""
            Show-ExakitVsCard -Card $card -Menu
            $rows = @(); $acts = @()
            if ($card.fix) { $rows += ($script:UiCross + " " + $card.fix.label); $acts += ("" + $card.fix.action) }
            $rows += @("Tables and columns          (describe)", "Test it now                 (check)",
                       "Pick up new tables          (refresh)", "New password or token       (reauth)",
                       "Move to a new host          (re-point)", "Disconnect for now          (disconnect)",
                       "Remove it                   (remove)")
            $acts += @("describe", "check", "refresh", "reauth", "repoint", "disconnect", "remove")
            Write-Host ""
            Write-Host ("  " + $script:UiBold + "What do you want to do?" + $script:UiReset)
            # Back on the card, the cursor where it was: on the action used last.
            $start = 1
            if ($screen -and $last) { $i = [Array]::IndexOf([string[]]$acts, $last); if ($i -ge 0) { $start = $i + 1 } }
            $pick = Read-ExakitPickMenu -Rows $rows -Enter "Enter to choose" -Start $start
            if ($pick -le 0) { return $false }
            $act = $acts[$pick - 1]
            $last = $act
            $label = ""
            if ($screen) {
                # The row's words, without the command in brackets or the fix's cross.
                $label = ("" + $rows[$pick - 1]) -replace '\s+\([^)]*\)$', ''
                if ($label.StartsWith($script:UiCross + " ")) { $label = $label.Substring($script:UiCross.Length + 1) }
                Show-ExakitVsScreenTitle -Label $label -Name $Name
            } else { Write-Host "" }
            $paged = $false
            if ($act -eq "repoint") { Invoke-ExakitVsRepoint -Name $Name -Connector ("" + $card.connector) -Card $card }
            elseif ($act -eq "reconnect") { Invoke-ExakitVsMenuChild "connect" @(("" + $card.connector), "--name", $Name) }
            elseif ($screen -and $act -eq "describe") {
                # A long list of tables scrolls: the output in the reader, its
                # title first; q or Enter there is back to the card.
                $said = @(Invoke-ExakitVsMenuChild "source" @("describe", $Name) -Capture)
                $page = Format-ExakitVsScreenPage -Lines $said -Label $label -Name $Name
                if (Show-ExakitPager -Lines $page -Footer ("Enter: back to " + $Name)) { $paged = $true }
                else { foreach ($l in $said) { Write-Host $l } }
            }
            else { Invoke-ExakitVsMenuChild "source" @($act, $Name) }
            if (-not (Test-ExakitVsSourceExists $Name)) {
                if ($screen) {
                    # Gone: back to the list after its result, or - opened on its
                    # own - the person's screen back, with what happened said there.
                    if ($Back) { Wait-ExakitVsScreenBack $Back }
                    elseif ($own) { Exit-ExakitAltScreen; Ok "$Name removed" }
                }
                return $true
            }
            if ($screen -and -not $paged) { Wait-ExakitVsScreenBack $Name }
        }
    } finally {
        if ($own) { Exit-ExakitAltScreen }
    }
}

# Invoke-ExakitVsSourcePicker - exakit source at a console: every source in a
# box (name, connector, status, tables); Enter opens one, q quits. Back from a
# source, the box again, as the sources are now. One screen at a time
# (Test-ExakitVsScreenOk): the box on a clean screen, and q on a source's card
# is back here. Twin of _exakit_vs_source_picker.
function Invoke-ExakitVsSourcePicker {
    $at = 1
    $screen = [bool](Test-ExakitVsScreenOk)
    $own = $false
    if ($screen) { $own = [bool](Enter-ExakitAltScreen) }
    try {
        while ($true) {
            $run = Invoke-ExakitVsEngine -Arguments @("cards")
            if ($screen) { Clear-ExakitScreen }
            $r = Show-ExakitVsLines -Lines $run.Lines
            if ($null -eq $r) {
                # No list: the person's screen back, and what the engine said on it.
                if ($own) { Exit-ExakitAltScreen; [void](Show-ExakitVsLines -Lines $run.Lines) }
                return
            }
            $all = @($r.sources)
            if ($all.Count -eq 0) {
                if ($own) { Exit-ExakitAltScreen }
                Info "No sources yet. Connect one: exakit connect"; return
            }
            $cells = @()
            foreach ($s in $all) {
                $state = $script:UiTick; if (-not $s.ready) { $state = $script:UiCross }
                $tables = "-"; if ($null -ne $s.tables) { $tables = "" + $s.tables }
                $c = @(("" + $s.name), ("" + $s.connector_name), ($state + " " + $s.reason), $tables)
                for ($i = 0; $i -lt 4; $i++) { if ($c[$i].Length -gt 34) { $c[$i] = $c[$i].Substring(0, 33) + $script:UiEllipsis } }
                $cells += , $c
            }
            $head = @("NAME", "CONNECTOR", "STATUS", "TABLES")
            $w = @(0, 0, 0, 0)
            for ($i = 0; $i -lt 4; $i++) { $w[$i] = $head[$i].Length; foreach ($c in $cells) { if ($c[$i].Length -gt $w[$i]) { $w[$i] = $c[$i].Length } } }
            $line = { param($c) ($c[0].PadRight($w[0]) + "  " + $c[1].PadRight($w[1]) + "  " + $c[2].PadRight($w[2]) + "  " + $c[3].PadLeft($w[3])) }
            $rows = @(); foreach ($c in $cells) { $rows += (& $line $c) }
            Write-Host ""
            $pick = Read-ExakitPickMenu -Rows $rows -Title "Sources" -Head (& $line $head) -Start $at -Enter "Enter to open"
            if ($pick -le 0) { return }
            $at = $pick
            $back = ""; if ($screen) { $back = "Sources" }
            if (Invoke-ExakitVsSourceMenu -Name ("" + $all[$pick - 1].name) -Back $back) { $at = 1 }
        }
    } finally {
        if ($own) { Exit-ExakitAltScreen }
    }
}

# Show-ExakitVsCatalogBox <catalog> - exakit source catalog for a person: id,
# name and the first aliases in a box (--json has every alias, the tier and the
# status), then where each connector's inputs are said. Twin of
# _exakit_vs_catalog_box.
function Show-ExakitVsCatalogBox {
    param($Catalog)
    $cells = @()
    foreach ($c in @($Catalog.connectors)) {
        $a = @($c.aliases | Where-Object { $_ })
        $shown = (@($a | Select-Object -First 3) -join ", ")
        if ($a.Count -gt 3) { $shown += (", +" + ($a.Count - 3)) }
        $cells += , @(("" + $c.id), ("" + $c.name), $shown)
    }
    $head = @("ID", "NAME", "ALIASES")
    $w = @(0, 0)
    for ($i = 0; $i -lt 2; $i++) { $w[$i] = $head[$i].Length; foreach ($c in $cells) { if ($c[$i].Length -gt $w[$i]) { $w[$i] = $c[$i].Length } } }
    Start-ExakitPanel "Connectors"
    Write-ExakitPanelLine ($script:UiDim + ($head[0].PadRight($w[0]) + "  " + $head[1].PadRight($w[1]) + "  " + $head[2]) + $script:UiReset)
    foreach ($c in $cells) { Write-ExakitPanelLine (($c[0].PadRight($w[0]) + "  " + $c[1].PadRight($w[1]) + "  " + $c[2]).TrimEnd()) }
    Complete-ExakitPanel
    Write-Host "  What each needs: exakit connect <id> --help"
}

# Format-ExakitVsWord - the text as one PowerShell word: as it is when it needs
# no quoting, else in single quotes with each ' doubled. For a command the
# --json answer names. Twin of _exakit_vs_word, which quotes for a POSIX shell.
function Format-ExakitVsWord {
    param([string]$Text)
    if ($Text -and $Text -cmatch '^[A-Za-z0-9_+=:./\\-]+$') { return $Text }
    return ("'" + $Text.Replace("'", "''") + "'")
}

# --- the terminal flow: pick, fill in, review, connect ----------------------------
#
# Twin of the block of the same name in virtual-schemas.sh: `exakit connect` on a
# console that can draw and answer, without --yes, --dry-run or --json, picks in
# the marketplace's own table (Invoke-ExakitTableMenu), asks for each source in a
# panel whose answers the engine checks one by one (cli.py field, the value
# base64 on its stdin), reviews the engine's plans above one table and one
# question, then runs the sources one at a time while that table animates. One
# difference by design: the engine runs synchronously here, so a row's bar creeps
# with time instead of stepping on the engine's OK lines - the animator runs in
# its own runspace and keeps it alive meanwhile.

# Start-ExakitVsWait - the seconds before the menu (or a named source's first
# panel) said with a spinner: the engine's catalog, this computer's public IP,
# the database clock. The one exakit's start began is taken up again; the
# installer's and `exakit data-load`'s Federation row start one here. The
# menu's first frame ends it (Invoke-ExakitTableMenu); Stop-ExakitVsWait gives
# the line up to a panel or a refusal. Twins of _exakit_vs_wait_begin and
# _exakit_vs_wait_end.
function Start-ExakitVsWait {
    try {
        Resume-ExakitSpinner
        if ($null -eq $script:UiSpinFlag) { Start-ExakitSpinner "Loading the source list" }
    } catch { }
}
function Stop-ExakitVsWait {
    if ($null -eq $script:UiSpinFlag -or $script:UiBarActive) { return }
    try { Stop-ExakitSpinnerAll } catch { }
}

# Test-ExakitVsTuiOk - can the terminal flow run here? Twin of _exakit_vs_tui_ok.
function Test-ExakitVsTuiOk {
    if (-not $script:UiFancy) { return $false }
    if ($script:ExakitVsAssumeYes) { return $false }
    if (-not (Test-ExakitInteractive)) { return $false }
    try { if ([Console]::IsOutputRedirected) { return $false } } catch { return $false }
    return $true
}

# Get-ExakitVsResultOf - the parsed RESULT line of an engine run, or $null.
function Get-ExakitVsResultOf {
    param([string[]]$Lines = @())
    foreach ($line in $Lines) {
        if ($line -like "RESULT *") { try { return ($line.Substring(7) | ConvertFrom-Json) } catch { return $null } }
    }
    return $null
}

# Format-ExakitVsTuiShort / Format-ExakitVsTuiTail - the text cut to a width, its
# start or its end kept. Twins of _exakit_vs_tui_short / _exakit_vs_tui_tail.
function Format-ExakitVsTuiShort {
    param([string]$Text = "", [int]$Width = 10)
    if ($Text.Length -le $Width) { return $Text }
    # The plain palette's ellipsis is "...": three columns, not one.
    $keep = [Math]::Max(0, $Width - ("" + $script:UiEllipsis).Length)
    return $Text.Substring(0, $keep) + $script:UiEllipsis
}
function Format-ExakitVsTuiTail {
    param([string]$Text = "", [int]$Width = 10)
    if ($Text.Length -le $Width) { return $Text }
    # The ellipsis is three dots without the fancy palette: the end kept is
    # that much shorter, so the whole stays $Width wide.
    $keep = [Math]::Max(0, $Width - ("" + $script:UiEllipsis).Length)
    return $script:UiEllipsis + $Text.Substring($Text.Length - $keep)
}

# Format-ExakitVsTuiFit - the text, its end kept when it is wider, or nothing
# when the width is too small to say anything. Twin of _exakit_vs_tui_fit.
function Format-ExakitVsTuiFit {
    param([string]$Text = "", [int]$Width = 10)
    if ($Text.Length -le $Width) { return $Text }
    if ($Width -ge 4) { return (Format-ExakitVsTuiTail $Text $Width) }
    return ""
}

# Get-ExakitVsTuiRows - how many console lines a line of that many characters
# takes; one that fills the last column exactly is one row, as the console
# holds the wrap until the next character. Twin of _exakit_vs_tui_rows (which
# counts a readline line one more; PowerShell reads no line through readline).
function Get-ExakitVsTuiRows {
    param([int]$Chars)
    if ($Chars -le 0) { return 1 }
    return [int][Math]::Floor(($Chars - 1) / $script:EvtCols) + 1
}

# Get-ExakitVsCatalog - the connector catalog (engine catalog), and with it this
# computer's public IP: its tip is said first when it is known (cloud sources
# see this address; the address in green), and nothing when the lookup is off
# (EXAKIT_NO_IP_LOOKUP=1) or failed - publicip.py's own rules and timeout. The
# answer is kept for the rest of this command ($env:_EXAKIT_VS_PUBLIC_IP), so
# each source's plan says it again without asking again. Returns the catalog,
# or $null. Twin of _exakit_vs_catalog.
function Get-ExakitVsCatalog {
    $run = Invoke-ExakitVsEngine -Arguments @("catalog", "--public-ip")
    # Its lines on rows of their own, above the spinner that carries on.
    try { Suspend-ExakitSpinner } catch { }
    # The engine's tip names the IP; on screen the address is green (the log
    # keeps the plain words). Every other line renders as it always has.
    $known = ""
    foreach ($line in @($run.Lines)) {
        if ("$line" -like "RESULT *") {
            try { $r = ("$line").Substring(7) | ConvertFrom-Json; if ($r.PSObject.Properties["public_ip"] -and $r.public_ip) { $known = "" + $r.public_ip } } catch { }
        }
    }
    $rest = @()
    foreach ($line in @($run.Lines)) {
        if ($known -and ("$line" -like "INFO *") -and ("$line".Contains($known))) {
            $text = ("$line").Substring(5)
            $at = $text.IndexOf($known)
            if (-not $script:UiAccent) { Info $text }
            else {
                if (-not $script:ExakitQuietDetail) {
                    $shown = $text.Substring(0, $at) + $script:UiAccent + $known + $script:UiReset + $text.Substring($at + $known.Length)
                    Write-Host ("    {0}{1}{2} {3}" -f $script:UiDim, $script:UiBullet, $script:UiReset, $shown)
                }
                Write-ExakitLog "INFO" $text
            }
        } else { $rest += $line }
    }
    $catalog = Show-ExakitVsLines -Lines $rest
    if ($null -ne $catalog) {
        $ip = "none"
        if ($catalog.PSObject.Properties["public_ip"] -and $catalog.public_ip) { $ip = "" + $catalog.public_ip }
        $env:_EXAKIT_VS_PUBLIC_IP = $ip
    }
    try { Resume-ExakitSpinner } catch { }
    return $catalog
}

# Write-ExakitVsInfoCmds - an Info line whose "exakit stop" and "exakit start"
# are green on screen (the colour the Tip gives the IP); the log keeps the
# plain words. Twin of _exakit_vs_info_cmds.
function Write-ExakitVsInfoCmds {
    param([string]$Text)
    if (-not $script:UiAccent) { Info $Text; return }
    $shown = $Text.Replace("exakit stop", $script:UiAccent + "exakit stop" + $script:UiReset).Replace("exakit start", $script:UiAccent + "exakit start" + $script:UiReset)
    if (-not $script:ExakitQuietDetail) { Write-Host ("    {0}{1}{2} {3}" -f $script:UiDim, $script:UiBullet, $script:UiReset, $shown) }
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" $Text }
}

# Format-ExakitVsGreen - the text with each name in the kit's green (the
# colour Write-ExakitVsInfoCmds gives a command), where it stands as a word of
# its own: after a space or at the start, before a space, . , ) or the end.
# $Base is the colour the rest of the text is in (UiDim, or empty), taken up
# again after each name. Without colour, the text as it is. Names are source
# names (a-z, 0-9, _), never quoted. Twin of _exakit_vs_green.
function Format-ExakitVsGreen {
    param([string]$Text = "", [string]$Base = "", [string[]]$Names = @())
    if (-not $script:UiAccent) { return $Text }
    foreach ($n in @($Names)) {
        if (-not $n) { continue }
        $Text = [regex]::Replace($Text, '(?<=^| )' + [regex]::Escape($n) + '(?=$|[ .,)])', ($script:UiAccent + $n + $script:UiReset + $Base).Replace('$', '$$'))
    }
    return $Text
}

# Write-ExakitVsNameError - an error line, the names in it green
# (Format-ExakitVsGreen); the log keeps the plain words. Twin of
# _exakit_vs_name_error.
function Write-ExakitVsNameError {
    param([string]$Text, [string[]]$Names = @())
    if ($script:UiAccent) { Write-Host ("  {0}{1}{2} {3}" -f $script:UiErr, $script:UiCross, $script:UiReset, (Format-ExakitVsGreen -Text $Text -Names $Names)) }
    else { Write-Host ("  {0} {1}" -f $script:UiCross, $Text) -ForegroundColor Red }
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "ERROR" $Text }
}

# Write-ExakitVsClockWarn - the clock's warning, a yellow ! level with the Tip
# line above it rather than Warn2's outcome indent. Twin of _exakit_vs_clock_warn.
function Write-ExakitVsClockWarn {
    param([string]$Text)
    if ($script:UiFancy) { Write-Host ("    {0}!{1} {2}" -f $script:UiWarn, $script:UiReset, $Text) }
    else { Write-Host "    ! $Text" -ForegroundColor Yellow }
    if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "WARN" $Text }
}

# Show-ExakitVsClockCheck - the database clock against this computer's, said
# above the connect menu every time (Get-ExakitDbClockSkew): "in sync", or past
# the limit a warning - TLS and signed S3/Azure requests fail on a wrong clock -
# and, asked at a console (Y by default), the restart that syncs it, through
# the kit's own stop and start; --yes or no console: the warning and the
# commands, nothing asked. Nothing when the clock cannot be read. Twin of
# _exakit_vs_clock_check.
function Show-ExakitVsClockCheck {
    if (-not (Get-Command Get-ExakitDbClockSkew -ErrorAction SilentlyContinue)) { return }
    $skew = $null
    try { $skew = Get-ExakitDbClockSkew } catch { $skew = $null }
    if ($null -eq $skew) { return }
    # The answer on a row of its own, the menu's spinner under it; a question
    # below takes the line for good.
    try { Suspend-ExakitSpinner } catch { }
    if (-not (Test-ExakitClockSkewed $skew)) {
        Info "Database clock: in sync with this computer."
        try { Resume-ExakitSpinner } catch { }
        return
    }
    Write-ExakitVsClockWarn ("Database clock: {0} this computer - TLS and S3/Azure connects will fail." -f (Format-ExakitClockSkew $skew))
    $hint = "To sync the database clock: exakit stop, then exakit start"
    if ($script:ExakitVsAssumeYes -or -not (Test-ExakitInteractive)) { Write-ExakitVsInfoCmds $hint; return }
    $answer = Read-ExakitPrompt "Restart the database now to sync its clock? [Y/n]" "Y"
    if ($answer -notmatch '^(y|yes|)$') { Write-ExakitVsInfoCmds $hint; return }
    if (-not (Invoke-ExakitVsPrepStep -Doing "Restarting the database" -Done "Database restarted" -Action { Restart-ExakitVsDatabase })) { return }
    try { $skew = Get-ExakitDbClockSkew } catch { $skew = $null }
    if ($null -eq $skew) { return }
    if (Test-ExakitClockSkewed $skew) {
        Write-ExakitVsClockWarn ("Database clock: still {0} this computer - TLS and S3/Azure connects will fail." -f (Format-ExakitClockSkew $skew))
        Write-ExakitVsInfoCmds $hint
    } else { Info "Database clock: in sync with this computer." }
}

# --- Lakehouse (Iceberg / Delta): the picker's subtree ---------------------
# One connector, "lakehouse", answers for every catalog and file store; the
# menu opens it into a subtree: the catalog (one of four), then where the files
# are (one of what that catalog can use). These two functions are the whole
# interface between the picker and the rest of connect. Twins of
# _exakit_vs_lakehouse_tree and _exakit_vs_lakehouse_handoff.

# Get-ExakitVsLakehouseTree - the subtree, read from the lakehouse connector's
# own "settings" (connectors/lakehouse/connector.json): "catalogs" in menu
# order, each with the "files" it can choose from (none when only one is valid
# - Glue - whose files are then "auto"), "files" with every store's label
# ("supported": false is shown, never picked), and "folds": the connector ids
# the one row replaces, left out of the menu. A kit copy older than those
# settings gets the same tree from the spec's names below.
function Get-ExakitVsLakehouseTree {
    try {
        $defs = Get-ExakitVsDefs
        if ($defs) {
            $st = (Get-Content -Raw -LiteralPath (Join-ExakitCorePath $defs "connectors" "lakehouse" "connector.json") | ConvertFrom-Json).settings
            if ($null -ne $st) {
                $cats = @()
                foreach ($c in @($st.catalog.choices)) {
                    $ok = @($st.files.valid.("" + $c.value))
                    $entry = [pscustomobject]@{ id = "" + $c.value; label = "" + $c.label; files = @() }
                    if ($ok.Count -gt 1) { $entry.files = $ok }
                    elseif ($ok.Count -eq 1) { $entry | Add-Member -NotePropertyName auto -NotePropertyValue ("" + $ok[0]) }
                    $cats += $entry
                }
                $files = @()
                foreach ($f in @($st.files.choices)) {
                    $dis = ($null -ne $f.PSObject.Properties["disabled"] -and $f.disabled)
                    $files += [pscustomobject]@{ id = "" + $f.value; label = "" + $f.label; supported = (-not $dis) }
                }
                return [pscustomobject]@{ catalogs = $cats; files = $files; folds = @("iceberg-rest", "unity") }
            }
        }
    } catch { }
    $json = @'
{"catalogs": [
  {"id": "iceberg-rest", "label": "Iceberg REST catalog", "files": ["vended", "s3", "azure"]},
  {"id": "unity", "label": "Unity Catalog", "files": ["vended", "s3", "azure"]},
  {"id": "glue", "label": "AWS Glue", "files": [], "auto": "s3"},
  {"id": "none", "label": "No catalog - Parquet files in a folder", "files": ["s3", "azure"]}],
 "files": [
  {"id": "vended", "label": "Let the catalog give access"},
  {"id": "s3", "label": "Amazon S3 / S3-compatible"},
  {"id": "azure", "label": "Azure ADLS Gen2"},
  {"id": "gcs", "label": "Google Cloud Storage - not supported yet", "supported": false}],
 "folds": ["iceberg-rest", "unity"]}
'@
    return ($json | ConvertFrom-Json)
}

# Add-ExakitVsLakehouseHandoff - the Lakehouse pick, handed to the form as
# presets (Add-ExakitVsPreset): the catalog and the files picked in the menu
# ($script:ExakitVsLakehouseCatalog, $script:ExakitVsLakehouseFiles), Glue's
# implied files included. Nothing when the menu did not pick them (the command
# named the connector). Called after the pick, before the forms open.
function Add-ExakitVsLakehouseHandoff {
    if (-not $script:ExakitVsLakehouseCatalog) { return }
    Add-ExakitVsPreset -Connector lakehouse -Key catalog -Value $script:ExakitVsLakehouseCatalog
    if ($script:ExakitVsLakehouseFiles) { Add-ExakitVsPreset -Connector lakehouse -Key files -Value $script:ExakitVsLakehouseFiles }
}

# Test-ExakitVsUnsupported - a files entry shown but never picked.
function Test-ExakitVsUnsupported {
    param($Entry)
    return ($null -ne $Entry.PSObject.Properties["supported"] -and $Entry.supported -eq $false)
}

# Invoke-ExakitVsPick - the connector menu, under the line that names this
# computer's public IP (Get-ExakitVsCatalog). Returns the chosen connector ids;
# none when nothing was chosen. For Lakehouse, the catalog and files picked
# land in $script:ExakitVsLakehouseCatalog and $script:ExakitVsLakehouseFiles.
# Twin of _exakit_vs_pick.
function Invoke-ExakitVsPick {
    # -Guides: `exakit connect --help`'s picker - the same rows and keys, titled
    # "Connector guides", read from the catalog file (no engine, no public IP,
    # no clock check); every connector can be ticked (a gated one has a guide
    # too) and a Lakehouse catalog or store ticks Lakehouse's guide. ? on a row
    # shows its connector's guide either way.
    param([switch]$Guides)
    $script:ExakitVsLakehouseCatalog = ""; $script:ExakitVsLakehouseFiles = ""
    if ($Guides) { $catalog = Get-ExakitVsGuideCatalog } else { $catalog = Get-ExakitVsCatalog }
    if ($null -eq $catalog) { Stop-ExakitVsWait; Write-Host ("  {0} The connector catalog could not be read. Details: exakit logs" -f $script:UiCross) -ForegroundColor Red; return @() }
    $tree = Get-ExakitVsLakehouseTree
    $folds = @($tree.folds)
    # Each source by its name and nothing more, in the catalog's order: the
    # adapter version and tier are `exakit source catalog`'s. Lakehouse's
    # subtree follows its row; $keys holds what each row picks (an id,
    # cat:<catalog>[:<files>], file:<catalog>:<files>, or "" for a row nobody
    # picks). Twin of _exakit_vs_pick.
    $entries = @(@($catalog.connectors) | Where-Object { $folds -notcontains ("" + $_.id) })
    $menuTitle = "Federation: Select data sources"
    if ($Guides) { $menuTitle = "Connector guides" }
    $t = New-ExakitTable -Title $menuTitle -Col1 "Source"
    # The Source column alone: nothing runs in this menu's rows, so it has no
    # Status column either.
    $t.StatMin = 0
    $keys = @()
    # Innermost first: each catalog's files ("collapse+one+first": shown once
    # the catalog is picked, the first pre-selected), then the catalogs under
    # Lakehouse ("collapse+one").
    $groups = @()
    for ($i = 0; $i -lt $entries.Count; $i++) {
        $e = $entries[$i]
        $top = "tee"
        if ($i -eq $entries.Count - 1) { $top = "corner" }
        $label = "" + $e.name
        $gated = ("" + $e.status -eq "gated")
        if ($gated) {
            # Its reason read on from its name: there is no Status column to say it in.
            $row = Add-ExakitTableRow -Kind $top -Label ($label + " - not available yet") -Table $t
            if (-not $Guides) { Disable-ExakitTableRow -Row $row -Table $t }
        } else {
            $row = Add-ExakitTableRow -Kind $top -Label $label -Table $t
        }
        $keys += ("" + $e.id)
        if (("" + $e.id) -ne "lakehouse" -or $gated) { continue }
        $cats = @($tree.catalogs); $files = @($tree.files)
        for ($c = 0; $c -lt $cats.Count; $c++) {
            $cat = $cats[$c]
            $mid = $top + "-tee"
            if ($c -eq $cats.Count - 1) { $mid = $top + "-corner" }
            $allowed = @($cat.files)
            $auto = ""
            if ($null -ne $cat.PSObject.Properties["auto"]) { $auto = "" + $cat.auto }
            $key = "cat:" + $cat.id
            if ($allowed.Count -eq 0) { $key += ":" + $auto }
            $ca = Add-ExakitTableRow -Kind $mid -Label ("" + $cat.label) -Table $t
            $keys += $key
            if ($allowed.Count -eq 0) {
                # Glue: its files are found from the catalog - a note, not a choice.
                $autoLabel = $auto
                foreach ($f in $files) { if (("" + $f.id) -eq $auto) { $autoLabel = ("" + $f.label).Split(@(" / "), [StringSplitOptions]::None)[0] } }
                $nr = Add-ExakitTableRow -Kind ($mid + "-corner") -Label ("files: " + $autoLabel + " (automatic)") -Table $t
                Disable-ExakitTableRow -Row $nr -Table $t
                $keys += ""
                $groups += ("{0}:{1}:{2}:collapse" -f $ca, ($ca + 1), ($ca + 1))
                continue
            }
            $shown = @($files | Where-Object { $allowed -contains ("" + $_.id) })
            for ($j = 0; $j -lt $shown.Count; $j++) {
                $f = $shown[$j]
                $leaf = $mid + "-tee"
                if ($j -eq $shown.Count - 1) { $leaf = $mid + "-corner" }
                $fr = Add-ExakitTableRow -Kind $leaf -Label ("" + $f.label) -Table $t
                if (Test-ExakitVsUnsupported $f) { Disable-ExakitTableRow -Row $fr -Table $t; $keys += "" }
                else { $keys += ("file:" + $cat.id + ":" + $f.id) }
            }
            $groups += ("{0}:{1}:{2}:collapse+one+first" -f $ca, ($ca + 1), ($ca + $shown.Count))
        }
        $groups += ("{0}:{1}:{2}:collapse+one" -f $row, ($row + 1), $keys.Count)
    }
    $skipLabel = "Skip"
    if ($Guides) {
        $skipLabel = "Quit"
        # A guide is read, not configured: a Lakehouse catalog or store is
        # ticked freely there, nothing has to be picked under it.
        $groups = @($groups | ForEach-Object { ("" + $_).Replace("+one", "").Replace("+first", "") })
    }
    $skip = Add-ExakitTableRow -Kind "plain" -Label $skipLabel -Table $t
    if ($Guides) {
        Write-Host ""
        Info "Tick one or more connectors; Enter shows each one's guide."
    } else {
        try { Set-ExakitSpinnerLabel "Checking the database clock" } catch { }
        Show-ExakitVsClockCheck
    }
    # The menu's own frame stops the spinner once built ($script:UiTableMenuSpin).
    try { Suspend-ExakitSpinner } catch { }
    Write-Host ""
    try { Resume-ExakitSpinner } catch { }
    # ? on a row: its connector's guide (a Lakehouse catalog, store or note
    # row: Lakehouse's; Skip: none). The rows' keys go through script scope,
    # where the menu's scriptblock finds them.
    $script:ExakitVsPickKeys = $keys
    $script:UiTableHelp = {
        param($row)
        $all = @($script:ExakitVsPickKeys)
        if ($row -lt 1 -or $row -gt $all.Count) { return }
        $k = "" + $all[$row - 1]
        if (-not $k -or $k.StartsWith("cat:") -or $k.StartsWith("file:")) { $k = "lakehouse" }
        Show-ExakitVsGuideBack -Connector $k
    }
    try {
        $script:UiTableMenuSpin = $true
        $sel = @(Invoke-ExakitTableMenu -Table $t -ExclusiveIndex $skip -StartRow 1 -Groups $groups)
    } finally { $script:UiTableHelp = $null; $script:ExakitVsPickKeys = $null }
    if (-not $script:ExakitTableConfirmed) { return @() }
    if ($sel -contains $skip) { return @() }
    $picked = @()
    foreach ($r in $sel) {
        if ($r -lt 1 -or $r -gt $keys.Count) { continue }
        $k = "" + $keys[$r - 1]
        if (-not $k) { continue }
        if ($Guides) {
            if ($k.StartsWith("cat:") -or $k.StartsWith("file:")) { $k = "lakehouse" }
            if ($picked -notcontains $k) { $picked += $k }
            continue
        }
        if ($k.StartsWith("cat:")) {
            $c = $k.Substring(4)
            $at = $c.IndexOf(":")
            if ($at -ge 0) { $script:ExakitVsLakehouseFiles = $c.Substring($at + 1); $c = $c.Substring(0, $at) }
            $script:ExakitVsLakehouseCatalog = $c
        } elseif ($k.StartsWith("file:")) {
            $f = $k.Substring(5)
            $script:ExakitVsLakehouseFiles = $f.Substring($f.IndexOf(":") + 1)
        } else { $picked += $k }
    }
    return $picked
}

# Get-ExakitVsGuideCatalog - the guide picker's catalog, as the engine's catalog
# result has it: setup\virtual-schemas\catalog.json itself (no engine, no
# public IP lookup); $null when it cannot be read. Twin of _exakit_vs_guide_catalog.
function Get-ExakitVsGuideCatalog {
    $defs = Get-ExakitVsDefs
    if (-not $defs) { return $null }
    try { return (Get-Content -LiteralPath (Join-Path $defs "catalog.json") -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

# Show-ExakitVsTuiPanel - one source's panel over what the form drew last
# ($script:EvtOnScreen lines), in one write. A required field's label ends in a
# red * (a plain * without colour), which the legend under the fields explains;
# a field still to answer is dim, with its default; an answered one is ticked -
# or, with -Numbered (the summary), numbered - and says so when a pasted
# connection string gave it. The engine's notes on that string ($Form.Notes) stay under the panel.
# Twin of _exakit_vs_tui_draw and _exakit_vs_tui_frame.
function Show-ExakitVsTuiPanel {
    param([hashtable]$Form, [int]$Current, [switch]$Numbered)
    $e = $script:UiEsc
    $in = $script:EvtIn
    $title = " " + $Form.Title + " "
    $fill = [Math]::Max(0, $in - $title.Length - 1)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("  " + $script:UiAccent + $script:UiTL + $script:UiHr + $script:UiReset + $script:UiBold + $title + $script:UiReset + $script:UiAccent + ($script:UiHr * $fill) + $script:UiTR + $script:UiReset + "`r`n")
    $lines = 1
    # What a row's value may take: the panel's inside less the mark and label.
    $room = $in - 7 - $Form.LW
    $anyReq = $false
    for ($i = 0; $i -lt $Form.Fields.Count; $i++) {
        $f = $Form.Fields[$i]
        $lab = $f.Label
        # The label column holds " *" after a required one ($Form.LW counts it).
        $star = ""; $starW = 0
        if ($f.Req) { $star = " " + $script:UiErr + "*" + $script:UiReset; $starW = 2; $anyReq = $true }
        $star += (" " * [Math]::Max(0, $Form.LW - $lab.Length - $starW))
        $lead = ""
        if ($i -eq $Current) {
            $mark = $script:UiAccent + $script:UiArrow + $script:UiReset; $shown = $script:UiBold + $lab + $script:UiReset + $star
            $plain = ""; $val = ""
        } elseif ($f.Done) {
            $mark = $script:UiOk + $script:UiTick + $script:UiReset; $shown = $lab + $star
            # The summary's number takes the tick's place, in as many columns.
            if ($Numbered) { $lead = " " + $script:UiAccent + ("{0,2}" -f ($i + 1)) + $script:UiReset + "  " }
            $v = "" + $f.Val
            $from = ""
            if ($f.From) { $from = " (from the string)" }
            if ($f.Kind -eq "secret") {
                # Taken out of a pasted connection string: said in one.
                if ($from) { $v = "(from the string, hidden)"; $from = "" }
                elseif ($v) { $v = "(given, hidden)" } else { $v = "(read from a file)" }
            }
            # Emptied with "-": the default is what the plan will use.
            if (-not $v) { $v = "" + $f.Def }
            if (-not $v) { $v = "(none)" }
            # A mapping the kit drafts or drafted: what it is drafted from
            # (auto:data/), never a bare auto. Empty (auto typed): the whole
            # bucket or container.
            if ($f.Draft) {
                $fv = "" + $f.Val
                if ($f.Drafted -and $fv -eq $f.Drafted) {
                    $src = "" + $f.DraftSrc
                    if (-not $src) { $src = "the whole " + $f.Draft }
                    $v = $src + " (drafted)"
                }
                elseif (-not $fv) { $v = "the whole " + $f.Draft }
            }
            # Too narrow for both: the mark goes first, then the value is cut.
            if ($v.Length + $from.Length -gt $room) { $from = "" }
            $plain = Format-ExakitVsTuiFit $v $room
            $val = $plain
            if ($from) { $val = $val + $script:UiDim + $from + $script:UiReset; $plain = $plain + $from }
        } else {
            $mark = " "; $shown = $script:UiDim + $lab + $script:UiReset + $star
            $v = "" + $f.Val
            if (-not $v) { $v = "" + $f.Def }
            if ($f.Kind -in @("secret", "secret-file")) { $v = "" }
            $plain = ""
            if ($v) { $plain = "[" + $v + "]" }
            if ($plain.Length -gt $room) {
                # Too narrow: the default is cut, then it goes too (the question
                # says it again).
                $plain = ""
                if ($room -ge 6) { $plain = "[" + (Format-ExakitVsTuiFit $v ($room - 2)) + "]" }
            }
            $val = $script:UiDim + $plain + $script:UiReset
        }
        if (-not $lead) { $lead = "  " + $mark + "  " }
        $pad = [Math]::Max(0, $in - 7 - $Form.LW - $plain.Length)
        [void]$sb.Append("  " + $script:UiAccent + $script:UiVB + $script:UiReset + $lead + $shown + "  " + $val + (" " * $pad) + $script:UiAccent + $script:UiVB + $script:UiReset + "`r`n")
        $lines++
    }
    # The legend, one dim line under the fields: what the star means, and that
    # ? (then Enter) at a question shows this source's guide - when the panel
    # is wide enough to say it.
    $guideHint = "? + Enter: guide"
    if ($in -lt 40) { $guideHint = "" }
    $legendPlain = ""; $legendColour = ""
    if ($anyReq) {
        $legendPlain = "     * required"
        $legendColour = "     " + $script:UiErr + "*" + $script:UiReset + $script:UiDim + " required"
        if ($guideHint) {
            $legendPlain += " " + $script:UiMidDot + " " + $guideHint
            $legendColour += " " + $script:UiMidDot + " " + $guideHint
        }
    } elseif ($guideHint) {
        $legendPlain = "     " + $guideHint
        $legendColour = "     " + $script:UiDim + $guideHint
    }
    if ($legendPlain) {
        $pad = [Math]::Max(0, $in - $legendPlain.Length)
        [void]$sb.Append("  " + $script:UiAccent + $script:UiVB + $script:UiReset + $legendColour + $script:UiReset + (" " * $pad) + $script:UiAccent + $script:UiVB + $script:UiReset + "`r`n")
        $lines++
    }
    [void]$sb.Append("  " + $script:UiAccent + $script:UiBL + ($script:UiHr * $in) + $script:UiBR + $script:UiReset + "`r`n")
    $lines++
    # The name typed made a valid one (cli.py field name): what it became,
    # one dim line, the name green.
    if ($Form.SavedAs) {
        foreach ($part in @(Split-ExakitWrap -Text ("Saved as " + $Form.SavedAs + " (from " + $Form.SavedFrom + ").") -Width ($script:EvtCols - 6))) {
            [void]$sb.Append("    " + $script:UiDim + (Format-ExakitVsGreen -Text $part -Base $script:UiDim -Names @($Form.SavedAs)) + $script:UiReset + "`r`n")
            $lines++
        }
    }
    foreach ($note in @($Form.Notes)) {
        if (-not $note) { continue }
        $nm = $script:UiDim + $script:UiBullet + $script:UiReset
        if ($note -like "WARN *") { $nm = $script:UiWarn + "!" + $script:UiReset }
        $noteText = $note.Substring($note.IndexOf(" ") + 1)
        if ($note -like "INFO Read: *") { $parts = @(Split-ExakitVsReadWrap -Text $noteText -Width ($script:EvtCols - 8)) }
        else { $parts = @(Split-ExakitWrap -Text $noteText -Width ($script:EvtCols - 8)) }
        for ($k = 0; $k -lt $parts.Count; $k++) {
            if ($k -eq 0) { [void]$sb.Append("    " + $nm + " " + $parts[$k] + "`r`n") }
            else { [void]$sb.Append("      " + $parts[$k] + "`r`n") }
            $lines++
        }
    }
    if ($script:EvtOnScreen -gt 0) { [Console]::Write("`r$e[$($script:EvtOnScreen)A$e[0J" + $sb.ToString()) }
    else { [Console]::Write($sb.ToString()) }
    $script:EvtOnScreen = $lines
}

# Write-ExakitVsTuiSay - a line under the panel (a refused answer and why, or
# with -Mark a hint), wrapped and counted; -Names green in it
# (Format-ExakitVsGreen). Twin of _exakit_vs_tui_say.
# Split-ExakitVsReadWrap - a connection string shown back ("Read: <string>"),
# as Split-ExakitWrap returns lines: whole when it fits, else broken only after
# a separator (& ; ? /), each continuation under the string; a stretch with no
# separator in reach is cut at the width. Split-ExakitWrap would cut the
# string mid-word (ConnCatalog=workspa / ce). Twin of _exakit_vs_read_wrap.
function Split-ExakitVsReadWrap {
    param([string]$Text = "", [int]$Width = 44)
    if ($Width -lt 26) { $Width = 26 }
    $out = New-Object 'System.Collections.Generic.List[string]'
    $rest = $Text
    $pad = ""
    while ($rest) {
        $room = $Width - $pad.Length
        if ($rest.Length -le $room) {
            $cut = $rest.Length
        } else {
            $cut = $room
            while ($cut -gt 0 -and -not ('&;?/'.Contains([string]$rest[$cut - 1]))) { $cut-- }
            if ($cut -le 0) { $cut = $room }
        }
        [void]$out.Add($pad + $rest.Substring(0, $cut))
        $rest = $rest.Substring($cut)
        $pad = "      "
    }
    return $out.ToArray()
}

function Write-ExakitVsTuiSay {
    param([string]$Text, [string]$Mark = "", [string[]]$Names = @())
    if (-not $Mark) { $Mark = $script:UiErr + $script:UiCross + $script:UiReset }
    if ($Text -like "Read: *") { $parts = @(Split-ExakitVsReadWrap -Text $Text -Width ($script:EvtCols - 8)) }
    else { $parts = @(Split-ExakitWrap -Text $Text -Width ($script:EvtCols - 8)) }
    for ($k = 0; $k -lt $parts.Count; $k++) {
        # -Names: green, once the line is wrapped (a colour code is no column).
        $part = $parts[$k]
        if (@($Names).Count -gt 0) { $part = Format-ExakitVsGreen -Text $part -Names $Names }
        if ($k -eq 0) { [Console]::Write("    " + $Mark + " " + $part + "`r`n") }
        else { [Console]::Write("      " + $part + "`r`n") }
    }
    $script:EvtOnScreen += $parts.Count
}

# Read-ExakitVsTuiAnswer - one answer, the prompt under the panel; $null at end
# of input. A hidden one never echoes. Twin of _exakit_vs_tui_ask.
function Read-ExakitVsTuiAnswer {
    param([string]$Plain, [string]$Colour, [switch]$Hidden)
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    [Console]::Write("  " + $Colour + ": ")
    if ($Hidden) {
        # Key by key, nothing echoed - the console call the menu reads with.
        # Read-Host -AsSecureString here left the console's next ReadLine
        # reading garbage on pwsh for Unix after an empty answer (measured).
        # Twin of _exakit_vs_hidden_line: Backspace and Ctrl-U edit, Ctrl-D (or
        # Ctrl-Z, the Windows console's) on an empty line is the end of input,
        # and what is still pending after Enter is discarded. An arrow, Home,
        # End or Delete arrives as one key with no character (KeyChar 0) and a
        # lone Esc as 27: below 32, neither joins the line.
        $sb = New-Object System.Text.StringBuilder
        $ended = $false
        while ($true) {
            $key = [Console]::ReadKey($true)
            $code = [int]$key.KeyChar
            if ($key.Key -eq [ConsoleKey]::Enter -or $code -eq 13 -or $code -eq 10) { break }
            if ($code -eq 4 -or $code -eq 26) {
                if ($sb.Length -eq 0) { $ended = $true; break }
                continue
            }
            if ($key.Key -eq [ConsoleKey]::Backspace -or $code -eq 8 -or $code -eq 127) {
                if ($sb.Length -gt 0) { [void]$sb.Remove($sb.Length - 1, 1) }
                continue
            }
            if ($code -eq 21) { [void]$sb.Clear(); continue }
            if ($code -ge 32) { [void]$sb.Append($key.KeyChar) }
        }
        $answer = $sb.ToString()
        [void]$sb.Clear()
        Clear-ExakitVsPendingKeys
        [Console]::Write("`r`n")
        $script:EvtOnScreen += (Get-ExakitVsTuiRows ($Plain.Length + 4))
        if ($ended) { return $null }
        return $answer
    }
    $answer = [Console]::ReadLine()
    if ($null -eq $answer) { return $null }
    $script:EvtOnScreen += (Get-ExakitVsTuiRows ($Plain.Length + 4 + $answer.Length))
    return $answer
}

# Confirm-ExakitVsTui - y/N, counted like any line under the panel.
function Confirm-ExakitVsTui {
    param([string]$Question)
    # Keys typed before the question are dropped (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    [Console]::Write("  " + $script:UiAsk + $Question + " [y/N]" + $script:UiReset + " ")
    $a = [Console]::ReadLine()
    $script:EvtOnScreen += 1
    return ("" + $a -match '^(y|yes)$')
}

# Get-ExakitVsPasteForms - the connection strings a connector's paste block
# reads, one per item, for the examples above the question that asks for one;
# none when it reads none. Twin of _exakit_vs_paste_forms.
function Get-ExakitVsPasteForms {
    param([string]$Connector)
    $defs = Get-ExakitVsDefs
    if (-not $defs -or -not $Connector) { return @() }
    $file = Join-ExakitCorePath $defs "connectors" $Connector "connector.json"
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    $doc = Get-Content -Raw -LiteralPath $file | ConvertFrom-Json
    if (-not $doc.PSObject.Properties["paste"] -or -not $doc.paste) { return @() }
    return @(@($doc.paste.forms) | Where-Object { $_ } | ForEach-Object { "" + $_ })
}

# Write-ExakitVsPasteHint - the line-by-line hint above the question: what to
# paste, then each form on its own line, indented under the hint's text and dim;
# one wider than the console (or -Cols) is wrapped at the same indent. Twin of
# _exakit_vs_paste_hint.
function Write-ExakitVsPasteHint {
    param([string[]]$Forms = @(), [int]$Cols = 0)
    Info "Paste the source's connection string, for example:"
    $width = 70
    if ($Cols -gt 0) { $width = $Cols - 10 }
    else { try { $width = [Console]::WindowWidth - 10 } catch { } }
    if ($width -lt 10) { $width = 10 }
    # Split-ExakitWrap is ui.ps1's; without it (ui.ps1 failed to load) a form is
    # printed whole and the console wraps it.
    $canWrap = [bool](Get-Command Split-ExakitWrap -ErrorAction SilentlyContinue)
    foreach ($form in $Forms) {
        $parts = @($form)
        if ($canWrap) { $parts = @(Split-ExakitWrap -Text $form -Width $width) }
        foreach ($part in $parts) {
            Write-Host ("        " + $script:UiDim + $part + $script:UiReset)
        }
    }
}

# Get-ExakitVsPasteChoiceText - the question after a pasted string was read: its
# three answers, with the palette's separator. Twin of
# _exakit_vs_paste_choice_text.
function Get-ExakitVsPasteChoiceText {
    $dot = $script:UiMidDot
    if (-not $dot) { $dot = "-" }
    return ("Enter to use it {0} e to paste it again {0} Esc/n to type the fields instead" -f $dot)
}

# Format-ExakitVsPasteTyped - the engine's paste lines, for a string typed at a
# prompt: its credential notes (WARN lines) say the string was on the command
# line, which a typed one was not, so the shell-history line and that sentence
# are dropped. The RESULT line, which repeats the notes, is left whole. Twin of
# _exakit_vs_paste_typed.
function Format-ExakitVsPasteTyped {
    param([string[]]$Lines = @())
    foreach ($line in $Lines) {
        if ("" + $line -like "WARN The password from the command line*") { continue }
        if ("" + $line -like "WARN *") { ("" + $line) -replace ' The string was on the command line.*$', '' } else { "" + $line }
    }
}

# Invoke-ExakitVsPaste - a connection string read by the engine's paste (base64
# on its stdin, never an argument). The credential it holds where the
# connector's stands is written by the engine to an owner-only temporary file
# (--secret-out), read back here and the file removed: @{ Code; Lines; Secret }.
# -Given: --password-file or --password-stdin gives the credential, which wins
# (--credential-given; nothing is written). -As: the string is that input's
# value (--set uri=...). Twin of the engine call in _exakit_vs_paste.
function Invoke-ExakitVsPaste {
    param([string]$Connector, [string]$Text, [string]$As = "", [switch]$Given, [switch]$Json)
    $argv = @()
    if ($Json) { $argv += "--json" }
    $argv += @("paste", $Connector, "--base64")
    if ($As) { $argv += @("--as", $As) }
    $out = ""
    if ($Given) { $argv += "--credential-given" }
    else {
        $out = [System.IO.Path]::GetTempFileName()
        $argv += @("--secret-out", $out)
    }
    $secret = ""
    try {
        $run = Invoke-ExakitVsEngine -Arguments $argv -Secret $Text
        if ($out -and $run.Code -eq 0 -and (Test-Path -LiteralPath $out)) {
            $secret = [System.IO.File]::ReadAllText($out, (New-Object System.Text.UTF8Encoding($false)))
        }
    } finally {
        if ($out) { Remove-Item -Force -LiteralPath $out -ErrorAction SilentlyContinue }
    }
    return [pscustomobject]@{ Code = $run.Code; Lines = $run.Lines; Secret = $secret }
}

# Set-ExakitVsTuiSecretFrom - the form's credential field answered by a pasted
# connection string: given, marked From (the panel shows "(from the string,
# hidden)") and not asked. Twin of _exakit_vs_tui_secret_from.
function Set-ExakitVsTuiSecretFrom {
    param([hashtable]$Form, [string]$Value)
    foreach ($f in $Form.Fields) {
        if ($f.Kind -eq "secret" -and $f.Name -ne "storage_secret") { $f.Val = $Value; $f.Done = $true; $f.From = $true; return }
    }
}

# Read-ExakitVsLineAnswer - one line-by-line answer. With -Marks (someone is
# answering: not --yes, --dry-run or --json) a required question ends in a red *
# (a plain * without colour; Write-ExakitVsLegend says what it means), and an
# empty answer to it is refused ("<label> is required", or -Empty with -EmptyNames
# in green) and asked again; an optional one shows only its default. Without
# marks, it is Read-ExakitPrompt as it always was. Twin of _exakit_vs_prompt.
function Read-ExakitVsLineAnswer {
    param([string]$Question, [string]$Default = "", [bool]$Required = $false, [bool]$Marks = $false, [string]$Label = "",
          [string]$Empty = "", [string[]]$EmptyNames = @())
    if (-not $Marks) { return (Read-ExakitPrompt $Question $Default) }
    $mark = ""
    if ($Required) { $mark = " " + $script:UiErr + "*" + $script:UiReset }
    if (-not $Label) { $Label = $Question }
    while ($true) {
        if (-not (Test-ExakitInteractive)) { return $Default }
        $v = "" + (Read-ExakitPrompt ($Question + $mark) $Default)
        if ($v -or -not $Required) { return $v }
        if ($Empty) { Write-ExakitVsNameError -Text $Empty -Names $EmptyNames; continue }
        Write-Host ("  {0} {1} is required" -f $script:UiCross, $Label) -ForegroundColor Red
        Write-ExakitLog "ERROR" "$Label is required"
    }
}

# Read-ExakitVsLineName - the source name asked line by line: what was typed
# made a valid name by the engine (cli.py name), the name it became said in
# one dim line when it is not what was typed ("Saved as my_db (from My-DB)."),
# and asked again when nothing can be made of it, or when the name it became is
# a source already (the form's refusal: only a name typed exactly takes a
# source's record). Empty when nothing was typed: the plan then refuses it, as
# it always did. Twin of _exakit_vs_line_name.
function Read-ExakitVsLineName {
    param([bool]$Marks = $false, [string]$Connector = "")
    while ($true) {
        $v = "" + (Read-ExakitVsLineAnswer -Question "Name (alias) for this connection (lower case, e.g. sales)" -Default "" -Required $true -Marks $Marks `
            -Label "Name (alias) for this connection" -Empty "Give the connection a name (alias), for example sales." -EmptyNames @("sales"))
        if (-not $v) { return "" }
        $nameArgs = @("name", "--base64")
        if ($Connector) { $nameArgs = @("name", $Connector, "--base64") }
        $run = Invoke-ExakitVsEngine -Arguments $nameArgs -Secret $v
        $res = Get-ExakitVsResultOf $run.Lines
        if ($run.Code -eq 0 -and $null -ne $res) {
            $name = "" + $res.value
            if (-not $name) { return $v }
            $v = $v.Trim()
            if ($name -cne $v) {
                Write-Host ("    " + $script:UiDim + (Format-ExakitVsGreen -Text ("Saved as " + $name + " (from " + $v + ").") -Base $script:UiDim -Names @($name)) + $script:UiReset)
                if (Get-Command Write-ExakitLog -ErrorAction SilentlyContinue) { Write-ExakitLog "INFO" ("Saved as " + $name + " (from " + $v + ").") }
            }
            return $name
        }
        $why = (@($run.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
        # The engine could not run: the name as typed, the plan says the rest.
        if (-not $why) { return $v }
        $names = (@($run.Lines) | Where-Object { $_ -like "NAMES *" } | Select-Object -First 1)
        if ($names) { $names = @($names.Substring(6).Split(" ") | Where-Object { $_ }) } else { $names = @() }
        Write-ExakitVsNameError -Text $why.Substring(5) -Names $names
        # Nobody to ask again (no terminal): the plan refuses it.
        if (-not (Test-ExakitInteractive)) { return $v }
    }
}

# Write-ExakitVsLegend - the line above the marked questions that says what their
# star means, as the panel's legend does. Twin of _exakit_vs_legend.
function Write-ExakitVsLegend {
    Write-Host ("    {0}*{1} {2}required{1}" -f $script:UiErr, $script:UiReset, $script:UiDim)
}

# Read-ExakitVsLinePaste - the line-by-line twin of the form's first question: a
# connection string, read hidden as a password is (it often holds one), to the
# engine's paste, base64 on its stdin, never an argument; or Enter to type the
# fields. It is shown back, its credentials masked by the engine ("Read: ..."),
# and one key decides: Enter uses it, e asks for it again, Esc or n types the
# fields instead. Returns @{ Sets; Names; Secret } for what the string named;
# only those fields are shown. Secret is the credential it held where the
# connector's stands (not asked again), "" with -Given (--password-file or
# --password-stdin wins). A string the engine cannot read is said, in its
# words, and asked again. Twin of _exakit_vs_ask_paste.
function Read-ExakitVsLinePaste {
    param([string]$Connector, [switch]$Given)
    $answer = @{ Sets = @(); Names = @(); Secret = "" }
    $forms = @(Get-ExakitVsPasteForms $Connector)
    if ($forms.Count -eq 0) { return $answer }
    Write-ExakitVsPasteHint -Forms $forms
    while ($true) {
        $url = "" + (Read-ExakitVsHidden -Question "Connection string (hidden) - paste + Enter, or Enter alone for the fields")
        if (-not $url) { return $answer }
        $pasted = Invoke-ExakitVsPaste -Connector $Connector -Text $url -Given:$Given
        $url = $null
        if ($pasted.Code -eq 0) {
            $read = Get-ExakitVsResultOf $pasted.Lines
            $masked = ""
            if ($null -ne $read -and $read.PSObject.Properties["masked"]) { $masked = "" + $read.masked }
            Info ("Read: " + $masked)
            Write-Host ("    {0}?{1} {2} " -f $script:UiAsk, $script:UiReset, (Get-ExakitVsPasteChoiceText)) -NoNewline
            $key = ""
            while ($key -notin @("enter", "esc", "eof", "e", "n")) { $key = ("" + (Read-ExakitVsKey)).ToLowerInvariant() }
            Write-Host ""
            if ($key -eq "e") { continue }
            if ($key -ne "enter") { return $answer }
        }
        $res = Show-ExakitVsLines -Lines @(Format-ExakitVsPasteTyped $pasted.Lines)
        if ($pasted.Code -ne 0) { continue }
        if ($null -ne $res -and $res.values) {
            foreach ($p in @($res.values.PSObject.Properties)) {
                $answer.Sets += @("--set", ("{0}={1}" -f $p.Name, $p.Value)); $answer.Names += $p.Name
            }
        }
        $answer.Secret = $pasted.Secret
        return $answer
    }
}

# Read-ExakitVsTuiRadio -Question -Default -Values -Names -Hints [-Guide] - a
# choice answered with the arrows instead of typed: the question, one
# "(*) Name   hint" row per value, the default selected first; Enter takes the
# selected one, and the whole block is then erased, so nothing of it stays on
# the screen - the answer shows where answers show (the panel). With -Guide, ?
# returns Code 3 (the caller opens the guide and asks again). Returns
# @{ Code; Value }: 0 chosen, 1 end of input, 2 nothing drawn without a fancy
# console (the caller asks the typed question instead). The stored values are
# the ones the typed question takes. Twin of _exakit_vs_tui_radio.
function Read-ExakitVsTuiRadio {
    param([string]$Question, [string]$Default = "", [string[]]$Values = @(), [string[]]$Names = @(),
          [string[]]$Hints = @(), [switch]$Guide)
    $n = @($Values).Count
    if ($n -eq 0 -or -not $script:UiFancy -or -not (Test-ExakitMenuConsole)) { return @{ Code = 2; Value = "" } }
    $cols = 80; try { $cols = [Console]::WindowWidth } catch { }
    if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
    if ($cols -lt 20) { $cols = 80 }
    $fit = {
        param([string]$Text, [int]$Chrome)
        if (($Text.Length + $Chrome) -gt $cols) {
            $keep = $cols - $Chrome - 1; if ($keep -lt 1) { $keep = 1 }
            return ($Text.Substring(0, $keep) + $script:UiEllipsis)
        }
        return $Text
    }
    $rowNames = @(); $rowHints = @(); $w = 0
    for ($i = 0; $i -lt $n; $i++) {
        $nm = ""; if ($i -lt @($Names).Count) { $nm = "" + @($Names)[$i] }
        if (-not $nm) { $nm = "" + @($Values)[$i] }
        $h = ""; if ($i -lt @($Hints).Count) { $h = "" + @($Hints)[$i] }
        $rowNames += $nm; $rowHints += $h
        if ($nm.Length -gt $w) { $w = $nm.Length }
    }
    $cur = 0
    for ($i = 0; $i -lt $n; $i++) { if (("" + @($Values)[$i]) -eq $Default) { $cur = $i } }
    $keys = [string][char]0x2191 + "/" + [string][char]0x2193 + " choose " + $script:UiMidDot + " Enter confirm"
    if ($Guide) { $keys += " " + $script:UiMidDot + " ? guide" }
    $e = $script:UiEsc
    $drawn = 0; $code = 0; $value = ""
    # Only keys pressed once the question is up answer it (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    while ($true) {
        $lines = New-Object System.Collections.Generic.List[string]
        [void]$lines.Add("  " + $script:UiAsk + "?" + $script:UiReset + " " + $script:UiBold + (& $fit $Question 4) + $script:UiReset)
        for ($i = 0; $i -lt $n; $i++) {
            $row = & $fit ($rowNames[$i] + (" " * ($w - $rowNames[$i].Length + 4)) + $rowHints[$i]) 9
            $nm = $row.Substring(0, [Math]::Min($rowNames[$i].Length, $row.Length)); $h = $row.Substring($nm.Length)
            if ($i -eq $cur) {
                [void]$lines.Add("    " + $script:UiAccent + "(" + $script:UiBullet + ")" + $script:UiReset + " " + $script:UiBold + $nm + $script:UiReset + $script:UiDim + $h + $script:UiReset)
            } else {
                [void]$lines.Add("    ( ) " + $nm + $script:UiDim + $h + $script:UiReset)
            }
        }
        [void]$lines.Add("    " + $script:UiDim + (& $fit $keys 4) + $script:UiReset)
        $frame = ($lines.ToArray() -join "`r`n") + "`r`n"
        if ($drawn -gt 0) { [Console]::Write("`r$($e)[${drawn}A$($e)[0J" + $frame) } else { [Console]::Write("`r" + $frame) }
        $drawn = $lines.Count
        $key = Read-ExakitMenuKey
        if ($null -eq $key) { $code = 1; break }
        if ($key.Name -eq 'Enter') { $value = "" + @($Values)[$cur]; break }
        if ($key.Name -eq 'Up') { $cur-- }
        elseif ($key.Name -eq 'Down') { $cur++ }
        elseif ($key.Name -eq 'Char') {
            # Ctrl-D: the end of the input, as at a typed question.
            if ($key.Char -eq [string][char]4) { $code = 1; break }
            if ($Guide -and $key.Char -eq '?') { $code = 3; break }
            if ($key.Char -match '^[kK]$') { $cur-- }
            if ($key.Char -match '^[jJ]$') { $cur++ }
        }
        if ($cur -lt 0) { $cur = $n - 1 }
        if ($cur -ge $n) { $cur = 0 }
    }
    # Answered: the question and its rows go - nothing of them stays printed.
    [Console]::Write("`r$($e)[${drawn}A$($e)[0J")
    return @{ Code = $code; Value = $value }
}

# Read-ExakitVsTuiField - field $Index asked under the panel (with why it is
# asked again, when there is a reason): its label, a red * when it is required,
# its notes and its default. Enter takes the default; an optional one with none is
# left empty, a required one is refused in one line and asked again. The engine
# checks a typed answer (cli.py field, base64 on its stdin); a credential is
# hidden, and asked again keeps the one given on Enter. $false at end of input.
# Twin of _exakit_vs_tui_field.
function Read-ExakitVsTuiField {
    param([hashtable]$Form, [int]$Index, [string]$Why = "", [switch]$NoHint)
    Show-ExakitVsTuiPanel -Form $Form -Current $Index
    if ($Why) { Write-ExakitVsTuiSay $Why }
    $f = $Form.Fields[$Index]
    # Asked again after a draft that failed, the hint (which says to leave it
    # empty for a draft) no longer fits: only the question.
    if (-not $NoHint) { Write-ExakitVsTuiHint @($f.Hint) }
    $old = "" + $f.Val
    $def = $old
    if (-not $def) { $def = "" + $f.Def }
    $keep = $false
    $notes = @()
    if ($f.Kind -eq "choice") { $notes += "(" + ($f.Choices -join (" " + $script:UiMidDot + " ")) + ")" }
    elseif ($f.Kind -eq "secret") {
        $def = ""
        # Given already - typed, or read from --password-file: Enter keeps it.
        $given = $Form.PwFile; if ($f.Name -eq "storage_secret") { $given = $script:ExakitVsStorageFile }
        if ($old -or ($f.Done -and $given)) { $keep = $true; $notes += "(hidden, Enter keeps the one given)" } else { $notes += "(hidden)" }
    }
    elseif ($f.Kind -eq "secret-file") { $notes += "(the path to the file)" }
    # An optional answer that differs from its default can be taken back.
    if (-not $f.Req -and $old -and $old -ne ("" + $f.Def) -and $f.Kind -notin @("secret", "secret-file")) { $notes += "(- clears it)" }
    if ($def) { $notes += "[" + (Format-ExakitVsTuiTail $def 32) + "]" }
    $note = $notes -join " "
    # A required one: the label's red * (a plain * without colour), as in the panel.
    $plain = $f.LabelFull
    $colour = $script:UiAsk + $f.LabelFull + $script:UiReset
    if ($f.Req) { $plain += " *"; $colour += " " + $script:UiErr + "*" + $script:UiReset }
    if ($note) { $plain += " " + $note; $colour += " " + $script:UiDim + $note + $script:UiReset }
    while ($true) {
        if ($f.Kind -eq "secret") {
            $a = Read-ExakitVsTuiAnswer -Plain $plain -Colour $colour -Hidden
            if ($null -eq $a) { return $false }
            if (-not $a) {
                if ($keep) { break }
                if ($f.Req) { Write-ExakitVsTuiSay ("{0} is required; it stays in memory and goes only to the database" -f $f.LabelFull); continue }
            }
            $f.Val = "" + $a; $a = $null
            break
        }
        $radio = @{ Code = 2; Value = "" }
        if ($f.Kind -eq "choice") {
            # The arrows on a fancy console; the typed question everywhere else.
            $q = $f.Question; if (-not $q) { $q = "Which " + $f.LabelFull + "?" }
            $radio = Read-ExakitVsTuiRadio -Question $q -Default $def -Values @($f.Choices) -Names @($f.ChoiceNames) -Hints @($f.ChoiceHints) -Guide
            if ($radio.Code -eq 1) { return $false }
            $a = $radio.Value
            if ($radio.Code -eq 3) { $a = "?" }
        }
        if ($radio.Code -eq 2) {
            $a = Read-ExakitVsTuiAnswer -Plain $plain -Colour $colour
            if ($null -eq $a) { return $false }
        }
        # ? alone (then Enter): this source's guide, then the same question
        # again, every answer kept. ? with anything else is text. Never in a
        # hidden prompt (a credential, a connection string): ? can be part of
        # a password or a URL there.
        if ($a -eq "?") {
            Show-ExakitVsGuideBack -Connector $Form.Connector
            return (Read-ExakitVsTuiField -Form $Form -Index $Index -Why $Why -NoHint:$NoHint)
        }
        if ($a -eq "-" -and -not $f.Req) {
            # A drafted mapping cleared is its default (auto:data/), as the
            # panel says, not the whole bucket the plan would draft.
            $f.Val = ""; if ($f.Draft) { $f.Val = "" + $f.Def }
            break
        }
        $v = $a
        if (-not $v) { $v = $def }
        # A path's ~ is the home folder; a name's is a character to fix.
        if ($f.Kind -ne "source-name" -and $v -like "~*") { $v = $HOME + $v.Substring(1) }
        if (-not $v) {
            if ($f.Kind -eq "source-name") { Write-ExakitVsTuiSay "Give the connection a name (alias), for example sales." -Names @("sales"); continue }
            if ($f.Req) { Write-ExakitVsTuiSay ("{0} is required" -f $f.LabelFull); continue }
            $f.Val = ""
            break
        }
        if ($f.Kind -eq "secret-file") {
            if (Test-Path -LiteralPath $v -PathType Leaf) { $f.Val = $v; break }
            Write-ExakitVsTuiSay "$v cannot be read here; give the path to the key file"
            continue
        }
        # The engine's own rule for this input, in the words a scripted connect
        # would get; the value travels base64 on its stdin, never in argv.
        # A connector with settings checks the answer in its combination:
        # the settings answered so far go with it.
        $fieldArgs = @("field", $Form.Connector, $f.Name, "--base64")
        foreach ($o in $Form.Fields) {
            if ($o.Name -in @("catalog", "files", "login") -and $o.Val -and $o.Name -ne $f.Name) { $fieldArgs += @("--set", "$($o.Name)=$($o.Val)") }
        }
        $check = Invoke-ExakitVsEngine -Arguments $fieldArgs -Secret $v
        if ($check.Code -eq 0) {
            $typed = $v
            $res = Get-ExakitVsResultOf $check.Lines
            if ($null -ne $res) { $v = "" + $res.value }
            if ($f.Kind -eq "source-name") {
                # The engine made it a valid name (My-DB is my_db): taken as
                # that, checked against this list as that, and shown.
                if (@($Form.Taken) -contains $v) {
                    Write-ExakitVsTuiSay "$v is already the name of another source in this list. Choose another name." -Names @($v); continue
                }
                # Enter on the name already given keeps what was said about it.
                if ($a) {
                    $Form.SavedAs = ""; $Form.SavedFrom = ""
                    $typed = $typed.Trim()
                    if ($v -cne $typed) { $Form.SavedAs = $v; $Form.SavedFrom = $typed }
                }
            }
            # What the engine says of the answer, if anything (a MongoDB URI
            # kept without its user and password): it stays under the panel
            # while the form is open, once.
            if ($null -ne $res -and $res.PSObject.Properties["note"] -and $res.note) {
                $noteLine = "INFO " + $res.note
                if (@($Form.Notes) -notcontains $noteLine) { $Form.Notes = @(@($Form.Notes) + @($noteLine)) }
            }
            $f.Val = $v
            break
        }
        $why = (@($check.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
        if ($why) { $why = $why.Substring(5) } else { $why = "that value was refused" }
        $names = (@($check.Lines) | Where-Object { $_ -like "NAMES *" } | Select-Object -First 1)
        if ($names) { $names = @($names.Substring(6).Split(" ") | Where-Object { $_ }) } else { $names = @() }
        Write-ExakitVsTuiSay $why -Names $names
    }
    $f.Done = $true
    # Changed by hand, it is no longer what the connection string said.
    if (("" + $f.Val) -ne $old) { $f.From = $false }
    return $true
}

# Write-ExakitVsTuiHint - what connector.json says above a question (its
# "hint"), dim, wrapped and counted for the redraw. Twin of _exakit_vs_tui_hint.
function Write-ExakitVsTuiHint {
    param([object[]]$Lines = @())
    foreach ($line in @($Lines)) {
        if (-not $line) { continue }
        $parts = @(Split-ExakitWrap -Text ("" + $line) -Width ($script:EvtCols - 4))
        foreach ($part in $parts) { [Console]::Write("  " + $script:UiDim + $part + $script:UiReset + "`r`n") }
        $script:EvtOnScreen += $parts.Count
    }
}

# Read-ExakitVsTuiFolder - after the whole bucket or container, or the default
# data/ folder, could not be drafted (Why): which folder the key may list,
# asked under the panel, data/ on Enter ("-" clears it: required). The
# answer becomes auto:<folder>/ (the engine's check, the value base64 on its
# stdin); a .json file or a folder on this computer is the mapping path
# instead. $false at end of input. Twin of _exakit_vs_tui_folder.
function Read-ExakitVsTuiFolder {
    param([hashtable]$Form, [int]$Index, [string]$Why)
    $f = $Form.Fields[$Index]
    Show-ExakitVsTuiPanel -Form $Form -Current $Index
    Write-ExakitVsTuiSay $Why
    $parts = @(Split-ExakitWrap -Text ("The key may not list the whole " + $f.Draft + ". Which folder may it list?") -Width ($script:EvtCols - 4))
    foreach ($part in $parts) { [Console]::Write("  " + $part + "`r`n") }
    $script:EvtOnScreen += $parts.Count
    # Its default shown as every field's is, Enter takes it.
    $lab = "Folder"; $def = "data/"
    while ($true) {
        $a = Read-ExakitVsTuiAnswer -Plain ($lab + " [" + $def + "]") -Colour ($script:UiAsk + $lab + $script:UiReset + " " + $script:UiDim + "[" + $def + "]" + $script:UiReset)
        if ($null -eq $a) { return $false }
        $v = "" + $a
        if (-not $v) { $v = $def }
        if ($a -eq "-") { $v = "" }
        if ($v -like "~*") { $v = $HOME + $v.Substring(1) }
        if (-not $v) { Write-ExakitVsTuiSay "Folder is required"; continue }
        # A path on this computer (a drive, \\, /, ~, .\ or ..\ in front, or a
        # .json file) is a mapping path; anything else names a folder in the
        # bucket, even where a folder of that name sits in the current directory.
        $local = (($v -match '^([A-Za-z]:[\\/]|\\\\|/|\.\.?[\\/])') -and (Test-Path -LiteralPath $v -PathType Container)) -or ((Test-Path -LiteralPath $v -PathType Leaf) -and $v -like "*.json")
        if (-not $local) {
            if ($v -notlike "auto:*") { $v = "auto:" + $v.TrimStart("/") }
            $v = $v.TrimEnd("/") + "/"
        }
        $check = Invoke-ExakitVsEngine -Arguments @("field", $Form.Connector, $f.Name, "--base64") -Secret $v
        if ($check.Code -eq 0) {
            $res = Get-ExakitVsResultOf $check.Lines
            if ($null -ne $res) { $v = "" + $res.value }
            $f.Val = $v; $f.Done = $true; $f.From = $false
            return $true
        }
        $why = (@($check.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
        if ($why) { $why = $why.Substring(5) } else { $why = "that value was refused" }
        Write-ExakitVsTuiSay $why
    }
}

# Invoke-ExakitVsTuiDraft - the mapping drafted from the bucket or container
# when its field was left empty (or auto:<folder>/), after the credential was
# given: a spinner while the engine lists and samples it (cli.py draft, the
# credential base64 on its stdin), then its tables under the panel and one key -
# Enter uses them, e opens the folder to edit them first, n asks for a mapping
# path instead. A store that cannot be listed is said, and the path asked for
# (required then). $false at end of input. Twin of _exakit_vs_tui_draft.
function Invoke-ExakitVsTuiDraft {
    param([hashtable]$Form)
    $f = $null
    foreach ($x in $Form.Fields) { if ($x.Draft) { $f = $x; break } }
    if ($null -eq $f) { return $true }
    $index = $Form.Fields.IndexOf($f)
    $askFolder = $false
    while ($true) {
        $val = "" + $f.Val
        if ($val -and $val -notlike "auto:*") { return $true }
        $secret = ""
        foreach ($x in $Form.Fields) { if ($x.Kind -eq "secret" -and $x.Val) { $secret = "" + $x.Val } }
        if (-not $secret -and $Form.PwFile) { $secret = "" + (Get-ExakitVsSecretFileText -Path $Form.PwFile) }
        $engineArgs = @("draft", $Form.Connector)
        foreach ($x in $Form.Fields) {
            if ($x.Kind -eq "source-name") { $engineArgs += @("--name", $x.Val) }
            elseif ($x.Kind -in @("secret", "secret-file")) { }
            elseif ($x.Val) { $engineArgs += @("--set", ("{0}={1}" -f $x.Name, $x.Val)) }
        }
        $engineArgs += "--secret-stdin"
        Show-ExakitVsTuiPanel -Form $Form -Current -1
        $spin = [bool](Get-Command Start-ExakitSpinner -ErrorAction SilentlyContinue)
        if ($spin) { Start-ExakitSpinner ("Drafting the mapping from the " + $f.Draft + "...") }
        try {
            if ($secret) { $run = Invoke-ExakitVsEngine -Arguments $engineArgs -Secret $secret }
            else { $run = [pscustomobject]@{ Code = 2; Lines = @("FAIL the draft reads the " + $f.Draft + " with the credential, and none was given") } }
        } finally {
            if ($spin) { Stop-ExakitSpinner }
        }
        $secret = $null
        $res = Get-ExakitVsResultOf $run.Lines
        if ($run.Code -ne 0 -or $null -eq $res) {
            $why = (@($run.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
            if ($why) { $why = $why.Substring(5) } else { $why = "the mapping could not be drafted" }
            # The whole bucket or container refused: a key limited to one
            # folder, as the kit advises. Which folder is asked, and drafted;
            # a folder that fails too is said and asked again.
            if (($val -eq "" -or $val -eq "auto:") -and $why.Contains("cannot list the " + $f.Draft)) { $askFolder = $true }
            # The default (auto:data/) that cannot be listed, or holds nothing
            # to map: the same question.
            if ($f.Def -and $val -eq ("" + $f.Def) -and ($why.Contains("cannot list the " + $f.Draft) -or $why.Contains(" holds no "))) { $askFolder = $true }
            if ($askFolder) {
                if (-not (Read-ExakitVsTuiFolder -Form $Form -Index $index -Why $why)) { return $false }
                continue
            }
            $f.Req = $true
            $ok = Read-ExakitVsTuiField -Form $Form -Index $index -Why $why -NoHint
            $f.Req = $false
            if (-not $ok) { return $false }
            continue
        }
        $folder = "" + $res.folder
        $src = $val
        foreach ($line in @($res.summary)) { [Console]::Write("    " + $line + "`r`n"); $script:EvtOnScreen += 1 }
        foreach ($line in @($run.Lines | Where-Object { $_ -like "WARN *" })) {
            [Console]::Write("    " + $script:UiWarn + "!" + $script:UiReset + " " + $line.Substring(5) + "`r`n"); $script:EvtOnScreen += 1
        }
        $q = "Enter to use these " + $script:UiBullet + " e to open the folder and edit " + $script:UiBullet + " n to give a folder instead"
        while ($true) {
            $key = Read-ExakitVsTuiChoice -Plain $q -Colour ($script:UiAsk + $q + $script:UiReset)
            if ($key -eq "eof") { return $false }
            if ($key -in @("n", "esc")) {
                $f.Drafted = ""; $f.Req = $true; $f.Val = $folder
                $ok = Read-ExakitVsTuiField -Form $Form -Index $index
                $f.Req = $false
                if (-not $ok) { return $false }
                break
            }
            if ($key -eq "e") {
                try {
                    # Windows PowerShell 5.1 has no $IsMacOS or $IsLinux.
                    $mac = [bool](Get-Variable -Name IsMacOS -ValueOnly -ErrorAction SilentlyContinue)
                    $linux = [bool](Get-Variable -Name IsLinux -ValueOnly -ErrorAction SilentlyContinue)
                    if ($mac) { & open $folder }
                    elseif ($linux) { if (Get-Command xdg-open -ErrorAction SilentlyContinue) { Start-Process xdg-open $folder } }
                    else { Start-Process explorer.exe $folder }
                } catch { }
                Write-ExakitVsTuiSay ("The mapping files are in " + $folder) -Mark ($script:UiDim + $script:UiBullet + $script:UiReset)
                $a = Read-ExakitVsTuiAnswer -Plain "Enter when the files are saved" -Colour ($script:UiAsk + "Enter when the files are saved" + $script:UiReset)
                if ($null -eq $a) { return $false }
                $check = Invoke-ExakitVsEngine -Arguments @("field", $Form.Connector, $f.Name, "--base64") -Secret $folder
                if ($check.Code -ne 0) {
                    $why = (@($check.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
                    if ($why) { $why = $why.Substring(5) } else { $why = "the mapping was refused" }
                    Write-ExakitVsTuiSay $why
                    continue
                }
            }
            $f.Val = $folder; $f.Drafted = $folder; $f.DraftSrc = $src
            break
        }
        return $true
    }
}

# Invoke-ExakitVsTuiWalk - every field not answered yet, in order; $false at end
# of input. Twin of _exakit_vs_tui_walk.
function Invoke-ExakitVsTuiWalk {
    param([hashtable]$Form, [string]$Why = "")
    for ($i = 0; $i -lt $Form.Fields.Count; $i++) {
        if ($Form.Fields[$i].Done) { continue }
        if (-not (Read-ExakitVsTuiField -Form $Form -Index $i -Why $Why)) { return $false }
    }
    return $true
}

# Invoke-ExakitVsTuiReview - the summary before the plan: the panel with every
# answer numbered (a credential as hidden, a key file by its path), with why it
# is shown again when a plan refused. A number asks that one field again, then
# the summary comes back; Enter goes on. Once a plan has refused this source
# ($Form.Refused), skip leaves it out. Returns "go", "eof" or "skip". Twin of
# _exakit_vs_tui_review.
function Invoke-ExakitVsTuiReview {
    param([hashtable]$Form, [string]$Why = "")
    $why = $Why
    $plain = "Number to change, Enter to continue"
    if ($Form.Refused) { $plain += ", skip to leave this source out" }
    $colour = $script:UiAsk + "Number to change" + $script:UiReset + $script:UiDim + $plain.Substring(16) + $script:UiReset
    while ($true) {
        Show-ExakitVsTuiPanel -Form $Form -Current -1 -Numbered
        if ($why) { Write-ExakitVsTuiSay $why }
        $a = Read-ExakitVsTuiAnswer -Plain $plain -Colour $colour
        if ($null -eq $a) { return "eof" }
        # ? alone: the guide, then this summary again.
        if ($a -eq "?") { Show-ExakitVsGuideBack -Connector $Form.Connector; continue }
        $n = $a -replace ' ', ''
        if ($n -eq "skip" -and $Form.Refused) { return "skip" }
        if (-not $n) {
            # The answers as they stand, ticked again, the question gone.
            Show-ExakitVsTuiPanel -Form $Form -Current -1
            return "go"
        }
        if ($n -match '^[0-9]{1,2}$') {
            $k = [int]$n
            if ($k -ge 1 -and $k -le $Form.Fields.Count) {
                if (-not (Read-ExakitVsTuiField -Form $Form -Index ($k - 1))) { return "eof" }
                $why = ""
                continue
            }
        }
        $why = "give a number from 1 to {0}, or press Enter to continue" -f $Form.Fields.Count
    }
}

# Write-ExakitVsTuiExample - one example under the hint, indented under its text
# and dim; one wider than the terminal is wrapped at the same indent, and every
# line is counted for the next redraw. Twin of _exakit_vs_tui_example.
function Write-ExakitVsTuiExample {
    param([string]$Text)
    $parts = @(Split-ExakitWrap -Text $Text -Width ($script:EvtCols - 10))
    foreach ($part in $parts) { [Console]::Write("        " + $script:UiDim + $part + $script:UiReset + "`r`n") }
    $script:EvtOnScreen += $parts.Count
}

# Read-ExakitVsTuiChoice - the question after a pasted string, answered by one
# key (Read-ExakitVsKey): "enter", "e", "n", "esc" or "eof"; any other key is no
# answer. Twin of _exakit_vs_tui_choose.
function Read-ExakitVsTuiChoice {
    param([string]$Plain, [string]$Colour)
    [Console]::Write("  " + $Colour + " ")
    $key = ""
    while ($key -notin @("enter", "esc", "eof", "e", "n")) { $key = ("" + (Read-ExakitVsKey)).ToLowerInvariant() }
    [Console]::Write("`r`n")
    $script:EvtOnScreen += (Get-ExakitVsTuiRows ($Plain.Length + 3))
    return $key
}

# Invoke-ExakitVsTuiPaste - the form's first question, for a connector that reads
# a connection string (its paste block), under a hint and one example per line:
# read hidden, the string goes to the engine's paste, base64 on its stdin, never
# in argv, and is not kept. It is shown back with its credentials masked by the
# engine ("Read: ..."), and one key decides: Enter uses it, e asks for it again,
# Esc or n types the fields instead. What it names is answered, marked "from the
# string" and not asked - its credential too, "(from the string, hidden)",
# unless --password-file gives one; the engine's notes and the masked string
# stay under the panel. A string it cannot read is said, in the engine's words, and asked
# again; Enter types the fields instead. $false at end of input. Twin of
# _exakit_vs_tui_paste.
function Invoke-ExakitVsTuiPaste {
    param([hashtable]$Form)
    $forms = @(Get-ExakitVsPasteForms $Form.Connector)
    if ($forms.Count -eq 0) { return $true }
    $why = ""
    # Read with echo off, as a password is: the string often holds one. What was
    # read is shown back masked, and the fields it filled.
    $plain = "Connection string (hidden) - paste + Enter, or Enter alone for the fields"
    $colour = $script:UiAsk + "Connection string" + $script:UiReset + " " + $script:UiDim + "(hidden) - paste + Enter, or Enter alone for the fields" + $script:UiReset
    $choice = Get-ExakitVsPasteChoiceText
    # Where there is room, the question says a field can still be changed.
    $more = " " + $script:UiMidDot + " every field can be changed in the summary"
    if (($choice.Length + $more.Length + 3) -lt $script:EvtCols) { $choice = $choice + $more }
    while ($true) {
        Show-ExakitVsTuiPanel -Form $Form -Current -1
        Write-ExakitVsTuiSay -Text "Paste the source's connection string, for example:" -Mark ($script:UiDim + $script:UiBullet + $script:UiReset)
        foreach ($f in $forms) { Write-ExakitVsTuiExample $f }
        if ($why) { Write-ExakitVsTuiSay $why }
        $why = ""
        $a = Read-ExakitVsTuiAnswer -Plain $plain -Colour $colour -Hidden
        if ($null -eq $a) { return $false }
        if (-not $a) { return $true }
        # The string's credential, where the connector's stands, answers its
        # field - unless --password-file gives one.
        $pasted = Invoke-ExakitVsPaste -Connector $Form.Connector -Text $a -Given:([bool]$Form.PwFile)
        $a = $null
        if ($pasted.Code -ne 0) {
            $why = (@($pasted.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
            if ($why) { $why = $why.Substring(5) } else { $why = "the connection string could not be read" }
            continue
        }
        $res = Get-ExakitVsResultOf $pasted.Lines
        $masked = ""
        if ($null -ne $res -and $res.PSObject.Properties["masked"]) { $masked = "" + $res.masked }
        Write-ExakitVsTuiSay -Text ("Read: " + $masked) -Mark ($script:UiDim + $script:UiBullet + $script:UiReset)
        $key = Read-ExakitVsTuiChoice -Plain $choice -Colour ($script:UiAsk + $choice + $script:UiReset)
        if ($key -eq "e") { continue }
        if ($key -eq "eof") { return $false }
        if ($key -ne "enter") { return $true }
        if ($null -ne $res -and $res.values) {
            foreach ($p in @($res.values.PSObject.Properties)) {
                foreach ($f in $Form.Fields) {
                    if ($f.Name -eq $p.Name) { $f.Val = "" + $p.Value; $f.Done = $true; $f.From = $true }
                }
            }
        }
        if ($pasted.Secret) { Set-ExakitVsTuiSecretFrom -Form $Form -Value $pasted.Secret }
        $Form.Notes = @(@("INFO Read: " + $masked) + @(Format-ExakitVsPasteTyped @(@($pasted.Lines) | Where-Object { $_ -like "WARN *" -or $_ -like "INFO *" })))
        return $true
    }
}

# Find-ExakitVsTuiNamed - the field a plan's refusal names: its index when it
# names one, -2 when it names several, -1 when none. Input names count first, as
# whole words in any case ("host", "tls=verify", "URI"; the source name as
# "source name", not the bare word); only when none is named, the labels, the
# same way ("Port" is not "report"). Twin of _exakit_vs_tui_named.
function Find-ExakitVsTuiNamed {
    param([hashtable]$Form, [string]$Text = "")
    $hits = @()
    $options = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    foreach ($pass in @("name", "label")) {
        for ($i = 0; $i -lt $Form.Fields.Count; $i++) {
            $f = $Form.Fields[$i]
            $word = "" + $f.Name
            if ($f.Kind -eq "source-name") { $word = "source name" }
            if ($pass -eq "label") { $word = "" + $f.LabelFull }
            if (-not $word) { continue }
            # A name given with --name that is not one (sources.name_refusal) is the source name's too.
            $refusedName = ($pass -eq "name" -and $f.Kind -eq "source-name" -and [regex]::IsMatch($Text, ' is not a valid name\. Use [a-z0-9_]+\.$|^Use at least one letter or digit'))
            if ($refusedName -or [regex]::IsMatch($Text, '(?<![A-Za-z0-9_])' + [regex]::Escape($word) + '(?![A-Za-z0-9_])', $options)) { $hits += $i }
        }
        if ($hits.Count -gt 0) { break }
    }
    if ($hits.Count -eq 1) { return $hits[0] }
    if ($hits.Count -gt 1) { return -2 }
    return -1
}

# Invoke-ExakitVsTuiForm - one source's panel. Returns its answers as a
# hashtable, "left-out" when the reader gave up on it, or "broken" when the
# connector's definition could not be read. Twin of _exakit_vs_tui_form.
# Read-ExakitVsTuiSettings <connector> <sets> - a connector with settings
# (lakehouse): every setting the picker did not preset (Add-ExakitVsPreset)
# and the command line did not give, asked one line each before the panel -
# catalog, then files (only those that catalog takes), then login. Returns the
# sets with them added, or $null at end of input or when the engine refuses.
# Twin of _exakit_vs_tui_settings.
function Read-ExakitVsTuiSettings {
    param([string]$Connector, [string[]]$Sets = @())
    while ($true) {
        $doc = Get-ExakitVsInputs -Connector $Connector -Sets $Sets
        if ($null -eq $doc) { return $null }
        $keys = @(); for ($g = 0; $g + 1 -lt $Sets.Count; $g += 2) { $keys += ($Sets[$g + 1] -split "=", 2)[0] }
        $open = @($doc.inputs) | Where-Object { $_.PSObject.Properties["setting"] -and $_.setting -and $keys -notcontains $_.name } | Select-Object -First 1
        if ($null -eq $open) { return ,$Sets }
        $words = @(); $labels = @($open.choice_labels)
        for ($c = 0; $c -lt @($open.choices).Count; $c++) { $words += ("{0}: {1}" -f @($open.choices)[$c], $labels[$c]) }
        $default = ""; if ($open.PSObject.Properties["default"] -and $open.default) { $default = "" + $open.default }
        # The arrows on a fancy console (nothing of the question stays on the
        # screen); the typed question everywhere else. A label with a hint
        # beside it is said short: "OAuth client (ID + secret)" -> "OAuth client".
        $hints = @(); if ($open.PSObject.Properties["choice_hints"]) { $hints = @($open.choice_hints) }
        $names = @()
        for ($c = 0; $c -lt $labels.Count; $c++) {
            $nm = "" + $labels[$c]
            if ($c -lt $hints.Count -and $hints[$c]) { $nm = $nm.Split(@(" ("), [StringSplitOptions]::None)[0] }
            $names += $nm
        }
        $q = ""; if ($open.PSObject.Properties["question"] -and $open.question) { $q = "" + $open.question }
        if (-not $q) { $q = "Which " + $open.label + "?" }
        $radio = Read-ExakitVsTuiRadio -Question $q -Default $default -Values @($open.choices) -Names $names -Hints $hints -Guide
        if ($radio.Code -eq 1) { return $null }
        if ($radio.Code -eq 3) { Show-ExakitVsGuideBack -Connector $Connector; continue }
        if ($radio.Code -eq 0) { $value = $radio.Value }
        else {
            Write-Host ("  " + $script:UiDim + ($words -join "; ") + $script:UiReset)
            $value = Read-ExakitPrompt ("{0} ({1})" -f $open.label, (@($open.choices) -join ", ")) $default
            if ($null -eq $value) { return $null }
        }
        if (@($open.choices) -contains $value) { $Sets = @($Sets) + @("--set", "$($open.name)=$value") }
        else { Write-Host ("  {0} {1} must be one of: {2}" -f $script:UiCross, $open.label, (@($open.choices) -join ", ")) -ForegroundColor Red }
    }
}

function Invoke-ExakitVsTuiForm {
    param([string]$Connector, [int]$Pos, [int]$Total, [string]$GivenName = "", [string[]]$GivenSets = @(),
          [string]$PasswordFile = "", [string[]]$Taken = @(), [string]$GivenSecret = "")
    # The picker's presets for this connector first, the command line's --set over them.
    $preset = @()
    foreach ($p in @($script:ExakitVsPreset)) { if ($null -ne $p -and $p[0] -eq $Connector) { $preset += @("--set", $p[1]) } }
    $GivenSets = @($preset) + @($GivenSets)
    $defPath = Join-ExakitCorePath (Get-ExakitVsDefs) "connectors" $Connector "connector.json"
    if ((Test-Path -LiteralPath $defPath) -and ((Get-Content -Raw -LiteralPath $defPath) -match '"settings"')) {
        $GivenSets = Read-ExakitVsTuiSettings -Connector $Connector -Sets $GivenSets
        if ($null -eq $GivenSets) { return "left-out" }
    }
    $run = Invoke-ExakitVsEngine -Arguments (@("inputs", $Connector) + @($GivenSets))
    $doc = Get-ExakitVsResultOf $run.Lines
    if ($run.Code -ne 0 -or $null -eq $doc) {
        [void](Show-ExakitVsLines -Lines $run.Lines)
        Write-Host ("  {0} The connect form could not read {1}'s inputs. Update the kit (exakit update), or connect without the form: exakit connect {1} --name <name> --set KEY=VALUE ... --yes" -f $script:UiCross, $Connector) -ForegroundColor Red
        return "broken"
    }
    $given = @{}
    for ($g = 0; $g -lt $GivenSets.Count; $g++) {
        if ($GivenSets[$g] -eq "--set" -and $g + 1 -lt $GivenSets.Count) {
            $pair = $GivenSets[$g + 1]; $at = $pair.IndexOf("=")
            if ($at -gt 0) { $given[$pair.Substring(0, $at)] = $pair.Substring($at + 1) }
        }
    }
    $fields = New-Object System.Collections.ArrayList
    $lw = 0
    foreach ($spec in @($doc.inputs)) {
        $label = "" + $spec.label
        # The kit's own "Name (alias) for this connection" is said whole.
        if (("" + $spec.kind) -ne "source-name") {
            foreach ($cut in @(" - ", " (", "; ")) { $label = $label.Split(@($cut), [StringSplitOptions]::None)[0] }
        }
        $full = $label
        if ($spec.PSObject.Properties["prompt"] -and $spec.prompt) { $full = "" + $spec.prompt }
        $f = @{ Name = "" + $spec.name; Label = $label; LabelFull = $full; Kind = "" + $spec.kind; Req = [bool]$spec.required
                Def = "" + $spec.default; Choices = @($spec.choices); Val = ""; Done = $false; From = $false
                Hint = @(); Draft = ""; Drafted = ""; DraftSrc = ""; Question = ""; ChoiceNames = @(); ChoiceHints = @() }
        # A choice asked with the arrows: its question, names and hints.
        if ($spec.PSObject.Properties["question"] -and $spec.question) { $f.Question = "" + $spec.question }
        if ($spec.PSObject.Properties["choice_hints"]) { $f.ChoiceHints = @($spec.choice_hints) }
        if ($spec.PSObject.Properties["choice_labels"]) {
            # A label with a hint beside it is said short: "OAuth client (ID + secret)" -> "OAuth client".
            $cl = @($spec.choice_labels)
            for ($c = 0; $c -lt $cl.Count; $c++) {
                $nm = "" + $cl[$c]
                if ($c -lt @($f.ChoiceHints).Count -and @($f.ChoiceHints)[$c]) { $nm = $nm.Split(@(" ("), [StringSplitOptions]::None)[0] }
                $f.ChoiceNames += $nm
            }
        }
        if ($spec.PSObject.Properties["hint"]) { $f.Hint = @($spec.hint | Where-Object { $_ }) }
        if ($spec.PSObject.Properties["draft"] -and $spec.draft) { $f.Draft = "" + $spec.draft }
        if ($f.Kind -eq "source-name" -and $GivenName) { $f.Val = $GivenName; $f.Done = $true }
        if ($given.ContainsKey($f.Name)) { $f.Val = $given[$f.Name]; $f.Done = $true }
        if ($f.Name -eq "storage_secret") {
            # The second secret: --storage-secret-file answers it, never --password-file.
            if ($script:ExakitVsStorageFile -and $Total -eq 1) { $f.Done = $true }
        } elseif ($PasswordFile) {
            if ($f.Kind -eq "secret") { $f.Done = $true }
            if ($f.Kind -eq "secret-file") { $f.Val = $PasswordFile; $f.Done = $true }
        }
        # The label column holds a required one's " *" too (Show-ExakitVsTuiPanel).
        $w = $label.Length
        if ($f.Req) { $w += 2 }
        if ($w -gt $lw) { $lw = $w }
        [void]$fields.Add($f)
    }
    # 34: the kit's own "Name (alias) for this connection *" whole - on a
    # narrow console less, so a value keeps 18 columns (the question under
    # the panel says the label whole).
    $cap = [Math]::Max(12, [Math]::Min(34, [int]$script:EvtIn - 7 - 18))
    if ($lw -gt $cap) { $lw = $cap }
    foreach ($f in $fields) {
        $w = $lw
        if ($f.Req) { $w = $lw - 2 }
        $f.Label = Format-ExakitVsTuiShort $f.Label $w
    }
    $form = @{ Title = ("{0} of {1} {2} {3}" -f $Pos, $Total, $script:UiMidDot, $doc.name); Fields = $fields; LW = $lw
               Connector = $Connector; Taken = @($Taken); Notes = @(); PwFile = $PasswordFile; Refused = $false
               SavedAs = ""; SavedFrom = "" }
    $pwFile = $PasswordFile
    # A credential --url's string held answers this form's, unless
    # --password-file gives it.
    if ($GivenSecret -and -not $PasswordFile) { Set-ExakitVsTuiSecretFrom -Form $form -Value $GivenSecret }
    $GivenSecret = $null
    $script:EvtOnScreen = 0
    # 1. A connection string first, when the command line answered nothing but
    # the name: what it names is answered (and marked so), the rest asked next.
    $asked = $false
    foreach ($f in $fields) { if ($f.Done -and $f.Kind -notin @("source-name", "secret", "secret-file")) { $asked = $true } }
    if (-not $asked) { if (-not (Invoke-ExakitVsTuiPaste -Form $form)) { return "left-out" } }
    # 2. every field not answered yet
    if (-not (Invoke-ExakitVsTuiWalk -Form $form)) { return "left-out" }
    $again = ""
    while ($true) {
        # A mapping left empty: drafted now that the credential is in (S3, Azure).
        if (-not (Invoke-ExakitVsTuiDraft -Form $form)) { return "left-out" }
        # 3. the numbered summary: one answer at a time asked again, then Enter
        if ((Invoke-ExakitVsTuiReview -Form $form -Why $again) -ne "go") { return "left-out" }
        $again = ""
        $base = @($Connector)
        foreach ($f in $fields) {
            if ($f.Kind -eq "source-name") { $base += @("--name", $f.Val) }
            elseif ($f.Kind -in @("secret", "secret-file")) { }
            elseif ($f.Val) { $base += @("--set", ("{0}={1}" -f $f.Name, $f.Val)) }
        }
        $planned = Invoke-ExakitVsEngine -Arguments (@("plan") + $base)
        if ($planned.Code -eq 0) { break }
        $why = (@($planned.Lines) | Where-Object { $_ -like "FAIL *" } | Select-Object -First 1)
        if ($why) { $why = $why.Substring(5) } else { $why = "" }
        $form.Refused = $true
        # A refusal that names one input goes straight back to that one, its
        # reason above the question; one that names several opens the summary
        # with the reason; any other is said, and every answer can be given
        # again. The summary then offers skip, so no refusal is a dead end.
        $at = Find-ExakitVsTuiNamed -Form $form -Text $why
        if ($at -ge 0) {
            if (-not (Read-ExakitVsTuiField -Form $form -Index $at -Why $why)) { return "left-out" }
            continue
        }
        if ($at -eq -2) { $again = $why; continue }
        if ($why) { Write-ExakitVsTuiSay $why }
        if (-not (Confirm-ExakitVsTui "Change the answers?")) { return "left-out" }
        foreach ($f in $fields) { $f.Done = $false }
        $pwFile = ""; $form.PwFile = ""
        if (-not (Invoke-ExakitVsTuiWalk -Form $form -Why $why)) { return "left-out" }
    }
    # The plan's own INFO lines (a source on the internet: the public IP it must
    # allow) are said in the review, as the line-by-line path says them.
    # The per-source public IP line is the Tip's: left out.
    $planInfo = @(@($planned.Lines) | Where-Object { $_ -like "INFO *" -and $_ -notlike "INFO This computer's public IP is *" } | ForEach-Object { $_.Substring(5) })
    $src = @{ Id = $Connector; Label = "" + $doc.name; Base = $base; Plan = (Get-ExakitVsResultOf $planned.Lines)
              PlanInfo = $planInfo; Name = ""; Secret = ""; SecretFile = ""; Where = ""; Downloads = ""
              Storage = ""; StorageFile = "" }
    foreach ($f in $fields) {
        if ($f.Kind -eq "source-name") { $src.Name = $f.Val }
        elseif ($f.Kind -eq "secret" -and $f.Name -eq "storage_secret") {
            $src.Storage = $f.Val
            if (-not $f.Val -and $Total -eq 1) { $src.StorageFile = "" + $script:ExakitVsStorageFile }
        }
        elseif ($f.Kind -eq "secret") { $src.Secret = $f.Val }
        elseif ($f.Kind -eq "secret-file") { $src.SecretFile = $f.Val }
        elseif ($f.Name -in @("host", "bucket", "account", "project", "uri", "region") -and -not $src.Where) { $src.Where = "" + $f.Val }
    }
    if (-not $src.Secret -and -not $src.SecretFile -and $pwFile) { $src.SecretFile = $pwFile }
    $w = $src.Where
    $at = $w.IndexOf("://"); if ($at -ge 0) { $w = $w.Substring($at + 3) }
    $w = $w.Split("/")[0]
    if ($w -match '\.' -and $w -match '[A-Za-z]') { $w = $w.Split(".")[0] }
    $src.Where = Format-ExakitVsTuiShort $w 18
    [Console]::Write("`r`n")
    return $src
}

# New-ExakitVsTuiTable - a table of finished forms, every row waiting. Twin of
# _exakit_vs_tui_table.
function New-ExakitVsTuiTable {
    param([string]$Title, [object[]]$Sources)
    $t = New-ExakitTable -Title $Title -Col1 "Name (alias)" -Col2 "Source" -Col3 "Downloads"
    # The Source cell names where it is too. The Downloads cell is cut to what
    # the console has beside the other columns, one line a row, as Where was
    # cut to 18; too narrow even for that, the table's own rules wrap it, then
    # leave it out.
    $nameW = 10; $srcW = 6; $dlw = 9
    $cells = @()
    foreach ($s in $Sources) {
        $src = "" + $s.Label
        if ($s.Where) { $src = "{0} {1} {2}" -f $src, $script:UiMidDot, $s.Where }
        $cells += $src
        if (("" + $s.Name).Length + 3 -gt $nameW) { $nameW = ("" + $s.Name).Length + 3 }
        if ($src.Length -gt $srcW) { $srcW = $src.Length }
        if (("" + $s.Downloads).Length -gt $dlw) { $dlw = ("" + $s.Downloads).Length }
    }
    # The chrome (12), the name, the source, the Status floor (38), the gaps.
    $room = [int]$t.Cols - 12 - $nameW - 2 - $srcW - 2 - 38 - 2
    if ($room -lt $dlw -and $room -ge 12) { $dlw = $room }
    # As wide as its longest cell, not the add-on descriptions' 44; a Status
    # floor that holds this table's longest status (34 and its tick), not 44:
    # the room goes to Downloads.
    $t.Col3Fixed = $dlw
    $t.StatMin = 38
    for ($i = 0; $i -lt $Sources.Count; $i++) {
        $tree = "tee"
        if ($i -eq $Sources.Count - 1) { $tree = "corner" }
        $row = Add-ExakitTableRow -Kind $tree -Label $Sources[$i].Name -Col2 $cells[$i] -Col3 (Format-ExakitVsTuiDl ("" + $Sources[$i].Downloads) $dlw) -Ticked -Table $t
        Set-ExakitTableRow -Row $row -State waiting -Table $t
    }
    return $t
}

# Format-ExakitVsTuiDl - a Downloads cell cut to the width, its size kept:
# "adapter 4.1.0 - dri... - 3 MB". Twin of _exakit_vs_tui_dl.
function Format-ExakitVsTuiDl {
    param([string]$Text = "", [int]$Width = 10)
    if ($Text.Length -le $Width) { return $Text }
    $sep = " {0} " -f $script:UiMidDot
    $at = $Text.LastIndexOf($sep)
    if ($at -lt 0) { return (Format-ExakitVsTuiShort $Text $Width) }
    $mb = $Text.Substring($at)
    return ((Format-ExakitVsTuiShort $Text.Substring(0, $at) ($Width - $mb.Length)) + $mb)
}

# Write-ExakitVsTuiFooter - the lines under the connect table: every download
# is checked and cached ($script:EvtBytes, its total), and, when the kit's MCP
# read-only user exists, that the AI clients read the new schemas through it.
# Returns how many rows they took. Twin of _exakit_vs_tui_footer.
function Write-ExakitVsTuiFooter {
    $cols = [Math]::Max(1, [int]$script:EvtCols)
    $said = @()
    if ($script:EvtBytes -gt 0) {
        $mb = "" + [Math]::Round($script:EvtBytes / 1e6)
        if ($mb -eq "0") { $mb = "<1" }
        $said += "Every file is SHA-256 checked before it reaches the database. Total $mb MB, kept in the cache for next time."
    } else {
        $said += "Every file is SHA-256 checked before it reaches the database. All of them are in the cache already."
    }
    if ($script:EvtExposed -and $script:CredsDir -and (Test-Path -LiteralPath (Join-Path $script:CredsDir "mcp_readonly_password"))) {
        $said += "Your AI clients read these schemas through the kit's read-only MCP user."
    }
    $rows = 0
    foreach ($line in $said) {
        Info $line
        $rows += [int][Math]::Floor(($line.Length + 6 - 1) / $cols) + 1
    }
    return $rows
}

# Invoke-ExakitVsTuiPrepare - the language containers the picked sources need
# (java, rust) that the database lacks, installed before the table runs,
# under one step header: Java, then its restart, then Rust and its. The
# review (OnScreen lines) is cleared first, so the live table that follows is
# the only one. $false when nothing was needed (nothing is printed), or the
# database could not be asked - a source that then needs one is prepared
# below the table, as before. $script:EvtPrepared names the languages tried.
# Twin of _exakit_vs_tui_prepare.
function Invoke-ExakitVsTuiPrepare {
    param([int]$OnScreen = 0, [string[]]$Need = @())
    $want = @(@("java", "rust") | Where-Object { @($Need) -contains $_ })
    if ($want.Count -eq 0) { return $false }
    $asked = Invoke-ExakitVsEngine -Arguments (@("languages") + $want)
    if ($asked.Code -ne 0) { return $false }
    $answer = Get-ExakitVsResultOf $asked.Lines
    $missing = @()
    if ($null -ne $answer -and $answer.PSObject.Properties["missing"]) { $missing = @($answer.missing) }
    if ($missing.Count -eq 0) { return $false }
    if ($script:UiFancy -and $OnScreen -gt 0) {
        try { [Console]::Write(("`r{0}[{1}A{0}[0J" -f $script:UiEsc, $OnScreen)) } catch { }
    }
    Write-ExakitVsStepHeading "Enabling Federation"
    foreach ($lang in @("java", "rust")) {
        if ($missing -notcontains $lang) { continue }
        $script:EvtPrepared += $lang
        if ($lang -eq "java") { [void](Install-ExakitVsJava) } else { [void](Install-ExakitVsRust) }
    }
    [Console]::Write("`r`n")
    return $true
}

# Invoke-ExakitVsTuiRun - connect those sources one after another while the
# table animates; each source's Outcome is set (ok, failed, java, rust, or dns:
# the restart Docker's DNS repair needs). Twin of _exakit_vs_tui_run and
# _exakit_vs_tui_live together.
function Invoke-ExakitVsTuiRun {
    param([hashtable]$Table, [object[]]$Sources, [int]$OnScreen = 0)
    $Table.Lines = $OnScreen
    $live = Start-ExakitTable -Table $Table
    $script:EvtLive = [bool]$live
    $short = @{ "auth" = "the credentials were refused"; "tls" = "the certificate did not verify"
                "unreachable" = "the source did not answer"; "nohost" = "the host name does not resolve"
                "dns" = "Java in the database has no DNS"; "denied" = "the account may not read this"
                "region" = "the region does not match"; "nobucket" = "no such bucket or container"
                "clock" = "the database clock is wrong"; "privilege" = "the account lacks a privilege"
                "missing_or_denied" = "no such object, or not granted"
                "sandbox" = "the database's Java sandbox refused the driver"
                "catalog" = "the catalog does not know that warehouse" }
    for ($i = 0; $i -lt $Sources.Count; $i++) {
        $s = $Sources[$i]
        $row = $i + 1
        $t0 = Get-Date
        $secret = $s.Secret
        $unread = ""
        if (-not $secret -and $s.SecretFile) {
            $secret = Get-ExakitVsSecretFileText -Path $s.SecretFile
            if ($null -eq $secret) { $secret = ""; $unread = "" + $s.SecretFile }
        }
        # The second secret of a lakehouse combination with two: typed, or its file.
        $storage = "" + $s.Storage
        if (-not $storage -and $s.StorageFile) {
            $storage = Get-ExakitVsSecretFileText -Path $s.StorageFile
            if ($null -eq $storage) { $storage = ""; $unread = "" + $s.StorageFile }
        }
        $engineArgs = @("--json", "connect") + $s.Base
        if ($secret) { $engineArgs += "--secret-stdin" }
        $restart = $false
        for ($try = 1; $try -le 2; $try++) {
            if ($unread) {
                # Its row says so, as the engine says a file the shell hands it raw.
                $run = [pscustomobject]@{ Code = 2; Lines = @(New-ExakitVsFailureJson -Kind "input" -Problem "cannot read $unread as UTF-8 or UTF-16 text" -Remedy "save the file as UTF-8 (UTF-16 needs its byte-order mark), then run the same command again") }
                break
            }
            Set-ExakitTableRow -Row $row -State running -Pct 5 -Ceiling 90 -Secs 30 -Phase "connecting" -Table $Table
            $run = Invoke-ExakitVsEngine -Arguments $engineArgs -Secret $secret -StorageSecret $storage
            if ($run.Code -eq 20 -and $try -eq 1) {
                Set-ExakitTableRow -Row $row -State running -Pct 30 -Ceiling 60 -Secs 20 -Phase "repairing DNS" -Table $Table
                $repaired = $false
                try { $repaired = [bool](Repair-PersonalSlcDns 6> $null) } catch { }
                if ($repaired) { continue }
                # Docker: seen from the database's next start - that restart is
                # made below the table, as a language container is.
                if ($script:PersonalSlcDnsNeedsStart) { $restart = $true }
            }
            break
        }
        $secret = $null; $storage = $null
        $doc = $null
        try { $doc = (@($run.Lines) -join "`n") | ConvertFrom-Json } catch { }
        $s.Lines = $run.Lines
        $secs = [int]((Get-Date) - $t0).TotalSeconds
        if ($run.Code -eq 0) {
            $n = "?"
            if ($null -ne $doc -and $null -ne $doc.tables) { $n = "" + $doc.tables }
            $plural = "s"; if ($n -eq "1") { $plural = "" }
            Set-ExakitTableRow -Row $row -State done -Final ("VS_{0} {4} {1} table{2} {4} {3} s" -f $s.Name.ToUpperInvariant(), $n, $plural, $secs, $script:UiMidDot) -Table $Table
            $s.Outcome = "ok"; $s.Result = $doc; $script:EvtConnected = $true
        } else {
            $why = ""
            if ($run.Code -eq 21) { $why = "needs Java in the database"; $s.Outcome = "java" }
            elseif ($run.Code -eq 23) { $why = "needs Rust in the database"; $s.Outcome = "rust" }
            elseif ($run.Code -eq 20 -and $restart) { $why = "needs a database restart"; $s.Outcome = "dns" }
            else {
                $s.Outcome = "failed"; $s.Code = $run.Code
                if ($null -ne $doc -and $short.ContainsKey("" + $doc.kind)) { $why = $short["" + $doc.kind] }
                elseif ($run.Code -eq 3) { $why = "the name is already taken" }
                elseif ($null -ne $doc -and $doc.error) { $why = Format-ExakitVsTuiShort ("" + $doc.error) 34 }
                else { $why = "did not connect" }
                $s.Error = ""
                if ($null -ne $doc) { $s.Error = "" + $doc.error }
            }
            Set-ExakitTableRow -Row $row -State failed -Final $why -Table $Table
        }
    }
    if ($live) { Stop-ExakitTable -Table $Table } else { Show-ExakitTable -Table $Table -Cursor 0 }
    # Keys pressed while it ran are not kept: an impatient Enter must not answer
    # the next question.
    Clear-ExakitKeyBuffer
}

# Invoke-ExakitVsTui - the whole terminal flow; returns the connect's exit code.
# Twin of _exakit_vs_tui.
function Invoke-ExakitVsTui {
    param([string]$Source = "", [string]$Name = "", [string]$PasswordFile = "", [string[]]$Sets = @(), [string]$Secret = "")
    # Ctrl+C anywhere in the flow stops the script; this finally gives the
    # console back (a live table stopped, mouse reporting off, Ctrl+C input
    # mode as it was, the cursor shown) and says so in one line. Twin of
    # _exakit_vs_cancelled.
    $script:EvtFinished = $false
    $script:EvtConnected = $false
    $treat = $false
    try { $treat = [Console]::TreatControlCAsInput } catch { }
    try {
        $code = Invoke-ExakitVsTuiFlow -Source $Source -Name $Name -PasswordFile $PasswordFile -Sets $Sets -Secret $Secret
        $Secret = $null
        $script:EvtFinished = $true
        return $code
    } finally {
        if (-not $script:EvtFinished) {
            Stop-ExakitVsWait
            try { if (Get-Command Stop-ExakitTable -ErrorAction SilentlyContinue) { Stop-ExakitTable } } catch { }
            try { if (Get-Command Disable-ExakitMenuMouse -ErrorAction SilentlyContinue) { Disable-ExakitMenuMouse } } catch { }
            try { [Console]::TreatControlCAsInput = $treat } catch { }
            try { [Console]::Write("$([char]27)[?25h`r`n") } catch { }
            if ($script:EvtConnected) { Info "Cancelled - the sources marked connected above stay connected; nothing else was." }
            else { Info "Cancelled - nothing was connected." }
        }
    }
}

# Invoke-ExakitVsTuiFlow - the flow itself, under Invoke-ExakitVsTui's finally.
function Invoke-ExakitVsTuiFlow {
    param([string]$Source = "", [string]$Name = "", [string]$PasswordFile = "", [string[]]$Sets = @(), [string]$Secret = "")
    # A person at a console: what the picked sources need is said, not asked.
    $script:ExakitVsInteractive = $true
    $script:EvtCols = 80
    try { $script:EvtCols = [Console]::WindowWidth } catch { }
    $w = [Math]::Min($script:EvtCols - 2, 96)
    $script:EvtIn = $w - 4
    $script:EvtOnScreen = 0
    # 1. which sources
    $script:ExakitVsLakehouseCatalog = ""; $script:ExakitVsLakehouseFiles = ""
    if ($Source) {
        $resolved = Invoke-ExakitVsEngine -Arguments @("resolve", $Source)
        Stop-ExakitVsWait
        if ($resolved.Code -ne 0) { [void](Show-ExakitVsLines -Lines $resolved.Lines); return $resolved.Code }
        $picked = @((Get-ExakitVsResultOf $resolved.Lines).connector)
    } else {
        $picked = @(Invoke-ExakitVsPick)
        if ($picked.Count -eq 0) { Info "Nothing was chosen; nothing was changed."; return 5 }
        Add-ExakitVsLakehouseHandoff
    }
    # 2. the details, one panel each; --name, --set and --password-file belong
    # to the one source the command named
    if ($picked.Count -ne 1) { $Name = ""; $PasswordFile = ""; $Sets = @(); $Secret = "" }
    [Console]::Write("`r`n")
    $sources = @()
    $taken = @()
    for ($p = 0; $p -lt $picked.Count; $p++) {
        $src = Invoke-ExakitVsTuiForm -Connector $picked[$p] -Pos ($p + 1) -Total $picked.Count -GivenName $Name `
            -GivenSets $Sets -PasswordFile $PasswordFile -Taken $taken -GivenSecret $Secret
        $Secret = ""
        if ($src -is [string]) {
            if ($src -eq "broken") { return 2 }
            [Console]::Write("`r`n"); Info "Left out: $($picked[$p])"
            continue
        }
        $src.Outcome = ""; $src.Lines = @(); $src.Code = 0; $src.Error = ""; $src.Result = $null
        $sources += $src
        $taken += $src.Name
    }
    if ($sources.Count -eq 0) { Info "Nothing was changed."; return 5 }
    # 3. review: each source's warnings and the plan's own INFO lines, above
    # one table - what each downloads is its Downloads cell - its footer, and
    # one question. This computer's public IP is the menu's Tip line, said
    # here once only when no menu was shown.
    $script:EvtBytes = [double]0; $script:EvtExposed = $false
    $need = @(); $ip = ""
    foreach ($s in $sources) {
        $s.Downloads = ""
        $plan = $s.Plan
        if ($null -eq $plan) { continue }
        $new = @(@($plan.downloads) | Where-Object { -not $_.cached })
        if ($new.Count -gt 0) {
            $size = [double]0; foreach ($d in $new) { $size += [double]$d.bytes }
            $script:EvtBytes += $size
            $mb = "{0:N0} MB" -f ($size / 1e6)
            if ($size -gt 0 -and $size -lt 5e5) { $mb = "<1 MB" }
            $parts = @($new | ForEach-Object { "$($_.role) $($_.version)" }) + @($mb)
            $s.Downloads = $parts -join (" {0} " -f $script:UiMidDot)
        } else { $s.Downloads = "none needed" }
        if ($plan.exposure) { $script:EvtExposed = $true }
        if ($plan.PSObject.Properties["languages"]) { $need += @($plan.languages) }
        if ($plan.PSObject.Properties["public_ip"] -and $plan.public_ip) { $ip = "" + $plan.public_ip }
        foreach ($warning in @($plan.warnings)) { if ($warning) { Warn2 ("{0}: {1}" -f $plan.name, $warning) } }
        foreach ($note in @($s.PlanInfo)) { if ($note) { Info ("{0}: {1}" -f $plan.name, $note) } }
    }
    if ($Source -and $ip) { Info ("Whitelist IP: {0}" -f $ip) }
    $plural = "s"; if ($sources.Count -eq 1) { $plural = "" }
    $t = New-ExakitVsTuiTable -Title ("Connect {0} source{1}" -f $sources.Count, $plural) -Sources $sources
    Show-ExakitTable -Table $t -Cursor 0
    $lines = [int]$t.Lines + (Write-ExakitVsTuiFooter)
    $script:EvtOnScreen = 0
    # No "Connect it now?": picking the sources and filling their forms was
    # the answer, so the review table goes straight on to connect.
    # 4. the database first: a language container a source needs and the
    # database lacks is installed before the table runs, so no row fails for
    # one. Picking the sources was the permission: nothing is asked.
    $over = $lines + $script:EvtOnScreen
    $script:EvtPrepared = @()
    if (Invoke-ExakitVsTuiPrepare -OnScreen $over -Need $need) { $over = 0 }
    # 5. connect: the review table comes alive in place, over itself, its
    # footer - or under what the database was prepared with
    $script:EvtLive = $false
    Invoke-ExakitVsTuiRun -Table $t -Sources $sources -OnScreen $over
    # A language container (a download and a restart), or the restart Docker's
    # DNS repair needs, that the step above did not make: said once, below the
    # table - picking the sources was the permission, so nothing is asked -
    # then those sources run again in a table of their own. A restart made for
    # a language container is the one the DNS repair needed too.
    $restarted = $false
    foreach ($lang in @("java", "rust", "dns")) {
        $wait = @($sources | Where-Object { $_.Outcome -eq $lang })
        if ($wait.Count -eq 0) { continue }
        # Tried before the table and not installed: those sources failed.
        if ($script:EvtPrepared -contains $lang) { foreach ($s in $wait) { $s.Outcome = "failed"; $s.Code = 1 }; continue }
        # The sources it is for, by the connector's name, each once.
        $script:ExakitVsFor = Join-ExakitVsAnd @($wait | ForEach-Object { "" + $_.Label } | Select-Object -Unique)
        [Console]::Write("`r`n")
        $installed = $false
        if ($lang -eq "java") { $installed = Install-ExakitVsJava }
        elseif ($lang -eq "rust") { $installed = Install-ExakitVsRust }
        elseif ($restarted) { $installed = $true }
        else { $installed = Restart-ExakitVsForDns }
        if (-not $installed) { foreach ($s in $wait) { $s.Outcome = "failed"; $s.Code = 1 }; continue }
        if ($lang -ne "dns") { $restarted = $true }
        [Console]::Write("`r`n")
        $again = New-ExakitVsTuiTable -Title "Connect again" -Sources $wait
        Invoke-ExakitVsTuiRun -Table $again -Sources $wait -OnScreen 0
    }
    # What went wrong in the engine's own words, below the finished table.
    [Console]::Write("`r`n")
    $code = 0
    foreach ($s in $sources) {
        if ($s.Outcome -eq "ok") { continue }
        Warn2 "$($s.Name) did not connect:"
        # Under the warning's text (Warn2 prints "      ! "), not back at column 2.
        if ($s.Error) { Write-Host ("        {0} {1}" -f $script:UiCross, $s.Error) -ForegroundColor Red }
        if ($code -eq 0) { $code = [int]$s.Code; if ($code -eq 0) { $code = 1 } }
    }
    $done = @($sources | Where-Object { $_.Outcome -eq "ok" })
    if ($done.Count -gt 0) {
        Show-ExakitVsQueryList -Items @($done | ForEach-Object { @{ Name = $_.Name; Result = $_.Result } })
        Write-Host ""
        Info "Manage: exakit source"
    }
    # Nothing secret outlives the command in this session.
    foreach ($s in $sources) { $s.Secret = $null; $s.Storage = $null }
    return $code
}

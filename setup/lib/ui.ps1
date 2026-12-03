# ui.ps1 - shared visual layer for the installer (Windows / PowerShell path).
#
# Function-for-function twin of setup/lib/ui.sh: the EXASOL wordmark banner,
# colour palette, status glyphs, an animated braille spinner with elapsed
# timing, a progress bar, and auto-width panels. The wordmark lines and glyphs
# are byte-identical to ui.sh so the banner is the same on macOS, Linux/WSL,
# and Windows.
#
# Targets Windows PowerShell 5.1 and PowerShell 7+ (no ternary, no ??). Dot-
# sourced by exakit-common.ps1 and by install.ps1.
#
# Design rules mirror ui.sh:
#   * Fancy output (colour + Unicode + animation) is used ONLY on an
#     interactive terminal with VT/ANSI enabled; redirected / non-interactive
#     output falls back to plain ASCII with no escapes.
#   * The command execution in Invoke-ExakitLogged is NOT restructured to add
#     the spinner - the spinner animates in a background runspace, so a broken
#     spinner can never break an install.

$script:UiEsc = [char]27

# --- console + capability detection -----------------------------------------
# Force UTF-8 output so the wordmark/box glyphs render, and try to turn on
# ANSI/VT processing (needed for colour on Windows PowerShell 5.1 conhost).
# Sets $script:UiFancy. Safe to call more than once.
function Initialize-ExakitConsole {
    try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
    # $OutputEncoding encodes what PowerShell pipes INTO native commands'
    # stdin, so it must be a BOM-LESS UTF-8: the static [Text.Encoding]::UTF8
    # instance emits a U+FEFF preamble, which Windows PowerShell 5.1's pipe
    # writer prepends to the piped stream. Exasol rejects U+FEFF in SQL text
    # ("character is not allowed within unquoted identifier"). Note this alone
    # does NOT make stdin-piping SQL safe on 5.1 - its pipe writer adds a
    # second BOM of its own regardless of $OutputEncoding (observed under the
    # system-wide UTF-8 codepage 65001) - which is why SQL files are fed to
    # exapump as raw bytes instead (see Invoke-ExapumpSqlFileCapture).
    try { $global:OutputEncoding    = New-Object System.Text.UTF8Encoding $false } catch { }

    $vt = $false
    try {
        if (-not ("Exakit.Vt" -as [type])) {
            Add-Type -Namespace Exakit -Name Vt -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError=true)]
public static extern System.IntPtr GetStdHandle(int nStdHandle);
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern bool GetConsoleMode(System.IntPtr h, out uint mode);
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern bool SetConsoleMode(System.IntPtr h, uint mode);
'@ | Out-Null
        }
        $h = [Exakit.Vt]::GetStdHandle(-11)   # STD_OUTPUT_HANDLE
        $mode = [uint32]0
        if ([Exakit.Vt]::GetConsoleMode($h, [ref]$mode)) {
            $mode = $mode -bor 0x0004          # ENABLE_VIRTUAL_TERMINAL_PROCESSING
            $vt = [Exakit.Vt]::SetConsoleMode($h, $mode)
        }
    } catch { $vt = $false }

    $script:UiVt = $vt
    $redirected = $false
    try { $redirected = [Console]::IsOutputRedirected } catch { $redirected = $false }
    $script:UiFancy = ($vt -and -not $redirected -and -not $env:NO_COLOR -and $env:EXAKIT_NO_FANCY -ne "1")
    Set-ExakitPalette
}

# --- palette & glyphs -------------------------------------------------------
function Set-ExakitPalette {
    $e = $script:UiEsc
    if ($script:UiFancy) {
        $script:UiReset="${e}[0m"; $script:UiBold="${e}[1m"; $script:UiDim="${e}[2m"
        $script:UiAccent="${e}[38;5;35m"
        $script:UiGreen="${e}[38;5;77m"; $script:UiFg="${e}[39m"
        $script:UiOk="${e}[1;32m"; $script:UiWarn="${e}[1;33m"; $script:UiErr="${e}[1;31m"
        $script:UiInfo="${e}[1;34m"; $script:UiAsk="${e}[1;36m"
    } else {
        $script:UiReset=""; $script:UiBold=""; $script:UiDim=""; $script:UiAccent=""
        $script:UiGreen=""; $script:UiFg=""
        $script:UiOk=""; $script:UiWarn=""; $script:UiErr=""; $script:UiInfo=""; $script:UiAsk=""
    }
    # Glyphs rely on the UTF-8 console set above; fall back to ASCII when we
    # could not establish a fancy terminal at all.
    if ($script:UiFancy) {
        $script:UiTick="✓"; $script:UiCross="✗"; $script:UiBullet="•"; $script:UiArrow="▸"
        $script:UiHr="─"; $script:UiTL="╭"; $script:UiTR="╮"; $script:UiBL="╰"; $script:UiBR="╯"; $script:UiVB="│"
        $script:UiTee="├─"; $script:UiCorner="└─"
        $script:UiBarFull="█"; $script:UiBarEmpty="░"
        # Eighths of a block: the frontier cell of a progress bar, so a forty-cell
        # bar has 320 positions instead of 40 and every percent shows on screen.
        # Index 0 is a space - an empty frontier when there is no fraction to
        # draw, which keeps the dim remainder unbroken. Twin of
        # UI_PROGRESS_EIGHTHS in ui.sh; the glyphs live HERE because this is the
        # one .ps1 with a BOM (see ps-encoding-guard).
        $script:UiProgressEighths = @(' ','▏','▎','▍','▌','▋','▊','▉')
        # The separator ui.sh types inline, as in "completed · 8 tables, 173,745
        # rows". It lives in the palette because every other .ps1 has to stay pure
        # ASCII (see tests/ps-encoding-guard.sh), so a caller that wants the same
        # glyph has to be handed it rather than type it.
        $script:UiMidDot = "·"
        # The truncation marker, for the same reason: a caller that has to cut a
        # cell to the column (the add-on Status cell) cannot type this byte in its
        # own file. Its LENGTH differs between the palettes, so every user of it
        # measures rather than assumes.
        $script:UiEllipsis = "…"
    } else {
        $script:UiTick="+"; $script:UiCross="x"; $script:UiBullet="-"; $script:UiArrow=">"
        $script:UiHr="-"; $script:UiTL="+"; $script:UiTR="+"; $script:UiBL="+"; $script:UiBR="+"; $script:UiVB="|"
        $script:UiTee="|-"; $script:UiCorner='`-'
        $script:UiBarFull="#"; $script:UiBarEmpty="."
        $script:UiProgressEighths = @(' ',' ',' ',' ',' ',' ',' ',' ')
        $script:UiMidDot = "-"
        $script:UiEllipsis = "..."
    }
}

# EXASOL wordmark (ANSI Shadow) - segments mirror ui.sh's UI_WM_* so the "X"
# gets the logo's two-tone look (green left strokes + crossing peak; the rest
# in the terminal's default colour).
$script:UiWmE  = @('███████╗','██╔════╝','█████╗  ','██╔══╝  ','███████╗','╚══════╝')
$script:UiWmXL = @('██╗ ','╚██╗',' ╚███',' ██╔','██╔╝','╚═╝ ')
$script:UiWmXR = @(' ██╗','██╔╝','╔╝ ','██╗ ',' ██╗',' ╚═╝')
$script:UiWmR  = @(
' █████╗ ███████╗ ██████╗ ██╗',
'██╔══██╗██╔════╝██╔═══██╗██║',
'███████║███████╗██║   ██║██║',
'██╔══██║╚════██║██║   ██║██║',
'██║  ██║███████║╚██████╔╝███████╗',
'╚═╝  ╚═╝╚══════╝ ╚═════╝ ╚══════╝'
)

$script:UiBoxW = 58

# Initialise on load so callers can use the palette immediately.
Initialize-ExakitConsole

# --- primitive helpers ------------------------------------------------------
# Both roots, longest match wins, compared ordinally.
#
# Two bugs in one line, and they cancelled out into "the shortening just stops
# working". Every path the kit prints is built from %USERPROFILE%, so on a
# domain machine nothing ever matched $HOME and users saw the full path
# everywhere. And String.StartsWith(string) is culture-sensitive AND
# case-sensitive, so even on a single-profile machine a path that differs only
# in case - routine on a case-insensitive filesystem - did not match either.
function Get-ExakitTilde([string]$Path) {
    if (-not $Path) { return $Path }
    $roots = @()
    if ($env:USERPROFILE) { $roots += $env:USERPROFILE }
    if ($HOME) { $roots += $HOME }
    $best = ""
    foreach ($r in $roots) {
        if ($r -and $Path.StartsWith($r, [System.StringComparison]::OrdinalIgnoreCase) -and
            $r.Length -gt $best.Length) { $best = $r }
    }
    if ($best) { return "~" + $Path.Substring($best.Length) }
    return $Path
}

# Write-ExakitBanner <title> <subtitle>
function Write-ExakitBanner {
    param([string]$Title = "Exasol Personal Local Starter Kit", [string]$Subtitle = "")
    Write-Host ""
    if ($script:UiFancy) {
        for ($i = 0; $i -lt 6; $i++) {
            Write-Host ("  {0}{1}{2}{3}{4}{5}{6}" -f `
                ($script:UiBold + $script:UiFg), $script:UiWmE[$i], `
                $script:UiGreen, $script:UiWmXL[$i], `
                $script:UiFg, ($script:UiWmXR[$i] + $script:UiWmR[$i]), `
                $script:UiReset)
        }
        Write-Host ""
    }
    Write-Host ("  {0}{1}{2}" -f $script:UiBold, $Title, $script:UiReset)
    if ($Subtitle) { Write-Host ("  {0}{1}{2}" -f $script:UiDim, $Subtitle, $script:UiReset) }
    Write-Host ""
}

# --- fixed-width box --------------------------------------------------------
function Write-ExakitBoxTop([string]$Title) {
    $t = " $Title "
    $fill = $script:UiBoxW - $t.Length - 1
    if ($fill -lt 0) { $fill = 0 }
    Write-Host ("  {0}{1}{2}{3}{4}{5}{6}" -f `
        $script:UiAccent, ($script:UiTL + $script:UiHr), ($script:UiReset + $script:UiBold + $t + $script:UiReset), `
        $script:UiAccent, ($script:UiHr * $fill), $script:UiTR, $script:UiReset)
}
function Write-ExakitBoxLine([string]$Text) {
    $pad = $script:UiBoxW - $Text.Length - 2
    if ($pad -lt 0) { $pad = 0 }
    Write-Host ("  {0} {1}{2} {3}" -f `
        ($script:UiAccent + $script:UiVB + $script:UiReset), $Text, (" " * $pad), `
        ($script:UiAccent + $script:UiVB + $script:UiReset))
}
function Write-ExakitBoxBottom {
    Write-Host ("  {0}{1}{2}{3}" -f $script:UiAccent, $script:UiBL, ($script:UiHr * $script:UiBoxW), ($script:UiBR + $script:UiReset))
}

# --- auto-width panel (sizes to the longest line) ---------------------------
$script:UiPanelTitle = ""
# Write-ExakitLink <url> [text] - a terminal hyperlink (OSC 8): clickable text
# that opens <url>. Falls back to plain text when the session is not rendering
# rich output. Windows Terminal, VS Code's terminal, and modern PowerShell
# hosts render it; older consoles show the visible text.
function Write-ExakitLink {
    param([Parameter(Mandatory)][string]$Url, [string]$Text = "")
    if (-not $Text) { $Text = $Url }
    if ($script:UiFancy) {
        return ([char]27 + "]8;;" + $Url + [char]27 + "\" + $Text + [char]27 + "]8;;" + [char]27 + "\")
    }
    return $Text
}

# Get-ExakitVisibleLength <string> - character length ignoring escape sequences
# (CSI colour + OSC 8 hyperlink), so a panel line carrying either still lines up.
function Get-ExakitVisibleLength {
    param([AllowEmptyString()][string]$Text)
    $esc = [char]27
    $clean = [regex]::Replace($Text, [regex]::Escape($esc) + "\[[0-9;]*m", "")
    $clean = [regex]::Replace($clean, [regex]::Escape($esc) + "\]8;;[^" + [regex]::Escape($esc) + [char]7 + "]*(" + [char]7 + "|" + [regex]::Escape($esc) + "\\)", "")
    return $clean.Length
}

$script:UiPanelLines = @()
function Start-ExakitPanel([string]$Title) { $script:UiPanelTitle = $Title; $script:UiPanelLines = @() }
function Write-ExakitPanelLine([string]$Text) { $script:UiPanelLines += $Text }
function Complete-ExakitPanel {
    $w = $script:UiPanelTitle.Length + 1
    foreach ($l in $script:UiPanelLines) { $ll = Get-ExakitVisibleLength $l; if ($ll -gt $w) { $w = $ll } }
    $w = $w + 2
    $t = " $($script:UiPanelTitle) "
    $fill = $w - $t.Length - 1
    if ($fill -lt 0) { $fill = 0 }
    Write-Host ("  {0}{1}{2}{3}{4}{5}{6}" -f `
        $script:UiAccent, ($script:UiTL + $script:UiHr), ($script:UiReset + $script:UiBold + $t + $script:UiReset), `
        $script:UiAccent, ($script:UiHr * $fill), $script:UiTR, $script:UiReset)
    foreach ($l in $script:UiPanelLines) {
        $pad = $w - (Get-ExakitVisibleLength $l) - 2
        if ($pad -lt 0) { $pad = 0 }
        Write-Host ("  {0} {1}{2} {3}" -f `
            ($script:UiAccent + $script:UiVB + $script:UiReset), $l, (" " * $pad), `
            ($script:UiAccent + $script:UiVB + $script:UiReset))
    }
    Write-Host ("  {0}{1}{2}{3}" -f $script:UiAccent, $script:UiBL, ($script:UiHr * $w), ($script:UiBR + $script:UiReset))
}

# --- spinner (background runspace) ------------------------------------------
# The spinner animates in a separate runspace writing directly to the console.
# The foreground keeps running the real command (its output goes to the log,
# not the console), so there is a single console writer during the spin. If
# anything about the runspace misbehaves it is swallowed - never fatal.
$script:UiSpinPs = $null
$script:UiSpinRs = $null
$script:UiSpinFlag = $null

# Write-ExakitRule - a dim full-width divider, with a blank line either side.
#
# For the seam between two parts of a run: the install is finished and something
# else is being asked. Sized to the console so it reads as a break rather than as
# content. Twin of ui_rule in ui.sh.
function Write-ExakitRule {
    $width = 76
    try { $width = [Console]::WindowWidth - 4 } catch { $width = 76 }
    if ($width -gt 76) { $width = 76 }
    if ($width -lt 8) { $width = 8 }
    Write-Host ""
    Write-Host ("  {0}{1}{2}" -f $script:UiDim, ($script:UiHr * $width), $script:UiReset)
    Write-Host ""
}

# ONE animation at a time. There is a single line being redrawn, so a second
# request to animate is a no-op rather than a second painter. This is what lets a
# progress line survive the work underneath it: a dataset load paints its own bar
# and then calls exapump through Invoke-ExakitLogged, which asks for a spinner of
# its own; without the counter that call's Stop would kill the bar after the
# first file. Twin of _UI_SPIN_NESTED in ui.sh.
$script:UiSpinNested = 0
# Declared HERE, next to the counter it participates in, and again with the rest
# of the table state further down: the two Start- functions below read it, so it
# has to exist before the table section is reached.
$script:UiTableLive = $false

# ONE ITEM OF A GROUPED STEP. A step that shows several items under one heading
# (the installer's "Setup Utilities": exapump, then the database features) draws
# each item's spinner one level in, at the item column, and names the item ahead
# of what it is doing right now: "exapump  downloading (3s)". The caller sets
# both for the length of the item and clears them after; empty, the spinner is
# drawn exactly as before. Twins of _UI_SPIN_INDENT / _UI_SPIN_PREFIX in ui.sh.
$script:UiSpinIndent = "  "
$script:UiSpinPrefix = ""

# A GROUPED STEP DRAWN AS A BAR. "Setup Utilities" shows the item running now
# as TWO lines under the ticks of the items already done: the count and the
# item's name lead, the bar and the time sit at a FIXED column
# (Get-ExakitStepBarGeometry) that the ticks above share, and the second line is
# whatever the item's own code says it is doing now (its Start-ExakitSpinner
# calls, which only set the words while the bar runs), dim, under the name and
# cut to the console's width. The second line is drawn even while empty, so
# every frame is the same two lines and the stop clears exactly those.
# Pause/resume do nothing under a bar: the item's own lines are held anyway.
# Display only. Twins: ui_bar_begin / ui_bar_end in ui.sh.
$script:UiBarActive = $false
$script:UiBarTitle = ""
# The time column and the detail's width of the bar drawn last. They outlive
# the bar on purpose: Complete-ExakitStepItem lines its tick up with them after
# the bar is gone. 0: no bar was drawn, and the tick keeps its own padding.
$script:UiBarTCol = 0
$script:UiBarDMax = 0
# Get-ExakitStepBarGeometry <columns> - @(time column, bar width) for the bar's
# first line. The time sits at column 65 wherever there is room for it; a
# narrower console pulls it in, keeping seven columns for "(999s)" plus ONE
# COLUMN LEFT UNWRITTEN (a line that fills the last cell wraps the next \r a row
# lower). The bar keeps its twenty cells until the name would have fewer than
# eight columns, then gives them up down to eight. Twin of _ui_bar_geometry.
function Get-ExakitStepBarGeometry([int]$Cols) {
    $t = $Cols - 8
    if ($t -gt 65) { $t = 65 }
    $bw = 20
    # name column (4 + "1/3  ") + at least 8 for the name + a 2-column gap +
    # the bar + the space before the time.
    $room = $t - 1 - $bw - 2 - 9
    if ($room -lt 8) {
        $bw = $bw - (8 - $room)
        if ($bw -lt 8) { $bw = 8 }
    }
    return @($t, $bw)
}
# Get-ExakitStepBarLayout - the bar's two lines for one item: Line1 (indent,
# count, the name cut with an ellipsis when it would reach the bar, the bar and
# a space: everything but the time, the time column wide), DInd (the second
# line's indent, under the name), DMax (how much detail fits after it) and
# TCol. Twin of _ui_bar_layout.
function Get-ExakitStepBarLayout([string]$Indent, [int]$Done, [int]$Total, [string]$Title, [int]$Cols) {
    if ($Total -lt 1) { $Total = 1 }
    if ($Done -gt $Total) { $Done = $Total }
    # The count names the item running now (1/3 while the first runs); the
    # bar's fill stays what is done.
    $cur = $Done + 1; if ($cur -gt $Total) { $cur = $Total }
    $g = Get-ExakitStepBarGeometry $Cols
    $tcol = $g[0]; $bw = $g[1]
    $lead = "{0}{1}/{2}  " -f $Indent, $cur, $Total
    $bcol = $tcol - 1 - $bw
    $room = $bcol - 2 - $lead.Length
    if ($room -lt 1) { $room = 1 }
    $name = $Title
    if ($name.Length -gt $room) {
        $keep = $room - 1
        if ($keep -lt 1) { $keep = 1 }
        $name = $name.Substring(0, $keep) + $script:UiEllipsis
    }
    $pad = $bcol - $lead.Length - $name.Length
    if ($pad -lt 2) { $pad = 2 }
    $line1 = $lead + $name + (" " * $pad) + (Get-ExakitBar -Pct ([int]($Done * 100 / $Total)) -Width $bw) + " "
    return @{ Line1 = $line1; DInd = (" " * $lead.Length); DMax = ($Cols - 1 - $lead.Length); TCol = $tcol }
}
function Start-ExakitStepBar([int]$Done, [int]$Total, [string]$Title) {
    $script:UiBarActive = $false
    $script:UiBarTitle = $Title
    $script:UiBarTCol = 0
    $script:UiBarDMax = 0
    if (-not $script:UiFancy) { return }
    if ($script:UiTableLive) { return }
    $cols = 80
    try { if ([Console]::WindowWidth -gt 0) { $cols = [Console]::WindowWidth } } catch { }
    if ($cols -lt 30) { return }
    if ($null -ne $script:UiSpinFlag) { Stop-ExakitSpinnerAll }
    # Laid out once: the first line does not change while the item runs.
    $lay = Get-ExakitStepBarLayout $script:UiSpinIndent $Done $Total $Title $cols
    try {
        $script:UiSpinFlag = [hashtable]::Synchronized(@{ Run = $true; Label = $lay.Line1; Sub = ""; T0 = (Get-Date); DInd = $lay.DInd; Rows = 2 })
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('flag', $script:UiSpinFlag)
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            $e = [char]27
            while ($flag.Run) {
                $el = [int]((Get-Date) - $flag.T0).TotalSeconds
                # Both lines in one write, from the first line's start and back
                # to it: no frame ends a row lower than it began.
                [Console]::Write("`r$($flag.Label)${e}[2m(${el}s)${e}[0m${e}[K`n`r$($flag.DInd)${e}[2m$($flag.Sub)${e}[0m${e}[K${e}[1A`r")
                Start-Sleep -Milliseconds 200
            }
        })
        [Console]::Write("$($script:UiEsc)[?25l")
        $script:UiSpinPs = $ps
        $script:UiSpinRs = $rs
        $script:UiSpinNested = 0
        $script:UiBarActive = $true
        $script:UiBarTCol = $lay.TCol
        $script:UiBarDMax = $lay.DMax
        [void]$ps.BeginInvoke()
    } catch {
        $script:UiSpinFlag = $null; $script:UiSpinPs = $null; $script:UiSpinRs = $null; $script:UiBarActive = $false
    }
}
function Stop-ExakitStepBar {
    $script:UiBarTitle = ""
    if (-not $script:UiBarActive) { return }
    $script:UiBarActive = $false
    Stop-ExakitSpinnerAll
}
# Get-ExakitStepBarTickWidth - how wide an item's tick line pads its title so
# its time lands in the bar's time column: "    + " is six columns and a space
# precedes the time. 0 when no bar was drawn. Twin of ui_bar_tick_width.
function Get-ExakitStepBarTickWidth {
    if ($script:UiBarTCol -le 0) { return 0 }
    return ($script:UiBarTCol - 7)
}
# Set-ExakitStepBarSub - what the item is doing now. The item's own name is
# already on the bar, so a label that is just that name says nothing new.
function Set-ExakitStepBarSub([string]$Label) {
    if (-not $script:UiBarActive -or $null -eq $script:UiSpinFlag) { return }
    if ($Label -and $script:UiBarTitle -and $Label.StartsWith($script:UiBarTitle)) { $Label = "" }
    if ($Label) { $Label = $Label.Substring(0, 1).ToLowerInvariant() + $Label.Substring(1) }
    # Cut to the second line's width here, once, rather than in every frame.
    if ($script:UiBarDMax -gt 1 -and $Label.Length -gt $script:UiBarDMax) {
        $Label = $Label.Substring(0, $script:UiBarDMax - 1) + $script:UiEllipsis
    }
    try { $script:UiSpinFlag.Sub = $Label } catch { }
}

function Start-ExakitSpinner([string]$Label) {
    if (Get-Command Set-ExakitAddonActivity -ErrorAction SilentlyContinue) { Set-ExakitAddonActivity -Message $Label }
    # A step bar owns the line: say the words on it, keep the count.
    if ($script:UiBarActive) { Set-ExakitStepBarSub $Label; $script:UiSpinNested++; return }
    # A live table is the same single slot: it is already redrawing these rows, so
    # a spinner underneath it takes a reference and draws nothing. Without this a
    # dataset load's first Invoke-ExakitLogged would paint a spinner over the
    # table, and its Stop would then tear the table down.
    if ($null -ne $script:UiSpinFlag -or $script:UiTableLive) { $script:UiSpinNested++; return }
    if (-not $script:UiFancy) { return }
    # An item's spinner says the item first. A label that already starts with it
    # (the item's own name, or one Resume-ExakitSpinner hands back) is used as it
    # is, so a pause and resume never names the item twice.
    if ($script:UiSpinPrefix) {
        if (-not $Label) { $Label = $script:UiSpinPrefix }
        elseif (-not $Label.StartsWith($script:UiSpinPrefix)) {
            $Label = $script:UiSpinPrefix + "  " + $Label.Substring(0, 1).ToLowerInvariant() + $Label.Substring(1)
        }
    }
    # A live label (Start-ExakitSpinnerLive) is what every spinner of that job
    # says, and its start is where they all count from. Twin of the same in
    # ui_spin_begin.
    $live = $null
    $t0 = Get-Date
    if ($null -ne $script:UiSpinLive -and -not $script:UiSpinPrefix) { $live = $script:UiSpinLive; $t0 = $live.T0 }
    try {
        $script:UiSpinFlag = [hashtable]::Synchronized(@{ Run = $true; Label = $Label; T0 = $t0; Indent = $script:UiSpinIndent; Live = $live; Cols = 80 })
        # The window's width, once: a frame wider than it wraps, and every frame
        # after it stacks one more copy of the line. Twin of ui_spin_begin.
        try { if ([Console]::WindowWidth -gt 0) { $script:UiSpinFlag.Cols = [Console]::WindowWidth } } catch { }
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('flag', $script:UiSpinFlag)
        $rs.SessionStateProxy.SetVariable('liveTextSource', ${function:Get-ExakitLiveText}.ToString())
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            $frames = @('⠋','⠙','⠹','⠸','⠼','⠴','⠦','⠧','⠇','⠏')
            $e = [char]27
            $i = 0
            # A download under a live label: its size, total and speed join the
            # words every second frame. Samples at the first look after each
            # whole second turns; the first, partial second is never one; the
            # speed is over the last two seconds. Twin of _ui_live_progress.
            $liveText = [scriptblock]::Create($liveTextSource)
            $n = 0; $watched = ""; $sec = $null; $smp = @(); $tenths = $null; $text = $null
            while ($flag.Run) {
                $el = [int]((Get-Date) - $flag.T0).TotalSeconds
                $label = $flag.Label
                $live = $flag.Live
                if ($null -ne $live) {
                    $label = $live.Base
                    if ($live.Say) { $label = "$label $($live.Mid) $($live.Say)" }
                    $w = "" + $live.Watch
                    if ($w -ne $watched) { $watched = $w; $sec = $null; $smp = @(); $tenths = $null; $text = $null }
                    if ($w) {
                        $n++
                        if ($n % 2 -eq 1) {
                            try {
                                if ($live.Total -lt 0 -and $null -ne $live.HeadAr -and $live.HeadAr.IsCompleted) {
                                    $len = 0
                                    try { $r = $live.HeadReq.EndGetResponse($live.HeadAr); $len = $r.ContentLength; $r.Close() } catch { }
                                    if ($len -gt 0) { $live.Total = $len } else { $live.Total = 0 }
                                    $live.HeadAr = $null
                                }
                                $fi = New-Object System.IO.FileInfo $w
                                if ($fi.Exists) {
                                    $b = [int64]$fi.Length
                                    $now = [int64][Math]::Floor([DateTime]::UtcNow.Ticks / 10000000)
                                    if ($null -eq $sec) { $sec = $now }
                                    elseif ($now -ne $sec) {
                                        $sec = $now
                                        $smp = @($smp + ,@($now, $b))
                                        if ($smp.Count -gt 3) { $smp = @($smp[($smp.Count - 3)..($smp.Count - 1)]) }
                                        $old = $smp[0]
                                        if ($now -gt $old[0]) {
                                            $d = $b - $old[1]; if ($d -lt 0) { $d = 0 }
                                            $dt = $now - $old[0]
                                            $tenths = [int64][Math]::Floor(($d * 10 + 500000 * $dt) / (1000000 * $dt))
                                        }
                                    }
                                    $tot = $null
                                    if ($live.Total -gt 0) { $tot = $live.Total }
                                    $text = & $liveText $label $b $tot $tenths $live.Mid
                                }
                            } catch { }
                        }
                        if ($text) { $label = $text }
                    }
                }
                # The words cut to the window with an ellipsis: the indent, the
                # frame and two spaces, "(<n>s)", and the last column kept free.
                if ($label) {
                    $room = $flag.Cols - ("" + $flag.Indent).Length - 4 - ("" + $el).Length - 3
                    if ($label.Length -gt $room) {
                        $keep = $room - 1
                        if ($keep -lt 1) { $keep = 1 }
                        if ($keep -gt $label.Length) { $keep = $label.Length }
                        $label = $label.Substring(0, $keep) + "…"
                    }
                }
                # No label: the spinner alone (the heading above says what is coming). Twin of ui_spin_begin "".
                if ($label) { [Console]::Write("`r$($flag.Indent)${e}[38;5;35m$($frames[$i])${e}[0m $label ${e}[2m(${el}s)${e}[0m${e}[K") }
                else { [Console]::Write("`r$($flag.Indent)${e}[38;5;35m$($frames[$i])${e}[0m${e}[K") }
                $i = ($i + 1) % 10
                Start-Sleep -Milliseconds 90
            }
        })
        [Console]::Write("$($script:UiEsc)[?25l")   # hide cursor
        $script:UiSpinPs = $ps
        $script:UiSpinRs = $rs
        [void]$ps.BeginInvoke()
    } catch {
        $script:UiSpinFlag = $null; $script:UiSpinPs = $null; $script:UiSpinRs = $null
    }
}

function Stop-ExakitSpinner {
    # Give back a reference taken while something else owned the line; only the
    # call that actually started the animation stops it.
    if ($script:UiSpinNested -gt 0) {
        $script:UiSpinNested--
        if ($script:UiBarActive) { Set-ExakitStepBarSub "" }
        return
    }
    if ($null -eq $script:UiSpinFlag) { return }
    $script:UiBarActive = $false
    # The bar is two lines: clear from its first to the end of the screen.
    $clr = "[K"
    try { if ($script:UiSpinFlag.Rows -eq 2) { $clr = "[J" } } catch { }
    try { $script:UiSpinFlag.Run = $false; Start-Sleep -Milliseconds 110 } catch { }
    try { if ($script:UiSpinPs) { $script:UiSpinPs.Stop(); $script:UiSpinPs.Dispose() } } catch { }
    try { if ($script:UiSpinRs) { $script:UiSpinRs.Close(); $script:UiSpinRs.Dispose() } } catch { }
    $script:UiSpinPs = $null; $script:UiSpinRs = $null; $script:UiSpinFlag = $null
    try { [Console]::Write("`r$($script:UiEsc)$clr$($script:UiEsc)[?25h") } catch { }  # clear line, restore cursor
}

# Stop-ExakitSpinnerAll - the line is wanted NOW (a table is about to be drawn
# by someone else, Python included): stop the animation whatever references are
# still out, and clear its line. A reference taken by a nested Start and never
# given back made Stop-ExakitSpinner only count down, and the owner's last frame
# stayed frozen above the add-ons table. Twin of ui_spin_end_all in ui.sh.
function Stop-ExakitSpinnerAll {
    $script:UiSpinNested = 0
    Stop-ExakitSpinner
}

# Suspend-ExakitSpinner / Resume-ExakitSpinner - print a line without losing the
# spinner. Twins of ui_spin_pause / ui_spin_resume in ui.sh.
#
# A spinner OWNS its line and rewrites it every 90ms, so anything printed while
# it runs lands in the middle of that line rather than on a row of its own. The
# uninstall showed it plainly: three add-on outcomes appended themselves to
# "Removing the kit (4s)" instead of standing under it.
#
# Resuming restores the ORIGINAL start time, so the elapsed counter carries on
# instead of restarting at (0s) every time something prints. The runspace reads
# Label and T0 out of the synchronized hashtable while it runs, so putting T0
# back after the restart is enough. Only the owner pauses, and only when nothing
# else holds a reference -- a nested caller is not this one's to stop.
$script:UiSpinPaused = $false
$script:UiSpinPausedLabel = ""
$script:UiSpinPausedT0 = $null
function Suspend-ExakitSpinner {
    $script:UiSpinPaused = $false
    if ($script:UiBarActive) { return }
    if ($script:UiSpinNested -gt 0) { return }
    if ($null -eq $script:UiSpinFlag) { return }
    $script:UiSpinPausedLabel = [string]$script:UiSpinFlag.Label
    $script:UiSpinPausedT0 = $script:UiSpinFlag.T0
    $script:UiSpinPaused = $true
    Stop-ExakitSpinner
}
function Resume-ExakitSpinner {
    if (-not $script:UiSpinPaused) { return }
    $script:UiSpinPaused = $false
    Start-ExakitSpinner $script:UiSpinPausedLabel
    if ($null -ne $script:UiSpinFlag -and $null -ne $script:UiSpinPausedT0) {
        try { $script:UiSpinFlag.T0 = $script:UiSpinPausedT0 } catch { }
    }
}

# Set-ExakitSpinnerLabel - the same spinner line, now saying what it does next,
# with a fresh counter. The runspace reads Label and T0 from the synchronized
# hashtable on every frame, so changing them is enough. Only the owner relabels;
# no spinner of our own (plain mode, or a nested caller): nothing.
# Twin of ui_spin_relabel in ui.sh.
function Set-ExakitSpinnerLabel([string]$Label) {
    if ($script:UiBarActive) { Set-ExakitStepBarSub $Label; return }
    if ($script:UiSpinNested -gt 0) { return }
    if ($null -eq $script:UiSpinFlag) { return }
    try { $script:UiSpinFlag.Label = $Label; $script:UiSpinFlag.T0 = (Get-Date) } catch { }
}

# Start-ExakitSpinnerLive <words> - ONE JOB, SEVERAL SPINNERS, ONE LINE: the
# launcher download is a download, a checksum and (from GitHub) an unpack,
# each under a spinner of its own. With a live label every one of them says the
# job's words, then " · " and the phase, and counts from the job's start:
#
#   ⠴ Downloading Exasol launcher v2.5.0 · 96 / 227 MB · 11.2 MB/s (9s)
#   ⠴ Downloading Exasol launcher v2.5.0 · verifying checksum (19s)
#
# Each spinner still clears its line when it stops, so none of it stays on
# screen. The animator reads the hashtable every frame, so a phase changes a
# running spinner too. A grouped item (its prefix leads the line), or no
# console that animates: nothing changes. Twins: ui_spin_live_begin /
# ui_spin_live_say / ui_spin_live_watch / ui_spin_live_end in ui.sh.
$script:UiSpinLive = $null
function Start-ExakitSpinnerLive([string]$Base) {
    $script:UiSpinLive = [hashtable]::Synchronized(@{ Base = $Base; Say = ""; Watch = ""; Total = -1; T0 = (Get-Date); Mid = $script:UiMidDot; HeadReq = $null; HeadAr = $null })
}
# Set-ExakitSpinnerLiveSay <phase> - the words after " · "; empty: the job's
# words alone.
function Set-ExakitSpinnerLiveSay([string]$Say) {
    if ($null -ne $script:UiSpinLive) { $script:UiSpinLive.Say = $Say }
}
# Set-ExakitSpinnerLiveWatch <file> - the file a download is writing: the
# spinner shows how much has arrived, of how much (Total, once a HEAD answers;
# Get-ExakitFileLive asks it) and how fast. Empty: watch nothing.
function Set-ExakitSpinnerLiveWatch([string]$Path) {
    if ($null -eq $script:UiSpinLive) { return }
    $script:UiSpinLive.Total = -1
    $script:UiSpinLive.Watch = $Path
}
function Stop-ExakitSpinnerLive {
    $live = $script:UiSpinLive
    $script:UiSpinLive = $null
    if ($null -ne $live -and $null -ne $live.HeadReq) { try { $live.HeadReq.Abort() } catch { } }
}
# Get-ExakitLiveText <base> <bytes> <total-bytes|$null> <speed-tenths|$null>
# [<separator>] - the label while a download runs: "<base> · 96 / 227 MB ·
# 11.2 MB/s"; no total known: "<base> · 96 MB · 11.2 MB/s"; no speed yet: the
# size alone. Megabytes as macOS Finder counts them, the same on every
# platform: decimal, 1 MB = 1,000,000 bytes, whole and rounded; the speed to
# one decimal. Self-contained: the animator's runspace runs a copy of it. Twin
# of ui_live_text.
function Get-ExakitLiveText {
    param($Base, $Bytes, $Total, $Tenths, $Mid)
    if (-not $Mid) { $Mid = [string][char]0x00B7 }
    $t = "$Base $Mid " + [int64][Math]::Floor(([int64]$Bytes + 500000) / 1000000)
    if ($null -ne $Total -and "$Total" -ne "") { $t += " / " + [int64][Math]::Floor(([int64]$Total + 500000) / 1000000) }
    $t += " MB"
    if ($null -ne $Tenths -and "$Tenths" -ne "") {
        $tt = [int64]$Tenths
        $t += " $Mid " + [int64][Math]::Floor($tt / 10) + "." + ($tt % 10) + " MB/s"
    }
    return $t
}

function Restore-ExakitCursor { Disable-ExakitMenuMouse; if ($script:UiFancy) { try { [Console]::Write("$($script:UiEsc)[?25h") } catch { } } }

# --- mouse in the menus -------------------------------------------------------
# A click on a row of Read-ExakitCheckboxMenu or Invoke-ExakitTableMenu ticks or
# unticks it, the same as Space on it; only Enter moves on. Twin of ui_mouse_on /
# _ui_menu_key in ui.sh. Windows only (the shell menus serve macOS and Linux):
# the console is put in virtual-terminal input mode, so a click arrives as an SGR
# report (ESC [< b ; x ; y M) and the arrows as ESC [ A / B, and QuickEdit is
# switched off - it takes a click for the start of a text selection. Its own
# mode is given back by Disable-ExakitMenuMouse (and Restore-ExakitCursor, on
# the way out of a failed run). EXAKIT_NO_MOUSE=1 keeps it off.
#
# The wheel belongs to the console: the first wheel report hands the mouse back,
# so the screen scrolls as it always does, and clicks are re-armed after two
# quiet seconds or with the next key - as in ui.sh.
$script:UiMouse = $null
# The ? key of Invoke-ExakitTableMenu: a scriptblock its caller sets (UI_TABLE_HELP).
$script:UiTableHelp = $null
function Enable-ExakitMenuMouse {
    if (-not $script:UiFancy -or $env:EXAKIT_NO_MOUSE -eq '1' -or $null -ne $script:UiMouse) { return }
    if ($PSVersionTable.PSVersion.Major -gt 5 -and -not $IsWindows) { return }
    try {
        if (-not ('Exakit.ConsoleMode' -as [type])) {
            Add-Type -Namespace Exakit -Name ConsoleMode -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@
        }
        $handle = [Exakit.ConsoleMode]::GetStdHandle(-10)            # STD_INPUT_HANDLE
        $mode = [uint32]0
        if (-not [Exakit.ConsoleMode]::GetConsoleMode($handle, [ref]$mode)) { return }
        # + ENABLE_VIRTUAL_TERMINAL_INPUT (0x200) and ENABLE_EXTENDED_FLAGS (0x80), - ENABLE_QUICK_EDIT_MODE (0x40)
        $new = [uint32](([int64]$mode -bor 0x280) -band (0xFFFFFFFFL -bxor 0x40))
        if (-not [Exakit.ConsoleMode]::SetConsoleMode($handle, $new)) { return }
        $script:UiMouse = @{ Handle = $handle; Mode = $mode; Paused = $false }
        [Console]::Write("$($script:UiEsc)[?1000h$($script:UiEsc)[?1006h")
    } catch { $script:UiMouse = $null }
}
function Disable-ExakitMenuMouse {
    $m = $script:UiMouse
    if ($null -eq $m) { return }
    $script:UiMouse = $null
    try { [Console]::Write("$($script:UiEsc)[?1006l$($script:UiEsc)[?1000l") } catch { }
    try { [void][Exakit.ConsoleMode]::SetConsoleMode($m.Handle, [uint32]$m.Mode) } catch { }
}

# Test-ExakitMenuConsole - whether a menu can ask: a console whose input is not
# redirected. Decided the way Test-ExakitInteractive decides it, here because this
# file is also dot-sourced on its own by install.ps1, where the shared library does
# not exist yet. One function for every menu, so a test can drive them with keys
# by defining its own (QAT-08) - nothing else changes it.
function Test-ExakitMenuConsole {
    try {
        return ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected)
    } catch { return $false }
}

# Clear-ExakitKeyBuffer - the keys typed and not yet read are read and dropped:
# before a question reads its answer, so only keys pressed once it is on screen
# count, and when a table stops animating. The console echoes nothing while
# nothing reads, so this is all the Windows side needs. Quiet where there is no
# console to read (input redirected: KeyAvailable throws). Twin of
# _ui_input_drain in ui.sh.
function Clear-ExakitKeyBuffer {
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
}

# Read-ExakitMenuKey - one keypress for a menu: @{ Name = Enter | Space | Up | Down
# | Char | Click | Escape; Char; Y }. Plain keys come as ConsoleKeys; with
# virtual-terminal input on, the arrows and the mouse come as escape sequences,
# read here. A click is a left-button press, Y its screen row (1-based); the
# wheel is handed back to the console and swallowed, with no redraw.
function Read-ExakitMenuKey {
    while ($true) {
        $m = $script:UiMouse
        if ($null -ne $m -and $m.Paused) {
            $deadline = [DateTime]::UtcNow.AddSeconds(2)
            while (-not [Console]::KeyAvailable -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }
            $m.Paused = $false
            [Console]::Write("$($script:UiEsc)[?1000h$($script:UiEsc)[?1006h")
            if (-not [Console]::KeyAvailable) { continue }
        }
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'Enter'     { return @{ Name = 'Enter' } }
            'Spacebar'  { return @{ Name = 'Space' } }
            'UpArrow'   { return @{ Name = 'Up' } }
            'DownArrow' { return @{ Name = 'Down' } }
            # Left/Right mean something only in a menu with a collapse group
            # (Get-ExakitTreeArrow); every other menu has no arm for them.
            'LeftArrow'  { return @{ Name = 'Left' } }
            'RightArrow' { return @{ Name = 'Right' } }
            # Scrolling keys, for the guide reader (Show-ExakitPager); the
            # menus have no arm for them.
            'PageUp'    { return @{ Name = 'PageUp' } }
            'PageDown'  { return @{ Name = 'PageDown' } }
            'Home'      { return @{ Name = 'Home' } }
            'End'       { return @{ Name = 'End' } }
        }
        $code = [int]$key.KeyChar
        if ($code -eq 13 -or $code -eq 10) { return @{ Name = 'Enter' } }
        if ($code -eq 32) { return @{ Name = 'Space' } }
        if ($code -ne 27) { return @{ Name = 'Char'; Char = [string]$key.KeyChar } }
        $seq = ''
        $deadline = [DateTime]::UtcNow.AddMilliseconds(200)
        while ($seq.Length -lt 24 -and [DateTime]::UtcNow -lt $deadline) {
            if (-not [Console]::KeyAvailable) { Start-Sleep -Milliseconds 5; continue }
            $c = [string][Console]::ReadKey($true).KeyChar
            $seq += $c
            if ($seq.Length -ge 2 -and $c -cmatch '[A-Za-z~]') { break }
        }
        $read = ConvertFrom-ExakitMenuSequence $seq
        if ($read.Name -eq 'Wheel') {
            if ($null -ne $m) {
                [Console]::Write("$($script:UiEsc)[?1006l$($script:UiEsc)[?1000l")
                $m.Paused = $true
            }
            continue
        }
        if ($read.Name -ne 'Ignore') { return $read }
    }
}

# Wait-ExakitMenuKey [-Milliseconds] - $true once a key is waiting, $false when
# none came in the time; $true too where the console cannot say, so the caller
# simply reads. A test drives the menus by defining its own. Twin of
# UI_MENU_KEY_TIMEOUT in _ui_menu_key.
function Wait-ExakitMenuKey {
    param([int]$Milliseconds = 250)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
    try {
        while (-not [Console]::KeyAvailable) {
            if ([DateTime]::UtcNow -ge $deadline) { return $false }
            Start-Sleep -Milliseconds 25
        }
    } catch { return $true }
    return $true
}

# ConvertFrom-ExakitMenuSequence <what followed ESC> - @{ Name = Up | Down | Click |
# Wheel | Escape | Ignore; Y }: the arrows, a left-button press (with its screen
# row), a wheel turn, a lone Escape; anything else (a button release, a key the
# menus do not use) is ignored.
function ConvertFrom-ExakitMenuSequence {
    param([string]$Sequence)
    if (-not $Sequence) { return @{ Name = 'Escape' } }
    if ($Sequence -ceq '[A' -or $Sequence -ceq 'OA') { return @{ Name = 'Up' } }
    if ($Sequence -ceq '[B' -or $Sequence -ceq 'OB') { return @{ Name = 'Down' } }
    if ($Sequence -ceq '[C' -or $Sequence -ceq 'OC') { return @{ Name = 'Right' } }
    if ($Sequence -ceq '[D' -or $Sequence -ceq 'OD') { return @{ Name = 'Left' } }
    if ($Sequence -ceq '[5~') { return @{ Name = 'PageUp' } }
    if ($Sequence -ceq '[6~') { return @{ Name = 'PageDown' } }
    if ($Sequence -ceq '[H' -or $Sequence -ceq 'OH' -or $Sequence -ceq '[1~') { return @{ Name = 'Home' } }
    if ($Sequence -ceq '[F' -or $Sequence -ceq 'OF' -or $Sequence -ceq '[4~') { return @{ Name = 'End' } }
    if ($Sequence -cmatch '^\[<(\d+);(\d+);(\d+)([Mm])$') {
        $button = [int]$Matches[1]
        if ($Matches[4] -ceq 'M' -and $button -eq 0) { return @{ Name = 'Click'; Y = [int]$Matches[3] } }
        if ($Matches[4] -ceq 'M' -and ($button -eq 64 -or $button -eq 65)) { return @{ Name = 'Wheel' } }
    }
    return @{ Name = 'Ignore' }
}

# Get-ExakitMenuClickRow -Y -Drawn -Starts - which entry a click on screen row Y
# (1-based) landed on: the menu's last $Drawn lines end at the cursor, and
# $Starts holds the line each entry starts on (0-based, ascending; the last value
# is where the entries end). 0 for a click outside them.
function Get-ExakitMenuClickRow {
    param([int]$Y, [int]$Drawn, [int[]]$Starts, [int]$CursorTop = -1, [int]$WindowTop = -1)
    try {
        if ($CursorTop -lt 0) { $CursorTop = [Console]::CursorTop }
        if ($WindowTop -lt 0) { $WindowTop = [Console]::WindowTop }
    } catch { return 0 }
    $top = $CursorTop - $Drawn
    $row = $WindowTop + $Y - 1
    $offset = $row - $top
    for ($i = 1; $i -lt $Starts.Count; $i++) {
        if ($offset -ge $Starts[$i - 1] -and $offset -lt $Starts[$i]) { return $i }
    }
    return 0
}

# --- progress bar (determinate) ---------------------------------------------
function Write-ExakitProgress([int]$Current, [int]$Total, [string]$Label = "") {
    if ($Total -le 0) { $Total = 1 }
    $wide = 20
    $filled = [int]($Current * $wide / $Total)
    if ($filled -gt $wide) { $filled = $wide }
    $pct = [int]($Current * 100 / $Total)
    if ($script:UiFancy) {
        [Console]::Write(("`r  {0}{1}{2}{3} {4}{5,3}%{6} {7}{8}" -f `
            $script:UiAccent, ($script:UiBarFull * $filled), $script:UiDim, `
            (($script:UiBarEmpty * ($wide - $filled)) + $script:UiReset), `
            $script:UiBold, $pct, $script:UiReset, $Label, "$($script:UiEsc)[K"))
    } else {
        Write-Host ("  [{0}{1}] {2}%  {3}" -f ($script:UiBarFull * $filled), ($script:UiBarEmpty * ($wide - $filled)), $pct, $Label)
    }
}

# Start-ExakitProgress / Set-ExakitProgress / Stop-ExakitProgress - the bar that
# every long job the kit runs drives.
#
# The spinner's runspace already reads its state live out of a synchronized
# hashtable, so the state goes in there rather than into a file the way the bash
# twin needs. Milestones are the truth - Pct is where the job actually is - and
# the runspace fills the gap to Ceiling at the pace Secs says the stage takes,
# capped one point below it. A stage that overruns waits rather than walking into
# the next one's territory. Twin of ui_progress_begin / ui_progress_state /
# ui_progress_end in ui.sh.
function Start-ExakitProgress {
    param([int]$Pct = 0, [int]$Ceiling = 1, [int]$Secs = 2, [string]$Phase = "")
    # Same single slot as the spinner, and a live table holds it: a bar drawn
    # under a repainting frame lands inside the box. The caller reads $false as
    # "narrate in plain lines" - or, for a dataset with a row of its own, reports
    # into that row instead (see Set-ExakitLoadStep).
    if ($null -ne $script:UiSpinFlag -or $script:UiTableLive) { $script:UiSpinNested++; return $false }
    if (-not $script:UiFancy) { return $false }
    try {
        $now = Get-Date
        $script:UiSpinFlag = [hashtable]::Synchronized(@{
            Run = $true; Label = $Phase; T0 = $now
            Pct = $Pct; Ceiling = $Ceiling; Secs = $Secs; SegT0 = $now; Shown = 0
            Cols = 80
        })
        try { $script:UiSpinFlag.Cols = [Console]::WindowWidth } catch { }
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('flag', $script:UiSpinFlag)
        $rs.SessionStateProxy.SetVariable('pal', @{
            Accent = $script:UiAccent; Dim = $script:UiDim; Reset = $script:UiReset
            Bold = $script:UiBold; Full = $script:UiBarFull; Empty = $script:UiBarEmpty
            Eighths = $script:UiProgressEighths; Esc = $script:UiEsc
        })
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            $frames = @('⠋','⠙','⠹','⠸','⠼','⠴','⠦','⠧','⠇','⠏')
            $i = 0
            while ($flag.Run) {
                $avail = $flag.Cols - 9
                if ($avail -gt 112) { $avail = 112 }
                if ($avail -lt 24) { $avail = 24 }
                $tw = [int]($avail * 30 / 100); $bw = [int]($avail * 40 / 100)
                $nw = [int]($avail * 10 / 100); $ew = [int]($avail * 10 / 100)
                $gap = $avail - $tw - $bw - $nw - $ew
                if ($gap -lt 1) { $gap = 1 }
                if ($nw -lt 5) { $tw -= (5 - $nw); $nw = 5 }
                if ($ew -lt 7) { $tw -= (7 - $ew); $ew = 7 }
                if ($bw -lt 8) { $bw = 8 }
                if ($tw -lt 8) { $tw = 8 }

                # Where the bar sits right now: the milestone, plus as much of
                # the way to the next one as the clock has earned.
                $pct = $flag.Pct
                $span = $flag.Ceiling - $pct
                if ($span -gt 0 -and $flag.Secs -gt 0) {
                    $inSeg = [int]((Get-Date) - $flag.SegT0).TotalSeconds
                    $step = [int]($span * $inSeg / $flag.Secs)
                    if ($step -gt ($span - 1)) { $step = $span - 1 }
                    if ($step -lt 0) { $step = 0 }
                    $pct = $pct + $step
                }
                if ($pct -lt $flag.Shown) { $pct = $flag.Shown }
                $flag.Shown = $pct

                # A child process may report its progress through a file
                # (Set-ExakitProgressPhase cannot reach across processes).
                if ($flag.PhaseFile) {
                    try {
                        $said = ([IO.File]::ReadAllText($flag.PhaseFile)).Trim()
                        if ($said) { $flag.Label = $said }
                    } catch { }
                }
                $text = "$($flag.Label)"
                if ($text.Length -gt ($tw - 1)) { $text = $text.Substring(0, $tw - 2) + "…" }
                $text = $text.PadRight($tw + $gap)
                $units = [int]($pct * $bw * 8 / 100)
                $full = [int]($units / 8); $rem = $units % 8
                if ($full -gt $bw) { $full = $bw; $rem = 0 }
                $head = ""
                if ($full -lt $bw -and $rem -gt 0) { $head = $pal.Eighths[$rem] }
                $empty = $bw - $full - $head.Length
                if ($empty -lt 0) { $empty = 0 }
                $bar = $pal.Accent + ($pal.Full * $full) + $pal.Dim + $head + ($pal.Empty * $empty) + $pal.Reset
                $el = [int]((Get-Date) - $flag.T0).TotalSeconds
                [Console]::Write("`r      $($pal.Accent)$($frames[$i])$($pal.Reset) $text$bar$($pal.Bold)$(("$pct%").PadLeft($nw))$($pal.Reset)$($pal.Dim)$(("($el" + "s)").PadLeft($ew))$($pal.Reset)$($pal.Esc)[K")
                $i = ($i + 1) % 10
                Start-Sleep -Milliseconds 200
            }
        })
        [Console]::Write("$($script:UiEsc)[?25l")
        $script:UiSpinPs = $ps
        $script:UiSpinRs = $rs
        [void]$ps.BeginInvoke()
        return $true
    } catch {
        $script:UiSpinFlag = $null; $script:UiSpinPs = $null; $script:UiSpinRs = $null
        return $false
    }
}

# Set-ExakitProgress - the job has reached a new stage. The segment's clock
# starts now, which is what the creep measures against.
# Write-ExakitProgressLog <pct> <phase> - when EXAKIT_PROGRESS_LOG names a file,
# every progress update is also one line in it, "pct|phase": how a program
# without a terminal (a wrapper script or an agent) shows the same live progress
# the bar and the table draw here. Off unless asked for; a write that fails is
# ignored. Twin of _ui_progress_log in ui.sh.
function Write-ExakitProgressLog {
    param([string]$Pct, [string]$Phase)
    $log = $env:EXAKIT_PROGRESS_LOG
    if ([string]::IsNullOrEmpty($log)) { return }
    try {
        $line = "{0}|{1}`n" -f $Pct, ($Phase -replace '[\r\n|]', ' ')
        [System.IO.File]::AppendAllText($log, $line, (New-Object System.Text.UTF8Encoding $false))
    } catch { }
}

function Set-ExakitProgress {
    param([int]$Pct, [int]$Ceiling, [int]$Secs, [string]$Phase)
    Write-ExakitProgressLog -Pct "$Pct" -Phase $Phase
    if ($null -eq $script:UiSpinFlag) { return }
    try {
        $script:UiSpinFlag.Pct = $Pct
        $script:UiSpinFlag.Ceiling = $Ceiling
        $script:UiSpinFlag.Secs = $Secs
        $script:UiSpinFlag.SegT0 = Get-Date
        $script:UiSpinFlag.Label = $Phase
    } catch { }
}

# Set-ExakitProgressPhase - change the words without touching the position or
# restarting the segment's clock. For a stage that reports what it has finished
# while the bar keeps creeping on its own (concurrent uploads landing one by
# one). Twin of ui_progress_phase in ui.sh.
function Set-ExakitProgressPhase {
    param([string]$Phase)
    $pct = ""
    if ($null -ne $script:UiSpinFlag) { try { $pct = "$($script:UiSpinFlag.Pct)" } catch { } }
    Write-ExakitProgressLog -Pct $pct -Phase $Phase
    if ($null -eq $script:UiSpinFlag) { return }
    try { $script:UiSpinFlag.Label = $Phase } catch { }
}

function Stop-ExakitProgress { Stop-ExakitSpinner }

# Write-ExakitProgressLine <pct> <phase> <elapsed> <frame> <cols> - the progress
# line every long job the kit runs shares.
#
# Four cells across the console's own width:
#
#   30% phase - 40% bar - 10% percentage - 10% elapsed, and a tenth as the gap
#
# The phase leads because it is what a reader is actually reading; the numbers
# trail because they are what they glance at. The bar starts at the same column
# whatever the phase is called. One column is left unwritten: a line that fills
# the last cell sets the terminal's pending-wrap flag and the next carriage
# return lands a row lower. Capped, because the cells are proportions and a very
# wide console turns the phase cell into dead air.
# Twin of ui_progress_line in ui.sh.
function Write-ExakitProgressLine {
    param(
        [int]$Pct, [string]$Phase, [int]$Elapsed, [int]$Frame = 0, [int]$Cols = 80
    )
    $avail = $Cols - 6 - 2 - 1
    if ($avail -gt 112) { $avail = 112 }
    if ($avail -lt 24) { $avail = 24 }
    $tw = [int]($avail * 30 / 100)
    $bw = [int]($avail * 40 / 100)
    $nw = [int]($avail * 10 / 100)
    $ew = [int]($avail * 10 / 100)
    $gap = $avail - $tw - $bw - $nw - $ew
    if ($gap -lt 1) { $gap = 1 }
    # Floors: a cell that cannot hold "100%" or "(120s)" is worse than a
    # narrower neighbour, and the phase is the only cell that can be shortened
    # without losing something the others carry exactly.
    if ($nw -lt 5) { $tw -= (5 - $nw); $nw = 5 }
    if ($ew -lt 7) { $tw -= (7 - $ew); $ew = 7 }
    if ($bw -lt 8) { $bw = 8 }
    if ($tw -lt 8) { $tw = 8 }

    # Truncated to its cell MINUS ONE, so a long phase keeps a gap before the bar.
    $text = $Phase
    if ($text.Length -gt ($tw - 1)) { $text = $text.Substring(0, $tw - 2) + "…" }
    $text = $text.PadRight($tw + $gap)

    if ($script:UiFancy) {
        $units = [int]($Pct * $bw * 8 / 100)
        $full = [int]($units / 8)
        $rem = $units % 8
        if ($full -gt $bw) { $full = $bw; $rem = 0 }
        $head = ""
        if ($full -lt $bw -and $rem -gt 0) { $head = $script:UiProgressEighths[$rem] }
        $empty = $bw - $full - $head.Length
        if ($empty -lt 0) { $empty = 0 }
        $bar = $script:UiAccent + ($script:UiBarFull * $full) + $script:UiDim + $head +
               ($script:UiBarEmpty * $empty) + $script:UiReset
        $frames = @('⠋','⠙','⠹','⠸','⠼','⠴','⠦','⠧','⠇','⠏')
        $spin = $frames[$Frame % 10]
    } else {
        $full = [int]($Pct * $bw / 100)
        if ($full -gt $bw) { $full = $bw }
        $bar = ($script:UiBarFull * $full) + ($script:UiBarEmpty * ($bw - $full))
        $spin = ">"
    }
    $num = ("{0}%" -f $Pct).PadLeft($nw)
    $el = ("({0}s)" -f $Elapsed).PadLeft($ew)
    [Console]::Write("`r      {0}{1}{2} {3}{4}{5}{6}{7}{8}{9}{10}{11}[K" -f
        $script:UiAccent, $spin, $script:UiReset, $text, $bar,
        $script:UiBold, $num, $script:UiReset, $script:UiDim, $el, $script:UiReset,
        $script:UiEsc)
}

# Get-ExakitBar <pct> [width] - the bar on its own, as a STRING.
#
# Write-ExakitProgress above owns a whole line and redraws it. This one owns
# nothing: it is for embedding a bar inside a label somebody else paints - the
# dataset load hands it to the spinner, so the animation, the bar, the
# percentage and the current file are one line instead of four competing for it.
# Twin of ui_bar in ui.sh.
function Get-ExakitBar {
    param([int]$Pct, [int]$Width = 20)
    $filled = [int]($Pct * $Width / 100)
    if ($filled -gt $Width) { $filled = $Width }
    if ($filled -lt 0) { $filled = 0 }
    return ("{0}{1}{2}{3}{4}" -f $script:UiAccent, ($script:UiBarFull * $filled),
        $script:UiDim, ($script:UiBarEmpty * ($Width - $filled)), $script:UiReset)
}

# --- the live table ----------------------------------------------------------
# One table that is both the menu and the progress display: you tick rows in it,
# it fills its Status column in place as the work runs, and what is left on
# screen at the end is the record of what happened. Nothing scrolls past.
# Twin of the ui_table_* family in ui.sh.
#
# The state is ONE synchronized hashtable, not a file: the bash side needs a file
# because the thing doing the work is usually in a subshell that cannot reach the
# animator's variables, and PowerShell has no such split - the animator reads the
# very object the foreground mutates. The shape is otherwise the bash one:
#
#   Title    what the top border says
#   Col1     what the first column is called (datasets, clients, add-ons)
#   Col2     heading for an optional second column, "" when there is none
#   Col3     heading for an optional third column, "" when there is none
#   Cols     the console width, measured once
#   Lines    how many lines the last frame really occupied
#   Width    how wide the last frame's box was - see Update-ExakitTable, which
#            overwrites in place rather than clearing while both are unchanged
#   Rows     one hashtable per row:
#              Kind    group | tee | corner | plain   - the tree connector
#                      tee-tee | tee-corner | corner-tee | corner-corner - a
#                      row one level DEEPER: the first word is its parent's
#                      connector (whose spine it carries on, or not), the
#                      second its own. Twin of the kinds in ui.sh.
#              Tick    $true while the row is selected
#              State   idle | waiting | running | done | failed | skipped | disabled
#              Final   what the Status column says once the row is finished
#
# A "disabled" row is one the reader can look at but never pick - an AI client
# that is not installed on this machine. It is drawn by Get-ExakitTableFrame
# itself (dim, no checkbox, its note reading on from the label) and never reaches
# Get-ExakitTableCell, because it has no Status of its own to report. See
# Disable-ExakitTableRow.
#
# The redraw is Read-ExakitCheckboxMenu's: count the lines the last frame REALLY
# occupied (a wrapped row is two), go up by that many, and clear from there.
# Anything else stacks stale rows with every keypress.
$script:UiTable = $null
$script:UiTableLive = $false
$script:UiTablePs = $null
$script:UiTableRs = $null
$script:UiTableHandle = $null

# The animator runs in a runspace, and a runspace inherits no functions - so it
# needs this file's own frame builder, which means this file's own SOURCE. Read
# as text and re-created as a scriptblock rather than dot-sourced by path: a
# script FILE is subject to the execution policy, a scriptblock built from a
# string is not, and the alternative - a second copy of the frame builder inlined
# into the animator - is the drift this file exists to prevent.
$script:UiTableSrc = ""
if ($PSCommandPath) { $script:UiTableSrc = $PSCommandPath }
elseif ($PSScriptRoot) { $script:UiTableSrc = Join-Path $PSScriptRoot "ui.ps1" }
# Read ONCE, now, while the file is certainly there - not when the first table
# starts. A table starts minutes later, at the end of an install, and on Windows
# that install had just cleared and re-staged kit\setup\lib: the read threw,
# Start-ExakitTable answered $false, and the marketplace install fell back to
# plain lines and a one-line bar under a table that never animated. Whatever
# happens to the file afterwards, the animator has the source this session was
# loaded from - which is also the only source that matches the functions in it.
$script:UiTableSrcText = ""
if ($script:UiTableSrc) {
    try { $script:UiTableSrcText = [System.IO.File]::ReadAllText($script:UiTableSrc) } catch { }
}

# New-ExakitTable [-Title] [-Col1] [-Col2] [-Col3] - a fresh, empty table. Returns it,
# and also parks it as the module's current one so every other call can default
# to it.
#
# Col1 travels ON the table, not in a module variable the way ui.sh's
# UI_TABLE_COL1 does: three screens in one run build a table each (clients,
# datasets, add-ons), and a heading left behind in module state is how the second
# one ends up wearing the first one's column name.
function New-ExakitTable {
    param([string]$Title = "Progress", [string]$Col1 = "Dataset",
          [string]$Col2 = "", [string]$Col3 = "")
    $t = [hashtable]::Synchronized(@{
        Title   = $Title
        Col1    = $Col1
        Col2    = $Col2
        Col3    = $Col3
        Cols    = 80
        Lines   = 0
        Width   = 0
        Rows    = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
        Run     = $false
        Stop    = $false
        Alive   = $false
    })
    try { $t.Cols = [Console]::WindowWidth } catch { }
    $script:UiTable = $t
    return $t
}

# Add-ExakitTableRow -Kind <group|tee|corner|plain|tee-tee|...> -Label <text> [-Ticked]
# One row, appended in the order it will be drawn. Returns its 1-based number,
# which is how every later call names it.
function Add-ExakitTableRow {
    param(
        # Three levels deep: the connect menu's files under a catalog under
        # Lakehouse (Get-ExakitTableFrame draws any depth).
        [ValidateSet("group", "tee", "corner", "plain", "tee-tee", "tee-corner",
                     "corner-tee", "corner-corner",
                     "tee-tee-tee", "tee-tee-corner", "tee-corner-tee", "tee-corner-corner",
                     "corner-tee-tee", "corner-tee-corner", "corner-corner-tee", "corner-corner-corner")][string]$Kind = "plain",
        [Parameter(Mandatory)][string]$Label,
        [string]$Col2 = "",
        [string]$Col3 = "",
        [switch]$Ticked,
        [hashtable]$Table = $null
    )
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return 0 }
    $row = [hashtable]::Synchronized(@{
        Kind = $Kind; Label = $Label; Tick = [bool]$Ticked
        State = "idle"; Pct = 0; Ceiling = 0; Secs = 0
        SegT0 = $null; Phase = ""; Final = ""
        Col2 = $Col2; Col3 = $Col3
    })
    [void]$Table.Rows.Add($row)
    return $Table.Rows.Count
}

# $script:UiTableCol3Fixed - the Description column's width, FIXED rather than
# measured. Measured, it would size to the longest About and change the table's
# width whenever a fetch landed a longer one; fixed, the same description reads
# the same here as it does in `exakit help`, which wraps to the same 44.
$script:UiTableCol3Fixed = 44

# $script:UiTableCol3Max - how wide the Description may GROW into slack the
# console has going spare. The Status column reserves a 44-column floor for
# statuses that only arrive once rows finish, so on a wide console the selection
# screen showed a 44-wide description wrapped to five lines next to an empty
# 44-wide column: a wall of text beside a void. Growing the description into the
# slack spends that width on the only cell that has anything to say yet. Capped,
# because past about 90 columns a line of prose stops being easy to track back
# to the next one. Still fixed for the life of the menu - it derives from a
# console width measured once - so a row's height cannot change under the
# animator. Twin of UI_TABLE_COL3_MAX in ui.sh.
$script:UiTableCol3Max = 90

# Split-ExakitWrap <text> <width> - greedy word wrap, returned as an array of
# lines. A word longer than the cell is BROKEN, not allowed to overhang: that is
# the one place this differs from Format-ExakitAboutWrap, which prints into open
# space where an overhang costs nothing; here it would print straight through
# the table's right border. Twin of _ui_wrap in ui.sh.
function Split-ExakitWrap {
    param([string]$Text = "", [int]$Width = 44)
    $out = New-Object 'System.Collections.Generic.List[string]'
    if ($Width -le 0 -or -not $Text) { return @() }
    $line = ""
    foreach ($word in ($Text -split '\s+' | Where-Object { $_ })) {
        $w = $word
        while ($w.Length -gt $Width) {
            if ($line) { [void]$out.Add($line); $line = "" }
            [void]$out.Add($w.Substring(0, $Width))
            $w = $w.Substring($Width)
        }
        if (-not $line) { $line = $w }
        elseif (($line.Length + 1 + $w.Length) -le $Width) { $line = "$line $w" }
        else { [void]$out.Add($line); $line = $w }
    }
    if ($line) { [void]$out.Add($line) }
    return $out.ToArray()
}

# Get-ExakitTableWidths <table> - how wide the two columns want to be, capped to
# what the console has. The name column is the widest label, the status column is
# the widest finished status, and neither is allowed to push the table past the
# screen: the name gives way first, because a truncated label is still
# recognisable while a truncated row count is a lie.
# Twin of ui_table_widths in ui.sh.
function Get-ExakitTableWidths {
    param([Parameter(Mandatory)][hashtable]$Table)
    $nameW = 10
    # Never narrower than its own heading ("Name (alias)" is 12): the frame
    # pads the heading to this width. Twin of the same lines in ui_table_widths.
    if (("" + $Table.Col1).Length -gt $nameW) { $nameW = ("" + $Table.Col1).Length }
    # A FLOOR, not a starting guess. The status column is measured from the
    # finished statuses, and while the work is still running there are none - so a
    # column sized to what it holds today would be twenty wide during the load and
    # forty when it finished, and the whole table would change width as the last
    # row completed. Wide enough for a bar worth looking at, and for
    # "completed - 8 tables, 173,745 rows (23s)".
    # The FLOOR is only reserved once the table has something to report, and
    # only for a table with OTHER columns to carry the width. While every row is
    # idle - the selection screen, before a single install has started - there
    # is no status to hold room for, and holding it anyway put a 44-column void
    # beside a description squeezed to fit around it. A name-and-status menu has
    # nothing else holding the width, so it keeps its floor: withhold Status
    # there and the box shrinks to barely wider than the longest name, then
    # doubles the moment the first row starts. A table whose StatMin is 0 is a
    # pick-only menu that never runs anything in its rows (the connect menu): no
    # Status column at all.
    # Twin of the same block in ui_table_widths (ui.sh), and StatMin of its
    # UI_TABLE_STAT_MIN.
    $statW = 44
    if ($Table.ContainsKey("StatMin") -and $null -ne $Table.StatMin) { $statW = [int]$Table.StatMin }
    $statMin = $statW
    if ($Table.Col2 -or $Table.Col3) {
        $statW = 0
        foreach ($r in $Table.Rows.ToArray()) {
            if ($r.State -and $r.State -ne "idle" -and $r.State -ne "disabled") { $statW = $statMin; break }
        }
    }
    # Zero unless a heading names the column, so a table that asks for neither
    # is measured, and drawn, exactly as it was before they existed.
    $col2W = 0; $col3W = 0
    if ($Table.Col2) { $col2W = ([string]$Table.Col2).Length }
    # FIXED, never measured: the Description column wraps to fill it rather than
    # growing to fit the longest About.
    # A table may set its own (Col3Fixed, the connect table's Downloads): the
    # twin of a caller's UI_TABLE_COL3_FIXED in ui.sh. On the table, not in a
    # script variable, because the animator's runspace loads this file afresh.
    $col3Max = $script:UiTableCol3Max
    if ($Table.ContainsKey("Col3Fixed") -and $Table.Col3Fixed) { $col3Max = [int]$Table.Col3Fixed }
    if ($Table.Col3) { $col3W = $script:UiTableCol3Fixed; if ($Table.ContainsKey("Col3Fixed") -and $Table.Col3Fixed) { $col3W = [int]$Table.Col3Fixed } }
    $rowNo = 0
    # SpanEmpty: a row with nothing in the second column may run its name on into
    # that column's room, so it is measured apart. Twin of UI_TABLE_SPAN_EMPTY.
    $spanOn = ($Table.ContainsKey("SpanEmpty") -and $Table.SpanEmpty -and $col2W -gt 0 -and -not $Table.Col3)
    $span = 0
    # The widest status a row actually holds (the floor above is room kept for a
    # bar, not text). Twin of _utw_statneed in ui_table_widths.
    $statNeed = 0
    foreach ($row in $Table.Rows.ToArray()) {
        $len = $row.Label.Length
        if ($col2W -gt 0 -and ("" + $row.Col2).Length -gt $col2W) { $col2W = ("" + $row.Col2).Length }
        # The tree connector plus its space is 3 columns of the name cell, and a
        # row one level deeper carries its parent's spine in front of its own -
        # 6. Measured short, the deeper label would be cut.
        if ($row.Kind -eq "tee" -or $row.Kind -eq "corner") { $len += 3 }
        elseif ($row.Kind -like "*-*-*") { $len += 3 * ("" + $row.Kind).Split("-").Count }
        elseif ($row.Kind -like "*-tee" -or $row.Kind -like "*-corner") { $len += 6 }
        # A radio row (a "one" group in Invoke-ExakitTableMenu) carries "( ) "
        # after its connector.
        $rowNo++
        if ($Table.ContainsKey("Radio") -and (@($Table.Radio) -contains $rowNo)) { $len += 4 }
        if ($spanOn -and -not ("" + $row.Col2).Trim()) { if ($len -gt $span) { $span = $len } }
        elseif ($len -gt $nameW) { $nameW = $len }
        # Measured the way Get-ExakitTableCell RENDERS it, not as stored: a
        # finished cell is "<tick> <final>", so a column sized to the bare string
        # is short by the glyph and its space. Short means a row wider than the
        # box, which wraps, which makes the frame one line taller than the height
        # the animator moves the cursor up by.
        # Only for a row that HAS a status; an idle row's final is empty and
        # measuring it would reintroduce the column withheld above.
        if ($row.Final -and $row.State -and $row.State -ne "idle" -and $row.State -ne "disabled") {
            $finalLen = $row.Final.Length + $script:UiTick.Length + 1
            if ($finalLen -gt $statW) { $statW = $finalLen }
            if ($finalLen -gt $statNeed) { $statNeed = $finalLen }
        }
        # A skipped row with nothing to add says "skipped".
        if (-not $row.Final -and $row.State -eq "skipped") {
            $finalLen = 7 + $script:UiTick.Length + 1
            if ($finalLen -gt $statW) { $statW = $finalLen }
            if ($finalLen -gt $statNeed) { $statNeed = $finalLen }
        }
    }
    # A Status column is never narrower than its own heading ("Status" is 6):
    # a row that starts between the two passes above must not size it below
    # that. Twin of the same floor in ui_table_widths.
    if ($statW -gt 0 -and $statW -lt 6) { $statW = 6 }
    # A spanning row's name needs what the name and the second column hold together.
    if ($span -gt ($nameW + 2 + $col2W)) { $nameW = $span - 2 - $col2W }
    $cols = 80
    if ([int]$Table.Cols -gt 0) { $cols = [int]$Table.Cols }
    # 2 border + 1 space + 4 checkbox + name + 2 gap + status + 1 space + 1 border
    # = 11, PLUS the two-column left margin every row is built with below and one
    # column left unwritten at the right. The margin was missing, so a table sized
    # to fit "exactly" wrote the console's last column - which wraps the row, and
    # a wrapped row is two lines where the frame counted one, so the next
    # cursor-up lands inside the frame before it and strands its top border on
    # screen. The one-line progress bar reserves its last column for this reason.
    # Columns are separated by a plain two-space gap, whatever they hold. A
    # drawn rule between them was tried here and taken out: alignment already
    # tells the eye where a column starts, and the ONE vertical the table needs
    # is the tree spine in the name column, which is a different line entirely.
    $sepW = 2
    # ONE decomposition, and the same one Write-ExakitTableFrame uses: the fixed
    # chrome, the name, then every column that follows preceded by its gap.
    # Written as "11 + name + status" with the gap folded into the 11, an extra
    # column had to add its gap AND unpick that fold - which is how the
    # no-extras table came out two columns wider than it had been.
    #
    # 9 is the chrome without that fold: 2 border + 1 space + 4 checkbox + 1
    # space + 1 border. 3 is the two-column left margin every row is drawn with
    # plus the one column left unwritten at the right.
    $statSep = 0
    if ($statW -gt 0) { $statSep = $sepW }
    $total = 9 + $nameW + 3
    if ($col2W -gt 0) { $total += $sepW + $col2W }
    if ($col3W -gt 0) { $total += $sepW + $col3W }
    $total += $statSep + $statW
    $over = $total - $cols
    # Slack, not overflow: spend it on the Description rather than leave it as a
    # gap beside an empty Status column.
    if ($over -lt 0 -and $col3W -gt 0) {
        $grow = $col3Max - $col3W
        if ($grow -lt 0) { $grow = 0 }
        if ((-$over) -lt $grow) { $grow = -$over }
        $col3W += $grow
        $over += $grow
    }
    # The description gives way FIRST, and can give way entirely. It is the one
    # cell whose absence costs nothing that is not recoverable - `exakit help
    # <add-on>` is one command away - while a truncated add-on id is a name the
    # reader cannot match to anything and a squeezed bar stops reading as
    # progress. On an 80-column console this column is the first thing to go,
    # which is the intended outcome, not a failure of the layout.
    if ($over -gt 0 -and $col3W -gt 0) {
        if ($over -ge ($col3W + 2)) {
            $over -= ($col3W + 2)
            $col3W = 0
        } else {
            $col3W -= $over
            $over = 0
            if ($col3W -lt 8) { $over = 8 - $col3W; $col3W = 8 }
        }
    }
    # Without fancy output nothing animates, so the frame is drawn once and its
    # geometry cannot move under a redraw: the room the status floor keeps for a
    # bar goes back to the names before a single label is cut (an agent shell
    # read "Upload a file or fold..." beside an empty Status). Down to the widest
    # status any row holds, never below 12. Twin of the same block in
    # ui_table_widths.
    if ($over -gt 0 -and -not $script:UiFancy -and $statW -gt 0) {
        $statKeep = $statNeed
        if ($statKeep -lt 12) { $statKeep = 12 }
        if ($statW -gt $statKeep) {
            $give = $statW - $statKeep
            if ($give -gt $over) { $give = $over }
            $statW -= $give
            $over -= $give
        }
    }
    if ($over -gt 0) {
        $nameW -= $over
        if ($nameW -lt 12) {
            # The name column has given all it can. Take the rest off the status
            # column rather than overflow: a narrow bar still reads, a wrapped row
            # does not.
            $rest = 12 - $nameW
            $nameW = 12
            $statW -= $rest
            if ($statW -lt 12) { $statW = 12 }
        }
    }
    return @{ Name = $nameW; Status = $statW; Col2 = $col2W; Col3 = $col3W; Sep = $sepW }
}

# Get-ExakitTableCell <row> <status-width> <now> - the Status column for one row,
# as ONE line. Returns the text AND how wide it reads, because only the builder
# can tell those apart once colour is in the string.
#
# A running row used to get a second line underneath carrying the phase on the
# left and an elapsed "(Ns)" on the right; it is gone, and with it the reserved
# blank line that kept the frame a constant height while no row was running. The
# bar still creeps with the clock, so the row goes on saying "alive" without a
# counter to read it off. Twin of _ui_table_cell in ui.sh.
function Get-ExakitTableCell {
    param(
        [Parameter(Mandatory)][hashtable]$Row,
        [int]$StatusWidth = 44,
        [datetime]$Now = (Get-Date)
    )
    $num = 7
    $barw = $StatusWidth - $num
    if ($barw -lt 8) { $barw = 8 }
    $cell = @{ Text = ""; Len = 0 }
    switch ($Row.State) {
        "running" {
            # The creep, inline: where the bar sits between the stage the job last
            # reported and the one it will report next, capped one point below the
            # next milestone so arriving at it is still something you see happen.
            $at = [int]$Row.Pct
            $inSeg = 0
            if ($null -ne $Row.SegT0) { $inSeg = [int]($Now - $Row.SegT0).TotalSeconds }
            if ($inSeg -lt 0) { $inSeg = 0 }
            $span = [int]$Row.Ceiling - $at
            if ($span -gt 0 -and [int]$Row.Secs -gt 0) {
                $stepped = [int][Math]::Floor($span * $inSeg / [int]$Row.Secs)
                if ($stepped -gt ($span - 1)) { $stepped = $span - 1 }
                if ($stepped -lt 0) { $stepped = 0 }
                $at = $at + $stepped
            }
            if ($at -gt 100) { $at = 100 }
            if ($at -lt 0) { $at = 0 }
            # What the row is doing, before its bar ("downloading 8.1 MB",
            # "installing"): at most half the cell, and only while the
            # bar keeps eight cells - a narrow terminal shows the bar alone.
            $phase = "" + $Row.Phase
            $phaseW = 0
            if ($phase) {
                $phaseMax = [int][Math]::Floor($StatusWidth / 2)
                if ($phase.Length -gt $phaseMax) {
                    $mark = "" + $script:UiEllipsis
                    $phase = $phase.Substring(0, [Math]::Max(0, $phaseMax - $mark.Length)) + $mark
                }
                $phaseW = $phase.Length + 1
                if (($barw - $phaseW) -ge 8) { $barw = $barw - $phaseW } else { $phase = ""; $phaseW = 0 }
            }
            # Eighths across the whole bar, from integer percent: at forty cells
            # one percent is three eighths, so every step of the creep moves
            # something on screen.
            #
            # Floor, not [int]: a PowerShell cast ROUNDS (and rounds .5 to even),
            # so 12 eighths became 2 whole cells plus a 4/8 frontier - a bar one
            # cell ahead of the number beside it. The shell twin divides in
            # integers, and this has to agree with it cell for cell.
            $units = [int][Math]::Floor($at * $barw * 8 / 100)
            $full = [int][Math]::Floor($units / 8)
            $rem = $units % 8
            if ($full -gt $barw) { $full = $barw; $rem = 0 }
            $head = ""
            if ($script:UiFancy -and $full -lt $barw -and $rem -gt 0) { $head = $script:UiProgressEighths[$rem] }
            $empty = $barw - $full - $head.Length
            if ($empty -lt 0) { $empty = 0 }
            $pctText = "$at%"
            $cell.Text = $script:UiAccent + ($script:UiBarFull * $full) + $script:UiDim + $head +
                ($script:UiBarEmpty * $empty) + $script:UiReset + $pctText.PadLeft($num)
            if ($phase) { $cell.Text = $phase + " " + $cell.Text }
            $cell.Len = $phaseW + $barw + $num
        }
        "waiting" {
            $cell.Text = $script:UiDim + "waiting" + $script:UiReset
            $cell.Len = 7
        }
        "done" {
            $cell.Text = $script:UiOk + $script:UiTick + $script:UiReset + " " + $Row.Final
            $cell.Len = $script:UiTick.Length + 1 + ("" + $Row.Final).Length
        }
        "failed" {
            $cell.Text = $script:UiErr + $script:UiCross + $script:UiReset + " " + $Row.Final
            $cell.Len = $script:UiCross.Length + 1 + ("" + $Row.Final).Length
        }
        "skipped" {
            # Settled, but nothing was done: no glyph, dim, and indented by the
            # tick's width so the words still line up with the finished rows
            # above and below ("skipped" when the caller has nothing to add).
            $said = "" + $Row.Final
            if (-not $said) { $said = "skipped" }
            $pad = $script:UiTick.Length + 1
            $cell.Text = (" " * $pad) + $script:UiDim + $said + $script:UiReset
            $cell.Len = $pad + $said.Length
        }
        "disabled" {
            # No glyph: not an outcome of anything that ran, a standing fact
            # about the row. ONLY where a Status column exists - a disabled row
            # does not count as a status for width purposes, which is what lets
            # the selection screen drop the column, so filling the cell there
            # drew into a column of width zero and pushed the row past its own
            # border. On that screen the same word is in Description.
            if ($StatusWidth -gt 0) {
                $cell.Text = $script:UiDim + $Row.Final + $script:UiReset
                $cell.Len = ("" + $Row.Final).Length
            }
        }
    }
    return $cell
}

# Get-ExakitTableFrame <table> [cursor] - the whole table as ONE string, with its
# height left in $Table.Lines. One write is what keeps a redraw from flickering,
# and a string is what lets the caller do the clear and the draw in that one
# write. Twin of ui_table_frame in ui.sh.
function Get-ExakitTableFrame {
    param([Parameter(Mandatory)][hashtable]$Table, [int]$Cursor = 0)
    $w = Get-ExakitTableWidths -Table $Table
    $nameW = [int]$w.Name
    $statW = [int]$w.Status
    $col2W = [int]$w.Col2
    $col3W = [int]$w.Col3
    # A plain gap between columns. Rules were drawn here once and removed: they
    # boxed every wrapped description into a cage, and they competed with the
    # one line that carries meaning -- the tree spine down the name column.
    $sepW = [int]$w.Sep
    if ($sepW -lt 2) { $sepW = 2 }
    $sep = "  "
    # No Status column at all while nothing has a status: no heading, no rule,
    # no reserved width. $statSep is the rule before it, which goes with it.
    $statSep = ""
    $statSepW = 0
    if ($statW -gt 0) { $statSep = $sep; $statSepW = $sepW }
    # The same decomposition Get-ExakitTableWidths uses: 5 of chrome, the name,
    # then every column that follows preceded by its rule, and one trailing.
    $inner = 5 + $nameW + 1
    if ($col2W -gt 0) { $inner += $sepW + $col2W }
    if ($col3W -gt 0) { $inner += $sepW + $col3W }
    $inner += $statSepW + $statW
    $lines = New-Object 'System.Collections.Generic.List[string]'

    # An activity line above each add-on that is saying what it does: one per row
    # (several install side by side). No text, no line - nothing is reserved.
    # Twin of the one-record-per-row side channel in ui_table_frame.
    # No activity lines in the table: each row's bar and status say enough (the log
    # keeps what each install did). $env:UI_TABLE_ACTIVITY = "1" draws them. Twin of ui_table_frame.
    $activities = @{}
    if ($env:UI_TABLE_ACTIVITY -ne "1") {
    } elseif ($Table.ContainsKey("Activities") -and $Table.Activities) {
        foreach ($k in @($Table.Activities.Keys)) { if ($Table.Activities[$k]) { $activities[[int]$k] = "" + $Table.Activities[$k] } }
    } elseif ($Table.ContainsKey("Activity") -and $Table.Activity) {
        $activityRow = 2
        if ($Table.ContainsKey("ActivityRow") -and [int]$Table.ActivityRow -gt 0) { $activityRow = [int]$Table.ActivityRow }
        $activities[$activityRow] = "" + $Table.Activity
    }

    $title = " " + $Table.Title + " "
    $fill = $inner - $title.Length - 1
    if ($fill -lt 0) { $fill = 0 }
    [void]$lines.Add("  " + $script:UiAccent + $script:UiTL + $script:UiHr + $script:UiReset +
        $script:UiBold + $title + $script:UiReset + $script:UiAccent + ($script:UiHr * $fill) +
        $script:UiTR + $script:UiReset)

    # The first column is named by its caller: the dataset load fills it with
    # datasets, the MCP step with AI clients, the marketplace with add-ons. Its
    # width is $nameW, whose floor is 10, so any short heading pads without going
    # negative. A table built before Col1 existed still says "Dataset".
    $col1 = "" + $Table.Col1
    if (-not $col1) { $col1 = "Dataset" }
    $headPad = $nameW - $col1.Length
    if ($headPad -lt 0) { $headPad = 0 }
    $head = "     " + $col1 + (" " * $headPad)
    $headLen = 5 + $nameW
    # Headings are clamped the same way their cells are, so a column squeezed by
    # a narrow console never prints a heading wider than the column under it.
    if ($col2W -gt 0) {
        $h2 = "" + $Table.Col2
        if ($h2.Length -gt $col2W) { $h2 = $h2.Substring(0, $col2W) }
        $head += $sep + $h2 + (" " * ($col2W - $h2.Length))
        $headLen += $sepW + $col2W
    }
    if ($col3W -gt 0) {
        $h3 = "" + $Table.Col3
        if ($h3.Length -gt $col3W) { $h3 = $h3.Substring(0, $col3W) }
        $head += $sep + $h3 + (" " * ($col3W - $h3.Length))
        $headLen += $sepW + $col3W
    }
    if ($statW -gt 0) {
        $head += $statSep + "Status"
        $headLen += $statSepW + 6
    }
    # Padded from the LENGTH COUNTED ABOVE, never from $head.Length: the rules
    # carry colour escapes, so the string is longer than it reads.
    $headTail = $inner - $headLen
    if ($headTail -lt 0) { $headTail = 0 }
    [void]$lines.Add("  " + $script:UiAccent + $script:UiVB + $script:UiReset + $head +
        (" " * $headTail) + $script:UiAccent + $script:UiVB + $script:UiReset)

    $now = Get-Date
    $allRows = $Table.Rows.ToArray()
    $rowAt = New-Object 'int[]' ($allRows.Count + 1)
    $i = 0
    $hidden = @(); $radio = @()
    if ($Table.ContainsKey("Hidden")) { $hidden = @($Table.Hidden) }
    if ($Table.ContainsKey("Radio")) { $radio = @($Table.Radio) }
    foreach ($row in $allRows) {
        $i++
        # A row a closed "collapse" group hides (Invoke-ExakitTableMenu): not
        # drawn, and a click never lands on it (its line is the next row's).
        if ($hidden -contains $i) { $rowAt[$i - 1] = $lines.Count; continue }
        # $spine is what a wrapped description's continuation lines draw in the
        # name cell: every spine that carries on PAST this row. A tee's spine
        # goes on to its next sibling; a corner's ends with it. A row one level
        # deeper draws its parent's spine (when that one goes on) and its own,
        # three columns in. Twin of _utr_spine in ui_table_frame.
        $conn = ""
        $spine = ""
        $vb = $script:UiVB
        switch ($row.Kind) {
            "tee"           { $conn = $script:UiTee + " "; $spine = $vb }
            "corner"        { $conn = $script:UiCorner + " " }
            "tee-tee"       { $conn = $vb + "  " + $script:UiTee + " "; $spine = $vb + "  " + $vb }
            "tee-corner"    { $conn = $vb + "  " + $script:UiCorner + " "; $spine = $vb }
            "corner-tee"    { $conn = "   " + $script:UiTee + " "; $spine = "   " + $vb }
            "corner-corner" { $conn = "   " + $script:UiCorner + " " }
            default {
                # Three levels and deeper (the connect menu's files under a
                # catalog under Lakehouse): every level but the last draws its
                # spine, the last its connector. Twin of _ui_table_tree_conn.
                $parts = ("" + $row.Kind).Split("-")
                if ($parts.Count -ge 3) {
                    for ($k = 0; $k -lt $parts.Count - 1; $k++) {
                        if ($parts[$k] -eq "tee") { $conn += $vb + "  " } else { $conn += "   " }
                    }
                    if ($parts[$parts.Count - 1] -eq "tee") { $spine = $conn + $vb; $conn += $script:UiTee + " " }
                    else { $spine = $conn; $conn += $script:UiCorner + " " }
                }
            }
        }
        # A row with children: its continuation lines also start the children's
        # spine, three columns in, under the first letter of its name.
        if ($i -lt $allRows.Count -and ($row.Kind -eq "tee" -or $row.Kind -eq "corner")) {
            $nextKind = "" + $allRows[$i].Kind
            if ($nextKind -like "*-tee" -or $nextKind -like "*-corner") {
                if ($row.Kind -eq "tee") { $spine = $vb + "  " + $vb } else { $spine = "   " + $vb }
            }
        }
        # A row nobody can pick: no checkbox at all (an empty one invites the
        # reader to try), and the note reads straight on from the label -
        # "Cursor - not installed" is one sentence. Putting the note in the Status
        # column instead would size that column, and the columns would then be
        # measured for text that is neither a name nor a status. The 5-space
        # indent is the width of the pointer and checkbox it replaces, so the tree
        # connectors still line up. Twin of the same branch in ui_table_frame.
        # A row nobody can pick keeps its COLUMNS. It used to merge into one
        # sentence - "json-tables - Installed (0.2)" - which put a version in the
        # middle of a name while the Version column beside it sat empty. Three
        # spaces stand in for "[ ]" so the tree connectors still line up.
        if ($row.Tick) {
            # A plain "x", not the palette tick, when there is no colour: the
            # plain-palette tick is itself a marker and a checkbox is already
            # brackets. Read-ExakitCheckboxMenu makes the same substitution.
            if ($script:UiFancy) { $mark = $script:UiTick } else { $mark = "x" }
            $box = $script:UiOk + "[" + $mark + "]" + $script:UiReset
            $boxLen = 2 + $mark.Length
        } else {
            $box = "[ ]"
            $boxLen = 3
        }
        # $script:UiTableNoBox names rows that are never a choice (the install's
        # sample row, the add-ons it installs on its own): no checkbox in any state.
        # Twin of UI_TABLE_NOBOX in ui.sh.
        $noBox = (@($script:UiTableNoBox) -contains $i)
        if ($row.State -eq "disabled" -or $noBox) { $box = "   "; $boxLen = 3 }
        # $script:UiTableLocked: a no-checkbox row that is always on - a dimmed
        # ticked box no key can untick (the sample datasets row). Twin of UI_TABLE_LOCKED.
        if ($noBox -and (@($script:UiTableLocked) -contains $i)) {
            if ($script:UiFancy) { $mark = $script:UiTick } else { $mark = "x" }
            $box = $script:UiDim + "[" + $mark + "]" + $script:UiReset
            $boxLen = 2 + $mark.Length
        }
        if ($i -eq $Cursor) {
            if ($script:UiFancy) { $ptr = $script:UiAccent + "❯" + $script:UiReset } else { $ptr = ">" }
        } else {
            $ptr = " "
        }
        # A row nobody can pick never takes the cursor either.
        if ($row.State -eq "disabled" -or $noBox) { $ptr = " " }
        # A radio row (a "one" group): no checkbox; "(*)" or "( )" after its
        # tree connector, in the row's own colour.
        if ($radio -contains $i) {
            $box = "   "; $boxLen = 3
            if ($row.Tick) {
                if ($script:UiFancy) { $conn += "(" + $script:UiBullet + ") " } else { $conn += "(*) " }
            } else { $conn += "( ) " }
        }
        # MEASURED plain, PRINTED possibly dim: a disabled row's name carries
        # colour escapes, and .Length would count those as width.
        $plain = $conn + $row.Label
        # A row that spans into an empty second column (SpanEmpty).
        $room = $nameW
        $spanRow = ($Table.ContainsKey("SpanEmpty") -and $Table.SpanEmpty -and $col2W -gt 0 -and $col3W -eq 0 -and -not ("" + $row.Col2).Trim())
        if ($spanRow) { $room = $nameW + $sepW + $col2W }
        # The palette's marker: "..." without fancy output, never a byte an ASCII
        # reader shows as junk. Measured, because the two markers differ in length.
        if ($plain.Length -gt $room) {
            $cut = $room - $script:UiEllipsis.Length
            if ($cut -lt 1) { $cut = 1 }
            $plain = $plain.Substring(0, $cut) + $script:UiEllipsis
        }
        $nameLen = $plain.Length
        if ($row.State -eq "disabled") { $name = $script:UiDim + $plain + $script:UiReset }
        else { $name = $plain }
        $namePad = $room - $nameLen
        if ($namePad -lt 0) { $namePad = 0 }
        $cell = Get-ExakitTableCell -Row $row -StatusWidth $statW -Now $now
        # The optional cells, dim so the eye still lands on the name and the
        # status. Truncated to their own column; every string here is one this
        # file assembled, so its width is arithmetic, never measured.
        $mid = ""
        $used = 1 + $boxLen + 1 + $nameW + $statSepW + [int]$cell.Len
        if ($spanRow) {
            # Its name already filled the second column's room.
            $used += $col2W + $sepW
        } elseif ($col2W -gt 0) {
            $v2 = "" + $row.Col2
            if ($v2.Length -gt $col2W) {
                $cut2 = $col2W - $script:UiEllipsis.Length
                if ($cut2 -lt 1) { $cut2 = 1 }
                $v2 = $v2.Substring(0, $cut2) + $script:UiEllipsis
            }
            $mid += $sep + $script:UiDim + $v2 + $script:UiReset + (" " * ($col2W - $v2.Length))
            $used += $col2W + $sepW
        }
        # The Description is never truncated. It wraps to as many lines as it
        # needs; the first sits on the row, the rest follow underneath with every
        # other cell blank, so the column stays a column. An About is written for
        # a repository page, and an ellipsis throws away the half that says what
        # the tool is for.
        $wrapped = @()
        if ($col3W -gt 0) {
            $wrapped = @(Split-ExakitWrap -Text ("" + $row.Col3) -Width $col3W)
            $v3 = ""
            if ($wrapped.Count -gt 0) { $v3 = $wrapped[0] }
            $mid += $sep + $script:UiDim + $v3 + $script:UiReset + (" " * ($col3W - $v3.Length))
            $used += $col3W + $sepW
        }
        $tail = $inner - $used
        if ($tail -lt 0) { $tail = 0 }
        if ($activities.ContainsKey($i)) {
            $activityLeft = 5 + $nameW + $statSepW
            if ($col2W -gt 0) { $activityLeft += $sepW + $col2W }
            if ($col3W -gt 0) { $activityLeft += $sepW + $col3W }
            $activityWidth = $inner - $activityLeft
            $activity = ("" + $activities[$i]) -replace "[\r\n]", " "
            if ($activity.Length -gt $activityWidth) { $activity = $activity.Substring(0, $activityWidth) }
            [void]$lines.Add("  " + $script:UiAccent + $script:UiVB + $script:UiReset + (" " * $activityLeft) +
                $script:UiDim + $activity + $script:UiReset + (" " * ($activityWidth - $activity.Length)) +
                $script:UiAccent + $script:UiVB + $script:UiReset)
        }
        $rowAt[$i - 1] = $lines.Count                       # the line this row starts on, for a click
        [void]$lines.Add("  " + $script:UiAccent + $script:UiVB + $script:UiReset + $ptr + $box + " " +
            $name + (" " * $namePad) + $mid + $statSep + $cell.Text + (" " * $tail) +
            $script:UiAccent + $script:UiVB + $script:UiReset)
        # The rest of a wrapped description. Only the Description cell carries
        # anything: the checkbox, the name and the version belong to the row
        # above, and repeating them would read as more rows than there are.
        #
        # These lines make the frame taller than one line per row, which the
        # redraw can afford because the height is still the SAME on every
        # redraw: an About and the column it wraps to are both fixed for the life
        # of the menu, so a row's height cannot change under it. That is exactly
        # what the phase sub-line could not promise - it appeared and vanished as
        # a row started and stopped running, which is why it needed a reserved
        # blank line and why it is gone.
        if ($wrapped.Count -gt 1) {
            # The TREE SPINE carries down the continuation lines. Without it the
            # connector column goes blank for as long as a description wraps, and
            # the line joining the add-ons snaps in half -- the same menu draws
            # an unbroken spine while it installs, where every row is one line,
            # so a description must not be what breaks it. Only a tee continues:
            # after the corner the tree has ended and a spine below it would
            # point at nothing. Built cell by cell and MEASURED as it goes, so
            # the width is arithmetic rather than a count of escape bytes.
            # Rows one level deeper carry their parent's spine as well as their
            # own (see $spine above); every glyph in it is one column.
            $spinePad = $nameW - $spine.Length
            if ($spinePad -lt 0) { $spinePad = 0 }
            $wleft = (" " * 5) + $spine + (" " * $spinePad)
            $wlen = 5 + $nameW
            if ($col2W -gt 0) {
                $wleft += $sep + (" " * $col2W)
                $wlen += $sepW + $col2W
            }
            $wlen += $sepW + $col3W + $statSepW
            $wpad = $inner - $wlen
            if ($wpad -lt 0) { $wpad = 0 }
            for ($k = 1; $k -lt $wrapped.Count; $k++) {
                $wl = $wrapped[$k]
                [void]$lines.Add("  " + $script:UiAccent + $script:UiVB + $script:UiReset +
                    $wleft + $sep + $script:UiDim + $wl + $script:UiReset +
                    (" " * ($col3W - $wl.Length)) + $statSep + (" " * $wpad) +
                    $script:UiAccent + $script:UiVB + $script:UiReset)
            }
        }
    }

    # The frame is still ONE height in every state, and now structurally so
    # rather than by arrangement: every row is exactly one line whatever it is
    # doing, so there is nothing left to reserve. That property is what the
    # redraw depends on - a frame that grows by a line pushes the console to
    # scroll, and once the screen has scrolled a cursor-up by the frame height no
    # longer lands at the frame's top. Every redraw after that is off by one and
    # the error accumulates, which is what strands the top of an old frame above
    # the new one near the bottom of a screen.
    [void]$lines.Add("  " + $script:UiAccent + $script:UiBL + ($script:UiHr * $inner) +
        $script:UiBR + $script:UiReset)

    $rowAt[$allRows.Count] = $lines.Count - 1
    $Table.RowAt = $rowAt
    $Table.Lines = $lines.Count
    # Recorded for Update-ExakitTable: while the geometry is unchanged it can
    # overwrite the frame in place instead of erasing the region first, and the
    # only two things that can make an overwrite leave something stale behind are
    # a change in height or a change in width.
    $Table.Width = $inner
    return ($lines -join "`r`n")
}

# Show-ExakitTable [-Table] [-Cursor] - the frame, printed. CRLF between rows on
# purpose: with VT processing on, a bare LF is a strict line feed that keeps the
# column, so a frame joined with "`n" would draw itself down a staircase.
# Twin of ui_table_render in ui.sh.
function Show-ExakitTable {
    param([hashtable]$Table = $null, [int]$Cursor = 0)
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return }
    $frame = Get-ExakitTableFrame -Table $Table -Cursor $Cursor
    # Every frame in this file starts with a carriage return - see
    # Update-ExakitTable for why an indented frame is not a cosmetic problem.
    try { [Console]::Write("`r" + $frame + "`r`n") } catch { }
}

# Update-ExakitTable [-Table] [-Cursor] - replace the frame already on screen
# with a new one, in ONE write. Twin of ui_table_redraw in ui.sh.
#
# OVERWRITTEN, not cleared and redrawn. [0J erases from the cursor to the end of
# the screen, so a clear-then-write leaves the region genuinely empty for the
# instant between the two - and five times a second that reads as the table
# flickering: something, nothing, something. Every line of a frame is padded to
# the box width, so while the geometry is identical an overwrite cannot leave a
# single stale character behind and the erase buys nothing.
#
# The erase is kept for the case where the geometry DID change - a resized
# console, or the first frame after the selection menu, which is one line taller
# because of the hint under it. Then old content really is left over and has to
# go.
function Update-ExakitTable {
    param([hashtable]$Table = $null, [int]$Cursor = 0)
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return }
    # Both halves of the PREVIOUS draw's geometry, read before the new frame
    # overwrites them on the table.
    $prev = [int]$Table.Lines
    if ($prev -lt 0) { $prev = 0 }
    $prevWidth = [int]$Table.Width
    $frame = Get-ExakitTableFrame -Table $Table -Cursor $Cursor
    $same = ($prev -eq [int]$Table.Lines -and $prevWidth -eq [int]$Table.Width)
    # The leading `r is not decoration either. Cursor-up PRESERVES the column, so
    # a cursor left mid-row by anything that printed without a newline - a spinner
    # frame, a progress line - makes the whole frame draw from that column, and
    # [0J clears only from there rightwards. What is left on screen is the first N
    # columns of the old frame with a new one starting inside it: several top
    # borders side by side on one line, at different widths. Twin of the same
    # carriage return in ui_table_redraw.
    try {
        if ($prev -le 0) {
            [Console]::Write("`r" + $frame + "`r`n")
        } elseif ($same) {
            [Console]::Write("`r$($script:UiEsc)[${prev}A" + $frame + "`r`n")
        } else {
            [Console]::Write("`r$($script:UiEsc)[${prev}A$($script:UiEsc)[0J" + $frame + "`r`n")
        }
    } catch { }
}

# Set-ExakitTableRow -Row <n> -State <state> [-Pct] [-Ceiling] [-Secs] [-Phase]
# [-Final] - one row has changed. Twin of ui_table_set in ui.sh.
function Set-ExakitTableRow {
    param(
        [Parameter(Mandatory)][int]$Row,
        [Parameter(Mandatory)][ValidateSet("idle", "waiting", "running", "done", "failed", "skipped")][string]$State,
        [int]$Pct = 0, [int]$Ceiling = 0, [int]$Secs = 0,
        [string]$Phase = "", [string]$Final = "",
        [hashtable]$Table = $null
    )
    if ($State -eq "running") { Write-ExakitProgressLog -Pct "$Pct" -Phase $Phase }
    elseif ($State -eq "done") { Write-ExakitProgressLog -Pct "100" -Phase $Final }
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return }
    if ($Row -lt 1 -or $Row -gt $Table.Rows.Count) { return }
    $r = $Table.Rows[$Row - 1]
    # A row that was already running keeps its clock: a new PHASE inside the same
    # job must not restart the elapsed count the reader is watching. Only entering
    # "running" starts one.
    if ($State -eq "running") {
        if ($r.State -ne "running" -or $null -eq $r.SegT0) { $r.SegT0 = Get-Date }
    } else {
        $r.SegT0 = $null
    }
    $r.State = $State
    $r.Pct = $Pct
    $r.Ceiling = $Ceiling
    $r.Secs = $Secs
    $r.Phase = $Phase
    $r.Final = $Final
}

# Set-ExakitTableTicks -Rows <n[]> - mark which rows are ticked, and only those.
# Twin of ui_table_tick in ui.sh.
function Set-ExakitTableTicks {
    param([int[]]$Rows = @(), [hashtable]$Table = $null)
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return }
    for ($i = 1; $i -le $Table.Rows.Count; $i++) {
        $r = $Table.Rows[$i - 1]
        $on = [bool]($Rows -contains $i)
        # A disabled row can never carry a tick, whoever asked. Select All spans a
        # range that may contain one, and the defaults are built by the caller -
        # this is the one place both of those pass through.
        if ($r.State -eq "disabled") { $on = $false }
        $r.Tick = $on
    }
}

# Disable-ExakitTableRow -Row <n> -Note <text> - that row can be read but never
# picked: drawn dim with no checkbox and the note reading on from the label
# ("Cursor - not installed"), skipped by the cursor, by Space and by Select All.
#
# It exists so a menu can show the WHOLE set of options and say why the ones it
# cannot offer are missing. The MCP client list is the case: a list that quietly
# omitted the clients this machine does not have would read as "the kit supports
# four clients", and the reader has no way to tell a short list from a filtered
# one. The note is the answer to the question the row raises.
# Twin of ui_table_disable in ui.sh.
function Disable-ExakitTableRow {
    param(
        [Parameter(Mandatory)][int]$Row,
        [string]$Note = "",
        [hashtable]$Table = $null
    )
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return }
    if ($Row -lt 1 -or $Row -gt $Table.Rows.Count) { return }
    $r = $Table.Rows[$Row - 1]
    $r.State = "disabled"
    $r.Tick = $false
    # The note goes in the FINAL field: it is what this row has to say for
    # itself, which is exactly what that field is for.
    $r.Final = $Note
    $r.SegT0 = $null
}

# Start-ExakitTable [-Table] - animate the table in place. Returns $false when it
# did not start (no console, no colour, something already animating), which is the
# caller's cue to narrate in plain lines instead. Twin of ui_table_begin in ui.sh.
function Start-ExakitTable {
    param([hashtable]$Table = $null)
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return $false }
    if (-not $script:UiFancy) { return $false }
    if ($script:UiTableLive) { return $false }
    # ONE animation at a time: a spinner and a table redrawing the same rows
    # produce a flicker, and the loser's handle is lost the moment the winner
    # overwrites it.
    #
    # STOPPED, not refused. Start-ExakitSpinner takes a nesting reference when
    # something is already animating; this cannot, because the table REPLACES the
    # step's narration - and refusing here meant the table was drawn and then
    # never redrawn, which every caller reads as "no console" and answers by
    # falling back to plain lines. Nor may the spinner simply be abandoned: an
    # orphaned spinner keeps printing its own line without a trailing newline
    # every 90ms, which leaves the cursor mid-row for the frame that follows, and
    # cursor-up preserves the column (see Update-ExakitTable). The nesting count
    # is zeroed first because Stop-ExakitSpinner gives back a reference instead of
    # stopping while one is outstanding. Twin of the same block in ui_table_begin.
    if ($null -ne $script:UiSpinFlag) {
        $script:UiSpinNested = 0
        try { Stop-ExakitSpinner } catch { }
    }
    $src = $script:UiTableSrcText
    if (-not $src -and $script:UiTableSrc) {
        try { $src = [System.IO.File]::ReadAllText($script:UiTableSrc) } catch { $src = "" }
    }
    if (-not $src) { return $false }
    try {
        $Table.Run = $true
        $Table.Stop = $false
        $Table.Alive = $false
        # Measured ONCE. A console resized mid-load keeps the width it started
        # with, which is a fair trade for not measuring five times a second.
        try { $Table.Cols = [Console]::WindowWidth } catch { }
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('tbl', $Table)
        $rs.SessionStateProxy.SetVariable('uiSrc', $src)
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript({
            # This file's own frame builder and palette, so there is exactly one
            # of each. Forced fancy: the only way to reach here is for the parent
            # to have been fancy, and the runspace's own detection has no console
            # of its own to ask.
            . ([scriptblock]::Create($uiSrc))
            $script:UiFancy = $true
            Set-ExakitPalette
            while ($tbl.Run) {
                # ONE frame, ONE write. Rendered straight to the console, a stop
                # could land between two of a frame's rows: the cursor would then
                # be part-way through a table nobody had finished, and the next
                # cursor-up by a frame height would land INSIDE it and clear from
                # there - which strands the top of a table on screen with the
                # final one printed under it.
                Update-ExakitTable -Table $tbl -Cursor 0
                $tbl.Alive = $true
                # Asked to stop: finish the frame that is on screen and go, so the
                # parent inherits a cursor sitting at a frame boundary.
                if ($tbl.Stop) { break }
                Start-Sleep -Milliseconds 200
            }
        })
        try { [Console]::Write("$($script:UiEsc)[?25l") } catch { }
        $handle = $ps.BeginInvoke()
        # Wait for the FIRST FRAME before claiming the screen. An animator that
        # never painted would leave the loaders silent underneath it (they stop
        # narrating precisely because the table is supposed to be narrating), and
        # that reads from the outside as a data load that hung.
        $waited = 0
        while (-not $Table.Alive -and $waited -lt 80) {
            Start-Sleep -Milliseconds 25
            $waited++
        }
        if (-not $Table.Alive) {
            $Table.Run = $false
            try { $ps.Stop(); $ps.Dispose() } catch { }
            try { $rs.Close(); $rs.Dispose() } catch { }
            try { [Console]::Write("$($script:UiEsc)[?25h") } catch { }
            return $false
        }
        $script:UiTablePs = $ps
        $script:UiTableRs = $rs
        $script:UiTableHandle = $handle
        $script:UiTableLive = $true
        # The table now owns the animation slot, so every Start-ExakitSpinner and
        # Start-ExakitProgress underneath it takes a reference instead of painting
        # (see their guards) and gives it back on its own Stop.
        $script:UiSpinNested = 0
        return $true
    } catch {
        $script:UiTableLive = $false
        $script:UiTablePs = $null
        $script:UiTableRs = $null
        $script:UiTableHandle = $null
        return $false
    }
}

# Stop-ExakitTable [-Table] - stop animating and leave the FINAL table on screen.
# Safe to call when nothing is animating. Twin of ui_table_end in ui.sh.
function Stop-ExakitTable {
    param([hashtable]$Table = $null)
    if ($null -eq $Table) { $Table = $script:UiTable }
    if (-not $script:UiTableLive) { return }
    $script:UiTableLive = $false
    # ASKED to stop, not shot. The animator finishes the frame it is drawing and
    # exits, which is the only way the cursor is guaranteed to be at a frame
    # boundary when this function starts counting lines. A Stop() is still the
    # backstop for an animator that has somehow wedged.
    if ($null -ne $Table) { $Table.Stop = $true }
    $waited = 0
    while ($waited -lt 30) {
        $busy = $false
        try { if ($null -ne $script:UiTableHandle -and -not $script:UiTableHandle.IsCompleted) { $busy = $true } } catch { }
        if (-not $busy) { break }
        Start-Sleep -Milliseconds 50
        $waited++
    }
    if ($null -ne $Table) { $Table.Run = $false }
    try { if ($null -ne $script:UiTablePs) { $script:UiTablePs.Stop(); $script:UiTablePs.Dispose() } } catch { }
    try { if ($null -ne $script:UiTableRs) { $script:UiTableRs.Close(); $script:UiTableRs.Dispose() } } catch { }
    $script:UiTablePs = $null
    $script:UiTableRs = $null
    $script:UiTableHandle = $null
    $script:UiSpinNested = 0
    try { [Console]::Write("$($script:UiEsc)[?25h") } catch { }
    # Keys typed while it animated are thrown away, so a stray Enter cannot
    # answer the next question on its own. (The console does not echo them while
    # nothing reads, so the frame itself stays put.) Twin of _ui_input_release.
    Clear-ExakitKeyBuffer
    # The animator can be stopped part-way through a frame, so the last thing
    # drawn is redrawn deliberately rather than trusted.
    if ($null -ne $Table) { Update-ExakitTable -Table $Table -Cursor 0 }
}

# Stop-ExakitAnimation - stop whatever this session is animating, table or
# spinner, before printing something the reader must not lose. Fail() calls this
# first for exactly that reason.
#
# Twin of ui_animation_stop in ui.sh, and it does ui_table_abort's job too: bash
# needs a separate abort because a trap can only name a function and cannot be
# handed the state file, while here the live table is module state that one entry
# point can always find.
function Stop-ExakitAnimation {
    if ($script:UiTableLive) { Stop-ExakitTable }
    else { try { Stop-ExakitSpinner } catch { } }
    Restore-ExakitCursor
}

# --- the tree group modes (collapse, one, first) ----------------------------
# Twins of the _ui_checkbox_tree_* helpers in common.sh, shared by
# Read-ExakitCheckboxMenu and Invoke-ExakitTableMenu. A tree mode is one or
# more words joined by "+":
#   collapse - the children are HIDDEN until the parent is ticked (not drawn,
#              skipped by the cursor); ticking the parent ticks no child, and
#              unticking it clears every row in the range.
#   one      - the parent's DIRECT children are one-of-N radio rows: picking
#              one unpicks the others and clears the rows under them, and Space
#              on the picked one changes nothing. A direct child is a row of the
#              range that no spec nested in it claims. Enter is refused while a
#              ticked parent's "one" group has nothing picked.
#   first    - with "one": opening the parent picks its first selectable
#              direct child.
# $Specs is the menu's list of @{ Parent; First; Last; Mode } (innermost
# first); $Pickable the rows that can be ticked at all. Nothing here changes
# the any/all/master/claim modes.

function Test-ExakitTreeMode {
    param([string]$Mode, [string]$Word)
    return (("+" + $Mode + "+").Contains("+" + $Word + "+"))
}

# Test-ExakitTreeSpecs - whether any spec uses a tree mode.
function Test-ExakitTreeSpecs {
    param($Specs)
    foreach ($s in @($Specs)) {
        if ($null -eq $s) { continue }
        if ((Test-ExakitTreeMode $s.Mode "collapse") -or (Test-ExakitTreeMode $s.Mode "one")) { return $true }
    }
    return $false
}

# ConvertTo-ExakitGroupSpecs - "parent:first:last[:mode]" strings to the
# hashtables the menus use; a spec missing a field is left out.
function ConvertTo-ExakitGroupSpecs {
    param([string[]]$Groups = @())
    $out = @()
    foreach ($g in $Groups) {
        $parts = ("" + $g).Split(":")
        if ($parts.Count -lt 3) { continue }
        $gm = "any"
        if ($parts.Count -ge 4) { $gm = $parts[3] }
        $out += @{ Parent = [int]$parts[0]; First = [int]$parts[1]; Last = [int]$parts[2]; Mode = $gm }
    }
    return $out
}

# Get-ExakitTreeMembers - the direct children of one spec's parent.
function Get-ExakitTreeMembers {
    param($Specs, [int]$Parent, [int]$First, [int]$Last, $Pickable)
    $out = @()
    for ($r = $First; $r -le $Last; $r++) {
        if ($null -ne $Pickable -and -not (@($Pickable) -contains $r)) { continue }
        $inner = $false
        foreach ($s in @($Specs)) {
            if ($null -eq $s) { continue }
            $sp = [int]$s.Parent
            if ($sp -eq $Parent) { continue }
            if ($sp -lt $First -or $sp -gt $Last) { continue }
            if ($r -ge [int]$s.First -and $r -le [int]$s.Last) { $inner = $true; break }
        }
        if (-not $inner) { $out += $r }
    }
    return $out
}

# Get-ExakitTreeRadio - every radio row (a direct child of a "one" group).
function Get-ExakitTreeRadio {
    param($Specs, $Pickable)
    $out = @()
    foreach ($s in @($Specs)) {
        if ($null -eq $s) { continue }
        if (-not (Test-ExakitTreeMode $s.Mode "one")) { continue }
        foreach ($m in @(Get-ExakitTreeMembers -Specs $Specs -Parent $s.Parent -First $s.First -Last $s.Last -Pickable $Pickable)) {
            if (-not ($out -contains $m)) { $out += $m }
        }
    }
    return $out
}

# Get-ExakitTreeHidden - the rows a closed "collapse" group hides.
function Get-ExakitTreeHidden {
    param($Specs, $Selection)
    $out = @()
    foreach ($s in @($Specs)) {
        if ($null -eq $s) { continue }
        if (-not (Test-ExakitTreeMode $s.Mode "collapse")) { continue }
        if (@($Selection) -contains [int]$s.Parent) { continue }
        for ($r = [int]$s.First; $r -le [int]$s.Last; $r++) { if (-not ($out -contains $r)) { $out += $r } }
    }
    return $out
}

# Get-ExakitTreeMissing - the parent of the first open "one" group with
# nothing picked; 0 when every open group has its pick.
function Get-ExakitTreeMissing {
    param($Specs, $Selection, $Pickable)
    foreach ($s in @($Specs)) {
        if ($null -eq $s) { continue }
        if (-not (Test-ExakitTreeMode $s.Mode "one")) { continue }
        if (-not (@($Selection) -contains [int]$s.Parent)) { continue }
        $members = @(Get-ExakitTreeMembers -Specs $Specs -Parent $s.Parent -First $s.First -Last $s.Last -Pickable $Pickable)
        if ($members.Count -eq 0) { continue }
        $any = $false
        foreach ($m in $members) { if (@($Selection) -contains $m) { $any = $true; break } }
        if (-not $any) { return [int]$s.Parent }
    }
    return 0
}

# Update-ExakitTreeGroup - one tree spec's rule after row $Toggled was toggled;
# $Selection is the menu's List[int] and is changed in place.
function Update-ExakitTreeGroup {
    param($Selection, [int]$Toggled, $Spec, $Specs, $Pickable)
    $gp = [int]$Spec.Parent; $gf = [int]$Spec.First; $gl = [int]$Spec.Last; $gm = [string]$Spec.Mode
    if ($Toggled -eq $gp) {
        if ($Selection.Contains($gp)) {
            # Opened: nothing under it is ticked, unless "first" picks its
            # first direct child.
            if ((Test-ExakitTreeMode $gm "one") -and (Test-ExakitTreeMode $gm "first")) {
                $members = @(Get-ExakitTreeMembers -Specs $Specs -Parent $gp -First $gf -Last $gl -Pickable $Pickable)
                if ($members.Count -gt 0 -and -not $Selection.Contains([int]$members[0])) { [void]$Selection.Add([int]$members[0]) }
            }
        } else {
            # Closed: nothing under it stays ticked.
            for ($r = $gf; $r -le $gl; $r++) { [void]$Selection.Remove($r) }
        }
        return
    }
    if ($Toggled -lt $gf -or $Toggled -gt $gl) { return }
    if (-not $Selection.Contains($Toggled)) { return }
    if (Test-ExakitTreeMode $gm "one") {
        $members = @(Get-ExakitTreeMembers -Specs $Specs -Parent $gp -First $gf -Last $gl -Pickable $Pickable)
        if ($members -contains $Toggled) {
            # Picked: every other row of the range goes - the other radio rows
            # and their branches - but the picked row's own branch (an inner
            # spec, applied first, may have just filled it) stays.
            $keep = @($Toggled)
            foreach ($s in @($Specs)) {
                if ($null -eq $s -or [int]$s.Parent -ne $Toggled) { continue }
                for ($r = [int]$s.First; $r -le [int]$s.Last; $r++) { $keep += $r }
            }
            for ($r = $gf; $r -le $gl; $r++) {
                if (-not ($keep -contains $r)) { [void]$Selection.Remove($r) }
            }
        }
    }
    # A row under the parent went on: the parent is on.
    if (-not $Selection.Contains($gp)) { [void]$Selection.Add($gp) }
}

# Get-ExakitTreeArrow - what Left or Right does on row $Row in a menu with
# "collapse" groups, as the exakit-demo mock does it. Returns "toggle" (Right
# on a closed collapse parent opens it, as Space would; Left on an open one
# that is no one's child closes it), "move <r>" (Right on an open parent: its
# first row shown that can be picked; Left on a row under a collapse parent:
# that innermost parent), or "" (no children and no parent). A row that is
# both answers Left as a child. Twin of _ui_checkbox_tree_arrow.
function Get-ExakitTreeArrow {
    param([string]$Direction, [int]$Row, $Selection, $Specs, $Pickable)
    $own = $null; $up = 0; $upW = -1
    foreach ($s in @($Specs)) {
        if ($null -eq $s -or -not (Test-ExakitTreeMode $s.Mode "collapse")) { continue }
        if ([int]$s.Parent -eq $Row) { $own = $s }
        if ($Row -ge [int]$s.First -and $Row -le [int]$s.Last) {
            $w = [int]$s.Last - [int]$s.First
            if ($upW -lt 0 -or $w -lt $upW) { $up = [int]$s.Parent; $upW = $w }
        }
    }
    $open = (@($Selection) -contains $Row)
    if ($Direction -eq "Right") {
        if ($null -eq $own) { return "" }
        if (-not $open) { return "toggle" }
        $hidden = @(Get-ExakitTreeHidden -Specs $Specs -Selection $Selection)
        for ($c = [int]$own.First; $c -le [int]$own.Last; $c++) {
            if ($null -ne $Pickable -and -not (@($Pickable) -contains $c)) { continue }
            if ($hidden -contains $c) { continue }
            return ("move " + $c)
        }
        return ""
    }
    if ($up -gt 0) { return ("move " + $up) }
    if ($null -ne $own -and $open) { return "toggle" }
    return ""
}

# Test-ExakitTreeCollapseOn - whether a "collapse" group is in the specs (the
# hint then says "to open").
function Test-ExakitTreeCollapseOn {
    param($Specs)
    foreach ($s in @($Specs)) { if ($null -ne $s -and (Test-ExakitTreeMode $s.Mode "collapse")) { return $true } }
    return $false
}

# Test-ExakitTreeRadioRepick - Space on the picked radio row: it is picked
# again and nothing else changes. Called after the toggle took it out; puts it
# back and answers $true, so the menu applies no spec.
function Test-ExakitTreeRadioRepick {
    param($Selection, [int]$Toggled, $Radio)
    if ($Selection.Contains($Toggled)) { return $false }
    if (-not (@($Radio) -contains $Toggled)) { return $false }
    [void]$Selection.Add($Toggled)
    return $true
}

# Invoke-ExakitTableMenu - the SELECTION phase of the same table: ticks are
# toggled in the rows the progress will later fill in, so the reader never has to
# map one screen onto another. Returns the selected 1-based row numbers, ascending.
#
# The key handling is Read-ExakitCheckboxMenu's, deliberately: same keys, same
# hint, same group and exclusive semantics, so there is one thing to learn.
# Twin of ui_table_menu in ui.sh.
#
# -Groups (optional): further "parent:first:last[:mode]" specs, applied IN ORDER
# and BEFORE the single -GroupParent group - innermost first, so a nested group
# settles its own parent before the group above re-reads that parent as one of
# its children. Read-ExakitCheckboxMenu's -Groups, and the whitespace-separated
# EXAKIT_TABLE_GROUP in ui.sh. The marketplace's add-ons table is the case: an
# add-on row is a "claim" parent of its child rows, inside Select All.
#
# -OnScreen (optional): how many lines of this table - frame plus anything
# printed under it - are ALREADY on screen, so a re-ask overwrites them instead
# of drawing a second table below them. The MCP step passes it when an
# unconfirmed "Skip" sends the reader back to the menu. Twin of
# UI_TABLE_MENU_ONSCREEN.
#
# -Auto (or $env:UI_TABLE_AUTO = "1", which reaches a child process): nobody is
# asked. The table is drawn once with its defaults ticked, they are the answer,
# and it counts as confirmed - the caller was told to do exactly this (`exakit
# persona add`). No key is read; Start-ExakitTable then turns the same frame
# into the progress display. Twin of UI_TABLE_AUTO in ui_table_menu.
$script:UiTableNoBox = @()      # rows drawn without a checkbox and never picked (UI_TABLE_NOBOX)
$script:UiTableLocked = @()     # of those, rows drawn ticked and dimmed: always on (UI_TABLE_LOCKED)

function Invoke-ExakitTableMenu {
    param(
        [hashtable]$Table = $null,
        [int[]]$Defaults = @(),
        [int]$ExclusiveIndex = 0,
        [int]$GroupParent = 0, [int]$GroupFirst = 0, [int]$GroupLast = 0,
        [string]$GroupMode = "any",
        [string[]]$Groups = @(),
        [int]$OnScreen = 0,
        # The row the cursor starts on; 0 keeps row 2, past a "Select All" row.
        # exakit connect's table has none and starts on 1. ⇄ UI_TABLE_MENU_START.
        [int]$StartRow = 0,
        # Called before each frame, $true while something behind the menu still
        # changes the table's rows (the install's own add-ons installing while
        # the rest are asked about): the menu then redraws while no key comes,
        # so their bars move. Twin of UI_TABLE_MENU_LIVE.
        [scriptblock]$Live = $null,
        [switch]$Auto
    )
    # ? on a row: $script:UiTableHelp (a scriptblock, set by the caller) is
    # called with the cursor's row, to show that row's guide (exakit connect:
    # the connector's); the hint then says "? guide". Unset, ? does nothing.
    # Twin of UI_TABLE_HELP.
    $Help = $script:UiTableHelp
    if ($null -eq $Table) { $Table = $script:UiTable }
    if ($null -eq $Table) { return @() }
    $n = $Table.Rows.Count
    if ($n -lt 1) { return @() }
    # A MENU REPLACES the narration above it, the same as Start-ExakitTable: a
    # spinner still animating here prefixes the menu's rows with its frames and
    # keeps going while the menu waits for a key (the install's add-on offer
    # starts one before its table is up). Stopped, nesting zeroed, before the
    # first row is drawn. $script:UiTableMenuSpin (cleared on use): the
    # caller's spinner runs on while the frame is built and stops right before
    # it is drawn - exakit connect's wait, said until its menu is there. Twin
    # of the same block in ui_table_menu.
    $spinOff = {
        if ($null -ne $script:UiSpinFlag) {
            $script:UiSpinNested = 0
            try { Stop-ExakitSpinner } catch { }
        }
    }
    if (-not $script:UiTableMenuSpin) { & $spinOff }
    $script:UiTableMenuSpin = $false
    $sel = New-Object 'System.Collections.Generic.List[int]'
    foreach ($d in $Defaults) {
        if ($d -ge 1 -and $d -le $n -and -not $sel.Contains($d)) { [void]$sel.Add($d) }
    }
    # Which rows can be ticked at all. A disabled row is drawn but never
    # selectable: the cursor steps over it, Space ignores it, and Select All
    # leaves it alone - that last one because $applyGroup below walks only the
    # pickable children, so there is no second rule to keep in step.
    $pickable = New-Object 'System.Collections.Generic.List[int]'
    for ($i = 1; $i -le $n; $i++) {
        if ($Table.Rows[$i - 1].State -ne "disabled" -and -not (@($script:UiTableNoBox) -contains $i)) { [void]$pickable.Add($i) }
    }
    # Move the cursor, stepping over the rows nobody can pick. Returns the new row
    # rather than assigning it: a scriptblock runs in a child scope, so an
    # assignment in here would never reach the caller's $cur.
    $step = {
        param($from, $dir)
        $at = $from
        $tries = 0
        while ($tries -lt $n) {
            $at = $at + $dir
            if ($at -lt 1) { $at = $n }
            if ($at -gt $n) { $at = 1 }
            # A row a closed "collapse" group hides cannot be reached either.
            if ($pickable.Contains($at) -and -not (@($Table.Hidden) -contains $at)) { return $at }
            $tries++
        }
        return $from
    }
    # Every group, innermost first: the -Groups specs, then the single named
    # one. The tree modes (collapse, one) need the whole list up front: which
    # rows are radio buttons, which a closed group hides. Empty for every other
    # table, which is then drawn exactly as before.
    $groupSpecs = @(ConvertTo-ExakitGroupSpecs -Groups $Groups)
    if ($GroupParent -ge 1) {
        $groupSpecs += @{ Parent = $GroupParent; First = $GroupFirst; Last = $GroupLast; Mode = $GroupMode }
    }
    $treeOn = Test-ExakitTreeSpecs -Specs $groupSpecs
    $Table.Radio = @(); $Table.Hidden = @()
    if ($treeOn) {
        $Table.Radio = @(Get-ExakitTreeRadio -Specs $groupSpecs -Pickable $pickable)
        $Table.Hidden = @(Get-ExakitTreeHidden -Specs $groupSpecs -Selection $sel)
    }

    $interactive = Test-ExakitMenuConsole
    # CONFIRMED means a human pressed Enter on this table - nothing else. A
    # caller about to INSTALL things needs the distinction: the defaults
    # standing without a console is right for the data-load and MCP menus, and
    # wrong for one whose defaults are "everything". Twin of
    # EXAKIT_TABLE_CONFIRMED in ui.sh.
    $script:ExakitTableConfirmed = $false
    if ($Auto -or $env:UI_TABLE_AUTO -eq "1") {
        & $spinOff
        Set-ExakitTableTicks -Rows @($sel) -Table $Table
        Show-ExakitTable -Table $Table -Cursor 0
        $script:ExakitTableConfirmed = $true
        $Table.Remove("Radio"); $Table.Remove("Hidden")
        return @($sel | Sort-Object)
    }
    if (-not $interactive -or -not $script:UiFancy) {
        # No console to answer with: the defaults stand, and the table is printed
        # once so a log still shows what was chosen.
        & $spinOff
        Set-ExakitTableTicks -Rows @($sel) -Table $Table
        Show-ExakitTable -Table $Table -Cursor 0
        $Table.Remove("Radio"); $Table.Remove("Hidden")
        return @($sel | Sort-Object)
    }

    # Toggling a group parent ON selects every child, OFF clears them all;
    # toggling a child re-derives the parent per its mode - "all" makes it a
    # MASTER toggle (checked only while EVERY child is), "any" a group header,
    # "master" is "all" downward only (a child may release the parent, never
    # claim it), and "claim" the other way round: a child going ON ticks the
    # parent, one going OFF leaves it as it was - a parent its children need but
    # that stands on its own. Every group, innermost first: the -Groups specs,
    # then the single named one ($groupSpecs, built above). A tree spec
    # (collapse, one) has its own rule, Update-ExakitTreeGroup.
    $applyGroup = {
        param($toggled)
        if ($treeOn -and (Test-ExakitTreeRadioRepick -Selection $sel -Toggled $toggled -Radio $Table.Radio)) { return }
        foreach ($spec in $groupSpecs) {
            $gp = [int]$spec.Parent; $gf = [int]$spec.First; $gl = [int]$spec.Last; $gmode = [string]$spec.Mode
            if ($gp -lt 1 -or $gf -lt 1 -or $gl -lt $gf) { continue }
            if ((Test-ExakitTreeMode $gmode "collapse") -or (Test-ExakitTreeMode $gmode "one")) {
                Update-ExakitTreeGroup -Selection $sel -Toggled $toggled -Spec $spec -Specs $groupSpecs -Pickable $pickable
                continue
            }
            if ($toggled -eq $gp) {
                $parentOn = $sel.Contains($gp)
                for ($c = $gf; $c -le $gl; $c++) {
                    if ($c -lt 1 -or $c -gt $n) { continue }
                    # A disabled row can sit inside the range (a group spans a
                    # small tree), so Select All has to step over it rather than
                    # tick it.
                    if (-not $pickable.Contains($c)) { [void]$sel.Remove($c); continue }
                    if ($parentOn) { if (-not $sel.Contains($c)) { [void]$sel.Add($c) } }
                    else { [void]$sel.Remove($c) }
                }
            } elseif ($toggled -ge $gf -and $toggled -le $gl) {
                if ($gmode -eq "master" -and $sel.Contains($toggled)) { continue }
                if ($gmode -eq "claim" -and -not $sel.Contains($toggled)) { continue }
                $on = $false
                if ($gmode -eq "all") {
                    $on = $true
                    for ($c = $gf; $c -le $gl; $c++) {
                        if ($c -lt 1 -or $c -gt $n) { continue }
                        # ...and the all-children rule must not wait for one
                        # either, or a machine missing one client could never
                        # tick Select All.
                        if (-not $pickable.Contains($c)) { continue }
                        if (-not $sel.Contains($c)) { $on = $false; break }
                    }
                } elseif ($gmode -eq "claim") {
                    $on = $true
                } elseif ($gmode -ne "master") {
                    for ($c = $gf; $c -le $gl; $c++) {
                        if ($c -lt 1 -or $c -gt $n) { continue }
                        if (-not $pickable.Contains($c)) { continue }
                        if ($sel.Contains($c)) { $on = $true; break }
                    }
                }
                if ($on) { if (-not $sel.Contains($gp)) { [void]$sel.Add($gp) } }
                else { [void]$sel.Remove($gp) }
            }
        }
    }
    # An option that cannot be combined with the others - think "Skip". Selecting
    # it clears every other choice; selecting any other choice clears it.
    $applyExclusive = {
        param($toggled)
        if ($ExclusiveIndex -lt 1) { return }
        if ($toggled -eq $ExclusiveIndex) {
            if ($sel.Contains($ExclusiveIndex)) { $sel.Clear(); [void]$sel.Add($ExclusiveIndex) }
        } elseif ($sel.Contains($ExclusiveIndex)) {
            [void]$sel.Remove($ExclusiveIndex)
        }
    }

    # The cursor starts on the FIRST DATASET, not on the "Select All" row above
    # it: the group row is the one answer nobody has to move to - and never on a
    # row that cannot be picked, or the first Space would land on one.
    $cur = 1
    if ($StartRow -ge 1 -and $StartRow -le $n) { $cur = $StartRow }
    elseif ($n -ge 2) { $cur = [int](& $step $cur 1) }
    if (-not $pickable.Contains($cur)) { $cur = [int](& $step $cur 1) }
    # Enter refused for an open "one" group with nothing picked: said under the
    # hint until the next key.
    $note = ""
    # Normally nothing of this table is on screen yet; a re-ask says otherwise.
    $drawn = 0
    if ($OnScreen -gt 0) { $drawn = $OnScreen }
    # Only keys pressed once the table is up answer it (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    # A click ticks or unticks the row under it, like Space; Enter still confirms.
    Enable-ExakitMenuMouse
    try {
    while ($true) {
        $busy = $false
        if ($null -ne $Live) { $busy = [bool](& $Live) }
        Set-ExakitTableTicks -Rows @($sel) -Table $Table
        # Built first, then written in ONE write. The other order - clear, then
        # spend time assembling - is what flickered: the region was genuinely
        # empty for that whole time.
        $drawnWidth = [int]$Table.Width
        $frame = Get-ExakitTableFrame -Table $Table -Cursor $cur
        $openHint = ""
        if ($treeOn -and (Test-ExakitTreeCollapseOn -Specs $groupSpecs)) { $openHint = " · → to open" }
        $helpHint = ""
        if ($null -ne $Help) { $helpHint = " · ? guide" }
        # [K ends each line: redrawn in place, the hint row is written over
        # whatever was there, and a longer leftover (the table's own bottom
        # border, seen live as "Enter to confirm────…╯") stayed on its right.
        $hint = "      " + $script:UiDim + "↑/↓ to move · Space to toggle" + $openHint + " · Enter to confirm" + $helpHint + $script:UiReset + $script:UiEsc + "[K"
        $extra = 0
        # DescUnder: the description of the row under the cursor (its Col3) on a
        # line of its own under the hint, for a table too narrow to keep its
        # Description column (the install's add-ons). One line, cut to the
        # console, drawn even when empty so the menu keeps one height. Twin of
        # UI_TABLE_DESC_UNDER in ui_table_menu.
        if ($Table.ContainsKey("DescUnder") -and $Table.DescUnder) {
            $desc = ""
            if ($cur -ge 1 -and $cur -le $Table.Rows.Count) { $desc = ("" + $Table.Rows[$cur - 1].Col3) -replace "`r?`n", " " }
            $descW = 80
            if ([int]$Table.Cols -gt 0) { $descW = [int]$Table.Cols }
            $descW = $descW - 9
            if ($descW -lt 10) { $descW = 10 }
            if ($desc.Length -gt $descW) { $desc = $desc.Substring(0, $descW - $script:UiEllipsis.Length) + $script:UiEllipsis }
            $hint += "`r`n      " + $script:UiDim + $desc + $script:UiReset + $script:UiEsc + "[K"
            $extra = 1
        }
        if ($note) {
            $hint += "`r`n    " + $script:UiWarn + "!" + $script:UiReset + " " + $note + $script:UiEsc + "[K"
            $extra = $extra + 1; $note = ""
        }
        # Overwritten in place while the geometry is unchanged, and only erased
        # when it is not - the same rule as Update-ExakitTable, for the same
        # reason: [0J empties the region for the instant before the new frame
        # lands, and on a keypress-driven redraw that is a visible blank flash.
        # The hint is a constant, so its own line is always exactly as long.
        #
        # ...and from column 0, like every other frame this file writes: cursor-up
        # preserves the column, so a cursor left mid-row would indent the frame and
        # an erase would spare the first N columns of the one before it.
        $sameGeom = ($drawn -eq ([int]$Table.Lines + 1 + $extra) -and $drawnWidth -eq [int]$Table.Width)
        & $spinOff
        if ($drawn -le 0) {
            [Console]::Write("`r" + $frame + "`r`n" + $hint + "`r`n")
        } elseif ($sameGeom) {
            [Console]::Write("`r$($script:UiEsc)[${drawn}A" + $frame + "`r`n" + $hint + "`r`n")
        } else {
            [Console]::Write("`r$($script:UiEsc)[${drawn}A$($script:UiEsc)[0J" + $frame + "`r`n" + $hint + "`r`n")
        }
        $drawn = [int]$Table.Lines + 1 + $extra
        # No key in a quarter second while the rows move: draw them again.
        if ($busy -and -not (Wait-ExakitMenuKey -Milliseconds 250)) { continue }
        $key = Read-ExakitMenuKey
        $confirmed = $false
        if ($key.Name -eq 'Click') {
            # The click picks the row under it and toggles it, as Space would there.
            $hit = Get-ExakitMenuClickRow -Y $key.Y -Drawn $drawn -Starts $Table.RowAt
            if ($hit -ge 1 -and $pickable.Contains($hit)) { $cur = $hit; $key = @{ Name = 'Space' } }
        }
        switch ($key.Name) {
            "Enter"     {
                # Enter on the exclusive row (Skip) answers Skip, whatever else
                # is ticked: pending rows start ticked, so "move to Skip, press
                # Enter" used to load them anyway. Twin of ui_table_menu.
                if ($ExclusiveIndex -ge 1 -and $cur -eq $ExclusiveIndex) { $sel.Clear(); [void]$sel.Add($ExclusiveIndex) }
                $miss = 0
                if ($treeOn) { $miss = Get-ExakitTreeMissing -Specs $groupSpecs -Selection $sel -Pickable $pickable }
                if ($miss -gt 0) { $note = "Pick one of the options under " + $Table.Rows[$miss - 1].Label + "." }
                elseif ($sel.Count -gt 0) { $confirmed = $true; $script:ExakitTableConfirmed = $true }
            }
            "Space"     {
                # A row that cannot be picked cannot be toggled either. The cursor
                # never rests on one, so this catches only the keypress that
                # arrives before the cursor has moved at all.
                if ($pickable.Contains($cur)) {
                    if ($sel.Contains($cur)) { [void]$sel.Remove($cur) } else { [void]$sel.Add($cur) }
                    & $applyGroup $cur
                    & $applyExclusive $cur
                }
            }
            "Up"        { $cur = [int](& $step $cur (-1)) }
            "Down"      { $cur = [int](& $step $cur 1) }
            { $_ -eq "Left" -or $_ -eq "Right" } {
                # Right opens a collapse group or steps into it, Left steps out
                # or closes it; nothing in any other table.
                if ($treeOn) {
                    $act = Get-ExakitTreeArrow -Direction $key.Name -Row $cur -Selection $sel -Specs $groupSpecs -Pickable $pickable
                    if ($act -eq "toggle") {
                        if ($sel.Contains($cur)) { [void]$sel.Remove($cur) } else { [void]$sel.Add($cur) }
                        & $applyGroup $cur
                        & $applyExclusive $cur
                    } elseif ($act -like "move *") { $cur = [int]$act.Substring(5) }
                }
            }
            "Char"      {
                switch -Regex ($key.Char) {
                    '^[kK]$' { $cur = [int](& $step $cur (-1)) }
                    '^[jJ]$' { $cur = [int](& $step $cur 1) }
                    # The highlighted row's guide, in the alternate screen:
                    # this table comes back as it was, cursor and ticks kept.
                    '^\?$'   { if ($null -ne $Help) { [void](& $Help $cur) } }
                }
            }
        }
        if ($confirmed) { break }
        if ($treeOn) {
            $Table.Hidden = @(Get-ExakitTreeHidden -Specs $groupSpecs -Selection $sel)
            # The cursor's row closed under it: back up to the nearest row shown.
            if (@($Table.Hidden) -contains $cur) { $cur = [int](& $step $cur (-1)) }
        }
    }
    } finally { Disable-ExakitMenuMouse }
    # Redraw once without the pointer or the hint: the selection is made, and the
    # same table is about to become the progress display. $drawn counts the hint
    # line too, so this erases it.
    Set-ExakitTableTicks -Rows @($sel) -Table $Table
    $Table.Lines = $drawn
    Update-ExakitTable -Table $Table -Cursor 0
    $Table.Remove("Radio"); $Table.Remove("Hidden")
    return @($sel | Sort-Object)
}

# Read-ExakitPickMenu -Rows <string[]> [-Title] [-Head] [-Start] [-Enter] - one
# choice by the arrows and Enter, for a menu whose answer is an action, not a
# set of ticks (Invoke-ExakitTableMenu). Each row drawn as given (plain text; a
# tick or cross glyph in it is coloured) and cut to the console, so every row is
# one line and the redraw is exact. With a title the rows sit in a box under
# it, the head a dim first line nobody can pick; without one they are a list
# under the question the caller printed. Taller than the console, the rows
# scroll in a window that follows the cursor. Returns the row chosen (1-based),
# 0 for q, Esc or the end of the input, -1 with nothing drawn when there is no
# fancy console to ask on (the caller prints its plain answer instead).
# Twin of ui_pick_menu in ui.sh.
function Read-ExakitPickMenu {
    param([string[]]$Rows = @(), [string]$Title = "", [string]$Head = "", [int]$Start = 1, [string]$Enter = "Enter to choose")
    $n = @($Rows).Count
    if ($n -eq 0 -or -not $script:UiFancy -or -not (Test-ExakitMenuConsole)) { return -1 }
    $cols = 80; try { $cols = [Console]::WindowWidth } catch { }
    if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
    if ($cols -lt 20) { $cols = 80 }
    $tall = 24; try { $tall = [Console]::WindowHeight } catch { }
    if ($tall -lt 10) { $tall = 24 }
    $chrome = 7; if ($Title) { $chrome = 9 }
    $fit = {
        param([string]$Text, [int]$Chrome)
        if (($Text.Length + $Chrome) -gt $cols) {
            $keep = $cols - $Chrome - 1; if ($keep -lt 1) { $keep = 1 }
            return ($Text.Substring(0, $keep) + $script:UiEllipsis)
        }
        return $Text
    }
    $list = @(); foreach ($r in $Rows) { $list += (& $fit ("" + $r) $chrome) }
    if ($Head) { $Head = & $fit $Head $chrome }
    $w = $Head.Length; foreach ($r in $list) { if ($r.Length -gt $w) { $w = $r.Length } }
    $top = ""; $bot = ""; $tw = 0
    if ($Title) {
        $t = " $Title "
        $tw = $w + 4
        if (($t.Length + 1) -gt $tw) { $tw = $t.Length + 1 }
        if ($tw -gt ($cols - 5)) { $tw = $cols - 5 }
        $w = $tw - 4
        $fill = $tw - $t.Length - 1; if ($fill -lt 0) { $fill = 0 }
        $top = "  " + $script:UiAccent + $script:UiTL + $script:UiHr + $script:UiReset + $script:UiBold + $t + $script:UiReset + $script:UiAccent + ($script:UiHr * $fill) + $script:UiTR + $script:UiReset
        $bot = "  " + $script:UiAccent + $script:UiBL + ($script:UiHr * $tw) + $script:UiBR + $script:UiReset
    }
    $vb = $script:UiAccent + $script:UiVB + $script:UiReset
    $view = $tall - 8; if ($view -lt 5) { $view = 5 }; if ($view -gt $n) { $view = $n }
    $cur = $Start; if ($cur -lt 1 -or $cur -gt $n) { $cur = 1 }
    $off = 0; $drawn = 0; $pick = 0
    $e = $script:UiEsc
    # Only keys pressed once the menu is up answer it (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    while ($true) {
        if ($cur -le $off) { $off = $cur - 1 }
        if ($cur -gt ($off + $view)) { $off = $cur - $view }
        $lines = New-Object System.Collections.Generic.List[string]
        if ($Title) {
            [void]$lines.Add($top)
            if ($Head) { [void]$lines.Add("  $vb   " + $script:UiDim + $Head.PadRight($w) + $script:UiReset + " $vb") }
        }
        for ($i = $off; $i -lt ($off + $view); $i++) {
            $r = $list[$i]
            $pad = " " * [Math]::Max(0, $w - $r.Length)
            $r = $r.Replace($script:UiTick, $script:UiOk + $script:UiTick + $script:UiReset).Replace($script:UiCross, $script:UiErr + $script:UiCross + $script:UiReset)
            if (($i + 1) -eq $cur) { $r = $script:UiAccent + [string][char]0x276F + $script:UiReset + " " + $script:UiBold + $r + $script:UiReset }
            else { $r = "  " + $r }
            if ($Title) { [void]$lines.Add("  $vb $r$pad $vb") } else { [void]$lines.Add("    $r") }
        }
        if ($Title) { [void]$lines.Add($bot) }
        $more = ""
        if ($view -lt $n) { $more = " " + $script:UiMidDot + (" {0}-{1} of {2}" -f ($off + 1), ($off + $view), $n) }
        $hint = & $fit ([string][char]0x2191 + "/" + [string][char]0x2193 + " to move " + $script:UiMidDot + " $Enter " + $script:UiMidDot + " q to quit$more") 6
        [void]$lines.Add("      " + $script:UiDim + $hint + $script:UiReset)
        $frame = ($lines.ToArray() -join "`r`n") + "`r`n"
        if ($drawn -gt 0) { [Console]::Write("`r$($e)[${drawn}A$($e)[0J" + $frame) } else { [Console]::Write("`r" + $frame) }
        $drawn = $lines.Count
        $key = Read-ExakitMenuKey
        if ($key.Name -eq 'Enter') { $pick = $cur; break }
        if ($key.Name -eq 'Escape') { $pick = 0; break }
        if ($key.Name -eq 'Up') { $cur-- }
        elseif ($key.Name -eq 'Down') { $cur++ }
        elseif ($key.Name -eq 'Char') {
            if ($key.Char -match '^[qQ]$') { $pick = 0; break }
            if ($key.Char -match '^[kK]$') { $cur-- }
            if ($key.Char -match '^[jJ]$') { $cur++ }
        }
        if ($cur -lt 1) { $cur = $n }
        if ($cur -gt $n) { $cur = 1 }
    }
    # The hint goes: the choice is made. The rows stay, as a record of it.
    [Console]::Write("`r$($e)[1A$($e)[0J")
    return $pick
}

# --- full-window reader -----------------------------------------------------
# Start-ExakitDetached <target> - hand a file or a web address to Windows'
# own handler WITHOUT this console. Invoke-Item / Start-Process on the target
# left the handler attached to the kit's console, so an Electron editor (VS
# Code as the .md handler) or a browser wrote its stderr into the guide view:
# "(node:23568) [DEP0169] DeprecationWarning ..." and "Unknown channel ..."
# over the text until the next redraw (found live on Windows 11). cmd.exe's
# `start` in a hidden window of its own detaches the handler from this one.
function Start-ExakitDetached {
    param([string]$Target)
    $quoted = '"' + ($Target -replace '"', '') + '"'
    Start-Process -FilePath "cmd.exe" -ArgumentList ('/d /c start "" ' + $quoted) -WindowStyle Hidden -ErrorAction Stop | Out-Null
}

# Open-ExakitPath <path> - a local file opened in this computer's own viewer:
# Invoke-Item on Windows, open on macOS, xdg-open on Linux. $false when the file
# is not there, there is no opener, or it failed; the caller then says the
# path. Never an error. Twin of ui_open_path in ui.sh.
function Open-ExakitPath {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $onWindows = ($PSVersionTable.PSVersion.Major -le 5) -or $IsWindows
        if ($onWindows) { Start-ExakitDetached -Target $Path; return $true }
        if ($IsMacOS) {
            if (-not (Get-Command open -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
            & open $Path 2>$null | Out-Null
            return ($LASTEXITCODE -eq 0)
        }
        if (-not (Get-Command xdg-open -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
        Start-Process -FilePath "xdg-open" -ArgumentList @($Path) -ErrorAction Stop | Out-Null
        return $true
    } catch { return $false }
}

# Open-ExakitUrl <url> - a web page in this computer's browser: Start-Process on
# Windows, open on macOS, xdg-open on Linux. $false when there is no opener or
# it failed; the caller then says the address. Never an error. Twin of
# ui_open_url in ui.sh.
function Open-ExakitUrl {
    param([string]$Url)
    if (-not $Url -or -not $Url.StartsWith("https://")) { return $false }
    try {
        $onWindows = ($PSVersionTable.PSVersion.Major -le 5) -or $IsWindows
        if ($onWindows) { Start-ExakitDetached -Target $Url; return $true }
        if ($IsMacOS) {
            if (-not (Get-Command open -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
            & open $Url 2>$null | Out-Null
            return ($LASTEXITCODE -eq 0)
        }
        if (-not (Get-Command xdg-open -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
        Start-Process -FilePath "xdg-open" -ArgumentList @($Url) -ErrorAction Stop | Out-Null
        return $true
    } catch { return $false }
}

# Enter-ExakitAltScreen - a command that draws one screen at a time (exakit
# source at a console) takes the console's alternate screen, as less does: what
# it draws there goes when it leaves (Exit-ExakitAltScreen), and the screen the
# person had comes back as it was. A console without virtual terminal sequences
# (old conhost), or EXAKIT_NO_ALTSCREEN=1, only clears the window. $false, with
# nothing done, when it is held already: only the caller that took it leaves
# it. While it is held EXAKIT_ALT_SCREEN_HELD=1 is in the environment, so what
# runs inside (a child exakit) knows: the reader (Show-ExakitPager) then clears
# the window instead of switching screens, because a second switch would end
# the first. The caller leaves it in a finally block, so Ctrl-C, a failure or
# any exit gives the screen back. Twin of ui_alt_screen_enter in ui.sh.
function Enter-ExakitAltScreen {
    if ($env:EXAKIT_ALT_SCREEN_HELD -eq "1") { return $false }
    $script:UiAltReal = [bool]$script:UiVt -and $env:EXAKIT_NO_ALTSCREEN -ne "1"
    $env:EXAKIT_ALT_SCREEN_HELD = "1"
    $script:UiAltOwner = $true
    $e = $script:UiEsc
    if ($script:UiAltReal) { [Console]::Write("$e[?1049h") }
    Clear-ExakitScreen
    return $true
}

# Exit-ExakitAltScreen - the alternate screen Enter-ExakitAltScreen took is
# left and the person's screen is back, the cursor shown. Nothing when this
# shell does not hold it, so it is safe to call on every way out. Twin of
# ui_alt_screen_leave in ui.sh.
function Exit-ExakitAltScreen {
    if (-not $script:UiAltOwner) { return }
    $script:UiAltOwner = $false
    Remove-Item Env:\EXAKIT_ALT_SCREEN_HELD -ErrorAction SilentlyContinue
    $e = $script:UiEsc
    if ($script:UiAltReal) { [Console]::Write("$e[?1049l") }
    [Console]::Write("$e[?25h")
}

# Clear-ExakitScreen - the next screen starts on a clean one: cursor home and
# clear (never a saved cursor position, which some terminals ignore), or the
# console's own Clear without virtual terminal sequences.
function Clear-ExakitScreen {
    $e = $script:UiEsc
    if ($script:UiVt) { [Console]::Write("$e[H$e[2J") }
    else { try { [Console]::Clear() } catch { [Console]::Write("$e[2J$e[H") } }
}

# Show-ExakitPager -Lines -Footer [-Keys] [-OpenPath] [-OpenUrl] - a full-window reader, for
# a guide: the lines (one console row each, colour included - the caller cuts
# them to the width) in the console's alternate screen, so the screen under it
# comes back exactly as it was. Longer than the window, Up/Down (j/k),
# PgUp/PgDn (b), Space, Home and End scroll it; the footer, always on the last
# row, says the keys and where in the text the window is. Enter, q and Esc
# return; so does each letter in -Keys. With -OpenPath, o opens that file in
# place (Open-ExakitPath) and the line above the footer says it was opened - or
# where it is. With -OpenUrl, g opens that web page (Open-ExakitUrl) the same
# way; without one, g goes to the top. Returns the key that closed it: enter, q, esc, or the letter;
# "" with nothing drawn without a fancy console. A console without virtual
# terminal sequences (old conhost), or EXAKIT_NO_ALTSCREEN=1, clears the window
# instead, and clears it again on the way out for the caller to redraw. Ctrl-C
# leaves it through the finally block. Twin of ui_pager in ui.sh.
function Show-ExakitPager {
    param([string[]]$Lines = @(), [string]$Footer = "", [string]$Keys = "", [string]$OpenPath = "", [string]$OpenUrl = "")
    if (-not $script:UiFancy -or -not (Test-ExakitMenuConsole)) { return "" }
    $e = $script:UiEsc
    $rows = @($Lines)
    $n = $rows.Count
    # Inside a command that holds the alternate screen (Enter-ExakitAltScreen):
    # cleared, not switched, so leaving the reader does not end that screen.
    # Cleared with Clear-ExakitScreen, as ui_pager clears: the VT clear on a
    # console that has it, the console's own Clear only without (WIN-04).
    $alt = [bool]$script:UiVt -and $env:EXAKIT_NO_ALTSCREEN -ne "1" -and $env:EXAKIT_ALT_SCREEN_HELD -ne "1"
    $result = "eof"
    $top = 0; $note = ""
    $updown = "Up/Down"
    if ($script:UiFancy) { $updown = ([string][char]0x2191) + "/" + ([string][char]0x2193) }
    # Only keys pressed once the page is up move it (Clear-ExakitKeyBuffer).
    Clear-ExakitKeyBuffer
    try {
        if ($alt) { [Console]::Write("$e[?1049h$e[2J$e[H$e[?25l") }
        else { Clear-ExakitScreen; [Console]::Write("$e[?25l") }
        while ($true) {
            $cols = 80; try { $cols = [Console]::WindowWidth } catch { }
            if ("$env:COLUMNS" -match '^[0-9]+$' -and [int]$env:COLUMNS -ge 20) { $cols = [int]$env:COLUMNS }
            if ($cols -lt 20) { $cols = 80 }
            $tall = 24; try { $tall = [Console]::WindowHeight } catch { }
            if ($tall -lt 4) { $tall = 24 }
            # Every row the footer needs is kept: the note above it (a path is
            # said whole, over as many rows as it takes), the keys, and - when
            # the text is longer than the window - where the window is, on the
            # keys' row when it fits there, else on a row of its own.
            $w = [Math]::Max(10, $cols - 3)
            $noteRows = 0
            if ($note) { $noteRows = [int][Math]::Ceiling($note.Length / $w) }
            $view = $tall - 1 - $noteRows
            $hint = $Footer; $hint2 = ""; $own = $false
            if ($n -gt $view) {
                $where = "{0} PgUp/PgDn scroll {1} {2}-{2} of {2}" -f $updown, $script:UiMidDot, $n
                if (($Footer.Length + 3 + $where.Length) -gt $w) { $view--; $own = $true }
            }
            if ($view -lt 1) { $view = 1 }
            $last = [Math]::Max(0, $n - $view)
            if ($top -gt $last) { $top = $last }
            if ($top -lt 0) { $top = 0 }
            if ($n -gt $view) {
                $end = [Math]::Min($n, $top + $view)
                $where = "{0} PgUp/PgDn scroll {1} {2}-{3} of {4}" -f $updown, $script:UiMidDot, ($top + 1), $end, $n
                if ($own) { $hint2 = $where } else { $hint = $hint + " " + $script:UiMidDot + " " + $where }
            }
            $fit = {
                param([string]$Text)
                if (($Text.Length + 3) -gt $cols) {
                    $keep = [Math]::Max(1, $cols - 4)
                    return ($Text.Substring(0, $keep) + $script:UiEllipsis)
                }
                return $Text
            }
            $sb = New-Object System.Text.StringBuilder
            [void]$sb.Append("$e[H")
            for ($i = 0; $i -lt $view; $i++) {
                $row = ""
                if (($top + $i) -lt $n) { $row = "" + $rows[$top + $i] }
                [void]$sb.Append($row + $script:UiReset + "$e[K`r`n")
            }
            for ($i = 0; $i -lt $noteRows; $i++) {
                $at = $i * $w
                [void]$sb.Append("  " + $note.Substring($at, [Math]::Min($w, $note.Length - $at)) + "$e[K`r`n")
            }
            [void]$sb.Append("  " + $script:UiDim + (& $fit $hint) + $script:UiReset + "$e[K")
            if ($hint2) { [void]$sb.Append("`r`n  " + $script:UiDim + (& $fit $hint2) + $script:UiReset + "$e[K") }
            [Console]::Write($sb.ToString())
            $key = Read-ExakitMenuKey
            $was = $note; $note = ""
            $stop = $false
            switch ($key.Name) {
                "Enter"    { $result = "enter"; $stop = $true }
                "Escape"   { $result = "esc"; $stop = $true }
                "Space"    { $top += $view }
                "Down"     { $top++ }
                "Up"       { $top-- }
                "PageDown" { $top += $view }
                "PageUp"   { $top -= $view }
                "Home"     { $top = 0 }
                "End"      { $top = $last }
                "Char" {
                    $c = "" + $key.Char
                    if ($c -ceq "G") { $top = $last }
                    elseif ($c -ceq "g") {
                        if ($OpenUrl) {
                            if (Open-ExakitUrl -Url $OpenUrl) { $note = "Opened " + $OpenUrl }
                            else { $note = "On GitHub: " + $OpenUrl }
                        } else { $top = 0 }
                    }
                    else {
                        $lc = $c.ToLowerInvariant()
                        if ($lc -eq "q") { $result = "q"; $stop = $true }
                        elseif ($lc -eq "j") { $top++ }
                        elseif ($lc -eq "k") { $top-- }
                        elseif ($lc -eq "b") { $top -= $view }
                        elseif ($lc -eq "o") {
                            if ($OpenPath) {
                                # Said as the guides say a path: ~ for the home folder.
                                $shown = $OpenPath
                                if ($HOME -and $shown.StartsWith($HOME + [IO.Path]::DirectorySeparatorChar)) { $shown = "~" + $shown.Substring($HOME.Length) }
                                if (Open-ExakitPath -Path $OpenPath) { $note = "Opened " + $shown }
                                else { $note = "The full guide: " + $shown }
                            } else { $note = $was }
                        }
                        elseif ($lc -match '^[a-z]$' -and $Keys.Contains($lc)) { $result = $lc; $stop = $true }
                        else { $note = $was }
                    }
                }
                default { $note = $was }
            }
            if ($stop) { break }
        }
    } finally {
        if ($alt) { [Console]::Write("$e[?1049l") }
        else { Clear-ExakitScreen }
        [Console]::Write("$e[?25h")
    }
    return $result
}

# Render the install banner + plan (used by install.ps1 after download).
function Write-ExakitInstallPlan {
    param([string]$Platform, [string]$Database, [string]$KitDir, [string]$StateDir)
    # Banner only: the old "Installation plan" panel repeated internals users
    # don't act on. Whether this machine can run the kit is answered by the
    # compatibility checks that follow, which fail or warn explicitly.
    Write-ExakitBanner "Personal Local Starter Kit"
    Write-Host ""
}

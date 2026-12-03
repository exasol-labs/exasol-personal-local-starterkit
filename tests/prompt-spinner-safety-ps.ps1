#!/usr/bin/env pwsh
# prompt-spinner-safety-ps.ps1 - the Windows twin of prompt-spinner-safety.sh:
# a question is never asked under a live spinner or step bar. The bar repaints
# its line every 0.2 s, so a question printed under it is gone a moment later
# and the install looks hung (MX-05). Read-ExakitPrompt and Confirm-ExakitPrompt
# stop the animation first.
#
# Runs under Windows PowerShell 5.1 and pwsh. Read-Host is stubbed: it records
# whether an animation was still live at the moment the question waited.
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$work = Join-Path ([System.IO.Path]::GetTempPath()) "exakit-prompt-spin-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$env:EXAKIT_HOME = Join-Path $work "home"
. (Join-Path $repo "setup/lib/exakit-common.ps1")
$script:LogFile = $null
$script:PASS = 0
$script:FAIL = 0
function Check($label, $expected, $actual) {
    if ("$expected" -eq "$actual") { $script:PASS++; Write-Host "  ok   $label" }
    else { $script:FAIL++; Write-Host "  FAIL $($label): expected <$expected>, got <$actual>" }
}

function Test-ExakitInteractive { return $true }
$script:liveAtQuestion = $null
function Read-Host { $script:liveAtQuestion = ($null -ne $script:UiSpinFlag); return "y" }

try {
    $script:UiFancy = $true
    foreach ($case in @("Read-ExakitPrompt", "Confirm-ExakitPrompt")) {
        Write-Host "== $case inside a grouped step's bar"
        Start-ExakitStepBar 0 3 "Data Loader"
        Check "$($case): the bar is running (the test is not vacuous)" $true ($null -ne $script:UiSpinFlag)
        $script:liveAtQuestion = $null
        if ($case -eq "Read-ExakitPrompt") { [void](Read-ExakitPrompt "Database password for user sys" "") }
        else { [void](Confirm-ExakitPrompt "Use it?" $true) }
        Check "$($case): nothing animates while the question waits" $false $script:liveAtQuestion
        Stop-ExakitStepBar
        Stop-ExakitSpinnerAll

        Write-Host "== $case under a plain spinner"
        Start-ExakitSpinner "Installing"
        $script:liveAtQuestion = $null
        if ($case -eq "Read-ExakitPrompt") { [void](Read-ExakitPrompt "Profile name" "starter-kit") }
        else { [void](Confirm-ExakitPrompt "Use it?" $true) }
        Check "$($case): nothing animates while the question waits" $false $script:liveAtQuestion
        Stop-ExakitSpinnerAll
    }

    # The bar's two lines: count and name lead, the bar and the time sit at a
    # fixed column, the detail goes under the name, cut to the width. Twin of
    # the layout checks in tests/core-setup.sh (plain markers for the palette).
    Write-Host "== the bar's layout (twin of _ui_bar_layout)"
    $saved = @{ A = $script:UiAccent; D = $script:UiDim; R = $script:UiReset; F = $script:UiBarFull; E = $script:UiBarEmpty; L = $script:UiEllipsis }
    $script:UiAccent = ""; $script:UiDim = ""; $script:UiReset = ""; $script:UiBarFull = "#"; $script:UiBarEmpty = "."; $script:UiEllipsis = [string][char]0x2026
    $l100 = Get-ExakitStepBarLayout "    " 1 3 "SQL Preprocessor" 100
    Check "100 columns: count and name lead, the bar ends one short of the time column" "    2/3  SQL Preprocessor                   #######............. " $l100.Line1
    Check "...the time column is 65" 65 $l100.TCol
    Check "...the detail goes under the name and may use the rest of the width" "9|90" ("{0}|{1}" -f $l100.DInd.Length, $l100.DMax)
    $short = Get-ExakitStepBarLayout "    " 0 3 "Data Loader" 100
    $long = Get-ExakitStepBarLayout "    " 0 3 "A much longer item name that goes on and on" 100
    Check "...a short and a long name put the bar at the same column (44)" "44|44" ("{0}|{1}" -f $short.Line1.IndexOf("."), $long.Line1.IndexOf("."))
    Check "...a long name is cut with an ellipsis" ("    1/3  A much longer item name that goe" + [char]0x2026 + "  ") $long.Line1.Substring(0, 44)
    $l200 = Get-ExakitStepBarLayout "    " 1 3 "SQL Preprocessor" 200
    Check "200 columns: the same first line" $l100.Line1 $l200.Line1
    $l60 = Get-ExakitStepBarLayout "    " 1 3 "SQL Preprocessor" 60
    Check "60 columns: the time column moves in to fit" "52|31|50" ("{0}|{1}|{2}" -f $l60.TCol, $l60.Line1.IndexOf("#"), $l60.DMax)
    $l40 = Get-ExakitStepBarLayout "    " 1 3 "SQL Preprocessor" 40
    Check "40 columns: the bar gives up cells so the name keeps eight" ("    2/3  SQL Pre" + [char]0x2026 + "  ####........ ") $l40.Line1
    foreach ($c in @(40, 60, 80, 100, 200)) {
        $l = Get-ExakitStepBarLayout "    " 0 3 "A much longer item name that goes on and on" $c
        Check "$c columns: the first line never reaches the last column" $true (($l.Line1.Length + 6) -le ($c - 1))
    }
    $script:UiBarActive = $true; $script:UiBarTitle = "SQL Preprocessor"; $script:UiBarDMax = 20
    $script:UiSpinFlag = [hashtable]::Synchronized(@{ Sub = "" })
    Set-ExakitStepBarSub "Downloading and verifying the checksum"
    Check "the detail is cut with an ellipsis to the second line's width" ("downloading and ver" + [char]0x2026) $script:UiSpinFlag.Sub
    $script:UiSpinFlag = $null; $script:UiBarActive = $false; $script:UiBarTitle = ""
    $script:UiBarTCol = 65
    Check "the tick pads its title so its time is in the bar's time column" 58 (Get-ExakitStepBarTickWidth)
    $script:UiBarTCol = 0
    Check "...and keeps its own padding when no bar was drawn" 0 (Get-ExakitStepBarTickWidth)
    $uiText = Get-Content -Raw (Join-Path $repo "setup/lib/ui.ps1")
    Check "the bar's stop clears both of its lines" $true ($uiText.Contains('if ($script:UiSpinFlag.Rows -eq 2) { $clr = "[J" }'))
    Check "...a frame draws both lines and ends back on the first" $true ($uiText.Contains('${e}[K`n`r$($flag.DInd)${e}[2m$($flag.Sub)${e}[0m${e}[K${e}[1A`r'))
    $script:UiAccent = $saved.A; $script:UiDim = $saved.D; $script:UiReset = $saved.R; $script:UiBarFull = $saved.F; $script:UiBarEmpty = $saved.E; $script:UiEllipsis = $saved.L
} finally {
    try { Stop-ExakitSpinnerAll } catch { }
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "prompt-spinner-safety-ps: $($script:PASS) passed, $($script:FAIL) failed"
if ($script:FAIL -gt 0) { exit 1 }

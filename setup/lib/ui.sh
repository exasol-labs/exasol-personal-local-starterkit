# ui.sh — shared visual layer for the installer (bash side).
#
# This is the single source of truth for how the installer LOOKS: colors,
# glyphs, the spinner, the progress bar, the boxed plan, and the boxed
# success panel. setup/lib/ui.ps1 is its function-for-function PowerShell
# twin — every glyph, colour, and animation here has a documented mirror
# there so the install flow looks identical on macOS, Linux/WSL, and Windows.
#
# Design rules:
#   * Fancy output (colour + Unicode + animation) is used ONLY on an
#     interactive UTF-8 terminal. Piped / redirected / CI / non-UTF-8
#     output falls back to plain ASCII, one line per event — safe for logs.
#   * No sub-second timers, no bash-4-only features: this must run on the
#     stock macOS bash 3.2.
#
# Nothing here writes to the log file; callers still use info/ok/warn for
# that. This layer is purely presentation.

# --- capability detection ---------------------------------------------------
# UI_FANCY=1 only when stdout is an interactive UTF-8 terminal that wants
# colour. Everything downstream keys off this one flag.
UI_FANCY=0
ui_detect() {
    UI_FANCY=0
    [ -t 1 ] || return 0                      # not a terminal (piped/CI/log)
    [ -z "${NO_COLOR:-}" ] || return 0        # user opted out of colour
    [ "${TERM:-}" != "dumb" ] || return 0     # dumb terminal
    [ "${EXAKIT_NO_FANCY:-0}" != "1" ] || return 0   # explicit override
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        *[Uu][Tt][Ff]*) UI_FANCY=1 ;;         # UTF-8 locale → glyphs render
    esac
    return 0
}
ui_detect

# --- palette & glyphs -------------------------------------------------------
if [ "$UI_FANCY" = 1 ]; then
    UI_RESET=$'\033[0m';  UI_BOLD=$'\033[1m';  UI_DIM=$'\033[2m'
    UI_ACCENT=$'\033[38;5;35m'                 # Exasol green accent
    UI_GREEN=$'\033[38;5;77m'                  # brand green for the wordmark X
    UI_FG=$'\033[39m'                          # default fg (adapts to light/dark)
    UI_OK=$'\033[1;32m';  UI_WARN=$'\033[1;33m';  UI_ERR=$'\033[1;31m'
    UI_INFO=$'\033[1;34m';  UI_ASK=$'\033[1;36m'
    UI_TICK='✓';  UI_CROSS='✗';  UI_BULLET='•';  UI_ARROW='▸'
    UI_HR='─';  UI_TL='╭';  UI_TR='╮';  UI_BL='╰';  UI_BR='╯';  UI_VB='│'
    UI_TEE='├─';  UI_CORNER='└─'
    UI_BAR_FULL='█';  UI_BAR_EMPTY='░'
else
    UI_RESET='';  UI_BOLD='';  UI_DIM='';  UI_ACCENT=''
    UI_GREEN='';  UI_FG=''
    UI_OK='';  UI_WARN='';  UI_ERR='';  UI_INFO='';  UI_ASK=''
    UI_TICK='[ok]';  UI_CROSS='[x]';  UI_BULLET='-';  UI_ARROW='>'
    UI_HR='-';  UI_TL='+';  UI_TR='+';  UI_BL='+';  UI_BR='+';  UI_VB='|'
    UI_TEE='|-';  UI_CORNER='`-'
    UI_BAR_FULL='#';  UI_BAR_EMPTY='.'
fi

# Spinner frames (braille). Indexed array works on bash 3.2.
UI_SPIN_FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)

# EXASOL wordmark (ANSI Shadow style). Shown only in fancy mode; the plain
# fallback prints a plain-text title instead. Split into segments so the "X"
# carries the logo's two-tone look: the left strokes and the crossing peak are
# Exasol green (UI_GREEN); the rest of the wordmark and the X's right strokes
# stay the terminal's default colour (UI_FG) so it reads on light or dark.
# The segments are mirrored byte-for-byte in setup/lib/ui.ps1.
UI_WM_E=('███████╗' '██╔════╝' '█████╗  ' '██╔══╝  ' '███████╗' '╚══════╝')
UI_WM_XL=('██╗ ' '╚██╗' ' ╚███' ' ██╔' '██╔╝' '╚═╝ ')
UI_WM_XR=(' ██╗' '██╔╝' '╔╝ ' '██╗ ' ' ██╗' ' ╚═╝')
UI_WM_R=(
' █████╗ ███████╗ ██████╗ ██╗'
'██╔══██╗██╔════╝██╔═══██╗██║'
'███████║███████╗██║   ██║██║'
'██╔══██║╚════██║██║   ██║██║'
'██║  ██║███████║╚██████╔╝███████╗'
'╚═╝  ╚═╝╚══════╝ ╚═════╝ ╚══════╝'
)

# Inner width of boxes (plan / panel), in visible columns.
UI_BOX_W="${UI_BOX_W:-58}"

# --- primitive helpers ------------------------------------------------------

# ui_tilde <path> — shorten $HOME to ~ so panels don't balloon to the full
# home path width. Leaves non-home paths untouched.
ui_tilde() {
    case "$1" in
        "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;;
        "$HOME")   printf '~' ;;
        *)         printf '%s' "$1" ;;
    esac
}

# ui_repeat <char> <count> — echo <char> <count> times (no trailing newline).
ui_repeat() {
    _uir_out=''
    _uir_i=0
    while [ "$_uir_i" -lt "$2" ]; do _uir_out="$_uir_out$1"; _uir_i=$((_uir_i + 1)); done
    printf '%s' "$_uir_out"
}

# ui_link <url> [text] — a terminal hyperlink (OSC 8): clickable text that
# opens <url>. Falls back to plain text (or the URL) when stdout is not an
# interactive terminal (piped, CI, logs), so nothing leaks escape codes into
# a captured value. Most modern terminals (iTerm2, the macOS Terminal on
# recent macOS, GNOME Terminal, Windows Terminal, VS Code) render it; older
# ones that don't simply show the visible text.
ui_link() {
    _ul_url="$1"
    _ul_text="${2:-$1}"
    # Gate on UI_FANCY only, not a fresh `-t 1`: ui_link is meant to be called
    # inside $(...) when building panel lines, where its own stdout is a pipe.
    # UI_FANCY was set at load time from the real terminal, so it is the right
    # signal for "this session renders rich output".
    if [ "${UI_FANCY:-0}" = 1 ]; then
        printf '\033]8;;%s\033\\%s\033]8;;\033\\' "$_ul_url" "$_ul_text"
    else
        printf '%s' "$_ul_text"
    fi
}

# _ui_visible_len <string> — character length ignoring escape sequences, so a
# line carrying colour (CSI) or hyperlink (OSC 8) codes still lines up inside a
# panel box. Strips CSI `ESC [ … m` and OSC 8 `ESC ] 8 ; ; … (BEL|ESC\)`.
_ui_visible_len() {
    # One -e per terminator, never a BRE alternation. `\|` is a GNU sed
    # extension: BSD sed (macOS, the platform this kit targets first) does not
    # support it, so the OSC 8 branch silently matched nothing there and this
    # returned the RAW byte length. A two-link line measured 124 instead of 37,
    # which made it the widest line in ui_panel_end's first pass -- drawing the
    # box to 124 columns -- and left its own padding at ~0 in the second, so its
    # right border closed early. Every hyperlinked panel line was affected.
    _uvl_clean="$(printf '%s' "$1" | LC_ALL=C sed \
        -e 's/'"$(printf '\033')"'\[[0-9;]*m//g' \
        -e 's/'"$(printf '\033')"']8;;[^'"$(printf '\007\033')"']*'"$(printf '\007')"'//g' \
        -e 's/'"$(printf '\033')"']8;;[^'"$(printf '\007\033')"']*'"$(printf '\033')"'\\//g')"
    printf '%s' "${#_uvl_clean}"
}

# ui_banner <title> <subtitle> — the top-of-install wordmark block.
# Fancy mode draws the EXASOL block-letter wordmark above the title; the
# plain fallback prints the title as text (block glyphs can't render there).
ui_banner() {
    printf '\n'
    if [ "$UI_FANCY" = 1 ]; then
        _uib_i=0
        while [ "$_uib_i" -lt 6 ]; do
            printf '  %s%s%s%s%s%s%s\n' \
                "$UI_BOLD$UI_FG" "${UI_WM_E[$_uib_i]}" \
                "$UI_GREEN" "${UI_WM_XL[$_uib_i]}" \
                "$UI_FG" "${UI_WM_XR[$_uib_i]}${UI_WM_R[$_uib_i]}" \
                "$UI_RESET"
            _uib_i=$((_uib_i + 1))
        done
        printf '\n'
    fi
    printf '  %s%s%s\n' "$UI_BOLD" "${1:-Exasol Personal Local Starter Kit}" "$UI_RESET"
    [ -n "${2:-}" ] && printf '  %s%s%s\n' "$UI_DIM" "$2" "$UI_RESET"
    printf '\n'
}

# ui_box_top <title> / ui_box_line <text> / ui_box_bottom — a titled frame.
ui_box_top() {
    _uibt_title=" $1 "
    _uibt_fill=$((UI_BOX_W - ${#_uibt_title} - 1))
    [ "$_uibt_fill" -lt 0 ] && _uibt_fill=0
    printf '  %s%s%s%s%s%s%s\n' \
        "$UI_ACCENT" "$UI_TL$UI_HR" "$UI_RESET$UI_BOLD$_uibt_title$UI_RESET" \
        "$UI_ACCENT" "$(ui_repeat "$UI_HR" "$_uibt_fill")" "$UI_TR" "$UI_RESET"
}
ui_box_line() {
    # Inner width (between the verticals) is exactly UI_BOX_W: one leading
    # space, the text, right-padding, one trailing space. Note ${#text}
    # counts bytes, so keep box content ASCII (labels/paths) to stay aligned.
    _uibl_text="$1"
    _uibl_pad=$((UI_BOX_W - ${#_uibl_text} - 2))
    [ "$_uibl_pad" -lt 0 ] && _uibl_pad=0
    printf '  %s %s%s %s\n' \
        "$UI_ACCENT$UI_VB$UI_RESET" "$_uibl_text" \
        "$(ui_repeat ' ' "$_uibl_pad")" "$UI_ACCENT$UI_VB$UI_RESET"
}
ui_box_bottom() {
    printf '  %s%s%s%s\n' \
        "$UI_ACCENT" "$UI_BL" "$(ui_repeat "$UI_HR" "$UI_BOX_W")" "$UI_BR$UI_RESET"
}

# --- auto-width panel -------------------------------------------------------
# Like the box above, but sizes itself to the longest buffered line — use it
# for content with long values (paths, DSNs) that a fixed width would break.
#   ui_panel_begin "Title"; ui_panel_line "a"; ui_panel_line "b"; ui_panel_end
_UI_PANEL_TITLE=''
_UI_PANEL_BUF=''
ui_panel_begin() { _UI_PANEL_TITLE="${1:-}"; _UI_PANEL_BUF=''; }
ui_panel_line() {
    if [ -z "$_UI_PANEL_BUF" ]; then _UI_PANEL_BUF="$1"
    else _UI_PANEL_BUF="$_UI_PANEL_BUF
$1"; fi
}
ui_panel_end() {
    _uipe_w=$(( ${#_UI_PANEL_TITLE} + 1 ))
    _uipe_oifs=$IFS; IFS='
'
    for _uipe_l in $_UI_PANEL_BUF; do
        _uipe_ll=$(_ui_visible_len "$_uipe_l")
        [ "$_uipe_ll" -gt "$_uipe_w" ] && _uipe_w=$_uipe_ll
    done
    IFS=$_uipe_oifs
    _uipe_w=$(( _uipe_w + 2 ))                  # breathing room on the right
    # CAPPED TO THE TERMINAL. A panel takes the width of its widest line, and
    # the uninstall consent panel measured 116 columns — so the one box that
    # must be read whole wrapped mid-border and broke apart on every default
    # terminal. Lines longer than the cap are WRAPPED into the panel (indented
    # continuations), not truncated: this panel names what is about to be
    # deleted, and a consent screen that hides its own consequences is worse
    # than an ugly one. Only where a terminal is actually rendering — captured
    # and piped output has no columns to break, and wrapping there would split
    # long paths across lines under every grep that reads them.
    if [ -t 1 ]; then
        _uipe_cols="$(_ui_term_cols 2>/dev/null || echo 80)"
        case "$_uipe_cols" in ''|*[!0-9]*) _uipe_cols=80 ;; esac
        _uipe_max=$(( _uipe_cols - 4 ))         # two-space indent + borders
        [ "$_uipe_max" -lt 24 ] && _uipe_max=24
    else
        _uipe_max=$_uipe_w
    fi
    if [ "$_uipe_w" -gt "$_uipe_max" ]; then
        _uipe_w=$_uipe_max
        _uipe_inner=$(( _uipe_w - 2 ))
        _uipe_new=""
        _uipe_oifs=$IFS; IFS='
'
        for _uipe_l in $_UI_PANEL_BUF; do
            if [ "$(_ui_visible_len "$_uipe_l")" -le "$_uipe_inner" ]; then
                _uipe_new="${_uipe_new}${_uipe_l}
"
                continue
            fi
            IFS=$_uipe_oifs
            _ui_wrap "$_uipe_l" "$(( _uipe_inner - 2 ))"
            _uipe_i=0
            while [ "$_uipe_i" -lt "${_UI_WRAP_N:-0}" ]; do
                if [ "$_uipe_i" -eq 0 ]; then
                    _uipe_new="${_uipe_new}${_UI_WRAP[$_uipe_i]}
"
                else
                    _uipe_new="${_uipe_new}  ${_UI_WRAP[$_uipe_i]}
"
                fi
                _uipe_i=$(( _uipe_i + 1 ))
            done
            IFS='
'
        done
        IFS=$_uipe_oifs
        _UI_PANEL_BUF="${_uipe_new%
}"
    fi
    # top border with inset title
    _uipe_title=" $_UI_PANEL_TITLE "
    _uipe_fill=$(( _uipe_w - ${#_uipe_title} - 1 ))
    [ "$_uipe_fill" -lt 0 ] && _uipe_fill=0
    printf '  %s%s%s%s%s%s%s\n' \
        "$UI_ACCENT" "$UI_TL$UI_HR" "$UI_RESET$UI_BOLD$_uipe_title$UI_RESET" \
        "$UI_ACCENT" "$(ui_repeat "$UI_HR" "$_uipe_fill")" "$UI_TR" "$UI_RESET"
    # content lines, each padded to the inner width
    _uipe_oifs=$IFS; IFS='
'
    for _uipe_l in $_UI_PANEL_BUF; do
        _uipe_pad=$(( _uipe_w - $(_ui_visible_len "$_uipe_l") - 2 ))
        [ "$_uipe_pad" -lt 0 ] && _uipe_pad=0
        printf '  %s %s%s %s\n' \
            "$UI_ACCENT$UI_VB$UI_RESET" "$_uipe_l" \
            "$(ui_repeat ' ' "$_uipe_pad")" "$UI_ACCENT$UI_VB$UI_RESET"
    done
    IFS=$_uipe_oifs
    printf '  %s%s%s%s\n' \
        "$UI_ACCENT" "$UI_BL" "$(ui_repeat "$UI_HR" "$_uipe_w")" "$UI_BR$UI_RESET"
}

# ui_rule — a dim full-width divider, with a blank line either side.
#
# For the seam between two parts of a run: the install is finished and something
# else is being asked. Sized to the terminal so it reads as a break rather than
# as content. ⇄ twin: Write-ExakitRule in ui.ps1.
ui_rule() {
    _uir_w="$(_ui_term_cols 2>/dev/null || echo 80)"
    _uir_w=$(( _uir_w - 4 ))
    [ "$_uir_w" -gt 76 ] && _uir_w=76
    [ "$_uir_w" -ge 8 ] || _uir_w=8
    printf '\n  %s%s%s\n\n' "${UI_DIM:-}" "$(ui_repeat "${UI_HR:--}" "$_uir_w")" "${UI_RESET:-}"
}

# --- spinner / step animation ----------------------------------------------
# Model: ui_step_start prints (or animates) a "working" line; the step body
# runs with its chatter sent to the log; ui_step_ok / ui_step_fail replaces
# the line with a final status + elapsed time.

_UI_SPIN_PID=''
_UI_STEP_T0=''
_UI_STEP_LABEL=''
# ONE animation at a time. There is a single line being redrawn, so a second
# request to animate is a no-op rather than a second painter: two loops writing
# \r to the same row produce a flicker, and the first one's pid is lost the
# moment the second overwrites _UI_SPIN_PID.
#
# This is what lets a progress line survive the work underneath it. A dataset
# load paints its own bar and then calls exapump through run_logged, which asks
# for a spinner of its own; without the counter, run_logged's ui_spin_end would
# kill the bar after the first file. Counted rather than flagged, because the
# nesting can be more than one deep.
_UI_SPIN_NESTED=0
# WHICH SHELL started the animation. A subshell inherits _UI_SPIN_PID but not
# the right to end it: the installer runs each dataset load inside ( ), that
# subshell called ui_progress_end for a bar it had never started, and the kill
# landed on the PARENT's table animator -- mid-frame, leaving a half-drawn table
# on screen with the finished one printed under it. A subshell's nesting counter
# starts at zero, so counting alone cannot tell the two apart; ownership can.
# $$ alone is NOT a shell's identity: bash gives a subshell its parent's $$, so
# the subshell that set up the read-only MCP user passed this check, stopped the
# step's spinner at (3s), and left it frozen through the half minute the MCP
# server took to start. BASH_SUBSHELL (bash 3.0+, unlike BASHPID) is what tells
# them apart; it is read inline, since a $( ) to compute it is a subshell too.
_UI_SPIN_OWNER=''
# ONE ITEM OF A GROUPED STEP. A step that shows several items under one heading
# (the installer's "Setup Utilities": exapump, then the database features) draws
# each item's spinner one level in, at the item column, and names the item ahead
# of what it is doing right now: "exapump  downloading (3s)". The caller sets
# both for the length of the item and clears them after; empty, the spinner is
# drawn exactly as before. ⇄ twins: UiSpinIndent / UiSpinPrefix in ui.ps1.
_UI_SPIN_INDENT='  '
_UI_SPIN_PREFIX=''

# A GROUPED STEP DRAWN AS A BAR. "Setup Utilities" shows the item running now
# as TWO lines under the ticks of the items already done:
#
#     ✓ Data Loader                                                (14s)
#     2/3  SQL Preprocessor                   ███████░░░░░░░░░░░░░ (3s)
#          verifying checksum
#
# The count and the item's name lead; the bar and the time sit at a FIXED
# column (_ui_bar_geometry), so nothing on the first line moves while the item
# runs, and the ticks above put their times in that same column. The second line
# is whatever the item's own code says it is doing now, dim, under the name and
# cut to the terminal's width so it never wraps. It is drawn even while empty:
# the frame is always two lines, so every redraw is the same cursor dance and
# the stop clears exactly what was drawn.
#
# The item's code calls ui_spin_begin as it always has, often from a subshell
# (exakit_soft_step), so the words go through a FILE the animator reads every
# frame: a subshell cannot reach the animator's variables, and a second
# animator would paint over this one. While the bar runs, ui_spin_begin/_end
# only write and clear that file, and pause/resume do nothing (the item's own
# lines are held anyway). Display only. Twins: Start-ExakitStepBar /
# Stop-ExakitStepBar in ui.ps1.
_UI_BAR_FILE=''
_UI_BAR_TITLE=''
# The time column and the detail's width of the bar drawn last. They outlive
# the bar on purpose: exakit_item_end lines its tick up with them after the bar
# is gone. Empty: no bar was drawn (plain mode), and the tick keeps its own
# padding.
_UI_BAR_TCOL=''
_UI_BAR_DMAX=''
# Rows the running animation owns: 2 for the bar, so its stop clears both.
_UI_SPIN_ROWS=1
# _ui_bar_geometry <columns> — "<time-column> <bar-width>" for the bar's first
# line. The time sits at column 65 (from the left edge, 0-based) wherever there
# is room for it, so a wide terminal does not push it away from the name; a
# narrower one pulls it in, keeping seven columns for "(999s)" plus ONE COLUMN
# LEFT UNWRITTEN (the pending-wrap flag: see ui_progress_line). The bar keeps its
# twenty cells until the name would have fewer than eight columns, then gives
# them up down to eight. ⇄ twin: Get-ExakitStepBarGeometry in ui.ps1.
_ui_bar_geometry() {
    _ubg_t=$(( $1 - 8 ))
    [ "$_ubg_t" -le 65 ] || _ubg_t=65
    _ubg_bw=20
    # name column (4 + "1/3  ") + at least 8 for the name + a 2-column gap +
    # the bar + the space before the time.
    _ubg_room=$(( _ubg_t - 1 - _ubg_bw - 2 - 9 ))
    if [ "$_ubg_room" -lt 8 ]; then
        _ubg_bw=$(( _ubg_bw - (8 - _ubg_room) ))
        [ "$_ubg_bw" -ge 8 ] || _ubg_bw=8
    fi
    printf '%s %s\n' "$_ubg_t" "$_ubg_bw"
}
# _ui_bar_layout <indent> <done> <total> <title> <columns> — lay out the bar's
# two lines for one item. Sets _UI_BAR_LINE1 (indent, count, the name cut with
# … when it would reach the bar, the bar and a space: everything but the time,
# which is the time column wide), _UI_BAR_DIND (the second line's indent, under
# the name), _UI_BAR_DMAX (how much detail fits after it) and _UI_BAR_TCOL.
# Variables rather than output, so it runs in the shell that draws and can be
# checked without a terminal.
_ui_bar_layout() {
    _ubl_ind="$1"; _ubl_tot="$3"; _ubl_cols="$5"
    [ "$_ubl_tot" -gt 0 ] 2>/dev/null || _ubl_tot=1
    _ubl_done="$2"; [ "$_ubl_done" -gt "$_ubl_tot" ] 2>/dev/null && _ubl_done="$_ubl_tot"
    # The count names the item running now (1/3 while the first runs); the
    # bar's fill stays what is done.
    _ubl_cur=$(( _ubl_done + 1 )); [ "$_ubl_cur" -gt "$_ubl_tot" ] && _ubl_cur="$_ubl_tot"
    set -- $(_ui_bar_geometry "$_ubl_cols") "$4"
    _ubl_tcol="$1"; _ubl_bw="$2"
    _ubl_lead="${_ubl_ind}${_ubl_cur}/${_ubl_tot}  "
    _ubl_bcol=$(( _ubl_tcol - 1 - _ubl_bw ))
    _ubl_room=$(( _ubl_bcol - 2 - ${#_ubl_lead} ))
    [ "$_ubl_room" -ge 1 ] || _ubl_room=1
    _ubl_name="$(_ui_fit_row "$3" 0 "$_ubl_room")"
    _ubl_pad=$(( _ubl_bcol - ${#_ubl_lead} - ${#_ubl_name} ))
    [ "$_ubl_pad" -ge 2 ] || _ubl_pad=2
    _UI_BAR_LINE1="$(printf '%s%s%*s' "$_ubl_lead" "$_ubl_name" "$_ubl_pad" '')$(ui_bar $(( _ubl_done * 100 / _ubl_tot )) "$_ubl_bw") "
    _UI_BAR_DIND="$(printf '%*s' "${#_ubl_lead}" '')"
    _UI_BAR_DMAX=$(( _ubl_cols - 1 - ${#_ubl_lead} ))
    _UI_BAR_TCOL="$_ubl_tcol"
}
# _ui_bar_frame <line1> <detail-indent> <detail> <elapsed> — one frame, both
# lines, drawn from the first line's start and leaving the cursor back there:
# no frame ever ends a row lower than it began, so the next \r is home.
_ui_bar_frame() {
    printf '\r%s%s(%ss)%s\033[K\n\r%s%s%s%s\033[K\033[1A\r' \
        "$1" "$UI_DIM" "$4" "$UI_RESET" "$2" "$UI_DIM" "$3" "$UI_RESET"
}
# ui_bar_begin <done> <total> <title> — start the bar for one item. Plain mode,
# not a terminal, or one narrower than 30 columns: nothing (the item's tick
# line still prints when it ends).
ui_bar_begin() {
    _UI_BAR_FILE=''
    _UI_BAR_TITLE="$3"
    _UI_BAR_TCOL=''
    _UI_BAR_DMAX=''
    [ "${UI_FANCY:-0}" = 1 ] || return 0
    [ -t 1 ] || return 0
    _ubb_cols="$(_ui_term_cols 2>/dev/null || echo 80)"
    [ "$_ubb_cols" -ge 30 ] 2>/dev/null || return 0
    _UI_BAR_FILE="$(mktemp "${TMPDIR:-/tmp}/exakit-bar.XXXXXX" 2>/dev/null)" || { _UI_BAR_FILE=''; return 0; }
    # One animation at a time: whatever is drawing this line hands it over.
    if [ -n "${_UI_SPIN_PID:-}" ]; then
        _UI_SPIN_NESTED=0
        _ui_step_stop_spinner
    fi
    # Laid out once: the first line does not change while the item runs, and
    # the time column and the detail's width are set here, in this shell,
    # before any subshell of the item copies them.
    _ui_bar_layout "$_UI_SPIN_INDENT" "$1" "$2" "$3" "$_ubb_cols"
    _ubb_t0="$(date +%s 2>/dev/null || echo 0)"
    _ubb_parent=$$
    printf '\033[?25l'
    _UI_SPIN_ROWS=2
    (
        exec 2>/dev/null    # stopped by SIGTERM: see ui_spin_begin
        # A frame is two writes (the shell's stdout is line-buffered, and the
        # frame holds a newline). Killed between them, the cursor would be left
        # on the second line and the stop would clear only that one. Trapped,
        # the signal waits for the frame in hand to finish.
        trap 'exit 0' TERM
        while :; do
            kill -0 "$_ubb_parent" 2>/dev/null || exit 0
            _ubb_sub=''
            [ -f "$_UI_BAR_FILE" ] || exit 0
            read -r _ubb_sub < "$_UI_BAR_FILE" 2>/dev/null || true
            _ubb_el=$(( $(date +%s 2>/dev/null || echo 0) - _ubb_t0 ))
            _ui_bar_frame "$_UI_BAR_LINE1" "$_UI_BAR_DIND" "$_ubb_sub" "$_ubb_el"
            sleep 0.2
        done
    ) &
    _UI_SPIN_PID=$!
    _UI_SPIN_OWNER="$$.${BASH_SUBSHELL:-0}"
    disown 2>/dev/null || true
}
# ui_bar_end — stop the bar and clear both its lines (the caller prints the
# tick).
ui_bar_end() {
    _ube_file="${_UI_BAR_FILE:-}"
    _UI_BAR_FILE=''
    _UI_BAR_TITLE=''
    [ -n "$_ube_file" ] || return 0
    rm -f "$_ube_file"
    _UI_SPIN_NESTED=0
    _ui_step_stop_spinner
}
# ui_bar_tick_width — how wide an item's tick line pads its title so its time
# lands in the bar's time column: "    ✓ " is six columns and a space precedes
# the time. Nothing when no bar was drawn.
ui_bar_tick_width() {
    [ -n "${_UI_BAR_TCOL:-}" ] || return 0
    printf '%s\n' $(( _UI_BAR_TCOL - 7 ))
}
# _ui_bar_say <label> — what the item is doing now, for the bar to show. The
# item's own name is already on the bar, so a label that is just that name (the
# step label run_logged hands down) says nothing new. Cut to the second line's
# width here, once, rather than in every frame.
_ui_bar_say() {
    _ubs="$1"
    case "$_ubs" in
        "$_UI_BAR_TITLE"*) _ubs='' ;;
    esac
    [ -z "$_ubs" ] || _ubs="$(printf '%s' "${_ubs%"${_ubs#?}"}" | tr '[:upper:]' '[:lower:]')${_ubs#?}"
    [ -z "$_ubs" ] || [ -z "${_UI_BAR_DMAX:-}" ] || _ubs="$(_ui_fit_row "$_ubs" 0 "$_UI_BAR_DMAX")"
    printf '%s\n' "$_ubs" > "$_UI_BAR_FILE" 2>/dev/null || true
}

# ui_spin_begin <label> — start ONLY the animated spinner (prints no line of
# its own). No-op unless we are on an interactive fancy terminal *right now*:
# it re-checks `-t 1` at call time so a spinner can never leak into a
# $(command substitution) capture, even when UI_FANCY was 1 at load time.
ui_spin_begin() {
    command -v exakit_addon_activity >/dev/null 2>&1 && exakit_addon_activity "$1"
    # A step bar owns the line: say the words on it, keep the count.
    if [ -n "${_UI_BAR_FILE:-}" ]; then
        _ui_bar_say "$1"
        _UI_SPIN_NESTED=$(( _UI_SPIN_NESTED + 1 ))
        return 0
    fi
    # Something is already animating this line: take a reference, draw nothing.
    # _UI_LINE_BUSY is checked as well as the pid because the loads run in
    # subshells that had to drop the pid, and run_logged starts one of these for
    # every silent stretch of every dataset load -- a second animator writing its
    # own line, with no newline, into the row the table owns.
    if [ -n "${_UI_SPIN_PID:-}" ] || [ -n "${_UI_LINE_BUSY:-}" ]; then
        _UI_SPIN_NESTED=$(( _UI_SPIN_NESTED + 1 ))
        return 0
    fi
    [ "$UI_FANCY" = 1 ] || return 0
    [ -t 1 ] || return 0
    _UI_SPIN_OWNER="$$.${BASH_SUBSHELL:-0}"
    _UI_STEP_LABEL="$1"
    # An item's spinner says the item first. A label that already starts with
    # it (the item's own name, or a label ui_spin_resume hands back) is used as
    # it is, so a pause and resume never names the item twice.
    if [ -n "${_UI_SPIN_PREFIX:-}" ]; then
        case "$1" in
            "$_UI_SPIN_PREFIX"*) ;;
            '') _UI_STEP_LABEL="$_UI_SPIN_PREFIX" ;;
            *)  _UI_STEP_LABEL="$_UI_SPIN_PREFIX  $(printf '%s' "${1%"${1#?}"}" | tr '[:upper:]' '[:lower:]')${1#?}" ;;
        esac
    fi
    # $2 is an ORIGINAL start time, passed only by ui_spin_resume: a spinner that
    # was paused so a line could be printed under it has to carry on counting
    # from where it was, not restart at (0s) every time something prints.
    _UI_STEP_T0="${2:-${_UI_SPIN_LIVE_T0:-$(date +%s 2>/dev/null || echo 0)}}"
    # A live label (ui_spin_live_begin) is what every spinner of that job says,
    # whatever words its caller passed: the job's own words, then the phase.
    if [ -n "${_UI_SPIN_LIVE:-}" ] && [ -z "${_UI_SPIN_PREFIX:-}" ]; then
        _UI_STEP_LABEL="$_UI_SPIN_LIVE${_UI_SPIN_LIVE_SAY:+ · $_UI_SPIN_LIVE_SAY}"
    fi
    printf '\033[?25l'                          # hide cursor
    # The animator is disowned, so nothing reaps it if the run dies without
    # stopping it (Ctrl-C at a menu, an exit from a subshell that held the pid):
    # it then wrote frames over the shell prompt forever. It checks the shell
    # that started it each frame and goes when that shell is gone. $$ is that
    # shell's pid even inside ( ), which is the process that matters.
    _usb_parent=$$
    # The window's width, once (as _ui_bar_layout does): a frame wider than it
    # wraps, and every frame after it then stacks one more copy of the line.
    _usb_cols="$(_ui_term_cols 2>/dev/null || echo 80)"
    case "$_usb_cols" in ''|*[!0-9]*) _usb_cols=80 ;; esac
    (
        # Nothing this loop says on stderr is for the user. The stop is a
        # SIGTERM, and one that lands while `date` runs in the $( ) below
        # leaves the `|| echo 0` writing into a pipe whose reader just died:
        # bash then printed "echo: write error: Broken pipe" with a file and
        # line on the user's screen (exakit status, four spinners in a row).
        exec 2>/dev/null
        _i=0
        # A download under a live label: its size, total and speed join the
        # words every second frame (ui_spin_live_watch). The same line, the
        # same loop: nothing else draws it.
        _usb_watch=''
        [ -n "${_UI_SPIN_LIVE:-}" ] && [ -z "${_UI_SPIN_PREFIX:-}" ] && _usb_watch="${_UI_SPIN_LIVE_WATCH:-}"
        _ulp_base="$_UI_STEP_LABEL"; _ulp_n=0
        while :; do
            kill -0 "$_usb_parent" 2>/dev/null || exit 0
            _f="${UI_SPIN_FRAMES[$_i]}"
            _now="$(date +%s 2>/dev/null || echo 0)"
            _el=$((_now - _UI_STEP_T0))
            if [ -n "$_usb_watch" ]; then
                _ulp_n=$((_ulp_n + 1))
                [ $((_ulp_n % 2)) -eq 1 ] && _ui_live_progress "$_now"
            fi
            if [ -z "$_UI_STEP_LABEL" ]; then
                # No label: the spinner alone (the heading above says what is coming).
                printf '\r%s%s%s%s\033[K' "$_UI_SPIN_INDENT" "$UI_ACCENT" "$_f" "$UI_RESET"
            else
                # The words cut to the window with "…", as _ui_fit_row cuts a
                # row: the indent, the frame and two spaces, "(<n>s)", and the
                # last column kept free.
                _usb_lab="$_UI_STEP_LABEL"
                _usb_room=$(( _usb_cols - ${#_UI_SPIN_INDENT} - 4 - ${#_el} - 3 ))
                if [ "${#_usb_lab}" -gt "$_usb_room" ]; then
                    _usb_keep=$(( _usb_room - 1 )); [ "$_usb_keep" -gt 0 ] || _usb_keep=1
                    _usb_lab="${_usb_lab:0:$_usb_keep}…"
                fi
                printf '\r%s%s%s%s %s %s(%ss)%s\033[K' \
                    "$_UI_SPIN_INDENT" "$UI_ACCENT" "$_f" "$UI_RESET" "$_usb_lab" \
                    "$UI_DIM" "$_el" "$UI_RESET"
            fi
            _i=$(((_i + 1) % 10))
            sleep 0.08
        done
    ) &
    _UI_SPIN_PID=$!
    # Disowned for the same reason as the two animators below: a component that
    # runs in a subshell inherits this pid, and the kill that ends the spinner is
    # then announced by the shell over whatever is on screen.
    disown 2>/dev/null || true
}

# ui_spin_end — stop the spinner and clear its line, printing no status line
# (the caller's own info/ok lines carry the message).
ui_spin_end() {
    # Give back a reference taken while something else owned the line; only the
    # call that actually started the animation stops it.
    if [ -n "${_UI_BAR_FILE:-}" ] && [ "${_UI_SPIN_NESTED:-0}" -gt 0 ]; then
        _UI_SPIN_NESTED=$(( _UI_SPIN_NESTED - 1 ))
        _ui_bar_say ''
        return 0
    fi
    if [ "${_UI_SPIN_NESTED:-0}" -gt 0 ]; then
        _UI_SPIN_NESTED=$(( _UI_SPIN_NESTED - 1 ))
        return 0
    fi
    _ui_step_stop_spinner
}

# ui_spin_end_all — the line is wanted NOW (a table is about to be drawn by
# someone else, Python included): stop the animation whatever references are
# still out, and clear its line. A reference taken by a nested ui_spin_begin
# and never given back made ui_spin_end only count down, and the owner's last
# frame stayed frozen above the add-ons table. Twin of Stop-ExakitSpinnerAll.
ui_spin_end_all() {
    _UI_SPIN_NESTED=0
    [ -z "${_UI_BAR_FILE:-}" ] || { rm -f "$_UI_BAR_FILE"; _UI_BAR_FILE=''; }
    _ui_step_stop_spinner
}

# ui_line_release [<terminal>] — a question is about to be asked on this line:
# whatever animates it (a spinner, or a grouped step's bar) stops now, and the
# line is cleared on <terminal> (default: stdout).
#
# A QUESTION UNDER A LIVE ANIMATION IS INVISIBLE. The bar repaints its line
# every 0.2 s, so "? Database password for user sys (input hidden):" asked
# inside the Data Loader item was gone 0.2 s later, and the screen showed only
# "1/3  Data Loader (141s)" counting up: an install that looked hung (MX-05).
# The question is often asked from a $( ) subshell, which ui_spin_end may not
# stop (it is not the owner), so this ends the animator by its pid and removes
# the bar's file, which the bar's loop exits on. Nothing is restarted after the
# question: the item's own tick line follows when it ends.
# ⇄ twin: the Stop-ExakitSpinnerAll that Confirm-ExakitPrompt and
# Read-ExakitPrompt call in exakit-common.ps1.
ui_line_release() {
    [ -n "${_UI_SPIN_PID:-}" ] || [ -n "${_UI_BAR_FILE:-}" ] || return 0
    # A live table is not a line: it has its own way of stopping, and its
    # owner draws the questions it asks.
    [ -z "${_UI_TABLE_ACTIVE:-}" ] || return 0
    if [ "${_UI_SPIN_OWNER:-}" = "$$.${BASH_SUBSHELL:-0}" ] && [ -z "${1:-}" ]; then
        ui_spin_end_all
        return 0
    fi
    [ -z "${_UI_BAR_FILE:-}" ] || rm -f "$_UI_BAR_FILE" 2>/dev/null
    if [ -n "${_UI_SPIN_PID:-}" ]; then
        kill "$_UI_SPIN_PID" 2>/dev/null
        # Not this shell's child, so no `wait`: a frame it was writing as the
        # signal arrived must land before the line is cleared.
        _ulr_n=0
        while kill -0 "$_UI_SPIN_PID" 2>/dev/null && [ "$_ulr_n" -lt 20 ]; do
            sleep 0.05; _ulr_n=$((_ulr_n + 1))
        done
    fi
    # The bar is two lines: clear from its first to the end of the screen.
    _ulr_clr='\033[K'
    [ "${_UI_SPIN_ROWS:-1}" != 2 ] || _ulr_clr='\033[J'
    _UI_SPIN_PID=''; _UI_BAR_FILE=''; _UI_SPIN_NESTED=0; _UI_SPIN_ROWS=1
    if [ -n "${1:-}" ]; then
        printf "\\r${_ulr_clr}\\033[?25h" > "$1" 2>/dev/null || true
    elif [ -t 1 ]; then
        printf "\\r${_ulr_clr}\\033[?25h"
    fi
    return 0
}

# ui_spin_pause / ui_spin_resume — print a line without losing the spinner.
#
# A spinner OWNS its line and rewrites it every 80ms, so anything printed while
# it runs lands in the middle of that line rather than on a row of its own. The
# uninstall showed it plainly: three add-on outcomes appended themselves to
# "Removing the kit (4s)" instead of standing under it.
#
# Pausing stops the animation and clears the line; resuming restarts it with the
# same label AND the same start time, so the elapsed counter carries on. Only
# the shell that owns the animation may pause it, and only when nothing else
# holds a reference -- a nested caller is not this one's to stop.
_UI_SPIN_PAUSED=0
ui_spin_pause() {
    _UI_SPIN_PAUSED=0
    [ -z "${_UI_BAR_FILE:-}" ] || return 0
    [ -n "${_UI_SPIN_PID:-}" ] || return 0
    [ "${_UI_SPIN_OWNER:-}" = "$$.${BASH_SUBSHELL:-0}" ] || return 0
    [ "${_UI_SPIN_NESTED:-0}" -eq 0 ] || return 0
    _UI_SPIN_PAUSED=1
    _UI_SPIN_PAUSE_LABEL="$_UI_STEP_LABEL"
    _UI_SPIN_PAUSE_T0="$_UI_STEP_T0"
    _ui_step_stop_spinner
}
ui_spin_resume() {
    [ "${_UI_SPIN_PAUSED:-0}" = 1 ] || return 0
    _UI_SPIN_PAUSED=0
    ui_spin_begin "$_UI_SPIN_PAUSE_LABEL" "$_UI_SPIN_PAUSE_T0"
}

# ui_spin_relabel <label> — the same spinner line, now saying what it does next.
#
# A long job that narrates itself on ONE line (the uninstall) still has phases,
# and "Removing the kit (40s)" over all of them hides which one is slow. The
# animator is a subshell that copied its label when it started, so the label
# changes the way a pause does: stop, then start again with the new words and a
# fresh counter. No spinner of our own (not a TTY, or a nested caller): nothing.
# ⇄ twin: Set-ExakitSpinnerLabel in ui.ps1.
ui_spin_relabel() {
    if [ -n "${_UI_BAR_FILE:-}" ]; then _ui_bar_say "$1"; return 0; fi
    ui_spin_pause
    [ "${_UI_SPIN_PAUSED:-0}" = 1 ] || return 0
    _UI_SPIN_PAUSED=0
    ui_spin_begin "$1"
}

# ui_spin_live_begin <words> — ONE JOB, SEVERAL SPINNERS, ONE LINE.
#
# The launcher download is a download, a checksum and (from GitHub) an unpack,
# each run under a spinner of its own: fetch's, then the caller's, then
# run_logged's. With a live label every one of them says the job's words,
# then " · " and the phase (ui_spin_live_say), and counts from the job's start,
# so the line reads as one thing that is still going:
#
#   ⠴ Downloading Exasol launcher v2.5.0 · 96 / 227 MB · 11.2 MB/s (9s)
#   ⠴ Downloading Exasol launcher v2.5.0 · verifying checksum (19s)
#
# Each spinner still clears its line when it ends, so none of these words is
# ever left on screen: the step's own ✓ line is what stays. A phase takes effect
# at the next spinner, which is where the words change anyway. No terminal, or
# a grouped item (its prefix leads the line): nothing changes. ⇄ twins:
# Start-ExakitSpinnerLive / Set-ExakitSpinnerLiveSay / Set-ExakitSpinnerLiveWatch
# / Stop-ExakitSpinnerLive in ui.ps1.
_UI_SPIN_LIVE=''
_UI_SPIN_LIVE_SAY=''
_UI_SPIN_LIVE_T0=''
_UI_SPIN_LIVE_WATCH=''
_UI_SPIN_LIVE_HEAD=''
ui_spin_live_begin() {
    _UI_SPIN_LIVE="$1"; _UI_SPIN_LIVE_SAY=''; _UI_SPIN_LIVE_WATCH=''; _UI_SPIN_LIVE_HEAD=''
    _UI_SPIN_LIVE_T0="$(date +%s 2>/dev/null || echo 0)"
}
# ui_spin_live_say <phase> — the words after " · " ("verifying checksum");
# empty: the job's words alone.
ui_spin_live_say() { _UI_SPIN_LIVE_SAY="${1:-}"; }
# ui_spin_live_watch <file> [<headers>] — the file a download is writing, and
# the response headers curl writes beside it (curl -D): the spinner shows how
# much has arrived, of how much, and how fast. No arguments: watch nothing.
ui_spin_live_watch() { _UI_SPIN_LIVE_WATCH="${1:-}"; _UI_SPIN_LIVE_HEAD="${2:-}"; }
ui_spin_live_end() {
    _UI_SPIN_LIVE=''; _UI_SPIN_LIVE_SAY=''; _UI_SPIN_LIVE_T0=''; _UI_SPIN_LIVE_WATCH=''; _UI_SPIN_LIVE_HEAD=''
}
# ui_live_total <headers> — the size the server said, from curl's -D file: the
# last response's Content-Range total (a resumed download), else its
# Content-Length; empty when the last response is not a 2xx or says neither.
# Redirects are followed, so only the LAST block counts. Sets _UI_LIVE_TOTAL
# and prints nothing: the animator calls it, with builtins only, until it
# answers.
ui_live_total() {
    _UI_LIVE_TOTAL=''
    [ -n "${1:-}" ] && [ -f "$1" ] || return 0
    _ult_code=''; _ult_len=''; _ult_rng=''
    while IFS= read -r _ult_l || [ -n "$_ult_l" ]; do
        _ult_l="${_ult_l%$'\r'}"
        case "$_ult_l" in
            HTTP/*)
                _ult_code="${_ult_l#* }"; _ult_code="${_ult_code%% *}"; _ult_len=''; _ult_rng='' ;;
            [Cc]ontent-[Ll]ength:*|CONTENT-LENGTH:*)
                _ult_len="${_ult_l#*:}"; _ult_len="${_ult_len// /}" ;;
            [Cc]ontent-[Rr]ange:*|CONTENT-RANGE:*)
                _ult_rng="${_ult_l##*/}"; _ult_rng="${_ult_rng// /}" ;;
        esac
    done < "$1"
    case "$_ult_code" in 2??) ;; *) return 0 ;; esac
    case "$_ult_rng" in ''|*[!0-9]*) ;; *) _UI_LIVE_TOTAL="$_ult_rng"; return 0 ;; esac
    [ "$_ult_code" = 200 ] || return 0
    case "$_ult_len" in ''|*[!0-9]*|0) ;; *) _UI_LIVE_TOTAL="$_ult_len" ;; esac
    return 0
}
# ui_live_text <base> <bytes> <total-bytes> <speed-tenths> — the label while a
# download runs, in _UI_LIVE_TEXT: "<base> · 96 / 227 MB · 11.2 MB/s"; no total
# known: "<base> · 96 MB · 11.2 MB/s"; no speed yet: the size alone. Megabytes
# as macOS Finder counts them: decimal (1 MB = 1,000,000 bytes), whole and
# rounded; the speed in tenths. ⇄ twin: the same sums in ui.ps1's animator.
ui_live_text() {
    _UI_LIVE_TEXT="$1 · $(( ($2 + 500000) / 1000000 ))"
    [ -z "${3:-}" ] || _UI_LIVE_TEXT="$_UI_LIVE_TEXT / $(( ($3 + 500000) / 1000000 ))"
    _UI_LIVE_TEXT="$_UI_LIVE_TEXT MB"
    [ -z "${4:-}" ] || _UI_LIVE_TEXT="$_UI_LIVE_TEXT · $(( $4 / 10 )).$(( $4 % 10 )) MB/s"
    return 0
}
# _ui_live_progress <now> — one look at the download, inside the animator: the
# file's size, the total once the headers say it, and the speed over the last
# two whole seconds. Samples are taken at the first look after each second
# turns, so both ends of the window lag their second by about the same and the
# speed changes once a second, not every frame. The first, partial second is
# never a sample. Sets _UI_STEP_LABEL; nothing on disk changes.
_ui_live_progress() {
    [ -f "$_usb_watch" ] || return 0
    _ulp_b=$(( $(wc -c < "$_usb_watch" 2>/dev/null || echo 0) + 0 ))
    if [ -z "${_ulp_tot:-}" ]; then ui_live_total "${_UI_SPIN_LIVE_HEAD:-}"; _ulp_tot="$_UI_LIVE_TOTAL"; fi
    if [ -z "${_ulp_sec:-}" ]; then
        _ulp_sec="$1"
    elif [ "$1" != "$_ulp_sec" ]; then
        _ulp_sec="$1"
        _ulp_at="${_ulp_bt:-}"; _ulp_ab="${_ulp_bb:-}"
        _ulp_bt="${_ulp_ct:-}"; _ulp_bb="${_ulp_cb:-}"
        _ulp_ct="$1"; _ulp_cb="$_ulp_b"
        _ulp_ot="${_ulp_at:-$_ulp_bt}"; _ulp_ob="${_ulp_ab:-$_ulp_bb}"
        if [ -n "$_ulp_ot" ] && [ "$_ulp_ct" -gt "$_ulp_ot" ]; then
            _ulp_d=$(( _ulp_cb - _ulp_ob )); [ "$_ulp_d" -ge 0 ] || _ulp_d=0
            _ulp_dt=$(( _ulp_ct - _ulp_ot ))
            _ulp_speed=$(( (_ulp_d * 10 + 500000 * _ulp_dt) / (1000000 * _ulp_dt) ))
        fi
    fi
    ui_live_text "$_ulp_base" "$_ulp_b" "${_ulp_tot:-}" "${_ulp_speed:-}"
    _UI_STEP_LABEL="$_UI_LIVE_TEXT"
}

# ui_step_start <label> — begin a visible step: an animated spinner in fancy
# mode, or a plain "> label…" line otherwise. Pair with ui_step_ok/_fail.
ui_step_start() {
    if [ "$UI_FANCY" = 1 ] && [ -t 1 ]; then
        ui_spin_begin "$1"
    else
        _UI_STEP_LABEL="$1"
        _UI_STEP_T0="$(date +%s 2>/dev/null || echo 0)"
        printf '  %s %s…\n' "$UI_ARROW" "$1"
    fi
}

_ui_step_stop_spinner() {
    [ -n "$_UI_SPIN_PID" ] || return 0
    # Started by another shell: this one is a subshell that inherited the pid,
    # and ending someone else's animation is never what it meant to do.
    if [ -n "${_UI_SPIN_OWNER:-}" ] && [ "$_UI_SPIN_OWNER" != "$$.${BASH_SUBSHELL:-0}" ]; then
        return 0
    fi
    kill "$_UI_SPIN_PID" 2>/dev/null
    wait "$_UI_SPIN_PID" 2>/dev/null
    _UI_SPIN_PID=''
    _UI_SPIN_OWNER=''
    # Clear the spinner's line (the bar's two: from its first to the end of the
    # screen, which is all the bar's), restore the cursor.
    if [ "${_UI_SPIN_ROWS:-1}" = 2 ]; then
        printf '\r\033[J\033[?25h'
    else
        printf '\r\033[K\033[?25h'
    fi
    _UI_SPIN_ROWS=1
    if [ "${_UI_PROGRESS_HELD:-0}" = 1 ]; then
        _UI_PROGRESS_HELD=0
        _ui_input_release
    fi
}

_ui_step_elapsed() {
    _now="$(date +%s 2>/dev/null || echo 0)"
    _el=$((_now - _UI_STEP_T0))
    [ "$_el" -lt 1 ] && { printf '<1s'; return; }
    printf '%ss' "$_el"
}

# ui_step_ok <label> [detail]
ui_step_ok() {
    _ui_step_stop_spinner
    _uiso_detail=''
    [ -n "${2:-}" ] && _uiso_detail=" ${UI_DIM}${2}${UI_RESET}"
    if [ "$UI_FANCY" = 1 ]; then
        _ui_held_clr
        printf '  %s%s%s %s%s %s(%s)%s\n' \
            "$UI_OK" "$UI_TICK" "$UI_RESET" "$1" "$_uiso_detail" \
            "$UI_DIM" "$(_ui_step_elapsed)" "$UI_RESET"
    else
        printf '  %s %s%s\n' "$UI_TICK" "$1" "${2:+ ($2)}"
    fi
}

# ui_step_fail <label> [detail]
ui_step_fail() {
    _ui_step_stop_spinner
    if [ "$UI_FANCY" = 1 ]; then
        _ui_held_clr
        printf '  %s%s%s %s%s\n' \
            "$UI_ERR" "$UI_CROSS" "$UI_RESET" "$1" "${2:+ ${UI_DIM}$2${UI_RESET}}"
    else
        printf '  %s %s%s\n' "$UI_CROSS" "$1" "${2:+ ($2)}"
    fi
}

# Restore the cursor if we died mid-spin. NOT wired to a trap here on
# purpose: the installer owns `trap ... EXIT` (exakit_on_failure), which
# calls this itself, so a trap here would clobber the installer's cleanup.
ui_restore_cursor() { ui_mouse_off; [ "$UI_FANCY" = 1 ] && printf '\033[?25h'; _ui_input_release_all; return 0; }

# _ui_interrupted <INT|TERM> <prefix> — Ctrl-C (or TERM) while a menu or a live
# table owns the terminal: mouse reporting off, the cursor back, the saved
# stty state (echo) back - a terminal left reporting the wheel as
# "64;78;13M" and typing nothing it shows is what an untrapped Ctrl-C left -
# then the traps that stood before (<prefix>_INT, <prefix>_TERM, as trap -p
# printed them) are put back and the one for this signal runs, so its owner
# says what was cancelled; with none, exit 130. ⇄ twin: the finally blocks
# around Read-ExakitTableMenu and Invoke-ExakitVsTui (ui.ps1 has no signals).
_ui_interrupted() {
    ui_restore_cursor
    printf '\n'
    eval "_uii_int=\${${2}_INT:-}; _uii_term=\${${2}_TERM:-}"
    if [ -n "$_uii_int" ]; then eval "$_uii_int"; else trap - INT; fi
    if [ -n "$_uii_term" ]; then eval "$_uii_term"; else trap - TERM; fi
    _uii_prev="$_uii_int"; [ "$1" = TERM ] && _uii_prev="$_uii_term"
    if [ -n "$_uii_prev" ]; then
        # "trap -- '<command>' SIGINT": the command is the third word.
        eval "set -- $_uii_prev"
        eval "$3"
    fi
    exit 130
}

# --- mouse in the menus -------------------------------------------------------
# A click on a row of ui_checkbox_menu or ui_table_menu ticks or unticks it, the
# same as Space on it; only Enter moves on. xterm SGR reporting (modes 1000 and
# 1006), which Terminal.app, iTerm2, VS Code, GNOME Terminal and Windows
# Terminal all speak. Fancy terminals only, EXAKIT_NO_MOUSE=1 keeps it off, and
# it is always switched off again - by the menu, and by ui_restore_cursor on the
# installer's EXIT trap - so a terminal is never left reporting clicks.
#
# Echo stays off for the whole menu, not only inside each read: a click's
# release report, or the terminal's answer to _ui_cursor_ask, can arrive while
# a frame is being drawn, and the terminal would echo it there as
# "^[[<0;8;27m". The menu's own hold is released when the mouse goes off; a
# hold someone else took is left alone (a step's: the menu sets its own mode on
# top of that hold itself, _ui_input_menu_begin).
ui_mouse_on() {
    [ "${UI_FANCY:-0}" = 1 ] && [ "${EXAKIT_NO_MOUSE:-0}" != 1 ] || return 0
    if [ -z "${_UI_STTY_SAVED:-}" ] && [ "${_UI_MOUSE_HELD:-0}" != 1 ]; then
        _ui_input_hold "$_UI_MENU_FLAGS"
        [ -n "${_UI_STTY_SAVED:-}" ] && _UI_MOUSE_HELD=1
    fi
    printf '\033[?1000h\033[?1006h'
    _UI_MOUSE=1
    UI_CURSOR_ROW=""
}
ui_mouse_off() {
    _UI_MOUSE_PAUSED=0
    if [ "${_UI_MOUSE:-0}" = 1 ]; then
        printf '\033[?1006l\033[?1000l'
        _UI_MOUSE=0
    fi
    if [ "${_UI_MOUSE_HELD:-0}" = 1 ]; then
        # Echo back on, and NOTHING dropped: unlike an animation's hold, keys typed
        # after the Enter that closed the menu are the next question's answers.
        _UI_MOUSE_HELD=0
        [ -n "${_UI_STTY_SAVED:-}" ] && stty "$_UI_STTY_SAVED" < "$_UI_STTY_DEV" 2>/dev/null
        _UI_STTY_SAVED=''
        _UI_STTY_MODE=''
    fi
    return 0
}

# _ui_mouse_pause — THE WHEEL BELONGS TO THE TERMINAL. While clicks are reported
# the terminal sends its wheel to the menu too, and the scrollback stops moving:
# the screen feels stuck under the menu. The first wheel tick therefore hands
# reporting straight back, so the wheel scrolls the terminal as it always does,
# and _ui_menu_key re-arms clicks after two quiet seconds or on the next key.
_ui_mouse_pause() {
    [ "${_UI_MOUSE:-0}" = 1 ] || return 0
    printf '\033[?1006l\033[?1000l'
    _UI_MOUSE=0
    _UI_MOUSE_PAUSED=1
}

# _ui_menu_key <tty> — one keypress for a menu, no echo: UI_KEY (Enter is
# empty), and for an escape sequence UI_KEY_SEQ ("[A", "[B", or "[<" for a left
# click, with UI_MOUSE_Y set). Returns 1 at the end of the input.
#
# The wheel never reaches the menu: a wheel report hands the mouse back to the
# terminal (_ui_mouse_pause) and is swallowed HERE, with no redraw - a redraw
# would snap a scrolled-back screen to the bottom, which is the stuck scroll this
# exists to prevent. While paused it waits in two-second slices and re-arms
# clicks after a quiet one or on the next key.
_ui_menu_key() {
    while :; do
        UI_KEY=""; UI_KEY_SEQ=""
        if [ "${_UI_MOUSE_PAUSED:-0}" = 1 ]; then
            # bash 3.2 answers a timeout with 1, like the end of the input: the
            # clock tells them apart - the end of the input answers at once.
            _umk_t0="$SECONDS"
            if [ "$1" = "/dev/tty" ]; then
                IFS= read -rsn1 -t 2 UI_KEY < /dev/tty; _umk_rc=$?
            else
                IFS= read -rsn1 -t 2 UI_KEY; _umk_rc=$?
            fi
            _UI_MOUSE_PAUSED=0
            ui_mouse_on
            if [ "$_umk_rc" -ne 0 ]; then
                [ $(( SECONDS - _umk_t0 )) -ge 1 ] && continue
                return 1
            fi
        elif [ -n "${UI_MENU_KEY_TIMEOUT:-}" ]; then
            # A menu whose rows change behind it (UI_TABLE_MENU_LIVE): 2 when no
            # key came in the time, so it can redraw. Whole seconds - bash 3.2
            # reads no fraction - and the clock tells a timeout from the end of
            # the input, as above: a full second always crosses a second mark.
            _umk_t0="$SECONDS"
            if [ "$1" = "/dev/tty" ]; then
                IFS= read -rsn1 -t "$UI_MENU_KEY_TIMEOUT" UI_KEY < /dev/tty; _umk_rc=$?
            else
                IFS= read -rsn1 -t "$UI_MENU_KEY_TIMEOUT" UI_KEY; _umk_rc=$?
            fi
            if [ "$_umk_rc" -ne 0 ]; then
                [ $(( SECONDS - _umk_t0 )) -ge 1 ] && return 2
                return 1
            fi
        elif [ "$1" = "/dev/tty" ]; then
            IFS= read -rsn1 UI_KEY < /dev/tty || return 1
        else
            IFS= read -rsn1 UI_KEY || return 1
        fi
        [ "$UI_KEY" = "$(printf '\033')" ] || return 0
        if [ "$1" = "/dev/tty" ]; then
            IFS= read -rsn2 -t 1 UI_KEY_SEQ < /dev/tty || UI_KEY_SEQ=""
        else
            IFS= read -rsn2 -t 1 UI_KEY_SEQ || UI_KEY_SEQ=""
        fi
        case "$UI_KEY_SEQ" in
            "[<") ;;
            "["[0-9])
                # A longer sequence: the cursor report _ui_cursor_ask asked
                # for (taken, never handed to the menu - a redraw for it would
                # ask again, forever), or a key such as Delete (ignored).
                _ui_read_csi "$1" || continue
                [ -n "$UI_CSI_ROW" ] && { UI_CURSOR_ROW="$UI_CSI_ROW"; continue; }
                return 0 ;;
            *) return 0 ;;
        esac
        _ui_read_mouse "$1" || continue
        case "$UI_MOUSE_PRESS:$UI_MOUSE_BTN" in
            1:0) return 0 ;;
            1:64|1:65) _ui_mouse_pause ;;
        esac
    done
}

# _ui_cursor_ask — ask the terminal where the cursor is, right after a frame is
# drawn: the frame's top is that row minus the lines it drew, wherever the
# screen has scrolled to. NEVER waited for. The answer ("ESC [ row ; col R")
# arrives in the input like a key, where _ui_menu_key takes it into
# UI_CURSOR_ROW and swallows it; a read that blocked for it here would swallow
# the keys typed ahead of it instead, and a terminal that never answers would
# hang the menu. Until an answer arrives, a click is ignored.
_ui_cursor_ask() {
    [ "${_UI_MOUSE:-0}" = 1 ] || return 0
    printf '\033[6n'
}

# _ui_read_csi <tty> — the rest of an escape sequence whose start, "[" and a
# digit, is in UI_KEY_SEQ: read to its final letter (or "~"). UI_CSI_ROW is the
# row of a cursor report ("ESC [ row ; col R"), empty for anything else.
_ui_read_csi() {
    _urc_s="${UI_KEY_SEQ#\[}"; _urc_c=""; _urc_n=0; UI_CSI_ROW=""
    while [ "$_urc_n" -lt 16 ]; do
        if [ "$1" = "/dev/tty" ]; then
            IFS= read -rsn1 -t 1 _urc_c < /dev/tty || return 1
        else
            IFS= read -rsn1 -t 1 _urc_c || return 1
        fi
        case "$_urc_c" in [A-Za-z~]) break ;; esac
        _urc_s="$_urc_s$_urc_c"
        _urc_n=$(( _urc_n + 1 ))
    done
    if [ "$_urc_c" = "R" ]; then
        UI_CSI_ROW="${_urc_s%%;*}"
        case "$UI_CSI_ROW" in ''|*[!0-9]*) UI_CSI_ROW="" ;; esac
    fi
    return 0
}

# _ui_read_mouse <tty> — the rest of an SGR mouse report, after the menu has
# read its "ESC [<": UI_MOUSE_BTN (0 left, 64/65 wheel), UI_MOUSE_Y (screen row)
# and UI_MOUSE_PRESS (1 press, 0 release).
_ui_read_mouse() {
    _urm_s=""; _urm_c=""; _urm_n=0
    while [ "$_urm_n" -lt 24 ]; do
        if [ "$1" = "/dev/tty" ]; then
            IFS= read -rsn1 -t 1 _urm_c < /dev/tty || return 1
        else
            IFS= read -rsn1 -t 1 _urm_c || return 1
        fi
        case "$_urm_c" in M|m) break ;; esac
        _urm_s="$_urm_s$_urm_c"
        _urm_n=$(( _urm_n + 1 ))
    done
    UI_MOUSE_PRESS=0
    [ "$_urm_c" = "M" ] && UI_MOUSE_PRESS=1
    UI_MOUSE_BTN="${_urm_s%%;*}"
    UI_MOUSE_Y="${_urm_s##*;}"
    case "$UI_MOUSE_BTN$UI_MOUSE_Y" in ''|*[!0-9]*) return 1 ;; esac
    return 0
}

# _ui_click_row <top> <count> <starts...> — which entry a click on screen row
# UI_MOUSE_Y landed on, given the frame's top row and the line each entry starts
# at (0-based, ascending; the last value is where the entries end). Prints the
# 1-based entry, or nothing for a click outside them.
_ui_click_row() {
    _ucl_off=$(( UI_MOUSE_Y - $1 )); _ucl_n="$2"; shift 2
    _ucl_i=0; _ucl_hit=""
    for _ucl_at in "$@"; do
        if [ "$_ucl_i" -ge 1 ] && [ "$_ucl_off" -lt "$_ucl_at" ]; then _ucl_hit="$_ucl_i"; break; fi
        [ "$_ucl_off" -ge "$_ucl_at" ] || break
        _ucl_i=$(( _ucl_i + 1 ))
        [ "$_ucl_i" -le "$_ucl_n" ] || break
    done
    [ -n "$_ucl_hit" ] && printf '%s\n' "$_ucl_hit"
    return 0
}

# _ui_input_hold / _ui_input_release — while a table animates, an Enter a reader
# types moves no line, and when it ends the keys are thrown away. An Enter echoed
# under a live table moved the cursor down a line; the next frame then drew one
# line too low and left the last one stacked above it. A key typed meanwhile
# could also answer the NEXT question on its own. Only the terminal the kit is
# talking to (/dev/tty) is touched, and only when there is one.
#
# NO KEY ICON, NOTHING ECHOED (_UI_HOLD_FLAGS): iTerm2 and Terminal show a key
# (password) icon at the cursor while echo is off in canonical (line) mode, and
# a hold lasts a whole step. The hold turns echo off with canonical mode off
# too, as a menu does (_UI_MENU_FLAGS), the state that shows no icon: a key
# typed while a step works is not echoed at all, so an Enter moves no line and
# an arrow does not move the cursor into the lines above (echoed as the escape
# sequence it is, the next frames painted over the step's earlier lines; echoed
# as "^M" or "^[[A" text, it could wrap a full-width line and stack it), and
# the drain drops it. ICRNL stays on, so a command that reads a line from the
# terminal under the hold still ends it on Enter. A menu or a page sets the
# same mode (_ui_input_menu_begin) and puts back what it found.
# Hidden answers turn echo off themselves (exakit_read_hidden).
#
# A STEP HOLDS THEM TOO, from its heading on (ui_input_step_hold): the Enters
# typed while a step downloads, deploys or loads were echoed between the
# spinner's frames (one spinner line under another) and stayed queued until a
# question took them as its answer, unseen. Every question drops what is
# waiting before it reads (_ui_input_pause, and _ui_input_drain for a menu),
# so a key counts only once its question is on screen.
_UI_STTY_SAVED=''
_UI_STTY_DEV=''
_UI_STTY_MODE=''
# The shell that took the hold ("$$.$BASH_SUBSHELL", as _UI_SPIN_OWNER): only it
# gives the terminal back. A subshell that inherited the hold and ends (a soft
# step's item that dies) drops the keys and leaves the hold on.
_UI_STTY_OWNER=''
_UI_STEP_HELD=0
_UI_INPUT_PAUSED=0
_UI_MENU_STTY=''
_UI_MENU_DEPTH=0
_UI_HOLD_FLAGS='-echo -icanon min 1 time 0'
# A menu reads key by key: echo off, and canonical mode off with it, because the
# key icon shows only while echo is off in canonical (line) mode. The menu's
# reads (read -n 1) set their own mode and put this one back.
_UI_MENU_FLAGS='-echo -icanon min 1 time 0'
# _ui_input_dev — the terminal the reader types into, into _UI_IN_DEV: stdin
# when it is one, else /dev/tty (an installer piped from curl reads its answers
# there). Returns 1 when there is none: nothing is touched and nothing is said.
_ui_input_dev() {
    if [ -t 0 ]; then
        _UI_IN_DEV=/dev/stdin
    elif (: < /dev/tty) 2>/dev/null; then
        _UI_IN_DEV=/dev/tty
    else
        _UI_IN_DEV=''
        return 1
    fi
    return 0
}
# _ui_input_hold [<stty flags>] — the flags default to _UI_HOLD_FLAGS;
# a menu passes _UI_MENU_FLAGS. _ui_input_resume puts the same flags back.
_ui_input_hold() {
    [ -z "$_UI_STTY_SAVED" ] || return 0
    _ui_input_dev || return 0
    _UI_STTY_DEV="$_UI_IN_DEV"
    _UI_STTY_SAVED="$(stty -g < "$_UI_STTY_DEV" 2>/dev/null)" || { _UI_STTY_SAVED=''; return 0; }
    _UI_STTY_MODE="${1:-$_UI_HOLD_FLAGS}"
    _UI_STTY_OWNER="$$.${BASH_SUBSHELL:-0}"
    # Unquoted on purpose: the flags are separate words.
    stty $_UI_STTY_MODE < "$_UI_STTY_DEV" 2>/dev/null || true
    return 0
}
# _ui_input_drain [<terminal>] — whatever was typed and not yet read is read
# without waiting for more, and dropped. The terminal is left as it was found,
# held or not. ⇄ twin: Clear-ExakitKeyBuffer in ui.ps1 (the console echoes
# nothing while nothing reads, so the drain is all the Windows side needs).
_ui_input_drain() {
    if [ -n "${1:-}" ]; then
        _UI_IN_DEV="$1"
    else
        _ui_input_dev || return 0
    fi
    _uid_now="$(stty -g < "$_UI_IN_DEV" 2>/dev/null)" || return 0
    [ -n "$_uid_now" ] || return 0
    if stty -icanon min 0 time 0 < "$_UI_IN_DEV" 2>/dev/null; then
        dd if="$_UI_IN_DEV" of=/dev/null bs=4096 count=1 2>/dev/null || true
    fi
    stty "$_uid_now" < "$_UI_IN_DEV" 2>/dev/null || true
    return 0
}
# _ui_input_flush <terminal> — everything typed and not yet read is discarded,
# a line the terminal already finished included (tcflush TCIFLUSH, through
# perl's POSIX module), whatever its mode. With no perl, or no terminal to
# flush, it drains (_ui_input_drain).
_ui_input_flush() {
    if command -v perl >/dev/null 2>&1 \
        && perl -MPOSIX -e 'POSIX::tcflush(0, POSIX::TCIFLUSH()) or exit 1' < "$1" 2>/dev/null; then
        return 0
    fi
    _ui_input_drain "$1"
}
_ui_input_release() {
    [ -n "${_UI_STTY_SAVED:-}" ] || return 0
    # A hold taken on standard input, released while it is no longer the
    # terminal (an EXIT trap firing in a function run_logged runs < /dev/null,
    # LNX-05): the terminal is reached through /dev/tty, when it opens.
    if [ "$_UI_STTY_DEV" = /dev/stdin ] && [ ! -t 0 ] && (: < /dev/tty) 2>/dev/null; then
        _UI_STTY_DEV=/dev/tty
    fi
    # Whatever was typed meanwhile is read without waiting for more, and dropped.
    _ui_input_drain "$_UI_STTY_DEV"
    # A step's hold outlives the table or bar inside it: the keys are dropped
    # and the hold stays, until the run ends (_ui_input_release_all).
    [ "${_UI_STEP_HELD:-0}" = 1 ] && return 0
    if [ -n "${_UI_STTY_OWNER:-}" ] && [ "$_UI_STTY_OWNER" != "$$.${BASH_SUBSHELL:-0}" ]; then
        # Another shell's hold (_UI_STTY_OWNER): it stays. A question or a
        # menu this shell had lifted it for gets the hold's flags back.
        if [ "${_UI_INPUT_PAUSED:-0}" = 1 ] || [ -n "${_UI_MENU_STTY:-}" ]; then
            stty ${_UI_STTY_MODE:-$_UI_HOLD_FLAGS} < "$_UI_STTY_DEV" 2>/dev/null || true
        fi
        return 0
    fi
    stty "$_UI_STTY_SAVED" < "$_UI_STTY_DEV" 2>/dev/null || true
    _UI_STTY_SAVED=''
    _UI_STTY_MODE=''
    _UI_STTY_OWNER=''
    _UI_INPUT_PAUSED=0
    return 0
}
# _ui_input_release_all — every hold let go, a step's too: the end of the run,
# a failure, Ctrl-C. ui_restore_cursor calls it, so the installer's EXIT trap
# does.
_ui_input_release_all() {
    _UI_STEP_HELD=0
    _UI_MENU_STTY=''
    _UI_MENU_DEPTH=0
    _ui_input_release
}

# _ui_held_clr [<fd>] — "\r\033[K" when a hold is on, the terminal is fancy
# and <fd> (1 unless given) is a terminal: a line printed during a step starts
# by wiping whatever is left on the cursor's line.
# Prints nothing otherwise, so a captured or logged line never carries it.
_ui_held_clr() {
    [ -n "${_UI_STTY_SAVED:-}" ] && [ "${_UI_INPUT_PAUSED:-0}" != 1 ] && [ "${UI_FANCY:-0}" = 1 ] || return 0
    [ -t "${1:-1}" ] || return 0
    printf '\r\033[K'
    return 0
}

# _ui_input_menu_begin / _ui_input_menu_end — a menu or a page reads key by key
# under a step's hold: the menu's mode (_UI_MENU_FLAGS: echo off, so an arrow
# typed while a frame is drawn is not echoed as the cursor movement it is) for
# as long as it is up, and the state it found comes back when it ends. No hold, or
# one lifted for a question: nothing is changed.
# A menu opened from a menu (the connect question's guide pager) nests: only the
# outermost one changes the terminal and puts it back.
_ui_input_menu_begin() {
    _UI_MENU_DEPTH=$(( ${_UI_MENU_DEPTH:-0} + 1 ))
    [ "$_UI_MENU_DEPTH" -eq 1 ] || return 0
    [ -n "${_UI_STTY_SAVED:-}" ] && [ "${_UI_INPUT_PAUSED:-0}" != 1 ] || return 0
    _UI_MENU_STTY="$(stty -g < "$_UI_STTY_DEV" 2>/dev/null)" || { _UI_MENU_STTY=''; return 0; }
    stty $_UI_MENU_FLAGS < "$_UI_STTY_DEV" 2>/dev/null || true
    return 0
}
_ui_input_menu_end() {
    [ "${_UI_MENU_DEPTH:-0}" -gt 0 ] && _UI_MENU_DEPTH=$(( _UI_MENU_DEPTH - 1 ))
    [ "${_UI_MENU_DEPTH:-0}" -eq 0 ] || return 0
    [ -n "${_UI_MENU_STTY:-}" ] || return 0
    stty "$_UI_MENU_STTY" < "$_UI_STTY_DEV" 2>/dev/null || true
    _UI_MENU_STTY=''
    return 0
}

# ui_input_step_hold — a step begins (its heading): from here an Enter typed
# while it works moves no line, and the keys are not kept. Each question in
# between reads with the terminal's own mode (_ui_input_pause). The hold ends
# with the run: the shell's EXIT trap gives the terminal back however the run
# ends (_ui_input_exit_guard). Already held: the hold's flags are put back, in
# case a subshell that died gave the terminal back on its way out.
ui_input_step_hold() {
    if [ "${_UI_STEP_HELD:-0}" = 1 ]; then
        if [ -n "${_UI_STTY_SAVED:-}" ] && [ "${_UI_INPUT_PAUSED:-0}" != 1 ]; then
            stty ${_UI_STTY_MODE:-$_UI_HOLD_FLAGS} < "$_UI_STTY_DEV" 2>/dev/null || true
        fi
        return 0
    fi
    _ui_input_hold
    [ -n "${_UI_STTY_SAVED:-}" ] || return 0
    _UI_STEP_HELD=1
    _ui_input_exit_guard
    return 0
}

# _ui_input_exit_guard — make sure THIS shell's EXIT trap lets go of the hold:
# the installer's own (exakit_on_failure) already does; any other trap gets it
# in front of its own command; none gets one. bash runs the EXIT trap on Ctrl-C
# and on a TERM sent to the shell alone. A TERM sent to the whole process group
# (kill %1) reaches the spinner and the command at the same time, and bash 3.2
# then often dies without running its EXIT trap (MAC-08), so with no TERM trap
# set one lets go of the hold itself and exits 143 (the EXIT trap still runs on
# that exit). A TERM trap already set is kept as it is. A subshell's traps are
# its own, so a hold taken in a subshell is guarded there.
_ui_input_exit_guard() {
    [ -n "$(trap -p TERM)" ] || trap '_ui_input_release_all; exit 143' TERM
    _uieg_trap="$(trap -p EXIT)"
    case "$_uieg_trap" in
        *_ui_input_release_all*|*ui_restore_cursor*|*exakit_on_failure*) ;;
        '') trap 'ui_table_abort; _ui_input_release_all' EXIT ;;
        *)
            # "trap -- '<command>' EXIT": the command is the third word.
            eval "set -- $_uieg_trap"
            trap -- "_ui_input_release_all; $3" EXIT
            ;;
    esac
    return 0
}

# _ui_input_pause — a question is about to read its answer, or a command that
# may ask on the terminal (sudo, a full-screen picker) is about to run: what
# was typed before it is dropped, and a hold is lifted so the answer shows as
# it is typed and Enter ends it.
# _ui_input_resume puts the hold back once the answer is in. With no hold the
# keys are dropped all the same, and the terminal is not changed.
# Line mode comes back first, then what is waiting is flushed (LNX-06): keys
# typed between a drain and the switch were turned into a finished line by it
# (Linux n_tty, BSD PENDIN), and an Enter there answered the question with its
# default.
_ui_input_pause() {
    if [ -n "${_UI_STTY_SAVED:-}" ]; then
        stty "$_UI_STTY_SAVED" < "$_UI_STTY_DEV" 2>/dev/null || true
        _ui_input_flush "$_UI_STTY_DEV"
        _UI_INPUT_PAUSED=1
    else
        _ui_input_drain
    fi
    return 0
}
_ui_input_resume() {
    [ "${_UI_INPUT_PAUSED:-0}" = 1 ] || return 0
    _UI_INPUT_PAUSED=0
    [ -n "${_UI_STTY_SAVED:-}" ] || return 0
    stty ${_UI_STTY_MODE:-$_UI_HOLD_FLAGS} < "$_UI_STTY_DEV" 2>/dev/null || true
    # A question asked from inside a menu: the menu goes on in its own mode.
    [ -z "${_UI_MENU_STTY:-}" ] || stty $_UI_MENU_FLAGS < "$_UI_STTY_DEV" 2>/dev/null || true
    return 0
}

# --- the progress line -----------------------------------------------------
# ui_progress_creep <pct> <ceiling> <seconds> <elapsed-in-segment> — where
# the bar should sit RIGHT NOW, between the stage the job last reported and
# the one it will report next.
#
# A milestone-only bar stands still for as long as the job is quiet, and every
# job the kit runs is quiet for its longest stretch. So the milestones stay
# the truth -- the bar never claims a stage that has not been reached -- and the
# time between them is filled in at the pace that stage usually takes. The creep is
# capped one point BELOW the next milestone, so arriving at it is still something
# you see happen, and a stage that runs long simply waits there instead of
# walking into the next one's territory.
ui_progress_creep() {
    _upc_span=$(( $2 - $1 ))
    if [ "$_upc_span" -le 0 ] || [ "$3" -le 0 ]; then
        printf '%s\n' "$1"
        return 0
    fi
    _upc_step=$(( _upc_span * $4 / $3 ))
    [ "$_upc_step" -gt $(( _upc_span - 1 )) ] && _upc_step=$(( _upc_span - 1 ))
    [ "$_upc_step" -lt 0 ] && _upc_step=0
    printf '%s\n' "$(( $1 + _upc_step ))"
}

UI_PROGRESS_EIGHTHS=' ▏▎▍▌▋▊▉'

# ui_progress_line <pct> <phase> <elapsed-seconds> <frame> <columns> — the
# progress line.
#
# Laid out in four cells across the terminal's own width, so the bar starts at
# the same column whatever the phase is called and nothing shuffles sideways as
# the text changes underneath it:
#
#   45% phase text · 40% bar · 7% percentage · 8% elapsed
#
# The phase leads because it is the part a reader is actually reading; the
# numbers trail because they are the part they glance at. A braille head sits in
# front of the whole thing: the bar can legitimately sit still (a slow step holds its
# position on purpose), and the head is
# what says the run is alive while it does.
#
# One bar for every long job the kit runs: the local deployment, a bundled
# dataset, a folder of files, an add-on install. Twin: Write-ExakitProgressLine.
ui_progress_line() {
    _upl_pct="$1"; _upl_phase="$2"; _upl_el="$3"; _upl_frame="${4:-0}"; _upl_cols="${5:-80}"

    # The gutter the rest of the step's lines use, plus the head and its space,
    # and ONE COLUMN LEFT UNWRITTEN. A line that fills the last cell sets the
    # terminal's pending-wrap flag, and the next \r lands a row lower — which on
    # a wide terminal showed up as a clipped "(19s" with its bracket eaten.
    _upl_avail=$(( _upl_cols - 6 - 2 - 1 ))
    # Capped, because the cells are proportions and a very wide terminal turns
    # the 45% text cell into sixty columns of nothing between the phase and the
    # bar. Past this width the line stays put and the screen gets wider around
    # it, which is what a reader wants from a line they are watching.
    [ "$_upl_avail" -le 112 ] || _upl_avail=112
    [ "$_upl_avail" -ge 24 ] || _upl_avail=24
    #   30% phase · 40% bar · 10% percentage · 10% elapsed
    # The remaining tenth is the gap between the phase and the bar. Spending it
    # there rather than widening a cell is what stops a long phase from butting
    # against the bar while a short one leaves the two looking unrelated.
    _upl_tw=$(( _upl_avail * 30 / 100 ))
    _upl_bw=$(( _upl_avail * 40 / 100 ))
    _upl_nw=$(( _upl_avail * 10 / 100 ))
    _upl_ew=$(( _upl_avail * 10 / 100 ))
    _upl_gap=$(( _upl_avail - _upl_tw - _upl_bw - _upl_nw - _upl_ew ))
    [ "$_upl_gap" -ge 1 ] || _upl_gap=1
    # Floors, because a cell that cannot hold its content is worse than a
    # narrower neighbour: "100%" needs four columns and "(120s)" needs six. The
    # text cell pays for them, since it is the only one that can be shortened
    # without losing information the others carry exactly.
    [ "$_upl_nw" -ge 5 ] || { _upl_tw=$(( _upl_tw - (5 - _upl_nw) )); _upl_nw=5; }
    [ "$_upl_ew" -ge 7 ] || { _upl_tw=$(( _upl_tw - (7 - _upl_ew) )); _upl_ew=7; }
    [ "$_upl_bw" -ge 8 ] || _upl_bw=8
    [ "$_upl_tw" -ge 8 ] || _upl_tw=8

    # The phase, truncated to its cell MINUS ONE: a phase long enough to fill
    # the cell would otherwise run straight into the bar with no gap between
    # them, which is what a narrow terminal does to every long phase there is.
    # _ui_fit_row measures what the reader SEES, so a phase carrying an escape
    # sequence is not cut by byte count.
    _upl_text="$(_ui_fit_row "$_upl_phase" 0 $(( _upl_tw - 1 )))"
    _upl_pad=$(( _upl_tw - $(_ui_visible_len "$_upl_text") ))
    [ "$_upl_pad" -ge 0 ] || _upl_pad=0

    # Eighths across the whole bar, from integer percent: at forty cells one
    # percent is three eighths, so every step of the creep moves something.
    if [ "${UI_FANCY:-0}" = 1 ]; then
        _upl_units=$(( _upl_pct * _upl_bw * 8 / 100 ))
        _upl_full=$(( _upl_units / 8 ))
        _upl_rem=$(( _upl_units % 8 ))
        [ "$_upl_full" -gt "$_upl_bw" ] && { _upl_full="$_upl_bw"; _upl_rem=0; }
        _upl_head=""
        if [ "$_upl_full" -lt "$_upl_bw" ] && [ "$_upl_rem" -gt 0 ]; then
            _upl_head="$(printf '%s' "$UI_PROGRESS_EIGHTHS" | cut -c $((_upl_rem + 1)))"
        fi
        _upl_empty=$(( _upl_bw - _upl_full ))
        [ -n "$_upl_head" ] && _upl_empty=$(( _upl_empty - 1 ))
        [ "$_upl_empty" -ge 0 ] || _upl_empty=0
        _upl_bar="${UI_ACCENT:-}$(ui_repeat "${UI_BAR_FULL:-#}" "$_upl_full")${UI_DIM:-}${_upl_head}$(ui_repeat "${UI_BAR_EMPTY:-.}" "$_upl_empty")${UI_RESET:-}"
        _upl_spin="${UI_SPIN_FRAMES[$(( _upl_frame % 10 ))]}"
    else
        _upl_full=$(( _upl_pct * _upl_bw / 100 ))
        [ "$_upl_full" -gt "$_upl_bw" ] && _upl_full="$_upl_bw"
        _upl_bar="$(ui_repeat "${UI_BAR_FULL:-#}" "$_upl_full")$(ui_repeat "${UI_BAR_EMPTY:-.}" $(( _upl_bw - _upl_full )))"
        _upl_spin='>'
    fi

    printf '\r      %s%s%s %s%s%s%s%s%*s%%%s%s%*s%s\033[K' \
        "${UI_ACCENT:-}" "$_upl_spin" "${UI_RESET:-}" \
        "$_upl_text" "$(ui_repeat ' ' $(( _upl_pad + _upl_gap )))" \
        "$_upl_bar" \
        "${UI_BOLD:-}" "" $(( _upl_nw - 1 )) "$_upl_pct" "${UI_RESET:-}" \
        "${UI_DIM:-}" "$_upl_ew" "($_upl_el""s)" "${UI_RESET:-}"
}

# ui_progress_animate <state-file> <t0> — redraw the progress line five
# times a second from whatever the collector last wrote, so the elapsed counter
# keeps moving through the launcher's long silences (13s between messages on a
# warm cache, minutes on a cold one).
#
# It runs in the UI layer's single spinner slot (_UI_SPIN_PID), so the
# installer's existing EXIT trap -- which calls ui_spin_end and
# ui_restore_cursor -- stops it and gives the cursor back if the run is
# interrupted or dies mid-deploy. Only one animation is ever on screen, so the
# slot is free while this runs.
ui_progress_animate() {
    _upa_shown=0
    _upa_frame=0
    # Measured ONCE. _ui_term_cols forks stty or tput, and this loop runs five
    # times a second for as long as the deploy takes; a terminal resized mid
    # deploy keeps the width it started with, which is a fair trade for not
    # forking a process per frame.
    _upa_cols="$(_ui_term_cols 2>/dev/null || echo 80)"
    while :; do
        # Run with &: $$ is the shell that started it. Gone with it (see ui_spin_begin).
        kill -0 "$$" 2>/dev/null || return 0
        _upa_state=""
        read -r _upa_state < "$1" 2>/dev/null || true
        # A read that caught the file mid-write has no phase yet: skip the frame
        # rather than paint a half-written one.
        case "$_upa_state" in
            *"|"*"|"*"|"*"|"*)
                _upa_now="$(date +%s 2>/dev/null || echo 0)"
                # pct|ceiling|seconds|segment-start|label
                _upa_rest="${_upa_state#*|}"
                _upa_pct="${_upa_state%%|*}"
                _upa_ceil="${_upa_rest%%|*}"; _upa_rest="${_upa_rest#*|}"
                _upa_secs="${_upa_rest%%|*}"; _upa_rest="${_upa_rest#*|}"
                _upa_t0="${_upa_rest%%|*}"
                _upa_label="${_upa_rest#*|}"
                _upa_at="$(ui_progress_creep "$_upa_pct" "$_upa_ceil" \
                    "$_upa_secs" "$(( _upa_now - _upa_t0 ))")"
                # The bar never walks backwards. A milestone can arrive BELOW
                # where the creep has already reached (the launcher emits
                # "starting deployment" twenty seconds into a segment whose
                # ceiling is higher); the new segment is adopted, the position is
                # not given up.
                [ "$_upa_at" -lt "$_upa_shown" ] && _upa_at="$_upa_shown"
                _upa_shown="$_upa_at"
                ui_progress_line "$_upa_at" "$_upa_label" \
                    "$(( _upa_now - $2 ))" "$_upa_frame" "$_upa_cols"
                _upa_frame=$(( _upa_frame + 1 ))
                ;;
        esac
        sleep 0.2
    done
}

# --- driving the bar --------------------------------------------------------
# The animator reads its position from a FILE, because the thing doing the work
# usually cannot reach the animator's variables: a pipeline's right-hand side, a
# subshell, a loop whose output is captured. One short line, rewritten whenever
# the job reaches a new stage:
#
#   pct|ceiling|seconds|segment-start|phase
#
# pct is where the job actually is, ceiling is where the NEXT stage sits, and
# seconds is how long this stage usually takes -- which is what lets the bar
# keep moving between the two without ever claiming the next stage. See
# ui_progress_creep.

# ui_progress_state <file> <pct> <ceiling> <seconds> <phase> — the job has
# reached a new stage. The segment's own clock starts now.
ui_progress_state() {
    printf '%s|%s|%s|%s|%s\n' "$2" "$3" "$4" \
        "$(date +%s 2>/dev/null || echo 0)" "$5" > "$1"
    _ui_progress_log "$2" "$5"
}

# _ui_progress_log <pct> <phase> - when EXAKIT_PROGRESS_LOG names a file, every
# progress update is also one line in it, "pct|phase": how a program without a
# terminal (a wrapper script or an agent) shows the same live progress the bar and
# the table draw here. Off unless asked for; a write that fails is ignored.
# Twin of Write-ExakitProgressLog in ui.ps1.
_ui_progress_log() {
    [ -n "${EXAKIT_PROGRESS_LOG:-}" ] || return 0
    printf '%s|%s\n' "$1" "$(printf '%s' "$2" | tr '\n|' '  ')" >> "$EXAKIT_PROGRESS_LOG" 2>/dev/null || true
}

# ui_progress_begin <file> <t0> — start painting, in the UI layer's single
# animation slot (_UI_SPIN_PID), so the installer's existing EXIT trap stops it
# and gives the cursor back if the run is interrupted or dies mid-job.
#
# Live only on an interactive fancy terminal, checked HERE rather than at load
# time so a redrawing line can never leak into a capture or a log. Returns 1 when
# it did not start, which is the caller's cue to narrate in plain lines instead.
ui_progress_begin() {
    [ "${UI_FANCY:-0}" = 1 ] || return 1
    [ -t 1 ] || return 1
    # A table owns the line: this bar would be a SECOND animator painting up to
    # 121 columns over the table's own rows. Refuse, and let the caller narrate
    # through its table row (or in plain lines) instead. Checked before the pid,
    # because a detached subshell has no pid to look at.
    [ -n "${_UI_LINE_BUSY:-}" ] && return 1
    [ -n "${_UI_BAR_FILE:-}" ] && return 1
    # Same single-animation rule as ui_table_begin: whatever is animating now is
    # about to have its pid overwritten, and would print over this bar forever.
    if [ -n "${_UI_SPIN_PID:-}" ]; then
        _UI_SPIN_NESTED=0
        _ui_step_stop_spinner
    fi
    printf '\033[?25l'
    # Keys typed while the bar animates move no line and are not kept: an Enter
    # moved the cursor down a line and every redraw after it landed there, one
    # bar under another. Only a hold this bar took is released when it stops.
    # Its EXIT trap gives the terminal back as a step's does (LNX-04): Ctrl-C
    # during exakit data-load's bar left echo and line mode off.
    if [ -z "${_UI_STTY_SAVED:-}" ]; then
        _ui_input_hold
        if [ -n "${_UI_STTY_SAVED:-}" ]; then
            _UI_PROGRESS_HELD=1
            _ui_input_exit_guard
        fi
    fi
    ui_progress_animate "$1" "$2" 2>/dev/null &    # stopped by SIGTERM: see ui_spin_begin
    _UI_SPIN_PID=$!
    _UI_SPIN_OWNER="$$.${BASH_SUBSHELL:-0}"
    # Out of the job table right away, or bash ANNOUNCES the kill: killing a
    # tracked background job prints "line N: 12345 Terminated: 15 ( ... )" —
    # several lines of the loop's own source — straight into the middle of the
    # frame it was drawing. Every redraw here was already correct; that message
    # was the thing wrecking the screen, and it comes from the shell, not from
    # anything this file printed. dash_server_validate disowns its probe server
    # for exactly the same reason.
    disown 2>/dev/null || true
    return 0
}

# ui_progress_phase <file> <phase> — change the words without touching the
# position or restarting the segment's clock. For a stage that reports what it
# has finished while the bar keeps creeping on its own (concurrent uploads
# landing one by one). ⇄ twin: Set-ExakitProgressPhase in ui.ps1.
ui_progress_phase() {
    _upp_state=""
    read -r _upp_state < "$1" 2>/dev/null || return 0
    case "$_upp_state" in
        *"|"*"|"*"|"*"|"*)
            printf '%s|%s\n' "$(printf '%s' "$_upp_state" | cut -d'|' -f1-4)" "$2" > "$1"
            _ui_progress_log "${_upp_state%%|*}" "$2"
            ;;
    esac
}

# ui_progress_end — stop it and clear the line. Same call as ui_spin_end; named
# for symmetry so a caller never has to know which of the two it started.
ui_progress_end() { ui_spin_end; }

# --- progress bar (determinate) --------------------------------------------
# ui_progress <current> <total> <label> — redraws in place; caller prints a
# newline (or calls ui_step_ok) when done.
ui_progress() {
    _uip_cur="$1"; _uip_tot="$2"; _uip_label="${3:-}"
    [ "$_uip_tot" -gt 0 ] 2>/dev/null || _uip_tot=1
    _uip_w=20
    _uip_filled=$(( _uip_cur * _uip_w / _uip_tot ))
    [ "$_uip_filled" -gt "$_uip_w" ] && _uip_filled="$_uip_w"
    _uip_pct=$(( _uip_cur * 100 / _uip_tot ))
    if [ "$UI_FANCY" = 1 ]; then
        printf '\r  %s%s%s%s %s%3s%%%s %s\033[K' \
            "$UI_ACCENT" "$(ui_repeat "$UI_BAR_FULL" "$_uip_filled")" \
            "$UI_DIM" "$(ui_repeat "$UI_BAR_EMPTY" $((_uip_w - _uip_filled)))$UI_RESET" \
            "$UI_BOLD" "$_uip_pct" "$UI_RESET" "$_uip_label"
    else
        printf '  [%s%s] %s%%  %s\n' \
            "$(ui_repeat "$UI_BAR_FULL" "$_uip_filled")" \
            "$(ui_repeat "$UI_BAR_EMPTY" $((_uip_w - _uip_filled)))" \
            "$_uip_pct" "$_uip_label"
    fi
}

# ui_bar <pct> [width] — the bar on its own, as a STRING.
#
# ui_progress above owns a whole line and redraws it. This one owns nothing: it
# is for embedding a bar inside a label somebody else paints — the dataset load
# hands it to run_logged's spinner, so the animation, the bar, the percentage
# and the current file are one line instead of four competing for it.
# ⇄ twin: Get-ExakitBar in ui.ps1.
ui_bar() {
    _uib_w="${2:-20}"
    _uib_filled=$(( $1 * _uib_w / 100 ))
    [ "$_uib_filled" -gt "$_uib_w" ] && _uib_filled="$_uib_w"
    [ "$_uib_filled" -lt 0 ] && _uib_filled=0
    printf '%s%s%s%s%s' \
        "${UI_ACCENT:-}" "$(ui_repeat "${UI_BAR_FULL:-#}" "$_uib_filled")" \
        "${UI_DIM:-}" "$(ui_repeat "${UI_BAR_EMPTY:-.}" $((_uib_w - _uib_filled)))" \
        "${UI_RESET:-}"
}

# --- the live table ----------------------------------------------------------
# One table that is both the menu and the progress display: you tick rows in it,
# it fills its Status column in place as the work runs, and what is left on
# screen at the end is the record of what happened. Nothing scrolls past.
#
# Every row's state lives in ONE FILE, one line per row, because the thing doing
# the work usually cannot reach the drawing code's variables — a pipeline's
# right-hand side, a subshell, a background animator. The line is:
#
#   <kind>|<label>|<tick>|<state>|<pct>|<ceiling>|<secs>|<segment-start>|<phase>|<final>|<col2>|<col3>
#
#   kind    group | tee | corner | plain   — the tree connector to draw
#           tee-tee | tee-corner | corner-tee | corner-corner — a row one level
#           DEEPER: the first word is its parent's connector (whose spine it
#           carries on, or not), the second its own. "│  ├─ <child>" is a
#           tee-tee: a child of a tee row, and not the last of its siblings.
#   tick    1 while the row is selected
#   state   idle | waiting | running | done | failed | skipped | disabled
#   final   what the Status column says once the row is finished
#   col2    the second column's cell, drawn only when UI_TABLE_COL2 names one
#   col3    the third column's cell, drawn only when UI_TABLE_COL3 names one
#
# col2/col3 are OPTIONAL and were added after the fact, which is why they are
# last: `read` with IFS='|' fills missing trailing fields with the empty string,
# so every row written in the old ten-field shape still parses, and a table that
# names no extra headings draws exactly what it drew before. The rewriters below
# read all twelve for the same reason -- reading ten would fold "final|col2|col3"
# into the final cell, because the last variable takes the whole remainder.
#
# A "disabled" row is one the reader can look at but never pick — an AI client
# that is not installed on this machine. It is drawn by ui_table_frame itself
# (dim, no checkbox, its note reading on from the label) and never reaches
# _ui_table_cell, because it has no Status of its own to report. See
# ui_table_disable.
#
# The redraw is the same one ui_checkbox_menu has always used: count the lines
# the last frame REALLY occupied (a wrapped row is two), go up by that many, and
# clear from there. Anything else stacks stale rows with every keypress.

UI_TABLE_LINES=0
UI_TABLE_INNER=0
_UI_TABLE_PREV_INNER=''
UI_TABLE_NAME_W=0
UI_TABLE_STAT_W=0
UI_TABLE_COL2_W=0
UI_TABLE_COL3_W=0

# UI_TABLE_COL3_FIXED — the Description column's width, FIXED rather than
# measured. Measured, it would size to the longest About and change the table's
# width whenever a fetch landed a longer one; fixed, the same description reads
# the same here as it does in `exakit help`, which wraps to the same 44.
UI_TABLE_COL3_FIXED="${UI_TABLE_COL3_FIXED:-44}"

# UI_TABLE_COL3_MAX — how wide the Description may GROW into slack the terminal
# has going spare. The Status column reserves a 44-column floor for statuses
# that only arrive once rows finish, so on a wide terminal the selection screen
# showed a 44-wide description wrapped to five lines next to an empty 44-wide
# column: a wall of text beside a void. Growing the description into the slack
# spends that width on the only cell that has anything to say yet.
#
# Capped rather than uncapped: past about 90 columns a line of prose stops being
# easy to track back to the next one, and the box would grow to whatever width
# the terminal happens to be. Still FIXED for the life of the menu -- it is
# derived from the terminal width, which is measured once -- so a row's height
# cannot change under the animator.
UI_TABLE_COL3_MAX="${UI_TABLE_COL3_MAX:-90}"

# _UI_TABLE_SEP / _UI_TABLE_SEP_W — the rule drawn between columns, and how wide
# it reads. Only a table with extra columns gets them: the dataset and AI-client
# menus are a name and a status, where a rule between two columns is furniture
# around nothing. Set per frame by ui_table_frame.
_UI_TABLE_SEP=""
_UI_TABLE_SEP_W=2

# _ui_wrap <text> <width> — greedy word wrap into the _UI_WRAP array, with the
# count in _UI_WRAP_N. Pure parameter expansion: this runs for every wrapping
# cell of every frame, five frames a second, and a fork in here is the 223 ms
# that made the screen sit blank (see the note above _ui_table_cell).
#
# A word longer than the cell is BROKEN, not allowed to overhang. That is the
# one place this differs from exakit_about_wrap, which prints into open space
# where an overhang costs nothing; here it would print straight through the
# table's right border.
_ui_wrap() {
    _UI_WRAP=(); _UI_WRAP_N=0
    _uw_w="$2"
    [ "$_uw_w" -gt 0 ] || return 0
    [ -n "$1" ] || return 0
    # Globbing off while the text is split on whitespace: an About containing a
    # bare * would otherwise expand to the contents of the working directory.
    set -f
    # shellcheck disable=SC2086 — deliberate word splitting, that is the split.
    set -- $1
    _uw_line=""
    for _uw_word do
        # Longer than the whole cell: emit it in cell-wide pieces.
        while [ "${#_uw_word}" -gt "$_uw_w" ]; do
            [ -n "$_uw_line" ] && {
                _UI_WRAP[$_UI_WRAP_N]="$_uw_line"; _UI_WRAP_N=$(( _UI_WRAP_N + 1 )); _uw_line=""
            }
            _UI_WRAP[$_UI_WRAP_N]="${_uw_word:0:$_uw_w}"; _UI_WRAP_N=$(( _UI_WRAP_N + 1 ))
            _uw_word="${_uw_word:$_uw_w}"
        done
        if [ -z "$_uw_line" ]; then
            _uw_line="$_uw_word"
        elif [ $(( ${#_uw_line} + 1 + ${#_uw_word} )) -le "$_uw_w" ]; then
            _uw_line="$_uw_line $_uw_word"
        else
            _UI_WRAP[$_UI_WRAP_N]="$_uw_line"; _UI_WRAP_N=$(( _UI_WRAP_N + 1 ))
            _uw_line="$_uw_word"
        fi
    done
    [ -n "$_uw_line" ] && { _UI_WRAP[$_UI_WRAP_N]="$_uw_line"; _UI_WRAP_N=$(( _UI_WRAP_N + 1 )); }
    set +f
    return 0
}

# ui_table_widths <state-file> — how wide the two columns want to be, capped to
# what the terminal has. The name column is the widest label, the status column
# is the widest finished status, and neither is allowed to push the table past
# the screen: the name gives way first, because a truncated label is still
# recognisable while a truncated row count is a lie.
ui_table_widths() {
    # Measured once per frame, not per row: _ui_term_cols forks stty or tput.
    _utw_cols="${_UI_TABLE_COLS:-}"
    if [ -z "$_utw_cols" ]; then
        _utw_cols="$(_ui_term_cols 2>/dev/null || echo 80)"
        _UI_TABLE_COLS="$_utw_cols"
    fi
    # ONE read of the state file per frame: both passes below and the frame's
    # row loop read this copy. The rows are rewritten under the animator
    # (ui_table_set replaces the file with mv -f), and read twice the first
    # pass could find every row idle and withhold the Status column while the
    # second measured a row that had just started - a negative heading pad, a
    # bash error printed into the frame, and the animator dead on its first
    # frames with the table frozen. ⇄ twin: the Status floor in
    # Get-ExakitTableWidths (its rows are one list in memory, not a file).
    _UI_TABLE_ROWS=""
    IFS= read -r -d '' _UI_TABLE_ROWS 2>/dev/null < "$1" || :
    UI_TABLE_NAME_W=10
    # Never narrower than its own heading ("Name (alias)" is 12): the frame
    # pads the heading to this width. ⇄ twin: Get-ExakitTableWidths.
    _utw_h1="${UI_TABLE_COL1:-Dataset}"
    [ "${#_utw_h1}" -gt "$UI_TABLE_NAME_W" ] && UI_TABLE_NAME_W="${#_utw_h1}"
    # A FLOOR, not a starting guess. The status column is measured from the
    # finished statuses, and while the work is still running there are none — so
    # a column sized to what it holds today would be twenty wide during the load
    # and forty when it finished, and the whole table would change width as the
    # last row completed. Wide enough for a bar worth looking at, and for
    # "completed · 8 tables, 173,745 rows (23s)".
    # The FLOOR is only reserved once the table has something to report. While
    # every row is still idle -- the selection screen, before a single install
    # has started -- there is no status to hold room for, and holding it anyway
    # put a 44-column void beside a description squeezed to fit around it.
    #
    # It is still a floor and not a measurement for the whole of the run that
    # follows: the moment the first row leaves idle the column appears at its
    # full width and stays there, so it does not grow from twenty to forty as
    # the last row finishes. The one width change is at the selection/progress
    # boundary, which ui_table_redraw already handles by clearing first -- and
    # where the table SHOULD look different, because it is doing a different job.
    # Only a table with OTHER columns may drop it. A name-and-status menu has
    # nothing else to carry the width: withhold Status there and the box shrinks
    # to barely wider than the longest name, then doubles the moment the first
    # row starts. The marketplace table has a description holding the width
    # either way, so the column can come and go without the box lurching.
    # UI_TABLE_STAT_MIN=0 is a pick-only menu that never runs anything in its
    # rows (the connect menu): no Status column at all. ⇄ twin: the table's
    # StatMin in Get-ExakitTableWidths (ui.ps1).
    UI_TABLE_STAT_W="${UI_TABLE_STAT_MIN:-44}"
    if [ -n "${UI_TABLE_COL2:-}" ] || [ -n "${UI_TABLE_COL3:-}" ]; then
        UI_TABLE_STAT_W=0
        while IFS='|' read -r _utw_k _utw_l _utw_t _utw_st _utw_rest2; do
            case "$_utw_st" in
                ''|idle|disabled) ;;
                *) UI_TABLE_STAT_W="${UI_TABLE_STAT_MIN:-44}"; break ;;
            esac
        done <<< "$_UI_TABLE_ROWS"
    fi
    # Zero unless a heading names the column, so a table that asks for neither
    # is measured, and drawn, exactly as it was before they existed.
    UI_TABLE_COL2_W=0; UI_TABLE_COL3_W=0
    [ -n "${UI_TABLE_COL2:-}" ] && UI_TABLE_COL2_W="${#UI_TABLE_COL2}"
    # FIXED, never measured: the Description column wraps to fill it rather than
    # growing to fit the longest About.
    [ -n "${UI_TABLE_COL3:-}" ] && UI_TABLE_COL3_W="${UI_TABLE_COL3_FIXED:-44}"
    # Which rows have rows one level deeper hanging off them, for the frame:
    # a wrapped description under such a row draws the start of that inner
    # spine, so the children do not hang from nothing. Collected here because
    # this pass already reads every row, and a parent is simply the row in
    # front of its first child.
    _UI_TABLE_PARENTS=" "
    _utw_span=0
    # The widest status a row actually holds (the floor is room kept for a bar,
    # not text). Twin of $statNeed in Get-ExakitTableWidths.
    _utw_statneed=0
    _utw_i=0
    _utw_prevkind=""
    while IFS='|' read -r _utw_kind _utw_label _utw_tick _utw_state _utw_pct \
                          _utw_ceil _utw_secs _utw_t0 _utw_phase _utw_final \
                          _utw_c2 _utw_c3; do
        [ -n "$_utw_kind" ] || continue
        _utw_i=$(( _utw_i + 1 ))
        case "$_utw_kind" in
            *-tee|*-corner)
                case "$_utw_prevkind" in
                    *-tee|*-corner) ;;
                    *) _UI_TABLE_PARENTS="$_UI_TABLE_PARENTS$(( _utw_i - 1 )) " ;;
                esac ;;
        esac
        _utw_prevkind="$_utw_kind"
        # The connector is part of the name cell: "├─ " is 3 columns, and a row
        # one level deeper carries its parent's spine in front of its own --
        # "│  ├─ " -- which is 6. Measured short, the deeper label would be cut.
        case "$_utw_kind" in
            tee|corner) _utw_len=$(( ${#_utw_label} + 3 )) ;;
            # Three levels and deeper (the connect menu's files under a
            # catalog under Lakehouse): three columns a level.
            *-*-*) _utw_parts="${_utw_kind//[!-]/}"
                   _utw_len=$(( ${#_utw_label} + 3 * (${#_utw_parts} + 1) )) ;;
            *-tee|*-corner) _utw_len=$(( ${#_utw_label} + 6 )) ;;
            *) _utw_len="${#_utw_label}" ;;
        esac
        # A radio row (a "one" group in ui_table_menu) carries "( ) " after
        # its connector.
        case "${_UI_TREE_RADIO:- }" in *" $_utw_i "*) _utw_len=$(( _utw_len + 4 )) ;; esac
        # UI_TABLE_SPAN_EMPTY=1: a row with nothing in the second column may run
        # its name on into that column's room (the data table's "Federation: ...
        # - unavailable" beside no description), so it is measured apart.
        if [ "${UI_TABLE_SPAN_EMPTY:-0}" = 1 ] && [ "$UI_TABLE_COL2_W" -gt 0 ] && \
           [ -z "${UI_TABLE_COL3:-}" ] && [ -z "${_utw_c2// /}" ]; then
            [ "$_utw_len" -gt "$_utw_span" ] && _utw_span="$_utw_len"
        else
            [ "$_utw_len" -gt "$UI_TABLE_NAME_W" ] && UI_TABLE_NAME_W="$_utw_len"
        fi
        if [ "$UI_TABLE_COL2_W" -gt 0 ] && [ "${#_utw_c2}" -gt "$UI_TABLE_COL2_W" ]; then
            UI_TABLE_COL2_W="${#_utw_c2}"
        fi
        # Measured the way _ui_table_cell RENDERS it, not as stored: a finished
        # cell is "<tick> <final>", so a column sized to the bare string is short
        # by the glyph and its space -- and the plain palette's tick is "[ok]",
        # four columns, not one. Short here means a row wider than the box, which
        # wraps, which makes the frame one line taller than the cursor
        # arithmetic believes.
        # Only for a row that HAS a status; an idle row's final is empty and
        # measuring it would reintroduce the column the check above just
        # withheld.
        case "$_utw_state" in
            ''|idle|disabled) ;;
            *)
                # A skipped row with nothing to add says "skipped".
                [ "$_utw_state" = skipped ] && [ -z "$_utw_final" ] && _utw_final=skipped
                _utw_flen=$(( ${#_utw_final} + ${#UI_TICK} + 1 ))
                [ "$_utw_flen" -gt "$UI_TABLE_STAT_W" ] && UI_TABLE_STAT_W="$_utw_flen"
                [ "$_utw_flen" -gt "$_utw_statneed" ] && _utw_statneed="$_utw_flen"
                ;;
        esac
    done <<< "$_UI_TABLE_ROWS"
    # A Status column is never narrower than its own heading: the frame pads the
    # heading row from it, and "Status" is 6.
    if [ "$UI_TABLE_STAT_W" -gt 0 ] && [ "$UI_TABLE_STAT_W" -lt 6 ]; then
        UI_TABLE_STAT_W=6
    fi
    # A spanning row's name needs what the name and the second column hold together.
    if [ "$_utw_span" -gt $(( UI_TABLE_NAME_W + 2 + UI_TABLE_COL2_W )) ]; then
        UI_TABLE_NAME_W=$(( _utw_span - 2 - UI_TABLE_COL2_W ))
    fi
    # 2 border + 1 space + 4 checkbox + name + 2 gap + status + 1 space + 1 border
    # = 11, PLUS the two-column left margin ui_table_frame prints every row with
    # and one column left unwritten at the right. The margin was missing here,
    # so a table sized to fit "exactly" printed two columns wider than the
    # terminal: the last column got written, which sets the pending-wrap flag,
    # and the next newline landed a row lower. The frame was then one line taller
    # than the height the animator moves the cursor up by, which strands the
    # previous frame's top border on screen until a later frame re-syncs -- a
    # table that flickers into two and heals itself a second later. The one-line
    # progress bar reserves its last column for the same reason.
    # Columns are separated by a plain two-space gap, whatever they hold. A
    # drawn rule between them was tried here and taken out: alignment already
    # tells the eye where a column starts, and the ONE vertical the table needs
    # is the tree spine in the name column, which is a different line entirely.
    _utw_sepw=2
    # ONE decomposition, and the same one ui_table_frame uses: the fixed chrome,
    # the name, then every column that follows preceded by its gap. Written as
    # "11 + name + status" with the gap folded into the 11, an extra column had
    # to add its gap AND unpick that fold -- which is how the no-extras table
    # came out two columns wider than it had been.
    #
    # 9 is the chrome without that fold: 2 border + 1 space + 4 checkbox + 1
    # space + 1 border. 3 is the two-column left margin every row is drawn with
    # plus the one column left unwritten at the right.
    _utw_statsep=0
    [ "$UI_TABLE_STAT_W" -gt 0 ] && _utw_statsep="$_utw_sepw"
    _utw_total=$(( 9 + UI_TABLE_NAME_W + 3 ))
    [ "$UI_TABLE_COL2_W" -gt 0 ] && _utw_total=$(( _utw_total + _utw_sepw + UI_TABLE_COL2_W ))
    [ "$UI_TABLE_COL3_W" -gt 0 ] && _utw_total=$(( _utw_total + _utw_sepw + UI_TABLE_COL3_W ))
    _utw_total=$(( _utw_total + _utw_statsep + UI_TABLE_STAT_W ))
    _utw_over=$(( _utw_total - _utw_cols ))
    # Slack, not overflow: spend it on the Description rather than leave it as a
    # gap beside an empty Status column. Bounded by UI_TABLE_COL3_MAX, and
    # derived from a terminal width measured once per frame set, so the wrap it
    # produces is the same on every redraw.
    if [ "$_utw_over" -lt 0 ] && [ "$UI_TABLE_COL3_W" -gt 0 ]; then
        _utw_slack=$(( -_utw_over ))
        _utw_grow=$(( UI_TABLE_COL3_MAX - UI_TABLE_COL3_W ))
        [ "$_utw_grow" -lt 0 ] && _utw_grow=0
        [ "$_utw_slack" -lt "$_utw_grow" ] && _utw_grow="$_utw_slack"
        UI_TABLE_COL3_W=$(( UI_TABLE_COL3_W + _utw_grow ))
        _utw_over=$(( _utw_over + _utw_grow ))
    fi
    # The description gives way FIRST, and can give way entirely. It is the one
    # cell whose absence costs nothing that is not recoverable -- `exakit help
    # <add-on>` is one command away -- while a truncated add-on id is a name the
    # reader cannot match to anything and a squeezed bar stops reading as
    # progress. On an 80-column terminal this column is the first thing to go,
    # which is the intended outcome, not a failure of the layout.
    if [ "$_utw_over" -gt 0 ] && [ "$UI_TABLE_COL3_W" -gt 0 ]; then
        if [ "$_utw_over" -ge "$(( UI_TABLE_COL3_W + 2 ))" ]; then
            _utw_over=$(( _utw_over - UI_TABLE_COL3_W - 2 ))
            UI_TABLE_COL3_W=0
        else
            UI_TABLE_COL3_W=$(( UI_TABLE_COL3_W - _utw_over ))
            _utw_over=0
            [ "$UI_TABLE_COL3_W" -ge 8 ] || { _utw_over=$(( 8 - UI_TABLE_COL3_W )); UI_TABLE_COL3_W=8; }
        fi
    fi
    # A table that opts in (the add-ons', UI_TABLE_COL2_YIELDS=1) gives up its
    # second column next, once a Status column runs: the versions were on the
    # selection screen, and keeping them cut an add-on's child rows on an
    # 80-column terminal - a name the reader cannot match.
    if [ "$_utw_over" -gt 0 ] && [ "${UI_TABLE_COL2_YIELDS:-0}" = 1 ] && \
       [ "$UI_TABLE_COL2_W" -gt 0 ] && [ "$UI_TABLE_STAT_W" -gt 0 ]; then
        _utw_over=$(( _utw_over - UI_TABLE_COL2_W - _utw_sepw ))
        UI_TABLE_COL2_W=0
        [ "$_utw_over" -ge 0 ] || _utw_over=0
    fi
    # Without fancy output nothing animates, so the frame is drawn once and its
    # geometry cannot move under a redraw: the room the status floor keeps for a
    # bar goes back to the names before a single label is cut (an agent shell
    # read "Upload a file or fold..." beside an empty Status). Down to the widest
    # status any row holds, never below 12. Twin of the same block in
    # Get-ExakitTableWidths.
    if [ "$_utw_over" -gt 0 ] && [ "${UI_FANCY:-0}" != 1 ] && [ "$UI_TABLE_STAT_W" -gt 0 ]; then
        _utw_keep="$_utw_statneed"
        [ "$_utw_keep" -ge 12 ] || _utw_keep=12
        if [ "$UI_TABLE_STAT_W" -gt "$_utw_keep" ]; then
            _utw_give=$(( UI_TABLE_STAT_W - _utw_keep ))
            [ "$_utw_give" -le "$_utw_over" ] || _utw_give="$_utw_over"
            UI_TABLE_STAT_W=$(( UI_TABLE_STAT_W - _utw_give ))
            _utw_over=$(( _utw_over - _utw_give ))
        fi
    fi
    if [ "$_utw_over" -gt 0 ]; then
        UI_TABLE_NAME_W=$(( UI_TABLE_NAME_W - _utw_over ))
        if [ "$UI_TABLE_NAME_W" -lt 12 ]; then
            # The name column has given all it can. Take the rest off the status
            # column rather than overflow: a narrow bar still reads, a wrapped
            # row does not.
            _utw_over=$(( 12 - UI_TABLE_NAME_W ))
            UI_TABLE_NAME_W=12
            UI_TABLE_STAT_W=$(( UI_TABLE_STAT_W - _utw_over ))
            [ "$UI_TABLE_STAT_W" -ge 12 ] || UI_TABLE_STAT_W=12
        fi
    fi
    return 0
}

# --- building a frame without forking ----------------------------------------
# Every string here is one the table itself assembled, so its width is KNOWN and
# never has to be measured. That matters more than it sounds: _ui_visible_len
# runs a sed, and measuring three cells a row cost 223 ms a frame — the screen
# was cleared and then sat blank for a quarter of a second before anything
# appeared, which is exactly what flickering is. Assembled arithmetically it is
# a couple of milliseconds, and the whole frame goes out in one write.
#
# bash counts CHARACTERS in ${#s} under a UTF-8 locale, not bytes ("├─ x" is 4,
# not 8), so plain text can be measured with the shell alone. Colour is the only
# thing ${#} would get wrong, and the table is the one adding it.
_UI_TABLE_SP=""
_ui_table_prep() {
    [ -n "$_UI_TABLE_SP" ] && return 0
    _utp_i=0
    while [ "$_utp_i" -lt 240 ]; do
        _UI_TABLE_SP="$_UI_TABLE_SP "
        _UI_TABLE_FULL="${_UI_TABLE_FULL:-}${UI_BAR_FULL:-#}"
        _UI_TABLE_EMPTY="${_UI_TABLE_EMPTY:-}${UI_BAR_EMPTY:-.}"
        _UI_TABLE_HR="${_UI_TABLE_HR:-}${UI_HR:--}"
        _utp_i=$(( _utp_i + 1 ))
    done
    return 0
}

# _ui_table_cell <state> <pct> <ceiling> <secs> <segt0> <phase> <final> <now>
# Sets UI_TABLE_CELL / _LEN — the text and how wide it reads, because only the
# builder can tell them apart once colour is in.
#
# ONE line per row. A running row used to get a second line underneath carrying
# the phase on the left and an elapsed "(Ns)" on the right; it is gone, and with
# it the reserved blank line that kept the frame a constant height while no row
# was running. The bar still creeps with the clock (see ui_progress_creep), so
# the row goes on saying "alive" without a counter to read it off.
_ui_table_cell() {
    _utc_num=7
    _utc_barw=$(( UI_TABLE_STAT_W - _utc_num ))
    [ "$_utc_barw" -ge 8 ] || _utc_barw=8
    UI_TABLE_CELL=""; UI_TABLE_CELL_LEN=0
    case "$1" in
        running)
            # The creep, inline: where the bar sits between the stage the job
            # last reported and the one it will report next.
            _utc_at="$2"
            _utc_span=$(( $3 - $2 ))
            if [ "$_utc_span" -gt 0 ] && [ "$4" -gt 0 ]; then
                _utc_step=$(( _utc_span * ($8 - $5) / $4 ))
                [ "$_utc_step" -gt $(( _utc_span - 1 )) ] && _utc_step=$(( _utc_span - 1 ))
                [ "$_utc_step" -lt 0 ] && _utc_step=0
                _utc_at=$(( $2 + _utc_step ))
            fi
            [ "$_utc_at" -gt 100 ] && _utc_at=100
            # What the row is doing, before its bar ("downloading 8.1 MB",
            # "installing"): at most half the cell, and only while
            # the bar keeps eight cells - a narrow terminal shows the bar alone.
            _utc_ph="$6"; _utc_phw=0
            if [ -n "$_utc_ph" ]; then
                _utc_phmax=$(( UI_TABLE_STAT_W / 2 ))
                [ "${#_utc_ph}" -gt "$_utc_phmax" ] && _utc_ph="${_utc_ph:0:$(( _utc_phmax - 1 ))}…"
                _utc_phw=$(( ${#_utc_ph} + 1 ))
                if [ $(( _utc_barw - _utc_phw )) -ge 8 ]; then
                    _utc_barw=$(( _utc_barw - _utc_phw ))
                else
                    _utc_ph=""; _utc_phw=0
                fi
            fi
            _utc_units=$(( _utc_at * _utc_barw * 8 / 100 ))
            _utc_full=$(( _utc_units / 8 ))
            _utc_rem=$(( _utc_units % 8 ))
            [ "$_utc_full" -gt "$_utc_barw" ] && { _utc_full="$_utc_barw"; _utc_rem=0; }
            _utc_head=""
            if [ "${UI_FANCY:-0}" = 1 ] && [ "$_utc_full" -lt "$_utc_barw" ] && [ "$_utc_rem" -gt 0 ]; then
                _utc_head="${UI_PROGRESS_EIGHTHS:$_utc_rem:1}"
                _utc_empty=$(( _utc_barw - _utc_full - 1 ))
            else
                _utc_empty=$(( _utc_barw - _utc_full ))
            fi
            [ "$_utc_empty" -ge 0 ] || _utc_empty=0
            _utc_pct="${_utc_at}%"
            _utc_npad=$(( _utc_num - ${#_utc_pct} )); [ "$_utc_npad" -ge 0 ] || _utc_npad=0
            UI_TABLE_CELL="${UI_ACCENT:-}${_UI_TABLE_FULL:0:$_utc_full}${UI_DIM:-}${_utc_head}${_UI_TABLE_EMPTY:0:$_utc_empty}${UI_RESET:-}${_UI_TABLE_SP:0:$_utc_npad}${_utc_pct}"
            [ -n "$_utc_ph" ] && UI_TABLE_CELL="${_utc_ph} ${UI_TABLE_CELL}"
            UI_TABLE_CELL_LEN=$(( _utc_phw + _utc_barw + _utc_num ))
            ;;
        waiting)
            UI_TABLE_CELL="${UI_DIM:-}waiting${UI_RESET:-}"; UI_TABLE_CELL_LEN=7 ;;
        done)
            UI_TABLE_CELL="${UI_OK:-}${UI_TICK:-[ok]}${UI_RESET:-} $7"
            UI_TABLE_CELL_LEN=$(( ${#UI_TICK} + 1 + ${#7} )) ;;
        failed)
            UI_TABLE_CELL="${UI_ERR:-}${UI_CROSS:-[x]}${UI_RESET:-} $7"
            UI_TABLE_CELL_LEN=$(( ${#UI_CROSS} + 1 + ${#7} )) ;;
        skipped)
            # Settled, but nothing was done: no glyph, dim, and indented by the
            # tick's width so the words still line up with the finished rows
            # above and below ("skipped" when the caller has nothing to add).
            _utc_sk="${7:-skipped}"
            _utc_skpad=$(( ${#UI_TICK} + 1 ))
            UI_TABLE_CELL="${_UI_TABLE_SP:0:$_utc_skpad}${UI_DIM:-}${_utc_sk}${UI_RESET:-}"
            UI_TABLE_CELL_LEN=$(( _utc_skpad + ${#_utc_sk} )) ;;
        disabled)
            # No glyph: this is not an outcome of anything that ran, it is a
            # standing fact about the row. Dim, like the name beside it.
            #
            # ONLY when a Status column exists. A disabled row does not count as
            # a status for width purposes -- that is what lets the selection
            # screen drop the column entirely -- so filling the cell anyway drew
            # text into a column of width zero and pushed the row past its own
            # border. On that screen the same word is in the Description column.
            if [ "${UI_TABLE_STAT_W:-0}" -gt 0 ]; then
                UI_TABLE_CELL="${UI_DIM:-}$7${UI_RESET:-}"
                UI_TABLE_CELL_LEN=${#7}
            fi ;;
    esac
    return 0
}

# _ui_table_tree_conn <kind> — _utr_conn and _utr_spine for a row three or more
# levels deep ("tee-corner-tee"): every level but the last draws its spine
# ("│  ", or three spaces after a corner), the last its connector. Parameter
# expansion only: it runs per row per frame.
_ui_table_tree_conn() {
    _uttc_k="$1-"; _utr_conn=""; _utr_spine=""
    while [ -n "$_uttc_k" ]; do
        _uttc_w="${_uttc_k%%-*}"; _uttc_k="${_uttc_k#*-}"
        if [ -n "$_uttc_k" ]; then
            if [ "$_uttc_w" = tee ]; then _utr_conn="$_utr_conn${UI_VB:-|}  "; else _utr_conn="$_utr_conn   "; fi
        elif [ "$_uttc_w" = tee ]; then
            _utr_spine="$_utr_conn${UI_VB:-|}"; _utr_conn="$_utr_conn${UI_TEE:-|-} "
        else
            _utr_spine="$_utr_conn"; _utr_conn="$_utr_conn${UI_CORNER:-\`-} "
        fi
    done
}

# ui_table_frame <state-file> <cursor> — the whole table, as a STRING in
# UI_TABLE_FRAME, with its height in UI_TABLE_LINES. One write is what keeps a
# redraw from flickering, and a string is what lets the caller do the clear and
# the draw in that one write.
ui_table_frame() {
    _ui_table_prep
    ui_table_widths "$1"
    # A plain gap between columns. Rules were drawn here once and removed: they
    # boxed every wrapped description into a cage, and they competed with the
    # one line that carries meaning -- the tree spine down the name column.
    _UI_TABLE_SEP="  "
    _UI_TABLE_SEP_W=2

    # No Status column at all while nothing has a status: no heading, no rule,
    # no reserved width. _utr_statsep is the rule before it, which goes with it.
    _utr_statsep=""
    _utr_statsep_w=0
    if [ "$UI_TABLE_STAT_W" -gt 0 ]; then
        _utr_statsep="$_UI_TABLE_SEP"
        _utr_statsep_w="$_UI_TABLE_SEP_W"
    fi
    # The same decomposition ui_table_widths uses: 5 of chrome, the name, then
    # every column that follows preceded by its rule, and one trailing column.
    _utr_inner=$(( 5 + UI_TABLE_NAME_W + 1 ))
    [ "$UI_TABLE_COL2_W" -gt 0 ] && _utr_inner=$(( _utr_inner + _UI_TABLE_SEP_W + UI_TABLE_COL2_W ))
    [ "$UI_TABLE_COL3_W" -gt 0 ] && _utr_inner=$(( _utr_inner + _UI_TABLE_SEP_W + UI_TABLE_COL3_W ))
    _utr_inner=$(( _utr_inner + _utr_statsep_w + UI_TABLE_STAT_W ))
    _utr_title=" ${UI_TABLE_TITLE:-Progress} "
    _utr_fill=$(( _utr_inner - ${#_utr_title} - 1 ))
    [ "$_utr_fill" -ge 0 ] || _utr_fill=0
    _utr_f="  ${UI_ACCENT:-}${UI_TL:-+}${UI_HR:--}${UI_RESET:-}${UI_BOLD:-}${_utr_title}${UI_RESET:-}${UI_ACCENT:-}${_UI_TABLE_HR:0:$_utr_fill}${UI_TR:-+}${UI_RESET:-}
"
    # The first column is named by its caller: the dataset load fills it with
    # datasets, the MCP step with AI clients. Its width is UI_TABLE_NAME_W,
    # whose floor is 10, so any short heading pads without going negative.
    _utr_col1="${UI_TABLE_COL1:-Dataset}"
    _utr_head="     ${_utr_col1}${_UI_TABLE_SP:0:$(( UI_TABLE_NAME_W - ${#_utr_col1} ))}"
    # Headings are clamped the same way their cells are, so a column squeezed by
    # a narrow terminal never prints a heading wider than the column under it.
    _utr_headlen=$(( 5 + UI_TABLE_NAME_W ))
    if [ "$UI_TABLE_COL2_W" -gt 0 ]; then
        _utr_h2="${UI_TABLE_COL2:0:$UI_TABLE_COL2_W}"
        _utr_head="$_utr_head${_UI_TABLE_SEP}${_utr_h2}${_UI_TABLE_SP:0:$(( UI_TABLE_COL2_W - ${#_utr_h2} ))}"
        _utr_headlen=$(( _utr_headlen + _UI_TABLE_SEP_W + UI_TABLE_COL2_W ))
    fi
    if [ "$UI_TABLE_COL3_W" -gt 0 ]; then
        _utr_h3="${UI_TABLE_COL3:0:$UI_TABLE_COL3_W}"
        _utr_head="$_utr_head${_UI_TABLE_SEP}${_utr_h3}${_UI_TABLE_SP:0:$(( UI_TABLE_COL3_W - ${#_utr_h3} ))}"
        _utr_headlen=$(( _utr_headlen + _UI_TABLE_SEP_W + UI_TABLE_COL3_W ))
    fi
    if [ "$UI_TABLE_STAT_W" -gt 0 ]; then
        _utr_head="$_utr_head${_utr_statsep}Status"
        _utr_headlen=$(( _utr_headlen + _utr_statsep_w + 6 ))
    fi
    # Padded from the LENGTH COUNTED ABOVE, never from ${#_utr_head}: the rules
    # carry colour escapes, so the string is bytes longer than it reads.
    # Clamped: a negative length is a bash error that ends the animator.
    _utr_hpad=$(( _utr_inner - _utr_headlen )); [ "$_utr_hpad" -ge 0 ] || _utr_hpad=0
    _utr_f="$_utr_f  ${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}${_utr_head}${_UI_TABLE_SP:0:$_utr_hpad}${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}
"
    _utr_lines=2
    # The line each row starts on, for a click (see ui_table_menu).
    _UI_TABLE_AT=()
    _utr_now="$(date +%s 2>/dev/null || echo 0)"
    # No activity lines in the table: each row's bar and status say enough. The
    # side channel ("row|text" per add-on) is still written; the log keeps what
    # each install did. UI_TABLE_ACTIVITY=1 draws a line above each such row.
    _utr_acts=""
    if [ "${UI_TABLE_ACTIVITY:-0}" = 1 ] && [ -s "$1.activity" ]; then
        _utr_acts="
$(cat "$1.activity" 2>/dev/null)
"
    fi
    _utr_i=0
    while IFS='|' read -r _utr_kind _utr_label _utr_tick _utr_state _utr_pct \
                          _utr_ceil _utr_secs _utr_t0 _utr_phase _utr_final \
                          _utr_c2 _utr_c3; do
        [ -n "$_utr_kind" ] || continue
        _utr_i=$(( _utr_i + 1 ))
        # A row a closed "collapse" group hides (ui_table_menu): not drawn, and
        # a click can never land on it (its line is the next row's).
        case "${_UI_TREE_HIDDEN:- }" in *" $_utr_i "*) _UI_TABLE_AT[$_utr_i]="$_utr_lines"; continue ;; esac
        # _utr_spine is what a wrapped description's continuation lines draw in
        # the name cell: every spine that carries on PAST this row. A tee's
        # spine goes on to its next sibling; a corner's ends with it. A row one
        # level deeper draws its parent's spine (when that one goes on) and its
        # own, three columns in.
        case "$_utr_kind" in
            tee)           _utr_conn="${UI_TEE:-|-} "; _utr_spine="${UI_VB:-|}" ;;
            corner)        _utr_conn="${UI_CORNER:-\`-} "; _utr_spine="" ;;
            tee-tee)       _utr_conn="${UI_VB:-|}  ${UI_TEE:-|-} "; _utr_spine="${UI_VB:-|}  ${UI_VB:-|}" ;;
            tee-corner)    _utr_conn="${UI_VB:-|}  ${UI_CORNER:-\`-} "; _utr_spine="${UI_VB:-|}" ;;
            corner-tee)    _utr_conn="   ${UI_TEE:-|-} "; _utr_spine="   ${UI_VB:-|}" ;;
            corner-corner) _utr_conn="   ${UI_CORNER:-\`-} "; _utr_spine="" ;;
            *-*-*)         _ui_table_tree_conn "$_utr_kind" ;;
            *)             _utr_conn=""; _utr_spine="" ;;
        esac
        # A row with children: its continuation lines also start the children's
        # spine, three columns in, under the first letter of its name.
        case "$_UI_TABLE_PARENTS" in
            *" $_utr_i "*)
                case "$_utr_kind" in
                    tee) _utr_spine="${UI_VB:-|}  ${UI_VB:-|}" ;;
                    corner) _utr_spine="   ${UI_VB:-|}" ;;
                esac ;;
        esac
        # A row nobody can pick: no checkbox at all, because an empty one
        # invites the reader to try. It keeps its COLUMNS though. It used to
        # merge into one sentence -- "json-tables · Installed (0.2)" -- which
        # put a version in the middle of a name while the Version column beside
        # it sat empty, and left the Status column with nothing to say about the
        # one row whose status was already known. The 5-space indent is the
        # width of the pointer and checkbox it replaces, so the tree connectors
        # still line up.
        # UI_TABLE_NOBOX (" 1 ") names rows that are never a choice - the install's
        # sample row, which loads whatever is picked below it: no checkbox in any
        # state, while it loads and after.
        if [ "$_utr_state" = "disabled" ] || case "${UI_TABLE_NOBOX:- }" in *" $_utr_i "*) true ;; *) false ;; esac; then
            # Three spaces, the width of "[ ]": with two the tree connector
            # sat a column left of every pickable row above it.
            _utr_ptr=" "; _utr_box="   "; _utr_boxlen=3
            # UI_TABLE_LOCKED (" 1 "), a NOBOX row that is always on: a ticked box,
            # dimmed, that no key can untick - it says "this loads" without
            # offering a choice. The sample datasets row.
            case "${UI_TABLE_LOCKED:- }" in
                *" $_utr_i "*)
                    if [ "${UI_FANCY:-0}" = 1 ]; then _utr_mark="${UI_TICK:-x}"; else _utr_mark="x"; fi
                    _utr_box="${UI_DIM:-}[${_utr_mark}]${UI_RESET:-}"
                    _utr_boxlen=$(( 2 + ${#_utr_mark} )) ;;
            esac
        elif [ "$_utr_tick" = "1" ]; then
            # A plain "x", not the palette tick, when there is no colour: the
            # plain-palette UI_TICK is the multi-character "[ok]", and a checkbox
            # is already brackets — together they read "[[ok]]".
            # ui_checkbox_menu makes the same substitution for the same reason.
            if [ "${UI_FANCY:-0}" = 1 ]; then _utr_mark="${UI_TICK:-x}"; else _utr_mark="x"; fi
            _utr_box="${UI_OK:-}[${_utr_mark}]${UI_RESET:-}"
            _utr_boxlen=$(( 2 + ${#_utr_mark} ))
        else
            _utr_box="[ ]"; _utr_boxlen=3
        fi
        if [ "$_utr_i" = "$2" ]; then
            if [ "${UI_FANCY:-0}" = 1 ]; then _utr_ptr="${UI_ACCENT:-}❯${UI_RESET:-}"; else _utr_ptr=">"; fi
        else
            _utr_ptr=" "
        fi
        # A radio row (a "one" group): no checkbox; "(•)" or "( )" after its
        # tree connector, in the row's own colour.
        case "${_UI_TREE_RADIO:- }" in
            *" $_utr_i "*)
                _utr_box="   "; _utr_boxlen=3
                if [ "$_utr_tick" = "1" ]; then
                    if [ "${UI_FANCY:-0}" = 1 ]; then _utr_conn="$_utr_conn(${UI_BULLET:-*}) "; else _utr_conn="$_utr_conn(*) "; fi
                else
                    _utr_conn="$_utr_conn( ) "
                fi ;;
        esac
        # MEASURED plain, PRINTED possibly dim: a disabled row's name carries
        # colour escapes, and ${#...} would count those bytes as width and pad
        # the row short by exactly the length of the escape sequence.
        _utr_plain="$_utr_conn$_utr_label"
        # Too narrow for an add-on's "name (id)": the id the commands take,
        # rather than a name cut short (twin of the Textual table's rule).
        if [ "${#_utr_plain}" -gt "$UI_TABLE_NAME_W" ]; then
            case "$_utr_label" in
                *' ('*')')
                    _utr_short="${_utr_label##* (}"; _utr_short="${_utr_short%)}"
                    case "$_utr_short" in
                        ''|*[!a-z0-9_-]*) ;;
                        *) _utr_plain="$_utr_conn$_utr_short" ;;
                    esac ;;
            esac
        fi
        # A row that spans into an empty second column (UI_TABLE_SPAN_EMPTY).
        _utr_room="$UI_TABLE_NAME_W"
        _utr_span=0
        if [ "${UI_TABLE_SPAN_EMPTY:-0}" = 1 ] && [ "$UI_TABLE_COL2_W" -gt 0 ] && \
           [ "$UI_TABLE_COL3_W" -eq 0 ] && [ -z "${_utr_c2// /}" ]; then
            _utr_span=1
            _utr_room=$(( UI_TABLE_NAME_W + _UI_TABLE_SEP_W + UI_TABLE_COL2_W ))
        fi
        # "..." without fancy output, never a byte an ASCII reader shows as junk.
        if [ "${#_utr_plain}" -gt "$_utr_room" ]; then
            if [ "${UI_FANCY:-0}" = 1 ]; then
                _utr_plain="${_utr_plain:0:$(( _utr_room - 1 ))}…"
            else
                _utr_plain="${_utr_plain:0:$(( _utr_room > 3 ? _utr_room - 3 : 1 ))}..."
            fi
        fi
        _utr_namelen=${#_utr_plain}
        if [ "$_utr_state" = "disabled" ]; then
            _utr_name="${UI_DIM:-}${_utr_plain}${UI_RESET:-}"
        else
            _utr_name="$_utr_plain"
        fi
        _ui_table_cell "$_utr_state" "${_utr_pct:-0}" "${_utr_ceil:-0}" \
            "${_utr_secs:-0}" "${_utr_t0:-0}" "$_utr_phase" "$_utr_final" "$_utr_now"
        _utr_used=$(( 1 + _utr_boxlen + 1 + UI_TABLE_NAME_W + _utr_statsep_w + UI_TABLE_CELL_LEN ))
        # Clamped, never trusted. A negative length is a bash ERROR ("substring
        # expression < 0") printed straight into the frame, and the row then goes
        # out unpadded -- so a width miscalculation would show up as garbage on
        # screen instead of a border a column out of line.
        _utr_npad=$(( _utr_room - _utr_namelen )); [ "$_utr_npad" -ge 0 ] || _utr_npad=0
        # The optional cells, dim so the eye still lands on the name and the
        # status. Truncated to their own column, never measured with
        # _ui_visible_len: every string here is one this file assembled, so its
        # width is arithmetic rather than a sed per cell per frame.
        _utr_mid=""
        if [ "$_utr_span" = 1 ]; then
            # Its name already filled the second column's room.
            _utr_used=$(( _utr_used + UI_TABLE_COL2_W + _UI_TABLE_SEP_W ))
        elif [ "$UI_TABLE_COL2_W" -gt 0 ]; then
            _utr_v2="$_utr_c2"
            if [ "${#_utr_v2}" -gt "$UI_TABLE_COL2_W" ]; then
                if [ "${UI_FANCY:-0}" = 1 ]; then
                    _utr_v2="${_utr_v2:0:$(( UI_TABLE_COL2_W - 1 ))}…"
                else
                    _utr_v2="${_utr_v2:0:$(( UI_TABLE_COL2_W > 3 ? UI_TABLE_COL2_W - 3 : 1 ))}..."
                fi
            fi
            _utr_mid="$_utr_mid${_UI_TABLE_SEP}${UI_DIM:-}${_utr_v2}${UI_RESET:-}${_UI_TABLE_SP:0:$(( UI_TABLE_COL2_W - ${#_utr_v2} ))}"
            _utr_used=$(( _utr_used + UI_TABLE_COL2_W + _UI_TABLE_SEP_W ))
        fi
        # The Description is never truncated. It wraps to as many lines as it
        # needs; the first sits on the row, the rest follow underneath with
        # every other cell blank, so the column stays a column. An About is
        # written for a repository page, and an ellipsis throws away the half
        # that says what the tool is for.
        _utr_wrapn=0
        if [ "$UI_TABLE_COL3_W" -gt 0 ]; then
            _ui_wrap "$_utr_c3" "$UI_TABLE_COL3_W"
            _utr_wrapn="$_UI_WRAP_N"
            _utr_v3=""
            [ "$_utr_wrapn" -gt 0 ] && _utr_v3="${_UI_WRAP[0]}"
            _utr_mid="$_utr_mid${_UI_TABLE_SEP}${UI_DIM:-}${_utr_v3}${UI_RESET:-}${_UI_TABLE_SP:0:$(( UI_TABLE_COL3_W - ${#_utr_v3} ))}"
            _utr_used=$(( _utr_used + UI_TABLE_COL3_W + _UI_TABLE_SEP_W ))
        fi
        _utr_rpad=$(( _utr_inner - _utr_used )); [ "$_utr_rpad" -ge 0 ] || _utr_rpad=0
        _utr_activity=""
        _utr_has_activity=0
        case "$_utr_acts" in
            *"
$_utr_i|"*)
                _utr_activity="${_utr_acts#*
$_utr_i|}"
                _utr_activity="${_utr_activity%%
*}"
                _utr_has_activity=1 ;;
        esac
        if [ "$_utr_has_activity" = 1 ]; then
            _utr_activity_left=$(( 5 + UI_TABLE_NAME_W + _utr_statsep_w ))
            [ "$UI_TABLE_COL2_W" -gt 0 ] && _utr_activity_left=$(( _utr_activity_left + _UI_TABLE_SEP_W + UI_TABLE_COL2_W ))
            [ "$UI_TABLE_COL3_W" -gt 0 ] && _utr_activity_left=$(( _utr_activity_left + _UI_TABLE_SEP_W + UI_TABLE_COL3_W ))
            _utr_activity_width=$(( _utr_inner - _utr_activity_left ))
            [ "$_utr_activity_width" -ge 0 ] || _utr_activity_width=0
            _utr_activity_text="${_utr_activity:0:$_utr_activity_width}"
            _utr_activity_pad=$(( _utr_activity_width - ${#_utr_activity_text} ))
            _utr_f="$_utr_f  ${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}${_UI_TABLE_SP:0:$_utr_activity_left}${UI_DIM:-}${_utr_activity_text}${UI_RESET:-}${_UI_TABLE_SP:0:$_utr_activity_pad}${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}
"
            _utr_lines=$(( _utr_lines + 1 ))
        fi
        _UI_TABLE_AT[$_utr_i]="$_utr_lines"
        _utr_f="$_utr_f  ${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}${_utr_ptr}${_utr_box} ${_utr_name}${_UI_TABLE_SP:0:$_utr_npad}${_utr_mid}${_utr_statsep}${UI_TABLE_CELL}${_UI_TABLE_SP:0:$_utr_rpad}${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}
"
        _utr_lines=$(( _utr_lines + 1 ))
        # The rest of a wrapped description. Only the Description cell carries
        # anything: the checkbox, the name and the version belong to the row
        # above, and repeating them would read as more rows than there are.
        #
        # These lines make the frame taller than one line per row, which the
        # redraw can afford because the height is still the SAME on every
        # redraw: an About and the column it wraps to are both fixed for the
        # life of the menu, so a row's height cannot change under it. That is
        # exactly what the phase sub-line could not promise -- it appeared and
        # vanished as a row started and stopped running, which is why it needed
        # a reserved blank line and why it is gone.
        _utr_wi=1
        while [ "$_utr_wi" -lt "$_utr_wrapn" ]; do
            _utr_wl="${_UI_WRAP[$_utr_wi]}"
            # The TREE SPINE carries down the continuation lines. Without it the
            # connector column goes blank for as long as a description wraps, and
            # the line joining the add-ons snaps in half -- the same menu draws
            # an unbroken spine while it installs, where every row is one line,
            # so a description must not be what breaks it. Only a tee continues:
            # after the corner the tree has ended and a spine below it would
            # point at nothing. Built cell by cell and MEASURED as it goes, so
            # the width is arithmetic rather than a count of escape bytes.
            # Rows one level deeper carry their parent's spine as well as their
            # own (see _utr_spine above); every glyph in it is one column.
            _utr_wsp=$(( UI_TABLE_NAME_W - ${#_utr_spine} ))
            [ "$_utr_wsp" -ge 0 ] || _utr_wsp=0
            _utr_wleft="     ${_utr_spine}${_UI_TABLE_SP:0:$_utr_wsp}"
            _utr_wlen=$(( 5 + UI_TABLE_NAME_W ))
            if [ "$UI_TABLE_COL2_W" -gt 0 ]; then
                _utr_wleft="${_utr_wleft}${_UI_TABLE_SEP}${_UI_TABLE_SP:0:$UI_TABLE_COL2_W}"
                _utr_wlen=$(( _utr_wlen + _UI_TABLE_SEP_W + UI_TABLE_COL2_W ))
            fi
            _utr_wlen=$(( _utr_wlen + _UI_TABLE_SEP_W + UI_TABLE_COL3_W + _utr_statsep_w ))
            _utr_wpad=$(( _utr_inner - _utr_wlen ))
            [ "$_utr_wpad" -ge 0 ] || _utr_wpad=0
            _utr_f="$_utr_f  ${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}${_utr_wleft}${_UI_TABLE_SEP}${UI_DIM:-}${_utr_wl}${UI_RESET:-}${_UI_TABLE_SP:0:$(( UI_TABLE_COL3_W - ${#_utr_wl} ))}${_utr_statsep}${_UI_TABLE_SP:0:$_utr_wpad}${UI_ACCENT:-}${UI_VB:-|}${UI_RESET:-}
"
            _utr_lines=$(( _utr_lines + 1 ))
            _utr_wi=$(( _utr_wi + 1 ))
        done
    done <<< "$_UI_TABLE_ROWS"
    _UI_TABLE_AT[$(( _utr_i + 1 ))]="$_utr_lines"
    # The frame is still ONE height in every state, and now structurally so
    # rather than by arrangement: data rows stay one line, with one reserved
    # activity line shared by the add-ons. That property is what the
    # redraw depends on -- a frame that grows by a line pushes the terminal to
    # scroll, and once the screen has scrolled a cursor-up by the frame height
    # no longer lands at the frame's top. Every redraw after that is off by one
    # and the error accumulates, which is what left four lines of an old frame
    # stranded above the new one near the bottom of a screen.
    _utr_f="$_utr_f  ${UI_ACCENT:-}${UI_BL:-+}${_UI_TABLE_HR:0:$_utr_inner}${UI_BR:-+}${UI_RESET:-}"
    UI_TABLE_FRAME="$_utr_f"
    UI_TABLE_LINES=$(( _utr_lines + 1 ))
    # Reported so a redraw can tell whether the geometry moved. Same height and
    # same width means the frame can be overwritten in place; anything else has
    # old content to erase first.
    UI_TABLE_INNER="$_utr_inner"
    return 0
}

# ui_table_render <state-file> <cursor> — the frame, printed.
ui_table_render() {
    ui_table_frame "$1" "$2"
    printf '%s\n' "$UI_TABLE_FRAME"
    return 0
}

# ui_table_redraw <state-file> <cursor> — replace the frame already on screen
# with a new one, in ONE write. Clearing first and drawing after is what a
# reader sees as a flicker.
ui_table_redraw() {
    _utd_prev="${UI_TABLE_LINES:-0}"
    case "$_utd_prev" in ''|*[!0-9]*) _utd_prev=0 ;; esac
    ui_table_frame "$1" "$2"
    # The \r is not decoration. Cursor-up PRESERVES the column, so a cursor left
    # mid-row by anything that printed without a newline -- a spinner frame, a
    # progress line -- makes the whole frame draw from that column, and \033[0J
    # clears only from there rightwards. What is left on screen is the first N
    # columns of the old frame with a new one starting inside it: several top
    # borders side by side on one line, at different widths.
    if [ "$_utd_prev" -gt 0 ]; then
        # Overwritten in place, NOT cleared and redrawn. \033[0J erases from the
        # cursor to the end of the screen, and it lands before the new frame
        # does -- so there is a real instant with nothing there, which is the
        # flicker a reader sees as "something, empty, something". Every line is
        # already padded to the full box width, so when the geometry has not
        # moved an overwrite cannot leave anything stale behind. Redrawing FASTER
        # would only show that gap more often; not clearing removes it.
        if [ "$_utd_prev" = "$UI_TABLE_LINES" ] && \
           [ "${_UI_TABLE_PREV_INNER:-}" = "$UI_TABLE_INNER" ]; then
            printf '\r\033[%dA%s\n\033[K' "$_utd_prev" "$UI_TABLE_FRAME"
        else
            # The geometry moved -- a resize, or the first frame after the
            # selection menu. Now there IS old content to erase.
            printf '\r\033[%dA\033[0J%s\n\033[K' "$_utd_prev" "$UI_TABLE_FRAME"
        fi
    else
        printf '\r%s\n\033[K' "$UI_TABLE_FRAME"
    fi
    _UI_TABLE_PREV_INNER="$UI_TABLE_INNER"
    return 0
}


# ui_table_set <state-file> <row> <state> [pct] [ceiling] [secs] [phase] [final]
# — one row has changed. Rewrites the whole file because a row is a line and
# there is no seeking in a text file; it is six lines, once per stage.
ui_table_set() {
    _uts_f="$1"; _uts_row="$2"; _uts_state="$3"
    _uts_pct="${4:-}"; _uts_ceil="${5:-}"; _uts_secs="${6:-}"
    _uts_phase="${7:-}"; _uts_final="${8:-}"
    _uts_t0=""
    [ "$_uts_state" = "running" ] && _uts_t0="$(date +%s 2>/dev/null || echo 0)"
    case "$_uts_state" in
        running) _ui_progress_log "$_uts_pct" "$_uts_phase" ;;
        done) _ui_progress_log 100 "$_uts_final" ;;
    esac
    _uts_tmp="$_uts_f.new"
    _uts_i=0
    while IFS='|' read -r _u1 _u2 _u3 _u4 _u5 _u6 _u7 _u8 _u9 _u10 _u11 _u12; do
        [ -n "$_u1" ] || continue
        _uts_i=$(( _uts_i + 1 ))
        if [ "$_uts_i" = "$_uts_row" ]; then
            # A row that was already running keeps its clock: a new PHASE inside
            # the same job must not restart the elapsed count the reader is
            # watching. Only entering "running" starts one.
            [ "$_u4" = "running" ] && [ "$_uts_state" = "running" ] && _uts_t0="$_u8"
            printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$_u1" "$_u2" "$_u3" \
                "$_uts_state" "$_uts_pct" "$_uts_ceil" "$_uts_secs" "$_uts_t0" \
                "$_uts_phase" "$_uts_final" "$_u11" "$_u12"
        else
            printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$_u1" "$_u2" "$_u3" "$_u4" \
                "$_u5" "$_u6" "$_u7" "$_u8" "$_u9" "$_u10" "$_u11" "$_u12"
        fi
    done < "$_uts_f" > "$_uts_tmp"
    mv -f "$_uts_tmp" "$_uts_f"
}

# ui_table_tick <state-file> <csv-of-selected-rows> — mark which rows are ticked.
ui_table_tick() {
    _utt_tmp="$1.new"
    _utt_i=0
    while IFS='|' read -r _u1 _u2 _u3 _u4 _u5 _u6 _u7 _u8 _u9 _u10 _u11 _u12; do
        [ -n "$_u1" ] || continue
        _utt_i=$(( _utt_i + 1 ))
        case ",$2," in *",$_utt_i,"*) _u3=1 ;; *) _u3=0 ;; esac
        # A disabled row can never carry a tick, whoever asked. Select All spans
        # a range that may contain one, and the defaults are built by the caller
        # — this is the one place both of those pass through.
        [ "$_u4" = "disabled" ] && _u3=0
        printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$_u1" "$_u2" "$_u3" "$_u4" \
            "$_u5" "$_u6" "$_u7" "$_u8" "$_u9" "$_u10" "$_u11" "$_u12"
    done < "$1" > "$_utt_tmp"
    mv -f "$_utt_tmp" "$1"
}

# ui_table_disable <state-file> <row> <note> — that row can be read but never
# picked: drawn dim with no checkbox and the note reading on from the label
# ("Cursor · not installed"), skipped by the cursor, by Space and by Select All.
#
# It exists so a menu can show the WHOLE set of options and say why the ones it
# cannot offer are missing. The MCP client list is the case: a list that quietly
# omitted the clients this machine does not have would read as "the kit supports
# four clients", and the reader has no way to tell a short list from a filtered
# one. The note is the answer to the question the row raises.
ui_table_disable() {
    _utx_f="$1"; _utx_row="$2"; _utx_note="$3"
    _utx_tmp="$_utx_f.new"
    _utx_i=0
    while IFS='|' read -r _u1 _u2 _u3 _u4 _u5 _u6 _u7 _u8 _u9 _u10 _u11 _u12; do
        [ -n "$_u1" ] || continue
        _utx_i=$(( _utx_i + 1 ))
        if [ "$_utx_i" = "$_utx_row" ]; then
            # The note goes in the FINAL field: it is what this row has to say
            # for itself, which is exactly what that field is for.
            printf '%s|%s|0|disabled|%s|%s|%s|%s|%s|%s\n' "$_u1" "$_u2" \
                "$_u5" "$_u6" "$_u7" "$_u8" "$_u9" "$_utx_note"
        else
            printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$_u1" "$_u2" "$_u3" "$_u4" \
                "$_u5" "$_u6" "$_u7" "$_u8" "$_u9" "$_u10" "$_u11" "$_u12"
        fi
    done < "$_utx_f" > "$_utx_tmp"
    mv -f "$_utx_tmp" "$_utx_f"
}

# ui_table_begin <state-file> — animate the table in place. Returns 1 when it
# did not start (no terminal, no colour), which is the caller's cue to narrate
# in plain lines instead. Runs in the UI layer's single animation slot, so the
# installer's EXIT trap stops it and restores the cursor.
ui_table_begin() {
    [ "${UI_FANCY:-0}" = 1 ] || return 1
    [ -t 1 ] || return 1
    # ONE animation at a time. ui_spin_begin takes a nesting reference when
    # something is already animating; this did not, so a step spinner that was
    # still running had its pid overwritten here and became an orphan -- and an
    # orphaned spinner keeps printing "\r  <glyph> <label> (Ns)\033[K" forever,
    # leaving the cursor mid-row for the frame that follows. The table REPLACES
    # the step's narration, so the spinner is stopped rather than refused.
    # Set-ExakitTable's twin has always guarded this.
    if [ -n "${_UI_SPIN_PID:-}" ]; then
        _UI_SPIN_NESTED=0
        _ui_step_stop_spinner
    fi
    printf '\033[?25l'
    # Keys typed while it animates move no line and are not kept (_ui_input_hold).
    _ui_input_hold
    # How many lines are ALREADY on screen. The selection phase leaves its table
    # drawn, and the first frame has to overwrite it rather than print a second
    # one underneath.
    _utb_prev="${UI_TABLE_LINES:-0}"
    case "$_utb_prev" in ''|*[!0-9]*) _utb_prev=0 ;; esac
    rm -f "$1.stop"
    _utb_parent=$$
    (
        exec 2>/dev/null    # stopped by SIGTERM: see ui_spin_begin
        UI_TABLE_LINES="$_utb_prev"
        while :; do
            # Gone with the shell that started it (see ui_spin_begin).
            kill -0 "$_utb_parent" 2>/dev/null || exit 0
            # ONE frame, ONE write. Rendering straight to the terminal meant a
            # kill could land between two of a frame's rows: the cursor was then
            # part-way through a table nobody had finished, and the next thing to
            # move the cursor up by a frame height landed INSIDE the frame before
            # it and cleared from there — which left the top of a table stranded
            # on screen with the final one printed under it. Built as a string
            # first, the cursor is only ever at a frame boundary.
            ui_table_redraw "$1" 0
            # The parent cannot see a variable set in here, and it needs the
            # height to redraw the finished table over this one.
            printf '%s\n' "$UI_TABLE_LINES" > "$1.lines"
            # Asked to stop: finish the frame that is on screen and go, so the
            # parent inherits a cursor sitting at a frame boundary.
            [ -f "$1.stop" ] && exit 0
            sleep 0.2
        done
    ) &
    _UI_SPIN_PID=$!
    _UI_SPIN_OWNER="$$.${BASH_SUBSHELL:-0}"
    # Who to stop if this shell goes down without calling ui_table_end. The CLI
    # sets no EXIT trap and die() exits where it stands, so without this the
    # animator outlives the command: an orphan whose next frame moves the cursor
    # up and clears, which ERASES the message that was just printed and repaints
    # the half-finished table over it. That is what "data-load has issues, with
    # no error shown" looks like from the outside.
    _UI_TABLE_ACTIVE="$1"
    _UI_LINE_BUSY=1
    # The traps that stood before run after the abort (_ui_interrupted), so
    # their owner can say what was cancelled; ui_table_end puts them back.
    _UI_TABLE_PREV_INT="$(trap -p INT)"; _UI_TABLE_PREV_TERM="$(trap -p TERM)"
    trap 'ui_table_abort; _ui_interrupted INT _UI_TABLE_PREV' INT
    trap 'ui_table_abort; _ui_interrupted TERM _UI_TABLE_PREV' TERM
    _UI_TABLE_TRAPPED=1
    [ -n "$(trap -p EXIT)" ] || trap 'ui_table_abort' EXIT
    # Out of the job table right away, or bash ANNOUNCES the kill: killing a
    # tracked background job prints "line N: 12345 Terminated: 15 ( ... )" —
    # several lines of the loop's own source — straight into the middle of the
    # frame it was drawing. Every redraw here was already correct; that message
    # was the thing wrecking the screen, and it comes from the shell, not from
    # anything this file printed. dash_server_validate disowns its probe server
    # for exactly the same reason.
    disown 2>/dev/null || true
    return 0
}

# ui_table_end <state-file> — stop animating and leave the FINAL table on
# screen. The animator can be killed part-way through a frame, so the last thing
# drawn is redrawn deliberately rather than trusted.
ui_table_end() {
    _UI_TABLE_ACTIVE=''
    _UI_LINE_BUSY=''
    if [ "${_UI_TABLE_TRAPPED:-0}" = 1 ]; then
        _UI_TABLE_TRAPPED=0
        if [ -n "${_UI_TABLE_PREV_INT:-}" ]; then eval "$_UI_TABLE_PREV_INT"; else trap - INT; fi
        if [ -n "${_UI_TABLE_PREV_TERM:-}" ]; then eval "$_UI_TABLE_PREV_TERM"; else trap - TERM; fi
    fi
# Set while a table owns the terminal, and DELIBERATELY survives ui_table_detach:
# it is the one signal a subshell can still read to know it must not start an
# animation of its own. _UI_SPIN_PID cannot serve that purpose, because detach
# has to clear it (see ui_table_detach).
_UI_LINE_BUSY=''
    [ -n "${_UI_SPIN_PID:-}" ] || { _ui_input_release; return 0; }
    # ASKED to stop, not shot. The animator finishes the frame it is drawing and
    # exits, which is the only way the cursor is guaranteed to be at a frame
    # boundary when this function starts counting lines. A kill is still the
    # backstop for an animator that has somehow wedged.
    : > "$1.stop"
    _ute_wait=0
    while [ "$_ute_wait" -lt 15 ] && kill -0 "$_UI_SPIN_PID" 2>/dev/null; do
        sleep 0.1
        _ute_wait=$(( _ute_wait + 1 ))
    done
    kill "$_UI_SPIN_PID" 2>/dev/null
    wait "$_UI_SPIN_PID" 2>/dev/null
    _UI_SPIN_PID=''
    _UI_SPIN_OWNER=''
    _UI_SPIN_NESTED=0
    printf '\033[?25h'
    _ui_input_release
    _ute_lines="$(cat "$1.lines" 2>/dev/null || echo '')"
    case "$_ute_lines" in ''|*[!0-9]*) _ute_lines="${UI_TABLE_LINES:-0}" ;; esac
    case "$_ute_lines" in ''|*[!0-9]*) _ute_lines=0 ;; esac
    UI_TABLE_LINES="$_ute_lines"
    ui_table_redraw "$1" 0
    rm -f "$1.lines" "$1.stop"
    return 0
}

# ui_table_abort — stop a live table from anywhere that is not ui_table_end: a
# die(), a trap, a Ctrl-C. Leaves the FINAL frame on screen, so whatever is said
# next is said below a table instead of on top of one, and gives the cursor back.
# Safe to call when nothing is animating.
ui_table_abort() {
    [ -n "${_UI_TABLE_ACTIVE:-}" ] || return 0
    _uta_state="$_UI_TABLE_ACTIVE"
    _UI_TABLE_ACTIVE=''
    ui_table_end "$_uta_state"
    ui_restore_cursor
    return 0
}

# ui_table_detach — call this FIRST inside a subshell that does work while a
# table is animating. A subshell inherits both the animator's pid and the
# active-table handle, and bash never changes $$ in a subshell, so no guard can
# tell parent from child by pid. Without this, a die() inside the subshell would
# stop the PARENT's animation on its way out and every remaining row would load
# with a frozen table. Dropping the handles makes ui_animation_stop and
# ui_spin_end no-ops in here; row updates are unaffected because they travel
# through the state FILE, which is shared on purpose.
ui_table_detach() {
    _UI_TABLE_ACTIVE=''
    # The terminal's settings belong to the parent, which restores them when its
    # table ends; a subshell restoring them on its way out would echo keys under
    # the table that is still animating.
    _UI_STTY_SAVED=''
    _UI_STTY_MODE=''
    _UI_SPIN_PID=''
    _UI_SPIN_NESTED=0
    _UI_SPIN_OWNER=''
    # _UI_LINE_BUSY is NOT cleared. Dropping the pid is what stops this subshell
    # from ending the parent's animation -- but the pid is also the only thing
    # ui_spin_begin and ui_progress_begin looked at, so clearing it used to let
    # this subshell START one instead. The table is still on screen and still
    # being repainted by the parent; this flag is what says so.
    return 0
}

# ui_animation_stop — stop whatever this shell is animating, table or spinner,
# before printing something the reader must not lose. die() calls this first for
# exactly that reason. A step's hold outlives it (MAC-06): a step that goes on
# after a warning (one AI client's MCP entry not written) still holds the keys,
# and only the end of the run gives the terminal back (_ui_input_release_all,
# from the EXIT trap). A hold the table or the bar took ends with it.
ui_animation_stop() {
    if [ -n "${_UI_TABLE_ACTIVE:-}" ]; then
        # ui_table_abort, less its ui_restore_cursor, which ends every hold.
        _uas_state="$_UI_TABLE_ACTIVE"
        _UI_TABLE_ACTIVE=''
        ui_table_end "$_uas_state"
    else
        ui_spin_end 2>/dev/null || true
    fi
    ui_mouse_off
    [ "$UI_FANCY" = 1 ] && printf '\033[?25h'
    if [ "${_UI_STEP_HELD:-0}" = 1 ]; then
        _ui_input_release
    else
        _ui_input_release_all
    fi
    return 0
}

# ui_table_menu <state-file> — the SELECTION phase of the same table: ticks are
# toggled in the rows the progress will later fill in, so the reader never has
# to map one screen onto another. Sets EXAKIT_TABLE_SELECTION to a csv of row
# numbers, or "none".
#
# The key handling is ui_checkbox_menu's, deliberately: same keys, same hint,
# same group and exclusive semantics, so there is one thing to learn.
#
# UI_TABLE_MENU_ONSCREEN (optional, cleared on use): how many lines of this
# table — frame plus anything printed under it — are ALREADY on screen, so a
# re-ask overwrites them instead of drawing a second table below them. The MCP
# step sets it when an unconfirmed "Skip" sends the reader back to the menu.
#
# UI_TABLE_MENU_START (optional, cleared on use): the row the cursor starts on.
# Left unset it is row 2, past a "Select All" row; a table with no such row
# (exakit connect's) starts on row 1. A row nobody can pick still moves it on.
# ⇄ twin: Invoke-ExakitTableMenu -StartRow.
# UI_TABLE_HELP (optional): a function the ? key calls with the cursor's row,
# to show that row's guide (exakit connect: the connector's). The hint then
# says "? guide". Unset, ? does nothing. ⇄ twin: Invoke-ExakitTableMenu -Help.
# UI_TABLE_MENU_LIVE (optional): a function called before each frame, true
# while something behind the menu still changes the table's rows (the
# install's own add-ons installing while the rest are asked about). Then the
# menu redraws every second while no key comes, so their bars move.
# ⇄ twin: Invoke-ExakitTableMenu -Live.
# UI_TABLE_AUTO=1: nobody is asked. The table is drawn once with its defaults
# ticked, they are the answer, and it counts as confirmed - the caller was told
# to do exactly this (`exakit persona add`). No key is read; ui_table_begin then
# turns the same frame into the progress display.
ui_table_menu() {
    _utm_f="$1"
    _utm_n=0
    # A MENU REPLACES the narration above it, the same as ui_table_begin: a
    # spinner still animating here prefixes every row of the menu with a frame
    # and keeps going while it waits for a key (the install's add-on offer
    # starts one for the seconds before its table is up, and on a re-run with
    # nothing to auto-install nothing else stopped it). Stopped, nesting zeroed,
    # before the first row is drawn. UI_TABLE_MENU_SPIN=1 (cleared on use): the
    # caller's spinner runs on while the frame is built and stops right before
    # it is drawn - exakit connect's wait, said until its menu is there.
    # Twin of the same block in Invoke-ExakitTableMenu.
    _utm_spin_off() {
        [ -n "${_UI_SPIN_PID:-}" ] || return 0
        _UI_SPIN_NESTED=0
        _ui_step_stop_spinner
    }
    [ "${UI_TABLE_MENU_SPIN:-0}" = 1 ] || _utm_spin_off
    UI_TABLE_MENU_SPIN=""
    # Which rows can be ticked at all. A disabled row is drawn but never
    # selectable: the cursor steps over it, Space ignores it, and Select All
    # leaves it alone — that last one through _UI_CHECKBOX_SELECTABLE, which the
    # group helpers already consult, so there is no second rule to keep in step.
    _utm_dis=""
    _UI_CHECKBOX_SELECTABLE=""
    while IFS='|' read -r _u1 _u2 _u3 _u4 _urest; do
        [ -n "$_u1" ] || continue
        _utm_n=$(( _utm_n + 1 ))
        if [ "$_u4" = "disabled" ] || case "${UI_TABLE_NOBOX:- }" in *" $_utm_n "*) true ;; *) false ;; esac; then
            _utm_dis="$_utm_dis $_utm_n"
        else
            _UI_CHECKBOX_SELECTABLE="${_UI_CHECKBOX_SELECTABLE:+$_UI_CHECKBOX_SELECTABLE }$_utm_n"
        fi
    done < "$_utm_f"
    _utm_pickable() { # _utm_pickable <row>
        case " $_utm_dis " in *" $1 "*) return 1 ;; esac
        # A row a closed "collapse" group hides cannot be reached either.
        case "$_UI_TREE_HIDDEN" in *" $1 "*) return 1 ;; esac
        return 0
    }
    # The tree modes (collapse, one): which rows are radio buttons, which a
    # closed group hides. Empty sets for every other table.
    _ui_checkbox_tree_begin "${EXAKIT_TABLE_GROUP:-}"
    _ui_checkbox_tree_refresh "${EXAKIT_TABLE_DEFAULTS:-}"
    _utm_move() { # _utm_move <dir:+1|-1> — move the cursor, stepping over disabled rows
        _utm_tries=0
        while [ "$_utm_tries" -lt "$_utm_n" ]; do
            _utm_cur=$(( _utm_cur + $1 ))
            [ "$_utm_cur" -lt 1 ] && _utm_cur="$_utm_n"
            [ "$_utm_cur" -gt "$_utm_n" ] && _utm_cur=1
            _utm_pickable "$_utm_cur" && return 0
            _utm_tries=$(( _utm_tries + 1 ))
        done
        return 0
    }
    # Row 2 as before — past the group row — but never a row that cannot be
    # picked, or the first Space would land on one.
    _utm_cur=1
    _utm_start="${UI_TABLE_MENU_START:-}"
    UI_TABLE_MENU_START=""
    case "$_utm_start" in
        ''|*[!0-9]*) [ "$_utm_n" -ge 2 ] && _utm_move 1 ;;
        *) [ "$_utm_start" -ge 1 ] && [ "$_utm_start" -le "$_utm_n" ] && _utm_cur="$_utm_start" ;;
    esac
    _utm_pickable "$_utm_cur" || _utm_move 1
    _utm_sel="$EXAKIT_TABLE_DEFAULTS"
    # CONFIRMED means a human pressed Enter on this table - nothing else. The
    # defaults standing on a machine with no usable terminal is the right
    # answer for the data-load and MCP-client menus, whose callers documented
    # exactly that; a caller about to INSTALL things must be able to tell the
    # two apart, because "Enter alone installs what is on offer" is only a safe
    # posture while there is an Enter. See exakit_marketplace_menu.
    EXAKIT_TABLE_CONFIRMED=0
    if [ "${UI_TABLE_AUTO:-0}" = 1 ]; then
        _utm_spin_off
        ui_table_tick "$_utm_f" "$_utm_sel"
        ui_table_render "$_utm_f" 0
        EXAKIT_TABLE_SELECTION="${_utm_sel:-none}"
        EXAKIT_TABLE_CONFIRMED=1
        _UI_CHECKBOX_SELECTABLE=""
        _ui_checkbox_tree_end
        return 0
    fi
    _utm_tty="$(_exakit_prompt_tty)"
    if [ -z "$_utm_tty" ] || [ "${UI_FANCY:-0}" != 1 ]; then
        # No terminal: the defaults stand, and the table is printed once so a
        # log still shows what was chosen.
        _utm_spin_off
        ui_table_tick "$_utm_f" "$_utm_sel"
        ui_table_render "$_utm_f" 0
        EXAKIT_TABLE_SELECTION="${_utm_sel:-none}"
        _UI_CHECKBOX_SELECTABLE=""
        _ui_checkbox_tree_end
        return 0
    fi
    _utm_first=1
    _utm_note=""
    # Ctrl-C here gives the terminal back first (_ui_interrupted).
    _UI_MENU_PREV_INT="$(trap -p INT)"; _UI_MENU_PREV_TERM="$(trap -p TERM)"
    trap '_ui_interrupted INT _UI_MENU_PREV' INT
    trap '_ui_interrupted TERM _UI_MENU_PREV' TERM
    # Only keys pressed once the table is up answer it (_ui_input_drain).
    _ui_input_drain
    _ui_input_menu_begin
    # A click ticks or unticks the row under it, like Space; Enter still confirms.
    ui_mouse_on
    # Normally nothing of this table is on screen yet; a re-ask says otherwise.
    _utm_drawn="${UI_TABLE_MENU_ONSCREEN:-0}"
    case "$_utm_drawn" in ''|*[!0-9]*) _utm_drawn=0 ;; esac
    UI_TABLE_MENU_ONSCREEN=""
    _utm_live=0
    while :; do
        if [ -n "${UI_TABLE_MENU_LIVE:-}" ]; then
            if "$UI_TABLE_MENU_LIVE"; then _utm_live=1; else _utm_live=0; fi
        fi
        ui_table_tick "$_utm_f" "$_utm_sel"
        # Built first, then clear and draw in ONE write. The old order — clear,
        # then spend a fifth of a second assembling — is what flickered: the
        # region was genuinely empty for that whole time.
        ui_table_frame "$_utm_f" "$_utm_cur"
        _utm_open=""
        [ "$_UI_TREE_ON" = 1 ] && _ui_checkbox_tree_collapse_on && _utm_open=" · → to open"
        # A menu with a guide per row (UI_TABLE_HELP) says ? opens it.
        _utm_help=""; [ -n "${UI_TABLE_HELP:-}" ] && _utm_help=" · ? guide"
        _utm_hint="      ${UI_DIM:-}↑/↓ to move · Space to toggle$_utm_open · Enter to confirm$_utm_help${UI_RESET:-}"
        # Enter refused for an open "one" group with nothing picked: said under
        # the hint until the next key.
        _utm_extra=0
        # UI_TABLE_DESC_UNDER=1: the description of the row under the cursor
        # (its field 12) on a line of its own under the hint, for a table too
        # narrow to keep its Description column (the install's add-ons, where
        # a newcomer was asked to pick from bare names). One line, cut to the
        # screen, and drawn even when empty so the menu keeps one height.
        # ⇄ twin: DescUnder in Invoke-ExakitTableMenu (ui.ps1).
        if [ "${UI_TABLE_DESC_UNDER:-0}" = 1 ]; then
            _utm_desc="$(sed -n "${_utm_cur}p" "$_utm_f" 2>/dev/null | cut -d'|' -f12)"
            _utm_dw=$(( ${_UI_TABLE_COLS:-80} - 9 ))
            [ "$_utm_dw" -ge 10 ] || _utm_dw=10
            if [ "${#_utm_desc}" -gt "$_utm_dw" ]; then
                if [ "${UI_FANCY:-0}" = 1 ]; then _utm_desc="${_utm_desc:0:$(( _utm_dw - 1 ))}…"; else _utm_desc="${_utm_desc:0:$(( _utm_dw - 3 ))}..."; fi
            fi
            _utm_hint="$_utm_hint
      ${UI_DIM:-}${_utm_desc}${UI_RESET:-}"
            _utm_extra=1
        fi
        if [ -n "$_utm_note" ]; then
            _utm_hint="$_utm_hint
    ${UI_WARN:-}!${UI_RESET:-} $_utm_note"
            _utm_extra=$(( _utm_extra + 1 )); _utm_note=""
        fi
        _utm_spin_off
        if [ "$_utm_drawn" -gt 0 ]; then
            printf '\033[%dA\033[0J%s\n%s\n' "$_utm_drawn" "$UI_TABLE_FRAME" "$_utm_hint"
        else
            printf '%s\n%s\n' "$UI_TABLE_FRAME" "$_utm_hint"
        fi
        _utm_drawn=$(( UI_TABLE_LINES + 1 + _utm_extra ))
        _utm_first=0
        _ui_cursor_ask
        UI_MENU_KEY_TIMEOUT=""; [ "$_utm_live" = 1 ] && UI_MENU_KEY_TIMEOUT=1
        _ui_menu_key "$_utm_tty"; _utm_krc=$?
        UI_MENU_KEY_TIMEOUT=""
        # No key in the second: redraw, the rows behind the menu have moved.
        [ "$_utm_krc" = 2 ] && continue
        [ "$_utm_krc" = 0 ] || break
        _utm_key="$UI_KEY"
        case "$_utm_key" in
            "")
                # Enter on the exclusive row (Skip) answers Skip, whatever else
                # is ticked: pending rows start ticked, so "move to Skip, press
                # Enter" used to load them anyway.
                if [ -n "${EXAKIT_TABLE_EXCLUSIVE:-}" ] && [ "$_utm_cur" = "$EXAKIT_TABLE_EXCLUSIVE" ]; then
                    _utm_sel="$_utm_cur"
                fi
                if [ "$_UI_TREE_ON" = 1 ]; then
                    _utm_miss="$(_ui_checkbox_tree_missing "$_utm_sel")"
                    if [ -n "$_utm_miss" ]; then
                        _utm_note="Pick one of the options under $(sed -n "${_utm_miss}p" "$_utm_f" | cut -d'|' -f2)."
                        continue
                    fi
                fi
                [ -n "$_utm_sel" ] && { EXAKIT_TABLE_CONFIRMED=1; break; } ;;
            " ")
                # A row that cannot be picked cannot be toggled either. The
                # cursor never rests on one, so this catches only the keypress
                # that arrives before the cursor has moved at all.
                _utm_pickable "$_utm_cur" || continue
                _utm_sel="$(_ui_checkbox_toggle "$_utm_sel" "$_utm_n" "$_utm_cur")"
                _utm_sel="$(_ui_checkbox_apply_group "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_GROUP")"
                _utm_sel="$(_ui_checkbox_apply_exclusive "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_EXCLUSIVE")"
                ;;
            "$(printf '\033')")
                case "$UI_KEY_SEQ" in
                    '[A') _utm_move -1 ;;
                    '[B') _utm_move 1 ;;
                    '[C'|'[D')
                        # → opens a collapse group or steps into it, ← steps
                        # out or closes it; nothing in any other table.
                        [ "$_UI_TREE_ON" = 1 ] || continue
                        _utm_dir=right; [ "$UI_KEY_SEQ" = '[D' ] && _utm_dir=left
                        _utm_act="$(_ui_checkbox_tree_arrow "$_utm_dir" "$_utm_cur" "$_utm_sel")"
                        case "$_utm_act" in
                            toggle)
                                _utm_sel="$(_ui_checkbox_toggle "$_utm_sel" "$_utm_n" "$_utm_cur")"
                                _utm_sel="$(_ui_checkbox_apply_group "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_GROUP")"
                                _utm_sel="$(_ui_checkbox_apply_exclusive "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_EXCLUSIVE")"
                                ;;
                            "move "*) _utm_cur="${_utm_act#move }" ;;
                        esac
                        ;;
                    '[<')
                        [ -n "$UI_CURSOR_ROW" ] || continue
                        _utm_hit="$(_ui_click_row $(( UI_CURSOR_ROW - _utm_drawn )) "$_utm_n" "${_UI_TABLE_AT[@]}")"
                        [ -n "$_utm_hit" ] && _utm_pickable "$_utm_hit" || continue
                        _utm_cur="$_utm_hit"
                        _utm_sel="$(_ui_checkbox_toggle "$_utm_sel" "$_utm_n" "$_utm_cur")"
                        _utm_sel="$(_ui_checkbox_apply_group "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_GROUP")"
                        _utm_sel="$(_ui_checkbox_apply_exclusive "$_utm_sel" "$_utm_cur" "$EXAKIT_TABLE_EXCLUSIVE")"
                        ;;
                esac
                ;;
            k|K) _utm_move -1 ;;
            j|J) _utm_move 1 ;;
            "?")
                # The highlighted row's guide (UI_TABLE_HELP <row>), drawn in
                # the alternate screen: this table comes back as it was, the
                # cursor and the ticks where they were.
                [ -n "${UI_TABLE_HELP:-}" ] && "$UI_TABLE_HELP" "$_utm_cur" ;;
        esac
        if [ "$_UI_TREE_ON" = 1 ]; then
            _ui_checkbox_tree_refresh "$_utm_sel"
            # The cursor's row closed under it: back up to the nearest row shown.
            case "$_UI_TREE_HIDDEN" in *" $_utm_cur "*) _utm_move -1 ;; esac
        fi
    done
    ui_mouse_off
    _ui_input_menu_end
    if [ -n "$_UI_MENU_PREV_INT" ]; then eval "$_UI_MENU_PREV_INT"; else trap - INT; fi
    if [ -n "$_UI_MENU_PREV_TERM" ]; then eval "$_UI_MENU_PREV_TERM"; else trap - TERM; fi
    # Redraw once without the pointer or the hint: the selection is made, and
    # the same table is about to become the progress display.
    ui_table_tick "$_utm_f" "$_utm_sel"
    UI_TABLE_LINES="$_utm_drawn"
    ui_table_redraw "$_utm_f" 0
    EXAKIT_TABLE_SELECTION="${_utm_sel:-none}"
    _UI_CHECKBOX_SELECTABLE=""
    _ui_checkbox_tree_end
    return 0
}

# --- single-choice picker ---------------------------------------------------
# ui_pick_menu <rows-file> [title] [head] — one choice by the arrows and Enter,
# for a menu whose answer is an action, not a set of ticks (ui_table_menu,
# ui_checkbox_menu). One row a line of the file, drawn as given (plain text; a
# ✓ or ✗ in it is coloured) and cut to the terminal, so every row is one line
# and the redraw is exact. With a title the rows sit in a box under it, the
# head (when given) a dim first line nobody can pick; without one they are a
# list under the question the caller printed. UI_PICK is the row chosen
# (1-based), 0 for q, Esc or the end of the input; UI_PICK_START is the row the
# cursor starts on (then cleared) and UI_PICK_HINT the Enter words ("Enter to
# open"). Returns 1, with nothing drawn, without a fancy terminal to ask on:
# the caller prints its plain answer instead. Ctrl-C gives the terminal back
# first (_ui_interrupted). ⇄ twin: Read-ExakitPickMenu in ui.ps1.
ui_pick_menu() {
    _upm_f="$1"; _upm_title="${2:-}"; _upm_head="${3:-}"
    UI_PICK=0
    _upm_start="${UI_PICK_START:-1}"; UI_PICK_START=""
    _upm_enter="${UI_PICK_HINT:-Enter to choose}"
    _upm_tty="$(_exakit_prompt_tty)"
    [ -n "$_upm_tty" ] && [ "${UI_FANCY:-0}" = 1 ] || return 1
    _upm_rows=()
    while IFS= read -r _upm_l || [ -n "$_upm_l" ]; do _upm_rows[${#_upm_rows[@]}]="$_upm_l"; done < "$_upm_f"
    _upm_n=${#_upm_rows[@]}
    [ "$_upm_n" -gt 0 ] || return 1
    case "$_upm_start" in ''|*[!0-9]*) _upm_start=1 ;; esac
    { [ "$_upm_start" -ge 1 ] && [ "$_upm_start" -le "$_upm_n" ]; } || _upm_start=1
    _upm_cur="$_upm_start"
    # Chrome: "  │ ❯ " and " │" in a box, "    ❯ " in a list; one column spare.
    _upm_cols="$(_ui_term_cols)"
    if [ -n "$_upm_title" ]; then _upm_chrome=9; else _upm_chrome=7; fi
    _upm_w=${#_upm_head}
    _upm_i=0
    while [ "$_upm_i" -lt "$_upm_n" ]; do
        _upm_rows[$_upm_i]="$(_ui_fit_row "${_upm_rows[$_upm_i]}" "$_upm_chrome" "$_upm_cols")"
        [ "${#_upm_rows[$_upm_i]}" -gt "$_upm_w" ] && _upm_w=${#_upm_rows[$_upm_i]}
        _upm_i=$(( _upm_i + 1 ))
    done
    [ -n "$_upm_head" ] && _upm_head="$(_ui_fit_row "$_upm_head" "$_upm_chrome" "$_upm_cols")"
    if [ -n "$_upm_title" ]; then
        _upm_t=" $_upm_title "
        _upm_tw=$(( _upm_w + 4 ))
        [ $(( ${#_upm_t} + 1 )) -gt "$_upm_tw" ] && _upm_tw=$(( ${#_upm_t} + 1 ))
        [ "$_upm_tw" -gt $(( _upm_cols - 5 )) ] && _upm_tw=$(( _upm_cols - 5 ))
        _upm_w=$(( _upm_tw - 4 ))
        _upm_fill=$(( _upm_tw - ${#_upm_t} - 1 )); [ "$_upm_fill" -ge 0 ] || _upm_fill=0
        _upm_top="  ${UI_ACCENT}${UI_TL}${UI_HR}${UI_RESET}${UI_BOLD}$_upm_t${UI_RESET}${UI_ACCENT}$(ui_repeat "${UI_HR}" "$_upm_fill")${UI_TR}${UI_RESET}"
        _upm_bot="  ${UI_ACCENT}${UI_BL}$(ui_repeat "${UI_HR}" "$_upm_tw")${UI_BR}${UI_RESET}"
    fi
    # Taller than the terminal, the rows scroll in a window that follows the
    # cursor: a redraw cannot climb above the top of the screen.
    set -- $(stty size < /dev/tty 2>/dev/null || true)
    _upm_tall="${LINES:-${1:-24}}"; case "$_upm_tall" in ''|*[!0-9]*|0) _upm_tall=24 ;; esac
    _upm_view=$(( _upm_tall - 8 )); [ "$_upm_view" -ge 5 ] || _upm_view=5
    [ "$_upm_view" -gt "$_upm_n" ] && _upm_view="$_upm_n"
    _upm_off=0
    _UI_MENU_PREV_INT="$(trap -p INT)"; _UI_MENU_PREV_TERM="$(trap -p TERM)"
    trap '_ui_interrupted INT _UI_MENU_PREV' INT
    trap '_ui_interrupted TERM _UI_MENU_PREV' TERM
    _upm_drawn=0
    # Only keys pressed once the menu is up answer it (_ui_input_drain).
    _ui_input_drain
    _ui_input_menu_begin
    while :; do
        _upm_frame=""; _upm_lines=0
        if [ -n "$_upm_title" ]; then
            _upm_frame="$_upm_top"$'\n'; _upm_lines=1
            if [ -n "$_upm_head" ]; then
                _upm_frame="$_upm_frame  ${UI_ACCENT}${UI_VB}${UI_RESET}   ${UI_DIM}$_upm_head$(ui_repeat ' ' $(( _upm_w - ${#_upm_head} )))${UI_RESET} ${UI_ACCENT}${UI_VB}${UI_RESET}"$'\n'
                _upm_lines=$(( _upm_lines + 1 ))
            fi
        fi
        [ "$_upm_cur" -le "$_upm_off" ] && _upm_off=$(( _upm_cur - 1 ))
        [ "$_upm_cur" -gt $(( _upm_off + _upm_view )) ] && _upm_off=$(( _upm_cur - _upm_view ))
        _upm_i="$_upm_off"
        while [ "$_upm_i" -lt $(( _upm_off + _upm_view )) ]; do
            _upm_r="${_upm_rows[$_upm_i]}"
            _upm_pad="$(ui_repeat ' ' $(( _upm_w - ${#_upm_r} )))"
            _upm_r="${_upm_r//✓/${UI_OK}✓${UI_RESET}}"; _upm_r="${_upm_r//✗/${UI_ERR}✗${UI_RESET}}"
            if [ $(( _upm_i + 1 )) -eq "$_upm_cur" ]; then
                _upm_r="${UI_ACCENT}❯${UI_RESET} ${UI_BOLD}$_upm_r${UI_RESET}"
            else
                _upm_r="  $_upm_r"
            fi
            if [ -n "$_upm_title" ]; then
                _upm_frame="$_upm_frame  ${UI_ACCENT}${UI_VB}${UI_RESET} $_upm_r$_upm_pad ${UI_ACCENT}${UI_VB}${UI_RESET}"$'\n'
            else
                _upm_frame="$_upm_frame    $_upm_r"$'\n'
            fi
            _upm_lines=$(( _upm_lines + 1 ))
            _upm_i=$(( _upm_i + 1 ))
        done
        [ -n "$_upm_title" ] && { _upm_frame="$_upm_frame$_upm_bot"$'\n'; _upm_lines=$(( _upm_lines + 1 )); }
        _upm_more=""
        [ "$_upm_view" -lt "$_upm_n" ] && _upm_more=" · $(( _upm_off + 1 ))-$(( _upm_off + _upm_view )) of $_upm_n"
        _upm_hint="$(_ui_fit_row "↑/↓ to move · $_upm_enter · q to quit$_upm_more" 6 "$_upm_cols")"
        _upm_frame="$_upm_frame      ${UI_DIM}$_upm_hint${UI_RESET}"$'\n'
        _upm_lines=$(( _upm_lines + 1 ))
        if [ "$_upm_drawn" -gt 0 ]; then
            printf '\033[%dA\033[0J%s' "$_upm_drawn" "$_upm_frame"
        else
            printf '%s' "$_upm_frame"
        fi
        _upm_drawn="$_upm_lines"
        _ui_menu_key "$_upm_tty" || { UI_PICK=0; break; }
        case "${UI_KEY}" in
            "") UI_PICK="$_upm_cur"; break ;;
            q|Q) UI_PICK=0; break ;;
            k|K) _upm_cur=$(( _upm_cur - 1 )) ;;
            j|J) _upm_cur=$(( _upm_cur + 1 )) ;;
            "$(printf '\033')")
                case "${UI_KEY_SEQ}" in
                    '[A') _upm_cur=$(( _upm_cur - 1 )) ;;
                    '[B') _upm_cur=$(( _upm_cur + 1 )) ;;
                    '') UI_PICK=0; break ;;
                esac ;;
        esac
        [ "$_upm_cur" -lt 1 ] && _upm_cur="$_upm_n"
        [ "$_upm_cur" -gt "$_upm_n" ] && _upm_cur=1
    done
    # The hint goes: the choice is made. The rows stay, as a record of it.
    printf '\033[1A\033[0J'
    _ui_input_menu_end
    if [ -n "$_UI_MENU_PREV_INT" ]; then eval "$_UI_MENU_PREV_INT"; else trap - INT; fi
    if [ -n "$_UI_MENU_PREV_TERM" ]; then eval "$_UI_MENU_PREV_TERM"; else trap - TERM; fi
    return 0
}

# --- full-window reader -----------------------------------------------------
# ui_open_path <path> — a local file opened in this computer's own viewer:
# macOS open, Linux xdg-open (in the background: it can stay with the viewer).
# Returns 1 when the file is not there, there is no opener, or it failed; the
# caller then says the path. Never an error. ⇄ twin: Open-ExakitPath.
ui_open_path() {
    [ -n "${1:-}" ] && [ -e "$1" ] || return 1
    if [ "$(uname -s 2>/dev/null)" = Darwin ]; then
        command -v open >/dev/null 2>&1 || return 1
        open "$1" >/dev/null 2>&1 < /dev/null && return 0
        return 1
    fi
    command -v xdg-open >/dev/null 2>&1 || return 1
    ( xdg-open "$1" >/dev/null 2>&1 < /dev/null & ) 2>/dev/null
    return 0
}

# ui_open_url <url> — a web page in this computer's browser: open on macOS,
# xdg-open on Linux (in the background, so the caller never waits). 1 when
# there is no opener or it failed; the caller then says the address.
# ⇄ twin: Open-ExakitUrl in ui.ps1.
ui_open_url() {
    case "${1:-}" in https://*) ;; *) return 1 ;; esac
    if [ "$(uname -s 2>/dev/null)" = Darwin ]; then
        command -v open >/dev/null 2>&1 || return 1
        open "$1" >/dev/null 2>&1 < /dev/null && return 0
        return 1
    fi
    command -v xdg-open >/dev/null 2>&1 || return 1
    ( xdg-open "$1" >/dev/null 2>&1 < /dev/null & ) 2>/dev/null
    return 0
}

# ui_alt_screen_enter — a command that draws one screen at a time (exakit
# source at a terminal) takes the terminal's alternate screen, as less does:
# what it draws there goes when it leaves (ui_alt_screen_leave), and the screen
# the person had comes back as it was. EXAKIT_NO_ALTSCREEN=1, or a terminal
# without one (TERM linux, vt100...), only clears the window. Returns 1, with
# nothing done, when it is held already: only the caller that took it leaves
# it. While it is held EXAKIT_ALT_SCREEN_HELD=1 is exported, so what runs
# inside knows: the reader (ui_pager) then clears the window instead of
# switching screens, because a second switch would end the first. The shell's
# EXIT trap leaves it too, so Ctrl-C, a failure or any exit gives the screen
# back. ⇄ twin: Enter-ExakitAltScreen in ui.ps1.
ui_alt_screen_enter() {
    [ "${EXAKIT_ALT_SCREEN_HELD:-0}" = 1 ] && return 1
    _UI_ALT_REAL=1
    [ "${EXAKIT_NO_ALTSCREEN:-0}" = 1 ] && _UI_ALT_REAL=0
    case "${TERM:-}" in linux|dumb|vt52|vt100|vt102|vt220|cons25) _UI_ALT_REAL=0 ;; esac
    EXAKIT_ALT_SCREEN_HELD=1; export EXAKIT_ALT_SCREEN_HELD
    # The shell that took it, by its process: a subshell run inside (an
    # action) can see this EXIT trap (bash 4 and later) but never leaves it.
    _UI_ALT_OWNER="${BASHPID:-$$}"
    _uase_trap="$(trap -p EXIT)"
    case "$_uase_trap" in
        *ui_alt_screen_leave*) ;;
        '') trap 'ui_alt_screen_leave' EXIT ;;
        *)
            # "trap -- '<command>' EXIT": the command is the third word.
            eval "set -- $_uase_trap"
            trap -- "ui_alt_screen_leave; $3" EXIT
            ;;
    esac
    [ "$_UI_ALT_REAL" = 1 ] && printf '\033[?1049h'
    ui_screen_clear
    return 0
}

# ui_screen_clear — the next screen starts on a clean one: cursor home and
# clear. Never a saved cursor position (ESC 7 / ESC [s), which some terminals
# ignore. ⇄ twin: Clear-ExakitScreen in ui.ps1.
ui_screen_clear() { printf '\033[H\033[2J'; }

# ui_alt_screen_leave — the alternate screen ui_alt_screen_enter took is left
# and the person's screen is back, the cursor shown. Nothing when this shell
# does not hold it, so it is safe to call on every way out.
# ⇄ twin: Exit-ExakitAltScreen in ui.ps1.
ui_alt_screen_leave() {
    [ -n "${_UI_ALT_OWNER:-}" ] && [ "$_UI_ALT_OWNER" = "${BASHPID:-$$}" ] || return 0
    _UI_ALT_OWNER=""
    unset EXAKIT_ALT_SCREEN_HELD
    [ "${_UI_ALT_REAL:-0}" = 1 ] && printf '\033[?1049l'
    printf '\033[?25h'
    return 0
}

# _ui_pager_leave — the reader's screen gone: the alternate screen left (the
# screen before it comes back as it was), or, without one, the window cleared
# for the caller to redraw; the cursor shown again.
_ui_pager_leave() {
    [ "${_UI_PAGER_ON:-0}" = 1 ] || return 0
    if [ "${_UI_PAGER_ALT:-0}" = 1 ]; then printf '\033[?1049l'; else printf '\033[2J\033[H'; fi
    printf '\033[?25h'
    _UI_PAGER_ON=0
}

# _ui_pager_interrupted <INT|TERM> — Ctrl-C while the reader is up: its screen
# left first, then _ui_interrupted (mouse off, echo back, the trap that stood
# before runs, or exit 130). Never leaves anyone in the alternate screen.
_ui_pager_interrupted() {
    _ui_pager_leave
    _ui_interrupted "$1" _UI_PAGER_PREV
}

# ui_pager <lines-file> <footer> [keys] — a full-window reader, for a guide:
# the lines (one screen row each, colour included - the caller cuts them to
# the width) in the terminal's alternate screen, so the screen under it comes
# back exactly as it was. Longer than the window, ↑/↓ (j/k), PgUp/PgDn (b),
# Space, Home and End scroll it; the footer, always on the last row, says the
# keys and where in the text the window is. Enter, q and Esc return; so does
# each letter in [keys] (lower case). With UI_PAGER_OPEN set to a file, o opens
# it in place (ui_open_path) and the line above the footer says it was opened -
# or where it is. With UI_PAGER_URL set to a web page, g opens it in the browser
# (ui_open_url) the same way; without one, g goes to the top. UI_PAGER_KEY is the key that returned: enter, q, esc, eof, or
# the letter. EXAKIT_NO_ALTSCREEN=1 (or a terminal without one: TERM linux,
# vt100...) clears the window instead, and clears it again on the way out for
# the caller to redraw. Returns 1, with nothing drawn, without a fancy terminal.
# Ctrl-C gives the terminal back first (_ui_pager_interrupted).
# ⇄ twin: Show-ExakitPager in ui.ps1.
ui_pager() {
    _upg_f="$1"; _upg_foot="$2"; _upg_keys="${3:-}"
    UI_PAGER_KEY=eof
    _upg_tty="$(_exakit_prompt_tty)"
    [ -n "$_upg_tty" ] && [ "${UI_FANCY:-0}" = 1 ] || return 1
    _upg_rows=()
    while IFS= read -r _upg_l || [ -n "$_upg_l" ]; do _upg_rows[${#_upg_rows[@]}]="$_upg_l"; done < "$_upg_f"
    _upg_n=${#_upg_rows[@]}
    _UI_PAGER_ALT=1
    [ "${EXAKIT_NO_ALTSCREEN:-0}" = 1 ] && _UI_PAGER_ALT=0
    case "${TERM:-}" in linux|dumb|vt52|vt100|vt102|vt220|cons25) _UI_PAGER_ALT=0 ;; esac
    # Inside a command that holds the alternate screen (ui_alt_screen_enter):
    # cleared, not switched, so leaving the reader does not end that screen.
    [ "${EXAKIT_ALT_SCREEN_HELD:-0}" = 1 ] && _UI_PAGER_ALT=0
    _UI_PAGER_PREV_INT="$(trap -p INT)"; _UI_PAGER_PREV_TERM="$(trap -p TERM)"
    trap '_ui_pager_interrupted INT' INT
    trap '_ui_pager_interrupted TERM' TERM
    _UI_PAGER_ON=1
    if [ "$_UI_PAGER_ALT" = 1 ]; then printf '\033[?1049h\033[2J\033[H\033[?25l'
    else printf '\033[2J\033[H\033[?25l'; fi
    _upg_top=0; _upg_note=""
    # Only keys pressed once the page is up move it (_ui_input_drain).
    _ui_input_drain
    _ui_input_menu_begin
    while :; do
        _upg_cols="$(_ui_term_cols)"
        if [ -t 0 ]; then set -- $(stty size 2>/dev/null || true)
        else set -- $( { stty size < /dev/tty; } 2>/dev/null || true); fi
        _upg_tall="${1:-${LINES:-24}}"; case "$_upg_tall" in ''|*[!0-9]*|0) _upg_tall=24 ;; esac
        [ "$_upg_tall" -ge 4 ] || _upg_tall=4
        # Every row the footer needs is kept: the note above it (a path is
        # said whole, over as many rows as it takes), the keys, and - when the
        # text is longer than the window - where the window is, on the keys'
        # row when it fits there, else on a row of its own.
        _upg_w=$(( _upg_cols - 3 )); [ "$_upg_w" -ge 10 ] || _upg_w=10
        _upg_nrows=0
        [ -n "$_upg_note" ] && _upg_nrows=$(( (${#_upg_note} + _upg_w - 1) / _upg_w ))
        _upg_view=$(( _upg_tall - 1 - _upg_nrows ))
        _upg_hint="$_upg_foot"; _upg_hint2=""
        if [ "$_upg_n" -gt "$_upg_view" ]; then
            _upg_where="↑/↓ PgUp/PgDn scroll · $_upg_n-$_upg_n of $_upg_n"
            if [ $(( ${#_upg_foot} + 3 + ${#_upg_where} )) -gt "$_upg_w" ]; then
                _upg_view=$(( _upg_view - 1 )); _upg_hint2=1
            fi
        fi
        [ "$_upg_view" -ge 1 ] || _upg_view=1
        _upg_last=$(( _upg_n - _upg_view )); [ "$_upg_last" -ge 0 ] || _upg_last=0
        [ "$_upg_top" -le "$_upg_last" ] || _upg_top="$_upg_last"
        [ "$_upg_top" -ge 0 ] || _upg_top=0
        if [ "$_upg_n" -gt "$_upg_view" ]; then
            _upg_end=$(( _upg_top + _upg_view )); [ "$_upg_end" -le "$_upg_n" ] || _upg_end="$_upg_n"
            _upg_where="↑/↓ PgUp/PgDn scroll · $(( _upg_top + 1 ))-$_upg_end of $_upg_n"
            if [ -n "$_upg_hint2" ]; then _upg_hint2="$_upg_where"; else _upg_hint="$_upg_hint · $_upg_where"; fi
        fi
        _upg_frame=$'\033[H'
        _upg_i=0
        while [ "$_upg_i" -lt "$_upg_view" ]; do
            _upg_frame="$_upg_frame${_upg_rows[$(( _upg_top + _upg_i ))]:-}${UI_RESET:-}"$'\033[K\n'
            _upg_i=$(( _upg_i + 1 ))
        done
        _upg_i=0
        while [ "$_upg_i" -lt "$_upg_nrows" ]; do
            _upg_frame="$_upg_frame  ${_upg_note:$(( _upg_i * _upg_w )):$_upg_w}"$'\033[K\n'
            _upg_i=$(( _upg_i + 1 ))
        done
        _upg_frame="$_upg_frame  ${UI_DIM:-}$(_ui_fit_row "$_upg_hint" 3 "$_upg_cols")${UI_RESET:-}"$'\033[K'
        [ -n "$_upg_hint2" ] && _upg_frame="$_upg_frame"$'\n'"  ${UI_DIM:-}$(_ui_fit_row "$_upg_hint2" 3 "$_upg_cols")${UI_RESET:-}"$'\033[K'
        printf '%s' "$_upg_frame"
        _ui_menu_key "$_upg_tty" || { UI_PAGER_KEY=eof; break; }
        _upg_was="$_upg_note"; _upg_note=""
        case "$UI_KEY" in
            "") UI_PAGER_KEY=enter; break ;;
            q|Q) UI_PAGER_KEY=q; break ;;
            " ") _upg_top=$(( _upg_top + _upg_view )) ;;
            j|J) _upg_top=$(( _upg_top + 1 )) ;;
            k|K) _upg_top=$(( _upg_top - 1 )) ;;
            b|B) _upg_top=$(( _upg_top - _upg_view )) ;;
            g)
                if [ -n "${UI_PAGER_URL:-}" ]; then
                    if ui_open_url "$UI_PAGER_URL"; then _upg_note="Opened $UI_PAGER_URL"
                    else _upg_note="On GitHub: $UI_PAGER_URL"; fi
                else
                    _upg_top=0
                fi ;;
            G) _upg_top="$_upg_last" ;;
            o|O)
                if [ -n "${UI_PAGER_OPEN:-}" ]; then
                    # Said as the guides say a path: ~ for the home folder.
                    _upg_shown="$UI_PAGER_OPEN"
                    case "$_upg_shown" in "$HOME"/*) _upg_shown="~${_upg_shown#"$HOME"}" ;; esac
                    if ui_open_path "$UI_PAGER_OPEN"; then _upg_note="Opened $_upg_shown"
                    else _upg_note="The full guide: $_upg_shown"; fi
                else
                    _upg_note="$_upg_was"
                fi ;;
            "$(printf '\033')")
                case "$UI_KEY_SEQ" in
                    '') UI_PAGER_KEY=esc; break ;;
                    '[A'|'OA') _upg_top=$(( _upg_top - 1 )) ;;
                    '[B'|'OB') _upg_top=$(( _upg_top + 1 )) ;;
                    '[5') _upg_top=$(( _upg_top - _upg_view )) ;;
                    '[6') _upg_top=$(( _upg_top + _upg_view )) ;;
                    '[H'|'[1'|'OH') _upg_top=0 ;;
                    '[F'|'[4'|'OF') _upg_top="$_upg_last" ;;
                    *) _upg_note="$_upg_was" ;;
                esac ;;
            *)
                _upg_lk="$(printf '%s' "$UI_KEY" | tr '[:upper:]' '[:lower:]')"
                case "$_upg_lk" in
                    [a-z]) case "$_upg_keys" in *"$_upg_lk"*) UI_PAGER_KEY="$_upg_lk"; break ;; esac ;;
                esac
                _upg_note="$_upg_was" ;;
        esac
    done
    _ui_pager_leave
    _ui_input_menu_end
    if [ -n "$_UI_PAGER_PREV_INT" ]; then eval "$_UI_PAGER_PREV_INT"; else trap - INT; fi
    if [ -n "$_UI_PAGER_PREV_TERM" ]; then eval "$_UI_PAGER_PREV_TERM"; else trap - TERM; fi
    return 0
}

# --- direct-invocation render entry points ----------------------------------
# When this file is EXECUTED (not sourced), it exposes render helpers so a
# POSIX-sh caller (install.sh, which can't source a bash lib) can reuse this
# exact banner + palette. The guard means sourcing never triggers this.
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    case "${1:-}" in
        __render_install_plan)
            # Banner only: the old "Installation plan" panel repeated internals
            # (kit copy path, component list) users don't act on. Whether this
            # machine can run the kit is answered by the compatibility checks
            # that follow, which fail or warn explicitly.
            ui_banner "Personal Local Starter Kit"
            printf '\n'
            ;;
    esac
fi

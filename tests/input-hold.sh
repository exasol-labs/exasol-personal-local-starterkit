#!/usr/bin/env bash
# input-hold.sh — keys typed while the installer works neither move its lines
# nor answer a later question, and no key icon shows while it works.
#
#   bash tests/input-hold.sh
#
# Pressing Enter during an install (curl ... | sh, macOS) broke the screen and
# answered questions nobody saw: each Enter was echoed between the spinner's
# frames, so the spinner line was repeated, and the Enters stayed queued until a
# question read them - "Which database should the starter kit use?" took 1, the
# data table and the add-ons table jumped to Continue. The table and the bar
# held the keys while they animated (_ui_input_hold); nothing held them
# between.
#
# Now a step holds them from its heading on (ui_input_step_hold), every question
# drops what is waiting before it reads (_ui_input_pause, _ui_input_drain for a
# menu), a typed answer shows as it is typed, and the terminal comes back on
# every exit. This pins:
#   - the logic, with a fake stty and dd on PATH that record what was asked of
#     them (no terminal needed, so it runs in CI as it does on a laptop);
#   - the wiring: every answer-reading site drains before it reads, in both
#     twins (static);
#   - no terminal at all: nothing printed, the answers still the defaults;
#   - a real pty, when python3 is here: Enters typed while a spinner, the Setup
#     Utilities bar, the deploy progress line and a live table animate leave one
#     copy of each and add no line; letters and Enters typed in a pause are
#     wiped by the next line; echo is never off in canonical mode outside a menu
#     (the state iTerm2 and Terminal show a key icon for); the Enters answer
#     neither the confirm nor the menu after them; and the terminal has icrnl,
#     echo and canonical mode back after the run and after Ctrl-C.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fails=0
checks=0

pass() { checks=$((checks + 1)); printf 'ok   %s\n' "$1"; }
fail() { checks=$((checks + 1)); fails=$((fails + 1)); printf 'FAIL %s\n' "$1"; }
check() { # check <label> <expected> <actual>
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (expected: $2, got: $3)"; fi
}
has() { # has <label> <needle> <haystack>
    case "$3" in *"$2"*) pass "$1" ;; *) fail "$1 (missing: $2)" ;; esac
}
lacks() { # lacks <label> <needle> <haystack>
    case "$3" in *"$2"*) fail "$1 (present: $2)" ;; *) pass "$1" ;; esac
}
# fn_body <file> <name> — one shell function, its opening line to its closing brace.
# The range is assigned first: bash 3.2 mangles one with braces passed inline.
fn_body() { _fb_range="/^$2() {/,/^}/p"; sed -n "$_fb_range" "$1"; }
# ps_body <file> <name> — one PowerShell function, the same way.
ps_body() { _pb_range="/^function $2 {/,/^}/p"; sed -n "$_pb_range" "$1"; }
# before <text> <first> <second> — "yes" when <first> occurs on an earlier line
# than <second> does.
before() {
    printf '%s\n' "$1" | awk -v a="$2" -v b="$3" \
        'index($0, a) && !ia {ia = NR} index($0, b) && !ib {ib = NR} END {print (ia && ib && ia < ib) ? "yes" : "no"}'
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"; mkdir -p "$HOME"
export EXAKIT_HOME="$WORK/kit-home"; mkdir -p "$EXAKIT_HOME"

# --- a fake stty and dd ------------------------------------------------------
# They record their arguments, one call per line. The fake terminal has a mode
# of one word: COOKED to begin with (the reader's own), NOECHO after -echo (the
# hold's -echo -icanon, a menu's, a hidden answer), HELD after -icrnl, RAW
# after -icanon; `stty -g` prints it and `stty <word>` puts it back. The
# terminal is a plain file, so the redirects in ui.sh succeed without one.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/stty" <<'EOF'
#!/bin/sh
printf 'stty %s\n' "$*" >> "$FAKE_LOG"
case "${1:-}" in
    -g) cat "$FAKE_LOG.mode" 2>/dev/null || echo COOKED ;;
    -icrnl) echo HELD > "$FAKE_LOG.mode" ;;
    -echo) echo NOECHO > "$FAKE_LOG.mode" ;;
    -icanon) echo RAW > "$FAKE_LOG.mode" ;;
    *) echo "$1" > "$FAKE_LOG.mode" ;;
esac
exit 0
EOF
cat > "$WORK/bin/dd" <<'EOF'
#!/bin/sh
printf 'dd\n' >> "$FAKE_LOG"
exit 0
EOF
chmod +x "$WORK/bin/stty" "$WORK/bin/dd"
: > "$WORK/tty"

# run_fake <snippet> — the snippet after common.sh is sourced, with the fakes on
# PATH, the terminal pointed at $WORK/tty and every question answered "stdin".
# Prints the fake log after the snippet's own output, behind a "--log--" line.
# A snippet that measures a sequence ends with `trap - EXIT`, so the release at
# exit is not part of it.
run_fake() {
    FAKE_LOG="$WORK/log.$$.$RANDOM"; : > "$FAKE_LOG"
    PATH="$WORK/bin:$PATH" FAKE_LOG="$FAKE_LOG" EXAKIT_NO_FANCY=1 /bin/bash -c '
        . "$1/setup/lib/common.sh" >/dev/null 2>&1
        _FAKE_TTY="$2"
        _ui_input_dev() { _UI_IN_DEV="$_FAKE_TTY"; return 0; }
        _exakit_prompt_tty() { printf "stdin\n"; }
        eval "$3"
    ' fake "$ROOT" "$WORK/tty" "$1"
    printf -- '--log--\n'
    cat "$FAKE_LOG"
    rm -f "$FAKE_LOG" "$FAKE_LOG.mode"
}
# seq_of <run_fake output> — its log as one line, calls joined by "|".
seq_of() { printf '%s\n' "${1#*--log--}" | sed '/^$/d' | tr '\n' '|' | sed 's/|$//'; }

echo "a step holds the keys from its heading on:"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; echo "held=$_UI_STEP_HELD"; echo "trap=$(trap -p EXIT)"; trap - EXIT')"
has "the heading takes the hold" "held=1" "$out"
check "...saving the terminal's own state, then turning echo and canonical mode off, as a menu does" "stty -g|stty -echo -icanon min 1 time 0" "$(seq_of "$out")"
has "...canonical mode off with echo, so the terminal shows no key (password) icon" "-echo -icanon" "$(seq_of "$out")"
lacks "...and ICRNL stays on: a line read from the terminal under it still ends on Enter" "-icrnl" "$(seq_of "$out")"
has "...with an EXIT trap that gives the terminal back" "_ui_input_release_all" "$out"
out="$(run_fake 'heading "Supercharging Exasol with Add-ons" >/dev/null; echo "held=$_UI_STEP_HELD"; trap - EXIT')"
has "a section heading (add-ons, data) holds the same way" "held=1" "$out"
out="$(run_fake 'trap "echo mine" EXIT; exakit_step_heading "Step 1/4  Demo" >/dev/null; echo "trap=$(trap -p EXIT)"; trap - EXIT')"
has "a caller's own EXIT trap is kept, the release put in front of it" "_ui_input_release_all; echo mine" "$out"
out="$(run_fake 'trap "exakit_on_failure" EXIT; exakit_step_heading "Step 1/4  Demo" >/dev/null; echo "trap=$(trap -p EXIT)"; trap - EXIT')"
has "the installer's trap (exakit_on_failure releases already) is left as it is" "trap=trap -- 'exakit_on_failure' EXIT" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  A" >/dev/null; exakit_step_heading "Step 2/4  B" >/dev/null; echo "saved=$_UI_STTY_SAVED"; trap - EXIT')"
has "a second step does not take the held state for the terminal's own" "saved=COOKED" "$out"
check "...it only puts the hold's flags back" "stty -g|stty -echo -icanon min 1 time 0|stty -echo -icanon min 1 time 0" "$(seq_of "$out")"

echo "a question drops what was typed before it, and shows its own typing:"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"
    if confirm "Continue?" y < <(printf "n\n") >/dev/null; then echo answer=yes; else echo answer=no; fi
    echo "held=$_UI_STEP_HELD"; trap - EXIT')"
has "confirm still reads the answer typed after it" "answer=no" "$out"
check "...the terminal's own mode is back for the answer, then the waiting keys are flushed (here, with a file for a terminal, read without waiting and dropped), then the hold" \
    "stty COOKED|stty -g|stty -icanon min 0 time 0|dd|stty COOKED|stty -echo -icanon min 1 time 0" "$(seq_of "$out")"
has "...and the step's hold is still on after it" "held=1" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"
    v="$(prompt_text "Name?" "d" < <(printf "typed\n") 2>/dev/null)"; echo "answer=$v"; trap - EXIT')"
has "prompt_text reads the answer typed after it" "answer=typed" "$out"
check "...the same way" "stty COOKED|stty -g|stty -icanon min 0 time 0|dd|stty COOKED|stty -echo -icanon min 1 time 0" "$(seq_of "$out")"
out="$(run_fake 'if confirm "Continue?" n < <(printf "y\n") >/dev/null; then echo answer=yes; fi')"
check "without a hold a question still drops the waiting keys, puts back the mode it found and takes no hold" \
    "stty -g|stty -icanon min 0 time 0|dd|stty COOKED" "$(seq_of "$out")"
has "...and the answer is still the one typed" "answer=yes" "$out"

echo "a table or a bar inside a step does not end the step's hold:"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; _ui_input_release; echo "held=$_UI_STEP_HELD saved=$_UI_STTY_SAVED"; trap - EXIT')"
check "the keys typed under it are dropped, and the terminal stays held" "stty -g|stty -icanon min 0 time 0|dd|stty NOECHO" "$(seq_of "$out")"
has "...the hold is still the step's" "held=1 saved=COOKED" "$out"
out="$(run_fake '_ui_input_hold; : > "$FAKE_LOG"; _ui_input_release; echo "saved=[$_UI_STTY_SAVED]"')"
has "with no step, a table's hold still ends with the table" "stty COOKED" "$out"
has "...all of it" "saved=[]" "$out"

echo "stopping an animation to say something does not end the step's hold:"
# MAC-06: one AI client's MCP entry not written stops the client table to warn,
# and the step goes on: the keys typed after it must still move no line.
out="$(run_fake 'exakit_step_heading "Step 4/4  AI clients" >/dev/null; : > "$FAKE_LOG"; ui_animation_stop; echo "held=$_UI_STEP_HELD now=$(cat "$FAKE_LOG.mode")"; trap - EXIT')"
has "ui_animation_stop under a step's hold drops the keys and leaves the terminal held" "held=1 now=NOECHO" "$out"
lacks "...never putting the terminal's own state back" "stty COOKED" "$(seq_of "$out")"
out="$(run_fake 'exakit_step_heading "Step 4/4  AI clients" >/dev/null; S="$WORK/t.$$"; printf "x\n" > "$S"; _UI_TABLE_ACTIVE="$S"
    ui_table_end() { echo "table-ended"; }; : > "$FAKE_LOG"; ui_animation_stop; echo "held=$_UI_STEP_HELD now=$(cat "$FAKE_LOG.mode")"; trap - EXIT')"
has "...a live table it stops ends" "table-ended" "$out"
has "...and the step's hold stays" "held=1 now=NOECHO" "$out"
out="$(run_fake '_ui_input_hold; : > "$FAKE_LOG"; ui_animation_stop; echo "saved=[$_UI_STTY_SAVED]"')"
has "with no step, the hold a bar or a table took ends with the animation" "stty COOKED" "$out"
has "...all of it" "saved=[]" "$out"

echo "a hold echoes nothing and keeps canonical mode off with it; hidden answers turn echo off themselves:"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; ui_restore_cursor; echo "mode=[$_UI_STTY_MODE] now=$(cat "$FAKE_LOG.mode")"')"
has "the release puts back exactly the state saved when the hold began" "now=COOKED" "$out"
has "...and forgets the hold's flags" "mode=[]" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; _ui_input_menu_begin; _ui_input_menu_begin; _ui_input_menu_end; echo "inner=$(cat "$FAKE_LOG.mode")"; _ui_input_menu_end; echo "outer=$(cat "$FAKE_LOG.mode")"; trap - EXIT')"
check "a menu under a step's hold turns echo and canonical mode off, then puts back the state it found (the outermost one only)" \
    "stty -g|stty -echo -icanon min 1 time 0|stty NOECHO" "$(seq_of "$out")"
has "...a menu inside it does not hand the terminal back early" "inner=NOECHO" "$out"
has "...the outer one does" "outer=NOECHO" "$out"
out="$(run_fake ': > "$FAKE_LOG"; _ui_input_menu_begin; _ui_input_menu_end; trap - EXIT')"
check "with no hold a menu changes nothing" "" "$(seq_of "$out")"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; _ui_input_menu_begin; : > "$FAKE_LOG"; _ui_input_pause; _ui_input_resume; trap - EXIT')"
check "a question asked from a menu reads in the terminal's own mode, then the menu's mode is back" \
    "stty COOKED|stty -g|stty -icanon min 0 time 0|dd|stty COOKED|stty -echo -icanon min 1 time 0|stty -echo -icanon min 1 time 0" "$(seq_of "$out")"
UI_SH0="$ROOT/setup/lib/ui.sh"
has "the hold echoes nothing (an Enter or an arrow typed moves no line), canonical mode off with it (no key icon)" "_UI_HOLD_FLAGS='-echo -icanon min 1 time 0'" "$(cat "$UI_SH0")"
lacks "_ui_input_hold never turns echo off by itself" "stty -echo" "$(fn_body "$UI_SH0" _ui_input_hold)"
lacks "...nor does a step's re-hold" "stty -echo" "$(fn_body "$UI_SH0" ui_input_step_hold)"
lacks "...nor _ui_input_resume's" "stty -echo <" "$(fn_body "$UI_SH0" _ui_input_resume)"
has "the connect live table holds with the same flags" 'stty ${_UI_HOLD_FLAGS:--echo -icanon min 1 time 0}' \
    "$(fn_body "$ROOT/setup/lib/virtual-schemas.sh" _exakit_vs_tui_live)"
has "a hidden answer (exakit_read_hidden) still turns echo off" "stty -echo < /dev/tty" "$(fn_body "$ROOT/setup/lib/common.sh" exakit_read_hidden)"
has "...and the connect form's hidden line" "stty -echo -icanon min 1 time 0" "$(fn_body "$ROOT/setup/lib/virtual-schemas.sh" _exakit_vs_hidden_line)"
for _fn in info ok warn error heading exakit_step_heading exakit_item_line; do
    has "$_fn wipes the cursor's line first under a hold (_ui_held_clr)" "_ui_held_clr" "$(fn_body "$ROOT/setup/lib/common.sh" "$_fn")"
done
for _fn in ui_step_ok ui_step_fail; do
    has "$_fn too" "_ui_held_clr" "$(fn_body "$UI_SH0" "$_fn")"
done
for _fn in ui_table_menu ui_pick_menu ui_pager; do
    check "$_fn turns echo off for as long as it is up" "yes" "$(before "$(fn_body "$UI_SH0" "$_fn")" "_ui_input_menu_begin" "_ui_input_menu_end")"
done
check "ui_checkbox_menu too" "yes" "$(before "$(fn_body "$ROOT/setup/lib/common.sh" ui_checkbox_menu)" "_ui_input_menu_begin" "_ui_input_menu_end")"
check "the connect wizard's radio question too" "yes" "$(before "$(fn_body "$ROOT/setup/lib/virtual-schemas.sh" _exakit_vs_tui_radio)" "_ui_input_menu_begin" "_ui_input_menu_end")"

echo "the terminal comes back however the run ends:"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; ui_restore_cursor; echo "held=$_UI_STEP_HELD saved=[$_UI_STTY_SAVED]"')"
has "ui_restore_cursor (the installer's EXIT trap, die, Ctrl-C at a menu) ends a step's hold too" "held=0 saved=[]" "$out"
has "...putting the terminal's own state back" "stty COOKED" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; exit 0')"
has "an exit with no trap of the caller's gives the terminal back" "stty COOKED" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; kill -INT $$; sleep 2')"
has "...and so does Ctrl-C (bash runs the EXIT trap on INT)" "stty COOKED" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; kill -TERM $$; sleep 2')"
has "...and TERM" "stty COOKED" "$out"
out="$(run_fake 'EXAKIT_MANIFEST=/nonexistent; exakit_sweep_tmp() { :; }; rollback_discard() { :; }
    trap exakit_on_failure EXIT; exakit_step_heading "Step 1/4  Demo" >/dev/null; exakit_finish; echo "trap=$(trap -p EXIT)"')"
has "exakit_finish drops the installer's trap but keeps the hold's own release" "_ui_input_release_all" "$out"
# Measured by what the subshell does to the terminal, not by its `trap -p`:
# bash 5.3 prints the parent's traps there too (POSIX), though none is set.
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"; ( exakit_step_heading "Step 2/4  In a subshell" >/dev/null ); trap - EXIT')"
check "a subshell under a held step leaves the hold to the shell that took it" "stty -echo -icanon min 1 time 0" "$(seq_of "$out")"

# A soft step's item runs in ( ), and dies there (die -> ui_restore_cursor):
# only the shell that took the hold gives the terminal back, so the Enters
# typed during the rest of the step still move no line.
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"
    failing() { ui_restore_cursor; exit 1; }
    exakit_soft_step thing "exakit repair" "Thing" failing >/dev/null 2>&1
    echo "held=$_UI_STEP_HELD now=$(cat "$FAKE_LOG.mode")"; trap - EXIT')"
check "a soft step's item that dies in its subshell drops the keys and leaves the step's hold on" \
    "stty -g|stty -icanon min 0 time 0|dd|stty NOECHO" "$(seq_of "$out")"
has "...the terminal still held after it, as the step still believes" "held=1 now=NOECHO" "$out"
out="$(run_fake 'exakit_step_heading "Step 1/4  Demo" >/dev/null; : > "$FAKE_LOG"
    ( _ui_input_pause; ui_restore_cursor; exit 1 ); echo "now=$(cat "$FAKE_LOG.mode")"; trap - EXIT')"
has "...one that dies at a question it lifted the hold for puts the hold's flags back" "now=NOECHO" "$out"
out="$(run_fake '_ui_input_hold; ( exit 0 ); : > "$FAKE_LOG"; ( _ui_input_release ); _ui_input_release; echo "saved=[$_UI_STTY_SAVED]"')"
check "a table's hold (no step) is given back by its own shell, not by a subshell" \
    "stty -g|stty -icanon min 0 time 0|dd|stty NOECHO|stty -g|stty -icanon min 0 time 0|dd|stty NOECHO|stty COOKED" "$(seq_of "$out")"

# A child whose output goes to the log can never be answered: under a step's
# hold its standard input is closed when it is the terminal; input the caller
# gives it (a file) is kept. A login's lingering never asks for a password.
has "run_logged closes the terminal's standard input for a logged child" '"$@" >> "$EXAKIT_LOG_FILE" 2>&1 < /dev/null' \
    "$(fn_body "$ROOT/setup/lib/common.sh" run_logged)"
has "...only when it is the terminal (a file a caller redirects is kept)" 'if [ -t 0 ]; then' \
    "$(fn_body "$ROOT/setup/lib/common.sh" run_logged)"
has "loginctl enable-linger never asks on the terminal (its refusal says what the admin runs)" \
    'loginctl enable-linger --no-ask-password >/dev/null 2>&1 < /dev/null' "$(cat "$ROOT/setup/lib/common.sh")"
has "the launcher's install local reads nothing from the terminal (its output is the pipeline's)" \
    '--deployment-dir "$EXAKIT_PERSONAL_DEPLOY_DIR" 2>&1 < /dev/null | \' "$(cat "$ROOT/setup/lib/runtime-personal.sh")"

has "the add-ons started early, in the background, leave the terminal to the install in front" \
    "_UI_STTY_SAVED=''; _UI_STEP_HELD=1" "$(fn_body "$ROOT/setup/lib/common.sh" exakit_addons_early_begin)"

echo "menus drain once, when they open - never between the keys of one answer:"
UI_SH="$ROOT/setup/lib/ui.sh"
COMMON="$ROOT/setup/lib/common.sh"
VS_SH="$ROOT/setup/lib/virtual-schemas.sh"
lacks "_ui_menu_key itself never drains (an arrow's escape sequence is several reads)" "_ui_input_drain" "$(fn_body "$UI_SH" _ui_menu_key)"
for _fn in ui_table_menu ui_pick_menu ui_pager; do
    check "$_fn drains before its first key" "yes" "$(before "$(fn_body "$UI_SH" "$_fn")" "_ui_input_drain" "_ui_menu_key")"
done
check "ui_checkbox_menu drains before its first key" "yes" "$(before "$(fn_body "$COMMON" ui_checkbox_menu)" "_ui_input_drain" "_ui_menu_key")"
check "the connect wizard's radio question drains before its first key" "yes" "$(before "$(fn_body "$VS_SH" _exakit_vs_tui_radio)" "_ui_input_drain" "_ui_menu_key")"

echo "every typed or hidden answer drops the keys typed before it:"
check "confirm" "yes" "$(before "$(fn_body "$COMMON" confirm)" "_ui_input_pause" "read -r _answer")"
check "prompt_text" "yes" "$(before "$(fn_body "$COMMON" prompt_text)" "_ui_input_pause" "read -r _answer")"
check "exakit_read_hidden" "yes" "$(before "$(fn_body "$COMMON" exakit_read_hidden)" "_ui_input_pause" "read -r _erh_value")"
check "...turning echo off itself, after the hold is lifted" "yes" "$(before "$(fn_body "$COMMON" exakit_read_hidden)" "_ui_input_pause" "stty -echo < /dev/tty")"
check "exakit_uninstall_menu's UNINSTALL" "yes" "$(before "$(sed -n '/_um_tty="\$(_exakit_prompt_tty)"/,/read -r _um_answer/p' "$COMMON")" "_ui_input_pause" "read -r _um_answer")"
check "\"Which database should the starter kit use?\"" "yes" \
    "$(before "$(sed -n '/Which database should the starter kit use?/,/_pra_answer=1/p' "$ROOT/setup/lib/runtime-personal.sh")" "_ui_input_pause" "read -r _pra_answer")"
check "the connect wizard's hidden line" "yes" "$(before "$(fn_body "$VS_SH" _exakit_vs_hidden_line)" "_ui_input_pause" "read -r -n 1")"
check "the connect wizard's one-key answer" "yes" "$(before "$(fn_body "$VS_SH" _exakit_vs_key)" "_ui_input_pause" "read -r -n 1")"
check "the connect wizard's typed answer" "yes" "$(before "$(fn_body "$VS_SH" _exakit_vs_tui_ask)" "_ui_input_pause" "read -r -e -p")"
check "the connect wizard's y/N" "yes" "$(before "$(fn_body "$VS_SH" _exakit_vs_tui_yes)" "_ui_input_pause" "read -r _ety_a")"
check "exakit migrate's password" "yes" "$(before "$(sed -n '/_mg_tty=\/dev\/stdin/,/read -rs EXAKIT_LEGACY_PASSWORD/p' "$ROOT/setup/exakit")" "_ui_input_pause" "read -rs EXAKIT_LEGACY_PASSWORD")"
check "the persona picker (Textual) starts on a drained terminal" "yes" \
    "$(before "$(sed -n '/Opening the question/,/--recorded/p' "$ROOT/setup/lib/persona.sh")" "_ui_input_pause" "persona \\")"
check "the marketplace picker (Textual) too" "yes" \
    "$(before "$(sed -n '/ui_spin_end_all$/,/--apply$/p' "$COMMON")" "_ui_input_pause" "marketplace \\")"
# A read of the terminal with no drain in front of it: every read of /dev/tty
# (or of stdin as the prompt terminal) in the libraries.
_unguarded=""
for _f in "$COMMON" "$ROOT/setup/lib/runtime-personal.sh" "$ROOT/setup/exakit"; do
    _hits="$(awk '/_ui_input_pause/ {p = NR} /read -r[s]* [A-Za-z_]* < (\/dev\/tty|"\$_mg_tty")|then read -r _[a-z]*_?answer|read -r _pra_answer/ { if (!p || NR - p > 8) print FILENAME ":" NR }' "$_f")"
    _unguarded="$_unguarded$_hits"
done
check "no question reads the terminal without dropping what is waiting first" "" "$_unguarded"

echo "a command that asks on the terminal itself runs with the hold lifted:"
RP="$ROOT/setup/lib/runtime-personal.sh"
check "sudo -v (the Podman install's password)" "yes" "$(before "$(sed -n '/Your password, to install Podman/,/_pin_sudo_rc=\$?/p' "$RP")" "_ui_input_pause" "sudo -v")"
has "...and the hold comes back after it" "_ui_input_resume" "$(sed -n '/sudo -v || _pin_sudo_rc/,+2p' "$RP")"
check "sudo for the rootless-Podman fix" "yes" "$(before "$(sed -n '/info "Running: sudo \$_phr_fix"/,/if ! sudo \$_phr_fix/p' "$RP")" "_ui_input_pause" "if ! sudo")"
# The data table's Federation row runs `exakit connect` under the "Data to load"
# heading's hold. In the installer that is a new bash, which has no
# _UI_STTY_SAVED of its own to lift the hold with: its typed answers were read
# with echo off, so nothing typed showed. The shell that holds lifts it first.
out="$(run_fake 'heading "Data to load" >/dev/null; . "$1/setup/lib/exapump.sh" >/dev/null 2>&1; EXAKIT_TABLE_CONFIRMED=1
    exakit_vs_connect_wizard() { echo "wizard-sees=$(cat "$FAKE_LOG.mode")"; }
    : > "$FAKE_LOG"; exakit_data_external_run; echo "after=$(cat "$FAKE_LOG.mode") held=$_UI_STEP_HELD"; trap - EXIT')"
has "the Federation row's connect wizard starts on the terminal's own mode, not the step's hold (its typing shows)" "wizard-sees=COOKED" "$out"
has "...and the step's hold is back after it" "after=NOECHO held=1" "$out"

echo "no terminal (CI, a pipe, env-var answers): nothing changes, nothing is said:"
err="$(EXAKIT_NO_FANCY=1 /bin/bash -c '
    . "$1/setup/lib/common.sh" >/dev/null 2>&1
    exakit_step_heading "Step 1/4  Demo" >/dev/null
    confirm "Continue?" y && echo yes-default >/dev/null
    prompt_text "Name?" "dflt" >/dev/null
    _ui_input_drain; _ui_input_pause; _ui_input_resume; ui_restore_cursor
    echo "held=$_UI_STEP_HELD" >&2
' x "$ROOT" < /dev/null 2>&1 >/dev/null)"
if (: < /dev/tty) 2>/dev/null; then
    check "the run printed nothing to stderr" "held=1" "$err"
else
    check "no hold is taken and nothing is printed to stderr" "held=0" "$err"
fi

echo "the Windows twin drops waiting keys before every question:"
UI_PS="$ROOT/setup/lib/ui.ps1"
EC_PS="$ROOT/setup/lib/exakit-common.ps1"
has "Clear-ExakitKeyBuffer is defined in ui.ps1" "function Clear-ExakitKeyBuffer {" "$(cat "$UI_PS")"
has "...stubbed where ui.ps1 is missing" "function Clear-ExakitKeyBuffer { }" "$(cat "$EC_PS")"
check "...and is the one drain: no copy of the loop left outside it" "1" \
    "$(cat "$ROOT"/setup/lib/*.ps1 "$ROOT"/setup/*.ps1 | grep -c 'try { while (\[Console\]::KeyAvailable) { \[void\]\[Console\]::ReadKey(\$true) } } catch { }')"
# Every Read-Host and [Console]::ReadLine() that answers a question has the
# drain earlier in the same function.
_ps_unguarded="$(awk 'FNR == 1 || /^function / {p = 0} /Clear-ExakitKeyBuffer/ {p = FNR} /= Read-Host|\(Read-Host\)|= \[Console\]::ReadLine\(\)/ { if (!p) print FILENAME ":" FNR }' \
    "$ROOT"/setup/lib/*.ps1 "$ROOT"/setup/*.ps1)"
check "no Read-Host or ReadLine reads without the drain in front of it" "" "$_ps_unguarded"
for _fn in Invoke-ExakitTableMenu Read-ExakitPickMenu Show-ExakitPager; do
    _body="$(ps_body "$UI_PS" "$_fn")"
    check "$_fn drains before its first key" "yes" "$(before "$_body" "Clear-ExakitKeyBuffer" "Read-ExakitMenuKey")"
done
check "Read-ExakitCheckboxMenu drains before its first key" "yes" \
    "$(before "$(ps_body "$EC_PS" Read-ExakitCheckboxMenu)" "Clear-ExakitKeyBuffer" "Read-ExakitMenuKey")"
check "Read-ExakitVsTuiRadio drains before its first key" "yes" \
    "$(before "$(ps_body "$ROOT/setup/lib/virtual-schemas.ps1" Read-ExakitVsTuiRadio)" "Clear-ExakitKeyBuffer" "Read-ExakitMenuKey")"
check "Read-ExakitVsKey drains before it reads" "yes" \
    "$(before "$(ps_body "$ROOT/setup/lib/virtual-schemas.ps1" Read-ExakitVsKey)" "Clear-ExakitKeyBuffer" "ReadKey(\$true)")"
lacks "Read-ExakitMenuKey itself never drains" "Clear-ExakitKeyBuffer" "$(ps_body "$UI_PS" Read-ExakitMenuKey)"
if command -v pwsh >/dev/null 2>&1; then
    out="$(pwsh -NoProfile -Command ". '$UI_PS'; Clear-ExakitKeyBuffer; 'drained'" < /dev/null 2>&1)"
    check "with input redirected the drain is quiet (pwsh)" "drained" "$(printf '%s\n' "$out" | tail -1)"
else
    pass "pwsh not here: the drain's redirected-input check runs in CI"
fi

echo "a real terminal (pty):"
if command -v python3 >/dev/null 2>&1; then
    SCEN="$WORK/scenario.sh"
    cat > "$SCEN" <<'EOF'
#!/bin/bash
# A step with each thing that animates during an install - a spinner, the Setup
# Utilities two-line bar, the deploy progress line, a live table - and a pause
# with nothing animating, then a confirm and a menu. The driver types Enters
# into each while it runs, "abc" and two Enters into the pause, then answers
# "n" and Enter.
set -u
ROOT="$1"; W="$(mktemp -d)"; export HOME="$W/home"; mkdir -p "$HOME"
EXAKIT_HOME="$W/kit"; EXAKIT_BIN_DIR="$W/bin"; mkdir -p "$EXAKIT_HOME" "$EXAKIT_BIN_DIR"
. "$ROOT/setup/lib/common.sh"
trap 'ui_restore_cursor; rm -rf "$W"' EXIT
exakit_step_heading "Step 1/4  Demo step"
ui_spin_begin "Downloading demo"
sleep 5
ui_spin_end
exakit_step_group_begin "Step 2/4  Setup Utilities" 2
exakit_item_begin "Data Loader"
printf 'verifying checksum\n' > "$_UI_BAR_FILE"
sleep 5
exakit_item_end 0
exakit_step_group_end
P="$W/progress"
ui_progress_state "$P" 40 60 30 "Deploying the database"
ui_progress_begin "$P" "$(date +%s)"
sleep 3
ui_progress_end
. "$ROOT/setup/lib/exapump.sh"
exakit_pending_datasets() { printf 'tpch|TPC-H retail benchmark\nenergy|Smart-meter energy readings\n'; }
UI_TABLE_TITLE="Datasets to load"; S="$W/t"
exakit_data_table_build "$S"; ui_table_tick "$S" "$EXAKIT_TABLE_DEFAULTS"
ui_table_render "$S" 0
ui_table_begin "$S"
ui_table_set "$S" 2 running 20 83 6 "tpch loading"
sleep 3
ui_table_set "$S" 2 done "" "" "" "" "tpch completed"
ui_table_end "$S"
info "PAUSE-NOW"
sleep 3
ok "AI clients connected"
sleep 1
# A command that asks for a password on the terminal itself (sudo, a polkit
# agent), run with the hold lifted around it; then a logged command (its
# output in the log) that reads its standard input, run under the hold.
_ui_input_pause
/bin/bash -c 'printf "Password: " > /dev/tty; IFS= read -r p < /dev/tty; printf "CHILD-GOT[%s]\n" "$p"'
_ui_input_resume
echo "HOLD-AFTER $(stty -a < /dev/tty | tr ' ' '\n' | grep -E '^-?(echo|icanon|icrnl)$' | tr '\n' ' ')"
EXAKIT_LOG_FILE="$W/run.log"; EXAKIT_ACTIVE_LABEL="Logged child"
run_logged /bin/bash -c 'if IFS= read -r -t 5 x; then echo "LOGGED-READ[$x]"; else echo "LOGGED-EOF rc=$?"; fi'
echo "LOGGED $(grep "^LOGGED-" "$W/run.log")"
unset EXAKIT_LOG_FILE
echo "MARK:QUESTION"
if confirm "Continue?" n; then echo "ANSWER=yes"; else echo "ANSWER=no"; fi
ui_checkbox_menu "Pick" "1" "alpha" "beta"
echo "PICK=${EXAKIT_CHECKBOX_SELECTION:-}"
EOF
    DRIVER="$WORK/drive.py"
    cat > "$DRIVER" <<'EOF'
# drive.py <root> <scenario> <normal|int> — runs the scenario in a pty, types
# into each phase, and prints a report: per phase the screen line count and the
# copies of its line before and after the keys, the pause's lines, whether the
# key-icon state (echo off in canonical mode) was ever seen outside the menu,
# and the scenario's own output.
import os, pty, re, select, sys, time, termios
root, scen, mode = sys.argv[1:4]
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(TERM='xterm-256color', COLUMNS='100', LINES='40', LANG='en_US.UTF-8', LC_ALL='en_US.UTF-8')
    os.environ.pop('NO_COLOR', None); os.environ.pop('EXAKIT_NO_FANCY', None)
    wrap = ('trap "echo WRAPPER-INT" INT; /bin/bash "$1" "$2"; rc=$?; '
            'echo "AFTER rc=$rc $(stty -a | tr " " "\\n" | grep -E "^-?(echo|icanon|icrnl)$" | tr "\\n" " ")"')
    os.execv('/bin/bash', ['/bin/bash', '-c', wrap, 'w', scen, root])
import fcntl, struct
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', 40, 100, 0, 0))
out = bytearray()
icon_seen = []
in_menu = [False]
def sample():
    try:
        lf = termios.tcgetattr(fd)[3]
    except termios.error:
        return
    if not (lf & termios.ECHO) and (lf & termios.ICANON) and not in_menu[0]:
        icon_seen.append(len(out))
def put(b):
    try: os.write(fd, b)
    except OSError: pass
def pump(t):
    end = time.time() + t
    while time.time() < end:
        sample()
        r, _, _ = select.select([fd], [], [], 0.02)
        if r:
            try: d = os.read(fd, 65536)
            except OSError: return False
            if not d: return False
            out.extend(d)
    return True
def wait_for(s, t=40):
    t0 = time.time()
    while s.encode() not in out and time.time() - t0 < t:
        if not pump(0.05): break
snaps = {}
def phase(name, text, keys):
    wait_for(text); pump(0.7)
    snaps[name + ':before'] = len(out)
    for k in keys:
        put(k); pump(0.25)
    pump(0.6)
    snaps[name + ':after'] = len(out)
# Enters, and Up arrows (a shell-history habit), typed while it animates.
KEYS = [b'\r', b'\x1b[A', b'\r', b'\x1b[A', b'\r', b'\r']
phase('spinner', 'Downloading demo', KEYS)
if mode == 'int':
    put(b'\x03')
else:
    phase('bar', 'verifying checksum', KEYS)
    phase('progress', 'Deploying the database', [b'\r'] * 4)
    phase('table', 'tpch loading', [b'\r'] * 4)
    wait_for('PAUSE-NOW'); pump(0.4)
    for k in (b'a', b'b', b'c', b'\r', b'\r'):
        put(k); pump(0.15)
    wait_for('AI clients connected'); pump(0.3)
    snaps['pause'] = len(out)
    wait_for('Password: '); pump(0.5)
    put(b'secret\r')
    wait_for('MARK:QUESTION'); pump(0.8)
    put(b'n\r')
    wait_for('Enter to confirm'); in_menu[0] = True; pump(0.8)
    put(b'\r')
t0 = time.time()
while pump(0.2) and time.time() - t0 < 60:
    pass
os.waitpid(pid, 0)
raw = out.decode('utf-8', 'replace')

def screen(upto):
    # A minimal terminal: \r, \n, ESC[nA, ESC[K, ESC[J, colours and private modes
    # change no cell; the rest is text, wrapped at 100 columns.
    text = out[:upto].decode('utf-8', 'replace')
    scr, cur, col = [''], 0, 0
    i = 0
    while i < len(text):
        c = text[i]
        if c == '\x1b':
            m = re.match(r'\x1b\[([0-9;?<]*)([A-Za-z])', text[i:])
            if m:
                k = m.group(2); n = int(m.group(1)) if m.group(1).isdigit() else 1
                if k == 'A': cur = max(0, cur - n)
                elif k == 'K':
                    while len(scr) <= cur: scr.append('')
                    scr[cur] = scr[cur][:col]
                elif k == 'J':
                    while len(scr) <= cur: scr.append('')
                    scr[cur] = scr[cur][:col]; del scr[cur + 1:]
                i += m.end(); continue
            i += 1; continue
        if c == '\n':
            cur += 1; col = 0
            while len(scr) <= cur: scr.append('')
        elif c == '\r':
            col = 0
        elif c >= ' ' or c == '\t':
            while len(scr) <= cur: scr.append('')
            line = scr[cur]
            if col > len(line): line += ' ' * (col - len(line))
            scr[cur] = line[:col] + c + line[col + 1:]
            col += 1
            if col >= 100: cur += 1; col = 0
        i += 1
    while scr and scr[-1].strip() == '': scr.pop()
    return scr

LINES = {'spinner': 'Downloading demo', 'bar': 'Data Loader', 'progress': 'Deploying the database', 'table': 'tpch loading'}
for name, text in LINES.items():
    if name + ':before' not in snaps: continue
    b = screen(snaps[name + ':before']); a = screen(snaps[name + ':after'])
    print('PHASE %s lines=%d->%d copies=%d->%d' % (name, len(b), len(a),
          sum(text in l for l in b), sum(text in l for l in a)))
if 'spinner:after' in snaps:
    print('HEAD spinner=%d bar=%d' % (sum('Step 1/4  Demo step' in l for l in screen(snaps['spinner:after'])),
          sum('Step 2/4  Setup Utilities' in l for l in screen(snaps.get('bar:after', 0)))))
if 'pause' in snaps:
    s = screen(snaps['pause'])
    m = [i for i, l in enumerate(s) if 'PAUSE-NOW' in l]
    k = [i for i, l in enumerate(s) if 'AI clients connected' in l]
    print('PAUSE abc=%d gap=%s okline=[%s]' % (sum('abc' in l or 'ab' in l for l in s),
          (k[0] - m[0]) if m and k else '?', s[k[0]] if k else ''))
print('ICON_STATE_SEEN=%d' % len(icon_seen))
print(re.sub(r'\x1b\[[0-9;?<]*[A-Za-z]', '', raw).replace('\r', '\n'))
EOF
    out="$(python3 "$DRIVER" "$ROOT" "$SCEN" normal 2>&1)"
    if printf '%s\n' "$out" | grep -q 'MARK:QUESTION'; then
        for _ph in spinner bar progress table; do
            _l="$(printf '%s\n' "$out" | grep "^PHASE $_ph ")"
            _cp="$(printf '%s\n' "$_l" | sed -n 's/.* copies=\([0-9]*\)->\([0-9]*\).*/\1 \2/p')"
            _ln="$(printf '%s\n' "$_l" | sed -n 's/.* lines=\([0-9]*\)->\([0-9]*\) .*/\1 \2/p')"
            check "Enters typed while the $_ph animates leave exactly one copy of its line" "1 1" "$_cp"
            check "...and add no line to the screen (it redraws in place)" "yes" \
                "$(set -- $_ln; [ -n "${1:-}" ] && [ "$1" = "${2:-}" ] && echo yes || echo "no ($_ln)")"
        done
        has "\"abc\" and two Enters typed in a pause are wiped by the next line" "PAUSE abc=0 gap=1" "$out"
        check "...which holds only that line" "      ✓ AI clients connected" \
            "$(printf '%s\n' "$out" | sed -n 's/^PAUSE .* okline=\[\(.*\)\]$/\1/p')"
        has "echo was never off in canonical mode outside the menu (no key icon)" "ICON_STATE_SEEN=0" "$out"
        has "Up arrows typed while the spinner and the bar animate erase no line above them (the heading stays)" \
            "HEAD spinner=1 bar=1" "$out"
        has "a command asking for a password on the terminal, the hold lifted around it, ends its line on Enter" \
            "CHILD-GOT[secret]" "$out"
        _hold_after="$(printf '%s\n' "$out" | grep -o 'HOLD-AFTER .*') "
        for _w in -echo -icanon icrnl; do
            has "...and the step's hold is back after it ($_w)" " $_w " "$_hold_after"
        done
        has "a logged command reads no terminal under the hold: its standard input is closed, it never waits" \
            "LOGGED LOGGED-EOF rc=1" "$out"
        has "Enters typed during the step do not answer the confirm after it: the answer typed after the question does" "ANSWER=no" "$out"
        has "...which shows as it is typed" "[y/N] n" "$out"
        has "...nor the menu after that (the Enter typed at it picks its default)" "PICK=1" "$out"
        # stty -a lists the flags in its own order (BSD: icanon echo icrnl; GNU:
        # icrnl icanon echo), so each is found as a word of its own.
        _after="$(printf '%s\n' "$out" | grep -o 'AFTER rc=.*') "
        for _w in icrnl icanon echo; do
            has "the terminal has $_w back after the run" " $_w " "$_after"
        done
        has "...and the run ended cleanly" "AFTER rc=0 " "$_after"
        out="$(python3 "$DRIVER" "$ROOT" "$SCEN" int 2>&1)"
        # The spinner's last frame can land on the line in front of AFTER (the
        # scenario's trap does not stop it), so AFTER is found anywhere on it.
        _after="$(printf '%s\n' "$out" | grep -o 'AFTER rc=.*') "
        for _w in icrnl icanon echo; do
            has "...and $_w after Ctrl-C during the step" " $_w " "$_after"
        done
    else
        fail "the pty scenario did not reach its question: $(printf '%s\n' "$out" | tail -5 | tr '\n' ' ')"
    fi

    # The terminal comes back however a command ends, outside an installer step
    # too: <case> is what runs, <action> what the driver does to it once it runs.
    KIT="$WORK/kit-case.sh"
    cat > "$KIT" <<'EOF'
#!/bin/bash
set -u
ROOT="$1"; CASE="$2"; W="$(mktemp -d)"; export HOME="$W/home"; mkdir -p "$HOME"
EXAKIT_HOME="$W/kit"; EXAKIT_BIN_DIR="$W/bin"; mkdir -p "$EXAKIT_HOME" "$EXAKIT_BIN_DIR"
. "$ROOT/setup/lib/common.sh"
EXAKIT_LOG_FILE="$W/run.log"; EXAKIT_ACTIVE_LABEL="Working"
echo "MARK:PID=$$"
case "$CASE" in
    bar)
        # exakit data-load: a bar with no step, under setup/exakit's own EXIT trap.
        eval "$(grep -m1 "^trap '.*' EXIT\$" "$ROOT/setup/exakit")"
        P="$W/progress"
        ui_progress_state "$P" 40 60 30 "Loading demo"
        ui_progress_begin "$P" "$(date +%s)"
        echo "MARK:RUN"
        run_logged sleep 8
        ;;
    bar-exit)
        eval "$(grep -m1 "^trap '.*' EXIT\$" "$ROOT/setup/exakit")"
        P="$W/progress"
        ui_progress_state "$P" 40 60 30 "Loading demo"
        ui_progress_begin "$P" "$(date +%s)"
        echo "MARK:RUN"
        sleep 1
        exit 0
        ;;
    step-spin)
        # A step's hold and its spinner, under the first lines of the installer's
        # EXIT trap (exakit_on_failure), as an install deploys the database.
        trap 'ui_spin_end 2>/dev/null || true; ui_restore_cursor' EXIT
        exakit_step_heading "Step 1/1  Demo"
        ui_spin_begin "Deploying the database"
        echo "MARK:RUN"
        sleep 8
        ;;
    step-fn)
        # A step's hold, and run_logged running a shell function: its < /dev/null
        # is this shell's standard input while the EXIT trap runs.
        exakit_step_heading "Step 1/1  Demo"
        slow() { sleep 8; }
        echo "MARK:RUN"
        run_logged slow
        ;;
    ask)
        # A question after a step: the driver types Enter at the moment the hold
        # is lifted for it (a stand-in stty waits there, as a slow fork would),
        # then answers "n". The Enter must not be the answer.
        exakit_step_heading "Step 1/1  Demo"
        stty() {
            if [ "${_ARM:-0}" = 1 ] && [ "${1:-}" = "$_UI_STTY_SAVED" ]; then
                _ARM=0; echo "MARK:LIFTING"; sleep 1.5
            fi
            command stty "$@"
        }
        _ARM=1
        if confirm "Continue?" y; then echo "ANSWER=yes"; else echo "ANSWER=no"; fi
        ;;
    federation)
        # The data table's Federation row under the "Data to load" hold: the
        # wizard is a new bash (exakit connect), asking a typed question.
        heading "Data to load"
        . "$ROOT/setup/lib/exapump.sh"
        EXAKIT_TABLE_CONFIRMED=1
        exakit_vs_connect_wizard() { /bin/bash -c 'IFS= read -r -e -p "URI: " u; echo "WIZARD-GOT[$u]"'; }
        exakit_data_external_run
        ;;
esac
EOF
    ACT="$WORK/act.py"
    cat > "$ACT" <<'EOF'
# act.py <root> <kit-case.sh> <case> <int|term|gterm|race|type|none> — runs the
# case in a pty; once it says MARK:RUN, types Ctrl-C or sends it TERM (gterm:
# TERM to its whole process group, as kill %1 does; race: an Enter while the
# hold is lifted for a question, then "n"; type: "abc" and Enter at its URI
# question). Prints its output and, last, AFTER with the terminal's echo and
# icanon once it has ended.
import os, pty, re, select, signal, sys, time
root, scen, case, action = sys.argv[1:5]
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(TERM='xterm-256color', LANG='en_US.UTF-8', LC_ALL='en_US.UTF-8', TMPDIR=os.path.dirname(scen))
    os.environ.pop('NO_COLOR', None); os.environ.pop('EXAKIT_NO_FANCY', None)
    wrap = ('trap "echo WRAPPER-INT" INT; trap "echo WRAPPER-TERM" TERM; /bin/bash "$1" "$2" "$3"; rc=$?; '
            'echo "AFTER rc=$rc $(stty -a | tr " " "\\n" | grep -E "^-?(echo|icanon)$" | tr "\\n" " ")"')
    os.execv('/bin/bash', ['/bin/bash', '-c', wrap, 'w', scen, root, case])
out = bytearray()
def pump(t):
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try: d = os.read(fd, 65536)
            except OSError: return False
            if not d: return False
            out.extend(d)
    return True
def wait_for(s, t=30):
    t0 = time.time()
    while s.encode() not in out and time.time() - t0 < t:
        if not pump(0.05): break
if action in ('int', 'term', 'gterm'):
    wait_for('MARK:RUN'); pump(1.5)
    if action == 'int':
        os.write(fd, b'\x03')
    elif action == 'gterm':
        os.killpg(os.getpgid(pid), signal.SIGTERM)
    else:
        m = re.search(rb'MARK:PID=(\d+)', out)
        if m: os.kill(int(m.group(1)), signal.SIGTERM)
elif action == 'race':
    wait_for('MARK:LIFTING'); pump(0.3)
    os.write(fd, b'\r'); pump(3)
    os.write(fd, b'n\r')
elif action == 'type':
    wait_for('URI: '); pump(0.3)
    os.write(fd, b'abc'); pump(0.5)
    os.write(fd, b'\r')
t0 = time.time()
while pump(0.2) and time.time() - t0 < 40:
    pass
os.waitpid(pid, 0)
print(re.sub(r'\x1b\[[0-9;?<]*[A-Za-z]', '', out.decode('utf-8', 'replace')).replace('\r', '\n'))
EOF
    # after_of <case> <action> — the terminal's echo and icanon after the case.
    after_of() { printf '%s\n' "$(python3 "$ACT" "$ROOT" "$KIT" "$1" "$2" 2>&1)" | grep -o 'AFTER rc=.*' | tail -1; }
    for _ca in "bar int:Ctrl-C during" "bar term:TERM during" "bar-exit none:an exit with"; do
        _after="$(after_of ${_ca%%:*}) "
        for _w in icanon echo; do
            has "the terminal has $_w back after ${_ca#*:} a bar outside a step (exakit data-load)" " $_w " "$_after"
        done
    done
    # MAC-08: TERM to the whole process group (kill %1) reaches the spinner,
    # the command and bash at once, and bash 3.2 then often died without its
    # EXIT trap: the terminal came back with echo and line mode off in 7 runs
    # of 10. Ten runs each, so a gap shows.
    for _ca in "step-spin:a step's spinner" "bar:a bar outside a step"; do
        _bad=0
        for _run in 1 2 3 4 5 6 7 8 9 10; do
            _after="$(after_of ${_ca%%:*} gterm) "
            case "$_after" in *" -icanon "*|*" -echo "*) _bad=$((_bad + 1)) ;; *" icanon "*) case "$_after" in *" echo "*) ;; *) _bad=$((_bad + 1)) ;; esac ;; *) _bad=$((_bad + 1)) ;; esac
        done
        check "the terminal has echo and icanon back after TERM to the process group during ${_ca#*:} (10 runs)" "0" "$_bad"
    done
    _after="$(after_of step-fn int) "
    for _w in icanon echo; do
        has "...and $_w after Ctrl-C while run_logged runs a shell function under a step's hold (stdin /dev/null)" " $_w " "$_after"
    done
    has "an Enter typed while the hold is lifted for a question does not answer it: the \"n\" typed after does" \
        "ANSWER=no" "$(python3 "$ACT" "$ROOT" "$KIT" ask race 2>&1)"
    out="$(python3 "$ACT" "$ROOT" "$KIT" federation type 2>&1)"
    has "the Federation row's connect wizard (a new bash) shows what is typed at its question" "URI: abc" "$out"
    has "...and reads it" "WIZARD-GOT[abc]" "$out"
    has "setup/exakit's EXIT trap lets go of a hold still on" "_ui_input_release_all" "$(grep -m1 "^trap '.*' EXIT\$" "$ROOT/setup/exakit")"
else
    pass "python3 not here: the pty check runs where it is"
fi

printf '\n%d checks, %d failed\n' "$checks" "$fails"
[ "$fails" -eq 0 ]

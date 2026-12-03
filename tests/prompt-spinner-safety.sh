#!/usr/bin/env bash
# Guard: a question is never asked under a live spinner or step bar.
#
# The installer's Setup Utilities step draws its items as one bar that repaints
# its line every 0.2 s. An item that has to ask something - exapump's profile
# asks "? Database password for user sys (input hidden):" when the database's
# secrets cannot be read - printed its question on that line, and the bar's next
# frame painted over it: the screen showed only "1/3  Data Loader (141s)"
# counting up, and the install looked hung (scenario X, finding MX-05). The
# question runs in a $( ) subshell, which ui_spin_end may not stop.
#
# This replays a real pty: the bar starts, the question is asked from a
# subshell exactly as exapump_create_profile asks it, and no bar frame may
# reach the screen between the question and the answer.
#
#   bash tests/prompt-spinner-safety.sh
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/exakit-prompt-spin.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

if ! command -v python3 >/dev/null 2>&1; then
    printf 'python3 not available - skipping\n'; exit 0
fi

# scenario <kind>: hidden (exakit_read_hidden in $( )), confirm, text (prompt_text in $( )).
cat > "$WORK/scenario.sh" <<EOF
cd "$ROOT"
. setup/lib/ui.sh
. setup/lib/common.sh 2>/dev/null
ui_detect >/dev/null 2>&1
UI_FANCY=1
UI_ACCENT=\$'\033[38;5;35m'; UI_RESET=\$'\033[0m'; UI_DIM=\$'\033[2m'
UI_OK=\$'\033[1;32m'; UI_TICK='+'
exakit_step_group_begin "Step 3/4  Setup Utilities" 3
exakit_item_begin "Data Loader"
sleep 0.6
case "\$1" in
    hidden)  _a="\$(exakit_read_hidden "Database password for user sys")" ;;
    confirm) if confirm "Use it?" y; then _a=yes; else _a=no; fi ;;
    text)    _a="\$(prompt_text "Profile name" "starter-kit")" ;;
esac
printf 'ANSWER[%s]\n' "\$_a"
sleep 0.3
exakit_item_end 0
EOF

# Waits for the question, lets a second of bar frames go by, then answers.
# Prints: the bytes that arrived between the question and the answer, a
# separator, and everything.
cat > "$WORK/ptyrun.py" <<'EOF'
import os, pty, sys, select, time
env = dict(os.environ)
env['TERM'] = 'xterm-256color'
env['LC_ALL'] = 'en_US.UTF-8'
env.pop('NO_COLOR', None)
env.pop('EXAKIT_NO_FANCY', None)
script, kind, needle, answer = sys.argv[1], sys.argv[2], sys.argv[3].encode(), sys.argv[4].encode()
pid, fd = pty.fork()
if pid == 0:
    os.execvpe('/bin/bash', ['/bin/bash', script, kind], env)
    os._exit(1)
buf = b''
asked_at = None
between = b''
answered = False
deadline = time.time() + 30
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            d = os.read(fd, 65536)
        except OSError:
            break
        if not d:
            break
        buf += d
        if asked_at is not None and not answered:
            between += d
    if asked_at is None and needle in buf:
        asked_at = time.time()
        between = buf[buf.index(needle) + len(needle):]
    if asked_at is not None and not answered and time.time() - asked_at > 1.0:
        os.write(fd, answer + b'\r')
        answered = True
try:
    os.waitpid(pid, 0)
except OSError:
    pass
sys.stdout.buffer.write(between + b'\n=====\n' + buf)
EOF

run_kind() { # run_kind <kind> <needle> <answer> <label>
    _out="$(python3 "$WORK/ptyrun.py" "$WORK/scenario.sh" "$1" "$2" "$3" 2>&1)"
    _between="$(printf '%s' "$_out" | sed '/^=====$/,$d' | LC_ALL=C sed 's/\x1b\[[0-9;?]*[A-Za-z]//g')"
    _all="$(printf '%s' "$_out" | sed '1,/^=====$/d' | LC_ALL=C sed 's/\x1b\[[0-9;?]*[A-Za-z]//g')"
    case "$_all" in
        *"1/3  Data Loader"*) pass "$4: the bar ran before the question (the test is not vacuous)" ;;
        *) printf '  SKIP %s: no bar drew on this host - nothing to guard\n' "$4"; return 0 ;;
    esac
    case "$_all" in
        *"$2"*) pass "$4: the question was asked" ;;
        *) fail "$4: the question was never asked"; return 0 ;;
    esac
    case "$_between" in
        *"Data Loader"*) fail "$4: the bar drew over the question while it waited for the answer" ;;
        *) pass "$4: nothing drew over the question while it waited" ;;
    esac
    case "$_all" in
        *"ANSWER[$5]"*) pass "$4: the answer came through" ;;
        *) fail "$4: the answer did not come through" ;;
    esac
}

echo "== a hidden question asked from a subshell, as exapump_create_profile asks it"
run_kind hidden "(input hidden): " "secret" "hidden" "secret"
echo "== a yes/no question"
run_kind confirm "[Y/n]" "y" "confirm" "yes"
echo "== a text question asked from a subshell"
run_kind text "[starter-kit]" "mine" "text" "mine"

# THE BAR'S FRAME ON A REAL TERMINAL. Two lines: the count and the item's name,
# then the bar and the time at a fixed column; under the name, dim, what the
# item is doing now, cut to the width. When the item ends both lines go and its
# tick is left, its time in the same column. Replayed through a pty and a small
# terminal model (\r, \n, cursor up, erase line, erase below, the pending wrap
# of the last column, scrolling), at several widths and on a screen so short
# the frame has to scroll it.
cat > "$WORK/frame.sh" <<EOF
cd "$ROOT"
. setup/lib/ui.sh
. setup/lib/common.sh 2>/dev/null
ui_detect >/dev/null 2>&1
UI_FANCY=1
UI_ACCENT=\$'\033[38;5;35m'; UI_RESET=\$'\033[0m'; UI_DIM=\$'\033[2m'
UI_OK=\$'\033[1;32m'; UI_TICK='+'; UI_BAR_FULL='#'; UI_BAR_EMPTY='.'
exakit_step_group_begin "Step 3/4  Setup Utilities" 3
exakit_item_begin "Data Loader"
sleep 0.5
exakit_item_end 0
exakit_item_begin "\$1"
ui_spin_begin "Downloading and verifying the checksum of an artifact whose name is long enough to wrap any terminal narrower than two hundred columns, which it must not do on any terminal at all, however wide it is drawn"
sleep 1.5
ui_spin_end
if [ "\$2" = question ]; then
    ui_spin_begin "Waiting for the answer"
    sleep 0.6
    _a="\$(prompt_text "Profile name" "starter-kit")"
    printf 'ANSWER[%s]\n' "\$_a"
fi
exakit_item_end 0
EOF
cat > "$WORK/frame.py" <<'EOF'
import os, pty, re, select, struct, sys, time, fcntl, termios
cols, rows, name, mode = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4]
env = dict(os.environ, TERM='xterm-256color', COLUMNS=str(cols))
env.pop('NO_COLOR', None); env.pop('EXAKIT_NO_FANCY', None)
pid, fd = pty.fork()
if pid == 0:
    os.execvpe('/bin/bash', ['/bin/bash', sys.argv[5], name, mode], env)
    os._exit(1)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
buf = b''; mid = None; seen = None; answered = False
deadline = time.time() + 30
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try: d = os.read(fd, 65536)
        except OSError: break
        if not d: break
        buf += d
    if seen is None and b'downloading' in buf: seen = time.time()
    if seen is not None and mid is None and time.time() - seen > 0.6: mid = buf
    if mode == 'question' and not answered and b'[starter-kit]' in buf:
        time.sleep(0.5); os.write(fd, b'mine\r'); answered = True
try: os.waitpid(pid, 0)
except OSError: pass
def screen(data):
    s = data.decode('utf-8', 'replace')
    sc = [[' '] * cols for _ in range(rows)]
    y = x = 0; pend = False; lastcol = 0; i = 0
    def down():
        nonlocal y
        if y == rows - 1: sc.pop(0); sc.append([' '] * cols)
        else: y += 1
    while i < len(s):
        m = re.match(r'\x1b\[([?0-9;]*)([A-Za-z])', s[i:])
        if m:
            p, f = m.group(1), m.group(2); n = int(p) if p.isdigit() else 1
            if f == 'A': y = max(0, y - n); pend = False
            elif f == 'K': sc[y][x:] = [' '] * (cols - x)
            elif f == 'J':
                sc[y][x:] = [' '] * (cols - x)
                for yy in range(y + 1, rows): sc[yy] = [' '] * cols
            i += len(m.group(0)); continue
        c = s[i]; i += 1
        if c == '\x1b': continue
        if c == '\r': x = 0; pend = False
        elif c == '\n': pend = False; down()
        elif c >= ' ':
            if pend: x = 0; down(); pend = False
            sc[y][x] = c
            if x == cols - 1: pend = True; lastcol += 1
            else: x += 1
    return [''.join(l).rstrip() for l in sc], lastcol
for label, data in (('MID', mid or b''), ('END', buf)):
    lines, lastcol = screen(data)
    print('%s lastcol=%d' % (label, lastcol))
    for l in lines:
        if l: print('%s|%s' % (label, l))
EOF
frame_case() { # frame_case <cols> <rows> <name> <mode> <time-column> <label>
    _fo="$(python3 "$WORK/frame.py" "$1" "$2" "$3" "$4" "$WORK/frame.sh" 2>&1)"
    _fmid="$(printf '%s\n' "$_fo" | sed -n 's/^MID|//p')"
    _fend="$(printf '%s\n' "$_fo" | sed -n 's/^END|//p')"
    _fl1="$(printf '%s\n' "$_fmid" | grep '2/3  ' | tail -1)"
    if [ -z "$_fl1" ]; then
        printf '  SKIP %s: no bar drew on this host - nothing to check\n' "$6"; return 0
    fi
    _fl2="$(printf '%s\n' "$_fmid" | grep -A1 '2/3  ' | tail -1)"
    python3 - "$1" "$5" "$_fl1" "$_fl2" "$_fend" "$_fo" "$6" "$4" <<'PYEOF' > "$WORK/frame.verdict"
import sys
cols, tcol, l1, l2, end, raw, label, mode = int(sys.argv[1]), int(sys.argv[2]), *sys.argv[3:]
out = []
def check(ok, what): out.append(('ok   ' if ok else 'FAIL ') + label + ': ' + what)
check(l1.find('(') == tcol, 'the time is at column %d (found %d)' % (tcol, l1.find('(')))
bar = min(i for i in (l1.find('#'), l1.find('.')) if i >= 0)
check(bar == tcol - 21 or (cols < 50), 'the bar starts at column %d (found %d)' % (tcol - 21, bar))
check(l1.startswith('    2/3  '), 'the count and the name lead the first line')
check(l2.startswith(' ' * 9 + 'downloading'), 'the detail is the second line, under the name')
check(len(l2) <= cols - 1 and l2.endswith('…'), 'the detail is cut with an ellipsis before the last column (%d of %d)' % (len(l2), cols))
check(all(len(x) <= cols - 1 for x in raw.split('\n') if x.startswith(('MID|', 'END|')) for x in [x[4:]]), 'no line reaches the last column')
check('lastcol=0' in raw, 'nothing was ever written to the last column')
el = end.split('\n')
check(not any('2/3' in x or 'downloading' in x for x in el), 'both lines are gone when the item ends')
ticks = [x for x in el if x.startswith('    + ')]
check(len(ticks) == 2, 'two ticks are left (%d)' % len(ticks))
check(all(x.find('(') == tcol for x in ticks), 'each tick has its time in the bar time column')
if mode == 'question':
    check(any('Profile name' in x for x in el), 'the question stayed on screen')
    check(not any(x.strip() == '' for x in el[el.index(next(x for x in el if 'Setup Utilities' in x)) + 1:]), 'no blank row was left where the bar had been')
print('\n'.join(out))
PYEOF
    while IFS= read -r _fv; do
        case "$_fv" in
            "ok   "*) pass "${_fv#ok   }" ;;
            *) fail "${_fv#FAIL }" ;;
        esac
    done < "$WORK/frame.verdict"
}
echo "== the bar's two-line frame on a real terminal"
frame_case 100 30 "SQL Preprocessor" plain 65 "100 cols"
frame_case 100 30 "A much longer item name that goes on and on" plain 65 "100 cols, long name"
frame_case 60 30 "SQL Preprocessor" plain 52 "60 cols"
frame_case 200 30 "SQL Preprocessor" plain 65 "200 cols"
frame_case 100 4 "SQL Preprocessor" plain 65 "100 cols, a four-row screen that scrolls"
frame_case 100 30 "SQL Preprocessor" question 65 "100 cols, a question asked under the bar"


# A SPINNER LINE IS CUT TO THE WINDOW. The launcher download's live label (its
# words, then size, total and speed) is up to 74 columns: in a narrower window
# it wrapped, and every frame stacked one more copy of it. Cut with "…" before
# the last column, it stays one line however narrow the window is.
cat > "$WORK/spin.sh" <<EOF
cd "$ROOT"
. setup/lib/ui.sh
. setup/lib/common.sh 2>/dev/null
ui_detect >/dev/null 2>&1
UI_FANCY=1
UI_ACCENT=\$'\033[38;5;35m'; UI_RESET=\$'\033[0m'; UI_DIM=\$'\033[2m'
echo "downloading starts"
ui_spin_begin "Downloading Exasol launcher v2.5.0 · 227 / 227 MB · 112.3 MB/s"
sleep 1.5
ui_spin_end
echo "DONE"
EOF
spin_case() { # spin_case <cols> <cut:1|0>
    _so="$(python3 "$WORK/frame.py" "$1" 24 x plain "$WORK/spin.sh" 2>&1)"
    _sl="$(printf '%s\n' "$_so" | sed -n 's/^MID|//p' | grep 'Downloading Exasol')"
    if [ "$(printf '%s\n' "$_sl" | grep -c 'Downloading Exasol')" = 1 ]; then
        pass "$1 cols: the download spinner is one line on screen"
    else
        fail "$1 cols: the download spinner is one line on screen ($(printf '%s\n' "$_sl" | grep -c 'Downloading Exasol') copies)"
    fi
    case "$_so" in *"MID lastcol=0"*) pass "$1 cols: ...nothing reaches the last column" ;;
        *) fail "$1 cols: ...nothing reaches the last column ($(printf '%s\n' "$_so" | grep '^MID lastcol'))" ;; esac
    if [ "$(printf '%s' "$_sl" | python3 -c 'import sys; print(len(sys.stdin.read()))')" -le $(( $1 - 1 )) ]; then
        pass "$1 cols: ...cut to the window"
    else
        fail "$1 cols: ...cut to the window (${#_sl} columns)"
    fi
    [ "$2" = 1 ] || return 0
    case "$_sl" in *"…"*"s)") pass "$1 cols: ...its words end in …, its time kept" ;;
        *) fail "$1 cols: ...its words end in …, its time kept ($_sl)" ;; esac
}
echo "== a spinner line is cut to the window"
spin_case 60 1
spin_case 72 0
_so="$(python3 "$WORK/frame.py" 100 24 x plain "$WORK/spin.sh" 2>&1)"
case "$(printf '%s\n' "$_so" | sed -n 's/^MID|//p' | grep 'Downloading Exasol')" in
    *"112.3 MB/s ("*) pass "100 cols: the whole line, uncut" ;;
    *) fail "100 cols: the whole line, uncut" ;;
esac

printf '\n%s: %d passed, %d failed\n' "$(basename "$0")" "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]

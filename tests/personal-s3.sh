#!/usr/bin/env bash
# Hermetic S3-first launcher tests. No network, launcher execution or deployment.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# The launcher download's scratch folder goes under WORK too: the stubbed
# die() below cannot sweep it, and it used to pile up in the real TMPDIR.
TMPDIR="$WORK/tmp"; mkdir -p "$TMPDIR"; export TMPDIR
EXAKIT_BIN_DIR="$WORK/bin"
EXAKIT_PERSONAL_VERSION=2.3.0
EXAKIT_PERSONAL_REPO=exasol/exasol-personal
EXAKIT_FORCE_COMPONENT_INSTALL=1
EXAKIT_PERSONAL_DEPLOY_DIR="$WORK/deployment"
. "$ROOT/setup/lib/runtime-personal.sh"

PASS=0
FAIL=0
check() {
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); else
        FAIL=$((FAIL + 1)); printf 'FAIL %s: expected <%s>, got <%s>\n' "$1" "$2" "$3" >&2
    fi
}
manifest_version=2.3.0
pin="$(printf good-s3 | shasum -a 256 | awk '{print $1}')"
exakit_versions_value() {
    case "$1" in
        components.personal.version) printf '%s\n' "$manifest_version" ;;
        components.personal.s3.base_url) printf '%s\n' 'https://example.test/personal' ;;
        components.personal.s3.sha256.macos-arm64) printf '%s\n' "$pin" ;;
        components.personal.s3.sha256.linux-arm64) printf '%s\n' "$pin" ;;
    esac
}
# The stub above stands for the kit copy's own versions.json, which is where the
# launcher's pins are read from (exakit_versions_pin, SEC-13).
exakit_versions_pin() { exakit_versions_value "$@"; }
detect_os() { printf 'macos\n'; }
detect_arch() { printf 'arm64\n'; }
info() { :; }
ok() { :; }
warn() { :; }
_exakit_log_file() { :; }
error() { printf 'ERROR %s\n' "$*" >&2; }
die() { printf 'DIE %s\n' "$*" >&2; exit 1; }
exakit_install_command() { printf 'install-cmd\n'; }
ui_tilde() { printf '%s\n' "$1"; }
push_rollback() { :; }
ensure_path_hint() { :; }
exakit_reuse_ownership() { :; } # these download fixtures represent a kit-owned launcher
exakit_component_is_managed() { return 0; }
exakit_record_ownership() { :; }
personal_refuse_launcher_downgrade() { :; }
exakit_run_bounded() { return 0; }
exakit_unsigned_binary_hint() { return 1; }
sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }
verify_sha256_from_file() {
    expected="$(awk '{print $1}' "$2")"
    [ "$(sha256_of "$1")" = "$expected" ] || return 1
}
run_logged() { mkdir -p "$_tmp/release"; printf 'github-bin' > "$_tmp/release/exasol"; }
mode=success
s3_calls=0
github_calls=0
fetch_soft() {
    s3_calls=$((s3_calls + 1))
    case "$mode" in
        success) printf good-s3 > "$2" ;;
        mismatch) printf bad-s3 > "$2" ;;
        fail) return 1 ;;
    esac
}
fetch() {
    github_calls=$((github_calls + 1))
    case "$2" in
        */checksums.txt)
            archive="$(find "$_tmp" -name '*.tar.gz' -type f | head -1)"
            printf '%s  %s\n' "$(sha256_of "$archive")" "$(basename "$archive")" > "$2"
            ;;
        *) printf 'archive' > "$2" ;;
    esac
}

source_record="$(personal_s3_source)"
check 'S3 path uses version and native OS/arch' \
    'https://example.test/personal/macos/arm64/2.3.0/exasol' "${source_record%%$'\n'*}"
check 'S3 pin is the raw binary pin' "$pin" "${source_record##*$'\n'}"
detect_os() { printf 'wsl\n'; }
check 'WSL uses Linux S3 path' 'https://example.test/personal/linux/arm64/2.3.0/exasol' \
    "$(personal_s3_source | head -1)"
detect_os() { printf 'macos\n'; }

personal_install_launcher
check 'S3 success avoids GitHub' 0 "$github_calls"
check 'S3 raw binary installed' good-s3 "$(cat "$EXAKIT_PERSONAL_BIN")"

mode=mismatch
printf 'previous\n' > "$EXAKIT_PERSONAL_BIN"
_mm_rc=0
_mm_out="$( (info() { printf 'INFO %s\n' "$*"; }; personal_install_launcher) 2>&1 )" || _mm_rc=$?
check 'checksum mismatch stops the install (SEC-03)' 1 "$_mm_rc"
check '...without falling back to GitHub' 0 "$github_calls"
check 'unverified S3 binary never installed' previous "$(cat "$EXAKIT_PERSONAL_BIN")"
case "$_mm_out" in *EXAKIT_PERSONAL_S3=0*) _mm_says=yes ;; *) _mm_says=no ;; esac
check '...naming the explicit GitHub route' yes "$_mm_says"

mode=fail
personal_install_launcher
check 'S3 transfer failure falls back' 2 "$github_calls"
check 'GitHub binary installed after S3 failure' github-bin "$(cat "$EXAKIT_PERSONAL_BIN")"

EXAKIT_PERSONAL_VERSION=2.4.0
before="$s3_calls"
personal_install_launcher
check 'different target version skips stale S3 pin' "$before" "$s3_calls"
check 'different target version still uses GitHub' 4 "$github_calls"

# The opt-out: a network that blocks the bucket, or a user who wants the
# release path, sets EXAKIT_PERSONAL_S3=0 and S3 is never asked, for any
# version. The GitHub path is as verified, so nothing is lost.
EXAKIT_PERSONAL_VERSION=2.3.0
check 'EXAKIT_PERSONAL_S3=0 builds no S3 source' 1 "$(EXAKIT_PERSONAL_S3=0 personal_s3_source >/dev/null 2>&1; echo $?)"
mode=success
before="$s3_calls"
EXAKIT_PERSONAL_S3=0 personal_install_launcher
check 'EXAKIT_PERSONAL_S3=0 never touches S3' "$before" "$s3_calls"
check '...and installs the verified GitHub binary' github-bin "$(cat "$EXAKIT_PERSONAL_BIN")"
check '...after the archive and its checksums' 6 "$github_calls"

# The real fetch_soft, not the stub above: a miss must come back as a return
# code with no failure note, or every S3 miss that fell back to GitHub would
# leave exakit status reporting "Could not download exasol" as a failed step.
# A closed local port stands in for an unreachable bucket; nothing leaves the
# machine. Run in a subshell so common.sh cannot replace the stubs above.
note_verdict="$(
    HOME="$WORK/note-home" EXAKIT_HOME="$WORK/note-home/kit" EXAKIT_LOG_FILE="$WORK/note-home/log" \
    NO_COLOR=1 EXAKIT_NO_FANCY=1 bash -c '
        mkdir -p "$EXAKIT_HOME"
        . "'"$ROOT"'/setup/lib/common.sh" 2>/dev/null
        fetch_soft "https://127.0.0.1:9/personal/exasol" "$EXAKIT_HOME/../exasol" >/dev/null 2>&1
        rc=$?
        if [ -f "$EXAKIT_HOME/.last-failure" ]; then note=written; else note=none; fi
        printf "rc=%s note=%s" "$rc" "$note"'
)"
check 'a missed soft fetch is a return code with no failure note' 'rc=1 note=none' "$note_verdict"

# The soft download's budget is the short one: one retry of a transient error
# and none of a hard one, a 10 s handshake cap and a 20 s stall cap, where
# the hard fetch keeps its four tries and --retry-all-errors. A fake curl on
# PATH records the flags it was given; it also answers the capability probe
# (`curl --help all`) as a curl that knows --retry-all-errors, so the hard
# path has something to drop.
mkdir -p "$WORK/fakebin"
cat > "$WORK/fakebin/curl" <<'FAKE'
#!/bin/sh
case "$1" in --help) echo "--retry-all-errors"; exit 0 ;; esac
# The count first, then one [argument] per line: a quoted "--retry 1" would
# show as one line, and an empty argument (a quoted empty variable, which curl
# would take for a URL) as [].
{ printf 'argc=%s\n' "$#"; for a in "$@"; do printf '[%s]\n' "$a"; done; } > "${FAKE_CURL_ARGS:?}"
exit 7
FAKE
chmod +x "$WORK/fakebin/curl"
_curl_flags() { # _curl_flags <soft|hard> -> the flags the fetch handed to curl, one per line
    PATH="$WORK/fakebin:$PATH" FAKE_CURL_ARGS="$WORK/curl.$1.args" \
    HOME="$WORK/note-home" EXAKIT_HOME="$WORK/note-home/kit" EXAKIT_LOG_FILE="$WORK/note-home/log" \
    NO_COLOR=1 EXAKIT_NO_FANCY=1 bash -c '
        mkdir -p "$EXAKIT_HOME"
        . "'"$ROOT"'/setup/lib/common.sh" 2>/dev/null
        if [ "'"$1"'" = soft ]; then fetch_soft "https://example.invalid/x" "$EXAKIT_HOME/../x"
        else fetch_quiet "https://example.invalid/x" "$EXAKIT_HOME/../x"; fi' >/dev/null 2>&1
    cat "$WORK/curl.$1.args"
}
soft_args="$(_curl_flags soft)"
hard_args="$(_curl_flags hard)"
soft_flags="$(printf '%s\n' "$soft_args" | tr -d '[]' | tr '\n' ' ')"
hard_flags="$(printf '%s\n' "$hard_args" | tr -d '[]' | tr '\n' ' ')"
case "$soft_flags" in *"--retry 1 "*"--connect-timeout 10 "*"--speed-time 20 "*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); printf 'FAIL the soft fetch takes the short budget: got <%s>\n' "$soft_flags" >&2 ;; esac
case "$soft_flags" in *"--retry-all-errors"*) FAIL=$((FAIL + 1)); printf 'FAIL ...and does not retry hard errors: got <%s>\n' "$soft_flags" >&2 ;; *) PASS=$((PASS + 1)) ;; esac
case "$hard_flags" in *"--retry 3 "*"--retry-all-errors "*"--connect-timeout 15 "*"--speed-time 60 "*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); printf 'FAIL the hard fetch keeps its full budget: got <%s>\n' "$hard_flags" >&2 ;; esac
# The words reach curl as separate arguments and never as an empty one: a
# quoted "$_fetch_retry" would hand curl the one argument "--retry 1" (which it
# refuses) and a quoted empty "$_fetch_retry_all" an empty argument (which it
# takes for a URL), and the folded flags above would still read right.
check 'the soft fetch hands curl 17 arguments' 'argc=17' "$(printf '%s\n' "$soft_args" | sed -n 1p)"
check '...--retry and 1 as two of them' 'yes' "$(printf '%s\n' "$soft_args" | grep -qx '\[--retry\]' && printf '%s\n' "$soft_args" | grep -qx '\[1\]' && echo yes || echo no)"
check '...and none of them empty' '0' "$(printf '%s\n' "$soft_args" | grep -cx '\[\]')"
check 'the hard fetch hands curl 18 arguments' 'argc=18' "$(printf '%s\n' "$hard_args" | sed -n 1p)"
check '...and none of them empty' '0' "$(printf '%s\n' "$hard_args" | grep -cx '\[\]')"

# The header file: under a live label (exakit_fetch_live) the fetch hands curl
# `-D <file>` as two more arguments, and nothing else changes; unset, the
# command is the 17 arguments above.
live_args="$(PATH="$WORK/fakebin:$PATH" FAKE_CURL_ARGS="$WORK/curl.live.args" \
    HOME="$WORK/note-home" EXAKIT_HOME="$WORK/note-home/kit" EXAKIT_LOG_FILE="$WORK/note-home/log" \
    NO_COLOR=1 EXAKIT_NO_FANCY=1 bash -c '
        . "'"$ROOT"'/setup/lib/common.sh" 2>/dev/null
        _EXAKIT_FETCH_HEADERS="$EXAKIT_HOME/../x.headers" fetch_soft "https://example.invalid/x" "$EXAKIT_HOME/../x"' >/dev/null 2>&1
    cat "$WORK/curl.live.args")"
check 'with a header file the soft fetch hands curl 19 arguments' 'argc=19' "$(printf '%s\n' "$live_args" | sed -n 1p)"
check '...-D and the file as two of them' "[-D]|[$WORK/note-home/kit/../x.headers]" \
    "$(printf '%s\n' "$live_args" | grep -A1 -x '\[-D\]' | tr '\n' '|' | sed 's/|$//')"
check '...the rest exactly the 17 of before' \
    "$(printf '%s\n' "$soft_args" | sed 1d)" "$(printf '%s\n' "$live_args" | sed 1d | grep -vx '\[-D\]' | grep -vx "\[$WORK/note-home/kit/../x.headers\]")"

# --- The download's size, total and speed on the spinner line --------------
# What the screen says while the launcher downloads, and what it keeps after.
# A fake curl stands in for the server: it writes the response headers where
# -D says (a redirect, then the file's Content-Length, or none) and the body in
# timed pieces, so the size grows the way a real download's does. The shipping
# ui.sh, common.sh and runtime-personal.sh run on a real pty
# (tests/lib/tty-replay.py replays the bytes on a minimal terminal). Nothing
# leaves the machine and nothing large is written.
if command -v python3 >/dev/null 2>&1; then
# The replay answers 1 for a screen with no table, and grep 1 for no match:
# both are measured below, never fatal.
set +e
LW="$WORK/live"
mkdir -p "$LW/bin" "$LW/release"
# The GitHub archive: 3 MB that does not compress, holding an `exasol`.
head -c 3000000 /dev/urandom > "$LW/release/exasol" 2>/dev/null
( cd "$LW/release" && tar -czf "$LW/asset.tar.gz" exasol )
printf '%s  exasol-personal_macOS_arm64.tar.gz\n' "$(shasum -a 256 "$LW/asset.tar.gz" | awk '{print $1}')" > "$LW/checksums.txt"
# The S3 binary: 6,000,000 zero bytes, and its pin.
head -c 6000000 /dev/zero > "$LW/s3.bin"
LIVE_PIN="$(shasum -a 256 "$LW/s3.bin" | awk '{print $1}')"
cat > "$LW/bin/curl" <<'FAKE'
#!/bin/bash
case "$1" in --help) echo "--retry-all-errors"; exit 0 ;; esac
out=''; head=''; url=''
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift ;;
        -D) head="$2"; shift ;;
        --retry|--connect-timeout|--speed-limit|--speed-time|--proto|-C) shift ;;
        -*) ;;
        *) url="$1" ;;
    esac
    shift
done
printf '%s\n' "$url" >> "$FAKE_LW/urls"
case "$url" in
    *checksums.txt) src="$FAKE_LW/checksums.txt" ;;
    *.tar.gz) src="$FAKE_LW/asset.tar.gz" ;;
    *) [ "${FAKE_S3:-ok}" = ok ] || exit 22; src="$FAKE_LW/s3.bin" ;;
esac
[ "${FAKE_FAIL:-}" != all ] || exit 7
size=$(wc -c < "$src" | tr -d ' ')
if [ -n "$head" ]; then
    printf 'HTTP/2 302\r\nlocation: https://objects.example/x\r\ncontent-length: 0\r\n\r\n' > "$head"
    if [ "${FAKE_LEN:-known}" = known ]; then
        printf 'HTTP/2 200\r\ncontent-length: %s\r\n\r\n' "$size" >> "$head"
    else
        printf 'HTTP/2 200\r\ntransfer-encoding: chunked\r\n\r\n' >> "$head"
    fi
fi
: > "$out"
# Ten pieces, a quarter second apart: about 2.4 MB/s for the 6 MB file.
piece=$(( size / 10 + 1 )); i=0
while [ $(( i * piece )) -lt "$size" ]; do
    dd if="$src" bs="$piece" skip="$i" count=1 2>/dev/null >> "$out"
    i=$((i + 1))
    sleep "${FAKE_GAP:-0.25}"
done
exit 0
FAKE
chmod +x "$LW/bin/curl"
cat > "$LW/scenario.sh" <<EOF
cd "\$1"
export HOME="$LW/home" EXAKIT_HOME="$LW/home/.exasol-starter-kit" EXAKIT_LOG_FILE="$LW/home/setup.log"
export PATH="$LW/bin:\$PATH" FAKE_LW="$LW"
mkdir -p "\$EXAKIT_HOME"
. setup/lib/ui.sh
. setup/lib/common.sh 2>/dev/null
ui_detect >/dev/null 2>&1
UI_FANCY=1
UI_ACCENT=\$'\033[38;5;35m'; UI_RESET=\$'\033[0m'; UI_DIM=\$'\033[2m'; UI_BOLD=\$'\033[1m'
UI_OK=\$'\033[1;32m'; UI_TICK='✓'; UI_ARROW='→'
EXAKIT_PERSONAL_VERSION=2.5.0
EXAKIT_FORCE_COMPONENT_INSTALL=1
. setup/lib/runtime-personal.sh
exakit_versions_pin() {
    case "\$1" in
        components.personal.version) echo 2.5.0 ;;
        components.personal.s3.base_url) echo https://s3.example/personal ;;
        components.personal.s3.sha256.*) echo "$LIVE_PIN" ;;
    esac
}
detect_os() { echo macos; }
detect_arch() { echo arm64; }
personal_cli() { return 1; }
personal_legacy_receipts() { :; }
personal_refuse_launcher_downgrade() { :; }
exakit_record_ownership() { :; }
push_rollback() { :; }
ensure_path_hint() { :; }
personal_write_wrapper() { return 0; }
exakit_run_bounded() { return 0; }
exakit_unsigned_binary_hint() { return 1; }
manifest_set() { :; }
manifest_get() { return 1; }
echo \$\$ > "$LW/scenario.pid"
exakit_step_heading "Step 1/4  Exasol launcher"
personal_install_launcher
EOF
_live_run() { # _live_run <name> [VAR=value ...] — the scenario on a pty; the screen it leaves, the text it wrote
    _lr="$1"; shift
    rm -f "$LW/urls"
    env "$@" TTY_REPLAY_COLS=160 TTY_REPLAY_RAW="$LW/$_lr.raw" python3 "$ROOT/tests/lib/tty-replay.py" "$LW/scenario.sh" "$ROOT" > "$LW/$_lr.out" 2>&1
    sed -n '/^=== FINAL SCREEN ===$/,/^=== /p' "$LW/$_lr.out" | sed '1d;$d' | grep -v '^ *$' > "$LW/$_lr.screen"
}
_strays() { # processes still running from the scenario's folder (the animator, the fake curl)
    ps -axo pid=,command= 2>/dev/null | grep -F "$LW/" | grep -v grep | grep -v "ps -axo" || true
}
_progress_re='Downloading Exasol launcher v2\.5\.0 · [0-9]+ / 6 MB · [0-9]+\.[0-9] MB/s \([0-9]+s\)'
_tick_re='^ +✓ Exasol launcher v2\.5\.0 installed to ~/\.exasol-starter-kit/personal/bin/exasol \([0-9]+s\)$'

# S3, with a Content-Length.
_live_run s3
check 'S3: the spinner shows size / total and speed' yes \
    "$(grep -Eq "$_progress_re" "$LW/s3.raw" && echo yes || echo no)"
check '...then verifying checksum, after the last size' yes "$(python3 - "$LW/s3.raw" <<'PYCHK'
import re, sys
t = open(sys.argv[1], encoding='utf-8').read()
p = [m.start() for m in re.finditer(r'· \d+ / 6 MB', t)]
v = t.find('Downloading Exasol launcher v2.5.0 · verifying checksum (')
print('yes' if p and v > p[-1] else 'no')
PYCHK
)"
check '...the size reaches the total' yes "$(grep -q '· 6 / 6 MB' "$LW/s3.raw" && echo yes || echo no)"
check '...counting on from the download, not from 0s' yes "$(python3 - "$LW/s3.raw" <<'PYCHK'
import re, sys
t = open(sys.argv[1], encoding='utf-8').read()
d = [int(x) for x in re.findall(r'MB/s \((\d+)s\)', t)]
v = [int(x) for x in re.findall(r'verifying checksum \((\d+)s\)', t)]
print('yes' if d and v and v[0] >= max(d) and max(d) >= 2 else 'no')
PYCHK
)"
check '...the final screen is the heading and the one tick' 2 "$(wc -l < "$LW/s3.screen" | tr -d ' ')"
check '...the heading first' yes "$(sed -n 1p "$LW/s3.screen" | grep -q 'Step 1/4  Exasol launcher$' && echo yes || echo no)"
check '...and the tick line exactly as before' yes "$(sed -n 2p "$LW/s3.screen" | grep -Eq "$_tick_re" && echo yes || echo no)"
check '...with no MB/s, verifying or extracting left on it' 0 "$(grep -cE 'MB/s|verifying checksum|extracting| MB' "$LW/s3.screen")"
check '...the headers file went with the download' 0 "$(find "$LW/home" "${TMPDIR:-/tmp}" -name '*.headers' 2>/dev/null | wc -l | tr -d ' ')"
sleep 0.5
check '...and nothing of it is still running' '' "$(_strays)"

# S3 refused, GitHub archive, with no Content-Length: size and speed without a
# total, then verifying checksum, then extracting.
_live_run github FAKE_S3=fail FAKE_LEN=unknown
check 'GitHub: S3 was asked first' 3 "$(wc -l < "$LW/urls" | tr -d ' ')"
check '...the size and speed without a total' yes \
    "$(grep -Eq 'Downloading Exasol launcher v2\.5\.0 · [0-9]+ MB · [0-9]+\.[0-9] MB/s \(' "$LW/github.raw" && echo yes || echo no)"
check '...never a total it was not told' 0 "$(grep -c ' / [0-9]* MB' "$LW/github.raw")"
check '...and no size on the checksums file' 0 "$(grep -c 'verifying checksum ·' "$LW/github.raw")"
check '...then verifying checksum, then extracting' yes "$(python3 - "$LW/github.raw" <<'PYCHK'
import sys
t = open(sys.argv[1], encoding='utf-8').read()
p = t.rfind(' MB/s (')
v = t.find('Downloading Exasol launcher v2.5.0 · verifying checksum (')
x = t.find('Downloading Exasol launcher v2.5.0 · extracting (')
print('yes' if 0 <= p < v < x else 'no')
PYCHK
)"
check '...the final screen keeps only the S3 warning, the heading and the tick' yes "$(python3 - "$LW/github.screen" <<'PYCHK'
import re, sys
l = open(sys.argv[1], encoding='utf-8').read().splitlines()
ok = (len(l) == 3 and l[0].rstrip().endswith('Step 1/4  Exasol launcher')
      and "Could not download the launcher from Exasol's server" in l[1]
      and re.search(r'✓ Exasol launcher v2\.5\.0 installed to ~/\.exasol-starter-kit/personal/bin/exasol \(\d+s\)$', l[2]))
print('yes' if ok else 'no')
PYCHK
)"
check '...with no MB/s, verifying or extracting left on it' 0 "$(grep -cE 'MB/s|verifying checksum|extracting' "$LW/github.screen")"
sleep 0.5
check '...and nothing of it is still running' '' "$(_strays)"

# A download that fails: the error is said on a line of its own and nothing
# is left running.
_live_run fail FAKE_FAIL=all
check 'a failed download says so' yes "$(grep -q 'Download failed' "$LW/fail.screen" && echo yes || echo no)"
check '...with no progress words left beside it' 0 "$(grep -cE 'MB/s|verifying checksum|extracting' "$LW/fail.screen")"
sleep 0.5
check '...and nothing of it is still running' '' "$(_strays)"

# Ctrl-C in the middle of the download: the installer, its spinner and the
# download all go.
cat > "$LW/ctrlc.py" <<'PYINT'
import os, pty, sys, time, select
pid, fd = pty.fork()
if pid == 0:
    env = dict(os.environ); env['TERM'] = 'xterm-256color'; env['LC_ALL'] = 'C.UTF-8'
    env.pop('NO_COLOR', None); env.pop('EXAKIT_NO_FANCY', None)
    os.execvpe('/bin/bash', ['/bin/bash', sys.argv[1], sys.argv[2]], env)
buf = b''; sent = False; end = time.time() + 60
while time.time() < end:
    r, _, _ = select.select([fd], [], [], 0.1)
    if r:
        try: d = os.read(fd, 65536)
        except OSError: break
        if not d: break
        buf += d
    if not sent and b' MB/s' in buf:
        os.write(fd, b'\x03'); sent = True
try: _, st = os.waitpid(pid, 0)
except ChildProcessError: st = 0
print('sent' if sent else 'never-saw-progress')
PYINT
_int="$(FAKE_GAP=1 python3 "$LW/ctrlc.py" "$LW/scenario.sh" "$ROOT" 2>&1 | tail -1)"
check 'Ctrl-C lands while the size shows' sent "$_int"
sleep 1.5
check '...and nothing of it is still running' '' "$(_strays)"

# No terminal: the lines it always printed, no spinner words, no header file.
( FAKE_LW="$LW" bash "$LW/scenario.sh" "$ROOT" > "$LW/plain.out" 2>&1 < /dev/null )
check 'no terminal: no size, speed or phase words' 0 "$(grep -cE 'MB/s|verifying checksum|extracting|·' "$LW/plain.out")"
check '...the download line as before' 1 "$(grep -c 'Downloading Exasol launcher v2.5.0 from Exasol S3$' "$LW/plain.out")"
check '...and the tick' 1 "$(grep -cE 'Exasol launcher v2\.5\.0 installed to ~/\.exasol-starter-kit/personal/bin/exasol \([0-9]+s\)$' "$LW/plain.out")"
fi

# --- The same on Windows' side: Get-PersonalLauncherDownload ----------------
# pwsh on this pty, its own spinner, the real Get-ExakitFile -Soft fetching the
# S3 executable from a loopback server that answers HEAD with the size and
# sends the body in timed pieces. The GitHub run fakes the transfer and gives
# the HEAD a proxy that refuses it, so the size shows without a total.
# Nothing leaves the machine.
if command -v python3 >/dev/null 2>&1 && command -v pwsh >/dev/null 2>&1; then
set +e
PW="$WORK/livepw"
mkdir -p "$PW/zip"
head -c 6000000 /dev/zero > "$PW/s3.bin"
PW_PIN="$(shasum -a 256 "$PW/s3.bin" | awk '{print $1}')"
head -c 3000000 /dev/urandom > "$PW/zip/exasol.exe" 2>/dev/null
python3 -c 'import sys, zipfile; z = zipfile.ZipFile(sys.argv[1], "w", zipfile.ZIP_STORED); z.write(sys.argv[2], "exasol.exe"); z.close()' \
    "$PW/asset.zip" "$PW/zip/exasol.exe"
printf '%s  exasol-personal_Windows_x86_64.zip\n' "$(shasum -a 256 "$PW/asset.zip" | awk '{print $1}')" > "$PW/checksums.txt"
cat > "$PW/server.py" <<'PYSRV'
import os, sys, time, http.server, socketserver
data = open(sys.argv[1], 'rb').read()
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _head(self):
        self.send_response(200)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
    def do_HEAD(self): self._head()
    def do_GET(self):
        self._head()
        piece = len(data) // 10 + 1
        for i in range(0, len(data), piece):
            self.wfile.write(data[i:i + piece]); self.wfile.flush(); time.sleep(0.25)
    def do_CONNECT(self):
        self.send_response(502); self.end_headers()
class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
s = S(('127.0.0.1', 0), H)
open(sys.argv[2], 'w').write(str(s.server_address[1]))
s.serve_forever()
PYSRV
python3 "$PW/server.py" "$PW/s3.bin" "$PW/port" &
PW_SRV=$!
trap 'kill "$PW_SRV" 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$PW/port" ] && break; sleep 0.2; done
PW_PORT="$(cat "$PW/port" 2>/dev/null)"
cat > "$PW/scenario.ps1" <<EOF
param([string]\$Root, [string]\$Mode)
\$ErrorActionPreference = "Stop"
\$env:HOME = "$PW/home-\$Mode"; \$env:EXAKIT_HOME = "$PW/home-\$Mode/.exasol-starter-kit"
\$env:EXAKIT_FORCE_COMPONENT_INSTALL = "1"
\$env:HTTPS_PROXY = "http://127.0.0.1:$PW_PORT"; \$env:NO_PROXY = "127.0.0.1"
. (Join-Path \$Root "setup/lib/exakit-common.ps1")
. (Join-Path \$Root "setup/lib/runtime-personal.ps1")
\$script:UiFancy = \$true
Set-ExakitPalette
[System.Net.WebRequest]::DefaultWebProxy = New-Object System.Net.WebProxy("http://127.0.0.1:$PW_PORT", \$true)
\$script:BinDir = "$PW/home-\$Mode/.exasol-starter-kit/personal/bin"
\$script:PersonalBinPath = Join-Path \$script:BinDir "exasol.exe"
function Get-PersonalTargetVersion { "2.5.0" }
function Get-PersonalS3Source {
    param(\$Version)
    if (\$Mode -eq "github") { return \$null }
    return @{ Url = "http://127.0.0.1:$PW_PORT/s3/exasol.exe"; Sha256 = "$PW_PIN" }
}
function Set-ExakitReusedOwnership { param(\$Id, \$OwnedPath) }
function Test-ExakitComponentManaged { param(\$Id) return \$true }
function Set-ExakitComponentOwnership { param(\$Id, \$Ownership, \$OwnedPath) }
function Test-ExakitStdoutIsTerminal { return \$true }
if (\$Mode -eq "github") {
    function Get-ExakitFile {
        param(\$Url, \$Dest, [switch]\$Soft)
        \$src = "$PW/asset.zip"
        if (\$Dest -like "*checksums.txt") { \$src = "$PW/checksums.txt" }
        \$bytes = [System.IO.File]::ReadAllBytes(\$src)
        \$piece = [int][Math]::Floor(\$bytes.Length / 10) + 1
        \$f = [System.IO.File]::Create(\$Dest)
        try {
            for (\$i = 0; \$i -lt \$bytes.Length; \$i += \$piece) {
                \$f.Write(\$bytes, \$i, [Math]::Min(\$piece, \$bytes.Length - \$i)); \$f.Flush()
                Start-Sleep -Milliseconds 250
            }
        } finally { \$f.Dispose() }
    }
}
Write-ExakitStepHeading "Step 1/4  Exasol launcher"
Install-PersonalLauncher
EOF
cat > "$PW/scenario.sh" <<EOF
exec pwsh -NoProfile -File "$PW/scenario.ps1" -Root "\$1" -Mode "\${PW_MODE:-s3}"
EOF
_pw_run() { # _pw_run <mode> — a fresh kit home for each, with its manifest
    mkdir -p "$PW/home-$1/.exasol-starter-kit"
    printf '{}\n' > "$PW/home-$1/.exasol-starter-kit/manifest.json"
    env PW_MODE="$1" TTY_REPLAY_COLS=400 TTY_REPLAY_RAW="$PW/$1.raw" \
        python3 "$ROOT/tests/lib/tty-replay.py" "$PW/scenario.sh" "$ROOT" > "$PW/$1.out" 2>&1
    sed -n '/^=== FINAL SCREEN ===$/,/^=== /p' "$PW/$1.out" | sed '1d;$d' | grep -v '^ *$' > "$PW/$1.screen"
}
_pw_tick='^ +✓ Exasol launcher v2\.5\.0 installed to .*/\.exasol-starter-kit/personal/bin/exasol\.exe$'
_pw_run s3
check 'Windows S3: the spinner shows size / total and speed' yes \
    "$(grep -Eq 'Downloading Exasol launcher v2\.5\.0 · [0-9]+ / 6 MB · [0-9]+\.[0-9] MB/s \([0-9]+s\)' "$PW/s3.raw" && echo yes || echo no)"
check '...then verifying checksum, after the last size' yes "$(python3 - "$PW/s3.raw" <<'PYCHK'
import re, sys
t = open(sys.argv[1], encoding='utf-8').read()
p = [m.start() for m in re.finditer(r'· \d+ / 6 MB', t)]
v = t.find('Downloading Exasol launcher v2.5.0 · verifying checksum (')
print('yes' if p and v > p[-1] else 'no')
PYCHK
)"
check '...the final screen is the heading and the one tick' 2 "$(wc -l < "$PW/s3.screen" | tr -d ' ')"
check '...the tick line exactly as before' yes "$(sed -n 2p "$PW/s3.screen" | grep -Eq "$_pw_tick" && echo yes || echo no)"
check '...with no MB/s, verifying or extracting left on it' 0 "$(grep -cE 'MB/s|verifying checksum|extracting| MB' "$PW/s3.screen")"
_pw_run github
check 'Windows GitHub: the size and speed without a total' yes \
    "$(grep -Eq 'Downloading Exasol launcher v2\.5\.0 · [0-9]+ MB · [0-9]+\.[0-9] MB/s \(' "$PW/github.raw" && echo yes || echo no)"
check '...never a total it was not told' 0 "$(grep -c ' / [0-9]* MB' "$PW/github.raw")"
check '...and no size on the checksums file' 0 "$(grep -c 'verifying checksum ·' "$PW/github.raw")"
check '...then verifying checksum, then extracting' yes "$(python3 - "$PW/github.raw" <<'PYCHK'
import sys
t = open(sys.argv[1], encoding='utf-8').read()
p = t.rfind(' MB/s (')
v = t.find('Downloading Exasol launcher v2.5.0 · verifying checksum (')
x = t.find('Downloading Exasol launcher v2.5.0 · extracting (')
print('yes' if 0 <= p < v < x else 'no')
PYCHK
)"
check '...the final screen is the heading and the one tick' 2 "$(wc -l < "$PW/github.screen" | tr -d ' ')"
check '...the tick line exactly as before' yes "$(sed -n 2p "$PW/github.screen" | grep -Eq "$_pw_tick" && echo yes || echo no)"
check '...with no MB/s, verifying or extracting left on it' 0 "$(grep -cE 'MB/s|verifying checksum|extracting| MB' "$PW/github.screen")"
kill "$PW_SRV" 2>/dev/null; wait "$PW_SRV" 2>/dev/null
fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]

#!/usr/bin/env bash
# Driven by tests/lib/tty-replay.py under a real pty from tests/virtual-schemas.sh:
# `exakit source` at a terminal, one screen at a time - the picker
# (_exakit_vs_source_picker) or one source's menu (_exakit_vs_source_menu),
# shipping code, the keys from the replay. The engine and the actions are
# stand-ins: the engine answers the list and the card, and each action says
# one line naming itself (describe: sixty tables, more than a screen; remove:
# the source's folder gone). The scenario prints BEFORE THE MENU first, so the
# replay can tell the person's screen came back; the last line is the answer:
#   SOURCE RC=<rc> HELD=<EXAKIT_ALT_SCREEN_HELD left set, or empty>
#   SOURCE_MODE=picker (default) | menu
set -u
ROOT="$1"
W="$(mktemp -d "${TMPDIR:-/tmp}/source-menu.XXXXXX")"
export HOME="$W/home"; mkdir -p "$HOME"
EXAKIT_HOME="$W/kit"; EXAKIT_BIN_DIR="$W/bin"; mkdir -p "$EXAKIT_HOME/sources/sales" "$EXAKIT_BIN_DIR"
printf '{}\n' > "$EXAKIT_HOME/sources/sales/config.json"
. "$ROOT/setup/lib/ui.sh"; . "$ROOT/setup/lib/common.sh"; . "$ROOT/setup/lib/virtual-schemas.sh"
EXAKIT_LOG_FILE="$W/exakit.log"

exakit_vs_engine() {
    case "$1" in
        cards) printf 'RESULT {"sources": [{"name": "sales", "connector_name": "PostgreSQL", "ready": true, "reason": "ready", "tables": 60}]}\n' ;;
        card) printf 'RESULT {"name": "sales", "connector": "postgresql", "connector_name": "PostgreSQL", "status": "ready", "ready": true, "reason": "ready", "status_parts": ["ready", "60 tables"], "fix": null, "rows": [["Status", ""], ["Schema", "VS_SALES"], ["Host", "pg.example.com:5432"]], "address": [{"input": "host", "label": "Host", "value": "pg.example.com"}], "notes": [], "example": "SELECT * FROM VS_SALES.<table> LIMIT 10"}\n' ;;
    esac
}
cmd_source() {
    case "$1" in
        describe)
            _i=1
            while [ "$_i" -le 60 ]; do printf '  VS_SALES.TABLE_%02d (3 columns)\n' "$_i"; _i=$(( _i + 1 )); done ;;
        check) printf '  CHECKED sales: ready\n' ;;
        refresh) printf '  REFRESHED sales\n' ;;
        remove) rm -rf "$EXAKIT_HOME/sources/$2"; ok "$2 removed" ;;
        *) printf '  RAN %s %s\n' "$1" "$2" ;;
    esac
    exit 0
}

printf 'BEFORE THE MENU\n'
case "${SOURCE_MODE:-picker}" in
    menu) _exakit_vs_source_menu sales ;;
    *) _exakit_vs_source_picker ;;
esac
rc=$?
printf 'SOURCE RC=%s HELD=%s\n' "$rc" "${EXAKIT_ALT_SCREEN_HELD:-}"
rm -rf "$W"

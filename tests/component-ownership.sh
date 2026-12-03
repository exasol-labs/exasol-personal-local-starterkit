#!/usr/bin/env bash
# No real install or teardown: every resource and executable is a temporary fixture.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home" EXAKIT_HOME="$WORK/home/kit" EXAKIT_BIN_DIR="$WORK/home/bin"
export EXAKIT_VERSION_POLICY=pinned EXAKIT_NO_UPDATE_NOTICE=1 EXAKIT_NO_FANCY=1
unset EXAKIT_EXAPUMP_BIN EXAKIT_EXAPUMP_CONFIG_DIR EXAKIT_PERSONAL_BIN EXAKIT_PYEXASOL_VENV
mkdir -p "$EXAKIT_HOME" "$EXAKIT_BIN_DIR" "$HOME/.exapump"
export PATH="$EXAKIT_BIN_DIR:$PATH"
. "$ROOT/setup/lib/common.sh"
. "$ROOT/setup/lib/exapump.sh"
. "$ROOT/setup/lib/runtime-personal.sh"
. "$ROOT/setup/lib/pyexasol.sh"
PASS=0
check() { if [ "$2" != "$3" ]; then printf 'FAIL %s: expected <%s>, got <%s>\n' "$1" "$2" "$3" >&2; exit 1; fi; PASS=$((PASS+1)); }
info(){ :; }; ok(){ :; }; warn(){ :; }; info_step(){ :; }; ok_step(){ :; }
fetch(){ echo 'Unexpected download' >&2; return 91; }
run_logged(){ echo 'Unexpected installation' >&2; return 92; }
detect_arch(){ printf arm64; }
printf '{}\n' > "$EXAKIT_MANIFEST"
printf '#!/bin/sh\nexit 0\n' > "$EXAKIT_BIN_DIR/exasol"
chmod +x "$EXAKIT_BIN_DIR/exasol"
manifest_set installed_at fixture
check 'untracked shared launcher is unknown' unknown "$(exakit_component_ownership personal)"
exakit_reuse_ownership personal "$EXAKIT_BIN_DIR/exasol"
check 'reuse records user ownership' user "$(exakit_component_ownership personal)"
exakit_record_ownership personal kit "$EXAKIT_BIN_DIR/exasol"
exakit_reuse_ownership personal "$EXAKIT_BIN_DIR/exasol"
check 'repeat reuse retains kit receipt' kit "$(exakit_component_ownership personal)"
exakit_reuse_ownership personal "$HOME/another-exasol"
check 'different executable is user owned' user "$(exakit_component_ownership personal)"
check 'launcher receipt does not own database' unknown "$(exakit_component_ownership database)"

cat > "$EXAKIT_BIN_DIR/exapump" <<'BIN'
#!/bin/sh
printf 'exapump 0.14.0\n'
BIN
cat > "$EXAKIT_BIN_DIR/exasol" <<'BIN'
#!/bin/sh
printf 'Commands:\n  local  Install locally\n'
BIN
chmod +x "$EXAKIT_BIN_DIR/exapump" "$EXAKIT_BIN_DIR/exasol"
printf 'user profiles\n' > "$HOME/.exapump/config.toml"
exapump_before="$(shasum -a 256 "$EXAKIT_BIN_DIR/exapump")"
export EXAKIT_FORCE_COMPONENT_INSTALL=1
exapump_install
check 'exapump reused despite force flag' user "$(exakit_component_ownership exapump)"
# The user's launcher is never reused (0.3.1): the kit installs its own in the
# kit folder, asked for here through the download stub, and theirs is untouched.
exasol_before="$(shasum -a 256 "$EXAKIT_BIN_DIR/exasol")"
launcher_out="$( (detect_os(){ printf macos; }; personal_install_launcher) 2>&1 || true )"
check "the kit downloads its own launcher, not the one on PATH" yes "$(printf '%s' "$launcher_out" | grep -q 'Unexpected download' && echo yes || echo no)"
check "the user's launcher is untouched" "$exasol_before" "$(shasum -a 256 "$EXAKIT_BIN_DIR/exasol")"
check 'actual reused version recorded' 0.14.0 "$(manifest_get components.exapump.version)"
check 'reused binary unchanged' "$exapump_before" "$(shasum -a 256 "$EXAKIT_BIN_DIR/exapump")"
exakit_record_ownership exapump kit "$EXAKIT_BIN_DIR/exapump"
printf '\n# user replacement\n' >> "$EXAKIT_BIN_DIR/exapump"
check 'same-path user replacement is protected' user "$(exakit_component_ownership exapump)"
exakit_reuse_ownership exapump "$EXAKIT_BIN_DIR/exapump"
exapump_before="$(shasum -a 256 "$EXAKIT_BIN_DIR/exapump")"
check 'kit profile is private' "$EXAKIT_HOME/exapump/config.toml" "$EXAPUMP_CONFIG"
exapump_update
personal_update
check 'update leaves binary unchanged' "$exapump_before" "$(shasum -a 256 "$EXAKIT_BIN_DIR/exapump")"

# A broken user executable must not be removed and downloaded again.
printf '#!/bin/sh\nexit 1\n' > "$EXAKIT_BIN_DIR/exapump"
if exapump_install; then echo 'FAIL broken external executable was accepted' >&2; exit 1; fi
check 'broken reused binary preserved' yes "$([ -f "$EXAKIT_BIN_DIR/exapump" ] && echo yes)"
printf '#!/bin/sh\nprintf "exapump 0.14.0\\n"\n' > "$EXAKIT_BIN_DIR/exapump"

# A previously adopted Python may never become an install target on a rerun.
printf '#!/bin/sh\nprintf "2.4.1\\n"\n' > "$HOME/user-python"
chmod +x "$HOME/user-python"
pyexasol_existing_python(){ printf '%s' "$HOME/user-python"; }
pyexasol_install
check 'external driver adopted without a package install' user "$(exakit_component_ownership pyexasol)"
check 'external driver version recorded' 2.4.1 "$(manifest_get components.pyexasol.version)"
exakit_record_ownership pyexasol user "$HOME/user-python"
pyexasol_installed_version(){ printf 2.5.0; }
pyexasol_install
check 'driver remains user owned' user "$(exakit_component_ownership pyexasol)"
pyexasol_installed_version(){ :; }
if pyexasol_install; then echo 'FAIL broken reused driver was accepted' >&2; exit 1; fi

# A reused driver older than Exasol Personal needs (InvalidVersion on every import and export) is
# left alone: the kit installs its own beside it and never into the user's Python.
exakit_record_ownership pyexasol user "$HOME/user-python"
manifest_set components.pyexasol.python "$HOME/user-python"
pyexasol_installed_version(){ printf 2.3.1; }
printf '#!/bin/sh\nprintf "2.3.1\\n"\n' > "$HOME/user-python"
eval "$(declare -f run_logged | sed '1s/^run_logged/_ownership_run_logged/')"
run_logged(){ printf '%s\n' "$*" >> "$HOME/pyexasol-installs"; }
# A uv the kit vetted, as on a machine past the bootstrap: the CI runner has none on PATH, and finding one
# would mean a download, which this fixture refuses.
printf '#!/bin/sh\nexit 0\n' > "$HOME/vetted-uv"; chmod +x "$HOME/vetted-uv"
eval "$(declare -f exakit_ensure_uv | sed '1s/^exakit_ensure_uv/_ownership_ensure_uv/')"
exakit_ensure_uv(){ EXAKIT_UV_BIN="$HOME/vetted-uv"; return 0; }
pyexasol_install >/dev/null 2>&1 || true
check 'an older reused driver hands over to the kit' kit "$(exakit_component_ownership pyexasol)"
check '...which installs into its own environment' yes "$(grep -q 'pyexasol-venv' "$HOME/pyexasol-installs" && echo yes)"
check '...and never into the user'"'"'s Python' no "$(grep -q 'user-python' "$HOME/pyexasol-installs" && echo yes || echo no)"
eval "$(declare -f _ownership_run_logged | sed '1s/^_ownership_run_logged/run_logged/')"
eval "$(declare -f _ownership_ensure_uv | sed '1s/^_ownership_ensure_uv/exakit_ensure_uv/')"

exakit_version_table_targets(){ printf 'exapump\n'; }
exakit_component_available(){ printf 99.0.0; }
exakit_component_note(){ :; }
exakit_component_severity(){ :; }
exakit_component_supported(){ return 0; }
exakit_component_current(){ printf 0.14.0; }
exakit_versions_source(){ printf fixture; }
exakit_marketplace_addons(){ :; }
exakit_print_version_table --json > "$WORK/version.json"
python3 - "$WORK/version.json" <<'PY'
import json, sys
v = json.load(open(sys.argv[1]))
r = v['components'][0]
assert (r['ownership'], r['installed_by_kit'], r['status'], r['remedy']) == ('user', False, 'external', None), r
assert v['pending'] == 0, v
PY
PASS=$((PASS+1))

exakit_marketplace_installed_addons(){ :; }
exakit_marketplace_addons(){ printf 'future-addon|Future add-on\n'; }
exakit_service_ids(){ :; }
exakit_mcp_operation(){ :; }
_exakit_remove_installed_skills(){ :; }
exakit_remove_readonly_allowlist(){ :; }
personal_teardown(){ touch "$WORK/teardown"; rm -rf "$HOME/database"; }
manifest_set runtime.type personal
manifest_set runtime.deployment_dir "$HOME/database"
EXAKIT_PERSONAL_DEPLOY_DIR="$HOME/database"
exakit_record_ownership database user "$HOME/database"
exakit_record_ownership personal kit "$EXAKIT_BIN_DIR/exasol"
printf '\n# replaced by the user\n' >> "$EXAKIT_BIN_DIR/exasol"
mkdir -p "$HOME/database" "$EXAKIT_HOME/user-env" "$EXAKIT_HOME/exapump"
touch "$HOME/database/data" "$EXAKIT_HOME/user-env/keep" "$EXAKIT_HOME/exapump/config.toml" "$EXAKIT_BIN_DIR/exakit"
exakit_record_ownership pyexasol user "$EXAKIT_HOME/user-env"
exakit_record_ownership future-addon user "$EXAKIT_HOME/broken-user-addon"
mkdir -p "$EXAKIT_HOME/broken-user-addon"
touch "$EXAKIT_HOME/broken-user-addon/user-data"
_exakit_uninstall_component database 0
check 'selective uninstall keeps reused database' no "$([ -e "$WORK/teardown" ] && echo yes || echo no)"
exakit_uninstall_run 1
check 'dry run keeps kit config' yes "$([ -f "$EXAKIT_HOME/exapump/config.toml" ] && echo yes)"
exakit_uninstall_run 0
check 'full uninstall never tears down user database' no "$([ -e "$WORK/teardown" ] && echo yes || echo no)"
check 'database data retained' yes "$([ -e "$HOME/database/data" ] && echo yes)"
check 'external resource inside kit home retained' yes "$([ -e "$EXAKIT_HOME/user-env/keep" ] && echo yes)"
check 'broken user add-on retained without an installed probe' yes "$([ -e "$EXAKIT_HOME/broken-user-addon/user-data" ] && echo yes)"
check 'user exapump retained' yes "$([ -e "$EXAKIT_BIN_DIR/exapump" ] && echo yes)"
check 'user launcher retained' yes "$([ -e "$EXAKIT_BIN_DIR/exasol" ] && echo yes)"
check 'user profile retained' 'user profiles' "$(cat "$HOME/.exapump/config.toml")"
check 'kit profile removed' no "$([ -e "$EXAKIT_HOME/exapump/config.toml" ] && echo yes || echo no)"
check 'kit entrypoint removed' no "$([ -e "$EXAKIT_BIN_DIR/exakit" ] && echo yes || echo no)"

# With explicit kit receipts, the same paths are removable.
printf '{}\n' > "$EXAKIT_MANIFEST"
manifest_set installed_at fixture
manifest_set runtime.type personal
exakit_record_ownership database kit "$HOME/database"
exakit_record_ownership personal kit "$EXAKIT_BIN_DIR/exasol"
EXAKIT_EXAPUMP_BIN="$HOME/kit-owned-custom-exapump"
cp "$EXAKIT_BIN_DIR/exapump" "$EXAKIT_EXAPUMP_BIN"
exakit_record_ownership exapump kit "$EXAKIT_EXAPUMP_BIN"
exakit_uninstall_run 0
check 'owned database teardown called' yes "$([ -e "$WORK/teardown" ] && echo yes)"
check 'owned launcher removed' no "$([ -e "$EXAKIT_BIN_DIR/exasol" ] && echo yes || echo no)"
check 'owned custom exapump removed' no "$([ -e "$EXAKIT_EXAPUMP_BIN" ] && echo yes || echo no)"
check 'same-named user binary at default path retained' yes "$([ -e "$EXAKIT_BIN_DIR/exapump" ] && echo yes || echo no)"
# AN INSTALL FROM BEFORE RECEIPTS (every kit up to 0.2.4, audit LCY-01): no
# `*.ownership` key anywhere, only what the old kit recorded about its own
# install. Answering "unknown" here made `exakit update` skip the launcher,
# the database and exapump of every existing install and report "current".
mkdir -p "$EXAKIT_HOME" "$EXAKIT_BIN_DIR"
printf '{}\n' > "$EXAKIT_MANIFEST"
manifest_set installed_at fixture
printf '#!/bin/sh\nexit 0\n' > "$EXAKIT_BIN_DIR/exasol"; chmod +x "$EXAKIT_BIN_DIR/exasol"
printf '#!/bin/sh\nexit 0\n' > "$EXAKIT_BIN_DIR/exapump"; chmod +x "$EXAKIT_BIN_DIR/exapump"
unset EXAKIT_EXAPUMP_BIN
mkdir -p "$HOME/legacy-deployment"
EXAKIT_PERSONAL_DEPLOY_DIR="$HOME/legacy-deployment"
manifest_set runtime.type personal
manifest_set runtime.launcher "$EXAKIT_BIN_DIR/exasol"
manifest_set runtime.deployment_dir "$HOME/legacy-deployment"
manifest_set components.exapump.path "$EXAKIT_BIN_DIR/exapump"
manifest_set components.mcp_server.version 1.9.0
check 'pre-receipt: the kit launcher is the kit'"'"'s' kit "$(exakit_component_ownership personal)"
check 'pre-receipt: the database its launcher deployed is the kit'"'"'s' kit "$(exakit_component_ownership database)"
check 'pre-receipt: the kit exapump is the kit'"'"'s' kit "$(exakit_component_ownership exapump)"
check 'pre-receipt: the MCP server it recorded is the kit'"'"'s' kit "$(exakit_component_ownership mcp)"
check 'pre-receipt: so update manages the launcher' yes "$(exakit_component_is_managed personal && echo yes)"
exakit_reuse_ownership personal "$EXAKIT_BIN_DIR/exasol"
exakit_reuse_ownership database "$HOME/legacy-deployment"
check 'pre-receipt: an installer re-run writes the kit receipt, never "user"' kit "$(manifest_get components.personal.ownership)"
check '...for the database too' kit "$(manifest_get runtime.ownership)"
# Never by PATH: a launcher the old kit recorded somewhere else is the user's.
printf '{}\n' > "$EXAKIT_MANIFEST"
manifest_set runtime.type personal
manifest_set runtime.launcher "$HOME/their-own/exasol"
manifest_set runtime.deployment_dir "$HOME/legacy-deployment"
check 'pre-receipt: a launcher outside the kit bin stays unknown' unknown "$(exakit_component_ownership personal)"
check '...and so does the database it deployed' unknown "$(exakit_component_ownership database)"
check 'pre-receipt: an explicit user receipt is never overridden' user "$(manifest_set components.exapump.ownership user; manifest_set components.exapump.path "$EXAKIT_BIN_DIR/exapump"; exakit_component_ownership exapump)"
# The receipt a re-run writes names only the path the old kit recorded (#40):
# the copy found first on PATH can be the user's own. Twin of the Windows check
# in component-ownership-ps.ps1, where Get-ExapumpCli answers the PATH copy.
printf '{}\n' > "$EXAKIT_MANIFEST"
manifest_set installed_at fixture
manifest_set components.exapump.path "$EXAKIT_BIN_DIR/exapump"
printf '#!/bin/sh\nexit 0\n' > "$HOME/user-first-on-path-exapump"; chmod +x "$HOME/user-first-on-path-exapump"
check 'pre-receipt: the exapump the old kit recorded is the kit'"'"'s' kit "$(exakit_component_ownership exapump)"
exakit_reuse_ownership exapump "$HOME/user-first-on-path-exapump"
check 'pre-receipt: a user copy elsewhere gets no kit receipt' user "$(manifest_get components.exapump.ownership)"
printf '{}\n' > "$EXAKIT_MANIFEST"
manifest_set installed_at fixture
manifest_set components.exapump.path "$EXAKIT_BIN_DIR/exapump"
exakit_reuse_ownership exapump "$EXAKIT_BIN_DIR/exapump"
check '...while the recorded path still gets the kit receipt' kit "$(manifest_get components.exapump.ownership)"
rm -f "$HOME/user-first-on-path-exapump"

# THE KIT'S OWN uv (audit UPG-06): kits 0.2.3 to 0.2.5 installed the pinned,
# verified uv into the kit's bin folder and recorded only path, version and
# managed=true - no receipt - so it read "unknown" and `exakit update` never
# moved it again. That record plus the exact bytes of the pinned release's uv
# is the kit's; a uv the user put at the same path (other bytes), a symlink, a
# uv elsewhere or a record that does not say managed stays out of the kit's hands.
# The release table is asked for this fixture's bytes; its real entries are
# spot-checked against the archives at the end.
eval "$(declare -f exakit_uv_binary_sha256 | sed '1s/^exakit_uv_binary_sha256/_real_uv_binary_sha256/')"
printf '#!/bin/sh\nprintf "uv 0.13.7 (fixture release)\\n"\n' > "$HOME/uv-0.13.7-release"
exakit_uv_binary_sha256(){
    if [ "$1" = "uv-0.13.7-$(exakit_uv_platform)" ]; then sha256_of "$HOME/uv-0.13.7-release"; else _real_uv_binary_sha256 "$1"; fi
}
uv_025_record() { # the components.uv record kits 0.2.3 to 0.2.5 wrote
    printf '{"kit":{"version":"0.2.5"},"installed_at":"fixture","components":{"uv":{"path":"%s","version":"%s","managed":%s}}}\n' \
        "${1:-$EXAKIT_BIN_DIR/uv}" "${2:-0.13.7}" "${3:-true}" > "$EXAKIT_MANIFEST"
}
rm -f "$EXAKIT_BIN_DIR/uv"; cp "$HOME/uv-0.13.7-release" "$EXAKIT_BIN_DIR/uv"; chmod +x "$EXAKIT_BIN_DIR/uv"
uv_025_record
check 'uv a 0.2.5 kit installed (pinned bytes, managed) is the kit'"'"'s' kit "$(exakit_component_ownership uv)"
check '...so update manages it' yes "$(exakit_component_is_managed uv && echo yes || echo no)"
uv_025_record "$EXAKIT_BIN_DIR/uv" 0.13.6
check 'a recorded version whose release bytes differ is not the kit'"'"'s' unknown "$(exakit_component_ownership uv)"
uv_025_record "$EXAKIT_BIN_DIR/uv" 0.13.7 false
check 'a record that does not say managed is not the kit'"'"'s' unknown "$(exakit_component_ownership uv)"
uv_025_record "$HOME/homebrew/bin/uv"
check 'a uv recorded outside the kit bin folder stays the user'"'"'s' unknown "$(exakit_component_ownership uv)"
uv_025_record
printf '\n# the user'"'"'s own uv build\n' >> "$EXAKIT_BIN_DIR/uv"
check 'a uv with other bytes at the kit path stays the user'"'"'s' unknown "$(exakit_component_ownership uv)"
rm -f "$EXAKIT_BIN_DIR/uv"; ln -s "$HOME/uv-0.13.7-release" "$EXAKIT_BIN_DIR/uv"
check 'a symlink at the kit path (pipx and the like) stays the user'"'"'s' unknown "$(exakit_component_ownership uv)"
# A uv the kit installs now carries a receipt: `exakit update uv` (and the
# install's bootstrap) record it, and a later user replacement voids it.
rm -f "$EXAKIT_BIN_DIR/uv"
uv_025_record "$EXAKIT_BIN_DIR/uv" 0.13.6 false
eval "$(declare -f exakit_uv_install_pinned | sed '1s/^exakit_uv_install_pinned/_ownership_uv_install_pinned/')"
eval "$(declare -f exakit_uv_report | sed '1s/^exakit_uv_report/_ownership_uv_report/')"
exakit_uv_install_pinned(){ printf '#!/bin/sh\nprintf "uv 0.13.8 (fixture install)\\n"\n' > "$EXAKIT_BIN_DIR/uv"; chmod +x "$EXAKIT_BIN_DIR/uv"; }
exakit_uv_report(){ printf 'none|||0.13.4\n'; }
exakit_uv_update >/dev/null 2>&1
check 'a uv the kit installs gets the kit receipt' kit "$(manifest_get components.uv.ownership)"
check '...naming its own path' "$EXAKIT_BIN_DIR/uv" "$(manifest_get components.uv.ownership_path)"
check '...so it is the kit'"'"'s' kit "$(exakit_component_ownership uv)"
printf '\n# uv self update by the user\n' >> "$EXAKIT_BIN_DIR/uv"
check 'the user replacing the kit'"'"'s uv makes it theirs' user "$(exakit_component_ownership uv)"
# A uv the kit only found (no install in this process) gets no receipt.
printf '{"installed_at":"fixture"}\n' > "$EXAKIT_MANIFEST"
_EXAKIT_UV_KIT_INSTALLED=0
EXAKIT_UV_BIN="$EXAKIT_BIN_DIR/uv" exakit_uv_record_manifest
check 'a uv the kit found at its path gets no kit receipt' none "$(manifest_get components.uv.ownership 2>/dev/null || echo none)"
eval "$(declare -f _ownership_uv_install_pinned | sed '1s/^_ownership_uv_install_pinned/exakit_uv_install_pinned/')"
eval "$(declare -f _ownership_uv_report | sed '1s/^_ownership_uv_report/exakit_uv_report/')"
eval "$(declare -f _real_uv_binary_sha256 | sed '1s/^_real_uv_binary_sha256/exakit_uv_binary_sha256/')"
unset EXAKIT_UV_BIN _EXAKIT_UV_VETTED _EXAKIT_UV_KIT_INSTALLED
# The real table: the uv binary of each pinned release, by platform. Spot
# checks against the archives' bytes (0.13.7 is what 0.2.4/0.2.5 installed).
check 'release table: uv 0.13.7 macOS arm64' 0f333833a6d011710d3edc0e45b55d3d934aef15bb83a25b29848c241ac513b4 "$(exakit_uv_binary_sha256 uv-0.13.7-macos-aarch64)"
check 'release table: uv 0.13.7 Linux x86_64' 4b5e59bc557ff2cd70934beb59d0eaa92820702853d49f0066b50aa11a8f0c52 "$(exakit_uv_binary_sha256 uv-0.13.7-linux-x86_64)"
check 'release table: an unpinned release has no entry' '' "$(exakit_uv_binary_sha256 uv-0.13.5-linux-x86_64)"
# The advertised uv is in the table for every platform: a full uninstall keeps
# uv but removes its receipt, and the next install could tell the kit's own uv
# from the user's only by this table (it recorded 0.13.9 as not the kit's).
_uv_adv="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["components"]["uv"]["version"])' "$ROOT/versions.json")"
_uv_missing=""
for _uv_pf in linux-aarch64 linux-x86_64 macos-aarch64 macos-x86_64 windows-x86_64; do
    [ -n "$(exakit_uv_binary_sha256 "uv-$_uv_adv-$_uv_pf")" ] || _uv_missing="$_uv_missing $_uv_pf"
done
check "release table: the advertised uv $_uv_adv is listed for every platform" "" "$_uv_missing"
rm -f "$EXAKIT_BIN_DIR/uv"

# AN ADD-ON KIT 0.2.5 INSTALLED (audit UPG-01): 0.2.5 recorded Dash Server and
# JSON Tables with no ownership key. The shell reads the venv under the kit home
# as the kit's; the Python add-on modules must give the same answer, or the kit
# lists the add-on as its own and then refuses to update or remove it.
python_owner() {
    python3 - "$ROOT/marketplace" "$EXAKIT_MANIFEST" "$1" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from runtime import Manifest
print(Manifest(Path(sys.argv[2])).get(f"components.{sys.argv[3]}.ownership") or "none")
PY
}
printf '{"kit":{"version":"0.2.5"},"components":{"dash_server":{"version":"0.2.1","venv":"%s","python":"%s","command":"%s","port":5100,"instance":"%s"},"json_tables":{"version":"0.4.1","venv":"%s","python":"%s","engine":"%s","command":"%s"}}}\n' \
    "$EXAKIT_HOME/dash-server-venv" "$EXAKIT_HOME/dash-server-venv/bin/python" "$EXAKIT_BIN_DIR/dash-server" \
    "$EXAKIT_HOME/dash-server/instance" "$EXAKIT_HOME/json-tables-venv" "$EXAKIT_HOME/json-tables-venv/bin/python" \
    "$EXAKIT_HOME/json-tables/libexec/json_to_parquet" "$EXAKIT_BIN_DIR/exasol-json-tables" > "$EXAKIT_MANIFEST"
check '0.2.5 add-on receipt: the shell reads Dash Server as the kit'"'"'s' kit "$(exakit_component_ownership dash-server)"
check '...and so do the add-on modules' kit "$(python_owner dash_server)"
check '0.2.5 add-on receipt: JSON Tables in the shell' kit "$(exakit_component_ownership json-tables)"
check '...and in the add-on modules' kit "$(python_owner json_tables)"
manifest_set components.json_tables.venv "$HOME/their-own/venv"
manifest_set components.json_tables.python "$HOME/their-own/venv/bin/python"
manifest_set components.json_tables.engine "$HOME/their-own/json_to_parquet"
check 'a receipt naming a venv outside the kit home stays unknown in the shell' unknown "$(exakit_component_ownership json-tables)"
check '...and unowned in the add-on modules' none "$(python_owner json_tables)"

# THE OTHER TWO ADD-ONS KIT 0.2.5 INSTALLED (audit STA-01): the Scheduler
# recorded version, engine, db_user, schema (only its engine under the kit
# home); the VS Code extension recorded version, extension_id, code_cli
# (nothing under the kit home: that shape with no ownership key is the kit's).
# Every fixture is asked of all three readers - bash, PowerShell (when pwsh is
# on PATH; EXAKIT_REQUIRE_PS=1 makes it mandatory) and Python - and they must
# give the same answer.
cat > "$WORK/owners.ps1" <<'PS1'
param([string]$Root, [string]$Manifest, [string]$KitHome, [string[]]$Ids)
$ErrorActionPreference = 'Stop'
$tokens = $null; $parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'setup/lib/exakit-common.ps1'), [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw "exakit-common.ps1 parse errors: $parseErrors" }
foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Extent.Text -match '^\s*(function|filter)\s' }, $true)) {
    Invoke-Expression $fn.Extent.Text
}
$script:ExakitHome = $KitHome
$script:BinDir = Join-Path $KitHome 'no-bin'
$script:doc = Get-Content -Raw -LiteralPath $Manifest | ConvertFrom-Json
function Get-ExakitManifestValue([string]$Path) {
    $node = $script:doc
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $node -or -not $node.PSObject.Properties[$part]) { return $null }
        $node = $node.$part
    }
    return $node
}
foreach ($id in $Ids) { Write-Output (Get-ExakitComponentOwnership $id) }
PS1
_ps_runner=""
if command -v pwsh >/dev/null 2>&1; then _ps_runner=pwsh
elif [ "${EXAKIT_REQUIRE_PS:-0}" = 1 ]; then echo 'FAIL pwsh is required (EXAKIT_REQUIRE_PS=1) and not on PATH' >&2; exit 1
else echo '  skip PowerShell ownership answers: pwsh is not on PATH'; fi
ps_owner() {
    [ -n "$_ps_runner" ] || return 0
    "$_ps_runner" -NoProfile -NonInteractive -File "$WORK/owners.ps1" -Root "$ROOT" -Manifest "$EXAKIT_MANIFEST" \
        -KitHome "$EXAKIT_HOME" -Ids "$1" | tr -d '\r'
}
# agree <label> <add-on id> <expected: kit|user|unknown>
agree() {
    _ag_key="$(printf '%s' "$2" | tr '-' '_')"
    check "$1 (bash)" "$3" "$(exakit_component_ownership "$2")"
    _ag_py="$(python_owner "$_ag_key")"; [ "$_ag_py" = none ] && _ag_py=unknown
    check "$1 (Python)" "$3" "$_ag_py"
    [ -z "$_ps_runner" ] || check "$1 (PowerShell)" "$3" "$(ps_owner "$2")"
}
write_025_receipts() { # the exact receipts 0.2.5 wrote, plus an optional extra JSON per add-on
    printf '{"kit":{"version":"0.2.5"},"installed_at":"fixture","components":{"exasol_scheduler":{"version":"0.4.1","engine":"%s","db_user":"scheduler_svc","schema":"SCHED","bootstrap_revoked":true,"validated":true%s},"exasol_vscode":{"version":"1.9.1","extension_id":"exasol.exasol-vscode","code_cli":"/usr/local/bin/code","validated":true%s}}}\n' \
        "${3:-$EXAKIT_HOME/exasol-scheduler/libexec/exasol_scheduler}" "${1:-}" "${2:-}" > "$EXAKIT_MANIFEST"
}
write_025_receipts
agree '0.2.5 Scheduler receipt (engine under the kit home) is the kit'"'"'s' exasol-scheduler kit
agree '0.2.5 VS Code extension receipt (its exact shape) is the kit'"'"'s' exasol-vscode kit
write_025_receipts ',"ownership":"user"' ',"ownership":"user"'
agree 'a Scheduler receipt saying ownership user stays the user'"'"'s' exasol-scheduler user
agree 'a VS Code receipt saying ownership user stays the user'"'"'s' exasol-vscode user
write_025_receipts ',"ownership":"unknown"' ',"ownership":"unknown"'
agree 'a Scheduler receipt saying ownership unknown is never adopted' exasol-scheduler unknown
agree 'a VS Code receipt saying ownership unknown is never adopted' exasol-vscode unknown
write_025_receipts '' '' "$EXAKIT_HOME-other/exasol-scheduler/libexec/exasol_scheduler"
agree 'an engine in a sibling folder whose name starts with the kit home is not the kit'"'"'s' exasol-scheduler unknown
printf '{"components":{"exasol_vscode":{"version":"1.9.1","extension_id":"exasol.exasol-vscode"}}}\n' > "$EXAKIT_MANIFEST"
agree 'a VS Code receipt without code_cli is not the 0.2.5 shape' exasol-vscode unknown

# A KEPT ADD-ON NEVER ANSWERS "removed" (audit STA-01): `exakit uninstall
# <id> --yes` on an add-on the kit did not install said "removed" with exit 0
# while everything stayed. Kept is "something remains": exit 1, and it says
# that nothing was removed. A preview of the same is exit 0.
mkdir -p "$EXAKIT_HOME/exasol-scheduler/libexec"
printf '#!/bin/sh\nexit 0\n' > "$EXAKIT_HOME/exasol-scheduler/libexec/exasol_scheduler"
printf '#!/bin/sh\nexit 0\n' > "$EXAKIT_BIN_DIR/exasol-scheduler"
chmod +x "$EXAKIT_HOME/exasol-scheduler/libexec/exasol_scheduler" "$EXAKIT_BIN_DIR/exasol-scheduler"
write_025_receipts ',"ownership":"user"'
_kept_cli() {
    _kc_rc=0
    _kc_out="$(EXAKIT_NO_UPDATE_NOTICE=1 TERM=dumb /bin/bash "$ROOT/setup/exakit" uninstall exasol-scheduler "$@" 2>&1)" || _kc_rc=$?
    printf '%s|%s' "$_kc_rc" "$(printf '%s' "$_kc_out" | sed 's/\x1b\[[0-9;]*m//g' | tr '\n' ' ')"
}
_kept="$(_kept_cli --yes)"
check 'kept add-on: uninstall --yes exits 1' 1 "${_kept%%|*}"
case "${_kept#*|}" in *"Nothing was removed"*) _k=says ;; *) _k="${_kept#*|}" ;; esac
check '...and says nothing was removed' says "$_k"
case "${_kept#*|}" in *"exasol-scheduler removed"*) _k=claims ;; *) _k=never ;; esac
check '...and never claims removed' never "$_k"
check '...and the launcher is still there' yes "$([ -e "$EXAKIT_BIN_DIR/exasol-scheduler" ] && echo yes || echo no)"
check '...and so is the receipt' user "$(manifest_get components.exasol_scheduler.ownership)"
_kept="$(_kept_cli --dry-run)"
check 'kept add-on: the preview exits 0' 0 "${_kept%%|*}"
case "${_kept#*|}" in *"Nothing would be removed"*) _k=says ;; *) _k="${_kept#*|}" ;; esac
check '...and says nothing would be removed' says "$_k"

# A LAUNCHER OF THE USER'S IN ~/.local/bin THAT IS NOT ON PATH (#41). That folder
# is not on a fresh macOS PATH, so `command -v exasol` missed a launcher the
# user put there: the install wrote over it and gave it a kit receipt, and the
# uninstall then removed it. The kit's own launcher now always goes to the kit
# folder (0.3.1), so theirs is left as it is, whether or not it is new enough,
# and gets no receipt. The download is reached: the stub ends the run and leaves
# a mark. Twin of the off-PATH checks in component-ownership-ps.ps1.
_offpath_install() { # <launcher body> -> what the install did; the launcher stays at $EXAKIT_BIN_DIR/exasol
    printf '{}\n' > "$EXAKIT_MANIFEST"; manifest_set installed_at fixture
    rm -f "$WORK/would-download" "$EXAKIT_PERSONAL_BIN"
    printf '#!/bin/sh\n%s\n' "$1" > "$EXAKIT_BIN_DIR/exasol"; chmod +x "$EXAKIT_BIN_DIR/exasol"
    _oi_before="$(shasum -a 256 "$EXAKIT_BIN_DIR/exasol")"
    ( PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -vx "$EXAKIT_BIN_DIR" | paste -sd: -)"
      personal_refuse_launcher_downgrade() { touch "$WORK/would-download"; exit 1; }
      personal_install_launcher ) >/dev/null 2>&1 && _oi_rc=0 || _oi_rc=$?
    printf 'rc=%s download=%s same=%s owner=%s kit=%s' "$_oi_rc" "$([ -e "$WORK/would-download" ] && echo yes || echo no)" \
        "$([ "$_oi_before" = "$(shasum -a 256 "$EXAKIT_BIN_DIR/exasol")" ] && echo yes || echo no)" \
        "$(manifest_get components.personal.ownership 2>/dev/null || true)" "$([ -e "$EXAKIT_PERSONAL_BIN" ] && echo yes || echo no)"
}
check 'off-PATH user launcher, new enough: the kit installs its own, theirs untouched, no receipt' 'rc=1 download=yes same=yes owner= kit=no' \
    "$(_offpath_install 'printf "Commands:\n  local  Install locally\n"')"
check 'off-PATH user launcher, too old: the kit installs its own, theirs untouched, no receipt' 'rc=1 download=yes same=yes owner= kit=no' \
    "$(_offpath_install 'echo no presets here')"

# THE KIT'S OWN LAUNCHER, BEHIND THE PIN (MAC-01). Re-running the installer
# over a 0.3.0 kit kept launcher 2.4.0: the reuse branch took the kit's own
# launcher as it was, so there was no folder move and the 20-session limit
# stayed. The launcher step now updates it as `exakit update` does (a running
# database only for an answer), replaces it like a first install when no
# deployment is recorded, and leaves a user's launcher and a current one alone.
# The "download" is the S3 path with its real checksum check; the launcher
# probes are fake launchers that answer `version` and `install --help`.
_fake_launcher() { # <file> <version>
    mkdir -p "$(dirname "$1")"
    printf '#!/bin/sh\ncase "$1" in version) echo %s ;; install) printf "Commands:\\n  local  Install locally\\n" ;; esac\nexit 0\n' "$2" > "$1"
    chmod +x "$1"
}
_fake_launcher "$WORK/new-exasol" 2.5.0
_behind_new_sha="$(sha256_of "$WORK/new-exasol")"
_behind_run() { # <launcher version> <kit|user|userdb> <deployment yes|no> <stopped|running> [VAR=value...] -> what the step did
    _br_ver="$1"; _br_owner="$2"; _br_dep="$3"; _br_status="$4"; shift 4
    printf '{}\n' > "$EXAKIT_MANIFEST"; manifest_set installed_at fixture
    rm -rf "$WORK/downloaded" "$WORK/lifted" "$WORK/said" "$WORK/restarts" "$HOME/kitdb"
    # The database's state, which a stop and a start change: the update stops
    # a running database before the launcher swap and starts it once after.
    printf '%s\n' "$_br_status" > "$WORK/dbstate"
    # The kit's launcher is the kit folder's. A launcher of the user's is the one
    # the 0.3.0 kit ran, at ~/.local/bin/exasol with their receipt. userdb: theirs
    # too, over a database the user let the 0.3.0 kit use.
    rm -f "$EXAKIT_PERSONAL_BIN" "$EXAKIT_BIN_DIR/exasol"
    _br_bin="$EXAKIT_PERSONAL_BIN"; _br_receipt=kit
    case "$_br_owner" in user|userdb) _br_bin="$EXAKIT_BIN_DIR/exasol"; _br_receipt=user ;; esac
    _fake_launcher "$_br_bin" "$_br_ver"
    exakit_record_ownership personal "$_br_receipt" "$_br_bin"
    if [ "$_br_dep" = yes ]; then
        mkdir -p "$HOME/kitdb"
        manifest_set runtime.type personal
        manifest_set runtime.version "$_br_ver"
        manifest_set runtime.deployment_dir "$HOME/kitdb"
        [ "$_br_owner" != userdb ] || exakit_record_ownership database user "$HOME/kitdb"
    fi
    _br_before="$(sha256_of "$_br_bin")"
    ( for _br_kv in "$@"; do export "$_br_kv"; done
      EXAKIT_PERSONAL_VERSION=2.5.0; export EXAKIT_PERSONAL_VERSION
      unset EXAKIT_FORCE_COMPONENT_INSTALL
      _EXAKIT_PERSONAL_LIST_DECIDED=""; EXAKIT_PERSONAL_DEPLOY_DIR="$HOME/kitdb"
      exakit_core_rerun_active() { [ "${EXAKIT_CORE_RERUN:-0}" = 1 ]; }
      # STUB_DB_STATE: the kit's own database missing, as exakit_personal_db_state says it.
      exakit_personal_db_state() { [ -z "${STUB_DB_STATE:-}" ] || printf '%s\n' "$STUB_DB_STATE"; }
      # This file stubbed the version answers for the table checks above.
      exakit_component_available() { printf '%s\n' "$EXAKIT_PERSONAL_VERSION"; }
      exakit_component_current() { manifest_get runtime.version; }
      personal_status() { cat "$WORK/dbstate"; }
      personal_stop() { printf 'stopped\n' > "$WORK/dbstate"; printf 'stop\n' >> "$WORK/restarts"; }
      personal_start() { printf 'running\n' > "$WORK/dbstate"; printf 'start\n' >> "$WORK/restarts"; }
      personal_wait_ready_or_deploy() { :; }
      personal_s3_source() { printf 'https://fixture.invalid/exasol\n%s' "$_behind_new_sha"; }
      fetch_soft() { touch "$WORK/downloaded"; cp "$WORK/new-exasol" "$2"; }
      personal_record_manifest() { manifest_set runtime.version "$(personal_launcher_version)"; }
      personal_refresh_changed_password() { EXAKIT_PERSONAL_PASSWORD_CHANGE=same; }
      personal_lift_session_limit() { touch "$WORK/lifted"; }
      ensure_path_hint() { :; }
      warn() { printf '%s\n' "$*" >> "$WORK/said"; }
      info() { printf '%s\n' "$*" >> "$WORK/said"; }
      personal_install_launcher ) </dev/null >/dev/null 2>&1 && _br_rc=0 || _br_rc=$?
    printf 'rc=%s download=%s version=%s same=%s owner=%s lifted=%s' "$_br_rc" \
        "$([ -e "$WORK/downloaded" ] && echo yes || echo no)" "$("$_br_bin" version)" \
        "$([ "$_br_before" = "$(sha256_of "$_br_bin")" ] && echo yes || echo no)" \
        "$(manifest_get components.personal.ownership 2>/dev/null || true)" \
        "$([ -e "$WORK/lifted" ] && echo yes || echo no)"
}
check 'kit launcher 2.4.0, kit deployment stopped: updated to 2.5.0 as exakit update does' \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=yes' "$(_behind_run 2.4.0 kit yes stopped)"
check '...the record says 2.5.0' 2.5.0 "$(manifest_get runtime.version)"
check '...and the kit receipt names the new launcher' "$_behind_new_sha" "$(manifest_get components.personal.ownership_sha256)"
check 'kit launcher 2.4.0, database running, no terminal and no answer: updated, nothing asked' \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=yes' "$(_behind_run 2.4.0 kit yes running)"
check '...and it says the database stops first' yes "$(grep -q 'needs the database stopped' "$WORK/said" && echo yes || echo no)"
check '...and it never defers' no "$(grep -q 'not part of a routine update' "$WORK/said" && echo yes || echo no)"
check '...stopped before the swap and started once after it' 'stop start|running' "$(tr '\n' ' ' < "$WORK/restarts" | sed 's/ $//')|$(cat "$WORK/dbstate")"
check 'kit launcher 2.4.0, database running, EXAKIT_CONFIRM_RUNTIME_UPDATE=1: updated' \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=yes' "$(_behind_run 2.4.0 kit yes running EXAKIT_CONFIRM_RUNTIME_UPDATE=1)"
check 'kit launcher 2.4.0, database running, EXAKIT_CONFIRM_RUNTIME_UPDATE=0: left alone' \
    'rc=0 download=no version=2.4.0 same=yes owner=kit lifted=no' "$(_behind_run 2.4.0 kit yes running EXAKIT_CONFIRM_RUNTIME_UPDATE=0)"
check '...not stopped' 'running|no' "$(cat "$WORK/dbstate")|$([ -e "$WORK/restarts" ] && echo yes || echo no)"
check 'kit launcher 2.4.0, no deployment recorded: replaced like a first install' \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=no' "$(_behind_run 2.4.0 kit no stopped)"
# THE KIT'S OWN DATABASE MISSING (H1): a hand-installed 2.5 moved a 0.3.0
# kit's `default`, or another deployment sits in the kit's folder. The kit's
# 2.4.0 cannot list that deployment for the one question, so it is replaced
# like a first install, and nothing is stopped or started: the deployment
# found is not the kit's.
check "kit launcher 2.4.0, the kit's database gone (moved by a 2.5 of theirs): replaced" \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=no' \
    "$(_behind_run 2.4.0 kit no stopped STUB_DB_STATE="kit_database_missing|$HOME/kitdb|$HOME/moved")"
check "kit launcher 2.4.0, another deployment running in the kit's folder: replaced" \
    'rc=0 download=yes version=2.5.0 same=no owner=kit lifted=no' \
    "$(_behind_run 2.4.0 kit yes running STUB_DB_STATE="kit_database_missing|$HOME/kitdb|$HOME/kitdb")"
check '...that deployment is not stopped or started' 'running|no' "$(cat "$WORK/dbstate")|$([ -e "$WORK/restarts" ] && echo yes || echo no)"
check 'user launcher 2.4.0, a database whose owner is not recorded: untouched, recorded as the user'"'"'s' \
    'rc=0 download=no version=2.4.0 same=yes owner=user lifted=no' "$(_behind_run 2.4.0 user yes stopped)"
# A DATABASE THE USER LET THE 0.3.0 KIT USE (runtime.ownership user), run by
# their own 2.4.0: that permission never covers their launcher (#41). It is as
# it was, and the kit's own 2.5.0 runs the database from the kit folder, as
# `exakit update` does it (personal_update_user); the limit of their database
# goes with it.
check 'user launcher 2.4.0 over a database they let the kit use: their launcher as it was, the kit runs its own' \
    'rc=0 download=yes version=2.4.0 same=yes owner=kit lifted=yes' "$(_behind_run 2.4.0 userdb yes stopped)"
check '...theirs is theirs, the kit receipt names its own, the database stays theirs' \
    "$EXAKIT_BIN_DIR/exasol|$EXAKIT_PERSONAL_BIN|2.5.0|user" \
    "$(manifest_get components.personal.user_launcher)|$(manifest_get components.personal.ownership_path)|$("$EXAKIT_PERSONAL_BIN" version)|$(manifest_get runtime.ownership)"
check '...running: stopped before, started once after' 'rc=0 download=yes version=2.4.0 same=yes owner=kit lifted=yes|stop start|running' \
    "$(_behind_run 2.4.0 userdb yes running)|$(tr '\n' ' ' < "$WORK/restarts" | sed 's/ $//')|$(cat "$WORK/dbstate")"
check '...an installer that exakit update started leaves it to the update' \
    'rc=0 download=no version=2.4.0 same=yes owner=user lifted=no' "$(_behind_run 2.4.0 userdb yes stopped EXAKIT_CORE_RERUN=1)"
check '...at the pin: theirs untouched, the kit installs its own' \
    'rc=0 download=yes version=2.5.0 same=yes owner=kit lifted=yes' "$(_behind_run 2.5.0 userdb yes stopped)"
check '...theirs is recorded by name only, the database stays theirs' "$EXAKIT_BIN_DIR/exasol|$EXAKIT_PERSONAL_BIN|user" \
    "$(manifest_get components.personal.user_launcher)|$(manifest_get components.personal.ownership_path)|$(manifest_get runtime.ownership)"
check '...newer than the pin, the database not: theirs untouched, the kit runs its own' \
    'rc=0 download=yes version=2.6.0 same=yes owner=kit lifted=yes' "$(_behind_run 2.6.0 userdb yes stopped)"
check 'kit launcher at the pin: reused, no download' \
    'rc=0 download=no version=2.5.0 same=yes owner=kit lifted=no' "$(_behind_run 2.5.0 kit yes stopped)"
check 'kit launcher ahead of the pin: reused, never downgraded' \
    'rc=0 download=no version=2.6.0 same=yes owner=kit lifted=no' "$(_behind_run 2.6.0 kit yes stopped)"
check 'an installer that exakit update started: the update decides, the step reuses' \
    'rc=0 download=no version=2.4.0 same=yes owner=kit lifted=no' "$(_behind_run 2.4.0 kit yes stopped EXAKIT_CORE_RERUN=1)"

# A USER'S OWN EXAPUMP TOO OLD FOR STEP 3 (0.3.2). exapump 0.9.1 and older
# count a `?` in a comment or a string as a placeholder, and the preprocessor
# framework's release.sql has both: Step 3 failed with "Not enough parameters
# bound". Below components.exapump.min_version the installer updates the
# user's exapump through its owner first. One it cannot update is left as it
# is, and the kit installs and uses its own in EXAKIT_BIN_DIR. It is never
# removed, never moved, and never becomes the kit's, and the uninstall leaves
# it. Each case runs in its own sandbox; the download and its pinned digest
# are stubs, so nothing reaches the network. Twin: the same checks in
# component-ownership-ps.ps1.
_FC_PY3="$(command -v python3)"
_floor_case() { # _floor_case <version> <where> [unwritable|brew] -> sets $_fc (sandbox) and runs the installer step
    _fc="$(mktemp -d)"
    mkdir -p "$_fc/home/kit" "$_fc/home/kitbin" "$_fc/home/$2" "$_fc/bin"
    ln -s "$_FC_PY3" "$_fc/bin/python3"
    cat > "$_fc/home/$2/exapump" <<PUMP
#!/bin/sh
echo "exapump \$(cat "$_fc/pumpver")"
PUMP
    chmod +x "$_fc/home/$2/exapump"
    _fc_pump="$_fc/home/$2/exapump"
    echo "$1" > "$_fc/pumpver"
    : > "$_fc/calls"
    printf '#!/bin/sh\necho "exapump 0.14.2"\n' > "$_fc/release"
    _fc_before="$(shasum -a 256 "$_fc_pump" | awk '{print $1}')"
    if [ "${3:-}" = brew ]; then
        printf '#!/bin/sh\ncase "$1" in --prefix) echo "%s/home" ;; list) exit 0 ;; *) echo "brew $*" >> "%s/calls"; echo 0.14.2 > "%s/pumpver" ;; esac\n' \
            "$_fc" "$_fc" "$_fc" > "$_fc/bin/brew"
        chmod +x "$_fc/bin/brew"
    fi
    [ "${3:-}" != unwritable ] || chmod 555 "$_fc/home/$2"
    env -u EXAKIT_EXAPUMP_BIN -u EXAKIT_EXAPUMP_CONFIG_DIR HOME="$_fc/home" EXAKIT_HOME="$_fc/home/kit" EXAKIT_BIN_DIR="$_fc/home/kitbin" \
        PATH="$_fc/bin:$_fc/home/$2:/usr/bin:/bin" FC="$_fc" \
        EXAKIT_VERSION_POLICY=pinned EXAKIT_NO_UPDATE_NOTICE=1 EXAKIT_NO_FANCY=1 bash -c '
. "'"$ROOT"'/setup/lib/common.sh"
. "'"$ROOT"'/setup/lib/detect.sh"
. "'"$ROOT"'/setup/lib/exapump.sh"
info(){ printf "info: %s\n" "$*"; }; ok(){ printf "ok: %s\n" "$*"; }; warn(){ printf "warn: %s\n" "$*"; }
info_step(){ :; }; ok_step(){ :; }; ensure_path_hint(){ :; }; ui_spin_begin(){ :; }; ui_spin_end(){ :; }
EXAKIT_EXAPUMP_VERSION=0.14.2
exapump_expected_sha256() { sha256_of "$FC/release"; }
fetch() { echo "download $1" >> "$FC/calls"; cp "$FC/release" "$2"; }
printf "{}\n" > "$EXAKIT_MANIFEST"
exapump_install || echo "rc=1"
echo "cli=$(exapump_cli)"
echo "owner=$(exakit_component_ownership exapump)"
echo "path=$(manifest_get components.exapump.path)"
echo "version=$(manifest_get components.exapump.version)"
# The uninstall, as in the fixture above: only what the kit owns goes.
exakit_marketplace_installed_addons(){ :; }; exakit_marketplace_addons(){ :; }; exakit_service_ids(){ :; }
exakit_mcp_operation(){ :; }; _exakit_remove_installed_skills(){ :; }; exakit_remove_readonly_allowlist(){ :; }
personal_teardown(){ :; }
exakit_uninstall_run 0 >/dev/null 2>&1 || true
' > "$_fc/out" 2>&1
    chmod 755 "$_fc/home/$2"
}
_fc_get() { sed -n "s/^$1=//p" "$_fc/out" | head -n 1; }
_fc_said() { grep -cF "$1" "$_fc/out"; }
_fc_sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo gone; }

_floor_case 0.9.1 .local/bin
check 'old user exapump in a folder they can write to: updated where it is, before the kit uses it' \
    "$_fc_pump|user|$_fc_pump|0.14.2" "$(_fc_get cli)|$(_fc_get owner)|$(_fc_get path)|$(_fc_get version)"
check '...with the verified release, the kit installs nothing of its own' \
    "$(shasum -a 256 "$_fc/release" | awk '{print $1}')|no" "$(_fc_sha "$_fc_pump")|$([ -e "$_fc/home/kitbin/exapump" ] && echo yes || echo no)"
check '...and says why' 1 "$(_fc_said "info: Your exapump 0.9.1 is older than 0.9.2, which the kit needs, so the kit updates it with the kit's verified download.")"
check '...the uninstall leaves it' yes "$([ -x "$_fc_pump" ] && echo yes || echo no)"
rm -rf "${_fc:?}"

_floor_case 0.9.1 brewbin brew
check 'old Homebrew exapump: brew upgrade exapump before the kit uses it' "brew upgrade exapump|$_fc_pump|user" \
    "$(grep '^brew' "$_fc/calls")|$(_fc_get cli)|$(_fc_get owner)"
rm -rf "${_fc:?}"

if [ "$(id -u)" != 0 ]; then
    _floor_case 0.9.1 locked unwritable
    check 'old user exapump the kit cannot update: the kit installs its own and uses that' \
        "$_fc/home/kitbin/exapump|kit|$_fc/home/kitbin/exapump" "$(_fc_get cli)|$(_fc_get owner)|$(_fc_get path)"
    check '...the user'"'"'s file is untouched, and the uninstall leaves it' "$_fc_before" "$(_fc_sha "$_fc_pump")"
    check '...one line says so' 1 "$(_fc_said 'info: Your exapump 0.9.1 is older than 0.9.2, which the kit needs. The kit uses its own exapump instead and leaves yours as it is.')"
    check '...and the uninstall removes the kit'"'"'s own copy' no "$([ -e "$_fc/home/kitbin/exapump" ] && echo yes || echo no)"
    rm -rf "${_fc:?}"
fi

_floor_case 0.9.2 .local/bin
check 'a user exapump at the floor is used as it is: nothing runs, nothing downloads' \
    "$_fc_pump|user|0.9.2||$_fc_before" "$(_fc_get cli)|$(_fc_get owner)|$(_fc_get version)|$(cat "$_fc/calls")|$(_fc_sha "$_fc_pump")"
rm -rf "${_fc:?}"

printf '%s ownership checks passed\n' "$PASS"

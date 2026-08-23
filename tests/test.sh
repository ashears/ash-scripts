#!/usr/bin/env bash
# shellcheck disable=SC2016 # Intentional literal $HOME argument in quoting tests.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ASH="$ROOT_DIR/ash_scripts/ash"
INSTALLER="$ROOT_DIR/install.sh"
TEST_DIR="$(mktemp -d)"
MOCK_BIN="$TEST_DIR/bin"

cleanup() {
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_status() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  [[ "$actual" -eq "$expected" ]] || fail "$label (expected $expected, got $actual)"
}

assert_contains() {
  local file="$1"
  local expected="$2"
  local label="$3"
  grep -Fq "$expected" "$file" || fail "$label"
}

mkdir -p "$MOCK_BIN"

cat > "$MOCK_BIN/uname" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_UNAME:-Darwin}"
EOF

cat > "$MOCK_BIN/script" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${MOCK_UNAME:-Darwin}" == "Darwin" ]]; then
  [[ "$1" == "-q" && "$2" == "-e" ]] || exit 90
  shift 2
  log_file="$1"
  shift
  "$@" > "$log_file"
else
  [[ "$1" == "-q" && "$2" == "-e" && "$3" == "-c" ]] || exit 91
  command_string="$4"
  log_file="$5"
  /bin/sh -c "$command_string" > "$log_file"
fi
EOF

cat > "$MOCK_BIN/mock-cli" <<'EOF'
#!/usr/bin/env bash
printf 'argc=%s\n' "$#"
for argument in "$@"; do
  printf 'arg=<%s>\n' "$argument"
done
exit "${MOCK_EXIT_CODE:-0}"
EOF

chmod +x "$MOCK_BIN/uname" "$MOCK_BIN/script" "$MOCK_BIN/mock-cli"
ln -s "$MOCK_BIN/mock-cli" "$MOCK_BIN/claude"
ln -s "$MOCK_BIN/mock-cli" "$MOCK_BIN/codex"
ln -s "$MOCK_BIN/mock-cli" "$MOCK_BIN/gemini"

PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" --help > "$TEST_DIR/help.out"
assert_contains "$TEST_DIR/help.out" "Usage: ash" "help should show usage"

set +e
PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" > /dev/null 2> "$TEST_DIR/missing.err"
status=$?
set -e
assert_status 2 "$status" "missing command status"

set +e
PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" unknown > /dev/null 2> "$TEST_DIR/unknown.err"
status=$?
set -e
assert_status 2 "$status" "unknown command status"
assert_contains "$TEST_DIR/unknown.err" "unknown command: unknown" "unknown command message"

for tool in claude codex gemini; do
  log_file="$TEST_DIR/$tool.log"
  MOCK_UNAME=Darwin ASH_LOG_FILE="$log_file" PATH="$MOCK_BIN:/usr/bin:/bin" \
    "$ASH" "$tool" "hello world" > /dev/null 2> "$TEST_DIR/$tool.err"
  assert_contains "$log_file" "arg=<hello world>" "$tool should forward arguments"
done

linux_log="$TEST_DIR/linux.log"
MOCK_UNAME=Linux ASH_LOG_FILE="$linux_log" PATH="$MOCK_BIN:/usr/bin:/bin" \
  "$ASH" codex "hello world" "" "it's safe" '$HOME' > /dev/null 2> "$TEST_DIR/linux.err"
assert_contains "$linux_log" "argc=4" "Linux should preserve argument count"
assert_contains "$linux_log" "arg=<hello world>" "Linux should preserve spaces"
assert_contains "$linux_log" "arg=<>" "Linux should preserve empty arguments"
assert_contains "$linux_log" "arg=<it's safe>" "Linux should preserve apostrophes"
assert_contains "$linux_log" 'arg=<$HOME>' "Linux should preserve literal dollars"

if stat --version >/dev/null 2>&1; then
  mode="$(stat -c '%a' "$linux_log")"
else
  mode="$(stat -f '%Lp' "$linux_log")"
fi
[[ "$mode" == "600" ]] || fail "logs should have mode 600 (got $mode)"

default_home="$TEST_DIR/default-home"
mkdir -p "$default_home"
HOME="$default_home" MOCK_UNAME=Darwin PATH="$MOCK_BIN:/usr/bin:/bin" \
  "$ASH" claude > /dev/null 2> "$TEST_DIR/default.err"
default_count="$(find "$default_home/.local/state/ash-scripts/logs" -name 'claude_*.log' | wc -l | tr -d ' ')"
[[ "$default_count" == "1" ]] || fail "default log path should contain one transcript"

set +e
MOCK_EXIT_CODE=23 MOCK_UNAME=Darwin ASH_LOG_FILE="$TEST_DIR/exit.log" \
  PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" claude > /dev/null 2> "$TEST_DIR/exit.err"
status=$?
set -e
assert_status 23 "$status" "wrapped command exit status"

rm "$MOCK_BIN/gemini"
set +e
MOCK_UNAME=Darwin ASH_LOG_FILE="$TEST_DIR/missing-cli.log" \
  PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" gemini > /dev/null 2> "$TEST_DIR/missing-cli.err"
status=$?
set -e
assert_status 127 "$status" "missing dependency status"
assert_contains "$TEST_DIR/missing-cli.err" "required command not found: gemini" "missing dependency message"

set +e
MOCK_UNAME=FreeBSD ASH_LOG_FILE="$TEST_DIR/unsupported.log" \
  PATH="$MOCK_BIN:/usr/bin:/bin" "$ASH" claude > /dev/null 2> "$TEST_DIR/unsupported.err"
status=$?
set -e
assert_status 69 "$status" "unsupported operating system status"

install_home="$TEST_DIR/install-home"
mkdir -p "$install_home"
HOME="$install_home" SHELL=/bin/zsh PATH=/usr/bin:/bin \
  "$INSTALLER" > "$TEST_DIR/install.out"
[[ -L "$install_home/.local/bin/ash" ]] || fail "installer should create ash symlink"
[[ "$(readlink "$install_home/.local/bin/ash")" == "$ASH" ]] || fail "installer symlink target"
[[ ! -e "$install_home/.zshrc" ]] || fail "installer should not edit shell configuration"
assert_contains "$TEST_DIR/install.out" "Add this line to ~/.zshrc" "installer should print Zsh guidance"

HOME="$install_home" SHELL=/bin/zsh PATH=/usr/bin:/bin \
  "$INSTALLER" > "$TEST_DIR/reinstall.out"
assert_contains "$TEST_DIR/reinstall.out" "Already installed" "installer should be idempotent"

conflict_home="$TEST_DIR/conflict-home"
mkdir -p "$conflict_home/.local/bin"
printf 'leave me alone\n' > "$conflict_home/.local/bin/ash"
set +e
HOME="$conflict_home" SHELL=/bin/bash PATH=/usr/bin:/bin \
  "$INSTALLER" > /dev/null 2> "$TEST_DIR/conflict.err"
status=$?
set -e
assert_status 1 "$status" "installer conflict status"
assert_contains "$TEST_DIR/conflict.err" "refusing to overwrite existing file" "installer conflict message"
assert_contains "$conflict_home/.local/bin/ash" "leave me alone" "installer should preserve conflicts"

printf 'All tests passed.\n'

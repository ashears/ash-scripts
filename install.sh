#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./install.sh

Install ash-scripts commands into ~/.local/bin.
EOF
}

case "${1:-}" in
  "") ;;
  -h|--help)
    usage
    exit 0
    ;;
  *)
    printf 'install.sh: unknown option: %s\n' "$1" >&2
    usage >&2
    exit 2
    ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$SCRIPT_DIR/ash_scripts"
TARGET_BIN_DIR="$HOME/.local/bin"

if [[ ! -d "$SOURCE_DIR" ]]; then
  printf 'install.sh: source directory does not exist: %s\n' "$SOURCE_DIR" >&2
  exit 1
fi

scripts=()
for script in "$SOURCE_DIR"/*; do
  [[ -f "$script" ]] || continue
  if [[ ! -x "$script" ]]; then
    printf 'install.sh: source is not executable: %s\n' "$script" >&2
    exit 1
  fi
  scripts+=("$script")
done

if [[ "${#scripts[@]}" -eq 0 ]]; then
  printf 'install.sh: no executable scripts found in %s\n' "$SOURCE_DIR" >&2
  exit 1
fi

# Check every destination before creating any links, preventing partial installs.
for script in "${scripts[@]}"; do
  name="$(basename "$script")"
  target="$TARGET_BIN_DIR/$name"

  if [[ -L "$target" ]]; then
    if [[ "$(readlink "$target")" != "$script" ]]; then
      printf 'install.sh: refusing to replace existing symlink: %s\n' "$target" >&2
      exit 1
    fi
  elif [[ -e "$target" ]]; then
    printf 'install.sh: refusing to overwrite existing file: %s\n' "$target" >&2
    exit 1
  fi
done

mkdir -p "$TARGET_BIN_DIR"

for script in "${scripts[@]}"; do
  name="$(basename "$script")"
  target="$TARGET_BIN_DIR/$name"

  if [[ -L "$target" ]]; then
    printf 'Already installed: %s -> %s\n' "$target" "$script"
  else
    ln -s "$script" "$target"
    printf 'Installed: %s -> %s\n' "$target" "$script"
  fi
done

case ":$PATH:" in
  *":$TARGET_BIN_DIR:"*) ;;
  *)
    printf '\n%s is not currently on PATH.\n' "$TARGET_BIN_DIR"
    case "${SHELL##*/}" in
      zsh)
        printf '%s\n' 'Add this line to ~/.zshrc, then open a new terminal:'
        ;;
      bash)
        printf '%s\n' 'Add this line to ~/.bashrc, then open a new terminal:'
        ;;
      *)
        printf '%s\n' 'Add this line to your shell configuration, then open a new terminal:'
        ;;
    esac
    # shellcheck disable=SC2016 # Print a command for the user; expand it later.
    printf '\n  export PATH="$HOME/.local/bin:$PATH"\n'
    ;;
esac

printf '\nInstallation complete. Run: ash --help\n'

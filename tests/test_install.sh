#!/usr/bin/env bash
# install.sh installs every script of the repository, and the menu finds them.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

DEST="$HOME/.local/share/dolphin-davinci-audio-tools"
MENU="$HOME/.local/share/kio/servicemenus/dolphin-davinci-conversions.desktop"

# A copy of the repository, to add and remove scripts in.
COPY="$SANDBOX/repo"
mkdir "$COPY"
cp -r "$REPO_DIR"/{install.sh,uninstall.sh,scripts,servicemenus} "$COPY/"

# install_from REPO: no input, so any question ends it.
install_from() {
  bash "$1/install.sh" </dev/null >"$SANDBOX/out.log" 2>&1
}

exists() { [[ -e "$1" ]] && echo yes || echo no; }

installed() { (cd "$DEST" && find . -type f | sed 's|^\./||' | sort | paste -sd' '); }

wanted() { (cd "$1/scripts" && ls | grep -vx release-notes.sh | sort | paste -sd' '); }

# check_menu NAME: every command of the menu is installed and executable.
check_menu() {
  local command missing="" count=0
  while read -r command; do
    count=$((count + 1))
    [[ -x "$command" ]] || missing+="$command "
  done < <(sed -n 's/^Exec=\([^ ]*\) [a-z ]*%F$/\1/p' "$MENU")
  check "$1: menu entries" 9 "$count"
  check "$1: menu scripts installed" "" "$missing"
  check "$1: no placeholder" 0 "$(grep -c /path/to/scripts "$MENU")"
}

install_from "$REPO_DIR" || fail "install.sh ended with $?"
check "programs asked for" "All dependencies found: ffmpeg kdialog notify-send" \
  "$(grep '^All dependencies' "$SANDBOX/out.log")"
check_menu install
check "installed: all but the release tool" "$(wanted "$REPO_DIR")" "$(installed)"

# A new script is installed without being named anywhere; a dropped one disappears.
printf '#!/usr/bin/env bash\n' >"$COPY/scripts/foo"
: >"$DEST/toaac_replace"
: >"$DEST/release-notes.sh"
mkdir "$DEST/sub"
: >"$DEST/sub/kept"
install_from "$COPY" || fail "install.sh of the copy ended with $?"
check "new script: executable" yes "$([[ -x "$DEST/foo" ]] && echo yes || echo no)"
check "old script gone" no "$(exists "$DEST/toaac_replace")"
check "release tool gone" no "$(exists "$DEST/release-notes.sh")"
check "subfolder untouched" yes "$(exists "$DEST/sub/kept")"

# Without scripts to install, nothing old is removed.
rm "$COPY"/scripts/*
install_from "$COPY" && fail "install.sh without scripts ended with 0"
check "no source: scripts kept" yes "$(exists "$DEST/wav")"
check "no source: menu still works" 0 "$(grep -c /path/to/scripts "$MENU")"

# The second answer allows removing the empty menu folder.
printf 'y\ny\n' | bash "$REPO_DIR/uninstall.sh" >"$SANDBOX/out.log" 2>&1 || fail "uninstall.sh ended with $?"
check "uninstall: scripts gone" no "$(exists "$DEST")"
check "uninstall: menu gone" no "$(exists "$MENU")"

# The README's manual steps give the same result. The restart of Dolphin is left out.
manual="$(sed -n '/^### Manual Installation/,/^## Usage/p' "$REPO_DIR/README.md" |
  awk '/^ *```/ { code = !code; next } code' | grep -v kquitapp)"
(cd "$REPO_DIR" && bash -e <<<"$manual") >"$SANDBOX/out.log" 2>&1 || fail "manual steps ended with $?"
check_menu manual
check "manual: all but the release tool" "$(wanted "$REPO_DIR")" "$(installed)"

check "bc not asked for" "" "$(cd "$REPO_DIR" && grep -rnI '\bbc\b' install.sh README.md docs)"

# Without an answer, e.g. in a script: nothing is removed without the first one, and the last
# question does not turn success into failure.
(cd "$COPY" && printf 'y\n' | bash install.sh >/dev/null 2>&1) || true
mkdir -p "$DEST"
bash "$REPO_DIR/uninstall.sh" </dev/null >"$SANDBOX/out.log" 2>&1
check "uninstall without an answer: status" 0 $?
check "uninstall without an answer: scripts stay" yes "$(exists "$DEST")"
check "uninstall without an answer: told" 1 "$(grep -c 'Uninstallation cancelled' "$SANDBOX/out.log")"
printf 'y\n' | bash "$REPO_DIR/uninstall.sh" >"$SANDBOX/out.log" 2>&1
check "uninstall with one answer: status" 0 $?
check "uninstall with one answer: scripts gone" no "$(exists "$DEST")"

finish

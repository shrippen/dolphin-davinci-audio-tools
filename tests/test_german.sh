#!/usr/bin/env bash
# On a German desktop the menu and every message are German.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

MENU="$REPO_DIR/servicemenus/dolphin-davinci-conversions.desktop"
check "menu: every name has a German one" "$(grep -c '^\(Name\|X-KDE-Submenu\)=' "$MENU")" \
  "$(grep -c '^\(Name\|X-KDE-Submenu\)\[de\]=' "$MENU")"

# in_german SCRIPT FILE: what the script told, as on a German desktop.
in_german() {
  : >"$STUB_LOG"
  LANGUAGE=de run_script "$@"
}

make_media "a.wav" -f lavfi -i "sine=d=1"
in_german "flac new" "$MEDIA/a.wav"
check "created" 1 "$(grep -c '^notify.* Erstellt: a.flac' "$STUB_LOG")"
check "dialog title" 1 "$(grep -c '^kdialog.*neue Datei' "$STUB_LOG")"
check "dialog label" 1 "$(grep -c '^kdialog.*Datei 1 von 1: a.wav' "$STUB_LOG")"

echo broken >"$MEDIA/b.wav"
in_german "flac new" "$MEDIA/b.wav"
check "skipped" 1 "$(grep -c '^notify.* Übersprungen: b.wav (Datei ist' "$STUB_LOG")"

: >"$STUB_LOG"
(unset LANGUAGE LC_ALL LC_MESSAGES; export LANG=de_DE.UTF-8; run_script "flac new" "$MEDIA/b.wav") 2>/dev/null
check "LANG alone" 1 "$(grep -c '^notify.* Übersprungen' "$STUB_LOG")"

# LANGUAGE goes before LANG, as in every KDE program.
: >"$STUB_LOG"
LANGUAGE=en_US:de LANG=de_DE.UTF-8 run_script "flac new" "$MEDIA/a.wav"
check "English first in LANGUAGE" 1 "$(grep -c '^notify.* Created: a (1).flac' "$STUB_LOG")"

# More files than the dialog names.
rm -rf "${MEDIA:?}"/*
make_media 1.wav -f lavfi -i "sine=d=1"
for number in {2..8}; do
  cp "$MEDIA/1.wav" "$MEDIA/$number.wav"
done
in_german "flac new" "$MEDIA"/*.wav
check "pending files" 1 "$(grep -c '6.wav… (+2 weitere)' <(grep Ausstehend "$STUB_LOG" | head -1))"
check "end of the batch" 1 "$(grep -c 'setLabelText Fertig' "$STUB_LOG")"

# Every sentence set as a message goes through "say".
check "no sentence without say" "" "$(grep -nE \
  '(SKIP_REASON|DIALOG_TITLE|NOTE)\+?="[^"]*[a-z]{2} |(_bp_notify|_bp_set_label|--title|echo|printf) "[^$%-]*[a-zA-Z]{4}' \
  "$SCRIPTS"/{flac,wav,aac,dnx,mp4,lib_batch_progress.sh} | grep -v 'say \|>&2\|"Audio → WAV (.wav)"')"

finish

# Review guide

Every PR is reviewed before it is merged (`RULES.md`). The reviewer knows nothing of the
session that wrote the change: it gets the PR's intent, its diff, the repository and this
file. The owner does not read code; this review is the second reader.

## What failure looks like here

Right-click entries in Dolphin turn the user's videos and sounds into files DaVinci Resolve
can read, with ffmpeg and kdialog. A bug that matters loses or damages the user's media:

- **Lost original:** the original deleted or overwritten before the result was checked
  (`is_valid_file`, not only "file exists"), or when ffmpeg failed, the result is empty, or
  a result of the same name already exists. A "new file" entry that touches the original.
- **Lost streams:** a video loses its subtitles, chapters, metadata, second audio track or
  video stream in a conversion (`-map`, `-map_metadata`), or the wrong stream is converted.
- **Wrong result:** FLAC, AAC or WAV with another rate or depth than the README names;
  DNxHD for a picture that is not 1920×1080 (all others are DNxHR SQ); a frame rate other
  than the source's; vertical video taken as horizontal; AAC made from AAC; a container
  that cannot hold the new sound.
- **Wrong name:** a new file that overwrites another instead of `name (1).ext`; an
  extension that does not match the content.
- **Bad file names:** spaces, quotes, `$`, newlines or a leading `-` in a selected file's
  name break a script, or run as part of a command.
- **Stuck or silent:** a batch that hangs, a progress dialog left open, a failure the user
  is not told about, a temporary file left beside the original.
- **Menu and scripts out of step:** an entry whose script is missing, not executable or
  not installed (`install.sh`); a menu text that says another thing than the script does.
- **Lies:** README, landing page or comments the code contradicts, e.g. a needed program
  listed that no script uses, or one that is used and not listed.

## What to check in particular

- Layers: as in `ARCHITECTURE.md`. A menu entry holds no logic; a format script calls no
  other script; the libraries do not know single formats; `scripts/` does not know `demo/`.
- Replacing an original belongs in one place, after the result is checked. What
  `ARCHITECTURE.md`, "Known deviations", still lists is **Bestand**; a new copy of that
  logic in a format script is **Wichtig**.
- Shell: every expansion quoted, `set` options and `trap` cleanup as in the neighbouring
  scripts, no `eval` on file names.
- `tests/run.sh` is clean. A change to what a script decides (target name, DNx variant, when
  an original may go) has a test in `tests/`. Say which further input you followed.
- A new needed program: in `install.sh`, README and landing page together.
- GUI rule: the landing page (`docs/index.html`) uses Kante as it is, no own colours or
  fonts. The dialogs are kdialog and need nothing from Kante.
- Bug fixes: the cause removed. A test in `tests/` that failed before; the PR names
  what it printed.
- Structure: `pipx run tools/structure-check.py` is clean; a new or raised
  entry in `structure.baseline` only with its reason in the PR.

## What the owner confirms here

- A release, a tag.
- Changes to the rule files (`agent.md`, `RULES.md`, `REVIEW.md`) and to `ARCHITECTURE.md`
  "Layers".

## Skip

- `tools/structure-check.py`, `RULES.md` and `scripts/release-notes.sh` (synced copies).
- Images in `docs/`, `demo/` media and `demo/world.json`.
- Style of the existing scripts that the diff does not touch (the audit covers it).

## How to report

- Every finding names file and line and the concrete input or state that goes wrong.
  No guess without evidence; if unsure, say so.
- Each finding gets one label: **Wichtig** (must be fixed or answered before the merge),
  **Kleinigkeit** (optional, at most five) or **Bestand** (was there before this PR; not
  blocking).
- The report starts with the count, e.g. "2 Wichtig, 1 Kleinigkeit, 0 Bestand" (the session
  puts the heading above it). The count of **Wichtig** holds every one still open, also from
  an earlier round, e.g. "1 Wichtig (offen aus Runde 1)". Only when none is open it says
  plainly: "Nichts zu beheben."
- In a later round: say for each open **Wichtig** of the last round whether it is fixed, or
  whether its answer is accepted, with the reason (skill `pr-review`).
- Findings in German, code names as they are.

#!/usr/bin/env bash
# Runs the tests: syntax of all scripts, then every tests/test_*.sh. Needs bash, perl,
# ffmpeg, setfacl (acl) and the source of the locale de_DE (locales).
#   tests/run.sh [NAME...]   e.g. tests/run.sh basics   (default: all)
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

status=0

for script in scripts/* install.sh uninstall.sh tests/*.sh; do
  bash -n "$script" || status=1
done

tests=("$@")
if [[ ${#tests[@]} -eq 0 ]]; then
  for file in tests/test_*.sh; do
    name="$(basename "$file" .sh)"
    tests+=("${name#test_}")
  done
fi

for name in "${tests[@]}"; do
  echo "$name"
  bash "tests/test_$name.sh" || status=1
done

if [[ $status -ne 0 ]]; then
  echo "FAILED"
  exit 1
fi
echo "All passed"

#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CC_SAN="${CC:-cc}"

printf '%s\n' '==> ASan/UBSan module tests'
for pair in \
  'm1132_options test_options' \
  'raw_uri test_raw_uri' \
  'write_all test_write_all'
do
  set -- $pair
  mod="$1"
  tst="$2"
  "$CC_SAN" -std=c11 -D_DEFAULT_SOURCE -D_POSIX_C_SOURCE=200809L \
    -fsanitize=address,undefined -fno-omit-frame-pointer -g \
    -I"$ROOT/src" -Wall -Wextra -Werror \
    "$ROOT/src/$mod.c" "$ROOT/tests/$tst.c" -o "$TMP/$tst"
  if [[ "$(uname -s)" == Linux ]]; then
    ASAN_OPTIONS=detect_leaks=1 "$TMP/$tst"
  else
    "$TMP/$tst"
  fi
done

# GNU -fanalyzer is excellent when available, but /usr/bin/gcc on macOS is
# Apple Clang and rejects that option. Probe the capability instead of the
# command name so the same release gate works on Linux and macOS.
if command -v gcc >/dev/null 2>&1 && printf 'int main(void){return 0;}\n' | \
    gcc -x c - -c -o "$TMP/probe.o" -fanalyzer >/dev/null 2>&1; then
  printf '%s\n' '==> GCC static analyzer against PAPPL 1.4 API stub'
  gcc -std=c11 -D_DEFAULT_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I"$ROOT/tests/pappl14_stub" -I"$ROOT/src" \
    -Wall -Wextra -Werror -fanalyzer \
    -c "$ROOT/src/hp_m1132_printer_app.c" -o "$TMP/main.o"
else
  printf '%s\n' '==> Clang static analyzer against PAPPL 1.4 API stub'
  command -v clang >/dev/null 2>&1 || { echo 'clang is required for static analysis.' >&2; exit 1; }
  clang --analyze -std=c11 -D_DEFAULT_SOURCE -D_POSIX_C_SOURCE=200809L \
    -I"$ROOT/tests/pappl14_stub" -I"$ROOT/src" \
    -Wall -Wextra -Werror \
    "$ROOT/src/hp_m1132_printer_app.c"
fi

printf '%s\n' '==> Clang strict syntax against PAPPL 1.4 API stub'
command -v clang >/dev/null 2>&1 || { echo 'clang is required for API syntax checking.' >&2; exit 1; }
clang -std=c11 -D_DEFAULT_SOURCE -D_POSIX_C_SOURCE=200809L \
  -I"$ROOT/tests/pappl14_stub" -I"$ROOT/src" \
  -Wall -Wextra -Werror -Werror=incompatible-function-pointer-types \
  -fsyntax-only "$ROOT/src/hp_m1132_printer_app.c"

printf '%s\n' 'deep audit: ok'

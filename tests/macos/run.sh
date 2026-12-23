#!/bin/bash
# Roda os testes de macOS em paralelo. Nao altera o sistema.
#   tests/macos/run.sh            todos
#   tests/macos/run.sh install    so test_install.sh
cd "$(dirname "$0")" || exit 1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
rc=0; pids=''
for f in test_${1:-*}.sh; do
  [ -f "$f" ] || { echo "nenhum teste: $f" >&2; exit 2; }
  /bin/bash "$f" > "$tmp/$f.out" 2>&1 & pids="$pids $!:$f"
done
for p in $pids; do
  wait "${p%%:*}" || rc=1
  echo; echo "--- ${p#*:}"; cat "$tmp/${p#*:}.out"
done
exit "$rc"

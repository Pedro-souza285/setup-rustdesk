# shellcheck shell=bash
# Apoio aos testes de macOS. Nada aqui toca o sistema: caminhos de sistema vao
# para $SRD_ROOT, HOME e falso, e os comandos que alteram algo sao falsos.
set -uo pipefail
T_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
T_STUB="$T_REPO/tests/macos/stub"
T_PASS=0; T_FAIL=0

sandbox() {
  T_DIR="$(mktemp -d "${TMPDIR:-/tmp}/srd-test.XXXXXX")"
  export SRD_ROOT="$T_DIR/root" HOME="$T_DIR/home" CALLS="$T_DIR/calls"
  mkdir -p "$SRD_ROOT"/{Applications,Library/LaunchDaemons,Library/LaunchAgents,var/root,dev,tmp} \
           "$HOME/Library/LaunchAgents" "$T_DIR/bin"
  # Copia so os defaults: um *-custom.conf de quem roda nao pode mudar o teste.
  export SRD_CONF_DIR="$T_DIR/conf"; mkdir -p "$SRD_CONF_DIR"
  local f; for f in "$T_REPO"/config/macos/*.conf; do
    case "$f" in *-custom.conf) ;; *) cp "$f" "$SRD_CONF_DIR/" ;; esac
  done
  : > "$CALLS"; : > "$SRD_ROOT/dev/console"
  export PATH="$T_DIR/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  # Tudo que altera a maquina ou abre janela nasce falso e so registra a chamada.
  # Um teste que precise de saida redefine com stub.
  local c
  for c in launchctl pmset hdiutil diskutil open osascript socketfilterfw tccutil curl herdr \
           killall pkill caffeinate networksetup spctl codesign chown shutdown ps; do stub "$c" ':'; done
  # O ps tambem: o de verdade mostraria o RustDesk da maquina, ou o de outro teste.
  # Os sockets da raiz falsa pertencem ao processo 77, o pid dos launchctl falsos.
  stub lsof 'for s in "$SRD_ROOT"/tmp/RustDesk-*/ipc*; do [ ! -e "$s" ] || echo "RustDesk 77 u 8u unix 0x0 0t0 $s"; done'
  # sudo falso: executa o resto da linha como o proprio usuario, na raiz falsa.
  stub sudo 'while [ "${1:-}" = -n ] || [ "${1:-}" = -v ]; do shift; done; [ $# -eq 0 ] || exec "$@"'
}
# stub <comando> <corpo bash>: registra 'comando args' em $CALLS e roda o corpo.
stub() {
  printf '%s\n' "$2" > "$T_DIR/bin/.$1"; ln -sf "$T_STUB" "$T_DIR/bin/$1"
}
cleanup() { [ -n "${T_DIR:-}" ] && rm -rf "$T_DIR"; }
trap cleanup EXIT

# it <nome> <funcao>: cada caso roda num subshell com sandbox proprio.
it() {
  local out
  # Fora de 'if': dentro dele o bash ignora o set -e do subshell.
  local rc=0
  out="$( (sandbox; trap cleanup EXIT; set -e; "$2") 2>&1 )"; rc=$?
  if [ "$rc" = 0 ]; then
    T_PASS=$((T_PASS + 1)); printf '  [PASS]  %s\n' "$1"
  else
    T_FAIL=$((T_FAIL + 1)); printf '  [FALHA] %s\n' "$1"; printf '%s\n' "$out" | tail -15 | sed 's/^/          /'
  fi
}
finish() { printf '\n=== %s: %d passou, %d falhou ===\n' "$(basename "$0")" "$T_PASS" "$T_FAIL"; [ "$T_FAIL" = 0 ]; }

# As assercoes usam 'exit': dentro de 'if' ou '&&' o set -e nao derruba o caso.
eq()         { [ "$1" = "$2" ] || { echo "esperado '$1', obtido '$2' ${3:-}"; exit 1; }; }
has()        { case "$2" in *"$1"*) ;; *) echo "nao contem '$1': $2"; exit 1 ;; esac; }
hasnt()      { case "$2" in *"$1"*) echo "contem '$1': $2"; exit 1 ;; esac; }
called()     { grep -Fq -- "$1" "$CALLS" || { echo "nao chamou '$1':"; cat "$CALLS"; exit 1; }; }
not_called() { ! grep -Fq -- "$1" "$CALLS" || { echo "chamou '$1':"; cat "$CALLS"; exit 1; }; }
rc_of()      { local r=0; "$@" >/dev/null 2>&1 || r=$?; echo "$r"; }
setup()      { /bin/bash "$T_REPO/scripts/macos/setup-macos.sh" "$@"; }

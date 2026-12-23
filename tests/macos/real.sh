#!/bin/bash
# Instalacao REAL num Mac descartavel: instala, repete, para o servico, religa e
# desfaz. Muda o sistema de verdade, entao so roda no GitHub Actions (job
# 'macos-real', disparado a mao). Os outros testes daqui usam comandos falsos.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo 'so roda no GitHub Actions: instala e remove o RustDesk de verdade' >&2; exit 2; }
cd "$(dirname "$0")/../.." || exit 1

APP=/Applications/RustDesk.app
AGENT=com.carriez.RustDesk_server
PREFS="$HOME/Library/Preferences/com.carriez.RustDesk"
STATE='/Library/Application Support/setup-rustdesk'
OUT="$(mktemp)"; FALHAS=0
senha="$(openssl rand -hex 12)"

ok() { if [ "$2" = 0 ]; then echo "[PASS]  $1"; else echo "[FALHA] $1"; FALHAS=$((FALHAS + 1)); fi; }
is() { local n="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=1; ok "$n" "$rc"; }
isnt() { local n="$1" rc=0; shift; "$@" >/dev/null 2>&1 && rc=1; ok "$n" "$rc"; }
# igual <nome> <esperado> <obtido>: nao mostra os valores, que podem ser o ID.
igual() { local rc=0; [ "$2" = "$3" ] || rc=1; ok "$1" "$rc"; }
# setup <args>: roda o script de verdade, mostra a saida e a guarda em $OUT.
setup() { /bin/bash scripts/macos/setup-macos.sh "$@" 2>&1 | tee "$OUT"; return "${PIPESTATUS[0]}"; }
fase() { printf '\n######## %s\n' "$*"; }
sleep_ac() { pmset -g custom | awk '/^AC Power/ {a = 1} a && $1 == "sleep" {print $2; exit}'; }
hash_senha() { grep '^password' "$PREFS/RustDesk.toml" | shasum | cut -d ' ' -f 1; }

fase "maquina: macOS $(sw_vers -productVersion) $(uname -m), console $(stat -f %Su /dev/console)"
# O runner ja vem com 0, que e o valor do setup: sem isto o --undo nao provaria nada.
sudo pmset -c sleep 7
antes_sleep="$(sleep_ac)"
igual 'preparo: repouso em 7 min' 7 "$antes_sleep"

fase 'verificacao antes: nada instalado, tem que reprovar'
setup >/dev/null; igual 'codigo 1 sem RustDesk' 1 $?

fase '--all com senha'
printf '%s\n' "$senha" | setup --all --password-stdin; ok '--all terminou com 0' $?
igual 'repouso na tomada desligado' 0 "$(sleep_ac)"
is 'app no lugar' test -d "$APP"
is 'servico do sistema carregado' launchctl print system/com.carriez.RustDesk_service
is 'servidor da sessao carregado' launchctl print "gui/$(id -u)/$AGENT"
is 'sem a senha na saida' bash -c '! grep -Fq -- "$1" "$2"' _ "$senha" "$OUT"
isnt 'nenhuma [FALHA] na verificacao' grep -F '[FALHA]' "$OUT"
id1="$("$APP/Contents/MacOS/RustDesk" --get-id 2>/dev/null)"; h1="$(hash_senha)"

fase 'segunda rodada: nao reinstala e nao muda identidade'
setup --all; ok 'segunda rodada com 0' $?
is 'reconheceu a instalacao' grep -F 'Nada a fazer' "$OUT"
is 'tem ID' test -n "$id1"
igual 'mesmo ID' "$id1" "$("$APP/Contents/MacOS/RustDesk" --get-id 2>/dev/null)"
igual 'mesma senha' "$h1" "$(hash_senha)"

pid_agente() { launchctl print "gui/$(id -u)/$AGENT" 2>/dev/null | awk '$1 == "pid" && !f { print $3; f = 1 }'; }
# Pede ao servidor para sair, como o macOS faz ao conceder uma permissao.
encerra_e_volta() {
  local p1 p2='' i
  p1="$(pid_agente)"; is "$1: servidor no ar antes" test -n "$p1"
  osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier(${p1:-0}).terminate"
  for i in {1..25}; do sleep 1; p2="$(pid_agente)"; [ -z "$p2" ] || [ "$p2" = "$p1" ] || break; done
  echo "        $i s;$(launchctl print "gui/$(id -u)/$AGENT" | grep 'last exit code')"
  is "$1: processo novo no lugar" bash -c '[ -n "$2" ] && [ "$1" != "$2" ]' _ "$p1" "$p2"
  # Sem codigo 0 o plist oficial tambem religaria, e o caso nao provaria nada.
  is "$1: saiu com codigo 0" bash -c 'launchctl print "$1" | grep -E "last exit code = 0( |$)"' _ "gui/$(id -u)/$AGENT"
}
fase 'servidor encerrado com codigo 0: o launchd religa'
is 'job carregado com keepalive' bash -c 'launchctl print "$1" | grep -E "properties = .*keepalive"' _ "gui/$(id -u)/$AGENT"
encerra_e_volta 'sem janela'
open -a "$APP"; sleep 8
encerra_e_volta 'com a janela aberta'
sleep 5; setup > /dev/null; ok 'verificacao boa depois disso' $?

fase 'servico descarregado: a verificacao acusa e o --install religa'
sudo launchctl bootout system/com.carriez.RustDesk_service; launchctl bootout "gui/$(id -u)/$AGENT"; sleep 3
setup >/dev/null; igual 'acusou o servico parado' 1 $?
setup --install --configure; ok 'religou' $?

fase '--undo'
setup --undo; ok '--undo terminou com 0' $?
isnt 'app removido' test -e "$APP"
isnt 'plist do servico removido' test -e /Library/LaunchDaemons/com.carriez.RustDesk_service.plist
isnt 'servico descarregado' launchctl print system/com.carriez.RustDesk_service
isnt 'pasta de estado removida' test -e "$STATE"
is 'configs preservadas' test -f "$PREFS/RustDesk.toml"
igual "repouso na tomada de volta a ${antes_sleep:-?}" "$antes_sleep" "$(sleep_ac)"

printf '\n=== instalacao real: %d falha(s) ===\n' "$FALHAS"
[ "$FALHAS" = 0 ]

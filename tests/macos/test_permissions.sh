#!/bin/bash
. "$(dirname "$0")/lib.sh"
L="$T_REPO/scripts/macos/lib"
unset SSH_CONNECTION
mod() {
  # shellcheck disable=SC2016
  L="$L" /bin/bash -c 'set -euo pipefail; . "$L/common.sh"; . "$L/configure.sh"; . "$L/permissions.sh"; "$@"' mod "$@" 2>&1 < /dev/null
}
LINK='open x-apple.systempreferences:com.apple.preference.security?'

t_abre() {
  local out; out="$(mod do_permissions)"
  called "${LINK}Privacy_ScreenCapture"; called "${LINK}Privacy_Accessibility"
  eq 2 "$(grep -c '^open ' "$CALLS")" 'so os dois obrigatorios'
  has "launchctl kickstart -k gui/$(id -u)/com.carriez.RustDesk_server" "$out"
  hasnt PASS "$out"; not_called launchctl; not_called sudo; not_called tccutil
}
t_sem_tela() {
  local out; out="$(SSH_CONNECTION='a b c d' mod do_permissions)"; has 'no proprio Mac' "$out"; not_called open
  stub stat 'echo 0'; mod do_permissions >/dev/null; not_called open
}
t_dry() { has "[SIMULACAO] $LINK" "$(SRD_DRY_RUN=1 mod do_permissions)"; not_called open; }
# responde <resposta final>: roda o passo num terminal de verdade.
responde() {
  printf 'set -euo pipefail; . "%s/common.sh"; . "%s/configure.sh"; . "%s/permissions.sh"; do_permissions\n' "$L" "$L" "$L" > "$T_DIR/p.sh"
  expect -c "set timeout 30; spawn -noecho /bin/bash $T_DIR/p.sh; expect {painel de Acessibilidade}; send \"\r\"; expect terminar; send \"$1\"; expect eof; exit [lindex [wait] 3]"
}
servidor() {   # LaunchAgent carregado; $1 = estado depois do kickstart
  echo "${2:-not running}" > "$T_DIR/estado"; stub sleep ':'
  stub launchctl "case \"\$1\" in print) printf '\tstate = %s\n\tpid = 77\n' \"\$(cat '$T_DIR/estado')\" ;; kickstart) echo '$1' > '$T_DIR/estado' ;; esac"
  mkdir -p "$SRD_ROOT/tmp/RustDesk-$(id -u)"; : > "$SRD_ROOT/tmp/RustDesk-$(id -u)/ipc"
}
KS="launchctl kickstart -k gui/$(id -u)/com.carriez.RustDesk_server"
t_religa() {
  local out; servidor running; out="$(responde '\r')"; called "$KS"; has 'RustDesk religado' "$out"; hasnt PASS "$out"
  # O religar vem depois dos dois paineis.
  [ "$(grep -n Privacy_Accessibility "$CALLS" | cut -d: -f1)" -lt "$(grep -n kickstart "$CALLS" | cut -d: -f1)" ]
}
t_nao_volta() { local rc=0 out; servidor 'not running'; out="$(responde '\r')" || rc=$?; eq 1 "$rc"; has 'nao voltou' "$out"; hasnt 'RustDesk religado' "$out"; }
t_socket_velho() {
  # O arquivo do socket sobrevive ao servidor: rodando sem ele aberto nao basta.
  local rc=0 out; servidor running; stub lsof 'echo "RustDesk 77 u 8u unix 0x0 0t0 /tmp/outro/ipc"'
  out="$(responde '\r')" || rc=$?; eq 1 "$rc"; has 'nao voltou' "$out"
}
t_pula() { local out; servidor running; out="$(responde 'p\r')"; not_called 'launchctl kickstart'; has 'Depois de conceder' "$out"; }
t_sessao() {
  local out; servidor running running; stub pmset 'echo "   pid 77(RustDesk): [0x1] 00:01:00 PreventUserIdleSystemSleep named: x"'
  out="$(responde '\r')"; not_called 'launchctl kickstart'; has 'sessao remota aberta' "$out"
}
t_nao_carregado() { local out; stub launchctl 'exit 113'; out="$(responde '\r')"; not_called 'launchctl kickstart'; has 'rode --install' "$out"; }
t_microfone() {
  has Microfone "$(mod eval 'mac_arch() { echo x86_64; }; do_permissions')"
  hasnt Microfone "$(mod eval 'mac_arch() { echo aarch64; }; do_permissions')"
}
t_verify() {
  local out d="$HOME/Library/Logs/RustDesk"
  out="$(mod verify_permissions)"; has 'nao esta instalado' "$out"; hasnt PASS "$out"
  mkdir -p "$SRD_ROOT/Applications/RustDesk.app" "$d"
  out="$(mod verify_permissions)"; eq 3 "$(printf '%s\n' "$out" | grep -c 'NAO VERIFICAVEL')"
  printf '[2026-12-22 10:11:12.000001 -03:00] INFO [src/a.rs:1] ok\n' > "$d/RustDesk_rCURRENT.log"
  out="$(mod verify_permissions)"; hasnt PASS "$out"; hasnt AVISO "$out"
  printf '[2026-12-22 10:12:13.000001 -03:00] ERROR [src/keyboard.rs:1669] init_input_source, is_can_input_monitoring() false\n' >> "$d/RustDesk_rCURRENT.log"
  out="$(mod verify_permissions)"; has '[AVISO] Monitoramento de Entrada faltava em 2026-12-22 10:12' "$out"
  hasnt PASS "$out"; not_called sudo; not_called open
}
it 'abre so os dois paineis obrigatorios e nao afirma nada' t_abre
it 'por SSH ou sem sessao na tela, so imprime' t_sem_tela
it 'simulacao nao abre janela' t_dry
it 'espera as permissoes e religa o servidor' t_religa
it 'acusa se o servidor nao voltar' t_nao_volta
it 'socket sem dono nao passa por servidor no ar' t_socket_velho
it 'pular nao religa e mostra o comando' t_pula
it 'com sessao remota aberta nao religa' t_sessao
it 'servico nao carregado aponta o --install' t_nao_carregado
it 'microfone so aparece em Intel' t_microfone
it 'verificacao nunca aprova e so acusa o que o log prova' t_verify
finish

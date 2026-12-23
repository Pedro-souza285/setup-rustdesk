#!/bin/bash
. "$(dirname "$0")/lib.sh"
L="$T_REPO/scripts/macos/lib"
unset SSH_CONNECTION
mod() {
  # shellcheck disable=SC2016
  L="$L" /bin/bash -c 'set -euo pipefail; . "$L/common.sh"; . "$L/permissions.sh"; "$@"' mod "$@" 2>&1 < /dev/null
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
it 'microfone so aparece em Intel' t_microfone
it 'verificacao nunca aprova e so acusa o que o log prova' t_verify
finish

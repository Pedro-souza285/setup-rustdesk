#!/bin/bash
. "$(dirname "$0")/lib.sh"
# A porta de entrada: argumentos, ordem dos passos e codigo de saida.
S="$T_REPO/scripts/macos/setup-macos.sh"
# r <args>: roda e guarda a saida em $OUT e o codigo em $RC.
r() { RC=0; OUT="$(/bin/bash "$S" "$@" 2>&1 </dev/null)" || RC=$?; }
rede() { stub route ':'; stub ping ':'; stub dig ':'; stub nc ':'; stub netstat ':'; stub ifconfig ':'; stub system_profiler ':'; }

t_so_verifica() {
  r; eq 1 "$RC"; has 'RustDesk nao instalado' "$OUT"; not_called sudo; not_called 'launchctl boot'; not_called 'pmset -a'
  eq '' "$(find "$SRD_ROOT" "$HOME" -type f ! -path '*/dev/console')"
}
t_dry() {
  r --all --password-stdin --dry-run; eq 1 "$RC"; has 'senha vazia' "$OUT"
  r --all --dry-run; eq 0 "$RC" "$OUT"; not_called sudo; not_called curl; not_called open; hasnt 'PASS,' "$OUT"
  eq '' "$(find "$SRD_ROOT" "$HOME" -type f ! -path '*/dev/console')"
}
t_argumentos() {
  r minha-senha; eq 2 "$RC"; hasnt minha-senha "$OUT"
  r --undo --all; eq 1 "$RC"; r --purge; eq 1 "$RC"; r --help; eq 0 "$RC"; not_called sudo
}
t_ctrl_c() {
  # Nenhum passo seguinte pode rodar. TERM, que cai no mesmo trap: o shell ignora
  # o INT em tudo que roda em segundo plano, como o run.sh faz com os testes.
  stub curl 'kill -TERM $PPID'
  r --all; eq 130 "$RC" "$OUT"; called curl; not_called sudo; hasnt '=== Energia' "$OUT"; hasnt '=== Herdr' "$OUT"
}
t_passo_falha() {
  # Falha comum: os passos independentes seguem, e o codigo de saida acusa.
  stub curl 'exit 7'
  r --install --configure --privacy; eq 1 "$RC"; hasnt 'Aplicando as opcoes' "$OUT"; has 'Passos com falha' "$OUT"
  has 'padrao para computadores novos: ligado' "$OUT"
}
t_rede() {
  rede; r --network; eq 1 "$RC" "$OUT"; has 'sem rota padrao' "$OUT"; hasnt 'RustDesk nao instalado' "$OUT"
  r --network --privacy; eq 1 "$RC"; has 'RustDesk nao instalado' "$OUT"
}
t_undo_recusa() {
  # Recusa vem antes de desfazer o Herdr e a energia.
  local st="$SRD_ROOT/Library/Application Support/setup-rustdesk"; mkdir -p "$st"; echo app_preexisted=0 > "$st/state.conf"
  local p="$HOME/Library/LaunchAgents/com.setup-rustdesk.herdr.plist"; touch "$p"
  stub pmset 'echo "   pid 77(RustDesk): [0x1] 00:01:00 PreventUserIdleSystemSleep named: x"'
  r --undo; eq 1 "$RC"; has 'sessao remota aberta' "$OUT"; [ -e "$p" ]; not_called sudo
}
it 'sem opcoes so verifica: sem sudo e sem gravar nada' t_so_verifica
it 'simulacao de tudo nao grava nem pede sudo' t_dry
it 'argumento errado e recusado sem ser repetido' t_argumentos
it 'Ctrl-C num passo interrompe o setup inteiro' t_ctrl_c
it 'passo que falha nao derruba os independentes, mas acusa' t_passo_falha
it 'falha de rede conta no codigo de saida e nao pula a verificacao' t_rede
it 'undo recusado nao desfaz nada antes' t_undo_recusa
finish

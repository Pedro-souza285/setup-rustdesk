# shellcheck shell=bash
# Permissoes do macOS (TCC). Nenhum script pode concede-las, e o RustDesk nao tem
# comando que as informe; perguntar daqui responderia pelo terminal, nao por ele.

# perm_open <ancora>: abre o painel; sem tela, quem chama ja imprimiu o caminho.
perm_open() { run open "x-apple.systempreferences:com.apple.preference.security?$1" || warn 'nao consegui abrir o painel: siga o caminho acima'; }

# perm_restart: religa o RustDesk da sessao. Ao conceder a Gravacao de Tela o
# macOS oferece 'Encerrar e Reabrir': o --server sai com 0, o launchd nao o
# religa (KeepAlive so em falha), e resta a janela, que ao fechar deixa o Mac
# inacessivel. Mesmo sem isso, o processo antigo nao enxerga a permissao nova.
perm_restart() {
  local job; job="gui/$(id -u)/$AGENT_LABEL"
  if ! launchctl print "$job" >/dev/null 2>&1; then
    warn 'o servico do RustDesk nao esta carregado nesta sessao: rode --install'; return 0
  fi
  if session_active; then
    warn 'ha uma sessao remota aberta, e religar o RustDesk a derrubaria. Depois dela, rode:'
    log "  launchctl kickstart -k $job"; return 0
  fi
  launchctl kickstart -k "$job" || { log '[ERRO] nao consegui religar o RustDesk'; return 1; }
  # Com a janela aberta ele cai uma vez, ate ela soltar o socket.
  sleep 4
  cfg_agent_ready "$(id -u)" || { log '[ERRO] o RustDesk nao voltou: rode --install'; return 1; }
  log 'RustDesk religado, ja com as permissoes que voce concedeu'
}

do_permissions() {
  local screen=1 resposta=''
  if [ -n "${SSH_CONNECTION:-}" ] || [ "$(console_uid)" != "$(id -u)" ]; then screen=0; fi
  cat <<'TXT'
  So voce pode conceder, em Ajustes do Sistema > Privacidade e Seguranca.
  Se o RustDesk nao estiver na lista, use o + e escolha /Applications/RustDesk.app.

  Obrigatorias para controlar este Mac:
    1. Gravacao de Tela: sem ela o outro lado nao ve a imagem
    2. Acessibilidade: sem ela o teclado e o mouse remotos nao funcionam
  Conforme o uso:
    - Monitoramento de Entrada: so para controlar OUTROS computadores a partir deste
    - Rede Local: para descobrir e acessar maquinas da rede; o macOS pergunta na hora
TXT
  if [ "$(mac_arch)" = x86_64 ]; then
    echo '    - Microfone: neste Mac Intel o audio da sessao e o microfone; negar deixa a sessao sem audio'
  fi
  cat <<'TXT'
    - Acesso Total ao Disco (opcional): Terminal e arquivos em Mesa, Documentos e
      Transferencias sem alerta, que com a tela bloqueada ninguem responderia

TXT
  if [ "$screen" = 1 ]; then
    perm_open Privacy_ScreenCapture
    # O segundo painel substitui o primeiro na mesma janela.
    if [ -t 0 ] && ! dry; then read -r -p '  Enter para abrir o painel de Acessibilidade ' _ || true; fi
    perm_open Privacy_Accessibility
  else
    log 'Sem acesso a tela por aqui: abra os paineis no proprio Mac.'
  fi
  if [ "$screen" = 1 ] && [ -t 0 ] && ! dry; then
    printf '\n  Ligue o RustDesk nos dois paineis. Se o macOS pedir para encerrar e reabrir, aceite.\n'
    # So o Enter confirma: Ctrl-D ou terminal fechado nao e resposta.
    if read -r -p '  Enter quando terminar (ou "p" para pular) ' resposta && [ "$resposta" != p ]; then
      perm_restart || return 1
      log 'Para conferir, abra o RustDesk: a tela inicial mostra a que ainda faltar.'
      return 0
    fi
  fi
  cat <<TXT

  Depois de conceder, reinicie o servidor do RustDesk (derruba sessao aberta):
    launchctl kickstart -k gui/$(id -u)/$AGENT_LABEL
  Para saber o que falta, abra o RustDesk: a tela inicial mostra a primeira pendente.
TXT
}

verify_permissions() {
  local when=''
  if [ ! -d "$APP" ]; then unknown 'permissoes: o RustDesk nao esta instalado'; return 0; fi
  unknown 'Gravacao de Tela (obrigatoria): abra o RustDesk, a tela inicial mostra a que falta'
  unknown 'Acessibilidade (obrigatoria): idem'
  # Unica falta que o RustDesk registra em arquivo (src/keyboard.rs,
  # init_input_source), a cada abertura da janela. Vale para aquele momento; a
  # falta da linha nao prova a concessao.
  when="$(cat "$HOME/Library/Logs/RustDesk"/*_rCURRENT.log 2>/dev/null |
    sed -nE 's/^\[([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}).*init_input_source, is_can_input_monitoring\(\) false.*/\1/p' | tail -1)" || true
  if [ -n "$when" ]; then
    warn "Monitoramento de Entrada faltava em $when, segundo o log do RustDesk. Se ja concedeu depois disso, ignore; so importa para controlar outros computadores"
  else
    unknown 'Monitoramento de Entrada (so para controlar outros computadores)'
  fi
  return 0
}

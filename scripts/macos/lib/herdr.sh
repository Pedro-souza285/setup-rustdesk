# shellcheck shell=bash
# Herdr: binario, config.toml e servidor no login, por um LaunchAgent do usuario.
# Nada aqui para nem reinicia um servidor vivo: ele carrega os panes abertos.

HERDR_LABEL='com.setup-rustdesk.herdr'
HERDR_JOB="gui/$(id -u)/$HERDR_LABEL"
HERDR_PLIST="$HOME/Library/LaunchAgents/$HERDR_LABEL.plist"
HERDR_LOG_DIR="$HOME/Library/Logs/setup-rustdesk"
HERDR_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml"
HERDR_DEFAULT_BIN="$HOME/.local/bin/herdr"

# O PATH fixado em common.sh nao enxerga as pastas do usuario.
herdr_find() {
  local b
  for b in "$HERDR_DEFAULT_BIN" "$SRD_ROOT/opt/homebrew/bin/herdr" "$SRD_ROOT/usr/local/bin/herdr" \
           "$HOME/.local/share/mise/shims/herdr" "$HOME/.nix-profile/bin/herdr"; do
    if [ -f "$b" ] && [ -x "$b" ]; then printf '%s\n' "$b"; return 0; fi
  done
  return 1
}
# O codigo de saida e 0 com o servidor vivo ou parado: so o texto diz.
herdr_running() {
  case "$("$1" status server 2>/dev/null || true)" in *'status: running'*) return 0 ;; esac
  return 1
}
herdr_loaded() { launchctl print "$HERDR_JOB" >/dev/null 2>&1; }
# PID do job. O wrapper da exec no servidor, entao PID vivo = servidor deste agente.
herdr_job_pid() {
  { launchctl print "$HERDR_JOB" 2>/dev/null || true; } |
    awk '!f && $1 == "pid" && $2 == "=" { print $3; f = 1 }'
}
# Chaves recomendadas (secao chave) que faltam em config.toml. So nomes.
herdr_missing_keys() {
  local s k
  awk '/^[ \t]*(#|$)/ {next}
       /^[ \t]*\[/ { s = $0; gsub(/^[ \t]*\[|\][ \t\r]*$/, "", s); next }
       { k = $0; sub(/[ \t]*=.*/, "", k); print s "|" k }' "$(conf_file herdr)" |
  while IFS='|' read -r s k; do
    toml_get "$HERDR_CFG" "$s" "$k" >/dev/null || printf '%s\n' "${s:+$s.}$k"
  done
}

xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

# herdr_plist_xml <binario>
herdr_plist_xml() {
  local home bin xdg='' script
  home="$(xml_escape "$HOME")"; bin="$(xml_escape "$1")"
  # O launchd nao herda o ambiente do shell: sem isto o servidor leria outra config.
  [ -z "${XDG_CONFIG_HOME:-}" ] ||
    xdg="<key>XDG_CONFIG_HOME</key><string>$(xml_escape "$XDG_CONFIG_HOME")</string>"
  # 'herdr server' sai com 1 se ja houver servidor, e o KeepAlive repetiria para
  # sempre. Por isso o wrapper sai com 0 nesse caso, e tambem sem o binario.
  # shellcheck disable=SC2016
  script="$(xml_escape '[ -x "$1" ] || exit 0; case "$("$1" status server 2>/dev/null)" in *"status: running"*) exit 0 ;; esac; exec "$1" server')"
  cat <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$HERDR_LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string><string>-c</string>
    <string>$script</string>
    <string>herdr-login</string><string>$bin</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$home/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>LANG</key><string>en_US.UTF-8</string>$xdg
  </dict>
  <key>WorkingDirectory</key><string>$home</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <!-- Sem isto o launchd limita CPU e disco do servidor e do que roda nos panes. -->
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$(xml_escape "$HERDR_LOG_DIR")/herdr.log</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$HERDR_LOG_DIR")/herdr.log</string>
</dict>
</plist>
XML
}

herdr_install() {
  local bin tmp rc=0
  if bin="$(herdr_find)"; then
    log "Herdr ja instalado: $bin ($("$bin" --version 2>/dev/null || echo 'versao desconhecida'))"; return 0
  fi
  if dry; then log '[SIMULACAO] baixar https://herdr.dev/install.sh, mostrar o SHA-256 e executar'; return 0; fi
  log 'instalando o Herdr pelo instalador oficial (herdr.dev/install.sh)'
  # Para arquivo, nao 'curl | sh': um download cortado nao executa pela metade e
  # o hash do que rodou fica na tela.
  tmp="$(mktemp -d)"
  herdr_run_installer "$tmp/install.sh" || rc=1
  rm -rf "$tmp"
  [ "$rc" = 0 ] || return 1
  bin="$(herdr_find)" || { log '[ERRO] o instalador terminou, mas o herdr nao foi encontrado'; return 1; }
  log "instalado: $bin"
}
herdr_run_installer() {
  curl -fsSL --proto '=https' --tlsv1.2 -o "$1" https://herdr.dev/install.sh ||
    { log '[ERRO] nao foi possivel baixar o instalador'; return 1; }
  log "sha256 do instalador: $(shasum -a 256 "$1" | cut -d' ' -f1)"
  if ! { head -n 1 "$1" | grep -q '^#!.*sh' && grep -qi herdr "$1" && sh -n "$1"; } 2>/dev/null; then
    log '[ERRO] o conteudo baixado nao parece o instalador do Herdr; nada foi executado'; return 1
  fi
  HERDR_INSTALL_DIR="$HOME/.local/bin" sh "$1" || { log '[ERRO] o instalador do Herdr falhou'; return 1; }
}

herdr_config() {
  local falta bin
  if [ -e "$HERDR_CFG" ] || [ -L "$HERDR_CFG" ]; then
    log 'config.toml ja existe: preservado'
    falta="$(herdr_missing_keys)"
    [ -z "$falta" ] || log "opcoes recomendadas que ele nao define: $(printf '%s' "$falta" | tr '\n' ' ')"
    return 0
  fi
  run mkdir -p "$(dirname "$HERDR_CFG")"
  run install -m 600 "$(conf_file herdr)" "$HERDR_CFG"
  dry && return 0
  log 'config.toml criado'
  if bin="$(herdr_find)" && herdr_running "$bin"; then
    "$bin" server reload-config >/dev/null 2>&1 || log '[AVISO] a config nova so vale no proximo inicio do servidor'
  fi
}

herdr_agent() {
  local bin mudou=1 tmp i
  bin="$(herdr_find)" || bin="$HERDR_DEFAULT_BIN"
  [ ! -f "$HERDR_PLIST" ] || [ "$(herdr_plist_xml "$bin")" != "$(cat "$HERDR_PLIST")" ] || mudou=0

  if [ "$mudou" = 1 ]; then
    if dry; then log "[SIMULACAO] gravar $HERDR_PLIST"
    else
      mkdir -p "$(dirname "$HERDR_PLIST")" "$HERDR_LOG_DIR"
      tmp="$(mktemp "$(dirname "$HERDR_PLIST")/.srd.XXXXXX")"
      herdr_plist_xml "$bin" > "$tmp"
      if ! plutil -lint -s "$tmp" >/dev/null; then rm -f "$tmp"; log '[ERRO] LaunchAgent invalido; nada foi alterado'; return 1; fi
      chmod 644 "$tmp"; mv -f "$tmp" "$HERDR_PLIST"
    fi
    if [ -n "$(herdr_job_pid)" ]; then
      ! dry || return 0
      # Recarregar o agente mataria o servidor e tudo que roda nos panes.
      log 'inicio no login atualizado; vale no proximo login (o servidor em uso nao foi tocado)'; return 0
    fi
    ! herdr_loaded || run launchctl bootout "$HERDR_JOB" || true
  fi
  if ! launchctl print "gui/$(id -u)" >/dev/null 2>&1; then
    log '[AVISO] sem sessao grafica agora: o servidor sobe no proximo login'; return 0
  fi
  if dry; then herdr_loaded && [ "$mudou" = 0 ] || log "[SIMULACAO] launchctl bootstrap $HERDR_JOB"; return 0; fi
  if [ "$mudou" = 1 ] || ! herdr_loaded; then
    launchctl enable "$HERDR_JOB" || true
    # O bootout anterior e assincrono: a primeira tentativa pode ser recusada.
    for i in 1 2 3; do
      launchctl bootstrap "gui/$(id -u)" "$HERDR_PLIST" 2>/dev/null || true
      ! herdr_loaded || break
      sleep 1
    done
    herdr_loaded || { log '[ERRO] o launchd nao carregou o agente. Veja Ajustes > Geral > Itens de Inicio'; return 1; }
  elif ! herdr_running "$bin"; then
    # Sem -k: so inicia o que esta parado.
    launchctl kickstart "$HERDR_JOB" || true
  fi
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if herdr_running "$bin"; then log 'agente carregado e servidor no ar'; return 0; fi
    sleep 1
  done
  log "[ERRO] o servidor nao subiu. Log: $HERDR_LOG_DIR/herdr.log"; return 1
}

do_herdr() { herdr_install; herdr_config; herdr_agent; }

undo_herdr() {
  if [ ! -f "$HERDR_PLIST" ] && ! herdr_loaded; then log 'Herdr: sem inicio no login para remover'; return 0; fi
  if [ -n "$(herdr_job_pid)" ]; then
    run rm -f "$HERDR_PLIST"
    log 'Herdr: inicio no login removido. O servidor em uso continua ate voce sair da sessao'
  else
    ! herdr_loaded || run launchctl bootout "$HERDR_JOB" || true
    run rm -f "$HERDR_PLIST"
    log 'Herdr: inicio no login removido'
  fi
  log 'Herdr: o programa e o config.toml foram mantidos'
}

verify_herdr() {
  local bin v sv falta
  if ! bin="$(herdr_find)"; then fail 'Herdr nao encontrado: rode --herdr'; return 0; fi
  v="$("$bin" --version 2>/dev/null | awk 'NR == 1 { print $2 }' || true)"
  if [ -n "$v" ]; then pass "Herdr $v em $bin"; else fail "$bin nao executa"; fi
  if codesign -d --verbose=2 "$bin" 2>&1 | grep '^Authority=Developer ID' >/dev/null; then
    pass 'binario com assinatura de desenvolvedor'
  else
    warn 'o binario do Herdr nao tem assinatura de desenvolvedor: so o SHA-256 do instalador o protege'
  fi

  if [ -f "$HERDR_CFG" ]; then
    pass 'config.toml existe'
    falta="$(herdr_missing_keys || true)"
    [ -z "$falta" ] || log "opcoes recomendadas que ele nao define: $(printf '%s' "$falta" | tr '\n' ' ')"
  else warn 'sem config.toml: o Herdr usa os padroes dele'; fi

  if [ ! -f "$HERDR_PLIST" ]; then
    fail 'o servidor nao sobe no login: rode --herdr'
  elif ! plutil -lint -s "$HERDR_PLIST" >/dev/null 2>&1; then
    fail 'LaunchAgent do Herdr invalido: rode --herdr'
  elif [ "$(herdr_plist_xml "$bin")" != "$(cat "$HERDR_PLIST" 2>/dev/null)" ]; then
    warn 'LaunchAgent do Herdr diferente do esperado: rode --herdr'
  else pass 'LaunchAgent do Herdr valido'; fi
  if [ -f "$HERDR_PLIST" ]; then
    if herdr_loaded; then pass 'LaunchAgent carregado'
    elif ! launchctl print "gui/$(id -u)" >/dev/null 2>&1; then unknown 'LaunchAgent: sem sessao grafica agora'
    else fail 'LaunchAgent nao carregado: rode --herdr ou veja Ajustes > Geral > Itens de Inicio'; fi
  fi

  if ! herdr_running "$bin"; then
    warn 'servidor do Herdr parado: rode --herdr ou abra o herdr'; return 0
  fi
  if [ -n "$(herdr_job_pid)" ]; then
    pass 'servidor no ar, iniciado no login'
    warn 'sair da sessao (logout) encerra o servidor e o que roda nos panes; bloquear a tela nao'
  else
    pass 'servidor no ar, iniciado fora do LaunchAgent'
    warn 'se este servidor parar, o LaunchAgent so sobe outro no proximo login; sair da sessao tambem pode encerra-lo'
  fi
  sv="$("$bin" status server 2>/dev/null | awk '$1 == "version:" { print $2 }' || true)"
  [ -z "$sv" ] || [ "$sv" = "$v" ] || warn "o servidor roda a versao $sv, anterior ao binario; troca no proximo inicio"
  return 0
}

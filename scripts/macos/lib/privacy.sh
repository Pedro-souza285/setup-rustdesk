# shellcheck shell=bash
# Privacy mode nas conexoes que partem DESTE Mac. O modo e pedido pelo cliente;
# o porque de cada chave esta em scripts/Enable-PrivacyMode.ps1.
# Saida so com contagens: o nome do arquivo em peers/ e o ID do outro computador.

PRIVACY_DEFAULT="$USER_PREFS/RustDesk_default.toml"
PRIVACY_PEERS="$USER_PREFS/peers"
# Mesma chave do Windows. Host que nao a conhece, como um Mac, usa o modo dele.
PRIVACY_IMPL='privacy_mode_impl_exclude_from_capture'

# Janela do RustDesk aberta. O aplicativo guarda a config na memoria e a regrava
# por cima. Servico, bandeja e janela de conexao recebida nao mexem em peers.
privacy_gui_open() {
  ps -xwwo args= 2>/dev/null | awk '
    { i = index($0, "/RustDesk.app/Contents/MacOS/RustDesk"); if (!i) next
      r = substr($0, i + length("/RustDesk.app/Contents/MacOS/RustDesk"))
      if (r !~ /^( |$)/) next
      if (r !~ /^ --(server|service|tray|cm|cm-no-ui|whiteboard|check-hwcodec-config)( |$)/) f = 1 }
    END { exit !f }'
}
# rc 0 se o peer ja pede o modo, com a chave de implementacao presente.
privacy_peer_ok() {
  [ "$(toml_get "$1" '' privacy_mode)" = true ] && [ -n "$(toml_get "$1" options privacy-mode-impl-key)" ]
}
# Copia unica: rodar de novo nao pode trocar o original por um ja alterado.
privacy_backup() {
  [ -f "$1" ] || return 0
  [ ! -e "$1.bak" ] && [ ! -L "$1.bak" ] || return 0
  ( umask 077; cat "$1" > "$1.bak" )
}
# stderr descartado: as mensagens de erro citam o nome do arquivo, que e o ID.
privacy_set_peer() {
  { privacy_backup "$1" && toml_set "$1" '' privacy_mode true &&
    toml_set "$1" options privacy-mode-impl-key "'$PRIVACY_IMPL'"; } 2>/dev/null
}

do_privacy() {
  local f total=0 mudar=0 falhas=0
  if privacy_gui_open; then
    log '[AVISO] o RustDesk esta aberto e regravaria estas opcoes: nada foi alterado.'
    log '        Encerre-o (Cmd+Q) e rode --privacy de novo.'
    return 0
  fi
  if [ "$(toml_get "$PRIVACY_DEFAULT" options privacy_mode)" = Y ]; then
    log 'padrao para computadores novos: ja ligado'
  elif dry; then log '[SIMULACAO] ligar o padrao para computadores novos'
  else
    privacy_backup "$PRIVACY_DEFAULT"
    toml_set "$PRIVACY_DEFAULT" options privacy_mode "'Y'"
    log 'padrao para computadores novos: ligado'
  fi
  for f in "$PRIVACY_PEERS"/*.toml; do
    [ -f "$f" ] || continue
    total=$((total + 1))
    if [ "$(toml_get "$f" '' privacy_mode)" = true ] &&
       [ "$(toml_get "$f" options privacy-mode-impl-key)" = "$PRIVACY_IMPL" ]; then continue; fi
    mudar=$((mudar + 1))
    dry || privacy_set_peer "$f" || falhas=$((falhas + 1))
  done
  if dry; then log "[SIMULACAO] computadores ja conhecidos: ligar em $mudar de $total"; return 0; fi
  log "computadores ja conhecidos: $total; ligado agora em $((mudar - falhas)); falhas: $falhas"
  log 'vale a partir da proxima conexao, se o outro computador permitir'
  [ "$falhas" = 0 ]
}

verify_privacy() {
  local f total=0 ruins=0
  if [ "$(toml_get "$PRIVACY_DEFAULT" options privacy_mode || true)" = Y ]; then
    pass 'padrao para computadores novos: ligado'
  else warn 'padrao para computadores novos: desligado (rode --privacy)'; fi
  for f in "$PRIVACY_PEERS"/*.toml; do
    [ -f "$f" ] || continue
    total=$((total + 1)); privacy_peer_ok "$f" || ruins=$((ruins + 1))
  done
  if [ "$total" = 0 ]; then log 'nenhum computador conhecido ainda'
  elif [ "$ruins" = 0 ]; then pass "ligado nos $total computadores conhecidos"
  else warn "desligado em $ruins de $total computadores conhecidos: um pedido recusado desliga. --privacy religa"; fi
  return 0
}

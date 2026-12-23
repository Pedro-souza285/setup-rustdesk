# shellcheck shell=bash
# Energia, passos de root. Carregado por root-helper.sh.
. "$SRD_MAC/lib/power.sh"

# Grava pela copia temporaria na mesma pasta: o arquivo final nunca aparece pela
# metade nem com o dono errado.
_power_install() { # <destino> <modo>, conteudo pela entrada padrao
  local tmp
  [ ! -L "$1" ] || die "recusado: $1 e um link simbolico"
  tmp="$(mktemp "$(dirname "$1")/.srd.XXXXXX")" || die "nao consegui gravar em $(dirname "$1")"
  if cat > "$tmp" && chown root:wheel "$tmp" && chmod "$2" "$tmp" && mv -f "$tmp" "$1"; then return 0; fi
  rm -f "$tmp"; die "nao consegui gravar $1"
}

_lid_plist() {
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LID_LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$LID_SCRIPT</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict>
</plist>
PLIST
}

# O bootout pode voltar antes de o processo sair; um bootstrap em seguida
# falharia com o servico ainda carregado.
_lid_bootout() {
  local i
  for i in {1..40}; do
    launchctl print "system/$LID_LABEL" >/dev/null 2>&1 || return 0
    [ "$i" != 1 ] || launchctl bootout "system/$LID_LABEL" >/dev/null 2>&1 || true
    sleep 0.5
  done
  die 'o controle da tampa antigo nao saiu do launchd'
}

_lid_start() {
  local i
  launchctl enable "system/$LID_LABEL" || return 1
  launchctl bootstrap system "$LID_PLIST" || return 1
  for i in {1..10}; do
    if job_running "system/$LID_LABEL"; then
      # Um processo que morre na partida ainda aparece 'running' por um instante.
      sleep 1; job_running "system/$LID_LABEL"; return
    fi
    sleep 0.5
  done
  return 1
}

# Tira o daemon e devolve o SleepDisabled de antes. Sem estado, nao fomos nos.
_lid_remove() {
  local before i
  _lid_bootout
  rm -f "$LID_PLIST" "$LID_SCRIPT" "$LID_CONF" "$LID_LOG" "$LID_LOG.new"
  before="$(state_get power_sleepdisabled_before)" || return 0
  # Sem comparar com o que gravamos: o daemon alterna entre 0 e 1, e um morto a
  # forca deixa 1 para tras.
  if [ "$(power_sleep_disabled)" != "$before" ]; then pmset -a disablesleep "$before"; fi
  for i in {1..10}; do
    if [ "$(power_sleep_disabled)" = "$before" ]; then
      state_del power_sleepdisabled_before; return 0
    fi
    sleep 0.5
  done
  die "o SleepDisabled nao voltou para $before; confira com: pmset -g"
}

_lid_install() {
  local cur
  if job_running "system/$LID_LABEL" && _power_owned && cmp -s "$SRD_MAC/lid-guard.sh" "$LID_SCRIPT" &&
     [ "$(cat "$LID_CONF")" = "$(power_lid_conf)" ] && [ "$(cat "$LID_PLIST")" = "$(_lid_plist)" ]; then
    log 'controle da tampa: ja instalado e em execucao'; return 0
  fi

  if ! state_get power_sleepdisabled_before >/dev/null; then
    cur="$(power_sleep_disabled)"
    # Sem registro mas com o nosso daemon ali, o 1 e dele, nao o valor original.
    if [ -e "$LID_PLIST" ] || job_running "system/$LID_LABEL"; then cur=0; fi
    # A propriedade so existe depois que alguem a grava, e o daemon trata leitura
    # ausente como motivo para soltar. Gravar 0 nao muda nada e a cria.
    if [ -z "$cur" ]; then pmset -a disablesleep 0; cur=0; fi
    state_set power_sleepdisabled_before "$cur"
  fi

  _lid_bootout
  _power_install "$LID_SCRIPT" 755 < "$SRD_MAC/lid-guard.sh"
  power_lid_conf | _power_install "$LID_CONF" 644
  _lid_plist | _power_install "$LID_PLIST" 644
  if ! plutil -lint "$LID_PLIST" >/dev/null || ! _lid_start; then
    _lid_remove
    die 'o controle da tampa nao subiu; foi removido'
  fi
  log 'controle da tampa: instalado e em execucao'
}

root_power_apply() {
  local cur
  power_load "$1" || die 'configuracao de energia recusada; nada foi alterado'
  [ ! -L "$SUPPORT_DIR" ] || die "recusado: $SUPPORT_DIR e um link simbolico"
  mkdir -p "$SUPPORT_DIR"; chown root:wheel "$SUPPORT_DIR"; chmod 755 "$SUPPORT_DIR"

  if [ -n "$PW_SLEEP_AC" ]; then
    cur="$(power_ac_sleep)"
    [ -n "$cur" ] || die 'nao li o repouso atual na tomada; sem copia do valor, nada foi alterado'
    state_get power_sleep_ac_before >/dev/null || state_set power_sleep_ac_before "$cur"
    state_set power_sleep_ac_set "$PW_SLEEP_AC"
    if [ "$cur" != "$PW_SLEEP_AC" ]; then pmset -c sleep "$PW_SLEEP_AC"; fi
    [ "$(power_ac_sleep)" = "$PW_SLEEP_AC" ] ||
      die 'o repouso na tomada nao mudou; este Mac pode ter uma politica de energia da organizacao'
    log "repouso na tomada: $PW_SLEEP_AC min (antes: $cur)"
  fi

  if has_battery && power_lid_wanted; then _lid_install; else _lid_remove; fi
}

root_power_restore() {
  local before set cur
  _lid_remove
  if before="$(state_get power_sleep_ac_before)" && set="$(state_get power_sleep_ac_set)"; then
    cur="$(power_ac_sleep)"
    if [ "$cur" = "$set" ]; then
      if [ "$cur" != "$before" ]; then pmset -c sleep "$before"; fi
      [ "$(power_ac_sleep)" = "$before" ] || die "o repouso na tomada nao voltou para $before min"
      log "repouso na tomada: de volta a $before min"
    else log 'repouso na tomada: mudou depois do setup, mantido como esta'; fi
  fi
  state_del power_sleep_ac_before; state_del power_sleep_ac_set
  # Outros passos usam a mesma pasta; so sai se ficou vazia.
  [ -s "$STATE_FILE" ] || rm -f "$STATE_FILE"
  rmdir "$SUPPORT_DIR" 2>/dev/null || true
}

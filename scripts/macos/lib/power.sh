# shellcheck shell=bash
# Energia, lado do usuario. root-power.sh tambem carrega este arquivo, pelas
# leituras e pela validacao do power.conf.
#
# Nunca grava lowpowermode/powermode nem timers da bateria: ver power.conf.

LID_LABEL='com.setup-rustdesk.lid-guard'
LID_PLIST="$SRD_ROOT/Library/LaunchDaemons/$LID_LABEL.plist"
LID_SCRIPT="$SUPPORT_DIR/lid-guard.sh"
LID_CONF="$SUPPORT_DIR/lid-guard.conf"
LID_LOG="$SUPPORT_DIR/lid-guard.log"

# _power_int <valor> <min> <max>: inteiro decimal, sem zero a esquerda (o bash
# leria '010' como octal).
_power_int() {
  [[ "$1" =~ ^(0|[1-9][0-9]{0,3})$ ]] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# power_load <arquivo>: preenche PW_*; rc 1 com o motivo em stderr.
power_load() {
  local k v
  for k in sleep_ac lid_on_ac lid_on_battery lid_min_battery lid_poll_seconds; do
    v="$(conf_get "$1" "$k")" || { echo "power.conf: falta $k" >&2; return 1; }
    case "$k" in
      sleep_ac)         PW_SLEEP_AC="$v";    [ -z "$v" ] || _power_int "$v" 0 1440 ;;
      lid_on_ac)        PW_LID_AC="$v";      [ "$v" = Y ] || [ "$v" = N ] ;;
      lid_on_battery)   PW_LID_BATTERY="$v"; [ "$v" = session ] || [ "$v" = never ] ;;
      lid_min_battery)  PW_LID_MIN="$v";     _power_int "$v" 5 95 ;;
      lid_poll_seconds) PW_LID_POLL="$v";    _power_int "$v" 5 300 ;;
    esac || { echo "power.conf: valor invalido em $k" >&2; return 1; }
  done
}
power_lid_wanted() { [ "$PW_LID_AC" = Y ] || [ "$PW_LID_BATTERY" = session ]; }
# O que o daemon le: so valores ja validados.
power_lid_conf() {
  printf 'lid_on_ac=%s\nlid_on_battery=%s\nlid_min_battery=%s\nlid_poll_seconds=%s\n' \
    "$PW_LID_AC" "$PW_LID_BATTERY" "$PW_LID_MIN" "$PW_LID_POLL"
}

# Repouso na tomada, em minutos; vazio se nao der para ler.
power_ac_sleep() {
  { pmset -g custom 2>/dev/null || true; } |
    awk '/^[^ \t].*:$/ { ac = ($0 == "AC Power:") } ac && $1 == "sleep" && $2 ~ /^[0-9]+$/ && !f { print $2; f = 1 }'
}
# 1, 0 ou vazio (propriedade ausente ou ilegivel).
power_sleep_disabled() {
  { ioreg -r -c IOPMrootDomain -d 1 2>/dev/null || true; } |
    awk '/"SleepDisabled" = Yes/ && !f { print 1; f = 1 } /"SleepDisabled" = No/ && !f { print 0; f = 1 }'
}

do_power() {
  local conf; conf="$(conf_file power)"
  power_load "$conf" || die 'corrija o arquivo de energia e rode de novo'
  if [ -n "$PW_SLEEP_AC" ]; then log "tomada: repouso por ociosidade em $PW_SLEEP_AC min (0 = nunca)"; fi
  if power_lid_wanted && has_battery; then
    log "tampa fechada: tomada=$PW_LID_AC, bateria=$PW_LID_BATTERY (acima de $PW_LID_MIN%)"
    log 'enquanto o controle da tampa segura o Mac, Repouso no menu Apple nao tem efeito'
  fi
  root_step power-apply "$conf"
}

undo_power() {
  if [ ! -e "$LID_PLIST" ] && ! state_get power_sleep_ac_before >/dev/null &&
     ! state_get power_sleepdisabled_before >/dev/null; then
    log 'energia: nada para desfazer'; return 0
  fi
  root_step power-restore
}

# Um usuario comum que pudesse trocar estes arquivos rodaria codigo como root.
_power_owned() {
  local f st
  for f in "$SUPPORT_DIR" "$LID_SCRIPT" "$LID_CONF" "$LID_PLIST"; do
    [ ! -L "$f" ] && st="$(stat -f '%u %Lp' "$f" 2>/dev/null)" || return 1
    [ "${st%% *}" = 0 ] && [ $((0${st#* } & 022)) = 0 ] || return 1
  done
}

verify_power() {
  local cur disabled running=0
  if ! power_load "$(conf_file power)" 2>/dev/null; then
    fail 'config/macos/power.conf invalido (rode --power para ver o motivo)'; return 0
  fi

  cur="$(power_ac_sleep)"
  if [ -z "$PW_SLEEP_AC" ]; then log 'repouso na tomada: nao gerenciado (sleep_ac vazio)'
  elif [ -z "$cur" ]; then unknown 'repouso na tomada: o pmset nao informou'
  elif [ "$cur" = "$PW_SLEEP_AC" ]; then pass "repouso na tomada: $cur min (0 = nunca)"
  else fail "repouso na tomada: $cur min, esperado $PW_SLEEP_AC (rode --power)"; fi

  if job_running "system/$LID_LABEL"; then running=1; fi
  if has_battery && power_lid_wanted; then
    if [ ! -e "$LID_PLIST" ]; then fail 'controle da tampa nao instalado (rode --power)'
    else
      if _power_owned; then pass 'controle da tampa: arquivos do root, sem escrita de terceiros'
      else fail 'controle da tampa: arquivo ausente, link ou gravavel por quem nao e root (rode --power)'; fi
      if cmp -s "$SRD_MAC/lid-guard.sh" "$LID_SCRIPT" && [ "$(cat "$LID_CONF" 2>/dev/null)" = "$(power_lid_conf)" ]; then
        pass 'controle da tampa: mesma versao e configuracao do repositorio'
      else fail 'controle da tampa: diferente do repositorio (rode --power)'; fi
      if [ "$running" = 1 ]; then pass 'controle da tampa em execucao'
      else fail 'controle da tampa instalado, mas parado (rode --power)'; fi
      [ ! -r "$LID_LOG" ] || log "ultima mudanca: $(tail -n 1 "$LID_LOG")"
    fi
    warn 'sessao esquecida na bateria: o RustDesk segura o repouso por ociosidade sem limite de carga; com a tampa aberta, lid_min_battery nao vale'
    warn 'na bateria, sem sessao aberta, o Mac dorme e fica inacessivel ate alguem acordar'
  elif [ -e "$LID_PLIST" ] || [ "$running" = 1 ]; then
    fail 'controle da tampa presente, mas desligado na configuracao (rode --power)'
  else log 'tampa fechada: nao se aplica (sem bateria ou desligado na configuracao)'; fi

  disabled="$(power_sleep_disabled)"
  if [ -z "$disabled" ]; then unknown 'SleepDisabled: o sistema nao informou'
  elif [ "$disabled" = 1 ] && [ "$running" = 0 ]; then
    fail 'SleepDisabled ligado sem o controle da tampa: o Mac nao dorme nem por calor ou bateria baixa (desligar: sudo pmset -a disablesleep 0)'
  elif [ "$disabled" = 1 ]; then log 'agora: repouso bloqueado pelo controle da tampa'
  else log 'agora: repouso liberado'; fi
  return 0
}

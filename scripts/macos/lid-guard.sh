#!/bin/bash
# Tampa fechada: liga e desliga o 'pmset disablesleep' conforme a situacao.
# Roda como root pelo LaunchDaemon com.setup-rustdesk.lid-guard, numa copia em
# /Library/Application Support/setup-rustdesk: nao carrega nada do repositorio,
# que e gravavel pelo usuario.
#
# Com SleepDisabled ligado o kernel recusa QUALQUER repouso, inclusive por
# bateria baixa e emergencia termica (xnu, checkSystemSleepAllowed). Por isso a
# regra e: na duvida, solta. Leitura ausente ou estranha conta como duvida.
set -u
umask 022

LOG_MAX_BYTES=65536
# Carregador fraco: a bateria cai mesmo na tomada. Nesta carga devolve ao macOS o
# repouso de bateria baixa, em vez de deixar o Mac apagar.
MIN_ON_AC=3
WANT=0; WHY=''; ROOTDOM=''; LAST_SET=''; LAST_MSG=''; SLEEP_PID=''

load_conf() {
  ON_AC="$(conf lid_on_ac)"; ON_BATTERY="$(conf lid_on_battery)"
  MIN_BATTERY="$(conf lid_min_battery)"; POLL="$(conf lid_poll_seconds)"
  CONF_OK=1
  is_number "$MIN_BATTERY" || CONF_OK=0
  # Sem intervalo valido o 'sleep' falharia e o laco giraria sem pausa.
  is_number "$POLL" && [ "$POLL" -ge 5 ] || { CONF_OK=0; POLL=15; }
}
conf() { sed -n "s/^$1=//p" "$LG_DIR/lid-guard.conf" 2>/dev/null | head -n 1; }
is_number() { case "$1" in ''|*[!0-9]*|????*) return 1 ;; esac; }

# So transicoes: a mesma situacao nao se repete no arquivo.
note() {
  local f="$LG_DIR/lid-guard.log"
  [ "$1" != "$LAST_MSG" ] || return 0
  LAST_MSG="$1"
  if [ -f "$f" ] && [ "$(stat -f %z "$f")" -gt "$LOG_MAX_BYTES" ]; then
    tail -n 200 "$f" > "$f.new" && mv -f "$f.new" "$f"
  fi
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$f"
}

read_rootdomain() { ROOTDOM="$(ioreg -r -c IOPMrootDomain -d 1 2>/dev/null)" || ROOTDOM=''; }
# flag <propriedade>: 1, 0 ou vazio quando nao da para ler.
flag() {
  case "$ROOTDOM" in
    *"\"$1\" = Yes"*) echo 1 ;;
    *"\"$1\" = No"*)  echo 0 ;;
  esac
}

# Preenche WANT e WHY. Precisa de ROOTDOM lido.
decide() {
  local therm batt pct assertions
  WANT=0
  [ "$CONF_OK" = 1 ] || { WHY='configuracao invalida'; return 0; }
  [ -n "$(flag AppleClamshellState)" ] || { WHY='nao li a tampa'; return 0; }
  [ -n "$(flag SleepDisabled)" ] || { WHY='nao li o SleepDisabled'; return 0; }

  therm="$(pmset -g therm 2>/dev/null)" || therm=''
  # 'No thermal warning' e o normal; nivel 0 tambem (IOPM.h, kIOPMThermalLevel*).
  printf '%s\n' "$therm" |
    grep -E 'No thermal warning level has been recorded|Thermal Warning Level = 0$' >/dev/null ||
    { WHY='aviso termico, ou leitura termica indisponivel'; return 0; }

  batt="$(pmset -g batt 2>/dev/null)" || batt=''
  pct="$(printf '%s\n' "$batt" | sed -nE 's/.*InternalBattery.*[^0-9]([0-9]{1,3})%;.*/\1/p' | head -n 1)"
  case "$batt" in
    *"drawing from 'AC Power'"*)
      case "$batt" in *'; charging;'*) ;; *)
        if is_number "$pct" && [ "$pct" -le "$MIN_ON_AC" ]; then
          WHY="na tomada sem carregar, bateria em $MIN_ON_AC% ou menos"; return 0
        fi ;;
      esac
      if [ "$ON_AC" = Y ]; then WANT=1; WHY='na tomada'; else WHY='na tomada, desligado na config'; fi ;;
    *"drawing from 'Battery Power'"*)
      [ "$ON_BATTERY" = session ] || { WHY='na bateria, desligado na config'; return 0; }
      is_number "$pct" || { WHY='nao li a carga da bateria'; return 0; }
      [ "$pct" -gt "$MIN_BATTERY" ] || { WHY="bateria em $MIN_BATTERY% ou menos"; return 0; }
      # Mesma leitura de session_active, em lib/common.sh. Sem 'grep -q': ele sai
      # antes do fim e o que ainda escreve no pipe morreria de SIGPIPE.
      assertions="$(pmset -g assertions 2>/dev/null)" || assertions=''
      if printf '%s\n' "$assertions" |
           grep -E '^[[:space:]]*pid [0-9]+\(RustDesk\):.* PreventUserIdleSystemSleep ' >/dev/null
      then WANT=1; WHY='na bateria, com sessao remota'
      else WHY='na bateria, sem sessao remota'; fi ;;
    *) WHY='nao li a fonte de energia' ;;
  esac
}

# set_flag <0|1>: o pmset so grava a preferencia; quem aplica e o powerd, logo
# depois. Espera o kernel mostrar o valor novo.
set_flag() {
  local i
  pmset -a disablesleep "$1" >/dev/null 2>&1 || true
  LAST_SET="$1"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    read_rootdomain
    [ "$(flag SleepDisabled)" != "$1" ] || return 0
    sleep 0.5
  done
  return 1
}

# Uma avaliacao completa. E o que os testes chamam.
evaluate() {
  local cur
  read_rootdomain; decide
  cur="$(flag SleepDisabled)"
  if [ "$WANT" = 1 ]; then
    if [ "$cur" != 1 ] && ! set_flag 1; then
      # Sem confirmacao nao da para saber quando soltar: desiste ate a proxima.
      set_flag 0 || true
      note 'liberado: o sistema nao aceitou o disablesleep'; return 0
    fi
    note "acordado com a tampa fechada: $WHY"; return 0
  fi

  note "liberado: $WHY"
  [ "$cur" != 0 ] || return 0
  # Leitura ausente: manda soltar uma vez, sem repetir a cada volta.
  [ -n "$cur" ] || [ "$LAST_SET" != 0 ] || return 0
  # Se o valor nao mudou, o sleepnow seria recusado; a proxima volta repete tudo.
  set_flag 0 || return 0
  # Limpar a flag nao faz o kernel reavaliar a tampa (xnu IOPMrootDomain.cpp,
  # kPowerEventUserDisabledSleep so grava a variavel): sem isto ele ficaria
  # acordado dentro da mochila. AppleClamshellCausesSleep = No quer dizer monitor
  # externo na tomada, em que ficar acordado com a tampa fechada e o normal.
  if [ "$(flag AppleClamshellState)" = 1 ] && [ "$(flag AppleClamshellCausesSleep)" != 0 ]; then
    note "repouso pedido, tampa fechada: $WHY"
    pmset sleepnow >/dev/null 2>&1 || true
  fi
}

# Ao sair so solta a flag, sem pedir repouso: quem para o daemon pode estar
# conectado por aqui, e as protecoes do kernel ja voltam a valer.
release() {
  trap '' TERM INT HUP
  [ -z "$SLEEP_PID" ] || kill "$SLEEP_PID" 2>/dev/null
  pmset -a disablesleep 0 >/dev/null 2>&1
  note 'liberado: daemon encerrado'
}

main() {
  load_conf
  trap 'exit 0' TERM INT HUP
  trap release EXIT
  while :; do
    evaluate
    # Em segundo plano com 'wait': o bash so atende ao TERM depois que o comando
    # em primeiro plano termina, e o launchd mata em 20 s com a flag ainda ligada.
    sleep "$POLL" & SLEEP_PID=$!
    wait "$SLEEP_PID"; SLEEP_PID=''
  done
}

# Carregado com '.', so define as funcoes (testes).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  export PATH=/usr/bin:/bin:/usr/sbin:/sbin
  LG_DIR="$(cd "$(dirname "$0")" && pwd)" || exit 1
  main
fi

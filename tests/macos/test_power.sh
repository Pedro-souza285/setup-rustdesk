#!/bin/bash
. "$(dirname "$0")/lib.sh"
GUARD="$T_REPO/scripts/macos/lid-guard.sh"
HELPER="$T_REPO/scripts/macos/root-helper.sh"

STUBS="$(mktemp -d)"; trap 'rm -rf "$STUBS"' EXIT

# Mac falso: cada leitura vem de um arquivo em $M, e as gravacoes mudam o arquivo,
# para as conferencias por efeito valerem no teste.
machine() {
  export M="$T_DIR/m"; mkdir -p "$M"
  put src 'AC Power'; put pct 80; put sd No; put lid No; put causes Yes; put session 0; put carga discharging
  put ac 10; put therm 'Note: No thermal warning level has been recorded'
  stub pmset '
    case "$*" in
      "-g batt") printf "Now drawing from '\''%s'\''\n" "$(<$M/src)"
        [ ! -s $M/pct ] || printf " -InternalBattery-0 (id=7209059)\t%s%%; %s; 1:09 remaining present: true\n" "$(<$M/pct)" "$(<$M/carga)" ;;
      "-g therm") cat $M/therm ;;
      "-g custom") printf "Battery Power:\n networkoversleep     0\n sleep                1\nAC Power:\n displaysleep         30\n networkoversleep     0\n sleep                %s\n" "$(<$M/ac)" ;;
      "-g assertions") printf "Assertion status system-wide:\n   PreventUserIdleSystemSleep     1\n   pid 9(caffeinate): [0x1] 00:00:01 PreventUserIdleSystemSleep named: \"RustDesk\"\n"
        [ "$(<$M/session)" = 0 ] || printf "   pid 77(RustDesk): [0x2] 00:00:01 PreventUserIdleSystemSleep named: \"x\"\n" ;;
      "-c sleep "*) [ -e $M/ac_travado ] || echo "$3" > $M/ac ;;
      "-a disablesleep 1") [ -e $M/sd_travado ] || echo Yes > $M/sd ;;
      "-a disablesleep 0") [ -e $M/sd_travado ] || echo No > $M/sd ;;
      sleepnow) echo "sleepnow com SleepDisabled=$(<$M/sd)" >> "$CALLS" ;;
    esac'
  stub ioreg 'echo "+-o IOPMrootDomain"
    [ ! -s $M/causes ] || echo "      \"AppleClamshellCausesSleep\" = $(<$M/causes)"
    [ ! -s $M/lid ] || echo "      \"AppleClamshellState\" = $(<$M/lid)"
    [ ! -s $M/sd ] || echo "      \"SleepDisabled\" = $(<$M/sd)"'
  # So conhece o servico depois do bootstrap; morto = carregado, mas parado.
  stub launchctl '
    case "$1" in
      print) [ -e $M/loaded ] || exit 113
        [ -e $M/morto ] && echo "	state = spawn scheduled" || echo "	state = running" ;;
      bootstrap) [ ! -e $M/loaded ] || exit 5; touch $M/loaded ;;
      bootout) rm -f $M/loaded ;;
    esac'
  stub sleep ':'
  # No teste o dono e quem roda; so troca o uid, o modo e o verdadeiro.
  stub stat '/usr/bin/stat "$@" | sed "s/^$(/usr/bin/id -u) /0 /"'
}
put() { printf '%s' "$2" > "$M/$1"; }
get() { printf '%s' "$(<"$M/$1")"; }
load() { . "$T_REPO/scripts/macos/lib/common.sh"; . "$T_REPO/scripts/macos/lib/power.sh"; }
conf_set() { sed -i '' "s/^$1=.*/$1=$2/" "$SRD_CONF_DIR/power.conf"; }
apply() { /bin/bash "$HELPER" power-apply "$SRD_CONF_DIR/power.conf"; }
restore() { /bin/bash "$HELPER" power-restore; }
SUP() { echo "$SRD_ROOT/Library/Application Support/setup-rustdesk"; }
PLIST() { echo "$SRD_ROOT/Library/LaunchDaemons/com.setup-rustdesk.lid-guard.plist"; }

# guard [comandos]: carrega o daemon sem o laco, com a config do repo.
guard() {
  mkdir -p "$T_DIR/lg"
  [ -f "$T_DIR/lg/lid-guard.conf" ] || grep '^lid_' "$SRD_CONF_DIR/power.conf" > "$T_DIR/lg/lid-guard.conf"
  G="$GUARD" LG_DIR="$T_DIR/lg" /bin/bash -c '. "$G"; load_conf; '"${1:-evaluate}"
}
# quer <Yes|No> <descricao>: avalia partindo dos dois valores da flag.
quer() {
  put sd Yes; guard 'evaluate; cp "$M/sd" "$M/sd1"; printf No > "$M/sd"; evaluate'
  eq "$1" "$(get sd1)" "($2, partindo de Yes)"; eq "$1" "$(get sd)" "($2, partindo de No)"
}

t_decisao() {
  machine
  quer Yes tomada
  put pct ''; quer Yes 'tomada sem carga legivel'
  put carga 'AC attached; not charging'; put pct 4; quer Yes 'carregador fraco, ainda com carga'
  put pct 3; quer No 'carregador fraco, bateria no fim'
  put carga charging; quer Yes 'carregando'; put pct 80
  put src 'Battery Power'; quer No 'bateria sem sessao'
  put session 1; quer Yes 'bateria com sessao'
  put pct 100; quer Yes 'carga de tres digitos'
  put pct 16; quer Yes 'acima do limite'
  put pct 15; quer No 'no limite'
  put pct 5; quer No 'abaixo do limite'
}
t_config_desliga() {
  machine; put session 1; mkdir -p "$T_DIR/lg"
  conf_set lid_on_ac N; quer No 'tomada desligada'
  put src 'Battery Power'; quer Yes 'bateria nao depende da tomada'
  rm "$T_DIR/lg/lid-guard.conf"; conf_set lid_on_battery never; quer No 'bateria never'
}
t_leitura_ausente() {
  machine; put session 1
  put lid ''; quer No 'tampa ilegivel'; put lid No
  put therm ''; quer No 'termica ilegivel'
  put therm 'Thermal Warning Level = 5'; quer No 'aviso termico'
  put therm 'Thermal Warning Level = 100'; quer No 'aviso termico alto'
  put therm 'Thermal Warning Level = 0'; quer Yes 'nivel normal'
  put src 'UPS Power'; quer No 'fonte desconhecida'
  put src 'Battery Power'; put pct ''; quer No 'carga ilegivel'; put pct 80
  sed -i '' 's/^lid_min_battery=.*/lid_min_battery=x/' "$T_DIR/lg/lid-guard.conf"; quer No 'config invalida'
  rm "$T_DIR/lg/lid-guard.conf"; put src 'AC Power'
  # SleepDisabled ilegivel: solta uma vez, sem repetir a cada volta.
  put sd ''; touch "$M/sd_travado"; : > "$CALLS"; guard 'evaluate; evaluate; evaluate'
  eq 1 "$(grep -c 'disablesleep 0' "$CALLS")"; not_called 'disablesleep 1'
}
t_so_grava_na_mudanca() {
  machine; guard 'evaluate; evaluate; evaluate'
  eq 1 "$(grep -c 'pmset -a' "$CALLS")"; not_called 'pmset sleepnow'
  put src 'Battery Power'; : > "$CALLS"; guard 'evaluate; evaluate; evaluate'
  eq 1 "$(grep -c 'pmset -a' "$CALLS")"
}
t_sleepnow() {
  machine; put lid Yes; put sd Yes; put src 'Battery Power'
  guard 'evaluate; evaluate'
  eq 1 "$(grep -c '^pmset sleepnow' "$CALLS")"
  # Com a flag ainda ligada o kernel recusaria o pedido.
  called 'sleepnow com SleepDisabled=No'
  : > "$CALLS"; put sd Yes; put lid No; guard; not_called 'pmset sleepnow'
  # Monitor externo na tomada: o kernel diz que a tampa nao causa repouso.
  : > "$CALLS"; put sd Yes; put lid Yes; put causes No; put therm 'Thermal Warning Level = 5'
  put src 'AC Power'; guard; eq No "$(get sd)"; not_called 'pmset sleepnow'
  # Ja estava solto: nada de derrubar um dark wake com a tampa fechada.
  : > "$CALLS"; put sd No; put causes Yes; guard; not_called 'pmset sleepnow'
}
t_flag_nao_solta() {
  machine; put lid Yes; put sd Yes; put src 'Battery Power'; touch "$M/sd_travado"
  guard 'evaluate; evaluate'
  not_called 'pmset sleepnow'; eq 2 "$(grep -c 'disablesleep 0' "$CALLS")"
}
t_flag_nao_liga() {
  machine; touch "$M/sd_travado"; guard; called 'disablesleep 1'; called 'disablesleep 0'
}
t_log() {
  machine; guard 'evaluate; evaluate; echo "Battery Power" | tr -d "\n" > $M/src; evaluate; evaluate'
  local l="$T_DIR/lg/lid-guard.log"; eq 2 "$(grep -c . "$l")"
  has 'na tomada' "$(sed -n 1p "$l")"; has 'sem sessao remota' "$(sed -n 2p "$l")"
  awk 'BEGIN { while (i++ < 5000) print "linha antiga de log" }' > "$l"; guard
  [ "$(/usr/bin/stat -f %z "$l")" -lt 65536 ]; has 'sem sessao remota' "$(tail -n 1 "$l")"
}
t_laco() {
  # sleep verdadeiro: o TERM tem de interromper a espera e soltar a flag.
  machine; rm "$T_DIR/bin/sleep"; mkdir -p "$T_DIR/lg"; conf_set lid_poll_seconds 60
  grep '^lid_' "$SRD_CONF_DIR/power.conf" > "$T_DIR/lg/lid-guard.conf"
  G="$GUARD" LG_DIR="$T_DIR/lg" /bin/bash -c '. "$G"; main' & local p=$! i ini
  for i in {1..50}; do [ "$(get sd)" != Yes ] || break; sleep 0.1; done
  eq Yes "$(get sd)"; ini=$SECONDS
  kill -TERM "$p"; wait "$p" || true
  eq No "$(get sd)"; [ $((SECONDS - ini)) -lt 5 ] || { echo 'TERM demorou'; exit 1; }
  not_called 'pmset sleepnow'
  eq 1 "$(grep -c 'pmset -g batt' "$CALLS")" '(laco sem pausa)'
}
t_poll_invalido() {
  machine; mkdir -p "$T_DIR/lg"; local v
  for v in '' 0 abc 1; do echo "lid_poll_seconds=$v" > "$T_DIR/lg/lid-guard.conf"; eq 15 "$(guard 'echo $POLL')"; done
}
t_guard_autonomo() {
  # A copia roda como root: nao pode carregar o repo nem herdar o PATH.
  hasnt 'common.sh"' "$(grep -vE '^ *#' "$GUARD")"
  has 'export PATH=/usr/bin:/bin:/usr/sbin:/sbin' "$(cat "$GUARD")"
}

t_apply() {
  machine; apply
  eq 0 "$(get ac)"; load
  eq 10 "$(state_get power_sleep_ac_before)"; eq 0 "$(state_get power_sleep_ac_set)"
  eq 0 "$(state_get power_sleepdisabled_before)"
  cmp "$GUARD" "$(SUP)/lid-guard.sh"
  eq 755 "$(/usr/bin/stat -f %Lp "$(SUP)/lid-guard.sh")"; eq 644 "$(/usr/bin/stat -f %Lp "$(PLIST)")"
  eq 'lid_on_ac=Y lid_on_battery=session lid_min_battery=15 lid_poll_seconds=15' "$(tr '\n' ' ' < "$(SUP)/lid-guard.conf" | sed 's/ $//')"
  /usr/bin/plutil -lint "$(PLIST)"
  eq "$(SUP)/lid-guard.sh" "$(/usr/bin/plutil -extract ProgramArguments.1 raw -o - "$(PLIST)")"
  eq true "$(/usr/bin/plutil -extract KeepAlive raw -o - "$(PLIST)")"
  eq true "$(/usr/bin/plutil -extract RunAtLoad raw -o - "$(PLIST)")"
  eq 4 "$(grep -c '^chown root:wheel' "$CALLS")"
  local n_en n_bo
  n_en="$(grep -n 'launchctl enable system/com.setup-rustdesk.lid-guard' "$CALLS" | cut -d: -f1)"
  n_bo="$(grep -n 'launchctl bootstrap system ' "$CALLS" | cut -d: -f1)"; [ "$n_en" -lt "$n_bo" ]
  # Nada de bateria nem de desempenho.
  local w; w="$(grep '^pmset ' "$CALLS" | grep -v '^pmset -g ')"; eq 'pmset -c sleep 0' "$w"
}
t_reaplicar() {
  machine; apply; : > "$CALLS"; apply
  not_called 'launchctl bootout'; not_called 'pmset -c'; load
  eq 10 "$(state_get power_sleep_ac_before)" '(original sobrescrito)'
  # Mudou a config: troca o daemon vivo, tirando o antigo antes.
  put sd Yes; conf_set lid_min_battery 30; conf_set sleep_ac 60; apply
  called 'launchctl bootout'; eq 60 "$(get ac)"
  has 'lid_min_battery=30' "$(cat "$(SUP)/lid-guard.conf")"
  eq 10 "$(state_get power_sleep_ac_before)"; eq 0 "$(state_get power_sleepdisabled_before)" '(flag do daemon virou original)'
  eq 60 "$(state_get power_sleep_ac_set)"
}
t_estado_perdido() {
  # Registro apagado com o daemon segurando: o 1 dele nao pode virar 'original'.
  machine; apply; put sd Yes; rm "$(SUP)/state.conf"; conf_set lid_min_battery 30; apply
  load; eq 0 "$(state_get power_sleepdisabled_before)"; put sd Yes; restore; eq No "$(get sd)"
}
t_valores_invalidos() {
  machine; load; local par
  for par in 'sleep_ac=-1' 'sleep_ac=010' 'sleep_ac=9999' 'sleep_ac=1;id' 'lid_on_ac=y' 'lid_on_ac=' \
             'lid_on_battery=always' 'lid_min_battery=0' 'lid_min_battery=99' 'lid_poll_seconds=1' 'lid_poll_seconds=x'; do
    cp "$T_REPO/config/macos/power.conf" "$SRD_CONF_DIR/"; conf_set "${par%%=*}" "${par#*=}"
    eq 1 "$(rc_of power_load "$SRD_CONF_DIR/power.conf")" "($par)"
  done
  eq 1 "$(rc_of apply)"; not_called 'pmset -c'; not_called 'pmset -a'; not_called 'launchctl'; [ ! -e "$(SUP)" ]
  cp "$T_REPO/config/macos/power.conf" "$SRD_CONF_DIR/"; eq 0 "$(rc_of power_load "$SRD_CONF_DIR/power.conf")"
  sed -i '' '/^lid_on_ac/d' "$SRD_CONF_DIR/power.conf"; eq 1 "$(rc_of apply)" '(chave ausente)'
}
t_sleep_vazio() { machine; conf_set sleep_ac ''; apply; eq 10 "$(get ac)"; load; eq 1 "$(rc_of state_get power_sleep_ac_before)"; }
t_sem_efeito() {
  machine; touch "$M/ac_travado"; eq 1 "$(rc_of apply)"; not_called 'launchctl bootstrap'
}
t_sem_bateria() {
  machine; put pct ''; apply; eq 0 "$(get ac)"; not_called 'launchctl bootstrap'; not_called 'pmset -a'; [ ! -e "$(PLIST)" ]
}
t_tampa_desligada() {
  machine; apply; put sd Yes; conf_set lid_on_ac N; conf_set lid_on_battery never; apply
  [ ! -e "$(PLIST)" ]; [ ! -e "$(SUP)/lid-guard.sh" ]; [ ! -e "$M/loaded" ]; eq No "$(get sd)"
  eq 0 "$(get ac)"
}
t_links() {
  machine; mkdir -p "$(SUP)"; : > "$T_DIR/alvo"
  ln -s "$T_DIR/alvo" "$(SUP)/lid-guard.sh"; eq 1 "$(rc_of apply)"; [ ! -s "$T_DIR/alvo" ]
  not_called 'launchctl bootstrap'
  rm -rf "$(SUP)"; mkdir "$T_DIR/outra"; ln -s "$T_DIR/outra" "$(SUP)"; : > "$CALLS"
  eq 1 "$(rc_of apply)"; not_called 'pmset -c'; eq '' "$(ls "$T_DIR/outra")"
}
t_daemon_nao_sobe() {
  machine; touch "$M/morto"; eq 1 "$(rc_of apply)"
  [ ! -e "$(PLIST)" ]; [ ! -e "$(SUP)/lid-guard.sh" ]; [ ! -e "$M/loaded" ]
}
t_plist_invalido() {
  machine; stub plutil 'exit 1'; eq 1 "$(rc_of apply)"; not_called 'launchctl bootstrap'; [ ! -e "$(PLIST)" ]
}
t_restore() {
  machine; apply; put sd Yes; restore
  eq 10 "$(get ac)"; eq No "$(get sd)"; [ ! -e "$M/loaded" ]; [ ! -e "$(PLIST)" ]; [ ! -e "$(SUP)" ]
}
t_restore_original_ligado() { machine; put sd Yes; apply; put sd No; restore; eq Yes "$(get sd)"; }
t_restore_mudado() {
  machine; apply; put ac 25; echo 'outro=1' >> "$(SUP)/state.conf"; restore
  eq 25 "$(get ac)"; eq 'outro=1' "$(cat "$(SUP)/state.conf")"
}
t_restore_falha_guarda_estado() {
  machine; apply; touch "$M/ac_travado"; eq 1 "$(rc_of restore)"; load; eq 10 "$(state_get power_sleep_ac_before)"
}
t_passos_usuario() {
  machine; load; undo_power; not_called sudo
  (SRD_DRY_RUN=1; do_power >/dev/null); not_called sudo; eq 10 "$(get ac)"
  do_power; called 'sudo /bin/bash'; eq 0 "$(get ac)"
  undo_power; eq 10 "$(get ac)"
}
# contagem <funcao>: roda verify_power e devolve a saida; nada pode ser alterado.
verifica() { : > "$CALLS"; load; verify_power > "$T_DIR/v"; cat "$T_DIR/v"; not_called sudo; not_called 'pmset -a'; not_called 'pmset -c'; not_called 'launchctl boot'; }
t_verify_ok() {
  machine; apply; put sd Yes; local o; o="$(verifica)"
  hasnt '[FALHA]' "$o"; hasnt '[NAO VERIFICAVEL]' "$o"; has 'controle da tampa em execucao' "$o"
  has 'sem limite de carga' "$o"; has 'fica inacessivel' "$o"
}
t_verify_nada_instalado() {
  machine; local o; o="$(verifica)"; has '[FALHA] repouso na tomada: 10' "$o"; has '[FALHA] controle da tampa nao instalado' "$o"
  # Sem nenhuma leitura: nao verificavel, nunca PASS.
  stub pmset 'exit 1'; stub ioreg 'exit 1'; o="$(verifica)"
  hasnt '[PASS]' "$o"; has '[NAO VERIFICAVEL] repouso na tomada' "$o"; has '[NAO VERIFICAVEL] SleepDisabled' "$o"
}
t_verify_falhas() {
  machine; apply; local o
  put sd Yes; touch "$M/morto"; o="$(verifica)"; has '[FALHA] controle da tampa instalado, mas parado' "$o"
  has '[FALHA] SleepDisabled ligado sem' "$o"; rm "$M/morto"
  chmod g+w "$(SUP)/lid-guard.sh"; has '[FALHA] controle da tampa: arquivo' "$(verifica)"; chmod g-w "$(SUP)/lid-guard.sh"
  hasnt '[FALHA]' "$(verifica)"
  rm "$T_DIR/bin/stat"; has '[FALHA] controle da tampa: arquivo' "$(verifica)"; machine; touch "$M/loaded"; put ac 0
  echo '# velho' >> "$(SUP)/lid-guard.sh"; has '[FALHA] controle da tampa: diferente' "$(verifica)"
  conf_set lid_on_ac N; conf_set lid_on_battery never; has 'presente, mas desligado' "$(verifica)"
  conf_set lid_on_ac talvez; has 'power.conf invalido' "$(verifica)"
}
t_verify_sem_bateria() { machine; put pct ''; put ac 0; local o; o="$(verifica)"; hasnt '[FALHA]' "$o"; hasnt '[AVISO]' "$o"; }

# Tres grupos em paralelo: em serie o arquivo passa de 30 s numa maquina ocupada.
casos_daemon() {
  it 'daemon: decide por fonte, sessao e carga' t_decisao
  it 'daemon: respeita a config' t_config_desliga
  it 'daemon: leitura ausente ou aviso termico solta' t_leitura_ausente
  it 'daemon: so grava quando muda' t_so_grava_na_mudanca
  it 'daemon: repouso ao soltar com a tampa fechada, menos com monitor' t_sleepnow
  it 'daemon: insiste em soltar e nao pede repouso antes' t_flag_nao_solta
  it 'daemon: desiste se o sistema nao aceita a flag' t_flag_nao_liga
  it 'daemon: log so de mudancas e com tamanho limitado' t_log
  it 'daemon: TERM solta a flag na hora' t_laco
  it 'daemon: intervalo invalido vira 15 s' t_poll_invalido
  it 'daemon: copia autonoma, com PATH fixo' t_guard_autonomo
}
casos_apply() {
  it 'apply: repouso, arquivos, dono, plist e estado' t_apply
  it 'apply: repetir preserva o original e troca o daemon so se mudou' t_reaplicar
  it 'apply: registro perdido nao guarda a flag do daemon' t_estado_perdido
  it 'apply: valor invalido nao altera nada' t_valores_invalidos
  it 'apply: sleep_ac vazio nao mexe no repouso' t_sleep_vazio
  it 'apply: falha se o pmset nao teve efeito' t_sem_efeito
  it 'apply: sem bateria so muda o repouso' t_sem_bateria
  it 'apply: tampa desligada remove o daemon' t_tampa_desligada
  it 'apply: recusa link simbolico' t_links
  it 'apply: daemon que nao sobe e removido' t_daemon_nao_sobe
  it 'apply: plist invalido nao e carregado' t_plist_invalido
}
casos_resto() {
  it 'restore: volta tudo e nao deixa arquivo' t_restore
  it 'restore: devolve SleepDisabled ligado pelo usuario' t_restore_original_ligado
  it 'restore: nao toca no que mudou depois' t_restore_mudado
  it 'restore: se falhar, guarda o valor original' t_restore_falha_guarda_estado
  it 'do_power e undo_power: simulacao e estado' t_passos_usuario
  it 'verify: tudo certo, so leitura' t_verify_ok
  it 'verify: nada instalado ou nada legivel' t_verify_nada_instalado
  it 'verify: aponta cada defeito' t_verify_falhas
  it 'verify: Mac sem bateria' t_verify_sem_bateria
}
for g in daemon apply resto; do "casos_$g" > "$STUBS/$g.out" & done
wait
for g in daemon apply resto; do
  cat "$STUBS/$g.out"
  T_PASS=$((T_PASS + $(grep -c '^  \[PASS\]' "$STUBS/$g.out")))
  T_FAIL=$((T_FAIL + $(grep -c '^  \[FALHA\]' "$STUBS/$g.out")))
done
# Um grupo que morresse no meio sumiria da conta sem reprovar nada.
[ $((T_PASS + T_FAIL)) = "$(grep -c "^  it '" "$0")" ] || { echo 'casos faltando'; exit 1; }
finish

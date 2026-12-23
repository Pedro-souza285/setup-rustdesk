#!/bin/bash
. "$(dirname "$0")/lib.sh"

# load [com|sem] binario. launchctl e herdr falsos guardam o estado em arquivos:
#   carregado = job no launchd; vivo = servidor no ar; pid = servidor e do job.
load() {
  export HOME="$T_DIR/ca sa & <cia>" ESTADO="$T_DIR/estado"; unset XDG_CONFIG_HOME
  mkdir -p "$HOME/.local/bin" "$ESTADO"
  stub launchctl '
    alvo="gui/$(id -u)"
    case "$1" in
      print) case "$2" in
          "$alvo") [ ! -f "$ESTADO/sem-gui" ] ;;
          "$alvo/com.setup-rustdesk.herdr") [ -f "$ESTADO/carregado" ] || exit 113
            [ ! -f "$ESTADO/pid" ] || printf "\tstate = running\n\tpid = 4242\n" ;;
          *) exit 113 ;; esac ;;
      bootstrap) [ "$2" = "$alvo" ] && [ -f "$3" ] || exit 5
        touch "$ESTADO/carregado"; [ -f "$ESTADO/vivo" ] || touch "$ESTADO/vivo" "$ESTADO/pid" ;;
      kickstart) touch "$ESTADO/vivo" "$ESTADO/pid" ;;
      bootout) rm -f "$ESTADO/carregado"; [ ! -f "$ESTADO/pid" ] || rm -f "$ESTADO/pid" "$ESTADO/vivo" ;;
    esac'
  stub sleep ':'
  # Como o de verdade: o status sai com 0 vivo ou parado.
  stub herdr '
    case "$*" in
      --version) echo "herdr 0.9.5" ;;
      "status server") if [ -f "$ESTADO/vivo" ]; then printf "status: running\nversion: 0.9.5\n"
                       else echo "status: not running"; fi ;;
    esac'
  [ "$1" = sem ] || ln -s "$T_DIR/bin/herdr" "$HOME/.local/bin/herdr"
  . "$T_REPO/scripts/macos/lib/common.sh"; . "$T_REPO/scripts/macos/lib/herdr.sh"
}
# O servidor em uso nunca pode ser parado, reiniciado nem ter o job derrubado.
intocado() { not_called 'bootout'; not_called 'server stop'; not_called 'kickstart'; not_called 'kill'; }

t_plist() {
  load com; do_herdr
  plutil -lint -s "$HERDR_PLIST"
  eq "$HOME/.local/bin/herdr" "$(plutil -extract ProgramArguments.4 raw -o - "$HERDR_PLIST")"
  has "$HOME/.local/bin:" "$(plutil -extract EnvironmentVariables.PATH raw -o - "$HERDR_PLIST")"
  has UTF-8 "$(plutil -extract EnvironmentVariables.LANG raw -o - "$HERDR_PLIST")"
  eq true "$(plutil -extract RunAtLoad raw -o - "$HERDR_PLIST")"
  eq false "$(plutil -extract KeepAlive.SuccessfulExit raw -o - "$HERDR_PLIST")"
  eq Aqua "$(plutil -extract LimitLoadToSessionType raw -o - "$HERDR_PLIST")"
  eq "$HOME" "$(plutil -extract WorkingDirectory raw -o - "$HERDR_PLIST")"
  eq "$HOME/Library/Logs/setup-rustdesk/herdr.log" "$(plutil -extract StandardErrorPath raw -o - "$HERDR_PLIST")"
  [ -d "$HOME/Library/Logs/setup-rustdesk" ]; eq 644 "$(stat -f %Lp "$HERDR_PLIST")"
  eq 1 "$(ls -A "$HOME/Library/LaunchAgents" | wc -l | tr -d ' ')"
  called "bootstrap gui/$(id -u) $HERDR_PLIST"
}
t_xdg() {
  load com; export XDG_CONFIG_HOME="$T_DIR/x & y"; . "$T_REPO/scripts/macos/lib/herdr.sh"; do_herdr
  [ -f "$T_DIR/x & y/herdr/config.toml" ]; [ ! -e "$HOME/.config" ]
  eq "$XDG_CONFIG_HOME" "$(plutil -extract EnvironmentVariables.XDG_CONFIG_HOME raw -o - "$HERDR_PLIST")"
}
# Executa o que o launchd executaria.
wrapper() {
  local a; a=(); local i
  for i in 0 1 2 3 4; do a[$i]="$(plutil -extract "ProgramArguments.$i" raw -o - "$HERDR_PLIST")"; done
  : > "$CALLS"; "${a[@]}"
}
t_wrapper() {
  load com; do_herdr
  touch "$ESTADO/vivo"; wrapper; not_called 'herdr server'
  rm "$ESTADO/vivo"; wrapper; called 'herdr server'
  rm "$HOME/.local/bin/herdr"; eq 0 "$(rc_of wrapper)"
}
t_servidor_externo() { load com; touch "$ESTADO/vivo"; do_herdr; called bootstrap; intocado; [ -f "$ESTADO/vivo" ]; }
t_idempotente() {
  load com; do_herdr; local antes; antes="$(stat -f %i "$HERDR_PLIST")"; : > "$CALLS"
  do_herdr; eq "$antes" "$(stat -f %i "$HERDR_PLIST")"; intocado; not_called bootstrap; not_called enable
}
t_parado_religa() { load com; do_herdr; rm "$ESTADO/vivo" "$ESTADO/pid"; do_herdr; called kickstart; not_called 'kickstart -k'; }
t_mudou_com_servidor() {
  load com; do_herdr; echo '<!-- velho -->' >> "$HERDR_PLIST"; : > "$CALLS"
  local out; out="$(do_herdr)"; has 'proximo login' "$out"; intocado; not_called bootstrap
  hasnt velho "$(cat "$HERDR_PLIST")"; [ -f "$ESTADO/vivo" ]
}
t_mudou_parado() {
  load com; do_herdr; echo '<!-- velho -->' >> "$HERDR_PLIST"; rm "$ESTADO/vivo" "$ESTADO/pid"; : > "$CALLS"
  do_herdr; called bootout; called bootstrap; [ -f "$ESTADO/carregado" ]
}
t_sem_gui() { load com; touch "$ESTADO/sem-gui"; has 'proximo login' "$(do_herdr)"; [ -f "$HERDR_PLIST" ]; not_called bootstrap; }
t_launchd_recusa() {
  load com; stub launchctl '[ "$1 $2" = "print gui/$(id -u)" ]'
  eq 1 "$(rc_of herdr_agent)"
}
t_config_nova() {
  load com; do_herdr; cmp "$HERDR_CFG" "$SRD_CONF_DIR/herdr.conf"; eq 600 "$(stat -f %Lp "$HERDR_CFG")"
  eq '' "$(herdr_missing_keys)"
}
t_config_preservada() {
  load com; mkdir -p "$(dirname "$HERDR_CFG")"
  printf '[ui]\npane_gaps = true\n[ui.toast]\ndelivery = "segredo"\n' > "$HERDR_CFG"; cp "$HERDR_CFG" "$T_DIR/antes"
  local out; out="$(do_herdr)"; cmp "$HERDR_CFG" "$T_DIR/antes"
  has 'session.resume_agents_on_restore' "$out"; has 'ui.mouse_capture' "$out"
  hasnt pane_gaps "$out"; hasnt ui.toast "$out"; hasnt segredo "$out"; not_called reload-config
}
t_instala() {
  load sem; export FALSO="$T_DIR/bin/herdr"
  stub curl 'while [ $# -gt 1 ]; do [ "$1" != -o ] || d="$2"; shift; done
    printf "%s\n" "#!/bin/sh" "# herdr" "ln -s \"\$FALSO\" \"\$HERDR_INSTALL_DIR/herdr\"" > "$d"; cp "$d" "$ESTADO/instalador"'
  local out; out="$(do_herdr)"; called https://herdr.dev/install.sh; [ -x "$HOME/.local/bin/herdr" ]
  has "$(shasum -a 256 "$ESTADO/instalador" | cut -d' ' -f1)" "$out"; [ -f "$HERDR_PLIST" ]
}
t_instalador_ruim() {
  load sem
  stub curl 'while [ $# -gt 1 ]; do [ "$1" != -o ] || d="$2"; shift; done
    printf "<html>herdr</html>\ntouch \"$ESTADO/rodou\"\n" > "$d"'
  eq 1 "$(rc_of herdr_install)"; [ ! -e "$ESTADO/rodou" ]
  stub curl 'while [ $# -gt 1 ]; do [ "$1" != -o ] || d="$2"; shift; done
    printf "#!/bin/sh\n# herdr\ntouch \"$ESTADO/rodou\"\nif true; then\n" > "$d"'
  eq 1 "$(rc_of herdr_install)"; [ ! -e "$ESTADO/rodou" ]
  stub curl 'exit 22'; eq 1 "$(rc_of herdr_install)"
}
t_dry() {
  load sem; SRD_DRY_RUN=1; do_herdr
  not_called curl; not_called bootstrap; [ ! -e "$HERDR_PLIST" ]; [ ! -e "$HERDR_CFG" ]; [ ! -e "$HERDR_LOG_DIR" ]
}
t_undo_vivo() {
  load com; do_herdr; : > "$CALLS"; local out; out="$(undo_herdr)"
  has 'sair da sessao' "$out"; intocado; [ ! -e "$HERDR_PLIST" ]; [ -f "$HERDR_CFG" ]; [ -x "$HOME/.local/bin/herdr" ]
}
t_undo_externo() {
  load com; touch "$ESTADO/vivo"; do_herdr; undo_herdr
  called bootout; not_called 'server stop'; [ ! -e "$HERDR_PLIST" ]; [ -f "$ESTADO/vivo" ]
}
t_undo_nada() { load sem; undo_herdr; not_called bootout; }
t_undo_dry() { load com; do_herdr; SRD_DRY_RUN=1; undo_herdr; [ -f "$HERDR_PLIST" ]; intocado; }
t_verify_vazio() { load sem; verify_herdr; eq 1 "$SRD_FAIL"; eq 0 "$SRD_PASS"; }
t_verify_ok() {
  load com; do_herdr >/dev/null; : > "$CALLS"; verify_herdr > "$T_DIR/v"; eq 0 "$SRD_FAIL" "$(cat "$T_DIR/v")"
  has logout "$(cat "$T_DIR/v")"; has 'nao tem assinatura' "$(cat "$T_DIR/v")"; intocado; not_called bootstrap
}
t_verify_parado() { load com; do_herdr >/dev/null; rm "$ESTADO/vivo" "$ESTADO/pid"; has 'servidor do Herdr parado' "$(verify_herdr)"; }
t_verify_descarregado() { load com; do_herdr >/dev/null; rm "$ESTADO/carregado"; verify_herdr >/dev/null; eq 1 "$SRD_FAIL"; }
t_verify_plist_ruim() { load com; do_herdr >/dev/null; echo '<plist' > "$HERDR_PLIST"; verify_herdr >/dev/null; eq 1 "$SRD_FAIL"; }

it 'LaunchAgent valido com espaco, & e < no caminho' t_plist
it 'XDG_CONFIG_HOME vale para a config e para o servidor' t_xdg
it 'wrapper: servidor vivo sai com 0, parado inicia, sem binario sai com 0' t_wrapper
it 'servidor aberto por fora nao e tocado' t_servidor_externo
it 'segunda execucao nao muda nada' t_idempotente
it 'servidor parado volta sem reiniciar o agente' t_parado_religa
it 'agente mudou com servidor vivo: so vale no proximo login' t_mudou_com_servidor
it 'agente mudou com servidor parado: recarrega' t_mudou_parado
it 'sem sessao grafica: instala e avisa' t_sem_gui
it 'launchd que nao carrega vira falha' t_launchd_recusa
it 'config criada quando nao existe' t_config_nova
it 'config existente fica igual e lista so nomes que faltam' t_config_preservada
it 'instala pelo script oficial e mostra o SHA-256' t_instala
it 'instalador HTML, cortado ou sem rede nao executa' t_instalador_ruim
it 'simulacao nao baixa, nao grava e nao carrega' t_dry
it 'undo com servidor do agente nao derruba panes' t_undo_vivo
it 'undo com servidor externo descarrega o agente' t_undo_externo
it 'undo sem nada instalado' t_undo_nada
it 'undo em simulacao nao remove' t_undo_dry
it 'verify sem Herdr' t_verify_vazio
it 'verify aprova e avisa logout e assinatura' t_verify_ok
it 'verify le o texto: servidor parado' t_verify_parado
it 'verify reprova agente nao carregado' t_verify_descarregado
it 'verify reprova plist invalido' t_verify_plist_ruim
finish

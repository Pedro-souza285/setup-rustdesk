# shellcheck shell=bash
# Instalacao do RustDesk, parte do root. Segue a transacao do atualizador oficial
# (src/platform/privileges_scripts/update.scpt, 1.5.5): prepara ao lado, para,
# troca, espera o servico responder e, em qualquer falha, volta ao que havia.
. "$SRD_MAC/lib/install.sh"

RI_DAEMON="system/$DAEMON_LABEL"

ri_loaded() { launchctl print "$1" >/dev/null 2>&1; }
# ri_procs: 'uid pid' de cada processo que roda de dentro do bundle instalado.
ri_procs() {
  ps -axo uid=,pid=,comm= | awk -v a="$APP_BIN" -v b="$APP_SERVICE_BIN" '
    { id = $1 " " $2; sub(/^ *[0-9]+ +[0-9]+ +/, ""); sub(/ +$/, ""); if ($0 == a || $0 == b) print id }'
}
# ri_uids <uid do console, 0 = ninguem>: sessoes com RustDesk aberto, mais o console.
ri_uids() { { echo "$1"; ri_procs | cut -d ' ' -f 1; } | sort -un | grep -vx 0 || true; }

# O bootout pode voltar antes de o job sair; carregar de novo nesse meio falha.
ri_stop() {
  local i
  ri_loaded "$1" || return 0
  launchctl bootout "$1" 2>/dev/null || true
  for ((i = 0; i < 30; i++)); do ri_loaded "$1" || return 0; sleep 1; done
  echo "$1 nao parou" >&2; return 1
}
# Janelas do RustDesk nao sao jobs do launchd: saem por sinal.
ri_quit() {
  local pids p i vivos
  pids="$(ri_procs | cut -d ' ' -f 2)"
  [ -n "$pids" ] || return 0
  for p in $pids; do kill "$p" 2>/dev/null || true; done
  for ((i = 0; i < 10; i++)); do
    vivos=''; for p in $pids; do ! kill -0 "$p" 2>/dev/null || vivos="$vivos $p"; done
    [ -n "$vivos" ] || return 0
    sleep 1
  done
  for p in $vivos; do kill -9 "$p" 2>/dev/null || true; done
}
# ri_stop_all <uids>
ri_stop_all() {
  local uid rc=0
  for uid in $1; do ri_stop "gui/$uid/$AGENT_LABEL" || rc=1; done
  ri_stop "$RI_DAEMON" || rc=1
  ri_quit
  # Socket velho passaria por servico pronto.
  for uid in $1 service; do rm -rf "$SRD_ROOT/tmp/RustDesk-$uid"; done
  return "$rc"
}

# ri_start <dominio> <label> <plist>. O enable vem antes porque o 'Parar servico'
# da UI deixa o job desabilitado, e assim o bootstrap falha ate em outro boot.
ri_start() {
  local i
  launchctl enable "$1/$2" || return 1
  if ri_loaded "$1/$2"; then
    job_running "$1/$2" || launchctl kickstart "$1/$2"
    return
  fi
  for i in 1 2 3 4 5; do
    launchctl bootstrap "$1" "$3" 2>/dev/null || true
    ri_loaded "$1/$2" && return 0
    sleep 1
  done
  return 1
}
ri_ready() { [ -S "$2" ] && job_serving "$1" "$2"; }
ri_wait() {
  local i
  for ((i = 0; i < 60; i++)); do ri_ready "$1" "$2" && return 0; sleep 1; done
  return 1
}
ri_all_ready() {
  local uid
  ri_ready "$RI_DAEMON" "$SRD_ROOT/tmp/RustDesk-service/ipc_service" || return 1
  for uid in $1; do ri_ready "gui/$uid/$AGENT_LABEL" "$SRD_ROOT/tmp/RustDesk-$uid/ipc" || return 1; done
}
# ri_start_all <uids>: sobe e so aprova com os dois sockets respondendo.
ri_start_all() {
  local uid i ok=0 ds="$SRD_ROOT/tmp/RustDesk-service/ipc_service"
  ri_start system "$DAEMON_LABEL" "$DAEMON_PLIST" && ri_wait "$RI_DAEMON" "$ds" ||
    { echo 'o servico do sistema nao subiu' >&2; return 1; }
  for uid in $1; do
    ri_start "gui/$uid" "$AGENT_LABEL" "$AGENT_PLIST" &&
      ri_wait "gui/$uid/$AGENT_LABEL" "$SRD_ROOT/tmp/RustDesk-$uid/ipc" ||
      { echo "o RustDesk da sessao do uid $uid nao subiu" >&2; return 1; }
  done
  # Um processo que cai logo depois de subir passaria numa leitura so. E com a
  # janela do RustDesk aberta o servidor sai uma vez, ate ela soltar o socket.
  for i in {1..15}; do
    sleep 2
    if ri_all_ready "$1"; then ok=$((ok + 1)); else ok=0; fi
    [ "$ok" -lt 2 ] || return 0
  done
  echo 'o RustDesk subiu e caiu' >&2; return 1
}

# NUNCA chame este binario com outro argumento, nem --help: ele subiria o servico.
ri_write_plists() {
  "$APP_SERVICE_BIN" --write-plists || return 1
  plutil -replace KeepAlive -bool true "$AGENT_PLIST" || return 1
  plutil -lint -s "$DAEMON_PLIST" "$AGENT_PLIST"
}
ri_protect_plists() { chown root:wheel "$DAEMON_PLIST" "$AGENT_PLIST" && chmod 644 "$DAEMON_PLIST" "$AGENT_PLIST"; }
# O -N tira ACLs, que dariam escrita sem aparecer no modo.
ri_protect_app() { chown -R root:wheel "$1" && chmod -R -N "$1" && chmod -R go-w "$1"; }

ri_attach() {
  if [ "$RI_MACOS" -ge 27 ]; then diskutil image attach --readOnly --nobrowse --mountPoint "$2" "$1" >/dev/null
  else hdiutil attach -readonly -nobrowse -mountpoint "$2" "$1" >/dev/null; fi
}
ri_detach() {
  if [ "$RI_MACOS" -ge 27 ]; then diskutil eject force "$1" >/dev/null; else hdiutil detach "$1" -force >/dev/null; fi
}

# ri_check_app <bundle> <versao>
ri_check_app() {
  local want=x86_64 b
  [ "$(mac_arch)" = x86_64 ] || want=arm64
  [ -d "$1" ] && [ ! -L "$1" ] || die 'o .dmg nao traz o RustDesk.app'
  rd_app_signed "$1" || die 'assinatura do app invalida ou de outro desenvolvedor'
  rd_notarized "$1" || die 'o app nao esta notarizado pela Apple, ou nao deu para confirmar sem rede'
  [ "$(plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist")" = "$2" ] || die "o app do .dmg nao e a versao $2"
  for b in RustDesk service; do
    # 'file' e nao 'lipo', que so existe com as Command Line Tools.
    file -b "$1/Contents/MacOS/$b" | grep -w "$want" >/dev/null || die "o app do .dmg nao e para $want"
  done
}

# Trap de saida: limpa sempre e, com a troca pela metade, volta ao que havia.
ri_finish() {
  local rc=$? p b
  # Ignora novos sinais: um segundo Ctrl-C pararia a volta no meio, sem app.
  trap - EXIT; trap '' INT TERM HUP
  set +e
  if [ "$RI_SWAPPING" = 1 ]; then
    echo '  a troca falhou: voltando ao estado anterior' >&2
    ri_stop_all "$RI_UIDS"
    if [ -e "$RI_OLD" ]; then rm -rf "$APP"; mv "$RI_OLD" "$APP"
    elif [ "$RI_PRE" = 0 ]; then rm -rf "$APP"; fi
    for p in "$DAEMON_PLIST" "$AGENT_PLIST"; do
      b="$RI_TMP/$(basename "$p")"
      if [ -f "$b" ]; then cp -p "$b" "$p"; else rm -f "$p"; fi
    done
    if [ "$RI_RECORDED" = 1 ]; then
      state_del app_preexisted; [ -s "$STATE_FILE" ] || rm -f "$STATE_FILE"; rmdir "$SUPPORT_DIR" 2>/dev/null
    fi
    if [ "$RI_HAD_DAEMON" = 1 ]; then
      ri_start_all "$RI_HAD_UIDS" || echo '  [ERRO] a versao anterior voltou ao lugar, mas o servico dela nao subiu' >&2
    fi
  fi
  [ "$RI_MOUNTED" = 0 ] || ri_detach "$RI_TMP/mnt" 2>/dev/null
  rm -rf "$RI_TMP"
  exit "$rc"
}

ri_record() { state_get app_preexisted >/dev/null || state_set app_preexisted "$1"; }

# Versao certa ja instalada: acerta dono e servico sem derrubar o que roda.
ri_repair() {
  local antes uid velho=0
  # Fecha a escrita antes de conferir: ao contrario, o conferido poderia mudar.
  ri_protect_app "$APP"
  rd_app_signed "$APP" && [ "$(app_version)" = "$1" ] || die 'o app instalado mudou durante a correcao: rode de novo'
  # Regrava sempre: um plist alterado seria carregado como root.
  antes="$({ cat "$DAEMON_PLIST" "$AGENT_PLIST" 2>/dev/null || true; } | cksum)"
  ri_write_plists || die 'nao consegui gravar os plists do servico'
  ri_protect_plists
  [ "$antes" = "$(cat "$DAEMON_PLIST" "$AGENT_PLIST" | cksum)" ] || velho=1
  # Plist ja certo, mas job carregado antes dele: --install rodou com sessao aberta.
  for uid in $2; do ! rd_job_old "$uid" || velho=1; done
  if [ "$velho" = 1 ] && ri_loaded "$RI_DAEMON"; then
    if session_active; then log '[AVISO] o servico em uso e anterior a esta correcao; com sessao aberta, ela so vale depois de reiniciar ou de outro --install'
    else ri_stop_all "$2" || die 'o RustDesk em uso nao parou'; fi
  fi
  ri_start_all "$2" || die 'veja Ajustes > Geral > Itens de Inicio: o RustDesk precisa estar permitido'
  ri_record 1
}

# root_install <dmg, ou - para so corrigir o instalado> <sha256> <versao> <uid do console, 0 = ninguem>
root_install() {
  local dmg="$1" sha="$2" version="$3" uid="$4" p
  case "$uid" in ''|*[!0-9]*) die 'uid invalido' ;; esac
  rd_check_existing
  RI_UIDS="$(ri_uids "$uid")"
  if [ "$dmg" = - ]; then ri_repair "$version" "$RI_UIDS"; return; fi

  RI_PRE=0; [ ! -e "$APP" ] || RI_PRE=1
  RI_OLD="$APP.old.$$" RI_SWAPPING=0 RI_MOUNTED=0 RI_RECORDED=0
  RI_MACOS="$(sw_vers -productVersion)"; RI_MACOS="${RI_MACOS%%.*}"
  RI_TMP="$(mktemp -d "$SRD_ROOT/tmp/.setup-rustdesk.XXXXXX")" # ja nasce 0700
  # Prepara aqui e nao em /Applications, onde um administrador sem senha poderia
  # trocar a copia entre a conferencia e a execucao. O volume e o mesmo.
  RI_NEW="$RI_TMP/RustDesk.app"
  trap ri_finish EXIT; trap 'exit 130' INT TERM HUP

  # O arquivo baixado ainda pertence ao usuario: so vale o hash da copia do root.
  [ -f "$dmg" ] || die 'arquivo .dmg nao encontrado'
  cp "$dmg" "$RI_TMP/rustdesk.dmg"; chmod 400 "$RI_TMP/rustdesk.dmg"
  [ "$(shasum -a 256 "$RI_TMP/rustdesk.dmg" | cut -d ' ' -f 1)" = "$sha" ] || die 'SHA-256 do .dmg diferente do fixado'
  rd_signed "$RI_TMP/rustdesk.dmg" || die 'assinatura do .dmg invalida ou de outro desenvolvedor'
  rd_notarized "$RI_TMP/rustdesk.dmg" || die 'o .dmg nao esta notarizado pela Apple'

  mkdir "$RI_TMP/mnt"
  RI_MOUNTED=1
  ri_attach "$RI_TMP/rustdesk.dmg" "$RI_TMP/mnt" || die 'nao consegui montar o .dmg'
  ri_check_app "$RI_TMP/mnt/RustDesk.app" "$version"
  ditto --noacl --noqtn "$RI_TMP/mnt/RustDesk.app" "$RI_NEW"
  ri_protect_app "$RI_NEW"
  rd_protected "$RI_NEW" || die 'nao consegui proteger a copia do app'
  ri_check_app "$RI_NEW" "$version"
  ri_detach "$RI_TMP/mnt" && RI_MOUNTED=0

  # De novo aqui: alguem pode ter conectado durante o download.
  [ "$RI_PRE" = 0 ] || ! session_active || die 'uma sessao remota abriu durante a instalacao: rode de novo sem ninguem conectado'
  for p in "$DAEMON_PLIST" "$AGENT_PLIST"; do [ ! -f "$p" ] || cp -p "$p" "$RI_TMP/"; done
  RI_HAD_DAEMON=0; ! ri_loaded "$RI_DAEMON" || RI_HAD_DAEMON=1
  RI_HAD_UIDS=''
  for p in $RI_UIDS; do ! ri_loaded "gui/$p/$AGENT_LABEL" || RI_HAD_UIDS="$RI_HAD_UIDS $p"; done

  RI_SWAPPING=1
  # Antes da troca: se a energia cair no meio, a proxima rodada ainda sabe se o
  # app ja existia, e o --undo nao apaga o de outra pessoa.
  state_get app_preexisted >/dev/null || { RI_RECORDED=1; ri_record "$RI_PRE"; }
  ri_stop_all "$RI_UIDS" || die 'o RustDesk em uso nao parou'
  # mv sobre um diretorio existente poria o novo app DENTRO do antigo.
  [ "$RI_PRE" = 0 ] || mv "$APP" "$RI_OLD"
  mv "$RI_NEW" "$APP"
  ri_write_plists || die 'nao consegui gravar os plists do servico'
  ri_protect_plists
  ri_start_all "$RI_UIDS" || die 'se o macOS bloqueou: Ajustes > Geral > Itens de Inicio, permita o RustDesk e rode de novo'
  RI_SWAPPING=0
  rm -rf "$RI_OLD" || echo "  sobrou $RI_OLD: pode apagar" >&2
}

root_uninstall() {
  local uids sobra
  if [ "$(state_get app_preexisted || true)" = 0 ]; then
    uids="$(ri_uids "$(console_uid | grep . || echo 0)")"
    ri_stop_all "$uids" || die 'o RustDesk nao parou: nada foi removido'
    rm -f "$DAEMON_PLIST" "$AGENT_PLIST"
    rm -rf "$APP"
    for sobra in "$APP" "$DAEMON_PLIST" "$AGENT_PLIST"; do [ ! -e "$sobra" ] || die "nao consegui remover $sobra"; done
  elif [ "$(state_get app_preexisted || true)" = 1 ] && [ -f "$AGENT_PLIST" ] && rd_keepalive; then
    # So o ajuste nosso volta. Plist ausente e 'Parar servico': nao o recria. Nao
    # recarrega o job, para nao derrubar um RustDesk que nao e nosso.
    plutil -replace KeepAlive -json '{"SuccessfulExit":false,"AfterInitialDemand":false}' "$AGENT_PLIST" &&
      chown root:wheel "$AGENT_PLIST" && chmod 644 "$AGENT_PLIST" || die 'nao consegui devolver o ajuste original do servico'
  fi
  # Por ultimo: e aqui que esta escrito o que ainda falta desfazer.
  rm -rf "$SUPPORT_DIR"
}

root_purge() {
  [ ! -e "$APP" ] || die 'o RustDesk continua instalado'
  rm -rf "$ROOT_PREFS" "$ROOT_HOME/Library/Logs/RustDesk" "$SRD_ROOT"/var/log/rustdesk_service.{out,err}
}

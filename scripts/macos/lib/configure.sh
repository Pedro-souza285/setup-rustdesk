# shellcheck shell=bash
# Opcoes e senha permanente do RustDesk, e a verificacao das duas.
# So define funcoes: root-configure.sh tambem carrega este arquivo.

# cfg_effective <chave> <valor>: o valor que o RustDesk usa. Vazio ou ausente vira
# o padrao dele. A UI apaga a chave ao voltar ao padrao, entao ausencia nao e erro.
# Fonte: option2bool (hbb_common/src/config.rs); disable-udp foge a regra e so
# desliga com 'Y' literal (src/common.rs, is_udp_disabled).
cfg_effective() {
  if [ -n "$2" ]; then printf '%s\n' "$2"; return 0; fi
  case "$1" in
    enable-udp-punch|enable-ipv6-punch)
      # Com servidor proprio, ausente vale 'N' (src/common.rs, get_local_option).
      if [ -n "$(toml_get "$USER_PREFS/RustDesk2.toml" options custom-rendezvous-server || true)" ]
      then echo N; else echo Y; fi ;;
    enable-*|keep-awake-*) echo Y ;;
    allow-*|stop-service|direct-server|force-always-relay|disable-udp) echo N ;;
    *) echo ;;
  esac
}

# cfg_mismatches <arquivo.toml> <arquivo.conf>: chaves cujo valor efetivo difere.
cfg_mismatches() {
  local pairs line k
  pairs="$(conf_pairs "$2")" || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    k="${line%%=*}"
    [ "$(cfg_effective "$k" "${line#*=}")" = "$(cfg_effective "$k" "$(toml_get "$1" options "$k" || true)")" ] ||
      printf '%s\n' "$k"
  done <<EOF
$pairs
EOF
}

# cfg_apply_local <RustDesk_local.toml>: grava local.conf nesse arquivo.
cfg_apply_local() {
  local pairs line k v lit
  pairs="$(conf_pairs "$(conf_file local)")" || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    k="${line%%=*}"; v="${line#*=}"
    [ "$(toml_get "$1" options "$k" || true)" != "$v" ] || continue
    if dry; then log "[SIMULACAO] $(basename "$1"): $k"; continue; fi
    lit="$(toml_str "$v")" && toml_set "$1" options "$k" "$lit" || return 1
    log "$(basename "$1"): $k"
  done <<EOF
$pairs
EOF
}

# cfg_agent_ready <uid>: espera o --server da sessao atender. Sem ele, '--option'
# grava so no arquivo do root e sai com 0, como se tivesse dado certo.
cfg_agent_ready() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if job_running "gui/$1/$AGENT_LABEL" && [ -e "$SRD_ROOT/tmp/RustDesk-$1/ipc" ]; then return 0; fi
    sleep 1
  done
  return 1
}
cfg_require_agent() {
  [ "$(console_uid)" = "$(id -u)" ] || die 'rode na conta que esta logada na tela deste Mac'
  cfg_agent_ready "$(id -u)" || die 'o servidor do RustDesk nao esta rodando nesta sessao. Se voce parou o servico, ou se nunca instalou, use --install'
}

# Janela do RustDesk (ou o gerenciador de conexoes) aberta nesta conta. Ela guarda
# o RustDesk_local.toml em memoria e regravaria por cima. Nunca imprima esta
# saida do ps: ela pode trazer '--password'.
cfg_window_open() {
  ps -axww -o uid=,command= 2>/dev/null | awk -v u="$(id -u)" '
    $1 == u && match($0, /^ *[0-9]+ +\/.*\/RustDesk\.app\/Contents\/MacOS\/RustDesk( |$)/) {
      if (substr($0, RSTART + RLENGTH) !~ /^--(server|tray)( |$)/) f = 1 }
    END { exit !f }'
}

# O campo nunca vai para variavel nem tela: um 'bash -x' mostraria o hash.
cfg_password_set() { toml_get "$USER_PREFS/RustDesk.toml" '' password 2>/dev/null | grep . >/dev/null; }

do_configure() {
  dry || cfg_require_agent
  # Primeiro o root: e ele que devolve ao usuario um .toml que tenha ficado do root.
  root_step options "$(conf_file default)" "$HOME"
  if ! dry && cfg_window_open; then
    warn 'RustDesk_local.toml nao foi alterado: ha janela do RustDesk ou sessao remota aberta, que regravaria por cima'
    log 'Encerre a sessao, saia do RustDesk (Cmd+Q) e rode de novo: scripts/macos/setup-macos.sh --configure'
    return 0
  fi
  cfg_apply_local "$USER_PREFS/RustDesk_local.toml" || die 'nao consegui gravar RustDesk_local.toml'
}

# read_password <tty|stdin>: define SRD_PASSWORD, sem eco.
read_password() {
  { set +x; } 2>/dev/null   # um 'bash -x' mostraria a senha
  local again=''
  # Se o nome ja veio exportado do ambiente, todo filho herdaria a senha.
  export -n SRD_PASSWORD
  SRD_PASSWORD=''
  if [ "$1" = tty ]; then
    [ -t 0 ] || die 'sem terminal para perguntar a senha: use --password-stdin'
    # Sem eco do comeco ao fim: 'read -s' liga so depois do texto da pergunta e
    # desliga entre as duas, e uma senha colada apareceria na tela.
    trap 'stty echo' EXIT; stty -echo
    IFS= read -r -p '  Senha permanente do RustDesk: ' SRD_PASSWORD || true; echo >&2
  else
    # rc 1 com texto e so a falta do \n no fim.
    IFS= read -r SRD_PASSWORD || true
  fi
  # O RustDesk aceita qualquer coisa; vazia, ele APAGA a senha e responde 'Done!'.
  [ -n "$SRD_PASSWORD" ] || die 'senha vazia'
  [ "${#SRD_PASSWORD}" -ge 8 ] || die 'senha curta: use pelo menos 8 caracteres'
  case "$SRD_PASSWORD" in *[[:cntrl:]]*) die 'a senha tem caractere de controle' ;; esac
  if [ "$1" = tty ]; then
    IFS= read -r -p '  Repita a senha: ' again || true; echo >&2
    stty echo; trap - EXIT
    [ "$SRD_PASSWORD" = "$again" ] || die 'as senhas nao conferem'
  fi
}

do_password() {
  { set +x; } 2>/dev/null
  if dry; then root_step password; return 0; fi
  cfg_require_agent
  # printf e interno do bash: a senha nao aparece na lista de processos.
  printf '%s\n' "$SRD_PASSWORD" | root_step password
  cfg_password_set || die 'o RustDesk aceitou a senha, mas ela nao aparece no RustDesk.toml do usuario'
}

verify_configure() {
  local f name conf bad k n got
  if [ ! -d "$USER_PREFS" ]; then
    fail 'o RustDesk ainda nao gravou config nesta conta: opcoes e senha nao aplicadas'
    return 0
  fi

  bad=0
  for f in "$USER_PREFS" "$USER_PREFS"/*.toml; do
    [ -e "$f" ] || continue
    name="$(basename "$f")"
    got="$(stat -f '%u' "$f")"
    if [ "$got" != "$(id -u)" ]; then
      fail "$name pertence a outro usuario (uid $got): o servidor desta conta nao consegue ler. Rode --configure"; bad=1
    elif [ -f "$f" ] && [ "$(stat -f '%Lp' "$f")" != 600 ]; then
      fail "$name com modo $(stat -f '%Lp' "$f"), esperado 600: outra conta pode ler"; bad=1
    fi
  done
  [ "$bad" = 1 ] || pass 'arquivos de config com dono e modo certos'

  for name in default:RustDesk2.toml local:RustDesk_local.toml; do
    conf="$(conf_file "${name%%:*}")"; f="$USER_PREFS/${name#*:}"; name="${name#*:}"
    if [ -e "$f" ] && [ ! -r "$f" ]; then unknown "opcoes do $name: sem permissao de leitura"; continue; fi
    bad="$(cfg_mismatches "$f" "$conf")" || { fail "opcoes do $name: nao consegui ler $(basename "$conf")"; continue; }
    if [ -z "$bad" ]; then
      n="$(conf_pairs "$conf" | wc -l | tr -d ' ')"; pass "$name: $n opcoes conferem"; continue
    fi
    for k in $bad; do
      if [ "$k" = stop-service ]; then fail 'servico do RustDesk parado (stop-service=Y). Se nao foi de proposito, religue pelo aplicativo ou com --install --configure'
      else fail "$name: $k diferente de $(basename "$conf")"; fi
    done
  done

  if [ -e "$USER_PREFS/RustDesk.toml" ] && [ ! -r "$USER_PREFS/RustDesk.toml" ]; then
    unknown 'senha permanente: RustDesk.toml sem permissao de leitura'
  elif cfg_password_set; then pass 'senha permanente gravada'
  else fail 'senha permanente nao gravada: use --password'; fi

  unknown 'copia do root, que vale na tela de login: so o root le. O --configure confere'

  f="$USER_PREFS/RustDesk2.toml"; [ -r "$f" ] || return 0
  if [ "$(mac_arch)" = x86_64 ] && [ -z "$(toml_get "$f" options audio-input || true)" ] &&
     [ "$(cfg_effective enable-audio "$(toml_get "$f" options enable-audio || true)")" = Y ]; then
    warn 'audio ligado em Mac Intel: a sessao transmite o dispositivo de entrada padrao, ou seja, o MICROFONE'
  fi
  if [ "$(cfg_effective enable-terminal "$(toml_get "$f" options enable-terminal || true)")" = Y ]; then
    warn 'Terminal ligado: na tela de login, sem ninguem logado, ele deve abrir um shell de ROOT so com a senha do RustDesk'
  fi
  return 0
}

# shellcheck shell=bash
# Passos de root das opcoes e da senha. HOME ja e o do root (root-helper.sh).
. "$SRD_MAC/lib/configure.sh"

# O CLI sai com 0 mesmo quando falha; quem chama confere pelo efeito. A entrada
# vem de /dev/null para ele nao consumir a lista de opcoes nem a senha.
rc_cli() { "$APP_BIN" "$@" </dev/null 2>/dev/null || true; }

# rc_console_uid: dono do console, com o --server da sessao dele atendendo.
rc_console_uid() {
  local uid; uid="$(console_uid)"
  [ -n "$uid" ] || die 'ninguem logado na tela deste Mac'
  [ -x "$APP_BIN" ] || die 'RustDesk nao instalado em /Applications'
  cfg_agent_ready "$uid" || die 'o servidor do RustDesk nao esta rodando na sessao do usuario'
  printf '%s\n' "$uid"
}

# rc_fix_owner <uid> <pasta>: devolve ao usuario o que um 'sudo RustDesk' antigo
# deixou como root. Sem seguir links, e ignorando arquivo com mais de um nome: a
# pasta e do usuario, que poderia apontar para um arquivo do sistema.
rc_fix_owner() {
  # -execdir: o chown roda na pasta ja aberta, sem resolver o caminho de novo.
  find "$2" -maxdepth 2 -user 0 \( -type d -o -type f -links 1 -name '*.toml' \) \
    -execdir chown -h "$1" {} \; 2>/dev/null || true
}

# O root so vence na partida se tiver ID e par de chaves; sem eles, a tela de
# login poderia gerar outra identidade.
rc_has_identity() {
  awk '/^key_pair *=/ { k = 1; sub(/^key_pair *=/, "") }
       k && /^\[?[a-z_]+( *=|\])/ { exit }
       k && /[0-9]/ { f = 1; exit }
       END { exit !f }' "$1" 2>/dev/null
}

# root_options <default.conf> <home do usuario do console>
root_options() {
  local uid prefs pairs line k v cur changed='' f bad i
  uid="$(rc_console_uid)" || exit 1
  [ "$(stat -f %u "$2" 2>/dev/null)" = "$uid" ] || die 'a pasta informada nao e do usuario logado na tela'
  prefs="$2/$PREFS_REL"
  rc_fix_owner "$uid" "$prefs"

  pairs="$(conf_pairs "$1")" || exit 1
  log 'conferindo as opcoes com o RustDesk; pode levar um minuto'
  # Repete porque, logo apos a partida, a sincronizacao inicial copia a config
  # antiga do root por cima do que acabou de ser gravado.
  for i in 1 2 3; do
    changed=0
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      k="${line%%=*}"; v="${line#*=}"
      cur="$(rc_cli --option "$k")"
      [ "$(cfg_effective "$k" "$cur")" != "$(cfg_effective "$k" "$v")" ] || continue
      [ "$i" != 1 ] || log "RustDesk2.toml: $k"
      rc_cli --option "$k" "$v" >/dev/null
      changed=1
    done <<EOF
$pairs
EOF
    [ "$changed" = 1 ] || break
    sleep 1
  done
  [ "$changed" = 0 ] || die 'o RustDesk nao manteve as opcoes gravadas'

  # O arquivo do usuario prova que o --server recebeu; o do root vale na tela de
  # login e na proxima partida. O proprio CLI pode ter gravado so o do root.
  for f in "$prefs/RustDesk2.toml" "$ROOT_PREFS/RustDesk2.toml"; do
    for i in 1 2 3 4 5 6 7 8 9 10; do
      bad="$(cfg_mismatches "$f" "$1")"
      [ -n "$bad" ] || break
      sleep 1
    done
    [ -z "$bad" ] || die "opcoes que nao chegaram a config $([ "$f" = "$ROOT_PREFS/RustDesk2.toml" ] && echo 'do root' || echo 'do usuario'): $(echo $bad)"
  done
  cfg_apply_local "$ROOT_PREFS/RustDesk_local.toml" || die 'nao consegui gravar o RustDesk_local.toml do root'
  rc_has_identity "$ROOT_PREFS/RustDesk.toml" ||
    warn 'o root ainda nao tem o ID e as chaves deste Mac. Nao reinicie antes de rodar --configure de novo sem este aviso'
  log 'opcoes conferidas na config do usuario e na do root'
}

# root_password: le a senha da entrada padrao. O CLI oficial so a aceita como
# argumento, entao ela fica visivel no 'ps' enquanto esse unico processo roda.
root_password() {
  { set +x; } 2>/dev/null
  local p='' out
  IFS= read -r p || true
  [ -n "$p" ] || die 'senha vazia'
  rc_console_uid >/dev/null || exit 1
  out="$(rc_cli --password "$p")"; p=''
  # So estas respostas sao conhecidas; qualquer outra nao e repetida, porque
  # poderia conter a senha.
  case "$out" in
    'Done!') log 'senha permanente gravada' ;;
    'Settings are disabled!'|'Changing permanent password is disabled!'|'Changing permanent password was rejected by daemon')
      die "o RustDesk recusou a senha: $out" ;;
    *) die 'o RustDesk nao confirmou a gravacao da senha' ;;
  esac
}

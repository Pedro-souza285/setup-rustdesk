#!/bin/bash
. "$(dirname "$0")/lib.sh"
L="$T_REPO/scripts/macos/lib"
SECRET='seNha-falsa ç$1'


# mod [-x] <funcao> [args]: roda uma funcao do modulo como o setup-macos.sh faria.
mod() {
  local x=''; [ "$1" != -x ] || { x=-x; shift; }
  # shellcheck disable=SC2016
  L="$L" /bin/bash $x -c 'set -euo pipefail; . "$L/common.sh"; . "$L/configure.sh"
    . "$L/permissions.sh"; "$@"' mod "$@" 2>&1
}
# RustDesk falso: responde como o CLI 1.5.5. $T_DIR/mode escolhe o defeito.
#   offline   sem --server: grava so no HOME do processo (root) e sai com 0
#   sync      a primeira gravacao se perde na sincronizacao inicial
#   eco       a senha volta na saida de erro do CLI
fake_app() {
  load; mkdir -p "$(dirname "$APP_BIN")" "$USER_PREFS" "$SRD_ROOT/tmp/RustDesk-$(id -u)"
  : > "$SRD_ROOT/tmp/RustDesk-$(id -u)/ipc"
  ln -s "$T_STUB" "$APP_BIN"
  cat > "${APP_BIN%/*}/.RustDesk" <<FAKE
USER_P='$USER_PREFS'; D='$T_DIR'; . '$L/common.sh'
FAKE
  cat >> "${APP_BIN%/*}/.RustDesk" <<'FAKE'
# O binario de verdade pode ler a entrada; se ler, nao pode levar a lista junto.
cat > /dev/null
mode="$(cat "$D/mode" 2>/dev/null)"; mine="$HOME/Library/Preferences/com.carriez.RustDesk"
printf '%s|%s\n' "$1" "$#" >> "$D/cli"
src="$USER_P"; [ "$mode" != offline ] || src="$mine"
case "$1" in
  --option)
    if [ $# = 2 ]; then toml_get "$src/RustDesk2.toml" options "$2" || echo; exit 0; fi
    if [ "$mode" = sync ]; then rm "$D/mode"; exit 0; fi
    for d in "$src" "$mine"; do
      if [ -n "$3" ]; then toml_set "$d/RustDesk2.toml" options "$2" "'$3'"
      else sed -i '' "/^$2 *=/d" "$d/RustDesk2.toml"; fi
    done ;;
  --password)
    [ "$mode" != eco ] || { echo "erro com $2"; exit 0; }
    [ "$mode" != nega ] || { echo 'Changing permanent password was rejected by daemon'; exit 0; }
    [ "$2" = "$(cat "$D/esperada")" ] || { echo diferente; exit 0; }
    toml_set "$USER_P/RustDesk.toml" '' password "'hash-que-nao-pode-vazar'"; echo 'Done!' ;;
esac
FAKE
  # Poucas opcoes: cada uma custa varios processos. As de verdade estao na verificacao.
  printf 'verification-method=use-permanent-password\nstop-service=N\ndirect-server=Y\n' > "$SRD_CONF_DIR/default.conf"
  : > "$T_DIR/cli"; printf '%s' "$SECRET" > "$T_DIR/esperada"
  mkdir -p "$ROOT_PREFS"; printf "key_pair = [\n    [\n    1,\n],\n    [2],\n]\n" > "$ROOT_PREFS/RustDesk.toml"
  chmod 600 "$ROOT_PREFS/RustDesk.toml"
  stub launchctl "case \"\$*\" in 'print gui/$(id -u)/$AGENT_LABEL') printf '\tstate = running\n\tpid = 77\n' ;; *) exit 113 ;; esac"
  stub sleep ':'; stub ps ':'
}
load() { . "$L/common.sh"; }
writes() { grep -c -- '--option|3' "$T_DIR/cli" || true; }
opt() { toml_get "$1" options "$2" || true; }

t_aplica() {
  fake_app; local out; out="$(mod do_configure)"
  local f; for f in "$USER_PREFS" "$ROOT_PREFS"; do
    eq use-permanent-password "$(opt "$f/RustDesk2.toml" verification-method)"
    eq Y "$(opt "$f/RustDesk2.toml" direct-server)"
    eq N "$(opt "$f/RustDesk_local.toml" enable-check-update)"
    eq 600 "$(stat -f %Lp "$f/RustDesk_local.toml")"
    eq '' "$(opt "$f/RustDesk2.toml" enable-check-update)" 'chave do _local no arquivo errado'
  done
  hasnt FALHA "$out"; hasnt AVISO "$out"
  not_called chown   # nada aqui e do root: o dono nao pode ser trocado
  local n; n="$(writes)"; [ "$n" -gt 0 ]
  mod do_configure >/dev/null; eq "$n" "$(writes)" 'a segunda execucao regravou'
}
t_perdida_na_sincronizacao() {
  fake_app; echo sync > "$T_DIR/mode"; mod do_configure >/dev/null
  mod cfg_mismatches "$USER_PREFS/RustDesk2.toml" "$SRD_CONF_DIR/default.conf" > "$T_DIR/m"; eq '' "$(cat "$T_DIR/m")"
}
t_offline() {
  fake_app; echo offline > "$T_DIR/mode"; local out rc=0
  out="$(mod do_configure)" || rc=$?
  eq 1 "$rc"; has 'nao chegaram a config do usuario' "$out"; hasnt 'opcoes conferidas' "$out"
}
t_sem_agente() {
  fake_app; stub launchctl 'exit 113'; local out rc=0
  out="$(mod do_configure)" || rc=$?; eq 1 "$rc"; has 'nao esta rodando' "$out"; not_called sudo
  # Carregado no launchd, mas sem atender ainda: o CLI cairia no arquivo do root.
  stub launchctl "printf '\tstate = running\n\tpid = 77\n'"; rm "$SRD_ROOT/tmp/RustDesk-$(id -u)/ipc"
  eq 1 "$(rc_of mod do_configure)"; not_called sudo
  # O passo de root recusa por conta propria.
  eq 1 "$(rc_of /bin/bash "$T_REPO/scripts/macos/root-helper.sh" options "$SRD_CONF_DIR/default.conf" "$HOME")"
  eq 1 "$(rc_of /bin/bash "$T_REPO/scripts/macos/root-helper.sh" password <<< "$SECRET")"
  eq '' "$(cat "$T_DIR/cli")"
}
t_home_de_outro() {
  fake_app; stub stat 'case "$*" in "-f %u $HOME_ALVO") echo 12345 ;; *) exec /usr/bin/stat "$@" ;; esac'
  export HOME_ALVO="$HOME"
  eq 1 "$(rc_of /bin/bash "$T_REPO/scripts/macos/root-helper.sh" options "$SRD_CONF_DIR/default.conf" "$HOME")"
  eq '' "$(cat "$T_DIR/cli")"
}
t_parado_na_ui() {
  fake_app; toml_set "$USER_PREFS/RustDesk2.toml" options stop-service "'Y'"
  toml_set "$ROOT_PREFS/RustDesk2.toml" options stop-service "'Y'"
  mod do_configure
  eq N "$(opt "$USER_PREFS/RustDesk2.toml" stop-service)"; eq N "$(opt "$ROOT_PREFS/RustDesk2.toml" stop-service)"
}
t_vazio_remove() {
  fake_app; printf 'approve-mode=\n' > "$SRD_CONF_DIR/default-custom.conf"
  toml_set "$USER_PREFS/RustDesk2.toml" options approve-mode "'click'"
  cp "$USER_PREFS/RustDesk2.toml" "$ROOT_PREFS/"
  mod do_configure >/dev/null
  eq 1 "$(rc_of toml_get "$USER_PREFS/RustDesk2.toml" options approve-mode)"
}
t_valor_com_igual() {
  fake_app; printf 'key=abc=\n' > "$SRD_CONF_DIR/default-custom.conf"
  mod do_configure >/dev/null; eq 'abc=' "$(opt "$USER_PREFS/RustDesk2.toml" key)"
}
t_sem_identidade() {
  fake_app; printf 'enc_id = "x"\nkey_pair = [\n    [],\n    [],\n]\nkey_confirmed = false\n[keys_confirmed]\nrs1 = true\n' > "$ROOT_PREFS/RustDesk.toml"
  has 'Nao reinicie' "$(mod do_configure)"
}
t_janela() {
  fake_app; local app=/Applications/RustDesk.app/Contents/MacOS/RustDesk u; u="$(id -u)"
  local caso; for caso in "$app" "$app --cm" "$app --connect x"; do
    stub ps "printf '%s\n' '  $u $app --server' '  $u $caso'"
    eq 0 "$(rc_of mod cfg_window_open)" "[$caso]"
  done
  has 'nao foi alterado' "$(mod do_configure)"; [ ! -e "$USER_PREFS/RustDesk_local.toml" ]
  stub ps "printf '%s\n' '  $u $app --server' '  0 $app' '  $u awk $app'"
  hasnt 'nao foi alterado' "$(mod do_configure)"; eq N "$(opt "$USER_PREFS/RustDesk_local.toml" enable-check-update)"
}
t_dono() {
  fake_app; toml_set "$USER_PREFS/a b.toml" '' x 1
  # Quem roda o teste faz o papel do uid 0.
  stub find 'a=(); for x in "$@"; do [ "$x" != 0 ] || x="$(id -u)"; a+=("$x"); done; exec /usr/bin/find "${a[@]}"'
  mod do_configure >/dev/null; grep -E "^chown -h $(id -u) (\./)?a b\.toml$" "$CALLS"
}
t_dry() {
  load; local out; out="$(SRD_DRY_RUN=1 mod do_configure)"
  has 'sudo: options' "$out"; has 'enable-check-update' "$out"; not_called sudo; [ ! -e "$USER_PREFS" ]
  fake_app; out="$(printf '%s\n' "$SECRET" | SRD_DRY_RUN=1 mod eval 'read_password stdin; do_password')"
  hasnt "$SECRET" "$out"; has 'sudo: password' "$out"; not_called sudo; eq '' "$(cat "$T_DIR/cli")"
}

senha() { printf '%s\n' "$SECRET" | mod "$@" eval 'read_password stdin; do_password'; }
t_senha() {
  fake_app; local out
  # Com o nome ja exportado, os filhos herdariam a senha.
  export SRD_PASSWORD=antiga; stub sudo 'env > "$T_ENV"; exec "$@"'; export T_ENV="$T_DIR/env"
  out="$(senha -x)"
  has 'senha permanente gravada' "$out"; hasnt "$SECRET" "$out"; hasnt hash-que "$out"
  hasnt seNha "$out"; eq '--password|2' "$(cat "$T_DIR/cli")"
  # Nenhum outro processo a recebeu e nenhum arquivo ficou com ela.
  rm "$T_DIR/esperada"; eq '' "$(grep -rlF "$SECRET" "$T_DIR" || true)"
}
t_senha_recusada() {
  fake_app; local out rc m
  for m in eco nega; do
    echo "$m" > "$T_DIR/mode"; rc=0; out="$(senha)" || rc=$?
    eq 1 "$rc" "$m"; hasnt "$SECRET" "$out"; hasnt 'senha permanente gravada' "$out"
  done
  has 'rejected by daemon' "$out"
}
t_senha_sem_efeito() {
  # 'Done!' sem a senha aparecer no arquivo nao pode passar.
  fake_app; sed -i '' 's/^ *toml_set .*hash-que[^;]*;/:;/' "${APP_BIN%/*}/.RustDesk"
  local out rc=0; out="$(senha)" || rc=$?; eq 1 "$rc"; has 'nao aparece' "$out"
}
t_senha_invalida() {
  local s; for s in '' 'curta12' $'com\ttabulacao' $'final-cr-1\r'; do
    eq 1 "$(printf '%s\n' "$s" | rc_of mod read_password stdin)" "[$s]"
  done
  local out; out="$(printf 'curta12\n' | mod read_password stdin || true)"; hasnt curta12 "$out"
  eq ok "$(printf '  oito 8 ' | mod eval 'read_password stdin; [ "$SRD_PASSWORD" = "  oito 8 " ] && echo ok')"
  eq 1 "$(rc_of mod read_password tty < /dev/null)"
}
t_senha_tty() {
  local out
  # As duas linhas de uma vez, como numa colagem: nenhuma pode aparecer.
  digita() {
    expect -c 'set timeout 10; log_user 1
      spawn -noecho /bin/bash -c {set -euo pipefail; . "$L/common.sh"; . "$L/configure.sh"; read_password tty; echo "ok ${#SRD_PASSWORD}"}
      expect "RustDesk: "; send "'"$1"'\r'"$2"'\r"; expect eof'
  }
  export L
  out="$(digita segredo-a1 segredo-a1)"; has 'ok 10' "$out"; hasnt segredo "$out"
  out="$(digita segredo-a1 segredo-b2)"; has 'nao conferem' "$out"; hasnt 'ok 10' "$out"; hasnt segredo "$out"
  # Recusar a senha nao pode deixar o terminal mudo.
  out="$(expect -c 'set timeout 10
    spawn -noecho /bin/bash -c {(. "$L/common.sh"; . "$L/configure.sh"; read_password tty); stty -a}
    expect "RustDesk: "; send "curta\r"; expect eof')"; has 'senha curta' "$out"; has ' echo ' "$out"; hasnt '-echo ' "$out"
}

certo() {
  load; mkdir -p "$USER_PREFS"; stub launchctl 'exit 113'
  local n
  for n in default:RustDesk2 local:RustDesk_local; do
    { echo '[options]'; conf_pairs "$SRD_CONF_DIR/${n%%:*}.conf" | sed "s/=\(.*\)/ = '\1'/"; } > "$USER_PREFS/${n#*:}.toml"
    chmod 600 "$USER_PREFS/${n#*:}.toml"
  done
  toml_set "$USER_PREFS/RustDesk.toml" '' password "'hash-que-nao-pode-vazar'"
}
R2() { toml_set "$USER_PREFS/RustDesk2.toml" options "$1" "'$2'"; }
t_verify_ok() {
  certo; local out; out="$(mod verify_configure)"
  hasnt FALHA "$out"; has 'senha permanente gravada' "$out"; hasnt hash-que "$out"
  has '[NAO VERIFICAVEL] copia do root' "$out"; has 'shell de ROOT' "$out"; not_called sudo
}
t_verify_ausente_vale_padrao() {
  certo; local f="$USER_PREFS/RustDesk2.toml"
  sed -i '' -E '/^(enable-|allow-|keep-awake|stop-service|disable-udp)/d' "$f"; chmod 600 "$f"
  rm "$USER_PREFS/RustDesk_local.toml"; toml_set "$USER_PREFS/RustDesk_local.toml" options enable-check-update "'N'"
  hasnt FALHA "$(mod verify_configure)"
  # Com servidor proprio, udp/ipv6 punch ausentes valem N; tcp nao.
  R2 custom-rendezvous-server exemplo.invalid; local out; out="$(mod verify_configure)"
  has 'enable-udp-punch diferente' "$out"; has 'enable-ipv6-punch diferente' "$out"; hasnt enable-tcp-punch "$out"
  sed -i '' '/^direct-server/d' "$f"; has 'direct-server diferente' "$(mod verify_configure)"
}
t_verify_errado() {
  certo; R2 stop-service Y; R2 enable-terminal N; chmod 644 "$USER_PREFS/RustDesk.toml"
  toml_set "$USER_PREFS/RustDesk2.toml" '' unlock_pin "''"; local out; out="$(mod verify_configure)"
  has 'servico do RustDesk parado' "$out"; has 'enable-terminal diferente' "$out"
  has 'RustDesk.toml com modo 644' "$out"; hasnt 'shell de ROOT' "$out"
}
t_verify_dono() {
  certo; stub stat 'case "$*" in "-f %u "*RustDesk2.toml) echo 0 ;; *) exec /usr/bin/stat "$@" ;; esac'
  has 'RustDesk2.toml pertence a outro usuario (uid 0)' "$(mod verify_configure)"
}
t_verify_senha() {
  certo; toml_set "$USER_PREFS/RustDesk.toml" '' password "''"
  # Um 'password' de outra secao (proxy) nao conta.
  toml_set "$USER_PREFS/RustDesk.toml" socks password "'x'"
  has 'senha permanente nao gravada' "$(mod verify_configure)"
  rm "$USER_PREFS/RustDesk.toml"; has 'senha permanente nao gravada' "$(mod verify_configure)"
}
t_verify_microfone() {
  certo; V() { mod eval "mac_arch() { echo $1; }; verify_configure"; }
  has MICROFONE "$(V x86_64)"; hasnt MICROFONE "$(V aarch64)"
  R2 audio-input 'Dispositivo virtual'; hasnt MICROFONE "$(V x86_64)"
  R2 audio-input ''; R2 enable-audio N; hasnt MICROFONE "$(V x86_64)"
}
t_verify_nada_instalado() {
  local out rc=0; out="$(mod verify_configure)" || rc=$?; eq 0 "$rc"; has FALHA "$out"; hasnt PASS "$out"
}

it 'aplica as opcoes no usuario e no root, e nao regrava' t_aplica
it 'reaplica o que a sincronizacao inicial desfez' t_perdida_na_sincronizacao
it 'servidor fora do ar: gravar so no root e falha' t_offline
it 'sem o agente, recusa antes do sudo e do CLI' t_sem_agente
it 'root recusa home que nao e do usuario do console' t_home_de_outro
it '--configure religa o servico parado pela UI' t_parado_na_ui
it 'valor vazio remove a chave' t_vazio_remove
it 'valor terminado em = chega inteiro' t_valor_com_igual
it 'avisa se o root ainda nao tem identidade' t_sem_identidade
it 'janela aberta: nao mexe no RustDesk_local.toml' t_janela
it 'devolve ao usuario o .toml que ficou do root' t_dono
it 'simulacao nao altera nem mostra a senha' t_dry
it 'senha: so o RustDesk a recebe e nada a mostra' t_senha
it 'senha recusada falha sem repetir a saida' t_senha_recusada
it 'senha aceita sem efeito e falha' t_senha_sem_efeito
it 'senha vazia, curta ou com controle e recusada' t_senha_invalida
it 'senha no terminal: sem eco e com confirmacao' t_senha_tty
it 'verificacao: tudo certo' t_verify_ok
it 'verificacao: ausente vale o padrao do RustDesk' t_verify_ausente_vale_padrao
it 'verificacao: opcao errada, servico parado e modo aberto' t_verify_errado
it 'verificacao: arquivo de outro dono' t_verify_dono
it 'verificacao: senha ausente' t_verify_senha
it 'verificacao: microfone so em Intel com audio ligado' t_verify_microfone
it 'verificacao: nada instalado' t_verify_nada_instalado
finish

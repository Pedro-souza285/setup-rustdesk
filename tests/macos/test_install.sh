#!/bin/bash
. "$(dirname "$0")/lib.sh"
H="$T_REPO/scripts/macos/root-helper.sh"
UID_C="$(id -u)"   # o /dev/console falso pertence a quem roda o teste

T_DIR="$(mktemp -d)"   # saida dos casos em paralelo
undo() { undo_check "$1"; undo_install "$1"; }
load() { . "$T_REPO/scripts/macos/lib/common.sh"; . "$T_REPO/scripts/macos/lib/install.sh"; }

# mk_app <bundle> <versao>: bundle minimo; o 'service' so sabe gravar os plists.
mk_app() {
  mkdir -p "$1/Contents/MacOS"
  plutil -create xml1 "$1/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string com.carriez.rustdesk "$1/Contents/Info.plist"
  plutil -insert CFBundleShortVersionString -string "$2" "$1/Contents/Info.plist"
  echo "app $2" > "$1/Contents/MacOS/RustDesk"
  ln -s "$T_STUB" "$1/Contents/MacOS/service"
  cat > "$1/Contents/MacOS/.service" <<'SVC'
[ "$*" = --write-plists ] || exit 0
[ ! -e "$T_DIR/plists-falham" ] || exit 1
for p in LaunchDaemons/com.carriez.RustDesk_service LaunchAgents/com.carriez.RustDesk_server; do
  plutil -create xml1 "$SRD_ROOT/Library/$p.plist"
done
plutil -insert KeepAlive -json '{"SuccessfulExit":false,"AfterInitialDemand":false}' "$SRD_ROOT/Library/$p.plist"
SVC
  chmod -R go-w "$1"
}

# Mac falso: launchctl com memoria, dmg que "monta" copiando $T_DIR/dmg-app, e
# find em que o dono de quem roda faz o papel do root.
world() {
  export T_DIR; mkdir -p "$T_DIR/jobs" "$SRD_ROOT/var/log"
  mk_app "$T_DIR/dmg-app" 1.5.5
  echo 'conteudo do dmg' > "$T_DIR/pub.dmg"
  local h; h="$(shasum -a 256 "$T_DIR/pub.dmg" | cut -d ' ' -f 1)"
  sed -i '' "s/^sha256_.*=.*/&X/; s/=[0-9a-f]*X$/=$h/" "$SRD_CONF_DIR/version.conf"
  export SHA="$h"
  stub curl 'while [ $# -gt 1 ]; do [ "$1" != --output ] || cp "$T_DIR/pub.dmg" "$2"; shift; done'
  stub sleep ':'
  stub uname 'if [ "${1:-}" = -m ]; then echo x86_64; else echo Darwin; fi'
  stub sysctl 'exit 1'
  stub sw_vers 'echo 26.1'
  stub file '[ -f "$2" ] && echo "Mach-O 64-bit executable ${FAKE_ARCH:-x86_64}"'
  stub fdesetup 'echo "FileVault is Off."'
  stub profiles 'echo "MDM enrollment: No"'
  stub find 'a=(); for x in "$@"; do [ "$x" != root ] || x="$(id -un)"; a+=("$x"); done; exec /usr/bin/find "${a[@]}"'
  stub hdiutil 'case "$1" in
    attach) cp -R "$T_DIR/dmg-app" "$5/RustDesk.app" ;;
    detach) rm -rf "$2/RustDesk.app" ;;
  esac'
  # O marcador BAD-<requisito> reprova so aquele requisito.
  stub codesign 'last="${@: -1}"; case "$last" in *.dmg) t=dmg ;; *) t=app ;; esac
    case "$*" in *"-R=notarized"*) r=notarized ;; *HZF9JMC8YN*) r=team ;; *) exit 9 ;; esac
    if [ "$t" = app ]; then case "$*" in *notarized*|*"identifier \"com.carriez.rustdesk\""*) ;; *) exit 9 ;; esac; fi
    [ ! -e "$T_DIR/BAD-$t-$r" ]'
  stub launchctl 'j() { echo "$T_DIR/jobs/${1//\//_}"; }
    case "$1" in
      print) [ -e "$(j "$2")" ] || exit 113; echo "	state = $(cat "$(j "$2")")"; echo "	pid = 77"
        [ -e "$T_DIR/sem-props" ] || echo "	properties = $(cat "$(j "$2").ka" 2>/dev/null)runatload" ;;
      enable) rm -f "$(j "$2").off" ;;
      kickstart) echo running > "$(j "$2")" ;;
      bootout) rm -f "$(j "$2")" ;;
      bootstrap) l="$(basename "$3" .plist)"; [ -f "$3" ] && [ ! -e "$(j "$2/$l").off" ] || exit 5
        [ ! -e "$(j "$2/$l")" ] || exit 37
        [ ! -e "$T_DIR/quebra-$l" ] || grep -q velho "$SRD_ROOT/Applications/RustDesk.app/Contents/MacOS/RustDesk" || exit 5
        echo running > "$(j "$2/$l")"; rm -f "$(j "$2/$l").ka"
        [ "$(plutil -extract KeepAlive raw -o - "$3" 2>/dev/null)" != true ] || echo "keepalive | " > "$(j "$2/$l").ka"
        case "$l" in *_service) d=service s=ipc_service ;; *) d="${2#gui/}" s=ipc ;; esac
        [ ! -e "$T_DIR/sem-socket-$l" ] || exit 0
        mkdir -p "$SRD_ROOT/tmp/RustDesk-$d"; cd "$SRD_ROOT/tmp/RustDesk-$d"
        perl -MIO::Socket::UNIX -e "IO::Socket::UNIX->new(Local => shift, Listen => 1) or die" "$s" ;;
    esac'
}
job() { cat "$T_DIR/jobs/${1//\//_}" 2>/dev/null || echo ausente; }
D=system/com.carriez.RustDesk_service; A="gui/$UID_C/com.carriez.RustDesk_server"
APPD() { echo "$SRD_ROOT/Applications/RustDesk.app"; }
ver() { plutil -extract CFBundleShortVersionString raw -o - "$(APPD)/Contents/Info.plist"; }
# rc <comando>: como o step do setup-macos.sh, fora de if e ||, onde o bash desligaria o set -e.
rc() { local r; set +e; ( set -e; "$@" ) >/dev/null 2>&1; r=$?; set -e; echo "$r"; }
# old_install: RustDesk 1.4.0 com servico no ar, posto por outra pessoa.
old_install() {
  mk_app "$(APPD)" 1.4.0; echo velho > "$(APPD)/Contents/MacOS/RustDesk"
  plutil -create xml1 "$SRD_ROOT/Library/LaunchDaemons/com.carriez.RustDesk_service.plist"
  plutil -create xml1 "$SRD_ROOT/Library/LaunchAgents/com.carriez.RustDesk_server.plist"
  plutil -insert velho -bool YES "$SRD_ROOT/Library/LaunchAgents/com.carriez.RustDesk_server.plist"
  echo running > "$T_DIR/jobs/${D//\//_}"; echo running > "$T_DIR/jobs/${A//\//_}"
}
session() { stub pmset 'echo "   pid 77(RustDesk): [0x1] 00:01:00 PreventUserIdleSystemSleep named: x"'; }
limpo() { eq '' "$(cd "$SRD_ROOT" && ls -d tmp/.setup-rustdesk.* Applications/*.new.* Applications/*.old.* 2>/dev/null || true)" '(sobra)'; }
velho_intacto() {
  eq 1.4.0 "$(ver)"; eq running "$(job $D)"; eq running "$(job "$A")"
  eq true "$(plutil -extract velho raw -o - "$SRD_ROOT/Library/LaunchAgents/com.carriez.RustDesk_server.plist")"
  eq '' "$(cat "$SRD_ROOT/Library/Application Support/setup-rustdesk/state.conf" 2>/dev/null || true)"; limpo
}
inst() { /bin/bash "$H" install "$T_DIR/pub.dmg" "$SHA" 1.5.5 "$UID_C"; }

t_novo() {
  world; load; touch "$T_DIR/jobs/${D//\//_}.off"   # 'Parar servico' antigo deixa desabilitado
  do_install
  eq 1.5.5 "$(ver)"; eq running "$(job $D)"; eq running "$(job "$A")"; limpo
  eq 0 "$(state_get app_preexisted)"
  called 'service --write-plists'; eq 1 "$(grep -c '^service ' "$CALLS")"
  called 'chown -R root:wheel'; called 'chown root:wheel'
  called '--proto =https'; called 'releases/download/1.5.5/rustdesk-1.5.5-x86_64.dmg'
  # Dono certo antes de o root executar qualquer coisa do bundle.
  [ "$(grep -n 'chown -R root:wheel' "$CALLS" | head -1 | cut -d: -f1)" -lt "$(grep -n '^service ' "$CALLS" | cut -d: -f1)" ]
  rd_keepalive; eq 'keepalive | ' "$(cat "$T_DIR/jobs/${A//\//_}.ka")"
  : > "$CALLS"; has 'Nada a fazer' "$(do_install)"; not_called curl; not_called sudo
}
# original: plist da sessao como o RustDesk o grava, e o job carregado com ele.
original() { plutil -replace KeepAlive -json '{"SuccessfulExit":false}' "$AGENT_PLIST"; rm -f "$T_DIR/jobs/${A//\//_}.ka"; }
t_religa_sempre() {
  world; load; do_install; original; SRD_WARN=0; verify_install > "$T_DIR/o"; eq 1 "$SRD_WARN"; has 'nao o religa' "$(cat "$T_DIR/o")"
  # Com sessao aberta corrige so o arquivo; a rodada seguinte recarrega o job.
  : > "$CALLS"; session; has 'com sessao aberta' "$(do_install)"; rd_keepalive; not_called 'launchctl bootout'; not_called curl
  SRD_WARN=0; verify_install >/dev/null; eq 1 "$SRD_WARN" '(job antigo)'
  stub pmset ':'; do_install >/dev/null; called "launchctl bootout $A"; rd_healthy "$UID_C"
  : > "$CALLS"; has 'Nada a fazer' "$(do_install)"; not_called sudo
  # Sem a informacao do launchctl nao afirma nada nem recarrega a toa.
  touch "$T_DIR/sem-props"; SRD_WARN=0; SRD_UNKNOWN=0; verify_install >/dev/null; eq '0 2' "$SRD_WARN $SRD_UNKNOWN"; rd_healthy "$UID_C"
}
t_arm() {
  world; load; stub sysctl 'echo 1'; export FAKE_ARCH=arm64; do_install
  called 'rustdesk-1.5.5-aarch64.dmg'; eq 1.5.5 "$(ver)"
}
t_dry() {
  world; load; old_install; SRD_DRY_RUN=1; local o; o="$(do_install)"
  has 'https://github.com/rustdesk/rustdesk/releases/download/1.5.5/rustdesk-1.5.5-x86_64.dmg' "$o"; has "$SHA" "$o"
  not_called curl; not_called sudo; velho_intacto
}
t_hash_download() {
  world; load; echo adulterado >> "$T_DIR/pub.dmg"
  eq 1 "$(rc do_install)"; not_called sudo; [ ! -e "$(APPD)" ]
}
t_hash_root() { world; old_install; SHA=0000; eq 1 "$(rc inst)"; not_called 'hdiutil attach'; not_called 'launchctl bootout'; velho_intacto; }
t_assinaturas() {
  local b; world; old_install
  for b in dmg-team dmg-notarized app-team app-notarized; do
    touch "$T_DIR/BAD-$b"; eq 1 "$(rc inst)" "($b)"; rm "$T_DIR/BAD-$b"; not_called 'launchctl bootout'; velho_intacto
  done
}
t_versao_arch() {
  world; old_install
  export FAKE_ARCH=arm64; eq 1 "$(rc inst)" '(arch)'; unset FAKE_ARCH
  plutil -replace CFBundleShortVersionString -string 1.5.4 "$T_DIR/dmg-app/Contents/Info.plist"
  eq 1 "$(rc inst)" '(versao)'; not_called 'launchctl bootout'; velho_intacto
}
t_atualiza() {
  world; load; old_install; mkdir -p "$SRD_ROOT/tmp/RustDesk-service"; do_install
  eq 1.5.5 "$(ver)"; eq 1 "$(state_get app_preexisted)"; eq running "$(job $D)"; eq running "$(job "$A")"; limpo
  eq Contents "$(ls "$(APPD)")"
}
t_rollback() {
  local q; world; old_install
  for q in quebra-com.carriez.RustDesk_service quebra-com.carriez.RustDesk_server plists-falham; do
    : > "$CALLS"; touch "$T_DIR/$q"; eq 1 "$(rc inst)" "($q)"; rm "$T_DIR/$q"
    called 'launchctl bootout'; velho_intacto
  done
}
t_rollback_sinal() {
  # Um segundo Ctrl-C no meio da volta nao pode deixar o Mac sem RustDesk.
  world; old_install; touch "$T_DIR/quebra-com.carriez.RustDesk_service"
  stub mv 'case "$1" in *.old.*) kill -TERM $PPID ;; esac; /bin/mv "$@"'
  eq 1 "$(rc inst)"; called "mv $(APPD).old."; velho_intacto
}
t_plist_alterado() {
  world; load; do_install; plutil -insert estranho -bool YES "$DAEMON_PLIST"; echo waiting > "$T_DIR/jobs/${A//\//_}"
  : > "$CALLS"; do_install; called "launchctl bootout $D"; not_called curl; rd_healthy "$UID_C"
  hasnt estranho "$(cat "$DAEMON_PLIST")"
}
t_rollback_novo() {
  world; touch "$T_DIR/sem-socket-com.carriez.RustDesk_server"
  eq 1 "$(rc inst)"; [ ! -e "$(APPD)" ]; eq ausente "$(job $D)"; eq ausente "$(job "$A")"
  eq "" "$(find "$SRD_ROOT/Library" -name "*.plist")"; limpo
}
t_encerra_janela() {
  world; old_install; exec 3>&1; /bin/sleep 60 >/dev/null 2>&1 3>&- & local p=$!
  stub ps "! kill -0 $p 2>/dev/null || printf ' $UID_C $p %s\\n' '$(APPD)/Contents/MacOS/RustDesk'"
  inst >/dev/null; eq 1 "$(rc kill -0 "$p")" "(janela viva)"; eq 1.5.5 "$(ver)"
}
t_sessao() {
  world; load; old_install; session
  eq 1 "$(rc do_install)"; not_called curl; eq 1 "$(rc inst)"; not_called 'launchctl bootout'; velho_intacto
}
t_repara() {
  # App certo com servico removido pela UI: religa sem baixar, mesmo com sessao.
  world; load; mk_app "$(APPD)" 1.5.5; chmod -R g+w "$(APPD)"; session
  touch "$T_DIR/jobs/${D//\//_}.off"
  mkdir -p "$USER_PREFS"; printf "[options]\nstop-service = 'Y'\n" > "$USER_PREFS/RustDesk2.toml"
  has 'rode --configure' "$(do_install)"
  not_called curl; not_called 'launchctl bootout'; rd_healthy "$UID_C"; eq 1 "$(state_get app_preexisted)"
  # Agente que saiu com codigo 0 fica carregado e parado.
  echo waiting > "$T_DIR/jobs/${A//\//_}"; do_install; eq running "$(job "$A")"
}
t_app_alheio() {
  world; load; mk_app "$(APPD)" 1.5.5
  plutil -replace CFBundleIdentifier -string com.exemplo.outro "$(APPD)/Contents/Info.plist"
  eq 1 "$(rc do_install)"; eq 1 "$(rc inst)"; not_called curl; [ -d "$(APPD)" ]
}
t_macos27() {
  world; stub sw_vers 'echo 27.0'
  stub diskutil 'case "$1" in image) cp -R "$T_DIR/dmg-app" "$6/RustDesk.app" ;; eject) rm -rf "$3/RustDesk.app" ;; esac'
  inst; eq 1.5.5 "$(ver)"; not_called hdiutil; called 'diskutil eject force'
}

t_verify_vazio() {
  load; stub fdesetup 'exit 1'; stub profiles 'exit 1'
  verify_install; eq 1 "$SRD_FAIL"; eq 0 "$SRD_PASS"; eq 1 "$SRD_UNKNOWN"; not_called sudo
}
t_verify_ok() {
  world; load; do_install; svc_real; : > "$CALLS"; stub profiles 'echo "MDM enrollment: Yes (User Approved)"'
  verify_install > "$T_DIR/o"; eq 0 "$SRD_FAIL"; eq 0 "$SRD_WARN"; eq 7 "$SRD_PASS"; eq 1 "$SRD_UNKNOWN"
  has MDM "$(cat "$T_DIR/o")"; not_called sudo; eq '' "$(grep '^service ' "$CALLS" || true)"; not_called 'launchctl boot'
}
# O link do stub no lugar do binario seria, com razao, reprovado.
svc_real() { rm "$APP_SERVICE_BIN"; touch "$APP_SERVICE_BIN"; }
# reprova <texto>: a verificacao da exatamente uma falha, com esse texto.
reprova() { SRD_FAIL=0; verify_install > "$T_DIR/o"; eq 1 "$SRD_FAIL" "$(cat "$T_DIR/o")"; has "$1" "$(grep FALHA "$T_DIR/o")"; }
t_verify_ruim() {
  world; load; do_install
  svc_real; chmod o+w "$APP_SERVICE_BIN"; reprova 'app alteravel'; chmod o-w "$APP_SERVICE_BIN"
  mv "$APP" "$T_DIR/real"; ln -s "$T_DIR/real" "$APP"; reprova "app alteravel"; rm "$APP"; mv "$T_DIR/real" "$APP"
  chmod g+w "$DAEMON_PLIST"; reprova 'plists do servico alteraveis'; chmod g-w "$DAEMON_PLIST"
  touch "$T_DIR/BAD-app-team"; reprova 'assinatura invalida'; rm "$T_DIR/BAD-app-team"
  touch "$T_DIR/BAD-app-notarized"; SRD_WARN=0; verify_install >/dev/null; eq 1 "$SRD_WARN"; rm "$T_DIR/BAD-app-notarized"
  echo waiting > "$T_DIR/jobs/${A//\//_}"; reprova 'da sessao parado'; echo running > "$T_DIR/jobs/${A//\//_}"
  rm "$T_DIR/jobs/${D//\//_}"; reprova 'sistema parado'; echo running > "$T_DIR/jobs/${D//\//_}"
  plutil -replace CFBundleShortVersionString -string 1.4.0 "$APP/Contents/Info.plist"; reprova 'versao 1.4.0'
  plutil -replace CFBundleShortVersionString -string 1.5.5 "$APP/Contents/Info.plist"
  rm "$AGENT_PLIST"; reprova 'Parar servico'
  stub fdesetup 'echo "FileVault is On."'; SRD_WARN=0; verify_install > "$T_DIR/o"; eq 1 "$SRD_WARN"; has 'FileVault ligado' "$(cat "$T_DIR/o")"
}
t_verify_dono() { world; load; do_install; rm "$T_DIR/bin/find"; hash -r; SRD_FAIL=0; verify_install >/dev/null; eq 2 "$SRD_FAIL"; }

prefs() {
  mkdir -p "$USER_PREFS" "$HOME/Library/Logs/RustDesk" "$ROOT_PREFS" "$ROOT_HOME/Library/Logs/RustDesk"
  touch "$USER_PREFS/RustDesk.toml" "$ROOT_PREFS/RustDesk.toml" "$SRD_ROOT/var/log/rustdesk_service.out"
}
t_undo() {
  world; load; do_install; prefs; undo 0
  [ ! -e "$APP" ]; [ ! -e "$DAEMON_PLIST" ]; [ ! -e "$AGENT_PLIST" ]; [ ! -e "$SUPPORT_DIR" ]
  [ ! -e "$SRD_ROOT/tmp/RustDesk-service" ]; [ ! -e "$SRD_ROOT/tmp/RustDesk-$UID_C" ]
  eq ausente "$(job $D)"; eq ausente "$(job "$A")"; [ -e "$USER_PREFS/RustDesk.toml" ]; [ -e "$ROOT_PREFS/RustDesk.toml" ]
}
t_undo_alheio() {
  world; load; old_install; do_install; undo 0 > "$T_DIR/o"; has 'nao instalou' "$(cat "$T_DIR/o")"
  eq 1.5.5 "$(ver)"; eq running "$(job $D)"; [ -e "$DAEMON_PLIST" ]; [ ! -e "$SUPPORT_DIR" ]
  eq false "$(plutil -extract KeepAlive.SuccessfulExit raw -o - "$AGENT_PLIST")"; eq running "$(job "$A")"
  prefs; eq 1 "$(rc undo 1)"; [ -e "$USER_PREFS/RustDesk.toml" ]
}
t_undo_parado() {
  # 'Parar servico' apagou os plists: desfazer nao pode recria-los.
  world; load; old_install; do_install; rm "$DAEMON_PLIST" "$AGENT_PLIST"; undo 0
  [ ! -e "$AGENT_PLIST" ]; [ ! -e "$DAEMON_PLIST" ]; [ ! -e "$SUPPORT_DIR" ]
}
t_undo_nada() { load; undo 0; not_called sudo; }
t_undo_sessao() { world; load; do_install; session; eq 1 "$(rc undo 0)"; [ -e "$APP" ]; eq running "$(job $D)"; }
t_undo_dry() { world; load; do_install; prefs; : > "$CALLS"; SRD_DRY_RUN=1; undo 1 </dev/null; not_called sudo; [ -e "$APP" ]; [ -e "$USER_PREFS/RustDesk.toml" ]; }
t_purge_sem_tty() {
  world; load; do_install; prefs; eq 1 "$(rc undo 1 </dev/null)"; has "rode num terminal" "$( (undo 1) 2>&1 </dev/null || true)"
  [ -e "$APP" ]; [ -e "$USER_PREFS/RustDesk.toml" ]
}
# responde <texto>: roda o purge num terminal de verdade e digita a resposta.
responde() {
  printf '. "%s"; . "%s"; undo_check 1; undo_install 1\n' "$T_REPO/scripts/macos/lib/common.sh" "$T_REPO/scripts/macos/lib/install.sh" > "$T_DIR/p.sh"
  expect -c "set timeout 60; spawn -noecho /bin/bash -e $T_DIR/p.sh; expect confirmar; send \"$1\r\"; expect eof; exit [lindex [wait] 3]"
}
t_purge() {
  world; load; do_install; prefs
  eq 1 "$(rc responde sim)"; [ -e "$APP" ]; [ -e "$USER_PREFS/RustDesk.toml" ]
  responde APAGAR
  [ ! -e "$APP" ]; [ ! -e "$USER_PREFS" ]; [ ! -e "$ROOT_PREFS" ]; [ ! -e "$HOME/Library/Logs/RustDesk" ]
  [ ! -e "$ROOT_HOME/Library/Logs/RustDesk" ]; [ ! -e "$SRD_ROOT/var/log/rustdesk_service.out" ]
}

# Em paralelo: em fila, sao centenas de processos curtos e quase um minuto.
OUT="$T_DIR/out"; mkdir "$OUT"; N=100
par() { N=$((N + 1)); it "$@" > "$OUT/$N" & }
par 'instala do zero, registra o estado e na segunda vez nao faz nada' t_novo
par 'religar sempre: acusa, corrige e respeita sessao aberta' t_religa_sempre
par 'Apple Silicon baixa o aarch64' t_arm
par 'simulacao mostra URL e nao baixa nem altera' t_dry
par 'hash errado no download para antes do sudo' t_hash_download
par 'hash e conferido de novo na copia do root' t_hash_root
par 'assinatura ou notarizacao ruim para antes de tocar no servico' t_assinaturas
par 'versao ou arquitetura errada para antes de tocar no servico' t_versao_arch
par 'troca versao antiga e lembra que ela ja existia' t_atualiza
par 'falha na troca devolve app, plists e servico antigos' t_rollback
par 'sinal durante a volta nao a interrompe' t_rollback_sinal
par 'correcao troca plist alterado' t_plist_alterado
par 'falha na primeira instalacao nao deixa nada' t_rollback_novo
par 'encerra a janela aberta antes da troca' t_encerra_janela
par 'sessao remota aberta impede a troca' t_sessao
par 'versao certa: religa servico e dono sem baixar' t_repara
par 'nao toca em app de outro' t_app_alheio
par 'macOS 27 monta com diskutil' t_macos27
par 'verificacao sem nada instalado' t_verify_vazio
par 'verificacao de instalacao boa' t_verify_ok
par 'verificacao acusa cada defeito' t_verify_ruim
par 'verificacao acusa dono que nao e root' t_verify_dono
par 'desfazer remove o que instalou e preserva os dados' t_undo
par 'desfazer nao remove RustDesk que ja existia' t_undo_alheio
par 'desfazer nao recria servico que o dono parou' t_undo_parado
par 'desfazer sem nada nao pede sudo' t_undo_nada
par 'desfazer recusa com sessao aberta' t_undo_sessao
par 'desfazer em simulacao nao altera' t_undo_dry
par 'purge sem terminal e recusado' t_purge_sem_tty
par 'purge so com APAGAR digitado' t_purge
wait
cat "$OUT"/*
T_PASS="$(cat "$OUT"/* | grep -c '^  \[PASS\]')"; T_FAIL=$((N - 100 - T_PASS))
finish

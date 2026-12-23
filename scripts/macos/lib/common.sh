# shellcheck shell=bash
# Funcoes comuns do setup de macOS. Carregado por setup-macos.sh (usuario) e por
# root-helper.sh (root). Bash 3.2, sem dependencias fora do sistema.

# SRD_ROOT so existe nos testes: vira prefixo de todo caminho de sistema e
# mantem o PATH do teste, onde os comandos perigosos sao falsos. Como root ele e
# recusado: um processo do usuario nao pode redirecionar um passo privilegiado.
SRD_ROOT="${SRD_ROOT:-}"
if [ -n "$SRD_ROOT" ]; then
  if [ "$(/usr/bin/id -u)" = 0 ]; then
    echo 'SRD_ROOT e so para testes e nao vale como root' >&2; exit 2
  fi
else
  # O sudo do macOS preserva o PATH de quem chama. Fixar aqui impede que um
  # 'codesign' ou 'pmset' plantado em ~/bin rode no lugar do verdadeiro.
  # Por isso todo comando e chamado pelo nome, nunca por caminho absoluto: e o
  # que deixa os testes troca-los.
  PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/libexec:/usr/libexec/ApplicationFirewall
fi
export PATH

SRD_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SRD_MAC="$SRD_REPO/scripts/macos"
SRD_CONF="$SRD_REPO/config/macos"
if [ -n "$SRD_ROOT" ]; then SRD_CONF="${SRD_CONF_DIR:-$SRD_CONF}"; fi
SRD_DRY_RUN="${SRD_DRY_RUN:-0}"

APP="$SRD_ROOT/Applications/RustDesk.app"
APP_BIN="$APP/Contents/MacOS/RustDesk"
APP_SERVICE_BIN="$APP/Contents/MacOS/service"
DAEMON_LABEL='com.carriez.RustDesk_service'
AGENT_LABEL='com.carriez.RustDesk_server'
DAEMON_PLIST="$SRD_ROOT/Library/LaunchDaemons/$DAEMON_LABEL.plist"
AGENT_PLIST="$SRD_ROOT/Library/LaunchAgents/$AGENT_LABEL.plist"
ROOT_HOME="$SRD_ROOT/var/root"
PREFS_REL='Library/Preferences/com.carriez.RustDesk'
USER_PREFS="$HOME/$PREFS_REL"
ROOT_PREFS="$ROOT_HOME/$PREFS_REL"
# Pasta do proprio projeto: scripts que rodam como root e o estado para desfazer.
SUPPORT_DIR="$SRD_ROOT/Library/Application Support/setup-rustdesk"
STATE_FILE="$SUPPORT_DIR/state.conf"

# --- saida -------------------------------------------------------------
SRD_PASS=0; SRD_FAIL=0; SRD_WARN=0; SRD_UNKNOWN=0
log()     { printf '  %s\n' "$*"; }
title()   { printf '\n=== %s ===\n' "$*"; }
die()     { printf '  [ERRO] %s\n' "$*" >&2; exit 1; }
pass()    { SRD_PASS=$((SRD_PASS + 1));       printf '  [PASS]  %s\n' "$*"; }
fail()    { SRD_FAIL=$((SRD_FAIL + 1));       printf '  [FALHA] %s\n' "$*"; }
warn()    { SRD_WARN=$((SRD_WARN + 1));       printf '  [AVISO] %s\n' "$*"; }
# Nem aprovado nem reprovado: exige sudo ou uma pessoa. Nunca vira PASS.
unknown() { SRD_UNKNOWN=$((SRD_UNKNOWN + 1)); printf '  [NAO VERIFICAVEL] %s\n' "$*"; }

# --- execucao ----------------------------------------------------------
dry() { [ "$SRD_DRY_RUN" = 1 ]; }

# run <comando...>: alteracao como usuario. Em simulacao so imprime.
run() {
  if dry; then printf '  [SIMULACAO] %s\n' "$*"; return 0; fi
  "$@"
}

# root_step <passo> [args...]: unica porta para root. Os passos sao as funcoes
# root_* carregadas por root-helper.sh. Em simulacao nem chama o sudo.
# NUNCA passe segredo em args: use a entrada padrao, que o sudo repassa.
root_step() {
  if dry; then printf '  [SIMULACAO] sudo: %s\n' "$*"; return 0; fi
  sudo /bin/bash "$SRD_MAC/root-helper.sh" "$@"
}

# --- maquina -----------------------------------------------------------
# Nome da arquitetura como o RustDesk publica: x86_64 ou aarch64. Sob Rosetta o
# uname mente; o sysctl diz a verdade.
mac_arch() {
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then echo aarch64; return; fi
  case "$(uname -m)" in
    arm64) echo aarch64 ;;
    x86_64) echo x86_64 ;;
    *) die "arquitetura nao suportada: $(uname -m)" ;;
  esac
}
has_battery() { pmset -g batt 2>/dev/null | grep 'InternalBattery' >/dev/null; }

# Usuario dono do console; vazio na tela de login (dono root).
console_uid() {
  local u; u="$(stat -f %u "$SRD_ROOT/dev/console" 2>/dev/null)" || return 0
  [ "$u" = 0 ] || printf '%s\n' "$u"
}

# --- arquivos chave=valor (config/macos/*.conf) -------------------------
# conf_file <nome>: <nome>-custom.conf, se existir, substitui <nome>.conf inteiro.
conf_file() {
  if [ -f "$SRD_CONF/$1-custom.conf" ]; then echo "$SRD_CONF/$1-custom.conf"
  else echo "$SRD_CONF/$1.conf"; fi
}
# conf_pairs <arquivo>: 'chave=valor' por linha, sem comentario nem linha vazia.
# So '#' no inicio da linha e comentario: '#' dentro do valor e valor.
conf_pairs() {
  [ -f "$1" ] || die "arquivo de configuracao nao encontrado: $1"
  awk '/^[ \t]*(#|$)/ {next}
       { i = index($0, "="); if (!i) { print "linha invalida em " FILENAME ":" FNR > "/dev/stderr"; exit 1 }
         k = substr($0, 1, i-1); v = substr($0, i+1)
         gsub(/^[ \t]+|[ \t]+$/, "", k); gsub(/^[ \t]+|[ \t\r]+$/, "", v); print k "=" v }' "$1"
}
# conf_get <arquivo> <chave>: rc 1 se a chave nao existe.
conf_get() {
  conf_pairs "$1" | awk -v k="$2" 'index($0, k "=") == 1 { print substr($0, length(k)+2); f=1; exit } END { exit !f }'
}

# --- .toml do RustDesk --------------------------------------------------
# Le e grava so 'chave = valor' de uma secao; '' e o topo do arquivo. Basta para
# o que o RustDesk grava (serde/toml, uma chave por linha).
#
# scan() acompanha lista e texto de varias linhas (peers/ tem os dois): dentro
# deles uma linha com '[' nao e secao, e nada pode ser inserido no meio.
SRD_TOML_AWK='
  function scan(t,  c) {
    if (ml != "") { if (index(t, ml)) ml = ""; return }
    c = t; if (gsub(/\047\047\047/, "", c) % 2) { ml = "\047\047\047"; return }
    c = t; if (gsub(/"""/, "", c) % 2) { ml = "\"\"\""; return }
    gsub(/"([^"\\]|\\.)*"|\047[^\047]*\047/, "", t); sub(/#.*/, "", t)
    c = gsub(/\[/, "", t); depth += c - gsub(/\]/, "", t)
  }
  function inside() { return ml != "" || depth > 0 }
  function section(t) { sub(/^[ \t]*\[/, "", t); sub(/\][ \t\r]*(#.*)?$/, "", t); return t }
'
#
# toml_get <arquivo> <secao> <chave>: valor sem aspas; rc 1 se nao existe.
toml_get() {
  [ -f "$1" ] || return 1
  SRD_S="$2" SRD_K="$3" awk "$SRD_TOML_AWK"'
    BEGIN { s = ENVIRON["SRD_S"]; k = ENVIRON["SRD_K"]; cur = "" }
    inside() { scan($0); next }
    /^[ \t]*\[/ { cur = section($0); next }
    { scan($0) }
    cur == s { i = index($0, "="); if (!i) next
      n = substr($0, 1, i-1); gsub(/[ \t"\047]/, "", n)
      if (n == k) { v = substr($0, i+1); gsub(/^[ \t]+|[ \t\r]+$/, "", v)
        if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v)-2)
        print v; f = 1; exit } }
    END { exit !f }' "$1"
}
# toml_set <arquivo> <secao> <chave> <literal TOML>: preserva o resto, grava por
# rename no mesmo diretorio, modo 0600 e o dono de quem chama.
toml_set() {
  local f="$1" tmp
  mkdir -p "$(dirname "$f")" || return 1
  [ ! -L "$f" ] || { echo "recusado: $(basename "$f") e um link simbolico" >&2; return 1; }
  tmp="$(mktemp "$(dirname "$f")/.srd.XXXXXX")" || return 1
  { [ ! -f "$f" ] || cat "$f"; } | SRD_S="$2" SRD_K="$3" SRD_V="$4" awk "$SRD_TOML_AWK"'
    function put() { print k " = " v; done = 1 }
    BEGIN { s = ENVIRON["SRD_S"]; k = ENVIRON["SRD_K"]; v = ENVIRON["SRD_V"]; cur = "" }
    { sub(/\r$/, "") }
    # skip: resto de um valor de varias linhas que acabou de ser trocado.
    inside() { scan($0); if (!skip) print; next }
    { skip = 0 }
    /^[ \t]*\[/ { if (cur == s && !done) put(); cur = section($0); print; next }
    { scan($0) }
    cur == s { i = index($0, "="); n = i ? substr($0, 1, i-1) : ""; gsub(/[ \t"\047]/, "", n)
      if (i && n == k) { if (!done) put(); skip = 1; next }
      # A chave nova entra antes da linha em branco que separa a proxima secao.
      if ($0 ~ /^[ \t]*$/ && !done) put() }
    { print }
    END { if (!done) { if (cur != s) print (NR ? "\n" : "") "[" s "]"; put() } }' > "$tmp" \
    && chmod 600 "$tmp" && mv -f "$tmp" "$f" && return 0
  rm -f "$tmp"; return 1
}
# toml_str <texto>: literal TOML entre aspas simples; recusa o que exigiria escape.
toml_str() {
  case "$1" in *"'"*|*[[:cntrl:]]*) echo 'valor com aspa simples ou caractere de controle nao e suportado' >&2; return 1 ;; esac
  printf "'%s'" "$1"
}

# --- estado para desfazer ------------------------------------------------
# state_get e de qualquer um; state_set e state_del so em passo de root.
state_get() { [ -f "$STATE_FILE" ] && conf_get "$STATE_FILE" "$1"; }
state_del() {
  [ -f "$STATE_FILE" ] || return 0
  awk -v k="$1" 'index($0, k "=") != 1' "$STATE_FILE" > "$STATE_FILE.new" && mv -f "$STATE_FILE.new" "$STATE_FILE"
}
state_set() {
  mkdir -p "$SUPPORT_DIR" && chmod 755 "$SUPPORT_DIR" && state_del "$1" && printf '%s=%s\n' "$1" "$2" >> "$STATE_FILE"
}

# --- RustDesk -----------------------------------------------------------
app_version() { plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist" 2>/dev/null; }
# Aqui e nos outros modulos, sem 'comando | grep -q': o grep -q sai antes do fim,
# o comando morre de SIGPIPE e o pipefail transforma um achado em 'nao achou'.
# job_running <dominio/label>: launchctl print funciona sem root, inclusive em system/.
job_running() { launchctl print "$1" 2>/dev/null | grep -E '^[[:space:]]*state = running[[:space:]]*$' >/dev/null; }
# job_serving <dominio/label> <socket>: rodando E com o socket aberto pelo proprio
# processo. O arquivo sozinho nao prova nada: ele fica quando o servidor morre, e
# a janela do RustDesk pode estar atendendo no lugar dele.
job_serving() {
  local pid
  job_running "$1" || return 1
  pid="$(launchctl print "$1" 2>/dev/null | awk '$1 == "pid" && $2 == "=" && !f { print $3; f = 1 }')"
  [ -n "$pid" ] || return 1
  { lsof -nP -a -p "$pid" -U 2>/dev/null || true; } | awk -v s="$2" '$NF == s { f = 1 } END { exit !f }'
}
# Sessao remota aberta: o RustDesk segura esta assertion enquanto ha conexao
# autenticada, de qualquer tipo (src/server/connection.rs, start_wakelock_thread).
session_active() {
  pmset -g assertions 2>/dev/null |
    grep -E '^[[:space:]]*pid [0-9]+\(RustDesk\):.* PreventUserIdleSystemSleep ' >/dev/null
}

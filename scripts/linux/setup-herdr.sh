#!/usr/bin/env bash
# Instala o Herdr no Linux e poe o servidor para subir no login, via systemd
# user unit - o equivalente da tarefa agendada 'HerdrServer' no Windows.
#
# Nao exige root: o Herdr instala em ~/.local/bin e a unit e do usuario.
# A unica parte que precisa de root e o 'loginctl enable-linger', explicado no
# fim e deixado para voce - ele decide se o servidor sobrevive sem sessao.
#
# Uso:
#   ./setup-herdr.sh              instala o que faltar, configura e habilita
#   ./setup-herdr.sh --no-config  nao toca no config.toml
#   ./setup-herdr.sh --check      so relata o estado, nao altera nada; sai com 1
#                                 se faltar o binario, a unit ou o servidor

set -euo pipefail

UNIT_NAME="herdr-server.service"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_PATH="$UNIT_DIR/$UNIT_NAME"
HERDR_CFG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/herdr"
HERDR_CFG="$HERDR_CFG_DIR/config.toml"
# USER nao existe em conteiner, cron e parte da automacao
USUARIO="${USER:-$(id -un)}"

NO_CONFIG=0
CHECK_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --no-config) NO_CONFIG=1 ;;
    --check)     CHECK_ONLY=1 ;;
    *) echo "argumento desconhecido: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '  %s\n' "$*"; }

find_herdr() {
  command -v herdr 2>/dev/null && return 0
  [ -x "$HOME/.local/bin/herdr" ] && echo "$HOME/.local/bin/herdr" && return 0
  return 1
}

server_status() { "$HERDR_BIN" status server 2>&1 || true; }

server_running() {
  local saida
  saida="$(server_status)"
  grep -Eq '^[[:space:]]*status:[[:space:]]*running' <<<"$saida"
}

# --- estado atual ------------------------------------------------------
HERDR_BIN="$(find_herdr || true)"

if [ "$CHECK_ONLY" = "1" ]; then
  falta=0
  echo "=== estado do Herdr (Linux) ==="
  log "binario   : ${HERDR_BIN:-AUSENTE}"
  [ -n "$HERDR_BIN" ] && log "versao    : $("$HERDR_BIN" --version 2>&1)"
  log "config    : $([ -f "$HERDR_CFG" ] && echo "$HERDR_CFG" || echo AUSENTE)"
  log "unit      : $([ -f "$UNIT_PATH" ] && echo "$UNIT_PATH" || echo AUSENTE)"
  if [ -f "$UNIT_PATH" ]; then
    log "habilitada: $(systemctl --user is-enabled "$UNIT_NAME" 2>&1 || true)"
    log "ativa     : $(systemctl --user is-active "$UNIT_NAME" 2>&1 || true)"
  fi
  if [ -n "$HERDR_BIN" ]; then
    estado="$(server_status)"
    log "servidor  : ${estado%%$'\n'*}"
    server_running || falta=1
  else
    log "servidor  : n/a"
    falta=1
  fi
  [ -f "$UNIT_PATH" ] || falta=1
  log "linger    : $(loginctl show-user "$USUARIO" --property=Linger 2>/dev/null || echo 'n/a')"
  exit "$falta"
fi

# --- 1) instalar -------------------------------------------------------
if [ -n "$HERDR_BIN" ]; then
  log "Herdr ja instalado: $HERDR_BIN ($("$HERDR_BIN" --version 2>&1))"
else
  log "instalando o Herdr pelo instalador oficial (herdr.dev/install.sh)..."
  # Baixa para arquivo antes de executar, em vez de 'curl | sh': o que rodou
  # fica auditavel e o sha256 e registrado. Mesmo criterio do lado Windows.
  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' EXIT
  curl -fsSL https://herdr.dev/install.sh -o "$tmp"
  log "sha256: $(sha256sum "$tmp" | cut -d' ' -f1)"
  grep -qi herdr "$tmp" || { echo "conteudo baixado nao parece o instalador do Herdr" >&2; exit 1; }
  sh "$tmp"
  HERDR_BIN="$(find_herdr || true)"
  [ -n "$HERDR_BIN" ] || { echo "instalador terminou mas o herdr nao foi encontrado" >&2; exit 1; }
  log "instalado: $HERDR_BIN"
fi

# --- 2) config ---------------------------------------------------------
# Nao sobrescreve um config existente: mexer no arquivo de quem ja usa o Herdr
# nao e trabalho de um script de setup inicial.
if [ "$NO_CONFIG" = "0" ]; then
  mkdir -p "$HERDR_CFG_DIR"
  if [ -f "$HERDR_CFG" ]; then
    log "config.toml ja existe - preservado (veja docs/linux.md para as opcoes recomendadas)"
  else
    cat > "$HERDR_CFG" <<'TOML'
# Gerado por setup-rustdesk (scripts/linux/setup-herdr.sh).
# Mesmas opcoes do config/herdr.psd1 do lado Windows - o porque de cada uma
# esta no README, secao "O terminal dentro da sessao (Herdr)".
[ui]
hide_tab_bar_when_single_tab = true
pane_gaps = false
sidebar_collapsed_mode = "hidden"
show_agent_labels_on_pane_borders = true
mobile_width_threshold = 90
redraw_on_focus_gained = true
mouse_capture = true
mouse_scroll_lines = 5

[ui.toast]
delivery = "herdr"

[session]
resume_agents_on_restore = true

[experimental]
pane_history = true

[advanced]
scrollback_limit_bytes = 10485760
TOML
    log "config.toml criado: $HERDR_CFG"
  fi
fi

# --- 3) autostart via systemd user unit --------------------------------
# show-environment fala com o gerenciador do usuario. '--version' nao serve: so
# imprime a versao, e passava em WSL e conteiner sem systemd ativo.
rc=0
if ! systemctl --user show-environment >/dev/null 2>&1; then
  log "AVISO: systemd --user indisponivel. Sem autostart; suba com 'herdr server &'."
else
  mkdir -p "$UNIT_DIR"
  unit="$(cat <<UNIT
[Unit]
Description=Herdr headless server
After=default.target

[Service]
Type=simple
ExecStart=$HERDR_BIN server
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT
)"
  if [ -f "$UNIT_PATH" ] && [ "$(cat "$UNIT_PATH")" = "$unit" ]; then
    log "unit ja esta como deveria: $UNIT_PATH"
  else
    if [ -f "$UNIT_PATH" ]; then
      cp -p "$UNIT_PATH" "$UNIT_PATH.bak"
      log "unit existente era diferente - copia em $UNIT_PATH.bak"
    fi
    printf '%s\n' "$unit" > "$UNIT_PATH"
    log "unit gravada: $UNIT_PATH"
  fi
  systemctl --user daemon-reload

  # Um servidor aberto a mao ocupa o socket: o da unit sairia com erro e o
  # Restart=on-failure o tentaria de novo a cada 5 s, sem fim.
  fora_da_unit=0
  if ! systemctl --user is-active --quiet "$UNIT_NAME" && server_running; then
    fora_da_unit=1
    systemctl --user enable "$UNIT_NAME" || true
    log "AVISO: ja ha um servidor Herdr rodando fora da unit. Ela ficou habilitada, mas"
    log "       so assume no proximo login. O servidor atual nao foi tocado."
  else
    systemctl --user enable --now "$UNIT_NAME" || true   # o resultado e conferido abaixo
    sleep 3
  fi

  # confirmar em vez de afirmar
  en="$(systemctl --user is-enabled "$UNIT_NAME" 2>&1 || true)"
  ac="$(systemctl --user is-active  "$UNIT_NAME" 2>&1 || true)"
  log "unit: enabled=$en active=$ac"
  if [ "$en" != "enabled" ]; then
    echo "  FALHA: a unit nao ficou habilitada." >&2
    rc=1
  fi
  if [ "$fora_da_unit" = "0" ] && [ "$ac" != "active" ]; then
    echo "  FALHA: a unit nao ficou ativa. Veja: journalctl --user -u $UNIT_NAME" >&2
    rc=1
  fi
fi

# --- 4) verificar o servidor -------------------------------------------
sleep 1
estado="$(server_status)"
log "servidor: ${estado%%$'\n'*}"

# --- 5) o passo que exige root -----------------------------------------
linger="$(loginctl show-user "$USUARIO" --property=Linger 2>/dev/null | cut -d= -f2 || echo unknown)"
if [ "$linger" != "yes" ]; then
  echo ''
  echo '  FALTA UM PASSO (precisa de root):'
  echo "    sudo loginctl enable-linger $USUARIO"
  echo ''
  echo '  Sem linger, o systemd encerra os servicos do usuario quando a ultima'
  echo '  sessao dele fecha - e o servidor Herdr morre junto, levando o que'
  echo '  estava rodando. E o mesmo problema que no Windows aparece como'
  echo '  "No active console user logged on".'
fi
exit "$rc"

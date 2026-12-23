#!/bin/bash
. "$(dirname "$0")/lib.sh"
load() {
  stub ps "cat '$T_DIR/ps' 2>/dev/null || true"
  . "$T_REPO/scripts/macos/lib/common.sh"; . "$T_REPO/scripts/macos/lib/privacy.sh"
}
A=111222333 B=444555666
R=/Applications/RustDesk.app/Contents/MacOS/RustDesk
peers() {
  mkdir -p "$USER_PREFS/peers"
  printf 'password = [\n    1,\n    2,\n]\nprivacy_mode = false\n\n[options]\nzoom = "acao"\n\n[transfer]\nx = 1\n' > "$USER_PREFS/peers/$A.toml"
  printf 'view_only = false\n' > "$USER_PREFS/peers/$B.toml"
  chmod 644 "$USER_PREFS/peers/$A.toml"
}
t_liga() {
  load; peers; cp "$USER_PREFS/peers/$A.toml" "$T_DIR/a"; local out f; out="$(do_privacy 2>&1)"
  eq Y "$(toml_get "$USER_PREFS/RustDesk_default.toml" options privacy_mode)"
  for f in "$USER_PREFS/peers/$A.toml" "$USER_PREFS/peers/$B.toml"; do
    eq true "$(toml_get "$f" '' privacy_mode)"
    eq privacy_mode_impl_exclude_from_capture "$(toml_get "$f" options privacy-mode-impl-key)"
    eq 600 "$(stat -f %Lp "$f")"; eq 600 "$(stat -f %Lp "$f.bak")"
  done
  cmp "$T_DIR/a" "$USER_PREFS/peers/$A.toml.bak"
  eq acao "$(toml_get "$USER_PREFS/peers/$A.toml" options zoom)"; eq 1 "$(toml_get "$USER_PREFS/peers/$A.toml" transfer x)"
  has '2; ligado agora em 2' "$out"; hasnt $A "$out"; hasnt $B "$out"
}
t_mesma_chave_do_windows() { load; has "'$PRIVACY_IMPL'" "$(cat "$T_REPO/scripts/Enable-PrivacyMode.ps1")"; }
t_backup_unico() {
  load; peers; do_privacy; cp "$USER_PREFS/peers/$A.toml.bak" "$T_DIR/b"
  toml_set "$USER_PREFS/peers/$A.toml" '' privacy_mode false; do_privacy; cmp "$T_DIR/b" "$USER_PREFS/peers/$A.toml.bak"
}
t_idempotente() {
  load; peers; do_privacy; local i; i="$(stat -f %i "$USER_PREFS/peers/$A.toml")"
  has 'ligado agora em 0' "$(do_privacy)"; eq "$i" "$(stat -f %i "$USER_PREFS/peers/$A.toml")"
}
t_aberto() {
  load; peers; local args out
  for args in "$R" "$R --connect $A" "$R --terminal $A"; do
    printf '%s --server\n%s\n' "$R" "$args" > "$T_DIR/ps"
    out="$(do_privacy 2>&1)"; has 'esta aberto' "$out"; hasnt $A "$out"
    eq false "$(toml_get "$USER_PREFS/peers/$A.toml" '' privacy_mode)"; [ ! -e "$USER_PREFS/RustDesk_default.toml" ]
  done
}
t_so_servico() {
  load; peers; printf '%s --server\n%s --tray\n%s --cm\n' "$R" "$R" "$R" > "$T_DIR/ps"
  do_privacy; eq true "$(toml_get "$USER_PREFS/peers/$A.toml" '' privacy_mode)"
}
t_nunca_rodou() { load; do_privacy; eq Y "$(toml_get "$USER_PREFS/RustDesk_default.toml" options privacy_mode)"; }
t_dry() {
  load; peers; SRD_DRY_RUN=1; has 'ligar em 2 de 2' "$(do_privacy)"
  eq false "$(toml_get "$USER_PREFS/peers/$A.toml" '' privacy_mode)"
  [ ! -e "$USER_PREFS/RustDesk_default.toml" ]; [ ! -e "$USER_PREFS/peers/$A.toml.bak" ]
}
t_link() {
  load; peers; echo 'k = 1' > "$T_DIR/alvo"; rm "$USER_PREFS/peers/$B.toml"; ln -s "$T_DIR/alvo" "$USER_PREFS/peers/$B.toml"
  local out rc=0; out="$(do_privacy 2>&1)" || rc=$?
  eq 1 "$rc"; has 'falhas: 1' "$out"; hasnt $B "$out"; eq 'k = 1' "$(cat "$T_DIR/alvo")"
}
t_verify() {
  load; verify_privacy > "$T_DIR/v"; eq 0 "$SRD_FAIL"; eq 1 "$SRD_WARN"; eq 0 "$SRD_PASS"
  peers; verify_privacy > "$T_DIR/v"; has '2 de 2' "$(cat "$T_DIR/v")"; hasnt $A "$(cat "$T_DIR/v")"
  do_privacy >/dev/null; SRD_WARN=0; verify_privacy > "$T_DIR/v"; eq 0 "$SRD_WARN"; eq 2 "$SRD_PASS"
  # Recusa do host: o RustDesk grava false.
  toml_set "$USER_PREFS/peers/$A.toml" '' privacy_mode false; has '1 de 2' "$(verify_privacy)"
}
it 'liga o padrao e todos os peers, com copia 0600, sem mostrar ID' t_liga
it 'mesma chave de implementacao do Windows' t_mesma_chave_do_windows
it 'a copia guarda o original, nao a ultima versao' t_backup_unico
it 'segunda execucao nao regrava' t_idempotente
it 'RustDesk aberto: nao altera nada' t_aberto
it 'servico, bandeja e --cm nao impedem' t_so_servico
it 'funciona se o RustDesk nunca rodou' t_nunca_rodou
it 'simulacao so conta' t_dry
it 'peer que e link simbolico falha sem mostrar o ID' t_link
it 'verify so conta' t_verify
finish

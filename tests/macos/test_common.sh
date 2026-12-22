#!/bin/bash
. "$(dirname "$0")/lib.sh"
C="$T_REPO/scripts/macos/lib/common.sh"
load() { . "$C"; }

t_toml_set() {
  load; local f="$T_DIR/a.toml"
  printf 'id = "x"\n\n[options]\nk1 = '"'N'"'\nacento = "ação"\n\n[outra]\nk1 = "nao mexer"\n' > "$f"; chmod 644 "$f"
  toml_set "$f" options k1 "'Y'"; toml_set "$f" options k2 "'novo'"
  toml_set "$f" '' topo true; toml_set "$f" nova z 1
  eq Y "$(toml_get "$f" options k1)"; eq novo "$(toml_get "$f" options k2)"
  eq 'nao mexer' "$(toml_get "$f" outra k1)"; eq true "$(toml_get "$f" '' topo)"
  eq 1 "$(toml_get "$f" nova z)"; eq ação "$(toml_get "$f" options acento)"
  eq x "$(toml_get "$f" '' id)"; eq 600 "$(stat -f %Lp "$f")"
  eq 1 "$(grep -c '^\[options\]' "$f")"; eq '' "$(ls "$T_DIR"/.srd.* 2>/dev/null || true)"
}
t_toml_varias_linhas() {
  load; local f="$T_DIR/p.toml"
  printf '%s\n' 'port_forwards = [' '    [' '    8080,' '    "a]b",' '],' '    [1]' ']' \
    "nota = '''" '[options]' "k = 'isca'" "'''" '' '[options]' "k = 'N'" 'lista = [' '  1,' ']' 'fim = 1' > "$f"
  eq N "$(toml_get "$f" options k)"; eq 1 "$(rc_of toml_get "$f" '' k)"
  cp "$f" "$f.0"; toml_set "$f" '' privacy_mode true; eq true "$(toml_get "$f" '' privacy_mode)"
  # So uma linha nova, logo depois do texto: nada entrou no meio da lista.
  diff "$f.0" "$f" > "$T_DIR/d" || true; eq '11a12|> privacy_mode = true|' "$(tr '\n' '|' < "$T_DIR/d")"
  toml_set "$f" options lista 7
  eq "[options]|k = 'N'|lista = 7|fim = 1|" "$(tail -4 "$f" | tr '\n' '|')"
}
t_toml_idempotente() {
  load; local f="$T_DIR/a.toml"
  toml_set "$f" options a "'Y'"; cp "$f" "$f.1"; toml_set "$f" options a "'Y'"; cmp "$f" "$f.1"
}
t_toml_link() { load; ln -s "$T_DIR/alvo" "$T_DIR/l.toml"; eq 1 "$(rc_of toml_set "$T_DIR/l.toml" '' a 1)"; [ ! -e "$T_DIR/alvo" ]; }
t_toml_str() { load; eq "'a b'" "$(toml_str 'a b')"; eq 1 "$(rc_of toml_str "a'b")"; eq 1 "$(rc_of toml_str $'a\nb')"; }
t_conf() {
  load; local f="$T_DIR/c.conf"
  printf '# c\n\n a = 1 \nurl=http://x/#y=z\nvazio=\n' > "$f"
  eq 1 "$(conf_get "$f" a)"; eq 'http://x/#y=z' "$(conf_get "$f" url)"; eq '' "$(conf_get "$f" vazio)"
  eq 1 "$(rc_of conf_get "$f" nada)"
}
t_dry() { load; SRD_DRY_RUN=1; run touch "$T_DIR/x"; root_step install; [ ! -e "$T_DIR/x" ]; not_called sudo; }
t_passo_desconhecido() { eq 1 "$(rc_of /bin/bash "$T_REPO/scripts/macos/root-helper.sh" 'rm')"; }
t_paridade() {
  # Toda opcao do Windows existe no Mac com o mesmo valor, salvo o listado aqui.
  local k v m; . "$C"
  # so-no-Windows: papel de parede (inerte no Mac) e audio-input (vazio = ausente)
  for par in "default allow-remove-wallpaper|audio-input" "local -"; do
    local nome="${par%% *}" fora="${par#* }"
    while IFS='=' read -r k v; do
      [[ "|$fora|" == *"|$k|"* ]] && continue
      m="$(conf_get "$SRD_CONF/$nome.conf" "$k")" || { echo "falta $k em config/macos/$nome.conf"; exit 1; }
      eq "$v" "$m" "($k)"
    done < <(sed -nE "s/^ *'([a-z0-9-]+)' *= *'([^']*)'.*/\1=\2/p" "$T_REPO/config/$nome.psd1")
  done
  eq "$(sed -nE "s/^ *Version *= *'([^']*)'.*/\1/p" "$T_REPO/config/version.psd1")" "$(conf_get "$SRD_CONF/version.conf" version)"
}
it 'toml_set preserva o resto, o acento e grava 0600' t_toml_set
it 'toml: lista e texto de varias linhas nao viram secao' t_toml_varias_linhas
it 'toml_set e idempotente' t_toml_idempotente
it 'toml_set recusa link simbolico' t_toml_link
it 'toml_str recusa o que exigiria escape' t_toml_str
it 'conf_get aceita # e = no valor' t_conf
it 'simulacao nao executa nem chama sudo' t_dry
it 'root-helper recusa passo fora da lista' t_passo_desconhecido
it 'opcoes e versao do Mac batem com as do Windows' t_paridade
finish

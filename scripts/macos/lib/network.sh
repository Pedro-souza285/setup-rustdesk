# shellcheck shell=bash
# Diagnostico de rede, so leitura e sem root. Versao em texto de
# scripts/Show-NetworkCheck.ps1. Nao imprime SSID, IP publico nem nome de servidor proprio.

NET_RENDEZVOUS='rs-ny.rustdesk.com' # RENDEZVOUS_SERVERS, em hbb_common/src/config.rs
NET_PUBLIC='1.1.1.1'

net_route_if() { route -n get "$1" 2>/dev/null | awk '$1 == "interface:" { print $2 }' || true; }
net_is_tunnel() { case "$1" in utun*|ppp*|ipsec*|tun*|tap*|wg*) return 0 ;; esac; return 1; }

# --- sondas: cada uma grava num arquivo e roda em segundo plano ------------
net_probe_ping() { LC_ALL=C ping -n -c 10 -i 0.2 -W 1000 -t 6 "$1" 2>/dev/null; }
# DNS e TCP em sequencia: o nc recebe o IP, porque a resolucao dele nao tem prazo.
net_probe_server() {
  local ip="$1" out lentas=0
  case "$1" in
    *[!0-9.]*)
      out="$(LC_ALL=C dig +tries=2 +time=2 "$1" A 2>/dev/null || true)"
      ip="$(printf '%s\n' "$out" | awk '!f && $4 == "A" { print $5; f = 1 }')"
      [ -n "$ip" ] || { echo 'dns=falha'; return 0; }
      printf '%s\n' "$out" | awk '/Query time:/ { print "dns=" $4 }' ;;
  esac
  # Uma tentativa so reprovava servidor bom: o publico as vezes ignora uma conexao.
  for _ in 1 2 3; do
    if nc -z -G 3 "$ip" "$2" >/dev/null 2>&1; then
      echo tcp=ok # ja sai aqui: o corte por prazo nao vira falha
      for _ in 1 2 3 4 5; do
        nc -z -G 1 "$ip" "$2" >/dev/null 2>&1 || lentas=$((lentas + 1))
        sleep 0.3
      done
      echo "lentas=$lentas"; return 0
    fi
  done
  echo tcp=falha
}
# So os numeros da rede em uso: o nome dela e o das vizinhas ficam de fora.
net_probe_wifi() {
  system_profiler SPAirPortDataType -detailLevel basic 2>/dev/null | awk '
    /Current Network Information:/ { d = 1; next }
    /Other Local Wi-Fi Networks:/ { d = 0 }
    d && /Signal \/ Noise:/ { sub(/.*Noise: */, ""); print "sinal=" $1; print "ruido=" $4 }
    d && /Transmit Rate:/ { print "taxa=" $NF }
    d && /Channel:/ { sub(/.*Channel: */, ""); print "canal=" $0 }'
}
# net_wait <segundos> <pids>: nenhuma sonda presa segura o relatorio.
net_wait() {
  local s="$1" p guarda; shift
  ( sleep "$s"; kill "$@" ) >/dev/null 2>&1 & guarda=$!
  { for p in "$@"; do wait "$p" || true; done; kill "$guarda" && wait "$guarda" || true; } 2>/dev/null
}
net_get() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -n 1; }

# net_report_ping <rotulo> <arquivo> <media max ms> <pico max ms> <jitter max ms>
net_report_ping() {
  local r
  r="$(awk -v am="$3" -v pm="$4" -v jm="$5" '
    match($0, /time=[0-9.]+/) { v = substr($0, RSTART+5, RLENGTH-5) + 0; n++; s += v; if (v > m) m = v
      if (n > 1) j += (v > p ? v - p : p - v); p = v }
    /packet loss/ { for (i = 1; i <= NF; i++) if ($i ~ /%/) l = $i + 0 }
    END { if (!n) { print "aviso sem resposta (alguns roteadores e redes bloqueiam ping)"; exit }
      a = s / n; j = n > 1 ? j / (n - 1) : 0
      printf "%s media %.1f ms, max %.1f ms, jitter %.1f ms, perda %d%%\n", \
        (l > 0 || a >= am || m >= pm || j >= jm) ? "aviso" : "ok", a, m, j, l }' "$2")"
  case "$r" in ok*) pass "$1: ${r#ok }" ;; *) warn "$1: ${r#aviso }" ;; esac
}

net_report_wifi() {
  local s r det
  s="$(net_get "$1" sinal)"; r="$(net_get "$1" ruido)"
  case "$s" in -[0-9]*) ;; *) unknown 'qualidade do Wi-Fi: o macOS nao informou'; return 0 ;; esac
  det="sinal $s dBm, ruido ${r:-?} dBm, taxa $(net_get "$1" taxa) Mbps, canal $(net_get "$1" canal)"
  if [ "$s" -lt -70 ]; then warn "Wi-Fi: $det. Sinal fraco: a imagem engasga"
  else pass "Wi-Fi: $det"; fi
}

net_report_firewall() {
  local g b app
  g="$(socketfilterfw --getglobalstate 2>/dev/null || true)"
  b="$(socketfilterfw --getblockall 2>/dev/null || true)"
  case "$g" in
    *'State = 0'*|*disabled*) log 'firewall do macOS: desligado'; return 0 ;;
    *'State = '*) ;;
    *) unknown 'firewall do macOS: estado nao reconhecido'; return 0 ;;
  esac
  case "$g$b" in *'State = 2'*|*'set to enabled'*|*'ENABLED!'*)
    warn 'firewall bloqueia todas as entradas: a conexao direta falha e so resta o relay'; return 0 ;; esac
  # --getappblocked responde 'permitted' ate para um app que nao existe.
  app="$(socketfilterfw --listapps 2>/dev/null | awk '
    /^[0-9]+ :/ { m = /\/RustDesk\.app/; next }
    m && /Block incoming/ { print "bloqueado" }' || true)"
  if [ -n "$app" ]; then warn 'firewall com regra que bloqueia o RustDesk: a conexao direta falha e so resta o relay'
  else pass 'firewall ligado, sem bloqueio ao RustDesk'; fi
}

net_report_ports() {
  local cfg="$USER_PREFS/RustDesk2.toml" porta
  [ -d "$APP" ] || { log 'portas do RustDesk: nao instalado'; return 0; }
  if [ "$(toml_get "$cfg" options direct-server || true)" = Y ]; then
    porta="$(toml_get "$cfg" options direct-access-port || true)"; porta="${porta:-21118}"
    if netstat -an -p tcp 2>/dev/null | awk -v p="[.]$porta\$" '$4 ~ p && $NF == "LISTEN" { f = 1 } END { exit !f }'; then
      pass "acesso direto por IP: escutando na TCP $porta"
    else warn "acesso direto por IP: nada escuta na TCP $porta"; fi
  else log 'acesso direto por IP: desligado na config'; fi
  if netstat -an -p udp 2>/dev/null | awk '$4 ~ /[.]21119$/ { f = 1 } END { exit !f }'; then
    pass 'descoberta na rede local: escutando na UDP 21119'
  else
    warn 'descoberta na rede local: nada escuta na UDP 21119. So afeta a lista de descobertos. Para voltar, sem sessao aberta:'
    log "  launchctl kickstart -k gui/$(id -u)/$AGENT_LABEL"
  fi
}

do_network() {
  local dir ifc gw pub tipo='' srv rotulo pids p
  dir="$(mktemp -d)"
  ifc="$(net_route_if default)"; pub="$(net_route_if "$NET_PUBLIC")"
  gw="$(route -n get default 2>/dev/null | awk '$1 == "gateway:" { print $2 }' || true)"
  case "$gw" in *[!0-9.]*) gw='' ;; esac
  srv="$(toml_get "$USER_PREFS/RustDesk2.toml" options custom-rendezvous-server || true)"
  rotulo='servidor proprio'
  if [ -z "$srv" ]; then srv="$NET_RENDEZVOUS"; rotulo='servidor publico do RustDesk'; fi
  log 'medindo (alguns segundos)...'

  net_probe_ping "$NET_PUBLIC" > "$dir/pub" & pids=$!
  net_probe_server "${srv%%:*}" 21116 > "$dir/srv" 2>/dev/null & pids="$pids $!"
  if [ -n "$gw" ]; then net_probe_ping "$gw" > "$dir/gw" & pids="$pids $!"; fi
  # shellcheck disable=SC2086
  net_wait 20 $pids
  # Por ultimo: ler o Wi-Fi varre os canais e pioraria as outras medidas.
  net_probe_wifi > "$dir/wifi" & net_wait 7 $!

  # Algumas VPNs mantem a rota padrao e desviam so os destinos.
  if net_is_tunnel "$ifc" || net_is_tunnel "$pub"; then
    warn 'o trafego sai por VPN ou tunel: mais latencia, e a conexao direta pode falhar'; tipo='tunel'
  fi
  if [ -z "$ifc" ]; then fail 'sem rota padrao IPv4'
  else
    [ -n "$tipo" ] || tipo="$(networksetup -listallhardwareports 2>/dev/null |
      awk -v d="$ifc" '/^Hardware Port:/ { sub(/^Hardware Port: /, ""); n = $0 } $1 == "Device:" && $2 == d { print n }' || true)"
    pass "interface em uso: $ifc (${tipo:-tipo desconhecido})"
    if ifconfig "$ifc" 2>/dev/null | grep -E 'inet6 [23][0-9a-f]{3}:' >/dev/null; then log 'IPv6 global: presente'
    else log 'IPv6 global: ausente (normal em muitas redes)'; fi
  fi
  if [ "$tipo" = Wi-Fi ] || { [ "$tipo" = tunel ] && [ -s "$dir/wifi" ]; }; then net_report_wifi "$dir/wifi"; fi

  if [ -n "$gw" ]; then net_report_ping 'roteador' "$dir/gw" 20 100 30
  else log 'roteador: sem endereco IPv4 para medir'; fi
  net_report_ping 'internet' "$dir/pub" 999999 999999 30

  p="$(net_get "$dir/srv" dns)"
  case "$p" in
    '') ;;
    falha) fail "DNS nao resolve o $rotulo: sem isso o Mac aparece offline" ;;
    *) if [ "$p" -ge 300 ]; then warn "DNS do $rotulo: lento, $p ms"; else pass "DNS do $rotulo: $p ms"; fi ;;
  esac
  case "$(net_get "$dir/srv" tcp)" in
    ok)
      p="$(net_get "$dir/srv" lentas)"
      if [ "${p:-0}" -ge 2 ]; then
        warn "$rotulo: $p de 5 conexoes passaram de 1 s. Abrir pelo ID vai oscilar, e nao e defeito deste Mac; na mesma rede, conecte pelo IP"
      else pass "$rotulo: responde na TCP 21116"; fi ;;
    falha) fail "$rotulo: nao responde na TCP 21116 (saida bloqueada ou servidor fora)" ;;
    *) [ "$p" = falha ] || unknown "$rotulo: sem resposta no prazo" ;;
  esac
  net_report_ports
  net_report_firewall
  rm -rf "$dir"
  return 0
}

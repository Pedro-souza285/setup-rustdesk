#!/bin/bash
. "$(dirname "$0")/lib.sh"
# Rede boa por padrao; cada caso troca so o que interessa.
load() {
  stub route 'case "$*" in *default) printf "    gateway: 192.168.7.1\n  interface: en0\n" ;; *) echo "  interface: en0" ;; esac'
  stub networksetup 'printf "Hardware Port: Ethernet\nDevice: en5\n\nHardware Port: Wi-Fi\nDevice: en0\n"'
  stub ifconfig 'echo "	inet6 2001:db8::77 prefixlen 64 autoconf"'
  stub ping 'printf "64 bytes: icmp_seq=0 time=10.0 ms\n64 bytes: icmp_seq=1 time=14.0 ms\n64 bytes: icmp_seq=2 time=12.0 ms\n10 packets transmitted, 10 packets received, 0.0%% packet loss\n"'
  stub dig 'printf ";rs. IN A\nrs. 100 IN A 203.0.113.9\n;; Query time: 23 msec\n"'
  stub nc ':'
  stub netstat 'case "$*" in *tcp*) echo "tcp46 0 0 *.21118 *.* LISTEN" ;; *) echo "udp4 0 0 *.21119 *.*" ;; esac'
  wifi -42; fw 1 disabled Allow
  . "$T_REPO/scripts/macos/lib/common.sh"; . "$T_REPO/scripts/macos/lib/network.sh"
  mkdir -p "$APP"; toml_set "$USER_PREFS/RustDesk2.toml" options direct-server "'Y'"
}
wifi() {
  stub system_profiler "cat <<'X'
        en0:
          Current Network Information:
            RedeSecreta:
              Channel: 44 (5GHz, 80MHz)
              Signal / Noise: $1 dBm / -90 dBm
              Transmit Rate: 866
          Other Local Wi-Fi Networks:
            RedeVizinha:
              Channel: 1 (2GHz, 20MHz)
              Signal / Noise: -88 dBm / -91 dBm
X"
}
fw() {
  stub socketfilterfw "case \"\$1\" in
    --getglobalstate) echo 'Firewall is enabled. (State = $1)' ;;
    --getblockall) echo 'Firewall has block all state set to $2.' ;;
    --listapps) printf '1 : /Applications/Outro.app \n             (Block incoming connections)\n2 : /Applications/RustDesk.app \n             ($3 incoming connections)\n' ;;
    --getappblocked) echo permitted ;; esac"
}
t_boa() {
  load; do_network > "$T_DIR/o"; local o; o="$(cat "$T_DIR/o")"
  eq '0 0 0' "$SRD_FAIL $SRD_WARN $SRD_UNKNOWN" "$o"
  has 'en0 (Wi-Fi)' "$o"; has 'sinal -42 dBm' "$o"; has 'canal 44 (5GHz, 80MHz)' "$o"
  has 'media 12.0 ms, max 14.0 ms, jitter 3.0 ms, perda 0%' "$o"; has '23 ms' "$o"; has 'IPv6 global: presente' "$o"
  called 'nc -z -G 3 203.0.113.9 21116'
  for p in Rede 203.0 2001:db8 192.168; do hasnt "$p" "$o"; done
}
t_servidor_proprio() {
  load; toml_set "$USER_PREFS/RustDesk2.toml" options custom-rendezvous-server "'meu.exemplo.net:21116'"
  local o; o="$(do_network)"; called 'meu.exemplo.net A'; hasnt exemplo "$o"; has 'servidor proprio: responde' "$o"
  not_called rs-ny
  stub nc '[ "$3" = 3 ]'; o="$(do_network)"; has '[AVISO] servidor proprio: 5 de 5' "$o"; hasnt exemplo "$o"
}
t_lenta() {
  # Uma lenta em cinco e normal; duas ja explicam a abertura que oscila.
  load; stub nc '[ "$3" = 3 ] || [ "$(grep -c "^nc -z -G 1" "$CALLS")" -gt 1 ]'; do_network > "$T_DIR/o"; eq 0 "$SRD_WARN" "$(cat "$T_DIR/o")"
  : > "$CALLS"; stub nc '[ "$3" = 3 ] || [ "$(grep -c "^nc -z -G 1" "$CALLS")" -gt 2 ]'; has '[AVISO] servidor publico do RustDesk: 2 de 5' "$(do_network)"
  # Cortada no meio da medida: o servidor respondeu, e isso basta.
  stub nc '[ "$3" = 3 ] || exec /bin/sleep 60'; stub sleep '[ "$1" != 20 ] || exec /bin/sleep 1'; do_network > "$T_DIR/o"; has 'responde na TCP' "$(cat "$T_DIR/o")"
}
t_host_do_fonte() {
  # O nome vem de RENDEZVOUS_SERVERS; o Windows testa o mesmo.
  load; has "'$NET_RENDEZVOUS'" "$(cat "$T_REPO/scripts/Show-NetworkCheck.ps1")"
}
t_ruim() {
  load; wifi -80; stub nc 'exit 1'
  stub ping 'printf "time=10.0 ms\ntime=90.0 ms\n10 packets transmitted, 8 packets received, 20.0%% packet loss\n"'
  do_network > "$T_DIR/o"; local o; o="$(cat "$T_DIR/o")"
  has '[AVISO] Wi-Fi' "$o"; has '[AVISO] internet' "$o"; has 'perda 20%' "$o"; has '[FALHA] servidor publico do RustDesk: nao responde' "$o"
}
t_sem_rede() {
  load; stub route 'exit 1'; stub ping 'exit 68'; stub dig 'exit 9'; stub system_profiler ':'
  do_network > "$T_DIR/o"; local o; o="$(cat "$T_DIR/o")"
  has 'sem rota padrao' "$o"; has 'DNS nao resolve' "$o"; has 'internet: sem resposta' "$o"; not_called 'nc '
}
t_vpn() {
  load; has 'sai por VPN' "$(stub route 'case "$*" in *default) printf " gateway: 192.168.7.1\n interface: en0\n" ;; *) echo " interface: utun4" ;; esac'; do_network)"
  hasnt VPN "$(stub route 'echo " interface: en0"'; do_network)"
}
t_firewall() {
  load
  net_report_firewall > "$T_DIR/o"; eq 1 "$SRD_PASS" "$(cat "$T_DIR/o")"
  fw 1 disabled Block; has 'regra que bloqueia' "$(net_report_firewall)"; not_called getappblocked
  fw 1 enabled Allow;  has 'todas as entradas' "$(net_report_firewall)"
  fw 2 disabled Allow; has 'todas as entradas' "$(net_report_firewall)"
  fw 0 disabled Block; has 'desligado' "$(net_report_firewall)"
  stub socketfilterfw ':'; has 'NAO VERIFICAVEL' "$(net_report_firewall)"
}
t_portas() {
  load; stub netstat 'echo "tcp4 0 0 *.21118 *.* ESTABLISHED"; echo "tcp4 0 0 *.121118 *.* LISTEN"'
  net_report_ports > "$T_DIR/o"; eq 2 "$SRD_WARN" "$(cat "$T_DIR/o")"
  toml_set "$USER_PREFS/RustDesk2.toml" options direct-access-port "'4000'"
  stub netstat 'echo "tcp6 0 0 *.4000 *.* LISTEN"'; has 'escutando na TCP 4000' "$(net_report_ports)"
  rm -rf "$APP"; has 'nao instalado' "$(net_report_ports)"
}
t_prazo() {
  # Sonda presa: o relatorio sai no prazo e nao chuta o resultado.
  load; stub nc 'exec /bin/sleep 60'; stub sleep '[ "$1" = 20 ] && exec /bin/sleep 1'
  SECONDS=0; do_network > "$T_DIR/o"; [ "$SECONDS" -lt 8 ]; has 'sem resposta no prazo' "$(cat "$T_DIR/o")"
}
it 'rede boa: mede tudo e nao mostra SSID nem IP' t_boa
it 'servidor proprio e testado sem mostrar o nome' t_servidor_proprio
it 'servidor publico igual ao do Windows' t_host_do_fonte
it 'sinal fraco, perda e porta fechada aparecem' t_ruim
it 'sem rede: relata e termina' t_sem_rede
it 'VPN que desvia so os destinos e detectada' t_vpn
it 'firewall: bloqueio total, regra do app, desligado e desconhecido' t_firewall
it 'portas: exige LISTEN na porta exata' t_portas
t_nova_tentativa() {
  load; stub nc '[ "$(grep -c "^nc " "$CALLS")" -ge 3 ]'; has 'responde na TCP' "$(do_network)"
}
it 'conexoes lentas ao servidor viram aviso, nao falha' t_lenta
it 'uma conexao perdida nao reprova o servidor' t_nova_tentativa
it 'sonda presa nao segura o relatorio' t_prazo
finish

#!/bin/bash
# Configura RustDesk + Herdr no macOS (Intel e Apple Silicon).
# Sem parametros so verifica: nao altera nada e nao pede sudo.
set -euo pipefail
umask 022
. "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"
for f in install configure permissions power privacy herdr network; do . "$SRD_MAC/lib/$f.sh"; done

usage() {
  cat <<'USO'
Uso: scripts/macos/setup-macos.sh [opcoes]

Sem opcoes: so verifica. Nao altera nada e nao pede sudo.

  --all              instala, configura, Herdr, energia, privacy mode e permissoes
  --install          baixa, confere e instala o RustDesk fixado, com o servico
  --configure        aplica as opcoes do RustDesk
  --password         pergunta a senha permanente (sem eco) e grava
  --password-stdin   le a senha permanente da entrada padrao
  --herdr            instala o Herdr, aplica a config e sobe no login
  --power            energia: tomada, repouso e tampa fechada
  --privacy          liga o privacy mode nas conexoes que partem deste Mac
  --permissions      abre os paineis das permissoes que so voce pode conceder
  --network          diagnostico de rede (so leitura)
  --check            so verifica, junto com outras opcoes

  --skip-herdr --skip-power --skip-privacy   tiram o passo do --all
  --dry-run          mostra o que faria, sem alterar nada e sem sudo
  --undo             desfaz o que este script fez; preserva ID, senha e configs.
                     O privacy mode fica: os originais estao em .bak, ao lado
  --undo --purge     apaga tambem ID, senha, configs e logs do RustDesk (confirma)
USO
}

DO_INSTALL=0 DO_CONFIGURE=0 DO_PASSWORD='' DO_HERDR=0 DO_POWER=0 DO_PRIVACY=0
DO_PERMISSIONS=0 DO_NETWORK=0 DO_UNDO=0 PURGE=0 ALL=0 CHECK=0
SKIP_HERDR=0 SKIP_POWER=0 SKIP_PRIVACY=0
for arg in "$@"; do
  case "$arg" in
    --all) ALL=1 ;;
    --install) DO_INSTALL=1 ;;
    --configure) DO_CONFIGURE=1 ;;
    --password) DO_PASSWORD='tty' ;;
    --password-stdin) DO_PASSWORD=stdin ;;
    --herdr) DO_HERDR=1 ;;
    --power) DO_POWER=1 ;;
    --privacy) DO_PRIVACY=1 ;;
    --permissions) DO_PERMISSIONS=1 ;;
    --network) DO_NETWORK=1 ;;
    --check) CHECK=1 ;;
    --skip-herdr) SKIP_HERDR=1 ;;
    --skip-power) SKIP_POWER=1 ;;
    --skip-privacy) SKIP_PRIVACY=1 ;;
    --dry-run) SRD_DRY_RUN=1 ;;
    --undo) DO_UNDO=1 ;;
    --purge) PURGE=1 ;;
    -h|--help) usage; exit 0 ;;
    # Sem repetir o argumento: pode ser uma senha digitada no lugar errado.
    *) echo 'argumento desconhecido (veja --help)' >&2; exit 2 ;;
  esac
done

[ "$(uname -s)" = Darwin ] || die 'este script e para macOS'
[ "$(id -u)" != 0 ] || die 'rode como seu usuario, sem sudo: o script pede sudo so nos passos que precisam'
[ "$PURGE" = 0 ] || [ "$DO_UNDO" = 1 ] || die '--purge so vale junto com --undo'

if [ "$ALL" = 1 ]; then
  DO_INSTALL=1 DO_CONFIGURE=1 DO_PERMISSIONS=1
  DO_HERDR=$((1 - SKIP_HERDR)) DO_POWER=$((1 - SKIP_POWER)) DO_PRIVACY=$((1 - SKIP_PRIVACY))
fi
CHANGES=$((DO_INSTALL + DO_CONFIGURE + DO_HERDR + DO_POWER + DO_PRIVACY + DO_PERMISSIONS))
[ -z "$DO_PASSWORD" ] || CHANGES=$((CHANGES + 1))
[ "$DO_UNDO" = 0 ] || [ "$CHANGES" = 0 ] || die '--undo nao se combina com passos de instalacao'

verify_all() {
  title 'RustDesk: aplicativo e servico'; verify_install
  title 'RustDesk: opcoes e senha';       verify_configure
  title 'Permissoes do macOS';            verify_permissions
  title 'Energia';                        verify_power
  title 'Privacy mode (este Mac como cliente)'; verify_privacy
  title 'Herdr';                          verify_herdr
  printf '\n=== %d PASS, %d FALHA, %d AVISO, %d NAO VERIFICAVEL ===\n' \
    "$SRD_PASS" "$SRD_FAIL" "$SRD_WARN" "$SRD_UNKNOWN"
  cat <<'MANUAL'

  Nenhuma verificacao prova uma conexao real. Teste de outro dispositivo:
    1. tela desbloqueada: imagem, teclado e Terminal
    2. tela bloqueada (Ctrl+Cmd+Q): os mesmos tres
    3. depois de sair da sessao (logout) e depois de reiniciar
MANUAL
}

if [ "$DO_UNDO" = 1 ]; then
  title 'Desfazendo'
  undo_check "$PURGE"
  # Ordem inversa da instalacao; o servico do RustDesk sai por ultimo.
  undo_herdr; undo_power; undo_install "$PURGE"
  exit 0
fi

FAILED=''
# step <titulo> <funcao>: um passo opcional que falha nao derruba os seguintes,
# mas aparece no fim e no codigo de saida.
step() {
  title "$1"
  # Subshell fora de 'if' para o set -e valer dentro do passo.
  local rc=0
  set +e; ( set -e; "$2" ); rc=$?; set -e
  # Ctrl-C ou terminal fechado dentro do passo: para tudo, nao so ele.
  case "$rc" in 129|130|143) echo '  interrompido' >&2; exit "$rc" ;; esac
  [ "$rc" = 0 ] || { FAILED="$FAILED
  - $1"; log "[FALHA] este passo nao concluiu"; }
  return 0
}

# A senha e lida antes de tudo: perguntar no meio deixaria o setup parado.
SRD_PASSWORD=''
[ -z "$DO_PASSWORD" ] || read_password "$DO_PASSWORD"

if [ "$DO_INSTALL" = 1 ]; then
  step 'Instalando o RustDesk' do_install
  # Sem o aplicativo, configurar o servico e a senha so geraria erro em cascata.
  if [ -n "$FAILED" ]; then DO_CONFIGURE=0; DO_PASSWORD=''; fi
fi
[ "$DO_CONFIGURE" = 0 ]   || step 'Aplicando as opcoes do RustDesk' do_configure
[ -z "$DO_PASSWORD" ]     || step 'Gravando a senha permanente' do_password
[ "$DO_POWER" = 0 ]       || step 'Energia' do_power
[ "$DO_HERDR" = 0 ]       || step 'Herdr' do_herdr
[ "$DO_PRIVACY" = 0 ]     || step 'Privacy mode' do_privacy
[ "$DO_PERMISSIONS" = 0 ] || step 'Permissoes' do_permissions
# Sem step: ele so le, e as falhas dele tem que contar no codigo de saida.
if [ "$DO_NETWORK" = 1 ]; then title 'Rede'; do_network; fi
unset SRD_PASSWORD

# So o diagnostico de rede sozinho e a simulacao dispensam a verificacao.
if [ "$CHECK" = 1 ] || { [ "$SRD_DRY_RUN" = 0 ] && { [ "$DO_NETWORK" = 0 ] || [ "$CHANGES" != 0 ]; }; }; then verify_all; fi

if [ -n "$FAILED" ]; then printf '\nPassos com falha:%s\n' "$FAILED"; exit 1; fi
[ "$SRD_FAIL" = 0 ]

#!/bin/bash
# Passos que exigem root. Nao chame direto: setup-macos.sh usa via root_step.
set -euo pipefail
umask 022
. "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"
if [ -z "$SRD_ROOT" ]; then
  [ "$(id -u)" = 0 ] || die 'root-helper.sh precisa de root'
  # O sudo do macOS preserva o HOME do usuario. Com ele, o CLI do RustDesk
  # gravaria os .toml do usuario como root:0600 e o servico dele deixaria de le-los.
  export HOME=/var/root
else
  export HOME="$ROOT_HOME"
fi
for f in "$SRD_MAC"/lib/root-*.sh; do [ -f "$f" ] && . "$f"; done

step="${1:-}"; [ $# -gt 0 ] && shift
case "$step" in
  install|uninstall|purge|options|password|power-apply|power-restore)
    "root_$(printf '%s' "$step" | tr - _)" "$@" ;;
  *) die "passo desconhecido: $step" ;;
esac

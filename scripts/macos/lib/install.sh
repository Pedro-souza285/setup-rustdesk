# shellcheck shell=bash
# Instalacao do RustDesk, parte do usuario. root-install.sh tambem carrega este
# arquivo por causa das funcoes rd_*, que valem nos dois lados.

rd_pin() { conf_get "$(conf_file version)" "$1"; }

# rd_signed <caminho> [requisito extra]: assinatura integra, de Developer ID do
# time fixado. Os dois campos sao os da Apple: CA de Developer ID e certificado
# de Developer ID Application.
rd_signed() {
  local team; team="$(rd_pin team_id)" || return 1
  codesign --verify --deep --strict -R="${2:-}anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\"" "$1" >/dev/null 2>&1
}
rd_app_signed() { rd_signed "$1" "identifier \"$(rd_pin bundle_id)\" and "; }
# Nao depende do Gatekeeper ligado nem das Command Line Tools, como spctl e
# stapler. Para o .app o ticket pode vir da rede: so o .dmg traz o dele junto.
rd_notarized() { codesign --verify -R='notarized' "$1" >/dev/null 2>&1; }

# rd_protected <caminho...>: tudo do root e sem escrita para grupo e outros. O
# LaunchDaemon executa um binario deste bundle como root: quem puder troca-lo
# vira root. Link simbolico no topo reprova, pois o find nao entraria nele.
rd_protected() {
  local p out
  for p in "$@"; do [ -e "$p" ] && [ ! -L "$p" ] || return 1; done
  out="$(find "$@" ! -type l \( ! -user root -o -perm +022 \) 2>/dev/null)" || return 1
  [ -z "$out" ]
}
# O plist oficial so religa o RustDesk da sessao em falha, e o macOS o encerra com
# codigo 0 ao conceder permissoes. Com KeepAlive=true o launchd religa sempre.
# 'Parar servico' continua valendo: ele apaga o plist e remove o job.
rd_keepalive() { [ "$(plutil -extract KeepAlive raw -o - "$AGENT_PLIST" 2>/dev/null)" = true ]; }
# rd_job_keepalive <uid>: o mesmo no job carregado, que pode ser anterior ao
# plist. 0 = sim, 1 = nao, 2 = o launchctl nao informou.
rd_job_keepalive() {
  case "$(launchctl print "gui/$1/$AGENT_LABEL" 2>/dev/null | sed -n 's/^[[:space:]]*properties = //p')" in
    '') return 2 ;; *keepalive*) return 0 ;; *) return 1 ;; esac
}
rd_job_old() { local rc=0; rd_job_keepalive "$1" || rc=$?; [ "$rc" = 1 ]; }
rd_plists_present() { [ -f "$DAEMON_PLIST" ] && [ -f "$AGENT_PLIST" ]; }

# Nunca trocar nem apagar um RustDesk.app que nao seja o RustDesk.
rd_check_existing() {
  [ -e "$APP" ] || [ -L "$APP" ] || return 0
  if [ -L "$APP" ] || [ "$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist" 2>/dev/null)" != "$(rd_pin bundle_id)" ]; then
    die "$APP existe e nao parece o RustDesk oficial: tire-o de la e rode de novo"
  fi
}

# rd_healthy <uid do console ou vazio>
rd_healthy() {
  rd_plists_present && rd_protected "$APP" "$DAEMON_PLIST" "$AGENT_PLIST" &&
    rd_keepalive && job_running "system/$DAEMON_LABEL" &&
    { [ -z "$1" ] || { job_running "gui/$1/$AGENT_LABEL" && ! rd_job_old "$1"; }; }
}

do_install() {
  local version arch sha url uid
  version="$(rd_pin version)"; arch="$(mac_arch)"; sha="$(rd_pin "sha256_$arch")"; url="$(rd_pin url)"
  url="${url//\{version\}/$version}"; url="${url//\{arch\}/$arch}"
  uid="$(console_uid)"
  rd_check_existing

  if [ "$(app_version || true)" = "$version" ] && rd_app_signed "$APP"; then
    if rd_healthy "$uid"; then
      log "RustDesk $version ja instalado, com assinatura, dono e servico corretos. Nada a fazer."
      return 0
    fi
    log "RustDesk $version ja instalado: corrigindo dono e servico, sem baixar de novo"
    root_step install - "$sha" "$version" "${uid:-0}"
  else
    [ ! -e "$APP" ] || log "RustDesk $(app_version || echo '(versao ilegivel)') sera trocado pelo $version fixado"
    if dry; then
      log "[SIMULACAO] baixar $url"
      log "[SIMULACAO] conferir SHA-256 $sha, assinatura e notarizacao"
      root_step install rustdesk.dmg "$sha" "$version" "${uid:-0}"
      return 0
    fi
    [ ! -e "$APP" ] || ! session_active || die 'ha uma sessao remota aberta, e trocar o app a derrubaria: rode de novo sem ninguem conectado'
    # Subshell para a limpeza valer em qualquer saida, inclusive Ctrl-C.
    (
      tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; trap 'exit 130' INT TERM
      log "baixando $url (cerca de 40 MB)"
      curl --fail --location --proto '=https' --proto-redir '=https' --silent --show-error \
        --connect-timeout 20 --speed-limit 1024 --speed-time 60 --retry 3 \
        --output "$tmp/rustdesk.dmg" "$url" || die 'o download falhou'
      [ "$(shasum -a 256 "$tmp/rustdesk.dmg" | cut -d ' ' -f 1)" = "$sha" ] ||
        die 'SHA-256 diferente do fixado em config/macos/version.conf: nada foi instalado'
      root_step install "$tmp/rustdesk.dmg" "$sha" "$version" "${uid:-0}"
    )
  fi
  dry && return 0
  log "RustDesk $version instalado, com o servico no ar"
  [ -n "$uid" ] || log 'ninguem no console: o RustDesk da sessao sobe no proximo login'
  # Religar os plists nao religa a opcao que a UI gravou ao parar o servico.
  if [ "$(toml_get "$USER_PREFS/RustDesk2.toml" options stop-service || true)" = Y ]; then
    warn "a opcao stop-service ainda esta em Y, e com ela o RustDesk nao aceita conexao: rode --configure"
  fi
}

verify_keepalive() {
  local rc=0; rd_job_keepalive "$1" || rc=$?
  if ! rd_keepalive || [ "$rc" = 1 ]; then
    warn 'se o RustDesk da sessao for encerrado, o macOS nao o religa: rode --install, sem sessao remota aberta'
  elif [ "$rc" = 2 ]; then unknown 'religar sozinho: o launchctl nao informou'
  else pass 'launchd configurado para religar o RustDesk da sessao se ele for encerrado'; fi
}

verify_install() {
  local version installed uid
  version="$(rd_pin version)"; uid="$(console_uid)"
  if [ ! -d "$APP" ]; then
    fail 'RustDesk nao instalado: rode setup-macos.sh --install'
  else
    installed="$(app_version || true)"
    if [ "$installed" = "$version" ]; then pass "versao $version, igual a fixada"
    else fail "versao ${installed:-ilegivel}, e a fixada e $version: rode --install"; fi

    if ! rd_app_signed "$APP"; then fail 'assinatura invalida ou de outro desenvolvedor: rode --install'
    elif rd_notarized "$APP"; then pass 'assinatura do RustDesk e notarizacao da Apple'
    else warn 'assinatura correta, mas notarizacao nao confirmada: sem rede, ou revogada pela Apple'; fi

    if rd_protected "$APP" "$APP_BIN" "$APP_SERVICE_BIN"; then pass 'arquivos do app sao do root, sem escrita para outros'
    else fail 'app alteravel sem ser root, e o servico o executa como root: rode --install'; fi

    if ! rd_plists_present; then
      fail 'servico ausente: nunca foi instalado, ou alguem usou "Parar servico" no RustDesk. Para religar: --install --configure'
    else
      if rd_protected "$DAEMON_PLIST" "$AGENT_PLIST"; then pass 'plists do servico do root, sem escrita para outros'
      else fail 'plists do servico alteraveis sem ser root: rode --install'; fi

      if job_running "system/$DAEMON_LABEL"; then pass 'servico do sistema rodando'
      else fail 'servico do sistema parado: rode --install e veja Ajustes > Geral > Itens de Inicio'; fi

      if [ -z "$uid" ]; then unknown 'RustDesk da sessao: ninguem no console'
      elif job_running "gui/$uid/$AGENT_LABEL"; then
        pass 'RustDesk da sessao rodando'
        verify_keepalive "$uid"
      else fail 'RustDesk da sessao parado: rode --install e veja Ajustes > Geral > Itens de Inicio'; fi
      unknown 'subida na tela de login e depois de reiniciar: so um teste real mostra'
    fi
  fi

  case "$(fdesetup status 2>/dev/null || true)" in
    *'FileVault is On'*) warn 'FileVault ligado: depois de reiniciar, o RustDesk so sobe quando alguem digitar a senha neste Mac' ;;
    *'FileVault is Off'*) log 'FileVault desligado' ;;
    *) unknown 'estado do FileVault' ;;
  esac
  if profiles status -type enrollment 2>/dev/null | grep 'MDM enrollment: Yes' >/dev/null; then
    log 'Mac gerenciado (MDM): a politica da organizacao pode bloquear o servico ou as permissoes'
  fi
}

_rd_ours() { [ "$(state_get app_preexisted || true)" = 0 ]; }

# undo_check <purge 0|1>: tudo que pode recusar o --undo. Roda antes de desfazer
# qualquer passo, para uma recusa nao deixar a maquina pela metade.
undo_check() {
  local purge="$1" nosso=0 resposta
  ! _rd_ours || nosso=1
  if [ "$purge" = 1 ] && [ "$nosso" = 0 ] && [ -e "$APP" ]; then
    # Com o RustDesk vivo, ele regravaria tudo a partir da memoria.
    die "este script nao instalou o RustDesk que esta aqui: remova-o antes de usar --purge"
  fi
  if [ "$nosso" = 1 ] && session_active && ! dry; then
    die 'ha uma sessao remota aberta, e remover o RustDesk a derrubaria: rode sem ninguem conectado'
  fi
  if [ "$purge" = 1 ] && ! dry; then
    [ -t 0 ] || die '--purge pede confirmacao digitada: rode num terminal'
    printf '  Isto apaga ID, senha, configs e logs do RustDesk deste Mac, sem volta.\n  Digite APAGAR para confirmar: '
    read -r resposta
    [ "$resposta" = APAGAR ] || die 'nao confirmado: nada foi desfeito'
  fi
}

# undo_install <purge 0|1>: so depois de undo_check.
undo_install() {
  local purge="$1"
  if _rd_ours; then
    root_step uninstall
    dry || log 'RustDesk e servico removidos'
    log "permissoes do macOS continuam na lista; para tira-las: tccutil reset All $(rd_pin bundle_id)"
  else
    if [ -e "$APP" ]; then log 'este script nao instalou o RustDesk que esta aqui: app e configs ficam; o servico volta ao ajuste original no proximo login'
    else log "nenhum RustDesk instalado por este script"; fi
    if [ -d "$SUPPORT_DIR" ]; then root_step uninstall; fi
  fi

  if [ "$purge" = 1 ]; then
    run rm -rf "$USER_PREFS" "$HOME/Library/Logs/RustDesk"
    root_step purge
    dry || log 'ID, senha, configs e logs apagados'
  elif [ -d "$USER_PREFS" ]; then
    log 'ID, senha e configs preservados; --undo --purge apaga'
  fi
}

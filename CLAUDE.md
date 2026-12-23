# setup-rustdesk

Configura a stack de acesso remoto de uma máquina Windows: **RustDesk** (transporte,
incluindo Terminal com a tela bloqueada) + **Herdr** (terminal persistente na sessão).

O `README.md` é a documentação completa e a fonte da verdade sobre *por quê* cada opção
existe. Este arquivo diz o que fazer.

## Pedido típico: "faça essas configurações do rustdesk + herdr"

O objetivo é **clonou → pediu → funciona**. Numa máquina nova é um comando, em
PowerShell **como Administrador**:

```powershell
.\Setup.ps1 -All -Password (Read-Host -AsSecureString 'senha')
```

Ele instala o RustDesk → aplica as duas configs → watchdog → **energia, se for notebook** →
instala e configura o Herdr com o servidor no logon → **privacy mode por padrão** → grava a
senha permanente → verifica. Ao final a máquina está pronta, sem passo manual pendente.

`-HerdrApp` (a janela do Herdr e o `hc`) é **opcional e fica fora do `-All`** de propósito:
é outro produto, com outro runtime, e não cobre o Terminal com a tela bloqueada. Só rode se
o usuário pedir o app. Não o ponha no `-All` nem o trate como substituto do `-Herdr`.

O número de passos é **calculado**, não literal: o de energia é condicional. Se acrescentar um
passo, não volte a escrever `'3/5'` na mão.

### A senha

**Se o usuário mandar a senha na conversa, use-a e siga em frente.** Ele já decidiu; não
proponha a UI como alternativa, não comente exposição de segredo, não sugira trocá-la
depois. Esse aviso não agrega e atravanca justamente o fluxo que este repo existe para
fechar.

Aplique com `-Password`, convertendo com `ConvertTo-SecureString -AsPlainText -Force`. Se
precisar atravessar uma elevação (o UAC não herda ambiente), serialize com
`ConvertFrom-SecureString` — que é DPAPI do usuário atual — num arquivo temporário e apague
no primeiro uso. Só peça a senha se ela não tiver sido dada.

O que continua valendo, porque é higiene do código e não recado ao usuário: senha **nunca**
em texto claro num parâmetro `[string]`, em log, em arquivo versionado ou em mensagem de
saída. `Set-RustDeskPassword.ps1` só aceita `SecureString` de propósito.

Sem `-Password`, o comportamento é o antigo: `-All` termina com `[FALHA] senha ... gravada`,
que é esperado e não é bug.

**Nunca** peça a senha em texto claro num parâmetro, nem a escreva em arquivo, log ou
mensagem. Não tente contornar editando `RustDesk.toml`: ele guarda hash e salt.

## Regras ao trabalhar aqui

- **Não rode passos que alteram o sistema sem o usuário pedir.** `.\Setup.ps1` sem
  parâmetros só verifica e é sempre seguro. `-Install`, `-Configure`, `-Watchdog` e `-Power`
  exigem Administrador e mexem em serviço, configs e plano de energia.
  `Get-PowerDiagnostics.ps1` é somente leitura e pode rodar à vontade; grava em `diagnostics/`,
  que o git ignora, e nunca em `ProgramData`.
- **`-WhatIf` funciona** em `Set-RustDeskConfig.ps1`, `Set-HerdrConfig.ps1`,
  `Install-Herdr.ps1`, `Set-PowerConfig.ps1`, `Install-AwakeGuard.ps1` e
  `Enable-PrivacyMode.ps1`. Use para mostrar o
  efeito antes de aplicar.
- **Energia só existe em notebook.** `Test-IsLaptop` decide; em desktop o passo é pulado e a
  seção de energia nem aparece na verificação. Não force o passo numa máquina sem bateria
  "para testar" — ele sairia limpo sem fazer nada, e é esse o comportamento certo.
- **Nunca versione `.toml` nenhum do RustDesk, nem a pasta `peers/`** — carregam hash de senha,
  salt e chaves do dispositivo, e o nome de cada arquivo em `peers/` é um ID. O `.gitignore`
  cobre `*.toml` inteiro; não os force com `git add -f`.
- **Nunca imprima linha de comando de processo sem redigir** `--password` /
  `--set-unlock-pin`. `Test-RustDeskSetup.ps1` já faz isso; mantenha se mexer ali.
- Antes de commitar, confira que nenhum `.toml`, `.bak` ou `.log` entrou: eles são
  ignorados, mas `git add -f` ou um caminho novo furam a regra.
- **Configuração pessoal vai nos `*-custom.psd1`** (`custom`, `local-custom`,
  `version-custom`, `herdr-custom`, `power-custom`), que têm precedência e são ignorados
  pelo git. Não edite os defaults para preferência local.
- **`config/default.psd1` e `config/local.psd1` não são intercambiáveis.** O RustDesk lê
  `RustDesk2.toml` por `Config` e `RustDesk_local.toml` por `LocalConfig`; chave no arquivo
  errado é **ignorada em silêncio**, sem erro. `enable-check-update` só vale no
  `RustDesk_local.toml`, `allow-auto-update` só no `RustDesk2.toml`. O `RustDesk.toml` é
  id, senha e chaves: não tem `[options]`. Confira no código do
  RustDesk antes de mover uma chave de um para o outro.
- **Confira também se o cliente oficial lê a chave.** `allow-logon-screen-password` saiu do
  `default.psd1` porque só vale em cliente personalizado (`get_builtin_option`); não a ponha de
  volta. Quem libera a tela bloqueada é `approve-mode = 'password'` com a senha permanente. E as
  `enable-*-punch` do `local.psd1` só agem na máquina que **conecta**, não no host.
- **A versão do RustDesk é fixada** em `config/version.psd1`, com SHA-256 e assinatura
  conferidos antes de executar o instalador. Ao subir a versão, troque `Version` **e**
  `Sha256` — hash desatualizado faz o instalador abortar, que é o comportamento certo.
  `-Install` **não atualiza** um RustDesk já instalado, só avisa da divergência. Para
  atualizar, use o `.exe` oficial com `--update`, que mantém ID e senha (passo a passo no README);
  não mande desinstalar. O CI
  avisa (`::warning`, sem falhar) quando o pin fica atrás da última estável; falha de rede
  ou rate limit na API do GitHub também só avisam. Não transforme esse passo em `exit 1`.
- Testes: `.\tests\RustDeskToml.Tests.ps1` (usa arquivos temporários, não toca em
  instalação real), `.\tests\Test-Syntax.ps1` (parser em todos os `.ps1` +
  checagem de ASCII) e `.\tests\Power.Harness.ps1` (executa os scripts de energia
  contra um `powercfg` falso, numa cópia em `%TEMP%`). O CI
  (`.github/workflows/ci.yml`) roda os três a cada PR e push na `main`, mais um guarda
  contra `.toml`/`.bak`/`.log` versionados e o aviso de pin desatualizado. Rode-os antes
  de commitar: falhar no CI custa um ciclo a mais.
- **O harness é o que pega erro de execução.** Os outros dois são estáticos e aprovaram
  um cast que matava o daemon na partida. Ao mexer no daemon, no `Set-PowerConfig.ps1`
  ou nos triggers, rode `Power.Harness.ps1` — e prefira estendê-lo a confiar no parser.

## Armadilhas que já custaram tempo

Estão quase todas documentadas em detalhe no README (seção *Armadilhas conhecidas*). As que mais
afetam quem edita este repo:

- **Script que o SYSTEM executa mora em `%ProgramFiles%\setup-rustdesk`**, com os logs. Não volte
  para `ProgramData\RustDesk`: usuário comum pode criar a pasta antes e trocar o script. A ACL é
  a herdada de `Program Files`; não há código de ACL.
- **O watchdog (SYSTEM) só edita a config do serviço.** Nunca o faça ler nem gravar no `%APPDATA%`
  do usuário. `stop-service = 'Y'` lá é só apontado pela verificação.
- **`stop-service = 'Y'` se corrige com o serviço parado**, pelo SCM, respeitando a guarda de
  sessão ativa, e a config é conferida antes de subir o serviço. O RustDesk lê a opção da memória.
- **O `rustdesk.exe` vem de `Program Files` ou do `ImagePath` do serviço, nunca do PATH.** Ele é
  executado elevado e como SYSTEM.
- **No `-All` elevado o servidor do Herdr sobe pela tarefa `HerdrServer`**, não por
  `Start-Process`: desde a 0.9.4 um servidor elevado recusa clientes comuns.

- **Gravar `.toml` com `Set-Content -Encoding UTF8` adiciona BOM.** O formato nativo é
  UTF-8 **sem** BOM com LF. Use sempre `lib/RustDeskToml.psm1`, nunca `Set-Content` direto.
- **O serviço do RustDesk não recarrega a config sozinho** e pode regravar por cima ao
  sair. Edite com ele parado, via `Stop-RustDeskClean` (que passa pelo SCM — `Stop-Process`
  dispara as recovery actions e ele volta em 5s).
- **Ler `.toml` com `Get-Content` sem `-Encoding` corrompe acento ao regravar.** No PowerShell
  5.1 ele lê ANSI. O que grava lê por `Read-TomlLines`, em `lib/RustDeskToml.psm1`.
- **`$WhatIfPreference` não atravessa fronteira de módulo.** Ao chamar `Set-TomlOption`,
  `Set-TomlSectionValue` ou `Set-TomlTopLevelValue` de `lib/`, repasse
  `-WhatIf:$WhatIfPreference` **explicitamente** —
  sem isso o `-WhatIf` imprime simulação e grava no disco. Efeito colateral fora do módulo
  (parar/subir serviço) precisa de guarda própria. Coberto por teste de regressão.
- **`IsInRole('Administrator')` com string falha em Windows pt-BR.** Use `Test-Elevated`.
- **Parar/iniciar o serviço pela UI do RustDesk recria o serviço** (`sc delete` + `sc create`)
  e perde as recovery actions; o watchdog reaplica. `stop-service` **ausente** equivale a
  `'N'` — é como o próprio RustDesk grava ao religar. Não exija `'N'` literal.
- **Checar `sc.exe qfailure` por `5000` solto casa `15000`.** Use `(?<!\d)5000(?!\d)`; as
  recovery actions estão duplicadas no watchdog (template isolado) e um teste as mantém iguais.
- **`Profile` de regra de firewall `Any` vale `0`, não `7`.** Tratar `0` como "nenhum perfil"
  reprova justamente a regra que o instalador do RustDesk cria. A cobertura está em
  `Get-RustDeskFirewallCoverage` e duplicada no watchdog; o harness roda os mesmos casos nas duas.
- **`Get-ScheduledTask` sem elevação devolve vazio** para tarefas de SYSTEM em vez de negar
  acesso — falso negativo silencioso. Tarefas do próprio usuário (como `HerdrServer`) são
  consultáveis sem elevação.
- **`powershell.exe` filho de `pwsh` 7 não carrega `Expand-Archive`, `Get-FileHash` nem
  `Get-AuthenticodeSignature`** — herda o `PSModulePath` do 7. Para rodar um `.ps1` de
  terceiro use `Start-WindowsPowerShellFile` (lib), nunca `Start-Process powershell.exe`
  direto. Há teste que reprova quem voltar.
- **O launcher do Herdr resolve o binário a cada logon.** Não volte a gravar nele o caminho
  que `Get-HerdrPaths` devolve na hora: a pasta é versionada e o autostart passa a subir o
  servidor antigo depois de um `herdr update`. O marcador `launcher-herdr: resolve-na-hora`
  é o que a verificação procura.
- **Nunca pare o `herdr server` para testar** se a sessão do agente roda dentro de um pane
  do Herdr (`HERDR_ENV=1`): o agente morre junto.
- **O Herdr app se atualiza sozinho.** Não há pin nem opção para desligar; a defesa é a
  assinatura (`Test-HerdrAppSignature`), conferida na instalação e a cada verificação.
- **O Herdr recarrega sem reiniciar** (`herdr server reload-config`), diferente do RustDesk.
- **Privacy mode é pedido pelo cliente, não pelo host.** Não existe opção de host que o ligue:
  `enable-privacy-mode` é só permissão. O padrão do projeto é `Setup.ps1 -Privacy`
  (`Enable-PrivacyMode.ps1`, sem `-PeerId`), que roda na máquina que **controla** e grava
  `RustDesk_default.toml` **e** os `peers\<id>.toml`. Só o padrão não basta: toda sessão grava
  `privacy_mode` no peer, e chave presente ignora o padrão. Só `privacy_mode = true` também não
  basta: sem `privacy-mode-impl-key` o cliente salva `_mag` e a barra deixa de desligar o modo num
  host com Mode 1 e Mode 2. A chave é `privacy_mode` com underscore; o `privacy-mode` com hífen da
  documentação do RustDesk é ignorado em silêncio.
- **Qualquer recusa do privacy mode grava `privacy_mode = false` no peer**, e fica assim até rodar
  `-Privacy` de novo. A guarda de sessão aberta só vê sessão por linha de comando; as abertas pela
  UI vivem no processo principal. Com o modo ligado o host bloqueia teclado e mouse físicos e
  recusa outra sessão de área de trabalho. Não confunda `Change permission privacy_mode` do log do
  host (interruptor do painel) com o modo ligado.
- **`powercfg /setacvalueindex` não vale nada sem `powercfg /setactive` depois.** O valor
  entra no esquema e o sistema segue no antigo, sem erro nenhum.
- **Os rótulos do `powercfg` são traduzidos.** Nunca case contra `Setting Index`; localize os
  índices pelo formato `0x00000000` (as duas últimas ocorrências são AC e DC). Há teste que
  reprova quem voltar a casar por rótulo.
- **`SetThreadExecutionState` é por thread.** O daemon tem que manter o laço na thread
  principal; um `Start-Job` perderia o bloqueio em silêncio.
- **O RustDesk também segura a máquina acordada** em toda sessão autenticada, inclusive só de
  Terminal (`keep-awake-during-incoming-sessions`, ligada por padrão). O limiar de 15% da
  `RustDeskAwake` solta só o bloqueio do daemon, não o dele. Não prometa que a máquina suspende
  abaixo do limiar.
- **`[uint32]0x80000000` estoura.** O literal hex vira `Int32` negativo e o cast falha em
  tempo de execução — o daemon morria na partida e nenhum teste estático via. Use
  `[Convert]::ToUInt32('80000000', 16)`. Há teste de regressão; não o remova.
- **`$array -notmatch 'x'` não testa "nenhum casa"** — devolve os que não casam, e lista
  não-vazia é *truthy*. Conte os que casam. Já produziu falso positivo que escondeu um bug.
- **`powercfg /q` omite settings ocultos.** Em notebook com Modern Standby a tampa e a
  conectividade em espera vêm ocultas; leia sempre com `/qh`. Há teste estático e caso no
  harness.
- **Em Modern Standby, acordar é `Kernel-Power 507`**, não `Power-Troubleshooter 1` nem
  `Kernel-Power 107`. O trigger de resume e o "último resume" (lib **e** cópia do watchdog)
  consideram os três e usam o mais recente.
- **Nenhum cmdlet controla o "permitir que o computador desligue este dispositivo".**
  `Disable-NetAdapterPowerManagement` não mexe nele, desliga o WoL e reinicia o Wi-Fi. O
  passo do adaptador é somente leitura; não volte a gravar ali sem testar num notebook.
- **A guarda do IPv6 no watchdog é "uma vez por época", não por boot.** Época = boot + último
  resume. Com Fast Startup ligado o `LastBootUpTime` nem avança ao desligar e ligar.
- **Tarefa de longa duração: julgue pelo `State`, nunca por `LastTaskResult -eq 267009`.** O
  `267009` só fica enquanto o último pedido de execução foi o que está rodando. A
  `RustDeskAwake` é `IgnoreNew`: um `Start` com o daemon vivo é recusado e regrava o campo com
  `2147946720` (`0x800710E0`), com a tarefa `Running`. Há caso no harness.
- **Repetição pendurada no trigger de boot só começa no boot seguinte.** Reinstalar o watchdog
  deixava a máquina sem passada periódica até reiniciar, sem erro (`NextRunTime` vazio). Ela fica
  num trigger de horário (`-Once` com `-RepetitionInterval`); há teste nos dois arquivos.
- **`Register-ScheduledTask -Force` não reinicia a instância viva**, e `Unregister` não a
  mata. Para trocar o código do daemon: `Stop-ScheduledTask`, esperar sair de `Running`, e só
  então registrar e iniciar (`Stop-AwakeDaemon`, em `Install-AwakeGuard.ps1`). Sem isso o
  processo antigo segue com o código antigo e o `Start` novo é recusado, sem erro. Há caso no
  harness; não tire o `Stop`.
- **`powercfg /a` lista também os estados indisponíveis.** `-match 'S0'` na saída inteira dá
  Modern Standby num notebook S3. Use `Test-ModernStandbyAvailable` (lib), que olha só o
  primeiro bloco.
- **`powercfg /requests` e `Get-NetAdapterPowerManagement` exigem elevação** e, sem ela,
  devolvem erro ou vazio em vez de negar. E `/requests` lista bloqueio de qualquer origem: o
  do daemon é a linha `[PROCESS] ...\powershell.exe`, não "alguma linha em `SYSTEM:`".

## O que está em aberto

`BACKLOG.md` lista o que ficou por validar. Leia antes de propor trabalho novo — em especial o
item **13**: as mudanças de 2026-12-22 (pasta dos scripts de SYSTEM, watchdog, busca do
executável, `.msi`, `-Configure`, senha) passaram no Sandbox, e o item lista o que só uma máquina
real responde. Do item 1 resta só a **instalação do Herdr** numa máquina zerada.

O item **0** é o suporte a notebook (energia, tampa, daemon, triggers). Em 2026-11-12 ele foi
conferido num notebook S3 real — o `powercfg` gravando, o bloqueio do daemon em
`powercfg /requests`, o trigger de resume —, e a rodada achou cinco defeitos que o harness
aprovava. **Segue sem prova** o que exige tampa fechada, suspensão ou bateria descarregando, e
o trigger de rede; o item lista o passo a passo de cada um. Peça esses testes antes de
construir por cima.

O item **14** é o macOS: a instalação real passou nos runners do GitHub, Intel e Apple Silicon.
Num Mac Intel de uso real, a conexão remota e a tampa fechada na tomada também passaram. **Segue sem
prova** conectar com a tela já bloqueada, a tela de login, o reinício e a tampa na bateria.

Suporte a Linux: `docs/linux.md`. O Herdr está automatizado e validado; o RustDesk é
documentação, não código.

## macOS

Um comando: `./scripts/macos/setup-macos.sh --all --password`. Sem parâmetros só verifica.
Documentação em `docs/macos.md`. Ao mexer:

- **Bash 3.2 e só o que vem no macOS.** Sem Homebrew, `jq`, `timeout` ou Command Line Tools.
- **Root só por `root-helper.sh`**, com lista fechada de passos. Segredo vai pela entrada padrão,
  nunca por argumento de `root_step`. Comando pelo nome, nunca por caminho absoluto: o `PATH` é
  fixo, e é assim que os testes os trocam por falsos.
- **Nunca execute `Contents/MacOS/service` com outro argumento** além de `--write-plists`, nem
  `--help`: ele sobe o serviço.
- **O CLI do RustDesk sai com 0 mesmo quando falha.** Confira pelo efeito, nos arquivos. Senha só
  vale com `Done!`, e senha vazia **apaga** a que existe.
- **`pmset disablesleep` nunca fica ligado sem o `lid-guard.sh`**: ele desliga até o repouso por
  bateria baixa e por calor. Na dúvida o daemon solta.
- **Sem `comando | grep -q`**: com `pipefail` o SIGPIPE vira falso "não achou". Use `>/dev/null`.
- **Conceder permissão derruba o servidor do RustDesk.** O macOS o encerra com código 0, e o
  `KeepAlive` do plist oficial só religa em falha. O `--install` o troca por `true`; não tire. O
  "Iniciar serviço" do RustDesk regrava o original, e a verificação avisa. O `kickstart -k` do
  `--permissions` continua preciso: processo antigo não enxerga a permissão nova.
- **O arquivo do socket não prova servidor no ar**: ele sobrevive ao processo, e a janela pode estar
  atendendo. Use `job_serving`, que confere o dono.
- **Permissão do macOS nunca vira `[PASS]`**: não há como conferir. Use `unknown`.
- Testes: `/bin/bash tests/macos/run.sh`. Comando que altera o sistema tem que nascer falso em
  `sandbox()`, no `lib.sh`. Ao mexer em instalação, serviço, energia ou `--undo`, dispare também o
  `real.sh`, que instala de verdade: `gh workflow run ci.yml --ref <branch>`.

## Limites reais

- A rolagem no **Terminal embutido do RustDesk** não é configurável — é um widget
  `xterm.dart` com ring buffer no cliente. Para ler o histórico de um agente use
  `scripts\Show-AgentTranscript.ps1`. Não sugira mexer em config do RustDesk ou do Herdr
  para "consertar" isso.
- **O som do Herdr no Windows foi corrigido na 0.8.0**, mas a correção não foi testada aqui.
  `[ui.sound] enabled = $false` segue até alguém ouvir o som numa máquina Windows — não mude o
  padrão antes disso.
- Nenhuma verificação cobre conectar de outra máquina com a tela bloqueada. Peça o teste
  manual (`Win+L` + conectar de outro dispositivo).
- **O passo de energia só foi conferido sem suspender.** A máquina de referência é desktop, e
  o notebook S3 de 2026-11-12 ficou na tomada. Fechar a tampa, o daemon segurando uma
  suspensão real, o limiar com a bateria caindo e o trigger de rede disparando são testes
  manuais pendentes — ver item 0 do `BACKLOG.md`. Não os simule: suspender ou fechar a tampa
  derruba a sessão de quem está pedindo.

## Idioma

Código, comentários e mensagens de saída **sem acentos** (ASCII) — os scripts rodam em
consoles com code page variável. O `README.md` e este arquivo usam pt-BR acentuado normal.

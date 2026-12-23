# macOS

RustDesk + Herdr num Mac, Intel ou Apple Silicon, com um comando. Sem Homebrew e sem nada além do
que já vem no sistema.

Leia o [README](../README.md) para o *porquê* de cada opção: ele vale para os dois sistemas. Aqui
está só o que difere.

## Comece aqui

No Terminal do Mac que você quer acessar, com a **sua** conta logada na tela:

```bash
git clone https://github.com/Phenrique-DataDev/setup-rustdesk.git
cd setup-rustdesk
./scripts/macos/setup-macos.sh                    # só verifica: não altera nada, não pede sudo
./scripts/macos/setup-macos.sh --all --dry-run    # mostra o que faria
./scripts/macos/setup-macos.sh --all --password   # faz tudo
```

O último pergunta a senha permanente do RustDesk (sem eco, mínimo de 8 caracteres) e, no primeiro
passo que precisa, a senha de administrador do Mac. Rode **sem** `sudo` na frente.

Sobra uma parte que só você pode fazer, porque o macOS não deixa nenhum script conceder:
**Gravação de Tela** e **Acessibilidade** para o RustDesk. O script abre os dois
painéis, espera você ligar as chaves e religa o RustDesk para elas valerem.

## O que foi testado

| Parte | Estado em 2026-12-23 |
|---|---|
| Lógica dos scripts | testes automáticos num Mac Intel, macOS 26.7, com raiz e comandos falsos |
| `.dmg` do RustDesk 1.5.5, Intel e Apple Silicon | baixados; hash, assinatura e notarização conferidos |
| Instalação real, segunda rodada, serviço religado e `--undo` | executados em runners do GitHub, Intel e Apple Silicon, macOS 26.7 |
| Instalação num Mac de uso real (Intel, gerenciado por MDM) | executada: verificação sem `[FALHA]`, permissões aceitas |
| Conexão de outro aparelho, com privacy mode | executada: sessão aberta e tela física apagada. Imagem, teclado e mouse, pelo relato de quem testou |
| Tampa fechada na tomada, com sessão aberta | executada: a sessão seguiu e o Mac não dormiu |
| Conectar com a tela **já bloqueada**, tela de login, reinício, tampa na bateria | **sem prova** |

A lista do que falta provar está no item 14 do [BACKLOG](../BACKLOG.md).

## Opções

| Opção | O que faz | sudo |
|---|---|---|
| *(nenhuma)* ou `--check` | verifica e termina com código 1 se houver `[FALHA]` | não |
| `--all` | instalação, configuração, energia, Herdr, privacy mode e permissões | sim |
| `--install` | baixa o `.dmg` fixado, confere hash, assinatura e notarização, instala e sobe o serviço | sim |
| `--configure` | aplica as opções do RustDesk | sim |
| `--password` | pergunta a senha permanente e grava | sim |
| `--password-stdin` | lê a senha da entrada padrão | sim |
| `--power` | repouso na tomada e tampa fechada | sim |
| `--herdr` | instala o Herdr, cria a config se não existir e sobe o servidor no login | não |
| `--privacy` | liga o privacy mode nas conexões que **partem** deste Mac | não |
| `--permissions` | abre os painéis das permissões, espera e religa o RustDesk | não |
| `--network` | diagnóstico de rede, só leitura | não |
| `--skip-herdr`, `--skip-power`, `--skip-privacy` | tiram o passo do `--all` | |
| `--dry-run` | mostra o que faria | não |
| `--undo` | desfaz | sim |

Rodar de novo é seguro: cada passo confere antes e só muda o que está diferente.

Preferência local vai em `config/macos/<nome>-custom.conf`, que o git ignora. Ele **substitui** o
arquivo `<nome>.conf` inteiro, então comece por uma cópia.

## O mapa Windows → macOS

| | Windows | macOS |
|---|---|---|
| Serviço | serviço `rustdesk` | LaunchDaemon `com.carriez.RustDesk_service` (root) |
| Quem atende a conexão | processo da sessão | LaunchAgent `com.carriez.RustDesk_server`, na sessão e na tela de login |
| Config do usuário | `%APPDATA%\RustDesk\config` | `~/Library/Preferences/com.carriez.RustDesk` |
| Config do serviço | perfil do `LocalService` | `/var/root/Library/Preferences/com.carriez.RustDesk` |
| Watchdog | tarefa agendada | o próprio `launchd`: o `--install` o ajusta para religar também quando o RustDesk sai sem erro |
| Servidor do Herdr | tarefa `HerdrServer` | LaunchAgent `com.setup-rustdesk.herdr` |
| Tampa fechada | plano de energia + daemon | LaunchDaemon `com.setup-rustdesk.lid-guard` |

As duas configs do RustDesk **se sincronizam** no macOS: a do root vence quando o servidor da
sessão sobe, e daí em diante vale a da sessão. Por isso o script usa a linha de comando oficial, com
o servidor no ar, e confere os dois arquivos depois. O `RustDesk_local.toml` fica fora da
sincronia.

## O que acontece em cada situação

| Situação | RustDesk | Herdr |
|---|---|---|
| Tela bloqueada (`Ctrl+Cmd+Q`) | deve aceitar conexão | continua |
| Logout | deve atender pela tela de login | **encerra**, com o que roda nos panes |
| Reinício, FileVault desligado | deve subir na tela de login | sobe quando você entrar |
| Reinício, FileVault **ligado** | **só sobe depois que alguém digita a senha no próprio Mac** | idem |
| Tampa fechada, na tomada | continua acordado | continua |
| Tampa fechada, na bateria | acordado só com sessão do RustDesk aberta e carga acima de 15% | idem |
| Tampa aberta, na bateria, sem sessão | dorme como sempre e fica inacessível | dorme |

"Deve" é o que o código do RustDesk indica, e ainda não foi testado aqui.

## Três avisos

- **Terminal na tela de login.** Sem ninguém logado, o Terminal do RustDesk deve abrir um shell de
  **root** só com a senha permanente. Use uma senha forte. Para desligar, ponha
  `enable-terminal=N` no `default-custom.conf`.
- **Áudio em Mac Intel é o microfone.** O RustDesk transmite a entrada de áudio padrão. Para
  desligar, `enable-audio=N`, ou negue o Microfone ao RustDesk.
- **Senha na lista de processos.** O RustDesk só a aceita como argumento, então ela aparece no `ps`
  por um instante. O script nunca a grava em arquivo nem em log.

## O servidor sempre no ar

O RustDesk instala o serviço da sessão para voltar só depois de uma falha. Ao conceder a Gravação de
Tela, o macOS o encerra **sem** erro, e o Mac fica inacessível. O `--install` troca essa regra
(`KeepAlive`) para o macOS religá-lo sempre, sem processo extra nem custo de bateria.

- "Parar serviço" no RustDesk continua valendo: nada o desfaz sozinho.
- "Iniciar serviço" e a atualização pelo RustDesk gravam a regra antiga de volta. A verificação avisa,
  e `--install` corrige.
- Troca de rede e volta do repouso não precisam disso: o RustDesk se registra de novo sozinho.

Testado numa instalação real, em runners Intel e Apple Silicon: encerrado sem erro, ele volta em 1
segundo. Falta ver um logout e a concessão da permissão num Mac de uso real.

## Conexão mais rápida

Pelo ID, a abertura depende do servidor público. Em 2026-12-23, perto de metade das conexões novas à
porta 21116 dele passou de 1 segundo, e a porta vizinha, na mesma máquina, nenhuma. Não há ajuste
deste lado para isso.

Na mesma rede, digite o IP do Mac no lugar do ID: o servidor sai do caminho. No lugar do IP pode
valer `<nome>.local:21118`, com a porta, que não muda quando o roteador troca o IP. O nome sai de
`scutil --get LocalHostName`. Isso não foi testado, e nem todo aparelho resolve `.local`. O cartão da
lista de descobertos conecta pelo ID, então não encurta nada.

**Por IP ou nome, a sessão vai sem cifra** e sem conferir a identidade do Mac, inclusive o que você
digita no Terminal. Use só em rede de confiança; fora dela, conecte pelo ID.

Durante a sessão, quem escolhe é o aparelho que conecta:

- **Codec: deixe em Automático.** No Mac só o H.265 usa a placa de vídeo. Forçar VP8, VP9 ou AV1 faz o
  Mac codificar pelo processador.
- **Boa qualidade de imagem** quase dobra a taxa: de 3,1 para 5,6 Mbps em 2560x1600, pela conta do
  código. Vale na rede local; pela internet, pesa.
- Mais de 30 quadros por segundo só em *Personalizada* e com conexão direta.
- Tirar o papel de parede durante a sessão não existe no macOS.

## Tampa fechada

O macOS não tem um ajuste para isso por fonte de energia. O único caminho é o
`pmset disablesleep`, que não é documentado e desliga **todo** repouso, inclusive o de bateria baixa
e o de calor. Por isso ele não fica ligado direto: um pequeno serviço reavalia a cada 15 segundos.

Ele solta o Mac para dormir quando:

- não há sessão do RustDesk e o Mac está na bateria;
- a bateria está em 15% ou menos, fora da tomada;
- está na tomada com 3% ou menos e sem carregar, o caso do carregador fraco;
- o sistema avisa de superaquecimento;
- qualquer leitura falha.

Duas consequências:

- Enquanto ele segura o Mac, **Repouso** no menu Apple não faz nada.
- Com a tampa **aberta**, os 15% não valem: o próprio RustDesk impede o repouso durante a sessão, e
  uma sessão esquecida pode esgotar a bateria.

Nada aqui reduz o desempenho nem muda os tempos da bateria. Ajustes em `config/macos/power.conf`.

## Herdr

- Um `config.toml` que já existe é preservado; o script só lista o que falta.
- O servidor em uso nunca é parado nem reiniciado, porque os panes morreriam junto.
- Se havia um servidor aberto por fora e ele parar, o agente só sobe outro no próximo login ou com
  `--herdr`.
- `pane_history` grava em disco o que aparece nos panes, senhas inclusive. Para desligar, ponha
  `false` no `config.toml`.
- O binário do Herdr não tem assinatura de desenvolvedor. O script mostra o SHA-256 do instalador
  que executou.

## Desfazer

```bash
./scripts/macos/setup-macos.sh --undo            # mantém ID, senha e configs do RustDesk
./scripts/macos/setup-macos.sh --undo --purge    # apaga também isso; pede confirmação digitada
```

- Se o RustDesk já existia antes do script, ele fica.
- O repouso na tomada volta ao valor anterior, a não ser que você o tenha mudado depois.
- O programa Herdr e o `config.toml` ficam; sai só o início no login.
- O privacy mode não volta sozinho: os originais estão em `.bak`, ao lado de cada arquivo.
- As permissões do macOS continuam na lista. Para tirá-las: `tccutil reset All com.carriez.rustdesk`.

Com uma sessão remota aberta ele se recusa a remover o RustDesk, antes de desfazer qualquer coisa.

## Se algo deu errado

| Sintoma | O que fazer |
|---|---|
| O outro lado conecta e vê tela preta ou só o papel de parede | Falta **Gravação de Tela** |
| Funcionava e parou depois de mexer nas permissões | O macOS encerra o RustDesk ao conceder. Rode `--install`, que o faz voltar sozinho, e `--permissions` ou `launchctl kickstart -k gui/$(id -u)/com.carriez.RustDesk_server` |
| A tela do próprio Mac fica preta durante a sessão | É o [privacy mode](../README.md#privacy-mode-ligado-por-padrão), pedido por quem conecta. Desligue na barra da sessão |
| Conecta, mas para na caixa de senha a cada vez | Marque *Lembrar senha* no aparelho que conecta. Só em aparelho seu e com bloqueio de tela: quem o tiver desbloqueado entra no Mac, Terminal incluído |
| Pelo ID, abre rápido numa hora e devagar em outra | Rode `--network`. Se o servidor público estiver lento, veja [Conexão mais rápida](#conexão-mais-rápida) |
| `encode fail ... times: 1` no log | Normal no início do vídeo: custa cerca de um quadro |
| Vê a tela, mas mouse e teclado não respondem | Falta **Acessibilidade** |
| `servico ausente` ou `stop-service=Y` | Alguém usou "Parar serviço" no RustDesk. `--install --configure` religa |
| O serviço não sobe | Ajustes > Geral > Itens de Início: permita o RustDesk. Em Mac de empresa a política pode bloquear |
| `RustDesk_local.toml nao foi alterado` | Feche o RustDesk (`Cmd+Q`), sem sessão aberta, e rode `--configure` de novo |
| `rode na conta que esta logada na tela` | O passo precisa da conta que está na tela, não de outra por SSH |

## Testes

```bash
/bin/bash tests/macos/run.sh          # todos
/bin/bash tests/macos/run.sh power    # só um
```

Usam uma raiz falsa e comandos de sistema falsos: não tocam em instalação real nem pedem sudo. O CI
os roda num runner Intel e num Apple Silicon.

`tests/macos/real.sh` é o contrário: instala, confere e desfaz de verdade. Só aceita rodar no GitHub
Actions, disparado à mão (Actions > CI > *Run workflow*).

# Linux — suporte inicial

Este repositório nasceu para Windows e é lá que está validado de ponta a ponta. Este
documento é o **suporte inicial** para Linux: o que muda, o que já está automatizado e o
que ainda é manual.

Leia antes a seção correspondente do [README](../README.md) — o *porquê* de cada opção é o
mesmo nos dois sistemas. Aqui está só o que difere.

## O que está pronto, e o quanto foi testado

| Parte | Estado | Como foi verificado |
|---|---|---|
| **Herdr**: instalação, config, autostart | automatizado por `scripts/linux/setup-herdr.sh` | **executado** em Ubuntu 26.04 (WSL2, systemd), Herdr 0.8.0 |
| **RustDesk**: instalação, serviço, configs | **manual** — passos abaixo | **não executado**; vem da documentação oficial e do código-fonte |

Essa diferença é deliberada e vale registrar: o que está no script foi rodado; o que está
em prosa foi lido. Não trate as duas metades com a mesma confiança.

---

## O mapa Windows → Linux

| | Windows | Linux |
|---|---|---|
| Serviço RustDesk | serviço `rustdesk` (LocalService) | unit `rustdesk.service`, `User=root` |
| Config do serviço | `ServiceProfiles\LocalService\…\RustDesk2.toml` | `/root/.config/rustdesk/RustDesk2.toml` |
| Config do usuário | `%APPDATA%\RustDesk\config\RustDesk2.toml` | `~/.config/rustdesk/RustDesk2.toml` |
| Config do Herdr | `%APPDATA%\herdr\config.toml` | `~/.config/herdr/config.toml` |
| Autostart do Herdr | tarefa agendada `HerdrServer` | systemd **user unit** `herdr-server.service` |
| Acesso sem sessão | limitado — Terminal exige sessão de console | exige `loginctl enable-linger` (Herdr) e captura DRM ou X11 (RustDesk) |

**As duas configs do RustDesk existem no Linux também, mas aqui elas se sincronizam** — ao
contrário do Windows. O processo `--server` da sua sessão, ao subir, importa `RustDesk.toml` e
`RustDesk2.toml` do `root` por cima dos seus (se os do `root` não estiverem vazios) e depois
manda de volta o que mudar na sua sessão
([`sync_and_watch_config_dir`](https://github.com/rustdesk/rustdesk/blob/1.5.5/src/server.rs#L869-L975)).
Na prática, com o serviço parado, **o arquivo do `root` é o que vale**: uma edição só no do
usuário some na subida.

O `RustDesk_local.toml` fica **fora** dessa sincronia. É nele que vão as chaves de
`config/local.psd1`, em `~/.config/rustdesk/RustDesk_local.toml`.

---

## Herdr no Linux (automatizado)

```bash
./scripts/linux/setup-herdr.sh          # instala, configura e habilita o autostart
./scripts/linux/setup-herdr.sh --check  # só relata o estado, não altera nada
```

Não precisa de root. O script instala pelo `herdr.dev/install.sh` (baixando para arquivo e
registrando o SHA-256 antes de executar, como no lado Windows), escreve o `config.toml`
**só se ele não existir**, e cria a user unit.

Duas diferenças em relação ao Windows que vale saber:

- **O canal estável é o mesmo.** O Herdr publica a versão estável para Linux, macOS e Windows;
  uma instalação antiga do Windows pode ter ficado no canal *preview*
  (`herdr channel set stable` troca).
- **O som fica ligado.** O defeito do player descrito no README era só do Windows. No Linux não
  há motivo para `[ui.sound] enabled = false`, e por isso o script **não** escreve essa chave —
  ao contrário do `config/herdr.psd1`.

O `config.toml` gerado liga `pane_history`, que **grava em disco o que aparece nos panes**,
segredos inclusive. Se isso incomoda, troque para `false`; o README explica em
[Configuração recomendada](../README.md#configuração-recomendada).

### O passo que exige root: `linger`

```bash
sudo loginctl enable-linger "$USER"
```

Sem isso, o systemd encerra os serviços do usuário quando a última sessão dele fecha — e o
servidor Herdr morre junto, levando o trabalho. É o equivalente exato do problema que no
Windows aparece como `No active console user logged on`.

O script detecta e avisa, mas não executa: pedir root é decisão sua.

---

## RustDesk no Linux (manual)

> Nada nesta seção foi executado. Os caminhos e o unit vêm da documentação oficial e do
> repositório do RustDesk (`res/rustdesk.service`, `res/DEBIAN/postrm`).

### Instalar

```bash
# baixe o .deb da release oficial: https://github.com/rustdesk/rustdesk/releases
sudo apt install -fy ./rustdesk-<versao>-x86_64.deb
sudo systemctl enable --now rustdesk
systemctl status rustdesk
```

Há também `.rpm`, AppImage e Flatpak. Os pacotes nativos são os recomendados pela
documentação oficial.

### Aplicar as opções

As mesmas chaves de `config/default.psd1` valem aqui. Com o serviço no ar e a sua sessão
aberta, a linha de comando aplica uma chave por vez:

```bash
sudo rustdesk --option approve-mode password
sudo rustdesk --option approve-mode             # sem valor, lê de volta
```

Para editar o arquivo, pare o serviço e mexa no do `root` — o da sua sessão é substituído por
ele quando o serviço sobe:

```bash
sudo systemctl stop rustdesk
sudo -e /root/.config/rustdesk/RustDesk2.toml
sudo systemctl start rustdesk
```

As chaves de `config/local.psd1` vão no `[options]` de `~/.config/rustdesk/RustDesk_local.toml`.

Mantenha o formato nativo: **UTF-8 sem BOM, quebras LF**, valores entre aspas simples na
seção `[options]`. É a mesma exigência do Windows.

A senha permanente tem o mesmo caminho de CLI, e exige root:

```bash
sudo rustdesk --password '<senha>'
```

Com a mesma ressalva do Windows: o argumento fica visível na lista de processos enquanto
roda. Definir pela interface não expõe nada.

### A armadilha que substitui a "tela bloqueada"

No Windows o problema é o Terminal sem sessão de console. **No Linux o problema é o
Wayland.**

- **Tela de logon com Wayland exige a captura DRM**, que existe desde a 1.5.4 e vem desligada.
  Ligue em *Settings → General → Use DRM screen capture*, ou com
  `sudo rustdesk --option allow-drm-capture Y`. Exige o pacote nativo com o serviço rodando e
  pode não funcionar em todo hardware
  ([documentação oficial](https://rustdesk.com/docs/en/client/linux/)).
- **Sem ela, a tela de logon só é alcançável em X11.** Onde o GDM ainda oferece Xorg (Ubuntu
  24.04 LTS, por exemplo), descomente `WaylandEnable=false` em `/etc/gdm3/custom.conf` (ou
  `/etc/gdm/custom.conf`, conforme a distro) e reinicie.
- **GNOME 50 e KDE Plasma 6.8 em diante não têm mais sessão X11.** Ali a captura DRM é o único
  caminho, e `WaylandEnable=false` não ajuda.
- O **modo headless** do RustDesk no Linux requer um ambiente gráfico instalado, servidor
  Xorg e GDM — não é "sem gráfico nenhum".
- O que libera a senha na tela de logon é `approve-mode = 'password'` com a senha permanente.
  `allow-logon-screen-password` não tem efeito no cliente oficial.

Em SELinux (Fedora, RHEL), erros `avc: denied` pedem ajuste de política — a documentação
oficial do RustDesk cobre o caso.

---

## O que falta para o Linux ficar no nível do Windows

Registrado como trabalho conhecido, não como promessa:

- Um `setup.sh` equivalente ao `Setup.ps1`, cobrindo o RustDesk (instalação, unit,
  as duas configs, verificação).
- Watchdog: a [unit oficial](https://github.com/rustdesk/rustdesk/blob/1.5.5/res/rustdesk.service)
  **não tem `Restart=`**, então uma queda do serviço deixa a máquina inacessível até alguém o
  iniciar. Dá para cobrir isso com um drop-in (`sudo systemctl edit rustdesk`):

  ```ini
  [Service]
  Restart=on-failure
  RestartSec=5
  ```

  Falta ainda o equivalente da vigilância de `stop-service = 'Y'`.
- Verificação automatizada (`Test-RustDeskSetup.ps1` não tem par aqui).
- Validação real numa máquina Linux com ambiente gráfico — o teste do Herdr rodou em WSL,
  que não tem display e portanto não exercita nada do RustDesk.

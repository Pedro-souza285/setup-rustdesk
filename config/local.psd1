<#
    Opcoes aplicadas nos DOIS RustDesk_local.toml (usuario e servico).

    ATENCAO - este arquivo NAO e o default.psd1. O RustDesk tem duas configs de
    nomes quase iguais e semanticas diferentes:

        RustDesk2.toml  ->  Config       ->  config/default.psd1
        RustDesk_local.toml  ->  LocalConfig  ->  este arquivo

    Uma opcao lida por LocalConfig nao tem efeito nenhum se for escrita no
    RustDesk2.toml, e vice-versa - e nao ha erro, ela simplesmente e ignorada.
    Antes de mover uma chave de um arquivo para o outro, confira no codigo do
    RustDesk qual das duas a le.

    O RustDesk.toml (sem sufixo) NAO e nenhuma das duas: guarda id, hash de
    senha, salt e as chaves do dispositivo, e nao tem [options].

    Copie para local-custom.psd1 para mudar sem tocar no repo: ele tem
    precedencia e esta no .gitignore.
#>
@{
    # Desliga a checagem de nova versao - o aviso de "ha uma atualizacao".
    # Lida por LocalConfig em src/common.rs, check_software_update().
    #
    # A chave comeca com 'enable-', e para esse prefixo o RustDesk trata
    # qualquer valor diferente de 'N' como ligado (option2bool no hbb_common).
    # Ou seja: o default e ligado, e so o 'N' explicito desliga.
    #
    # A atualizacao automatica em si e barrada por 'allow-auto-update', que
    # vive na outra config - veja config/default.psd1.
    'enable-check-update' = 'N'

    # --- caminho de rede ---------------------------------------------
    # Deixe o RustDesk tentar conexao direta antes de cair no relay. Estas
    # chaves ficam no LocalConfig (RustDesk_local.toml), nao no RustDesk2.toml.
    # So valem para QUEM CONECTA (src/client.rs): na maquina acessada nao mudam
    # nada. O 'Y' explicito pesa com servidor proprio, onde UDP e IPv6 ausentes
    # equivalem a 'N' (get_local_option, em src/common.rs).
    # TCP e UDP cobrem redes que bloqueiam um dos transportes; IPv6 evita
    # NAT quando a rede oferece um endereco global utilizavel.
    'enable-tcp-punch'    = 'Y'
    'enable-udp-punch'    = 'Y'
    'enable-ipv6-punch'   = 'Y'
}

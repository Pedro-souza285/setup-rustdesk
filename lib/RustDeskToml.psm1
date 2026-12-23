<#
.SYNOPSIS
    Leitura e escrita dos arquivos RustDesk2.toml preservando o formato nativo.

.DESCRIPTION
    O RustDesk grava seus .toml em UTF-8 SEM BOM com quebras LF. O cmdlet
    Set-Content -Encoding UTF8 do Windows PowerShell 5.1 adiciona BOM e usa
    CRLF, desviando do formato original. Este modulo evita isso.

    As funcoes sao idempotentes: rodar duas vezes com os mesmos valores nao
    altera o arquivo.
#>

Set-StrictMode -Version Latest

function Write-TomlFile {
    <#
    .SYNOPSIS
        Grava um array de linhas como UTF-8 sem BOM com quebras LF.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        # AllowEmptyString e obrigatorio: um parametro Mandatory de string
        # rejeita elementos vazios, e o .toml tem linhas em branco.
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines
    )
    $text = ($Lines -join "`n") + "`n"
    [System.IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

function Read-TomlLines {
    <#
    .SYNOPSIS
        Le as linhas de um .toml como UTF-8, com ou sem BOM.

    .DESCRIPTION
        Get-Content sem -Encoding le como ANSI no Windows PowerShell 5.1, e a
        regravacao em UTF-8 corrompia todo caractere nao ASCII - apelido ou
        nome de usuario em peers\<id>.toml, por exemplo.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    return ,[System.IO.File]::ReadAllLines($Path, (New-Object System.Text.UTF8Encoding($false)))
}

function Test-TomlBom {
    <#
    .SYNOPSIS
        Retorna $true se o arquivo comeca com BOM UTF-8.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    return ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
}

function Get-TomlOption {
    <#
    .SYNOPSIS
        Le o valor de uma chave da secao [options]. Retorna $null se ausente.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Key
    )
    if (-not (Test-Path -LiteralPath $Path)) { return $null }

    # -Encoding UTF8: sem ele o PowerShell 5.1 le ANSI e um valor com acento
    # apareceria diferente do que foi gravado.
    foreach ($line in @(Get-Content -LiteralPath $Path -Encoding UTF8)) {
        if ($line -match "^\s*$([regex]::Escape($Key))\s*=\s*(.*?)\s*$") {
            return (ConvertFrom-TomlLiteral -Literal $Matches[1])
        }
    }
    return $null
}

function ConvertFrom-TomlLiteral {
    <#
    .SYNOPSIS
        Valor de uma linha 'chave = valor', como texto e sem aspas nem escapes.
    .DESCRIPTION
        O RustDesk grava 'texto', e "texto" quando o valor tem apostrofo. O que
        nao for string (true, 123, [1, 2]) volta como esta.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Literal)

    if ($Literal -match "^'''(.*)'''$")          { return $Matches[1] }
    if ($Literal -match "^'([^']*)'\s*(?:#.*)?$") { return $Matches[1] }
    if ($Literal -notmatch '^"((?:[^"\\]|\\.)*)"\s*(?:#.*)?$') { return $Literal }

    $simples = @{ b = "`b"; t = "`t"; n = "`n"; f = "`f"; r = "`r" }
    $sb = New-Object System.Text.StringBuilder
    $ultimo = 0
    $corpo = $Matches[1]
    foreach ($m in [regex]::Matches($corpo, '\\(?:u([0-9A-Fa-f]{4})|U([0-9A-Fa-f]{8})|(.))')) {
        [void]$sb.Append($corpo, $ultimo, $m.Index - $ultimo)
        $hex = $m.Groups[1].Value + $m.Groups[2].Value
        $c   = $m.Groups[3].Value
        if ($hex)                          { [void]$sb.Append([char]::ConvertFromUtf32([Convert]::ToInt32($hex, 16))) }
        elseif ($simples.ContainsKey($c))  { [void]$sb.Append($simples[$c]) }
        else                               { [void]$sb.Append($c) }
        $ultimo = $m.Index + $m.Length
    }
    [void]$sb.Append($corpo, $ultimo, $corpo.Length - $ultimo)
    return $sb.ToString()
}

function ConvertTo-TomlOptionLiteral {
    <#
    .SYNOPSIS
        Literal de uma opcao do RustDesk: aspas simples, como ele grava.
    .DESCRIPTION
        String entre aspas simples nao tem escape no TOML: um apostrofo no valor
        ('Microfone (D'Angelo)') a encerraria no meio, e um RustDesk2.toml
        invalido e trocado inteiro pelo padrao. Nesses casos vai a forma com
        aspas duplas.
    #>
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Value)

    if ($Value -match "['\x00-\x1F\x7F]") { return (ConvertTo-TomlLiteral -Value $Value) }
    return "'$Value'"
}

function Get-TomlDisplayPath {
    # O nome de peers\<id>.toml E o ID de outra maquina, e a saida dos scripts e
    # colada em issue. Vale para as mensagens e para o que o -WhatIf imprime.
    param([Parameter(Mandatory)][string]$Path)
    return ($Path -replace '([\\/]peers[\\/])[^\\/]+(\.toml)', '$1<id>$2')
}

function Set-TomlOption {
    <#
    .SYNOPSIS
        Garante que as chaves informadas existam com o valor certo em [options].

    .PARAMETER Options
        Hashtable chave -> valor. Os valores sao gravados entre aspas simples,
        que e como o RustDesk escreve as opcoes; com apostrofo ou caractere de
        controle, entre aspas duplas com escape.

    .OUTPUTS
        PSCustomObject com Path, Changed (bool), BomRemoved (bool) e Actions.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][hashtable]$Options,
        [switch]$NoBackup
    )

    $actions    = @()
    $bomRemoved = $false

    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{
            Path = $Path; Changed = $false; BomRemoved = $false
            Actions = @('arquivo nao existe - nada a fazer'); Missing = $true
        }
    }

    if (Test-TomlBom -Path $Path) {
        $bomRemoved = $true
        $actions += 'BOM UTF-8 detectado - removido na regravacao'
    }

    $original = [System.IO.File]::ReadAllText($Path)

    # A leitura descarta o BOM; e a regravacao que o tira do disco.
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in (Read-TomlLines -Path $Path)) { [void]$lines.Add($l) }

    # localiza a secao [options]
    $idx = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '[options]') { $idx = $i; break }
    }
    if ($idx -lt 0) {
        $actions += 'AVISO: secao [options] ausente - criada no fim do arquivo'
        [void]$lines.Add('')
        [void]$lines.Add('[options]')
        $idx = $lines.Count - 1
    }

    foreach ($key in $Options.Keys) {
        $newLine = "$key = $(ConvertTo-TomlOptionLiteral -Value $Options[$key])"
        $found   = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") { $found = $i; break }
        }
        if ($found -ge 0) {
            if ($lines[$found].Trim() -eq $newLine) { $actions += "ok (ja estava): $key" }
            else { $lines[$found] = $newLine; $actions += "atualizado: $key" }
        } else {
            $lines.Insert($idx + 1, $newLine)
            $actions += "inserido: $key"
        }
    }

    $newText = ($lines.ToArray() -join "`n") + "`n"
    $changed = ($newText -ne $original)

    if ($changed) {
        # o backup vive aqui dentro de proposito: -WhatIf nao pode tocar no
        # disco, e backup de arquivo que nao vai mudar so gera lixo
        if ($PSCmdlet.ShouldProcess((Get-TomlDisplayPath $Path), "gravar $(Split-Path (Get-TomlDisplayPath $Path) -Leaf)")) {
            if (-not $NoBackup) {
                Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force -ErrorAction Stop
                $actions += "backup: $(Get-TomlDisplayPath $Path).bak"
            }
            Write-TomlFile -Path $Path -Lines $lines.ToArray()
        }
    } else {
        $actions += 'nenhuma alteracao necessaria - arquivo intacto'
    }

    return [PSCustomObject]@{
        Path = $Path; Changed = $changed; BomRemoved = $bomRemoved
        Actions = $actions; Missing = $false
    }
}

function ConvertTo-TomlLiteral {
    <#
    .SYNOPSIS
        Converte um valor do PowerShell para a sintaxe literal do TOML.

    .DESCRIPTION
        $true -> true | 123 -> 123 | 'texto' -> "texto"

        O .toml do RustDesk usa aspas simples em tudo (ver Set-TomlOption);
        outros arquivos, como o config.toml do Herdr, usam os tipos nativos
        do TOML. Esta funcao existe para o segundo caso.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowNull()]$Value)

    if ($null -eq $Value) { throw 'valor nulo nao tem representacao em TOML' }

    if ($Value -is [bool])   { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) {
        return [string]::Format([cultureinfo]::InvariantCulture, '{0}', $Value)
    }

    # Caractere de controle cru dentro de aspas e TOML invalido.
    $curtos = @{ 8 = '\b'; 9 = '\t'; 10 = '\n'; 12 = '\f'; 13 = '\r'; 34 = '\"'; 92 = '\\' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in ([string]$Value).ToCharArray()) {
        $n = [int]$ch
        if     ($curtos.ContainsKey($n))         { [void]$sb.Append($curtos[$n]) }
        elseif ($n -lt 32 -or $n -eq 127)        { [void]$sb.Append(('\u{0:X4}' -f $n)) }
        else                                     { [void]$sb.Append($ch) }
    }
    return '"' + $sb.ToString() + '"'
}

function Get-TomlSectionValue {
    <#
    .SYNOPSIS
        Le uma chave de uma secao nomeada. Retorna $null se ausente.

    .DESCRIPTION
        Diferente de Get-TomlOption, respeita o escopo da secao: uma chave em
        [ui] nao e confundida com a chave homonima em [advanced].
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][string]$Key
    )
    if (-not (Test-Path -LiteralPath $Path)) { return $null }

    $atual = ''
    foreach ($line in @(Get-Content -LiteralPath $Path -Encoding UTF8)) {
        if ($line -match '^\s*\[([^\]]+)\]\s*$') { $atual = $Matches[1].Trim(); continue }
        if ($atual -eq $Section -and $line -match "^\s*$([regex]::Escape($Key))\s*=\s*(.+?)\s*$") {
            return $Matches[1]
        }
    }
    return $null
}

function Set-TomlSectionValue {
    <#
    .SYNOPSIS
        Garante chaves com valor certo em secoes nomeadas, preservando o
        formato nativo (UTF-8 sem BOM, LF).

    .PARAMETER Sections
        Hashtable de secao -> hashtable de chave -> valor. Exemplo:
            @{ ui = @{ mouse_capture = $false }
               advanced = @{ scrollback_limit_bytes = 10485760 } }

        Os valores passam por ConvertTo-TomlLiteral: booleanos e numeros
        entram crus, strings entram entre aspas duplas.

    .OUTPUTS
        PSCustomObject com Path, Changed, BomRemoved, Actions e Missing.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][hashtable]$Sections,
        [switch]$NoBackup,
        # cria o arquivo se ele nao existir, em vez de reportar Missing
        [switch]$CreateIfMissing
    )

    $actions    = @()
    $bomRemoved = $false

    # O arquivo ausente e resolvido em memoria: criar em disco aqui faria
    # -WhatIf deixar rastro. A criacao real acontece junto da gravacao.
    $existe = Test-Path -LiteralPath $Path
    if (-not $existe -and -not $CreateIfMissing) {
        return [PSCustomObject]@{
            Path = $Path; Changed = $false; BomRemoved = $false
            Actions = @('arquivo nao existe - nada a fazer'); Missing = $true
        }
    }

    if ($existe -and (Test-TomlBom -Path $Path)) {
        $bomRemoved = $true
        $actions += 'BOM UTF-8 detectado - removido na regravacao'
    }

    $original = if ($existe) { [System.IO.File]::ReadAllText($Path) } else { '' }

    $lines = New-Object 'System.Collections.Generic.List[string]'
    if ($existe) {
        foreach ($l in (Read-TomlLines -Path $Path)) { [void]$lines.Add($l) }
    } else {
        $actions += 'arquivo nao existe - sera criado'
    }

    foreach ($secao in $Sections.Keys) {
        # limites da secao: do cabecalho ate o proximo [algo] ou o fim
        $inicio = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\s*\[([^\]]+)\]\s*$' -and $Matches[1].Trim() -eq $secao) { $inicio = $i; break }
        }

        if ($inicio -lt 0) {
            if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { [void]$lines.Add('') }
            [void]$lines.Add("[$secao]")
            $inicio = $lines.Count - 1
            $actions += "secao criada: [$secao]"
        }

        $fim = $lines.Count
        for ($i = $inicio + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^\s*\[[^\]]+\]\s*$') { $fim = $i; break }
        }

        foreach ($key in $Sections[$secao].Keys) {
            $literal = ConvertTo-TomlLiteral -Value $Sections[$secao][$key]
            $newLine = "$key = $literal"

            $found = -1
            for ($i = $inicio + 1; $i -lt $fim; $i++) {
                if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") { $found = $i; break }
            }

            if ($found -ge 0) {
                if ($lines[$found].Trim() -eq $newLine) { $actions += "ok (ja estava): [$secao] $key" }
                else { $lines[$found] = $newLine; $actions += "atualizado: [$secao] $key" }
            } else {
                # insere no fim da secao, ignorando as linhas em branco finais
                $ins = $fim
                while ($ins - 1 -gt $inicio -and $lines[$ins - 1].Trim() -eq '') { $ins-- }
                $lines.Insert($ins, $newLine)
                $fim++
                $actions += "inserido: [$secao] $key"
            }
        }
    }

    $newText = ($lines.ToArray() -join "`n") + "`n"
    $changed = ($newText -ne $original)

    if ($changed) {
        # mesmo criterio de Set-TomlOption: nada em disco sob -WhatIf, e sem
        # backup quando o arquivo nao vai mudar
        if ($PSCmdlet.ShouldProcess($Path, 'gravar config.toml')) {
            $dir = Split-Path -Parent $Path
            if ($dir -and -not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                $actions += "diretorio criado: $dir"
            }
            # arquivo novo nao tem o que preservar
            if (-not $NoBackup -and $existe) {
                Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force -ErrorAction Stop
                $actions += "backup: $Path.bak"
            }
            Write-TomlFile -Path $Path -Lines $lines.ToArray()
        }
    } else {
        $actions += 'nenhuma alteracao necessaria - arquivo intacto'
    }

    return [PSCustomObject]@{
        Path = $Path; Changed = $changed; BomRemoved = $bomRemoved
        Actions = $actions; Missing = $false
    }
}

function Set-TomlTopLevelValue {
    <#
    .SYNOPSIS
        Garante uma chave de topo (fora de qualquer secao), preservando o
        formato nativo (UTF-8 sem BOM, LF).

    .DESCRIPTION
        Existe porque chave de topo e de secao nao sao intercambiaveis: em
        peers\<id>.toml, 'privacy_mode' so vale antes do primeiro [secao]. Uma
        chave homonima dentro de uma secao nao e tocada.

        O valor passa por ConvertTo-TomlLiteral: booleano entra cru.

    .OUTPUTS
        PSCustomObject com Path, Changed, BomRemoved, Actions e Missing.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)]$Value,
        [switch]$NoBackup
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{
            Path = $Path; Changed = $false; BomRemoved = $false
            Actions = @('arquivo nao existe - nada a fazer'); Missing = $true
        }
    }

    $actions    = @()
    $bomRemoved = Test-TomlBom -Path $Path
    if ($bomRemoved) { $actions += 'BOM UTF-8 detectado - removido na regravacao' }

    $original = [System.IO.File]::ReadAllText($Path)
    $lines    = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in (Read-TomlLines -Path $Path)) { [void]$lines.Add($l) }

    # topo do arquivo = tudo antes do primeiro [secao]
    $fimTopo = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*\[[^\]]+\]\s*$') { $fimTopo = $i; break }
    }

    $newLine = "$Key = $(ConvertTo-TomlLiteral -Value $Value)"
    $found   = -1
    for ($i = 0; $i -lt $fimTopo; $i++) {
        if ($lines[$i] -match "^\s*$([regex]::Escape($Key))\s*=") { $found = $i; break }
    }

    if ($found -ge 0) {
        if ($lines[$found].Trim() -eq $newLine) { $actions += "ok (ja estava): $Key" }
        else { $lines[$found] = $newLine; $actions += "atualizado: $Key" }
    } else {
        $ins = $fimTopo
        while ($ins -gt 0 -and $lines[$ins - 1].Trim() -eq '') { $ins-- }
        $lines.Insert($ins, $newLine)
        $actions += "inserido: $Key"
    }

    $newText = ($lines.ToArray() -join "`n") + "`n"
    $changed = ($newText -ne $original)

    if ($changed) {
        if ($PSCmdlet.ShouldProcess((Get-TomlDisplayPath $Path), "gravar $newLine")) {
            if (-not $NoBackup) {
                Copy-Item -LiteralPath $Path -Destination "$Path.bak" -Force -ErrorAction Stop
                $actions += "backup: $(Get-TomlDisplayPath $Path).bak"
            }
            Write-TomlFile -Path $Path -Lines $lines.ToArray()
        }
    } else {
        $actions += 'nenhuma alteracao necessaria - arquivo intacto'
    }

    return [PSCustomObject]@{
        Path = $Path; Changed = $changed; BomRemoved = $bomRemoved
        Actions = $actions; Missing = $false
    }
}

Export-ModuleMember -Function Write-TomlFile, Test-TomlBom, Get-TomlOption, Set-TomlOption, `
                              ConvertTo-TomlLiteral, Get-TomlSectionValue, Set-TomlSectionValue, `
                              Set-TomlTopLevelValue

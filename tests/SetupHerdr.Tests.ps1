<#
.SYNOPSIS
    Testes de scripts/linux/setup-herdr.sh contra comandos falsos.

.DESCRIPTION
    Roda o script de verdade com HOME temporario e com herdr, systemctl,
    loginctl e sleep trocados por programas falsos no comeco do PATH. Nao instala
    nada, nao fala com o systemd e nao toca no servidor Herdr da maquina.

    Precisa de bash: no Windows sai sem testar nada.

.EXAMPLE
    pwsh ./tests/SetupHerdr.Tests.ps1
#>
$ErrorActionPreference = 'Stop'
if ($env:OS -eq 'Windows_NT') { Write-Host 'setup-herdr.sh: precisa de bash em Linux ou macOS. Nada a testar aqui.'; exit 0 }

$script:passou = 0; $script:falhou = 0
function It($nome, [scriptblock]$corpo) {
    try { & $corpo; Write-Host "  [PASS]  $nome" -ForegroundColor Green; $script:passou++ }
    catch {
        Write-Host "  [FALHA] $nome" -ForegroundColor Red
        Write-Host "          $($_.Exception.Message)" -ForegroundColor DarkGray
        $script:falhou++
    }
}
function Assert-True($cond, $msg = '') { if (-not $cond) { throw "condicao falsa: $msg" } }
function Assert-Equal($e, $o, $msg = '') { if ($e -ne $o) { throw "esperado '$e', obtido '$o'. $msg" } }

$alvo = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/linux/setup-herdr.sh'
$base = Join-Path ([IO.Path]::GetTempPath()) ('setup-herdr-' + [guid]::NewGuid().ToString('N').Substring(0, 8))

# Cada caso ganha um mundo novo. Estado do systemd falso em arquivos: ativa,
# habilitada e servidor. SEM_SYSTEMD e NAO_SOBE dirigem os defeitos.
$falsos = @{
    herdr     = @'
#!/bin/sh
echo "herdr $*" >> "$MUNDO/chamadas"
case "$1" in
  --version) echo 'herdr 0.0.0' ;;
  status) if [ -f "$MUNDO/servidor" ]; then printf 'status: running\nversion: 0\n'; else printf 'status: not running\n'; exit 1; fi ;;
esac
'@
    systemctl = @'
#!/bin/sh
echo "systemctl $*" >> "$MUNDO/chamadas"
case "$*" in
  *--version*) echo 'systemd 999' ;;
  *show-environment*) [ -z "$SEM_SYSTEMD" ] ;;
  *daemon-reload*) [ -z "$SEM_SYSTEMD" ] ;;
  *is-active*) if [ -f "$MUNDO/ativa" ]; then echo active; else echo activating; exit 3; fi ;;
  *is-enabled*) if [ -f "$MUNDO/habilitada" ]; then echo enabled; else echo disabled; exit 1; fi ;;
  *'enable --now'*) touch "$MUNDO/habilitada"; [ -z "$NAO_SOBE" ] || exit 1; touch "$MUNDO/ativa" "$MUNDO/servidor" ;;
  *enable*) touch "$MUNDO/habilitada" ;;
esac
'@
    loginctl  = "#!/bin/sh`necho Linger=no"
    sleep     = "#!/bin/sh"
}

# Uma vez so, e nao por caso: o macOS verifica cada executavel novo na primeira
# partida, e isso custa segundos. O herdr fica a parte para poder faltar.
$binHerdr = Join-Path $base 'bin-herdr'; $bin = Join-Path $base 'bin'
New-Item -ItemType Directory -Path $binHerdr, $bin -Force | Out-Null
foreach ($n in $falsos.Keys) {
    $f = Join-Path $(if ($n -eq 'herdr') { $binHerdr } else { $bin }) $n
    [IO.File]::WriteAllText($f, $falsos[$n].Replace("`r`n", "`n") + "`n")
    & chmod +x $f
}

function Invoke-SetupHerdr {
    param([string[]]$Argumentos = @(), [string[]]$Estado = @(), [string]$Unit, [hashtable]$Ambiente = @{}, [switch]$SemHerdr)
    $m = Join-Path $base ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $casa = Join-Path $m 'casa'
    New-Item -ItemType Directory -Path $casa -Force | Out-Null
    foreach ($e in $Estado) { [IO.File]::WriteAllText((Join-Path $m $e), '') }
    $caminho = Join-Path $casa '.config/systemd/user/herdr-server.service'
    if ($Unit) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $caminho) -Force | Out-Null
        [IO.File]::WriteAllText($caminho, $Unit)
    }
    # env -i: nem USER nem XDG_CONFIG_HOME de quem roda o teste entram
    $path = $(if ($SemHerdr) { '' } else { "${binHerdr}:" }) + "${bin}:/usr/bin:/bin"
    $vars = @("HOME=$casa", "PATH=$path", "MUNDO=$m") + @($Ambiente.Keys | ForEach-Object { "$_=$($Ambiente[$_])" })
    $saida = (& /usr/bin/env -i @vars bash $alvo @Argumentos 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
    $codigo = $LASTEXITCODE
    $ch = Join-Path $m 'chamadas'
    return [PSCustomObject]@{
        Codigo = $codigo; Saida = $saida; Unit = $caminho
        Chamadas = if (Test-Path -LiteralPath $ch) { [IO.File]::ReadAllText($ch) } else { '' }
    }
}

try {
    Write-Host '=== Testes: setup-herdr.sh ===' -ForegroundColor Cyan

    It 'instala a unit, confere e termina com 0, mesmo sem USER no ambiente' {
        $r = Invoke-SetupHerdr
        Assert-Equal 0 $r.Codigo $r.Saida
        Assert-True ([IO.File]::ReadAllText($r.Unit) -match 'ExecStart=/.*/herdr server') 'unit sem o ExecStart'
        Assert-True ($r.Saida -match 'enable-linger \S+') 'nao chegou na orientacao do linger'
    }
    It 'unit que nao fica ativa e falha, e a orientacao do linger ainda aparece' {
        $r = Invoke-SetupHerdr -Ambiente @{ NAO_SOBE = '1' }
        Assert-Equal 1 $r.Codigo $r.Saida
        Assert-True ($r.Saida -match 'nao ficou ativa') $r.Saida
        Assert-True ($r.Saida -match 'enable-linger') 'parou antes do fim'
    }
    It 'servidor ja aberto fora da unit: so habilita, sem iniciar outro' {
        $r = Invoke-SetupHerdr -Estado 'servidor'
        Assert-Equal 0 $r.Codigo $r.Saida
        Assert-True ($r.Chamadas -notmatch '--now') 'iniciou um segundo servidor'
        Assert-True ($r.Chamadas -match 'systemctl --user enable herdr') 'nao habilitou'
        Assert-True ($r.Chamadas -notmatch 'herdr (server|stop)') 'mexeu no servidor'
        Assert-True ($r.Saida -match 'fora da unit') 'nao avisou'
    }
    It 'systemctl presente mas sem gerenciador do usuario: avisa e nao grava unit' {
        $r = Invoke-SetupHerdr -Ambiente @{ SEM_SYSTEMD = '1' }
        Assert-Equal 0 $r.Codigo $r.Saida
        Assert-True ($r.Saida -match 'systemd --user indisponivel') 'nao detectou'
        Assert-True (-not (Test-Path -LiteralPath $r.Unit)) 'gravou uma unit que nada carrega'
    }
    It 'unit diferente ganha copia antes de ser trocada; igual fica como esta' {
        $r = Invoke-SetupHerdr -Unit "[Service]`nExecStart=/minha/versao`n"
        Assert-True ([IO.File]::ReadAllText("$($r.Unit).bak") -match '/minha/versao') 'perdeu a unit do usuario'
        Assert-True ([IO.File]::ReadAllText($r.Unit) -match 'herdr server') 'nao trocou a unit'

        # segunda passada no mesmo mundo: nada muda
        $casa = $r.Unit -replace '/\.config/.*$', ''; $m = Split-Path -Parent $casa
        [IO.File]::WriteAllText("$($r.Unit).bak", 'intocada')
        $s = (& /usr/bin/env -i "HOME=$casa" "PATH=${binHerdr}:${bin}:/usr/bin:/bin" "MUNDO=$m" bash $alvo 2>&1) -join "`n"
        Assert-Equal 0 $LASTEXITCODE $s
        Assert-Equal 'intocada' ([IO.File]::ReadAllText("$($r.Unit).bak")) 'refez a copia de uma unit igual'
    }
    It '--check: 0 so com binario, unit e servidor no ar; nunca altera nada' {
        $r = Invoke-SetupHerdr -Argumentos '--check' -Estado 'servidor', 'ativa', 'habilitada' -Unit 'x'
        Assert-Equal 0 $r.Codigo $r.Saida
        $r = Invoke-SetupHerdr -Argumentos '--check' -Unit 'x'
        Assert-Equal 1 $r.Codigo 'servidor parado passou'
        Assert-True ($r.Saida -match 'servidor  : status: not running') $r.Saida
        Assert-True ($r.Saida -notmatch 'servidor.*\n?.*n/a\s*\n.*linger') 'estado e n/a ao mesmo tempo'
        $r = Invoke-SetupHerdr -Argumentos '--check' -Estado 'servidor'
        Assert-Equal 1 $r.Codigo 'unit ausente passou'
        Assert-True (-not (Test-Path -LiteralPath $r.Unit)) 'o --check gravou a unit'
        Assert-True ($r.Chamadas -notmatch 'enable |daemon-reload') 'o --check alterou o systemd'
        $r = Invoke-SetupHerdr -Argumentos '--check' -SemHerdr
        Assert-Equal 1 $r.Codigo 'binario ausente passou'
        Assert-True ($r.Saida -match 'binario   : AUSENTE') $r.Saida
    }
} finally {
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== $script:passou passou, $script:falhou falhou ===" -ForegroundColor $(if ($script:falhou) { 'Red' } else { 'Green' })
if ($script:falhou) { exit 1 }
# Explicito: sem isto sobra o codigo do ultimo bash, que num caso certo e 1.
exit 0

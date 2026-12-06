#Requires -Version 5.1
<#
.SYNOPSIS
    AG Vexa Windows Optimizer - saúde do sistema guiada (disco, DISM e SFC).

.DESCRIPTION
    Executa as ferramentas de verificação e reparo do próprio Windows, uma
    de cada vez, com explicação e confirmação do técnico. Grava a saída
    completa de cada ferramenta na sessão e interpreta o resultado:

      1. Permissões (exige administrador)
      2. Verificação online do disco do sistema (chkdsk /scan) - não repara
      3. Verificação da imagem do Windows (DISM /ScanHealth) - não repara
      4. Reparo da imagem (DISM /RestoreHealth) - só se a etapa 3 indicar
         dano reparável; pode baixar arquivos do Windows Update (Microsoft)
      5. Verificação e reparo dos arquivos do sistema (sfc /scannow)

    Nada é executado sem confirmação. Não apaga arquivos pessoais, não usa
    chkdsk com reparo (/f, /r) e não reinicia o computador. Um resultado que
    o script não reconhece aparece como VER_LOG (confira o .log), nunca como
    sucesso.

.PARAMETER Sessao
    Diretório da sessão. Se omitido, cria uma sessão nova ("saude").

.PARAMETER SomenteLeitura
    Executa apenas as verificações (etapas 2 e 3). Nada é reparado.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-AGVexaHealthCheck.ps1 -SomenteLeitura

.EXAMPLE
    .\Invoke-AGVexaHealthCheck.ps1 -WhatIf    # mostra o que seria executado, sem executar nada
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string]$Sessao,
    [switch]$SomenteLeitura
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not (Get-Module -Name AGVexa.Common)) { Import-Module (Join-Path $PSScriptRoot 'lib\AGVexa.Common.psm1') -DisableNameChecking }

if (-not (Test-AGVexaWindows)) { Write-Error 'Este script deve ser executado no Windows.'; exit 3 }

$mode = if ($WhatIfPreference) { ' [WHATIF]' } elseif ($SomenteLeitura) { ' [SOMENTE LEITURA]' } else { '' }
Write-AGVexaHeader -Subtitle ('Saúde do sistema{0}' -f $mode)

# 1. Permissões
$isAdmin = Test-AGVexaAdmin
if (-not $isAdmin -and -not $WhatIfPreference) {
    Write-AGVexaStatus -Level 'ERRO' -Message 'Abra o PowerShell como administrador: chkdsk, DISM e SFC exigem privilégio.'
    exit 2
}
Write-AGVexaStatus -Level 'PASSO' -Message ('1/5 Permissões: {0}' -f $(if ($isAdmin) { 'administrador' } else { 'sem administrador (somente simulação)' }))

$session = $null
if ($Sessao) { $session = [pscustomobject]@{ Path = $Sessao } }
elseif (-not $WhatIfPreference) { $session = New-AGVexaSession -Label 'saude' }

$drive = $env:SystemDrive
if (-not $drive) { $drive = 'C:' }
$results = New-Object System.Collections.Generic.List[object]

function New-AGVexaHealthItem([string]$Etapa, [string]$Comando) {
    [ordered]@{ etapa = $Etapa; comando = $Comando; resultado = 'NAO_EXECUTADO'; codigoSaida = $null; duracaoMin = $null; log = $null }
}

function Invoke-AGVexaExternalTool {
    <# Executa a ferramenta do Windows mostrando a saída na tela e guardando tudo no log da sessão. #>
    param([string]$Exe, [string[]]$Arguments, [string]$LogName)
    $start = Get-Date
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'   # texto em stderr de programa externo não deve interromper o script
    try {
        $lines = @(& $Exe @Arguments 2>&1 | ForEach-Object {
            $text = ([string]$_) -replace "`0", ''
            if ($text.Trim()) { Write-Host ('      {0}' -f $text.TrimEnd()) -ForegroundColor DarkGray }
            $text
        })
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $previous }
    $output = $lines -join [Environment]::NewLine
    $logPath = $null
    if ($session) {
        $logPath = Join-Path $session.Path $LogName
        [System.IO.File]::WriteAllText($logPath, $output, (New-Object System.Text.UTF8Encoding($true)))
    }
    [pscustomobject]@{ Texto = $output; Codigo = $code; Minutos = [math]::Round(((Get-Date) - $start).TotalMinutes, 1); Log = $LogName }
}

function Write-AGVexaHealthResult($Item) {
    $level = switch ($Item.resultado) {
        { $_ -in 'SEM_PROBLEMAS', 'REPARADO', 'PROBLEMAS_CORRIGIDOS', 'NAO_NECESSARIO' } { 'OK'; break }
        { $_ -in 'PULADO', 'SOMENTE_LEITURA', 'WHATIF', 'NAO_EXECUTADO' } { 'INFO'; break }
        default { 'AVISO' }
    }
    Write-AGVexaStatus -Level $level -Message ('{0}: {1}' -f $Item.etapa, (Get-AGVexaHealthResultText -Result $Item.resultado))
}

# 2. Verificação do disco do sistema (online, sem reparo)
Write-AGVexaStatus -Level 'PASSO' -Message '2/5 Verificação do disco do sistema'
Write-Host '      Verifica o sistema de arquivos com o Windows ligado. NÃO repara nada. Tempo: 2 a 15 minutos.' -ForegroundColor Gray
$item = New-AGVexaHealthItem 'Verificação do disco do sistema' ('chkdsk.exe {0} /scan' -f $drive)
if ($PSCmdlet.ShouldProcess($item.comando, 'Executar')) {
    if (Read-AGVexaConfirmation -Prompt 'Executar a verificação do disco agora?') {
        $run = Invoke-AGVexaExternalTool -Exe 'chkdsk.exe' -Arguments @($drive, '/scan') -LogName 'saude-chkdsk.log'
        $item.codigoSaida = $run.Codigo; $item.duracaoMin = $run.Minutos; $item.log = $run.Log
        $item.resultado = Get-AGVexaChkdskResult -ExitCode $run.Codigo
    } else { $item.resultado = 'PULADO' }
} else { $item.resultado = 'WHATIF' }
$results.Add([pscustomobject]$item); Write-AGVexaHealthResult $item

# 3. Verificação da imagem do Windows (sem reparo)
Write-AGVexaStatus -Level 'PASSO' -Message '3/5 Verificação da imagem do Windows (DISM)'
Write-Host '      Procura danos nos componentes do Windows. NÃO repara nada. Tempo: 5 a 20 minutos.' -ForegroundColor Gray
$scan = New-AGVexaHealthItem 'Verificação da imagem do Windows' 'dism.exe /Online /Cleanup-Image /ScanHealth'
if ($PSCmdlet.ShouldProcess($scan.comando, 'Executar')) {
    if (Read-AGVexaConfirmation -Prompt 'Executar a verificação da imagem agora?') {
        $run = Invoke-AGVexaExternalTool -Exe 'dism.exe' -Arguments @('/Online', '/Cleanup-Image', '/ScanHealth') -LogName 'saude-dism-scan.log'
        $scan.codigoSaida = $run.Codigo; $scan.duracaoMin = $run.Minutos; $scan.log = $run.Log
        $scan.resultado = ConvertFrom-AGVexaDismOutput -Text $run.Texto -ExitCode $run.Codigo
    } else { $scan.resultado = 'PULADO' }
} else { $scan.resultado = 'WHATIF' }
$results.Add([pscustomobject]$scan); Write-AGVexaHealthResult $scan

# 4. Reparo da imagem (somente se a etapa 3 encontrou dano reparável)
Write-AGVexaStatus -Level 'PASSO' -Message '4/5 Reparo da imagem do Windows (DISM)'
$fix = New-AGVexaHealthItem 'Reparo da imagem do Windows' 'dism.exe /Online /Cleanup-Image /RestoreHealth'
if ($SomenteLeitura) { $fix.resultado = 'SOMENTE_LEITURA' }
elseif ($WhatIfPreference) {
    [void]$PSCmdlet.ShouldProcess($fix.comando, 'Executar (somente se a etapa 3 indicar dano reparável)')
    $fix.resultado = 'WHATIF'
}
elseif ($scan.resultado -ne 'REPARAVEL') { $fix.resultado = 'NAO_NECESSARIO' }
else {
    Write-Host '      Repara os componentes do Windows. Pode baixar arquivos do Windows Update (servidores da Microsoft).' -ForegroundColor Yellow
    Write-Host '      Não apaga arquivos pessoais. Tempo: 10 a 30 minutos. Mantenha o computador na tomada.' -ForegroundColor Yellow
    if ($PSCmdlet.ShouldProcess($fix.comando, 'Executar') -and (Read-AGVexaConfirmation -Prompt 'Reparar a imagem do Windows?' -Word 'REPARAR')) {
        $run = Invoke-AGVexaExternalTool -Exe 'dism.exe' -Arguments @('/Online', '/Cleanup-Image', '/RestoreHealth') -LogName 'saude-dism-reparo.log'
        $fix.codigoSaida = $run.Codigo; $fix.duracaoMin = $run.Minutos; $fix.log = $run.Log
        $fix.resultado = ConvertFrom-AGVexaDismOutput -Text $run.Texto -ExitCode $run.Codigo
    } else { $fix.resultado = 'PULADO' }
}
$results.Add([pscustomobject]$fix); Write-AGVexaHealthResult $fix

# 5. Verificação e reparo dos arquivos do sistema
Write-AGVexaStatus -Level 'PASSO' -Message '5/5 Arquivos do sistema (SFC)'
$sfc = New-AGVexaHealthItem 'Arquivos do sistema (SFC)' 'sfc.exe /scannow'
if ($SomenteLeitura) { $sfc.resultado = 'SOMENTE_LEITURA' }
else {
    Write-Host '      Verifica os arquivos protegidos do Windows e substitui os corrompidos pela cópia original.' -ForegroundColor Gray
    Write-Host '      Não apaga arquivos pessoais. Tempo: 10 a 30 minutos.' -ForegroundColor Gray
    if ($PSCmdlet.ShouldProcess($sfc.comando, 'Executar')) {
        if (Read-AGVexaConfirmation -Prompt 'Executar o SFC agora?') {
            $run = Invoke-AGVexaExternalTool -Exe 'sfc.exe' -Arguments @('/scannow') -LogName 'saude-sfc.log'
            $sfc.codigoSaida = $run.Codigo; $sfc.duracaoMin = $run.Minutos; $sfc.log = $run.Log
            $sfc.resultado = ConvertFrom-AGVexaSfcOutput -Text $run.Texto
        } else { $sfc.resultado = 'PULADO' }
    } else { $sfc.resultado = 'WHATIF' }
}
$results.Add([pscustomobject]$sfc); Write-AGVexaHealthResult $sfc

# Resultado e recomendações (nada é declarado sucesso sem resultado reconhecido)
$summary = [ordered]@{
    ferramenta     = 'AG Vexa Windows Optimizer'
    versao         = Get-AGVexaVersion
    executadoEm    = (Get-Date).ToString('s')
    somenteLeitura = [bool]$SomenteLeitura
    simulacao      = [bool]$WhatIfPreference
    itens          = $results.ToArray()
}
if ($session) {
    Save-AGVexaJson -Object $summary -Path (Join-Path $session.Path 'saude.json')
    Write-AGVexaStatus -Level 'OK' -Message ('Resultado salvo em {0}' -f (Join-Path $session.Path 'saude.json'))
}

$problems = @($results | Where-Object { $_.resultado -in 'PROBLEMAS_ENCONTRADOS', 'NAO_REPARAVEL', 'NAO_REPARADO', 'NAO_CONCLUIDO', 'FALHOU', 'VER_LOG' })
foreach ($p in $problems) {
    $tip = switch ($p.resultado) {
        'PROBLEMAS_ENCONTRADOS' { 'Faça backup dos dados do cliente ANTES de qualquer reparo de disco e confira a saúde do disco (SMART) no diagnóstico.' }
        'NAO_REPARAVEL' { 'O reparo automático não tem a fonte dos arquivos. Avalie com o cliente um reparo do Windows (atualização no local) usando a ISO oficial.' }
        'NAO_REPARADO' { 'Reinicie e execute o SFC de novo. Se persistir, rode o reparo da imagem (DISM) e depois o SFC.' }
        'NAO_CONCLUIDO' { 'Reinicie o computador e tente de novo. Se persistir, verifique o serviço "Instalador de Módulos do Windows".' }
        default { 'Leia o arquivo de log da sessão para ver o resultado completo.' }
    }
    Write-AGVexaStatus -Level 'AVISO' -Message ('{0}: {1}' -f $p.etapa, $tip)
}

[pscustomobject]$summary
if ($problems.Count) { exit 1 }

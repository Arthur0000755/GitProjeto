#Requires -Version 5.1
<#
.SYNOPSIS
    AG Vexa Windows Optimizer - medição de desempenho comparável (antes/depois). SOMENTE LEITURA.

.DESCRIPTION
    Registra números para comparar o computador antes e depois do serviço:
      - tempo da última inicialização, lido do próprio Windows
        (log Diagnostics-Performance, evento 100; requer administrador)
      - uso médio de CPU e de memória em repouso durante alguns segundos
      - quantidade de processos e de programas ativos na inicialização

    Grava em C:\ProgramData\AGVexa\Optimizer\medicoes\<data>-antes.json ou
    <data>-depois.json. Com -Momento Depois, compara com a última medição
    "Antes" e mostra a diferença.

    Para os números serem comparáveis: notebook na tomada, mesmo usuário,
    use "Reiniciar" (não "Desligar") antes de medir, espere 5 minutos após o
    login e não abra programas durante a medição. Os resultados variam e não
    são promessa de desempenho ao cliente.

.PARAMETER Momento
    Antes (padrão) ou Depois do serviço.

.PARAMETER Segundos
    Duração da amostragem de CPU e memória (5 a 300; padrão 60).

.PARAMETER Pasta
    Pasta das medições (padrão: C:\ProgramData\AGVexa\Optimizer\medicoes).

.PARAMETER SemTela
    Não imprime o resumo (uso interno e autoteste).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-AGVexaPerformance.ps1 -Momento Antes
#>
[CmdletBinding()]
param(
    [ValidateSet('Antes', 'Depois')][string]$Momento = 'Antes',
    [ValidateRange(5, 300)][int]$Segundos = 60,
    [string]$Pasta,
    [switch]$SemTela
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not (Get-Module -Name AGVexa.Common)) { Import-Module (Join-Path $PSScriptRoot 'lib\AGVexa.Common.psm1') -DisableNameChecking }

if (-not (Test-AGVexaWindows)) { Write-Error 'Este script deve ser executado no Windows.'; exit 3 }
if (-not $Pasta) { $Pasta = Get-AGVexaMeasurementRoot }

$isAdmin = Test-AGVexaAdmin
if (-not $SemTela) { Write-AGVexaHeader -Subtitle ('Medição de desempenho - {0} (somente leitura)' -f $Momento) }

$os = Get-CimInstance -ClassName Win32_OperatingSystem
$uptimeMin = [int]((Get-Date) - $os.LastBootUpTime).TotalMinutes
$avisos = New-Object System.Collections.Generic.List[string]
if ($uptimeMin -lt 5) { $avisos.Add('Medido menos de 5 minutos depois de ligar: o Windows ainda está carregando.') }
$bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
if ($bat.Count -and [int]($bat | Select-Object -First 1).BatteryStatus -eq 1) {
    $avisos.Add('Notebook na bateria: ligue na tomada para a medição ser comparável.')
}

# Tempo de inicialização (registrado pelo próprio Windows)
$boot = [ordered]@{ ultimaSeg = $null; medianaSeg = $null; quando = $null; observacao = $null }
if ($isAdmin) {
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 5 -ErrorAction Stop)
        $secs = @()
        foreach ($e in $ev) {
            $xml = [xml]$e.ToXml()
            $node = @($xml.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }) | Select-Object -First 1
            if ($node) { $secs += [math]::Round([double]$node.'#text' / 1000, 1) }
        }
        if ($secs.Count) {
            $boot.ultimaSeg = $secs[0]
            $boot.medianaSeg = Get-AGVexaMedian -Values $secs
            $boot.quando = $ev[0].TimeCreated.ToString('yyyy-MM-dd HH:mm')
            if ($ev[0].TimeCreated -lt $os.LastBootUpTime) {
                $boot.observacao = 'o último boot ainda não foi registrado pelo Windows (ele grava alguns minutos depois) ou foi uma inicialização rápida; use Reiniciar e espere 5 minutos'
            }
        } else { $boot.observacao = 'sem registros de inicialização' }
    } catch { $boot.observacao = 'sem registros de inicialização (log de desempenho vazio ou desativado)' }
} else { $boot.observacao = 'requer administrador' }

# Uso em repouso
if (-not $SemTela) { Write-AGVexaStatus -Level 'INFO' -Message ('Medindo CPU e memória por {0} s. Não use o computador neste tempo.' -f $Segundos) }
$cpu = @(); $mem = @()
for ($i = 1; $i -le $Segundos; $i++) {
    $p = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'"
    $cpu += [double]$p.PercentProcessorTime
    $o = Get-CimInstance -ClassName Win32_OperatingSystem
    $mem += 100 * ([double]$o.TotalVisibleMemorySize - [double]$o.FreePhysicalMemory) / [double]$o.TotalVisibleMemorySize
    if (-not $SemTela) { Write-Progress -Activity 'Medindo uso em repouso' -Status ('{0} de {1} s' -f $i, $Segundos) -PercentComplete (100 * $i / $Segundos) }
    Start-Sleep -Seconds 1
}
if (-not $SemTela) { Write-Progress -Activity 'Medindo uso em repouso' -Completed }

$m = [ordered]@{
    ferramenta              = 'AG Vexa Windows Optimizer'
    versao                  = Get-AGVexaVersion
    momento                 = $Momento.ToLowerInvariant()
    medidoEm                = (Get-Date).ToString('s')
    administrador           = $isAdmin
    minutosLigado           = $uptimeMin
    amostraSeg              = $Segundos
    inicializacaoSeg        = $boot.ultimaSeg
    inicializacaoMedianaSeg = $boot.medianaSeg
    inicializacaoQuando     = $boot.quando
    inicializacaoObs        = $boot.observacao
    cpuMediaPct             = [math]::Round(($cpu | Measure-Object -Average).Average, 1)
    memoriaUsoPct           = [math]::Round(($mem | Measure-Object -Average).Average, 1)
    memoriaTotalGB          = [math]::Round([double]$os.TotalVisibleMemorySize / 1MB, 1)
    processos               = @(Get-Process).Count
    inicializacaoItens      = @(Get-AGVexaStartupItems | Where-Object { $_.Estado -eq 'Habilitado' }).Count
    avisos                  = $avisos.ToArray()
}

if (-not (Test-Path -LiteralPath $Pasta)) { New-Item -ItemType Directory -Path $Pasta -Force | Out-Null }
$file = Join-Path $Pasta ('{0}-{1}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $m.momento)
Save-AGVexaJson -Object $m -Path $file

if (-not $SemTela) {
    Write-Host ''
    Write-Host ('  Inicialização : {0}' -f $(if ($null -ne $m.inicializacaoSeg) { '{0} s (mediana dos últimos boots: {1} s)' -f $m.inicializacaoSeg, $m.inicializacaoMedianaSeg } else { 'não medida' }))
    if ($m.inicializacaoObs) { Write-Host ('                  {0}' -f $m.inicializacaoObs) -ForegroundColor DarkGray }
    Write-Host ('  CPU em repouso: {0}%' -f $m.cpuMediaPct)
    Write-Host ('  Memória em uso: {0}% de {1} GB' -f $m.memoriaUsoPct, $m.memoriaTotalGB)
    Write-Host ('  Processos     : {0}' -f $m.processos)
    Write-Host ('  Inicialização : {0} programa(s) ativo(s)' -f $m.inicializacaoItens)
    foreach ($a in $avisos) { Write-AGVexaStatus -Level 'AVISO' -Message $a }

    if ($Momento -eq 'Depois') {
        $prev = Get-AGVexaLatestMeasurements -Folder $Pasta
        if ($prev.antes) {
            Write-Host ''
            Write-Host ('  Comparação com a medição "antes" de {0}' -f (Get-AGVexaField $prev.antes 'medidoEm' '?')) -ForegroundColor Cyan
            foreach ($c in Compare-AGVexaMeasurement -Antes $prev.antes -Depois ([pscustomobject]$m)) {
                $diff = if ($null -ne $c.Diferenca) { '{0:+0.0;-0.0;0}' -f $c.Diferenca } else { 'sem dado' }
                $color = if ($null -eq $c.Diferenca -or $c.Diferenca -eq 0) { 'Gray' } elseif ($c.Diferenca -lt 0) { 'Green' } else { 'Yellow' }
                Write-Host ('  {0,-36} antes {1,-8} depois {2,-8} ({3})' -f $c.Rotulo, $c.Antes, $c.Depois, $diff) -ForegroundColor $color
            }
            Write-Host '  Valores menores = menos tempo ou menos uso. Variações pequenas são normais.' -ForegroundColor DarkGray
        } else {
            Write-AGVexaStatus -Level 'AVISO' -Message 'Não há medição "Antes" nesta pasta para comparar.'
        }
    }
    Write-Host ''
    Write-AGVexaStatus -Level 'OK' -Message ('Medição salva em {0}' -f $file)
}

[pscustomobject]$m

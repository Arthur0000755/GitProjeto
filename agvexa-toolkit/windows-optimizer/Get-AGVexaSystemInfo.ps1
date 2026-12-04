#Requires -Version 5.1
<#
.SYNOPSIS
    AG Vexa Windows Optimizer - diagnóstico do computador (SOMENTE LEITURA).

.DESCRIPTION
    Coleta informações técnicas para o atendimento, sem alterar nada:
    versão/edição do Windows, processador, memória, armazenamento,
    ativação (via WMI/CIM SoftwareLicensingProduct), segurança (Defender,
    antivírus registrado, firewall, UAC, Secure Boot, BitLocker, TPM),
    energia, programas de inicialização e itens para análise manual.

    Diagnóstico ampliado (também somente leitura): saúde do disco
    (temperatura, desgaste, horas ligado, erros - requer administrador),
    bateria (capacidade atual x original, ciclos), memória por slot,
    eventos dos últimos 30 dias (desligamentos inesperados, telas azuis,
    erros de disco e de hardware), dispositivos com problema no
    Gerenciador de Dispositivos e data da última atualização instalada.

    Privacidade: por padrão NÃO registra nome do computador, nome de usuário,
    número de série nem chave do produto. Caminhos do perfil do usuário são
    mascarados. Use -IncluirIdentificadores apenas se o cliente autorizar.

    Algumas informações (BitLocker, Secure Boot, TPM, TRIM) exigem
    administrador; sem privilégio, aparecem como "indisponível".

.PARAMETER Sessao
    Diretório da sessão onde salvar diagnostico.json. Se omitido, cria uma sessão nova.

.PARAMETER IncluirIdentificadores
    Inclui nome do computador e número de série (somente com autorização do cliente).

.PARAMETER SemTela
    Não imprime o resumo na tela (uso interno pelos outros scripts).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-AGVexaSystemInfo.ps1

.NOTES
    Compatível com Windows PowerShell 5.1 e PowerShell 7 no Windows 10/11.
#>
[CmdletBinding()]
param(
    [string]$Sessao,
    [switch]$IncluirIdentificadores,
    [switch]$SemTela
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (-not (Get-Module -Name AGVexa.Common)) { Import-Module (Join-Path $PSScriptRoot 'lib\AGVexa.Common.psm1') -DisableNameChecking }

if (-not (Test-AGVexaWindows)) {
    Write-Error 'Este script deve ser executado no Windows.'
    exit 3
}

if ($Sessao) {
    $session = [pscustomobject]@{ Path = $Sessao }
} else {
    $session = New-AGVexaSession -Label 'diagnostico'
}
$isAdmin = Test-AGVexaAdmin

$info = [ordered]@{
    ferramenta  = 'AG Vexa Windows Optimizer'
    versao      = Get-AGVexaVersion
    coletadoEm  = (Get-Date).ToString('s')
    administrador = $isAdmin
}

$info.sistema = Invoke-AGVexaSafely -What 'sistema' -Script {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    [ordered]@{
        nome          = $os.Caption
        edicao        = (Get-AGVexaField $cv 'EditionID')
        versaoExibida = (Get-AGVexaField $cv 'DisplayVersion' (Get-AGVexaField $cv 'ReleaseId'))
        versao        = $os.Version
        build         = ('{0}.{1}' -f $os.BuildNumber, (Get-AGVexaField $cv 'UBR' 0))
        arquitetura   = $os.OSArchitecture
        instaladoEm   = $os.InstallDate.ToString('yyyy-MM-dd')
        ultimoBoot    = $os.LastBootUpTime.ToString('s')
        reinicioPendente = [bool](
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
    }
}

$info.hardware = Invoke-AGVexaSafely -What 'hardware' -Script {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $cpu = @(Get-CimInstance -ClassName Win32_Processor)
    $hw = [ordered]@{
        fabricante   = $cs.Manufacturer
        modelo       = $cs.Model
        tipo         = Get-AGVexaChassis
        processador  = ($cpu | Select-Object -First 1).Name.Trim()
        nucleos      = ($cpu | Measure-Object -Property NumberOfCores -Sum).Sum
        threads      = ($cpu | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum
        memoriaGB    = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    }
    if ($IncluirIdentificadores) {
        $hw.nomeComputador = $env:COMPUTERNAME
        $hw.numeroSerie = (Get-CimInstance -ClassName Win32_BIOS).SerialNumber
    }
    $hw
}

$info.armazenamento = Invoke-AGVexaSafely -What 'armazenamento' -Script {
    $disks = @()
    if (Get-Command -Name Get-PhysicalDisk -ErrorAction SilentlyContinue) {
        $disks = @(Get-PhysicalDisk | ForEach-Object {
            [ordered]@{ modelo = $_.FriendlyName; midia = [string]$_.MediaType; barramento = [string]$_.BusType
                        tamanhoGB = [math]::Round($_.Size / 1GB, 0); saude = [string]$_.HealthStatus }
        })
    }
    $vols = @(Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        $pct = if ($_.Size) { [math]::Round(100 * $_.FreeSpace / $_.Size, 1) } else { 0 }
        [ordered]@{ unidade = $_.DeviceID; sistemaArquivos = $_.FileSystem
                    tamanhoGB = [math]::Round($_.Size / 1GB, 1); livreGB = [math]::Round($_.FreeSpace / 1GB, 1); livrePct = $pct }
    })
    $trim = 'indisponível (requer administrador)'
    if ($isAdmin) {
        $q = (& fsutil.exe behavior query DisableDeleteNotify 2>$null) -join ' '
        if ($q -match 'NTFS DisableDeleteNotify = 0') { $trim = 'habilitado (NTFS)' }
        elseif ($q -match 'NTFS DisableDeleteNotify = 1') { $trim = 'DESABILITADO (NTFS) - investigar' }
        elseif ($q) { $trim = $q.Trim() }
    }
    [ordered]@{ discos = $disks; volumes = $vols; trim = $trim }
}

$info.ativacao = Invoke-AGVexaSafely -What 'ativação' -Script {
    $map = @{ 0 = 'Não licenciado'; 1 = 'Licenciado (ativado)'; 2 = 'Período de carência inicial'; 3 = 'Carência adicional';
              4 = 'Não original'; 5 = 'Notificação'; 6 = 'Carência estendida' }
    $prod = @(Get-CimInstance -ClassName SoftwareLicensingProduct `
        -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL")
    if (-not $prod.Count) { return [ordered]@{ estado = 'Sem chave instalada' } }
    $p = $prod | Select-Object -First 1
    # Chave do produto (mesmo parcial) não é registrada.
    [ordered]@{ estado = $map[[int]$p.LicenseStatus]; canal = (Get-AGVexaField $p 'ProductKeyChannel' '') }
}

$info.seguranca = Invoke-AGVexaSafely -What 'segurança' -Script {
    $sec = [ordered]@{}
    $sec.defender = Invoke-AGVexaSafely -What 'Defender' -Script {
        $m = Get-MpComputerStatus
        [ordered]@{ servico = $m.AMServiceEnabled; antivirus = $m.AntivirusEnabled; tempoReal = $m.RealTimeProtectionEnabled
                    assinaturas = $m.AntivirusSignatureLastUpdated.ToString('yyyy-MM-dd') }
    }
    $sec.antivirusRegistrados = Invoke-AGVexaSafely -What 'antivírus' -Script {
        ,@(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct | ForEach-Object { $_.displayName })
    }
    $sec.firewall = Invoke-AGVexaSafely -What 'firewall' -Script {
        ,@(Get-NetFirewallProfile | ForEach-Object { [ordered]@{ perfil = $_.Name; ativo = [bool]$_.Enabled } })
    }
    $sec.uac = Invoke-AGVexaSafely -What 'UAC' -Script {
        $v = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        if ((Get-AGVexaField $v 'EnableLUA' 1) -eq 1) { 'ativo' } else { 'DESATIVADO - corrigir' }
    }
    $sec.secureBoot = if ($isAdmin) {
        Invoke-AGVexaSafely -What 'Secure Boot' -Script { if (Confirm-SecureBootUEFI) { 'ativo' } else { 'desativado' } }
    } else { 'indisponível (requer administrador)' }
    $sec.bitlocker = if ($isAdmin -and (Get-Command -Name Get-BitLockerVolume -ErrorAction SilentlyContinue)) {
        Invoke-AGVexaSafely -What 'BitLocker' -Script {
            ,@(Get-BitLockerVolume | ForEach-Object { [ordered]@{ unidade = $_.MountPoint; protecao = [string]$_.ProtectionStatus; estado = [string]$_.VolumeStatus } })
        }
    } else { 'indisponível (requer administrador ou edição sem BitLocker)' }
    $sec.tpm = if ($isAdmin -and (Get-Command -Name Get-Tpm -ErrorAction SilentlyContinue)) {
        Invoke-AGVexaSafely -What 'TPM' -Script { $t = Get-Tpm; [ordered]@{ presente = $t.TpmPresent; pronto = $t.TpmReady } }
    } else { 'indisponível (requer administrador)' }
    $sec.windowsUpdate = Invoke-AGVexaSafely -What 'Windows Update' -Script {
        $s = Get-Service -Name wuauserv
        [ordered]@{ servico = [string]$s.Status; inicializacao = [string]$s.StartType }
    }
    $sec
}

$info.energia = Invoke-AGVexaSafely -What 'energia' -Script {
    $active = Get-AGVexaActivePowerScheme
    $schemes = @(Get-AGVexaPowerSchemes)
    $bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
    $bateria = [ordered]@{ presente = $false }
    if ($bat.Count) { $bateria = [ordered]@{ presente = $true; cargaPct = ($bat | Select-Object -First 1).EstimatedChargeRemaining } }
    [ordered]@{
        planoAtivo = (@($schemes | Where-Object { $_.Guid -eq $active } | ForEach-Object { $_.Nome }) + @($active))[0]
        planoAtivoGuid = $active
        planosDisponiveis = @($schemes | ForEach-Object { $_.Nome })
        bateria = $bateria
    }
}

$info.inicializacao = Invoke-AGVexaSafely -What 'inicialização' -Script { ,@(Get-AGVexaStartupItems) }

$info.analiseManual = Invoke-AGVexaSafely -What 'serviços e tarefas' -Script {
    $svc = @(Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto'" |
        Where-Object { $_.PathName -and $_.PathName -notmatch '(?i)\\Windows\\' } |
        ForEach-Object { [ordered]@{ nome = $_.Name; exibicao = $_.DisplayName; estado = $_.State } })
    $tasks = @()
    if (Get-Command -Name Get-ScheduledTask -ErrorAction SilentlyContinue) {
        $tasks = @(Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and [string]$_.State -ne 'Disabled' } |
            ForEach-Object { [ordered]@{ tarefa = ('{0}{1}' -f $_.TaskPath, $_.TaskName); estado = [string]$_.State } })
    }
    $apps = @()
    if (Get-Command -Name Get-AppxPackage -ErrorAction SilentlyContinue) {
        $apps = @(Get-AppxPackage | Where-Object { -not $_.IsFramework -and [string]$_.SignatureKind -eq 'Store' } |
            Sort-Object Name | ForEach-Object { $_.Name })
    }
    [ordered]@{ servicosTerceiros = $svc; tarefasTerceiros = $tasks; appsLoja = $apps }
}

# ---------------------------------------------------------------- diagnóstico ampliado (somente leitura)

$info.saudeDisco = if ($isAdmin) {
    Invoke-AGVexaSafely -What 'saúde do disco' -Script {
        $list = @()
        if (Get-Command -Name Get-StorageReliabilityCounter -ErrorAction SilentlyContinue) {
            $list = @(Get-PhysicalDisk | ForEach-Object {
                $disk = $_
                $rc = $null
                try { $rc = $disk | Get-StorageReliabilityCounter } catch { $rc = $null }
                [ordered]@{
                    modelo          = [string]$disk.FriendlyName
                    temperaturaC    = Get-AGVexaField $rc 'Temperature'
                    temperaturaMaxC = Get-AGVexaField $rc 'TemperatureMax'
                    desgastePct     = Get-AGVexaField $rc 'Wear'
                    horasLigado     = Get-AGVexaField $rc 'PowerOnHours'
                    errosLeitura    = Get-AGVexaField $rc 'ReadErrorsUncorrected'
                    errosEscrita    = Get-AGVexaField $rc 'WriteErrorsUncorrected'
                }
            })
        }
        # Aviso de falha do SMART: só a quantidade (o nome da instância pode conter identificadores)
        $falha = 'indisponível'
        try {
            $falha = @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSStorageDriver_FailurePredictStatus -ErrorAction Stop |
                Where-Object { $_.PredictFailure }).Count
        } catch { $falha = 'indisponível' }
        [ordered]@{ discos = $list; falhaPrevista = $falha }
    }
} else { 'indisponível (requer administrador)' }

$info.bateria = Invoke-AGVexaSafely -What 'bateria' -Script {
    $bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
    if (-not $bat.Count) { return [ordered]@{ presente = $false } }
    $b1 = $bat | Select-Object -First 1
    $r = [ordered]@{
        presente = $true; cargaPct = $b1.EstimatedChargeRemaining; naTomada = ([int]$b1.BatteryStatus -ne 1)
        capacidadeProjetoMWh = $null; capacidadeAtualMWh = $null; saudePct = $null; ciclos = $null
    }
    try {
        $static = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryStaticData -ErrorAction Stop) | Select-Object -First 1
        $full = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryFullChargedCapacity -ErrorAction Stop) | Select-Object -First 1
        $r.capacidadeProjetoMWh = Get-AGVexaField $static 'DesignedCapacity'
        $r.capacidadeAtualMWh = Get-AGVexaField $full 'FullChargedCapacity'
        $r.saudePct = Get-AGVexaBatteryHealth -Designed $r.capacidadeProjetoMWh -FullCharge $r.capacidadeAtualMWh
    } catch {
        $r.saudePct = $(if ($isAdmin) { 'não informada pelo equipamento' } else { 'indisponível (requer administrador)' })
    }
    try {
        $cyc = @(Get-CimInstance -Namespace 'root/wmi' -ClassName BatteryCycleCount -ErrorAction Stop) | Select-Object -First 1
        $r.ciclos = Get-AGVexaField $cyc 'CycleCount'
    } catch { $r.ciclos = $null }
    $r
}

$info.memoria = Invoke-AGVexaSafely -What 'memória' -Script {
    $mods = @(Get-CimInstance -ClassName Win32_PhysicalMemory | ForEach-Object {
        [ordered]@{
            slot          = [string]$_.DeviceLocator
            capacidadeGB  = [math]::Round([double]$_.Capacity / 1GB, 1)
            velocidadeMHz = (Get-AGVexaField $_ 'ConfiguredClockSpeed' (Get-AGVexaField $_ 'Speed'))
            fabricante    = ([string]$_.Manufacturer).Trim()
            modelo        = ([string]$_.PartNumber).Trim()
        }
    })
    $arrays = @(Get-CimInstance -ClassName Win32_PhysicalMemoryArray)
    $system = @($arrays | Where-Object { $_.Use -eq 3 })   # 3 = memória do sistema
    if ($system.Count) { $arrays = $system }
    $slots = ($arrays | Measure-Object -Property MemoryDevices -Sum).Sum
    [ordered]@{ pentes = $mods; slotsTotal = $slots; slotsUsados = $mods.Count }
}

$info.eventos = Invoke-AGVexaSafely -What 'eventos' -Script {
    $since = (Get-Date).AddDays(-30)
    # combinar: 'soma' (eventos distintos) ou 'maior' (dois provedores registram o mesmo fato)
    $groups = @(
        @{ chave = 'desligamentoInesperado'; titulo = 'Desligamentos inesperados'; combinar = 'soma'
           filtros = @(@{ provedor = 'Microsoft-Windows-Kernel-Power'; ids = @(41) }) },
        @{ chave = 'telaAzul'; titulo = 'Telas azuis (erro grave do Windows)'; combinar = 'maior'
           filtros = @(@{ provedor = 'Microsoft-Windows-WER-SystemErrorReporting'; ids = @(1001) },
                       @{ provedor = 'BugCheck'; ids = @(1001) }) },
        @{ chave = 'erroDisco'; titulo = 'Erros de disco'; combinar = 'soma'
           filtros = @(@{ provedor = 'disk'; ids = @(7, 11, 51, 153) }, @{ provedor = 'Ntfs'; ids = @(55) }) },
        @{ chave = 'erroHardware'; titulo = 'Erros de hardware (WHEA)'; combinar = 'soma'
           filtros = @(@{ provedor = 'Microsoft-Windows-WHEA-Logger'; ids = @(17, 18, 19, 47) }) }
    )
    $res = [ordered]@{ periodoDias = 30 }
    foreach ($g in $groups) {
        $counts = @()
        $last = $null
        foreach ($f in $g.filtros) {
            $ev = @()
            try {
                $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = $f.provedor; Id = $f.ids; StartTime = $since } -ErrorAction Stop)
            } catch { $ev = @() }   # sem eventos ou provedor inexistente
            $counts += $ev.Count
            foreach ($e in $ev) { if ($null -eq $last -or $e.TimeCreated -gt $last) { $last = $e.TimeCreated } }
        }
        $total = if ($g.combinar -eq 'maior') { ($counts | Measure-Object -Maximum).Maximum } else { ($counts | Measure-Object -Sum).Sum }
        $res[$g.chave] = [ordered]@{
            titulo = $g.titulo; quantidade = [int]$total
            ultimo = $(if ($last) { $last.ToString('yyyy-MM-dd HH:mm') } else { $null })
        }
    }
    $res
}

$info.dispositivos = Invoke-AGVexaSafely -What 'dispositivos' -Script {
    $bad = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' | Select-Object -First 30 | ForEach-Object {
        $n = [string]$_.Name
        if (-not $n) { $n = '(dispositivo sem nome - driver ausente)' }
        [ordered]@{ nome = $n; classe = [string](Get-AGVexaField $_ 'PNPClass' '')
                    problema = (Get-AGVexaDeviceProblemText -Code ([int]$_.ConfigManagerErrorCode)) }
    })
    [ordered]@{ comProblema = $bad }
}

$info.atualizacoes = Invoke-AGVexaSafely -What 'atualizações' -Script {
    $hf = @(Get-HotFix | Where-Object { $_.InstalledOn })
    $last = $hf | Sort-Object InstalledOn -Descending | Select-Object -First 1
    $r = [ordered]@{ instaladas = $hf.Count; ultimaInstalada = $null; diasDesdeUltima = $null }
    if ($last) {
        $r.ultimaInstalada = ([datetime]$last.InstalledOn).ToString('yyyy-MM-dd')
        $r.diasDesdeUltima = [int]((Get-Date) - [datetime]$last.InstalledOn).TotalDays
    }
    $r
}

$outFile = Join-Path $session.Path 'diagnostico.json'
Save-AGVexaJson -Object $info -Path $outFile
Write-AGVexaLog -Level 'OK' -Message "Diagnóstico salvo em $outFile"

if (-not $SemTela) {
    Write-AGVexaHeader -Subtitle 'Diagnóstico do computador (somente leitura)'
    $s = $info.sistema; $h = $info.hardware; $e = $info.energia
    Write-Host ''
    Write-Host ('  Windows      : {0} {1} (build {2})' -f (Get-AGVexaField $s 'nome' '?'), (Get-AGVexaField $s 'versaoExibida' ''), (Get-AGVexaField $s 'build' '?'))
    Write-Host ('  Equipamento  : {0} {1} ({2})' -f (Get-AGVexaField $h 'fabricante' '?'), (Get-AGVexaField $h 'modelo' ''), (Get-AGVexaField $h 'tipo' '?'))
    Write-Host ('  Processador  : {0}' -f (Get-AGVexaField $h 'processador' '?'))
    Write-Host ('  Memória      : {0} GB' -f (Get-AGVexaField $h 'memoriaGB' '?'))
    foreach ($v in @(Get-AGVexaField $info.armazenamento 'volumes' @())) {
        $color = if ($v.livrePct -lt 15) { 'Yellow' } else { 'Gray' }
        Write-Host ('  Volume {0}    : {1} GB livres de {2} GB ({3}%)' -f $v.unidade, $v.livreGB, $v.tamanhoGB, $v.livrePct) -ForegroundColor $color
    }
    foreach ($d in @(Get-AGVexaField $info.armazenamento 'discos' @())) {
        Write-Host ('  Disco        : {0} - {1}/{2}, saúde {3}' -f $d.modelo, $d.midia, $d.barramento, $d.saude)
    }
    Write-Host ('  Ativação     : {0}' -f (Get-AGVexaField $info.ativacao 'estado' 'indisponível'))
    Write-Host ('  Energia      : {0}' -f (Get-AGVexaField $e 'planoAtivo' '?'))
    Write-Host ('  Reinício pendente: {0}' -f (Get-AGVexaField $s 'reinicioPendente' '?'))
    $startup = @($info.inicializacao)
    Write-Host ('  Inicialização: {0} item(ns) - use a opção 5 do menu para revisar' -f $startup.Count)
    Write-Host ''
    Write-Host '  Diagnóstico ampliado' -ForegroundColor Cyan
    $sd = $info.saudeDisco
    if ($sd -is [string]) { Write-Host ('  Saúde do disco: {0}' -f $sd) -ForegroundColor DarkGray }
    elseif (-not (Get-AGVexaField $sd 'Indisponivel' $false)) {
        foreach ($d in @(Get-AGVexaField $sd 'discos' @())) {
            $err = [int](Get-AGVexaField $d 'errosLeitura' 0) + [int](Get-AGVexaField $d 'errosEscrita' 0)
            $color = if ($err -gt 0) { 'Yellow' } else { 'Gray' }
            Write-Host ('  Disco        : {0} - temperatura {1} °C, desgaste {2}%, {3} h ligado, {4} erro(s)' -f $d.modelo,
                (Get-AGVexaField $d 'temperaturaC' '?'), (Get-AGVexaField $d 'desgastePct' '?'), (Get-AGVexaField $d 'horasLigado' '?'), $err) -ForegroundColor $color
        }
        $fp = Get-AGVexaField $sd 'falhaPrevista' 0
        if ($fp -isnot [string] -and [int]$fp -gt 0) { Write-AGVexaStatus -Level 'AVISO' -Message ('SMART prevê falha em {0} disco(s): faça backup dos dados antes de qualquer outro serviço.' -f $fp) }
    }
    $bt = $info.bateria
    if (Get-AGVexaField $bt 'presente' $false) {
        $sp = Get-AGVexaField $bt 'saudePct'
        $txt = if ($sp -is [string]) { $sp } elseif ($null -ne $sp) { '{0}% da capacidade original' -f $sp } else { 'não informada' }
        $color = if (($sp -isnot [string]) -and ($null -ne $sp) -and ([int]$sp -lt 60)) { 'Yellow' } else { 'Gray' }
        Write-Host ('  Bateria      : {0}; ciclos: {1}' -f $txt, (Get-AGVexaField $bt 'ciclos' 'não informado')) -ForegroundColor $color
    }
    $mm = $info.memoria
    if (-not (Get-AGVexaField $mm 'Indisponivel' $false)) {
        Write-Host ('  Memória      : {0} de {1} slot(s) em uso' -f (Get-AGVexaField $mm 'slotsUsados' '?'), (Get-AGVexaField $mm 'slotsTotal' '?'))
    }
    $ev = $info.eventos
    if (-not (Get-AGVexaField $ev 'Indisponivel' $false)) {
        foreach ($k in 'desligamentoInesperado', 'telaAzul', 'erroDisco', 'erroHardware') {
            $g = Get-AGVexaField $ev $k
            if (-not $g) { continue }
            $q = [int](Get-AGVexaField $g 'quantidade' 0)
            $color = if ($q) { 'Yellow' } else { 'Gray' }
            $when = if ($q) { ' (último: {0})' -f (Get-AGVexaField $g 'ultimo' '?') } else { '' }
            Write-Host ('  {0} em 30 dias: {1}{2}' -f (Get-AGVexaField $g 'titulo' $k), $q, $when) -ForegroundColor $color
        }
    }
    $dv = $info.dispositivos
    if (-not (Get-AGVexaField $dv 'Indisponivel' $false)) {
        $bad = @(Get-AGVexaField $dv 'comProblema' @())
        $color = if ($bad.Count) { 'Yellow' } else { 'Gray' }
        Write-Host ('  Dispositivos com problema: {0}' -f $bad.Count) -ForegroundColor $color
        foreach ($x in $bad) { Write-Host ('    - {0}: {1}' -f $x.nome, $x.problema) -ForegroundColor Yellow }
    }
    $up = $info.atualizacoes
    if (-not (Get-AGVexaField $up 'Indisponivel' $false)) {
        $dias = Get-AGVexaField $up 'diasDesdeUltima'
        $color = if ($null -ne $dias -and [int]$dias -gt 45) { 'Yellow' } else { 'Gray' }
        Write-Host ('  Última atualização instalada: {0}{1}' -f (Get-AGVexaField $up 'ultimaInstalada' 'não encontrada'),
            $(if ($null -ne $dias) { ' (há {0} dias)' -f $dias } else { '' })) -ForegroundColor $color
    }
    Write-Host ''
    Write-AGVexaStatus -Level 'OK' -Message ("Diagnóstico salvo em {0}" -f $outFile)
    if (-not $isAdmin) { Write-AGVexaStatus -Level 'AVISO' -Message 'Sem administrador: Secure Boot, BitLocker, TPM, TRIM, saúde do disco e da bateria não foram lidos.' }
}

[pscustomobject]$info

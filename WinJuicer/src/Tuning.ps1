# The hardware review: what is set wrong below Windows, or right at its edge.
# A BIOS with a known flaw, an overclock that is already throwing errors, a
# power plan quietly capping the processor, a graphics card in the wrong
# slot. Win Juicer cannot change any of that from Windows, but Windows keeps
# the evidence: event logs, the power plan, the firmware date and the
# microcode revision. Like the rest of the diagnosis, this changes nothing.

$script:BalancedPlan = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:PowerSaverPlan = 'a1841308-3541-4fab-bc81-f71556f20b4a'

# --- Pure pieces -------------------------------------------------------------

# powercfg /qh for one setting. Whatever the language, the last two
# hexadecimal numbers are the plugged-in and on-battery values.
function ConvertFrom-JuicerPowerSetting {
    param([string]$Text)
    $hex = @([regex]::Matches([string]$Text, '0x([0-9a-fA-F]{8})') | ForEach-Object { [Convert]::ToInt64($_.Groups[1].Value, 16) })
    if ($hex.Count -lt 2) { return $null }
    @{ AC = $hex[-2]; DC = $hex[-1] }
}

# Whether Win Juicer's own power plan makes sense here, by the rules of energia.plan and of its advice:
# Modern Standby only takes Balanced, the X3D with the cache on one CCD need it, and on a laptop it
# costs battery and heat.
function Test-JuicerOwnPlanSuits {
    -not ((Test-JuicerModernStandby) -or (Get-JuicerCpuInfo).DualCcdX3D -or (Test-JuicerLaptop))
}

# OwnPlan is Test-JuicerOwnPlanSuits: where it is false, only Windows' «Equilibrado» is suggested.
function Get-JuicerPowerCapFindings {
    param($MaxState, $Boost, [string]$ActivePlan = '', [bool]$OwnPlan = $true)
    $area = 'Overclock y BIOS'
    $out = @()
    if ($ActivePlan -eq $script:PowerSaverPlan) {
        $what = 'Limita el procesador para ahorrar energía, también enchufado. Elige «Equilibrado» en Panel de control > Opciones de energía'
        if ($OwnPlan) { $out += New-JuicerFinding $area 'Medio' 'El plan de energía activo es «Economizador»' "$what, o el plan de Win Juicer." 'energia.plan' }
        else { $out += New-JuicerFinding $area 'Medio' 'El plan de energía activo es «Economizador»' "$what." }
    }
    if ($MaxState -and $MaxState.AC -lt 100) {
        $out += New-JuicerFinding $area 'Alto' "El plan de energía limita el procesador al $($MaxState.AC) % enchufado" 'Alguien bajó el «Estado máximo del procesador», a veces para bajar temperaturas: nunca llega a su frecuencia máxima. Si lo bajaste tú a propósito, déjalo. Si no, este ajuste lo devuelve al 100 % en el plan que usas, sólo enchufado.' 'reparar.turbo'
    }
    if ($Boost -and $Boost.AC -eq 0) {
        $out += New-JuicerFinding $area 'Alto' 'El turbo del procesador está desactivado en el plan de energía' 'El procesador se queda en su frecuencia base: donde manda él, los juegos pierden mucho; donde manda la gráfica, casi nada. Si lo apagaste tú a propósito, déjalo, aunque para bajar temperatura o ruido es mejor un límite de potencia en la BIOS o un undervolt, que cuestan mucho menos rendimiento. Si no, este ajuste lo vuelve a encender en el plan que usas, sólo enchufado.' 'reparar.turbo'
    }
    if ($out.Count -eq 0 -and ($MaxState -or $Boost)) {
        $out += New-JuicerFinding $area 'Ok' 'El plan de energía no limita el procesador'
    }
    $out
}

# --- The processor's limits in the power plan -----------------------------------

# Settings of a power plan, by their GUIDs: https://learn.microsoft.com/en-us/windows/win32/power/power-policy-settings
$script:CpuPowerGroup = '54533251-82be-4824-96c1-47b60b740d00'
$script:CpuMaxState = 'bc5038f7-23e0-4960-96da-33abaf5935ec'
$script:CpuBoostMode = 'be337238-0d82-4146-a960-4f3749d470c7'

# What one of them holds with the charger in, in the active plan; null when this PC hides it.
function Get-JuicerCpuPowerLimit {
    param([string]$Alias)
    $v = ConvertFrom-JuicerPowerSetting (Invoke-JuicerNative 'powercfg.exe' @('/qh', 'SCHEME_CURRENT', 'SUB_PROCESSOR', $Alias)).Output
    if ($v) { return [int]$v.AC }
    $null
}

# Writes one, only the plugged-in side. The answer of powercfg.
function Set-JuicerCpuPowerLimit {
    param([string]$Plan, [string]$Setting, [int]$Value)
    Invoke-JuicerNative 'powercfg.exe' @('/setacvalueindex', $Plan, $script:CpuPowerGroup, $Setting, [string]$Value)
}

# «Quitar el límite del procesador enchufado» (reparar.turbo), for the catalog. Level 0: a cap can be
# on purpose (heat, noise), so nobody gets it without asking for it. It works on the plan in use, whichever
# it is, and that plan is kept in the capture: undoing puts the numbers back there and nowhere else.
function New-JuicerTurboTweak {
    @{
        Id = 'reparar.turbo'; Category = 'Reparación'; Level = 0; Impact = 'Alto'; Reboot = 'No'
        Title = 'Quitar el límite del procesador enchufado'
        What = 'En el plan de energía que usas, con el cargador puesto (o en un sobremesa), vuelve a poner el «Estado máximo del procesador» al 100 % y enciende el turbo si estaba apagado. Con batería no cambia nada.'
        Gain = 'El procesador vuelve a llegar a su frecuencia máxima: se nota mucho en los juegos que limita él, y casi nada en los que limita la gráfica.'
        Cost = 'Más calor y ruido enchufado: si alguien lo bajó por temperatura, volverá a subir.'
        Skip = {
            # Done already on another plan: doing it here too would leave this one without its way back,
            # because only the first capture of each setting is kept.
            try {
                $journal = Read-JuicerJournal
                $entry = Get-JuicerJournalEntry $journal 'reparar.turbo'
                $done = if ($entry) { @($entry.Actions | Where-Object { $_ -and $_.State })[0] } else { $null }
                if ($done -and $done.State.Plan -and $done.State.Plan -ne (Get-JuicerActivePlan)) { return 'Ya se quitó en otro plan de energía. Para quitarlo en el que usas ahora, deshazlo antes en Deshacer.' }
            } catch { Write-Verbose "Sin plan o sin diario: $_" }
            if ($null -eq (Get-JuicerCpuPowerLimit 'PROCTHROTTLEMAX')) { 'Windows no deja leer aquí el «Estado máximo del procesador» de tu plan de energía.' }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'turbo'; Label = 'Procesador sin límite enchufado: estado máximo al 100 % y turbo encendido'
                # A half this PC hides (some laptops do with the turbo) is not judged.
                Test = {
                    $max = Get-JuicerCpuPowerLimit 'PROCTHROTTLEMAX'
                    $boost = Get-JuicerCpuPowerLimit 'PERFBOOSTMODE'
                    ($null -eq $max -or $max -ge 100) -and ($null -eq $boost -or $boost -ne 0)
                }
                Capture = { @{ Plan = (Get-JuicerActivePlan); Max = (Get-JuicerCpuPowerLimit 'PROCTHROTTLEMAX'); Boost = (Get-JuicerCpuPowerLimit 'PERFBOOSTMODE') } }
                Apply = {
                    param($s)
                    $capped = $null -ne $s.Max -and [int]$s.Max -lt 100
                    if ($capped) {
                        $r = Set-JuicerCpuPowerLimit $s.Plan $script:CpuMaxState 100
                        if ($r.Code -ne 0) { throw "powercfg no pudo subir el estado máximo del procesador: $($r.Output)" }
                    }
                    if ($null -ne $s.Boost -and [int]$s.Boost -eq 0) {
                        # 2, «Agresivo», is what Windows ships with. Some laptops refuse it: no reason to lose the other half.
                        $r = Set-JuicerCpuPowerLimit $s.Plan $script:CpuBoostMode 2
                        if ($r.Code -ne 0) {
                            if (-not $capped) { throw "powercfg no pudo encender el turbo: $($r.Output)" }
                            Write-JuicerLog "El turbo no se pudo encender: $($r.Output)"
                        }
                    }
                    # The plan in use only takes the new numbers when it is activated again.
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/setactive', $s.Plan)
                    if ($r.Code -ne 0) { throw "powercfg no pudo activar los cambios del plan: $($r.Output)" }
                }
                Restore = {
                    param($s)
                    if (-not $s.Plan -or -not (Test-JuicerPlanExists $s.Plan)) { Write-JuicerLog 'Límite del procesador sin devolver: ese plan de energía ya no existe'; return }
                    # Only what Apply changed, and in that plan, even if it is no longer the one in use.
                    $active = (Get-JuicerActivePlan) -eq $s.Plan
                    if ($null -ne $s.Max -and [int]$s.Max -lt 100) {
                        $r = Set-JuicerCpuPowerLimit $s.Plan $script:CpuMaxState ([int]$s.Max)
                        if ($r.Code -ne 0) { throw "powercfg no pudo devolver el estado máximo del procesador: $($r.Output)" }
                    }
                    if ($null -ne $s.Boost -and [int]$s.Boost -eq 0) {
                        $r = Set-JuicerCpuPowerLimit $s.Plan $script:CpuBoostMode 0
                        # A laptop that refused to turn it on refuses this too, and it is still off.
                        if ($r.Code -ne 0 -and -not ($active -and (Get-JuicerCpuPowerLimit 'PERFBOOSTMODE') -eq 0)) { throw "powercfg no pudo devolver el turbo a como estaba: $($r.Output)" }
                    }
                    if ($active) { [void](Invoke-JuicerNative 'powercfg.exe' @('/setactive', $s.Plan)) }
                }
            }
        )
    }
}

# The stop codes that point at hardware or an overclock, with the usual
# suspect in plain words. Codes with 0x10000000 set are the same stop.
$script:Bugchecks = @{
    0x0A  = @('IRQL_NOT_LESS_OR_EQUAL', 'un driver defectuoso o RAM inestable')
    0x19  = @('BAD_POOL_HEADER', 'un driver o RAM inestable')
    0x1A  = @('MEMORY_MANAGEMENT', 'RAM inestable (XMP/EXPO, timings) o un módulo defectuoso')
    0x1E  = @('KMODE_EXCEPTION_NOT_HANDLED', 'un driver o RAM inestable')
    0x3B  = @('SYSTEM_SERVICE_EXCEPTION', 'un driver o RAM inestable')
    0x50  = @('PAGE_FAULT_IN_NONPAGED_AREA', 'RAM inestable o un driver')
    0x7E  = @('SYSTEM_THREAD_EXCEPTION_NOT_HANDLED', 'un driver')
    0x7F  = @('UNEXPECTED_KERNEL_MODE_TRAP', 'overclock o hardware defectuoso')
    0x9F  = @('DRIVER_POWER_STATE_FAILURE', 'un driver al suspender o reanudar')
    0xC2  = @('BAD_POOL_CALLER', 'un driver')
    0xD1  = @('DRIVER_IRQL_NOT_LESS_OR_EQUAL', 'un driver, a menudo el de red o el de la gráfica')
    0xEF  = @('CRITICAL_PROCESS_DIED', 'archivos de sistema dañados (Mantenimiento > Reparar) o el disco')
    0x101 = @('CLOCK_WATCHDOG_TIMEOUT', 'un núcleo dejó de responder: overclock o undervolt del procesador inestable')
    0x109 = @('CRITICAL_STRUCTURE_CORRUPTION', 'RAM inestable o un programa que modifica el núcleo')
    0x116 = @('VIDEO_TDR_FAILURE', 'la gráfica dejó de responder: overclock de GPU, temperatura o driver')
    0x117 = @('VIDEO_TDR_TIMEOUT_DETECTED', 'la gráfica dejó de responder: overclock de GPU, temperatura o driver')
    0x124 = @('WHEA_UNCORRECTABLE_ERROR', 'error de hardware: overclock o undervolt inestable, voltajes o temperatura')
    0x133 = @('DPC_WATCHDOG_VIOLATION', 'un driver, o el firmware del SSD')
    0x139 = @('KERNEL_SECURITY_CHECK_FAILURE', 'un driver o RAM inestable')
    0x154 = @('UNEXPECTED_STORE_EXCEPTION', 'el disco o la RAM')
}

function Get-JuicerBugcheckInfo {
    param([int64]$Code)
    $c = $Code -band 0x0FFFFFFF
    $hit = $script:Bugchecks[[int]$c]
    if ($hit) { return @{ Code = $c; Name = $hit[0]; Cause = $hit[1] } }
    @{ Code = $c; Name = ('0x{0:X}' -f $c); Cause = 'causa variada' }
}

# The first stop code in a «The computer has rebooted from a bugcheck» event,
# in whatever language.
function ConvertFrom-JuicerBugcheckText {
    param([string]$Text)
    if ($Text -match '0x([0-9a-fA-F]{8})') { return [Convert]::ToInt64($Matches[1], 16) }
    $null
}

# LiveKernelEvent codes that are about the graphics card: 117 and 141, it stopped answering and Windows
# reset it; 1a8 and 1b8, the same in newer versions of Windows. Others (144 is USB) are not.
$script:GpuLiveKernelCodes = @('117', '141', '1a8', '1b8')

# A Windows Error Reporting event as an incident of the graphics card, @{ Time; Ids }, or null when it
# is about something else. The code comes shortly after the name of the event; not at a fixed
# place, which is not documented. Ids are the ones of the report and of its files: Windows writes
# the same report again when it sends it.
function ConvertFrom-JuicerLiveKernelEvent {
    param([object[]]$Values = @(), [datetime]$Time)
    $v = @($Values | ForEach-Object { ([string]$_).Trim() })
    $at = [Array]::IndexOf([object[]]$v, 'LiveKernelEvent')
    if ($at -lt 0) { return $null }
    $near = @($v | Select-Object -Skip ($at + 1) -First 4 | Where-Object { $script:GpuLiveKernelCodes -contains $_ })
    if ($near.Count -eq 0) { return $null }
    @{ Time = $Time; Ids = @($v | Where-Object { $_ -match '^\{?[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\}?$' -and $_ -notmatch '^[{}0-]+$' }) }
}

# When the graphics card was reset, once per incident: Windows, the driver and the error report speak of
# the same one within seconds. Events: @{ Time; Ids }, with Ids only on the ones that can be repeated.
function Merge-JuicerGpuIncidents {
    param([object[]]$Events = @(), [int]$Seconds = 60)
    $seen = @{}
    $last = $null
    foreach ($e in @($Events | Where-Object { $_ } | Sort-Object { [datetime]$_.Time })) {
        $ids = @($e.Ids | Where-Object { $_ })
        $again = @($ids | Where-Object { $seen.ContainsKey([string]$_) }).Count -gt 0
        foreach ($id in $ids) { $seen[[string]$id] = $true }
        if ($again) { continue }
        $t = [datetime]$e.Time
        if ($null -eq $last -or ($t - $last).TotalSeconds -gt $Seconds) { $t }
        $last = $t
    }
}

# Tdr is how many times the graphics card was reset, and LastTdr when the last one was. Incomplete: part
# of the logs could not be read, so «no errors» cannot be said.
function Get-JuicerStabilityFindings {
    param([hashtable]$Whea = @{}, [object[]]$Bugchecks = @(), [int]$Unexpected = 0, [int]$Tdr = 0, $LastTdr = $null, [int]$Throttle = 0, [bool]$MemoryOc = $false, [bool]$Incomplete = $false)
    $area = 'Estabilidad'
    $out = @()
    $w = @{}
    foreach ($id in 17, 18, 19, 47) { $w[$id] = [int]$Whea[$id] }
    if ($w[18] -gt 0) {
        $out += New-JuicerFinding $area 'Alto' "$($w[18]) errores de hardware fatales (WHEA 18) en 30 días" 'Errores del procesador o de la memoria que Windows no pudo corregir: el equipo se reinició. Casi siempre es un overclock o undervolt inestable (PBO o Curve Optimizer, XMP/EXPO, voltajes bajados). Carga los valores por defecto de la BIOS y vuelve a aplicar tus ajustes uno a uno.'
    }
    if ($w[19] -gt 0) {
        $sev = if ($w[19] -ge 10) { 'Alto' } else { 'Medio' }
        $out += New-JuicerFinding $area $sev "$($w[19]) errores del procesador corregidos (WHEA 19) en 30 días" 'Windows los corrigió sin que lo notaras, pero son el aviso previo de una inestabilidad: Curve Optimizer o undervolt demasiado agresivo, o en Ryzen un Infinity Fabric (FCLK) demasiado alto.'
    }
    if ($w[47] -gt 0) {
        $out += New-JuicerFinding $area 'Alto' "$($w[47]) errores de memoria corregidos (WHEA 47) en 30 días" 'La RAM está trabajando al límite: baja un escalón el XMP/EXPO, relaja los timings o sube un poco el voltaje de la memoria.'
    }
    if ($w[17] -gt 0) {
        $n = if ($w[17] -ge 500) { 'Al menos 500' } else { [string]$w[17] }
        $out += New-JuicerFinding $area 'Medio' "$n errores de PCIe corregidos (WHEA 17) en 30 días" 'Suelen venir de un cable riser de la gráfica, de la ranura, o del ahorro de energía del enlace. Si usas riser, fija esa ranura a PCIe 4.0 o 3.0 en la BIOS.'
    }

    $stops = @($Bugchecks | Where-Object { $null -ne $_ })
    if ($stops.Count -gt 0) {
        $kinds = @($stops | ForEach-Object { Get-JuicerBugcheckInfo $_ } | Group-Object { $_.Code } | Sort-Object Count -Descending | ForEach-Object {
                $i = $_.Group[0]
                '{0} ×{1}: {2}' -f $i.Name, $_.Count, $i.Cause
            })
        $out += New-JuicerFinding $area 'Alto' "$($stops.Count) pantallazos azules en 30 días" (($kinds -join '. ') + '. Si tienes overclock, undervolt o XMP/EXPO, es lo primero que hay que descartar.')
    }
    $silent = $Unexpected - $stops.Count
    if ($silent -ge 2) {
        $out += New-JuicerFinding $area 'Medio' "$silent apagados inesperados sin pantallazo en 30 días" 'Cortes de luz o el botón de encendido aparte, suele ser una fuente de alimentación al límite o un overclock de CPU o GPU tan inestable que no llega ni a escribir el volcado.'
    }
    if ($Tdr -gt 0) {
        $when = if ($LastTdr) { ([datetime]$LastTdr).ToString('g') } else { '' }
        $why = 'La pantalla se va a negro unos segundos y el juego puede cerrarse. Puede ser el driver, un overclock o un undervolt de la gráfica demasiado justo (Afterburner o el programa del fabricante), la fuente o sus cables, o la temperatura.'
        if ($Tdr -eq 1) {
            # One in a month can be chance.
            $out += New-JuicerFinding $area 'Info' "La gráfica se reinició una vez en 30 días$(if ($when) { " ($when)" })" "$why Una vez suelta no dice mucho: mira si se repite."
        } else {
            $out += New-JuicerFinding $area 'Medio' "La gráfica se reinició $Tdr veces en 30 días$(if ($when) { " (la última, $when)" })" "$why Prueba sin overclock ni undervolt y, si sigue, reinstala el driver limpio con DDU."
        }
    }
    if ($out.Count -eq 0 -and $Incomplete) {
        $out += New-JuicerFinding $area 'Info' 'No se pudo leer todo el registro de errores' 'En la parte que sí se pudo leer no hay errores de hardware, pantallazos ni cuelgues de la gráfica en 30 días, pero falta el resto.'
    } elseif ($out.Count -eq 0) {
        $detail = if ($MemoryOc) { 'Tu XMP/EXPO y cualquier overclock que tengas parecen estables.' } else { '' }
        $out += New-JuicerFinding $area 'Ok' 'Sin errores de hardware, pantallazos ni cuelgues de la gráfica en 30 días' $detail
    }
    # Last, because it is not an error and does not take the good news away: the platform lowers the
    # processor's speed as part of its normal power management. Without a figure: Windows writes one entry
    # per core each time, so their number says nothing.
    if ($Throttle -gt 0) {
        $out += New-JuicerFinding $area 'Info' 'El firmware ha limitado el procesador en los últimos 7 días' 'Suele ser normal, sobre todo en portátiles y con batería: la BIOS baja la velocidad por potencia o temperatura y Windows lo apunta. Si jugando enchufado va lento o muy caliente, revisa la ventilación.'
    }
    $out
}

function Get-JuicerFirmwareFindings {
    param([hashtable]$Cpu = @{}, $BiosDate = $null, [string]$BiosVersion = '', [string]$Board = '', [string]$TpmVendor = '', [bool]$Laptop = $false, [datetime]$Now = (Get-Date))
    $area = 'Overclock y BIOS'
    $out = @()
    $when = if ($BiosDate) { ' del ' + ([datetime]$BiosDate).ToString('d') } else { '' }
    if ($Board -or $BiosVersion) { $out += New-JuicerFinding $area 'Info' ("{0}BIOS {1}{2}" -f $(if ($Board) { "$Board, " } else { '' }), $BiosVersion, $when) }

    if ($Cpu.RaptorLake) {
        $fix = 'Los Core de 13.ª y 14.ª generación de sobremesa se degradan con el tiempo por voltajes demasiado altos: primero cuelgues en juegos y al descomprimir, luego daño permanente. Intel lo corrigió con el microcódigo 0x12B, que llega con las BIOS publicadas desde septiembre de 2024. Actualiza la BIOS y, al hacerlo, elige el perfil «Intel Default Settings».'
        if ($Cpu.Microcode) {
            if ($Cpu.Microcode -lt 0x12B) {
                $out += New-JuicerFinding $area 'Alto' ('Microcódigo 0x{0:X}: tu {1} necesita 0x12B o posterior' -f $Cpu.Microcode, $Cpu.Name) $fix
            } else {
                $out += New-JuicerFinding $area 'Ok' ('Microcódigo 0x{0:X}, con la corrección de Intel para los Core de 13.ª y 14.ª generación' -f $Cpu.Microcode)
            }
        } elseif ($BiosDate -and $BiosDate -lt [datetime]'2024-09-01') {
            $out += New-JuicerFinding $area 'Alto' "BIOS anterior a la corrección de Intel para tu $($Cpu.Name)" $fix
        }
    }
    if ($Cpu.Am5 -and $BiosDate -and $BiosDate -lt [datetime]'2023-05-01') {
        $out += New-JuicerFinding $area 'Alto' 'BIOS de AM5 anterior a mayo de 2023' 'Las BIOS de AM5 anteriores a AGESA 1.0.0.7b no limitaban el voltaje SoC con EXPO activo, y algunos procesadores (sobre todo 7800X3D) se dañaron. Actualiza la BIOS antes de volver a usar EXPO.'
    }
    if ($Cpu.Am4 -and $TpmVendor -match 'AMD' -and $BiosDate -and $BiosDate -lt [datetime]'2022-05-01') {
        $out += New-JuicerFinding $area 'Medio' 'TPM por firmware de AMD con una BIOS anterior a mayo de 2022' 'Con el fTPM de AMD y una BIOS anterior a AGESA 1.2.0.7, el equipo se congela una fracción de segundo de vez en cuando, audio incluido. Actualiza la BIOS.'
    }
    if ($BiosDate) {
        $years = [Math]::Floor(($Now - [datetime]$BiosDate).TotalDays / 365.25)
        if ($years -ge 3 -and $out.Count -le 1) {
            $where = if ($Laptop) { 'la web del fabricante del portátil' } else { 'la web del fabricante de la placa' }
            $out += New-JuicerFinding $area 'Bajo' "La BIOS tiene $years años" "Las actualizaciones de BIOS mejoran la compatibilidad y estabilidad de la memoria (XMP/EXPO), traen microcódigo con parches y a veces Resizable BAR. Búscala en $where; actualiza con el equipo enchufado y sin prisas."
        }
    }
    $out
}

function Get-JuicerX3dFindings {
    param([hashtable]$Cpu = @{}, [bool]$Driver, [bool]$GameBar, [string]$ActivePlan = '', [bool]$GameModeOff)
    if (-not $Cpu.DualCcdX3D) { return @() }
    $area = 'Overclock y BIOS'
    $out = @()
    if (-not $Driver) {
        $out += New-JuicerFinding $area 'Alto' 'Falta el «AMD 3D V-Cache Performance Optimizer»' "Tu $($Cpu.Name) sólo tiene la caché extra en uno de sus dos CCD. El driver de chipset de AMD trae el servicio que lleva los juegos a ese CCD; sin él, un juego puede acabar en el CCD sin caché y rendir como un procesador mucho más barato. Instala el último driver de chipset desde amd.com."
    }
    if (-not $GameBar) {
        $out += New-JuicerFinding $area 'Alto' 'Xbox Game Bar no está instalada' 'En los X3D de dos CCD es Game Bar quien le dice a Windows que lo que se ejecuta es un juego. Reinstálala desde Microsoft Store, o desde Deshacer si la quitó Win Juicer.'
    }
    if ($GameModeOff) {
        $out += New-JuicerFinding $area 'Medio' 'El modo juego está desactivado' 'El aparcado de núcleos de los X3D de dos CCD lo necesita.' 'juegos.modo'
    }
    if ($ActivePlan -and $ActivePlan -ne $script:BalancedPlan) {
        $out += New-JuicerFinding $area 'Medio' 'El plan de energía no es «Equilibrado»' 'AMD pide Equilibrado en los X3D de dos CCD: los planes de alto rendimiento no aparcan núcleos y el reparto entre los dos CCD deja de funcionar.'
    }
    if ($out.Count -eq 0) {
        $out += New-JuicerFinding $area 'Ok' "Tu $($Cpu.Name) está bien configurado: driver de V-Cache, Game Bar, modo juego y plan Equilibrado"
    }
    $out
}

# nvidia-smi --query-gpu=name,power.limit,power.default_limit,pcie.link.width.current,pcie.link.width.max --format=csv,noheader,nounits
function ConvertFrom-JuicerNvidiaQuery {
    param([string]$Text)
    $num = { param($s) $d = 0.0; if ([double]::TryParse(([string]$s).Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { $d } else { $null } }
    foreach ($line in (([string]$Text) -split "`r?`n" | Where-Object { $_ -match ',' })) {
        $f = $line -split ','
        if ($f.Count -lt 5) { continue }
        @{ Name = $f[0].Trim(); Power = (& $num $f[1]); DefaultPower = (& $num $f[2]); Width = (& $num $f[3]); MaxWidth = (& $num $f[4]) }
    }
}

function Get-JuicerGpuTuningFindings {
    param([object[]]$Nvidia = @(), [object[]]$Rebar = @(), [bool]$Laptop = $false)
    $area = 'Gráfica'
    $out = @()
    foreach ($g in $Nvidia) {
        if ($g.Power -and $g.DefaultPower) {
            $pct = [Math]::Round(100 * $g.Power / $g.DefaultPower)
            if ($pct -lt 95) {
                $out += New-JuicerFinding $area 'Medio' "Límite de potencia de la $($g.Name) al $pct %" 'Lo bajó un programa como MSI Afterburner o el del fabricante. Si fue a propósito, por ruido o temperatura, bien; si no, devuélvelo al 100 % y recuperas rendimiento.'
            } elseif ($pct -gt 105) {
                $out += New-JuicerFinding $area 'Info' "Límite de potencia de la $($g.Name) subido al $pct %: overclock de GPU" 'Si ves cuelgues del driver de la gráfica, es lo primero que hay que deshacer.'
            }
        }
        # Laptop GPUs narrow the link when idle; a desktop card does not.
        if (-not $Laptop -and $g.Width -and $g.MaxWidth -and $g.Width -lt $g.MaxWidth) {
            $out += New-JuicerFinding $area 'Medio' ('La {0} funciona con x{1} de x{2} líneas PCIe' -f $g.Name, $g.Width, $g.MaxWidth) 'Suele ser porque está en una ranura secundaria, o porque un SSD M.2 comparte líneas con la ranura. El manual de la placa dice cuál es la buena: normalmente la primera ranura larga.'
        }
    }
    foreach ($r in $Rebar) {
        if ($null -eq $r.On) { continue }
        if ($r.On) {
            $out += New-JuicerFinding $area 'Ok' "Resizable BAR activado en la $($r.Name)"
        } elseif ($r.Arc) {
            # Windows does not always list memory mapped above 4 GB, so «no
            # big window seen» is a strong hint, not proof: say how to confirm.
            $out += New-JuicerFinding $area 'Medio' "Resizable BAR parece desactivado en tu Intel Arc ($($r.Name))" 'Las Arc pierden muchísimo sin Resizable BAR, hasta un 40 % en algunos juegos: Intel lo considera imprescindible. Confírmalo en Intel Graphics Software o GPU-Z y, si está apagado, actívalo en la BIOS («Above 4G Decoding» y «Re-Size BAR Support») y desactiva CSM.'
        } else {
            $out += New-JuicerFinding $area 'Bajo' "Resizable BAR (Smart Access Memory) parece desactivado en la $($r.Name)" 'Según el juego, de nada a un 10-15 % más. Confírmalo en AMD Software o GPU-Z y, si está apagado, actívalo en la BIOS: «Above 4G Decoding» y «Re-Size BAR Support».'
        }
    }
    $out
}

# The FPS limit to go with variable refresh, in words, with the very figure the frame pacer sets
# (Get-JuicerVrrPacerCap): two from the same program would make both look made up. Hz is the rate the screen
# is at now; VrrMax, how far its variable refresh reaches, if it is known. Without Hz, no figure.
function Format-JuicerVrrAdvice {
    param([int]$Hz, [int]$VrrMax)
    $what = 'un límite de FPS algo por debajo de los Hz'
    $short = $VrrMax -gt 0 -and $VrrMax -lt $Hz
    $cap = Get-JuicerVrrPacerCap $(if ($short) { $VrrMax } else { $Hz })
    if ($cap -le 0) { return "$what (Win Juicer lo calcula en Juegos)" }
    $screen = if ($short) { "tu pantalla, cuya frecuencia variable llega a $VrrMax Hz" } else { "tu pantalla de $Hz Hz" }
    "$what (en $screen, ${cap}: lo que pone el frame pacer de Win Juicer si no eliges tú otro)"
}

# What the vendor panels have that is worth touching. Advice, not changes:
# their settings live in each driver's own database. Hz and VrrMax, as in Format-JuicerVrrAdvice.
function Get-JuicerDriverAdvice {
    param([object[]]$Gpus = @(), [int]$Hz, [int]$VrrMax)
    $area = 'Gráfica'
    $vendors = @($Gpus | Where-Object { $_.Discrete } | ForEach-Object { $_.Vendor } | Select-Object -Unique)
    $out = @()
    if ($vendors -contains 'NVIDIA') {
        $out += New-JuicerFinding $area 'Info' 'En el Panel de control de NVIDIA, lo que sí merece la pena' "Tamaño de la caché de sombreadores: 10 GB o Ilimitado (menos tirones tras cada actualización). Modo de baja latencia: Activado, o mejor NVIDIA Reflex en los juegos que lo traen. Con G-SYNC: activado, V-Sync activado en el panel y apagado en el juego, y $(Format-JuicerVrrAdvice $Hz $VrrMax)."
    }
    if ($vendors -contains 'AMD') {
        $out += New-JuicerFinding $area 'Info' 'En AMD Software (Adrenalin), lo que sí merece la pena' "Radeon Anti-Lag en juegos competitivos; FreeSync activado; Enhanced Sync y Radeon Chill desactivados si buscas la menor latencia. Con FreeSync, $(Format-JuicerVrrAdvice $Hz $VrrMax)."
    }
    if ($vendors -contains 'Intel') {
        $out += New-JuicerFinding $area 'Info' 'Con una Intel Arc, el driver al día importa más que en ninguna otra' 'Cada versión trae mejoras grandes en juegos concretos, sobre todo DirectX 11 y anteriores. Actualiza desde Intel Graphics Software.'
    }
    $out
}

# Software that sets clocks and voltages, or that is known for weighing
# on the system. Matched against the names in Programs and Features.
$script:KnownSoftware = @(
    @{ P = 'MSI Afterburner'; Sev = 'Info'; T = 'MSI Afterburner (overclock de GPU)'; D = 'Si tiene un perfil con «Aplicar al iniciar», tu gráfica arranca con overclock. Si ves cuelgues del driver, prueba sin él.' }
    @{ P = 'RivaTuner Statistics Server'; Sev = 'Info'; T = 'RivaTuner (limitador de FPS)'; D = 'Bien usado, con G-SYNC o FreeSync y un límite de FPS algo por debajo de los Hz evita cortes en la imagen sin añadir apenas espera. Win Juicer calcula ese límite en Juegos.' }
    @{ P = 'Ryzen Master'; Sev = 'Info'; T = 'AMD Ryzen Master (overclock de CPU)'; D = 'Lo que aplica se pierde al reiniciar salvo que lo guardes en la BIOS. Un Curve Optimizer demasiado agresivo se ve como errores WHEA 19.' }
    @{ P = 'Extreme Tuning Utility'; Sev = 'Info'; T = 'Intel XTU (overclock y undervolt)'; D = 'Su servicio reaplica el perfil en cada arranque. En equipos con la protección de undervolt de Intel, el undervolt no se aplica.' }
    @{ P = 'ThrottleStop'; Sev = 'Info'; T = 'ThrottleStop (límites y undervolt)'; D = 'Si arranca con Windows, sus límites mandan sobre los de la BIOS.' }
    @{ P = 'Armoury Crate'; Sev = 'Bajo'; T = 'ASUS Armoury Crate'; D = 'Conocido por su peso en segundo plano (varios servicios, CPU, latencia DPC). Si sólo lo usas para el RGB, OpenRGB o SignalRGB pesan menos; los ventiladores se controlan desde la BIOS.' }
    @{ P = 'iCUE'; Sev = 'Bajo'; T = 'Corsair iCUE'; D = 'Consume CPU en segundo plano, más con muchos efectos RGB. Guarda los perfiles en la memoria del dispositivo y ciérralo, o desactívalo en Programas de inicio.' }
    @{ P = 'NZXT CAM'; Sev = 'Bajo'; T = 'NZXT CAM'; D = 'Su monitorización continua tiene un coste en CPU; ciérralo si no lo necesitas mientras juegas.' }
    @{ P = 'Razer Synapse'; Sev = 'Bajo'; T = 'Razer Synapse'; D = 'Varios servicios residentes. Guarda la configuración en el ratón y quítalo de Programas de inicio si no la cambias.' }
    @{ P = 'MSI Center|Dragon Center'; Sev = 'Bajo'; T = 'MSI Center'; D = 'Instala módulos y servicios que no siempre necesitas. Quita los que no uses desde el propio programa.' }
    @{ P = 'Wallpaper Engine'; Sev = 'Info'; T = 'Wallpaper Engine'; D = 'Gasta GPU con el escritorio a la vista; configúralo para pausarse con una aplicación en pantalla completa.' }
    @{ P = 'SmartByte'; Sev = 'Bajo'; T = 'SmartByte (reparte la red en equipos Dell)'; D = 'Muchos usuarios de Dell recuperaron velocidad de descarga al quitarlo. Desinstálalo desde Aplicaciones y prueba; si vuelve solo, lo reinstala Dell Update.' }
)

function Get-JuicerSoftwareFindings {
    param([string[]]$Installed = @(), [string[]]$Antivirus = @())
    $area = 'Programas'
    $out = @()
    foreach ($k in $script:KnownSoftware) {
        if (@($Installed | Where-Object { $_ -match $k.P }).Count -gt 0) { $out += New-JuicerFinding $area $k.Sev $k.T $k.D }
    }
    foreach ($av in @($Antivirus | Where-Object { $_ -and $_ -notmatch 'Defender' })) {
        $out += New-JuicerFinding $area 'Bajo' "Antivirus de terceros: $av" 'Si no lo elegiste tú, suele ser una prueba preinstalada. Analiza cada archivo que abre un juego, igual que Defender, y Defender ya protege. Si lo quitas, Defender se activa solo.'
    }
    $out
}

# The tab of the window where the network is looked at and put right, for the Go of these findings.
$script:HomeNetTab = 'TabRed'

# Adapters: what the backend's NetLinks gives (NetAdapters' will do, but it knows less). Route is the way out
# (DnsRoute); Setup, what the person said this PC is connected to (Get-JuicerSavedSetup); and Metered, whether
# Windows counts what this connection uses, only where a test is about to use the line.
function Get-JuicerNetworkFindings {
    param([AllowNull()][object[]]$Adapters = @(), [AllowNull()][hashtable]$Route, [string]$Setup = '', $Metered)
    $area = 'Red'
    $out = @()
    $known = @($Adapters | Where-Object { $_ })
    # A phone by USB is no network cable.
    $wired = @($known | Where-Object { -not $_.Wireless -and -not $_.Mobile })
    $way = Get-JuicerRouteLink $Route $known
    $idle = @(Get-JuicerDualLinkFindings $Route $known)
    $out += $idle
    foreach ($a in $wired) {
        # A low speed fixed by hand is told by the tweak that puts it right (reparar.tarjetared), and once is enough.
        if ($a.SpeedForced -ge 1 -and $a.SpeedForced -le 5) { continue }
        if ($null -ne $a.FullDuplex -and -not $a.FullDuplex) {
            $out += New-JuicerFinding $area 'Medio' "$($a.Name) está enlazada a medias (semidúplex)" 'El PC no puede enviar y recibir a la vez, y eso da retraso y pérdidas. Suele pasar cuando un lado tiene la velocidad fijada a mano y el otro no: mira la configuración del aparato al que llega el cable.'
            continue
        }
        if ($a.LinkSpeed -le 0) { continue }
        $device = if (-not $way -or $way.Guid -eq $a.Guid) { switch ($Setup) { 'Repetidor' { 'repetidor' } 'Mesh' { 'aparato mesh' } 'Plc' { 'PLC' } } } else { '' }
        if ($a.LinkSpeed -le 100000000) {
            $speed = Format-JuicerLinkSpeed $a.LinkSpeed
            $files = [int][Math]::Max(1, [Math]::Floor($a.LinkSpeed / 8e6 * 0.9))
            if ($a.MaxLinkMbps -gt 0 -and $a.MaxLinkMbps * 1000000 -le $a.LinkSpeed) {
                $out += New-JuicerFinding $area 'Info' "$($a.Name) va a $speed, lo máximo de su puerto" "No es un fallo. Las descargas no pasarán de unos $files MB/s."
            } elseif ($device) {
                $out += New-JuicerFinding $area 'Info' "El cable a tu $device va a $speed" "Muchos no dan más: no es una avería. Las descargas no pasarán de unos $files MB/s; para jugar sobra."
            } else {
                $out += New-JuicerFinding $area 'Bajo' "$($a.Name) está conectada a $speed" "Si el cable va a un repetidor o a un PLC, suele ser lo normal: muchos sólo llegan a eso. Si va directo al router, prueba otro cable (Cat 5e o mejor) u otro puerto: puede que falle un hilo. Limita las descargas a unos $files MB/s; para jugar sobra."
            }
        } elseif ($device -and $device -ne 'PLC') {
            $out += New-JuicerFinding $area 'Info' "Por cable hasta el $device; de ahí al router, normalmente por wifi" 'El cable sólo une tu PC con ese aparato. Si notas tirones, mide en «Mi red»: suelen estar en el otro tramo.' -Go $script:HomeNetTab
        } else {
            # With the traffic leaving by the wifi, a good cable is no good news.
            $out += New-JuicerFinding $area $(if ($idle.Count -gt 0) { 'Info' } else { 'Ok' }) ('{0}: por cable a {1:N1} Gb/s' -f $a.Name, ($a.LinkSpeed / 1e9))
        }
    }
    if ($known.Count -gt 0 -and @($known | Where-Object { -not $_.Wireless }).Count -eq 0) {
        $out += New-JuicerFinding $area 'Bajo' 'Conectado sólo por wifi' 'Para jugar online, un cable quita los picos de latencia (jitter) y las pérdidas que ningún ajuste de Windows arregla. Si no puedes cablear, mejor la red de 5 GHz cerca del router que la de 2,4 GHz.' -Go $script:HomeNetTab
    }
    if ($Metered -eq $true) { $out += New-JuicerFinding $area 'Info' 'Tu conexión está marcada como de uso medido' 'No se ocupará la línea si no lo pides.' }
    $out
}

# --- Reading the machine -----------------------------------------------------

# Events of one kind since a date, newest first and at most Max of them: a filter that can
# match more (a flood of one event) has to be split, or its older events are never seen.
# Null when the log cannot be read at all, so «no errors» never stands in for «could not look».
function Get-JuicerEvents {
    param([hashtable]$Filter, [int]$Max = 500)
    try {
        return , @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $Max -ErrorAction Stop)
    } catch {
        if ("$($_.FullyQualifiedErrorId) $_" -match 'NoMatchingEventsFound|NoMatchingProvidersFound|No se encontraron|No events|not an event provider') { return , @() }
        Write-Verbose "No se pudo leer el registro de eventos: $_"
        return $null
    }
}

function Get-JuicerInstalledPrograms {
    $names = @()
    foreach ($root in 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall') {
        foreach ($k in (Get-JuicerRegChildren $root)) {
            $n = Get-JuicerRegString (Read-JuicerReg "$root\$k" 'DisplayName')
            if ($n) { $names += $n }
        }
    }
    @($names | Select-Object -Unique)
}

function Get-JuicerTuningAudit {
    $out = @()
    $hw = Get-JuicerHardwareProfile
    $cpu = $hw.Cpu
    $bios = $null; $board = ''; $tpm = ''
    try {
        $b = Get-JuicerCimOnce 'Win32_BIOS'
        $bios = @{ Date = $b.ReleaseDate; Version = [string]$b.SMBIOSBIOSVersion }
        $bb = Get-JuicerCimOnce 'Win32_BaseBoard'
        $board = ('{0} {1}' -f $bb.Manufacturer, $bb.Product).Trim()
    } catch {
        $out += New-JuicerUnreadFinding 'Overclock y BIOS' 'No se ha podido leer la BIOS ni el modelo de la placa' $_
    }
    try { $tpm = [string]@(Get-JuicerTpm | ForEach-Object { $_.ManufacturerIdTxt })[0] } catch { Write-Verbose "Sin TPM: $_" }
    $out += Get-JuicerFirmwareFindings -Cpu $cpu -BiosDate $(if ($bios) { $bios.Date }) -BiosVersion $(if ($bios) { $bios.Version } else { '' }) -Board $board -TpmVendor $tpm -Laptop $hw.Laptop

    $plan = ''
    try { $plan = Get-JuicerActivePlan } catch { Write-Verbose "Sin plan activo: $_" }
    $max = ConvertFrom-JuicerPowerSetting (Invoke-JuicerNative 'powercfg.exe' @('/qh', 'SCHEME_CURRENT', 'SUB_PROCESSOR', 'PROCTHROTTLEMAX')).Output
    $boost = ConvertFrom-JuicerPowerSetting (Invoke-JuicerNative 'powercfg.exe' @('/qh', 'SCHEME_CURRENT', 'SUB_PROCESSOR', 'PERFBOOSTMODE')).Output
    $out += Get-JuicerPowerCapFindings $max $boost $plan (Test-JuicerOwnPlanSuits)

    if ($cpu.DualCcdX3D) {
        $driver = @(Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue | Where-Object { "$($_.Name) $($_.DisplayName)" -match 'V-?Cache' }).Count -gt 0 -or
        @(Get-Service -ErrorAction SilentlyContinue | Where-Object { "$($_.Name) $($_.DisplayName)" -match 'V-?Cache' }).Count -gt 0
        $gm = Read-JuicerReg 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
        $out += Get-JuicerX3dFindings -Cpu $cpu -Driver $driver -GameBar $hw.GameBar -ActivePlan $plan -GameModeOff ($gm -and $gm.Value -eq 0)
    }
    $out += Get-JuicerCpuTuningFindings $cpu
    $out
}

# What fine-tuning each Ryzen allows, and the one that pays off: a negative
# Curve Optimizer lowers voltage at each frequency, so the chip runs cooler
# and holds its boost longer. The X3D parts lock the multiplier, but from
# AGESA 1.2.0.8 (AM4) and on AM5 they accept Curve Optimizer.
function Get-JuicerCpuTuningFindings {
    param([hashtable]$Cpu)
    if (-not $Cpu -or $Cpu.Vendor -ne 'AMD' -or $Cpu.Mobile -or -not $Cpu.Name) { return @() }
    $area = 'Overclock y BIOS'
    $n = $Cpu.Name
    $test = ' Pruébalo con OCCT o CoreCycler durante horas: si aparecen errores WHEA o cierres, sube el valor (menos negativo) en ese núcleo.'
    if ($n -match 'Ryzen [3579] 5\d{3}X3D') {
        return (New-JuicerFinding $area 'Info' "Tu $n no admite overclock, pero sí Curve Optimizer" ("Con una BIOS de AGESA 1.2.0.8 o posterior, en PBO > Curve Optimizer: un valor negativo de -15 a -30 baja 5-10 °C y sostiene la frecuencia máxima más tiempo, que en un X3D es casi todo lo que se puede ganar." + $test))
    }
    if ($n -match 'Ryzen [3579] 7\d{3}X3D') {
        return (New-JuicerFinding $area 'Info' "Tu $n admite Curve Optimizer, no overclock" ("En la BIOS, PBO > Curve Optimizer, negativo de -15 a -30: menos temperatura y más tiempo a la frecuencia máxima. Subir la frecuencia o el PPT no está permitido en los 7000X3D." + $test))
    }
    if ($n -match 'Ryzen [3579] 9\d{3}X3D') {
        return (New-JuicerFinding $area 'Info' "Tu $n admite PBO completo y Curve Optimizer" ("A diferencia de los X3D anteriores, los 9000X3D dejan subir límites de potencia y frecuencia. Lo que más rinde por esfuerzo: Curve Optimizer negativo (-15 a -30) y, si la refrigeración aguanta, PBO con límites de placa." + $test))
    }
    if ($Cpu.Am4 -or $Cpu.Am5) {
        # Curve Optimizer arrived with Zen 3: the 1000 to 4000 series do not have it.
        if ($n -match 'Ryzen [3579] [1-4]\d{3}') { return @() }
        return (New-JuicerFinding $area 'Info' "Tu $n admite PBO y Curve Optimizer" ("Curve Optimizer negativo (de -10 a -30 por núcleo) en la BIOS suele dar más frecuencia sostenida con menos temperatura, sin tocar nada más. Si tu disipador va justo, el modo Eco (65 W o 105 W) pierde muy poco en juegos." + $test))
    }
    @()
}

function Get-JuicerGpuTuningAudit {
    $hw = Get-JuicerHardwareProfile
    $nv = @()
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (Test-Path -LiteralPath $smi) {
        $r = Invoke-JuicerNative $smi @('--query-gpu=name,power.limit,power.default_limit,pcie.link.width.current,pcie.link.width.max', '--format=csv,noheader,nounits') -TimeoutSec 8
        if ($r.Code -eq 0) { $nv = @(ConvertFrom-JuicerNvidiaQuery $r.Output) }
    }
    # NVIDIA's own check runs in Get-JuicerGraphicsAudit; the rest go by the
    # memory ranges Windows gave each card.
    $rebar = @(foreach ($g in @($hw.Gpus | Where-Object { $_.Discrete -and $_.Vendor -ne 'NVIDIA' })) {
            @{ Name = $g.Name; Arc = $g.Arc; On = (Test-JuicerRebarRanges (Get-JuicerGpuMemoryRanges $g.PnpId)) }
        })
    # The screen as it is now, not the most it can do: that is what the frame pacer works with.
    $hz = 0
    $vrrMax = 0
    try {
        $m = Get-JuicerPrimaryMonitor
        if ($m) {
            $hz = [int]$m.Display.Hz
            if ($m.Vrr) { $vrrMax = [int]$m.Vrr.Max }
        }
    } catch { Write-Verbose "Sin monitor: $_" }
    @(Get-JuicerGpuTuningFindings -Nvidia $nv -Rebar $rebar -Laptop $hw.Laptop) + @(Get-JuicerDriverAdvice $hw.Gpus -Hz $hz -VrrMax $vrrMax)
}

# How many, or -1 when the log cannot be read: that is not «none».
function Get-JuicerEventCount {
    param([hashtable]$Filter)
    $e = Get-JuicerEvents $Filter
    if ($null -eq $e) { return -1 }
    $e.Count
}

# When the graphics card was reset since a date, from the three places that tell:
# - System, «Display» 4101: Windows says the driver stopped answering and has recovered.
# - System, «nvlddmkm» 153: NVIDIA's driver says it reset the card, sometimes with no 4101.
# - Application, «Windows Error Reporting» 1001: the report of a LiveKernelEvent.
# @{ Times; Complete }. Complete is false when one could not be read; a PC without NVIDIA's driver has
# nothing to read there, which is not the same.
function Get-JuicerGpuIncidents {
    param([datetime]$Since)
    $found = @()
    $complete = $true
    foreach ($source in 'Display', 'nvlddmkm') {
        $ev = Get-JuicerEvents @{ LogName = 'System'; ProviderName = $source; Id = $(if ($source -eq 'Display') { 4101 } else { 153 }); StartTime = $Since }
        if ($null -eq $ev) { $complete = $false; continue }
        foreach ($e in $ev) { $found += @{ Time = [datetime]$e.TimeCreated; Ids = @() } }
    }
    # Every program that crashes leaves one of these too: more of them, so as not to miss the oldest.
    $ev = Get-JuicerEvents @{ LogName = 'Application'; ProviderName = 'Windows Error Reporting'; Id = 1001; StartTime = $Since } -Max 2000
    if ($null -eq $ev) { $complete = $false }
    else { foreach ($e in $ev) { $found += ConvertFrom-JuicerLiveKernelEvent @($e.Properties | ForEach-Object { $_.Value }) ([datetime]$e.TimeCreated) } }
    @{ Times = @(Merge-JuicerGpuIncidents @($found | Where-Object { $_ })); Complete = $complete }
}

function Get-JuicerStabilityAudit {
    $since = (Get-Date).AddDays(-30)
    $whea = @{}
    $wheaRead = $true
    # One query per error: corrected PCIe errors (17) can flood the log by the thousand on some
    # boards, and in a single query they would push the fatal ones out of the newest 500.
    foreach ($id in 18, 19, 47, 17) {
        $we = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Id = $id; StartTime = $since }
        if ($null -eq $we) { $wheaRead = $false } else { $whea[$id] = $we.Count }
    }
    $stops = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since }
    $codes = @(foreach ($e in @($stops | Where-Object { $_ })) {
            ConvertFrom-JuicerBugcheckText ((@($e.Properties | ForEach-Object { $_.Value }) -join ' ') + ' ' + $e.Message)
        })
    $power = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since }
    $slow = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = (Get-Date).AddDays(-7) }
    $gpu = Get-JuicerGpuIncidents $since
    # Nothing at all: the log is off, or damaged.
    if (-not $wheaRead -and $whea.Count -eq 0 -and $null -eq $stops -and $null -eq $power -and $gpu.Times.Count -eq 0) {
        return @(New-JuicerFinding 'Estabilidad' 'Info' 'No se pudo leer el registro de eventos del sistema.')
    }
    # One log that could not be read is enough: «sin errores» would be a guess.
    $incomplete = -not $wheaRead -or $null -eq $stops -or $null -eq $power -or $null -eq $slow -or -not $gpu.Complete
    $memOc = @((Get-JuicerHardwareProfile).Modules | Where-Object { $_.Speed -and $_.ConfiguredClockSpeed -gt $_.Speed + 100 }).Count -gt 0
    $unexpected = @($power | Where-Object { $_ }).Count
    $throttle = @($slow | Where-Object { $_ }).Count
    $resets = @($gpu.Times)
    $last = if ($resets.Count -gt 0) { $resets[-1] } else { $null }
    Get-JuicerStabilityFindings -Whea $whea -Bugchecks $codes -Unexpected $unexpected -Tdr $resets.Count -LastTdr $last -Throttle $throttle -MemoryOc $memOc -Incomplete $incomplete
}

# Only what Windows already knows: nothing is asked to the network.
function Get-JuicerNetworkAudit {
    $b = Get-JuicerBackend
    $links = $null
    $route = $null
    try {
        $links = & $b.NetLinks
        $route = & $b.DnsRoute
    } catch {
        Write-JuicerLog "Diagnóstico: sin los detalles de la red: $_"
    }
    $links = @($links | Where-Object { $_ })
    # The profile knows less about each adapter, but enough for the main thing.
    if ($links.Count -eq 0) { $links = @((Get-JuicerHardwareProfile).Adapters | Where-Object { $_ }) }
    $setup = Get-JuicerSavedSetup $route $links
    Get-JuicerNetworkFindings -Adapters $links -Route $route -Setup $setup
    if (@($links | Where-Object { -not $_.Wireless -and -not $_.Mobile }).Count -gt 0) {
        $drops = Read-JuicerLinkDrops
        $way = Get-JuicerRouteLink $route $links
        # What was said while going by the wifi is not what the cable goes to.
        Get-JuicerLinkDropFindings $drops $links -Setup $(if ($way -and -not $way.Wireless) { $setup } else { '' })
    }
    Get-JuicerEeeFollowUp
}

# --- Connection test --------------------------------------------------------------
#
# Only when asked for: it is the one part of the diagnosis that talks to the internet. It asks the router
# and a server of Cloudflare for an answer, some forty times each, and looks at how long they take, how
# much that changes and how many get lost. Both are asked at the same instants: a moment that is bad in
# both is what tells a problem at home from one further on, because a router often answers these questions
# late while what goes through it goes well. The questions carry nothing about the user or the PC.

$script:ConnectionTarget = '1.1.1.1'
$script:NetPairLateMs = 15.0         # our own choice: an answer this much over the median of its series is a bad one

# What it is going to do, to be shown before it starts.
function Get-JuicerConnectionNotice {
    "La prueba dura unos 10 segundos (algo más si la conexión falla o si vas por wifi) y sólo contacta con dos direcciones: tu router y $script:ConnectionTarget, un servidor público de Cloudflare. No envía ningún dato tuyo. Hazla sin descargas ni vídeos en marcha: lo que hagan otros aparatos de casa no se puede ver desde aquí."
}

# A series of answers (ms, $null for a lost one) in figures: @{ Sent; Received; Lost; LossPct; Median; Jitter; Max }.
# Jitter is the average change between one answer and the next, which is what a game feels as stutter.
function Get-JuicerPingStats {
    param([object[]]$Times)
    $all = @(if ($null -ne $Times) { $Times })
    $ok = @($all | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
    $steps = @(for ($i = 1; $i -lt $all.Count; $i++) {
            if ($null -ne $all[$i] -and $null -ne $all[$i - 1]) { [Math]::Abs([double]$all[$i] - [double]$all[$i - 1]) }
        })
    @{
        Sent = $all.Count; Received = $ok.Count; Lost = $all.Count - $ok.Count
        LossPct = $(if ($all.Count -gt 0) { [int][Math]::Round(100 * ($all.Count - $ok.Count) / $all.Count) } else { 0 })
        Median = $(if ($ok.Count -gt 0) { [Math]::Round((Get-JuicerExactMedian $ok), 1) }); Max = $(if ($ok.Count -gt 0) { [int]($ok | Measure-Object -Maximum).Maximum })
        Jitter = $(if ($steps.Count -gt 0) { [Math]::Round(($steps | Measure-Object -Average).Average, 1) } elseif ($ok.Count -gt 0) { 0.0 })
    }
}

# «2,3», «14»: tenths only where they tell something.
function Format-JuicerMs {
    param([double]$Ms)
    Format-JuicerNetNumber $Ms $(if ($Ms -lt 10) { 1 } else { 0 })
}

# «14 ms, varía 2,3 ms, sin pérdidas»
function Format-JuicerPingStats {
    param([hashtable]$Stats)
    $lost = if ($Stats.Lost -eq 0) { 'sin pérdidas' } else { "$($Stats.Lost) de $($Stats.Sent) perdidos" }
    '{0} ms, varía {1} ms, {2}' -f (Format-JuicerMs $Stats.Median), (Format-JuicerMs $Stats.Jitter), $lost
}

# Two series taken at the same instants (ms, $null for a lost one): in how many of them the answer was bad (lost, or
# NetPairLateMs over the median) in both, only in Near or only in Far. $null when one of them never answered.
function Get-JuicerPingPairs {
    param([AllowNull()][object[]]$Near, [AllowNull()][object[]]$Far)
    $a = Get-JuicerExactMedian $Near
    $b = Get-JuicerExactMedian $Far
    if ($null -eq $a -or $null -eq $b) { return $null }
    $r = @{ Both = 0; NearOnly = 0; FarOnly = 0 }
    for ($i = 0; $i -lt [Math]::Min($Near.Count, $Far.Count); $i++) {
        $n = $null -eq $Near[$i] -or [double]$Near[$i] -gt $a + $script:NetPairLateMs
        $f = $null -eq $Far[$i] -or [double]$Far[$i] -gt $b + $script:NetPairLateMs
        if ($n -and $f) { $r.Both++ } elseif ($n) { $r.NearOnly++ } elseif ($f) { $r.FarOnly++ }
    }
    $r
}

# What a quiet line says: @{ Id; Late; Slow }. Router and Internet are Get-JuicerPingStats, or null when that part was
# not measured; Pairs, Get-JuicerPingPairs.
#   Id    'Nadie' (nobody answered), 'SinInternet' (only the router did), 'Casa' (bad between the PC and the router),
#         'Fuera' (bad from there on), 'NoSeSabe' (bad, and the router does not answer), 'Lento' (steady, but the
#         router is far for a router) or 'Bien'
#   Late  the router answers this test late while what goes through it goes well: it is no fault
#   Slow  the router takes long, whatever else happens
# One lost answer in forty can be chance, so it takes two; the router should answer in one or two ms by cable
# and in a few by wifi. The limits are ours.
function Get-JuicerCalmVerdict {
    param([AllowNull()][hashtable]$Router, [AllowNull()][hashtable]$Internet, [AllowNull()][hashtable]$Pairs)
    $near = $Router -and $Router.Received -gt 0
    $far = $Internet -and $Internet.Received -gt 0
    $v = @{ Id = 'Bien'; Late = $false; Slow = $false }
    if (-not $far) {
        $v.Id = if ($near) { 'SinInternet' } else { 'Nadie' }
        return $v
    }
    $farBad = $Internet.Lost -ge 2 -or $Internet.Jitter -ge 10
    if (-not $near) {
        if ($farBad) { $v.Id = 'NoSeSabe' }
        return $v
    }
    if (-not $Pairs) {
        # Not taken at the same instants: only the totals can be compared.
        if ($Router.Lost -ge 2 -or $Router.Jitter -ge 5 -or $Router.Median -ge 15) { $v.Id = 'Casa' } elseif ($farBad) { $v.Id = 'Fuera' }
        return $v
    }
    $bad = $Pairs.Both + $Pairs.FarOnly
    $inside = $Pairs.Both -ge 2 -and $Pairs.Both * 2 -ge $bad
    # A connection that shakes all the time has no answer that stands out: then the two are compared by how much they vary.
    if (-not $inside -and $farBad -and $bad -lt 2) { $inside = $Router.Jitter -ge 5 -and $Router.Jitter * 2 -ge $Internet.Jitter }
    # Nothing goes past the router sooner than it gets to it: if internet answers first, the router was in no hurry.
    $lazy = [double]$Router.Median - [double]$Internet.Median -ge 1
    $v.Late = -not $inside -and ($Pairs.NearOnly -ge 2 -or $lazy)
    $v.Slow = $Router.Median -ge 15 -and -not $lazy
    if ($inside) { $v.Id = 'Casa' } elseif ($farBad) { $v.Id = 'Fuera' } elseif ($v.Slow) { $v.Id = 'Lento' }
    $v
}

# What has to be said about a router that does not answer, or answers late, so that nobody takes it for a fault.
function Get-JuicerRouterNotes {
    param([AllowNull()][hashtable]$Router, [AllowNull()][hashtable]$Internet, [hashtable]$Calm, [bool]$Vpn)
    $area = 'Conexión'
    if ($Vpn -or -not $Internet -or $Internet.Received -eq 0) { return }
    if (-not $Router) {
        New-JuicerFinding $area 'Info' 'No se ha podido medir hasta tu router' 'Windows no ha dado su dirección. Sólo quiere decir que no se puede separar lo que pasa dentro de casa de lo que pasa fuera.'
    } elseif ($Router.Received -eq 0) {
        New-JuicerFinding $area 'Info' 'Tu router no responde a esta prueba' 'Muchos la ignoran a propósito: no es un fallo ni una pérdida. Sólo quiere decir que no se puede separar lo que pasa dentro de casa de lo que pasa fuera.'
    } elseif ($Calm.Late) {
        New-JuicerFinding $area 'Info' 'Tu router contesta tarde o a ratos a esta prueba, pero lo que pasa por él va bien' 'No es un fallo: muchos dejan estas respuestas para el final.'
    }
}

# What to do when it fails between the PC and the router. Setup: what the person said this PC is connected to,
# '' when it was never asked. Band: the wifi's, '' when it is not known. Quiet: this PC was seen not using the line.
function Get-JuicerHomeFix {
    param($Wireless, [string]$Setup = '', [string]$Band = '', [bool]$Quiet)
    $others = if ($Quiet) { ' Este PC no estaba descargando nada; mira los demás aparatos de casa.' } else { ' Mira que nadie esté descargando o viendo vídeo en casa.' }
    $more = ' En «Mi red» tienes qué hacer, por orden.'
    if ($Setup -eq 'Movil') { return 'Internet te llega por un móvil, y su red varía por sí sola: ponlo junto a una ventana y, si vas por su wifi, únelo por USB.' + $more }
    if ($Setup -eq 'Repetidor') {
        if ($Wireless) { return 'Vas por un repetidor: prueba a conectarte al wifi del router, aunque veas menos rayas, y repite la prueba.' + $more }
        return 'Tu cable sólo llega al repetidor: de ahí al router se va por wifi, y ahí suele estar el fallo, no en el cable.' + $more
    }
    if ($Setup -eq 'Mesh') { return 'Vas por un aparato mesh: el tramo entre él y el router suele ir por wifi, y ahí suele estar el fallo.' + $more }
    if ($Setup -eq 'Plc') { return 'Vas por un PLC, que depende de la instalación eléctrica: enchúfalo a la pared, sin regleta.' + $more }
    if ($null -eq $Wireless) { return 'Si vas por wifi, prueba con un cable; si ya vas por cable, prueba otro cable y otro puerto del router.' + $others }
    if ($Wireless) {
        $closer = if (-not $Band) { ', acércate al router y usa la red de 5 GHz en vez de la de 2,4' } else { ', acércate al router' }
        return "Estás por wifi: prueba con un cable. Si no puedes$closer.$others"
    }
    if ($Setup -eq 'Router') { return "Estás por cable: prueba otro cable y otro puerto del router.$others" }
    "Estás por cable. Si ese cable llega a un repetidor, a un PLC o a un aparato mesh, lo normal es que falle el tramo entre ese aparato y el router, no tu cable: dilo en «Mi red» y te dice qué hacer. Si va directo al router, prueba otro cable y otro puerto.$others"
}

# «85 Mb/s de bajada, 3,2 Mb/s de subida»
function Format-JuicerLineUse {
    param([hashtable]$Use)
    "$(Format-JuicerMbps $Use.DownMbps) de bajada, $(Format-JuicerMbps $Use.UpMbps) de subida"
}

# Router and Internet are Get-JuicerPingStats, or null when that part was not measured. Route is the way
# out (the backend's DnsRoute). Wireless: whether that adapter is a wifi, or null when it is not known.
# Pairs, Get-JuicerPingPairs. Setup and Band, as in Get-JuicerHomeFix. Use, how much this PC was using the line
# meanwhile (Get-JuicerLineUse), and Windows, whether it was Windows that was downloading.
function Get-JuicerConnectionFindings {
    param($Router, $Internet, $Route, $Wireless, $Pairs, [string]$Setup = '', [string]$Band = '', $Use, $Windows)
    $area = 'Conexión'
    $out = @()
    $vpn = [bool]($Route -and $Route.Virtual)
    $calm = Get-JuicerCalmVerdict $Router $Internet $Pairs
    $near = $Router -and $Router.Received -gt 0
    if ($vpn) {
        $out += New-JuicerFinding $area 'Info' "Tu conexión sale por «$($Route.Name)», una VPN o un adaptador virtual" 'Lo que se ha medido incluye ese rodeo. Para saber cómo va tu línea, desconecta la VPN y repite la prueba.'
    }
    if ($near) { $out += New-JuicerFinding $area 'Info' "Hasta tu router: $(Format-JuicerPingStats $Router)" }
    if ($calm.Id -eq 'SinInternet') {
        $out += New-JuicerFinding $area 'Medio' "Internet ($script:ConnectionTarget) no ha respondido, y tu router sí" 'Si tampoco se abren las páginas web, el corte está de tu router hacia fuera: reinícialo y, si sigue, llama a tu operador. Si las páginas se abren, algo bloquea esta prueba (el operador, la VPN o un cortafuegos) y no hay nada que arreglar.'
        return $out
    }
    if ($calm.Id -eq 'Nadie') {
        $out += New-JuicerFinding $area 'Medio' 'No ha respondido nadie a la prueba' 'O no hay conexión, o algo la bloquea (un cortafuegos o una VPN). Si las páginas web se abren, es lo segundo: no se ha podido medir nada.'
        return $out
    }
    $out += New-JuicerFinding $area 'Info' "Hasta internet ($script:ConnectionTarget): $(Format-JuicerPingStats $Internet)" 'No es el servidor de tu juego, que puede estar más lejos: el tiempo que te marque el juego será otro.'
    $out += @(Get-JuicerRouterNotes $Router $Internet $calm $vpn)

    $busy = [bool]($Use -and $Use.Busy)
    $quiet = [bool]($Use -and -not $Use.Busy)
    if ($busy -and $calm.Id -ne 'Bien') {
        # Nobody else can be blamed while this PC itself was filling the line.
        $out += New-JuicerFinding $area 'Medio' "Este PC estaba usando internet durante la prueba ($(Format-JuicerLineUse $Use))" "Eso solo ya puede dar retraso. Para la descarga, el vídeo o la copia en la nube y repite la prueba: si entonces va bien, ya sabes qué era. $(Get-JuicerLineUseHint $Windows)"
    } elseif ($calm.Id -eq 'Casa') {
        $out += New-JuicerFinding $area 'Medio' 'El problema empieza dentro de casa, entre el PC y el router' (Get-JuicerHomeFix $Wireless $Setup $Band $quiet) -Go $script:HomeNetTab
    } elseif ($calm.Id -eq 'Lento') {
        $out += New-JuicerFinding $area 'Bajo' "Tu router tarda $(Format-JuicerMs $Router.Median) ms en contestar" 'Por cable directo suele ser menos de 2 y por wifi, unos pocos. Puede ser el wifi, un repetidor o un PLC de por medio.' -Go $script:HomeNetTab
    } elseif ($calm.Id -ne 'Bien') {
        $where = if ($calm.Id -eq 'NoSeSabe') { 'No se sabe si es dentro o fuera de casa.' } elseif ($Pairs) { 'En esos momentos tu router iba bien: está de ahí hacia fuera.' } else { 'Hasta tu router va bien: está de ahí hacia fuera.' }
        $again = if ($quiet) { 'Este PC no estaba descargando nada; mira los demás aparatos de casa y repite la prueba con todos parados.' } else { 'Repite la prueba sin descargas, vídeos ni copias en la nube en ningún aparato de casa.' }
        $out += New-JuicerFinding $area 'Medio' 'La conexión a internet es irregular' "$where $again Si sigue igual a distintas horas, es cosa de la línea o del operador: enséñale estas cifras."
    } else {
        $out += New-JuicerFinding $area 'Ok' 'Tu conexión va estable' 'Si aun así notas retraso en un juego, mira la región del servidor que tienes elegida, o si el fallo es del propio servidor.'
        if ($busy) { $out += New-JuicerFinding $area 'Info' "Y eso que este PC estaba usando internet ($(Format-JuicerLineUse $Use))" }
    }
    $out
}

# The router's address, to ask it: '' through a VPN, where the way out is the tunnel and not the router, and on a
# line with only IPv6, whose router has no address this can ask.
function Get-JuicerRouterAddress {
    param([AllowNull()][hashtable]$Route)
    if (-not $Route -or $Route.Virtual) { return '' }
    $ip = [string]$Route.Gateway
    if ($ip -match '^\d+(?:\.\d+){3}$' -and $ip -ne '0.0.0.0') { return $ip }
    ''
}

# The router and internet at the same instants, five times a second, and how much this PC used the line meanwhile:
# @{ Router; Internet; Pairs; Use; Before; After }. Router is null when there is no address to ask.
function Measure-JuicerCalm {
    param([string]$RouterIp, [string]$Guid, [int]$Count = 40)
    $b = Get-JuicerBackend
    $before = & $b.NetBytes $Guid
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $pings = & $b.PingPair @(@($RouterIp, $script:ConnectionTarget) | Where-Object { $_ }) $Count 200 ($Count * 200 + 1000)
    # Never less than the pings take: a fake that answers at once would make any traffic look huge.
    $seconds = [Math]::Max($Count * 0.2, $clock.Elapsed.TotalSeconds)
    $after = & $b.NetBytes $Guid
    $r = @{ Router = $null; Internet = $null; Pairs = $null; Use = (Get-JuicerLineUse $before $after $seconds); Before = $before; After = $after }
    $far = $pings[$script:ConnectionTarget]
    $r.Internet = Get-JuicerPingStats $far
    if ($RouterIp) {
        $near = $pings[$RouterIp]
        $r.Router = Get-JuicerPingStats $near
        $r.Pairs = Get-JuicerPingPairs $near $far
    }
    $r
}

# Runs the test: @{ Route; Router; Internet; Pairs; Use; Findings }. OnStatus is told what it is doing. The pings stop at
# nine seconds; by wifi, looking at its driver takes a few more.
function Invoke-JuicerConnectionTest {
    param([scriptblock]$OnStatus, [int]$Count = 40)
    $b = Get-JuicerBackend
    $route = $null
    try { $route = & $b.DnsRoute } catch { Write-JuicerLog "Prueba de conexión: sin la ruta de salida: $_" }
    $links = $null
    try { $links = & $b.NetLinks } catch { Write-Verbose "Sin adaptadores: $_" }
    $link = Get-JuicerRouteLink $route $links
    $wireless = if ($link) { [bool]$link.Wireless } else { $null }
    if (-not $link) {
        try {
            $cards = & $b.NetAdapters
            $card = @($cards | Where-Object { $_ -and $route -and $_.Name -eq $route.Name })
            if ($card.Count -gt 0) { $wireless = [bool]$card[0].Wireless }
        } catch { Write-Verbose "Sin adaptadores: $_" }
    }
    $router = Get-JuicerRouterAddress $route
    if ($OnStatus) { & $OnStatus $(if ($router) { "Midiendo a la vez hasta tu router ($router) y hasta internet ($script:ConnectionTarget)…" } else { "Midiendo hasta internet ($script:ConnectionTarget)…" }) }
    $m = Measure-JuicerCalm $router ([string]$(if ($route) { $route.Guid })) $Count
    $wlan = $null
    if ($wireless) {
        if ($OnStatus) { & $OnStatus 'Mirando tu wifi…' }
        $wlan = & $b.WlanInfo ([string]$route.Guid)
    }
    $windows = $null
    if ($m.Use -and $m.Use.Busy -and (Get-JuicerCalmVerdict $m.Router $m.Internet $m.Pairs).Id -ne 'Bien') { $windows = & $b.Downloading }
    $setup = Get-JuicerSavedSetup $route $links
    $say = @{
        Router = $m.Router; Internet = $m.Internet; Route = $route; Wireless = $wireless; Pairs = $m.Pairs; Use = $m.Use; Windows = $windows
        Setup = $setup; Band = $(if ($wlan) { [string]$wlan.Band } else { '' })
    }
    $f = @(Get-JuicerConnectionFindings @say)
    if ($wireless) { $f += @(Get-JuicerWifiFindings $wlan -Usb ([bool]($link -and $link.Usb)) -Drivers (Get-JuicerPnpDrivers) -Setup $setup) }
    elseif ($link) { $f += @(Get-JuicerCableErrorFindings $m.Before $m.After) }
    $f += @(Get-JuicerNetworkSuiteFindings (Get-JuicerInstalledPrograms))
    @{ Route = $route; Router = $m.Router; Internet = $m.Internet; Pairs = $m.Pairs; Use = $m.Use; Findings = @($f | Where-Object { $_ }) }
}

function Get-JuicerSoftwareAudit {
    $av = @()
    try {
        $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop | ForEach-Object { [string]$_.displayName })
    } catch {
        if (-not (Test-JuicerCimMissing $_)) { New-JuicerUnreadFinding 'Programas' 'No se ha podido leer qué antivirus tienes' $_ }
    }
    $programs = @(Get-JuicerInstalledPrograms)
    # A program with no installer: Windows only knows about it while it runs.
    if (@(Get-Process -Name 'ThrottleStop' -ErrorAction SilentlyContinue).Count -gt 0) { $programs += 'ThrottleStop' }
    Get-JuicerSoftwareFindings -Installed $programs -Antivirus $av
}

# --- Combinations ------------------------------------------------------------
#
# Advice that only exists because of what goes with what: the same graphics
# card is fine on one board and short of bandwidth on another; 8 GB of VRAM
# is enough at 1080p and not at 4K; a top card on an old processor wants a
# different kind of setting than on a new one.

# Cards wired with fewer than 16 PCIe lanes. On a PCIe 3.0 slot they get half
# (or a quarter) of the bandwidth they were designed for, and that shows the
# moment the VRAM fills and textures stream over the bus.
function Get-JuicerPcieLanes {
    param([string]$Name)
    if ($Name -match 'RX\s*(?:6500|6400)\b') { return 4 }
    if ($Name -match 'RTX\s*(?:3050|4060|5060)|RX\s*(?:5500|6600|6650|7600)\b|Arc(?:\(TM\))?\s*(?:A310|A380|B570|B580)') { return 8 }
    $null
}

# Why the slot the card sits in is PCIe 3.0 at most, from the processor and
# the board's chipset. Null when it is newer or cannot be told.
function Get-JuicerPcie3Reason {
    param([hashtable]$Cpu, [string]$Board = '')
    $n = [string]$Cpu.Name
    if ($Cpu.Vendor -eq 'AMD' -and -not $Cpu.Mobile) {
        # APU dies (Cezanne, Renoir, Picasso, Raven) and Zen/Zen+ only speak
        # 3.0, including the 5500 and 5700 that are APUs without graphics.
        if ($n -match 'Ryzen [3579] (?:[12]\d{3}|[2-5]\d{3}GT?|5500|5700)\b') { return "tu $n da como mucho PCIe 3.0" }
        if ($Cpu.Am4 -and $Board -match '\b(?:A320|B350|X370|B450|X470|A520)') { return "la placa ($Board) da PCIe 3.0 a la gráfica" }
    }
    if ($Cpu.Vendor -eq 'Intel' -and -not $Cpu.Mobile) {
        if ($n -match 'i[3579]-(?:[2-9]\d{3}|10\d{3})(?!\d)') { return "tu $n da como mucho PCIe 3.0" }
        # From the 11th generation on the graphics slot is the processor's own and gives 4.0 on every
        # board, H510 included.
    }
    $null
}

function Get-JuicerPcieFindings {
    param([object[]]$Gpus = @(), [hashtable]$Cpu, [string]$Board = '', [bool]$Laptop)
    if ($Laptop -or -not $Cpu) { return @() }
    $why = Get-JuicerPcie3Reason $Cpu $Board
    if (-not $why) { return @() }
    $out = @()
    foreach ($g in @($Gpus | Where-Object { $_.Discrete })) {
        $lanes = Get-JuicerPcieLanes $g.Name
        if ($lanes -eq 4) {
            $out += New-JuicerFinding 'Gráfica' 'Alto' "Tu $($g.Name) usa 4 líneas PCIe, y $why" 'Con PCIe 3.0 x4 tiene un cuarto del ancho de banda para el que se diseñó: en cuanto la VRAM se llena, los FPS se hunden. Texturas en bajo o medio para que nunca se llene, y Resizable BAR activado.'
        } elseif ($lanes -eq 8) {
            $out += New-JuicerFinding 'Gráfica' 'Medio' "Tu $($g.Name) usa 8 líneas PCIe, y $why" 'En PCIe 3.0 x8 tiene la mitad del ancho de banda de diseño. Casi no se nota mientras la VRAM no se llene; cuando se llena, la pérdida es mayor que en una placa PCIe 4.0. Mantén las texturas un escalón por debajo del máximo y activa Resizable BAR.'
        }
    }
    $out
}

# VRAM against the resolution of the main screen, with what the driver
# reports for the card (not the old 4 GB-capped WMI figure).
function Get-JuicerVramFindings {
    param([object[]]$Gpus = @(), [int]$Width, [int]$Height)
    $g = @($Gpus | Where-Object { $_.Discrete -and $_.Vram -gt 0 } | Sort-Object { $_.Vram } -Descending) | Select-Object -First 1
    if (-not $g -or $Width -le 0) { return @() }
    $gb = [int][Math]::Round($g.Vram / 1GB)
    $px = $Width * $Height
    $res = "${Width}×${Height}"
    if ($px -ge 3840 * 2160 * 0.9 -and $gb -le 10) {
        return (New-JuicerFinding 'Gráfica' 'Medio' "$gb GB de VRAM para jugar a $res" 'En 4K los juegos actuales piden 12 GB o más con texturas altas. Usa DLSS, FSR o XeSS (renderizan por debajo y caben en menos VRAM) y texturas en medio o alto.')
    }
    if ($px -ge 2560 * 1440 * 0.9 -and $gb -le 8) {
        return (New-JuicerFinding 'Gráfica' $(if ($gb -le 6) { 'Medio' } else { 'Info' }) "$gb GB de VRAM a $res" 'Justo para 1440p en juegos recientes: texturas en alto, no en ultra, y sin trazado de rayos al máximo. Cuando la VRAM se llena no bajan los FPS medios sino los mínimos: tirones al girar la cámara.')
    }
    if ($gb -le 4) {
        return (New-JuicerFinding 'Gráfica' 'Medio' "Sólo $gb GB de VRAM" 'Incluso a 1080p muchos juegos recientes piden 6-8 GB: texturas en bajo o medio. Es lo primero que hay que bajar si hay tirones.')
    }
    @()
}

# AMD APUs playing on their integrated graphics: its VRAM is a slice of the
# system RAM set in the BIOS (UMA Frame Buffer Size).
function Get-JuicerApuFindings {
    param([object[]]$Gpus = @(), [hashtable]$Cpu, [int64]$RamBytes)
    if (-not $Cpu -or $Cpu.Vendor -ne 'AMD' -or $Cpu.Mobile -or [string]$Cpu.Name -notmatch 'Ryzen [3579] \d{4}GT?\b') { return @() }
    if (@($Gpus | Where-Object { $_.Discrete }).Count -gt 0) { return @() }
    $igpu = @($Gpus | Where-Object { $_.Vendor -eq 'AMD' }) | Select-Object -First 1
    $ramGb = [int][Math]::Round($RamBytes / 1GB)
    $uma = if ($igpu -and $igpu.Vram -gt 0) { [int][Math]::Round($igpu.Vram / 1MB) } else { 0 }
    $want = if ($ramGb -ge 32) { '4 GB' } elseif ($ramGb -ge 16) { '2 o 4 GB' } else { '1 o 2 GB' }
    if ($uma -gt 0 -and $uma -lt 1024) {
        return (New-JuicerFinding 'Gráfica' 'Medio' "La gráfica integrada sólo tiene $uma MB reservados" "En la BIOS, «UMA Frame Buffer Size» (a veces en AMD CBS > NBIO > GFX): con $ramGb GB de RAM, pon $want. Muchos juegos van a tirones o no arrancan con 512 MB. Y para esta gráfica la RAM es su VRAM: dos módulos y lo más rápida que sostenga tu APU.")
    }
    New-JuicerFinding 'Gráfica' 'Info' 'Juegas con la gráfica integrada de tu APU' "Su VRAM sale de la RAM: dos módulos (doble canal) y la mayor velocidad estable cuentan más que ningún ajuste de Windows. En la BIOS, «UMA Frame Buffer Size» de $want con $ramGb GB de RAM."
}

# A rough tier per card and per processor, to tell when one holds back the
# other. 4 is the top of the current generations.
function Get-JuicerGpuTier {
    param([string]$Name)
    if ($Name -match 'RTX\s*(?:4080|4090|5080|5090)|RX\s*(?:7900|9070\s*XT)|RTX\s*(?:4070|5070)\s*Ti') { return 4 }
    if ($Name -match 'RTX\s*(?:3080|3090|4070|5070)|RX\s*(?:6800|6900|6950|7800|9070)') { return 3 }
    if ($Name -match 'RTX\s*(?:2070|2080|3060|3070|4060|5060)|RX\s*(?:5700|6600|6650|6700|6750|7600|7700|9060)|Arc(?:\(TM\))?\s*(?:A750|A770|B570|B580)') { return 2 }
    if ($Name -match 'GTX|RTX\s*(?:2060|3050)|RX\s*(?:4\d0|5[0-6]0|5500|5600|6400|6500)\b|Arc') { return 1 }
    0
}

function Get-JuicerCpuTier {
    param([hashtable]$Cpu)
    $n = [string]$Cpu.Name
    if (-not $n) { return 0 }
    if ($Cpu.X3D -or $n -match 'Ryzen [579] (?:7\d{3}|9\d{3})|i[79]-1[34]\d{3}|Ultra [79] 2\d{2}') { return 3 }
    if (($Cpu.Cores -gt 0 -and $Cpu.Cores -le 4) -or $n -match 'Ryzen [3579] [12]\d{3}|Ryzen [3579] 3\d{3}G|i[3579]-[2-8]\d{3}(?!\d)') { return 1 }
    2
}

function Get-JuicerBalanceFindings {
    param([object[]]$Gpus = @(), [hashtable]$Cpu)
    $g = @($Gpus | Where-Object { $_.Discrete }) | Select-Object -First 1
    if (-not $g -or -not $Cpu -or $Cpu.Mobile) { return @() }
    $gt = Get-JuicerGpuTier $g.Name
    $ct = Get-JuicerCpuTier $Cpu
    if ($gt -ge 3 -and $ct -eq 1) {
        return (New-JuicerFinding 'Gráfica' 'Medio' "Tu $($g.Name) va sobrada para tu $($Cpu.Name)" 'En muchos juegos el procesador marcará los FPS, sobre todo a 1080p. Aprovecha la gráfica donde no cuesta CPU: más resolución (1440p/4K, DLDSR o VSR), DLAA o FSR nativo en vez de reescalar, calidad alta. Reescalar más no dará más FPS, y la generación de fotogramas suaviza pero no quita los tirones del procesador. Un límite de FPS a lo que tu CPU sostiene deja los frametimes planos.')
    }
    if ($gt -eq 1 -and $ct -eq 3) {
        return (New-JuicerFinding 'Gráfica' 'Info' "Tu $($Cpu.Name) va sobrado para tu $($g.Name)" 'Casi siempre limitará la gráfica: lo que da FPS es bajar la resolución interna (DLSS, FSR o XeSS en calidad o equilibrado), sombras y efectos. Lo que carga el procesador (distancia de dibujado, población, física) puedes subirlo casi gratis.')
    }
    @()
}

# Laptops whose internal screen is drawn by the integrated graphics while the
# dedicated card renders the game (Optimus, hybrid): every frame is copied
# across, which costs FPS and adds latency. Many gaming laptops have a MUX
# switch to wire the screen to the dedicated card.
$script:LaptopGpuApps = [ordered]@{
    Alienware = 'Alienware Command Center o la BIOS (desactivar Hybrid Graphics)'; ASUS = 'Armoury Crate (Modo GPU: Ultimate)'
    Lenovo = 'Legion Space o Lenovo Vantage (desactivar el modo híbrido)'; 'MSI|Micro-Star' = 'MSI Center (GPU Switch: Discrete Graphics Mode)'
    HP = 'OMEN Gaming Hub (modo de gráficos: Discreto)'; Acer = 'NitroSense o PredatorSense'
    Dell = 'la BIOS (desactivar Hybrid Graphics), si tu modelo lo permite'; Gigabyte = 'Gigabyte Control Center'; Razer = 'Razer Synapse (GPU Mode)'
}

function Get-JuicerOptimusFindings {
    param([object[]]$Gpus = @(), [object[]]$Displays = @(), [bool]$Laptop, [string]$Maker = '')
    if (-not $Laptop) { return @() }
    $dgpu = @($Gpus | Where-Object { $_.Discrete }) | Select-Object -First 1
    $panel = @($Displays | Where-Object { $_.Primary }) | Select-Object -First 1
    if (-not $dgpu -or -not $panel -or -not $panel.Adapter) { return @() }
    $a = Get-JuicerGpuTraits $panel.Adapter
    if ($a.Discrete -or $a.Vendor -notin 'Intel', 'AMD') { return @() }
    $brand = @($script:LaptopGpuApps.Keys | Where-Object { $Maker -match $_ }) | Select-Object -First 1
    $where = if ($brand) { " En tu portátil se cambia en $($script:LaptopGpuApps[$brand]); pide reiniciar." } else { ' Se cambia en la app de control del fabricante o en la BIOS; pide reiniciar.' }
    New-JuicerFinding 'Gráfica' 'Info' "La pantalla la dibuja la $($a.Name), no la $($dgpu.Name)" ("Es el modo híbrido (Optimus): la dedicada renderiza y cada fotograma se copia a la integrada, con algo menos de FPS y algo más de latencia. Si tu portátil tiene conmutador MUX o «Advanced Optimus», el modo de sólo la dedicada lo quita, a cambio de batería.$where Juega enchufado y con el modo de rendimiento del fabricante. Un monitor externo en un puerto conectado a la dedicada también lo evita.")
}

# Everything above, with what it needs read once.
function Get-JuicerComboAudit {
    $hw = Get-JuicerHardwareProfile
    $out = @()
    $board = ''; $maker = ''
    try { $bb = Get-CimInstance Win32_BaseBoard -ErrorAction Stop; $board = ('{0} {1}' -f $bb.Manufacturer, $bb.Product).Trim() } catch { Write-Verbose "Sin placa: $_" }
    try { $maker = [string](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).Manufacturer } catch { Write-Verbose "Sin fabricante: $_" }
    $displays = @()
    try { $displays = @(Get-JuicerDisplays) } catch { Write-Verbose "Sin pantallas: $_" }
    $main = @($displays | Where-Object { $_.Primary }) | Select-Object -First 1
    $out += Get-JuicerPcieFindings $hw.Gpus $hw.Cpu $board $hw.Laptop
    if ($main) { $out += Get-JuicerVramFindings $hw.Gpus ([int]$main.Width) ([int]$main.Height) }
    $out += Get-JuicerApuFindings $hw.Gpus $hw.Cpu $hw.RamBytes
    $out += Get-JuicerBalanceFindings $hw.Gpus $hw.Cpu
    $out += Get-JuicerOptimusFindings $hw.Gpus $displays $hw.Laptop $maker
    $out
}

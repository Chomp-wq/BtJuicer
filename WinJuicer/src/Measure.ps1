# Before and after: what the changes did to this PC, in numbers. The first
# measurement is kept as the starting point (taken on its own just before
# anything is applied for the first time) and every later one is compared
# with it. Boot time comes from Windows' own record of each boot, so it only
# changes after a restart; memory and processes depend on what is open, so
# they compare fairly only when both were measured the same way. On a laptop it
# also keeps the battery's health and the last resume from sleep, and every
# explicit measurement times how fast the desktop answers (a File Explorer window
# and Notepad, three runs each, the median): that one is only compared between
# measurements taken on the same power source, because a laptop on battery
# runs slower by design.

function Get-JuicerMetricsPath { Join-Path (Get-JuicerHome) 'medidas.json' }

# Windows times every boot (Diagnostics-Performance, event 100): to the
# desktop (Main) and then until startup programs settle (Post). The latest ones, newest first.
# When is when Windows wrote it down, a minute or two after the boot itself, Start.
function Get-JuicerBoots {
    param([int]$Max = 5)
    foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents $Max -ErrorAction Stop)) {
        $data = @{}
        foreach ($d in ([xml]$e.ToXml()).Event.EventData.Data) { $data[$d.Name] = $d.'#text' }
        $start = $e.TimeCreated.AddMilliseconds(-[int]$data.BootTime)
        try { if ($data.BootStartTime) { $start = [datetime]$data.BootStartTime } } catch { Write-Verbose "Hora de arranque ilegible: $_" }
        @{ Total = [int]$data.BootTime; Main = [int]$data.MainPathBootTime; Post = [int]$data.BootPostBootTime; When = $e.TimeCreated; Start = $start }
    }
}

function Get-JuicerLastBoot { @(Get-JuicerBoots 1)[0] }

# The kind of each boot (System, Kernel-Boot, event 27): $true for a Fast Startup one (type 1), $false for a
# full one (type 0). Restarting always gives a full one and shutting down does not, so without this
# two restarts would be compared with two hybrid boots. Boots: from Get-JuicerBoots.
function Get-JuicerBootKinds {
    param([object[]]$Boots = @())
    $kinds = @($null) * $Boots.Count
    if ($Boots.Count -gt 0) {
        $first = @($Boots | ForEach-Object { [datetime]$_.Start } | Sort-Object)[0].AddMinutes(-3)
        $ev = Get-JuicerEvents @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Boot'; Id = 27; StartTime = $first }
        for ($i = 0; $i -lt $Boots.Count; $i++) {
            foreach ($e in @($ev | Where-Object { $_ })) {
                if ([Math]::Abs(([datetime]$e.TimeCreated - [datetime]$Boots[$i].Start).TotalMinutes) -gt 3) { continue }
                $type = @($e.Properties | Where-Object { $_ })[0]
                if ($type -and $type.Value -in 0, 1) { $kinds[$i] = ([int]$type.Value -eq 1); break }
            }
        }
    }
    , $kinds
}

# Responsiveness opens and closes real windows for a few seconds, so only the measurements the
# person asks for do it (not the one taken silently before the first change).
function Get-JuicerMetrics {
    param([string]$Label = 'Medida', [switch]$Responsiveness)
    $m = @{ Date = (Get-Date).ToString('s'); Label = $Label }
    if (-not (Test-JuicerWindows)) { return $m }
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $m.RamUsed = [int64]($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) * 1KB
        $m.UptimeMin = [int]((Get-Date) - $os.LastBootUpTime).TotalMinutes
    } catch { Write-Verbose "Sin memoria: $_" }
    try {
        # One boot says little: the same PC takes a few seconds more or less each time. So the last five are kept.
        $boots = @(Get-JuicerBoots 5)
        if ($boots.Count -gt 0) {
            $m.BootMs = $boots[0].Total; $m.BootDate = $boots[0].When.ToString('s')
            $kinds = Get-JuicerBootKinds $boots
            $m.BootSamples = @(for ($i = 0; $i -lt $boots.Count; $i++) {
                    $s = @{ Ms = $boots[$i].Total; Date = $boots[$i].Start.ToString('s') }
                    if ($null -ne $kinds[$i]) { $s.Fast = $kinds[$i] }
                    $s
                })
        }
    } catch { Write-Verbose "Sin tiempo de arranque: $_" }
    # Whether Fast Startup was on when measuring: it tells which kind of boot a shutdown-and-start
    # gives, for when the kind of each boot could not be read.
    try {
        $hb = Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
        if ($null -ne $hb -and $null -ne $hb.Value) { $m.FastStartup = ([int]$hb.Value -ne 0) }
    } catch { Write-Verbose "Sin inicio rápido: $_" }
    try { $m.PowerSource = Get-JuicerPowerSource } catch { Write-Verbose "Sin fuente de energía: $_" }
    $lap = Get-JuicerLaptopMetrics
    foreach ($k in @($lap.Keys)) { $m[$k] = $lap[$k] }
    if ($Responsiveness) {
        $resp = Invoke-JuicerResponsiveness
        if ($resp) {
            if ($null -ne $resp.ExplorerMs) { $m.ExplorerMs = [int]$resp.ExplorerMs }
            if ($null -ne $resp.NotepadMs) { $m.NotepadMs = [int]$resp.NotepadMs }
        }
    }
    $m.Processes = @(Get-Process -ErrorAction SilentlyContinue).Count
    $m.Services = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' }).Count
    try { $m.Startup = @(Get-JuicerStartupItems | Where-Object { $_.Enabled }).Count } catch { Write-Verbose "Sin inicio: $_" }
    try {
        $d = [IO.DriveInfo]::new($env:SystemDrive)
        $m.DiskFree = [int64]$d.AvailableFreeSpace
    } catch { Write-Verbose "Sin espacio libre: $_" }
    $m
}

# Callers wrap it in @(): with one measurement it comes back as just that one.
function Read-JuicerMetrics {
    $path = Get-JuicerMetricsPath
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $data = ConvertTo-JuicerHashtable ([IO.File]::ReadAllText($path) | ConvertFrom-Json)
        @($data | Where-Object { $_ -is [hashtable] })
    } catch {
        Write-JuicerLog "medidas.json dañado, se ignora: $_"
    }
}

# The starting point and the last few: enough to compare, never a growing file.
function Save-JuicerMetrics {
    param([Parameter(Mandatory)][hashtable]$Metrics, [switch]$Reset)
    $list = @(if (-not $Reset) { Read-JuicerMetrics })
    $list += $Metrics
    if ($list.Count -gt 10) { $list = @($list[0]) + @($list | Select-Object -Last 9) }
    Write-JuicerTextAtomic (Get-JuicerMetricsPath) (ConvertTo-JuicerJson $list)
}

# Called before applying anything: the first time, that is the «before».
function Save-JuicerBaseline {
    if (@(Read-JuicerMetrics).Count -gt 0) { return }
    try { Save-JuicerMetrics (Get-JuicerMetrics 'Antes de aplicar ajustes') } catch { Write-JuicerLog "No se pudo medir antes de aplicar: $_" }
}

function Format-JuicerMetricValue {
    param([double]$Value, [string]$Unit)
    switch ($Unit) {
        's' { '{0:N1} s' -f ($Value / 1000) }
        'ms' { '{0:N0} ms' -f $Value }
        '%' { '{0:N0} %' -f $Value }
        'B' { Format-JuicerBytes ([int64][Math]::Abs($Value)) }
        default { '{0:N0}' -f $Value }
    }
}

function Format-JuicerMetricDelta {
    param([double]$Before, [double]$After, [string]$Unit)
    $d = $After - $Before
    $sign = if ($d -lt 0) { '−' } elseif ($d -gt 0) { '+' } else { '' }
    '{0} → {1} ({2}{3})' -f (Format-JuicerMetricValue $Before $Unit), (Format-JuicerMetricValue $After $Unit), $sign, (Format-JuicerMetricValue ([Math]::Abs($d)) $Unit)
}

# The boots of a measurement, @{ Ms; Date; Kind }, only the ones after a date when it is given. The files
# of older versions have a single one. Kind is 'True', 'False' or '' (not known).
function Get-JuicerBootSamples {
    param([hashtable]$Metrics, $Since)
    $all = @($Metrics.BootSamples | Where-Object { $_ -is [hashtable] -and $null -ne $_.Ms })
    if ($all.Count -eq 0 -and $null -ne $Metrics.BootMs) { $all = @(@{ Ms = $Metrics.BootMs; Date = $Metrics.BootDate }) }
    foreach ($s in $all) {
        if ($Since -and $s.Date -and ([datetime]$s.Date) -le ([datetime]$Since)) { continue }
        @{ Ms = [double]$s.Ms; Date = $s.Date; Kind = [string]$s.Fast }
    }
}

# «entre 24 y 31 s»
function Format-JuicerBootRange {
    param([object[]]$Samples)
    $v = @($Samples | ForEach-Object { [double]$_.Ms } | Sort-Object)
    'entre {0:N0} y {1:N0} s' -f ($v[0] / 1000), ($v[-1] / 1000)
}

# The boot line. A verdict takes three boots on each side and no overlap between them: anything less is
# what one boot varies from the next. Changed: when the first change was applied; the boots before it
# say nothing about it.
function Get-JuicerBootComparison {
    param([Parameter(Mandatory)][hashtable]$Before, [Parameter(Mandatory)][hashtable]$After, $Changed)
    $area = 'Antes y después'
    $name = 'Arranque'
    $again = 'Reinicia el equipo, espera un par de minutos y vuelve a medir. Windows cronometra cada arranque, y hacen falta tres para poder compararlos.'
    if (-not $Changed) { $Changed = $Before.Date }
    # PowerShell 7 reads the dates back from JSON as DateTime, 5.1 as text.
    if ($Before.BootDate -and $After.BootDate -and ([datetime]$After.BootDate) -eq ([datetime]$Before.BootDate)) {
        return New-JuicerFinding $area 'Info' ('{0}: {1:N1} s, todavía el mismo arranque' -f $name, ([double]$After.BootMs / 1000)) $again
    }
    $old = @(Get-JuicerBootSamples $Before)
    $new = @(Get-JuicerBootSamples $After $Changed)
    if ($new.Count -eq 0) {
        return New-JuicerFinding $area 'Info' ('{0}: {1:N1} s, todavía sin ningún arranque después de los cambios' -f $name, ([double]$After.BootMs / 1000)) $again
    }
    # Full boots with full ones, hybrid with hybrid: the kind both sides have, and more of afterwards. More
    # boots only help when they are of the kind the first measurement has.
    $redo = @{ False = 'Reinicia el equipo'; True = 'Apaga el equipo y vuelve a encenderlo (sin usar Reiniciar)' }
    $best = 'False'
    if (@($old | Where-Object { $_.Kind }).Count -gt 0 -and @($new | Where-Object { $_.Kind }).Count -gt 0) {
        $best = $null; $most = 0
        # With Fast Startup off there will be no more hybrid boots: they only count if there are enough already.
        $noHybrid = $After.FastStartup -eq $false -and @($new | Where-Object { $_.Kind -eq 'True' }).Count -lt 3
        foreach ($k in 'False', 'True') {
            if ($k -eq 'True' -and $noHybrid) { continue }
            $n = [Math]::Min(@($old | Where-Object { $_.Kind -eq $k }).Count, @($new | Where-Object { $_.Kind -eq $k }).Count)
            if ($n -gt $most) { $best = $k; $most = $n }
        }
        if (-not $best) {
            $was = if (@($old | Where-Object { $_.Kind -eq 'False' }).Count -gt 0) { 'False' } else { 'True' }
            $how = if ($was -eq 'True' -and $noHybrid) { 'Los de la medida inicial fueron rápidos (tras apagar, con Inicio rápido) y ahora Inicio rápido está apagado: no habrá más de ese tipo. Para seguir el arranque desde aquí, pulsa «Nueva medida inicial».' } else { "Unos son arranques completos (tras reiniciar) y otros rápidos (tras apagar), que son bastante más cortos. $($redo[$was]) tres veces, espera un par de minutos y vuelve a medir." }
            return New-JuicerFinding $area 'Info' ('{0}: {1}. No es comparable: los arranques no son del mismo tipo' -f $name, (Format-JuicerMetricDelta (Get-JuicerMedian @($old | ForEach-Object { $_.Ms })) (Get-JuicerMedian @($new | ForEach-Object { $_.Ms })) 's')) $how
        }
        $old = @($old | Where-Object { $_.Kind -eq $best })
        $new = @($new | Where-Object { $_.Kind -eq $best })
    } elseif ($null -ne $Before.FastStartup -and $null -ne $After.FastStartup -and [bool]$Before.FastStartup -ne [bool]$After.FastStartup) {
        # Without the kind of each one, the switch of each day is the only clue.
        $kind = { param($on) if ($on) { 'con Inicio rápido (arranque híbrido tras apagar)' } else { 'sin Inicio rápido (arranque completo)' } }
        return New-JuicerFinding $area 'Info' ('{0}: {1}. No es comparable: los dos arranques no son del mismo tipo' -f $name, (Format-JuicerMetricDelta $Before.BootMs $After.BootMs 's')) "La medida inicial se tomó $(& $kind ([bool]$Before.FastStartup)) y esta $(& $kind ([bool]$After.FastStartup)). Un arranque híbrido es bastante más corto que uno completo. Reiniciar (no apagar) siempre hace un arranque completo."
    }
    $b = [double](Get-JuicerMedian @($old | ForEach-Object { $_.Ms })); $a = [double](Get-JuicerMedian @($new | ForEach-Object { $_.Ms }))
    $title = '{0}: {1}' -f $name, (Format-JuicerMetricDelta $b $a 's')
    if ($new.Count -lt 3) {
        $left = 3 - $new.Count
        return New-JuicerFinding $area 'Info' $title "$(if ($left -eq 1) { 'Falta un arranque' } else { "Faltan $left arranques" }) para poder decirlo: de uno a otro varía unos segundos sin que cambie nada. $($redo[$best]), espera un par de minutos y vuelve a medir."
    }
    if ($old.Count -lt 3) {
        return New-JuicerFinding $area 'Info' $title "La medida inicial sólo tiene $(Format-JuicerCount $old.Count 'arranque' 'arranques') de este tipo, y de uno a otro varía unos segundos sin que cambie nada: no basta para decir si ha mejorado."
    }
    $was = $old | ForEach-Object { $_.Ms } | Measure-Object -Minimum -Maximum
    $is = $new | ForEach-Object { $_.Ms } | Measure-Object -Minimum -Maximum
    $spread = "Antes, $(Format-JuicerBootRange $old) en $($old.Count) arranques; ahora, $(Format-JuicerBootRange $new) en $($new.Count)."
    $small = $b -gt 0 -and [Math]::Abs($a - $b) / $b -le 0.05
    if (-not $small -and $is.Maximum -lt $was.Minimum) { return New-JuicerFinding $area 'Ok' $title $spread }
    if (-not $small -and $is.Minimum -gt $was.Maximum) { return New-JuicerFinding $area 'Bajo' $title $spread }
    New-JuicerFinding $area 'Info' $title "Está dentro de lo que varía de un arranque a otro. $spread"
}

# One finding per number that both measurements have. Lower is better for
# all of them except free disk space. A line that cannot be judged fairly stays 'Info', with why.
function Compare-JuicerMetrics {
    param([Parameter(Mandatory)][hashtable]$Before, [Parameter(Mandatory)][hashtable]$After, $Changed)
    $area = 'Antes y después'
    $since = ([datetime]$Before.Date).ToString('g')
    $out = @(New-JuicerFinding $area 'Info' "Comparado con la medida del $since ($($Before.Label))")
    $rows = @(
        @{ Key = 'BootMs' }
        @{ Key = 'Startup'; Name = 'Programas, tareas y servicios de inicio'; Unit = ''; Higher = $false; Noise = 0 }
        # Uptime: they grow for a while after a boot, whatever was applied.
        @{ Key = 'Processes'; Name = 'Procesos en marcha'; Unit = ''; Higher = $false; Noise = 0.03; Uptime = $true }
        @{ Key = 'Services'; Name = 'Servicios en marcha'; Unit = ''; Higher = $false; Noise = 0.02; Uptime = $true }
        @{ Key = 'RamUsed'; Name = 'Memoria en uso'; Unit = 'B'; Higher = $false; Noise = 0.05; Uptime = $true }
        @{ Key = 'DiskFree'; Name = "Espacio libre en $env:SystemDrive"; Unit = 'B'; Higher = $true; Noise = 0.01 }
        # Desktop responsiveness: only fair on the same power source (Power).
        @{ Key = 'ExplorerMs'; Name = 'Abrir una ventana del Explorador'; Unit = 'ms'; Higher = $false; Noise = 0.1; Power = $true }
        @{ Key = 'NotepadMs'; Name = 'Abrir el Bloc de notas'; Unit = 'ms'; Higher = $false; Noise = 0.1; Power = $true }
        # Laptop: how long the last resume from sleep took (a new event, not the same one) and how worn the battery is.
        @{ Key = 'ResumeMs'; Name = 'Última reanudación de la suspensión'; Unit = 's'; Higher = $false; Noise = 0.1; Date = 'ResumeDate' }
        @{ Key = 'BatteryPct'; Name = 'Salud de la batería'; Unit = '%'; Higher = $true; Noise = 0.01 }
    )
    $sources = @{ AC = 'enchufado'; DC = 'con batería' }
    $sameSource = $Before.PowerSource -and $After.PowerSource -and ([string]$Before.PowerSource -eq [string]$After.PowerSource)
    $skippedPower = $false
    $fresh = { param($u) [int]$u -le 30 }
    $mixedUptime = $null -ne $Before.UptimeMin -and $null -ne $After.UptimeMin -and (& $fresh $Before.UptimeMin) -ne (& $fresh $After.UptimeMin)
    foreach ($r in $rows) {
        if ($null -eq $Before[$r.Key] -or $null -eq $After[$r.Key]) { continue }
        if ($r.Key -eq 'BootMs') { $out += Get-JuicerBootComparison $Before $After $Changed; continue }
        if ($r.Power -and -not $sameSource) { $skippedPower = $true; continue }
        # The same event is not a new measurement.
        if ($r.Date -and $Before[$r.Date] -and $After[$r.Date] -and ([datetime]$After[$r.Date]) -eq ([datetime]$Before[$r.Date])) { continue }
        $b = [double]$Before[$r.Key]; $a = [double]$After[$r.Key]
        $change = if ($b -ne 0) { ($a - $b) / [Math]::Abs($b) } else { $a - $b }
        $better = if ($r.Higher) { $a -gt $b } else { $a -lt $b }
        $sev = if ([Math]::Abs($change) -le $r.Noise) { 'Info' } elseif ($better) { 'Ok' } else { 'Bajo' }
        $why = ''
        if ($r.Uptime -and $mixedUptime) {
            $sev = 'Info'
            $why = 'No es comparable: una medida se tomó recién encendido y la otra no. Para compararlas bien, mide las dos veces recién reiniciado y con todo cerrado.'
        }
        $out += New-JuicerFinding $area $sev ('{0}: {1}' -f $r.Name, (Format-JuicerMetricDelta $b $a $r.Unit)) $why
    }
    if ($skippedPower) {
        $was = if ($sources[[string]$Before.PowerSource]) { $sources[[string]$Before.PowerSource] } else { 'sin saber la fuente de energía' }
        $now = if ($sources[[string]$After.PowerSource]) { $sources[[string]$After.PowerSource] } else { 'sin saber la fuente de energía' }
        $out += New-JuicerFinding $area 'Info' 'La fluidez del escritorio no se compara: se midió con otra fuente de energía' "La medida inicial se tomó $was y esta $now. Con batería el portátil rinde menos a propósito, así que el resultado no sería justo. Vuelve a medir $was, o empieza una medida inicial nueva."
    } elseif ($null -eq $Before.ExplorerMs -and $null -eq $Before.NotepadMs -and ($null -ne $After.ExplorerMs -or $null -ne $After.NotepadMs)) {
        $out += New-JuicerFinding $area 'Info' 'La medida inicial no incluye la fluidez del escritorio' 'Pulsa «Nueva medida inicial» antes de aplicar ajustes y compárala después: la prueba abre y cierra una ventana del Explorador y el Bloc de notas tres veces cada uno, y guarda la mediana.'
    } elseif ($null -ne $Before.NotepadMs -and $null -eq $After.NotepadMs -and $null -ne $After.ExplorerMs) {
        $out += New-JuicerFinding $area 'Info' 'El Bloc de notas no se ha podido medir' 'Con uno ya abierto, la prueba no abre otro: ciérralo y vuelve a medir.'
    } elseif ($null -eq $Before.NotepadMs -and $null -ne $After.NotepadMs) {
        $out += New-JuicerFinding $area 'Info' 'La medida inicial no tiene el tiempo del Bloc de notas' 'Estaba abierto al medir, o la hizo una versión anterior de Win Juicer. Para compararlo, pulsa «Nueva medida inicial».'
    }
    $out
}

# When the first change still applied after a date was made, or that date when there is none.
function Get-JuicerFirstChange {
    param($Since)
    $first = $null
    try {
        $journal = Read-JuicerJournal
        foreach ($e in $journal) {
            if (-not $e.AppliedAt) { continue }
            $at = [datetime]$e.AppliedAt
            if ($at -ge [datetime]$Since -and ($null -eq $first -or $at -lt $first)) { $first = $at }
        }
    } catch { Write-Verbose "Sin diario: $_" }
    if ($first) { $first } else { [datetime]$Since }
}

# What the «Medir» buttons do: the first time, keep the starting point; after
# that, measure and compare with it. Callers wrap it in @().
function Invoke-JuicerMeasure {
    param([switch]$Reset)
    $list = @(Read-JuicerMetrics)
    $first = $Reset -or $list.Count -eq 0
    $now = Get-JuicerMetrics -Label $(if ($first) { 'Medida inicial' } else { 'Medida' }) -Responsiveness
    if ($first) {
        Save-JuicerMetrics $now -Reset:$Reset
        return (New-JuicerFinding 'Antes y después' 'Info' 'Medida inicial guardada' 'Aplica los ajustes, reinicia, espera un par de minutos y vuelve a medir: verás cuánto han cambiado los procesos y la memoria, y tras tres reinicios, el arranque. En un portátil, mide siempre con la misma fuente de energía (enchufado o con batería).')
    }
    Save-JuicerMetrics $now
    Compare-JuicerMetrics $list[0] $now (Get-JuicerFirstChange $list[0].Date)
}

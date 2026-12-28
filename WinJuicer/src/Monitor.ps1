# What the monitor is and what it can do, from the EDID it hands Windows:
# brand and model, variable refresh (FreeSync, HDMI 2.1 VRR) with its range,
# HDR and its brightness. What the EDID does not carry, such as whether
# backlight strobing (ELMB, DyAc…) exists or is on, is told by brand, as
# something to look for in the monitor's own menu.
#
# G-Sync with a module cannot be told apart from Windows; on NVIDIA, a
# FreeSync or Adaptive-Sync monitor is used as «G-Sync Compatible».

$script:PnpBrands = @{
    AUS = 'ASUS'; BNQ = 'BenQ'; GSM = 'LG'; SAM = 'Samsung'; SEC = 'Samsung'; ACR = 'Acer'; DEL = 'Dell'; AOC = 'AOC'; MSI = 'MSI'
    GBT = 'Gigabyte'; HPN = 'HP'; HWP = 'HP'; LEN = 'Lenovo'; VSC = 'ViewSonic'; PHL = 'Philips'; SNY = 'Sony'; XMI = 'Xiaomi'
    AOR = 'AORUS'; IVM = 'iiyama'; NEC = 'NEC'; EIZ = 'EIZO'; HKC = 'HKC'; KTC = 'KTC'; MSF = 'Microsoft'
}

# Backlight strobing by brand: what it is called in the monitor's menu.
$script:StrobeNames = @{
    ASUS = 'ELMB (o ELMB Sync, que funciona junto con la VRR)'; BenQ = 'DyAc'; LG = 'Motion Blur Reduction (1ms MBR)'
    Acer = 'VRB (Visual Response Boost)'; MSI = 'Anti Motion Blur (MPRT)'; Gigabyte = 'Aim Stabilizer (o Aim Stabilizer Sync)'
    AORUS = 'Aim Stabilizer (o Aim Stabilizer Sync)'; AOC = 'MBR (Motion Blur Reduction)'; ViewSonic = 'PureXP'; Dell = 'Motion Blur Reduction'
}

# The short form for running text («usado con DyAc»). Cutting the long name at its first
# space left «Motion», «Anti» or «Aim», which mean nothing on their own.
$script:StrobeShortNames = @{
    ASUS = 'ELMB'; BenQ = 'DyAc'; LG = 'Motion Blur Reduction'; Acer = 'VRB'; MSI = 'Anti Motion Blur'
    Gigabyte = 'Aim Stabilizer'; AORUS = 'Aim Stabilizer'; AOC = 'MBR'; ViewSonic = 'PureXP'; Dell = 'Motion Blur Reduction'
}

function Get-JuicerStrobeShortName {
    param([string]$Brand)
    if ($Brand -and $script:StrobeShortNames.Contains($Brand)) { return $script:StrobeShortNames[$Brand] }
    'estroboscopio'
}

# Everything worth knowing in one EDID, or null if it is not one.
function ConvertFrom-JuicerEdidInfo {
    param([byte[]]$Edid)
    $native = ConvertFrom-JuicerEdid $Edid
    if (-not $native) { return $null }
    $w = ([int]$Edid[8] -shl 8) -bor $Edid[9]
    $vendor = -join @(([char](64 + (($w -shr 10) -band 31))), ([char](64 + (($w -shr 5) -band 31))), ([char](64 + ($w -band 31))))
    $info = @{
        Vendor = $vendor; Brand = $(if ($script:PnpBrands.Contains($vendor)) { $script:PnpBrands[$vendor] } else { $vendor })
        Name = ''; Width = $native.Width; Height = $native.Height; RangeMin = 0; RangeMax = 0
        FreeSync = $false; FreeSyncMin = 0; FreeSyncMax = 0; HdmiVrrMin = 0; HdmiVrrMax = 0; Hdr10 = $false; MaxNits = 0
    }
    foreach ($d in 54, 72, 90, 108) {
        if ($Edid[$d] -ne 0 -or $Edid[$d + 1] -ne 0) { continue }
        switch ($Edid[$d + 3]) {
            0xFC {
                $chars = foreach ($i in ($d + 5)..($d + 17)) { if ($Edid[$i] -eq 0x0A) { break }; [char]$Edid[$i] }
                $info.Name = (-join @($chars)).Trim()
            }
            0xFD {
                # EDID 1.4 adds 255 to the rates when the offset flags say so.
                $min = [int]$Edid[$d + 5]; $max = [int]$Edid[$d + 6]
                if ($Edid[$d + 4] -band 0x02) { $max += 255 }
                if (($Edid[$d + 4] -band 0x03) -eq 0x03) { $min += 255 }
                $info.RangeMin = $min; $info.RangeMax = $max
            }
        }
    }
    # CTA-861 extensions: their data blocks carry FreeSync, HDMI and HDR.
    for ($e = 1; $e -le $Edid[126] -and ($e + 1) * 128 -le $Edid.Count; $e++) {
        $b = 128 * $e
        if ($Edid[$b] -ne 0x02) { continue }
        $end = $b + [int]$Edid[$b + 2]
        $i = $b + 4
        while ($i -lt $end -and $i -lt $b + 127) {
            $tag = $Edid[$i] -shr 5; $len = $Edid[$i] -band 31
            $p = $i + 1
            if ($tag -eq 3 -and $len -ge 3) {
                $oui = [int]$Edid[$p] -bor ([int]$Edid[$p + 1] -shl 8) -bor ([int]$Edid[$p + 2] -shl 16)
                $x = $p + 3
                if ($oui -eq 0x00001A) {
                    # AMD's block: version, then minimum and maximum refresh.
                    $info.FreeSync = $true
                    if ($len -ge 7) { $info.FreeSyncMin = [int]$Edid[$x + 2]; $info.FreeSyncMax = [int]$Edid[$x + 3] }
                } elseif ($oui -eq 0xC45DD8 -and $len -ge 10) {
                    # HDMI Forum block: bytes 9 and 10 counting its header, as Linux and edid-decode read them.
                    # VRRmin in 6 bits, 0 without VRR; VRRmax in 10, 0 for «up to the rate of the mode».
                    $info.HdmiVrrMin = $Edid[$x + 5] -band 0x3F
                    $info.HdmiVrrMax = (([int]$Edid[$x + 5] -band 0xC0) -shl 2) -bor $Edid[$x + 6]
                }
            } elseif ($tag -eq 7 -and $len -ge 2 -and $Edid[$p] -eq 6) {
                # HDR static metadata: bit 2 of the EOTFs is PQ, HDR10's.
                $info.Hdr10 = [bool]($Edid[$p + 1] -band 0x04)
                if ($len -ge 4 -and $Edid[$p + 3] -gt 0) { $info.MaxNits = [int][Math]::Round(50 * [Math]::Pow(2, $Edid[$p + 3] / 32)) }
            }
            $i += 1 + $len
        }
    }
    $info
}

# Variable refresh and its range, from whichever block announced it. Hz is the rate the monitor runs
# at, for the HDMI ones that only say «up to the rate of the mode». Min and Max are 0 when the range is
# not known.
function Get-JuicerVrrRange {
    param([hashtable]$Info, [int]$Hz)
    if (-not $Info) { return $null }
    if ($Info.FreeSync -and $Info.FreeSyncMax -gt $Info.FreeSyncMin -and $Info.FreeSyncMin -gt 0) { return @{ Min = $Info.FreeSyncMin; Max = $Info.FreeSyncMax; Kind = 'FreeSync'; Trusted = $true } }
    # HDMI allows a minimum up to 48 and a maximum of 100 or more. With other figures the block is read
    # or written wrong: there is VRR, and its range is not said.
    $hdmiTop = if ($Info.HdmiVrrMax -gt 0) { [int]$Info.HdmiVrrMax } else { $Hz }
    if ($Info.HdmiVrrMin -gt 0 -and $Info.HdmiVrrMin -le 48 -and $hdmiTop -gt $Info.HdmiVrrMin -and ($Info.HdmiVrrMax -eq 0 -or $Info.HdmiVrrMax -ge 100)) {
        return @{ Min = $Info.HdmiVrrMin; Max = $hdmiTop; Kind = 'HDMI 2.1 VRR' }
    }
    if ($Info.FreeSync -and $Info.RangeMax -gt $Info.RangeMin) { return @{ Min = $Info.RangeMin; Max = $Info.RangeMax; Kind = 'FreeSync' } }
    if ($Info.FreeSync) { return @{ Min = 0; Max = 0; Kind = 'FreeSync' } }
    if ($Info.HdmiVrrMin -gt 0) { return @{ Min = 0; Max = 0; Kind = 'HDMI 2.1 VRR' } }
    $null
}

# The VRR top to cap the frame pacer with, or 0. Only the range from AMD's
# FreeSync block is trusted for that: the HDMI Forum block and the generic range
# limits often stop below modes a monitor does run with VRR, and a wrong top
# would lower every game's rate. A top far below the refresh (under 60 %) is
# taken as a misread, not as the range.
function Get-JuicerVrrTop {
    param([hashtable]$Monitor)
    if (-not $Monitor -or -not $Monitor.Vrr -or -not $Monitor.Vrr.Trusted) { return 0 }
    $max = [int]$Monitor.Vrr.Max
    $hz = if ($Monitor.Display) { [int]$Monitor.Display.Hz } else { 0 }
    if ($max -le 0 -or ($hz -gt 0 -and $max -lt 0.6 * $hz)) { return 0 }
    $max
}

# --- How each monitor is used --------------------------------------------
#
# The EDID says what a monitor can do, not what its owner turned on: ELMB,
# DyAc and the like live in the monitor's own menu. So the owner says it,
# once per monitor, and the limiter and the advice follow it. Automatico
# means variable refresh when the monitor announces it, fixed otherwise.

$script:MonitorModes = [ordered]@{
    Automatico  = 'Automático: frecuencia variable si el monitor la anuncia'
    VRR         = 'Frecuencia variable (G-SYNC / FreeSync)'
    Estrobo     = 'Estroboscopio sin VRR (ELMB, DyAc, VRB, Aim Stabilizer, ULMB…)'
    EstroboSync = 'Estroboscopio con VRR (ELMB Sync, Aim Stabilizer Sync)'
    Fijo        = 'Frecuencia fija, sin VRR ni estroboscopio'
}

function Get-JuicerMonitorModes { $script:MonitorModes }

function Get-JuicerMonitorModesPath { Join-Path (Get-JuicerHome) 'monitores.json' }

# The monitor's hardware id from its device path (AUS27B1 in
# \\?\DISPLAY#AUS27B1#…) and its model name: the same monitor on another
# port or another day keeps its mode.
function Get-JuicerMonitorKey {
    param([hashtable]$Monitor)
    $id = ''
    $parts = @(([string]$Monitor.Display.MonitorId) -split '#')
    if ($parts.Count -ge 2) { $id = $parts[1] }
    $name = if ($Monitor.Info -and $Monitor.Info.Name) { [string]$Monitor.Info.Name } else { [string]$Monitor.Display.Monitor }
    if (-not $id -and -not $name) { return 'principal' }
    "$id|$name"
}

function Read-JuicerMonitorModes {
    $path = Get-JuicerMonitorModesPath
    if (-not (Test-Path -LiteralPath $path)) { return @{} }
    try {
        $data = ConvertTo-JuicerHashtable ([IO.File]::ReadAllText($path) | ConvertFrom-Json)
        if ($data -is [hashtable]) { return $data }
    } catch {
        Write-JuicerLog "monitores.json dañado, se ignora: $_"
    }
    @{}
}

# Panel names of OLED monitors (the EDID rarely says «OLED»). Families, not a full list: the
# owner can always say it by hand (Set-JuicerMonitorOled) and that wins either way. The second line,
# 2025's, takes the whole name: their LCD sisters differ in a letter or two (AW3425DWM, AW2725DM, MAG 322URDF).
$script:OledNames = 'OLED|WOLED|QD-?OLED|PG32UCDM|PG27UCDM|PG27AQDM|PG27AQDP|PG34WCDM|XG27AQDMG|27GR95QE|27GS95QE|32GS95UE|45GR95QE|G(60|80|85)SD|G95SC|AW3225QF|AW3423|MAG\s*271QPX|MPG\s*321URX|271QRX|FO27Q|FO32U' +
    '|\b(27|32|45)GX\d{3}[AB]\b|\b(27|32)2URX\b|G(60|81)SF\b|AW3425DW\b|AW2725(DF?|Q)\b'

# DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY: internal, embedded DisplayPort, embedded UDI and LVDS, that is, the
# panel of a laptop or an all-in-one. Windows gives the first one signed or unsigned.
function Test-JuicerInternalOutput {
    param($Technology)
    if ($null -eq $Technology) { return $false }
    [int64]$Technology -in 2147483648, -2147483648, 11, 13, 6
}

# Whether a display is the PC's own panel, matching its device path (\\?\DISPLAY#GSM5B7F#5&2d3b&0&UID4353#{…})
# with the instance name WMI gives (DISPLAY\GSM5B7F\5&2d3b&0&UID4353_0). $false when it is not known.
function Test-JuicerInternalDisplay {
    param([string]$MonitorId, [object[]]$Connections = @())
    $p = $MonitorId -split '#'
    if ($p.Count -lt 3) { return $false }
    $name = 'DISPLAY\{0}\{1}' -f $p[1], $p[2]
    foreach ($c in @($Connections | Where-Object { $_ })) {
        if (([string]$c.InstanceName -replace '_\d+$', '') -eq $name) { return (Test-JuicerInternalOutput $c.VideoOutputTechnology) }
    }
    $false
}

function Test-JuicerOledName {
    param([string]$Name)
    [bool]($Name -match $script:OledNames)
}

# The owner's say about OLED for this monitor: $true, $false, or $null (go by the name).
function Get-JuicerMonitorOledOverride {
    param([hashtable]$Monitor)
    if (-not $Monitor) { return $null }
    $e = (Read-JuicerMonitorModes)[(Get-JuicerMonitorKey $Monitor)]
    if ($e -is [hashtable] -and $e.ContainsKey('Oled') -and $e.Oled -is [bool]) { return [bool]$e.Oled }
    $null
}

function Test-JuicerMonitorOled {
    param([hashtable]$Monitor)
    $o = Get-JuicerMonitorOledOverride $Monitor
    if ($null -ne $o) { return $o }
    [bool]($Monitor -and $Monitor.Info -and (Test-JuicerOledName ([string]$Monitor.Info.Name)))
}

# Oled: $true or $false is the owner's word; $null goes back to guessing by the name.
function Set-JuicerMonitorOled {
    param([Parameter(Mandatory)][hashtable]$Monitor, $Oled)
    $all = Read-JuicerMonitorModes
    $key = Get-JuicerMonitorKey $Monitor
    $e = if ($all[$key] -is [hashtable]) { $all[$key] } else { @{} }
    if ($null -eq $Oled) { $e.Remove('Oled') } else { $e.Oled = [bool]$Oled }
    if (-not $e.ContainsKey('Name')) { $e.Name = $(if ($Monitor.Info -and $Monitor.Info.Name) { "$($Monitor.Info.Brand) $($Monitor.Info.Name)" } else { [string]$Monitor.Display.Monitor }) }
    if ($e.ContainsKey('Mode') -or $e.ContainsKey('Oled')) { $all[$key] = $e } else { $all.Remove($key) }
    Write-JuicerTextAtomic (Get-JuicerMonitorModesPath) (ConvertTo-JuicerJson $all)
    Test-JuicerMonitorOled $Monitor
}

function Get-JuicerMonitorMode {
    param([hashtable]$Monitor)
    if (-not $Monitor) { return 'Automatico' }
    $e = (Read-JuicerMonitorModes)[(Get-JuicerMonitorKey $Monitor)]
    if ($e -is [hashtable] -and $script:MonitorModes.Contains([string]$e.Mode)) { return [string]$e.Mode }
    'Automatico'
}

function Set-JuicerMonitorMode {
    param([Parameter(Mandatory)][hashtable]$Monitor, [Parameter(Mandatory)][string]$Mode)
    $key = @($script:MonitorModes.Keys | Where-Object { $_ -eq $Mode })
    if ($key.Count -eq 0) { throw "Modo de monitor desconocido: $Mode. Valen: $(@($script:MonitorModes.Keys) -join ', ')." }
    $all = Read-JuicerMonitorModes
    # Whatever else was said about this monitor (Oled) stays.
    $e = if ($all[(Get-JuicerMonitorKey $Monitor)] -is [hashtable]) { $all[(Get-JuicerMonitorKey $Monitor)] } else { @{} }
    $e.Mode = $key[0]
    $e.Name = $(if ($Monitor.Info -and $Monitor.Info.Name) { "$($Monitor.Info.Brand) $($Monitor.Info.Name)" } else { [string]$Monitor.Display.Monitor })
    $all[(Get-JuicerMonitorKey $Monitor)] = $e
    Write-JuicerTextAtomic (Get-JuicerMonitorModesPath) (ConvertTo-JuicerJson $all)
    $Monitor.Mode = $key[0]
    $Monitor.Use = Resolve-JuicerMonitorUse $Monitor
    $key[0]
}

# What the monitor really does: VRR, EstroboSync, Estrobo or Fijo.
function Resolve-JuicerMonitorUse {
    param([hashtable]$Monitor)
    if (-not $Monitor) { return 'Fijo' }
    $mode = if ($Monitor.Mode) { [string]$Monitor.Mode } else { Get-JuicerMonitorMode $Monitor }
    if ($mode -eq 'Automatico') { if ($Monitor.Vrr) { return 'VRR' } else { return 'Fijo' } }
    $mode
}

# Each display with what its EDID says and how its owner uses it. Windows only.
function Get-JuicerMonitors {
    $displays = @(Get-JuicerDisplays)
    $connections = @()
    if ($displays.Count -gt 0) {
        try { $connections = @(Get-JuicerCimOnce 'WmiMonitorConnectionParams' 'root/wmi') } catch { Write-Verbose "Sin el tipo de conexión de las pantallas: $_" }
    }
    foreach ($d in $displays) {
        $path = ConvertTo-JuicerEdidKey $d.MonitorId
        $edid = if ($path) { Read-JuicerReg $path 'EDID' }
        $info = if ($edid) { ConvertFrom-JuicerEdidInfo ([byte[]]$edid.Value) }
        $m = @{ Display = $d; Info = $info; Vrr = (Get-JuicerVrrRange $info ([int]$d.Hz)); Internal = (Test-JuicerInternalDisplay ([string]$d.MonitorId) $connections) }
        $m.Mode = Get-JuicerMonitorMode $m
        $m.Use = Resolve-JuicerMonitorUse $m
        $m
    }
}

function Get-JuicerPrimaryMonitor {
    $all = @(Get-JuicerMonitors)
    $p = @($all | Where-Object { $_.Display.Primary })
    if ($p.Count -gt 0) { return $p[0] }
    if ($all.Count -gt 0) { return $all[0] }
    $null
}

function Format-JuicerMonitor {
    param([hashtable]$Monitor)
    $i = $Monitor.Info; $d = $Monitor.Display
    $name = if ($i -and $i.Name) { "$($i.Brand) $($i.Name)" } elseif ($i) { $i.Brand } elseif ($d.Monitor) { $d.Monitor } else { 'Pantalla' }
    $parts = @("$($d.MaxHz) Hz")
    # The real rate, when it is not the round number Windows shows.
    if ($d.ExactHz -gt 0 -and [Math]::Abs([double]$d.ExactHz - [int]$d.Hz) -ge 0.005) { $parts += ('ahora a {0:N3} Hz reales' -f [double]$d.ExactHz) }
    if ($Monitor.Vrr) {
        $r = if ($Monitor.Vrr.Max -gt 0) { " $($Monitor.Vrr.Min)–$($Monitor.Vrr.Max) Hz" + $(if ($Monitor.Vrr.Max -ge 2 * $Monitor.Vrr.Min) { ' con LFC' } else { ' sin LFC' }) } else { '' }
        $parts += "$($Monitor.Vrr.Kind)$r"
    } else {
        $parts += 'sin VRR anunciada'
    }
    if ($i -and $i.Hdr10) { $parts += $(if ($i.MaxNits) { "HDR10 (~$($i.MaxNits) nits)" } else { 'HDR10' }) }
    if ($Monitor.Mode -and $Monitor.Mode -ne 'Automatico') {
        $strobe = Get-JuicerStrobeShortName $(if ($i) { $i.Brand })
        $parts += $(switch ($Monitor.Mode) {
                'VRR' { 'usado con VRR' }
                'Estrobo' { "usado con $strobe, sin VRR" }
                'EstroboSync' { "usado con $strobe y VRR" }
                'Fijo' { 'usado a frecuencia fija' }
            })
    }
    '{0}: {1}' -f $name, ($parts -join ', ')
}

# What to do with this monitor, used the way its owner uses it, and this
# graphics card. GpuVendor is NVIDIA, AMD or Intel; Games are measured games
# (Application, Low1, AvgFps, Fps90), to say whether strobing holds. Build is Windows': Auto HDR and
# the calibration app came with 11.
function Get-JuicerMonitorFindings {
    param([object[]]$Monitors, [string]$GpuVendor, [object[]]$Games = @(), [int]$Build = 22000)
    $out = @()
    foreach ($m in $Monitors) {
        if (-not $m.Info) { continue }
        $i = $m.Info; $d = $m.Display
        $title = Format-JuicerMonitor $m
        $oled = Test-JuicerMonitorOled $m
        # The rate it runs at, as the frame pacer reads it: strobing often only works under the top one.
        $hz = if ([int]$d.Hz -gt 0) { [int]$d.Hz } else { [int]$d.MaxHz }
        $use = Resolve-JuicerMonitorUse $m
        $rates = @($d.RefreshRates | Where-Object { $_ })
        # The panel of a laptop has no menu of its own: nothing to look for in it.
        $internal = [bool]$m.Internal
        $cap = Get-JuicerFpsCap $hz $use $null $(if ($m.Vrr) { [int]$m.Vrr.Min } else { 0 }) $rates 0 (Get-JuicerVrrTop $m)
        $strobe = if ($script:StrobeNames.Contains($i.Brand)) { $script:StrobeNames[$i.Brand] } else { 'el estroboscopio' }
        $vrrHow = switch ($GpuVendor) {
            'NVIDIA' { "En el Panel de control de NVIDIA > Configurar G-SYNC, actívalo «para pantalla completa y en ventana» (si sale «no validado», actívalo igualmente). Después, en Administrar la configuración 3D: Sincronización vertical «Activada» y, en los juegos, desactivada. En juegos con NVIDIA Reflex, actívalo (On; On + Boost si limita el procesador)." }
            'AMD' { 'En AMD Software > Juegos > Pantalla, activa AMD FreeSync; Enhanced Sync desactivado y la sincronización vertical de los juegos desactivada.' }
            'Intel' { 'En Intel Graphics Software > Pantalla, activa Adaptive Sync.' }
            default { 'Actívala en el panel de tu gráfica.' }
        }
        $osd = if ($internal) { 'En un portátil no hay menú de monitor: se activa en el panel de la gráfica.' } else { 'Comprueba también que FreeSync/Adaptive-Sync está activado en el menú del propio monitor: muchos vienen con ella apagada.' }
        switch ($use) {
            'VRR' {
                $out += New-JuicerFinding 'Monitor' 'Info' $title ("Lo usas con frecuencia variable: sin cortes ni tirones de VSync aunque los FPS no lleguen a los Hz. $vrrHow $osd Ritmo: $($cap.Fps) FPS, para no salir nunca del rango (Juegos > Frame pacer lo pone por juego).")
                if (-not $m.Vrr) {
                    $out += New-JuicerFinding 'Monitor' 'Bajo' 'Has dicho que usas VRR, pero el monitor no la anuncia' 'Por DisplayPort puede funcionar igualmente. Si el panel de la gráfica no ofrece G-SYNC/FreeSync para este monitor, cambia el modo a «Frecuencia fija» en el frame pacer: el ritmo y los consejos cambian.'
                }
            }
            'EstroboSync' {
                $out += New-JuicerFinding 'Monitor' 'Info' $title ("Lo usas con $strobe y frecuencia variable a la vez. $vrrHow Límite: $($cap.Fps) FPS. El estroboscopio sigue a cada fotograma, así que el parpadeo se nota más cuanto más bajan los FPS: mantente cerca de los Hz, y si en un juego caes a menudo muy por debajo, mejor VRR sin estrobo.")
            }
            'Estrobo' {
                $out += New-JuicerFinding 'Monitor' 'Info' $title ("Lo usas con ${strobe}: el movimiento más nítido posible, a frecuencia fija. Para que cada destello muestre un fotograma nuevo, el límite va exacto a los Hz ($($cap.Fps) FPS) con la sincronización vertical$(if ($GpuVendor -eq 'NVIDIA') { ' forzada; Win Juicer lo pone así por juego' } else { '; Win Juicer pone el límite, y la sincronización la activas tú en el panel de tu gráfica o en el juego' }). Si el juego no llega a los Hz, el estrobo enseña cada fotograma repetido como un salto.")
                $out += New-JuicerFinding 'Monitor' 'Info' "Cómo sacarle partido $(if ($script:StrobeShortNames.Contains($i.Brand)) { "a $(Get-JuicerStrobeShortName $i.Brand)" } else { 'al estroboscopio' })" ('El estroboscopio suele funcionar sólo a ciertas frecuencias, y a menudo no a la máxima: si la opción sale gris, baja un escalón los Hz. El overdrive, en el nivel que el monitor asocia al estrobo (normalmente el intermedio): uno alto deja imágenes dobles. Baja el brillo de la habitación, no el del monitor: el estrobo ya le quita bastante.')
                foreach ($g in $Games) {
                    $c = Get-JuicerFpsCap $hz 'Estrobo' $g 0 $rates
                    if ($c.Warn) { $out += New-JuicerFinding 'Monitor' 'Medio' "$($g.Application) no sostiene $hz FPS con el estroboscopio" $c.Warn }
                }
            }
            default {
                if ($m.Vrr) {
                    $out += New-JuicerFinding 'Monitor' 'Info' $title "Tiene $($m.Vrr.Kind), pero lo usas a frecuencia fija. Sin VRR, cada fotograma tiene que esperar al siguiente refresco: o VSync con límite a $hz FPS (imagen limpia, algo más de latencia) o sin VSync (menos latencia, con cortes). Si no es a propósito, elige «Frecuencia variable» en el frame pacer y actívala: $vrrHow"
                } else {
                    $try = if ($internal) { 'Si el panel de tu gráfica ofrece G-SYNC, FreeSync o Adaptive Sync para esta pantalla, actívalo' } else { 'Si su menú tiene «FreeSync» o «Adaptive-Sync», actívalo (por DisplayPort puede funcionar aunque no lo anuncie)' }
                    $out += New-JuicerFinding 'Monitor' 'Info' $title "No anuncia FreeSync ni VRR de HDMI. $try y elige «Frecuencia variable» en el frame pacer. Sin VRR hay dos opciones: sin VSync y sin límite (menos latencia, con cortes en la imagen) o VSync con un límite de $hz FPS (imagen limpia, algo más de latencia)."
                }
            }
        }
        if ($m.Vrr -and $use -in 'VRR', 'EstroboSync' -and $m.Vrr.Min -gt 0 -and $m.Vrr.Max -lt 2 * $m.Vrr.Min) {
            $out += New-JuicerFinding 'Monitor' 'Bajo' "Por debajo de $($m.Vrr.Min) FPS se pierde la frecuencia variable" "Su rango ($($m.Vrr.Min)–$($m.Vrr.Max) Hz) no llega para duplicar fotogramas (LFC): si un juego baja de ahí vuelven los tirones. Ajusta la calidad para mantenerte por encima."
        }

        if ($m.Vrr -and $use -in 'VRR', 'EstroboSync' -and (Get-JuicerVrrTop $m) -gt 0 -and $m.Vrr.Max -lt $hz) {
            $out += New-JuicerFinding 'Monitor' 'Medio' "Tu pantalla va a $hz Hz pero su VRR llega a $($m.Vrr.Max)" "Por encima de $($m.Vrr.Max) FPS la frecuencia variable se apaga y vuelven los cortes o la espera de la sincronización vertical. Win Juicer calcula el ritmo con $($m.Vrr.Max) Hz ($($cap.Fps) FPS), no con los $hz. Si el monitor tiene un modo «Overclock» o un perfil con otro rango, mira si el VRR llega a más con él."
        }
        if (-not $oled -and -not $internal -and $hz -ge 120 -and $use -in 'VRR', 'Fijo' -and $script:StrobeNames.Contains($i.Brand)) {
            $holds = @($Games | Where-Object { $_.Low1 -ge $hz })
            $tail = if ($holds.Count -gt 0) { " En tus medidas, $(($holds | ForEach-Object { $_.Application }) -join ', ') no baja de $hz FPS: ahí te serviría." } else { '' }
            $out += New-JuicerFinding 'Monitor' 'Info' "Nitidez en movimiento: busca «$($script:StrobeNames[$i.Brand])» en el menú del monitor" ("Si tu modelo la tiene, hace parpadear la retroiluminación y el movimiento se ve mucho más nítido, a cambio de brillo y, casi siempre, sin frecuencia variable. Vale la pena en shooters donde los FPS no bajan nunca de los Hz; si bajan, mejor la VRR. Si la activas, dilo en el frame pacer («Cómo usas tu monitor») y el ritmo se ajusta.$tail")
        }
        if ($oled) {
            $out += New-JuicerFinding 'Monitor' 'Info' 'OLED: respuesta casi instantánea' 'No necesita overdrive ni estroboscopio. Con VRR puede parpadear el brillo en menús y pantallas de carga con FPS muy variables: un límite de FPS lo reduce.'
        } elseif (-not $internal -and $use -notin 'Estrobo') {
            # Its name may not give an OLED away, and the owner is the one who knows.
            $out += New-JuicerFinding 'Monitor' 'Info' 'Overdrive en el nivel intermedio' 'Si tu monitor es OLED, ignora esto y dilo en el frame pacer («Tu monitor es OLED»). En el menú del monitor (Overdrive, Trace Free, AMA, Response Time): el nivel máximo deja halos claros u oscuros detrás de lo que se mueve; el intermedio suele ser el mejor.'
        }
        if ($i.Hdr10) {
            if ($oled -or $i.MaxNits -ge 600) {
                $out += New-JuicerFinding 'Monitor' 'Info' 'HDR que merece la pena' $(if ($Build -ge 22000) { 'Actívalo en Configuración > Sistema > Pantalla y calíbralo con la app «Calibración de HDR de Windows» (Microsoft Store). Auto HDR se lo añade a los juegos de DirectX 11 y 12 que no lo tienen.' } else { 'Actívalo en Configuración > Sistema > Pantalla.' })
            } elseif ($i.MaxNits -gt 0) {
                $out += New-JuicerFinding 'Monitor' 'Info' "HDR de entrada (~$($i.MaxNits) nits)" 'Con tan poco brillo y sin atenuación local, en juegos suele verse más apagado que en SDR. Déjalo desactivado salvo que te guste cómo queda.'
            }
        }
    }
    $out
}

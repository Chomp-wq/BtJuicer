# The diagnosis changes nothing. Its job is to find what costs the most, and
# much of that is out of any tool's reach: RAM running without its XMP profile,
# a 144 Hz monitor left at 60, the game library on a hard disk. Saying so is
# worth more than any registry key.

$script:SeverityOrder = @{ Alto = 0; Medio = 1; Bajo = 2; Info = 3; Ok = 4 }
$script:LaptopChassis = @(8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32)
$script:DesktopChassis = @(3, 4, 5, 6, 7, 13, 15, 16, 17, 23, 24, 34, 35, 36)
# Display adapters that are not a graphics card: remote sessions, VMs, capture
# and streaming drivers.
$script:VirtualGpuPattern = 'Microsoft (Basic|Remote)|Hyper-V|Virtual|VMware|Parsec|Citrix|Mirage|DisplayLink|Spacedesk'

# Fix is the tweak that solves it. Go is the tab of the window where it is solved by hand («TabInicio»,
# «TabMantenimiento»…), for a button there: some are hidden until you ask for them. Open is the page of
# Windows' own Configuración where it is changed («ms-settings:…»), when Win Juicer does not do it. A finding
# may also carry ReadyKey: the line of «Listo para jugar» that looks at the same thing (Update-JuicerFindingsForReady).
function New-JuicerFinding {
    param([string]$Area, [string]$Severity, [string]$Title, [string]$Detail = '', [string]$Fix = '', [string]$Go = '', [string]$Open = '')
    @{ Area = $Area; Severity = $Severity; Title = $Title; Detail = $Detail; Fix = $Fix; Go = $Go; Open = $Open }
}

# A part of the diagnosis that could not be looked at. Said out loud, because a gap reads as «nothing wrong
# there», with the reason (the error) in registro.log.
function New-JuicerUnreadFinding {
    param([string]$Area, [string]$Title, $Reason)
    $why = if ($Reason -is [System.Management.Automation.ErrorRecord]) { $Reason.Exception.GetBaseException().Message } else { [string]$Reason }
    Write-JuicerLog "Diagnóstico: $($Title.TrimEnd('.')): $why"
    $f = New-JuicerFinding $Area 'Info' $Title 'El motivo está en el archivo registro.log de Win Juicer.'
    $f.Unread = $true
    $f
}

# Whether a WMI question failed because this Windows does not have that class at all (an edition without
# BitLocker, a Server without the security center): WBEM_E_INVALID_NAMESPACE or WBEM_E_INVALID_CLASS.
# Then there is nothing to look at, which is not the same as not having been able to.
function Test-JuicerCimMissing {
    param($Reason)
    [bool]([string]$Reason.FullyQualifiedErrorId -match '0x800410(0e|10)\b')
}

function Format-JuicerBytes {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return '{0:N1} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N0} MB' -f ($Bytes / 1MB) }
    '{0:N0} KB' -f ($Bytes / 1KB)
}

# «1 cambio», «3 cambios»: the words agree with the number. Many is One plus
# «s» unless given («1 juego encontrado», «2 juegos encontrados»).
function Format-JuicerCount {
    param([int]$Count, [string]$One, [string]$Many)
    if (-not $Many) { $Many = $One + 's' }
    '{0} {1}' -f $Count, $(if ($Count -eq 1) { $One } else { $Many })
}

# --- Pure pieces, testable without Windows ---------------------------------

# Boards name slots every way imaginable: "ChannelA-DIMM0", "DIMM_A1",
# "P0 CHANNEL A", "Controller0-ChannelB-DIMM1". All carry a channel letter.
function Get-JuicerMemoryChannel {
    param([string]$Locator)
    if ($Locator -match '(?i)channel\s*([A-H])(?![A-Z])') { return $Matches[1].ToUpperInvariant() }
    if ($Locator -match '(?i)\bDIMM[_\s-]?([A-H])\d') { return $Matches[1].ToUpperInvariant() }
    $null
}

# Cpu, when given, decides what speed is best: see Get-JuicerMemoryPlan.
function Get-JuicerRamFindings {
    param([object[]]$Modules, [bool]$Laptop, [hashtable]$Cpu)
    $area = 'Memoria'
    $out = @()
    if (-not $Modules -or $Modules.Count -eq 0) { return $out }
    $total = ($Modules | Measure-Object -Property Capacity -Sum).Sum
    $speed = ($Modules | ForEach-Object { if ($_.ConfiguredClockSpeed) { $_.ConfiguredClockSpeed } else { $_.Speed } } | Measure-Object -Minimum).Minimum
    $type = @($Modules)[0].SMBIOSMemoryType
    $typeName = switch ($type) { 26 { 'DDR4' } 34 { 'DDR5' } 24 { 'DDR3' } default { 'RAM' } }
    $at = if ($speed -gt 0) { ", a $speed MT/s" } else { '' }
    $out += New-JuicerFinding $area 'Info' ('{0} de {1} en {2}{3}' -f (Format-JuicerBytes $total), $typeName, (Format-JuicerCount $Modules.Count 'módulo'), $at)

    if ($total -lt 15GB) {
        $out += New-JuicerFinding $area 'Bajo' 'Menos de 16 GB de RAM' 'Muchos juegos actuales piden 16 GB; con menos, Windows pagina a disco y aparecen tirones.'
    }

    if ($Modules.Count -eq 1) {
        if ($Laptop) {
            $out += New-JuicerFinding $area 'Medio' 'Un solo módulo de RAM: probablemente en canal simple' 'Con un solo canal la memoria tiene la mitad de ancho de banda; con gráfica integrada se nota mucho. Si tu portátil tiene una ranura libre, un segundo módulo igual lo arregla.'
        } else {
            $out += New-JuicerFinding $area 'Alto' 'Un solo módulo de RAM: canal simple' 'La memoria funciona con la mitad de ancho de banda. En juegos limitados por CPU, y sobre todo con gráfica integrada, es de las mayores pérdidas posibles. Añade un segundo módulo igual.'
        }
    } elseif ($Modules.Count -eq 2) {
        $channels = @($Modules | ForEach-Object { Get-JuicerMemoryChannel ("$($_.DeviceLocator) $($_.BankLabel)") })
        # DDR5 boards say «Controller0-ChannelA» and «Controller1-ChannelA» for a correct pair: one
        # channel letter per memory controller.
        $ctrls = @($Modules | ForEach-Object { if ("$($_.DeviceLocator) $($_.BankLabel)" -match '(?i)controller\s*(\d+)') { $Matches[1] } else { '' } })
        if ($channels.Count -eq 2 -and $channels[0] -and $channels[0] -eq $channels[1] -and $ctrls[0] -eq $ctrls[1]) {
            $out += New-JuicerFinding $area 'Alto' "Los dos módulos parecen estar en el mismo canal ($($channels[0]))" 'Así trabajan como si fueran uno: mitad de ancho de banda. Muévelos a las ranuras que indica el manual de la placa, normalmente A2 y B2.'
        }
    }

    $parts = @($Modules | ForEach-Object { ([string]$_.PartNumber).Trim() } | Where-Object { $_ } | Select-Object -Unique)
    if ($parts.Count -gt 1) {
        $out += New-JuicerFinding $area 'Medio' "Módulos de RAM distintos: $($parts -join ', ')" 'Kits mezclados no siempre aguantan su XMP/EXPO juntos. Si hay pantallazos o errores WHEA, prueba a bajar la velocidad un escalón, o usa módulos de un mismo kit.'
    }
    if ($Modules.Count -ge 4 -and $type -eq 34) {
        $out += New-JuicerFinding $area 'Bajo' 'Cuatro módulos DDR5' 'Con cuatro módulos, las placas DDR5 rara vez sostienen 6000 MT/s o más: suelen bajar a 5200 o menos. Dos módulos de más capacidad rinden más.'
    }

    if (-not $Laptop) {
        $xmp = if ($type -eq 34) { 'EXPO o XMP' } else { 'XMP (DOCP en ASUS con AMD)' }
        $ratings = @($Modules | ForEach-Object { Get-JuicerRamRating $_.PartNumber } | Where-Object { $_ })
        $rated = if ($ratings.Count -eq $Modules.Count) { ($ratings | ForEach-Object { $_.Speed } | Measure-Object -Minimum).Minimum } else { 0 }
        $xmpKit = $rated -gt 0 -and @($ratings | Where-Object { -not $_.Xmp }).Count -eq 0
        $spd = ($Modules | ForEach-Object { $_.Speed } | Where-Object { $_ } | Measure-Object -Minimum).Minimum
        $plan = Get-JuicerMemoryPlan $Cpu $typeName
        # The speed to aim for: the kit's, unless the platform runs better slower.
        $best = if ($plan -and $rated -gt 0) { [Math]::Min($rated, $plan.Target) } elseif ($plan) { $plan.Target } else { $rated }
        $range = if ($plan) { if ($plan.Max -gt $plan.Target) { "$($plan.Target)-$($plan.Max)" } else { "$($plan.Target)" } } else { '' }
        if ($plan -and -not $plan.Apu -and $speed -gt $plan.Max + 50) {
            $out += New-JuicerFinding $area 'Medio' "La RAM va a $speed MT/s: más de lo que rinde en un $($plan.Platform)" ("$($plan.Why) Baja a $range MT/s en la BIOS y, con lo que sobra de margen, aprieta los timings: rinde más que la velocidad alta." + $(if ($plan.X3d) { ' Con 3D V-Cache, además, la velocidad de RAM importa poco.' } else { '' }))
        } elseif ($plan -and $rated -gt $plan.Max -and $speed -ge $plan.Target - 100 -and $speed -le $plan.Max + 50) {
            $out += New-JuicerFinding $area 'Ok' "Bien elegido: tu kit es de $rated, pero en tu $($plan.Platform) lo que rinde es $range, y está a $speed" ($plan.Why + $(if ($plan.X3d) { ' Con 3D V-Cache la RAM importa todavía menos: no merece la pena forzarla.' } else { '' }))
        } elseif ($xmpKit -and $speed -gt 0 -and $best -gt 0 -and $speed -lt $best - 100) {
            $sev = if ($speed -le 0.85 * $best) { 'Alto' } else { 'Medio' }
            if ($plan -and $rated -gt $plan.Max) {
                $out += New-JuicerFinding $area $sev "La RAM va a $speed MT/s; en tu $($plan.Platform) lo óptimo es $range" "Tu kit ($($ratings[0].Brand) $($ratings[0].PartNumber)) es de $rated, pero no actives su XMP tal cual: $($plan.Why) Pon $($plan.Target) MT/s a mano en la BIOS, con los timings del XMP o algo más ajustados."
            } else {
                $out += New-JuicerFinding $area $sev "La RAM va a $speed MT/s, pero tu kit está certificado a $rated" "Lo dice su referencia ($($ratings[0].Brand) $($ratings[0].PartNumber)). Activa $xmp en la BIOS: en juegos limitados por CPU suele ser la mejora gratuita más grande que queda."
            }
        } elseif ($rated -eq 0) {
            $jedec = if ($type -eq 26) { 2666 } elseif ($type -eq 34) { 4800 } else { 0 }
            if ($jedec -and $speed -gt 0 -and $speed -le $jedec) {
                $label = if ($plan) { "$typeName-$range" } elseif ($type -eq 34) { 'DDR5-6000 o 6400' } else { 'DDR4-3200 o 3600' }
                $out += New-JuicerFinding $area 'Medio' "La RAM va a $speed MT/s, la velocidad estándar" ("Si tu kit es más rápido (mira la etiqueta), activa $xmp en la BIOS. En juegos limitados por CPU suele ser la mejora gratuita más grande que queda." + $(if ($plan) { " En tu $($plan.Platform), apunta a $label MT/s aunque el kit dé más: $($plan.Why)" } else { " Lo habitual: $label." }))
            }
        }
        if ($spd -and $speed -gt $spd + 100) {
            $out += New-JuicerFinding $area 'Info' "XMP/EXPO activo: $speed MT/s (sin él, $spd)" 'Es un overclock de memoria, certificado por el fabricante del kit. Si aparecen errores WHEA o pantallazos MEMORY_MANAGEMENT, es lo primero que hay que revisar.'
        }
    }
    $out
}

# Gpus are the traits of the graphics cards. On a desktop with a dedicated
# card, a monitor on the motherboard's outputs is drawn by the integrated
# graphics; on a laptop that is how hybrid graphics work, and fine.
function Get-JuicerDisplayFindings {
    param([object[]]$Displays, [object[]]$Gpus = @(), [bool]$Laptop)
    $out = @()
    $n = 0
    $dedicated = @($Gpus | Where-Object { $_.Discrete } | Select-Object -First 1)
    foreach ($d in $Displays) {
        $n++
        $name = if ($d.Monitor) { $d.Monitor } else { "Pantalla $n" }
        if (-not $Laptop -and $dedicated.Count -gt 0 -and $d.Adapter) {
            $a = Get-JuicerGpuTraits $d.Adapter
            if (-not $a.Discrete -and $a.Vendor -in 'Intel', 'AMD') {
                if ($d.Primary) {
                    $out += New-JuicerFinding 'Pantalla' 'Alto' "$name está conectada a la placa base, no a la $($dedicated[0].Name)" "La dibuja la $($a.Name): los juegos rinden mucho menos o pasan cada fotograma por ella. Conecta el cable a las salidas de la tarjeta gráfica, las que están más abajo, en horizontal."
                } else {
                    $out += New-JuicerFinding 'Pantalla' 'Info' "$name (secundaria) está conectada a la placa base" "Lo que se vea en ella lo dibuja la $($a.Name). Para un navegador o un chat vale; para jugar en ella, conéctala a la $($dedicated[0].Name)."
                }
            }
        }
        $sizes = @($d.Resolutions)
        $native = '{0}x{1}' -f $d.NativeWidth, $d.NativeHeight
        $below = $d.NativeWidth -gt 0 -and $d.Width -lt $d.NativeWidth -and $d.Height -lt $d.NativeHeight -and $sizes -contains $native
        if ($below) {
            $out += New-JuicerFinding 'Pantalla' 'Medio' "$name está a $($d.Width)×$($d.Height), pero su resolución nativa es $($d.NativeWidth)×$($d.NativeHeight)" 'Fuera de la nativa todo se ve algo borroso. Elige la marcada como «(recomendado)» en Configuración > Sistema > Pantalla; si es para ganar FPS, baja la resolución dentro del juego, no la de Windows.' -Open 'ms-settings:display'
        }
        if ($d.MaxHz -gt $d.Hz + 1) {
            $slow = New-JuicerFinding 'Pantalla' 'Alto' "$name funciona a $($d.Hz) Hz pero admite $($d.MaxHz) Hz" 'Cámbialo en Configuración > Sistema > Pantalla > Pantalla avanzada > Frecuencia de actualización. Si no aparece, el cable o el puerto no dan para más (usa DisplayPort o HDMI 2.1).' -Open 'ms-settings:display-advanced'
            # «Listo para jugar» only looks at the main screen.
            if ($d.Primary) { $slow.ReadyKey = 'monitor' }
            $out += $slow
        } elseif (-not $below) {
            $out += New-JuicerFinding 'Pantalla' 'Ok' "$name a $($d.Width)×$($d.Height) y $($d.Hz) Hz, el máximo disponible"
        }
    }
    $out
}

# `nvidia-smi -q -d MEMORY`: with Resizable BAR on, BAR1 spans all the VRAM;
# off, it is a 256 MB window.
function ConvertFrom-JuicerNvidiaSmi {
    param([string]$Text)
    $fb = $null; $bar = $null; $section = ''
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^\s*FB Memory Usage') { $section = 'fb' }
        elseif ($line -match '^\s*BAR1 Memory Usage') { $section = 'bar' }
        elseif ($line -match '^\s*Total\s*:\s*(\d+)\s*MiB') {
            if ($section -eq 'fb' -and $null -eq $fb) { $fb = [int]$Matches[1] }
            if ($section -eq 'bar' -and $null -eq $bar) { $bar = [int]$Matches[1] }
        }
    }
    if ($null -eq $fb -or $null -eq $bar) { return $null }
    @{ VramMiB = $fb; Bar1MiB = $bar; Rebar = ($bar -ge ($fb / 2)) }
}

# --- Sections --------------------------------------------------------------

# The chassis first: a desktop with a UPS on USB has a «battery» too. The
# battery only decides when the chassis says nothing useful. Asked once: a PC
# does not turn into a laptop halfway.
function Test-JuicerLaptop {
    try {
        [bool](Get-JuicerCached 'portátil' -Seconds ([int]::MaxValue) {
                $types = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes | ForEach-Object { [int]$_ })
                Test-JuicerLaptopChassis $types (@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count -gt 0)
            })
    } catch {
        $false
    }
}

function Test-JuicerLaptopChassis {
    param([int[]]$Types = @(), [bool]$Battery)
    if (@($Types | Where-Object { $script:LaptopChassis -contains $_ }).Count -gt 0) { return $true }
    if (@($Types | Where-Object { $script:DesktopChassis -contains $_ }).Count -gt 0) { return $false }
    $Battery
}

# The disks of this PC, asked once: every game library and the health check need them.
function Get-JuicerPhysicalDisks { Get-JuicerCached 'discos' { Get-PhysicalDisk -ErrorAction Stop } }

function Get-JuicerDriveMedia {
    param([string]$Letter)
    try {
        $part = Get-Partition -DriveLetter $Letter.Substring(0, 1) -ErrorAction Stop
        $disk = Get-JuicerPhysicalDisks | Where-Object { $_.DeviceId -eq [string]$part.DiskNumber } | Select-Object -First 1
        if ($disk) { return @{ Media = [string]$disk.MediaType; Bus = [string]$disk.BusType; Name = $disk.FriendlyName; Size = [int64]$disk.Size } }
    } catch {
        Write-Verbose "No se pudo identificar el disco de ${Letter}: $_"
    }
    $null
}

# --- Windows support -------------------------------------------------------

# Last month of security updates for each version of Windows 11, by build:
# Home and Pro get 24 months, Enterprise and Education 36 (dates from
# Microsoft's «Windows 11 release information»). 26H1 only comes on new
# devices, outside the line of the others, so the highest number is not the
# newest version. Windows 10 ended in October 2025 for everyone; the extension
# for homes (ESU) runs until October 2027, only for the PCs enrolled in it.
# LTSC editions and Windows Server have their own dates and are left out.
$script:WindowsSupport = @{
    22000 = @{ Version = '21H2'; Home = '2023-10-10'; Business = '2024-10-08' }
    22621 = @{ Version = '22H2'; Home = '2024-10-08'; Business = '2025-10-14' }
    22631 = @{ Version = '23H2'; Home = '2025-11-11'; Business = '2026-11-10' }
    26100 = @{ Version = '24H2'; Home = '2026-10-13'; Business = '2027-10-12' }
    26200 = @{ Version = '25H2'; Home = '2027-10-12'; Business = '2028-10-10' }
    26300 = @{ Version = '26H2'; Home = '2028-10-10'; Business = '2029-10-09' }
    28000 = @{ Version = '26H1'; Home = '2028-03-14'; Business = '2029-03-13' }
}
$script:EsuHomeEnd = [datetime]'2027-10-12'
# The first Windows 10 22H2 update that only the PCs in the extension get: 19045.6575 (KB5068781, 11 November
# 2025). The last one for everybody was 19045.6456, and 19045.6466 was offered to those that were not enrolled.
# Updates are cumulative: whoever has a later number has had it (Microsoft's «Windows 10 release information»).
$script:EsuFirstUbr = 6575

# What the installed patches say about the extension of a Windows 10 at home. It is not whether the PC is
# enrolled, which cannot be told, but whether the patches arrive: 'SinEsu' (none of the extension's),
# 'Reciente' (it has them, and one was installed in the last two months), 'Atrasado' (it has them, but the
# last one is older) or 'NoSeSabe'. LastPatch is the date of the newest one (Get-JuicerLastPatch).
function Get-JuicerEsuPatchState {
    param([int]$Build, [int]$Ubr, $LastPatch, [datetime]$Now = (Get-Date))
    if ($Build -ne 19045 -or $Ubr -le 0) { return 'NoSeSabe' }
    if ($Ubr -lt $script:EsuFirstUbr) { return 'SinEsu' }
    if ($LastPatch -isnot [datetime] -or $LastPatch -gt $Now.AddDays(1)) { return 'NoSeSabe' }
    if (($Now - $LastPatch).TotalDays -le 60) { 'Reciente' } else { 'Atrasado' }
}

# The date of an installed update, or null. Windows writes it as text, month first whatever its language:
# read with the culture of this Windows, 12/10 would be the 12th of October.
function ConvertTo-JuicerPatchDate {
    param($Value)
    if ($Value -is [datetime]) { return $Value }
    $d = [datetime]::MinValue
    $formats = [string[]]@('M/d/yyyy', 'yyyyMMdd')
    if ([datetime]::TryParseExact(([string]$Value).Trim(), $formats, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    $null
}

# When the newest security update was installed, or null when it cannot be told. Only the ones marked as
# security: any other could make a PC that no longer gets them look up to date. Dates in the future say nothing.
function Get-JuicerLastPatch {
    param([datetime]$Now = (Get-Date))
    $last = $null
    try {
        foreach ($u in @(Get-JuicerCimOnce 'Win32_QuickFixEngineering')) {
            if (-not $u -or [string]$u.Description -notmatch 'Secur|Segur') { continue }
            # The raw text: PowerShell may show this property already turned into a date, and turned wrong.
            $raw = if ($u.CimInstanceProperties) { $u.CimInstanceProperties['InstalledOn'].Value } else { $u.InstalledOn }
            $d = ConvertTo-JuicerPatchDate $raw
            if ($d -and $d -le $Now.AddDays(1) -and ($null -eq $last -or $d -gt $last)) { $last = $d }
        }
    } catch {
        Write-JuicerLog "Diagnóstico: sin la fecha de la última actualización de Windows: $($_.Exception.GetBaseException().Message)"
    }
    $last
}

# What this PC has of what Windows 11 asks for: @{ Missing; Unknown }, words ready to be listed. Boot is
# Get-JuicerBootSecurity's; RamBytes and DiskBytes, 0 when unknown; Wide, whether this Windows is a 64-bit one.
# The figures leave room for what the firmware keeps and for a disk of «64 GB» that has less. The processor is
# not here: that list is Microsoft's and changes, so a PC with nothing missing is not called compatible.
function Get-JuicerWindows11Check {
    param([hashtable]$Boot = @{}, [int64]$RamBytes, [int64]$DiskBytes, [bool]$Wide = $true)
    $r = @{ Missing = @(); Unknown = @() }
    if ($null -eq $Boot.Tpm2) { $r.Unknown += 'TPM' }
    elseif (-not $Boot.Tpm2) { $r.Missing += $(if ($Boot.Tpm) { 'un TPM 2.0 (el tuyo es de una versión anterior)' } else { 'un TPM 2.0 (puede estar apagado en la BIOS: Intel PTT o AMD fTPM)' }) }
    if ($null -eq $Boot.Uefi) { $r.Unknown += 'UEFI' }
    elseif (-not $Boot.Uefi) { $r.Missing += 'arrancar en modo UEFI (ahora arranca en el modo antiguo: cambiarlo obliga a pasar antes el disco de MBR a GPT)' }
    $gb = [Math]::Pow(2, 30)
    if ($RamBytes -le 0) { $r.Unknown += 'memoria' } elseif (($RamBytes / $gb) -lt 3.5) { $r.Missing += '4 GB de RAM' }
    if ($DiskBytes -le 0) { $r.Unknown += 'disco' } elseif (($DiskBytes / $gb) -lt 58) { $r.Missing += 'un disco de 64 GB o más' }
    if (-not $Wide) { $r.Missing += 'un Windows de 64 bits (el tuyo es de 32: habría que instalarlo desde cero)' }
    $r
}

# The sentence about Windows 11 for whoever is still on 10. Null, or anything that could not be read: only
# Microsoft's own app can tell.
function Format-JuicerWindows11Check {
    param($Check)
    if ($Check -and @($Check.Missing).Count -gt 0) { return "Para Windows 11 falta: $(@($Check.Missing) -join '; ')." }
    $free = 'Si Windows Update te lo ofrece, pasar a Windows 11 es gratis.'
    if ($Check -and @($Check.Unknown).Count -eq 0) { return "Para Windows 11, lo que Win Juicer puede mirar está bien (TPM 2.0, UEFI, memoria y disco). Falta el procesador: lo dice la app de Microsoft «Comprobación de estado del PC». $free" }
    "Para saber si tu equipo admite Windows 11, abre la app de Microsoft «Comprobación de estado del PC» (PC Health Check). $free"
}

# LTSC and Windows Server: their dates are not the ones of the table.
function Test-JuicerOwnSupportDates {
    param([string]$Edition)
    $Edition -cmatch 'S$|SN$' -or ($Edition -like 'Server*' -and $Edition -ne 'ServerRdsh')
}

# A Windows 11 that came out after this table: said out loud, or the line about patches would
# silently disappear with each new version.
function Test-JuicerNewerWindows {
    param([int]$Build, [string]$Edition)
    $Build -gt 26300 -and -not $script:WindowsSupport.ContainsKey($Build) -and -not (Test-JuicerOwnSupportDates $Edition)
}

# A date in words and in Spanish, whatever the language of Windows.
function Format-JuicerLongDate {
    param([datetime]$Date)
    $months = 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'
    "$($Date.Day) de $($months[$Date.Month - 1]) de $($Date.Year)"
}

# Null when the dates are unknown: LTSC, Insider, or a build that is not in the table.
function Get-JuicerWindowsSupport {
    param([int]$Build, [string]$Edition)
    if (Test-JuicerOwnSupportDates $Edition) { return $null }
    $business = $Edition -match '^(Enterprise|Education|IoTEnterprise|ServerRdsh)'
    if ($Build -gt 0 -and $Build -lt 22000) {
        return @{ Version = 'Windows 10'; Build = $Build; End = [datetime]'2025-10-14'; Business = $business; Windows10 = $true }
    }
    $row = $script:WindowsSupport[$Build]
    if (-not $row) { return $null }
    @{ Version = $row.Version; Build = $Build; End = [datetime]$(if ($business) { $row.Business } else { $row.Home }); Business = $business; Windows10 = $false }
}

function Get-JuicerWindowsSupportInfo {
    if (Test-JuicerInsider) { return $null }
    $e = Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID'
    Get-JuicerWindowsSupport (Get-JuicerWindowsBuild) $(if ($e) { [string]$e.Value } else { '' })
}

# Pinned is the version a TargetReleaseVersion policy holds the PC at (some
# debloat tools set it to dodge a new version); Deferral, the days feature
# updates are held back. NewerBuild is the build of a Windows that is not in the
# table yet (Test-JuicerNewerWindows). EsuHint is what may get in the way of
# enrolling this PC (Get-JuicerEsuHint). For Windows 10: EsuState, whether the patches of the extension
# arrive (Get-JuicerEsuPatchState), with Ubr and LastPatch, what that was read from; and Eleven, what
# this PC has of what Windows 11 asks for (Get-JuicerWindows11Check).
function Get-JuicerSupportFindings {
    param(
        [hashtable]$Support, [datetime]$Now = (Get-Date), [string]$Pinned, [int]$Deferral, [int]$NewerBuild, [string]$EsuHint,
        [string]$EsuState = 'NoSeSabe', [int]$Ubr, $LastPatch, $Eleven
    )
    $out = @()
    if (-not $Support) {
        if ($NewerBuild -gt 0) { $out += New-JuicerFinding 'Sistema' 'Info' "Tu versión de Windows (compilación $NewerBuild) es más nueva que las que conoce Win Juicer" 'Por eso no puede decirte hasta cuándo recibe parches de seguridad. Mira si hay una versión más reciente de Win Juicer.' }
        return $out
    }
    $end = $Support.End.ToString('d')
    $days = ($Support.End - $Now).TotalDays
    if ($Support.Windows10) {
        # One finding, Medio: nothing here is an emergency, and a permanent «Alto» would only teach
        # people to ignore the list. What it means, what helps, and how to find out about Windows 11.
        # Whether this PC is enrolled in ESU cannot be told for sure, so it is never claimed: what is told
        # is which patches it has, and only while the extension lasts.
        $title = 'Windows 10 ya no recibe actualizaciones de seguridad'
        $without = 'Significa que'
        $toEleven = Format-JuicerWindows11Check $Eleven
        $esu = if ($Support.Business -or $Now.Date -gt $script:EsuHomeEnd) { 'NoSeSabe' } else { $EsuState }
        $until = Format-JuicerLongDate $script:EsuHomeEnd
        if ($esu -eq 'Reciente') {
            $has = "Tiene la compilación $($Support.Build).$Ubr, y la última actualización de seguridad instalada es del $(Format-JuicerLongDate $LastPatch)."
            if (($script:EsuHomeEnd - $Now).TotalDays -lt 90) {
                $out += New-JuicerFinding 'Sistema' 'Medio' "Tu Windows 10 deja de recibir parches de seguridad el $until" "Ahora los está recibiendo. $has Después de esa fecha, los fallos de seguridad nuevos de Windows ya no se corregirán. $toEleven" -Open 'ms-settings:windowsupdate'
            } else {
                $out += New-JuicerFinding 'Sistema' 'Ok' 'Tu Windows 10 está recibiendo parches de seguridad' "$has Microsoft los da hasta el $until. $toEleven"
            }
            return $out
        }
        if ($Support.Business) {
            $lead = "Terminó el $end. Salvo que tu empresa pague las actualizaciones extendidas (ESU), ya no hay parches."
        } elseif ($Now.Date -gt $script:EsuHomeEnd) {
            $lead = "Terminó el $(Format-JuicerLongDate $Support.End). La extensión para hogares (ESU) terminó el $until."
        } elseif ($esu -eq 'Atrasado') {
            # Not «dejó de recibirlos»: it may just have been switched off.
            $title = "Tu Windows 10 lleva sin actualizaciones de seguridad desde el $(Format-JuicerLongDate $LastPatch)"
            $without = 'Mientras tanto,'
            $lead = "Tenía parches de la extensión de Microsoft (ESU), que dura hasta el $until, pero lleva más de dos meses sin uno nuevo. Abre Configuración > Actualización y seguridad > Windows Update y pulsa «Buscar actualizaciones». Si no encuentra ninguna, mira ahí mismo si te pide inscribirte otra vez."
            if ($EsuHint) { $lead += " $EsuHint" }
        } else {
            $title = 'Windows 10 sólo recibe parches de seguridad si está inscrito en ESU'
            $without = 'Sin ESU,'
            $lead = "Los parches normales terminaron el $(Format-JuicerLongDate $Support.End). Microsoft sigue dando actualizaciones de seguridad (ESU) hasta el $until a los equipos inscritos; sin coste si sincronizas la configuración con una cuenta de Microsoft. Está en Configuración > Actualización y seguridad > Windows Update."
            if ($Support.Build -gt 0 -and $Support.Build -lt 19045) { $lead = "Tu Windows 10 es anterior a la 22H2: actualiza primero a esa versión, que es la que admite ESU. $lead" }
            else { $lead += ' Necesita Windows 10 22H2, que es la que tienes.' }
            if ($esu -eq 'SinEsu') {
                $title = 'Tu Windows 10 no tiene los parches de seguridad posteriores a octubre de 2025'
                $lead += " Tienes la compilación $($Support.Build).${Ubr}: si ya lo inscribiste, pulsa ahí «Buscar actualizaciones»."
            } else { $lead += ' Si ya lo inscribiste, no tienes que hacer nada.' }
            if ($EsuHint) { $lead += " $EsuHint" }
        }
        $detail = "$lead $without los fallos de seguridad nuevos de Windows ya no se corrigen; Defender y el navegador se actualizan por su lado, pero no sustituyen a los parches del sistema. " +
        'Lo que ayuda: mantén el navegador al día, usa una cuenta estándar (sin permisos de administrador) para el día a día y ten copias de seguridad de lo que no quieras perder. ' +
        $toEleven
        $out += New-JuicerFinding 'Sistema' 'Medio' $title $detail -Open 'ms-settings:windowsupdate'
        return $out
    }
    # 26H1 is outside the line of the others: there may be no «next one» for it.
    $how = if ($Support.Build -eq 28000) { 'Esta versión sólo viene en equipos nuevos y va aparte de las demás: mira qué te ofrece Microsoft en Configuración > Windows Update.' }
    else { 'Instala la versión siguiente desde Configuración > Windows Update; es gratis y conserva programas y archivos.' }
    if ($Pinned) {
        $how = "Una directiva fija el equipo en la versión $Pinned (TargetReleaseVersion; la ponen algunas herramientas de «debloat»). Bórrala de HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate. $how"
    } elseif ($Deferral -gt 0) {
        $how += " Tienes las versiones nuevas retrasadas $Deferral días: quita ese retraso (ajuste «Versiones nuevas de Windows con un año de retraso») para que llegue antes."
    }
    if ($days -lt 0) {
        $out += New-JuicerFinding 'Sistema' 'Alto' "Windows 11 $($Support.Version) ya no recibe actualizaciones de seguridad" "Dejó de recibirlas el $end. $how" -Open 'ms-settings:windowsupdate'
    } elseif ($days -lt 90) {
        $out += New-JuicerFinding 'Sistema' 'Medio' "Windows 11 $($Support.Version) deja de recibir actualizaciones de seguridad el $end" $how -Open 'ms-settings:windowsupdate'
    } else {
        $out += New-JuicerFinding 'Sistema' 'Ok' "Windows 11 $($Support.Version) recibe actualizaciones de seguridad hasta el $end"
    }
    $out
}

# The telemetry service switched off, by Win Juicer or by another tool. People whose Windows 10 could
# not be enrolled in ESU report that it was this; Microsoft does not document it, hence the «puede».
function Get-JuicerEsuHint {
    $svc = $null
    try { $svc = Read-JuicerService 'DiagTrack' } catch { Write-Verbose "Sin DiagTrack: $_" }
    if (-not $svc -or $svc.Start -ne 'Disabled') { return '' }
    $how = 'ponlo en Automático en Servicios (services.msc)'
    try {
        $journal = Read-JuicerJournal
        $entry = Get-JuicerJournalEntry $journal 'fondo.telemetria'
        if ($entry) { $how = "deshaz el ajuste «$($entry.Title)» en Deshacer" }
    } catch { Write-Verbose "Sin diario: $_" }
    "El servicio de telemetría («Experiencias del usuario y telemetría asociadas») está desactivado y la inscripción puede necesitarlo: $how."
}

function Get-JuicerSystemAudit {
    $out = @()
    $cv = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $name = Read-JuicerReg $cv 'ProductName'
    $ver = Read-JuicerReg $cv 'DisplayVersion'
    $ubr = Read-JuicerReg $cv 'UBR'
    $build = Get-JuicerWindowsBuild
    # ProductName still says "Windows 10" on Windows 11; the build is what tells.
    $product = if ($name) { ([string]$name.Value) -replace '^Windows 10', $(if ($build -ge 22000) { 'Windows 11' } else { 'Windows 10' }) } else { 'Windows' }
    $out += New-JuicerFinding 'Sistema' 'Info' ('{0} {1} (compilación {2}.{3})' -f $product, $(if ($ver) { $ver.Value }), $build, $(if ($ubr) { $ubr.Value } else { 0 }))
    if ($build -lt 22000) {
        $out += New-JuicerFinding 'Sistema' 'Info' 'Algunos ajustes sólo existen en Windows 11' 'Win Juicer funciona en Windows 10 y 11; lo que no existe en tu versión aparece como «no aplica».'
    }

    $wu = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $pin = Read-JuicerReg $wu 'TargetReleaseVersion'
    $pinInfo = Read-JuicerReg $wu 'TargetReleaseVersionInfo'
    $defer = Read-JuicerReg $wu 'DeferFeatureUpdatesPeriodInDays'
    $deferOn = Read-JuicerReg $wu 'DeferFeatureUpdates'
    $edition = Read-JuicerReg $cv 'EditionID'
    $support = Get-JuicerWindowsSupportInfo
    $newer = -not $support -and -not (Test-JuicerInsider) -and (Test-JuicerNewerWindows $build $(if ($edition) { [string]$edition.Value } else { '' }))
    $level = if ($ubr) { [int]$ubr.Value } else { 0 }
    $patch = $null
    $esu = 'NoSeSabe'
    $eleven = $null
    if ($support -and $support.Windows10) {
        if (-not $support.Business) {
            $patch = Get-JuicerLastPatch
            $esu = Get-JuicerEsuPatchState $build $level $patch
        }
        try {
            $hw = Get-JuicerHardwareProfile
            $size = if ($hw.SystemDisk) { [int64]$hw.SystemDisk.Size } else { 0 }
            $eleven = Get-JuicerWindows11Check -Boot (Get-JuicerBootSecurity) -RamBytes ([int64]$hw.RamBytes) -DiskBytes $size -Wide ([bool]${env:ProgramFiles(x86)})
        } catch { Write-JuicerLog "Diagnóstico: sin mirar lo que pide Windows 11: $_" }
    }
    $out += Get-JuicerSupportFindings $support -EsuState $esu -Ubr $level -LastPatch $patch -Eleven $eleven -NewerBuild $(if ($newer) { $build } else { 0 }) `
        -EsuHint $(if ($support -and $support.Windows10 -and -not $support.Business) { Get-JuicerEsuHint } else { '' }) `
        -Pinned $(if ($pin -and [int]$pin.Value -eq 1 -and $pinInfo) { [string]$pinInfo.Value }) `
        -Deferral $(if ($deferOn -and [int]$deferOn.Value -eq 1 -and $defer) { [int]$defer.Value } else { 0 })

    try {
        $mm = Get-JuicerUserMismatch
        if ($mm) {
            $out += New-JuicerFinding 'Sistema' 'Info' 'Win Juicer está abierto con los permisos de otra cuenta' (Get-JuicerUserMismatchText $mm)
        }
    } catch {
        $out += New-JuicerUnreadFinding 'Sistema' 'No se ha podido comprobar con qué cuenta corre Win Juicer' $_
    }
    $out
}

# The account that owns this session's explorer.exe, as @{ Domain; User; Sid } (null if unknown; Sid is
# '' when only it could not be read).
function Get-JuicerSessionUser {
    if (-not (Test-JuicerWindows)) { return $null }
    # The explorer of this session: other sessions (fast user switching, RDP) belong to other people.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$([int]$session)" -ErrorAction Stop | Select-Object -First 1
    if (-not $explorer) { return $null }
    $owner = Invoke-CimMethod -InputObject $explorer -MethodName GetOwner -ErrorAction Stop
    if (-not $owner -or -not $owner.User) { return $null }
    $sid = ''
    try { $sid = [string](Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid -ErrorAction Stop).Sid } catch { Write-Verbose "Sin el SID de la sesión: $_" }
    @{ Domain = [string]$owner.Domain; User = [string]$owner.User; Sid = $sid }
}

# When Win Juicer runs elevated as someone other than the person at the screen (a UAC prompt
# answered with another admin account, or Windows 11's administrator protection), HKCU is that other
# account's. Returns @{ Me; Session } or null when it is the same user or unknown; throws when it could
# not be looked at. What follows from it is in Engine.ps1 (Get-JuicerAccountState and below).
# Me: compares that name with the one of the session now, without the answer kept for this process.
function Get-JuicerUserMismatch {
    param([string]$Me = '')
    if (-not $Me) {
        $a = Get-JuicerAccountState
        if ($a.Error) { throw [string]$a.Error }
        return $a.Mismatch
    }
    if (-not (Test-JuicerWindows)) { return $null }
    $owner = Get-JuicerSessionUser
    if ($owner -and -not (Test-JuicerSameUser $Me $owner.Domain $owner.User)) { return @{ Me = $Me; Session = "$($owner.Domain)\$($owner.User)" } }
    $null
}

# What to say about Get-JuicerUserMismatch's result: the only text there is for it, in the window, the
# console, the diagnosis and the report. It does not tell anyone to become administrator: the content
# protection's guide advises the opposite, and with administrator protection they already are.
function Get-JuicerUserMismatchText {
    param($Mismatch)
    "Win Juicer tiene los permisos de $($Mismatch.Me), pero la sesión es de $($Mismatch.Session). Los ajustes de tu usuario (ratón, animaciones, Game Bar…) irían a esa otra cuenta, no a la tuya, así que desde aquí no se aplican. Lo demás funciona igual."
}

# Whether DOMAIN\user (as WindowsIdentity names it) is the account Domain and
# User name. -eq is case-insensitive and, unlike -like, takes no wildcards, so
# a user name with [ or * in it cannot match by accident.
function Test-JuicerSameUser {
    param([string]$Me, [string]$Domain, [string]$User)
    $name = ($Me -split '\\', 2)[-1]
    $dom = if ($Me.Contains('\')) { ($Me -split '\\', 2)[0] } else { '' }
    if ($name -ne $User) { return $false }
    -not ($dom -and $Domain -and $dom -ne $Domain)
}

function Get-JuicerHardwareAudit {
    $out = @()
    $laptop = Test-JuicerLaptop
    $cpu = Get-JuicerCpuInfo
    if ($cpu.Name) {
        $out += New-JuicerFinding 'Procesador' 'Info' ('{0} — {1} núcleos, {2} hilos' -f $cpu.Name, $cpu.Cores, $cpu.Threads)
        if ($cpu.Hybrid) {
            $out += New-JuicerFinding 'Procesador' 'Info' 'Procesador híbrido, con núcleos de rendimiento y de eficiencia' 'Windows 11 reparte el trabajo entre ellos según la prioridad y el foco. Por eso aquí cuentan dos ajustes: sin limitación de energía (lo de fondo no acaba en los núcleos lentos) y el modo juego.'
        }
        if ($cpu.Hybrid -and $cpu.Vendor -eq 'Intel' -and (Get-JuicerWindowsBuild) -lt 22000) {
            $out += New-JuicerFinding 'Procesador' 'Alto' 'Procesador híbrido de Intel con Windows 10' 'Windows 10 no entiende Thread Director: puede dejar el juego en los núcleos de eficiencia, con tirones y FPS bajos. Windows 11 es la mejora más grande para este procesador; mientras tanto, desactivar los núcleos E en la BIOS lo evita.'
        }
    } else {
        $out += New-JuicerFinding 'Procesador' 'Info' 'No se pudo leer el procesador.'
    }
    try {
        $out += Get-JuicerRamFindings @(Get-JuicerCimOnce 'Win32_PhysicalMemory') $laptop $cpu
    } catch {
        $out += New-JuicerUnreadFinding 'Memoria' 'No se pudo leer la memoria.' $_
    }

    # On battery is said once, by «Listo para jugar» (Get-JuicerReadyStatus), from the same reading.
    $out
}

# How old a graphics driver may get before it is worth a warning, and where to get the
# new one. Dedicated cards (NVIDIA, AMD, Intel Arc) get the new games' fixes in driver
# releases every few weeks: half a year is already behind. An Intel or AMD integrated
# GPU changes much less: a year. Null when the driver is recent enough, its age is
# unknown (Age < 0) or the card is not one of these vendors.
function Get-JuicerDriverAgeFinding {
    param([string]$Name, [int]$Age)
    if ($Age -lt 0 -or -not $Name) { return $null }
    $t = Get-JuicerGpuTraits $Name
    $url = switch ($t.Vendor) {
        'NVIDIA' { 'https://www.nvidia.com/drivers' }
        'AMD' { 'https://www.amd.com/support' }
        'Intel' { 'https://www.intel.com/content/www/us/en/support/detect.html' }
        default { $null }
    }
    if (-not $url) { return $null }
    $limit = if ($t.Discrete) { 180 } else { 365 }
    if ($Age -le $limit) { return $null }
    if ($t.Legacy) {
        # Maxwell/Pascal and older, Polaris and Vega: the vendor moved them to a legacy
        # branch with no regular releases, so an old driver is probably the newest there is.
        return (New-JuicerFinding 'Gráfica' 'Info' "El driver de $Name tiene $Age días" "Para esta tarjeta el fabricante ya sólo publica drivers de mantenimiento: puede que el que tienes sea el último disponible. Si quieres comprobarlo: $url")
    }
    $span = if ($limit -eq 180) { 'más de seis meses' } else { 'más de un año' }
    New-JuicerFinding 'Gráfica' 'Medio' "El driver de $Name tiene $span ($Age días)" "Los drivers nuevos traen optimizaciones y arreglos para juegos recientes. Descárgalo de la web del fabricante: $url"
}

# Resizable BAR only exists on cards whose firmware and driver support it: NVIDIA
# RTX 30 and later, AMD RX 6000 and later, Intel Arc. The RX 5000 got it in 2021, but only
# with some boards and processors: like anything older, they are not judged, or a «problem»
# that many cannot fix would be flagged. Takes the traits of Get-JuicerGpuTraits; false for
# unknown cards.
function Test-JuicerRebarCapable {
    param($Traits)
    if (-not $Traits) { return $false }
    switch ($Traits.Vendor) {
        'NVIDIA' { return ($null -ne $Traits.Series -and [int]$Traits.Series -ge 30) }
        'AMD' { return ($Traits.Discrete -and $null -ne $Traits.Series -and [int]$Traits.Series -ge 6) }
        'Intel' { return [bool]$Traits.Arc }
        default { return $false }
    }
}

# Resizable BAR as the NVIDIA driver sees it (ConvertFrom-JuicerNvidiaSmi); null without its tool.
# Asked once: nvidia-smi can take seconds, and «Listo para jugar» needs the same answer.
function Get-JuicerNvidiaBar {
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path -LiteralPath $smi)) { return $null }
    Get-JuicerCached 'nvidia-smi' { ConvertFrom-JuicerNvidiaSmi (Invoke-JuicerNative $smi @('-q', '-d', 'MEMORY') -TimeoutSec 8).Output }
}

function Get-JuicerGraphicsAudit {
    $out = @()
    $real = @()
    try {
        $gpus = @(Get-JuicerCimOnce 'Win32_VideoController')
        $real = @($gpus | Where-Object { $_.Name -notmatch $script:VirtualGpuPattern })
        if ($real.Count -eq 0 -and $gpus.Count -gt 0) {
            $out += New-JuicerFinding 'Gráfica' 'Alto' 'No hay driver de la tarjeta gráfica' 'Sin driver de gráficos el escritorio va a tirones: Windows usa el adaptador básico (Microsoft Basic Display Adapter), sin aceleración. Instala el driver de NVIDIA, AMD o Intel desde su web, o el que da el fabricante de tu portátil.'
        }
        foreach ($g in $real) {
            $date = $g.DriverDate
            $age = if ($date) { [int]((Get-Date) - $date).TotalDays } else { -1 }
            $out += New-JuicerFinding 'Gráfica' 'Info' ('{0} — driver {1}{2}' -f $g.Name, $g.DriverVersion, $(if ($date) { ' del ' + $date.ToString('d') } else { '' }))
            $stale = Get-JuicerDriverAgeFinding $g.Name $age
            if ($stale) { $out += $stale }
        }
    } catch {
        $out += New-JuicerUnreadFinding 'Gráfica' 'No se pudo leer la tarjeta gráfica.' $_
    }

    try {
        $out += Get-JuicerDisplayFindings (Get-JuicerDisplays) @($real | ForEach-Object { Get-JuicerGpuTraits $_.Name }) (Test-JuicerLaptop)
    } catch {
        $out += New-JuicerUnreadFinding 'Pantalla' 'No se pudieron leer los modos de pantalla.' $_
    }

    try {
        $traits = @($real | ForEach-Object { Get-JuicerGpuTraits $_.Name })
        $main = @($traits | Where-Object { $_.Discrete }) + @($traits) | Select-Object -First 1
        $out += Get-JuicerMonitorFindings @(Get-JuicerMonitors) $(if ($main) { $main.Vendor } else { '' }) @(Read-JuicerFrameHistory) (Get-JuicerWindowsBuild)
    } catch {
        $out += New-JuicerUnreadFinding 'Monitor' 'No se ha podido revisar el monitor' $_
    }

    $barCapable = @($real | ForEach-Object { Get-JuicerGpuTraits $_.Name } | Where-Object { $_.Vendor -eq 'NVIDIA' -and (Test-JuicerRebarCapable $_) }).Count -gt 0
    if ($barCapable) {
        $bar = Get-JuicerNvidiaBar
        if ($bar -and -not $bar.Rebar) {
            $out += New-JuicerFinding 'Gráfica' 'Medio' 'Resizable BAR desactivado' 'Actívalo en la BIOS («Above 4G Decoding» y «Re-Size BAR Support»). NVIDIA lo usa juego a juego: según el título, de nada a un 10 %.'
        } elseif ($bar) {
            $out += New-JuicerFinding 'Gráfica' 'Ok' 'Resizable BAR activado'
        }
    }
    $out
}

# What each disk says about itself: Windows' health verdict and, from the
# SMART counters, how much of its rated life an SSD has used (Wear, in %),
# its temperature and the reads it could not recover.
function Get-JuicerDiskHealth {
    foreach ($d in @(Get-JuicerPhysicalDisks)) {
        $c = $null
        try { $c = $d | Get-StorageReliabilityCounter -ErrorAction Stop } catch { Write-Verbose "Sin contadores de $($d.FriendlyName): $_" }
        @{
            Name = [string]$d.FriendlyName; Media = [string]$d.MediaType; Bus = [string]$d.BusType; Health = [string]$d.HealthStatus
            Wear = $(if ($c) { $c.Wear }); Temperature = $(if ($c) { $c.Temperature }); ReadErrors = $(if ($c) { $c.ReadErrorsUncorrected })
        }
    }
}

function Get-JuicerDiskHealthFindings {
    param([object[]]$Disks)
    $out = @()
    foreach ($d in $Disks) {
        # MSFT_PhysicalDisk.HealthStatus, by name or by number: Healthy 0, Warning 1, Unhealthy 2 and Unknown 5.
        # Unknown says nothing about the disk (USB enclosures, RAID, virtual disks): its counters still can.
        $health = [string]$d.Health
        if ($health -in 'Warning', '1', 'Unhealthy', '2') {
            $title = if ($health -in 'Unhealthy', '2') { "El disco $($d.Name) está fallando" } else { "Windows avisa de que el disco $($d.Name) empieza a fallar" }
            $out += New-JuicerFinding 'Disco' 'Alto' $title 'Haz copia de seguridad cuanto antes; un disco que falla también se vuelve lento.'
            continue
        }
        if ($health -in '', 'Unknown', '5' -and $null -eq $d.Wear -and $null -eq $d.Temperature -and $null -eq $d.ReadErrors) {
            $out += New-JuicerFinding 'Disco' 'Info' "Windows no puede leer la salud del disco $($d.Name)" 'Pasa con discos en cajas USB, en RAID o virtuales: no quiere decir que esté mal. Puedes verla con CrystalDiskInfo.'
            continue
        }
        if ($d.ReadErrors -gt 0) {
            $out += New-JuicerFinding 'Disco' 'Alto' "El disco $($d.Name) tiene $($d.ReadErrors) lecturas que no pudo recuperar" 'Son datos que se han perdido o están a punto. Haz copia de seguridad y vigílalo con CrystalDiskInfo.'
        }
        # SSDs only: a hard disk reports no wear, or nonsense.
        if ($null -ne $d.Wear -and ($d.Media -eq 'SSD' -or ($d.Media -ne 'HDD' -and $d.Wear -gt 0))) {
            $w = [int]$d.Wear
            if ($w -ge 90) {
                $out += New-JuicerFinding 'Disco' 'Alto' "El SSD $($d.Name) ha gastado el $w % de su vida útil" 'Pasado el 100 % sigue funcionando, pero el fabricante ya no garantiza que guarde los datos. Haz copia de seguridad y planea cambiarlo.'
            } elseif ($w -ge 70) {
                $out += New-JuicerFinding 'Disco' 'Medio' "El SSD $($d.Name) ha gastado el $w % de su vida útil" 'Aún le queda, pero ten copia de seguridad de lo importante.'
            } else {
                $out += New-JuicerFinding 'Disco' 'Ok' "SSD $($d.Name): $w % de su vida útil gastada"
            }
        }
        # Outside 1–110 °C the sensor is not reporting.
        $t = [int]$d.Temperature
        # Hard disks are rated for up to about 60 °C; SSDs stand more, and slow down before they suffer.
        if ($t -ge $(if ($d.Media -eq 'HDD') { 60 } else { 70 }) -and $t -le 110) {
            $why = if ($d.Media -eq 'HDD') { 'Los discos duros mecánicos duran menos por encima de unos 60 °C. Dale más aire en la caja: un ventilador delante de los discos, y quítales el polvo.' }
            elseif ($d.Bus -eq 'NVMe') { 'A partir de unos 70 °C los NVMe bajan la velocidad para protegerse. Un disipador (muchas placas traen uno para el M.2) o más flujo de aire en la caja lo evita.' }
            else { 'Es mucho para un disco: puede bajar la velocidad para protegerse y durar menos. Más flujo de aire en la caja lo evita.' }
            $out += New-JuicerFinding 'Disco' 'Medio' "El disco $($d.Name) está a $t °C" $why
        }
    }
    $out
}

function Get-JuicerStorageAudit {
    $out = @()
    $sys = $env:SystemDrive
    $media = Get-JuicerDriveMedia $sys
    if ($media) {
        $label = '{0} ({1}, {2})' -f $media.Name, $media.Media, $media.Bus
        if ($media.Media -eq 'HDD') {
            $out += New-JuicerFinding 'Disco' 'Alto' "Windows está en un disco duro mecánico: $label" 'Es el mayor freno posible para el arranque y las cargas, y ningún ajuste lo compensa. Un SSD, aunque sea SATA, lo cambia todo.'
        } else {
            $out += New-JuicerFinding 'Disco' 'Info' "Windows en $label"
        }
    }

    try {
        $c = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$sys'" -ErrorAction Stop
        $pct = 100 * $c.FreeSpace / $c.Size
        $free = '{0} libres de {1} ({2:N0} %)' -f (Format-JuicerBytes $c.FreeSpace), (Format-JuicerBytes $c.Size), $pct
        $low = $c.FreeSpace -lt 20GB -or $pct -lt 20
        if ($c.FreeSpace -lt 20GB -or $pct -lt 10) {
            $out += New-JuicerFinding 'Disco' 'Alto' "Queda poco espacio en ${sys} $free" 'Un SSD casi lleno escribe mucho más lento, y Windows necesita sitio para la paginación y las actualizaciones. Usa Mantenimiento > Limpieza, o mueve juegos a otra unidad.' -Go 'TabMantenimiento'
        } elseif ($pct -lt 20) {
            $out += New-JuicerFinding 'Disco' 'Medio' "Espacio justo en ${sys} $free" 'Por debajo de un 20 % libre, los SSD empiezan a perder velocidad de escritura.'
        } else {
            $out += New-JuicerFinding 'Disco' 'Ok' "${sys} $free"
        }
        $out += @(Get-JuicerStorageSenseFinding -Low $low -State (Get-JuicerStorageSenseState) -Drive $sys)
    } catch {
        $out += New-JuicerUnreadFinding 'Disco' "No se ha podido leer el espacio libre de $sys" $_
    }

    try {
        $out += Get-JuicerDiskHealthFindings (Get-JuicerDiskHealth)
    } catch {
        $out += New-JuicerUnreadFinding 'Disco' 'No se ha podido leer la salud de los discos' $_
    }

    foreach ($lib in (Get-JuicerGameLibraries)) {
        $m = Get-JuicerDriveMedia $lib.Path
        if ($m -and $m.Media -eq 'HDD') {
            $out += New-JuicerFinding 'Disco' 'Alto' "Biblioteca de $($lib.Launcher) en disco duro mecánico: $($lib.Path)" 'Es lo que más alarga las pantallas de carga. Muévela a un SSD; Steam, Epic y Xbox permiten mover juegos sin volver a descargarlos.'
        } elseif ($m -and $m.Bus -eq 'NVMe') {
            $out += New-JuicerFinding 'Disco' 'Ok' "Biblioteca de $($lib.Launcher) en NVMe: $($lib.Path)" 'Lo mejor posible para cargas, y lo que necesitan los juegos con DirectStorage.'
        }
    }
    $out
}

# The state of virtualization-based security, asked once. Throws when Windows cannot answer.
function Get-JuicerDeviceGuard { Get-JuicerCimOnce 'Win32_DeviceGuard' 'root/Microsoft/Windows/DeviceGuard' }

# What is said of virtualization-based security when it is running, the same in the diagnosis and in «Listo
# para jugar»: a fact, not a fault. It protects, it is how new PCs come, and taking it away is Extremo. Tweak is
# the one that really takes it away: turning memory integrity off does nothing where it is not running, the
# rest goes with the hypervisor. Plain names it by its title, for whoever cannot look up an id.
function Get-JuicerVbsText {
    param([bool]$Hvci)
    $id = if ($Hvci) { 'seguridad.integridad' } else { 'seguridad.hipervisor' }
    $tweak = Find-JuicerTweak $id
    $also = if ($Hvci) { '' } else { ' (con ella dejan de funcionar WSL 2, Hyper-V y Windows Sandbox)' }
    @{
        Title = "Seguridad basada en virtualización activa, $(if ($Hvci) { 'con integridad de memoria (HVCI)' } else { 'sin integridad de memoria' })"
        Plain = "Protege el núcleo de Windows y cuesta algo de rendimiento en juegos. No es un fallo ni hay que arreglarlo. Si prefieres los FPS, está en Ajustes (modo avanzado), nivel Extremo: «$(if ($tweak) { $tweak.Title } else { $id })»${also}. Lee antes qué pierdes. Algún antitrampas la pide para funciones suyas, como el modo bajo demanda de Riot Vanguard."
        Tweak = $id
    }
}

function Get-JuicerSecurityAudit {
    $out = @()
    try {
        $dg = Get-JuicerDeviceGuard
        if ($dg.VirtualizationBasedSecurityStatus -eq 2) {
            # Without a button: the advice for this same PC may be not to touch it.
            $vbs = Get-JuicerVbsText (@($dg.SecurityServicesRunning) -contains 2)
            $out += New-JuicerFinding 'Seguridad' 'Info' $vbs.Title $vbs.Plain
        } else {
            $out += New-JuicerFinding 'Seguridad' 'Info' 'Seguridad basada en virtualización inactiva'
        }
    } catch {
        if (-not (Test-JuicerCimMissing $_)) { $out += New-JuicerUnreadFinding 'Seguridad' 'No se ha podido leer si la seguridad basada en virtualización está activa' $_ }
    }

    # Information only: whether to encrypt is a decision about the data, not
    # about frames.
    try {
        $vol = Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume `
            -Filter "DriveLetter='$env:SystemDrive'" -ErrorAction Stop
        if ($vol -and (Invoke-CimMethod -InputObject $vol -MethodName GetProtectionStatus).ProtectionStatus -eq 1) {
            $m = (Invoke-CimMethod -InputObject $vol -MethodName GetEncryptionMethod).EncryptionMethod
            # 5: the drive encrypts by itself (eDrive), at no cost to the CPU.
            if ($m -ne 5) {
                $out += New-JuicerFinding 'Seguridad' 'Info' "BitLocker activo en $env:SystemDrive, cifrando por software" 'Protege tus datos si te roban el equipo. En SSD NVMe muy rápidos cuesta algo en escrituras pequeñas y poco en juegos. Quitarlo es decisión tuya (Configuración > Privacidad y seguridad > Cifrado del dispositivo); Win Juicer no lo toca.'
            }
        }
    } catch {
        if (-not (Test-JuicerCimMissing $_)) { $out += New-JuicerUnreadFinding 'Seguridad' 'No se ha podido leer si BitLocker está activo' $_ }
    }
    $out
}

function Get-JuicerBootAudit {
    $out = @()
    try {
        $last = Get-JuicerLastBoot
        if ($last) {
            $detail = 'Hasta el escritorio {0:N1} s; después, {1:N1} s más cargando programas de inicio y servicios.' -f ($last.Main / 1000), ($last.Post / 1000)
            $sev = if ($last.Total -gt 90000) { 'Alto' } elseif ($last.Total -gt 45000) { 'Medio' } else { 'Ok' }
            $out += New-JuicerFinding 'Arranque' $sev ('Último arranque: {0:N1} s ({1})' -f ($last.Total / 1000), $last.When.ToString('g')) $detail
            if ($last.Post -gt $last.Main -and $last.Post -gt 20000) {
                $out += New-JuicerFinding 'Arranque' 'Medio' 'Lo que más tarda es lo que arranca después del escritorio' 'Revisa Programas de inicio: cada programa que se abre solo alarga ese tramo.' -Go 'TabInicio'
            }
        }
    } catch {
        $out += New-JuicerFinding 'Arranque' 'Info' 'Windows no tiene registros de tiempos de arranque' 'El registro de diagnóstico de rendimiento está vacío o desactivado en este equipo.'
    }

    try {
        $items = @(Get-JuicerStartupReview)
        $on = @($items | Where-Object { $_.Enabled })
        $junk = @($on | Where-Object { $_.Verdict -eq 'Prescindible' })
        $sev = if ($on.Count -gt 12 -or $junk.Count -ge 4) { 'Medio' } elseif ($on.Count -gt 6 -or $junk.Count -gt 0) { 'Bajo' } else { 'Ok' }
        $detail = 'Desactiva en Programas de inicio los que no necesites nada más encender.'
        # Win Juicer reads the switch of the Store apps, but does not change it.
        if (@($on | Where-Object { $_.Kind -eq 'Tienda' }).Count -gt 0) { $detail += ' Las apps de la Tienda se desactivan en Configuración > Aplicaciones > Inicio.' }
        if ($junk.Count -gt 0) { $detail = "$($junk.Count) son prescindibles: $(($junk | ForEach-Object { $_.Name }) -join ', '). Funcionan igual abriéndolos cuando los necesites. " + $detail }
        $out += New-JuicerFinding 'Arranque' $sev $(if ($on.Count -eq 1) { 'Un programa, tarea o servicio arranca con Windows' } else { "$($on.Count) programas, tareas y servicios arrancan con Windows" }) $detail -Go $(if ($sev -eq 'Ok') { '' } else { 'TabInicio' })
    } catch {
        $out += New-JuicerUnreadFinding 'Arranque' 'No se ha podido revisar lo que arranca con Windows' $_
    }
    $out
}

function Get-JuicerCatalogAudit {
    $out = @()
    $journal = Read-JuicerJournal
    # What reparar.turbo repairs is already in «Overclock y BIOS», with the figure.
    foreach ($t in (Get-JuicerCatalog | Where-Object { $_.Category -eq 'Reparación' -and $_.Id -ne 'reparar.turbo' })) {
        $s = Get-JuicerTweakState $t $journal
        if ($s.State -in 'Pendiente', 'Parcial') {
            $sev = if ($t.Impact -eq 'Alto') { 'Alto' } else { 'Medio' }
            $out += New-JuicerFinding 'Reparación' $sev $t.Title $t.Gain $t.Id
        }
    }
    # The same ones Empezar counts: what suits this PC, not a whole level, or one of them would say that
    # there is nothing left while the other lists something that is not worth applying here.
    $suits = @()
    try { $suits = @(Get-JuicerRecommendedTweaks (Get-JuicerHardwareProfile)) } catch { Write-JuicerLog "Diagnóstico: no se ha podido saber qué conviene a este equipo: $_" }
    $pending = @($suits | Where-Object { $_.Category -ne 'Reparación' -and (Get-JuicerTweakState $_ $journal).State -in 'Pendiente', 'Parcial' })
    if ($pending.Count -gt 0) {
        $title = if ($pending.Count -eq 1) { '1 ajuste recomendado para este equipo sin aplicar' } else { "$($pending.Count) ajustes recomendados para este equipo sin aplicar" }
        $out += New-JuicerFinding 'Ajustes' 'Bajo' $title "$(($pending | ForEach-Object { $_.Title }) -join ', '). Se aplican con «Aplicar lo recomendado para este equipo»."
    }
    $out
}

# What Win Juicer has changed on this PC, for the report: the first thing whoever helps in a forum asks.
# @{ Unread; Applied = @(@{ Date; Title; Id; Gone }); Games = @(@{ Exe; Fps }) }, the newest first. Gone is
# applied once and no longer in place, all of it. Drift is Get-JuicerDrift's, for whoever has it read
# already (it goes through the whole catalog); without it, it is read here.
function Get-JuicerReportChanges {
    param([System.Collections.IList]$Journal, $Drift)
    $r = @{ Unread = $false; Applied = @(); Games = @() }
    if ($null -eq $Journal) {
        try { $Journal = Read-JuicerJournal } catch { Write-JuicerLog "Informe sin los cambios de Win Juicer: $_"; $r.Unread = $true; return $r }
    }
    if ($null -eq $Drift) {
        try { $Drift = @(Get-JuicerDrift $Journal) } catch { Write-JuicerLog "Informe sin lo que ya no está puesto: $_"; $Drift = @() }
    }
    $gone = @($Drift | Where-Object { $_ -and $_.State -eq 'Pendiente' -and [string]$_.Kind -in '', 'Fps' } | ForEach-Object { [string]$_.Id })
    $entries = @($Journal | Where-Object { $_ -and $_.Id } | Sort-Object { ConvertTo-JuicerSortDate $(if ($_.LastAppliedAt) { $_.LastAppliedAt } else { $_.AppliedAt }) } -Descending)
    foreach ($e in $entries) {
        $id = [string]$e.Id
        $title = [string]$e.Title
        # Which DNS somebody chose can say more than they would like.
        if ($id -eq 'red.dns') { $title = 'DNS' }
        # The filter has its own record and is never here; if it ever were, it is nobody else's business.
        if ($id -match 'protec|shield' -or $title -match 'adult') { continue }
        if ($id -like 'fps:*') {
            if ($gone -notcontains $id) { $r.Games += @{ Exe = $id.Substring(4); Fps = $(if ($title -match ' (\d+) FPS') { [int]$Matches[1] } else { 0 }) } }
            continue
        }
        $r.Applied += @{ Date = (ConvertTo-JuicerSortDate $(if ($e.LastAppliedAt) { $e.LastAppliedAt } else { $e.AppliedAt })); Title = $title; Id = $id; Gone = ($gone -contains $id) }
    }
    $r
}

# Those changes as lines of the report.
function Format-JuicerReportChanges {
    param([Parameter(Mandatory)][hashtable]$Changes)
    if ($Changes.Unread) { 'Lo que ha cambiado Win Juicer'; '  No se ha podido leer el diario de cambios.'; return }
    $applied = @($Changes.Applied | Where-Object { $_ })
    "Lo que ha cambiado Win Juicer ($($applied.Count))"
    if ($applied.Count -eq 0) { '  Ahora no hay ningún ajuste de Win Juicer aplicado.' }
    foreach ($a in $applied) {
        $when = if ($a.Date -gt [datetime]::MinValue) { $a.Date.ToString('dd/MM/yyyy', [Globalization.CultureInfo]::InvariantCulture) } else { 'sin fecha' }
        "  $when  $($a.Title) ($($a.Id))$(if ($a.Gone) { ', ya no está puesto' })"
    }
    $games = @($Changes.Games | Where-Object { $_ })
    if ($games.Count -gt 0) {
        ''
        'Juegos con frame pacer'
        foreach ($g in $games) { "  $($g.Exe)$(if ($g.Fps -gt 0) { ": $($g.Fps) FPS" })" }
    }
}

# The diagnosis as a text file, to keep or to paste in a forum when asking
# for help: the most important first, then everything by area. Changes, if given, is Get-JuicerReportChanges's.
function Format-JuicerAuditReport {
    param([string[]]$Summary = @(), [object[]]$Findings = @(), [datetime]$When = (Get-Date), [hashtable]$Changes)
    $labels = @{ Alto = 'ALTO'; Medio = 'MEDIO'; Bajo = 'BAJO'; Info = 'INFO'; Ok = 'OK' }
    $l = New-Object System.Collections.ArrayList
    [void]$l.Add(('Win Juicer — diagnóstico del {0}' -f $When.ToString('g')))
    # Which Win Juicer wrote it: the first thing whoever reads it in a forum needs, with the exact number.
    $version = Get-JuicerVersion
    [void]$l.Add('Win Juicer, ' + (Format-JuicerVersion $version) + $(if ($version -and (Get-JuicerVersionDate $version)) { " ($version)" } else { '' }))
    [void]$l.Add('')
    [void]$l.Add('Este equipo')
    foreach ($s in $Summary) { [void]$l.Add("  $s") }
    if ($Changes) {
        [void]$l.Add('')
        foreach ($s in @(Format-JuicerReportChanges $Changes)) { [void]$l.Add([string]$s) }
    }
    $top = @($Findings | Where-Object { $_.Severity -in 'Alto', 'Medio' } | Sort-Object { $script:SeverityOrder[$_.Severity] })
    if ($top.Count -gt 0) {
        [void]$l.Add('')
        [void]$l.Add('Lo que más rinde arreglar')
        $n = 0
        foreach ($f in $top) { $n++; [void]$l.Add(('  {0}. [{1}] {2}' -f $n, $labels[$f.Severity], $f.Title)) }
    }
    $area = ''
    foreach ($f in $Findings) {
        if ($f.Area -ne $area) { $area = $f.Area; [void]$l.Add(''); [void]$l.Add($area) }
        [void]$l.Add(('  [{0}] {1}' -f $labels[$f.Severity], $f.Title))
        if ($f.Detail) { [void]$l.Add("        $($f.Detail)") }
    }
    ($l -join [Environment]::NewLine) + [Environment]::NewLine
}

# Account and computer names that are also words of the report. Replacing them everywhere would blank half
# of it («(usuario) 11», «Listo para (usuario)»): they are only taken out of paths and of «EQUIPO\cuenta».
$script:ReportWords = @(
    'windows', 'win', 'juicer', 'usuario', 'user', 'admin', 'administrador', 'administrator', 'equipo', 'pc', 'portatil', 'portátil', 'sobremesa', 'casa'
    'juego', 'juegos', 'game', 'games', 'gaming', 'gamer', 'bios', 'cpu', 'gpu', 'ram', 'disco', 'red', 'wifi', 'audio', 'monitor', 'pantalla', 'sistema', 'memoria'
    'steam', 'epic', 'xbox', 'nvidia', 'geforce', 'amd', 'radeon', 'ryzen', 'intel', 'core', 'asus', 'msi', 'lenovo', 'dell', 'acer', 'samsung', 'luz'
)

# A name that is only taken out where there is no doubt: a word of the report, or too short to look for.
function Test-JuicerReportWord {
    param([string]$Name)
    $Name.Length -lt 3 -or $script:ReportWords -contains $Name
}

# The text without who and where: what gets pasted in a forum. Users are the accounts, as «EQUIPO\cuenta»
# or just the name; Computer, the name of the PC.
function ConvertTo-JuicerShareText {
    param([string]$Text, [string[]]$Users = @(), [string]$Computer = '')
    $out = [regex]::Replace($Text, '(?i)[A-Z]:\\Users\\(?!(?:Public|Default)\\)[^\\/:*?"<>|\r\n«»]+', '%USERPROFILE%')
    $names = @()
    foreach ($u in @($Users | Where-Object { $_ })) {
        $domain, $name = if ($u.Contains('\')) { $u -split '\\', 2 } else { '', $u }
        if (-not $name) { continue }
        foreach ($d in @($domain, $Computer | Where-Object { $_ } | Select-Object -Unique)) {
            $out = [regex]::Replace($out, "(?i)(?<![\p{L}\p{N}])$([regex]::Escape("$d\$name"))(?![\p{L}\p{N}])", '(usuario)')
        }
        $names += @{ Name = $name; As = '(usuario)' }
    }
    if ($Computer) { $names += @{ Name = $Computer; As = '(equipo)' } }
    # The longest first: a PC called «ANA-PC» of an account called «Ana».
    foreach ($n in @($names | Sort-Object { $_.Name.Length } -Descending)) {
        if (Test-JuicerReportWord $n.Name) { continue }
        $out = [regex]::Replace($out, "(?i)(?<![\p{L}\p{N}])$([regex]::Escape($n.Name))(?![\p{L}\p{N}])", $n.As)
    }
    $out
}

# Who and where this PC is, for ConvertTo-JuicerShareText: the account Win Juicer runs with, the one of
# the session (they can differ) and the computer's name.
function Get-JuicerReportNames {
    $users = @("$([Environment]::UserDomainName)\$([Environment]::UserName)")
    try {
        $s = Get-JuicerSessionUser
        if ($s) { $users += "$($s.Domain)\$($s.User)" }
    } catch { Write-Verbose "Sin usuario de la sesión: $_" }
    @{ Users = @($users | Select-Object -Unique); Computer = [Environment]::MachineName }
}

# What to say about the names once the report is saved: in the file itself, in the window and in the console.
function Get-JuicerReportNotice {
    param([hashtable]$Who = (Get-JuicerReportNames))
    $user = @($Who.Users | Where-Object { $_ -and (Test-JuicerReportWord (([string]$_ -split '\\', 2)[-1])) }).Count -gt 0
    $pc = $Who.Computer -and (Test-JuicerReportWord $Who.Computer)
    if ($user -and $pc) { return 'Revisa este informe antes de publicarlo: tu nombre de usuario y el de tu equipo pueden seguir en él, porque son muy cortos o palabras corrientes.' }
    if (-not $user -and -not $pc) { return 'Se han quitado de este informe tu nombre de usuario y el de tu equipo. Revísalo antes de publicarlo.' }
    "Revisa este informe antes de publicarlo: $(if ($user) { 'tu nombre de usuario' } else { 'el nombre de tu equipo' }) puede seguir en él, porque es muy corto o una palabra corriente."
}

# The report goes to a forum: without the names of the account and the PC. The screen keeps them. Changes, if
# given, is what Win Juicer has changed (Get-JuicerReportChanges).
function Save-JuicerAuditReport {
    param([string]$Path, [string[]]$Summary, [object[]]$Findings, [hashtable]$Changes)
    if (-not $Path) { $Path = Join-Path (Get-JuicerDesktopFolder) ('WinJuicer-diagnostico-{0:yyyyMMdd-HHmm}.txt' -f (Get-Date)) }
    $who = Get-JuicerReportNames
    $text = ConvertTo-JuicerShareText (Format-JuicerAuditReport $Summary $Findings -Changes $Changes) $who.Users $who.Computer
    $text += [Environment]::NewLine + (Get-JuicerReportNotice $who) + [Environment]::NewLine
    # With BOM, so the Notepad of any Windows reads the accents right.
    [IO.File]::WriteAllText($Path, $text, (New-Object Text.UTF8Encoding $true))
    $Path
}

# --- From one review to the next ---------------------------------------------------

function Get-JuicerAuditStatePath { Join-Path (Get-JuicerHome) 'revisiones.json' }

# The same problem has the same id in every review, although its title says «72 °C» one day and
# «75 °C» the next: the area and the tweak that solves it or, without one, the title without the
# words that carry a number.
function Get-JuicerFindingId {
    param([Parameter(Mandatory)]$Finding)
    $what = if ($Finding.Fix) { [string]$Finding.Fix } else {
        (@([string]$Finding.Title -split '\s+' | Where-Object { $_ -and $_ -notmatch '\d' }) -join ' ').ToLowerInvariant()
    }
    "$($Finding.Area)|$what"
}

# The reviews noted down so far, oldest first. A file that makes no sense counts as none: it is only a
# comparison. One that cannot be read now throws, so that nobody writes over it.
function Read-JuicerAuditState {
    $path = Get-JuicerAuditStatePath
    if (-not (Test-Path -LiteralPath $path)) { return }
    $text = Read-JuicerText $path
    $data = $null
    try { $data = ConvertTo-JuicerHashtable ($text | ConvertFrom-Json) } catch { Write-JuicerLog "revisiones.json dañado, se ignora: $_" }
    if ($data -is [hashtable]) { @($data.Reviews) | Where-Object { $_ -is [hashtable] -and $_.Date } }
}

# How the PC was in the previous review and how it is now, in a sentence; '' without a previous one.
# «Por arreglar» is what the report calls «Lo que más rinde arreglar»: Alto and Medio. No score out
# of 100: it would be an invented number.
function Format-JuicerAuditTrend {
    param($Before, $After)
    if (-not $Before -or -not $After) { return '' }
    $was = [int]$Before.Alto + [int]$Before.Medio
    $left = [int]$After.Alto + [int]$After.Medio
    $when = Format-JuicerLongDate ([datetime]$Before.Date)
    if ($was -eq 0 -and $left -eq 0) { return "Nada importante por arreglar, igual que la última vez ($when)." }
    $old = @($Before.Ids)
    $new = @(@($After.Ids) | Where-Object { $_ -and $old -notcontains $_ }).Count
    if ($was -eq $left -and $new -eq 0) { return "Por arreglar queda lo mismo que la última vez ($when): $(Format-JuicerCount $left 'cosa')." }
    $first = if ($was -eq 0) { "La última vez ($when) no había nada importante por arreglar" } else { "La última vez ($when) había $(Format-JuicerCount $was 'cosa') por arreglar" }
    $second = if ($left -eq 0) { 'ahora no queda ninguna.' } elseif ($left -eq 1) { 'ahora hay 1.' } else { "ahora hay $left." }
    if ($was -gt 0 -and $new -gt 0) { $second += $(if ($new -eq 1) { ' Una no estaba entonces.' } else { " $new no estaban entonces." }) }
    "$first; $second"
}

# What is worth knowing if it changes between two reviews, from the hardware profile: Windows
# («26200.7462»), the driver of each dedicated card, the BIOS, and the speed and number of the memory modules.
# What could not be read is left out: a bad day must not look like a change.
function Get-JuicerPcFacts {
    param([hashtable]$Hw = @{}, [string]$Bios = '')
    $f = @{}
    if ([int]$Hw.Build -gt 0 -and [int]$Hw.Ubr -gt 0) { $f.Windows = "$([int]$Hw.Build).$([int]$Hw.Ubr)" }
    $drivers = @{}
    foreach ($g in @($Hw.Gpus | Where-Object { $_ -and $_.Discrete -and $_.Name -and $_.DriverVersion })) {
        $drivers[[string]$g.Name] = $(if ($g.Vendor -eq 'NVIDIA') { Format-JuicerGpuDriver ([string]$g.DriverVersion) } else { [string]$g.DriverVersion })
    }
    if ($drivers.Count -gt 0) { $f.Drivers = $drivers }
    if ($Bios.Trim()) { $f.Bios = $Bios.Trim() }
    $modules = @($Hw.Modules | Where-Object { $_ })
    $speeds = @($modules | ForEach-Object { [int]$_.ConfiguredClockSpeed } | Where-Object { $_ -gt 0 })
    if ($modules.Count -gt 0 -and $speeds.Count -eq $modules.Count) { $f.RamSpeed = [int]($speeds | Measure-Object -Minimum).Minimum; $f.RamModules = $modules.Count }
    $f
}

# The same, of this PC, only if the review has just read its hardware: nothing is asked just for this. The
# cards again, because the profile may be from when the window was opened.
function Read-JuicerPcFacts {
    if (-not $script:HardwareProfile) { return @{} }
    try {
        $hw = $script:HardwareProfile.Clone()
        $bios = ''
        if (Test-JuicerWindows) {
            $hw.Gpus = @(Get-JuicerGpuInfo)
            $bios = [string]@(Get-JuicerCimOnce 'Win32_BIOS' | ForEach-Object { $_.SMBIOSBIOSVersion })[0]
        }
        Get-JuicerPcFacts $hw $bios
    } catch {
        Write-JuicerLog "Diagnóstico: sin apuntar las versiones de este equipo: $_"
        @{}
    }
}

# What has changed in the PC between two reviews, in one sentence, or ''. Facts and no judgement: that a
# driver is new does not make it the culprit. Only what is known of both reviews. The memory, only if it runs
# slower than it did with the same modules: that one does have a usual reason.
function Format-JuicerFactChanges {
    param($Before, $After)
    if (-not $Before -or -not $After -or $Before.Facts -isnot [System.Collections.IDictionary] -or $After.Facts -isnot [System.Collections.IDictionary]) { return '' }
    $was = $Before.Facts
    $now = $After.Facts
    $list = @()
    if ($was.Windows -and $now.Windows -and [string]$was.Windows -ne [string]$now.Windows) { $list += "Windows, $($was.Windows) → $($now.Windows)" }
    if ($was.Drivers -is [System.Collections.IDictionary] -and $now.Drivers -is [System.Collections.IDictionary]) {
        foreach ($name in @($now.Drivers.Keys | Sort-Object)) {
            $old = [string]$was.Drivers[$name]
            if ($old -and $old -ne [string]$now.Drivers[$name]) { $list += "driver de $name, $old → $($now.Drivers[$name])" }
        }
    }
    if ($was.Bios -and $now.Bios -and [string]$was.Bios -ne [string]$now.Bios) { $list += "BIOS, $($was.Bios) → $($now.Bios)" }
    $note = ''
    if ([int]$was.RamModules -gt 0 -and [int]$was.RamModules -eq [int]$now.RamModules -and [int]$now.RamSpeed -gt 0 -and [int]$now.RamSpeed -lt [int]$was.RamSpeed) {
        $list += "velocidad de la RAM, $([int]$was.RamSpeed) → $([int]$now.RamSpeed) MT/s"
        $note = ' La RAM suele bajar así al actualizar la BIOS o borrar sus ajustes, que quita el XMP/EXPO.'
    }
    if ($list.Count -eq 0) { return '' }
    "Desde la última revisión ($(Format-JuicerLongDate ([datetime]$Before.Date))) $(if ($list.Count -eq 1) { 'ha cambiado' } else { 'han cambiado' }): $($list -join '; ').$note"
}

# Notes down a finished review and returns how it compares with the one before (Format-JuicerAuditTrend),
# followed by what has changed in the PC since then (Format-JuicerFactChanges). AsParts gives the two apart,
# @{ Trend; Facts }: the first stops being true as soon as something is put right, the second does not.
# A review with a part that failed is neither noted down nor compared: what it did not look at would
# pass for solved. For the same reason, two reviews that could not look at the same things are not compared;
# what has changed in the PC is told all the same. Facts is Get-JuicerPcFacts's (read here if not given).
function Update-JuicerAuditState {
    param([object[]]$Findings = @(), [datetime]$Now = (Get-Date), [hashtable]$Facts, [switch]$AsParts)
    $all = @($Findings | Where-Object { $_ })
    if ($all.Count -eq 0 -or @($all | Where-Object { $_.Area -eq 'Diagnóstico' }).Count -gt 0) {
        if ($AsParts) { return @{ Trend = ''; Facts = '' } }
        return ''
    }
    if ($null -eq $Facts) { $Facts = Read-JuicerPcFacts }
    $entry = @{ Date = $Now.ToString('s') }
    foreach ($s in 'Alto', 'Medio', 'Bajo') { $entry[$s] = @($all | Where-Object { $_.Severity -eq $s }).Count }
    $entry.Ids = @($all | Where-Object { $_.Severity -in 'Alto', 'Medio' } | ForEach-Object { Get-JuicerFindingId $_ } | Select-Object -Unique)
    $entry.Unread = @($all | Where-Object { $_.Unread } | ForEach-Object { [string]$_.Title } | Sort-Object -Unique) -join '|'
    if ($Facts.Count -gt 0) { $entry.Facts = $Facts }
    $before = $null
    $lock = $null
    try {
        $lock = Enter-JuicerLock 'revisiones'
        $list = @(Read-JuicerAuditState)
        if ($list.Count -gt 0) { $before = $list[-1] }
        Write-JuicerTextAtomic (Get-JuicerAuditStatePath) (ConvertTo-JuicerJson @{ Version = 1; Reviews = @(@($list) + $entry | Select-Object -Last 20) })
    } catch {
        Write-JuicerLog "No se pudo apuntar la revisión: $_"
    } finally {
        Exit-JuicerLock $lock
    }
    $trend = if ($before -and [string]$before.Unread -ne $entry.Unread) { '' } else { Format-JuicerAuditTrend $before $entry }
    $moved = Format-JuicerFactChanges $before $entry
    if ($AsParts) { return @{ Trend = $trend; Facts = $moved } }
    "$trend $moved".Trim()
}

# The findings of the last review, with what «Listo para jugar» has just read again: one that carries
# ReadyKey and whose line is fine now is «hecho», as Update-JuicerFindingsForState does with the ones that a
# tweak solves. A line that is not there, or is still wrong, changes nothing; and one that goes wrong
# does not bring a problem back: only a new review can tell. Lines are Get-JuicerReadyStatus's.
function Update-JuicerFindingsForReady {
    param([object[]]$Findings, [object[]]$Lines)
    foreach ($f in @($Findings | Where-Object { $_ })) {
        $line = $null
        if ($f.ReadyKey -and $f.Severity -in 'Alto', 'Medio', 'Bajo') { $line = @($Lines | Where-Object { $_ -and $_.Key -eq $f.ReadyKey })[0] }
        if (-not $line -or -not $line.Ok -or $line.Info) { $f; continue }
        $done = $f.Clone()
        $done.Severity = 'Ok'
        $done.Title = "$($f.Title): hecho"
        $done
    }
}

# Undervolt and overclock: the recipe for this processor and card, and
# whether what was applied is still there and stable.
function Get-JuicerFineTuneAudit {
    $gpus = @(Get-JuicerVideoControllers | ForEach-Object { Get-JuicerGpuTraits $_.Name })
    $out = @(Get-JuicerTuneCheck)
    $out += Get-JuicerTuneGuideFindings (Get-JuicerCpuInfo) $gpus (Test-JuicerLaptop)
    $out
}

# The tabs of the window by the name the texts give them. Some are hidden until you ask for them, so a
# text that sends to one needs the button that opens it.
$script:FindingPlaces = @{ Arranque = 'TabInicio'; Mantenimiento = 'TabMantenimiento'; 'Ajuste fino' = 'TabAjusteFino'; 'Mi red' = 'TabRed' }

# A finding that says «en la pestaña …» without saying where to go (its Go) gets it from its own words. Only
# here: what a tab draws about itself has no use for a button that leads to it.
function Add-JuicerFindingPlace {
    param([Parameter(Mandatory)][hashtable]$Finding)
    if (-not $Finding.Go) {
        foreach ($name in $script:FindingPlaces.Keys) {
            if ([string]$Finding.Detail -match "pestaña «?$([regex]::Escape($name))") { $Finding.Go = $script:FindingPlaces[$name]; break }
        }
    }
    $Finding
}

# OnSection, if given, is told the name of each part as it starts: the
# window shows it while the diagnosis runs.
function Get-JuicerAudit {
    param([scriptblock]$OnSection)
    $sections = @(
        @('Sistema', ${function:Get-JuicerSystemAudit}), @('Procesador y memoria', ${function:Get-JuicerHardwareAudit}),
        @('Overclock y BIOS', ${function:Get-JuicerTuningAudit}), @('Estabilidad', ${function:Get-JuicerStabilityAudit}),
        @('Gráfica', ${function:Get-JuicerGraphicsAudit}), @('Gráfica', ${function:Get-JuicerGpuTuningAudit}), @('Audio', ${function:Get-JuicerAudioAudit}), @('Combinaciones', ${function:Get-JuicerComboAudit}),
        @('Discos', ${function:Get-JuicerStorageAudit}), @('Red', ${function:Get-JuicerNetworkAudit}),
        @('Seguridad', ${function:Get-JuicerSecurityAudit}), @('Arranque seguro', ${function:Get-JuicerBootSecurityAudit}), @('Arranque', ${function:Get-JuicerBootAudit}), @('Portátil', ${function:Get-JuicerLaptopAudit}),
        @('Programas', ${function:Get-JuicerSoftwareAudit}), @('Ajuste fino', ${function:Get-JuicerFineTuneAudit}),
        @('Ajustes', ${function:Get-JuicerCatalogAudit})
    )
    $all = @()
    foreach ($s in $sections) {
        if ($OnSection) { & $OnSection $s[0] }
        try {
            $all += @(& $s[1] | ForEach-Object { if ($_ -is [hashtable]) { Add-JuicerFindingPlace $_ } else { $_ } })
        } catch {
            Write-JuicerLog "Diagnóstico: la parte «$($s[0])» falló: $_ $($_.InvocationInfo.PositionMessage)"
            $all += New-JuicerFinding 'Diagnóstico' 'Info' "Una parte del diagnóstico ($($s[0])) falló: $_"
        }
    }
    $all
}

# --- Ready to play ------------------------------------------------------------------
#
# What matters for a game, in one glance, read-only. The builder is pure (fake inputs in the
# tests); Get-JuicerReadyInputs reads this PC. Anything that could not be read is null in the
# inputs and simply not in the list: «unknown» is never shown as good or as bad.

# The plan by its GUID: Rendimiento (Win Juicer's, Ultimate, High performance), Equilibrado,
# Economizador, or Otro.
function Get-JuicerPlanKind {
    param([string]$Guid)
    $g = ([string]$Guid).Trim().ToLowerInvariant()
    if (-not $g) { return $null }
    if ($g -in $script:JuicerPlan, $script:UltimatePlan, $script:HighPerfPlan) { return 'Rendimiento' }
    if ($g -eq $script:BalancedPlan) { return 'Equilibrado' }
    if ($g -eq $script:PowerSaverPlan) { return 'Economizador' }
    'Otro'
}

# In: GameMode, HagsConfigured, HagsRestart (configured after the last boot), Windowed, Rebar
# (booleans or null); RebarGuess (a false Rebar is only a hint, see Test-JuicerRebarRanges);
# GameDvr (Game Bar records in the background: true, false or null);
# PlanKind, CpuMax (the processor's maximum state plugged in, %) and OwnPlan (false
# where Win Juicer's plan does not suit this PC, see Test-JuicerOwnPlanSuits);
# OnBattery (null on a desktop); MonitorHz and MonitorMaxHz (0 when unknown);
# Vbs and Hvci (virtualization-based security / memory integrity running, null unknown);
# Audio (the default output, see ConvertTo-JuicerAudioInfo; null unknown);
# VrrOptimize (VRROptimizeEnable token, null unknown) and MonitorUse (VRR, Fijo… of the main monitor).
# Out: @{ Key; Ok; Info; Title; Reason } per thing known, always in the same order. Info lines
# are context, not a verdict: they carry Ok = true so nothing counts them as «por mirar».
# A line that is not Ok may say how to solve it: Fix, the tweak that does it, or Open, the page of
# Settings where it is done; and Plain, the reason without the id of the tweak, for a window that draws
# a button instead or has nowhere to look an id up. «vbs» has Plain too, although it never has a button.
function Get-JuicerReadyStatus {
    param([hashtable]$In)
    $out = New-Object System.Collections.ArrayList
    $add = {
        param($k, $ok, $t, $r, $more)
        $line = @{ Key = $k; Ok = [bool]$ok; Title = $t; Reason = $r }
        if ($more) { foreach ($n in @($more.Keys)) { $line[$n] = $more[$n] } }
        [void]$out.Add($line)
    }
    if ($null -ne $In.GameMode) {
        if ($In.GameMode) { & $add 'modo' $true 'Modo juego activado' '' }
        else { & $add 'modo' $false 'Modo juego desactivado' 'Windows no prioriza el juego en primer plano. Actívalo en Configuración > Juegos > Modo de juego, o con el ajuste «juegos.modo».' @{ Fix = 'juegos.modo'; Plain = 'Windows no prioriza el juego en primer plano. Está en Configuración > Juegos > Modo de juego.' } }
    }
    if ($null -ne $In.HagsConfigured) {
        if (-not $In.HagsConfigured) {
            & $add 'hags' $false 'Programación de GPU acelerada por hardware desactivada' 'Baja algo la latencia y es obligatoria para la generación de fotogramas de DLSS. Ajuste «juegos.hags» (hace falta reiniciar).' @{ Fix = 'juegos.hags'; Plain = 'Baja algo la latencia y es obligatoria para la generación de fotogramas de DLSS. Hace falta reiniciar.' }
        } elseif ($In.HagsRestart) {
            & $add 'hags' $false 'Programación de GPU acelerada por hardware: configurada, pero aún no activa' 'Está puesta, pero Windows no la usa hasta reiniciar (Reiniciar, no Apagar: con el Inicio rápido apagar no cuenta).'
        } else {
            & $add 'hags' $true 'Programación de GPU acelerada por hardware activa' ''
        }
    }
    if ($null -ne $In.Windowed) {
        if ($In.Windowed) { & $add 'ventana' $true 'Optimizaciones para juegos en ventana activadas' '' }
        else {
            # Only when the token says 0 outright: absent means Windows's own default, which is unknown and omitted.
            $why = 'Los juegos DirectX 10 y 11 en ventana o sin bordes no usan el modelo de presentación moderno: más latencia, y sin VRR en ventana.'
            if ($In.MonitorUse -eq 'VRR') { $why += ' Tu monitor es VRR y en ventana no lo aprovecha.' }
            & $add 'ventana' $false 'Optimizaciones para juegos en ventana desactivadas' ($why + ' Ajuste «juegos.ventana».') @{ Fix = 'juegos.ventana'; Plain = $why }
        }
    }
    # VRROptimizeEnable (juegos.vrr): only means something with a VRR monitor, and only an explicit 0 is a verdict.
    if ($null -ne $In.VrrOptimize -and $In.MonitorUse -eq 'VRR') {
        if ($In.VrrOptimize) { & $add 'vrr' $true 'Frecuencia variable también en juegos que no la piden, activada' '' }
        else {
            $why = 'Tu monitor es VRR, pero Windows la tiene apagada para los juegos DirectX 11 que no la activan por sí mismos: tirones y cortes cuando los FPS no llegan a los Hz.'
            & $add 'vrr' $false 'Frecuencia variable en juegos que no la piden, desactivada' ($why + ' Ajuste «juegos.vrr».') @{ Fix = 'juegos.vrr'; Plain = $why }
        }
    }
    if ($null -ne $In.GameDvr) {
        if ($In.GameDvr) { & $add 'grabacion' $false 'Game Bar graba en segundo plano' 'Graba en segundo plano: cuesta FPS aunque nunca guardes un clip. Ajuste «juegos.grabacion» (no afecta a NVIDIA, AMD ni OBS).' @{ Fix = 'juegos.grabacion'; Plain = 'Cuesta FPS aunque nunca guardes un clip. Quitarlo no afecta a las grabaciones de NVIDIA, AMD ni OBS.' } }
        else { & $add 'grabacion' $true 'Sin grabación de Game Bar en segundo plano' '' }
    }
    if ($null -ne $In.Rebar) {
        if ($In.Rebar) { & $add 'rebar' $true 'Resizable BAR activado' '' }
        elseif ($In.RebarGuess) { & $add 'rebar' $false 'Resizable BAR parece desactivado' 'Confírmalo en AMD Software, Intel Graphics Software o GPU-Z y, si está apagado, actívalo en la BIOS («Above 4G Decoding» y «Re-Size BAR Support»).' }
        else { & $add 'rebar' $false 'Resizable BAR desactivado' 'Actívalo en la BIOS («Above 4G Decoding» y «Re-Size BAR Support»). Ningún programa puede hacerlo desde Windows.' }
    }
    if ($In.PlanKind) {
        $cap = $null -ne $In.CpuMax -and [int]$In.CpuMax -gt 0 -and [int]$In.CpuMax -lt 100
        if ($In.PlanKind -eq 'Economizador') {
            if ($In.OwnPlan -eq $false) {
                & $add 'energia' $false 'Plan de energía: Economizador' 'Limita el procesador para ahorrar energía, también enchufado. Elige «Equilibrado» en Panel de control > Opciones de energía.'
            } else {
                & $add 'energia' $false 'Plan de energía: Economizador' 'Limita el procesador para ahorrar energía, también enchufado. Elige «Equilibrado» o el plan de Win Juicer (ajuste «energia.plan»).' @{ Fix = 'energia.plan'; Plain = 'Limita el procesador para ahorrar energía, también enchufado. El plan de Win Juicer no lo hace.' }
            }
        } elseif ($cap) {
            & $add 'energia' $false ('El plan de energía limita el procesador al {0} %' -f [int]$In.CpuMax) 'Alguien bajó el «Estado máximo del procesador»: nunca llega a su frecuencia máxima. Si lo bajaste tú a propósito, déjalo; si no, súbelo a 100 % en Opciones de energía o con el ajuste «reparar.turbo».' @{ Fix = 'reparar.turbo'; Plain = 'Alguien bajó el «Estado máximo del procesador»: nunca llega a su frecuencia máxima. Si lo bajaste tú a propósito, déjalo.' }
        } else {
            $name = switch ($In.PlanKind) { 'Rendimiento' { 'máximo rendimiento' } 'Equilibrado' { 'Equilibrado' } default { 'personalizado' } }
            & $add 'energia' $true "Plan de energía: $name" ''
        }
    }
    if ($null -ne $In.OnBattery) {
        if ($In.OnBattery) { & $add 'bateria' $false 'Funcionando con batería' 'El portátil limita procesador y gráfica aunque elijas el máximo rendimiento. Para jugar, conecta el cargador.' }
        else { & $add 'bateria' $true 'Enchufado a la corriente' '' }
    }
    # Battery saver (Windows 10 «Ahorro de batería»; «Ahorro de energía» from 24H2). Read only:
    # Win Juicer neither turns it on nor off, it says what Windows will do. Only laptops give it.
    if ($null -ne $In.OnBattery -and ($null -ne $In.BatterySaver -or $null -ne $In.BatterySaverAt)) {
        $nm = if ([int]$In.Build -ge 26100) { 'Ahorro de energía' } else { 'Ahorro de batería' }
        if ($In.BatterySaver -eq $true -and -not $In.OnBattery) {
            # From 24H2 it can stay on with the charger in.
            & $add 'ahorro' $false "${nm} activo, aunque estás enchufado" 'Baja el brillo y puede limitar el procesador. Para jugar, apágalo en Configuración > Sistema > Energía y batería > Ahorro de energía.' @{ Open = 'ms-settings:batterysaver' }
        } elseif ($In.BatterySaver -eq $true) {
            $off = if ([int]$In.Build -ge 26100) { 'Conecta el cargador y, si sigue puesto, apágalo en Configuración > Sistema > Energía y batería.' } else { 'Conecta el cargador (se apaga solo al cargar) o desactívalo en Configuración > Sistema > Batería.' }
            & $add 'ahorro' $false "${nm} activo: Windows limita apps en segundo plano y brillo" "Con el ahorro puesto, Windows frena las apps de fondo, baja el brillo y puede limitar el procesador: no es el equipo que quieres para jugar. $off" @{ Open = 'ms-settings:batterysaver' }
        } elseif ($null -ne $In.BatterySaverAt -and [int]$In.BatterySaverAt -gt 0) {
            [void]$out.Add(@{ Key = 'ahorro'; Ok = $true; Info = $true; Title = "${nm}: se activa al $([int]$In.BatterySaverAt) %"
                    Reason = 'Con batería, a ese nivel Windows limita las apps en segundo plano y baja el brillo. Si juegas sin cargador, notarás el recorte; enchufado no pasa. Se cambia en Configuración > Sistema > Batería.' })
        } elseif ($null -ne $In.BatterySaverAt) {
            [void]$out.Add(@{ Key = 'ahorro'; Ok = $true; Info = $true; Title = "${nm}: no se activa solo"
                    Reason = 'Windows sólo lo pone si lo activas tú a mano.' })
        }
    }
    $hz = [int]$In.MonitorHz
    $max = [int]$In.MonitorMaxHz
    if ($hz -gt 0 -and $max -gt 0) {
        if ($max -gt $hz + 1) { & $add 'monitor' $false "Monitor a $hz Hz, admite $max Hz" 'Cámbialo en Configuración > Sistema > Pantalla > Pantalla avanzada > Frecuencia de actualización. Si no aparece, el cable o el puerto no dan para más.' @{ Open = 'ms-settings:display-advanced' } }
        else { & $add 'monitor' $true "Monitor a su frecuencia máxima ($hz Hz)" '' }
    }
    # The default output: Bluetooth, enhancements, 48 kHz and what the engine period allows (Audio.ps1).
    foreach ($l in @(Get-JuicerAudioReadyLines $In.Audio)) { [void]$out.Add($l) }
    # Information only, never a warning: it protects the kernel and costs some FPS, and what to do
    # about it is a decision about security (disabling it is Extremo). Not running: nothing to say.
    if ($In.Vbs -eq $true) {
        $vbs = Get-JuicerVbsText ($In.Hvci -eq $true)
        $which = "$(if ($In.Hvci -eq $true) { 'quitar la integridad de memoria' } else { 'quitarla' }) es del nivel Extremo («$($vbs.Tweak)»)"
        [void]$out.Add(@{ Key = 'vbs'; Ok = $true; Info = $true; Title = $vbs.Title; Plain = $vbs.Plain
                Reason = "Protege el núcleo de Windows a cambio de algo de rendimiento en juegos. Sólo informativo: $which y decides tú, sabiendo qué pierdes." })
    }
    $out.ToArray()
}

# Whether a setting Win Juicer applied (the journal entry) was last written after the
# given boot, i.e. it still waits for a restart. The last write counts, not the first:
# a setting changed again after a reboot needs another one. Entries from before
# LastAppliedAt existed fall back to AppliedAt.
function Test-JuicerAppliedAfterBoot {
    param($Entry, $Boot)
    if (-not $Entry -or -not $Boot) { return $false }
    $when = if ($Entry.LastAppliedAt) { $Entry.LastAppliedAt } else { $Entry.AppliedAt }
    if (-not $when) { return $false }
    try { ([datetime]$when) -gt $Boot } catch { $false }
}

# Windowed-game optimizations as Windows has them: true or false only when the
# DirectXUserGlobalSettings string says so. Without the SwapEffectUpgradeEnable
# token Windows uses its own default for the build, which this cannot see: null (unknown),
# not «off».
function Get-JuicerWindowedState {
    $reg = Read-JuicerReg 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings'
    $v = Get-JuicerTokenValue (ConvertFrom-JuicerTokenString (Get-JuicerRegString $reg)) 'SwapEffectUpgradeEnable'
    if ($null -eq $v) { return $null }
    [string]$v -eq '1'
}

# The «Frecuencia de actualización variable» switch of Settings > Graphics (juegos.vrr), from the same
# token string: true or false only when VRROptimizeEnable is written; null (unknown) otherwise.
function Get-JuicerVrrOptimizeState {
    $reg = Read-JuicerReg 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings'
    $v = Get-JuicerTokenValue (ConvertFrom-JuicerTokenString (Get-JuicerRegString $reg)) 'VRROptimizeEnable'
    if ($null -eq $v) { return $null }
    [string]$v -eq '1'
}

# Whether Game Bar records in the background, by the values the juegos.grabacion tweak writes:
# true only when background capture is switched on and nothing switches the capture off; false
# when one of the three says off; null when none can be read (an absent value is Windows's own
# default, which this cannot see).
function Get-JuicerGameDvrState {
    $vals = @{}
    foreach ($spec in @(
            @('HKCU\System\GameConfigStore', 'GameDVR_Enabled'),
            @('HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'AppCaptureEnabled'),
            @('HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR', 'HistoricalCaptureEnabled'))) {
        $v = Read-JuicerReg $spec[0] $spec[1]
        if ($v -and $null -ne $v.Value) { $vals[$spec[1]] = [int]$v.Value }
    }
    if ($vals.Count -eq 0) { return $null }
    foreach ($k in $vals.Keys) { if ($vals[$k] -eq 0) { return $false } }
    # Everything readable says on, but background recording itself must be said: otherwise unknown.
    if ($vals.ContainsKey('HistoricalCaptureEnabled')) { return $true }
    $null
}

# Battery saver, read only: whether it is on now (GetSystemPowerStatus) and the charge at which
# the active power plan turns it on by itself (ESBATTTHRESHOLD, battery side; 0 = never). Each
# is null when it cannot be read.
function Get-JuicerBatterySaverState {
    $o = @{ On = $null; At = $null }
    try {
        $ps = Get-JuicerPowerStatus
        if ($ps) { $o.On = [bool]$ps.BatterySaver }
    } catch { Write-Verbose "Sin estado del ahorro de batería: $_" }
    try {
        $esb = ConvertFrom-JuicerPowerSetting (Invoke-JuicerNative 'powercfg.exe' @('/qh', 'SCHEME_CURRENT', 'SUB_ENERGYSAVER', 'ESBATTTHRESHOLD')).Output
        if ($esb) { $o.At = [int]$esb.DC }
    } catch { Write-Verbose "Sin umbral del ahorro de batería: $_" }
    $o
}

# Hardware scheduling as it is asked for in Windows (HwSchMode), or null: unset, the driver decides, which
# this cannot see; and on a card that is not known to do it (Get-JuicerGpuTraits), Windows may be
# ignoring the value, so neither «activa» nor «desactivada» would be true.
function Get-JuicerHagsConfigured {
    param($Gpu)
    if (-not $Gpu -or $Gpu.Hags -ne $true) { return $null }
    $h = Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode'
    if (-not $h -or $null -eq $h.Value) { return $null }
    [int]$h.Value -eq 2
}

# Reads this PC for Get-JuicerReadyStatus. Each part on its own: one that fails is unknown.
function Get-JuicerReadyInputs {
    $in = @{ GameMode = $null; HagsConfigured = $null; HagsRestart = $false; Windowed = $null; VrrOptimize = $null; MonitorUse = ''; GameDvr = $null; Rebar = $null; RebarGuess = $false; PlanKind = $null; CpuMax = $null; OwnPlan = $true; OnBattery = $null; BatterySaver = $null; BatterySaverAt = $null; Build = 0; MonitorHz = 0; MonitorMaxHz = 0; Vbs = $null; Hvci = $null; Audio = $null }
    if (-not (Test-JuicerWindows)) { return $in }
    try {
        # Windows 11 has it on until someone turns it off: a missing value is «on».
        $gm = Read-JuicerReg 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled'
        $in.GameMode = -not ($gm -and $null -ne $gm.Value -and [int]$gm.Value -eq 0)
    } catch { Write-Verbose "Sin modo juego: $_" }

    $hw = $null
    try { $hw = Get-JuicerHardwareProfile } catch { Write-Verbose "Sin hardware: $_" }
    $main = $null
    if ($hw) { $main = @(@($hw.Gpus | Where-Object { $_.Discrete }) + @($hw.Gpus)) | Where-Object { $_ } | Select-Object -First 1 }
    try {
        $in.HagsConfigured = Get-JuicerHagsConfigured $main
        if ($in.HagsConfigured) {
            # What takes effect at the next boot is only «active» once there has been one: if Win Juicer
            # set it after the last boot, it still waits.
            $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.hags'
            $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime
            $in.HagsRestart = Test-JuicerAppliedAfterBoot $e $boot
        }
    } catch { Write-Verbose "Sin HAGS: $_" }
    try { $in.Windowed = Get-JuicerWindowedState } catch { Write-Verbose "Sin optimizaciones de ventana: $_" }
    try { $in.VrrOptimize = Get-JuicerVrrOptimizeState } catch { Write-Verbose "Sin VRR en juegos: $_" }
    try { $in.GameDvr = Get-JuicerGameDvrState } catch { Write-Verbose "Sin grabación de Game Bar: $_" }
    try {
        # The same class the security audit reads: 2 is «running».
        $dg = Get-JuicerDeviceGuard
        $in.Vbs = ([int]$dg.VirtualizationBasedSecurityStatus -eq 2)
        $in.Hvci = $in.Vbs -and (@($dg.SecurityServicesRunning) -contains 2)
    } catch { Write-Verbose "Sin estado de VBS: $_" }
    try {
        # Only cards that support Resizable BAR are judged; on the rest it stays unknown.
        if ($main -and $main.Discrete -and (Test-JuicerRebarCapable $main)) {
            if ($main.Vendor -eq 'NVIDIA') {
                $bar = Get-JuicerNvidiaBar
                if ($bar) { $in.Rebar = [bool]$bar.Rebar }
            } else {
                # As in Get-JuicerGpuTuningFindings: «no big window seen» is a hint, not proof.
                $in.Rebar = Test-JuicerRebarRanges (Get-JuicerGpuMemoryRanges $main.PnpId)
                $in.RebarGuess = $true
            }
        }
    } catch { Write-Verbose "Sin Resizable BAR: $_" }
    try {
        $plan = Get-JuicerActivePlan
        $in.PlanKind = Get-JuicerPlanKind $plan
        $max = ConvertFrom-JuicerPowerSetting (Invoke-JuicerNative 'powercfg.exe' @('/qh', 'SCHEME_CURRENT', 'SUB_PROCESSOR', 'PROCTHROTTLEMAX')).Output
        if ($max) { $in.CpuMax = [int]$max.AC }
        if ($in.PlanKind -eq 'Economizador') { $in.OwnPlan = Test-JuicerOwnPlanSuits }
    } catch { Write-Verbose "Sin plan de energía: $_" }
    if ($hw -and $hw.Laptop) {
        # Read again: the profile is from when Win Juicer opened, and the charger may have moved since.
        $in.OnBattery = [bool](Test-JuicerOnBattery)
        $in.Build = [int]$hw.Build
        $saver = Get-JuicerBatterySaverState
        $in.BatterySaver = $saver.On
        $in.BatterySaverAt = $saver.At
    }
    $in.Audio = Get-JuicerAudioInfo
    try {
        $m = Get-JuicerPrimaryMonitor
        if ($m) { $in.MonitorHz = [int]$m.Display.Hz; $in.MonitorMaxHz = [int]$m.Display.MaxHz; $in.MonitorUse = [string]$m.Use }
    } catch { Write-Verbose "Sin monitor: $_" }
    $in
}

function Get-JuicerReady { Get-JuicerReadyStatus (Get-JuicerReadyInputs) }

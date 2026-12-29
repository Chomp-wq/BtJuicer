# The frame pacer: a frame-time target per game, set where it costs nothing
# and needs no injection. With an NVIDIA card, the driver's own limiter in
# that game's profile; otherwise, or if its owner prefers it, RivaTuner
# Statistics Server's profile for it. Either way it applies every time the
# game starts, with Win Juicer closed, and goes through the journal like any
# other change.
#
# Latency first. A cap the game can hold keeps the GPU below 100 %, so no
# frames queue up in front of it: that queue, not the cap, is where latency
# comes from. On NVIDIA the game's profile gets the low-latency recipe with
# it: pre-rendered frames at 1 (the Control Panel's «Low Latency Mode: On»,
# which Reflex overrides in games that have it, and those games pace the cap
# through Reflex itself) and, with variable refresh, VSync forced on, which
# under a cap below the refresh never engages except to hide a tear on a
# spike. «Ultra» has no public setting id, so it is left to the user. The
# driver's «prefer maximum performance» is not part of it any more: it held
# the card at its top clocks through menus and loading screens, which is
# where a borderline overclock or undervolt, or a laptop's cooling, gives
# way, and the cap already keeps frame times even. Whatever NVIDIA set in a
# game's own profile stays as it is: it is there because that game needs it.
#
# Never under a running game: the driver hands an open game the new values
# at once, and switching its sync or its frame queue under it can freeze it.
# A change for a game that is open waits for it to close
# (Add-JuicerPacerPending).
#
# What Win Juicer adds is the number, from how the monitor is used (see
# Resolve-JuicerMonitorUse):
#   VRR, EstroboSync  Hz − Hz²/3600, the cap NVIDIA Reflex uses: just under
#                     the refresh, so frame-time jitter never pushes it out of
#                     the VRR range (138 at 144 Hz, 157 at 165, 171 at 180).
#   Estrobo           exactly the refresh, with VSync: a strobed backlight
#                     flashes at a fixed rate and every flash needs a new
#                     frame. Never lower: a cap under the refresh repeats
#                     frames, which strobing shows as judder. If the game
#                     cannot hold it, the advice is a lower refresh instead.
#   Fijo              the refresh rate.
# And outside Estrobo, when a measurement of that game showed it cannot hold
# that, the rate it holds 90 % of the time: an even cap below what the game
# can do is what flattens the frame times. Calibrating a game measures it
# under its cap and moves the cap to what it really holds, down or back up
# (see Get-JuicerPacerCalibration), and that wins until the monitor changes.
#
# Under strobing, VSync waits for the display, whose real rate is a fraction
# (179.96 Hz): a cap of 180 is a hair faster, the VSync queue fills, and a
# frame of latency comes back. RivaTuner takes fractions, so there the cap
# goes 0.01 under the exact rate («low-lag VSync»); the driver only takes
# whole numbers, which the conflict check points out.

function Get-JuicerFpsBackend { [string](& (Get-JuicerBackend).FpsBackend) }

# The cap NVIDIA Reflex, and the low latency mode «Ultra», put on a game under
# G-SYNC with VSync: Hz - Hz^2/3600, rounded down (171 at 180 Hz). One place
# for the formula the frame pacer, the notes and the measurement all share.
function Get-JuicerVrrCap {
    param([int]$Hz)
    if ($Hz -le 0) { return 0 }
    [int][Math]::Floor($Hz - $Hz * $Hz / 3600)
}

# The cap the frame pacer sets under variable refresh: the Reflex rate, or 3 under the
# refresh where that is lower (60 and 75 Hz), so that forced VSync never makes a frame wait
# (see Get-JuicerVsyncEdgeNote).
function Get-JuicerVrrPacerCap {
    param([int]$Hz)
    if ($Hz -le 3) { return 0 }
    [Math]::Min((Get-JuicerVrrCap $Hz), $Hz - 3)
}

# A saved date to sort by. Windows PowerShell 5.1 reads JSON dates back as text and
# PowerShell 7 as DateTime, whose text is month first («12/20/2025»): sorting either as
# text puts them out of order. MinValue for what is not a date.
function ConvertTo-JuicerSortDate {
    param($Value)
    if ($Value -is [datetime]) { return $Value }
    $d = [datetime]::MinValue
    if ([datetime]::TryParse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$d)) { return $d }
    [datetime]::MinValue
}

# --- What the frame pacer remembers ------------------------------------------
# Engine: Auto, nvidia or rtss. Calibrated: exe -> signature -> @{ Fps; Why;
# Signature; Date; Fingerprint }: one calibration per monitor setup (refresh
# rate, use and monitor, see Get-JuicerLimitSignature), so going back to the
# other screen finds its own again. Fingerprint is what the PC was running
# when it was made (graphics card, its driver, the game's build, Windows),
# to say when it is worth doing again. Until it is verified it also keeps where it came
# from (CalibrationPendingFields), and then Verified, the date. Files from before this kept one entry
# per exe, flat: Read-JuicerPacer turns it into a signature of its own.
# Games: exe -> @{ Priority = Fluidez | Latencia; Fps = a rate chosen by hand;
# Minimal = prudent mode, the cap alone; Safe = why Win Juicer took its
# changes away (see Update-JuicerGameSafety) }.
# Pending: exe -> what waits for that game to close (Add-JuicerPacerPending).
# Recipe: the version of the game recipe already brought up to date
# (Repair-JuicerGameSetups).
# NvBackup: @{ Date; Path; Files } once NVIDIA's profile store was copied
# before Win Juicer's first write to it (Backup-JuicerNvProfilesOnce).

function Get-JuicerPacerPath { Join-Path (Get-JuicerHome) 'frame-pacer.json' }

# Calibrated as the file has it, in the current shape (exe -> signature -> entry). An old flat entry
# (Fps at the top) goes under the signature it carries; '?' when it carries none. Whatever is not an
# entry is dropped.
function ConvertTo-JuicerCalibrationMap {
    param($Value)
    $map = @{}
    if ($Value -isnot [hashtable]) { return $map }
    foreach ($exe in @($Value.Keys)) {
        $v = $Value[$exe]
        if ($v -isnot [hashtable]) { continue }
        $per = @{}
        if ($v.ContainsKey('Fps')) {
            $sig = if ($v.Signature) { [string]$v.Signature } else { '?' }
            if ([int]$v.Fps -gt 0) { $per[$sig] = $v }
        } else {
            foreach ($sig in @($v.Keys)) {
                $e = $v[$sig]
                if ($e -is [hashtable] -and [int]$e.Fps -gt 0) { if (-not $e.Signature -and $sig -ne '?') { $e.Signature = [string]$sig }; $per[[string]$sig] = $e }
            }
        }
        if ($per.Count -gt 0) { $map[[string]$exe] = $per }
    }
    $map
}

# The calibration of a game for this signature (null if there is none).
function Get-JuicerCalibrationEntry {
    param([hashtable]$Pacer, [string]$Exe, [string]$Signature)
    $per = $Pacer.Calibrated[(ConvertTo-JuicerExeName $Exe)]
    if ($per -is [hashtable] -and $Signature -and $per[$Signature] -is [hashtable]) { return $per[$Signature] }
    $null
}

# Saves one (or, with a null Entry, removes it) in a pacer state, keeping the four most recent per game.
function Set-JuicerCalibrationEntry {
    param([hashtable]$Pacer, [string]$Exe, [string]$Signature, $Entry)
    $key = ConvertTo-JuicerExeName $Exe
    $per = if ($Pacer.Calibrated[$key] -is [hashtable]) { $Pacer.Calibrated[$key] } else { @{} }
    if ($Entry -is [hashtable]) { $per[$Signature] = $Entry } else { $per.Remove($Signature) }
    if ($per.Count -gt 4) {
        foreach ($k in @($per.Keys | Sort-Object { ConvertTo-JuicerSortDate $per[$_].Date } | Select-Object -First ($per.Count - 4))) { $per.Remove($k) }
    }
    if ($per.Count -gt 0) { $Pacer.Calibrated[$key] = $per } else { $Pacer.Calibrated.Remove($key) }
}

# Which of a game's calibrations to show for this monitor: the one in force, else the latest of another
# setup (Get-JuicerCalibrationState then says it is not used). Null if there is none.
function Select-JuicerCalibration {
    param($PerSignature, [hashtable]$Monitor)
    if ($PerSignature -isnot [hashtable] -or $PerSignature.Count -eq 0) { return $null }
    if ($Monitor) { $e = $PerSignature[(Get-JuicerLimitSignature $Monitor)]; if ($e -is [hashtable]) { return $e } }
    @($PerSignature.Values | Where-Object { $_ -is [hashtable] } | Sort-Object { ConvertTo-JuicerSortDate $_.Date } -Descending)[0]
}

# Throws when the file is there and cannot be read now: taking it for an empty one would save the
# defaults over the games, the calibrations and what waits for a game to close.
# Whoever changes it reads, changes and saves with the lock (Enter-JuicerLock 'frame-pacer').
function Read-JuicerPacer {
    $p = Get-JuicerPacerPath
    $s = @{ Engine = 'Auto'; Calibrated = @{}; Games = @{}; Pending = @{}; Recipe = 0; NvBackup = @{} }
    if (Test-Path -LiteralPath $p) {
        try { $text = Read-JuicerText $p } catch { throw "No se pudo leer frame-pacer.json: puede que lo esté usando otro programa. Espera un momento y vuelve a intentarlo. Error: $_" }
        try {
            $d = ConvertTo-JuicerHashtable ($text | ConvertFrom-Json)
            if ($d.Engine -in 'Auto', 'nvidia', 'rtss') { $s.Engine = [string]$d.Engine }
            if ($d.Calibrated -is [hashtable]) { $s.Calibrated = ConvertTo-JuicerCalibrationMap $d.Calibrated }
            if ($d.Games -is [hashtable]) { $s.Games = $d.Games }
            if ($d.Pending -is [hashtable]) { $s.Pending = $d.Pending }
            if ($d.Recipe) { $s.Recipe = [int]$d.Recipe }
            if ($d.NvBackup -is [hashtable]) { $s.NvBackup = $d.NvBackup }
        } catch {
            Write-JuicerLog "frame-pacer.json dañado, se aparta como .dañado y se empieza de cero: $_"
            Move-JuicerDamagedFile $p $text
        }
    }
    $s
}

function Save-JuicerPacer {
    param([hashtable]$State)
    Write-JuicerTextAtomic (Get-JuicerPacerPath) (ConvertTo-JuicerJson $State)
}

# --- NVIDIA's profile store, backed up before the first write -------------------
# Win Juicer writes game profiles through the driver (NVAPI). A driver bug or an
# interrupted write can leave that store in a state the NVIDIA Control Panel
# cannot read, and the panel's own «restore defaults» only goes back to NVIDIA's
# defaults. So, before the very first write ever (and only then), the two files
# the driver keeps it in are copied into Win Juicer's folder, one dated folder
# per copy, never overwritten.

function Get-JuicerNvBackupRoot { Join-Path (Get-JuicerHome) 'respaldo-nvidia' }

# Copies the store once. Never throws: a backup that cannot be made is logged and
# tried again at the next write, and it never stops the change.
function Backup-JuicerNvProfilesOnce {
    $b = Get-JuicerBackend
    if (-not $b.NvBackup) { return }
    $lock = $null
    try {
        $state = Read-JuicerPacer
        if ($state.NvBackup -is [hashtable] -and $state.NvBackup.Date) { return }
        $dest = Join-Path (Get-JuicerNvBackupRoot) (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss')
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        $files = @(& $b.NvBackup $dest)
        if ($files.Count -eq 0) {
            # Nothing there yet (the driver has not saved any profile): nothing to protect, and no marker.
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
            return
        }
        # Read again: the copy takes a moment.
        $lock = Enter-JuicerLock 'frame-pacer'
        $state = Read-JuicerPacer
        $state.NvBackup = @{ Date = (Get-Date).ToString('s'); Path = $dest; Files = $files }
        Save-JuicerPacer $state
        Write-JuicerLog "Perfiles de NVIDIA copiados antes del primer cambio: $dest ($($files -join ', '))."
    } catch {
        Write-JuicerLog "No se pudo copiar los perfiles de NVIDIA antes del primer cambio: $_"
    } finally {
        Exit-JuicerLock $lock
    }
}

# The copies there are, newest first: @{ Path; Date; Files }.
function Get-JuicerNvBackups {
    $root = Get-JuicerNvBackupRoot
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
    @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | ForEach-Object {
            $f = @(Get-ChildItem -LiteralPath $_.FullName -Filter 'nvdrsdb*.bin' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
            if ($f.Count -gt 0) { @{ Path = $_.FullName; Date = $_.Name; Files = $f } }
        })
}

# What the person must be told before it is done: it is everything, not only what Win Juicer set.
function Get-JuicerNvRestoreWarning {
    'Restaurar los perfiles de NVIDIA sustituye TODOS los ajustes de perfiles del driver (los de cada juego y los globales, también los que hayas puesto tú en el Panel de control de NVIDIA) por los de la copia que Win Juicer hizo antes de su primer cambio. Después hay que reiniciar el servicio del driver de NVIDIA, y lo más seguro es reiniciar el equipo; hasta entonces el driver puede seguir con lo de antes o volver a escribir encima. Los límites de FPS que ya no estén los repone el mantenimiento al iniciar sesión, si lo tienes activado; si no, te lo dirá «Qué ha cambiado».'
}

# Puts the newest copy (or the one at Path) back. Returns @{ Ok; Message; Files }.
function Restore-JuicerNvProfiles {
    param([string]$Path)
    $b = Get-JuicerBackend
    if (-not $b.NvRestore) { return @{ Ok = $false; Message = 'Este equipo no permite restaurar los perfiles de NVIDIA.'; Files = @() } }
    if (-not $Path) {
        $all = @(Get-JuicerNvBackups)
        if ($all.Count -eq 0) { return @{ Ok = $false; Message = 'No hay ninguna copia de los perfiles de NVIDIA: se hace sola antes del primer cambio de Win Juicer en ellos, y todavía no ha habido ninguno.'; Files = @() } }
        $Path = $all[0].Path
    }
    try {
        $files = @(& $b.NvRestore $Path)
    } catch {
        Write-JuicerLog "No se pudieron restaurar los perfiles de NVIDIA desde ${Path}: $_"
        return @{ Ok = $false; Message = "No se pudieron restaurar los perfiles de NVIDIA: $_"; Files = @() }
    }
    if ($files.Count -eq 0) { return @{ Ok = $false; Message = "La copia $Path no tiene archivos de perfiles de NVIDIA."; Files = @() } }
    Write-JuicerLog "Perfiles de NVIDIA restaurados desde ${Path}: $($files -join ', ')."
    @{ Ok = $true; Message = 'Perfiles de NVIDIA restaurados. Reinicia el servicio del driver de NVIDIA o, mejor, el equipo, para que los use.'; Files = $files }
}

function Get-JuicerPacerEngine { [string](Read-JuicerPacer).Engine }

# What a game's frame pacer puts first. Fluidez: the steadiest pace that
# stays inside what the monitor shows whole (under the refresh with VRR,
# exactly the refresh with strobing). Latencia: the same until it is
# calibrated; then, if the game has room, a multiple of the refresh (two
# times or more, up to 1000 FPS) with VSync forced off: every frame more
# reaches the screen sooner, at the price of tearing. For competitive games.
function Get-JuicerPacerPriority {
    param([string]$Exe)
    $g = (Read-JuicerPacer).Games[(ConvertTo-JuicerExeName $Exe)]
    if ($g -and [string]$g.Priority -eq 'Latencia') { 'Latencia' } else { 'Fluidez' }
}

# Saves it and, if the game already has the frame pacer, sets it again. A calibration made for the
# other priority does not hold for this one: it goes (asking for the one it already had keeps it), and is said.
function Set-JuicerPacerPriority {
    param([Parameter(Mandatory)][string]$Exe, [ValidateSet('Fluidez', 'Latencia')][string]$Priority, [hashtable]$Monitor)
    $exe = ConvertTo-JuicerExeName $Exe
    $forgot = $false
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        $was = if ($state.Games[$exe] -is [hashtable] -and [string]$state.Games[$exe].Priority -eq 'Latencia') { 'Latencia' } else { 'Fluidez' }
        Set-JuicerPacerGameField $state $exe 'Priority' $(if ($Priority -eq 'Latencia') { 'Latencia' } else { $null })
        if ($was -ne $Priority -and $state.Calibrated.ContainsKey($exe)) {
            $state.Calibrated.Remove($exe)
            $forgot = $true
        }
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    if (@(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe }).Count -gt 0) {
        # Without a screen to read, it is saved and applies at the next recalculation.
        try {
            $r = Add-JuicerFpsLimit $exe 0 $Monitor
            if ($forgot) { $r.Message = ("$($r.Message) Se ha borrado su calibración, que era para la otra prioridad: vuelve a calibrar.").Trim() }
            $r
        } catch {
            Write-JuicerLog "Prioridad de $exe guardada; el ritmo se recalculará cuando se pueda leer la pantalla: $_"
        }
    }
}

# One field of a game's entry; null removes it, and an empty entry goes.
function Set-JuicerPacerGameField {
    param([hashtable]$State, [string]$Exe, [string]$Name, $Value)
    $g = $State.Games[$Exe]
    if ($g -isnot [hashtable]) { $g = @{} }
    if ($null -eq $Value) { $g.Remove($Name) } else { $g[$Name] = $Value }
    if ($g.Count -gt 0) { $State.Games[$Exe] = $g } else { $State.Games.Remove($Exe) }
}

# A rate chosen by hand for a game, kept when the rates are recalculated
# (a new monitor mode, the sign-in upkeep). 0 goes back to the automatic one.
# AllowAntiCheat: see Get-JuicerPacerRefusal.
function Set-JuicerPacerFps {
    param([Parameter(Mandatory)][string]$Exe, [int]$Fps, [hashtable]$Monitor, [string]$Use, [switch]$AllowAntiCheat)
    $exe = ConvertTo-JuicerExeName $Exe
    # A rate that is not going to be set is not kept either: this says why.
    $no = Get-JuicerPacerRefusal $exe -AllowAntiCheat:$AllowAntiCheat
    if ($no) { return $no }
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        Set-JuicerPacerGameField $state $exe 'Fps' $(if ($Fps -gt 0) { $Fps } else { $null })
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    Add-JuicerFpsLimit $exe $Fps $Monitor $Use -AllowAntiCheat:$AllowAntiCheat
}

function Get-JuicerPacerFps {
    param([string]$Exe)
    $g = (Read-JuicerPacer).Games[(ConvertTo-JuicerExeName $Exe)]
    if ($g -is [hashtable] -and [int]$g.Fps -gt 0) { [int]$g.Fps } else { 0 }
}

# What is saved for a game (its own rate, priority, prudent mode, the note of a protected one) under
# another .exe name; what the new name already has wins. The calibration stays behind: it was made on
# another program. Returns whether a cap was waiting for the old one to close. Keep: another game has the old name.
function Move-JuicerPacerGame {
    param([Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string]$To, [switch]$Keep)
    $old = ConvertTo-JuicerExeName $From
    $new = ConvertTo-JuicerExeName $To
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        $p = $state.Pending[$old]
        $waiting = $p -is [hashtable] -and $p.Op -eq 'Set'
        $g = $state.Games[$old]
        if ($g -is [hashtable] -and $g.Count -gt 0) {
            $fields = @{}
            foreach ($k in $g.Keys) { $fields[$k] = $g[$k] }
            if ($state.Games[$new] -is [hashtable]) { foreach ($k in $state.Games[$new].Keys) { $fields[$k] = $state.Games[$new][$k] } }
            $state.Games[$new] = $fields
            if (-not $Keep) { $state.Games.Remove($old) }
            Save-JuicerPacer $state
        }
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    [bool]$waiting
}

# Which engines this PC has: nvidia, rtss, both or none.
function Get-JuicerPacerEngines { @(& (Get-JuicerBackend).FpsEngines) }

# NVIDIA's «G-SYNC» setting of one game: VRR_APP_OVERRIDE_ID in NvApiDriverSettings.h, and the values of
# it that leave that game at a fixed refresh, VRR_APP_OVERRIDE_FORCE_OFF, _DISALLOW and _FIXED_REFRESH.
# (0 is _ALLOW, the driver's own; 3, _ULMB.) Only read: Win Juicer never writes it.
$script:NvGameVrrId = [uint32]0x10A879CF
$script:NvGameVrrOff = @(1, 2, 4)

# Whether G-SYNC is off for this game alone, and by whom: Usuario (the person's value), NVIDIA (the one
# NVIDIA gives that game) or '' (it is not, or it cannot be known).
function Get-JuicerGameVrrOff {
    param([Parameter(Mandatory)][string]$Exe)
    $v = $null
    try { $v = & (Get-JuicerBackend).NvRead (ConvertTo-JuicerExeName $Exe) $script:NvGameVrrId } catch { Write-JuicerLog "Sin saber si G-SYNC está apagado para ${Exe}: $_" }
    if (-not $v) { return '' }
    if ($null -ne $v.Value) { return $(if ($script:NvGameVrrOff -contains [long]$v.Value) { 'Usuario' } else { '' }) }
    if ($null -ne $v.Predefined -and $script:NvGameVrrOff -contains [long]$v.Predefined) { return 'NVIDIA' }
    ''
}

# Who turns vertical sync on in a game with the frame pacer: Driver (Win Juicer forces it in the
# game's NVIDIA profile, with either engine), Prudente (that game's prudent mode leaves it as it is),
# Juego (G-SYNC is off for that game alone, so it is left as the game has it; only told with Use, how
# the monitor is used) or Panel (no NVIDIA driver to force it in: the person, in their card's panel or in the game).
function Get-JuicerVsyncSource {
    param([string]$Exe = '', [string]$Use = '')
    $nvidia = $false
    try { $nvidia = (Get-JuicerPacerEngines) -contains 'nvidia' } catch { Write-JuicerLog "Sin saber qué motores hay: $_" }
    if (-not $nvidia) { return 'Panel' }
    if ($Exe -and (Test-JuicerPacerMinimal $Exe)) { return 'Prudente' }
    if ($Exe -and $Use -in 'VRR', 'EstroboSync' -and (Get-JuicerGameVrrOff $Exe)) { return 'Juego' }
    'Driver'
}

# Moving every limited game to the other engine: each one is undone (which
# puts back what the old engine had) and set again with the new one, so no
# game is left with two limiters. RivaTuner does not take the ones with an
# anti-cheat: they keep what they had, and the result says so.
function Set-JuicerPacerEngine {
    param([ValidateSet('Auto', 'nvidia', 'rtss')][string]$Engine, [hashtable]$Monitor)
    if ($Engine -ne 'Auto' -and (Get-JuicerPacerEngines) -notcontains $Engine) {
        throw $(if ($Engine -eq 'rtss') { 'RivaTuner Statistics Server no está instalado. Es gratis: Win Juicer lo instala (Instalar programas) o se descarga de guru3d.com.' } else { 'No hay una gráfica NVIDIA con su driver.' })
    }
    $before = Get-JuicerFpsBackend
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        $state.Engine = $Engine
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    & (Get-JuicerBackend).FpsReset
    if ((Get-JuicerFpsBackend) -eq $before) { return @() }
    $games = @(Get-JuicerFpsLimits)
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    foreach ($g in $games) {
        $no = Get-JuicerPacerRefusal $g.Exe
        if ($no) { $no; continue }
        # An open game moves when it closes.
        if (Test-JuicerGameRunning $g.Exe) { Add-JuicerPacerPending $g.Exe 'Set' -Reset; continue }
        [void](Undo-JuicerTweak $g.Id)
        Add-JuicerFpsLimit $g.Exe 0 $Monitor
    }
}

# --- RTSS profiles -------------------------------------------------------------
# [Framerate] Limit, over LimitDenominator when there is one (RTSS 6.5.1+):
# Limit=179950 with LimitDenominator=1000 is 179.95 FPS.

function Get-JuicerRtssLimit {
    param([string[]]$Lines)
    $v = ConvertTo-JuicerNumber (Get-JuicerIniValue $Lines 'Framerate' 'Limit')
    if (-not $v -or $v -le 0) { return 0.0 }
    $d = ConvertTo-JuicerNumber (Get-JuicerIniValue $Lines 'Framerate' 'LimitDenominator')
    if (-not $d -or $d -le 0) { $d = 1 }
    [Math]::Round($v / $d, 3)
}

function Set-JuicerRtssLimit {
    param([string[]]$Lines, [int]$Fps, [double]$Exact = 0)
    if ($Exact -gt 0) {
        $l = Set-JuicerIniValue $Lines 'Framerate' 'Limit' ([string][int64][Math]::Round($Exact * 1000))
        return (Set-JuicerIniValue $l 'Framerate' 'LimitDenominator' '1000')
    }
    $l = Set-JuicerIniValue $Lines 'Framerate' 'Limit' "$Fps"
    if ($null -ne (Get-JuicerIniValue $l 'Framerate' 'LimitDenominator')) { $l = Set-JuicerIniValue $l 'Framerate' 'LimitDenominator' '1' }
    $l
}

# Use is VRR, EstroboSync, Estrobo or Fijo; Rates, the refresh rates the
# monitor offers, to suggest one a game can hold under strobing. VrrMax is the
# top of the monitor's variable refresh range: some run a refresh rate
# the VRR does not reach (165 Hz with a 48-144 Hz range), and above that range
# VRR switches off, so the cap goes under the range's top, not under the Hz.
# VSyncBy words who puts vertical sync (from Get-JuicerVsyncSource; empty, it is asked here).
# Returns Fps, Why, VSync (whether to force it in the driver), Warn and Short: the why in one line,
# of what this function worked out and nothing else.
function Get-JuicerFpsCap {
    param([int]$Hz, [string]$Use = 'Fijo', [hashtable]$Measured, [int]$VrrMin = 0, [int[]]$Rates = @(), [double]$ExactHz = 0, [int]$VrrMax = 0, [string]$VSyncBy = '')
    if ($Hz -le 0) { return $null }
    if (-not $VSyncBy -and $Use -in 'VRR', 'Estrobo') { $VSyncBy = Get-JuicerVsyncSource }
    $warn = $null
    # The refresh rate the variable refresh reaches, and the note when it is less than the monitor's.
    $vrrTop = $Hz
    $vrrNote = ''
    if ($Use -in 'VRR', 'EstroboSync' -and $VrrMax -gt 0 -and $VrrMax -lt $Hz) {
        $vrrTop = $VrrMax
        $vrrNote = " Ojo: tu pantalla va a $Hz Hz pero su VRR llega a $VrrMax Hz: por encima de eso la frecuencia variable se apaga, así que el ritmo se calcula con $VrrMax Hz."
    }
    $exact = 0
    $lowered = $true
    # The same in one line, for where the whole explanation does not fit.
    $short = "A frecuencia fija, más FPS que los $Hz Hz de tu pantalla no se ven enteros."
    if ($Use -eq 'VRR') { $short = "Un poco por debajo de los $vrrTop Hz, tu pantalla sigue al juego sin cortes ni esperas." }
    if ($Use -eq 'EstroboSync') { $short = "Un poco por debajo de los $vrrTop Hz, el destello sigue a cada fotograma sin salirse del rango de tu pantalla." }
    if ($Use -eq 'Estrobo') { $short = "Con estroboscopio, un fotograma nuevo en cada destello: los mismos que los $Hz Hz de tu pantalla." }
    if ($vrrNote) { $short += " Aunque va a $Hz Hz, su VRR sólo llega a $VrrMax." }
    switch ($Use) {
        'VRR' {
            $fps = Get-JuicerVrrPacerCap $vrrTop
            $vsync = $true
            $same = if ($fps -eq (Get-JuicerVrrCap $vrrTop)) { 'la misma cifra que usa NVIDIA Reflex' } else { "3 por debajo de los Hz, algo menos de lo que pondría NVIDIA Reflex ($(Get-JuicerVrrCap $vrrTop)), para que la sincronización vertical no llegue a hacer esperar" }
            $sync = switch ($VSyncBy) {
                'Panel' { 'Activa la sincronización vertical en el panel de tu gráfica o en el juego (aquí Win Juicer no puede ponerla): con el límite por debajo de los Hz, sólo tapa un corte si un fotograma llega antes de tiempo.' }
                'Prudente' { 'En modo prudente, la sincronización vertical se queda como la tenga el juego: si ves cortes, actívala en sus opciones.' }
                'Juego' { 'Pero este juego tiene G-SYNC apagado en el panel de NVIDIA: en él la frecuencia variable no actúa, y la sincronización vertical se queda como la tenga el juego.' }
                default { 'Con la sincronización vertical forzada en el driver y el límite por debajo de los Hz, VSync no llega a esperar nunca: sólo tapa un corte si un fotograma llega antes de tiempo, sin sumar latencia.' }
            }
            $why = "Pantalla de $Hz Hz con frecuencia variable: $fps FPS ({0:N2} ms por fotograma) la mantiene siempre dentro del rango VRR, $same. $sync$vrrNote" -f (1000 / $fps)
        }
        'EstroboSync' {
            $fps = Get-JuicerVrrPacerCap $vrrTop
            $vsync = $true
            $why = "Pantalla de $Hz Hz con estroboscopio y frecuencia variable: el mismo objetivo que con VRR, $fps FPS ({0:N2} ms por fotograma), para no salir nunca del rango. El destello sigue a cada fotograma: cuanto más estable el frametime, más uniforme el parpadeo.$vrrNote" -f (1000 / $fps)
        }
        'Estrobo' {
            $fps = $Hz
            $vsync = $true
            $lowered = $false
            # With VSync, a hair under the real refresh: the queue never fills.
            if ($ExactHz -gt 0 -and [Math]::Abs($ExactHz - $Hz) -lt 1) { $exact = [Math]::Round($ExactHz - 0.01, 3) }
            $sync = switch ($VSyncBy) {
                'Panel' { 'y la sincronización vertical, que pones tú en el panel de tu gráfica o en el juego (aquí Win Juicer no puede)' }
                'Prudente' { 'y la sincronización vertical, que en modo prudente pones tú en el juego' }
                default { 'con la sincronización vertical forzada' }
            }
            $why = "Pantalla a $Hz Hz con estroboscopio, sin VRR: la retroiluminación destella $Hz veces por segundo y cada destello tiene que mostrar un fotograma nuevo. Límite exacto a $Hz FPS ({0:N2} ms por fotograma) ${sync}: un fotograma por destello y sin cortes, que con estrobo se ven el doble. Como el juego nunca produce más fotogramas de los que la pantalla enseña, no se forma cola. Por debajo de los Hz no: se repetirían fotogramas, y el estrobo lo convierte en saltos." -f (1000 / $fps)
            if ($Measured -and $Measured.Low1 -gt 0 -and $Measured.Low1 -lt $Hz - 0.5) {
                $held = [int][Math]::Floor($Measured.Low1)
                $better = @($Rates | Where-Object { $_ -le $held -and $_ -ge 60 } | Sort-Object -Descending)
                $warn = if ($better.Count -gt 0) {
                    "Este juego baja a {0:N0} FPS (1 % bajo) y con estrobo cada fotograma que falta es un salto. Baja el monitor a $($better[0]) Hz para este juego (Configuración > Pantalla > Pantalla avanzada), usa el estrobo ahí si el monitor lo permite a esa frecuencia, y el límite irá a $($better[0]). O, para este juego, VRR sin estrobo." -f $Measured.Low1
                } else {
                    "Este juego baja a {0:N0} FPS (1 % bajo): con estrobo cada fotograma que falta es un salto, y ninguna frecuencia de tu monitor queda por debajo. Para este juego, mejor VRR sin estrobo." -f $Measured.Low1
                }
            }
        }
        default {
            $fps = $Hz
            $vsync = $false
            $why = "Pantalla de $Hz Hz a frecuencia fija: más FPS que Hz no se ven enteros. Un objetivo de {0:N2} ms por fotograma evita la cola de VSync y los picos de carga." -f (1000 / $fps)
        }
    }
    if ($lowered -and $Measured -and $Measured.Fps90 -gt 0 -and $Measured.AvgFps -gt 0 -and $Measured.Low1 / $Measured.AvgFps -lt 0.7) {
        $held = [int][Math]::Floor($Measured.Fps90)
        $floor = [Math]::Max(30, $(if ($Use -in 'VRR', 'EstroboSync' -and $VrrMin -gt 0) { $VrrMin + 3 } else { 0 }))
        if ($held -lt $fps -and $held -ge $floor) {
            $fps = $held
            $short = "Este juego sostiene unos $held FPS casi todo el tiempo: constante se nota más fluido que una media más alta con tirones."
            $why = "Este juego sostiene unos $held FPS el 90 % del tiempo y sus frametimes oscilan: un objetivo de {0:N2} ms por fotograma deja un ritmo constante, que se nota más fluido que una media más alta con tirones, y con la gráfica por debajo del 100 % no se forma cola de fotogramas, así que la latencia baja en vez de subir." -f (1000 / $held)
        }
    }
    @{ Fps = $fps; Exact = $exact; Why = $why; Short = $short; VSync = $vsync; Warn = $warn; Use = $Use }
}

# --- INI files (RTSS profiles) ---------------------------------------------

function Get-JuicerIniValue {
    param([string[]]$Lines, [string]$Section, [string]$Key)
    $in = $false
    foreach ($l in $Lines) {
        $t = $l.Trim()
        if ($t -match '^\[(.+)\]$') { $in = $Matches[1] -eq $Section; continue }
        if ($in -and $t -match "^$([regex]::Escape($Key))\s*=(.*)$") { return $Matches[1].Trim() }
    }
    $null
}

# The lines with Key set in Section; the rest stays exactly as it was.
function Set-JuicerIniValue {
    param([string[]]$Lines, [string]$Section, [string]$Key, [string]$Value)
    $out = New-Object System.Collections.Generic.List[string]
    $in = $false; $done = $false; $seen = $false
    foreach ($l in @($Lines)) {
        $t = $l.Trim()
        if ($t -match '^\[(.+)\]$') {
            if ($in -and -not $done) { $out.Add("$Key=$Value"); $done = $true }
            $in = $Matches[1] -eq $Section
            if ($in) { $seen = $true }
            $out.Add($l); continue
        }
        if ($in -and -not $done -and $t -match "^$([regex]::Escape($Key))\s*=") { $out.Add("$Key=$Value"); $done = $true; continue }
        $out.Add($l)
    }
    if (-not $done) {
        if (-not $seen) { $out.Add("[$Section]") }
        $out.Add("$Key=$Value")
    }
    $out.ToArray()
}

# --- Per game ------------------------------------------------------------------

function ConvertTo-JuicerExeName {
    param([string]$Exe)
    $n = (Split-Path -Leaf $Exe.Trim().Trim('"')).ToLowerInvariant()
    if ($n -notlike '*.exe') { $n += '.exe' }
    $n
}

# VSync forces vertical sync in the game's NVIDIA profile; Use (from
# Resolve-JuicerMonitorUse) only words it.
function New-JuicerFpsLimitTweak {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][int]$Fps, [string]$Why = '', [switch]$VSync, [string]$Use = 'Fijo', [double]$Exact = 0, [switch]$NoVSync, [switch]$Minimal)
    $exe = ConvertTo-JuicerExeName $Exe
    # The NVIDIA parts do nothing (and count as done) without an NVIDIA driver.
    # Exact only reaches RivaTuner; the driver keeps Fps.
    $limit = @{ Type = 'FpsLimit'; Exe = $exe; Fps = $Fps }
    if ($Exact -gt 0) { $limit.Exact = $Exact }
    $actions = @($limit)
    # Prudent mode: the cap alone, with VSync and the frame queue as the game leaves them.
    if (-not $Minimal) {
        $actions += @{ Type = 'NvSetting'; Exe = $exe; Id = [uint32]0x007BA09E; Value = [uint32]1; Label = 'Fotogramas pre-renderizados: 1 (modo de baja latencia activado)' }
        # Always one of the three, so that changing the mode or the priority
        # never leaves behind the VSync of the previous one (VSYNCMODE_*).
        if ($NoVSync) {
            $actions += @{ Type = 'NvSetting'; Exe = $exe; Id = [uint32]0x00A879CF; Value = [uint32]0x08416747; Label = 'Sincronización vertical: desactivada (el ritmo pasa de los Hz: sin la espera ni la cola de VSync)' }
        } elseif ($VSync) {
            $label = if ($Use -eq 'Estrobo') { 'Sincronización vertical: forzada (un fotograma por destello del estroboscopio)' } else { 'Sincronización vertical: forzada (con G-SYNC y el límite por debajo de los Hz)' }
            $actions += @{ Type = 'NvSetting'; Exe = $exe; Id = [uint32]0x00A879CF; Value = [uint32]0x47814940; Label = $label }
        } else {
            $actions += @{ Type = 'NvSetting'; Exe = $exe; Id = [uint32]0x00A879CF; Value = [uint32]0x60925292; Label = 'Sincronización vertical: la que diga el juego' }
        }
    }
    $sync = if ($Minimal) { '. Modo prudente: sólo el límite; la sincronización vertical y la cola de fotogramas, como las deje el juego.' } elseif ($NoVSync) { ' y sin sincronización vertical, que con un ritmo por encima de los Hz sólo añadiría espera.' } elseif (-not $VSync) { '.' } elseif ($Use -eq 'Estrobo') { ' y con la sincronización vertical que el estroboscopio necesita.' } else { ' y con la sincronización vertical que G-SYNC necesita.' }
    @{
        Id = "fps:$exe"; Category = 'Juegos'; Level = 1; Impact = 'Medio'; Reboot = 'No'
        Title = 'Frame pacer a {0} FPS ({1:N2} ms): {2}' -f $Fps, (1000 / [Math]::Max(1, $Fps)), $exe
        What = "Marca a $exe un ritmo de $Fps FPS cada vez que se abra: con el driver de NVIDIA, sin inyectar nada en el juego; con RivaTuner, mientras esté abierto, a través de su enganche, el mismo de su contador de FPS. Nunca con el juego abierto$(if (-not $Minimal) { '. Con NVIDIA, además, con la cola de fotogramas más corta (en DirectX 9 y 11)' })$sync"
        Gain = $(if ($Why) { $Why } else { 'Frametimes constantes y menos latencia que dejar que la gráfica vaya al máximo.' })
        Cost = 'Si el juego podría ir más rápido, ese margen no se usa (se nota menos que los tirones que quita). Si el juego tiene NVIDIA Reflex, actívalo en sus opciones: el límite se aplica entonces a través de Reflex.'
        Skip = { if (-not (Get-JuicerFpsBackend)) { 'El frame pacer necesita una gráfica NVIDIA o RivaTuner Statistics Server, que es gratis y Win Juicer instala.' } }
        Actions = $actions
    }
}

# The cap Win Juicer would set for this game on this screen, used the way
# its owner uses it. A warning, if any, goes at the end of Why. A rate chosen
# by hand wins, unless Automatic asks for what Win Juicer would choose.
function Get-JuicerRecommendedFps {
    param([string]$Exe, [hashtable]$Monitor, [switch]$Automatic)
    if (-not $Monitor) { $Monitor = Get-JuicerPrimaryMonitor }
    if (-not $Monitor) { return $null }
    $hz = [int]$Monitor.Display.Hz
    $vrr = $Monitor.Vrr
    $exe = ConvertTo-JuicerExeName $Exe
    $use = Resolve-JuicerMonitorUse $Monitor
    $vrrMin = if ($vrr) { [int]$vrr.Min } else { 0 }
    $vrrMax = Get-JuicerVrrTop $Monitor
    $sig = Get-JuicerLimitSignature $Monitor
    $latency = (Get-JuicerPacerPriority $exe) -eq 'Latencia'
    $by = Get-JuicerVsyncSource $exe $use
    # A measurement from another screen or refresh rate, over 60 days old, on battery or with the
    # card throttled says nothing about this one.
    if ($use -eq 'Estrobo') {
        # Under strobing the rate is the refresh: the measurement only words the warning.
        $cap = Get-JuicerFpsCap $hz $use (Get-JuicerUsableFrameResult $exe $sig $hz) $vrrMin @($Monitor.Display.RefreshRates | Where-Object { $_ }) ([double]$Monitor.Display.ExactHz) $vrrMax -VSyncBy $by
    } else {
        $seen = Get-JuicerPaceEvidence $exe $sig $hz $(if ($latency) { 'Latencia' } else { 'Fluidez' })
        $cap = Get-JuicerFpsCap $hz $use $seen.Result $vrrMin @() 0 $vrrMax -VSyncBy $by
        $held = 0
        if ($cap -and $seen.Result) {
            # It has held more than that since then: what that measurement said no longer stands.
            if ($seen.Proven -gt $cap.Fps) { $held = $seen.Proven; $cap = Get-JuicerFpsCap $hz $use $null $vrrMin @() 0 $vrrMax -VSyncBy $by }
        } else {
            $held = $seen.Held
        }
        if ($cap -and $held -gt 0 -and $held -lt $cap.Fps) {
            # Neither up, which nobody has seen it reach, nor down.
            $cap.Fps = $held
            $cap.Why = 'Este juego aguanta {0} FPS con tu límite ({1:N2} ms por fotograma); para saber si da más, mídelo sin límite.' -f $held, (1000 / $held)
        }
    }
    # A calibration on this same screen, used the same way, knows better
    # than one measurement: it was taken under the cap.
    $cal = Get-JuicerCalibrationEntry (Read-JuicerPacer) $exe $sig
    if ($cap) { $cap.Priority = $(if ($latency) { 'Latencia' } else { 'Fluidez' }) }
    if ($cap -and $cal -and ($use -ne 'Estrobo' -or $latency) -and [int]$cal.Fps -gt 0) {
        # At a fixed refresh, calibrating may go up to four times the refresh;
        # putting latency first, up to the driver's 1000.
        $max = if ($latency) { 1000 } elseif ($use -eq 'Fijo') { 4 * $hz } else { (Get-JuicerFpsCap $hz $use $null $vrrMin @() 0 $vrrMax).Fps }
        $cap.Fps = [Math]::Min($max, [int]$cal.Fps)
        $cap.Why = [string]$cal.Why
        $cap.Calibrated = $true
        # The fraction under the refresh is only for a pace at the refresh.
        if ($cap.Fps -ne $hz) { $cap.Exact = 0 }
    }
    $manual = Get-JuicerPacerFps $exe
    if ($cap -and $manual -gt 0 -and -not $Automatic) {
        $cap.Fps = $manual
        $cap.Why = 'Ritmo elegido por ti: {0} FPS ({1:N2} ms por fotograma).' -f $manual, (1000 / $manual)
        $cap.Manual = $true
        $cap.Warn = $null
        if ($manual -ne $hz) { $cap.Exact = 0 }
    }
    if ($cap -and $cap.Warn) { $cap.Why = "$($cap.Why) $($cap.Warn)" }
    $cap
}

# Use overrides how the monitor is used, for when it cannot be read. A game
# that is open gets it when it closes: the result says so (Pendiente). The program
# every Java game runs with does not get one, nor does a game with an anti-cheat through RivaTuner
# (Get-JuicerPacerRefusal, and what AllowAntiCheat is for).
function Add-JuicerFpsLimit {
    param([Parameter(Mandatory)][string]$Exe, [int]$Fps, [hashtable]$Monitor, [string]$Use, [switch]$AllowAntiCheat)
    $exeName = ConvertTo-JuicerExeName $Exe
    $no = Get-JuicerPacerRefusal $Exe -AllowAntiCheat:$AllowAntiCheat
    if ($no) { return $no }
    if (Test-JuicerGameRunning $exeName) { return (Add-JuicerPacerPending $exeName 'Set' $Fps $Use -AllowAntiCheat:$AllowAntiCheat) }
    Clear-JuicerPacerPending $exeName
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    $use = if ($Use -and $Use -ne 'Automatico') { $Use } else { Resolve-JuicerMonitorUse $Monitor }
    $why = ''
    $exact = 0
    $asked = 0
    if ($Fps -le 0) {
        $cap = Get-JuicerRecommendedFps $Exe $Monitor
        if ($cap) {
            $Fps = $cap.Fps; $why = $cap.Why; $exact = [double]$cap.Exact
        } else {
            # A rate chosen by hand needs no screen to be read.
            $Fps = Get-JuicerPacerFps $exeName
            if ($Fps -le 0) { throw 'No se pudo leer la pantalla para calcular el ritmo: indícalo a mano.' }
            $why = 'Ritmo elegido por ti: {0} FPS ({1:N2} ms por fotograma).' -f $Fps, (1000 / $Fps)
        }
    }
    $asked = $Fps
    $b = Get-JuicerBackend
    # NVIDIA caps a few games in their own profile because they break above
    # it (physics, timers): the frame pacer never goes higher than that.
    $frl = & $b.NvRead $exeName ([uint32]0x10835002)
    if ($frl -and $null -ne $frl.Predefined -and [int]$frl.Predefined -gt 0 -and [int]$frl.Predefined -lt $Fps) {
        $Fps = [int]$frl.Predefined
        $exact = 0
        $why = ("NVIDIA limita este juego a $Fps FPS en su propio perfil porque por encima no funciona bien: el frame pacer no pasa de ahí. " + $why).Trim()
    }
    # Above the refresh, forcing VSync would hold every frame for the next
    # refresh: what the pace saved, the wait gives back, with a queue.
    $hz = if ($Monitor -and $Monitor.Display) { [int]$Monitor.Display.Hz } else { 0 }
    $over = $hz -gt 0 -and $Fps -gt $hz
    # With G-SYNC off for this game alone, the screen stays at its fixed refresh in it, and forcing VSync
    # with a pace under it would show frames twice. The rate stays: it goes by the monitor.
    $by = Get-JuicerVsyncSource $exeName $use
    $t = New-JuicerFpsLimitTweak $Exe $Fps $why -VSync:(-not $over -and $by -ne 'Juego' -and $use -in 'VRR', 'EstroboSync', 'Estrobo') -NoVSync:$over -Use $use -Exact $(if ($over) { 0 } else { $exact }) -Minimal:(Test-JuicerPacerMinimal $exeName)
    # What NVIDIA set in this game's own profile stays: it is there so that
    # the game runs right, and overriding it is how a game breaks.
    $t.Actions = @($t.Actions | Where-Object {
            if ($_.Type -ne 'NvSetting') { return $true }
            $info = & $b.NvRead $_.Exe $_.Id
            -not ($info -and $null -ne $info.Predefined)
        })
    # What an earlier recipe set and this one no longer does goes back first.
    [void](Remove-JuicerStaleCaptures $t)
    $r = Invoke-JuicerTweak $t
    # What was asked is not what was set: say so instead of leaving it to the title.
    if ($Fps -lt $asked -and $r.Outcome -in 'Aplicado', 'YaEstaba') {
        $r.Message = "NVIDIA limita $exeName a $Fps FPS en su propio perfil (por encima no funciona bien): pediste $asked FPS y el frame pacer no pasa de $Fps."
    }
    # The rate is applied as asked, but Reflex in the game may cap it lower (only with G-SYNC): say so.
    if ($by -eq 'Juego' -and $r.Outcome -in 'Aplicado', 'YaEstaba') {
        if (-not $over) { $r.Message = ("$($r.Message) Este juego tiene G-SYNC apagado en el panel de NVIDIA: la sincronización vertical se queda como la tenga el juego.").Trim() }
    } elseif ($r.Outcome -in 'Aplicado', 'YaEstaba') {
        $reflex = Get-JuicerReflexCapNote $exeName $Fps $hz $use (Get-JuicerMainGpuVendor) (Get-JuicerGameTech $exeName) (-not (Test-JuicerPacerMinimal $exeName))
        if ($reflex) { $r.Message = ("$($r.Message) $reflex").Trim() }
        # Forced VSync a hair under the refresh can make frames wait.
        $edge = Get-JuicerVsyncEdgeNote $Fps $hz $use (-not $over -and $by -eq 'Driver')
        if ($edge) { $r.Message = ("$($r.Message) $edge").Trim() }
    }
    $r
}

# A cap less than 3 FPS under the refresh, with VSync forced by the driver
# under variable refresh: a frame that arrives a hair early waits for the
# next refresh, and the wait is latency. Only where VSync is forced (Forced);
# the safe side is the Reflex rate, or 3 under the refresh if that is lower.
# Null when it does not apply.
function Get-JuicerVsyncEdgeNote {
    param([int]$Fps, [int]$Hz, [string]$Use, [bool]$Forced = $true)
    if (-not $Forced -or $Hz -le 0 -or $Use -notin 'VRR', 'EstroboSync' -or $Fps -le $Hz - 3 -or $Fps -gt $Hz) { return $null }
    $safe = [Math]::Min((Get-JuicerVrrCap $Hz), $Hz - 3)
    "A menos de 3 FPS de tus $Hz Hz, la V-Sync forzada puede hacer esperar fotogramas: mejor ≤ $safe."
}

# Takes a game's frame pacer away; if the game is open, when it closes.
function Remove-JuicerFpsLimit {
    param([Parameter(Mandatory)][string]$Exe)
    $exe = ConvertTo-JuicerExeName $Exe
    $has = $null -ne (Get-JuicerJournalEntry (Read-JuicerJournal) "fps:$exe")
    if ($has -and (Test-JuicerGameRunning $exe)) { return (Add-JuicerPacerPending $exe 'Remove') }
    Clear-JuicerPacerPending $exe
    if ($has) { Undo-JuicerTweak "fps:$exe" }
}

# Undoes one entry of the journal, whatever it is: what «Deshacer» and «Deshacer todo» call. A game's
# frame pacer waits for the game to close, as when it is taken away from the game's page (Outcome
# 'Pendiente', and it stays in the journal until then); everything else goes back now.
function Undo-JuicerEntry {
    param([Parameter(Mandatory)][string]$Id)
    if ($Id -like 'fps:?*') {
        $exe = ConvertTo-JuicerExeName $Id.Substring(4)
        # Only an id that reads back the same: the limiter looks its entry up by that name.
        if ("fps:$exe" -eq $Id) {
            $r = Remove-JuicerFpsLimit $exe
            if ($r) { return $r }
        }
    }
    Undo-JuicerTweak $Id
}

# Prudent mode for one game: the cap alone, with VSync and the frame queue
# as the game leaves them. For a game that misbehaved with the whole recipe,
# and what a game gets after Win Juicer took its changes away.
function Test-JuicerPacerMinimal {
    param([string]$Exe)
    $g = (Read-JuicerPacer).Games[(ConvertTo-JuicerExeName $Exe)]
    [bool]($g -is [hashtable] -and $g.Minimal)
}

function Set-JuicerPacerMinimal {
    param([Parameter(Mandatory)][string]$Exe, [bool]$On, [hashtable]$Monitor)
    $exe = ConvertTo-JuicerExeName $Exe
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        Set-JuicerPacerGameField $state $exe 'Minimal' $(if ($On) { $true } else { $null })
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    if (@(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe }).Count -gt 0) { Add-JuicerFpsLimit $exe 0 $Monitor }
}

# --- While a game is open ------------------------------------------------------
# Its frame pacer waits for it to close. Pending, exe -> @{ Op = Set | Remove;
# Fps (0: the recommended one); Use; Reset (undo first: a change of engine);
# AllowAntiCheat (asked for with -LimitarFps); Since }. The window applies it as
# soon as the game closes; without it, the next time Win Juicer opens or the
# sign-in upkeep runs.

function Add-JuicerPacerPending {
    param([Parameter(Mandatory)][string]$Exe, [ValidateSet('Set', 'Remove')][string]$Op, [int]$Fps = 0, [string]$Use = '', [switch]$Reset, [switch]$AllowAntiCheat)
    $exe = ConvertTo-JuicerExeName $Exe
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        $old = $state.Pending[$exe]
        $state.Pending[$exe] = @{ Op = $Op; Fps = $Fps; Use = $Use; Reset = ([bool]$Reset -or ($old -is [hashtable] -and [bool]$old.Reset)); AllowAntiCheat = [bool]$AllowAntiCheat; Since = (Get-Date).ToString('s') }
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    Write-JuicerLog "Frame pacer de $exe en espera ($Op): el juego está abierto."
    $what = if ($Op -eq 'Remove') { 'se quitará' } else { 'se aplicará' }
    New-JuicerResult @{ Id = "fps:$exe"; Title = "Frame pacer: $exe"; Reboot = 'No' } 'Pendiente' "$exe está abierto: el cambio $what al cerrarlo, si la ventana de Win Juicer sigue abierta; si no, la próxima vez que la abras. Un juego en marcha no se toca, para que no se congele."
}

function Clear-JuicerPacerPending {
    param([string]$Exe)
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        if ($state.Pending.ContainsKey($Exe)) { $state.Pending.Remove($Exe); Save-JuicerPacer $state }
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

function Get-JuicerPacerPending { @((Read-JuicerPacer).Pending.Keys) }

# What waited for its game, for the games that are closed now. A change that
# fails (it throws, or its result says so: the engine does not answer just now)
# goes back on the list with one more attempt (it is the same change,
# and the game is still waiting for it): losing it silently would leave the
# game without the pacer the user asked for. After three attempts it is given
# up, said in the log and in a result the person sees.
$script:PacerPendingMaxAttempts = 3

function Invoke-JuicerPacerPending {
    param([hashtable]$Monitor)
    $out = @()
    foreach ($exe in @((Read-JuicerPacer).Pending.Keys)) {
        if (Test-JuicerGameRunning $exe) { continue }
        $lock = Enter-JuicerLock 'frame-pacer'
        try {
            $state = Read-JuicerPacer
            $p = $state.Pending[$exe]
            # Off the list first: if the game opens again meanwhile, it goes back on.
            if ($p) { $state.Pending.Remove($exe); Save-JuicerPacer $state }
        } catch {
            throw
        } finally {
            Exit-JuicerLock $lock
        }
        # Another copy of Win Juicer took it first.
        if (-not $p) { continue }
        $got = @()
        $why = ''
        $allow = [bool]$p.AllowAntiCheat
        try {
            # Before anything is taken away: a game that is not going to get it keeps what it has.
            $no = if ($p.Op -eq 'Set') { Get-JuicerPacerRefusal $exe -AllowAntiCheat:$allow } else { $null }
            if ($no) { $out += $no; continue }
            if ($p.Op -eq 'Remove' -or $p.Reset) {
                if (Get-JuicerJournalEntry (Read-JuicerJournal) "fps:$exe") { $got += Undo-JuicerTweak "fps:$exe" }
            }
            # What could not be taken away gets nothing on top: it would be left with two limiters.
            if ($p.Op -eq 'Set' -and @($got | Where-Object { $_.Outcome -eq 'Error' }).Count -eq 0) {
                $got += Add-JuicerFpsLimit $exe ([int]$p.Fps) $Monitor ([string]$p.Use) -AllowAntiCheat:$allow
            }
        } catch {
            $why = "$_"
        }
        foreach ($r in $got) {
            if ($r.Outcome -in 'Error', 'NoSeMantuvo', 'NoAplica') { $why = $(if ($r.Message) { [string]$r.Message } else { 'no se sabe por qué.' }) } else { $out += $r }
        }
        if ($why) {
            $n = ([int]$p.Attempts) + 1
            $info = @{ Id = "fps:$exe"; Title = "Frame pacer: $exe"; Reboot = 'No' }
            if ($n -ge $script:PacerPendingMaxAttempts) {
                Write-JuicerLog "Frame pacer de ${exe}: se deja de intentar tras $n intentos: $why"
                $out += New-JuicerResult $info 'Error' "No se pudo aplicar tras $n intentos y Win Juicer deja de intentarlo: $why Vuelve a pedirlo desde la página del juego."
            } else {
                # Back on the list unless a newer request for this game came in meanwhile (that one wins).
                $lock = Enter-JuicerLock 'frame-pacer'
                try {
                    $again = Read-JuicerPacer
                    if (-not $again.Pending.ContainsKey($exe)) {
                        $q = @{}
                        foreach ($k in $p.Keys) { $q[$k] = $p[$k] }
                        $q.Attempts = $n
                        $again.Pending[$exe] = $q
                        Save-JuicerPacer $again
                    }
                } catch {
                    throw
                } finally {
                    Exit-JuicerLock $lock
                }
                Write-JuicerLog "Frame pacer de ${exe}: intento $n de $script:PacerPendingMaxAttempts sin éxito, se reintentará: $why"
                $out += New-JuicerResult $info 'Pendiente' "No se pudo aplicar (intento $n de $script:PacerPendingMaxAttempts) y se reintentará: $why"
            }
        }
    }
    $out
}

# Every game already limited, again with today's recommended cap: after
# changing how the monitor is used, or its refresh rate.
function Update-JuicerFpsLimits {
    param([hashtable]$Monitor)
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    foreach ($g in @(Get-JuicerFpsLimits)) { Add-JuicerFpsLimit $g.Exe 0 $Monitor }
}

# Games limited by Win Juicer, with the cap in force now.
function Get-JuicerFpsLimits {
    param([System.Collections.IList]$Journal)
    $b = Get-JuicerBackend
    # Assigned first: Read-JuicerJournal hands the list over whole, and piping
    # the call itself would filter one object, the list.
    $journal = if ($null -ne $Journal) { $Journal } else { Read-JuicerJournal }
    foreach ($e in @($journal | Where-Object { ([string]$_.Id) -like 'fps:*' })) {
        $exe = ([string]$e.Id).Substring(4)
        $cur = $null
        $unreadable = $false
        # Read where it was set, even if the engine changed since.
        $by = @($e.Actions | Where-Object { $_.Type -eq 'FpsLimit' } | ForEach-Object { [string]$_.Backend }) | Select-Object -First 1
        try { $cur = & $b.FpsRead $exe $by } catch { $unreadable = $true; Write-JuicerLog "No se pudo leer el ritmo de ${exe}: $_" }
        # Nothing at all back means the engine it was set with cannot be asked now (NVAPI down
        # for a moment after a driver restart or a resume): not a wiped cap. Putting it back
        # through another engine would leave the game with two limiters, one undo never sees.
        if ($null -eq $cur -and $by) { $unreadable = $true }
        @{ Id = [string]$e.Id; Exe = $exe; Fps = $(if ($cur) { $cur.Fps } else { $null }); Exact = $(if ($cur) { [double]$cur.Exact } else { 0 }); Backend = $(if ($cur) { $cur.Backend } else { '' }); Unreadable = $unreadable }
    }
}

# Games Win Juicer limited whose cap is gone from the driver: a clean driver
# install, a profile reset, another tool. They are in the journal, but there is
# nothing live. A cap that could not be read does not count, and neither does
# any of it without an engine to set it again (the card was taken out).
function Get-JuicerWipedFpsLimits {
    param([System.Collections.IList]$Journal)
    if (-not (Get-JuicerFpsBackend)) { return }
    foreach ($l in @(Get-JuicerFpsLimits -Journal $Journal)) {
        if (-not $l.Fps -and -not $l.Unreadable) { $l }
    }
}

# Puts those caps back (all of them, or only the Exe given): the same way as
# any other cap, so a game that is open waits for it to close (Pendiente).
# Games already waiting for that are left to it. Returns the results.
function Restore-JuicerWipedFpsLimits {
    param([hashtable]$Monitor, [string[]]$Exe = @())
    $wiped = @(Get-JuicerWipedFpsLimits)
    if ($Exe.Count -gt 0) { $wiped = @($wiped | Where-Object { $Exe -contains $_.Exe }) }
    $waiting = @((Read-JuicerPacer).Pending.Keys)
    $wiped = @($wiped | Where-Object { $waiting -notcontains $_.Exe })
    if ($wiped.Count -eq 0) { return }
    Write-JuicerLog ('Frame pacer: el driver borró el límite de {0}: se vuelve a poner.' -f (($wiped | ForEach-Object { $_.Exe }) -join ', '))
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    foreach ($w in $wiped) {
        try {
            Add-JuicerFpsLimit $w.Exe 0 $Monitor
        } catch {
            New-JuicerResult @{ Id = $w.Id; Title = "Frame pacer: $($w.Exe)"; Reboot = 'No' } 'Error' "$_"
        }
    }
}

# Measured games not limited yet: the obvious ones to add.
function Get-JuicerUnlimitedGames {
    $limited = @(Get-JuicerFpsLimits | ForEach-Object { $_.Exe })
    @(Read-JuicerFrameHistory | ForEach-Object { ([string]$_.Application).ToLowerInvariant() } | Where-Object { $_ -and $limited -notcontains $_ } | Select-Object -Unique)
}

function Format-JuicerFpsBackend {
    param([string]$Backend)
    switch ($Backend) {
        'nvidia' { 'el limitador del driver de NVIDIA (el de «Velocidad máxima de fotogramas»), por juego' }
        'rtss' { 'RivaTuner Statistics Server (tiene que estar abierto; se queda en la bandeja). En su Setup, «Framerate limiter»: «Front edge sync» da la menor latencia y «Back edge sync» los frametimes más planos' }
        default { 'ninguno todavía: con NVIDIA lo hace el driver; con AMD o Intel hace falta RivaTuner Statistics Server, que es gratis' }
    }
}

# --- Requested and effective ------------------------------------------------------
# What Win Juicer asks for is not always what the game gets: NVIDIA's own
# profile for the game, another limiter, the game's own limit, or Reflex with
# G-SYNC can sit lower, and the lowest one wins. This puts together what the
# detectors that already exist can see, and says nothing about the rest:
# a detector that cannot read its source adds nothing (no guessing). Returns
# @{ Exe; Requested; Effective; By; Limiter } or $null with nothing asked.
# By is a list of @{ Source; Value; Text; Caps }: Caps is false for what only
# informs (the VRR range is the display's, not a cap on the game's rate).
# Limiter is the entry that holds the rate down, or $null when nothing does.
# Everything the detectors read can be handed in (tests, and callers that
# already have it); what is left out is read here.
function Get-JuicerEffectiveCap {
    param([Parameter(Mandatory)][string]$Exe, [int]$Requested = 0, [hashtable]$Monitor, [hashtable]$State, [string]$Backend, [hashtable]$Unreal, [hashtable]$Tech, [string]$GpuVendor)
    $exe = ConvertTo-JuicerExeName $Exe
    $b = Get-JuicerBackend
    if (-not $PSBoundParameters.ContainsKey('Monitor')) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    if (-not $PSBoundParameters.ContainsKey('State')) { try { $State = & $b.PacerState } catch { Write-JuicerLog "Sin el estado de otros limitadores: $_" } }
    if (-not $PSBoundParameters.ContainsKey('Backend')) { $Backend = Get-JuicerFpsBackend }
    if (-not $PSBoundParameters.ContainsKey('Unreal')) { try { $Unreal = Get-JuicerUnrealLimit $exe } catch { Write-JuicerLog "Sin ajustes del juego: $_" } }
    if (-not $PSBoundParameters.ContainsKey('Tech')) { $Tech = Get-JuicerGameTech $exe }
    if (-not $PSBoundParameters.ContainsKey('GpuVendor')) { $GpuVendor = Get-JuicerMainGpuVendor }
    if ($Requested -le 0) {
        $live = @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe }) | Select-Object -First 1
        if ($live -and $live.Fps) { $Requested = [int]$live.Fps }
    }
    if ($Requested -le 0) { $Requested = Get-JuicerPacerFps $exe }
    # Without a monitor there is no rate to work out (and asking for one would
    # go and read the real screen).
    if ($Requested -le 0 -and $Monitor) { try { $rec = Get-JuicerRecommendedFps $exe $Monitor; if ($rec) { $Requested = [int]$rec.Fps } } catch { Write-JuicerLog "Sin ritmo recomendado para ${exe}: $_" } }
    if ($Requested -le 0) { return $null }

    $hz = if ($Monitor -and $Monitor.Display) { [int]$Monitor.Display.Hz } else { 0 }
    $use = if ($Monitor) { Resolve-JuicerMonitorUse $Monitor } else { '' }
    $by = New-Object System.Collections.ArrayList
    $add = { param($Source, $Value, $Text, $Caps) [void]$by.Add(@{ Source = $Source; Value = [int][Math]::Round([double]$Value); Text = $Text; Caps = [bool]$Caps }) }
    & $add 'Win Juicer' $Requested 'el ritmo que pide Win Juicer' $true

    # NVIDIA's own profile for this game (Win Juicer never goes above it) and any
    # limit of the user's in that profile when the engine is not the driver.
    $frl = $null
    try { $frl = & $b.NvRead $exe ([uint32]0x10835002) } catch { Write-JuicerLog "Sin leer el límite de NVIDIA de ${exe}: $_" }
    if ($frl -and $null -ne $frl.Predefined -and [int]$frl.Predefined -gt 0) { & $add 'NVIDIA (perfil del juego)' $frl.Predefined 'NVIDIA limita este juego en su propio perfil porque por encima no funciona bien' $true }
    $ownDriver = [bool]($frl -and $null -ne $frl.Value -and [int]$frl.Value -gt 0)
    if ($Backend -ne 'nvidia' -and $ownDriver) { & $add 'NVIDIA (perfil del juego)' $frl.Value 'un límite en el perfil de NVIDIA de este juego' $true }
    if ($State) {
        # The panel's global limit is for games whose profile has none of its own.
        if ($Backend -ne 'nvidia' -and -not $ownDriver -and [int]$State.NvGlobal -gt 0) { & $add 'NVIDIA (global)' $State.NvGlobal 'el límite global del panel de NVIDIA' $true }
        # RivaTuner limits only while it is open.
        if ($State.RtssRunning) {
            $perGame = if ($State.RtssGames -is [hashtable]) { $State.RtssGames[$exe] } else { $null }
            if ($Backend -ne 'rtss' -and $perGame -gt 0) { & $add 'RivaTuner (perfil del juego)' $perGame 'un límite en el perfil de RivaTuner de este juego' $true }
            elseif ($Backend -ne 'rtss' -and $null -eq $perGame -and [double]$State.RtssGlobal -gt 0) { & $add 'RivaTuner (global)' $State.RtssGlobal 'el límite global de RivaTuner, si el juego no tiene perfil propio' $true }
        }
    }
    if ($Unreal -and [double]$Unreal.Limit -gt 0) { & $add 'El propio juego' $Unreal.Limit 'el límite de FPS de los ajustes del propio juego' $true }
    # Reflex caps with G-SYNC and V-Sync on: only where Win Juicer forces V-Sync (not in prudent mode), and
    # not in a game that has G-SYNC off for it alone.
    if (-not (Test-JuicerPacerMinimal $exe)) {
        $reflex = Get-JuicerReflexCapSource $exe $Requested $hz $use $GpuVendor $Tech
        if ($reflex -and -not (Get-JuicerGameVrrOff $exe)) { & $add 'Reflex con G-SYNC' $reflex.Cap 'NVIDIA Reflex pone ese tope con G-SYNC y V-Sync (Hz − Hz²/3600), si lo tienes activado en el juego' $true }
    }
    $top = Get-JuicerVrrTop $Monitor
    if ($use -in 'VRR', 'EstroboSync' -and $top -gt 0 -and $Requested -gt $top) { & $add 'Rango VRR de la pantalla' $top "por encima de $top Hz la frecuencia variable se apaga" $false }

    $capping = @($by | Where-Object { $_.Caps -and $_.Value -gt 0 })
    $effective = ($capping | ForEach-Object { $_.Value } | Measure-Object -Minimum).Minimum
    $limiter = $null
    if ($effective -lt $Requested) { $limiter = @($capping | Where-Object { $_.Value -eq $effective -and $_.Source -ne 'Win Juicer' }) | Select-Object -First 1 }
    @{ Exe = $exe; Requested = $Requested; Effective = [int]$effective; By = @($by); Limiter = $limiter }
}

# «Pides 178 · efectivo ~171 (limita: Reflex con G-SYNC)». Several holding it at
# the same value are all named.
function Format-JuicerEffectiveCap {
    param($Cap)
    if (-not $Cap) { return '' }
    $out = if ($Cap.Effective -lt $Cap.Requested) {
        $names = @($Cap.By | Where-Object { $_.Caps -and $_.Value -eq $Cap.Effective -and $_.Source -ne 'Win Juicer' } | ForEach-Object { $_.Source })
        'Pides {0} · efectivo ~{1} (limita: {2})' -f $Cap.Requested, $Cap.Effective, ($names -join ' y ')
    } else {
        'Pides {0} · efectivo {0}: nada que Win Juicer vea lo limita por debajo' -f $Cap.Requested
    }
    $info = @($Cap.By | Where-Object { -not $_.Caps } | ForEach-Object { $_.Text })
    if ($info.Count -gt 0) { $out += ' · ojo: ' + ($info -join '; ') }
    $out
}

# --- What was put in a game ---------------------------------------------------------
# The journal knows what Win Juicer changed for a game (fps:<exe>); this says it
# the way a person would, from what is set now, for the message after applying
# (the rate line is worded here; Format-JuicerAction words the same thing for
# the change lists, and carries no live value).

# Lines, one per thing. Reads the journal and the driver; Console words the way
# back for the console instead of the window.
function Get-JuicerPacerAppliedLines {
    param([Parameter(Mandatory)][string]$Exe, [switch]$Console)
    $exe = ConvertTo-JuicerExeName $Exe
    $b = Get-JuicerBackend
    $state = Read-JuicerPacer
    $entry = Get-JuicerJournalEntry (Read-JuicerJournal) "fps:$exe"
    $lines = @()
    $set = @()
    if ($entry) {
        foreach ($c in @($entry.Actions)) {
            if ($c.Type -eq 'FpsLimit') {
                $live = $null
                try { $live = & $b.FpsRead $exe ([string]$c.Backend) } catch { Write-JuicerLog "No se pudo leer el ritmo de ${exe}: $_" }
                if ($live -and $live.Fps) {
                    $by = if ($live.Backend -eq 'rtss') { 'con RivaTuner, a través de su enganche' } else { 'con el driver de NVIDIA, sin inyectar nada en el juego' }
                    $rate = if ($live.Backend -eq 'rtss' -and [double]$live.Exact -gt 0) { [double]$live.Exact } else { [double]$live.Fps }
                    $lines += ('Límite de {0:0.##} FPS ({1:N2} ms por fotograma) {2}.' -f $rate, (1000 / $rate), $by)
                }
            } elseif ($c.Type -eq 'NvSetting') {
                $id = [uint32]$c.SettingId
                $set += $id
                $live = $null
                try { $live = & $b.NvRead $exe $id } catch { Write-JuicerLog "No se pudo leer el ajuste de NVIDIA de ${exe}: $_" }
                if (-not $live -or $null -eq $live.Value) { continue }
                $lines += switch ($id) {
                    ([uint32]0x007BA09E) { if ([uint32]$live.Value -eq 1) { 'Fotogramas pre-renderizados: 1 (la cola más corta, en DirectX 9 y 11)' } else { "Fotogramas pre-renderizados: $($live.Value)" } }
                    ([uint32]0x00A879CF) {
                        switch ([uint32]$live.Value) {
                            ([uint32]0x47814940) { 'V-Sync forzada (con G-SYNC y el límite por debajo de los Hz sólo tapa un corte, sin añadir espera)' }
                            ([uint32]0x08416747) { 'V-Sync desactivada (el ritmo pasa de los Hz: sin su espera ni su cola, con cortes de imagen)' }
                            ([uint32]0x60925292) { 'V-Sync: la que diga el juego' }
                            default { "V-Sync: valor $($live.Value)" }
                        }
                    }
                    default { 'Ajuste de NVIDIA 0x{0:X8} = {1}' -f $id, $live.Value }
                }
            }
        }
    }
    if ($entry) {
        if (Test-JuicerPacerMinimal $exe) {
            $lines += 'Modo prudente: sólo el límite; la V-Sync y la cola de fotogramas se quedan como las deje el juego.'
        } else {
            # What the recipe leaves alone because NVIDIA fixes it for that game.
            foreach ($r in @(@{ Id = [uint32]0x007BA09E; Name = 'Fotogramas pre-renderizados' }, @{ Id = [uint32]0x00A879CF; Name = 'La V-Sync' })) {
                if ($set -contains $r.Id) { continue }
                $info = $null
                try { $info = & $b.NvRead $exe $r.Id } catch { Write-JuicerLog "No se pudo leer el ajuste de NVIDIA de ${exe}: $_" }
                if ($info -and $null -ne $info.Predefined) { $lines += "$($r.Name): no se toca, porque NVIDIA ya lo fija así para este juego." }
            }
        }
    }
    if ($state.Pending.ContainsKey($exe)) { $lines += "Hay un cambio en espera: se aplicará al cerrar $exe, si la ventana de Win Juicer sigue abierta, o la próxima vez que la abras." }
    if ($lines.Count -gt 0) {
        $lines += $(if ($Console) { 'Se deshace con «Q» (quitar el frame pacer) en este menú, o con «Deshacer» del menú principal.' } else { 'Se deshace con «Quitar lo de Win Juicer» (arriba) o desde la pestaña Deshacer.' })
    }
    $lines
}

# The lines as one text, with its heading; '' when there is nothing to say.
function Format-JuicerPacerApplied {
    param([Parameter(Mandatory)][string]$Exe, [switch]$Console)
    $lines = @(Get-JuicerPacerAppliedLines $Exe -Console:$Console)
    if ($lines.Count -eq 0) { return '' }
    "Qué se ha puesto en $(ConvertTo-JuicerExeName $Exe):`n" + (($lines | ForEach-Object { "· $_" }) -join "`n")
}

# --- How well it paces --------------------------------------------------------

# Whether frames waited in front of the graphics card: the render queue,
# which adds its length to every frame's latency. Measured directly when
# PresentMon has GPULatency; otherwise inferred from a GPU busy nearly all of
# every frame time (then there is always a frame waiting).
function Test-JuicerPacerQueue {
    param([hashtable]$Result, [double]$FrameMs)
    if ($null -ne $Result.QueueMs) { return ($Result.QueueMs -ge [Math]::Max(1.0, 0.25 * $FrameMs)) }
    ($null -ne $Result.GpuMs95 -and $Result.GpuMs95 -ge 0.95 * $FrameMs)
}

# Whether the PC had time to spare in a measurement: the busier of the
# processor and the graphics card, on 95 % of the frames, well under the frame
# time (the 15 % margin calibrating leaves), and no queue in front of the card.
# With generated frames those numbers are not the game's: no. Where the limiter waits at the start of the
# frame (LimiterWait), the processor's part includes that wait: only the card's can be looked at.
function Test-JuicerPacerHeadroom {
    param([hashtable]$Result, [double]$FrameMs)
    $busy = if ($Result.LimiterWait) { $Result.GpuMs95 } else { $Result.WorkMs95 }
    if ($FrameMs -le 0 -or $Result.Generated -ge 30 -or $null -eq $busy -or $busy -le 0) { return $false }
    if (Test-JuicerPacerQueue $Result $FrameMs) { return $false }
    $busy * 1.15 -lt $FrameMs
}

# A game asked for more than the Reflex cap (it is under it and up to the
# refresh) that sits on that cap, with even frames and a PC with room to spare:
# what holds it is Reflex or the low latency mode Ultra with G-SYNC, which put
# that very cap on it, not the PC. Returns the cap, or 0 when it does not apply.
# Only with NVIDIA (or a card not known): they are NVIDIA's.
function Test-JuicerReflexCapMatch {
    param([hashtable]$Result, [int]$Cap, [int]$Hz, [string]$Use, [string]$GpuVendor = '')
    if ($Hz -le 0 -or $Use -notin 'VRR', 'EstroboSync' -or $GpuVendor -notin '', 'NVIDIA') { return 0 }
    $refl = Get-JuicerVrrCap $Hz
    if ($Cap -le $refl -or $Cap -gt $Hz) { return 0 }
    # Already told by the way it waits (Get-JuicerLimiterWait): there the frames vary around the cap by
    # design and the processor's part includes the wait, so what follows would say no.
    if ([string]$Result.LimiterWait -eq 'Reflex' -and [Math]::Abs([double]$Result.LimiterFps - $refl) -lt 1) { return $refl }
    if ([Math]::Abs($Result.AvgFps - $refl) -gt 1.5) { return 0 }
    if ($Result.P95Ms -gt (1000 / $refl) * 1.03) { return 0 }
    if (-not (Test-JuicerPacerHeadroom $Result (1000 / [Math]::Max(1, $Result.AvgFps)))) { return 0 }
    $refl
}

# The limit a game has in its own settings, when that is what holds a run under its cap (and not the
# PC): that figure, or 0.
function Get-JuicerOwnLimitMatch {
    param([hashtable]$Result, [double]$Cap)
    if ([string]$Result.LimiterWait -eq 'Juego' -and [double]$Result.LimiterFps -gt 0 -and [double]$Result.LimiterFps -lt $Cap) { return [int][Math]::Round([double]$Result.LimiterFps) }
    0
}

# Even frames well under the cap and a PC with room to spare: neither the PC
# nor the pace is what holds the game; something else puts that ceiling.
function Test-JuicerExternalLimit {
    param([hashtable]$Result, [double]$Target)
    if ($Target -le 0 -or $Result.AvgFps -ge $Target * 0.97 -or $Result.Steady -lt 85) { return $false }
    if ($Result.P95Ms -gt (1000 / [Math]::Max(1, $Result.AvgFps)) * 1.1) { return $false }
    Test-JuicerPacerHeadroom $Result (1000 / [Math]::Max(1, $Result.AvgFps))
}

# A measurement of a game under its frame pacer, against its target. Cap is
# the FPS set; Exact, the fractional one RivaTuner uses, if any. Hz, Use and
# GpuVendor let it tell what is holding the game under its cap when it is
# not the PC (Reflex, Radeon Chill, the game's own limiter).
function Get-JuicerPacerFindings {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][int]$Cap, [double]$Exact = 0, [string]$Backend = '', [int]$Hz = 0, [string]$Use = '', [string]$GpuVendor = '')
    $area = "Frame pacer: $($Result.Application)"
    $target = if ($Exact -gt 0) { $Exact } else { $Cap }
    $ms = 1000 / $target
    if ($Result.AvgFps -gt $target * 1.04) {
        return (New-JuicerFinding $area 'Medio' ('No está actuando: {0:N0} FPS con un ritmo de {1} FPS' -f $Result.AvgFps, $target) 'El juego va por encima del objetivo. Con RivaTuner, tiene que estar abierto (en la bandeja); si el juego se lanza con otro .exe que el que tiene el ritmo, cámbialo en «Tus juegos» > «Cambiar .exe…». Si el juego tiene un limitador propio más alto, no importa: el más bajo manda.')
    }
    # Steady counts the frames near the median frame time, which is where they are, not the cap's.
    $mid = if ($Result.MedianMs -gt 0) { [double]$Result.MedianMs } else { $ms }
    $detail = '{0} % de los fotogramas a {1:N2} ms ±{2:N1}; de un fotograma al siguiente cambian {3:N2} ms de media.' -f $Result.Steady, $mid, [Math]::Max(0.3, 0.04 * $mid), $Result.JitterMs
    if ($null -ne $Result.AnimErrorMs) { $detail += ' Error de animación: {0:N2} ms de media (lo que el movimiento se desvía del tiempo real; cuanto más cerca de 0, más fluido).' -f $Result.AnimErrorMs }
    $holds = Test-JuicerPaceKept $Result $target
    $reflexCap = Test-JuicerReflexCapMatch $Result $Cap $Hz $Use $GpuVendor
    $ownLimit = Get-JuicerOwnLimitMatch $Result $target
    if ($reflexCap -gt 0) {
        # It is what the measurement shows, so it is said as that: the same figure, not a diagnosis of the settings.
        $room = if ($Result.LimiterTight) {
            'Tu gráfica va justa (su trabajo llega a {0:N2} ms de los {1:N2} ms de cada fotograma), pero lo sostiene' -f $Result.GpuMs95, (1000 / $Result.AvgFps)
        } elseif ($Result.LimiterWait) {
            'Tu gráfica tiene margen (su trabajo llega a {0:N2} ms de los {1:N2} ms de cada fotograma)' -f $Result.GpuMs95, (1000 / $Result.AvgFps)
        } else {
            'Tu procesador y tu gráfica tienen margen (su trabajo llega a {0:N2} ms de los {1:N2} ms de cada fotograma)' -f $Result.WorkMs95, (1000 / $Result.AvgFps)
        }
        $out = @(New-JuicerFinding $area 'Info' ('Se queda en {0:N0} FPS con el ritmo en {1}: es el tope de Reflex o del modo de baja latencia Ultra' -f $Result.AvgFps, $target) "La medida coincide con $reflexCap FPS, que es lo que NVIDIA Reflex y el modo de baja latencia «Ultra» ponen por su cuenta con G-SYNC y V-Sync en una pantalla de $Hz Hz (Hz − Hz²/3600). $room, así que no es tu PC. Está bien así: no hace falta tocar nada. Pon el ritmo de este juego en $reflexCap FPS sólo si prefieres que las dos cifras coincidan: va a ir igual. Para pasar de ahí tendrías que apagar Reflex (o Ultra) en el juego o en el panel de NVIDIA, y se pierde latencia. $detail")
    } elseif ($ownLimit -gt 0) {
        $out = @(New-JuicerFinding $area 'Info' ('Se queda en {0:N0} FPS con el ritmo en {1}: es el límite del propio juego' -f $Result.AvgFps, $target) "El juego tiene puesto en sus ajustes un límite de $ownLimit FPS, y manda el más bajo: no es tu PC. Para que mande el de Win Juicer, ponlo en ilimitado en las opciones del juego. $detail")
    } elseif ($Hz -gt 0 -and (Test-JuicerExternalLimit $Result $target)) {
        $who = switch ($GpuVendor) {
            'AMD' { 'el límite de FPS del propio juego, Radeon Chill o Frame Rate Target Control (FRTC) en AMD Software (global o de este juego), un límite de RivaTuner, o la V-Sync contra otra pantalla de menos Hz' }
            'NVIDIA' { 'el límite de FPS del propio juego, un límite global o de este juego en el panel de NVIDIA o en RivaTuner, el modo de baja latencia Ultra o Reflex (que ponen su propio tope), o la V-Sync contra otra pantalla de menos Hz' }
            default { 'el límite de FPS del propio juego, Radeon Chill o FRTC (AMD), un límite del panel de la gráfica o de RivaTuner, o la V-Sync contra otra pantalla de menos Hz' }
        }
        $out = @(New-JuicerFinding $area 'Medio' ('Algo externo limita el juego a {0:N0} FPS, con el ritmo en {1}' -f $Result.AvgFps, $target) ("Es lo que muestra la medida: los fotogramas llegan parejos a {0:N0} FPS y tu procesador y tu gráfica tienen margen (su trabajo llega a {1:N2} ms de los {2:N2} ms de cada fotograma), así que ni es tu PC ni es el ritmo de Win Juicer. Win Juicer no puede saber qué lo pone; los sospechosos habituales: $who. Revisa esos y mide otra vez. $detail" -f $Result.AvgFps, $Result.WorkMs95, (1000 / $Result.AvgFps)))
    } elseif ($holds -and $Result.Steady -ge 90) {
        $out = @(New-JuicerFinding $area 'Ok' ('Ritmo clavado a {0} FPS' -f $target) $detail)
    } elseif ($holds -and $Result.P95Ms -gt $ms * 1.03 -and $Result.P95Ms -le $ms * 1.25) {
        # Held on average, with the slow frames given back by fast ones. Far more uneven than that is not «a little»: that one goes on below.
        $out = @(New-JuicerFinding $area 'Info' ('Llega a {0} FPS; los fotogramas varían un poco entre sí' -f $target) "La media es la del ritmo, y los fotogramas lentos se compensan con otros más rápidos: es lo que hace un límite que actúa al principio de cada fotograma (Reflex o el limitador del juego). Es lo que menos latencia tiene, a cambio de un ritmo algo menos parejo. Bajar los FPS no lo cambia. $detail")
    } elseif (-not $holds) {
        $out = @(New-JuicerFinding $area 'Medio' ('No sostiene {0} FPS: el 5 % más lento va a {1:N0}' -f $target, $Result.Fps95) "$detail Cada vez que no llega, el frametime salta. «Calibrar» baja el ritmo a lo que sí sostiene, que se nota más fluido que un objetivo alto con altibajos.")
    } else {
        $out = @(New-JuicerFinding $area 'Bajo' ('Llega a {0} FPS, pero con el ritmo irregular' -f $target) "$detail Suele ser el propio juego (carga de zonas, shaders) o algo en segundo plano; repite la medida en otra escena antes de cambiar nada.")
    }
    # Latency: a cap only lowers it if the graphics card is left some room.
    $lat = @()
    $felt = Format-JuicerInputLatency $Result
    if ($felt) { $lat += $felt }
    # From the start of the frame, which with a limiter that waits there includes its wait: it says nothing then.
    if ($null -ne $Result.Latency -and -not $Result.LimiterWait) { $lat += 'Del inicio del fotograma a pantalla: {0:N1} ms de media{1}.' -f $Result.Latency, $(if ($null -ne $Result.LatencyP95) { ', {0:N1} ms en el 5 % peor' -f $Result.LatencyP95 } else { '' }) }
    $queued = Test-JuicerPacerQueue $Result $ms
    if ($Result.Generated -lt 30 -and $queued -and ($reflexCap -gt 0 -or $ownLimit -gt 0)) {
        # Another limit holds it, and calibrating will answer that the pace is not touched: it is not sent there. And only a queue
        # that was measured: a busy card, with a rate over the one that is really in force, does not mean one.
        if ($null -ne $Result.QueueMs) {
            $out += New-JuicerFinding $area 'Medio' 'Hay cola delante de la gráfica' (('Cada fotograma espera {0:N1} ms antes de que la gráfica empiece con él, y eso es latencia pura. Aquí el ritmo no lo arregla: baja algo la calidad gráfica para dejarle margen. ' -f $Result.QueueMs) + ($lat -join ' ')).Trim()
        }
    } elseif ($Result.Generated -lt 30 -and $queued) {
        $wait = if ($null -ne $Result.QueueMs) { '; cada fotograma espera {0:N1} ms en cola antes de que la gráfica empiece con él' -f $Result.QueueMs } else { '' }
        $out += New-JuicerFinding $area 'Medio' 'La gráfica va al límite incluso con el ritmo: hay cola de fotogramas' (('Su trabajo llega a {0:N2} ms de los {1:N2} ms de cada fotograma{2}. Esa cola es latencia pura. «Calibrar» baja el ritmo hasta dejarle un 12 % de margen y la cola desaparece. Si el juego tiene NVIDIA Reflex o AMD Anti-Lag 2, actívalo: vacía la cola sin bajar el ritmo; si no, con NVIDIA, «Modo de baja latencia: Ultra» para este juego en el panel. ' -f $Result.GpuMs95, $ms, $wait) + ($lat -join ' '))
    } elseif ($lat.Count -gt 0) {
        $out += New-JuicerFinding $area 'Ok' 'Sin cola delante de la gráfica: la latencia es la mínima para este ritmo' ($lat -join ' ')
    }
    if ($Result.Generated -ge 30) {
        $fg = 'Con generación de fotogramas (el {0} % son generados), puede que el límite cuente también los generados: el ratón sólo responde al ritmo de los que calcula el juego ({1:N0} FPS en esta medida). Calibrar sólo baja el ritmo si no se cumple; la cola y el margen no se pueden leer bien con fotogramas generados.' -f $Result.Generated, $Result.AvgFps
        if ($Backend -eq 'rtss') { $out += New-JuicerFinding $area 'Medio' 'Generación de fotogramas con RivaTuner como motor' "$fg RivaTuner limita los fotogramas que el juego presenta y se pelea con la generación (tirones): para este juego, mejor el driver de NVIDIA como motor, o el limitador del propio juego." }
        else { $out += New-JuicerFinding $area 'Info' 'Generación de fotogramas activa' $fg }
    }
    if ($Result.Generated -lt 30 -and -not $Result.LimiterWait -and $null -ne $Result.WorkMs95 -and $Result.WorkMs95 -gt 0 -and $Result.WorkMs95 * 1.15 -lt 1000 / ($target + 3)) {
        $out += New-JuicerFinding $area 'Info' ('Hay margen: el trabajo de cada fotograma da para unos {0:N0} FPS' -f (1000 / ($Result.WorkMs95 * 1.15))) 'Si el ritmo está por debajo de lo que el monitor permite, «Calibrar» lo sube. Si ya está en su máximo, ese margen es lo que mantiene la latencia baja: la gráfica nunca llega al 100 %.'
    }
    $out
}

# A multiple of the refresh, two times or more, if the game holds it with
# room: at a fixed refresh without VSync (measured), or putting latency
# first (VSync is then forced off). Null when it does not apply. BestUnpaced,
# the best average FPS this game reached with no limiter (0 if unknown), caps
# the multiple at a tenth over it: a scene that looks light but whose game never
# once ran at that rate is a menu, or a limit the PC does not show. Nor when the
# limiter waits at the start of the frame: the processor's own work is not known.
function Get-JuicerPacerMultiple {
    param([hashtable]$Result, [int]$Cap, [int]$Hz, [string]$Use, [bool]$Latency, [bool]$Unreadable, [double]$BestUnpaced = 0)
    if ($Unreadable -or $Result.LimiterWait -or $Hz -le 0 -or $null -eq $Result.WorkMs95 -or $Result.WorkMs95 -le 0 -or $Result.Steady -lt 85) { return $null }
    if (-not ($Latency -or ($Use -eq 'Fijo' -and $Result.VSync -lt 50))) { return $null }
    $kMax = if ($Latency) { [int][Math]::Floor(1000 / $Hz) } else { 4 }
    $k = [Math]::Min($kMax, [int][Math]::Floor(1000 / ($Result.WorkMs95 * 1.15) / $Hz))
    if ($BestUnpaced -gt 0) { $k = [Math]::Min($k, [int][Math]::Floor(1.1 * $BestUnpaced / $Hz)) }
    if ($k -lt 2 -or $k * $Hz -le $Cap) { return $null }
    $tail = if ($Latency) { ' Prioridad latencia: la sincronización vertical va desactivada; desactívala también en el juego.' } else { '' }
    @{ Fps = $k * $Hz; Action = 'Subir'; Why = ('Calibrado por latencia: por encima de los Hz y sin sincronización vertical, cada fotograma de más llega antes a la pantalla. Sostiene {0} FPS con margen ({1} veces tus {2} Hz, para que los cortes de imagen se queden quietos en vez de recorrer la pantalla): {3:N2} ms por fotograma.{4}' -f ($k * $Hz), $k, $Hz, (1000 / ($k * $Hz)), $tail) }
}

# What to say of a rate that was raised to the lowest one worth setting, because the game does not even reach that:
# without promising that it will hold it. Over 30, that floor comes from the monitor's variable refresh.
function Format-JuicerPacerFloor {
    param([int]$Floor)
    '{0} FPS es lo más bajo que propone Win Juicer{1}: puede ir algo más parejo, pero en esta escena tampoco los sostendrá siempre. Baja la calidad gráfica o la resolución.' -f $Floor, $(if ($Floor -gt 30) { ' (el mínimo de tu VRR más un margen)' } else { '' })
}

# What a measurement under the cap says the cap should be. Max is the
# highest the monitor allows (Get-JuicerFpsCap without a measurement).
# Action: Bajar, Subir, Mantener, NoActua, Estrobo (which never lowers:
# the advice is a lower refresh rate), NoLlega (it misses and the cap is already the lowest worth
# setting), Reflex or Juego (that is what holds it under
# the cap, at Suggest, and the cap stays). Returns @{ Fps; Action; Why }, with Misses when
# the game does not hold the cap, and Short when it is not going to hold Fps either.
#
# Down when the game misses the cap, and also when it holds it with the
# graphics card flat out: then frames queue in front of it, and the queue is
# latency. The new cap leaves the card 12 % of every frame. Up when there is
# room to spare. At a fixed refresh without VSync, latency falls with every
# frame more, so up to a multiple of the refresh (two to four times: the
# tear lines stay put) when the game holds it with room.
function Get-JuicerPacerCalibration {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][int]$Cap, [int]$Max = 0, [string]$Use = 'Fijo', [int]$VrrMin = 0, [int[]]$Rates = @(), [int]$Hz = 0, [string]$Priority = 'Fluidez', [string]$GpuVendor = '', [double]$BestUnpaced = 0)
    if ($Max -le 0) { $Max = $Cap }
    $ms = 1000 / $Cap
    if ($Result.AvgFps -gt $Cap * 1.04) {
        return @{ Fps = $Cap; Action = 'NoActua'; Why = ('El juego iba a {0:N0} FPS, por encima del ritmo: el frame pacer no estaba actuando, así que esta medida no sirve para calibrar.' -f $Result.AvgFps) }
    }
    # A cap above the Reflex one that measures just at the Reflex one, with the
    # PC at ease, is not the PC missing frames: Reflex (or the low latency mode
    # Ultra) holds it there. Lowering the pace to what it «held» would only
    # throw away the rate the person chose, so it stays.
    $reflexCap = Test-JuicerReflexCapMatch $Result $Cap $Hz $Use $GpuVendor
    if ($reflexCap -gt 0) {
        $room = if ($Result.LimiterTight) { 'tu gráfica llega, aunque justa' } elseif ($Result.LimiterWait) { 'tu gráfica va sobrada' } else { 'tu PC va sobrado' }
        return @{ Fps = $Cap; Action = 'Reflex'; Suggest = $reflexCap; Why = ('Mide {0:N0} FPS con el ritmo en {1}, y {3}: lo limita Reflex o el modo de baja latencia Ultra con G-SYNC (tope {2}), no tu PC. Está bien así, y por eso el ritmo no se baja. Si prefieres que las dos cifras coincidan, ponlo en {2} FPS; para pasar de ahí tendrías que apagar Reflex (o Ultra), y se pierde latencia.' -f $Result.AvgFps, $Cap, $reflexCap, $room) }
    }
    # The same with the limit the game has in its own settings.
    $ownLimit = Get-JuicerOwnLimitMatch $Result $Cap
    if ($ownLimit -gt 0) {
        return @{ Fps = $Cap; Action = 'Juego'; Suggest = $ownLimit; Why = ('Mide {0:N0} FPS con el ritmo en {1}: lo limita el propio juego, que tiene puesto en sus ajustes un límite de {2} FPS, no tu PC. Por eso el ritmo no se toca. Para que mande el de Win Juicer, ponlo en ilimitado en las opciones del juego y vuelve a calibrar.' -f $Result.AvgFps, $Cap, $ownLimit) }
    }
    $misses = -not (Test-JuicerPaceKept $Result $Cap)
    # With generated frames, busy times and the queue are not the game's.
    $generated = $Result.Generated -ge 30
    $queued = -not $generated -and (Test-JuicerPacerQueue $Result $ms)
    $latency = $Priority -eq 'Latencia'
    if ($Use -eq 'Estrobo') {
        if (-not $misses -and $latency) { $m = Get-JuicerPacerMultiple $Result $Cap $Hz $Use $latency ($generated -or $queued) $BestUnpaced; if ($m) { return $m } }
        if (-not $misses -and $queued) { return @{ Fps = $Cap; Action = 'Estrobo'; Why = "Sostiene $Cap FPS, pero con la gráfica al límite y fotogramas en cola, que es latencia. Con estrobo el ritmo no baja de los Hz: baja algo la calidad gráfica para dejarle margen, o activa Reflex o Anti-Lag 2 si el juego lo tiene." } }
        if (-not $misses) { return @{ Fps = $Cap; Action = 'Mantener'; Why = "Sostiene $Cap FPS: un fotograma nuevo en cada destello del estroboscopio." } }
        $c = Get-JuicerFpsCap $Cap 'Estrobo' @{ Low1 = $Result.Fps95; AvgFps = $Result.AvgFps } 0 $Rates
        return @{ Fps = $Cap; Action = 'Estrobo'; Misses = $true; Why = $(if ($c.Warn) { $c.Warn } else { "No sostiene $Cap FPS, y con estrobo el ritmo no baja de los Hz." }) }
    }
    $floor = [Math]::Max(30, $(if ($Use -in 'VRR', 'EstroboSync' -and $VrrMin -gt 0) { $VrrMin + 3 } else { 0 }))
    if ($misses) {
        # Fps95 is what the game just managed on 95 % of its frames: a cap right at it would miss
        # again half the time, so 3 % under it, and never under the floor. Raised to it, it is no longer a rate the game reached.
        $can = [int][Math]::Floor($Result.Fps95 * 0.97)
        if ($can -ge $floor) {
            return @{ Fps = $can; Action = 'Bajar'; Misses = $true; Why = ('Calibrado: con {0} FPS el 5 % de los fotogramas llegaba tarde; a {1} FPS ({2:N2} ms), un 3 % por debajo de lo que alcanzaba, debería sostenerlos, y un ritmo que se cumple siempre se nota más fluido que uno más alto que se rompe.' -f $Cap, $can, (1000 / $can)) }
        }
        if ($floor -lt $Cap) {
            return @{ Fps = $floor; Action = 'Bajar'; Misses = $true; Short = $true; Why = ('Con {0} FPS no llega: el 5 % más lento iba a {1:N0} FPS. ' -f $Cap, $Result.Fps95) + (Format-JuicerPacerFloor $floor) }
        }
        return @{ Fps = $Cap; Action = 'NoLlega'; Misses = $true; Short = $true; Why = ('No sostiene {0} FPS (el 5 % más lento va a {1:N0}), y {2}. Baja la calidad gráfica o la resolución.' -f $Cap, $Result.Fps95, $(if ($floor -gt 30) { 'más abajo se sale del rango de frecuencia variable de tu pantalla' } else { 'Win Juicer no propone menos de 30' })) }
    }
    if ($queued -and $null -ne $Result.GpuMs95 -and $Result.GpuMs95 -gt 0) {
        $can = [int][Math]::Floor(1000 * 0.88 / $Result.GpuMs95)
        $new = [Math]::Max($floor, $can)
        if ($new -lt $Cap) {
            $wait = if ($null -ne $Result.QueueMs) { ' y cada fotograma esperaba {0:N1} ms en cola' -f $Result.QueueMs } else { '' }
            # The same with the floor over what would leave the card its 12 %: less queue, but not none.
            $then = if ($can -ge $floor) { 'A {0} FPS le queda un 12 % de margen, la cola desaparece y cada fotograma llega antes a la pantalla, aunque haya menos.' -f $new } else { 'A {0} FPS, lo más bajo que propone Win Juicer, tendrá más margen, pero puede quedar algo de cola: baja también algo la calidad gráfica.' -f $new }
            return @{ Fps = $new; Action = 'Bajar'; Why = ('Calibrado por latencia: a {0} FPS la gráfica trabajaba {1:N2} ms de cada {2:N2}{3}. {4}' -f $Cap, $Result.GpuMs95, $ms, $wait, $then) }
        }
    }
    $m = Get-JuicerPacerMultiple $Result $Cap $Hz $Use $latency ($generated -or $queued) $BestUnpaced
    if ($m) { return $m }
    if ($generated) { return @{ Fps = $Cap; Action = 'Mantener'; Why = "Sostiene $Cap FPS. Con generación de fotogramas no se sube el ritmo: el margen de cada fotograma no se puede leer bien." } }
    if ($Result.LimiterWait) {
        # The wait counts as the processor's work: only the card says how far it can go, and the best this
        # game did without a limit, if it was ever seen. That is a try, to be verified.
        if ($Cap -lt $Max -and -not $queued -and $null -ne $Result.GpuMs95 -and $Result.GpuMs95 -gt 0) {
            $new = [Math]::Min($Max, [int][Math]::Floor(1000 * 0.88 / $Result.GpuMs95))
            if ($BestUnpaced -gt 0) { $new = [Math]::Min($new, [int][Math]::Floor(0.97 * $BestUnpaced)) }
            if ($new -ge $Cap + 3) {
                return @{ Fps = $new; Action = 'Subir'; Why = ('A {0} FPS a la gráfica le sobraba tiempo; el procesador no se puede medir en este juego. Prueba {1} FPS y verifica: si no los sostiene, vuelve a {0}.' -f $Cap, $new) }
            }
        }
        return @{ Fps = $Cap; Action = 'Mantener'; Why = "Sostiene $Cap FPS: está en su sitio." }
    }
    if ($Cap -lt $Max -and -not $queued -and $null -ne $Result.WorkMs95 -and $Result.WorkMs95 -gt 0 -and $Result.Steady -ge 85) {
        $can = [int][Math]::Floor(1000 / ($Result.WorkMs95 * 1.15))
        $new = [Math]::Min($Max, $can)
        if ($new -ge $Cap + 3) {
            return @{ Fps = $new; Action = 'Subir'; Why = ('Calibrado: a {0} FPS sobraba tiempo en cada fotograma; a {1} FPS ({2:N2} ms) aún queda un 15 % de margen para los picos.' -f $Cap, $new, (1000 / $new)) }
        }
    }
    @{ Fps = $Cap; Action = 'Mantener'; Why = "Sostiene $Cap FPS con el ritmo estable: está en su sitio." }
}

# --- Is the measurement fit to calibrate with? -----------------------------------

# Why a measurement of a game under its cap should not be used to calibrate
# (or ''): the scene was a menu or a loading screen (the PC hardly worked: under a
# quarter of the frame time and under 2 ms), or the average fell under 55 % of
# the game's last measurement with the same or a lower cap (another scene, a
# menu, a load). Previous is that last measurement, only if it is comparable
# (same screen, recent, not throttled): a run above the cap says nothing about
# what a capped one should reach.
function Get-JuicerCalibrationSceneProblem {
    param([hashtable]$Result, [int]$Cap, $Previous)
    $ft = if ($Result.MedianMs -gt 0) { [double]$Result.MedianMs } elseif ($Cap -gt 0) { 1000.0 / $Cap } else { 0.0 }
    if ($Result.Generated -lt 30 -and $ft -gt 0 -and $null -ne $Result.WorkMs95 -and $Result.WorkMs95 -gt 0 -and $Result.WorkMs95 -lt 0.25 * $ft -and $Result.WorkMs95 -lt 2) {
        return ('Parece un menú o una pantalla de carga: repite en partida. El trabajo de cada fotograma llegó a {0:N2} ms de los {1:N2} ms que dura, tan poco que el PC apenas hacía nada.' -f $Result.WorkMs95, $ft)
    }
    if ($Previous -is [hashtable] -and [double]$Previous.AvgFps -gt 0 -and [double]$Previous.AvgFps -le 1.04 * $Cap -and -not $Previous.Throttled -and $Result.AvgFps -lt 0.55 * [double]$Previous.AvgFps) {
        return ('La media ({0:N0} FPS) es menos de la mitad de la medida anterior de este juego ({1:N0} FPS): parece un menú o una pantalla de carga, o no es la misma escena. Repite en partida, en la escena más exigente de siempre.' -f $Result.AvgFps, $Previous.AvgFps)
    }
    ''
}

# What in the PC while it was measured could make the game look slower than it is
# (or ''): the graphics card throttled or hot (85 °C), or another process using
# 12 % of the processor or more (Defender's MsMpEng scanning, a browser). Lowering
# the pace for that is lowering it for nothing.
function Get-JuicerMeasureNoise {
    param([hashtable]$Result, [double]$HogPct = 12)
    if ($Result.Throttled) { return ('la gráfica se frenó{0}' -f $(if ($Result.ThrottleReason) { " ($($Result.ThrottleReason))" } else { '' })) }
    if ($null -ne $Result.MaxTemp -and $Result.MaxTemp -ge 85) { return ('la gráfica llegó a {0:N0} °C' -f $Result.MaxTemp) }
    $hog = @($Result.Hogs | Where-Object { $_ -and $_.Pct -ge $HogPct }) | Select-Object -First 1
    if ($hog) { return ('{0} usaba el {1:N0} % del procesador en segundo plano' -f (Format-JuicerCpuHog $hog), $hog.Pct) }
    ''
}

# Why a run says nothing of the pace, whatever its figures are (or ''): the person was out of the game for part of it, or
# played on another screen than the one the pace is worked out for. In the very words of the measurement.
function Get-JuicerUnfitRun {
    param([hashtable]$Result)
    $note = Get-JuicerInterruptedNote $Result
    if (-not $note) { $note = Get-JuicerOtherScreenNote $Result }
    if ($note) { "$($note.Title). $($note.Detail)" } else { '' }
}

# What calibrating decides from a measurement, with the guards on top of
# Get-JuicerPacerCalibration: a run the person left, or played on another screen, says nothing;
# a menu or loading screen is not a scene to calibrate
# on, and neither is a measurement taken while the PC was throttled or busy with
# something else (those cannot lower the pace). Action Repetir means: no change,
# measure again; Why says why. Everything else is Get-JuicerPacerCalibration's.
function Get-JuicerCalibrationPlan {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][int]$Cap, [int]$Max = 0, [string]$Use = 'Fijo', [int]$VrrMin = 0, [int[]]$Rates = @(), [int]$Hz = 0, [string]$Priority = 'Fluidez', [string]$GpuVendor = '', $Previous, [double]$BestUnpaced = 0)
    $unfit = Get-JuicerUnfitRun $Result
    if ($unfit) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Medida'; Why = $unfit } }
    $c = Get-JuicerPacerCalibration $Result $Cap $Max $Use $VrrMin $Rates $Hz $Priority $GpuVendor $BestUnpaced
    if ($c.Action -eq 'NoActua') { return $c }
    $scene = Get-JuicerCalibrationSceneProblem $Result $Cap $Previous
    if ($scene) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Escena'; Why = $scene } }
    if ($c.Action -in 'Bajar', 'NoLlega') {
        $noise = Get-JuicerMeasureNoise $Result
        $why = if ($c.Action -eq 'Bajar') { 'Bajar el ritmo por una medida así sería bajarlo sin motivo' } else { 'Con una medida así no se sabe si tu PC llega' }
        if ($noise) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Ruido'; Why = "Repite la medida: $noise. ${why}: vuelve a medir con el equipo en régimen y sin nada más gastando procesador." } }
    }
    $c
}

# The same from a run without any limit: the usual first time, because a game that is open gets its pace when it
# closes. Cap is the pace that waits for that; Floor, the lowest worth setting. Whether the PC holds it is
# worked out from what it did free, so nobody has to measure twice. The slowest 5 % of a free run is on
# the pessimistic side (the card is full then, and the frames vary more), so it only lowers when it is clearly
# needed. Action Listo (the pace that waits is right), Bajar (Fps), NoLlega (it does not reach it, and there is no lower one
# worth setting) or Repetir (Kind and Why); null when it cannot be told (strobing, whose pace is the refresh, or generated frames).
function Get-JuicerUnpacedPlan {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][int]$Cap, [int]$Floor = 30, [string]$Use = 'Fijo')
    if ($Use -eq 'Estrobo' -or $Result.Generated -ge 30 -or $Result.Fps95 -le 0) { return $null }
    $unfit = Get-JuicerUnfitRun $Result
    if ($unfit) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Medida'; Why = $unfit } }
    $scene = Get-JuicerCalibrationSceneProblem $Result $Cap $null
    if ($scene) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Escena'; Why = $scene } }
    $noise = Get-JuicerMeasureNoise $Result
    if ($noise) { return @{ Fps = $Cap; Action = 'Repetir'; Kind = 'Ruido'; Why = "Repite la medida: $noise. Con una medida así no se sabe lo que da tu PC: vuelve a medir con el equipo en régimen y sin nada más gastando procesador." } }
    # Held by Reflex or by the game's own limit, that is what it reached, and its frames vary around it by design.
    $can = if ($Result.LimiterWait -and $Result.LimiterFps -gt 0) { [int][Math]::Floor([double]$Result.LimiterFps) } else { [int][Math]::Floor(0.97 * $Result.Fps95) }
    $why = 'Sin límite, el 5 % más lento iba a {0:N0} FPS: {1} no los sostendría siempre y {2} debería.'
    # With the card full, its time only repeats the frame's; with room, it says how far the card goes. Not under a limit
    # that was held with that very card, busy as it was on some of the frames.
    if ([string]$Result.LimiterWait -notin 'Reflex', 'Juego' -and $null -ne $Result.GpuBound -and $Result.GpuBound -lt 80 -and $null -ne $Result.GpuMs95 -and $Result.GpuMs95 -gt 0) {
        $card = [int][Math]::Floor(1000 * 0.88 / $Result.GpuMs95)
        if ($card -lt $can) {
            $can = $card
            $why = 'Sin límite, la gráfica necesitaba hasta {3:N2} ms por fotograma: a {1} FPS no le quedaría margen y a {2} sí.'
        }
    }
    $new = [Math]::Max($Floor, [Math]::Min($Cap, $can))
    if ($can -ge 0.95 * $Cap) {
        return @{ Fps = $Cap; Action = 'Listo'; Why = ('Medido sin el ritmo puesto: media {0:N0} FPS y el 5 % más lento a {1:N0}. El ritmo de {2} FPS se pone al cerrar el juego, si esta ventana sigue abierta, o la próxima vez que la abras. Si era tu escena más exigente, no hace falta calibrar otra vez.' -f $Result.AvgFps, $Result.Fps95, $Cap) }
    }
    if ($new -ge 0.95 * $Cap) {
        # What it reaches is under the floor, and the pace is already there.
        return @{ Fps = $Cap; Action = 'NoLlega'; Misses = $true; Short = $true; Why = ('Ni sin límite llega: el 5 % más lento iba a {0:N0} FPS, y {1} FPS es ya lo más bajo que conviene{2}. Baja la calidad gráfica o la resolución.' -f $Result.Fps95, $Cap, $(if ($Floor -gt 30) { ' con el VRR de tu pantalla' } else { '' })) }
    }
    if ($can -lt $Floor) { return @{ Fps = $new; Action = 'Bajar'; Short = $true; Why = ('Sin límite, el 5 % más lento iba a {0:N0} FPS. ' -f $Result.Fps95) + (Format-JuicerPacerFloor $new) } }
    @{ Fps = $new; Action = 'Bajar'; Why = ("$why Es un cálculo hecho sin el límite puesto: verifícalo cuando vuelvas a abrir el juego." -f $Result.Fps95, $Cap, $new, $Result.GpuMs95) }
}

# --- What the PC was running -----------------------------------------------------

# What the PC was running when a calibration was made: the graphics card and its
# driver, the game's build (Steam's buildid, else the executable's version) and
# Windows' build. Each is '' when it cannot be read cheaply. Path is the game's
# executable, if known; else it is looked for among the running processes.
function Get-JuicerCalibrationFingerprint {
    param([string]$Exe, [string]$Path)
    $gpu = Get-JuicerMainGpu
    $build = ''
    try { $build = Get-JuicerGameBuild $Exe $Path } catch { Write-Verbose "Sin versión del juego: $_" }
    @{
        Gpu = $(if ($gpu) { [string]$gpu.Name } else { '' })
        GpuDriver = $(if ($gpu) { [string]$gpu.DriverVersion } else { '' })
        GameBuild = [string]$build
        Windows = [string](Get-JuicerWindowsBuild)
    }
}

# What differs between the PC of a calibration and the PC now, in words
# («el driver de la gráfica»): only what both knew counts. Empty when nothing did.
# The two that make a game prepare its shaders again are ShaderChangeNames.
$script:ShaderChangeNames = @('el driver de la gráfica', 'el juego (versión nueva)')
function Get-JuicerCalibrationChanges {
    param($Stored, $Current)
    if ($Stored -isnot [hashtable] -or $Current -isnot [hashtable]) { return @() }
    $names = [ordered]@{ Gpu = 'la gráfica'; GpuDriver = $script:ShaderChangeNames[0]; GameBuild = $script:ShaderChangeNames[1]; Windows = 'la versión de Windows' }
    $out = @()
    foreach ($k in $names.Keys) {
        $a = [string]$Stored[$k]; $b = [string]$Current[$k]
        if ($a -and $b -and $a -ne $b) { $out += [string]$names[$k] }
    }
    $out
}

# --- Calibrating: propose, confirm, apply, verify -----------------------------

# Measures a game under its frame pacer (setting it first if it had none) and works
# out what its cap should be, without changing it: the finding that carries the
# proposal has a .Proposal (old cap, new cap, why, and what is needed to apply it
# with Save-JuicerPacerCalibration). The caller confirms with the person. With
# -Apply, a proposal is applied at once, unless the rate it replaces was chosen by hand: that one is
# only replaced by somebody who has been told and says yes. With -WaitKey it starts
# with the key instead of the countdown (Invoke-JuicerFrameCapture). Returns
# findings; callers wrap them in @().
function Invoke-JuicerPacerCalibration {
    param([Parameter(Mandatory)][string]$Exe, [int]$Seconds = 60, [int]$Delay = 10, [scriptblock]$OnStatus, [hashtable]$Monitor, [switch]$NoFrameGenWarning, [switch]$Apply, [switch]$WaitKey)
    $exe = ConvertTo-JuicerExeName $Exe
    if (-not $Monitor) { $Monitor = Get-JuicerPrimaryMonitor }
    if (-not $Monitor) { throw 'No se pudo leer la pantalla.' }
    # A game that is not going to get a pace is not worth a minute of measuring: this says why.
    $no = Get-JuicerPacerRefusal $exe
    if ($no) { return @(New-JuicerFinding "Frame pacer: $exe" 'Medio' 'Sin calibrar: a este juego no se le pone el frame pacer' $no.Message) }
    # A game without its pace gets it now if it is closed; if it is open (the
    # usual way to calibrate), it is measured as it is, and the pace waits for
    # it to close: its profile is not written under it.
    $put = $null
    if (-not @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe -and $_.Fps })) { $put = Add-JuicerFpsLimit $exe 0 $Monitor }
    $now = @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe -and $_.Fps })
    $unpaced = $now.Count -eq 0
    $cap = if (-not $unpaced) { [int]$now[0].Fps } else { $rec = Get-JuicerRecommendedFps $exe $Monitor; if ($rec) { [int]$rec.Fps } else { 0 } }
    if ($cap -le 0) { throw "No se pudo calcular el ritmo de $exe." }
    $hz = [int]$Monitor.Display.Hz
    $sig = Get-JuicerLimitSignature $Monitor
    # The game's last measurement, from before this one, for the guard against a menu; and whether the driver or the
    # game are not the ones of then: measuring saves the new ones.
    $prior = Get-JuicerUsableFrameResult $exe $sig $hz
    $change = $null
    try { $change = Get-JuicerShaderChange $exe } catch { Write-JuicerLog "Sin saber si ha cambiado el driver o ${exe}: $_" }
    $started = Get-Date
    $out = @(Invoke-JuicerFrameCapture -Seconds $Seconds -Delay $Delay -Process $exe -OnStatus $OnStatus -NoFrameGenWarning:$NoFrameGenWarning -WaitKey:$WaitKey)
    $result = Get-JuicerPreviousFrameResult $exe
    if (-not $result -or [datetime]$result.Date -lt $started.AddSeconds(-5)) { return $out }
    $use = Resolve-JuicerMonitorUse $Monitor
    $vrrMin = if ($Monitor.Vrr) { [int]$Monitor.Vrr.Min } else { 0 }
    $vrrMax = Get-JuicerVrrTop $Monitor
    $max = (Get-JuicerFpsCap $hz $use $null $vrrMin @() 0 $vrrMax).Fps
    $c = Get-JuicerCalibrationPlan $result $cap $max $use $vrrMin @($Monitor.Display.RefreshRates | Where-Object { $_ }) $hz (Get-JuicerPacerPriority $exe) (Get-JuicerMainGpuVendor) $prior (Get-JuicerBestUnpacedFps $exe $sig $hz)
    $area = "Frame pacer: $exe"
    $estimated = $false
    # Its pace waits for the game to close.
    $waits = $unpaced -and $put -and $put.Outcome -eq 'Pendiente'
    if ($unpaced -and $c.Action -in 'NoActua', 'Bajar') {
        Write-JuicerLog "Calibración de ${exe}: medido sin ritmo (el juego estaba abierto)"
        # Measured free, and that is enough to know whether it will hold its pace.
        $free = $null
        if ($waits) {
            $floor = [Math]::Max(30, $(if ($use -in 'VRR', 'EstroboSync' -and $vrrMin -gt 0) { $vrrMin + 3 } else { 0 }))
            $free = Get-JuicerUnpacedPlan $result $cap $floor $use
        }
        # Slower than its pace even free: that plan lowers it too, and says that there was no limit. When it does not, the other one stays.
        if ($c.Action -eq 'Bajar') { if ($free -and $free.Action -eq 'Bajar') { $c = $free } }
        elseif ($free) { $c = $free }
        else {
            $text = if ($put -and $put.Outcome -ne 'Pendiente') { "No se pudo poner el ritmo de este juego: $($put.Message)" } else { "El juego estaba abierto antes de tener su ritmo, y Win Juicer no cambia el perfil de un juego en marcha. Se le pondrá ($cap FPS) al cerrarlo, si la ventana de Win Juicer sigue abierta, o la próxima vez que la abras. Después, vuelve a calibrar." }
            $out += New-JuicerFinding $area 'Medio' 'Medido sin frame pacer todavía' $text
            return $out
        }
        $estimated = $waits -and $c.Action -eq 'Bajar'
    }
    if ($c.Action -eq 'Repetir') {
        Write-JuicerLog "Calibración de ${exe}: sin cambios ($($c.Kind))"
        $title = if ($c.Kind -eq 'Escena') { 'Sin cambios: parece un menú o una pantalla de carga, repite en partida' } else { 'Sin cambios: repite la medida' }
        # The one that was no good for how it was made says already how to make it.
        $how = if ($c.Kind -eq 'Medida') { '' } else { ' Elige tu escena más exigente y habitual (no un menú), sin Alt-Tab, durante toda la medida.' }
        $kept = if ($waits) { "Su ritmo de $cap FPS se pone igualmente al cerrar el juego." } else { 'No se ha cambiado nada.' }
        $out += New-JuicerFinding $area 'Medio' $title "$($c.Why) $kept$how"
        return $out
    }
    if ($c.Action -in 'Bajar', 'Subir') {
        $manual = 0
        # Not knowing whether it is theirs is no reason to replace it, nor to lose the measurement: it is asked.
        try { $manual = Get-JuicerPacerFps $exe } catch { $Apply = $false; Write-JuicerLog "Sin saber si el ritmo de $exe se eligió a mano: $_" }
        $proposal = @{
            Exe = $exe; Old = $cap; New = [int]$c.Fps; Action = $c.Action; Why = [string]$c.Why; Signature = $sig
            Fingerprint = (Get-JuicerCalibrationFingerprint $exe)
        }
        if ($estimated) { $proposal.Estimated = $true }
        # The first run after a new driver or a patch is the one with the shaders to do again: still offered, and said.
        # Reason is what stays saved with the calibration, where that would be out of place.
        if ($change -and $c.Action -eq 'Bajar') {
            $proposal.ShaderChange = $true
            $proposal.Reason = $proposal.Why
            $proposal.Why += " Es la primera medida desde que cambió $($change.Text): puede ser por eso. Repítela antes de aceptar."
            $c.Why = $proposal.Why
        }
        if ($Apply -and $manual -le 0) { return @($out + @(Save-JuicerPacerCalibration $proposal $Monitor)) }
        $next = if ($Apply) { Get-JuicerManualRateNote $manual $exe ([int]$c.Fps) -Kept } else { 'Todavía no se ha cambiado nada: confirma para aplicarlo.' }
        $f = New-JuicerFinding $area 'Medio' ('Propuesta: de {0} a {1} FPS' -f $cap, $c.Fps) "$($c.Why) $next"
        $f.Proposal = $proposal
        $out += $f
    } else {
        $sev = switch ($c.Action) { { $_ -in 'Mantener', 'Listo' } { 'Ok' } { $_ -in 'Reflex', 'Juego' } { 'Info' } default { 'Medio' } }
        $out += New-JuicerFinding $area $sev $(switch ($c.Action) { 'Mantener' { "Calibrado: se queda en $cap FPS" } 'Listo' { "Tu PC da para $cap FPS" } 'Reflex' { "Lo limita Reflex a $($c.Suggest) FPS, no tu PC: el ritmo no se toca" } 'Juego' { "Lo limita el propio juego a $($c.Suggest) FPS, no tu PC: el ritmo no se toca" } 'NoLlega' { "No sostiene $cap FPS, y más abajo no conviene: baja la calidad gráfica" } 'Estrobo' { 'Con estrobo no se baja el ritmo' } default { 'Sin calibrar' } }) $(if ($waits -and $c.Action -ne 'Listo') { "$($c.Why) El ritmo de $cap FPS se pone al cerrar el juego." } else { $c.Why })
    }
    Write-JuicerLog "Calibración de ${exe}: $($c.Action) $cap -> $($c.Fps)"
    $out
}

# The proposal a calibration's findings carry, or null.
function Get-JuicerCalibrationProposal {
    param([object[]]$Findings)
    $f = @($Findings | Where-Object { $_ -is [hashtable] -and $_.Proposal -is [hashtable] } | Select-Object -Last 1)
    if ($f.Count -gt 0) { $f[0].Proposal } else { $null }
}

# What to tell somebody before a proposal replaces the rate they chose by hand for that game, and how to have it back; '' without
# one (Manual, what Get-JuicerPacerFps gives, is 0). Each place where it is asked names its own way back: the window, the
# menus (-Console) or the command line (-Cli). -Kept is what is said instead when nobody can say yes
# (-Si and a script): it was not changed, and how to order that rate (New) by name.
function Get-JuicerManualRateNote {
    param([int]$Manual, [string]$Exe, [int]$New, [switch]$Console, [switch]$Cli, [switch]$Kept)
    if ($Manual -le 0) { return '' }
    if ($Kept) { return "No se ha cambiado: los $Manual FPS los elegiste tú. Para aplicarlo: -LimitarFps $Exe -Fps $New" }
    $back = if ($Cli) { "con -LimitarFps $Exe -Fps $Manual" } elseif ($Console) { "con «Añadir un juego» y $Manual" } else { 'en «Elegido por mí»' }
    "Los $Manual FPS de ahora los elegiste tú. Si aplicas la propuesta, este juego deja de usarlos y pasa al ritmo automático; puedes volver a ponerlos $back."
}

# What a calibration carries only until it is verified: where it came from, and what to go back to.
$script:CalibrationPendingFields = @('Old', 'Action', 'Previous', 'PreviousManual', 'Estimated')

# Applies a proposal: remembers it for this monitor (with what the PC was running) and sets
# the game's cap again; a game that is open gets it when it closes. Calibrating is choosing
# automatically again, so a rate set by hand goes (and is kept in the proposal, for
# Restore-JuicerPacerCalibration). What verifying it needs is saved with it, so that it can still be done
# another day (Get-JuicerPendingVerify). Returns the findings.
function Save-JuicerPacerCalibration {
    param([Parameter(Mandatory)][hashtable]$Proposal, [hashtable]$Monitor)
    $exe = ConvertTo-JuicerExeName $Proposal.Exe
    if (-not $Monitor) { $Monitor = Get-JuicerPrimaryMonitor }
    if (-not $Monitor) { throw 'No se pudo leer la pantalla.' }
    $sig = if ($Proposal.Signature) { [string]$Proposal.Signature } else { Get-JuicerLimitSignature $Monitor }
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        # What was there, to put it back if the verification says no. Without what that one had pending: it would keep the one before it, and so on.
        $before = Get-JuicerCalibrationEntry $state $exe $sig
        if ($before) {
            $before = $before.Clone()
            foreach ($k in $script:CalibrationPendingFields) { $before.Remove($k) }
        }
        $Proposal.Previous = $before
        $Proposal.PreviousManual = Get-JuicerPacerFps $exe
        $entry = @{
            Fps = [int]$Proposal.New; Why = [string]$(if ($Proposal.Reason) { $Proposal.Reason } else { $Proposal.Why }); Signature = $sig; Date = (Get-Date).ToString('s'); Fingerprint = $Proposal.Fingerprint
            Old = [int]$Proposal.Old; Action = [string]$Proposal.Action; Previous = $before; PreviousManual = [int]$Proposal.PreviousManual; Estimated = [bool]$Proposal.Estimated
        }
        Set-JuicerCalibrationEntry $state $exe $sig $entry
        Set-JuicerPacerGameField $state $exe 'Fps' $null
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    $r = Add-JuicerFpsLimit $exe 0 $Monitor
    $said = [string]$r.Message
    if ([int]$Proposal.PreviousManual -gt 0) { $said = "$said Antes tenías $([int]$Proposal.PreviousManual) FPS elegidos por ti.".Trim() }
    # The title says what happened to the game's cap, not what was asked for.
    $f = switch ($r.Outcome) {
        { $_ -in 'Aplicado', 'YaEstaba' } { New-JuicerFinding "Frame pacer: $exe" 'Ok' ('Calibrado: de {0} a {1} FPS' -f $Proposal.Old, $Proposal.New) ("$($Proposal.Why) $said").Trim(); break }
        'Pendiente' { New-JuicerFinding "Frame pacer: $exe" 'Ok' ('Calibrado: de {0} a {1} FPS, al cerrar el juego' -f $Proposal.Old, $Proposal.New) "$($Proposal.Why) $said Para verificarlo, ábrelo de nuevo con el ritmo puesto."; break }
        default { New-JuicerFinding "Frame pacer: $exe" 'Medio' ('No se pudo poner el ritmo de {0} FPS' -f $Proposal.New) ("$said La calibración queda guardada: se usará cuando se recalculen los ritmos.").Trim() }
    }
    Write-JuicerLog "Calibración de ${exe}: $($Proposal.Old) -> $($Proposal.New) ($($r.Outcome))"
    $f.Outcome = [string]$r.Outcome
    @($f)
}

# Puts back what a proposal replaced (the earlier calibration for this monitor, or none, and the
# rate chosen by hand), and sets the cap again. Returns the result of that, or $null without a screen.
function Restore-JuicerPacerCalibration {
    param([Parameter(Mandatory)][hashtable]$Proposal, [hashtable]$Monitor)
    $exe = ConvertTo-JuicerExeName $Proposal.Exe
    if (-not $Monitor) { $Monitor = Get-JuicerPrimaryMonitor }
    $sig = if ($Proposal.Signature) { [string]$Proposal.Signature } elseif ($Monitor) { Get-JuicerLimitSignature $Monitor } else { '' }
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        Set-JuicerCalibrationEntry $state $exe $sig $Proposal.Previous
        if ([int]$Proposal.PreviousManual -gt 0) { Set-JuicerPacerGameField $state $exe 'Fps' ([int]$Proposal.PreviousManual) }
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    Write-JuicerLog "Calibración de ${exe}: deshecha ($($Proposal.New) -> $($Proposal.Old))"
    if (-not $Monitor) { return $null }
    try {
        Add-JuicerFpsLimit $exe 0 $Monitor
    } catch {
        Write-JuicerLog "No se pudo volver a poner el ritmo de ${exe}: $_"
        New-JuicerResult @{ Id = "fps:$exe"; Title = "Frame pacer: $exe"; Reboot = 'No' } 'Error' "$_"
    }
}

# How many days a calibration that was applied can still be verified: later than that, the game, the driver or what
# it is played with are likely not the ones of then, and calibrating again says more.
$script:VerifyDays = 14

# The proposal of a calibration that was applied and never verified, as Invoke-JuicerPacerVerify takes it, built from what was
# saved with it: closing the window does not lose it. Null when there is nothing to verify: none, already
# verified, older than that, not in force (another screen, a rate of the person's own), the game not at its
# rate now (it waits for it to close, say), or one of an older version, which did not say where it came from.
# Limits, what Get-JuicerFpsLimits gave, for who has it already. -Now only for the tests.
function Get-JuicerPendingVerify {
    param([Parameter(Mandatory)][string]$Exe, [hashtable]$Monitor, [datetime]$Now = (Get-Date), [object[]]$Limits)
    $exe = ConvertTo-JuicerExeName $Exe
    $pacer = Read-JuicerPacer
    if ($pacer.Calibrated[$exe] -isnot [hashtable]) { return $null }
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    if (-not $Monitor) { return $null }
    $e = Get-JuicerCalibrationEntry $pacer $exe (Get-JuicerLimitSignature $Monitor)
    if (-not $e -or -not $e.Action -or $e.Verified) { return $null }
    if ((Get-JuicerCalibrationState $exe $e $Monitor $pacer) -ne 'Activa') { return $null }
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParse([string]$e.Date, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when) -or ($Now - $when).TotalDays -ge $script:VerifyDays) { return $null }
    if (-not $PSBoundParameters.ContainsKey('Limits')) { $Limits = @(Get-JuicerFpsLimits) }
    $live = @($Limits | Where-Object { $_.Exe -eq $exe -and $_.Fps })
    if ($live.Count -eq 0 -or [int]$live[0].Fps -ne [int]$e.Fps) { return $null }
    @{
        Exe = $exe; Old = [int]$e.Old; New = [int]$e.Fps; Action = [string]$e.Action; Why = [string]$e.Why; Signature = [string]$e.Signature; Fingerprint = $e.Fingerprint
        Previous = $e.Previous; PreviousManual = [int]$e.PreviousManual; Estimated = [bool]$e.Estimated
    }
}

# What to say beside a calibrated rate about whether it was verified, or ''. Calibration is the entry in force;
# Pending, what Get-JuicerPendingVerify gives for that game.
function Format-JuicerCalibrationCheck {
    param([hashtable]$Calibration, [hashtable]$Pending)
    if ($Calibration -and $Calibration.Verified) {
        $when = [datetime]::MinValue
        if ([datetime]::TryParse([string]$Calibration.Verified, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when)) { return ('Verificado el {0:d}' -f $when) }
        return 'Verificado'
    }
    if (-not $Pending) { return '' }
    if ($Pending.Action -eq 'Subir') { return "Sin verificar: es una subida, y si no la sostiene puede ir a tirones. «Verificar» lo comprueba y, si hace falta, vuelve a $($Pending.Old) FPS." }
    'Sin verificar'
}

# What a verification run (the game measured at the new cap) says to do with a
# proposal that was applied. Action:
#   Confirmado  it holds: keep it (or Reflex holds the game under it, which is not the PC)
#   Bajar       it still misses: step down to Fps (to be confirmed like any other)
#   Revertir    a raise that did not hold within 3 %: put the old cap back
#   Repetir     the run is no good (a menu, the pace not acting, throttled, the game left, its
#               own limit lower than the new cap): keep, measure again
#   NoLlega     it misses, and there is no lower cap worth setting: keep, and Title says so
# For a raise, the run has to agree with the new cap within 3 % before it stays. A run that misses the
# cap never confirms it, whatever the reason not to go lower.
function Get-JuicerPacerVerifyDecision {
    param([Parameter(Mandatory)][hashtable]$Result, [Parameter(Mandatory)][hashtable]$Proposal, [int]$Max = 0, [string]$Use = 'Fijo', [int]$VrrMin = 0, [int[]]$Rates = @(), [int]$Hz = 0, [string]$Priority = 'Fluidez', [string]$GpuVendor = '', $Previous, [double]$BestUnpaced = 0)
    $new = [int]$Proposal.New
    $unfit = Get-JuicerUnfitRun $Result
    if ($unfit) { return @{ Action = 'Repetir'; Fps = $new; Why = $unfit } }
    $c = Get-JuicerPacerCalibration $Result $new $Max $Use $VrrMin $Rates $Hz $Priority $GpuVendor $BestUnpaced
    if ($c.Action -eq 'NoActua') { return @{ Action = 'Repetir'; Fps = $new; Why = ('El juego iba a {0:N0} FPS, por encima de los {1}: el frame pacer no estaba actuando, así que no se puede verificar.' -f $Result.AvgFps, $new) } }
    $scene = Get-JuicerCalibrationSceneProblem $Result $new $Previous
    if ($scene) { return @{ Action = 'Repetir'; Fps = $new; Why = $scene } }
    # Under the new cap, and not because of the PC: going back would change nothing.
    if ($c.Action -eq 'Reflex') { return @{ Action = 'Confirmado'; Fps = $new; Why = $c.Why; HeldAt = [int]$c.Suggest } }
    if ($c.Action -eq 'Juego') { return @{ Action = 'Repetir'; Fps = $new; Why = ('No se puede comprobar: el juego se queda en {0:N0} FPS por el límite de {1} FPS que tiene en sus propios ajustes. Ponlo en ilimitado en el juego y verifica otra vez.' -f $Result.AvgFps, $c.Suggest) } }
    if ($Proposal.Action -eq 'Subir') {
        $agree = [Math]::Abs($Result.AvgFps - $new) -le 0.03 * $new
        if ($c.Action -eq 'Bajar' -or $c.Misses -or -not $agree) {
            # It held part of the way: stop there, if that is still above where it was (and it is a rate it held, not the floor).
            if ($c.Action -eq 'Bajar' -and -not $c.Short -and [int]$c.Fps -ge [int]$Proposal.Old + 3) {
                return @{ Action = 'Bajar'; Fps = [int]$c.Fps; Why = ('Con {0} FPS no se sostiene del todo (media {1:N0} FPS); {2} FPS sí, y siguen siendo más que los {3} de antes.' -f $new, $Result.AvgFps, $c.Fps, $Proposal.Old) }
            }
            return @{ Action = 'Revertir'; Fps = [int]$Proposal.Old; Why = ('No se confirma la subida: a {0} FPS la media fue de {1:N0} FPS (tiene que quedar a menos de un 3 %) y el ritmo no se sostiene. Se vuelve a los {2} FPS de antes.' -f $new, $Result.AvgFps, $Proposal.Old) }
        }
        return @{ Action = 'Confirmado'; Fps = $new; Why = ('Confirmado: a {0} FPS la media fue de {1:N0} FPS y el ritmo se sostiene.' -f $new, $Result.AvgFps) }
    }
    if ($c.Action -eq 'Bajar' -or $c.Misses) {
        $noise = Get-JuicerMeasureNoise $Result
        if ($noise) { return @{ Action = 'Repetir'; Fps = $new; Why = "Repite la medida: $noise." } }
        if ($c.Action -eq 'NoLlega') { return @{ Action = 'NoLlega'; Fps = $new; Title = "No sostiene $new FPS, y más abajo no conviene: baja la calidad gráfica"; Why = $c.Why } }
        if ($c.Action -ne 'Bajar') { return @{ Action = 'Repetir'; Fps = $new; Title = "No sostiene $new FPS"; Why = $c.Why } }
        # Held with a queue, or down to the lowest there is: its own words, which say neither that it was late nor that it will do.
        if ($c.Short -or -not $c.Misses) { return @{ Action = 'Bajar'; Fps = [int]$c.Fps; Why = $c.Why } }
        return @{ Action = 'Bajar'; Fps = [int]$c.Fps; Why = ('Aún no llega: con {0} FPS el 5 % de los fotogramas sigue tarde (el 5 % más lento va a {1:N0} FPS). {2}' -f $new, $Result.Fps95, $c.Why) }
    }
    # A rate worked out from a run without a limit can come out short.
    $more = if ($Proposal.Estimated -and $c.Action -eq 'Subir') { ' Y aún le sobra: «Calibrar» puede subirlo.' } else { '' }
    @{ Action = 'Confirmado'; Fps = $new; Why = (('Confirmado: a {0} FPS la media fue de {1:N0} FPS y {2}.' -f $new, $Result.AvgFps, $(if ($Result.LimiterWait) { 'el ritmo se sostiene' } else { 'el 5 % más lento no se sale del ritmo' })) + $more) }
}

# Measures the game at the cap just applied (the game must have started with it: a profile
# is not changed under an open game), 45 s by default, and acts on the decision: a raise that
# does not hold goes back by itself; one that still misses comes back as a new proposal
# (NextProposal) to confirm like the first. The proposal is the one just applied or, any other day, what
# Get-JuicerPendingVerify gives. WaitKey as in Invoke-JuicerPacerCalibration. OnWrite is called once, right before the rate or
# its calibration are changed, and only when they are going to be: until then this only measures, and can be
# stopped at any time. Returns @{ Findings; Decision; NextProposal }.
function Invoke-JuicerPacerVerify {
    param([Parameter(Mandatory)][hashtable]$Proposal, [int]$Seconds = 45, [int]$Delay = 10, [scriptblock]$OnStatus, [hashtable]$Monitor, [switch]$NoFrameGenWarning, [switch]$WaitKey, [scriptblock]$OnWrite)
    $exe = ConvertTo-JuicerExeName $Proposal.Exe
    if (-not $Monitor) { $Monitor = Get-JuicerPrimaryMonitor }
    if (-not $Monitor) { throw 'No se pudo leer la pantalla.' }
    $area = "Frame pacer: $exe"
    $live = @(Get-JuicerFpsLimits | Where-Object { $_.Exe -eq $exe -and $_.Fps })
    if ($live.Count -eq 0 -or [int]$live[0].Fps -ne [int]$Proposal.New) {
        $have = if ($live.Count -gt 0) { "tiene $([int]$live[0].Fps) FPS" } else { 'no tiene ritmo puesto' }
        $d = @{ Action = 'Repetir'; Fps = [int]$Proposal.New; Why = "El juego $have y no los $($Proposal.New) FPS de la calibración: si estaba abierto, ciérralo y ábrelo para que arranque con el ritmo nuevo (el perfil no se cambia con el juego en marcha), y verifica entonces." }
        return @{ Findings = @(New-JuicerFinding $area 'Medio' 'No se puede verificar todavía' $d.Why); Decision = $d; NextProposal = $null }
    }
    $hz = [int]$Monitor.Display.Hz
    $sig = Get-JuicerLimitSignature $Monitor
    $prior = Get-JuicerUsableFrameResult $exe $sig $hz
    $started = Get-Date
    $out = @(Invoke-JuicerFrameCapture -Seconds $Seconds -Delay $Delay -Process $exe -OnStatus $OnStatus -NoFrameGenWarning:$NoFrameGenWarning -WaitKey:$WaitKey)
    $result = Get-JuicerPreviousFrameResult $exe
    if (-not $result -or [datetime]$result.Date -lt $started.AddSeconds(-5)) {
        return @{ Findings = $out; Decision = @{ Action = 'Repetir'; Fps = [int]$Proposal.New; Why = 'No se midió ningún juego.' }; NextProposal = $null }
    }
    $use = Resolve-JuicerMonitorUse $Monitor
    $vrrMin = if ($Monitor.Vrr) { [int]$Monitor.Vrr.Min } else { 0 }
    $vrrMax = Get-JuicerVrrTop $Monitor
    $max = (Get-JuicerFpsCap $hz $use $null $vrrMin @() 0 $vrrMax).Fps
    $d = Get-JuicerPacerVerifyDecision $result $Proposal $max $use $vrrMin @($Monitor.Display.RefreshRates | Where-Object { $_ }) $hz (Get-JuicerPacerPriority $exe) (Get-JuicerMainGpuVendor) $prior (Get-JuicerBestUnpacedFps $exe $sig $hz)
    $next = $null
    if ($OnWrite -and $d.Action -in 'Confirmado', 'Revertir') { [void](& $OnWrite) }
    switch ($d.Action) {
        'Confirmado' {
            $lock = Enter-JuicerLock 'frame-pacer'
            try {
                $state = Read-JuicerPacer
                $e = Get-JuicerCalibrationEntry $state $exe $sig
                if ($e) {
                    $e.Verified = (Get-Date).ToString('s')
                    # Nothing to go back to any more.
                    foreach ($k in $script:CalibrationPendingFields) { $e.Remove($k) }
                    Save-JuicerPacer $state
                }
            } catch {
                throw
            } finally {
                Exit-JuicerLock $lock
            }
            $out += New-JuicerFinding $area 'Ok' $(if ($d.HeldAt) { "Lo limita Reflex a $($d.HeldAt) FPS, no tu PC: el ritmo se queda en $($Proposal.New)" } else { 'Verificado a {0} FPS' -f $Proposal.New }) $d.Why
        }
        'Bajar' {
            $next = @{ Exe = $exe; Old = [int]$Proposal.New; New = [int]$d.Fps; Action = 'Bajar'; Why = [string]$d.Why; Signature = $sig; Fingerprint = $Proposal.Fingerprint; Previous = $Proposal.Previous; PreviousManual = $Proposal.PreviousManual }
            $f = New-JuicerFinding $area 'Medio' ('Propuesta: de {0} a {1} FPS' -f $Proposal.New, $d.Fps) "$($d.Why) Todavía no se ha cambiado nada: confirma para aplicarlo."
            $f.Proposal = $next
            $out += $f
        }
        'Revertir' {
            $back = Restore-JuicerPacerCalibration $Proposal $Monitor
            if ($back.Outcome -in 'Aplicado', 'YaEstaba', 'Pendiente') {
                # Verified with the game open, so it usually waits for it to close.
                $out += New-JuicerFinding $area 'Medio' ('Subida no confirmada: se vuelve a {0} FPS{1}' -f $Proposal.Old, $(if ($back.Outcome -eq 'Pendiente') { ' al cerrar el juego' } else { '' })) $d.Why
            } else {
                $out += New-JuicerFinding $area 'Alto' ('Subida no confirmada, y no se pudo volver a {0} FPS' -f $Proposal.Old) "$($d.Why) $($back.Message)"
            }
        }
        default {
            $out += New-JuicerFinding $area 'Medio' $(if ($d.Title) { $d.Title } else { 'Verificación sin resultado: repite la medida' }) $d.Why
        }
    }
    Write-JuicerLog "Verificación de ${exe}: $($d.Action) ($($Proposal.Old) -> $($Proposal.New))"
    @{ Findings = $out; Decision = $d; NextProposal = $next }
}

# Whether a game's calibration is what is in force now: Activa (this
# monitor, used this way, and no rate chosen by hand over it), Manual (a rate
# the person chose wins), OtroMonitor (made for another monitor, refresh rate
# or mode, so it is not used) or '' (no calibration, or no screen to compare
# with). Only an Activa one is worth showing its age.
function Get-JuicerCalibrationState {
    param([string]$Exe, [hashtable]$Calibration, [hashtable]$Monitor, [hashtable]$Pacer)
    if ($Calibration -isnot [hashtable] -or [int]$Calibration.Fps -le 0) { return '' }
    if (-not $Pacer) { $Pacer = Read-JuicerPacer }
    $key = ConvertTo-JuicerExeName $Exe
    $g = $Pacer.Games[$key]
    if ($g -is [hashtable] -and [int]$g.Fps -gt 0) { return 'Manual' }
    if (-not $Monitor -or -not $Monitor.Display) { return '' }
    if ([string]$Calibration.Signature -ne (Get-JuicerLimitSignature $Monitor)) { return 'OtroMonitor' }
    $latency = $g -is [hashtable] -and [string]$g.Priority -eq 'Latencia'
    if ((Resolve-JuicerMonitorUse $Monitor) -eq 'Estrobo' -and -not $latency) { return 'OtroMonitor' }
    'Activa'
}

# How old a calibration is, in words: «calibrado hace 12 días a 141 FPS», and after 30 days
# a hint that it may no longer hold (a patch, other settings). Changes, what the PC runs
# now that it did not when it was calibrated (Get-JuicerCalibrationChanges: the driver, the
# game's build, the graphics card, Windows), also asks for a new one, whatever its age.
# Null when there is no date to count from. -Now only for the tests.
function Get-JuicerCalibrationAge {
    param([string]$Date, [int]$Fps, [datetime]$Now = (Get-Date), [string[]]$Changes = @())
    if (-not $Date -or $Fps -le 0) { return $null }
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParse($Date, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when)) { return $null }
    $days = [Math]::Max(0, [int][Math]::Floor(($Now - $when).TotalDays))
    $ago = if ($days -eq 0) { 'hoy' } elseif ($days -eq 1) { 'hace 1 día' } else { "hace $days días" }
    $changes = @($Changes | Where-Object { $_ })
    $stale = $days -ge 30 -or $changes.Count -gt 0
    # After a new driver or a patch the game makes its shaders again, and the first run would come out worse than it is.
    $again = if (@($changes | Where-Object { $_ -in $script:ShaderChangeNames }).Count -gt 0) { 'juega una partida y vuelve a calibrar' } else { 'vuelve a calibrar' }
    $a = @{
        Days = $days; Stale = $stale; Changes = $changes
        Text = "calibrado $ago a $Fps FPS"
        Hint = $(if ($changes.Count -gt 0) { 'ha cambiado ' + ($changes -join ', ') + " desde que se calibró: $again" } elseif ($stale) { 'puede haber cambiado (parche, ajustes): vuelve a calibrar' } else { '' })
    }
    # The same, as a sentence for the game page.
    $a.Sentence = $a.Text.Substring(0, 1).ToUpperInvariant() + $a.Text.Substring(1) + '.' + $(if ($stale) { ' ' + $a.Hint.Substring(0, 1).ToUpperInvariant() + $a.Hint.Substring(1) + '.' } else { '' })
    $a
}

# Forgets what calibrating found, for one game or all.
function Clear-JuicerPacerCalibration {
    param([string]$Exe)
    $lock = Enter-JuicerLock 'frame-pacer'
    try {
        $state = Read-JuicerPacer
        if ($Exe) { $state.Calibrated.Remove((ConvertTo-JuicerExeName $Exe)) } else { $state.Calibrated = @{} }
        Save-JuicerPacer $state
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# --- Two limiters at once -----------------------------------------------------

# Whatever else limits frames and would fight the frame pacer, what the
# engine in use cannot do with this monitor, and what the setup says about the
# rates in force. State comes from the backend (RTSS's Global profile and
# games, NVIDIA's global limit); Limits, from Get-JuicerFpsLimits; GpuVendor
# is the main card's (NVIDIA, AMD…) and Monitors every active display.
function Get-JuicerPacerConflicts {
    param([hashtable]$State, [string]$Backend, [object[]]$Limits = @(), [hashtable]$Monitor, [string]$GpuVendor = '', [object[]]$Monitors = @())
    $out = @()
    if ($State) { $out += @(Get-JuicerPacerStateConflicts $State $Backend $Limits $Monitor) }
    $out += @(Get-JuicerPacerAdvice $Limits $Monitor $GpuVendor $Monitors)
    $out
}

# What the engine's own state says: other limiters, RivaTuner not open, G-SYNC
# off in the driver, the shader cache, and strobing with a driver that only
# takes whole numbers.
function Get-JuicerPacerStateConflicts {
    param([hashtable]$State, [string]$Backend, [object[]]$Limits = @(), [hashtable]$Monitor)
    $out = @()
    $area = 'Frame pacer'
    if (-not $State) { return $out }
    $mine = @($Limits | ForEach-Object { $_.Exe })
    if ($Backend -eq 'rtss' -and $State.RtssInstalled -and -not $State.RtssRunning -and $mine.Count -gt 0) {
        $out += New-JuicerFinding $area 'Alto' 'RivaTuner no está abierto: el frame pacer no actúa' 'RivaTuner aplica el ritmo sólo mientras está abierto. Ábrelo y, en su ventana, deja activado «Start with Windows».'
    }
    # A pace RivaTuner already had in a game that turns out to have an anti-cheat: said, never taken away on its own.
    $risky = @(foreach ($l in @($Limits | Where-Object { $_.Backend -eq 'rtss' -and $_.Fps })) {
            $ac = Get-JuicerGameAntiCheat '' ([string]$l.Exe)
            if ($ac) { "$($l.Exe) ($ac)" }
        })
    if ($risky.Count -gt 0) {
        $out += New-JuicerFinding $area 'Alto' ('RivaTuner marca el ritmo de un juego con antitrampas: ' + ($risky -join ', ')) 'Para marcarlo se inyecta en el juego, y un antitrampas puede tomarlo por un truco: cerrarlo, expulsarte o sancionarte. Quítale el frame pacer y usa el límite de FPS del propio juego.'
    }
    if ($State.RtssGlobal -gt 0 -and ($Backend -eq 'nvidia' -or $State.RtssRunning)) {
        $out += New-JuicerFinding $area 'Medio' ('RivaTuner tiene un límite global de {0:N0} FPS' -f $State.RtssGlobal) $(if ($Backend -eq 'nvidia') { 'Se suma al del driver en todos los juegos: dos limitadores con cifras distintas dan un ritmo irregular. En RivaTuner, perfil «Global», deja «Framerate limit» en 0 y que el frame pacer marque el ritmo por juego.' } else { 'Cada juego sin perfil propio lo hereda. Si no lo pusiste a propósito, déjalo en 0 en el perfil «Global» de RivaTuner.' })
    }
    if ($Backend -eq 'nvidia') {
        $double = @($mine | Where-Object { $State.RtssGames.ContainsKey($_) })
        if ($double.Count -gt 0) {
            $out += New-JuicerFinding $area 'Medio' ('Con dos limitadores a la vez: ' + ($double -join ', ')) 'Tienen el ritmo del driver y además un límite en su perfil de RivaTuner. Quita el de RivaTuner (su perfil, «Framerate limit» a 0) o pasa el frame pacer a RivaTuner.'
        }
    }
    if ($Backend -eq 'nvidia' -and $State.NvGlobal -gt 0) {
        $low = @($Limits | Where-Object { $_.Fps -and $_.Fps -gt $State.NvGlobal })
        $out += New-JuicerFinding $area $(if ($low.Count -gt 0) { 'Medio' } else { 'Bajo' }) ('El panel de NVIDIA tiene un límite global de {0} FPS' -f $State.NvGlobal) ('Los juegos del frame pacer usan el suyo; el resto, ese. Si no lo pusiste a propósito, quítalo en Administrar la configuración 3D > Configuración global > Velocidad máxima de fotogramas.')
    }
    # G-SYNC as NVIDIA's panel has it, when the monitor is used with VRR.
    if ($Monitor -and (Resolve-JuicerMonitorUse $Monitor) -in 'VRR', 'EstroboSync') {
        # Off for one game alone, by the person (what NVIDIA itself gives a game is there for a reason).
        # With it off for all of them, that is said instead.
        if ($State.NvVrrMode -ne 0) {
            foreach ($l in @($Limits | Where-Object { $_.Fps })) {
                if ((Get-JuicerGameVrrOff ([string]$l.Exe)) -ne 'Usuario') { continue }
                $tip = Find-JuicerGameTip ([string]$l.Exe)
                $out += New-JuicerFinding $area 'Bajo' ('{0}: G-SYNC está apagado sólo para este juego' -f $(if ($tip) { $tip.Name } else { [string]$l.Exe })) "En él la pantalla va a frecuencia fija, y forzar la sincronización vertical repetiría fotogramas: al ponerle el ritmo, Win Juicer la deja como la tenga el juego. Si no lo hiciste a propósito, panel de control de NVIDIA > Administrar la configuración 3D > Configuración de programa > este juego > «Tecnología del monitor».$script:NvPanelNote Si lo cambias, vuelve a ponerle el frame pacer."
            }
        }
        if ($State.NvVrrMode -eq 0) {
            $out += New-JuicerFinding $area 'Medio' 'G-SYNC está desactivado en el panel de NVIDIA' ('Usas el monitor con frecuencia variable, pero el driver la tiene apagada: sin ella, el ritmo por debajo de los Hz da tirones de VSync. Panel de control de NVIDIA > Configurar G-SYNC > Activar G-SYNC, G-SYNC Compatible.' + ' ' + (Get-JuicerVrrCheckText 'NVIDIA'))
        } elseif ($State.NvVrrMode -eq 1) {
            $out += New-JuicerFinding $area 'Bajo' 'G-SYNC sólo en pantalla completa' ('Los juegos en «ventana sin bordes» se quedan sin frecuencia variable. Panel de control de NVIDIA > Configurar G-SYNC > «Activar para el modo ventana y pantalla completa». Si ves parpadeos en algún programa de escritorio, se le quita en su perfil. ' + (Get-JuicerVrrCheckText 'NVIDIA'))
        }
    }
    # Stutter no pace can fix: shaders compiled again every time.
    if ($State.NvShaderCache -eq 0) {
        $out += New-JuicerFinding $area 'Alto' 'La caché de sombreadores de NVIDIA está desactivada' 'Cada vez que juegas, el juego vuelve a compilar sus sombreadores y eso da tirones que ningún ritmo arregla. Suele ser cosa de otro «optimizador». Panel de control de NVIDIA > Administrar la configuración 3D > Tamaño de la caché del sombreador: «Predeterminado del controlador».'
    } elseif ($State.NvShaderCacheMb -gt 0 -and $State.NvShaderCacheMb -lt 4096) {
        $out += New-JuicerFinding $area 'Medio' ('Caché de sombreadores de NVIDIA de sólo {0} MB' -f $State.NvShaderCacheMb) 'Los juegos actuales llenan varios GB: con tan poca, se borran sombreadores y se vuelven a compilar en mitad de la partida (tirones). Panel de control de NVIDIA > Administrar la configuración 3D > Tamaño de la caché del sombreador: «Predeterminado del controlador» o 10 GB.'
    }
    if ($Monitor -and (Resolve-JuicerMonitorUse $Monitor) -eq 'Estrobo') {
        $hz = [int]$Monitor.Display.Hz
        $exact = [double]$Monitor.Display.ExactHz
        if ($Backend -eq 'nvidia' -and $exact -gt 0 -and $exact -lt $hz - 0.004) {
            $tail = if ($State.RtssInstalled) { 'Tienes RivaTuner: elige «RivaTuner» como motor del frame pacer y el ritmo irá a {0:N2} FPS, justo por debajo.' -f ($exact - 0.01) } else { 'RivaTuner admite décimas: instálalo (es gratis), elígelo como motor del frame pacer y el ritmo irá justo por debajo, a {0:N2} FPS.' -f ($exact - 0.01) }
            $out += New-JuicerFinding $area 'Medio' ('Tu pantalla va a {0:N3} Hz, y el driver de NVIDIA sólo limita en enteros' -f $exact) ("Con estrobo y sincronización vertical, $hz FPS es un pelo más rápido que la pantalla: la cola de la sincronización vertical se llena y vuelve un fotograma de latencia (unos {0:N1} ms). $tail" -f (1000 / $exact))
        } elseif ($Backend -eq 'rtss' -and $exact -gt 0) {
            $out += New-JuicerFinding $area 'Ok' ('Ritmo al Hz exacto: {0:N2} FPS para una pantalla a {1:N3} Hz' -f ($exact - 0.01), $exact) 'Justo por debajo del refresco real: con la sincronización vertical activada, un fotograma por destello y sin la cola que añade latencia («low-lag VSync»).'
        }
    }
    $out
}

# What the rates and the setup say, without the engine's state: rates left
# behind by a change of refresh, the AMD limiters, several monitors, a G-SYNC
# monitor Windows cannot tell from a fixed one.
function Get-JuicerPacerAdvice {
    param([object[]]$Limits = @(), [hashtable]$Monitor, [string]$GpuVendor = '', [object[]]$Monitors = @())
    $out = @()
    $area = 'Frame pacer'
    # Caps that no longer are what Recalcular would set: the refresh rate or
    # the monitor mode changed (or Win Juicer got a new way to work the rate
    # out) and the sign-in upkeep only recalculates when it is on. A rate
    # chosen by hand stays, a game waiting for its close is left to that, and
    # a game NVIDIA caps lower in its own profile is not a stale rate. Nor is
    # one a couple of FPS off what a measurement on this same screen gives: that
    # is how one run differs from the next (with strobing it would be judder).
    if ($Monitor -and $Monitor.Display -and @($Limits).Count -gt 0) {
        $pacer = Read-JuicerPacer
        $stale = @()
        $sig = Get-JuicerLimitSignature $Monitor
        $here = @()
        if ((Resolve-JuicerMonitorUse $Monitor) -ne 'Estrobo') {
            $here = @(Read-JuicerFrameHistory | Where-Object { $sig -and [string]$_.Signature -eq $sig } | ForEach-Object { [string]$_.Application })
        }
        foreach ($l in @($Limits)) {
            if (-not $l.Fps -or $pacer.Pending.ContainsKey([string]$l.Exe)) { continue }
            $g = $pacer.Games[[string]$l.Exe]
            if ($g -is [hashtable] -and [int]$g.Fps -gt 0) { continue }
            try {
                $rec = Get-JuicerRecommendedFps ([string]$l.Exe) $Monitor
                if (-not $rec -or [int]$rec.Fps -eq [int]$l.Fps) { continue }
                if ($here -contains [string]$l.Exe -and [Math]::Abs([int]$rec.Fps - [int]$l.Fps) -le 0.02 * [int]$l.Fps) { continue }
                $frl = & (Get-JuicerBackend).NvRead ([string]$l.Exe) ([uint32]0x10835002)
                if ($frl -and $null -ne $frl.Predefined -and [int]$frl.Predefined -gt 0 -and [int]$frl.Predefined -le [int]$l.Fps) { continue }
                $stale += @{ Exe = [string]$l.Exe; Now = [int]$l.Fps; Rec = [int]$rec.Fps }
            } catch {
                Write-JuicerLog "Sin ritmo recomendado para $($l.Exe): $_"
            }
        }
        if ($stale.Count -gt 0) {
            $hz = [int]$Monitor.Display.Hz
            $pairs = @($stale | ForEach-Object { "$($_.Now)>$($_.Rec)" } | Select-Object -Unique)
            $names = ($stale | Select-Object -First 5 | ForEach-Object { $_.Exe }) -join ', '
            if ($stale.Count -gt 5) { $names += " y $($stale.Count - 5) más" }
            $text = if ($pairs.Count -eq 1) {
                "tus juegos tienen $($stale[0].Now) FPS y para tus $hz Hz serían $($stale[0].Rec)"
            } else {
                'tus juegos tienen ritmos distintos de los que tocan para tus {0} Hz ({1})' -f $hz, (($stale | Select-Object -First 5 | ForEach-Object { '{0}: {1}, ahora serían {2}' -f $_.Exe, $_.Now, $_.Rec }) -join '; ')
            }
            $out += New-JuicerFinding $area 'Medio' ('Hay {0} con un ritmo que ya no es el recomendado' -f $(if ($stale.Count -eq 1) { '1 juego' } else { "$($stale.Count) juegos" })) ("$($text.Substring(0, 1).ToUpperInvariant())$($text.Substring(1)): pulsa «Recalcular los ritmos» (en la consola, R en este menú). Sale así cuando cambia tu monitor, su modo o los Hz, o Win Juicer calcula el ritmo de otra manera; el mantenimiento al iniciar sesión sólo lo recalcula si lo tienes activado. Afecta a: $names. Los ritmos que elegiste tú no se tocan.")
        }
    }
    if ($GpuVendor -eq 'AMD') {
        $out += New-JuicerFinding $area 'Info' 'AMD: Radeon Chill y Frame Rate Target Control' 'Si en AMD Software tienes Radeon Chill o Frame Rate Target Control (global o para el juego), manda el más bajo de los límites; Chill además baja los FPS por sí solo cuando no te mueves. Si un juego no llega al ritmo de Win Juicer y la gráfica va sobrada, es lo primero que hay que mirar.'
    }
    # Several screens: the pace is worked out for the main one.
    $active = @($Monitors | Where-Object { $_ -and $_.Display })
    if ($active.Count -gt 1) {
        $main = if ($Monitor) { $Monitor } else { $active[0] }
        $differs = @($active | Where-Object { $_ -ne $main -and ([int]$_.Display.Hz -ne [int]$main.Display.Hz -or [bool]$_.Vrr -ne [bool]$main.Vrr) })
        if ($differs.Count -gt 0) {
            $mainText = '{0} Hz{1}' -f [int]$main.Display.Hz, $(if ($main.Vrr) { ' con VRR' } else { ' sin VRR' })
            $others = ($differs | ForEach-Object { '{0} Hz{1}' -f [int]$_.Display.Hz, $(if ($_.Vrr) { ' con VRR' } else { ' sin VRR' }) }) -join ' y '
            $out += New-JuicerFinding $area 'Info' 'Tienes pantallas con distintos Hz o VRR' "Calculado para tu pantalla principal ($mainText); la otra va a $others. Si juegas en otra, cámbiala a principal (Configuración > Sistema > Pantalla > «Convertir en pantalla principal») o ajusta el modo del monitor aquí, y recalcula los ritmos."
        }
    }
    # Windows cannot tell a G-SYNC module monitor from a fixed one: it has no
    # FreeSync or HDMI VRR block in its EDID.
    if ($GpuVendor -eq 'NVIDIA' -and $Monitor -and -not $Monitor.Vrr) {
        $mode = if ($Monitor.Mode) { [string]$Monitor.Mode } else { Get-JuicerMonitorMode $Monitor }
        if ($mode -eq 'Automatico' -and (Resolve-JuicerMonitorUse $Monitor) -eq 'Fijo') {
            $out += New-JuicerFinding $area 'Info' 'Tu monitor sale como de frecuencia fija' 'Si tu monitor es G-SYNC (con módulo), Windows no lo distingue de uno fijo: elige «Frecuencia variable» en el modo del monitor y el ritmo irá justo debajo de los Hz, con la V-Sync que G-SYNC necesita.'
        }
    }
    $out
}

# The conflicts on this PC, now.
function Get-JuicerPacerConflictsHere {
    $state = $null
    try { $state = & (Get-JuicerBackend).PacerState } catch { Write-JuicerLog "Sin estado del frame pacer: $_" }
    $m = $null
    try { $m = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
    $all = @()
    try { $all = @(Get-JuicerMonitors) } catch { Write-JuicerLog "Sin monitores: $_" }
    Get-JuicerPacerConflicts $state (Get-JuicerFpsBackend) @(Get-JuicerFpsLimits) $m (Get-JuicerMainGpuVendor) $all
}

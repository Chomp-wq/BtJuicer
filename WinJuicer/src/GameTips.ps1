# What to set inside each game, for this graphics card, this monitor and how
# it is used, and what the last measurement of that game said limits it.
# Win Juicer cannot change a game's own options, so these are the steps;
# they complete what it sets from outside (the FPS cap, the NVIDIA profile).
#
# The table only states what is known for sure of each game: whether it has
# NVIDIA Reflex (NoReflex: it is known not to; neither: look for it in the game)
# or AMD Anti-Lag 2, whether it is played competitively, and
# the odd fact that changes the advice
# (Elden Ring is capped at 60 FPS by the game itself). Bench says where the game keeps its
# own performance test, only for those known to have one. The rest comes from
# the hardware and applies to any game.

$script:GameTips = @(
    @{ P = '^cs2\.exe$'; Competitive = $true; Name = 'Counter-Strike 2'; Reflex = $true; AntiLag2 = $true }
    @{ P = '^valorant-win64-shipping\.exe$'; Competitive = $true; Name = 'VALORANT'; Reflex = $true; AntiLag2 = $true }
    @{ P = '^dota2\.exe$'; Competitive = $true; Name = 'Dota 2'; Reflex = $true; AntiLag2 = $true }
    @{ P = '^fortniteclient-win64-shipping'; Competitive = $true; Name = 'Fortnite'; Reflex = $true; Notes = 'Con un procesador o una gráfica modestos, el modo de renderizado «Rendimiento» da muchos más FPS a cambio de calidad; con hardware actual, DirectX 12.' }
    @{ P = '^r5apex(_dx12)?\.exe$'; Competitive = $true; Name = 'Apex Legends'; Reflex = $true }
    @{ P = '^overwatch\.exe$'; Competitive = $true; Name = 'Overwatch 2'; Reflex = $true }
    # The names $script:AntiCheatExes (Safety.ps1) knows, and vanguard.exe.
    @{ P = '^(cod\d*(-cod)?|modernwarfare\d*|blackopscoldwar|blackops\d|warzone|vanguard)\.exe$'; Competitive = $true; Name = 'Call of Duty'; Reflex = $true }
    @{ P = '^rainbowsix(_vulkan|_dx12)?(_be)?\.exe$'; Competitive = $true; Name = 'Rainbow Six Siege'; Reflex = $true }
    @{ P = '^marvel-win64-shipping\.exe$'; Competitive = $true; Name = 'Marvel Rivals'; Reflex = $true; Bench = 'en sus ajustes de pantalla'; Notes = 'Después de una actualización, deja el juego unos minutos en el menú antes de la primera partida: prepara sus sombreadores en segundo plano y, según sus notas de versión, entrar antes puede dar tirones.' }
    @{ P = '^discovery\.exe$'; Competitive = $true; Name = 'THE FINALS'; Reflex = $true }
    @{ P = '^tslgame\.exe$'; Competitive = $true; Name = 'PUBG: BATTLEGROUNDS' }
    @{ P = '^cyberpunk2077\.exe$'; Name = 'Cyberpunk 2077'; Reflex = $true; Bench = 'en sus ajustes gráficos' }
    @{ P = '^ghostoftsushima\.exe$'; Name = 'Ghost of Tsushima'; Reflex = $true; AntiLag2 = $true }
    @{ P = '^eldenring\.exe$'; Name = 'Elden Ring'; Cap60 = $true; Notes = 'El propio juego no pasa de 60 FPS: con una pantalla de más Hz, la frecuencia variable es lo que evita los tirones.' }
    @{ P = '^league of legends\.exe$'; Competitive = $true; Name = 'League of Legends'; NoReflex = $true; Notes = 'No tiene Reflex: su limitador de FPS propio, si lo usas, a la misma cifra que el frame pacer de Win Juicer.' }
    @{ P = '^rocketleague\.exe$'; Competitive = $true; Name = 'Rocket League' }
)

# Competitive games: where the frame pacer is best set for latency.
function Test-JuicerCompetitiveGame {
    param([string]$ExeName)
    $t = Find-JuicerGameTip $ExeName
    [bool]($t -and $t.Competitive)
}

function Find-JuicerGameTip {
    param([string]$ExeName)
    foreach ($t in $script:GameTips) { if ($ExeName -match $t.P) { return $t } }
    $null
}

# For a game with its own performance test, the only scene that is the same every time: what to
# measure with it, and what it does not tell. '' for the rest. Short, only the first half, in one line.
function Get-JuicerBenchNote {
    param([string]$ExeName, [switch]$Short)
    $t = Find-JuicerGameTip $ExeName
    if (-not $t -or -not $t.Bench) { return '' }
    if ($Short) { return "La prueba de rendimiento del propio juego ($($t.Bench)) repite siempre la misma escena." }
    "Para que las medidas se puedan comparar, usa siempre la prueba de rendimiento del propio juego ($($t.Bench)): repite la misma escena. Una partida real puede ser más exigente que la prueba."
}

# Unreal games keep the options the player chose in
# %LOCALAPPDATA%\<Project>\Saved\Config\Windows\GameUserSettings.ini (Windows,
# WindowsNoEditor or WinGDK, by build), and the project is the .exe's prefix:
# Marvel-Win64-Shipping.exe is «Marvel». The game's own FPS limit and VSync are
# there, and a limit lower than Win Juicer's wins. Read only; null if the
# game is not Unreal's or the file (or its FrameRateLimit) is not there.
# Returns @{ Project; Path; Limit (0 is unlimited); VSync (or $null) }.
function Get-JuicerUnrealLimit {
    param([string]$ExeName, [string]$LocalAppData = $env:LOCALAPPDATA)
    if (-not $LocalAppData -or -not (Test-Path -LiteralPath $LocalAppData -PathType Container)) { return $null }
    $leaf = Split-Path -Leaf ([string]$ExeName)
    if ($leaf -notmatch '^(?<p>.+)-(Win64|WinGDK)-Shipping\.exe$') { return $null }
    $project = $Matches['p']
    # By name without caring about case: the file system on Windows does not, and the .exe name may have been lowercased.
    $dir = @(Get-ChildItem -LiteralPath $LocalAppData -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $project }) | Select-Object -First 1
    if (-not $dir) { return $null }
    foreach ($variant in 'Windows', 'WindowsNoEditor', 'WinGDK') {
        $path = Join-Path (Join-Path (Join-Path (Join-Path $dir.FullName 'Saved') 'Config') $variant) 'GameUserSettings.ini'
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        try { $lines = [IO.File]::ReadAllLines($path) } catch { Write-Verbose "Sin leer ${path}: $_"; continue }
        $limit = $null
        $vsync = $null
        foreach ($l in $lines) {
            if ($null -eq $limit -and $l -match '^\s*FrameRateLimit\s*=\s*(?<v>-?[0-9]+(?:\.[0-9]+)?)') { $limit = [double]::Parse($Matches['v'], [Globalization.CultureInfo]::InvariantCulture) }
            if ($null -eq $vsync -and $l -match '^\s*bUseVSync\s*=\s*(?<v>True|False)\s*$') { $vsync = $Matches['v'] -eq 'True' }
        }
        if ($null -ne $limit) { return @{ Project = $project; Path = $path; Limit = [Math]::Max(0.0, $limit); VSync = $vsync } }
    }
    $null
}

# Added where NVIDIA's panel is named: GeForce drivers stopped bringing it in 2026, and its settings went to the NVIDIA App.
$script:NvPanelNote = ' (Si tu driver ya no trae ese panel, búscalo en la NVIDIA App.)'

# How to see for oneself that variable refresh is acting, which no measurement can tell for sure: NVIDIA has an
# indicator for it, and with the others it is the monitor that shows it. '' with no card known. Win Juicer does not turn the
# indicator on: it is one click, and it would stay on the screen.
function Get-JuicerVrrCheckText {
    param([string]$GpuVendor)
    if (-not $GpuVendor) { return '' }
    if ($GpuVendor -eq 'NVIDIA') { return "Para salir de dudas: panel de control de NVIDIA > menú «Pantalla» (arriba) > «Mostrar el indicador para compatibilidad G-SYNC» (el nombre cambia un poco según el monitor). Abre el juego: si aparece el indicador, está actuando. Después, desmárcalo.$script:NvPanelNote" }
    'Para salir de dudas: muchos monitores enseñan los Hz del momento en su propio menú; si cambian con los FPS del juego, está actuando.'
}

# Use is how the monitor is used (VRR, Estrobo, EstroboSync, Fijo);
# Measured, the last measurement of this game (GpuBound, AvgFps, Low1); Tech,
# what its folder shows it can do (Find-JuicerGameTech); UnrealLimit, the
# game's own limit (Get-JuicerUnrealLimit); WjFps, the cap Win Juicer has set
# or would set for it; VSyncBy, who forces vertical sync (Get-JuicerVsyncSource;
# empty, by the card); Build, Windows' (0, not known).
function Get-JuicerGameTips {
    param([Parameter(Mandatory)][string]$ExeName, [string]$Title = '', [string]$GpuVendor = '', [string]$Use = 'Fijo', [hashtable]$Measured, [int]$Hz, [hashtable]$Tech, [hashtable]$UnrealLimit, [int]$WjFps = 0, [string]$VSyncBy = '', [int]$Build = 0)
    if (-not $VSyncBy) { $VSyncBy = $(if ($GpuVendor -eq 'NVIDIA') { 'Driver' } else { 'Panel' }) }
    # With G-SYNC off for this game alone, in it the screen goes at a fixed refresh, whatever the monitor is used for.
    $syncUse = if ($VSyncBy -eq 'Juego') { 'Juego' } else { $Use }
    $tip = Find-JuicerGameTip $ExeName
    $name = if ($tip) { $tip.Name } elseif ($Title) { $Title } else { $ExeName }
    $area = "Consejos: $name"
    $out = @()
    # Who limits, from the measurement as a whole: under a cap the card is idle part of every frame, which
    # is the cap and not the processor (Get-JuicerFrameLimit tells that apart).
    $limit = if ($Measured) { Get-JuicerFrameLimit $Measured } else { '' }
    $cpuBound = $limit -eq 'CPU'
    $gpuBound = $limit -eq 'GPU'
    $paceBound = $limit -eq 'Ritmo'

    # Latency: what the game offers for it.
    # Reflex by the table of known games, or because the folder has its files
    # (the game can: whether it is on is the person's). DLSS frame generation forces it.
    $reflexByFiles = [bool]($Tech -and ($Tech.Reflex -or $Tech.DlssFG))
    $hasReflex = [bool]($tip -and $tip.Reflex) -or $reflexByFiles
    if ($GpuVendor -eq 'NVIDIA') {
        if ($hasReflex) {
            $boost = if ($cpuBound) { '«Activado + Boost»: tu medida dice que el procesador limita, y Boost mantiene la gráfica a tope de frecuencia para que no pierda tiempo' } else { '«Activado» (o «Activado + Boost» si notas que el procesador limita)' }
            $how = if ($tip -and $tip.Reflex) { '' } else { ' La carpeta del juego trae sus archivos de Reflex (sl.reflex.dll): el juego puede usarlo, y que lo tenga activado lo decides tú en sus opciones.' }
            $out += New-JuicerFinding $area 'Info' 'NVIDIA Reflex: actívalo' "En las opciones de vídeo, NVIDIA Reflex Low Latency $boost. Con Reflex activo, el ritmo del frame pacer de Win Juicer (en el driver) se aplica a través de él, y el «Modo de baja latencia» del panel deja de importar.$how"
        } elseif (-not ($tip -and $tip.NoReflex)) {
            $out += New-JuicerFinding $area 'Info' 'Si tiene NVIDIA Reflex, actívalo' 'Búscalo en las opciones de vídeo o gráficos: es la mayor reducción de latencia que hay. Si no lo tiene, el modo de baja latencia que Win Juicer pone en su perfil ayuda en DirectX 9 y 11.'
        }
    } elseif ($GpuVendor -eq 'AMD') {
        if ($tip -and $tip.AntiLag2) {
            $out += New-JuicerFinding $area 'Info' 'AMD Anti-Lag 2: actívalo en el juego' 'Este juego lo integra: menos latencia que el Anti-Lag del panel, y sin riesgo con el anti-trampas porque lo activa el propio juego. Si no ves la opción (pide una Radeon y un driver recientes), usa Radeon Anti-Lag en AMD Software.'
        } else {
            $out += New-JuicerFinding $area 'Info' 'Radeon Anti-Lag en AMD Software' 'En AMD Software > Juegos > este juego (o en global), activa Radeon Anti-Lag: recorta la cola de fotogramas como el modo de baja latencia de NVIDIA.'
        }
    }

    # Sync and the game's own limiter, by how the monitor is used.
    $vsyncDriver = switch ($VSyncBy) {
        'Driver' { 'Win Juicer la fuerza en el perfil de NVIDIA de este juego con el frame pacer' }
        'Prudente' { 'en modo prudente Win Juicer no la toca, así que actívala tú en el panel de NVIDIA' }
        default { 'actívala en el panel de tu gráfica' }
    }
    switch ($syncUse) {
        { $_ -in 'VRR', 'EstroboSync' } {
            $out += New-JuicerFinding $area 'Info' 'Sincronización vertical del juego: desactivada' "Con G-SYNC/FreeSync, la del juego desactivada y la del driver activada ($vsyncDriver); con el límite por debajo de los Hz no añade latencia y tapa los cortes en los picos."
            if ($GpuVendor) {
                $out += New-JuicerFinding $area 'Info' $(if ($GpuVendor -eq 'NVIDIA') { '¿Está actuando G-SYNC? Compruébalo una vez' } else { '¿Está actuando la frecuencia variable? Compruébalo una vez' }) (Get-JuicerVrrCheckText $GpuVendor)
            }
        }
        'Juego' {
            $out += New-JuicerFinding $area 'Info' 'Sincronización vertical: elige latencia o imagen' 'Este juego tiene G-SYNC apagado en el panel de NVIDIA: en él la frecuencia variable no actúa, y Win Juicer deja la sincronización vertical como la tenga el juego. Desactivada da la menor latencia, con cortes en la imagen; activada, imagen limpia con algo más de latencia.'
        }
        'Estrobo' {
            $out += New-JuicerFinding $area 'Info' 'Sincronización vertical: la del driver, no la del juego' "Con el estroboscopio cada destello necesita un fotograma completo: $vsyncDriver, junto con el límite exacto a los Hz. La del juego, desactivada para no sumar dos colas."
        }
        default {
            $out += New-JuicerFinding $area 'Info' 'Sincronización vertical: elige latencia o imagen' 'Sin VRR, desactivada da la menor latencia con cortes en la imagen; activada, imagen limpia con algo más de latencia. Con el límite de Win Juicer a los Hz, la cola de la sincronización vertical se mantiene corta.'
        }
    }
    if ($tip -and $tip.Cap60) {
        $out += New-JuicerFinding $area 'Info' 'El juego va limitado a 60 FPS' 'Un límite de Win Juicer por encima de 60 no llega a actuar; lo que importa aquí es la frecuencia variable, que hace que 60 FPS se vean fluidos en una pantalla de más Hz.'
    } elseif ($GpuVendor -eq 'NVIDIA' -and $hasReflex) {
        $out += New-JuicerFinding $area 'Info' 'El limitador de FPS del juego: desactivado' 'El del driver ya va a través de Reflex con la menor latencia; dos limitadores con cifras distintas sólo suman irregularidad.'
    } else {
        $out += New-JuicerFinding $area 'Info' 'El limitador de FPS del juego: el suyo o el de Win Juicer, no los dos' 'Si el juego tiene limitador propio, puedes usarlo a la misma cifra en lugar del frame pacer de Win Juicer: suele dar algo menos de latencia, y el frame pacer frametimes más planos. Nunca los dos con cifras distintas.'
    }
    # The game's own limit, read from its settings file (Unreal): the lower one wins.
    if ($UnrealLimit) {
        $limit = [int][Math]::Round([double]$UnrealLimit.Limit)
        $vs = if ($UnrealLimit.VSync) { ' (y V-Sync activado)' } else { '' }
        if ($limit -gt 0) {
            $with = if ($WjFps -gt 0) { "con el de Win Juicer a $WjFps" } else { 'con el de Win Juicer' }
            $out += New-JuicerFinding $area $(if ($WjFps -le 0 -or $limit -lt $WjFps) { 'Medio' } else { 'Info' }) "El juego tiene su propio límite a $limit FPS" "El juego tiene su propio límite a $limit FPS${vs}: $with manda el menor. Ponlo en ilimitado en el juego."
        } else {
            $vsTail = if ($UnrealLimit.VSync -and $syncUse -in 'VRR', 'EstroboSync', 'Estrobo') { ' Eso sí, tiene la V-Sync del juego activada: desactívala en el juego' + $(if ($VSyncBy -eq 'Driver') { ', que la del driver la fuerza Win Juicer.' } else { ' y usa la del panel de tu gráfica.' }) } else { '' }
            $out += New-JuicerFinding $area 'Info' 'El límite de FPS del juego está en ilimitado' "El límite propio del juego está en ilimitado: bien, manda el de Win Juicer.$vsTail"
        }
    }
    # Frame generation: the cap counts the frames it makes.
    $fg = Get-JuicerFrameGenName $Tech
    if ($fg) {
        $capNow = if ($WjFps -gt 0) { $WjFps } elseif ($Hz -gt 0 -and $Use -in 'VRR', 'EstroboSync') { Get-JuicerVrrPacerCap $Hz } elseif ($Hz -gt 0) { $Hz } else { 0 }
        $real = if ($capNow -gt 0) { " Por ejemplo, un límite de $capNow FPS son unos $([int][Math]::Floor($capNow / 2)) reales con la generación al doble." } else { '' }
        $forces = if ($Tech.DlssFG) { ' La generación de DLSS fuerza NVIDIA Reflex, así que su tope con G-SYNC también cuenta.' } else { '' }
        $out += New-JuicerFinding $area 'Info' 'Generación de fotogramas: el límite cuenta los generados' "La carpeta del juego trae los archivos de ${fg}: el juego puede usarla (que esté activada lo decides tú, y su ausencia no prueba que no la tenga). Si la activas, el límite de FPS cuenta también los fotogramas generados: el ratón sólo responde al ritmo de los reales (la mitad al doble, un tercio al triple, un cuarto al cuádruple).$real$forces"
    }
    # Windows only has that option from Windows 11 22H2, and for these two versions of DirectX.
    if ($Build -gt 0 -and $Build -lt 22621) {
        $out += New-JuicerFinding $area 'Info' 'Pantalla completa, mejor que sin bordes' 'En pantalla completa el juego presenta directo a la pantalla; en ventana, aunque sea sin bordes, puede pasar antes por el escritorio.'
    } else {
        $out += New-JuicerFinding $area 'Info' 'Pantalla completa, o sin bordes con la optimización de Windows' 'Pantalla completa, o «ventana sin bordes» con «Optimizaciones para juegos en ventana» (Win Juicer la activa en Ajustes; vale con DirectX 10 y 11): así el juego presenta directo a la pantalla, sin pasar por el escritorio.'
    }

    # What the last measurement said.
    if ($cpuBound) {
        $out += New-JuicerFinding $area 'Medio' "Tu última medida: el procesador limita (la gráfica espera el $(100 - $Measured.GpuBound) % del tiempo)" 'Lo que más le quita trabajo: distancia de visión y de detalle, densidad de multitudes, vegetación u objetos, y físicas. Bajar texturas o resolución no ayuda; subirlas sale gratis.'
    } elseif ($gpuBound) {
        $out += New-JuicerFinding $area 'Info' "Tu última medida: la gráfica limita (al máximo el $($Measured.GpuBound) % del tiempo)" 'DLSS, FSR o XeSS en «Calidad» dan un 30-50 % más con poca pérdida de nitidez; después, sombras, reflejos e iluminación volumétrica son lo que más cuesta.'
    } elseif ($paceBound -and $Measured.LimiterWait) {
        # There the processor's own part cannot be told from the wait.
        $by = Get-JuicerLimiterWaitNote $Measured
        $out += New-JuicerFinding $area 'Info' ('Tu última medida: ' + $by.Title.Substring(0, 1).ToLowerInvariant() + $by.Title.Substring(1)) $by.Detail
    } elseif ($paceBound) {
        $out += New-JuicerFinding $area 'Info' 'Tu última medida: limitado por el ritmo, hay margen' 'Ni el procesador ni la gráfica iban al límite: lo que marcaba los fotogramas era el límite de FPS. Si quieres más FPS, sube el ritmo (Calibrar lo hace si tu PC da para más); si ya estás en los Hz de tu pantalla, ese margen es latencia baja y no hace falta tocar nada, ni gráficos ni Boost de Reflex.'
    } elseif (-not $Measured) {
        $out += New-JuicerFinding $area 'Info' 'Mídelo para afinar más' 'Juegos > Medir FPS y frametimes: sabrás si limita el procesador o la gráfica, y estos consejos dirán qué bajar.'
    }
    if ($Hz -gt 0 -and $Measured -and $Measured.Low1 -gt 0 -and $Use -eq 'Estrobo' -and $Measured.Low1 -lt $Hz) {
        $out += New-JuicerFinding $area 'Medio' "Con el estroboscopio no sostiene $Hz FPS (1 % bajo: $([int]$Measured.Low1))" 'Cada fotograma que no llega se ve repetido. Baja la calidad hasta sostener los Hz, o baja los Hz del monitor a los que sí sostiene.'
    }
    if ($tip -and $tip.Notes) { $out += New-JuicerFinding $area 'Info' 'De este juego' $tip.Notes }
    $out
}

# The tips for one game on this machine: reads the graphics card, the
# monitor and the last measurement.
# The main graphics card's vendor (the dedicated one if there are two), or ''.
function Get-JuicerMainGpuVendor {
    try {
        $t = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { Get-JuicerGpuTraits $_.Name })
        $main = @($t | Where-Object { $_.Discrete }) + @($t) | Select-Object -First 1
        if ($main) { return [string]$main.Vendor }
    } catch {
        Write-Verbose "Sin gráfica: $_"
    }
    ''
}

# NVIDIA Reflex, when the game turns it on with G-SYNC and VSync, caps the
# game at about Hz - Hz^2/3600 (180 -> 171) by itself, and the lower of the
# two caps wins: a manual rate above that is never reached. Win Juicer
# forces VSync in the driver profile under VRR when the cap is below the
# refresh, so that is the case for any rate up to the refresh. Returns the
# note (Spanish, for the user) or $null when it does not apply. A game counts
# when the table knows it has Reflex, or when its folder has the files of
# Reflex or of DLSS frame generation (which forces it): Tech, as
# Update-JuicerGameTech keeps it. Files mean the game is capable, not that it
# is on, and without them nothing is known, so the note says so.
# The cap is rounded down, the same way Get-JuicerFpsCap does it.
# VSyncForced is false in prudent mode, where Win Juicer leaves V-Sync as the
# game has it: Reflex only caps with G-SYNC and V-Sync both on, so the note then
# says «if you have V-Sync on» instead of stating it as a fact.
function Get-JuicerReflexCapNote {
    param([string]$ExeName, [int]$Fps, [int]$Hz, [string]$Use, [string]$GpuVendor, [hashtable]$Tech, [bool]$VSyncForced = $true)
    $r = Get-JuicerReflexCapSource $ExeName $Fps $Hz $Use $GpuVendor $Tech
    if (-not $r) { return $null }
    $cap = $r.Cap
    $lead = if ($r.ByTable) { 'Con NVIDIA Reflex activado en el juego y G-SYNC' } else { 'La carpeta de este juego trae los archivos de NVIDIA Reflex (puede usarlo); si lo tienes activado en el juego y usas G-SYNC' }
    if (-not $VSyncForced) {
        return "$lead, si además tienes la V-Sync activada (en modo prudente Win Juicer no la fuerza), el propio juego se queda en $cap FPS: es el tope de Reflex para tus $Hz Hz y manda el más bajo. Sin V-Sync, ese tope no se aplica. Para pasar de ahí con V-Sync tendrías que apagar Reflex en el juego (pierdes latencia)."
    }
    "$lead, el propio juego se queda en $cap FPS: es el tope de Reflex para tus $Hz Hz y manda el más bajo. Es también lo recomendado. Para pasar de ahí tendrías que apagar Reflex en el juego (pierdes latencia)."
}

# Whether a rate would be capped by Reflex, and at what: @{ Cap; ByTable } or
# $null. The conditions the note and the effective-rate estimate share: NVIDIA
# (the vendor must be known), variable refresh, a game that has Reflex (the
# table, or files in its folder), and a rate above the Reflex cap and up to
# the refresh.
function Get-JuicerReflexCapSource {
    param([string]$ExeName, [int]$Fps, [int]$Hz, [string]$Use, [string]$GpuVendor, [hashtable]$Tech)
    if ($GpuVendor -ne 'NVIDIA' -or $Use -notin 'VRR', 'EstroboSync' -or $Hz -le 0 -or $Fps -le 0) { return $null }
    $tip = Find-JuicerGameTip $ExeName
    $byTable = [bool]($tip -and $tip.Reflex)
    $byFiles = [bool]($Tech -and ($Tech.Reflex -or $Tech.DlssFG))
    if (-not ($byTable -or $byFiles)) { return $null }
    $cap = Get-JuicerVrrCap $Hz
    if ($Fps -le $cap -or $Fps -gt $Hz) { return $null }
    @{ Cap = $cap; ByTable = $byTable }
}

# Measuring a game that has frame generation while RivaTuner paces it: RivaTuner
# limits the frames the game presents and fights the generation, so the numbers
# say little. Said before measuring, from what the folder shows (a game with
# the files may have it off, and one without them may have it built in, so it
# is worded as «may»). Null when it does not apply. Backend is the engine
# in use.
function Get-JuicerFrameGenMeasureWarning {
    param([string]$ExeName, [string]$Backend = (Get-JuicerFpsBackend))
    if ($Backend -ne 'rtss' -or -not $ExeName) { return $null }
    $fg = Get-JuicerFrameGenName (Get-JuicerGameTech (ConvertTo-JuicerExeName $ExeName))
    if (-not $fg) { return $null }
    "La carpeta de este juego trae los archivos de $fg y RivaTuner es el motor del frame pacer. Si usas la generación de fotogramas, RivaTuner limita los que el juego presenta y se pelea con ella: la medida puede salir con tirones que no son del juego. Para medir con fiabilidad, elige el driver de NVIDIA como motor, o usa el limitador del propio juego."
}

# The note for the rate stored by hand for this game, on this PC.
function Get-JuicerReflexCapNoteHere {
    param([Parameter(Mandatory)][string]$ExeName, [hashtable]$Monitor)
    $manual = Get-JuicerPacerFps $ExeName
    if ($manual -le 0) { return $null }
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-Verbose "Sin monitor: $_" } }
    if (-not $Monitor -or -not $Monitor.Display) { return $null }
    # That cap comes with G-SYNC, and this game may have it off for it alone.
    if (Get-JuicerGameVrrOff $ExeName) { return $null }
    Get-JuicerReflexCapNote $ExeName $manual ([int]$Monitor.Display.Hz) (Resolve-JuicerMonitorUse $Monitor) (Get-JuicerMainGpuVendor) (Get-JuicerGameTech $ExeName) (-not (Test-JuicerPacerMinimal $ExeName))
}

function Get-JuicerGameTipsHere {
    param([Parameter(Mandatory)][hashtable]$Game)
    $vendor = Get-JuicerMainGpuVendor
    $m = $null
    try { $m = Get-JuicerPrimaryMonitor } catch { Write-Verbose "Sin monitor: $_" }
    # What the game's folder and its own settings say: looked at here, in the background, never on the screen's thread.
    $tech = $null
    try { $tech = Update-JuicerGameTech $Game } catch { Write-Verbose "Sin carpeta del juego: $_" }
    $unreal = $null
    try { $unreal = Get-JuicerUnrealLimit $(if ($Game.Exe) { [string]$Game.Exe } else { [string]$Game.ExeName }) } catch { Write-Verbose "Sin ajustes del juego: $_" }
    $wj = 0
    if ($Game.Fps) { $wj = [int]$Game.Fps } else { try { $r = Get-JuicerRecommendedFps ([string]$Game.ExeName) $m; if ($r) { $wj = [int]$r.Fps } } catch { Write-Verbose "Sin ritmo: $_" } }
    $use = Resolve-JuicerMonitorUse $m
    Get-JuicerGameTips -ExeName $Game.ExeName -Title $Game.Name -GpuVendor $vendor -Use $use -Measured (Get-JuicerPreviousFrameResult $Game.ExeName) -Hz $(if ($m) { [int]$m.Display.Hz } else { 0 }) -Tech $tech -UnrealLimit $unreal -WjFps $wj -VSyncBy (Get-JuicerVsyncSource ([string]$Game.ExeName) $use) -Build (Get-JuicerWindowsBuild)
}

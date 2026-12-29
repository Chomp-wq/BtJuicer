# Per-game settings and the game libraries on this machine. Everything here is
# a tweak built on the fly, so it lands in the same journal and undoes the same
# way as the catalog.

$script:GpuPrefKey = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'
$script:IfeoKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'

# libraryfolders.vdf: Valve's KeyValues text. Only the "path" entries matter,
# with their backslashes escaped.
function ConvertFrom-JuicerSteamLibraries {
    param([string]$Text)
    foreach ($m in [regex]::Matches($Text, '"path"\s+"((?:[^"\\]|\\.)*)"')) {
        $m.Groups[1].Value -replace '\\\\', '\'
    }
}

# A folder too broad to hand to Defender as an exclusion: a drive root, or
# anything that is, or contains, the Windows folder, Program Files, ProgramData
# or the user profile (C:\Users included). Pure string work so it behaves the
# same on every machine; the system folders come from the environment.
function Test-JuicerBroadFolder {
    param([string]$Path, [string[]]$Protected = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:USERPROFILE))
    if (-not $Path) { return $true }
    $norm = { param($v) ($v -replace '/', '\').Trim().TrimEnd('\').ToLowerInvariant() }
    $p = & $norm $Path
    if ($p -eq '' -or $p -match '^[a-z]:$' -or $p -match '^\\\\[^\\]+\\[^\\]+$') { return $true }
    $roots = @($Protected | Where-Object { $_ } | ForEach-Object { & $norm $_ })
    # C:\Users: the parent of the profile folder.
    foreach ($r in @($roots)) { if ($r -match '^(.+\\users)\\[^\\]+$') { $roots += $Matches[1] } }
    foreach ($r in $roots) {
        if ($p -eq $r -or $r.StartsWith($p + '\')) { return $true }
    }
    $false
}

# Where a game's library lives: the folder above the game, unless that is too
# broad (a game at D:\Cyberpunk would give the whole drive, one in Program
# Files would give Program Files); then the game's own folder. $null when
# even that is too broad.
function Get-JuicerGameLibraryFolder {
    param([string]$GameFolder, [string[]]$Protected)
    if (-not $GameFolder) { return $null }
    $guard = @{}
    if ($PSBoundParameters.ContainsKey('Protected')) { $guard.Protected = $Protected }
    $g = ($GameFolder -replace '[\\/]+$', '')
    $parent = $g -replace '[\\/][^\\/]*$', ''
    if ($parent -ne $g -and -not (Test-JuicerBroadFolder $parent @guard)) { return $parent }
    if (Test-JuicerBroadFolder $g @guard) { return $null }
    $g
}

# «.GamingRoot», at the root of each drive where the Xbox app installs games: «RGBX», how many folders
# there are, and then each one, relative to the drive, in UTF-16 with a null at the end. Not documented
# by Microsoft: anything that does not look exactly like that gives nothing.
function ConvertFrom-JuicerGamingRoot {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Count -lt 10 -or $Bytes.Count -gt 8192) { return }
    if ([Text.Encoding]::ASCII.GetString($Bytes, 0, 4) -cne 'RGBX') { return }
    $count = [BitConverter]::ToUInt32($Bytes, 4)
    if ($count -lt 1 -or $count -gt 32) { return }
    $size = $Bytes.Count - 8
    $parts = [Text.Encoding]::Unicode.GetString($Bytes, 8, $size - ($size % 2)).Split([char]0)
    # What follows the last null is a path cut short.
    for ($i = 0; $i -lt $count -and $i -lt $parts.Count - 1; $i++) {
        $p = $parts[$i].Trim().Trim('\', '/')
        if ($p -and $p -notmatch '[:*?"<>|]' -and @($p -split '[\\/]' | Where-Object { $_ -in '', '.', '..' }).Count -eq 0) { $p }
    }
}

# Where the Xbox app keeps its games on a drive: its usual folder, and the one the person chose. Root is the drive's.
function Get-JuicerXboxFolders {
    param([Parameter(Mandatory)][string]$Root)
    $out = @(Join-Path $Root 'XboxGames')
    try {
        $file = New-Object IO.FileInfo (Join-Path $Root '.GamingRoot')
        if ($file.Exists -and $file.Length -le 8192) {
            foreach ($rel in @(ConvertFrom-JuicerGamingRoot ([IO.File]::ReadAllBytes($file.FullName)))) {
                $p = Join-Path $Root $rel
                if ($out -notcontains $p -and -not (Test-JuicerBroadFolder $p)) { $out += $p }
            }
        }
    } catch {
        Write-Verbose "Sin leer .GamingRoot de ${Root}: $_"
    }
    $out
}

# One more folder of games, if it is there and is not in the list yet.
function Add-JuicerGameLibrary {
    param([System.Collections.ArrayList]$List, [string]$Launcher, [string]$Path)
    if (-not $Path) { return }
    $p = $Path.TrimEnd('\', '/')
    if (-not (Test-Path -LiteralPath $p)) { return }
    foreach ($l in $List) { if ($l.Path -eq $p) { return } }
    [void]$List.Add(@{ Launcher = $Launcher; Path = $p })
}

# Where each launcher keeps its games, @{ Launcher; Path }. Steam and Xbox apart: their games are looked for in these folders
# (Library.ps1), and asking for all of them there would read every installed program again for each.
function Get-JuicerSteamLibraries {
    $libs = New-Object System.Collections.ArrayList
    $steam = Read-JuicerReg 'HKCU\Software\Valve\Steam' 'SteamPath'
    if ($steam) {
        $root = ([string]$steam.Value) -replace '/', '\'
        $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
        $folders = @($root)
        if (Test-Path -LiteralPath $vdf) { $folders = @(ConvertFrom-JuicerSteamLibraries ([IO.File]::ReadAllText($vdf))) + $folders }
        foreach ($f in $folders) { Add-JuicerGameLibrary $libs 'Steam' (Join-Path $f 'steamapps') }
    }
    $libs.ToArray()
}

function Get-JuicerXboxLibraries {
    $libs = New-Object System.Collections.ArrayList
    if (Test-JuicerWindows) {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            if ($d.DriveType -eq 'Fixed') { foreach ($folder in @(Get-JuicerXboxFolders $d.RootDirectory.FullName)) { Add-JuicerGameLibrary $libs 'Xbox / Game Pass' $folder } }
        }
    }
    $libs.ToArray()
}

function Get-JuicerGameLibraries {
    $libs = New-Object System.Collections.ArrayList
    foreach ($l in @(Get-JuicerSteamLibraries)) { Add-JuicerGameLibrary $libs $l.Launcher $l.Path }

    if ($env:ProgramData) {
        $manifests = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
        if (Test-Path -LiteralPath $manifests) {
            foreach ($item in (Get-ChildItem -LiteralPath $manifests -Filter '*.item' -ErrorAction SilentlyContinue)) {
                try {
                    $loc = ([IO.File]::ReadAllText($item.FullName) | ConvertFrom-Json).InstallLocation
                    if ($loc) { Add-JuicerGameLibrary $libs 'Epic Games' (Get-JuicerGameLibraryFolder $loc) }
                } catch {
                    Write-Verbose "Manifiesto de Epic ilegible: $($item.FullName)"
                }
            }
        }
    }

    $gog = 'HKLM\SOFTWARE\WOW6432Node\GOG.com\Games'
    foreach ($id in (Get-JuicerRegChildren $gog)) {
        $p = Read-JuicerReg "$gog\$id" 'path'
        if ($p) { Add-JuicerGameLibrary $libs 'GOG' (Get-JuicerGameLibraryFolder ([string]$p.Value)) }
    }

    # EA, Ubisoft, Battle.net, Riot...: their games are only in the registry's uninstall list.
    # The folder above each game, never a drive root or a system folder (Defender exclusions).
    try {
        foreach ($g in @(Get-JuicerPublisherGames)) {
            $folder = Get-JuicerGameLibraryFolder ([string]$g.Dir)
            if ($folder -and -not (Test-JuicerBroadFolder $folder)) { Add-JuicerGameLibrary $libs $g.Launcher $folder }
        }
    } catch {
        Write-Verbose "Juegos de EA, Ubisoft y otros ilegibles: $_"
    }

    foreach ($l in @(Get-JuicerXboxLibraries)) { Add-JuicerGameLibrary $libs $l.Launcher $l.Path }
    $libs.ToArray()
}

function New-JuicerDefenderTweak {
    param([Parameter(Mandatory)][string]$Path, [string]$Launcher = '')
    # A drive or system folder as an exclusion would blind Defender over far more than games.
    if (Test-JuicerBroadFolder $Path) { throw "No se excluye «$Path»: es una unidad entera o una carpeta del sistema." }
    $label = if ($Launcher) { "$Launcher ($Path)" } else { $Path }
    @{
        Id = 'juego:defender:' + (ConvertTo-JuicerExclusionPath $Path); Category = 'Juegos'; Level = 3; Impact = 'Medio'; Reboot = 'No'
        Title = "Exclusión de Defender: $label"
        What = 'Microsoft Defender deja de analizar los archivos de esta carpeta cuando un programa los abre.'
        Gain = 'Cargas y compilación de shaders más rápidas, sobre todo en juegos con miles de archivos pequeños.'
        Cost = 'Un archivo malicioso dentro de esa carpeta no se detectaría al abrirse. Las tiendas verifican lo que descargan; los mods y lo que copies a mano, no.'
        Actions = @(@{ Type = 'DefenderExclusion'; Path = $Path })
    }
}

function Split-JuicerFileName {
    param([string]$Path)
    ($Path -split '[\\/]')[-1]
}

function New-JuicerGpuTweak {
    param([Parameter(Mandatory)][string]$Exe)
    @{
        Id = 'juego:gpu:' + $Exe.ToLowerInvariant(); Category = 'Juegos'; Level = 1; Impact = 'Alto'; Reboot = 'No'
        Title = 'GPU de alto rendimiento: ' + (Split-JuicerFileName $Exe)
        What = 'Le dice a Windows que este juego use siempre la tarjeta gráfica potente.'
        Gain = 'En portátiles con gráfica integrada y dedicada, evita que el juego arranque en la integrada, que puede rendir varias veces menos.'
        Cost = 'Ninguno; con una sola GPU no cambia nada.'
        Actions = @(@{ Type = 'RegistryToken'; Path = $script:GpuPrefKey; Name = $Exe; Token = 'GpuPreference'; Value = '2' })
    }
}

# «Above normal», not «high»: a game that spins on a core at high priority
# starves what it needs itself (its own workers, the audio, the input, the
# desktop compositor) and the whole PC can freeze. Above normal still puts
# it ahead of everything running in the background.
function New-JuicerPriorityTweak {
    param([Parameter(Mandatory)][string]$Exe)
    $name = Split-JuicerFileName $Exe
    @{
        Id = 'juego:prioridad:' + $name.ToLowerInvariant(); Category = 'Juegos'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = "Prioridad por encima de lo normal: $name"
        What = "Windows arranca $name siempre con prioridad de CPU por encima de lo normal: por delante de lo que corre en segundo plano."
        Gain = 'Ayuda cuando otros programas compiten por la CPU mientras juegas. Si el juego ya está limitado por la GPU, no cambia nada.'
        Cost = "Afecta a cualquier programa que se llame $name. No es «alta» a propósito: con prioridad alta, un juego que ocupa un núcleo entero deja sin turno al sonido, al ratón y a sus propios hilos, y el equipo se puede congelar. Algunos anti-trampas fijan su propia prioridad y lo ignoran."
        Actions = @(@{ Type = 'Registry'; Path = "$script:IfeoKey\$name\PerfOptions"; Name = 'CpuPriorityClass'; Value = 6 })
    }
}

function Get-JuicerConfiguredGames {
    $journal = Read-JuicerJournal
    # 'fps:*' are the frame-pacer entries (Limiter.ps1): they are a game's settings too.
    @($journal | Where-Object { $_.Id -like 'juego:*' -or $_.Id -like 'fps:*' })
}

function Get-JuicerGpuCount {
    if (-not (Test-JuicerWindows)) { return 0 }
    @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -notmatch $script:VirtualGpuPattern
        }).Count
}

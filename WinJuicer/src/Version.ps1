# Is there a newer Win Juicer? Whoever runs the one-line command always gets
# the latest; whoever downloaded the zip keeps that copy until told. The
# release's launcher carries the version it publishes, so reading those 3 KB
# is enough: no GitHub API, no account, nothing sent but the request.
#
# build/Build-Release.ps1 and build/Publish-Release.ps1 load this file on its own, on Linux too:
# what they use (the version numbers and the news) must not need the rest of the module.

$script:ReleaseLauncherUrl = 'https://github.com/Chomp-wq/BtJuicer/releases/download/winjuicer/winjuicer.ps1'
$script:OneLineCommand = "irm $script:ReleaseLauncherUrl | iex"

# version.txt only exists in what the release ships; a copy of the
# repository is a development version and checks nothing. Dir: another copy's folder.
function Get-JuicerVersion {
    param([string]$Dir = $script:ModuleRoot)
    $f = Join-Path $Dir 'version.txt'
    if (-not (Test-Path -LiteralPath $f)) { return $null }
    $v = ([IO.File]::ReadAllText($f)).Trim()
    if ($v -match '^[\w\.\-]+$') { $v } else { $null }
}

# --- Which version is newer --------------------------------------------------------------
# A version is yyyy.M.d.<number of the CI run>, with the UTC date it was built. Until December 2026
# releases were named after a git short SHA, which has no order; a development copy has no version.

# The version as a number that can be compared, or null when it has none. A SHA made only of digits
# is not one: a number has dots.
function ConvertTo-JuicerVersionNumber {
    param([AllowEmptyString()][AllowNull()][string]$Version)
    if ($Version -notmatch '^\d{1,9}(\.\d{1,9}){1,3}$') { return $null }
    [version]$Version
}

# Whether Version is newer than Than: $true, $false or, when there is no telling (two SHAs), $null.
# One named after a SHA is older than any with a number.
function Test-JuicerNewerVersion {
    param([AllowEmptyString()][AllowNull()][string]$Version, [AllowEmptyString()][AllowNull()][string]$Than)
    $a = ConvertTo-JuicerVersionNumber $Version
    $b = ConvertTo-JuicerVersionNumber $Than
    if ($null -ne $a -and $null -ne $b) { return ($a -gt $b) }
    if ($null -ne $a) { return $true }
    if ($null -ne $b) { return $false }
    $null
}

$script:ReleaseMonths = 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'

# The day a version was built, or null when its name does not say it.
function Get-JuicerVersionDate {
    param([AllowEmptyString()][AllowNull()][string]$Version)
    $n = ConvertTo-JuicerVersionNumber $Version
    if ($null -eq $n -or $n.Major -lt 2000 -or $n.Major -gt 9999 -or $n.Minor -notin 1..12 -or $n.Build -lt 1 -or $n.Build -gt [datetime]::DaysInMonth($n.Major, $n.Minor)) { return $null }
    New-Object datetime ($n.Major, $n.Minor, $n.Build)
}

# «28 de diciembre de 2026», whatever the language of Windows.
function Format-JuicerReleaseDate {
    param([Parameter(Mandatory)][datetime]$Date)
    '{0} de {1} de {2}' -f $Date.Day, $script:ReleaseMonths[$Date.Month - 1], $Date.Year
}

# A version as people are told about it: by its date. The number itself goes small, or in a tooltip.
function Format-JuicerVersion {
    param([AllowEmptyString()][AllowNull()][string]$Version)
    if (-not $Version -or $Version -eq 'dev') { return 'copia de desarrollo' }
    $date = Get-JuicerVersionDate $Version
    if ($date) { return "versión del $(Format-JuicerReleaseDate $date)" }
    "versión $Version"
}

# --- Is there a newer one ----------------------------------------------------------------

function ConvertFrom-JuicerLauncherVersion {
    param([string]$Text)
    $m = [regex]::Matches($Text, "-Version '([\w\.\-]+)'")
    if ($m.Count -eq 0) { return $null }
    $m[$m.Count - 1].Groups[1].Value
}

function Get-JuicerLatestVersion {
    param([int]$TimeoutSec = 4)
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r = Invoke-WebRequest -Uri $script:ReleaseLauncherUrl -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
        $text = if ($r.Content -is [byte[]]) { [Text.Encoding]::ASCII.GetString($r.Content) } else { [string]$r.Content }
        ConvertFrom-JuicerLauncherVersion $text
    } catch {
        Write-JuicerLog "No se pudo comprobar si hay versión nueva: $_"
        $null
    }
}

# The notice in words: Text for everybody, without numbers that mean nothing to anyone; Detail, with
# both of them, for a tooltip or a second line.
function Format-JuicerUpdateNotice {
    param([Parameter(Mandatory)][string]$Local, [Parameter(Mandatory)][string]$Latest)
    $new = Get-JuicerVersionDate $Latest
    $mine = Get-JuicerVersionDate $Local
    $text = if (-not $new) {
        'Hay otra versión de Win Juicer publicada.'
    } elseif ($mine -eq $new) {
        "Hay una versión nueva de Win Juicer, del mismo día que la tuya ($(Format-JuicerReleaseDate $new))."
    } else {
        "Hay una versión nueva de Win Juicer, del $(Format-JuicerReleaseDate $new)."
    }
    @{ Text = $text; Detail = "Publicada: $Latest. La tuya: $Local." }
}

# Null when there is nothing to say: up to date, a development copy, no
# connection, or WINJUICER_SIN_COMPROBAR set (the tests).
function Get-JuicerUpdateNotice {
    param([string]$Local = (Get-JuicerVersion), [scriptblock]$Latest = { Get-JuicerLatestVersion })
    if (-not $Local -or $Local -eq 'dev' -or $env:WINJUICER_SIN_COMPROBAR) { return $null }
    $new = & $Latest
    if (-not $new -or $new -eq $Local) { return $null }
    # Only $false is «the published one is older»: between two SHAs all that can be said is that they differ.
    if ((Test-JuicerNewerVersion $new $Local) -eq $false) { return $null }
    $words = Format-JuicerUpdateNotice $Local $new
    @{ Local = $Local; Latest = $new; Command = $script:OneLineCommand; Text = $words.Text; Detail = $words.Detail }
}

# «Actualizar ahora»: a new PowerShell that runs exactly the published one-line command
# shown in the notice, i.e. the launcher that downloads the zip and checks its SHA256
# before anything runs. Nothing is fetched or run from here, and only that exact shape of
# command is accepted: what is handed to PowerShell must never be anything else.
# -NoExit keeps the window open, so a failed download or a cancelled UAC can be read.
function Get-JuicerUpdateInvocation {
    param([string]$Command = $script:OneLineCommand, [string]$HostPath)
    if ($Command -notmatch '^irm https://github\.com/[\w.\-]+/[\w.\-]+/releases/download/[\w.\-]+/[\w.\-]+\.ps1 \| iex$') {
        throw "La orden de actualización no es la publicada: no se ejecuta ($Command)."
    }
    if (-not $HostPath) {
        # The same PowerShell this runs in; the one Windows ships if it cannot be told.
        try { $HostPath = (Get-Process -Id $PID).Path } catch { Write-Verbose "Sin ruta de PowerShell: $_" }
        if (-not $HostPath) { $HostPath = 'powershell.exe' }
    }
    @{ FilePath = $HostPath; ArgumentList = "-NoProfile -ExecutionPolicy Bypass -NoExit -Command `"$Command`""; Command = $Command }
}

# Starts it. The caller asks first and closes Win Juicer afterwards: this never runs on its own.
function Start-JuicerUpdate {
    param([Parameter(Mandatory)][hashtable]$Notice)
    $inv = Get-JuicerUpdateInvocation $Notice.Command
    Write-JuicerLog "Actualizar ahora: $($inv.Command)"
    Start-Process -FilePath $inv.FilePath -ArgumentList $inv.ArgumentList | Out-Null
}

# --- What is new -------------------------------------------------------------------------
# NOVEDADES.md travels with Win Juicer: a «## 28 de diciembre de 2026» for each version that has
# something to tell, the newest first, with a line for each thing.

# Its text as a list of @{ Title; Date; Lines }, in the order of the file. Date is null when the
# title is not a date.
function ConvertFrom-JuicerNews {
    param([AllowEmptyString()][AllowNull()][string]$Text)
    $entries = New-Object System.Collections.ArrayList
    $entry = $null
    foreach ($raw in ([string]$Text -split '\r?\n')) {
        # Plain text: this is shown in the window, the console and the release, not only on GitHub.
        $line = ($raw.Trim() -replace '\[([^\]]+)\]\([^)]+\)', '$1') -replace '\*\*|`', ''
        if ($raw -match '^##\s+\S') {
            $title = $line.Substring(2).Trim()
            $date = $null
            $m = [regex]::Match($title, '^(\d{1,2}) de (\w+) de (\d{4})')
            if ($m.Success) { $date = Get-JuicerVersionDate ('{0}.{1}.{2}' -f $m.Groups[3].Value, ([array]::IndexOf($script:ReleaseMonths, $m.Groups[2].Value.ToLowerInvariant()) + 1), $m.Groups[1].Value) }
            $entry = @{ Title = $title; Date = $date; Lines = @() }
            [void]$entries.Add($entry)
        } elseif ($line -and $entry) {
            if ($line -match '^[-*]\s+') {
                $entry.Lines += ($line -replace '^[-*]\s+', '')
            } elseif ($raw -match '^\s' -and $entry.Lines.Count -gt 0) {
                # The rest of a long line, written below it.
                $entry.Lines[$entry.Lines.Count - 1] += " $line"
            } else {
                $entry.Lines += $line
            }
        }
    }
    $entries.ToArray()
}

# The news this copy carries; nothing when it has none (a copy of an older version).
function Get-JuicerNews {
    param([string]$Dir = $script:ModuleRoot)
    $f = Join-Path $Dir 'NOVEDADES.md'
    if (-not (Test-Path -LiteralPath $f)) { return }
    try { ConvertFrom-JuicerNews (Read-JuicerText $f) } catch { Write-JuicerLog "No se pudieron leer las novedades: $_" }
}

# The entries above the last one the person has seen (Seen is its Title; the next one to remember is
# that of the first of all). Nobody is given the whole history: someone who had never seen any, or
# whose last one is no longer there, gets the newest only.
function Select-JuicerUnseenNews {
    param([object[]]$News, [AllowEmptyString()][AllowNull()][string]$Seen)
    $all = @($News | Where-Object { $_ })
    if ($all.Count -eq 0) { return }
    $new = @()
    foreach ($n in $all) {
        if ($Seen -and $n.Title -eq $Seen) { return $new }
        $new += $n
    }
    $all[0]
}

# The news as lines of plain text: the title of each entry, its lines with a «·», and a blank between two.
function Format-JuicerNews {
    param([object[]]$News, [int]$Max = 3)
    $first = $true
    foreach ($n in @($News | Where-Object { $_ } | Select-Object -First $Max)) {
        if (-not $first) { '' }
        $first = $false
        $n.Title
        foreach ($l in @($n.Lines)) { "· $l" }
    }
}

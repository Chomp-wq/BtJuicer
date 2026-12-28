# Exporting and importing a configuration, as WinUtil does: what Win Juicer
# changed on this PC, in a JSON file, to apply the same on another one.
#
# It comes from the journal, so it holds what Win Juicer applied, not what
# was already set before. What only makes sense on this PC is left out:
# startup entries and per-game settings name programs and paths of this
# machine. On the other PC each tweak goes through the same engine, so what
# does not apply there (a plan on a dual-CCD X3D, Hyper-V on Home) says so
# and is skipped.

function Get-JuicerConfig {
    $journal = Read-JuicerJournal
    $tweaks = @()
    $toggles = @{}
    $apps = @()
    foreach ($e in $journal) {
        $id = [string]$e.Id
        if ($id -like 'app:*') { $apps += $id.Substring(4); continue }
        if ($id -eq 'red.dns') { continue }
        if ($id.EndsWith('!')) {
            $base = $id.TrimEnd('!')
            if (Find-JuicerTweak $base) { $toggles[$base] = $false }
            continue
        }
        $t = Find-JuicerTweak $id
        if (-not $t) { continue }
        if ($t.Off) { $toggles[$id] = $true } else { $tweaks += $id }
    }
    $dns = $null
    if (Get-JuicerJournalEntry $journal 'red.dns') {
        $cur = @(Get-JuicerCurrentDns | Where-Object { $_.Provider -ne 'Otro' })
        if ($cur.Count -gt 0) { $dns = $cur[0].Provider }
    }
    @{ Version = 1; Creado = (Get-Date).ToString('s'); Tweaks = $tweaks; Toggles = $toggles; Dns = $dns; Apps = $apps }
}

function Export-JuicerConfig {
    param([Parameter(Mandatory)][string]$Path)
    $cfg = Get-JuicerConfig
    Write-JuicerTextAtomic $Path (ConvertTo-JuicerJson $cfg)
    $cfg
}

# A selection made in Ajustes, saved as a configuration file: the same
# format, so «Importar…» applies it and «Cargar selección…» just checks it.
function New-JuicerSelectionConfig {
    param([string[]]$Ids = @())
    $tweaks = @($Ids | Where-Object { $t = Find-JuicerTweak $_; $t -and -not $t.Off } | Select-Object -Unique)
    @{ Version = 1; Creado = (Get-Date).ToString('s'); Seleccion = $true; Tweaks = $tweaks; Toggles = @{}; Dns = $null; Apps = @() }
}

# Reads and checks a configuration. Whatever this version of Win Juicer does
# not know goes to Unknown instead of failing the whole file.
function Read-JuicerConfig {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $raw = ConvertTo-JuicerHashtable ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
    } catch {
        throw "No es un archivo de configuración de Win Juicer: $_"
    }
    if ($raw -isnot [hashtable]) { throw 'Este archivo no es una exportación de Win Juicer válida.' }
    # A Version that is not a number (a hand-edited file) must give this message, not a cast error.
    $ver = 0
    if ($raw.Version -is [System.Collections.IList] -or -not [int]::TryParse([string]$raw.Version, [ref]$ver)) { throw 'Este archivo no es una exportación de Win Juicer válida.' }
    if ($ver -ne 1) { throw 'No es un archivo de configuración de Win Juicer (versión 1).' }
    $cfg = @{ Tweaks = @(); Toggles = @{}; Dns = $null; Apps = @(); Unknown = @() }
    foreach ($id in @($raw.Tweaks | Where-Object { $_ })) {
        $t = Find-JuicerTweak $id
        if ($t -and -not $t.Off) { $cfg.Tweaks += [string]$id } else { $cfg.Unknown += [string]$id }
    }
    if ($raw.Toggles -is [hashtable]) {
        foreach ($k in $raw.Toggles.Keys) {
            $t = Find-JuicerTweak $k
            if ($t -and $t.Off) { $cfg.Toggles[$k] = [bool]$raw.Toggles[$k] } else { $cfg.Unknown += [string]$k }
        }
    }
    foreach ($n in @($raw.Apps | Where-Object { $_ })) {
        if (Find-JuicerDebloatApp $n) { $cfg.Apps += [string]$n } else { $cfg.Unknown += "app:$n" }
    }
    if ($raw.Dns) {
        if ((Get-JuicerDnsProviders).Contains([string]$raw.Dns)) { $cfg.Dns = [string]$raw.Dns } else { $cfg.Unknown += "dns:$($raw.Dns)" }
    }
    $cfg
}

# Apps an imported configuration asks to remove, split into what can go and what
# this PC relies on (Get-JuicerAppxNeed, the same check Debloat shows). Needed is
# text ready to show: "· Title: reason".
function Split-JuicerImportApps {
    param([string[]]$Apps = @(), [hashtable]$Hw)
    $keep = @()
    $needed = @()
    foreach ($n in @($Apps | Where-Object { $_ })) {
        $app = Find-JuicerDebloatApp $n
        if (-not $app) { continue }
        $need = Get-JuicerAppxNeed $app $Hw
        if ($need) { $needed += "· $($app.Title): $need" } else { $keep += [string]$n }
    }
    @{ Keep = $keep; Needed = $needed }
}

# The tweaks an imported configuration means, in the order they would run.
# Toggles stay apart: they go through Set-JuicerToggle.
function Get-JuicerConfigTweaks {
    param([Parameter(Mandatory)][hashtable]$Config)
    @(foreach ($id in $Config.Tweaks) { Find-JuicerTweak $id })
    @(foreach ($n in $Config.Apps) { New-JuicerAppxTweak (Find-JuicerDebloatApp $n) })
    if ($Config.Dns) { New-JuicerDnsTweak $Config.Dns }
}

# The toggles of an imported configuration that are not already as it asks, always in the same order:
# @{ Tweak; On; Target; Text }. Target is the tweak that would run (the inverse one for a «no»).
function Get-JuicerConfigToggles {
    param([Parameter(Mandatory)][hashtable]$Config)
    $journal = Read-JuicerJournal
    foreach ($k in @($Config.Toggles.Keys | Sort-Object)) {
        $t = Find-JuicerTweak $k
        if (-not $t) { continue }
        $on = [bool]$Config.Toggles[$k]
        $target = if ($on) { $t } else { Get-JuicerInverseTweak $t }
        if ((Get-JuicerTweakState $target $journal).State -notin 'Pendiente', 'Parcial') { continue }
        @{ Tweak = $t; On = $on; Target = $target; Text = '{0}: {1}' -f $t.Title, $(if ($on) { 'sí' } else { 'no' }) }
    }
}

# The toggles that Get-JuicerConfigToggles leaves out for a reason other than being already as asked: they
# do not apply here or could not be read. In the shape of Split-JuicerPending's LeftOut, so that an import
# names them instead of just not mentioning them.
function Get-JuicerConfigTogglesLeftOut {
    param([Parameter(Mandatory)][hashtable]$Config)
    $journal = Read-JuicerJournal
    foreach ($k in @($Config.Toggles.Keys | Sort-Object)) {
        $t = Find-JuicerTweak $k
        if (-not $t) { continue }
        $target = if ([bool]$Config.Toggles[$k]) { $t } else { Get-JuicerInverseTweak $t }
        $s = Get-JuicerTweakState $target $journal
        if ($s.State -in 'Aplicado', 'Pendiente', 'Parcial') { continue }
        @{ Id = [string]$t.Id; Title = [string]$t.Title; State = $s.State; Reason = [string]$s.Reason }
    }
}

function Format-JuicerConfigSummary {
    param([Parameter(Mandatory)][hashtable]$Config)
    $l = @()
    foreach ($id in $Config.Tweaks) { $l += '· ' + (Find-JuicerTweak $id).Title }
    foreach ($k in ($Config.Toggles.Keys | Sort-Object)) { $l += '· {0}: {1}' -f (Find-JuicerTweak $k).Title, $(if ($Config.Toggles[$k]) { 'sí' } else { 'no' }) }
    foreach ($n in $Config.Apps) {
        $app = Find-JuicerDebloatApp $n
        $l += '· Quitar ' + $app.Title + $(if ($app.Retired) { ' (puede que no se pueda volver a instalar)' } else { '' })
    }
    if ($Config.Dns) { $l += '· DNS: ' + (Get-JuicerDnsProviders)[$Config.Dns].Title }
    if ($Config.Unknown.Count -gt 0) { $l += ''; $l += 'Esta versión no conoce, y se ignora: ' + ($Config.Unknown -join ', ') }
    $l -join "`n"
}

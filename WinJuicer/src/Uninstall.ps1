# Taking Win Juicer off this PC. Undoing everything puts Windows back, but leaves what Win Juicer
# itself installed: its tasks, its copy in Program Files, the downloads of the one-line command and
# its data. Here everything is undone first and, only if all of it went back, those go too.
#
# The content protection is for good, and this does not change it: with it on, its task, its copy in
# Program Files, its registry key, the hosts block, the firewall rules and the policies are not
# touched, and it is checked before finishing that they are all in place.

# --- The tasks that go on after undoing ------------------------------------------------------

# The tasks that «Deshacer todo» does not take away, because they are not a change in the journal:
# they are turned on and off on their own. (The low latency audio one is: undoing removes it.)
function Get-JuicerActiveTasks {
    if (Test-JuicerUpkeep) { @{ Id = 'Upkeep'; What = 'la tarea que optimiza los juegos nuevos al iniciar sesión' } }
    if (Test-JuicerTuneWatch) { @{ Id = 'TuneWatch'; What = 'la tarea que vigila tu ajuste fino al iniciar sesión' } }
}

# The sentence about them for a confirmation, with its blank line in front; '' when there are none.
function Format-JuicerActiveTasks {
    param([object[]]$Tasks)
    $t = @($Tasks | Where-Object { $_ })
    if ($t.Count -eq 0) { return '' }
    "`n`nTambién $(if ($t.Count -eq 1) { 'sigue activa' } else { 'siguen activas' }) $(@($t | ForEach-Object { $_.What }) -join ' y ')."
}

# What to ask once everything is undone; '' when there is nothing to ask.
function Format-JuicerTasksOffConfirm {
    param([object[]]$Tasks)
    $t = @($Tasks | Where-Object { $_ })
    if ($t.Count -eq 0) { return '' }
    $many = $t.Count -gt 1
    "$(if ($many) { 'Siguen activas' } else { 'Sigue activa' }) $(@($t | ForEach-Object { $_.What }) -join ' y ').`n`n¿$(if ($many) { 'Las quito' } else { 'La quito' }) también? $(if ($many) { 'Puedes volver a activarlas' } else { 'Puedes volver a activarla' }) cuando quieras."
}

# Takes them away. Returns the ones that are still there, with Error; nothing when all went well.
function Disable-JuicerActiveTasks {
    param([object[]]$Tasks)
    foreach ($t in @($Tasks | Where-Object { $_ })) {
        $why = 'Windows no la ha quitado.'
        try {
            if ($t.Id -eq 'Upkeep') { Unregister-JuicerUpkeep } else { Unregister-JuicerTuneWatch }
        } catch {
            $why = "$_"
        }
        if (@(Get-JuicerActiveTasks | Where-Object { $_.Id -eq $t.Id }).Count -gt 0) {
            Write-JuicerLog "No se pudo quitar $($t.What): $why"
            @{ Id = $t.Id; What = $t.What; Error = $why }
        } else {
            Write-JuicerLog "Quitada $($t.What)"
        }
    }
}

# --- Uninstalling --------------------------------------------------------------------------------

# Where the one-line command leaves each version it downloads (build/winjuicer.ps1.in).
function Get-JuicerDownloadRoot { Join-Path $env:ProgramFiles 'WinJuicer-descarga' }

# Whether Path is that folder or something inside it.
function Test-JuicerInside {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Folder)
    $sep = [IO.Path]::DirectorySeparatorChar
    $p = [IO.Path]::GetFullPath($Path).TrimEnd($sep) + $sep
    $f = [IO.Path]::GetFullPath($Folder).TrimEnd($sep) + $sep
    $p.StartsWith($f, [StringComparison]::OrdinalIgnoreCase)
}

# What would go and what would stay, looked up without touching anything. Throws when the journal
# cannot be read: without it nothing can be undone, so nothing may be removed either.
#   Shield    the content protection is on: it and what it uses stay
#   Entries   the journal, to be undone
#   Tasks     Get-JuicerActiveTasks, plus Audio and Wifi when their helpers are there
#   Copy, Downloads, Data   the folders, or '' when there is none (or, with Shield, when it stays)
#   Own       the folder this Win Juicer was unzipped into, which is the person's: it is not removed
#   Lost      the content protection this PC had and has no more (Get-JuicerShieldLost), or null
function Get-JuicerUninstallPlan {
    $entries = Read-JuicerJournal
    $shield = [bool](Test-JuicerShield)
    $tasks = @(Get-JuicerActiveTasks)
    $audio = & (Get-JuicerBackend).AudioHelperState
    if ($audio -and $audio.Installed) { $tasks += @{ Id = 'Audio'; What = 'la tarea del audio de baja latencia' } }
    $wifi = & (Get-JuicerBackend).WifiHelperState
    if ($wifi -and $wifi.Installed) { $tasks += @{ Id = 'Wifi'; What = 'la tarea del wifi sin parones' } }
    $copy = Get-JuicerInstallDir
    $downloads = Get-JuicerDownloadRoot
    $own = ''
    if (-not (Test-JuicerInside $script:ModuleRoot $copy) -and -not (Test-JuicerInside $script:ModuleRoot $downloads)) { $own = $script:ModuleRoot }
    @{
        Shield = $shield
        Entries = @($entries)
        Tasks = $tasks
        Copy = $(if (-not $shield -and (Test-Path -LiteralPath $copy)) { $copy } else { '' })
        Downloads = $(if (Test-Path -LiteralPath $downloads) { $downloads } else { '' })
        Data = Get-JuicerHome
        Own = $own
        Lost = Get-JuicerShieldLost
    }
}

# What uninstalling will do, before doing it. KeepRecords: the journal and the log stay.
function Format-JuicerUninstallConfirm {
    param([Parameter(Mandatory)][hashtable]$Plan, [switch]$KeepRecords, [switch]$NoQuestion)
    $n = @($Plan.Entries).Count
    $lines = @()
    if ($n -gt 0) {
        $undo = @($Plan.Entries)
        [array]::Reverse($undo)
        $p = Format-JuicerPreviewLines $undo
        $lines += "Primero se deshace$(if ($n -eq 1) { ' tu cambio' } else { "n tus $n cambios, el más reciente primero" }):`n" + ($p.Lines -join "`n")
        if ($p.Note) { $lines += $p.Note }
        $lines += 'Si algo no se puede deshacer, no se borra nada: podrás volver a intentarlo.'
    } else {
        $lines += 'No hay cambios de Win Juicer que deshacer.'
    }
    $gone = @($Plan.Tasks | ForEach-Object { $_.What })
    if ($Plan.Copy) { $gone += "su copia ($($Plan.Copy))" }
    if ($Plan.Downloads) { $gone += "lo que descargó la orden de una línea ($($Plan.Downloads))" }
    $gone += "sus datos ($($Plan.Data)): ajustes de tus juegos, medidas (también las de tu red), portadas y la copia de los perfiles de NVIDIA$(if ($KeepRecords) { '; el diario y el registro se quedan' } elseif ($Plan.Shield) { '; el registro se queda' } else { ', con el diario y el registro' })"
    $lines += "Después se quita:`n" + (@($gone | ForEach-Object { "· $_" }) -join "`n")
    if ($Plan.Lost) { $lines += "$(Get-JuicerShieldLostText $Plan.Lost) Con los datos se borra también lo que hace falta para volver a ponerla como estaba: si la quieres, vuelve a ponerla antes de quitar Win Juicer." }
    $stay = @()
    if ($Plan.Shield) { $stay += 'La protección contra contenido adulto sigue puesta: es para siempre. Se quedan su tarea y su copia de Win Juicer en Archivos de programa, que la mantienen.' }
    $stay += 'Los programas que instalaste con winget (RivaTuner, por ejemplo), lo que limpiaste y los puntos de restauración.'
    if ($Plan.Own) { $stay += "La carpeta donde descomprimiste Win Juicer: bórrala tú después ($($Plan.Own))." }
    $lines += "Se queda como está:`n" + (@($stay | ForEach-Object { "· $_" }) -join "`n")
    "Se quitará Win Juicer de este PC.`n`n" + ($lines -join "`n`n") + $(if (-not $NoQuestion) { "`n`n¿Quitarlo?" })
}

# What is left for when this process ends (the folder it runs from, and the data, where the window
# still saves its size on closing), as a command for a hidden PowerShell. Pure. Folders go whole;
# Clear is a folder that stays, with only what is in Keep. Null when there is nothing to do.
function Get-JuicerUninstallCleanup {
    param([string[]]$Folders = @(), [string]$Clear = '', [string[]]$Keep = @(), [Parameter(Mandatory)][int]$ProcessId, [int]$Build = 22000, [string]$SystemRoot = $env:SystemRoot)
    $quote = { param($Text) "'" + ([string]$Text -replace "'", "''") + "'" }
    $steps = @()
    foreach ($f in @($Folders | Where-Object { $_ })) { $steps += "Remove-Item -LiteralPath $(& $quote $f) -Recurse -Force" }
    if ($Clear) {
        $names = (@($Keep | ForEach-Object { & $quote $_ }) -join ',')
        $steps += "Get-ChildItem -LiteralPath $(& $quote $Clear) -Force | Where-Object { `$n = `$_.Name; -not (@($names) | Where-Object { `$n -like `$_ }) } | Remove-Item -Recurse -Force"
    }
    if ($steps.Count -eq 0) { return $null }
    $script = "`$ErrorActionPreference = 'SilentlyContinue'; Wait-Process -Id $ProcessId -Timeout 900; Start-Sleep -Seconds 1; " + ($steps -join '; ')
    # No double quotes in it: the whole script goes inside a pair (a Windows path cannot have any).
    if ($script.Contains('"')) { throw 'Ruta no válida.' }
    $SystemRoot = $SystemRoot.TrimEnd('\')
    $ps = "$SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $tail = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"$script`""
    # Without a window: see Get-JuicerHiddenTaskCommand.
    if ($Build -lt 19041) { return @{ Execute = $ps; Argument = $tail } }
    @{ Execute = "$SystemRoot\System32\conhost.exe"; Argument = "--headless `"$ps`" $tail" }
}

# Starts it and forgets about it: it waits for this process on its own.
function Start-JuicerUninstallCleanup {
    param([Parameter(Mandatory)][hashtable]$Command)
    Start-Process -FilePath $Command.Execute -ArgumentList $Command.Argument -WorkingDirectory $env:SystemRoot -WindowStyle Hidden | Out-Null
}

# Undoes everything and takes Win Juicer away. Whoever calls asks first (Format-JuicerUninstallConfirm)
# and, when Ok, ends Win Juicer: the last folders go as soon as this process ends. Returns
#   Ok        false: something could not be undone or removed, and everything else is still there
#   Message   what happened, to show as it is
#   Results   one per undone change, as Undo-JuicerAll
function Invoke-JuicerUninstall {
    param([switch]$KeepRecords)
    try {
        $plan = Get-JuicerUninstallPlan
    } catch {
        return @{ Ok = $false; Results = @(); Message = "No se ha quitado nada, porque sin leer el diario de cambios no se pueden deshacer. $_" }
    }
    Write-JuicerLog 'Quitar Win Juicer: empieza'
    $results = @(Undo-JuicerAll)
    # The journal has the last word: whatever is still there has not gone back.
    $left = Read-JuicerJournalSafe
    $waiting = @($results | Where-Object { $_.Outcome -eq 'Pendiente' })
    $failed = @($results | Where-Object { $_.Outcome -notin 'Deshecho', 'NadaQueDeshacer', 'Pendiente' })
    if ($waiting.Count -gt 0 -or $failed.Count -gt 0 -or $left.Count -gt 0 -or $script:JournalReadError) {
        # Apps that Microsoft no longer offers will never come back: trying again gives the same answer, and
        # the way out is taking them off the list of Deshacer. Not for a failure that may work later.
        $gone = @($failed | Where-Object { [string]$_.Id -like 'app:?*' -and ((Test-JuicerAppGone $_.Id) -or ([string]$_.Message).Contains((Format-JuicerAppGone ([string]$_.Id).Substring(4)))) } | ForEach-Object { [string]$_.Id })
        $onlyGone = $gone.Count -gt 0 -and $gone.Count -eq $failed.Count -and $waiting.Count -eq 0
        $why = if ($waiting.Count -gt 0 -and $failed.Count -eq 0) {
            'Hay un juego abierto: ciérralo y vuelve a intentarlo.'
        } else {
            "Quedan cambios sin deshacer$(if ($failed.Count -gt 0) { ': ' + (@($failed | ForEach-Object { "$($_.Title) ($($_.Message))" }) -join '; ') }). Están en «Deshacer», para volver a intentarlo."
        }
        if ($onlyGone) {
            $why = "No se puede$(if ($gone.Count -gt 1) { 'n' }) reinstalar: $(@($failed | ForEach-Object { $_.Title }) -join ', '). Lo demás ya está deshecho. Si la$(if ($gone.Count -gt 1) { 's' }) quitas de la lista de Deshacer, podrás quitar Win Juicer: vuelve a intentarlo después."
        }
        Write-JuicerLog "Quitar Win Juicer: parado. $why"
        return @{ Ok = $false; Results = $results; Message = "Win Juicer no se ha quitado. $why"; Gone = $gone; OnlyGone = $onlyGone }
    }

    # The tasks before the files they run.
    $stuck = @(Disable-JuicerActiveTasks @($plan.Tasks | Where-Object { $_.Id -notin 'Audio', 'Wifi' }))
    try {
        $audio = & (Get-JuicerBackend).AudioHelperState
        if ($audio -and $audio.Installed) { & (Get-JuicerBackend).AudioHelperRemove }
    } catch {
        $stuck += @{ Id = 'Audio'; What = 'la tarea del audio de baja latencia'; Error = "$_" }
    }
    try {
        $wifi = & (Get-JuicerBackend).WifiHelperState
        if ($wifi -and $wifi.Installed) { & (Get-JuicerBackend).WifiHelperRemove }
    } catch {
        $stuck += @{ Id = 'Wifi'; What = 'la tarea del wifi sin parones'; Error = "$_" }
    }
    if ($stuck.Count -gt 0) {
        return @{ Ok = $false; Results = $results; Message = "Tus cambios están deshechos, pero no se pudo quitar $(@($stuck | ForEach-Object { "$($_.What) ($($_.Error))" }) -join '; '). El resto de Win Juicer sigue en su sitio: vuelve a intentarlo." }
    }

    $downloads = [string]$plan.Downloads
    if ($plan.Shield) {
        # Something undone (the DNS) may be something the protection keeps: back now, not at its next
        # round. And its copy has to be whole before the one this runs from goes away.
        try { [void](Repair-JuicerShield) } catch { Write-JuicerLog "Quitar Win Juicer: la protección se revisará en su próxima vuelta: $_" }
        try { [void](Install-JuicerCopy) } catch { Write-JuicerLog "Quitar Win Juicer: no se pudo poner al día la copia de la protección: $_" }
        if (-not (Test-JuicerCopyComplete (Get-JuicerInstallDir))) { $downloads = '' }
    }
    # The folder of the scripts that run at sign-in, in the person's profile: empty by now, unless it holds something of theirs.
    $profileDir = Get-JuicerTuneWatchDir
    try {
        if ((Test-Path -LiteralPath $profileDir) -and [IO.Directory]::GetFileSystemEntries($profileDir).Count -eq 0) { [IO.Directory]::Delete($profileDir) }
    } catch {
        Write-JuicerLog "Quitar Win Juicer: no se pudo borrar ${profileDir}: $_"
    }

    $records = @()
    if ($KeepRecords -or $plan.Shield) { $records += 'registro*.log' }
    if ($KeepRecords) { $records += 'diario*.json' }
    # How the protection is put, for when Windows goes back to a point from before it.
    if ($plan.Shield) { $records += 'proteccion.json' }
    $folders = @($(if (-not $plan.Shield) { [string]$plan.Copy }), $downloads)
    $clear = ''
    if ($records.Count -gt 0) { $clear = $plan.Data } else { $folders += $plan.Data }
    $manual = @($folders | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    Write-JuicerLog 'Quitar Win Juicer: todo deshecho y sin tareas; lo demás se borra al cerrar'
    try {
        $command = Get-JuicerUninstallCleanup -Folders $folders -Clear $clear -Keep $records -ProcessId $PID -Build (Get-JuicerWindowsBuild)
        if ($command) { Start-JuicerUninstallCleanup $command }
    } catch {
        return @{ Ok = $false; Results = $results; Message = "Tus cambios están deshechos y sus tareas, quitadas, pero sus carpetas no se pudieron borrar ($_). Puedes borrarlas tú: $(@($manual + @($clear | Where-Object { $_ })) -join '; ')." }
    }
    $text = "Win Juicer se ha quitado de este PC$(if ($results.Count -gt 0) { ', con sus cambios deshechos' }). Sus carpetas se borran en cuanto se cierre."
    if ($plan.Shield) { $text += "`n`nLa protección contra contenido adulto sigue puesta: es para siempre." }
    if ($plan.Own) { $text += "`n`nQueda la carpeta donde lo descomprimiste: bórrala tú ($($plan.Own))." }
    if ($KeepRecords) { $text += "`n`nEl diario y el registro se quedan en $($plan.Data)." }
    @{ Ok = $true; Results = $results; Message = $text }
}

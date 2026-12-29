# Keeping games optimized with Win Juicer closed. At every sign-in a task
# optimizes the games installed since the last time and, if the monitor, its
# refresh rate or how it is used changed, recalculates the frame pacer.
#
# Writing NVIDIA's driver profiles needs an administrator, so the task runs
# elevated. That is only safe if what it runs cannot be changed by anyone
# else: Win Juicer copies itself to Program Files, writable only by
# administrators, and the task runs that copy, never the one in %TEMP% that
# the one-line launcher uses.

$script:UpkeepTask = 'Win Juicer - mantener juegos'

function Get-JuicerInstallDir { Join-Path $env:ProgramFiles 'WinJuicer' }
function Get-JuicerUpkeepPath { Join-Path (Get-JuicerHome) 'mantener.json' }

# Lost: 'Ocupado' when the file could not be read now, 'Dañado' when what is in it is not right. In
# both cases which games had been seen is not known, and an empty list would pass for «none»: every
# installed game would look new and be optimized without anybody asking.
function Read-JuicerUpkeepState {
    $p = Get-JuicerUpkeepPath
    $s = @{ Seen = @(); Signature = ''; Lost = '' }
    if (Test-Path -LiteralPath $p) {
        try {
            $text = Read-JuicerText $p
        } catch {
            Write-JuicerLog "mantener.json no se puede leer ahora: $_"
            $s.Lost = 'Ocupado'
            return $s
        }
        try {
            $d = ConvertTo-JuicerHashtable ($text | ConvertFrom-Json)
            $s.Seen = @($d.Seen | Where-Object { $_ })
            $s.Signature = [string]$d.Signature
        } catch {
            Write-JuicerLog "mantener.json dañado, se empieza de nuevo con los juegos que hay: $_"
            $s.Lost = 'Dañado'
        }
    }
    $s
}

function Save-JuicerUpkeepState {
    param([hashtable]$State)
    Write-JuicerTextAtomic (Get-JuicerUpkeepPath) (ConvertTo-JuicerJson @{ Seen = @($State.Seen); Signature = [string]$State.Signature })
}

# What the FPS limits depend on: change any of it and they are recalculated.
function Get-JuicerLimitSignature {
    param([hashtable]$Monitor)
    if (-not $Monitor) { return '' }
    '{0}|{1}|{2}' -f [int]$Monitor.Display.Hz, (Resolve-JuicerMonitorUse $Monitor), (Get-JuicerMonitorKey $Monitor)
}

# Which games are new to the upkeep and whether the limits need redoing.
function Get-JuicerUpkeepPlan {
    param([object[]]$Games, [string[]]$Seen, [string]$Signature, [string]$LastSignature, [bool]$HasLimits)
    @{
        New = @($Games | Where-Object { $Seen -notcontains $_.Id })
        Recalc = $HasLimits -and $Signature -and $LastSignature -and $Signature -ne $LastSignature
    }
}

# One run: what the sign-in task does, also -Mantener. Returns the results.
function Invoke-JuicerUpkeep {
    param([switch]$Quiet)
    # The content protection as well, its task included: one deleted by hand
    # comes back at the next sign-in.
    try { [void](Repair-JuicerShield) } catch { Write-JuicerLog "Mantener: no se pudo revisar la protección: $_" }
    # Tasks of an older version that still open a window at sign-in.
    Repair-JuicerTaskWindows
    # What Windows has undone since: only logged, never put back behind the user's back.
    try {
        # The caps the driver wiped are put back below, so they are not «only logged».
        $drift = @(Get-JuicerDrift | Where-Object { $_.Kind -ne 'Fps' })
        if ($drift.Count -gt 0) {
            $sum = Format-JuicerDriftSummary $drift
            Write-JuicerLog ('Mantener: {0}: {1}. {2} con -Revisar -Si.' -f $sum.Title, (($drift | ForEach-Object { $_.Id }) -join ', '), $(if ($sum.OnlyNew) { 'Se completan' } else { 'Se vuelven a aplicar' }))
        }
    } catch { Write-JuicerLog "Mantener: no se pudo revisar lo que ya no está puesto: $_" }
    $state = Read-JuicerUpkeepState
    # Hidden games (the ones marked «no es un juego») stay out of the setup but go into Seen:
    # otherwise un-hiding one later makes it look new and the frame pacer lands on it unasked.
    $everything = @(Get-JuicerGames -KeepNew -IncludeHidden)
    $games = @($everything | Where-Object { -not $_.Hidden })
    $monitor = $null
    try { $monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Mantener: sin monitor: $_" }
    $sig = Get-JuicerLimitSignature $monitor
    $plan = Get-JuicerUpkeepPlan $games $state.Seen $sig $state.Signature (@(Get-JuicerFpsLimits).Count -gt 0)
    if ($state.Lost) { $plan.New = @() }
    $results = @()
    # What waited for a game to close, and what an older recipe left behind.
    $results += @(Invoke-JuicerPacerPending $monitor)
    $results += @(Repair-JuicerGameSetups)
    # What a clean driver install (or a reset of its profiles) took away: the caps are
    # ours and cost nothing to put back; an open game waits for its close, as always.
    $restored = @()
    try { $restored = @(Restore-JuicerWipedFpsLimits $monitor) } catch { Write-JuicerLog "Mantener: no se pudieron volver a poner los límites de FPS: $_" }
    $results += $restored
    if ($plan.Recalc) { $results += @(Update-JuicerFpsLimits $monitor) }
    $hasBackend = $false
    if ($plan.New.Count -gt 0 -and (Get-JuicerFpsBackend)) {
        $hasBackend = $true
        $results += @(Invoke-JuicerGameSetup $plan.New 'Recomendado' -Monitor $monitor)
    }
    # A new game stays unseen (so the next run retries it) when there was no FPS backend yet
    # or its setup errored; marking it seen would skip it for good.
    $failed = @($plan.New | Where-Object {
            $id = "juego:$($_.ExeName)"
            -not $hasBackend -or @($results | Where-Object { $_.Id -eq $id -and $_.Outcome -eq 'Error' }).Count -gt 0
        } | ForEach-Object { $_.Id })
    $state.Seen = @($everything | Where-Object { $failed -notcontains $_.Id } | ForEach-Object { $_.Id })
    if ($sig) { $state.Signature = $sig }
    # Only busy: what it holds is still right, for the next time.
    if ($state.Lost -ne 'Ocupado') { Save-JuicerUpkeepState $state }
    # A game that started failing after it was optimized gets its changes taken away.
    $safety = Update-JuicerGameSafety $games
    $ok = @($results | Where-Object { $_.Outcome -eq 'Aplicado' })
    $msg = @()
    # A new game with an anti-cheat is not paced by RivaTuner (Invoke-JuicerGameSetup says NoAplica): it was left alone, not optimized.
    $left = @($results | Where-Object { $_.Outcome -eq 'NoAplica' } | ForEach-Object { $_.Id })
    $alone = @($plan.New | Where-Object { $left -contains "juego:$($_.ExeName)" -and -not (Get-JuicerGameSafe $_.ExeName) })
    # Nor is one that runs with a program shared with others (Minecraft (Java)), and that is another reason.
    $shared = @($alone | Where-Object { Test-JuicerSharedExe $_.ExeName })
    $anti = @($alone | Where-Object { -not (Test-JuicerSharedExe $_.ExeName) })
    # Only what was set up: not a game left for the next run (no FPS engine yet, or its setup failed).
    $done = @($plan.New | Where-Object { $failed -notcontains $_.Id -and -not (Get-JuicerGameSafe $_.ExeName) -and $left -notcontains "juego:$($_.ExeName)" })
    if ($done.Count -gt 0) { $msg += 'Juegos nuevos optimizados: ' + (($done | ForEach-Object { $_.Name }) -join ', ') + '.' }
    if ($anti.Count -gt 0) { $msg += 'Sin frame pacer por su antitrampas (RivaTuner se inyecta): ' + (($anti | ForEach-Object { $_.Name }) -join ', ') + '. Usa el límite de FPS del propio juego.' }
    foreach ($g in $shared) { $msg += "$($g.Name) queda sin frame pacer: usa el límite de FPS del propio juego." }
    if ($plan.Recalc) { $msg += 'Ha cambiado tu monitor o cómo lo usas: frame pacer recalculado.' }
    $back = @($restored | Where-Object { $_.Outcome -eq 'Aplicado' })
    if ($back.Count -gt 0) { $msg += 'El driver borró el límite de {0}: Win Juicer lo ha vuelto a poner.' -f $(if ($back.Count -eq 1) { '1 juego' } else { "$($back.Count) juegos" }) }
    foreach ($p in @($safety.Protected)) { $msg += "$($p.Name) falló después de optimizarlo: Win Juicer le ha quitado sus cambios por si eran la causa." }
    Write-JuicerLog ('Mantener: {0} nuevos, recalcular {1}, {2} cambios' -f $plan.New.Count, $plan.Recalc, $ok.Count)
    if ($msg.Count -gt 0 -and -not $Quiet) { Show-JuicerToast ($msg -join ' ') }
    $results
}

function Show-JuicerToast {
    param([string]$Text)
    try {
        $manager = 'Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime' -as [type]
        $xmlType = 'Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime' -as [type]
        $toastType = 'Windows.UI.Notifications.ToastNotification, Windows.UI.Notifications, ContentType = WindowsRuntime' -as [type]
        if (-not $manager -or -not $xmlType -or -not $toastType) { throw 'Sin notificaciones de Windows en esta PowerShell.' }
        $x = New-Object $xmlType
        $x.LoadXml('<toast><visual><binding template="ToastGeneric"><text>Win Juicer</text><text>' + [Security.SecurityElement]::Escape($Text) + '</text></binding></visual></toast>')
        $manager::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe').Show($toastType::new($x))
    } catch {
        Write-JuicerLog "Aviso sin mostrar ($_): $Text"
    }
}

# --- The protected copy and the task ------------------------------------------------

# Two tasks run this copy, one of them as SYSTEM: the one that keeps the content protection. So it is
# always whole (the task may start at any instant) and it never goes back to an older version, which
# is what an old zip opened by chance would do.

# What the copy has besides src. version.txt goes last: an update cut halfway is still the old
# version, and is done again the next time.
$script:CopyRootFiles = 'README.md', 'NOVEDADES.md', 'WinJuicer.cmd', 'WinJuicer.psm1', 'WinJuicer.ps1', 'version.txt'

# Whether the copy in that folder has everything it needs to run: the entry point and every file its
# own WinJuicer.psm1 loads (it skips the missing ones without a word). Source: the folder with them.
function Test-JuicerCopyComplete {
    param([Parameter(Mandatory)][string]$Dir, [string]$Source = 'src')
    $module = Join-Path $Dir 'WinJuicer.psm1'
    if (-not (Test-Path -LiteralPath $module)) { return $false }
    try {
        $list = [regex]::Match((Read-JuicerText $module), 'foreach \(\$file in (?<names>[^)]+)\)').Groups['names'].Value
        $files = @([regex]::Matches($list, "'(\w+)'") | ForEach-Object { Join-Path $Source "$($_.Groups[1].Value).ps1" })
        if ($files.Count -eq 0) { return $false }
        foreach ($f in @('WinJuicer.ps1') + $files) {
            $info = New-Object IO.FileInfo (Join-Path $Dir $f)
            if (-not $info.Exists -or $info.Length -eq 0) { return $false }
        }
        $true
    } catch {
        Write-Verbose "No se pudo revisar la copia de ${Dir}: $_"
        $false
    }
}

# The files of a copy, by their path inside it, with the SHA256 of each one.
function Get-JuicerCopyHashes {
    param([Parameter(Mandatory)][string]$Dir)
    $source = Join-Path $Dir 'src'
    $files = @($script:CopyRootFiles)
    if (Test-Path -LiteralPath $source) { $files += @(Get-ChildItem -LiteralPath $source -Filter '*.ps1' -File | ForEach-Object { Join-Path 'src' $_.Name }) }
    $hashes = @{}
    foreach ($f in $files) {
        $path = Join-Path $Dir $f
        if (Test-Path -LiteralPath $path) { $hashes[$f] = (Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash }
    }
    $hashes
}

# Whether that folder holds those files exactly: none different, none missing and none left over.
function Test-JuicerCopySame {
    param([Parameter(Mandatory)][hashtable]$Hashes, [Parameter(Mandatory)][string]$Dir)
    try { $there = Get-JuicerCopyHashes $Dir } catch { return $false }
    if ($there.Count -ne $Hashes.Count) { return $false }
    foreach ($f in $Hashes.Keys) { if ($there[$f] -ne $Hashes[$f]) { return $false } }
    $true
}

# A folder to another name, or a file over the one there is, on the same disk: one single step for
# whoever is looking. An antivirus may have something open for a moment: it insists.
function Move-JuicerItem {
    param([Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string]$To, [int]$Tries = 5)
    for ($n = 1; ; $n++) {
        try {
            if ([IO.Directory]::Exists($From)) { [IO.Directory]::Move($From, $To) }
            elseif ([IO.File]::Exists($To)) { [IO.File]::Replace($From, $To, [NullString]::Value) }
            else { [IO.File]::Move($From, $To) }
            return
        } catch {
            if ($n -ge $Tries -or -not (Test-JuicerFileBusy $_)) { throw }
            Start-Sleep -Milliseconds 200
        }
    }
}

# An update cut halfway (a power cut) can leave the copy without src and the previous one next to it,
# as src.viejo: back to its place. WinJuicer.ps1 does the same on its own, for the tasks.
function Restore-JuicerCopySource {
    param([Parameter(Mandatory)][string]$Dir)
    $live = Join-Path $Dir 'src'
    $old = Join-Path $Dir 'src.viejo'
    if (-not (Test-Path -LiteralPath $old) -or (Test-JuicerCopyComplete $Dir) -or -not (Test-JuicerCopyComplete $Dir 'src.viejo')) { return }
    if (Test-Path -LiteralPath $live) { Remove-Item -LiteralPath $live -Recurse -Force -ErrorAction Stop }
    Move-JuicerItem $old $live
    Write-JuicerLog "La copia de Program Files estaba a medias: recuperada la anterior ($Dir)"
}

# The tool's own files, from wherever it is running, into Program Files. Returns that folder, also
# when what is there stays: because it is the same, or because it is newer.
function Install-JuicerCopy {
    $src = $script:ModuleRoot
    $dst = Get-JuicerInstallDir
    if ((Resolve-Path -LiteralPath $src).ProviderPath.TrimEnd('\') -eq $dst.TrimEnd('\')) { return $dst }
    # Two copies of Win Juicer opening at once take turns. If the turn does not come it goes ahead:
    # the protection must not wait for this.
    $lock = $null
    try { $lock = Enter-JuicerLock 'copia' } catch { Write-JuicerLog "Copia de Program Files: sin esperar el turno: $_" }
    try {
        try { Restore-JuicerCopySource $dst } catch { Write-JuicerLog "No se pudo recuperar la copia anterior de Program Files: $_" }
        $complete = Test-JuicerCopyComplete $dst
        $mine = Get-JuicerVersion
        $theirs = Get-JuicerVersion $dst
        if ($complete -and $mine -and $mine -ne 'dev' -and (Test-JuicerNewerVersion $theirs $mine)) {
            Write-JuicerLog "La copia protegida es más nueva ($theirs) que esta ($mine): se deja"
            return $dst
        }
        $want = Get-JuicerCopyHashes $src
        if ($complete -and (Test-JuicerCopySame $want $dst)) { return $dst }

        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        $live = Join-Path $dst 'src'
        $old = Join-Path $dst 'src.viejo'
        $stage = Join-Path $dst 'src.nuevo'
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Stop }
        New-Item -ItemType Directory -Path (Join-Path $stage 'src') -Force | Out-Null
        try {
            # Everything next to it first, and checked: a copy that fails (disk full, a file in use) changes nothing.
            foreach ($f in @($want.Keys)) { Copy-Item -LiteralPath (Join-Path $src $f) -Destination (Join-Path $stage $f) -Force -ErrorAction Stop }
            if (-not (Test-JuicerCopySame $want $stage)) { throw 'Los archivos no se copiaron enteros.' }
            # The swap: two changes of name, so a task that starts now finds the old src or the new one.
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction Stop }
            $had = Test-Path -LiteralPath $live
            if ($had) { Move-JuicerItem $live $old }
            try {
                Move-JuicerItem (Join-Path $stage 'src') $live
            } catch {
                $why = $_
                if ($had) { Move-JuicerItem $old $live }
                throw $why
            }
            foreach ($f in $script:CopyRootFiles) {
                $target = Join-Path $dst $f
                if ($want.ContainsKey($f)) {
                    Move-JuicerItem (Join-Path $stage $f) $target
                } elseif (Test-Path -LiteralPath $target) {
                    # A development copy has no version.txt: the one there would say it is a version it is not.
                    Remove-Item -LiteralPath $target -Force -ErrorAction Stop
                }
            }
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue }
        } catch {
            # Thrown again on purpose: see Enter-JuicerLock.
            throw
        } finally {
            if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $dst
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

function Test-JuicerUpkeep {
    if (-not (Test-JuicerWindows)) { return $false }
    $null -ne (Get-ScheduledTask -TaskName $script:UpkeepTask -ErrorAction SilentlyContinue)
}

# Starting it marks the games there are now as seen: from here on, the new
# ones. «Optimizar los marcados» is for the ones already installed.
function Register-JuicerUpkeep {
    if (-not (Test-JuicerWindows)) { return }
    $user = Get-JuicerTaskUser
    $dir = Install-JuicerCopy
    $state = Read-JuicerUpkeepState
    # Hidden ones included, so un-hiding one later does not make it «new».
    $state.Seen = @(Get-JuicerGames -KeepNew -IncludeHidden | ForEach-Object { $_.Id })
    $m = $null
    try { $m = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
    $state.Signature = Get-JuicerLimitSignature $m
    Save-JuicerUpkeepState $state
    $action = New-JuicerHiddenTaskAction -Script (Join-Path $dir 'WinJuicer.ps1') -Arguments '-Mantener'
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = 'PT2M'
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName $script:UpkeepTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'Optimiza los juegos nuevos y recalcula el frame pacer si cambia el monitor (Win Juicer).' -Force | Out-Null
    Write-JuicerLog "Mantenimiento de juegos activado: $dir"
    Repair-JuicerTaskWindows
}

function Unregister-JuicerUpkeep {
    if (Test-JuicerUpkeep) { Unregister-ScheduledTask -TaskName $script:UpkeepTask -Confirm:$false }
    $dir = Get-JuicerInstallDir
    # Only the copy this task used; nothing else lives there. The content
    # protection's task runs from it too: then it stays.
    if ($env:ProgramFiles -and -not (Test-JuicerShield) -and (Test-Path -LiteralPath (Join-Path $dir 'WinJuicer.psm1'))) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath (Get-JuicerUpkeepPath) -Force -ErrorAction SilentlyContinue
}

# Called when Win Juicer opens elevated: the protected copy follows the
# version in use, so the task never runs an old one. And the protection's task
# runs it now: what a new version fixes in the protection reaches the PC as
# soon as it opens, not at the next round of 15 minutes.
function Update-JuicerCopy {
    if ((Test-JuicerUpkeep) -or (Test-JuicerShield)) {
        try {
            [void](Install-JuicerCopy)
        } catch {
            Write-JuicerLog "No se pudo actualizar la copia de Program Files: $_"
            # The one there still protects, if it is whole; without its files, its task can do nothing.
            if (-not (Test-JuicerCopyComplete (Get-JuicerInstallDir))) { return }
        }
    }
    if (-not (Test-JuicerShield)) { return }
    # Switched off or gone, it cannot put itself back: here it is made again.
    if (-not (Test-JuicerShieldTask)) {
        try { [void](Repair-JuicerShieldTask) } catch { Write-JuicerLog "Protección: no se pudo crear su tarea: $_" }
    }
    if (Test-JuicerShieldTask) {
        try { Start-ScheduledTask -TaskName $script:ShieldTask -ErrorAction Stop } catch { Write-JuicerLog "Protección: su tarea no se pudo poner en marcha ahora: $_" }
    }
}

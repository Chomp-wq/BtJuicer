# Safe storage and undo: two copies of Win Juicer at once, files that cannot be read for a moment,
# damaged files, what a new version adds to a tweak already applied, and undoing with the game open.
# Every test works on the in-memory machine and the throwaway home of Initialize-JuicerTest.

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    # Changing owners needs a disposable Windows (CI) and an administrator.
    $script:RealAdmin = $OnWindows -and $env:WINJUICER_PRUEBAS_REALES -eq '1' -and
        (New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Wj = Get-Module WinJuicer
    $script:TestKey = 'HKCU\Software\WinJuicerPrueba'

    # The files these tests write in the home, and nothing else.
    function Clear-DataFile {
        foreach ($n in 'diario.json', 'diario.1.json', 'diario.dañado.json', 'frame-pacer.json', 'frame-pacer.json.dañado', 'juegos.json', 'juegos.json.dañado', 'componentes-pendientes.json', 'carpeta-apartada.txt') {
            Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -ErrorAction SilentlyContinue
        }
    }

    function New-DataTweak {
        param([string]$Id, [object[]]$Actions, [string]$Title = 'Prueba')
        @{ Id = $Id; Title = $Title; Category = 'Juegos'; Level = 0; Impact = 'Bajo'; Reboot = 'No'; What = 'x'; Gain = 'x'; Cost = 'x'; Actions = $Actions }
    }

    function New-DataReg {
        param([string]$Name, [int]$Value = 1)
        @{ Type = 'Registry'; Path = $script:TestKey; Name = $Name; Value = $Value }
    }

    # The ids in the journal, as another process would read them now.
    function Get-DataIds {
        $all = Read-JuicerJournal
        @($all | ForEach-Object { $_.Id })
    }

    # The file open by someone who shares it with nobody (an antivirus, another program).
    function Open-DataFile {
        param([string]$Path)
        New-Object IO.FileStream ($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    }
}

Describe 'Dos copias de Win Juicer a la vez' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach {
        & $Wj { $script:LockTimeoutSec = 15 }
        Clear-DataFile
    }

    It 'lo que otra copia apunta mientras esta deshace no se pierde: <Que>' -ForEach @(
        @{ Que = 'un ajuste entero' }
        @{ Que = 'una sola parte' }
        @{ Que = 'lo que el ajuste ya no usa' }
    ) {
        [void](Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'), (New-DataReg 'Dos'))))
        # Putting back an app or a Windows feature can take minutes: the other copy saves meanwhile.
        Mock -ModuleName WinJuicer Restore-JuicerActionState {
            $j = Read-JuicerJournal
            if (-not (Get-JuicerJournalEntry $j 'otra.copia')) {
                [void]$j.Add(@{ Id = 'otra.copia'; Title = 'Otra'; Category = 'Juegos'; Reboot = 'No'; AppliedAt = '2026-01-01T00:00:00'; Actions = @(@{ Type = 'Registry'; Id = 'reg|hkcu\x|y'; Path = 'HKCU\x'; Name = 'y' }) })
                Save-JuicerJournal $j
            }
        }
        if ($Que -eq 'un ajuste entero') {
            (Undo-JuicerTweak 'prueba.uno').Outcome | Should -Be 'Deshecho'
            Get-DataIds | Should -Be @('otra.copia')
        } else {
            if ($Que -eq 'una sola parte') {
                Undo-JuicerCapture 'prueba.uno' "reg|$($TestKey.ToLowerInvariant())|dos" | Should -BeTrue
            } else {
                @(Remove-JuicerStaleCaptures (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno')))).Count | Should -Be 1
            }
            Get-DataIds | Should -Be @('prueba.uno', 'otra.copia')
            $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'prueba.uno'
            @($e.Actions | ForEach-Object { $_.Name }) | Should -Be @('Uno')
            # What is no longer Win Juicer's is not something Windows can undo.
            @($e.Recipe).Count | Should -Be 1
        }
    }

    It 'dos que apuntan cambios a la vez los guardan todos' {
        $code = {
            param($Psm1, $Prefix, $Count)
            Import-Module $Psm1
            for ($k = 1; $k -le $Count; $k++) {
                $id = "reg|hkcu\$Prefix|$k"
                [void](Add-JuicerJournalCaptures @{ Id = "$Prefix.$k"; Title = 'x'; Category = 'x'; Reboot = 'No' } @(@{ Type = 'Registry'; Id = $id; Path = "HKCU\$Prefix"; Name = "$k" }) @($id))
                Start-Sleep -Milliseconds 20
            }
        }
        $psm1 = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1'
        $jobs = @(foreach ($prefix in 'a', 'b') {
                $ps = [powershell]::Create()
                [void]$ps.AddScript($code.ToString()).AddArgument($psm1).AddArgument($prefix).AddArgument(12)
                @{ Ps = $ps; Run = $ps.BeginInvoke() }
            })
        try {
            foreach ($job in $jobs) {
                [void]$job.Ps.EndInvoke($job.Run)
                @($job.Ps.Streams.Error | ForEach-Object { "$_" }) | Should -BeNullOrEmpty
            }
        } finally {
            foreach ($job in $jobs) { $job.Ps.Dispose() }
        }
        @(Get-DataIds).Count | Should -Be 24
        @(Get-ChildItem -LiteralPath (Get-JuicerHome) -Filter '*.tmp').Count | Should -Be 0
    }

    It 'el candado se puede pedir dos veces desde el mismo sitio; los demás esperan a que se suelte' {
        $first = Enter-JuicerLock 'prueba'
        try {
            $again = Enter-JuicerLock 'prueba'
            Exit-JuicerLock $again
            # Still held: letting go of the inner one is not letting go.
            { Open-DataFile $first } | Should -Throw
        } finally {
            Exit-JuicerLock $first
        }
        $other = Open-DataFile $first
        try {
            { Enter-JuicerLock 'prueba' -TimeoutSec 1 } | Should -Throw '*Otra copia de Win Juicer está guardando cambios*'
        } finally {
            $other.Dispose()
        }
        $free = Enter-JuicerLock 'prueba' -TimeoutSec 1
        Exit-JuicerLock $free
    }

    It 'si no puede apuntar cómo estaba, no cambia nada' {
        & $Wj { $script:LockTimeoutSec = 1 }
        $other = Open-DataFile (Join-Path (Get-JuicerHome) 'diario.lock')
        try {
            $r = Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno')))
        } finally {
            $other.Dispose()
        }
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*No se cambió nada*Otra copia de Win Juicer*'
        Read-JuicerReg $TestKey 'Uno' | Should -BeNullOrEmpty
        @(Get-DataIds).Count | Should -Be 0
    }

    It 'si lo ha devuelto pero no puede guardar el diario, lo dice y se puede repetir' {
        [void](Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'))))
        & $Wj { $script:LockTimeoutSec = 1 }
        $other = Open-DataFile (Join-Path (Get-JuicerHome) 'diario.lock')
        try {
            $r = Undo-JuicerTweak 'prueba.uno'
        } finally {
            $other.Dispose()
        }
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*ya está como antes*'
        Read-JuicerReg $TestKey 'Uno' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'prueba.uno').Outcome | Should -Be 'Deshecho'
        @(Get-DataIds).Count | Should -Be 0
    }

    It 'lo que se guarda mientras se copian los perfiles de NVIDIA no se pierde' {
        $M.Backend.NvBackup = {
            $s = Read-JuicerPacer
            $s.Engine = 'rtss'
            Save-JuicerPacer $s
            'nvdrsdb0.bin'
        }
        & $Wj { Backup-JuicerNvProfilesOnce }
        $s = Read-JuicerPacer
        $s.Engine | Should -Be 'rtss'
        $s.NvBackup.Date | Should -Not -BeNullOrEmpty
    }

    It 'ocultar un juego o cambiar su .exe mientras se buscan los juegos no se pierde' {
        $exeA = Join-Path $TestDrive 'a.exe'
        $exeB = Join-Path $TestDrive 'b.exe'
        [IO.File]::WriteAllText($exeA, 'x')
        [IO.File]::WriteAllText($exeB, 'x')
        $folder = [string]$TestDrive
        $slow = {
            Set-JuicerGameHidden 'steam:9' $true
            Set-JuicerGameExe 'steam:1' $exeB
            @{ Id = 'steam:1'; Name = 'Juego'; Launcher = 'Steam'; Dir = $folder; Exe = $exeA }
        }.GetNewClosure()
        @(Get-JuicerGames -Collectors @($slow)).Count | Should -Be 1
        $s = Read-JuicerLibraryState
        $s.Hidden | Should -Contain 'steam:9'
        $s.Exe['steam:1'] | Should -Be $exeB
        $s.Known | Should -Be @('steam:1')
    }

    It 'los componentes que esperan un reinicio se apuntan sin pisar los otros, y no poder apuntarlo no es un fallo' {
        Mock -ModuleName WinJuicer Get-WinBootId { 'arranque' }
        Mock -ModuleName WinJuicer Invoke-WinNative { [pscustomobject]@{ Code = 3010; Output = '' } }
        & $Wj { Set-WinFeature 'Uno' $true; Set-WinFeature 'Dos' $false }
        $p = & $Wj { Get-WinPendingFeatures }
        $p.Features['Uno'] | Should -BeTrue
        $p.Features['Dos'] | Should -BeFalse
        $p.Features.Count | Should -Be 2
        & $Wj { $script:LockTimeoutSec = 1 }
        $other = Open-DataFile (Join-Path (Get-JuicerHome) 'componentes.lock')
        try {
            # Windows has already changed it: throwing here would undo it halfway.
            { & $Wj { Set-WinFeature 'Tres' $true } } | Should -Not -Throw
        } finally {
            $other.Dispose()
        }
    }
}

Describe 'Un fichero ocupado no es un fichero dañado' -Skip:(-not $OnWindows) {
    # Only Windows refuses to open a file another program does not share.
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach { Clear-DataFile }

    It '<File> ocupado: se dice, y el fichero se queda donde está' -ForEach @(
        @{ File = 'frame-pacer.json'; Reader = 'Read-JuicerPacer' }
        @{ File = 'juegos.json'; Reader = 'Read-JuicerLibraryState' }
        @{ File = 'diario.json'; Reader = 'Read-JuicerJournal' }
    ) {
        $path = Join-Path (Get-JuicerHome) $File
        [IO.File]::WriteAllText($path, '{ "Version": 1, "Entries": [] }')
        $busy = Open-DataFile $path
        try {
            $msg = try { [void](& $Reader); '' } catch { "$_" }
        } finally {
            $busy.Dispose()
        }
        $msg | Should -BeLike "*No se pudo leer*$File*"
        $msg | Should -Not -BeLike '*dañado*'
        [IO.File]::ReadAllText($path) | Should -Be '{ "Version": 1, "Entries": [] }'
        Test-Path -LiteralPath "$path.dañado" | Should -BeFalse
    }

    It 'un diario ocupado no se cambia por la copia, que es más vieja' {
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() })
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() }, @{ Id = 'b'; Title = 'B'; Actions = @() })
        $busy = Open-DataFile (Get-JuicerJournalPath)
        try {
            [void](Read-JuicerJournalSafe)
            $kind = & $Wj { $script:JournalReadKind }
            $r = Restore-JuicerJournal
        } finally {
            $busy.Dispose()
        }
        $kind | Should -Be 'Ocupado'
        $r.Ok | Should -BeFalse
        Get-DataIds | Should -Be @('a', 'b')
        Test-Path -LiteralPath (Get-JuicerJournalAsidePath) | Should -BeFalse
    }

    It 'espera un momento a que lo suelten en vez de rendirse' {
        $path = Join-Path $TestDrive 'ocupado.txt'
        [IO.File]::WriteAllText($path, 'uno')
        $busy = Open-DataFile $path
        $ps = [powershell]::Create()
        try {
            [void]$ps.AddScript('param($s) Start-Sleep -Milliseconds 150; $s.Dispose()').AddArgument($busy)
            $run = $ps.BeginInvoke()
            Read-JuicerText $path -Tries 50 | Should -Be 'uno'
            [void]$ps.EndInvoke($run)
        } finally {
            $busy.Dispose()
            $ps.Dispose()
        }
    }

    It 'si no puede sustituir el fichero, queda el de antes y ningún resto' {
        $path = Join-Path $TestDrive 'sustituir.txt'
        Write-JuicerTextAtomic $path 'uno'
        $busy = Open-DataFile $path
        try {
            { Write-JuicerTextAtomic $path 'dos' -Tries 1 } | Should -Throw
        } finally {
            $busy.Dispose()
        }
        [IO.File]::ReadAllText($path) | Should -Be 'uno'
        @(Get-ChildItem -LiteralPath $TestDrive -Filter 'sustituir.txt*').Count | Should -Be 1
    }
}

Describe 'Ficheros dañados y guardado' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach { Clear-DataFile }

    It 'un diario <Caso> está dañado: no se toca nada, la copia sigue igual y se recupera' -ForEach @(
        @{ Caso = 'vacío'; Texto = '' }
        @{ Caso = 'con {}'; Texto = '{}' }
        @{ Caso = 'con null'; Texto = 'null' }
        @{ Caso = 'con la lista a null'; Texto = '{ "Version": 1, "Entries": null }' }
        @{ Caso = 'lleno de ceros'; Texto = ([string][char]0) * 20 }
    ) {
        [void](Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'))))
        [void](Invoke-JuicerTweak (New-DataTweak 'prueba.dos' @((New-DataReg 'Dos'))))
        $copy = [IO.File]::ReadAllText((Get-JuicerJournalBackupPath))
        [IO.File]::WriteAllText((Get-JuicerJournalPath), $Texto)
        $msg = try { [void](Read-JuicerJournal); '' } catch { "$_" }
        $msg | Should -BeLike '*dañado*se puede restaurar*'
        & $Wj { $script:JournalReadKind } | Should -Be 'Dañado'
        Test-JuicerJournalFile (Get-JuicerJournalPath) | Should -BeFalse
        # Two in a row, as one batch: the first one must not leave a journal the second takes for good.
        foreach ($n in 'Tres', 'Cuatro') {
            (Invoke-JuicerTweak (New-DataTweak "prueba.$n" @((New-DataReg $n)))).Outcome | Should -Be 'Error'
            Read-JuicerReg $TestKey $n | Should -BeNullOrEmpty
        }
        [IO.File]::ReadAllText((Get-JuicerJournalBackupPath)) | Should -BeExactly $copy
        (Restore-JuicerJournal).Ok | Should -BeTrue
        Get-DataIds | Should -Contain 'prueba.uno'
        (Undo-JuicerTweak 'prueba.uno').Outcome | Should -Be 'Deshecho'
        Read-JuicerReg $TestKey 'Uno' | Should -BeNullOrEmpty
    }

    It 'una entrada vacía en el diario no estorba a las demás' {
        [IO.File]::WriteAllText((Get-JuicerJournalPath), '{ "Version": 1, "Entries": [ null, { "Id": "a", "Title": "A", "Actions": [ null, { "Id": "reg|hkcu\\x|y", "Type": "Registry", "Path": "HKCU\\x", "Name": "y", "Old": null, "CreatedKeys": [] } ] } ] }')
        $j = Read-JuicerJournal
        $j.Count | Should -Be 1
        $j[0].Id | Should -Be 'a'
        $j[0].Actions.Count | Should -Be 1
        (Undo-JuicerTweak 'a').Outcome | Should -Be 'Deshecho'
    }

    It 'guardar encima de un diario que no se entiende lo deja aparte' {
        [IO.File]::WriteAllText((Get-JuicerJournalPath), '{ esto no es json')
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() })
        [IO.File]::ReadAllText((Get-JuicerJournalAsidePath)) | Should -Be '{ esto no es json'
        Get-DataIds | Should -Be @('a')
    }

    It 'un diario que se lee bien no se cambia por la copia si no se pide' {
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() })
        Save-JuicerJournal @(@{ Id = 'a'; Title = 'A'; Actions = @() }, @{ Id = 'b'; Title = 'B'; Actions = @() })
        $r = Restore-JuicerJournal
        $r.Ok | Should -BeTrue
        $r.Entries | Should -Be 2
        $r.Message | Should -BeLike '*se lee bien*'
        Get-DataIds | Should -Be @('a', 'b')
        (Restore-JuicerJournal -Force).Entries | Should -Be 1
        Get-DataIds | Should -Be @('a')
    }

    It 'un juegos.json dañado se aparta en vez de perderse' {
        $path = Get-JuicerLibraryPath
        [IO.File]::WriteAllText($path, '{ esto no es json')
        @((Read-JuicerLibraryState).Hidden).Count | Should -Be 0
        Test-Path -LiteralPath $path | Should -BeFalse
        [IO.File]::ReadAllText("$path.dañado") | Should -Be '{ esto no es json'
    }

    It 'guarda el texto entero, sin BOM y sin dejar restos: <Caso>' -ForEach @(
        @{ Caso = 'corto'; Texto = 'corto' }
        @{ Caso = 'con acentos'; Texto = "dos líneas, ñ, «comillas» y €`nfin" }
        @{ Caso = 'vacío'; Texto = '' }
    ) {
        $path = Join-Path $TestDrive 'texto.json'
        Write-JuicerTextAtomic $path 'lo de antes, que era bastante más largo que lo nuevo'
        Write-JuicerTextAtomic $path $Texto
        Read-JuicerText $path | Should -BeExactly $Texto
        [IO.File]::ReadAllBytes($path).Length | Should -Be ([Text.Encoding]::UTF8.GetByteCount($Texto))
        @(Get-ChildItem -LiteralPath $TestDrive -Filter 'texto.json*').Count | Should -Be 1
    }

    It 'borra los restos de guardados viejos, salvo si son la única copia' {
        $now = [datetime]'2026-03-10T12:00:00'
        $dataDir = Get-JuicerHome
        $files = @{
            'restos.json' = 0; 'restos.json.4321.0a1b2c3d.tmp' = -48; 'restos.json.tmp' = -48; 'restos.json.4321.0a1b2c3e.tmp' = -1
            'huerfano.json.4321.0a1b2c3d.tmp' = -48
        }
        foreach ($n in $files.Keys) {
            [IO.File]::WriteAllText((Join-Path $dataDir $n), 'x')
            [IO.File]::SetLastWriteTime((Join-Path $dataDir $n), $now.AddHours($files[$n]))
        }
        try {
            Clear-JuicerStaleTemp -Now $now
            $left = @(Get-ChildItem -LiteralPath $dataDir | ForEach-Object { $_.Name } | Where-Object { $files.ContainsKey($_) } | Sort-Object)
        } finally {
            foreach ($n in $files.Keys) { Remove-Item -LiteralPath (Join-Path $dataDir $n) -ErrorAction SilentlyContinue }
        }
        $left | Should -Be @('huerfano.json.4321.0a1b2c3d.tmp', 'restos.json', 'restos.json.4321.0a1b2c3e.tmp')
    }
}

Describe 'Lo que Windows deshace y lo que Win Juicer amplía' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach { Clear-DataFile }

    It 'lo que una versión nueva añade a un ajuste no lo ha deshecho Windows' {
        (Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'), (New-DataReg 'Dos')))).Outcome | Should -Be 'Aplicado'
        $wider = New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'), (New-DataReg 'Dos'), (New-DataReg 'Tres'))
        Mock -ModuleName WinJuicer Resolve-JuicerJournalTweak { $wider }.GetNewClosure()
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Be 'Ampliado'
        @($d[0].Pending | ForEach-Object { $_.Name }) | Should -Be @('Tres')
        $sum = Format-JuicerDriftSummary $d
        $sum.Title | Should -Be '1 ajuste que ya tenías ahora puede cambiar algo más'
        $sum.OnlyNew | Should -BeTrue
        $sum.Note | Should -BeLike 'Lo que aplicaste sigue puesto*'
        # One of the two it did apply is undone: that is Windows, and only that one.
        Write-JuicerReg $TestKey 'Uno' 'DWord' 0
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -BeNullOrEmpty
        $d[0].State | Should -Be 'Parcial'
        @($d[0].Pending | ForEach-Object { $_.Name }) | Should -Be @('Uno')
        (Format-JuicerDriftSummary $d).Title | Should -Be 'Windows ha deshecho 1 cambio tuyo'
        # Both: no longer «in part», even though the third was never there.
        Write-JuicerReg $TestKey 'Dos' 'DWord' 0
        @(Get-JuicerDrift)[0].State | Should -Be 'Pendiente'
        # Applied again, it is all part of the tweak, and undoing takes it back to the start.
        (Invoke-JuicerTweak $wider).Outcome | Should -Be 'Aplicado'
        @(Get-JuicerDrift).Count | Should -Be 0
        @((Get-JuicerJournalEntry (Read-JuicerJournal) 'prueba.uno').Recipe).Count | Should -Be 3
        (Undo-JuicerTweak 'prueba.uno').Outcome | Should -Be 'Deshecho'
        foreach ($n in 'Uno', 'Dos', 'Tres') { Read-JuicerReg $TestKey $n | Should -BeNullOrEmpty }
    }

    It 'lo que ya estaba bien al aplicarlo también cuenta si Windows lo cambia; en un diario antiguo no se sabe' {
        Write-JuicerReg $TestKey 'Uno' 'DWord' 1
        $t = New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'), (New-DataReg 'Dos'))
        [void](Invoke-JuicerTweak $t)
        Mock -ModuleName WinJuicer Resolve-JuicerJournalTweak { $t }.GetNewClosure()
        Write-JuicerReg $TestKey 'Uno' 'DWord' 0
        $d = @(Get-JuicerDrift)
        $d[0].Kind | Should -BeNullOrEmpty
        $d[0].State | Should -Be 'Parcial'
        # The same entry as an older version left it: what it changed is all it knows.
        $j = Read-JuicerJournal
        $j[0].Remove('Recipe')
        Save-JuicerJournal $j
        @(Get-JuicerDrift)[0].Kind | Should -Be 'Ampliado'
        Write-JuicerReg $TestKey 'Dos' 'DWord' 0
        $d = @(Get-JuicerDrift)
        $d[0].Kind | Should -BeNullOrEmpty
        $d[0].State | Should -Be 'Pendiente'
        # And it can still be undone.
        (Undo-JuicerTweak 'prueba.uno').Outcome | Should -Be 'Deshecho'
        Read-JuicerReg $TestKey 'Dos' | Should -BeNullOrEmpty
    }

    It 'una red nueva no es un cambio deshecho por Windows' {
        $nets = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        Write-JuicerReg "$nets\{11111111-0000-0000-0000-000000000001}" 'DhcpIPAddress' 'String' '192.168.1.20'
        (Invoke-JuicerTweak (Find-JuicerTweak 'red.nagle')).Outcome | Should -Be 'Aplicado'
        @(Get-JuicerDrift).Count | Should -Be 0
        Write-JuicerReg "$nets\{11111111-0000-0000-0000-000000000002}" 'DhcpIPAddress' 'String' '10.8.0.2'
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Be 'Ampliado'
    }

    It 'un ajuste que cambió de clave entre versiones no se achaca a Windows' {
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber' 'String' '19045'
        # As an older version left it on Windows 10: the policy only Windows 11 reads.
        $dsh = 'HKLM\SOFTWARE\Policies\Microsoft\Dsh'
        Write-JuicerReg $dsh 'AllowNewsAndInterests' 'DWord' 0
        Save-JuicerJournal @(@{ Id = 'ui.widgets'; Title = 'Desactivar Widgets'; Category = 'Interfaz'; Reboot = 'Sesion'; AppliedAt = '2026-01-01T00:00:00'; Actions = @(@{ Type = 'Registry'; Id = "reg|$($dsh.ToLowerInvariant())|allownewsandinterests"; Path = $dsh; Name = 'AllowNewsAndInterests'; Old = $null; CreatedKeys = @() }) })
        $d = @(Get-JuicerDrift | Where-Object { $_.Id -eq 'ui.widgets' })
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Be 'Ampliado'
        (Undo-JuicerTweak 'ui.widgets').Outcome | Should -Be 'Deshecho'
        Read-JuicerReg $dsh 'AllowNewsAndInterests' | Should -BeNullOrEmpty
    }

    It 'con la batería puesta, el modo de energía no cuenta tampoco cuando falta algo más' {
        $state = @{ State = 'Parcial'; Reason = $null; Undoable = $true; Pending = @(@{ Type = 'Custom'; Key = 'overlay'; Label = 'Modo' }, (New-DataReg 'Uno')) }
        $journal = [System.Collections.ArrayList]@(@{ Id = 'energia.modo'; Title = 'Modo'; Actions = @(); Recipe = @('Custom|energia.modo|overlay', "reg|$($TestKey.ToLowerInvariant())|uno") })
        Mock -ModuleName WinJuicer Test-JuicerOnBattery { $true }
        $d = @(Get-JuicerDrift $journal -States @{ 'energia.modo' = $state })
        @($d[0].Pending | ForEach-Object { $_.Type }) | Should -Be @('Registry')
        Mock -ModuleName WinJuicer Test-JuicerOnBattery { $false }
        $d = @(Get-JuicerDrift $journal -States @{ 'energia.modo' = $state })
        @($d[0].Pending).Count | Should -Be 2
    }

    It 'el resumen no mezcla lo que deshizo Windows, lo que borró el driver y lo que es nuevo' {
        $new = @{ Id = 'a'; Title = 'Nagle'; State = 'Parcial'; Kind = 'Ampliado' }
        $gone = @{ Id = 'b'; Title = 'Modo juego'; State = 'Pendiente'; Kind = '' }
        $cap = @{ Id = 'fps:cs2.exe'; Title = 'Frame pacer de cs2.exe'; State = 'Pendiente'; Kind = 'Fps'; Exe = 'cs2.exe' }
        $sum = Format-JuicerDriftSummary @($new, $gone, $cap)
        $sum.Title | Should -Be 'Windows ha deshecho 1 cambio tuyo'
        $sum.OnlyNew | Should -BeFalse
        $sum.Lines | Should -Be @('· Modo juego', '· 1 ajuste que ya tenías ahora puede cambiar algo más: Nagle', '· el driver borró el límite de 1 juego: cs2.exe')
        $sum = Format-JuicerDriftSummary @($new, $cap)
        $sum.Title | Should -Be 'El driver borró el límite de 1 juego'
        $sum.Lines | Should -Be @('· cs2.exe', '· 1 ajuste que ya tenías ahora puede cambiar algo más: Nagle')
        (Format-JuicerDriftSummary @($new, $new)).Title | Should -Be '2 ajustes que ya tenías ahora pueden cambiar algo más'
        (Format-JuicerDriftSummary @()).Title | Should -Be ''
    }
}

Describe 'Lo que falla a medias' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach { Clear-DataFile }

    It 'si lo que falla ya había cambiado y no se puede devolver, se queda en el diario' {
        # Not in the catalog, so putting its Custom part back throws.
        $script:Half = $false
        $t = New-DataTweak 'prueba.medias' @(@{ Type = 'Custom'; Key = 'uno'; Label = 'Uno'; Test = { $false }; Capture = { @{ On = $script:Half } }; Apply = { $script:Half = $true; throw 'se quedó a medias' }; Restore = { param($s) } })
        $r = Invoke-JuicerTweak $t
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike 'se quedó a medias*no se pudo deshacer del todo*'
        $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'prueba.medias'
        @($e.Actions).Count | Should -Be 1
        $e.ContainsKey('Recipe') | Should -BeFalse
    }

    It 'si no llegó a cambiar nada, no queda nada que deshacer ni se dice que quede' {
        $t = New-DataTweak 'prueba.nada' @((New-DataReg 'Uno'), @{ Type = 'Custom'; Key = 'dos'; Label = 'Dos'; Test = { $false }; Capture = { @{ On = 1 } }; Apply = { throw 'no se puede' }; Restore = { param($s) } })
        $r = Invoke-JuicerTweak $t
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -Be 'no se puede'
        Read-JuicerReg $TestKey 'Uno' | Should -BeNullOrEmpty
        @(Get-DataIds).Count | Should -Be 0
    }

    It 'si falla al ampliar un ajuste ya aplicado, su entrada queda como estaba' {
        (Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno')) 'Primero')).Outcome | Should -Be 'Aplicado'
        $wider = New-DataTweak 'prueba.uno' @((New-DataReg 'Uno'), (New-DataReg 'Dos'), @{ Type = 'Custom'; Key = 'tres'; Label = 'Tres'; Test = { $false }; Capture = { @{ On = 1 } }; Apply = { throw 'no se puede' }; Restore = { param($s) } }) 'Segundo'
        (Invoke-JuicerTweak $wider).Outcome | Should -Be 'Error'
        $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'prueba.uno'
        $e.Title | Should -Be 'Primero'
        @($e.Actions).Count | Should -Be 1
        @($e.Recipe).Count | Should -Be 1
        (Read-JuicerReg $TestKey 'Uno').Value | Should -Be 1
        Read-JuicerReg $TestKey 'Dos' | Should -BeNullOrEmpty
    }

    It 'una app quitada sólo para ti vuelve; si no hay de dónde, se queda en el diario' {
        $apps = $M.Backend.State.Appx
        $apps['Prueba.App'] = @{ Installed = $true; Provisioned = $true }
        # As Windows does it in two steps: out for the users, and then it refuses the package.
        $M.Backend.AppxRemove = { param($Name) $apps[$Name] = @{ Installed = $false; Provisioned = $true }; throw 'acceso denegado' }.GetNewClosure()
        $r = Invoke-JuicerTweak (New-DataTweak 'app:Prueba.App' @(@{ Type = 'Appx'; Name = 'Prueba.App'; StoreId = '9PRUEBA' }))
        $r.Outcome | Should -Be 'Error'
        $apps['Prueba.App'].Installed | Should -BeTrue
        @(Get-DataIds).Count | Should -Be 0
        $apps['Prueba.App'] = @{ Installed = $true; Provisioned = $true }
        $r = Invoke-JuicerTweak (New-DataTweak 'app:Prueba.App' @(@{ Type = 'Appx'; Name = 'Prueba.App'; StoreId = '' }))
        $r.Message | Should -BeLike 'acceso denegado*no se pudo deshacer del todo*'
        Get-DataIds | Should -Be @('app:Prueba.App')
    }

    It 'una dirección de DNS mal escrita se rechaza antes de quitar la que había' {
        { & $Wj { Set-WinDns '{00000000-0000-0000-0000-000000000000}' @('9.9.9.9', 'nueve') @() } } | Should -Throw '*«nueve» no es una dirección de DNS*'
    }
}

Describe 'Punto de restauración: no se promete' {
    BeforeEach { $script:M = New-FakeMachine }

    It 'la pregunta dice que se intenta, o que está apagado' {
        $t = @(@{ Title = 'Uno'; Reboot = 'No'; Level = 1 })
        Format-JuicerApplyConfirm $t | Should -BeLike '*se intenta crear un punto de restauración*(te diré si lo ha creado)*¿Seguir?'
        $off = Format-JuicerApplyConfirm $t -SystemRestoreOff
        $off | Should -BeLike '*Restaurar sistema está apagado*punto de restauración*Deshacer*¿Seguir?'
        $off | Should -Not -BeLike '*se intenta crear*'
        Format-JuicerApplyConfirm $t -NoQuestion | Should -Not -BeLike '*¿Seguir?*'
    }

    It 'sabe si Restaurar sistema está apagado, y sin datos no lo afirma' {
        Test-JuicerSystemRestoreOff | Should -BeFalse
        $sr = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        Write-JuicerReg $sr 'RPSessionInterval' 'DWord' 1
        Test-JuicerSystemRestoreOff | Should -BeFalse
        Write-JuicerReg $sr 'RPSessionInterval' 'DWord' 0
        Test-JuicerSystemRestoreOff | Should -BeTrue
        Write-JuicerReg $sr 'RPSessionInterval' 'DWord' 1
        Write-JuicerReg 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' 'DisableSR' 'DWord' 1
        Test-JuicerSystemRestoreOff | Should -BeTrue
    }

    It 'sin punto de restauración sólo pregunta si hay algo Extremo' {
        $soft = @{ Title = 'Suave'; Reboot = 'No'; Level = 1 }
        $hard = @{ Title = 'Fuerte'; Reboot = 'No'; Level = 3 }
        $no = @{ Ok = $false; Message = 'Restaurar sistema no está disponible o está desactivado en esta unidad.' }
        $q = Format-JuicerNoRestorePointConfirm $no @($soft, $hard)
        $q | Should -BeLike 'Windows no ha creado el punto de restauración*· Fuerte*¿Seguir sin él?'
        $q | Should -Not -BeLike '*Suave*'
        Format-JuicerNoRestorePointConfirm $no @($soft) | Should -Be ''
        Format-JuicerNoRestorePointConfirm @{ Ok = $true; Message = 'x' } @($hard) | Should -Be ''
        Format-JuicerNoRestorePointConfirm $null @($hard) | Should -Be ''
    }
}

Describe 'Como administrador, nada que otro programa pueda cambiar' {
    BeforeEach { $script:M = New-FakeMachine }

    It 'busca módulos sólo en carpetas que necesitan administrador' {
        $roots = 'C:\Windows\System32\WindowsPowerShell', 'C:\Program Files'
        $list = 'C:\Users\ana\Documents\WindowsPowerShell\Modules;C:\Program Files\WindowsPowerShell\Modules;c:\windows\system32\windowspowershell\v1.0\Modules\;C:\Program Files falsos\Modules;C:\Program Files\..\Users\ana\Modules;;"C:\Program Files\Otro"'
        Get-JuicerSafeModulePath $list $roots | Should -Be 'C:\Program Files\WindowsPowerShell\Modules;c:\windows\system32\windowspowershell\v1.0\Modules\;C:\Program Files\Otro'
        Get-JuicerSafeModulePath 'C:\Users\ana\Modules' $roots | Should -Be ''
    }

    It 'WINJUICER_HOME sólo vale en una copia sin versión o sin administrador' {
        $release = Join-Path $TestDrive 'publicada'
        New-Item -ItemType Directory -Path $release -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $release 'version.txt'), 'prueba')
        $checkout = Join-Path $TestDrive 'copia'
        New-Item -ItemType Directory -Path $checkout -Force | Out-Null
        $mine = Join-Path $TestDrive 'de-un-programa'
        $before = & $Wj { @{ Root = $script:ModuleRoot; Secured = $script:HomeProtected } }
        $oldHome = $env:WINJUICER_HOME
        $oldData = $env:ProgramData
        $use = { param($Root) $script:ModuleRoot = $Root; $script:LockedDown = $null; $script:HomeOverrideNoted = $false }
        Mock -ModuleName WinJuicer Protect-JuicerHome { '' }
        try {
            $env:ProgramData = Join-Path $TestDrive 'datos'
            $env:WINJUICER_HOME = $mine
            Mock -ModuleName WinJuicer Test-JuicerAdmin { $true }
            & $Wj $use $checkout
            Get-JuicerHome | Should -Be $mine
            & $Wj $use $release
            $real = Join-Path $env:ProgramData 'WinJuicer'
            Get-JuicerHome | Should -Be $real
            Get-JuicerHome | Should -Be $real
            $log = Read-JuicerText (Join-Path $real 'registro.log')
            ([regex]::Matches($log, 'WINJUICER_HOME')).Count | Should -Be 1
            Mock -ModuleName WinJuicer Test-JuicerAdmin { $false }
            & $Wj $use $release
            Get-JuicerHome | Should -Be $mine
        } finally {
            $env:WINJUICER_HOME = $oldHome
            $env:ProgramData = $oldData
            & $Wj $use $before.Root
            & $Wj { param($Was) $script:HomeProtected = $Was } $before.Secured
        }
        Get-JuicerHome | Should -Be $oldHome
    }

    It 'una carpeta de datos que no se puede usar no se da por buena ni la primera vez' {
        $release = Join-Path $TestDrive 'publicada2'
        New-Item -ItemType Directory -Path $release -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $release 'version.txt'), 'prueba')
        $before = & $Wj { @{ Root = $script:ModuleRoot; Secured = $script:HomeProtected } }
        $oldHome = $env:WINJUICER_HOME
        $oldData = $env:ProgramData
        Mock -ModuleName WinJuicer Test-JuicerAdmin { $true }
        Mock -ModuleName WinJuicer Test-JuicerWindows { $true }
        Mock -ModuleName WinJuicer Protect-JuicerHome { 'La carpeta de datos es un enlace.' }
        try {
            $env:ProgramData = Join-Path $TestDrive 'datos2'
            # The line about WINJUICER_HOME goes to the log, which finds the folder refused before
            # whoever asked for it.
            $env:WINJUICER_HOME = Join-Path $TestDrive 'de-otro-programa'
            & $Wj { param($Root) $script:ModuleRoot = $Root; $script:LockedDown = $null; $script:HomeOverrideNoted = $false; $script:HomeProtected = $false } $release
            { Get-JuicerHome } | Should -Throw '*es un enlace*'
            { Get-JuicerHome } | Should -Throw '*es un enlace*'
        } finally {
            $env:WINJUICER_HOME = $oldHome
            $env:ProgramData = $oldData
            & $Wj { param($Was) $script:ModuleRoot = $Was.Root; $script:LockedDown = $null; $script:HomeOverrideNoted = $false; $script:HomeRefused = ''; $script:HomeProtected = $Was.Secured } $before
        }
        Get-JuicerHome | Should -Be $oldHome
    }

    It 'una copia publicada, como administrador, no carga un módulo de la carpeta del usuario' -Skip:(-not $OnWindows) {
        if (-not (Test-JuicerAdmin)) { Set-ItResult -Skipped -Because 'hace falta administrador'; return }
        $source = Split-Path -Parent $PSScriptRoot
        $copy = Join-Path $TestDrive 'instalada'
        New-Item -ItemType Directory -Path $copy -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $source 'WinJuicer.psm1'), (Join-Path $source 'src') -Destination $copy -Recurse
        [IO.File]::WriteAllText((Join-Path $copy 'version.txt'), 'prueba')
        $planted = Join-Path $TestDrive 'plantado'
        New-Item -ItemType Directory -Path $planted -Force | Out-Null
        $exe = (Get-Process -Id $PID).Path
        $command = "`$env:PSModulePath = '$planted;' + `$env:PSModulePath; Import-Module '$copy\WinJuicer.psm1'; `$env:PSModulePath"
        $paths = @("$(@(& $exe -NoProfile -ExecutionPolicy Bypass -Command $command)[-1])" -split ';')
        $paths | Should -Not -Contain $planted
        # What it needs is still there.
        @($paths | Where-Object { $_ -like '*WindowsPowerShell*' }).Count | Should -BeGreaterThan 0
    }
}

Describe 'Carpeta de datos que era de otro' -Skip:(-not $RealAdmin) {
    BeforeAll {
        Use-JuicerBackend (& $Wj { New-JuicerWindowsBackend })
        # The group Users stands for «another account»: what matters is that it is not ours.
        function Set-DataOwner {
            param([string]$Path, [string]$Sid = 'S-1-5-32-545')
            & icacls.exe $Path /setowner "*$Sid" /Q | Out-Null
        }
        function Get-DataOwner {
            param([string]$Path)
            $acl = Get-Acl -LiteralPath $Path
            [string]$acl.GetOwner([Security.Principal.SecurityIdentifier])
        }
        function New-DataFolder {
            param([string]$Name, [string[]]$Files = @())
            $path = Join-Path $TestDrive $Name
            New-Item -ItemType Directory -Path $path -Force | Out-Null
            foreach ($f in $Files) { [IO.File]::WriteAllText((Join-Path $path $f), 'x') }
            $path
        }
    }

    It 'un enlace a otra carpeta no se usa ni se toca' {
        $victim = New-DataFolder 'victima' @('suyo.txt')
        $before = (Get-Acl -LiteralPath $victim).Sddl
        $link = Join-Path $TestDrive 'enlace'
        New-Item -ItemType Junction -Path $link -Target $victim | Out-Null
        try {
            Protect-JuicerHome $link | Should -BeLike '*es un enlace a otra carpeta*'
        } finally {
            [IO.Directory]::Delete($link)
        }
        (Get-Acl -LiteralPath $victim).Sddl | Should -Be $before
        Test-Path -LiteralPath (Join-Path $victim 'suyo.txt') | Should -BeTrue
    }

    It 'una carpeta de otra cuenta, sin un diario nuestro, se aparta entera y se avisa' {
        $data = New-DataFolder 'ajena' @('diario.json', 'frame-pacer.json')
        foreach ($p in (Join-Path $data 'diario.json'), $data) {
            Set-DataOwner $p
            Get-DataOwner $p | Should -Be 'S-1-5-32-545'
        }
        Protect-JuicerHome $data | Should -Be ''
        Test-JuicerHomeAcl (Get-Acl -LiteralPath $data) | Should -BeTrue
        @(Get-ChildItem -LiteralPath $data | ForEach-Object { $_.Name }) | Should -Be @('carpeta-apartada.txt')
        $kept = @(Get-ChildItem -LiteralPath $TestDrive -Directory -Filter 'ajena.ajeno-*')
        $kept.Count | Should -Be 1
        @(Get-ChildItem -LiteralPath $kept[0].FullName).Count | Should -Be 2
    }

    It 'una carpeta con nuestro diario se queda, y lo de dentro deja de ser de otro' {
        $data = New-DataFolder 'nuestra' @('diario.json', 'ajeno.json')
        $planted = Join-Path $data 'ajeno.json'
        & icacls.exe $planted /grant '*S-1-1-0:F' /Q | Out-Null
        Set-DataOwner (Join-Path $data 'diario.json') 'S-1-5-32-544'
        foreach ($p in $planted, $data) { Set-DataOwner $p }
        $victim = New-DataFolder 'victima2' @('suyo.txt')
        $before = (Get-Acl -LiteralPath (Join-Path $victim 'suyo.txt')).Sddl
        New-Item -ItemType Junction -Path (Join-Path $data 'enlace') -Target $victim | Out-Null
        Protect-JuicerHome $data | Should -Be ''
        Test-JuicerHomeAcl (Get-Acl -LiteralPath $data) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $data 'diario.json') | Should -BeTrue
        Get-DataOwner $planted | Should -Be 'S-1-5-32-544'
        @((Get-Acl -LiteralPath $planted).Access | Where-Object { -not $_.IsInherited }).Count | Should -Be 0
        # The link is gone; what it pointed to is as it was.
        Test-Path -LiteralPath (Join-Path $data 'enlace') | Should -BeFalse
        (Get-Acl -LiteralPath (Join-Path $victim 'suyo.txt')).Sddl | Should -Be $before
    }
}

Describe 'Aviso de la carpeta apartada y carpeta que no se puede usar' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
    }
    AfterEach { Clear-DataFile }

    It 'el aviso sale una sola vez y dice dónde está' {
        Get-JuicerHomeNotice | Should -Be ''
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'carpeta-apartada.txt'), 'C:\ProgramData\WinJuicer.ajeno-20260310-120000')
        Get-JuicerHomeNotice | Should -BeLike '*sin borrar, en C:\ProgramData\WinJuicer.ajeno-20260310-120000*'
        Get-JuicerHomeNotice | Should -Be ''
    }

    It 'si la carpeta de datos no se puede usar, no se cambia nada y se dice por qué' {
        $r = $null
        & $Wj { $script:HomeRefused = 'La carpeta de datos es un enlace.' }
        try {
            $r = Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno')))
        } finally {
            & $Wj { $script:HomeRefused = '' }
        }
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*es un enlace*'
        Read-JuicerReg $TestKey 'Uno' | Should -BeNullOrEmpty
    }
}

Describe 'Deshacer con un juego abierto' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-DataFile
        $M.Backend.State.FpsBackend = 'nvidia'
    }
    AfterEach { Clear-DataFile }

    It '«Deshacer todo» deja en espera el ritmo del juego abierto y deshace lo demás' {
        (Invoke-JuicerTweak (New-JuicerFpsLimitTweak 'cs2.exe' 100)).Outcome | Should -Be 'Aplicado'
        (Invoke-JuicerTweak (New-DataTweak 'prueba.uno' @((New-DataReg 'Uno')))).Outcome | Should -Be 'Aplicado'
        [void]$M.Backend.State.Running.Add('cs2.exe')
        $r = @(Undo-JuicerAll)
        $r.Count | Should -Be 2
        ($r | Where-Object { $_.Id -eq 'fps:cs2.exe' }).Outcome | Should -Be 'Pendiente'
        ($r | Where-Object { $_.Id -eq 'prueba.uno' }).Outcome | Should -Be 'Deshecho'
        # A game that is running is not touched, and what is not undone is still in the journal.
        $M.Backend.State.FpsLimits['cs2.exe'] | Should -Be 100
        Get-DataIds | Should -Be @('fps:cs2.exe')
        $M.Backend.State.Running.Clear()
        (Invoke-JuicerPacerPending).Outcome | Should -Be 'Deshecho'
        $M.Backend.State.FpsLimits.ContainsKey('cs2.exe') | Should -BeFalse
        @(Get-DataIds).Count | Should -Be 0
    }

    It 'con el juego cerrado deshace al momento, y sin nada que deshacer lo dice' {
        [void](Invoke-JuicerTweak (New-JuicerFpsLimitTweak 'cs2.exe' 100))
        (Undo-JuicerEntry 'fps:cs2.exe').Outcome | Should -Be 'Deshecho'
        $M.Backend.State.FpsLimits.ContainsKey('cs2.exe') | Should -BeFalse
        foreach ($id in 'fps:cs2.exe', 'prueba.uno') {
            $r = @(Undo-JuicerEntry $id)
            $r.Count | Should -Be 1
            $r[0].Outcome | Should -Be 'NadaQueDeshacer'
        }
    }
}

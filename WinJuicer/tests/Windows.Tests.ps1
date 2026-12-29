# Against the real registry, services, powercfg and bcdedit. Meant for a
# throwaway Windows machine such as a CI runner: it applies the whole catalog,
# Extremo included, and then checks that undoing leaves everything as it was.
# Being an administrator is not enough to run it: it also wants
# WINJUICER_PRUEBAS_REALES=1, so nobody runs it on their own PC by accident.

BeforeDiscovery {
    $script:OnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
    $script:IsAdmin = $false
    if ($script:OnWindows) {
        $p = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
        $script:IsAdmin = $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') { Use-JuicerBackend (New-JuicerWindowsBackend) }

    # What every catalog action would capture right now: if two of these match,
    # the machine is in the same state as far as Win Juicer can tell.
    # Whether a service happens to be running is left out: Windows starts and
    # stops trigger-started ones like wuauserv on its own.
    function Get-RealSnapshot {
        $lines = foreach ($t in (Get-JuicerCatalog)) {
            # Windows turns Storage Sense on by itself at some moment of the run, and no profile touches
            # it: compared here, it would say that Win Juicer left something behind. Catalog.Tests.ps1
            # has its own way there and back, on the simulated machine.
            if ($t.Id -eq 'disco.sensor') { continue }
            if (Get-JuicerSkipReason $t) { continue }
            foreach ($a in (Resolve-JuicerActions $t)) {
                try {
                    $c = Save-JuicerActionState $a $t.Id
                    $c.Remove('Running')
                    '{0} {1}' -f $t.Id, ((ConvertTo-JuicerJson $c) -replace '\s+', ' ')
                } catch {
                    '{0} ERROR {1}' -f $t.Id, $_
                }
            }
        }
        $lines -join "`n"
    }

    # «Necesito ayuda ahora» from a real account that is no administrator: it answers, and leaves nothing
    # behind. A runner that cannot make the account or start anything with it only gets a warning.
    function Test-HelpAsStandardUser {
        param([string]$Launcher)
        $user = 'wjayuda' + [guid]::NewGuid().ToString('N').Substring(0, 4)
        $secret = 'Wj1!' + [guid]::NewGuid().ToString('N').Substring(0, 10)
        $net = Join-Path $env:SystemRoot 'System32\net.exe'
        $shown = Join-Path $TestDrive 'ayuda.txt'
        $data = Join-Path $env:ProgramData 'WinJuicer'
        $had = Test-Path -LiteralPath $data
        $run = $null
        try {
            & $net user $user $secret /add | Out-Null
            if ($LASTEXITCODE -ne 0) { Write-Host '::warning::Sin cuenta estándar: la ayuda sin administrador se queda sin probar.'; return }
            $word = New-Object Security.SecureString
            foreach ($c in $secret.ToCharArray()) { $word.AppendChar($c) }
            # Without PowerShell 7's own modules in the way, and with nobody to press Enter.
            $line = "/d /c set `"PSModulePath=`"& `"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$Launcher`" -ProteccionAdultos Ayuda <nul"
            try {
                $run = Start-Process -FilePath $env:ComSpec -ArgumentList $line -Credential (New-Object pscredential $user, $word) -LoadUserProfile -WorkingDirectory $env:SystemRoot -RedirectStandardOutput $shown -PassThru
                $null = $run.Handle
            } catch {
                Write-Host "::warning::No se ha podido arrancar nada con una cuenta estándar: $_"
                return
            }
            if (-not $run.WaitForExit(180000)) { throw 'La ayuda, con una cuenta estándar, no termina.' }
            $text = [string](Get-Content -LiteralPath $shown -Raw)
            if (-not $text.Trim()) { Write-Host "::warning::La cuenta estándar no ha enseñado nada (código $($run.ExitCode))."; return }
            $text | Should -BeLike '*024*'
            $run.ExitCode | Should -Be 0 -Because $text
            Test-Path -LiteralPath $data | Should -Be $had
        } finally {
            if ($run -and -not $run.HasExited) { Stop-Process -Id $run.Id -Force -ErrorAction SilentlyContinue }
            Get-CimInstance Win32_UserProfile -ErrorAction SilentlyContinue | Where-Object { $_.LocalPath -like "*\$user*" } | Remove-CimInstance -ErrorAction SilentlyContinue
            & $net user $user /delete 2>&1 | Out-Null
            $global:LASTEXITCODE = 0
        }
    }
}

Describe 'Windows de verdad' -Tag 'Windows' -Skip:(-not ($OnWindows -and $IsAdmin -and $env:WINJUICER_PRUEBAS_REALES -eq '1')) {
    It 'el registro: todos los tipos de valor, ida y vuelta' {
        $base = 'HKCU\Software\WinJuicerPrueba\' + [guid]::NewGuid().ToString('N')
        $cases = @(
            @{ Name = 'd'; Kind = 'DWord'; Value = 4294967295 }
            @{ Name = 'q'; Kind = 'QWord'; Value = 1234567890123 }
            @{ Name = 's'; Kind = 'String'; Value = 'ñandú — «sí»' }
            @{ Name = 'e'; Kind = 'ExpandString'; Value = '%SystemRoot%\x' }
            @{ Name = 'm'; Kind = 'MultiString'; Value = @('uno') }
            @{ Name = 'b'; Kind = 'Binary'; Value = [byte[]](3, 0, 255) }
            @{ Name = ''; Kind = 'String'; Value = '' }
        )
        foreach ($c in $cases) {
            Write-JuicerReg "$base\k" $c.Name $c.Kind $c.Value
            $r = Read-JuicerReg "$base\k" $c.Name
            Test-JuicerRegValueEqual $r @{ Kind = $c.Kind; Value = $c.Value } | Should -BeTrue -Because "$($c.Kind) $($c.Name)"
        }
        @(Get-JuicerRegChildren $base) | Should -Be @('k')
        & (Get-JuicerBackend).KeyDelete "$base\k" | Should -BeFalse
        foreach ($c in $cases) { Remove-JuicerReg "$base\k" $c.Name }
        & (Get-JuicerBackend).KeyDelete "$base\k" | Should -BeTrue
        & (Get-JuicerBackend).KeyDelete $base | Should -BeTrue
        Test-JuicerRegKey $base | Should -BeFalse
    }

    It 'lee el tipo de inicio de un servicio' {
        $s = & (Get-JuicerBackend).SvcRead 'EventLog'
        $s.Start | Should -BeIn @('Automatic', 'AutomaticDelayed')
        $s.Running | Should -BeTrue
        & (Get-JuicerBackend).SvcRead 'NoExisteEsteServicio' | Should -BeNullOrEmpty
    }

    # Windows Server ships it off and the repair does not apply there, so the catalog round
    # trip never reaches Enable-MMAgent on the runner: here it does, and puts it back. The
    # compression store lives in SysMain, which runner images switch off: it is started for
    # the test and left as it was.
    It 'lee y cambia la compresión de memoria, y la deja como estaba' {
        $b = Get-JuicerBackend
        $svc = & $b.SvcRead 'SysMain'
        if ($null -eq $svc) { Set-ItResult -Skipped -Because 'este Windows no tiene SysMain'; return }
        $started = $false
        try {
            if (-not $svc.Running) {
                try {
                    if ($svc.Start -eq 'Disabled') { & $b.SvcWrite 'SysMain' 'Manual' }
                    & $b.SvcStart 'SysMain'
                    $started = $true
                } catch {
                    Set-ItResult -Skipped -Because "SysMain no arranca en este equipo: $_"
                    return
                }
            }
            $was = & $b.MemCompressionGet
            $was | Should -BeOfType [bool]
            try {
                & $b.MemCompressionSet (-not $was)
                & $b.MemCompressionGet | Should -Be (-not $was)
            } finally {
                & $b.MemCompressionSet $was
            }
            & $b.MemCompressionGet | Should -Be $was
        } finally {
            if ($started) { try { & $b.SvcStop 'SysMain' } catch { Write-Host "    No se pudo volver a parar SysMain: $_" } }
            if ((& $b.SvcRead 'SysMain').Start -ne $svc.Start) { & $b.SvcWrite 'SysMain' $svc.Start }
        }
    }

    It 'el catálogo entero, aplicado y deshecho, deja Windows como estaba' {
        $before = Get-RealSnapshot
        $results = @(foreach ($t in (Get-JuicerProfile 3)) { Invoke-JuicerTweak $t })
        foreach ($r in $results) { Write-Host ('    {0,-22} {1,-12} {2}' -f $r.Id, $r.Outcome, $r.Message) }
        @($results | Where-Object { $_.Outcome -eq 'Aplicado' }).Count | Should -BeGreaterThan 15
        $undo = @(Undo-JuicerAll)
        foreach ($u in @($undo | Where-Object { $_.Outcome -ne 'Deshecho' })) { Write-Host ('    deshacer {0}: {1} {2}' -f $u.Id, $u.Outcome, $u.Message) }
        @($undo | Where-Object { $_.Outcome -ne 'Deshecho' }).Count | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 0
        $after = Get-RealSnapshot
        if ($after -ne $before) {
            $b = $before -split "`n"; $a = $after -split "`n"
            Compare-Object $b $a | ForEach-Object { Write-Host ('    {0} {1}' -f $_.SideIndicator, $_.InputObject) }
        }
        $after | Should -Be $before
    }

    It 'el diagnóstico completo no falla en ninguna parte' {
        $f = @(Get-JuicerAudit)
        foreach ($x in $f) { Write-Host ('    {0,-6} {1,-11} {2}' -f $x.Severity, $x.Area, $x.Title) }
        $f.Count | Should -BeGreaterThan 3
        @($f | Where-Object { $_.Area -eq 'Diagnóstico' }) | Should -BeNullOrEmpty
    }

    It 'una tarea apagada mientras está en marcha se lee apagada' {
        $name = 'Win Juicer - prueba de una tarea en marcha'
        try {
            $action = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\ping.exe') -Argument '-n 120 127.0.0.1'
            Register-ScheduledTask -TaskName $name -Action $action -User 'SYSTEM' -Force -ErrorAction Stop | Out-Null
            Start-ScheduledTask -TaskName $name -ErrorAction Stop
            for ($i = 0; $i -lt 60 -and [string](Get-ScheduledTask -TaskName $name).State -ne 'Running'; $i++) { Start-Sleep -Milliseconds 500 }
            $read = { & (Get-Module WinJuicer) { param($n) Read-WinTask '\' $n; Read-WinShieldTask $n } $name }
            @(& $read | ForEach-Object { $_.Enabled }) | Should -Be @($true, $true)
            Disable-ScheduledTask -TaskName $name -ErrorAction Stop | Out-Null
            Write-Host "    Windows dice de ella: $((Get-ScheduledTask -TaskName $name).State)"
            @(& $read | ForEach-Object { $_.Enabled }) | Should -Be @($false, $false)
        } finally {
            Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    It 'lee programas de inicio, bibliotecas y pantallas' {
        { Get-JuicerStartupItems } | Should -Not -Throw
        { Get-JuicerGameLibraries } | Should -Not -Throw
        { Get-JuicerDisplays } | Should -Not -Throw
        { Test-JuicerModernStandby } | Should -Not -Throw
    }

    It 'lee la salud de los discos y la versión de Windows' {
        $disks = @(Get-JuicerDiskHealth)
        $disks.Count | Should -BeGreaterThan 0
        $disks[0].Name | Should -Not -BeNullOrEmpty
        { Get-JuicerDiskHealthFindings $disks } | Should -Not -Throw
        { Get-JuicerWindowsSupportInfo } | Should -Not -Throw
    }

    It 'descarga PresentMon con la firma de Intel y hace una captura' {
        $pm = Get-JuicerPresentMon
        Test-JuicerIntelSignature $pm | Should -BeTrue
        Write-Host "    PresentMon: $pm, SHA256 $((Get-FileHash $pm -Algorithm SHA256).Hash)"
        # Nothing is playing on the runner: the capture must still run and say so.
        $f = @(Invoke-JuicerFrameCapture -Seconds 5 -Delay 0)
        $f.Count | Should -BeGreaterThan 0
        Write-Host "    $($f[0].Title)"
    }

    It 'lee los monitores y con qué marca el ritmo el frame pacer' {
        $m = @(Get-JuicerMonitors)
        foreach ($x in $m) { Write-Host "    $(if ($x.Info) { Format-JuicerMonitor $x } else { $x.Display.Monitor + ' (sin EDID)' })" }
        { Get-JuicerMonitorFindings $m 'NVIDIA' } | Should -Not -Throw
        Initialize-JuicerNvApi
        [WinJuicer.NvDrs]::SettingVersion | Should -Be 0x13020
        [WinJuicer.NvDrs]::ApplicationVersion | Should -Be 0x4500C
        # The runner has no NVIDIA driver: it must say so, not fail.
        { Get-JuicerFpsBackend } | Should -Not -Throw
        Write-Host "    Frame pacer: '$(Get-JuicerFpsBackend)'"
        # The real refresh rate, from QueryDisplayConfig, next to Windows' round one.
        foreach ($d in @(Get-JuicerDisplays)) {
            Write-Host "    $($d.Device): $($d.Hz) Hz, $($d.ExactHz) Hz reales"
            [Math]::Abs($d.ExactHz - $d.Hz) | Should -BeLessThan 1
        }
        { Get-JuicerPacerConflictsHere } | Should -Not -Throw
        $s = & (Get-JuicerBackend).PacerState
        $s.Keys | Should -Contain 'RtssGames'
    }

    It 'apunta el ajuste fino y crea y quita la tarea que lo vigila' {
        [void](Save-JuicerTuneRecord -Cpu 'Curve Optimizer -20')
        (Read-JuicerTuneRecord).Bios | Should -Not -BeNullOrEmpty
        { Get-JuicerTuneCheck } | Should -Not -Throw
        Register-JuicerTuneWatch
        try {
            Test-JuicerTuneWatch | Should -BeTrue
            Test-Path (Join-Path (Get-JuicerTuneWatchDir) 'vigilar-ajuste-fino.ps1') | Should -BeTrue
            # The watcher itself, run once: without changes it says nothing and leaves its state.
            & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path (Get-JuicerTuneWatchDir) 'vigilar-ajuste-fino.ps1')
            Test-Path (Join-Path (Get-JuicerTuneWatchDir) 'vigilar-estado.json') | Should -BeTrue
        } finally {
            Unregister-JuicerTuneWatch
            Remove-JuicerTuneRecord
        }
        Test-JuicerTuneWatch | Should -BeFalse
    }

    It 'busca los juegos instalados y el .exe de una carpeta de verdad' {
        $g = @(Get-JuicerGames)
        foreach ($x in $g) { Write-Host "    $($x.Launcher): $($x.Name) -> $($x.ExeName)" }
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('wj-juego-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir 'Binaries\Win64') -Force | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $dir 'MiJuego.exe'), [byte[]]::new(1KB))
        [IO.File]::WriteAllBytes((Join-Path $dir 'unins000.exe'), [byte[]]::new(2MB))
        [IO.File]::WriteAllBytes((Join-Path $dir 'Binaries\Win64\MiJuego-Win64-Shipping.exe'), [byte[]]::new(4MB))
        try {
            Find-JuicerGameExe $dir 'Mi Juego' | Should -Be (Join-Path $dir 'Binaries\Win64\MiJuego-Win64-Shipping.exe')
        } finally {
            Remove-Item -LiteralPath $dir -Recurse -Force
        }
    }

    It 'activa el mantenimiento de juegos: copia protegida, tarea, y la copia funciona' {
        Register-JuicerUpkeep
        try {
            Test-JuicerUpkeep | Should -BeTrue
            $copy = Join-Path (Get-JuicerInstallDir) 'WinJuicer.ps1'
            Test-Path -LiteralPath $copy | Should -BeTrue
            Test-Path -LiteralPath (Join-Path (Get-JuicerInstallDir) 'src\Upkeep.ps1') | Should -BeTrue
            & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File $copy -Mantener | Out-Null
            $LASTEXITCODE | Should -Be 0
        } finally {
            Unregister-JuicerUpkeep
        }
        Test-JuicerUpkeep | Should -BeFalse
        Test-Path -LiteralPath (Get-JuicerInstallDir) | Should -BeFalse
    }

    It 'mide arranque, procesos, servicios, memoria y espacio' {
        $m = Get-JuicerMetrics
        $m.Processes | Should -BeGreaterThan 10
        $m.Services | Should -BeGreaterThan 10
        $m.RamUsed | Should -BeGreaterThan 0
        $m.DiskFree | Should -BeGreaterThan 0
        $m.Startup | Should -Not -BeNullOrEmpty
        @(Compare-JuicerMetrics $m $m).Count | Should -BeGreaterThan 3
    }

    It 'lee el hardware y hace la revisión de overclock, BIOS y estabilidad' {
        $hw = Get-JuicerHardwareProfile -Refresh
        foreach ($l in (Format-JuicerHardwareSummary $hw)) { Write-Host "    $l" }
        $hw.Cpu.Name | Should -Not -BeNullOrEmpty
        $hw.Cpu.Threads | Should -BeGreaterThan 0
        $f = @(Get-JuicerTuningAudit) + @(Get-JuicerStabilityAudit) + @(Get-JuicerGpuTuningAudit) + @(Get-JuicerNetworkAudit) + @(Get-JuicerSoftwareAudit)
        foreach ($x in $f) { Write-Host ('    {0,-6} {1,-17} {2}' -f $x.Severity, $x.Area, $x.Title) }
        @($f | Where-Object { $_.Title -like 'No se pudo leer el registro*' }) | Should -BeNullOrEmpty
        $a = Get-JuicerAdvice $hw
        @(Get-JuicerCatalog | Where-Object { -not $a[$_.Id] }) | Should -BeNullOrEmpty
    }

    It 'lista las apps de la Tienda y las características de Windows' {
        { @(Get-JuicerDebloatState (Get-JuicerHardwareProfile)) } | Should -Not -Throw
        # What powershell.exe prints comes back as a flat list, from 5.1 and from 7.
        $l = & (Get-Module WinJuicer) { Invoke-WinPowerShell "[pscustomobject]@{ Name = 'a' }; [pscustomobject]@{ Name = 'b' }" }
        $l.Count | Should -Be 2
        $l[1].Name | Should -Be 'b'
        # Every app is kept under its own name, not all of them under one.
        $cache = & (Get-Module WinJuicer) { $script:AppxCache = $null; [void](Read-WinAppx 'x'); $script:AppxCache }
        @($cache.Keys | Where-Object { $cache[$_].Name -ne $_ }) | Should -BeNullOrEmpty
        $b = Get-JuicerBackend
        # The window asks for every component when it opens: dism took about
        # a minute here, which is why reading goes through WMI.
        & (Get-Module WinJuicer) { $script:FeatureCache = $null }
        $t = Measure-Command { $f = & $b.FeatRead 'NetFx3' }
        Write-Host ('    características leídas en {0:N1} s; NetFx3: {1}' -f $t.TotalSeconds, $(if ($f) { $f.Enabled } else { 'no existe' }))
        { Get-JuicerCurrentDns } | Should -Not -Throw
    }

    It 've qué programas están abiertos y lee los cierres con error del registro' {
        $b = Get-JuicerBackend
        & $b.ProcRunning ((Get-Process -Id $PID).ProcessName + '.exe') | Should -BeTrue
        & $b.ProcRunning 'no-existe-de-verdad-123.exe' | Should -BeFalse
        & $b.ProcRunning 'raro[1].exe' | Should -BeFalse
        $inc = & $b.AppIncidents ((Get-Date).AddDays(-30))
        # A list, maybe empty, with the program and the time of each.
        $null -eq $inc | Should -BeFalse
        foreach ($i in @($inc)) {
            $i.Exe | Should -Not -BeNullOrEmpty
            { [datetime]$i.Time } | Should -Not -Throw
        }
        $nv = & $b.NvRead 'cs2.exe' ([uint32]0x00A879CF)
        if ($nv) { $nv.ContainsKey('Predefined') | Should -BeTrue }
    }

    It 'la ventana se construye y dibuja cada pestaña' {
        # WPF needs a single-threaded apartment, whatever the test host uses.
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $psm = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1'
        [void]$ps.AddScript(@"
Import-Module '$psm' -Force
& (Get-Module WinJuicer) {
    `$null = Show-JuicerGui -NoShow
    `$hw = Get-JuicerHardwareProfile
    `$script:Gui.Hw = `$hw
    `$script:Gui.Advice = Get-JuicerAdvice `$hw
    `$script:Gui.Snapshot = Get-JuicerGuiSnapshot
    Show-JuicerGuiTweaks
    Show-JuicerGuiApps
    Show-JuicerGuiUndo
    Show-JuicerGuiAudit @(Get-JuicerAudit)
    Show-JuicerGuiDebloat @(Get-JuicerDebloatState `$hw)
    Show-JuicerGuiStartup @(Get-JuicerStartupItems)
    Show-JuicerGuiGames @(@{ Path = 'D:\SteamLibrary\steamapps'; Launcher = 'Steam'; State = 'Pendiente' }, @{ Path = 'E:\XboxGames'; Launcher = 'Xbox / Game Pass'; State = 'Aplicado' })
    `$script:Gui.Findings = @(Get-JuicerAudit)
    `$informe = Save-JuicerAuditReport (Join-Path ([IO.Path]::GetTempPath()) 'wj-informe.txt') (Format-JuicerHardwareSummary `$hw) `$script:Gui.Findings
    Select-JuicerGuiTweaks 'Recomendado'
    `$script:Gui.C.SearchBox.Text = 'steam'
    # The frametime chart: line, target, and both labels; and inside a card.
    `$chart = New-JuicerFrameChart @{ Series = [double[]](5.8, 6.1, 5.9, 40, 5.8); TargetMs = 5.85; MaxMs = 40 }
    `$card = New-JuicerFindingCard (New-JuicerFrameChartFinding @{ Application = 'cs2.exe'; MedianMs = 5.9 } ([double[]](5.8, 6.1, 5.9, 40, 5.8)) 5.85)
    # The gallery: a cover, an icon taken from a real .exe, and a game with
    # no image at all; searching; one game's page; the simple window.
    `$png = Join-Path ([IO.Path]::GetTempPath()) ('wj-icono-' + [guid]::NewGuid().ToString('N') + '.png')
    `$iconOk = Save-JuicerExeIcon (Join-Path `$env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `$png
    `$iconSize = Read-JuicerImageSize `$png
    `$games = @(
        @{ Id = 'steam:1'; Name = 'Uno'; Launcher = 'Steam'; Dir = 'C:\x'; Exe = 'C:\x\uno.exe'; ExeName = 'uno.exe'; Fps = 171; Cover = @{ Path = `$png; Kind = 'cover' } }
        @{ Id = 'gog:2'; Name = 'Dos'; Launcher = 'GOG'; Dir = 'C:\y'; Exe = 'C:\y\dos.exe'; ExeName = 'dos.exe'; New = `$true; Cover = @{ Path = `$png; Kind = 'icon' } }
        @{ Id = 'custom:tres'; Name = 'Tres'; Launcher = 'custom'; Dir = ''; Exe = 'tres.exe'; ExeName = 'tres.exe' }
    )
    Show-JuicerGuiGallery `$games
    `$script:Gui.C.GameSearch.Text = 'dos'
    `$found = @(`$script:Gui.Sections | ForEach-Object { `$_.Tiles } | Where-Object { `$_.Button.Visibility -eq 'Visible' }).Count
    # Nothing found says so; Esc in the box clears it and everything is back.
    `$script:Gui.C.GameSearch.Text = 'no existe [x'
    `$none = `$script:Gui.C.GameSearchNone.Visibility -eq 'Visible'
    `$cleared = (Invoke-JuicerGuiKey 'Escape' `$false `$script:Gui.C.GameSearch) -and -not `$script:Gui.C.GameSearch.Text -and `$script:Gui.C.GameSearchNone.Visibility -ne 'Visible'
    `$script:Gui.C.GameSearch.Text = ''
    `$page = @{
        Game = `$games[0]; Engine = 'nvidia'; Priority = 'Latencia'; Manual = 0; Auto = @{ Fps = 171; Why = 'x'; Calibrated = `$false }; Competitive = `$true; TwoGpus = `$false
        Last = @{ Date = (Get-Date).ToString('s'); AvgFps = 170; Low1 = 150; Steady = 95; JitterMs = 0.2; InputLatency = 12.3 }
        Chart = @{ Series = [double[]](5.8, 6.1, 5.9, 40, 5.8); TargetMs = 5.85; MaxMs = 40 }
        Tips = @(Get-JuicerGameTips -ExeName 'uno.exe' -GpuVendor 'NVIDIA' -Use 'VRR'); Cover = `$null
    }
    Open-JuicerGuiGame 'steam:1'
    # Its page is read in the background: let it finish, as the window's timer would.
    `$limit = (Get-Date).AddMinutes(3)
    while ((`$script:Gui.Task -or `$script:Gui.Queue.Count -gt 0) -and (Get-Date) -lt `$limit) {
        if (`$script:Gui.Task -and `$script:Gui.Task.Handle.IsCompleted) { Complete-JuicerGuiTask } else { Start-Sleep -Milliseconds 200 }
    }
    `$pageErrors = @(`$script:Gui.Silent | Where-Object { `$_ -like '[[]Error[]]*' })
    `$realStatus = [string]`$script:Gui.C.GameStatus.Text
    Show-JuicerGuiGamePage `$page
    `$pageShown = `$script:Gui.C.GamePage.Visibility -eq 'Visible'
    # An open game, one Win Juicer protected after it failed: the page says so.
    `$page2 = `$page.Clone()
    `$page2.Running = `$true; `$page2.Minimal = `$true
    `$page2.Safe = @{ Kind = 'Cierre'; Time = (Get-Date).ToString('s'); Module = 'x.dll' }
    Show-JuicerGuiGamePage `$page2
    `$notice = (`$script:Gui.C.GameNotice.Visibility -eq 'Visible') -and ([string]`$script:Gui.C.GameNoticeText.Text -like '*está abierto*') -and [bool]`$script:Gui.C.GamePrudent.IsChecked
    Show-JuicerGuiSafety @{ Protected = @(@{ Exe = 'uno.exe'; Name = 'Uno'; Kind = 'Cuelgue'; Time = (Get-Date).ToString('s'); Module = '' }); Warned = @() }
    `$alerts = `$script:Gui.C.SafetyAlerts.Children.Count
    Close-JuicerGuiGame
    Set-JuicerGuiAdvanced `$false
    `$hidden = @(`$script:AdvancedTabs | Where-Object { `$script:Gui.C[`$_].Visibility -ne 'Visible' }).Count
    Set-JuicerGuiAdvanced `$true
    `$script:Gui.Ready = `$true
    Show-JuicerGuiHome
    # Advanced mode: one tweak's details, searching, a level, a whole category.
    Show-JuicerGuiTweakDetail 'ui.carpetas'
    `$detail = `$script:Gui.C.TweakDetail.Children.Count
    # All of them, and not only what is left to apply, which depends on the machine.
    `$script:Gui.C.TweakShow.SelectedIndex = 1
    `$script:Gui.C.TweakSearch.Text = 'carpetas'
    `$searched = @(`$script:Gui.Checks.Values | Where-Object { `$_.Visibility -eq 'Visible' }).Count
    `$script:Gui.C.TweakSearch.Text = ''
    `$script:Gui.C.TweakLevel.SelectedIndex = 3
    `$extreme = @(`$script:Gui.Checks.Keys | Where-Object { `$script:Gui.Checks[`$_].Visibility -eq 'Visible' } | ForEach-Object { (Find-JuicerTweak `$_).Level } | Select-Object -Unique)
    `$script:Gui.C.TweakLevel.SelectedIndex = 0
    # A button off for what the window shows stays off when a task ends.
    Set-JuicerGuiButton 'BtnPacerForget' `$false
    Set-JuicerGuiBusy `$true
    Set-JuicerGuiBusy `$false
    `$offStays = -not `$script:Gui.C.BtnPacerForget.IsEnabled -and `$script:Gui.C.BtnApply.IsEnabled
    # A late page of a game no longer on screen does not paint over the gallery.
    `$c2 = `$script:Gui.C
    `$c2.GamePage.Visibility = 'Collapsed'; `$c2.GalleryPage.Visibility = 'Visible'; `$script:Gui.Game = `$null
    `$c2.GameTitle.Text = 'antes'
    Show-JuicerGuiGamePage `$page
    `$stale = (`$c2.GameTitle.Text -eq 'antes') -and (`$c2.GalleryPage.Visibility -eq 'Visible')
    # Keys: Esc from a game's page, Ctrl+F in the gallery. The gallery was
    # drawn by hand: going to its tab must not start looking for games.
    `$script:Gui.GamesLoaded = `$true
    `$c2.Tabs.SelectedItem = `$c2.TabJuegos
    `$c2.GalleryPage.Visibility = 'Collapsed'; `$c2.GamePage.Visibility = 'Visible'; `$script:Gui.Game = `$games[0]
    `$esc = (Invoke-JuicerGuiKey 'Escape' `$false) -and `$c2.GalleryPage.Visibility -eq 'Visible'
    `$find = Invoke-JuicerGuiKey 'F' `$true
    Select-JuicerGuiTweaks 'Ninguno'
    Set-JuicerGuiCategoryChecks 'Interfaz' `$true
    `$picked = @(Get-JuicerGuiCheckedTweaks).Count
    `$countText = [string]`$script:Gui.C.TweakCount.Text
    `$r = @{
        IconOk = `$iconOk; IconWidth = `$(if (`$iconSize) { `$iconSize.Width } else { 0 }); Sections = `$script:Gui.Sections.Count; Tiles = `$script:Gui.Tiles.Count; Found = `$found
        PageShown = `$pageShown; Latency = [bool]`$script:Gui.C.GameLatencia.IsChecked; Measure = `$script:Gui.C.GameMeasurePanel.Children.Count
        Tips = `$script:Gui.C.GameTipsPanel.Children.Count; Hidden = `$hidden; Back = (`$script:Gui.C.GalleryPage.Visibility -eq 'Visible'); Home = [string]`$script:Gui.C.HomeHw.Text
        PageErrors = `$pageErrors; RealStatus = `$realStatus; Pending = [bool]`$script:Gui.Task
        Detail = `$detail; Searched = `$searched; Extreme = `$extreme; Picked = `$picked; CountText = `$countText
        OffStays = `$offStays; Stale = `$stale; Esc = `$esc; Find = `$find; None = `$none; Cleared = `$cleared
        UndoNote = [string]`$script:Gui.C.HomeUndoNote.Text; Journal = (Read-JuicerJournal).Count; Notice = `$notice; Alerts = `$alerts
        Chart = `$chart.Children.Count; Card = [bool]`$card
        Checks = `$script:Gui.Checks.Count; Apps = `$script:Gui.InstallChecks.Count; Cards = `$script:Gui.C.AuditPanel.Children.Count
        Missing = @(`$script:Gui.C.Keys | Where-Object { `$null -eq `$script:Gui.C[`$_] })
        Visible = @(`$script:Gui.InstallChecks.Values | Where-Object { `$_.Check.Visibility -eq 'Visible' }).Count
        Libs = `$script:Gui.C.LibPanel.Children.Count; Report = (Get-Item -LiteralPath `$informe).Length
    }
    `$script:Gui.Window.Close()
    `$r
}
"@)
        try {
            $out = @($ps.Invoke())
            foreach ($e in $ps.Streams.Error) { Write-Host "    $e" }
            $ps.Streams.Error.Count | Should -Be 0
            $r = $out[-1]
            $r.Missing | Should -BeNullOrEmpty
            $r.Checks | Should -BeGreaterThan 30
            $r.Apps | Should -BeGreaterThan 40
            $r.Cards | Should -BeGreaterThan 5
            $r.Visible | Should -Be 1
            $r.Libs | Should -Be 2
            $r.Report | Should -BeGreaterThan 500
            $r.Chart | Should -Be 4
            $r.Card | Should -BeTrue
            $r.IconOk | Should -BeTrue
            $r.IconWidth | Should -BeGreaterOrEqual 32
            $r.Sections | Should -Be 3
            $r.Tiles | Should -Be 3
            $r.Found | Should -Be 1
            $r.PageShown | Should -BeTrue
            $r.Latency | Should -BeTrue
            $r.Measure | Should -Be 1
            $r.Tips | Should -BeGreaterThan 0
            $r.Hidden | Should -Be 7
            $r.Back | Should -BeTrue
            $r.Home | Should -BeLike 'Tu equipo:*'
            $r.PageErrors | Should -BeNullOrEmpty
            $r.Pending | Should -BeFalse
            $r.RealStatus | Should -BeLike 'Steam · *'
            $r.Detail | Should -BeGreaterThan 8
            $r.Searched | Should -BeGreaterOrEqual 1
            $r.Searched | Should -BeLessThan 5
            @($r.Extreme) | Should -Be @(3)
            $r.Picked | Should -BeGreaterThan 0
            $r.CountText | Should -BeLike "$($r.Picked) seleccionado*"
            $r.OffStays | Should -BeTrue
            $r.Stale | Should -BeTrue
            $r.Esc | Should -BeTrue
            $r.Find | Should -BeTrue
            $r.None | Should -BeTrue
            $r.Cleared | Should -BeTrue
            $r.Notice | Should -BeTrue
            $r.Alerts | Should -Be 1
            # Empezar counts the changes the journal holds, not the journal itself.
            if ($r.Journal -eq 0) { $r.UndoNote | Should -BeLike 'Todavía no*' } else { $r.UndoNote | Should -BeLike "*ha hecho $($r.Journal) cambio*" }
        } finally {
            $ps.Dispose()
            $rs.Dispose()
        }
    }

    It 'la ventana hace su trabajo en segundo plano: leer, diagnosticar, aplicar y deshacer' {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $psm = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.psm1'
        [void]$ps.AddScript(@"
Import-Module '$psm' -Force
& (Get-Module WinJuicer) {
    # What the window's timer does, without a window loop to drive it.
    function Wait-Gui {
        `$limit = (Get-Date).AddMinutes(8)
        while ((`$script:Gui.Task -or `$script:Gui.Queue.Count -gt 0) -and (Get-Date) -lt `$limit) {
            if (`$script:Gui.Task -and `$script:Gui.Task.Handle.IsCompleted) { Complete-JuicerGuiTask } else { Start-Sleep -Milliseconds 200 }
        }
    }
    `$null = Show-JuicerGui -NoShow
    Start-JuicerGuiTask 'x' 'Init' @{} { param(`$r) Complete-JuicerGuiInit `$r }
    Wait-Gui
    `$init = @{ Checks = `$script:Gui.Checks.Count; Findings = @(`$script:Gui.Findings).Count; Cpu = `$script:Gui.Hw.Cpu.Name }
    `$on = (Get-JuicerTweakState (Find-JuicerTweak 'pref.extensiones')).State -eq 'Aplicado'
    Start-JuicerGuiTask 'x' 'Run' @{ Toggles = @(@{ Id = 'pref.extensiones'; On = (-not `$on) }) } { param(`$r) `$script:Gui.Last = `$r; Complete-JuicerGuiRun `$r }
    Wait-Gui
    `$flipped = (Get-JuicerTweakState (Find-JuicerTweak 'pref.extensiones')).State -eq 'Aplicado'
    `$ids = @(Read-JuicerJournal | ForEach-Object { `$_.Id })
    Start-JuicerGuiTask 'x' 'Run' @{ Undo = `$ids } { param(`$r) Complete-JuicerGuiRun `$r }
    Wait-Gui
    Start-JuicerGuiTask 'x' 'Debloat' @{} { param(`$r) Show-JuicerGuiDebloat `$r.Apps }
    Wait-Gui
    `$script:Gui.Window.Close()
    @{
        Init = `$init; Flipped = (`$flipped -ne `$on); Outcome = `$script:Gui.Last.Results[0].Outcome; Journal = (Read-JuicerJournal).Count
        Messages = @(`$script:Gui.Silent); Pending = [bool]`$script:Gui.Task
    }
}
"@)
        try {
            $out = @($ps.Invoke())
            foreach ($e in $ps.Streams.Error) { Write-Host "    $e" }
            $ps.Streams.Error.Count | Should -Be 0
            $r = $out[-1]
            foreach ($m in $r.Messages) { Write-Host "    mensaje: $m" }
            $r.Pending | Should -BeFalse
            $r.Init.Cpu | Should -Not -BeNullOrEmpty
            $r.Init.Checks | Should -BeGreaterThan 30
            $r.Init.Findings | Should -BeGreaterThan 5
            $r.Flipped | Should -BeTrue
            $r.Outcome | Should -BeIn @('Aplicado', 'Deshecho')
            $r.Journal | Should -Be 0
            @($r.Messages | Where-Object { $_ -like '`[Error`]*' }) | Should -BeNullOrEmpty
        } finally {
            $ps.Dispose()
            $rs.Dispose()
        }
    }

    It 'el arrancador en una línea comprueba la huella, descomprime y Win Juicer arranca' {
        $out = Join-Path ([IO.Path]::GetTempPath()) ('wj-dist-' + [guid]::NewGuid().ToString('N'))
        $r = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'build/Build-Release.ps1') -Out $out -Version 'prueba'
        # Everything but the last line, which would download the real one.
        $lines = [IO.File]::ReadAllLines($r.Launcher)
        Invoke-Expression (($lines | Where-Object { $_ -notlike 'Start-WinJuicerOneLine *' }) -join "`n")
        # An install folder of its own: the real one is under Program Files and needs administrator.
        $wjRoot = Join-Path $out 'instalado'
        { Start-WinJuicerOneLine -Source $r.Zip -Sha256 ('0' * 64) -Version 'prueba' -NoLaunch -InstallRoot $wjRoot } | Should -Throw '*no coincide*'
        $main = Start-WinJuicerOneLine -Source $r.Zip -Sha256 $r.Sha256 -Version 'prueba' -NoLaunch -InstallRoot $wjRoot
        Test-Path -LiteralPath $main | Should -BeTrue
        Test-Path -LiteralPath (Join-Path (Split-Path -Parent $main) 'src\Gui.ps1') | Should -BeTrue
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        & $ps -NoProfile -ExecutionPolicy Bypass -File $main -Lista | Out-Null
        $LASTEXITCODE | Should -Be 0
        Remove-Item -LiteralPath (Split-Path -Parent $main), $out -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'el texto del proceso elevado se ejecuta tal cual, con acentos, espacios y un apóstrofo en las rutas' {
        # The text the launcher hands over for UAC, which nobody else runs: a package that only leaves a mark.
        $base = Join-Path ([IO.Path]::GetTempPath()) ("wj Ñandú d'Àngel " + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path (Join-Path $base 'paquete') -Force | Out-Null
        try {
            $built = & (Join-Path (Split-Path -Parent $PSScriptRoot) 'build/Build-Release.ps1') -Out (Join-Path $base 'dist') -Version 'prueba'
            Invoke-Expression (([IO.File]::ReadAllLines($built.Launcher) | Where-Object { $_ -notlike 'Start-WinJuicerOneLine *' }) -join "`n")
            [IO.File]::WriteAllText((Join-Path $base 'paquete\WinJuicer.ps1'), '[IO.File]::WriteAllText((Join-Path $PSScriptRoot ''marca.txt''), ''hecho'')')
            $zip = Join-Path $base 'paquete.zip'
            Compress-Archive -Path (Join-Path $base 'paquete\*') -DestinationPath $zip
            $sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            $to = Join-Path $base "Archivos d'aquí"
            $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            # As Start-WinJuicerOneLine does it; -NonInteractive, or an error would wait for a key.
            $run = {
                param($Hash)
                $package = @{ Zip = $zip; Sha256 = $Hash; Version = 'prueba'; Root = $to }
                $cmd = Get-WinJuicerElevatedCommand @package
                # The elevated process gets a fresh environment; from PowerShell 7, this one would inherit
                # its module folders, and Windows PowerShell does not find Get-FileHash with them.
                $modules = $env:PSModulePath
                try {
                    $env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine')
                    $p = Start-Process -FilePath $ps -ArgumentList ('-NonInteractive -NoProfile -ExecutionPolicy Bypass -STA -Command "' + $cmd + '"') -PassThru -WindowStyle Hidden
                } finally {
                    $env:PSModulePath = $modules
                }
                if (-not $p.WaitForExit(120000)) { Stop-Process -Id $p.Id -Force; throw 'el proceso no ha terminado' }
                @(Get-ChildItem -LiteralPath $to -Recurse -File -Filter 'marca.txt' -ErrorAction SilentlyContinue).Count
            }
            Copy-Item -LiteralPath $zip -Destination "$zip.copia"
            & $run ('0' * 64) | Should -Be 0 -Because 'con otra huella no se ejecuta nada'
            Copy-Item -LiteralPath "$zip.copia" -Destination $zip -Force
            & $run $sha | Should -Be 1
        } finally {
            Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'cómo se llaman aquí las tareas de compatibilidad de Windows' {
        # Only to read it in the log: Windows has changed their names before (see privacidad.telemetria).
        $tasks = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\Application Experience\' -ErrorAction SilentlyContinue)
        Write-Host "    Windows $([Environment]::OSVersion.Version)"
        foreach ($t in $tasks) { Write-Host "    $($t.TaskName): $($t.State)" }
        $tasks.Count | Should -BeGreaterOrEqual 0
    }

    It 'las animaciones de otra cuenta se leen donde Windows las guarda' {
        # Assert-JuicerOtherSpi reads them from UserPreferencesMask: that Windows writes them there.
        $b = Get-JuicerBackend
        $mod = Get-Module WinJuicer
        $was = [bool](& $b.SpiGet 0x1042)
        try {
            foreach ($on in (-not $was), $was) {
                & $b.SpiSet 0x1043 $on
                Mock -ModuleName WinJuicer Get-JuicerAccountPath { $Path }
                $same = @{ Id = 'Spi|4163'; Get = 0x1042; Set = 0x1043; Old = $on; Sid = 'S-1-5-21-1-2-3-1001' }
                { & $mod { param($c) Assert-JuicerOtherSpi $c } $same } | Should -Not -Throw
                $same.Old = -not $on
                { & $mod { param($c) Assert-JuicerOtherSpi $c } $same } | Should -Throw '*Efectos de animación*'
            }
        } finally {
            & $b.SpiSet 0x1043 $was
        }
    }

    It 'los cambios de otra cuenta vuelven a su registro, y no al de quien ejecuta' {
        # A real second account, with its own registry, removed at the end.
        $user = 'wjprueba' + [guid]::NewGuid().ToString('N').Substring(0, 4)
        $net = Join-Path $env:SystemRoot 'System32\net.exe'
        $regExe = Join-Path $env:SystemRoot 'System32\reg.exe'
        $sid = ''
        $loaded = $false
        $key = 'Software\WinJuicerPrueba'
        try {
            & $net user $user ('Wj1!' + [guid]::NewGuid().ToString('N').Substring(0, 10)) /add | Out-Null
            if ($LASTEXITCODE -ne 0) { Set-ItResult -Skipped -Because 'este equipo no deja crear una cuenta'; return }
            $sid = (New-Object Security.Principal.NTAccount $user).Translate([Security.Principal.SecurityIdentifier]).Value
            if (-not ('WinJuicerTest.Profile' -as [type])) {
                Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
using System.Text;
namespace WinJuicerTest {
    public static class Profile {
        [DllImport("userenv.dll", CharSet = CharSet.Unicode)]
        public static extern int CreateProfile(string sid, string user, StringBuilder path, uint size);
    }
}
'@
            }
            $path = New-Object Text.StringBuilder 260
            $code = [WinJuicerTest.Profile]::CreateProfile($sid, $user, $path, 260)
            if ($code -ne 0) { Set-ItResult -Skipped -Because "Windows no ha creado su perfil ($code)"; return }

            $capture = @{ Type = 'Registry'; Id = 'reg|hkcu\software\winjuicerprueba|valor'; Path = "HKCU\$key"; Name = 'Valor'; Old = $null; CreatedKeys = @("HKCU\$key"); Sid = $sid }
            $entry = @{ Id = 'prueba.cuenta'; Title = 'Prueba'; Category = 'x'; Reboot = 'No'; AppliedAt = '2026-12-01T00:00:00'; Actions = @($capture) }
            Save-JuicerJournal @($entry)
            Write-JuicerReg "HKCU\$key" 'Valor' 'DWord' 7
            # Its session is not open.
            $r = Undo-JuicerTweak 'prueba.cuenta'
            $r.Outcome | Should -Be 'Error'
            $r.Message | Should -BeLike "*$user*sesión abierta*"
            (Read-JuicerJournal).Count | Should -Be 1

            & $regExe load "HKU\$sid" (Join-Path $path.ToString() 'NTUSER.DAT') 2>&1 | Out-Null
            $LASTEXITCODE | Should -Be 0
            $loaded = $true
            Write-JuicerReg "HKU\$sid\$key" 'Valor' 'DWord' 1
            Get-JuicerEntryAccount (Read-JuicerJournal)[0] | Should -BeLike "*$user"
            $r = Undo-JuicerTweak 'prueba.cuenta'
            $r.Outcome | Should -Be 'Deshecho' -Because $r.Message
            Test-JuicerRegKey "HKU\$sid\$key" | Should -BeFalse
            (Read-JuicerReg "HKCU\$key" 'Valor').Value | Should -Be 7
        } finally {
            Save-JuicerJournal @()
            Remove-JuicerReg "HKCU\$key" 'Valor'
            [void](& (Get-JuicerBackend).KeyDelete "HKCU\$key")
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            if ($loaded) { & $regExe unload "HKU\$sid" 2>&1 | Out-Null }
            if ($sid) { Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction SilentlyContinue | Remove-CimInstance -ErrorAction SilentlyContinue }
            & $net user $user /delete 2>&1 | Out-Null
            # The last program run must not leave its code to whoever asks for it next.
            $global:LASTEXITCODE = 0
        }
    }

    It 'añade y quita una exclusión de Defender' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('wj-def-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $t = New-JuicerDefenderTweak $dir 'Prueba'
            $r = Invoke-JuicerTweak $t
            if ($r.Outcome -eq 'Error') { Set-ItResult -Skipped -Because "Defender no está disponible: $($r.Message)"; return }
            $r.Outcome | Should -Be 'Aplicado'
            (Undo-JuicerTweak $t.Id).Outcome | Should -Be 'Deshecho'
            (Get-JuicerTweakState $t).State | Should -Be 'Pendiente'
        } finally {
            Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
        }
    }

    It 'WinJuicer.ps1 arranca en Windows PowerShell 5.1 desde la línea de órdenes' {
        $script = Join-Path (Split-Path -Parent $PSScriptRoot) 'WinJuicer.ps1'
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        & $ps -NoProfile -ExecutionPolicy Bypass -File $script -Lista | Out-Host
        $LASTEXITCODE | Should -Be 0
        & $ps -NoProfile -ExecutionPolicy Bypass -File $script -Perfil Extremo -Simular -Si | Out-Host
        $LASTEXITCODE | Should -Be 0
        & $ps -NoProfile -ExecutionPolicy Bypass -File $script -Aplicar 'no.existe' -Si | Out-Host
        $LASTEXITCODE | Should -Be 2
        & $ps -NoProfile -ExecutionPolicy Bypass -File $script -Equipo | Out-Host
        $LASTEXITCODE | Should -Be 0
        & $ps -NoProfile -ExecutionPolicy Bypass -File $script -Recomendado -Simular -Si | Out-Host
        $LASTEXITCODE | Should -Be 0
    }

    # Before the protection: once its task exists, a firewall change starts
    # it, and it would filter the runner's own DNS.
    It 'el cortafuegos: escribe una regla como las de la protección (apagada), la lee igual y la quita' {
        $b = Get-JuicerBackend
        $m = Get-Module WinJuicer
        $remote = @(& $m { ConvertFrom-JuicerAddressSet (Get-JuicerAddressComplement (ConvertTo-JuicerAddressSet @('0.0.0.0', '127.0.0.0/8', '::', '::1', '185.228.168.168', '2a0d:2a00:1::'))) })
        $rule = @{ Name = 'WinJuicer-Prueba-DNS'; Title = 'Win Juicer: prueba'; Description = 'Prueba de Win Juicer'; Protocol = 'UDP'; Port = '53'; Remote = $remote }
        try {
            & $b.FwSet $rule 'Win Juicer - Prueba' -Disabled
            # The backend hands the list over whole: assigned, not wrapped in @().
            $r = & $b.FwRules @('WinJuicer-Prueba-DNS', 'WinJuicer-No-Existe')
            $r.Count | Should -Be 1
            foreach ($x in $r[0].RemoteAddress) { Write-Host "    $x" }
            $r[0].Enabled | Should -BeFalse
            & $m { param($w, $h) Test-JuicerShieldFwRule $w $h } $rule $r[0] | Should -BeFalse
            $on = $r[0].Clone()
            $on.Enabled = $true
            & $m { param($w, $h) Test-JuicerShieldFwRule $w $h } $rule $on | Should -BeTrue
            # Written again over itself: still one rule.
            & $b.FwSet $rule 'Win Juicer - Prueba' -Disabled
            @(Get-NetFirewallRule -Name 'WinJuicer-Prueba-DNS' -ErrorAction SilentlyContinue).Count | Should -Be 1
            $s = & $b.FwState
            Write-Host "    Perfiles apagados: $(@($s.Off) -join ', '); otro cortafuegos: $($s.ThirdParty)"
        } finally {
            Remove-NetFirewallRule -Name 'WinJuicer-Prueba-DNS' -ErrorAction SilentlyContinue
        }
        @(Get-NetFirewallRule -Name 'WinJuicer-Prueba-DNS' -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    # Last: it is for good, and the runner is thrown away after. The runner's
    # network stays as it is: its adapters and its firewall are pretend ones
    # here, and the task is stopped at the end, before anything can start it.
    It 'activa la protección contra contenido adulto: políticas, hosts, su tarea y su copia, sin tocar la red del runner' {
        $b = Get-JuicerBackend
        $saved = @{ DnsSet = $b.DnsSet; All = $b.NetAdaptersAll; FwSet = $b.FwSet; FwRules = $b.FwRules; FwOn = $b.FwOn }
        $calls = New-Object System.Collections.ArrayList
        $rules = @{}
        $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        $before = [IO.File]::ReadAllText($hosts)
        try {
            $b.NetAdaptersAll = { , @(@{ Guid = '{0F0F0F0F-0000-0000-0000-000000000001}'; Name = 'Prueba'; Ipv6 = $true }) }
            $b.DnsSet = { param($i, $v4, $v6) [void]$calls.Add(@($i) + @($v4)) }.GetNewClosure()
            $b.FwSet = { param($Rule, $Group) $rules[$Rule.Name] = @{ Name = $Rule.Name; Enabled = $true; Action = 'Block'; Direction = 'Outbound'; Profile = 'Any'; Protocol = $Rule.Protocol; RemotePort = @($Rule.Port); RemoteAddress = @($Rule.Remote) } }.GetNewClosure()
            $b.FwRules = { param($Names) , @($Names | ForEach-Object { $rules[$_] } | Where-Object { $_ }) }.GetNewClosure()
            $b.FwOn = { param($Profiles) [void]$calls.Add('perfiles') }.GetNewClosure()
            $r = @(Enable-JuicerShield)
            foreach ($x in $r) { Write-Host "    $x" }
            Test-JuicerShield | Should -BeTrue
            (Get-JuicerShieldInfo).Level | Should -Be 2
            @($calls | Where-Object { $_ -ne 'perfiles' }).Count | Should -Be 1
            $rules.Count | Should -Be 6
            $chrome = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Google\Chrome'
            $chrome.ForceGoogleSafeSearch | Should -Be 1
            $chrome.DnsOverHttpsMode | Should -Be 'off'
            $chrome.IncognitoModeAvailability | Should -Be 1
            $chrome.ProxyMode | Should -Be 'direct'
            (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Edge').InPrivateModeAvailability | Should -Be 1
            (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS').Locked | Should -Be 1
            (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox').DisablePrivateBrowsing | Should -Be 1
            # The hosts file: what it had, and the protection's block; Windows reads it.
            $now = [IO.File]::ReadAllText($hosts)
            $now.StartsWith($before.TrimEnd()) | Should -BeTrue
            $now | Should -Match '(?m)^0\.0\.0\.0 api\.sec-tunnel\.com\r?$'
            @(Resolve-DnsName -Name 'api.sec-tunnel.com' -Type A -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -eq '0.0.0.0' }).Count | Should -BeGreaterThan 0
            @(Add-JuicerShieldBlock 'ejemplo.com') | Should -Be @('ejemplo.com', 'www.ejemplo.com')
            [IO.File]::ReadAllText($hosts) | Should -Match '(?m)^0\.0\.0\.0 www\.ejemplo\.com\r?$'
            # The lists of whole sites, as the registry hands them to each browser. Firefox wants «1» first.
            $chrome.ProxySettings | Should -Be '{"ProxyMode":"direct"}'
            (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox').IPProtectionAvailable | Should -Be 0
            $urls = Get-Item 'HKLM:\SOFTWARE\Policies\Google\Chrome\URLBlocklist'
            @($urls.GetValueNames() | ForEach-Object { $urls.GetValue($_) } | Sort-Object) | Should -Be @('ejemplo.com', 'mojeek.com', 'qwant.com')
            $foxPath = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter\Block'
            Remove-ItemProperty -LiteralPath $foxPath -Name '1'
            @(Repair-JuicerShield) | Should -Contain 'Firefox: sitios bloqueados enteros'
            $fox = Get-Item $foxPath
            $fox.GetValueNames()[0] | Should -Be '1'
            @($fox.GetValueNames() | ForEach-Object { $fox.GetValue($_) } | Sort-Object) | Should -Be @('*://*.ejemplo.com/*', '*://*.mojeek.com/*', '*://*.qwant.com/*')
            $t = Get-ScheduledTask -TaskName 'Win Juicer - Protección contra contenido adulto' -ErrorAction Stop
            $t.Principal.UserId | Should -Be 'SYSTEM'
            @($t.Triggers).Count | Should -BeGreaterOrEqual 4
            $t.Actions[0].Arguments | Should -BeLike '*-ProteccionAdultos Mantener*'
            (Get-ItemProperty 'HKLM:\SOFTWARE\WinJuicer\Proteccion').Tarea | Should -Be 2
            # All in place: only the pretend adapter, which keeps nothing, is redone.
            @(Repair-JuicerShield | Where-Object { $_ -notlike 'DNS filtrado*' -and $_ -notlike 'Cortafuegos de Windows*' }) | Should -BeNullOrEmpty
            # Its task, switched off from Windows, is made again.
            Disable-ScheduledTask -TaskName $t.TaskName | Out-Null
            @(Repair-JuicerShield) | Should -Contain 'La tarea que la mantiene'
            [string](Get-ScheduledTask -TaskName $t.TaskName).State | Should -Not -Be 'Disabled'
            # The copy the task runs answers, from Windows PowerShell.
            $copy = Join-Path $env:ProgramFiles 'WinJuicer\WinJuicer.ps1'
            Test-Path -LiteralPath $copy | Should -BeTrue
            $out = & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File $copy -ProteccionAdultos Estado 2>&1
            $LASTEXITCODE | Should -Be 0
            ($out -join ' ') | Should -BeLike '*ACTIVA*'
            ($out -join ' ') | Should -BeLike '*ejemplo.com*'
            Test-HelpAsStandardUser $copy
        } finally {
            foreach ($k in 'DnsSet', 'FwSet', 'FwRules', 'FwOn') { $b[$k] = $saved[$k] }
            $b.NetAdaptersAll = $saved.All
            Disable-ScheduledTask -TaskName 'Win Juicer - Protección contra contenido adulto' -ErrorAction SilentlyContinue | Out-Null
        }
    }
}

# Read-only, so it needs neither an administrator nor the variable above: the audio interop
# has to compile in whichever PowerShell runs the tests and in Windows PowerShell 5.1 (the one
# the helper script runs in), and the diagnosis has to answer on a runner with no sound card.
Describe 'Audio en Windows de verdad' -Tag 'Windows' -Skip:(-not $OnWindows) {
    It 'la parte nativa compila en esta PowerShell' {
        { & (Get-Module WinJuicer) { Initialize-JuicerAudio } } | Should -Not -Throw
        ('WinJuicer.AudioProbe' -as [type]) | Should -Not -BeNullOrEmpty
        ('WinJuicer.AudioHold' -as [type]) | Should -Not -BeNullOrEmpty
    }

    It 'la parte nativa compila en Windows PowerShell 5.1 (C# 5), la que ejecuta el script de la tarea' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('wjaudio-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            [IO.File]::WriteAllText((Join-Path $dir 'fuente.cs'), (& (Get-Module WinJuicer) { $script:AudioCSharp }), (New-Object Text.UTF8Encoding $false))
            [IO.File]::WriteAllText((Join-Path $dir 'compilar.ps1'), "`$ErrorActionPreference = 'Stop'`nAdd-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path `$PSScriptRoot 'fuente.cs')))`n[WinJuicer.AudioProbe] | Out-Null`n'compilado'", (New-Object Text.UTF8Encoding $true))
            $out = & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'compilar.ps1') 2>&1
            $LASTEXITCODE | Should -Be 0 -Because ($out -join ' ')
            ($out -join ' ') | Should -BeLike '*compilado*'
        } finally {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'el diagnóstico responde sin lanzar, con o sin tarjeta de sonido: nada o una salida bien formada' {
        # Called directly, not inside { } | Should -Not -Throw: that block runs in
        # a child scope and the assignment would be lost. A throw fails the test anyway.
        $info = & (Get-Module WinJuicer) { Get-WinAudioInfo }
        if ($null -ne $info) {
            $info.Name | Should -Not -BeNullOrEmpty
            $info.Bluetooth | Should -BeOfType [bool]
            $info.SampleRate | Should -BeGreaterOrEqual 0
            @(Get-JuicerAudioFindings $info).Count | Should -BeGreaterThan 0
            @(Get-JuicerReadyStatus @{ Audio = $info } | Where-Object { $_.Key -like 'audio-*' }).Count | Should -BeGreaterThan 0
        }
        # The tweak decides from the same read: a reason or nothing, never an error.
        { Get-JuicerAudioSkip } | Should -Not -Throw
        { Get-JuicerAudioAudit } | Should -Not -Throw
        $h = & (Get-JuicerBackend).AudioHelperState
        $h.Installed | Should -BeOfType [bool]
    }
}

Describe 'Tareas sin ventana (conhost --headless)' {
    It 'Windows 11: conhost --headless con la ruta completa de powershell, todo entre comillas' {
        $c = Get-JuicerHiddenTaskCommand -Script 'C:\Program Files\WinJuicer\WinJuicer.ps1' -Arguments '-Mantener' -Build 22631 -PowerShell 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe' -SystemRoot 'C:\WINDOWS'
        $c.Execute | Should -BeLike '*conhost.exe'
        $c.Argument | Should -Be '--headless "C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Program Files\WinJuicer\WinJuicer.ps1" -Mantener'
    }

    It 'sin argumentos extra no deja un espacio sobrante' {
        $c = Get-JuicerHiddenTaskCommand -Script 'C:\Users\Ana Maria\AppData\Local\WinJuicer\a.ps1' -Build 19041 -PowerShell 'C:\W\powershell.exe' -SystemRoot 'C:\W'
        $c.Argument | Should -BeLike '--headless "C:\W\powershell.exe" *-File "C:\Users\Ana Maria\AppData\Local\WinJuicer\a.ps1"'
    }

    It 'antes de la build 19041 sigue con powershell.exe directo' {
        $c = Get-JuicerHiddenTaskCommand -Script 'C:\a b\x.ps1' -Build 18363 -PowerShell 'C:\W\powershell.exe' -SystemRoot 'C:\W'
        $c.Execute | Should -Be 'C:\W\powershell.exe'
        $c.Argument | Should -Be '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\a b\x.ps1"'
    }

    It 'la reparación: sólo cambia las acciones de powershell.exe con -File' {
        $args1 = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Program Files\WinJuicer\WinJuicer.ps1" -Mantener'
        $fix = Get-JuicerTaskActionFix -Execute 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument $args1 -Build 22631 -SystemRoot 'C:\WINDOWS'
        $fix.Execute | Should -BeLike '*conhost.exe'
        $fix.Argument | Should -Be ('--headless "C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe" ' + $args1)
        # Already fixed, an old Windows, other programs and odd arguments are left alone.
        Get-JuicerTaskActionFix -Execute 'C:\WINDOWS\System32\conhost.exe' -Argument ('--headless x ' + $args1) -Build 22631 | Should -BeNullOrEmpty
        Get-JuicerTaskActionFix -Execute 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument $args1 -Build 18363 | Should -BeNullOrEmpty
        Get-JuicerTaskActionFix -Execute 'C:\Tools\otra.exe' -Argument $args1 -Build 22631 | Should -BeNullOrEmpty
        Get-JuicerTaskActionFix -Execute 'C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument '-Command x' -Build 22631 | Should -BeNullOrEmpty
        Get-JuicerTaskActionFix -Execute '' -Argument '' -Build 22631 | Should -BeNullOrEmpty
    }

    It 'fuera de Windows, reparar no hace nada ni lanza' -Skip:(& (Get-Module WinJuicer) { Test-JuicerWindows }) {
        { Repair-JuicerTaskWindows } | Should -Not -Throw
    }
}

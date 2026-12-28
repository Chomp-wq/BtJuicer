# Games: which program is measured and on which graphics card, frame generation, when two measurements can
# be compared, the rate worked out from them, which .exe is the game, what follows it when that changes,
# games that fail after being optimized, and the covers without internet.
# Every test works on the in-memory machine, the throwaway home of Initialize-JuicerTest and TestDrive.

BeforeDiscovery {
    $script:PlayWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Wj = Get-Module WinJuicer
    $script:PlaySig = '144|VRR|AUS27A3'

    # Rows like PresentMon's CSV, all of the same frame time.
    function New-PlayRows {
        param([string]$App = 'juego.exe', [int]$ProcessId = 100, [int]$Count = 100, [double]$Ms = 10.0, [string]$Type = '', [double]$Work = 4.0)
        $inv = [Globalization.CultureInfo]::InvariantCulture
        for ($i = 0; $i -lt $Count; $i++) {
            $o = [ordered]@{
                Application = $App; ProcessID = [string]$ProcessId; SwapChainAddress = '0x1'; SyncInterval = '0'; AllowsTearing = '1'; PresentMode = 'Hardware: Independent Flip'
                FrameTime = $Ms.ToString('F4', $inv); CPUBusy = ($Work * 0.8).ToString($inv); GPUBusy = $Work.ToString($inv)
            }
            if ($Type) { $o.FrameType = $Type }
            [pscustomobject]$o
        }
    }

    # A measurement of an even game, with what it was made with.
    function New-PlayResult {
        param([double]$Ms = 10.0, [hashtable]$Over = @{})
        $r = Measure-JuicerFrames @(New-PlayRows -Ms $Ms)
        $r.Remove('Series')
        $r.Date = '2026-10-01T20:15:00'
        $r.Cap = 0; $r.Signature = $script:PlaySig; $r.Power = 'AC'; $r.Throttled = $false
        foreach ($k in $Over.Keys) { if ($null -eq $Over[$k]) { $r.Remove($k) } else { $r[$k] = $Over[$k] } }
        $r
    }

    function New-PlayMonitor {
        param([int]$Hz = 144)
        @{
            Display = [pscustomobject]@{ Monitor = 'VG27AQ'; MonitorId = '\\?\DISPLAY#AUS27A3#5&1&0&UID1#{e6f07b5f}'; Hz = $Hz; MaxHz = $Hz; ExactHz = [double]$Hz; Primary = $true; RefreshRates = @(60, $Hz) }
            Info = @{ Brand = 'ASUS'; Name = 'VG27AQ' }; Vrr = @{ Min = 48; Max = $Hz; Kind = 'FreeSync'; Trusted = $true }
        }
    }

    function New-PlayFile {
        param([string]$Path)
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        [IO.File]::WriteAllText($Path, 'x')
        $Path
    }

    # The files these tests write in the home, and nothing else.
    function Clear-PlayState {
        foreach ($n in 'diario.json', 'diario.1.json', 'frame-pacer.json', 'juegos.json', 'juegos-fps.json', 'graficas.json', 'monitores.json') {
            Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -ErrorAction SilentlyContinue
        }
    }

    function Get-PlayIds {
        $all = Read-JuicerJournal
        @($all | ForEach-Object { ([string]$_.Id).ToLowerInvariant() })
    }
}

Describe 'Qué programa se mide' {
    BeforeAll {
        # A video on the other screen presents more frames than the game.
        $script:TwoApps = @(New-PlayRows 'reproductor.exe' 200 400) + @(New-PlayRows 'juego.exe' 100 300) + @(New-PlayRows 'chrome.exe' 300 900)
    }

    It 'el que tenía la ventana delante, aunque otro muestre más fotogramas' {
        $g = Find-JuicerGameRows $TwoApps '' @{ 100 = 40; 200 = 5 }
        $g.How | Should -Be 'Delante'
        $g.Rows[0].Application | Should -Be 'juego.exe'
        $g.Rows.Count | Should -Be 300
    }

    It 'sin una ventana clara, uno de los juegos encontrados en este PC' {
        # A Store game's window belongs to ApplicationFrameHost: its number is in no row.
        $fronts = @(@{}, @{ 999 = 50 }, @{ 100 = 10; 200 = 10 })
        foreach ($front in $fronts) {
            $g = Find-JuicerGameRows $TwoApps '' $front @('juego.exe', 'otro.exe')
            $g.How | Should -Be 'Biblioteca'
            $g.Rows[0].Application | Should -Be 'juego.exe'
        }
    }

    It 'si no, el que más fotogramas mostró, pero nunca un navegador, y dice que no es seguro' {
        $g = Find-JuicerGameRows $TwoApps
        $g.How | Should -Be 'Mayor'
        $g.Rows[0].Application | Should -Be 'reproductor.exe'
        # The browser in front of everything is not a game either.
        (Find-JuicerGameRows $TwoApps '' @{ 300 = 50 }).How | Should -Be 'Mayor'
        (Find-JuicerGameRows @(New-PlayRows 'obs64.exe' 5 500)).How | Should -Be ''
        @((Find-JuicerGameRows @(New-PlayRows 'chrome.exe' 5 500)).Rows).Count | Should -Be 0
    }

    It 'cuando se pide un programa, ése y no otro' {
        $g = Find-JuicerGameRows $TwoApps 'chrome.exe' @{ 100 = 40 } @('juego.exe')
        $g.How | Should -Be 'Pedido'
        $g.Rows[0].Application | Should -Be 'chrome.exe'
        (Find-JuicerGameRows $TwoApps 'nada.exe').How | Should -Be ''
    }

    It 'los juegos encontrados salen de la lista recordada, sin los que no son juegos' {
        Clear-PlayState
        $s = Read-JuicerLibraryState
        $s.Exe = @{ 'steam:1' = 'C:\Juegos\Uno\Uno.exe'; 'steam:2' = 'C:\Juegos\Dos\Dos.exe'; 'steam:3' = '' }
        $s.Hidden = @('steam:2')
        Save-JuicerLibraryState $s
        @(Get-JuicerKnownGameExes) | Should -Be @('uno.exe')
        Clear-PlayState
        @(Get-JuicerKnownGameExes).Count | Should -Be 0
    }
}

Describe 'Una medida de principio a fin, con un PresentMon de mentira' {
    BeforeEach {
        $script:M = New-FakeMachine
        Clear-PlayState
        $script:PlayCsv = Join-Path $TestDrive ('fps-' + [guid]::NewGuid().ToString('N') + '.csv')
        @(New-PlayRows 'reproductor.exe' 200 400) + @(New-PlayRows 'juego.exe' 100 300) | Export-Csv -LiteralPath $PlayCsv -NoTypeInformation -Encoding UTF8
        Mock -ModuleName WinJuicer Get-JuicerPresentMon { 'PresentMon.exe' }
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        Mock -ModuleName WinJuicer Get-JuicerProcessCpu { @() }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Cpu = @{ Threads = 8 }; Gpus = @() } }
        Mock -ModuleName WinJuicer Get-JuicerDisplays { @() }
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $null }
        Mock -ModuleName WinJuicer Get-JuicerPowerSource { 'AC' }
        # Writes the measurement where it is asked to, and «ends» after the window has been looked at a few times.
        Mock -ModuleName WinJuicer Start-Process {
            $list = @($ArgumentList)
            # nvidia-smi, on a PC that has it, is not the measurement.
            if ($list[0] -eq '--output_file') { Copy-Item -LiteralPath $script:PlayCsv -Destination ([string]$list[1]).Trim('"') }
            $proc = [pscustomobject]@{ Id = 0; ExitCode = 0; Calls = 0 }
            $proc | Add-Member -MemberType ScriptProperty -Name HasExited -Value { $this.Calls++; $this.Calls -gt 4 }
            $proc | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { $true }
            $proc
        }
    }
    AfterEach { Clear-PlayState }

    It 'con el juego delante, mide el juego y lo guarda' {
        $M.Backend.State.ForegroundPid = 100
        $f = @(Invoke-JuicerFrameCapture -Seconds 5 -Delay 0)
        @($f | Where-Object { $_.Title -like 'Media 100 FPS*' })[0].Area | Should -Be 'Juego: juego.exe'
        @($f | Where-Object { $_.Title -like '*¿No es tu juego?' }).Count | Should -Be 0
        @($f | Where-Object { $_.Title -like 'En segundo plano*' }).Count | Should -Be 0 -Because 'no había nada'
        $h = @(Read-JuicerFrameHistory)
        $h.Count | Should -Be 1
        $h[0].Application | Should -Be 'juego.exe'
        $h[0].Power | Should -Be 'AC'
        Get-JuicerFrameChart 'juego.exe' | Should -Not -BeNullOrEmpty
    }

    It 'si no se sabe si es un juego, lo pregunta y no guarda nada' {
        $f = @(Invoke-JuicerFrameCapture -Seconds 5 -Delay 0)
        $ask = @($f | Where-Object { $_.Title -eq 'Se ha medido reproductor.exe. ¿No es tu juego?' })
        $ask.Count | Should -Be 1
        $ask[0].Detail | Should -BeLike '*no se guarda*'
        # What was measured is still told.
        @($f | Where-Object { $_.Title -like 'Media 100 FPS*' }).Count | Should -Be 1
        @(Read-JuicerFrameHistory).Count | Should -Be 0
        Get-JuicerFrameChart 'reproductor.exe' | Should -BeNullOrEmpty
    }
}

Describe 'Generación de fotogramas' {
    It 'cuenta los generados por <Name>, que no tienen tiempo propio' -ForEach @(
        @{ Name = 'AMD (el doble)'; Type = 'AMD AFMF'; Made = 1; Pct = 50; Shown = 200 }
        @{ Name = 'XeSS (el cuádruple)'; Type = 'Intel XeSS-FG'; Made = 3; Pct = 75; Shown = 400 }
    ) {
        $rows = @(1..200 | ForEach-Object {
                New-PlayRows -Count 1 -Ms 10 -Type 'Application'
                New-PlayRows -Count $Made -Ms 0 -Type $Type
            })
        $r = Measure-JuicerFrames $rows
        $r.Generated | Should -Be $Pct
        $r.AvgFps | Should -Be 100
        $f = @(Get-JuicerFrameFindings $r $null 240 | Where-Object { $_.Title -like 'Generación de fotogramas activa*' })
        $f.Count | Should -Be 1
        $f[0].Detail | Should -BeLike "*El juego calcula 100 FPS; en pantalla se ven unos $Shown contando los generados*"
        # At three or four times, «half of them» would be false.
        foreach ($engine in 'nvidia', 'rtss') {
            $note = @(Get-JuicerPacerFindings $r 100 0 $engine | Where-Object { $_.Title -like 'Generación de fotogramas*' })
            $note.Count | Should -Be 1
            $note[0].Detail | Should -Not -BeLike '*la mitad*'
        }
    }

    It 'sin generados, o sin esa columna, es 0' {
        (Measure-JuicerFrames @(New-PlayRows -Type 'Application')).Generated | Should -Be 0
        (Measure-JuicerFrames @(New-PlayRows)).Generated | Should -Be 0
    }

    It 'la de DLSS y FSR no se ve: si el juego puede usarla, lo avisa sin darla por activada' {
        $r = New-PlayResult -Over @{ FgPossible = 'DLSS Frame Generation' }
        $f = @(Get-JuicerFrameFindings $r $null 144 | Where-Object { $_.Title -like 'Este juego puede usar generación de fotogramas (DLSS Frame Generation)' })
        $f.Count | Should -Be 1
        $f[0].Severity | Should -Be 'Info'
        $f[0].Detail | Should -BeLike 'Si la tienes activada, estas cifras la incluyen*'
        @(Get-JuicerFrameFindings (New-PlayResult) $null 144 | Where-Object { $_.Title -like '*generación de fotogramas*' }).Count | Should -Be 0
    }
}

Describe 'Qué gráfica usa el juego, y cuánta de su memoria' {
    BeforeAll {
        $script:LuidI = '0x00000000_0x0000AAAA'
        $script:LuidN = '0x00000000_0x0000BBBB'
        $script:Hybrid = @(@{ Name = 'Intel(R) UHD Graphics'; Luid = $LuidI; Memory = 134217728 }, @{ Name = 'NVIDIA GeForce RTX 4060 Laptop GPU'; Luid = $LuidN; Memory = 8000000000 })

        function New-PlayEngine {
            param([int]$ProcessId, [string]$Luid, [double]$Pct, [string]$Type = '3D')
            @{ Name = "pid_${ProcessId}_luid_${Luid}_phys_0_eng_0_engtype_$Type"; Pct = $Pct }
        }
    }

    It 'entiende los nombres de los contadores de Windows' {
        $n = ConvertFrom-JuicerGpuEngineName 'pid_1234_luid_0x00000000_0x0000D1A2_phys_0_eng_0_engtype_3D'
        $n.Pid | Should -Be 1234
        $n.Luid | Should -Be '0x00000000_0x0000D1A2'
        $n.Type | Should -Be '3D'
        ConvertFrom-JuicerGpuEngineName '_Total' | Should -BeNullOrEmpty
    }

    It 'sólo cuenta el uso 3D del propio juego, y sólo si está claro' {
        # The desktop draws on the integrated card, and the game's finished frames are copied to it.
        $s = @((New-PlayEngine 1234 $LuidN 90), (New-PlayEngine 77 $LuidI 60), (New-PlayEngine 1234 $LuidI 80 'Copy'))
        Select-JuicerGameLuid $s 1234 | Should -Be $LuidN
        Select-JuicerGameLuid @((New-PlayEngine 1234 $LuidN 50), (New-PlayEngine 1234 $LuidI 50)) 1234 | Should -Be ''
        Select-JuicerGameLuid @((New-PlayEngine 1234 $LuidI 3)) 1234 | Should -Be ''
        Select-JuicerGameLuid @() 1234 | Should -Be ''
    }

    It 'avisa si el juego va por la integrada teniendo otra' {
        $g = Get-JuicerGameGpu $Hybrid @((New-PlayEngine 1234 $LuidI 95)) @() 1234
        $g.Used | Should -Be 'Intel(R) UHD Graphics'
        $g.Better | Should -Be 'NVIDIA GeForce RTX 4060 Laptop GPU'
        $f = @(Get-JuicerFrameFindings (New-PlayResult -Over @{ GpuUsed = $g.Used; GpuBetter = $g.Better }) $null 144 | Where-Object { $_.Title -like 'Este juego está usando la gráfica integrada*' })
        $f.Count | Should -Be 1
        $f[0].Title | Should -Be 'Este juego está usando la gráfica integrada (Intel(R) UHD Graphics), no la NVIDIA GeForce RTX 4060 Laptop GPU'
    }

    It 'no dice nada si va por la buena, si no está claro o si sólo hay una' {
        (Get-JuicerGameGpu $Hybrid @((New-PlayEngine 1234 $LuidN 95)) @() 1234).Better | Should -Be ''
        (Get-JuicerGameGpu $Hybrid @() @() 1234).Better | Should -Be ''
        (Get-JuicerGameGpu @($Hybrid[0]) @((New-PlayEngine 1234 $LuidI 95)) @() 1234).Better | Should -Be ''
        # Remote and virtual cards are not another card.
        (Get-JuicerGameGpu @($Hybrid[0], @{ Name = 'Parsec Virtual Display Adapter'; Luid = $LuidN; Memory = 0 }) @((New-PlayEngine 1234 $LuidI 95)) @() 1234).Better | Should -Be ''
    }

    It 'cuánta memoria de vídeo usó, también con una AMD' {
        $amd = @(@{ Name = 'AMD Radeon RX 6700 XT'; Luid = $LuidN; Memory = 12000000000 })
        $mem = @(@{ Name = "luid_${LuidN}_phys_0"; Bytes = 9000000000 }, @{ Name = "luid_${LuidN}_phys_0"; Bytes = 11760000000 }, @{ Name = "luid_${LuidI}_phys_0"; Bytes = 1 })
        (Get-JuicerGameGpu $amd @() $mem 1234).VramUsedPct | Should -Be 98
        (Get-JuicerGameGpu $amd @() @() 1234).VramUsedPct | Should -BeNullOrEmpty
        # An integrated card has none of its own.
        (Get-JuicerGameGpu @($Hybrid[0]) @() @(@{ Name = "luid_${LuidI}_phys_0"; Bytes = 134217728 }) 1234).VramUsedPct | Should -BeNullOrEmpty
    }

    It 'los contadores se leen sólo cuando dicen algo' {
        $w = Get-JuicerGpuWatch $Hybrid $true
        $w.Engines | Should -BeTrue
        $w.Memory | Should -BeFalse
        (Get-JuicerGpuWatch @($Hybrid[1]) $true).Engines | Should -BeFalse
        (Get-JuicerGpuWatch @(@{ Name = 'AMD Radeon RX 6700 XT'; Luid = $LuidN; Memory = 1 }) $false).Memory | Should -BeTrue
        (Get-JuicerGpuWatch @() $false).Memory | Should -BeFalse
    }

    It 'lo que se le pregunta a Windows está puesto en su sitio' {
        $real = New-JuicerWindowsBackend
        foreach ($n in 'ForegroundPid', 'GpuAdapters', 'GpuEngines', 'GpuMemory', 'AppLogOldest') { $real[$n] | Should -Not -BeNullOrEmpty -Because $n }
    }

    It 'pregunta de verdad por las gráficas y por la ventana de delante sin fallar' -Skip:(-not $PlayWindows) {
        $cards = @(& $Wj { Get-WinGpuAdapters })
        foreach ($c in $cards) {
            $c.Name | Should -Not -BeNullOrEmpty
            $c.Luid | Should -Match '^0x[0-9A-F]{8}_0x[0-9A-F]{8}$'
        }
        $id = & $Wj { Get-WinForegroundPid }
        $id | Should -BeOfType [int]
        $since = & $Wj { Get-WinAppLogOldest }
        $since | Should -BeOfType [datetime]
    }
}

Describe 'Comparar dos medidas' {
    It 'no juzga si cambió <Name>, y dice por qué' -ForEach @(
        @{ Name = 'el límite'; Was = @{ Cap = 0 }; Now = @{ Cap = 171 }; Why = 'antes sin límite, ahora a 171 FPS' }
        @{ Name = 'la corriente'; Was = @{ Power = 'AC' }; Now = @{ Power = 'DC' }; Why = 'antes enchufado, ahora con batería' }
        @{ Name = 'el monitor'; Was = @{ Signature = '60|Fijo|otro' }; Now = @{}; Why = 'ha cambiado el monitor*' }
        @{ Name = 'que la gráfica se frenara'; Was = @{ Throttled = $true }; Now = @{}; Why = 'en la medida anterior la gráfica se frenó' }
        @{ Name = 'lo que se guardaba'; Was = @{ Power = $null }; Now = @{}; Why = 'la medida anterior no guardó con qué se hizo' }
        @{ Name = 'lo que se guardaba (el límite)'; Was = @{ Cap = $null }; Now = @{}; Why = 'la medida anterior no guardó con qué se hizo' }
    ) {
        # 100 → 200 FPS: if it were judged, it would be a clear «mejor».
        $before = New-PlayResult -Ms 10 -Over $Was
        $after = New-PlayResult -Ms 5 -Over $Now
        Get-JuicerCompareBlocker $before $after | Should -BeLike $Why
        Get-JuicerComparableFrameResult @($before) $after | Should -BeNullOrEmpty
        $c = @(Get-JuicerFrameFindings $after $before 240 | Where-Object { $_.Title -like 'Respecto al*' })
        $c.Count | Should -Be 1
        $c[0].Severity | Should -Be 'Info'
        $c[0].Title | Should -BeLike '*o es comparable*'
        "$($c[0].Title) $($c[0].Detail)" | Should -BeLike '*100 → 200 FPS*'
    }

    It 'en las mismas condiciones, <Name>' -ForEach @(
        @{ Name = 'un 8 % menos es peor'; Ms = 10.87; Low = 0; Sev = 'Bajo' }
        @{ Name = 'un 8 % más es mejor'; Ms = 9.2; Low = 0; Sev = 'Ok' }
        @{ Name = 'un 2 % es casualidad'; Ms = 9.8; Low = 0; Sev = 'Info' }
        @{ Name = 'un 6 % en el 1 % bajo también'; Ms = 10; Low = 94; Sev = 'Info' }
        @{ Name = 'un 15 % menos en el 1 % bajo es peor'; Ms = 10; Low = 85; Sev = 'Bajo' }
        @{ Name = 'más media y peor 1 % bajo no es ni mejor ni peor'; Ms = 9; Low = 80; Sev = 'Info' }
    ) {
        $over = if ($Low -gt 0) { @{ Low1 = [double]$Low } } else { @{} }
        $c = @(Get-JuicerFrameFindings (New-PlayResult -Ms $Ms -Over $over) (New-PlayResult) 240 | Where-Object { $_.Title -like 'Respecto al*' })
        $c[0].Severity | Should -Be $Sev
        # With the time: two of the same day would read the same.
        $c[0].Title.StartsWith("Respecto al $(([datetime]'2026-10-01T20:15:00').ToString('g')): ") | Should -BeTrue
        $c[0].Detail | Should -BeLike '*repite la misma escena dos o tres veces*'
    }

    It 'busca la última hecha igual, no la última a secas' {
        $good = New-PlayResult -Over @{ Mark = 'buena' }
        $list = @((New-PlayResult -Over @{ Mark = 'vieja' }), $good, (New-PlayResult -Over @{ Cap = 100 }), (New-PlayResult -Over @{ Power = 'DC' }), (New-PlayResult -Over @{ Application = 'otro.exe' }))
        (Get-JuicerComparableFrameResult $list (New-PlayResult)).Mark | Should -Be 'buena'
        (Get-JuicerComparableFrameResult $list (New-PlayResult -Over @{ Cap = 100 })).Cap | Should -Be 100
        Get-JuicerComparableFrameResult @() (New-PlayResult) | Should -BeNullOrEmpty
    }

    It 'con la batería lo dice, y no vale para recomendar un ritmo' {
        $dc = New-PlayResult -Over @{ Power = 'DC' }
        @(Get-JuicerFrameFindings $dc $null 144 | Where-Object { $_.Title -eq 'Medido con la batería' }).Count | Should -Be 1
        $at = [datetime]'2026-10-02'
        Test-JuicerFrameResultUsable $dc $PlaySig 144 $at | Should -BeFalse
        Test-JuicerFrameResultUsable (New-PlayResult) $PlaySig 144 $at | Should -BeTrue
        # An old one does not say: nothing is known against it.
        Test-JuicerFrameResultUsable (New-PlayResult -Over @{ Power = $null }) $PlaySig 144 $at | Should -BeTrue
    }
}

Describe 'El ritmo recomendado no baja solo' {
    BeforeAll {
        function Add-PlayMeasure {
            param([int]$Cap, [double]$Fps90, [hashtable]$Over = @{})
            $r = @{ Application = 'juego.exe'; AvgFps = $Fps90 * 1.02; Low1 = 60.0; Fps90 = $Fps90; Cap = $Cap; Signature = $script:MonSig; Priority = 'Fluidez'; ManualCap = $false; Power = 'AC'; Date = (Get-Date).ToString('s') }
            foreach ($k in $Over.Keys) { if ($null -eq $Over[$k]) { $r.Remove($k) } else { $r[$k] = $Over[$k] } }
            Save-JuicerFrameResult $r
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        Clear-PlayState
        # 144 Hz with VRR: 138 at most.
        $script:PlayMon = New-PlayMonitor
        $script:MonSig = Get-JuicerLimitSignature $PlayMon
    }
    AfterEach { Clear-PlayState }

    It 'con 138 puestos y sostenidos, sigue en 138 por muchas veces que lo midas' {
        1..3 | ForEach-Object {
            Add-PlayMeasure 138 136
            (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 138
        }
    }

    It 'lo que daba sin límite sigue mandando después de medirlo limitado a eso' {
        Add-PlayMeasure 0 100
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 100
        Add-PlayMeasure 100 98
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 100
        # It has held 120 since: that is known, 138 is not.
        Add-PlayMeasure 120 118 @{ ManualCap = $true }
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 120
    }

    It 'un límite que no sostiene sí dice lo que da el PC' {
        Add-PlayMeasure 138 110
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 110
    }

    It 'si sólo hay medidas con un límite más bajo que aguantó, ni sube ni baja, y dice cómo saberlo' {
        Add-PlayMeasure 100 99
        $r = Get-JuicerRecommendedFps 'juego.exe' $PlayMon
        $r.Fps | Should -Be 100
        $r.Why | Should -BeLike 'Este juego aguanta 100 FPS con tu límite*mídelo sin límite*'
    }

    It 'un límite puesto a mano, o que no se sabe quién puso, no baja el recomendado' {
        Add-PlayMeasure 60 60 @{ ManualCap = $true }
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 138
        Add-PlayMeasure 60 60 @{ ManualCap = $null }
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 138
        Add-PlayMeasure 60 60 @{ Priority = 'Latencia' }
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 138
    }

    It 'una medida con fotogramas generados, o con la batería, no cuenta' {
        Add-PlayMeasure 0 70 @{ Generated = 50 }
        Add-PlayMeasure 0 70 @{ Power = 'DC' }
        (Get-JuicerRecommendedFps 'juego.exe' $PlayMon).Fps | Should -Be 138
    }

    It 'no avisa de un ritmo que está a dos FPS de lo que dio la medida, y sí de uno que está lejos' {
        [void](Add-JuicerFpsLimit 'juego.exe' 0 $PlayMon)
        $M.Backend.State.FpsLimits['juego.exe'] | Should -Be 138
        Add-PlayMeasure 0 136
        @(Get-JuicerPacerAdvice @(Get-JuicerFpsLimits) $PlayMon | Where-Object { $_.Title -like '*ya no es el recomendado' }).Count | Should -Be 0
        Add-PlayMeasure 0 100
        @(Get-JuicerPacerAdvice @(Get-JuicerFpsLimits) $PlayMon | Where-Object { $_.Title -like '*ya no es el recomendado' }).Count | Should -Be 1
    }

    It 'guarda si el límite lo elegiste tú' {
        Mock -ModuleName WinJuicer Get-JuicerMainGpu { $null }
        [void](Set-JuicerPacerFps 'juego.exe' 90 $PlayMon)
        $r = New-PlayResult
        Set-JuicerFrameContext $r @(Get-JuicerFpsLimits) $PlayMon 144
        $r.Cap | Should -Be 90
        $r.ManualCap | Should -BeTrue
        [void](Set-JuicerPacerFps 'juego.exe' 0 $PlayMon)
        Set-JuicerFrameContext $r @(Get-JuicerFpsLimits) $PlayMon 144
        $r.ManualCap | Should -BeFalse
    }
}

Describe 'Lo que gastaba procesador mientras jugabas' {
    It 'suma los procesos de un mismo programa' {
        # 8 threads for 60 s: 1 % is 4.8 s.
        $one = @(1..20 | ForEach-Object { @{ Id = 100 + $_; Name = 'chrome'; Cpu = 50.0 } })
        $two = @(1..20 | ForEach-Object { @{ Id = 100 + $_; Name = 'chrome'; Cpu = 54.8 } })
        $h = @(Get-JuicerCpuHogs $one $two 60 8 'juego.exe')
        $h.Count | Should -Be 1
        $h[0].Pct | Should -Be 20
        $h[0].Count | Should -Be 20
        Format-JuicerCpuHog $h[0] | Should -Be 'chrome (20 procesos)'
        Get-JuicerMeasureNoise @{ Hogs = $h } | Should -BeLike 'chrome (20 procesos) usaba el 20 %*'
        $f = @(Get-JuicerFrameFindings (New-PlayResult) $null 144 $h | Where-Object { $_.Title -like 'En segundo plano*' })
        $f[0].Title | Should -BeLike '*chrome (20 procesos) 20 %*'
    }

    It 'cuenta el que empezó durante la medida, y no confunde un número de proceso reutilizado' {
        $one = @(@{ Id = 7; Name = 'viejo'; Cpu = 1000.0 }, @{ Id = 9; Name = 'mismo'; Cpu = 500.0 })
        $two = @(@{ Id = 7; Name = 'nuevo'; Cpu = 48.0 }, @{ Id = 8; Name = 'TiWorker'; Cpu = 96.0 }, @{ Id = 9; Name = 'mismo'; Cpu = 24.0 })
        $h = @(Get-JuicerCpuHogs $one $two 60 8 'juego.exe')
        @($h | ForEach-Object { '{0} {1}' -f $_.Name, [int]$_.Pct }) | Should -Be @('TiWorker 20', 'nuevo 10', 'mismo 5')
        # Without the first reading nothing can be said.
        @(Get-JuicerCpuHogs @() $two 60 8 'juego.exe').Count | Should -Be 0
    }

    It 'svchost va uno a uno, con el nombre de sus servicios' {
        $one = @(@{ Id = 1; Name = 'svchost'; Cpu = 0.0 }, @{ Id = 2; Name = 'svchost'; Cpu = 0.0 })
        @(Get-JuicerCpuHogs $one @(@{ Id = 1; Name = 'svchost'; Cpu = 9.6 }, @{ Id = 2; Name = 'svchost'; Cpu = 9.6 }) 60 8 'juego.exe').Count | Should -Be 0
        $h = @(Get-JuicerCpuHogs $one @(@{ Id = 1; Name = 'svchost'; Cpu = 48.0 }, @{ Id = 2; Name = 'svchost'; Cpu = 9.6 }) 60 8 'juego.exe')
        $h.Count | Should -Be 1
        $h[0].Id | Should -Be 1
        Mock -ModuleName WinJuicer Get-CimInstance { [pscustomobject]@{ DisplayName = 'Windows Update' } }
        Add-JuicerHogServices $h
        Format-JuicerCpuHog $h[0] | Should -Be 'Windows Update (svchost)'
    }

    It 'los ayudantes que trae el propio juego no son algo que cerrar' {
        Get-JuicerGameFolder 'D:\Juegos\Mi Juego\Mi\Binaries\Win64\juego.exe' | Should -Be 'D:\Juegos\Mi Juego\Mi'
        Get-JuicerGameFolder 'D:\juego.exe' | Should -Be ''
        $two = @(@{ Id = 1; Name = 'informes'; Cpu = 96.0; Path = 'D:\Juegos\Mi Juego\bin\informes.exe' }, @{ Id = 2; Name = 'otro'; Cpu = 48.0; Path = 'D:\Juegos\Mi Juego 2\otro.exe' })
        $h = @(Get-JuicerCpuHogs @(@{ Id = 3; Name = 'x'; Cpu = 0.0 }) $two 60 8 'juego.exe' -GameDir 'D:\Juegos\Mi Juego')
        @($h | ForEach-Object { $_.Name }) | Should -Be @('otro')
    }
}

Describe 'Cómo ha ido un juego, medida a medida' {
    BeforeAll {
        function New-PlayPoint {
            param([double]$Low, [string]$Driver, [int]$Day, [hashtable]$Over = @{})
            $r = @{ Application = 'juego.exe'; AvgFps = 120.0; Low1 = $Low; Cap = 0; Signature = $script:PlaySig; Power = 'AC'; GpuDriver = $Driver; Date = ([datetime]'2026-10-01').AddDays($Day).ToString('s') }
            foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }
            $r
        }
        $script:OldDriver = '32.0.15.9130'
        $script:NewDriver = '32.0.15.9144'
    }
    AfterEach { Clear-PlayState }

    It 'dice desde qué driver cambió, con tres medidas a cada lado que no se tocan' {
        $h = @((New-PlayPoint 96 $OldDriver 1), (New-PlayPoint 97 $OldDriver 2), (New-PlayPoint 95 $OldDriver 3), (New-PlayPoint 88 $NewDriver 4), (New-PlayPoint 87 $NewDriver 5), (New-PlayPoint 89 $NewDriver 6))
        $t = Get-JuicerFrameTrend $h
        $t.Summary | Should -Be 'Desde el driver 591.44, el 1 % bajo ha pasado de 96 a 88 FPS (3 medidas antes y 3 después).'
        $t.Points.Count | Should -Be 6
        @($t.Points | ForEach-Object { $_.DriverChanged }) | Should -Be @($false, $false, $false, $true, $false, $false)
        $t.Points[3].Driver | Should -Be '591.44'
        # The same from the saved measurements, and only of that game.
        foreach ($r in $h) { Save-JuicerFrameResult $r }
        Save-JuicerFrameResult (New-PlayPoint 10 $NewDriver 7 @{ Application = 'otro.exe' })
        $saved = Get-JuicerGameTrend 'juego.exe'
        $saved.Summary | Should -Be $t.Summary
        $saved.Points.Count | Should -Be 6
    }

    It 'no dice nada si faltan medidas o si se tocan' {
        $few = @((New-PlayPoint 96 $OldDriver 1), (New-PlayPoint 97 $OldDriver 2), (New-PlayPoint 95 $OldDriver 3), (New-PlayPoint 88 $NewDriver 4), (New-PlayPoint 87 $NewDriver 5))
        (Get-JuicerFrameTrend $few).Summary | Should -Be ''
        (Get-JuicerFrameTrend ($few + @(New-PlayPoint 96 $NewDriver 6))).Summary | Should -Be ''
        $none = Get-JuicerFrameTrend @()
        $none.Summary | Should -Be ''
        @($none.Points).Count | Should -Be 0
    }

    It 'marca las que no se hicieron igual que la última, y no las cuenta' {
        $h = @((New-PlayPoint 96 $OldDriver 1), (New-PlayPoint 97 $OldDriver 2), (New-PlayPoint 60 $OldDriver 3 @{ Cap = 60 }), (New-PlayPoint 88 $NewDriver 4), (New-PlayPoint 87 $NewDriver 5), (New-PlayPoint 89 $NewDriver 6))
        $t = Get-JuicerFrameTrend $h
        @($t.Points | ForEach-Object { $_.Comparable }) | Should -Be @($true, $true, $false, $true, $true, $true)
        $t.Summary | Should -Be ''
    }

    It 'el driver, con el número que conoce la gente' {
        Format-JuicerGpuDriver '32.0.15.9144' | Should -Be '591.44'
        Format-JuicerGpuDriver '32.0.21001.9024' | Should -Be '32.0.21001.9024'
        Format-JuicerGpuDriver '' | Should -Be ''
    }
}

Describe 'Qué .exe es el juego' {
    It 'World of Warcraft y Call of Duty: el juego, no su lanzador' {
        $wow = @(@{ Path = 'World of Warcraft Launcher.exe'; Size = 5MB }, @{ Path = '_classic_\WowClassic.exe'; Size = 50MB }, @{ Path = '_retail_\Wow.exe'; Size = 60MB })
        Select-JuicerGameExe $wow 'World of Warcraft' | Should -Be '_retail_\Wow.exe'
        Select-JuicerGameExe @($wow[0], $wow[1]) 'World of Warcraft' | Should -Be '_classic_\WowClassic.exe'
        Select-JuicerGameExe $wow 'World of Warcraft Classic' | Should -Be '_classic_\WowClassic.exe'
        $cod = @(@{ Path = 'Call of Duty Launcher.exe'; Size = 90MB }, @{ Path = '_retail_\cod.exe'; Size = 4MB })
        Select-JuicerGameExe $cod 'Call of Duty' | Should -Be '_retail_\cod.exe'
    }

    It 'StarCraft II: la versión más alta, por su número' {
        $sc = @(@{ Path = 'StarCraft II.exe'; Size = 5MB }, @{ Path = 'Versions\Base9001\SC2_x64.exe'; Size = 40MB }, @{ Path = 'Versions\Base88500\SC2_x64.exe'; Size = 40MB }, @{ Path = 'Versions\Base87702\SC2_x64.exe'; Size = 60MB })
        Select-JuicerGameExe $sc 'StarCraft II' | Should -Be 'Versions\Base88500\SC2_x64.exe'
        # The table only counts when the file is there.
        Select-JuicerGameExe @(@{ Path = 'StarCraft II.exe'; Size = 5MB }) 'StarCraft II' | Should -Be 'StarCraft II.exe'
    }

    It 'un lanzador nunca gana a otro .exe que pueda ser el juego' {
        Select-JuicerGameExe @(@{ Path = 'Mi Juego Launcher.exe'; Size = 90MB }, @{ Path = 'mj.exe'; Size = 12MB }) 'Mi Juego' | Should -Be 'mj.exe'
        Select-JuicerGameExe @(@{ Path = 'Mi Juego Launcher.exe'; Size = 2MB }, @{ Path = 'mj.exe'; Size = 3MB }) 'Mi Juego' | Should -Be 'mj.exe'
    }

    It 'pero si lo demás son programas pequeños, o no hay nada más, es él' {
        Select-JuicerGameExe @(@{ Path = 'Mi Juego Launcher.exe'; Size = 90MB }, @{ Path = 'ayuda.exe'; Size = 2MB }) 'Mi Juego' | Should -Be 'Mi Juego Launcher.exe'
        Select-JuicerGameExe @(@{ Path = 'Mi Juego Launcher.exe'; Size = 90MB }) 'Mi Juego' | Should -Be 'Mi Juego Launcher.exe'
    }
}

Describe 'Cuando el .exe de un juego pasa a ser otro' {
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        Clear-PlayState
        $script:MoveDir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:WasExe = New-PlayFile (Join-Path $MoveDir 'Mi Juego Launcher.exe')
        $script:NowExe = New-PlayFile (Join-Path $MoveDir 'mj.exe')
        $script:PlayMon = New-PlayMonitor
        Mock -ModuleName WinJuicer Get-JuicerPrimaryMonitor { $script:PlayMon }
        # As an older version left it: the launcher, with nothing about who chose it.
        $old = Read-JuicerLibraryState
        $old.Exe = @{ 'steam:5' = $WasExe }
        $old.Known = @('steam:5')
        foreach ($k in 'Manual', 'ExeRecipe', 'Moved') { $old.Remove($k) }
        Save-JuicerLibraryState $old
        $script:OneGame = { New-JuicerGame 'Steam' '5' 'Mi Juego' $script:MoveDir }
        $script:FindGame = { $script:NowExe }
    }
    AfterEach { Clear-PlayState }

    It 'lo recordado de antes se vuelve a mirar una vez, si era un lanzador' {
        $g = @(Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        $g[0].ExeName | Should -Be 'mj.exe'
        $s = Read-JuicerLibraryState
        $s.Exe['steam:5'] | Should -Be $NowExe
        $s.ExeRecipe | Should -Be 1
        $s.Moved.Count | Should -Be 1
        $s.Moved[0].From | Should -Be $WasExe
        $s.Moved[0].To | Should -Be $NowExe
    }

    It 'lo que eligió la persona no se vuelve a mirar' {
        Set-JuicerGameExe 'steam:5' $WasExe
        @(Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)[0].ExeName | Should -Be 'mi juego launcher.exe'
        (Read-JuicerLibraryState).Moved.Count | Should -Be 0
        # Nor in the runs after it.
        @(Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)[0].ExeName | Should -Be 'mi juego launcher.exe'
    }

    It 'si una tienda no se pudo leer, se vuelve a intentar' {
        $bad = { throw 'sin permiso' }
        [void](Get-JuicerGames -Collectors @($bad) -FindExe $FindGame)
        (Read-JuicerLibraryState).ExeRecipe | Should -Be 0
        @(Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)[0].ExeName | Should -Be 'mj.exe'
    }

    It 'lo que tenía puesto pasa al nuevo, y del viejo se quita' {
        [void](Set-JuicerPacerFps 'mi juego launcher.exe' 120 $PlayMon)
        [void](Set-JuicerPacerMinimal 'mi juego launcher.exe' $true $PlayMon)
        [void](Invoke-JuicerTweak (New-JuicerGpuTweak $WasExe))
        [void](Invoke-JuicerTweak (New-JuicerPriorityTweak $WasExe))
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        [void](Repair-JuicerGameSetups)
        $M.Backend.State.FpsLimits['mj.exe'] | Should -Be 120
        $M.Backend.State.FpsLimits.ContainsKey('mi juego launcher.exe') | Should -BeFalse
        Get-JuicerPacerFps 'mj.exe' | Should -Be 120 -Because 'un ritmo elegido a mano sigue siendo a mano'
        Test-JuicerPacerMinimal 'mj.exe' | Should -BeTrue
        Get-JuicerPacerFps 'mi juego launcher.exe' | Should -Be 0
        @(Get-PlayIds | Sort-Object) | Should -Be @(@('fps:mj.exe', "juego:gpu:$($NowExe.ToLowerInvariant())", 'juego:prioridad:mj.exe') | Sort-Object)
        (Read-JuicerLibraryState).Moved.Count | Should -Be 0
        # Undoing leaves the PC as it was before Win Juicer.
        [void](Undo-JuicerAll)
        $M.Backend.State.FpsLimits.Count | Should -Be 0
        $M.Backend.State.NvSettings.Count | Should -Be 0
    }

    It 'con el viejo abierto no lo toca: espera a que se cierre' {
        [void](Add-JuicerFpsLimit 'mi juego launcher.exe' 0 $PlayMon)
        [void]$M.Backend.State.Running.Add('mi juego launcher.exe')
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        [void](Repair-JuicerGameSetups)
        $M.Backend.State.FpsLimits['mi juego launcher.exe'] | Should -Be 138
        $M.Backend.State.FpsLimits['mj.exe'] | Should -Be 138
        @(Get-JuicerPacerPending) | Should -Be @('mi juego launcher.exe')
        $M.Backend.State.Running.Clear()
        [void](Invoke-JuicerPacerPending $PlayMon)
        $M.Backend.State.FpsLimits.ContainsKey('mi juego launcher.exe') | Should -BeFalse
    }

    It 'con RivaTuner, si el juego tiene antitrampas no se le pone el ritmo' {
        $M.Backend.State.FpsBackend = 'rtss'
        [void](Add-JuicerFpsLimit 'mi juego launcher.exe' 0 $PlayMon)
        New-Item -ItemType Directory -Path (Join-Path $MoveDir 'EasyAntiCheat') | Out-Null
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        $r = @(Repair-JuicerGameSetups)
        @($r | Where-Object { $_.Outcome -eq 'NoAplica' -and $_.Message -like '*Easy Anti-Cheat*' }).Count | Should -Be 1
        $M.Backend.State.FpsLimits.Count | Should -Be 0
    }

    It 'también si el antitrampas está junto al .exe nuevo, muy dentro del juego' {
        $M.Backend.State.FpsBackend = 'rtss'
        [void](Add-JuicerFpsLimit 'mi juego launcher.exe' 0 $PlayMon)
        $script:DeepNow = New-PlayFile (Join-Path $MoveDir 'Motor\Juego\Binaries\Win64\mj.exe')
        New-Item -ItemType Directory -Path (Join-Path $MoveDir 'Motor\Juego\Binaries\Win64\BattlEye') | Out-Null
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe { $script:DeepNow })
        $r = @(Repair-JuicerGameSetups)
        @($r | Where-Object { $_.Outcome -eq 'NoAplica' -and $_.Message -like '*BattlEye*' }).Count | Should -Be 1
        $M.Backend.State.FpsLimits.Count | Should -Be 0
    }

    It 'si otro juego usa un .exe con ese mismo nombre, a ése no se le quita' {
        [void](Add-JuicerFpsLimit 'mi juego launcher.exe' 0 $PlayMon)
        $s = Read-JuicerLibraryState
        $s.Exe['steam:6'] = 'D:\Otro\Mi Juego Launcher.exe'
        Save-JuicerLibraryState $s
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        [void](Repair-JuicerGameSetups)
        $M.Backend.State.FpsLimits['mi juego launcher.exe'] | Should -Be 138
        $M.Backend.State.FpsLimits['mj.exe'] | Should -Be 138
    }

    It 'lo que no se pudo pasar se queda para la próxima vez' {
        [void](Add-JuicerFpsLimit 'mi juego launcher.exe' 0 $PlayMon)
        [void](Get-JuicerGames -Collectors @($OneGame) -FindExe $FindGame)
        Mock -ModuleName WinJuicer Add-JuicerFpsLimit { throw 'el driver no contesta' }
        [void](Repair-JuicerGameSetups)
        (Read-JuicerLibraryState).Moved.Count | Should -Be 1
        $M.Backend.State.FpsLimits['mi juego launcher.exe'] | Should -Be 138
    }

    It 'dos cambios seguidos van directos al último' {
        $a = @(Add-JuicerGameMove @() 'x' 'C:\a.exe' 'C:\b.exe')
        $b = @(Add-JuicerGameMove $a 'x' 'C:\b.exe' 'C:\c.exe')
        @($b | ForEach-Object { "$($_.From)>$($_.To)" }) | Should -Be @('C:\a.exe>C:\c.exe', 'C:\b.exe>C:\c.exe')
        # Back to the first one: what was on it is already in its place.
        $c = @(Add-JuicerGameMove $b 'x' 'C:\c.exe' 'C:\a.exe')
        @($c | ForEach-Object { "$($_.From)>$($_.To)" }) | Should -Be @('C:\b.exe>C:\a.exe', 'C:\c.exe>C:\a.exe')
    }
}

Describe 'Juegos que no estaban en la lista' {
    BeforeAll {
        # .GamingRoot as the Xbox app writes it.
        function New-GamingRoot {
            param([string[]]$Paths, [string]$Magic = 'RGBX', [int]$Count = -1, [int]$Cut = 0)
            if ($Count -lt 0) { $Count = $Paths.Count }
            $b = [Text.Encoding]::ASCII.GetBytes($Magic) + [BitConverter]::GetBytes([uint32]$Count)
            foreach ($x in $Paths) { $b += [Text.Encoding]::Unicode.GetBytes($x + [char]0) }
            [byte[]]($b[0..($b.Count - 1 - $Cut)])
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        Clear-PlayState
        $script:NewRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $NewRoot | Out-Null
        $script:PlayMon = New-PlayMonitor
    }
    AfterEach { Clear-PlayState }

    It 'lee la carpeta de juegos de Xbox de cada unidad' {
        ConvertFrom-JuicerGamingRoot (New-GamingRoot 'Juegos Xbox') | Should -Be 'Juegos Xbox'
        @(ConvertFrom-JuicerGamingRoot (New-GamingRoot 'Uno', '\Dos\Tres\')) | Should -Be @('Uno', 'Dos\Tres')
    }

    It 'y un fichero <Name> no da nada' -ForEach @(
        @{ Name = 'con otra firma'; Paths = @('Juegos'); With = @{ Magic = 'RGBY' } }
        @{ Name = 'cortado'; Paths = @('Juegos'); With = @{ Cut = 4 } }
        @{ Name = 'con un número absurdo'; Paths = @('Juegos'); With = @{ Count = 5000 } }
        @{ Name = 'que sale de la unidad'; Paths = @('..\Windows'); With = @{} }
        @{ Name = 'con otra unidad'; Paths = @('C:\Windows'); With = @{} }
        @{ Name = 'con la raíz'; Paths = @('\'); With = @{} }
    ) {
        @(ConvertFrom-JuicerGamingRoot (New-GamingRoot $Paths @With)).Count | Should -Be 0
    }

    It 'añade esa carpeta a la de siempre' {
        @(Get-JuicerXboxFolders $NewRoot) | Should -Be @(Join-Path $NewRoot 'XboxGames')
        [IO.File]::WriteAllBytes((Join-Path $NewRoot '.GamingRoot'), (New-GamingRoot 'Juegos Xbox', 'XboxGames'))
        @(Get-JuicerXboxFolders $NewRoot) | Should -Be @((Join-Path $NewRoot 'XboxGames'), (Join-Path $NewRoot 'Juegos Xbox'))
    }

    It 'Roblox: siempre la versión más nueva, y la preferencia de gráfica la sigue' {
        $v1 = New-PlayFile (Join-Path $NewRoot 'Roblox\Versions\version-aaa\RobloxPlayerBeta.exe')
        [IO.File]::SetLastWriteTimeUtc($v1, [datetime]'2026-01-01')
        $col = { Get-JuicerRobloxGames -Roots $script:NewRoot }
        $g = @(Get-JuicerGames -Collectors @($col))
        $g[0].Id | Should -Be 'roblox:player'
        $g[0].Exe | Should -BeLike '*\version-aaa\RobloxPlayerBeta.exe'
        [void](Invoke-JuicerTweak (New-JuicerGpuTweak $g[0].Exe))
        # An update: another folder, with the old one still there.
        $v2 = New-PlayFile (Join-Path $NewRoot 'Roblox\Versions\version-0bb\RobloxPlayerBeta.exe')
        [IO.File]::SetLastWriteTimeUtc($v2, [datetime]'2026-02-01')
        @(Get-JuicerGames -Collectors @($col))[0].Exe | Should -BeLike '*\version-0bb\RobloxPlayerBeta.exe'
        [void](Repair-JuicerGameSetups)
        $ids = @(Get-PlayIds)
        $ids.Count | Should -Be 1
        $ids[0] | Should -BeLike 'juego:gpu:*\version-0bb\robloxplayerbeta.exe'
        Get-JuicerRobloxGames -Roots (Join-Path $NewRoot 'nada') | Should -BeNullOrEmpty
    }

    It 'Minecraft (Java): se lista y se le elige la gráfica, pero nunca un ritmo ni una prioridad' {
        [void](New-PlayFile (Join-Path $NewRoot 'java-runtime-delta\windows-x64\java-runtime-delta\bin\javaw.exe'))
        $col = { Get-JuicerMinecraftGames -Roots $script:NewRoot }
        $g = @(Get-JuicerGames -Collectors @($col))
        $g.Count | Should -Be 1
        $g[0].Name | Should -Be 'Minecraft (Java)'
        $g[0].ExeName | Should -Be 'javaw.exe'
        $res = @(Invoke-JuicerGameSetup $g 'Recomendado' -GpuCount 2 -Monitor $PlayMon)
        @($res | ForEach-Object { $_.Outcome }) | Should -Be @('Aplicado', 'NoAplica')
        $res[1].Message | Should -BeLike '*todos los programas de Java*'
        @(Invoke-JuicerGameSetup $g 'Prioridad' -Monitor $PlayMon)[0].Outcome | Should -Be 'NoAplica'
        # Not from the console or the command line either, and nothing is left written down.
        (Set-JuicerPacerFps 'javaw.exe' 60 $PlayMon).Outcome | Should -Be 'NoAplica'
        (Add-JuicerFpsLimit 'java.exe' 0 $PlayMon).Outcome | Should -Be 'NoAplica'
        Get-JuicerPacerFps 'javaw.exe' | Should -Be 0
        $M.Backend.State.FpsLimits.Count | Should -Be 0
        Get-PlayIds | Should -Be @("juego:gpu:$($g[0].Exe.ToLowerInvariant())")
    }

    It 'más editores, y sus lanzadores no salen como juegos' {
        (Get-JuicerPublisherGame 'Path of Exile' 'Grinding Gear Games' 'C:\Juegos\PoE').Launcher | Should -Be 'Grinding Gear Games'
        (Get-JuicerPublisherGame 'FINAL FANTASY XIV ONLINE' 'SQUARE ENIX CO., LTD.' 'C:\Juegos\FF').Launcher | Should -Be 'Square Enix'
        (Get-JuicerPublisherGame 'Escape from Tarkov' 'Battlestate Games' 'C:\Juegos\EFT').Name | Should -Be 'Escape from Tarkov'
        (Get-JuicerPublisherGame 'War Thunder Launcher 1.0.3.335' 'Gaijin Network' 'C:\Juegos\WT').Name | Should -Be 'War Thunder'
        Get-JuicerPublisherGame 'Battlestate Games Launcher 14.2' 'Battlestate Games' 'C:\BsgLauncher' | Should -BeNullOrEmpty
        Get-JuicerPublisherGame 'GRYPHLINK' 'GRYPHLINE' 'C:\GRYPHLINK' | Should -BeNullOrEmpty
    }
}

Describe 'Juegos que fallan después de optimizarlos' {
    BeforeAll {
        # Optimized on the 24th at noon and looked at the next day.
        $script:Since = [datetime]'2026-11-24T12:00:00'
        $script:Today = [datetime]'2026-11-25T18:00:00'

        function Add-PlayCrash {
            param([double[]]$Days)
            foreach ($d in $Days) { [void]$M.Backend.State.Incidents.Add(@{ Exe = 'cs2.exe'; Kind = 'Cierre'; Time = $script:Since.AddDays($d).ToString('s'); Module = '' }) }
        }
    }
    BeforeEach {
        $script:M = New-FakeMachine
        $M.Backend.State.FpsBackend = 'nvidia'
        Clear-PlayState
        [void](Add-JuicerFpsLimit 'cs2.exe' 0 (New-PlayMonitor))
        $entries = Read-JuicerJournal
        foreach ($e in $entries) { $e.AppliedAt = $script:Since.ToString('s') }
        Save-JuicerJournal $entries
    }
    AfterEach { Clear-PlayState }

    It 'si ya fallaba cada semana, sólo avisa: no le quita nada' {
        Add-PlayCrash @(-23, -16, -9, -2, 1)
        $s = Update-JuicerGameSafety @(@{ ExeName = 'cs2.exe'; Name = 'Counter-Strike 2' }) -Now $Today
        @($s.Protected).Count | Should -Be 0
        @($s.Warned).Count | Should -Be 1
        $s.Warned[0].Before | Should -Be 4
        $M.Backend.State.FpsLimits['cs2.exe'] | Should -Be 138
        Get-JuicerGameSafe 'cs2.exe' | Should -BeNullOrEmpty
        $w = Format-JuicerSafetyWarning $s.Warned[0]
        $w.Title | Should -Be 'Counter-Strike 2 se ha cerrado con error 1 vez desde que se optimizó'
        $w.Detail | Should -BeLike 'Ya le pasaba antes (4 veces en los 30 días anteriores)*'
    }

    It 'si no había fallado en los 30 días anteriores, le quita los cambios y lo cuenta con lo que se sabe' {
        Add-PlayCrash @(-45, 1)
        $s = Update-JuicerGameSafety @() -Now $Today
        @($s.Protected).Count | Should -Be 1
        $M.Backend.State.FpsLimits.ContainsKey('cs2.exe') | Should -BeFalse
        # From what is saved, as the game's page shows it.
        $note = Format-JuicerSafeNote (Get-JuicerGameSafe 'cs2.exe') 'Counter-Strike 2'
        $note | Should -BeLike '*En los 30 días anteriores Windows no registró ningún fallo suyo.*'
        $note | Should -Not -BeLike '*antes no le pasaba*'
        # And from what this check has just found.
        Format-JuicerSafeNote $s.Protected[0] 'Counter-Strike 2' | Should -Be $note
    }

    It 'si el registro de Windows no llega a 30 días, no dice nada de antes (<Name>)' -ForEach @(
        @{ Name = 'empieza hace tres días'; Oldest = [datetime]'2026-11-22' }
        @{ Name = 'no se sabe'; Oldest = $null }
    ) {
        $M.Backend.State.AppLogOldest = $Oldest
        Add-PlayCrash 1
        [void](Update-JuicerGameSafety @() -Now $Today)
        $note = Format-JuicerSafeNote (Get-JuicerGameSafe 'cs2.exe') 'Counter-Strike 2'
        $note | Should -BeLike 'Counter-Strike 2 se cerró con un error*después de optimizarlo. Win Juicer le ha quitado*'
        $note | Should -Not -BeLike '*30 días*'
    }

    It 'un juego recién instalado no tiene un antes, y lo dice' {
        Mock -ModuleName WinJuicer Get-JuicerGameInstalled { [datetime]'2026-11-23' }
        Add-PlayCrash 1
        [void](Update-JuicerGameSafety @(@{ ExeName = 'cs2.exe'; Name = 'Counter-Strike 2'; Exe = 'C:\Juegos\CS2\cs2.exe' }) -Now $Today)
        Format-JuicerSafeNote (Get-JuicerGameSafe 'cs2.exe') 'Counter-Strike 2' | Should -BeLike '*recién instalado, así que no se sabe si es cosa de Win Juicer*'
    }

    It 'la fecha de instalación es la de la carpeta, que una actualización no cambia' -Skip:(-not $PlayWindows) {
        $file = New-PlayFile (Join-Path $TestDrive 'Instalado\juego.exe')
        [IO.Directory]::SetCreationTime((Split-Path -Parent $file), [datetime]'2026-01-10')
        [IO.File]::SetCreationTime($file, [datetime]'2026-11-20')
        Get-JuicerGameInstalled $file | Should -Be ([datetime]'2026-01-10')
        Get-JuicerGameInstalled 'juego.exe' | Should -BeNullOrEmpty
        Get-JuicerGameInstalled (Join-Path $TestDrive 'no-esta\juego.exe') | Should -BeNullOrEmpty
    }

    It 'si ya fallaba y ahora falla mucho más, propone el modo prudente' {
        Add-PlayCrash @(-20, 0.5, 0.75, 1)
        $s = Update-JuicerGameSafety @() -Now $Today
        $s.Warned[0].Worse | Should -BeTrue
        (Format-JuicerSafetyWarning $s.Warned[0]).Detail | Should -BeLike '*desde que lo optimizaste falla más a menudo: prueba el modo prudente*'
        $M.Backend.State.FpsLimits['cs2.exe'] | Should -Be 138
    }

    It 'una nota guardada por una versión anterior no afirma lo que no guardó' {
        $note = Format-JuicerSafeNote @{ Kind = 'Cuelgue'; Time = '2026-01-02T10:00:00' } 'Juego'
        $note | Should -BeLike 'Juego se quedó colgado y Windows lo cerró*después de optimizarlo. Win Juicer*'
        $note | Should -Not -BeLike '*antes*'
    }
}

Describe 'Portadas sin conexión' {
    BeforeEach {
        $script:M = New-FakeMachine
        & $Wj { $script:CoverOfflineAt = [datetime]::MinValue }
        # No answer at all: an error that brings no response with it.
        Mock -ModuleName WinJuicer Invoke-WebRequest { throw 'No se puede resolver el nombre remoto' }
        $script:Thirty = @(1..30 | ForEach-Object { @{ Id = "steam:$(990000 + $_)"; Name = "Juego $_"; Dir = ''; Exe = '' } })
    }
    AfterEach { & $Wj { $script:CoverOfflineAt = [datetime]::MinValue } }

    It 'pregunta una sola vez, y dice cuáles quedan sin buscar' {
        $first = Get-JuicerCoverBatch $Thirty[0..9]
        $first.Offline | Should -BeTrue
        $first.Covers.Count | Should -Be 0
        $first.Unknown.Count | Should -Be 10
        # Each batch of the window is a new session, which does not remember it: the window says so.
        foreach ($range in @(10, 19), @(20, 29)) {
            & $Wj { $script:CoverOfflineAt = [datetime]::MinValue }
            $rest = Get-JuicerCoverBatch $Thirty[$range[0]..$range[1]] -NoDownload
            $rest.Unknown.Count | Should -Be 10
        }
        Should -Invoke -ModuleName WinJuicer Invoke-WebRequest -Times 1 -Exactly
    }

    It 'sin descargar, saca igual el icono del programa' {
        Mock -ModuleName WinJuicer Save-JuicerExeIcon { [IO.File]::WriteAllText($Target, 'x'); $true }
        $game = @{ Id = 'steam:990101'; Name = 'Con icono'; Dir = ''; Exe = 'C:\Juegos\a.exe' }
        # Drawing the gallery stays quick: nothing is taken out of the .exe there.
        Get-JuicerCover $game -NoDownload | Should -BeNullOrEmpty
        $r = Get-JuicerCoverBatch @($game) -NoDownload
        $r.Covers['steam:990101'].Kind | Should -Be 'icon'
        $r.Unknown | Should -Be @('steam:990101') -Because 'el icono no es la portada: hay que buscarla cuando haya conexión'
        Should -Invoke -ModuleName WinJuicer Invoke-WebRequest -Times 0 -Exactly
    }

    It 'lo que ya se sabe que no tiene portada, o no es de una tienda, no queda pendiente' {
        $cover = Join-Path (Get-JuicerHome) 'portadas'
        [void](New-PlayFile (Join-Path $cover 'steam_990102.none'))
        $r = Get-JuicerCoverBatch @(@{ Id = 'steam:990102'; Name = 'Sin portada'; Dir = ''; Exe = '' }, @{ Id = 'custom:a'; Name = 'A mano'; Dir = ''; Exe = '' }) -NoDownload
        $r.Unknown.Count | Should -Be 0
        $r.Offline | Should -BeFalse
    }
}

# The diagnosis: what is asked to Windows and how many times, the hardware names, the security
# patches, the disks, the report for a forum, one review against the previous one, the graphics
# card's resets, the processor's limits, the connection test, the laptop's panel and «Antes y
# después». Nothing here reads the PC that runs it: dates, events and answers are given.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $script:HighPlan = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $script:MaxGuid = 'bc5038f7-23e0-4960-96da-33abaf5935ec'
    $script:BoostGuid = 'be337238-0d82-4146-a960-4f3749d470c7'

    function Clear-TestJournal { Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue }

    # The in-memory machine whose powercfg also answers for the processor's limits, from what it was
    # told in the active plan. Every plan starts at 100 % and turbo on, except the active one.
    function New-TurboMachine {
        param([int]$Max = 80, [int]$Boost = 0)
        $m = New-FakeMachine
        Clear-TestJournal
        $fake = $m.Fake
        $names = @{ PROCTHROTTLEMAX = $MaxGuid; PERFBOOSTMODE = $BoostGuid }
        foreach ($p in @($fake.Plans)) {
            foreach ($side in $fake.Ac, $fake.Dc) { $side["$p|$MaxGuid"] = 100; $side["$p|$BoostGuid"] = 2 }
        }
        $fake.Ac["$Balanced|$MaxGuid"] = $Max
        $fake.Ac["$Balanced|$BoostGuid"] = $Boost
        $orig = $m.Backend.State.Run
        $m.Backend.State.Run = {
            param($Tool, $Arguments)
            $a = @($Arguments)
            if ($Tool -eq 'powercfg.exe' -and $a.Count -gt 3 -and $a[0] -eq '/qh' -and $names.ContainsKey([string]$a[3])) {
                $k = "$($fake.Active)|$($names[[string]$a[3]])"
                return [pscustomobject]@{ Code = 0; Output = ('  Corriente alterna: 0x{0:x8}' -f [int]$fake.Ac[$k]) + "`n" + ('  Corriente continua: 0x{0:x8}' -f [int]$fake.Dc[$k]) }
            }
            & $orig $Tool $Arguments
        }.GetNewClosure()
        $m
    }

    # What the event log hands back, with only what is read from it.
    function New-TestEvent {
        param([datetime]$Time, [object[]]$Values = @())
        [pscustomobject]@{ TimeCreated = $Time; Properties = @($Values | ForEach-Object { [pscustomobject]@{ Value = $_ } }) }
    }

    # «Windows Error Reporting» 1001, in the order Windows writes its data.
    function New-TestReport {
        param([datetime]$Time, [string]$Kind = 'LiveKernelEvent', [string]$Code = '141', [string]$ReportId = '11111111-2222-3333-4444-555555555555')
        New-TestEvent $Time @('', '0', $Kind, 'No disponible', '0', $Code, 'ffff9a0b1c2d3e4f', 'fffff8023c4d5e6f', '0', '4d8', '10_0_26100', '0_0', '256_1', '', '', '\\?\C:\Windows\LiveKernelReports\WATCHDOG\a.dmp', '', '', '0', $ReportId, '4', '', '0')
    }

    function New-TestPing {
        param([int]$Median = 2, [double]$Jitter = 0.5, [int]$Lost = 0, [int]$Sent = 30)
        @{ Sent = $Sent; Received = $Sent - $Lost; Lost = $Lost; LossPct = [int](100 * $Lost / $Sent); Median = $Median; Jitter = $Jitter; Max = $Median + 5 }
    }

    # A measurement with its boots, one per day from First, the newest first as Windows gives them.
    function New-TestBoots {
        param([string]$Date, [double[]]$Seconds, [string]$First, $Fast = $null)
        $at = [datetime]$First
        $list = @(foreach ($s in $Seconds) {
                $x = @{ Ms = [int]($s * 1000); Date = $at.ToString('s') }
                if ($null -ne $Fast) { $x.Fast = [bool]$Fast }
                $x
                $at = $at.AddDays(1)
            })
        [array]::Reverse($list)
        @{ Date = $Date; Label = 'Medida'; BootMs = $list[0].Ms; BootDate = $list[0].Date; BootSamples = $list }
    }

    function Get-BootLine {
        param([hashtable]$Before, [hashtable]$After, $Changed)
        @(Compare-JuicerMetrics $Before $After $Changed | Where-Object { $_.Title -like 'Arranque: *' })[0]
    }

    function New-TestPanel {
        param([bool]$Internal, $Vrr = @{ Min = 48; Max = 165; Kind = 'FreeSync' }, [string]$Mode = 'Automatico')
        @{
            Display = [pscustomobject]@{ Monitor = 'Pantalla'; MonitorId = '\\?\DISPLAY#TST0001#5&1&0&UID1#{x}'; Hz = 165; MaxHz = 165; ExactHz = 165.0; Primary = $true; RefreshRates = @(60, 165) }
            Info = @{ Name = 'TST0001'; Brand = 'ASUS'; Hdr10 = $false; MaxNits = 0 }; Vrr = $Vrr; Mode = $Mode; Internal = $Internal
        }
    }
}

Describe 'Preguntar a Windows una sola vez' {
    BeforeEach { Clear-JuicerQueryCache; $script:Asked = 0 }

    It 'recuerda la respuesta, también si está vacía, y la olvida al pasar su tiempo o al vaciar' {
        $first = Get-JuicerCached 'prueba' { $script:Asked++; 'a', 'b' }
        $again = Get-JuicerCached 'prueba' { $script:Asked++; 'otra cosa' }
        $first | Should -Be @('a', 'b')
        $again | Should -Be @('a', 'b')
        $script:Asked | Should -Be 1
        foreach ($i in 1..3) { [void]$i; Get-JuicerCached 'vacía' { $script:Asked++ } | Should -BeNullOrEmpty }
        $script:Asked | Should -Be 2
        [void](Get-JuicerCached 'prueba' { $script:Asked++; 'c' } -Seconds 0)
        $script:Asked | Should -Be 3
        Clear-JuicerQueryCache
        Get-JuicerCached 'prueba' { $script:Asked++; 'd' } | Should -Be 'd'
        $script:Asked | Should -Be 4
    }

    It 'un fallo no se recuerda como respuesta' {
        { Get-JuicerCached 'falla' { throw 'WMI no responde' } } | Should -Throw '*WMI no responde*'
        Get-JuicerCached 'falla' { 'ya responde' } | Should -Be 'ya responde'
    }

    It 'otra máquina empieza de cero' {
        Get-JuicerCached 'prueba' { 'la de antes' } | Should -Be 'la de antes'
        [void](New-FakeMachine)
        Get-JuicerCached 'prueba' { 'la nueva' } | Should -Be 'la nueva'
    }

    It 'la lista de gráficas se pide una vez aunque la quieran tres pantallas' {
        if (-not (Test-JuicerWindows)) { Set-ItResult -Skipped -Because 'Get-CimInstance sólo existe en Windows'; return }
        Mock -ModuleName WinJuicer Get-CimInstance { [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4070' } }
        foreach ($i in 1..3) { [void]$i; @(Get-JuicerVideoControllers)[0].Name | Should -Be 'NVIDIA GeForce RTX 4070' }
        Should -Invoke -ModuleName WinJuicer Get-CimInstance -Times 1 -Exactly
    }
}

Describe 'Componentes de Windows que esperan un reinicio' {
    BeforeEach {
        $script:PendingFile = Join-Path (Get-JuicerHome) 'componentes-pendientes.json'
        Remove-Item -LiteralPath $PendingFile -ErrorAction SilentlyContinue
        & (Get-Module WinJuicer) { $script:BootId = $null; $script:FeatureCache = $null }
    }
    AfterEach {
        Remove-Item -LiteralPath $PendingFile -ErrorAction SilentlyContinue
        & (Get-Module WinJuicer) { $script:BootId = $null; $script:FeatureCache = $null }
    }

    It 'sin nada apuntado no pregunta cuándo arrancó Windows; con algo, una vez' {
        if (-not (Test-JuicerWindows)) { Set-ItResult -Skipped -Because 'Get-CimInstance sólo existe en Windows'; return }
        Mock -ModuleName WinJuicer Get-CimInstance {
            if ($ClassName -eq 'Win32_OptionalFeature') { return @([pscustomobject]@{ Name = 'Uno'; InstallState = 1 }, [pscustomobject]@{ Name = 'Dos'; InstallState = 2 }) }
            [pscustomobject]@{ LastBootUpTime = [datetime]'2026-12-27T08:00:00' }
        }
        $read = { param($Name) & (Get-Module WinJuicer) { param($N) Read-WinFeature $N } $Name }
        foreach ($i in 1..5) { [void]$i; (& $read 'Uno').Enabled | Should -BeTrue }
        Should -Invoke -ModuleName WinJuicer Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } -Times 0 -Exactly
        [IO.File]::WriteAllText($PendingFile, '{"Boot":"2026-12-27T08:00:00","Features":{"Uno":false}}')
        foreach ($i in 1..5) { [void]$i; (& $read 'Uno').Enabled | Should -BeFalse }
        (& $read 'Dos').Enabled | Should -BeFalse
        Should -Invoke -ModuleName WinJuicer Get-CimInstance -ParameterFilter { $ClassName -eq 'Win32_OperatingSystem' } -Times 1 -Exactly
    }

    It 'lo apuntado sin saber de qué arranque es no cuenta' {
        if (-not (Test-JuicerWindows)) { Set-ItResult -Skipped -Because 'Get-CimInstance sólo existe en Windows'; return }
        Mock -ModuleName WinJuicer Get-CimInstance { throw 'WMI no responde' }
        [IO.File]::WriteAllText($PendingFile, '{"Boot":"","Features":{"Uno":false}}')
        $p = & (Get-Module WinJuicer) { Get-WinPendingFeatures }
        $p.Features.Count | Should -Be 0
    }

    It 'un cambio que pide reiniciar se apunta con su arranque y se ve al volver a leer' {
        if (-not (Test-JuicerWindows)) { Set-ItResult -Skipped -Because 'Get-CimInstance sólo existe en Windows'; return }
        Mock -ModuleName WinJuicer Invoke-WinNative { [pscustomobject]@{ Code = 3010; Output = '' } }
        Mock -ModuleName WinJuicer Get-CimInstance {
            if ($ClassName -eq 'Win32_OptionalFeature') { return @([pscustomobject]@{ Name = 'Uno'; InstallState = 1 }) }
            [pscustomobject]@{ LastBootUpTime = [datetime]'2026-12-27T08:00:00' }
        }
        & (Get-Module WinJuicer) { Set-WinFeature 'Uno' $false }
        [IO.File]::ReadAllText($PendingFile) | Should -BeLike '*2026-12-27T08:00:00*'
        (& (Get-Module WinJuicer) { Read-WinFeature 'Uno' }).Enabled | Should -BeFalse
    }
}

Describe 'Nombres de gráficas, memorias y procesadores' {
    It 'una Arc sólo es tarjeta si su número se vende como tarjeta' {
        foreach ($n in 'Intel(R) Arc(TM) B580 Graphics', 'Intel(R) Arc(TM) A770 Graphics', 'Intel(R) Arc(TM) A370M Graphics', 'Intel(R) Arc(TM) B390 GPU', 'Intel(R) Arc(TM) B370 GPU', 'Intel(R) Arc(TM) 140V GPU (16GB)', 'Intel(R) Arc(TM) Graphics') {
            $card = $n -match 'B580|A770|A370M'
            (Get-JuicerGpuTraits $n).Arc | Should -Be $card -Because $n
            [bool](Get-JuicerGpuArch $n) | Should -Be $card -Because $n
        }
    }

    It 'los kits EXPO de Corsair y los de HyperX y TeamGroup dicen su velocidad' {
        $kits = [ordered]@{
            'CMH32GX5M2B6000Z30' = 6000; 'CMK96GX5M2B6000Z30' = 6000; 'CMH32GX5M2E6000Z36' = 6000; 'CMK32GX5M2B5600C36' = 5600
            'KHX3200C16D4/8GX' = 3200; 'KF3200C16D4/8GX' = 3200; 'TEAMGROUP-UD4-3200' = 3200; 'TEAMGROUP-UD5-6000' = 6000
        }
        foreach ($k in $kits.Keys) {
            $r = Get-JuicerRamRating $k
            $r.Speed | Should -Be $kits[$k] -Because $k
            $r.Xmp | Should -BeTrue -Because $k
        }
        # The neighbours keep meaning what they meant.
        (Get-JuicerRamRating 'KVR32N22S8/8').Xmp | Should -BeFalse
        (Get-JuicerRamRating 'KF560C36BBE2-16').Speed | Should -Be 6000
    }

    It 'el 9950X3D2 tiene la caché en los dos CCD: no se le habla del CCD bueno' {
        $x2 = Get-JuicerCpuTraits -Name 'AMD Ryzen 9 9950X3D2 16-Core Processor' -Vendor 'AMD' -Cores 16 -Threads 32
        $x2.X3D | Should -BeTrue
        $x2.DualX3D2 | Should -BeTrue
        $x2.DualCcdX3D | Should -BeFalse
        $x2.Am5 | Should -BeTrue
        @(Get-JuicerX3dFindings -Cpu $x2 -Driver $false -GameBar $false -GameModeOff $true).Count | Should -Be 0
        $x1 = Get-JuicerCpuTraits -Name 'AMD Ryzen 9 9950X3D 16-Core Processor' -Vendor 'AMD' -Cores 16 -Threads 32
        $x1.DualCcdX3D | Should -BeTrue
        $x1.DualX3D2 | Should -BeFalse
        $hw = @{ Cpu = $x2; Gpus = @(); Modules = @(); RamBytes = [int64]34359738368; Laptop = $false; SystemDisk = $null; Support = $null }
        (Format-JuicerHardwareSummary $hw) -join "`n" | Should -BeLike '*3D V-Cache en los dos CCD*'
        $hw.Cpu = $x1
        (Format-JuicerHardwareSummary $hw) -join "`n" | Should -BeLike '*3D V-Cache en un CCD*'
    }
}

Describe 'Parches de seguridad de Windows' {
    BeforeEach { [void](New-FakeMachine); Clear-TestJournal }

    It 'Windows 10 en casa: depende de ESU, sin afirmar si este equipo está inscrito' {
        $home10 = Get-JuicerWindowsSupport 19045 'Core'
        foreach ($day in '2026-12-28', '2027-10-12') {
            $f = @(Get-JuicerSupportFindings $home10 -Now ([datetime]$day))
            $f.Count | Should -Be 1
            $f[0].Severity | Should -Be 'Medio'
            $f[0].Title | Should -Be 'Windows 10 sólo recibe parches de seguridad si está inscrito en ESU' -Because $day
            $f[0].Detail | Should -BeLike '*hasta el 12 de octubre de 2027*'
            $f[0].Detail | Should -BeLike '*Si ya lo inscribiste, no tienes que hacer nada*'
        }
        $over = @(Get-JuicerSupportFindings $home10 -Now ([datetime]'2027-10-13'))[0]
        $over.Title | Should -Be 'Windows 10 ya no recibe actualizaciones de seguridad'
        $over.Detail | Should -Not -BeLike '*inscribiste*'
    }

    It 'si los parches de la extensión llegan se sabe por la compilación y la fecha del último' {
        $now = [datetime]'2026-12-28'
        Get-JuicerEsuPatchState 19045 6456 $now $now | Should -Be 'SinEsu'
        Get-JuicerEsuPatchState 19045 6466 $now $now | Should -Be 'SinEsu'
        Get-JuicerEsuPatchState 19045 6575 ([datetime]'2026-12-09') $now | Should -Be 'Reciente'
        Get-JuicerEsuPatchState 19045 6800 ([datetime]'2026-07-15') $now | Should -Be 'Atrasado'
        Get-JuicerEsuPatchState 19045 6800 $null $now | Should -Be 'NoSeSabe'
        Get-JuicerEsuPatchState 19045 0 $now $now | Should -Be 'NoSeSabe'
        Get-JuicerEsuPatchState 19044 9999 $now $now | Should -Be 'NoSeSabe'
        Get-JuicerEsuPatchState 19045 6800 ([datetime]'2027-06-01') $now | Should -Be 'NoSeSabe'
    }

    It 'la fecha de una actualización se lee con el mes primero, sea cual sea el idioma' {
        ConvertTo-JuicerPatchDate '12/9/2026' | Should -Be ([datetime]'2026-12-09')
        ConvertTo-JuicerPatchDate '20261209' | Should -Be ([datetime]'2026-12-09')
        ConvertTo-JuicerPatchDate ([datetime]'2026-12-09') | Should -Be ([datetime]'2026-12-09')
        ConvertTo-JuicerPatchDate '' | Should -BeNullOrEmpty
        ConvertTo-JuicerPatchDate '01dc68a1b2c3d4e5' | Should -BeNullOrEmpty
        Mock -ModuleName WinJuicer Get-JuicerCimOnce {
            [pscustomobject]@{ HotFixID = 'KB1'; Description = 'Security Update'; InstalledOn = '11/12/2026' }
            [pscustomobject]@{ HotFixID = 'KB2'; Description = 'Update'; InstalledOn = '12/20/2026' }
            [pscustomobject]@{ HotFixID = 'KB3'; Description = 'Actualización de seguridad'; InstalledOn = '12/9/2026' }
            [pscustomobject]@{ HotFixID = 'KB4'; Description = 'Security Update'; InstalledOn = '12/9/2030' }
            [pscustomobject]@{ HotFixID = 'KB5'; Description = 'Security Update'; InstalledOn = '' }
        }
        # Only the security ones, and none from the future.
        Get-JuicerLastPatch -Now ([datetime]'2026-12-28') | Should -Be ([datetime]'2026-12-09')
        Mock -ModuleName WinJuicer Get-JuicerCimOnce { throw 'WMI roto' }
        Get-JuicerLastPatch -Now ([datetime]'2026-12-28') | Should -BeNullOrEmpty
    }

    It 'con los parches al día no hay aviso; sin ellos, o atrasados, dice qué hacer' {
        $now = [datetime]'2026-12-28'
        $home10 = Get-JuicerWindowsSupport 19045 'Core'
        $fine = @(Get-JuicerSupportFindings $home10 -Now $now -EsuState 'Reciente' -Ubr 6700 -LastPatch ([datetime]'2026-12-09'))
        $fine.Count | Should -Be 1
        $fine[0].Severity | Should -Be 'Ok'
        $fine[0].Detail | Should -BeLike '*19045.6700*9 de diciembre de 2026*12 de octubre de 2027*'
        $fine[0].Detail | Should -Not -BeLike '*inscrit*'
        # The last three months, it is worth knowing.
        $last = @(Get-JuicerSupportFindings $home10 -Now ([datetime]'2027-08-15') -EsuState 'Reciente' -Ubr 7000 -LastPatch ([datetime]'2027-08-11'))[0]
        $last.Severity | Should -Be 'Medio'
        $last.Title | Should -BeLike '*12 de octubre de 2027'
        $late = @(Get-JuicerSupportFindings $home10 -Now $now -EsuState 'Atrasado' -Ubr 6700 -LastPatch ([datetime]'2026-07-15'))[0]
        $late.Severity | Should -Be 'Medio'
        $late.Title | Should -BeLike '*desde el 15 de julio de 2026'
        $late.Detail | Should -BeLike '*Buscar actualizaciones*'
        $without = @(Get-JuicerSupportFindings $home10 -Now $now -EsuState 'SinEsu' -Ubr 6466 -EsuHint 'PISTA')[0]
        $without.Severity | Should -Be 'Medio'
        $without.Title | Should -Be 'Tu Windows 10 no tiene los parches de seguridad posteriores a octubre de 2025'
        $without.Detail | Should -BeLike '*19045.6466*Buscar actualizaciones*PISTA*'
        $without.Detail | Should -Not -BeLike '*no tienes que hacer nada*'
        # Once the extension is over, what arrived before does not count; nor at a company.
        @(Get-JuicerSupportFindings $home10 -Now ([datetime]'2027-10-13') -EsuState 'Reciente' -Ubr 7000 -LastPatch ([datetime]'2027-10-12'))[0].Title | Should -Be 'Windows 10 ya no recibe actualizaciones de seguridad'
        @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 19045 'Enterprise') -Now $now -EsuState 'Reciente' -Ubr 6700 -LastPatch $now)[0].Severity | Should -Be 'Medio'
        # And what this PC has for Windows 11, in the same place.
        @(Get-JuicerSupportFindings $home10 -Now $now -Eleven @{ Missing = @('4 GB de RAM'); Unknown = @() })[0].Detail | Should -BeLike '*Para Windows 11 falta: 4 GB de RAM.'
    }

    It 'una versión anterior a la 22H2 tiene que actualizarse antes; en una empresa el texto es otro' {
        @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 19044 'Professional') -Now ([datetime]'2026-12-28'))[0].Detail | Should -BeLike 'Tu Windows 10 es anterior a la 22H2: actualiza primero*'
        $work = @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 19045 'Enterprise') -Now ([datetime]'2026-12-28'))[0]
        $work.Title | Should -Be 'Windows 10 ya no recibe actualizaciones de seguridad'
        $work.Detail | Should -BeLike '*Salvo que tu empresa pague*'
    }

    It 'con la telemetría apagada avisa de que la inscripción puede necesitarla, y dice cómo volver' {
        Get-JuicerEsuHint | Should -Be ''
        $m = New-FakeMachine
        $m.Backend.State.Services['DiagTrack'] = @{ Start = 'Automatic'; Running = $true }
        Get-JuicerEsuHint | Should -Be ''
        $m.Backend.State.Services['DiagTrack'].Start = 'Disabled'
        $hint = Get-JuicerEsuHint
        $hint | Should -BeLike '*puede necesitarlo*services.msc*'
        @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 19045 'Core') -Now ([datetime]'2026-12-28') -EsuHint $hint)[0].Detail | Should -BeLike "*$hint*"
        $m.Backend.State.Services['DiagTrack'] = @{ Start = 'Automatic'; Running = $true }
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'fondo.telemetria'))
        $m.Backend.State.Services['DiagTrack'].Start = 'Disabled'
        Get-JuicerEsuHint | Should -BeLike '*deshaz el ajuste «*» en Deshacer*'
    }

    It 'el resumen del equipo dice lo mismo, según la fecha' {
        $hw = @{ Cpu = (Get-JuicerCpuTraits); Gpus = @(); Modules = @(); RamBytes = [int64]17179869184; Laptop = $false; SystemDisk = $null; Support = (Get-JuicerWindowsSupport 19045 'Core') }
        (Format-JuicerHardwareSummary $hw -Now ([datetime]'2026-12-28')) -join "`n" | Should -BeLike '*sólo si está inscrito en ESU*'
        (Format-JuicerHardwareSummary $hw -Now ([datetime]'2027-10-13')) -join "`n" | Should -BeLike '*sin parches de seguridad desde el*'
        # With the number that says which patches it has, that is what is told.
        $hw.Build = 19045
        $hw.Ubr = 6456
        (Format-JuicerHardwareSummary $hw -Now ([datetime]'2026-12-28')) -join "`n" | Should -BeLike '*sin los parches de seguridad posteriores a octubre de 2025*'
        $hw.Ubr = 6700
        $new = (Format-JuicerHardwareSummary $hw -Now ([datetime]'2026-12-28')) -join "`n"
        $new | Should -BeLike '*19045.6700*con parches de seguridad de la extensión ESU*'
        $new | Should -Not -BeLike '*inscrito*'
    }

    It 'conoce 26H1 y 26H2, y ninguna versión se queda muda' {
        (Get-JuicerWindowsSupport 26300 'Core').End | Should -Be ([datetime]'2028-10-10')
        (Get-JuicerWindowsSupport 28000 'Enterprise').End | Should -Be ([datetime]'2029-03-13')
        foreach ($b in 22621, 22631, 26100, 26200, 26300, 28000) {
            $s = Get-JuicerWindowsSupport $b 'Professional'
            $s.Build | Should -Be $b
            @(Get-JuicerSupportFindings $s -Now ([datetime]'2026-12-28')).Count | Should -Be 1 -Because $b
        }
        Test-JuicerNewerWindows 28500 'Core' | Should -BeTrue
        Test-JuicerNewerWindows 28000 'Core' | Should -BeFalse
        Test-JuicerNewerWindows 28500 'EnterpriseS' | Should -BeFalse
        $f = @(Get-JuicerSupportFindings $null -NewerBuild 28500)
        $f.Count | Should -Be 1
        $f[0].Severity | Should -Be 'Info'
        $f[0].Title | Should -BeLike '*28500*más nueva*'
        # Its own line of Windows: there may be no «next version» to install.
        @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 28000 'Core') -Now ([datetime]'2028-04-01'))[0].Detail | Should -Not -BeLike '*Instala la versión siguiente*'
    }
}

Describe 'Salud de los discos' {
    It 'no saber no es estar mal: se miran los contadores' {
        $f = @(Get-JuicerDiskHealthFindings @(
                @{ Name = 'Con contadores'; Media = 'SSD'; Bus = 'RAID'; Health = 'Unknown'; Wear = 95; Temperature = 40; ReadErrors = 0 }
                @{ Name = 'Caja USB'; Media = 'HDD'; Bus = 'USB'; Health = '5'; Wear = $null; Temperature = $null; ReadErrors = $null }
            ))
        @($f | Where-Object { $_.Title -like '*Con contadores ha gastado el 95 %*' }).Count | Should -Be 1
        $box = @($f | Where-Object { $_.Title -like '*Caja USB*' })
        $box.Count | Should -Be 1
        $box[0].Severity | Should -Be 'Info'
        @($f | Where-Object { $_.Detail -like '*Haz copia de seguridad cuanto antes*' -and $_.Title -like '*Caja USB*' }).Count | Should -Be 0
    }

    It 'lo que Windows sí da por malo sigue siendo grave, con su nombre o con su número' {
        foreach ($h in 'Warning', '1') { @(Get-JuicerDiskHealthFindings @(@{ Name = 'A'; Media = 'SSD'; Health = $h; Wear = 0 }))[0].Title | Should -Be 'Windows avisa de que el disco A empieza a fallar' }
        foreach ($h in 'Unhealthy', '2') {
            $f = @(Get-JuicerDiskHealthFindings @(@{ Name = 'A'; Media = 'SSD'; Health = $h; Wear = 0 }))
            $f[0].Title | Should -Be 'El disco A está fallando'
            $f[0].Severity | Should -Be 'Alto'
        }
    }

    It 'el consejo de temperatura es para ese tipo de disco' {
        $hot = { param($Media, $Bus, $T) @(Get-JuicerDiskHealthFindings @(@{ Name = 'D'; Media = $Media; Bus = $Bus; Health = 'Healthy'; Wear = 0; Temperature = $T; ReadErrors = 0 })) | Where-Object { $_.Title -like '*°C*' } }
        (& $hot 'HDD' 'SATA' 62).Detail | Should -Not -BeLike '*M.2*'
        (& $hot 'HDD' 'SATA' 62).Severity | Should -Be 'Medio'
        & $hot 'HDD' 'SATA' 55 | Should -BeNullOrEmpty
        & $hot 'SSD' 'SATA' 62 | Should -BeNullOrEmpty
        (& $hot 'SSD' 'SATA' 75).Detail | Should -Not -BeLike '*M.2*'
        (& $hot 'SSD' 'NVMe' 75).Detail | Should -BeLike '*M.2*'
    }
}

Describe 'El informe para un foro' {
    It 'quita el nombre de la cuenta y el del equipo, y nada más' {
        $text = "Analiza «C:\Users\Ana\AppData\Local\x.exe» de ANA-PC\Ana en ANA-PC. Ana lo vio; Luciana no. C:\Users\Public\y"
        $out = ConvertTo-JuicerShareText $text @('ANA-PC\Ana') 'ANA-PC'
        $out | Should -Be 'Analiza «%USERPROFILE%\AppData\Local\x.exe» de (usuario) en (equipo). (usuario) lo vio; Luciana no. C:\Users\Public\y'
    }

    It 'una cuenta que se llama como una palabra del informe no lo deja en blanco' {
        $out = ConvertTo-JuicerShareText 'Windows 11 en C:\Users\Windows\x; lo hizo PC1\Windows' @('PC1\Windows') 'PC1'
        $out | Should -Be 'Windows 11 en %USERPROFILE%\x; lo hizo (usuario)'
        ConvertTo-JuicerShareText 'Un texto sin nadie' @() '' | Should -Be 'Un texto sin nadie'
    }

    It 'el fichero sale limpio y pide revisarlo' {
        Mock -ModuleName WinJuicer Get-JuicerReportNames { @{ Users = @('SOBREMESA-7\Mariola'); Computer = 'SOBREMESA-7' } }
        $file = Join-Path $TestDrive 'informe.txt'
        [void](Save-JuicerAuditReport -Path $file -Summary @('Equipo: SOBREMESA-7') -Findings @(New-JuicerFinding 'Arranque' 'Medio' 'Tarea de SOBREMESA-7\Mariola' 'C:\Users\Mariola\algo.exe'))
        $text = [IO.File]::ReadAllText($file)
        $text | Should -Not -BeLike '*Mariola*'
        $text | Should -Not -BeLike '*SOBREMESA-7*'
        $text | Should -BeLike '*Se han quitado de este informe tu nombre de usuario y el de tu equipo. Revísalo antes de publicarlo.*'
    }

    It 'si un nombre puede seguir en él, no dice que lo ha quitado' {
        Get-JuicerReportNotice @{ Users = @('SOBREMESA-7\Mariola'); Computer = 'SOBREMESA-7' } | Should -BeLike 'Se han quitado*'
        Get-JuicerReportNotice @{ Users = @(); Computer = '' } | Should -BeLike 'Se han quitado*'
        # A word of the report, and one too short to look for.
        Get-JuicerReportNotice @{ Users = @('SOBREMESA-7\Windows'); Computer = 'SOBREMESA-7' } | Should -BeLike 'Revisa este informe*tu nombre de usuario puede seguir*'
        Get-JuicerReportNotice @{ Users = @('Jo'); Computer = 'PC' } | Should -BeLike '*tu nombre de usuario y el de tu equipo pueden seguir*'
        Mock -ModuleName WinJuicer Get-JuicerReportNames { @{ Users = @('SOBREMESA-7\Windows'); Computer = 'SOBREMESA-7' } }
        $file = Join-Path $TestDrive 'informe-comun.txt'
        [void](Save-JuicerAuditReport -Path $file -Summary @('Equipo') -Findings @(New-JuicerFinding 'Arranque' 'Medio' 'Windows arranca'))
        [IO.File]::ReadAllText($file) | Should -Not -BeLike '*Se han quitado*'
    }
}

Describe 'El informe dice lo que ha cambiado Win Juicer' {
    It 'lo más nuevo primero, con lo que ya no está puesto y sin decir qué DNS' {
        $journal = @(
            @{ Id = 'juegos.modo'; Title = 'Modo de juego'; AppliedAt = '2026-11-02T10:00:00'; Actions = @() }
            @{ Id = 'red.dns'; Title = 'DNS: Uno que filtra (contenido para adultos)'; AppliedAt = '2026-12-05T10:00:00'; Actions = @() }
            @{ Id = 'juegos.hags'; Title = 'Programación de GPU'; AppliedAt = '2026-10-01T10:00:00'; LastAppliedAt = '2026-12-20T10:00:00'; Actions = @() }
            @{ Id = 'fps:juego.exe'; Title = 'Frame pacer a 171 FPS (5,85 ms): juego.exe'; AppliedAt = '2026-12-01T10:00:00'; Actions = @() }
            @{ Id = 'fps:borrado.exe'; Title = 'Frame pacer a 60 FPS (16,67 ms): borrado.exe'; AppliedAt = '2026-12-02T10:00:00'; Actions = @() }
        )
        $drift = @(
            @{ Id = 'juegos.modo'; State = 'Pendiente'; Kind = '' }, @{ Id = 'juegos.hags'; State = 'Parcial'; Kind = 'Ampliado' }
            @{ Id = 'fps:borrado.exe'; State = 'Pendiente'; Kind = 'Fps' }
        )
        $c = Get-JuicerReportChanges -Journal $journal -Drift $drift
        $c.Unread | Should -BeFalse
        @($c.Applied | ForEach-Object { $_.Id }) -join ',' | Should -Be 'juegos.hags,red.dns,juegos.modo'
        $text = Format-JuicerAuditReport @('Equipo') @() ([datetime]'2026-12-28') -Changes $c
        $text | Should -BeLike '*Lo que ha cambiado Win Juicer (3)*20/12/2026  Programación de GPU (juegos.hags)*05/12/2026  DNS (red.dns)*02/11/2026  Modo de juego (juegos.modo), ya no está puesto*Juegos con frame pacer*juego.exe: 171 FPS*'
        $text | Should -Not -BeLike '*filtra*'
        $text | Should -Not -BeLike '*adultos*'
        $text | Should -Not -BeLike '*(juegos.hags), ya no*'
        $text | Should -Not -BeLike '*borrado.exe*'
    }

    It 'sin nada aplicado lo dice; con el diario ilegible, también; y sin pedirlo, no sale' {
        $none = Format-JuicerAuditReport @('Equipo') @() ([datetime]'2026-12-28') -Changes (Get-JuicerReportChanges -Journal @() -Drift @())
        $none | Should -BeLike '*Ahora no hay ningún ajuste de Win Juicer aplicado.*'
        $none | Should -Not -BeLike '*Juegos con frame pacer*'
        Mock -ModuleName WinJuicer Read-JuicerJournal { throw 'roto' }
        $bad = Get-JuicerReportChanges
        $bad.Unread | Should -BeTrue
        $broken = Format-JuicerAuditReport @('Equipo') @() ([datetime]'2026-12-28') -Changes $bad
        $broken | Should -BeLike '*No se ha podido leer el diario de cambios.*'
        $broken | Should -Not -BeLike '*no hay ningún ajuste*'
        Format-JuicerAuditReport @('Equipo') @() ([datetime]'2026-12-28') | Should -Not -BeLike '*Lo que ha cambiado*'
    }

    It 'el archivo lo lleva, sin los nombres de la cuenta y del equipo' {
        Mock -ModuleName WinJuicer Get-JuicerReportNames { @{ Users = @('SOBREMESA-7\Mariola'); Computer = 'SOBREMESA-7' } }
        $out = Join-Path $TestDrive 'informe-cambios.txt'
        $c = @{ Unread = $false; Applied = @(@{ Date = [datetime]'2026-12-05'; Title = 'Algo de Mariola'; Id = 'x.y'; Gone = $false }); Games = @() }
        [void](Save-JuicerAuditReport -Path $out -Summary @('Equipo') -Findings @() -Changes $c)
        $text = [IO.File]::ReadAllText($out)
        $text | Should -BeLike '*Lo que ha cambiado Win Juicer (1)*05/12/2026  Algo de*(x.y)*'
        $text | Should -Not -BeLike '*Mariola*'
    }
}

Describe 'Arranque seguro, TPM y Windows 11' {
    It 'lee lo que dice Windows, y lo que no dice no lo da por apagado' {
        $chip = [pscustomobject]@{ SpecVersion = '2.0, 0, 1.38'; IsEnabled_InitialValue = $true }
        $on = ConvertTo-JuicerBootSecurity -Firmware 2 -SecureBoot 1 -Tpm $chip -TpmRead $true
        $on.Uefi | Should -BeTrue
        $on.SecureBoot | Should -BeTrue
        $on.Tpm2 | Should -BeTrue
        $old = ConvertTo-JuicerBootSecurity -Firmware 1 -TpmRead $true
        $old.Uefi | Should -Be $false
        $old.SecureBoot | Should -Be $false
        $old.Tpm | Should -Be $false
        $old.Tpm2 | Should -Be $false
        $blind = ConvertTo-JuicerBootSecurity -TpmRead $false
        foreach ($k in 'Uefi', 'SecureBoot', 'Tpm', 'Tpm2') { $null -eq $blind[$k] | Should -BeTrue -Because $k }
        $prior = ConvertTo-JuicerBootSecurity -Firmware 2 -SecureBoot 0 -Tpm ([pscustomobject]@{ SpecVersion = '1.2, 2, 3'; IsEnabled_InitialValue = $true }) -TpmRead $true
        $prior.Tpm | Should -BeTrue
        $prior.Tpm2 | Should -Be $false
        $prior.SecureBoot | Should -Be $false
        # A chip that is there and off.
        (ConvertTo-JuicerBootSecurity -Tpm ([pscustomobject]@{ SpecVersion = '2.0'; IsEnabled_InitialValue = $false }) -TpmRead $true).Tpm2 | Should -Be $false
    }

    It 'lo saca del registro, y si el TPM no contesta queda sin saber' {
        [void](New-FakeMachine)
        Mock -ModuleName WinJuicer Get-JuicerTpm { throw 'sin respuesta' }
        $s = Get-JuicerBootSecurity
        $null -eq $s.SecureBoot | Should -BeTrue
        $null -eq $s.Tpm2 | Should -BeTrue
        Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control' 'PEFirmwareType' 'DWord' 2
        Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\SecureBoot\State' 'UEFISecureBootEnabled' 'DWord' 0
        Mock -ModuleName WinJuicer Get-JuicerTpm { @() }
        $s = Get-JuicerBootSecurity
        $s.Uefi | Should -BeTrue
        $s.SecureBoot | Should -Be $false
        $s.Tpm2 | Should -Be $false
    }

    It 'activado, una línea; apagado, información; y aviso sólo si tienes un juego que lo pide' {
        $all = @(Get-JuicerBootSecurityFindings @{ Uefi = $true; SecureBoot = $true; Tpm = $true; Tpm2 = $true } @('bf6.exe'))
        $all.Count | Should -Be 1
        $all[0].Severity | Should -Be 'Ok'
        $off = @{ Uefi = $true; SecureBoot = $false; Tpm = $true; Tpm2 = $true }
        $f = @(Get-JuicerBootSecurityFindings $off @('juego.exe'))
        $f.Count | Should -Be 1
        $f[0].Severity | Should -Be 'Info'
        $f[0].Detail | Should -BeLike '*clave de recuperación*'
        $f[0].Detail | Should -Not -BeLike '*MBR*'
        $f[0].Fix | Should -Be ''
        $asks = @(Get-JuicerBootSecurityFindings $off @('juego.exe', 'BF6.exe'))[0]
        $asks.Severity | Should -Be 'Medio'
        $asks.Detail | Should -BeLike '*Battlefield 6*'
        $asks.Detail | Should -Not -BeLike '*Call of Duty*'
    }

    It 'con el arranque antiguo avisa de que cambiar la BIOS sin más deja Windows sin arrancar' {
        @(Get-JuicerBootSecurityFindings @{ Uefi = $false; SecureBoot = $false; Tpm = $false; Tpm2 = $false })[0].Detail | Should -BeLike '*MBR a GPT*Windows no arrancará*Intel PTT o AMD fTPM*'
        @(Get-JuicerBootSecurityFindings @{ Uefi = $null; SecureBoot = $false; Tpm = $true; Tpm2 = $true })[0].Detail | Should -BeLike '*Modo de BIOS*Windows no arrancará*'
        # An old chip is not a switch in the BIOS.
        $old = @(Get-JuicerBootSecurityFindings @{ Uefi = $true; SecureBoot = $true; Tpm = $true; Tpm2 = $false })[0]
        $old.Detail | Should -BeLike '*anterior a la 2.0*'
        $old.Detail | Should -Not -BeLike '*Se activa en la BIOS*'
    }

    It 'lo que no se sabe se dice, y no se llama desactivado' {
        $f = @(Get-JuicerBootSecurityFindings @{ Uefi = $null; SecureBoot = $null; Tpm = $null; Tpm2 = $null } @('bf6.exe'))
        $f.Count | Should -Be 2
        foreach ($x in $f) {
            $x.Severity | Should -Be 'Info'
            $x.Unread | Should -BeTrue
            $x.Title | Should -Not -BeLike '*desactivado*'
        }
        $half = @(Get-JuicerBootSecurityFindings @{ Uefi = $true; SecureBoot = $true; Tpm = $null; Tpm2 = $null })
        @($half | Where-Object { $_.Severity -eq 'Ok' })[0].Title | Should -Be 'Arranque seguro activado'
    }

    It 'cada juego de la lista tiene su fuente, y nadie escribe en el arranque seguro' {
        $table = @(InModuleScope WinJuicer { $script:SecureBootGames })
        $table.Count | Should -BeGreaterThan 0
        foreach ($g in $table) {
            $g.Source | Should -BeLike 'https://*' -Because $g.P
            $g.Date | Should -Match '^\d{4}-\d{2}-\d{2}$' -Because $g.P
            foreach ($n in $g.Needs) { $n | Should -BeIn 'SecureBoot', 'Tpm2' }
        }
        foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'src') -Filter '*.ps1')) {
            [IO.File]::ReadAllText($file.FullName) | Should -Not -Match '(Write-JuicerReg|Set-ItemProperty|New-JuicerRegAction|\bReg )[^\n]*(SecureBoot|PEFirmwareType)' -Because $file.Name
        }
    }

    It 'para Windows 11 dice lo que falta, y nunca que el equipo es compatible' {
        $boot = @{ Uefi = $true; SecureBoot = $false; Tpm = $true; Tpm2 = $true }
        $ok = Get-JuicerWindows11Check -Boot $boot -RamBytes 17179869184 -DiskBytes 500107862016
        @($ok.Missing).Count | Should -Be 0
        @($ok.Unknown).Count | Should -Be 0
        $text = Format-JuicerWindows11Check $ok
        $text | Should -BeLike '*Falta el procesador*Comprobación de estado del PC*'
        $text | Should -Not -BeLike '*compatible*'
        # 4 GB with a part kept by the firmware, and a disk of «64 GB».
        @((Get-JuicerWindows11Check -Boot $boot -RamBytes 4000000000 -DiskBytes 64000000000).Missing).Count | Should -Be 0
        $few = Get-JuicerWindows11Check -Boot @{ Uefi = $false; Tpm = $false; Tpm2 = $false } -RamBytes 2147483648 -DiskBytes 32000000000 -Wide $false
        @($few.Missing).Count | Should -Be 5
        Format-JuicerWindows11Check $few | Should -BeLike 'Para Windows 11 falta: un TPM 2.0*MBR a GPT*4 GB de RAM*64 GB*64 bits*'
        # What could not be read is not missing.
        $blind = Get-JuicerWindows11Check
        @($blind.Missing).Count | Should -Be 0
        @($blind.Unknown).Count | Should -Be 4
        Format-JuicerWindows11Check $blind | Should -BeLike 'Para saber si tu equipo admite Windows 11*'
        Format-JuicerWindows11Check $null | Should -BeLike 'Para saber si tu equipo admite Windows 11*'
    }
}

Describe 'De una revisión a la siguiente' {
    BeforeEach { Remove-Item -LiteralPath (Get-JuicerAuditStatePath) -ErrorAction SilentlyContinue }

    It 'el mismo problema con otra cifra es el mismo problema' {
        Get-JuicerFindingId (New-JuicerFinding 'Disco' 'Medio' 'El disco X está a 72 °C') | Should -Be (Get-JuicerFindingId (New-JuicerFinding 'Disco' 'Medio' 'El disco X está a 75 °C'))
        Get-JuicerFindingId (New-JuicerFinding 'Ajustes' 'Medio' 'Un título' '' 'juegos.modo') | Should -Be 'Ajustes|juegos.modo'
    }

    It 'la primera no compara; la siguiente cuenta lo importante' {
        $many = @(1..5 | ForEach-Object { New-JuicerFinding 'Red' $(if ($_ -eq 1) { 'Alto' } else { 'Medio' }) "Cosa $('a' * $_)" }) + @(New-JuicerFinding 'Red' 'Ok' 'Bien')
        $few = @($many[0], $many[1], $many[5])
        Update-JuicerAuditState -Findings $many -Now ([datetime]'2026-12-20T10:00:00') | Should -Be ''
        Update-JuicerAuditState -Findings $few -Now ([datetime]'2026-12-27T10:00:00') | Should -Be 'La última vez (20 de diciembre de 2026) había 5 cosas por arreglar; ahora hay 2.'
        Update-JuicerAuditState -Findings $few -Now ([datetime]'2026-12-28T10:00:00') | Should -Be 'Por arreglar queda lo mismo que la última vez (27 de diciembre de 2026): 2 cosas.'
        Update-JuicerAuditState -Findings @($many[5]) -Now ([datetime]'2026-12-29T10:00:00') | Should -Be 'La última vez (28 de diciembre de 2026) había 2 cosas por arreglar; ahora no queda ninguna.'
        $all = @(Read-JuicerAuditState)
        $all.Count | Should -Be 4
        [int]$all[0].Alto | Should -Be 1
        [int]$all[0].Medio | Should -Be 4
    }

    It 'dice qué ha cambiado en el equipo desde la última revisión, sin echarle la culpa a nada' {
        $one = @(New-JuicerFinding 'Red' 'Medio' 'Algo')
        $was = @{ Windows = '26200.7462'; Drivers = @{ 'NVIDIA GeForce RTX 4070' = '591.10' }; Bios = 'F10'; RamSpeed = 6000; RamModules = 2 }
        $now = @{ Windows = '26200.7623'; Drivers = @{ 'NVIDIA GeForce RTX 4070' = '591.44' }; Bios = 'F10'; RamSpeed = 4800; RamModules = 2 }
        Update-JuicerAuditState -Findings $one -Now ([datetime]'2026-11-28T10:00:00') -Facts $was | Should -Be ''
        $r = Update-JuicerAuditState -Findings $one -Now ([datetime]'2026-12-28T10:00:00') -Facts $now -AsParts
        $r.Trend | Should -BeLike 'Por arreglar queda lo mismo*'
        $r.Facts | Should -BeLike 'Desde la última revisión (28 de noviembre de 2026) han cambiado: Windows, 26200.7462 → 26200.7623; driver de NVIDIA GeForce RTX 4070, 591.10 → 591.44; velocidad de la RAM, 6000 → 4800 MT/s.*XMP/EXPO.'
        $r.Facts | Should -Not -BeLike '*F10*'
        # Together, for whoever wants one text; and nothing when nothing changed.
        Update-JuicerAuditState -Findings $one -Now ([datetime]'2026-12-29T10:00:00') -Facts $was | Should -BeLike 'Por arreglar queda lo mismo*. Desde la última revisión (28 de diciembre de 2026) han cambiado: *'
        Update-JuicerAuditState -Findings $one -Now ([datetime]'2026-12-30T10:00:00') -Facts $was | Should -Not -BeLike '*cambiado*'
        # What the findings cannot be compared for does not hide it.
        $blind = @($one[0], (New-JuicerUnreadFinding 'Disco' 'No se ha podido leer algo' 'motivo'))
        Update-JuicerAuditState -Findings $blind -Now ([datetime]'2026-12-31T10:00:00') -Facts $now | Should -BeLike 'Desde la última revisión*'
    }

    It 'sólo compara lo que se sabe de las dos veces' {
        $b = @{ Date = '2026-11-28T10:00:00'; Facts = @{ Windows = '26200.1'; RamSpeed = 6000; RamModules = 2; Drivers = @{ 'Una' = '1.0' } } }
        Format-JuicerFactChanges $b @{ Facts = @{ Bios = 'F11' } } | Should -Be ''
        Format-JuicerFactChanges $b @{ } | Should -Be ''
        Format-JuicerFactChanges $null @{ Facts = @{ Windows = '26200.2' } } | Should -Be ''
        # Another card, and more modules or a faster memory: not what this is for.
        Format-JuicerFactChanges $b @{ Facts = @{ Drivers = @{ 'Otra' = '2.0' }; RamSpeed = 4800; RamModules = 4 } } | Should -Be ''
        Format-JuicerFactChanges $b @{ Facts = @{ RamSpeed = 6400; RamModules = 2 } } | Should -Be ''
        Format-JuicerFactChanges $b @{ Facts = @{ Windows = '26200.2' } } | Should -Be 'Desde la última revisión (28 de noviembre de 2026) ha cambiado: Windows, 26200.1 → 26200.2.'
    }

    It 'saca los datos del perfil del equipo, y calla los que no se leyeron' {
        $gpu = Get-JuicerGpuTraits 'NVIDIA GeForce RTX 4070'
        $gpu.DriverVersion = '32.0.15.9144'
        $inside = Get-JuicerGpuTraits 'Intel(R) UHD Graphics 770'
        $inside.DriverVersion = '31.0.101.1'
        $m = @([pscustomobject]@{ ConfiguredClockSpeed = 6000 }, [pscustomobject]@{ ConfiguredClockSpeed = 6000 })
        $f = Get-JuicerPcFacts @{ Build = 26200; Ubr = 7462; Gpus = @($gpu, $inside); Modules = $m } ' F10 '
        $f.Windows | Should -Be '26200.7462'
        @($f.Drivers.Keys).Count | Should -Be 1
        $f.Drivers[$gpu.Name] | Should -Be '591.44'
        $f.Bios | Should -Be 'F10'
        $f.RamSpeed | Should -Be 6000
        $f.RamModules | Should -Be 2
        (Get-JuicerPcFacts @{ Build = 26200; Ubr = 0; Gpus = @(); Modules = @([pscustomobject]@{ ConfiguredClockSpeed = 0 }) } '').Count | Should -Be 0
    }

    It 'una revisión con una parte que falló ni se apunta ni se compara' {
        [void](Update-JuicerAuditState -Findings @(New-JuicerFinding 'Red' 'Medio' 'Algo') -Now ([datetime]'2026-12-20T10:00:00'))
        Update-JuicerAuditState -Findings @(New-JuicerFinding 'Diagnóstico' 'Info' 'No se pudo revisar: Discos') -Now ([datetime]'2026-12-21T10:00:00') | Should -Be ''
        @(Read-JuicerAuditState).Count | Should -Be 1
    }

    It 'dos revisiones que no pudieron mirar lo mismo no se comparan: lo que falta parecería resuelto' {
        $two = @((New-JuicerFinding 'Red' 'Medio' 'Algo'), (New-JuicerFinding 'Disco' 'Medio' 'Otra cosa'))
        $blind = @($two[0], (New-JuicerUnreadFinding 'Disco' 'No se ha podido leer la salud de los discos' 'motivo'))
        [void](Update-JuicerAuditState -Findings $two -Now ([datetime]'2026-12-20T10:00:00'))
        Update-JuicerAuditState -Findings $blind -Now ([datetime]'2026-12-21T10:00:00') | Should -Be ''
        # The same gap on both sides is fair.
        Update-JuicerAuditState -Findings $blind -Now ([datetime]'2026-12-22T10:00:00') | Should -BeLike '*lo mismo que la última vez*'
        Update-JuicerAuditState -Findings $two -Now ([datetime]'2026-12-23T10:00:00') | Should -Be ''
        @(Read-JuicerAuditState).Count | Should -Be 4
    }

    It 'guarda sólo las veinte últimas, y un fichero estropeado no molesta' {
        foreach ($i in 1..23) { [void](Update-JuicerAuditState -Findings @(New-JuicerFinding 'Red' 'Medio' 'Algo') -Now ([datetime]'2026-01-01').AddDays($i)) }
        $all = @(Read-JuicerAuditState)
        $all.Count | Should -Be 20
        ([datetime]$all[-1].Date).Day | Should -Be 24
        [IO.File]::WriteAllText((Get-JuicerAuditStatePath), '{ roto')
        Update-JuicerAuditState -Findings @(New-JuicerFinding 'Red' 'Medio' 'Algo') -Now ([datetime]'2026-12-21') | Should -Be ''
        @(Read-JuicerAuditState).Count | Should -Be 1
    }
}

Describe 'Listo para jugar: cómo se arregla cada línea' {
    It 'lo que falta dice qué ajuste lo pone, y sin nombrarlo en el texto para botones' {
        $off = @{ GameMode = $false; HagsConfigured = $false; Windowed = $false; VrrOptimize = $false; MonitorUse = 'VRR'; GameDvr = $true; PlanKind = 'Economizador'; OnBattery = $true; BatterySaver = $true; MonitorHz = 60; MonitorMaxHz = 165; Vbs = $true; Rebar = $false }
        $lines = @(Get-JuicerReadyStatus $off)
        $fixes = @{ modo = 'juegos.modo'; hags = 'juegos.hags'; ventana = 'juegos.ventana'; vrr = 'juegos.vrr'; grabacion = 'juegos.grabacion'; energia = 'energia.plan' }
        foreach ($k in $fixes.Keys) {
            $l = @($lines | Where-Object { $_.Key -eq $k })[0]
            $l.Fix | Should -Be $fixes[$k] -Because $k
            Find-JuicerTweak $l.Fix | Should -Not -BeNullOrEmpty -Because $k
            $l.Plain | Should -Not -BeNullOrEmpty -Because $k
            $l.Plain | Should -Not -BeLike "*$($l.Fix)*" -Because $k
        }
        @($lines | Where-Object { $_.Key -eq 'ahorro' })[0].Open | Should -Be 'ms-settings:batterysaver'
        @($lines | Where-Object { $_.Key -eq 'monitor' })[0].Open | Should -Be 'ms-settings:display-advanced'
        # Security is a decision, not a button; and Win Juicer cannot do the other two.
        foreach ($k in 'vbs', 'rebar', 'bateria') {
            $l = @($lines | Where-Object { $_.Key -eq $k })[0]
            $l | Should -Not -BeNullOrEmpty -Because $k
            $l.Fix | Should -BeNullOrEmpty -Because $k
            $l.Open | Should -BeNullOrEmpty -Because $k
        }
    }

    It 'lo que ya está bien no ofrece nada' {
        $on = @{ GameMode = $true; HagsConfigured = $true; Windowed = $true; VrrOptimize = $true; MonitorUse = 'VRR'; GameDvr = $false; PlanKind = 'Equilibrado'; CpuMax = 100; OnBattery = $false; MonitorHz = 165; MonitorMaxHz = 165; Rebar = $true }
        $lines = @(Get-JuicerReadyStatus $on)
        $lines.Count | Should -BeGreaterThan 7
        @($lines | Where-Object { $_.Fix -or $_.Open }).Count | Should -Be 0
    }

    It 'el procesador limitado lo arregla su reparación, y el plan de Win Juicer no se ofrece donde no conviene' {
        $cap = @(Get-JuicerReadyStatus @{ PlanKind = 'Equilibrado'; CpuMax = 80 })[0]
        $cap.Fix | Should -Be 'reparar.turbo'
        $eco = @(Get-JuicerReadyStatus @{ PlanKind = 'Economizador'; OwnPlan = $false })[0]
        $eco.Fix | Should -BeNullOrEmpty
        $eco.Reason | Should -BeLike '*Equilibrado*'
        $eco.Reason | Should -Not -BeLike '*Win Juicer*'
    }

    It 'Resizable BAR: sólo se afirma apagado cuando lo dice NVIDIA' {
        $sure = @(Get-JuicerReadyStatus @{ Rebar = $false })[0]
        $sure.Title | Should -Be 'Resizable BAR desactivado'
        $guess = @(Get-JuicerReadyStatus @{ Rebar = $false; RebarGuess = $true })[0]
        $guess.Title | Should -Be 'Resizable BAR parece desactivado'
        $guess.Reason | Should -BeLike 'Confírmalo en AMD Software, Intel Graphics Software o GPU-Z*'
        @(Get-JuicerReadyStatus @{ Rebar = $true; RebarGuess = $true })[0].Title | Should -Be 'Resizable BAR activado'
    }

    It 'la programación de GPU sólo sale con una gráfica que se sabe que la hace' {
        [void](New-FakeMachine)
        $path = 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
        $known = Get-JuicerGpuTraits 'NVIDIA GeForce RTX 4070'
        $unknown = Get-JuicerGpuTraits 'AMD Radeon RX 6700 XT'
        $unknown.Hags | Should -BeNullOrEmpty
        Get-JuicerHagsConfigured $known | Should -BeNullOrEmpty
        Write-JuicerReg $path 'HwSchMode' 'DWord' 2
        Get-JuicerHagsConfigured $known | Should -BeTrue
        $null -eq (Get-JuicerHagsConfigured $unknown) | Should -BeTrue
        $null -eq (Get-JuicerHagsConfigured (Get-JuicerGpuTraits 'NVIDIA GeForce GTX 970')) | Should -BeTrue
        $null -eq (Get-JuicerHagsConfigured $null) | Should -BeTrue
        Write-JuicerReg $path 'HwSchMode' 'DWord' 1
        Get-JuicerHagsConfigured $known | Should -Be $false
    }

    It 'el ahorro de energía, enchufado, no manda conectar el cargador' {
        $line = { param($State) @(Get-JuicerReadyStatus $State | Where-Object { $_.Key -eq 'ahorro' })[0] }
        $plugged = & $line @{ OnBattery = $false; BatterySaver = $true; Build = 26100 }
        $plugged.Title | Should -Be 'Ahorro de energía activo, aunque estás enchufado'
        $plugged.Reason | Should -Not -BeLike '*cargador*'
        $plugged.Reason | Should -Not -BeLike '*segundo plano*'
        $plugged.Open | Should -Be 'ms-settings:batterysaver'
        # From 24H2 it does not turn itself off when charging; before, it does.
        (& $line @{ OnBattery = $true; BatterySaver = $true; Build = 26100 }).Reason | Should -Not -BeLike '*se apaga solo*'
        (& $line @{ OnBattery = $true; BatterySaver = $true; Build = 19045 }).Reason | Should -BeLike '*se apaga solo al cargar*'
    }

    It 'la virtualización apunta al ajuste que de verdad la quita' {
        (@(Get-JuicerReadyStatus @{ Vbs = $true; Hvci = $true })[0]).Reason | Should -BeLike '*seguridad.integridad*'
        $rest = @(Get-JuicerReadyStatus @{ Vbs = $true; Hvci = $false })[0]
        $rest.Reason | Should -BeLike '*seguridad.hipervisor*'
        $rest.Reason | Should -Not -BeLike '*seguridad.integridad*'
        Mock -ModuleName WinJuicer Get-CimInstance { $null }
        $script:Guard = [pscustomobject]@{ VirtualizationBasedSecurityStatus = 2; SecurityServicesRunning = @(1, 2) }
        Mock -ModuleName WinJuicer Get-JuicerDeviceGuard { $script:Guard }
        $on = @(Get-JuicerSecurityAudit | Where-Object { $_.Title -like '*virtualización activa*' })[0]
        # A fact, not a fault: no button, and the setting by its name and not by its id.
        $on.Severity | Should -Be 'Info'
        $on.Fix | Should -Be ''
        $on.Go | Should -Be ''
        $on.Detail | Should -BeLike "*«$((Find-JuicerTweak 'seguridad.integridad').Title)»*"
        $on.Detail | Should -Not -BeLike '*WSL 2*'
        $script:Guard = [pscustomobject]@{ VirtualizationBasedSecurityStatus = 2; SecurityServicesRunning = @(1) }
        $part = @(Get-JuicerSecurityAudit | Where-Object { $_.Title -like '*virtualización activa*' })[0]
        $part.Severity | Should -Be 'Info'
        $part.Fix | Should -Be ''
        $part.Detail | Should -BeLike "*«$((Find-JuicerTweak 'seguridad.hipervisor').Title)»*"
        $part.Detail | Should -BeLike '*WSL 2*'
        # The same words in the diagnosis and in «Listo para jugar», and none of them an id.
        foreach ($hvci in $true, $false) {
            $text = Get-JuicerVbsText $hvci
            Find-JuicerTweak $text.Tweak | Should -Not -BeNullOrEmpty
            $text.Plain | Should -Not -BeLike "*$($text.Tweak)*"
            $line = @(Get-JuicerReadyStatus @{ Vbs = $true; Hvci = $hvci })[0]
            $line.Title | Should -Be $text.Title
            $line.Plain | Should -Be $text.Plain
            $line.Info | Should -BeTrue
        }
        foreach ($id in 'seguridad.integridad', 'seguridad.hipervisor') { (Find-JuicerTweak $id).Cost | Should -Match '(?s)(Riot Vanguard.*modo bajo demanda|modo bajo demanda.*Riot Vanguard)' -Because $id }
    }

    It 'el diagnóstico no manda aplicar lo que el consejero desaconseja' {
        # Every «Alto» or «Medio» of the audit's own text that carries a tweak, against the advice for a PC
        # with everything ordinary.
        $text = -join @(foreach ($name in 'Audit', 'Tuning') { [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) "src/$name.ps1")) })
        $ids = @([regex]::Matches($text, "New-JuicerFinding (?:'[^']+'|\`$area) '(?:Alto|Medio)'[^\n]*? '([a-z]+\.[a-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        $ids | Should -Contain 'juegos.modo'
        $ids | Should -Not -Contain 'seguridad.integridad'
        $ids | Should -Not -Contain 'seguridad.hipervisor'
        $hw = @{
            Cpu = (Get-JuicerCpuTraits); Gpus = @(); RamBytes = [int64]34359738368; Modules = @(); Laptop = $false; OnBattery = $false; ModernStandby = $false
            SystemDisk = @{ Media = 'SSD'; Bus = 'NVMe'; Name = 'Disco' }; Printers = @(); Adapters = @(); Home = $false; Insider = $false; Build = 26100
            OneDrive = @{ Installed = $false; SignedIn = $false; Kfm = $false; Folders = @() }; Edge = $true; Wsl = $false; Docker = $false; GamePass = $false; GameBar = $true
        }
        $advice = Get-JuicerAdvice $hw
        foreach ($id in $ids) { if ($advice[$id]) { $advice[$id].Verdict | Should -Not -Be 'NoRecomendado' -Because $id } }
    }

    It 'lo que falta por aplicar es lo que conviene a este equipo, no el perfil Seguro entero' {
        [void](New-FakeMachine)
        Clear-TestJournal
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Build = 26100 } }
        $script:Suits = @((Find-JuicerTweak 'juegos.modo'))
        Mock -ModuleName WinJuicer Get-JuicerRecommendedTweaks { $script:Suits }
        Write-JuicerReg 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 'DWord' 0
        $f = @(Get-JuicerCatalogAudit | Where-Object { $_.Area -eq 'Ajustes' })
        $f.Count | Should -Be 1
        $f[0].Title | Should -Be '1 ajuste recomendado para este equipo sin aplicar'
        $f[0].Detail | Should -BeLike "$((Find-JuicerTweak 'juegos.modo').Title).*«Aplicar lo recomendado para este equipo»*"
        Mock -ModuleName WinJuicer Get-JuicerRecommendedTweaks { @() }
        @(Get-JuicerCatalogAudit | Where-Object { $_.Area -eq 'Ajustes' }).Count | Should -Be 0
        # Without knowing the PC there is nothing to recommend, and the rest of the part goes on.
        Mock -ModuleName WinJuicer Get-JuicerRecommendedTweaks { throw 'sin datos' }
        @(Get-JuicerCatalogAudit | Where-Object { $_.Area -eq 'Ajustes' }).Count | Should -Be 0
    }

    It 'el hallazgo que nombra una pestaña lleva su botón' {
        (Add-JuicerFindingPlace (New-JuicerFinding 'Portátil' 'Medio' 'x' 'Revisa la pestaña Arranque.')).Go | Should -Be 'TabInicio'
        (Add-JuicerFindingPlace (New-JuicerFinding 'Ajuste fino' 'Info' 'x' 'En la pestaña Ajuste fino: apunta tus valores.')).Go | Should -Be 'TabAjusteFino'
        (Add-JuicerFindingPlace (New-JuicerFinding 'x' 'Info' 'x' 'Está en la pestaña «Mantenimiento».')).Go | Should -Be 'TabMantenimiento'
        (Add-JuicerFindingPlace (New-JuicerFinding 'x' 'Info' 'x' 'Está en la pestaña Arranque.' -Go 'TabRed')).Go | Should -Be 'TabRed'
        (Add-JuicerFindingPlace (New-JuicerFinding 'x' 'Info' 'x' 'Windows arranca despacio.')).Go | Should -Be ''
        # Every tab a finding can send to exists in the window.
        $src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
        $window = [IO.File]::ReadAllText((Join-Path $src 'Gui.ps1'))
        $used = @('TabInicio', 'TabAjusteFino', 'TabMantenimiento', 'TabRed')
        foreach ($name in 'Audit', 'Tuning', 'Hardware', 'Laptop', 'FineTune') {
            $code = [IO.File]::ReadAllText((Join-Path $src "$name.ps1"))
            $used += @([regex]::Matches($code, "'(Tab[A-Z][A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value })
        }
        foreach ($tab in @($used | Select-Object -Unique)) { $window | Should -BeLike "*x:Name=`"$tab`"*" -Because $tab }
    }

    It 'lo que se cambia en Configuración dice qué página abrir, y sólo si hay algo que cambiar' {
        $slow = [pscustomobject]@{ Monitor = 'Uno'; Adapter = 'x'; Primary = $true; Width = 1920; Height = 1080; Hz = 60; MaxHz = 144 }
        $side = [pscustomobject]@{ Monitor = 'Dos'; Adapter = 'x'; Primary = $false; Width = 1920; Height = 1080; Hz = 60; MaxHz = 144 }
        $good = [pscustomobject]@{ Monitor = 'Uno'; Adapter = 'x'; Primary = $true; Width = 1920; Height = 1080; Hz = 144; MaxHz = 144 }
        $f = @(Get-JuicerDisplayFindings @($slow, $side) @() $false | Where-Object { $_.Title -like '*funciona a 60 Hz*' })
        $f.Count | Should -Be 2
        foreach ($x in $f) { $x.Open | Should -Be 'ms-settings:display-advanced' }
        # «Listo para jugar» only knows about the main one.
        $f[0].ReadyKey | Should -Be 'monitor'
        $f[1].ReadyKey | Should -BeNullOrEmpty
        @(Get-JuicerDisplayFindings @($good) @() $false | Where-Object { $_.Open }).Count | Should -Be 0
        @(Get-JuicerSupportFindings (Get-JuicerWindowsSupport 22631 'Core') -Now ([datetime]'2026-12-28'))[0].Open | Should -Be 'ms-settings:windowsupdate'
        (New-JuicerFinding 'x' 'Ok' 'x').Open | Should -Be ''
    }

    It 'un problema que «Listo para jugar» ya ve bien pasa a hecho, y nada más' {
        $hz = New-JuicerFinding 'Pantalla' 'Alto' 'La pantalla funciona a 60 Hz' 'Cámbialo' -Open 'ms-settings:display-advanced'
        $hz.ReadyKey = 'monitor'
        $other = New-JuicerFinding 'Disco' 'Medio' 'Poco espacio'
        $done = @(Update-JuicerFindingsForReady @($hz, $other) @(@{ Key = 'monitor'; Ok = $true; Title = 'x' }))
        $done.Count | Should -Be 2
        $done[0].Severity | Should -Be 'Ok'
        $done[0].Title | Should -Be 'La pantalla funciona a 60 Hz: hecho'
        $done[1].Severity | Should -Be 'Medio'
        # The review is not rewritten, only what is shown.
        $hz.Severity | Should -Be 'Alto'
        foreach ($line in @{ Key = 'monitor'; Ok = $false }, @{ Key = 'modo'; Ok = $true }, @{ Key = 'monitor'; Ok = $true; Info = $true }) {
            @(Update-JuicerFindingsForReady @($hz) @($line))[0].Severity | Should -Be 'Alto'
        }
        @(Update-JuicerFindingsForReady @($hz) $null)[0].Severity | Should -Be 'Alto'
        @(Update-JuicerFindingsForReady $done @(@{ Key = 'monitor'; Ok = $true }))[0].Title | Should -Be 'La pantalla funciona a 60 Hz: hecho'
    }

    It 'los hallazgos que se resuelven en otra pestaña dicen en cuál' {
        (New-JuicerFinding 'Disco' 'Alto' 'x' 'y' -Go 'TabMantenimiento').Go | Should -Be 'TabMantenimiento'
        (New-JuicerFinding 'Disco' 'Ok' 'x').Go | Should -Be ''
        Mock -ModuleName WinJuicer Get-JuicerLastBoot { @{ Total = 60000; Main = 20000; Post = 40000; When = [datetime]'2026-12-27' } }
        Mock -ModuleName WinJuicer Get-JuicerStartupReview { 1..14 | ForEach-Object { @{ Name = "P$_"; Enabled = $true; Verdict = 'Opcional' } } }
        $f = @(Get-JuicerBootAudit)
        @($f | Where-Object { $_.Title -like 'Lo que más tarda*' })[0].Go | Should -Be 'TabInicio'
        @($f | Where-Object { $_.Title -like '14 programas*' })[0].Go | Should -Be 'TabInicio'
        # It may be a hybrid one: it is not called «completo».
        @($f | Where-Object { $_.Title -like 'Último arranque: *' })[0].Go | Should -Be ''
    }
}

Describe 'Lo que no se ha podido revisar se dice' {
    BeforeAll {
        function Get-LogText { $log = Join-Path (Get-JuicerHome) 'registro.log'; if (Test-Path -LiteralPath $log) { [IO.File]::ReadAllText($log) } else { '' } }
        # What Get-CimInstance leaves when Windows answers with an error.
        function New-CimError {
            param([string]$Id)
            New-Object System.Management.Automation.ErrorRecord ((New-Object Exception 'fallo de WMI'), $Id, [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
        }
    }

    BeforeEach { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) 'registro.log') -ErrorAction SilentlyContinue }

    It 'el monitor: una línea en el diagnóstico y el motivo en el registro' {
        Mock -ModuleName WinJuicer Get-JuicerCimOnce { @() }
        Mock -ModuleName WinJuicer Get-JuicerDisplays { @() }
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $false }
        Mock -ModuleName WinJuicer Get-JuicerMonitors { throw 'monitor de prueba roto' }
        $f = @(Get-JuicerGraphicsAudit | Where-Object { $_.Title -eq 'No se ha podido revisar el monitor' })
        $f.Count | Should -Be 1
        $f[0].Area | Should -Be 'Monitor'
        $f[0].Severity | Should -Be 'Info'
        $f[0].Detail | Should -Not -BeLike '*roto*'
        Get-LogText | Should -BeLike '*No se ha podido revisar el monitor: monitor de prueba roto*'
    }

    It 'los discos y los programas de inicio' {
        Mock -ModuleName WinJuicer Get-JuicerDriveMedia { $null }
        Mock -ModuleName WinJuicer Get-JuicerGameLibraries { @() }
        Mock -ModuleName WinJuicer Get-JuicerDiskHealth { throw 'discos de prueba' }
        @(Get-JuicerStorageAudit | Where-Object { $_.Title -eq 'No se ha podido leer la salud de los discos' }).Count | Should -Be 1
        Mock -ModuleName WinJuicer Get-JuicerLastBoot { $null }
        Mock -ModuleName WinJuicer Get-JuicerStartupReview { throw 'inicio de prueba' }
        @(Get-JuicerBootAudit | Where-Object { $_.Title -eq 'No se ha podido revisar lo que arranca con Windows' }).Count | Should -Be 1
        $log = Get-LogText
        $log | Should -BeLike '*discos de prueba*'
        $log | Should -BeLike '*inicio de prueba*'
    }

    It 'la seguridad, salvo que este Windows no tenga esa parte' {
        $script:Failure = New-CimError 'HRESULT 0x80041003,Microsoft.Management.Infrastructure.CimCmdlets.GetCimInstanceCommand'
        Mock -ModuleName WinJuicer Get-JuicerDeviceGuard { throw $script:Failure }
        Mock -ModuleName WinJuicer Get-CimInstance { throw $script:Failure }
        @(Get-JuicerSecurityAudit | Where-Object { $_.Unread }).Count | Should -Be 2
        foreach ($id in 'HRESULT 0x8004100e,X', 'HRESULT 0x80041010,X') {
            $script:Failure = New-CimError $id
            @(Get-JuicerSecurityAudit).Count | Should -Be 0 -Because $id
        }
    }
}

Describe 'Quitar el límite del procesador (reparar.turbo)' {
    It 'está a la carta, en Reparación, y no entra en ningún perfil' {
        $t = Find-JuicerTweak 'reparar.turbo'
        $t.Category | Should -Be 'Reparación'
        $t.Level | Should -Be 0
        foreach ($n in 1..3) { @(Get-JuicerProfile $n | Where-Object { $_.Id -eq 'reparar.turbo' }).Count | Should -Be 0 }
    }

    It 'sube el máximo y enciende el turbo del plan en uso, sólo enchufado, y deshacer lo deja como estaba' {
        $m = New-TurboMachine -Max 80 -Boost 0
        $t = Find-JuicerTweak 'reparar.turbo'
        (Get-JuicerTweakState $t).State | Should -Be 'Pendiente'
        # It has its own line, with the figure, in «Overclock y BIOS».
        @(Get-JuicerCatalogAudit | Where-Object { $_.Fix -eq 'reparar.turbo' }).Count | Should -Be 0
        $r = Invoke-JuicerTweak $t
        $r.Outcome | Should -Be 'Aplicado' -Because $r.Message
        [int]$m.Fake.Ac["$Balanced|$MaxGuid"] | Should -Be 100
        [int]$m.Fake.Ac["$Balanced|$BoostGuid"] | Should -Be 2
        $m.Fake.Active | Should -Be $Balanced
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'reparar.turbo').Outcome | Should -Be 'Deshecho'
        [int]$m.Fake.Ac["$Balanced|$MaxGuid"] | Should -Be 80
        [int]$m.Fake.Ac["$Balanced|$BoostGuid"] | Should -Be 0
        foreach ($k in $m.Fake.Dc.Keys) { [int]$m.Fake.Dc[$k] | Should -Be $(if ($k -like "*$MaxGuid") { 100 } else { 2 }) -Because $k }
        [int]$m.Fake.Ac["$HighPlan|$MaxGuid"] | Should -Be 100
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'sólo toca la mitad que estaba limitada' {
        $m = New-TurboMachine -Max 99 -Boost 4
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.turbo')).Outcome | Should -Be 'Aplicado'
        [int]$m.Fake.Ac["$Balanced|$BoostGuid"] | Should -Be 4
        (Undo-JuicerTweak 'reparar.turbo').Outcome | Should -Be 'Deshecho'
        [int]$m.Fake.Ac["$Balanced|$MaxGuid"] | Should -Be 99
        [int]$m.Fake.Ac["$Balanced|$BoostGuid"] | Should -Be 4
    }

    It 'con otro plan activo, deshacer devuelve lo suyo al de entonces y no cambia el que usas' {
        $m = New-TurboMachine -Max 80 -Boost 0
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.turbo'))
        $m.Fake.Active = $HighPlan
        (Undo-JuicerTweak 'reparar.turbo').Outcome | Should -Be 'Deshecho'
        [int]$m.Fake.Ac["$Balanced|$MaxGuid"] | Should -Be 80
        [int]$m.Fake.Ac["$HighPlan|$MaxGuid"] | Should -Be 100
        $m.Fake.Active | Should -Be $HighPlan
    }

    It 'si aquel plan ya no existe, deshacer termina sin error' {
        $m = New-TurboMachine -Max 80 -Boost 0
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.turbo'))
        $m.Fake.Active = $HighPlan
        $m.Fake.Plans.Remove($Balanced)
        (Undo-JuicerTweak 'reparar.turbo').Outcome | Should -Be 'Deshecho'
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'puesto ya en otro plan, pide deshacerlo antes: si no, se perdería cómo estaba este' {
        $m = New-TurboMachine -Max 80 -Boost 0
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.turbo'))
        $m.Fake.Active = $HighPlan
        $m.Fake.Ac["$HighPlan|$MaxGuid"] = 70
        $s = Get-JuicerTweakState (Find-JuicerTweak 'reparar.turbo')
        $s.State | Should -Be 'NoAplica'
        $s.Reason | Should -BeLike '*otro plan de energía*deshazlo antes*'
        [int]$m.Fake.Ac["$HighPlan|$MaxGuid"] | Should -Be 70
    }

    It 'si Windows no deja leer el límite, no dice que ya esté quitado' {
        [void](New-FakeMachine)
        Clear-TestJournal
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.turbo')).State | Should -Be 'NoAplica'
    }

    It 'con «Economizador», el plan de Win Juicer sólo se ofrece donde conviene' {
        $saver = 'a1841308-3541-4fab-bc81-f71556f20b4a'
        $yes = @(Get-JuicerPowerCapFindings $null $null $saver $true | Where-Object { $_.Title -like '*Economizador*' })[0]
        $yes.Fix | Should -Be 'energia.plan'
        $no = @(Get-JuicerPowerCapFindings $null $null $saver $false | Where-Object { $_.Title -like '*Economizador*' })[0]
        $no.Fix | Should -BeNullOrEmpty
        $no.Detail | Should -BeLike '*Equilibrado*'
        $no.Detail | Should -Not -BeLike '*Win Juicer*'
    }

    It 'dónde conviene el plan de Win Juicer: ni portátiles, ni Modern Standby, ni X3D con la caché en un CCD' {
        Mock -ModuleName WinJuicer Test-JuicerModernStandby { $false }
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $false }
        Mock -ModuleName WinJuicer Get-JuicerCpuInfo { @{ DualCcdX3D = $false } }
        Test-JuicerOwnPlanSuits | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerCpuInfo { @{ DualCcdX3D = $true } }
        Test-JuicerOwnPlanSuits | Should -BeFalse
        Mock -ModuleName WinJuicer Get-JuicerCpuInfo { @{ DualCcdX3D = $false } }
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $true }
        Test-JuicerOwnPlanSuits | Should -BeFalse
    }
}

Describe 'Reinicios de la gráfica' {
    BeforeAll { $script:When = [datetime]'2026-12-20T21:00:00' }

    It 'un cuelgue contado en tres sitios es uno, y su informe repetido al enviarlo también' {
        $id = '11111111-2222-3333-4444-555555555555'
        $one = @(
            @{ Time = $When.AddMinutes(25); Ids = @($id) }
            @{ Time = $When.AddSeconds(4); Ids = @() }
            @{ Time = $When; Ids = @() }
            @{ Time = $When.AddSeconds(40); Ids = @($id) }
        )
        $times = @(Merge-JuicerGpuIncidents $one)
        $times.Count | Should -Be 1
        $times[0] | Should -Be $When
        @(Merge-JuicerGpuIncidents ($one + @{ Time = $When.AddHours(3); Ids = @('99999999-2222-3333-4444-555555555555') })).Count | Should -Be 2
        @(Merge-JuicerGpuIncidents @()).Count | Should -Be 0
    }

    It 'de los informes de error, sólo los de la gráfica' {
        $values = { param($e) @($e.Properties | ForEach-Object { $_.Value }) }
        foreach ($code in '141', '117', '1a8', '1B8') {
            $e = ConvertFrom-JuicerLiveKernelEvent (& $values (New-TestReport $When -Code $code)) $When
            $e.Time | Should -Be $When -Because $code
            $e.Ids | Should -Contain '11111111-2222-3333-4444-555555555555'
        }
        foreach ($code in '144', '15f', '1a1') { ConvertFrom-JuicerLiveKernelEvent (& $values (New-TestReport $When -Code $code)) $When | Should -BeNullOrEmpty -Because $code }
        ConvertFrom-JuicerLiveKernelEvent (& $values (New-TestReport $When -Kind 'APPCRASH')) $When | Should -BeNullOrEmpty
        ConvertFrom-JuicerLiveKernelEvent @() $When | Should -BeNullOrEmpty
    }

    It 'junta el registro del sistema, el del driver de NVIDIA y los informes de error' {
        $script:Logs = @{
            'Display' = @(New-TestEvent $When)
            'nvlddmkm' = @((New-TestEvent ($When.AddSeconds(1))), (New-TestEvent ($When.AddDays(1))))
            'Windows Error Reporting' = @((New-TestReport ($When.AddSeconds(20))), (New-TestReport ($When.AddHours(1))), (New-TestReport ($When.AddDays(2)) -Kind 'APPCRASH'))
        }
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , $script:Logs[[string]$Filter.ProviderName] }
        $g = Get-JuicerGpuIncidents ([datetime]'2026-12-01')
        @($g.Times).Count | Should -Be 2
        @($g.Times)[-1] | Should -Be $When.AddDays(1)
        $g.Complete | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerEvents {
            if ($Filter.ProviderName -eq 'nvlddmkm') { return $null }
            return , $script:Logs[[string]$Filter.ProviderName]
        }
        $h = Get-JuicerGpuIncidents ([datetime]'2026-12-01')
        @($h.Times).Count | Should -Be 1
        $h.Complete | Should -BeFalse
    }

    It 'uno suelto es información; dos, un aviso, y con la fuente entre las causas' {
        $one = @(Get-JuicerStabilityFindings -Tdr 1 -LastTdr $When)
        $one.Count | Should -Be 1
        $one[0].Severity | Should -Be 'Info'
        $one[0].Title | Should -BeLike 'La gráfica se reinició una vez en 30 días (*'
        $two = @(Get-JuicerStabilityFindings -Tdr 2 -LastTdr $When)
        $two[0].Severity | Should -Be 'Medio'
        $two[0].Title | Should -BeLike 'La gráfica se reinició 2 veces en 30 días (la última, *'
        $two[0].Detail | Should -BeLike '*driver*overclock*undervolt*fuente*temperatura*'
    }

    It 'si no se pudo leer algún registro, no da por bueno lo que no ha visto' {
        Mock -ModuleName WinJuicer Get-JuicerEvents { $null }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Modules = @() } }
        $f = @(Get-JuicerStabilityAudit)
        $f.Count | Should -Be 1
        $f[0].Severity | Should -Be 'Info'
        $f[0].Title | Should -Be 'No se pudo leer el registro de eventos del sistema.'
        # Only one of them: what the others say still counts.
        Mock -ModuleName WinJuicer Get-JuicerEvents { if ($Filter.ProviderName -like '*WHEA*') { return $null }; return , @() }
        $f = @(Get-JuicerStabilityAudit)
        $f.Count | Should -Be 1
        $f[0].Title | Should -Be 'No se pudo leer todo el registro de errores'
        @(Get-JuicerStabilityFindings -MemoryOc $true -Incomplete $true)[0].Detail | Should -Not -BeLike '*XMP*'
        @(Get-JuicerStabilityFindings)[0].Severity | Should -Be 'Ok'
    }

    It 'el ajuste fino tampoco dice «sin cuelgues» sin haberlo podido leer' {
        $r = @{ Date = '2026-12-01T10:00:00'; Cpu = ''; Gpu = 'curva 900 mV'; GpuTool = ''; Bios = ''; RamSpeed = 0 }
        @(Get-JuicerTuneCheckFindings $r '' 0 0 -1 $null | Where-Object { $_.Title -like '*cuelgues*' -or $_.Title -like '*reiniciado*' }).Count | Should -Be 0
        @(Get-JuicerTuneCheckFindings $r '' 0 0 0 $null | Where-Object { $_.Title -like 'Sin cuelgues*' }).Count | Should -Be 1
        @(Get-JuicerTuneCheckFindings $r '' 0 0 1 $null | Where-Object { $_.Title -like '*reiniciado una vez*' }).Count | Should -Be 1
    }
}

Describe 'Prueba de conexión' {
    BeforeAll {
        $script:Route = @{ Name = 'Wi-Fi'; Description = 'Tarjeta wifi'; Virtual = $false; Gateway = '192.168.1.1'; Servers = @() }
        function New-ConnectionMachine {
            param([hashtable]$Way = $Route, [hashtable]$Ping = @{})
            $m = New-FakeMachine
            $m.Backend.State.Route = $Way
            foreach ($k in $Ping.Keys) { $m.Backend.State.Ping[$k] = $Ping[$k] }
            [void]$m.Backend.State.Adapters.Add(@{ Guid = '{11111111-AAAA-BBBB-CCCC-000000000009}'; Name = 'Wi-Fi'; Description = 'Tarjeta wifi'; Wireless = $true; LinkSpeed = 1200000000 })
            $m
        }
        function Get-PingCalls {
            param([hashtable]$Machine)
            $Machine.Backend.State.Calls | Where-Object { $_ -like 'ping *' }
        }
        # Forty answers of each at the same instants; Bad, which of them were lost.
        function New-PairedPings {
            param([int[]]$NearBad = @(), [int[]]$FarBad = @(), [double]$Near = 2, [double]$Far = 14)
            @{
                Near = @(for ($i = 0; $i -lt 40; $i++) { if ($i -in $NearBad) { $null } else { $Near } })
                Far  = @(for ($i = 0; $i -lt 40; $i++) { if ($i -in $FarBad) { $null } else { $Far } })
            }
        }
    }

    It 'saca la mediana, la variación y las pérdidas' {
        $s = Get-JuicerPingStats @(10, $null, 14, 12, 12)
        $s.Sent | Should -Be 5
        $s.Received | Should -Be 4
        $s.Lost | Should -Be 1
        $s.LossPct | Should -Be 20
        $s.Median | Should -Be 12
        $s.Jitter | Should -Be 1
        $s.Max | Should -Be 14
        # To the tenth, which is where a cable and a repeater tell each other apart, and with a comma in any Windows.
        (Get-JuicerPingStats @(0.4, 0.6, 0.5, 0.7)).Median | Should -Be 0.6
        Format-JuicerPingStats (Get-JuicerPingStats @(2.3, 2.3, 2.3)) | Should -Be '2,3 ms, varía 0 ms, sin pérdidas'
        Format-JuicerPingStats (Get-JuicerPingStats @(14.3, 14.3, $null)) | Should -Be '14 ms, varía 0 ms, 1 de 3 perdidos'
        $none = Get-JuicerPingStats @($null, $null, $null)
        $none.Sent | Should -Be 3
        $none.Received | Should -Be 0
        $none.Median | Should -BeNullOrEmpty
        (Get-JuicerPingStats $null).Sent | Should -Be 0
    }

    It 'separa lo que pasa en casa de lo que pasa fuera' {
        $home1 = @(Get-JuicerConnectionFindings (New-TestPing 18 9.0 3) (New-TestPing 40 12.0 4) $Route $true)
        @($home1 | Where-Object { $_.Severity -eq 'Medio' }).Count | Should -Be 1
        @($home1 | Where-Object { $_.Title -like '*dentro de casa*' })[0].Detail | Should -BeLike '*wifi*cable*'
        @(Get-JuicerConnectionFindings (New-TestPing 18 9.0 3) (New-TestPing 40 12.0 4) $Route $false | Where-Object { $_.Title -like '*dentro de casa*' })[0].Detail | Should -Not -BeLike '*wifi*'
        $out1 = @(Get-JuicerConnectionFindings (New-TestPing) (New-TestPing 30 14.0 4) $Route $true)
        @($out1 | Where-Object { $_.Severity -eq 'Medio' })[0].Title | Should -Be 'La conexión a internet es irregular'
        # One lost answer is chance.
        $fine = @(Get-JuicerConnectionFindings (New-TestPing 2 0.5 1) (New-TestPing 12 1.5 1) $Route $true)
        @($fine | Where-Object { $_.Severity -eq 'Ok' }).Count | Should -Be 1
        @($fine | Where-Object { $_.Severity -eq 'Medio' }).Count | Should -Be 0
        @($fine | Where-Object { $_.Detail -like '*No es el servidor de tu juego*' }).Count | Should -Be 1
    }

    It 'lo que falla a la vez en los dos es de casa; lo que falla sólo en internet, de fuera; y sólo en el router, no es nada' {
        $p = New-PairedPings -NearBad 5, 6, 20 -FarBad 5, 6, 20
        $pairs = Get-JuicerPingPairs $p.Near $p.Far
        "$($pairs.Both) $($pairs.NearOnly) $($pairs.FarOnly)" | Should -Be '3 0 0'
        (Get-JuicerCalmVerdict (Get-JuicerPingStats $p.Near) (Get-JuicerPingStats $p.Far) $pairs).Id | Should -Be 'Casa'

        $p = New-PairedPings -NearBad 5 -FarBad 9, 10, 11
        (Get-JuicerCalmVerdict (Get-JuicerPingStats $p.Near) (Get-JuicerPingStats $p.Far) (Get-JuicerPingPairs $p.Near $p.Far)).Id | Should -Be 'Fuera'

        # A router that leaves these answers for last. By the totals alone it was taken for a fault at home.
        $p = New-PairedPings -NearBad 5, 6, 20, 21, 30
        $near = Get-JuicerPingStats $p.Near
        $far = Get-JuicerPingStats $p.Far
        $v = Get-JuicerCalmVerdict $near $far (Get-JuicerPingPairs $p.Near $p.Far)
        $v.Id | Should -Be 'Bien'
        $v.Late | Should -BeTrue
        (Get-JuicerCalmVerdict $near $far $null).Id | Should -Be 'Casa'
        $f = @(Get-JuicerConnectionFindings $near $far $Route $true (Get-JuicerPingPairs $p.Near $p.Far))
        @($f | Where-Object { $_.Title -like 'Tu router contesta tarde*lo que pasa por él va bien' })[0].Severity | Should -Be 'Info'
        @($f | Where-Object { $_.Severity -eq 'Medio' }).Count | Should -Be 0
        Get-JuicerPingPairs @($null, $null) @(1, 2) | Should -BeNullOrEmpty
    }

    It 'un router lento pero firme es un aviso, y no una conexión estable' {
        $p = New-PairedPings -Near 18 -Far 32
        $f = @(Get-JuicerConnectionFindings (Get-JuicerPingStats $p.Near) (Get-JuicerPingStats $p.Far) $Route $true (Get-JuicerPingPairs $p.Near $p.Far))
        @($f | Where-Object { $_.Severity -eq 'Bajo' })[0].Title | Should -Be 'Tu router tarda 18 ms en contestar'
        @($f | Where-Object { $_.Severity -eq 'Ok' }).Count | Should -Be 0
    }

    It 'por cable no manda a cambiar el cable si puede haber un repetidor, y con uno dicho dice lo suyo' {
        $bad = @((New-TestPing 18 9.0 3), (New-TestPing 40 12.0 4))
        $say = { param($Setup, $Wireless) @(Get-JuicerConnectionFindings $bad[0] $bad[1] $Route $Wireless -Setup $Setup | Where-Object { $_.Title -like '*dentro de casa*' })[0].Detail }
        (& $say '' $false).IndexOf('repetidor') | Should -BeGreaterThan 0
        (& $say '' $false).IndexOf('repetidor') | Should -BeLessThan (& $say '' $false).IndexOf('prueba otro cable')
        & $say 'Router' $false | Should -BeLike 'Estás por cable: prueba otro cable y otro puerto del router.*'
        & $say 'Repetidor' $false | Should -BeLike 'Tu cable sólo llega al repetidor*no en el cable*Mi red*'
        & $say 'Repetidor' $false | Should -Not -BeLike '*otro cable*'
        & $say 'Plc' $false | Should -BeLike '*a la pared, sin regleta*'
        & $say 'Movil' $false | Should -BeLike '*móvil*ventana*'
        # And never another band than 5 GHz, nor that one to who is on it already.
        $on5 = @(Get-JuicerConnectionFindings $bad[0] $bad[1] $Route $true -Band '5 GHz' | Where-Object { $_.Title -like '*dentro de casa*' })[0].Detail
        $on5 | Should -Not -BeLike '*GHz*'
        & $say '' $true | Should -BeLike '*5 GHz en vez de la de 2,4*'
    }

    It 'si este PC estaba usando la línea, no se culpa a nadie más' {
        $m = New-ConnectionMachine
        $p = New-PairedPings -FarBad 9, 10, 11, 12
        $m.Backend.State.Ping['192.168.1.1'] = $p.Near
        $m.Backend.State.Ping['1.1.1.1'] = $p.Far
        $guid = '{11111111-AAAA-BBBB-CCCC-000000000009}'
        $m.Backend.State.Route = @{ Guid = $guid; Name = 'Wi-Fi'; Virtual = $false; Gateway = '192.168.1.1'; Servers = @() }
        # 80 MB in the eight seconds of the test.
        $m.Backend.State.NetBytes[$guid] = @(@{ In = 0; Out = 0; InErrors = 0 }, @{ In = 80000000; Out = 1000; InErrors = 0 })
        $m.Backend.State.Downloading = $true
        $r = Invoke-JuicerConnectionTest
        $busy = @($r.Findings | Where-Object { $_.Severity -eq 'Medio' })
        $busy.Count | Should -Be 1
        $busy[0].Title | Should -BeLike 'Este PC estaba usando internet durante la prueba (* Mb/s de bajada, 0 Mb/s de subida)'
        $busy[0].Detail | Should -BeLike '*Windows está descargando actualizaciones*'

        # Not using it, that is said too.
        $m.Backend.State.Turns.Clear()
        $m.Backend.State.NetBytes[$guid] = @(@{ In = 0; Out = 0; InErrors = 0 }, @{ In = 3000; Out = 1000; InErrors = 0 })
        $r = Invoke-JuicerConnectionTest
        @($r.Findings | Where-Object { $_.Title -eq 'La conexión a internet es irregular' })[0].Detail | Should -BeLike '*Este PC no estaba descargando nada; mira los demás aparatos*'
    }

    It 'un router que no contesta no es un router que pierde' {
        $m = New-ConnectionMachine -Ping @{ '1.1.1.1' = @(12, 13, 12, 12, 13, 12) }
        $r = Invoke-JuicerConnectionTest
        @($r.Findings | Where-Object { $_.Title -eq 'Tu router no responde a esta prueba' })[0].Severity | Should -Be 'Info'
        @($r.Findings | Where-Object { $_.Severity -eq 'Medio' }).Count | Should -Be 0
        @($r.Findings | Where-Object { $_.Severity -eq 'Ok' }).Count | Should -Be 1
        $r.Internet.Median | Should -Be 12
        @(Get-PingCalls $m) | Should -Be @('ping 192.168.1.1', 'ping 1.1.1.1')
    }

    It 'sin respuesta de nadie, o sólo del router, lo dice sin dar por seguro un corte' {
        [void](New-ConnectionMachine)
        $none = Invoke-JuicerConnectionTest
        @($none.Findings | Where-Object { $_.Title -eq 'No ha respondido nadie a la prueba' }).Count | Should -Be 1
        @($none.Findings | Where-Object { $_.Severity -eq 'Ok' }).Count | Should -Be 0
        [void](New-ConnectionMachine -Ping @{ '192.168.1.1' = @(1, 2, 1, 1, 2) })
        $near = Invoke-JuicerConnectionTest
        @($near.Findings | Where-Object { $_.Title -like 'Internet (1.1.1.1) no ha respondido, y tu router sí' })[0].Detail | Should -BeLike '*Si las páginas se abren, algo bloquea esta prueba*'
    }

    It 'por una VPN no se pregunta al router' {
        $m = New-ConnectionMachine -Way @{ Name = 'WireGuard'; Virtual = $true; Gateway = '10.0.0.1'; Servers = @() } -Ping @{ '1.1.1.1' = @(30, 31, 30, 32, 30) }
        $r = Invoke-JuicerConnectionTest
        $r.Router | Should -BeNullOrEmpty
        @(Get-PingCalls $m) | Should -Be @('ping 1.1.1.1')
        @($r.Findings | Where-Object { $_.Title -like 'Tu conexión sale por «WireGuard»*' }).Count | Should -Be 1
        @($r.Findings | Where-Object { $_.Title -like '*router*' }).Count | Should -Be 0
    }

    It 'sin saber la dirección del router, no dice que no responde' {
        foreach ($way in $null, @{ Name = 'Wi-Fi'; Virtual = $false; Gateway = '0.0.0.0'; Servers = @() }, @{ Name = 'Wi-Fi'; Virtual = $false; Gateway = 'fe80::1'; Servers = @() }) {
            $m = New-ConnectionMachine -Ping @{ '1.1.1.1' = @(12, 13, 12, 12, 13) }
            $m.Backend.State.Route = $way
            $r = Invoke-JuicerConnectionTest
            @(Get-PingCalls $m) | Should -Be @('ping 1.1.1.1')
            @($r.Findings | Where-Object { $_.Title -eq 'Tu router no responde a esta prueba' }).Count | Should -Be 0
            @($r.Findings | Where-Object { $_.Title -eq 'No se ha podido medir hasta tu router' }).Count | Should -Be 1
        }
    }

    It 'antes de empezar dice a quién pregunta, y no pregunta a nadie más' {
        $m = New-ConnectionMachine -Ping @{ '1.1.1.1' = @(12, 13, 12, 12, 13); '192.168.1.1' = @(1, 1, 1, 1, 1) }
        $notice = Get-JuicerConnectionNotice
        $notice | Should -BeLike '*router*1.1.1.1*Cloudflare*No envía ningún dato tuyo*'
        $script:Said = @()
        [void](Invoke-JuicerConnectionTest -OnStatus { param($Text) $script:Said += $Text })
        $script:Said.Count | Should -Be 2
        foreach ($c in (Get-PingCalls $m)) { $c -in 'ping 192.168.1.1', 'ping 1.1.1.1' | Should -BeTrue -Because $c }
    }

    It 'el diagnóstico de siempre no la hace por su cuenta' {
        $m = New-ConnectionMachine -Ping @{ '1.1.1.1' = @(12, 13) }
        Mock -ModuleName WinJuicer Get-JuicerHardwareProfile { @{ Adapters = @() } }
        [void](Get-JuicerNetworkAudit)
        @(Get-PingCalls $m).Count | Should -Be 0
    }
}

Describe 'La pantalla de un portátil no tiene menú' {
    It 'sabe qué conexiones son internas' {
        foreach ($t in 2147483648, -2147483648, 11, 13, 6) { Test-JuicerInternalOutput $t | Should -BeTrue -Because $t }
        # HDMI, external DisplayPort, wireless, and not knowing.
        foreach ($t in 5, 10, 15, $null) { Test-JuicerInternalOutput $t | Should -BeFalse -Because "$t" }
    }

    It 'empareja cada pantalla con su conexión' {
        $c = @(
            [pscustomobject]@{ InstanceName = 'DISPLAY\BOE0A1B\5&2d3b7a1f&0&UID4353_0'; VideoOutputTechnology = [uint32]2147483648 }
            [pscustomobject]@{ InstanceName = 'DISPLAY\GSM5B7F\5&2d3b7a1f&0&UID4354_0'; VideoOutputTechnology = [uint32]5 }
        )
        Test-JuicerInternalDisplay '\\?\DISPLAY#BOE0A1B#5&2d3b7a1f&0&UID4353#{e6f07b5f}' $c | Should -BeTrue
        Test-JuicerInternalDisplay '\\?\DISPLAY#GSM5B7F#5&2d3b7a1f&0&UID4354#{e6f07b5f}' $c | Should -BeFalse
        Test-JuicerInternalDisplay '\\?\DISPLAY#OTRO123#5&2d3b7a1f&0&UID1#{e6f07b5f}' $c | Should -BeFalse
        Test-JuicerInternalDisplay '' $c | Should -BeFalse
        Test-JuicerInternalDisplay '\\?\DISPLAY#BOE0A1B#5&2d3b7a1f&0&UID4353#{e6f07b5f}' @() | Should -BeFalse
        [void](New-FakeMachine)
        Mock -ModuleName WinJuicer Get-JuicerDisplays { [pscustomobject]@{ Monitor = 'Panel'; MonitorId = '\\?\DISPLAY#BOE0A1B#5&1&0&UID1#{x}'; Hz = 165; MaxHz = 165; ExactHz = 165.0; Primary = $true; RefreshRates = @(165) } }
        Mock -ModuleName WinJuicer Get-JuicerCimOnce { [pscustomobject]@{ InstanceName = 'DISPLAY\BOE0A1B\5&1&0&UID1_0'; VideoOutputTechnology = [uint32]11 } }
        @(Get-JuicerMonitors)[0].Internal | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerCimOnce { throw 'WMI no responde' }
        @(Get-JuicerMonitors)[0].Internal | Should -BeFalse
    }

    It 'no manda buscar nada en un menú que no existe' {
        foreach ($vrr in @{ Min = 48; Max = 165; Kind = 'FreeSync' }, $null) {
            foreach ($mode in 'Automatico', 'VRR', 'Fijo') {
                $f = @(Get-JuicerMonitorFindings @(New-TestPanel $true $vrr $mode) 'NVIDIA')
                $f.Count | Should -BeGreaterThan 0
                @($f | Where-Object { $_.Title -like 'Overdrive*' -or $_.Title -like 'Nitidez*' }).Count | Should -Be 0 -Because $mode
                @($f | Where-Object { "$($_.Title) $($_.Detail)" -match 'menú del (propio )?monitor|su menú' }).Count | Should -Be 0 -Because $mode
            }
        }
        @(Get-JuicerMonitorFindings @(New-TestPanel $true) 'NVIDIA')[0].Detail | Should -BeLike '*En un portátil no hay menú de monitor*'
    }

    It 'en un monitor de verdad siguen los consejos, con salida para un OLED que no se reconoce' {
        $f = @(Get-JuicerMonitorFindings @(New-TestPanel $false) 'NVIDIA')
        $f[0].Detail | Should -BeLike '*en el menú del propio monitor*'
        @($f | Where-Object { $_.Title -like 'Nitidez*' }).Count | Should -Be 1
        @($f | Where-Object { $_.Title -like 'Overdrive*' })[0].Detail | Should -BeLike 'Si tu monitor es OLED, ignora esto*'
    }

    It 'reconoce los OLED de 2025 y no a sus hermanos LCD' {
        foreach ($n in '27GX790A', 'LG 32GX870A-B', '45GX950A', 'MPG 272URX', 'MPG 322URX QD', 'Odyssey G60SF', 'Odyssey G81SF', 'AW3425DW', 'AW2725D', 'AW2725Q', 'AW2725DF') { Test-JuicerOledName $n | Should -BeTrue -Because $n }
        foreach ($n in 'AW3425DWM', 'AW2725DM', 'AW2725QF', 'MAG 322URDF', '27GS850', '32GS85Q', 'Odyssey G60F', 'G81') { Test-JuicerOledName $n | Should -BeFalse -Because $n }
    }
}

Describe 'Antes y después: sin veredictos que no se sostienen' {
    BeforeAll { $script:Before3 = New-TestBoots '2026-10-01T10:00:00' @(30, 31, 32) '2026-09-20T09:00:00' }

    It 'da un veredicto sólo si los arranques de antes y los de ahora no se mezclan' {
        $better = Get-BootLine $Before3 (New-TestBoots '2026-10-05T10:00:00' @(20, 22, 21) '2026-10-02T09:00:00')
        $better.Severity | Should -Be 'Ok'
        $better.Detail | Should -BeLike 'Antes, entre 30 y 32 s en 3 arranques; ahora, entre 20 y 22 s en 3.'
        (Get-BootLine $Before3 (New-TestBoots '2026-10-05T10:00:00' @(40, 42, 41) '2026-10-02T09:00:00')).Severity | Should -Be 'Bajo'
        $same = Get-BootLine $Before3 (New-TestBoots '2026-10-05T10:00:00' @(24, 25, 31) '2026-10-02T09:00:00')
        $same.Severity | Should -Be 'Info'
        $same.Detail | Should -BeLike 'Está dentro de lo que varía de un arranque a otro.*entre 24 y 31 s*'
    }

    It 'con menos de tres arranques dice cuántos faltan' {
        $two = Get-BootLine $Before3 (New-TestBoots '2026-10-05T10:00:00' @(20, 21) '2026-10-02T09:00:00')
        $two.Severity | Should -Be 'Info'
        $two.Detail | Should -BeLike 'Falta un arranque*'
        (Get-BootLine $Before3 (New-TestBoots '2026-10-05T10:00:00' @(, 20) '2026-10-02T09:00:00')).Detail | Should -BeLike 'Faltan 2 arranques*'
    }

    It 'los arranques de antes del cambio no cuentan como de después' {
        $after = New-TestBoots '2026-10-08T10:00:00' @(31, 30, 32, 20, 21) '2026-10-02T09:00:00'
        (Get-BootLine $Before3 $after '2026-10-04T20:00:00').Detail | Should -BeLike 'Falta un arranque*'
        (Get-BootLine $Before3 $after '2026-10-07T20:00:00').Title | Should -BeLike '*todavía sin ningún arranque después de los cambios'
    }

    It 'un arranque rápido no se compara con uno completo' {
        $hybrid = New-TestBoots '2026-10-01T10:00:00' @(12, 12, 13) '2026-09-20T09:00:00' $true
        $full = New-TestBoots '2026-10-05T10:00:00' @(30, 31, 32) '2026-10-02T09:00:00' $false
        $f = Get-BootLine $hybrid $full
        $f.Severity | Should -Be 'Info'
        $f.Title | Should -BeLike '*no son del mismo tipo'
        # Restarting would never give what the first measurement has.
        $f.Detail | Should -BeLike '*sin usar Reiniciar*'
        (Get-BootLine $full (New-TestBoots '2026-10-09T10:00:00' @(20, 21) '2026-10-06T09:00:00' $false)).Detail | Should -BeLike '*Reinicia el equipo*'
        (Get-BootLine $hybrid (New-TestBoots '2026-10-09T10:00:00' @(12, 13) '2026-10-06T09:00:00' $true)).Detail | Should -BeLike 'Falta un arranque*sin usar Reiniciar*'
        # With some of the same kind on both sides, those are the ones that count.
        $mixed = New-TestBoots '2026-10-01T10:00:00' @(12, 12, 13) '2026-09-20T09:00:00' $true
        $mixed.BootSamples = @($mixed.BootSamples) + @(41, 42, 40 | ForEach-Object { @{ Ms = $_ * 1000; Date = '2026-09-15T09:00:00'; Fast = $false } })
        (Get-BootLine $mixed $full).Severity | Should -Be 'Ok'
        # And when the setting itself changed, one line that says so.
        $b = @{ Date = '2026-10-01T10:00:00'; Label = 'Antes'; BootMs = 14000; BootDate = '2026-10-01T09:58:00'; FastStartup = $true }
        $a = @{ Date = '2026-10-02T10:00:00'; Label = 'Medida'; BootMs = 31000; BootDate = '2026-10-02T09:58:00'; FastStartup = $false }
        $lines = @(Compare-JuicerMetrics $b $a | Where-Object { $_.Title -like '*rranque*' })
        $lines.Count | Should -Be 1
        $lines[0].Severity | Should -Be 'Info'
    }

    It 'cambiar Inicio rápido no impide comparar los arranques del mismo tipo' {
        $was = New-TestBoots '2026-10-01T10:00:00' @(40, 41, 42) '2026-09-20T09:00:00' $false
        $was.FastStartup = $true
        $is = New-TestBoots '2026-10-05T10:00:00' @(30, 31, 32) '2026-10-02T09:00:00' $false
        $is.FastStartup = $false
        (Get-BootLine $was $is).Severity | Should -Be 'Ok'
        $two = New-TestBoots '2026-10-05T10:00:00' @(30, 31) '2026-10-02T09:00:00' $false
        $two.FastStartup = $false
        (Get-BootLine $was $two).Detail | Should -BeLike 'Falta un arranque*Reinicia el equipo*'
        # Only hybrid ones to compare with, and no more of them to come: it does not ask for the impossible.
        $hybrid = New-TestBoots '2026-10-01T10:00:00' @(12, 12, 13) '2026-09-20T09:00:00' $true
        $hybrid.FastStartup = $true
        $f = Get-BootLine $hybrid $is
        $f.Title | Should -BeLike '*no son del mismo tipo'
        $f.Detail | Should -BeLike '*no habrá más de ese tipo*«Nueva medida inicial»*'
        $f.Detail | Should -Not -BeLike '*vuelve a medir*'
        # With both kinds in the first measurement, restarting is what gives a comparison.
        $both = New-TestBoots '2026-10-01T10:00:00' @(12, 40, 41) '2026-09-20T09:00:00' $false
        $both.BootSamples[2].Fast = $true
        $one = New-TestBoots '2026-10-05T10:00:00' @(, 13) '2026-10-02T09:00:00' $true
        $one.FastStartup = $false
        (Get-BootLine $both $one).Detail | Should -BeLike '*Reinicia el equipo tres veces*'
    }

    It 'si el Bloc de notas falta en una de las dos medidas, lo dice' {
        $b = @{ Date = '2026-10-01T10:00:00'; Label = 'Antes'; PowerSource = 'AC'; ExplorerMs = 900; NotepadMs = 400 }
        $a = @{ Date = '2026-10-02T10:00:00'; Label = 'Medida'; PowerSource = 'AC'; ExplorerMs = 800 }
        $note = { param($x, $y) @(Compare-JuicerMetrics $x $y | Where-Object { $_.Title -like '*Bloc de notas*' }) }
        $f = & $note $b $a
        @($f).Count | Should -Be 1
        @($f)[0].Title | Should -Be 'El Bloc de notas no se ha podido medir'
        $f = & $note $a $b
        @($f).Count | Should -Be 1
        @($f)[0].Title | Should -Be 'La medida inicial no tiene el tiempo del Bloc de notas'
        $f = & $note $b $b
        @($f).Count | Should -Be 1
        @($f)[0].Title | Should -BeLike 'Abrir el Bloc de notas:*'
    }

    It 'da lo mismo con las medidas leídas del fichero, y una medida antigua cuenta como un arranque' {
        $path = Get-JuicerMetricsPath
        Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
        Save-JuicerMetrics $Before3
        Save-JuicerMetrics (New-TestBoots '2026-10-05T10:00:00' @(20, 22, 21) '2026-10-02T09:00:00')
        $list = @(Read-JuicerMetrics)
        (Get-BootLine $list[0] $list[1]).Severity | Should -Be 'Ok'
        Save-JuicerMetrics (New-TestBoots '2026-10-05T10:00:00' @(, 20) '2026-10-02T09:00:00') -Reset
        @(Read-JuicerMetrics)[0].BootSamples.Count | Should -Be 1
        Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue
        $old = @{ Date = '2026-10-01T10:00:00'; Label = 'Antes'; BootMs = 42000; BootDate = '2026-09-30T09:00:00' }
        $f = Get-BootLine $old (New-TestBoots '2026-10-05T10:00:00' @(20, 22, 21) '2026-10-02T09:00:00')
        $f.Severity | Should -Be 'Info'
        $f.Detail | Should -BeLike 'La medida inicial sólo tiene 1 arranque *'
    }

    It 'de qué tipo fue cada arranque, por la hora del aviso de Windows' {
        $at = [datetime]'2026-12-27T08:00:00'
        $boots = @(@{ Start = $at }, @{ Start = $at.AddDays(-1) }, @{ Start = $at.AddDays(-2) })
        $script:Kinds = @(
            New-TestEvent -Time ($at.AddSeconds(5)) -Values @([uint32]1)
            New-TestEvent -Time ($at.AddDays(-1).AddSeconds(5)) -Values @([uint32]0)
            New-TestEvent -Time ($at.AddHours(-4)) -Values @([uint32]0)
        )
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , $script:Kinds }
        $k = Get-JuicerBootKinds $boots
        $k.Count | Should -Be 3
        $k[0] | Should -BeTrue
        $k[1] | Should -BeFalse
        $null -eq $k[1] | Should -BeFalse
        $null -eq $k[2] | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerEvents { $null }
        $none = Get-JuicerBootKinds $boots
        @($none | Where-Object { $null -ne $_ }).Count | Should -Be 0
    }

    It 'el primer cambio es el primero que sigue puesto desde la medida inicial' {
        [void](New-FakeMachine)
        Clear-TestJournal
        Get-JuicerFirstChange '2020-01-01T00:00:00' | Should -Be ([datetime]'2020-01-01')
        Write-JuicerReg 'HKCU\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 'DWord' 0
        (Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo')).Outcome | Should -Be 'Aplicado'
        $journal = Read-JuicerJournal
        Get-JuicerFirstChange '2020-01-01T00:00:00' | Should -Be ([datetime]$journal[0].AppliedAt)
        Get-JuicerFirstChange '2099-01-01T00:00:00' | Should -Be ([datetime]'2099-01-01')
        [void](Undo-JuicerTweak 'juegos.modo')
    }
}

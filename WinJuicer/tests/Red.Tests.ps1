# The engine of «Mi red» (src/NetTool.ps1): the readings, the network tweaks and their trials, and the watch.
# No test needs a network: the machine is the memory one, and the C# is called against this same PC.

BeforeDiscovery {
    $script:RedOnWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:RedCable = '{11111111-2222-3333-4444-555555555555}'
    $script:RedWifi = '{66666666-2222-3333-4444-555555555555}'
    $script:RedNow = [datetime]'2026-03-20T18:00:00'

    # A machine with an empty journal and nothing kept.
    function New-RedMachine {
        foreach ($f in 'diario.json', 'diario.1.json', 'conexion.json', 'registro.log') { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $f) -Force -ErrorAction SilentlyContinue }
        New-FakeMachine
    }

    # A wired card as its driver describes it. Speed and Eee: the values now, '' when it does not offer that.
    function New-RedNic {
        param([string]$Guid = $script:RedCable, [string]$Description = 'Realtek PCIe GbE Family Controller', [string]$Speed = '0', [string]$Eee = '', [string[]]$Valid = @('0', '1', '2', '3', '4', '6'))
        $n = @{ Guid = $Guid; Description = $Description; Props = @{ '*SpeedDuplex' = @{ Value = $Speed; Valid = $Valid; Default = '0' } } }
        if ($Eee -ne '') { $n.Props['*EEE'] = @{ Value = $Eee; Valid = @('0', '1'); Default = '1' } }
        $n
    }

    # An event of Windows' log, with what it says inside.
    function New-RedEvent {
        param([datetime]$At, [object[]]$Values = @())
        [pscustomobject]@{ TimeCreated = $At; Properties = @($Values | ForEach-Object { [pscustomobject]@{ Value = $_ } }) }
    }

    # The names Windows keeps of the four values of the wifi's saving, in the order given.
    function Set-RedPowerNames {
        param([string[]]$Names = @('Maximum Performance', 'Low Power Saving', 'Medium Power Saving', 'Maximum Power Saving'))
        for ($i = 0; $i -lt $Names.Count; $i++) {
            Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\19cbb8fa-5279-450e-9fac-8a3d5fedd0c1\12bbebe6-58d6-4636-95bb-3217ef867c1a\$i" 'FriendlyName' 'ExpandString' "@%SystemRoot%\system32\powrprof.dll,-$(700 + $i),$($Names[$i])"
        }
    }

    # A block of pings: this many late among a hundred.
    function New-RedBlock {
        param([int]$Late = 0)
        $times = @(for ($i = 0; $i -lt 100; $i++) { if ($i -lt $Late) { 60.0 } else { 4.0 } })
        , $times
    }

    # What a watch gives: ten minutes of an answer every half second, with nobody else using the line. Near and Far:
    # ticks with a bad answer at the router and at internet, @{ tick = ms } ([double]::NaN is lost).
    function New-RedWatch {
        param([hashtable]$Near = @{}, [hashtable]$Far = @{}, [int[]]$Scans = @(), [int]$Ticks = 1200, [int64]$InPerSecond = 1000, [int64]$OutPerSecond = 1000, [switch]$NearSilent, [switch]$FarSilent)
        $n = New-Object 'double[]' $Ticks
        $f = New-Object 'double[]' $Ticks
        for ($i = 0; $i -lt $Ticks; $i++) { $n[$i] = 3; $f[$i] = 15 }
        if ($NearSilent) { for ($i = 0; $i -lt $Ticks; $i++) { $n[$i] = [double]::NaN } }
        if ($FarSilent) { for ($i = 0; $i -lt $Ticks; $i++) { $f[$i] = [double]::NaN } }
        foreach ($k in $Near.Keys) { $n[$k] = $Near[$k] }
        foreach ($k in $Far.Keys) { $f[$k] = $Far[$k] }
        $seconds = [int]($Ticks / 2)
        $ms = [long[]]@(for ($s = 0; $s -le $seconds; $s++) { $s * 1000 })
        @{
            Running = $false; Started = [datetime]'2026-03-20T21:00:00'; IntervalMs = 500; ElapsedMs = $Ticks * 500; Addresses = @('192.168.1.1', '1.1.1.1')
            Series = @{ '192.168.1.1' = $n; '1.1.1.1' = $f }; Scans = [long[]]$Scans; ScansHeard = $true
            Bytes = @{ Ms = $ms; In = [long[]]@($ms | ForEach-Object { $_ / 1000 * $InPerSecond }); Out = [long[]]@($ms | ForEach-Object { $_ / 1000 * $OutPerSecond }) }
        }
    }

    function Set-RedWatches {
        param([object[]]$Watches)
        $json = @{ Version = 1; Networks = @{ abc = @{ Name = 'Casa'; Setup = 'Repetidor'; Watches = @($Watches) } } } | ConvertTo-Json -Depth 6
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'conexion.json'), $json, (New-Object Text.UTF8Encoding $false))
    }
}

AfterAll {
    Remove-Item -LiteralPath $env:WINJUICER_HOME -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Mi red: lo que se calcula' {
    It 'cuánto usa este PC la línea: parado, bajando, sólo subiendo y sin saberlo' {
        (Get-JuicerLineUse @{ In = 1000; Out = 1000 } @{ In = 26000; Out = 26000 } 10).Busy | Should -BeFalse
        $down = Get-JuicerLineUse @{ In = 0; Out = 0 } @{ In = 12500000; Out = 0 } 10
        $down.Busy | Should -BeTrue
        $down.DownMbps | Should -Be 10
        # An upload is what spoils a line the most, and by itself it moves almost nothing down.
        $up = Get-JuicerLineUse @{ In = 0; Out = 0 } @{ In = 10000; Out = 2500000 } 10
        $up.Busy | Should -BeTrue
        $up.UpMbps | Should -Be 2
        # The adapter restarted, or it cannot be read.
        Get-JuicerLineUse @{ In = 5000; Out = 5000 } @{ In = 100; Out = 6000 } 10 | Should -BeNullOrEmpty
        Get-JuicerLineUse $null @{ In = 1; Out = 1 } 10 | Should -BeNullOrEmpty
        Get-JuicerLineUse @{ In = 1; Out = 1 } @{ In = 1; Out = 1 } 0 | Should -BeNullOrEmpty
        Get-JuicerLineUseHint $true | Should -BeLike 'Windows está descargando*'
        Get-JuicerLineUseHint $null | Should -BeLike '*Administrador de tareas*'
    }

    It 'el cable que estropea paquetes: sólo si crecen durante la prueba, y cinco o más' {
        Get-JuicerCableErrorFindings @{ InErrors = 900 } @{ InErrors = 904 } | Should -BeNullOrEmpty
        $f = @(Get-JuicerCableErrorFindings @{ InErrors = 900 } @{ InErrors = 912 })
        $f.Count | Should -Be 1
        $f[0].Title | Should -Be 'Durante la prueba han llegado 12 paquetes estropeados por el cable'
        Get-JuicerCableErrorFindings $null @{ InErrors = 50 } | Should -BeNullOrEmpty
        Get-JuicerCableErrorFindings @{ InErrors = $null } @{ InErrors = 50 } | Should -BeNullOrEmpty
    }

    It 'lo más que da un puerto, según lo que ofrece su driver' {
        ConvertTo-JuicerMaxLinkMbps @('0', '1', '2', '3', '4') | Should -Be 100
        ConvertTo-JuicerMaxLinkMbps @('0', '1', '2', '3', '4', '6') | Should -Be 1000
        ConvertTo-JuicerMaxLinkMbps @('0', '6', '2500') | Should -Be 2500
        ConvertTo-JuicerMaxLinkMbps @('0', '7') | Should -Be 10000
        ConvertTo-JuicerMaxLinkMbps @('0') | Should -BeNullOrEmpty
        ConvertTo-JuicerMaxLinkMbps $null | Should -BeNullOrEmpty
    }

    It 'la banda y el canal, en MHz o en kHz, y nada si no se sabe' {
        ConvertTo-JuicerWifiBand 2437 | Should -Be '2,4 GHz'
        ConvertTo-JuicerWifiBand 5180 | Should -Be '5 GHz'
        ConvertTo-JuicerWifiBand 5180000 | Should -Be '5 GHz'
        ConvertTo-JuicerWifiBand 5955 | Should -Be '6 GHz'
        ConvertTo-JuicerWifiBand 0 | Should -BeNullOrEmpty
        ConvertTo-JuicerWifiBand 60480 | Should -BeNullOrEmpty
        ConvertTo-JuicerWifiChannel 2412 | Should -Be 1
        ConvertTo-JuicerWifiChannel 2484 | Should -Be 14
        ConvertTo-JuicerWifiChannel 5220 | Should -Be 44
        ConvertTo-JuicerWifiChannel 5955 | Should -Be 1
    }

    It 'sólo con el canal: en Windows 10 o con un wifi anterior al 6 basta; si puede ser 6 GHz, no se inventa' {
        Get-JuicerWifiChannelBand -Channel 1 -Phy 10 -Build 19045 | Should -Be '2,4 GHz'
        Get-JuicerWifiChannelBand -Channel 149 -Phy 10 -Build 19045 | Should -Be '5 GHz'
        Get-JuicerWifiChannelBand -Channel 1 -Phy 8 -Build 26100 | Should -Be '2,4 GHz'
        Get-JuicerWifiChannelBand -Channel 44 -Phy 11 -Build 26100 | Should -Be '5 GHz'
        # 1, 37 and 149 are channels of 6 GHz too.
        Get-JuicerWifiChannelBand -Channel 1 -Phy 11 -Build 26100 | Should -BeNullOrEmpty
        Get-JuicerWifiChannelBand -Channel 149 -Phy 11 -Build 26100 | Should -BeNullOrEmpty
        Get-JuicerWifiChannelBand -Channel 6 -Phy 11 -Build 26100 | Should -Be '2,4 GHz'
    }

    It 'cómo está conectado, en una línea, sin lo que no se sabe' {
        Format-JuicerLinkLine (New-FakeLink -Wireless) @{ Band = '5 GHz'; Dbm = -58 } | Should -Be 'Por wifi, en 5 GHz, con señal buena (-58 dBm)'
        Format-JuicerLinkLine (New-FakeLink -Wireless) $null | Should -Be 'Por wifi'
        Format-JuicerLinkLine (New-FakeLink) $null | Should -Be 'Por cable, a 1 Gb/s'
        Format-JuicerLinkLine (New-FakeLink -Over @{ LinkSpeed = 100000000 }) $null | Should -Be 'Por cable, a 100 Mb/s'
        Format-JuicerLinkLine (New-FakeLink -Over @{ LinkSpeed = 2500000000 }) $null | Should -Be 'Por cable, a 2,5 Gb/s'
        Format-JuicerLinkLine $null $null | Should -Be ''
    }

    It 'lo que dice el wifi de sí mismo: poca señal, 2,4 GHz y USB; nunca manda a 6 GHz' {
        $good = @(Get-JuicerWifiFindings @{ Band = '5 GHz'; Channel = 44; Dbm = -52 })
        $good.Count | Should -Be 1
        $good[0].Severity | Should -Be 'Info'
        $good[0].Title | Should -Be 'Wifi: 5 GHz, canal 44, señal -52 dBm'
        $bad = @(Get-JuicerWifiFindings @{ Band = '2,4 GHz'; Channel = 6; Dbm = -78 } -Usb $true)
        @($bad | Where-Object { $_.Severity -eq 'Medio' })[0].Title | Should -Be 'Te llega poca señal (-78 dBm)'
        @($bad | Where-Object { $_.Title -like '*2,4 GHz, la más llena*' }).Count | Should -Be 1
        @($bad | Where-Object { $_.Title -like '*USB*' }).Count | Should -Be 1
        (($good + $bad) | ForEach-Object { "$($_.Title) $($_.Detail)" }) -join ' ' | Should -Not -BeLike '*6 GHz*'
        @(Get-JuicerWifiFindings $null).Count | Should -Be 0
        @(Get-JuicerWifiFindings @{ Band = $null; Channel = $null; Dbm = $null }).Count | Should -Be 0
    }

    It 'con poca señal, a quien ya va por <Setup> no se le manda a comprar un repetidor' -ForEach @(
        @{ Setup = 'Repetidor'; Weak = 'Acerca el PC al repetidor.*'; Five = 'Si tu repetidor tiene 5 GHz*' }
        @{ Setup = 'Mesh'; Weak = 'Acerca el PC al aparato mesh.*'; Five = 'Si tu mesh tiene 5 GHz*' }
        @{ Setup = 'Plc'; Weak = 'Acerca el PC al PLC.*'; Five = 'Si tu PLC tiene 5 GHz*' }
        @{ Setup = 'Movil'; Weak = 'Acerca el móvil al PC.*'; Five = 'Si tu móvil puede compartir en 5 GHz*' }
        @{ Setup = 'Router'; Weak = 'Acércate al router o pon un repetidor*'; Five = 'Si tu router tiene 5 GHz*' }
        @{ Setup = ''; Weak = 'Acércate al router o pon un repetidor*'; Five = 'Si tu router tiene 5 GHz*' }
    ) {
        $f = @(Get-JuicerWifiFindings @{ Band = '2,4 GHz'; Channel = 6; Dbm = -78 } -Setup $Setup)
        @($f | Where-Object { $_.Title -like 'Te llega poca señal*' })[0].Detail | Should -BeLike $Weak
        @($f | Where-Object { $_.Title -like '*2,4 GHz, la más llena*' })[0].Detail | Should -BeLike $Five
    }

    It 'el driver viejo del wifi, con la misma regla que en Portátil' {
        $old = @{ Class = 'NET'; Name = 'Intel(R) Wi-Fi 6 AX201 160MHz'; Manufacturer = 'Intel'; Provider = 'Intel'; Date = [datetime]'2015-01-01' }
        $f = @(Get-JuicerWifiFindings @{ Band = '5 GHz'; Channel = 44; Dbm = -52 } -Drivers @($old) | Where-Object { $_.Title -like 'El driver del Wi-Fi*' })
        $f.Count | Should -Be 1
        $f[0].Area | Should -Be 'Conexión'
    }

    It 'los programas que reparten la red salen con lo que hay que probar, y los demás no' {
        $f = @(Get-JuicerNetworkSuiteFindings @('Killer Intelligence Center', 'Steam', 'ExitLag version 5'))
        $f.Count | Should -Be 2
        $f[0].Title | Should -Be 'Tienes «Killer Intelligence Center», que reparte la conexión entre tus programas'
        $f[1].Title | Should -BeLike 'Tienes «ExitLag version 5»*'
        @(Get-JuicerNetworkSuiteFindings @('Steam')).Count | Should -Be 0
        @(Get-JuicerNetworkSuiteFindings $null).Count | Should -Be 0
    }
}

Describe 'Cable y wifi a la vez' {
    BeforeAll {
        $script:DualWifi = New-FakeLink -Wireless
        $script:DualCable = New-FakeLink -Over @{ LinkSpeed = 100000000; V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 0 } }
        $script:ByWifi = @{ Guid = $script:RedWifi; Name = 'Wi-Fi'; Virtual = $false; Gateway = '192.168.1.1' }
        $script:ByCable = @{ Guid = $script:RedCable; Name = 'Ethernet'; Virtual = $false; Gateway = '192.168.1.1' }
    }

    It 'avisa sólo si se sale por el wifi con un cable que también lleva a internet' {
        $f = @(Get-JuicerDualLinkFindings $ByWifi @($DualWifi, $DualCable))
        $f.Count | Should -Be 1
        $f[0].Title | Should -Be 'Tienes el cable conectado, pero Windows está usando el wifi'
        @(Get-JuicerDualLinkFindings $ByCable @($DualWifi, $DualCable)).Count | Should -Be 0
        @(Get-JuicerDualLinkFindings $ByWifi @($DualWifi)).Count | Should -Be 0
        # A printer or a NAS by cable: no way to the internet.
        @(Get-JuicerDualLinkFindings $ByWifi @($DualWifi, (New-FakeLink -Over @{ V4 = $null }))).Count | Should -Be 0
        @(Get-JuicerDualLinkFindings @{ Name = 'VPN'; Virtual = $true } @($DualWifi, $DualCable)).Count | Should -Be 0
        @(Get-JuicerDualLinkFindings $null $null).Count | Should -Be 0
    }

    It 'el número que se le da al cable cuenta la métrica de la ruta y no depende de la velocidad del wifi' {
        $p = Get-JuicerCableFirstPlan $ByWifi @($DualWifi, $DualCable)
        $p.Skip | Should -Be ''
        @($p.State.Items).Count | Should -Be 1
        $p.State.Items[0].Target | Should -Be 10
        $p.State.Items[0].Metric | Should -Be 35
        $p.State.Items[0].Auto | Should -BeTrue
        # A route of the cable that adds 20: with 10 it would tie with the wifi's 30.
        $heavy = New-FakeLink -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 20 } }
        (Get-JuicerCableFirstPlan $ByWifi @($DualWifi, $heavy)).State.Items[0].Target | Should -Be 5
    }

    It 'con la métrica del wifi puesta a mano por debajo no hay número que valga, y se dice' {
        $low = New-FakeLink -Wireless -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 3; Auto = $false; Route = 0 } }
        $p = Get-JuicerCableFirstPlan $ByWifi @($low, $DualCable)
        $p.State | Should -BeNullOrEmpty
        $p.Skip | Should -BeLike 'La métrica de tu wifi está puesta a mano*'
    }

    It 'IPv6 también, si los dos la tienen' {
        $w6 = New-FakeLink -Wireless -Over @{ V6 = @{ Gateway = 'fe80::1'; Interface = 30; Auto = $true; Route = 0 } }
        $c6 = New-FakeLink -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 0 }; V6 = @{ Gateway = 'fe80::1'; Interface = 40; Auto = $false; Route = 0 } }
        $items = @((Get-JuicerCableFirstPlan $ByWifi @($w6, $c6)).State.Items)
        @($items | ForEach-Object { $_.Family }) | Should -Be @('IPv4', 'IPv6')
        $items[1].Metric | Should -Be 40
        $items[1].Auto | Should -BeFalse
    }
}

Describe 'Los cortes del cable' {
    It 'no cuentan los de un arranque o una suspensión, y los seguidos son el mismo' {
        $boot = [datetime]'2026-03-10T09:00:00'
        $drops = @($boot.AddSeconds(20), [datetime]'2026-03-11T10:00:00', [datetime]'2026-03-11T10:00:08', [datetime]'2026-03-11T10:00:30', [datetime]'2026-03-12T11:00:00')
        $left = @(Select-JuicerLinkDrops -Drops $drops -Quiet @($boot))
        $left.Count | Should -Be 2
        $left[0] | Should -Be ([datetime]'2026-03-11T10:00:00')
        @(Select-JuicerLinkDrops -Drops $null -Quiet $null).Count | Should -Be 0
    }

    It 'dos no son nada; con tres se dice, y sólo a la tarjeta que tiene el fallo se le habla del ajuste' {
        $three = @(1..3 | ForEach-Object { ([datetime]'2026-03-10').AddDays($_) })
        @(Get-JuicerLinkDropFindings $three[0..1] @(New-FakeLink)).Count | Should -Be 0
        $f = @(Get-JuicerLinkDropFindings $three @(New-FakeLink))
        $f[0].Title | Should -Be 'La red por cable se ha cortado 3 veces en dos semanas'
        $f[0].Detail | Should -BeLike 'Prueba otro cable*'
        $f[0].Detail | Should -Not -BeLike '*ahorro de energía*'
        $intel = @(Get-JuicerLinkDropFindings $three @(New-FakeLink -Over @{ Description = 'Intel(R) Ethernet Controller (3) I225-V' }))
        $intel[0].Detail | Should -BeLike '*fallo conocido*actualízalo primero*a unos les sirve y a otros no*'
        @(Get-JuicerLinkDropFindings $null $null).Count | Should -Be 0
    }

    It 'si el cable acaba en un repetidor, no se manda a cambiar de puerto en el router' {
        $three = @(1..3 | ForEach-Object { ([datetime]'2026-03-10').AddDays($_) })
        $detail = { param($Setup) @(Get-JuicerLinkDropFindings $three @(New-FakeLink) -Setup $Setup)[0].Detail }
        foreach ($s in @(@{ Id = 'Repetidor'; Name = 'repetidor' }, @{ Id = 'Mesh'; Name = 'aparato mesh' }, @{ Id = 'Plc'; Name = 'PLC' })) {
            & $detail $s.Id | Should -BeLike "Prueba otro cable entre el PC y el $($s.Name), y mira si el $($s.Name) se apaga o se reinicia solo.*Un reinicio del $($s.Name), o*"
            & $detail $s.Id | Should -Not -BeLike '*router*'
        }
        foreach ($s in '', 'Router', 'NoSe') { & $detail $s | Should -BeLike '*otro puerto del router*Un reinicio del router, o desenchufar tú el cable, también cuenta como corte.' }
    }

    It 'también los apuntan los drivers de Realtek, con el nombre que use cada uno' {
        $null = New-RedMachine
        $script:RedLog = @{
            'rt640x64|1' = @((New-RedEvent ([datetime]'2026-03-15T10:00:00')), (New-RedEvent ([datetime]'2026-03-16T10:00:00')))
            'RTL8167|1' = @((New-RedEvent ([datetime]'2026-03-17T10:00:00')))
            # Starting the driver, which is another number, is no drop.
            'rt640x64|4' = @((New-RedEvent ([datetime]'2026-03-18T10:00:00')))
        }
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @($script:RedLog["$($Filter.ProviderName)|$($Filter.Id)"] | Where-Object { $_ }) }
        $d = Read-JuicerLinkDrops -Now $script:RedNow
        @($d).Count | Should -Be 3
        $d[0] | Should -Be ([datetime]'2026-03-15T10:00:00')
    }

    It 'del registro de Windows: los de la tarjeta por cable, no los del wifi, y los suyos propios tampoco' {
        $m = New-RedMachine
        [void]$m.Backend.State.Nics.Add((New-RedNic))
        # Undoing red.eee restarts the card, and leaves nothing in the journal.
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'registro.log'), "2026-03-18 12:00:00  Deshecho red.eee`r`n", (New-Object Text.UTF8Encoding $false))
        $script:RedLog = @{
            'Microsoft-Windows-NDIS|10400' = @(
                (New-RedEvent ([datetime]'2026-03-15T10:00:00') @('Realtek PCIe GbE Family Controller', '{11111111-2222-3333-4444-555555555555}', 7))
                (New-RedEvent ([datetime]'2026-03-16T10:00:00') @('{11111111-2222-3333-4444-555555555555}'))
                (New-RedEvent ([datetime]'2026-03-17T10:00:00') @('Intel(R) Wi-Fi 6 AX201 160MHz', '{66666666-2222-3333-4444-555555555555}'))
                (New-RedEvent ([datetime]'2026-03-18T12:00:03') @('Realtek PCIe GbE Family Controller #2'))
            )
            'e2fexpress|27' = @((New-RedEvent ([datetime]'2026-03-19T08:00:00')), (New-RedEvent ([datetime]'2026-03-19T09:00:30')))
            'Microsoft-Windows-Power-Troubleshooter|1' = @((New-RedEvent ([datetime]'2026-03-19T09:00:00')))
        }
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @($script:RedLog["$($Filter.ProviderName)|$($Filter.Id)"] | Where-Object { $_ }) }
        $d = Read-JuicerLinkDrops -Now $script:RedNow
        @($d).Count | Should -Be 3
        $d[0] | Should -Be ([datetime]'2026-03-15T10:00:00')
        $d[2] | Should -Be ([datetime]'2026-03-19T08:00:00')
    }

    It 'sin poder leer el registro no es «sin cortes»' {
        $null = New-RedMachine
        Mock -ModuleName WinJuicer Get-JuicerEvents { $null }
        $d = Read-JuicerLinkDrops -Now $script:RedNow
        $null -eq $d | Should -BeTrue
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
        $d = Read-JuicerLinkDrops -Now $script:RedNow
        $null -ne $d | Should -BeTrue
        @($d).Count | Should -Be 0
    }

    It 'si apagar el ahorro ha servido se mira por día, no en total' {
        Get-JuicerEeeVerdict -Before 9 -After 0 -AfterDays 5 | Should -BeNullOrEmpty
        $v = Get-JuicerEeeVerdict -Before 9 -After 1 -AfterDays 7.5
        $v.Helps | Should -BeTrue
        $v.Text | Should -BeLike 'Antes, 9 cortes en 14 días. Desde que lo apagaste, 1 en 7 días.*'
        # Fewer in total, but in half the days: the same as before.
        $same = Get-JuicerEeeVerdict -Before 10 -After 5 -AfterDays 7
        $same.Helps | Should -BeFalse
        $same.Text | Should -BeLike '*no era esto. Deshazlo.'
    }
}

Describe 'Vigilar mientras juego: lo que vio' {
    It 'sin parones, lo dice, y no los inventa por una respuesta suelta' {
        $w = Get-JuicerWatchMoments (New-RedWatch -Far @{ 300 = [double]::NaN; 700 = 900 })
        $w.Total | Should -Be 0
        $w.Minutes | Should -Be 10
        $w.Summary | Should -BeLike 'En 10 minutos no ha habido parones hasta internet.*'
    }

    It 'el router también: es de casa; sólo internet: es de fuera' {
        $lost = [double]::NaN
        $w = Get-JuicerWatchMoments (New-RedWatch -Near @{ 240 = $lost; 241 = $lost; 242 = $lost; 243 = 400 } -Far @{ 240 = $lost; 241 = $lost; 242 = $lost; 243 = 420; 900 = 300; 901 = 280 })
        $w.Total | Should -Be 2
        $w.HomePauses | Should -Be 1
        $w.OutPauses | Should -Be 1
        $w.Moments[0].Kind | Should -Be 'Casa'
        $w.Moments[0].Seconds | Should -Be 2
        $w.Moments[0].WorstMs | Should -Be 420
        $w.Moments[0].Text | Should -Be '21:02 · parón de 2 s, también en tu router: es de tu casa (wifi, repetidor o router)'
        $w.Moments[1].Text | Should -Be '21:07 · parón de 1 s; tu router iba bien: vino de tu router hacia fuera'
        $w.Summary | Should -Be 'En 10 minutos ha habido 2 parones hasta internet: 1 dentro de casa, 1 de tu router hacia fuera.'
    }

    It 'los fallos separados menos de cinco segundos son el mismo momento, y muchos salteados son tirones' {
        $far = @{}
        foreach ($t in 100, 104, 108, 112, 116) { $far[$t] = 250 }
        $w = Get-JuicerWatchMoments (New-RedWatch -Far $far)
        $w.Total | Should -Be 1
        $w.Moments[0].Text | Should -BeLike '*tirones durante 8 s*'
        # Two alone, far apart: nothing.
        (Get-JuicerWatchMoments (New-RedWatch -Far @{ 100 = 250; 108 = 250 })).Total | Should -Be 0
    }

    It 'una respuesta suelta cuenta si falló en los dos sitios a la vez, junto a una búsqueda de redes' {
        $near = @{ 400 = 120 }
        $far = @{ 400 = 140 }
        (Get-JuicerWatchMoments (New-RedWatch -Near $near -Far $far)).Total | Should -Be 0
        $w = Get-JuicerWatchMoments (New-RedWatch -Near $near -Far $far -Scans 202000)
        $w.HomePauses | Should -Be 1
        $w.ScanPauses | Should -Be 1
        $w.Scans | Should -Be 1
        $w.Moments[0].Text | Should -BeLike '*y coincide con una búsqueda de redes wifi'
        $w.Summary | Should -BeLike '*Uno solo puede ser casualidad.*'
        # A search far from it says nothing.
        (Get-JuicerWatchMoments (New-RedWatch -Near @{ 400 = 120; 401 = 120 } -Far @{ 400 = 140; 401 = 140 } -Scans 500000)).ScanPauses | Should -Be 0
    }

    It 'si este PC estaba descargando, se dice eso y no se culpa a nadie' {
        $w = Get-JuicerWatchMoments (New-RedWatch -Near @{ 240 = 200; 241 = 200 } -Far @{ 240 = 200; 241 = 200 } -InPerSecond 10625000)
        $w.PcPauses | Should -Be 1
        $w.HomePauses | Should -Be 0
        $w.Moments[0].Text | Should -BeLike '*mientras tu PC descargaba a 85 Mb/s'
        $w = Get-JuicerWatchMoments (New-RedWatch -Far @{ 240 = 200; 241 = 200 } -OutPerSecond 400000) -Limits @{ Down = 20.0; Up = 3.0 }
        $w.Moments[0].Text | Should -BeLike '*mientras tu PC subía datos a 3,2 Mb/s'
    }

    It 'un vídeo no llena la línea: el parón sigue siendo de donde fue, y lo que usaba el PC se dice al lado' {
        # 5 Mb/s, in a watch of a line nobody has measured.
        $bad = @{ 240 = 200; 241 = 200 }
        $w = Get-JuicerWatchMoments (New-RedWatch -Near $bad -Far $bad -InPerSecond 625000)
        $w.PcPauses | Should -Be 0
        $w.HomePauses | Should -Be 1
        $w.Moments[0].Text | Should -BeLike '*, también en tu router: es de tu casa (wifi, repetidor o router) (tu PC usaba 5 Mb/s de bajada)'
        $w = Get-JuicerWatchMoments (New-RedWatch -Far $bad -OutPerSecond 400000)
        $w.OutPauses | Should -Be 1
        $w.Moments[0].Text | Should -BeLike '*vino de tu router hacia fuera (tu PC usaba 3,2 Mb/s de subida)'
        # Almost nothing is not worth a word.
        (Get-JuicerWatchMoments (New-RedWatch -Near $bad -Far $bad)).Moments[0].Text | Should -Not -BeLike '*tu PC*'
        # In a line of 10 Mb/s, those 5 are.
        $slow = Get-JuicerBusyLimits @(@{ Down = @{ Valid = $true; Own = $false; Mbps = 10.0 } })
        $w = Get-JuicerWatchMoments (New-RedWatch -Near $bad -Far $bad -InPerSecond 625000) -Limits $slow
        $w.PcPauses | Should -Be 1
        $w.Moments[0].Text | Should -BeLike '*mientras tu PC descargaba a 5 Mb/s'
    }

    It 'desde cuándo llena este PC la línea: dos quintos de lo mejor que ha dado en la prueba' {
        $none = Get-JuicerBusyLimits $null
        $none.Down | Should -Be 20
        $none.Up | Should -Be 5
        $runs = @(
            @{ Down = @{ Valid = $true; Own = $false; Mbps = 60.0 }; Up = @{ Valid = $true; Own = $false; Mbps = 10.0 } }
            @{ Down = @{ Valid = $true; Own = $false; Mbps = 100.0 }; Up = @{ Valid = $false; Own = $false; Mbps = 500.0 } }
            # One's own download may not have filled it, and what is not there does not count.
            @{ Down = @{ Valid = $true; Own = $true; Mbps = 900.0 }; Up = $null }
            $null
        )
        $l = Get-JuicerBusyLimits $runs
        $l.Down | Should -Be 40
        $l.Up | Should -Be 4
        # A very slow line does not turn a chat into a load.
        $l = Get-JuicerBusyLimits @(@{ Down = @{ Valid = $true; Mbps = 1.0 }; Up = @{ Valid = $true; Mbps = 0.2 } })
        $l.Down | Should -Be 0.5
        $l.Up | Should -Be 0.3
    }

    It 'router mudo: no se sabe de qué lado; internet mudo: se mira el router; los dos: no se ve nada' {
        $w = Get-JuicerWatchMoments (New-RedWatch -NearSilent -Far @{ 240 = 200; 241 = 200 })
        $w.UnknownPauses | Should -Be 1
        $w.HomePauses | Should -Be 0
        $w.Moments[0].Text | Should -BeLike '*no se puede saber de qué lado vino'
        $w = Get-JuicerWatchMoments (New-RedWatch -FarSilent -Near @{ 240 = 200; 241 = 200 })
        $w.HomePauses | Should -Be 1
        $w.Summary | Should -BeLike '*hasta tu router*'
        $w = Get-JuicerWatchMoments (New-RedWatch -FarSilent -NearSilent)
        $w.Answered | Should -BeFalse
        $w.Total | Should -Be 0
        $w.Summary | Should -BeLike 'Ni tu router ni internet contestan*'
        Get-JuicerWatchMoments $null | Should -BeNullOrEmpty
    }

    It 'los ratos sin medir (el PC suspendido) no son parones, y lo lento de siempre tampoco' {
        $far = @{}
        foreach ($t in 200..320) { $far[$t] = -1 }
        (Get-JuicerWatchMoments (New-RedWatch -Far $far -Near $far)).Total | Should -Be 0
        # From half way the line answers in 90 ms for good: that is the new normal within a minute, and one moment.
        $slow = @{}
        foreach ($t in 600..1199) { $slow[$t] = 90 }
        (Get-JuicerWatchMoments (New-RedWatch -Far $slow)).Total | Should -Be 1
    }

    It 'enseña los más largos, por orden de hora, y cuenta todos' {
        $far = @{}
        for ($i = 0; $i -lt 14; $i++) { foreach ($k in 0..($i + 1)) { $far[(60 * $i) + $k] = [double]::NaN } }
        $w = Get-JuicerWatchMoments (New-RedWatch -Far $far) -Max 10
        $w.Total | Should -Be 14
        @($w.Moments).Count | Should -Be 10
        $w.Moments[0].At | Should -BeLessThan $w.Moments[9].At
        ($w.Moments | ForEach-Object { $_.Seconds } | Measure-Object -Minimum).Minimum | Should -Be 3
    }

    It 'lo que se guarda son sólo cifras' {
        $seen = Get-JuicerWatchMoments (New-RedWatch -Near @{ 240 = 200; 241 = 200 } -Far @{ 240 = 200; 241 = 200 })
        $r = ConvertTo-JuicerWatchRecord -Seen $seen -At ([datetime]'2026-03-20T21:00:00') -Wireless $true -Tweak $false -Setup 'Repetidor'
        @($r.Keys | Sort-Object) | Should -Be @('At', 'HomePauses', 'Medium', 'Minutes', 'OutPauses', 'PcPauses', 'ScanPauses', 'Setup', 'Tweak', 'UnknownPauses', 'Wireless')
        $r.Medium | Should -Be 'Wifi'
        $r.Setup | Should -Be 'Repetidor'
        $r.At | Should -Be '2026-03-20T21:00:00'
        $r.HomePauses | Should -Be 1
        ($r | ConvertTo-Json) | Should -Not -Match '192\.168|1\.1\.1\.1'
    }

    It 'con y sin el ajuste se compara por hora, y sólo si las dos duraron diez minutos' {
        $without = @{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 9; ScanPauses = 4; Tweak = $false; Wireless = $true }
        $with = { param($Pauses, $Minutes, $At = '2026-03-19T21:00:00') @{ At = $At; Minutes = $Minutes; HomePauses = $Pauses; ScanPauses = 0; Tweak = $true; Wireless = $true } }
        $c = Compare-JuicerWatches @($without, (& $with 1 60))
        $c.Helps | Should -BeTrue
        $c.Text | Should -BeLike 'Sin el ajuste, 9 parones en 60 minutos; con él, 1 en 60. Es poca muestra*'
        # As many as before in the same time, and more in less: it is of no use.
        (Compare-JuicerWatches @($without, (& $with 8 60))).Helps | Should -BeFalse
        (Compare-JuicerWatches @($without, (& $with 14 20))).Helps | Should -BeFalse
        Compare-JuicerWatches @($without, @{ At = '2026-03-19T21:00:00'; Minutes = 9; HomePauses = 0; Tweak = $true; Wireless = $true }) | Should -BeNullOrEmpty
        Compare-JuicerWatches @($without) | Should -BeNullOrEmpty
        Compare-JuicerWatches $null | Should -BeNullOrEmpty
    }

    It 'con tan pocos parones que puede ser casualidad, ni sirve ni deja de servir: pide otra partida, y las suma' {
        $w = { param($Day, $Pauses, $Minutes, $Tweak, $Wireless = $true) @{ At = "2026-03-${Day}T21:00:00"; Minutes = $Minutes; HomePauses = $Pauses; ScanPauses = 0; Tweak = $Tweak; Wireless = $Wireless } }
        # Three to be expected without the tweak and one seen: that happens by itself one time in five.
        $c = Compare-JuicerWatches @((& $w 10 9 60 $false), (& $w 11 1 20 $true))
        $null -eq $c.Helps | Should -BeTrue
        $c.Text | Should -BeLike '*Con tan pocos no se puede saber si ayuda: vigila otra partida.'
        $null -eq (Compare-JuicerWatches @((& $w 10 2 60 $false), (& $w 11 0 10 $true))).Helps | Should -BeTrue
        # The next one, with the tweak too, settles it.
        $c = Compare-JuicerWatches @((& $w 10 9 60 $false), (& $w 11 1 20 $true), (& $w 12 0 60 $true))
        $c.Helps | Should -BeTrue
        $c.Text | Should -BeLike 'Sin el ajuste, 9 parones en 60 minutos; con él, 1 en 80.*'
        # From five to one is not «no se nota mejora», even if chance cannot be left out; from five to four, it is.
        $c = Compare-JuicerWatches @((& $w 10 5 60 $false), (& $w 11 1 60 $true))
        $null -eq $c.Helps | Should -BeTrue
        $c.Text | Should -Be 'Sin el ajuste, 5 parones en 60 minutos; con él, 1 en 60. Con tan pocos no se puede saber si ayuda: vigila otra partida.'
        (Compare-JuicerWatches @((& $w 10 5 60 $false), (& $w 11 4 60 $true))).Helps | Should -Be $false
        # The last one, by cable: the tweak is of the wifi and says nothing there.
        Compare-JuicerWatches @((& $w 10 9 60 $false), (& $w 11 1 60 $true), (& $w 12 0 60 $true $false)) | Should -BeNullOrEmpty
    }

    It 'el ajuste no se lleva el mérito ni la culpa de haber cambiado de aparato' {
        $w = { param($Day, $Pauses, $Tweak, $Setup) @{ At = "2026-03-${Day}T21:00:00"; Minutes = 60; HomePauses = $Pauses; ScanPauses = 0; Tweak = $Tweak; Wireless = $true; Setup = $Setup } }
        # Without it by the repeater, with it by the router: what changed is not known.
        Compare-JuicerWatches @((& $w 10 9 $false 'Repetidor'), (& $w 11 0 $true 'Router')) | Should -BeNullOrEmpty
        Compare-JuicerWatches @((& $w 10 1 $false 'Router'), (& $w 11 9 $true 'Repetidor')) | Should -BeNullOrEmpty
        # The ones of that same way count, and so do those that do not say it.
        $c = Compare-JuicerWatches @((& $w '09' 9 $false 'Router'), (& $w 10 3 $false 'Repetidor'), (& $w 11 0 $true 'Router'))
        $c.Helps | Should -BeTrue
        $c.Text | Should -BeLike 'Sin el ajuste, 9 parones en 60 minutos; con él, 0 en 60.*'
        foreach ($unknown in '', 'NoSe') { (Compare-JuicerWatches @((& $w 10 9 $false $unknown), (& $w 11 0 $true 'Router'))).Helps | Should -BeTrue -Because $unknown }
    }

    It 'la misma cuenta para todo: más de la mitad de diferencia, y más de lo que varía por azar' {
        Compare-JuicerPauseRate 9 60 1 60 | Should -Be -1
        Compare-JuicerPauseRate 1 60 9 60 | Should -Be 1
        Compare-JuicerPauseRate 0 60 6 60 | Should -Be 1
        # Double, but of so few that it is chance.
        Compare-JuicerPauseRate 4 60 2 60 | Should -Be 0
        Compare-JuicerPauseRate 1 60 0 60 | Should -Be 0
        # Many, and only a third fewer.
        Compare-JuicerPauseRate 90 60 60 60 | Should -Be 0
        # By the hour, not in total.
        Compare-JuicerPauseRate 12 120 6 60 | Should -Be 0
        Compare-JuicerPauseRate 0 60 0 60 | Should -Be 0
        Compare-JuicerPauseRate 5 0 5 60 | Should -Be 0
    }

    It 'las guardadas se leen de todas las redes, y un archivo roto no da ninguna' {
        $null = New-RedMachine
        @(Get-JuicerSavedWatches).Count | Should -Be 0
        Set-RedWatches @(@{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 6; ScanPauses = 4; Tweak = $false; Wireless = $true })
        $w = @(Get-JuicerSavedWatches)
        $w.Count | Should -Be 1
        $w[0].HomePauses | Should -Be 6
        [IO.File]::WriteAllText((Join-Path (Get-JuicerHome) 'conexion.json'), '{ "Networks": ')
        @(Get-JuicerSavedWatches).Count | Should -Be 0
    }
}

Describe 'Ajustes de red: sólo donde hacen falta, y se deshacen del todo' {
    BeforeEach {
        $script:RedM = New-RedMachine
        $script:RedNaps = 0
        Mock -ModuleName WinJuicer Start-Sleep { $script:RedNaps++ }
    }

    It 'ninguno va en un perfil, y los que cortan la red lo dicen' {
        $ids = 'reparar.tarjetared', 'red.eee', 'red.wifiahorro', 'red.cableprimero', 'red.wifiescaneo'
        foreach ($id in $ids) { (Find-JuicerTweak $id).Level | Should -Be 0 -Because $id }
        @(Get-JuicerProfile 3 | Where-Object { $_.Id -in $ids }).Count | Should -Be 0
        foreach ($id in 'reparar.tarjetared', 'red.eee') { (Find-JuicerTweak $id).Cost | Should -BeLike '*Internet se corta unos segundos*' -Because $id }
        # Beside the button of the diagnosis only the gain is shown.
        (Find-JuicerTweak 'reparar.tarjetared').Gain | Should -BeLike '*Internet se corta unos segundos*'
    }

    It 'en un PC sin nada de esto, ninguno aplica' {
        foreach ($id in 'reparar.tarjetared', 'red.eee', 'red.wifiahorro', 'red.cableprimero', 'red.wifiescaneo') {
            $s = Get-JuicerTweakState (Find-JuicerTweak $id)
            $s.State | Should -Be 'NoAplica' -Because $id
            $s.Reason | Should -Not -BeNullOrEmpty -Because $id
        }
    }

    Context 'La velocidad fijada a mano' {
        It 'se ofrece de 10 Mb/s a 1 Gb/s a medias; nunca en automático ni de 1 Gb/s para arriba' {
            $nic = New-RedNic -Valid @('0', '1', '2', '3', '4', '5', '6', '2500')
            [void]$RedM.Backend.State.Nics.Add($nic)
            foreach ($v in '1', '2', '3', '4', '5') {
                $nic.Props['*SpeedDuplex'].Value = $v
                (Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')).State | Should -Be 'Pendiente' -Because $v
            }
            foreach ($v in '0', '6', '2500') {
                $nic.Props['*SpeedDuplex'].Value = $v
                $s = Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')
                $s.State | Should -Be 'NoAplica' -Because $v
                $s.Reason | Should -Be 'Tu tarjeta de red ya negocia la velocidad sola.' -Because $v
            }
        }

        It 'ni si el driver no ofrece automático, ni en una tarjeta que ya no está, ni a distancia' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3' -Valid @('1', '2', '3', '4')))
            (Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')).State | Should -Be 'NoAplica'
            $RedM.Backend.State.Nics.Clear()
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3'))
            [void]$RedM.Backend.State.RemovedAdapters.Add($RedCable)
            (Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')).State | Should -Be 'NoAplica'
            $RedM.Backend.State.RemovedAdapters.Clear()
            $RedM.Backend.State.RemoteSession = $true
            (Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')).Reason | Should -BeLike 'Estás conectado a distancia*'
        }

        It 'se aplica, el diagnóstico lo pedía, y al deshacer vuelve la misma velocidad' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3'))
            $before = Get-MachineSnapshot $RedM
            @(Get-JuicerCatalogAudit | Where-Object { $_.Fix -eq 'reparar.tarjetared' }).Count | Should -Be 1
            (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')).Outcome | Should -Be 'Aplicado'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '0'
            (Get-JuicerTweakState (Find-JuicerTweak 'reparar.tarjetared')).State | Should -Be 'Aplicado'
            (Undo-JuicerTweak 'reparar.tarjetared').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $before
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'si la red no vuelve, pone la velocidad de antes él solo y no queda nada apuntado' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '4'))
            [void]$RedM.Backend.State.LinkBreaks.Add('*SpeedDuplex=0')
            $r = Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')
            $r.Outcome | Should -Be 'Error'
            $r.Message | Should -BeLike '*La red no ha vuelto en automático. Lo he dejado como estaba.*'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '4'
            # It waited the twenty seconds, half a second at a time; and the card is cut twice, not three times.
            $RedNaps | Should -BeGreaterOrEqual 40
            @($RedM.Backend.State.Calls | Where-Object { $_ -like 'nic *' }).Count | Should -Be 2
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'sin cable enchufado no se espera a una conexión que no había' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '4'))
            [void]$RedM.Backend.State.LinkDown.Add($RedCable)
            (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')).Outcome | Should -Be 'Aplicado'
            $RedNaps | Should -Be 0
        }

        It 'si alguien la vuelve a fijar, se ofrece y se vuelve a poner; y al deshacer vuelve la primera' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3'))
            [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared'))
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value = '4'
            # Not from outside: applying it again cuts the network as the first time.
            $RedM.Backend.State.RemoteSession = $true
            $r = Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')
            $r.Outcome | Should -Be 'Error'
            $r.Message | Should -BeLike 'Estás conectado a distancia*'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '4'
            $RedM.Backend.State.RemoteSession = $false
            $r = Invoke-JuicerNetTrial 'reparar.tarjetared'
            $r.Kept | Should -BeTrue
            $r.Detail | Should -BeLike 'Hecho*'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '0'
            (Undo-JuicerTweak 'reparar.tarjetared').Outcome | Should -Be 'Deshecho'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '3'
        }

        It 'con otra tarjeta puesta después no se toca lo que Deshacer no sabría devolver' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3'))
            [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared'))
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Guid '{77777777-2222-3333-4444-555555555555}' -Speed '4'))
            $r = Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')
            $r.Outcome | Should -Be 'Error'
            $r.Message | Should -Be 'Lo aplicaste con otra tarjeta de red. Deshazlo primero y vuelve a aplicarlo.'
            $RedM.Backend.State.Nics[1].Props['*SpeedDuplex'].Value | Should -Be '4'
            (Undo-JuicerTweak 'reparar.tarjetared').Outcome | Should -Be 'Deshecho'
            $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value | Should -Be '3'
            # And now both, with both noted.
            (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared')).Outcome | Should -Be 'Aplicado'
            @($RedM.Backend.State.Nics | ForEach-Object { $_.Props['*SpeedDuplex'].Value }) | Should -Be @('0', '0')
            [void](Undo-JuicerTweak 'reparar.tarjetared')
            @($RedM.Backend.State.Nics | ForEach-Object { $_.Props['*SpeedDuplex'].Value }) | Should -Be @('3', '4')
        }

        It 'deshacer con la tarjeta ya quitada del PC no es un error' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '4'))
            [void](Invoke-JuicerTweak (Find-JuicerTweak 'reparar.tarjetared'))
            [void]$RedM.Backend.State.RemovedAdapters.Add($RedCable)
            (Undo-JuicerTweak 'reparar.tarjetared').Outcome | Should -Be 'Deshecho'
            (Read-JuicerJournal).Count | Should -Be 0
        }
    }

    Context 'El ahorro de energía del cable' {
        BeforeEach {
            $script:RedDrops = @(1..4 | ForEach-Object { New-RedEvent ((Get-Date).AddDays(-$_)) })
            Mock -ModuleName WinJuicer Get-JuicerEvents { if ($Filter.ProviderName -eq 'e2fexpress') { return , $script:RedDrops }; return , @() }
        }

        It 'sin una de esas tarjetas ni se mira el registro de Windows' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Eee '1'))
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).State | Should -Be 'NoAplica'
            Should -Invoke -ModuleName WinJuicer Get-JuicerEvents -Times 0 -Exactly
        }

        It 'con la tarjeta y los cortes, se ofrece, se aplica, recuerda cuántos eran y se deshace' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Description 'Intel(R) Ethernet Controller I226-V' -Eee '1'))
            $before = Get-MachineSnapshot $RedM
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).State | Should -Be 'Pendiente'
            (Invoke-JuicerTweak (Find-JuicerTweak 'red.eee')).Outcome | Should -Be 'Aplicado'
            $RedM.Backend.State.Nics[0].Props['*EEE'].Value | Should -Be '0'
            $j = Read-JuicerJournal
            $j[0].Actions[0].State.Drops | Should -Be 4
            (Undo-JuicerTweak 'red.eee').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $before
        }

        It 'si no hay cortes, si ya está apagado o si el driver no lo ofrece, dice por qué' {
            $nic = New-RedNic -Description 'Intel(R) Ethernet Controller (3) I225-V' -Eee '0'
            [void]$RedM.Backend.State.Nics.Add($nic)
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).Reason | Should -BeLike '*ya está apagado: no es eso.'
            $nic.Props.Remove('*EEE')
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).Reason | Should -BeLike 'Tu driver no deja cambiarlo desde aquí.*'
            $script:RedDrops = @()
            Clear-JuicerQueryCache
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).Reason | Should -Be 'Tu red por cable no se está cortando: no te hace falta.'
            Mock -ModuleName WinJuicer Get-JuicerEvents { $null }
            Clear-JuicerQueryCache
            (Get-JuicerTweakState (Find-JuicerTweak 'red.eee')).Reason | Should -BeLike 'No se ha podido leer*'
        }

        It 'una semana después dice si ha servido, y antes no' {
            [void]$RedM.Backend.State.Nics.Add((New-RedNic -Description 'Intel(R) Ethernet Controller I226-V' -Eee '1'))
            [void](Invoke-JuicerTweak (Find-JuicerTweak 'red.eee'))
            @(Get-JuicerEeeFollowUp -Now (Get-Date).AddDays(3)).Count | Should -Be 0
            $script:RedDrops = @()
            $f = @(Get-JuicerEeeFollowUp -Now (Get-Date).AddDays(10))
            $f.Count | Should -Be 1
            $f[0].Severity | Should -Be 'Ok'
            $script:RedDrops = @(2..8 | ForEach-Object { New-RedEvent ((Get-Date).AddDays($_)) })
            $f = @(Get-JuicerEeeFollowUp -Now (Get-Date).AddDays(10))
            $f[0].Severity | Should -Be 'Medio'
            $f[0].Detail | Should -BeLike 'Antes, 4 cortes en 14 días. Desde que lo apagaste, 7 en *no era esto. Deshazlo.'
        }
    }

    Context 'Menos parones del wifi' {
        BeforeEach {
            Set-FakeNetwork $RedM @(New-FakeLink -Wireless)
            Set-RedWatches @(@{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 3; ScanPauses = 3; Tweak = $false; Wireless = $true })
        }

        It 'sólo se ofrece si una vigilancia por wifi vio dos parones o más en casa' {
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiescaneo')).State | Should -Be 'Pendiente'
            Set-RedWatches @(@{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 1; ScanPauses = 1; Tweak = $false; Wireless = $true })
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiescaneo')).Reason | Should -BeLike 'Haz antes «Vigilar mientras juego»*'
            # Pauses seen by cable are not of the wifi.
            Set-RedWatches @(@{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 9; ScanPauses = 0; Tweak = $false; Wireless = $false })
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiescaneo')).State | Should -Be 'NoAplica'
        }

        It 'por cable, no' {
            Set-FakeNetwork $RedM @(New-FakeLink)
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiescaneo')).Reason | Should -Be 'Este PC no está usando el wifi.'
        }

        It 'se aplica y al deshacer no queda nada' {
            $before = Get-MachineSnapshot $RedM
            (Invoke-JuicerTweak (Find-JuicerTweak 'red.wifiescaneo')).Outcome | Should -Be 'Aplicado'
            $RedM.Backend.State.WifiHelper.Installed | Should -BeTrue
            # Later by cable, it is still there to be undone.
            Set-FakeNetwork $RedM @(New-FakeLink)
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiescaneo')).State | Should -Be 'Aplicado'
            Set-FakeNetwork $RedM @(New-FakeLink -Wireless)
            (Undo-JuicerTweak 'red.wifiescaneo').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $before
        }

        It 'si Windows no deja o el driver no lo admite, no se queda nada: <Name>' -ForEach @(
            @{ Name = 'sin permiso'; Answer = @{ Ok = $false; Error = 5; ReadBack = $false }; Why = '*no deja usar esta función con tu usuario*' }
            @{ Name = 'el driver no'; Answer = @{ Ok = $false; Error = 0; ReadBack = $false }; Why = '*Tu driver de wifi no admite esta función*' }
            @{ Name = 'sin contestar'; Answer = $null; Why = '*No ha contestado a tiempo*' }
        ) {
            $RedM.Backend.State.WifiHelper.Answer = $Answer
            $before = Get-MachineSnapshot $RedM
            $r = Invoke-JuicerTweak (Find-JuicerTweak 'red.wifiescaneo')
            $r.Outcome | Should -Be 'Error'
            $r.Message | Should -BeLike $Why
            Get-MachineSnapshot $RedM | Should -Be $before
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'el script de la tarea se entiende en Windows PowerShell, y al quitar Win Juicer también se va' {
            $text = & (Get-Module WinJuicer) { Get-JuicerWifiHelperScript }
            $bad = $null
            $tokens = $null
            [void][Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$bad)
            @($bad).Count | Should -Be 0
            $text | Should -BeLike '*WinJuicerWifiSinParones*'
            $text | Should -BeLike '*wifi-sin-parones.json*'
            # And its window is fixed with the others' when Windows brings it back.
            (& (Get-Module WinJuicer) { ${function:Repair-JuicerTaskWindows}.ToString() }) | Should -BeLike '*$script:WifiTask*'

            Mock -ModuleName WinJuicer Get-JuicerActiveTasks { return }
            foreach ($f in 'Get-JuicerInstallDir', 'Get-JuicerDownloadRoot', 'Get-JuicerTuneWatchDir') { Mock -ModuleName WinJuicer $f { Join-Path $TestDrive 'no-existe' } }
            Mock -ModuleName WinJuicer Start-JuicerUninstallCleanup { $null = $Command }
            $RedM.Backend.State.WifiHelper.Installed = $true
            @((Get-JuicerUninstallPlan).Tasks | Where-Object { $_.Id -eq 'Wifi' }).Count | Should -Be 1
            $r = Invoke-JuicerUninstall
            $r.Ok | Should -BeTrue -Because $r.Message
            $RedM.Backend.State.WifiHelper.Installed | Should -BeFalse
        }
    }

    It 'los que se prueban midiendo no se aplican sueltos' {
        Set-FakeNetwork $RedM @((New-FakeLink -Wireless), (New-FakeLink -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 0 } }))
        foreach ($id in 'red.wifiahorro', 'red.cableprimero') {
            $r = Invoke-JuicerTweak (Find-JuicerTweak $id)
            $r.Outcome | Should -Be 'NoAplica' -Because $id
            $r.Message | Should -BeLike 'Se prueba desde «Mi red»*' -Because $id
        }
        @($RedM.Backend.State.Calls | Where-Object { $_ -like 'metric *' }).Count | Should -Be 0
    }

    It 'el coste de quitar la ubicación habla del wifi, y ningún mito echa la culpa a internet' {
        (Find-JuicerTweak 'privacidad.ubicacion').Cost | Should -BeLike '*dejan de ver la lista de redes wifi*'
        $myths = @(Get-JuicerMyths)
        @($myths | Where-Object { $_.Why -like '*está en internet, no en tu adaptador*' }).Count | Should -Be 0
        @($myths | Where-Object { $_.Title -like '*(EEE)*' -and $_.Why -like '*I225 e I226*' }).Count | Should -Be 1
        @($myths | Where-Object { $_.Title -like '*WLAN AutoConfig*' -and $_.Why -like '*pide algo parecido al driver*' }).Count | Should -Be 1
    }
}

Describe 'Probar un ajuste de red midiendo' {
    BeforeEach {
        $script:RedM = New-RedMachine
        $script:RedPlan = $RedM.Fake.Active
        $script:RedSaid = New-Object System.Collections.ArrayList
        $script:RedNoted = -1
        $script:RedSay = {
            param($t)
            [void]$script:RedSaid.Add($t)
            if ($t -like '*tramo 1 *') { $script:RedNoted = (Read-JuicerJournal).Count }
        }
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        Set-RedPowerNames
    }

    Context 'El ahorro del wifi' {
        BeforeEach {
            Set-FakeNetwork $RedM @(New-FakeLink -Wireless)
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] = 2
            $RedM.Backend.State.WifiPower["$RedPlan|DC"] = 3
            $script:RedBefore = Get-MachineSnapshot $RedM
        }

        It 'se queda si cada tramo con él va mejor que todos los tramos sin él, y estaba apuntado antes del primero' {
            # Off, on, on, off, on, off, off, on.
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(9, 1, 0, 6, 2, 7, 12, 1 | ForEach-Object { , (New-RedBlock $_) })
            $r = Invoke-JuicerNetTrial 'red.wifiahorro' -OnStatus $RedSay
            $r.Kept | Should -BeTrue
            $r.Title | Should -Be 'Wifi sin ahorro de energía'
            $r.Detail | Should -BeLike '*al menos 6 de cada 100*2 como mucho*'
            $RedNoted | Should -Be 1
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] | Should -Be 0
            $RedM.Backend.State.WifiPower["$RedPlan|DC"] | Should -Be 3
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiahorro')).State | Should -Be 'Aplicado'
            (Undo-JuicerTweak 'red.wifiahorro').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'un empate no es mejor: se deja como estaba' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(3, 2, 0, 6, 3, 7, 12, 1 | ForEach-Object { , (New-RedBlock $_) })
            $r = Invoke-JuicerNetTrial 'red.wifiahorro'
            $r.Kept | Should -BeFalse
            $r.Detail | Should -Be 'Ahorro del wifi: no ha cambiado nada. Lo he dejado como estaba.'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'parar a medias, un router mudo o este PC descargando: sin veredicto y como estaba' {
            $RedM.Backend.State.Ping['192.168.1.1'] = New-RedBlock 0
            $script:RedAsked = 0
            $r = Invoke-JuicerNetTrial 'red.wifiahorro' -ShouldStop { $script:RedAsked++; $script:RedAsked -gt 3 }
            $r.Kept | Should -BeFalse
            $r.Detail | Should -BeLike 'Lo has parado a medias*'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore

            $RedM.Backend.State.Calls.Clear()
            $RedM.Backend.State.NetBytes[$RedWifi] = @(for ($i = 0; $i -lt 30; $i++) { @{ In = [int64]$i * 50000000; Out = [int64]0; InErrors = [int64]0 } })
            $r = Invoke-JuicerNetTrial 'red.wifiahorro'
            $r.Detail | Should -BeLike 'No se ha podido comparar: este PC no ha dejado de usar internet*'
            # The first block and its two repetitions.
            @($RedM.Backend.State.Calls | Where-Object { $_ -eq 'ping 192.168.1.1' }).Count | Should -Be 3
            Get-MachineSnapshot $RedM | Should -Be $RedBefore

            $RedM.Backend.State.NetBytes.Clear()
            $RedM.Backend.State.Ping.Clear()
            (Invoke-JuicerNetTrial 'red.wifiahorro').Detail | Should -BeLike 'Tu router no contesta a esta prueba*'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'si se quita el cargador a medias, para y devuelve el lado que tocó' {
            $RedM.Backend.State.Ping['192.168.1.1'] = New-RedBlock 0
            $RedM.Backend.State.Power = @{ HasBattery = $true; OnBattery = $false }
            $r = Invoke-JuicerNetTrial 'red.wifiahorro' -OnStatus { param($t) if ($t -like '*tramo 3 *') { $script:RedM.Backend.State.Power = @{ HasBattery = $true; OnBattery = $true } } }
            $r.Kept | Should -BeFalse
            $r.Detail | Should -BeLike 'Has enchufado o quitado el cargador*'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'cancelar durante el último tramo también lo deja como estaba, aunque fuera a quedarse' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(9, 1, 0, 6, 2, 7, 12, 1 | ForEach-Object { , (New-RedBlock $_) })
            $script:RedCancel = $false
            $r = Invoke-JuicerNetTrial 'red.wifiahorro' -OnStatus { param($t) if ($t -like '*tramo 8 *') { $script:RedCancel = $true } } -ShouldStop { $script:RedCancel }
            $r.Kept | Should -BeFalse
            $r.Detail | Should -Be 'Lo has parado a medias. Lo he dejado como estaba.'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'volver a aplicarlo con batería repone el lado de la primera vez, y al deshacer no queda nada' {
            $RedM.Backend.State.Power = @{ HasBattery = $true; OnBattery = $false }
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(9, 1, 0, 6, 2, 7, 12, 1 | ForEach-Object { , (New-RedBlock $_) })
            (Invoke-JuicerNetTrial 'red.wifiahorro').Kept | Should -BeTrue
            # Windows puts the plan back, and by then the charger is out.
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] = 2
            $RedM.Backend.State.Power = @{ HasBattery = $true; OnBattery = $true }
            (Get-JuicerTweakState (Find-JuicerTweak 'red.wifiahorro')).State | Should -Be 'Pendiente'
            (Invoke-JuicerTweak (Find-JuicerTweak 'red.wifiahorro')).Outcome | Should -Be 'Aplicado'
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] | Should -Be 0
            $RedM.Backend.State.WifiPower["$RedPlan|DC"] | Should -Be 3
            (Undo-JuicerTweak 'red.wifiahorro').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'el número bueno se busca por su nombre, y sin nombres no se toca nada' {
            Set-RedPowerNames @('Maximum Power Saving', 'Medium Power Saving', 'Low Power Saving', 'Maximum Performance')
            Get-JuicerWifiMaxIndex | Should -Be 3
            Set-RedPowerNames @('Uno', 'Dos', 'Tres', 'Cuatro')
            $r = Invoke-JuicerNetTrial 'red.wifiahorro'
            $r.Kept | Should -BeFalse
            $r.Detail | Should -BeLike 'Windows no dice qué valor es el de máximo rendimiento*'
            Get-JuicerWifiMaxIndex | Should -BeNullOrEmpty
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] | Should -Be 2
        }

        It 'si ya está a máximo rendimiento no hay nada que probar' {
            $RedM.Backend.State.WifiPower["$RedPlan|AC"] = 0
            (Invoke-JuicerNetTrial 'red.wifiahorro').Detail | Should -Be 'Tu wifi ya está a máximo rendimiento.'
        }

        It 'deshacer con el plan ya borrado no es un error' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(9, 1, 0, 6, 2, 7, 12, 1 | ForEach-Object { , (New-RedBlock $_) })
            (Invoke-JuicerNetTrial 'red.wifiahorro').Kept | Should -BeTrue
            $RedM.Fake.Plans.Remove($RedPlan)
            $RedM.Fake.Active = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
            (Undo-JuicerTweak 'red.wifiahorro').Outcome | Should -Be 'Deshecho'
        }
    }

    Context 'El cable antes que el wifi' {
        BeforeEach {
            $script:RedW = New-FakeLink -Wireless
            $script:RedC = New-FakeLink -Over @{ LinkSpeed = 100000000; V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 0 } }
            Set-FakeNetwork $RedM @($RedW, $RedC)
            foreach ($g in $RedCable, $RedWifi) { Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g" 'NameServer' 'String' '1.1.1.3' }
            $script:RedBefore = Get-MachineSnapshot $RedM
        }

        It 'por el cable va mejor: se queda, el DNS no cambia y se deshace' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(@(4.0, 9.0, 4.0, 12.0, $null), @(1.0, 1.2, 1.0, 1.2, 1.0))
            $r = Invoke-JuicerNetTrial 'red.cableprimero' -OnStatus $RedSay
            $r.Kept | Should -BeTrue
            $r.Detail | Should -BeLike 'Ahora sales por el cable. Por el wifi, la respuesta varía * ms y se pierde 1 de 5; por el cable, varía 0,2 ms y no se pierde ninguna.'
            $RedM.Backend.State.Route.Name | Should -Be 'Ethernet'
            $RedC.V4.Interface | Should -Be 10
            foreach ($g in $RedCable, $RedWifi) { (Read-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g" 'NameServer').Value | Should -Be '1.1.1.3' }
            (Get-JuicerTweakState (Find-JuicerTweak 'red.cableprimero')).State | Should -Be 'Aplicado'
            (Undo-JuicerTweak 'red.cableprimero').Outcome | Should -Be 'Deshecho'
            $RedM.Backend.State.Route.Name | Should -Be 'Wi-Fi'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'por el cable va peor (acaba en un repetidor): se deshace y lo dice' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(@(3.0, 3.2, 3.0, 3.1, 3.0), @(6.0, 15.0, 7.0, $null, 22.0))
            $r = Invoke-JuicerNetTrial 'red.cableprimero'
            $r.Kept | Should -BeFalse
            $r.Detail | Should -BeLike 'En tu casa va mejor el wifi que ese cable*'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
            (Read-JuicerJournal).Count | Should -Be 0
        }

        It 'si Windows sigue saliendo por el wifi, se deshace' {
            $RedM.Backend.State.RouteStuck = $true
            $RedM.Backend.State.Ping['192.168.1.1'] = @(3.0, 3.0, 3.0)
            $r = Invoke-JuicerNetTrial 'red.cableprimero'
            $r.Detail | Should -Be 'Windows sigue prefiriendo el wifi. Lo he dejado como estaba.'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'con dos routers distintos se compara hasta internet' {
            $other = New-FakeLink -Over @{ V4 = @{ Gateway = '10.0.0.1'; Interface = 35; Auto = $false; Route = 0 } }
            Set-FakeNetwork $RedM @($RedW, $other)
            $RedM.Backend.State.PingNext['1.1.1.1'] = @(@(14.0, 14.5, 14.0), @(12.0, 12.0, 12.0))
            (Invoke-JuicerNetTrial 'red.cableprimero').Kept | Should -BeTrue
            @($RedM.Backend.State.Calls | Where-Object { $_ -like 'ping *' } | Select-Object -Unique) | Should -Be @('ping 1.1.1.1')
            # A number put by hand comes back as that number, not as automatic.
            (Undo-JuicerTweak 'red.cableprimero').Outcome | Should -Be 'Deshecho'
            $other.V4.Interface | Should -Be 35
            $other.V4.Auto | Should -BeFalse
        }

        It 'cancelar mientras se mide por el cable lo deja como estaba, aunque fuera mejor' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(@(4.0, 9.0, 4.0), @(1.0, 1.0, 1.0))
            $script:RedCancel = $false
            $r = Invoke-JuicerNetTrial 'red.cableprimero' -OnStatus { param($t) if ($t -like '*por el cable*') { $script:RedCancel = $true } } -ShouldStop { $script:RedCancel }
            $r.Kept | Should -BeFalse
            $r.Detail | Should -Be 'Lo has parado a medias. Lo he dejado como estaba.'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'volver a aplicarlo cuando ya se sale por el cable pone el mismo número, y se deshace igual' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(@(4.0, 9.0, 4.0), @(1.0, 1.0, 1.0))
            (Invoke-JuicerNetTrial 'red.cableprimero').Kept | Should -BeTrue
            # Another program changes the number, and the cable still goes first: there is no plan to make now.
            $RedC.V4.Interface = 20
            (Get-JuicerTweakState (Find-JuicerTweak 'red.cableprimero')).State | Should -Be 'Pendiente'
            (Invoke-JuicerTweak (Find-JuicerTweak 'red.cableprimero')).Outcome | Should -Be 'Aplicado'
            $RedC.V4.Interface | Should -Be 10
            (Undo-JuicerTweak 'red.cableprimero').Outcome | Should -Be 'Deshecho'
            Get-MachineSnapshot $RedM | Should -Be $RedBefore
        }

        It 'con el cable desenchufado después, sigue apuntado y no sale como cambiado por otro' {
            $RedM.Backend.State.PingNext['192.168.1.1'] = @(@(4.0, 9.0, 4.0), @(1.0, 1.0, 1.0))
            (Invoke-JuicerNetTrial 'red.cableprimero').Kept | Should -BeTrue
            Set-FakeNetwork $RedM @($RedW)
            (Get-JuicerTweakState (Find-JuicerTweak 'red.cableprimero')).State | Should -Be 'Aplicado'
        }
    }

    It 'los que no se prueban con pings se aplican, y cuentan lo que se puede ver' {
        Set-FakeNetwork $RedM @(New-FakeLink)
        [void]$RedM.Backend.State.Nics.Add((New-RedNic -Speed '3'))
        $r = Invoke-JuicerNetTrial 'reparar.tarjetared' -OnStatus $RedSay
        $r.Kept | Should -BeTrue
        $r.Detail | Should -Be 'Hecho. Tu tarjeta y el router han acordado 1 Gb/s.'
        $RedSaid[0] | Should -Be 'Internet se va a cortar unos segundos…'
        # Asked again, it is not tried again.
        (Invoke-JuicerNetTrial 'reparar.tarjetared').Detail | Should -BeLike 'Ya está puesto*'
    }

    It 'lo que no es de la red no se prueba aquí' {
        { Invoke-JuicerNetTrial 'red.nagle' } | Should -Throw
    }
}

Describe 'Qué ajustes se ofrecen en «Mi red»' {
    BeforeAll {
        # The state HomeNet.ps1 makes, with what the offers use of it.
        function New-RedState {
            param([hashtable]$Link, [string]$Setup = 'Router', [hashtable]$More = @{})
            $s = @{ Link = $Link; Route = $script:RedM.Backend.State.Route; Setup = $Setup; Vpn = $false }
            foreach ($k in $More.Keys) { $s[$k] = $More[$k] }
            $s
        }
    }

    BeforeEach {
        $script:RedM = New-RedMachine
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
        Set-RedPowerNames
        $script:RedW = New-FakeLink -Wireless
        $script:RedC = New-FakeLink
        [void]$RedM.Backend.State.Nics.Add((New-RedNic))
        $RedM.Backend.State.WifiPower["$($RedM.Fake.Active)|AC"] = 2
    }

    It 'por cable y todo en orden, nada: ni los del wifi' {
        Set-FakeNetwork $RedM @($RedC)
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedC 'Repetidor')).Count | Should -Be 0
    }

    It 'por cable con la velocidad fijada, ese; a distancia, con su motivo' {
        Set-FakeNetwork $RedM @($RedC)
        $RedM.Backend.State.Nics[0].Props['*SpeedDuplex'].Value = '3'
        $o = @(Get-JuicerNetTweakOffers -State (New-RedState $RedC))
        @($o | ForEach-Object { $_.Id }) | Should -Be @('reparar.tarjetared')
        $o[0].Trial | Should -BeFalse
        $o[0].Skip | Should -Be ''
        $RedM.Backend.State.RemoteSession = $true
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedC))[0].Skip | Should -BeLike 'Estás conectado a distancia*'
    }

    It 'por cable con cortes y una de esas tarjetas, su ahorro, con la cuenta' {
        Set-FakeNetwork $RedM @($RedC)
        $RedM.Backend.State.Nics.Clear()
        [void]$RedM.Backend.State.Nics.Add((New-RedNic -Description 'Intel(R) Ethernet Controller I226-V' -Eee '1'))
        $script:RedDrops = @(1..5 | ForEach-Object { New-RedEvent ((Get-Date).AddDays(-$_)) })
        Mock -ModuleName WinJuicer Get-JuicerEvents { if ($Filter.ProviderName -eq 'e2fnexpress') { return , $script:RedDrops }; return , @() }
        $o = @(Get-JuicerNetTweakOffers -State (New-RedState $RedC))
        @($o | ForEach-Object { $_.Id }) | Should -Be @('red.eee')
        $o[0].Why | Should -BeLike 'Tu red por cable se ha cortado 5 veces en dos semanas*Internet se corta unos segundos.'
        $o[0].Skip | Should -Be ''
    }

    It 'por wifi, el ahorro, y sin parones vistos no el de las búsquedas; si la medida salió bien, ninguno' {
        Set-FakeNetwork $RedM @($RedW)
        $o = @(Get-JuicerNetTweakOffers -State (New-RedState $RedW 'Repetidor'))
        @($o | ForEach-Object { $_.Id }) | Should -Be @('red.wifiahorro')
        $o[0].Trial | Should -BeTrue
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedW 'Repetidor' @{ Good = $true })).Count | Should -Be 0
        Set-RedWatches @(@{ At = '2026-03-18T21:00:00'; Minutes = 60; HomePauses = 3; ScanPauses = 3; Tweak = $false; Wireless = $true })
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedW 'Repetidor' @{ Good = $true }) | ForEach-Object { $_.Id }) | Should -Be @('red.wifiescaneo')
    }

    It 'por wifi con el cable enchufado, primero el cable' {
        $slow = New-FakeLink -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 35; Auto = $true; Route = 0 } }
        Set-FakeNetwork $RedM @($RedW, $slow)
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedW))[0].Id | Should -Be 'red.cableprimero'
    }

    It 'con una VPN o con el móvil, ninguno; sin conexión, tampoco' {
        Set-FakeNetwork $RedM @($RedW)
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedW 'Movil')).Count | Should -Be 0
        @(Get-JuicerNetTweakOffers -State (New-RedState $RedW 'Router' @{ Vpn = $true })).Count | Should -Be 0
        @(Get-JuicerNetTweakOffers -State @{ Link = $null; Setup = 'NoSe' }).Count | Should -Be 0
        @(Get-JuicerNetTweakOffers -State $null).Count | Should -Be 0
    }
}

# The figures come from the driver as bytes: what each position means is checked with made up ones, and that nothing is read
# past what Windows gives.
Describe 'Lo que dice wlanapi, byte a byte' {
    BeforeAll {
        & (Get-Module WinJuicer) { Initialize-JuicerWlan }
        $script:RedUnknown = [WinJuicer.WlanReading]::Unknown
        function New-RedBytes {
            param([int]$Size, [hashtable]$Values)
            $b = New-Object 'byte[]' $Size
            foreach ($at in $Values.Keys) { [BitConverter]::GetBytes([int]$Values[$at]).CopyTo($b, [int]$at) }
            , $b
        }
    }

    It 'la calidad en tiempo real: banda, ancho, señal y velocidades, en MHz o en kHz' {
        foreach ($unit in 1, 1000) {
            $r = New-Object WinJuicer.WlanReading
            $b = New-RedBytes 40 @{ 0 = 10; 4 = 88; 8 = 866700; 12 = 780000; 20 = 1; 28 = 5220 * $unit; 32 = 80 * $unit; 36 = -58 }
            [WinJuicer.Wlan]::ParseRealtime($b, $r) | Should -BeTrue
            $r.FreqMHz | Should -Be 5220
            $r.WidthMHz | Should -Be 80
            $r.Dbm | Should -Be -58
            $r.Quality | Should -Be 88
            $r.RxKbps | Should -Be 866700
            $r.TxKbps | Should -Be 780000
            $r.Phy | Should -Be 10
        }
    }

    It 'lo que llega a medias o sin sentido se queda sin saber' {
        $r = New-Object WinJuicer.WlanReading
        [WinJuicer.Wlan]::ParseRealtime((New-RedBytes 20 @{ 4 = 88 }), $r) | Should -BeFalse
        $r.Quality | Should -Be $RedUnknown
        # It says that there is a link, and that link does not fit.
        [WinJuicer.Wlan]::ParseRealtime((New-RedBytes 36 @{ 4 = 88; 20 = 1; 28 = 5220 }), $r) | Should -BeTrue
        $r.FreqMHz | Should -Be $RedUnknown
        $r.Dbm | Should -Be $RedUnknown
        [WinJuicer.Wlan]::ParseRealtime((New-RedBytes 40 @{ 4 = 400; 20 = 1; 28 = 60480; 32 = 7; 36 = 12 }), $r) | Should -BeTrue
        $r.Quality | Should -Be $RedUnknown
        $r.FreqMHz | Should -Be $RedUnknown
        $r.WidthMHz | Should -Be $RedUnknown
        $r.Dbm | Should -Be $RedUnknown
        [WinJuicer.Wlan]::ParseConnection((New-RedBytes 580 @{ 576 = 88 }), $r) | Should -BeFalse
        [WinJuicer.Wlan]::ParseChannel((New-RedBytes 4 @{ 0 = 6000 }), $r) | Should -BeFalse
        [WinJuicer.Wlan]::ParseRssi((New-RedBytes 4 @{ 0 = -200 }), $r) | Should -BeFalse
        foreach ($m in 'ParseRealtime', 'ParseConnection', 'ParseChannel', 'ParseRssi') { [WinJuicer.Wlan]::$m([byte[]]$null, $r) | Should -BeFalse -Because $m }
    }

    It 'la conexión de los Windows de antes, el canal y la señal sueltos' {
        $r = New-Object WinJuicer.WlanReading
        [WinJuicer.Wlan]::ParseConnection((New-RedBytes 604 @{ 568 = 8; 572 = 3; 576 = 74; 580 = 433300; 584 = 390000 }), $r) | Should -BeTrue
        $r.Phy | Should -Be 8
        $r.Quality | Should -Be 74
        $r.RxKbps | Should -Be 433300
        $r.TxKbps | Should -Be 390000
        [WinJuicer.Wlan]::ParseChannel((New-RedBytes 4 @{ 0 = 44 }), $r) | Should -BeTrue
        $r.Channel | Should -Be 44
        [WinJuicer.Wlan]::ParseRssi((New-RedBytes 4 @{ 0 = -61 }), $r) | Should -BeTrue
        $r.Dbm | Should -Be -61
    }
}

# Everything against this same PC: no wifi, no answer from the internet and no administrator are needed.
Describe 'Mi red en Windows de verdad' -Tag 'Windows' -Skip:(-not $RedOnWindows) {
    It 'pregunta a dos direcciones a la vez y deja sola a la que no contesta' {
        & (Get-Module WinJuicer) { Initialize-JuicerNetProbe }
        $p = New-Object WinJuicer.NetProbe ([string[]]@('127.0.0.1', 'esto no es una dirección'), 50, 500, 10, 3)
        $p.Start()
        for ($i = 0; $i -lt 300 -and $p.Running; $i++) { Start-Sleep -Milliseconds 50 }
        $p.Running | Should -BeFalse
        $near = $p.Read(0)
        $none = $p.Read(1)
        $near.Length | Should -Be 10
        [WinJuicer.NetMath]::AnyAnswer($near) | Should -BeTrue
        $none.Length | Should -Be 3
        [WinJuicer.NetMath]::AnyAnswer($none) | Should -BeFalse
        $both = & (Get-Module WinJuicer) { Invoke-WinPingPair -Addresses '127.0.0.1', '', '127.0.0.1' -Count 5 -IntervalMs 20 }
        @($both.Keys) | Should -Be @('127.0.0.1')
        @($both['127.0.0.1']).Count | Should -Be 5
        (& (Get-Module WinJuicer) { Invoke-WinPingPair -Addresses '' }).Count | Should -Be 0
    }

    It 'cronometra una conexión sin mandar nada, y un puerto cerrado no contesta' {
        & (Get-Module WinJuicer) { Initialize-JuicerNetProbe }
        $door = New-Object System.Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
        $door.Start()
        $port = $door.LocalEndpoint.Port
        try { [WinJuicer.NetProbe]::Connect('127.0.0.1', $port, 5000) | Should -BeGreaterOrEqual 0 } finally { $door.Stop() }
        [double]::IsNaN([WinJuicer.NetProbe]::Connect('127.0.0.1', $port, 200)) | Should -BeTrue
        [double]::IsNaN([WinJuicer.NetProbe]::Connect('no es una dirección', 443, 200)) | Should -BeTrue
    }

    It 'vigila, se lee mientras tanto y se para' {
        & (Get-Module WinJuicer) { Start-WinNetWatch -Addresses '127.0.0.1' -IntervalMs 100 -MaxMs 60000 -Guid 'ninguno' }
        try {
            $w = $null
            for ($i = 0; $i -lt 300; $i++) {
                $w = & (Get-Module WinJuicer) { Read-WinNetWatch }
                if ($w.Series['127.0.0.1'].Length -ge 3) { break }
                Start-Sleep -Milliseconds 50
            }
            $w.Running | Should -BeTrue
            $w.IntervalMs | Should -Be 100
            $w.ElapsedMs | Should -BeGreaterThan 0
            $w.ScansHeard | Should -BeOfType [bool]
            $w.Series['127.0.0.1'].Length | Should -BeGreaterOrEqual 3
        } finally {
            & (Get-Module WinJuicer) { Stop-WinNetWatch }
        }
        $w = & (Get-Module WinJuicer) { Read-WinNetWatch }
        $w.Running | Should -BeFalse
        (Get-JuicerWatchMoments $w).Answered | Should -BeTrue
        [WinJuicer.NetWatch]::Find('') | Should -BeNullOrEmpty
    }

    It 'la carga compila; sin servidor lo dice, y parar es parar' {
        & (Get-Module WinJuicer) { Initialize-JuicerLineLoad }
        [WinJuicer.LineLoad]::Start($false, [string[]]@('Nadie'), [string[]]@('http://127.0.0.1:1/a http://127.0.0.1:1/b'), 1000, 500)
        for ($i = 0; $i -lt 300 -and [WinJuicer.LineLoad]::Running; $i++) { Start-Sleep -Milliseconds 50 }
        $s = & (Get-Module WinJuicer) { Get-WinLineLoad }
        $s.Running | Should -BeFalse
        $s.Bytes | Should -Be 0
        $s.Source | Should -Be ''
        $s.Error | Should -Not -BeNullOrEmpty
        [WinJuicer.LineLoad]::Start($true, [string[]]@('Nadie'), [string[]]@('http://127.0.0.1:1/a'), 1000, 500)
        & (Get-Module WinJuicer) { Stop-WinLineLoad }
        [WinJuicer.LineLoad]::Running | Should -BeFalse
    }

    # Against a server of our own in this same PC: which source it goes on with, where it stops, and that what it counts as
    # uploaded has really gone out.
    It 'la carga baja y sube de verdad, pasa al siguiente servidor si uno dice que no, y respeta sus topes' {
        if (-not ('WinJuicerTests.TinyServer' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

namespace WinJuicerTests {
    // /no refuses, /corta answers with ten bytes, and the rest gives two million; what is posted to it is counted.
    public sealed class TinyServer {
        readonly TcpListener _door = new TcpListener(IPAddress.Loopback, 0);
        long _received;

        public long Received { get { return Interlocked.Read(ref _received); } }
        public int Port { get { return ((IPEndPoint)_door.LocalEndpoint).Port; } }

        public void Open() { _door.Start(); Go(Accept, null); }
        public void Close() { _door.Stop(); }

        static void Go(ParameterizedThreadStart work, object state) {
            var t = new Thread(work);
            t.IsBackground = true;
            t.Start(state);
        }

        void Accept(object nothing) {
            try { while (true) Go(Serve, _door.AcceptTcpClient()); } catch (Exception) { }
        }

        void Serve(object state) {
            try {
                using (var client = (TcpClient)state) {
                    NetworkStream s = client.GetStream();
                    var buffer = new byte[65536];
                    while (true) {
                        string head = Head(s);
                        if (head.Length == 0) return;
                        long left = 0;
                        foreach (string line in head.Split('\n')) {
                            if (line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase)) left = long.Parse(line.Substring(15).Trim());
                        }
                        while (left > 0) {
                            int got = s.Read(buffer, 0, (int)Math.Min(left, buffer.Length));
                            if (got <= 0) return;
                            left -= got;
                            Interlocked.Add(ref _received, got);
                        }
                        if (head.Contains(" /no ")) { Say(s, "429 Too Many Requests", 0, buffer); continue; }
                        Say(s, "200 OK", head.StartsWith("POST") ? 0 : head.Contains(" /corta ") ? 10 : 2000000, buffer);
                    }
                }
            } catch (Exception) { }
        }

        static string Head(Stream s) {
            var text = new StringBuilder();
            int b;
            while ((b = s.ReadByte()) >= 0) {
                text.Append((char)b);
                if (b == 10 && text.Length >= 4 && text.ToString(text.Length - 4, 4) == "\r\n\r\n") return text.ToString();
            }
            return "";
        }

        static void Say(Stream s, string status, int length, byte[] body) {
            byte[] head = Encoding.ASCII.GetBytes("HTTP/1.1 " + status + "\r\nContent-Length: " + length + "\r\n\r\n");
            s.Write(head, 0, head.Length);
            while (length > 0) {
                int n = Math.Min(length, body.Length);
                s.Write(body, 0, n);
                length -= n;
            }
        }
    }
}
'@
        }
        & (Get-Module WinJuicer) { Initialize-JuicerLineLoad }
        $server = New-Object WinJuicerTests.TinyServer
        $server.Open()
        $root = "http://127.0.0.1:$($server.Port)"
        $wait = {
            for ($i = 0; $i -lt 400 -and [WinJuicer.LineLoad]::Running; $i++) { Start-Sleep -Milliseconds 25 }
            & (Get-Module WinJuicer) { Get-WinLineLoad }
        }
        try {
            [WinJuicer.LineLoad]::Start($false, [string[]]@('Rota', 'Corta', 'Buena'), [string[]]@("$root/no", "$root/corta", "$root/a $root/b"), 3000000, 20000)
            $s = & $wait
            $s.Running | Should -BeFalse
            $s.Source | Should -Be 'Buena'
            $s.Error | Should -Be ''
            $s.Bytes | Should -BeGreaterOrEqual 3000000
            # Each of its eight connections finishes the piece it has in hand; and the ten bytes of the short ones count too.
            $s.Bytes | Should -BeLessThan 3600000

            [WinJuicer.LineLoad]::Start($false, [string[]]@('Rota'), [string[]]@("$root/no"), 3000000, 20000)
            $s = & $wait
            $s.Error | Should -Be 'HTTP 429'
            $s.Source | Should -Be ''

            # By time: the bytes would never end.
            [WinJuicer.LineLoad]::Start($false, [string[]]@('Buena'), [string[]]@("$root/a"), 1000000000000, 200)
            $s = & $wait
            $s.Running | Should -BeFalse
            $s.Bytes | Should -BeGreaterThan 0

            [WinJuicer.LineLoad]::Start($true, [string[]]@('Buena'), [string[]]@("$root/a"), 15000000, 20000)
            $s = & $wait
            $s.Source | Should -Be 'Buena'
            $s.Bytes | Should -BeGreaterOrEqual 15000000
            $server.Received | Should -BeGreaterThan 1000000
        } finally {
            & (Get-Module WinJuicer) { Stop-WinLineLoad }
            $server.Close()
        }
    }

    It 'cada lectura contesta con su forma o con nada, y ninguna lanza' {
        $w = & (Get-Module WinJuicer) { Get-WinWlanInfo }
        if ($null -ne $w) { @($w.Keys | Sort-Object) | Should -Be @('Band', 'Channel', 'Dbm', 'Quality', 'RxMbps', 'TxMbps', 'WidthMHz') }
        $cost = & (Get-Module WinJuicer) { Get-WinLineCost }
        $cost.ContainsKey('Metered') | Should -BeTrue
        $way = & (Get-Module WinJuicer) { Get-WinDnsRoute }
        if ($null -ne $way) { $way.Guid | Should -Match '^(\{[0-9A-Fa-f-]{36}\})?$' }
        $links = & (Get-Module WinJuicer) { Get-WinNetLinks }
        foreach ($l in $links) {
            foreach ($k in 'Guid', 'Name', 'Description', 'IfIndex', 'Wireless', 'Usb', 'Mobile', 'LinkSpeed', 'MaxLinkMbps', 'FullDuplex', 'SpeedForced', 'V4', 'V6') { $l.ContainsKey($k) | Should -BeTrue -Because $k }
            $guid = $l.Guid
            # A card given to a virtual machine's switch has a link and no counters of its own.
            $up = & (Get-Module WinJuicer) { param($g) Test-WinLinkUp $g } $guid
            if ($null -ne $up) { $up | Should -BeOfType [bool] }
            $bytes = & (Get-Module WinJuicer) { param($g) Get-WinNetBytes $g } $guid
            if ($null -ne $bytes) { foreach ($k in 'In', 'Out', 'InErrors') { $bytes[$k] | Should -BeOfType [int64] -Because $k } }
        }
        & (Get-Module WinJuicer) { Get-WinNetBytes '{00000000-0000-0000-0000-000000000000}' } | Should -BeNullOrEmpty
        & (Get-Module WinJuicer) { Test-WinLinkUp '{00000000-0000-0000-0000-000000000000}' } | Should -BeNullOrEmpty
        & (Get-Module WinJuicer) { Get-WinNicProp '{00000000-0000-0000-0000-000000000000}' '*SpeedDuplex' } | Should -BeNullOrEmpty
        $cards = & (Get-Module WinJuicer) { Get-WinNicProps '*SpeedDuplex' }
        foreach ($c in $cards) { $c.Guid | Should -Match '^\{[0-9A-Fa-f-]{36}\}$' }
        $wifi = & (Get-Module WinJuicer) { Get-WinWifiLinks }
        $null -ne $wifi | Should -BeTrue
        (& (Get-Module WinJuicer) { Get-WinGatewayMac '' }) | Should -Be ''
        (& (Get-Module WinJuicer) { Get-WinWifiHelperState }).Installed | Should -BeFalse
    }

    It 'el ahorro del wifi se lee del plan sin powercfg, y se sabe si la sesión es a distancia' {
        & (Get-Module WinJuicer) { Initialize-JuicerNative }
        [WinJuicer.Native]::IsRemote() | Should -BeOfType [bool]
        # The turning off of the screen: minutes in seconds, or -1 where that plan is not there.
        foreach ($plugged in $true, $false) { [WinJuicer.Native]::ReadPowerIndex('381b4222-f694-41f0-9685-ff5bb260df2e', '7516b95f-f776-4464-8c53-06167f40cc99', '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e', $plugged) | Should -BeGreaterOrEqual -1 }
        $n = & (Get-Module WinJuicer) { Get-WinWifiPowerIndex '381b4222-f694-41f0-9685-ff5bb260df2e' 'AC' }
        if ($null -ne $n) { $n | Should -BeIn 0, 1, 2, 3 }
    }

    It 'lo que ejecuta la tarea del wifi compila aquí y en Windows PowerShell 5.1' {
        $code = & (Get-Module WinJuicer) { $script:WifiHoldCSharp }
        if (-not ('WinJuicer.WifiHold' -as [type])) { Add-Type -TypeDefinition $code }
        # 2 and 3: something in full screen. 1, locked; 5, the desktop; 7, a Store app.
        foreach ($s in 2, 3) { [WinJuicer.WifiHold]::Wanted($s) | Should -BeTrue -Because $s }
        foreach ($s in 1, 4, 5, 6, 7) { [WinJuicer.WifiHold]::Wanted($s) | Should -BeFalse -Because $s }
        $box = Join-Path $TestDrive 'wifi51'
        New-Item -ItemType Directory -Path $box | Out-Null
        [IO.File]::WriteAllText((Join-Path $box 'fuente.cs'), $code, (New-Object Text.UTF8Encoding $false))
        [IO.File]::WriteAllText((Join-Path $box 'compilar.ps1'), "`$ErrorActionPreference = 'Stop'`nAdd-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path `$PSScriptRoot 'fuente.cs')))`n[WinJuicer.WifiHold]::Wanted(3)", (New-Object Text.UTF8Encoding $true))
        $said = & (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $box 'compilar.ps1') 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($said -join ' ')
        ($said -join ' ') | Should -BeLike '*True*'
    }
}

Describe 'Mi red: la máquina de mentira contesta como la de verdad' {
    BeforeEach { $script:RedM = New-RedMachine }

    It 'las dos tienen todo lo que usa «Mi red»' {
        $real = New-JuicerWindowsBackend
        $fake = Get-JuicerBackend
        foreach ($k in 'NetLinks', 'NetBytes', 'Downloading', 'PingPair', 'LineLoadStart', 'LineLoadStatus', 'LineLoadStop', 'LineCost', 'WlanInfo', 'GatewayMac', 'TcpConnectTime',
            'NicPropList', 'NicPropGet', 'NicPropSet', 'LinkUp', 'WifiLinks', 'LinkMetricSet', 'WifiPowerIndex', 'RemoteSession', 'WatchStart', 'WatchRead', 'WatchStop',
            'WifiHelperState', 'WifiHelperInstall', 'WifiHelperRemove') {
            $real[$k] | Should -BeOfType [scriptblock] -Because $k
            $fake[$k] | Should -BeOfType [scriptblock] -Because $k
        }
    }

    It 'lo que se da uno detrás de otro, y el último se repite' {
        $b = Get-JuicerBackend
        $RedM.Backend.State.PingNext['10.0.0.1'] = @(@(1.0, 2.0), @(3.0, $null))
        (& $b.PingPair @('10.0.0.1') 2 100 1000)['10.0.0.1'] | Should -Be @(1.0, 2.0)
        $second = & $b.PingPair @('10.0.0.1', '10.0.0.2') 2 100 1000
        $second['10.0.0.1'].Count | Should -Be 2
        $null -eq $second['10.0.0.1'][1] | Should -BeTrue
        # A silent one gives its five, as the real one.
        @($second['10.0.0.2'] | Where-Object { $null -eq $_ }).Count | Should -Be 5
        (& $b.PingPair @('10.0.0.1') 2 100 1000)['10.0.0.1'][0] | Should -Be 3
    }

    It 'la carga: quién contesta, cuánto lleva, y los pings de mientras' {
        $b = Get-JuicerBackend
        $RedM.Backend.State.Load['Down'] = @{ Bytes = @(1000000, 5000000); Source = 'Cloudflare'; Error = '' }
        $RedM.Backend.State.Ping['10.0.0.1'] = @(1.0)
        $RedM.Backend.State.PingLoad['Down'] = @{ '10.0.0.1' = @(80.0) }
        & $b.LineLoadStart 'Down' 10000000 1000
        $s = & $b.LineLoadStatus
        $s.Running | Should -BeTrue
        $s.Bytes | Should -Be 1000000
        (& $b.LineLoadStatus).Bytes | Should -Be 5000000
        (& $b.PingPair @('10.0.0.1') 1 100 1000)['10.0.0.1'] | Should -Be @(80.0)
        & $b.LineLoadStop
        (& $b.PingPair @('10.0.0.1') 1 100 1000)['10.0.0.1'] | Should -Be @(1.0)
        # Nobody answers to the upload.
        & $b.LineLoadStart 'Up' 10000000 1000
        $s = & $b.LineLoadStatus
        $s.Running | Should -BeFalse
        $s.Error | Should -Not -BeNullOrEmpty
    }

    It 'la vigilancia: nada hasta que empieza, y se sigue leyendo al parar' {
        $b = Get-JuicerBackend
        & $b.WatchRead | Should -BeNullOrEmpty
        $RedM.Backend.State.Watch = New-RedWatch
        & $b.WatchStart @('192.168.1.1', '1.1.1.1') 500 600000 $RedWifi
        (& $b.WatchRead).Running | Should -BeTrue
        & $b.WatchStop
        $w = & $b.WatchRead
        $w.Running | Should -BeFalse
        (Get-JuicerWatchMoments $w).Minutes | Should -Be 10
    }
}

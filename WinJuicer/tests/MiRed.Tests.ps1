# What a person sees of «Mi red» (src/HomeNet.ps1): from how the PC is connected and what is measured to what to do first.
# No test needs a network: the machine is the memory one.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:NetRouter = '192.168.1.1'
    $script:NetFar = '1.1.1.1'
    $script:NetMac = 'AA-BB-CC-11-22-33'
    $script:NetDay = [datetime]'2026-03-12T18:05:00'
    $script:NetFile = Join-Path (Get-JuicerHome) 'conexion.json'

    function Clear-NetFiles {
        foreach ($n in 'diario.json', 'diario.1.json', 'conexion.json', 'conexion.json.dañado', 'juegos.json', 'registro.log') {
            Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -Force -ErrorAction SilentlyContinue
        }
    }

    # Forty answers, the same but for the ones of Bad: @{ position = ms ($null is lost) }.
    function New-NetSeries {
        param([double]$Ms, [hashtable]$Bad = @{}, [int]$Count = 40)
        $times = @(for ($i = 0; $i -lt $Count; $i++) { if ($Bad.ContainsKey($i)) { $Bad[$i] } else { $Ms } })
        , $times
    }

    # A PC connected by Links to a router that is known, with nothing kept.
    function New-NetHome {
        param([object[]]$Links, [object[]]$Near, [object[]]$Far)
        Clear-NetFiles
        $m = New-FakeMachine
        Set-FakeNetwork $m $Links
        $s = $m.Backend.State
        $s.GatewayMacs[$NetRouter] = $NetMac
        if ($Near) { $s.Ping[$NetRouter] = $Near }
        if ($Far) { $s.Ping[$NetFar] = $Far }
        $m
    }

    # What happens while the line is busy that way: the router's ms ($null, it does not answer), internet's and the speed.
    function Set-NetLoad {
        param([hashtable]$Machine, [string]$Kind, $Near, $Far, [double]$Mbps = 100)
        $s = $Machine.Backend.State
        $second = [int64]($Mbps * 1e6 / 8)
        $s.Load[$Kind] = @{ Bytes = @([int64]1000, (2 * $second), (3 * $second), (4 * $second), (5 * $second), (6 * $second)); Source = 'Cloudflare'; Error = '' }
        $s.PingLoad[$Kind] = @{ $NetRouter = @(1..10 | ForEach-Object { $Near }); $NetFar = @(1..10 | ForEach-Object { $Far }) }
    }

    function Get-NetCalls {
        param([hashtable]$Machine, [string]$Like)
        @($Machine.Backend.State.Calls | Where-Object { $_ -like $Like })
    }

    function Get-NetFirst {
        param([hashtable]$Result, [int]$Count = 3)
        (@($Result.Advice | Select-Object -First $Count | ForEach-Object { $_.Id }) -join ' ')
    }

    # The wifi's saving, on, with the names Windows keeps of its values.
    function Set-NetWifiSaving {
        param([hashtable]$Machine)
        $names = 'Maximum Performance', 'Low Power Saving', 'Medium Power Saving', 'Maximum Power Saving'
        for ($i = 0; $i -lt 4; $i++) {
            Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\19cbb8fa-5279-450e-9fac-8a3d5fedd0c1\12bbebe6-58d6-4636-95bb-3217ef867c1a\$i" 'FriendlyName' 'ExpandString' "@%SystemRoot%\system32\powrprof.dll,-$(700 + $i),$($names[$i])"
        }
        $plan = & (Get-Module WinJuicer) { Get-JuicerActivePlan }
        $Machine.Backend.State.WifiPower["$plan|AC"] = 2
        $Machine.Backend.State.WifiPower["$plan|DC"] = 2
    }

    # Figures as Get-JuicerPingStats gives them.
    function New-NetStats {
        param([double]$Median, [double]$Jitter = 0.5, [int]$Lost = 0, [int]$Sent = 40)
        @{ Sent = $Sent; Received = $Sent - $Lost; Lost = $Lost; LossPct = [int](100 * $Lost / $Sent); Median = $Median; Jitter = $Jitter; Max = [int]$Median + 5 }
    }

    # A phase with the line busy, already measured.
    function New-NetPhase {
        param([string]$Kind = 'Down', [double]$Added = 0, $AddedRouter = 0, [double]$Mbps = 100, [bool]$Own = $false)
        $router = if ($null -eq $AddedRouter) { New-NetStats 0 -Lost 40 } else { New-NetStats (2 + $AddedRouter) }
        @{ Kind = $Kind; Own = $Own; Router = $router; Internet = (New-NetStats (14 + $Added)); Median = 14 + $Added; Added = $Added; AddedRouter = $AddedRouter; Mbps = $Mbps; Word = 'x'; Valid = $true; Source = ''; Error = ''; Cancelled = $false }
    }

    function New-NetRest {
        param($Router = (New-NetStats 2), $Internet = (New-NetStats 14), $Pairs = @{ Both = 0; NearOnly = 0; FarOnly = 0 }, $Use = $null)
        @{ Router = $Router; Internet = $Internet; Pairs = $Pairs; Use = $Use }
    }

    function Get-NetTestVerdict {
        param([hashtable]$Rest = (New-NetRest), $Down, $Up, [string]$Setup = '', [hashtable]$Link = (New-FakeLink), $Route = @{ Virtual = $false; Name = 'Ethernet'; Gateway = '192.168.1.1' }, [bool]$Confirmed = $false, $CityMs)
        & (Get-Module WinJuicer) { param($P) Get-JuicerNetVerdict @P } @{ Rest = $Rest; Down = $Down; Up = $Up; Setup = $Setup; Link = $Link; Route = $Route; Confirmed = $Confirmed; CityMs = $CityMs }
    }
}

AfterAll { Clear-NetFiles }

# Each case from how the PC is connected to the three first cards, which have to be the ones of a friend who knows.
Describe 'Mi red: de cómo estás conectado a qué hacer' {
    BeforeEach {
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        # The log of the machine that runs the tests is none of their business.
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
    }
    AfterEach { Clear-NetFiles }

    It 'PC por cable a un repetidor, que se atasca con la línea ocupada: el tramo entre el repetidor y el router' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 3) (New-NetSeries 16)
        (Set-JuicerHomeNetSetup -Setup 'Repetidor').Saved | Should -BeTrue
        Set-NetLoad $m 'Down' 130 145 90
        Set-NetLoad $m 'Up' 70 80 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'casa'
        $r.Verdict.Severity | Should -Be 'Medio'
        $r.Verdict.Title | Should -Be 'Cuando la línea se llena, el atasco parece formarse entre tu PC y el router, en el repetidor'
        $r.Verdict.Why | Should -Be 'Hasta tu router: 3 ms en calma, 130 con la línea ocupada. Hasta internet: 16 y 145.'
        $r.Verdict.Explain | Should -BeLike 'El cable sólo une tu PC con el repetidor.*'
        Get-NetFirst $r | Should -Be 'repetidor-5ghz repetidor-aparatos repetidor-cable'
        $r.Advice[0].How | Should -BeLike '*entre 36 y 48, o entre 149 y 165*'
        $r.Advice[2].How | Should -BeLike 'Muchos repetidores sólo tienen un puerto*switch pequeño*el cable directo al PC, que es aún mejor para jugar.*'
        # Another cable to the repeater is no remedy, and 6 GHz is not known to be there.
        @($r.Advice | Where-Object { $_.Id -in 'otro-cable', 'otro-puerto', 'sqm' }).Count | Should -Be 0
        ($r.Advice | ForEach-Object { "$($_.Title) $($_.Why) $($_.How)" }) -join ' ' | Should -Not -BeLike '*6 GHz*'
        $r.Lines[0] | Should -Be 'En calma: 16 ms. Con una descarga: 145 ms (se nota al jugar). Con una subida: 80 ms (se nota al jugar).'
        $r.Lines[1] | Should -BeLike 'La prueba ha llegado a 90 Mb/s de bajada y 20 Mb/s de subida.*'
        $r.Saved | Should -BeTrue
        # Nothing keeps running.
        $m.Backend.State.LoadNow | Should -Be ''

        # The same the next time: now it is sure of it.
        (Invoke-JuicerHomeNet -Load -Now $NetDay.AddHours(1)).Verdict.Title | Should -Be 'Cuando la línea se llena, el atasco se forma entre tu PC y el router, en el repetidor'
    }

    It 'el mismo PC, y todo bien: no hay nada que tocar' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 3) (New-NetSeries 16)
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        Set-NetLoad $m 'Down' 9 24 90
        Set-NetLoad $m 'Up' 6 20 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'bien'
        $r.Verdict.Severity | Should -Be 'Ok'
        $r.Verdict.Title | Should -Be 'Tu conexión va bien, en calma y ocupada'
        $r.Advice.Count | Should -Be 0
        $r.LoadNote | Should -Be ''
        # But there is a way by air behind that cable, and ten seconds do not see everything.
        $r.Verdict.Detail | Should -BeLike 'No hace falta tocar nada.*usa «Vigilar mientras juego»*'
    }

    It 'una línea que tarda ocho segundos en arrancar se mide igual' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $m.Backend.State.PingLoad['Down'] = @{ $NetRouter = @(1..10 | ForEach-Object { 2 }); $NetFar = @(1..10 | ForEach-Object { 44 }) }
        $m.Backend.State.Load['Down'] = @{ Bytes = @(0); Source = 'Cloudflare'; Error = '' }
        # A tenth of a second each time it is asked: the first data come at the eightieth.
        $state = @{ Asked = 0 }
        $m.Backend['LineLoadStatus'] = {
            $state.Asked++
            @{ Running = $true; Bytes = [int64][Math]::Max(0, $state.Asked - 79) * 12500000; Source = 'Cloudflare'; Error = '' }
        }.GetNewClosure()
        $p = & (Get-Module WinJuicer) { Measure-JuicerLoad 'Down' (Measure-JuicerCalm '192.168.1.1' '') '192.168.1.1' }
        $p.Error | Should -Be ''
        $p.Valid | Should -BeTrue
        $p.Added | Should -Be 30
        $p.Mbps | Should -Be 100
    }

    It 'por cable a un repetidor que falla en calma: arreglarlo, y además vigilar jugando' {
        $lost = @{ 5 = $null; 6 = $null; 18 = $null; 30 = $null }
        $null = New-NetHome @(New-FakeLink) (New-NetSeries 4 $lost) (New-NetSeries 18 $lost)
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Verdict.Id | Should -Be 'reposo-casa'
        Get-NetFirst $r 4 | Should -Be 'repetidor-sitio repetidor-5ghz repetidor-cable vigilar'
        # A cable straight to the router does not come and go.
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        @((Invoke-JuicerHomeNet -Now $NetDay).Advice | Where-Object { $_.Id -eq 'vigilar' }).Count | Should -Be 0
    }

    It 'portátil por wifi de 2,4 GHz con poca señal: acercarse, 5 GHz y un cable' {
        $lost = @{ 5 = $null; 6 = $null; 18 = $null; 30 = $null }
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 6 $lost) (New-NetSeries 24 $lost)
        $m.Backend.State.Wlan = @{ Band = '2,4 GHz'; Channel = 6; WidthMHz = 20; Dbm = -79; Quality = 40; RxMbps = 40; TxMbps = 20 }
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Verdict.Id | Should -Be 'reposo-casa'
        $r.Verdict.Title | Should -Be 'Falla ya en calma, entre tu PC y el router, por wifi'
        Get-NetFirst $r | Should -Be 'acercar red-5ghz cable-al-router'
        $r.Advice[0].Why | Should -BeLike 'La señal te llega mala (-79 dBm)*'
        $r.Advice[1].Why | Should -BeLike '*acércate primero.'
        $r.Advice[2].Cost | Should -Be 1
        $r.Advice[-1].Cost | Should -Be 2
        (Get-JuicerHomeNetState).Line | Should -Be 'Por wifi, en 2,4 GHz, con señal mala (-79 dBm)'
    }

    It 'portátil por wifi de 5 GHz con buena señal y tirones: el ahorro de energía, vigilar jugando y un cable' {
        $spikes = @{ 4 = 90; 5 = 70; 20 = 85; 33 = 120 }
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 3 $spikes) (New-NetSeries 16 $spikes)
        $m.Backend.State.Wlan = @{ Band = '5 GHz'; Channel = 44; WidthMHz = 80; Dbm = -52; Quality = 95; RxMbps = 866; TxMbps = 866 }
        Set-NetWifiSaving $m
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Verdict.Id | Should -Be 'reposo-casa'
        Get-NetFirst $r | Should -Be 'wifi-ahorro vigilar cable-al-router'
        $r.Advice[0].Fix | Should -Be 'red.wifiahorro'
        @($r.Advice | Where-Object { $_.Id -in 'red-5ghz', 'acercar' }).Count | Should -Be 0

        # The same laptop joined to a repeater: first, whether the router's own wifi goes better.
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        Get-NetFirst (Invoke-JuicerHomeNet -Now $NetDay) | Should -Be 'wifi-del-router wifi-ahorro cable-al-router'
    }

    It 'por cable directo al router, con la línea atascada: SQM con sus números, aunque el router también tarde' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 0.6) (New-NetSeries 14)
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        # A router with its hands full answers its own pings late: the cable is not to blame.
        Set-NetLoad $m 'Down' 210 230 300
        Set-NetLoad $m 'Up' 90 95 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'linea'
        $r.Verdict.Title | Should -Be 'El atasco se forma en tu router, en la salida a internet'
        Get-NetFirst $r | Should -Be 'sqm limitar-descargas copias-nube'
        $r.Advice[0].How | Should -BeLike 'Ponle 270 Mb/s de bajada y 18 Mb/s de subida*'
        $r.Advice[0].Url | Should -Be 'router'
        $r.RouterUrl | Should -Be 'http://192.168.1.1/'
        $r.Advice[1].How | Should -BeLike '*a unos 240 Mb/s*'
        $r.Advice[-1].Id | Should -Be 'router-propio'
        @($r.Advice | Where-Object { $_.Id -like '*cable*' }).Count | Should -Be 0
    }

    It 'si sólo se estropea al subir, primero lo que sube' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 0.6) (New-NetSeries 14)
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Set-NetLoad $m 'Down' 2 20 300
        Set-NetLoad $m 'Up' 3 250 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.UpOnly | Should -BeTrue
        $r.Verdict.Detail | Should -BeLike '*Sobre todo al subir*'
        Get-NetFirst $r 2 | Should -Be 'copias-nube sqm'
        @($r.Advice | Where-Object { $_.Id -eq 'limitar-descargas' }).Count | Should -Be 0
    }

    It 'por PLC: a la pared, comparar con el wifi y un cable' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 4) (New-NetSeries 18)
        [void](Set-JuicerHomeNetSetup -Setup 'Plc')
        Set-NetLoad $m 'Down' 110 120 60
        Set-NetLoad $m 'Up' 60 75 15
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Title | Should -BeLike '*en el PLC'
        Get-NetFirst $r | Should -Be 'plc-pared plc-comparar plc-cable'
    }

    It 'por el móvil con USB, de uso medido: no gasta los datos, y no manda a arreglar el router' {
        $phone = New-FakeLink -Over @{ Name = 'Ethernet 3'; Description = 'Remote NDIS based Internet Sharing Device'; Mobile = $true; Usb = $true; LinkSpeed = 426000000; V4 = @{ Gateway = '192.168.1.1'; Interface = 25; Auto = $true; Route = 0 } }
        $m = New-NetHome @($phone) (New-NetSeries 1) (New-NetSeries 45 @{ 3 = $null; 4 = $null; 11 = 190; 25 = 240 })
        $m.Backend.State.Metered = $true
        Set-NetLoad $m 'Down' 1 300
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        $r.LoadNote | Should -BeLike 'Tu conexión está marcada como de uso medido*'
        $r.OfferOwn | Should -BeTrue
        $r.Setup | Should -Be 'Movil'
        $r.Verdict.Id | Should -Be 'reposo-fuera'
        Get-NetFirst $r | Should -Be 'movil-ventana movil-solo movil-varia'
        @($r.Advice | Where-Object { $_.Id -in 'operador', 'sqm', 'movil-usb' }).Count | Should -Be 0
        $s = Get-JuicerHomeNetState
        $s.Question.Preselect | Should -Be 'Movil'
        $s.Paid | Should -Be 'Medida'
        # Asked for, knowing what it costs, it does measure.
        $r = Invoke-JuicerHomeNet -Load -AllowMetered -Now $NetDay
        (Get-NetCalls $m 'load Down*').Count | Should -Be 1
        $r.Verdict.Title | Should -Be 'El atasco se forma en la red del móvil'
    }

    It 'por un móvil sin marcar de uso medido tampoco gasta sus datos sin preguntar: <Name>' -ForEach @(
        @{ Name = 'por USB'; Mobile = $true; Gateway = '192.168.1.1'; Said = '' }
        @{ Name = 'por el wifi de un iPhone'; Mobile = $false; Gateway = '172.20.10.1'; Said = '' }
        @{ Name = 'porque lo dijo'; Mobile = $false; Gateway = '192.168.1.1'; Said = 'Movil' }
    ) {
        $link = if ($Mobile) { New-FakeLink -Over @{ Mobile = $true; Usb = $true } } else { New-FakeLink -Wireless }
        $m = New-NetHome @($link) (New-NetSeries 3) (New-NetSeries 45)
        $m.Backend.State.Route.Gateway = $Gateway
        $m.Backend.State.GatewayMacs[$Gateway] = $NetMac
        $m.Backend.State.Ping[$Gateway] = New-NetSeries 3
        if ($Said) { [void](Set-JuicerHomeNetSetup -Setup $Said) }
        Set-NetLoad $m 'Down' 4 50
        foreach ($cost in $null, $false) {
            $m.Backend.State.Metered = $cost
            (Get-JuicerHomeNetState).Paid | Should -Be 'Movil'
            $r = Invoke-JuicerHomeNet -Load -Now $NetDay
            (Get-NetCalls $m 'load*').Count | Should -Be 0
            $r.LoadNote | Should -Be 'Sales a internet por un móvil: no se ha ocupado la línea, para no gastar sus datos.'
            $r.OfferOwn | Should -BeTrue
        }
        [void](Invoke-JuicerHomeNet -Load -AllowMetered -Now $NetDay)
        (Get-NetCalls $m 'load Down*').Count | Should -Be 1
        # Said in this same call, before anything is kept.
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        (Get-JuicerHomeNetState).Paid | Should -Be ''
        (Invoke-JuicerHomeNet -Load -Setup 'Movil' -Now $NetDay).LoadNote | Should -BeLike 'Sales a internet por un móvil*'
        (Get-NetCalls $m 'load*').Count | Should -Be 0
    }

    It 'por una VPN: quitarla y medir, sin ocupar la línea ni guardar nada' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 35)
        $m.Backend.State.Route = @{ Guid = '{99999999-2222-3333-4444-555555555555}'; Name = 'WireGuard'; Virtual = $true; Gateway = '10.0.0.1'; Servers = @() }
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'vpn'
        Get-NetFirst $r | Should -Be 'sin-vpn juego-sin-vpn'
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        Test-Path -LiteralPath $NetFile | Should -BeFalse
        $s = Get-JuicerHomeNetState
        $s.Vpn | Should -BeTrue
        $s.Question | Should -BeNullOrEmpty
        $s.Note | Should -BeLike '*«WireGuard»*Desconéctala*'
        (Set-JuicerHomeNetSetup -Setup 'Router').Why | Should -BeLike 'Con una VPN puesta*'
    }

    It 'sin internet, y sin nadie: ver si es la prueba, y reiniciar en su orden' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 2) $null
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'sin-internet'
        Get-NetFirst $r | Should -Be 'abrir-web reiniciar-router llamar'
        $r.Advice[1].How | Should -BeLike '*después haz lo mismo con el repetidor*'
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        $r.Saved | Should -BeFalse

        [void](New-NetHome @(New-FakeLink -Wireless) $null $null)
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'nadie'
        Get-NetFirst $r | Should -Be 'abrir-web conexion-puesta reiniciar-router'
        $r.Advice[1].Title | Should -BeLike '*el wifi esté encendido*'
    }

    It 'con un router que no contesta no se elige lado: van los dos, el wifi primero' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null (New-NetSeries 18)
        $m.Backend.State.Wlan = @{ Band = '2,4 GHz'; Channel = 6; WidthMHz = 20; Dbm = -60; Quality = 80; RxMbps = 70; TxMbps = 70 }
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Set-NetLoad $m 'Down' $null 160 50
        Set-NetLoad $m 'Up' $null 60 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'no-se-sabe'
        Get-NetFirst $r | Should -Be 'red-5ghz sqm cable-al-router'
        @($r.Findings | Where-Object { $_.Title -eq 'Tu router no responde a esta prueba' })[0].Severity | Should -Be 'Info'
        # It is not asked again with the line busy.
        (Get-NetCalls $m "ping $NetRouter").Count | Should -Be 1
        # Between a cable and a router there is nowhere else for it to be.
        $m = New-NetHome @(New-FakeLink) $null (New-NetSeries 18)
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        Set-NetLoad $m 'Down' $null 160 50
        (Invoke-JuicerHomeNet -Load -Now $NetDay).Verdict.Id | Should -Be 'linea'
    }

    It 'por cable y sin haberlo dicho: primero, mirar a qué aparato llega' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 4 @{ 1 = 9; 8 = 9; 15 = 9 }) (New-NetSeries 18)
        Set-NetLoad $m 'Down' 120 130 80
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'casa'
        $r.Verdict.Explain | Should -BeLike 'Si tu cable llega a un repetidor, a un PLC*no en tu cable.'
        $r.Advice[0].Id | Should -Be 'mirar-aparato'
        $r.Question.Text | Should -Be 'El cable de tu PC, ¿a qué aparato llega?'
    }

    It 'por wifi con un cable puesto sin usar: usar el cable, con su botón' {
        $lost = @{ 5 = $null; 6 = $null; 18 = $null }
        $m = New-NetHome @((New-FakeLink -Wireless), (New-FakeLink -Over @{ V4 = @{ Gateway = '192.168.1.1'; Interface = 45; Auto = $true; Route = 0 } })) (New-NetSeries 6 $lost) (New-NetSeries 24 $lost)
        $m.Backend.State.Wlan = @{ Band = '5 GHz'; Channel = 44; WidthMHz = 80; Dbm = -58; Quality = 90; RxMbps = 866; TxMbps = 866 }
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Advice[0].Id | Should -Be 'usar-cable'
        $r.Advice[0].Fix | Should -Be 'red.cableprimero'
        @((Get-JuicerHomeNetState).Findings | Where-Object { $_.Title -like 'Tienes el cable conectado*' }).Count | Should -Be 1
    }
}

Describe 'Mi red: dónde falla' {
    It 'la línea ocupada empieza a contar en 30 ms, y a notarse en 60' {
        (Get-NetTestVerdict -Down (New-NetPhase -Added 29) -Up (New-NetPhase 'Up' 0)).Id | Should -Be 'bien'
        $v = Get-NetTestVerdict -Down (New-NetPhase -Added 30) -Up (New-NetPhase 'Up' 0) -Setup 'Router'
        "$($v.Id) $($v.Severity)" | Should -Be 'linea Bajo'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 60) -Setup 'Router').Severity | Should -Be 'Medio'
        & (Get-Module WinJuicer) { (29.9, 30, 60, 200 | ForEach-Object { Get-JuicerAddedWord $_ }) -join '|' } | Should -Be 'Aguanta bien|Sube algo|Se nota al jugar|Se estropea'
    }

    It 'es de casa si al menos la mitad de lo que sube ya está en el router' {
        $wifi = New-FakeLink -Wireless
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter 50) -Link $wifi -Setup 'Router').Id | Should -Be 'casa'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter 49) -Link $wifi -Setup 'Router').Id | Should -Be 'linea'
        # The worse of the two directions decides.
        $v = Get-NetTestVerdict -Down (New-NetPhase -Added 40 -AddedRouter 40) -Up (New-NetPhase 'Up' 200 5) -Link $wifi -Setup 'Router'
        $v.Id | Should -Be 'linea'
        $v.UpOnly | Should -BeFalse
    }

    It 'por cable directo al router nunca acusa al cable, conteste el router lo tarde que conteste' {
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter 400) -Setup 'Router').Id | Should -Be 'linea'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter 400) -Setup 'Repetidor').Id | Should -Be 'casa'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter $null) -Setup 'Router').Id | Should -Be 'linea'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100 -AddedRouter $null) -Setup 'NoSe').Id | Should -Be 'no-se-sabe'
    }

    It 'un cable de 100 Mb/s lleno es el tapón, y lleno es el 85 %' {
        $slow = New-FakeLink -Over @{ LinkSpeed = 100000000 }
        (Get-NetTestVerdict -Down (New-NetPhase -Added 80 -Mbps 84) -Link $slow -Setup 'Router').Id | Should -Be 'linea'
        $v = Get-NetTestVerdict -Down (New-NetPhase -Added 80 -Mbps 85) -Link $slow -Setup 'Router'
        $v.Id | Should -Be 'tapon-cable'
        $v.Title | Should -Be 'El tapón es el cable: va a 100 Mb/s y la prueba lo ha llenado'
        (Get-NetTestVerdict -Down (New-NetPhase -Added 80 -Mbps 94) -Link $slow -Setup 'Repetidor').Detail | Should -BeLike 'Es el tope del repetidor: no lo arregla otro cable.*'
        # With a repeater, nobody is sent to buy a cable; with a port of 100, neither.
        $ids = { param($Setup, $Link) @(Get-JuicerNetAdvice -Verdict @{ Id = 'tapon-cable' } -Setup $Setup -Link $Link | ForEach-Object { $_.Id }) -join ' ' }
        & $ids 'Router' $slow | Should -Be 'tapon-limitar tapon-puerto tapon-cable'
        & $ids 'Repetidor' $slow | Should -Be 'tapon-limitar'
        & $ids 'Router' (New-FakeLink -Over @{ LinkSpeed = 100000000; MaxLinkMbps = 100 }) | Should -Be 'tapon-limitar'
        @(Get-JuicerNetAdvice -Verdict @{ Id = 'tapon-cable' } -Link $slow)[0].Title | Should -Be 'Limita las descargas a unos 80 Mb/s (10 MB/s) mientras juegas'
    }

    It 'sin ocupar la línea no da por buena la conexión, y lo que ya falla en calma se dice además' {
        (Get-NetTestVerdict).Id | Should -Be 'sin-carga'
        $rest = New-NetRest -Router (New-NetStats 3 -Lost 5) -Internet (New-NetStats 16 -Lost 5) -Pairs @{ Both = 5; NearOnly = 0; FarOnly = 0 }
        (Get-NetTestVerdict -Rest $rest).Id | Should -Be 'reposo-casa'
        $v = Get-NetTestVerdict -Rest $rest -Down (New-NetPhase -Added 100) -Setup 'Router'
        $v.Id | Should -Be 'linea'
        $v.Second.Id | Should -Be 'reposo-casa'
        # Both sides take turns in what to do.
        $first = @(Get-JuicerNetAdvice -Verdict $v -Setup 'Router' -Link (New-FakeLink) | Select-Object -First 3 | ForEach-Object { $_.Id }) -join ' '
        $first | Should -Be 'sqm otro-puerto otro-cable'
        # The same place twice is said once.
        (Get-NetTestVerdict -Rest $rest -Down (New-NetPhase -Added 100 -AddedRouter 100) -Setup 'Repetidor').Second | Should -BeNullOrEmpty
        (Get-NetTestVerdict -Rest (New-NetRest -Router (New-NetStats 18) -Internet (New-NetStats 30))).Id | Should -Be 'reposo-lento'
    }

    It 'si este PC estaba usando la línea, no hay veredicto de la red' {
        $v = Get-NetTestVerdict -Rest (New-NetRest -Use @{ DownMbps = 85.0; UpMbps = 0.2; Busy = $true })
        $v.Id | Should -Be 'pc-ocupado'
        $v.Title | Should -BeLike '*(85 Mb/s de bajada, 0,2 Mb/s de subida)'
        @(Get-JuicerNetAdvice -Verdict $v -Link (New-FakeLink) -Windows $true)[0].How | Should -BeLike 'Windows está descargando*'
    }

    It 'lejos de todo, lo dice sin prometer nada' {
        (Get-NetTestVerdict -Down (New-NetPhase) -Up (New-NetPhase 'Up') -CityMs 60).Detail | Should -BeLike '*es distancia, y eso no lo baja ningún ajuste.'
        (Get-NetTestVerdict -Down (New-NetPhase) -Up (New-NetPhase 'Up') -CityMs 59).Detail | Should -Be 'No hace falta tocar nada.'
    }

    It 'si todo va bien, manda a vigilar sólo donde los tirones van y vienen' {
        $hint = '*usa «Vigilar mientras juego»*'
        (Get-NetTestVerdict -Link (New-FakeLink -Wireless) -Setup 'Router').Detail | Should -BeLike $hint
        foreach ($s in 'Repetidor', 'Mesh', 'Plc') { (Get-NetTestVerdict -Down (New-NetPhase) -Up (New-NetPhase 'Up') -Setup $s).Detail | Should -BeLike $hint -Because $s }
        foreach ($s in 'Router', 'NoSe', '') { (Get-NetTestVerdict -Setup $s).Detail | Should -Not -BeLike $hint -Because "«$s»" }
        # Where something fails there is already what to do.
        (Get-NetTestVerdict -Down (New-NetPhase -Added 100) -Link (New-FakeLink -Wireless) -Setup 'Router').Detail | Should -Not -BeLike $hint
    }
}

Describe 'Mi red: qué hacer' {
    It 'para cualquier forma de estar conectado hay algo que no cuesta dinero antes de lo que sí' {
        $sides = & (Get-Module WinJuicer) { $script:NetVerdictSides.Keys }
        foreach ($setup in '', 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe') {
            foreach ($link in (New-FakeLink), (New-FakeLink -Wireless)) {
                foreach ($id in $sides) {
                    # What cannot be: that needs a cable that is full.
                    if ($id -eq 'tapon-cable' -and $link.Wireless) { continue }
                    $why = "$setup $($link.Name) $id"
                    $a = @(Get-JuicerNetAdvice -Verdict @{ Id = $id } -Setup $setup -Link $link -Wlan @{ Band = '5 GHz'; Dbm = -60 })
                    $a.Count | Should -BeGreaterThan 0 -Because $why
                    $a[0].Cost | Should -BeLessThan 2 -Because $why
                    $costs = @($a | ForEach-Object { $_.Cost })
                    $first2 = [Array]::IndexOf($costs, 2)
                    if ($first2 -ge 0) { @($costs | Select-Object -Skip $first2 | Where-Object { $_ -ne 2 }).Count | Should -Be 0 -Because $why }
                    @($a | ForEach-Object { $_.Id } | Select-Object -Unique).Count | Should -Be $a.Count -Because $why
                    foreach ($c in $a) {
                        foreach ($k in 'Title', 'Why', 'How') { $c[$k] | Should -Not -BeNullOrEmpty -Because "$why $($c.Id) $k" }
                        "$($c.Title) $($c.Why) $($c.How)" | Should -Not -Match '6 GHz|\d ms|System\.Collections' -Because "$why $($c.Id)"
                    }
                }
            }
        }
        foreach ($id in 'bien', 'sin-carga') { @(Get-JuicerNetAdvice -Verdict @{ Id = $id } -Setup 'Router' -Link (New-FakeLink)).Count | Should -Be 0 }
        @(Get-JuicerNetAdvice -Verdict $null).Count | Should -Be 0
    }

    It 'los números para el router salen sólo si la línea la ocupó Win Juicer en los dos sentidos' {
        $how = { param($Down, $Up) @(Get-JuicerNetAdvice -Verdict @{ Id = 'linea' } -Setup 'Router' -Link (New-FakeLink) -Down $Down -Up $Up | Where-Object { $_.Id -eq 'sqm' })[0].How }
        & $how (New-NetPhase -Mbps 94.6) (New-NetPhase 'Up' -Mbps 11) | Should -BeLike 'Ponle 85 Mb/s de bajada y 9,9 Mb/s de subida, un poco menos de lo que da tu línea. Si te los pide en kb/s, son 85000 y 9900.*'
        # From 10 up, whole numbers and nothing to multiply.
        & $how (New-NetPhase -Mbps 300) (New-NetPhase 'Up' -Mbps 20) | Should -BeLike 'Ponle 270 Mb/s de bajada y 18 Mb/s de subida, un poco menos de lo que da tu línea. Si el ping*'
        # An upload of 1 Mb/s: a limit of 1 would not be one.
        & $how (New-NetPhase -Mbps 9) (New-NetPhase 'Up' -Mbps 1) | Should -BeLike 'Ponle 8,1 Mb/s de bajada y 0,9 Mb/s de subida*8100 y 900.*'
        & $how (New-NetPhase -Mbps 94.6) $null | Should -Not -Match '\d+ Mb/s'
        & $how (New-NetPhase -Mbps 94.6 -Own $true) (New-NetPhase 'Up' -Mbps 11) | Should -Not -Match '\d+ Mb/s'
    }

    It 'el límite siempre queda por debajo de lo que da la línea, y nunca en nada: <_> Mb/s' -ForEach @(0.2, 0.5, 1, 1.1, 3, 4.9, 5, 7.7, 9.9, 11, 11.2, 50, 94.6, 300, 1000) {
        foreach ($share in 0.8, 0.9) {
            $to = Get-JuicerShareMbps $_ $share
            $to | Should -BeGreaterThan 0
            $to | Should -BeLessOrEqual ($_ * $share + 1e-9)
            # Nor far under it: a tenth in a slow line, one in a fast one.
            $to | Should -BeGreaterThan ($_ * $share - $(if ($_ * $share -lt 10) { 0.1 } else { 1 }) - 1e-9)
        }
    }

    It 'después de vigilar no se manda a vigilar ni a medir: se arregla algo y se vigila otra vez' {
        $seen = @{ HomePauses = 3; OutPauses = 0; UnknownPauses = 0; PcPauses = 0 }
        foreach ($setup in '', 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe') {
            foreach ($link in (New-FakeLink), (New-FakeLink -Wireless)) {
                foreach ($id in 'reposo-casa', 'reposo-fuera', 'reposo-no-se-sabe', 'pc-ocupado') {
                    $why = "$setup $($link.Name) $id"
                    $a = @(Get-JuicerNetAdvice -Verdict @{ Id = $id } -Setup $setup -Link $link -Wlan @{ Band = '5 GHz'; Dbm = -60 } -Watched $seen)
                    $a.Count | Should -BeGreaterThan 0 -Because $why
                    @($a | Where-Object { $_.Id -in 'vigilar', 'repetidor-comparar', 'plc-comparar', 'medir-solo' }).Count | Should -Be 0 -Because $why
                    @($a | Where-Object { $_.How -like '*mide otra vez y te digo*' }).Count | Should -Be 0 -Because $why
                }
            }
        }
        $a = @(Get-JuicerNetAdvice -Verdict @{ Id = 'reposo-casa' } -Setup 'Repetidor' -Link (New-FakeLink) -Watched $seen)
        $a[0].How | Should -BeLike 'Muévelo hacia el router.*Cuando lo hayas hecho, vuelve a vigilar una partida y compara.'
        # The tweak that the watch itself justifies is among the three that are shown.
        $offers = @(@{ Id = 'red.wifiescaneo'; Skip = '' })
        $wlan = @{ Band = '2,4 GHz'; Dbm = -79 }
        $a = @(Get-JuicerNetAdvice -Verdict @{ Id = 'reposo-casa' } -Setup 'Repetidor' -Link (New-FakeLink -Wireless) -Wlan $wlan -Offers $offers -Watched $seen)
        @($a | Select-Object -First 3 | ForEach-Object { $_.Id }) | Should -Be @('acercar', 'wifi-parones', 'cable-al-router')
        @($a | Where-Object { $_.Id -eq 'wifi-parones' }).Count | Should -Be 1
        # Without pauses at home, each one in its place.
        $seen.HomePauses = 1
        $a = @(Get-JuicerNetAdvice -Verdict @{ Id = 'reposo-casa' } -Setup 'Repetidor' -Link (New-FakeLink -Wireless) -Wlan $wlan -Offers $offers -Watched $seen)
        @($a | Select-Object -First 2 | ForEach-Object { $_.Id }) | Should -Be @('acercar', 'wifi-del-router')
    }

    It 'un ajuste sale en los consejos sólo mientras se puede probar' {
        $ids = { param($Offers) @(Get-JuicerNetAdvice -Verdict @{ Id = 'reposo-casa' } -Setup 'Router' -Link (New-FakeLink -Wireless) -Wlan @{ Band = '5 GHz'; Dbm = -50 } -Offers $Offers | ForEach-Object { $_.Id }) }
        & $ids @(@{ Id = 'red.wifiescaneo'; Skip = '' }, @{ Id = 'red.wifiahorro'; Skip = '' }) | Select-Object -First 1 | Should -Be 'wifi-parones'
        & $ids @(@{ Id = 'red.wifiahorro'; Skip = 'Ahora no.' }) | Should -Not -Contain 'wifi-ahorro'
        & $ids $null | Should -Not -Contain 'wifi-ahorro'
    }

    It 'sólo abre la página de un router de casa: <_>' -ForEach @('192.168.1.1', '10.0.0.138', '172.16.0.1', '172.31.255.1') {
        Get-JuicerRouterUrl @{ Virtual = $false; Gateway = $_ } | Should -Be "http://$_/"
    }

    It 'y ninguna otra dirección: <_>' -ForEach @('8.8.8.8', '172.15.0.1', '172.32.0.1', '192.169.1.1', '10.0.0.999', 'fe80::1', 'evil', '192.168.1.1/../x', '', '0.0.0.0') {
        Get-JuicerRouterUrl @{ Virtual = $false; Gateway = $_ } | Should -Be ''
        Get-JuicerRouterUrl @{ Virtual = $true; Gateway = '192.168.1.1' } | Should -Be ''
        Get-JuicerRouterUrl $null | Should -Be ''
    }

    It 'la abre a través del escritorio, sin permisos de administrador' {
        $script:NetOpened = ''
        Mock -ModuleName WinJuicer Start-Process { $script:NetOpened = "$FilePath $ArgumentList" }
        $m = New-NetHome @(New-FakeLink) $null $null
        Open-JuicerRouterPage | Should -BeTrue
        $NetOpened | Should -BeLike '*explorer.exe http://192.168.1.1/'
        $m.Backend.State.Route.Gateway = '8.8.8.8'
        Open-JuicerRouterPage | Should -BeFalse
        Should -Invoke -ModuleName WinJuicer Start-Process -Times 1 -Exactly
    }
}

Describe 'Mi red: la pregunta y la pista' {
    BeforeEach { Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() } }
    AfterEach { Clear-NetFiles }

    It 'pregunta una vez por red y por forma de ir, y lo recuerda' {
        $m = New-NetHome @(New-FakeLink) $null $null
        $s = Get-JuicerHomeNetState
        $s.Line | Should -Be 'Por cable, a 1 Gb/s'
        $s.Asked | Should -BeFalse
        $s.CanSave | Should -BeTrue
        $s.Question.Text | Should -Be 'El cable de tu PC, ¿a qué aparato llega?'
        $s.Question.Under | Should -BeLike 'Si pasa por un switch*'
        @($s.Question.Choices | ForEach-Object { $_.Id }) -join ' ' | Should -Be 'Router Repetidor Mesh Plc Movil NoSe'
        $s.Question.Preselect | Should -Be ''
        (Set-JuicerHomeNetSetup -Setup 'Repetidor' -Name '  La de casa de mis padres, la de arriba  ').Saved | Should -BeTrue
        $s = Get-JuicerHomeNetState
        $s.Asked | Should -BeTrue
        $s.SetupLine | Should -Be 'Tu PC va por cable a un repetidor.'
        $s.Name.Length | Should -BeLessOrEqual 24
        # The wifi of the same house may go somewhere else.
        Set-FakeNetwork $m @(New-FakeLink -Wireless)
        $s = Get-JuicerHomeNetState
        $s.Asked | Should -BeFalse
        $s.Question.Text | Should -Be '¿A qué aparato te conectas?'
        # And another router is another network.
        Set-FakeNetwork $m @(New-FakeLink)
        $m.Backend.State.GatewayMacs[$NetRouter] = 'AA-BB-CC-99-99-99'
        (Get-JuicerHomeNetState).Asked | Should -BeFalse
    }

    It 'sin saber cuál es el router no se guarda, y lo dice' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $m.Backend.State.GatewayMacs.Clear()
        (Get-JuicerHomeNetState).CanSave | Should -BeFalse
        $r = Set-JuicerHomeNetSetup -Setup 'Router'
        $r.Saved | Should -BeFalse
        $r.Why | Should -BeLike 'Windows no dice cuál es tu router*'
        # It is measured all the same, and with what is said on the spot.
        $r = Invoke-JuicerHomeNet -Setup 'Router' -Now $NetDay
        $r.Setup | Should -Be 'Router'
        $r.Saved | Should -BeFalse
        $r.SavedWhy | Should -BeLike 'Windows no dice cuál es tu router*'
        Test-Path -LiteralPath $NetFile | Should -BeFalse
    }

    It 'la dirección que da un iPhone al compartir su red marca «móvil»' {
        $wifi = New-FakeLink -Wireless
        $wifi.V4.Gateway = '172.20.10.1'
        [void](New-NetHome @($wifi) $null $null)
        $s = Get-JuicerHomeNetState
        $s.Setup | Should -Be 'Movil'
        $s.Question.Preselect | Should -Be 'Movil'
    }

    It 'la pista sale sólo por cable, y sólo si el router tarda y además varía' {
        $hint = { param($Median, $Jitter, $Sent = 40, $Link = (New-FakeLink)) Get-JuicerHopHints $Link (New-NetStats $Median $Jitter -Sent $Sent) $null $false }
        (& $hint 0.4 0.2).Setup | Should -Be 'Router'
        & $hint 1.5 0.5 | Should -BeNullOrEmpty
        # Slow but steady: a router that takes its time.
        & $hint 4.5 0.2 | Should -BeNullOrEmpty
        $h = & $hint 4.5 2
        $h.Setup | Should -Be ''
        $h.Text | Should -BeLike 'Vas por cable, pero tu router tarda 4,5 ms en contestar y varía*o que el router conteste despacio.'
        & $hint 4.5 2 20 | Should -BeNullOrEmpty
        & $hint 4.5 2 40 (New-FakeLink -Wireless) | Should -BeNullOrEmpty
        Get-JuicerHopHints (New-FakeLink) (New-NetStats 4.5 2) $true $false | Should -BeNullOrEmpty
        Get-JuicerHopHints (New-FakeLink) (New-NetStats 4.5 2) $null $true | Should -BeNullOrEmpty
        # It puts those first, and marks none: it does not answer for the person.
        $q = Get-JuicerHomeNetQuestion (New-FakeLink) @{ Gateway = '192.168.1.1' } '' $h
        $q.Choices[0].Id | Should -Be 'Repetidor'
        $q.Preselect | Should -Be ''
    }
}

Describe 'Mi red: medir con la línea ocupada' {
    BeforeEach {
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        # The log of the machine that runs the tests is none of their business.
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
    }
    AfterEach { Clear-NetFiles }

    It 'antes de nada dice cuánto gasta y a quién contacta, y sin pedirla no ocupa la línea' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Get-JuicerHomeNetNotice -Load | Should -BeLike '*75 MB*100 Mb/s*Nunca más de 1 GB*tu router, Cloudflare y, si hace falta, OVHcloud. No envía datos tuyos.'
        Get-JuicerHomeNetNotice -Load -Metered $true | Should -BeLike '*uso medido: esto gasta de tus datos.'
        Get-JuicerHomeNetNotice -Load -Paid 'Medida' | Should -BeLike '*uso medido: esto gasta de tus datos.'
        Get-JuicerHomeNetNotice -Load -Paid 'Movil' | Should -BeLike '*por un móvil: esto gasta de sus datos, y con buena cobertura pueden ser cientos de MB.'
        Get-JuicerHomeNetNotice -Load | Should -Not -BeLike '*gasta de*'
        Get-JuicerHomeNetNotice | Should -BeLike '*No ocupa la línea ni envía datos tuyos.'
        Get-JuicerHomeNetNotice -OwnLoad | Should -Not -BeLike '*OVH*'
        (Get-NetCalls $m '*').Count | Should -Be 0
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Verdict.Id | Should -Be 'sin-carga'
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        foreach ($c in (Get-NetCalls $m 'ping*')) { $c | Should -BeIn "ping $NetRouter", "ping $NetFar" }
    }

    It 'si el servidor no contesta, vale lo medido en calma y se ofrece ocuparla uno mismo' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $m.Backend.State.Load['Down'] = @{ Bytes = @(0); Source = ''; Error = 'HTTP 429' }
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'sin-carga'
        $r.LoadNote | Should -BeLike 'No se ha podido ocupar la línea: el servidor de la prueba no responde.*horas de partido.'
        $r.LoadNote | Should -Not -BeLike '*429*'
        $r.OfferOwn | Should -BeTrue
        $r.Down.Error | Should -Be 'HTTP 429'
        # Only the upload: what the download said is kept.
        Set-NetLoad $m 'Down' 2 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.LoadNote | Should -BeLike 'No se ha podido medir con una subida:*'
        $r.Verdict.Title | Should -Be 'Tu conexión va bien, en calma y con una descarga'
        (Get-NetCalls $m 'load stop').Count | Should -Be 4
    }

    It 'si no ha llegado nada a tiempo, pide repetir antes de culpar a nadie' {
        $null = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Down.Error | Should -Be 'sin respuesta'
        $r.LoadNote | Should -BeLike 'No se ha podido ocupar la línea: el servidor de la prueba no ha respondido a tiempo.*Vuelve a medir; si se repite, puede que tu operador o un antivirus lo bloquee.*'
    }

    It 'un servidor que rechaza la subida no la da por hecha, aunque algo saliera, ni culpa a la línea' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 20
        # What goes out is counted before the server says no.
        $m.Backend.State.Load['Up'] = @{ Bytes = @(40000); Source = ''; Error = 'HTTP 403' }
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Up.Valid | Should -BeFalse
        $r.Up.Error | Should -Be 'HTTP 403'
        $r.LoadNote | Should -BeLike 'No se ha podido medir con una subida: el servidor de la prueba no responde.*'
        # The same if it gets tired half way: what was seen until then is too little.
        $state = @{ Asked = 0 }
        $m.Backend['LineLoadStatus'] = {
            $state.Asked++
            $on = $state.Asked -lt 4
            @{ Running = $on; Bytes = [int64]$state.Asked * 10000000; Source = $(if ($state.Asked -gt 1) { 'Cloudflare' } else { '' }); Error = $(if ($on) { '' } else { 'HTTP 429' }) }
        }.GetNewClosure()
        $p = & (Get-Module WinJuicer) { Measure-JuicerLoad 'Down' (Measure-JuicerCalm '192.168.1.1' '') '192.168.1.1' }
        $p.Valid | Should -BeFalse
        $p.Error | Should -Be 'HTTP 429'
        $p.Source | Should -Be 'Cloudflare'
    }

    It 'los topes de datos cumplen lo que dice el aviso: menos de 1 GB, con lo que añade la red' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 20
        Set-NetLoad $m 'Up' 2 20
        [void](Invoke-JuicerHomeNet -Load -Now $NetDay)
        $most = @(Get-NetCalls $m 'load *' | Where-Object { $_ -match '^load (Down|Up) ' } | ForEach-Object { [int64]($_ -split ' ')[2] })
        $most.Count | Should -Be 2
        ($most | Measure-Object -Sum).Sum * 1.03 | Should -BeLessThan 1e9
    }

    It 'lo medido cuando la descarga ya había llegado a su tope no cuenta' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 200 900
        # It ends in the second block: ten answers, too few.
        $state = @{ Asked = 0; Ends = 4 }
        $m.Backend['LineLoadStatus'] = {
            $state.Asked++
            @{ Running = ($state.Asked -lt $state.Ends); Bytes = [int64]$state.Asked * 112500000; Source = 'Cloudflare'; Error = '' }
        }.GetNewClosure()
        $rest = & (Get-Module WinJuicer) { Measure-JuicerCalm '192.168.1.1' '' }
        $p = & (Get-Module WinJuicer) { param($R) Measure-JuicerLoad 'Down' $R '192.168.1.1' } $rest
        $p.Internet.Sent | Should -Be 10
        $p.Valid | Should -BeFalse
        $p.Error | Should -Be 'muestra corta'
        # Two blocks are enough.
        $state.Asked = 0
        $state.Ends = 5
        $p = & (Get-Module WinJuicer) { param($R) Measure-JuicerLoad 'Down' $R '192.168.1.1' } $rest
        $p.Internet.Sent | Should -Be 20
        $p.Valid | Should -BeTrue
        $p.Added | Should -Be 186
    }

    It 'una línea tan llena que casi nada llega a tiempo es lo peor, y no una medida corta' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 1 0
        $m.Backend.State.PingLoad['Down'][$NetFar] = @($null, $null, 800, $null, $null, $null, 900, $null, $null, $null)
        $r = Invoke-JuicerHomeNet -Load -Setup 'Router' -Now $NetDay
        $r.Down.Valid | Should -BeTrue
        $r.Down.Added | Should -Be 986
        $r.Verdict.Id | Should -Be 'linea'
        $r.Lines[0] | Should -BeLike '*Con una descarga: más de 1000 ms (se estropea).*'
    }

    It 'con tu propia descarga no usa ningún servidor, y espera a que coja velocidad' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $guid = (New-FakeLink).Guid
        $far = { param($Ms) @(1..40 | ForEach-Object { $Ms }) }
        $m.Backend.State.PingNext[$NetFar] = @((& $far 14), (& $far 90))
        # Quiet during the calm (two readings) and for a second; a page that opens, and quiet again; and then a download that
        # climbs to 48 Mb/s: 6 MB a second, 24 MB in the four of the measurement.
        $m.Backend.State.NetBytes[$guid] = @(0, 100, 100, 200, 1250200, 1250300, 2250300, 5250300, 11250300, 17250300, 23250300, 47250300 | ForEach-Object { @{ In = [int64]$_; Out = [int64]0; InErrors = 0 } })
        $script:NetSaid = @()
        $r = Invoke-JuicerHomeNet -OwnLoad -Setup 'Router' -Now $NetDay -OnStatus { param($Text) $script:NetSaid += $Text }
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        @($NetSaid | Where-Object { $_ -like 'Empieza ahora una descarga grande*' }).Count | Should -Be 1
        @($NetSaid | Where-Object { $_ -like 'Ya la veo: esperando a que coja velocidad*' }).Count | Should -Be 2
        $r.Down.Own | Should -BeTrue
        $r.Down.Mbps | Should -Be 48
        $r.Verdict.Id | Should -Be 'linea'
        # The numbers of somebody else's download are not the ones of the line.
        $r.Advice[0].How | Should -Not -BeLike 'Ponle*'

        # Nobody starts anything.
        $m.Backend.State.Turns.Clear()
        $m.Backend.State.NetBytes[$guid] = @(@{ In = [int64]0; Out = [int64]0; InErrors = 0 })
        $r = Invoke-JuicerHomeNet -OwnLoad -Setup 'Router' -Now $NetDay
        $r.LoadNote | Should -BeLike 'No ha valido: no se ha visto ninguna descarga de 2 Mb/s o más, ni subida de 0,8.*en calma sí vale.'
        $r.Verdict.Id | Should -Be 'sin-carga'
    }

    It 'una línea que sube a 1 Mb/s se puede medir subiendo, y las respuestas de una descarga no son una subida' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $guid = (New-FakeLink).Guid
        # What goes in and out by the second, in kb/s, and four seconds of the last one while it is measured.
        $turns = {
            param([double]$In, [double]$Out)
            foreach ($s in 0, 0, 0, 1, 2, 3, 7) { @{ In = [int64]($s * $In * 125); Out = [int64]($s * $Out * 125); InErrors = 0 } }
        }
        $m.Backend.State.NetBytes[$guid] = @(& $turns 100 1000)
        $r = Invoke-JuicerHomeNet -OwnLoad -Setup 'Router' -Now $NetDay
        $r.Up.Own | Should -BeTrue
        $r.Up.Mbps | Should -Be 1
        $r.Down | Should -BeNullOrEmpty
        $m.Backend.State.Turns.Clear()
        $m.Backend.State.NetBytes[$guid] = @(& $turns 40000 900)
        $r = Invoke-JuicerHomeNet -OwnLoad -Setup 'Router' -Now $NetDay
        $r.Down.Mbps | Should -Be 40
        $r.Up | Should -BeNullOrEmpty
    }

    It 'si la descarga se para mientras se mide, dice cuál y de cuánto ha bajado' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $m.Backend.State.NetBytes[(New-FakeLink).Guid] = @(0, 0, 0, 1, 2, 3, 3 | ForEach-Object { @{ In = [int64]$_ * 1000000; Out = [int64]0; InErrors = 0 } })
        $r = Invoke-JuicerHomeNet -OwnLoad -Setup 'Router' -Now $NetDay
        $r.LoadNote | Should -Be 'No ha valido: tu descarga ha bajado de 2 Mb/s mientras se medía. Lo medido en calma sí vale.'
        $r.OfferOwn | Should -BeTrue
    }

    It 'una descarga propia que no llega ni a la mitad de lo que dio la prueba avisa de que quizá no llenó la línea' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 20 100
        Set-NetLoad $m 'Up' 2 20 20
        (Invoke-JuicerHomeNet -Load -Setup 'Router' -Now $NetDay).LoadNote | Should -Be ''
        foreach ($case in @(@{ Mbps = 40; Setup = 'Router'; Note = 'Tu descarga sólo ha llegado a 40 Mb/s, y la última prueba dio 100 Mb/s: puede que no haya llenado la línea.' }, @{ Mbps = 60; Setup = 'Router'; Note = '' }, @{ Mbps = 40; Setup = 'Repetidor'; Note = '' })) {
            $m.Backend.State.Turns.Clear()
            $m.Backend.State.NetBytes[(New-FakeLink).Guid] = @(0, 0, 0, 1, 2, 3, 7 | ForEach-Object { @{ In = [int64]$_ * $case.Mbps * 125000; Out = [int64]0; InErrors = 0 } })
            $r = Invoke-JuicerHomeNet -OwnLoad -Setup $case.Setup -Now $NetDay.AddDays(1)
            $r.Down.Mbps | Should -Be $case.Mbps
            $r.LoadNote | Should -Be $case.Note
        }
    }

    It 'al cancelar deja libre la línea y no guarda nada' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 200
        # As soon as the load runs.
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay -ShouldStop { [bool]$m.Backend.State.LoadNow }
        $r.Cancelled | Should -BeTrue
        $r.Verdict | Should -BeNullOrEmpty
        $m.Backend.State.LoadNow | Should -Be ''
        (Get-NetCalls $m 'load stop').Count | Should -Be 1
        Test-Path -LiteralPath $NetFile | Should -BeFalse
        # And if it is cut in the middle, the same.
        $m.Backend['PingPair'] = { param($Addresses) if ($m.Backend.State.LoadNow) { throw 'cortado' }; $h = @{}; foreach ($a in $Addresses) { $h[$a] = @(1..40 | ForEach-Object { 5 }) }; $h }.GetNewClosure()
        { Invoke-JuicerHomeNet -Load -Now $NetDay } | Should -Throw '*cortado*'
        $m.Backend.State.LoadNow | Should -Be ''
    }

    It 'con un juego abierto no se mide' {
        [void](New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14))
        Mock -ModuleName WinJuicer Get-JuicerKnownGameExes { 'juego.exe' }
        Mock -ModuleName WinJuicer Test-JuicerGameRunning { $Exe -eq 'juego.exe' }
        { Invoke-JuicerHomeNet -Load } | Should -Throw 'Tienes un juego abierto: ciérralo y mide después.'
    }

    It 'el PC usando internet: no ocupa la línea encima, ni guarda la medida' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        $m.Backend.State.NetBytes[(New-FakeLink).Guid] = @(@{ In = 0; Out = 0; InErrors = 0 }, @{ In = 80000000; Out = 0; InErrors = 0 })
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'pc-ocupado'
        (Get-NetCalls $m 'load*').Count | Should -Be 0
        $r.Saved | Should -BeFalse
    }

    It 'los momentos en que el PC no midió no son pérdidas, y se quitan de todas a la vez' {
        $t = ConvertTo-JuicerPingTimes @{ a = [double[]]@(1, -1, 3, [double]::NaN, 5); b = [double[]]@(10, 20, -1, 40) }
        $t.a.Count | Should -Be 3
        $t.a[0] | Should -Be 1
        $t.a[1] | Should -BeNullOrEmpty
        $t.a[2] | Should -Be 5
        $t.b | Should -Be @(10, 40)
    }
}

Describe 'Mi red: antes y ahora' {
    BeforeAll {
        # A kept measurement: how much the answers vary in calm, and what each direction adds.
        function New-NetRun {
            param([double]$Jitter = 1, [int]$Lost = 0, $Down = $null, $Up = $null, [double]$Mbps = 100, [string]$Medium = 'Cable', [string]$At = '2026-03-10T20:00:00', [string[]]$Changes = @(), [double]$Calm = 14, [string]$Setup = 'Repetidor')
            $load = { param($Added) if ($null -ne $Added) { @{ Median = $Calm + $Added; Added = $Added; Mbps = $Mbps; Valid = $true } } }
            @{ At = $At; Medium = $Medium; Setup = $Setup; Rest = @{ Median = $Calm; Jitter = $Jitter; Lost = $Lost; Sent = 40; Valid = $true }; Down = (& $load $Down); Up = (& $load $Up); VerdictId = 'casa'; Changes = $Changes }
        }
        function Get-NetResult {
            param([hashtable]$Before, [hashtable]$Now)
            (Compare-JuicerNetRuns $Before $Now).Result
        }
    }
    BeforeEach {
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        # The log of the machine that runs the tests is none of their business.
        Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() }
    }
    AfterEach { Clear-NetFiles }

    It 'cuenta desde 10 ms y una cuarta parte con la línea ocupada, y desde 3 ms y la mitad en calma' {
        Get-NetResult (New-NetRun -Down 40) (New-NetRun -Down 30) | Should -Be 'Mejor'
        Get-NetResult (New-NetRun -Down 40) (New-NetRun -Down 31) | Should -Be 'Igual'
        Get-NetResult (New-NetRun -Down 100) (New-NetRun -Down 76) | Should -Be 'Igual'
        Get-NetResult (New-NetRun -Down 100) (New-NetRun -Down 75) | Should -Be 'Mejor'
        Get-NetResult (New-NetRun -Down 20) (New-NetRun -Down 80) | Should -Be 'Peor'
        Get-NetResult (New-NetRun -Jitter 6) (New-NetRun -Jitter 3) | Should -Be 'Mejor'
        Get-NetResult (New-NetRun -Jitter 6) (New-NetRun -Jitter 3.1) | Should -Be 'Igual'
        Get-NetResult (New-NetRun -Lost 6) (New-NetRun -Lost 0) | Should -Be 'Mejor'
        Get-NetResult (New-NetRun -Lost 2) (New-NetRun -Lost 0) | Should -Be 'Igual'
        Get-NetResult (New-NetRun -Down 100 -Up 10) (New-NetRun -Down 20 -Up 90) | Should -Be 'Mixto'
        Get-NetResult $null (New-NetRun) | Should -Be 'Nada'
        (Compare-JuicerNetRuns (New-NetRun) (New-NetRun)).Text | Should -Be 'Igual: la diferencia es menor de lo que varía de una vez a otra.'
    }

    It 'el ping en calma también cuenta: desde 5 ms y una quinta parte' {
        $c = Compare-JuicerNetRuns (New-NetRun -Calm 22) (New-NetRun -Calm 14)
        $c.Result | Should -Be 'Mejor'
        $c.Text | Should -Be 'Va mejor. En calma ha pasado de 22 a 14 ms.'
        Get-NetResult (New-NetRun -Calm 14) (New-NetRun -Calm 30) | Should -Be 'Peor'
        Get-NetResult (New-NetRun -Calm 14) (New-NetRun -Calm 18) | Should -Be 'Igual'
        Get-NetResult (New-NetRun -Calm 60) (New-NetRun -Calm 53) | Should -Be 'Igual'
        # What is lost matters more, and is what gets told.
        (Compare-JuicerNetRuns (New-NetRun -Calm 22 -Lost 6) (New-NetRun -Calm 14)).Text | Should -Be 'Va mejor. En calma ha pasado de 6 a 0 respuestas perdidas.'
        # One thing better and another worse: both are said.
        $c = Compare-JuicerNetRuns (New-NetRun -Calm 22) (New-NetRun -Calm 14 -Lost 5)
        $c.Result | Should -Be 'Mixto'
        $c.Text | Should -BeLike '*mejora en una cosa (ha pasado de 22 a 14 ms) y empeora en otra (de 0 a 5 respuestas perdidas).'
    }

    It 'con la línea ocupada cuenta el ping entero, que es el que se enseña y el que se nota' {
        # The load adds almost the same, and there are 50 ms fewer.
        $c = Compare-JuicerNetRuns (New-NetRun -Calm 60 -Down 100) (New-NetRun -Calm 14 -Down 96)
        @($c.Rows | Where-Object { $_.Id -eq 'Down' })[0].Result | Should -Be 'Mejor'
        $c.Text | Should -BeLike '*Con una descarga ha pasado de 160 a 110 ms.*'
        # It adds much less, and a game feels the same.
        $c = Compare-JuicerNetRuns (New-NetRun -Calm 14 -Down 60) (New-NetRun -Calm 60 -Down 16)
        @($c.Rows | Where-Object { $_.Id -eq 'Down' })[0].Result | Should -Be 'Igual'
    }

    It 'dos medidas que no llenaron la línea igual no se comparan, y lo dice' {
        $c = Compare-JuicerNetRuns (New-NetRun -Down 170 -Mbps 100) (New-NetRun -Down 5 -Mbps 60)
        @($c.Rows | Where-Object { $_.Id -eq 'Down' })[0].Result | Should -Be 'Nada'
        $c.Text | Should -BeLike '*no ocuparon la línea igual: no se pueden comparar bien.'
        Get-NetResult (New-NetRun -Down 170 -Mbps 100) (New-NetRun -Down 5 -Mbps 71) | Should -Be 'Mejor'
    }

    It 'una mejora sola pide otra medida; dos seguidas, confirmado' {
        $bad = New-NetRun -Down 170 -Medium 'Wifi'
        $good = New-NetRun -Down 8 -At '2026-03-11T20:00:00'
        $c = Get-JuicerNetComparison @($bad) $good
        $c.Text | Should -Be 'Va mejor. Con una descarga ha pasado de 184 a 22 ms. Mide otra vez para confirmarlo.'
        $c.Previous.Label | Should -Be '10 de marzo a las 20:00, por wifi a un repetidor'
        $c.First | Should -BeNullOrEmpty
        $c.Confirmed | Should -BeFalse
        $c = Get-JuicerNetComparison @($bad, $good) (New-NetRun -Down 9 -At '2026-03-12T20:00:00')
        $c.Confirmed | Should -BeTrue
        $c.Text | Should -BeLike 'Confirmado en dos medidas. Va mejor.*'
        $c.First.Result | Should -Be 'Mejor'
        Get-JuicerNetComparison @() $good | Should -BeNullOrEmpty
    }

    It 'ofrece deshacer un ajuste que no ha servido dos veces, y sólo si está de por medio' {
        $before = New-NetRun -Down 100
        $with = New-NetRun -Down 98 -Changes 'red.wifiahorro'
        $u = (Get-JuicerNetComparison @($before, $with) $with).Undo
        $u.Id | Should -Be 'red.wifiahorro'
        $u.Text | Should -BeLike 'Este ajuste no ha servido aquí: *'
        (Get-JuicerNetComparison @($before, $before) $with).Undo | Should -BeNullOrEmpty
        (Get-JuicerNetComparison @($with, $with) $with).Undo | Should -BeNullOrEmpty
        (Get-JuicerNetComparison @($before, (New-NetRun -Down 10 -Changes 'red.wifiahorro')) (New-NetRun -Down 12 -Changes 'red.wifiahorro')).Undo | Should -BeNullOrEmpty
        # From the cable to the wifi, or to another thing, half way: it is not the tweak that changed.
        $by = New-NetRun -Down 98 -Changes 'red.wifiahorro' -Medium 'Wifi'
        (Get-JuicerNetComparison @($before, $by) $by).Undo | Should -BeNullOrEmpty
        (Get-JuicerNetComparison @((New-NetRun -Down 100 -Medium 'Wifi' -Setup 'Router'), $by) $by).Undo | Should -BeNullOrEmpty
        (Get-JuicerNetComparison @((New-NetRun -Down 100 -Medium 'Wifi'), $by) $by).Undo.Id | Should -Be 'red.wifiahorro'
        # The cable first stays unless it does harm.
        $same = New-NetRun -Down 98 -Changes 'red.cableprimero'
        (Get-JuicerNetComparison @($before, $same) $same).Undo | Should -BeNullOrEmpty
        $worse = New-NetRun -Down 200 -Changes 'red.cableprimero'
        (Get-JuicerNetComparison @($before, $worse) $worse).Undo.Id | Should -Be 'red.cableprimero'
    }

    It 'del wifi al cable con el mismo router se comparan; con otro router, no' {
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 5 @{ 2 = 90; 9 = 80; 20 = 95; 21 = 5; 30 = 120 }) (New-NetSeries 20 @{ 2 = 110; 9 = 95; 20 = 110; 30 = 140 })
        $r = Invoke-JuicerHomeNet -Now $NetDay
        $r.Saved | Should -BeTrue
        $r.Compare | Should -BeNullOrEmpty
        Set-FakeNetwork $m @(New-FakeLink)
        $m.Backend.State.Ping[$NetRouter] = New-NetSeries 0.5
        $m.Backend.State.Ping[$NetFar] = New-NetSeries 14
        $r = Invoke-JuicerHomeNet -Now $NetDay.AddDays(1)
        $r.Compare.Previous.Result | Should -Be 'Mejor'
        $r.Compare.Previous.Label | Should -Be '12 de marzo a las 18:05, por wifi'
        $m.Backend.State.GatewayMacs[$NetRouter] = 'AA-BB-CC-99-99-99'
        (Invoke-JuicerHomeNet -Now $NetDay.AddDays(2)).Compare | Should -BeNullOrEmpty
        (Read-JuicerHomeNet).Networks.Count | Should -Be 2
    }

    It 'guarda la primera y las nueve últimas, sin ninguna dirección ni nombre de nadie' {
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 3) (New-NetSeries 16)
        $m.Backend.State.Wlan = @{ Band = '5 GHz'; Channel = 44; WidthMHz = 80; Dbm = -58; Quality = 90; RxMbps = 866; TxMbps = 866; Ssid = 'CASA-GARCIA' }
        for ($i = 0; $i -lt 12; $i++) { [void](Invoke-JuicerHomeNet -Now $NetDay.AddDays($i)) }
        $runs = (Get-JuicerHomeNetState).History
        $runs.Count | Should -Be 10
        & (Get-Module WinJuicer) { param($Runs) $Runs | ForEach-Object { (ConvertTo-JuicerSortDate $_.At).Day } } $runs | Should -Be @(12, 15, 16, 17, 18, 19, 20, 21, 22, 23)
        $text = [IO.File]::ReadAllText($NetFile)
        $text | Should -Not -Match 'AA.?BB.?CC|GARCIA|192\.168|1\.1\.1\.1'
        $log = Join-Path (Get-JuicerHome) 'registro.log'
        if (Test-Path -LiteralPath $log) { [IO.File]::ReadAllText($log) | Should -Not -Match 'AA.?BB.?CC|GARCIA' }
        $runs[-1].Band | Should -Be '5 GHz'
        $runs[-1].Rssi | Should -Be -58
        (Get-JuicerHomeNetState).Good | Should -BeTrue
    }

    It 'un archivo dañado se aparta; uno ocupado no se pisa, y se dice que no se guardó' {
        [void](New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14))
        [IO.File]::WriteAllText($NetFile, '{ "Networks": 3')
        (Invoke-JuicerHomeNet -Now $NetDay).Saved | Should -BeTrue
        Test-Path -LiteralPath "$NetFile.dañado" | Should -BeTrue
        (Read-JuicerHomeNet).Networks.Count | Should -Be 1

        $before = [IO.File]::ReadAllText($NetFile)
        Mock -ModuleName WinJuicer Read-JuicerText { throw (New-Object IO.IOException 'ocupado') } -ParameterFilter { $Path -like '*conexion.json' }
        $r = Invoke-JuicerHomeNet -Now $NetDay.AddDays(1)
        $r.Saved | Should -BeFalse
        $r.SavedWhy | Should -BeLike 'No se ha podido guardar esta medida*Lo medido vale igual.'
        $r.Verdict.Id | Should -Be 'sin-carga'
        [IO.File]::ReadAllText($NetFile) | Should -Be $before
    }

    It 'avisa antes y después de escribir, para que nadie cierre a la mitad' {
        [void](New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14))
        $script:NetWrites = @()
        [void](Invoke-JuicerHomeNet -Now $NetDay -OnWrite { param($On) $script:NetWrites += "$On $(Test-Path -LiteralPath $script:NetFile)" })
        $NetWrites | Should -Be @('True False', 'False True')
    }

    It 'olvidar esta red borra la suya y no la de los demás; la última se lleva el archivo' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Remove-JuicerHomeNet | Should -BeFalse
        [void](Set-JuicerHomeNetSetup -Setup 'Router')
        $m.Backend.State.GatewayMacs[$NetRouter] = 'AA-BB-CC-99-99-99'
        Remove-JuicerHomeNet | Should -BeFalse
        [void](Set-JuicerHomeNetSetup -Setup 'Mesh')
        Remove-JuicerHomeNet | Should -BeTrue
        (Read-JuicerHomeNet).Networks.Count | Should -Be 1
        $m.Backend.State.GatewayMacs[$NetRouter] = $NetMac
        (Get-JuicerHomeNetState).Setup | Should -Be 'Router'
        Remove-JuicerHomeNet | Should -BeTrue
        Test-Path -LiteralPath $NetFile | Should -BeFalse
    }

    It 'las cifras para el operador llevan lo medido y nada de la casa' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        Set-NetLoad $m 'Down' 2 180
        $text = (Invoke-JuicerHomeNet -Load -Setup 'Router' -Now $NetDay).Figures
        $text | Should -BeLike 'Mi conexión, 12 de marzo de 2026, 18:05*Por cable, a 1 Gb/s. Tu PC va por cable al router.*hasta internet (1.1.1.1): 14 ms*Con una descarga a 100 Mb/s*180 ms*'
        $text | Should -Not -Match '192\.168'
    }
}

Describe 'Ping a otras ciudades' {
    BeforeAll {
        # Every city answers in its ms, 40 the first and 10 more each one after it.
        function New-CityMachine {
            Clear-NetFiles
            $m = New-FakeMachine
            Set-FakeNetwork $m @(New-FakeLink)
            $ms = 40
            foreach ($c in (& (Get-Module WinJuicer) { $script:NetCities })) { $m.Backend.State.TcpConnect["dynamodb.$($c.Region).amazonaws.com"] = @($ms); $ms += 10 }
            $m
        }
    }
    AfterEach { Clear-NetFiles }

    It 'ordena por lo medido, con la mediana, y sin tres respuestas dice «sin medir»' {
        $m = New-CityMachine
        $m.Backend.State.TcpConnect['dynamodb.eu-central-1.amazonaws.com'] = @(300, 31, 31.4, 30, 31)
        $m.Backend.State.TcpConnect['dynamodb.sa-east-1.amazonaws.com'] = @(20, $null, $null, 20, $null)
        $m.Backend.State.TcpConnect.Remove('dynamodb.ap-southeast-2.amazonaws.com')
        $r = Invoke-JuicerCityTest
        $r.Rows.Count | Should -Be 12
        $r.Rows[0].Text | Should -Be 'Fráncfort · 31 ms'
        $r.Nearest | Should -Be 31
        $r.Rows[1].City | Should -Be 'España (Aragón)'
        @($r.Rows | Select-Object -Last 2 | ForEach-Object { $_.Text }) | Should -Be @('São Paulo · sin medir', 'Sídney · sin medir')
        $r.Warning | Should -Be ''
        $r.Note | Should -BeLike '*no los servidores de tu juego*'
        # One that fails its first two is left alone.
        (Get-NetCalls $m 'tcp dynamodb.ap-southeast-2*').Count | Should -Be 2
        (Get-NetCalls $m 'tcp dynamodb.eu-west-3*').Count | Should -Be 5
        (Get-NetCalls $m 'ping*').Count | Should -Be 0
        Get-JuicerCityNotice | Should -BeLike '*12 centros de datos de Amazon*'
    }

    It 'si contestan todas igual de cerca, o por una VPN, lo dice' {
        $m = New-CityMachine
        foreach ($k in @($m.Backend.State.TcpConnect.Keys)) { $m.Backend.State.TcpConnect[$k] = @(1.2) }
        $r = Invoke-JuicerCityTest
        $r.Warning | Should -BeLike 'Algo en tu PC contesta por ellas*'
        $r.Nearest | Should -BeNullOrEmpty
        $m = New-CityMachine
        $m.Backend.State.Route = @{ Name = 'WireGuard'; Virtual = $true; Gateway = '10.0.0.1'; Servers = @() }
        (Invoke-JuicerCityTest).Warning | Should -BeLike 'Tu conexión sale por «WireGuard»*'
        $m.Backend.State.TcpConnect.Clear()
        $r = Invoke-JuicerCityTest
        $r.Warning | Should -BeLike 'No ha contestado ninguna.*'
        @($r.Rows | Where-Object { $null -ne $_.Ms }).Count | Should -Be 0
    }

    It 'habla de Marvel Rivals sólo si está en el PC' {
        [void](New-CityMachine)
        (Invoke-JuicerCityTest).Game | Should -Be ''
        Mock -ModuleName WinJuicer Get-JuicerKnownGameExes { 'marvel-win64-shipping.exe' }
        (Invoke-JuicerCityTest).Game | Should -BeLike 'Marvel Rivals deja elegir servidor.*Fráncfort y Varsovia*'
    }

    It 'se puede dejar a medias' {
        $m = New-CityMachine
        $r = Invoke-JuicerCityTest -ShouldStop { $m.Backend.State.Calls.Count -ge 3 }
        $r.Cancelled | Should -BeTrue
        (Get-NetCalls $m 'tcp*').Count | Should -Be 3
    }
}

Describe 'Vigilar mientras juego' {
    BeforeAll {
        # Ten minutes of an answer every half second; Pauses, where each pause of two seconds begins, in both places; Outside,
        # the same with the router well. InPerSecond: what this PC was receiving meanwhile.
        function New-NetWatchData {
            param([int[]]$Pauses = @(), [string]$At = '2026-03-12T22:00:00', [int]$Ticks = 1200, [string[]]$To = @('192.168.1.1', '1.1.1.1'), [int[]]$Outside = @(), [int64]$InPerSecond = 0)
            $near = New-Object 'double[]' $Ticks
            $far = New-Object 'double[]' $Ticks
            for ($i = 0; $i -lt $Ticks; $i++) { $near[$i] = 3; $far[$i] = 15 }
            foreach ($p in $Pauses) { for ($i = $p; $i -lt $p + 4; $i++) { $near[$i] = 300; $far[$i] = 320 } }
            foreach ($p in $Outside) { for ($i = $p; $i -lt $p + 4; $i++) { $far[$i] = 320 } }
            $ms = [long[]]@(if ($InPerSecond) { for ($i = 0; $i -le $Ticks / 2; $i++) { $i * 1000 } })
            $in = [long[]]@($ms | ForEach-Object { $_ / 1000 * $InPerSecond })
            $series = @{ '1.1.1.1' = $far }
            if ($To.Count -gt 1) { $series['192.168.1.1'] = $near }
            @{ Running = $false; Started = [datetime]$At; IntervalMs = 500; ElapsedMs = $Ticks * 500; Addresses = $To; Series = $series; Bytes = @{ Ms = $ms; In = $in; Out = [long[]]@($ms | ForEach-Object { 0 }) }; Scans = [long[]]@(); ScansHeard = $true }
        }

        # A match watched from beginning to end.
        function Invoke-NetWatched {
            param([hashtable]$Machine, [hashtable]$Data, [string]$Setup = '')
            $Machine.Backend.State.Watch = $Data
            [void](Start-JuicerNetWatch)
            Stop-JuicerNetWatch -Setup $Setup
        }
        # An hour, and where each of so many pauses begins.
        $script:NetHour = 7200
        $script:NetNine = @(1..9 | ForEach-Object { 700 * $_ })
    }
    BeforeEach { Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() } }
    AfterEach { Clear-NetFiles }

    It 'pregunta al router y a internet dos veces por segundo, y para sola a las tres horas' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        (Get-JuicerNetWatch).Running | Should -BeFalse
        (Start-JuicerNetWatch).Running | Should -BeTrue
        $guid = (New-FakeLink -Wireless).Guid
        @(Get-NetCalls $m 'watch*')[0] | Should -Be "watch 192.168.1.1,1.1.1.1 500 10800000 $guid"
        [void](Stop-JuicerNetWatch)
        [void](Start-JuicerNetWatch -Minutes 30)
        @(Get-NetCalls $m 'watch 192*')[1] | Should -Be "watch 192.168.1.1,1.1.1.1 500 1800000 $guid"
        { Start-JuicerNetWatch -Minutes 181 } | Should -Throw
        # Through a VPN, only internet; with no way out, it does not start.
        $m.Backend.State.Route = @{ Guid = 'x'; Name = 'WireGuard'; Virtual = $true; Gateway = '10.0.0.1'; Servers = @() }
        [void](Start-JuicerNetWatch)
        @(Get-NetCalls $m 'watch 1.1.1.1 *').Count | Should -Be 1
        $m = New-NetHome @(New-FakeLink) $null $null
        $m.Backend.State.Route = $null
        (Start-JuicerNetWatch).Why | Should -BeLike 'Ahora mismo Windows no tiene por dónde salir*'
        @(Get-NetCalls $m 'watch*').Count | Should -Be 0
    }

    It 'al pararla cuenta lo que vio y lo guarda una sola vez' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        $m.Backend.State.Watch = New-NetWatchData -Pauses 300, 700, 1000
        [void](Start-JuicerNetWatch)
        $w = Stop-JuicerNetWatch
        $w.Running | Should -BeFalse
        $w.Minutes | Should -Be 10
        $w.Moments.Count | Should -Be 3
        $w.Summary | Should -BeLike 'En 10 minutos ha habido 3 parones hasta internet: 3 dentro de casa.*'
        $w.Text | Should -BeLike 'Mi conexión, 12 de marzo de 2026, desde las 22:00*22:02 · parón de 2 s*(hasta 320 ms)*'
        $w.Text | Should -Not -Match '192\.168'
        $w.Saved | Should -BeTrue
        [void](Stop-JuicerNetWatch)
        $kept = @((Read-JuicerHomeNet).Networks.Values)[0].Watches
        @($kept).Count | Should -Be 1
        @($kept)[0].HomePauses | Should -Be 3
        @($kept)[0].Wireless | Should -BeTrue
        # And with that, the tweak for the pauses is offered.
        @((Get-JuicerHomeNetState).Offers | ForEach-Object { $_.Id }) | Should -Contain 'red.wifiescaneo'
    }

    It 'si al pararla el PC sale por otra red, la cuenta pero no la guarda' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        $m.Backend.State.Watch = New-NetWatchData -Pauses 300, 700, 1000
        [void](Start-JuicerNetWatch)
        # The cable, plugged in half way: the pauses of the wifi are not its own.
        $m.Backend.State.WatchGuid = '{00000000-0000-0000-0000-0000000000AA}'
        $w = Stop-JuicerNetWatch
        $w.Moments.Count | Should -Be 3
        $w.Saved | Should -BeFalse
        @($w.Advice).Count | Should -Be 0
        # The same adapter, on a network with another router.
        $m.Backend.State.Watch = New-NetWatchData -Pauses 300 -At '2026-03-14T22:00:00'
        [void](Start-JuicerNetWatch)
        $m.Backend.State.GatewayMacs['192.168.0.254'] = '02:00:00:00:00:99'
        $m.Backend.State.Route.Gateway = '192.168.0.254'
        (Stop-JuicerNetWatch).Saved | Should -BeFalse
        Test-Path -LiteralPath $NetFile | Should -BeFalse
    }

    It 'guarda las cinco últimas, y ninguna de menos de un minuto' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        $m.Backend.State.Watch = New-NetWatchData -Ticks 100
        [void](Start-JuicerNetWatch)
        (Stop-JuicerNetWatch).Saved | Should -BeFalse
        for ($i = 1; $i -le 7; $i++) {
            $m.Backend.State.Watch = New-NetWatchData -At "2026-03-0${i}T22:00:00"
            [void](Start-JuicerNetWatch)
            [void](Stop-JuicerNetWatch)
        }
        $kept = @(@((Read-JuicerHomeNet).Networks.Values)[0].Watches)
        $kept.Count | Should -Be 5
        & (Get-Module WinJuicer) { param($W) (ConvertTo-JuicerSortDate $W.At).Day } $kept[0] | Should -Be 3
    }

    It 'con y sin el ajuste compara, y si no sirve ofrece quitarlo' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        [void](Invoke-NetWatched $m (New-NetWatchData -Pauses 100, 250, 400, 550, 700, 850))
        Mock -ModuleName WinJuicer Test-JuicerNetApplied { $Id -eq 'red.wifiescaneo' }
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 100, 250, 400, 550, 700 -At '2026-03-13T22:00:00')
        $w.Compare.Helps | Should -BeFalse
        $w.Compare.Undo | Should -Be 'red.wifiescaneo'
        $w.Compare.Text | Should -BeLike '*No se nota mejora*'
        (Get-JuicerHomeNetState).Watches.Undo | Should -Be 'red.wifiescaneo'
    }

    It 'con tan pocos parones que puede ser casualidad no ofrece quitar el ajuste' {
        $m = New-NetHome @(New-FakeLink -Wireless) $null $null
        [void](Invoke-NetWatched $m (New-NetWatchData -Pauses 300, 700, 1000))
        Mock -ModuleName WinJuicer Test-JuicerNetApplied { $Id -eq 'red.wifiescaneo' }
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 300, 700 -At '2026-03-13T22:00:00')
        $null -eq $w.Compare.Helps | Should -BeTrue
        $w.Compare.Undo | Should -Be ''
        $w.Compare.Text | Should -BeLike '*vigila otra partida.'
    }

    It 'un PC por cable a un repetidor, de principio a fin: todo bien al medir, parones al jugar, mover el repetidor y comparar' {
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 3) (New-NetSeries 16)
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        Set-NetLoad $m 'Down' 9 24 90
        Set-NetLoad $m 'Up' 6 20 20
        $r = Invoke-JuicerHomeNet -Load -Now $NetDay
        $r.Verdict.Id | Should -Be 'bien'
        $r.Verdict.Detail | Should -BeLike '*usa «Vigilar mientras juego»*'

        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses $NetNine -Ticks $NetHour)
        $w.Saved | Should -BeTrue
        $w.Setup | Should -Be 'Repetidor'
        $w.Seen.HomePauses | Should -Be 9
        Get-NetFirst $w | Should -Be 'repetidor-sitio repetidor-5ghz repetidor-cable'
        $w.Advice[0].How | Should -BeLike '*vuelve a vigilar una partida y compara.'
        $w.Compare | Should -BeNullOrEmpty

        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 3000 -Ticks $NetHour -At '2026-03-13T22:00:00')
        $w.Compare.Result | Should -Be 'Mejor'
        $w.Compare.Text | Should -Be 'El 12 de marzo a las 22:00, 9 parones de casa en 60 minutos; el 13 de marzo a las 22:00, 1 en 60. Va mejor. Es poca muestra: confírmalo con otra partida.'
        $w.Compare.Undo | Should -Be ''
        # One can be chance: nothing to do for it.
        @($w.Advice).Count | Should -Be 0
        (Get-JuicerHomeNetState).Watches.Text | Should -Be $w.Compare.Text
    }

    It 'un portátil por wifi a un repetidor con un vídeo puesto, de principio a fin: el vídeo no tiene la culpa' {
        Mock -ModuleName WinJuicer Start-Sleep { $null = $Milliseconds }
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 3) (New-NetSeries 16)
        $m.Backend.State.Wlan = @{ Band = '5 GHz'; Channel = 44; WidthMHz = 80; Dbm = -58; Quality = 90; RxMbps = 866; TxMbps = 866 }
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        Set-NetLoad $m 'Down' 9 24 90
        Set-NetLoad $m 'Up' 6 20 20
        (Invoke-JuicerHomeNet -Load -Now $NetDay).Verdict.Id | Should -Be 'bien'

        # 10 Mb/s in a line that gives 90.
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses $NetNine -Ticks $NetHour -InPerSecond 1250000)
        $w.Seen.PcPauses | Should -Be 0
        $w.Seen.HomePauses | Should -Be 9
        $w.Moments[0].Text | Should -BeLike '*es de tu casa*(tu PC usaba 10 Mb/s de bajada)'
        Get-NetFirst $w | Should -Be 'wifi-del-router wifi-parones cable-al-router'
        $w.Advice[1].Fix | Should -Be 'red.wifiescaneo'
        # The same figures while it is seen from the page.
        (Get-JuicerHomeNetState).Watch.Seen.HomePauses | Should -Be 9

        # With the tweak on, another match.
        Mock -ModuleName WinJuicer Test-JuicerNetApplied { $Id -eq 'red.wifiescaneo' }
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 3000 -Ticks $NetHour -At '2026-03-13T22:00:00' -InPerSecond 1250000)
        $w.Compare.Helps | Should -BeTrue
        $w.Compare.Undo | Should -Be ''

        # A download that does fill it is this PC's, and that is what to stop.
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 300, 700 -At '2026-03-14T22:00:00' -InPerSecond 6250000)
        $w.Seen.PcPauses | Should -Be 2
        Get-NetFirst $w | Should -Be 'parar'
        $w.Advice[0].Why | Should -Be 'Varios parones fueron mientras este PC descargaba o subía algo.'
    }

    It 'qué lado se arregla: el de más parones, y con uno solo, ninguno' {
        $id = { param($In, $Out, $Unknown, $Pc) Get-JuicerWatchVerdictId @{ HomePauses = $In; OutPauses = $Out; UnknownPauses = $Unknown; PcPauses = $Pc } }
        & $id 1 1 1 1 | Should -Be ''
        & $id 2 0 0 0 | Should -Be 'reposo-casa'
        & $id 2 5 0 0 | Should -Be 'reposo-fuera'
        & $id 3 3 0 0 | Should -Be 'reposo-no-se-sabe'
        & $id 0 0 4 1 | Should -Be 'reposo-no-se-sabe'
        & $id 1 0 0 4 | Should -Be 'pc-ocupado'
        # Stopping a download is easy, but it does not take away the ones of the house.
        & $id 3 0 0 3 | Should -Be 'reposo-casa'
        Get-JuicerWatchVerdictId $null | Should -Be ''
    }

    It 'los de fuera acaban en el operador, y con una VPN o sin decir a qué te conectas también se sabe qué toca' {
        $m = New-NetHome @(New-FakeLink) $null $null
        $w = Invoke-NetWatched $m (New-NetWatchData -Outside 300, 700)
        Get-NetFirst $w | Should -Be 'otros-aparatos otra-hora operador'
        # It may have been using some of the line, and the list of pauses says how much.
        $w.Advice[0].Why | Should -BeLike 'Este PC no la estaba llenando,*'
        $w.Advice[1].Title | Should -Be 'Vigila también a otra hora'
        $w.Setup | Should -Be ''
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 300, 700 -At '2026-03-13T22:00:00')
        $w.Advice[0].Id | Should -Be 'mirar-aparato'
        # Everything goes through the VPN: nothing that was seen is of this house.
        $m.Backend.State.Route = @{ Guid = 'x'; Name = 'WireGuard'; Virtual = $true; Gateway = '10.0.0.1'; Servers = @() }
        $w = Invoke-NetWatched $m (New-NetWatchData -Outside 300, 700 -To '1.1.1.1')
        @($w.Advice).Count | Should -Be 0
        $w.Saved | Should -BeFalse
    }

    It 'si Windows no dice cuál es el router no se guarda, pero el consejo sale igual, con lo que se acaba de decir' {
        $m = New-NetHome @(New-FakeLink) $null $null
        $m.Backend.State.GatewayMacs.Clear()
        $w = Invoke-NetWatched $m (New-NetWatchData -Pauses 300, 700) -Setup 'Repetidor'
        $w.Saved | Should -BeFalse
        $w.Setup | Should -Be 'Repetidor'
        $w.Advice[0].Id | Should -Be 'repetidor-sitio'
    }

    It 'compara la última con la anterior: a peor, igual, y con lo que haya cambiado entre medias' {
        $w = { param($Day, $Pauses, $Minutes = 60, $Over = @{}) $r = @{ At = "2026-03-${Day}T22:10:00"; Minutes = $Minutes; HomePauses = $Pauses; OutPauses = 0; UnknownPauses = 0; PcPauses = 0; ScanPauses = 0; Tweak = $false; Wireless = $false; Medium = 'Cable'; Setup = 'Repetidor' }; foreach ($k in $Over.Keys) { $r[$k] = $Over[$k] }; $r }
        $now = [datetime]'2026-03-14T23:30:00'
        $c = Compare-JuicerWatchDays @((& $w 12 1), (& $w 14 9)) $now
        $c.Result | Should -Be 'Peor'
        $c.Text | Should -Be 'El 12 de marzo a las 22:10, 1 parón de casa en 60 minutos; hoy a las 22:10, 9 en 60. Va peor: si has cambiado algo en casa, vuelve a como estaba y vigila otra vez.'
        (Compare-JuicerWatchDays @((& $w 12 4), (& $w 14 2)) $now).Text | Should -BeLike '*No hay diferencia clara con tan pocas partidas.'
        (Compare-JuicerWatchDays @((& $w 12 1), (& $w 14 0)) $now).Text | Should -BeLike '*Las dos veces, casi ninguno.'
        # By another way, both are named.
        $c = Compare-JuicerWatchDays @((& $w 12 9), (& $w 14 0 60 @{ Wireless = $true; Medium = 'Wifi'; Setup = 'Router' })) $now
        $c.Result | Should -Be 'Mejor'
        $c.Text | Should -BeLike 'El 12 de marzo a las 22:10 (por cable a un repetidor), 9 parones de casa en 60 minutos; hoy a las 22:10 (por wifi al router), 0 en 60.*'
        # A router that does not answer: they are not said to be of the house.
        $c = Compare-JuicerWatchDays @((& $w 12 0 60 @{ UnknownPauses = 9 }), (& $w 14 0 60 @{ UnknownPauses = 1 })) $now
        $c.Result | Should -Be 'Mejor'
        $c.Text | Should -BeLike '*, 9 parones en 60 minutos;*'
        # All from outside: nobody is sent to put his house as it was.
        $c = Compare-JuicerWatchDays @((& $w 12 0 60 @{ OutPauses = 1 }), (& $w 14 0 60 @{ OutPauses = 9 })) $now
        $c.Text | Should -BeLike '*1 parón de tu router hacia fuera en 60*Va peor. Apunta las horas*operador.'
        # Fewer at home and more outside: both are said.
        $c = Compare-JuicerWatchDays @((& $w 12 9), (& $w 14 0 60 @{ OutPauses = 9 })) $now
        $c.Result | Should -Be 'Mejor'
        $c.Text | Should -BeLike '*9 parones de casa en 60 minutos;*En casa va mejor, pero de tu router hacia fuera va peor: 0 antes y 9 ahora.'
        # One kept by an older version, without those figures; and one that is too short.
        $old = @{ At = '2026-03-10T22:10:00'; Minutes = 60; HomePauses = 9; ScanPauses = 0; Tweak = $false; Wireless = $false }
        (Compare-JuicerWatchDays @($old, (& $w 12 0 9), (& $w 14 0)) $now).Text | Should -BeLike 'El 10 de marzo*Va mejor.*'
        # By wifi, with and without the tweak is another comparison.
        $air = @{ Wireless = $true; Medium = 'Wifi' }
        Compare-JuicerWatchDays @((& $w 12 9 60 @{ Wireless = $true; Medium = 'Wifi'; Tweak = $true }), (& $w 14 0 60 $air)) $now | Should -BeNullOrEmpty
        Compare-JuicerWatchDays @((& $w 14 0)) $now | Should -BeNullOrEmpty
        Compare-JuicerWatchDays $null $now | Should -BeNullOrEmpty
    }

    It 'si nunca se puso, pararla no hace nada' {
        [void](New-NetHome @(New-FakeLink) $null $null)
        $w = Stop-JuicerNetWatch
        $w.Text | Should -Be ''
        $w.Saved | Should -BeFalse
        Test-Path -LiteralPath $NetFile | Should -BeFalse
    }
}

Describe 'Mi red: lo que ya se sabía sin medir' {
    BeforeEach { Mock -ModuleName WinJuicer Get-JuicerEvents { return , @() } }
    AfterEach { Clear-NetFiles }

    It 'abrir «Mi red» no pregunta nada a nadie' {
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 1) (New-NetSeries 14)
        [void](Get-JuicerHomeNetState)
        foreach ($like in 'ping*', 'tcp*', 'load*', 'watch*') { (Get-NetCalls $m $like).Count | Should -Be 0 -Because $like }
    }

    It 'el diagnóstico usa lo que se dijo en «Mi red»' {
        $m = New-NetHome @(New-FakeLink) $null $null
        @(Get-JuicerNetworkAudit | Where-Object { $_.Severity -eq 'Ok' }).Count | Should -Be 1
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        @(Get-JuicerNetworkAudit | Where-Object { $_.Title -like 'Por cable hasta el repetidor*' }).Count | Should -Be 1
        (Get-NetCalls $m 'ping*').Count | Should -Be 0
        # And the quick test, too.
        $lost = @{ 5 = $null; 6 = $null; 18 = $null }
        $m.Backend.State.Ping[$NetRouter] = New-NetSeries 3 $lost
        $m.Backend.State.Ping[$NetFar] = New-NetSeries 16 $lost
        $f = @((Invoke-JuicerConnectionTest).Findings | Where-Object { $_.Title -like '*dentro de casa*' })
        $f.Count | Should -Be 1
        $f[0].Detail | Should -BeLike 'Tu cable sólo llega al repetidor*'
        $f[0].Go | Should -Be 'TabRed'
    }

    It 'sin señal en la prueba rápida por cable, y con ella por wifi' {
        $m = New-NetHome @(New-FakeLink -Wireless) (New-NetSeries 3) (New-NetSeries 16)
        $m.Backend.State.Wlan = @{ Band = '2,4 GHz'; Channel = 6; WidthMHz = 20; Dbm = -80; Quality = 40; RxMbps = 40; TxMbps = 20 }
        $t = @((Invoke-JuicerConnectionTest).Findings | ForEach-Object { $_.Title })
        $t | Should -Contain 'Te llega poca señal (-80 dBm)'
        # Joined to a repeater, nobody is sent to put one.
        [void](Set-JuicerHomeNetSetup -Setup 'Repetidor')
        foreach ($f in @((Invoke-JuicerConnectionTest).Findings) + @((Get-JuicerHomeNetState).Findings) | Where-Object { $_.Title -like 'Te llega poca señal*' }) { $f.Detail | Should -BeLike 'Acerca el PC al repetidor.*' }
        @((Get-JuicerHomeNetState).Findings | Where-Object { $_.Title -like 'Te llega poca señal*' }).Count | Should -Be 1
        # Damaged frames are of the cable, so only by cable.
        $m = New-NetHome @(New-FakeLink) (New-NetSeries 3) (New-NetSeries 16)
        $m.Backend.State.Wlan = @{ Band = '2,4 GHz'; Channel = 6; WidthMHz = 20; Dbm = -80; Quality = 40; RxMbps = 40; TxMbps = 20 }
        $m.Backend.State.NetBytes[(New-FakeLink).Guid] = @(@{ In = 0; Out = 0; InErrors = 0 }, @{ In = 100; Out = 0; InErrors = 9 })
        $t = @((Invoke-JuicerConnectionTest).Findings | ForEach-Object { $_.Title })
        @($t | Where-Object { $_ -like '*señal*' }).Count | Should -Be 0
        $t | Should -Contain 'Durante la prueba han llegado 9 paquetes estropeados por el cable'
    }

    It 'el desinstalador se lo lleva: no está entre lo que se queda' {
        $keep = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Uninstall.ps1'))
        $keep | Should -Match "'registro\*\.log'"
        $keep | Should -Not -Match 'conexion'
    }
}

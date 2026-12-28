# La protección contra contenido adulto, ronda 4: lo que se mira antes de activarla, la búsqueda segura
# de Brave, los sitios bloqueados enteros, su tarea, los proxies, los buscadores, los días y la ayuda.
# Todo sobre la máquina en memoria; lo que necesita Windows sólo lee.

BeforeDiscovery {
    $script:RealWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Mod = Get-Module WinJuicer
    $script:Key = 'HKLM\SOFTWARE\WinJuicer\Proteccion'
    $script:Fox = 'HKLM\SOFTWARE\Policies\Mozilla\Firefox'
    $script:FoxList = "$script:Fox\WebsiteFilter\Block"
    $script:Chromium = @('HKLM\SOFTWARE\Policies\Google\Chrome', 'HKLM\SOFTWARE\Policies\Microsoft\Edge', 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave')
    $script:Family = @('185.228.168.168', '185.228.169.168')
    $script:Spare = @('1.1.1.3', '1.0.0.3')

    # Ethernet and Wi-Fi, both by DHCP, and nothing answering out there.
    function New-ShieldMachine {
        $machine = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $wired = '{22222222-AAAA-BBBB-CCCC-000000000001}'
        $wifi = '{22222222-AAAA-BBBB-CCCC-000000000002}'
        [void]$machine.Backend.State.Adapters.Add(@{ Guid = $wired; Name = 'Ethernet'; Description = 'Tarjeta'; Wireless = $false; LinkSpeed = 1000000000 })
        [void]$machine.Backend.State.Adapters.Add(@{ Guid = $wifi; Name = 'Wi-Fi'; Description = 'Tarjeta'; Wireless = $true; LinkSpeed = 866000000 })
        foreach ($family in 'Tcpip', 'Tcpip6') {
            foreach ($guid in $wired, $wifi) { Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\$family\Parameters\Interfaces\$guid" 'NameServer' 'String' '' }
        }
        $machine
    }

    # The entries of a browser's list, sorted; and by number, as «1=ejemplo.com».
    function Get-ListEntry {
        param([string]$Path, [switch]$Numbered)
        $numbers = Get-JuicerRegValueNames $Path
        @($numbers | ForEach-Object { $value = [string](Read-JuicerReg $Path $_).Value; if ($Numbered) { "$_=$value" } else { $value } } | Sort-Object)
    }

    # The whole registry of the fake machine as text, and all it was asked to do: to see that nothing was written.
    function Get-MachineText {
        param($Machine)
        $lines = foreach ($k in @($Machine.Backend.State.Keys.Values | Sort-Object { $_.Path })) {
            $k.Path
            foreach ($v in @($k.Values.Values | Sort-Object { $_.Name })) { "  $($v.Name)=$(@($v.Value) -join '|')" }
        }
        (@($lines) + @($Machine.Backend.State.Calls) + [string]$Machine.Backend.State.Hosts) -join "`n"
    }

    # As somebody has it who turned it on with an earlier version.
    function Set-OldShield {
        param([int]$Level, [string[]]$Blocked = @())
        Write-JuicerReg $Key 'Nivel' 'DWord' $Level
        Write-JuicerReg $Key 'Activada' 'DWord' 1
        Write-JuicerReg $Key 'Desde' 'String' '2026-01-10T09:00:00'
        if ($Blocked.Count -gt 0) { Write-JuicerReg $Key 'Bloqueadas' 'MultiString' $Blocked }
    }
}

Describe 'Antes de activar la protección' {
    BeforeEach {
        $script:M = New-ShieldMachine
        $script:State = $M.Backend.State
    }

    It 'con el filtro al alcance no dice nada, y mirar no cambia nada' {
        $before = Get-MachineText $M
        foreach ($level in 1, 2) {
            $p = Get-JuicerShieldPreflight $level
            $p.Stop | Should -BeFalse
            @($p.Items).Count | Should -Be 0
        }
        Get-MachineText $M | Should -Be $before
        Test-JuicerShield | Should -BeFalse
    }

    It 'la red no deja salir al DNS del filtro: aquí no' {
        foreach ($ip in $Family + @('185.228.168.10', '185.228.169.11') + $Spare) { [void]$State.DnsDown.Add($ip) }
        $State.Resolve['www.msftconnecttest.com|'] = @('13.107.4.52')
        $before = Get-MachineText $M
        foreach ($level in 1, 2) {
            $p = Get-JuicerShieldPreflight $level
            $p.Stop | Should -BeTrue
            @($p.Items).Count | Should -Be 1
            $p.Items[0].Key | Should -Be 'Red'
            $p.Items[0].Text | Should -BeLike '*no se abra ninguna web*Prueba en otra red.'
        }
        Get-MachineText $M | Should -Be $before
        # Already on, and going up to the strict one: it is not a matter of turning it on.
        $p.Items[0].Text | Should -BeLike '*Si la activas aquí*'
        Set-OldShield 1
        (Get-JuicerShieldPreflight 2).Items[0].Text | Should -BeLike '*Si pasas a la estricta aquí*'
        # The second filter is enough: that is what the protection would use there.
        $State.DnsDown.Remove('1.0.0.3')
        (Get-JuicerShieldPreflight 2).Stop | Should -BeFalse
    }

    It 'sin conexión, o si la comprobación falla, no afirma nada' {
        foreach ($ip in $Family + $Spare) { [void]$State.DnsDown.Add($ip) }
        $p = Get-JuicerShieldPreflight 2
        $p.Stop | Should -BeFalse
        @($p.Items | ForEach-Object { $_.Key }) | Should -Be @('SinConexion')
        $M.Backend.ResolveName = { throw 'roto' }
        $M.Backend.DnsRoute = { throw 'roto' }
        $p = Get-JuicerShieldPreflight 2
        $p.Stop | Should -BeFalse
        @($p.Items | ForEach-Object { $_.Key }) | Should -Be @('SinComprobar', 'SinRuta')
    }

    It 'avisa de la VPN o Hyper-V por donde se sale, por su nombre, y del PC de una empresa' {
        $State.Route = @{ Name = 'vEthernet (Externo)'; Description = 'Hyper-V'; Virtual = $true; Servers = @('10.0.0.1') }
        $State.DomainJoined = $true
        $p = Get-JuicerShieldPreflight 2
        $p.Stop | Should -BeFalse
        @($p.Items | ForEach-Object { $_.Key }) | Should -Be @('Virtual', 'Empresa')
        $p.Items[0].Text | Should -BeLike '*«vEthernet (Externo)»*no se abra ninguna web*no se puede deshacer*'
        (Get-JuicerShieldPreflight 1).Items[0].Text | Should -BeLike '*puede que no se filtre nada.'
        $State.Route.Virtual = $false
        $State.DomainJoined = $false
        @((Get-JuicerShieldPreflight 2).Items).Count | Should -Be 0
    }

    It 'la tarea no la hace nunca' {
        Mock -ModuleName WinJuicer Wait-JuicerShieldPause { }
        Mock -ModuleName WinJuicer Get-JuicerShieldPreflight { $null }
        [void](Enable-JuicerShield)
        [void](Invoke-JuicerShieldUpkeep)
        Should -Invoke -ModuleName WinJuicer Get-JuicerShieldPreflight -Times 0 -Exactly
    }
}

Describe 'La búsqueda segura de Brave no depende de una sola pregunta' {
    BeforeEach {
        $script:M = New-ShieldMachine
        $script:State = $M.Backend.State
        $script:Seed = @(& $Mod { $script:ShieldBraveSafeSeed })
    }

    It 'Windows no contesta y un servidor del filtro sí: esa, y se guarda' {
        $State.Resolve['forcesafe.search.brave.com|185.228.169.168'] = @('203.0.113.9')
        [void](Enable-JuicerShield)
        $State.Hosts | Should -Match '(?m)^203\.0\.113\.9 search\.brave\.com\r?$'
        @((Read-JuicerReg $Key 'BraveSegura').Value) | Should -Be @('203.0.113.9')
        # Saved now, one failure does not go round the servers again: the last one stays.
        $State.Resolve.Clear()
        $asked = New-Object System.Collections.ArrayList
        $inner = $M.Backend.ResolveName
        $M.Backend.ResolveName = { param($Name, $Server) [void]$asked.Add("$Name|$Server"); & $inner $Name $Server }.GetNewClosure()
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        @($asked) | Should -Be @('forcesafe.search.brave.com|')
        $State.Hosts | Should -Match '(?m)^203\.0\.113\.9 search\.brave\.com\r?$'
    }

    It 'no contesta nadie, o sólo con direcciones de casa: las que trae la versión, que no se guardan' {
        $Seed.Count | Should -BeGreaterThan 0
        foreach ($answer in @($null, @('192.168.1.1', '0.0.0.0'))) {
            $script:M = New-ShieldMachine
            if ($answer) { foreach ($server in @('') + $Family) { $M.Backend.State.Resolve["forcesafe.search.brave.com|$server"] = $answer } }
            [void](Enable-JuicerShield)
            foreach ($ip in $Seed) { $M.Backend.State.Hosts | Should -Match ('(?m)^' + [regex]::Escape($ip) + ' search\.brave\.com\r?$') }
            $M.Backend.State.Hosts | Should -Not -Match '0\.0\.0\.0 search\.brave\.com'
            Read-JuicerReg $Key 'BraveSegura' | Should -BeNullOrEmpty
            @(Repair-JuicerShield) | Should -BeNullOrEmpty
        }
    }

    It 'sólo si la versión no trajera ninguna se bloquea, y no echa la culpa a la conexión' {
        try {
            & $Mod { $script:ShieldBraveSafeSeed = @() }
            [void](Enable-JuicerShield)
            $State.Hosts | Should -Match '(?m)^0\.0\.0\.0 search\.brave\.com\r?$'
            $line = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like 'Brave Search*' })
            $line.Count | Should -Be 1
            $line[0].Ok | Should -BeNullOrEmpty
            $line[0].Detail | Should -BeLike '*averiguar la dirección de su búsqueda segura*'
            $line[0].Detail | Should -Not -BeLike '*hace falta conexión*'
        } finally {
            & $Mod { param($List) $script:ShieldBraveSafeSeed = $List } $Seed
        }
    }
}

Describe 'Un sitio bloqueado se cierra entero en los navegadores' {
    BeforeEach {
        $script:M = New-ShieldMachine
    }

    It 'qué dominio se cierra entero: <Site> -> <Domain>' -ForEach @(
        @{ Site = 'ejemplo.com'; Domain = 'ejemplo.com' }
        @{ Site = 'https://www.Ejemplo.es/foto?x=1'; Domain = 'ejemplo.es' }
        @{ Site = 'fotos.ejemplo.com'; Domain = 'fotos.ejemplo.com' }
        @{ Site = 'tienda.com.es'; Domain = 'tienda.com.es' }
        @{ Site = 'com.es'; Domain = $null }
        @{ Site = 'co.uk'; Domain = $null }
        @{ Site = 'gob.mx'; Domain = $null }
        @{ Site = 'google.com'; Domain = $null }
        @{ Site = 'www.steampowered.com'; Domain = $null }
        @{ Site = 'mail.google.com'; Domain = 'mail.google.com' }
        @{ Site = 'no es una web'; Domain = $null }
    ) {
        & $Mod { param($s) Get-JuicerShieldSiteDomain $s } $Site | Should -Be $Domain
    }

    It 'en las cuatro listas, y a la segunda no hay nada que hacer' {
        [void](Enable-JuicerShield -Level 1)
        foreach ($path in $Chromium) { Get-ListEntry "$path\URLBlocklist" | Should -BeNullOrEmpty }
        @(Add-JuicerShieldBlock 'ejemplo.com') | Should -Be @('ejemplo.com', 'www.ejemplo.com')
        foreach ($path in $Chromium) {
            Get-ListEntry "$path\URLBlocklist" -Numbered | Should -Be @('1=ejemplo.com')
            (Read-JuicerReg "$path\URLBlocklist" '1').Kind | Should -Be 'String'
        }
        Get-ListEntry $FoxList -Numbered | Should -Be @('1=*://*.ejemplo.com/*')
        @((Read-JuicerReg $Key 'SitiosEnteros').Value) | Should -Be @('ejemplo.com')
        # The names stay in the hosts file: they are for everything that is not one of those browsers.
        $M.Backend.State.Hosts | Should -Match '(?m)^0\.0\.0\.0 www\.ejemplo\.com\r?$'
        $before = Get-MachineText $M
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        Get-MachineText $M | Should -Be $before
        # A name that hangs from it adds nothing to the lists.
        [void](Add-JuicerShieldBlock 'fotos.ejemplo.com')
        Get-ListEntry "$($Chromium[0])\URLBlocklist" | Should -Be @('ejemplo.com')
        (Get-JuicerShieldInfo).Blocked.Sites | Should -Be @('ejemplo.com')
    }

    It 'si alguien borra una entrada, vuelve, y los navegadores se enteran' {
        [void](Enable-JuicerShield -Level 1)
        [void](Add-JuicerShieldBlock @('uno.example', 'dos.example'))
        Remove-JuicerReg "$($Chromium[1])\URLBlocklist" '1'
        Remove-JuicerReg $Key 'Navegadores'
        $c = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*sitios que bloqueaste enteros' })
        $c.Count | Should -Be 1
        $c[0].Ok | Should -Be $false
        $c[0].Title | Should -BeLike 'En Edge falta*'
        $M.Backend.State.Calls.Clear()
        @(Repair-JuicerShield) | Should -Be @('Edge: sitios bloqueados enteros')
        Get-ListEntry "$($Chromium[1])\URLBlocklist" | Should -Be @('dos.example', 'uno.example')
        Read-JuicerReg $Key 'Navegadores' | Should -Not -BeNullOrEmpty
        @($M.Backend.State.Calls) | Should -Contain 'RefreshPolicyEx'
        @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*sitios que bloqueaste enteros' }).Count | Should -Be 0
    }

    It 'las entradas de otros se quedan como están, con sus huecos' {
        [void](Enable-JuicerShield -Level 1)
        $list = "$($Chromium[0])\URLBlocklist"
        Write-JuicerReg $list '1' 'String' 'empresa.example'
        Write-JuicerReg $list '3' 'String' 'otra.example/ruta'
        [void](Add-JuicerShieldBlock @('uno.example', 'dos.example'))
        Get-ListEntry $list -Numbered | Should -Be @('1=empresa.example', '2=dos.example', '3=otra.example/ruta', '4=uno.example')
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
    }

    It 'Firefox: la lista empieza siempre en 1, sin tocar lo que no es nuestro' {
        [void](Enable-JuicerShield -Level 1)
        [void](Add-JuicerShieldBlock @('uno.example', 'dos.example', 'tres.example'))
        Remove-JuicerReg $FoxList '1'
        @(Repair-JuicerShield) | Should -Be @('Firefox: sitios bloqueados enteros')
        $numbers = Get-JuicerRegValueNames $FoxList
        @($numbers | Sort-Object) | Should -Be @('1', '2', '3')
        Get-ListEntry $FoxList | Should -Be @('*://*.dos.example/*', '*://*.tres.example/*', '*://*.uno.example/*')
        # With somebody else's entry in it, only what is missing.
        Write-JuicerReg $FoxList '7' 'String' '*://empresa.example/*'
        Remove-JuicerReg $FoxList '1'
        [void](Repair-JuicerShield)
        (Read-JuicerReg $FoxList '7').Value | Should -Be '*://empresa.example/*'
        @(Get-ListEntry $FoxList).Count | Should -Be 4
    }

    It 'con la lista llena no se cambia nada, y se dice' {
        [void](Enable-JuicerShield -Level 1)
        $list = "$($Chromium[2])\URLBlocklist"
        for ($n = 1; $n -le 1000; $n++) { Write-JuicerReg $list ([string]$n) 'String' "sitio$n.example" }
        [void](Add-JuicerShieldBlock 'ejemplo.com')
        $numbers = Get-JuicerRegValueNames $list
        $numbers.Count | Should -Be 1000
        Get-ListEntry "$($Chromium[0])\URLBlocklist" | Should -Be @('ejemplo.com')
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        $c = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*Brave está llena' })
        $c.Count | Should -Be 1
        $c[0].Ok | Should -BeNullOrEmpty
    }

    It 'si Firefox ya tiene la suya en un solo valor, de otro, no se toca y se dice' {
        $json = '{"Block":["*://empresa.example/*"]}'
        Write-JuicerReg $Fox 'WebsiteFilter' 'MultiString' @($json)
        [void](Enable-JuicerShield -Level 1)
        [void](Add-JuicerShieldBlock 'ejemplo.com')
        @((Read-JuicerReg $Fox 'WebsiteFilter').Value) | Should -Be @($json)
        Get-ListEntry $FoxList | Should -BeNullOrEmpty
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        $c = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like 'Firefox ya tiene una lista*' })
        $c.Count | Should -Be 1
        $c[0].Ok | Should -BeNullOrEmpty
        $c[0].Detail | Should -BeLike '*No se ha tocado*'
    }

    It 'quien bloqueó Tumblr con una versión anterior tiene ya cerrados sus blogs' {
        Set-OldShield 1 @(& $Mod { $script:ShieldPresets.Tumblr.Hosts })
        @(Repair-JuicerShield) | Should -Contain 'Chrome: sitios bloqueados enteros'
        foreach ($path in $Chromium) { Get-ListEntry "$path\URLBlocklist" | Should -Be @('tumblr.com') }
        Get-ListEntry $FoxList | Should -Be @('*://*.tumblr.com/*')
        @((Read-JuicerReg $Key 'SitiosEnteros').Value) | Should -Be @('tumblr.com')
        (Get-JuicerShieldInfo).Narrow | Should -BeNullOrEmpty
    }

    It 'lo escrito a mano con una versión anterior no se amplía hasta que se pide' {
        Set-OldShield 1 @('com.es', 'ejemplo.com', 'www.com.es', 'www.ejemplo.com')
        [void](Repair-JuicerShield)
        foreach ($path in $Chromium) { Get-ListEntry "$path\URLBlocklist" | Should -BeNullOrEmpty }
        # «com.es» cannot be closed whole, so it is not offered.
        @((Get-JuicerShieldInfo).Narrow) | Should -Be @('ejemplo.com')
        Get-JuicerShieldWholeNotice | Should -BeLike '*todas las direcciones que terminan en .ejemplo.com. Es para siempre.'
        @(Add-JuicerShieldWholeSites) | Should -Be @('ejemplo.com')
        Get-ListEntry "$($Chromium[0])\URLBlocklist" | Should -Be @('ejemplo.com')
        @((Get-JuicerShieldInfo).Narrow).Count | Should -Be 0
        Get-JuicerShieldWholeNotice | Should -Be ''
        @(Add-JuicerShieldWholeSites) | Should -BeNullOrEmpty
    }

    It 'volver a bloquear a mano un sitio de antes lo cierra entero, y lo dice' {
        Set-OldShield 1 @('ejemplo.com', 'www.ejemplo.com')
        [void](Repair-JuicerShield)
        @(Add-JuicerShieldBlock 'ejemplo.com') | Should -Be @('*.ejemplo.com')
        @(Add-JuicerShieldBlock 'ejemplo.com') | Should -BeNullOrEmpty
    }

    It 'sin la protección puesta no se puede ampliar nada' {
        { Add-JuicerShieldWholeSites @('ejemplo.com') } | Should -Throw '*no está activada*'
        Read-JuicerReg $Key 'SitiosEnteros' | Should -BeNullOrEmpty
    }

    It 'deshacer un cambio de una versión anterior no se lleva las listas' {
        [void](Enable-JuicerShield -Level 1)
        [void](Add-JuicerShieldBlock 'ejemplo.com')
        $chrome = $Chromium[0]
        Write-JuicerReg $chrome 'PromotionalTabsEnabled' 'DWord' 0
        Save-JuicerJournal @(@{ Id = 'viejo.chrome'; Title = 'Chrome'; Category = 'Otros'; Reboot = 'No'; AppliedAt = '2026-01-01T00:00:00'; Actions = @(@{ Type = 'Registry'; Id = "reg|$($chrome.ToLowerInvariant())|promotionaltabsenabled"; Path = $chrome; Name = 'PromotionalTabsEnabled'; Old = $null; CreatedKeys = @("$chrome\URLBlocklist", $chrome) }) })
        (Undo-JuicerTweak 'viejo.chrome').Outcome | Should -Be 'Deshecho'
        [void](Undo-JuicerAll)
        Read-JuicerReg $chrome 'PromotionalTabsEnabled' | Should -BeNullOrEmpty
        Get-ListEntry "$chrome\URLBlocklist" | Should -Be @('ejemplo.com')
        Get-ListEntry $FoxList | Should -Be @('*://*.ejemplo.com/*')
    }

    It 'lo que se dice antes de confirmar: el sitio entero, y lo que no se puede cerrar así' {
        Get-JuicerShieldBlockNotice @('google.com') | Should -BeLike 'Se bloquean google.com y www.google.com. Si la web usa otras direcciones, como m.google.com, añádelas también. Es para siempre.'
        $two = Get-JuicerShieldBlockNotice @('uno.example', 'dos.example')
        $two | Should -BeLike '*se bloquean esos sitios enteros*terminan en .uno.example y .dos.example, como m.uno.example.*'
        $mixed = Get-JuicerShieldBlockNotice @('uno.example', 'com.es')
        $mixed | Should -BeLike '*se bloquea uno.example entero*como m.com.es, añádelas también*'
    }
}

Describe 'La tarea de la protección' {
    BeforeEach {
        $script:M = New-ShieldMachine
        $script:Pauses = 0
        Mock -ModuleName WinJuicer Wait-JuicerShieldPause { $script:Pauses++ }
    }

    It 'una pregunta perdida no la pasa al filtro de reserva, que filtra menos' {
        $left = @{ Lost = 2 }
        $M.Backend.DnsProbe = { param($Server) if ($Server -like '185.*') { $left.Lost--; return ($left.Lost -lt 0) }; $true }.GetNewClosure()
        & $Mod { Select-JuicerShieldDns 2 } | Should -Be 'CleanBrowsingFamilia'
        $Pauses | Should -Be 1
    }

    It 'si el primero no contesta de verdad, el de reserva; sin internet, ninguna espera' {
        $asked = New-Object System.Collections.ArrayList
        $M.Backend.DnsProbe = { param($Server) [void]$asked.Add($Server); $Server -notlike '185.*' }.GetNewClosure()
        & $Mod { Select-JuicerShieldDns 2 } | Should -Be 'Cloudflare'
        $Pauses | Should -Be 2
        @($asked | Where-Object { $_ -like '185.*' }).Count | Should -Be 6
        $script:Pauses = 0
        $M.Backend.DnsProbe = { param($Server) $null = $Server; $false }
        & $Mod { Select-JuicerShieldDns 2 } | Should -Be 'CleanBrowsingFamilia'
        $Pauses | Should -Be 0
    }

    It 'una red que se conecta mientras trabaja recibe el filtro en la misma vuelta' {
        [void](Enable-JuicerShield)
        $script:Late = '{22222222-AAAA-BBBB-CCCC-000000000003}'
        Mock -ModuleName WinJuicer Wait-JuicerShieldPause {
            $script:Pauses++
            if ($script:Pauses -eq 1) { [void]$script:M.Backend.State.Adapters.Add(@{ Guid = $script:Late; Name = 'Wi-Fi USB'; Description = 'Tarjeta'; Wireless = $true; LinkSpeed = 1 }) }
        }
        Remove-JuicerReg $Chromium[0] 'DnsOverHttpsMode'
        $fixed = @(Invoke-JuicerShieldUpkeep)
        (Get-JuicerDnsServers $Late).V4 | Should -Be $Family
        @($fixed | Where-Object { $_ -like 'DNS filtrado*Wi-Fi USB' }).Count | Should -Be 1
        $fixed | Should -Contain 'Chrome: sin DNS cifrado propio (usa el filtrado)'
        $Pauses | Should -Be 2
    }

    It 'tres vueltas como mucho, y una si no hay nada que hacer' {
        [void](Enable-JuicerShield)
        @(Invoke-JuicerShieldUpkeep) | Should -BeNullOrEmpty
        $Pauses | Should -Be 0
        Mock -ModuleName WinJuicer Repair-JuicerShield { 'algo que no para de cambiar' }
        @(Invoke-JuicerShieldUpkeep) | Should -Be @('algo que no para de cambiar')
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 3 -Exactly
        $Pauses | Should -Be 2
    }

    It 'sin la protección puesta no hace nada' {
        $before = Get-MachineText $M
        @(Invoke-JuicerShieldUpkeep) | Should -BeNullOrEmpty
        Get-MachineText $M | Should -Be $before
    }
}

Describe 'Sin proxy ni la VPN de Firefox, en la estricta' {
    BeforeEach {
        $script:M = New-ShieldMachine
    }

    It 'la equilibrada no toca nada de eso: se dijo que las VPN siguen funcionando' {
        [void](Enable-JuicerShield -Level 1)
        foreach ($path in $Chromium) {
            Read-JuicerReg $path 'ProxySettings' | Should -BeNullOrEmpty
            Read-JuicerReg $path 'ProxyMode' | Should -BeNullOrEmpty
        }
        Read-JuicerReg $Fox 'IPProtectionAvailable' | Should -BeNullOrEmpty
    }

    It 'la estricta sí, y si se borra vuelve' {
        [void](Enable-JuicerShield)
        foreach ($path in $Chromium) {
            (Read-JuicerReg $path 'ProxySettings').Value | Should -Be '{"ProxyMode":"direct"}'
            (Read-JuicerReg $path 'ProxyMode').Value | Should -Be 'direct'
        }
        (Read-JuicerReg $Fox 'IPProtectionAvailable').Value | Should -Be 0
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        Remove-JuicerReg $Chromium[0] 'ProxySettings'
        Write-JuicerReg $Chromium[1] 'ProxySettings' 'String' ' '
        Write-JuicerReg $Fox 'IPProtectionAvailable' 'DWord' 1
        @(Repair-JuicerShield) | Should -Be @('Chrome: sin proxy, con la regla nueva', 'Edge: sin proxy, con la regla nueva', 'Firefox: sin su VPN')
        @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*proxy*' }).Count | Should -Be 0
    }

    It 'el proxy que puso otra directiva se queda como está, y la comprobación lo dice' {
        $company = '{"ProxyMode": "pac_script", "ProxyPacUrl": "http://empresa.example/proxy.pac"}'
        Write-JuicerReg $Chromium[1] 'ProxySettings' 'String' $company
        [void](Enable-JuicerShield)
        (Read-JuicerReg $Chromium[1] 'ProxySettings').Value | Should -BeExactly $company
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
        $c = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*proxy*' })
        $c.Count | Should -Be 1
        $c[0].Title | Should -Be 'Edge tiene un proxy puesto por otra directiva'
        $c[0].Ok | Should -BeNullOrEmpty
    }
}

Describe 'Más sitios y buscadores' {
    BeforeEach {
        $script:M = New-ShieldMachine
    }

    It 'cada lista tiene nombres de webs, y ninguno compartido con otro servicio' {
        $shared = @('google.com', 'gstatic.com', 'googleapis.com', 'cloudflare.com', 'cloudfront.net', 'akamaihd.net', 'amazonaws.com', 'apple.com', 'microsoft.com')
        $presets = & $Mod { $script:ShieldPresets }
        @($presets.Keys) | Should -Be @('X', 'Reddit', 'Tumblr', 'Telegram', 'Discord', 'Bluesky', 'IA', 'Buscadores')
        foreach ($id in $presets.Keys) {
            $p = $presets[$id]
            (@($p.Hosts) | Select-Object -Unique).Count | Should -Be @($p.Hosts).Count -Because $id
            foreach ($name in $p.Hosts) {
                @(ConvertTo-JuicerBlockHosts $name)[0] | Should -Be ($name -replace '^www\.', '') -Because "$id, $name"
                foreach ($s in $shared) { ($name -eq $s -or $name.EndsWith(".$s")) | Should -BeFalse -Because "$id, $name" }
            }
            @($p.Domains).Count | Should -BeGreaterThan 0 -Because $id
            foreach ($d in $p.Domains) {
                & $Mod { param($s) Get-JuicerShieldSiteDomain $s } $d | Should -Be $d -Because $id
                $p.Hosts | Should -Contain $d -Because $id
            }
        }
    }

    It 'lo que cuesta cada una se dice antes; Discord, con el aviso más fuerte' {
        foreach ($p in @(Get-JuicerShieldPresets | Where-Object { $_.More })) {
            $p.Cost | Should -Not -BeNullOrEmpty -Because $p.Id
            $p.Done | Should -BeFalse -Because $p.Id
            Get-JuicerShieldBlockNotice @($p.Id) | Should -Be $p.Cost -Because $p.Id
        }
        @(Get-JuicerShieldPresets | Where-Object { $_.Strong } | ForEach-Object { $_.Id }) | Should -Be @('Discord')
        Get-JuicerShieldBlockNotice @('discord') | Should -BeLike 'ATENCIÓN*chat de voz con tus amigos*No se puede deshacer*'
        Get-JuicerShieldBlockNotice @('IA', 'ejemplo.com') | Should -BeLike '*no bloqueas también X. Se bloquean ejemplo.com*'
        Get-JuicerShieldBlockNotice @('X', 'Reddit', 'Tumblr') | Should -Be ''
    }

    It 'se bloquean por su nombre y quedan hechas' {
        [void](Enable-JuicerShield -Level 1)
        @(Add-JuicerShieldBlock @('telegram', 'Bluesky')) | Should -Contain 'web.telegram.org'
        @(Get-JuicerShieldPresets | Where-Object { $_.Done } | ForEach-Object { $_.Id }) | Should -Be @('Telegram', 'Bluesky')
        $list = Get-ListEntry "$($Chromium[0])\URLBlocklist"
        foreach ($d in 't.me', 'bsky.app') { $list | Should -Contain $d }
        (Get-JuicerShieldInfo).Blocked.Presets | Should -Be @('Telegram', 'Bluesky')
        (Get-JuicerShieldInfo).Blocked.Sites | Should -BeNullOrEmpty
    }

    It 'los buscadores sin búsqueda segura fija entran con la estricta: al activarla y al subir' {
        foreach ($raise in $false, $true) {
            $script:M = New-ShieldMachine
            if ($raise) {
                [void](Enable-JuicerShield -Level 1)
                @(Get-JuicerShieldBlocked).Count | Should -Be 0
                Read-JuicerReg $Key 'SitiosEnteros' | Should -BeNullOrEmpty
            }
            [void](Enable-JuicerShield -Level 2)
            Get-ListEntry "$($Chromium[2])\URLBlocklist" | Should -Be @('mojeek.com', 'qwant.com')
            $M.Backend.State.Hosts | Should -Match '(?m)^0\.0\.0\.0 lite\.qwant\.com\r?$'
            @(Get-JuicerShieldBlocked) | Should -Not -Contain 'startpage.com'
            # Told apart from what its owner blocked.
            $sum = (Get-JuicerShieldInfo).Blocked
            $sum.Sites | Should -BeNullOrEmpty
            $sum.Presets | Should -BeNullOrEmpty
            @($sum.WithLevel) | Should -Be @('qwant.com', 'mojeek.com')
            (Get-JuicerShieldInfo).Narrow | Should -BeNullOrEmpty
            # Turning it on again, or its task, adds nothing.
            @(Enable-JuicerShield -Level 2) | Should -BeNullOrEmpty
        }
        # Taken out of the hosts file, they come back.
        $M.Backend.State.Hosts = $M.Backend.State.Hosts -replace '(?m)^(0\.0\.0\.0|::) \S*qwant\.com\r?\n', ''
        @(Repair-JuicerShield).Count | Should -Be 1
        $M.Backend.State.Hosts | Should -Match '(?m)^0\.0\.0\.0 www\.qwant\.com\r?$'
        # And the button closes the three.
        [void](Add-JuicerShieldBlock 'Buscadores')
        $sum = (Get-JuicerShieldInfo).Blocked
        $sum.Presets | Should -Be @('Buscadores')
        $sum.WithLevel | Should -BeNullOrEmpty
    }

    It 'quien ya tenía la estricta no los pierde sin que se lo digan' {
        Set-OldShield 2
        [void](Repair-JuicerShield)
        @(Enable-JuicerShield -Level 2) | Should -BeNullOrEmpty
        @(Get-JuicerShieldBlocked).Count | Should -Be 0
        Get-ListEntry "$($Chromium[0])\URLBlocklist" | Should -BeNullOrEmpty
        $text = @(Get-JuicerShieldExplanation 2) -join ' '
        $text | Should -BeLike '*Qwant y Mojeek*Google, Bing y Brave siguen funcionando*'
        (@(Get-JuicerShieldExplanation 1) -join ' ') | Should -Not -BeLike '*Qwant*'
    }

    It 'los que sí tienen búsqueda segura fija, o la suya propia, no están en la lista' {
        $names = & $Mod { $script:ShieldPresets.Buscadores.Hosts }
        foreach ($n in $names) { $n | Should -Not -Match '(^|\.)(google|bing|duckduckgo|ecosia|brave|swisscows)\.' }
    }
}

Describe 'Comprobar mira también la búsqueda segura de Google' {
    BeforeEach {
        $script:M = New-ShieldMachine
        [void](Enable-JuicerShield)
        $script:Answers = $M.Backend.State.Resolve
        $Answers['pornhub.com|185.228.168.168'] = 'NXDOMAIN'
        $Answers['pornhub.com|'] = 'NXDOMAIN'
    }

    It 'la pone el DNS, no la pone, o no se sabe; y el resultado no cambia' {
        $cases = @(
            @{ Web = @('216.239.38.120'); Safe = @('216.239.38.120'); Ok = $true; Title = 'La búsqueda segura de Google la pone el DNS en todos los navegadores' }
            @{ Web = @('142.250.0.1', '142.250.0.2'); Safe = @('216.239.38.120'); Ok = $null; Title = 'Google no sale con su búsqueda segura por el DNS' }
            @{ Web = $null; Safe = @('216.239.38.120'); Ok = $null; Title = 'No se ha podido comprobar la búsqueda segura de Google' }
            @{ Web = @('216.239.38.120'); Safe = $null; Ok = $null; Title = 'No se ha podido comprobar la búsqueda segura de Google' }
        )
        foreach ($case in $cases) {
            foreach ($pair in @('www.google.com|', $case.Web), @('forcesafesearch.google.com|', $case.Safe)) {
                if ($null -eq $pair[1]) { $Answers.Remove($pair[0]) } else { $Answers[$pair[0]] = $pair[1] }
            }
            $checks = @(Get-JuicerShieldCheck)
            $line = @($checks | Where-Object { $_.Key -eq 'Busqueda' })
            $line.Count | Should -Be 1 -Because $case.Title
            $line[0].Title | Should -Be $case.Title
            $line[0].Ok | Should -Be $case.Ok -Because $case.Title
            (Get-JuicerShieldVerdict $checks).Ok | Should -BeTrue -Because $case.Title
        }
    }
}

Describe 'Los días que lleva puesta' {
    BeforeEach {
        $script:M = New-ShieldMachine
    }

    It '<Since> visto el <Now>: <Text>' -ForEach @(
        @{ Since = '2026-05-03T10:00:00'; Now = '2026-05-03T23:59:00'; Days = 0; Text = 'Activa desde hoy.' }
        @{ Since = '2026-05-03T23:50:00'; Now = '2026-05-04T00:05:00'; Days = 1; Text = 'Activa desde el 3 de mayo de 2026: lleva 1 día puesta.' }
        @{ Since = '2026-05-03T10:00:00'; Now = '2026-05-05T08:00:00'; Days = 2; Text = 'Activa desde el 3 de mayo de 2026: lleva 2 días puesta.' }
        @{ Since = '2026-05-03T10:00:00'; Now = '2026-12-28T09:00:00'; Days = 239; Text = 'Activa desde el 3 de mayo de 2026: lleva 239 días puesta.' }
        @{ Since = '2025-12-28T10:00:00'; Now = '2026-12-28T09:00:00'; Days = 365; Text = 'Activa desde el 28 de diciembre de 2025: lleva 365 días puesta.' }
        # The night the clocks go back has 25 hours, and it is still one day.
        @{ Since = '2026-10-24T12:00:00'; Now = '2026-10-25T12:00:00'; Days = 1; Text = 'Activa desde el 24 de octubre de 2026: lleva 1 día puesta.' }
        @{ Since = '2026-05-03T10:00:00'; Now = '2026-05-01T10:00:00'; Days = $null; Text = 'Activa desde el 3 de mayo de 2026.' }
        @{ Since = 'no es una fecha'; Now = '2026-05-01T10:00:00'; Days = $null; Text = 'Activa.' }
        @{ Since = ''; Now = '2026-05-01T10:00:00'; Days = $null; Text = 'Activa.' }
    ) {
        Write-JuicerReg $Key 'Activada' 'DWord' 1
        if ($Since) { Write-JuicerReg $Key 'Desde' 'String' $Since }
        $thread = [Threading.Thread]::CurrentThread
        $was = $thread.CurrentCulture
        try {
            foreach ($culture in 'es-ES', 'en-US', 'th-TH') {
                $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($culture)
                $info = Get-JuicerShieldInfo -Now ([datetime]::ParseExact($Now, 's', [Globalization.CultureInfo]::InvariantCulture))
                $info.Days | Should -Be $Days -Because $culture
                Get-JuicerShieldSince $info | Should -Be $Text -Because $culture
            }
        } finally {
            $thread.CurrentCulture = $was
        }
    }
}

Describe '«Necesito ayuda ahora»' {
    BeforeEach {
        $script:M = New-ShieldMachine
        Mock -ModuleName WinJuicer Get-JuicerSessionUser { @{ Domain = 'PC'; User = 'Ana' } }
        $script:Me = @{ Name = 'PC\Ana'; Sid = 'S-1-5-21-1-2-3-1001'; Enabled = $true }
        $script:Friend = @{ Name = 'PC\Luis'; Sid = 'S-1-5-21-1-2-3-1002'; Enabled = $true }
    }

    It 'con la protección puesta o sin ella; no escribe nada ni pregunta nada a internet' {
        $log = Join-Path $env:WINJUICER_HOME 'registro.log'
        $asked = New-Object System.Collections.ArrayList
        foreach ($call in 'ResolveName', 'DnsProbe', 'DnsRoute', 'PingSeries') { $M.Backend[$call] = { [void]$asked.Add('red') }.GetNewClosure() }
        $M.Backend.State.LocalAdmins = @($Me)
        foreach ($on in $false, $true) {
            if ($on) { Set-OldShield 1 }
            $before = Get-MachineText $M
            $size = if (Test-Path -LiteralPath $log) { (Get-Item -LiteralPath $log).Length } else { 0 }
            $help = @(Get-JuicerShieldHelp)
            @($help | ForEach-Object { $_.Key }) | Should -Be $(if ($on) { @('Ahora', 'Personas', 'Cuenta', 'Movil', 'Dias') } else { @('Ahora', 'Personas', 'Cuenta', 'Movil') })
            foreach ($s in $help) {
                $s.Title | Should -Not -BeNullOrEmpty
                @($s.Lines).Count | Should -BeGreaterThan 0
            }
            Get-MachineText $M | Should -Be $before
            $(if (Test-Path -LiteralPath $log) { (Get-Item -LiteralPath $log).Length } else { 0 }) | Should -Be $size
            # «Sigue puesta» only when it is.
            [bool]((@($help[0].Lines) -join ' ') -like '*La protección sigue puesta*') | Should -Be $on
        }
        $asked.Count | Should -Be 0
    }

    It 'sin culpas ni marcas: hay palabras que no salen' {
        Set-OldShield 2
        $text = (@(Get-JuicerShieldHelp | ForEach-Object { $_.Title; $_.Lines }) + (Get-JuicerShieldSince)) -join ' '
        $text | Should -Not -Match '(?i)\b(adict|limpi|reca[ií]d|racha|r[eé]cord|fracas|culpa|debilidad)'
        # Nor how long the urge will last.
        $text | Should -Not -Match '(?i)(dura|pasa|baja)[^.]{0,20}\d+ minutos'
    }

    It 'el DNS para el móvil y el router es el del nivel, y sin ella el familiar' {
        $dns = & $Mod { $script:ShieldDns }
        foreach ($case in @(@{ Level = 0; Key = 'CleanBrowsingFamilia' }, @{ Level = 1; Key = 'CleanBrowsing' }, @{ Level = 2; Key = 'CleanBrowsingFamilia' })) {
            $script:M = New-ShieldMachine
            if ($case.Level) { Set-OldShield $case.Level; Write-JuicerReg $Key 'Dns' 'String' 'Cloudflare' }
            $phone = @(Get-JuicerShieldHelp | Where-Object { $_.Key -eq 'Movil' })[0]
            $want = $dns[$case.Key]
            $phone.Copy | Should -Be $want.Phone -Because "nivel $($case.Level)"
            $text = @($phone.Lines) -join ' '
            $text | Should -BeLike "*$($want.Phone)*"
            foreach ($ip in $want.V4) { $text | Should -BeLike "*$ip*" }
        }
    }

    It 'quién puede desmontarla: cuentas activas de este PC, y lo que no se puede leer no se inventa' {
        $M.Backend.State.LocalAdmins = @($Me)
        $a = Get-JuicerShieldAccounts
        $a.IsAdmin | Should -BeTrue
        $a.OtherAdmins | Should -Be 0
        $a.Note | Should -Be 'Tu cuenta es de administrador: con ella se puede desmontar todo.'
        # The other one turned off does not count.
        $M.Backend.State.LocalAdmins = @($Me, @{ Name = 'PC\Administrador'; Sid = 'S-1-5-21-1-2-3-500'; Enabled = $false })
        (Get-JuicerShieldAccounts).OtherAdmins | Should -Be 0
        $M.Backend.State.LocalAdmins = @($Me, $Friend)
        (Get-JuicerShieldAccounts).OtherAdmins | Should -Be 1
        # Elevated with the other's password: whoever is at the screen is still not one.
        $M.Backend.State.LocalAdmins = @($Friend)
        $a = Get-JuicerShieldAccounts
        $a.IsAdmin | Should -Be $false
        $a.OtherAdmins | Should -Be 1
        $a.Note | Should -Be ''
        # With a company's group in it, who knows.
        $M.Backend.State.LocalAdmins = @($Friend, @{ Name = 'EMPRESA\Admins'; Sid = 'S-1-5-21-9-9-9-512'; Enabled = $null })
        $a = Get-JuicerShieldAccounts
        $a.IsAdmin | Should -Be $null
        $a.OtherAdmins | Should -Be 1
        # Unreadable, or it fails.
        $M.Backend.State.LocalAdmins = $null
        (Get-JuicerShieldAccounts).IsAdmin | Should -Be $null
        $M.Backend.LocalAdmins = { throw 'roto' }
        $a = Get-JuicerShieldAccounts
        $a.IsAdmin | Should -Be $null
        $a.OtherAdmins | Should -Be $null
    }

    It 'el paso de quitarse el administrador sólo sale cuando ya hay otra cuenta' {
        $step = '*4. Desde esa cuenta, cambia la tuya a Usuario estándar.*'
        $say = { param($Accounts) @((Get-JuicerShieldHelp $Accounts | Where-Object { $_.Key -eq 'Cuenta' }).Lines) -join "`n" }
        & $say @{ IsAdmin = $true; OtherAdmins = 1; Note = 'nota' } | Should -BeLike $step
        $alone = & $say @{ IsAdmin = $true; OtherAdmins = 0; Note = 'nota' }
        $alone | Should -Not -BeLike $step
        $alone | Should -BeLike '*vuelve aquí y verás el paso que falta*'
        # What can go wrong, before the steps.
        $alone.IndexOf('reinstalar Windows') | Should -BeLessThan $alone.IndexOf('1. Guarda')
        $unknown = & $say @{ IsAdmin = $null; OtherAdmins = $null; Note = '' }
        $unknown | Should -Not -BeLike $step
        $unknown | Should -BeLike '*No se ha podido comprobar si tu cuenta es de administrador.*no cambies la tuya*'
        $done = & $say @{ IsAdmin = $false; OtherAdmins = 1; Note = '' }
        $done | Should -Not -BeLike '*1. Guarda*'
        $done | Should -BeLike '*hace falta la contraseña de otra.'
    }

    It 'bloquear el PC es lo de Windows, y nada más' {
        Lock-JuicerPc
        @($M.Backend.State.Calls) | Should -Be @('LockWorkStation')
    }
}

Describe 'Lo que hemos encontrado abierto en este PC' {
    BeforeEach {
        $script:M = New-ShieldMachine
        $script:Un = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
        $script:Standard = @{ IsAdmin = $false; OtherAdmins = 1; Note = '' }
    }

    It 'sin nada, nada' {
        Write-JuicerReg "$Un\juego" 'DisplayName' 'String' 'Lantern Quest'
        Write-JuicerReg "$Un\trabajo" 'DisplayName' 'String' 'OpenVPN 2.6.1'
        Write-JuicerReg "$Un\guia" 'DisplayName' 'String' 'Guía de NordVPN'
        $M.Backend.State.Features['Microsoft-Hyper-V-All'] = @{ Enabled = $false }
        @(Get-JuicerShieldGaps $Standard) | Should -BeNullOrEmpty
    }

    It 'las VPN de uso personal, por su nombre' {
        $n = 0
        foreach ($name in 'NordVPN 7.31.5.0', 'ProtonVPN', 'Lantern', 'hide.me VPN 5.0.1', 'Private Internet Access', 'Betternet for Windows 7.0') { $n++; Write-JuicerReg "$Un\p$n" 'DisplayName' 'String' $name }
        $gaps = @(Get-JuicerShieldGaps $Standard)
        @($gaps | ForEach-Object { $_.Title }) | Should -Be @(
            'Tienes instalado Proton VPN', 'Tienes instalado NordVPN', 'Tienes instalado Private Internet Access', 'Tienes instalado hide.me'
            'Tienes instalado Lantern', 'Tienes instalado Betternet', 'Un programa que no se instala no aparece aquí')
        $gaps[0].Detail | Should -BeLike '*desinstálala*Si es la del trabajo, déjala.'
    }

    It 'Sandbox, WSL, Hyper-V y la cuenta de administrador, con cómo cerrarlos' {
        foreach ($f in 'Containers-DisposableClientVM', 'Microsoft-Windows-Subsystem-Linux', 'Microsoft-Hyper-V-All') { $M.Backend.State.Features[$f] = @{ Enabled = $true } }
        $gaps = @(Get-JuicerShieldGaps @{ IsAdmin = $true; OtherAdmins = 0; Note = 'Tu cuenta es de administrador: con ella se puede desmontar todo.' })
        $gaps.Count | Should -Be 5
        @($gaps | Where-Object { $_.Tweak } | ForEach-Object { $_.Tweak }) | Should -Be @('comp.sandbox', 'comp.wsl', 'comp.hyperv')
        $catalog = @(Get-JuicerCatalog | ForEach-Object { $_.Id })
        foreach ($g in @($gaps | Where-Object { $_.Tweak })) { $catalog | Should -Contain $g.Tweak }
        $gaps[3].Title | Should -Be 'Tu cuenta es de administrador: con ella se puede desmontar todo.'
        $gaps[4].Title | Should -Be 'Un programa que no se instala no aparece aquí'
    }

    It 'no se apunta en ningún sitio, y el resultado de la comprobación es el mismo' {
        [void](Enable-JuicerShield)
        Write-JuicerReg "$Un\vpn" 'DisplayName' 'String' 'Windscribe'
        $M.Backend.State.Resolve['pornhub.com|185.228.168.168'] = 'NXDOMAIN'
        $M.Backend.State.Resolve['pornhub.com|'] = 'NXDOMAIN'
        $checks = @(Get-JuicerShieldCheck)
        $log = Join-Path $env:WINJUICER_HOME 'registro.log'
        $size = (Get-Item -LiteralPath $log).Length
        $before = Get-MachineText $M
        $gaps = @(Get-JuicerShieldGaps $Standard)
        $gaps.Count | Should -Be 2
        @($gaps | Where-Object { $_.Key -ne 'Abierto' -or $null -ne $_.Ok }) | Should -BeNullOrEmpty
        Get-MachineText $M | Should -Be $before
        (Get-Item -LiteralPath $log).Length | Should -Be $size
        $plain = Get-JuicerShieldVerdict $checks
        $with = Get-JuicerShieldVerdict (@($checks) + $gaps)
        $with.Ok | Should -Be $plain.Ok
        $with.Title | Should -Be $plain.Title
        # Not even one marked as wrong would count.
        (Get-JuicerShieldVerdict (@($checks) + @{ Ok = $false; Title = 'x'; Key = 'Abierto' })).Ok | Should -Be $plain.Ok
    }
}

Describe 'La protección dice la verdad' {
    It 'lo de Firefox, lo de Hyper-V y la prioridad de su tarea' {
        $soft = @(Get-JuicerShieldExplanation 1) -join ' '
        $soft | Should -BeLike '*En Firefox, la búsqueda segura de Google y Bing la pone el filtro de CleanBrowsing, no una regla del navegador. El modo restringido de YouTube no se obliga*'
        $soft | Should -Not -BeLike '*no obliga a la búsqueda segura*'
        foreach ($level in 1, 2) { (@(Get-JuicerShieldExplanation $level) -join ' ') | Should -BeLike '*Hyper-V*el filtro puede no llegar a tu conexión*' }
        $source = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Shield.ps1'))
        $source | Should -Match '-MultipleInstances IgnoreNew -Priority 7 '
        $source | Should -Not -Match '(?i)lowest\s+(#\s+)?priority'
    }
}

Describe 'La protección, leyendo un Windows de verdad' -Tag 'Windows' -Skip:(-not $RealWindows) {
    It 'los administradores del equipo, y si es de una empresa' {
        $real = & $Mod { New-JuicerWindowsBackend }
        $list = & $real.LocalAdmins
        @($list).Count | Should -BeGreaterThan 0
        foreach ($a in $list) {
            $a.Name | Should -Not -BeNullOrEmpty
            $a.Sid | Should -Match '^S-1-'
            ($null -eq $a.Enabled -or $a.Enabled -is [bool]) | Should -BeTrue
        }
        @($list | Where-Object { $_.Sid -like 'S-1-5-21-*-500' }).Count | Should -Be 1
        & $real.DomainJoined | Should -BeOfType [bool]
    }

    It 'también uno a uno, si Windows no sabe dar la lista entera' {
        if (-not (Get-Command Get-LocalGroupMember -ErrorAction SilentlyContinue)) { Set-ItResult -Skipped -Because 'esta PowerShell no lo tiene'; return }
        Mock -ModuleName WinJuicer Get-LocalGroupMember { throw 'una cuenta que ya no existe' }
        $list = & $Mod { Get-WinLocalAdmins }
        @($list | Where-Object { $_.Sid -like 'S-1-5-21-*-500' }).Count | Should -Be 1
    }
}

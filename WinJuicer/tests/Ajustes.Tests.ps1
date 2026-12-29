# The catalog of tweaks and the network: what each text promises, the repairs that undo what other
# tools switch off, the network reset, and which way the traffic leaves. Everything runs on the
# in-memory machine and the throwaway home of Initialize-JuicerTest.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
    $script:Wu = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $script:WuUser = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate'
    $script:Fs = 'HKLM\SYSTEM\CurrentControlSet\Control\FileSystem'
    $script:Ip6 = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters'
    $script:Maint = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance'
    $script:Nics = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    $script:EthGuid = '{11111111-AAAA-BBBB-CCCC-000000000001}'
    $script:WifiGuid = '{11111111-AAAA-BBBB-CCCC-000000000002}'

    # A clean machine with an empty journal. Build 26100 unless asked for another.
    function New-CatalogMachine {
        param([int]$Build = 26100)
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber' 'String' ([string]$Build)
        $m
    }

    function New-CatalogHw {
        param([int]$Build = 26100, [bool]$Laptop = $false, [string]$Media = 'SSD')
        @{
            Cpu = (Get-JuicerCpuTraits); Gpus = @(Get-JuicerGpuTraits 'NVIDIA GeForce RTX 3060'); Modules = @(); RamBytes = [int64]17179869184
            Laptop = $Laptop; OnBattery = $false; ModernStandby = $false; SystemDisk = @{ Media = $Media; Bus = 'SATA'; Name = 'Disco' }
            Printers = @(); Adapters = @(); OneDrive = @{ Installed = $false; SignedIn = $false; Kfm = $false; Folders = @() }
            Edge = $true; Home = $false; Insider = $false; Build = $Build; Wsl = $false; Docker = $false; GamePass = $false; GameBar = $true
        }
    }

    # Two adapters by DHCP, with nothing set by hand.
    function New-WiredMachine {
        $m = New-CatalogMachine
        [void]$m.Backend.State.Adapters.Add(@{ Guid = $script:EthGuid; Name = 'Ethernet'; Description = 'Realtek'; Wireless = $false; LinkSpeed = 1000000000 })
        [void]$m.Backend.State.Adapters.Add(@{ Guid = $script:WifiGuid; Name = 'Wi-Fi'; Description = 'Intel'; Wireless = $true; LinkSpeed = 866000000 })
        foreach ($g in $script:EthGuid, $script:WifiGuid) {
            Write-JuicerReg "$script:Nics\$g" 'EnableDHCP' 'DWord' 1
            Write-JuicerReg "$script:Nics\$g" 'NameServer' 'String' ''
            Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$g" 'NameServer' 'String' ''
        }
        $m
    }
}

Describe 'El servicio de telemetría en Windows 10 (ESU)' {
    It 'en Windows 10 es a la carta, no se recomienda y dice por qué' {
        $null = New-CatalogMachine 19045
        $hw = New-CatalogHw -Build 19045
        $t = Find-JuicerTweak 'fondo.telemetria'
        $t.Level | Should -Be 0
        $t.Cost | Should -BeLike '*puede que no puedas inscribirte*ESU*'
        foreach ($level in 1, 2, 3) { @(Get-JuicerProfile $level | Where-Object { $_.Id -eq 'fondo.telemetria' }).Count | Should -Be 0 }
        @(Get-JuicerRecommendedTweaks $hw | Where-Object { $_.Id -eq 'fondo.telemetria' }).Count | Should -Be 0
        $v = (Get-JuicerAdvice $hw)['fondo.telemetria']
        $v.Verdict | Should -Be 'NoRecomendado'
        $v.Reason | Should -BeLike '*ESU*'
    }

    It 'pero se puede elegir, y uno ya aplicado se sigue viendo y se deshace' {
        $m = New-CatalogMachine 19045
        $m.Backend.State.Services['DiagTrack'] = @{ Start = 'Automatic'; Running = $true }
        (Invoke-JuicerTweak (Find-JuicerTweak 'fondo.telemetria')).Outcome | Should -Be 'Aplicado'
        (Get-JuicerTweakState (Find-JuicerTweak 'fondo.telemetria')).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'fondo.telemetria').Outcome | Should -Be 'Deshecho'
        $m.Backend.State.Services['DiagTrack'].Start | Should -Be 'Automatic'
    }

    It 'en Windows 11 sigue en el perfil Seguro, sin hablar de ESU' {
        $null = New-CatalogMachine 26100
        $t = Find-JuicerTweak 'fondo.telemetria'
        $t.Level | Should -Be 1
        $t.Cost | Should -Not -BeLike '*ESU*'
        $t.Gain | Should -Not -BeLike '*sin efectos secundarios*'
        @(Get-JuicerProfile 1 | Where-Object { $_.Id -eq 'fondo.telemetria' }).Count | Should -Be 1
        (Get-JuicerAdvice (New-CatalogHw))['fondo.telemetria'].Verdict | Should -Be 'Recomendado'
    }
}

Describe 'Textos que no prometen de más' {
    BeforeEach { $null = New-CatalogMachine }

    It 'los reinicios: dice las horas en las que no los hay y en las que sí puede haberlos' {
        $t = Find-JuicerTweak 'update.reinicio'
        $t.Title | Should -BeLike '*entre las 8:00 y las 2:00'
        $t.Cost | Should -BeLike 'De 2:00 a 8:00 sí puede reiniciar*'
    }

    It 'lo que decían de más ya no está: <Id>, «<Gone>»' -ForEach @(
        @{ Id = 'fondo.edge'; Gone = '300 MB' }
        @{ Id = 'fondo.recall'; Gone = 'mientras juegas' }
        @{ Id = 'fondo.servicios'; Gone = 'arrancan siempre' }
        @{ Id = 'red.nagle'; Gone = 'World of Warcraft' }
        @{ Id = 'red.nagle'; Gone = 'algoritmo de Nagle' }
        @{ Id = 'privacidad.actividad'; Gone = 'a tu cuenta' }
        @{ Id = 'privacidad.ubicacion'; Gone = 'puede saber dónde estás' }
        @{ Id = 'privacidad.copilot'; Gone = 'en memoria' }
        @{ Id = 'reparar.update'; Gone = 'impide que se instale nada' }
        @{ Id = 'seguridad.hipervisor'; Gone = 'VBS entero' }
        @{ Id = 'juegos.modo'; Gone = 'Comprueba' }
        @{ Id = 'comp.sandbox'; Gone = 'sin riesgo' }
        @{ Id = 'pref.galeria'; Gone = 'no lee tus fotos' }
        @{ Id = 'energia.plan'; Gone = 'Elimina' }
    ) {
        $t = Find-JuicerTweak $Id
        ('{0} {1} {2} {3}' -f $t.Title, $t.What, $t.Gain, $t.Cost) | Should -Not -BeLike "*$Gone*"
    }

    It 'lo que faltaba decir ya se dice: <Id>' -ForEach @(
        @{ Id = 'fondo.recall'; Field = 'Cost'; Said = '*borra las instantáneas*' }
        @{ Id = 'fondo.recall'; Field = 'Gain'; Said = '*Copilot+*' }
        @{ Id = 'ui.busqueda'; Field = 'Cost'; Said = '*Explorador*' }
        @{ Id = 'comp.wsl'; Field = 'Cost'; Said = '*«No arrancar el hipervisor de Windows»*deshazlo antes*' }
        @{ Id = 'comp.sandbox'; Field = 'Cost'; Said = '*tu red y tu portapapeles*deshazlo antes*' }
        @{ Id = 'comp.hyperv'; Field = 'Cost'; Said = '*deshazlo antes*' }
        @{ Id = 'pref.rutaslargas'; Field = 'Gain'; Said = '*El Explorador de Windows sigue con su límite*' }
        @{ Id = 'reparar.update'; Field = 'What'; Said = '*tareas programadas*' }
        @{ Id = 'juegos.grabacion'; Field = 'Gain'; Said = 'Windows la trae apagada*' }
    ) {
        (Find-JuicerTweak $Id)[$Field] | Should -BeLike $Said
        # The name the components quote is the one the other tweak has.
        (Find-JuicerTweak 'seguridad.hipervisor').Title | Should -Be 'No arrancar el hipervisor de Windows'
    }

    It 'la reserva multimedia no va en ningún perfil y avisa de los chasquidos' {
        $t = Find-JuicerTweak 'juegos.mmcss'
        $t.Level | Should -Be 0
        @(Get-JuicerProfile 3 | Where-Object { $_.Id -eq 'juegos.mmcss' }).Count | Should -Be 0
        $t.Cost | Should -BeLike '*chasquidos*'
        @($t.Actions).Count | Should -Be 2
        $myth = @(Get-JuicerMyths | Where-Object { $_.Title -like '*NetworkThrottlingIndex*' })
        $myth.Count | Should -Be 1
        $myth[0].Why | Should -BeLike '*chasquidos*'
    }

    It 'apagar la hibernación: el archivo reducido es lo de un sobremesa, no lo de todos' {
        $why = @(Get-JuicerMyths | Where-Object { $_.Title -like 'Apagar la hibernación*' })[0].Why
        $why | Should -BeLike '*en un sobremesa*archivo reducido*'
        $why | Should -Not -BeLike '*la deja en el modo reducido*'
    }

    It 'las apps de fabricantes: dice lo que no evita' {
        $t = Find-JuicerTweak 'privacidad.consumidor'
        $t.Title | Should -Be 'Sin apps sugeridas ni fichas de dispositivos'
        $t.Gain | Should -BeLike '*No evita los instaladores que trae el propio driver*'
        ($t.What + $t.Gain) | Should -Not -BeLike '*enchufar un ratón instale*'
        @($t.Actions).Count | Should -Be 2
    }

    It 'ningún DNS promete privacidad frente al operador, y todos dicen que las consultas van sin cifrar' {
        $null = New-WiredMachine
        foreach ($k in (Get-JuicerDnsProviders).Keys) {
            $t = New-JuicerDnsTweak $k
            ($t.What + ' ' + $t.Gain) | Should -Not -Match 'rivacidad' -Because $k
            $t.Cost | Should -BeLike '*sin cifrar*tu operador puede seguir viéndolas*' -Because $k
        }
        $myth = @(Get-JuicerMyths | Where-Object { $_.Title -like '*DNS*' })[0]
        $myth.Why | Should -Not -BeLike '*pero por privacidad*'
        $myth.Why | Should -BeLike '*sin cifrar*'
    }
}

Describe 'Windows no reinicia solo entre las 8:00 y las 2:00' {
    BeforeEach {
        $script:M = New-CatalogMachine
        # The journal of whoever applied it when it wrote NoAutoRebootWithLoggedOnUsers.
        function Set-OldRestartRecipe {
            $created = Get-JuicerMissingKeys "$script:Wu\AU"
            Write-JuicerReg "$script:Wu\AU" 'NoAutoRebootWithLoggedOnUsers' 'DWord' 1
            $id = "reg|$($script:Wu.ToLowerInvariant())\au|noautorebootwithloggedonusers"
            Save-JuicerJournal @(@{
                    Id = 'update.reinicio'; Title = 'Menos reinicios automáticos con la sesión abierta'; Category = 'Actualizaciones'; Reboot = 'No'; AppliedAt = '2026-01-01T00:00:00'; Recipe = @($id)
                    Actions = @(@{ Type = 'Registry'; Id = $id; Path = "$script:Wu\AU"; Name = 'NoAutoRebootWithLoggedOnUsers'; Old = $null; CreatedKeys = $created })
                })
        }
    }

    It 'pone las horas activas, sin nada más, y deshacer no deja rastro' {
        $before = Get-MachineSnapshot $M
        $t = Find-JuicerTweak 'update.reinicio'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        (Read-JuicerReg $Wu 'SetActiveHours').Value | Should -Be 1
        (Read-JuicerReg $Wu 'ActiveHoursStart').Value | Should -Be 8
        (Read-JuicerReg $Wu 'ActiveHoursEnd').Value | Should -Be 2
        Test-JuicerRegKey "$Wu\AU" | Should -BeFalse
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        @(Get-JuicerDrift).Count | Should -Be 0
        (Undo-JuicerTweak 'update.reinicio').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $M | Should -Be $before
    }

    It 'quita la directiva que las dejaría sin efecto, y deshacer la devuelve' {
        Write-JuicerReg "$Wu\AU" 'NoAutoRebootWithLoggedOnUsers' 'DWord' 1
        $before = Get-MachineSnapshot $M
        (Invoke-JuicerTweak (Find-JuicerTweak 'update.reinicio')).Outcome | Should -Be 'Aplicado'
        Read-JuicerReg "$Wu\AU" 'NoAutoRebootWithLoggedOnUsers' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'update.reinicio').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $M | Should -Be $before
    }

    It 'a quien lo aplicó con la receta anterior se le ofrece lo nuevo, y deshacer vuelve a lo del principio' {
        $before = Get-MachineSnapshot $M
        Set-OldRestartRecipe
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Be 'Ampliado'
        # Not «ya no está puesto»: nobody undid anything.
        (Format-JuicerDriftSummary $d).Title | Should -Be '1 ajuste que ya tenías ahora puede cambiar algo más'
        (Invoke-JuicerTweak (Find-JuicerTweak 'update.reinicio')).Outcome | Should -Be 'Aplicado'
        Read-JuicerReg "$Wu\AU" 'NoAutoRebootWithLoggedOnUsers' | Should -BeNullOrEmpty
        (Read-JuicerReg $Wu 'ActiveHoursEnd').Value | Should -Be 2
        @(Get-JuicerDrift).Count | Should -Be 0
        # The old policy comes back: now it is something that was put out of place.
        Write-JuicerReg "$Wu\AU" 'NoAutoRebootWithLoggedOnUsers' 'DWord' 1
        $back = @(Get-JuicerDrift)
        $back.Count | Should -Be 1
        $back[0].Kind | Should -Not -Be 'Ampliado'
        (Undo-JuicerTweak 'update.reinicio').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $M | Should -Be $before
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'la receta anterior se deshace también sin haber puesto la nueva' {
        $before = Get-MachineSnapshot $M
        Set-OldRestartRecipe
        (Undo-JuicerTweak 'update.reinicio').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $M | Should -Be $before
    }

    It 'en Windows Home no aplica y dice dónde ponerlo a mano, y lo que ya se aplicó se deshace' {
        $before = Get-MachineSnapshot $M
        Set-OldRestartRecipe
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID' 'String' 'Core'
        $s = Get-JuicerTweakState (Find-JuicerTweak 'update.reinicio')
        $s.State | Should -Be 'NoAplica'
        $s.Reason | Should -BeLike '*Home*Configuración > Windows Update*'
        @(Get-JuicerDrift).Count | Should -Be 0
        (Undo-JuicerTweak 'update.reinicio').Outcome | Should -Be 'Deshecho'
        Remove-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID'
        Get-MachineSnapshot $M | Should -Be $before
        $homePc = New-CatalogHw
        $homePc.Home = $true
        (Get-JuicerAdvice $homePc)['update.reinicio'].Verdict | Should -Be 'NoRecomendado'
        (Get-JuicerAdvice (New-CatalogHw))['update.reinicio'].Verdict | Should -Be 'Recomendado'
        (Get-JuicerAdvice (New-CatalogHw -Laptop $true))['update.reinicio'].Verdict | Should -Be 'Opcional'
    }
}

Describe 'El atajo de las teclas especiales' {
    BeforeEach {
        $script:M = New-CatalogMachine
        $script:Sticky = 'HKCU\Control Panel\Accessibility\StickyKeys'
        # The journal of whoever applied it when it wrote 506, 122 and 58 over anything. Old is what
        # each one had: a string, or nothing.
        function Set-OldKeysRecipe {
            param([hashtable]$Old = @{})
            $wrote = [ordered]@{ 'StickyKeys' = '506'; 'Keyboard Response' = '122'; 'ToggleKeys' = '58' }
            $taken = @(foreach ($n in $wrote.Keys) {
                    $path = "HKCU\Control Panel\Accessibility\$n"
                    Write-JuicerReg $path 'Flags' 'String' $wrote[$n]
                    @{ Type = 'Registry'; Id = "reg|$($path.ToLowerInvariant())|flags"; Path = $path; Name = 'Flags'; Old = $(if ($Old[$n]) { @{ Kind = 'String'; Value = $Old[$n] } } else { $null }); CreatedKeys = @() }
                })
            Save-JuicerJournal @(@{ Id = 'juegos.teclas'; Title = 'Teclas'; Category = 'Juegos'; Reboot = 'Sesion'; AppliedAt = '2026-01-01T00:00:00'; Recipe = @($taken | ForEach-Object { $_.Id }); Actions = $taken })
        }
        function Get-Flag {
            param([string]$Name = 'StickyKeys')
            [string](Read-JuicerReg "HKCU\Control Panel\Accessibility\$Name" 'Flags').Value
        }
    }

    It 'quita sólo el atajo: quien usa las teclas especiales las conserva, y deshacer devuelve su número' {
        Write-JuicerReg $Sticky 'Flags' 'String' '511'
        $t = Find-JuicerTweak 'juegos.teclas'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        Get-Flag | Should -Be '507'
        # Never written: from the number Windows ships.
        Get-Flag 'Keyboard Response' | Should -Be '122'
        Get-Flag 'ToggleKeys' | Should -Be '58'
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'juegos.teclas').Outcome | Should -Be 'Deshecho'
        Get-Flag | Should -Be '511'
        Read-JuicerReg 'HKCU\Control Panel\Accessibility\ToggleKeys' 'Flags' | Should -BeNullOrEmpty
    }

    It 'con el atajo ya apagado, del modo que sea, no hay nada que hacer' {
        Write-JuicerReg $Sticky 'Flags' 'String' '3'
        Write-JuicerReg 'HKCU\Control Panel\Accessibility\Keyboard Response' 'Flags' 'String' '122'
        Write-JuicerReg 'HKCU\Control Panel\Accessibility\ToggleKeys' 'Flags' 'String' '59'
        (Invoke-JuicerTweak (Find-JuicerTweak 'juegos.teclas')).Outcome | Should -Be 'YaEstaba'
        Get-Flag | Should -Be '3'
    }

    It 'a quien la receta anterior le apagó la función se le ofrece devolverla sin deshacer el ajuste' {
        Set-OldKeysRecipe @{ 'StickyKeys' = '511' }
        $t = Find-JuicerTweak 'juegos.teclas'
        (Get-JuicerTweakState $t).State | Should -Be 'Parcial'
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Be 'Ampliado'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        Get-Flag | Should -Be '507'
        Get-Flag 'ToggleKeys' | Should -Be '58'
        @(Get-JuicerDrift).Count | Should -Be 0
        # Switching it off afterwards is their choice, not something left to correct.
        Write-JuicerReg $Sticky 'Flags' 'String' '506'
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'juegos.teclas').Outcome | Should -Be 'Deshecho'
        Get-Flag | Should -Be '511'
        Read-JuicerReg 'HKCU\Control Panel\Accessibility\ToggleKeys' 'Flags' | Should -BeNullOrEmpty
    }

    It 'a los demás la receta anterior les vale, y si el atajo vuelve se dice que se ha deshecho' {
        Set-OldKeysRecipe @{ 'StickyKeys' = '510' }
        (Get-JuicerTweakState (Find-JuicerTweak 'juegos.teclas')).State | Should -Be 'Aplicado'
        @(Get-JuicerDrift).Count | Should -Be 0
        Write-JuicerReg $Sticky 'Flags' 'String' '510'
        $d = @(Get-JuicerDrift)
        $d.Count | Should -Be 1
        $d[0].Kind | Should -Not -Be 'Ampliado'
        (Undo-JuicerTweak 'juegos.teclas').Outcome | Should -Be 'Deshecho'
        Get-Flag | Should -Be '510'
    }
}

Describe 'Reactivar Windows Update' {
    BeforeEach {
        $script:M = New-CatalogMachine
        $M.Backend.State.Services['wuauserv'] = @{ Start = 'Manual'; Running = $false }
        $M.Backend.State.Services['UsoSvc'] = @{ Start = 'AutomaticDelayed'; Running = $true }
    }

    It 'en un Windows sin tocar no hay nada que hacer' {
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'YaEstaba'
    }

    It 'con todo apagado, lo devuelve todo, y deshacer lo deja byte a byte como estaba' {
        $M.Backend.State.Services['wuauserv'].Start = 'Disabled'
        $M.Backend.State.Services['UsoSvc'] = @{ Start = 'Disabled'; Running = $false }
        foreach ($n in 'NoAutoUpdate', 'AUOptions', 'UseWUServer') { Write-JuicerReg "$Wu\AU" $n 'DWord' 1 }
        Write-JuicerReg $Wu 'DisableWindowsUpdateAccess' 'DWord' 1
        Write-JuicerReg $WuUser 'DisableWindowsUpdateAccess' 'DWord' 1
        foreach ($n in 'WUServer', 'WUStatusServer') { Write-JuicerReg $Wu $n 'String' 'http://127.0.0.1:8530' }
        # Not a block: another tweak's, in the same key.
        Write-JuicerReg "$Wu\AU" 'NoAutoRebootWithLoggedOnUsers' 'DWord' 1
        $before = Get-MachineSnapshot $M
        @(Get-JuicerCatalogAudit | Where-Object { $_.Fix -eq 'reparar.update' }).Count | Should -Be 1
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.update')).State | Should -Be 'Pendiente'
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'Aplicado'
        $M.Backend.State.Services['wuauserv'].Start | Should -Be 'Manual'
        $M.Backend.State.Services['UsoSvc'].Start | Should -Be 'AutomaticDelayed'
        $left = Get-JuicerRegValueNames "$Wu\AU"
        @($left | Where-Object { $_ }) | Should -Be @('NoAutoRebootWithLoggedOnUsers')
        $left = Get-JuicerRegValueNames $Wu
        @($left | Where-Object { $_ }).Count | Should -Be 0
        Read-JuicerReg $WuUser 'DisableWindowsUpdateAccess' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'reparar.update').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $M | Should -Be $before
    }

    It 'basta con uno para que el diagnóstico lo diga: <Que>' -ForEach @(
        @{ Que = 'UsoSvc deshabilitado'; Path = ''; Name = 'UsoSvc'; Kind = ''; Value = '' }
        @{ Que = 'NoAutoUpdate'; Path = '\AU'; Name = 'NoAutoUpdate'; Kind = 'DWord'; Value = 1 }
        @{ Que = 'AUOptions = 1'; Path = '\AU'; Name = 'AUOptions'; Kind = 'DWord'; Value = 1 }
        @{ Que = 'DisableWindowsUpdateAccess'; Path = ''; Name = 'DisableWindowsUpdateAccess'; Kind = 'DWord'; Value = 1 }
        @{ Que = 'un servidor en el propio equipo'; Path = ''; Name = 'WUServer'; Kind = 'String'; Value = 'https://localhost' }
        @{ Que = 'un servidor en blanco'; Path = ''; Name = 'WUServer'; Kind = 'String'; Value = ' ' }
    ) {
        if ($Kind) { Write-JuicerReg "$Wu$Path" $Name $Kind $Value } else { $M.Backend.State.Services[$Name].Start = 'Disabled' }
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.update')).State | Should -Be 'Parcial'
        @(Get-JuicerCatalogAudit | Where-Object { $_.Fix -eq 'reparar.update' }).Count | Should -Be 1
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'Aplicado'
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.update')).State | Should -Be 'Aplicado'
    }

    It 'lo que es una elección se respeta: AUOptions = <Value>' -ForEach @(@{ Value = 2 }, @{ Value = 3 }, @{ Value = 4 }, @{ Value = 5 }) {
        Write-JuicerReg "$Wu\AU" 'AUOptions' 'DWord' $Value
        Write-JuicerReg "$Wu\AU" 'NoAutoUpdate' 'DWord' 0
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'YaEstaba'
    }

    It 'con el servidor de una empresa no toca ninguna directiva, sólo los servicios: <Server>' -ForEach @(
        @{ Server = 'http://wsus.empresa.example:8530' }
        @{ Server = 'http://localhost.empresa.example' }
    ) {
        $M.Backend.State.Services['wuauserv'].Start = 'Disabled'
        foreach ($n in 'NoAutoUpdate', 'UseWUServer') { Write-JuicerReg "$Wu\AU" $n 'DWord' 1 }
        foreach ($n in 'WUServer', 'WUStatusServer') { Write-JuicerReg $Wu $n 'String' $Server }
        Write-JuicerReg $Wu 'DisableWindowsUpdateAccess' 'DWord' 1
        $r = Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')
        $r.Outcome | Should -Be 'Aplicado'
        @($r.Changes).Count | Should -Be 1
        (Read-JuicerReg $Wu 'WUServer').Value | Should -Be $Server
        (Read-JuicerReg "$Wu\AU" 'NoAutoUpdate').Value | Should -Be 1
        (Read-JuicerReg $Wu 'DisableWindowsUpdateAccess').Value | Should -Be 1
    }

    It 'en el dominio de una empresa tampoco' {
        Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' 'Domain' 'String' 'empresa.example'
        Write-JuicerReg "$Wu\AU" 'NoAutoUpdate' 'DWord' 1
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'YaEstaba'
        (Read-JuicerReg "$Wu\AU" 'NoAutoUpdate').Value | Should -Be 1
        # An empty one is what a PC at home has.
        Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' 'Domain' 'String' ''
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.update')).Outcome | Should -Be 'Aplicado'
    }
}

Describe 'Los demás restos de otras guías' {
    BeforeEach { $script:M = New-CatalogMachine }

    It 'el arranque: quita «<Name>» y deshacer lo devuelve' -ForEach @(
        @{ Name = 'useplatformtick'; Was = 'Sí'; Back = 'yes' }
        @{ Name = 'disabledynamictick'; Was = 'Yes'; Back = 'yes' }
        @{ Name = 'tscsyncpolicy'; Was = 'Enhanced'; Back = 'Enhanced' }
    ) {
        $M.Fake.Bcd[$Name] = $Was
        $t = Find-JuicerTweak 'reparar.reloj'
        (Get-JuicerTweakState $t).State | Should -Be 'Parcial'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        $M.Fake.Bcd.Count | Should -Be 0
        (Undo-JuicerTweak 'reparar.reloj').Outcome | Should -Be 'Deshecho'
        $M.Fake.Bcd[$Name] | Should -BeExactly $Back
        $M.Fake.Bcd.Count | Should -Be 1
    }

    It 'IPv6 apagado entero (<Value>) se devuelve' -ForEach @(@{ Value = 255 }, @{ Value = 4294967295 }) {
        Write-JuicerReg $Ip6 'DisabledComponents' 'DWord' $Value
        $t = Find-JuicerTweak 'reparar.ipv6'
        $t.Reboot | Should -Be 'Reinicio'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        Read-JuicerReg $Ip6 'DisabledComponents' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'reparar.ipv6').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg $Ip6 'DisabledComponents').Value | Should -Be $Value
    }

    It 'preferir IPv4 (0x20) y no tener nada puesto se dejan como están' {
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'YaEstaba'
        Write-JuicerReg $Ip6 'DisabledComponents' 'DWord' 32
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'YaEstaba'
        (Read-JuicerReg $Ip6 'DisabledComponents').Value | Should -Be 32
    }

    It 'IPv6 quitado en todos los adaptadores conectados: se vuelve a marcar, y deshacer lo quita' {
        $m = New-WiredMachine
        foreach ($a in $m.Backend.State.Adapters) { $a.Ipv6 = $false }
        $t = Find-JuicerTweak 'reparar.ipv6'
        (Get-JuicerTweakState $t).State | Should -Be 'Parcial'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        @($m.Backend.State.Adapters | Where-Object { $_.Ipv6 }).Count | Should -Be 2
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        # The USB one is gone by then: the other still goes back, and the undo is not left half done.
        [void]$m.Backend.State.RemovedAdapters.Add($WifiGuid)
        (Undo-JuicerTweak 'reparar.ipv6').Outcome | Should -Be 'Deshecho'
        $m.Backend.State.Adapters[0].Ipv6 | Should -BeFalse
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'si algún adaptador conectado lo conserva, alguien eligió: no se toca ninguno' {
        $m = New-WiredMachine
        $m.Backend.State.Adapters[0].Ipv6 = $false
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'YaEstaba'
        $m.Backend.State.Adapters[0].Ipv6 | Should -BeFalse
        # The one that has it is not connected: it does not count.
        $m.Backend.State.Adapters[1].Up = $false
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'Aplicado'
        $m.Backend.State.Adapters[0].Ipv6 | Should -BeTrue
    }

    It 'un adaptador sin IPv4 ni IPv6, que sirve a otro, no cuenta ni se toca' {
        $m = New-WiredMachine
        foreach ($a in $m.Backend.State.Adapters) { $a.Ipv4 = $false; $a.Ipv6 = $false }
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.ipv6')).State | Should -Be 'Aplicado'
        $m.Backend.State.Adapters[1].Ipv4 = $true
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'Aplicado'
        $m.Backend.State.Adapters[0].Ipv6 | Should -BeFalse
        $m.Backend.State.Adapters[1].Ipv6 | Should -BeTrue
    }

    It 'sin ninguno conectado, o sin poder leerlos, no se ofrece nada' {
        $m = New-WiredMachine
        foreach ($a in $m.Backend.State.Adapters) { $a.Ipv6 = $false; $a.Up = $false }
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.ipv6')).State | Should -Be 'Aplicado'
        foreach ($a in $m.Backend.State.Adapters) { $a.Up = $true }
        $m.Backend.NetAdaptersAll = { throw 'sin permiso' }
        (Get-JuicerTweakState (Find-JuicerTweak 'reparar.ipv6')).State | Should -Be 'Aplicado'
    }

    It 'al devolver IPv6, la protección se revisa si está puesta, y si no, no' {
        Mock -ModuleName WinJuicer Repair-JuicerShield { throw 'la revisión falla' }
        Write-JuicerReg $Ip6 'DisabledComponents' 'DWord' 255
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'Aplicado'
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 0 -Exactly
        [void](Undo-JuicerTweak 'reparar.ipv6')
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        # Whatever happens in that look, the tweak is applied.
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.ipv6')).Outcome | Should -Be 'Aplicado'
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 1 -Exactly
    }

    It 'el mantenimiento automático apagado se reactiva con la optimización semanal' {
        $M.Backend.State.Tasks['\Microsoft\Windows\Defrag\|ScheduledDefrag'] = @{ Enabled = $true }
        Write-JuicerReg $Maint 'MaintenanceDisabled' 'DWord' 0
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.optimizar')).Outcome | Should -Be 'YaEstaba'
        Write-JuicerReg $Maint 'MaintenanceDisabled' 'DWord' 1
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.optimizar')).Outcome | Should -Be 'Aplicado'
        Read-JuicerReg $Maint 'MaintenanceDisabled' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'reparar.optimizar').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg $Maint 'MaintenanceDisabled').Value | Should -Be 1
    }
}

Describe 'La fecha de último acceso' {
    BeforeEach { $script:M = New-CatalogMachine }

    It 'con <Value> ya está desactivada: no hay nada que cambiar' -ForEach @(@{ Value = 1 }, @{ Value = 2147483649 }, @{ Value = 2147483651 }) {
        Write-JuicerReg $Fs 'NtfsDisableLastAccessUpdate' 'DWord' $Value
        (Invoke-JuicerTweak (Find-JuicerTweak 'disco.ultimoacceso')).Outcome | Should -Be 'YaEstaba'
        (Read-JuicerReg $Fs 'NtfsDisableLastAccessUpdate').Value | Should -Be $Value
    }

    It 'con <Value> está activada: se cambia, y deshacer devuelve ese mismo valor' -ForEach @(@{ Value = 0 }, @{ Value = 2147483648 }, @{ Value = 2147483650 }) {
        Write-JuicerReg $Fs 'NtfsDisableLastAccessUpdate' 'DWord' $Value
        (Invoke-JuicerTweak (Find-JuicerTweak 'disco.ultimoacceso')).Outcome | Should -Be 'Aplicado'
        (Read-JuicerReg $Fs 'NtfsDisableLastAccessUpdate').Value | Should -Be 2147483649
        (Undo-JuicerTweak 'disco.ultimoacceso').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg $Fs 'NtfsDisableLastAccessUpdate').Value | Should -Be $Value
    }

    It 'sin el valor también se aplica, y en un disco duro avisa de que puede estar ya así' {
        (Invoke-JuicerTweak (Find-JuicerTweak 'disco.ultimoacceso')).Outcome | Should -Be 'Aplicado'
        [void](Undo-JuicerTweak 'disco.ultimoacceso')
        Read-JuicerReg $Fs 'NtfsDisableLastAccessUpdate' | Should -BeNullOrEmpty
        (Get-JuicerAdvice (New-CatalogHw -Media 'HDD'))['disco.ultimoacceso'].Reason | Should -BeLike '*puede tenerlo ya desactivado*'
    }
}

Describe 'Restablecer la red' {
    BeforeEach {
        $script:M = New-WiredMachine
        # netsh and ipconfig: the dump answers, and the TCP/IP reset takes the DNS of each adapter with it.
        $cfg = @{ Code = 0; Nics = @("$Nics\$EthGuid", "$Nics\$WifiGuid"); Dump = "pushd interface ipv4`nset interface interface=Conexión`npopd" }
        $script:Netsh = $cfg
        $M.Backend.State.Run = {
            param($File, $Arguments)
            $line = ($File + ' ' + (@($Arguments) -join ' ')).Trim()
            if ($line -eq 'netsh.exe -c interface dump') {
                return [pscustomobject]@{ Code = $cfg.Code; Output = $cfg.Dump }
            }
            if ($line -eq 'netsh.exe int ip reset') { foreach ($k in $cfg.Nics) { Write-JuicerReg $k 'NameServer' 'String' '' } }
            [pscustomobject]@{ Code = 0; Output = 'Correcto' }
        }.GetNewClosure()
    }
    AfterEach { Get-ChildItem -LiteralPath (Get-JuicerHome) -Filter 'red-antes-*.txt' | Remove-Item }

    It 'primero guarda la copia y dice cómo recuperarla; después restablece' {
        $r = @(Invoke-JuicerNetworkReset)
        @($M.Backend.State.Calls) | Should -Be @('netsh.exe -c interface dump', 'netsh.exe winsock reset', 'netsh.exe int ip reset', 'ipconfig.exe /flushdns')
        $r.Count | Should -Be 4
        @($r | Where-Object { -not $_.Ok }).Count | Should -Be 0
        $file = @(Get-ChildItem -LiteralPath (Get-JuicerHome) -Filter 'red-antes-*.txt')
        $file.Count | Should -Be 1
        $r[0].Output | Should -Match ('^Para recuperarla, como administrador: netsh -f ".*' + [regex]::Escape($file[0].Name) + '"$')
    }

    It 'sin copia no cambia nada, salvo que se pida así' {
        $Netsh.Code = 1
        $r = @(Invoke-JuicerNetworkReset)
        $r.Count | Should -Be 1
        $r[0].Ok | Should -BeFalse
        $r[0].Output | Should -BeLike 'No se ha cambiado nada*'
        @($M.Backend.State.Calls) | Should -Be @('netsh.exe -c interface dump')
        @(Get-ChildItem -LiteralPath (Get-JuicerHome) -Filter 'red-antes-*.txt').Count | Should -Be 0
        $M.Backend.State.Calls.Clear()
        @(Invoke-JuicerNetworkReset -WithoutCopy).Count | Should -Be 3
        @($M.Backend.State.Calls) | Should -Be @('netsh.exe winsock reset', 'netsh.exe int ip reset', 'ipconfig.exe /flushdns')
    }

    It 'la copia lleva los mismos bytes que dio netsh, sin marca delante, y la fecha en el nombre' {
        $c = Save-JuicerNetworkCopy -Now ([datetime]'2026-03-04T05:06:07')
        $c.Ok | Should -BeTrue
        Split-Path -Leaf $c.Path | Should -Be 'red-antes-20260304-050607.txt'
        $bytes = [IO.File]::ReadAllBytes($c.Path)
        $want = [Console]::OutputEncoding.GetBytes("pushd interface ipv4`r`nset interface interface=Conexión`r`npopd`r`n")
        [Convert]::ToBase64String($bytes) | Should -Be ([Convert]::ToBase64String($want))
        $bytes[0] | Should -Be ([byte][char]'p')
    }

    It 'con la protección puesta, su DNS vuelve en el momento y se dice' {
        [void](Enable-JuicerShield)
        $filtered = (Get-JuicerDnsServers $EthGuid).V4
        @($filtered).Count | Should -Be 2
        $r = @(Invoke-JuicerNetworkReset)
        $r[-1].Step | Should -Be 'Protección contra contenido adulto'
        $r[-1].Ok | Should -BeTrue
        $r[-1].Output | Should -BeLike '*Ethernet*'
        (Get-JuicerDnsServers $EthGuid).V4 | Should -Be $filtered
        (Get-JuicerDnsServers $WifiGuid).V4 | Should -Be $filtered
    }

    It 'sin la protección, ni la toca ni la nombra' {
        Mock -ModuleName WinJuicer Repair-JuicerShield { $null }
        $r = @(Invoke-JuicerNetworkReset)
        Should -Invoke -ModuleName WinJuicer Repair-JuicerShield -Times 0 -Exactly
        @($r | Where-Object { $_.Step -like 'Protección*' }).Count | Should -Be 0
    }

    It 'antes de decir que sí se lee qué valores a mano se van a borrar' {
        $eth = "$Nics\$EthGuid"
        Write-JuicerReg $eth 'EnableDHCP' 'DWord' 0
        Write-JuicerReg $eth 'IPAddress' 'MultiString' @('192.168.1.50')
        Write-JuicerReg $eth 'DefaultGateway' 'MultiString' @('192.168.1.1')
        Write-JuicerReg $eth 'NameServer' 'String' '1.1.1.1'
        # Left over from when it was fixed: with DHCP on, it is not in use.
        Write-JuicerReg "$Nics\$WifiGuid" 'IPAddress' 'MultiString' @('10.0.0.9')
        $static = @(Get-JuicerStaticNetwork)
        $static.Count | Should -Be 1
        $text = Get-JuicerNetResetWarning -Static $static
        $text | Should -BeLike '*También borra la IP fija, la puerta de enlace y el DNS que hayas puesto a mano. Tienes valores a mano en: Ethernet (IP 192.168.1.50, puerta de enlace 192.168.1.1, DNS 1.1.1.1).*'
        Get-JuicerNetResetWarning | Should -Be $text
        # The protection's own DNS is not something set by hand, and it comes back.
        [void](Enable-JuicerShield)
        $text = Get-JuicerNetResetWarning
        $text | Should -BeLike '*Ethernet (IP 192.168.1.50, puerta de enlace 192.168.1.1).*'
        $text | Should -BeLike '*La protección contra contenido adulto sigue puesta*'
    }

    It 'sin nada a mano no inventa ninguno; el DNS puesto con Win Juicer se avisa' {
        Get-JuicerNetResetWarning | Should -Not -BeLike '*Tienes valores a mano*'
        Get-JuicerNetResetWarning | Should -Not -BeLike '*con Win Juicer*'
        (Invoke-JuicerTweak (New-JuicerDnsTweak 'Quad9')).Outcome | Should -Be 'Aplicado'
        Get-JuicerNetResetWarning | Should -BeLike '*Ethernet (DNS 9.9.9.9*El DNS que elegiste con Win Juicer también se quita*'
    }
}

Describe 'Por dónde sale el tráfico' {
    BeforeAll {
        function New-TestRoute {
            param([string]$Prefix, [int]$IfIndex, [int]$Route = 0, [int]$Nic = 25, [bool]$Up = $true)
            @{ Prefix = $Prefix; IfIndex = $IfIndex; RouteMetric = $Route; InterfaceMetric = $Nic; Up = $Up }
        }
        # The interfaces chosen, in order.
        function Get-ChosenIndex {
            param([object[]]$Routes)
            $r = Select-JuicerDefaultRoute $Routes
            @($r | ForEach-Object { $_.IfIndex })
        }
    }

    It 'cuenta la métrica de la interfaz, no sólo la de la ruta: la VPN gana' {
        # The same route metric: with that alone, the first one won.
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10 0 25), (New-TestRoute '0.0.0.0/0' 20 0 5)) | Should -Be @(20)
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10 0 25), (New-TestRoute '0.0.0.0/0' 20 15 5)) | Should -Be @(20)
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10 0 5), (New-TestRoute '0.0.0.0/0' 20 15 5)) | Should -Be @(10)
    }

    It 'una VPN que parte la ruta en dos mitades gana aunque su métrica sea peor' {
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10 0 5), (New-TestRoute '0.0.0.0/1' 20 256 25), (New-TestRoute '128.0.0.0/1' 20 256 25)) | Should -Be @(20)
        Get-ChosenIndex @((New-TestRoute '::/0' 10 0 5), (New-TestRoute '::/1' 20 256 25), (New-TestRoute '8000::/1' 20 256 25)) | Should -Be @(20)
    }

    It 'no cuenta un adaptador desconectado' {
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10 0 25), (New-TestRoute '0.0.0.0/0' 20 0 5 $false)) | Should -Be @(10)
        (Select-JuicerDefaultRoute @((New-TestRoute '0.0.0.0/0' 20 0 5 $false))).Count | Should -Be 0
        (Select-JuicerDefaultRoute @()).Count | Should -Be 0
    }

    It 'IPv4 primero; IPv6 aparte sólo si sale por otro sitio, o si no hay más' {
        Get-ChosenIndex @((New-TestRoute '::/0' 10), (New-TestRoute '0.0.0.0/0' 10)) | Should -Be @(10)
        Get-ChosenIndex @((New-TestRoute '::/0' 10), (New-TestRoute '0.0.0.0/0' 20)) | Should -Be @(20, 10)
        Get-ChosenIndex @((New-TestRoute '::/0' 10)) | Should -Be @(10)
    }

    It 'los túneles IPv6 del propio Windows no son una VPN: <Alias>' -ForEach @(
        @{ Alias = 'Teredo Tunneling Pseudo-Interface' }
        @{ Alias = 'isatap.{11111111-AAAA-BBBB-CCCC-000000000001}' }
        @{ Alias = '6TO4 Adapter' }
    ) {
        $tunnel = New-TestRoute '::/0' 5 0 75
        $tunnel.Alias = $Alias
        # Without IPv6 at home, theirs is the only IPv6 route there is.
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10), $tunnel) | Should -Be @(10)
        $tunnel.Alias = 'Mi VPN'
        Get-ChosenIndex @((New-TestRoute '0.0.0.0/0' 10), $tunnel) | Should -Be @(10, 5)
    }

    It 'la comprobación de la protección mira también por dónde sale IPv6' {
        $m = New-WiredMachine
        [void](Enable-JuicerShield)
        $m.Backend.State.Route = @{
            Name = 'Ethernet'; Description = 'Realtek'; Virtual = $false; Servers = @('185.228.168.168')
            Ipv6 = @{ Name = 'Túnel'; Description = 'Wintun'; Virtual = $true; Servers = @('fd00::1') }
        }
        $c = @(Get-JuicerShieldCheck)
        @($c | Where-Object { $_.Title -eq 'Tu conexión (Ethernet) usa el DNS filtrado' })[0].Ok | Should -BeTrue
        $six = @($c | Where-Object { $_.Title -like 'Tu conexión por IPv6*' })
        $six.Count | Should -Be 1
        $six[0].Ok | Should -BeFalse
        $six[0].Title | Should -BeLike '*«Túnel»*adaptador virtual*'
    }
}

Describe 'La protección: DNS cifrados sin filtro y navegadores sin reglas' {
    BeforeEach {
        $script:M = New-WiredMachine
        $script:DohNames = @('cloudflare-dns.com', 'chrome.cloudflare-dns.com', 'mozilla.cloudflare-dns.com', 'one.one.one.one', 'dns.google',
            'dns.quad9.net', 'dns.nextdns.io', 'doh.opendns.com', 'dns.adguard-dns.com', 'unfiltered.adguard-dns.com')
    }

    It 'el archivo hosts cierra los DNS cifrados sin filtro, y nunca los que filtran' {
        [void](Enable-JuicerShield)
        $h = $M.Backend.State.Hosts
        foreach ($n in $DohNames) { $h | Should -Match ('(?m)^0\.0\.0\.0 ' + [regex]::Escape($n) + '\r?$') -Because $n }
        # What was already blocked still is.
        $h | Should -Match '(?m)^0\.0\.0\.0 api\.sec-tunnel\.com\r?$'
        $h | Should -Not -Match 'family\.cloudflare-dns\.com'
        $h | Should -Not -Match 'cleanbrowsing'
        @(Repair-JuicerShield) | Should -BeNullOrEmpty
    }

    It 'lo que dejó una versión anterior se completa solo, sin perder nada' {
        [void](Enable-JuicerShield)
        $full = $M.Backend.State.Hosts
        $old = $full
        foreach ($n in $DohNames) { $old = $old -replace ('(?m)^(0\.0\.0\.0|::) ' + [regex]::Escape($n) + '\r?\n'), '' }
        $old.Length | Should -BeLessThan $full.Length
        $M.Backend.State.Hosts = $old
        @(Repair-JuicerShield | Where-Object { $_ -like 'Archivo hosts:*los DNS cifrados sin filtro*' }).Count | Should -Be 1
        $M.Backend.State.Hosts | Should -Be $full
    }

    It 'dice qué navegadores no tienen reglas propias, sólo si están instalados y sin darlo por malo' {
        [void](Enable-JuicerShield)
        @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*reglas de navegador*' }).Count | Should -Be 0
        $un = 'Software\Microsoft\Windows\CurrentVersion\Uninstall'
        # A game whose name only starts the same.
        Write-JuicerReg "HKLM\$un\juego" 'DisplayName' 'String' 'Operation Flashpoint'
        @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*reglas de navegador*' }).Count | Should -Be 0
        Write-JuicerReg "HKCU\$un\Opera 115" 'DisplayName' 'String' 'Opera Stable 115.0.5322.77'
        Write-JuicerReg "HKCU\$un\Vivaldi" 'DisplayName' 'String' 'Vivaldi'
        $line = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*reglas de navegador*' })
        $line.Count | Should -Be 1
        $line[0].Ok | Should -BeNullOrEmpty
        $line[0].Title | Should -Be 'Opera y Vivaldi, sin las reglas de navegador de Win Juicer'
        $line[0].Detail | Should -BeLike '*sí les afectan*'
        Remove-JuicerReg "HKCU\$un\Vivaldi" 'DisplayName'
        $line = @(Get-JuicerShieldCheck | Where-Object { $_.Title -like '*reglas de navegador*' })
        $line[0].Title | Should -Be 'Opera, sin las reglas de navegador de Win Juicer'
        $line[0].Detail | Should -BeLike '*sí le afectan*'
    }

    It 'deshacer un cambio de una versión anterior no le quita a la protección una de sus reglas' {
        $edge = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'
        $old = { @{ Id = 'fondo.edge'; Title = 'Edge'; Category = 'Segundo plano'; Reboot = 'No'; AppliedAt = '2026-01-01T00:00:00'; Actions = @(@{ Type = 'Registry'; Id = "reg|$($edge.ToLowerInvariant())|backgroundmodeenabled"; Path = $edge; Name = 'BackgroundModeEnabled'; Old = $null; CreatedKeys = @() }) } }
        # Without the protection it goes back, as always.
        Write-JuicerReg $edge 'BackgroundModeEnabled' 'DWord' 0
        Save-JuicerJournal @(& $old)
        (Undo-JuicerTweak 'fondo.edge').Outcome | Should -Be 'Deshecho'
        Read-JuicerReg $edge 'BackgroundModeEnabled' | Should -BeNullOrEmpty
        [void](Enable-JuicerShield)
        Save-JuicerJournal @(& $old)
        (Undo-JuicerTweak 'fondo.edge').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg $edge 'BackgroundModeEnabled').Value | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 0
    }
}

# Get-Service gives a real object that Windows answers for: here, one that does what the test says.
Describe 'Detener y arrancar servicios sin esperar para siempre' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
    BeforeAll {
        # After: the state it goes to when told, and how many looks later.
        function New-FakeSvc {
            param([string]$Status, [string]$Through, [string]$After, [int]$Looks = 0, [string]$Fails)
            $svc = [pscustomobject]@{ Status = $Status; Through = $Through; After = $After; Looks = $Looks; Told = 0; Gone = $false; Fails = $Fails }
            $tell = { $this.Told++; if ($this.Fails) { throw $this.Fails }; $this.Status = $this.Through }
            $svc | Add-Member -MemberType ScriptMethod -Name Stop -Value $tell
            $svc | Add-Member -MemberType ScriptMethod -Name Start -Value $tell
            $svc | Add-Member -MemberType ScriptMethod -Name Refresh -Value { if ($this.Status -eq $this.Through) { if ($this.Looks -le 0) { $this.Status = $this.After } else { $this.Looks-- } } }
            $svc | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Gone = $true }
            $svc
        }
    }
    BeforeEach {
        $script:Svc = $null
        Mock -ModuleName WinJuicer Get-Service { $script:Svc }
        Mock -ModuleName WinJuicer Start-Sleep { return }
        # What it used before, which waits for as long as it takes.
        Mock -ModuleName WinJuicer Stop-Service { throw 'sin límite' }
        Mock -ModuleName WinJuicer Start-Service { throw 'sin límite' }
    }

    It 'uno que se detiene, aunque tarde un poco' {
        $script:Svc = New-FakeSvc 'Running' 'StopPending' 'Stopped' -Looks 3
        & (Get-Module WinJuicer) { Stop-WinService 'uno' }
        $Svc.Status | Should -Be 'Stopped'
        $Svc.Told | Should -Be 1
        $Svc.Gone | Should -BeTrue
    }

    It 'uno atascado: se deja de esperar y se dice' {
        $script:Svc = New-FakeSvc 'Running' 'StopPending' 'StopPending'
        { & (Get-Module WinJuicer) { Stop-WinService 'uno' -TimeoutSec 0 } } | Should -Throw 'no se ha detenido en 0 segundos.'
        $script:Svc = New-FakeSvc 'Stopped' 'StartPending' 'StartPending'
        { & (Get-Module WinJuicer) { Start-WinService 'uno' -TimeoutSec 0 } } | Should -Throw 'no ha arrancado en 0 segundos.'
        $script:Svc = New-FakeSvc 'Stopped' 'StartPending' 'Stopped'
        { & (Get-Module WinJuicer) { Start-WinService 'uno' } } | Should -Throw 'no ha arrancado.'
        $Svc.Gone | Should -BeTrue
    }

    It 'lo que ya está como se pide no se toca, y el motivo de Windows se conserva' {
        $script:Svc = New-FakeSvc 'Stopped' 'x' 'x'
        & (Get-Module WinJuicer) { Stop-WinService 'uno' }
        $Svc.Told | Should -Be 0
        $script:Svc = New-FakeSvc 'Running' 'x' 'x'
        & (Get-Module WinJuicer) { Start-WinService 'uno' }
        $Svc.Told | Should -Be 0
        $script:Svc = New-FakeSvc 'Stopped' 'StartPending' 'Running' -Fails 'Acceso denegado'
        { & (Get-Module WinJuicer) { Start-WinService 'uno' } } | Should -Throw '*Acceso denegado*'
    }

    It 'la limpieza no vacía la carpeta de un servicio que no se ha detenido, y vuelve a arrancar el otro' {
        $dir = Join-Path $TestDrive 'descargas'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $dir 'a.cab'), 'x')
        Mock -ModuleName WinJuicer Test-JuicerRebootPending { $false }
        Mock -ModuleName WinJuicer Get-JuicerCleanupTargets { @{ Name = 'Descargas'; Path = $dir; Hours = 0; Services = @('uno', 'dos') } }.GetNewClosure()
        Mock -ModuleName WinJuicer Get-Service { [pscustomobject]@{ Status = 'Running' } }
        Mock -ModuleName WinJuicer Stop-WinService { if ($Name -eq 'dos') { throw 'no se ha detenido en 30 segundos.' } }
        Mock -ModuleName WinJuicer Start-WinService { return }
        $r = @(Invoke-JuicerCleanup -DeliveryCache $false)
        $r[0].Note | Should -BeLike 'sin tocar: el servicio*no se ha detenido'
        $r[0].Freed | Should -Be 0
        Test-Path -LiteralPath (Join-Path $dir 'a.cab') | Should -BeTrue
        Should -Invoke -ModuleName WinJuicer Start-WinService -Times 1 -Exactly -ParameterFilter { $Name -eq 'uno' }
        Should -Invoke -ModuleName WinJuicer Start-WinService -Times 1 -Exactly
    }
}

Describe 'Lo que dice y toca la telemetría' {
    It 'conoce también el otro nombre de la tarea de compatibilidad, y sólo ésa puede fallar sin deshacer lo demás' {
        $t = Find-JuicerTweak 'privacidad.telemetria'
        $actions = Resolve-JuicerActions $t
        $exp = @($actions | Where-Object { $_.Optional })
        $exp.Count | Should -Be 1
        $exp[0].Name | Should -Be 'Microsoft Compatibility Appraiser Exp'
        $exp[0].Path | Should -Be '\Microsoft\Windows\Application Experience\'
        $t.Gain | Should -BeLike '*lo normal es que esos picos desaparezcan*' -Because 'Windows puede usar otra tarea: no se promete'
    }
}

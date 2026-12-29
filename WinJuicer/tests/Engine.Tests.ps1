BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest
}

Describe 'Valores de registro' {
    It 'normaliza un DWORD venga como venga' {
        foreach ($v in -1, 0xFFFFFFFFL, [uint32]::MaxValue, '4294967295', [int64]4294967295) {
            ConvertTo-JuicerRegValue 'DWord' $v | Should -Be ([uint32]::MaxValue)
        }
        ConvertTo-JuicerRegValue 'DWord' 0x80000001L | Should -Be ([uint32]2147483649)
    }

    It 'entrega a .NET el DWORD alto como Int32' {
        ConvertTo-JuicerNativeRegValue 'DWord' 4294967295 | Should -Be -1
        (ConvertTo-JuicerNativeRegValue 'DWord' 4294967295).GetType().Name | Should -Be 'Int32'
        ConvertTo-JuicerNativeRegValue 'DWord' 2147483649 | Should -Be -2147483647
    }

    It 'rechaza DWORD fuera de rango' {
        { ConvertTo-JuicerRegValue 'DWord' 4294967296 } | Should -Throw
    }

    It 'conserva el tipo de cadenas múltiples y binarios' {
        $m = ConvertTo-JuicerRegValue 'MultiString' @('a')
        , $m | Should -BeOfType [string[]]
        $m.Count | Should -Be 1
        $b = ConvertTo-JuicerRegValue 'Binary' 'AQID'
        , $b | Should -BeOfType [byte[]]
        $b.Count | Should -Be 3
        (ConvertTo-JuicerRegValue 'Binary' @(1, 2, 3))[2] | Should -Be 3
    }

    It 'compara por tipo y por valor' {
        Test-JuicerRegValueEqual @{ Kind = 'DWord'; Value = -1 } @{ Kind = 'DWord'; Value = 4294967295 } | Should -BeTrue
        Test-JuicerRegValueEqual @{ Kind = 'String'; Value = '0' } @{ Kind = 'DWord'; Value = 0 } | Should -BeFalse
        Test-JuicerRegValueEqual @{ Kind = 'MultiString'; Value = @('a', 'b') } @{ Kind = 'MultiString'; Value = @('a', 'b') } | Should -BeTrue
        Test-JuicerRegValueEqual @{ Kind = 'MultiString'; Value = @('a') } @{ Kind = 'MultiString'; Value = @('a', 'b') } | Should -BeFalse
        Test-JuicerRegValueEqual $null $null | Should -BeTrue
        Test-JuicerRegValueEqual $null @{ Kind = 'DWord'; Value = 0 } | Should -BeFalse
    }
}

Describe 'Diario en JSON' {
    It 'escribe los arrays que salen de una función como arrays, también en 5.1' {
        $m = New-FakeMachine
        $h = @{
            Created = (Get-JuicerMissingKeys 'HKCU\Software\No\Existe')
            Empty   = (Get-JuicerMissingKeys 'HKCU')
            Multi   = (ConvertTo-JuicerRegValue 'MultiString' @('a'))
            Text    = "comillas `" barra \ salto`n ñ"
            Big     = [uint32]::MaxValue
            Flag    = $true
            Nothing = $null
            Nested  = @(@{ X = 1 })
        }
        $back = ConvertTo-JuicerHashtable (ConvertTo-JuicerJson $h | ConvertFrom-Json)
        , $back.Created | Should -BeOfType [object[]]
        $back.Created | Should -Be @('HKCU\Software', 'HKCU\Software\No', 'HKCU\Software\No\Existe')
        @($back.Empty).Count | Should -Be 0
        $back.Multi | Should -Be @('a')
        $back.Text | Should -Be $h.Text
        $back.Big | Should -Be 4294967295
        $back.Flag | Should -BeTrue
        $back.Nothing | Should -BeNullOrEmpty
        $back.Nested[0].X | Should -Be 1
    }
}

Describe 'Cadenas de tokens de DirectX' {
    It 'respeta el orden y los demás tokens' {
        $t = ConvertFrom-JuicerTokenString 'VRROptimizeEnable=0;AutoHDREnable=1;'
        Set-JuicerTokenValue $t 'SwapEffectUpgradeEnable' 1
        ConvertTo-JuicerTokenString $t | Should -Be 'VRROptimizeEnable=0;AutoHDREnable=1;SwapEffectUpgradeEnable=1;'
        Set-JuicerTokenValue $t 'vrroptimizeenable' $null
        ConvertTo-JuicerTokenString $t | Should -Be 'AutoHDREnable=1;SwapEffectUpgradeEnable=1;'
    }

    It 'tolera cadenas vacías o sin punto y coma final' {
        (ConvertFrom-JuicerTokenString '').Count | Should -Be 0
        Get-JuicerTokenValue (ConvertFrom-JuicerTokenString 'GpuPreference=2') 'GpuPreference' | Should -Be '2'
    }
}

Describe 'Aplicar y deshacer' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
    }

    It 'deja el registro exactamente como estaba, claves creadas incluidas' {
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 5
        Write-JuicerReg 'HKCU\Software\A' 'z' 'MultiString' @('uno', 'dos')
        $before = Get-MachineSnapshot $m
        $t = @{ Id = 'p1'; Title = 'P1'; Category = 'Prueba'; Reboot = 'No'; Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 0xFFFFFFFFL }
                @{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'z'; Delete = $true }
                @{ Type = 'Registry'; Path = 'HKCU\Software\Nueva\Honda'; Name = 'y'; Kind = 'String'; Value = 'hola' }
                @{ Type = 'Registry'; Path = 'HKCU\Software\Nueva\Honda'; Name = ''; Kind = 'String'; Value = '' }
                @{ Type = 'Registry'; Path = 'HKCU\Software\Bin'; Name = 'b'; Kind = 'Binary'; Value = [byte[]](3, 0, 0, 0, 255) }
            )
        }
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        (Read-JuicerReg 'HKCU\Software\A' 'x').Value | Should -Be ([uint32]::MaxValue)
        Read-JuicerReg 'HKCU\Software\A' 'z' | Should -BeNullOrEmpty
        (Read-JuicerReg 'HKCU\Software\Nueva\Honda' '').Value | Should -Be ''

        (Undo-JuicerTweak 'p1').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $m | Should -Be $before
        Test-JuicerRegKey 'HKCU\Software\Nueva' | Should -BeFalse
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'no borra una clave creada si otro programa escribió en ella después' {
        $t = @{ Id = 'p2'; Title = 'P2'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\Mia'; Name = 'v'; Value = 1 }) }
        [void](Invoke-JuicerTweak $t)
        Write-JuicerReg 'HKCU\Software\Mia' 'ajeno' 'DWord' 7
        [void](Undo-JuicerTweak 'p2')
        Read-JuicerReg 'HKCU\Software\Mia' 'v' | Should -BeNullOrEmpty
        (Read-JuicerReg 'HKCU\Software\Mia' 'ajeno').Value | Should -Be 7
    }

    It 'dice «ya estaba» y no anota nada si no hay nada que cambiar' {
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 1
        $t = @{ Id = 'p3'; Title = 'P3'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 1 }) }
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'YaEstaba'
        (Read-JuicerJournal).Count | Should -Be 0
        (Undo-JuicerTweak 'p3').Outcome | Should -Be 'NadaQueDeshacer'
    }

    It 'al reaplicar conserva el estado original, no el intermedio' {
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 5
        $t = @{ Id = 'p4'; Title = 'P4'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 0 }) }
        [void](Invoke-JuicerTweak $t)
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 9
        (Get-JuicerTweakState $t).State | Should -Be 'Pendiente'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        [void](Undo-JuicerTweak 'p4')
        (Read-JuicerReg 'HKCU\Software\A' 'x').Value | Should -Be 5
    }

    It 'si una acción falla, revierte las anteriores y no deja rastro en el diario' {
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 5
        $m.Backend.State.Services['Svc'] = @{ Start = 'Automatic'; Running = $true }
        $before = Get-MachineSnapshot $m
        $t = @{ Id = 'p5'; Title = 'P5'; Category = 'Prueba'; Reboot = 'No'; Actions = @(
                @{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 0 }
                @{ Type = 'Service'; Name = 'Svc'; Start = 'Disabled' }
                @{ Type = 'Custom'; Key = 'roto'; Label = 'Falla'; Test = { $false }; Capture = { @{} }; Apply = { throw 'se rompió' }; Restore = { } }
            )
        }
        $r = Invoke-JuicerTweak $t
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -Match 'se rompió'
        Get-MachineSnapshot $m | Should -Be $before
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'avisa si Windows no conserva el cambio' {
        $real = $m.Backend.RegWrite
        $m.Backend.RegWrite = { param($Path, $Name, $Kind, $Value) if ($Path -notlike '*Terco*') { & $real $Path $Name $Kind $Value } }.GetNewClosure()
        $t = @{ Id = 'p6'; Title = 'P6'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\Terco'; Name = 'x'; Value = 1 }) }
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'NoSeMantuvo'
    }

    It 'simular no cambia nada y describe lo que haría' {
        $before = Get-MachineSnapshot $m
        $t = @{ Id = 'p7'; Title = 'P7'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\S'; Name = 'x'; Value = 300 }) }
        $r = Invoke-JuicerTweak $t -Simulate
        $r.Outcome | Should -Be 'Simulado'
        $r.Changes | Should -Be @('HKCU\Software\S\x = 300 (0x12C)')
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'en un token sólo deshace el suyo, aunque otros hayan cambiado después' {
        $p = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'
        Write-JuicerReg $p 'DirectXUserGlobalSettings' 'String' 'VRROptimizeEnable=0;'
        $t = @{ Id = 'p8'; Title = 'P8'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'RegistryToken'; Path = $p; Name = 'DirectXUserGlobalSettings'; Token = 'SwapEffectUpgradeEnable'; Value = '1' }) }
        [void](Invoke-JuicerTweak $t)
        (Read-JuicerReg $p 'DirectXUserGlobalSettings').Value | Should -Be 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=1;'
        Write-JuicerReg $p 'DirectXUserGlobalSettings' 'String' 'VRROptimizeEnable=0;SwapEffectUpgradeEnable=1;AutoHDREnable=1;'
        [void](Undo-JuicerTweak 'p8')
        (Read-JuicerReg $p 'DirectXUserGlobalSettings').Value | Should -Be 'VRROptimizeEnable=0;AutoHDREnable=1;'
    }

    It 'un token en un valor que no existía se borra entero al deshacer' {
        $p = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'
        $before = Get-MachineSnapshot $m
        $t = @{ Id = 'p9'; Title = 'P9'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'RegistryToken'; Path = $p; Name = 'C:\Juegos\x.exe'; Token = 'GpuPreference'; Value = '2' }) }
        [void](Invoke-JuicerTweak $t)
        (Read-JuicerReg $p 'C:\Juegos\x.exe').Value | Should -Be 'GpuPreference=2;'
        [void](Undo-JuicerTweak 'p9')
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'servicios: tipo de inicio y estado, ida y vuelta' {
        $m.Backend.State.Services['DiagTrack'] = @{ Start = 'AutomaticDelayed'; Running = $true }
        $t = @{ Id = 'p10'; Title = 'P10'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Service'; Name = 'DiagTrack'; Start = 'Disabled' }) }
        [void](Invoke-JuicerTweak $t)
        $m.Backend.State.Services['DiagTrack'].Start | Should -Be 'Disabled'
        $m.Backend.State.Services['DiagTrack'].Running | Should -BeFalse
        [void](Undo-JuicerTweak 'p10')
        $m.Backend.State.Services['DiagTrack'].Start | Should -Be 'AutomaticDelayed'
        $m.Backend.State.Services['DiagTrack'].Running | Should -BeTrue
    }

    It 'un servicio que no existe no es un error' {
        $t = @{ Id = 'p11'; Title = 'P11'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Service'; Name = 'NoExiste'; Start = 'Disabled' }) }
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'YaEstaba'
    }

    It 'Defender: no quita al deshacer una exclusión que ya existía' {
        [void]$m.Backend.State.Defender.Add('D:\Juegos')
        $a = @{ Id = 'p12'; Title = 'P12'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'DefenderExclusion'; Path = 'd:\juegos\' }) }
        (Invoke-JuicerTweak $a).Outcome | Should -Be 'YaEstaba'
        $b = @{ Id = 'p13'; Title = 'P13'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'DefenderExclusion'; Path = 'E:\Steam\steamapps' }) }
        (Invoke-JuicerTweak $b).Outcome | Should -Be 'Aplicado'
        [void](Undo-JuicerTweak 'p13')
        @($m.Backend.State.Defender) | Should -Be @('D:\Juegos')
    }

    It 'tareas programadas' {
        $m.Backend.State.Tasks['\|Updater'] = @{ Enabled = $true }
        $t = @{ Id = 'p14'; Title = 'P14'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Task'; Path = '\'; Name = 'Updater'; Enabled = $false }) }
        [void](Invoke-JuicerTweak $t)
        $m.Backend.State.Tasks['\|Updater'].Enabled | Should -BeFalse
        [void](Undo-JuicerTweak 'p14')
        $m.Backend.State.Tasks['\|Updater'].Enabled | Should -BeTrue
    }

    It 'SystemParametersInfo' {
        $m.Backend.State.Spi[[uint32]0x1042] = $true
        $t = @{ Id = 'p15'; Title = 'P15'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Spi'; Get = 0x1042; Set = 0x1043; Value = $false }) }
        [void](Invoke-JuicerTweak $t)
        $m.Backend.State.Spi[[uint32]0x1042] | Should -BeFalse
        [void](Undo-JuicerTweak 'p15')
        $m.Backend.State.Spi[[uint32]0x1042] | Should -BeTrue
    }

    It 'deshacer todo va en orden inverso' {
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 1
        $before = Get-MachineSnapshot $m
        $t1 = @{ Id = 'q1'; Title = 'Q1'; Category = 'Prueba'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 2 }) }
        $t2 = @{ Id = 'q2'; Title = 'Q2'; Category = 'Prueba'; Reboot = 'Reinicio'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\B'; Name = 'y'; Value = 3 }) }
        [void](Invoke-JuicerTweak $t1)
        [void](Invoke-JuicerTweak $t2)
        $r = @(Undo-JuicerAll)
        @($r | ForEach-Object { $_.Id }) | Should -Be @('q2', 'q1')
        $r[0].Reboot | Should -Be 'Reinicio'
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'un diario dañado se denuncia, no se pisa' {
        [IO.File]::WriteAllText((Get-JuicerJournalPath), '{ esto no es json')
        { Read-JuicerJournal } | Should -Throw '*dañado*'
        Remove-Item -LiteralPath (Get-JuicerJournalPath)
    }
}

Describe 'Ajustes con powercfg y bcdedit' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
    }

    It 'crea su plan una vez, lo activa y lo borra al deshacer' {
        $before = Get-MachineSnapshot $m
        $t = Find-JuicerTweak 'energia.plan'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        $m.Fake.Active | Should -Be '5f1c7a4e-3b2d-4e8a-9c61-7d0b2a9e4f13'
        @($m.Backend.State.Calls | Where-Object { $_ -like 'powercfg.exe /setacvalueindex*' }).Count | Should -Be 5
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'energia.plan').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'sin «Máximo rendimiento» parte de «Alto rendimiento»' {
        $m.Fake.Plans.Remove('8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')
        [void]$m.Fake.Plans.Add('e9a42b02-d5df-448d-aa00-03f14749eb61')
        (Invoke-JuicerTweak (Find-JuicerTweak 'energia.plan')).Outcome | Should -Be 'Aplicado'
    }

    It 'inicio rápido: hibernación reducida y vuelta al estado original' {
        # On a laptop it is the full one, so that it can also hibernate (Programas.Tests.ps1).
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $false }
        $before = Get-MachineSnapshot $m
        $t = Find-JuicerTweak 'energia.inicio'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        $m.Fake.Hibernate | Should -BeTrue
        $m.Fake.HibernateType | Should -Be 'reduced'
        (Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled').Value | Should -Be 1
        [void](Undo-JuicerTweak 'energia.inicio')
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'quita useplatformclock y lo devuelve al deshacer' {
        $m.Fake.Bcd['useplatformclock'] = 'Sí'
        $t = Find-JuicerTweak 'reparar.reloj'
        (Get-JuicerTweakState $t).State | Should -Be 'Parcial' -Because 'es uno de los cuatro valores que quita'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        $m.Fake.Bcd.ContainsKey('useplatformclock') | Should -BeFalse
        [void](Undo-JuicerTweak 'reparar.reloj')
        $m.Fake.Bcd['useplatformclock'] | Should -Be 'yes'
    }

    It 'hipervisor: off, y al deshacer vuelve a no estar configurado' {
        $before = Get-MachineSnapshot $m
        $t = Find-JuicerTweak 'seguridad.hipervisor'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        $m.Fake.Bcd['hypervisorlaunchtype'] | Should -Be 'off'
        [void](Undo-JuicerTweak 'seguridad.hipervisor')
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'hipervisor: respeta un «Auto» explícito' {
        $m.Fake.Bcd['hypervisorlaunchtype'] = 'Auto'
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'seguridad.hipervisor'))
        [void](Undo-JuicerTweak 'seguridad.hipervisor')
        $m.Fake.Bcd['hypervisorlaunchtype'] | Should -Be 'auto'
    }
}

Describe 'Programas de inicio' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        Write-JuicerReg 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' 'Discord' 'String' '"C:\Discord\Update.exe" --processStart Discord.exe'
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'Ya apagado' 'String' 'C:\x.exe'
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' 'Ya apagado' 'Binary' ([byte[]](3, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8))
    }

    It 'lee el estado igual que el Administrador de tareas' {
        # Only the registry entries the test wrote: on Windows the real startup
        # folders and scheduled tasks are listed too.
        $items = @(Get-JuicerStartupItems -NoTasks | Where-Object { $_.Kind -eq 'Registro' })
        $items.Count | Should -Be 2
        ($items | Where-Object { $_.Name -eq 'Discord' }).Enabled | Should -BeTrue
        ($items | Where-Object { $_.Name -eq 'Ya apagado' }).Enabled | Should -BeFalse
    }

    It 'desactivar y volver a activar no deja nada en el diario' {
        $before = Get-MachineSnapshot $m
        $d = @(Get-JuicerStartupItems -NoTasks) | Where-Object { $_.Name -eq 'Discord' }
        (Set-JuicerStartupItem $d $false).Outcome | Should -Be 'Aplicado'
        $d = @(Get-JuicerStartupItems -NoTasks) | Where-Object { $_.Name -eq 'Discord' }
        $d.Enabled | Should -BeFalse
        (Set-JuicerStartupItem $d $true).Outcome | Should -Be 'Deshecho'
        (Read-JuicerJournal).Count | Should -Be 0
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'activar algo que ya estaba apagado se puede deshacer' {
        $before = Get-MachineSnapshot $m
        $x = @(Get-JuicerStartupItems -NoTasks) | Where-Object { $_.Name -eq 'Ya apagado' }
        (Set-JuicerStartupItem $x $true).Outcome | Should -Be 'Aplicado'
        (@(Get-JuicerStartupItems -NoTasks) | Where-Object { $_.Name -eq 'Ya apagado' }).Enabled | Should -BeTrue
        [void](Undo-JuicerTweak "inicio-on:$($x.Id)")
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'clasifica las entradas conocidas, y no se confunde de programa' -ForEach @(
        @{ N = 'Steam'; C = '"C:\Program Files (x86)\Steam\steam.exe" -silent'; V = 'Prescindible' }
        @{ N = 'EpicGamesLauncher'; C = 'C:\Epic\EpicGamesLauncher.exe -silent'; V = 'Prescindible' }
        @{ N = 'MicrosoftEdgeAutoLaunch_0123'; C = 'msedge.exe --no-startup-window'; V = 'Prescindible' }
        @{ N = 'Discord'; C = 'Update.exe --processStart Discord.exe'; V = 'Opcional' }
        @{ N = 'TeamSpeak 3 Client'; C = 'ts3client_win64.exe'; V = $null }
        @{ N = 'com.squirrel.Teams.Teams'; C = 'Update.exe --processStart Teams.exe'; V = 'Opcional' }
        @{ N = 'SecurityHealth'; C = '%windir%\system32\SecurityHealthSystray.exe'; V = 'Necesario' }
        @{ N = 'RtkAudUService'; C = 'RtkAudUService64.exe -background'; V = 'Necesario' }
        @{ N = 'Mi programa'; C = 'C:\x\mio.exe'; V = $null }
    ) {
        $got = Get-JuicerStartupVerdict $N $C
        if ($null -eq $V) { $got | Should -BeNullOrEmpty } else { $got.Verdict | Should -Be $V; $got.Why | Should -Not -BeNullOrEmpty }
    }

    It 'el diagnóstico cuenta los prescindibles' {
        Write-JuicerReg 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run' 'Steam' 'String' '"C:\Steam\steam.exe" -silent'
        $items = @(Get-JuicerStartupReview | Where-Object { $_.Kind -eq 'Registro' })
        ($items | Where-Object { $_.Name -eq 'Steam' }).Verdict | Should -Be 'Prescindible'
        ($items | Where-Object { $_.Name -eq 'Discord' }).Verdict | Should -Be 'Opcional'
    }

    It 'el formato binario es el del Administrador de tareas' {
        $off = New-JuicerApprovedBytes $false
        $off.Count | Should -Be 12
        $off[0] | Should -Be 3
        [BitConverter]::ToInt64($off, 4) | Should -BeGreaterThan 0
        (New-JuicerApprovedBytes $true)[0] | Should -Be 2
        Test-JuicerApprovedEnabled @{ Kind = 'Binary'; Value = [byte[]](7, 0) } | Should -BeFalse
        Test-JuicerApprovedEnabled @{ Kind = 'Binary'; Value = [byte[]](6, 0) } | Should -BeTrue
        Test-JuicerApprovedEnabled $null | Should -BeTrue
    }
}

Describe 'Juegos' {
    It 'lee las bibliotecas de libraryfolders.vdf' {
        $vdf = @'
"libraryfolders"
{
    "0"
    {
        "path"      "C:\\Program Files (x86)\\Steam"
        "label"     ""
    }
    "1"
    {
        "path"      "D:\\SteamLibrary"
        "apps"      { "570" "123" }
    }
}
'@
        ConvertFrom-JuicerSteamLibraries $vdf | Should -Be @('C:\Program Files (x86)\Steam', 'D:\SteamLibrary')
    }

    It 'los ajustes por juego son reversibles' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $before = Get-MachineSnapshot $m
        $exe = 'D:\SteamLibrary\steamapps\common\Juego\juego.exe'
        foreach ($t in (New-JuicerGpuTweak $exe), (New-JuicerPriorityTweak $exe), (New-JuicerDefenderTweak 'D:\SteamLibrary\steamapps' 'Steam')) {
            (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        }
        @(Get-JuicerConfiguredGames).Count | Should -Be 3
        # Above normal (6), not high (3): high can freeze the whole PC.
        (Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\juego.exe\PerfOptions' 'CpuPriorityClass').Value | Should -Be 6
        [void](Undo-JuicerAll)
        Get-MachineSnapshot $m | Should -Be $before
    }
}

Describe 'Diagnóstico (partes puras)' {
    It 'saca el canal de cualquier nombre de ranura' {
        Get-JuicerMemoryChannel 'ChannelA-DIMM0 BANK 0' | Should -Be 'A'
        Get-JuicerMemoryChannel 'DIMM_B2' | Should -Be 'B'
        Get-JuicerMemoryChannel 'P0 CHANNEL A' | Should -Be 'A'
        Get-JuicerMemoryChannel 'Controller1-ChannelB-DIMM1' | Should -Be 'B'
        Get-JuicerMemoryChannel 'BANK 0' | Should -BeNullOrEmpty
    }

    It 'detecta canal simple, mismo canal y XMP apagado' {
        $one = @([pscustomobject]@{ Capacity = 16GB; Speed = 3200; ConfiguredClockSpeed = 2133; SMBIOSMemoryType = 26; DeviceLocator = 'DIMM_A2'; BankLabel = '' })
        $f = Get-JuicerRamFindings $one $false
        @($f | Where-Object { $_.Severity -eq 'Alto' -and $_.Title -like '*canal simple*' }).Count | Should -Be 1
        @($f | Where-Object { $_.Title -like '*velocidad estándar*' }).Count | Should -Be 1

        $same = @(
            [pscustomobject]@{ Capacity = 8GB; Speed = 6000; ConfiguredClockSpeed = 6000; SMBIOSMemoryType = 34; DeviceLocator = 'DIMM_A1'; BankLabel = '' }
            [pscustomobject]@{ Capacity = 8GB; Speed = 6000; ConfiguredClockSpeed = 6000; SMBIOSMemoryType = 34; DeviceLocator = 'DIMM_A2'; BankLabel = '' }
        )
        $f = Get-JuicerRamFindings $same $false
        @($f | Where-Object { $_.Title -like '*mismo canal (A)*' }).Count | Should -Be 1
        @($f | Where-Object { $_.Title -like '*velocidad estándar*' }).Count | Should -Be 0

        $good = @(
            [pscustomobject]@{ Capacity = 16GB; Speed = 4800; ConfiguredClockSpeed = 6000; SMBIOSMemoryType = 34; DeviceLocator = 'DIMM_A2'; BankLabel = '' }
            [pscustomobject]@{ Capacity = 16GB; Speed = 4800; ConfiguredClockSpeed = 6000; SMBIOSMemoryType = 34; DeviceLocator = 'DIMM_B2'; BankLabel = '' }
        )
        @(Get-JuicerRamFindings $good $false | Where-Object { $_.Severity -ne 'Info' }).Count | Should -Be 0
    }

    It 'no pide XMP en portátiles' {
        $lap = @(
            [pscustomobject]@{ Capacity = 8GB; Speed = 3200; ConfiguredClockSpeed = 2666; SMBIOSMemoryType = 26; DeviceLocator = 'ChannelA-DIMM0'; BankLabel = '' }
            [pscustomobject]@{ Capacity = 8GB; Speed = 3200; ConfiguredClockSpeed = 2666; SMBIOSMemoryType = 26; DeviceLocator = 'ChannelB-DIMM0'; BankLabel = '' }
        )
        @(Get-JuicerRamFindings $lap $true | Where-Object { $_.Title -like '*velocidad estándar*' }).Count | Should -Be 0
    }

    It 'compara la frecuencia de cada pantalla con su máximo' {
        $f = @(Get-JuicerDisplayFindings @(
                [pscustomobject]@{ Monitor = 'LG'; Width = 2560; Height = 1440; Hz = 60; MaxHz = 165 }
                [pscustomobject]@{ Monitor = ''; Width = 1920; Height = 1080; Hz = 59; MaxHz = 60 }
            ))
        $f[0].Severity | Should -Be 'Alto'
        $f[0].Title | Should -BeLike '*60 Hz*165 Hz*'
        $f[1].Severity | Should -Be 'Ok'
    }

    It 'entiende la salida de nvidia-smi' {
        $on = "FB Memory Usage`n    Total : 12282 MiB`n    Used : 1 MiB`nBAR1 Memory Usage`n    Total : 16384 MiB"
        $off = "FB Memory Usage`n    Total : 8192 MiB`nBAR1 Memory Usage`n    Total : 256 MiB"
        (ConvertFrom-JuicerNvidiaSmi $on).Rebar | Should -BeTrue
        (ConvertFrom-JuicerNvidiaSmi $off).Rebar | Should -BeFalse
        ConvertFrom-JuicerNvidiaSmi 'nada' | Should -BeNullOrEmpty
    }
}

Describe 'Consola' {
    It 'interpreta listas y rangos de números' {
        Get-JuicerNumbers '1, 3 5-7 99' 10 | Should -Be @(1, 3, 5, 6, 7)
        @(Get-JuicerNumbers 'abc' 10).Count | Should -Be 0
    }

    It 'las listas de números ignoran lo enorme y recortan los rangos' {
        @(Get-JuicerNumbers '99999999999' 10).Count | Should -Be 0
        @(Get-JuicerNumbers '99999999999999999999999' 10).Count | Should -Be 0
        Get-JuicerNumbers '1-2000000000' 5 | Should -Be @(1, 2, 3, 4, 5)
        Get-JuicerNumbers '5-3' 10 | Should -Be @(3, 4, 5)
        @(Get-JuicerNumbers '0' 10).Count | Should -Be 0
    }

    It 'escribir un texto es atómico y sin BOM' {
        $f = Join-Path (Get-JuicerHome) 'atomico-prueba.txt'
        try {
            Write-JuicerTextAtomic $f 'uno'
            Write-JuicerTextAtomic $f 'dos ñ'
            [IO.File]::ReadAllText($f) | Should -Be 'dos ñ'
            [IO.File]::ReadAllBytes($f)[0] | Should -Not -Be 0xEF
            Test-Path -LiteralPath "$f.tmp" | Should -BeFalse
        } finally {
            Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue
        }
    }

    It 'un frame-pacer.json dañado se aparta en vez de perderse' {
        $p = Get-JuicerPacerPath
        $bad = "$p.dañado"
        Remove-Item -LiteralPath $bad -ErrorAction SilentlyContinue
        try {
            [IO.File]::WriteAllText($p, '{ esto no es json')
            (Read-JuicerPacer).Engine | Should -Be 'Auto'
            Test-Path -LiteralPath $p | Should -BeFalse
            [IO.File]::ReadAllText($bad) | Should -Be '{ esto no es json'
        } finally {
            Remove-Item -LiteralPath $p, $bad -ErrorAction SilentlyContinue
        }
    }

    It 'la línea de órdenes devuelve sólo el código de salida' {
        $m = New-FakeMachine
        $out = @(Start-Juicer -Lista 6>$null)
        $out.Count | Should -Be 1
        $out[0] | Should -Be 0
        $out = @(Start-Juicer -Perfil Rendimiento -Simular -Si 6>$null)
        $out.Count | Should -Be 1
        $out[0] | Should -Be 0
        @(Start-Juicer -Aplicar 'no.existe' -Si 6>$null)[-1] | Should -Be 2
    }

    It 'sin -AceptoRiesgos, el nivel Extremo no se aplica en modo no interactivo' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $code = @(Start-Juicer -Aplicar 'seguridad.hipervisor' -Si -SinPuntoDeRestauracion 6>$null)[-1]
        $code | Should -Be 0
        $m.Fake.Bcd.ContainsKey('hypervisorlaunchtype') | Should -BeFalse
    }
}

Describe 'Motor: correcciones de la revisión' {
    It 'si deshacer a medias falla, lo que sigue cambiado se queda en el diario' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $script:Applied = $false
        # Not in the catalog: undoing its first setting throws, as a driver that stopped answering would.
        $t = @{
            Id = 'prueba.medias'; Title = 'Prueba'; Category = 'Juegos'; Level = 0; Impact = 'Bajo'; Reboot = 'No'; What = 'x'; Gain = 'x'; Cost = 'x'
            Actions = @(
                @{ Type = 'Custom'; Key = 'uno'; Label = 'Uno'; Test = { $script:Applied }; Capture = { @{ On = $script:Applied } }; Apply = { $script:Applied = $true }; Restore = { param($s) $script:Applied = $s.On } }
                @{ Type = 'Custom'; Key = 'dos'; Label = 'Dos'; Test = { $false }; Capture = { @{} }; Apply = { throw 'el segundo falla' }; Restore = { param($s) } }
            )
        }
        $r = Invoke-JuicerTweak $t
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*no se pudo deshacer del todo*'
        $script:Applied | Should -BeTrue
        $e = @(Read-JuicerJournal | Where-Object { $_.Id -eq 'prueba.medias' })
        $e.Count | Should -Be 1
        @($e[0].Actions | ForEach-Object { $_.CustomKey }) | Should -Contain 'uno'
    }

    It 'un ritmo puesto con un motor no se vuelve a poner con otro encima' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $m.Backend.State.FpsEngines = @('nvidia', 'rtss')
        $m.Backend.State.FpsBackend = 'nvidia'
        (Add-JuicerFpsLimit 'cs2.exe' 141).Outcome | Should -Be 'Aplicado'
        # The driver does not answer for a moment; RivaTuner does.
        $m.Backend.State.FpsEngines = @('rtss')
        $m.Backend.State.FpsBackend = 'rtss'
        $r = Set-JuicerPacerFps 'cs2.exe' 120
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*driver de NVIDIA*RivaTuner*quedarían dos*'
        $m.Backend.State.FpsLimits['cs2.exe'] | Should -Be 141
        $c = @((Read-JuicerJournal | Where-Object { $_.Id -eq 'fps:cs2.exe' }).Actions | Where-Object { $_.Type -eq 'FpsLimit' })
        $c.Count | Should -Be 1
        $c[0].Backend | Should -Be 'nvidia'
    }

    It 'deshacer una tarea programada o el DNS de un adaptador que ya no existen no falla para siempre' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $m.Backend.State.Tasks['\Microsoft\Windows\Defrag\|ScheduledDefrag'] = @{ Enabled = $false }
        (Invoke-JuicerTweak (Find-JuicerTweak 'reparar.optimizar')).Outcome | Should -Be 'Aplicado'
        $m.Backend.State.Tasks.Remove('\Microsoft\Windows\Defrag\|ScheduledDefrag')
        (Undo-JuicerTweak 'reparar.optimizar').Outcome | Should -Be 'Deshecho'
        @(Read-JuicerJournal | Where-Object { $_.Id -eq 'reparar.optimizar' }).Count | Should -Be 0

        $guid = '{11111111-AAAA-BBBB-CCCC-000000000009}'
        [void]$m.Backend.State.Adapters.Add(@{ Guid = $guid; Name = 'Wi-Fi USB'; Description = 'USB'; Wireless = $true; LinkSpeed = 300000000 })
        Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid" 'NameServer' 'String' ''
        Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$guid" 'NameServer' 'String' ''
        $t = New-JuicerDnsTweak 'Cloudflare'
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        [void]$m.Backend.State.RemovedAdapters.Add($guid)
        (Undo-JuicerTweak $t.Id).Outcome | Should -Be 'Deshecho'
        @(Read-JuicerJournal | Where-Object { $_.Id -eq $t.Id }).Count | Should -Be 0
    }

    It 'un valor que ahora se escribe de otra manera se ofrece como nuevo, no como deshecho por Windows' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 5
        # Not in the catalog: the same tweak as an earlier version had it, and as this one has it.
        $was = @{ Id = 'prueba.receta'; Title = 'Prueba'; Category = 'Juegos'; Level = 1; Impact = 'Bajo'; Reboot = 'No'; What = 'x'; Gain = 'x'; Cost = 'x'
            Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 1 })
        }
        $now = $was.Clone()
        $now.Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = 'x'; Value = 2; Rev = 2 })
        Mock -ModuleName WinJuicer Resolve-JuicerJournalTweak { $now }.GetNewClosure()
        (Invoke-JuicerTweak $was).Outcome | Should -Be 'Aplicado'
        @(Get-JuicerDrift)[0].Kind | Should -Be 'Ampliado'
        # Unless the action says that the setting is out of place whichever way it was applied.
        $now.Actions[0].Undone = $true
        @(Get-JuicerDrift)[0].Kind | Should -Not -Be 'Ampliado'
        $now.Actions[0].Undone = $false
        (Invoke-JuicerTweak $now).Outcome | Should -Be 'Aplicado'
        @(Get-JuicerDrift).Count | Should -Be 0
        # Applied the new way, a change by somebody else is one more time something undone.
        Write-JuicerReg 'HKCU\Software\A' 'x' 'DWord' 9
        @(Get-JuicerDrift)[0].Kind | Should -Not -Be 'Ampliado'
        (Undo-JuicerTweak 'prueba.receta').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg 'HKCU\Software\A' 'x').Value | Should -Be 5
    }

    It 'separa lo que queda por aplicar de lo que no aplica o no se ha podido leer, con su motivo' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $reg = { param($Id, $Name) @{ Id = $Id; Title = $Id; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\A'; Name = $Name; Value = 1 }) } }
        Write-JuicerReg 'HKCU\Software\A' 'hecho' 'DWord' 1
        $done = & $reg 'prueba.hecho' 'hecho'
        $todo = & $reg 'prueba.falta' 'falta'
        $no = & $reg 'prueba.no' 'no'
        $no.Skip = { 'Sólo en Windows 11.' }
        $bad = @{ Id = 'prueba.mal'; Title = 'prueba.mal'; Actions = { throw 'acceso denegado' } }
        $r = Split-JuicerPending -Tweaks @($bad, $done, $todo, $no)
        @($r.Todo | ForEach-Object { $_.Id }) | Should -Be @('prueba.falta')
        @($r.LeftOut | ForEach-Object { $_.State }) | Should -Be @('Error', 'NoAplica')
        $lines = @(Format-JuicerLeftOut $r.LeftOut)
        $lines.Count | Should -Be 2
        $lines[0] | Should -Be '· prueba.no: no aplica en este equipo. Sólo en Windows 11.'
        $lines[1] | Should -BeLike '· prueba.mal: no se ha podido leer cómo está.*acceso denegado*'
        # Only what is applied: nothing to do and nothing to tell.
        $r = Split-JuicerPending -Tweaks @($done)
        @($r.Todo).Count + @($r.LeftOut).Count | Should -Be 0
        @(Format-JuicerLeftOut $r.LeftOut).Count | Should -Be 0
    }

    It 'lo aplicado que ahora no se puede leer se nombra: no es «sigue en su sitio»' {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo'))
        @(Get-JuicerDriftUnread).Count | Should -Be 0
        $u = @(Get-JuicerDriftUnread -States @{ 'juegos.modo' = @{ State = 'Error'; Reason = 'acceso denegado' } })
        $u.Count | Should -Be 1
        $u[0].Title | Should -Be (Find-JuicerTweak 'juegos.modo').Title
        $u[0].Reason | Should -Be 'acceso denegado'
    }

    It 'la pregunta de «Optimizar» nombra todos los ajustes, sean los que sean' {
        $many = @(1..12 | ForEach-Object { @{ Id = "x.$_"; Title = "Ajuste número $_"; Reboot = 'No' } })
        $text = Format-JuicerApplyConfirm $many
        foreach ($n in 1..12) { $text | Should -BeLike "*· Ajuste número $n`n*" }
        $text | Should -Not -BeLike '*y * más*'
    }

    It '«Deshacer todo» avisa de que las apps vuelven vacías y sólo en esta cuenta' {
        Format-JuicerUndoAllConfirm @(@{ Id = 'app:Microsoft.BingNews'; Title = 'Quitar Noticias'; Reboot = 'No' }) | Should -BeLike '*vacías y sólo en tu cuenta de Windows*'
    }
}

# The person at the screen (Ana, A) and who Win Juicer has the permissions of (Jefe, B). See Set-FakeAccount.
Describe 'Los ajustes de cada cuenta' {
    BeforeAll {
        $script:AccDesktop = 'HKCU\Control Panel\Desktop'
        $null = New-FakeMachine
        # Everything of the first two levels that touches the user, and two of the whole PC.
        $script:AccTweaks = @(Get-JuicerProfile 2 | Where-Object { Test-JuicerUserTweak $_ }) + @('update.entrega', 'privacidad.consumidor' | ForEach-Object { Find-JuicerTweak $_ })
        # The byte of UserPreferencesMask where Windows keeps its animations.
        function Set-AccMask {
            param([bool]$On, [string]$Path = $script:AccDesktop)
            Write-JuicerReg $Path 'UserPreferencesMask' 'Binary' ([byte[]]@(0x9E, 0x3E, 0x07, 0x80, $(if ($On) { 0x12 } else { 0x10 }), 0, 0, 0))
        }
        function Get-AccHive {
            param([string]$Root)
            @($script:AccM.Backend.State['Keys'].Keys | Where-Object { $_ -like "$Root\*" } | Sort-Object)
        }
    }
    BeforeEach {
        $script:AccM = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $AccM.Backend.State.Spi[[uint32]0x1042] = $true
        Write-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed' 'String' '1'
        Set-AccMask $true
        Set-FakeAccount $AccM 'A' 'A'
    }

    It 'sin otra cuenta de por medio, o sin poder saberlo, todo es como siempre' {
        $raton = Find-JuicerTweak 'juegos.raton'
        Set-FakeAccount $AccM 'A' ''
        Get-JuicerUserMismatch | Should -BeNullOrEmpty
        Get-JuicerAccountReason | Should -Be ''
        Get-JuicerSkipReason $raton | Should -BeNullOrEmpty
        (Invoke-JuicerTweak $raton).Outcome | Should -Be 'Aplicado'
        Update-JuicerJournalOwner | Should -Be 0 -Because 'no se sabe de quién es la sesión'
        (Undo-JuicerTweak 'juegos.raton').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed').Value | Should -Be '1'
        # A backend that cannot even answer.
        Mock -ModuleName WinJuicer Get-JuicerBackend { @{ Account = { throw 'sin CIM' }; MySid = { throw 'sin nada' } } }
        (Get-JuicerAccountState).Known | Should -BeFalse
        Get-JuicerAccountReason | Should -Be ''
        Get-JuicerMySid | Should -Be ''
    }

    It 'aplicado por Ana y abierto con los permisos de otro: se ve como está en su cuenta, y lo suyo no se aplica en la otra' {
        foreach ($t in $AccTweaks) { (Invoke-JuicerTweak $t).Outcome | Should -BeIn 'Aplicado', 'YaEstaba', 'NoAplica' -Because $t.Id }
        (Read-JuicerJournal).Count | Should -BeGreaterThan 8
        Set-FakeAccount $AccM 'B' 'A'
        $mm = Get-JuicerUserMismatch
        $mm.Me | Should -Be 'PC\Jefe'
        $mm.Session | Should -Be 'PC\Ana'
        foreach ($t in @($AccTweaks | Where-Object { Get-JuicerJournalEntry (Read-JuicerJournal) $_.Id })) {
            $s = Get-JuicerTweakState $t
            $s.State | Should -Be 'Aplicado' -Because "$($t.Id): $($s.Reason)"
            $s.Undoable | Should -BeTrue
        }
        @(Get-JuicerDrift).Count | Should -Be 0
        # Something of the user that was not applied: it says why, and applying it writes nowhere.
        $new = Find-JuicerTweak 'pref.numlock'
        $s = Get-JuicerTweakState $new
        $s.State | Should -Be 'NoAplica'
        $s.Reason | Should -BeLike '*permisos de otra cuenta (PC\Jefe)*no a la tuya*'
        $hive = Get-AccHive 'hkcu'
        $r = Invoke-JuicerTweak $new
        $r.Outcome | Should -Be 'NoAplica'
        $r.Message | Should -Be $s.Reason
        $left = Split-JuicerPending -Tweaks @($new)
        @(Format-JuicerLeftOut $left.LeftOut)[0] | Should -BeLike '*: no se aplica desde aquí. Es cosa de tu usuario*'
        Get-AccHive 'hkcu' | Should -Be $hive
        # What is of the whole PC goes on as always.
        Get-JuicerSkipReason (Find-JuicerTweak 'update.entrega') | Should -BeNullOrEmpty
    }

    It '«Deshacer todo» desde la otra cuenta devuelve lo de Ana a Ana, y lo que no puede lo dice y lo guarda' {
        $before = Get-MachineSnapshot $AccM
        foreach ($t in $AccTweaks) { [void](Invoke-JuicerTweak $t) }
        # What Windows does when the animations are turned off.
        Set-AccMask $false
        Set-FakeAccount $AccM 'B' 'A'
        $hive = Get-AccHive 'hkcu'
        $r = @(Undo-JuicerAll)
        $bad = @($r | Where-Object { $_.Outcome -ne 'Deshecho' })
        @($bad | ForEach-Object { $_.Id }) | Should -Be @('ui.animaciones')
        $bad[0].Message | Should -BeLike '*cuenta «PC\Ana»*Activado*Efectos de animación*'
        Get-AccHive 'hkcu' | Should -Be $hive -Because 'a la otra cuenta no se le toca nada'
        $left = Read-JuicerJournal
        $left.Count | Should -Be 1
        @($left[0].Actions).Count | Should -Be 1
        Get-JuicerEntryAccount $left[0] | Should -Be 'PC\Ana'

        # Ana turns them on in her Settings: then there is nothing left to undo.
        $AccM.Backend.State.Hives.SpiA[[uint32]0x1042] = $true
        Set-AccMask $true "HKU\$($FakeSids.A)\Control Panel\Desktop"
        (Undo-JuicerTweak 'ui.animaciones').Outcome | Should -Be 'Deshecho'
        (Read-JuicerJournal).Count | Should -Be 0
        Set-FakeAccount $AccM 'A' 'A'
        Get-MachineSnapshot $AccM | Should -Be $before
    }

    It 'en la sesión del otro, sin la de Ana abierta: no se estropea nada y dice cómo hacerlo' {
        $raton = Find-JuicerTweak 'juegos.raton'
        [void](Invoke-JuicerTweak $raton)
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'update.entrega'))
        Set-FakeAccount $AccM 'B' 'B'
        Get-JuicerUserMismatch | Should -BeNullOrEmpty
        # For him it is not applied, and nobody has undone it.
        (Get-JuicerTweakState $raton).State | Should -Be 'Pendiente'
        @(Get-JuicerDrift).Count | Should -Be 0
        $r = Undo-JuicerTweak 'juegos.raton'
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike 'Es de la cuenta «PC\Ana»*sesión abierta*vuelve a deshacerlo.'
        ([regex]::Matches($r.Message, 'Es de la cuenta')).Count | Should -Be 1 -Because 'son tres valores y un solo motivo'
        @((Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.raton').Actions).Count | Should -Be 3
        Read-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed' | Should -BeNullOrEmpty
        (Undo-JuicerTweak 'update.entrega').Outcome | Should -Be 'Deshecho'
    }

    It 'el mismo ajuste en las dos cuentas: cada una recupera lo suyo' {
        $raton = Find-JuicerTweak 'juegos.raton'
        [void](Invoke-JuicerTweak $raton)
        Set-FakeAccount $AccM 'B' 'B'
        Write-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed' 'String' '2'
        (Invoke-JuicerTweak $raton).Outcome | Should -Be 'Aplicado'
        $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.raton'
        @($e.Actions).Count | Should -Be 6
        @($e.Actions | ForEach-Object { $_.Id } | Select-Object -Unique).Count | Should -Be 6
        @(Get-JuicerDrift).Count | Should -Be 0
        Remove-JuicerStaleCaptures $raton | Should -BeNullOrEmpty -Because 'las dos siguen siendo de la receta'
        (Undo-JuicerTweak 'juegos.raton').Outcome | Should -Be 'Error' -Because 'falta la de Ana'
        (Read-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed').Value | Should -Be '2'
        $e = Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.raton'
        @($e.Actions).Count | Should -Be 3
        Set-FakeAccount $AccM 'A' 'A'
        (Get-JuicerTweakState $raton).State | Should -Be 'Aplicado'
        (Undo-JuicerTweak 'juegos.raton').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed').Value | Should -Be '1'
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'un diario de antes, sin la cuenta apuntada, se deshace como siempre' {
        $old = @{ Type = 'Registry'; Id = 'reg|hkcu\control panel\mouse|mousespeed'; Path = 'HKCU\Control Panel\Mouse'; Name = 'MouseSpeed'; Old = @{ Kind = 'String'; Value = '7' }; CreatedKeys = @() }
        Save-JuicerJournal @(@{ Id = 'juegos.raton'; Title = 'Ratón'; Category = 'Juegos'; Reboot = 'Sesion'; AppliedAt = '2026-01-01T00:00:00'; Actions = @($old) })
        Set-FakeAccount $AccM 'B' 'A'
        Get-JuicerEntryAccount (Read-JuicerJournal)[0] | Should -Be ''
        (Undo-JuicerTweak 'juegos.raton').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg 'HKCU\Control Panel\Mouse' 'MouseSpeed').Value | Should -Be '7'
        (Read-JuicerReg "HKU\$($FakeSids.A)\Control Panel\Mouse" 'MouseSpeed').Value | Should -Be '1'
    }

    It 'al abrir en su sesión se apunta de quién es lo de antes, sólo lo que sigue cambiado' {
        $path = 'HKCU\Control Panel\Mouse'
        Write-JuicerReg $path 'MouseThreshold1' 'String' '0'
        $cap = { param($Name, $Was) @{ Type = 'Registry'; Id = "reg|$($path.ToLowerInvariant())|$($Name.ToLowerInvariant())"; Path = $path; Name = $Name; Old = @{ Kind = 'String'; Value = $Was }; CreatedKeys = @() } }
        $pc = @{ Type = 'Registry'; Id = 'reg|hklm\software\x|y'; Path = 'HKLM\SOFTWARE\X'; Name = 'Y'; Old = @{ Kind = 'DWord'; Value = 5 }; CreatedKeys = @() }
        $entry = @{ Id = 'juegos.raton'; Title = 'Ratón'; Category = 'Juegos'; Reboot = 'Sesion'; AppliedAt = '2026-01-01T00:00:00'; Actions = @((& $cap 'MouseThreshold1' '6'), (& $cap 'MouseSpeed' '1'), $pc) }
        Save-JuicerJournal @($entry)
        Set-FakeAccount $AccM 'B' 'A'
        Update-JuicerJournalOwner | Should -Be 0 -Because 'esta cuenta no es la de la sesión'
        Set-FakeAccount $AccM 'A' 'A'
        Update-JuicerJournalOwner | Should -Be 1
        $acts = @((Read-JuicerJournal)[0].Actions)
        $acts[0].Sid | Should -Be $FakeSids.A
        $acts[1].Sid | Should -BeNullOrEmpty -Because 'aquí está como antes: puede ser de otra cuenta'
        $acts[2].Sid | Should -BeNullOrEmpty -Because 'es de todo el PC'
        Update-JuicerJournalOwner | Should -Be 0
    }

    It 'si esa cuenta ya no está en el PC, no se queda para siempre en la lista' {
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'ui.animaciones'))
        Set-FakeAccount $AccM 'B' 'B'
        Remove-JuicerReg "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($FakeSids.A)" 'ProfileImagePath'
        [void](& $AccM.Backend.KeyDelete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($FakeSids.A)")
        (Undo-JuicerTweak 'ui.animaciones').Outcome | Should -Be 'Deshecho'
        (Read-JuicerJournal).Count | Should -Be 0
        $AccM.Backend.State.Spi[[uint32]0x1042] | Should -BeTrue
    }

    It 'las clases de cada usuario están en otro sitio del registro, y también vuelven' {
        $t = @{ Id = 'prueba.clases'; Title = 'Clases'; Category = 'x'; Reboot = 'No'; Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\Classes\CLSID\{x}\Interno'; Name = ''; Kind = 'String'; Value = '' }) }
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        Set-FakeAccount $AccM 'B' 'A'
        Get-JuicerAccountPath 'HKCU\Software\Classes\CLSID\{x}' $FakeSids.A | Should -Be "HKU\$($FakeSids.A)_Classes\CLSID\{x}"
        Get-JuicerAccountPath 'HKCU\Software\ClassesX' $FakeSids.A | Should -Be "HKU\$($FakeSids.A)\Software\ClassesX"
        Get-JuicerAccountPath 'HKLM\SOFTWARE\X' $FakeSids.A | Should -Be 'HKLM\SOFTWARE\X'
        Get-JuicerAccountPath 'HKCU\Software\X' $FakeSids.B | Should -Be 'HKCU\Software\X'
        (Undo-JuicerTweak 'prueba.clases').Outcome | Should -Be 'Deshecho'
        Test-JuicerRegKey "HKU\$($FakeSids.A)_Classes\CLSID" | Should -BeFalse -Because 'las claves creadas se quitan'
    }

    It 'OneDrive de Ana no se instala en la otra cuenta' {
        $e = @{ Id = 'apps.onedrive'; Title = 'OneDrive'; Category = 'Apps'; Reboot = 'No'; AppliedAt = '2026-12-01T00:00:00'; Actions = @(@{ Type = 'Custom'; Id = 'Custom|apps.onedrive|onedrive'; TweakId = 'apps.onedrive'; CustomKey = 'onedrive'; Sid = $FakeSids.A; State = @{ Installed = $true } }) }
        Save-JuicerJournal @($e)
        Set-FakeAccount $AccM 'B' 'A'
        $r = Undo-JuicerTweak 'apps.onedrive'
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*cuenta «PC\Ana»*onedrive.com*'
        Write-JuicerReg "HKU\$($FakeSids.A)\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" 'DisplayName' 'String' 'OneDrive'
        (Undo-JuicerTweak 'apps.onedrive').Outcome | Should -Be 'Deshecho'
    }

    It 'las tareas de la sesión no se crean para la otra cuenta, y sus archivos se buscan en la de Ana' {
        Set-FakeAccount $AccM 'B' 'A'
        { & (Get-Module WinJuicer) { Get-JuicerTaskUser } } | Should -Throw '*permisos de otra cuenta*'
        Get-JuicerPersonalFolder | Should -Be 'C:\Users\Ana\AppData\Local'
        Get-JuicerTuneWatchDir | Should -BeLike 'C:\Users\Ana\AppData\Local*WinJuicer'
        Set-FakeAccount $AccM 'A' 'A'
        Get-JuicerPersonalFolder | Should -Be ([Environment]::GetFolderPath('LocalApplicationData'))
        # The script a task runs says whose folder it is.
        $task = [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = '--headless "C:\W\powershell.exe" -NoProfile -File "C:\Users\Ana\AppData\Local\WinJuicer\audio.ps1"' }) }
        Get-JuicerTaskScript $task 'C:\Users\Jefe\WinJuicer\audio.ps1' | Should -Be 'C:\Users\Ana\AppData\Local\WinJuicer\audio.ps1'
        Get-JuicerTaskScript $task 'C:\Users\Jefe\WinJuicer\otro.ps1' | Should -Be 'C:\Users\Jefe\WinJuicer\otro.ps1'
        Get-JuicerTaskScript $null 'C:\x.ps1' | Should -Be 'C:\x.ps1'
    }

    It 'el diagnóstico se guarda en el escritorio de quien está delante' {
        $desk = Join-Path $TestDrive 'Escritorio de Ana'
        New-Item -ItemType Directory -Path $desk -Force | Out-Null
        Set-FakeAccount $AccM 'B' 'A'
        Write-JuicerReg "HKU\$($FakeSids.A)\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" 'Desktop' 'ExpandString' $desk
        Get-JuicerDesktopFolder | Should -Be $desk
        Set-FakeAccount $AccM 'A' 'A'
        Get-JuicerDesktopFolder | Should -Be ([Environment]::GetFolderPath('Desktop'))
    }

    It 'todo lo que es de un usuario está en la lista de lo que no se aplica en otra cuenta' {
        $custom = & (Get-Module WinJuicer) { $script:UserCustoms }
        $custom | Should -Be @('audiolatencia', 'wifiescaneo', 'onedrive')
        foreach ($t in Get-JuicerCatalog) {
            if ($t.Actions -is [scriptblock]) { continue }
            foreach ($a in @($t.Actions | Where-Object { $_.Type -eq 'Custom' })) {
                $text = "$($a.Test)$($a.Apply)$($a.Restore)"
                if ($text -match 'HKCU') { $custom | Should -Contain $a.Key -Because "$($t.Id) escribe en HKCU" }
            }
        }
        foreach ($k in $custom) { Test-JuicerUserAction @{ Type = 'Custom'; Key = $k } | Should -BeTrue }
        Test-JuicerUserAction @{ Type = 'Custom'; Key = 'plan' } | Should -BeFalse
        Test-JuicerUserAction @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\X' } | Should -BeFalse
    }
}

Describe 'Una acción que Windows puede no dejar hacer' {
    BeforeEach {
        $script:OptM = New-FakeMachine
        foreach ($n in 'diario.json', 'negado.json') { Remove-Item -LiteralPath (Join-Path (Get-JuicerHome) $n) -ErrorAction SilentlyContinue }
        $OptM.Backend.State.Tasks['\X\|Una'] = @{ Enabled = $true }
        $OptM.Backend.State.Tasks['\X\|Otra'] = @{ Enabled = $true }
        $write = $OptM.Backend.TaskWrite
        $OptM.Backend.TaskWrite = { param($Path, $Name, $Enabled) if ($Name -eq 'Otra') { throw 'Acceso denegado' }; & $write $Path $Name $Enabled }.GetNewClosure()
        $script:OptTweak = @{
            Id = 'prueba.opcional'; Title = 'Opcional'; Category = 'x'; Reboot = 'No'
            Actions = @(@{ Type = 'Task'; Path = '\X\'; Name = 'Una'; Enabled = $false }, @{ Type = 'Task'; Path = '\X\'; Name = 'Otra'; Enabled = $false; Optional = $true })
        }
    }

    It 'lo demás se pone, se dice y no se vuelve a pedir hasta que cambie Windows' {
        $r = Invoke-JuicerTweak $OptTweak
        $r.Outcome | Should -Be 'Aplicado' -Because $r.Message
        $r.Message | Should -BeLike 'Windows no ha dejado cambiar:*Otra*Lo demás sí se ha puesto.'
        @($r.Changes).Count | Should -Be 1
        $OptM.Backend.State.Tasks['\X\|Una'].Enabled | Should -BeFalse
        @((Read-JuicerJournal)[0].Actions).Count | Should -Be 1
        (Get-JuicerTweakState $OptTweak).State | Should -Be 'Aplicado'
        (Invoke-JuicerTweak $OptTweak).Outcome | Should -Be 'YaEstaba'
        Write-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber' 'String' '26999'
        (Get-JuicerTweakState $OptTweak).State | Should -Be 'Parcial'
        (Undo-JuicerTweak 'prueba.opcional').Outcome | Should -Be 'Deshecho'
        $OptM.Backend.State.Tasks['\X\|Una'].Enabled | Should -BeTrue
    }

    It 'si era lo único que faltaba, no se dice que se ha aplicado' {
        $OptM.Backend.State.Tasks['\X\|Una'].Enabled = $false
        $r = Invoke-JuicerTweak $OptTweak
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike 'Windows no ha dejado cambiar:*'
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'sin Optional, el fallo lo deshace todo como siempre' {
        $OptTweak.Actions[1].Remove('Optional')
        (Invoke-JuicerTweak $OptTweak).Outcome | Should -Be 'Error'
        $OptM.Backend.State.Tasks['\X\|Una'].Enabled | Should -BeTrue
        (Read-JuicerJournal).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path (Get-JuicerHome) 'negado.json') | Should -BeFalse
    }
}

Describe 'Lo que espera a que se reinicie desde otro día' {
    BeforeAll {
        $script:RbBoot = [datetime]'2026-12-20T08:00:00'
        function New-RbEntry {
            param([string]$Id, [string]$At, [string]$Last, [string]$Reboot = 'Reinicio')
            $e = @{ Id = $Id; Title = "Título de $Id"; Reboot = $Reboot; AppliedAt = $At; Actions = @() }
            if ($Last) { $e.LastAppliedAt = $Last }
            $e
        }
        $script:RbOn = @{ 'juegos.hags' = @{ State = 'Aplicado'; Inverse = $null } }
    }

    It '<name>' -TestCases @(
        @{ name = 'aplicado antes de arrancar: ya está'; at = '2026-12-19T10:00:00'; last = ''; reboot = 'Reinicio'; n = 0 }
        @{ name = 'aplicado después: espera'; at = '2026-12-20T10:00:00'; last = ''; reboot = 'Reinicio'; n = 1 }
        @{ name = 'vuelto a aplicar después: espera'; at = '2026-12-01T10:00:00'; last = '2026-12-20T10:00:00'; reboot = 'Reinicio'; n = 1 }
        @{ name = 'los de volver a entrar no se saben'; at = '2026-12-20T10:00:00'; last = ''; reboot = 'Sesion'; n = 0 }
        @{ name = 'los que no necesitan nada, tampoco'; at = '2026-12-20T10:00:00'; last = ''; reboot = 'No'; n = 0 }
        @{ name = 'sin fecha no se inventa'; at = ''; last = ''; reboot = 'Reinicio'; n = 0 }
    ) {
        (Get-JuicerRebootWaiting -Journal @(New-RbEntry 'juegos.hags' $at $last $reboot) -Boot $RbBoot -States $RbOn).Count | Should -Be $n
    }

    It 'sin saber cuándo arrancó, si Windows ya lo quitó o si no es del catálogo, nada' {
        $e = @(New-RbEntry 'juegos.hags' '2026-12-20T10:00:00')
        (Get-JuicerRebootWaiting -Journal $e -Boot $null -States $RbOn).Count | Should -Be 0
        (Get-JuicerRebootWaiting -Journal $e -Boot $RbBoot -States @{ 'juegos.hags' = @{ State = 'Pendiente' } }).Count | Should -Be 0
        (Get-JuicerRebootWaiting -Journal $e -Boot $RbBoot).Count | Should -Be 0
        (Get-JuicerRebootWaiting -Journal @(New-RbEntry 'app:x' '2026-12-20T10:00:00') -Boot $RbBoot -States @{ 'app:x' = @{ State = 'Aplicado' } }).Count | Should -Be 0
        (Get-JuicerRebootWaiting -Journal @() -Boot $RbBoot).Count | Should -Be 0
    }

    It 'el lado «no» de una preferencia mira su propio estado, con el nombre de siempre' {
        $t = @(Get-JuicerCatalog | Where-Object { $_.Off })[0]
        $e = New-RbEntry "$($t.Id)!" '2026-12-20T10:00:00'
        $e.Title = "$($t.Title): no"
        $r = Get-JuicerRebootWaiting -Journal @($e) -Boot $RbBoot -States @{ $t.Id = @{ State = 'Pendiente'; Inverse = 'Aplicado' } }
        $r[$t.Id].Id | Should -Be "$($t.Id)!"
        $r[$t.Id].Kind | Should -Be 'Reinicio'
        $r[$t.Id].Undone | Should -BeFalse
        $r[$t.Id].Title | Should -Be $t.Title
    }
}

Describe 'Lo que tarda la primera lectura' {
    It 'queda en el registro, con los ajustes más lentos, y sólo si se pide' {
        $null = New-FakeMachine
        $log = Join-Path (Get-JuicerHome) 'registro.log'
        Complete-JuicerReadTiming -HardwareSec 1 -TweaksSec 1
        if (Test-Path -LiteralPath $log) { Read-JuicerText $log | Should -Not -BeLike '*Lectura inicial*' }
        Start-JuicerReadTiming
        foreach ($id in 'juegos.modo', 'juegos.raton') { [void](Get-JuicerTweakState (Find-JuicerTweak $id)) }
        Complete-JuicerReadTiming -HardwareSec 2 -TweaksSec 3
        Read-JuicerText $log | Should -BeLike '*Lectura inicial: hardware 2?0 s, ajustes 3?0 s. Los más lentos: *juegos.*'
    }
}

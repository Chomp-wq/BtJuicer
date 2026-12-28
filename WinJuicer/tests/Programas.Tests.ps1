BeforeDiscovery {
    $script:NotWindows = [Environment]::OSVersion.Platform -ne 'Win32NT'
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    Initialize-JuicerTest

    $script:AppModel = 'HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel'

    # A Store app with its startup switch. -Gone: only the switch, as an uninstalled app leaves it.
    function Add-FakeStoreApp {
        param([string]$Family, [string]$TaskName, [int]$State, [string]$Shown = '', [switch]$Gone)
        Write-JuicerReg "$AppModel\SystemAppData\$Family\$TaskName" 'State' 'DWord' $State
        if ($Gone) { return }
        $cut = $Family.LastIndexOf('_')
        Write-JuicerReg "$AppModel\Repository\Packages\$($Family.Substring(0, $cut))_1.2.3.0_x64__$($Family.Substring($cut + 1))" 'DisplayName' 'String' $Shown
    }

    function New-DatedFile {
        param([string]$Path, [int]$Size, $Created, $Written)
        [IO.File]::WriteAllBytes($Path, (New-Object byte[] $Size))
        $item = Get-Item -LiteralPath $Path
        if ($Created) { $item.CreationTime = $Created }
        if ($Written) { $item.LastWriteTime = $Written }
    }

    # Hibernation on, with the full or the reduced file.
    function Enable-FakeHibernation {
        param([hashtable]$Machine, [switch]$Reduced)
        Write-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' 'DWord' 1
        $Machine.Fake.Hibernate = $true
        if ($Reduced) {
            $Machine.Fake.HibernateType = 'reduced'
            $Machine.Backend.State.Hiberfile.Size = [int64]($Machine.Backend.State.Hiberfile.Ram * 0.2)
        }
    }
}

Describe 'Apps que Microsoft ya no ofrece' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
    }

    It 'cada app de la lista se puede reinstalar o dice que está retirada, y las retiradas no van en el lote' {
        foreach ($a in (Get-JuicerDebloatApps)) {
            ([string]$a.StoreId + [string]$a.Retired) | Should -Not -BeNullOrEmpty -Because $a.Name
            $m.Backend.State.Appx[$a.Name] = @{ Installed = $true; Provisioned = $false }
        }
        $state = @(Get-JuicerDebloatState @{ Cpu = @{}; GamePass = $false })
        $state.Count | Should -Be @(Get-JuicerDebloatApps).Count
        @($state | Where-Object { $_.Retired -and $_.Recommended }).Count | Should -Be 0
        @($state | Where-Object { $_.Recommended }).Count | Should -BeGreaterThan 5
        foreach ($n in 'Microsoft.549981C3F5F10', 'Microsoft.Getstarted', 'Microsoft.Microsoft3DViewer', 'Microsoft.Print3D', 'Microsoft.OneConnect') {
            ($state | Where-Object { $_.Name -eq $n }).Recommended | Should -BeFalse -Because $n
        }
    }

    It 'Print 3D y Planes móviles llevan su identificador de verdad' {
        (Find-JuicerDebloatApp 'Microsoft.Print3D').StoreId | Should -Be '9PBPCH085S3S'
        (Find-JuicerDebloatApp 'Microsoft.OneConnect').StoreId | Should -Be '9NBLGGH5PNB1'
    }

    It 'si la Tienda ya no la tiene, deshacer lo dice claro y la app se puede sacar de la lista' {
        $m.Backend.State.Appx['Microsoft.Print3D'] = @{ Installed = $true; Provisioned = $false }
        [void]$m.Backend.State.StoreGone.Add('9PBPCH085S3S')
        (Invoke-JuicerTweak (New-JuicerAppxTweak (Find-JuicerDebloatApp 'Microsoft.Print3D'))).Outcome | Should -Be 'Aplicado'
        $undo = Undo-JuicerTweak 'app:Microsoft.Print3D'
        $undo.Outcome | Should -Be 'Error'
        $undo.Message | Should -BeLike '*La Tienda ya no ofrece «Print 3D»*no se puede reinstalar*'
        @(Get-JuicerRemovedApps).Count | Should -Be 1
        Test-JuicerAppGone 'app:Microsoft.Print3D' | Should -BeTrue

        $before = @($m.Backend.State.Calls).Count
        $r = Clear-JuicerRemovedApp 'app:Microsoft.Print3D'
        $r.Outcome | Should -Be 'Aplicado'
        $r.Title | Should -BeLike '*Print 3D*'
        $r.Message | Should -BeLike '*sigue quitada*'
        @($m.Backend.State.Calls).Count | Should -Be $before
        $m.Backend.State.Appx.ContainsKey('Microsoft.Print3D') | Should -BeFalse
        @(Get-JuicerRemovedApps).Count | Should -Be 0
        (Clear-JuicerRemovedApp 'app:Microsoft.Print3D').Outcome | Should -Be 'NadaQueDeshacer'
    }

    It 'sacar de la lista sólo vale para apps: un cambio de Windows no se puede olvidar' {
        (Invoke-JuicerTweak (Find-JuicerTweak 'juegos.modo')).Outcome | Should -BeIn 'Aplicado', 'YaEstaba'
        $count = (Read-JuicerJournal).Count
        { Clear-JuicerRemovedApp 'juegos.modo' } | Should -Throw '*no es una app quitada*'
        (Read-JuicerJournal).Count | Should -Be $count
        Test-JuicerAppGone 'juegos.modo' | Should -BeFalse
        Test-JuicerAppGone 'app:Microsoft.BingNews' | Should -BeFalse
    }

    It 'el código de winget para «no existe» da ese mensaje, y no un volcado de winget' -Skip:$NotWindows {
        [IO.File]::WriteAllText((Join-Path $TestDrive 'winget.exe'), '')
        Mock -ModuleName WinJuicer Invoke-WinNative { [pscustomobject]@{ Code = -1978335212; Output = 'No package found matching input criteria.' } }
        $oldPath = $env:PATH
        try {
            $env:PATH = "$TestDrive;$oldPath"
            { & (Get-Module WinJuicer) { Add-WinAppx 'Microsoft.Print3D' '9PBPCH085S3S' } } | Should -Throw '*La Tienda ya no ofrece «Print 3D»*'
        } finally {
            $env:PATH = $oldPath
        }
    }

    It 'los nombres y las clases son los de ahora' {
        $dev = Find-JuicerDebloatApp 'Microsoft.Windows.DevHome'
        $dev.Title | Should -Be 'Configuración avanzada de Windows (antes Dev Home)'
        $dev.Class | Should -Be 'Opcional'
        $dev.What | Should -BeLike '*Configuración > Sistema > Avanzado*'
        $office = Find-JuicerDebloatApp 'Microsoft.MicrosoftOfficeHub'
        $office.Title | Should -Be 'Microsoft 365 Copilot (antes Office)'
        $office.Class | Should -Be 'Seguro'
        $office.What | Should -BeLike '*No es Word ni Excel instalados*'
        $start = Find-JuicerDebloatApp 'Microsoft.StartExperiencesApp'
        $start.Class | Should -Be 'Opcional'
        $start.What | Should -BeLike '*Widgets*'
        # In Windows 11 it is not just a chat: it is not in the one-click batch any more.
        $getHelp = Find-JuicerDebloatApp 'Microsoft.GetHelp'
        $getHelp.Class | Should -Be 'Opcional'
        $getHelp.What | Should -BeLike '*solucionadores de problemas*'
        (Find-JuicerDebloatApp 'Microsoft.ZuneVideo').What | Should -BeLike '*compraste películas*déjala*'
        (Find-JuicerDebloatApp 'Microsoft.XboxGamingOverlay').What | Should -BeLike '*ms-gamingoverlay*'
    }
}

Describe 'Quitar una app: lo que se pierde se dice antes' {
    It 'el coste de cada una: se borra lo que guarda dentro, y vuelve vacía y sólo en esta cuenta' {
        foreach ($a in (Get-JuicerDebloatApps)) {
            $cost = (New-JuicerAppxTweak $a).Cost
            $cost | Should -BeLike '*se borra lo que guarda dentro*' -Because $a.Name
            if (-not $a.Retired) { $cost | Should -BeLike '*la reinstala vacía*sólo en tu cuenta*' -Because $a.Name }
        }
    }

    It 'Notas rápidas lo dice con sus palabras, en la lista y en el cambio' {
        $fake = New-FakeMachine
        $fake.Backend.State.Appx['Microsoft.MicrosoftStickyNotes'] = @{ Installed = $true; Provisioned = $false }
        $notes = @(Get-JuicerDebloatState @{ Cpu = @{}; GamePass = $false })
        $notes.Count | Should -Be 1
        $notes[0].What | Should -BeLike 'Notas adhesivas*iniciado sesión*tus notas se pierden para siempre.'
        (New-JuicerAppxTweak (Find-JuicerDebloatApp 'Microsoft.MicrosoftStickyNotes')).What | Should -Be $notes[0].What
        # The ones with nothing more to say keep their text as it is.
        (New-JuicerAppxTweak (Find-JuicerDebloatApp 'Microsoft.Todos')).What | Should -Be (Find-JuicerDebloatApp 'Microsoft.Todos').What
    }

    It 'la frase de la pregunta: por nombre o por su identificador del diario, y nada si no hay apps de la lista' {
        Get-JuicerAppRemovalWarning @('app:Microsoft.Todos') | Should -Be 'Se borra también lo que guarda dentro. Deshacer la reinstala vacía, y sólo en tu cuenta.'
        Get-JuicerAppRemovalWarning @('Microsoft.Todos', 'app:Microsoft.BingNews') | Should -Be 'Se borra también lo que cada una guarda dentro. Deshacer las reinstala vacías, y sólo en tu cuenta.'
        Get-JuicerAppRemovalWarning @('Microsoft.Todos', 'Microsoft.MicrosoftStickyNotes') | Should -BeLike '*lo que cada una guarda dentro*tus notas se pierden para siempre.'
        Get-JuicerAppRemovalWarning @('apps.onedrive', 'red.dns') | Should -Be ''
        Get-JuicerAppRemovalWarning @() | Should -Be ''
    }

    It 'OneDrive: los archivos que están sólo en la nube dejan de verse' {
        $what = (New-JuicerOneDriveTweak).What
        $what | Should -BeLike '*sólo en la nube*dejan de verse*descárgalos antes*'
        $what | Should -Not -BeLike '*se quedan en el disco y en la nube*'
    }
}

Describe 'La copia de la red lleva el DNS puesto a mano' {
    BeforeEach {
        $net = New-FakeMachine
        $nic = '{11111111-AAAA-BBBB-CCCC-000000000002}'
        [void]$net.Backend.State.Adapters.Add(@{ Guid = $nic; Name = 'Conexión 2'; Description = 'Intel'; Wireless = $true; LinkSpeed = 866000000 })
        Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$nic" 'EnableDHCP' 'DWord' 1
        Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$nic" 'NameServer' 'String' '192.168.1.1,8.8.8.8'
        Write-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$nic" 'NameServer' 'String' '2001:db8::1'
        $net.Backend.State.Run = { [pscustomobject]@{ Code = 0; Output = "pushd interface ipv4`npopd" } }
    }
    AfterEach { Get-ChildItem -LiteralPath (Get-JuicerHome) -Filter 'red-antes-*.txt' | Remove-Item }

    It 'detrás de lo que da netsh, que no lo incluye, y con sus mismos bytes' {
        $copy = Save-JuicerNetworkCopy -Now ([datetime]'2026-03-04T05:06:07')
        $copy.Ok | Should -BeTrue
        $want = @(
            'pushd interface ipv4'
            'popd'
            'interface ipv4 set dnsservers name="Conexión 2" source=static address=192.168.1.1 validate=no'
            'interface ipv4 add dnsservers name="Conexión 2" address=8.8.8.8 index=2 validate=no'
            'interface ipv6 set dnsservers name="Conexión 2" source=static address=2001:db8::1 validate=no'
            ''
        ) -join "`r`n"
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($copy.Path)) | Should -Be ([Convert]::ToBase64String([Console]::OutputEncoding.GetBytes($want)))
    }

    It 'el de la protección no: lo vuelve a poner ella' {
        [void](Enable-JuicerShield)
        $copy = Save-JuicerNetworkCopy -Now ([datetime]'2026-03-04T05:06:07')
        $copy.Ok | Should -BeTrue
        [IO.File]::ReadAllText($copy.Path) | Should -Not -BeLike '*dnsservers*'
    }

    It 'un adaptador sin DNS a mano no lleva ninguna línea' {
        @(Get-JuicerDnsCopyLines @(@{ Adapter = 'Ethernet'; Ip = @('10.0.0.5'); Gateway = @(); Dns = @() })).Count | Should -Be 0
        @(Get-JuicerDnsCopyLines @()).Count | Should -Be 0
    }
}

Describe 'La protección no promete de más' {
    It 'en los dos niveles: nada de «igual de rápido», ni de cerrar Edge del todo' {
        foreach ($level in 1, 2) {
            $text = @(Get-JuicerShieldExplanation $level) -join "`n"
            $text | Should -Not -BeLike '*igual de rápido*' -Because "nivel $level"
            $text | Should -BeLike '*primera visita a cada web*' -Because "nivel $level"
            # The rule stays; only its words change.
            $rules = @(Get-JuicerShieldPolicies $level | Where-Object { $_.Name -eq 'BackgroundModeEnabled' })
            $rules.Count | Should -Be 3 -Because "nivel $level"
            @($rules | Where-Object { $_.Value -ne 0 -or $_.Label -like '*del todo*' }).Count | Should -Be 0 -Because "nivel $level"
        }
    }
}

Describe 'Los DNS dicen lo que hacen' {
    It 'Cloudflare no borra tu IP en 24 horas, y AdGuard no quita los anuncios de YouTube' {
        $dns = Get-JuicerDnsProviders
        $dns.Cloudflare.What | Should -Not -BeLike '*24 horas*'
        $dns.AdGuard.What | Should -BeLike '*muchos anuncios*YouTube, no*'
    }
}

Describe 'Instalar con winget' {
    It 'la lista no llama «más reciente» a nada, y dice que .NET 8 ya no recibe parches' {
        foreach ($a in (Get-JuicerWingetApps)) { "$($a.Name) $($a.What)" | Should -Not -BeLike '*más reciente*' -Because $a.Id }
        $net8 = Get-JuicerWingetApps | Where-Object { $_.Id -eq 'Microsoft.DotNet.DesktopRuntime.8' }
        $net8.What | Should -BeLike '*sólo si un programa lo pide*'
    }

    It 'no promete de más: NVCleanstall, OpenRGB, UniGetUI y actualizar todo' {
        $nv = Get-JuicerWingetApps | Where-Object { $_.Id -eq 'TechPowerUp.NVCleanstall' }
        $nv.What | Should -BeLike '*con antitrampas*firma del driver*'
        (Get-JuicerAppSuggestions @{ Gpus = @(@{ Vendor = 'NVIDIA'; Discrete = $true }); Modules = @() })['TechPowerUp.NVCleanstall'] | Should -Not -BeLike '*telemetría*'
        (Get-JuicerWingetApps | Where-Object { $_.Id -eq 'OpenRGB.OpenRGB' }).What | Should -Not -BeLike '*todas las marcas*'
        (Get-JuicerWingetApps | Where-Object { $_.Id -eq 'Devolutions.UniGetUI' }).What | Should -Not -BeLike '*todo lo instalado*'
        New-JuicerWingetScript 'upgrade' | Should -Not -BeLike '*todo lo que winget conoce*'
    }

    It 'los archivos de juegos antiguos van aparte, por el nombre del error, y no se sugieren nunca' {
        $old = @(Get-JuicerWingetApps | Where-Object { $_.Category -like 'Juegos antiguos*' })
        $old.Count | Should -Be 7
        foreach ($a in $old) {
            $a.What | Should -Match '«[^»]*\.dll»' -Because $a.Id
            $a.What | Should -BeLike '*No da rendimiento*' -Because $a.Id
        }
        ($old | Where-Object { $_.Id -eq 'Microsoft.DirectX' }).What | Should -BeLike '*desinstalas*se quedan*'
        # The 32 bit one is what those games need: always the first of the pair.
        $ids = @($old | ForEach-Object { $_.Id })
        foreach ($y in '2010', '2012', '2013') {
            [array]::IndexOf($ids, "Microsoft.VCRedist.$y.x86") | Should -BeGreaterOrEqual 0
            [array]::IndexOf($ids, "Microsoft.VCRedist.$y.x86") | Should -BeLessThan ([array]::IndexOf($ids, "Microsoft.VCRedist.$y.x64"))
        }
        $hw = @{ Gpus = @(@{ Vendor = 'NVIDIA'; Discrete = $true }); SystemDisk = @{ Media = 'SSD' }; Modules = @(1, 2); Laptop = $false }
        foreach ($k in (Get-JuicerAppSuggestions $hw).Keys) { $ids | Should -Not -Contain $k }
    }

    It 'sólo las que lo necesitan llevan carpeta o tipo de instalador, y sólo al instalar' {
        $text = New-JuicerWingetScript 'install' @('Valve.Steam', 'Blizzard.BattleNet', 'Microsoft.DirectX')
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $text | Should -BeLike "*'Blizzard.BattleNet'*= @('--location'*'Battle.net'*"
        $text | Should -BeLike "*'Microsoft.DirectX'*= @('--installer-type', 'exe')*"
        $text | Should -BeLike '*Si pide algo, contesta en esta ventana.*'
        New-JuicerWingetScript 'install' @('Valve.Steam') | Should -Not -BeLike '*--location*'
        foreach ($action in 'uninstall', 'upgrade') { New-JuicerWingetScript $action @('Blizzard.BattleNet') | Should -Not -BeLike '*--location*' }
    }

    It 'lo que recibe winget: cada app con lo suyo' -Skip:$NotWindows {
        $text = New-JuicerWingetScript 'install' @('Valve.Steam', 'Blizzard.BattleNet', 'Microsoft.DirectX')
        # Without the lines that need a window of their own.
        $body = (($text -split "`n") | Where-Object { $_ -notlike '*WindowTitle*' -and $_ -notlike 'Read-Host*' }) -join "`n"
        $got = @(& {
                # A function wins over the program: this is all that «winget» does here.
                function winget.exe { @($args | ForEach-Object { $_ }) -join ' ' }
                & ([scriptblock]::Create($body))
            })
        $got.Count | Should -Be 3
        $got[0] | Should -Be 'install --id Valve.Steam -e --source winget --accept-package-agreements --accept-source-agreements'
        $got[1] | Should -BeLike 'install --id Blizzard.BattleNet * --location *\Battle.net'
        $got[2] | Should -BeLike 'install --id Microsoft.DirectX * --installer-type exe'
    }
}

Describe 'Limpieza: lo que acaba de llegar no se toca' {
    BeforeEach {
        $folder = Join-Path $TestDrive ('limpia-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $folder | Out-Null
        $longAgo = (Get-Date).AddDays(-400)
    }

    It 'un archivo recién descomprimido, con su fecha de hace un año, se queda; la vista previa y la limpieza cuentan lo mismo' -Skip:$NotWindows {
        New-DatedFile (Join-Path $folder 'instalador.msi') 1000 $null $longAgo
        New-DatedFile (Join-Path $folder 'resto.tmp') 300 $longAgo $longAgo
        $preview = Measure-JuicerFolder -Path $folder -OlderThanHours 24
        $preview.Bytes | Should -Be 300
        $preview.Files | Should -Be 1
        $preview.Skipped | Should -Be 1
        $done = Clear-JuicerFolder -Path $folder -OlderThanHours 24
        $done.Freed | Should -Be $preview.Bytes
        $done.Skipped | Should -Be 1
        Test-Path -LiteralPath (Join-Path $folder 'instalador.msi') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $folder 'resto.tmp') | Should -BeFalse
    }

    It 'una carpeta vacía recién creada se queda, y las de un árbol viejo se van en la misma pasada' -Skip:$NotWindows {
        New-Item -ItemType Directory -Path (Join-Path $folder 'nueva'), (Join-Path $folder 'vieja\dentro') | Out-Null
        New-DatedFile (Join-Path $folder 'vieja\dentro\f.tmp') 10 $longAgo $longAgo
        # The inner one first: that is the order that leaves both with the old date.
        foreach ($d in 'vieja\dentro', 'vieja') {
            $item = Get-Item -LiteralPath (Join-Path $folder $d)
            $item.CreationTime = $longAgo
            $item.LastWriteTime = $longAgo
        }
        (Clear-JuicerFolder -Path $folder -OlderThanHours 24).Freed | Should -Be 10
        Test-Path -LiteralPath (Join-Path $folder 'nueva') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $folder 'vieja') | Should -BeFalse
    }

    It 'con 0 horas no hay límite de edad: se va todo, también lo que tiene la fecha adelantada' {
        New-Item -ItemType Directory -Path (Join-Path $folder 'recien') | Out-Null
        New-DatedFile (Join-Path $folder 'ahora.tmp') 20 $null $null
        New-DatedFile (Join-Path $folder 'futuro.tmp') 30 $null (Get-Date).AddDays(2)
        (Measure-JuicerFolder -Path $folder -OlderThanHours 0).Bytes | Should -Be 50
        $done = Clear-JuicerFolder -Path $folder -OlderThanHours 0
        $done.Freed | Should -Be 50
        $done.Skipped | Should -Be 0
        @(Get-ChildItem -LiteralPath $folder -Force).Count | Should -Be 0
    }
}

Describe 'Limpieza: lo que se dice antes de borrar' {
    It 'las 24 horas son de los temporales, y los informes de fallos se nombran' {
        $only = @(@{ Name = 'Vacía'; Path = (Join-Path $TestDrive 'no-existe'); Hours = 0 })
        $last = (Format-JuicerCleanupPreview (Get-JuicerCleanupPreview -Targets $only -RebootPending $false -DeliveryCache $false))[-1]
        $last | Should -BeLike 'Total: *De los temporales no se toca lo de las últimas 24 horas*caché de shaders*'
        # The reports have no such margin: that is why the text no longer says it of everything.
        @(Get-JuicerCleanupTargets | Where-Object { $_.Name -like 'Temporales*' -and $_.Hours -ne 24 }).Count | Should -Be 0
        @(Get-JuicerCleanupTargets | Where-Object { $_.Name -notlike 'Temporales*' -and $_.Hours -ne 0 }).Count | Should -Be 0
        Get-JuicerCleanupWarning | Should -BeLike 'No se puede deshacer*informes de programas que se cerraron*'
    }

    It 'restablecer Windows Update avisa de que su historial empieza de cero' {
        Get-JuicerUpdateResetWarning | Should -BeLike '*historial de actualizaciones empieza de cero*'
    }
}

Describe 'Inicio: apps de la Tienda' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
    }

    It 'salen con su estado: encendidas las que Windows arranca (2 y 4)' {
        foreach ($s in 0..4) { Add-FakeStoreApp "Prueba.Estado${s}_8wekyb3d8bbwe" 'Arranque' $s "Estado $s" }
        $items = @(Get-JuicerStartupItems -NoTasks -Store | Where-Object { $_.Kind -eq 'Tienda' } | Sort-Object { $_.Name })
        ($items | ForEach-Object { $_.Name }) -join ',' | Should -Be 'Estado 0,Estado 1,Estado 2,Estado 3,Estado 4'
        ($items | ForEach-Object { [int]$_.Enabled }) -join ',' | Should -Be '0,0,1,0,1'
        @($items | Where-Object { -not $_.ReadOnly }).Count | Should -Be 0
        $items[2].Id | Should -Be 'tienda:Prueba.Estado2_8wekyb3d8bbwe\Arranque'
    }

    It 'ni las que ya no están instaladas, ni las claves que no son de arranque' {
        Add-FakeStoreApp 'Prueba.Quitada_8wekyb3d8bbwe' 'Arranque' 2 -Gone
        Add-FakeStoreApp 'Prueba.Puesta_8wekyb3d8bbwe' 'Arranque' 2 'ms-resource:AppName'
        Write-JuicerReg "$AppModel\SystemAppData\Prueba.Puesta_8wekyb3d8bbwe\Schemas" 'PackageFullName' 'String' 'x'
        Write-JuicerReg "$AppModel\SystemAppData\Prueba.Puesta_8wekyb3d8bbwe\Raro" 'State' 'DWord' 77
        $items = @(Get-JuicerStoreStartupItems)
        $items.Count | Should -Be 1
        # Its name is a reference Windows would have to look up: the package's, then.
        $items[0].Name | Should -Be 'Prueba.Puesta'
    }

    It 'el recuento de Antes y después sigue sin ellas, y con ellas no se repite nada' {
        Add-FakeStoreApp 'MSTeams_8wekyb3d8bbwe' 'TeamsTfwStartupTask' 2
        @(Get-JuicerStartupItems -NoTasks | Where-Object { $_.Kind -eq 'Tienda' }).Count | Should -Be 0
        @(Get-JuicerStartupItems -NoTasks -Store | Where-Object { $_.Kind -eq 'Tienda' }).Count | Should -Be 1
    }

    It 'si una app tiene dos, se distinguen' {
        Add-FakeStoreApp 'Prueba.Doble_8wekyb3d8bbwe' 'Uno' 2 'Doble'
        Add-FakeStoreApp 'Prueba.Doble_8wekyb3d8bbwe' 'Dos' 1 'Doble'
        (@(Get-JuicerStoreStartupItems | ForEach-Object { $_.Name }) | Sort-Object) -join ',' | Should -Be 'Doble (Dos),Doble (Uno)'
    }

    It 'no se cambian desde aquí: se dice dónde, y no se escribe nada' {
        Add-FakeStoreApp 'MSTeams_8wekyb3d8bbwe' 'TeamsTfwStartupTask' 2
        Add-FakeStoreApp 'Prueba.Directiva_8wekyb3d8bbwe' 'Arranque' 4 'Directiva'
        $before = Get-MachineSnapshot $m
        $items = @(Get-JuicerStoreStartupItems)
        $teams = $items | Where-Object { $_.Command -eq 'MSTeams' }
        foreach ($enable in $true, $false) {
            $r = Set-JuicerStartupItem $teams $enable
            $r.Outcome | Should -Be 'NoAplica'
            $r.Message | Should -BeLike '*Configuración > Aplicaciones > Inicio*'
            { New-JuicerStartupTweak $teams $enable } | Should -Throw '*Configuración > Aplicaciones > Inicio*'
        }
        $policy = $items | Where-Object { $_.Command -eq 'Prueba.Directiva' }
        (Set-JuicerStartupItem $policy $false).Message | Should -BeLike '*directiva*'
        Get-MachineSnapshot $m | Should -Be $before
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'cada una con su veredicto y con el sitio donde se apaga' {
        # Only the Store ones: the tasks and services of whichever PC runs this do not matter here.
        Mock -ModuleName WinJuicer Get-JuicerStartupItems { Get-JuicerStoreStartupItems } -ParameterFilter { $Store }
        Mock -ModuleName WinJuicer Get-JuicerBootDelays { @{ 'msteams.exe' = 9.0; 'msteams' = 9.0 } }
        $expected = @{
            'MSTeams_8wekyb3d8bbwe' = 'Opcional'; '5319275A.WhatsAppDesktop_cv1g1gvanyjgm' = 'Opcional'; 'Microsoft.YourPhone_8wekyb3d8bbwe' = 'Opcional'
            'Microsoft.Copilot_8wekyb3d8bbwe' = 'Prescindible'; 'Microsoft.GamingApp_8wekyb3d8bbwe' = 'Prescindible'; 'SpotifyAB.SpotifyMusic_zpdnekdrzrea0' = 'Prescindible'
        }
        foreach ($f in $expected.Keys) { Add-FakeStoreApp $f 'Arranque' 2 }
        Add-FakeStoreApp 'Prueba.Otra_8wekyb3d8bbwe' 'Arranque' 2 'Otra'
        $items = @(Get-JuicerStartupReview)
        $items.Count | Should -Be 7
        foreach ($f in $expected.Keys) {
            $i = $items | Where-Object { $_.Id -eq "tienda:$f\Arranque" }
            $i.Verdict | Should -Be $expected[$f] -Because $f
            $i.Why | Should -BeLike '?* Se activa y se desactiva en Configuración > Aplicaciones > Inicio.' -Because $f
            # Windows measures programs, not Store packages: a number here would be somebody else's.
            $i.BootDelay | Should -BeNullOrEmpty -Because $f
        }
        ($items | Where-Object { $_.Command -eq 'SpotifyAB.SpotifyMusic' }).Name | Should -Be 'Spotify'
        $other = $items | Where-Object { $_.Name -eq 'Otra' }
        $other.Verdict | Should -BeNullOrEmpty
        $other.Why | Should -Be 'Se activa y se desactiva en Configuración > Aplicaciones > Inicio.'
    }

    It 'el diagnóstico dice que éstas se apagan en Configuración, y sólo si hay alguna' {
        Mock -ModuleName WinJuicer Get-JuicerLastBoot { $null }
        Mock -ModuleName WinJuicer Get-JuicerBootDelays { @{} }
        Mock -ModuleName WinJuicer Get-JuicerStartupItems {
            @{ Id = 'usuario:Programa'; Name = 'Programa'; Kind = 'Registro'; Command = 'C:\Programa\programa.exe'; Enabled = $true }
            Get-JuicerStoreStartupItems
        } -ParameterFilter { $Store }
        $f = @(Get-JuicerBootAudit)
        $f.Count | Should -Be 1
        $f[0].Detail | Should -Be 'Desactiva en Programas de inicio los que no necesites nada más encender.'
        Add-FakeStoreApp 'Microsoft.Copilot_8wekyb3d8bbwe' 'Arranque' 2
        $f = @(Get-JuicerBootAudit)
        $f[0].Severity | Should -Be 'Bajo'
        $f[0].Detail | Should -BeLike '1 son prescindibles: *Configuración > Aplicaciones > Inicio.'
    }
}

Describe 'Inicio: veredictos por el programa' {
    It '<Name>: <Verdict>' -ForEach @(
        @{ Name = 'EADM'; Command = '"C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EALauncher.exe" -silent'; Verdict = 'Prescindible' }
        @{ Name = 'Lanzador'; Command = '"C:\Program Files\Electronic Arts\EA Desktop\EA Desktop\EALauncher.exe" -silent'; Verdict = 'Prescindible' }
        @{ Name = 'Navegador'; Command = '"C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe" --no-startup-window /prefetch:5'; Verdict = 'Prescindible' }
        # Opened on purpose, with a window; and a tool that only lives under that folder.
        @{ Name = 'Navegador visible'; Command = '"C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe"'; Verdict = $null }
        @{ Name = 'Mi herramienta'; Command = 'C:\Program Files\Electronic Arts\mio.exe'; Verdict = $null }
    ) {
        (Get-JuicerStartupVerdict $Name $Command).Verdict | Should -Be $Verdict
    }

    It 'Skype está cerrado: lo mismo que dice la lista de apps' {
        (Get-JuicerStartupVerdict 'Skype' '"C:\Program Files\Skype\Skype.exe"').Why | Should -BeLike '*cerró Skype*'
    }

    It 'la cifra es el retraso que midió Windows, nunca lo que tardó en total' {
        (ConvertFrom-JuicerBootEvent 101 @{ Name = 'a.exe'; TotalTime = '20000'; DegradationTime = '3500' }).Seconds | Should -Be 3.5
        ConvertFrom-JuicerBootEvent 101 @{ Name = 'a.exe'; TotalTime = '20000' } | Should -BeNullOrEmpty
        ConvertFrom-JuicerBootEvent 101 @{ Name = 'a.exe'; TotalTime = '20000'; DegradationTime = '0' } | Should -BeNullOrEmpty
    }
}

Describe 'Archivo de hibernación completo o reducido' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        Mock -ModuleName WinJuicer Test-JuicerLaptop { $true }
        $m.Fake.Query['HIBERNATEIDLE'] = "  Current AC Power Setting Index: 0x00000000`n  Current DC Power Setting Index: 0x00000000"
    }

    It 'con el reducido, «Hibernar tras 3 horas» está pendiente aunque Windows ya tenga el tiempo puesto' {
        Enable-FakeHibernation $m -Reduced
        $m.Fake.Query['HIBERNATEIDLE'] = "  Current AC Power Setting Index: 0x00000000`n  Current DC Power Setting Index: 0x00001c20"
        (Get-JuicerTweakState (Find-JuicerTweak 'energia.hibernar')).State | Should -Be 'Parcial'
        (Invoke-JuicerTweak (Find-JuicerTweak 'energia.hibernar')).Outcome | Should -Be 'Aplicado'
        $m.Fake.HibernateType | Should -Be 'full'
        $m.Fake.Dc.Count | Should -Be 0
        (Undo-JuicerTweak 'energia.hibernar').Outcome | Should -Be 'Deshecho'
        $m.Fake.HibernateType | Should -Be 'reduced'
        (Get-JuicerHiberfileRatio) | Should -BeLessThan 0.3
    }

    It 'con el completo sólo cambia el tiempo' {
        Enable-FakeHibernation $m
        $r = Invoke-JuicerTweak (Find-JuicerTweak 'energia.hibernar')
        $r.Outcome | Should -Be 'Aplicado'
        $r.Changes.Count | Should -Be 1
        [void](Undo-JuicerTweak 'energia.hibernar')
        @($m.Backend.State.Calls | Where-Object { $_ -like 'powercfg.exe /hibernate*' }).Count | Should -Be 0
    }

    It 'sin sitio en el disco no cambia nada, y dice cuánto falta' {
        Enable-FakeHibernation $m -Reduced
        $m.Backend.State.Hiberfile.Free = [int64]1000000000
        $r = Invoke-JuicerTweak (Find-JuicerTweak 'energia.hibernar')
        $r.Outcome | Should -Be 'Error'
        $r.Message | Should -BeLike '*No hay sitio en el disco de Windows*'
        $m.Fake.HibernateType | Should -Be 'reduced'
        $m.Fake.Dc.Count | Should -Be 0
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'si no se puede leer el tamaño, no se da por hecho, y deshacer no lo reduce' {
        Enable-FakeHibernation $m
        $m.Backend.State.Hiberfile = $null
        Get-JuicerHiberfileRatio | Should -BeNullOrEmpty
        $m.Fake.Query['HIBERNATEIDLE'] = "  Current AC Power Setting Index: 0x00000000`n  Current DC Power Setting Index: 0x00001c20"
        (Get-JuicerTweakState (Find-JuicerTweak 'energia.hibernar')).State | Should -Be 'Parcial'
        [void](Invoke-JuicerTweak (Find-JuicerTweak 'energia.hibernar'))
        [void](Undo-JuicerTweak 'energia.hibernar')
        $m.Fake.HibernateType | Should -Be 'full'
        # Unknown is not «reduced» for the diagnosis either.
        (Get-JuicerHibernateState).Reduced | Should -BeFalse
    }

    It 'en un portátil, «Inicio rápido» deja el completo: después «Hibernar tras 3 horas» funciona de verdad' {
        $m.Fake.HibernateType = 'reduced'
        $m.Backend.State.Hiberfile.Size = [int64]0
        (Invoke-JuicerTweak (Find-JuicerTweak 'energia.inicio')).Outcome | Should -Be 'Aplicado'
        $m.Fake.HibernateType | Should -Be 'full'
        (Invoke-JuicerTweak (Find-JuicerTweak 'energia.hibernar')).Outcome | Should -Be 'Aplicado'
        (Get-JuicerTweakState (Find-JuicerTweak 'energia.hibernar')).State | Should -Be 'Aplicado'
        Get-JuicerHiberfileRatio | Should -BeGreaterThan 0.3
    }

    It 'el diagnóstico no dice «disponible» con el reducido' {
        Enable-FakeHibernation $m -Reduced
        $h = Get-JuicerHibernateState
        $h.Hibernate | Should -BeTrue
        $h.Reduced | Should -BeTrue
        $f = @(Get-JuicerSleepFindings @{ Available = @('S3'); S3 = $true; S0 = $false } $h)[0]
        $f.Detail | Should -BeLike '*Hibernación: sólo para el inicio rápido (archivo reducido)*'
        $f.Detail | Should -Not -BeLike '*Hibernación: disponible*'
    }

    It 'el tamaño se lee sin abrir el archivo, o no se lee, pero nunca falla' {
        $m.Backend.ContainsKey('Hiberfile') | Should -BeTrue
        (New-JuicerWindowsBackend).ContainsKey('Hiberfile') | Should -BeTrue
        $real = & (Get-Module WinJuicer) { Get-WinHiberfile }
        if ($null -ne $real) {
            $real.Size | Should -BeGreaterThan 0
            $real.Ram | Should -BeGreaterThan 0
            $real.Free | Should -BeGreaterOrEqual 0
        }
    }
}

Describe 'Navegadores en segundo plano' {
    BeforeEach {
        $m = New-FakeMachine
        Remove-Item -LiteralPath (Get-JuicerJournalPath) -ErrorAction SilentlyContinue
        $edge = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'
        $chrome = 'HKLM\SOFTWARE\Policies\Google\Chrome'
        $paths = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths'
        Write-JuicerReg "$paths\msedge.exe" '' 'String' 'C:\Edge\msedge.exe'
    }

    It 'deshacer lo de Edge con la protección puesta no le quita su directiva' {
        (Invoke-JuicerTweak (Find-JuicerTweak 'fondo.edge')).Outcome | Should -Be 'Aplicado'
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        (Undo-JuicerTweak 'fondo.edge').Outcome | Should -Be 'Deshecho'
        (Read-JuicerReg $edge 'BackgroundModeEnabled').Value | Should -Be 0
        # The rest is not the protection's: it goes back.
        Read-JuicerReg $edge 'StartupBoostEnabled' | Should -BeNullOrEmpty
        (Read-JuicerJournal).Count | Should -Be 0
    }

    It 'sin protección, todo queda como estaba, también un valor que ya hubiera' {
        Mock -ModuleName WinJuicer Test-JuicerShield { $false }
        $empty = Get-MachineSnapshot $m
        (Invoke-JuicerTweak (Find-JuicerTweak 'fondo.edge')).Outcome | Should -Be 'Aplicado'
        [void](Undo-JuicerTweak 'fondo.edge')
        Get-MachineSnapshot $m | Should -Be $empty
        Write-JuicerReg $edge 'BackgroundModeEnabled' 'DWord' 1
        (Invoke-JuicerTweak (Find-JuicerTweak 'fondo.edge')).Outcome | Should -Be 'Aplicado'
        (Read-JuicerReg $edge 'BackgroundModeEnabled').Value | Should -Be 0
        [void](Undo-JuicerTweak 'fondo.edge')
        (Read-JuicerReg $edge 'BackgroundModeEnabled').Value | Should -Be 1
    }

    It 'Chrome y Brave: a la carta, sólo si hay alguno, y se deshace entero' {
        Mock -ModuleName WinJuicer Test-JuicerShield { $false }
        $t = Find-JuicerTweak 'fondo.chrome'
        $t.Level | Should -Be 0
        $t.Cost | Should -BeLike '*lo administra tu organización*'
        (Get-JuicerTweakState $t).State | Should -Be 'NoAplica'
        # Chrome installed only for this user.
        Write-JuicerReg 'HKCU\Software\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' '' 'String' 'C:\Users\yo\AppData\Local\Google\Chrome\Application\chrome.exe'
        $before = Get-MachineSnapshot $m
        (Invoke-JuicerTweak $t).Outcome | Should -Be 'Aplicado'
        (Read-JuicerReg $chrome 'BackgroundModeEnabled').Value | Should -Be 0
        (Get-JuicerTweakState $t).State | Should -Be 'Aplicado'
        # Brave installed later is not something Windows undid.
        Write-JuicerReg "$paths\brave.exe" '' 'String' 'C:\Brave\brave.exe'
        @(Get-JuicerDrift).Count | Should -Be 0
        Remove-JuicerReg "$paths\brave.exe" ''
        [void](& $m.Backend.KeyDelete "$paths\brave.exe")
        (Undo-JuicerTweak 'fondo.chrome').Outcome | Should -Be 'Deshecho'
        Get-MachineSnapshot $m | Should -Be $before
    }

    It 'con la protección puesta no aplica: ya lo hace ella' {
        Write-JuicerReg "$paths\chrome.exe" '' 'String' 'C:\Chrome\chrome.exe'
        Mock -ModuleName WinJuicer Test-JuicerShield { $true }
        $r = Invoke-JuicerTweak (Find-JuicerTweak 'fondo.chrome')
        $r.Outcome | Should -Be 'NoAplica'
        $r.Message | Should -BeLike '*protección contra contenido adulto*'
        Read-JuicerReg $chrome 'BackgroundModeEnabled' | Should -BeNullOrEmpty
    }
}

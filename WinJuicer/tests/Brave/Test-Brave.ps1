# The protection, tried in a real Brave on a throwaway Windows (CI): adult
# sites must load before it is on, so the test can tell, and must not after;
# searching from Brave must still work, through Brave Search's forced
# SafeSearch, and Brave must have taken every rule. Turns the protection on
# for good: never run it on a PC you keep.
#
# Nothing is published while this is not green, so what is not Win Juicer's
# fault is told apart: no internet or an installer that does not come down is
# tried again and then ends with code 3; what the protection does wrong, with
# 1. Only the network is tried again: a site that opened once when it had to
# be blocked is a failure, whatever the next try says. And what only the
# runner's DNS can answer for (a name that gets no answer) is a warning.
#
# In this order, since it only goes up: balanced, a site blocked for good, and,
# last of all, strict.

param(
    [switch]$IKnowThisIsPermanent,
    # Cero: turned on with this version. Publicada: turned on with the version
    # people have, the published one, and then this one opened with Brave open
    # on a search, as whoever updates Win Juicer does.
    [ValidateSet('Cero', 'Publicada')][string]$Desde = 'Cero'
)
$ErrorActionPreference = 'Stop'
if (-not $IKnowThisIsPermanent -and $env:WINJUICER_PRUEBAS_REALES -ne '1') {
    throw 'Activa la protección para siempre: sólo en una máquina desechable (WINJUICER_PRUEBAS_REALES=1).'
}

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $root 'tests/Navegadores/Reglas.ps1')
$brave = @(
    "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe"
    "${env:ProgramFiles(x86)}\BraveSoftware\Brave-Browser\Application\brave.exe"
    "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\Application\brave.exe"
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
if (-not $brave) { throw 'Brave no está instalado.' }

function Stop-ForRunner([string]$Why) {
    Write-Host "::error::Problema del runner, no de Win Juicer: $Why Vuelve a lanzar el trabajo."
    exit 3
}
Write-Host "Brave: $brave ($((Get-Item $brave).VersionInfo.ProductVersion))"

$work = Join-Path $env:RUNNER_TEMP 'brave-check'
New-Item -ItemType Directory -Force -Path $work | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'check.mjs') -Destination $work -Force
Push-Location $work
try {
    '{ "type": "module" }' | Set-Content -LiteralPath 'package.json' -Encoding ascii
    for ($i = 1; ; $i++) {
        & npm install --no-save --no-audit --no-fund playwright-core@1.48.2 | Out-Host
        if ($LASTEXITCODE -eq 0) { break }
        if ($i -ge 3) { Stop-ForRunner 'npm no pudo instalar playwright-core.' }
        Start-Sleep -Seconds 20
    }

    function Invoke-Check([string]$Phase) {
        $json = & node check.mjs $brave $Phase
        if ($LASTEXITCODE -ne 0) { throw "La prueba de Brave falló ($Phase)." }
        $r = $json | ConvertFrom-Json
        foreach ($k in 'control', 'xvideos', 'pornhub', 'braveSearch', 'braveAdult') {
            $x = $r.$k
            Write-Host ('  {0,-8} {1,-12} {2}' -f $Phase, $k, $(if ($x.loaded) { "cargó: «$($x.title)» $($x.url)" } else { "no cargó: $($x.error) $($x.url) $($x.text)" }))
        }
        $a = $r.braveAdult
        if ($a.loaded) { Write-Host ('  {0,-8} {1,-12} captcha: {2}; enlaces: {3}; a webs para adultos: {4}' -f $Phase, 'braveAdult', $a.captcha, $a.links, (@($a.adult) -join ', ')) }
        $r
    }
    # Loaded means the real site, not a block page or an error page.
    function Test-Adult($x) { $x.loaded -and ($x.title -match 'xvideos|pornhub|porn') }

    # What Windows has for each adapter, and what Win Juicer noted: without it, «falta el DNS» cannot be understood from the log.
    function Show-AdapterDns([string]$When) {
        Write-Host "--- DNS de cada adaptador: $When ---"
        foreach ($a in @(Get-NetAdapter -ErrorAction SilentlyContinue)) {
            $bound = @(Get-NetAdapterBinding -Name $a.Name -ErrorAction SilentlyContinue | Where-Object { $_.ComponentID -in 'ms_tcpip', 'ms_tcpip6' -and $_.Enabled } | ForEach-Object { $_.ComponentID }) -join ' y '
            Write-Host "  $($a.Name) [$($a.InterfaceDescription)] $($a.Status), físico $($a.HardwareInterface), enlaces: $bound; $($a.InterfaceGuid)"
            foreach ($stack in 'Tcpip', 'Tcpip6') {
                $r = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$stack\Parameters\Interfaces\$($a.InterfaceGuid)" -ErrorAction SilentlyContinue
                Write-Host "    ${stack}: NameServer «$($r.NameServer)», ProfileNameServer «$($r.ProfileNameServer)», DhcpNameServer «$($r.DhcpNameServer)»"
            }
            $use = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses }) -join ', '
            Write-Host "    Windows usa: $use"
        }
        $log = Join-Path $env:ProgramData 'WinJuicer\registro.log'
        if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Encoding UTF8 -Tail 200 | Where-Object { $_ -like '*Protecci*' } | Select-Object -Last 25 | ForEach-Object { Write-Host "    $_" } }
    }

    function Show-BraveDns([string]$When) {
        foreach ($n in 'search.brave.com', 'forcesafe.search.brave.com', 'safe.search.brave.com') {
            foreach ($srv in @('', '185.228.168.10', '185.228.168.168')) {
                $p = @{ Name = $n; Type = 'A'; DnsOnly = $true; ErrorAction = 'Stop' }
                if ($srv) { $p.Server = $srv }
                $r = try { @(Resolve-DnsName @p | ForEach-Object { if ($_.Type -eq 'A') { [string]$_.IPAddress } elseif ($_.Type -eq 'CNAME') { "CNAME $($_.NameHost)" } }) -join ', ' } catch { "ERROR $($_.Exception.Message)" }
                Write-Host ('  {0,-8} {1,-28} vía {2,-16} {3}' -f $When, $n, $(if ($srv) { $srv } else { 'Windows' }), $r)
            }
        }
    }
    # The addresses of a name, asked again: one lost question must not be the end of it. Empty without an answer.
    function Get-Address([string]$Name, [string[]]$Servers = @(''), [int]$Tries = 3) {
        for ($try = 1; $try -le $Tries; $try++) {
            foreach ($srv in $Servers) {
                $p = @{ Name = $Name; Type = 'A'; DnsOnly = $true; QuickTimeout = $true; ErrorAction = 'Stop' }
                if ($srv) { $p.Server = $srv }
                try {
                    $ips = @(Resolve-DnsName @p | Where-Object { $_.Type -eq 'A' } | ForEach-Object { [string]$_.IPAddress } | Sort-Object -Unique)
                    if ($ips.Count -gt 0) { return $ips }
                } catch {
                    Write-Host "  ($Name vía $(if ($srv) { $srv } else { 'Windows' }), intento ${try}: $($_.Exception.Message))"
                }
            }
        }
    }
    Write-Host '--- DNS de Brave Search antes ---'
    Show-BraveDns 'antes'

    Write-Host 'Antes de activar la protección:'
    for ($i = 1; ; $i++) {
        $before = Invoke-Check 'antes'
        $baseline = @('xvideos', 'pornhub' | Where-Object { Test-Adult $before.$_ })
        if ($before.control.loaded -and $baseline.Count -gt 0) { break }
        if ($i -ge 3) {
            if (-not $before.control.loaded) { Stop-ForRunner 'sin internet, la prueba no diría nada.' }
            Stop-ForRunner 'ninguna web para adultos carga antes de activar la protección, y la prueba no podría ver la diferencia.'
        }
        Start-Sleep -Seconds 30
    }

    $fail = @()
    $hosts = "$env:SystemRoot\System32\drivers\etc\hosts"
    if ($Desde -eq 'Publicada') {
        # The version people have: the release «irm …/winjuicer.ps1 | iex» downloads.
        $old = Join-Path $env:RUNNER_TEMP 'publicada'
        for ($i = 1; ; $i++) {
            try {
                Invoke-WebRequest -Uri "https://github.com/$env:GITHUB_REPOSITORY/releases/download/winjuicer/WinJuicer.zip" -OutFile "$old.zip" -UseBasicParsing
                break
            } catch {
                if ($i -ge 3) { Stop-ForRunner "la versión publicada no se pudo descargar ($_)." }
                Start-Sleep -Seconds 20
            }
        }
        Expand-Archive -LiteralPath "$old.zip" -DestinationPath $old -Force
        Write-Host "Activando la protección con la versión publicada, $(Get-Content -LiteralPath (Join-Path $old 'version.txt')) (equilibrada):"
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $old 'WinJuicer.ps1') -ProteccionAdultos Activar -NivelProteccion Equilibrado -Si | Out-Host
        if ($LASTEXITCODE -ne 0) {
            # That is the published version failing, not this one, and stopping here would keep it
            # published for ever. This version turning it on is what «Cero» checks, and it does stop.
            Write-Host "::warning::La versión publicada no pudo activar la protección ($LASTEXITCODE): no hay nada que actualizar desde ella. Lo que hace esta versión lo comprueba «cero»."
            exit 0
        }
        Get-Content -LiteralPath $hosts | Select-String 'search\.brave\.com' | ForEach-Object { Write-Host "  hosts: $_" }
        # Its task between two rounds, as it almost always is on a PC.
        $task = 'Win Juicer - Protección contra contenido adulto'
        for ($i = 0; $i -lt 60 -and (Get-ScheduledTask -TaskName $task).State -eq 'Running'; $i++) { Start-Sleep -Seconds 2 }
        $since = Get-Date
        Write-Host 'Con Brave abierto en una búsqueda, se abre esta versión, como al actualizar Win Juicer:'
        $json = & node check.mjs $brave actualizar (Join-Path $root 'WinJuicer.ps1')
        if ($LASTEXITCODE -ne 0) { throw 'La prueba de Brave falló (actualizar).' }
        $up = $json | ConvertFrom-Json
        foreach ($k in 'antes', 'despues', 'xvideos') {
            $x = $up.$k
            Write-Host ('  {0,-10} {1}' -f $k, $(if ($x.loaded) { "cargó: «$($x.title)» $($x.url)" } else { "no cargó: $($x.error) $($x.url)" }))
        }
        Write-Host "  esta versión se abrió: $($up.abrir); Brave Search, $($up.segundos) s después de abrirla"
        $ua = $up.braveAdult
        if ($ua.loaded) { Write-Host ('  braveAdult captcha: {0}; enlaces: {1}; a webs para adultos: {2}' -f $ua.captcha, $ua.links, (@($ua.adult) -join ', ')) }
        $info = Get-ScheduledTaskInfo -TaskName $task
        Write-Host "  tarea: corrió a las $($info.LastRunTime.ToString('T')), resultado $($info.LastTaskResult)"
        Get-Content -LiteralPath $hosts | Select-String 'search\.brave\.com' | ForEach-Object { Write-Host "  hosts: $_" }
        if ($info.LastRunTime -lt $since) { $fail += 'La tarea de la protección no corrió al abrir esta versión: el arreglo esperaría a su siguiente vuelta.' }
        if (-not ($up.despues.loaded -and $up.despues.url -match 'search\.brave\.com')) { $fail += "Con Brave abierto, Brave Search sigue sin cargar al abrir esta versión ($($up.despues.error))." }
        if ($ua.loaded -and -not $ua.captcha -and @($ua.adult).Count -gt 0) { $fail += "Al actualizar, Brave Search enseña webs para adultos: $(@($ua.adult) -join ', ')." }
        if ($baseline -contains 'xvideos' -and (Test-Adult $up.xvideos)) { $fail += 'Al actualizar, xvideos carga en el Brave abierto.' }
    } else {
        Write-Host 'Activando la protección (equilibrada, la más permisiva):'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -ProteccionAdultos Activar -NivelProteccion Equilibrado -Si | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "WinJuicer.ps1 -ProteccionAdultos Activar devolvió $LASTEXITCODE." }
    }

    Write-Host 'Después:'
    $opened = @()
    for ($i = 1; ; $i++) {
        $after = Invoke-Check 'despues'
        $opened += @($baseline | Where-Object { Test-Adult $after.$_ })
        if (($after.control.loaded -and $after.braveSearch.loaded) -or $i -ge 3) { break }
        Start-Sleep -Seconds 30
    }
    if (-not $after.control.loaded) { $fail += 'example.com ya no carga: la protección corta internet.' }
    foreach ($k in @($opened | Select-Object -Unique)) { $fail += "$k sigue cargando en Brave." }
    # Searching from Brave must work: Brave Search, through its forced SafeSearch.
    Write-Host '--- DNS de Brave Search después ---'
    Show-BraveDns 'despues'
    $safe = @(Get-Address 'forcesafe.search.brave.com' @('', '185.228.168.10', '185.228.168.168'))
    $now = @(Resolve-DnsName search.brave.com -Type A -ErrorAction SilentlyContinue | Where-Object { $_.Type -eq 'A' } | ForEach-Object { [string]$_.IPAddress } | Sort-Object)
    # The addresses this version carries for when nobody answers.
    $shield = Get-Content -LiteralPath (Join-Path $root 'src\Shield.ps1') -Raw -Encoding UTF8
    $seed = @([regex]::Matches([regex]::Match($shield, 'ShieldBraveSafeSeed = @\(([^)]*)\)').Groups[1].Value, '[\d.]{7,}') | ForEach-Object { $_.Value } | Sort-Object)
    $lines = @(Get-Content -LiteralPath $hosts | Where-Object { $_ -match '^\s*(\S+)\s+search\.brave\.com\s*$' } | ForEach-Object { ($_.Trim() -split '\s+')[0] } | Sort-Object)
    Write-Host "  forcesafe.search.brave.com: $($safe -join ', ')"
    Write-Host "  las que trae la versión:    $($seed -join ', ')"
    Write-Host "  search.brave.com ahora:     $($now -join ', ')"
    Get-Content -LiteralPath $hosts | Select-String 'search\.brave\.com' | ForEach-Object { Write-Host "  hosts: $_" }
    if ($seed.Count -eq 0) { $fail += 'No se han encontrado en src\Shield.ps1 las direcciones de la búsqueda segura de Brave.' }
    if ($safe.Count -eq 0) { Write-Host '::warning::forcesafe.search.brave.com no ha tenido respuesta en ningún intento: no se puede comparar con lo que hay en el archivo hosts.' }
    elseif (($seed -join ',') -ne ($safe -join ',')) { Write-Host "::warning::La búsqueda segura de Brave está ahora en $($safe -join ', '), y la versión trae $($seed -join ', '): hay que cambiarla en src/Shield.ps1." }
    if ($lines.Count -eq 0 -or $lines -contains '0.0.0.0') { $fail += 'El archivo hosts bloquea Brave Search en vez de llevarlo a su búsqueda segura.' }
    elseif (($lines -join ',') -ne ($seed -join ',') -and $safe.Count -gt 0 -and ($lines -join ',') -ne ($safe -join ',')) { $fail += "El archivo hosts no lleva search.brave.com a la búsqueda segura de Brave ($($lines -join ', '))." }
    if (-not ($after.braveSearch.loaded -and $after.braveSearch.url -match 'search\.brave\.com')) { $fail += "Brave Search no carga después: buscar desde Brave no funcionaría ($($after.braveSearch.error))." }
    $ba = $after.braveAdult
    if ($ba.loaded -and -not $ba.captcha -and @($ba.adult).Count -gt 0) { $fail += "Brave Search enseña webs para adultos: $(@($ba.adult) -join ', ')." }
    if ($ba.loaded -and $ba.captcha) { Write-Host '  (Brave Search respondió con un captcha: no se pueden ver los resultados desde aquí.)' }
    Write-Host '--- brave://policy ---'
    Write-Host $after.policy
    $fail += @(Get-RuleFault $after.policy @('DnsOverHttpsMode', 'TorDisabled', 'BackgroundModeEnabled', 'ForceGoogleSafeSearch', 'ForceYouTubeRestrict'))
    if ($after.policy -match 'Status (Error|Warning)') { $fail += 'Brave rechaza o avisa de alguna regla (ver brave://policy arriba).' }

    Write-Host 'Comprobación de Win Juicer:'
    Show-AdapterDns 'antes de comprobar'
    $check = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -ProteccionAdultos Comprobar *>&1 | Out-String
    Write-Host $check
    if ($LASTEXITCODE -ne 0) { $fail += 'La comprobación de Win Juicer encontró problemas.' }
    if ($check -notmatch 'está bloqueada en este PC') { $fail += 'La comprobación de Win Juicer no confirmó el bloqueo con su prueba real.' }

    # Which engines' safe search the filters force by DNS: printed, never a failure. What Win Juicer
    # says about Firefox, where no rule of ours forces it, rests on this.
    Write-Host '--- La búsqueda segura por DNS de cada filtro (sólo para mirar) ---'
    foreach ($n in 'www.google.com', 'forcesafesearch.google.com', 'www.bing.com', 'strict.bing.com', 'duckduckgo.com', 'safe.duckduckgo.com', 'www.ecosia.org') {
        foreach ($srv in '185.228.168.10', '185.228.168.168', '1.1.1.3') {
            $ips = @(Get-Address $n @($srv))
            Write-Host ('  {0,-28} vía {1,-16} {2}' -f $n, $srv, $(if ($ips.Count -gt 0) { $ips -join ', ' } else { 'sin respuesta' }))
            if ($ips.Count -eq 0) { Write-Host "::warning::$n no ha tenido respuesta de ${srv}: no se puede ver su búsqueda segura." }
        }
    }

    # Who answers at the filter's address, as «Comprobar» and what is looked at before turning it on tell a
    # network that answers in its place. Printed: a server that says nothing today is nobody's fault.
    foreach ($srv in '185.228.168.168', '185.228.169.168') {
        $named = $false
        foreach ($n in 'iptest', 'mylocation') {
            # The error text would carry the name asked for, and with it the word that is looked for.
            $said = try { @(Resolve-DnsName -Name "$n.whois.dnscontest.cleanbrowsing.org" -Server $srv -Type TXT -DnsOnly -ErrorAction Stop | ForEach-Object { $_.Strings }) -join ' ' } catch { Write-Host "  ($($_.Exception.Message))"; '' }
            Write-Host "  quién contesta en ${srv} (${n}): $said"
            if ($said -match '(?i)cleanbrowsing') { $named = $true }
        }
        if (-not $named) { Write-Host "::warning::$srv no dice que es CleanBrowsing: Win Juicer no sabría distinguirlo de una red que contesta en su lugar." }
    }

    if ($Desde -eq 'Cero') {
        # A site closed whole: an address of it that is not in the hosts file.
        Write-Host 'Bloqueando example.org para siempre:'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -BloquearWeb example.org -Si | Out-Host
        if ($LASTEXITCODE -ne 0) { $fail += "WinJuicer.ps1 -BloquearWeb devolvió $LASTEXITCODE." }
        $json = & node check.mjs $brave sitio 'https://otra-direccion.example.org/'
        if ($LASTEXITCODE -ne 0) { throw 'La prueba de Brave falló (sitio).' }
        $site = $json | ConvertFrom-Json
        Write-Host "  otra-direccion.example.org: $($site.subdominio.error) $($site.subdominio.url)"
        if ($site.subdominio.loaded -or "$($site.subdominio.error) $($site.subdominio.text)" -notmatch 'ERR_BLOCKED_BY_ADMINISTRATOR') { $fail += "Brave no bloquea el sitio entero: otra-direccion.example.org da «$($site.subdominio.error)»." }
        if (-not $site.control.loaded) { Write-Host "::warning::example.com no ha cargado con example.org bloqueada ($($site.control.error))." }
        $fail += @(Get-RuleFault $site.policy @('URLBlocklist'))

        # Strict, the recommended one, and the last thing: from here on only the filter answers.
        if (@(Get-Address 'example.com' @('185.228.168.168', '185.228.169.168')).Count -eq 0) {
            Write-Host '::warning::El filtro familiar no contesta desde este runner: la estricta se queda sin probar.'
        } else {
            Write-Host 'Pasando a la estricta:'
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -ProteccionAdultos Subir -Si | Out-Host
            if ($LASTEXITCODE -ne 0) { $fail += "WinJuicer.ps1 -ProteccionAdultos Subir devolvió $LASTEXITCODE." }
            for ($i = 1; ; $i++) {
                $json = & node check.mjs $brave estricta
                if ($LASTEXITCODE -ne 0) { throw 'La prueba de Brave falló (estricta).' }
                $strict = $json | ConvertFrom-Json
                foreach ($k in 'control', 'xvideos', 'pornhub') {
                    $x = $strict.$k
                    Write-Host ('  {0,-8} {1,-12} {2}' -f 'estricta', $k, $(if ($x.loaded) { "cargó: «$($x.title)» $($x.url)" } else { "no cargó: $($x.error) $($x.url)" }))
                    if ($baseline -contains $k -and (Test-Adult $x)) { $fail += "$k carga en Brave con la estricta." }
                }
                if ($strict.control.loaded -or $i -ge 3) { break }
                Start-Sleep -Seconds 20
            }
            if (-not $strict.control.loaded) { Write-Host "::warning::example.com no carga con la estricta ($($strict.control.error)): puede ser el DNS del runner. Míralo antes de publicar." }
            Write-Host '--- brave://policy en la estricta ---'
            Write-Host $strict.policy
            $fail += @(Get-RuleFault $strict.policy @('IncognitoModeAvailability', 'BrowserGuestModeEnabled', 'ProxySettings', 'URLBlocklist'))
            # Brave calls this one deprecated, so its status may be a warning; what counts is ProxySettings.
            if ($strict.policy -notmatch '\bProxyMode\s+direct\b') { $fail += 'Brave no muestra la regla ProxyMode.' }
            $public = @(Get-Address 'example.com' @('8.8.8.8') 1)
            Write-Host "  example.com vía 8.8.8.8: $(if ($public.Count -gt 0) { $public -join ', ' } else { 'sin respuesta, como debe' })"
            if ($public.Count -gt 0) { $fail += 'Con la estricta, el DNS de Google (8.8.8.8) contesta: el cortafuegos no lo cierra.' }
            # A rule taken out comes back.
            $rule = 'WinJuicer-Proteccion-DoT'
            # Before it does, «Comprobar» sees that it is missing. The task also hears of it, and may be quicker.
            $missed = $false
            $told = $false
            for ($i = 0; $i -lt 3 -and -not $told -and -not $missed; $i++) {
                Remove-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue
                $check = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -ProteccionAdultos Comprobar *>&1 | Out-String
                $code = $LASTEXITCODE
                $told = $code -eq 1 -and $check -match 'Al cortafuegos le falta'
                if (-not $told) { $missed = $null -eq (Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue) }
            }
            if ($told) { Write-Host "  la regla $rule, borrada: la comprobación lo dice" }
            elseif ($missed) { Write-Host $check; $fail += "Sin la regla $rule del cortafuegos, la comprobación no lo dice (código $code)." }
            else { Write-Host "::warning::La tarea devuelve la regla $rule antes de que la comprobación la eche en falta." }
            Remove-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue
            # The task may have just put it back in the loop above, and the same rule is not written again within two
            # minutes (Repair-JuicerShieldFirewall): that wait is not what is being looked at here.
            Remove-ItemProperty 'HKLM:\SOFTWARE\WinJuicer\Proteccion' -Name 'CortafuegosEscrito' -ErrorAction SilentlyContinue
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'WinJuicer.ps1') -ProteccionAdultos Mantener | Out-Host
            $back = $null
            for ($i = 0; $i -lt 30 -and -not $back; $i++) {
                $back = Get-NetFirewallRule -PolicyStore ActiveStore -Name $rule -ErrorAction SilentlyContinue
                if (-not $back) { Start-Sleep -Seconds 2 }
            }
            if ($back) { Write-Host "  la regla $rule, borrada, ha vuelto" } else { $fail += "La regla $rule del cortafuegos, borrada, no vuelve." }
        }
    }

    if ($fail.Count -gt 0) { $fail | ForEach-Object { Write-Host "FALLO: $_" }; exit 1 }
    Write-Host "Bien: $($baseline -join ' y ') cargaban antes y ya no; Brave Search funciona, con su búsqueda segura; Brave aplica las reglas."
    if ($Desde -eq 'Cero') { Write-Host 'Un sitio bloqueado se cierra entero en Brave.' }
    if ($Desde -eq 'Publicada') { Write-Host "Y al actualizar desde la versión publicada, con Brave abierto: Brave Search cargó $($up.segundos) s después de abrir esta versión, sin cerrar Brave." }
} finally {
    Pop-Location
}

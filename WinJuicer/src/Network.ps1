# DNS servers and the network fixes. A DNS server does not lower ping (see
# «Lo que no hacemos»), nor hides anything from the operator: the questions
# travel unencrypted. What one buys is choosing who answers and what it
# filters (malware, ads, adult sites), or simply working when the operator's
# does not. The change is per physical adapter, journalled, and undoing it
# puts back what each adapter had, DHCP or not.

$script:DnsProviders = [ordered]@{
    Automatico      = @{ Title = 'Automático (el de tu router u operador)'; V4 = @(); V6 = @(); What = 'Vuelve a los servidores que da el router por DHCP.' }
    Cloudflare      = @{ Title = 'Cloudflare'; V4 = @('1.1.1.1', '1.0.0.1'); V6 = @('2606:4700:4700::1111', '2606:4700:4700::1001'); What = 'Rápido y sin filtrar nada; no guarda tu IP completa.' }
    CloudflareMalware = @{ Title = 'Cloudflare, bloquea malware'; V4 = @('1.1.1.2', '1.0.0.2'); V6 = @('2606:4700:4700::1112', '2606:4700:4700::1002'); What = 'Como Cloudflare, pero no resuelve dominios conocidos de malware y phishing.' }
    CloudflareFamilia = @{ Title = 'Cloudflare, bloquea malware y adultos'; V4 = @('1.1.1.3', '1.0.0.3'); V6 = @('2606:4700:4700::1113', '2606:4700:4700::1003'); What = 'Además bloquea contenido para adultos.' }
    Google          = @{ Title = 'Google'; V4 = @('8.8.8.8', '8.8.4.4'); V6 = @('2001:4860:4860::8888', '2001:4860:4860::8844'); What = 'Fiable y sin filtrar nada.' }
    Quad9           = @{ Title = 'Quad9, bloquea malware'; V4 = @('9.9.9.9', '149.112.112.112'); V6 = @('2620:fe::fe', '2620:fe::9'); What = 'Fundación sin ánimo de lucro con sede en Suiza; bloquea dominios maliciosos.' }
    AdGuard         = @{ Title = 'AdGuard, bloquea anuncios'; V4 = @('94.140.14.14', '94.140.15.15'); V6 = @('2a10:50c0::ad1:ff', '2a10:50c0::ad2:ff'); What = 'Bloquea muchos anuncios y rastreadores en todo el equipo, también en juegos y apps; los de YouTube, no. Alguna web puede fallar.' }
    AdGuardFamilia  = @{ Title = 'AdGuard Familia'; V4 = @('94.140.14.15', '94.140.15.16'); V6 = @('2a10:50c0::bad1:ff', '2a10:50c0::bad2:ff'); What = 'Anuncios, rastreadores y contenido para adultos.' }
    OpenDNS         = @{ Title = 'OpenDNS (Cisco)'; V4 = @('208.67.222.222', '208.67.220.220'); V6 = @('2620:119:35::35', '2620:119:53::53'); What = 'De Cisco, con bloqueo de phishing.' }
}

function Get-JuicerDnsProviders { $script:DnsProviders }

function Get-JuicerNetAdapterList {
    $a = & (Get-JuicerBackend).NetAdapters
    @($a | Where-Object { $_ })
}

function New-JuicerDnsTweak {
    param([Parameter(Mandatory)][string]$Provider)
    $p = $script:DnsProviders[$Provider]
    if (-not $p) { throw "Proveedor de DNS desconocido: $Provider. Usa: $(@($script:DnsProviders.Keys) -join ', ')." }
    $adapters = Get-JuicerNetAdapterList
    @{
        Id = 'red.dns'; Category = 'Red'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = "DNS: $($p.Title)"
        What = "$($p.What) Se aplica a los adaptadores de red físicos conectados: $(@($adapters | ForEach-Object { $_.Name }) -join ', ')."
        Gain = 'Eliges quién responde y qué filtra: malware, anuncios o webs para adultos, o simplemente un DNS que no falla. No baja el ping: el DNS sólo se consulta al conectar.'
        Cost = 'Las consultas viajan sin cifrar: tu operador puede seguir viéndolas. Las redes de empresa o de hotel con portal de acceso pueden necesitar el DNS automático: si una no conecta, deshazlo.'
        Skip = { if (Test-JuicerShield) { 'La protección contra contenido adulto está activa: el DNS lo fija ella, y no se cambia.' } }
        Actions = @(foreach ($a in $adapters) {
                @{ Type = 'Dns'; Interface = $a.Guid; Adapter = $a.Name; V4 = $p.V4; V6 = $p.V6 }
            })
    }
}

# Which provider each adapter is using now, by its servers.
function Get-JuicerCurrentDns {
    foreach ($a in (Get-JuicerNetAdapterList)) {
        $cur = Get-JuicerDnsServers $a.Guid
        $match = 'Otro'
        foreach ($k in $script:DnsProviders.Keys) {
            $p = $script:DnsProviders[$k]
            if ((Test-JuicerListEqual $cur.V4 $p.V4) -and ($cur.V6.Count -eq 0 -or (Test-JuicerListEqual $cur.V6 $p.V6))) { $match = $k; break }
        }
        @{ Adapter = $a.Name; V4 = $cur.V4; V6 = $cur.V6; Provider = $match }
    }
}

# --- Fixes: not reversible, and not needed to be ------------------------------

# What was set by hand in the network adapters and the reset wipes, as
# @{ Adapter; Ip; Gateway; Dns } per adapter that has something. In the registry,
# EnableDHCP is 0 when the address is fixed, and NameServer has the DNS set by hand:
# https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc739819(v=ws.10)
# With the content protection on, the DNS is left out: it is its own, and it puts it back.
function Get-JuicerStaticNetwork {
    $adapters = @()
    try {
        $list = & (Get-JuicerBackend).NetAdaptersAll
        $adapters = @($list | Where-Object { $_ })
    } catch {
        Write-JuicerLog "No se pudieron leer los adaptadores de red: $_"
    }
    $shield = Test-JuicerShield
    foreach ($a in $adapters) {
        $key = "HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.Guid)"
        $ip = @(); $gateway = @(); $dns = @()
        $dhcp = Read-JuicerReg $key 'EnableDHCP'
        if ($dhcp -and [int64]$dhcp.Value -eq 0) {
            $v = Read-JuicerReg $key 'IPAddress'
            if ($v) { $ip = @($v.Value | Where-Object { $_ -match '\S' -and $_ -ne '0.0.0.0' }) }
            $v = Read-JuicerReg $key 'DefaultGateway'
            if ($v) { $gateway = @($v.Value | Where-Object { $_ -match '\S' -and $_ -ne '0.0.0.0' }) }
        }
        if (-not $shield) {
            $set = Get-JuicerDnsServers $a.Guid
            $dns = @(@($set.V4) + @($set.V6) | Where-Object { $_ })
        }
        if ($ip.Count + $gateway.Count + $dns.Count -gt 0) { @{ Adapter = [string]$a.Name; Ip = $ip; Gateway = $gateway; Dns = $dns } }
    }
}

# What the network reset takes away, to be read before saying yes. The same words in the
# window and in the console, which add their own «¿Seguir?». -Static is what
# Get-JuicerStaticNetwork gives, read here when it is not passed.
function Get-JuicerNetResetWarning {
    param([object[]]$Static, [System.Collections.IList]$Journal)
    if (-not $PSBoundParameters.ContainsKey('Static')) { $Static = @(Get-JuicerStaticNetwork) }
    if ($null -eq $Journal) { $Journal = Read-JuicerJournalSafe }
    $text = 'Restablece Winsock y TCP/IP: arregla «conectado, sin internet» que dejan VPN y cortafuegos antiguos, y borra lo que ellos tuvieran puesto ahí. También borra la IP fija, la puerta de enlace y el DNS que hayas puesto a mano.'
    $found = @(foreach ($s in @($Static | Where-Object { $_ })) {
            $parts = @()
            if (@($s.Ip | Where-Object { $_ }).Count -gt 0) { $parts += 'IP ' + (@($s.Ip) -join ', ') }
            if (@($s.Gateway | Where-Object { $_ }).Count -gt 0) { $parts += 'puerta de enlace ' + (@($s.Gateway) -join ', ') }
            if (@($s.Dns | Where-Object { $_ }).Count -gt 0) { $parts += 'DNS ' + (@($s.Dns) -join ', ') }
            if ($parts.Count -gt 0) { '{0} ({1})' -f $s.Adapter, ($parts -join ', ') }
        })
    if ($found.Count -gt 0) { $text += " Tienes valores a mano en: $($found -join '; ')." }
    if (Test-JuicerShield) {
        $text += ' La protección contra contenido adulto sigue puesta: vuelve a fijar su DNS al terminar.'
    } elseif (Get-JuicerJournalEntry $Journal 'red.dns') {
        $text += ' El DNS que elegiste con Win Juicer también se quita: vuelve a elegirlo después.'
    }
    $text + ' Antes se guarda una copia de cómo está la red, con la orden para recuperarla. Hay que reiniciar después.'
}

# The DNS servers set by hand, as the lines netsh needs to put them back: its «interface dump» has
# the addresses and the gateways but not these, so a network recovered from it could open no web.
# Each line names its whole context, so it can go after the dump. validate=no: right after a reset
# nothing answers yet, and that is no reason to leave a server out.
function Get-JuicerDnsCopyLines {
    param([object[]]$Static)
    foreach ($s in @($Static | Where-Object { $_ })) {
        foreach ($family in 'ipv4', 'ipv6') {
            $ips = @($s.Dns | Where-Object { $_ -and ([string]$_).Contains(':') -eq ($family -eq 'ipv6') })
            for ($i = 0; $i -lt $ips.Count; $i++) {
                if ($i -eq 0) {
                    'interface {0} set dnsservers name="{1}" source=static address={2} validate=no' -f $family, $s.Adapter, $ips[$i]
                } else {
                    'interface {0} add dnsservers name="{1}" address={2} index={3} validate=no' -f $family, $s.Adapter, $ips[$i], ($i + 1)
                }
            }
        }
    }
}

# The network as it is now, as the script netsh writes to put it back («netsh -f <file>», as
# administrator): https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-dump
# Written with the same bytes netsh gave, which is what a redirection in a command window
# leaves and what netsh reads back: as UTF-8, an adapter called «Conexión de área local» would
# not be found, and a BOM would spoil the first line. The DNS set by hand goes after it, for the same
# «netsh -f» to bring everything back. Returns @{ Ok; Path; Error }.
function Save-JuicerNetworkCopy {
    param([datetime]$Now = (Get-Date))
    try {
        $r = Invoke-JuicerNative 'netsh.exe' @('-c', 'interface', 'dump')
        if ($r.Code -ne 0 -or [string]$r.Output -notmatch '\S') { throw "netsh no devolvió la configuración: $($r.Output)" }
        $path = Join-Path (Get-JuicerHome) ('red-antes-{0}.txt' -f $Now.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
        $enc = $null
        try { $enc = [Console]::OutputEncoding } catch { Write-Verbose "Sin codificación de consola: $_" }
        if (-not $enc) { $enc = [Text.Encoding]::Default }
        $text = (([string]$r.Output) -replace "`r?`n", "`r`n") + "`r`n"
        foreach ($line in @(Get-JuicerDnsCopyLines @(Get-JuicerStaticNetwork))) { $text += "$line`r`n" }
        [IO.File]::WriteAllBytes($path, $enc.GetBytes($text))
        Write-JuicerLog "Copia de la configuración de red en $path"
        @{ Ok = $true; Path = $path; Error = '' }
    } catch {
        Write-JuicerLog "No se pudo guardar la copia de la configuración de red: $_"
        @{ Ok = $false; Path = ''; Error = "$_" }
    }
}

# What Settings > Network reset does, without removing the adapters: rebuilds
# Winsock and the TCP/IP stack. Cures «connected but no internet» left by
# VPNs and old firewalls. «int ip reset» overwrites the TCP/IP and DHCP keys, so
# what was set by hand goes with them: https://support.microsoft.com/kb/299357
# That is why it first keeps a copy, and changes nothing if it cannot: -WithoutCopy is for
# whoever has been told so and wants to go on, or has already saved one.
function Invoke-JuicerNetworkReset {
    param([switch]$WithoutCopy)
    $out = @()
    if (-not $WithoutCopy) {
        $copy = Save-JuicerNetworkCopy
        if (-not $copy.Ok) { return @{ Step = 'Guardar una copia de la red'; Ok = $false; Output = "No se ha cambiado nada, porque no se pudo guardar cómo estaba. $($copy.Error)" } }
        $out += @{ Step = 'Guardar una copia de la red'; Ok = $true; Output = "Para recuperarla, como administrador: netsh -f `"$($copy.Path)`"" }
    }
    foreach ($cmd in @(@('netsh.exe', @('winsock', 'reset')), @('netsh.exe', @('int', 'ip', 'reset')), @('ipconfig.exe', @('/flushdns')))) {
        $r = Invoke-JuicerNative $cmd[0] $cmd[1]
        $out += @{ Step = ($cmd[0] + ' ' + ($cmd[1] -join ' ')); Ok = ($r.Code -eq 0); Output = $r.Output }
    }
    # The content protection's DNS went with the rest: back now, without waiting for its task
    # (which still looks again at the next start, when the reset finishes).
    if (Test-JuicerShield) {
        $step = @{ Step = 'Protección contra contenido adulto'; Ok = $true; Output = 'Sigue puesta.' }
        try {
            $fixed = @(Repair-JuicerShield)
            if ($fixed.Count -gt 0) { $step.Output = 'Puesta al día: ' + ($fixed -join '; ') }
        } catch {
            $step.Ok = $false
            $step.Output = "La revisará su tarea al reiniciar. $_"
        }
        $out += $step
    }
    Write-JuicerLog ('Red restablecida: ' + (($out | ForEach-Object { '{0} {1}' -f $_.Step, $_.Ok }) -join '; '))
    $out
}

# What the next one is about to do, for the question before it (the window and the console ask the same).
function Get-JuicerUpdateResetWarning {
    'Detiene Windows Update, aparta su caché (renombrada, no borrada; sólo se guarda la última copia) y lo vuelve a arrancar. El historial de actualizaciones empieza de cero. Para cuando se atasca o falla siempre igual.'
}

# Windows Update stuck downloading or failing with the same error: stop its
# services, set aside its cache and signatures folder, start again. The old
# folders are renamed, not deleted; only the latest backup of each is kept, so
# repeated resets do not pile up gigabytes.
function Invoke-JuicerUpdateReset {
    $services = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
    $out = @()
    # Only what was running goes back up: msiserver and bits are on demand and
    # starting them unasked is not what the user had.
    $wasRunning = @()
    foreach ($s in $services) {
        $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { $wasRunning += $s }
    }
    foreach ($s in $services) {
        try { Stop-Service -Name $s -Force -ErrorAction Stop; $out += @{ Step = "Detener $s"; Ok = $true } } catch { $out += @{ Step = "Detener $s"; Ok = $false; Output = "$_" } }
    }
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $dirs = @((Join-Path $env:SystemRoot 'SoftwareDistribution'), (Join-Path $env:SystemRoot 'System32\catroot2'))
    foreach ($dir in $dirs) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        try {
            Rename-Item -LiteralPath $dir -NewName ((Split-Path -Leaf $dir) + ".old-$stamp") -ErrorAction Stop
            $out += @{ Step = "Apartar $dir"; Ok = $true }
        } catch {
            $out += @{ Step = "Apartar $dir"; Ok = $false; Output = "$_" }
        }
    }
    foreach ($s in @($services | Where-Object { $wasRunning -contains $_ })) {
        try { Start-Service -Name $s -ErrorAction Stop } catch { Write-JuicerLog "No se pudo arrancar ${s}: $_"; $out += @{ Step = "Iniciar $s"; Ok = $false; Output = "$_" } }
    }
    foreach ($dir in $dirs) {
        $old = @(Get-ChildItem -LiteralPath (Split-Path -Parent $dir) -Directory -Filter ((Split-Path -Leaf $dir) + '.old-*') -ErrorAction SilentlyContinue | Sort-Object Name)
        foreach ($d in @($old | Select-Object -First ([Math]::Max(0, $old.Count - 1)))) {
            try { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop; $out += @{ Step = "Borrar copia antigua $($d.FullName)"; Ok = $true } } catch { $out += @{ Step = "Borrar copia antigua $($d.FullName)"; Ok = $false; Output = "$_" } }
        }
    }
    Write-JuicerLog ('Windows Update restablecido: ' + (($out | ForEach-Object { '{0} {1}' -f $_.Step, $_.Ok }) -join '; '))
    $out
}

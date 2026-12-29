# Two questions about how Windows resolves names, on a throwaway Windows (CI) with the strict level on. Only
# to read their answers in the log: it never fails, and Win Juicer does nothing of this on anybody's PC.
#
# 1. Whether Windows 11 can reach the same filter by HTTPS when a network closes the DNS port, and what it does with
#    a template that does not work.
# 2. Whether a DNS kept for one network (ProfileNameServer) wins over the one the protection sets on the adapter.

$ErrorActionPreference = 'Stop'
if ($env:WINJUICER_PRUEBAS_REALES -ne '1') { throw 'Sólo en una máquina desechable (WINJUICER_PRUEBAS_REALES=1).' }
$state = Get-ItemProperty 'HKLM:\SOFTWARE\WinJuicer\Proteccion' -ErrorAction SilentlyContinue
if (-not $state -or $state.Nivel -ne 2 -or $state.Dns -ne 'CleanBrowsingFamilia') {
    Write-Host '::warning::La estricta, con el filtro de CleanBrowsing, no está puesta: sin probar el DNS cifrado.'
    exit 0
}

# What Windows answers to a name, asking it as any program does.
function Get-WindowsAnswer([string]$Name) {
    Clear-DnsClientCache
    try {
        $ips = @(Resolve-DnsName -Name $Name -Type A -DnsOnly -ErrorAction Stop | Where-Object { $_.Type -eq 'A' } | ForEach-Object { [string]$_.IPAddress })
        if ($ips.Count -gt 0) { $ips -join ', ' } else { 'sin direcciones' }
    } catch {
        "ERROR $($_.Exception.Message)"
    }
}

$servers = @('185.228.168.168', '185.228.169.168')
$every = $servers + @('2a0d:2a00:1::', '2a0d:2a00:2::')
$rules = @('WinJuicer-Prueba-DoH-UDP', 'WinJuicer-Prueba-DoH-TCP')
$added = @()
try {
    $plain = Get-WindowsAnswer 'example.com'
    Write-Host "--- El mismo filtro por DNS cifrado, en $([Environment]::OSVersion.Version) (sólo para mirar) ---"
    Write-Host "  como está ahora:            example.com -> $plain"
    if (-not (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue)) {
        Write-Host '::warning::Este Windows no tiene DNS cifrado: sin probar.'
    } elseif ($plain -notmatch '^\d') {
        Write-Host '::warning::CleanBrowsing no contesta desde este runner: el DNS cifrado se queda sin probar.'
    } else {
        $known = @(Get-DnsClientDohServerAddress | ForEach-Object { [string]$_.ServerAddress })
        if (@($servers | Where-Object { $known -contains $_ }).Count -gt 0) { throw 'este Windows ya trae esas direcciones.' }
        foreach ($ip in $servers) {
            Add-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate 'https://doh.cleanbrowsing.org/doh/family-filter' -AllowFallbackToUdp $true -AutoUpgrade $true | Out-Null
            $added += $ip
        }
        Get-DnsClientDohServerAddress | Where-Object { $servers -contains [string]$_.ServerAddress } | Format-List | Out-String | Write-Host
        New-NetFirewallRule -Name $rules[0] -DisplayName $rules[0] -Direction Outbound -Action Block -Protocol UDP -RemotePort 53 -RemoteAddress $every | Out-Null
        New-NetFirewallRule -Name $rules[1] -DisplayName $rules[1] -Direction Outbound -Action Block -Protocol TCP -RemotePort 53 -RemoteAddress $every | Out-Null
        Start-Sleep -Seconds 3
        # A question straight to the server: whether it also goes by the encrypted way.
        $direct = try { @(Resolve-DnsName -Name 'example.com' -Server $servers[0] -Type A -DnsOnly -QuickTimeout -ErrorAction Stop | ForEach-Object { [string]$_.IPAddress }) -join ', ' } catch { "ERROR $($_.Exception.Message)" }
        $good = Get-WindowsAnswer 'example.com'
        $adult = Get-WindowsAnswer 'pornhub.com'
        Write-Host "  con el puerto 53 cerrado:   example.com -> $good"
        Write-Host "                              pornhub.com -> $adult"
        Write-Host "                              example.com, preguntando a $($servers[0]) -> $direct"
        foreach ($r in $rules) { Remove-NetFirewallRule -Name $r }
        foreach ($ip in $servers) { Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate 'https://doh.cleanbrowsing.org/doh/no-existe' -AllowFallbackToUdp $true -AutoUpgrade $true | Out-Null }
        $back = Get-WindowsAnswer 'example.com'
        Write-Host "  con una plantilla mala:     example.com -> $back"
        $works = $good -match '^\d' -and $adult -notmatch '^(?!0\.0\.0\.0)\d'
        Write-Host "::warning::DNS cifrado con el puerto 53 cerrado: $(if ($works) { 'abre example.com y no pornhub.com' } else { 'no ha servido' }); con una plantilla mala, $(if ($back -match '^\d') { 'Windows vuelve al normal' } else { 'Windows se queda sin nombres' })."
    }
} catch {
    Write-Host "::warning::El DNS cifrado se queda sin probar: $_"
} finally {
    foreach ($r in $rules) { Remove-NetFirewallRule -Name $r -ErrorAction SilentlyContinue }
    foreach ($ip in $added) { try { Remove-DnsClientDohServerAddress -ServerAddress $ip } catch { Write-Host "  ($ip sigue apuntada: $_)" } }
    Clear-DnsClientCache
}

$made = @()
try {
    $a = Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
    if ($a) {
        Write-Host "--- Un DNS guardado para una red, frente al del adaptador $($a.Name) (sólo para mirar) ---"
        $key = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($a.InterfaceGuid)"
        $show = { param($When) Write-Host ('  {0,-34} NameServer {1}; Windows usa {2}' -f $When, (Get-ItemProperty -LiteralPath $key).NameServer, ((Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4).ServerAddresses -join ', ')) }
        & $show 'como está ahora:'
        $own = @((Get-Item -LiteralPath $key).GetValue('NameServer') -split ',')
        foreach ($where in $key, "$key\PruebaWinJuicer") {
            if (-not (Test-Path -LiteralPath $where)) { New-Item -Path $where | Out-Null; $made += $where }
            if ($null -ne (Get-Item -LiteralPath $where).GetValue('ProfileNameServer')) { Write-Host "  ($where ya tenía uno: no se toca)"; continue }
            New-ItemProperty -LiteralPath $where -Name 'ProfileNameServer' -Value '9.9.9.9' -PropertyType String | Out-Null
            try {
                # The same again, for Windows to read the adapter once more.
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $own
                & $show $(if ($where -eq $key) { 'con uno guardado en el adaptador:' } else { 'con uno guardado en una red:' })
            } finally {
                Remove-ItemProperty -LiteralPath $where -Name 'ProfileNameServer' -ErrorAction SilentlyContinue
            }
        }
        Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $own
    }
} catch {
    Write-Host "::warning::Lo del DNS guardado para una red se queda sin probar: $_"
} finally {
    foreach ($k in $made) { Remove-Item -LiteralPath $k -ErrorAction SilentlyContinue }
}
exit 0

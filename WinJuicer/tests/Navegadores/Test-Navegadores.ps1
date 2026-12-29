# The protection's rules in the other browsers, on a throwaway Windows (CI), once tests/Brave has left it at
# the strict level: whether Chrome and Edge take each one, as their own page tells, and close a whole site. It
# never turns anything on: without the strict level there is nothing to look at.
#
# It fails only for what the browser itself says is wrong (a rule it does not know, or will not take) and for a
# blocked site that is not. A browser that is not here, will not start or lays out its page in another way
# is a warning. Firefox is looked at too, and for now it is never more than a warning.
#
# Edge's own VPN cannot be seen here: it needs an account. It is not tested.

param([switch]$SoloFirefox)
$ErrorActionPreference = 'Stop'
if ($env:WINJUICER_PRUEBAS_REALES -ne '1') { throw 'Sólo en una máquina desechable (WINJUICER_PRUEBAS_REALES=1).' }
. (Join-Path $PSScriptRoot 'Reglas.ps1')

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$env:WINJUICER_HOME = Join-Path $env:RUNNER_TEMP 'navegadores-datos'
Import-Module (Join-Path $root 'WinJuicer.psm1') -Force
$info = Get-JuicerShieldInfo
if (-not (Test-JuicerShield) -or $info.Level -lt 2) {
    Write-Host '::warning::La estricta no está puesta en este runner: los demás navegadores se quedan sin probar.'
    exit 0
}

# The folder tests/Brave has already prepared, with playwright-core in it.
$work = Join-Path $env:RUNNER_TEMP 'brave-check'
New-Item -ItemType Directory -Force -Path $work | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'tests/Brave/check.mjs'), (Join-Path $PSScriptRoot 'firefox.mjs') -Destination $work -Force
$fail = @()
$seen = @()
Push-Location $work
try {
    if (-not (Test-Path -LiteralPath 'node_modules/playwright-core')) {
        '{ "type": "module" }' | Set-Content -LiteralPath 'package.json' -Encoding ascii
        & npm install --no-save --no-audit --no-fund playwright-core@1.48.2 | Out-Host
        if ($LASTEXITCODE -ne 0) { Write-Host '::warning::npm no pudo instalar playwright-core: los demás navegadores se quedan sin probar.'; exit 0 }
    }

    $invented = 'WinJuicerReglaInventada'
    $browsers = @(
        @{ Name = 'Chrome'; Key = 'HKLM\SOFTWARE\Policies\Google\Chrome'; Exe = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") }
        @{ Name = 'Edge'; Key = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Exe = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") }
    )
    foreach ($w in @($browsers | Where-Object { -not $SoloFirefox })) {
        $exe = $w.Exe | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $exe) { Write-Host "::warning::$($w.Name) no está en este runner: sin probar."; continue }
        $version = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
        Write-Host "--- $($w.Name) $version ---"
        # From the module, so that a new rule is looked at without touching this file.
        $names = @(Get-JuicerShieldPolicies 2 | Where-Object { $_.Path -eq $w.Key } | ForEach-Object { $_.Name }) + 'URLBlocklist' | Select-Object -Unique
        $listKey = 'Registry::' + $w.Key.Replace('HKLM\', 'HKEY_LOCAL_MACHINE\')
        $list = Get-Item -LiteralPath "$listKey\URLBlocklist" -ErrorAction SilentlyContinue
        $site = if ($list) { [string]$list.GetValue('1') } else { '' }
        if (-not $site) { $fail += "$($w.Name): su lista de sitios bloqueados está vacía."; continue }
        # A rule nobody has: if the browser does not say so, this test would not see one it has retired either.
        New-ItemProperty -LiteralPath $listKey -Name $invented -Value 1 -PropertyType DWord -Force | Out-Null
        try {
            $json = & node check.mjs $exe navegador "https://prueba-winjuicer.$site/"
            if ($LASTEXITCODE -ne 0 -or -not $json) { Write-Host "::warning::$($w.Name) no se ha podido abrir en este runner: sin probar."; continue }
        } finally {
            Remove-ItemProperty -LiteralPath $listKey -Name $invented -ErrorAction SilentlyContinue
        }
        $r = $json | ConvertFrom-Json
        Write-Host $r.policy
        # ProxyMode is on its way out, and the browser leaves it aside for ProxySettings: both are written on purpose.
        $report = Get-RuleReport $r.policy (@($names) + $invented) @('ProxyMode')
        $sees = @($report.Bad | Where-Object { $_ -like "*$invented*" }).Count -gt 0
        if (-not $sees) { Write-Host "::warning::$($w.Name) no dice que «$invented» no existe: esta prueba no vería una regla retirada." }
        foreach ($b in @($report.Bad | Where-Object { $_ -notlike "*regla ${invented}:*" })) { $fail += "$($w.Name) $version $b" }
        foreach ($l in @($report.Look | Where-Object { $_ -notlike "*$invented*" })) {
            # Known: Chrome still takes it and says that it is on its way out.
            $known = $l -like 'avisa de la regla ProxyMode:*Deprecated*'
            Write-Host "$(if ($known) { '  ' } else { '::warning::' })$($w.Name) $version $l"
        }
        Write-Host "  aceptadas: $($report.Fine -join ', ')"

        $s = $r.subdominio
        $code = [regex]::Match("$($s.error) $($s.text)", 'ERR_[A-Z_]+|DNS_PROBE_[A-Z_]+').Value
        Write-Host "  prueba-winjuicer.${site}: $(if ($s.loaded) { "cargó, $($s.url)" } else { "no cargó, $code" })"
        if ($code -eq 'ERR_BLOCKED_BY_ADMINISTRATOR') { $seen += "$($w.Name) $version" }
        elseif ($s.loaded -or $code) { $fail += "$($w.Name) $version no bloquea el sitio entero: una dirección de $site da «$(if ($s.loaded) { $s.url } else { $code })»." }
        else { Write-Host "::warning::$($w.Name) $version no carga una dirección de ${site}, pero no se ve por qué: $($s.error)" }
    }

    # Firefox, through its own driver. Never a failure while it is new.
    try {
        $exe = @("$env:ProgramFiles\Mozilla Firefox\firefox.exe", "${env:ProgramFiles(x86)}\Mozilla Firefox\firefox.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        $driver = @($(if ($env:GECKOWEBDRIVER) { Join-Path $env:GECKOWEBDRIVER 'geckodriver.exe' }), (Get-Command geckodriver.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source)) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
        if (-not $exe -or -not $driver) {
            Write-Host '::warning::Firefox o su driver no están en este runner: sin probar.'
        } else {
            $version = (Get-Item -LiteralPath $exe).VersionInfo.ProductVersion
            Write-Host "--- Firefox $version ---"
            $blockKey = 'HKLM:\SOFTWARE\Policies\Mozilla\Firefox\WebsiteFilter\Block'
            $first = [string](Get-Item -LiteralPath $blockKey).GetValue('1')
            $site = $first -replace '^\*://\*\.', '' -replace '/\*$', ''
            $look = {
                $json = & node firefox.mjs $driver $exe "https://prueba-winjuicer.$site/"
                if ($LASTEXITCODE -ne 0 -or -not $json) { throw 'no se ha podido abrir' }
                $json | ConvertFrom-Json
            }
            $r = & $look
            Write-Host "  reglas: $($r.active)"
            Write-Host "  errores: $($r.errors)"
            $want = @('DNSOverHTTPS', 'DisablePrivateBrowsing', 'Proxy', 'WebsiteFilter')
            if ([int]($version -split '\.')[0] -ge 149) { $want += 'IPProtectionAvailable' }
            # Its page gives the cells one after another, with nothing between them.
            foreach ($n in $want) { if (-not ([string]$r.active).Contains($n)) { Write-Host "::warning::Firefox $version no enseña la regla $n." } }
            if ($r.errors.Trim()) { Write-Host "::warning::Firefox $version avisa de alguna regla: $($r.errors)" }
            Write-Host "  prueba-winjuicer.${site}: $($r.site)"
            if ($r.site -match 'blockedByPolicy') { $seen += "Firefox $version (sin bloquear la publicación)" } else { Write-Host "::warning::Firefox $version no cierra el sitio entero: $($r.site)" }

            # Shield.ps1 (Repair-JuicerShieldUrlRules) puts something in «1» because Firefox needs it: without
            # it, Firefox 162 read none of the list. Looked at again, to know if that ever changes.
            Remove-ItemProperty -LiteralPath $blockKey -Name '1'
            try {
                $other = @((Get-Item -LiteralPath $blockKey).GetValueNames() | ForEach-Object { [string](Get-Item -LiteralPath $blockKey).GetValue($_) }) | Select-Object -First 1
                $site = $other -replace '^\*://\*\.', '' -replace '/\*$', ''
                if ($site) { Write-Host "  sin el valor «1», una dirección de ${site}: $((& $look).site)" }
            } finally {
                New-ItemProperty -LiteralPath $blockKey -Name '1' -Value $first -PropertyType String -Force | Out-Null
            }
        }
    } catch {
        Write-Host "::warning::Firefox se queda sin probar: $_"
    }
} finally {
    Pop-Location
}

if ($fail.Count -gt 0) { $fail | ForEach-Object { Write-Host "FALLO: $_" }; exit 1 }
Write-Host "Bien, cierran un sitio entero y no rechazan ninguna regla: $(if ($seen.Count -gt 0) { $seen -join '; ' } else { 'ninguno se ha podido probar' })."
exit 0

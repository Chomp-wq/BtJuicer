# The catalog: every change Win Juicer knows how to make, with what it does,
# what it buys and what it costs, in plain words.
#
# Level 1 (Seguro)       costs nothing anyone would miss.
# Level 2 (Rendimiento)  costs battery, looks, or a feature some people use.
# Level 3 (Extremo)      weakens security or breaks features; asked one by one.
# Level 0 (A la carta)   tastes and optional parts of Windows: in no profile,
#                        only applied when picked. Those with Off go both ways.
#
# Impact is about performance only and errs low: «Bajo» means small, not zero.
# Reboot: No, Explorador (restart Explorer), Sesion (sign out), Reinicio.

$script:LevelNames = @{ 0 = 'A la carta'; 1 = 'Seguro'; 2 = 'Rendimiento'; 3 = 'Extremo' }
$script:CategoryOrder = @('Reparación', 'Energía', 'Juegos', 'Audio', 'Interfaz', 'Privacidad', 'Segundo plano', 'Disco', 'Red',
    'Actualizaciones', 'Seguridad', 'Preferencias', 'Componentes', 'Apps')

# --- Power plans ---------------------------------------------------------

# Fixed GUID for our own plan, so running the tool twice never leaves two.
$script:JuicerPlan = '5f1c7a4e-3b2d-4e8a-9c61-7d0b2a9e4f13'
$script:UltimatePlan = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$script:HighPerfPlan = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$script:BestPerformanceMode = 'ded574b5-45a0-4f42-8737-46345c09c238'
$script:GuidPattern = '[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}'

function Get-JuicerActivePlan {
    $r = Invoke-JuicerNative 'powercfg.exe' @('/getactivescheme')
    if ($r.Code -eq 0 -and $r.Output -match $script:GuidPattern) { return $Matches[0].ToLowerInvariant() }
    throw "powercfg no devolvió el plan activo: $($r.Output)"
}

# The «Power mode» overlay of the current power source, through the backend (the memory one
# keeps it in a variable, so tests never touch powrprof.dll).
function Get-JuicerPowerMode { & (Get-JuicerBackend).PowerModeGet }
function Set-JuicerPowerMode { param([string]$Scheme) & (Get-JuicerBackend).PowerModeSet $Scheme }

# Throws when the plans cannot be read: that is not the same as the plan being gone.
function Test-JuicerPlanExists {
    param([string]$Guid)
    $r = Invoke-JuicerNative 'powercfg.exe' @('/list')
    if ($r.Code -ne 0) { throw "powercfg no pudo leer los planes de energía: $($r.Output)" }
    $r.Output -match [regex]::Escape($Guid)
}

# Windows keeps one power mode for the charger and another for the battery, and only lets the one in use
# be read and changed. So the tweak is judged, and undone, on the one it was applied to.
function Test-JuicerPowerModeSet {
    $entry = Get-JuicerNetEntry 'energia.modo'
    $source = if ($entry) { [string]@($entry.Actions)[0].State.Source } else { '' }
    if ($source -and $source -ne (Get-JuicerPowerSource)) { return $true }
    (Get-JuicerPowerMode) -eq $script:BestPerformanceMode
}

function Restore-JuicerPowerMode {
    param([Parameter(Mandatory)]$State)
    $now = Get-JuicerPowerSource
    if ($State.Source -and $State.Source -ne $now) {
        if ($State.Source -eq 'AC') { throw 'Este cambio es del modo de energía con el cargador puesto. Conecta el cargador y vuelve a deshacerlo.' }
        throw 'Este cambio es del modo de energía con batería. Quita el cargador un momento y vuelve a deshacerlo.'
    }
    # From before the side was kept: most likely the charger's, which is what the text asks for.
    if (-not $State.Source -and $now -eq 'DC') {
        throw 'Windows guarda un modo de energía para el cargador y otro para la batería, y lo normal es que este cambio sea el del cargador. Conéctalo y vuelve a deshacerlo. Si lo aplicaste con batería, enchúfalo y deshazlo igualmente, y cambia tú el de la batería en el control «Modo de energía».'
    }
    Set-JuicerPowerMode $State.Mode
}

function New-JuicerPlan {
    $r = Invoke-JuicerNative 'powercfg.exe' @('/duplicatescheme', $script:UltimatePlan, $script:JuicerPlan)
    if ($r.Code -ne 0) {
        $r = Invoke-JuicerNative 'powercfg.exe' @('/duplicatescheme', $script:HighPerfPlan, $script:JuicerPlan)
    }
    if ($r.Code -ne 0) { throw "powercfg no pudo crear el plan: $($r.Output)" }
    $laptop = Test-JuicerLaptop
    $description = 'Máximo rendimiento: procesador sin aparcar núcleos y sin ahorro de energía en PCIe, USB ni disco.'
    if ($laptop) { $description = 'Máximo rendimiento enchufado: procesador sin aparcar núcleos y sin ahorro de energía en PCIe, USB ni disco. Con batería, ahorro moderado.' }
    [void](Invoke-JuicerNative 'powercfg.exe' @('/changename', $script:JuicerPlan, 'Win Juicer', $description))
    # Ultimate already has most of these; setting them makes it true whatever
    # it was duplicated from. The AC side is the point of the plan.
    $settings = @(
        @('54533251-82be-4824-96c1-47b60b740d00', '893dee8e-2bef-41e0-89c6-b55d0929964c', '100'), # minimum processor state
        @('54533251-82be-4824-96c1-47b60b740d00', '0cc5b647-c1df-4637-891a-dec35c318583', '100'), # core parking: min cores
        @('501a4d13-42af-4429-9fd1-a8218c268e20', 'ee12f906-d277-404b-b6da-e5fa1a576df5', '0'),   # PCIe link state power management
        @('2a737441-1930-4402-8d77-b2bebba308a3', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', '0'),   # USB selective suspend
        @('0012ee47-9041-4b5d-9b77-535fba8b1442', '6738e2c4-e8a5-4a42-b16a-e040e769756e', '0')    # turn off disk after: never
    )
    foreach ($s in $settings) {
        $r = Invoke-JuicerNative 'powercfg.exe' (@('/setacvalueindex', $script:JuicerPlan) + $s)
        if ($r.Code -ne 0) { Write-JuicerLog "powercfg no aceptó $($s -join ' '): $($r.Output)" }
    }
    # A duplicate of Ultimate or High Performance carries their DC values too: on a laptop that
    # means the battery runs with the processor pinned at 100 % and nothing allowed to sleep.
    # So the battery side gets sensible values (the plan is deleted on undo, nothing else changes).
    if ($laptop) {
        $battery = @(
            @('54533251-82be-4824-96c1-47b60b740d00', '893dee8e-2bef-41e0-89c6-b55d0929964c', '5'),   # minimum processor state: 5 %
            @('54533251-82be-4824-96c1-47b60b740d00', '0cc5b647-c1df-4637-891a-dec35c318583', '10'),  # core parking: min cores, Windows' own default (idle cores may park)
            @('501a4d13-42af-4429-9fd1-a8218c268e20', 'ee12f906-d277-404b-b6da-e5fa1a576df5', '1'),  # PCIe link state power management: moderate
            @('2a737441-1930-4402-8d77-b2bebba308a3', '48e6b7a6-50f5-4782-a5d4-53bb8f07e226', '1'),  # USB selective suspend: enabled
            @('0012ee47-9041-4b5d-9b77-535fba8b1442', '6738e2c4-e8a5-4a42-b16a-e040e769756e', '600') # turn off disk after: 10 minutes
        )
        foreach ($s in $battery) {
            $r = Invoke-JuicerNative 'powercfg.exe' (@('/setdcvalueindex', $script:JuicerPlan) + $s)
            if ($r.Code -ne 0) { Write-JuicerLog "powercfg no aceptó (batería) $($s -join ' '): $($r.Output)" }
        }
    }
}

# --- Boot configuration ----------------------------------------------------

# bcdedit prints element names untranslated in every language, which is what
# makes reading them by name safe.
function Get-JuicerBcdValue {
    param([string]$Name)
    $r = Invoke-JuicerNative 'bcdedit.exe' @('/enum', '{current}')
    if ($r.Code -ne 0) { throw "bcdedit no pudo leer la configuración de arranque: $($r.Output)" }
    foreach ($line in ($r.Output -split "`r?`n")) {
        if ($line -match ('^\s*' + [regex]::Escape($Name) + '\s+(\S+)')) { return $Matches[1] }
    }
    $null
}

function Set-JuicerBcdValue {
    param([string]$Name, [string]$Value)
    Suspend-JuicerBitLocker
    $arguments = if ($null -eq $Value -or $Value -eq '') { @('/deletevalue', '{current}', $Name) } else { @('/set', '{current}', $Name, $Value) }
    $r = Invoke-JuicerNative 'bcdedit.exe' $arguments
    if ($r.Code -ne 0) { throw "bcdedit no aceptó el cambio de ${Name}: $($r.Output)" }
}

$script:BitLockerSuspended = $false

# BitLocker can treat a changed boot configuration as tampering and ask for
# the recovery key on the next start — on many laptops nobody knows they have
# one. Suspending protection for a single reboot is what Microsoft does
# itself before firmware updates.
function Suspend-JuicerBitLocker {
    if ($script:BitLockerSuspended -or (Get-JuicerBackend).Name -ne 'Windows') { return }
    try {
        $vol = Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume `
            -Filter "DriveLetter='$env:SystemDrive'" -ErrorAction Stop
    } catch {
        return
    }
    if (-not $vol) { return }
    $status = Invoke-CimMethod -InputObject $vol -MethodName GetProtectionStatus
    if ($status.ProtectionStatus -ne 1) { return }
    $r = Invoke-CimMethod -InputObject $vol -MethodName DisableKeyProtectors -Arguments @{ DisableCount = [uint32]1 }
    if ($r.ReturnValue -ne 0) {
        throw "BitLocker está activo y no se pudo suspender para el próximo reinicio (código $($r.ReturnValue)). No se ha tocado el arranque."
    }
    $script:BitLockerSuspended = $true
    Write-JuicerLog 'BitLocker suspendido durante un reinicio para cambiar la configuración de arranque.'
}

function ConvertTo-JuicerBcdBool {
    param([string]$Value)
    if ($Value -match '^(yes|s[ií]|ja|oui|true|on|1)$') { 'yes' } else { 'no' }
}

# --- Small predicates ------------------------------------------------------

function Test-JuicerRegAbsentOr {
    param($Current, $Value)
    $null -eq $Current -or ($Current.Kind -eq 'DWord' -and $Current.Value -eq $Value)
}

function Get-JuicerNetworkInterfaceKeys {
    $base = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    foreach ($g in (Get-JuicerRegChildren $base)) {
        $p = "$base\$g"
        $dhcp = Read-JuicerReg $p 'DhcpIPAddress'
        $static = Read-JuicerReg $p 'IPAddress'
        $addresses = @()
        if ($dhcp) { $addresses += @($dhcp.Value) }
        if ($static) { $addresses += @($static.Value) }
        if (@($addresses | Where-Object { $_ -and $_ -ne '0.0.0.0' }).Count -gt 0) { $p }
    }
}

# --- The catalog -----------------------------------------------------------

$script:Catalog = $null
$script:CatalogBuild = -1

# The Windows build the catalog is written for: some texts and actions differ between Windows 10
# and 11 (see $win10 in New-JuicerCatalog). 22000, the first Windows 11, when it cannot be read.
function Get-JuicerCatalogBuild {
    try { return [int](Get-JuicerWindowsBuild) } catch { return 22000 }
}

# Built once per build number, so a changed build (a feature update while the window is open,
# or a test that fakes one) rebuilds the texts instead of keeping stale ones.
function Get-JuicerCatalog {
    $b = Get-JuicerCatalogBuild
    if ($null -eq $script:Catalog -or $b -ne $script:CatalogBuild) {
        $script:Catalog = @(New-JuicerCatalog)
        $script:CatalogBuild = $b
    }
    $script:Catalog
}

function Find-JuicerTweak {
    param([string]$Id)
    foreach ($t in (Get-JuicerCatalog)) { if ($t.Id -eq $Id) { return $t } }
    $null
}

# The tweak a journal id stands for: a catalog id, or «<id>!» for the «no» side of a
# preference (see Get-JuicerInverseTweak). Null for what is not in the catalog (an app
# removed, a game's frame pacer), which has its own way back.
function Resolve-JuicerJournalTweak {
    param([string]$Id)
    $t = Find-JuicerTweak $Id
    if ($t) { return $t }
    if ($Id -and $Id.EndsWith('!')) {
        $base = Find-JuicerTweak $Id.Substring(0, $Id.Length - 1)
        if ($base -and $base.Off) { return (Get-JuicerInverseTweak $base) }
    }
    $null
}

function Get-JuicerProfile {
    param([ValidateRange(1, 3)][int]$Level)
    @(Get-JuicerCatalog | Where-Object { $_.Level -ge 1 -and $_.Level -le $Level })
}

function Test-JuicerEdgeInstalled {
    foreach ($view in 'SOFTWARE', 'SOFTWARE\WOW6432Node') {
        if (Test-JuicerRegKey "HKLM\$view\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe") { return $true }
    }
    $false
}

# A browser by its program, installed for everyone or only for this user (Chrome and Brave can be).
function Test-JuicerBrowserInstalled {
    param([string]$Exe)
    foreach ($view in 'HKLM\SOFTWARE', 'HKLM\SOFTWARE\WOW6432Node', 'HKCU\Software') {
        if (Test-JuicerRegKey "$view\Microsoft\Windows\CurrentVersion\App Paths\$Exe") { return $true }
    }
    $false
}

# «Keep running once the window is closed»: the same policy in Edge, Chrome and Brave. The content
# protection sets it as well, and for good, so this one is not a plain registry action: with the
# protection on, undoing it leaves the policy alone instead of deleting what the protection needs.
function Test-JuicerBackgroundOff {
    param([string]$Path)
    Test-JuicerRegValueEqual (Read-JuicerReg $Path 'BackgroundModeEnabled') @{ Kind = 'DWord'; Value = 0 }
}

function Save-JuicerBackgroundMode {
    param([string]$Path)
    @{ Path = $Path; Old = (ConvertTo-JuicerStoredRegValue (Read-JuicerReg $Path 'BackgroundModeEnabled')); CreatedKeys = (Get-JuicerMissingKeys $Path) }
}

function Restore-JuicerBackgroundMode {
    param($State)
    if (Test-JuicerShield) { Write-JuicerLog "$($State.Path)\BackgroundModeEnabled sin tocar: lo fija la protección contra contenido adulto"; return }
    if ($null -eq $State.Old) { Remove-JuicerReg $State.Path 'BackgroundModeEnabled' } else { Write-JuicerReg $State.Path 'BackgroundModeEnabled' $State.Old.Kind $State.Old.Value }
    Remove-JuicerCreatedKeys $State.CreatedKeys
}

# Home ignores the Windows Update for Business policies.
function Test-JuicerHomeEdition {
    $e = Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'EditionID'
    $e -and ([string]$e.Value) -like 'Core*'
}

# ProductType is WinNT on Windows 10 and 11, ServerNT or LanmanNT on Windows Server.
function Test-JuicerServerEdition {
    $p = Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\ProductOptions' 'ProductType'
    $null -ne $p -and [string]$p.Value -in 'ServerNT', 'LanmanNT'
}

# Where the Windows Update policies live. A constant and not a local of New-JuicerCatalog: the
# Ok blocks of its actions run long after that function has returned.
$script:UpdatePolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'

# An update server that is this same PC, or a blank: the tricks some tools use to leave Windows
# Update with nobody to ask. Anything else may be the server of a company. The blank is how Microsoft
# itself cuts it off: https://learn.microsoft.com/en-us/windows/privacy/manage-connections-from-windows-operating-system-components-to-microsoft-services
function Test-JuicerDeadUpdateServer {
    param([string]$Url)
    if ($Url -match '^\s+$') { return $true }
    $Url.Trim() -match '^https?://(localhost|127\.0\.0\.1|\[::1\]|0\.0\.0\.0)([:/]|$)'
}

# Whether the updates of this PC are decided elsewhere: it belongs to a domain (its name is
# the primary DNS suffix), or gets them from a company server. Its policies are not ours to touch.
function Test-JuicerUpdateManaged {
    $domain = Get-JuicerRegString (Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters' 'Domain')
    if ($domain.Trim() -ne '') { return $true }
    $server = Get-JuicerRegString (Read-JuicerReg $script:UpdatePolicyKey 'WUServer')
    $server.Trim() -ne '' -and -not (Test-JuicerDeadUpdateServer $server)
}

# A policy some tool wrote to switch updates off: the four of them do it with a 1.
function Test-JuicerUpdateBlock {
    param($Current)
    if ($null -eq $Current -or $Current.Kind -ne 'DWord' -or [int64]$Current.Value -ne 1) { return $false }
    -not (Test-JuicerUpdateManaged)
}

# The network adapters with IPv6 unticked, connected or not, when no connected one has it: that is what
# «disable IPv6» leaves behind in other tools. With one that still has it, somebody chose which ones,
# and nothing is offered. Nothing either when they cannot be read.
function Get-JuicerIpv6OffAdapters {
    try { $all = & (Get-JuicerBackend).NetAdaptersAll } catch { Write-Verbose "Sin datos de IPv6: $_"; return }
    # One with neither IPv4 nor IPv6 serves another adapter (a virtual switch): it needs none.
    $all = @($all | Where-Object { $_ -and -not ($_.Ipv4 -eq $false -and $_.Ipv6 -eq $false) })
    $up = @($all | Where-Object { $_.Up -ne $false })
    if ($up.Count -eq 0 -or @($up | Where-Object { $_.Ipv6 -ne $false }).Count -gt 0) { return }
    foreach ($a in $all) { if ($a.Ipv6 -eq $false) { [string]$a.Guid } }
}

# The shortcuts of the accessibility keys (Shift five times…). Flags is a field of bits: 0x4 is the
# shortcut, 0x1 is the feature itself switched on, and the rest are the options of whoever uses it, so
# only 0x4 is touched. The number is what Windows ships, for when the value is missing.
# https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-stickykeys
$script:KeyShortcuts = [ordered]@{ 'StickyKeys' = 510; 'Keyboard Response' = 126; 'ToggleKeys' = 62 }

function Get-JuicerKeyFlags {
    param($Reg)
    $n = 0
    if ($null -ne $Reg -and [int]::TryParse([string]$Reg.Value, [ref]$n)) { return $n }
    $null
}

# What the person had before the first recipe of juegos.teclas, which wrote the number Windows ships
# without 0x4 over anything: it switched the feature off for whoever used it. $null when it was not
# that recipe, or there is nothing to give back.
function Get-JuicerKeyFlagsBefore {
    param([Parameter(Mandatory)][hashtable]$Action)
    $id = Get-JuicerActionId $Action
    try { $entry = Get-JuicerJournalEntry (Read-JuicerJournal) 'juegos.teclas' } catch { Write-Verbose "Diario ilegible: $_"; return $null }
    if ($null -eq $entry -or @($entry.Recipe) -contains (Get-JuicerRecipeId $Action)) { return $null }
    # (Not the one of another account of this PC: those are its keys.)
    $c = @($entry.Actions | Where-Object { (Get-JuicerPlainCaptureId $_.Id) -eq $id -and -not (Test-JuicerOtherAccount $_) }) | Select-Object -First 1
    if ($null -eq $c) { return $null }
    Get-JuicerKeyFlags $c.Old
}

function Get-JuicerKeyShortcutActions {
    foreach ($name in $script:KeyShortcuts.Keys) {
        $path = "HKCU\Control Panel\Accessibility\$name"
        $a = @{ Type = 'Registry'; Path = $path; Name = 'Flags'; Kind = 'String'; Rev = 2; Undone = $true }
        $flags = Get-JuicerKeyFlags (Read-JuicerReg $path 'Flags')
        if ($null -eq $flags) { $flags = [int]$script:KeyShortcuts[$name] }
        elseif (($flags -band 4) -eq 0) {
            $before = if ($flags -eq ([int]$script:KeyShortcuts[$name] -band -bnot 4)) { Get-JuicerKeyFlagsBefore $a }
            if ($null -ne $before -and ($before -band -bnot 4) -ne $flags) { $flags = $before; $a.Undone = $false }
            else { $a.Ok = { $true } }
        }
        $a.Value = [string]($flags -band -bnot 4)
        $a
    }
}

function Test-JuicerInsider {
    $b = Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\WindowsSelfHost\Applicability' 'BranchName'
    $null -ne $b -and [string]$b.Value -ne ''
}

function Get-JuicerFeatureSkip {
    param([string]$Name, [string]$Why = 'No está disponible en esta edición de Windows.')
    if ($null -eq (& (Get-JuicerBackend).FeatRead $Name)) { return $Why }
    $null
}

function New-JuicerCatalog {
    $mm = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
    $fs = 'HKLM\SYSTEM\CurrentControlSet\Control\FileSystem'
    $cdm = 'HKCU\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    $adv = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    # Windows 10 (before the first Windows 11 build, 22000): a few tweaks read and act differently there.
    $win10 = (Get-JuicerCatalogBuild) -lt 22000
    $searchKey = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Search'

    # --- Reparación: undo what other "optimizers" got wrong ---------------

    @{
        Id = 'reparar.sysmain'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'No'
        Title = 'Reactivar SysMain (Superfetch)'
        What = 'Vuelve a poner en automático el servicio que precarga en memoria las aplicaciones que usas a menudo, si alguien lo desactivó.'
        Gain = 'Las apps y juegos que más usas abren antes. Desactivarlo es un consejo de la época de los discos duros que hoy sólo hace el equipo más lento.'
        Cost = 'Ninguno: la memoria que usa se libera al instante en cuanto otro programa la pide.'
        Actions = @(
            @{ Type = 'Service'; Name = 'SysMain'; Start = 'Automatic'; StartNow = $true; Ok = { param($c) $c.Start -in 'Automatic', 'AutomaticDelayed' } }
        )
    }
    @{
        Id = 'reparar.precarga'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'Reactivar la precarga de programas (Prefetch)'
        What = 'Devuelve la precarga de Windows a su valor normal, para el arranque y para los programas, si otro optimizador la apagó o la dejó a medias. Si nadie la tocó, no cambia nada.'
        Gain = 'Windows recuerda qué lee cada programa al abrirse y lo tiene a mano la vez siguiente: arranque y apertura de programas más rápidos, también con SSD. Apagarla es un consejo de la época de los discos duros, como apagar SysMain.'
        Cost = 'Ninguno: ocupa unos pocos megas en C:\Windows\Prefetch.'
        Actions = @(
            @{ Type = 'Registry'; Path = "$mm\PrefetchParameters"; Name = 'EnablePrefetcher'; Value = 3; Ok = { param($c) Test-JuicerRegAbsentOr $c 3 } }
        )
    }
    @{
        Id = 'reparar.compresion'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'Reactivar la compresión de memoria'
        What = 'Vuelve a encender la compresión de memoria de Windows si otro optimizador la apagó (Disable-MMAgent).'
        Gain = 'Cuando la RAM se llena, por ejemplo con un juego, el navegador y Discord abiertos, Windows comprime en la propia RAM lo que no se está usando en lugar de escribirlo al disco. Comprimir es mucho más rápido que paginar: menos tirones y ventanas que vuelven al instante. Con 8 o 16 GB es donde más se nota.'
        Cost = 'Algo de CPU mientras comprime, y sólo cuando falta memoria. Funciona con SysMain activo, que su propia reparación devuelve.'
        Skip = {
            if (Test-JuicerServerEdition) { return 'En Windows Server viene apagada a propósito.' }
            if ($null -eq (& (Get-JuicerBackend).MemCompressionGet)) { return 'No se pudo leer la compresión de memoria de este equipo.' }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'compression'; Label = 'Compresión de memoria: activada'
                Test = { (& (Get-JuicerBackend).MemCompressionGet) -eq $true }
                Capture = { @{ On = [bool](& (Get-JuicerBackend).MemCompressionGet) } }
                Apply = { & (Get-JuicerBackend).MemCompressionSet $true }
                Restore = { param($s) & (Get-JuicerBackend).MemCompressionSet ([bool]$s.On) }
            }
        )
    }
    @{
        Id = 'reparar.paginacion'; Category = 'Reparación'; Level = 1; Impact = 'Alto'; Reboot = 'Reinicio'
        Title = 'Restaurar el archivo de paginación'
        What = 'Si no hay ningún archivo de paginación, deja que Windows lo gestione. Si tienes uno configurado a mano, no lo toca.'
        Gain = 'Sin paginación, en cuanto la memoria comprometida llega al límite los juegos se cierran sin avisar aunque quede RAM libre: Windows no puede prometer memoria que no tiene dónde respaldar.'
        Cost = 'Ocupa espacio en disco, que Windows ajusta según haga falta.'
        Actions = @(
            @{
                Type = 'Registry'; Path = $mm; Name = 'PagingFiles'; Kind = 'MultiString'; Value = @('?:\pagefile.sys')
                Ok = { param($c) $c -and $c.Kind -eq 'MultiString' -and @($c.Value | Where-Object { $_ -match '\S' }).Count -gt 0 }
            }
        )
    }
    @{
        Id = 'reparar.trim'; Category = 'Reparación'; Level = 1; Impact = 'Alto'; Reboot = 'No'
        Title = 'Activar TRIM'
        What = 'Comprueba que Windows avisa al SSD de los bloques que ya no se usan.'
        Gain = 'Sin TRIM, un SSD se vuelve más lento al escribir a medida que se llena.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Registry'; Path = $fs; Name = 'DisableDeleteNotification'; Value = 0; Ok = { param($c) Test-JuicerRegAbsentOr $c 0 } }
        )
    }
    @{
        Id = 'reparar.reloj'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'Quitar los ajustes de reloj de arranque que ponen las guías'
        What = 'Borra de la configuración de arranque «useplatformclock» (forzar el HPET), «useplatformtick», «disabledynamictick» y «tscsyncpolicy», si una guía u otro optimizador los dejó puestos.'
        Gain = 'Microsoft los documenta sólo para buscar fallos. Forzar el HPET encarece cada lectura del reloj, y un juego hace miles por segundo: menos FPS y más latencia. Los demás le quitan a Windows la elección del reloj o el descanso del procesador en reposo.'
        Cost = 'Ninguno: Windows vuelve a elegir el mejor reloj disponible. Si BitLocker está activo, se suspende durante un reinicio para que no pida la clave de recuperación.'
        # «This option should only be used for debugging», all four:
        # https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/bcdedit--set
        Actions = @(
            @{
                Type = 'Custom'; Key = 'useplatformclock'; Label = 'Arranque: borrar useplatformclock'
                Test = { $null -eq (Get-JuicerBcdValue 'useplatformclock') }
                Capture = { @{ Value = (Get-JuicerBcdValue 'useplatformclock') } }
                Apply = { Set-JuicerBcdValue 'useplatformclock' $null }
                Restore = { param($s) if ($s.Value) { Set-JuicerBcdValue 'useplatformclock' (ConvertTo-JuicerBcdBool $s.Value) } }
            }
            @{
                Type = 'Custom'; Key = 'useplatformtick'; Label = 'Arranque: borrar useplatformtick'
                Test = { $null -eq (Get-JuicerBcdValue 'useplatformtick') }
                Capture = { @{ Value = (Get-JuicerBcdValue 'useplatformtick') } }
                Apply = { Set-JuicerBcdValue 'useplatformtick' $null }
                Restore = { param($s) if ($s.Value) { Set-JuicerBcdValue 'useplatformtick' (ConvertTo-JuicerBcdBool $s.Value) } }
            }
            @{
                Type = 'Custom'; Key = 'disabledynamictick'; Label = 'Arranque: borrar disabledynamictick'
                Test = { $null -eq (Get-JuicerBcdValue 'disabledynamictick') }
                Capture = { @{ Value = (Get-JuicerBcdValue 'disabledynamictick') } }
                Apply = { Set-JuicerBcdValue 'disabledynamictick' $null }
                Restore = { param($s) if ($s.Value) { Set-JuicerBcdValue 'disabledynamictick' (ConvertTo-JuicerBcdBool $s.Value) } }
            }
            @{
                # Not a yes or no: Default, Legacy or Enhanced, and the same word goes back.
                Type = 'Custom'; Key = 'tscsyncpolicy'; Label = 'Arranque: borrar tscsyncpolicy'
                Test = { $null -eq (Get-JuicerBcdValue 'tscsyncpolicy') }
                Capture = { @{ Value = (Get-JuicerBcdValue 'tscsyncpolicy') } }
                Apply = { Set-JuicerBcdValue 'tscsyncpolicy' $null }
                Restore = { param($s) if ($s.Value) { Set-JuicerBcdValue 'tscsyncpolicy' $s.Value } }
            }
        )
    }
    @{
        Id = 'reparar.cache'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'Desactivar LargeSystemCache'
        What = 'Devuelve a su valor normal la caché de sistema grande, pensada para servidores de archivos.'
        Gain = 'En un PC de escritorio esa caché le quita RAM a juegos y aplicaciones.'
        Cost = 'Ninguno en un equipo de escritorio.'
        Actions = @(
            @{ Type = 'Registry'; Path = $mm; Name = 'LargeSystemCache'; Value = 0; Ok = { param($c) Test-JuicerRegAbsentOr $c 0 } }
        )
    }
    @{
        Id = 'reparar.apagado'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'No vaciar la paginación al apagar'
        What = 'Desactiva el borrado del archivo de paginación en cada apagado.'
        Gain = 'Ese borrado puede alargar el apagado varios minutos.'
        Cost = 'Si se activó adrede por seguridad, algo propio de equipos de empresa, mejor dejarlo.'
        Actions = @(
            @{ Type = 'Registry'; Path = $mm; Name = 'ClearPageFileAtShutdown'; Value = 0; Ok = { param($c) Test-JuicerRegAbsentOr $c 0 } }
        )
    }
    @{
        Id = 'reparar.tcp'; Category = 'Reparación'; Level = 1; Impact = 'Alto'; Reboot = 'No'
        Title = 'Reactivar el ajuste automático de TCP'
        What = 'Vuelve a «normal» el ajuste automático de la ventana de recepción de TCP.'
        Gain = 'Desactivado, las descargas grandes (Steam, actualizaciones) se quedan en una fracción de la velocidad de tu conexión.'
        Cost = 'Ninguno.'
        Actions = @(
            @{
                Type = 'Custom'; Key = 'autotuning'; Label = 'TCP: autotuninglevel=normal'
                Test = { (Get-NetTCPSetting -SettingName Internet -ErrorAction Stop).AutoTuningLevelLocal -eq 'Normal' }
                Capture = { @{ Level = [string](Get-NetTCPSetting -SettingName Internet -ErrorAction Stop).AutoTuningLevelLocal } }
                Apply = {
                    $r = Invoke-JuicerNative 'netsh.exe' @('interface', 'tcp', 'set', 'global', 'autotuninglevel=normal')
                    if ($r.Code -ne 0) { throw "netsh: $($r.Output)" }
                }
                Restore = {
                    param($s)
                    $r = Invoke-JuicerNative 'netsh.exe' @('interface', 'tcp', 'set', 'global', ('autotuninglevel=' + $s.Level.ToLowerInvariant()))
                    if ($r.Code -ne 0) { throw "netsh: $($r.Output)" }
                }
            }
        )
    }
    @{
        Id = 'reparar.ipv6'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Reactivar IPv6'
        What = 'Borra «DisabledComponents» del registro si una guía u otro programa lo usó para apagar IPv6 entero, y vuelve a marcar IPv6 en los adaptadores de red si está quitado en todos los conectados. Si sólo está puesto para preferir IPv4, que es lo que Microsoft recomienda en lugar de apagarlo, no lo toca.'
        Gain = 'Apagar IPv6 no baja el ping. Microsoft no lo recomienda: hay partes de Windows que cuentan con él y pueden dejar de funcionar.'
        Cost = 'Ninguno en casa. Si te lo pidió tu empresa o el programa de una VPN, déjalo como está.'
        # 0xFF switches it off (some guides write 0xFFFFFFFF); 0x20 prefers IPv4 and stays. Needs a restart:
        # https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/configure-ipv6-in-windows
        Actions = @(
            @{
                Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters'; Name = 'DisabledComponents'; Delete = $true
                Ok = { param($c) $null -eq $c -or $c.Kind -ne 'DWord' -or [int64]$c.Value -notin 255, 4294967295 }
            }
            # The other half of what those tools do: the box of each adapter.
            @{
                Type = 'Custom'; Key = 'adaptadores'; Label = 'IPv6 marcado en los adaptadores de red'
                Test = { @(Get-JuicerIpv6OffAdapters).Count -eq 0 }
                Capture = { @{ Guids = @(Get-JuicerIpv6OffAdapters) } }
                Apply = { param($s) foreach ($g in @($s.Guids)) { & (Get-JuicerBackend).Ipv6Set $g $true } }
                Restore = {
                    param($s)
                    foreach ($g in @($s.Guids | Where-Object { $_ })) {
                        # Taken out since (a USB Wi-Fi, a replaced card): nothing to put back.
                        try { & (Get-JuicerBackend).Ipv6Set $g $false } catch [System.Management.Automation.ItemNotFoundException] {
                            Write-JuicerLog "IPv6 de $g sin tocar: el adaptador ya no está en el equipo"
                        }
                    }
                }
            }
        )
        # The content protection fixes the DNS of each adapter for IPv6 too: checked now, so that
        # it is in place as soon as IPv6 comes back.
        After = { if (Test-JuicerShield) { [void](Repair-JuicerShield) } }
    }
    New-JuicerNicSpeedTweak
    @{
        Id = 'reparar.update'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Reactivar Windows Update'
        What = 'Si otro programa o una guía apagó las actualizaciones, las devuelve: saca de «deshabilitado» sus dos servicios (wuauserv y UsoSvc) y borra las directivas que las bloquean o que las mandan a un servidor que no existe. Si aquel programa apagó también las tareas programadas de Windows Update, eso se deshace desde él.'
        Gain = 'Desactivarlo no da rendimiento: sólo deja el equipo sin parches de seguridad ni drivers. El modo juego ya evita que instale drivers y que muestre avisos de reinicio mientras juegas.'
        Cost = 'Las actualizaciones vuelven a llegar, también los reinicios que piden. Si el equipo es del dominio de una empresa o recibe las actualizaciones de un servidor suyo, sus directivas no se tocan.'
        # The values, and that NoAutoUpdate = 1 and AUOptions = 1 are «off» (2 to 5 are choices, and stay):
        # https://learn.microsoft.com/en-us/windows/deployment/update/waas-wu-settings
        # DisableWindowsUpdateAccess: https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-icm
        # The HKCU one is its half for one user, in WindowsUpdate.admx («Remove access to use all Windows Update features»).
        # Values are deleted, never keys: other settings of Win Juicer live in the same ones.
        Actions = @(
            @{ Type = 'Service'; Name = 'wuauserv'; Start = 'Manual'; Ok = { param($c) $c.Start -ne 'Disabled' } }
            @{ Type = 'Service'; Name = 'UsoSvc'; Start = 'AutomaticDelayed'; Ok = { param($c) $c.Start -ne 'Disabled' } }
            @{ Type = 'Registry'; Path = "$($script:UpdatePolicyKey)\AU"; Name = 'NoAutoUpdate'; Delete = $true; Ok = { param($c) -not (Test-JuicerUpdateBlock $c) } }
            @{ Type = 'Registry'; Path = "$($script:UpdatePolicyKey)\AU"; Name = 'AUOptions'; Delete = $true; Ok = { param($c) -not (Test-JuicerUpdateBlock $c) } }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'DisableWindowsUpdateAccess'; Delete = $true; Ok = { param($c) -not (Test-JuicerUpdateBlock $c) } }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\WindowsUpdate'; Name = 'DisableWindowsUpdateAccess'; Delete = $true; Ok = { param($c) -not (Test-JuicerUpdateBlock $c) } }
            # Before the server itself: whether this one is a leftover is told by where the server points.
            @{
                Type = 'Registry'; Path = "$($script:UpdatePolicyKey)\AU"; Name = 'UseWUServer'; Delete = $true
                Ok = { param($c) -not ((Test-JuicerUpdateBlock $c) -and (Test-JuicerDeadUpdateServer (Get-JuicerRegString (Read-JuicerReg $script:UpdatePolicyKey 'WUServer')))) }
            }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'WUServer'; Delete = $true; Ok = { param($c) -not (Test-JuicerDeadUpdateServer (Get-JuicerRegString $c)) -or (Test-JuicerUpdateManaged) } }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'WUStatusServer'; Delete = $true; Ok = { param($c) -not (Test-JuicerDeadUpdateServer (Get-JuicerRegString $c)) -or (Test-JuicerUpdateManaged) } }
        )
    }
    @{
        Id = 'reparar.descargas'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Reactivar las descargas de la Tienda, Game Pass y Windows Update'
        What = 'Si alguien deshabilitó el Servicio de transferencia inteligente en segundo plano (BITS) o el de Optimización de distribución, los deja en manual: Windows los arranca cuando hacen falta.'
        Gain = 'La Tienda, la app Xbox (Game Pass) y Windows Update descargan a través de ellos: deshabilitados, las descargas se quedan en «Pendiente» o fallan con errores que no dicen por qué. Deshabilitarlos no da rendimiento: en manual no gastan nada hasta que algo descarga. Para no compartir tu conexión con otros equipos está «No compartir actualizaciones», en Actualizaciones.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Service'; Name = 'BITS'; Start = 'Manual'; Ok = { param($c) $c.Start -ne 'Disabled' } }
            # Windows greys out this service's start type in the services console; the registry
            # value is what optimizers write to disable it, and what puts it back.
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Services\DoSvc'; Name = 'Start'; Value = 3; Ok = { param($c) $null -eq $c -or $c.Kind -ne 'DWord' -or [int64]$c.Value -ne 4 } }
        )
    }
    @{
        Id = 'reparar.xbox'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Reactivar los servicios de Xbox'
        What = 'Si alguien los deshabilitó, deja en manual los servicios de Xbox Live (inicio de sesión, partidas guardadas en la nube y red) y el de accesorios de Xbox. En manual no arrancan hasta que un juego o un mando los pide.'
        Gain = 'Deshabilitados no dan ni un FPS, porque en manual ya no gastan nada. Lo que hacen es romper cosas: los juegos de Game Pass y de la Tienda no inician sesión, las partidas no se sincronizan con la nube y los mandos de Xbox pierden sus ajustes y sus actualizaciones.'
        Cost = 'Ninguno.'
        Actions = @(
            foreach ($n in 'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc') {
                @{ Type = 'Service'; Name = $n; Start = 'Manual'; Ok = { param($c) $c.Start -ne 'Disabled' } }
            }
        )
    }
    @{
        Id = 'reparar.fuentes'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Reactivar la caché de fuentes'
        What = 'Vuelve a poner en automático el Servicio de caché de fuentes de Windows (FontCache) si alguien lo deshabilitó.'
        Gain = 'Guarda ya procesadas las fuentes que usan los programas. Sin él, cada programa las lee y las procesa al abrirse, y todos tardan algo más en abrir. Sale en las listas de «servicios innecesarios», y no lo es.'
        Cost = 'Ninguno: unos pocos megas de memoria.'
        Actions = @(
            @{ Type = 'Service'; Name = 'FontCache'; Start = 'Automatic'; StartNow = $true; Ok = { param($c) $c.Start -ne 'Disabled' } }
        )
    }
    @{
        Id = 'reparar.optimizar'; Category = 'Reparación'; Level = 1; Impact = 'Medio'; Reboot = 'No'
        Title = 'Reactivar la optimización semanal de unidades'
        What = 'Vuelve a habilitar la tarea programada de «Optimizar unidades» (ScheduledDefrag) si alguien la deshabilitó, y el mantenimiento automático de Windows, que es quien la lanza, si lo apagó.'
        Gain = 'En un SSD lo normal es que sólo repase el TRIM del espacio libre, lo que mantiene su velocidad de escritura. En un disco duro desfragmenta, y eso acorta las cargas. Windows decide qué hace falta en cada unidad.'
        Cost = 'Ninguno: corre en el mantenimiento automático, con el equipo sin usar.'
        Actions = @(
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Defrag\'; Name = 'ScheduledDefrag'; Enabled = $true }
            # Not in Microsoft's documentation: it is the value the guides write to stop automatic maintenance
            # (https://winaero.com/how-to-disable-automatic-maintenance-in-windows-10/).
            # Windows does not create it, so deleting it leaves things as Windows ships them.
            @{
                Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance'; Name = 'MaintenanceDisabled'; Delete = $true
                Ok = { param($c) $null -eq $c -or $c.Kind -ne 'DWord' -or [int64]$c.Value -ne 1 }
            }
        )
    }
    @{
        Id = 'reparar.tdr'; Category = 'Reparación'; Level = 1; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Reactivar la recuperación de la gráfica (TDR)'
        What = 'Borra «TdrLevel = 0» si una guía u otro programa lo dejó puesto: es lo que apaga la detección de cuelgues de la tarjeta gráfica.'
        Gain = 'Con la detección activa, si la gráfica se cuelga la pantalla se queda en negro un par de segundos y el driver se recupera solo. Sin ella, el PC entero se congela y sólo queda apagarlo con el botón, perdiendo lo que no estuviera guardado.'
        Cost = 'Ninguno. Si renderizas o calculas en la GPU tareas que tardan más de 2 segundos, lo que sirve es subir TdrDelay, que no se toca.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'TdrLevel'; Delete = $true; Ok = { param($c) $null -eq $c -or $c.Kind -ne 'DWord' -or [int64]$c.Value -ne 0 } }
        )
    }

    # --- Energía ---------------------------------------------------------

    @{
        Id = 'energia.plan'; Category = 'Energía'; Level = 2; Impact = 'Medio'; Reboot = 'No'
        Title = 'Plan de energía «Win Juicer»'
        What = 'Crea un plan basado en «Máximo rendimiento» de Windows, con el procesador al 100 % como mínimo, sin aparcar núcleos y sin ahorro de energía en PCIe, USB ni disco, y lo activa.'
        Gain = 'Puede mejorar los mínimos de FPS (el 1 % más lento) y la latencia, porque nada tiene que despertarse. En muchos equipos no se nota: mídelo antes y después.'
        Cost = 'Más consumo y temperatura en reposo. En un portátil, con batería el plan usa valores de ahorro moderado (procesador al 5 % como mínimo, PCIe y USB con ahorro), pero gasta más que Equilibrado.'
        Skip = {
            if (Test-JuicerModernStandby) { return 'Este equipo usa Modern Standby y Windows sólo admite ahí el plan Equilibrado; usa «Modo de energía» en su lugar.' }
            if ((Get-JuicerCpuInfo).DualCcdX3D) { return 'Tu Ryzen X3D de dos CCD lleva los juegos al CCD con 3D V-Cache aparcando el otro, y eso sólo funciona con el plan Equilibrado. Un plan sin aparcar núcleos te haría perder rendimiento.' }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'plan'; Label = 'Plan de energía activo: Win Juicer'
                Test = { (Get-JuicerActivePlan) -eq $script:JuicerPlan }
                Capture = { @{ Previous = (Get-JuicerActivePlan); Existed = (Test-JuicerPlanExists $script:JuicerPlan) } }
                Apply = {
                    if (-not (Test-JuicerPlanExists $script:JuicerPlan)) { New-JuicerPlan }
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/setactive', $script:JuicerPlan)
                    if ($r.Code -ne 0) { throw "powercfg no pudo activar el plan: $($r.Output)" }
                }
                Restore = {
                    param($s)
                    $back = [string]$s.Previous
                    # The plan of a program that has been uninstalled since (a maker's, an imported one) is
                    # gone, and asking for it would fail for ever.
                    $gone = -not (Test-JuicerPlanExists $back) -and (Test-JuicerPlanExists $script:BalancedPlan)
                    if ($gone) { $back = $script:BalancedPlan }
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/setactive', $back)
                    if ($r.Code -ne 0) { throw "powercfg no pudo volver al plan anterior: $($r.Output)" }
                    if (-not $s.Existed -and $back -ne $script:JuicerPlan) {
                        [void](Invoke-JuicerNative 'powercfg.exe' @('/delete', $script:JuicerPlan))
                    }
                    if ($gone) {
                        Write-JuicerLog "El plan de energía de antes ($($s.Previous)) ya no existe: se activa el Equilibrado de Windows"
                        @{ Note = 'El plan de energía que tenías ya no existe: se ha puesto el Equilibrado de Windows.' }
                    }
                }
            }
        )
    }
    @{
        Id = 'energia.modo'; Category = 'Energía'; Level = 2; Impact = 'Medio'; Reboot = 'No'
        Title = 'Modo de energía: mejor rendimiento'
        What = 'Pone el control «Modo de energía» (el deslizador del icono de la batería en Windows 10; Configuración > Energía en Windows 11) en «Mejor rendimiento». Windows guarda un modo para el cargador y otro para la batería: esto cambia el de la fuente que uses ahora. Aplícalo con el cargador conectado para «Mejor rendimiento» enchufado.'
        Gain = 'Deja que el procesador suba antes de frecuencia; en los portátiles que lo permiten, también con más potencia. Vale en cualquier equipo con el plan Equilibrado. En equipos con Modern Standby es el único control de rendimiento que Windows respeta.'
        Cost = 'Más consumo y más ruido de ventiladores mientras esté puesto; si lo aplicas con batería, gasta batería.'
        # The slider only acts on the Balanced plan: with another one Windows ignores the overlay.
        Skip = {
            try { $plan = Get-JuicerActivePlan } catch { return 'No se pudo leer el plan de energía activo.' }
            if ($plan -ne $script:BalancedPlan) { 'El control de modo de energía solo actúa con el plan Equilibrado.' }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'overlay'; Label = 'Modo de energía: mejor rendimiento'
                Test = { Test-JuicerPowerModeSet }
                Capture = { @{ Mode = (Get-JuicerPowerMode); Source = (Get-JuicerPowerSource) } }
                Apply = { Set-JuicerPowerMode $script:BestPerformanceMode }
                Restore = { param($s) Restore-JuicerPowerMode $s }
            }
        )
    }
    @{
        Id = 'energia.limitacion'; Category = 'Energía'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Desactivar la limitación de energía (Power Throttling)'
        What = 'Impide que Windows mande a núcleos de eficiencia y frecuencias bajas los programas que no tienen el foco.'
        Gain = 'Se nota si juegas con algo a la vista que no tiene el foco (OBS, Discord, un segundo monitor) y tu procesador es un Intel de núcleos P y E. Sin ellos, enchufado apenas se nota.'
        Cost = 'Más consumo; en portátil, menos batería.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'; Name = 'PowerThrottlingOff'; Value = 1 }
        )
    }
    @{
        Id = 'energia.inicio'; Category = 'Energía'; Level = 1; Impact = 'Medio'; Reboot = 'No'
        Title = 'Inicio rápido'
        What = 'Activa el inicio rápido de Windows y, si la hibernación estaba apagada, la enciende: en un portátil con el archivo completo, para que también pueda hibernar, y en un sobremesa con el reducido, que es lo único que necesita el inicio rápido.'
        Gain = 'Al encender después de «Apagar», el núcleo se restaura desde disco en lugar de arrancar de cero: suele ahorrar varios segundos.'
        Cost = 'Con arranque dual, Linux verá la partición de Windows como en uso. «Reiniciar» no lo usa nunca, que es lo que conviene tras instalar drivers. Si la hibernación estaba apagada, su archivo ocupa en el disco cerca del 40 % de tu RAM en un portátil y del 20 % en un sobremesa.'
        Actions = @(
            @{
                Type = 'Custom'; Key = 'hibernate'; Label = 'Hibernación activada'
                Test = { $h = Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'; $h -and $h.Value -eq 1 }
                Capture = {
                    $h = Read-JuicerReg 'HKLM\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
                    @{ Enabled = [bool]($h -and $h.Value -eq 1) }
                }
                Apply = {
                    param($s)
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/hibernate', 'on')
                    if ($r.Code -ne 0) { throw "powercfg no pudo activar la hibernación: $($r.Output)" }
                    # Nobody was using full hibernation, so on a desktop the reduced file, about half
                    # the size, is all fast startup needs. A laptop gets the full one: with the reduced
                    # one it cannot hibernate, and «Hibernar tras 3 horas» would do nothing.
                    if (-not $s.Enabled) { [void](Invoke-JuicerNative 'powercfg.exe' @('/hibernate', '/type', $(if (Test-JuicerLaptop) { 'full' } else { 'reduced' }))) }
                }
                Restore = {
                    param($s)
                    if (-not $s.Enabled) {
                        # Back to the default full type first, or the next person to
                        # turn hibernation on would inherit the reduced file.
                        [void](Invoke-JuicerNative 'powercfg.exe' @('/hibernate', '/type', 'full'))
                        $r = Invoke-JuicerNative 'powercfg.exe' @('/hibernate', 'off')
                        if ($r.Code -ne 0) { throw "powercfg no pudo desactivar la hibernación: $($r.Output)" }
                    }
                }
            }
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power'; Name = 'HiberbootEnabled'; Value = 1 }
        )
    }

    @{
        Id = 'energia.hibernar'; Category = 'Energía'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Hibernar tras 3 horas de suspensión con batería'
        What = 'En el plan de energía activo, pone «Hibernar después de», con batería, en 3 horas. Un portátil suspendido pasa solo a hibernación pasado ese tiempo. Sólo el lado de la batería: enchufado no cambia. No desactiva la hibernación (eso no se hace: se lleva por delante el inicio rápido); al contrario, la necesita activada, y con el archivo completo: si es el reducido, que sólo sirve para el inicio rápido, lo amplía.'
        Gain = 'Un portátil suspendido en la mochila gasta batería (más con Modern Standby) y puede encontrarte con la batería a cero tras un fin de semana. Con la hibernación no gasta nada y al abrirlo vuelves a donde estabas.'
        Cost = 'Si lo abres pasadas esas 3 horas, tarda unos segundos más en volver, porque lee el archivo de hibernación. Aplica sólo al plan activo ahora; si cambias de plan, ese tiene su propio valor. El archivo completo ocupa en el disco cerca del 40 % de tu RAM.'
        Skip = {
            if (-not (Test-JuicerLaptop)) { return 'Sólo para portátiles: un equipo de sobremesa no tiene batería que se vacíe en la mochila.' }
            if (-not (Test-JuicerHibernateAvailable)) { return 'La hibernación no está disponible o está desactivada en este equipo (el ajuste «Inicio rápido» la activa), así que no hay a qué pasar tras unas horas.' }
            if ($null -eq (Get-JuicerHibernateIdle)) { return 'No se pudo leer el tiempo de hibernación del plan de energía activo.' }
        }
        Actions = @(
            @{
                # HibernateEnabled is 1 with either file, but with the reduced one Windows cannot hibernate.
                Type = 'Custom'; Key = 'tipo'; Label = 'Archivo de hibernación completo (el reducido sólo sirve para el inicio rápido)'
                Test = { (Test-JuicerHiberfileFull) -eq $true }
                Capture = { @{ Full = (Test-JuicerHiberfileFull) } }
                Apply = {
                    Assert-JuicerHiberfileSpace
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/hibernate', '/type', 'full')
                    if ($r.Code -ne 0) { throw "powercfg no pudo ampliar el archivo de hibernación: $($r.Output)" }
                }
                Restore = {
                    param($s)
                    # Only what was surely reduced goes back to it: a size that could not be read is not one.
                    if ($null -eq $s.Full -or $s.Full) { return }
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/hibernate', '/type', 'reduced')
                    if ($r.Code -ne 0) { throw "powercfg no pudo devolver el archivo de hibernación reducido: $($r.Output)" }
                }
            }
            @{
                Type = 'Custom'; Key = 'idle'; Label = 'Hibernar tras 3 horas de suspensión con batería'
                Test = { $v = Get-JuicerHibernateIdle; $null -ne $v -and $v -gt 0 -and $v -le $script:HibernateIdleSeconds }
                Capture = {
                    $v = Get-JuicerHibernateIdle
                    if ($null -eq $v) { throw 'No se pudo leer el tiempo de hibernación del plan de energía activo.' }
                    @{ Plan = (Get-JuicerActivePlan); Dc = [int64]$v }
                }
                Apply = {
                    param($s)
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/setdcvalueindex', $s.Plan, $script:SubSleepGuid, $script:HibernateIdleGuid, [string]$script:HibernateIdleSeconds)
                    if ($r.Code -ne 0) { throw "powercfg no aceptó el tiempo de hibernación: $($r.Output)" }
                    # Without activating the plan again, Windows keeps the old value until the next change.
                    [void](Invoke-JuicerNative 'powercfg.exe' @('/setactive', $s.Plan))
                }
                Restore = {
                    param($s)
                    # The plan may be gone (undoing «Plan Win Juicer» deletes it): nothing is left to put back.
                    if (-not (Test-JuicerPlanExists $s.Plan)) { return }
                    $r = Invoke-JuicerNative 'powercfg.exe' @('/setdcvalueindex', $s.Plan, $script:SubSleepGuid, $script:HibernateIdleGuid, [string][int64]$s.Dc)
                    if ($r.Code -ne 0) { throw "powercfg no pudo devolver el tiempo de hibernación: $($r.Output)" }
                    [void](Invoke-JuicerNative 'powercfg.exe' @('/setactive', $s.Plan))
                }
            }
        )
    }

    # --- Juegos ----------------------------------------------------------

    @{
        Id = 'juegos.modo'; Category = 'Juegos'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Modo juego'
        What = 'Deja encendido el modo juego de Windows. Suele venir ya encendido: entonces aplicarlo no cambia nada a la vista.'
        Gain = 'Windows prioriza el juego en primer plano y no instala drivers ni muestra avisos de reinicio mientras juegas.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\GameBar'; Name = 'AutoGameModeEnabled'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\GameBar'; Name = 'AllowAutoGameMode'; Value = 1 }
        )
    }
    @{
        Id = 'juegos.hags'; Category = 'Juegos'; Level = 1; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Programación de GPU acelerada por hardware'
        What = 'Deja que la propia tarjeta gráfica gestione su cola de trabajo en lugar del procesador.'
        Gain = 'Algo menos de carga en la CPU y de latencia. Es obligatoria para la generación de fotogramas de DLSS. Si tu GPU no la admite, Windows la ignora.'
        Cost = 'En algún juego concreto ha causado tirones; si te pasa, deshazla.'
        # HAGS arrived with Windows 10 2004 (19041); before that HwSchMode is not read at all.
        Skip = { if ((Get-JuicerWindowsBuild) -lt 19041) { 'Necesita Windows 10 2004 (20H1) o posterior.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Name = 'HwSchMode'; Value = 2 }
        )
    }
    @{
        Id = 'juegos.ventana'; Category = 'Juegos'; Level = 1; Impact = 'Medio'; Reboot = 'No'
        Title = 'Optimizaciones para juegos en ventana'
        What = 'Hace que los juegos DirectX 10 y 11 en ventana o sin bordes usen el modelo de presentación moderno (flip).'
        Gain = 'Latencia de pantalla completa exclusiva, y acceso a VRR y HDR automático, sin perder el alt-tab instantáneo.'
        Cost = 'Ninguno conocido. Si un juego muy antiguo se porta mal, se puede excluir en Configuración > Pantalla > Gráficos.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 22621) { 'Necesita Windows 11 22H2 o posterior.' } }
        Actions = @(
            @{ Type = 'RegistryToken'; Path = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'; Name = 'DirectXUserGlobalSettings'; Token = 'SwapEffectUpgradeEnable'; Value = '1' }
        )
    }
    @{
        Id = 'juegos.vrr'; Category = 'Juegos'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Frecuencia variable (VRR) también en juegos que no la piden'
        What = 'El ajuste «Frecuencia de actualización variable» de Configuración > Pantalla > Gráficos: G-Sync o FreeSync también en juegos DirectX 11 a pantalla completa que no la activan por sí mismos.'
        Gain = 'Sin cortes en la imagen y sin el tartamudeo de la V-Sync cuando los FPS no llegan a los Hz de la pantalla: los frametimes se ven más uniformes. Si ya tienes G-Sync o FreeSync activado en el driver, apenas se nota.'
        Cost = 'Sólo hace algo con una pantalla G-Sync/FreeSync. En algunos paneles VA, la VRR a pocos FPS hace parpadear el brillo en menús y pantallas de carga.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 18362) { 'Necesita Windows 10 1903 o posterior.' } }
        Actions = @(
            @{ Type = 'RegistryToken'; Path = 'HKCU\Software\Microsoft\DirectX\UserGpuPreferences'; Name = 'DirectXUserGlobalSettings'; Token = 'VRROptimizeEnable'; Value = '1' }
        )
    }
    @{
        Id = 'juegos.grabacion'; Category = 'Juegos'; Level = 2; Impact = 'Medio'; Reboot = 'No'
        Title = 'Desactivar la grabación de Xbox Game Bar'
        What = 'Apaga la captura de Game Bar y la grabación continua de «lo que acaba de pasar».'
        Gain = 'Windows la trae apagada: sólo ganas FPS si la encendiste. Entonces codifica vídeo todo el tiempo que juegas, aunque nunca guardes un clip.'
        Cost = 'Ya no podrás grabar ni capturar con Win+Alt+G o Win+Alt+R. Las capturas de NVIDIA, AMD u OBS no se ven afectadas.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\System\GameConfigStore'; Name = 'GameDVR_Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'AppCaptureEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'HistoricalCaptureEnabled'; Value = 0 }
        )
    }
    @{
        Id = 'juegos.raton'; Category = 'Juegos'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Desactivar la aceleración del ratón'
        What = 'Apaga «Mejorar la precisión del puntero».'
        Gain = 'El cursor recorre siempre lo mismo para el mismo gesto de la mano: puntería consistente. Muchos juegos leen el ratón en crudo y ya lo ignoran, pero no todos, ni sus menús.'
        Cost = 'En el escritorio puede que quieras subir un poco la velocidad del puntero.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Mouse'; Name = 'MouseSpeed'; Kind = 'String'; Value = '0' }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Mouse'; Name = 'MouseThreshold1'; Kind = 'String'; Value = '0' }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Mouse'; Name = 'MouseThreshold2'; Kind = 'String'; Value = '0' }
        )
    }
    @{
        Id = 'juegos.teclas'; Category = 'Juegos'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Quitar los atajos de teclas especiales'
        What = 'Desactiva los atajos que abren Teclas especiales (Mayús cinco veces), Teclas filtro y Teclas de alternancia.'
        Gain = 'Se acabó que el juego se minimice porque pulsaste Mayús cinco veces seguidas.'
        Cost = 'La accesibilidad sigue como la tengas, encendida o apagada; sólo desaparece el atajo de teclado.'
        Actions = { Get-JuicerKeyShortcutActions }
    }
    @{
        # A la carta: the gain is next to nothing and it can make the audio crackle.
        # SystemResponsiveness is what is kept for low priority tasks, 20 % by default, and only while a program is
        # registered with the scheduler: https://learn.microsoft.com/en-us/windows/win32/procthread/multimedia-class-scheduler-service
        # The network limit is there so that audio and video do not skip while the network is busy:
        # https://learn.microsoft.com/en-us/archive/blogs/markrussinovich/vista-multimedia-playback-and-network-throughput
        Id = 'juegos.mmcss'; Category = 'Juegos'; Level = 0; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Reserva multimedia para segundo plano'
        What = 'Baja del 20 % al 10 % la CPU que el planificador multimedia reserva a tareas de fondo, y quita su límite de red mientras suena audio.'
        Gain = 'Casi nunca se nota: Windows reserva el 20 % del procesador para tareas de fondo sólo cuando un programa usa su planificador multimedia.'
        Cost = 'Con descargas rápidas mientras suena audio puede haber chasquidos: ese límite de red existe para evitarlos.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Name = 'SystemResponsiveness'; Value = 10 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'; Name = 'NetworkThrottlingIndex'; Value = 0xFFFFFFFFL }
        )
    }

    # --- Interfaz --------------------------------------------------------

    @{
        Id = 'ui.animaciones'; Category = 'Interfaz'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Quitar animaciones'
        What = 'Desactiva los efectos de animación de Windows, la animación al minimizar y maximizar, las de la barra de tareas, y acorta la espera de los submenús.'
        Gain = 'Ventanas y menús aparecen al instante. No da FPS ni acelera nada de verdad: sólo se salta la animación, así que Windows se siente más rápido.'
        Cost = 'Estética.'
        Actions = @(
            @{ Type = 'Spi'; Get = 0x1042; Set = 0x1043; Value = $false; Label = 'Efectos de animación: desactivados' }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Desktop\WindowMetrics'; Name = 'MinAnimate'; Kind = 'String'; Value = '0' }
            @{ Type = 'Registry'; Path = $adv; Name = 'TaskbarAnimations'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Desktop'; Name = 'MenuShowDelay'; Kind = 'String'; Value = '100' }
        )
    }
    @{
        Id = 'ui.transparencia'; Category = 'Interfaz'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Quitar la transparencia'
        What = 'Desactiva los efectos de transparencia en la barra de tareas, el menú Inicio y las ventanas.'
        Gain = 'Algo menos de trabajo para la GPU en el escritorio; se nota en gráficas integradas.'
        Cost = 'Estética.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'EnableTransparency'; Value = 0 }
        )
    }
    @{
        Id = 'ui.menu'; Category = 'Interfaz'; Level = 2; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Menú contextual clásico'
        What = 'El clic derecho abre directamente el menú completo, sin pasar por «Mostrar más opciones».'
        Gain = 'El menú nuevo de Windows 11 tarda en aparecer cuando hay extensiones instaladas; el clásico es instantáneo y lo tiene todo a la vista.'
        Cost = 'Estética: vuelve el menú de Windows 10.'
        # The CLSID only exists in Windows 11: on Windows 10 the key would be written and do nothing.
        Skip = { if ((Get-JuicerWindowsBuild) -lt 22000) { 'Sólo en Windows 11: Windows 10 ya tiene el menú clásico.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'; Name = ''; Kind = 'String'; Value = '' }
        )
    }
    @{
        Id = 'ui.carpetas'; Category = 'Interfaz'; Level = 2; Impact = 'Medio'; Reboot = 'Explorador'
        Title = 'Carpetas grandes al instante (sin detectar su tipo)'
        What = 'El Explorador deja de mirar qué hay en cada carpeta para elegir su vista (música, imágenes, documentos) y las abre como carpeta general. Las que ya habías abierto pueden conservar la suya.'
        Gain = 'Las carpetas con miles de archivos, como Descargas o una biblioteca de mods, se abren al momento en lugar de quedarse cargando.'
        Cost = 'Las carpetas de música o fotos ya no cambian solas a su vista con columnas o miniaturas grandes; la eliges tú con «Ver», y se recuerda.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell'; Name = 'FolderType'; Kind = 'String'; Value = 'NotSpecified' }
        )
    }
    @{
        Id = 'ui.busqueda'; Category = 'Interfaz'; Level = 2; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Búsqueda de Inicio sin resultados web'
        What = 'Quita las sugerencias de Bing de la búsqueda del menú Inicio, y los «destacados de búsqueda»: las imágenes y novedades del día que el cuadro de búsqueda descarga de internet.'
        Gain = 'La búsqueda deja de esperar a internet: resultados locales al instante. Sólo se nota si tu conexión tarda; no da FPS.'
        Cost = 'No verás resultados web ni los destacados al buscar desde Inicio, y el Explorador tampoco te sugerirá lo que buscaste antes.'
        # The policy is what counts since Windows 10 2004. BingSearchEnabled and CortanaConsent are what the
        # versions before it read, and are written on Windows 10 as well. Cortana itself is not touched.
        # «Allow search highlights» (Search.admx) is read by Windows 10 21H2 and later and by Windows 11.
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Policies\Microsoft\Windows\Explorer'; Name = 'DisableSearchBoxSuggestions'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'EnableDynamicContentInWSB'; Value = 0 }
            if ($win10) {
                @{ Type = 'Registry'; Path = $searchKey; Name = 'BingSearchEnabled'; Value = 0 }
                @{ Type = 'Registry'; Path = $searchKey; Name = 'CortanaConsent'; Value = 0 }
            }
        )
    }
    @{
        Id = 'ui.widgets'; Category = 'Interfaz'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = $(if ($win10) { 'Desactivar «Noticias e intereses»' } else { 'Desactivar Widgets' })
        What = $(if ($win10) { 'Quita de la barra de tareas el widget de noticias y tiempo («Noticias e intereses») mediante directiva.' } else { 'Desactiva el panel de Widgets (noticias, tiempo) mediante directiva.' })
        Gain = $(if ($win10) { 'El widget se actualiza desde internet cada poco, con un navegador incrustado en segundo plano: gasta CPU, RAM y batería aunque no lo mires.' } else { 'El panel mantiene un navegador incrustado en memoria: suele liberar entre 100 y 300 MB de RAM y algo de red.' })
        Cost = $(if ($win10) { 'Desaparecen el tiempo y las noticias de la barra de tareas. Configuración puede decir «Algunas opciones las administra tu organización»: es esta directiva, nada más.' } else { 'Desaparece el panel. Configuración puede decir «Algunas opciones las administra tu organización»: es esta directiva, nada más.' })
        # Two different policies: «Allow widgets» (Dsh) only exists from Windows 11 21H2, and
        # Windows 10 reads «Enable news and interests on the taskbar» (Feeds.admx) instead.
        Actions = @(
            if ($win10) { @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds'; Name = 'EnableFeeds'; Value = 0 } }
            else { @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Dsh'; Name = 'AllowNewsAndInterests'; Value = 0 } }
        )
    }
    @{
        Id = 'ui.sugerencias'; Category = 'Interfaz'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Sin apps promocionadas ni sugerencias'
        What = 'Impide que Windows instale por su cuenta apps promocionadas y quita sugerencias y consejos de Inicio y Configuración.'
        Gain = 'Menos programas instalados sin pedirlos que luego arrancan en segundo plano.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Registry'; Path = $cdm; Name = 'SilentInstalledAppsEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'PreInstalledAppsEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'OemPreInstalledAppsEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SystemPaneSuggestionsEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SoftLandingEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SubscribedContent-338388Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SubscribedContent-338389Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SubscribedContent-338393Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SubscribedContent-353694Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $cdm; Name = 'SubscribedContent-353696Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = $adv; Name = 'Start_IrisRecommendations'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Name = 'ScoobeSystemSettingEnabled'; Value = 0 }
        )
    }

    # --- Privacidad --------------------------------------------------------
    #
    # Little performance here, and said so. What they buy is fewer things
    # running and phoning home on their own.

    @{
        Id = 'privacidad.actividad'; Category = 'Privacidad'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Sin historial de actividad'
        What = 'Impide que Windows guarde en el equipo qué programas y documentos abres.'
        Gain = 'Un registro menos que se escribe de fondo.'
        Cost = $(if ($win10) { 'En Windows 10 pierdes la Línea de tiempo (el historial de Win+Tab): deja de registrar lo que haces. Lo que ya guardó se borra en Configuración > Privacidad > Historial de actividad. El historial del portapapeles sigue funcionando.' } else { 'Ninguno: Windows 11 ya no tiene la Línea de tiempo que lo usaba. El historial del portapapeles sigue funcionando.' })
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'PublishUserActivities'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System'; Name = 'UploadUserActivities'; Value = 0 }
        )
    }
    @{
        Id = 'privacidad.publicidad'; Category = 'Privacidad'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Sin identificador de publicidad ni encuestas'
        What = 'Apaga el identificador de publicidad, las «experiencias personalizadas» a partir de los datos de diagnóstico y las ventanas que piden tu opinión.'
        Gain = 'Las apps dejan de poder seguirte con un identificador común, y no te interrumpe ninguna encuesta.'
        Cost = 'Ninguno: verás anuncios igual, sólo que no personalizados.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Name = 'Enabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Privacy'; Name = 'TailoredExperiencesWithDiagnosticDataEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Siuf\Rules'; Name = 'NumberOfSIUFInPeriod'; Value = 0 }
        )
    }
    @{
        Id = 'privacidad.telemetria'; Category = 'Privacidad'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Telemetría al mínimo y sin sus tareas programadas'
        What = 'Pone por directiva los datos de diagnóstico al mínimo y desactiva las tareas que los recogen: el evaluador de compatibilidad (CompatTelRunner), el programa de mejora de la experiencia y el recolector de diagnóstico de disco.'
        Gain = 'CompatTelRunner.exe es el que, de vez en cuando, se come el disco y la CPU durante minutos. Sin sus tareas programadas, lo normal es que esos picos desaparezcan. Si una actualización vuelve a activar su tarea, Win Juicer te lo dirá.'
        Cost = 'Configuración dirá «Tu organización administra algunas opciones». En Home y Pro Windows sube el mínimo a «Obligatorio». Windows Update usa ese evaluador para avisar de incompatibilidades antes de una actualización grande.'
        Skip = { if (Test-JuicerInsider) { 'Estás en Windows Insider, que necesita los datos de diagnóstico.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowTelemetry'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'DoNotShowFeedbackNotifications'; Value = 1 }
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'Microsoft Compatibility Appraiser'; Enabled = $false }
            # Its name in some recent Windows 11. Whether Windows lets it be turned off there is not certain.
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'Microsoft Compatibility Appraiser Exp'; Enabled = $false; Optional = $true }
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Application Experience\'; Name = 'ProgramDataUpdater'; Enabled = $false }
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator'; Enabled = $false }
            @{ Type = 'Task'; Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip'; Enabled = $false }
            @{ Type = 'Task'; Path = '\Microsoft\Windows\DiskDiagnostic\'; Name = 'Microsoft-Windows-DiskDiagnosticDataCollector'; Enabled = $false }
        )
    }
    @{
        Id = 'privacidad.consumidor'; Category = 'Privacidad'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Sin apps sugeridas ni fichas de dispositivos'
        What = 'Desactiva las «experiencias del consumidor», con las que Windows instala apps promocionales, y la descarga de fichas (nombre, foto y app recomendada) de lo que conectas, un servicio que Microsoft ya ha retirado.'
        Gain = 'En Enterprise y Education, Windows no instala apps promocionales; en Home y Pro eso lo hace «Sin apps promocionadas ni sugerencias». No evita los instaladores que trae el propio driver (Razer, Logitech…).'
        Cost = 'Algún dispositivo puede salir con un nombre o un icono genérico.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Device Metadata'; Name = 'PreventDeviceMetadataFromNetwork'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name = 'DisableWindowsConsumerFeatures'; Value = 1 }
        )
    }
    @{
        Id = 'privacidad.ubicacion'; Category = 'Privacidad'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Desactivar la ubicación'
        What = 'Deniega el acceso a la ubicación a todo el equipo y apaga la actualización automática de mapas.'
        Gain = 'Ninguna app puede pedirle a Windows dónde estás, y nada consulta la ubicación de fondo. Por tu conexión aún se puede saber la zona aproximada.'
        Cost = 'Dejan de funcionar «Buscar mi dispositivo», el tiempo local y la zona horaria automática por ubicación. En un portátil quizá lo quieras. En Windows 11, algunos programas dejan de ver la lista de redes wifi.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location'; Name = 'Value'; Kind = 'String'; Value = 'Deny' }
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\Maps'; Name = 'AutoUpdateEnabled'; Value = 0 }
        )
    }
    @{
        Id = 'privacidad.copilot'; Category = 'Privacidad'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Desactivar Copilot de Windows'
        What = 'Apaga por directiva el panel antiguo de Copilot, que Microsoft ya sustituyó por una app, y quita su botón de la barra de tareas. La app, si la tienes, se quita en Debloat.'
        Gain = 'Un atajo menos que se abre sin querer.'
        Cost = 'Sin el panel de Copilot; sigue disponible en la web.'
        # The panel only came with 22H2 and 23H2 (22621, 22631). Before and after them, Copilot is a Store app.
        Skip = {
            $b = Get-JuicerWindowsBuild
            if ($b -lt 22621 -or $b -ge 26100) { 'En esta versión de Windows, Copilot es una app: si la tienes, quítala en Debloat.' }
        }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'; Name = 'TurnOffWindowsCopilot'; Value = 1 }
            @{ Type = 'Registry'; Path = $adv; Name = 'ShowCopilotButton'; Value = 0 }
        )
    }

    # --- Segundo plano ---------------------------------------------------

    @{
        # Windows 10 out of support gets its patches through ESU, and people report that enrolling fails without this
        # service (answers on Microsoft's forum, not documentation, hence «puede»):
        # https://learn.microsoft.com/en-us/answers/questions/5766974/i-cannot-enroll-w10-esu-message-something-went-wro
        # So there it is in no profile; not a Skip, or one already applied could not be seen.
        Id = 'fondo.telemetria'; Category = 'Segundo plano'; Level = $(if ($win10) { 0 } else { 1 }); Impact = 'Bajo'; Reboot = 'No'
        Title = 'Desactivar el servicio de telemetría'
        What = 'Deshabilita «Experiencias del usuario y telemetría asociadas» (DiagTrack).'
        Gain = 'Evita la recogida y el envío periódico de datos de diagnóstico. Poca ganancia: un proceso menos.'
        Cost = $(if ($win10) { 'El programa Windows Insider lo necesita. En Windows 10, sin este servicio puede que no puedas inscribirte en las actualizaciones de seguridad extendidas (ESU).' } else { 'El programa Windows Insider lo necesita.' })
        Skip = { if (Test-JuicerInsider) { 'Estás en Windows Insider, que necesita los datos de diagnóstico.' } }
        Actions = @(
            @{ Type = 'Service'; Name = 'DiagTrack'; Start = 'Disabled' }
        )
    }
    @{
        Id = 'fondo.apps'; Category = 'Segundo plano'; Level = 2; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Apps de la Tienda sin segundo plano'
        What = 'Impide que las apps de la Tienda que usan el segundo plano de Windows sigan ejecutándose cuando las cierras.'
        Gain = 'Menos procesos y menos memoria ocupada sin que lo sepas.'
        Cost = 'Las apps de la Tienda que avisan con la ventana cerrada (Enlace Móvil, WhatsApp, Correo) no notificarán hasta que las abras. A los programas de escritorio no les afecta, tampoco a los que vienen de la Tienda.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'; Name = 'GlobalUserDisabled'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Search'; Name = 'BackgroundAppGlobalToggle'; Value = 0 }
        )
    }
    @{
        Id = 'fondo.recall'; Category = 'Segundo plano'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Desactivar las instantáneas de Recall'
        What = 'Impide que Recall guarde capturas periódicas de la pantalla en los PC Copilot+.'
        Gain = 'Sólo en un PC Copilot+ con Recall activado: deja de capturar y analizar la pantalla.'
        Cost = 'Pierdes la búsqueda en el historial de Recall. Windows borra las instantáneas que ya tengas, y eso no vuelve al deshacer.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 26100) { 'Recall sólo existe en Windows 11 24H2 o posterior.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name = 'DisableAIDataAnalysis'; Value = 1 }
        )
    }
    @{
        Id = 'fondo.indexado'; Category = 'Segundo plano'; Level = 3; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Desactivar el indexado de búsqueda'
        What = 'Deshabilita Windows Search, el servicio que indexa archivos, correo y aplicaciones.'
        Gain = 'Sin indexador no hay lecturas de disco en segundo plano. Sólo se nota con disco duro mecánico: con SSD el indexador ya se frena solo mientras usas el equipo.'
        Cost = 'Buscar archivos desde el Explorador o Inicio se vuelve lento, y la búsqueda de Outlook deja de funcionar.'
        Actions = @(
            @{ Type = 'Service'; Name = 'WSearch'; Start = 'Disabled' }
        )
    }
    @{
        Id = 'fondo.servicios'; Category = 'Segundo plano'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Servicios que casi nadie usa, a manual'
        What = 'Pasa a inicio manual el gestor de mapas descargados y el cliente de seguimiento de vínculos distribuidos. En manual, Windows los inicia si algo los pide.'
        Gain = 'Como mucho, uno o dos procesos menos desde el arranque. Pequeño, y sin romper nada: no es la lista de cincuenta servicios desactivados que circula.'
        Cost = 'Los mapas sin conexión no se actualizan solos; los accesos directos a carpetas de red movidas no se reparan solos.'
        Actions = @(
            @{ Type = 'Service'; Name = 'MapsBroker'; Start = 'Manual'; Ok = { param($c) $c.Start -in 'Manual', 'Disabled' } }
            @{ Type = 'Service'; Name = 'TrkWks'; Start = 'Manual'; Ok = { param($c) $c.Start -in 'Manual', 'Disabled' } }
        )
    }
    @{
        Id = 'fondo.impresion'; Category = 'Segundo plano'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Desactivar la cola de impresión'
        What = 'Deshabilita el servicio de cola de impresión (Spooler). Sólo se ofrece si no hay ninguna impresora física instalada.'
        Gain = 'Un servicio menos en memoria, y cerrada la puerta de los fallos de seguridad de la cola de impresión (PrintNightmare).'
        Cost = 'No se puede imprimir, ni siquiera a PDF con «Microsoft Print to PDF», hasta deshacerlo. Si compras una impresora, deshazlo antes de conectarla.'
        Skip = {
            $p = @(Get-JuicerPhysicalPrinters)
            if ($p.Count -gt 0) { "Tienes impresora: $($p -join ', ')." }
        }
        Actions = @(
            @{ Type = 'Service'; Name = 'Spooler'; Start = 'Disabled' }
        )
    }
    @{
        Id = 'fondo.edge'; Category = 'Segundo plano'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Edge sin procesos de fondo ni promociones'
        What = 'Desactiva el «Impulso de inicio» y el modo en segundo plano de Microsoft Edge, la bienvenida y sus promociones: compras, recompensas y recomendaciones. Si usas Edge con tu cuenta Microsoft, las promociones pueden seguir: apágalas en su configuración.'
        Gain = 'Edge deja de tener procesos cargados aunque no lo uses: menos memoria y algo menos de CPU al arrancar Windows.'
        Cost = 'Edge tarda algo más en abrirse la primera vez, y sus extensiones no funcionan con la ventana cerrada. En edge://management dirá que lo administra tu organización: son estas directivas.'
        Skip = { if (-not (Test-JuicerEdgeInstalled)) { 'Microsoft Edge no está instalado.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Name = 'StartupBoostEnabled'; Value = 0 }
            @{
                Type = 'Custom'; Key = 'segundoplano'; Label = 'Edge: se cierra del todo al cerrarlo (directiva BackgroundModeEnabled = 0)'
                Test = { Test-JuicerBackgroundOff 'HKLM\SOFTWARE\Policies\Microsoft\Edge' }
                Capture = { Save-JuicerBackgroundMode 'HKLM\SOFTWARE\Policies\Microsoft\Edge' }
                Apply = { param($s) Write-JuicerReg $s.Path 'BackgroundModeEnabled' 'DWord' 0 }
                Restore = { param($s) Restore-JuicerBackgroundMode $s }
            }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Name = 'HideFirstRunExperience'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Name = 'ShowRecommendationsEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Name = 'EdgeShoppingAssistantEnabled'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Edge'; Name = 'ShowMicrosoftRewards'; Value = 0 }
        )
    }
    @{
        Id = 'fondo.chrome'; Category = 'Segundo plano'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Chrome y Brave: cerrarlos del todo al cerrar la ventana'
        What = 'Impide que Google Chrome y Brave sigan abiertos en segundo plano después de cerrar la ventana.'
        Gain = 'Con algunas extensiones y apps web, el navegador puede seguir en memoria aunque hayas cerrado la ventana. Así deja de ocupar RAM y procesador cuando no lo usas.'
        Cost = 'Las notificaciones y las extensiones de esos navegadores no funcionan con la ventana cerrada, y el navegador dirá que lo administra tu organización: es esta directiva.'
        # Both, whichever is installed: a policy for a browser that is not there does nothing, and
        # one installed later does not make this look undone.
        Skip = {
            if (Test-JuicerShield) { return 'La protección contra contenido adulto ya cierra del todo los navegadores.' }
            if (-not (Test-JuicerBrowserInstalled 'chrome.exe') -and -not (Test-JuicerBrowserInstalled 'brave.exe')) { return 'Ni Google Chrome ni Brave están instalados.' }
        }
        Actions = @(
            @{
                Type = 'Custom'; Key = 'chrome'; Label = 'Chrome: se cierra del todo al cerrarlo (directiva BackgroundModeEnabled = 0)'
                Test = { Test-JuicerBackgroundOff 'HKLM\SOFTWARE\Policies\Google\Chrome' }
                Capture = { Save-JuicerBackgroundMode 'HKLM\SOFTWARE\Policies\Google\Chrome' }
                Apply = { param($s) Write-JuicerReg $s.Path 'BackgroundModeEnabled' 'DWord' 0 }
                Restore = { param($s) Restore-JuicerBackgroundMode $s }
            }
            @{
                Type = 'Custom'; Key = 'brave'; Label = 'Brave: se cierra del todo al cerrarlo (directiva BackgroundModeEnabled = 0)'
                Test = { Test-JuicerBackgroundOff 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' }
                Capture = { Save-JuicerBackgroundMode 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' }
                Apply = { param($s) Write-JuicerReg $s.Path 'BackgroundModeEnabled' 'DWord' 0 }
                Restore = { param($s) Restore-JuicerBackgroundMode $s }
            }
        )
    }

    # --- Disco -----------------------------------------------------------

    @{
        Id = 'disco.nombres83'; Category = 'Disco'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'No crear nombres cortos 8.3'
        What = 'NTFS deja de generar el nombre corto estilo MS-DOS (PROGRA~1) de cada archivo nuevo.'
        Gain = 'Crear archivos en carpetas con miles de ellos (cachés de shaders, juegos con muchos archivos pequeños) es más rápido.'
        Cost = 'Algún instalador de la época de Windows 98 puede fallar. Los nombres cortos que ya existen no se tocan.'
        Actions = @(
            @{ Type = 'Registry'; Path = $fs; Name = 'NtfsDisable8dot3NameCreation'; Value = 1 }
        )
    }
    @{
        Id = 'disco.ultimoacceso'; Category = 'Disco'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'No registrar la fecha de último acceso'
        What = 'NTFS deja de escribir en disco cada vez que se lee un archivo. En muchos equipos Windows ya lo decide así por su cuenta: entonces sale como aplicado y no se cambia nada.'
        Gain = 'Menos escrituras al cargar juegos con muchos archivos.'
        Cost = 'El Sensor de almacenamiento usa esa fecha para borrar descargas que no abres desde hace tiempo y dejará de acertar.'
        Actions = @(
            # A field of bits since Windows 10 1803: 1 is «off», 2 «Windows decides» (it sets or clears the 1 at each
            # start) and 0x80000000 «initialized». So any odd value is already off, 0x80000003 being the usual one:
            # https://learn.microsoft.com/en-us/openspecs/windows_protocols/MS-FSA/4e3695bd-7574-4f24-a223-b4679c065b63
            @{ Type = 'Registry'; Path = $fs; Name = 'NtfsDisableLastAccessUpdate'; Value = 0x80000001L; Ok = { param($c) $null -ne $c -and $c.Kind -eq 'DWord' -and ([int64]$c.Value -band 1) -eq 1 } }
        )
    }

    @{
        Id = 'disco.sensor'; Category = 'Disco'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Activar el Sensor de almacenamiento'
        What = 'Enciende el Sensor de almacenamiento de Windows (Configuración > Sistema > Almacenamiento) con sus valores por defecto: cuando queda poco espacio en el disco, borra por su cuenta temporales y lo que lleve tiempo en la papelera. Sólo pone el interruptor general; la frecuencia y las demás opciones se quedan como estén.'
        Gain = 'Un disco casi lleno hace que Windows vaya más lento y que fallen las actualizaciones. El Sensor lo evita sin que tengas que acordarte de limpiar.'
        Cost = 'Borra archivos por su cuenta. Si además activas en Configuración la limpieza de Descargas, decide por la fecha de último acceso: con «No registrar la fecha de último acceso» (Disco) aplicado, dejará de acertar.'
        Skip = {
            $p = Read-JuicerReg 'HKLM\SOFTWARE\Policies\Microsoft\Windows\StorageSense' 'AllowStorageSenseGlobal'
            if ($p -and $null -ne $p.Value -and [int]$p.Value -eq 0) { return 'Una directiva del equipo (o de tu organización) desactiva el Sensor de almacenamiento.' }
        }
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy'; Name = '01'; Value = 1 }
        )
    }

    # --- Red -------------------------------------------------------------

    @{
        Id = 'red.nagle'; Category = 'Red'; Level = 2; Impact = 'Bajo'; Reboot = 'Reinicio'
        # What Microsoft documents is TcpAckFrequency (https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/registry-entry-control-tcp-acknowledgment-behavior);
        # the guides write TCPNoDelay beside it.
        Title = 'Confirmar cada paquete TCP sin esperar'
        What = 'En cada adaptador de red con dirección IP, confirma cada paquete TCP en cuanto llega, en lugar de esperar a juntar dos. Es lo que las guías llaman «desactivar Nagle». Sólo cubre los adaptadores que existen cuando lo aplicas: una red nueva (otra tarjeta, una VPN, un USB wifi) no entra; vuelve a aplicarlo para incluirla.'
        Gain = 'Sólo ayuda a los juegos que usan TCP, como algunos MMO (Final Fantasy XIV): puede recortar algo la latencia, sin mediciones que digan cuánto. Los shooters y casi todos los juegos competitivos usan UDP y no notarán nada.'
        Cost = 'Unos pocos paquetes más por segundo en la red.'
        Actions = {
            foreach ($p in (Get-JuicerNetworkInterfaceKeys)) {
                @{ Type = 'Registry'; Path = $p; Name = 'TcpAckFrequency'; Value = 1 }
                @{ Type = 'Registry'; Path = $p; Name = 'TCPNoDelay'; Value = 1 }
            }
        }
    }
    # The ones of «Mi red», in NetTool.ps1: each one only where it applies, and none in a profile.
    New-JuicerEeeTweak
    New-JuicerWifiPowerTweak
    New-JuicerCableFirstTweak
    New-JuicerWifiScanTweak

    # --- Actualizaciones ---------------------------------------------------
    #
    # Updates stay on: what changes is what comes through them and when.

    $wu = $script:UpdatePolicyKey
    @{
        Id = 'update.drivers'; Category = 'Actualizaciones'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Windows Update no instala drivers'
        What = 'Excluye los drivers de las actualizaciones de Windows.'
        Gain = 'Windows Update deja de sustituir el driver de tu gráfica por otro más viejo o por el del fabricante del portátil, causa clásica de tirones y fallos después de una actualización.'
        Cost = 'Los drivers (gráfica, chipset, wifi) los actualizas tú, desde la web del fabricante. En Windows Home puede no respetarse.'
        Actions = @(
            @{ Type = 'Registry'; Path = $wu; Name = 'ExcludeWUDriversInQualityUpdate'; Value = 1 }
        )
    }
    @{
        Id = 'update.reinicio'; Category = 'Actualizaciones'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        # The active hours policy, 18 hours at most: https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-update#activehoursend
        # It has no effect with NoAutoRebootWithLoggedOnUsers on, which is what this tweak wrote before (and
        # Microsoft no longer lists for Windows 11): out it goes, and undoing puts back what there was.
        # https://learn.microsoft.com/en-us/windows/deployment/update/waas-restart
        Title = 'Windows no reinicia solo entre las 8:00 y las 2:00'
        What = 'Pone por directiva las horas activas de Windows Update de 8:00 a 2:00, lo más largo que admite Windows.'
        Gain = 'En esas horas Windows no reinicia por su cuenta para actualizarse, aunque dejes el PC encendido.'
        Cost = 'De 2:00 a 8:00 sí puede reiniciar: guarda tu trabajo antes de dejarlo encendido. Mientras esté puesto, no puedes cambiar las horas activas en Configuración.'
        Skip = { if (Test-JuicerHomeEdition) { 'Windows Home no admite esta directiva: elige tú las horas activas en Configuración > Windows Update.' } }
        Actions = {
            $other = Read-JuicerReg "$($script:UpdatePolicyKey)\AU" 'NoAutoRebootWithLoggedOnUsers'
            if ($null -ne $other -and [string]$other.Value -ne '0') {
                @{ Type = 'Registry'; Path = "$($script:UpdatePolicyKey)\AU"; Name = 'NoAutoRebootWithLoggedOnUsers'; Delete = $true; Rev = 2 }
            }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'SetActiveHours'; Value = 1 }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'ActiveHoursStart'; Value = 8 }
            @{ Type = 'Registry'; Path = $script:UpdatePolicyKey; Name = 'ActiveHoursEnd'; Value = 2 }
        }
    }
    @{
        Id = 'update.diferir'; Category = 'Actualizaciones'; Level = 2; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Versiones nuevas de Windows con un año de retraso'
        What = 'Retrasa 365 días las actualizaciones de función (24H2, 25H2…) y 4 días las de calidad. Es la configuración «sólo seguridad» de WinUtil.'
        Gain = 'Las versiones nuevas llegan cuando ya se han corregido sus fallos de lanzamiento, que a veces rompen juegos y anti-trampas durante meses.'
        Cost = 'Las novedades de Windows tardan un año. Los parches de seguridad siguen llegando, con cuatro días de margen.'
        Skip = { if (Test-JuicerHomeEdition) { 'Windows Home ignora estas directivas: sólo funcionan en Pro, Enterprise y Education.' } }
        Actions = @(
            @{ Type = 'Registry'; Path = $wu; Name = 'DeferFeatureUpdates'; Value = 1 }
            @{ Type = 'Registry'; Path = $wu; Name = 'DeferFeatureUpdatesPeriodInDays'; Value = 365 }
            @{ Type = 'Registry'; Path = $wu; Name = 'DeferQualityUpdates'; Value = 1 }
            @{ Type = 'Registry'; Path = $wu; Name = 'DeferQualityUpdatesPeriodInDays'; Value = 4 }
        )
    }
    @{
        Id = 'update.entrega'; Category = 'Actualizaciones'; Level = 1; Impact = 'Bajo'; Reboot = 'No'
        Title = 'No compartir actualizaciones con otros equipos'
        What = 'Optimización de distribución descarga sólo de Microsoft, sin intercambiar trozos de actualizaciones con otros PC.'
        Gain = 'Tu conexión no sube datos de actualizaciones a otros equipos mientras juegas.'
        Cost = 'Si hay varios PC en casa, cada uno descarga sus actualizaciones entero.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'; Name = 'DODownloadMode'; Value = 0 }
        )
    }

    # --- Seguridad: real gains, real costs --------------------------------

    @{
        Id = 'seguridad.integridad'; Category = 'Seguridad'; Level = 3; Impact = 'Alto'; Reboot = 'Reinicio'
        Title = 'Desactivar la integridad de memoria (HVCI)'
        What = 'Apaga la integridad de memoria de «Aislamiento del núcleo», que verifica cada driver dentro de una máquina virtual protegida.'
        Gain = 'Microsoft reconoce que cuesta rendimiento en juegos y propone desactivarla a quien priorice jugar. En pruebas publicadas, de casi nada a más de un 10 % según juego y procesador.'
        Cost = 'Un driver malicioso o vulnerable lo tiene más fácil para hacerse con el núcleo de Windows. Si algún juego o anti-trampas deja de abrir, deshazlo. Riot Vanguard la pide para su modo bajo demanda.'
        Skip = {
            $p = Read-JuicerReg 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DeviceGuard' 'HypervisorEnforcedCodeIntegrity'
            if ($p -and $p.Value -ne 0) { 'La impone una directiva de grupo; Win Juicer no toca directivas de empresa.' }
        }
        Actions = @(
            @{
                Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
                Name = 'Enabled'; Value = 0; Ok = { param($c) Test-JuicerRegAbsentOr $c 0 }
            }
        )
    }
    @{
        Id = 'seguridad.hipervisor'; Category = 'Seguridad'; Level = 3; Impact = 'Medio'; Reboot = 'Reinicio'
        Title = 'No arrancar el hipervisor de Windows'
        What = 'Impide que el hipervisor se cargue al arrancar, y con él la seguridad basada en virtualización (VBS).'
        Gain = 'Quita la capa de virtualización que se interpone entre Windows y el hardware, y con ella el coste de VBS que apagar la integridad de memoria no quita. En algunos equipos con Windows 11 24H2 o posterior VBS sigue activo: míralo en el diagnóstico después de reiniciar.'
        Cost = 'Dejan de funcionar WSL 2, Hyper-V, Windows Sandbox, Docker Desktop y Credential Guard, y el modo bajo demanda de Riot Vanguard, que pide VBS. Si BitLocker está activo, se suspende durante un reinicio para que no pida la clave de recuperación.'
        Actions = @(
            @{
                Type = 'Custom'; Key = 'hypervisorlaunchtype'; Label = 'Arranque: hypervisorlaunchtype off'
                Test = { (Get-JuicerBcdValue 'hypervisorlaunchtype') -eq 'Off' }
                Capture = { @{ Value = (Get-JuicerBcdValue 'hypervisorlaunchtype') } }
                Apply = { Set-JuicerBcdValue 'hypervisorlaunchtype' 'off' }
                Restore = {
                    param($s)
                    $v = $null
                    if ($s.Value) { $v = if ($s.Value -eq 'Off') { 'off' } else { 'auto' } }
                    Set-JuicerBcdValue 'hypervisorlaunchtype' $v
                }
            }
        )
    }

    # --- Preferencias: tastes, both ways -----------------------------------

    $theme = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    @{
        Id = 'pref.oscuro'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Tema oscuro'
        What = 'Windows y las aplicaciones en modo oscuro.'
        Gain = 'Cuestión de gusto. En pantallas OLED gasta algo menos.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Registry'; Path = $theme; Name = 'AppsUseLightTheme'; Value = 0 }
            @{ Type = 'Registry'; Path = $theme; Name = 'SystemUsesLightTheme'; Value = 0 }
        )
        Off = @(
            @{ Type = 'Registry'; Path = $theme; Name = 'AppsUseLightTheme'; Value = 1 }
            @{ Type = 'Registry'; Path = $theme; Name = 'SystemUsesLightTheme'; Value = 1 }
        )
    }
    @{
        Id = 'pref.extensiones'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Mostrar las extensiones de archivo'
        What = 'El Explorador enseña la extensión de cada archivo (.exe, .pdf, .zip).'
        Gain = 'Ves que «factura.pdf» es en realidad «factura.pdf.exe»: protege de un engaño muy común.'
        Cost = 'Ninguno.'
        Actions = @(@{ Type = 'Registry'; Path = $adv; Name = 'HideFileExt'; Value = 0 })
        Off = @(@{ Type = 'Registry'; Path = $adv; Name = 'HideFileExt'; Value = 1 })
    }
    @{
        Id = 'pref.ocultos'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Mostrar archivos ocultos'
        What = 'El Explorador enseña archivos y carpetas ocultos, como AppData.'
        Gain = 'Llegas a partidas guardadas, configuraciones de juegos y mods sin escribir rutas.'
        Cost = 'Más archivos a la vista que conviene no tocar.'
        Actions = @(@{ Type = 'Registry'; Path = $adv; Name = 'Hidden'; Value = 1 })
        Off = @(@{ Type = 'Registry'; Path = $adv; Name = 'Hidden'; Value = 2 })
    }
    @{
        Id = 'pref.numlock'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Sesion'
        Title = 'Bloq Num activado al iniciar'
        What = 'El teclado numérico funciona desde la pantalla de inicio de sesión.'
        Gain = 'Escribes un PIN numérico sin pulsar antes Bloq Num.'
        Cost = 'Con el inicio rápido activado, algunos equipos no lo respetan en la pantalla de entrada. En portátiles sin teclado numérico separado, algunas letras escriben números: no lo actives ahí.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKU\.DEFAULT\Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Kind = 'String'; Value = '2' }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Kind = 'String'; Value = '2' }
        )
        Off = @(
            @{ Type = 'Registry'; Path = 'HKU\.DEFAULT\Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Kind = 'String'; Value = '0' }
            @{ Type = 'Registry'; Path = 'HKCU\Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Kind = 'String'; Value = '0' }
        )
    }
    @{
        Id = 'pref.finalizar'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = '«Finalizar tarea» en la barra de tareas'
        What = 'Añade «Finalizar tarea» al clic derecho de cada programa en la barra de tareas.'
        Gain = 'Cierras un juego colgado al momento, sin abrir el Administrador de tareas.'
        Cost = 'Ninguno.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 22631) { 'Necesita Windows 11 23H2 o posterior.' } }
        Actions = @(@{ Type = 'Registry'; Path = "$adv\TaskbarDeveloperSettings"; Name = 'TaskbarEndTask'; Value = 1 })
        Off = @(@{ Type = 'Registry'; Path = "$adv\TaskbarDeveloperSettings"; Name = 'TaskbarEndTask'; Value = 0 })
    }
    @{
        Id = 'pref.barra'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Barra de tareas alineada a la izquierda'
        What = 'Inicio y los iconos de la barra de tareas a la izquierda, como en Windows 10.'
        Gain = 'Cuestión de gusto: Inicio siempre en la esquina.'
        Cost = 'Ninguno.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 22000) { 'Sólo en Windows 11.' } }
        Actions = @(@{ Type = 'Registry'; Path = $adv; Name = 'TaskbarAl'; Value = 0 })
        Off = @(@{ Type = 'Registry'; Path = $adv; Name = 'TaskbarAl'; Value = 1 })
    }
    @{
        Id = 'pref.esteequipo'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'El Explorador abre en «Este equipo»'
        What = 'Al abrir el Explorador se ven tus unidades y carpetas en lugar de Inicio con los archivos recientes.'
        Gain = 'Llegas antes a tus discos y bibliotecas de juegos, y no se muestran tus archivos recientes al abrirlo.'
        Cost = 'Ninguno.'
        Actions = @(@{ Type = 'Registry'; Path = $adv; Name = 'LaunchTo'; Value = 1 })
        Off = @(@{ Type = 'Registry'; Path = $adv; Name = 'LaunchTo'; Delete = $true })
    }
    @{
        Id = 'pref.alttab'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Alt+Tab sólo con ventanas, sin pestañas de Edge'
        What = 'Alt+Tab enseña sólo las ventanas abiertas, no cada pestaña de Microsoft Edge por separado.'
        Gain = 'Vuelves al juego con un Alt+Tab, sin recorrer las pestañas del navegador.'
        Cost = 'Ninguno: las pestañas siguen en su ventana.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 19041) { 'Necesita Windows 10 20H1 o posterior.' } }
        Actions = @(@{ Type = 'Registry'; Path = $adv; Name = 'MultiTaskingAltTabFilter'; Value = 3 })
        Off = @(@{ Type = 'Registry'; Path = $adv; Name = 'MultiTaskingAltTabFilter'; Delete = $true })
    }
    @{
        Id = 'pref.galeria'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Explorador'
        Title = 'Sin «Galería» en el panel del Explorador'
        What = 'Quita «Galería» del panel izquierdo del Explorador de Windows 11.'
        Gain = 'Un panel más corto, con lo que usas.'
        Cost = 'Ninguno: tus imágenes siguen en su carpeta. Alguna actualización de Windows lo ha vuelto a mostrar; si pasa, vuelve a activarlo aquí.'
        Skip = { if ((Get-JuicerWindowsBuild) -lt 22621) { 'Sólo en Windows 11 22H2 o posterior.' } }
        Actions = @(@{ Type = 'Registry'; Path = 'HKCU\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}'; Name = 'System.IsPinnedToNameSpaceTree'; Value = 0 })
        Off = @(@{ Type = 'Registry'; Path = 'HKCU\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}'; Name = 'System.IsPinnedToNameSpaceTree'; Delete = $true })
    }
    @{
        Id = 'pref.pantallazo'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Pantallazo azul con detalles'
        What = 'El pantallazo azul enseña también los parámetros del error, en lugar de la cara triste.'
        Gain = 'Ayudan a buscar el fallo con precisión; el nombre del error ya sale sin esto. En la pantalla negra nueva de Windows 11 puede no notarse.'
        Cost = 'Ninguno.'
        Actions = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\CrashControl'; Name = 'DisplayParameters'; Value = 1 }
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\CrashControl'; Name = 'DisableEmoticon'; Value = 1 }
        )
        Off = @(
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\CrashControl'; Name = 'DisplayParameters'; Value = 0 }
            @{ Type = 'Registry'; Path = 'HKLM\SYSTEM\CurrentControlSet\Control\CrashControl'; Name = 'DisableEmoticon'; Value = 0 }
        )
    }
    @{
        Id = 'pref.detallado'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'Mensajes detallados al arrancar y apagar'
        What = 'En lugar de «Espere», Windows dice qué está haciendo al iniciar y cerrar sesión, arrancar y apagar.'
        Gain = 'Si un arranque o un apagado se eterniza, ves qué lo retiene.'
        Cost = 'Ninguno.'
        Actions = @(@{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'VerboseStatus'; Value = 1 })
        Off = @(@{ Type = 'Registry'; Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; Name = 'VerboseStatus'; Value = 0 })
    }
    @{
        Id = 'pref.rutaslargas'; Category = 'Preferencias'; Level = 0; Impact = 'Bajo'; Reboot = 'Reinicio'
        Title = 'Rutas de archivo largas'
        What = 'Permite a los programas que lo admiten usar rutas de más de 260 caracteres.'
        Gain = 'Los programas que lo admiten dejan de fallar con carpetas muy anidadas. El Explorador de Windows sigue con su límite: para descomprimir o mover mods, usa uno que lo admita, como 7-Zip.'
        Cost = 'Ninguno. Los programas antiguos siguen con su límite.'
        Actions = @(@{ Type = 'Registry'; Path = $fs; Name = 'LongPathsEnabled'; Value = 1 })
        Off = @(@{ Type = 'Registry'; Path = $fs; Name = 'LongPathsEnabled'; Value = 0 })
    }

    # --- Componentes: optional parts of Windows ----------------------------

    @{
        Id = 'comp.netfx3'; Category = 'Componentes'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = '.NET Framework 3.5'
        What = 'Instala .NET Framework 3.5 (incluye 2.0 y 3.0). Lo descarga Windows Update.'
        Gain = 'Juegos y programas antiguos, y algunos lanzadores, no arrancan sin él.'
        Cost = 'Unos 200 MB de disco.'
        Skip = { Get-JuicerFeatureSkip 'NetFx3' }
        Actions = @(@{ Type = 'Feature'; Name = 'NetFx3'; Enabled = $true })
        Off = @(@{ Type = 'Feature'; Name = 'NetFx3'; Enabled = $false })
    }
    @{
        Id = 'comp.directplay'; Category = 'Componentes'; Level = 0; Impact = 'Bajo'; Reboot = 'No'
        Title = 'DirectPlay (juegos antiguos)'
        What = 'Activa el componente heredado DirectPlay.'
        Gain = 'Juegos de antes de 2008 con multijugador por red (Age of Empires, Command & Conquer, Diablo II original…) lo necesitan para arrancar.'
        Cost = 'Ninguno. Si lo quitas, la carpeta «Componentes heredados» se queda activada, y no gasta nada.'
        Skip = { Get-JuicerFeatureSkip 'DirectPlay' }
        Actions = @(@{ Type = 'Feature'; Name = 'DirectPlay'; Enabled = $true })
        Off = @(@{ Type = 'Feature'; Name = 'DirectPlay'; Enabled = $false })
    }
    @{
        Id = 'comp.wsl'; Category = 'Componentes'; Level = 0; Impact = 'Bajo'; Reboot = 'Reinicio'; Ask = $true
        Title = 'Subsistema de Windows para Linux (WSL)'
        What = 'Activa WSL y la plataforma de máquina virtual que necesita WSL 2. Después, instala un Linux con «wsl --install».'
        Gain = 'Linux dentro de Windows, para programar o usar herramientas de Linux.'
        Cost = 'WSL 2 usa el hipervisor de Windows, con su coste en juegos. Si aplicaste «No arrancar el hipervisor de Windows» (Extremo), deshazlo antes y reinicia: con él puesto no funciona.'
        Skip = { Get-JuicerFeatureSkip 'Microsoft-Windows-Subsystem-Linux' }
        Actions = @(
            @{ Type = 'Feature'; Name = 'Microsoft-Windows-Subsystem-Linux'; Enabled = $true }
            @{ Type = 'Feature'; Name = 'VirtualMachinePlatform'; Enabled = $true }
        )
        Off = @(
            @{ Type = 'Feature'; Name = 'Microsoft-Windows-Subsystem-Linux'; Enabled = $false }
            @{ Type = 'Feature'; Name = 'VirtualMachinePlatform'; Enabled = $false }
        )
    }
    @{
        Id = 'comp.sandbox'; Category = 'Componentes'; Level = 0; Impact = 'Bajo'; Reboot = 'Reinicio'; Ask = $true
        Title = 'Espacio aislado de Windows (Sandbox)'
        What = 'Un Windows desechable en una ventana, para probar programas sospechosos sin que toquen el tuyo.'
        Gain = 'Abres ese instalador dudoso sin que toque tu sistema.'
        Cost = 'Tiene internet, y ve tu red y tu portapapeles. Usa el hipervisor, con su coste en juegos: si aplicaste «No arrancar el hipervisor de Windows» (Extremo), deshazlo antes y reinicia. Sólo en Pro, Enterprise y Education.'
        Skip = { Get-JuicerFeatureSkip 'Containers-DisposableClientVM' 'Necesita Windows Pro, Enterprise o Education.' }
        Actions = @(@{ Type = 'Feature'; Name = 'Containers-DisposableClientVM'; Enabled = $true })
        Off = @(@{ Type = 'Feature'; Name = 'Containers-DisposableClientVM'; Enabled = $false })
    }
    @{
        Id = 'comp.hyperv'; Category = 'Componentes'; Level = 0; Impact = 'Bajo'; Reboot = 'Reinicio'; Ask = $true
        Title = 'Hyper-V'
        What = 'Las máquinas virtuales de Microsoft.'
        Gain = 'Máquinas virtuales completas sin programas de terceros.'
        Cost = 'El hipervisor queda siempre activo: cuesta algo de rendimiento en juegos y algunos anti-trampas lo rechazan. Si aplicaste «No arrancar el hipervisor de Windows» (Extremo), deshazlo antes y reinicia. Sólo en Pro, Enterprise y Education.'
        Skip = { Get-JuicerFeatureSkip 'Microsoft-Hyper-V-All' 'Necesita Windows Pro, Enterprise o Education.' }
        Actions = @(@{ Type = 'Feature'; Name = 'Microsoft-Hyper-V-All'; Enabled = $true })
        Off = @(@{ Type = 'Feature'; Name = 'Microsoft-Hyper-V-All'; Enabled = $false })
    }

    # --- Apps: the Store apps are in Debloat.ps1, built per machine ----------

    New-JuicerAudioTweak
    New-JuicerTurboTweak
    New-JuicerOneDriveTweak
}

# --- What Win Juicer refuses to do -----------------------------------------
#
# Half of what "optimizers" do is placebo and the other half breaks something.
# These are the classics, and why they are not in the catalog.

function Get-JuicerMyths {
    @(
        @{ Title = 'Desactivar SysMain (Superfetch) o la precarga (Prefetch)'; Why = 'Precargan en RAM lo que usas a menudo, y en SSD también aceleran la apertura de programas. La memoria que ocupan se libera al instante si otro programa la pide. Si otro optimizador los apagó, Reparación los devuelve.' }
        @{ Title = 'Quitar el archivo de paginación'; Why = 'Aunque tengas 32 GB, Windows no puede comprometer memoria que no tiene dónde respaldar: los juegos se cierran con RAM libre. Tampoco hay volcados de memoria tras un pantallazo azul.' }
        @{ Title = 'Apagar la compresión de memoria'; Why = 'Comprimir una página en RAM es mucho más rápido que escribirla a disco. Apagarla sólo hace que pagine antes. Si otro optimizador la apagó, Reparación la devuelve.' }
        @{ Title = '«Liberar RAM» o vaciar la memoria en espera'; Why = 'La RAM libre es RAM desperdiciada: Windows usa la sobrante como caché y la cede al instante. Vaciarla obliga a leer de nuevo desde disco. Las herramientas que lo hacían corregían un fallo concreto de 2018 ya resuelto.' }
        @{ Title = 'Desactivar Microsoft Defender'; Why = 'Lo que Defender cuesta en juegos está en las cargas, y se resuelve con exclusiones de la carpeta de juegos (en Juegos), no apagando la protección de todo el equipo.' }
        @{ Title = 'Desactivar las mitigaciones de Spectre y Meltdown'; Why = 'En procesadores recientes buena parte de la protección es por hardware y suele costar poco; quitarla abre una vulnerabilidad real a cambio de casi nada.' }
        @{ Title = 'Desactivar Windows Update'; Why = 'No da rendimiento. Deja el equipo sin parches de seguridad ni drivers. El modo juego ya evita que se instalen drivers y que salgan avisos de reinicio mientras juegas.' }
        @{ Title = 'Borrar la caché de shaders'; Why = 'La siguiente partida tendrá tirones mientras cada shader se vuelve a compilar. Sólo tiene sentido si un juego concreto falla y su soporte lo pide.' }
        @{ Title = 'Forzar el HPET con bcdedit'; Why = '«useplatformclock» hace más lento cada acceso al reloj, y los juegos lo leen miles de veces por segundo. «useplatformtick», «disabledynamictick» y «tscsyncpolicy» circulan en las mismas guías, y Microsoft los documenta sólo para buscar fallos. Si otro programa los dejó puestos, Reparación los quita.' }
        @{ Title = 'Desactivar las optimizaciones de pantalla completa'; Why = 'En Windows 11, el modelo flip da la misma latencia que la pantalla completa exclusiva, con alt-tab instantáneo. Lo que sí activamos son las optimizaciones para juegos en ventana.' }
        @{ Title = 'Las claves «Games» de MMCSS (GPU Priority, Scheduling Category)'; Why = 'Sólo afectan a procesos que se registran en esa tarea del planificador multimedia, y casi ningún juego lo hace. Circulan en todas las guías sin una sola medición detrás.' }
        @{ Title = 'SystemResponsiveness y NetworkThrottlingIndex'; Why = 'Casi nunca se nota: Windows reserva el 20 % del procesador para tareas de fondo sólo cuando un programa usa su planificador multimedia. Y con descargas rápidas mientras suena audio puede haber chasquidos: ese límite de red existe para evitarlos. Está a la carta en Juegos («Reserva multimedia para segundo plano»), y no en ningún perfil.' }
        @{ Title = 'Win32PrioritySeparation y valores «mágicos» del planificador'; Why = 'Las cifras que circulan no vienen con mediciones. El planificador de Windows 11, con los procesadores híbridos, ya hace lo que esos valores pretenden.' }
        @{ Title = 'Limpiadores de registro'; Why = 'Un registro con claves de más no es más lento: Windows no lo lee entero. Borrar claves «sobrantes» sí puede romper programas.' }
        @{ Title = 'Quitar todas las apps de la Tienda de golpe'; Why = 'Se lleva la Calculadora, Fotos, la propia Tienda y la pila de Xbox que usan Game Pass y Game Bar; algunas no se pueden reinstalar sin la Tienda. Debloat quita app por app, dice qué es cada una, marca las que tu equipo necesita y, al deshacer, las reinstala vacías.' }
        @{ Title = 'Desactivar servicios en masa'; Why = 'Los servicios en manual no consumen nada hasta que algo los necesita. Desactivarlos en bloque rompe la impresora, el Bluetooth, el punto de acceso móvil o la Tienda sin ganar nada medible. Win Juicer sólo toca unos pocos, cada uno con su porqué, y la cola de impresión sólo si no tienes impresora.' }
        @{ Title = 'Apagar la hibernación «para ganar espacio»'; Why = 'Se lleva por delante el inicio rápido, y en un portátil, volver a donde estabas sin gastar batería. Si en un sobremesa estaba apagada, «Inicio rápido» la enciende con el archivo reducido, que ocupa la mitad.' }
        @{ Title = 'Cambiar de DNS «para bajar el ping»'; Why = 'El DNS sólo interviene al buscar la dirección del servidor, una vez al conectar. No toca ni un paquete de la partida. Win Juicer permite elegir DNS, pero para filtrar malware, anuncios o webs para adultos, o porque el de tu operador falle; no por el ping, ni por privacidad: las consultas viajan sin cifrar y tu operador puede seguir viéndolas.' }
        @{ Title = 'La moderación de interrupciones y el ahorro de energía del cable (EEE) «para bajar el ping»'; Why = 'Hablan de fracciones de milisegundo: despertar un cable de 1 Gb/s cuesta 0,017 ms. La excepción son algunas tarjetas Intel (I225 e I226) que se cortan: ahí lo primero es actualizar el driver, y Win Juicer avisa si ve los cortes.' }
        @{ Title = 'Paquetes gigantes (jumbo) o cambiar el MTU'; Why = 'Los paquetes de un juego son pequeños y no cambian con esto. Un valor que tu router no admita puede dar fallos difíciles de encontrar.' }
        @{ Title = 'Ajustes de TCP: autotuning, algoritmo de congestión, ECN o RSC'; Why = 'Son para descargas. Los shooters y casi todos los juegos competitivos usan UDP, y limitar el autotuning frena las descargas: si otro programa lo hizo, Reparación lo devuelve.' }
        @{ Title = 'Dar prioridad al juego con QoS o DSCP'; Why = 'En un PC de casa Windows no siempre pone la marca, y no hemos encontrado una medición que demuestre que ayude. Lo que sí se nota es que nadie esté descargando o subiendo archivos a la vez.' }
        @{ Title = 'Parar el servicio de wifi (WLAN AutoConfig) para que no busque redes'; Why = 'Quita las búsquedas, pero el wifi deja de conectarse solo y desaparece de Windows. Win Juicer pide algo parecido al driver sin apagar nada, si al vigilar tu red ve parones en casa.' }
        @{ Title = 'Desinstalar Microsoft Edge a la fuerza'; Why = 'Windows Update lo vuelve a instalar, y hay partes de Windows y programas que lo abren igualmente. Lo que cuesta de Edge son sus procesos de fondo, y eso se apaga en Segundo plano. En el Espacio Económico Europeo se puede desinstalar desde Configuración.' }
        @{ Title = 'Prioridad o afinidad de audiodg.exe («para bajar la latencia del audio»)'; Why = 'audiodg.exe es el motor de audio de Windows y ya corre con prioridad alta y sus hilos de mezcla se registran en el planificador multimedia. Subirla más, o fijarlo a un núcleo, no acorta el período de mezcla, que es lo que fija la latencia; fijar la afinidad sólo lo hace competir con el juego por ese núcleo. Lo que sí acorta el período es el ajuste «Audio de baja latencia», sólo si el driver lo admite.' }
        @{ Title = 'Desactivar el HPET (BIOS o Administrador de dispositivos) «para bajar la latencia»'; Why = 'Windows 11 elige solo el mejor reloj, y lo que cuesta es forzar el HPET (que Reparación quita), no tenerlo disponible. Desactivarlo no cambia ni el audio ni la latencia de forma medible: es otro valor mágico de foro.' }
        @{ Title = 'Desactivar IPv6 o Teredo'; Why = 'No da rendimiento, y Teredo es lo que usan el chat de grupo y el multijugador de Xbox para atravesar el router: sin él, «NAT estricta». Si otro optimizador apagó IPv6, Reparación lo devuelve.' }
        @{ Title = 'Desactivar Cortana por directiva en Windows 10 22H2'; Why = 'Cortana ya no está en la búsqueda de esa versión: no hay nada que apagar y no ahorra nada. Lo que sí quita lo de Bing en Inicio es el ajuste «Búsqueda de Inicio sin resultados web».' }
        @{ Title = 'Poner el procesador al 100 % mínimo con batería, o forzar el máximo rendimiento permanente en un portátil'; Why = 'Con batería, un procesador que nunca baja de frecuencia gasta la carga en horas y se calienta sin que el juego lo pida: tirones por temperatura y menos autonomía. Lo que sirve es rendir al máximo enchufado: el plan de Win Juicer lo hace y deja valores de ahorro moderados con batería, y el «Modo de energía» se aplica con el cargador puesto.' }
        @{ Title = 'Desactivar los servicios de Xbox, BITS u Optimización de distribución'; Why = 'Los de Xbox están en manual y no gastan nada hasta que algo los pide; BITS y Optimización de distribución trabajan sólo cuando hay descargas. Desactivados, Game Pass no inicia sesión, las partidas no se guardan en la nube y las descargas de la Tienda y de Windows Update se atascan. Si otro optimizador los desactivó, Reparación los devuelve.' }
        @{ Title = 'Apagar la detección de cuelgues de la gráfica (TdrLevel = 0)'; Why = 'No da rendimiento: sólo cambia qué pasa cuando la gráfica se cuelga. Con ella, el driver se recupera en dos segundos; sin ella, el PC se congela entero. Si una guía la dejó apagada, Reparación la devuelve.' }
        @{ Title = 'Reducir los procesos svchost (SvcHostSplitThresholdInKB)'; Why = 'Agrupar servicios en menos procesos baja el número del Administrador de tareas, no el consumo, y hace que un fallo en uno tumbe a los demás.' }
    )
}

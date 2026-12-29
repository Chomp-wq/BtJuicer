# A tweak is a list of actions. Every action can say whether it is already in
# place, capture what is there now, apply itself, and put back what it
# captured. Tweaks apply all-or-nothing, and the journal keeps the state from
# before Win Juicer first touched each setting, so undoing returns the machine
# to how it was, not to how it was the last time the tool ran.

$script:StartLabels = @{
    Disabled         = 'Deshabilitado'
    Manual           = 'Manual'
    Automatic        = 'Automático'
    AutomaticDelayed = 'Automático (inicio retrasado)'
    Boot             = 'Arranque'
    System           = 'Sistema'
}

# --- Storage ---------------------------------------------------------------

# A copy from the release (only those carry version.txt) running as administrator: what it loads and
# where it keeps its data is not up to something any program can set without asking for permission
# (WINJUICER_HOME, PSModulePath). A checkout, the tests and an unelevated process keep both.
$script:LockedDown = $null
function Test-JuicerLockedDown {
    if ($null -eq $script:LockedDown) {
        $script:LockedDown = [bool]($script:ModuleRoot -and (Test-Path -LiteralPath (Join-Path $script:ModuleRoot 'version.txt')) -and (Test-JuicerAdmin))
    }
    $script:LockedDown
}

# $env:PSModulePath with only the folders a normal user cannot write: Windows PowerShell looks in the
# user's Documents before its own modules, so a «NetAdapter» folder there would be loaded, as
# administrator, by the window and by the sign-in task. It filters the list instead of rebuilding it:
# PowerShell 7 needs its own folder and Windows PowerShell's.
function Get-JuicerSafeModulePath {
    param([string]$ModulePath = $env:PSModulePath, [string[]]$Roots = @())
    if ($Roots.Count -eq 0) {
        $windows = [Environment]::GetFolderPath('Windows')
        $Roots = @("$windows\System32\WindowsPowerShell", "$windows\SysWOW64\WindowsPowerShell", [Environment]::GetFolderPath('ProgramFiles'), [Environment]::GetFolderPath('ProgramFilesX86'), $PSHOME)
    }
    $good = @($Roots | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') + '\' })
    $keep = @(foreach ($p in ($ModulePath -split ';')) {
            $dir = $p.Trim().Trim('"')
            # «..» would leave the folder it starts with.
            if (-not $dir -or $dir -match '(^|[\\/])\.\.([\\/]|$)') { continue }
            $full = $dir.Replace('/', '\').TrimEnd('\') + '\'
            foreach ($g in $good) { if ($full.StartsWith($g, [StringComparison]::OrdinalIgnoreCase)) { $dir; break } }
        })
    $keep -join ';'
}

# Why the data folder must not be used (see Protect-JuicerHome); while there is a reason, nothing is
# read from it or written to it.
$script:HomeRefused = ''
$script:HomeOverrideNoted = $false

# «Necesito ayuda ahora» on its own, without administrator (WinJuicer.ps1 says so, and nobody else):
# nothing is written anywhere, not even the data folder, which would belong to whoever asked for it.
function Test-JuicerReadOnlyRun { $env:WINJUICER_SOLOLECTURA -eq '1' }

function Get-JuicerHome {
    if (Test-JuicerReadOnlyRun) { throw 'Sólo lectura: así no se usa la carpeta de datos de Win Juicer.' }
    if ($script:HomeRefused) { throw $script:HomeRefused }
    $h = $env:WINJUICER_HOME
    if ($h -and (Test-JuicerLockedDown)) {
        $h = ''
        if (-not $script:HomeOverrideNoted) {
            # Set first: the log asks for the home again.
            $script:HomeOverrideNoted = $true
            Write-JuicerLog 'WINJUICER_HOME no se tiene en cuenta: como administrador, Win Juicer sólo usa su propia carpeta de datos.'
        }
    }
    $default = -not $h
    if ($default) { $h = Join-Path $env:ProgramData 'WinJuicer' }
    if (-not (Test-Path -LiteralPath $h)) { New-Item -ItemType Directory -Path $h -Force | Out-Null }
    # The journal, the metrics and the scripts the tool later runs as administrator live here, and
    # ProgramData lets any user create and change files: only the real folder is locked down, once.
    if ($default -and -not $script:HomeProtected -and (Test-JuicerWindows) -and (Test-JuicerAdmin)) {
        # Set first: the log below asks for the home again.
        $script:HomeProtected = $true
        $script:HomeRefused = [string](Protect-JuicerHome $h)
    }
    # Asked again here: the log lines above come back through this same function, and one of them may
    # have been the one to find that the folder must not be used (the log swallows the error).
    if ($script:HomeRefused) { throw $script:HomeRefused }
    $h
}

# True when the folder's ACL is already what Protect-JuicerHome would set: no
# inheritance, owned by Administrators or SYSTEM, and nobody but them with a
# write permission (Users, Authenticated Users, Everyone). Setting the ACL on
# every start would rewrite security descriptors for no reason; it takes the
# ACL as a parameter so it can be tested without a Windows disk.
function Test-JuicerHomeAcl {
    param([Parameter(Mandatory)]$Acl)
    $sid = [Security.Principal.WellKnownSidType]
    $sidType = [Security.Principal.SecurityIdentifier]
    $admins = New-Object $sidType ($sid::BuiltinAdministratorsSid, $null)
    $system = New-Object $sidType ($sid::LocalSystemSid, $null)
    if (-not $Acl.AreAccessRulesProtected) { return $false }
    $owner = $Acl.GetOwner($sidType)
    if ($owner -ne $admins -and $owner -ne $system) { return $false }
    $rights = [Security.AccessControl.FileSystemRights]
    $write = $rights::Write -bor $rights::Delete -bor $rights::DeleteSubdirectoriesAndFiles -bor $rights::ChangePermissions -bor $rights::TakeOwnership
    $weak = @(
        (New-Object $sidType ($sid::BuiltinUsersSid, $null)),
        (New-Object $sidType ($sid::AuthenticatedUserSid, $null)),
        (New-Object $sidType ($sid::WorldSid, $null))
    )
    foreach ($rule in $Acl.GetAccessRules($true, $true, $sidType)) {
        if ($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { continue }
        if ($rule.IdentityReference -in $weak -and ($rule.FileSystemRights -band $write)) { return $false }
    }
    $true
}

# Whether a file or folder belongs to an account that is not Administrators, SYSTEM or the one Win
# Juicer runs as (with some policies, what an elevated administrator creates is his, not of the group).
# One that does not even let an administrator see whose it is counts as someone else's.
function Test-JuicerForeignOwner {
    param([Parameter(Mandatory)][string]$Path)
    $sid = [Security.Principal.WellKnownSidType]
    $sidType = [Security.Principal.SecurityIdentifier]
    try {
        $owner = (Get-Acl -LiteralPath $Path -ErrorAction Stop).GetOwner($sidType)
    } catch {
        if ($_.Exception.GetBaseException() -is [UnauthorizedAccessException]) { return $true }
        throw
    }
    foreach ($ours in (New-Object $sidType ($sid::BuiltinAdministratorsSid, $null)), (New-Object $sidType ($sid::LocalSystemSid, $null)), [Security.Principal.WindowsIdentity]::GetCurrent().User) {
        if ($owner -eq $ours) { return $false }
    }
    $true
}

# Owner and permissions of everything inside the folder, back to what the folder gives them: a file
# someone else left there could still be theirs to change. Folder by folder and never through a link:
# «icacls /T» would follow a junction out of here and change the permissions of whatever it points to.
# Win Juicer makes no folder links, so the ones found go (the link only, not what it points to).
function Reset-JuicerFolderContents {
    param([Parameter(Mandatory)][string]$Path)
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($Path)
    while ($queue.Count -gt 0) {
        $dir = [string]$queue.Dequeue()
        foreach ($sub in [IO.Directory]::GetDirectories($dir)) {
            if ([IO.File]::GetAttributes($sub) -band [IO.FileAttributes]::ReparsePoint) {
                [IO.Directory]::Delete($sub)
                Write-JuicerLog "Quitado un enlace que no era de Win Juicer: $sub"
            } else {
                $queue.Enqueue($sub)
            }
        }
        if ([IO.Directory]::GetFileSystemEntries($dir).Count -eq 0) { continue }
        # icacls takes the group by SID, so it works in any Windows language (takeown's /D answer is a
        # localized letter); /C keeps going past files it cannot change, /L acts on a link itself.
        [void](Invoke-JuicerNative 'icacls.exe' @("$dir\*", '/setowner', '*S-1-5-32-544', '/C', '/L', '/Q'))
        [void](Invoke-JuicerNative 'icacls.exe' @("$dir\*", '/reset', '/C', '/L', '/Q'))
    }
}

# Administrators and SYSTEM full control, Users read-only, no inheritance from ProgramData, and the
# same for what is inside. Any user can create this folder before Win Juicer does, and undoing writes
# to the registry, as administrator, whatever the journal in it says: a folder that belongs to someone
# else, with no journal of ours in it, is set aside with another name (nothing is deleted) and a new
# one is made. Does nothing when the ACL is already right (this runs on every start).
# Returns '' or, when the folder must not be used, why. Never throws; other failures go to the log.
function Protect-JuicerHome {
    param([Parameter(Mandatory)][string]$Path)
    $aside = ''
    try {
        # Before looking at the permissions: they would be those of the folder it points to, and
        # whoever owns the link can point it somewhere else later.
        if ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) {
            return "La carpeta de datos de Win Juicer ($Path) es un enlace a otra carpeta, y Win Juicer no la usa: escribiría como administrador donde diga ese enlace. Bórralo o cámbiale el nombre (lo que hay en la otra carpeta no se toca) y abre Win Juicer de nuevo."
        }
        $foreign = Test-JuicerForeignOwner $Path
        if (-not $foreign -and (Test-JuicerHomeAcl (Get-Acl -LiteralPath $Path -ErrorAction Stop))) { return '' }
        if ($foreign) {
            $journal = Join-Path $Path 'diario.json'
            if (-not (Test-Path -LiteralPath $journal) -or (Test-JuicerForeignOwner $journal)) {
                $aside = "$Path.ajeno-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"
                try {
                    [IO.Directory]::Move($Path, $aside)
                    # Without -Force: if someone made it again in between, it is not ours either.
                    New-Item -ItemType Directory -Path $Path -ErrorAction Stop | Out-Null
                } catch {
                    return "La carpeta de datos de Win Juicer ($Path) la creó otra cuenta de este PC y no se pudo apartar. Cierra los programas que la tengan abierta o cámbiale el nombre, y abre Win Juicer de nuevo. Error: $_"
                }
                $foreign = $false
            }
        }
        # Its owner could change the permissions back: ownership first.
        if ($foreign) { [void](Invoke-JuicerNative 'icacls.exe' @($Path, '/setowner', '*S-1-5-32-544', '/C', '/L', '/Q')) }
        $sid = [Security.Principal.WellKnownSidType]
        $admins = New-Object Security.Principal.SecurityIdentifier ($sid::BuiltinAdministratorsSid, $null)
        $system = New-Object Security.Principal.SecurityIdentifier ($sid::LocalSystemSid, $null)
        $users = New-Object Security.Principal.SecurityIdentifier ($sid::BuiltinUsersSid, $null)
        $rights = [Security.AccessControl.FileSystemRights]
        $inherit = [Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit
        $none = [Security.AccessControl.PropagationFlags]::None
        $allow = [Security.AccessControl.AccessControlType]::Allow
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetAccessRuleProtection($true, $false)
        $acl.SetOwner($admins)
        foreach ($full in $admins, $system) { $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule ($full, $rights::FullControl, $inherit, $none, $allow))) }
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule ($users, $rights::ReadAndExecute, $inherit, $none, $allow)))
        Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
        Reset-JuicerFolderContents $Path
    } catch {
        Write-JuicerLog "No se pudieron fijar los permisos de $Path`: $_"
    }
    if ($aside) {
        Write-JuicerLog "La carpeta de datos era de otra cuenta de este PC: apartada como $aside."
        try { [IO.File]::WriteAllText((Join-Path $Path 'carpeta-apartada.txt'), $aside, (New-Object Text.UTF8Encoding $false)) } catch { Write-JuicerLog "No se pudo anotar la carpeta apartada: $_" }
    }
    ''
}

# What to tell the person, once, when the data folder was set aside; '' otherwise. The note is a file
# because the folder may be secured in one process (or in the window's background) and told in another.
function Get-JuicerHomeNotice {
    $note = Join-Path (Get-JuicerHome) 'carpeta-apartada.txt'
    if (-not (Test-Path -LiteralPath $note)) { return '' }
    try {
        $aside = (Read-JuicerText $note).Trim()
        Remove-Item -LiteralPath $note -Force -ErrorAction Stop
        "La carpeta de datos de Win Juicer la había creado otra cuenta de este PC antes de que lo abrieras. Por seguridad no se ha usado nada de lo que tenía: está apartada, sin borrar, en $aside. Si tenías cambios de Win Juicer en este equipo, no saldrán en «Deshacer»."
    } catch {
        Write-JuicerLog "No se pudo leer la nota de la carpeta apartada: $_"
        ''
    }
}

# --- One process at a time ---------------------------------------------------
# The window, the console and the sign-in task can run at once, and each one saves a file by reading
# it whole, changing it and writing it whole: without a lock, the last one erases what the other added
# (an undo entry, for example). A file nobody else can open is the lock: Windows lets go of it if the
# process dies, and it needs no permissions of its own. Hold it only for read, change and save, never
# during a restore, winget, dism or a walk through folders:
#
#   $lock = Enter-JuicerLock 'diario'
#   try { read, change, save } catch { throw } finally { Exit-JuicerLock $lock }
#
# («catch { throw }» on purpose: the window's work runs with errors that do not stop, and there
# a failed save would go on to the next line, and apply a change without its way back.)
# Names in use: diario, frame-pacer, juegos, componentes, copia (the Program Files copy), revisiones.
$script:HeldLocks = @{}
$script:LockTimeoutSec = 15

# Asking again for a lock this runspace already has just counts (saving takes it on its own).
function Enter-JuicerLock {
    param([Parameter(Mandatory)][string]$Name, [int]$TimeoutSec = $script:LockTimeoutSec)
    $path = Join-Path (Get-JuicerHome) "$Name.lock"
    $held = $script:HeldLocks[$path]
    if ($held) { $held.Depth++; return $path }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $stream = $null
    while ($null -eq $stream) {
        try {
            $stream = New-Object IO.FileStream ($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        } catch {
            if ($_.Exception.GetBaseException() -isnot [IO.IOException]) { throw "Win Juicer no puede escribir en su carpeta de datos ($path): $_" }
            if ($watch.Elapsed.TotalSeconds -ge $TimeoutSec) { throw 'Otra copia de Win Juicer está guardando cambios. Espera un momento y vuelve a intentarlo.' }
            Start-Sleep -Milliseconds 50
        }
    }
    $script:HeldLocks[$path] = @{ Stream = $stream; Depth = 1 }
    $path
}

function Exit-JuicerLock {
    param([string]$Lock)
    $held = if ($Lock) { $script:HeldLocks[$Lock] } else { $null }
    if ($null -eq $held) { return }
    $held.Depth--
    if ($held.Depth -gt 0) { return }
    $script:HeldLocks.Remove($Lock)
    $held.Stream.Dispose()
}

# --- Reading and writing its files -------------------------------------------

# Whether an error is one that goes away on its own: the file open in another program (another copy
# of Win Juicer, an antivirus) or being swapped at that very moment.
function Test-JuicerFileBusy {
    param([Parameter(Mandatory)]$ErrorRecord)
    $why = $ErrorRecord.Exception.GetBaseException()
    $why -is [IO.IOException] -or $why -is [UnauthorizedAccessException]
}

# A text file whole, without getting in the way of whoever writes it (ReadAllText would make the swap
# of Write-JuicerTextAtomic fail). It insists for a moment when the file is busy, and then throws: a
# file that could not be read says nothing about what is in it, so it is not a damaged one.
function Read-JuicerText {
    param([Parameter(Mandatory)][string]$Path, [int]$Tries = 5)
    for ($n = 1; ; $n++) {
        try {
            $stream = New-Object IO.FileStream ($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
            try {
                $reader = New-Object IO.StreamReader ($stream, [Text.Encoding]::UTF8)
                return $reader.ReadToEnd()
            } finally {
                $stream.Dispose()
            }
        } catch {
            if ($n -ge $Tries -or -not (Test-JuicerFileBusy $_)) { throw }
            Start-Sleep -Milliseconds 100
        }
    }
}

# A file that reads but holds nonsense, set aside next to it as .dañado: the next save would write
# over it and lose any chance to recover it. Text is what was read: if the file is another by now,
# someone has already saved a good one.
function Move-JuicerDamagedFile {
    param([Parameter(Mandatory)][string]$Path, [AllowEmptyString()][string]$Text)
    try {
        if ((Read-JuicerText $Path) -ceq $Text) { Move-Item -LiteralPath $Path -Destination "$Path.dañado" -Force -ErrorAction Stop }
    } catch {
        Write-JuicerLog "No se pudo apartar ${Path}: $_"
    }
}

function Get-JuicerJournalPath { Join-Path (Get-JuicerHome) 'diario.json' }

# One previous file is kept: past a megabyte the log becomes registro.1.log.
function Write-JuicerLog {
    param([string]$Message)
    if (Test-JuicerReadOnlyRun) { Write-Verbose $Message; return }
    try {
        $path = Join-Path (Get-JuicerHome) 'registro.log'
        if ((Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -gt 1MB) {
            Move-Item -LiteralPath $path -Destination (Join-Path (Get-JuicerHome) 'registro.1.log') -Force
        }
        $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}{2}' -f (Get-Date), $Message, [Environment]::NewLine
        [IO.File]::AppendAllText($path, $line, (New-Object Text.UTF8Encoding $false))
    } catch {
        Write-Verbose "No se pudo escribir el registro: $_"
    }
}

# ConvertFrom-Json gives PSCustomObjects in Windows PowerShell 5.1, which has no
# -AsHashtable; the engine works on hashtables throughout.
function ConvertTo-JuicerHashtable {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $h = @{}
        foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = ConvertTo-JuicerHashtable $p.Value }
        return $h
    }
    if ($InputObject -is [System.Collections.IList]) {
        $a = New-Object System.Collections.ArrayList
        foreach ($i in $InputObject) { [void]$a.Add((ConvertTo-JuicerHashtable $i)) }
        return , $a.ToArray()
    }
    $InputObject
}

# The previous good journal, kept by every save, and where a corrupt one is
# set aside when the copy is restored.
function Get-JuicerJournalBackupPath { Join-Path (Get-JuicerHome) 'diario.1.json' }
function Get-JuicerJournalAsidePath { Join-Path (Get-JuicerHome) 'diario.dañado.json' }

# The text of a journal as data. Throws when it is not one: an empty file, «null» or «{}» parse
# without a complaint, and taking them for a journal with nothing in it would lose the good copy.
function ConvertFrom-JuicerJournalText {
    param([AllowEmptyString()][AllowNull()][string]$Text)
    $data = $Text | ConvertFrom-Json
    if ($null -eq $data -or $null -eq $data.PSObject.Properties['Entries'] -or $null -eq $data.Entries) { throw 'el fichero está vacío o no tiene la lista de cambios.' }
    $data
}

# Whether a file holds a journal that can be read. Never throws.
function Test-JuicerJournalFile {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        [void](ConvertFrom-JuicerJournalText (Read-JuicerText $Path))
        $true
    } catch {
        $false
    }
}

# Why the last read failed: 'Dañado' (what it holds is not a journal), 'Ocupado' (it could not be
# read now, which says nothing about what it holds) or '' when it read fine.
$script:JournalReadKind = ''

function Read-JuicerJournal {
    $path = Get-JuicerJournalPath
    $list = New-Object System.Collections.ArrayList
    $script:JournalReadKind = ''
    if (-not (Test-Path -LiteralPath $path)) { return , $list }
    try {
        $text = Read-JuicerText $path
    } catch {
        $script:JournalReadKind = 'Ocupado'
        throw "No se pudo leer el diario de cambios ($path): puede que lo esté usando otro programa. Eso no quiere decir que esté mal. Espera un momento y vuelve a intentarlo. Error: $_"
    }
    try {
        $data = ConvertFrom-JuicerJournalText $text
    } catch {
        $script:JournalReadKind = 'Dañado'
        # The copy that every save leaves behind is the way out: say so, where it is, and how.
        $hint = if (Test-JuicerJournalFile (Get-JuicerJournalBackupPath)) { " Hay una copia del diario anterior (diario.1.json) y se puede restaurar. Ábrelo de nuevo: Win Juicer te ofrecerá recuperarlo (o usa Deshacer en el menú de la consola)." } else { '' }
        throw "El diario de cambios está dañado ($path). No lo borres: guarda el estado original de cada ajuste.$hint Error: $_"
    }
    foreach ($e in @($data.Entries)) {
        $h = ConvertTo-JuicerHashtable $e
        # An empty entry, left by a version that took a damaged journal for a good one.
        if ($h -isnot [hashtable]) { continue }
        $acts = New-Object System.Collections.ArrayList
        foreach ($a in @($h.Actions)) { if ($null -ne $a) { [void]$acts.Add($a) } }
        $h.Actions = $acts
        [void]$list.Add($h)
    }
    , $list
}

# The journal for screens that must keep working when it cannot be read: an empty list, with the
# reason in $script:JournalReadError (null when it read fine; $script:JournalReadKind tells a
# damaged journal from a busy one). Never throws.
$script:JournalReadError = $null
function Read-JuicerJournalSafe {
    $script:JournalReadError = $null
    try {
        Read-JuicerJournal
    } catch {
        $script:JournalReadError = "$_"
        Write-JuicerLog "Diario ilegible: $_"
        , (New-Object System.Collections.ArrayList)
    }
}

# Windows PowerShell 5.1's ConvertTo-Json writes an array that came out of a
# function as {"value": [...], "Count": n}, which would quietly corrupt every
# captured list. This writer only knows the shapes the journal uses, and sorts
# keys so the file diffs cleanly.
function ConvertTo-JuicerJson {
    param($Value)
    $sb = New-Object System.Text.StringBuilder
    Add-JuicerJsonValue $sb $Value 0
    $sb.ToString()
}

function ConvertTo-JuicerJsonString {
    param([string]$Text)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Text.ToCharArray()) {
        switch ($ch) {
            '"' { [void]$sb.Append('\"') }
            '\' { [void]$sb.Append('\\') }
            default {
                if ([int]$ch -lt 0x20) { [void]$sb.AppendFormat('\u{0:x4}', [int]$ch) } else { [void]$sb.Append($ch) }
            }
        }
    }
    [void]$sb.Append('"')
    $sb.ToString()
}

function Add-JuicerJsonValue {
    param([System.Text.StringBuilder]$Sb, $Value, [int]$Depth)
    if ($Depth -gt 32) { throw 'Estructura demasiado profunda para el diario.' }
    $inner = '  ' * ($Depth + 1)
    $outer = '  ' * $Depth
    if ($null -eq $Value) { [void]$Sb.Append('null'); return }
    if ($Value -is [bool]) { [void]$Sb.Append($(if ($Value) { 'true' } else { 'false' })); return }
    if ($Value -is [string] -or $Value -is [char] -or $Value -is [guid] -or $Value -is [enum]) {
        [void]$Sb.Append((ConvertTo-JuicerJsonString ([string]$Value))); return
    }
    if ($Value -is [datetime]) { [void]$Sb.Append((ConvertTo-JuicerJsonString $Value.ToString('s'))); return }
    $code = [int][Type]::GetTypeCode($Value.GetType())
    if ($code -ge 5 -and $code -le 15) {
        [void]$Sb.Append(([IFormattable]$Value).ToString($null, [Globalization.CultureInfo]::InvariantCulture)); return
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $h = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) { $h[$p.Name] = $p.Value }
        $Value = $h
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = @($Value.Keys | Sort-Object)
        if ($keys.Count -eq 0) { [void]$Sb.Append('{}'); return }
        [void]$Sb.Append("{`n")
        for ($i = 0; $i -lt $keys.Count; $i++) {
            [void]$Sb.Append($inner).Append((ConvertTo-JuicerJsonString ([string]$keys[$i]))).Append(': ')
            Add-JuicerJsonValue $Sb $Value[$keys[$i]] ($Depth + 1)
            if ($i -lt $keys.Count - 1) { [void]$Sb.Append(',') }
            [void]$Sb.Append("`n")
        }
        [void]$Sb.Append($outer).Append('}')
        return
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = @(foreach ($x in $Value) { , $x })
        if ($items.Count -eq 0) { [void]$Sb.Append('[]'); return }
        [void]$Sb.Append("[`n")
        for ($i = 0; $i -lt $items.Count; $i++) {
            [void]$Sb.Append($inner)
            Add-JuicerJsonValue $Sb $items[$i] ($Depth + 1)
            if ($i -lt $items.Count - 1) { [void]$Sb.Append(',') }
            [void]$Sb.Append("`n")
        }
        [void]$Sb.Append($outer).Append(']')
        return
    }
    [void]$Sb.Append((ConvertTo-JuicerJsonString ([string]$Value)))
}

# Write-then-swap: a power cut or a crash must never leave half a file. UTF-8 without BOM, the
# temp file next to the target so the swap is on one volume, with a name of its own (two copies of
# Win Juicer may save at once) and written through to the disk before the swap: Windows keeps the
# new name safe on its own, but not what the file holds.
function Write-JuicerTextAtomic {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text, [int]$Tries = 5)
    if (-not $script:TempSwept) { $script:TempSwept = $true; Clear-JuicerStaleTemp }
    $tmp = "$Path.$PID.$([guid]::NewGuid().ToString('N').Substring(0, 8)).tmp"
    try {
        [byte[]]$bytes = (New-Object Text.UTF8Encoding $false).GetBytes($Text)
        $stream = New-Object IO.FileStream ($tmp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        } finally {
            $stream.Dispose()
        }
        for ($n = 1; ; $n++) {
            try {
                # Looked at every time: a swap that fails halfway can leave the target gone.
                # ([NullString] because PowerShell hands .NET an empty string for $null.)
                if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [IO.File]::Move($tmp, $Path) }
                break
            } catch {
                if ($n -ge $Tries -or -not (Test-JuicerFileBusy $_)) { throw }
                Start-Sleep -Milliseconds 100
            }
        }
    } catch {
        # Thrown again on purpose: see Enter-JuicerLock.
        throw
    } finally {
        # If the target is gone, the temp file is the only copy left: it stays.
        if ((Test-Path -LiteralPath $tmp) -and (Test-Path -LiteralPath $Path)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

# Temp files a process that died left in the data folder, a day later. One whose target is missing
# is not touched: it is the only copy there is.
$script:TempSwept = $false
function Clear-JuicerStaleTemp {
    param([datetime]$Now = (Get-Date))
    try {
        foreach ($f in [IO.Directory]::GetFiles((Get-JuicerHome), '*.tmp')) {
            # (The «*.tmp» of .NET Framework also gives «.tmpalgo».)
            if ($f -notmatch '\.tmp$') { continue }
            $target = $f -replace '(\.\d+\.[0-9a-f]{8})?\.tmp$', ''
            if ((Test-Path -LiteralPath $target) -and ($Now - [IO.File]::GetLastWriteTime($f)).TotalHours -gt 24) { [IO.File]::Delete($f) }
        }
    } catch {
        Write-Verbose "Restos de guardados sin borrar: $_"
    }
}

# Before each save, the journal as it is now (if it reads fine) becomes diario.1.json, so
# a damaged file or a bad write always leaves one step back. A corrupt current file is
# never copied over the good backup: it is kept aside as diario.dañado.json.
function Save-JuicerJournal {
    param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.IList]$Entries)
    $path = Get-JuicerJournalPath
    $text = ConvertTo-JuicerJson @{ Version = 1; Entries = $Entries }
    $lock = Enter-JuicerLock 'diario'
    try {
        if (Test-Path -LiteralPath $path) {
            try {
                $current = Read-JuicerText $path
                $good = $true
                try { [void](ConvertFrom-JuicerJournalText $current) } catch { $good = $false }
                if ($good -and $current -cne $text) { Write-JuicerTextAtomic (Get-JuicerJournalBackupPath) $current }
                if (-not $good -and $current) { [IO.File]::Copy($path, (Get-JuicerJournalAsidePath), $true) }
            } catch {
                Write-JuicerLog "No se pudo guardar la copia del diario: $_"
            }
        }
        Write-JuicerTextAtomic $path $text
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# Puts diario.1.json back as the journal. The current file, if there is one, is moved
# aside as diario.dañado.json first (nothing is deleted). Ok is false, with the reason,
# when there is no usable copy. A current journal that reads fine is left as it is, because the
# copy is one step older and would lose the last change; -Force replaces it all the same.
function Restore-JuicerJournal {
    param([switch]$Force)
    $path = Get-JuicerJournalPath
    $backup = Get-JuicerJournalBackupPath
    $aside = Get-JuicerJournalAsidePath
    $lock = $null
    try {
        $lock = Enter-JuicerLock 'diario'
        if (-not $Force -and (Test-Path -LiteralPath $path)) {
            try {
                $n = (Read-JuicerJournal).Count
                return @{ Ok = $true; Entries = $n; Message = 'El diario se lee bien: no hace falta restaurarlo.' }
            } catch {
                # Busy is not damaged: it is not set aside for that.
                if ($script:JournalReadKind -eq 'Ocupado') { return @{ Ok = $false; Entries = 0; Message = "$_" } }
            }
        }
        if (-not (Test-JuicerJournalFile $backup)) {
            return @{ Ok = $false; Entries = 0; Message = 'No hay una copia utilizable del diario (diario.1.json).' }
        }
        $text = Read-JuicerText $backup
        if (Test-Path -LiteralPath $path) { Move-Item -LiteralPath $path -Destination $aside -Force -ErrorAction Stop }
        Write-JuicerTextAtomic $path $text
        # Not @(…): the journal comes back as one list, and @() would count it as one.
        $n = (Read-JuicerJournal).Count
    } catch {
        Write-JuicerLog "No se pudo restaurar el diario: $_"
        return @{ Ok = $false; Entries = 0; Message = "No se pudo restaurar el diario: $_" }
    } finally {
        Exit-JuicerLock $lock
    }
    Write-JuicerLog "Diario restaurado desde diario.1.json ($n entradas); el anterior queda en diario.dañado.json."
    @{ Ok = $true; Entries = $n; Message = "Diario restaurado desde la copia anterior ($(Format-JuicerCount $n 'cambio guardado' 'cambios guardados')). El de antes queda aparte en $aside." }
}

function Get-JuicerJournalEntry {
    param([System.Collections.IList]$Journal, [string]$Id)
    foreach ($e in $Journal) { if ($e.Id -eq $Id) { return $e } }
    $null
}

# How things are before a tweak changes them, into the journal. Only the first capture of each
# setting is kept. Recipe is every setting the tweak is made of now, the ones already in place
# included: it tells what Windows undid later from what a newer version, or a new network card, adds
# to the same tweak (Get-JuicerDrift). Returns what Remove-JuicerNewCaptures needs to take it back;
# Conflict says why nothing may be applied ('' when it may).
function Add-JuicerJournalCaptures {
    param([Parameter(Mandatory)][hashtable]$Tweak, [Parameter(Mandatory)][object[]]$Captures, [Parameter(Mandatory)][string[]]$Recipe)
    $r = @{ Conflict = ''; Added = @(); Existed = $false; Title = $null; Recipe = $null }
    $lock = Enter-JuicerLock 'diario'
    try {
        $journal = Read-JuicerJournal
        $entry = Get-JuicerJournalEntry $journal $Tweak.Id
        if ($null -eq $entry) {
            $entry = @{
                Id = $Tweak.Id; Title = $Tweak.Title; Category = $Tweak.Category; Reboot = $Tweak.Reboot
                AppliedAt = (Get-Date).ToString('s'); Actions = (New-Object System.Collections.ArrayList)
            }
            [void]$journal.Add($entry)
        } else {
            $r.Existed = $true; $r.Title = $entry.Title; $r.Recipe = $entry.Recipe
            # One id can take different values (the DNS provider): the title says
            # the latest, the captures keep the original.
            $entry.Title = $Tweak.Title
        }
        # A game's cap set with one engine is never set again through another on top: the journal keeps
        # the first capture only, so undo would take one limiter away and leave the other for good. It
        # happens when the engine it was set with does not answer for a moment (NVAPI after a driver
        # restart) and the other one is there.
        foreach ($c in @($Captures | Where-Object { $_.Type -eq 'FpsLimit' })) {
            $old = @($entry.Actions | Where-Object { $_.Id -eq $c.Id }) | Select-Object -First 1
            if ($old -and $old.Backend -and $c.Backend -and $old.Backend -ne $c.Backend) {
                $names = @{ nvidia = 'el driver de NVIDIA'; rtss = 'RivaTuner' }
                $was = if ($names[[string]$old.Backend]) { $names[[string]$old.Backend] } else { [string]$old.Backend }
                $now = if ($names[[string]$c.Backend]) { $names[[string]$c.Backend] } else { [string]$c.Backend }
                $r.Conflict = "El ritmo de $($c.Exe) está puesto con $was, y ahora sólo responde ${now}: no se pone otro encima, que quedarían dos. Cuando $was vuelva a responder (al reiniciar, o tras actualizar el driver), se puede poner de nuevo; si cambiaste de motor a propósito, quita el ritmo de este juego y vuelve a ponerlo."
                return $r
            }
        }
        foreach ($c in $Captures) {
            $had = @($entry.Actions | Where-Object { $_ -and (Get-JuicerPlainCaptureId $_.Id) -eq $c.Id })
            if ($had.Count -gt 0) {
                # The same setting of two accounts of this PC is two settings: each one goes back to its own.
                if (-not $c.Sid -or @($had | Where-Object { -not $_.Sid -or $_.Sid -eq $c.Sid }).Count -gt 0) { continue }
                $c.Id = "$($c.Id)@$($c.Sid)"
            }
            [void]$entry.Actions.Add($c)
            $r.Added += $c.Id
        }
        $entry.Recipe = @($Recipe)
        Save-JuicerJournal $journal
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    $r
}

# The other way round, when the tweak could not be applied: out goes what Add-JuicerJournalCaptures
# put in, except what is still changed (Unrestored), which would have no way back without it.
function Remove-JuicerNewCaptures {
    param([Parameter(Mandatory)][string]$TweakId, [Parameter(Mandatory)][hashtable]$Added, [string[]]$Unrestored = @())
    $lock = Enter-JuicerLock 'diario'
    try {
        $journal = Read-JuicerJournal
        $entry = Get-JuicerJournalEntry $journal $TweakId
        if ($null -eq $entry) { return }
        $keep = New-Object System.Collections.ArrayList
        foreach ($a in $entry.Actions) { if ($Added.Added -notcontains $a.Id -or $Unrestored -contains $a.Id) { [void]$keep.Add($a) } }
        $entry.Actions = $keep
        if ($Added.Existed) { $entry.Title = $Added.Title }
        if ($Added.Recipe) { $entry.Recipe = @($Added.Recipe) } else { $entry.Remove('Recipe') }
        if ($keep.Count -eq 0) { $journal.Remove($entry) }
        Save-JuicerJournal $journal
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# Takes settings that are already as they were out of a tweak's entry (the entry goes with its last
# one). The journal is read again here: putting things back can take minutes (winget, a Windows
# feature), and what another copy of Win Juicer noted meanwhile must stay.
function Remove-JuicerJournalCaptures {
    param([Parameter(Mandatory)][string]$TweakId, [string[]]$CaptureIds = @())
    $lock = Enter-JuicerLock 'diario'
    try {
        $journal = Read-JuicerJournal
        $entry = Get-JuicerJournalEntry $journal $TweakId
        if ($null -eq $entry) { return }
        $keep = New-Object System.Collections.ArrayList
        foreach ($a in $entry.Actions) { if ($CaptureIds -notcontains [string]$a.Id) { [void]$keep.Add($a) } }
        $entry.Actions = $keep
        # What another account still has changed is still part of it.
        $still = @($keep | ForEach-Object { Get-JuicerPlainCaptureId $_.Id })
        $out = @($CaptureIds | ForEach-Object { Get-JuicerPlainCaptureId $_ } | Where-Object { $still -notcontains $_ })
        if ($entry.Recipe) { $entry.Recipe = @($entry.Recipe | Where-Object { $out -notcontains [string]$_ -and $out -notcontains ([string]$_ -replace '#\d+$', '') }) }
        if ($keep.Count -eq 0) { $journal.Remove($entry) }
        Save-JuicerJournal $journal
    } catch {
        throw
    } finally {
        Exit-JuicerLock $lock
    }
}

# --- What Windows does not allow -----------------------------------------------
# An action marked Optional may be refused by some versions of Windows. It is asked once for each
# build: without remembering the answer, the tweak would look half applied for ever.

function Get-JuicerRefusedPath { Join-Path (Get-JuicerHome) 'negado.json' }

# @{ '<action id>' = '<build>' }. Never throws.
function Read-JuicerRefused {
    try {
        $path = Get-JuicerRefusedPath
        if (Test-Path -LiteralPath $path) {
            $h = ConvertTo-JuicerHashtable ((Read-JuicerText $path) | ConvertFrom-Json)
            if ($h -is [hashtable]) { return $h }
        }
    } catch {
        Write-Verbose "Sin leer lo que Windows no dejó cambiar: $_"
    }
    @{}
}

function Test-JuicerRefused {
    param([Parameter(Mandatory)][string]$Id)
    $h = Read-JuicerRefused
    $h.ContainsKey($Id) -and [string]$h[$Id] -eq [string](Get-JuicerWindowsBuild)
}

function Save-JuicerRefused {
    param([Parameter(Mandatory)][string]$Id)
    try {
        $h = Read-JuicerRefused
        $h[$Id] = [string](Get-JuicerWindowsBuild)
        Write-JuicerTextAtomic (Get-JuicerRefusedPath) (ConvertTo-JuicerJson $h)
    } catch {
        Write-JuicerLog "No se pudo recordar lo que Windows no deja cambiar: $_"
    }
}

# --- Whose settings they are --------------------------------------------------
#
# HKCU is whoever Win Juicer runs with, and that is not always the person at the screen: UAC can be
# answered with somebody else's account (what the content protection's own guide recommends), and
# Windows 11's administrator protection uses a hidden one. Then:
#   - What belongs to a user is not applied: it would go to the other account (Get-JuicerSkipReason).
#   - Each change of a user keeps the SID of whose it is (Sid), and undoing it goes to that account
#     (HKU\<sid>) and not to the one running. Those from before Sid are undone as always.
# When it cannot be told, or it is the same account, everything is as if none of this existed.

# @{ Known; Mismatch; Me; MySid; SessionSid; Error }. Mismatch is @{ Me; Session }, the names, or null.
# Never throws: Error says why it could not be told.
function Get-JuicerAccountState {
    $a = $null
    try {
        $read = (Get-JuicerBackend).Account
        if ($read) { $a = & $read }
    } catch {
        Write-Verbose "Sin saber con qué cuenta se ejecuta: $_"
    }
    if ($a) { return $a }
    @{ Known = $false; Mismatch = $null; Me = ''; MySid = ''; SessionSid = ''; Error = '' }
}

# The SID HKCU is written with, or ''. It asks nothing about the session: that is slower.
function Get-JuicerMySid {
    try {
        $read = (Get-JuicerBackend).MySid
        if ($read) { return [string](& $read) }
    } catch {
        Write-Verbose "Sin el SID de esta cuenta: $_"
    }
    ''
}

# Why nothing of the user's can be put in place from here; '' when it can.
function Get-JuicerAccountReason {
    $mm = (Get-JuicerAccountState).Mismatch
    if (-not $mm) { return '' }
    "Es cosa de tu usuario, y Win Juicer está abierto con los permisos de otra cuenta ($($mm.Me)): iría a esa cuenta, no a la tuya."
}

# The account of the tasks that start with the person's session: in another one's they would never start.
function Get-JuicerTaskUser {
    $why = Get-JuicerAccountReason
    if ($why) { throw $why }
    [Security.Principal.WindowsIdentity]::GetCurrent().Name
}

# The custom actions that change something of one user only, by their key.
$script:UserCustoms = @('audiolatencia', 'wifiescaneo', 'onedrive')

# Whether an action, or a capture from the journal, is of one user and not of the whole PC.
function Test-JuicerUserAction {
    param([Parameter(Mandatory)]$Action)
    switch ($Action.Type) {
        { $_ -in 'Registry', 'RegistryToken' } { return ([string]$Action.Path -like 'HKCU\*') }
        'Spi' { return $true }
        'Custom' { return ($script:UserCustoms -contains [string]$(if ($Action.CustomKey) { $Action.CustomKey } else { $Action.Key })) }
    }
    $false
}

function Test-JuicerUserTweak {
    param([Parameter(Mandatory)][hashtable]$Tweak)
    try {
        $actions = Resolve-JuicerActions $Tweak
        foreach ($a in @($actions) + @($Tweak.Off)) { if ($a -and (Test-JuicerUserAction $a)) { return $true } }
    } catch {
        # Its actions cannot be read here: whoever goes on with it finds the same, and says so.
        Write-Verbose "Sin leer las acciones de $($Tweak.Id): $_"
    }
    $false
}

# «EQUIPO\cuenta» of a SID, or what is known of it.
function Get-JuicerAccountName {
    param([string]$Sid)
    try {
        $name = [string](& (Get-JuicerBackend).SidName $Sid)
        if ($name) { return $name }
    } catch {
        Write-Verbose "Sin el nombre de ${Sid}: $_"
    }
    $dir = Get-JuicerProfileFolder $Sid
    if ($dir) { return ($dir -split '[\\/]')[-1] }
    'otra persona de este PC'
}

$script:ProfileListKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'

# The folder of an account (C:\Users\…), or ''.
function Get-JuicerProfileFolder {
    param([string]$Sid)
    if (-not $Sid) { return '' }
    $p = Read-JuicerReg "$script:ProfileListKey\$Sid" 'ProfileImagePath'
    if ($p -and [string]$p.Value) { return [Environment]::ExpandEnvironmentVariables([string]$p.Value).TrimEnd('\') }
    ''
}

# Whether an account is no longer on this PC: its profile has been deleted, and its settings with it.
# (Windows adds .bak when it could not load it: it is still there.)
function Test-JuicerAccountGone {
    param([Parameter(Mandatory)][string]$Sid)
    (Test-JuicerRegKey $script:ProfileListKey) -and -not (Test-JuicerRegKey "$script:ProfileListKey\$Sid") -and -not (Test-JuicerRegKey "$script:ProfileListKey\$Sid.bak")
}

# Where a path of HKCU is when it belongs to the account Sid; '' when that account has no session open
# and Windows does not have its registry loaded. Anything else is given back as it is.
function Get-JuicerAccountPath {
    param([Parameter(Mandatory)][string]$Path, [string]$Sid)
    if (-not $Sid -or $Path -notlike 'HKCU\*' -or -not (Test-JuicerOtherAccount @{ Sid = $Sid })) { return $Path }
    $sub = $Path.Substring(5)
    $hive = "HKU\$Sid"
    # Software\Classes is a file of its own, loaded next to the other.
    if ($sub -eq 'Software\Classes' -or $sub -like 'Software\Classes\*') {
        $hive += '_Classes'
        $sub = $sub.Substring('Software\Classes'.Length).TrimStart('\')
    }
    if (-not (Test-JuicerRegKey $hive)) { return '' }
    "$hive\$sub".TrimEnd('\')
}

# Whether a capture is of an account other than the one running. Not, when either is not known.
function Test-JuicerOtherAccount {
    param([Parameter(Mandatory)]$Capture)
    if (-not $Capture.Sid) { return $false }
    $me = Get-JuicerMySid
    [bool]($me -and [string]$Capture.Sid -ne $me)
}

# Where to write what a capture gives back. '' when there is nowhere any more, because that account is
# gone. Throws, so that the change stays in the journal, when it is there but its registry is not loaded.
function Get-JuicerCapturePath {
    param([Parameter(Mandatory)]$Capture)
    $p = Get-JuicerAccountPath $Capture.Path $Capture.Sid
    if ($p) { return $p }
    if (Test-JuicerAccountGone $Capture.Sid) {
        Write-JuicerLog "$($Capture.Path)\$($Capture.Name) sin devolver: esa cuenta ya no está en este PC"
        return ''
    }
    throw "Es de la cuenta «$(Get-JuicerAccountName $Capture.Sid)», y Windows sólo deja cambiarlo mientras tiene la sesión abierta. Entra en Windows con ella y, sin cerrar su sesión, vuelve a deshacerlo."
}

# Windows' animations of another account. There is no way to change them from here, but that account
# can on its own, with no permission: once they are as before, there is nothing left to undo.
# UserPreferencesMask is where Windows keeps them: a bit for each setting from 0x1000 on, two by two.
function Assert-JuicerOtherSpi {
    param([Parameter(Mandatory)]$Capture)
    $path = Get-JuicerAccountPath 'HKCU\Control Panel\Desktop' $Capture.Sid
    if (-not $path -and (Test-JuicerAccountGone $Capture.Sid)) {
        Write-JuicerLog "$($Capture.Id) sin devolver: esa cuenta ya no está en este PC"
        return
    }
    $bit = [int](([int64]$Capture.Get - 0x1000) / 2)
    $mask = if ($path) { Read-JuicerReg $path 'UserPreferencesMask' } else { $null }
    if ($mask -and $mask.Kind -eq 'Binary' -and $bit -ge 0) {
        [byte[]]$bytes = ConvertTo-JuicerRegValue 'Binary' $mask.Value
        $at = [int][Math]::Floor($bit / 8)
        if ($at -lt $bytes.Count) {
            $now = ($bytes[$at] -band (1 -shl ($bit % 8))) -ne 0
            if ($now -eq [bool]$Capture.Old) { return }
        }
    }
    throw "Las animaciones de Windows son de la cuenta «$(Get-JuicerAccountName $Capture.Sid)» y sólo se cambian desde ella. Entra con esa cuenta y pon «$(if ($Capture.Old) { 'Activado' } else { 'Desactivado' })» en Configuración > Accesibilidad > Efectos visuales > Efectos de animación (en Windows 10, Accesibilidad > Pantalla > Mostrar animaciones en Windows). Después, vuelve a deshacerlo: sale de la lista."
}

# OneDrive of another account: installing it here would install it for the wrong one, but that account
# can on its own. True when it is there again, or there is no account left to give it back to.
function Test-JuicerOtherOneDrive {
    param([Parameter(Mandatory)]$Capture)
    $path = Get-JuicerAccountPath 'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe' $Capture.Sid
    if (-not $path) { return (Test-JuicerAccountGone $Capture.Sid) }
    Test-JuicerRegKey $path
}

# The id of a setting without the account Add-JuicerJournalCaptures may have added to it.
function Get-JuicerPlainCaptureId {
    param([string]$Id)
    $Id -replace '@S-1-[\d-]+$', ''
}

# Whether what is in place of an entry is in the account it was applied in. Only asked under a mismatch.
function Test-JuicerEntryInPlace {
    param([Parameter(Mandatory)][hashtable]$Tweak, [Parameter(Mandatory)]$Entry)
    $sid = [string](@($Entry.Actions | Where-Object { $_ -and $_.Sid }) | Select-Object -First 1).Sid
    $actions = Resolve-JuicerActions $Tweak
    if ($actions.Count -eq 0) { return $false }
    foreach ($a in $actions) {
        $look = $a
        if ($sid -and (Test-JuicerUserAction $a)) {
            # What only that account can tell is taken for good: it is what was left there.
            if ($a.Type -eq 'Spi' -and (Test-JuicerOtherAccount @{ Sid = $sid })) { continue }
            if ($a.Path) {
                $look = $a.Clone()
                $look.Path = Get-JuicerAccountPath $a.Path $sid
                if (-not $look.Path) { return $false }
            }
        }
        if (-not (Test-JuicerAction $look)) { return $false }
    }
    $true
}

# The account a change of the journal belongs to («EQUIPO\cuenta»), for the lists; '' when it is of the
# whole PC, of the account running or from before it was kept.
function Get-JuicerEntryAccount {
    param([Parameter(Mandatory)]$Entry)
    $c = @($Entry.Actions | Where-Object { $_ -and (Test-JuicerOtherAccount $_) }) | Select-Object -First 1
    if ($c) { Get-JuicerAccountName $c.Sid } else { '' }
}

# Writes down whose the changes from before Sid are, when there is no doubt: Win Juicer runs with the
# account of the session, and the setting is still changed in it. One that reads as it was before is
# left alone: it may be of another account. Returns how many. Called each time Win Juicer opens.
function Update-JuicerJournalOwner {
    $account = Get-JuicerAccountState
    if (-not $account.Known -or $account.Mismatch -or -not $account.MySid) { return 0 }
    $missing = { param($List) @($List | ForEach-Object { $_.Actions } | Where-Object { $_ -and -not $_.Sid -and $_.Type -ne 'Custom' -and (Test-JuicerUserAction $_) }) }
    $seen = Read-JuicerJournal
    if (@(& $missing $seen).Count -eq 0) { return 0 }
    $n = 0
    $lock = Enter-JuicerLock 'diario'
    try {
        $journal = Read-JuicerJournal
        foreach ($c in @(& $missing $journal)) {
            $same = switch ($c.Type) {
                'Registry' { Test-JuicerRegValueEqual (Read-JuicerReg $c.Path $c.Name) $c.Old }
                'RegistryToken' { [string](Get-JuicerTokenValue (ConvertFrom-JuicerTokenString (Get-JuicerRegString (Read-JuicerReg $c.Path $c.Name))) $c.Token) -eq [string]$c.OldToken }
                default { [bool](& (Get-JuicerBackend).SpiGet $c.Get) -eq [bool]$c.Old }
            }
            if (-not $same) { $c.Sid = [string]$account.MySid; $n++ }
        }
        if ($n -gt 0) { Save-JuicerJournal $journal }
    } catch {
        # Thrown again on purpose: see Enter-JuicerLock.
        throw
    } finally {
        Exit-JuicerLock $lock
    }
    if ($n -gt 0) { Write-JuicerLog "Diario: apuntada la cuenta de $n cambios de usuario" }
    $n
}

# %LOCALAPPDATA% of the person at the screen: where the scripts of their tasks are, whoever runs this.
function Get-JuicerPersonalFolder {
    $a = Get-JuicerAccountState
    if ($a.Mismatch) {
        $dir = Get-JuicerProfileFolder $a.SessionSid
        if ($dir) { return "$dir\AppData\Local" }
    }
    [Environment]::GetFolderPath('LocalApplicationData')
}

# The script a task of Win Juicer runs (Name, the file it is called), or File when the task does not say:
# the task may be of another account, and its script is in that one's folder.
function Get-JuicerTaskScript {
    param($Task, [Parameter(Mandatory)][string]$File)
    $name = ($File -split '[\\/]')[-1]
    foreach ($a in @($Task | Where-Object { $_ } | ForEach-Object { $_.Actions })) {
        $m = [regex]::Match([string]$a.Arguments, '-File\s+"(?<f>[^"]+)"')
        if ($m.Success -and ($m.Groups['f'].Value -split '[\\/]')[-1] -eq $name) { return $m.Groups['f'].Value }
    }
    $File
}

# The desktop of the person at the screen: with another account's permissions, its own desktop is one
# nobody looks at. Theirs, wherever they have it (OneDrive moves it); if it is not found, everybody's.
function Get-JuicerDesktopFolder {
    $own = [Environment]::GetFolderPath('Desktop')
    $a = Get-JuicerAccountState
    if (-not $a.Mismatch) { return $own }
    try {
        $dir = Get-JuicerProfileFolder $a.SessionSid
        $moved = Get-JuicerRegString (Read-JuicerReg "HKU\$($a.SessionSid)\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" 'Desktop')
        $list = @()
        if ($moved -and $dir) { $list += [regex]::Replace($moved, '(?i)%USERPROFILE%', $dir.Replace('$', '$$')) }
        if ($dir) { $list += "$dir\Desktop" }
        if ($env:PUBLIC) { $list += "$env:PUBLIC\Desktop" }
        foreach ($p in $list) { if (Test-Path -LiteralPath $p -PathType Container) { return $p } }
    } catch {
        Write-JuicerLog "Sin encontrar el escritorio de la sesión: $_"
    }
    $own
}

# --- Actions ---------------------------------------------------------------

function Get-JuicerDesiredReg {
    param($Action)
    $kind = if ($Action.Kind) { $Action.Kind } else { 'DWord' }
    @{ Kind = $kind; Value = $Action.Value }
}

# "A=1;B=2;" strings, as used by DirectX per-app and global GPU preferences.
function ConvertFrom-JuicerTokenString {
    param([string]$Text)
    $d = [ordered]@{}
    if ($Text) {
        foreach ($part in $Text.Split(';')) {
            if ($part -match '^\s*([^=]+?)\s*=(.*)$') { $d[$Matches[1]] = $Matches[2] }
        }
    }
    $d
}

function ConvertTo-JuicerTokenString {
    param([System.Collections.IDictionary]$Tokens)
    -join @($Tokens.Keys | ForEach-Object { '{0}={1};' -f $_, $Tokens[$_] })
}

function Get-JuicerTokenValue {
    param([System.Collections.IDictionary]$Tokens, [string]$Token)
    foreach ($k in @($Tokens.Keys)) { if ($k -eq $Token) { return $Tokens[$k] } }
    $null
}

function Set-JuicerTokenValue {
    param([System.Collections.IDictionary]$Tokens, [string]$Token, $Value)
    foreach ($k in @($Tokens.Keys)) { if ($k -eq $Token) { $Tokens.Remove($k) } }
    if ($null -ne $Value) { $Tokens[$Token] = [string]$Value }
}

function Get-JuicerRegString {
    param($Reg)
    if ($null -eq $Reg -or $Reg.Kind -notin 'String', 'ExpandString') { return '' }
    [string]$Reg.Value
}

function Get-JuicerMissingKeys {
    param([string]$Path)
    $missing = New-Object System.Collections.ArrayList
    $p = $Path.TrimEnd('\')
    while ($p.Contains('\') -and -not (Test-JuicerRegKey $p)) {
        [void]$missing.Insert(0, $p)
        $p = Get-JuicerRegParent $p
    }
    , ([string[]]$missing.ToArray())
}

function Remove-JuicerCreatedKeys {
    param($Keys)
    $list = @($Keys | Where-Object { $_ })
    for ($i = $list.Count - 1; $i -ge 0; $i--) {
        [void](& (Get-JuicerBackend).KeyDelete $list[$i])
    }
}

function ConvertTo-JuicerExclusionPath {
    param([string]$Path)
    $Path.Trim().TrimEnd('\').ToLowerInvariant()
}

# Static DNS servers of an interface, as Windows keeps them: a comma (older
# builds: space) separated list in NameServer, empty when they come from DHCP.
# Windows 11 24H2 and Server 2025 fill the rest of the value with zeros, which reach .NET as part
# of the text: without cutting there, the last server never matches.
function Get-JuicerDnsServers {
    param([Parameter(Mandatory)][string]$Interface)
    $out = @{}
    foreach ($family in @(@('V4', 'Tcpip'), @('V6', 'Tcpip6'))) {
        $v = Read-JuicerReg "HKLM\SYSTEM\CurrentControlSet\Services\$($family[1])\Parameters\Interfaces\$Interface" 'NameServer'
        $out[$family[0]] = [string[]]@((Get-JuicerRegString $v).Split([char]0)[0] -split '[,\s]+' | Where-Object { $_ })
    }
    $out
}

function Test-JuicerListEqual {
    param($A, $B)
    $x = @($A | Where-Object { $_ })
    $y = @($B | Where-Object { $_ })
    if ($x.Count -ne $y.Count) { return $false }
    for ($i = 0; $i -lt $x.Count; $i++) { if ([string]$x[$i] -ne [string]$y[$i]) { return $false } }
    $true
}

function Get-JuicerActionId {
    param([Parameter(Mandatory)]$Action, [string]$TweakId)
    switch ($Action.Type) {
        'Registry' { return ('Reg|{0}|{1}' -f $Action.Path, $Action.Name).ToLowerInvariant() }
        'RegistryToken' { return ('Tok|{0}|{1}|{2}' -f $Action.Path, $Action.Name, $Action.Token).ToLowerInvariant() }
        'Service' { return ('Svc|{0}' -f $Action.Name).ToLowerInvariant() }
        'Spi' { return ('Spi|{0}' -f [uint32]$Action.Set) }
        'Task' { return ('Task|{0}|{1}' -f $Action.Path, $Action.Name).ToLowerInvariant() }
        'DefenderExclusion' { return 'Def|' + (ConvertTo-JuicerExclusionPath $Action.Path) }
        'Appx' { return ('Appx|{0}' -f $Action.Name).ToLowerInvariant() }
        'Dns' { return ('Dns|{0}' -f $Action.Interface).ToLowerInvariant() }
        'Feature' { return ('Feat|{0}' -f $Action.Name).ToLowerInvariant() }
        'FpsLimit' { return ('Fps|{0}' -f $Action.Exe).ToLowerInvariant() }
        'NvSetting' { return ('Nv|{0}|{1:X8}' -f $Action.Exe, [uint32]$Action.Id).ToLowerInvariant() }
        'Custom' { return ('Custom|{0}|{1}' -f $TweakId, $Action.Key) }
    }
    throw "Tipo de acción desconocido: $($Action.Type)"
}

# What the journal's Recipe calls this action: its id and, when the same setting is written another
# way than it used to be, the number of that way (Rev). Without it a corrected value would look like
# one that Windows changed. The captures keep the plain id: undo goes back to the very first state.
function Get-JuicerRecipeId {
    param([Parameter(Mandatory)]$Action, [string]$TweakId)
    $id = Get-JuicerActionId $Action $TweakId
    if ($Action.Rev) { '{0}#{1}' -f $id, $Action.Rev } else { $id }
}

function Format-JuicerRegValue {
    param($Reg)
    if ($null -eq $Reg) { return '(no existe)' }
    $v = ConvertTo-JuicerRegValue $Reg.Kind $Reg.Value
    switch ($Reg.Kind) {
        'DWord' { if ($v -gt 255) { return ('{0} (0x{0:X})' -f $v) } else { return "$v" } }
        'MultiString' { return ('"' + ($v -join '", "') + '"') }
        { $_ -in 'Binary', 'None' } { return (($v | ForEach-Object { '{0:X2}' -f $_ }) -join ' ') }
        default { return ('"{0}"' -f $v) }
    }
}

function Format-JuicerAction {
    param([Parameter(Mandatory)]$Action)
    if ($Action.Label) { return $Action.Label }
    switch ($Action.Type) {
        'Registry' {
            $name = if ($Action.Name -eq '') { '(predeterminado)' } else { $Action.Name }
            if ($Action.Delete) { return "Borrar $($Action.Path)\$name" }
            return '{0}\{1} = {2}' -f $Action.Path, $name, (Format-JuicerRegValue (Get-JuicerDesiredReg $Action))
        }
        'RegistryToken' { return '{0}\{1}: {2}={3}' -f $Action.Path, $Action.Name, $Action.Token, $Action.Value }
        'Service' { return 'Servicio {0}: {1}' -f $Action.Name, $script:StartLabels[$Action.Start] }
        'Spi' { return 'SystemParametersInfo 0x{0:X}: {1}' -f [uint32]$Action.Set, $Action.Value }
        'Task' { return 'Tarea programada {0}{1}: {2}' -f $Action.Path, $Action.Name, $(if ($Action.Enabled) { 'habilitada' } else { 'deshabilitada' }) }
        'DefenderExclusion' { return "Exclusión de Microsoft Defender: $($Action.Path)" }
        'Appx' { return "Quitar la app $($Action.Name)" }
        'Dns' {
            $all = @(@($Action.V4) + @($Action.V6) | Where-Object { $_ })
            $what = if ($all.Count -eq 0) { 'automático (DHCP)' } else { $all -join ', ' }
            return "DNS de $($Action.Adapter): $what"
        }
        'Feature' { return 'Característica de Windows {0}: {1}' -f $Action.Name, $(if ($Action.Enabled) { 'activada' } else { 'desactivada' }) }
        'FpsLimit' {
            $by = @{ nvidia = 'driver de NVIDIA'; rtss = 'RivaTuner' }[[string](& (Get-JuicerBackend).FpsBackend)]
            $fps = if ($Action.Exact -gt 0 -and $by -eq 'RivaTuner') { $Action.Exact } else { $Action.Fps }
            return 'Frame pacer de {0}: {1} FPS ({2:N3} ms por fotograma){3}' -f $Action.Exe, $fps, (1000 / [Math]::Max(1, $fps)), $(if ($by) { ", $by" } else { '' })
        }
        'NvSetting' { return '{0}, perfil de NVIDIA de {1}' -f $Action.Label, $Action.Exe }
    }
    "$($Action.Type) $($Action.Key)"
}

function Test-JuicerAction {
    param([Parameter(Mandatory)]$Action)
    $b = Get-JuicerBackend
    switch ($Action.Type) {
        'Registry' {
            $cur = Read-JuicerReg $Action.Path $Action.Name
            if ($Action.Ok) { return [bool](& $Action.Ok $cur) }
            if ($Action.Delete) { return ($null -eq $cur) }
            return (Test-JuicerRegValueEqual $cur (Get-JuicerDesiredReg $Action))
        }
        'RegistryToken' {
            $tokens = ConvertFrom-JuicerTokenString (Get-JuicerRegString (Read-JuicerReg $Action.Path $Action.Name))
            return ((Get-JuicerTokenValue $tokens $Action.Token) -eq [string]$Action.Value)
        }
        'Service' {
            $cur = & $b.SvcRead $Action.Name
            if ($null -eq $cur) { return $true }
            if ($Action.Ok) { return [bool](& $Action.Ok $cur) }
            return ($cur.Start -eq $Action.Start)
        }
        'Spi' { return ([bool](& $b.SpiGet $Action.Get) -eq [bool]$Action.Value) }
        'Task' {
            $t = & $b.TaskRead $Action.Path $Action.Name
            if ($null -eq $t -or [bool]$t.Enabled -eq [bool]$Action.Enabled) { return $true }
            return ([bool]$Action.Optional -and (Test-JuicerRefused (Get-JuicerActionId $Action)))
        }
        'DefenderExclusion' {
            $want = ConvertTo-JuicerExclusionPath $Action.Path
            foreach ($p in (& $b.DefList)) { if ((ConvertTo-JuicerExclusionPath $p) -eq $want) { return $true } }
            return $false
        }
        'Appx' { return ($null -eq (& $b.AppxRead $Action.Name)) }
        'Dns' {
            $cur = Get-JuicerDnsServers $Action.Interface
            return ((Test-JuicerListEqual $cur.V4 $Action.V4) -and (Test-JuicerListEqual $cur.V6 $Action.V6))
        }
        'Feature' {
            $f = & $b.FeatRead $Action.Name
            if ($null -eq $f) { return $true }
            return ([bool]$f.Enabled -eq [bool]$Action.Enabled)
        }
        'FpsLimit' {
            $f = & $b.FpsRead $Action.Exe
            if ($null -eq $f) { return $true }
            if ($f.Backend -eq 'rtss' -and $Action.Exact -gt 0) { return ([Math]::Abs([double]$f.Exact - [double]$Action.Exact) -lt 0.005) }
            return ([int]$f.Fps -eq [int]$Action.Fps)
        }
        'NvSetting' {
            # Without an NVIDIA driver there is nothing to set: done.
            $f = & $b.NvRead $Action.Exe $Action.Id
            if ($null -eq $f) { return $true }
            return ($null -ne $f.Value -and [uint32]$f.Value -eq [uint32]$Action.Value)
        }
        'Custom' { return [bool](& $Action.Test) }
    }
    throw "Tipo de acción desconocido: $($Action.Type)"
}

function Save-JuicerActionState {
    param([Parameter(Mandatory)]$Action, [string]$TweakId)
    $b = Get-JuicerBackend
    $c = @{ Type = $Action.Type; Id = (Get-JuicerActionId $Action $TweakId) }
    switch ($Action.Type) {
        'Registry' {
            $c.Path = $Action.Path; $c.Name = $Action.Name
            $c.Old = ConvertTo-JuicerStoredRegValue (Read-JuicerReg $Action.Path $Action.Name)
            $c.CreatedKeys = Get-JuicerMissingKeys $Action.Path
        }
        'RegistryToken' {
            $cur = Read-JuicerReg $Action.Path $Action.Name
            $c.Path = $Action.Path; $c.Name = $Action.Name; $c.Token = $Action.Token
            $c.ValueExisted = ($null -ne $cur)
            $c.OldToken = Get-JuicerTokenValue (ConvertFrom-JuicerTokenString (Get-JuicerRegString $cur)) $Action.Token
            $c.CreatedKeys = Get-JuicerMissingKeys $Action.Path
        }
        'Service' {
            $cur = & $b.SvcRead $Action.Name
            $c.Name = $Action.Name; $c.Exists = ($null -ne $cur)
            if ($cur) { $c.Start = $cur.Start; $c.Running = [bool]$cur.Running }
            if ($Action.StartNow) { $c.StartNow = $true }
        }
        'Spi' {
            $c.Get = [uint32]$Action.Get; $c.Set = [uint32]$Action.Set
            $c.Old = [bool](& $b.SpiGet $Action.Get)
        }
        'Task' {
            $t = & $b.TaskRead $Action.Path $Action.Name
            $c.Path = $Action.Path; $c.Name = $Action.Name; $c.Exists = ($null -ne $t)
            if ($t) { $c.Enabled = [bool]$t.Enabled }
        }
        'DefenderExclusion' {
            $c.Path = $Action.Path
            $c.Existed = Test-JuicerAction $Action
        }
        'Appx' {
            $a = & $b.AppxRead $Action.Name
            $c.Name = $Action.Name; $c.StoreId = [string]$Action.StoreId; $c.Exists = ($null -ne $a)
            if ($a) { $c.Installed = [bool]$a.Installed; $c.Provisioned = [bool]$a.Provisioned }
        }
        'Dns' {
            $cur = Get-JuicerDnsServers $Action.Interface
            $c.Interface = $Action.Interface; $c.Adapter = $Action.Adapter
            $c.V4 = $cur.V4; $c.V6 = $cur.V6
        }
        'Feature' {
            $f = & $b.FeatRead $Action.Name
            $c.Name = $Action.Name; $c.Exists = ($null -ne $f)
            if ($f) { $c.Enabled = [bool]$f.Enabled }
        }
        'FpsLimit' {
            $f = & $b.FpsRead $Action.Exe
            if ($null -eq $f) { throw 'No hay con qué aplicar el frame pacer en este equipo.' }
            $c.Exe = $Action.Exe; $c.Backend = $f.Backend; $c.Old = $f.Fps; $c.OldExact = [double]$f.Exact; $c.Existed = [bool]$f.Existed
        }
        'NvSetting' {
            $f = & $b.NvRead $Action.Exe $Action.Id
            $c.Exe = $Action.Exe; $c.SettingId = [uint32]$Action.Id; $c.Old = $(if ($f) { $f.Value } else { $null })
        }
        'Custom' {
            $c.TweakId = $TweakId; $c.CustomKey = $Action.Key
            $c.State = & $Action.Capture
        }
    }
    # Whose account it is: undoing it from another one must not write there (Get-JuicerCapturePath).
    if (Test-JuicerUserAction $Action) {
        $sid = Get-JuicerMySid
        if ($sid) { $c.Sid = $sid }
    }
    $c
}

# Whether a program with this .exe name is open now (false when the backend
# cannot tell).
function Test-JuicerGameRunning {
    param([string]$Exe)
    $b = Get-JuicerBackend
    if (-not $Exe -or -not $b.ProcRunning) { return $false }
    try { [bool](& $b.ProcRunning $Exe) } catch { Write-JuicerLog "No se pudo ver si $Exe está abierto: $_"; $false }
}

# The last line of defence: a game's frame pacer or driver profile is never
# written while that game runs. The driver hands a running game the new
# values at once, and changing its sync or its frame queue under it can
# freeze it or crash it. The frame pacer waits for the game to close (see
# Add-JuicerPacerPending); anything else that gets here stops with a reason.
function Assert-JuicerGameClosed {
    param($Action)
    if ($Action.Type -notin 'FpsLimit', 'NvSetting') { return }
    if (Test-JuicerGameRunning $Action.Exe) {
        throw "$($Action.Exe) está abierto: Win Juicer no toca el perfil de un juego en marcha, porque podría congelarlo. Ciérralo y vuelve a intentarlo."
    }
}

function Invoke-JuicerAction {
    param([Parameter(Mandatory)]$Action, [Parameter(Mandatory)]$Capture)
    $b = Get-JuicerBackend
    Assert-JuicerGameClosed $Action
    switch ($Action.Type) {
        'Registry' {
            if ($Action.Delete) { Remove-JuicerReg $Action.Path $Action.Name; return }
            $d = Get-JuicerDesiredReg $Action
            Write-JuicerReg $Action.Path $Action.Name $d.Kind $d.Value
        }
        'RegistryToken' {
            $tokens = ConvertFrom-JuicerTokenString (Get-JuicerRegString (Read-JuicerReg $Action.Path $Action.Name))
            Set-JuicerTokenValue $tokens $Action.Token $Action.Value
            Write-JuicerReg $Action.Path $Action.Name 'String' (ConvertTo-JuicerTokenString $tokens)
        }
        'Service' {
            if (-not $Capture.Exists) { return }
            & $b.SvcWrite $Action.Name $Action.Start
            if ($Action.Start -eq 'Disabled' -and $Capture.Running) {
                # Best effort: the start type is what matters after a reboot.
                try { & $b.SvcStop $Action.Name } catch { Write-JuicerLog "No se pudo detener $($Action.Name): $_" }
            }
            # The start type alone does nothing until the next restart: what says it needs none starts it now.
            if ($Action.StartNow -and -not $Capture.Running) {
                try { & $b.SvcStart $Action.Name } catch { Write-JuicerLog "No se pudo arrancar $($Action.Name) ahora; arrancará con Windows: $_" }
            }
        }
        'Spi' { & $b.SpiSet $Action.Set ([bool]$Action.Value) }
        'Task' {
            # The one that keeps the content protection is not switched off by any path of Win Juicer.
            if (-not $Action.Enabled -and $Action.Name -eq $script:ShieldTask -and (Test-JuicerShield)) { throw 'Es la tarea que mantiene la protección contra contenido adulto: no se desactiva desde aquí.' }
            if ($Capture.Exists) { & $b.TaskWrite $Action.Path $Action.Name ([bool]$Action.Enabled) }
        }
        'DefenderExclusion' { & $b.DefAdd $Action.Path }
        'Appx' { if ($Capture.Exists) { & $b.AppxRemove $Action.Name } }
        'Dns' {
            # With the content protection on, the DNS is its: nothing else changes it.
            if (Test-JuicerShield) { throw 'La protección contra contenido adulto fija el DNS de este equipo: no se puede cambiar.' }
            & $b.DnsSet $Action.Interface ([string[]]@($Action.V4)) ([string[]]@($Action.V6))
        }
        'Feature' { if ($Capture.Exists) { & $b.FeatSet $Action.Name ([bool]$Action.Enabled) } }
        'FpsLimit' {
            if ($Capture.Backend -eq 'nvidia') { Backup-JuicerNvProfilesOnce }
            & $b.FpsWrite $Action.Exe $Action.Fps $Capture.Backend -Exact ([double]$Action.Exact)
        }
        'NvSetting' { Backup-JuicerNvProfilesOnce; & $b.NvWrite $Action.Exe $Action.Id $Action.Value }
        'Custom' { & $Action.Apply $Capture.State }
    }
}

# What there is to tell about something that did go back, but not quite as it was. Undo-JuicerTweak
# empties it before and gives it after.
$script:RestoreNotes = @()

function Restore-JuicerActionState {
    param([Parameter(Mandatory)]$Capture)
    $b = Get-JuicerBackend
    $c = $Capture
    Assert-JuicerGameClosed $c
    switch ($c.Type) {
        'Registry' {
            # Journals from earlier versions keep a browser policy that is also one of the content
            # protection's: undoing that change does not take away the protection's.
            if ((Test-JuicerShield) -and @(Get-JuicerShieldPolicies (Get-JuicerShieldLevel) | Where-Object { $_.Path -eq $c.Path -and $_.Name -eq $c.Name }).Count -gt 0) {
                Write-JuicerLog "$($c.Path)\$($c.Name) sin tocar: lo fija la protección contra contenido adulto"
                return
            }
            $path = Get-JuicerCapturePath $c
            if (-not $path) { return }
            if ($null -eq $c.Old) { Remove-JuicerReg $path $c.Name } else { Write-JuicerReg $path $c.Name $c.Old.Kind $c.Old.Value }
            Remove-JuicerCreatedKeys @($c.CreatedKeys | Where-Object { $_ } | ForEach-Object { Get-JuicerAccountPath $_ $c.Sid })
        }
        'RegistryToken' {
            $path = Get-JuicerCapturePath $c
            if (-not $path) { return }
            $cur = Read-JuicerReg $path $c.Name
            $tokens = ConvertFrom-JuicerTokenString (Get-JuicerRegString $cur)
            Set-JuicerTokenValue $tokens $c.Token $c.OldToken
            $text = ConvertTo-JuicerTokenString $tokens
            if ($text -eq '' -and -not $c.ValueExisted) {
                Remove-JuicerReg $path $c.Name
            } elseif ($null -ne $cur -or $text -ne '') {
                Write-JuicerReg $path $c.Name 'String' $text
            }
            Remove-JuicerCreatedKeys @($c.CreatedKeys | Where-Object { $_ } | ForEach-Object { Get-JuicerAccountPath $_ $c.Sid })
        }
        'Service' {
            if (-not $c.Exists) { return }
            $cur = & $b.SvcRead $c.Name
            if ($null -eq $cur) { return }
            if ($cur.Start -ne $c.Start) { & $b.SvcWrite $c.Name $c.Start }
            if ($c.Running -and -not $cur.Running) {
                try { & $b.SvcStart $c.Name } catch { Write-JuicerLog "No se pudo arrancar $($c.Name): $_" }
            }
            if ($c.StartNow -and -not $c.Running -and $cur.Running) {
                try { & $b.SvcStop $c.Name } catch { Write-JuicerLog "No se pudo detener $($c.Name): $_" }
            }
        }
        'Spi' { if (Test-JuicerOtherAccount $c) { Assert-JuicerOtherSpi $c } else { & $b.SpiSet $c.Set ([bool]$c.Old) } }
        # Gone since (the program that made it was uninstalled): nothing to put back.
        'Task' {
            # Undoing an old change of the start-up list does not switch off the content protection's task.
            if (-not $c.Enabled -and $c.Name -eq $script:ShieldTask -and (Test-JuicerShield)) {
                Write-JuicerLog "Tarea $($c.Name) sin tocar: mantiene la protección contra contenido adulto"
                return
            }
            if ($c.Exists -and $null -ne (& $b.TaskRead $c.Path $c.Name)) { & $b.TaskWrite $c.Path $c.Name ([bool]$c.Enabled) }
        }
        'DefenderExclusion' { if (-not $c.Existed) { & $b.DefRemove $c.Path } }
        'Appx' {
            if (-not $c.Exists) { return }
            # Gone, or still there only for new accounts: removing it can stop halfway.
            $now = & $b.AppxRead $c.Name
            if ($null -eq $now -or ($c.Installed -and -not $now.Installed)) { & $b.AppxAdd $c.Name $c.StoreId }
        }
        'Dns' {
            # Undoing an old DNS change does not undo the content protection's.
            if (Test-JuicerShield) { Write-JuicerLog "DNS de $($c.Adapter) sin tocar: lo fija la protección contra contenido adulto"; return }
            # An adapter taken out since (a USB Wi-Fi, a replaced card) has no DNS left to put back.
            try {
                & $b.DnsSet $c.Interface ([string[]]@($c.V4 | Where-Object { $_ })) ([string[]]@($c.V6 | Where-Object { $_ }))
            } catch [System.Management.Automation.ItemNotFoundException] {
                Write-JuicerLog "DNS de $($c.Adapter) sin tocar: el adaptador ya no está en el equipo"
            }
        }
        'Feature' {
            if (-not $c.Exists) { return }
            $f = & $b.FeatRead $c.Name
            if ($f -and [bool]$f.Enabled -ne [bool]$c.Enabled) { & $b.FeatSet $c.Name ([bool]$c.Enabled) }
        }
        'FpsLimit' {
            if ($c.Existed) { & $b.FpsWrite $c.Exe $c.Old $c.Backend -Exact ([double]$c.OldExact) } else { & $b.FpsWrite $c.Exe $null $c.Backend -Remove }
        }
        'NvSetting' { & $b.NvWrite $c.Exe $c.SettingId $c.Old }
        'Custom' {
            if ($c.CustomKey -eq 'onedrive' -and (Test-JuicerOtherAccount $c)) {
                if (-not $c.State.Installed -or (Test-JuicerOtherOneDrive $c)) { return }
                throw "OneDrive es de la cuenta «$(Get-JuicerAccountName $c.Sid)»: entra con ella, instálalo desde onedrive.com y vuelve a deshacerlo sin cerrar su sesión. Sale de la lista."
            }
            $tweak = Find-JuicerTweak $c.TweakId
            $action = $null
            if ($tweak) { $action = @($tweak.Actions) | Where-Object { $_.Type -eq 'Custom' -and $_.Key -eq $c.CustomKey } | Select-Object -First 1 }
            if (-not $action) { throw "No encuentro cómo deshacer '$($c.CustomKey)' de '$($c.TweakId)'." }
            # What it writes out is not for whoever asked to undo, except a note for the person.
            foreach ($said in @(& $action.Restore $c.State)) { if ($said -is [hashtable] -and $said.Note) { $script:RestoreNotes += [string]$said.Note } }
        }
        default { throw "Tipo de acción desconocido en el diario: $($c.Type)" }
    }
}

# Whether a setting is no longer as it was captured. If it cannot be told, it is taken for changed:
# an undo entry too many does no harm, and one missing cannot be recovered.
function Test-JuicerCaptureChanged {
    param([Parameter(Mandatory)]$Action, [Parameter(Mandatory)]$Capture, [string]$TweakId)
    try {
        $now = Save-JuicerActionState $Action $TweakId
        $now.Id = $Capture.Id
        (ConvertTo-JuicerJson $now) -cne (ConvertTo-JuicerJson $Capture)
    } catch {
        Write-JuicerLog "No se pudo comprobar si $($Capture.Id) había cambiado: $_"
        $true
    }
}

# --- Tweaks ----------------------------------------------------------------

function Resolve-JuicerActions {
    param([Parameter(Mandatory)][hashtable]$Tweak)
    if ($Tweak.Actions -is [scriptblock]) { return , @(& $Tweak.Actions) }
    , @($Tweak.Actions)
}

function Get-JuicerSkipReason {
    param([Parameter(Mandatory)][hashtable]$Tweak)
    # First: what the other account has says nothing about this person's.
    $other = Get-JuicerAccountReason
    if ($other -and (Test-JuicerUserTweak $Tweak)) { return $other }
    if ($Tweak.Skip) {
        $r = & $Tweak.Skip
        if ($r) { return [string]$r }
    }
    $null
}

function Get-JuicerTweakState {
    param([Parameter(Mandatory)][hashtable]$Tweak, [System.Collections.IList]$Journal)
    if ($null -eq $Journal) { $Journal = Read-JuicerJournal }
    $entry = Get-JuicerJournalEntry $Journal $Tweak.Id
    $s = @{ State = 'Pendiente'; Reason = $null; Undoable = ($null -ne $entry); Pending = @() }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Applied by the person at the screen, and looked at from another account: it is read in theirs.
        if ($entry -and (Get-JuicerAccountReason) -and (Test-JuicerUserTweak $Tweak) -and (Test-JuicerEntryInPlace $Tweak $entry)) {
            $s.State = 'Aplicado'
            return $s
        }
        $skip = Get-JuicerSkipReason $Tweak
        if ($skip) { $s.State = 'NoAplica'; $s.Reason = $skip; return $s }
        $actions = Resolve-JuicerActions $Tweak
        $pending = @($actions | Where-Object { -not (Test-JuicerAction $_) })
        $s.Pending = $pending
        if ($actions.Count -eq 0) { $s.State = 'NoAplica'; $s.Reason = 'No hay nada a lo que aplicarlo en este equipo.' }
        elseif ($pending.Count -eq 0) { $s.State = 'Aplicado' }
        elseif ($pending.Count -lt $actions.Count) { $s.State = 'Parcial' }
    } catch {
        $s.State = 'Error'; $s.Reason = "$_"
    } finally {
        if ($null -ne $script:ReadTimes) { $script:ReadTimes[[string]$Tweak.Id] = $watch.ElapsedMilliseconds }
    }
    $s
}

# How long the first reading takes, for the log: without real figures from slow PCs there is no telling
# what is worth making faster. Start- before reading the tweaks and Complete- after; in between,
# Get-JuicerTweakState writes down each one.
$script:ReadTimes = $null
function Start-JuicerReadTiming { $script:ReadTimes = @{} }
function Complete-JuicerReadTiming {
    param([double]$HardwareSec, [double]$TweaksSec)
    $times = $script:ReadTimes
    $script:ReadTimes = $null
    if ($null -eq $times) { return }
    $slow = @($times.Keys | Sort-Object { $times[$_] } -Descending | Select-Object -First 3 | ForEach-Object { '{0} {1} ms' -f $_, $times[$_] })
    Write-JuicerLog ('Lectura inicial: hardware {0:N1} s, ajustes {1:N1} s{2}' -f $HardwareSec, $TweaksSec, $(if ($slow.Count -gt 0) { ". Los más lentos: $($slow -join ', ')" } else { '' }))
}

# What still waits for a restart from another time Win Juicer was open: applied after the last boot, and in
# place. @{ '<id without !>' = @{ Kind; Id; Undone; Title } }, the shape in which the window keeps what waits.
# States: @{ '<id>' = @{ State; Inverse } }, the live state of each tweak. Without the time of the boot,
# nothing: a notice that is not true is worse than none. ('Sesion' is not here: it waits for a sign-in.)
function Get-JuicerRebootWaiting {
    param([System.Collections.IList]$Journal, $Boot, [hashtable]$States = @{})
    $out = @{}
    foreach ($e in @($Journal | Where-Object { $_ })) {
        $id = [string]$e.Id
        if ($e.Reboot -ne 'Reinicio' -or -not (Test-JuicerAppliedAfterBoot $e $Boot)) { continue }
        $key = $id.TrimEnd('!')
        $s = $States[$key]
        if (-not $s -or -not (Resolve-JuicerJournalTweak $id)) { continue }
        # What Windows has undone since is not waiting for anything.
        if ($(if ($id.EndsWith('!')) { $s.Inverse } else { $s.State }) -ne 'Aplicado') { continue }
        $out[$key] = @{ Kind = 'Reinicio'; Id = $id; Undone = $false; Title = ([string]$e.Title -replace ': no$', '') }
    }
    $out
}

# A list of tweaks by what there is to do with each: Todo, the ones still to apply, and LeftOut, what is
# neither applied nor going to be, as @{ Id; Title; State; Reason }: it does not apply here (NoAplica) or
# could not be read (Error). «Ya está todo aplicado» is only true with both empty.
function Split-JuicerPending {
    param([object[]]$Tweaks = @(), [System.Collections.IList]$Journal)
    if ($null -eq $Journal) { $Journal = Read-JuicerJournal }
    $r = @{ Todo = @(); LeftOut = @() }
    foreach ($t in $Tweaks) {
        if (-not $t) { continue }
        $s = Get-JuicerTweakState $t $Journal
        if ($s.State -in 'Pendiente', 'Parcial') { $r.Todo += $t }
        elseif ($s.State -ne 'Aplicado') { $r.LeftOut += @{ Id = [string]$t.Id; Title = [string]$t.Title; State = $s.State; Reason = [string]$s.Reason } }
    }
    $r
}

# The words for what was left out, one line each, the ones that do not apply first.
function Format-JuicerLeftOut {
    param([object[]]$LeftOut = @())
    # What is of another account does apply to this PC: just not from here.
    $other = Get-JuicerAccountReason
    foreach ($i in @($LeftOut | Where-Object { $_ -and $_.State -ne 'Error' })) { "· $($i.Title): $(if ($other -and $i.Reason -eq $other) { 'no se aplica desde aquí' } else { 'no aplica en este equipo' }). $($i.Reason)" }
    foreach ($i in @($LeftOut | Where-Object { $_ -and $_.State -eq 'Error' })) { "· $($i.Title): no se ha podido leer cómo está. $($i.Reason)" }
}

# What Windows (a feature update, a driver installer, another tool) has undone since Win
# Juicer applied it: journaled tweaks whose live state is no longer in place. Left out on
# purpose: what the engine skips (NoAplica, a state it could not read) and a game's
# profile while the game runs, which is not touched then and would only look like drift.
# Kind 'Ampliado' is not something undone: the tweak is made of more than when it was applied, or
# writes something another way (a newer version of it, a network card that was not there).
# Returns @{ Id; Title; Tweak; State; Level; Pending; Kind } per tweak, in journal order (wrap the
# call in @(): none gives nothing).
function Get-JuicerDrift {
    # States: what Get-JuicerTweakState already gave for each tweak id (the window reads them
    # all anyway); only the ones missing from it are read again.
    param([System.Collections.IList]$Journal, [hashtable]$States)
    if ($null -eq $Journal) { $Journal = Read-JuicerJournal }
    $out = @()
    $onBattery = $null
    foreach ($e in $Journal) {
        $id = [string]$e.Id
        $t = Resolve-JuicerJournalTweak $id
        if (-not $t) { continue }
        $s = if ($States -and $States.ContainsKey($id)) { $States[$id] } else { Get-JuicerTweakState $t $Journal }
        if ($s.State -notin 'Pendiente', 'Parcial') { continue }
        $open = @($s.Pending | Where-Object { $_.Type -in 'FpsLimit', 'NvSetting' -and (Test-JuicerGameRunning ([string]$_.Exe)) })
        if ($open.Count -gt 0) { continue }
        # The power mode overlay is stored per power source: the battery one reads as undone
        # while the charger one is what Win Juicer set. Not drift on a laptop unplugged.
        $pend = @($s.Pending)
        # What another account of this PC changed for itself is not missing from this one.
        $others = @($e.Actions | Where-Object { $_ -and (Test-JuicerOtherAccount $_) } | ForEach-Object { Get-JuicerPlainCaptureId $_.Id })
        if ($others.Count -gt 0) {
            $own = @($e.Actions | Where-Object { $_ -and (Test-JuicerUserAction $_) -and -not (Test-JuicerOtherAccount $_) } | ForEach-Object { Get-JuicerPlainCaptureId $_.Id })
            $pend = @($pend | Where-Object {
                    $a = Get-JuicerActionId $_ $id
                    -not (Test-JuicerUserAction $_) -or $own -contains $a -or ($own.Count -gt 0 -and $others -notcontains $a)
                })
            if ($pend.Count -eq 0) { continue }
        }
        # (An entry that says on which side it was applied is already judged there: Test-JuicerPowerModeSet.)
        $overlay = @($pend | Where-Object { $_.Type -eq 'Custom' -and $_.Key -eq 'overlay' })
        if ($overlay.Count -gt 0 -and @($e.Actions | Where-Object { $_ -and $_.CustomKey -eq 'overlay' -and $_.State.Source }).Count -eq 0) {
            if ($null -eq $onBattery) { $onBattery = Test-JuicerOnBattery }
            if ($onBattery) {
                $pend = @($pend | Where-Object { -not ($_.Type -eq 'Custom' -and $_.Key -eq 'overlay') })
                if ($pend.Count -eq 0) { continue }
            }
        }
        # What it was made of when it was applied. An entry from before Recipe only knows what it
        # changed: something that was already in place then, and is not now, reads as new.
        $known = @(if ($e.Recipe) { $e.Recipe } else { $e.Actions | Where-Object { $_ } | ForEach-Object { Get-JuicerPlainCaptureId $_.Id } })
        # Undone: whoever wrote the action says that this setting is out of place whichever way it was
        # applied, so an entry from before its Rev counts too.
        $mine = @(if ($known.Count -eq 0) { $pend } else { $pend | Where-Object { $known -contains (Get-JuicerRecipeId $_ $id) -or ($_.Undone -and $known -contains (Get-JuicerActionId $_ $id)) } })
        $item = @{ Id = $id; Title = [string]$t.Title; Tweak = $t; State = 'Parcial'; Level = [int]$t.Level; Pending = $mine; Kind = '' }
        if ($mine.Count -eq 0) {
            $item.Kind = 'Ampliado'
            $item.Pending = $pend
        } elseif ($s.State -eq 'Pendiente' -or ($e.Recipe -and $mine.Count -ge $known.Count)) {
            $item.State = 'Pendiente'
        }
        $out += $item
    }
    # A game's frame pacer is not in the catalog, so the loop above never sees it.
    # What a clean driver install wipes is its cap: journaled, with nothing live.
    # Kind 'Fps' marks them: they go back through the limiter, not the catalog.
    try {
        foreach ($w in @(Get-JuicerWipedFpsLimits $Journal)) {
            if (@($out | Where-Object { $_.Id -eq $w.Id }).Count -gt 0) { continue }
            # An open game is not touched (its cap waits for it to close).
            if (Test-JuicerGameRunning $w.Exe) { continue }
            $out += @{ Id = [string]$w.Id; Title = "Frame pacer de $($w.Exe)"; Tweak = $null; Kind = 'Fps'; Exe = [string]$w.Exe; State = 'Pendiente'; Level = 1; Pending = @() }
        }
    } catch {
        Write-JuicerLog "No se pudo revisar si el driver borró algún límite de FPS: $_"
    }
    $out
}

# What Get-JuicerDrift could not look at: applied tweaks whose state cannot be read now, in the shape
# of Split-JuicerPending's LeftOut. Without it, «todo sigue en su sitio» would be said of them too.
function Get-JuicerDriftUnread {
    param([System.Collections.IList]$Journal, [hashtable]$States)
    if ($null -eq $Journal) { $Journal = Read-JuicerJournal }
    foreach ($e in $Journal) {
        $id = [string]$e.Id
        $t = Resolve-JuicerJournalTweak $id
        if (-not $t) { continue }
        $s = if ($States -and $States.ContainsKey($id)) { $States[$id] } else { Get-JuicerTweakState $t $Journal }
        if ($s.State -eq 'Error') { @{ Id = $id; Title = [string]$t.Title; State = 'Error'; Reason = [string]$s.Reason } }
    }
}

# The words for a list of drifted tweaks (screens and CLI): a title with the count, one line per
# tweak (at most Max of them) and a note that says what happened. OnlyNew: nothing was undone, there
# is only more to apply than before, so «volver a aplicar» would not be the word.
function Format-JuicerDriftSummary {
    param([object[]]$Drift, [int]$Max = 8)
    $all = @($Drift | Where-Object { $_ })
    if ($all.Count -eq 0) { return @{ Title = ''; Lines = @(); Note = ''; OnlyNew = $false } }
    # Frame pacer caps the driver wiped are told apart: it was the driver, not Windows, and one line is enough.
    $fps = @($all | Where-Object { $_.Kind -eq 'Fps' })
    $new = @($all | Where-Object { $_.Kind -eq 'Ampliado' })
    $d = @($all | Where-Object { $_.Kind -notin 'Fps', 'Ampliado' })
    $fpsText = 'El driver borró el límite de {0}' -f $(if ($fps.Count -eq 1) { '1 juego' } else { "$($fps.Count) juegos" })
    $newText = if ($new.Count -eq 1) { '1 ajuste que ya tenías ahora puede cambiar algo más' } else { "$($new.Count) ajustes que ya tenías ahora pueden cambiar algo más" }
    $newLine = "· ${newText}: " + (($new | Select-Object -First 5 | ForEach-Object { $_.Title }) -join ', ')
    if ($d.Count -eq 0 -and $fps.Count -gt 0) {
        $fpsLines = @($fps | Select-Object -First $Max | ForEach-Object { '· ' + $(if ($_.Exe) { $_.Exe } else { $_.Title }) })
        if ($fps.Count -gt $Max) { $fpsLines += "· y $($fps.Count - $Max) más" }
        if ($new.Count -gt 0) { $fpsLines += $newLine }
        return @{ Title = $fpsText; Lines = $fpsLines; Note = 'Suele pasar con una instalación limpia del driver.'; OnlyNew = $false }
    }
    if ($d.Count -eq 0) {
        $newLines = @($new | Select-Object -First $Max | ForEach-Object { '· ' + $_.Title })
        if ($new.Count -gt $Max) { $newLines += "· y $($new.Count - $Max) más" }
        return @{ Title = $newText; Lines = $newLines; Note = 'Lo que aplicaste sigue puesto. Hay algo más que poner porque esta versión de Win Juicer amplía o corrige el ajuste, o porque en tu equipo hay algo que entonces no estaba (otro adaptador de red, por ejemplo) o estaba de otra manera.'; OnlyNew = $true }
    }
    $title = if ($d.Count -eq 1) { '1 cambio tuyo ya no está puesto' } else { "$($d.Count) cambios tuyos ya no están puestos" }
    $lines = @($d | Select-Object -First $Max | ForEach-Object { '· ' + $_.Title + $(if ($_.State -eq 'Parcial') { ' (en parte)' } else { '' }) })
    if ($d.Count -gt $Max) { $lines += "· y $($d.Count - $Max) más" }
    if ($new.Count -gt 0) { $lines += $newLine }
    if ($fps.Count -gt 0) { $lines += '· ' + $fpsText.Substring(0, 1).ToLowerInvariant() + $fpsText.Substring(1) + ': ' + (($fps | Select-Object -First 5 | ForEach-Object { $_.Exe }) -join ', ') }
    @{ Title = $title; Lines = $lines; Note = 'Lo ha cambiado una actualización de Windows, otro programa o tú en Configuración, después de que lo aplicaras.'; OnlyNew = $false }
}

function New-JuicerResult {
    param([hashtable]$Tweak, [string]$Outcome, [string]$Message = '')
    @{ Id = $Tweak.Id; Title = $Tweak.Title; Outcome = $Outcome; Message = $Message; Reboot = $Tweak.Reboot; Changes = @() }
}

function Invoke-JuicerTweak {
    param([Parameter(Mandatory)][hashtable]$Tweak, [switch]$Simulate)
    $skip = Get-JuicerSkipReason $Tweak
    if ($skip) { return (New-JuicerResult $Tweak 'NoAplica' $skip) }
    try {
        $actions = Resolve-JuicerActions $Tweak
        $pending = @($actions | Where-Object { -not (Test-JuicerAction $_) })
    } catch {
        return (New-JuicerResult $Tweak 'Error' "No se pudo leer el estado actual: $_")
    }
    if ($actions.Count -eq 0) { return (New-JuicerResult $Tweak 'NoAplica' 'No hay nada a lo que aplicarlo en este equipo.') }
    if ($pending.Count -eq 0) { return (New-JuicerResult $Tweak 'YaEstaba') }

    $result = New-JuicerResult $Tweak 'Aplicado'
    $result.Changes = @($pending | ForEach-Object { Format-JuicerAction $_ })
    if ($Simulate) { $result.Outcome = 'Simulado'; return $result }
    # Checked before anything is written, so that nothing half-applied needs undoing.
    $open = @($pending | Where-Object { $_.Type -in 'FpsLimit', 'NvSetting' } | ForEach-Object { [string]$_.Exe } | Select-Object -Unique | Where-Object { Test-JuicerGameRunning $_ })
    if ($open.Count -gt 0) {
        return (New-JuicerResult $Tweak 'Error' "$($open -join ', ') está abierto: Win Juicer no toca el perfil de un juego en marcha, porque podría congelarlo. Ciérralo y vuelve a intentarlo.")
    }
    # The «before» of Antes y después, the first time anything changes.
    if ((Get-JuicerBackend).Name -eq 'Windows') { Save-JuicerBaseline }

    try {
        $captures = @(foreach ($a in $pending) { Save-JuicerActionState $a $Tweak.Id })
    } catch {
        return (New-JuicerResult $Tweak 'Error' "No se pudo guardar el estado actual: $_")
    }

    # Into the journal before touching anything, so that even a crash halfway
    # leaves a way back. If it cannot be noted, nothing is applied.
    try {
        $recipe = @($actions | ForEach-Object { Get-JuicerRecipeId $_ $Tweak.Id })
        $noted = Add-JuicerJournalCaptures $Tweak $captures $recipe
    } catch {
        return (New-JuicerResult $Tweak 'Error' "No se cambió nada, porque no se pudo apuntar cómo estaba para poder deshacerlo: $_")
    }
    if ($noted.Conflict) { return (New-JuicerResult $Tweak 'Error' $noted.Conflict) }

    $i = 0
    # The optional ones that Windows did not allow (positions in $pending): the rest goes on without them.
    $refused = @()
    try {
        for ($i = 0; $i -lt $pending.Count; $i++) {
            try {
                Invoke-JuicerAction $pending[$i] $captures[$i]
            } catch {
                if (-not $pending[$i].Optional) { throw }
                Write-JuicerLog "$($Tweak.Id): Windows no ha dejado cambiar $($captures[$i].Id): $_"
                $refused += $i
                Save-JuicerRefused $captures[$i].Id
                Remove-JuicerJournalCaptures $Tweak.Id @([string]$captures[$i].Id)
            }
        }
    } catch {
        $err = "$_"
        $rollback = @()
        # A setting whose rollback failed is still changed: its capture stays in the journal, or
        # nothing could ever put it back. The one that failed most likely never changed, but some
        # do half their work first (the DNS is reset before it is set): it is looked at.
        $unrestored = @()
        for ($j = [Math]::Min($i, $pending.Count - 1); $j -ge 0; $j--) {
            if ($refused -contains $j) { continue }
            try {
                Restore-JuicerActionState $captures[$j]
            } catch {
                $why = "$_"
                if ($j -lt $i -or (Test-JuicerCaptureChanged $pending[$j] $captures[$j] $Tweak.Id)) { $rollback += $why; $unrestored += $captures[$j].Id }
            }
        }
        try {
            Remove-JuicerNewCaptures $Tweak.Id $noted $unrestored
        } catch {
            $rollback += "el ajuste sigue apuntado en Deshacer aunque no se aplicó: $_"
        }
        $msg = $err
        if ($rollback.Count -gt 0) { $msg += ' — además, no se pudo deshacer del todo: ' + ($rollback -join '; ') }
        Write-JuicerLog "ERROR $($Tweak.Id): $msg"
        return (New-JuicerResult $Tweak 'Error' $msg)
    }

    if ($refused.Count -gt 0) {
        $said = 'Windows no ha dejado cambiar: ' + (@($refused | ForEach-Object { Format-JuicerAction $pending[$_] }) -join '; ') + '.'
        if ($refused.Count -eq $pending.Count) { return (New-JuicerResult $Tweak 'Error' $said) }
        $result.Changes = @(for ($k = 0; $k -lt $pending.Count; $k++) { if ($refused -notcontains $k) { Format-JuicerAction $pending[$k] } })
        $result.Message = "$said Lo demás sí se ha puesto."
    }
    $stuck = @($pending | Where-Object { -not (Test-JuicerAction $_) })
    if ($stuck.Count -gt 0) {
        $result.Outcome = 'NoSeMantuvo'
        $result.Message = 'Windows no conservó: ' + (($stuck | ForEach-Object { Format-JuicerAction $_ }) -join '; ')
    }
    if ($result.Outcome -eq 'Aplicado') {
        # AppliedAt is the first time (it never moves); what a restart check needs is the
        # last time the setting changed, which is what LastAppliedAt keeps.
        $lock = $null
        try {
            $lock = Enter-JuicerLock 'diario'
            $journal = Read-JuicerJournal
            $entry = Get-JuicerJournalEntry $journal $Tweak.Id
            if ($entry) { $entry.LastAppliedAt = (Get-Date).ToString('s'); Save-JuicerJournal $journal }
        } catch {
            Write-JuicerLog "No se pudo anotar la fecha de $($Tweak.Id): $_"
        } finally {
            Exit-JuicerLock $lock
        }
    }
    # What has to be looked at once the change is in place. The tweak is applied whatever it says.
    if ($Tweak.After) {
        try { [void](& $Tweak.After) } catch { Write-JuicerLog "Después de $($Tweak.Id): $_" }
    }
    Write-JuicerLog "$($result.Outcome) $($Tweak.Id): $($result.Changes -join '; ')"
    $result
}

function Undo-JuicerTweak {
    param([Parameter(Mandatory)][string]$Id)
    $journal = Read-JuicerJournal
    $entry = Get-JuicerJournalEntry $journal $Id
    $info = @{ Id = $Id; Title = $Id; Reboot = 'No' }
    if ($entry) { $info.Title = $entry.Title; if ($entry.Reboot) { $info.Reboot = $entry.Reboot } }
    if ($null -eq $entry) { return (New-JuicerResult $info 'NadaQueDeshacer' 'No hay cambios de Win Juicer guardados para este ajuste.') }

    $restored = @()
    $errors = @()
    $script:RestoreNotes = @()
    $acts = @($entry.Actions)
    for ($i = $acts.Count - 1; $i -ge 0; $i--) {
        try { Restore-JuicerActionState $acts[$i]; $restored += [string]$acts[$i].Id } catch { $errors += "$_" }
    }
    # Out of the journal only once it is back: what fails stays, to try again.
    if ($restored.Count -gt 0 -or $acts.Count -eq 0) {
        try { Remove-JuicerJournalCaptures $Id $restored } catch { $errors += "ya está como antes, pero sigue saliendo en Deshacer porque no se pudo guardar el diario: $_" }
    }

    if ($errors.Count -gt 0) {
        Write-JuicerLog "ERROR deshacer ${Id}: $($errors -join '; ')"
        return (New-JuicerResult $info 'Error' (@($errors | Select-Object -Unique) -join '; '))
    }
    # A game's frame pacer may also wait in the queue for the game to close: undone here,
    # that queued change must not put it back later.
    if ($Id -like 'fps:*') { Clear-JuicerPacerPending $Id.Substring(4) }
    Write-JuicerLog "Deshecho $Id"
    New-JuicerResult $info 'Deshecho' ($script:RestoreNotes -join ' ')
}

# One setting of a tweak back to how it was, and out of its journal entry
# (the entry goes when it was the last). False when there was none.
function Undo-JuicerCapture {
    param([Parameter(Mandatory)][string]$TweakId, [Parameter(Mandatory)][string]$CaptureId)
    $journal = Read-JuicerJournal
    $entry = Get-JuicerJournalEntry $journal $TweakId
    if ($null -eq $entry) { return $false }
    $c = @($entry.Actions | Where-Object { $_.Id -eq $CaptureId }) | Select-Object -First 1
    if ($null -eq $c) { return $false }
    # Thrown again on purpose (see Enter-JuicerLock): what is not back stays in the journal.
    try { Restore-JuicerActionState $c } catch { throw }
    Remove-JuicerJournalCaptures $TweakId @($CaptureId)
    Write-JuicerLog "Devuelto $CaptureId de $TweakId"
    $true
}

# When a tweak's recipe changes (a setting no longer part of it), what Win
# Juicer set for the old recipe goes back to how it was, and out of the
# journal: re-applying alone would leave it in place. Returns what was
# restored.
function Remove-JuicerStaleCaptures {
    param([Parameter(Mandatory)][hashtable]$Tweak)
    $journal = Read-JuicerJournal
    $entry = Get-JuicerJournalEntry $journal $Tweak.Id
    if ($null -eq $entry) { return @() }
    $want = @(foreach ($a in (Resolve-JuicerActions $Tweak)) { Get-JuicerActionId $a $Tweak.Id })
    $gone = @()
    foreach ($c in @($entry.Actions)) {
        if ($want -contains (Get-JuicerPlainCaptureId $c.Id)) { continue }
        try {
            Restore-JuicerActionState $c
            $gone += [string]$c.Id
        } catch {
            Write-JuicerLog "No se pudo devolver $($c.Id) de $($Tweak.Id): $_"
        }
    }
    if ($gone.Count -eq 0) { return @() }
    Remove-JuicerJournalCaptures $Tweak.Id $gone
    Write-JuicerLog "Devuelto de $($Tweak.Id), que ya no lo usa: $($gone -join ', ')"
    $gone
}

function Undo-JuicerAll {
    $journal = Read-JuicerJournal
    $ids = @($journal | ForEach-Object { $_.Id })
    [array]::Reverse($ids)
    foreach ($id in $ids) { Undo-JuicerEntry $id }
}

# --- What a confirmation shows before doing it -----------------------------------
#
# The first few titles, then «y N más»; those that only take effect after a restart or a new
# sign-in are marked, and said once at the end. Pure text, shared by the window and the console.

function Format-JuicerPreviewLines {
    param([object[]]$Items, [int]$Max = 8)
    $items = @($Items | Where-Object { $_ })
    $lines = @(foreach ($i in ($items | Select-Object -First $Max)) {
            $mark = switch ([string]$i.Reboot) { 'Reinicio' { ' (hay que reiniciar)' } 'Sesion' { ' (hay que volver a entrar)' } default { '' } }
            "· $($i.Title)$mark"
        })
    if ($items.Count -gt $Max) { $lines += "y $($items.Count - $Max) más" }
    $needs = @($items | Where-Object { [string]$_.Reboot -in 'Reinicio', 'Sesion' })
    $note = ''
    if ($needs.Count -gt 0) { $note = 'Los marcados no surten efecto hasta que reinicies Windows o vuelvas a iniciar sesión, como dice cada uno.' }
    @{ Lines = $lines; Note = $note }
}

# Text of the question before applying these tweaks (the «Optimizar Windows» button). Windows makes
# the restore point or not (one a day at most, and none with System Restore off): the text never takes
# it for granted. SystemRestoreOff: what Test-JuicerSystemRestoreOff said.
function Format-JuicerApplyConfirm {
    param([object[]]$Tweaks, [switch]$NoQuestion, [switch]$SystemRestoreOff)
    $t = @($Tweaks | Where-Object { $_ })
    # Every one of them: nothing is applied without its name having been on the screen.
    $p = Format-JuicerPreviewLines $t -Max $t.Count
    $head = if ($t.Count -eq 1) { 'Se aplicará 1 ajuste que conviene a tu equipo:' } else { "Se aplicarán $($t.Count) ajustes que convienen a tu equipo:" }
    $out = "$head`n`n" + ($p.Lines -join "`n")
    if ($p.Note) { $out += "`n`n$($p.Note)" }
    $out += "`n`n" + $(if ($SystemRestoreOff) {
            'Parece que Restaurar sistema está apagado en este PC: lo normal es que Windows no cree un punto de restauración. Win Juicer guarda igualmente cómo estaba cada ajuste, y cada cambio se puede deshacer desde Win Juicer (Deshacer).'
        } else {
            'Antes se intenta crear un punto de restauración de Windows (te diré si lo ha creado), y cada cambio se puede deshacer desde Win Juicer (Deshacer).'
        })
    $out + $(if (-not $NoQuestion) { "`n`n¿Seguir?" })
}

# Whether System Restore is clearly off: a policy, or the switch Windows itself keeps. False also when
# it cannot be told, so what depends on it says «se intenta».
function Test-JuicerSystemRestoreOff {
    try {
        $policy = Read-JuicerReg 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' 'DisableSR'
        if ($policy -and [string]$policy.Value -eq '1') { return $true }
        $on = Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'RPSessionInterval'
        $null -ne $on -and [string]$on.Value -eq '0'
    } catch {
        Write-Verbose "No se pudo ver si Restaurar sistema está encendido: $_"
        $false
    }
}

# The question before going on without a restore point, and only when it matters: Windows did not make
# it and something Extremo is about to be applied. '' when there is nothing to ask.
# RestorePoint is what New-JuicerRestorePoint returned.
function Format-JuicerNoRestorePointConfirm {
    param($RestorePoint, [object[]]$Tweaks)
    $risky = @($Tweaks | Where-Object { $_ -and [int]$_.Level -ge 3 })
    if ($null -eq $RestorePoint -or $RestorePoint.Ok -or $risky.Count -eq 0) { return '' }
    $p = Format-JuicerPreviewLines $risky
    $what = if ($risky.Count -eq 1) { 'Vas a aplicar un ajuste Extremo:' } else { "Vas a aplicar $($risky.Count) ajustes Extremo:" }
    "Windows no ha creado el punto de restauración: $($RestorePoint.Message)`n`n$what`n`n$($p.Lines -join "`n")`n`nWin Juicer guarda cómo estaba cada ajuste y se puede deshacer, pero sin punto de restauración no hay otra vuelta atrás si Windows dejase de arrancar.`n`n¿Seguir sin él?"
}

# What «Deshacer todo» will and will not do, from what the journal really holds: each entry
# is put back as it was before Win Juicer first touched it (Undo-JuicerAll), most recent first.
# ActiveTasks: what Get-JuicerActiveTasks said, the tasks that go on after undoing everything.
function Format-JuicerUndoAllConfirm {
    param([object[]]$Journal, [switch]$NoQuestion, [object[]]$ActiveTasks = @())
    $j = @($Journal | Where-Object { $_ })
    $undo = @($j)
    [array]::Reverse($undo)
    $p = Format-JuicerPreviewLines $undo
    $head = if ($j.Count -eq 1) { 'Se deshará este cambio de Win Juicer:' } else { "Se deshacerán estos $($j.Count) cambios de Win Juicer, el más reciente primero:" }
    $out = "$head`n`n" + ($p.Lines -join "`n")
    if ($p.Note) { $out += "`n`n$($p.Note)" }
    $apps = @($j | Where-Object { [string]$_.Id -like 'app:*' })
    if ($apps.Count -gt 0) { $out += "`n`nLas apps quitadas se reinstalan desde Microsoft Store con winget (hace falta internet), vacías y sólo en tu cuenta de Windows; si alguna no tiene identificador en la Tienda, tendrás que reinstalarla tú." }
    $out + "`n`nLo que Win Juicer no puede deshacer se queda como está: la protección contra contenido adulto (es para siempre), la limpieza y el resto de Mantenimiento (temporales borrados, restablecer la red o Windows Update) y los programas que instalaste con winget. Los puntos de restauración tampoco se borran.$(Format-JuicerActiveTasks $ActiveTasks)$(if (-not $NoQuestion) { "`n`n¿Seguir?" })"
}

# --- Toggles -----------------------------------------------------------------
#
# Preferences (dark theme, file extensions…) go both ways, and the way back
# is not always «as it was»: someone who already had dark mode and wants it
# off needs the opposite values written. Each toggle carries those in Off; the
# inverse tweak is «<id>!» and journals like any other.

function Get-JuicerInverseTweak {
    param([Parameter(Mandatory)][hashtable]$Tweak)
    if (-not $Tweak.Off) { throw "$($Tweak.Id) no se puede invertir." }
    @{
        Id = "$($Tweak.Id)!"; Title = "$($Tweak.Title): no"; Category = $Tweak.Category; Level = 0
        Impact = $Tweak.Impact; Reboot = $Tweak.Reboot; What = $Tweak.What; Gain = $Tweak.Gain; Cost = $Tweak.Cost
        Actions = $Tweak.Off
    }
}

# Like a startup entry: turning a toggle back undoes Win Juicer's own change
# first, so the journal only ever holds what differs from the original.
function Set-JuicerToggle {
    param([Parameter(Mandatory)][hashtable]$Tweak, [Parameter(Mandatory)][bool]$On)
    $target = if ($On) { $Tweak } else { Get-JuicerInverseTweak $Tweak }
    $opposite = if ($On) { "$($Tweak.Id)!" } else { $Tweak.Id }
    $results = @()
    if (Get-JuicerJournalEntry (Read-JuicerJournal) $opposite) { $results += Undo-JuicerTweak $opposite }
    $r = Invoke-JuicerTweak $target
    if ($r.Outcome -ne 'YaEstaba' -or $results.Count -eq 0) { $results += $r }
    $results
}

# --- Machine-level helpers -------------------------------------------------

function Test-JuicerAdmin {
    if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return $false }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-JuicerWindowsBuild {
    $v = Read-JuicerReg 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber'
    if ($v) { return [int]$v.Value }
    [Environment]::OSVersion.Version.Build
}

# --- Tasks that never show a window ------------------------------------------
# A task that launches powershell.exe with -WindowStyle Hidden in the user's session still
# opens a window on Windows 11 when Windows Terminal is the default terminal: the console is
# handed over to it and it ignores the flag (an empty «C:\WINDOWS\System32\WindowsPowerShell…»
# stays on screen at every sign-in). conhost.exe --headless runs the console with no window at
# all; it exists from Windows 10 2004 (build 19041).

# Pure: what the action runs. $Build below 19041 falls back to powershell.exe directly.
function Get-JuicerHiddenTaskCommand {
    param([Parameter(Mandatory)][string]$Script, [string]$Arguments = '', [int]$Build = 22000, [string]$PowerShell, [string]$SystemRoot)
    if (-not $SystemRoot) { $SystemRoot = $env:SystemRoot }
    # Plain string joins, not Join-Path: these are Windows paths and must build the same anywhere.
    $SystemRoot = $SystemRoot.TrimEnd('\')
    if (-not $PowerShell) { $PowerShell = "$SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" }
    $tail = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Script`""
    if ($Arguments) { $tail += " $Arguments" }
    if ($Build -lt 19041) { return @{ Execute = $PowerShell; Argument = $tail } }
    @{ Execute = "$SystemRoot\System32\conhost.exe"; Argument = "--headless `"$PowerShell`" $tail" }
}

function New-JuicerHiddenTaskAction {
    param([Parameter(Mandatory)][string]$Script, [string]$Arguments = '')
    $build = 22000
    try { $build = Get-JuicerWindowsBuild } catch { Write-JuicerLog "Sin versión de Windows para la tarea: $_" }
    $c = Get-JuicerHiddenTaskCommand -Script $Script -Arguments $Arguments -Build $build
    New-ScheduledTaskAction -Execute $c.Execute -Argument $c.Argument
}

# Pure: the command an existing action should have, or $null when it needs no change (already
# conhost, not ours, or an old Windows without --headless).
function Get-JuicerTaskActionFix {
    param([string]$Execute, [string]$Argument, [int]$Build = 22000, [string]$SystemRoot)
    if ($Build -lt 19041 -or -not $Execute -or -not $Argument) { return $null }
    if ((Split-Path -Leaf ($Execute.Trim('"') -replace '\\', '/')) -ne 'powershell.exe') { return $null }
    $m = [regex]::Match($Argument, '-File\s+"(?<f>[^"]+)"\s*(?<rest>.*)$')
    if (-not $m.Success) { return $null }
    Get-JuicerHiddenTaskCommand -Script $m.Groups['f'].Value -Arguments $m.Groups['rest'].Value.Trim() -Build $Build -PowerShell $Execute.Trim('"') -SystemRoot $SystemRoot
}

# Tasks registered by an older version run powershell.exe directly: swap only the action, so
# triggers, principal and settings stay as they were. Never throws.
function Repair-JuicerTaskWindows {
    if (-not (Test-JuicerWindows)) { return }
    try {
        $build = Get-JuicerWindowsBuild
        foreach ($name in @($script:AudioTask, $script:WifiTask, $script:UpkeepTask, $script:TuneWatchTask)) {
            try {
                $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
                if ($null -eq $task) { continue }
                $actions = @($task.Actions)
                if ($actions.Count -ne 1) { continue }
                $fix = Get-JuicerTaskActionFix -Execute ([string]$actions[0].Execute) -Argument ([string]$actions[0].Arguments) -Build $build
                if ($null -eq $fix) { continue }
                Set-ScheduledTask -TaskName $name -Action (New-ScheduledTaskAction -Execute $fix.Execute -Argument $fix.Argument) -ErrorAction Stop | Out-Null
                Write-JuicerLog "Tarea «$name»: ahora se ejecuta sin ventana"
            } catch {
                Write-JuicerLog "Tarea «$name»: no se pudo quitarle la ventana: $_"
            }
        }
    } catch {
        Write-JuicerLog "No se pudo revisar las ventanas de las tareas: $_"
    }
}

# --- The window, without a console behind it ------------------------------------
# WinJuicer.ps1 opens the window from a process of its own whose console nobody sees, and waits for
# that process to say that the window is on screen before closing the visible console. If it never
# says so, WinJuicer.ps1 stops it and opens the window itself, with its console, as always.
$script:WindowSignal = ''
$script:NoConsole = $false

# Token: what WinJuicer.ps1 was given; the name of the event is made here, never taken from outside.
function Set-JuicerWindowSignal {
    param([Parameter(Mandatory)][string]$Token)
    if ($Token -notmatch '^[0-9a-f]{32}$') { return }
    $script:WindowSignal = "Local\WinJuicer-ventana-$Token"
    $script:NoConsole = $true
    # The files are read already, which is what takes longest.
    Send-JuicerLoadingSignal
}

# «Still here, loading»: whoever opened the window without a console waits longer for it. Without anybody
# waiting (tests, a visible console, the window already on screen), nothing.
function Send-JuicerLoadingSignal {
    if (-not $script:WindowSignal) { return }
    try {
        $handle = [Threading.EventWaitHandle]::OpenExisting($script:WindowSignal.Replace('-ventana-', '-cargando-'))
        [void]$handle.Set()
        $handle.Dispose()
    } catch {
        Write-Verbose "Nadie espera señales de la ventana: $_"
    }
}

# Whether nobody can see the console of this process: what is written there, or asked, gets lost.
function Test-JuicerNoConsole { $script:NoConsole }

# The window calls it once it has been drawn. Without a signal to give (tests, or a visible console), nothing.
function Send-JuicerWindowSignal {
    param($Window)
    if (-not $script:WindowSignal) { return }
    $name = $script:WindowSignal
    $script:WindowSignal = ''
    # A process that is not the one in use cannot take the focus, and its window could open behind
    # the others: on top of all for an instant, which leaves it in front, and then a normal one.
    if ($Window) {
        try {
            $Window.Topmost = $true
            [void]$Window.Activate()
            $Window.Topmost = $false
        } catch {
            Write-JuicerLog "La ventana puede haberse abierto detrás de otras: $_"
        }
    }
    try {
        $handle = [Threading.EventWaitHandle]::OpenExisting($name)
        [void]$handle.Set()
        $handle.Dispose()
        $began = [Diagnostics.Process]::GetCurrentProcess().StartTime
        Write-JuicerLog "Ventana abierta en $([int]((Get-Date) - $began).TotalSeconds) s"
    } catch {
        Write-JuicerLog "La consola que abrió la ventana ya no estaba esperando: $_"
    }
}

# The window failed in a process without a visible console: the text menu cannot open here. Returns
# the exit code. Before the window was on screen, ending is enough: WinJuicer.ps1 is waiting and
# opens it itself, with its console. After that nobody is waiting: the text menu goes in a new console.
function Resolve-JuicerWindowFailure {
    if ($script:WindowSignal) { return 1 }
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $script:ModuleRoot 'WinJuicer.ps1')`" -Consola" | Out-Null
    0
}

# System Restore is the safety net for whatever the journal cannot see. Windows
# silently skips creating a point if another was made in the last 24 hours, so
# the result says what actually happened instead of assuming.
function New-JuicerRestorePoint {
    $before = $null
    try {
        $before = @(Get-CimInstance -Namespace root/default -ClassName SystemRestore -ErrorAction Stop | Sort-Object SequenceNumber)[-1]
    } catch {
        Write-Verbose "No se pudieron listar los puntos de restauración: $_"
    }
    try {
        $r = Invoke-CimMethod -Namespace root/default -ClassName SystemRestore -MethodName CreateRestorePoint -Arguments @{
            Description = 'Win Juicer'; RestorePointType = [uint32]12; EventType = [uint32]100
        } -ErrorAction Stop
    } catch {
        return @{ Ok = $false; Message = 'Restaurar sistema no está disponible o está desactivado en esta unidad.' }
    }
    if ($r.ReturnValue -ne 0) {
        return @{ Ok = $false; Message = "Windows no creó el punto de restauración (código $($r.ReturnValue)). ¿Está activada la protección del sistema en ${env:SystemDrive}?" }
    }
    $after = @(Get-CimInstance -Namespace root/default -ClassName SystemRestore -ErrorAction SilentlyContinue | Sort-Object SequenceNumber)[-1]
    if ($after -and (-not $before -or $after.SequenceNumber -ne $before.SequenceNumber)) {
        return @{ Ok = $true; Message = 'Punto de restauración creado.' }
    }
    $when = ''
    if ($after) {
        $t = $after.CreationTime
        if ($t -isnot [datetime]) { $t = [Management.ManagementDateTimeConverter]::ToDateTime([string]$t) }
        $when = ' El más reciente es del ' + $t.ToString('g') + '.'
    }
    @{ Ok = $true; Message = "Windows no creó uno nuevo: sólo permite uno cada 24 horas.$when" }
}

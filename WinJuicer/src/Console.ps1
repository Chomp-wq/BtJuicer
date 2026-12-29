# The console front end: menus, confirmations and result screens. Everything it
# does goes through the engine; nothing here changes the machine by itself.

# Interactive: prompts are allowed. Screen: the full-screen menu, which clears
# between screens and waits for a key; off when run with parameters.
$script:Interactive = $true
$script:Screen = $true

$script:StateMarks = @{
    Aplicado  = @('[x]', 'Green')
    Parcial   = @('[~]', 'Yellow')
    Pendiente = @('[ ]', 'Gray')
    NoAplica  = @('[-]', 'DarkGray')
    Error     = @('[!]', 'Red')
}
$script:SeverityColors = @{ Alto = 'Red'; Medio = 'Yellow'; Bajo = 'Cyan'; Info = 'Gray'; Ok = 'Green' }
$script:LevelColors = @{ 0 = 'Cyan'; 1 = 'Green'; 2 = 'Yellow'; 3 = 'Red' }
$script:StartupVerdictColors = @{ Prescindible = 'Green'; Opcional = 'Yellow'; Necesario = 'Cyan' }
$script:VerdictMarks = @{ Recomendado = @('+', 'Green'); Opcional = @(' ', 'DarkGray'); NoRecomendado = @('-', 'DarkGray') }
$script:RebootLabels = @{
    Reinicio   = 'Reinicia el equipo para completar'
    Sesion     = 'Cierra sesión y vuelve a entrar para completar'
    Explorador = 'Hay que reiniciar el Explorador para'
}

# --- Primitives --------------------------------------------------------------

function Get-JuicerConsoleWidth {
    try { return [Math]::Max(60, [Math]::Min(110, $Host.UI.RawUI.WindowSize.Width - 2)) } catch { return 100 }
}

# One paragraph as lines of at most Max characters, broken between words.
function Split-JuicerText {
    param([string]$Text, [int]$Max)
    $line = ''
    foreach ($w in ($Text -split '\s+' | Where-Object { $_ })) {
        if ($line -and ($line.Length + 1 + $w.Length) -gt $Max) {
            $line
            $line = $w
        } elseif ($line) {
            $line = "$line $w"
        } else {
            $line = $w
        }
    }
    if ($line) { $line }
}

function Write-JuicerWrapped {
    param([string]$Text, [int]$Indent = 4, [string]$Color = 'Gray')
    if (-not $Text) { return }
    $max = [Math]::Max(30, (Get-JuicerConsoleWidth) - $Indent)
    $pad = ' ' * $Indent
    foreach ($paragraph in ($Text -split "`n")) {
        # The blank between two blocks of a long text (what an uninstall removes and what stays) is part of it.
        if (-not $paragraph.Trim()) { Write-Host ''; continue }
        foreach ($line in @(Split-JuicerText $paragraph $max)) { Write-Host ($pad + $line) -ForegroundColor $Color }
    }
}

# What the last wrong choice said, once.
function Write-JuicerNotice {
    if (-not $script:MenuNotice) { return }
    Write-JuicerWrapped $script:MenuNotice 2 'Yellow'
    $script:MenuNotice = ''
}

# Loading: the header of a «Leyendo…» that the real screen replaces a moment later. The notice waits for
# that one: here it would be cleared before anybody could read it.
function Write-JuicerHeader {
    param([string]$Section = '', [switch]$Loading)
    if ($script:Screen) { try { [Console]::Clear() } catch { Write-Verbose 'Sin consola' } }
    Write-Host ''
    Write-Host '  WIN JUICER' -ForegroundColor Yellow -NoNewline
    Write-Host '  exprime Windows 10 y 11, sin humo' -ForegroundColor DarkGray
    Write-Host ('  ' + ('─' * 46)) -ForegroundColor DarkGray
    # The main menu says which version this is; in the other screens it would only push the text down.
    if (-not $Section) { Write-Host ('  ' + (Format-JuicerVersion (Get-JuicerVersion))) -ForegroundColor DarkGray }
    if (-not $Loading) { Write-JuicerNotice }
    if ($Section) {
        Write-Host "  $Section" -ForegroundColor White
        Write-Host ''
    }
}

# Set when Read-Host returned $null: standard input is closed (a pipe that ended, Ctrl+Z), so
# nobody can answer any more. Menus that would loop on an empty answer leave instead.
$script:InputClosed = $false
# What the last wrong choice said: the next screen prints it under its header (a menu clears
# the screen, so saying it right away would be erased before it could be read).
$script:MenuNotice = ''

function Read-JuicerChoice {
    param([string]$Prompt = 'Elige')
    Write-Host ''
    Write-Host "  $Prompt" -ForegroundColor Cyan -NoNewline
    $answer = $null
    try {
        $answer = Read-Host ' '
    } catch {
        # With powershell -NonInteractive, Read-Host throws instead of waiting: nobody can answer either.
        if ($_.Exception.GetBaseException() -isnot [InvalidOperationException]) { throw }
        Write-Verbose "Sin entrada: $_"
    }
    if ($null -eq $answer) { $script:InputClosed = $true; return '' }
    $answer.Trim()
}

# For the default branch of a menu: brief, and nothing for an empty answer (Intro just redraws).
function Write-JuicerInvalidChoice {
    param([string]$Choice)
    $c = ([string]$Choice).Trim()
    if (-not $c) { return }
    if ($c.Length -gt 20) { $c = $c.Substring(0, 19) + '…' }
    $script:MenuNotice = "Opción no válida: $c"
}

# The same where numbers of a list from 1 to Max are asked for: which of them are not there, or that it
# was no number at all. Nothing when all of them are.
function Write-JuicerInvalidNumbers {
    param([string]$Choice, [int]$Max)
    $missing = @()
    foreach ($part in ($Choice -split '[,\s]+' | Where-Object { $_ })) {
        if ($part -notmatch '^\d+(-\d+)?$') { Write-JuicerInvalidChoice $Choice; return }
        if (@(Get-JuicerNumbers $part $Max).Count -eq 0) { $missing += $(if ($part.Length -gt 20) { $part.Substring(0, 19) + '…' } else { $part }) }
    }
    if ($missing.Count -eq 0) { return }
    $script:MenuNotice = if ($missing.Count -eq 1 -and $missing[0] -notlike '*-*') { "No existe el número $($missing[0])." } else { "No existen los números $(($missing | Select-Object -First 5) -join ', ')." }
}

# One number out of what was typed, for a list from 1 to Max. 0 when it was not one, and the next screen says why.
function Select-JuicerListNumber {
    param([string]$Choice, [int]$Max)
    $n = @(Get-JuicerNumbers $Choice $Max)
    if ($n.Count -eq 1) { Write-JuicerInvalidNumbers $Choice $Max; return $n[0] }
    if ($n.Count -gt 1) { $script:MenuNotice = 'Elige un solo número.' } else { Write-JuicerInvalidNumbers $Choice $Max }
    0
}

# The same, asked for: 0 too for Intro, which goes back without a word.
function Read-JuicerListNumber {
    param([int]$Max, [string]$Prompt = 'Número del juego')
    Select-JuicerListNumber (Read-JuicerChoice $Prompt) $Max
}

function Confirm-JuicerAction {
    param([string]$Prompt)
    if (-not $script:Interactive) { return $true }
    $a = Read-JuicerChoice "$Prompt (S/N)"
    $a -match '^(s|si|sí|y|yes)$'
}

# After a question that nobody could answer (a pipe that ended, -NonInteractive): a script must not take
# «nothing done» for «done». Whoever calls it returns 2.
function Write-JuicerNobodyThere {
    Write-Host '  No hay nadie para contestar: añade -Si para hacerlo sin preguntar.' -ForegroundColor Yellow
}

# Level 3 asks for the word, not a keystroke: it should take a decision.
function Confirm-JuicerRisk {
    param([hashtable]$Tweak)
    Write-Host ''
    Write-Host "  EXTREMO: $($Tweak.Title)" -ForegroundColor Red
    Write-JuicerWrapped "Ganas: $($Tweak.Gain)" 4 'Gray'
    Write-JuicerWrapped "Pierdes: $($Tweak.Cost)" 4 'Yellow'
    $a = Read-JuicerChoice 'Escribe SI para aplicarlo, o Intro para saltarlo'
    $a -ceq 'SI' -or $a -ceq 'SÍ'
}

# Something with Ask in the catalog costs more than its name says (WSL and Hyper-V turn the hypervisor
# on, which games pay for): before turning it on, that is said. With nobody there (-Si), having named
# it was the yes.
function Confirm-JuicerCost {
    param([hashtable]$Tweak)
    if (-not $script:Interactive) { return $true }
    Write-Host ''
    Write-Host "  $($Tweak.Title)" -ForegroundColor White
    Write-JuicerWrapped $Tweak.Cost 4 'Yellow'
    Confirm-JuicerAction '¿Lo activo?'
}

# The two tweaks that restart the wired card: the network goes away for some seconds, both when they are put and
# when they are taken away. Whoever applies, re-applies or undoes one of them says it first.
$script:NetCutTweaks = 'reparar.tarjetared', 'red.eee'

function Get-JuicerNetCutNotice {
    param([switch]$Undo)
    $text = 'Internet se va a cortar unos segundos. No lo hagas en mitad de una partida.'
    if ($Undo) { return $text }
    "$text Si la red no vuelve en 20 segundos, se deja como estaba."
}

# With nobody there (-Si), having asked for it was the yes.
function Confirm-JuicerNetCut {
    param([string]$Title, [switch]$Undo)
    if (-not $script:Interactive) { return $true }
    Write-Host ''
    if ($Title) { Write-Host "  $Title" -ForegroundColor White }
    Write-JuicerWrapped (Get-JuicerNetCutNotice -Undo:$Undo) $(if ($Title) { 4 } else { 2 }) 'Yellow'
    Confirm-JuicerAction '¿Seguir?'
}

function Wait-JuicerKey {
    if (-not $script:Screen) { return }
    Write-Host ''
    Write-Host '  Pulsa Intro para volver' -ForegroundColor DarkGray -NoNewline
    [void](Read-Host ' ')
}

# An FPS typed by hand: 0 for Intro (the recommended one), a whole number from 20 to 1000
# (178.5 and 178,5 are rounded); anything else is said and asked again, never silently
# turned into the recommended value.
function Read-JuicerFpsInput {
    while ($true) {
        $f = (Read-JuicerChoice 'FPS (Intro: el recomendado)').Trim()
        if (-not $f) { return 0 }
        $n = 0.0
        if ($f -match '^\d+([.,]\d+)?$' -and [double]::TryParse($f.Replace(',', '.'), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
            $r = [Math]::Round($n, [MidpointRounding]::AwayFromZero)
            if ($r -ge 20 -and $r -le 1000) { return [int]$r }
        }
        Write-JuicerWrapped 'FPS no válido: escribe un número entero de 20 a 1000.' 2 'Yellow'
    }
}

# Rows of @(key, label, description), aligned to the longest label of the menu; the description goes on
# below itself when it does not fit. A null row (an option that does not apply) is left out.
function Write-JuicerMenu {
    param([object[]]$Items)
    $rows = New-Object System.Collections.ArrayList
    $w = 20
    foreach ($i in $Items) {
        if ($null -eq $i) { continue }
        [void]$rows.Add($i)
        $w = [Math]::Max($w, ([string]$i[1]).Length)
    }
    $w = [Math]::Min(34, $w)
    $col = 7 + $w
    $room = (Get-JuicerConsoleWidth) - $col
    foreach ($i in $rows) {
        Write-Host ('  {0,2}  ' -f $i[0]) -ForegroundColor Yellow -NoNewline
        $label = [string]$i[1]
        $lines = @(Split-JuicerText ([string]$i[2]) ([Math]::Max(20, $room)))
        if ($lines.Count -eq 0) { Write-Host $label -ForegroundColor White; continue }
        if ($label.Length -gt $w -or $room -lt 20) {
            Write-Host $label -ForegroundColor White
            Write-JuicerWrapped ([string]$i[2]) 6 'DarkGray'
            continue
        }
        Write-Host ("{0,-$w} " -f $label) -ForegroundColor White -NoNewline
        Write-Host $lines[0] -ForegroundColor DarkGray
        foreach ($l in @($lines | Select-Object -Skip 1)) { Write-Host ((' ' * $col) + $l) -ForegroundColor DarkGray }
    }
}

function Get-JuicerNumbers {
    param([string]$Text, [int]$Max)
    $out = @()
    foreach ($part in ($Text -split '[,\s]+' | Where-Object { $_ })) {
        # [long] with TryParse: a huge number is ignored instead of throwing, and a range is
        # clamped to 1..Max before it is expanded so «1-2000000000» cannot build a giant array.
        [long]$a = 0
        [long]$b = 0
        if ($part -match '^(\d+)-(\d+)$') {
            if ([long]::TryParse($Matches[1], [ref]$a) -and [long]::TryParse($Matches[2], [ref]$b)) {
                $lo = [Math]::Max(1L, [Math]::Min($a, $b))
                $hi = [Math]::Min([long]$Max, [Math]::Max($a, $b))
                if ($lo -le $hi) { $out += [int]$lo..[int]$hi }
            }
        } elseif ($part -match '^\d+$') {
            if ([long]::TryParse($part, [ref]$a) -and $a -ge 1 -and $a -le $Max) { $out += [int]$a }
        }
    }
    @($out | Where-Object { $_ -ge 1 -and $_ -le $Max } | Select-Object -Unique)
}

# --- Tweaks and results ----------------------------------------------------

# Verdicts for this machine. Reading the hardware takes a few seconds, so it
# happens once, the first time a screen needs it.
$script:ConsoleAdvice = $null

function Get-JuicerConsoleAdvice {
    if ($null -eq $script:ConsoleAdvice) {
        try {
            $script:ConsoleAdvice = Get-JuicerAdvice (Get-JuicerHardwareProfile)
        } catch {
            Write-JuicerLog "No se pudo leer el hardware para recomendar: $_"
            $script:ConsoleAdvice = @{}
        }
    }
    $script:ConsoleAdvice
}

function Write-JuicerTweakLine {
    param([int]$Number, [hashtable]$Tweak, [hashtable]$State, [hashtable]$Advice)
    $mark = $script:StateMarks[$State.State]
    Write-Host ('  {0} ' -f $mark[0]) -ForegroundColor $mark[1] -NoNewline
    $v = if ($Advice -and $Advice[$Tweak.Id]) { $script:VerdictMarks[$Advice[$Tweak.Id].Verdict] } else { @(' ', 'DarkGray') }
    Write-Host $v[0] -ForegroundColor $v[1] -NoNewline
    Write-Host ('{0,3}  ' -f $Number) -ForegroundColor Yellow -NoNewline
    $title = $Tweak.Title
    $w = (Get-JuicerConsoleWidth) - 37
    if ($title.Length -gt $w) { $title = $title.Substring(0, $w - 1) + '…' }
    Write-Host ("{0,-$w}" -f $title) -NoNewline
    Write-Host (' {0,-12} ' -f $script:LevelNames[[int]$Tweak.Level]) -ForegroundColor $script:LevelColors[[int]$Tweak.Level] -NoNewline
    Write-Host ('impacto {0}' -f $Tweak.Impact.ToLowerInvariant()) -ForegroundColor DarkGray
}

function Write-JuicerLegend {
    param([switch]$Advice)
    Write-Host ''
    Write-Host '  [x] aplicado  [~] a medias  [ ] sin aplicar  [-] no aplica aquí  [!] no se pudo leer' -ForegroundColor DarkGray
    if ($Advice) { Write-Host '  +  recomendado para este equipo    -  no recomendado aquí' -ForegroundColor DarkGray }
}

function Show-JuicerTweakDetail {
    param([hashtable]$Tweak, [hashtable]$State, [hashtable]$Advice)
    Write-Host "  $($Tweak.Title)" -ForegroundColor White
    $rb = @{ No = 'efecto inmediato'; Explorador = 'reinicia el Explorador'; Sesion = 'al volver a iniciar sesión'; Reinicio = 'tras reiniciar' }[$Tweak.Reboot]
    Write-Host ('  {0} · impacto {1} · {2}' -f $script:LevelNames[[int]$Tweak.Level], $Tweak.Impact.ToLowerInvariant(), $rb) -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  Qué hace' -ForegroundColor Cyan; Write-JuicerWrapped $Tweak.What
    Write-Host '  Qué ganas' -ForegroundColor Cyan; Write-JuicerWrapped $Tweak.Gain
    Write-Host '  Qué cuesta' -ForegroundColor Cyan; Write-JuicerWrapped $Tweak.Cost
    Write-Host ''
    $label = @{ Aplicado = 'Aplicado'; Parcial = 'Aplicado a medias'; Pendiente = 'Sin aplicar'; NoAplica = 'No aplica'; Error = 'Error al leer el estado' }[$State.State]
    Write-Host "  Estado: $label" -ForegroundColor $script:StateMarks[$State.State][1]
    if ($State.Reason) { Write-JuicerWrapped $State.Reason 4 'DarkGray' }
    if ($Advice -and $Advice[$Tweak.Id]) {
        $a = $Advice[$Tweak.Id]
        $label = @{ Recomendado = 'Recomendado'; Opcional = 'Opcional'; NoRecomendado = 'No recomendado' }[$a.Verdict]
        Write-Host "  Para este equipo: $label" -ForegroundColor $(if ($a.Verdict -eq 'Recomendado') { 'Green' } else { 'Gray' })
        Write-JuicerWrapped $a.Reason 4 'DarkGray'
    }
    if ($State.Pending.Count -gt 0 -and $State.State -ne 'NoAplica') {
        Write-Host '  Cambiaría:' -ForegroundColor DarkGray
        foreach ($a in $State.Pending) { Write-JuicerWrapped ('· ' + (Format-JuicerAction $a)) 6 'DarkGray' }
    }
    if ($State.Undoable) { Write-Host '  Win Juicer guarda cómo estaba antes: se puede deshacer.' -ForegroundColor DarkGray }
    # What -Aplicar and -Deshacer take, and what some advice quotes. Only the catalog's: a game's id is its path.
    if (Find-JuicerTweak $Tweak.Id) { Write-Host "  Identificador: $($Tweak.Id)" -ForegroundColor DarkGray }
}

function Show-JuicerResults {
    param([object[]]$Results)
    Write-Host ''
    $marks = @{
        Aplicado = @('[ok]', 'Green'); Deshecho = @('[ok]', 'Green'); YaEstaba = @('[= ]', 'DarkGray'); Simulado = @('[..]', 'Cyan')
        NoAplica = @('[--]', 'DarkGray'); NadaQueDeshacer = @('[--]', 'DarkGray'); Error = @('[!!]', 'Red'); NoSeMantuvo = @('[~ ]', 'Yellow')
        Pendiente = @('[>>]', 'Yellow')
    }
    $notes = @{ YaEstaba = 'ya estaba así'; NoAplica = 'no aplica'; NadaQueDeshacer = 'nada que deshacer'; Pendiente = 'al cerrar el juego' }
    foreach ($r in $Results) {
        $m = $marks[$r.Outcome]
        Write-Host "  $($m[0]) " -ForegroundColor $m[1] -NoNewline
        Write-Host $r.Title -NoNewline
        if ($notes[$r.Outcome]) { Write-Host " — $($notes[$r.Outcome])" -ForegroundColor DarkGray -NoNewline }
        Write-Host ''
        if ($r.Message) { Write-JuicerWrapped $r.Message 7 $(if ($r.Outcome -eq 'Error') { 'Red' } else { 'DarkGray' }) }
        if ($r.Outcome -eq 'Simulado') { foreach ($c in $r.Changes) { Write-JuicerWrapped "· $c" 7 'DarkGray' } }
    }
    $done = @($Results | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'NoSeMantuvo' })
    foreach ($kind in 'Reinicio', 'Sesion', 'Explorador') {
        $need = @($done | Where-Object { $_.Reboot -eq $kind })
        if ($need.Count -gt 0) {
            Write-Host ''
            Write-JuicerWrapped ('{0}: {1}.' -f $script:RebootLabels[$kind], (($need | ForEach-Object { $_.Title }) -join ', ')) 2 'Yellow'
        }
    }
    if ($script:Interactive -and @($done | Where-Object { $_.Reboot -eq 'Explorador' }).Count -gt 0) {
        if (Confirm-JuicerAction 'Se cerrarán las ventanas de carpetas. ¿Reinicio el Explorador ahora?') {
            if (-not (Restart-JuicerExplorer)) { Write-JuicerWrapped (Get-JuicerExplorerHelp) 2 'Yellow' }
        }
    }
}

# The results and a key to go on: a menu clears the screen for its next turn, so what nobody waits for
# is never read.
function Show-JuicerResultsAndWait {
    param([object[]]$Results)
    $list = @($Results | Where-Object { $_ })
    if ($list.Count -gt 0) {
        Show-JuicerResults $list
    } else {
        Write-Host ''
        Write-Host '  No había nada que cambiar.' -ForegroundColor DarkGray
    }
    Wait-JuicerKey
}

# The exit code of a batch: 1 when something failed or Windows did not keep it. Waiting for a game to
# close is neither.
function Get-JuicerExitCode {
    param([object[]]$Results)
    if (@($Results | Where-Object { $_ -and $_.Outcome -in 'Error', 'NoSeMantuvo' }).Count -gt 0) { return 1 }
    0
}

# The steps of a repair (the network, Windows Update). What a tool of Windows wrote is only shown when it
# failed; the other steps are ours, and what they say is worth reading (the copy's restoring order).
function Write-JuicerSteps {
    param([object[]]$Steps)
    foreach ($s in $Steps) {
        Write-Host ('  {0} {1}' -f $(if ($s.Ok) { '[ok]' } else { '[!!]' }), $s.Step) -ForegroundColor $(if ($s.Ok) { 'Green' } else { 'Red' })
        if ($s.Output -and (-not $s.Ok -or $s.Step -notlike '*.exe *')) { Write-JuicerWrapped (([string]$s.Output).Trim()) 7 $(if ($s.Ok) { 'Gray' } else { 'Yellow' }) }
    }
}

# --- Applying many -----------------------------------------------------------

function Invoke-JuicerTweakSet {
    param([object[]]$Tweaks, [switch]$Simulate, [switch]$AcceptRisk, [switch]$NoRestorePoint)
    $results = @()
    $toApply = @()
    foreach ($t in $Tweaks) {
        if ($t.Level -ge 3 -and -not $Simulate -and -not $AcceptRisk) {
            if (-not $script:Interactive -or -not (Confirm-JuicerRisk $t)) {
                $results += New-JuicerResult $t 'NoAplica' 'Saltado: los ajustes Extremo se confirman uno a uno (o con -AceptoRiesgos).'
                continue
            }
        }
        if ($t.Ask -and -not $Simulate -and -not (Confirm-JuicerCost $t)) {
            $results += New-JuicerResult $t 'NoAplica' 'Saltado: has elegido no activarlo.'
            continue
        }
        # Only when there is something to change: put already, or not for this PC, the network does not notice.
        if ($t.Id -in $script:NetCutTweaks -and -not $Simulate -and (Get-JuicerTweakState $t).State -notin 'Aplicado', 'NoAplica' -and -not (Confirm-JuicerNetCut $t.Title)) {
            $results += New-JuicerResult $t 'NoAplica' 'Saltado: has elegido no cortar ahora la red.'
            continue
        }
        $toApply += $t
    }
    if (-not $Simulate -and -not $NoRestorePoint -and $toApply.Count -gt 0) {
        Write-Host ''
        Write-Host '  Creando punto de restauración…' -ForegroundColor DarkGray
        $rp = New-JuicerRestorePoint
        # No restore point and something Extremo to apply: with somebody there, that is theirs to decide.
        # Without anybody, -AceptoRiesgos was that yes (and without it nothing Extremo got this far).
        $q = $(if ($script:Interactive) { Format-JuicerNoRestorePointConfirm $rp $toApply } else { '' })
        if ($q) {
            $ask = '¿Seguir sin él?'
            Write-JuicerWrapped ($q.Replace($ask, '').TrimEnd()) 2 'Yellow'
            if (-not (Confirm-JuicerAction $ask)) {
                foreach ($t in $toApply) { $results += New-JuicerResult $t 'NoAplica' 'Saltado: sin punto de restauración, has elegido no seguir.' }
                return $results
            }
        } else {
            Write-JuicerWrapped $rp.Message 2 $(if ($rp.Ok) { 'DarkGray' } else { 'Yellow' })
        }
    }
    $i = 0
    foreach ($t in $toApply) {
        $i++
        Write-Progress -Activity 'Win Juicer' -Status $t.Title -PercentComplete (100 * $i / [Math]::Max(1, $toApply.Count))
        $results += Invoke-JuicerTweak $t -Simulate:$Simulate
    }
    Write-Progress -Activity 'Win Juicer' -Completed
    $results
}

# --- Screens -----------------------------------------------------------------

# The diagnosis as a file (on the desktop without a path): what -Informe does, and G in Diagnóstico.
function Save-JuicerConsoleReport {
    param([object[]]$Findings, [string]$Path = '')
    $p = Save-JuicerAuditReport $Path (Format-JuicerHardwareSummary (Get-JuicerHardwareProfile)) $Findings -Changes (Get-JuicerReportChanges)
    Write-Host "  Informe guardado en $p"
    Write-JuicerWrapped (Get-JuicerReportNotice) 2 'DarkGray'
}

function Show-JuicerAudit {
    Write-JuicerHeader 'Diagnóstico — no cambia nada' -Loading
    if ($script:Screen) { Write-Host '  Revisando el equipo…' -ForegroundColor DarkGray }
    $findings = @(Get-JuicerAudit)
    # Once per review: this also keeps it, to compare the next one with it.
    $trend = Update-JuicerAuditState -Findings $findings
    if ($script:Screen) { Write-JuicerHeader 'Diagnóstico — no cambia nada' }
    Write-Host '  Este equipo' -ForegroundColor White
    foreach ($l in (Format-JuicerHardwareSummary (Get-JuicerHardwareProfile))) { Write-JuicerWrapped $l 5 'Gray' }
    if ($trend) { Write-Host ''; Write-JuicerWrapped $trend 2 'Cyan' }
    $area = ''
    foreach ($f in $findings) {
        if ($f.Area -ne $area) { $area = $f.Area; Write-Host ''; Write-Host "  $area" -ForegroundColor White }
        Write-JuicerFindings @($f)
    }
    $top = @($findings | Where-Object { $_.Severity -in 'Alto', 'Medio' } | Sort-Object { $script:SeverityOrder[$_.Severity] })
    Write-Host ''
    Write-Host ('  ' + ('─' * 46)) -ForegroundColor DarkGray
    if ($top.Count -eq 0) {
        Write-Host '  No hay nada grave. Los perfiles exprimen lo que queda.' -ForegroundColor Green
    } else {
        Write-Host "  Lo que más rinde arreglar, por orden:" -ForegroundColor White
        $n = 0
        foreach ($f in $top | Select-Object -First 6) {
            $n++
            Write-Host ('  {0}. ' -f $n) -ForegroundColor $script:SeverityColors[$f.Severity] -NoNewline
            Write-Host $f.Title
        }
        if (@($top | Where-Object { $_.Area -eq 'Reparación' }).Count -gt 0) {
            Write-JuicerWrapped 'Las reparaciones están en el perfil Seguro y en «Recomendado».' 2 'DarkGray'
        }
        if (@($top | Where-Object { $_.Area -in 'Overclock y BIOS', 'Estabilidad', 'Memoria', 'Gráfica', 'Pantalla' }).Count -gt 0) {
            Write-JuicerWrapped 'Lo de BIOS, overclock, memoria y pantalla no lo puede cambiar ningún programa: cada aviso dice dónde se arregla.' 2 'DarkGray'
        }
    }
    # A wrong key is asked again right here: going back would mean waiting for the whole review again.
    while ($script:Screen) {
        $c = Read-JuicerChoice 'G para guardar el informe, Intro para volver'
        if ($c -in '', '0') { return }
        if ($c -eq 'G') {
            try { Save-JuicerConsoleReport $findings } catch { Write-JuicerWrapped "No se pudo guardar el informe: $_" 2 'Red' }
            Wait-JuicerKey
            return
        }
        Write-JuicerInvalidChoice $c
        Write-JuicerNotice
    }
}

function Write-JuicerFindings {
    param([object[]]$Findings)
    foreach ($f in $Findings) {
        $tag = @{ Alto = '!!'; Medio = ' !'; Bajo = ' ·'; Info = '  '; Ok = 'ok' }[$f.Severity]
        Write-Host "  $tag " -ForegroundColor $script:SeverityColors[$f.Severity] -NoNewline
        Write-Host $f.Title -ForegroundColor $(if ($f.Severity -in 'Info', 'Ok') { 'Gray' } else { 'White' })
        if ($f.Detail -and $f.Severity -ne 'Ok') { Write-JuicerWrapped $f.Detail 5 'DarkGray' }
        if ($f.Chart) { Write-Host ('     ' + (Format-JuicerSparkline $f.Chart.Series $f.Chart.TargetMs)) -ForegroundColor Cyan }
    }
}

function Show-JuicerFineTune {
    while ($true) {
        Write-JuicerHeader 'Ajuste fino'
        Write-JuicerWrapped 'El undervolt del procesador va en la BIOS (la placa lo aplica en cada arranque, sin programas ni drivers de núcleo); el de la gráfica, en su herramienta. Valores de partida para tus componentes:' 2 'Gray'
        $gpus = @(Get-JuicerVideoControllers | ForEach-Object { Get-JuicerGpuTraits $_.Name })
        Write-JuicerFindings @(Get-JuicerTuneGuideFindings (Get-JuicerCpuInfo) $gpus (Test-JuicerLaptop))
        Write-Host ''
        Write-JuicerFindings @(Get-JuicerTuneCheck)
        Write-Host ''
        Write-JuicerMenu @(
            @('A', 'Apuntar lo que he aplicado', 'y comprobarlo en cada inicio de sesión'),
            @('O', 'Olvidarlo', 'y dejar de comprobarlo'),
            @('0', 'Volver', '')
        )
        switch ((Read-JuicerChoice 'Elige, Intro para volver').ToUpperInvariant()) {
            'A' {
                $cpu = Read-JuicerChoice 'Procesador (por ejemplo «Curve Optimizer -30»; Intro si nada)'
                $gpu = Read-JuicerChoice 'Gráfica (por ejemplo «curva 900 mV a 1900 MHz, memoria +500»; Intro si nada)'
                $tool = ''
                if ($gpu) {
                    $t = Read-JuicerChoice 'La aplica: 1 Afterburner, 2 AMD Software, 3 Intel, Intro no lo sé'
                    $tool = @{ '1' = 'Afterburner'; '2' = 'Adrenalin'; '3' = 'Intel' }[$t]
                    if (-not $tool) { $tool = '' }
                }
                if ($cpu -or $gpu) {
                    [void](Save-JuicerTuneRecord -Cpu $cpu -Gpu $gpu -GpuTool $tool)
                    if (Confirm-JuicerAction '¿Comprobarlo cada vez que inicies sesión y avisarte si algo cambia?') { Register-JuicerTuneWatch }
                }
            }
            'O' { Remove-JuicerTuneRecord; Unregister-JuicerTuneWatch }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

function Show-JuicerMeasure {
    while ($true) {
        Write-JuicerHeader 'Antes y después'
        Write-JuicerWrapped 'La primera medida se toma sola justo antes de aplicar nada por primera vez. Para que la comparación sea justa, mide recién reiniciado y con todo cerrado; el arranque sólo cambia después de reiniciar.' 2 'DarkGray'
        Write-Host ''
        Write-JuicerMenu @(
            @('1', 'Medir ahora', 'y comparar con la medida inicial'),
            @('2', 'Nueva medida inicial', 'empezar a comparar desde ahora'),
            @('0', 'Volver', '')
        )
        switch (Read-JuicerChoice) {
            '1' { Write-Host '  Midiendo…' -ForegroundColor DarkGray; Write-JuicerFindings (Invoke-JuicerMeasure); Wait-JuicerKey }
            '2' {
                if (Confirm-JuicerAction '¿Descartar la medida inicial y empezar desde ahora?') {
                    Write-JuicerFindings (Invoke-JuicerMeasure -Reset); Wait-JuicerKey
                }
            }
            '0' { return }
            # Intro alone just redraws, but a closed input can never answer: leave.
            default { if ($script:InputClosed) { return }; Write-JuicerInvalidChoice $_ }
        }
    }
}

# A path typed or dragged into the console, as the folder PowerShell is in sees it: .NET file calls read
# the process's folder, which Set-Location never changes.
function ConvertTo-JuicerFullPath {
    param([string]$Path)
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path.Trim('"', "'", ' '))
}

function Write-JuicerExported {
    param([hashtable]$Config, [string]$Path)
    Write-Host ('  Configuración guardada en {0}: {1}, {2}, {3}{4}.' -f $Path, (Format-JuicerCount @($Config.Tweaks).Count 'ajuste'), (Format-JuicerCount $Config.Toggles.Count 'preferencia'), (Format-JuicerCount @($Config.Apps).Count 'app'), $(if ($Config.Dns) { ", DNS $($Config.Dns)" } else { '' }))
}

function Show-JuicerExport {
    Write-JuicerHeader 'Exportar la configuración'
    Write-JuicerWrapped 'Guarda en un archivo lo que Win Juicer ha cambiado aquí, para importarlo en otro PC. Los programas de inicio y lo de cada juego no van: son de este equipo.' 2 'Gray'
    $name = 'winjuicer-config.json'
    $p = Read-JuicerChoice "Carpeta o archivo (Intro: $name, en el Escritorio; 0 para volver)"
    if ($p -eq '0' -or $script:InputClosed) { return }
    try {
        if (-not $p) { $p = [Environment]::GetFolderPath('Desktop') }
        $p = ConvertTo-JuicerFullPath $p
        if (Test-Path -LiteralPath $p -PathType Container) { $p = Join-Path $p $name }
        if ((Test-Path -LiteralPath $p) -and -not (Confirm-JuicerAction "$p ya existe. ¿Lo sustituyo?")) { return }
        Write-JuicerExported (Export-JuicerConfig $p) $p
        Write-JuicerWrapped 'En el otro PC: Perfiles, I.' 2 'DarkGray'
    } catch {
        Write-JuicerWrapped "No se pudo guardar: $_" 2 'Red'
    }
    Wait-JuicerKey
}

# An exported configuration, read and with what this PC will not follow already said and taken out.
# Throws, with a sentence to show, when it is not one.
function Read-JuicerConsoleImport {
    param([Parameter(Mandatory)][string]$Path)
    $cfg = Read-JuicerConfig $Path
    if ($cfg.Unknown.Count -gt 0) { Write-Host "  Se ignora lo que esta versión no conoce: $($cfg.Unknown -join ', ')" -ForegroundColor Yellow }
    # As in the window: an app this PC relies on (Game Bar on a dual-CCD X3D, Feedback Hub on
    # Insider) is not removed because another PC's file says so.
    $split = Split-JuicerImportApps $cfg.Apps (Get-JuicerHardwareProfile)
    if ($split.Needed.Count -gt 0) { Write-Host ("  No se quitarán estas apps: tu equipo las usa.`n  " + ($split.Needed -join "`n  ")) -ForegroundColor Yellow }
    $cfg.Apps = @($split.Keep)
    $cfg
}

# What was asked for and is not going to be applied, each with its reason. LeftOut: from Split-JuicerPending
# and Get-JuicerConfigTogglesLeftOut.
function Write-JuicerLeftOut {
    param([object[]]$LeftOut = @())
    $lines = @(Format-JuicerLeftOut $LeftOut)
    if ($lines.Count -eq 0) { return }
    Write-Host '  Se queda fuera:' -ForegroundColor White
    foreach ($l in $lines) { Write-JuicerWrapped $l 2 'DarkGray' }
    Write-Host ''
}

# With nothing left to apply: only when all of it is applied does it say so.
function Write-JuicerNothingToDo {
    param([object[]]$LeftOut = @())
    if (@($LeftOut | Where-Object { $_ }).Count -eq 0) { Write-Host '  Ya está todo aplicado.' -ForegroundColor Green }
    else { Write-Host '  No queda nada más que aplicar.' -ForegroundColor DarkGray }
}

# What is still to be done of a list of tweaks and, with Config, of an imported configuration (its
# preferences and components too): what does not apply, the whole list, one question for all of it and
# the work. Shared by the command line and the menu. Against: Get-JuicerAdvisedAgainst's; of those, the ones
# there is still to do are said, and applied all the same. Returns @{ Go; Results; Unread }: Go is $false when
# the answer was no, and Unread is $true when the state of something could not be read.
function Invoke-JuicerChangeSet {
    param([object[]]$Tweaks = @(), [hashtable]$Config, [object[]]$Against = @(), [switch]$Simulate, [switch]$AcceptRisk, [switch]$NoRestorePoint)
    $split = Split-JuicerPending $Tweaks
    $todo = @($split.Todo)
    $toggles = @(if ($Config) { Get-JuicerConfigToggles $Config })
    $left = @($split.LeftOut) + @(if ($Config) { Get-JuicerConfigTogglesLeftOut $Config })
    $unread = @($left | Where-Object { $_.State -eq 'Error' }).Count -gt 0
    if ($left.Count -gt 0) { Write-Host '' }
    Write-JuicerLeftOut $left
    if ($todo.Count -eq 0 -and $toggles.Count -eq 0) {
        Write-JuicerNothingToDo $left
        return @{ Go = $true; Results = @(); Unread = $unread }
    }
    # With -Si too, and in the log: a profile chosen by its name knows nothing about this PC.
    $ids = @($todo | ForEach-Object { [string]$_.Id })
    foreach ($a in @($Against | Where-Object { $_ -and $ids -contains $_.Id })) {
        $said = "Aviso: «$($a.Title)» no conviene en este equipo: $($a.Reason)"
        Write-JuicerWrapped $said 2 'Yellow'
        if (-not $Simulate) { Write-JuicerLog $said }
    }
    # Said with -Si too: what an app keeps inside does not come back.
    $lost = Get-JuicerAppRemovalWarning @($todo | ForEach-Object { [string]$_.Id })
    if ($script:Interactive -and -not $Simulate) {
        if ($left.Count -eq 0) { Write-Host '' }
        foreach ($t in $todo) { Write-Host "  · $($t.Title)$(if (Test-JuicerAppGone $t.Id) { ' (puede que no se pueda volver a instalar)' })" }
        foreach ($g in $toggles) { Write-Host "  · $($g.Text)" }
        Write-JuicerWrapped $lost 2 'Yellow'
        $q = if ($Config) { '¿Aplicar esta configuración?' } else { "¿Aplicar $(Format-JuicerCount $todo.Count 'ajuste')?" }
        if (-not (Confirm-JuicerAction $q)) { return @{ Go = $false; Results = @(); Unread = $unread } }
    } else {
        Write-JuicerWrapped $lost 2 'Yellow'
    }
    $results = @()
    if ($todo.Count -gt 0) { $results += @(Invoke-JuicerTweakSet $todo -Simulate:$Simulate -AcceptRisk:$AcceptRisk -NoRestorePoint:$NoRestorePoint) }
    foreach ($g in $toggles) {
        if ($g.On -and $g.Tweak.Ask -and -not $Simulate -and -not (Confirm-JuicerCost $g.Tweak)) {
            $results += New-JuicerResult $g.Tweak 'NoAplica' 'Saltado: has elegido no activarlo.'
            continue
        }
        if ($Simulate) { $results += Invoke-JuicerTweak $g.Target -Simulate } else { $results += @(Set-JuicerToggle $g.Tweak $g.On) }
    }
    @{ Go = $true; Results = $results; Unread = $unread }
}

function Show-JuicerImport {
    Write-JuicerHeader 'Importar una configuración'
    Write-JuicerWrapped 'Aplica lo que exportaste en otro PC, o antes en éste. Primero verás la lista entera.' 2 'Gray'
    $p = Read-JuicerChoice 'Archivo (arrástralo aquí), Intro para volver'
    if ($p -in '', '0') { return }
    $cfg = $null
    try { $cfg = Read-JuicerConsoleImport (ConvertTo-JuicerFullPath $p) } catch { Write-JuicerWrapped "$_" 2 'Red'; Wait-JuicerKey; return }
    $done = Invoke-JuicerChangeSet -Tweaks @(Get-JuicerConfigTweaks $cfg) -Config $cfg
    if (-not $done.Go) { return }
    if ($done.Results.Count -gt 0) { Show-JuicerResults $done.Results }
    Wait-JuicerKey
}

function Show-JuicerProfiles {
    $descriptions = @{
        1 = 'Reparaciones y ajustes que convienen en cualquier equipo.'
        2 = 'Más: energía al máximo, sin animaciones, sin grabación de Game Bar, sin Widgets. Cuesta batería, estética o funciones que no todos usan.'
        3 = 'Más: sin parte de la seguridad de Windows ni el índice de búsqueda. Cada ajuste de este nivel se confirma por separado.'
    }
    while ($true) {
        Write-JuicerHeader 'Perfiles'
        $journal = Read-JuicerJournal
        foreach ($lvl in 1, 2, 3) {
            $set = Get-JuicerProfile $lvl
            $pending = @($set | Where-Object { (Get-JuicerTweakState $_ $journal).State -in 'Pendiente', 'Parcial' }).Count
            Write-Host ('  {0}  ' -f $lvl) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-12}' -f $script:LevelNames[$lvl]) -ForegroundColor White -NoNewline
            Write-Host ('{0}, {1} por aplicar' -f (Format-JuicerCount $set.Count 'ajuste'), $pending) -ForegroundColor DarkGray
            Write-JuicerWrapped $descriptions[$lvl] 5 'DarkGray'
        }
        Write-Host ''
        Write-Host '  Cada nivel incluye los anteriores. Cada ajuste se puede deshacer.' -ForegroundColor DarkGray
        Write-Host ''
        Write-JuicerMenu @(
            @('E', 'Exportar', 'lo que has aplicado, a un archivo para otro PC'),
            @('I', 'Importar', 'un archivo exportado: enseña todo lo que hay antes de aplicarlo')
        )
        $c = Read-JuicerChoice 'Perfil (1-3), V para simular uno (V 2), E, I, Intro para volver'
        if ($c -in '', '0') { return }
        if ($c -eq 'E') { Show-JuicerExport; continue }
        if ($c -eq 'I') { Show-JuicerImport; continue }
        # S used to be «simular» here, while in the next screen it means «sí»: nothing is done with it.
        if ($c -match '^[sS]\s*\d?$') { $script:MenuNotice = 'Para simular ahora es V. Por ejemplo: V 2.'; continue }
        $simulate = $false
        if ($c -match '^[vV]\s*(\d)?$') {
            $simulate = $true
            $c = if ($Matches[1]) { $Matches[1] } else { Read-JuicerChoice 'Qué perfil simular (1-3)' }
        }
        if ($c -notmatch '^[123]$') { Write-JuicerInvalidNumbers $c 3; continue }
        $lvl = [int]$c
        $split = Split-JuicerPending @(Get-JuicerProfile $lvl)
        $todo = @($split.Todo)
        Write-JuicerHeader "Perfil $($script:LevelNames[$lvl])"
        Write-JuicerLeftOut $split.LeftOut
        if ($todo.Count -eq 0) {
            Write-JuicerNothingToDo $split.LeftOut
            Wait-JuicerKey
            continue
        }
        Write-Host '  Se aplicará:' -ForegroundColor White
        foreach ($t in $todo) {
            Write-Host '  · ' -ForegroundColor $script:LevelColors[[int]$t.Level] -NoNewline
            Write-Host $t.Title -NoNewline
            Write-Host "  (impacto $($t.Impact.ToLowerInvariant()))" -ForegroundColor DarkGray
            if ($t.Level -ge 2) { Write-JuicerWrapped "Cuesta: $($t.Cost)" 6 'DarkGray' }
        }
        # A profile goes by its level. What does not suit this PC is said, and left out unless they want it.
        $against = @(Get-JuicerAdvisedAgainst $todo (Get-JuicerConsoleAdvice))
        if ($against.Count -gt 0) {
            Write-Host ''
            Write-Host '  No conviene en este equipo:' -ForegroundColor Yellow
            foreach ($a in $against) { Write-JuicerWrapped "· $($a.Title): $($a.Reason)" 2 'Gray' }
        }
        if ($simulate) {
            Show-JuicerResults (Invoke-JuicerTweakSet $todo -Simulate)
            Wait-JuicerKey
            continue
        }
        # Only a written no brings them in: here Intro is the yes.
        if ($against.Count -gt 0 -and (Read-JuicerChoice '¿Dejar fuera lo que no conviene? (S/N, Intro = sí)') -notmatch '^(n|no)$') {
            $todo = @($todo | Where-Object { @($against | ForEach-Object { $_.Id }) -notcontains $_.Id })
            if ($todo.Count -eq 0) {
                Write-JuicerNothingToDo $against
                Wait-JuicerKey
                continue
            }
        }
        if (-not (Confirm-JuicerAction "¿Aplicar $(Format-JuicerCount $todo.Count 'ajuste')?")) { continue }
        Show-JuicerResults (Invoke-JuicerTweakSet $todo)
        Wait-JuicerKey
    }
}

function Show-JuicerTweakList {
    $advice = Get-JuicerConsoleAdvice
    while ($true) {
        Write-JuicerHeader 'Ajustes uno a uno'
        $journal = Read-JuicerJournal
        $catalog = @(Get-JuicerCatalog)
        $n = 0
        $numbered = @()
        foreach ($cat in $script:CategoryOrder) {
            $inCat = @($catalog | Where-Object { $_.Category -eq $cat })
            if ($inCat.Count -eq 0) { continue }
            Write-Host "  $cat" -ForegroundColor White
            foreach ($t in $inCat) {
                $n++
                $numbered += $t
                Write-JuicerTweakLine $n $t (Get-JuicerTweakState $t $journal) $advice
            }
        }
        Write-JuicerLegend -Advice
        $c = Read-JuicerChoice 'Número para ver un ajuste (o su identificador, como juegos.hags), Intro para volver'
        if ($c -in '', '0') { return }
        $t = Find-JuicerTweak $c
        if (-not $t) {
            $k = Select-JuicerListNumber $c $numbered.Count
            if (-not $k) { continue }
            $t = $numbered[$k - 1]
        }
        Show-JuicerTweakScreen $t $advice
    }
}

# One tweak: what it does, its state, and what can be done with it from here.
# Toggles (preferences, components) can also be switched the other way.
function Show-JuicerTweakScreen {
    param([hashtable]$Tweak, [hashtable]$Advice)
    $t = $Tweak
    while ($true) {
        Write-JuicerHeader $t.Category
        $s = Get-JuicerTweakState $t
        Show-JuicerTweakDetail $t $s $Advice
        $inverse = $null
        if ($t.Off) { $inverse = Get-JuicerTweakState (Get-JuicerInverseTweak $t) }
        $opts = @()
        if ($s.State -in 'Pendiente', 'Parcial') { $opts += 'A aplicar' }
        if ($s.Undoable) { $opts += 'D deshacer' }
        if ($inverse -and $inverse.State -in 'Pendiente', 'Parcial') { $opts += 'X poner lo contrario' }
        $c2 = Read-JuicerChoice (($opts + 'Intro volver') -join ' · ')
        if ($c2 -match '^[aA]$' -and $s.State -in 'Pendiente', 'Parcial') {
            if ($t.Level -ge 3 -and -not (Confirm-JuicerRisk $t)) { continue }
            if ($t.Ask -and -not (Confirm-JuicerCost $t)) { continue }
            if ($t.Id -in $script:NetCutTweaks -and -not (Confirm-JuicerNetCut)) { continue }
            $r = if ($t.Off) { @(Set-JuicerToggle $t $true) } else { @(Invoke-JuicerTweak $t) }
            Show-JuicerResults $r
            Wait-JuicerKey
        } elseif ($c2 -match '^[dD]$' -and $s.Undoable) {
            if ($t.Id -in $script:NetCutTweaks -and -not (Confirm-JuicerNetCut -Undo)) { continue }
            Show-JuicerResults @(Undo-JuicerTweak $t.Id)
            Wait-JuicerKey
        } elseif ($c2 -match '^[xX]$' -and $inverse -and $inverse.State -in 'Pendiente', 'Parcial') {
            Show-JuicerResults @(Set-JuicerToggle $t $false)
            Wait-JuicerKey
        } elseif ($c2 -in '', '0') {
            return
        } else {
            Write-JuicerInvalidChoice $c2
        }
    }
}

function Show-JuicerStartup {
    while ($true) {
        Write-JuicerHeader 'Programas de inicio' -Loading
        Write-Host '  Leyendo…' -ForegroundColor DarkGray
        # On first, then the ones Windows measured slowing the boot (slowest first).
        $items = @(Get-JuicerStartupReview | Sort-Object { -not $_.Enabled }, { -[double]$_.BootDelay }, { $_.Name })
        Write-JuicerHeader 'Programas de inicio'
        if ($items.Count -eq 0) { Write-Host '  No hay nada configurado para arrancar al iniciar sesión.' -ForegroundColor Green }
        $n = 0
        $w = (Get-JuicerConsoleWidth) - 40
        foreach ($i in $items) {
            $n++
            $mark = if ($i.Enabled) { @('[x]', 'Green') } else { @('[ ]', 'DarkGray') }
            Write-Host ('  {0} ' -f $mark[0]) -ForegroundColor $mark[1] -NoNewline
            Write-Host ('{0,3}  ' -f $n) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-28} ' -f $(if ($i.Name.Length -gt 28) { $i.Name.Substring(0, 27) + '…' } else { $i.Name })) -NoNewline
            Write-Host ('{0,-28} ' -f $i.Source) -ForegroundColor DarkGray -NoNewline
            Write-Host ('{0,-14}' -f $(if ($i.Verdict) { $i.Verdict.ToLowerInvariant() } else { '' })) -ForegroundColor $(if ($i.Verdict) { $script:StartupVerdictColors[$i.Verdict] } else { 'Gray' }) -NoNewline
            # What Windows measured (Diagnostics-Performance); nothing when it has no data.
            Write-Host (Format-JuicerBootDelay $i.BootDelay) -ForegroundColor $(if (Test-JuicerBootDelaySlow $i.BootDelay) { 'Yellow' } else { 'DarkGray' })
            if ($i.Why) { Write-JuicerWrapped $i.Why 12 'Gray' }
            $cmd = $i.Command
            if ($cmd.Length -gt $w + 30) { $cmd = $cmd.Substring(0, $w + 29) + '…' }
            Write-Host "            $cmd" -ForegroundColor DarkGray
        }
        Write-Host ''
        if (@($items | Where-Object { $_.BootDelay }).Count -gt 0) { Write-JuicerWrapped '«+N s»: lo que Windows midió que ese programa tardó de más en un arranque lento, en los últimos 30 días.' 2 'DarkGray' }
        Write-JuicerWrapped 'Desactivar no borra nada: es el mismo interruptor del Administrador de tareas; las tareas programadas se desactivan y los servicios pasan a manual. Las apps de la Tienda salen en la lista, pero se cambian en Configuración > Aplicaciones > Inicio.' 2 'DarkGray'
        # Store apps out: Win Juicer cannot switch them, and the prompt would promise more than it does.
        $junk = @($items | Where-Object { $_.Enabled -and $_.Verdict -eq 'Prescindible' -and -not $_.ReadOnly })
        $prompt = if ($junk.Count -gt 0) { "Números para activar o desactivar (ej. 2,5,7), P para desactivar los $($junk.Count) prescindibles, Intro para volver" } else { 'Números para activar o desactivar (ej. 2,5,7), Intro para volver' }
        $c = Read-JuicerChoice $prompt
        if ($c -in '', '0') { return }
        $results = @()
        if ($c -match '^[pP]$' -and $junk.Count -gt 0) {
            foreach ($i in $junk) { $results += Set-JuicerStartupItem $i $false }
            Show-JuicerResults $results
            Wait-JuicerKey
            continue
        }
        foreach ($k in (Get-JuicerNumbers $c $items.Count)) {
            $i = $items[$k - 1]
            $results += Set-JuicerStartupItem $i (-not $i.Enabled)
        }
        Write-JuicerInvalidNumbers $c $items.Count
        if ($results.Count -gt 0) { Show-JuicerResults $results; Wait-JuicerKey }
    }
}

# The task that optimizes the new games at sign-in, on or off: -MantenerJuegos and its option in Juegos.
function Set-JuicerConsoleUpkeep {
    param([bool]$On)
    if ($On) {
        [void](Register-JuicerUpkeep)
        Write-JuicerWrapped 'Activado: al iniciar sesión, los juegos nuevos se optimizan solos y los límites siguen a tu monitor.' 2 'Green'
    } else {
        [void](Unregister-JuicerUpkeep)
        Write-JuicerWrapped 'Desactivado.' 2 'Green'
    }
}

function Show-JuicerUpkeep {
    Write-JuicerHeader 'Optimizar solos los juegos nuevos'
    $on = Test-JuicerUpkeep
    Write-JuicerWrapped 'Una tarea de Windows pone, cada vez que inicias sesión, el frame pacer (y la gráfica dedicada, si hay dos) a los juegos que instalaste desde la última vez, y recalcula los ritmos si cambias de monitor. No se queda en marcha.' 2 'Gray'
    if (-not (Confirm-JuicerAction $(if ($on) { 'Está activado. ¿Lo desactivo?' } else { 'Está desactivado. ¿Lo activo?' }))) { return }
    try { Set-JuicerConsoleUpkeep (-not $on) } catch { Write-JuicerWrapped "No se pudo cambiar: $_" 2 'Red' }
    Wait-JuicerKey
}

function Show-JuicerGames {
    while ($true) {
        Write-JuicerHeader 'Juegos'
        Write-JuicerMenu @(
            @('1', 'Tus juegos', 'los encuentra solos: frame pacer y GPU en un paso'),
            @('2', 'Frame pacer', 'un ritmo por juego que se aplica solo, según tu monitor, y se calibra'),
            @('3', 'Medir FPS y frametimes', 'media, 1 % bajo, tirones y qué limita, con PresentMon'),
            @('4', 'Configurar un juego', 'GPU potente y prioridad por encima de lo normal para un .exe'),
            @('5', 'Juegos configurados', 'ver y deshacer'),
            @('6', 'Exclusiones de Defender', 'cargas más rápidas en tus bibliotecas (Extremo)'),
            @('7', 'Optimizar solos los juegos nuevos', $(if (Test-JuicerUpkeep) { 'ahora: activado' } else { 'ahora: desactivado' })),
            @('0', 'Volver', '')
        )
        $c = Read-JuicerChoice 'Elige, Intro para volver'
        switch ($c) {
            '1' { Show-JuicerGameList }
            '2' { Show-JuicerLimiter }
            '3' { Show-JuicerFrameMeasure }
            '4' { Show-JuicerConfigureGame }
            '5' { Show-JuicerConfiguredGames }
            '6' { Show-JuicerDefenderLibraries }
            '7' { Show-JuicerUpkeep }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

function Write-JuicerGameList {
    param([object[]]$Games)
    $n = 0
    foreach ($g in $Games) {
        $n++
        Write-Host ('  {0,3}. ' -f $n) -NoNewline
        Write-Host ('{0,-34} ' -f $(if ($g.Name.Length -gt 34) { $g.Name.Substring(0, 33) + '…' } else { $g.Name })) -ForegroundColor White -NoNewline
        Write-Host ('{0,-12} ' -f $g.Launcher) -ForegroundColor DarkGray -NoNewline
        $st = Format-JuicerGameStatus $g
        Write-Host $st -ForegroundColor $(if ($st -eq 'sin configurar') { 'DarkGray' } else { 'Green' }) -NoNewline
        if ($g.New) { Write-Host '  nuevo' -ForegroundColor Yellow -NoNewline }
        if ($g.Hidden) { Write-Host '  oculto' -ForegroundColor DarkGray -NoNewline }
        Write-Host ''
    }
}

function Show-JuicerGameList {
    $showHidden = $false
    while ($true) {
        Write-JuicerHeader 'Tus juegos' -Loading
        Write-Host '  Buscando juegos…' -ForegroundColor DarkGray
        $all = @(Get-JuicerGameStatus @(Get-JuicerGames -IncludeHidden))
        $hiddenCount = @($all | Where-Object { $_.Hidden }).Count
        if ($hiddenCount -eq 0) { $showHidden = $false }
        # Hidden ones («no es un juego») only show when asked, so the numbers are of what is listed.
        $games = @($all | Where-Object { $showHidden -or -not $_.Hidden })
        Write-JuicerHeader 'Tus juegos'
        if ($games.Count -eq 0 -and $hiddenCount -eq 0) { Write-JuicerWrapped 'No he encontrado juegos de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net ni Riot.' 2 'Yellow'; Wait-JuicerKey; return }
        if ($games.Count -eq 0) { Write-JuicerWrapped 'Todos tus juegos están ocultos.' 2 'Yellow' }
        Write-JuicerGameList $games
        Write-Host ''
        Write-JuicerWrapped 'Elige juegos por número (1,3,5-8, o «t» para todos) y luego qué hacer. «Optimizar» pone el límite de FPS para tu monitor y, con dos gráficas, la dedicada; se aplica solo cada vez que los abras.' 2 'Gray'
        if ($hiddenCount -gt 0) { Write-JuicerWrapped $(if ($showHidden) { 'O: volver a ocultar los ocultos.' } else { "O: mostrar los $hiddenCount ocultos." }) 2 'DarkGray' }
        $pick = Read-JuicerChoice 'Juegos (Intro para volver)'
        if ($pick -in '', '0') { return }
        if ($pick -eq 'O' -and $hiddenCount -gt 0) { $showHidden = -not $showHidden; continue }
        # «t» is every game that counts: the hidden ones stay out even when they are shown.
        $every = $pick -in 't', 'todos'
        $sel = @(if ($every) { $games | Where-Object { -not $_.Hidden } } else { Get-JuicerNumbers $pick $games.Count | ForEach-Object { $games[$_ - 1] } })
        if ($every -and $sel.Count -eq 0) { $script:MenuNotice = '«t» no cuenta los ocultos, y no hay otros.'; continue }
        if (-not $every) { Write-JuicerInvalidNumbers $pick $games.Count }
        if ($sel.Count -eq 0) { continue }
        Write-JuicerMenu @(
            @('H', 'No es un juego: ocultar', 'lo saca de esta lista y de «Optimizar todos»; no borra nada'),
            @('M', 'Volver a mostrar', 'los que ocultaste'),
            @('O', 'Optimizar', 'límite de FPS recomendado y GPU dedicada si hay dos'),
            @('F', 'Sólo límite de FPS', 'el recomendado o el que digas'),
            @('P', 'Prioridad por encima de lo normal', 'no «alta»: con alta, el equipo se puede congelar'),
            @('Q', 'Quitar lo de Win Juicer', 'límite, GPU y prioridad'),
            @('C', 'Consejos', 'qué poner dentro de cada juego para tu gráfica y tu monitor'),
            @('0', 'Volver', 'a la lista')
        )
        $key = (Read-JuicerChoice).ToUpperInvariant()
        if ($key -in '', '0') { continue }
        if ($key -eq 'C') {
            foreach ($g in $sel) {
                Write-Host ''
                Write-JuicerFindings @(Get-JuicerGameTipsHere $g)
                # The pacer's side of it: anti-cheat, why the rate, what holds it down (Reflex included), what was put in.
                Write-JuicerGamePacerInfo $g
            }
            Wait-JuicerKey
            continue
        }
        if ($key -in 'H', 'M') {
            foreach ($g in $sel) { Set-JuicerGameHidden $g.Id ($key -eq 'H') }
            Write-JuicerWrapped $(if ($key -eq 'H') { "Oculto$(if ($sel.Count -ne 1) { 's' }): $(($sel | ForEach-Object { $_.Name }) -join ', '). Ya no salen en la lista ni en «Optimizar todos»." } else { "Vuelve$(if ($sel.Count -ne 1) { 'n' }) a mostrarse: $(($sel | ForEach-Object { $_.Name }) -join ', ')." }) 2 'Green'
            Wait-JuicerKey
            continue
        }
        $what = @{ O = 'Recomendado'; F = 'Fps'; P = 'Prioridad'; Q = 'Quitar' }[$key]
        if (-not $what) { Write-JuicerInvalidChoice $key; continue }
        $fps = 0
        if ($what -eq 'Fps') { $fps = Read-JuicerFpsInput }
        # Games picked one by one are what the user asked for, even one Win
        # Juicer protected after it failed; «t» (all of them) leaves those alone.
        Show-JuicerResultsAndWait @(Invoke-JuicerGameSetup $sel $what $fps -Force:(-not $every))
    }
}

# How a game has gone from one measurement to the next: a bar for each 1 % low. Only of those taken as
# the last one was: another cap or another resolution would tell another story.
function Write-JuicerGameTrend {
    param([Parameter(Mandatory)][string]$Exe)
    $t = $null
    try { $t = Get-JuicerGameTrend $Exe } catch { Write-JuicerLog "Sin historial de ${Exe}: $_"; return }
    $low = @($t.Points | Where-Object { $_ -and $_.Comparable -and [double]$_.Low1 -gt 0 } | ForEach-Object { [double]$_.Low1 })
    if ($low.Count -ge 2) {
        Write-Host ''
        Write-JuicerWrapped ('Cómo ha ido este juego: 1 % bajo de tus {0} medidas comparables, de la más antigua ({1:N0} FPS) a la última ({2:N0} FPS).' -f $low.Count, $low[0], $low[-1]) 4 'Gray'
        Write-Host ('    ' + (Format-JuicerSparkline $low)) -ForegroundColor Cyan
    }
    if ($t.Summary) { Write-JuicerWrapped $t.Summary 4 'Gray' }
}

# Everything the pacer knows about one game, for the console: the anti-cheat
# note, the automatic rate and why that number, what holds it down, what was put
# in the game, and an offer to measure it when it never was. Game is the
# gallery's (ExeName, Name, Dir, Exe); a game known only by its .exe name works.
function Write-JuicerGamePacerInfo {
    param([Parameter(Mandatory)][hashtable]$Game, [hashtable]$Monitor)
    $exe = ConvertTo-JuicerExeName ([string]$(if ($Game.ExeName) { $Game.ExeName } else { $Game.Exe }))
    if (-not $Monitor) { try { $Monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" } }
    $name = if ($Game.Name) { [string]$Game.Name } else { $exe }
    Write-Host ''
    Write-Host "  $name ($exe)" -ForegroundColor White
    # A program many others run with (Java): no rate and no priority, and nothing here would be about this game.
    if (Test-JuicerSharedExe $exe) {
        Write-JuicerWrapped (Get-JuicerSharedExeNote $exe) 4 'Yellow'
        return
    }
    $backend = Get-JuicerFpsBackend
    $ac = ''
    try { $ac = Get-JuicerGameAntiCheat $(if ($Game.Dir) { [string]$Game.Dir } else { '' }) $exe } catch { Write-JuicerLog "Sin antitrampas de ${exe}: $_" }
    $note = Get-JuicerAntiCheatNote $ac $backend
    if ($note) { Write-JuicerWrapped $note 4 $(if ($backend -eq 'rtss') { 'Yellow' } else { 'Gray' }) }
    $auto = $null
    try { $auto = Get-JuicerRecommendedFps $exe $Monitor -Automatic } catch { Write-JuicerLog "Sin ritmo recomendado para ${exe}: $_" }
    if ($auto) {
        Write-JuicerWrapped ('Ritmo automático: {0} FPS{1}.' -f $auto.Fps, $(if ($auto.Calibrated) { ' (calibrado para tu PC)' } else { ' (para tu pantalla)' })) 4 'Gray'
        # Under the rate: why that number.
        Write-JuicerWrapped "¿Por qué este número? $($auto.Why)" 6 'DarkGray'
    }
    # Whether the calibrated rate has been checked in the game, or is still waiting for it.
    $verify = $null
    try {
        $verify = Get-JuicerPendingVerify $exe $Monitor
        $pacer = Read-JuicerPacer
        $cal = Select-JuicerCalibration $pacer.Calibrated[$exe] $Monitor
        if ((Get-JuicerCalibrationState $exe $cal $Monitor $pacer) -eq 'Activa') { Write-JuicerWrapped (Format-JuicerCalibrationCheck $cal $verify) 6 'DarkGray' }
    } catch {
        Write-JuicerLog "Sin saber si ${exe} está verificado: $_"
    }
    $manual = Get-JuicerPacerFps $exe
    if ($manual -gt 0) { Write-JuicerWrapped "Ritmo elegido por ti: $manual FPS." 4 'Gray' }
    $pacerState = $null
    try { $pacerState = & (Get-JuicerBackend).PacerState } catch { Write-JuicerLog "Sin el estado de otros limitadores: $_" }
    $cap = $null
    try { $cap = Get-JuicerEffectiveCap $exe -Monitor $Monitor -State $pacerState } catch { Write-JuicerLog "Sin ritmo efectivo de ${exe}: $_" }
    if ($cap) { Write-JuicerWrapped (Format-JuicerEffectiveCap $cap) 4 $(if ($cap.Effective -lt $cap.Requested) { 'Yellow' } else { 'Gray' }) }
    $reflex = $null
    try { $reflex = Get-JuicerReflexCapNoteHere $exe $Monitor } catch { Write-JuicerLog "Sin nota de Reflex: $_" }
    if ($reflex) { Write-JuicerWrapped $reflex 4 'Yellow' }
    $applied = Format-JuicerPacerApplied $exe -Console
    if ($applied) { Write-Host ''; Write-JuicerWrapped $applied 4 'Gray' }
    if (Test-JuicerPacerMinimal $exe) { Write-JuicerWrapped 'Modo prudente activado: sólo el límite de FPS.' 4 'Gray' }
    Write-JuicerGameTrend $exe
    # Whether it helps, from this person's own runs with and without it.
    $proof = $null
    try { $proof = Get-JuicerPacerProof @(Read-JuicerFrameHistory) $exe } catch { Write-JuicerLog "Sin comparar ${exe} con y sin frame pacer: $_" }
    if ($proof) {
        Write-Host ''
        Write-JuicerWrapped "$($proof.Title)." 4 $script:SeverityColors[$proof.Severity]
        Write-JuicerWrapped $proof.Detail 6 'DarkGray'
    }
    $raw = Get-JuicerRawCapture
    if ($raw -and $raw.Application -eq $exe) { Write-JuicerWrapped "Los datos de su última medida, fotograma a fotograma, están en $($raw.Path)." 4 'DarkGray' }
    if ($verify -and $script:Interactive -and (Confirm-JuicerAction '¿Verificar ahora si lo sostiene (45 s de juego)?')) { Invoke-JuicerVerifyLater $exe $Monitor }
    # Never measured: say how, and offer it.
    if (-not (Get-JuicerPreviousFrameResult $exe)) {
        Write-JuicerWrapped 'Todavía no has medido este juego: medirlo dice si tu PC sostiene el ritmo y qué lo limita.' 4 'DarkGray'
        if ($script:Interactive -and (Confirm-JuicerAction '¿Medir este juego ahora?')) {
            Write-JuicerWrapped $script:CalibrateAdvice 2 'Gray'
            Write-JuicerMeasureNotes $exe
            $start = Read-JuicerMeasureStart $exe
            try {
                $f = @(Invoke-JuicerFrameCapture -Seconds 60 -Process $exe @start -OnStatus ${function:Write-JuicerStatusLine})
                Write-Host ''
                Write-JuicerFindings $f
            } catch {
                Write-Host ''
                Write-JuicerWrapped "No se pudo medir: $_" 2 'Yellow'
            }
        }
    }
}

# Restores the newest copy of NVIDIA's profile store, after saying what it does.
# The CLI and the pacer menu share it. Returns the exit code.
function Invoke-JuicerNvRestoreCli {
    $backups = @(Get-JuicerNvBackups)
    if ($backups.Count -eq 0) {
        Write-JuicerWrapped 'No hay ninguna copia de los perfiles de NVIDIA: Win Juicer la hace sola antes de su primer cambio en ellos, y todavía no ha hecho ninguno.' 2 'Yellow'
        return 1
    }
    Write-JuicerWrapped ('Copia de ' + $backups[0].Date + ': ' + ($backups[0].Files -join ', ') + '.') 2 'Gray'
    Write-JuicerWrapped (Get-JuicerNvRestoreWarning) 2 'Yellow'
    if (-not (Confirm-JuicerAction '¿Restaurar los perfiles de NVIDIA desde esa copia?')) {
        Write-JuicerWrapped 'No se ha cambiado nada.' 2 'Gray'
        if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
        return 0
    }
    $r = Restore-JuicerNvProfiles $backups[0].Path
    Write-JuicerWrapped $r.Message 2 $(if ($r.Ok) { 'Green' } else { 'Yellow' })
    if ($r.Ok) { 0 } else { 1 }
}

function Show-JuicerLimiter {
    # What waited for a game to close, what an older recipe left behind, and
    # a game that started failing after it was optimized.
    $fixes = @()
    $safety = @{ Protected = @(); Warned = @() }
    try {
        # A change that is refused now (an anti-cheat, with RivaTuner) comes back as NoAplica, with the reason.
        $fixes = @(@(Invoke-JuicerPacerPending) + @(Repair-JuicerGameSetups) | Where-Object { $_.Outcome -in 'Aplicado', 'Deshecho', 'Error', 'NoAplica' })
        $safety = Update-JuicerGameSafety
    } catch {
        # Its file was busy (another copy of Win Juicer, an antivirus): the same will be done the next time.
        Write-JuicerLog "Frame pacer, al abrir su menú: $_"
    }
    while ($true) {
        Write-JuicerHeader 'Frame pacer'
        if ($fixes.Count -gt 0) { Show-JuicerResults $fixes; $fixes = @() }
        foreach ($p in @($safety.Protected)) { Write-JuicerWrapped (Format-JuicerSafeNote (Get-JuicerGameSafe $p.Exe) $p.Name) 2 'Yellow'; Write-Host '' }
        foreach ($p in @($safety.Warned)) {
            $w = Format-JuicerSafetyWarning $p
            Write-JuicerFindings @(New-JuicerFinding 'Juegos' $(if ($p.Worse) { 'Medio' } else { 'Info' }) $w.Title $w.Detail)
            Write-JuicerWrapped 'En este menú: T es el modo prudente y Q le quita el frame pacer.' 5 'DarkGray'
            Write-Host ''
        }
        $safety = @{ Protected = @(); Warned = @() }
        $pacer = $null
        try { $pacer = Read-JuicerPacer } catch { Write-JuicerWrapped "$_" 2 'Yellow'; Wait-JuicerKey; return }
        $waiting = @($pacer.Pending.Keys)
        if ($waiting.Count -gt 0) { Write-JuicerWrapped "Esperando a que cierres $($waiting -join ', '): Win Juicer no toca el perfil de un juego abierto. Se aplicará la próxima vez que abras este menú con el juego cerrado." 2 'Yellow' }
        $m = $null
        try { $m = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
        $backend = Get-JuicerFpsBackend
        Write-JuicerWrapped ('Marca el ritmo con: ' + (Format-JuicerFpsBackend $backend) + '.' + $(if (-not $backend) { ' Instálalo desde «Instalar programas» (9) del menú principal.' } else { '' })) 2 'Gray'
        if ($m) {
            $cap = Get-JuicerFpsCap ([int]$m.Display.Hz) (Resolve-JuicerMonitorUse $m) $null $(if ($m.Vrr) { [int]$m.Vrr.Min } else { 0 }) @() ([double]$m.Display.ExactHz) (Get-JuicerVrrTop $m)
            Write-JuicerWrapped ('Tu pantalla: ' + (Format-JuicerMonitor $m) + '. Cómo la usas: ' + (Get-JuicerMonitorModes)[$m.Mode] + ". Ritmo recomendado: $($cap.Fps) FPS. $($cap.Why)") 2 'Gray'
        }
        $limits = @(Get-JuicerFpsLimits)
        # Read once for the whole list: the other limiters, and the card's maker.
        $otherLimiters = $null
        try { $otherLimiters = & (Get-JuicerBackend).PacerState } catch { Write-JuicerLog "Sin el estado de otros limitadores: $_" }
        $gpuVendor = Get-JuicerMainGpuVendor
        # The games whose calibrated rate nobody has checked yet.
        $verify = @()
        Write-Host ''
        $n = 0
        foreach ($g in $limits) {
            $n++
            $fps = if ($g.Exact -gt 0 -and $g.Backend -eq 'rtss') { '{0:N2} FPS' -f $g.Exact } elseif ($g.Fps) { "$($g.Fps) FPS" } else { 'sin ritmo ahora' }
            # The one for this monitor setup (else the latest of another, which is not used).
            $cal = Select-JuicerCalibration $pacer.Calibrated[$g.Exe] $m
            # Its age only when it is the calibration in force on this monitor, used this way, with no rate of yours over it.
            $calState = Get-JuicerCalibrationState $g.Exe $cal $m $pacer
            $changes = @()
            if ($calState -eq 'Activa' -and $cal.Fingerprint -is [hashtable]) { try { $changes = @(Get-JuicerCalibrationChanges $cal.Fingerprint (Get-JuicerCalibrationFingerprint $g.Exe)) } catch { Write-JuicerLog "Sin huella de $($g.Exe): $_" } }
            $age = $(if ($calState -eq 'Activa') { Get-JuicerCalibrationAge ([string]$cal.Date) ([int]$cal.Fps) -Changes $changes } else { $null })
            $calText = if ($age) { " ($($age.Text))" } elseif ($calState -eq 'OtroMonitor') { ' (calibración de otro monitor o modo)' } elseif ($calState -eq 'Activa') { ' (calibrado)' } else { '' }
            Write-Host ('  {0,2}. {1}: {2}{3}{4}' -f $n, $g.Exe, $fps, $calText, $(if ((Get-JuicerPacerPriority $g.Exe) -eq 'Latencia') { ' [latencia]' } else { '' }))
            if ($age -and $age.Stale) { Write-JuicerWrapped $age.Hint 6 'DarkGray' }
            if ($calState -eq 'Activa') {
                $check = $null
                try { $check = Get-JuicerPendingVerify $g.Exe $m -Limits $limits } catch { Write-JuicerLog "Sin saber si $($g.Exe) está verificado: $_" }
                if ($check) { $verify += $g.Exe }
                Write-JuicerWrapped (Format-JuicerCalibrationCheck $cal $check) 6 'DarkGray'
            }
            # What the game really gets, when something sits under what is asked.
            if ($g.Fps) {
                $eff = $null
                try { $eff = Get-JuicerEffectiveCap $g.Exe -Requested ([int]$g.Fps) -Monitor $m -State $otherLimiters -Backend $backend -GpuVendor $gpuVendor } catch { Write-JuicerLog "Sin ritmo efectivo de $($g.Exe): $_" }
                if ($eff -and $eff.Effective -lt $eff.Requested) { Write-JuicerWrapped (Format-JuicerEffectiveCap $eff) 6 'Yellow' }
            }
        }
        if ($n -eq 0) { Write-Host '  Ningún juego con frame pacer todavía.' -ForegroundColor DarkGray }
        $conflicts = @(Get-JuicerPacerConflictsHere)
        if ($conflicts.Count -gt 0) { Write-Host ''; Write-JuicerFindings $conflicts }
        Write-Host ''
        $verifyRow = $null
        if ($verify.Count -gt 0) { $verifyRow = @('V', 'Verificar un juego', 'mide 45 s con el ritmo calibrado y comprueba que lo sostiene') }
        Write-JuicerMenu @(
            @('A', 'Añadir un juego', 'por nombre del .exe, con el ritmo recomendado o el tuyo'),
            @('M', 'Añadir los juegos medidos', (@(Get-JuicerUnlimitedGames) -join ', ')),
            @('C', 'Calibrar un juego', 'lo mide 60, 90 o 120 s con su ritmo, te propone otro y, si aceptas, lo ajusta'),
            $verifyRow,
            @('P', 'Prioridad de un juego', 'fluidez, o latencia mínima (por encima de los Hz al calibrar)'),
            @('Q', 'Quitar el frame pacer a un juego', 'por número'),
            @('U', 'Cómo usas tu monitor', 'VRR, ELMB/DyAc u otro estroboscopio, o frecuencia fija'),
            @('D', 'Tu monitor es OLED', $(if ($m) { $o = Get-JuicerMonitorOledOverride $m; 'ahora: ' + $(if ($null -eq $o) { 'según su nombre (' + $(if (Test-JuicerMonitorOled $m) { 'OLED' } else { 'no OLED' }) + ')' } elseif ($o) { 'sí, lo dices tú' } else { 'no, lo dices tú' }) } else { 'si el nombre no lo delata' })),
            @('E', 'Motor', "ahora: $($pacer.Engine); con estrobo, RivaTuner admite décimas"),
            @('O', 'Olvidar las calibraciones', 'volver al ritmo recomendado'),
            @('R', 'Recalcular los ritmos', 'con el modo y la frecuencia de ahora'),
            @('G', 'Ver un juego', 'qué se ha puesto, por qué ese ritmo, qué lo limita y si tiene antitrampas'),
            @('T', 'Modo prudente de un juego', 'sólo el límite, sin tocar la V-Sync ni la cola de fotogramas'),
            @('N', 'Restaurar los perfiles de NVIDIA', 'la copia que se hizo antes del primer cambio (sustituye todos los perfiles)'),
            @('0', 'Volver', '')
        )
        switch ((Read-JuicerChoice 'Elige, Intro para volver').ToUpperInvariant()) {
            'A' {
                $exe = Read-JuicerChoice 'Nombre del .exe (por ejemplo cs2.exe)'
                if ($exe -in '', '0') { continue }
                $fps = Read-JuicerFpsInput
                Show-JuicerResultsAndWait @(if ($fps -gt 0) { Set-JuicerPacerFps $exe $fps $m } else { Add-JuicerFpsLimit $exe 0 $m })
            }
            'M' { Show-JuicerResultsAndWait @(foreach ($g in @(Get-JuicerUnlimitedGames)) { Add-JuicerFpsLimit $g }) }
            'C' {
                $q = Read-JuicerListNumber $limits.Count
                if (-not $q) { continue }
                $calExe = $limits[$q - 1].Exe
                Write-JuicerWrapped $script:CalibrateAdvice 2 'Gray'
                Write-JuicerMeasureNotes $calExe
                $secs = Read-JuicerCalibrateSeconds
                $start = Read-JuicerMeasureStart $calExe
                try {
                    $f = @(Invoke-JuicerPacerCalibration -Exe $calExe -Seconds $secs @start -OnStatus ${function:Write-JuicerStatusLine} -Monitor $m)
                    Write-Host ''
                    Write-JuicerFindings $f
                    $proposal = Get-JuicerCalibrationProposal $f
                    if ($proposal) { Invoke-JuicerConsoleCalibration $proposal $m }
                } catch {
                    Write-Host ''
                    Write-JuicerWrapped "No se pudo calibrar: $_" 2 'Yellow'
                }
                Wait-JuicerKey
            }
            'V' {
                if ($verify.Count -eq 0) { Write-JuicerInvalidChoice $_; continue }
                # With only one waiting there is nothing to choose.
                $one = $verify[0]
                if ($verify.Count -gt 1) {
                    $q = Read-JuicerListNumber $limits.Count
                    if (-not $q) { continue }
                    $one = $limits[$q - 1].Exe
                }
                Invoke-JuicerVerifyLater $one $m
                Wait-JuicerKey
            }
            'P' {
                $q = Read-JuicerListNumber $limits.Count
                if (-not $q) { continue }
                Write-JuicerWrapped 'Fluidez: el ritmo más estable dentro de lo que el monitor enseña entero. Latencia: al calibrar, si el juego da para el doble de los Hz o más, sube ahí sin sincronización vertical (con cortes de imagen); para juegos competitivos.' 2 'Gray'
                $a = Read-JuicerChoice 'F = fluidez, L = latencia'
                $p = @{ 'F' = 'Fluidez'; 'L' = 'Latencia' }[$a.ToUpperInvariant()]
                if (-not $p) { Write-JuicerInvalidChoice $a; continue }
                Show-JuicerResultsAndWait @(Set-JuicerPacerPriority $limits[$q - 1].Exe $p $m)
            }
            'Q' {
                $q = Read-JuicerListNumber $limits.Count
                # With the game open it waits for it to close, as in the window.
                if ($q) { Show-JuicerResultsAndWait @(Undo-JuicerEntry $limits[$q - 1].Id) }
            }
            'U' {
                if (-not $m) { Write-JuicerWrapped 'No se pudo leer el monitor.' 2 'Yellow'; Wait-JuicerKey; continue }
                $modes = Get-JuicerMonitorModes
                $keys = @($modes.Keys)
                Write-Host ''
                for ($i = 0; $i -lt $keys.Count; $i++) { Write-Host ('  {0}. {1}' -f ($i + 1), $modes[$keys[$i]]) }
                $q = Read-JuicerListNumber $keys.Count 'Número'
                if (-not $q) { continue }
                [void](Set-JuicerMonitorMode $m $keys[$q - 1])
                if ($limits.Count -gt 0 -and (Confirm-JuicerAction '¿Recalcular con este modo el ritmo de los juegos que ya lo tienen?')) { Show-JuicerResultsAndWait @(Update-JuicerFpsLimits $m) }
            }
            'D' {
                if (-not $m) { Write-JuicerWrapped 'No se pudo leer el monitor.' 2 'Yellow'; Wait-JuicerKey; continue }
                Write-Host ''
                Write-Host '  1. Según su nombre (automático)'
                Write-Host '  2. Sí, es OLED'
                Write-Host '  3. No, no es OLED'
                $q = Read-JuicerListNumber 3 'Número'
                if ($q) { [void](Set-JuicerMonitorOled $m $(switch ($q) { 2 { $true } 3 { $false } default { $null } })) }
            }
            'E' {
                $engines = @(Get-JuicerPacerEngines)
                Write-Host ''
                Write-Host '  1. Automático (el driver si hay NVIDIA)'
                Write-Host ('  2. Driver de NVIDIA{0}' -f $(if ($engines -notcontains 'nvidia') { ' (no disponible)' } else { '' }))
                Write-Host ('  3. RivaTuner, admite décimas{0}' -f $(if ($engines -notcontains 'rtss') { ' (no instalado)' } else { '' }))
                $q = Read-JuicerListNumber 3 'Número'
                if (-not $q) { continue }
                try {
                    $moved = @(Set-JuicerPacerEngine (@('Auto', 'nvidia', 'rtss')[$q - 1]) $m)
                    Write-JuicerWrapped "Motor del frame pacer: $(Format-JuicerFpsBackend (Get-JuicerFpsBackend))." 2 'Green'
                    if ($moved.Count -gt 0) { Show-JuicerResults $moved }
                } catch {
                    Write-JuicerWrapped "$_" 2 'Yellow'
                }
                Wait-JuicerKey
            }
            'G' {
                $q = Read-JuicerListNumber $limits.Count
                if (-not $q) { continue }
                $one = $limits[$q - 1]
                # The gallery knows its folder (anti-cheat); a game added by name only has none.
                $game = @(Get-JuicerGames -IncludeHidden | Where-Object { $_.ExeName -eq $one.Exe }) | Select-Object -First 1
                if (-not $game) { $game = @{ ExeName = $one.Exe; Name = $one.Exe; Dir = ''; Exe = $one.Exe } }
                Write-JuicerGamePacerInfo $game $m
                Wait-JuicerKey
            }
            'T' {
                $q = Read-JuicerListNumber $limits.Count
                if (-not $q) { continue }
                $one = $limits[$q - 1].Exe
                $on = -not (Test-JuicerPacerMinimal $one)
                Write-JuicerWrapped 'Modo prudente: el frame pacer pone sólo el límite de FPS y deja la V-Sync y la cola de fotogramas como las ponga el juego. Para un juego que se congela o se cierra con la receta completa.' 2 'Gray'
                if (Confirm-JuicerAction "¿$(if ($on) { 'Activar' } else { 'Quitar' }) el modo prudente de ${one}?") {
                    Show-JuicerResults @(Set-JuicerPacerMinimal $one $on $m)
                    Write-JuicerWrapped "Modo prudente de ${one}: $(if ($on) { 'activado' } else { 'desactivado' })." 2 'Green'
                    Wait-JuicerKey
                }
            }
            'N' { [void](Invoke-JuicerNvRestoreCli); Wait-JuicerKey }
            'O' {
                Clear-JuicerPacerCalibration
                Write-JuicerWrapped 'Calibraciones olvidadas.' 2 'Green'
                Show-JuicerResultsAndWait @(Update-JuicerFpsLimits $m)
            }
            'R' { Show-JuicerResultsAndWait @(Update-JuicerFpsLimits $m) }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

# What to do before a calibration or a measurement starts, said wherever one starts. How it starts is said
# apart: here it is asked (Read-JuicerMeasureStart), and the command line always counts ten seconds down.
$script:CalibrateAdvice = 'Abre el juego y elige tu escena más exigente y habitual (no un menú), sin Alt-Tab, durante toda la medida. Juega con normalidad hasta que acabe.'
$script:BeepAdvice = 'Un pitido dice que empieza y dos que ha acabado.'
$script:CliStartAdvice = "Tienes 10 segundos para volver al juego. $script:BeepAdvice"

# How a measurement of the menus starts, to splat: @{ WaitKey } or @{ Delay }. With the game full screen a
# countdown is a race, so the key goes first, unless this game did not let it through the last time.
function Read-JuicerMeasureStart {
    param([string]$Exe = '')
    $noKey = $false
    if ($Exe) { try { $noKey = Test-JuicerGameNoKey $Exe } catch { Write-JuicerLog "Sin saber si $Exe deja pasar la tecla: $_" } }
    if ($noKey) {
        Write-JuicerWrapped 'Este juego no dejó pasar la tecla la última vez: mejor la cuenta atrás.' 2 'Gray'
        $useKey = (Read-JuicerChoice "Cómo empezar: Intro = cuenta atrás de 20 s, T = al pulsar $script:HotKeyName en el juego") -eq 'T'
    } else {
        $useKey = (Read-JuicerChoice "Cómo empezar: Intro = al pulsar $script:HotKeyName en el juego, C = cuenta atrás de 20 s") -ne 'C'
    }
    # Nobody there to press it either.
    if (-not $useKey -or $script:InputClosed) {
        Write-JuicerWrapped $script:BeepAdvice 2 'Gray'
        return @{ Delay = 20 }
    }
    Write-JuicerWrapped "Ve al juego y, en tu escena, pulsa $script:HotKeyName. $script:BeepAdvice Tres pitidos: no ha salido como pediste, y el aviso dice por qué. Pulsar la tecla otra vez mientras mide lo cancela; si no la pulsas, se para sola a los 5 minutos, o antes si cierras el juego." 2 'Gray'
    @{ WaitKey = $true }
}

# A driver or Windows changed since the last run: the first games prepare their shaders again, and measuring now
# would blame the pace for it. It stops nothing.
function Write-JuicerShaderNote {
    param([Parameter(Mandatory)][string]$Exe)
    try { Write-JuicerWrapped (Get-JuicerShaderWarning $Exe) 2 'Yellow' } catch { Write-JuicerLog "Sin mirar si han cambiado los sombreadores de ${Exe}: $_" }
}

# Before measuring a known game: that, and whether it brings a test of its own, which repeats the same scene.
function Write-JuicerMeasureNotes {
    param([Parameter(Mandatory)][string]$Exe)
    Write-JuicerShaderNote $Exe
    Write-JuicerWrapped (Get-JuicerBenchNote $Exe) 2 'DarkGray'
}

# 60, 90 or 120 seconds: more is steadier (a longer scene, more spikes seen).
function Read-JuicerCalibrateSeconds {
    $s = Read-JuicerChoice 'Duración de la medida: 1 = 60 s, 2 = 90 s, 3 = 120 s (Intro = 60)'
    switch ($s) { '2' { 90 } '3' { 120 } default { 60 } }
}

# The rate of a game somebody chose by hand: 0 without one, and -1 when it could not be read, which is not the same.
function Get-JuicerOwnRate {
    param([Parameter(Mandatory)][string]$Exe)
    try { return (Get-JuicerPacerFps $Exe) } catch { Write-JuicerLog "Sin saber si el ritmo de $Exe se eligió a mano: $_" }
    -1
}

# Before a proposal is applied: a rate chosen by hand is only replaced by somebody who has read this and says yes. Kept:
# with nobody to say it (-Si), it stays, and this is why. '' when there is nothing of theirs to lose.
function Get-JuicerOwnRateText {
    param([Parameter(Mandatory)][hashtable]$Proposal, [int]$Rate, [switch]$Cli, [switch]$Kept)
    if ($Rate -ge 0) { return (Get-JuicerManualRateNote $Rate $Proposal.Exe $Proposal.New -Console:(-not $Cli) -Cli:$Cli -Kept:$Kept) }
    if ($Kept) { return "No se ha cambiado: no se ha podido leer si el ritmo de $($Proposal.Exe) lo elegiste tú, y ése no se toca sin preguntar." }
    'No se ha podido leer si el ritmo de ahora lo elegiste tú. Si es así y aplicas la propuesta, este juego deja de usarlo.'
}

# What follows a calibration that proposes a new rate: nothing is changed until it is accepted; then
# the person may verify it (45 s at the new rate), and if it still misses a lower one is proposed,
# to accept the same way. At most four rounds.
function Invoke-JuicerConsoleCalibration {
    param([hashtable]$Proposal, [hashtable]$Monitor)
    $p = $Proposal
    for ($round = 0; $round -lt 4 -and $p; $round++) {
        Write-Host ''
        Write-JuicerWrapped ('Propuesta: {0} → {1} FPS. Hasta que aceptes, no se cambia nada.' -f $p.Old, $p.New) 2 'Cyan'
        $own = Get-JuicerOwnRate $p.Exe
        $kept = $own -ne 0 -and -not $script:Interactive
        Write-JuicerWrapped (Get-JuicerOwnRateText $p $own -Kept:$kept) 2 'Yellow'
        if ($kept) { return }
        if (-not (Confirm-JuicerAction "¿Aplicar $($p.New) FPS a $($p.Exe)?")) { Write-JuicerWrapped 'No se ha cambiado nada.' 2 'Gray'; return }
        $applied = @(Save-JuicerPacerCalibration $p $Monitor)
        Write-Host ''
        Write-JuicerFindings $applied
        if (-not $script:Interactive) { return }
        $a = Read-JuicerChoice 'Verificar (45 s): con el juego ya arrancado con el ritmo nuevo (si estaba abierto, ciérralo y ábrelo), escribe V; Intro para dejarlo así, o hazlo otro día desde el menú «Frame pacer»: se recuerda dos semanas'
        if ($a.ToUpperInvariant() -ne 'V') { return }
        $p = Invoke-JuicerConsoleVerify $p $Monitor
    }
}

# 45 seconds of the game at its calibrated rate: whether it holds it. Returns the lower rate to propose when it
# does not, or nothing.
function Invoke-JuicerConsoleVerify {
    param([Parameter(Mandatory)][hashtable]$Proposal, [hashtable]$Monitor)
    $start = Read-JuicerMeasureStart $Proposal.Exe
    $v = $null
    try {
        $v = Invoke-JuicerPacerVerify $Proposal @start -OnStatus ${function:Write-JuicerStatusLine} -Monitor $Monitor
    } catch {
        Write-Host ''
        Write-JuicerWrapped "No se pudo verificar: $_" 2 'Yellow'
        return
    }
    Write-Host ''
    Write-JuicerFindings @($v.Findings)
    $v.NextProposal
}

# The same another day, from the list of the frame pacer or the screen of a game.
function Invoke-JuicerVerifyLater {
    param([Parameter(Mandatory)][string]$Exe, [hashtable]$Monitor)
    $p = Get-JuicerPendingVerify $Exe $Monitor
    if (-not $p) { Write-JuicerWrapped "$Exe no tiene ningún ritmo por verificar." 2 'Gray'; return }
    Write-JuicerWrapped "Se comprueba si $($p.Exe) sostiene sus $($p.New) FPS. El juego tiene que haber arrancado con ese ritmo: si estaba abierto cuando se puso, ciérralo y ábrelo." 2 'Gray'
    $next = Invoke-JuicerConsoleVerify $p $Monitor
    if ($next) { Invoke-JuicerConsoleCalibration $next $Monitor }
}

# One line that rewrites itself: a countdown, not a scrolling list.
function Write-JuicerStatusLine {
    param([string]$Text)
    Write-Host ("`r  " + $Text).PadRight(76) -NoNewline -ForegroundColor DarkGray
}

function Show-JuicerFrameMeasure {
    Write-JuicerHeader 'Medir FPS y frametimes'
    Write-JuicerWrapped ($script:CalibrateAdvice + ' La primera vez descarga PresentMon, de Intel.') 2 'Gray'
    Write-Host ''
    $s = Read-JuicerChoice 'Segundos de medida (Intro = 60)'
    $secs = 60
    # Four digits at most: a longer one is no number of seconds, and [int] would end the menu with an error.
    if ($s -match '^\d{1,4}$' -and [int]$s -ge 10 -and [int]$s -le 600) { $secs = [int]$s }
    elseif ($s) { Write-JuicerWrapped "Tiene que ser un número de 10 a 600: se medirán $secs segundos." 2 'Yellow' }
    $start = Read-JuicerMeasureStart
    try {
        $f = @(Invoke-JuicerFrameCapture -Seconds $secs @start -OnStatus ${function:Write-JuicerStatusLine})
        Write-Host ''
        Write-JuicerFindings $f
    } catch {
        Write-Host ''
        Write-JuicerWrapped "No se pudo medir: $_" 2 'Yellow'
    }
    Wait-JuicerKey
}

function Show-JuicerDefenderLibraries {
    Write-JuicerHeader 'Exclusiones de Defender'
    $libs = @(Get-JuicerGameLibraries)
    if ($libs.Count -eq 0) {
        Write-JuicerWrapped 'No he encontrado bibliotecas de Steam, Epic, GOG, Xbox, EA, Ubisoft, Battle.net ni Riot. Puedes excluir otra carpeta escribiendo su ruta.' 2
    }
    $tweaks = @($libs | ForEach-Object { New-JuicerDefenderTweak $_.Path $_.Launcher })
    $journal = Read-JuicerJournal
    $n = 0
    foreach ($t in $tweaks) {
        $n++
        Write-JuicerTweakLine $n $t (Get-JuicerTweakState $t $journal)
    }
    Write-Host ''
    Write-JuicerWrapped ('Qué ganas: ' + (New-JuicerDefenderTweak 'x').Gain) 2
    Write-JuicerWrapped ('Qué cuesta: ' + (New-JuicerDefenderTweak 'x').Cost) 2 'Yellow'
    $c = Read-JuicerChoice 'Números a excluir, o una ruta; Intro para volver'
    if ($c -in '', '0') { return }
    $chosen = @()
    if ($c -match '^[\d,\s-]+$') {
        foreach ($k in (Get-JuicerNumbers $c $tweaks.Count)) { $chosen += $tweaks[$k - 1] }
        Write-JuicerInvalidNumbers $c $tweaks.Count
    } else {
        $path = $c.Trim('"', ' ')
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { Write-Host '  Esa carpeta no existe.' -ForegroundColor Red; Wait-JuicerKey; return }
        try { $chosen += New-JuicerDefenderTweak $path } catch { Write-Host "  $($_.Exception.Message)" -ForegroundColor Red; Wait-JuicerKey; return }
    }
    if ($chosen.Count -eq 0) { return }
    Write-Host ''
    Write-Host '  Esto desactiva el análisis al abrir archivos en:' -ForegroundColor Red
    foreach ($t in $chosen) { Write-Host "  · $($t.Actions[0].Path)" }
    $a = Read-JuicerChoice 'Escribe SI para continuar'
    if ($a -cne 'SI' -and $a -cne 'SÍ') { return }
    Show-JuicerResults @($chosen | ForEach-Object { Invoke-JuicerTweak $_ })
    Wait-JuicerKey
}

function Show-JuicerConfigureGame {
    Write-JuicerHeader 'Configurar un juego'
    Write-JuicerWrapped 'Arrastra aquí el .exe del juego (el que se ejecuta de verdad, no el lanzador) y pulsa Intro.' 2
    $exe = (Read-JuicerChoice 'Ruta').Trim('"', ' ')
    if ($exe -eq '') { return }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf) -or $exe -notlike '*.exe') {
        Write-Host '  Eso no es un .exe que exista.' -ForegroundColor Red
        Wait-JuicerKey
        return
    }
    $exe = (Resolve-Path -LiteralPath $exe).ProviderPath
    $results = @()
    foreach ($t in @((New-JuicerGpuTweak $exe), (New-JuicerPriorityTweak $exe))) {
        # Said under the next header: the next one clears the screen at once.
        if ($t.Id -like 'juego:gpu:*' -and (Get-JuicerGpuCount) -lt 2) {
            $script:MenuNotice = 'Sólo hay una tarjeta gráfica: elegir GPU no cambia nada aquí, así que lo salto.'
            continue
        }
        if ($t.Id -like 'juego:prioridad:*' -and (Test-JuicerSharedExe $exe)) {
            $script:MenuNotice = Get-JuicerSharedExeNote $exe
            continue
        }
        Write-JuicerHeader 'Configurar un juego'
        Show-JuicerTweakDetail $t (Get-JuicerTweakState $t)
        if (Confirm-JuicerAction '¿Aplicar?') { $results += Invoke-JuicerTweak $t }
    }
    if ($results.Count -eq 0) { return }
    Show-JuicerResults $results
    Wait-JuicerKey
}

function Show-JuicerConfiguredGames {
    Write-JuicerHeader 'Juegos configurados'
    $entries = @(Get-JuicerConfiguredGames)
    if ($entries.Count -eq 0) { Write-Host '  Ninguno todavía.' -ForegroundColor DarkGray; Wait-JuicerKey; return }
    $n = 0
    foreach ($e in $entries) { $n++; Write-Host ('  {0,3}  {1}' -f $n, $e.Title) }
    $c = Read-JuicerChoice 'Números a deshacer, Intro para volver'
    if ($c -in '', '0') { return }
    # A frame pacer goes through Remove-JuicerFpsLimit (as in the window): it also clears its
    # pending state and waits for the game to close if it is open; a plain Undo would not.
    $results = @(Get-JuicerNumbers $c $entries.Count | ForEach-Object {
            $id = [string]$entries[$_ - 1].Id
            if ($id -like 'fps:*') { Remove-JuicerFpsLimit $id.Substring(4) } else { Undo-JuicerTweak $id }
        })
    Write-JuicerInvalidNumbers $c $entries.Count
    if ($results.Count -eq 0) { return }
    Show-JuicerResults $results
    Wait-JuicerKey
}

function Show-JuicerMaintenance {
    while ($true) {
        Write-JuicerHeader 'Mantenimiento'
        Write-JuicerMenu @(
            @('1', 'Limpieza', 'temporales, informes de errores, descargas de Windows Update'),
            @('2', 'Optimizar unidades', 'TRIM en SSD, desfragmentar en disco duro'),
            @('3', 'Limpiar componentes', 'versiones antiguas de Windows (WinSxS); tarda'),
            @('4', 'Reparar Windows', 'DISM y SFC; tarda bastante'),
            @('5', 'Restablecer la red', 'Winsock y TCP/IP: «conectado, sin internet»; borra IP y DNS puestos a mano, guarda copia y pide reiniciar'),
            @('6', 'Restablecer Windows Update', 'cuando se atasca descargando o falla siempre igual'),
            @('7', 'Crear un punto de restauración', 'el de Windows, antes de cambiar algo por tu cuenta'),
            @('0', 'Volver', '')
        )
        Write-Host ''
        Write-JuicerWrapped 'Nada de esto se puede deshacer. Restablecer la red borra la IP y el DNS puestos a mano; antes guarda una copia. La caché de shaders y Prefetch no se tocan: vaciarlas hace que la próxima partida tenga tirones.' 2 'DarkGray'
        $c = Read-JuicerChoice 'Elige, Intro para volver'
        switch ($c) {
            '1' {
                Write-JuicerHeader 'Limpieza'
                Write-Host '  Calculando cuánto se liberaría (no borra nada todavía)…' -ForegroundColor DarkGray
                $preview = Get-JuicerCleanupPreview
                foreach ($l in (Format-JuicerCleanupPreview $preview)) { Write-JuicerWrapped $l 2 'Gray' }
                Write-Host ''
                Write-JuicerWrapped (Get-JuicerCleanupWarning) 2 'Yellow'
                if (-not (Confirm-JuicerAction '¿Limpiar esto?')) { continue }
                Write-Host ''
                $total = [int64]0
                foreach ($r in (Invoke-JuicerCleanup)) {
                    $what = if ($r.Note) { $r.Note } elseif ($r.Freed -lt 0) { 'vaciada' } else { Format-JuicerBytes $r.Freed }
                    if ($r.Freed -gt 0) { $total += $r.Freed }
                    Write-Host ('  {0,-40} {1}' -f $r.Name, $what)
                    if ($r.Skipped -gt 0) { Write-Host "      $($r.Skipped) archivos en uso o recientes, sin tocar" -ForegroundColor DarkGray }
                }
                Write-Host ''
                Write-Host "  Liberado: $(Format-JuicerBytes $total)" -ForegroundColor Green
                Wait-JuicerKey
            }
            '2' {
                Write-JuicerHeader 'Optimizar unidades'
                $warn = Get-JuicerOptimizeWarning
                if ($warn -and -not (Confirm-JuicerAction "$warn ¿Seguir?")) { continue }
                foreach ($r in (Invoke-JuicerDriveOptimize)) {
                    $color = if ($r.Ok) { 'Green' } else { 'Red' }
                    Write-Host ('  {0} {1,-12} {2}' -f $r.Drive, $r.Media, $(if ($r.Ok) { 'hecho' } else { $r.Message })) -ForegroundColor $color
                }
                Wait-JuicerKey
            }
            '3' { Write-JuicerHeader 'Limpiar componentes'; [void](Invoke-JuicerComponentCleanup); Wait-JuicerKey }
            '4' { Write-JuicerHeader 'Reparar Windows'; [void](Invoke-JuicerSystemRepair); Wait-JuicerKey }
            '5' {
                Write-JuicerHeader 'Restablecer la red'
                Write-JuicerWrapped (Get-JuicerNetResetWarning) 2 'Yellow'
                if (-not (Confirm-JuicerAction '¿Restablecer la red?')) { continue }
                Write-Host ''
                $steps = @(Invoke-JuicerNetworkReset)
                Write-JuicerSteps $steps
                # Only the copy, and it failed: nothing has been changed. Going on without it is theirs to say.
                if ($steps.Count -eq 1 -and -not $steps[0].Ok) {
                    if (-not (Confirm-JuicerAction '¿Seguir sin copia?')) { continue }
                    Write-Host ''
                    Write-JuicerSteps @(Invoke-JuicerNetworkReset -WithoutCopy)
                }
                Write-JuicerWrapped 'Reinicia el equipo para completar.' 2 'Yellow'
                Wait-JuicerKey
            }
            '6' {
                Write-JuicerHeader 'Restablecer Windows Update'
                Write-JuicerWrapped (Get-JuicerUpdateResetWarning) 2 'Yellow'
                if (-not (Confirm-JuicerAction '¿Restablecer Windows Update?')) { continue }
                Write-Host ''
                Write-JuicerSteps @(Invoke-JuicerUpdateReset)
                Write-JuicerWrapped 'Las carpetas antiguas quedan renombradas como .old-fecha: sólo se guarda la última copia, la anterior se borra.' 2 'DarkGray'
                Wait-JuicerKey
            }
            '7' {
                Write-JuicerHeader 'Crear un punto de restauración'
                Write-Host '  Creando punto de restauración…' -ForegroundColor DarkGray
                $rp = New-JuicerRestorePoint
                Write-JuicerWrapped $rp.Message 2 $(if ($rp.Ok) { 'Green' } else { 'Yellow' })
                # The point keeps the registry of now, and the protection lives in it.
                if ($rp.Ok -and -not (Test-JuicerShield)) { Write-JuicerWrapped 'Si más adelante activas la protección contra contenido adulto y vuelves a este punto, se quita: abre Win Juicer y te ofrecerá volver a ponerla si puede.' 2 'DarkGray' }
                Wait-JuicerKey
            }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

# Restores the previous journal (diario.1.json) after setting the current one aside. Prints
# what happened; returns whether it was restored. A readable current journal is only
# replaced after a question (-Si answers it): the copy is one step older and loses the last changes.
function Invoke-JuicerJournalRestore {
    $backup = Get-JuicerJournalBackupPath
    if (-not (Test-JuicerJournalFile $backup)) {
        Write-JuicerWrapped 'No hay una copia utilizable del diario (diario.1.json): no hay nada que restaurar.' 2 'Yellow'
        return $false
    }
    $readable = $true
    $force = $false
    try { [void](Read-JuicerJournal) } catch { $readable = $false }
    if ($readable -and (Test-Path -LiteralPath (Get-JuicerJournalPath))) {
        Write-JuicerWrapped 'El diario actual se lee bien. La copia anterior es un paso más antigua: restaurarla olvida el último cambio guardado (el actual queda aparte como diario.dañado.json).' 2 'Yellow'
        if (-not (Confirm-JuicerAction '¿Restaurar la copia anterior de todos modos?')) { return $false }
        # That yes is what it takes: without it, a journal that reads fine is left alone.
        $force = $true
    }
    $r = Restore-JuicerJournal -Force:$force
    Write-JuicerWrapped $r.Message 2 $(if ($r.Ok) { 'Green' } else { 'Yellow' })
    [bool]$r.Ok
}

# What Windows has undone, for the screens: the count, the list and how to put it back.
function Write-JuicerDrift {
    param([object[]]$Drift)
    $sum = Format-JuicerDriftSummary $Drift
    if (-not $sum.Title) { return }
    Write-Host "  $($sum.Title)" -ForegroundColor Yellow
    foreach ($l in $sum.Lines) { Write-JuicerWrapped $l 4 'Gray' }
    if ($sum.Note) { Write-JuicerWrapped $sum.Note 2 'DarkGray' }
}

# What putting that back amounts to: what was undone goes back, and what this version of Win Juicer
# extends is completed (nobody undid it).
function Format-JuicerDriftAction {
    param([object[]]$Drift)
    $all = @($Drift | Where-Object { $_ })
    $new = @($all | Where-Object { $_.Kind -eq 'Ampliado' }).Count
    $old = $all.Count - $new
    $what = @()
    if ($old -gt 0) { $what += "volver a aplicar $(Format-JuicerCount $old 'cambio')" }
    if ($new -gt 0) { $what += "completar $(Format-JuicerCount $new 'ajuste')" }
    $what -join ' y '
}

# Puts back what Windows undid, the same way as anything else that is applied: the Extremo
# ones asked one by one, a restore point first.
function Invoke-JuicerDriftReapply {
    param([object[]]$Drift, [switch]$Simulate, [switch]$AcceptRisk, [switch]$NoRestorePoint)
    # A game's cap the driver wiped is not a catalog tweak: it goes back through the limiter
    # (a game that is open waits for it to close), and has nothing to restore a point for.
    $fps = @($Drift | Where-Object { $_.Kind -eq 'Fps' })
    $tweaks = @($Drift | Where-Object { $_.Kind -ne 'Fps' } | ForEach-Object { $_.Tweak })
    $results = @()
    if ($tweaks.Count -gt 0) { $results += @(Invoke-JuicerTweakSet $tweaks -Simulate:$Simulate -AcceptRisk:$AcceptRisk -NoRestorePoint:$NoRestorePoint) }
    if ($fps.Count -gt 0) {
        if ($Simulate) {
            foreach ($f in $fps) { $results += New-JuicerResult @{ Id = $f.Id; Title = $f.Title; Reboot = 'No' } 'Simulado' 'Se volvería a poner el límite de FPS que el driver borró.' }
        } else {
            $results += @(Restore-JuicerWipedFpsLimits -Exe @($fps | ForEach-Object { [string]$_.Exe }))
        }
    }
    $results
}

# -Revisar: what Windows has undone since it was applied. With -Si, applies it again. What could not be
# looked at is named, and is a 1: nobody knows whether that is still in place.
function Invoke-JuicerDriftCli {
    param([switch]$Apply, [switch]$Simulate, [switch]$AcceptRisk, [switch]$NoRestorePoint)
    $drift = @()
    $unread = @()
    try {
        $drift = @(Get-JuicerDrift)
        $unread = @(Get-JuicerDriftUnread)
    } catch {
        Write-Host "  $_" -ForegroundColor Red
        return 1
    }
    if ($drift.Count -eq 0 -and $unread.Count -eq 0) {
        Write-Host '  Todo lo que aplicó Win Juicer sigue en su sitio.' -ForegroundColor Green
        return 0
    }
    Write-Host ''
    if ($unread.Count -gt 0) {
        Write-Host '  No se ha podido revisar:' -ForegroundColor Yellow
        foreach ($l in @(Format-JuicerLeftOut $unread)) { Write-JuicerWrapped $l 2 'Gray' }
        if ($drift.Count -eq 0) {
            Write-JuicerWrapped 'Lo demás que aplicó Win Juicer sigue en su sitio.' 2 'Gray'
            return 1
        }
        Write-Host ''
    }
    Write-JuicerDrift $drift
    if (-not $Apply -and -not $Simulate) {
        Write-Host ''
        $what = $(if ((Format-JuicerDriftSummary $drift).OnlyNew) { 'Para completarlos' } else { 'Para volver a aplicarlos' })
        Write-JuicerWrapped "${what}: WinJuicer.cmd -Revisar -Si (los Extremo, además, con -AceptoRiesgos). Con -Simular, qué cambiaría." 2 'DarkGray'
        return $(if ($unread.Count -gt 0) { 1 } else { 0 })
    }
    $results = @(Invoke-JuicerDriftReapply $drift -Simulate:$Simulate -AcceptRisk:$AcceptRisk -NoRestorePoint:$NoRestorePoint)
    Show-JuicerResults $results
    if ($unread.Count -gt 0) { return 1 }
    Get-JuicerExitCode $results
}

# «Deshacer todo» goes back over the journal, and these tasks are not in it. Asked apart, because
# somebody may want to keep them; with -Si they stay, and it says how to take them away.
function Invoke-JuicerTasksOff {
    $tasks = @(Get-JuicerActiveTasks)
    if ($tasks.Count -eq 0) { return }
    # The statement and the question, as two paragraphs.
    $said, $ask = (Format-JuicerTasksOffConfirm $tasks) -split "`n`n", 2
    Write-Host ''
    Write-JuicerWrapped $said 2 'Yellow'
    if (-not $script:Interactive -or -not (Confirm-JuicerAction $ask)) {
        # Nobody to say it: they stay, and this is how to take them away.
        if (-not $script:Interactive -or $script:InputClosed) {
            $how = @($tasks | ForEach-Object { $(if ($_.Id -eq 'Upkeep') { '-MantenerJuegos Desactivar' } else { '-OlvidarAjuste' }) })
            Write-JuicerWrapped "Para $(if ($tasks.Count -gt 1) { 'quitarlas' } else { 'quitarla' }): $($how -join ' y ')." 2 'DarkGray'
        }
        return
    }
    $stuck = @(Disable-JuicerActiveTasks $tasks)
    foreach ($t in $tasks) {
        $bad = @($stuck | Where-Object { $_.Id -eq $t.Id })
        if ($bad.Count -gt 0) { Write-JuicerWrapped "No se pudo quitar $($t.What): $($bad[0].Error)" 2 'Red' } else { Write-JuicerWrapped "Quitada $($t.What)." 2 'Green' }
    }
}

# An app that the Store no longer has can never come back, so its line would stay in Deshacer for ever:
# once trying has failed, it offers to take it off the list. Not for a failure of any other kind.
function Invoke-JuicerGoneApps {
    param([object[]]$Results)
    if (-not $script:Interactive) { return }
    foreach ($r in @($Results | Where-Object { $_ -and $_.Outcome -eq 'Error' -and [string]$_.Id -like 'app:?*' })) {
        $id = [string]$r.Id
        if (-not (Test-JuicerAppGone $id) -and -not ([string]$r.Message).Contains((Format-JuicerAppGone $id.Substring(4)))) { continue }
        $app = Find-JuicerDebloatApp $id.Substring(4)
        Write-Host ''
        Write-JuicerWrapped "$(if ($app) { $app.Title } else { $r.Title }): Microsoft ya no ofrece esta app, así que no se puede reinstalar. Quitarla de la lista de Deshacer no cambia nada en el equipo." 2 'Yellow'
        if (Confirm-JuicerAction '¿La quito de la lista de Deshacer?') { Show-JuicerResults @(Clear-JuicerRemovedApp -Id $id) }
    }
}

function Show-JuicerUndo {
    while ($true) {
        Write-JuicerHeader 'Deshacer'
        $journal = $null
        try {
            $journal = Read-JuicerJournal
        } catch {
            Write-JuicerWrapped "$_" 2 'Red'
            # Only a damaged one: busy for a moment, there is nothing to restore.
            if ($script:JournalReadKind -eq 'Dañado' -and (Test-JuicerJournalFile (Get-JuicerJournalBackupPath))) {
                if (Confirm-JuicerAction 'El dañado queda aparte, sin borrarlo. ¿Restauro la copia anterior del diario?') {
                    if (Invoke-JuicerJournalRestore) { Wait-JuicerKey; continue }
                }
            }
            Wait-JuicerKey
            return
        }
        if ($journal.Count -eq 0) {
            Write-Host '  No hay cambios de Win Juicer que deshacer.' -ForegroundColor Green
            Wait-JuicerKey
            return
        }
        $n = 0
        foreach ($e in $journal) {
            $n++
            $when = ''
            try { $when = ([datetime]$e.AppliedAt).ToString('g') } catch { $when = $e.AppliedAt }
            Write-Host ('  {0,3}  ' -f $n) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-60} ' -f $e.Title) -NoNewline
            $whose = ''
            try { $whose = Get-JuicerEntryAccount $e } catch { Write-JuicerLog "Sin saber de qué cuenta es $($e.Id): $_" }
            Write-Host "$when$(if ($whose) { " (de la cuenta $whose)" })" -ForegroundColor DarkGray
        }
        Write-Host ''
        $drift = @()
        try { $drift = @(Get-JuicerDrift $journal) } catch { Write-JuicerLog "No se pudo revisar lo que ya no está puesto: $_" }
        if ($drift.Count -gt 0) { Write-JuicerDrift $drift; Write-Host '' }
        Write-JuicerWrapped "Deshacer devuelve cada ajuste a como estaba antes de que Win Juicer lo tocara por primera vez. El diario está en $(Get-JuicerJournalPath)." 2 'DarkGray'
        $prompt = 'Números a deshacer, T para todo, '
        if ($drift.Count -gt 0) { $prompt += "V para $(Format-JuicerDriftAction $drift), " }
        $c = Read-JuicerChoice ($prompt + 'Intro para volver')
        if ($c -in '', '0') { return }
        if ($c -eq 'V' -and $drift.Count -gt 0) {
            if (Confirm-JuicerAction "¿Seguro que quieres $(Format-JuicerDriftAction $drift)?") { Show-JuicerResults @(Invoke-JuicerDriftReapply $drift); Wait-JuicerKey }
            continue
        }
        if ($c -eq 'T') {
            Write-Host ''
            Write-JuicerWrapped (Format-JuicerUndoAllConfirm $journal -NoQuestion -ActiveTasks @(Get-JuicerActiveTasks)) 2 'Gray'
            Write-JuicerUndoCut $journal
            if (Confirm-JuicerAction (Get-JuicerUndoQuestion $journal.Count)) {
                $results = @(Undo-JuicerAll)
                Show-JuicerResults $results
                Invoke-JuicerGoneApps $results
                Invoke-JuicerTasksOff
                Wait-JuicerKey
            }
            continue
        }
        $ids = @(Get-JuicerNumbers $c $journal.Count | ForEach-Object { [string]$journal[$_ - 1].Id })
        Write-JuicerInvalidNumbers $c $journal.Count
        if (@($ids | Where-Object { $_ -in $script:NetCutTweaks }).Count -gt 0 -and -not (Confirm-JuicerNetCut -Undo)) { $ids = @($ids | Where-Object { $_ -notin $script:NetCutTweaks }) }
        if ($ids.Count -eq 0) { continue }
        # A frame pacer whose game is open waits for it to close, as in «Deshacer todo».
        $results = @($ids | ForEach-Object { Undo-JuicerEntry $_ })
        Show-JuicerResults $results
        Invoke-JuicerGoneApps $results
        Wait-JuicerKey
    }
}

# Under the list of what «Deshacer todo» or an uninstall takes away, before its question: that one is the answer
# to this too.
function Write-JuicerUndoCut {
    param([object[]]$Entries)
    if (@($Entries | Where-Object { $_ -and $_.Id -in $script:NetCutTweaks }).Count -eq 0) { return }
    Write-Host ''
    Write-JuicerWrapped (Get-JuicerNetCutNotice -Undo) 2 'Yellow'
}

function Get-JuicerUndoQuestion {
    param([int]$Count)
    if ($Count -eq 1) { '¿Deshacer el cambio?' } else { "¿Deshacer los $Count cambios?" }
}

function Show-JuicerRecommended {
    Write-JuicerHeader 'Recomendado para este equipo' -Loading
    Write-Host '  Leyendo el hardware…' -ForegroundColor DarkGray
    $hw = Get-JuicerHardwareProfile
    $advice = Get-JuicerConsoleAdvice
    Write-JuicerHeader 'Recomendado para este equipo'
    foreach ($l in (Format-JuicerHardwareSummary $hw)) { Write-JuicerWrapped $l 2 'Gray' }
    Write-Host ''
    $split = Split-JuicerPending @(Get-JuicerRecommendedTweaks $hw)
    $todo = @($split.Todo)
    $skipped = @(Get-JuicerCatalog | Where-Object { $_.Level -ge 1 -and $advice[$_.Id].Verdict -eq 'NoRecomendado' })
    if ($skipped.Count -gt 0) {
        Write-Host '  No conviene en este equipo:' -ForegroundColor White
        foreach ($t in $skipped) {
            Write-Host "  - $($t.Title)" -ForegroundColor DarkGray
            Write-JuicerWrapped $advice[$t.Id].Reason 6 'DarkGray'
        }
        Write-Host ''
    }
    Write-JuicerLeftOut $split.LeftOut
    if ($todo.Count -eq 0) {
        if ($split.LeftOut.Count -eq 0) { Write-Host '  Ya tienes aplicado todo lo recomendado para este equipo.' -ForegroundColor Green } else { Write-JuicerNothingToDo $split.LeftOut }
        Wait-JuicerKey
        return
    }
    Write-Host '  Se aplicará:' -ForegroundColor White
    foreach ($t in $todo) {
        Write-Host '  + ' -ForegroundColor $script:LevelColors[[int]$t.Level] -NoNewline
        Write-Host $t.Title -NoNewline
        Write-Host "  (impacto $($t.Impact.ToLowerInvariant()))" -ForegroundColor DarkGray
        Write-JuicerWrapped $advice[$t.Id].Reason 6 'DarkGray'
    }
    $c = Read-JuicerChoice "¿Aplicar $(Format-JuicerCount $todo.Count 'ajuste')? S para aplicar, V para simular, Intro para volver"
    if ($c -match '^[vV]$') { Show-JuicerResults (Invoke-JuicerTweakSet $todo -Simulate) }
    elseif ($c -match '^(s|si|sí|y|yes)$') { Show-JuicerResults (Invoke-JuicerTweakSet $todo) }
    else { if ($c -notin '0', 'n', 'no') { Write-JuicerInvalidChoice $c }; return }
    Wait-JuicerKey
}

function Show-JuicerDebloat {
    $headers = @{ Seguro = 'Seguras de quitar'; Opcional = 'Opcionales: léelas antes'; Cuidado = 'Con cuidado: algo depende de ellas' }
    while ($true) {
        Write-JuicerHeader 'Debloat: apps que vienen con Windows' -Loading
        Write-Host '  Leyendo las apps instaladas…' -ForegroundColor DarkGray
        $hw = Get-JuicerHardwareProfile
        try {
            $apps = @(Get-JuicerDebloatState $hw)
        } catch {
            Write-Host "  No se pudieron leer las apps instaladas: $_" -ForegroundColor Red
            Wait-JuicerKey
            return
        }
        $journal = Read-JuicerJournal
        $extras = @(Get-JuicerCatalog | Where-Object { $_.Category -eq 'Apps' -and (Get-JuicerTweakState $_ $journal).State -in 'Pendiente', 'Parcial' })
        Write-JuicerHeader 'Debloat: apps que vienen con Windows'
        $n = 0
        $numbered = @()
        foreach ($class in 'Seguro', 'Opcional', 'Cuidado') {
            $in = @($apps | Where-Object { $_.Class -eq $class })
            if ($in.Count -eq 0) { continue }
            Write-Host "  $($headers[$class])" -ForegroundColor White
            foreach ($a in $in) {
                $n++
                $numbered += , @{ App = $a }
                $mark = if ($a.Need) { @('!', 'Yellow') } elseif ($a.Recommended) { @('+', 'Green') } else { @(' ', 'Gray') }
                Write-Host ('  {0}{1,3}  ' -f $mark[0], $n) -ForegroundColor $mark[1] -NoNewline
                Write-Host $a.Title
                Write-JuicerWrapped $a.What 8 'DarkGray'
                if ($a.Need) { Write-JuicerWrapped "Necesaria aquí: $($a.Need)" 8 'Yellow' }
                if ($a.Retired) { Write-JuicerWrapped "$($a.Retired): puede que no se pueda volver a instalar." 8 'Yellow' }
            }
        }
        foreach ($t in $extras) {
            $n++
            $numbered += , @{ Tweak = $t }
            Write-Host ('   {0,3}  ' -f $n) -ForegroundColor Yellow -NoNewline
            Write-Host $t.Title
            Write-JuicerWrapped $t.What 8 'DarkGray'
        }
        if ($n -eq 0) { Write-Host '  No queda instalada ninguna de las apps que Win Juicer sabe quitar.' -ForegroundColor Green }
        Write-Host ''
        Write-JuicerWrapped 'Quitar una app la desinstala para todos los usuarios y borra lo que guarda dentro. Deshacer la reinstala vacía, sólo en tu cuenta. Una app cerrada no cuesta FPS: esto es espacio, actualizaciones de fondo y un Inicio más limpio.' 2 'DarkGray'
        $c = Read-JuicerChoice 'Números a quitar (ej. 1,3-5), T todas las «+», R reinstalar, Intro volver'
        if ($c -in '', '0') { return }
        if ($c -eq 'R') { Show-JuicerReinstallApps; continue }
        $picked = @(if ($c -eq 'T') { $numbered | Where-Object { $_.App -and $_.App.Recommended } } else { Get-JuicerNumbers $c $n | ForEach-Object { $numbered[$_ - 1] } })
        if ($c -ne 'T') { Write-JuicerInvalidNumbers $c $n } elseif ($picked.Count -eq 0) { $script:MenuNotice = 'No queda ninguna app marcada con «+».' }
        if ($picked.Count -eq 0) { continue }
        $tweaks = @(foreach ($p in $picked) { if ($p.App) { New-JuicerAppxTweak (Find-JuicerDebloatApp $p.App.Name) } else { $p.Tweak } })
        Write-Host ''
        foreach ($p in $picked) {
            if ($p.App -and $p.App.Need) { Write-JuicerWrapped "Atención: $($p.App.Title). $($p.App.Need)" 2 'Yellow' }
        }
        Write-JuicerWrapped (Get-JuicerAppRemovalWarning @($tweaks | ForEach-Object { [string]$_.Id })) 2 'Yellow'
        if (-not (Confirm-JuicerAction "¿Quitar $(Format-JuicerCount $tweaks.Count 'app')?")) { continue }
        Show-JuicerResults (Invoke-JuicerTweakSet $tweaks)
        Wait-JuicerKey
    }
}

function Show-JuicerReinstallApps {
    Write-JuicerHeader 'Reinstalar apps quitadas'
    $journal = Read-JuicerJournal
    $removed = @(Get-JuicerRemovedApps) + @($journal | Where-Object { $_.Id -eq 'apps.onedrive' })
    if ($removed.Count -eq 0) { Write-Host '  Win Juicer no ha quitado ninguna app.' -ForegroundColor DarkGray; Wait-JuicerKey; return }
    $n = 0
    foreach ($e in $removed) { $n++; Write-Host ('  {0,3}  {1}' -f $n, ($e.Title -replace '^Quitar ', '')) }
    $c = Read-JuicerChoice 'Números a reinstalar, Intro para volver'
    if ($c -in '', '0') { return }
    $results = @(Get-JuicerNumbers $c $removed.Count | ForEach-Object { Undo-JuicerTweak $removed[$_ - 1].Id })
    Write-JuicerInvalidNumbers $c $removed.Count
    if ($results.Count -eq 0) { return }
    Show-JuicerResults $results
    Invoke-JuicerGoneApps $results
    Wait-JuicerKey
}

function Show-JuicerDns {
    while ($true) {
        Write-JuicerHeader 'Red: servidores DNS'
        $current = @(Get-JuicerCurrentDns)
        $providers = Get-JuicerDnsProviders
        if ($current.Count -eq 0) {
            Write-Host '  No hay ningún adaptador de red físico conectado.' -ForegroundColor Yellow
            Wait-JuicerKey
            return
        }
        foreach ($c in $current) {
            $what = if ($c.Provider -ne 'Otro') { $providers[$c.Provider].Title } else { (@($c.V4) + @($c.V6)) -join ', ' }
            Write-Host "  $($c.Adapter): " -NoNewline
            Write-Host $what -ForegroundColor Cyan
        }
        Write-Host ''
        $keys = @($providers.Keys)
        for ($i = 0; $i -lt $keys.Count; $i++) {
            $p = $providers[$keys[$i]]
            Write-Host ('  {0,2}  ' -f ($i + 1)) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-40} ' -f $p.Title) -NoNewline
            Write-Host $p.What -ForegroundColor DarkGray
        }
        Write-Host ''
        Write-JuicerWrapped 'El DNS no baja el ping: sólo se consulta al conectar. Sirve para filtrar malware, anuncios o webs para adultos, o porque el de tu operador falle. No oculta nada a tu operador: las consultas viajan sin cifrar.' 2 'DarkGray'
        $undo = $null -ne (Get-JuicerJournalEntry (Read-JuicerJournal) 'red.dns')
        $c = Read-JuicerChoice $(if ($undo) { 'Número para cambiar, D para volver al que tenías, Intro para volver' } else { 'Número para cambiar, Intro para volver' })
        if ($c -in '', '0') { return }
        if ($c -eq 'D' -and $undo) { Show-JuicerResults @(Undo-JuicerTweak 'red.dns'); Wait-JuicerKey; continue }
        $pick = Select-JuicerListNumber $c $keys.Count
        if (-not $pick) { continue }
        Show-JuicerResults @(Invoke-JuicerTweak (New-JuicerDnsTweak $keys[$pick - 1]))
        Wait-JuicerKey
    }
}

function Show-JuicerInstall {
    if (-not (Test-JuicerWinget)) {
        Write-JuicerHeader 'Instalar programas'
        Write-JuicerWrapped 'winget no está disponible. Instálalo o actualízalo desde Microsoft Store: «Instalador de aplicación».' 2 'Yellow'
        Wait-JuicerKey
        return
    }
    while ($true) {
        Write-JuicerHeader 'Instalar programas (winget)' -Loading
        Write-Host '  Leyendo lo que ya está instalado…' -ForegroundColor DarkGray
        $installed = Get-JuicerWingetInstalled
        $suggest = Get-JuicerAppSuggestions (Get-JuicerHardwareProfile)
        Write-JuicerHeader 'Instalar programas (winget)'
        $apps = @(Get-JuicerWingetApps)
        $n = 0
        $numbered = @()
        foreach ($cat in $script:WingetCategories) {
            $in = @($apps | Where-Object { $_.Category -eq $cat })
            if ($in.Count -eq 0) { continue }
            Write-Host "  $cat" -ForegroundColor White
            foreach ($a in $in) {
                $n++
                $numbered += $a
                $has = $installed.ContainsKey($a.Id.ToLowerInvariant())
                $mark = if ($has) { @('[x]', 'Green') } else { @('[ ]', 'Gray') }
                $sug = if ($suggest.Contains($a.Id) -and -not $has) { '+' } else { ' ' }
                Write-Host ('  {0}' -f $mark[0]) -ForegroundColor $mark[1] -NoNewline
                Write-Host $sug -ForegroundColor Green -NoNewline
                Write-Host ('{0,3}  ' -f $n) -ForegroundColor Yellow -NoNewline
                Write-Host ('{0,-30} ' -f $a.Name) -NoNewline
                Write-Host $(if ($sug -eq '+') { $suggest[$a.Id] } else { $a.What }) -ForegroundColor DarkGray
            }
        }
        Write-Host ''
        Write-Host '  [x] instalado   + sugerido para este equipo' -ForegroundColor DarkGray
        $c = Read-JuicerChoice 'Números a instalar; Q 3,5 para desinstalar; A para actualizar lo que winget reconoce; Intro volver'
        if ($c -in '', '0') { return }
        $action = 'install'
        $list = $c
        if ($c -eq 'A') { $action = 'upgrade'; $list = '' } elseif ($c -match '^[qQ]\s*(.+)$') { $action = 'uninstall'; $list = $Matches[1] }
        $picked = @(Get-JuicerNumbers $list $n | ForEach-Object { $numbered[$_ - 1] })
        Write-JuicerInvalidNumbers $list $n
        # Nothing to open a window for: back to the list, which says why.
        if ($action -ne 'upgrade' -and $picked.Count -eq 0) { continue }
        try {
            if ($action -eq 'upgrade') { Start-JuicerWinget 'upgrade' } else { Start-JuicerWinget $action @($picked | ForEach-Object { $_.Id }) }
            $names = @($picked | ForEach-Object { $_.Name }) -join ', '
            $what = @{ install = "instalar $names"; uninstall = "desinstalar $names"; upgrade = 'actualizar los programas que reconoce' }[$action]
            Write-JuicerWrapped "Se ha abierto una ventana con winget para ${what}: ahí verás el progreso." 2 'Green'
        } catch {
            Write-JuicerWrapped "$_" 2 'Red'
        }
        Wait-JuicerKey
    }
}

function Show-JuicerMyths {
    Write-JuicerHeader 'Lo que Win Juicer no hace, y por qué'
    foreach ($m in (Get-JuicerMyths)) {
        Write-Host "  × $($m.Title)" -ForegroundColor Yellow
        Write-JuicerWrapped $m.Why 4 'Gray'
        Write-Host ''
    }
    Wait-JuicerKey
}

# --- Protección contra contenido adulto ---------------------------------------

function Write-JuicerShieldState {
    $i = Get-JuicerShieldInfo
    if (-not $i.Active) {
        Write-JuicerWrapped 'Protección contra contenido adulto: no activada.' 2 'Gray'
        $lost = Get-JuicerShieldLost
        if ($lost) {
            Write-JuicerWrapped (Get-JuicerShieldLostText $lost) 2 'Yellow'
            Write-JuicerWrapped 'Para volver a ponerla: abre Win Juicer, o usa -ProteccionAdultos Activar.' 2 'Yellow'
        }
        return
    }
    Write-JuicerWrapped "Protección contra contenido adulto. $(Get-JuicerShieldSince -Info $i) $($i.LevelTitle), con $($i.ProviderTitle). No se puede desactivar." 2 'Green'
    $blocked = @(Format-JuicerShieldBlocked $i.Blocked)
    if ($blocked.Count -gt 0) { Write-JuicerWrapped ('Bloqueadas para siempre: ' + ($blocked -join ', ') + '.') 2 'Gray' }
    if ($i.Firewall -eq 'Otro') { Write-JuicerWrapped 'El cortafuegos lo lleva otro programa: los bloqueos del de Windows no se aplican, el filtro sí.' 2 'Yellow' }
}

# The list of blocked sites, said briefly: the ones of the list by name. The ones that came with the strict
# level say so, or whoever did not block them would find them there unexplained.
function Format-JuicerShieldBlocked {
    param($Blocked)
    if (-not $Blocked) { return }
    foreach ($p in @($Blocked.Presets | Where-Object { $_ })) { $script:ShieldPresets[$p].Title }
    @($Blocked.Sites | Where-Object { $_ })
    $level = @($Blocked.WithLevel | Where-Object { $_ })
    if ($level.Count -gt 0) { "$(Join-JuicerShieldNames $level) ($(if ($level.Count -eq 1) { 'viene' } else { 'vienen' }) con la estricta)" }
}

# The check, line by line: what works, what does not and why, and a last word. Returns the verdict
# (Get-JuicerShieldVerdict), with the list it comes from in Checks.
function Write-JuicerShieldCheck {
    Write-Host ''
    Write-Host '  Comprobando que la protección funciona…' -ForegroundColor DarkGray
    $checks = @(Get-JuicerShieldCheck)
    foreach ($c in $checks) {
        $mark = if ($c.Ok -eq $true) { @('[ok]', 'Green') } elseif ($c.Ok -eq $false) { @('[!!]', 'Red') } else { @('[??]', 'Yellow') }
        Write-Host "  $($mark[0]) " -ForegroundColor $mark[1] -NoNewline
        Write-Host $c.Title
        if ($c.Detail) { Write-JuicerWrapped $c.Detail 7 'Gray' }
    }
    $verdict = Get-JuicerShieldVerdict $checks
    Write-Host ''
    Write-JuicerWrapped "$($verdict.Title). $($verdict.End)" 2 $(if ($verdict.Ok -eq $true) { 'Green' } else { 'Yellow' })
    $verdict.Checks = $checks
    $verdict
}

# What this PC already has that can go around the protection: only after the check somebody asked for, apart
# from its points and without its marks, because it is not a fault of it. It changes neither the last word nor
# the exit code, and it is written down nowhere.
function Write-JuicerShieldGaps {
    $gaps = @()
    try { $gaps = @(Get-JuicerShieldGaps) } catch { Write-Verbose "Sin mirar lo que hay abierto: $_" }
    if ($gaps.Count -eq 0) { return }
    Write-Host ''
    Write-Host '  Lo que hemos encontrado abierto en este PC' -ForegroundColor White
    foreach ($g in $gaps) {
        Write-JuicerWrapped "· $(([string]$g.Title).TrimEnd('.'))." 2 'Gray'
        Write-JuicerWrapped $g.Detail 4 'DarkGray'
        if ($g.Tweak) { Write-JuicerWrapped "Está en «Ajustes uno a uno»: $($g.Tweak)." 4 'DarkGray' }
    }
}

# «Necesito ayuda ahora» and -ProteccionAdultos Ayuda: the same texts, with the protection off too. Nobody
# writes down that they were read, not even the log.
function Write-JuicerShieldHelp {
    foreach ($s in @(Get-JuicerShieldHelp)) {
        Write-Host ''
        Write-Host "  $($s.Title)" -ForegroundColor White
        foreach ($l in @($s.Lines)) { Write-JuicerWrapped $l 4 'Gray' }
        foreach ($l in @($s.Links | Where-Object { $_ })) { Write-JuicerWrapped "$($l.Text): $($l.Url)" 4 'Cyan' }
    }
}

# What cannot be undone looks at the network first: on one that does not let the filter's DNS out, no page
# would open any more. Returns whether it can go on; if it cannot, not with -Si either.
function Test-JuicerConsolePreflight {
    param([int]$Level)
    Write-Host '  Comprobando si esta red deja usar el filtro…' -ForegroundColor DarkGray
    $p = Get-JuicerShieldPreflight -Level $Level
    foreach ($i in @($p.Items | Where-Object { $_ })) { Write-JuicerWrapped $i.Text 2 'Yellow' }
    if (@($p.Items | Where-Object { $_ }).Count -gt 0) { Write-Host '' }
    -not $p.Stop
}

# The sites that can be blocked by their number, with what each one costs; none is chosen beforehand. Returns
# their ids, in the order of the numbers.
function Write-JuicerShieldPresets {
    $n = 0
    foreach ($p in @(Get-JuicerShieldPresets)) {
        $n++
        Write-Host ('  {0,2}  {1}' -f $n, $p.Title) -NoNewline
        Write-Host $(if ($p.Done) { '  (ya bloqueado)' } else { '' }) -ForegroundColor DarkGray
        Write-JuicerWrapped $p.Cost 6 $(if ($p.Strong) { 'Yellow' } else { 'DarkGray' })
        $p.Id
    }
}

function Write-JuicerShieldFixed {
    param($Fixed)
    foreach ($x in @($Fixed)) { Write-Host "  [ok] $x" -ForegroundColor Green }
}

# -ProteccionAdultos: Activar (at -NivelProteccion Estricto, the default, or
# Equilibrado; the user types ACTIVAR, or -Si), Subir (to estricta), Bloquear
# (-BloquearWeb, for good), Mantener (what its task runs), Comprobar, Estado or
# Ayuda. There is no way to turn it off or lower it, nor to take a Windows restore
# point as one: what that took away comes back as it was, or stricter. What needs a
# typed answer and gets none because nobody is there does nothing, says so and returns 2.
function Invoke-JuicerShieldCli {
    param([string]$What, [switch]$Yes, [string]$Level = '', [string[]]$Sites = @())
    switch ($What) {
        'Mantener' { [void](Invoke-JuicerShieldUpkeep); return 0 }
        'Estado' { Write-JuicerShieldState; return 0 }
        'Ayuda' { Write-JuicerShieldHelp; return 0 }
        'Comprobar' {
            if (-not (Test-JuicerShield)) { Write-JuicerWrapped 'La protección no está activada: -ProteccionAdultos Activar.' 2 'Yellow'; return 1 }
            $verdict = Write-JuicerShieldCheck
            Write-JuicerShieldGaps
            # Not being able to tell is not a 0 either.
            if ($verdict.Ok -eq $true) { return 0 }
            return 1
        }
        'Activar' {
            if (Test-JuicerShield) {
                Write-JuicerShieldState
                if ($Level -eq 'Estricto' -and (Get-JuicerShieldLevel) -lt 2) { Write-JuicerWrapped 'Para pasar a la estricta: -ProteccionAdultos Subir.' 2 'Gray' }
                return 0
            }
            $n = 2
            $lost = Get-JuicerShieldLost
            if ($lost) {
                Write-JuicerWrapped (Get-JuicerShieldLostText $lost) 2 'Yellow'
                if (-not $Level -and -not $Yes) {
                    $up = [int]$lost.Level -lt 2
                    $ask = "V = volver a ponerla como estaba, $(if ($up) { 'E = ponerla en la estricta, ' })A = necesito ayuda ahora, Intro para no activarla"
                    while ($true) {
                        $c = Read-JuicerChoice $ask
                        if ($c -ne 'A') { break }
                        Write-JuicerShieldHelp
                    }
                    if ($c -eq 'V') { $n = [int]$lost.Level } elseif (-not $up -or $c -ne 'E') {
                        Write-Host '  No se ha activado.'
                        if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                        return 0
                    }
                } elseif ($Level -ne 'Estricto') {
                    # Without saying one, as it was; and asking for a lower one does not lower it.
                    $n = [int]$lost.Level
                    if ($Level -and $n -ge 2) { Write-JuicerWrapped 'Vuelve la estricta, que es la que tenías, no la equilibrada.' 2 'Yellow' }
                }
                Write-JuicerWrapped "Vuelve $(if (@($lost.Blocked).Count -gt 0) { 'con las webs que tenías bloqueadas y ' })con el día en que la activaste." 2 'Gray'
            } elseif ($Level -eq 'Equilibrado') { $n = 1 }
            elseif (-not $Level -and -not $Yes) {
                Write-JuicerWrapped 'Dos niveles. Estricta (la recomendada si es para dejar el porno): además de las webs para adultos cierra proxies, VPN y Reddit, quita las ventanas privadas y deja el DNS sólo al filtro. Equilibrada: las webs para adultos y los atajos más comunes; Reddit, las VPN y las ventanas privadas siguen. Se puede subir de equilibrada a estricta, nunca bajar.' 2 'Gray'
                while ($true) {
                    $c = Read-JuicerChoice 'E = estricta (recomendada), Q = equilibrada, A = necesito ayuda ahora, Intro para no activarla'
                    if ($c -ne 'A') { break }
                    Write-JuicerShieldHelp
                }
                if ($c -eq 'Q' -or $c -eq 'q') { $n = 1 } elseif ($c -ne 'E' -and $c -ne 'e') {
                    Write-Host '  No se ha activado.'
                    if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                    return 0
                }
            }
            Write-Host ''
            if (-not (Test-JuicerConsolePreflight $n)) { Write-Host '  No se ha activado.'; return 1 }
            foreach ($l in (Get-JuicerShieldExplanation $n)) { Write-JuicerWrapped $l 2 'Gray'; Write-Host '' }
            # Typed, not a key that slips.
            if (-not $Yes -and (Read-JuicerChoice 'Escribe ACTIVAR para activarla para siempre (Intro para no hacerlo)') -cne 'ACTIVAR') {
                Write-Host '  No se ha activado.'
                if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                return 0
            }
            if ($lost) { Write-JuicerShieldFixed @(Restore-JuicerShieldLost) }
            # On its own, or stricter than the one it had.
            if (-not $lost -or $n -gt [int]$lost.Level) { Write-JuicerShieldFixed @(Enable-JuicerShield -Level $n) }
            Write-JuicerShieldState
            Write-JuicerWrapped 'Cierra del todo los navegadores abiertos (Brave, Chrome y Edge siguen en segundo plano al cerrar la ventana: icono junto al reloj, «Salir»), o reinicia el PC.' 2 'Yellow'
            # A browser open since before is the normal thing right now, and what to do is said above. Windows
            # still opening the site it is tested with is not: a script has to know.
            if (@((Write-JuicerShieldCheck).Checks | Where-Object { $_.Key -eq 'Prueba' -and $_.Ok -eq $false }).Count -gt 0) { return 1 }
            return 0
        }
        'Subir' {
            if (-not (Test-JuicerShield)) { Write-JuicerWrapped 'La protección no está activada: -ProteccionAdultos Activar.' 2 'Yellow'; return 1 }
            if ((Get-JuicerShieldLevel) -ge 2) { Write-JuicerShieldState; return 0 }
            if (-not (Test-JuicerConsolePreflight 2)) { Write-Host '  Sigue en la equilibrada.'; return 1 }
            foreach ($l in (Get-JuicerShieldExplanation 2)) { Write-JuicerWrapped $l 2 'Gray'; Write-Host '' }
            if (-not $Yes -and (Read-JuicerChoice 'Escribe SUBIR para pasar a la estricta para siempre (Intro para no hacerlo)') -cne 'SUBIR') {
                Write-Host '  Sigue en la equilibrada.'
                if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                return 0
            }
            Write-JuicerShieldFixed @(Enable-JuicerShield -Level 2)
            Write-JuicerShieldState
            return 0
        }
        'Bloquear' {
            if (-not (Test-JuicerShield)) { Write-JuicerWrapped 'La protección no está activada: -ProteccionAdultos Activar.' 2 'Yellow'; return 1 }
            $list = @($Sites | Where-Object { $_ })
            if ($list.Count -eq 0) {
                if ($Yes) { Write-JuicerWrapped "Di qué webs con -BloquearWeb: $(@($script:ShieldPresets.Keys) -join ', ') o ejemplo.com, separadas por comas." 2 'Yellow'; return 2 }
                $ids = @(Write-JuicerShieldPresets)
                $list = @((Read-JuicerChoice 'Números de la lista, o la web (ejemplo.com); varias, con comas. Intro para volver') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } |
                        ForEach-Object { if ($_ -match '^\d{1,2}$' -and [int]$_ -ge 1 -and [int]$_ -le $ids.Count) { $ids[[int]$_ - 1] } else { $_ } })
                if ($list.Count -eq 0) {
                    if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                    return 0
                }
            }
            $bad = @($list | Where-Object { $s = $_; -not @($script:ShieldPresets.Keys | Where-Object { $_ -eq $s }) -and @(ConvertTo-JuicerBlockHosts $s).Count -eq 0 })
            if ($bad.Count -gt 0) { Write-JuicerWrapped ('No parece una web: ' + ($bad -join ', ') + '. Escríbela como ejemplo.com.') 2 'Yellow'; return 2 }
            $strong = $false
            $names = @(foreach ($s in $list) {
                    $known = @($script:ShieldPresets.Keys | Where-Object { $_ -eq $s })
                    # The name that ends up blocked, which is not always the link as it was typed.
                    if ($known.Count -eq 0) { @(ConvertTo-JuicerBlockHosts $s)[0]; continue }
                    $script:ShieldPresets[$known[0]].Title
                    if ($script:ShieldPresets[$known[0]].Strong) { $strong = $true }
                })
            Write-JuicerWrapped ('Se bloquearán para siempre en todo el equipo: ' + ($names -join ', ') + '. No se podrán desbloquear desde Win Juicer.') 2 'Gray'
            # What takes away more than a page (Discord: the app and the voices of your friends) does not go in grey.
            $notice = Get-JuicerShieldBlockNotice $list
            Write-JuicerWrapped $notice 2 $(if ($strong -or $notice -clike '*ATENCIÓN*') { 'Yellow' } else { 'Gray' })
            if (-not $Yes -and (Read-JuicerChoice 'Escribe BLOQUEAR para hacerlo (Intro para no hacerlo)') -cne 'BLOQUEAR') {
                Write-Host '  No se ha bloqueado nada.'
                if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
                return 0
            }
            $added = @(Add-JuicerShieldBlock $list)
            if ($added.Count -eq 0) {
                Write-Host '  Ya estaban bloqueadas.'
            } elseif (([string]$added[0]).StartsWith('*.')) {
                # Blocked before by their names; what is new is the rest of the site.
                Write-JuicerWrapped "[ok] Ahora enteras en los navegadores: $(Join-JuicerShieldNames @($added | ForEach-Object { ([string]$_).Substring(2) }))." 2 'Green'
            } else {
                Write-Host "  [ok] Bloqueadas para siempre ($($added.Count) nombres)." -ForegroundColor Green
            }
            Write-JuicerShieldState
            return 0
        }
    }
    2
}

# The sites typed with an earlier version, closed whole in the browsers. Typed, like everything here that is for
# good; never done by itself.
function Invoke-JuicerConsoleWholeSites {
    param([string[]]$Sites)
    Write-Host ''
    Write-JuicerWrapped "Son: $(Join-JuicerShieldNames $Sites)." 2 'Gray'
    Write-JuicerWrapped (Get-JuicerShieldWholeNotice $Sites) 2 'Gray'
    if ((Read-JuicerChoice 'Escribe BLOQUEAR para hacerlo (Intro para no hacerlo)') -cne 'BLOQUEAR') { Write-Host '  No se ha bloqueado nada más.'; return }
    try {
        $closed = @(Add-JuicerShieldWholeSites $Sites)
        if ($closed.Count -eq 0) { Write-Host '  Ya estaban enteras.' } else { Write-JuicerWrapped "[ok] Ahora enteras en los navegadores: $(Join-JuicerShieldNames $closed)." 2 'Green' }
    } catch {
        Write-JuicerWrapped "$_" 2 'Yellow'
    }
}

function Show-JuicerShield {
    while ($true) {
        Write-JuicerHeader 'Protección contra contenido adulto'
        if (-not (Test-JuicerShield)) {
            [void](Invoke-JuicerShieldCli 'Activar')
            Wait-JuicerKey
            return
        }
        Write-JuicerShieldState
        $up = (Get-JuicerShieldLevel) -lt 2
        # Typed by hand with an earlier version: their name is closed, and the rest of the site is not.
        $narrow = @(Get-JuicerShieldNarrowSites)
        Write-Host ''
        if ($up) { Write-Host '  [1] Pasar a la estricta (para siempre)' }
        Write-Host '  [2] Bloquear más webs para siempre: X, Reddit, Discord… o la que digas'
        Write-Host '  [3] Comprobar que funciona en este PC'
        Write-Host '  [4] Necesito ayuda ahora'
        if ($narrow.Count -gt 0) { Write-Host '  [5] Bloquear también el resto de direcciones de estos sitios' }
        Write-Host '  [6] Poner un acceso directo de la ayuda en el escritorio'
        Write-Host '  [0] Volver'
        switch (Read-JuicerChoice) {
            '1' { if ($up) { [void](Invoke-JuicerShieldCli 'Subir'); Wait-JuicerKey } else { Write-JuicerInvalidChoice $_ } }
            '2' {
                try { [void](Invoke-JuicerShieldCli 'Bloquear') } catch { Write-Host "  $_" -ForegroundColor Yellow }
                Wait-JuicerKey
            }
            '3' { [void](Write-JuicerShieldCheck); Write-JuicerShieldGaps; Wait-JuicerKey }
            '4' { Write-JuicerShieldHelp; Wait-JuicerKey }
            '5' { if ($narrow.Count -gt 0) { Invoke-JuicerConsoleWholeSites $narrow; Wait-JuicerKey } else { Write-JuicerInvalidChoice $_ } }
            '6' {
                $made = New-JuicerShieldHelpShortcut
                Write-Host ''
                Write-JuicerWrapped $made.Text 2 $(if ($made.Ok) { 'Green' } else { 'Yellow' })
                Wait-JuicerKey
            }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

# «Listo para jugar»: a tick or a warning per thing, from what this PC reports.
function Show-JuicerReady {
    Write-JuicerHeader 'Listo para jugar — no cambia nada' -Loading
    if ($script:Screen) { Write-Host '  Mirando el equipo…' -ForegroundColor DarkGray }
    $lines = @(Get-JuicerReady)
    if ($script:Screen) { Write-JuicerHeader 'Listo para jugar — no cambia nada' }
    if ($lines.Count -eq 0) {
        Write-Host '  No se ha podido leer nada de este equipo.' -ForegroundColor Yellow
    }
    foreach ($l in $lines) {
        $mark = $(if ($l.Info) { '[ i]' } elseif ($l.Ok) { '[ok]' } else { '[ !]' })
        Write-Host ('  {0} ' -f $mark) -ForegroundColor $(if ($l.Info) { 'DarkGray' } elseif ($l.Ok) { 'Green' } else { 'Yellow' }) -NoNewline
        Write-Host $l.Title
        if ($l.Reason) { Write-JuicerWrapped $l.Reason 7 'DarkGray' }
    }
    Write-Host ''
    Write-JuicerWrapped 'Lo que no se ha podido leer no aparece: no se da por bueno ni por malo.' 2 'DarkGray'
    Wait-JuicerKey
}

# The quick test of «Mi red» and -Conexion: what it contacts said first, the test, and what it means. It
# changes nothing and keeps no file. Returns the exit code.
function Show-JuicerConnection {
    param([switch]$Simulate)
    Write-JuicerHeader 'Probar mi conexión — no cambia nada'
    Write-JuicerWrapped (Get-JuicerConnectionNotice) 2 'Gray'
    if ($Simulate) { return 0 }
    if ($script:Screen -and (Read-JuicerChoice 'Intro para empezar, 0 para volver') -eq '0') { return 0 }
    Write-Host ''
    $code = 0
    try {
        $r = Invoke-JuicerConnectionTest -OnStatus ${function:Write-JuicerStatusLine}
        Write-Host ''
        Write-Host ''
        Write-JuicerFindings @($r.Findings)
    } catch {
        Write-Host ''
        Write-JuicerWrapped "No se pudo hacer la prueba: $_" 2 'Yellow'
        $code = 1
    }
    Wait-JuicerKey
    $code
}

# --- Mi red -------------------------------------------------------------------

# Whether the keys can be read one by one. Not when the input comes from a pipe, nor in the hosts without a real
# console: there, Intro is asked for instead.
function Test-JuicerKeyboard {
    try { [void][Console]::KeyAvailable; return $true } catch { Write-Verbose "Sin teclado que leer: $_" }
    $false
}

# Whether a key has been pressed since the last time, without waiting for one.
function Test-JuicerKeyPressed {
    $pressed = $false
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); $pressed = $true } } catch { Write-Verbose "Sin teclado que leer: $_" }
    $pressed
}

# How this PC is connected and what Windows tells of it: the top of «Mi red» and of -MiRed.
function Write-JuicerHomeNetState {
    param([Parameter(Mandatory)][hashtable]$State)
    if ($State.Line) { Write-JuicerWrapped "$($State.Line)." 2 'White' }
    Write-JuicerWrapped $State.SetupLine 2 'Gray'
    Write-JuicerWrapped $State.Note 2 'Yellow'
    if ($State.Hint) { Write-JuicerWrapped $State.Hint.Text 2 'Cyan' }
    if ($State.Watches) { Write-JuicerWrapped "Al vigilar tu conexión: $($State.Watches.Text)" 2 'Gray' }
    $findings = @($State.Findings | Where-Object { $_ })
    if ($findings.Count -gt 0) { Write-Host ''; Write-JuicerFindings $findings }
}

# What the PC is connected to, which nobody but the person knows. Keeps the answer and returns its id, or '' when
# it was left for another time.
function Read-JuicerNetSetup {
    param([Parameter(Mandatory)][hashtable]$Question, [switch]$Again)
    Write-Host ''
    Write-Host "  $($Question.Text)" -ForegroundColor White
    Write-JuicerWrapped $Question.Under 2 'DarkGray'
    $choices = @($Question.Choices)
    for ($i = 0; $i -lt $choices.Count; $i++) {
        $mark = if ($choices[$i].Id -ne $Question.Preselect) { '' } elseif ($Again) { '  (lo que dijiste)' } else { '  (parece que es esto)' }
        Write-Host ('  {0,2}  {1}' -f ($i + 1), $choices[$i].Text) -NoNewline
        Write-Host $mark -ForegroundColor DarkGray
    }
    $q = Read-JuicerListNumber $choices.Count 'Número, o Intro para dejarlo'
    if (-not $q) { return '' }
    $id = [string]$choices[$q - 1].Id
    $kept = Set-JuicerHomeNetSetup -Setup $id
    # It counts for this visit anyway.
    if (-not $kept.Saved) { $script:MenuNotice = "No se ha podido guardar para otro día: $($kept.Why)" }
    $id
}

# The advice of a measurement, numbered from Start + 1. Menu: with the option of «Mi red» where each thing is done.
function Write-JuicerNetAdvice {
    param([object[]]$Advice, [int]$Start = 0, [switch]$Menu)
    $price = @{ 1 = '  (un cable)'; 2 = '  (hay que comprar algo)' }
    $n = $Start
    foreach ($a in $Advice) {
        $n++
        Write-Host ('  {0,2}. {1}' -f $n, $a.Title) -ForegroundColor White -NoNewline
        Write-Host "$($price[[int]$a.Cost])" -ForegroundColor DarkGray
        Write-JuicerWrapped $a.Why 6 'DarkGray'
        Write-JuicerWrapped $a.How 6 'Gray'
        if ($a.Fix) { Write-JuicerWrapped $(if ($Menu) { 'Aquí es la opción 8: ajustes que puedes probar.' } else { 'Se hace desde «Mi red», en la ventana o en el menú (-Consola).' }) 6 'Cyan' }
        if ($a.Url -eq 'router') { if ($Menu) { Write-JuicerWrapped 'La página de tu router se abre con la opción 9.' 6 'Cyan' } } elseif ($a.Url) { Write-JuicerWrapped "Se abre con Windows+R, escribiendo $($a.Url)" 6 'Cyan' }
    }
}

# What there is after the first ones, if they ask for it. Only in the menu: the command line writes it all.
function Show-JuicerNetAdviceRest {
    param([Parameter(Mandatory)][object[]]$Rest, [int]$Start)
    if ((Read-JuicerChoice "V para ver el resto ($($Rest.Count) más), Intro para seguir") -ne 'V') { return }
    Write-Host ''
    Write-JuicerNetAdvice $Rest -Start $Start -Menu
}

# What a measurement says: first what happens and where, then the figures, and what to do in order. Menu: three
# things to do and the rest if it is asked for, and the offer to undo what did not help.
function Write-JuicerHomeNetResult {
    param([Parameter(Mandatory)][hashtable]$Result, [switch]$Menu)
    $v = $Result.Verdict
    Write-Host ''
    if (-not $v) { Write-JuicerWrapped 'Lo has parado a medias: no se ha guardado nada.' 2 'Gray'; return }
    Write-JuicerWrapped $v.Title 2 $script:SeverityColors[$v.Severity]
    Write-JuicerWrapped $v.Detail 2 'Gray'
    Write-JuicerWrapped $v.Why 2 'DarkGray'
    Write-JuicerWrapped $v.Explain 2 'Gray'
    if ($v.Second) {
        Write-Host ''
        Write-JuicerWrapped "Además: $($v.Second.Title)" 2 $script:SeverityColors[$v.Second.Severity]
        Write-JuicerWrapped $v.Second.Detail 2 'Gray'
    }
    Write-Host ''
    foreach ($l in @($Result.Lines | Where-Object { $_ })) { Write-JuicerWrapped $l 2 'Gray' }
    if ($Result.LoadNote) {
        Write-JuicerWrapped $Result.LoadNote 2 'Yellow'
        if ($Result.OfferOwn) { Write-JuicerWrapped $(if ($Menu) { 'Puedes ocuparla tú: opción 4, medir con una descarga mía.' } else { 'Puedes ocuparla tú con una descarga: en «Mi red», en la ventana o en el menú (-Consola).' }) 2 'Gray' }
    }
    $findings = @($Result.Findings | Where-Object { $_ })
    if ($findings.Count -gt 0) { Write-Host ''; Write-JuicerFindings $findings }
    if ($Result.Hint) {
        Write-Host ''
        Write-JuicerWrapped $Result.Hint.Text 2 'Cyan'
        # Not to whoever has just said it, when it could not be kept.
        if (-not $Result.Setup) { Write-JuicerWrapped "$(if ($Menu) { 'Dilo en la opción 7' } else { 'Dilo con -ConectadoPor' }): los consejos cambian según a qué aparato llegue tu cable." 2 'Gray' }
    }
    $advice = @($Result.Advice | Where-Object { $_ })
    $rest = @()
    if ($advice.Count -gt 0) {
        Write-Host ''
        Write-Host '  Qué hacer, por orden' -ForegroundColor White
        $first = @(if ($Menu) { $advice | Select-Object -First 3 } else { $advice })
        Write-JuicerNetAdvice $first -Menu:$Menu
        $rest = @($advice | Select-Object -Skip $first.Count)
    }
    if ($Result.Compare) {
        Write-Host ''
        Write-JuicerWrapped $Result.Compare.Text 2 'Cyan'
    }
    Write-JuicerWrapped $Result.SavedWhy 2 'DarkGray'
    if ($rest.Count -gt 0) { Show-JuicerNetAdviceRest $rest $first.Count }
    if ($Result.Compare -and $Result.Compare.Undo) { Invoke-JuicerNetUndoOffer $Result.Compare.Undo.Id $Result.Compare.Undo.Text -Menu:$Menu }
}

# A tweak that was tried and did not help: said, and undone if they want. From the command line, only said.
function Invoke-JuicerNetUndoOffer {
    param([Parameter(Mandatory)][string]$Id, [string]$Text, [switch]$Menu)
    Write-Host ''
    Write-JuicerWrapped $Text 2 'Yellow'
    if (-not $Menu) { Write-JuicerWrapped "Para deshacerlo: -Deshacer $Id" 2 'Gray'; return }
    Write-JuicerUndoCut @(@{ Id = $Id })
    if (Confirm-JuicerAction '¿Lo deshago?') { Show-JuicerResults @(Undo-JuicerEntry $Id) }
}

# Options 2, 3 and 4 of «Mi red». What it does and what it spends is said before, and nothing starts without a yes.
function Invoke-JuicerConsoleHomeNet {
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][ValidateSet('Ocupada', 'Calma', 'Mia')][string]$How, [string]$Setup = '', $CityMs)
    $title = @{ Ocupada = 'Medir también con la línea ocupada'; Calma = 'Medir sin ocupar la línea'; Mia = 'Medir con una descarga mía' }
    $paid = Get-JuicerPaidLine $State.Metered $(if ($Setup) { $Setup } else { [string]$State.Setup }) $State.Link $State.Route
    Write-JuicerHeader $title[$How]
    Write-JuicerWrapped (Get-JuicerHomeNetNotice -Load:($How -eq 'Ocupada') -OwnLoad:($How -eq 'Mia') -Metered $State.Metered -Paid $paid) 2 'Gray'
    if (-not (Confirm-JuicerAction '¿Empezar?')) { return }
    $go = @{ Setup = $Setup; CityMs = $CityMs }
    if ($How -eq 'Ocupada') {
        $go.Load = $true
        # The notice has said that it spends of their data, and they have said yes.
        if ($paid) { $go.AllowMetered = $true }
    } elseif ($How -eq 'Mia') {
        $go.OwnLoad = $true
        # It waits for their download to begin: that is theirs to give up.
        Write-JuicerWrapped 'Para dejarlo a medias, pulsa cualquier tecla.' 2 'DarkGray'
        [void](Test-JuicerKeyPressed)
        $go.ShouldStop = { Test-JuicerKeyPressed }
    }
    Write-Host ''
    try {
        $r = Invoke-JuicerHomeNet @go -OnStatus { param($t) Write-JuicerWrapped $t 2 'DarkGray' }
        Write-JuicerHomeNetResult $r -Menu
    } catch {
        Write-Host ''
        Write-JuicerWrapped "No se ha podido medir: $_" 2 'Yellow'
    }
    Wait-JuicerKey
}

# Option 5. Returns the ms of the nearest city, which the next measurement uses to tell distance from a fault.
function Show-JuicerCityTest {
    Write-JuicerHeader 'Ping a otras ciudades'
    Write-JuicerWrapped (Get-JuicerCityNotice) 2 'Gray'
    if (-not (Confirm-JuicerAction '¿Empezar?')) { return }
    Write-Host ''
    try {
        $r = Invoke-JuicerCityTest -OnStatus ${function:Write-JuicerStatusLine}
        Write-Host ''
        Write-Host ''
        Write-JuicerWrapped $r.Warning 2 'Yellow'
        foreach ($c in @($r.Rows)) { Write-Host "  $($c.Text)" -ForegroundColor $(if ($null -eq $c.Ms) { 'DarkGray' } else { 'Gray' }) }
        Write-Host ''
        Write-JuicerWrapped $r.Note 2 'DarkGray'
        Write-JuicerWrapped $r.Game 2 'Gray'
        $r.Nearest
    } catch {
        Write-Host ''
        Write-JuicerWrapped "No se pudo hacer la prueba: $_" 2 'Yellow'
    }
    Wait-JuicerKey
}

# Option 6: asks the router and internet while they play in the other window, until a key is pressed here, and
# then tells the pauses one by one and what to do about them. Setup: what was said in this visit and could not be kept.
function Show-JuicerNetWatch {
    param([string]$Setup = '')
    Write-JuicerHeader 'Vigilar mientras juego'
    Write-JuicerWrapped 'Mientras juegas, pregunta a tu router y a 1.1.1.1 (Cloudflare) dos veces por segundo, y al pararla te dice a qué hora ha habido parones y de qué lado vinieron. Un tirón muy corto puede no verse.' 2 'Gray'
    Write-JuicerWrapped 'Deja esta ventana abierta y juega como siempre, al menos 10 minutos para poder comparar. Para sola a las 3 horas; si cierras Win Juicer antes de pararla, no se guarda.' 2 'Gray'
    if ((Read-JuicerChoice 'Intro para empezar, 0 para volver') -eq '0' -or $script:InputClosed) { return }
    $w = $null
    try { $w = Start-JuicerNetWatch } catch { Write-JuicerLog "Vigilar la red: no empieza: $_" }
    if (-not $w -or -not $w.Running) {
        Write-JuicerWrapped $(if ($w -and $w.Why) { $w.Why } else { 'No se ha podido empezar a vigilar.' }) 2 'Yellow'
        Wait-JuicerKey
        return
    }
    Write-Host ''
    try {
        if (Test-JuicerKeyboard) {
            [void](Test-JuicerKeyPressed)
            while ($w.Running -and -not (Test-JuicerKeyPressed)) {
                Write-JuicerStatusLine ('Vigilando: {0}:{1:00}. Pulsa cualquier tecla para pararla.' -f [Math]::Floor([int]$w.Seconds / 60), ([int]$w.Seconds % 60))
                Start-Sleep -Milliseconds 500
                $w = Get-JuicerNetWatch -Quick
            }
        } else {
            [void](Read-JuicerChoice 'Vigilando. Pulsa Intro para pararla')
        }
    } finally {
        # Also when they leave with Ctrl+C: it never goes on by itself.
        $w = Stop-JuicerNetWatch -Setup $Setup
    }
    Write-Host ''
    Write-Host ''
    Write-JuicerWrapped $w.Summary 2 'White'
    foreach ($x in @($w.Moments | Where-Object { $_ })) { Write-JuicerWrapped $x.Text 4 'Gray' }
    $advice = @($w.Advice | Where-Object { $_ })
    if ($advice.Count -gt 0) {
        Write-Host ''
        Write-Host '  Qué hacer, por orden' -ForegroundColor White
        if (-not $w.Setup -and $w.Seen -and [int]$w.Seen.HomePauses -ge 2) { Write-JuicerWrapped 'Di en la opción 7 a qué aparato te conectas: los consejos cambian.' 2 'Gray' }
        Write-JuicerNetAdvice @($advice | Select-Object -First 3) -Menu
        Write-Host ''
    }
    if ($w.Minutes -lt 1) { Write-JuicerWrapped 'Ha durado menos de un minuto: no se guarda.' 2 'DarkGray' } elseif (-not $w.Saved) { Write-JuicerWrapped 'No se ha guardado para comparar otro día.' 2 'DarkGray' }
    if ($advice.Count -gt 3) { Show-JuicerNetAdviceRest @($advice | Select-Object -Skip 3) 3 }
    if ($w.Compare) {
        if ($w.Compare.Undo) { Invoke-JuicerNetUndoOffer $w.Compare.Undo $w.Compare.Text -Menu } else { Write-Host ''; Write-JuicerWrapped $w.Compare.Text 2 'Cyan' }
    }
    Wait-JuicerKey
}

# What each trial of the network asks of whoever tries it. The two that cut it have their own question.
$script:NetTrialNotices = @{
    'red.wifiahorro'   = 'Dura unos dos minutos. No uses internet mientras tanto. Se queda puesto sólo si se nota.'
    'red.cableprimero' = 'Dura menos de un minuto. No uses internet mientras tanto. Se queda puesto sólo si por el cable va igual o mejor.'
}

# Option 8: only what this PC could use, tried or put one at a time.
function Show-JuicerNetOffers {
    param([object[]]$Offers)
    Write-JuicerHeader 'Ajustes que puedes probar'
    $list = @($Offers | Where-Object { $_ })
    if ($list.Count -eq 0) {
        Write-JuicerWrapped 'Ahora mismo no hay ninguno para tu red: sólo aparecen cuando a tu PC le hacen falta. Los que ya has puesto se quitan en «Deshacer» (11).' 2 'Gray'
        Wait-JuicerKey
        return
    }
    $n = 0
    foreach ($o in $list) {
        $n++
        Write-Host ('  {0,2}. {1}' -f $n, $o.Title) -ForegroundColor White
        Write-JuicerWrapped $o.Why 6 'Gray'
        Write-JuicerWrapped $o.Skip 6 'DarkGray'
    }
    $q = Read-JuicerListNumber $list.Count 'Número del que quieras probar, Intro para volver'
    if (-not $q) { return }
    $o = $list[$q - 1]
    if ($o.Skip) { Write-JuicerWrapped $o.Skip 2 'Yellow'; Wait-JuicerKey; return }
    $go = @{ Id = $o.Id }
    if ($o.Id -in $script:NetCutTweaks) {
        if (-not (Confirm-JuicerNetCut $o.Title)) { return }
    } elseif ($script:NetTrialNotices.ContainsKey([string]$o.Id)) {
        Write-Host ''
        Write-JuicerWrapped $script:NetTrialNotices[[string]$o.Id] 2 'Yellow'
        if (-not (Confirm-JuicerAction '¿Empezar?')) { return }
        # Only these two can be left half way: they undo what was started.
        Write-JuicerWrapped 'Para dejarlo a medias, pulsa cualquier tecla: puede tardar unos 10 segundos en parar.' 2 'DarkGray'
        [void](Test-JuicerKeyPressed)
        $go.ShouldStop = { Test-JuicerKeyPressed }
    }
    Write-Host ''
    try {
        $r = Invoke-JuicerNetTrial @go -OnStatus { param($t) Write-JuicerWrapped $t 2 'DarkGray' }
        Write-Host ''
        Write-JuicerWrapped $r.Detail 2 $(if ($r.Kept) { 'Green' } else { 'Gray' })
    } catch {
        Write-Host ''
        Write-JuicerWrapped "$_" 2 'Yellow'
    }
    Wait-JuicerKey
}

# «Mi red»: how this PC is connected, where it fails and what to do first.
function Show-JuicerHomeNet {
    $asked = $false
    # What was answered in this visit and could not be kept, and the network and the medium it was said of: the cable
    # may go to a repeater where the wifi goes to the router.
    $setup = ''
    $place = ''
    $nearest = $null
    while ($true) {
        Write-JuicerHeader 'Mi red' -Loading
        Write-Host '  Mirando cómo estás conectado…' -ForegroundColor DarkGray
        $s = $null
        try {
            $s = Get-JuicerHomeNetState
        } catch {
            Write-JuicerWrapped "No se ha podido mirar tu red: $_" 2 'Yellow'
            Wait-JuicerKey
            return
        }
        $now = if ($s.Link) { "$($s.Link.Guid)|$(if ($s.Route) { $s.Route.Gateway })" } else { '' }
        if ($now -and $now -ne $place) { $place = $now; $setup = ''; $asked = $false }
        # Once it is kept, the engine reads it itself, for the network there is by then.
        if ($s.Asked -and $s.Setup -eq $setup) { $setup = '' }
        Write-JuicerHeader 'Mi red'
        Write-JuicerHomeNetState $s
        # Asked once in each visit and for each way of connecting; the advice depends on it.
        if (-not $s.Asked -and -not $asked -and $s.Question) {
            $setup = Read-JuicerNetSetup $s.Question
            # A number that is not there is asked again, and with the answer everything is looked at again.
            if ($setup -or -not $script:MenuNotice) { $asked = $true }
            if ($setup -or $script:MenuNotice) { continue }
        }
        $ready = @($s.Offers | Where-Object { $_ }).Count
        Write-Host ''
        Write-JuicerMenu @(
            @('1', 'Prueba rápida', 'latencia, variación y cortes hasta tu router y hasta internet'),
            @('2', 'Medir también con la línea ocupada', 'medio minuto: cuando alguien descarga es cuando se estropean las partidas'),
            @('3', 'Medir sin ocupar la línea', 'unos 10 segundos, y casi no gasta datos'),
            @('4', 'Medir con una descarga mía', 'la empiezas tú cuando te lo pida'),
            @('5', 'Ping a otras ciudades', 'para elegir el servidor más cercano'),
            @('6', 'Vigilar mientras juego', 'a qué hora hay parones, y si vienen de tu casa o de fuera'),
            @('7', 'Cambiar cómo estoy conectado', 'router, repetidor, mesh, PLC o móvil'),
            @('8', 'Ajustes que puedes probar', $(if ($ready -gt 0) { "para tu red, ahora: $ready" } else { 'ahora mismo, ninguno para tu red' })),
            @('9', 'Abrir la página de tu router', 'en tu navegador'),
            @('10', 'Olvidar esta red', 'borra lo que Win Juicer guarda de ella: medidas y vigilancias'),
            @('0', 'Volver', '')
        )
        switch (Read-JuicerChoice 'Elige, Intro para volver') {
            '1' { [void](Show-JuicerConnection) }
            '2' { Invoke-JuicerConsoleHomeNet $s 'Ocupada' $setup $nearest }
            '3' { Invoke-JuicerConsoleHomeNet $s 'Calma' $setup $nearest }
            '4' { Invoke-JuicerConsoleHomeNet $s 'Mia' $setup $nearest }
            '5' {
                $ms = Show-JuicerCityTest
                if ($null -ne $ms) { $nearest = $ms }
            }
            '6' { Show-JuicerNetWatch $setup }
            '7' {
                if ($s.Question) {
                    $said = Read-JuicerNetSetup $s.Question -Again:$s.Asked
                    if ($said) { $setup = $said; $asked = $true }
                } else {
                    $script:MenuNotice = 'Sin saber por dónde sale tu PC a internet no se puede decir.'
                }
            }
            '8' { Show-JuicerNetOffers @($s.Offers) }
            '9' {
                $opened = $false
                try { $opened = Open-JuicerRouterPage } catch { Write-JuicerLog "No se abrió la página del router: $_" }
                $script:MenuNotice = if ($opened) { 'La página de tu router se abre en tu navegador. Si pide una clave, suele estar en la pegatina del propio router.' } else { 'No se ha encontrado la página de tu router: ahora mismo no sales a internet por uno de casa.' }
            }
            '10' {
                if (Confirm-JuicerAction '¿Olvidar esta red: a qué aparato te conectas, sus medidas y sus vigilancias?') {
                    try {
                        $script:MenuNotice = if (Remove-JuicerHomeNet) { 'Olvidada: de esta red ya no hay nada guardado.' } else { 'No había nada guardado de esta red.' }
                        $setup = ''
                        # Not to be asked for the same thing at once: it is for the next visit.
                        $asked = $true
                    } catch {
                        $script:MenuNotice = "No se ha podido olvidar: $_"
                    }
                }
            }
            '0' { return }
            '' { return }
            default { Write-JuicerInvalidChoice $_ }
        }
    }
}

# -MiRed: the state, what could be tried, the measurement and what to do, in order. It tries nothing by itself:
# two of the tweaks cut the network. 0 when it has measured, 1 when it could not, 2 when it had to ask before
# occupying the line and nobody was there.
function Invoke-JuicerHomeNetCli {
    param([switch]$NoLoad, [string]$Setup = '', [switch]$Simulate)
    Write-JuicerHeader 'Mi red — medir no cambia nada en tu PC'
    if ($Simulate) {
        # Without looking at the network: only what has just been said counts, and through a phone -Si does not fill it.
        $paid = if ($Setup -eq 'Movil') { 'Movil' } else { '' }
        Write-JuicerWrapped (Get-JuicerHomeNetNotice -Load:(-not $NoLoad -and ($script:Interactive -or -not $paid)) -Paid $paid) 2 'Gray'
        return 0
    }
    Write-Host '  Mirando cómo estás conectado…' -ForegroundColor DarkGray
    $s = $null
    try {
        if ($Setup) {
            $kept = Set-JuicerHomeNetSetup -Setup $Setup
            if (-not $kept.Saved) { Write-JuicerWrapped "Vale para esta medida, pero no se ha podido guardar: $($kept.Why)" 2 'Yellow' }
        }
        $s = Get-JuicerHomeNetState
    } catch {
        Write-JuicerWrapped "No se ha podido mirar tu red: $_" 2 'Yellow'
        return 1
    }
    Write-Host ''
    Write-JuicerHomeNetState $s
    $offers = @($s.Offers | Where-Object { $_ })
    if ($offers.Count -gt 0) {
        Write-Host ''
        Write-Host '  Ajustes que puedes probar' -ForegroundColor White
        foreach ($o in $offers) {
            Write-JuicerWrapped "$($o.Id): $($o.Title). $($o.Why)" 4 'Gray'
            Write-JuicerWrapped $o.Skip 6 'DarkGray'
        }
        Write-JuicerWrapped 'Se prueban desde «Mi red», en la ventana o en el menú (-Consola).' 4 'DarkGray'
    }
    Write-Host ''
    $go = @{ Setup = $Setup }
    # Through a VPN the line is never occupied (what would be measured is not theirs): there is nothing to ask.
    if ($NoLoad -or $s.Vpn) {
        Write-JuicerWrapped (Get-JuicerHomeNetNotice) 2 'Gray'
    } else {
        # With -Si, a line that is paid by what it is used (a phone's too) is not going to be occupied: it is not said that it will.
        $paid = Get-JuicerPaidLine $s.Metered $(if ($Setup) { $Setup } else { [string]$s.Setup }) $s.Link $s.Route
        $calm = [bool]$paid -and -not $script:Interactive
        Write-JuicerWrapped (Get-JuicerHomeNetNotice -Load:(-not $calm) -Metered $s.Metered -Paid $paid) 2 'Gray'
        $go.Load = $true
        if ($script:Interactive) {
            if (Confirm-JuicerAction '¿Ocupar la línea para medirla?') {
                # Somebody has read that it spends of their data and has said yes; -Si is not enough for that.
                if ($paid) { $go.AllowMetered = $true }
            } elseif ($script:InputClosed) {
                # Through a phone or a metered line -Si does not fill it: it is not offered for that.
                Write-JuicerWrapped $(if ($paid) { 'No hay nadie para contestar: añade -SinCarga para medir sólo en calma. Ocupar la línea hay que aceptarlo a mano, porque gasta datos.' }
                    else { 'No hay nadie para contestar: añade -SinCarga para medir sin ocupar la línea, o -Si para ocuparla sin preguntar.' }) 2 'Yellow'
                return 2
            } else {
                $go.Remove('Load')
                Write-JuicerWrapped 'Se mide sin ocuparla.' 2 'Gray'
            }
        }
    }
    Write-Host ''
    $r = $null
    try {
        $r = Invoke-JuicerHomeNet @go -OnStatus { param($t) Write-JuicerWrapped $t 2 'DarkGray' }
    } catch {
        Write-JuicerWrapped "No se ha podido medir: $_" 2 'Yellow'
        return 1
    }
    Write-JuicerHomeNetResult $r
    if (-not $r.Verdict -or $r.Verdict.Id -eq 'nadie') { return 1 }
    0
}

function Show-JuicerNews {
    Write-JuicerHeader 'Novedades'
    $news = @(Get-JuicerNews)
    if ($news.Count -eq 0) { Write-JuicerWrapped 'Esta copia de Win Juicer no trae la lista de novedades.' 2 'Gray' }
    foreach ($l in @(Format-JuicerNews $news -Max 3)) {
        if (-not $l) { Write-Host '' } elseif ($l -like '· *') { Write-JuicerWrapped $l 4 'Gray' } else { Write-Host "  $l" -ForegroundColor White }
    }
    Wait-JuicerKey
}

# «Quitar Win Juicer» and -Desinstalar: what goes and what stays is always listed; then the question
# (with -Si, no) and the work. Returns @{ Code; Done }; Done, when it has really gone.
function Invoke-JuicerConsoleUninstall {
    param([switch]$Simulate)
    $plan = $null
    try {
        $plan = Get-JuicerUninstallPlan
    } catch {
        Write-JuicerWrapped "No se ha quitado nada, porque sin leer el diario de cambios no se pueden deshacer. $_" 2 'Red'
        return @{ Code = 1; Done = $false }
    }
    Write-Host ''
    Write-JuicerWrapped (Format-JuicerUninstallConfirm $plan -NoQuestion) 2 'Gray'
    Write-JuicerUndoCut @($plan.Entries)
    if ($Simulate) { return @{ Code = 0; Done = $false } }
    if (-not (Confirm-JuicerAction '¿Quitar Win Juicer de este PC?')) {
        if ($script:InputClosed) { Write-JuicerNobodyThere; return @{ Code = 2; Done = $false } }
        Write-JuicerWrapped 'No se ha quitado nada.' 2 'Gray'
        return @{ Code = 0; Done = $false }
    }
    while ($true) {
        $r = Invoke-JuicerUninstall
        if (@($r.Results).Count -gt 0) { Show-JuicerResults @($r.Results) }
        Write-Host ''
        Write-JuicerWrapped $r.Message 2 $(if ($r.Ok) { 'Green' } else { 'Yellow' })
        # An app that will never come back would stop it for ever: here is the way out, with nothing else left to undo.
        # Only with somebody there; it goes round again only if the list has been emptied.
        if ($r.Ok -or -not $script:Interactive -or @($r.Gone | Where-Object { $_ }).Count -eq 0) { break }
        Invoke-JuicerGoneApps $r.Results
        $left = 1
        try { $left = (Read-JuicerJournal).Count } catch { Write-JuicerLog "Quitar Win Juicer: sin saber si queda algo por deshacer: $_" }
        if ($left -gt 0 -or -not (Confirm-JuicerAction 'Ya no queda nada por deshacer. ¿Quitar ahora Win Juicer?')) { break }
    }
    @{ Code = $(if ($r.Ok) { 0 } else { 1 }); Done = [bool]$r.Ok }
}

# When this PC started, read once and only when something waits for a restart. Null when it cannot be read.
$script:ConsoleBoot = $null

function Get-JuicerConsoleBoot {
    if ($null -eq $script:ConsoleBoot) {
        try { $script:ConsoleBoot = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { Write-JuicerLog "Sin saber cuándo arrancó el PC: $_" }
    }
    $script:ConsoleBoot
}

# What was applied and still waits for a restart, also from another time Win Juicer was open: one line in the main
# menu. Only the state of those is read.
function Write-JuicerRebootWaiting {
    try {
        $journal = Read-JuicerJournal
        if (@($journal | Where-Object { $_.Reboot -eq 'Reinicio' }).Count -eq 0) { return }
        $boot = Get-JuicerConsoleBoot
        $states = @{}
        foreach ($e in @($journal | Where-Object { $_.Reboot -eq 'Reinicio' -and (Test-JuicerAppliedAfterBoot $_ $boot) })) {
            $id = ([string]$e.Id).TrimEnd('!')
            $t = Find-JuicerTweak $id
            if (-not $t) { continue }
            $states[$id] = @{
                State = (Get-JuicerTweakState $t $journal).State
                Inverse = $(if ($t.Off) { (Get-JuicerTweakState (Get-JuicerInverseTweak $t) $journal).State } else { '' })
            }
        }
        $n = (Get-JuicerRebootWaiting $journal $boot $states).Count
        if ($n -eq 0) { return }
        Write-JuicerWrapped "$(if ($n -eq 1) { 'Falta 1 cambio' } else { "Faltan $n cambios" }) por completar: reinicia el PC. Tiene que ser Reiniciar, no Apagar: con el inicio rápido, apagar no basta." 2 'Yellow'
        Write-Host ''
    } catch {
        Write-JuicerLog "Sin saber qué espera a un reinicio: $_"
    }
}

function Show-JuicerMainMenu {
    # Whose the changes from before that was written down are, so that nobody undoes them in another account.
    try { [void](Update-JuicerJournalOwner) } catch { Write-JuicerLog "No se pudo apuntar de qué cuenta son los cambios: $_" }
    $script:UpdateNotice = Get-JuicerUpdateNotice
    # Said once, under the first header: a data folder that somebody else had made and is not used.
    $aside = Get-JuicerHomeNotice
    if ($aside) { $script:MenuNotice = $aside }
    # Said once, before the first menu: it does not change while the program runs.
    $mismatch = $null
    try { $mismatch = Get-JuicerUserMismatch } catch { Write-JuicerLog "No se pudo comparar usuarios: $_" }
    $warnedUser = $false
    while ($true) {
        Write-JuicerHeader
        if ($mismatch -and -not $warnedUser) {
            $warnedUser = $true
            Write-JuicerWrapped (Get-JuicerUserMismatchText $mismatch) 2 'Yellow'
            Write-Host ''
        }
        Write-JuicerMenu @(
            @('1', 'Diagnóstico', 'hardware, overclock y BIOS: qué frena a este equipo'),
            @('2', 'Recomendado', 'lo que conviene a este equipo, según su hardware'),
            @('3', 'Perfiles', 'Seguro · Rendimiento · Extremo'),
            @('4', 'Ajustes uno a uno', 'estado, ganancia y coste; preferencias y componentes'),
            @('5', 'Debloat', 'las apps que vienen con Windows, una a una'),
            @('6', 'Programas de inicio', 'lo que arranca solo con Windows'),
            @('7', 'Juegos', 'tus juegos, frame pacer, medir FPS, gráfica y Defender'),
            @('8', 'Red y DNS', 'elegir servidor DNS'),
            @('9', 'Instalar programas', 'con winget: lanzadores, navegadores, herramientas'),
            @('10', 'Mantenimiento', 'limpieza, TRIM, reparar Windows, la red y Windows Update'),
            @('11', 'Deshacer', 'todo, o cambio a cambio'),
            @('12', 'Lo que no hacemos', 'los «trucos» que circulan, y por qué no'),
            @('13', 'Antes y después', 'arranque, procesos y memoria: qué han cambiado los ajustes'),
            @('14', 'Ajuste fino', 'undervolt de CPU y overclock de GPU para tus componentes, y vigilarlos'),
            @('15', 'Protección contra contenido adulto', 'opcional y para siempre: bloquea el porno y sus atajos'),
            @('16', 'Listo para jugar', 'Modo juego, HAGS, Resizable BAR, energía, monitor: de un vistazo'),
            @('17', 'Mi red', 'medir y mejorar la conexión: en calma, con la línea ocupada y mientras juegas'),
            @('18', 'Novedades', 'qué trae de nuevo cada versión'),
            @('19', 'Quitar Win Juicer de este PC', 'deshace tus cambios y se borra; antes enseña qué se va y qué se queda'),
            @('0', 'Salir', '')
        )
        # What Windows has undone since: only when something has been (and the journal reads).
        try {
            $drift = @(Get-JuicerDrift)
            if ($drift.Count -gt 0) {
                $sum = Format-JuicerDriftSummary $drift
                Write-JuicerWrapped "$($sum.Title): $(if ($sum.OnlyNew) { 'complétalo' } else { 'míralo y vuelve a aplicarlo' }) en Deshacer (11), o con -Revisar -Si." 2 'Yellow'
                Write-Host ''
            }
            Write-JuicerRebootWaiting
        } catch {
            if ($script:JournalReadKind -eq 'Ocupado') {
                Write-JuicerWrapped 'El diario de cambios no se puede leer ahora mismo: puede que lo esté usando otro programa.' 2 'Yellow'
            } else {
                Write-JuicerWrapped 'El diario de cambios no se puede leer: entra en Deshacer (11), que ofrece restaurar la copia anterior.' 2 'Red'
            }
            Write-Host ''
        }
        if ($script:UpdateNotice) {
            Write-JuicerWrapped "$($script:UpdateNotice.Text) A: actualizar ahora (abre PowerShell con la orden publicada, que comprueba su SHA256, y cierra Win Juicer). O, en PowerShell: $($script:UpdateNotice.Command)" 2 'Yellow'
            Write-JuicerWrapped $script:UpdateNotice.Detail 2 'DarkGray'
            Write-Host ''
        }
        $c = Read-JuicerChoice
        switch ($c) {
            '1' { Show-JuicerAudit }
            '2' { Show-JuicerRecommended }
            '3' { Show-JuicerProfiles }
            '4' { Show-JuicerTweakList }
            '5' { Show-JuicerDebloat }
            '6' { Show-JuicerStartup }
            '7' { Show-JuicerGames }
            '8' { Show-JuicerDns }
            '9' { Show-JuicerInstall }
            '10' { Show-JuicerMaintenance }
            '11' { Show-JuicerUndo }
            '12' { Show-JuicerMyths }
            '13' { Show-JuicerMeasure }
            '14' { Show-JuicerFineTune }
            '15' { Show-JuicerShield }
            '16' { Show-JuicerReady }
            '17' { Show-JuicerHomeNet }
            '18' { Show-JuicerNews }
            '19' {
                Write-JuicerHeader 'Quitar Win Juicer de este PC'
                $gone = Invoke-JuicerConsoleUninstall
                Wait-JuicerKey
                # Its folders are deleted when this process ends: nothing to go back to.
                if ($gone.Done) { return }
            }
            'A' {
                if (-not $script:UpdateNotice) { Write-JuicerInvalidChoice $c; continue }
                if (Confirm-JuicerAction 'Se abre PowerShell con la orden publicada y Win Juicer se cierra. ¿Actualizar ahora?') {
                    try { Start-JuicerUpdate $script:UpdateNotice; return } catch { Write-JuicerWrapped "$_" 2 'Red'; Wait-JuicerKey }
                }
            }
            '0' { return }
            default { if ($script:InputClosed) { return }; Write-JuicerInvalidChoice $c }
        }
    }
}

# --- Non-interactive entry points --------------------------------------------

function Show-JuicerList {
    $journal = Read-JuicerJournal
    $n = 0
    foreach ($cat in $script:CategoryOrder) {
        $inCat = @(Get-JuicerCatalog | Where-Object { $_.Category -eq $cat })
        if ($inCat.Count -eq 0) { continue }
        Write-Host ''
        Write-Host "  $cat" -ForegroundColor White
        foreach ($t in $inCat) {
            $n++
            $s = Get-JuicerTweakState $t $journal
            $m = $script:StateMarks[$s.State]
            Write-Host ('  {0} ' -f $m[0]) -ForegroundColor $m[1] -NoNewline
            Write-Host ('{0,-22} ' -f $t.Id) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-12} ' -f $script:LevelNames[[int]$t.Level]) -ForegroundColor DarkGray -NoNewline
            Write-Host $t.Title
        }
    }
    Write-JuicerLegend
    # The names -QuitarApps and -Instalar take. After everything else, so whoever reads the settings with
    # a script still finds them where they were.
    Write-Host ''
    Write-Host '  Apps que se pueden quitar (-QuitarApps)' -ForegroundColor White
    $read = $true
    foreach ($a in (Get-JuicerDebloatApps)) {
        $there = $false
        if ($read) {
            try {
                $cur = & (Get-JuicerBackend).AppxRead $a.Name
                $there = [bool]($cur -and $cur.Installed)
            } catch {
                # The names are still worth listing without the mark.
                Write-JuicerLog "No se pudieron leer las apps instaladas para -Lista: $_"
                $read = $false
            }
        }
        Write-Host ('  {0,-42} ' -f $a.Name) -ForegroundColor Yellow -NoNewline
        Write-Host $a.Title -NoNewline
        Write-Host $(if ($there) { ' · instalada' } else { '' }) -ForegroundColor DarkGray
    }
    Write-Host ''
    Write-Host '  Programas para instalar (-Instalar)' -ForegroundColor White
    foreach ($a in (Get-JuicerWingetApps)) {
        Write-Host ('  {0,-42} ' -f $a.Id) -ForegroundColor Yellow -NoNewline
        Write-Host $a.Name
    }
}

# For a name that is not one: up to five of those it may have meant, or where they are listed. Items are
# @{ Id; Name }.
function Format-JuicerNameHint {
    param([string]$Text, [object[]]$Items)
    $ci = [StringComparison]::OrdinalIgnoreCase
    $hits = @($Items | Where-Object { $Text -and (([string]$_.Id).IndexOf($Text, $ci) -ge 0 -or ([string]$_.Name).IndexOf($Text, $ci) -ge 0) } | Select-Object -First 5 | ForEach-Object { "$($_.Id) ($($_.Name))" })
    if ($hits.Count -eq 0) { return 'Los nombres salen con -Lista.' }
    "¿Quizá: $($hits -join ', ')?"
}

function Show-JuicerEquipo {
    $hw = Get-JuicerHardwareProfile
    Write-Host ''
    foreach ($l in (Format-JuicerHardwareSummary $hw)) { Write-Host "  $l" }
    $advice = Get-JuicerAdvice $hw
    $labels = @{ Recomendado = 'recomendado'; Opcional = 'opcional'; NoRecomendado = 'no recomendado' }
    foreach ($cat in $script:CategoryOrder) {
        $inCat = @(Get-JuicerCatalog | Where-Object { $_.Category -eq $cat })
        if ($inCat.Count -eq 0) { continue }
        Write-Host ''
        Write-Host "  $cat" -ForegroundColor White
        foreach ($t in $inCat) {
            $a = $advice[$t.Id]
            $m = $script:VerdictMarks[$a.Verdict]
            Write-Host ('  {0} ' -f $m[0]) -ForegroundColor $m[1] -NoNewline
            Write-Host ('{0,-22} ' -f $t.Id) -ForegroundColor Yellow -NoNewline
            Write-Host ('{0,-15} ' -f $labels[$a.Verdict]) -ForegroundColor $(if ($a.Verdict -eq 'Recomendado') { 'Green' } else { 'DarkGray' }) -NoNewline
            Write-Host $a.Reason -ForegroundColor Gray
        }
    }
}

# -QuitarApps takes package names (Microsoft.BingNews), what comes after
# «app:» in the journal, or a catalog id from Apps (apps.onedrive).
function Resolve-JuicerAppTweak {
    param([string]$Name)
    $n = $Name -replace '^app:', ''
    $app = Find-JuicerDebloatApp $n
    if ($app) { return (New-JuicerAppxTweak $app) }
    $t = Find-JuicerTweak $n
    if ($t -and $t.Category -eq 'Apps') { return $t }
    $null
}

# Whether two orders given together both run. Each one returns when it ends, so the second would be
# dropped without a word: only these chain, and any other pair is refused before anything changes.
function Test-JuicerOrdersChain {
    param([string]$First, [string]$Second)
    # The changes are gathered and applied together.
    $changes = 'Perfil', 'Recomendado', 'Aplicar', 'Deshacer', 'DeshacerTodo', 'QuitarApps', 'Dns', 'Importar'
    # How the screen is used and what sets the pace, and then one of the orders that use it.
    $setup = 'PantallaOled', 'ModoMonitor', 'MotorPacer'
    $pace = 'LimitarFps', 'CalibrarJuego', 'OptimizarJuegos'
    if ($First -in 'Medir', 'NuevaMedida' -and $Second -in 'Medir', 'NuevaMedida') { return $true }
    ($First -in $changes -and $Second -in $changes) -or ($First -in $setup -and $Second -in ($setup + $pace)) -or ($Second -in $setup -and $First -in $pace)
}

# What is wrong with the orders of a command line, as a sentence, or nothing. Asked: the orders, by the
# name of their parameter; Given: every parameter that was written.
function Test-JuicerCliArguments {
    param([string[]]$Asked = @(), [string[]]$Given = @(), [switch]$Simulate)
    # Modifiers on their own (-Prioridad, -Juego, -Fps, -Simular, -Si…) do nothing: say what they go
    # with, instead of opening the window as if nothing had been asked.
    if ($Asked.Count -eq 0) {
        $alone = @($Given | Where-Object { $_ -notin 'Consola', 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction' })
        if ($alone.Count -eq 0) { return }
        return (($alone | ForEach-Object { "-$_" }) -join ', ') + ' no hace nada por sí solo: va con una acción, como -Perfil, -Aplicar, -LimitarFps o -CalibrarJuego. Sin parámetros se abre la ventana.'
    }
    # -Simular promises «sin cambiar nada». Only the orders that can show what they would do honour it;
    # any other that changes something, or writes a file, would just run, so it is refused.
    if ($Simulate) {
        $noSim = 'Informe', 'Exportar', 'Medir', 'NuevaMedida', 'MedirJuego', 'CalibrarJuego', 'ApuntarAjuste', 'OlvidarAjuste', 'LimitarFps', 'MotorPacer', 'ModoMonitor', 'PantallaOled',
        'OptimizarJuegos', 'Mantener', 'MantenerJuegos', 'ProteccionAdultos', 'Instalar', 'RestaurarDiario', 'ModoPrudente', 'RestaurarPerfilesNvidia'
        $blocked = @($Asked | Where-Object { $_ -in $noSim }) | Select-Object -First 1
        # -BloquearWeb alone is the protection too, but nobody wrote that name.
        if ($blocked -eq 'ProteccionAdultos' -and $Given -contains 'BloquearWeb') { $blocked = 'BloquearWeb' }
        if ($blocked) { return "-Simular no vale con -${blocked}: no puede enseñarse sin hacerlo." }
    }
    for ($i = 0; $i -lt $Asked.Count; $i++) {
        for ($j = $i + 1; $j -lt $Asked.Count; $j++) {
            if (-not (Test-JuicerOrdersChain $Asked[$i] $Asked[$j])) { return "-$($Asked[$i]) no va junto a -$($Asked[$j]): ejecútalos por separado, uno detrás de otro." }
        }
    }
}

# What WinJuicer.ps1 runs once elevated. Returns the process exit code: 0 when
# everything went through, 1 if anything failed, 2 for a bad argument.
function Start-Juicer {
    [CmdletBinding()]
    param(
        [switch]$Diagnostico,
        [string]$Informe,
        [switch]$Equipo,
        [switch]$Medir,
        [switch]$NuevaMedida,
        [switch]$ApuntarAjuste,
        [string]$AjusteCpu,
        [string]$AjusteGpu,
        [ValidateSet('', 'Afterburner', 'Adrenalin', 'Intel')][string]$HerramientaGpu = '',
        [switch]$OlvidarAjuste,
        [int]$MedirJuego,
        [string]$Juego,
        [string[]]$LimitarFps = @(),
        [string]$CalibrarJuego,
        [ValidateSet('', 'Fluidez', 'Latencia')][string]$Prioridad = '',
        [ValidateSet('', 'Auto', 'nvidia', 'rtss')][string]$MotorPacer = '',
        [ValidateSet('', 'Activar', 'Desactivar')][string]$ModoPrudente = '',
        [switch]$RestaurarPerfilesNvidia,
        [switch]$Juegos,
        [switch]$OptimizarJuegos,
        [switch]$Mantener,
        [ValidateSet('', 'Activar', 'Desactivar')][string]$MantenerJuegos = '',
        [ValidateSet('', 'Activar', 'Subir', 'Bloquear', 'Mantener', 'Estado', 'Comprobar', 'Ayuda')][string]$ProteccionAdultos = '',
        [ValidateSet('', 'Equilibrado', 'Estricto')][string]$NivelProteccion = '',
        [string[]]$BloquearWeb = @(),
        [int]$Fps,
        [string]$ModoMonitor,
        [ValidateSet('', 'Auto', 'Si', 'No')][string]$PantallaOled = '',
        [switch]$Lista,
        [switch]$Revisar,
        [switch]$RestaurarDiario,
        [switch]$Estado,
        [switch]$Conexion,
        [switch]$MiRed,
        [switch]$SinCarga,
        [ValidateSet('', 'Router', 'Repetidor', 'Mesh', 'Plc', 'Movil', 'NoSe')][string]$ConectadoPor = '',
        [switch]$Novedades,
        [switch]$Recomendado,
        [string]$Perfil,
        [string[]]$Aplicar = @(),
        [string[]]$QuitarApps = @(),
        [string]$Dns,
        [string[]]$Instalar = @(),
        [string[]]$Deshacer = @(),
        [switch]$DeshacerTodo,
        [switch]$Desinstalar,
        [string]$Exportar,
        [string]$Importar,
        [switch]$Simular,
        [switch]$Si,
        [switch]$AceptoRiesgos,
        [switch]$SinPuntoDeRestauracion,
        [switch]$Consola
    )
    # -File hands "a,b" over as a single string.
    # A relative path is the PowerShell folder's, not the process's: .NET file calls read the
    # process one, which Set-Location never changes (in an administrator window, System32).
    foreach ($n in 'Informe', 'Exportar', 'Importar') {
        $v = Get-Variable -Name $n -ValueOnly
        if ($v) { Set-Variable -Name $n -Value ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$v)) }
    }
    $split = { param($v) @($v | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $Aplicar = & $split $Aplicar
    $Deshacer = & $split $Deshacer
    $QuitarApps = & $split $QuitarApps
    $Instalar = & $split $Instalar
    $LimitarFps = & $split $LimitarFps
    $Juego = (& $split $Juego) -join ','
    $BloquearWeb = & $split $BloquearWeb
    if ($BloquearWeb.Count -gt 0 -and -not $ProteccionAdultos) { $ProteccionAdultos = 'Bloquear' }
    # Every order asked for, the changes first, which is how they are told about. -MedirJuego with
    # -CalibrarJuego is not one: it only says for how long to measure.
    $given = [ordered]@{
        Perfil = [bool]$Perfil; Recomendado = [bool]$Recomendado; Aplicar = ($Aplicar.Count -gt 0); Deshacer = ($Deshacer.Count -gt 0)
        DeshacerTodo = [bool]$DeshacerTodo; QuitarApps = ($QuitarApps.Count -gt 0); Dns = [bool]$Dns; Importar = [bool]$Importar
        RestaurarDiario = [bool]$RestaurarDiario; RestaurarPerfilesNvidia = [bool]$RestaurarPerfilesNvidia; Lista = [bool]$Lista; Revisar = [bool]$Revisar
        Estado = [bool]$Estado; Informe = [bool]$Informe; Diagnostico = [bool]$Diagnostico; PantallaOled = [bool]$PantallaOled; ModoMonitor = [bool]$ModoMonitor
        ProteccionAdultos = [bool]$ProteccionAdultos; Mantener = [bool]$Mantener; MantenerJuegos = [bool]$MantenerJuegos; Juegos = [bool]$Juegos
        OptimizarJuegos = [bool]$OptimizarJuegos; MotorPacer = [bool]$MotorPacer; ModoPrudente = [bool]$ModoPrudente; CalibrarJuego = [bool]$CalibrarJuego
        LimitarFps = ($LimitarFps.Count -gt 0); MedirJuego = ([bool]$MedirJuego -and -not $CalibrarJuego); OlvidarAjuste = [bool]$OlvidarAjuste; ApuntarAjuste = [bool]$ApuntarAjuste
        Medir = [bool]$Medir; NuevaMedida = [bool]$NuevaMedida; Exportar = [bool]$Exportar; Equipo = [bool]$Equipo; Instalar = ($Instalar.Count -gt 0)
        Conexion = [bool]$Conexion; MiRed = [bool]$MiRed; Novedades = [bool]$Novedades; Desinstalar = [bool]$Desinstalar
    }
    $asked = @($given.Keys | Where-Object { $given[$_] })
    $cli = $asked.Count -gt 0
    $problem = Test-JuicerCliArguments -Asked $asked -Given @($PSBoundParameters.Keys) -Simulate:$Simular
    if (-not $problem -and $BloquearWeb.Count -gt 0 -and $ProteccionAdultos -in 'Mantener', 'Estado', 'Comprobar', 'Ayuda') {
        $problem = "-BloquearWeb no va junto a -ProteccionAdultos ${ProteccionAdultos}: ejecútalos por separado, uno detrás de otro."
    }
    if (-not $problem -and $Prioridad -and $LimitarFps.Count -eq 0 -and -not $CalibrarJuego) { $problem = '-Prioridad va con -LimitarFps o -CalibrarJuego.' }
    # Beside another order they would be ignored without a word; alone, this says better what they go with.
    if (-not $MiRed -and ($SinCarga -or $ConectadoPor)) { $problem = "-$(if ($SinCarga) { 'SinCarga' } else { 'ConectadoPor' }) va con -MiRed." }
    if ($problem) { Write-Host "  $problem" -ForegroundColor Yellow; return 2 }
    # Ranges checked once, before any action uses them: -OptimizarJuegos -Fps 14 would cap every game at 14.
    if ($Fps -and ($Fps -lt 20 -or $Fps -gt 1000)) { Write-Host '  -Fps va de 20 a 1000.' -ForegroundColor Yellow; return 2 }
    if ($MedirJuego -and ($MedirJuego -lt 10 -or $MedirJuego -gt 600)) { Write-Host '  -MedirJuego va de 10 a 600 segundos.' -ForegroundColor Yellow; return 2 }
    # The data folder before anything reads or writes in it: it throws, and says why, when somebody else
    # made it and it could not be set aside. The protection goes on without it: it is never skipped.
    if (-not $ProteccionAdultos) {
        try {
            [void](Get-JuicerHome)
        } catch {
            if (-not $cli -and -not $Consola -and (Test-JuicerNoConsole)) { return (Resolve-JuicerWindowFailure) }
            Write-JuicerWrapped "$_" 2 'Red'
            return 1
        }
    }
    # The protected copy the sign-in task runs follows this version. The window does it itself, behind,
    # as soon as it is on screen (CopyUpdate), and here below if it could not open.
    if ((Test-JuicerWindows) -and ($cli -or $Consola) -and -not $Mantener -and -not $ProteccionAdultos -and -not $Simular -and -not $Desinstalar) { Update-JuicerCopy }
    if (-not $cli) {
        $script:Screen = $true
        $script:Interactive = $true
        if (-not $Consola) {
            try {
                Show-JuicerGui
                return 0
            } catch {
                Write-JuicerLog "La ventana no pudo abrirse: $_"
                # In the process nobody sees the console of, the text menu would wait for ever: whoever is
                # waiting for this window opens it with its own console, or the menu opens in a new one.
                if (Test-JuicerNoConsole) { return (Resolve-JuicerWindowFailure) }
                if (Test-JuicerWindows) { Update-JuicerCopy }
                Write-Host "  No se pudo abrir la ventana ($_). Sigo en modo consola." -ForegroundColor Yellow
                Start-Sleep -Seconds 2
            }
        }
        Show-JuicerMainMenu
        return 0
    }
    $script:Screen = $false
    $script:Interactive = -not $Si
    $script:InputClosed = $false
    # Said once, and not to a task that nobody is looking at.
    if (-not $Mantener -and -not $ProteccionAdultos) {
        $aside = Get-JuicerHomeNotice
        if ($aside) { Write-JuicerWrapped $aside 2 'Yellow'; Write-Host '' }
    }
    if ($Novedades) { Show-JuicerNews; return 0 }
    if ($Conexion) { return (Show-JuicerConnection -Simulate:$Simular) }
    if ($MiRed) { return (Invoke-JuicerHomeNetCli -NoLoad:$SinCarga -Setup $ConectadoPor -Simulate:$Simular) }
    if ($Desinstalar) { return (Invoke-JuicerConsoleUninstall -Simulate:$Simular).Code }
    # Before anything reads the journal: a corrupt one is what this is for.
    if ($RestaurarDiario) {
        if (Invoke-JuicerJournalRestore) { return 0 }
        if ($script:InputClosed) { Write-JuicerNobodyThere; return 2 }
        return 1
    }
    if ($RestaurarPerfilesNvidia) { return (Invoke-JuicerNvRestoreCli) }
    if ($Lista) { Show-JuicerList; return 0 }
    if ($Revisar) { return (Invoke-JuicerDriftCli -Apply:$Si -Simulate:$Simular -AcceptRisk:$AceptoRiesgos -NoRestorePoint:$SinPuntoDeRestauracion) }
    if ($Estado) { Show-JuicerReady; return 0 }
    if ($Informe) {
        Save-JuicerConsoleReport @(Get-JuicerAudit) $Informe
        return 0
    }
    if ($Diagnostico) { Show-JuicerAudit; return 0 }
    $monitor = $null
    # The order that uses what the next three set, if there is one: without it, each of them ends here.
    $pace = $LimitarFps.Count -gt 0 -or $CalibrarJuego -or $OptimizarJuegos
    if ($PantallaOled) {
        try { $monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
        if (-not $monitor) { Write-Host '  No se pudo leer el monitor para guardar si es OLED.' -ForegroundColor Yellow; return 1 }
        $now = Set-JuicerMonitorOled $monitor $(switch ($PantallaOled) { 'Si' { $true } 'No' { $false } default { $null } })
        Write-Host ('  ' + (Format-JuicerMonitor $monitor) + ': ' + $(if ($now) { 'OLED' } else { 'no OLED' }) + $(if ($PantallaOled -eq 'Auto') { ' (según su nombre)' } else { ' (lo dices tú)' }))
        if (-not $ModoMonitor -and -not $MotorPacer -and -not $pace) { return 0 }
    }
    if ($ModoMonitor) {
        $mode = @((Get-JuicerMonitorModes).Keys | Where-Object { $_ -eq $ModoMonitor })
        if ($mode.Count -eq 0) { Write-Host ('  -ModoMonitor admite: ' + (@((Get-JuicerMonitorModes).Keys) -join ', ') + '.') -ForegroundColor Yellow; return 2 }
        $ModoMonitor = $mode[0]
        try { $monitor = Get-JuicerPrimaryMonitor } catch { Write-JuicerLog "Sin monitor: $_" }
        if ($monitor) {
            [void](Set-JuicerMonitorMode $monitor $ModoMonitor)
            Write-Host ('  ' + (Format-JuicerMonitor $monitor))
        } elseif ($LimitarFps.Count -eq 0) {
            Write-Host '  No se pudo leer el monitor para guardar cómo lo usas.' -ForegroundColor Yellow
            return 1
        }
        if (-not $MotorPacer -and -not $pace) { return 0 }
    }
    if ($ProteccionAdultos) {
        $code = Invoke-JuicerShieldCli $ProteccionAdultos -Yes:$Si -Level $NivelProteccion -Sites $BloquearWeb
        # Activating (or going up) and blocking a site in the same order: the two of them, also when the check
        # after activating found something wrong. Not when nobody was there to answer the first.
        if ($code -ne 2 -and $BloquearWeb.Count -gt 0 -and $ProteccionAdultos -in 'Activar', 'Subir' -and (Test-JuicerShield)) {
            $code = [Math]::Max([int]$code, [int](Invoke-JuicerShieldCli 'Bloquear' -Yes:$Si -Sites $BloquearWeb))
        }
        return $code
    }
    if ($Mantener) { return (Get-JuicerExitCode @(Invoke-JuicerUpkeep)) }
    if ($MantenerJuegos) { Set-JuicerConsoleUpkeep ($MantenerJuegos -eq 'Activar'); return 0 }
    if ($Juegos) { Write-JuicerGameList @(Get-JuicerGameStatus @(Get-JuicerGames)); return 0 }
    if ($MotorPacer) {
        try {
            $results = @(Set-JuicerPacerEngine $MotorPacer $monitor)
        } catch {
            Write-Host "  $_" -ForegroundColor Yellow
            return 1
        }
        Write-Host "  Motor del frame pacer: $(Format-JuicerFpsBackend (Get-JuicerFpsBackend))."
        if ($results.Count -gt 0) { Show-JuicerResults $results }
        # A game that could not be moved may be left with no pacer at all: that is a failure,
        # and nothing else runs on top of it.
        if ((Get-JuicerExitCode $results) -ne 0) {
            if ($pace) { Write-Host '  No sigo con el resto: arregla primero lo que ha fallado.' -ForegroundColor Yellow }
            return 1
        }
        if (-not $pace) { return 0 }
    }
    if ($OptimizarJuegos) {
        $results = @(Invoke-JuicerGameSetup @(Get-JuicerGameStatus @(Get-JuicerGames)) 'Recomendado' $Fps)
        Show-JuicerResults $results
        return (Get-JuicerExitCode $results)
    }
    if ($ModoPrudente) {
        # Per game, like -Prioridad: -Juego names them (several with commas).
        $games = @($Juego -split ',' | Where-Object { $_ })
        if ($games.Count -eq 0) { Write-Host '  -ModoPrudente va con -Juego (el .exe del juego, por ejemplo cs2.exe).' -ForegroundColor Yellow; return 2 }
        $results = @(foreach ($exe in $games) { Set-JuicerPacerMinimal $exe ($ModoPrudente -eq 'Activar') $monitor })
        Write-Host "  Modo prudente $(if ($ModoPrudente -eq 'Activar') { 'activado' } else { 'desactivado' }) ($($games -join ', '))."
        if ($results.Count -gt 0) { Show-JuicerResults $results }
        return (Get-JuicerExitCode $results)
    }
    if ($Prioridad) {
        $targets = @($LimitarFps) + @(if ($CalibrarJuego) { $CalibrarJuego })
        foreach ($exe in $targets) { [void](Set-JuicerPacerPriority $exe $Prioridad $monitor) }
        Write-Host "  Prioridad del frame pacer: $Prioridad ($($targets -join ', '))."
    }
    if ($CalibrarJuego) {
        try {
            $fgWarn = Get-JuicerFrameGenMeasureWarning (ConvertTo-JuicerExeName $CalibrarJuego)
            if ($fgWarn) { Write-JuicerWrapped $fgWarn 2 'Yellow'; Write-Host '' }
            Write-JuicerShaderNote (ConvertTo-JuicerExeName $CalibrarJuego)
            Write-JuicerWrapped "$script:CalibrateAdvice $script:CliStartAdvice" 2 'Gray'
            $f = @(Invoke-JuicerPacerCalibration -Exe $CalibrarJuego -Seconds $(if ($MedirJuego) { $MedirJuego } else { 60 }) -OnStatus ${function:Write-JuicerStatusLine} -Monitor $monitor -NoFrameGenWarning)
            Write-Host ''
            Write-JuicerFindings $f
            # It proposes; it changes the rate only with -Si, or when it is accepted (a closed input is a no).
            $proposal = Get-JuicerCalibrationProposal $f
            if ($proposal) {
                $own = Get-JuicerOwnRate $proposal.Exe
                $kept = $own -ne 0 -and -not $script:Interactive
                Write-JuicerWrapped (Get-JuicerOwnRateText $proposal $own -Cli -Kept:$kept) 2 'Yellow'
                # -Si is not a yes to losing the rate they chose. Nothing has failed then, unless it could not be read.
                if ($kept) { return $(if ($own -lt 0) { 1 } else { 0 }) }
                if (Confirm-JuicerAction ('¿Aplicar {0} → {1} FPS a {2}?' -f $proposal.Old, $proposal.New, $proposal.Exe)) {
                    $applied = @(Save-JuicerPacerCalibration $proposal $monitor)
                    Write-JuicerFindings $applied
                    return (Get-JuicerExitCode $applied)
                }
                Write-Host '  No se ha cambiado nada.'
                if ($script:InputClosed) {
                    # -Si would not do it either with a rate of theirs: it is not what to add.
                    if ($own -eq 0) { Write-JuicerNobodyThere } else { Write-JuicerWrapped (Get-JuicerOwnRateText $proposal $own -Cli -Kept) 2 'Yellow' }
                    return 2
                }
            }
            return 0
        } catch {
            Write-Host "  No se pudo calibrar: $_" -ForegroundColor Yellow
            return 1
        }
    }
    if ($LimitarFps.Count -gt 0) {
        # A rate given by hand is kept when the rates are recalculated. Asked for by name: the one way to put
        # RivaTuner's in a game with an anti-cheat.
        $results = @(foreach ($exe in $LimitarFps) { if ($Fps) { Set-JuicerPacerFps $exe $Fps $monitor $ModoMonitor -AllowAntiCheat } else { Add-JuicerFpsLimit $exe 0 $monitor $ModoMonitor -AllowAntiCheat } })
        Show-JuicerResults $results
        # What was put in each game, in plain words.
        foreach ($exe in $LimitarFps) {
            $applied = Format-JuicerPacerApplied $exe -Console
            if ($applied) { Write-Host ''; Write-JuicerWrapped $applied 2 'Gray' }
        }
        return (Get-JuicerExitCode $results)
    }
    if ($MedirJuego) {
        try {
            $fgWarn = if ($Juego) { Get-JuicerFrameGenMeasureWarning (ConvertTo-JuicerExeName $Juego) } else { $null }
            if ($fgWarn) { Write-JuicerWrapped $fgWarn 2 'Yellow'; Write-Host '' }
            if ($Juego) { Write-JuicerShaderNote (ConvertTo-JuicerExeName $Juego) }
            $f = @(Invoke-JuicerFrameCapture -Seconds $MedirJuego -Delay 10 -Process $Juego -OnStatus ${function:Write-JuicerStatusLine} -NoFrameGenWarning)
            Write-Host ''
            Write-JuicerFindings $f
            return 0
        } catch {
            Write-Host "  No se pudo medir: $_" -ForegroundColor Yellow
            return 1
        }
    }
    if ($OlvidarAjuste) { Remove-JuicerTuneRecord; Unregister-JuicerTuneWatch; Write-Host '  Ajuste fino olvidado.'; return 0 }
    if ($ApuntarAjuste) {
        if (-not $AjusteCpu -and -not $AjusteGpu) { Write-Host '  Indica -AjusteCpu, -AjusteGpu o los dos.' -ForegroundColor Yellow; return 2 }
        [void](Save-JuicerTuneRecord -Cpu $AjusteCpu -Gpu $AjusteGpu -GpuTool $HerramientaGpu)
        Register-JuicerTuneWatch
        Write-JuicerFindings @(Get-JuicerTuneCheck)
        return 0
    }
    if ($Medir -or $NuevaMedida) { Write-JuicerFindings (Invoke-JuicerMeasure -Reset:$NuevaMedida); return 0 }
    if ($Exportar) {
        Write-JuicerExported (Export-JuicerConfig $Exportar) $Exportar
        return 0
    }
    $imported = $null
    if ($Importar) {
        try { $imported = Read-JuicerConsoleImport $Importar } catch { Write-Host "  $_" -ForegroundColor Red; return 2 }
    }
    if ($Equipo) { Show-JuicerEquipo; return 0 }
    if ($Instalar.Count -gt 0) {
        foreach ($id in $Instalar) { if (-not (Test-JuicerWingetId $id)) { Write-Host "  Identificador de winget no válido: $id. $(Format-JuicerNameHint $id @(Get-JuicerWingetApps))" -ForegroundColor Red; return 2 } }
        try { Start-JuicerWinget 'install' $Instalar } catch { Write-Host "  $_" -ForegroundColor Red; return 1 }
        Write-Host '  winget sigue en su propia ventana.'
        return 0
    }

    $results = @()
    $undone = $false
    if ($DeshacerTodo -or $Deshacer.Count -gt 0) {
        # Assigned as it comes: the journal is returned as one list, and @() would wrap it.
        $journal = Read-JuicerJournal
        if ($DeshacerTodo -and $journal.Count -eq 0) { Write-Host '  No hay cambios de Win Juicer que deshacer.' }
        $picked = @()
        foreach ($id in $Deshacer) {
            $e = Get-JuicerJournalEntry $journal $id
            if ($e) { $picked += $e } elseif ($Simular) { Write-Host "  ${id}: no hay cambios de Win Juicer guardados para este ajuste." }
        }
        $going = @(if ($DeshacerTodo) { $journal } else { $picked })
        if ($Simular) {
            # Only say what would go back; the journal and the machine stay as they are.
            if ($going.Count -gt 0) { Write-JuicerWrapped (Format-JuicerUndoAllConfirm $going -NoQuestion) 2 'Gray'; Write-JuicerUndoCut $going }
        } else {
            $go = $true
            # One change named by its id says it all; everything, or several, is listed and asked first.
            if ($script:Interactive -and $going.Count -gt $(if ($DeshacerTodo) { 0 } else { 1 })) {
                Write-Host ''
                Write-JuicerWrapped (Format-JuicerUndoAllConfirm $going -NoQuestion -ActiveTasks @(if ($DeshacerTodo) { Get-JuicerActiveTasks })) 2 'Gray'
                Write-JuicerUndoCut $going
                $go = Confirm-JuicerAction (Get-JuicerUndoQuestion $going.Count)
            } elseif ($going.Count -eq 1 -and $going[0].Id -in $script:NetCutTweaks) {
                $go = Confirm-JuicerNetCut $going[0].Title -Undo
            }
            if (-not $go -and $script:InputClosed) { Write-JuicerNobodyThere; return 2 }
            if ($go) {
                if ($DeshacerTodo) { $results += @(Undo-JuicerAll); $undone = $true }
                foreach ($id in $Deshacer) { $results += Undo-JuicerEntry $id }
            } else {
                Write-Host '  No se ha deshecho nada.'
            }
        }
    }

    $against = @()
    $tweaks = New-Object System.Collections.ArrayList
    $add = { param($t) if (-not ($tweaks | Where-Object { $_.Id -eq $t.Id })) { [void]$tweaks.Add($t) } }
    if ($Perfil) {
        $lvl = @{ Seguro = 1; Rendimiento = 2; Extremo = 3 }[$Perfil]
        if (-not $lvl) { Write-Host "  Perfil desconocido: $Perfil. Usa Seguro, Rendimiento o Extremo." -ForegroundColor Red; return 2 }
        $set = @(Get-JuicerProfile $lvl)
        foreach ($t in $set) { & $add $t }
        # It is applied as asked; what does not suit this PC is said.
        $against = @(Get-JuicerAdvisedAgainst $set (Get-JuicerConsoleAdvice))
    }
    if ($Recomendado) {
        foreach ($t in (Get-JuicerRecommendedTweaks (Get-JuicerHardwareProfile))) { & $add $t }
    }
    foreach ($id in $Aplicar) {
        $t = Find-JuicerTweak $id
        if (-not $t) { Write-Host "  No existe el ajuste «$id». Usa -Lista para ver los nombres." -ForegroundColor Red; return 2 }
        & $add $t
    }
    foreach ($name in $QuitarApps) {
        $t = Resolve-JuicerAppTweak $name
        if (-not $t) {
            $known = @(foreach ($a in (Get-JuicerDebloatApps)) { @{ Id = $a.Name; Name = $a.Title } }) + @(foreach ($a in (Get-JuicerCatalog | Where-Object { $_.Category -eq 'Apps' })) { @{ Id = $a.Id; Name = $a.Title } })
            Write-Host "  No sé quitar «$name». $(Format-JuicerNameHint $name $known)" -ForegroundColor Red
            return 2
        }
        & $add $t
    }
    if ($imported) { foreach ($t in @(Get-JuicerConfigTweaks $imported)) { & $add $t } }
    if ($Dns) {
        if (-not (Get-JuicerDnsProviders).Contains($Dns)) {
            Write-Host "  DNS desconocido: $Dns. Usa: $(@((Get-JuicerDnsProviders).Keys) -join ', ')." -ForegroundColor Red
            return 2
        }
        & $add (New-JuicerDnsTweak $Dns)
    }
    $unanswered = $false
    $unread = $false
    if ($tweaks.Count -gt 0 -or $imported) {
        $done = Invoke-JuicerChangeSet -Tweaks $tweaks.ToArray() -Config $imported -Against $against -Simulate:$Simular -AcceptRisk:$AceptoRiesgos -NoRestorePoint:$SinPuntoDeRestauracion
        # A no does not end it here: what was undone above still has to be told.
        $results += @($done.Results)
        $unread = $done.Unread
        # The question for all of it, or the one of a single tweak (Extremo, WSL…), that nobody answered.
        $unanswered = $script:InputClosed
    }
    if ($results.Count -gt 0) { Show-JuicerResults $results }
    if ($undone) {
        # Only its own question counts here, not the one about restarting the Explorer, which changes nothing.
        $script:InputClosed = $false
        Invoke-JuicerTasksOff
        if ($script:InputClosed) { $unanswered = $true }
    }
    if ($unanswered) { Write-JuicerNobodyThere; return 2 }
    if ($unread) { return 1 }
    Get-JuicerExitCode $results
}

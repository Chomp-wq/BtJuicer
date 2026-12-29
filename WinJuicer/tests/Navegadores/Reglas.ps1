# What a browser says of its rules, for Test-Brave.ps1 and Test-Navegadores.ps1: from the text of its own page
# (brave://policy, chrome://policy, edge://policy).

# Each rule, listed by the browser and taken: «Status OK».
function Get-RuleFault([string]$Policy, [string[]]$Names) {
    foreach ($p in $Names) {
        if ($Policy -notmatch "\b$p\b") { "Brave no muestra la regla $p."; continue }
        if ($Policy -notmatch "\b$p\b.{0,200}?Status OK") { "Brave no acepta la regla $p." }
    }
}

# What the page says of each rule: the text from its name to the next one. Less strict than the one above, for
# pages laid out in another way: Bad, only for a rule the browser itself lists as unknown or wrong; Look, for a
# person to look at. Names whose status is known to be odd go in Odd, and only to be looked at.
function Get-RuleReport([string]$Policy, [string[]]$Names, [string[]]$Odd = @()) {
    $at = @(foreach ($p in $Names) { $m = [regex]::Match($Policy, "\b$p\b"); if ($m.Success) { @{ Name = $p; At = $m.Index } } })
    $at = @($at | Sort-Object { $_.At })
    $out = @{ Bad = @(); Look = @(); Fine = @() }
    foreach ($p in $Names) { if (@($at | Where-Object { $_.Name -eq $p }).Count -eq 0) { $out.Look += "no enseña la regla $p" } }
    for ($i = 0; $i -lt $at.Count; $i++) {
        $end = if ($i + 1 -lt $at.Count) { $at[$i + 1].At } else { $Policy.Length }
        $text = $Policy.Substring($at[$i].At, [Math]::Min(600, $end - $at[$i].At))
        $name = $at[$i].Name
        # Edge only says it in the column of the status: «Platform Device Mandatory Error».
        $wrong = $text -match '(?i)unknown policy|mandatory error|status:?\s+error|\berror,|\berror\b\s*(show|$)'
        if ($wrong -and $Odd -notcontains $name) { $out.Bad += "no acepta la regla ${name}: $text" }
        elseif ($wrong -or $text -match '(?i)deprecated') { $out.Look += "avisa de la regla ${name}: $text" }
        elseif ($text -notmatch '\bOK\b') { $out.Look += "no dice si acepta la regla ${name}: $text" }
        else { $out.Fine += $name }
    }
    $out
}

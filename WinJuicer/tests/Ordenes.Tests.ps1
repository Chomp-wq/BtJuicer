# A text without its quotes is an order for PowerShell: «else { al estroboscopio }» looks for a program called
# «al», and only fails the day somebody gets there. The analyzer does not see it; this does.

BeforeAll {
    $script:Root = Split-Path -Parent $PSScriptRoot

    # The programs called by their name alone, without a dash, and what for.
    $script:Programs = @{
        'dism.exe' = 'Mantenimiento: limpia y repara los componentes de Windows enseñando su avance'
        'sfc.exe'  = 'Mantenimiento: comprueba los archivos de Windows enseñando su avance'
    }

    # Every order of a source written as a bare word that is neither «Verbo-Nombre», nor one of its
    # functions, nor a program of the list. Aliases count as well: the analyzer does not let them in.
    function Find-LooseWord {
        param([System.Management.Automation.Language.Ast]$Ast, [string]$File, [string[]]$Functions = @())
        $isOrder = { param($Node) $Node -is [System.Management.Automation.Language.CommandAst] }
        foreach ($order in $Ast.FindAll($isOrder, $true)) {
            $first = $order.CommandElements[0]
            if ($first -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or [string]$first.StringConstantType -ne 'BareWord') { continue }
            $word = [string]$order.GetCommandName()
            if ($word -match '^[A-Za-z]+-\w+$' -or $Functions -contains $word -or $Programs.ContainsKey($word)) { continue }
            "${File}:$($order.Extent.StartLineNumber): $($order.Extent.Text)"
        }
    }
}

Describe 'Ninguna palabra suelta donde iba un texto' {
    It 'reconoce un texto sin comillas, también dentro de otro texto' {
        $bad = @'
$a = "Cómo sacarle partido $(if ($x) { 'a tu monitor' } else { al estroboscopio })"
$b = $(if ($x) { ninguno })
Set-Content -Path x -Value (sin comillas)
'@
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($bad, [ref]$null, [ref]$null)
        $found = @(Find-LooseWord $ast 'x.ps1')
        $found.Count | Should -Be 3
        $found[0] | Should -Be 'x.ps1:1: al estroboscopio'
        $found[1] | Should -Be 'x.ps1:2: ninguno'
        $found[2] | Should -Be 'x.ps1:3: sin comillas'
    }

    It 'y deja pasar lo que está bien' {
        $good = @'
function Bien { 'sí' }
$t = @{ Nombre = 'al'; Otro = "x $(Get-Date)" }
Bien
& $t.Nombre
& 'C:\x y\z.exe' /algo
& dism.exe /Online
if ($t) { return } else { 'al estroboscopio' }
'@
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($good, [ref]$null, [ref]$null)
        @(Find-LooseWord $ast 'x.ps1' @('Bien')) | Should -BeNullOrEmpty
    }

    It 'en todo el código de Win Juicer' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $Root 'src') -Filter '*.ps1' | Sort-Object Name) + @(Get-Item -LiteralPath (Join-Path $Root 'WinJuicer.ps1'), (Join-Path $Root 'WinJuicer.psm1'))
        $files.Count | Should -BeGreaterThan 20
        $trees = [ordered]@{}
        foreach ($f in $files) { $trees[$f.Name] = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null) }
        $isFunction = { param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] }
        $names = @(foreach ($tree in $trees.Values) { $tree.FindAll($isFunction, $true) | ForEach-Object { $_.Name } })
        $loose = @(foreach ($name in $trees.Keys) { Find-LooseWord $trees[$name] $name $names })
        $loose -join "`n" | Should -BeNullOrEmpty -Because 'cada una es un texto al que le faltan las comillas'
    }
}

# Win Juicer: one module, split by concern. The entry point is WinJuicer.ps1.

# The folder Win Juicer runs from; version.txt, in releases only, is here.
$script:ModuleRoot = $PSScriptRoot

foreach ($file in 'Backend', 'Engine', 'Catalog', 'Native', 'Audio', 'Hardware', 'Audit', 'Tuning', 'Advisor', 'Startup', 'Games', 'Library', 'Covers', 'GameTips', 'Frames', 'Monitor', 'Limiter', 'FineTune', 'Upkeep', 'Safety', 'Shield',
    'Debloat', 'Network', 'NetTool', 'HomeNet', 'Apps', 'Config', 'Laptop', 'Measure', 'Version', 'Maintenance', 'Uninstall', 'Console', 'Gui') {
    $path = Join-Path (Join-Path $PSScriptRoot 'src') "$file.ps1"
    if (Test-Path -LiteralPath $path) { . $path }
}

# Running as administrator from a release: modules only from folders that need administrator to write.
if (Test-JuicerLockedDown) {
    $safeModulePath = Get-JuicerSafeModulePath
    if ($safeModulePath) { $env:PSModulePath = $safeModulePath }
}

Export-ModuleMember -Function *-Juicer*

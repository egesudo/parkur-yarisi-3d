# Runs the headless tests.  Usage:  powershell -ExecutionPolicy Bypass -File run_tests.ps1 [-Race]
#   default : physics unit tests (runner controller) + lane racing tests (stadium) + obstacle physics + security (settings file, model paths) + player hurdle assist
#   -Race   : also an end-to-end race with 8 AI runners (all must finish) and the hurdling
#             lead-leg check (>= 70 % of clearances led by each athlete's stronger leg)
param([switch]$Race)
$godot = (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\GodotEngine.GodotEngine*" -Recurse -Filter "Godot_v*_console.exe" | Select-Object -First 1).FullName
if (-not $godot) { Write-Error "Godot console executable not found"; exit 1 }
& $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/physics_tests.gd
$code = $LASTEXITCODE
& $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/lane_test.gd
if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
& $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/audio_check.gd
if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
& $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/obstacle_tests.gd
if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
& $godot --headless --path $PSScriptRoot -s res://tests/security_tests.gd
if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
& $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/hurdle_assist_test.gd
if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
if ($Race) {
  & $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/race_test.gd
  if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
  & $godot --headless --path $PSScriptRoot --fixed-fps 120 -s res://tests/hurdle_lead_test.gd
  if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE }
}
exit $code

param([string]$Configuration = "Debug")

function Invoke-Build {
    $files = Get-ChildItem -Path . -Filter *.cs
    foreach ($f in $files) {
        Write-Host "Building $($f.Name)"
    }
}

if ($Configuration -eq "Release") { Invoke-Build }

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# Double-click callers need one short, actionable error instead of a PowerShell
# stack trace. The launcher preserves the nonzero exit code and pauses.
trap {
    Write-Host ""
    Write-Host "Vegas Dream setup failed: $($_.Exception.Message)" -ForegroundColor Red
    if ($_.Exception.GetBaseException() -is [UnauthorizedAccessException]) {
        Write-Host 'Extract the ZIP to a folder you can write to, such as a folder in Documents, and reopen Play Vegas Dream.cmd.'
    }
    exit 1
}
# A launcher started from PowerShell 7 can pass its module path to Windows PowerShell 5.
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Utility') -ErrorAction Stop
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Archive') -ErrorAction Stop
# Windows PowerShell 5.1 otherwise updates its progress bar on every network read.
$ProgressPreference = 'SilentlyContinue'

$toolsRoot = Join-Path $PSScriptRoot '.tools'
$runtimeDirectory = Join-Path $toolsRoot 'reader-runtime'
$mesenDirectory = Join-Path $toolsRoot 'mesen-ce'
$legacyDirectory = Join-Path $toolsRoot 'mesen'
$mesenPath = Join-Path $mesenDirectory 'Mesen.exe'
$settingsPath = Join-Path $mesenDirectory 'settings.json'
$archiveUrl = 'https://github.com/nesdev-org/MesenCE/releases/download/2.2.1/Mesen_2.2.1_Windows.zip'
$archiveHash = 'c19e10b3b3865eb0e86e4d01bf09a5027a4452081c04b5bd5b6cbbf76e346fd6'
$exeHash = '8ef403d6b9af32075416193914d7993ce8480b347fe1f20a0cfd9815374933e7'

function Install-MesenCE {
    if (Test-Path -LiteralPath $mesenPath -PathType Leaf) {
        if ((Get-FileHash -LiteralPath $mesenPath -Algorithm SHA256).Hash -ne $exeHash) {
            throw "Unexpected MesenCE executable in $mesenDirectory. Move it aside before running setup."
        }
        return
    }

    Write-Host 'Downloading Mesen Community Edition 2.2.1 ...'
    $stage = New-Item -ItemType Directory -Path (Join-Path $mesenDirectory ([guid]::NewGuid().ToString('N')))
    try {
        $archive = Join-Path $stage.FullName 'Mesen.zip'
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $archiveUrl -OutFile $archive
        } catch [Net.WebException] {
            throw "Could not download MesenCE. Check your internet connection and reopen Play Vegas Dream.cmd. $($_.Exception.Message)"
        }
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $archiveHash) {
            throw 'MesenCE 2.2.1 archive failed SHA-256 verification. Run setup again to retry.'
        }
        $extracted = Join-Path $stage.FullName 'release'
        Expand-Archive -LiteralPath $archive -DestinationPath $extracted
        $binary = Join-Path $extracted 'Mesen.exe'
        if ((Get-FileHash -LiteralPath $binary -Algorithm SHA256).Hash -ne $exeHash) {
            throw 'MesenCE executable failed SHA-256 verification.'
        }
        [IO.File]::Move($binary, $mesenPath)
    } finally {
        if ($stage.Parent.FullName -eq [IO.Path]::GetFullPath($mesenDirectory)) {
            Remove-Item -LiteralPath $stage.FullName -Recurse -Force
        }
    }
}

function Copy-MissingProfileFiles([string]$Source, [string]$Destination) {
    $folder = Get-Item -LiteralPath $Source -Force
    if ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
    [IO.Directory]::CreateDirectory($Destination) | Out-Null
    foreach ($entry in Get-ChildItem -LiteralPath $Source -Force) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $target = Join-Path $Destination $entry.Name
        if ($entry.PSIsContainer) {
            Copy-MissingProfileFiles $entry.FullName $target
        } elseif (-not (Test-Path -LiteralPath $target)) {
            $temporary = Join-Path $Destination ([guid]::NewGuid().ToString('N') + '.tmp')
            try {
                [IO.File]::Copy($entry.FullName, $temporary)
                [IO.File]::Move($temporary, $target)
            } finally {
                [IO.File]::Delete($temporary)
            }
        }
    }
}

function Initialize-Profile {
    # MesenCE chooses portable mode when settings.json is beside the executable.
    $sourceSettings = $settingsPath
    $legacySettings = Join-Path $legacyDirectory 'settings.json'
    $newProfile = -not (Test-Path -LiteralPath $settingsPath -PathType Leaf)
    if ($newProfile) { $sourceSettings = $legacySettings }
    if (Test-Path -LiteralPath $sourceSettings -PathType Leaf) {
        $repair = "Close Mesen, rename the settings file at $sourceSettings, then reopen Play Vegas Dream.cmd to create a fresh profile."
        $json = Get-Content -LiteralPath $sourceSettings -Raw -Encoding UTF8
        try { $settings = $json | ConvertFrom-Json } catch { throw "Invalid Mesen settings. $repair" }
        if ($settings -isnot [pscustomobject]) { throw "Invalid Mesen settings. $repair" }
        foreach ($section in 'Debug', 'Preferences') {
            if ($settings.PSObject.Properties[$section] -and $settings.$section -isnot [pscustomobject]) {
                throw "Invalid Mesen $section settings. $repair"
            }
        }
        if ($settings.PSObject.Properties['Debug'] -and $settings.Debug.PSObject.Properties['ScriptWindow'] -and
            $settings.Debug.ScriptWindow -isnot [pscustomobject]) { throw "Invalid Mesen script settings. $repair" }
    } else {
        $settings = [pscustomobject]@{}
    }

    if (-not $settings.PSObject.Properties['ConfigUpgrade'] -and -not $settings.PSObject.Properties['Nes']) {
        $settings | Add-Member -NotePropertyName ConfigUpgrade -NotePropertyValue 1
    }
    if (-not $settings.PSObject.Properties['Debug']) {
        $settings | Add-Member -NotePropertyName Debug -NotePropertyValue ([pscustomobject]@{})
    }
    if (-not $settings.Debug.PSObject.Properties['ScriptWindow']) {
        $settings.Debug | Add-Member -NotePropertyName ScriptWindow -NotePropertyValue ([pscustomobject]@{})
    }
    $settings.Debug.ScriptWindow | Add-Member -NotePropertyName AllowIoOsAccess -NotePropertyValue $true -Force
    $settings.Debug.ScriptWindow | Add-Member -NotePropertyName AutoStartScriptOnLoad -NotePropertyValue $true -Force

    if ($newProfile -and (Test-Path -LiteralPath $legacyDirectory -PathType Container)) {
        foreach ($name in 'Saves','SaveStates','GameConfig','Cheats','HdPacks') {
            $folder = Join-Path $legacyDirectory $name
            if (Test-Path -LiteralPath $folder -PathType Container) {
                Copy-MissingProfileFiles $folder (Join-Path $mesenDirectory $name)
            }
        }
    }

    $temporary = Join-Path $mesenDirectory ([guid]::NewGuid().ToString('N') + '.tmp')
    try {
        $settings | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $temporary -Encoding UTF8
        if ($newProfile) {
            [IO.File]::Move($temporary, $settingsPath)
        } else {
            # PowerShell converts a null string argument to an empty backup filename.
            [IO.File]::Replace($temporary, $settingsPath, [System.Management.Automation.Language.NullString]::Value)
        }
    } finally {
        [IO.File]::Delete($temporary)
    }
}

[IO.Directory]::CreateDirectory($mesenDirectory) | Out-Null
# Serialize setup for double-clicks on a fresh extraction.
try {
    $lock = [IO.File]::Open((Join-Path $toolsRoot 'setup.lock'), 'OpenOrCreate', 'Write', 'None')
} catch [IO.IOException] {
    if (($_.Exception.GetBaseException().HResult -band 0xffff) -in 32,33) {
        throw 'Another reader setup is in progress. Wait for it to finish and reopen the launcher.'
    }
    throw
}
try {
    Install-MesenCE
    & (Join-Path $PSScriptRoot 'tools\install-runtime.ps1') -Destination $runtimeDirectory
    Initialize-Profile
} finally {
    $lock.Dispose()
}
Write-Host "Setup complete. MesenCE and Prism are ready in $toolsRoot."

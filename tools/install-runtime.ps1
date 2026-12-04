[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Destination
)

$ErrorActionPreference = 'Stop'

$pythonVersion = '3.13.13'
$pythonArchive = 'python-3.13.13-embed-amd64.zip'
$pythonUrl = "https://www.python.org/ftp/python/$pythonVersion/$pythonArchive"
$pythonSha256 = '8766a8775746235e23cf5aee5027ab1060bb981d93110577adcf3508aa0cbd55'
$artifacts = @(
    @{ Name = $pythonArchive; Url = $pythonUrl; Sha256 = $pythonSha256 },
    @{ Name = 'prismatoid-0.18.2-cp310-abi3-win_amd64.whl'; Url = 'https://files.pythonhosted.org/packages/54/1c/df763c0b023d60d1f5e323aeb2df7d273dc635ac0c3d6642fe818a4ab088/prismatoid-0.18.2-cp310-abi3-win_amd64.whl'; Sha256 = 'ff9a69d3544d7c6d38ffc106ba1f307ec51ebb1fc712e5a44cd444cc0f1a96a3' },
    @{ Name = 'cffi-2.0.0-cp313-cp313-win_amd64.whl'; Url = 'https://files.pythonhosted.org/packages/37/18/6519e1ee6f5a1e579e04b9ddb6f1676c17368a7aba48299c3759bbc3c8b3/cffi-2.0.0-cp313-cp313-win_amd64.whl'; Sha256 = '19f705ada2530c1167abacb171925dd886168931e0a7b78f5bffcae5c6b5be75' },
    @{ Name = 'pycparser-2.22-py3-none-any.whl'; Url = 'https://files.pythonhosted.org/packages/13/a3/a812df4e2dd5696d1f351d58b8fe16a405b234ad2886a0dab9183fb78109/pycparser-2.22-py3-none-any.whl'; Sha256 = 'c3702b6d3dd8c7abc1afa565d7e63d53a1d0bd86cdc24edd75470f4de499cfcc' }
)

function Get-NormalizedPath([string] $Path) {
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        $full = $full.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    }
    return $full
}

function Remove-StagingDirectory([string] $StagePath, [string] $ExpectedParent) {
    $fullStage = Get-NormalizedPath $StagePath
    $fullParent = Get-NormalizedPath $ExpectedParent
    $requiredPrefix = $fullParent + [IO.Path]::DirectorySeparatorChar + '.vegas-reader-runtime-'
    if (-not $fullStage.StartsWith($requiredPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to clean staging path outside its verified parent: $fullStage"
    }
    if (Test-Path -LiteralPath $fullStage) {
        Remove-Item -LiteralPath $fullStage -Recurse -Force
    }
}

# The cffi wheel shipped by this installer requires standard x64 CPython 3.13.
$checkPython = @'
import sys, sysconfig
assert sys.implementation.name == 'cpython' and sys.version_info[:2] == (3, 13)
assert sysconfig.get_platform() == 'win-amd64' and not sysconfig.get_config_var('Py_GIL_DISABLED')
'@

function Find-InstalledPython {
    $candidates = @()
    $launcher = Get-Command py.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($launcher) {
        # List local installs. Asking the Windows Python manager to run a
        # particular version can start an installation on some machines.
        try {
            foreach ($line in (& $launcher.Source -0p 2>$null)) {
                if ($line -match '^\s*-\S+\s+\*?\s*((?:[A-Za-z]:\\|\\\\).+?\.exe)\s*$') {
                    $candidates += $Matches[1]
                }
            }
        } catch { Write-Verbose "Could not list Python installations: $_" }
    }
    $candidates += @(Get-Command python.exe,python3.exe -All -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Source)
    foreach ($candidate in $candidates | Select-Object -Unique) {
        # App Installer's placeholder can open the Microsoft Store.
        if ($candidate -match '\\Microsoft\\WindowsApps\\python(?:3)?\.exe$' -or
            -not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
        try {
            $base = & $candidate -I -c ($checkPython + [Environment]::NewLine + 'import venv; print(sys._base_executable)') 2>$null
            if ($LASTEXITCODE -eq 0 -and $base -and (Test-Path -LiteralPath $base -PathType Leaf)) { return $base }
        } catch { Write-Verbose "Could not use $candidate. $_" }
    }
}

function Test-Runtime([string] $Path) {
    $marker = Join-Path $Path 'runtime.json'
    if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { return $false }
    try {
        $info = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
        if ($info.prismatoid -ne '0.18.2') { return $false }
        if ($info.PSObject.Properties['kind'] -and $info.kind -eq 'venv') {
            $python = Join-Path $Path 'Scripts\python.exe'
            $check = 'assert sys.prefix != sys.base_prefix'
        } else {
            # Earlier playtests used the embedded layout and had no kind field.
            if ($info.python -ne $pythonVersion) { return $false }
            $python = Join-Path $Path 'python.exe'
            $check = 'assert sys.version_info[:3] == (3, 13, 13)'
        }
        $packages = @'
from importlib.metadata import version
import prism
assert version('prismatoid') == '0.18.2' and version('cffi') == '2.0.0' and version('pycparser') == '2.22'
prism.Context()
'@
        & $python -I -c ($checkPython, $check, $packages -join [Environment]::NewLine) *> $null
        return ($LASTEXITCODE -eq 0)
    } catch { return $false }
}

if ($Destination -notmatch '^(?:[A-Za-z]:\\|\\\\[^\\]+\\[^\\]+(?:\\|$))') {
    throw 'Destination must be an absolute path.'
}
$target = Get-NormalizedPath $Destination
$parent = Split-Path -Parent $target
if (-not $parent -or -not (Test-Path -LiteralPath $parent -PathType Container)) {
    throw "Runtime folder needs an existing parent directory: $target"
}
$replaceRuntime = Test-Path -LiteralPath $target
if ($replaceRuntime) {
    if (Test-Runtime $target) { Write-Output "Runtime ready: $target"; return }
    $marker = Join-Path $target 'runtime.json'
    $info = try { Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json } catch { $null }
    if (-not $info -or -not $info.PSObject.Properties['architecture'] -or $info.architecture -ne 'win_amd64' -or
        -not $info.PSObject.Properties['prismatoid'] -or $info.prismatoid -ne '0.18.2' -or
        ((Get-Item -LiteralPath $target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "The reader cannot use the existing folder at $target. Rename that folder, then open Play Vegas Dream.cmd again."
    }
}

$stage = Join-Path $parent (".vegas-reader-runtime-" + [guid]::NewGuid().ToString('N'))
$downloads = Join-Path $stage 'downloads'
New-Item -ItemType Directory -Path $downloads | Out-Null
try {
    $kind = 'embedded'
    $build = Join-Path $stage 'runtime'
    $basePython = Find-InstalledPython
    if ($basePython) {
        try {
            $venvBuild = Join-Path $stage 'venv'
            & $basePython -I -m venv --without-pip $venvBuild
            if ($LASTEXITCODE -ne 0) { throw 'Could not create the private Python environment.' }
            $venvPython = Join-Path $venvBuild 'Scripts\python.exe'
            $installedVersion = & $venvPython -I -c ($checkPython + [Environment]::NewLine + 'import platform; print(platform.python_version())')
            if ($LASTEXITCODE -ne 0) { throw 'The private interpreter could not start.' }
            $kind = 'venv'
            $build = $venvBuild
            Write-Host "Using installed Python $installedVersion. Speech packages will go in the game folder."
        } catch {
            Write-Host 'Could not use the installed Python. Downloading a private copy for the game.'
        }
    } else {
        Write-Host 'Downloading Python for the game.'
    }

    $wheels = @($artifacts | Where-Object { $_.Name.EndsWith('.whl') })
    $needed = if ($kind -eq 'venv') { $wheels } else { $artifacts }
    foreach ($artifact in $needed) {
        $file = Join-Path $downloads $artifact.Name
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            try {
                Invoke-WebRequest -Uri $artifact.Url -OutFile $file -UseBasicParsing
                if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $artifact.Sha256) {
                    throw "The downloaded file failed its SHA-256 check."
                }
                break
            } catch {
                Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
                if ($attempt -eq 3) { throw "Could not download or verify $($artifact.Name). Check your connection and run the launcher again. $($_.Exception.Message)" }
                Start-Sleep -Seconds $attempt
            }
        }
    }

    if ($kind -eq 'embedded') {
        Expand-Archive -LiteralPath (Join-Path $downloads $pythonArchive) -DestinationPath $build
        $pth = Join-Path $build 'python313._pth'
        $pthLines = @(Get-Content -LiteralPath $pth) + 'Lib\site-packages'
        Set-Content -LiteralPath $pth -Value $pthLines -Encoding Ascii
        $installedVersion = $pythonVersion
    }

    $site = Join-Path $build 'Lib\site-packages'
    [IO.Directory]::CreateDirectory($site) | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    foreach ($wheel in $wheels) {
        [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $downloads $wheel.Name), $site)
    }

    @{ kind = $kind; python = $installedVersion; prismatoid = '0.18.2'; architecture = 'win_amd64'; artifacts = $needed } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $build 'runtime.json') -Encoding UTF8
    if (-not (Test-Runtime $build)) { throw 'The installed speech packages failed their startup check.' }

    $backup = $null
    if ($replaceRuntime) {
        if (Test-Runtime $target) { Write-Output "Runtime ready: $target"; return }
        $backup = "$target-backup-" + [guid]::NewGuid().ToString('N')
        [IO.Directory]::Move($target, $backup)
        Write-Host "The previous reader runtime was kept in $backup."
    }
    try {
        [IO.Directory]::Move($build, $target)
    } catch {
        if (-not (Test-Runtime $target)) {
            if ($backup -and -not (Test-Path -LiteralPath $target)) { [IO.Directory]::Move($backup, $target) }
            throw
        }
    }
    if (-not (Test-Runtime $target)) { throw "The speech runtime could not start from $target. Run setup again." }
    Write-Output "Runtime ready: $target"
} finally {
    Remove-StagingDirectory $stage $parent
}

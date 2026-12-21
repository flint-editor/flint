# The installer scriptblock is embedded by the build. Parameters are environment data,
# never interpolated into PowerShell source or downloaded as executable script text.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$exe = [IO.Path]::GetFullPath($env:FLINT_UP_EXE)
$directory = Split-Path -Parent $exe
$stage = Join-Path (Split-Path -Parent $directory) ('.flint-update-' + $env:FLINT_UP_PID)
$restart = @{
    FilePath = $exe
    WorkingDirectory = $env:USERPROFILE
}
if (-not [string]::IsNullOrEmpty($env:FLINT_UP_ARGS)) {
    # The editor supplies Windows command-line quoting. Treat it as argument data.
    $restart.ArgumentList = $env:FLINT_UP_ARGS
}
$options = @{
    InstallDir = $directory
    Version = $env:FLINT_UP_VERSION
    ReleasesUrl = $env:FLINT_UP_URL
    UpdateStage = $stage
    WaitPid = [int]$env:FLINT_UP_PID
    NoModifyPath = $true
    NoShortcut = $true
}
try {
    if ($env:FLINT_UP_ACTION -eq 'prepare') {
        & $installer @options -PrepareUpdate
    } elseif ($env:FLINT_UP_ACTION -eq 'discard') {
        & $installer @options -DiscardUpdate
    } elseif ($env:FLINT_UP_ACTION -eq 'apply') {
        & $installer @options -ApplyUpdate
        Start-Process @restart
    } else { throw 'Invalid update action.' }
} catch {
    if ($env:FLINT_UP_ACTION -eq 'apply') {
        # The editor has exited. Keep the failed stage and show a visible recovery message.
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show("The update could not be installed. $($_.Exception.Message)`nThe previous installation and the update files are in $directory and $stage.", 'flint update') | Out-Null
        if (Test-Path -LiteralPath $exe) { Start-Process @restart }
    }
    Write-Output $_.Exception.Message
    exit 1
}

# Bundled commit-message helper: the bounded diff a commit message is written from. flint hands it
# to the default agent or to a commit-message extension; nothing here talks to a model.
# Parameters are environment data, never PowerShell command text.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8
$action = $env:FLINT_AI_ACTION
$provider = $env:FLINT_AI_PROVIDER
$repo = $env:FLINT_AI_REPO
$work = Join-Path ([IO.Path]::GetTempPath()) ('flint-ai-' + [Guid]::NewGuid().ToString('N'))
function Say($s) { [Console]::WriteLine($s) }
function Quote-Arg([string]$value) {
    '"' + [regex]::Replace([regex]::Replace($value, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1') + '"'
}
function Run($exe, $arguments) {
    # ProcessStartInfo preserves empty arguments on Windows PowerShell 5.1.
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $exe
    $info.WorkingDirectory = $work
    $info.Arguments = (($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    $proc = New-Object Diagnostics.Process
    $proc.StartInfo = $info
    $null = $proc.Start()
    $output = $proc.StandardOutput.ReadToEndAsync()
    $errors = $proc.StandardError.ReadToEndAsync()
    $proc.StandardInput.Close()
    $proc.WaitForExit()
    $code = $proc.ExitCode
    $proc.Dispose()
    if ($code -ne 0) { throw 'Cannot read the changes from Git.' }
    return $output.Result.TrimEnd("`r", "`n")
}
function Git($arguments) { Run 'git' (@('-C', $repo, '-c', 'core.fsmonitor=false', '-c', 'core.hooksPath=NUL') + $arguments) }
try {
    if ($provider -eq 'off') { Say 'AI commit messages are off.'; exit 0 }
    if ($action -ne 'diff') { throw 'Unknown action.' }
    if (-not $repo) { throw 'Open a Git repository first.' }
    $null = New-Item -ItemType Directory $work
    foreach ($name in @('GIT_INDEX_FILE','GIT_DIR','GIT_WORK_TREE','GIT_COMMON_DIR','GIT_OBJECT_DIRECTORY','GIT_ALTERNATE_OBJECT_DIRECTORIES')) {
        Remove-Item ('Env:' + $name) -ErrorAction SilentlyContinue
    }
    if ((Git @('ls-files', '-u')).Length) { throw 'Resolve merge conflicts before generating a message.' }
    $staged = Git @('diff', '--cached', '--name-only')
    if (-not $staged) {
        # A separate index models Commit All, including untracked files and unborn HEAD.
        $env:GIT_INDEX_FILE = Join-Path $work 'index'
        try { $null = Git @('read-tree', 'HEAD') } catch { $null = Git @('read-tree', '--empty') }
        $null = Git @('add', '-A', '--', '.')
    }
    try { $diff = Git @('diff', '--cached', '--no-ext-diff', '--no-textconv', '--no-color', '--stat', '--patch', '--unified=3') }
    finally { Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue }
    if (-not $diff) { throw 'No changes to summarize.' }
    # flint reads at most 16384 bytes: 16000 UTF-8 bytes of the diff, cut at a character
    $bytes = $utf8.GetBytes($diff)
    if ($bytes.Length -gt 16000) {
        $cut = 16000
        while ($cut -gt 0 -and ($bytes[$cut] -band 0xC0) -eq 0x80) { $cut-- }
        $diff = $utf8.GetString($bytes, 0, $cut) + "`n[Diff truncated to 16000 bytes.]"
    }
    Say $diff
} catch {
    Say $_.Exception.Message
    exit 1
} finally {
    Set-Location ([IO.Path]::GetTempPath())
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

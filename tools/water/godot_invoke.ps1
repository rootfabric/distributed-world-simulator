function Invoke-DwsWaterGodot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Script,
        [Parameter(Mandatory = $true)][string]$LogName,
        [int]$TimeoutSec = 120,
        [string[]]$ExtraArgs = @(),
        [switch]$Headless = $true,
        [string]$ProjectDir = "C:\distributed-world-simulator\worktrees\water-r1"
    )
    $bin = "C:\Godot\godot\bin\godot.windows.editor.double.x86_64.console.exe"
    $logDir = "C:\distributed-world-simulator\artifacts\water-r1-stage0\logs"
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    $outF = Join-Path $logDir ($LogName + ".stdout.log")
    $errF = Join-Path $logDir ($LogName + ".stderr.log")
    if (Test-Path $outF) { Remove-Item $outF -Force }
    if (Test-Path $errF) { Remove-Item $errF -Force }

    $previous = $env:BREAKPOINT_RUNTIME_DISABLED
    $env:BREAKPOINT_RUNTIME_DISABLED = "1"
    try {
        $argList = @()
        if ($Headless) { $argList += "--headless" }
        $argList += @("--path", $ProjectDir, "--script", $Script)
        $argList += $ExtraArgs
        $p = Start-Process -FilePath $bin -ArgumentList $argList -WorkingDirectory $ProjectDir -PassThru -RedirectStandardOutput $outF -RedirectStandardError $errF
        $finished = $p.WaitForExit($TimeoutSec * 1000)
        $timedOut = $false
        if (-not $finished) {
            $timedOut = $true
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 300
        }
        $exitCode = 99
        if (-not $timedOut) {
            $p.Refresh()
            $exitCode = [int]$p.ExitCode
        } else {
            $exitCode = 124
        }
        $stdoutText = if (Test-Path $outF) { (Get-Content $outF -Raw -ErrorAction SilentlyContinue) } else { "" }
        $stderrText = if (Test-Path $errF) { (Get-Content $errF -Raw -ErrorAction SilentlyContinue) } else { "" }
        return [pscustomobject]@{
            ExitCode = $exitCode
            TimedOut = $timedOut
            StdOut = [string]$stdoutText
            StdErr = [string]$stderrText
            OutFile = $outF
            ErrFile = $errF
            Pid = $p.Id
        }
    }
    finally {
        if ($null -eq $previous) { Remove-Item Env:\BREAKPOINT_RUNTIME_DISABLED -ErrorAction SilentlyContinue }
        else { $env:BREAKPOINT_RUNTIME_DISABLED = $previous }
    }
}

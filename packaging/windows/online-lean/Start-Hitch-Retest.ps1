param([switch]$Check, [switch]$CaptureKernelCheck, [int]$AttachId, [string]$KernelCapture, [int]$ControllerId)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [Text.UTF8Encoding]::new($false)
$OutputEncoding = $Utf8NoBom
[Console]::OutputEncoding = $Utf8NoBom

if ($KernelCapture) {
    $wpr = Join-Path $env:SystemRoot 'System32\wpr.exe'
    $instance = "SanctuaryHitch-$ControllerId"
    $kernelLog = Join-Path $KernelCapture 'kernel-status.txt'
    $trace = Join-Path $KernelCapture 'kernel-cpu.etl'
    $controller = Get-Process -Id $ControllerId
    $startOutput = & $wpr -start CPU.light -filemode -recordtempto $KernelCapture -instancename $instance 2>&1
    $startCode = $LASTEXITCODE
    if ($startCode -ne 0) {
        [IO.File]::WriteAllText($kernelLog, "Start failed ($startCode): $($startOutput -join ' ')", $Utf8NoBom)
        exit 1
    }
    try {
        [IO.File]::WriteAllText($kernelLog, "Recording UTC: $([DateTime]::UtcNow.ToString('o'))", $Utf8NoBom)
        $controller.WaitForExit()
    } finally {
        $stopOutput = & $wpr -stop $trace -skipPdbGen -instancename $instance 2>&1
        $stopCode = $LASTEXITCODE
        [IO.File]::AppendAllText($kernelLog, "`r`nStop exit code: $stopCode`r`n$($stopOutput -join "`r`n")", $Utf8NoBom)
        $controller.Dispose()
    }
    exit $stopCode
}

function Start-KernelTrace {
    $shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -NonInteractive -File "{0}" -KernelCapture "{1}" -ControllerId {2}' -f $PSCommandPath,$captureDirectory,$PID
    $recorder = Start-Process -FilePath $shell -Verb RunAs -ArgumentList $arguments -WindowStyle Hidden -PassThru
    try {
        $timeout = [Diagnostics.Stopwatch]::StartNew()
        $log = Join-Path $captureDirectory 'kernel-status.txt'
        while ($timeout.Elapsed.TotalSeconds -lt 15) {
            if (Test-Path -LiteralPath $log -PathType Leaf) {
                $status = Get-Content -LiteralPath $log -Raw -Encoding UTF8
                if ($status -like 'Recording UTC:*') { return }
                throw $status
            }
            if ($recorder.HasExited) { throw 'The elevated recorder exited without a status file.' }
            Start-Sleep -Milliseconds 150
        }
        throw 'The elevated recorder did not report its status.'
    } finally {
        $recorder.Dispose()
    }
}

function Start-FrameTrace([int]$Segment) {
    $name = "SanctuaryHitchRetest-$PID-$Segment"
    $path = Join-Path $captureDirectory ('present-{0:D3}.etl' -f $Segment)
    $result = & logman.exe start $name -pf $providersPath -o $path -f bincirc -max 512 -ets
    if ($LASTEXITCODE -ne 0) { throw "Could not start frame capture: $($result -join ' ')" }
    $sessions.Add($name)
    return $name
}

function Stop-FrameTrace([string]$Name) {
    $result = & logman.exe stop $Name -ets
    if ($LASTEXITCODE -ne 0) { throw "Could not save frame capture: $($result -join ' ')" }
    [void]$sessions.Remove($Name)
}

function Initialize-ThreadSampler {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public static class HitchThreadSampler
{
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder path, ref int length);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    public static Task Start(Process launcher, string probe, string output)
    {
        return Task.Run(() => {
            using (var log = Open(output))
            {
                var previous = new Dictionary<int, string>();
                var current = new Dictionary<int, string>();
                Process game = null;
                var timer = Stopwatch.StartNew();
                long nextFlush = 0;
                try
                {
                    while (!launcher.HasExited)
                    {
                        try
                        {
                            if (game == null || game.HasExited)
                            {
                                if (game != null) game.Dispose();
                                game = FindGame(probe);
                                previous.Clear();
                            }
                            if (game != null) Sample(game, log, previous, current);
                        }
                        catch (InvalidOperationException)
                        {
                            if (game == null || !game.HasExited) throw;
                            game.Dispose();
                            game = null;
                        }
                        catch (Win32Exception error)
                        {
                            // A short-lived probe helper can close during enumeration.
                            if (error.NativeErrorCode != 5 && error.NativeErrorCode != 6 &&
                                error.NativeErrorCode != 87 && error.NativeErrorCode != 299) throw;
                            log.WriteLine("{0},{1},,SnapshotUnavailable:{2}", DateTime.UtcNow.ToFileTimeUtc(),
                                game == null ? 0 : game.Id, error.NativeErrorCode);
                            if (game != null) game.Dispose();
                            game = null;
                        }
                        if (timer.ElapsedMilliseconds >= nextFlush)
                        {
                            log.Flush();
                            nextFlush = timer.ElapsedMilliseconds + 250;
                        }
                        Thread.Sleep(game == null ? 100 : 12);
                    }
                }
                finally { if (game != null) game.Dispose(); }
            }
        });
    }

    public static void Check(string output)
    {
        using (var game = Process.GetCurrentProcess())
        using (var log = Open(output))
        {
            var previous = new Dictionary<int, string>();
            var current = new Dictionary<int, string>();
            for (int sample = 0; sample < 8; ++sample)
            {
                Sample(game, log, previous, current);
                Thread.Sleep(12);
            }
        }
    }

    private static StreamWriter Open(string output)
    {
        var log = new StreamWriter(new FileStream(output, FileMode.CreateNew, FileAccess.Write, FileShare.Read));
        log.WriteLine("utc_filetime_100ns,pid,query_ms,thread_changes");
        return log;
    }

    private static Process FindGame(string probe)
    {
        Process selected = null;
        foreach (Process candidate in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(probe)))
        {
            if (selected == null && MatchesImage(candidate.Id, probe)) selected = candidate;
            if (candidate != selected) candidate.Dispose();
        }
        return selected;
    }

    public static bool MatchesImage(int pid, string probe)
    {
        const uint queryLimitedInformation = 0x1000;
        IntPtr handle = OpenProcess(queryLimitedInformation, false, pid);
        if (handle == IntPtr.Zero) return false;
        try
        {
            var path = new StringBuilder(32768);
            int length = path.Capacity;
            return QueryFullProcessImageName(handle, 0, path, ref length) &&
                string.Equals(path.ToString(), probe, StringComparison.OrdinalIgnoreCase);
        }
        finally { CloseHandle(handle); }
    }

    private static void Sample(Process game, StreamWriter log, Dictionary<int, string> previous,
                               Dictionary<int, string> current)
    {
        long begin = Stopwatch.GetTimestamp();
        game.Refresh();
        var threads = game.Threads;
        double query = (Stopwatch.GetTimestamp() - begin) * 1000.0 / Stopwatch.Frequency;
        log.Write(string.Format(CultureInfo.InvariantCulture, "{0},{1},{2:F3},",
            DateTime.UtcNow.ToFileTimeUtc(), game.Id, query));
        current.Clear();
        foreach (ProcessThread thread in threads)
        {
            var state = thread.ThreadState;
            string value = state.ToString();
            if (state == System.Diagnostics.ThreadState.Wait) value += ":" + thread.WaitReason;
            string old;
            if (!previous.TryGetValue(thread.Id, out old) || old != value) log.Write("{0}:{1};", thread.Id, value);
            current.Add(thread.Id, value);
        }
        foreach (int tid in previous.Keys)
            if (!current.ContainsKey(tid)) log.Write("{0}:Exited;", tid);
        log.WriteLine();
        previous.Clear();
        foreach (var entry in current) previous.Add(entry.Key, entry.Value);
    }
}
'@
}

$sessions = [Collections.Generic.List[string]]::new()
$guardName = if ($Check) { 'Local\SanctuaryPortHitchRetestCheck' } else { 'Local\SanctuaryPortHitchRetest' }
$guard = [Threading.Mutex]::new($false, $guardName)
$ownsGuard = $false
$launcher = $null
$captureDirectory = $null
$failure = $null
try {
    try { $ownsGuard = $guard.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $ownsGuard = $true }
    if (-not $ownsGuard) { throw 'A hitch retest is already running.' }
    $root = $PSScriptRoot
    $settings = Get-Content -LiteralPath (Join-Path $root 'Online-Launcher.settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $server = $settings.Server
    $player = $settings.Player
    $game = $settings.Game
    $probe = Join-Path $root 'bin\sanctuary-probe.exe'
    if ($server -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$') { throw 'Check the server in the online launcher settings.' }
    if ($player -notin @('PlayerOne','PlayerTwo')) { throw 'Select PlayerOne or PlayerTwo in the online launcher settings.' }
    if (-not $game -or -not (Test-Path -LiteralPath (Join-Path $game 'eboot.bin') -PathType Leaf)) { throw 'Check the saved game folder.' }
    if (-not (Test-Path -LiteralPath $probe -PathType Leaf)) { throw 'The diagnostic game executable is missing.' }
    if (-not $Check -and -not $AttachId -and (Get-Process -Name 'sanctuary-probe' -ErrorAction SilentlyContinue)) { throw 'Close the running game before starting the hitch retest.' }
    Initialize-ThreadSampler
    if ($AttachId -and -not [HitchThreadSampler]::MatchesImage($AttachId,$probe)) { throw 'The running process is not the SanctuaryPort test executable.' }
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
    if ($Check) { $stamp = "check-$stamp" }
    $relative = "HitchCaptures\$stamp-$PID"
    $captureDirectory = Join-Path $root $relative
    [void][IO.Directory]::CreateDirectory($captureDirectory)
    $threadsPath = Join-Path $captureDirectory 'threads.csv'
    $statusPath = Join-Path $captureDirectory 'status.txt'
    [IO.File]::WriteAllText($statusPath, "Started UTC: $([DateTime]::UtcNow.ToString('o'))", $Utf8NoBom)
    if ($AttachId) { [IO.File]::AppendAllText($statusPath, "`r`nAttached PID: $AttachId", $Utf8NoBom) }
    $providersPath = Join-Path $captureDirectory 'providers.txt'
    $frameProvider = '{c801b102-d575-4624-b631-a89a63ebc75e}'
    [IO.File]::WriteAllLines($providersPath, @('Microsoft-Windows-DxgKrnl 0x08000000 5', "$frameProvider 0x1 4"), [Text.Encoding]::ASCII)
    $segment = 1
    $activeTrace = Start-FrameTrace $segment
    if (-not $Check -or $CaptureKernelCheck) {
        try { Start-KernelTrace }
        catch {
            if ($Check) { throw }
            $warning = "Kernel scheduling trace unavailable. Frame and thread probes will continue.`r`n$($_.Exception.Message)"
            [IO.File]::AppendAllText($statusPath, "`r`n$warning", $Utf8NoBom)
            Add-Type -AssemblyName System.Windows.Forms
            [void][Windows.Forms.MessageBox]::Show($warning, 'SanctuaryPort Hitch Retest')
        }
    }
    if ($Check) {
        $checkInfo = [Diagnostics.ProcessStartInfo]::new($probe, '--check-frame-trace')
        $checkInfo.UseShellExecute = $false
        $checkInfo.CreateNoWindow = $true
        $checkInfo.EnvironmentVariables['SANCTUARY_FRAME_TRACE'] = '1'
        $checkProcess = [Diagnostics.Process]::Start($checkInfo)
        try {
            $checkProcess.WaitForExit()
            if ($checkProcess.ExitCode -ne 0) { throw "Game frame probe check failed ($($checkProcess.ExitCode))." }
            $checkPid = $checkProcess.Id
        } finally { $checkProcess.Dispose() }
        [HitchThreadSampler]::Check($threadsPath)
        Stop-FrameTrace $activeTrace
        if ((Get-Item -LiteralPath (Join-Path $captureDirectory 'present-001.etl')).Length -eq 0) { throw 'Frame capture is empty.' }
        if (@(Get-Content -LiteralPath $threadsPath -Encoding UTF8).Count -ne 9) { throw 'Thread sample check failed.' }
        $tracePath = Join-Path $captureDirectory 'present-001.etl'
        $markers = @(Get-WinEvent -Path $tracePath -Oldest | Where-Object {
            $_.ProviderId -eq [guid]$frameProvider -and $_.ProcessId -eq $checkPid
        })
        if ($markers.Count -ne 2) { throw "Expected two game frame markers, found $($markers.Count)." }
        $expected = @('1 check_begin','1 check_end')
        for ($i = 0; $i -lt $markers.Count; $i++) {
            # Manifest-free EventWriteString records are exposed as raw UTF-16 payloads.
            $xml = [xml]$markers[$i].ToXml()
            $hex = [string]$xml.Event.ProcessingErrorData.EventPayload
            $bytes = [byte[]]@(for ($n = 0; $n -lt $hex.Length; $n += 2) {
                [Convert]::ToByte($hex.Substring($n, 2), 16)
            })
            if ([Text.Encoding]::Unicode.GetString($bytes).TrimEnd([char]0) -ne $expected[$i]) {
                throw "Could not decode game frame marker $i."
            }
        }
        "Capture check passed: $captureDirectory"
    } else {
        if ($AttachId) {
            $launcher = Get-Process -Id $AttachId
        } else {
            $info = [Diagnostics.ProcessStartInfo]::new()
            $info.FileName = $env:ComSpec
            $info.WorkingDirectory = $root
            $info.UseShellExecute = $false
            $info.CreateNoWindow = $true
            $info.Arguments = "/d /c Start-Online.cmd $server $player > $relative\game.log 2>&1 < NUL"
            $variables = @{
                SANCTUARY_GAME_DIR=$game; SANCTUARY_SLEEP_TRACE='1'; SANCTUARY_FRAME_TRACE='1'; SANCTUARY_BACKGROUND_WINDOW='0'
            }
            foreach ($key in $variables.Keys) { $info.EnvironmentVariables[$key] = $variables[$key] }
            foreach ($key in @('SANCTUARY_TOGGLE_FILE','SANCTUARY_LOG_MAPS','SANCTUARY_PROFILE','SANCTUARY_FRAME_STATS')) {
                $info.EnvironmentVariables.Remove($key)
            }
            $launcher = [Diagnostics.Process]::Start($info)
        }
        $sampler = [HitchThreadSampler]::Start($launcher,$probe,$threadsPath)
        $rotation = [Diagnostics.Stopwatch]::StartNew()
        $samplerReported = $false
        while (-not $launcher.WaitForExit(1000)) {
            if ($sampler.IsFaulted -and -not $samplerReported) {
                $samplerReported = $true
                $details = $sampler.Exception.GetBaseException().Message
                [IO.File]::AppendAllText($statusPath, "`r`nThread sampler stopped: $details", $Utf8NoBom)
            }
            if ($rotation.Elapsed.TotalMinutes -ge 10) {
                $segment++
                $nextTrace = Start-FrameTrace $segment
                Stop-FrameTrace $activeTrace
                $activeTrace = $nextTrace
                $rotation.Restart()
            }
        }
        if (-not $samplerReported) { $sampler.GetAwaiter().GetResult() }
        if (-not $AttachId) {
            $gameLog = Join-Path $captureDirectory 'game.log'
            if (-not (Select-String -LiteralPath $gameLog -SimpleMatch 'Sleep trace: frame submitter tid=' -Quiet)) {
                throw "The game exited before the sleep probe started. See $gameLog"
            }
        }
    }
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($name in @($sessions.ToArray())) {
        try { Stop-FrameTrace $name }
        catch { $failure = (@($failure, $_.Exception.Message) | Where-Object { $_ }) -join [Environment]::NewLine }
    }
    if ($null -ne $launcher) { $launcher.Dispose() }
    if ($ownsGuard) { $guard.ReleaseMutex() }
    $guard.Dispose()
    if ($captureDirectory) {
        $message = if ($failure) { $failure } else { 'Capture saved.' }
        [IO.File]::AppendAllText($statusPath, "`r`nEnded UTC: $([DateTime]::UtcNow.ToString('o'))`r`n$message`r`n", $Utf8NoBom)
    }
}
if ($failure) {
    if ($Check) { throw $failure }
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($failure, 'SanctuaryPort Hitch Retest')
    exit 1
}

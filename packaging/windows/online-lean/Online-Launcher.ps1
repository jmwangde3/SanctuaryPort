# Install these client scripts beside the online-lean runner and runtime.
# Use the original CaduGimenes launcher in the same folder or set SANCTUARY_MAIN_LAUNCHER.
param([switch]$Check, [switch]$Main, [switch]$MainLaunchInfo)

$ErrorActionPreference = 'Stop'
$Utf8NoBom = [Text.UTF8Encoding]::new($false)
$OutputEncoding = $Utf8NoBom
[Console]::OutputEncoding = $Utf8NoBom
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$settingsPath = Join-Path $PSScriptRoot 'Online-Launcher.settings.json'
$logPath = Join-Path $PSScriptRoot 'Online-Last-Run.log'
$bundledGame = Join-Path $PSScriptRoot 'CUSA00242'
$bundled = Test-Path -LiteralPath (Join-Path $bundledGame 'eboot.bin') -PathType Leaf
$settings = @{ Server = '127.0.0.1'; Player = 'PlayerOne'; Game = '' }
if ($bundled) {
    $settings.Player = 'PlayerTwo'
    $settings.Game = $bundledGame
} elseif ($env:SANCTUARY_GAME_DIR) {
    $settings.Game = $env:SANCTUARY_GAME_DIR
}
$settingsError = ''
if (Test-Path -LiteralPath $settingsPath) {
    try {
        $loaded = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($key in @('Server', 'Player', 'Game')) {
            if ($loaded.$key -is [string] -and $loaded.$key) { $settings[$key] = $loaded.$key }
        }
    } catch {
        $settingsError = '上次启动设置无法读取，请重新填写。'
    }
}

function New-LaunchInfo([string]$Server, [string]$Player, [string]$Game) {
    if ($Server -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$') {
        throw '请输入服务器的 IPv4 地址或主机名。'
    }
    if ($Player -notin @('PlayerOne', 'PlayerTwo')) { throw '请选择 PlayerOne 或 PlayerTwo。' }
    if (!$Game -or !(Test-Path -LiteralPath (Join-Path $Game 'eboot.bin') -PathType Leaf)) {
        throw '请选择包含 eboot.bin 的游戏目录。'
    }
    foreach ($file in @('Start-Online.cmd', 'run.py', 'python\python.exe', 'bin\sanctuary-probe.exe')) {
        if (!(Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) {
            throw "联机客户端缺少文件 $file"
        }
    }
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $env:ComSpec
    $info.WorkingDirectory = $PSScriptRoot
    $info.Arguments = "/d /c Start-Online.cmd $Server $Player > Online-Last-Run.log 2>&1 < NUL"
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.EnvironmentVariables['SANCTUARY_GAME_DIR'] = (Get-Item -LiteralPath $Game).FullName
    return $info
}

function New-MainLaunchInfo([string]$Server, [string]$Player, [string]$Game) {
    $validated = New-LaunchInfo $Server $Player $Game
    $gameDirectory = $validated.EnvironmentVariables['SANCTUARY_GAME_DIR']
    $mainExe = Join-Path $PSScriptRoot 'SanctuaryPort.exe'
    if ($env:SANCTUARY_MAIN_LAUNCHER) { $mainExe = $env:SANCTUARY_MAIN_LAUNCHER }
    if (!(Test-Path -LiteralPath $mainExe -PathType Leaf)) { throw '请将原版 SanctuaryPort.exe 放到联机客户端目录。' }
    $folder = 'PlayerData'
    $runner = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Start-Online.cmd') -Raw -Encoding UTF8
    if ($Player -eq 'PlayerTwo' -and $runner.Contains('PlayerTwoData')) { $folder = 'PlayerTwoData' }
    $data = Join-Path $PSScriptRoot $folder
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $mainExe
    $info.WorkingDirectory = $PSScriptRoot
    $info.UseShellExecute = $false
    $variables = @{
        SANCTUARY_PORT_DIR = $PSScriptRoot
        SANCTUARY_DATA_DIR = $data
        SANCTUARY_USER_DIR = (Join-Path $data 'user')
        SANCTUARY_CONFIG = (Join-Path $data 'sanctuary.ini')
        SANCTUARY_GAME_DIR = $gameDirectory
        SANCTUARY_PROBE = (Join-Path $PSScriptRoot 'bin\sanctuary-probe.exe')
        SANCTUARY_ONLINE = '1'
        SANCTUARY_ONLINE_SERVER = $Server
        SANCTUARY_ONLINE_NAME = $Player
        PATH = "$(Join-Path $PSScriptRoot 'bin');$env:PATH"
    }
    foreach ($key in $variables.Keys) { $info.EnvironmentVariables[$key] = $variables[$key] }
    foreach ($key in @('SANCTUARY_PATCH_DIR','SANCTUARY_PATCHES_DIR')) { $info.EnvironmentVariables.Remove($key) }
    return $info
}

function Get-PreparedMainLaunchInfo([string]$Server, [string]$Player, [string]$Game) {
    $info = New-MainLaunchInfo $Server $Player $Game
    $data = $info.EnvironmentVariables['SANCTUARY_DATA_DIR']
    $null = [IO.Directory]::CreateDirectory($data)
    $appSettings = Join-Path $data 'settings.json'
    $exists = [IO.File]::Exists($appSettings)
    if ($exists) {
        $profile = Get-Content -LiteralPath $appSettings -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        $patches = @('Offline Seasons - Season 30')
        if ($Player -eq 'PlayerOne') { $patches += 'Event: Challenge Rifts' }
        $profile = [pscustomobject]@{
            game_dir = $info.EnvironmentVariables['SANCTUARY_GAME_DIR']
            check_updates = $false
            season_rotate = $false
            game_patches = @{ CUSA00242 = $patches }
        }
    }
    $updated = $false
    $selected = @{ game_dir = $info.EnvironmentVariables['SANCTUARY_GAME_DIR']; online_play = $true; online_server = $Server; online_name = $Player }
    foreach ($key in $selected.Keys) {
        if ($profile.$key -cne $selected[$key]) {
            $profile | Add-Member -NotePropertyName $key -NotePropertyValue $selected[$key] -Force
            $updated = $true
        }
    }
    if ($updated) {
        $temp = Join-Path $data ([guid]::NewGuid().ToString() + '.tmp')
        try {
            [IO.File]::WriteAllText($temp, ($profile | ConvertTo-Json -Depth 100), $Utf8NoBom)
            if ($exists) {
                [IO.File]::Replace($temp, $appSettings, [System.Management.Automation.Language.NullString]::Value)
            } else {
                [IO.File]::Move($temp, $appSettings)
            }
        } finally {
            if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
        }
    }
    return $info
}

function Open-MainLauncher([string]$Server, [string]$Player, [string]$Game) {
    $process = [Diagnostics.Process]::Start((Get-PreparedMainLaunchInfo $Server $Player $Game))
    $process.Dispose()
}

if ($MainLaunchInfo) {
    return (Get-PreparedMainLaunchInfo $settings.Server $settings.Player $settings.Game)
}

if ($Main) {
    try {
        Open-MainLauncher $settings.Server $settings.Player $settings.Game
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, '联机启动失败')
        exit 1
    }
    return
}

$form = [Windows.Forms.Form]::new()
$form.Text = 'SanctuaryPort 联机启动器'
$form.ClientSize = [Drawing.Size]::new(610, 291)
$form.FormBorderStyle = [Windows.Forms.FormBorderStyle]::FixedDialog
$form.MaximizeBox = $false
$form.StartPosition = [Windows.Forms.FormStartPosition]::CenterScreen
$form.Font = [Drawing.Font]::new('Microsoft YaHei UI', 10)
$form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Font

function Add-Label([string]$Text, [int]$X, [int]$Y) {
    $control = [Windows.Forms.Label]::new()
    $control.AutoSize = $true
    $control.Text = $Text
    $control.Location = [Drawing.Point]::new($X, $Y)
    $form.Controls.Add($control)
    return $control
}

function Add-TextBox([string]$Text, [int]$Y, [int]$Width) {
    $control = [Windows.Forms.TextBox]::new()
    $control.Text = $Text
    $control.Location = [Drawing.Point]::new(132, $Y)
    $control.Width = $Width
    $form.Controls.Add($control)
    return $control
}

function Add-Button([string]$Text, [int]$X, [int]$Y, [int]$Width) {
    $control = [Windows.Forms.Button]::new()
    $control.Text = $Text
    $control.Location = [Drawing.Point]::new($X, $Y)
    $control.Size = [Drawing.Size]::new($Width, 34)
    $form.Controls.Add($control)
    return $control
}

$title = Add-Label 'SanctuaryPort 联机' 22 19
$title.Font = [Drawing.Font]::new('Microsoft YaHei UI', 18, [Drawing.FontStyle]::Bold)
$null = Add-Label '服务器地址' 25 78
$serverBox = Add-TextBox $settings.Server 74 431
$null = Add-Label '玩家' 25 121
$playerBox = [Windows.Forms.ComboBox]::new()
$playerBox.DropDownStyle = [Windows.Forms.ComboBoxStyle]::DropDownList
$playerBox.Location = [Drawing.Point]::new(132, 117)
$playerBox.Width = 160
$playerBox.Items.AddRange(@('PlayerOne', 'PlayerTwo'))
$playerBox.SelectedItem = $settings.Player
if ($playerBox.SelectedIndex -lt 0) { $playerBox.SelectedIndex = 0 }
$form.Controls.Add($playerBox)
$null = Add-Label '游戏目录' 25 164
$gameBox = Add-TextBox $settings.Game 160 360
$browse = Add-Button '浏览…' 500 156 63
$launch = Add-Button '启动联机' 132 208 111
$openLog = Add-Button '查看日志' 252 208 103
$openMain = Add-Button '打开主线启动器' 364 208 199
$status = Add-Label '本机设为 PlayerOne，第二台设为 PlayerTwo。' 25 255
if ($settingsError) { $status.Text = $settingsError }
$form.AcceptButton = $launch

$browse.Add_Click({
    $dialog = [Windows.Forms.FolderBrowserDialog]::new()
    try {
        $dialog.Description = '选择包含 eboot.bin 的游戏目录'
        $dialog.ShowNewFolderButton = $false
        if ($gameBox.Text) { $dialog.SelectedPath = $gameBox.Text }
        if ($dialog.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK) {
            $gameBox.Text = $dialog.SelectedPath
        }
    } finally { $dialog.Dispose() }
})

$openLog.Add_Click({
    if (Test-Path -LiteralPath $logPath) {
        Invoke-Item -LiteralPath $logPath
    } else {
        $status.Text = '首次启动后会生成日志。'
    }
})

function Save-RecentSettings([string]$Server, [string]$Player, [string]$Game) {
    $recent = @{ Server = $Server; Player = $Player; Game = $Game }
    [IO.File]::WriteAllText($settingsPath, ($recent | ConvertTo-Json), $Utf8NoBom)
}

$openMain.Add_Click({
    try {
        $server = $serverBox.Text.Trim()
        $player = [string]$playerBox.SelectedItem
        $game = $gameBox.Text.Trim()
        Open-MainLauncher $server $player $game
        Save-RecentSettings $server $player $game
        $status.Text = "已打开 $player 的主线启动器，请在主线界面开始游戏。"
    } catch {
        $status.Text = $_.Exception.Message
    }
})

$script:gameProcess = $null
$timer = [Windows.Forms.Timer]::new()
$timer.Interval = 500
$timer.Add_Tick({
    if (!$script:gameProcess.HasExited) { return }
    $timer.Stop()
    $script:gameProcess.Dispose()
    $script:gameProcess = $null
    $launch.Enabled = $true
    $status.Text = '客户端进程已退出。启动有异常时，可点击「查看日志」。'
})

$launch.Add_Click({
    try {
        $server = $serverBox.Text.Trim()
        $player = [string]$playerBox.SelectedItem
        $game = $gameBox.Text.Trim()
        $info = New-LaunchInfo $server $player $game
        $script:gameProcess = [Diagnostics.Process]::Start($info)
        $launch.Enabled = $false
        $timer.Start()
        $status.Text = "正在启动 $player，服务器 $server。"
        try {
            Save-RecentSettings $server $player $info.EnvironmentVariables['SANCTUARY_GAME_DIR']
        } catch {
            $status.Text = "已启动 $player。界面设置保存失败。"
        }
    } catch {
        $status.Text = $_.Exception.Message
    }
})

try {
    if ($Check) {
        'GUI_OK'
        $candidates = @($gameBox.Text, $bundledGame, $env:SANCTUARY_GAME_DIR)
        $game = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $_ 'eboot.bin') -PathType Leaf) } | Select-Object -First 1
        if ($game) {
            foreach ($player in @('PlayerOne', 'PlayerTwo')) {
                $request = New-LaunchInfo '192.0.2.1' $player $game
                if ($request.Arguments -notlike "*Start-Online.cmd 192.0.2.1 $player *") { throw 'Launch argument check failed' }
                "LAUNCH_OK $player"
                $mainRequest = New-MainLaunchInfo '192.0.2.1' $player $game
                $expected = if ($player -eq 'PlayerOne') { 'PlayerData' } else { 'PlayerTwoData' }
                if ($mainRequest.EnvironmentVariables['SANCTUARY_ONLINE_NAME'] -ne $player -or
                    $mainRequest.EnvironmentVariables['SANCTUARY_ONLINE'] -ne '1' -or
                    $mainRequest.EnvironmentVariables['SANCTUARY_DATA_DIR'] -ne (Join-Path $PSScriptRoot $expected)) {
                    throw 'Main launcher environment check failed'
                }
                "MAIN_OK $player"
            }
        }
    } else {
        [void]$form.ShowDialog()
    }
} finally {
    $timer.Dispose()
    $form.Dispose()
}

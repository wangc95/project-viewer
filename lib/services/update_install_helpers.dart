/// These helpers run independently of Flutter, so the running bundle is never
/// modified until its process has exited. All paths are passed as arguments or
/// JSON, never interpolated into executable source.
const linuxUpdateHelper = r'''#!/bin/bash
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mode=$1; parent=$2; work=$3; app=$4; candidate=$5; backup=$6; payload=$7; rollback=$8
result="$work/result.txt"
committed=0
swapped=0
save_result() {
  printf '%s\n' "$1" > "$result.tmp" && mv -f -- "$result.tmp" "$result"
}
fail() { save_result "$1"; exit 1; }
alive() {
  local stat
  [[ -r "/proc/$parent/stat" ]] || return 1
  stat=$(<"/proc/$parent/stat"); stat=${stat##*) }
  local fields; read -ra fields <<< "$stat"
  [[ ${fields[0]} != Z && ${fields[19]} == "$identity" ]]
}
launch() {
  (cd -- "$app" && exec "$app/projectviewer") >> "$work/relaunch.log" 2>&1 &
  local child=$!
  sleep 2
  kill -0 "$child" 2>/dev/null
}
[[ "$work" = /* && "$app" = /* && -d "$app" && ! -L "$app" ]] || fail '更新目录无效；原应用未改动。'
[[ -r "/proc/$parent/stat" ]] || fail '找不到原应用进程，更新已取消。'
stat=$(<"/proc/$parent/stat"); stat=${stat##*) }; read -ra fields <<< "$stat"; identity=${fields[19]}
if [[ "$mode" == portable ]]; then
  [[ -d "$candidate" && ! -L "$candidate" && ! -e "$backup" && ! -L "$backup" ]] || fail '更新暂存目录无效；原应用未改动。'
  [[ -x "$candidate/projectviewer" ]] || fail '更新包缺少可执行文件。'
elif [[ "$mode" == deb ]]; then
  [[ -f "$payload" && -f "$rollback" && -x /usr/bin/dpkg ]] || fail '缺少 dpkg 或回滚软件包，请手动安装 .deb。'
  if command -v pkexec >/dev/null; then
    privilege=pkexec
  elif command -v sudo >/dev/null && sudo -n true 2>/dev/null; then
    privilege=sudo
  else
    fail '无法请求管理员权限：请安装 polkit/pkexec，或手动运行 sudo dpkg -i 下载的 .deb。'
  fi
else
  fail '未知的更新类型。'
fi
printf ready > "$work/ready"
for ((i=0; i<60; i++)); do
  [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
  [[ -f "$work/commit" ]] && { committed=1; break; }
  sleep 0.5
done
[[ "$committed" == 1 ]] || fail '更新交接超时；原应用未改动。'
for ((i=0; i<600; i++)); do
  alive || break
  [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
  sleep 0.5
done
alive && fail '应用未能退出，更新已取消；请关闭所有应用窗口后重试。'
[[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
if [[ "$mode" == portable ]]; then
  [[ -d "$app" && ! -L "$app" && ! -e "$backup" && ! -L "$backup" ]] || fail '安装目录已改变，更新已取消。'
  mv -T -n -- "$app" "$backup" || fail '无法备份原应用，更新已取消。'
  [[ ! -e "$app" && -d "$backup" ]] || fail '备份目录已被占用，更新已取消。'
  if ! mv -T -n -- "$candidate" "$app" || [[ -e "$candidate" ]]; then
    [[ ! -e "$app" ]] && mv -T -n -- "$backup" "$app"
    save_result "更新失败，已尝试恢复原应用。备份：$backup"
    launch || true
    exit 1
  fi
  if launch; then
    save_result "更新安装完成。原应用及其中的文件保留在：$backup"
  else
    # Keep the failed bundle as well; never merge or delete unexpected paths.
    if [[ ! -e "$candidate" ]] && mv -T -n -- "$app" "$candidate" && [[ ! -e "$app" ]] && mv -T -n -- "$backup" "$app"; then
      save_result '新版本无法启动，已回滚到原应用。详细信息见更新日志。'
      launch || true
    else
      save_result "新版本无法启动且自动回滚失败。请从备份恢复：$backup"
    fi
    exit 1
  fi
else
  # One elevation covers installation and rollback. The supervisor stays at the
  # user's privilege level and relaunches the desktop app as that user.
  if [[ "$privilege" == pkexec ]]; then
    pkexec /bin/bash "$work/deb-install.sh" "$payload" "$rollback" > "$work/install.log" 2>&1
    code=$?
  else
    sudo -n /bin/bash "$work/deb-install.sh" "$payload" "$rollback" > "$work/install.log" 2>&1
    code=$?
  fi
  if [[ "$code" == 0 ]]; then
    save_result '更新安装完成。'
  elif [[ "$code" == 10 ]]; then
    save_result 'Debian 软件包安装失败，已重新安装原版本。详细信息见更新日志。'
  elif [[ "$code" == 11 ]]; then
    save_result "安装及自动回滚失败。请运行 sudo dpkg -i '$rollback' 恢复原版本；详细信息见更新日志。"
  else
    save_result '安装未完成，管理员授权可能被取消或系统缺少依赖。请查看更新目录中的 install.log，或手动运行 sudo dpkg -i 软件包。'
  fi
  if ! launch; then
    if [[ "$code" == 0 ]]; then
      if [[ "$privilege" == pkexec ]]; then
        pkexec /bin/bash "$work/deb-install.sh" "$payload" "$rollback" restore >> "$work/install.log" 2>&1
      else
        sudo -n /bin/bash "$work/deb-install.sh" "$payload" "$rollback" restore >> "$work/install.log" 2>&1
      fi
      restore_code=$?
      if [[ "$restore_code" == 0 ]]; then
        save_result '新版本无法启动，已重新安装原版本。详细信息见更新日志。'
        launch || save_result "已恢复原版本但无法启动。请手动启动应用，回滚包：$rollback"
      else
        save_result "新版本无法启动且自动回滚失败。请运行 sudo dpkg -i '$rollback' 恢复原版本。"
      fi
    else
      save_result "安装后应用无法启动。原版本回滚包保留在：${rollback}；详细信息见更新日志。"
    fi
  fi
fi
''';

const linuxDebInstallHelper = r'''#!/bin/bash
set -u
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
if [[ ${3:-} == restore ]]; then
  /usr/bin/dpkg -i -- "$2"
  exit $?
fi
/usr/bin/dpkg -i -- "$1" && exit 0
/usr/bin/dpkg -i -- "$2" && exit 10
exit 11
''';

const windowsUpdateHelper = r'''
param([Parameter(Mandatory=$true)][string]$Config)
$ErrorActionPreference = 'Stop'
$c = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
function Save-Result([string]$message) {
  $tmp = Join-Path $c.work 'result.tmp'
  [IO.File]::WriteAllText($tmp, $message, [Text.UTF8Encoding]::new($false))
  Move-Item -LiteralPath $tmp -Destination (Join-Path $c.work 'result.txt') -Force
}
function Relaunch {
  $p = Start-Process -FilePath (Join-Path $c.app 'projectviewer.exe') -WorkingDirectory $c.app -PassThru
  Start-Sleep -Seconds 2
  $p.Refresh()
  if ($p.HasExited) { throw 'The application exited immediately after launch.' }
}
try {
  $parentProcess = Get-Process -Id $c.parent -ErrorAction Stop
  $parentStart = $parentProcess.StartTime.ToUniversalTime().Ticks
  if (-not (Test-Path -LiteralPath $c.app -PathType Container)) { throw 'Application directory is missing.' }
  if ((Get-Item -LiteralPath $c.app).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Application directory is a link.' }
  if ($c.mode -eq 'portable') {
    if (-not (Test-Path -LiteralPath (Join-Path $c.candidate 'projectviewer.exe') -PathType Leaf)) { throw 'Staged application is incomplete.' }
    if (Test-Path -LiteralPath $c.backup) { throw 'Backup path is occupied.' }
  } elseif ($c.mode -eq 'setup') {
    if (-not (Test-Path -LiteralPath $c.payload -PathType Leaf)) { throw 'Installer is missing.' }
  } else { throw 'Unknown update type.' }
  [IO.File]::WriteAllText((Join-Path $c.work 'ready'), 'ready')
  $limit = (Get-Date).AddSeconds(30)
  while (-not (Test-Path -LiteralPath (Join-Path $c.work 'commit'))) {
    if ((Get-Date) -gt $limit -or (Test-Path -LiteralPath (Join-Path $c.work 'cancel'))) { throw 'Update handoff cancelled or timed out.' }
    Start-Sleep -Milliseconds 250
  }
  $limit = (Get-Date).AddMinutes(5)
  while ($true) {
    $p = Get-Process -Id $c.parent -ErrorAction SilentlyContinue
    if ($null -eq $p -or $p.StartTime.ToUniversalTime().Ticks -ne $parentStart) { break }
    if ((Get-Date) -gt $limit -or (Test-Path -LiteralPath (Join-Path $c.work 'cancel'))) { throw 'Application did not exit; update cancelled.' }
    Start-Sleep -Milliseconds 250
  }
  if (Test-Path -LiteralPath (Join-Path $c.work 'cancel')) { throw 'Update cancelled.' }
  if ($c.mode -eq 'portable') {
    if (Test-Path -LiteralPath $c.backup) { throw 'Backup path became occupied.' }
    [IO.Directory]::Move($c.app, $c.backup)
    try {
      [IO.Directory]::Move($c.candidate, $c.app)
      Relaunch
      Save-Result "更新安装完成。原应用及其中的文件保留在：$($c.backup)"
    } catch {
      $cause = $_.Exception.Message
      try {
        if ((Test-Path -LiteralPath $c.app) -and -not (Test-Path -LiteralPath $c.candidate)) { [IO.Directory]::Move($c.app, $c.candidate) }
        if (-not (Test-Path -LiteralPath $c.app)) { [IO.Directory]::Move($c.backup, $c.app) }
        Save-Result "新版本安装或启动失败，已恢复原应用。$cause"
        Relaunch
      } catch { Save-Result "更新及回滚启动失败。请从备份恢复：$($c.backup)。$cause" }
    }
  } else {
    # Start-Process with RunAs is essential: direct Process.start cannot show UAC.
    # /DIR pins the upgrade to this installation, even for a custom install path.
    $installerStarted = $false
    try {
      $args = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', ('/DIR="' + $c.app + '"'), ('/LOG="' + (Join-Path $c.work 'install.log') + '"'))
      $installer = Start-Process -FilePath $c.payload -ArgumentList $args -Verb RunAs -Wait -PassThru
      $installerStarted = $true
      if ($installer.ExitCode -ne 0) { throw "Installer exit code $($installer.ExitCode)." }
      try { Relaunch; Save-Result "更新安装完成。原应用备份：$($c.backup)" }
      catch { throw 'The new application could not be launched.' }
    } catch {
      $cause = $_.Exception.Message
      if (-not $installerStarted) {
        Save-Result "安装器未启动或管理员授权已取消，原应用未改动。$cause"
        try { Relaunch } catch {}
        exit 1
      }
      # Restore only through elevation, into an unoccupied application path. A
      # separate elevated script preserves the failed install and its files.
      try {
        $restore = Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $c.work 'restore.ps1') + '"'), '-Config', ('"' + $Config + '"'))
        if ($restore.ExitCode -ne 0) { throw 'Restore failed.' }
        Save-Result "安装失败或管理员授权取消，已恢复原应用文件。安装器注册信息可能需要手动修复。$cause"
      } catch { Save-Result "安装未完成。原应用备份：$($c.backup)。请手动恢复或重新运行安装器。$cause" }
      try { Relaunch } catch {}
    }
  }
} catch { Save-Result ('更新失败：' + $_.Exception.Message) }
''';

const windowsRestoreHelper = r'''
param([Parameter(Mandatory=$true)][string]$Config)
$ErrorActionPreference = 'Stop'
try {
  $c = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
  if (-not (Test-Path -LiteralPath $c.backup -PathType Container)) { throw 'Backup is missing.' }
  $failed = $c.failed
  $staged = $c.candidate
  if ((Test-Path -LiteralPath $failed) -or (Test-Path -LiteralPath $staged)) { throw 'Restore destination is occupied.' }
  # Copy the read-only snapshot to an installation sibling before atomic moves.
  # The application support directory may be on a different filesystem.
  Copy-Item -LiteralPath $c.backup -Destination $staged -Recurse -ErrorAction Stop
  if ((Test-Path -LiteralPath $c.app) -and ((Get-Item -LiteralPath $c.app).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Application directory changed into a link.' }
  if (Test-Path -LiteralPath $c.app) { [IO.Directory]::Move($c.app, $failed) }
  [IO.Directory]::Move($staged, $c.app)
  exit 0
} catch { exit 1 }
''';

/// Replaces a macOS `.app` bundle after the running process exits.
///
/// macOS has no /proc, so the parent process is watched with `kill -0` until it
/// exits. Swapping is a directory rename inside one filesystem, which keeps the
/// operation atomic; an unprivileged bundle moves directly, while a bundle under
/// /Applications is replaced through a single `osascript` authorization prompt.
/// All paths arrive as arguments so no bundle name can inject shell syntax.
const macosUpdateHelper = r'''#!/bin/bash
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
mode=$1; parent=$2; work=$3; app=$4; candidate=$5; backup=$6
result="$work/result.txt"
committed=0

save_result() {
  printf '%s\n' "$1" > "$result.tmp" && mv -f "$result.tmp" "$result"
}
fail() { save_result "$1"; exit 1; }

launch() {
  # Launch by explicit path rather than bundle identifier: `open -a` resolves
  # through LaunchServices, which can still point at the copy just replaced.
  # The previous process has already exited, so no -n (new instance) is needed.
  # The helper runs as the invoking user, so no elevation is required.
  /usr/bin/open "$app" >> "$work/relaunch.log" 2>&1
}

# Refuse a bundle that is a symlink so a swap can never leave the install path
# pointing outside its own directory. The staged bundle may live in the user's
# private work directory (privileged mode) or beside the target (portable).
[[ "$work" = /* && "$app" = /* && -d "$app" && ! -L "$app" ]] || fail '更新目录无效；原应用未改动。'
[[ "$candidate" = /* && -d "$candidate" && ! -L "$candidate" ]] || fail '更新暂存目录无效；原应用未改动。'
bundle_name=${app##*/}; exe_name=${bundle_name%.app}
[[ -x "$candidate/Contents/MacOS/$exe_name" ]] || fail '更新包缺少可执行文件。'
[[ ! -e "$backup" && ! -L "$backup" ]] || fail '备份目录已被占用，更新已取消。'
invoker=$(/usr/bin/stat -f %Su "/dev/console" 2>/dev/null)
[[ -n "$invoker" ]] || invoker="$USER"

if [[ "$mode" == privileged ]]; then
  printf ready > "$work/ready"
  for ((i=0; i<60; i++)); do
    [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
    [[ -f "$work/commit" ]] && { committed=1; break; }
    sleep 0.5
  done
  [[ "$committed" == 1 ]] || fail '更新交接超时；原应用未改动。'
  for ((i=0; i<600; i++)); do
    kill -0 "$parent" 2>/dev/null || break
    [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
    sleep 0.5
  done
  kill -0 "$parent" 2>/dev/null && fail '应用未能退出，更新已取消；请关闭所有应用窗口后重试。'
  [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
  # One authorization covers backup, copy and rollback. The staged bundle and
  # the backup live in the user's writable work directory; only the final
  # replacement inside /Applications needs root. ditto preserves symlinks.
  /usr/bin/osascript - "$app" "$candidate" "$backup" "$invoker" <<'APPLESCRIPT' > "$work/privileged.log" 2>&1
on run argv
  set appPath to item 1 of argv
  set candidatePath to item 2 of argv
  set backupPath to item 3 of argv
  set invoker to item 4 of argv
  set script to "set -u" & linefeed
  set script to script & "app=" & quoted form of appPath & linefeed
  set script to script & "candidate=" & quoted form of candidatePath & linefeed
  set script to script & "backup=" & quoted form of backupPath & linefeed
  -- Back up the current bundle next to the staged copy before replacing it.
  set script to script & "/usr/bin/ditto \"$app\" \"$backup\" || exit 20" & linefeed
  -- Replace in place: remove the old tree, then copy the verified bundle in.
  set script to script & "/bin/rm -rf \"$app\" || exit 20" & linefeed
  set script to script & "/usr/bin/ditto \"$candidate\" \"$app\" || { /bin/rm -rf \"$app\"; /usr/bin/ditto \"$backup\" \"$app\"; exit 21; }" & linefeed
  set script to script & "/usr/sbin/chown -R " & quoted form of invoker & " \"$app\" || exit 22" & linefeed
  set script to script & "exit 0" & linefeed
  do shell script script with administrator privileges
end run
APPLESCRIPT
  code=$?
  if [[ "$code" == 0 ]]; then
    if launch; then
      save_result "更新安装完成。原应用已备份到：$backup"
    else
      save_result "更新已安装，但新版本无法启动。原应用备份：$backup"
      exit 1
    fi
  elif [[ "$code" == 21 ]]; then
    save_result '新版本替换失败，已恢复原应用。'
    launch || true
    exit 1
  else
    save_result '安装未完成，管理员授权可能已取消。原应用未改动。'
    launch || true
    exit 1
  fi
  exit 0
fi

printf ready > "$work/ready"
for ((i=0; i<60; i++)); do
  [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
  [[ -f "$work/commit" ]] && { committed=1; break; }
  sleep 0.5
done
[[ "$committed" == 1 ]] || fail '更新交接超时；原应用未改动。'
for ((i=0; i<600; i++)); do
  kill -0 "$parent" 2>/dev/null || break
  [[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
  sleep 0.5
done
kill -0 "$parent" 2>/dev/null && fail '应用未能退出，更新已取消；请关闭所有应用窗口后重试。'
[[ -f "$work/cancel" ]] && fail '更新已取消；原应用未改动。'
[[ -d "$app" && ! -L "$app" && ! -e "$backup" && ! -L "$backup" ]] || fail '安装目录已改变，更新已取消。'
/bin/mv -f "$app" "$backup" || fail '无法备份原应用，更新已取消。'
if ! /bin/mv -f "$candidate" "$app"; then
  [[ ! -e "$app" ]] && /bin/mv -f "$backup" "$app"
  save_result "更新失败，已尝试恢复原应用。备份：$backup"
  launch || true
  exit 1
fi
if launch; then
  save_result "更新安装完成。原应用备份在：$backup"
else
  # Keep the failed bundle and restore the previous one; never merge trees.
  /bin/mv -f "$app" "$candidate" 2>/dev/null
  if [[ ! -e "$app" ]] && /bin/mv -f "$backup" "$app"; then
    save_result '新版本无法启动，已回滚到原应用。'
    launch || true
  else
    save_result "新版本无法启动且自动回滚失败。请从备份恢复：$backup"
  fi
  exit 1
fi
''';


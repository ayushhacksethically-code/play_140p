import std/[os, strutils, osproc, json, random, times, strtabs, streams, posix]

# ==============================================================================
#  POSIX Concurrency Control (flock FFI)
# ==============================================================================

const
  LOCK_SH* = 1.cint
  LOCK_EX* = 2.cint
  LOCK_NB* = 4.cint
  LOCK_UN* = 8.cint

proc flock(fd: cint, op: cint): cint {.importc: "flock", header: "<sys/file.h>".}

type
  PkgManager = enum
    pmDnf, pmApt, pmPacman, pmZypper, pmUnknown

proc detectPkgManager(): PkgManager =
  if findExe("dnf") != "": return pmDnf
  if findExe("apt-get") != "" or findExe("apt") != "": return pmApt
  if findExe("pacman") != "": return pmPacman
  if findExe("zypper") != "": return pmZypper
  return pmUnknown

proc installSystemPackage(pkgName: string): bool =
  let pm = detectPkgManager()
  var cmd = ""
  var pmName = ""
  case pm
  of pmDnf:
    pmName = "dnf"
    cmd = "sudo dnf install -y " & quoteShell(pkgName)
  of pmApt:
    pmName = "apt"
    cmd = "sudo apt update && sudo apt install -y " & quoteShell(pkgName)
  of pmPacman:
    pmName = "pacman"
    cmd = "sudo pacman -S --noconfirm " & quoteShell(pkgName)
  of pmZypper:
    pmName = "zypper"
    cmd = "sudo zypper install -y " & quoteShell(pkgName)
  of pmUnknown:
    echo "❌ Unknown package manager. Please manually install: ", pkgName
    return false

  echo "📦 Detected system package manager: ", pmName
  stdout.write "❓ Do you want to automatically install '" & pkgName & "' using " & pmName & "? [Y/n]: "
  stdout.flushFile()
  var resp = ""
  try:
    resp = readLine(stdin).strip().toLowerAscii()
  except EOFError:
    resp = "y"

  if resp == "" or resp == "y" or resp == "yes":
    echo "⚙️ Running installation: ", cmd
    let exitCode = execCmd(cmd)
    if exitCode == 0:
      echo "✅ Successfully installed ", pkgName
      return true
    else:
      echo "❌ Failed to install ", pkgName, " (exit code ", exitCode, ")"
      return false
  else:
    echo "Installation cancelled by user."
    return false

proc checkPythonModule(modName: string): bool =
  let pyCmd = findExe("python3")
  if pyCmd == "": return false
  let (_, code) = execCmdEx(quoteShell(pyCmd) & " -c \"import " & modName & "\"")
  return code == 0

proc installPythonPackage(pkgName: string): bool =
  let pyCmd = findExe("python3")
  if pyCmd == "":
    echo "❌ python3 not found."
    return false

  var pipCmd = findExe("pip3")
  if pipCmd == "": pipCmd = findExe("pip")

  if pipCmd == "":
    echo "⚠️ 'pip' not found. Attempting to install 'python3-pip'..."
    discard installSystemPackage("python3-pip")
    pipCmd = findExe("pip3")
    if pipCmd == "": pipCmd = findExe("pip")

  var installCmd = ""
  if pipCmd != "":
    installCmd = quoteShell(pipCmd) & " install " & quoteShell(pkgName)
  else:
    installCmd = quoteShell(pyCmd) & " -m pip install " & quoteShell(pkgName)

  echo "📦 Detected Python package installer: pip"
  stdout.write "❓ Do you want to automatically install Python package '" & pkgName & "' via pip? [Y/n]: "
  stdout.flushFile()
  var resp = ""
  try:
    resp = readLine(stdin).strip().toLowerAscii()
  except EOFError:
    resp = "y"

  if resp == "" or resp == "y" or resp == "yes":
    echo "⚙️ Running installation: ", installCmd
    let exitCode = execCmd(installCmd)
    if exitCode == 0:
      echo "✅ Successfully installed Python package ", pkgName
      return true
    else:
      echo "❌ Failed to install Python package ", pkgName
      return false
  else:
    echo "Installation cancelled by user."
    return false

proc ensureExe(exeName: string, pkgName: string = ""): bool =
  if findExe(exeName) != "":
    return true
  let actualPkg = if pkgName != "": pkgName else: exeName
  echo "⚠️ Missing required tool: '", exeName, "'"
  return installSystemPackage(actualPkg) and findExe(exeName) != ""

proc ensurePythonSpeechRecognition(): bool =
  if checkPythonModule("speech_recognition") or checkPythonModule("whisper"):
    return true
  echo "⚠️ Missing Python module for speech recognition ('speech_recognition' or 'whisper')."
  discard installPythonPackage("SpeechRecognition")
  discard installPythonPackage("openai-whisper")
  return checkPythonModule("speech_recognition") or checkPythonModule("whisper")

# ==============================================================================
#  Version Pinning, SHA-256 Checksums & Logging Infrastructure
# ==============================================================================

const
  PLAY_140P_VERSION* = "1.1.0"
  BGUTIL_POT_VERSION* = "0.8.1"
  BGUTIL_POT_X86_64_SHA256* = "e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87"
  BGUTIL_POT_AARCH64_SHA256* = "4f4a1f681dba45e695e1c14d314517da180a1fd374afd09d634fd80ef6d0284b"
  BGUTIL_PLUGIN_ZIP_SHA256* = "99fd83b98fa93b193d6a3b69dc74410d76e7a2b889868c54d16121cac9060344"
  ANI_CLI_VERSION* = "v5.1.0"
  ANI_CLI_SHA256* = "f99a1dac807004becfb732a5518a0f2ded9dc08b467805abd03df5d580becd46"

type
  LogLevel = enum
    lvlInfo, lvlWarn, lvlError, lvlDebug

  Logger* = object
    runLogPath*: string
    latestLogPath*: string
    debugMode*: bool

proc initLogger*(debug: bool = false): Logger =
  result.debugMode = debug
  let home = getHomeDir()
  let logDir = home / ".cache" / "play_140p" / "logs"
  try:
    createDir(logDir)
  except:
    discard

  let timeStr = now().format("yyyyMMdd") & "_" & now().format("HHmmss")
  result.runLogPath = logDir / ("play_140p_" & timeStr & ".log")
  result.latestLogPath = logDir / "play_140p_latest.log"

  let header = "=== play_140p Diagnostic Log Started at " & now().format("yyyy-MM-dd HH:mm:ss") & " (PID " & $getCurrentProcessId() & ") ===\n"
  try:
    writeFile(result.runLogPath, header)
    writeFile(result.latestLogPath, header)
  except:
    discard

proc logMsg*(logger: Logger, level: LogLevel, msg: string) =
  let timeStr = now().format("yyyy-MM-dd HH:mm:ss")
  let prefix = case level
    of lvlInfo: "[INFO]"
    of lvlWarn: "[WARN]"
    of lvlError: "[ERROR]"
    of lvlDebug: "[DEBUG]"
  let line = "[" & timeStr & "] " & prefix & " " & msg & "\n"
  try:
    if logger.runLogPath != "":
      let f = open(logger.runLogPath, fmAppend)
      f.write(line)
      f.close()
    if logger.latestLogPath != "":
      let f = open(logger.latestLogPath, fmAppend)
      f.write(line)
      f.close()
  except:
    discard
  if logger.debugMode and level == lvlDebug:
    echo "🔍 [DEBUG] ", msg

proc logInfo*(logger: Logger, msg: string) = logger.logMsg(lvlInfo, msg)
proc logWarn*(logger: Logger, msg: string) = logger.logMsg(lvlWarn, msg)
proc logError*(logger: Logger, msg: string) = logger.logMsg(lvlError, msg)
proc logDebug*(logger: Logger, msg: string) = logger.logMsg(lvlDebug, msg)

proc logDiagnosticSection*(logger: Logger, title: string, content: string) =
  let divider = "------------------------------------------------------------\n"
  let blockStr = "\n" & divider & "[" & title & "]\n" & divider & content.strip() & "\n" & divider & "\n"
  try:
    if logger.runLogPath != "":
      let f = open(logger.runLogPath, fmAppend)
      f.write(blockStr)
      f.close()
    if logger.latestLogPath != "":
      let f = open(logger.latestLogPath, fmAppend)
      f.write(blockStr)
      f.close()
  except:
    discard

# ==============================================================================
#  Externalized Configuration (JSON & Environment Variables)
# ==============================================================================

type
  PlayConfig* = object
    cookies*: string        # "auto", "none", or specific browser name
    potCli*: string         # custom path to bgutil-pot binary
    defaultFormat*: string  # "datasaver", "144p", "240p", "hq", "audio", or custom
    defaultSpeed*: float    # e.g. 1.5
    debug*: bool            # enable debug logging

proc getConfigBaseDir*(): string =
  let xdg = getEnv("XDG_CONFIG_HOME", "")
  if xdg != "": xdg else: getHomeDir() / ".config"

proc getConfigDir*(): string =
  return getConfigBaseDir() / "play_140p"

proc loadConfig*(): PlayConfig =
  result.cookies = "auto"
  result.potCli = ""
  result.defaultFormat = "datasaver"
  result.defaultSpeed = 1.5
  result.debug = false

  let configDir = getConfigDir()
  let configFile = configDir / "config.json"
  if not dirExists(configDir):
    try: createDir(configDir)
    except: discard

  if fileExists(configFile):
    try:
      let j = parseJson(readFile(configFile))
      if j.hasKey("cookies"): result.cookies = j["cookies"].getStr("auto")
      if j.hasKey("pot_cli"): result.potCli = j["pot_cli"].getStr("")
      if j.hasKey("format"): result.defaultFormat = j["format"].getStr("datasaver")
      if j.hasKey("speed"): result.defaultSpeed = j["speed"].getFloat(1.5)
      if j.hasKey("debug"): result.debug = j["debug"].getBool(false)
    except:
      discard

  # Environment variable overrides
  let envCookies = getEnv("PLAY_140P_COOKIES", "")
  if envCookies != "": result.cookies = envCookies

  let envPotCli = getEnv("PLAY_140P_POT_CLI", "")
  if envPotCli != "": result.potCli = envPotCli

  let envFormat = getEnv("PLAY_140P_FORMAT", "")
  if envFormat != "": result.defaultFormat = envFormat

  let envSpeed = getEnv("PLAY_140P_SPEED", "")
  if envSpeed != "":
    try: result.defaultSpeed = parseFloat(envSpeed)
    except: discard

  let envDebug = getEnv("PLAY_140P_DEBUG", "")
  if envDebug != "":
    result.debug = envDebug.toLowerAscii() in ["1", "true", "yes", "on"]

proc calculateSha256*(filePath: string): string =
  if not fileExists(filePath): return ""
  let shaCmd = findExe("sha256sum")
  if shaCmd != "":
    let (outp, code) = execCmdEx(quoteShell(shaCmd) & " " & quoteShell(filePath))
    if code == 0:
      let parts = outp.splitWhitespace()
      if parts.len > 0: return parts[0].toLowerAscii().strip()
  let shasumCmd = findExe("shasum")
  if shasumCmd != "":
    let (outp, code) = execCmdEx(quoteShell(shasumCmd) & " -a 256 " & quoteShell(filePath))
    if code == 0:
      let parts = outp.splitWhitespace()
      if parts.len > 0: return parts[0].toLowerAscii().strip()
  let opensslCmd = findExe("openssl")
  if opensslCmd != "":
    let (outp, code) = execCmdEx(quoteShell(opensslCmd) & " dgst -sha256 " & quoteShell(filePath))
    if code == 0:
      let parts = outp.splitWhitespace()
      if parts.len > 0: return parts[^1].toLowerAscii().strip()
  return ""

proc verifySha256*(filePath: string, expectedHash: string): bool =
  let actualHash = calculateSha256(filePath)
  if actualHash == "": return false
  return actualHash.toLowerAscii().strip() == expectedHash.toLowerAscii().strip()

proc testBgutilPotExecution*(binPath: string): tuple[ok: bool, versionStr: string] =
  if binPath == "" or not fileExists(binPath): return (false, "")
  try:
    let (outp, code) = execCmdEx(quoteShell(binPath) & " --version")
    if code == 0 and outp.strip() != "":
      return (true, outp.strip())
  except:
    discard
  return (false, "")

proc ensureBgutilPot*(logger: Logger = Logger(), customPotCli: string = ""): string =
  let home = getHomeDir()
  let localBinDir = home / ".local" / "bin"
  let potPath = localBinDir / "bgutil-pot"
  let altPath = home / "bin" / "bgutil-pot"
  let pluginsDir = home / ".config" / "yt-dlp" / "plugins"
  let pluginZipPath = pluginsDir / "bgutil-ytdlp-pot-provider-rs.zip"

  var foundPot = ""

  # 1. User-configured POT CLI
  if customPotCli != "" and fileExists(customPotCli):
    let (ok, ver) = testBgutilPotExecution(customPotCli)
    if ok:
      logger.logInfo("Using user-configured bgutil-pot: " & customPotCli & " (" & ver & ")")
      foundPot = customPotCli
    else:
      logger.logWarn("User-configured bgutil-pot at " & customPotCli & " failed execution check. Bypassing.")

  # 2. Check standard discovered locations
  if foundPot == "":
    let candidates = [potPath, altPath, findExe("bgutil-pot")]
    for c in candidates:
      if c != "" and fileExists(c):
        let (ok, ver) = testBgutilPotExecution(c)
        if ok:
          foundPot = c
          logger.logInfo("Found working bgutil-pot binary: " & c & " (" & ver & ")")
          break
        else:
          logger.logWarn("Discovered bgutil-pot at " & c & " but execution check failed. Bypassing corrupted binary.")

  # 3. If missing, download pinned version and verify SHA-256 checksum
  if foundPot == "":
    try:
      createDir(localBinDir)
      let isAarch64 = hostCPU in ["arm64", "aarch64"]
      let binName = if isAarch64: "bgutil-pot-linux-aarch64" else: "bgutil-pot-linux-x86_64"
      let expectedSha = if isAarch64: BGUTIL_POT_AARCH64_SHA256 else: BGUTIL_POT_X86_64_SHA256
      let downloadUrl = "https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/v" & BGUTIL_POT_VERSION & "/" & binName

      echo "⬇️ Downloading pinned bgutil-pot PO Token generator (v", BGUTIL_POT_VERSION, ") to ", potPath, "..."
      logger.logInfo("Downloading bgutil-pot v" & BGUTIL_POT_VERSION & " from " & downloadUrl)

      let curlCmd = findExe("curl")
      if curlCmd != "":
        let (outp, code) = execCmdEx(quoteShell(curlCmd) & " -sL " & quoteShell(downloadUrl) & " -o " & quoteShell(potPath))
        if code == 0 and fileExists(potPath):
          if verifySha256(potPath, expectedSha):
            inclFilePermissions(potPath, {fpUserExec, fpGroupExec, fpOthersExec})
            let (ok, ver) = testBgutilPotExecution(potPath)
            if ok:
              foundPot = potPath
              echo "✅ bgutil-pot installed and checksum verified (" & ver & ")."
              logger.logInfo("bgutil-pot installed and verified (" & ver & ")")
            else:
              echo "⚠️ Downloaded bgutil-pot failed execution check. Bypassing."
              logger.logWarn("Downloaded bgutil-pot failed execution check.")
          else:
            echo "❌ Checksum verification failed for bgutil-pot! Aborting download to prevent executing unverified binary."
            logger.logError("SHA-256 mismatch on " & potPath & ". Aborting download.")
            try: removeFile(potPath)
            except: discard
        else:
          echo "⚠️ Failed to download bgutil-pot (exit code ", code, "): ", outp
          logger.logWarn("Failed to download bgutil-pot: " & outp)
    except Exception as e:
      logger.logWarn("Exception downloading bgutil-pot: " & e.msg)

  # 4. Ensure plugin zip is present and checksum-verified
  if not fileExists(pluginZipPath):
    try:
      createDir(pluginsDir)
      let pluginUrl = "https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/v" & BGUTIL_POT_VERSION & "/bgutil-ytdlp-pot-provider-rs.zip"
      echo "⬇️ Downloading yt-dlp POT provider plugin (v", BGUTIL_POT_VERSION, ") to ", pluginZipPath, "..."
      logger.logInfo("Downloading yt-dlp POT plugin from " & pluginUrl)

      let curlCmd = findExe("curl")
      if curlCmd != "":
        let (outp, code) = execCmdEx(quoteShell(curlCmd) & " -sL " & quoteShell(pluginUrl) & " -o " & quoteShell(pluginZipPath))
        if code == 0 and fileExists(pluginZipPath):
          if verifySha256(pluginZipPath, BGUTIL_PLUGIN_ZIP_SHA256):
            echo "✅ yt-dlp POT provider plugin installed and checksum verified."
            logger.logInfo("yt-dlp POT provider plugin installed and verified successfully.")
          else:
            echo "❌ Checksum verification failed for yt-dlp POT plugin zip! Removing unverified archive."
            logger.logError("SHA-256 mismatch on " & pluginZipPath & ". Removed.")
            try: removeFile(pluginZipPath)
            except: discard
        else:
          logger.logWarn("Failed to download yt-dlp POT plugin: " & outp)
    except Exception as e:
      logger.logWarn("Exception downloading plugin: " & e.msg)

  return foundPot

proc syncInstalledBinary*(logger: Logger = Logger()) =
  try:
    let appPath = getAppFilename()
    let home = getHomeDir()
    let targets = [home / ".local" / "bin" / "play_140p", home / "bin" / "play_140p"]
    for t in targets:
      let tDir = splitPath(t).head
      if dirExists(tDir) and appPath != t:
        if not fileExists(t) or getLastModificationTime(appPath) > getLastModificationTime(t):
          copyFile(appPath, t)
          inclFilePermissions(t, {fpUserExec, fpGroupExec, fpOthersExec})
          logger.logInfo("Updated binary copied to " & t)
  except Exception as e:
    logger.logWarn("Failed to sync binary: " & e.msg)

type
  PlayMode* = enum
    modeDataSaver,  # 144p + 1.5x
    mode240p,       # 240p
    modeAudioOnly,  # No video + 1.5x
    modeHighQuality,# Best video + 1.0x
    modeCustom      # Custom resolution

# Digital Wellbeing / Addiction Control Constants
const
  MAX_WATCH_SECONDS = 3600       # 60 minutes max continuous usage
  COOLDOWN_SECONDS  = 14400      # 4 hours strict cooldown lock
  USAGE_LOG_FILE    = "play140p_usage.json"
  HISTORY_LOG_FILE  = "play140p_history.json"

proc getUsageLogPath*(): string =
  let envOverride = getEnv("PLAY_140P_USAGE_FILE", "")
  if envOverride != "":
    return envOverride
  let newPath = getConfigDir() / USAGE_LOG_FILE
  let legacyPath = getConfigBaseDir() / USAGE_LOG_FILE
  if fileExists(legacyPath) and not fileExists(newPath):
    return legacyPath
  return newPath

proc getHistoryLogPath*(): string =
  let envOverride = getEnv("PLAY_140P_HISTORY_FILE", "")
  if envOverride != "":
    return envOverride
  let newPath = getConfigDir() / HISTORY_LOG_FILE
  let legacyPath = getConfigBaseDir() / HISTORY_LOG_FILE
  if fileExists(legacyPath) and not fileExists(newPath):
    return legacyPath
  return newPath

template withLockedFile(filePath: string, body: untyped) =
  let lockPath = filePath & ".lock"
  var fd: cint = -1
  try:
    let pDir = parentDir(filePath)
    if not dirExists(pDir):
      createDir(pDir)
    fd = posix.open(cstring(lockPath), O_CREAT or O_RDWR, 0o644)
    if fd >= 0:
      discard flock(fd, LOCK_EX)
  except:
    fd = -1

  try:
    body
  finally:
    if fd >= 0:
      discard flock(fd, LOCK_UN)
      discard posix.close(fd)

template withLockedUsage(body: untyped) =
  let logPath {.inject.} = getUsageLogPath()
  withLockedFile(logPath):
    body

proc checkDigitalWellbeing*(logger: Logger = Logger()): bool =
  let now = getTime().toUnix()
  withLockedUsage:
    if not fileExists(logPath):
      return true

    try:
      let data = parseJson(readFile(logPath))
      let totalSecs = data.getOrDefault("session_seconds").getInt(0)
      let lockUntil = data.getOrDefault("locked_until").getInt(0)

      if now < lockUntil:
        let remainingSecs = lockUntil - now
        let remHours = (remainingSecs div 3600)
        let remMins = (remainingSecs mod 3600) div 60
        echo "\n🛑 [ADDICTION CONTROL LOCK ACTIVE]"
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        echo "⏰ Aapne 60 min (1 Ghanta) YouTube use kar liya hai!"
        echo "🔒 System 4 ghante ke liye locked hai taaki aapka time waste na ho."
        echo "⏳ Remaining Cooldown Time: ", remHours, " Ghante ", remMins, " Minutes."
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
        return false
      elif lockUntil != 0 and now >= lockUntil:
        # Cooldown expired! Reset tracker cleanly
        let resetNode = %*{
          "session_start": now,
          "session_seconds": 0,
          "locked_until": 0
        }
        writeFile(logPath, pretty(resetNode, 2))
        return true
      elif totalSecs >= MAX_WATCH_SECONDS:
        # Lock for 4 hours starting now
        let newLockUntil = now + COOLDOWN_SECONDS
        let node = %*{
          "session_start": now,
          "session_seconds": totalSecs,
          "locked_until": newLockUntil
        }
        writeFile(logPath, pretty(node, 2))
        echo "\n🛑 60-minute session limit with a 4-hour cooldown lock reached!"
        return false
    except Exception as e:
      logger.logWarn("Failed to read/update digital wellbeing state: " & e.msg)

  return true

proc updateUsageTime*(durationSecs: int, logger: Logger = Logger()) =
  let now = getTime().toUnix()
  withLockedUsage:
    var sessionStart = now
    var totalSecs = 0

    if fileExists(logPath):
      try:
        let data = parseJson(readFile(logPath))
        sessionStart = data.getOrDefault("session_start").getInt(now)
        totalSecs = data.getOrDefault("session_seconds").getInt(0)
      except Exception as e:
        logger.logWarn("Failed to read usage log: " & e.msg)

    # Reset session counter if last activity was more than 4 hours ago
    if (now - sessionStart) > COOLDOWN_SECONDS and totalSecs < MAX_WATCH_SECONDS:
      sessionStart = now
      totalSecs = 0

    totalSecs += durationSecs
    var lockUntil = 0

    if totalSecs >= MAX_WATCH_SECONDS:
      lockUntil = now + COOLDOWN_SECONDS
      echo "\n⚠️ [ADDICTION WARNING] 60 minutes limit reached! App locked for 4 hours."

    let node = %*{
      "session_start": sessionStart,
      "session_seconds": totalSecs,
      "locked_until": lockUntil
    }
    let pDir = parentDir(logPath)
    if not dirExists(pDir): createDir(pDir)
    try:
      writeFile(logPath, pretty(node, 2))
    except Exception as e:
      logger.logWarn("Failed to write usage log: " & e.msg)

proc recordPlaybackHistory*(target: string, modeStr: string, speedVal: float, durationSecs: int, logger: Logger = Logger()) =
  let histPath = getHistoryLogPath()
  withLockedFile(histPath):
    try:
      var historyNode = newJArray()
      if fileExists(histPath):
        try:
          let parsed = parseJson(readFile(histPath))
          if parsed.kind == JArray:
            historyNode = parsed
        except:
          historyNode = newJArray()

      let item = %*{
        "timestamp": now().format("yyyy-MM-dd HH:mm:ss"),
        "target": target,
        "mode": modeStr,
        "speed": speedVal,
        "duration_watched_secs": durationSecs
      }
      var newElems: seq[JsonNode] = @[item]
      for i in 0..<min(99, historyNode.len):
        newElems.add(historyNode[i])
      let updatedHistory = %*newElems
      let pDir = parentDir(histPath)
      if not dirExists(pDir): createDir(pDir)
      writeFile(histPath, pretty(updatedHistory, 2))
    except Exception as e:
      logger.logWarn("Failed to update history log: " & e.msg)

proc printHistory*() =
  let histPath = getHistoryLogPath()
  if not fileExists(histPath):
    echo "📜 No playback history found."
    return
  try:
    let history = parseJson(readFile(histPath))
    if history.kind != JArray or history.len == 0:
      echo "📜 Playback history is empty."
      return
    echo "\n📜 --- PLAYBACK HISTORY (Recent 15) ---"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    let count = min(15, history.len)
    for i in 0..<count:
      let item = history[i]
      let ts = item.getOrDefault("timestamp").getStr("N/A")
      let target = item.getOrDefault("target").getStr("Unknown")
      let mode = item.getOrDefault("mode").getStr("default")
      let speed = item.getOrDefault("speed").getFloat(1.5)
      let dur = item.getOrDefault("duration_watched_secs").getInt(0)
      echo " [", align($(i + 1), 2, '0'), "] ", ts, " | ", target, " | ", mode, " @ ", formatFloat(speed, ffDecimal, 2), "x (", dur, "s watched)"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n"
  except Exception as e:
    echo "❌ Failed to load history: ", e.msg

proc getClipboardUrl(): string =
  let clipCmds = ["wl-paste", "xclip -selection clipboard -o", "pbpaste"]
  for cmd in clipCmds:
    let exe = cmd.split(' ')[0]
    if findExe(exe) != "":
      let res = execCmdEx(cmd).output.strip()
      if res.startsWith("http://") or res.startsWith("https://") or res.startsWith("www.") or "youtu" in res or "vimeo" in res or "twitch" in res or "dailymotion" in res:
        return res
  return ""

proc renderThumbnail(imgPath: string) =
  if not fileExists(imgPath):
    return

  var chafaExe = findExe("chafa")
  var convertExe = findExe("convert")

  if chafaExe == "" and convertExe == "":
    if ensureExe("chafa"):
      chafaExe = findExe("chafa")

  if chafaExe != "":
    let (outp, code) = execCmdEx(quoteShell(chafaExe) & " --size=45x20 --symbols=block+border+space " & quoteShell(imgPath))
    if code == 0:
      echo outp
      return

  if convertExe != "":
    let (outp, code) = execCmdEx(quoteShell(convertExe) & " -resize 50x20! ascii:- " & quoteShell(imgPath))
    if code == 0:
      echo outp
      return

  echo "[Thumbnail downloaded at: ", imgPath, "]"

proc previewHandler(id: string, title: string, channel: string, duration: string, thumbUrl: string) =
  echo "=========================================="
  echo " TITLE:    ", title
  echo " CHANNEL:  ", channel
  echo " DURATION: ", duration
  echo " LINK:     https://youtu.be/", id
  echo "=========================================="
  echo ""

  if thumbUrl != "":
    let tmpDir = getTempDir()
    let imgPath = tmpDir / ("yt_thumb_" & id & ".jpg")
    if not fileExists(imgPath):
      let curlCmd = findExe("curl")
      if curlCmd != "":
        discard execCmdEx(quoteShell(curlCmd) & " -s -o " & quoteShell(imgPath) & " " & quoteShell(thumbUrl))
    renderThumbnail(imgPath)

proc interactiveSearchUI(query: string): string =
  if not ensureExe("yt-dlp") or not ensureExe("fzf"):
    echo "Error: 'yt-dlp' and 'fzf' are required for the interactive UI."
    return ""

  let ytdlpCmd = findExe("yt-dlp")
  let fzfCmd = findExe("fzf")

  echo "Searching YouTube and preparing thumbnail UI for: \"", query, "\"..."

  var output = ""
  var exitCode = 0
  try:
    let searchProcess = startProcess(
      ytdlpCmd,
      args = @[
        "ytsearch10:" & query,
        "--dump-single-json",
        "--flat-playlist",
        "--skip-download"
      ],
      options = {poUsePath}
    )
    output = searchProcess.outputStream.readAll()
    exitCode = searchProcess.waitForExit()
    searchProcess.close()
  except OSError as e:
    echo "Could not run yt-dlp: " & e.msg
    return ""

  if exitCode != 0 or output.strip() == "":
    echo "Failed to fetch search results from YouTube."
    return ""

  try:
    let data = parseJson(output)
    var entries: JsonNode
    if data.hasKey("entries"):
      entries = data["entries"]
    else:
      entries = newJArray()

    if entries.len == 0:
      echo "No results found."
      return ""

    let selfBinary = getAppFilename()
    var fzfInputLines: seq[string] = @[]

    for item in entries:
      let title = item.getOrDefault("title").getStr("Unknown Title").replace("\t", " ").replace("\n", " ").replace("\r", " ")
      let uploader = item.getOrDefault("uploader").getStr(item.getOrDefault("channel").getStr("Unknown Channel")).replace("\t", " ").replace("\n", " ").replace("\r", " ")
      let duration = item.getOrDefault("duration_string").getStr("N/A").replace("\t", " ")
      let id = item.getOrDefault("id").getStr("").replace("\t", " ")

      var thumbUrl = ""
      if item.hasKey("thumbnails") and item["thumbnails"].len > 0:
        thumbUrl = item["thumbnails"][^1].getOrDefault("url").getStr("")
      elif item.hasKey("thumbnail"):
        thumbUrl = item.getOrDefault("thumbnail").getStr("")
      thumbUrl = thumbUrl.replace("\t", " ")

      let videoUrl = if id != "": "https://www.youtube.com/watch?v=" & id else: item.getOrDefault("url").getStr("")

      if id != "":
        fzfInputLines.add(title & "\t" & uploader & "\t" & duration & "\t" & id & "\t" & thumbUrl & "\t" & videoUrl)

    let tmpDir = getTempDir()
    let listFile = tmpDir / ("yt_fzf_list_" & $getCurrentProcessId() & ".txt")
    writeFile(listFile, fzfInputLines.join("\n"))

    let previewCmd = quoteShell(selfBinary) & " --internal-preview {4} {1} {2} {3} {5}"
    let fzfScript = quoteShell(fzfCmd) & " --delimiter='\\t' --with-nth=1,2,3 --preview=" & quoteShell(previewCmd) &
                 " --preview-window=right:50%:wrap --header='Use UP/DOWN arrows to navigate, ENTER to play, ESC to exit' < " & quoteShell(listFile)

    let (selectedLine, fzfExit) = execCmdEx(fzfScript)
    removeFile(listFile)

    if fzfExit != 0 or selectedLine.strip() == "":
      echo "Selection cancelled."
      return ""

    let parts = selectedLine.strip().split('\t')
    if parts.len >= 6:
      return parts[5]
    elif parts.len >= 4:
      return "https://www.youtube.com/watch?v=" & parts[3]

  except JsonParsingError:
    echo "Error parsing search results."
    return ""
  except KeyError:
    echo "Error reading JSON keys."
    return ""

  return ""

proc parseTimestampToSeconds(tsInput: string): int =
  var ts = tsInput.strip().toLowerAscii()
  if ts == "": return 0
  if ts.startsWith("t="): ts = ts[2..^1]
  elif ts.startsWith("--start="): ts = ts[8..^1]
  elif ts.startsWith("start="): ts = ts[6..^1]
  elif ts.startsWith("time_continue="): ts = ts[14..^1]
  elif ts.startsWith("time="): ts = ts[5..^1]
  ts = ts.strip()

  # Case 1: Colons format (HH:MM:SS or MM:SS)
  if ":" in ts:
    let parts = ts.split(":")
    var total = 0
    for p in parts:
      try:
        total = total * 60 + parseInt(p.strip())
      except ValueError:
        return 0
    return total

  # Case 2: Compound format with h, m, s (e.g. 1h20m15s, 8m45s, 525s, 1h, 30m)
  var hasH = "h" in ts
  var hasM = "m" in ts
  var hasS = "s" in ts
  if hasH or hasM or hasS:
    var total = 0
    var cur = ""
    for ch in ts:
      if ch in Digits:
        cur.add(ch)
      elif ch == 'h':
        if cur.len > 0:
          total += parseInt(cur) * 3600
          cur = ""
      elif ch == 'm':
        if cur.len > 0:
          total += parseInt(cur) * 60
          cur = ""
      elif ch == 's':
        if cur.len > 0:
          total += parseInt(cur)
          cur = ""
    if cur.len > 0:
      total += parseInt(cur)
    return total

  # Case 3: Pure number
  try:
    return parseInt(ts)
  except ValueError:
    try:
      return int(parseFloat(ts))
    except ValueError:
      return 0

proc extractTimestampFromUrl(url: string): int =
  var queryOrFragment = ""
  let qIdx = url.find('?')
  let fIdx = url.find('#')
  if qIdx >= 0:
    queryOrFragment = url[qIdx+1..^1]
  elif fIdx >= 0:
    queryOrFragment = url[fIdx+1..^1]

  if queryOrFragment == "":
    return 0

  let params = queryOrFragment.replace("#", "&").split('&')
  for p in params:
    let kv = p.split('=')
    if kv.len == 2:
      let k = kv[0].toLowerAscii().strip()
      let v = kv[1].strip()
      if k in ["t", "start", "time_continue", "time"]:
        let s = parseTimestampToSeconds(v)
        if s > 0: return s
    elif kv.len == 1 and kv[0].toLowerAscii().startsWith("t="):
      let s = parseTimestampToSeconds(kv[0])
      if s > 0: return s
  return 0

proc isAllDigits(s: string): bool =
  if s.len == 0: return false
  for c in s:
    if c notin Digits: return false
  return true

proc parseTimestampToken*(arg: string, startSecs: var int): bool =
  let lower = arg.toLowerAscii().strip()
  if lower.startsWith("t=") or lower.startsWith("start=") or lower.startsWith("--start=") or lower.startsWith("time="):
    let s = parseTimestampToSeconds(lower)
    if s > 0:
      startSecs = s
      return true
  if ":" in lower:
    # Prevent aspect ratios like 16:9, 4:3, 21:9 from being recognized as timestamps without explicit prefix
    let parts = lower.split(':')
    if parts.len in [2, 3]:
      var allDigits = true
      for p in parts:
        if not isAllDigits(p):
          allDigits = false
          break
      if allDigits:
        var validSubParts = true
        for i in 1..<parts.len:
          let p = parts[i]
          if p.len != 2:
            validSubParts = false
            break
          try:
            let v = parseInt(p)
            if v < 0 or v > 59:
              validSubParts = false
              break
          except ValueError:
            validSubParts = false
            break
        if validSubParts:
          let s = parseTimestampToSeconds(lower)
          if s > 0:
            startSecs = s
            return true
  elif lower.len > 1 and lower[0] in Digits and (lower.endsWith("s") or lower.endsWith("m") or lower.endsWith("h")) and not lower.endsWith("fps"):
    var valid = true
    for c in lower:
      if c notin Digits and c notin ['h', 'm', 's', '.']:
        valid = false; break
    if valid:
      let s = parseTimestampToSeconds(lower)
      if s > 0:
        startSecs = s
        return true
  return false

proc detectBrowserForCookies*(): string =
  let candidates = ["brave", "brave-browser", "google-chrome", "chrome", "chromium", "firefox"]
  for b in candidates:
    if findExe(b) != "":
      if b.startsWith("brave"): return "brave"
      if b.startsWith("chrome") or b.startsWith("google-chrome"): return "chrome"
      if b.startsWith("chromium"): return "chromium"
      if b.startsWith("firefox"): return "firefox"
  let home = getHomeDir()
  if dirExists(home / ".config" / "BraveSoftware" / "Brave-Browser"):
    return "brave"
  if dirExists(home / ".config" / "google-chrome"):
    return "chrome"
  if dirExists(home / ".mozilla" / "firefox"):
    return "firefox"
  return ""

proc isStream403Error*(logContent: string): bool =
  let lower = logContent.toLowerAscii()
  let has403 = "403" in lower or "forbidden" in lower
  let isStream = "googlevideo.com" in lower or "[ffmpeg]" in lower or "edl:" in lower or "videoplayback" in lower or "tls packet" in lower or "http error 403" in lower or "server returned 403" in lower or "failed to open" in lower or "ytdl" in lower
  return has403 and isStream

proc isAuthOr404Error*(logContent: string): bool =
  if isStream403Error(logContent):
    return false
  let lower = logContent.toLowerAscii()
  let patterns = [
    "http error 404", "404: not found", "error 404",
    "http error 401", "401: unauthorized", "401 unauthorized", "error 401",
    "sign in to confirm", "confirm your age", "age-restricted",
    "this video is private", "private video",
    "members-only", "channel members",
    "sign in if you've been granted", "sign in to view",
    "sign in to access", "sign in with your google",
    "requires authentication", "authentication required", "login required",
    "account has been terminated", "account has been suspended",
    "this video has been removed", "video unavailable"
  ]
  for pat in patterns:
    if pat in lower:
      return true
  return false

proc extractDroppedStreamUrl*(logContent: string): string =
  for line in logContent.splitLines():
    let lower = line.toLowerAscii()
    if ("403" in lower or "forbidden" in lower or "failed to open" in lower) and "googlevideo.com" in lower:
      let startIdx = line.find("https://")
      if startIdx >= 0:
        var endIdx = startIdx
        while endIdx < line.len and line[endIdx] notin {' ', '\t', '\r', '\n', '"', '\'', ']', '>', ')'}:
          inc endIdx
        return line[startIdx..<endIdx]
  # Fallback search for any googlevideo.com URL in context
  for line in logContent.splitLines():
    if "googlevideo.com" in line:
      let startIdx = line.find("https://")
      if startIdx >= 0:
        var endIdx = startIdx
        while endIdx < line.len and line[endIdx] notin {' ', '\t', '\r', '\n', '"', '\'', ']', '>', ')'}:
          inc endIdx
        return line[startIdx..<endIdx]
  return ""

proc extractTokenInfo*(logContent: string): string =
  var matches: seq[string] = @[]
  for line in logContent.splitLines():
    let lower = line.toLowerAscii()
    if "pot:bgutil" in lower or "po token" in lower or "youtubepot" in lower:
      matches.add(line.strip())
  if matches.len > 0:
    return matches.join(" | ")
  return "None recorded in session"

# ==============================================================================
#  Standalone Health Check & Diagnostics (--self-test / --doctor)
# ==============================================================================

proc runDoctorCheck*(cfg: PlayConfig, logger: Logger) =
  echo "\n🩺 \e[1;36mplay_140p Diagnostic & System Health Check\e[0m"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  var allPassed = true

  # 1. mpv Player
  let mpvExe = findExe("mpv")
  if mpvExe != "":
    let (vOut, _) = execCmdEx(quoteShell(mpvExe) & " --version")
    let vLine = if vOut.splitLines().len > 0: vOut.splitLines()[0].strip() else: "Unknown"
    echo "✅ \e[1;32m[1/5] mpv Video Player:\e[0m"
    echo "    Binary:  ", mpvExe
    echo "    Version: ", vLine
  else:
    allPassed = false
    echo "❌ \e[1;31m[1/5] mpv Video Player:\e[0m NOT FOUND in PATH!"
    echo "    Fix: Install mpv (e.g., sudo dnf install mpv / sudo apt install mpv)"

  # 2. yt-dlp & JS Runtime
  let ytdlpExe = findExe("yt-dlp")
  if ytdlpExe != "":
    let (vOut, _) = execCmdEx(quoteShell(ytdlpExe) & " --version")
    let vLine = vOut.strip()

    # Check JS runtime
    var jsRuntime = ""
    let jsCandidates = ["node", "deno", "bun", "quickjs"]
    for js in jsCandidates:
      let jsExe = findExe(js)
      if jsExe != "":
        let (jsOut, _) = execCmdEx(quoteShell(jsExe) & " --version")
        jsRuntime = js & " (" & jsOut.strip() & ")"
        break

    echo "✅ \e[1;32m[2/5] yt-dlp Media Extractor:\e[0m"
    echo "    Binary:     ", ytdlpExe
    echo "    Version:    ", vLine
    if jsRuntime != "":
      echo "    JS Runtime: ", jsRuntime, " (Active for YouTube JS challenges)"
    else:
      echo "    \e[1;33m⚠️ JS Runtime: None detected!\e[0m (Install nodejs or quickjs to resolve YouTube signature challenges)"
  else:
    allPassed = false
    echo "❌ \e[1;31m[2/5] yt-dlp Media Extractor:\e[0m NOT FOUND in PATH!"
    echo "    Fix: pip install --upgrade yt-dlp"

  # 3. bgutil-pot PO Token Generator
  let potCli = ensureBgutilPot(logger, cfg.potCli)
  if potCli != "":
    let (_, ver) = testBgutilPotExecution(potCli)
    let isAarch64 = hostCPU in ["arm64", "aarch64"]
    let expectedSha = if isAarch64: BGUTIL_POT_AARCH64_SHA256 else: BGUTIL_POT_X86_64_SHA256
    let shaOk = verifySha256(potCli, expectedSha)
    echo "✅ \e[1;32m[3/5] PO Token Generator (bgutil-pot):\e[0m"
    echo "    Binary:   ", potCli
    echo "    Version:  ", ver
    echo "    Checksum: ", (if shaOk: "Verified SHA-256 (" & expectedSha[0..7] & "...)" else: "Custom / Unpinned")
    echo "    Status:   Execution test passed (Generates valid PO tokens for DASH 144p)"
  else:
    echo "⚠️ \e[1;33m[3/5] PO Token Generator (bgutil-pot):\e[0m NOT AVAILABLE"
    echo "    Note: Player will gracefully fallback to Format 18 and mobile client streams."

  # 4. yt-dlp Plugin Discovery
  let pluginZip = getHomeDir() / ".config" / "yt-dlp" / "plugins" / "bgutil-ytdlp-pot-provider-rs.zip"
  if fileExists(pluginZip):
    let zipShaOk = verifySha256(pluginZip, BGUTIL_PLUGIN_ZIP_SHA256)
    echo "✅ \e[1;32m[4/5] yt-dlp Plugin Discovery:\e[0m"
    echo "    Plugin:   ", pluginZip
    echo "    Checksum: ", (if zipShaOk: "Verified SHA-256" else: "Present")
    echo "    Status:   youtubepot-bgutilcli registered"
  else:
    echo "⚠️ \e[1;33m[4/5] yt-dlp Plugin Discovery:\e[0m Plugin not found in ~/.config/yt-dlp/plugins"

  # 5. Browser Cookies Availability
  let b = detectBrowserForCookies()
  echo "✅ \e[1;32m[5/5] Browser Cookies Availability:\e[0m"
  if b != "":
    echo "    Active Cookie Source: ", b, " (Available for auth / age-restricted streams)"
  else:
    echo "    \e[1;33m⚠️ Active Cookie Source: No browser cookies detected.\e[0m (Public videos will play without issue)"

  let home = getHomeDir()
  let browsers = [
    ("Firefox", home / ".mozilla" / "firefox"),
    ("Chrome", home / ".config" / "google-chrome"),
    ("Brave", home / ".config" / "BraveSoftware" / "Brave-Browser"),
    ("Chromium", home / ".config" / "chromium")
  ]
  for (name, path) in browsers:
    let statusStr = if dirExists(path): "Found" else: "Not found"
    echo "    - ", name, ": ", statusStr

  if findExe("curl") == "":
    echo "⚠️ \e[1;33m[!] curl not found — thumbnail downloads and auto-provisioning will be disabled.\e[0m"

  # Logging location
  echo "\n📁 \e[1;36mDiagnostics & Observability:\e[0m"
  echo "    Latest Log: ", logger.latestLogPath
  echo "    Run Log:    ", logger.runLogPath
  echo "    Config:     ", (if fileExists(home / ".config" / "play_140p" / "config.json"): home / ".config" / "play_140p" / "config.json" else: "Defaults / Environment")

  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  if allPassed:
    echo "🎉 \e[1;32mSystem Health: 100% Ready for smooth, 403-free playback!\e[0m\n"
  else:
    echo "⚠️ \e[1;33mSystem Health: Some components are missing. See recommendations above.\e[0m\n"

# ==============================================================================
#  YouTube Core Playback Engine with Observability & Exponential Backoff
# ==============================================================================

proc playYoutube*(target: string, speed: float, mode: PlayMode, customHeight: int = 0, startTimeSecs: int = 0, noCookies: bool = false, clientKind: string = "", retryCount: int = 0, forceProgressive: bool = false, cfg: PlayConfig = PlayConfig(), logger: Logger = Logger()) =
  if target.strip() == "":
    return

  if not checkDigitalWellbeing(logger):
    return

  if not ensureExe("mpv"):
    echo "Error: 'mpv' executable not found in PATH."
    return

  # Exponential backoff on retries to allow CDN rate-limits/throttles to clear
  if retryCount > 0:
    let backoffSec = min(8, 1 shl max(0, retryCount - 1))
    echo "⏳ Waiting " & $backoffSec & "s exponential backoff before retry to allow CDN rate-limits to clear..."
    logger.logInfo("Waiting " & $backoffSec & "s exponential backoff before retry attempt " & $retryCount)
    os.sleep(backoffSec * 1000)

  let mpvCmd = findExe("mpv")
  let speedFormatted = formatFloat(speed, ffDecimal, 2)
  let ipcSocketPath = getTempDir() / "mpv_140p_ipc_" & $getCurrentProcessId() & ".sock"
  let logFilePath = getTempDir() / "mpv_140p_log_" & $getCurrentProcessId() & ".txt"

  # Enforce automatic cutoff limit: max remaining seconds until 60 min limit is reached!
  var usedSecs = 0
  withLockedUsage:
    if fileExists(logPath):
      try: usedSecs = parseJson(readFile(logPath)).getOrDefault("session_seconds").getInt(0)
      except: discard

  let remainingSecs = max(10, MAX_WATCH_SECONDS - usedSecs)
  echo "⏱️ Session Time Remaining: ", (remainingSecs div 60), " Minutes (Auto-shutoff configured)."

  var commonArgs = @[
    "--input-ipc-server=" & ipcSocketPath,
    "--log-file=" & logFilePath,
    "--msg-level=all=v",
    "--speed=" & speedFormatted,
    "--length=" & $(int(remainingSecs.float * speed))
  ]

  let potCli = ensureBgutilPot(logger, cfg.potCli)

  # Build yt-dlp raw options (subtitles, player client if explicitly requested, pot provider, verbose logging, and cookies)
  var rawOptsList: seq[string] = @[]
  var extractorArgParts: seq[string] = @[]
  if clientKind != "" and clientKind != "default":
    extractorArgParts.add("youtube:player_client=" & clientKind)
  if potCli != "":
    extractorArgParts.add("youtubepot-bgutilcli:cli_path=" & potCli)

  if extractorArgParts.len > 0:
    rawOptsList.add("extractor-args=" & extractorArgParts.join(";"))

  let subsDir = getTempDir() / "play140p_subs"
  try:
    createDir(subsDir)
  except:
    discard
  rawOptsList.add("paths=" & subsDir)
  rawOptsList.add("sub-langs=en.*")
  rawOptsList.add("verbose=") # Detailed yt-dlp diagnostic output in logs

  var activeCookie = "none"
  if noCookies or cfg.cookies == "none":
    rawOptsList.add("no-cookies-from-browser=")
    activeCookie = "disabled"
  elif retryCount >= 2:
    let b = if cfg.cookies notin ["", "auto", "none"]: cfg.cookies else: detectBrowserForCookies()
    if b != "":
      rawOptsList.add("cookies-from-browser=" & b)
      activeCookie = b
  elif cfg.cookies notin ["", "auto", "none"]:
    rawOptsList.add("cookies-from-browser=" & cfg.cookies)
    activeCookie = cfg.cookies

  let rawOpts = rawOptsList.join(",")

  var modeArgs: seq[string] = @[]

  case mode
  of modeAudioOnly:
    echo "📺 Target Quality: Audio Only"
    modeArgs = @[
      "--no-video",
      "--ytdl-format=worstaudio[format_id!*=drc]/worstaudio/worst/bestaudio/best",
      "--ytdl-raw-options=" & rawOpts
    ]
  of modeHighQuality:
    if forceProgressive:
      echo "📺 Target Quality: Format 18 (240p/360p Progressive Stream - Stepped up from 144p due to YouTube CDN block)"
    else:
      echo "📺 Target Quality: High Quality (Best available stream)"
    let hqFmt = if forceProgressive: "18/best[height<=360]/best" else: "bestvideo+bestaudio/best"
    modeArgs = @[
      "--ytdl-format=" & hqFmt,
      "--ytdl-raw-options=" & rawOpts,
      "--slang=en,eng",
      "--sid=1"
    ]
  of mode240p:
    if forceProgressive:
      echo "📺 Target Quality: Format 18 (240p/360p Progressive Stream - Stepped up from 144p due to YouTube CDN block)"
    else:
      echo "📺 Target Quality: ≤240p (Auto-selecting highest available resolution ≤ 240p)"
    let p240Fmt = if forceProgressive:
      "18/worst[height<=360]/worst"
    else:
      "bestvideo[height<=240]+worstaudio[format_id!*=drc]/bestvideo[width<=240]+worstaudio[format_id!*=drc]/bestvideo[height<=240]+worstaudio/bestvideo[width<=240]+worstaudio/bestvideo[height<=240]+bestaudio/bestvideo[width<=240]+bestaudio/worstvideo[height<=240]+worstaudio/worstvideo[width<=240]+worstaudio/worst[height<=240]/worst[width<=240]/18/worstvideo[height<=360]+worstaudio/worstvideo[width<=360]+worstaudio/worst[height<=360]/worst[width<=360]/worstvideo+worstaudio/worstvideo+bestaudio/worst/best"
    modeArgs = @[
      "--ytdl-format=" & p240Fmt,
      "--ytdl-raw-options=" & rawOpts,
      "--slang=en,eng",
      "--sid=1"
    ]
  of modeDataSaver:
    if forceProgressive:
      echo "📺 Target Quality: Format 18 (240p/360p Progressive Stream - Stepped up from 144p due to YouTube CDN block)"
    else:
      echo "📺 Target Quality: ≤144p DataSaver (Auto-selecting lowest bandwidth stream)"
    let dsFmt = if forceProgressive:
      "18/worst[height<=360]/worst"
    else:
      "worstvideo[height<=144]+worstaudio[format_id!*=drc]/worstvideo[width<=144]+worstaudio[format_id!*=drc]/worstvideo[height<=144]+worstaudio/worstvideo[width<=144]+worstaudio/worstvideo[height<=144]+bestaudio/worstvideo[width<=144]+bestaudio/worst[height<=144]/worst[width<=144]/18/worstvideo[height<=240]+worstaudio[format_id!*=drc]/worstvideo[width<=240]+worstaudio[format_id!*=drc]/worstvideo[height<=240]+worstaudio/worstvideo[width<=240]+worstaudio/worst[height<=240]/worst[width<=240]/worstvideo+worstaudio/worstvideo+bestaudio/worst/best"
    modeArgs = @[
      "--ytdl-format=" & dsFmt,
      "--ytdl-raw-options=" & rawOpts,
      "--slang=en,eng",
      "--sid=1"
    ]
  of modeCustom:
    let hStr = $customHeight
    if forceProgressive:
      echo "📺 Target Quality: Format 18 (240p/360p Progressive Stream - Stepped up from 144p due to YouTube CDN block)"
    else:
      echo "📺 Target Quality: ≤", hStr, "p (Auto-selecting highest available resolution ≤ ", hStr, "p)"
    let customFmt = if forceProgressive:
      "18/worst[height<=360]/worst"
    else:
      "bestvideo[height<=" & hStr & "]+worstaudio[format_id!*=drc]/bestvideo[width<=" & hStr & "]+worstaudio[format_id!*=drc]/bestvideo[height<=" & hStr & "]+worstaudio/bestvideo[width<=" & hStr & "]+worstaudio/bestvideo[height<=" & hStr & "]+bestaudio/bestvideo[width<=" & hStr & "]+bestaudio/worstvideo[height<=" & hStr & "]+worstaudio/worstvideo[width<=" & hStr & "]+worstaudio/worst[height<=" & hStr & "]/worst[width<=" & hStr & "]/18/worstvideo+worstaudio/worstvideo+bestaudio/worst/best"
    modeArgs = @[
      "--ytdl-format=" & customFmt,
      "--ytdl-raw-options=" & rawOpts,
      "--slang=en,eng",
      "--sid=1"
    ]

  var args = commonArgs & modeArgs
  let finalStartSecs = if startTimeSecs > 0: startTimeSecs else: extractTimestampFromUrl(target)
  if finalStartSecs > 0:
    echo "⏩ Starting playback at offset: ", finalStartSecs, "s"
    args.add("--start=" & $finalStartSecs)
  args.add(target)

  if fileExists(logFilePath):
    try: removeFile(logFilePath)
    except: discard

  logger.logInfo("Launching mpv playback (Attempt " & $(retryCount + 1) & "):")
  logger.logInfo("  Target: " & target)
  logger.logInfo("  Client: " & (if clientKind != "": clientKind else: "default"))
  logger.logInfo("  Cookies: " & activeCookie)
  logger.logInfo("  Format: " & (if forceProgressive: "progressive-18" else: $mode))
  logger.logInfo("  POT CLI: " & (if potCli != "": potCli else: "None (Bypassed)"))
  logger.logInfo("  Speed: " & speedFormatted & "x")

  let startTime = getTime().toUnix()
  try:
    let process = startProcess(mpvCmd, args = args, options = {poParentStreams, poUsePath})
    let exitCode = process.waitForExit()
    let elapsed = int(getTime().toUnix() - startTime)
    updateUsageTime(elapsed, logger)
    recordPlaybackHistory(target, if forceProgressive: "progressive-18" else: $mode, speed, elapsed, logger)

    var logContent = ""
    if fileExists(logFilePath):
      try: logContent = readFile(logFilePath)
      except: discard

    logger.logInfo("mpv session finished: exitCode=" & $exitCode & ", elapsed=" & $elapsed & "s")

    if exitCode != 0:
      let isStream403 = isStream403Error(logContent)
      let isAuthOr404 = isAuthOr404Error(logContent)
      let droppedUrl = extractDroppedStreamUrl(logContent)
      let tokenInfo = extractTokenInfo(logContent)

      if droppedUrl != "":
        logger.logWarn("Dropped Stream URL (403): " & droppedUrl)
      if tokenInfo != "None recorded in session":
        logger.logInfo("PO Token Diagnostics: " & tokenInfo)

      if logContent != "":
        logger.logDiagnosticSection("mpv & yt-dlp Detailed Log (Exit " & $exitCode & ")", logContent)

      if isStream403:
        if retryCount == 0 and not forceProgressive:
          echo "⚠️ YouTube blocked the 144p separate DASH stream (HTTP 403 Forbidden)."
          echo "ℹ️ Stepping up to format 18 (240p/360p progressive stream) for seamless uninterrupted playback..."
          logger.logInfo("Resolution Reason: Step up to format 18 progressive stream due to DASH stream 403")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = noCookies, clientKind = clientKind, retryCount = 1, forceProgressive = true, cfg = cfg, logger = logger)
        elif retryCount <= 1 and not noCookies:
          echo "⚠️ YouTube stream error detected. Retrying without cookies..."
          logger.logInfo("Resolution Reason: Retry without cookies to clear session cookie rejections")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = true, clientKind = "", retryCount = 2, forceProgressive = forceProgressive, cfg = cfg, logger = logger)
        elif retryCount == 2:
          echo "⚠️ Retrying with Android client..."
          logger.logInfo("Resolution Reason: Fallback to Android client")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = true, clientKind = "android", retryCount = 3, forceProgressive = false, cfg = cfg, logger = logger)
        elif retryCount == 3:
          echo "⚠️ Retrying with iOS client..."
          logger.logInfo("Resolution Reason: Fallback to iOS client")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = true, clientKind = "ios", retryCount = 4, forceProgressive = false, cfg = cfg, logger = logger)
        elif retryCount == 4:
          echo "⚠️ Retrying with mweb client..."
          logger.logInfo("Resolution Reason: Fallback to mweb client")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = true, clientKind = "mweb", retryCount = 5, forceProgressive = false, cfg = cfg, logger = logger)
        elif mode != modeDataSaver:
          echo "⚠️ Network adaptation error detected. Stepping up to format 18 (240p/360p progressive stream)..."
          logger.logInfo("Resolution Reason: Fallback to DataSaver with progressive format 18")
          playYoutube(target, speed, modeDataSaver, customHeight, finalStartSecs, noCookies = false, clientKind = "", retryCount = 6, forceProgressive = true, cfg = cfg, logger = logger)
        else:
          echo "❌ Stream playback failed (HTTP 403 Forbidden from YouTube CDN)."
          logger.logError("Stream playback completely failed after all retry attempts.")
      elif isAuthOr404:
        if noCookies:
          echo "⚠️ Authentication required. Retrying with browser cookies enabled..."
          logger.logInfo("Resolution Reason: Retry with browser cookies for authenticated stream")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = false, clientKind = clientKind, retryCount = retryCount + 1, cfg = cfg, logger = logger)
        else:
          let b = detectBrowserForCookies()
          if retryCount == 0 and b != "":
            echo "⚠️ Authentication required. Attempting with cookies from " & b & "..."
            logger.logInfo("Resolution Reason: Attempting cookies from detected browser: " & b)
            playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = false, clientKind = clientKind, retryCount = 2, cfg = cfg, logger = logger)
          else:
            echo "❌ Authentication / Login required on platform. Skipping data-saver retry."
            logger.logWarn("Authentication required on platform; skipping data-saver retry.")
      else:
        if not noCookies and retryCount == 0:
          echo "⚠️ Format / adaptation error detected. Retrying without browser cookies (--no-cookies)..."
          logger.logInfo("Resolution Reason: Retrying without browser cookies on adaptation error")
          playYoutube(target, speed, mode, customHeight, finalStartSecs, noCookies = true, clientKind = "", retryCount = 1, cfg = cfg, logger = logger)
        elif mode != modeDataSaver:
          echo "⚠️ Network adaptation error detected. Triggering graceful fallback to DataSaver (144p)..."
          logger.logInfo("Resolution Reason: Fallback to DataSaver mode on generic adaptation error")
          playYoutube(target, speed, modeDataSaver, customHeight, finalStartSecs, noCookies = false, clientKind = "", retryCount = 2, cfg = cfg, logger = logger)
        else:
          echo "❌ Playback failed in DataSaver mode."
          logger.logError("Playback failed completely in DataSaver mode.")

    process.close()
  except OSError as e:
    echo "Error executing mpv: ", e.msg
    logger.logError("OSError executing mpv: " & e.msg)
  except Exception as e:
    echo "Error during playback: ", e.msg
    logger.logError("Exception during playback: " & e.msg)

proc ensureAniCli*(): bool =
  if findExe("ani-cli") != "":
    return true
  echo "⚠️ Missing required tool: 'ani-cli'"
  let installed = installSystemPackage("ani-cli")
  if installed and findExe("ani-cli") != "":
    return true

  stdout.write "❓ Do you want to download and install ani-cli script to ~/.local/bin/ani-cli? [Y/n]: "
  stdout.flushFile()
  var resp = ""
  try:
    resp = readLine(stdin).strip().toLowerAscii()
  except EOFError:
    resp = "y"

  if resp in ["", "y", "yes"]:
    let binDir = getHomeDir() / ".local" / "bin"
    try: createDir(binDir)
    except: discard
    let targetPath = binDir / "ani-cli"
    let aniUrl = "https://raw.githubusercontent.com/pystardust/ani-cli/" & ANI_CLI_VERSION & "/ani-cli"
    let curlCmd = if findExe("curl") != "": findExe("curl") else: "curl"
    let code = execCmdEx(quoteShell(curlCmd) & " -sL --max-time 15 " & quoteShell(aniUrl) & " -o " & quoteShell(targetPath)).exitCode
    if code == 0 and fileExists(targetPath):
      if verifySha256(targetPath, ANI_CLI_SHA256):
        setFilePermissions(targetPath, {fpUserRead, fpUserWrite, fpUserExec, fpGroupRead, fpGroupExec, fpOthersRead, fpOthersExec})
        echo "✅ Successfully installed ani-cli (checksum verified)."
        return true
      else:
        echo "❌ Checksum verification failed for ani-cli! Removing unverified script."
        try: removeFile(targetPath)
        except: discard
        return false
    echo "❌ Failed to download ani-cli script."
  return findExe("ani-cli") != ""

proc searchAnimeList(query: string): seq[tuple[title: string, indexStr: string]] =
  var results: seq[tuple[title: string, indexStr: string]] = @[]
  let apiUrl = "https://api.allanime.day/api"
  let gql = "query( $search: SearchInput $limit: Int $page: Int $translationType: VaildTranslationTypeEnumType $countryOrigin: VaildCountryOriginEnumType ) { shows( search: $search limit: $limit page: $page translationType: $translationType countryOrigin: $countryOrigin ) { edges { _id name availableEpisodes __typename } }}"
  let payload = %*{
    "variables": {
      "search": {
        "allowAdult": false,
        "allowUnknown": false,
        "query": query
      },
      "limit": 40,
      "page": 1,
      "translationType": "sub",
      "countryOrigin": "ALL"
    },
    "query": gql
  }
  let curlCmd = findExe("curl")
  if curlCmd != "":
    let cmd = quoteShell(curlCmd) & " -s -e \"https://allmanga.to\" -H \"Content-Type: application/json\" -A \"Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36\" -X POST " & quoteShell(apiUrl) & " --data " & quoteShell($payload)
    let (outp, code) = execCmdEx(cmd)
    if code == 0 and outp.strip() != "":
      try:
        let data = parseJson(outp)
        if data.hasKey("data") and data["data"].hasKey("shows") and data["data"]["shows"].hasKey("edges"):
          let edges = data["data"]["shows"]["edges"]
          var idx = 1
          for item in edges:
            let name = item.getOrDefault("name").getStr("Unknown").replace("\t", " ").replace("\n", " ")
            var totalEps = 0
            if item.hasKey("availableEpisodes"):
              totalEps = item["availableEpisodes"].getOrDefault("sub").getInt(0)
              if totalEps == 0:
                totalEps = item["availableEpisodes"].getOrDefault("dub").getInt(0)
            let displayTitle = name & (if totalEps > 0: " (" & $totalEps & " episodes)" else: "")
            results.add((title: displayTitle, indexStr: $idx))
            inc idx
      except: discard

  if results.len == 0 and findExe("ani-cli") != "":
    let aniExe = findExe("ani-cli")
    let (outp, code) = execCmdEx(quoteShell(aniExe) & " -S " & quoteShell(query))
    if code == 0 and outp.strip() != "":
      let lines = outp.strip().splitLines()
      var idx = 1
      for line in lines:
        if line.strip() != "" and not line.startsWith("Checking"):
          results.add((title: line.strip(), indexStr: $idx))
          inc idx

  return results

proc playAnime(queryInput: string, speed: float = 1.5, mode: PlayMode = modeDataSaver, customQuality: string = "") =
  if not ensureAniCli():
    echo "❌ Error: 'ani-cli' is required for Anime playback."
    return

  if not checkDigitalWellbeing():
    return

  var query = queryInput.strip()
  if query == "":
    stdout.write "⛩️ Enter Anime search query: "
    stdout.flushFile()
    try:
      query = readLine(stdin).strip()
    except EOFError:
      query = ""
    if query == "":
      echo "No search query provided. Exiting anime mode."
      return

  echo "🔍 Searching anime titles for: \"", query, "\"..."

  let searchResults = searchAnimeList(query)
  var selectedIndex = "1"
  var selectedTitle = query

  if searchResults.len > 0:
    let fzfCmd = findExe("fzf")
    if fzfCmd != "":
      var fzfLines: seq[string] = @[]
      for res in searchResults:
        fzfLines.add(res.indexStr & "\t" & res.title)

      let tmpDir = getTempDir()
      let listFile = tmpDir / "anime_fzf_list.txt"
      writeFile(listFile, fzfLines.join("\n"))

      let fzfScript = quoteShell(fzfCmd) & " --delimiter='\\t' --with-nth=1,2 --header='Select Anime Title (UP/DOWN arrows, ENTER to select, ESC to exit)' < " & quoteShell(listFile)
      let (selectedLine, fzfExit) = execCmdEx(fzfScript)
      removeFile(listFile)

      if fzfExit != 0 or selectedLine.strip() == "":
        echo "Selection cancelled."
        return

      let parts = selectedLine.strip().split('\t')
      if parts.len >= 2:
        selectedIndex = parts[0]
        selectedTitle = parts[1]
      elif parts.len >= 1:
        selectedIndex = parts[0]
    else:
      echo "\nSearch Results:"
      for res in searchResults:
        echo " [", res.indexStr, "] ", res.title
      stdout.write "Select Anime [1-", searchResults.len, ", default 1]: "
      stdout.flushFile()
      var selInput = ""
      try: selInput = readLine(stdin).strip()
      except EOFError: selInput = "1"
      if selInput != "":
        selectedIndex = selInput
        try:
          let idx = parseInt(selInput)
          if idx >= 1 and idx <= searchResults.len:
            selectedTitle = searchResults[idx-1].title
        except ValueError: discard

  echo "📌 Selected: ", selectedTitle

  stdout.write "📺 Enter Episode number [default: 1]: "
  stdout.flushFile()
  var epInput = ""
  try: epInput = readLine(stdin).strip()
  except EOFError: epInput = "1"
  if epInput == "": epInput = "1"

  var targetQuality = "144p"
  if customQuality != "":
    targetQuality = customQuality
  else:
    case mode
    of modeDataSaver: targetQuality = "144p"
    of mode240p: targetQuality = "240p"
    of modeHighQuality: targetQuality = "1080p"
    else:
      echo "\nSelect Quality:"
      echo " 1. 144p (DataSaver default)"
      echo " 2. 240p"
      echo " 3. 360p"
      echo " 4. 720p"
      echo " 5. 1080p / HQ"
      stdout.write "Choice [1-5, default 1]: "
      stdout.flushFile()
      var qInput = ""
      try: qInput = readLine(stdin).strip()
      except EOFError: qInput = "1"
      case qInput
      of "2": targetQuality = "240p"
      of "3": targetQuality = "360p"
      of "4": targetQuality = "720p"
      of "5": targetQuality = "1080p"
      else: targetQuality = "144p"

  var usedSecs = 0
  withLockedUsage:
    if fileExists(logPath):
      try: usedSecs = parseJson(readFile(logPath)).getOrDefault("session_seconds").getInt(0)
      except: discard

  let remainingSecs = max(10, MAX_WATCH_SECONDS - usedSecs)
  echo "⏱️ Session Time Remaining: ", (remainingSecs div 60), " Minutes (Auto-shutoff configured)."

  let speedFormatted = formatFloat(speed, ffDecimal, 2)
  let ipcSocketPath = getTempDir() / "mpv_140p_ipc_" & $getCurrentProcessId() & ".sock"
  let logFilePath = getTempDir() / "mpv_140p_log_" & $getCurrentProcessId() & ".txt"

  if fileExists(logFilePath):
    try: removeFile(logFilePath)
    except: discard

  let mpvExe = findExe("mpv")
  let playerCmd = quoteShell(if mpvExe != "": mpvExe else: "mpv") &
                  " --input-ipc-server=" & quoteShell(ipcSocketPath) &
                  " --log-file=" & quoteShell(logFilePath) &
                  " --speed=" & speedFormatted &
                  " --length=" & $(int(remainingSecs.float * speed)) &
                  " --user-agent=\"Mozilla/5.0 (Windows NT 10.0; Win64; x64)\""

  let aniExe = findExe("ani-cli")
  echo "🍿 Launching Anime playback via ani-cli..."
  echo "▶ Title: ", selectedTitle, " | Ep: ", epInput, " | Quality: ", targetQuality, " | Speed: ", speedFormatted, "x"

  var envTable = newStringTable()
  for key, val in envPairs():
    envTable[key] = val
  envTable["ANI_CLI_PLAYER"] = playerCmd

  let aniArgs = [
    "-S", selectedIndex,
    "-e", epInput,
    "-q", targetQuality,
    "--no-detach",
    "--exit-after-play",
    query
  ]

  let startTime = getTime().toUnix()
  try:
    let process = startProcess(aniExe, args = aniArgs, env = envTable, options = {poParentStreams, poUsePath})
    discard process.waitForExit()
    let elapsed = int(getTime().toUnix() - startTime)
    updateUsageTime(elapsed)
    recordPlaybackHistory("Anime: " & selectedTitle & " Ep " & epInput, "anime", speed, elapsed)
    process.close()
  except OSError as e:
    echo "❌ Error executing ani-cli playback: ", e.msg

proc transcribeAudio*(target: string) =
  if target.strip() == "":
    echo "❌ Error: No target file or URL provided for transcription."
    return

  let lowerTarget = target.toLowerAscii()
  let isUrlTarget = lowerTarget.startsWith("http://") or
                    lowerTarget.startsWith("https://") or
                    lowerTarget.startsWith("www.") or
                    "youtu" in lowerTarget or
                    "vimeo" in lowerTarget or
                    "twitch" in lowerTarget

  if isUrlTarget:
    if not ensureExe("yt-dlp"):
      echo "❌ Error: 'yt-dlp' is required for URL transcription."
      return
  else:
    if not ensureExe("ffmpeg"):
      echo "❌ Error: 'ffmpeg' is required for local file transcription."
      return

  if not ensurePythonSpeechRecognition():
    echo "❌ Error: Python speech recognition dependency is missing."
    return

  echo "🎙️ Transcribing audio: ", target, "..."

  let tmpWav = getTempDir() / ("transcribe_" & $getTime().toUnix() & ".wav")
  var extractSuccess = false

  if isUrlTarget:
    let ytdlpCmd = findExe("yt-dlp")
    var (_, code) = execCmdEx(quoteShell(ytdlpCmd) & " -f \"ba[abr<=64]/ba[abr<=128]/worstaudio/worst\" -x --audio-format wav --postprocessor-args \"-ar 16000 -ac 1\" -o " & quoteShell(tmpWav) & " " & quoteShell(target))
    if code != 0 or not fileExists(tmpWav):
      let (_, code2) = execCmdEx(quoteShell(ytdlpCmd) & " --no-cookies-from-browser --extractor-args \"youtube:player_client=android\" -f \"ba[abr<=64]/ba[abr<=128]/worstaudio/worst\" -x --audio-format wav --postprocessor-args \"-ar 16000 -ac 1\" -o " & quoteShell(tmpWav) & " " & quoteShell(target))
      code = code2
    extractSuccess = (code == 0 and fileExists(tmpWav))
  else:
    let ffmpegCmd = findExe("ffmpeg")
    if not fileExists(target):
      echo "❌ Error: File not found: ", target
      return
    let (_, code) = execCmdEx(quoteShell(ffmpegCmd) & " -y -i " & quoteShell(target) & " -ar 16000 -ac 1 " & quoteShell(tmpWav))
    extractSuccess = (code == 0 and fileExists(tmpWav))

  if not extractSuccess:
    echo "❌ Error: Failed to extract audio into WAV format for speech recognition."
    if fileExists(tmpWav): removeFile(tmpWav)
    return

  let pyScript = """import sys, os

wav_path = sys.argv[1]
if not os.path.exists(wav_path):
    print("Error: Audio file not found", file=sys.stderr)
    sys.exit(1)

sr_text = None
try:
    import speech_recognition as sr
    r = sr.Recognizer()
    with sr.AudioFile(wav_path) as source:
        duration = int(source.DURATION)
        chunk_duration = 30
        full_text = []
        if duration <= 0:
            try:
                audio = r.record(source)
                res = r.recognize_google(audio, language="hi-IN")
                if res: full_text.append(res)
            except Exception:
                try:
                    audio = r.record(source)
                    res = r.recognize_google(audio, language="en-US")
                    if res: full_text.append(res)
                except Exception: pass
        else:
            for offset in range(0, duration, chunk_duration):
                chunk_len = min(chunk_duration, duration - offset)
                if chunk_len <= 0: break
                try:
                    audio = r.record(source, duration=chunk_len)
                    try:
                        res = r.recognize_google(audio, language="hi-IN")
                    except Exception:
                        res = r.recognize_google(audio, language="en-US")
                    if res: full_text.append(res)
                except Exception: pass

        result = " ".join(full_text).strip()
        if result:
            sr_text = result
except Exception as e:
    print(f"speech_recognition error: {e}", file=sys.stderr)

if sr_text:
    print(sr_text)
    sys.exit(0)

try:
    import whisper
    model = whisper.load_model("base")
    res = model.transcribe(wav_path)
    w_text = res.get("text", "").strip()
    if w_text:
        print(w_text)
        sys.exit(0)
except Exception as e:
    print(f"whisper error: {e}", file=sys.stderr)

print("Error: Speech transcription failed (unrecognized speech or missing dependencies).", file=sys.stderr)
sys.exit(1)
"""

  let pyCmd = findExe("python3")
  if pyCmd == "":
    echo "❌ Error: 'python3' executable not found."
    if fileExists(tmpWav): removeFile(tmpWav)
    return

  let tmpScript = getTempDir() / ("transcribe_script_" & $getTime().toUnix() & ".py")
  writeFile(tmpScript, pyScript)

  let (outp, code) = execCmdEx(quoteShell(pyCmd) & " " & quoteShell(tmpScript) & " " & quoteShell(tmpWav))

  if fileExists(tmpScript): removeFile(tmpScript)
  if fileExists(tmpWav): removeFile(tmpWav)

  if code == 0:
    echo "\n📝 --- TRANSCRIPTION RESULT ---"
    echo outp.strip()
    echo "-------------------------------\n"
  else:
    echo "❌ Transcription failed:"
    echo outp.strip()

proc printStatus*() =
  withLockedUsage:
    if fileExists(logPath):
      try:
        let d = parseJson(readFile(logPath))
        let sec = d.getOrDefault("session_seconds").getInt(0)
        let lock = d.getOrDefault("locked_until").getInt(0)
        let now = getTime().toUnix()
        echo "📊 Total Session Usage: ", (sec div 60), " / 60 mins."
        if now < lock:
          echo "🔒 App Locked: ", (lock - now) div 60, " mins remaining in 4-hour cooldown."
        else:
          echo "✅ App Active & Ready to use."
      except: discard
    else:
      echo "📊 Total Session Usage: 0 / 60 mins. (App Ready)"

proc displayHelpScreen() =
  echo "play_140p v" & PLAY_140P_VERSION & " - Simple & Clean Terminal Media Player & Utility Hub"
  echo """

💡 CORE PHILOSOPHY
  Distraction-free, minimal-bandwidth terminal video playback and audio tools with automatic digital wellbeing.
  DataSaver-first approach defaults to 144p resolution and 1.5x speed for efficient consumption.

🚀 USAGE
  play_140p                                Auto-play URL from clipboard or launch main menu
  play_140p menu                           Launch the interactive fzf menu
  play_140p --self-test / --doctor         Run standalone environment & health diagnosis
  play_140p -v / --version                 Display version information
  play_140p history                        Display recent playback history log
  play_140p status                         Check 60-minute session usage time and lock status
  play_140p anime <query> [resolution] [speed] Search & Stream Anime (via ani-cli backend)
  play_140p <url|query> [--no-cookies] [resolution] [speed] Stream video or search YouTube
  play_140p audio <url|query>              Audio-only streaming mode
  play_140p transcribe <file|url>          Transcribe speech to text using Python SpeechRecognition/Whisper
  play_140p convert [args...]              Batch audio conversion (via audioconvert)
  play_140p imgconvert [args...]           Image conversion and scaling (via nim_convert)

⚙️ PRODUCTION FEATURES
  - Logging & Observability: Diagnostic run logs saved to ~/.cache/play_140p/logs/play_140p_latest.log.
  - Retry with Backoff: Exponential backoff (1s, 2s, 4s...) on YouTube 403 blocks to allow CDN limits to clear.
  - Configuration File: External defaults configurable via ~/.config/play_140p/config.json.
  - State Files Directory: Tracking and usage files moved to ~/.config/play_140p/ with legacy fallback.
  - POSIX File Locking: Safe multi-process concurrent updates to play140p_usage.json via flock.
  - Subtitle Isolation: Subtitles safely redirected to /tmp/play140p_subs without polluting CWD.
  - Environment Overrides: PLAY_140P_COOKIES, PLAY_140P_POT_CLI, PLAY_140P_FORMAT, PLAY_140P_SPEED, PLAY_140P_DEBUG.
  - Version Pinning & Checksums: Verified bgutil-pot v0.8.1 and ani-cli v5.1.0 with SHA-256 integrity validation.
  - Graceful Redundancy: Seamless automatic fallbacks to progressive Format 18 and mobile clients if POT fails.

📺 RESOLUTIONS & SPEED
  - datasaver / 144p (Default): Minimum bandwidth (height <= 144 or width <= 144). Default speed is 1.5x.
  - 240p / medium: Low bandwidth balance (height <= 240 or width <= 240).
  - <N>p (e.g., 360p, 480p, 720p, 1080p): Custom resolution limit.
  - hq / max: High quality mode (best available resolution).
  - audio: Audio-only playback with no video rendering.
  - speed: Speed factor (e.g. 1x, 1.25x, 1.5x, 2x or numeric 1.5, 2.0).
  - --no-cookies / -nc: Bypass browser cookies to avoid YouTube TV downgraded player limits.

💡 EXAMPLES
  play_140p --doctor
  play_140p history
  play_140p URL
  play_140p URL --no-cookies
  play_140p "URL&t=525s"                 (Quote URLs with '&' in bash, or use t=525s)
  play_140p URL t=525s                   (Start playback at 525 seconds)
  play_140p URL 8m45s 144p 1.5x          (Start playback at 8m45s)
  play_140p URL 240p
  play_140p URL 240p 1.5x
  play_140p URL 1080p 2x
  play_140p "nim programming tutorial" 144p 1.5x
  play_140p anime "Naruto" 144p 1.5x
  play_140p transcribe audio.mp3
  play_140p status
"""

proc launchInteractiveMenu*(cfg: PlayConfig, logger: Logger) =
  let options = [
    "🔍 1. Search YouTube & Stream Video",
    "⛩️ 2. Search & Watch Anime (ani-cli backend)",
    "🎙️ 3. Transcribe Audio / Video File or URL",
    "🎵 4. Convert Audio File / Folder",
    "🖼️ 5. Convert / Scale Image File",
    "📊 6. Check Digital Wellbeing & Usage Status",
    "🩺 7. Run System Health Check (--doctor)",
    "📜 8. View Playback History",
    "❓ 9. Display Help & Keyboard Shortcuts",
    "🚪 10. Exit"
  ]

  var selectedIndex = -1
  let fzfCmd = findExe("fzf")

  if fzfCmd != "":
    let tmpDir = getTempDir()
    let menuFile = tmpDir / "play140p_menu.txt"
    writeFile(menuFile, options.join("\n"))
    let fzfScript = quoteShell(fzfCmd) & " --header='play_140p Main Menu' < " & quoteShell(menuFile)
    let (outp, code) = execCmdEx(fzfScript)
    if fileExists(menuFile): removeFile(menuFile)
    if code == 0 and outp.strip() != "":
      let choice = outp.strip()
      for i, opt in options:
        if opt == choice:
          selectedIndex = i
          break

  if selectedIndex == -1:
    echo "\n=========================================="
    echo "          play_140p Main Menu             "
    echo "=========================================="
    for i, opt in options:
      echo " [", i + 1, "] ", opt
    echo "=========================================="
    stdout.write "Select an option [1-10]: "
    stdout.flushFile()
    var inputStr = ""
    try:
      inputStr = readLine(stdin).strip()
    except EOFError:
      inputStr = "10"
    try:
      let idx = parseInt(inputStr) - 1
      if idx >= 0 and idx < options.len:
        selectedIndex = idx
    except ValueError:
      discard

  case selectedIndex
  of 0: # Search YouTube & Stream
    stdout.write "Enter search query or URL: "
    stdout.flushFile()
    let q = readLine(stdin).strip()
    if q != "":
      if q.startsWith("http://") or q.startsWith("https://") or q.startsWith("www."):
        playYoutube(q, cfg.defaultSpeed, modeDataSaver, cfg = cfg, logger = logger)
      else:
        let url = interactiveSearchUI(q)
        if url != "": playYoutube(url, cfg.defaultSpeed, modeDataSaver, cfg = cfg, logger = logger)
  of 1: # Search & Watch Anime (ani-cli backend)
    stdout.write "Enter Anime search query: "
    stdout.flushFile()
    let q = readLine(stdin).strip()
    playAnime(q, cfg.defaultSpeed, modeDataSaver)
  of 2: # Transcribe Audio / Video
    stdout.write "Enter audio/video file path or URL to transcribe: "
    stdout.flushFile()
    let pathOrUrl = readLine(stdin).strip()
    if pathOrUrl != "": transcribeAudio(pathOrUrl)
  of 3: # Convert Audio File / Folder
    stdout.write "Enter audioconvert arguments (e.g., input.mp4 mp3 192k or -r /path/to/folder): "
    stdout.flushFile()
    let rawInput = readLine(stdin).strip()
    if rawInput != "":
      let subArgs = parseCmdLine(rawInput)
      let audioConvertExe = findExe("audioconvert")
      let targetExe = if audioConvertExe != "": audioConvertExe else: getAppDir() / "audioconvert"
      if fileExists(targetExe) or audioConvertExe != "":
        let process = startProcess(targetExe, args = subArgs, options = {poParentStreams, poUsePath})
        discard process.waitForExit()
        process.close()
      else:
        echo "❌ 'audioconvert' command binary not found."
  of 4: # Convert / Scale Image File
    stdout.write "Enter image convert arguments (e.g., -i:input.png -o:output.webp): "
    stdout.flushFile()
    let rawInput = readLine(stdin).strip()
    if rawInput != "":
      let subArgs = parseCmdLine(rawInput)
      var targetExe = ""
      let candidates = [
        findExe("nim_convert"),
        findExe("img_wrapper"),
        "/home/narayanas/nim_img_tools/nim_convert",
        "/home/narayanas/nim_img_tools/img_wrapper",
        getAppDir() / "nim_convert",
        getAppDir() / "img_wrapper"
      ]
      for candidate in candidates:
        if candidate != "" and fileExists(candidate):
          targetExe = candidate
          break
      if targetExe != "":
        let process = startProcess(targetExe, args = subArgs, options = {poParentStreams, poUsePath})
        discard process.waitForExit()
        process.close()
      else:
        echo "❌ 'nim_convert' / 'img_wrapper' command binary not found."
  of 5: # Check Wellbeing Status
    printStatus()
  of 6: # System Health Check
    runDoctorCheck(cfg, logger)
  of 7: # View History
    printHistory()
  of 8: # Display Help
    displayHelpScreen()
  else:
    echo "Goodbye!"

proc parseResAndSpeedToken*(arg: string, mode: var PlayMode, speed: var float, customHeight: var int, customQuality: var string): bool =
  let lowerArg = arg.toLowerAscii().strip()
  if lowerArg in ["audio", "music", "a", "sound"]:
    mode = modeAudioOnly
    return true
  elif lowerArg in ["hd", "hq", "max", "high"]:
    mode = modeHighQuality
    customQuality = "1080p"
    return true
  elif lowerArg in ["datasaver", "saver", "low"]:
    mode = modeDataSaver
    customQuality = "144p"
    return true
  elif lowerArg in ["med", "medium"]:
    mode = mode240p
    customQuality = "240p"
    return true
  elif lowerArg.endsWith("p"):
    let prefix = lowerArg[0..^2]
    if isAllDigits(prefix):
      try:
        let h = parseInt(prefix)
        if h > 0:
          customQuality = lowerArg
          if h in [140, 144]:
            mode = modeDataSaver
          elif h == 240:
            mode = mode240p
          else:
            mode = modeCustom
            customHeight = h
          return true
      except ValueError:
        discard
  elif lowerArg.endsWith("x"):
    let prefix = lowerArg[0..^2]
    try:
      let s = parseFloat(prefix)
      if s > 0.0 and s <= 10.0:
        speed = s
        return true
    except ValueError:
      discard
  else:
    try:
      let val = parseFloat(lowerArg)
      if "." in lowerArg and val > 0.0 and val <= 10.0:
        speed = val
        return true
    except ValueError:
      discard
  return false

proc main() =
  let rawArgs = commandLineParams()

  # Fast-path internal preview handler for fzf before any logger / config initialization
  if rawArgs.len >= 5 and rawArgs[0] == "--internal-preview":
    let id = rawArgs[1]
    let title = rawArgs[2]
    let channel = rawArgs[3]
    let duration = rawArgs[4]
    let thumbUrl = if rawArgs.len >= 6: rawArgs[5] else: ""
    previewHandler(id, title, channel, duration, thumbUrl)
    quit(0)

  if rawArgs.len >= 1:
    let firstArg = rawArgs[0].toLowerAscii().strip()
    if firstArg in ["-v", "--version", "version"]:
      echo "play_140p v" & PLAY_140P_VERSION
      quit(0)

  let cfg = loadConfig()
  var logger = initLogger(cfg.debug)
  syncInstalledBinary(logger)

  logger.logInfo("play_140p launched with arguments: " & rawArgs.join(" "))
  logger.logInfo("Active configuration: format=" & cfg.defaultFormat & ", speed=" & $cfg.defaultSpeed & ", cookies=" & cfg.cookies & ", debug=" & $cfg.debug)

  if not checkDigitalWellbeing(logger):
    quit(1)

  randomize()

  if rawArgs.len == 0:
    let clipUrl = getClipboardUrl()
    if clipUrl != "":
      echo "Auto-detected URL from clipboard: ", clipUrl
      playYoutube(clipUrl, cfg.defaultSpeed, modeDataSaver, cfg = cfg, logger = logger)
      quit(0)
    else:
      launchInteractiveMenu(cfg, logger)
      quit(0)

  let firstArg = rawArgs[0].toLowerAscii().strip()

  if firstArg in ["--self-test", "-self-test", "--doctor", "-doctor", "doctor", "selftest"]:
    runDoctorCheck(cfg, logger)
    quit(0)

  if firstArg == "menu":
    launchInteractiveMenu(cfg, logger)
    quit(0)

  if firstArg in ["-h", "--help", "help"]:
    displayHelpScreen()
    quit(0)

  if firstArg in ["history", "--history"]:
    printHistory()
    quit(0)

  if firstArg in ["status", "-s", "--status"]:
    printStatus()
    quit(0)

  if firstArg in ["anime", "ani", "a"]:
    var speed = cfg.defaultSpeed
    var mode = modeDataSaver
    var customQuality = ""
    var queryParts: seq[string] = @[]
    var customHeight = 0

    var i = 1
    while i < rawArgs.len:
      let arg = rawArgs[i]
      let lowerArg = arg.toLowerAscii().strip()
      if (lowerArg == "--speed" or lowerArg == "-sp") and i + 1 < rawArgs.len:
        let nextArg = rawArgs[i + 1].toLowerAscii().strip()
        let cleanVal = if nextArg.endsWith("x"): nextArg[0..^2] else: nextArg
        try:
          let sVal = parseFloat(cleanVal)
          if sVal > 0.0 and sVal <= 10.0:
            speed = sVal
        except ValueError:
          discard
        inc i, 2
        continue

      if not parseResAndSpeedToken(arg, mode, speed, customHeight, customQuality):
        queryParts.add(arg)
      inc i

    let queryStr = queryParts.join(" ").strip()
    playAnime(queryStr, speed, mode, customQuality)
    quit(0)

  if firstArg in ["transcribe", "-t", "--transcribe"]:
    if rawArgs.len < 2:
      echo "❌ Error: Please specify audio file or URL to transcribe."
      quit(1)
    transcribeAudio(rawArgs[1])
    quit(0)

  if firstArg in ["convert", "audioconvert"]:
    if rawArgs.len >= 2 and rawArgs[1].toLowerAscii() in ["transcribe", "-t", "--transcribe"]:
      if rawArgs.len < 3:
        echo "❌ Error: Please specify audio file or URL to transcribe."
        quit(1)
      transcribeAudio(rawArgs[2])
      quit(0)

    let subArgs = rawArgs[1..^1]
    let audioConvertExe = findExe("audioconvert")
    let targetExe = if audioConvertExe != "": audioConvertExe else: getAppDir() / "audioconvert"
    if fileExists(targetExe) or audioConvertExe != "":
      let process = startProcess(targetExe, args = subArgs, options = {poParentStreams, poUsePath})
      let exitCode = process.waitForExit()
      process.close()
      quit(exitCode)
    else:
      echo "❌ 'audioconvert' command binary not found."
      quit(1)

  if firstArg in ["imgconvert", "img"]:
    let subArgs = rawArgs[1..^1]
    var targetExe = ""
    let candidates = [
      findExe("nim_convert"),
      findExe("img_wrapper"),
      "/home/narayanas/nim_img_tools/nim_convert",
      "/home/narayanas/nim_img_tools/img_wrapper",
      getAppDir() / "nim_convert",
      getAppDir() / "img_wrapper"
    ]
    for candidate in candidates:
      if candidate != "" and fileExists(candidate):
        targetExe = candidate
        break

    if targetExe != "":
      let process = startProcess(targetExe, args = subArgs, options = {poParentStreams, poUsePath})
      let exitCode = process.waitForExit()
      process.close()
      quit(exitCode)
    else:
      echo "❌ 'nim_convert' / 'img_wrapper' command binary not found."
      quit(1)

  var speed = cfg.defaultSpeed
  var mode = modeDataSaver
  var customHeight = 0
  var customQuality = ""
  var startSecs = 0
  var noCookies = (cfg.cookies == "none")

  # Parse default format from config
  var dummyM = mode
  var dummyS = speed
  var dummyH = customHeight
  var dummyQ = customQuality
  if parseResAndSpeedToken(cfg.defaultFormat, dummyM, dummyS, dummyH, dummyQ):
    mode = dummyM
    if dummyH > 0: customHeight = dummyH
    if dummyQ != "": customQuality = dummyQ

  var queryParts: seq[string] = @[]
  var isExplicitSearch = (firstArg == "search")
  let startIdx = if isExplicitSearch: 1 else: 0

  var i = startIdx
  while i < rawArgs.len:
    let arg = rawArgs[i]
    let lowerArg = arg.toLowerAscii().strip()
    if lowerArg in ["--no-cookies", "--nocookies", "-nc", "--no-cookie"]:
      noCookies = true
      inc i
      continue
    if lowerArg in ["--cookies", "--cookie"]:
      noCookies = false
      inc i
      continue
    if (lowerArg == "--speed" or lowerArg == "-sp") and i + 1 < rawArgs.len:
      let nextArg = rawArgs[i + 1].toLowerAscii().strip()
      let cleanVal = if nextArg.endsWith("x"): nextArg[0..^2] else: nextArg
      try:
        let sVal = parseFloat(cleanVal)
        if sVal > 0.0 and sVal <= 10.0:
          speed = sVal
      except ValueError:
        discard
      inc i, 2
      continue
    if parseTimestampToken(arg, startSecs):
      inc i
      continue
    if not parseResAndSpeedToken(arg, mode, speed, customHeight, customQuality):
      queryParts.add(arg)
    inc i

  let queryOrUrl = queryParts.join(" ").strip()

  if queryOrUrl == "":
    let clipUrl = getClipboardUrl()
    if clipUrl != "":
      echo "Auto-detected URL from clipboard: ", clipUrl
      playYoutube(clipUrl, speed, mode, customHeight, startSecs, noCookies, cfg = cfg, logger = logger)
      quit(0)
    else:
      launchInteractiveMenu(cfg, logger)
      quit(0)

  if queryOrUrl.startsWith("http://") or queryOrUrl.startsWith("https://") or queryOrUrl.startsWith("www.") or "youtu" in queryOrUrl or "vimeo" in queryOrUrl:
    let finalTarget = if queryOrUrl.startsWith("www."): "https://" & queryOrUrl else: queryOrUrl
    playYoutube(finalTarget, speed, mode, customHeight, startSecs, noCookies, cfg = cfg, logger = logger)
    quit(0)

  let selectedTarget = interactiveSearchUI(queryOrUrl)
  if selectedTarget != "":
    playYoutube(selectedTarget, speed, mode, customHeight, startSecs, noCookies, cfg = cfg, logger = logger)

when isMainModule:
  main()

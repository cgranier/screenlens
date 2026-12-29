import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Shapes
import qs.Commons
import qs.Commons as Commons
import qs.Ui as Ui
import "ScreenLensLogic.js" as Logic
import "ui" as SLUi

Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")

  property bool opened: false
  property bool capturing: false

  // Captured frame & active window metadata
  property string screenshotPath: ""
  property int imageWidth: 0
  property int imageHeight: 0
  property string windowClass: ""
  property string windowTitle: ""

  // Interaction mode: "lasso" (freehand circle), "box" (rectangle marquee), or "text" (OCR word selection)
  property string mode: "lasso"
  property string launchModeOverride: ""
  property bool autoCopyOnRelease: false
  property bool autoPasteOnRelease: false
  readonly property bool isRegionMode: mode === "lasso" || mode === "box"
  property var lassoPoints: []
  property var lassoPathPoints: [] // Array of Qt.point() for PathPolyline
  property var boxStartPoint: null
  property var boxPreviewRect: null
  property bool draggingCanvas: false
  readonly property int maxPinnedRegions: 6
  property var selectionRects: [] // Array of logical {x, y, w, h} rects
  property int activeRegionIndex: -1
  readonly property var selectionRect: {
    if (!Array.isArray(selectionRects) || selectionRects.length === 0) return null
    var idx = (activeRegionIndex >= 0 && activeRegionIndex < selectionRects.length)
      ? activeRegionIndex
      : (selectionRects.length - 1)
    return selectionRects[idx]
  }
  property int hoverRegionIndex: -1
  property string hoverHandle: ""
  property int dragRegionIndex: -1
  property string dragHandle: ""
  property var dragStartRect: null
  property real dragStartX: 0
  property real dragStartY: 0
  property bool lassoPinMode: false
  property bool shiftKeyHeld: false

  // OCR & local context state
  property bool ocrLoading: false
  property var rawOcrWords: []
  property var ocrWords: [] // Mapped to logical overlay coordinates
  property var rawOcrCodes: []
  property var ocrCodes: [] // Decoded QR/barcodes mapped to overlay coordinates
  readonly property bool smartActionsEnabled: root.userConfig ? (root.userConfig.smartActionsEnabled !== false) : true
  readonly property var activeQuickChips: Logic.resolveQuickChips(root.userConfig, {
    explain: strings.t("chip.explain"),
    summarize: strings.t("chip.summarize"),
    translate: strings.t("chip.translate"),
    extract: strings.t("chip.extractText")
  })
  // Cached derived detections (recomputed on release / OCR ready rather than
  // every mouse-move frame so lasso/box/text dragging stays 60fps smooth).
  property var contextActions: []
  readonly property var activeQrAction: {
    if (!root.selectionRect || !Array.isArray(root.contextActions)) return null
    for (var i = 0; i < root.contextActions.length; i++) {
      var act = root.contextActions[i]
      if (act && (act.kind === "qr_open" || act.kind === "qr_copy")) return act
    }
    return null
  }
  readonly property var activeCompareAction: {
    if (root.selectionRects.length < 2 || !Array.isArray(root.contextActions)) return null
    for (var i = 0; i < root.contextActions.length; i++) {
      var act = root.contextActions[i]
      if (act && act.kind === "compare_regions") return act
    }
    return null
  }
  readonly property var activeTranslateAction: {
    if ((!root.selectionRect && root.selectedText.length === 0) || !Array.isArray(root.contextActions)) return null
    for (var i = 0; i < root.contextActions.length; i++) {
      var act = root.contextActions[i]
      if (act && act.kind === "auto_translate") return act
    }
    return null
  }
  property string croppedUtilityText: ""
  property bool regionHasText: false
  property var localUtilityResult: null
  property var detectedSecrets: ({ count: 0, types: [], logicalRects: [], matches: [] })
  property bool redactSecrets: false
  property int textDragStartIdx: -1
  property var textDragStartPoint: null
  property var selectedWordIndices: []
  property var selectedWordMap: ({})
  property string selectedText: ""
  property var selectedTextBounds: null

  // AI chat & streaming state
  property var messages: [] // [{role: "user"|"assistant", text: "..."}]
  property bool streaming: false
  property string streamingText: ""
  property string providerLabel: ""
  property bool webSearchEnabled: false
  property bool answerUsedWebSearch: false
  property string errorMessage: ""
  property string toastMessage: ""
  property int loadingTick: 0
  property real loadingElapsedSec: 0
  readonly property var spinnerFrames: ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

  // Ephemeral Pin & Ctrl+Z undo handoff state (RAM-backed via SettingsPanel; zero disk persistence)
  property bool continuingPinned: false
  property bool pinnedDirty: false
  property string pendingContinueFile: ""
  property string pendingRestoreFile: ""
  property string pendingEphemReadPurpose: "" // "continue" | "restore"
  property string pendingEphemWritePurpose: "" // "pin" | "stash"
  property string pendingEphemWriteJson: ""

  // Superwhisper voice state: "idle" | "recording" | "transcribing"
  property string voiceState: "idle"
  property string voiceBaseline: ""
  property string voicePromptBefore: ""
  property string voiceExpectedAfterInsert: ""
  property string voiceLastTranscript: ""
  property int voiceTick: 0
  property bool voiceLaunchPending: false
  property bool voiceAutoSubmitEnabled: true
  property bool voiceAutoSubmitPending: false
  property bool voiceAutoSubmitExplicit: false

  // Pending stdin payloads / queued commands for Process helpers
  property string pendingAskJson: ""
  property bool askCancelled: false
  property bool pendingAskRestart: false
  property bool keepScreenshotOnClose: false
  property string pendingHandoffJson: ""
  property bool extractCancelled: false
  property bool extractCloseAfter: false
  property bool extractPasteAfter: false
  property var pendingExtractCommand: null

  // User config loaded from 0600 ~/.config/omarchy/screenlens.json on open
  property var userConfig: ({})
  property string themeMode: "system"

  // Surface tokens aligned with Omarchy's menu & popup surfaces, with optional
  // Dark / Light surface override while preserving the live Omarchy accent.
  readonly property var resolvedPalette: Logic.resolveThemePalette(root.themeMode, {
    background: Commons.Color.menu.background,
    text: Commons.Color.menu.text,
    border: Commons.Color.menu.border,
    scrim: Commons.Color.menu.scrim,
    accent: Commons.Color.accent,
    urgent: Commons.Color.urgent
  })
  readonly property color bgColor: resolvedPalette.background
  readonly property bool frostedBlur: !!(root.userConfig && root.userConfig.frostedBlur === true)
  readonly property color surfaceFill: root.frostedBlur ? Util.alpha(bgColor, 0.82) : bgColor
  readonly property color fgColor: resolvedPalette.text
  readonly property color accentColor: resolvedPalette.accent
  readonly property color controlAccent: resolvedPalette.controlAccent || resolvedPalette.accent
  readonly property color urgentColor: resolvedPalette.urgent
  readonly property color borderColor: resolvedPalette.border
  readonly property color scrimColor: resolvedPalette.scrim
  readonly property color onAccentInk: Logic.inkOn(String(accentColor))
  readonly property color restFill: Util.alpha(fgColor, 0.05)
  readonly property color hoverFill: Util.alpha(fgColor, 0.10)
  readonly property color hairlineColor: Util.alpha(fgColor, 0.14)
  readonly property color mutedInk: Util.alpha(fgColor, 0.56)
  readonly property var cardBorderSpec: root.themeMode === "system"
    ? Border.surfaceSpec("menu", "border", borderColor, Math.max(1, Style.space(2)))
    : Border.flat(borderColor, Math.max(1, Style.space(2)))
  readonly property int cornerRadius: Style.cornerRadius
  readonly property string uiFont: Style.font.menuFamily

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---------------------------------------------------------------- lifecycle

  function open(payloadJson) {
    var launch = Logic.parseLaunchPayload(payloadJson)
    if (root.opened) {
      if (launch.restoreFile) {
        root.readEphemPayload(launch.restoreFile, "restore")
        return
      }
      if (launch.continueFile) {
        root.readEphemPayload(launch.continueFile, "continue")
        return
      }
      if (launch.voice) {
        if (root.voiceState === "recording") {
          root.toggleVoice()
        } else if (root.voiceState === "idle") {
          root.voiceAutoSubmitExplicit = (launch.autoSubmit !== null)
          root.voiceAutoSubmitPending = (launch.autoSubmit !== null) ? launch.autoSubmit : root.voiceAutoSubmitEnabled
          root.toggleVoice()
        }
        return
      }
      root.dismiss()
      return
    }
    if (root.capturing) return

    root.resetSession()
    root.launchModeOverride = launch.mode
    if (launch.mode) {
      root.mode = launch.mode
    }
    root.autoCopyOnRelease = launch.autoCopy
    root.autoPasteOnRelease = launch.autoPaste
    root.pendingContinueFile = launch.continueFile
    root.pendingRestoreFile = launch.restoreFile
    root.voiceLaunchPending = launch.voice
    if (launch.voice) {
      root.voiceAutoSubmitExplicit = (launch.autoSubmit !== null)
      root.voiceAutoSubmitPending = (launch.autoSubmit !== null) ? launch.autoSubmit : root.voiceAutoSubmitEnabled
    }
    root.capturing = true
    loadCfgProc.running = false
    loadCfgProc.running = true
    captureProc.running = false
    captureProc.running = true
  }

  function close() {
    root.stopBackgroundWork()
    var pathToClean = root.screenshotPath
    var shouldDelete = !root.keepScreenshotOnClose && pathToClean.length > 0
    root.screenshotPath = ""
    root.keepScreenshotOnClose = false
    if (shouldDelete) {
      Quickshell.execDetached([
        "/usr/bin/python3",
        root.pluginDir + "/scripts/actions.py",
        "cleanup-capture",
        pathToClean
      ])
    }
    root.shiftKeyHeld = false
    root.opened = false
    root.capturing = false
  }

  function dismissNow() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function") {
      root.shell.hide((root.manifest && root.manifest.id) || "io.github.cgranier.screenlens")
    }
  }

  function dismiss() {
    if (root.streaming && root.streamingText.trim().length > 0) {
      root.cancelStreaming()
    }
    if (root.continuingPinned) {
      var updatedAns = root.latestAssistantText()
      if (root.pinnedDirty && updatedAns.length > 0) {
        root.pinCurrentAnswer()
        return
      }
      root.continuingPinned = false
      Util.execArgv(["omarchy-shell", "screenlens-settings", "resumePin"])
      root.dismissNow()
      return
    }
    if (Array.isArray(root.messages) && root.messages.length > 0) {
      root.stashCurrentThreadAndDismiss()
      return
    }
    root.dismissNow()
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function resetSession() {
    root.stopBackgroundWork()
    root.screenshotPath = ""
    root.imageWidth = 0
    root.imageHeight = 0
    root.windowClass = ""
    root.windowTitle = ""
    root.mode = "lasso"
    root.launchModeOverride = ""
    root.autoCopyOnRelease = false
    root.autoPasteOnRelease = false
    root.extractCloseAfter = false
    root.extractPasteAfter = false
    root.lassoPoints = []
    root.lassoPathPoints = []
    root.boxStartPoint = null
    root.boxPreviewRect = null
    root.draggingCanvas = false
    root.selectionRects = []
    root.activeRegionIndex = -1
    root.hoverRegionIndex = -1
    root.hoverHandle = ""
    root.dragRegionIndex = -1
    root.dragHandle = ""
    root.dragStartRect = null
    root.lassoPinMode = false
    root.shiftKeyHeld = false
    root.ocrLoading = false
    root.rawOcrWords = []
    root.ocrWords = []
    root.rawOcrCodes = []
    root.ocrCodes = []
    root.textDragStartIdx = -1
    root.textDragStartPoint = null
    root.selectedWordIndices = []
    root.selectedWordMap = ({})
    root.selectedText = ""
    root.selectedTextBounds = null
    root.croppedUtilityText = ""
    root.contextActions = []
    root.regionHasText = false
    root.localUtilityResult = null
    root.detectedSecrets = ({ count: 0, types: [], logicalRects: [], matches: [] })
    root.redactSecrets = false
    root.askCancelled = false
    root.pendingAskRestart = false
    root.keepScreenshotOnClose = false
    root.messages = []
    root.streaming = false
    root.streamingText = ""
    root.providerLabel = ""
    root.webSearchEnabled = false
    root.answerUsedWebSearch = false
    root.errorMessage = ""
    root.toastMessage = ""
    root.continuingPinned = false
    root.pinnedDirty = false
    root.pendingContinueFile = ""
    root.pendingRestoreFile = ""
    root.pendingEphemReadPurpose = ""
    root.pendingEphemWritePurpose = ""
    root.pendingEphemWriteJson = ""
    root.voiceState = "idle"
    root.voiceBaseline = ""
    root.voicePromptBefore = ""
    root.voiceExpectedAfterInsert = ""
    root.voiceLastTranscript = ""
    root.voiceLaunchPending = false
    root.voiceAutoSubmitPending = false
    root.voiceAutoSubmitExplicit = false
    voiceDedupeTimer.stop()
    promptField.text = ""
  }

  function stopBackgroundWork() {
    root.pendingAskRestart = false
    if (askProc.running) {
      root.askCancelled = true
      askProc.running = false
    }
    if (ocrProc.running) ocrProc.running = false
    if (utilOcrProc.running) utilOcrProc.running = false
    root.pendingExtractCommand = null
    if (extractProc.running) {
      root.extractCancelled = true
      extractProc.running = false
    }
    if (root.voiceState === "recording") {
      root.voiceState = "idle"
      Quickshell.execDetached(["/usr/bin/python3", root.pluginDir + "/scripts/voice.py", "cancel"])
    }
    root.streaming = false
  }

  function showToast(msg) {
    root.toastMessage = String(msg || "")
    toastTimer.restart()
  }

  function setSelectedWords(indices, text, bounds) {
    var map = ({})
    if (Array.isArray(indices)) {
      for (var i = 0; i < indices.length; i++) map[indices[i]] = true
    }
    root.selectedWordIndices = indices || []
    root.selectedWordMap = map
    root.selectedText = text || ""
    root.selectedTextBounds = bounds || null
  }

  function recomputeDetections() {
    var targetLang = (root.userConfig && root.userConfig.translateLanguage)
      ? String(root.userConfig.translateLanguage).trim()
      : "English"
    root.contextActions = root.smartActionsEnabled ? Logic.detectScreenContext({
      words: root.ocrWords,
      codes: root.ocrCodes,
      selectionRects: root.selectionRects,
      selectedText: root.selectedText,
      windowClass: root.windowClass,
      windowTitle: root.windowTitle,
      targetLanguage: targetLang || "English"
    }) : []

    var hasTxt = root.selectedText.trim().length > 0
    if (!hasTxt && root.selectionRect && !root.ocrLoading && Array.isArray(root.ocrWords) && root.ocrWords.length > 0) {
      for (var i = 0; i < root.selectionRects.length; i++) {
        var ex = Logic.extractWordsInRect(root.ocrWords, root.selectionRects[i])
        if (ex && ex.text && ex.text.trim().length > 0) {
          hasTxt = true
          break
        }
      }
    }
    root.regionHasText = hasTxt

    var utilRes = null
    var candidate = String(root.selectedText || "").trim()
    if (!candidate && root.selectionRects.length === 1 && !root.ocrLoading && root.ocrWords.length > 0) {
      var extracted = Logic.extractWordsInRect(root.ocrWords, root.selectionRects[0])
      if (extracted && extracted.text) {
        utilRes = Logic.evaluateLocalUtility(extracted.text)
      }
    }
    if (!utilRes) {
      if (!candidate && root.selectionRects.length === 1 && root.croppedUtilityText) {
        candidate = root.croppedUtilityText
      }
      if (candidate) utilRes = Logic.evaluateLocalUtility(candidate)
    }
    root.localUtilityResult = utilRes

    root.detectedSecrets = Logic.detectSecrets(
      root.ocrWords,
      root.selectionRects,
      root.selectedText
    )
  }

  function clearSelection() {
    root.lassoPoints = []
    root.lassoPathPoints = []
    root.boxStartPoint = null
    root.boxPreviewRect = null
    root.selectionRects = []
    root.activeRegionIndex = -1
    root.hoverRegionIndex = -1
    root.hoverHandle = ""
    root.dragRegionIndex = -1
    root.dragHandle = ""
    root.dragStartRect = null
    root.lassoPinMode = false
    root.croppedUtilityText = ""
    if (utilOcrProc.running) utilOcrProc.running = false
    root.setSelectedWords([], "", null)
    root.recomputeDetections()
  }

  function probeCroppedUtility() {
    root.croppedUtilityText = ""
    if (utilOcrProc.running) utilOcrProc.running = false
    if (!root.screenshotPath || root.selectionRects.length !== 1) return
    var rect = root.selectionRects[0]
    if (!rect || rect.w > 720 || rect.h > 200) return
    // If full-screen OCR already matched cleanly, skip cropped probe.
    if (!root.ocrLoading && root.ocrWords.length > 0) {
      var fast = Logic.extractWordsInRect(root.ocrWords, rect)
      if (fast && fast.text && Logic.evaluateLocalUtility(fast.text)) return
    }
    var crop = root.currentImageCrop()
    if (!crop) return
    utilOcrProc.command = [
      "/usr/bin/python3",
      root.pluginDir + "/scripts/ocr.py",
      root.screenshotPath,
      "--text-only",
      "--crop",
      crop.x + "," + crop.y + "," + crop.w + "," + crop.h
    ]
    utilOcrProc.running = true
  }

  function setMode(nextMode) {
    if (nextMode !== "lasso" && nextMode !== "box" && nextMode !== "text") return
    root.draggingCanvas = false
    root.dragRegionIndex = -1
    root.dragHandle = ""
    root.dragStartRect = null
    root.hoverRegionIndex = -1
    root.hoverHandle = ""
    root.lassoPoints = []
    root.lassoPathPoints = []
    root.boxStartPoint = null
    root.boxPreviewRect = null
    root.lassoPinMode = false
    root.mode = nextMode
    promptField.forceActiveFocus()
  }

  function cycleMode(delta) {
    var order = ["lasso", "box", "text"]
    var idx = order.indexOf(root.mode)
    if (idx < 0) idx = 0
    root.setMode(order[(idx + delta + order.length) % order.length])
  }

  function removeRegion(idx) {
    if (!Array.isArray(root.selectionRects) || idx < 0 || idx >= root.selectionRects.length) return
    var next = root.selectionRects.slice()
    next.splice(idx, 1)
    root.selectionRects = next
    root.activeRegionIndex = next.length > 0 ? Math.min(idx, next.length - 1) : -1
    root.hoverRegionIndex = -1
    root.hoverHandle = ""
    root.setSelectedWords([], "", null)
    root.recomputeDetections()
    promptField.forceActiveFocus()
  }

  function cursorForHandle(handle) {
    if (handle === "nw" || handle === "se") return Qt.SizeFDiagCursor
    if (handle === "ne" || handle === "sw") return Qt.SizeBDiagCursor
    if (handle === "n" || handle === "s") return Qt.SizeVerCursor
    if (handle === "e" || handle === "w") return Qt.SizeHorCursor
    if (handle === "move") return root.draggingCanvas ? Qt.ClosedHandCursor : Qt.OpenHandCursor
    return Qt.CrossCursor
  }

  function remapOcrWords() {
    root.ocrWords = Logic.mapWordsToOverlay(
      root.rawOcrWords,
      root.imageWidth,
      root.imageHeight,
      panel.width,
      panel.height
    )
    root.ocrCodes = Logic.mapCodesToOverlay(
      root.rawOcrCodes,
      root.imageWidth,
      root.imageHeight,
      panel.width,
      panel.height
    )
    if (!root.draggingCanvas) root.recomputeDetections()
  }

  function currentImageRedactRects() {
    var out = []
    if (root.redactSecrets && root.detectedSecrets && Array.isArray(root.detectedSecrets.logicalRects)) {
      for (var ri = 0; ri < root.detectedSecrets.logicalRects.length; ri++) {
        var imgR = Logic.logicalToImageRect(
          root.detectedSecrets.logicalRects[ri],
          panel.width,
          panel.height,
          root.imageWidth,
          root.imageHeight
        )
        if (imgR) out.push(imgR)
      }
    }
    return out
  }

  function currentImageCrop() {
    if (!root.selectionRect) return null
    return Logic.logicalToImageRect(
      root.selectionRect,
      panel.width,
      panel.height,
      root.imageWidth,
      root.imageHeight
    )
  }

  function currentImageCrops() {
    if (!Array.isArray(root.selectionRects) || root.selectionRects.length === 0) return []
    var out = []
    for (var i = 0; i < root.selectionRects.length; i++) {
      var mapped = Logic.logicalToImageRect(
        root.selectionRects[i],
        panel.width,
        panel.height,
        root.imageWidth,
        root.imageHeight
      )
      if (mapped) out.push(mapped)
    }
    return out
  }

  // ---------------------------------------------------------------- actions

  function inferTask(explicitTask) {
    if (explicitTask) return explicitTask
    if (root.selectedText && !root.selectionRect) return "text"
    if (root.selectionRect) return "vision"
    return "general"
  }

  function submitPrompt(overridePrompt, explicitTask) {
    var text = String(overridePrompt !== undefined ? overridePrompt : promptField.text).trim()
    if (!text) return
    var wasRunning = askProc.running
    if (root.streaming) {
      root.cancelStreaming()
    }

    var history = root.messages.slice()
    var nextMessages = root.messages.slice()
    nextMessages.push({ role: "user", text: text })
    root.messages = nextMessages
    if (overridePrompt === undefined) promptField.text = ""

    root.errorMessage = ""
    root.streamingText = ""
    root.answerUsedWebSearch = false
    root.loadingTick = 0
    root.loadingElapsedSec = 0
    root.streaming = true

    var crops = root.currentImageCrops()
    var redactRects = root.currentImageRedactRects()
    var outboundSelectedText = root.redactSecrets
      ? Logic.redactText(root.selectedText, root.detectedSecrets)
      : root.selectedText
    var payload = {
      prompt: text,
      task: root.inferTask(explicitTask),
      imagePath: root.screenshotPath,
      crop: crops.length >= 1 ? crops[0] : null,
      crops: crops,
      redactRects: redactRects,
      selectedText: outboundSelectedText,
      windowInfo: { class: root.windowClass, title: root.windowTitle },
      history: history,
      webSearch: root.webSearchEnabled
    }
    root.pendingAskJson = JSON.stringify(payload)
    if (wasRunning || askProc.running) {
      root.askCancelled = true
      root.pendingAskRestart = true
      askProc.running = false
    } else {
      root.askCancelled = false
      root.pendingAskRestart = false
      askProc.running = true
    }
    Qt.callLater(root.scrollAnswersToBottom)
  }

  function cancelStreaming() {
    root.pendingAskRestart = false
    if (askProc.running) {
      root.askCancelled = true
      askProc.running = false
    }
    var hadPartial = root.streamingText.trim().length > 0
    if (hadPartial) {
      var nextMessages = root.messages.slice()
      nextMessages.push({ role: "assistant", text: root.streamingText })
      root.messages = nextMessages
      if (root.continuingPinned) root.pinnedDirty = true
    }
    root.streaming = false
    root.streamingText = ""
  }

  function buildThreadSnapshot() {
    var allMsgs = root.messages.slice()
    var ans = root.latestAssistantText()
    var title = ""
    for (var i = 0; i < allMsgs.length; i++) {
      if (allMsgs[i] && allMsgs[i].role === "user" && allMsgs[i].text) {
        title = String(allMsgs[i].text).replace(/\s+/g, " ").trim().slice(0, 140)
        break
      }
    }
    return {
      title: title || "ScreenLens",
      answer: ans,
      providerLabel: root.providerLabel,
      webSearch: root.answerUsedWebSearch,
      selectedText: root.selectedText,
      messages: allMsgs
    }
  }

  function pinCurrentAnswer() {
    if (root.streaming && root.streamingText.trim().length > 0) {
      root.cancelStreaming()
    }
    var snap = root.buildThreadSnapshot()
    if (!snap.answer) return
    root.continuingPinned = false
    root.pinnedDirty = false
    root.pendingEphemWritePurpose = "pin"
    root.pendingEphemWriteJson = JSON.stringify(snap)
    ephemWriteProc.running = false
    ephemWriteProc.running = true
  }

  function stashCurrentThreadAndDismiss() {
    var snap = root.buildThreadSnapshot()
    if (!Array.isArray(snap.messages) || snap.messages.length === 0) {
      root.dismissNow()
      return
    }
    root.pendingEphemWritePurpose = "stash"
    root.pendingEphemWriteJson = JSON.stringify(snap)
    ephemWriteProc.running = false
    ephemWriteProc.running = true
  }

  function readEphemPayload(path, purpose) {
    var clean = String(path || "").trim()
    if (!clean) return
    root.pendingEphemReadPurpose = purpose
    ephemReadProc.command = ["/usr/bin/python3", root.pluginDir + "/scripts/actions.py", "ephem-read", clean]
    ephemReadProc.running = false
    ephemReadProc.running = true
  }

  function restoreThreadOntoLiveScreen(data, isContinuePinned) {
    if (!data) return
    var msgs = Array.isArray(data.messages) && data.messages.length > 0
      ? data.messages.slice()
      : (data.answer ? [{ role: "assistant", text: String(data.answer) }] : [])
    if (msgs.length === 0) return
    root.cancelStreaming()
    root.messages = msgs
    root.providerLabel = String(data.providerLabel || "")
    root.answerUsedWebSearch = (data.webSearch === true)
    root.errorMessage = ""
    if (isContinuePinned) {
      root.continuingPinned = true
      root.pinnedDirty = false
      root.showToast(strings.t("status.continuingPinned"))
    } else {
      root.showToast(strings.t("status.restoredLastThread"))
    }
    Qt.callLater(root.scrollAnswersToBottom)
    promptField.forceActiveFocus()
  }

  function handleAskEvent(line) {
    var raw = String(line || "").trim()
    if (!raw) return
    var ev = null
    try { ev = JSON.parse(raw) } catch (e) { return }
    if (!ev || !ev.type) return

    if (ev.type === "meta") {
      var prov = String(ev.provider || "")
      var mod = String(ev.model || "")
      root.providerLabel = (prov && mod && prov !== mod) ? (prov + " · " + mod) : (mod || prov)
      root.answerUsedWebSearch = (ev.webSearch === true)
    } else if (ev.type === "delta") {
      root.streamingText += String(ev.text || "")
      Qt.callLater(root.scrollAnswersToBottom)
    } else if (ev.type === "done") {
      if (root.streamingText.length > 0) {
        var nextMessages = root.messages.slice()
        nextMessages.push({ role: "assistant", text: root.streamingText })
        root.messages = nextMessages
        if (root.continuingPinned) root.pinnedDirty = true
      }
      root.streaming = false
      root.streamingText = ""
      Qt.callLater(root.scrollAnswersToBottom)
    } else if (ev.type === "error") {
      root.streaming = false
      root.streamingText = ""
      root.errorMessage = strings.t("error.askFailed").arg(String(ev.message || "unknown error"))
    }
  }

  function runQuickChipAt(index) {
    var chips = root.activeQuickChips
    if (!Array.isArray(chips) || index < 0 || index >= chips.length) return
    var chip = chips[index]
    if (!chip) return
    if (chip.action === "extract_text") {
      root.extractAndCopyText()
      return
    }
    var targetLang = (root.userConfig && root.userConfig.translateLanguage)
      ? String(root.userConfig.translateLanguage).trim()
      : "English"
    if (!targetLang) targetLang = "English"
    var rendered = Logic.renderChipPrompt(chip.prompt, { language: targetLang })
    if (!rendered) return
    var explicitTask = (chip.task && chip.task !== "auto") ? chip.task : root.inferTask("")
    root.submitPrompt(rendered, explicitTask)
  }

  function runQuickChip(kind) {
    if (kind === "explain") {
      root.submitPrompt("Explain what is shown here clearly and concisely.", root.inferTask(""))
    } else if (kind === "summarize") {
      root.submitPrompt("Summarize the key points shown here in concise bullets.", root.inferTask(""))
    } else if (kind === "translate") {
      var targetLang = (root.userConfig && root.userConfig.translateLanguage)
        ? String(root.userConfig.translateLanguage).trim()
        : "English"
      if (!targetLang) targetLang = "English"
      root.submitPrompt(
        "Translate any visible text here into " + targetLang + ". If it is already in " + targetLang + ", briefly clarify any jargon or idioms.",
        "translate"
      )
    } else if (kind === "extract") {
      root.extractAndCopyText()
    }
  }

  function openSafeQrUrl(url) {
    var clean = String(url || "").trim()
    if (!Logic.isSafeHttpUrl(clean)) {
      root.showToast(strings.t("status.invalidUrl"))
      return
    }
    Quickshell.execDetached(["/usr/bin/python3", root.pluginDir + "/scripts/actions.py", "open-url", clean])
    root.showToast(strings.t("status.openedUrl"))
    root.dismiss()
  }

  function runCommandInTerminal(cmd) {
    var clean = String(cmd || "").trim()
    if (!clean) return
    Util.execArgv(["/usr/bin/python3", root.pluginDir + "/scripts/actions.py", "run-in-terminal", clean])
    root.dismiss()
  }

  function contextActionLabel(action) {
    if (!action || !action.labelKey) return ""
    if (action.kind === "compare_regions" && Number(action.count || 0) > 2) {
      return strings.t(action.labelKey).arg(Commons.I18n.formatNumber(Number(action.count)))
    }
    if (action.kind === "auto_translate") {
      return strings.t(action.labelKey).arg(String(action.targetLanguage || "English"))
    }
    return strings.t(action.labelKey)
  }

  function runContextAction(action) {
    if (!action || !action.kind) return
    if (action.kind === "qr_open") {
      root.openSafeQrUrl(action.payload)
    } else if (action.kind === "qr_copy") {
      root.copyText(action.payload)
    } else if (action.kind === "compare_regions") {
      var n = Math.max(2, root.selectionRects.length)
      var promptText = n === 2
        ? "Compare pinned regions #1 and #2 side by side. Highlight key differences, similarities, and any notable discrepancies concisely."
        : ("Compare the " + n + " pinned regions (#1 to #" + n + ") side by side. Highlight key differences, similarities, and any notable discrepancies concisely.")
      root.submitPrompt(promptText, "vision")
    } else if (action.kind === "diagnose") {
      root.submitPrompt(
        "Diagnose the error, stack trace, or failure shown here. Briefly explain the root cause and give the exact fix or command.",
        root.inferTask("")
      )
    } else if (action.kind === "auto_translate") {
      var lang = String(action.targetLanguage || (root.userConfig && root.userConfig.translateLanguage) || "English").trim() || "English"
      root.submitPrompt(
        "Translate the visible text here into " + lang + " naturally and accurately, preserving formatting where helpful.",
        "translate"
      )
    } else if (action.kind === "extract_table") {
      root.submitPrompt(
        "Extract the table shown here accurately. Present a concise Markdown table first, followed by a fenced ```csv code block with the exact same rows so it can be copied directly.",
        root.inferTask("")
      )
    } else if (action.kind === "review_diff") {
      root.submitPrompt(
        "Review the git diff shown here concisely. Flag any bugs, regressions, edge cases, or risky changes.",
        "vision"
      )
    } else if (action.kind === "review_code") {
      root.submitPrompt(
        "Review the code shown here concisely for bugs, edge cases, and cleaner improvements.",
        "vision"
      )
    }
  }

  function extractAndCopyText(closeAfter, pasteAfter) {
    var shouldClose = closeAfter === true || pasteAfter === true
    var shouldPaste = pasteAfter === true
    // Explicit Text-mode highlight already has the selected string ready.
    if (root.selectedText.trim().length > 0 && !root.selectionRect) {
      if (shouldPaste) root.pasteTextAndClose(root.selectedText)
      else if (shouldClose) root.copyTextAndClose(root.selectedText)
      else root.copyText(root.selectedText)
      return
    }
    // Always run full-resolution enhanced cropped OCR for region/full-screen text extraction
    // instead of reusing downscaled background TSV words.
    if (!root.screenshotPath) return
    root.extractCloseAfter = shouldClose
    root.extractPasteAfter = shouldPaste
    root.toastMessage = strings.t("status.extractingText")
    toastTimer.stop()
    var args = ["/usr/bin/python3", root.pluginDir + "/scripts/ocr.py", root.screenshotPath, "--text-only"]
    var crops = root.currentImageCrops()
    for (var i = 0; i < crops.length; i++) {
      var c = crops[i]
      if (c && c.w > 0 && c.h > 0) {
        args.push("--crop")
        args.push(c.x + "," + c.y + "," + c.w + "," + c.h)
      }
    }
    if (extractProc.running) {
      root.extractCancelled = true
      root.pendingExtractCommand = args
      extractProc.running = false
    } else {
      root.extractCancelled = false
      root.pendingExtractCommand = null
      extractProc.command = args
      extractProc.running = true
    }
  }

  function notifyCopied() {
    if (!root.omarchyPath) return
    Quickshell.execDetached([
      root.omarchyPath + "/bin/omarchy-notification-send",
      "-g", "󰅎",
      strings.t("status.copiedToClipboard")
    ])
  }

  function copyText(text) {
    var s = String(text || "")
    if (!s) return
    // Detach wl-copy directly so dismissing ScreenLens to paste can never
    // tear down the clipboard process before the selection is committed.
    Quickshell.execDetached(["wl-copy", "--", s.slice(0, 65536)])
    root.showToast(strings.t("status.copiedToClipboard"))
  }

  function copyTextAndClose(text) {
    var s = String(text || "")
    if (!s) return
    Quickshell.execDetached(["wl-copy", "--", s.slice(0, 65536)])
    root.notifyCopied()
    root.dismiss()
  }

  function pasteTextAndClose(text) {
    var s = String(text || "")
    if (!s) return
    Quickshell.execDetached([
      "/usr/bin/python3",
      root.pluginDir + "/scripts/actions.py",
      "paste-text",
      s.slice(0, 65536)
    ])
    root.dismiss()
  }

  function pasteContextOrAnswer() {
    if (root.selectedText) {
      root.pasteTextAndClose(root.selectedText)
      return
    }
    var ans = root.latestAssistantText()
    if (ans) {
      root.pasteTextAndClose(ans)
      return
    }
    if (root.selectionRect) {
      root.extractAndCopyText(true, true)
    }
  }

  function copySelectedImage(closeAfter) {
    if (!root.screenshotPath) return
    var args = ["/usr/bin/python3", root.pluginDir + "/scripts/actions.py", "copy-image", root.screenshotPath]
    var crop = root.currentImageCrop()
    if (crop) {
      args.push("--crop")
      args.push(crop.x + "," + crop.y + "," + crop.w + "," + crop.h)
    }
    if (closeAfter === true) {
      args.push("--delete-after")
      root.keepScreenshotOnClose = true
    }
    Quickshell.execDetached(args)
    if (closeAfter === true) {
      root.notifyCopied()
      root.dismiss()
    } else {
      root.showToast(strings.t("status.copiedToClipboard"))
    }
  }

  function latestAssistantText() {
    if (root.streamingText) return root.streamingText
    for (var i = root.messages.length - 1; i >= 0; i--) {
      if (root.messages[i].role === "assistant" && root.messages[i].text) {
        return root.messages[i].text
      }
    }
    return ""
  }

  function copyContextOrAnswer(closeAfter) {
    var shouldClose = closeAfter === true
    if (root.selectedText) {
      if (shouldClose) root.copyTextAndClose(root.selectedText)
      else root.copyText(root.selectedText)
      return
    }
    var ans = root.latestAssistantText()
    if (ans) {
      if (shouldClose) root.copyTextAndClose(ans)
      else root.copyText(ans)
      return
    }
    if (root.selectionRect) {
      root.copySelectedImage(shouldClose)
    }
  }

  function handoffToAgent() {
    var allMsgs = []
    for (var i = 0; i < root.messages.length; i++) {
      var m = root.messages[i]
      if (!m) continue
      allMsgs.push({
        role: m.role,
        text: root.redactSecrets ? Logic.redactText(m.text, root.detectedSecrets) : m.text
      })
    }
    if (root.streamingText.trim().length > 0) {
      allMsgs.push({
        role: "assistant",
        text: root.redactSecrets ? Logic.redactText(root.streamingText, root.detectedSecrets) : root.streamingText
      })
    }
    var crop = root.currentImageCrop()
    var cropSpec = crop ? (crop.x + "," + crop.y + "," + crop.w + "," + crop.h) : ""
    var redactRects = root.currentImageRedactRects()
    // Detach directly via Omarchy's login-shell Util.execArgv so tearing down
    // the on-demand overlay can never interrupt the handoff or its terminal.
    var handoffSelected = root.redactSecrets
      ? Logic.redactText(root.selectedText, root.detectedSecrets)
      : root.selectedText
    var handoffDraft = root.redactSecrets
      ? Logic.redactText(promptField.text, root.detectedSecrets)
      : promptField.text
    // Keep screenshot alive for the coding agent (when redactRects is non-empty,
    // actions.py generates a redacted copy and cleans up the original).
    root.keepScreenshotOnClose = true
    Util.execArgv([
      "/usr/bin/python3",
      root.pluginDir + "/scripts/actions.py",
      "handoff-direct",
      "--image", root.screenshotPath,
      "--crop", cropSpec,
      "--redact-rects-json", JSON.stringify(redactRects),
      "--window-class", root.windowClass,
      "--window-title", root.windowTitle,
      "--selected-text", handoffSelected,
      "--draft", handoffDraft,
      "--messages-json", JSON.stringify(allMsgs)
    ])
    root.dismiss()
  }

  function openSettings() {
    root.dismiss()
    Util.execArgv(["omarchy-shell", "screenlens-settings", "open"])
  }

  function toggleVoice() {
    if (root.voiceState === "transcribing") return
    if (root.voiceState === "idle") {
      root.errorMessage = ""
      root.voicePromptBefore = promptField.text
      root.voiceExpectedAfterInsert = ""
      root.voiceLastTranscript = ""
      voiceDedupeTimer.stop()
      voiceStartProc.running = false
      voiceStartProc.running = true
    } else if (root.voiceState === "recording") {
      root.voiceState = "transcribing"
      voiceStopProc.running = false
      voiceStopProc.command = [
        "/usr/bin/python3",
        root.pluginDir + "/scripts/voice.py",
        "stop",
        "--baseline",
        root.voiceBaseline
      ]
      voiceStopProc.running = true
    }
  }

  function scrollAnswersToBottom() {
    if (answerScroll.contentHeight > answerScroll.height) {
      answerScroll.contentY = answerScroll.contentHeight - answerScroll.height
    }
  }

  function handleEscape() {
    if (root.voiceState === "recording") {
      root.voiceState = "idle"
      root.voiceAutoSubmitPending = false
      root.voiceAutoSubmitExplicit = false
      Quickshell.execDetached(["/usr/bin/python3", root.pluginDir + "/scripts/voice.py", "cancel"])
      return
    }
    if (root.streaming) {
      root.cancelStreaming()
      return
    }
    if (root.selectionRect || root.selectedText) {
      root.clearSelection()
      return
    }
    root.dismiss()
  }

  function contextBadgeText() {
    if (root.selectedText) {
      var selTpl = strings.t("context.selectedText")
      return selTpl.indexOf("%1") !== -1
        ? selTpl.arg(Commons.I18n.formatNumber(root.selectedText.length))
        : ("Selected text (" + root.selectedText.length + ")")
    }
    if (root.selectionRects.length > 1) {
      var multiTpl = strings.tn("context.multiRegions", root.selectionRects.length)
      return multiTpl.indexOf("%1") !== -1
        ? multiTpl.arg(Commons.I18n.formatNumber(root.selectionRects.length))
        : (root.selectionRects.length + " regions pinned")
    }
    if (root.selectionRect) {
      var crop = root.currentImageCrop()
      var w = crop ? crop.w : Math.round(root.selectionRect.w)
      var h = crop ? crop.h : Math.round(root.selectionRect.h)
      var regTpl = strings.t("context.region")
      return regTpl.indexOf("%1") !== -1
        ? regTpl.arg(Commons.I18n.formatNumber(w)).arg(Commons.I18n.formatNumber(h))
        : ("Region (" + w + "×" + h + ")")
    }
    if (root.windowClass) {
      return strings.t("context.fullScreen") + " · " + root.windowClass
    }
    return strings.t("context.fullScreen")
  }

  // ---------------------------------------------------------------- processes

  Timer {
    id: toastTimer
    interval: 2200
    repeat: false
    onTriggered: root.toastMessage = ""
  }

  Timer {
    id: voiceDedupeTimer
    interval: 800
    repeat: false
    onTriggered: {
      root.voiceExpectedAfterInsert = ""
      root.voiceLastTranscript = ""
    }
  }

  // Drives crisp activity feedback (braille spinner, progress bar, elapsed seconds)
  // even when compositor animations are turned off (`Style.reduceMotion`).
  Timer {
    id: loadingTimer
    interval: 120
    repeat: true
    running: root.streaming && root.streamingText.length === 0
    onTriggered: {
      root.loadingTick = (root.loadingTick + 1) % 1000
      root.loadingElapsedSec += 0.12
    }
  }

  Timer {
    id: voicePulseTimer
    interval: 110
    repeat: true
    running: root.voiceState === "recording"
    onTriggered: root.voiceTick = (root.voiceTick + 1) % 1000
  }

  Process {
    id: loadCfgProc
    command: ["/usr/bin/python3", root.pluginDir + "/scripts/config.py", "get", "--redact"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok && res.config) {
          root.userConfig = res.config
          root.themeMode = String(res.config.theme || "system")
          root.voiceAutoSubmitEnabled = (res.config.voiceAutoSubmit !== false)
          if (!root.voiceAutoSubmitExplicit && (root.voiceLaunchPending || root.voiceState === "recording")) {
            root.voiceAutoSubmitPending = root.voiceAutoSubmitEnabled
          }
          var defMode = String(res.config.defaultMode || "lasso")
          if (!root.launchModeOverride && (defMode === "lasso" || defMode === "box" || defMode === "text") && !root.selectionRect && !root.selectedText) {
            root.mode = defMode
          }
          if (!root.draggingCanvas) root.recomputeDetections()
        }
      }
    }
  }

  Process {
    id: captureProc
    command: ["/usr/bin/python3", root.pluginDir + "/scripts/capture.py"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.capturing = false
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (!res || !res.ok || !res.imagePath) {
          var err = res && res.error ? res.error : "capture failed"
          Quickshell.execDetached([
            root.omarchyPath + "/bin/omarchy-notification-send",
            "ScreenLens",
            Logic.neutralizeMarkup(strings.t("error.captureFailed").arg(err))
          ])
          root.dismiss()
          return
        }
        root.screenshotPath = res.imagePath
        root.imageWidth = Number(res.imageWidth) || 0
        root.imageHeight = Number(res.imageHeight) || 0
        root.windowClass = String(res.windowClass || "")
        root.windowTitle = String(res.windowTitle || "")
        root.opened = true

        root.ocrLoading = true
        ocrProc.command = ["/usr/bin/python3", root.pluginDir + "/scripts/ocr.py", root.screenshotPath]
        ocrProc.running = false
        ocrProc.running = true

        if (root.pendingContinueFile) {
          var cFile = root.pendingContinueFile
          root.pendingContinueFile = ""
          root.readEphemPayload(cFile, "continue")
        } else if (root.pendingRestoreFile) {
          var rFile = root.pendingRestoreFile
          root.pendingRestoreFile = ""
          root.readEphemPayload(rFile, "restore")
        }

        Qt.callLater(function() {
          promptField.forceActiveFocus()
          if (root.voiceLaunchPending) {
            root.voiceLaunchPending = false
            root.toggleVoice()
          }
        })
      }
    }
  }

  Process {
    id: ocrProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.ocrLoading = false
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok && Array.isArray(res.words)) {
          root.rawOcrWords = res.words
          root.rawOcrCodes = Array.isArray(res.codes) ? res.codes : []
          root.remapOcrWords()
        }
      }
    }
  }

  Process {
    id: utilOcrProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (root.selectionRects.length !== 1) return
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok && res.text) {
          root.croppedUtilityText = String(res.text).trim()
          if (!root.draggingCanvas) root.recomputeDetections()
        }
      }
    }
  }

  Process {
    id: extractProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (root.extractCancelled) return
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        var extracted = (res && res.ok && res.text) ? String(res.text).trim() : ""
        if (!extracted && root.selectionRect && root.ocrWords.length > 0) {
          var fallback = Logic.extractWordsInRect(root.ocrWords, root.selectionRect)
          if (fallback && fallback.text) extracted = String(fallback.text).trim()
        }
        if (extracted) {
          var closeAfter = root.extractCloseAfter
          var pasteAfter = root.extractPasteAfter
          root.extractCloseAfter = false
          root.extractPasteAfter = false
          root.selectedText = extracted
          root.recomputeDetections()
          if (pasteAfter) root.pasteTextAndClose(extracted)
          else if (closeAfter) root.copyTextAndClose(extracted)
          else root.copyText(extracted)
        } else if (res && !res.ok && res.error) {
          root.extractCloseAfter = false
          root.extractPasteAfter = false
          root.showToast(String(res.error))
        } else {
          root.extractCloseAfter = false
          root.extractPasteAfter = false
          root.showToast(strings.t("status.noTextFound"))
        }
      }
    }
    onExited: {
      if (root.pendingExtractCommand) {
        var nextCmd = root.pendingExtractCommand
        root.pendingExtractCommand = null
        root.extractCancelled = false
        extractProc.command = nextCmd
        extractProc.running = true
      } else {
        root.extractCancelled = false
      }
    }
  }

  Process {
    id: askProc
    stdinEnabled: true
    command: ["/usr/bin/python3", root.pluginDir + "/scripts/ask.py"]
    onStarted: askProc.write(root.pendingAskJson + "\n")
    stdout: SplitParser {
      onRead: function(line) {
        if (!root.askCancelled) root.handleAskEvent(line)
      }
    }
    onExited: function(code) {
      if (root.askCancelled) {
        root.askCancelled = false
        if (root.pendingAskRestart) {
          root.pendingAskRestart = false
          askProc.running = true
        }
        return
      }
      if (root.streaming) {
        var hadPartial = root.streamingText.length > 0
        if (hadPartial) {
          var nextMessages = root.messages.slice()
          nextMessages.push({ role: "assistant", text: root.streamingText })
          root.messages = nextMessages
          if (root.continuingPinned) root.pinnedDirty = true
        } else if (code !== 0 && !root.errorMessage) {
          root.errorMessage = strings.t("error.askFailed").arg("exit " + code)
        }
        root.streaming = false
        root.streamingText = ""
      }
    }
  }

  Process {
    id: ephemWriteProc
    stdinEnabled: true
    command: ["/usr/bin/python3", root.pluginDir + "/scripts/actions.py", "ephem-write", "-"]
    onStarted: ephemWriteProc.write(root.pendingEphemWriteJson + "\n")
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var purpose = root.pendingEphemWritePurpose
        root.pendingEphemWritePurpose = ""
        root.pendingEphemWriteJson = ""
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok && res.path) {
          if (purpose === "pin") {
            Util.execArgv(["omarchy-shell", "screenlens-settings", "showPinFromFile", res.path])
          } else if (purpose === "stash") {
            Util.execArgv(["omarchy-shell", "screenlens-settings", "stashLastThread", res.path])
          }
        }
        root.dismissNow()
      }
    }
  }

  Process {
    id: ephemReadProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var purpose = root.pendingEphemReadPurpose
        root.pendingEphemReadPurpose = ""
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok && res.data) {
          root.restoreThreadOntoLiveScreen(res.data, purpose === "continue")
        }
      }
    }
  }

  Process {
    id: voiceStartProc
    command: ["/usr/bin/python3", root.pluginDir + "/scripts/voice.py", "start"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok) {
          root.voiceBaseline = String(res.baseline || "")
          root.voiceState = "recording"
        } else {
          root.voiceState = "idle"
          root.errorMessage = strings.t("error.voiceFailed").arg(res && res.error ? res.error : "failed to start")
        }
      }
    }
  }

  Process {
    id: voiceStopProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.voiceState = "idle"
        var shouldAutoSubmit = root.voiceAutoSubmitPending
        root.voiceAutoSubmitPending = false
        root.voiceAutoSubmitExplicit = false
        var res = null
        try { res = JSON.parse(text) } catch (e) { res = null }
        if (res && res.ok) {
          var transcript = String(res.text || "").trim()
          if (transcript) {
            var merged = Logic.mergeVoiceTranscript(root.voicePromptBefore, promptField.text, transcript)
            if (shouldAutoSubmit && merged.trim().length > 0) {
              // Arm dedupe with empty expected text so any late Wayland auto-paste
              // landing after auto-submit is cleanly cleared from promptField.
              root.voiceExpectedAfterInsert = ""
              root.voiceLastTranscript = transcript
              voiceDedupeTimer.restart()
              promptField.text = ""
              root.submitPrompt(merged.trim())
              promptField.forceActiveFocus()
              return
            }
            if (merged !== promptField.text) {
              root.voiceExpectedAfterInsert = merged
              root.voiceLastTranscript = transcript
              voiceDedupeTimer.restart()
              promptField.text = merged
            }
            promptField.cursorPosition = promptField.text.length
            promptField.forceActiveFocus()
          }
        } else {
          root.errorMessage = strings.t("error.voiceFailed").arg(res && res.error ? res.error : "failed to transcribe")
        }
      }
    }
  }

  // ---------------------------------------------------------------- overlay UI

  Ui.OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "screenlens"

    onWidthChanged: if (root.rawOcrWords.length > 0 || root.rawOcrCodes.length > 0) root.remapOcrWords()
    onHeightChanged: if (root.rawOcrWords.length > 0 || root.rawOcrCodes.length > 0) root.remapOcrWords()

    // Canvas gesture MouseArea (handles lasso drawing, OCR text drag, and
    // interactive crop move/resize handles cleanly without MouseArea conflicts).
    MouseArea {
      id: canvasMouse
      anchors.fill: parent
      hoverEnabled: true
      preventStealing: true
      cursorShape: root.mode === "text"
        ? Qt.IBeamCursor
        : (root.shiftKeyHeld && !root.draggingCanvas
            ? Qt.CrossCursor
            : root.cursorForHandle(root.dragHandle || root.hoverHandle))

      onPressed: function(mouse) {
        if (mouse.button !== Qt.LeftButton) return

        if (root.mode === "text") {
          root.draggingCanvas = true
          root.selectionRects = []
          root.activeRegionIndex = -1
          root.hoverRegionIndex = -1
          root.hoverHandle = ""
          root.textDragStartPoint = { x: mouse.x, y: mouse.y }
          root.textDragStartIdx = Logic.hitTestWord(root.ocrWords, mouse.x, mouse.y, 28)
          if (root.textDragStartIdx >= 0) {
            var single = Logic.selectWordsBetween(root.ocrWords, root.textDragStartIdx, root.textDragStartIdx, null)
            root.setSelectedWords(single.indices, single.text, single.bounds)
          } else {
            root.setSelectedWords([], "", null)
          }
          return
        }

        // In Circle/Box mode: check if grabbing a corner/edge/interior handle on a locked region.
        var shiftHeld = !!(mouse.modifiers & Qt.ShiftModifier) || root.shiftKeyHeld
        if (!shiftHeld && root.selectionRects.length > 0) {
          var hit = Logic.hitTestRegions(root.selectionRects, mouse.x, mouse.y, 12)
          if (hit.index >= 0 && hit.handle) {
            root.draggingCanvas = true
            root.activeRegionIndex = hit.index
            root.hoverRegionIndex = hit.index
            root.hoverHandle = hit.handle
            root.dragRegionIndex = hit.index
            root.dragHandle = hit.handle
            root.dragStartRect = root.selectionRects[hit.index]
            root.dragStartX = mouse.x
            root.dragStartY = mouse.y
            root.setSelectedWords([], "", null)
            return
          }
        }

        // Start a new region drag (Shift+drag pins an additional region).
        root.draggingCanvas = true
        root.dragRegionIndex = -1
        root.dragHandle = ""
        root.dragStartRect = null
        root.hoverRegionIndex = -1
        root.hoverHandle = ""
        root.setSelectedWords([], "", null)
        root.lassoPinMode = shiftHeld && root.selectionRects.length > 0
        if (!root.lassoPinMode) {
          root.selectionRects = []
          root.activeRegionIndex = -1
        }
        if (root.mode === "box") {
          root.lassoPoints = []
          root.lassoPathPoints = []
          root.boxStartPoint = { x: mouse.x, y: mouse.y }
          root.boxPreviewRect = null
        } else {
          root.boxStartPoint = null
          root.boxPreviewRect = null
          root.lassoPoints = [{ x: mouse.x, y: mouse.y }]
          root.lassoPathPoints = [Qt.point(mouse.x, mouse.y)]
        }
      }

      onPositionChanged: function(mouse) {
        if (!root.draggingCanvas) {
          if (root.isRegionMode && root.selectionRects.length > 0 && !root.shiftKeyHeld) {
            var hHit = Logic.hitTestRegions(root.selectionRects, mouse.x, mouse.y, 12)
            root.hoverRegionIndex = hHit.index
            root.hoverHandle = hHit.handle
          } else if (root.hoverRegionIndex !== -1 || root.hoverHandle !== "") {
            root.hoverRegionIndex = -1
            root.hoverHandle = ""
          }
          return
        }

        if (root.mode === "text") {
          var endIdx = Logic.hitTestWord(root.ocrWords, mouse.x, mouse.y, 32)
          var dragRect = null
          if (root.textDragStartPoint) {
            dragRect = {
              x: Math.min(root.textDragStartPoint.x, mouse.x),
              y: Math.min(root.textDragStartPoint.y, mouse.y),
              w: Math.abs(mouse.x - root.textDragStartPoint.x),
              h: Math.abs(mouse.y - root.textDragStartPoint.y)
            }
          }
          var sel = Logic.selectWordsBetween(root.ocrWords, root.textDragStartIdx, endIdx, dragRect)
          root.setSelectedWords(sel.indices, sel.text, sel.bounds)
          return
        }

        // Live move or resize of an existing locked crop region.
        if (root.dragRegionIndex >= 0 && root.dragHandle && root.dragStartRect) {
          var updated = Logic.applyCropDrag(
            root.dragStartRect,
            root.dragHandle,
            mouse.x - root.dragStartX,
            mouse.y - root.dragStartY,
            panel.width,
            panel.height,
            16
          )
          var nextRects = root.selectionRects.slice()
          nextRects[root.dragRegionIndex] = updated
          root.selectionRects = nextRects
          return
        }

        if (root.mode === "box" && root.boxStartPoint) {
          root.boxPreviewRect = Logic.computeBoxRect(
            root.boxStartPoint.x,
            root.boxStartPoint.y,
            mouse.x,
            mouse.y,
            panel.width,
            panel.height,
            2
          )
          return
        }

        var pts = root.lassoPoints.slice()
        var last = pts.length > 0 ? pts[pts.length - 1] : null
        if (!last || Math.hypot(mouse.x - last.x, mouse.y - last.y) >= 4) {
          pts.push({ x: mouse.x, y: mouse.y })
          root.lassoPoints = pts
          var pathPts = root.lassoPathPoints.slice()
          pathPts.push(Qt.point(mouse.x, mouse.y))
          root.lassoPathPoints = pathPts
        }
      }

      onReleased: function(mouse) {
        if (!root.draggingCanvas) return
        root.draggingCanvas = false

        if (root.dragRegionIndex >= 0) {
          root.dragRegionIndex = -1
          root.dragHandle = ""
          root.dragStartRect = null
          var postHit = Logic.hitTestRegions(root.selectionRects, mouse.x, mouse.y, 12)
          root.hoverRegionIndex = postHit.index
          root.hoverHandle = postHit.handle
          root.recomputeDetections()
          root.probeCroppedUtility()
          promptField.forceActiveFocus()
          return
        }

        if (root.isRegionMode) {
          var rect = null
          if (root.mode === "box" && root.boxStartPoint) {
            rect = Logic.computeBoxRect(
              root.boxStartPoint.x,
              root.boxStartPoint.y,
              mouse.x,
              mouse.y,
              panel.width,
              panel.height,
              8
            )
          } else {
            var pts = root.lassoPoints.slice()
            pts.push({ x: mouse.x, y: mouse.y })
            rect = Logic.computeSelectionRect(pts, panel.width, panel.height, 8)
          }
          var pin = root.lassoPinMode || ((!!(mouse.modifiers & Qt.ShiftModifier) || root.shiftKeyHeld) && root.selectionRects.length > 0)
          if (rect) {
            if (pin) {
              if (root.selectionRects.length >= root.maxPinnedRegions) {
                root.showToast(strings.t("status.maxRegions").arg(Commons.I18n.formatNumber(root.maxPinnedRegions)))
              } else {
                var pinned = root.selectionRects.slice()
                pinned.push(rect)
                root.selectionRects = pinned
                root.activeRegionIndex = pinned.length - 1
              }
            } else {
              root.selectionRects = [rect]
              root.activeRegionIndex = 0
            }
          }
          root.lassoPoints = []
          root.lassoPathPoints = []
          root.boxStartPoint = null
          root.boxPreviewRect = null
          root.lassoPinMode = false
          root.recomputeDetections()
          root.probeCroppedUtility()
        } else if (root.mode === "text") {
          root.recomputeDetections()
          if (root.autoPasteOnRelease && root.selectedText.trim().length > 0) {
            root.pasteTextAndClose(root.selectedText)
            return
          }
          if (root.autoCopyOnRelease && root.selectedText.trim().length > 0) {
            root.copyTextAndClose(root.selectedText)
            return
          }
        }
        promptField.forceActiveFocus()
      }

      onCanceled: {
        root.draggingCanvas = false
        root.dragRegionIndex = -1
        root.dragHandle = ""
        root.dragStartRect = null
        root.lassoPoints = []
        root.lassoPathPoints = []
        root.boxStartPoint = null
        root.boxPreviewRect = null
        root.lassoPinMode = false
        root.recomputeDetections()
      }

      onExited: {
        if (!root.draggingCanvas) {
          root.hoverRegionIndex = -1
          root.hoverHandle = ""
        }
      }
    }

    SLUi.CropOverlay {
      id: cropOverlay
      anchors.fill: parent
      regions: root.selectionRects
      imgCrops: root.currentImageCrops()
      previewRect: root.boxPreviewRect
      previewImgCrop: root.boxPreviewRect
        ? Logic.logicalToImageRect(root.boxPreviewRect, panel.width, panel.height, root.imageWidth, root.imageHeight)
        : null
      activeIndex: root.activeRegionIndex
      hoverIndex: root.dragRegionIndex >= 0 ? root.dragRegionIndex : root.hoverRegionIndex
      activeHandle: root.dragHandle || root.hoverHandle
      scrimColor: root.frostedBlur
        ? Util.alpha(root.scrimColor, Math.min(0.48, root.scrimColor.a > 0 ? root.scrimColor.a : 0.48))
        : root.scrimColor
      accentColor: root.accentColor
      bgColor: root.bgColor
      fgColor: root.fgColor
      cornerRadius: root.cornerRadius
      uiFont: root.uiFont
      onRemoveRequested: function(idx) { root.removeRegion(idx) }
    }

    // Visual secret highlights & live blackout redaction bars on detected credentials.
    Repeater {
      model: (root.detectedSecrets && Array.isArray(root.detectedSecrets.logicalRects))
        ? root.detectedSecrets.logicalRects
        : []
      delegate: Rectangle {
        required property var modelData
        x: modelData.x
        y: modelData.y
        width: modelData.w
        height: modelData.h
        radius: Math.min(3, root.cornerRadius)
        color: root.redactSecrets ? "#f5080a0e" : Util.alpha(root.urgentColor, 0.14)
        border.width: 1
        border.color: root.redactSecrets ? Util.alpha(root.accentColor, 0.85) : Util.alpha(root.urgentColor, 0.72)

        PlainText {
          visible: root.redactSecrets && parent.width >= Style.space(22) && parent.height >= Style.space(14)
          anchors.centerIn: parent
          text: "󰈉"
          color: Util.alpha(root.accentColor, 0.90)
          font.family: root.uiFont
          font.pixelSize: Math.min(Style.font.caption, Math.max(9, parent.height - 4))
        }
      }
    }

    SLUi.EdgeGlow {
      id: edgeGlow
      anchors.fill: parent
      opened: root.opened
      glowColor: root.voiceState === "recording" ? root.urgentColor : root.accentColor
      activeBoost: root.draggingCanvas || root.streaming || root.voiceState === "recording"
    }

    // Native Qt Quick OCR word highlight boxes (visible only in Select Text mode).
    Item {
      anchors.fill: parent
      visible: root.mode === "text" && root.ocrWords.length > 0

      Repeater {
        model: root.mode === "text" ? root.ocrWords : []
        delegate: Rectangle {
          readonly property bool isSelected: root.selectedWordMap[index] === true
          x: modelData.x - 1
          y: modelData.y - 1
          width: modelData.w + 2
          height: modelData.h + 2
          radius: Math.min(3, Math.max(2, root.cornerRadius))
          color: isSelected
            ? Util.alpha(root.accentColor, 0.38)
            : Util.alpha(root.fgColor, 0.13)
          border.width: isSelected ? 1 : 0
          border.color: Util.alpha(root.accentColor, 0.90)
        }
      }
    }

    // Native GPU-rendered luminous 3-layer freehand lasso stroke while dragging.
    Shape {
      anchors.fill: parent
      visible: root.draggingCanvas && root.dragRegionIndex < 0 && root.mode === "lasso" && root.lassoPathPoints.length > 1
      preferredRendererType: Shape.CurveRenderer
      antialiasing: true

      // Outer ambient halo
      ShapePath {
        fillColor: "transparent"
        strokeColor: Util.alpha(root.accentColor, 0.16)
        strokeWidth: 20
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathPolyline { path: root.lassoPathPoints }
      }

      // Mid accent glow
      ShapePath {
        fillColor: "transparent"
        strokeColor: Util.alpha(root.accentColor, 0.44)
        strokeWidth: 9
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathPolyline { path: root.lassoPathPoints }
      }

      // Primary stroke
      ShapePath {
        fillColor: "transparent"
        strokeColor: root.accentColor
        strokeWidth: 3.5
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathPolyline { path: root.lassoPathPoints }
      }

      // Bright luminous filament core
      ShapePath {
        fillColor: "transparent"
        strokeColor: "#b8ffffff"
        strokeWidth: 1.5
        capStyle: ShapePath.RoundCap
        joinStyle: ShapePath.RoundJoin
        PathPolyline { path: root.lassoPathPoints }
      }
    }

    // Floating quick actions right beside an active region or OCR text selection.
    Ui.BorderSurface {
      id: selectionBar
      readonly property var anchorBounds: root.selectedTextBounds || root.selectionRect
      readonly property real preferredX: anchorBounds
        ? Logic.clamp(anchorBounds.x + anchorBounds.w - width, Style.gapsOut, Math.max(Style.gapsOut, panel.width - width - Style.gapsOut))
        : 0
      // Avoid overlapping the top-left #N remove badge when 2+ regions are pinned.
      readonly property bool coversMultiBadge: !!anchorBounds
        && root.selectionRects.length > 1
        && !root.selectedTextBounds
        && preferredX < (anchorBounds.x + Style.space(136))
      readonly property real belowY: anchorBounds ? (anchorBounds.y + anchorBounds.h + Style.space(8)) : 0
      readonly property real maxBelowY: panel.height - dockContainer.height - height - Style.space(24)
      visible: !!anchorBounds && !root.draggingCanvas
      color: root.surfaceFill
      borderSpec: root.cardBorderSpec
      radius: root.cornerRadius
      padding: Style.spacing.xs
      implicitWidth: selectionRow.implicitWidth + padding * 2 + Border.left(borderSpec) + Border.right(borderSpec)
      implicitHeight: selectionRow.implicitHeight + padding * 2 + Border.top(borderSpec) + Border.bottom(borderSpec)
      x: preferredX
      y: anchorBounds
        ? ((coversMultiBadge && belowY <= maxBelowY)
            ? belowY
            : (anchorBounds.y > height + Style.space(64)
                ? anchorBounds.y - height - Style.space(8)
                : Math.min(maxBelowY, belowY)))
        : 0

      SLUi.FloatingShadow { anchors.fill: parent; radius: selectionBar.radius }

      Row {
        id: selectionRow
        anchors.centerIn: parent
        spacing: Style.spacing.xs

        // Instant 0 ms local conversion / math result pill (1-click copy, zero API call)
        Rectangle {
          id: localUtilPill
          visible: !!root.localUtilityResult
          anchors.verticalCenter: parent.verticalCenter
          radius: Math.min(4, root.cornerRadius)
          color: utilHover.hovered ? Qt.lighter(root.accentColor, 1.08) : root.accentColor
          border.width: 1
          border.color: utilHover.hovered ? Util.alpha(root.onAccentInk, 0.35) : Util.alpha(root.onAccentInk, 0.18)
          implicitWidth: utilRow.implicitWidth + Style.space(16)
          implicitHeight: Style.space(26)

          Row {
            id: utilRow
            anchors.centerIn: parent
            spacing: Style.space(5)

            // Live color preview dot when localUtilityResult is a color (#hex / rgb / hsl)
            Rectangle {
              visible: !!(root.localUtilityResult && root.localUtilityResult.swatch)
              anchors.verticalCenter: parent.verticalCenter
              width: Style.space(10)
              height: Style.space(10)
              radius: width / 2
              color: (root.localUtilityResult && root.localUtilityResult.swatch) ? root.localUtilityResult.swatch : "transparent"
              border.width: 1
              border.color: Util.alpha(root.onAccentInk, 0.55)
            }

            PlainText {
              visible: !(root.localUtilityResult && root.localUtilityResult.swatch)
              anchors.verticalCenter: parent.verticalCenter
              text: root.localUtilityResult ? root.localUtilityResult.icon : "󰃬"
              color: root.onAccentInk
              font.family: root.uiFont
              font.pixelSize: Style.font.bodySmall
            }

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: root.localUtilityResult ? root.localUtilityResult.label : ""
              color: root.onAccentInk
              font.family: root.uiFont
              font.pixelSize: Style.font.bodySmall
              font.bold: true
            }
          }

          HoverHandler { id: utilHover; cursorShape: Qt.PointingHandCursor }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: function(mouse) {
              if (!root.localUtilityResult) return
              if (mouse.modifiers & Qt.ShiftModifier) root.copyTextAndClose(root.localUtilityResult.copyValue)
              else root.copyText(root.localUtilityResult.copyValue)
            }
          }

          Ui.PanelToolTip {
            visible: utilHover.hovered && !!root.localUtilityResult
            text: root.localUtilityResult
              ? (root.localUtilityResult.detail + " · " + strings.t("action.shiftClickCopyClose"))
              : ""
          }
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: !!root.activeQrAction
          text: root.activeQrAction ? root.contextActionLabel(root.activeQrAction) : ""
          iconText: root.activeQrAction ? root.activeQrAction.icon : "󰐲"
          selected: true
          onClicked: if (root.activeQrAction) root.runContextAction(root.activeQrAction)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: !!root.activeCompareAction
          text: root.activeCompareAction ? root.contextActionLabel(root.activeCompareAction) : ""
          iconText: root.activeCompareAction ? root.activeCompareAction.icon : "󱒒"
          selected: true
          onClicked: if (root.activeCompareAction) root.runContextAction(root.activeCompareAction)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: !!root.activeTranslateAction
          text: root.activeTranslateAction ? root.contextActionLabel(root.activeTranslateAction) : ""
          iconText: "󰗊"
          selected: true
          onClicked: if (root.activeTranslateAction) root.runContextAction(root.activeTranslateAction)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: root.selectedText.length > 0 && !root.selectionRect
          text: strings.t("action.copyText")
          iconText: "󰆏"
          onClicked: root.copyText(root.selectedText)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: !!root.selectionRect
          text: strings.t("action.copyText")
          iconText: "󰗧"
          onClicked: root.extractAndCopyText(false)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: !!root.selectionRect
          text: strings.t("action.copyImage")
          iconText: "󰋩"
          onClicked: root.copySelectedImage(false)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: root.selectedText.length > 0 || !!root.selectionRect
          text: !root.selectionRect
            ? strings.t("action.copyAndClose")
            : (root.regionHasText ? strings.t("action.textAndClose") : strings.t("action.imageAndClose"))
          iconText: "󰅎"
          tooltipText: strings.t("action.copyAndCloseTooltip")
          onClicked: {
            if (!root.selectionRect) root.copyTextAndClose(root.selectedText)
            else if (root.regionHasText) root.extractAndCopyText(true)
            else root.copySelectedImage(true)
          }
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          visible: root.selectedText.length > 0 && !root.selectionRect
          iconText: "󰆒"
          tooltipText: strings.t("action.pasteAndCloseTooltip")
          onClicked: root.pasteTextAndClose(root.selectedText)
        }

        Ui.Button {
          foreground: root.fgColor
          accent: root.controlAccent
          text: strings.t("action.askSelection")
          iconText: "󰚩"
          selected: true
          onClicked: {
            if (promptField.text.trim().length > 0) root.submitPrompt()
            else root.runQuickChip("explain")
          }
        }

        Ui.Button {
          foreground: root.fgColor
          iconText: "󰆍"
          tooltipText: strings.t("action.handoff")
          onClicked: root.handoffToAgent()
        }

        Ui.Button {
          foreground: root.fgColor
          iconText: "󰅖"
          tooltipText: strings.t("context.clear")
          onClicked: root.clearSelection()
        }
      }
    }

    // --------------------------------------------------------- top mode bar

    Ui.BorderSurface {
      id: topBar
      anchors.top: parent.top
      anchors.topMargin: Math.max(Style.gapsOut, Style.space(16))
      anchors.horizontalCenter: parent.horizontalCenter
      color: root.surfaceFill
      borderSpec: root.cardBorderSpec
      radius: root.cornerRadius
      padding: Style.spacing.xs
      implicitWidth: topRow.implicitWidth + padding * 2 + Border.left(borderSpec) + Border.right(borderSpec) + Style.space(4)
      implicitHeight: topRow.implicitHeight + padding * 2 + Border.top(borderSpec) + Border.bottom(borderSpec)

      opacity: root.opened ? 1 : 0
      scale: root.opened ? 1 : 0.97
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

      SLUi.FloatingShadow { anchors.fill: parent; radius: topBar.radius }
      MouseArea { anchors.fill: parent; onClicked: {} }

      Row {
        id: topRow
        anchors.centerIn: parent
        spacing: Style.spacing.xs

        // Compact recessed 3-way segmented mode switcher (Circle | Box | Text)
        Rectangle {
          id: modeTrack
          anchors.verticalCenter: parent.verticalCenter
          radius: Math.min(4, root.cornerRadius)
          color: root.restFill
          border.width: 1
          border.color: root.hairlineColor
          implicitWidth: modeSegRow.implicitWidth + Style.space(4)
          implicitHeight: modeSegRow.implicitHeight + Style.space(4)

          Row {
            id: modeSegRow
            anchors.centerIn: parent
            spacing: Style.space(2)

            Repeater {
              model: [
                { id: "lasso", icon: "󰴲", label: strings.t("mode.lasso") },
                { id: "box",   icon: "󰒉", label: strings.t("mode.box") },
                { id: "text",  icon: "󰗧", label: strings.t("mode.text") }
              ]
              delegate: Rectangle {
                id: modeSeg
                required property var modelData
                readonly property bool active: root.mode === modelData.id
                radius: Math.min(3, root.cornerRadius)
                color: active ? Util.alpha(root.accentColor, 0.22) : (segHover.hovered ? root.hoverFill : "transparent")
                border.width: active ? 1 : 0
                border.color: Util.alpha(root.accentColor, 0.65)
                implicitWidth: segRow.implicitWidth + Style.space(12)
                implicitHeight: Style.space(24)

                Row {
                  id: segRow
                  anchors.centerIn: parent
                  spacing: Style.space(5)
                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.icon
                    color: modeSeg.active ? root.accentColor : root.mutedInk
                    font.family: root.uiFont
                    font.pixelSize: Style.font.body
                  }
                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.label
                    color: modeSeg.active ? root.fgColor : Util.alpha(root.fgColor, 0.72)
                    font.family: root.uiFont
                    font.pixelSize: Style.font.bodySmall
                    font.bold: modeSeg.active
                  }
                }

                HoverHandler { id: segHover; cursorShape: Qt.PointingHandCursor }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setMode(modelData.id)
                }
              }
            }
          }
        }

        Ui.Button {
          foreground: root.fgColor
          text: strings.t("mode.fullScreen")
          iconText: "󰊓"
          fontSize: Style.font.bodySmall
          visible: !!root.selectionRect || root.selectedText.length > 0
          onClicked: root.clearSelection()
        }

        Rectangle {
          width: 1
          height: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          color: root.hairlineColor
        }

        Row {
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(6)
          leftPadding: Style.space(4)
          rightPadding: Style.space(4)

          // Live OCR status dot
          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(6)
            height: Style.space(6)
            radius: width / 2
            color: root.ocrLoading
              ? root.accentColor
              : (root.ocrWords.length > 0 ? Util.alpha(root.accentColor, 0.78) : root.mutedInk)
          }

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            text: root.ocrLoading
              ? strings.t("hint.ocrLoading")
              : (root.mode === "text"
                  ? (root.autoCopyOnRelease
                      ? strings.t("hint.textAutoCopy")
                      : (root.ocrWords.length > 0
                          ? strings.tn("hint.ocrReady", root.ocrWords.length).arg(Commons.I18n.formatNumber(root.ocrWords.length))
                          : strings.t("hint.ocrEmpty")))
                  : (root.selectionRects.length > 0
                      ? strings.t("hint.lassoLocked")
                      : (root.mode === "box" ? strings.t("hint.box") : strings.t("hint.lasso"))))
            color: Util.alpha(root.fgColor, 0.68)
            font.family: root.uiFont
            font.pixelSize: Style.font.caption
          }
        }

        Rectangle {
          width: 1
          height: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          color: root.hairlineColor
        }

        Ui.Button {
          foreground: root.fgColor
          iconText: "󰒓"
          tooltipText: strings.t("settings.openTooltip")
          onClicked: root.openSettings()
        }

        Ui.Button {
          foreground: root.fgColor
          iconText: "󰅖"
          tooltipText: strings.t("action.close")
          onClicked: root.dismiss()
        }
      }
    }

    // -------------------------------------------------------- bottom dock

    Column {
      id: dockContainer
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.max(Style.gapsOut, Style.space(22))
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(Style.space(760), panel.width - Style.gapsOut * 4)
      spacing: Style.spacing.sm

      opacity: root.opened ? 1 : 0
      scale: root.opened ? 1 : 0.97
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

      // Reel-inspired toast pill with leading accent bar
      Ui.BorderSurface {
        id: toastPill
        visible: root.toastMessage.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        color: root.surfaceFill
        borderSpec: Border.flat(Util.alpha(root.accentColor, 0.45), 1)
        radius: root.cornerRadius
        padding: Style.spacing.xs
        implicitWidth: toastRow.implicitWidth + Style.spacing.md * 2
        implicitHeight: toastRow.implicitHeight + Style.spacing.xs * 2 + Style.space(2)

        SLUi.FloatingShadow { anchors.fill: parent; radius: toastPill.radius }

        Row {
          id: toastRow
          anchors.centerIn: parent
          spacing: Style.space(7)

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(6)
            height: Style.space(6)
            radius: width / 2
            color: root.accentColor
          }

          PlainText {
            id: toastLabel
            anchors.verticalCenter: parent.verticalCenter
            text: root.toastMessage
            color: root.fgColor
            font.family: root.uiFont
            font.pixelSize: Style.font.bodySmall
          }
        }
      }

      // Streaming Answer & Conversation Card
      Ui.BorderSurface {
        id: answerCard
        visible: root.messages.length > 0 || root.streaming || root.errorMessage.length > 0
        width: parent.width
        color: root.surfaceFill
        borderSpec: root.cardBorderSpec
        radius: root.cornerRadius
        padding: Style.spacing.panelPadding
        readonly property real maxBodyHeight: Math.min(panel.height * 0.44, Style.space(440))
        implicitHeight: answerHeader.implicitHeight
          + 1
          + Math.min(maxBodyHeight, Math.max(Style.space(44), answerColumn.implicitHeight + Style.spacing.sm))
          + Style.spacing.panelPadding * 2
          + Style.spacing.sm * 2
          + Border.top(borderSpec) + Border.bottom(borderSpec)

        SLUi.FloatingShadow { anchors.fill: parent; radius: answerCard.radius }
        MouseArea { anchors.fill: parent; onClicked: {} }

        Column {
          anchors.fill: parent
          anchors.topMargin: answerCard.contentTopInset
          anchors.rightMargin: answerCard.contentRightInset
          anchors.bottomMargin: answerCard.contentBottomInset
          anchors.leftMargin: answerCard.contentLeftInset
          spacing: Style.spacing.sm

          // Header row with provider badge + Copy / Continue in Agent / compact Pin, Copy & Close, Clear
          Item {
            id: answerHeader
            width: parent.width
            implicitHeight: Math.max(providerRow.implicitHeight, answerActionRow.implicitHeight)

            Row {
              id: providerRow
              anchors.left: parent.left
              anchors.right: answerActionRow.left
              anchors.rightMargin: Style.spacing.sm
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)
              clip: true

              Rectangle {
                id: provDot
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(7)
                height: Style.space(7)
                radius: width / 2
                color: root.controlAccent
              }

              PlainText {
                id: provNameLabel
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(
                  implicitWidth,
                  Math.max(
                    Style.space(48),
                    providerRow.width
                      - provDot.width
                      - (webBadgeRect.visible ? (webBadgeRect.implicitWidth + providerRow.spacing) : 0)
                      - (thinkingLabel.visible ? (thinkingLabel.implicitWidth + providerRow.spacing) : 0)
                      - providerRow.spacing
                  )
                )
                text: (root.providerLabel || strings.t("app.title")).toUpperCase()
                color: Util.alpha(root.fgColor, 0.72)
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.8
                elide: Text.ElideRight
              }

              Rectangle {
                id: webBadgeRect
                visible: root.answerUsedWebSearch
                anchors.verticalCenter: parent.verticalCenter
                radius: Math.min(3, root.cornerRadius)
                color: Util.alpha(root.controlAccent, 0.16)
                border.width: 1
                border.color: Util.alpha(root.controlAccent, 0.42)
                implicitWidth: webBadgeRow.implicitWidth + Style.space(10)
                implicitHeight: webBadgeRow.implicitHeight + Style.space(4)

                Row {
                  id: webBadgeRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰖟"
                    color: root.controlAccent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                  }

                  PlainText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("status.webGrounded")
                    color: root.controlAccent
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    font.letterSpacing: 0.6
                  }
                }
              }

              PlainText {
                id: thinkingLabel
                visible: root.streaming
                anchors.verticalCenter: parent.verticalCenter
                text: "· " + strings.t("status.thinking")
                color: root.controlAccent
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            Row {
              id: answerActionRow
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.spacing.xs

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                visible: root.latestAssistantText().length > 0
                iconText: "󰐃"
                fontSize: Style.font.bodySmall
                tooltipText: strings.t("action.pinTooltip")
                onClicked: root.pinCurrentAnswer()
              }

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                visible: root.latestAssistantText().length > 0
                text: strings.t("action.copy")
                iconText: "󰆏"
                fontSize: Style.font.bodySmall
                onClicked: root.copyText(root.latestAssistantText())
              }

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                visible: root.latestAssistantText().length > 0
                iconText: "󰅎"
                fontSize: Style.font.bodySmall
                tooltipText: strings.t("action.copyAndCloseTooltip")
                onClicked: root.copyTextAndClose(root.latestAssistantText())
              }

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                visible: root.latestAssistantText().length > 0
                iconText: "󰆒"
                fontSize: Style.font.bodySmall
                tooltipText: strings.t("action.pasteAndCloseTooltip")
                onClicked: root.pasteTextAndClose(root.latestAssistantText())
              }

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                text: strings.t("action.handoff")
                iconText: "󰆍"
                fontSize: Style.font.bodySmall
                bordered: true
                onClicked: root.handoffToAgent()
              }

              Ui.Button {
                foreground: root.fgColor
                accent: root.controlAccent
                iconText: "󰃢"
                fontSize: Style.font.bodySmall
                tooltipText: strings.t("action.newChat")
                onClicked: {
                  root.cancelStreaming()
                  root.messages = []
                  root.errorMessage = ""
                  root.answerUsedWebSearch = false
                  root.pinnedDirty = false
                }
              }
            }
          }

          // Subtle header hairline divider
          Rectangle {
            width: parent.width
            height: 1
            color: root.hairlineColor
          }

          // Scrollable conversation history
          Flickable {
            id: answerScroll
            width: parent.width
            height: Math.min(answerCard.maxBodyHeight, Math.max(Style.space(44), answerColumn.implicitHeight + Style.spacing.xs))
            contentWidth: width
            contentHeight: answerColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }

            Column {
              id: answerColumn
              width: answerScroll.width - Style.space(6)
              spacing: Style.spacing.sm

              Repeater {
                model: root.messages
                delegate: Rectangle {
                  required property var modelData
                  readonly property bool isUser: modelData.role === "user"
                  width: answerColumn.width
                  radius: Math.min(4, root.cornerRadius)
                  color: isUser
                    ? Util.alpha(root.accentColor, 0.11)
                    : Util.alpha(root.fgColor, 0.035)
                  border.width: 1
                  border.color: isUser
                    ? Util.alpha(root.accentColor, 0.25)
                    : Util.alpha(root.fgColor, 0.07)
                  clip: true
                  implicitHeight: (isUser ? userMsgText.implicitHeight : assistantBlocks.implicitHeight) + Style.spacing.sm * 2 + Style.space(4)

                  // Subtle 3 px left accent edge on user prompts
                  Rectangle {
                    visible: parent.isUser
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: Style.space(3)
                    color: root.accentColor
                  }

                  PlainText {
                    id: userMsgText
                    visible: parent.isUser
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: Style.spacing.md + Style.space(3)
                    anchors.rightMargin: Style.spacing.md
                    anchors.topMargin: Style.spacing.sm + Style.space(2)
                    text: modelData.text
                    color: root.fgColor
                    font.family: root.uiFont
                    font.pixelSize: Style.font.body
                    font.bold: true
                    wrapMode: Text.Wrap
                  }

                  SLUi.AnswerBlocks {
                    id: assistantBlocks
                    visible: !parent.isUser
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: Style.spacing.md
                    anchors.rightMargin: Style.spacing.md
                    anchors.topMargin: Style.spacing.sm + Style.space(2)
                    blocks: parent.isUser ? [] : Logic.parseAnswerBlocks(modelData.text)
                    links: parent.isUser ? [] : Logic.extractAnswerLinks(modelData.text)
                    fgColor: root.fgColor
                    accentColor: root.controlAccent
                    hairlineColor: root.hairlineColor
                    hoverFill: root.hoverFill
                    mutedInk: root.mutedInk
                    cornerRadius: root.cornerRadius
                    uiFont: root.uiFont
                    copyLabel: strings.t("action.copy")
                    copyTsvLabel: strings.t("action.copyTsv")
                    copyCsvLabel: strings.t("action.copyCsv")
                    runLabel: strings.t("action.runInTerminal")
                    openLinkLabel: strings.t("action.openLink")
                    onCopyRequested: function(txt) { root.copyText(txt) }
                    onOpenUrlRequested: function(url) { root.openSafeQrUrl(url) }
                    onRunCommandRequested: function(cmd) { root.runCommandInTerminal(cmd) }
                  }
                }
              }

              // Sleek translucent shimmer loading card (animates even with reduced motion)
              Rectangle {
                id: loadingBanner
                visible: root.streaming && root.streamingText.length === 0
                width: answerColumn.width
                radius: Math.min(4, root.cornerRadius)
                color: Util.alpha(root.accentColor, 0.09)
                border.width: 1
                border.color: Util.alpha(root.accentColor, 0.38)
                clip: true
                implicitHeight: loadingRow.implicitHeight + Style.spacing.md * 2 + Style.space(2)

                // 3 px leading accent hairline
                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: Style.space(3)
                  color: root.accentColor
                }

                Item {
                  id: loadingRow
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.leftMargin: Style.spacing.md + Style.space(4)
                  anchors.rightMargin: Style.spacing.md
                  anchors.topMargin: Style.spacing.md
                  implicitHeight: Math.max(spinnerGlyph.implicitHeight, loadingTitle.implicitHeight, elapsedLabel.implicitHeight)

                  PlainText {
                    id: spinnerGlyph
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.spinnerFrames[root.loadingTick % root.spinnerFrames.length]
                    color: root.accentColor
                    font.family: root.uiFont
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                  }

                  PlainText {
                    id: loadingTitle
                    anchors.left: spinnerGlyph.right
                    anchors.leftMargin: Style.spacing.sm
                    anchors.right: elapsedLabel.left
                    anchors.rightMargin: Style.spacing.sm
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.webSearchEnabled ? strings.t("status.searchingWeb") : strings.t("status.analyzing")
                    color: root.fgColor
                    font.family: root.uiFont
                    font.pixelSize: Style.font.body
                    elide: Text.ElideRight
                  }

                  PlainText {
                    id: elapsedLabel
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: Commons.I18n.formatNumber(root.loadingElapsedSec, 1) + "s"
                    color: root.accentColor
                    font.family: root.uiFont
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                // Sweeping 2 px luminous activity hairline along the bottom edge
                Rectangle {
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  height: 2
                  color: Util.alpha(root.accentColor, 0.16)

                  Rectangle {
                    readonly property real trackWidth: parent.width
                    readonly property real barWidth: Math.max(Style.space(56), trackWidth * 0.26)
                    readonly property real phase: ((root.loadingTick * 0.055) % 1.0)
                    x: -barWidth + phase * (trackWidth + barWidth)
                    width: barWidth
                    height: parent.height
                    gradient: Gradient {
                      orientation: Gradient.Horizontal
                      GradientStop { position: 0.0; color: "transparent" }
                      GradientStop { position: 0.5; color: root.accentColor }
                      GradientStop { position: 1.0; color: "transparent" }
                    }
                  }
                }
              }

              // Active streaming reply (structured live with PlainText-safe blocks)
              Rectangle {
                visible: root.streaming && root.streamingText.length > 0
                width: answerColumn.width
                radius: Math.min(4, root.cornerRadius)
                color: Util.alpha(root.fgColor, 0.035)
                border.width: 1
                border.color: Util.alpha(root.accentColor, 0.28)
                implicitHeight: streamBlocks.implicitHeight + Style.spacing.sm * 2 + Style.space(4)

                SLUi.AnswerBlocks {
                  id: streamBlocks
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.leftMargin: Style.spacing.md
                  anchors.rightMargin: Style.spacing.md
                  anchors.topMargin: Style.spacing.sm + Style.space(2)
                  blocks: root.streamingText.length > 0 ? Logic.parseAnswerBlocks(root.streamingText) : []
                  links: []
                  fgColor: root.fgColor
                  accentColor: root.controlAccent
                  hairlineColor: root.hairlineColor
                  hoverFill: root.hoverFill
                  mutedInk: root.mutedInk
                  cornerRadius: root.cornerRadius
                  uiFont: root.uiFont
                  copyLabel: strings.t("action.copy")
                  copyTsvLabel: strings.t("action.copyTsv")
                  copyCsvLabel: strings.t("action.copyCsv")
                  runLabel: strings.t("action.runInTerminal")
                  openLinkLabel: strings.t("action.openLink")
                  onCopyRequested: function(txt) { root.copyText(txt) }
                  onOpenUrlRequested: function(url) { root.openSafeQrUrl(url) }
                  onRunCommandRequested: function(cmd) { root.runCommandInTerminal(cmd) }
                }
              }

              // Inline error box with 3 px urgent leading bar
              Rectangle {
                visible: root.errorMessage.length > 0
                width: answerColumn.width
                radius: Math.min(4, root.cornerRadius)
                color: Util.alpha(root.urgentColor, 0.14)
                border.width: 1
                border.color: Util.alpha(root.urgentColor, 0.52)
                clip: true
                implicitHeight: errText.implicitHeight + Style.spacing.sm * 2 + Style.space(2)

                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: Style.space(3)
                  color: root.urgentColor
                }

                PlainText {
                  id: errText
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.leftMargin: Style.spacing.md + Style.space(3)
                  anchors.rightMargin: Style.spacing.md
                  anchors.topMargin: Style.spacing.sm + Style.space(1)
                  text: root.errorMessage
                  color: root.fgColor
                  font.family: root.uiFont
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.Wrap
                }
              }
            }
          }
        }
      }

      // Quick-action chips row (contextual smart chips + standard chips)
      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.spacing.xs

        Repeater {
          model: root.contextActions
          delegate: Rectangle {
            id: smartChipRect
            required property var modelData
            required property int index
            radius: Math.min(4, root.cornerRadius)
            color: smartChipHover.hovered
              ? Qt.lighter(root.accentColor, 1.08)
              : root.accentColor
            border.width: 1
            border.color: smartChipHover.hovered
              ? Util.alpha(root.onAccentInk, 0.35)
              : Util.alpha(root.onAccentInk, 0.18)
            implicitWidth: smartChipRow.implicitWidth + Style.space(18)
            implicitHeight: Style.space(28)

            SLUi.FloatingShadow { anchors.fill: parent; radius: smartChipRect.radius }

            Row {
              id: smartChipRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.icon
                color: root.onAccentInk
                font.family: root.uiFont
                font.pixelSize: Style.font.body
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.contextActionLabel(modelData)
                color: root.onAccentInk
                font.family: root.uiFont
                font.pixelSize: Style.font.bodySmall
                font.bold: true
              }

              SLUi.KeyCap {
                anchors.verticalCenter: parent.verticalCenter
                label: "Alt+" + (index + 5)
                fgColor: root.onAccentInk
                cornerRadius: root.cornerRadius
                uiFont: root.uiFont
              }
            }

            HoverHandler { id: smartChipHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runContextAction(modelData)
            }

            Ui.PanelToolTip {
              visible: smartChipHover.hovered && !!modelData.payload
              text: String(modelData.payload || "").slice(0, 120)
            }
          }
        }

        Rectangle {
          visible: root.contextActions.length > 0
          anchors.verticalCenter: parent.verticalCenter
          width: 1
          height: Style.space(18)
          color: root.hairlineColor
        }

        Repeater {
          model: root.activeQuickChips
          delegate: Rectangle {
            id: chipRect
            required property var modelData
            required property int index
            radius: Math.min(4, root.cornerRadius)
            color: chipHover.hovered ? root.surfaceFill : Util.alpha(root.bgColor, root.frostedBlur ? 0.78 : 0.92)
            border.width: 1
            border.color: chipHover.hovered ? Util.alpha(root.accentColor, 0.72) : root.hairlineColor
            implicitWidth: chipRow.implicitWidth + Style.space(18)
            implicitHeight: Style.space(28)

            SLUi.FloatingShadow { anchors.fill: parent; radius: chipRect.radius }

            Row {
              id: chipRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.icon
                color: chipHover.hovered ? root.accentColor : Util.alpha(root.fgColor, 0.72)
                font.family: root.uiFont
                font.pixelSize: Style.font.body
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.label
                color: root.fgColor
                font.family: root.uiFont
                font.pixelSize: Style.font.bodySmall
              }

              SLUi.KeyCap {
                anchors.verticalCenter: parent.verticalCenter
                label: modelData.key
                fgColor: root.fgColor
                cornerRadius: root.cornerRadius
                uiFont: root.uiFont
              }
            }

            HoverHandler { id: chipHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.runQuickChipAt(chipRect.index)
            }
          }
        }
      }

      // Main floating prompt bar
      Ui.BorderSurface {
        id: promptBar
        width: parent.width
        color: root.surfaceFill
        borderSpec: root.cardBorderSpec
        radius: root.cornerRadius
        padding: Style.spacing.md
        implicitHeight: promptColumn.implicitHeight + padding * 2 + Border.top(borderSpec) + Border.bottom(borderSpec)

        SLUi.FloatingShadow { anchors.fill: parent; radius: promptBar.radius }
        MouseArea { anchors.fill: parent; onClicked: {} }

        Column {
          id: promptColumn
          anchors.fill: parent
          anchors.topMargin: promptBar.contentTopInset
          anchors.rightMargin: promptBar.contentRightInset
          anchors.bottomMargin: promptBar.contentBottomInset
          anchors.leftMargin: promptBar.contentLeftInset
          spacing: Style.spacing.xs

          // Context badge, Web Search grounding toggle & live voice / OCR status strip
          Item {
            id: promptStatusRow
            width: parent.width
            implicitHeight: Math.max(ctxBadge.implicitHeight, webSearchToggle.implicitHeight, voiceStrip.implicitHeight)

            Rectangle {
              id: ctxBadge
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              radius: Math.min(4, root.cornerRadius)
              color: Util.alpha(root.controlAccent, 0.14)
              border.width: 1
              border.color: Util.alpha(root.controlAccent, 0.34)
              implicitHeight: ctxRow.implicitHeight + Style.space(5)
              implicitWidth: Math.min(ctxRow.implicitWidth + Style.space(14), promptStatusRow.width * 0.45)

              Row {
                id: ctxRow
                anchors.centerIn: parent
                spacing: Style.space(6)

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(5)
                  height: Style.space(5)
                  radius: width / 2
                  color: root.controlAccent
                }

                PlainText {
                  id: ctxLabel
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(implicitWidth, Math.max(Style.space(40), promptStatusRow.width * 0.45 - Style.space(26)))
                  text: root.contextBadgeText()
                  color: root.controlAccent
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  elide: Text.ElideRight
                }
              }
            }

            // Optional Live Web Search grounding toggle pill (Ctrl+G)
            Rectangle {
              id: webSearchToggle
              anchors.left: ctxBadge.right
              anchors.leftMargin: Style.spacing.xs
              anchors.verticalCenter: parent.verticalCenter
              radius: Math.min(4, root.cornerRadius)
              color: root.webSearchEnabled
                ? Util.alpha(root.controlAccent, 0.22)
                : (webToggleHover.hovered ? root.hoverFill : root.restFill)
              border.width: 1
              border.color: root.webSearchEnabled
                ? Util.alpha(root.controlAccent, 0.72)
                : (webToggleHover.hovered ? Util.alpha(root.fgColor, 0.28) : root.hairlineColor)
              implicitHeight: ctxBadge.implicitHeight
              implicitWidth: webToggleRow.implicitWidth + Style.space(14)

              Row {
                id: webToggleRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: "󰖟"
                  color: root.webSearchEnabled ? root.controlAccent : root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("prompt.webSearch")
                  color: root.webSearchEnabled ? root.fgColor : Util.alpha(root.fgColor, 0.72)
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: root.webSearchEnabled
                }
              }

              HoverHandler { id: webToggleHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.webSearchEnabled = !root.webSearchEnabled
                  promptField.forceActiveFocus()
                }
              }

              Ui.PanelToolTip {
                visible: webToggleHover.hovered
                text: strings.t("prompt.webSearchTooltip")
              }
            }

            // Quiet non-blocking indicator while initial OCR & secret scan is running
            Rectangle {
              id: ocrScanPill
              visible: root.voiceState === "idle" && root.ocrLoading
              anchors.left: webSearchToggle.right
              anchors.leftMargin: Style.spacing.xs
              anchors.verticalCenter: parent.verticalCenter
              radius: Math.min(4, root.cornerRadius)
              color: root.restFill
              border.width: 1
              border.color: root.hairlineColor
              implicitHeight: ctxBadge.implicitHeight
              implicitWidth: ocrScanRow.implicitWidth + Style.space(12)

              Row {
                id: ocrScanRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(5)
                  height: Style.space(5)
                  radius: width / 2
                  color: root.controlAccent
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("status.scanningShort")
                  color: root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }
              }
            }

            // Quiet pre-send secret guardrail & 1-click Auto-Redact toggle (invisible when clean)
            Rectangle {
              id: secretGuardPill
              visible: root.voiceState === "idle" && !root.ocrLoading && root.detectedSecrets && root.detectedSecrets.count > 0
              anchors.left: webSearchToggle.right
              anchors.leftMargin: Style.spacing.xs
              anchors.verticalCenter: parent.verticalCenter
              radius: Math.min(4, root.cornerRadius)
              color: root.redactSecrets
                ? (secretHover.hovered ? Util.alpha(root.controlAccent, 0.28) : Util.alpha(root.controlAccent, 0.18))
                : (secretHover.hovered ? Util.alpha(root.urgentColor, 0.26) : Util.alpha(root.urgentColor, 0.16))
              border.width: 1
              border.color: root.redactSecrets
                ? Util.alpha(root.controlAccent, 0.65)
                : Util.alpha(root.urgentColor, 0.68)
              implicitHeight: ctxBadge.implicitHeight
              implicitWidth: secretGuardRow.implicitWidth + Style.space(14)

              Row {
                id: secretGuardRow
                anchors.centerIn: parent
                spacing: Style.space(5)

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.redactSecrets ? "󰕥" : "󰻣"
                  color: root.redactSecrets ? root.controlAccent : root.urgentColor
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }

                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.detectedSecrets
                    ? (root.redactSecrets
                        ? strings.tn("secret.redacted", root.detectedSecrets.count).arg(Commons.I18n.formatNumber(root.detectedSecrets.count))
                        : strings.tn("secret.warning", root.detectedSecrets.count).arg(Commons.I18n.formatNumber(root.detectedSecrets.count)))
                    : ""
                  color: root.redactSecrets ? root.fgColor : root.urgentColor
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }

              HoverHandler { id: secretHover; cursorShape: Qt.PointingHandCursor }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.redactSecrets = !root.redactSecrets
                  promptField.forceActiveFocus()
                }
              }

              Ui.PanelToolTip {
                visible: secretHover.hovered && root.detectedSecrets && root.detectedSecrets.count > 0
                text: {
                  var cats = (root.detectedSecrets && Array.isArray(root.detectedSecrets.types))
                    ? root.detectedSecrets.types.join(", ")
                    : ""
                  return root.redactSecrets
                    ? strings.t("secret.tooltipRedacted").arg(cats)
                    : strings.t("secret.tooltipUnredacted").arg(cats)
                }
              }
            }

            // Live voice recording waveform & status
            Row {
              id: voiceStrip
              visible: root.voiceState !== "idle"
              anchors.left: webSearchToggle.right
              anchors.leftMargin: Style.spacing.sm
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)

              Row {
                visible: root.voiceState === "recording"
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)
                height: Style.space(12)

                Repeater {
                  model: 4
                  delegate: Rectangle {
                    required property int index
                    readonly property real wave: 0.35 + 0.65 * Math.abs(Math.sin((root.voiceTick * 0.55) + index * 1.1))
                    anchors.verticalCenter: parent.verticalCenter
                    width: 2
                    height: Math.max(3, Math.round(Style.space(12) * wave))
                    radius: 1
                    color: root.urgentColor
                  }
                }
              }

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: root.voiceState === "recording"
                  ? (root.voiceAutoSubmitPending ? strings.t("voice.listeningAutoAsk") : strings.t("voice.listening"))
                  : strings.t("voice.transcribing")
                color: root.voiceState === "recording" ? root.urgentColor : root.controlAccent
                font.family: root.uiFont
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            // Quiet keyboard hints aligned right (auto-hidden if left pills need the space)
            Row {
              id: keyHintsRow
              readonly property real leftUsedWidth: ctxBadge.width
                + Style.spacing.xs + webSearchToggle.width
                + (ocrScanPill.visible ? (Style.spacing.xs + ocrScanPill.width) : 0)
                + (secretGuardPill.visible ? (Style.spacing.xs + secretGuardPill.width) : 0)
              visible: root.voiceState === "idle" && (leftUsedWidth + implicitWidth + Style.space(16)) <= promptStatusRow.width
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(8)
              opacity: 0.72

              Row {
                spacing: Style.space(4)
                SLUi.KeyCap { anchors.verticalCenter: parent.verticalCenter; label: "Tab"; fgColor: root.fgColor; cornerRadius: root.cornerRadius; uiFont: root.uiFont }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("hint.keyMode")
                  color: root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }
              }

              Row {
                spacing: Style.space(4)
                SLUi.KeyCap { anchors.verticalCenter: parent.verticalCenter; label: "Ctrl+G"; fgColor: root.fgColor; cornerRadius: root.cornerRadius; uiFont: root.uiFont }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("prompt.webSearch")
                  color: root.webSearchEnabled ? root.controlAccent : root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }
              }

              Row {
                spacing: Style.space(4)
                SLUi.KeyCap { anchors.verticalCenter: parent.verticalCenter; label: "Ctrl+M"; fgColor: root.fgColor; cornerRadius: root.cornerRadius; uiFont: root.uiFont }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("hint.keyVoice")
                  color: root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }
              }

              Row {
                spacing: Style.space(4)
                SLUi.KeyCap { anchors.verticalCenter: parent.verticalCenter; label: "Esc"; fgColor: root.fgColor; cornerRadius: root.cornerRadius; uiFont: root.uiFont }
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: strings.t("hint.keyClose")
                  color: root.mutedInk
                  font.family: root.uiFont
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }

          // Input + Superwhisper Voice + Send/Stop + Agent Handoff
          Row {
            id: inputRow
            width: parent.width
            spacing: Style.spacing.xs

            Ui.TextField {
              id: promptField
              width: inputRow.width - voiceBtn.implicitWidth - sendBtn.implicitWidth - handoffBtn.implicitWidth - inputRow.spacing * 3
              placeholderText: root.messages.length > 0
                ? strings.t("prompt.followUpPlaceholder")
                : strings.t("prompt.placeholder")
              foreground: root.fgColor
              accent: root.accentColor
              font.family: root.uiFont
              onAccepted: {
                if (root.voiceState === "recording") root.toggleVoice()
                else root.submitPrompt()
              }
              onTextChanged: {
                if (voiceDedupeTimer.running && root.voiceLastTranscript) {
                  var cleaned = Logic.dedupeLateVoicePaste(promptField.text, root.voiceExpectedAfterInsert, root.voiceLastTranscript)
                  if (cleaned !== promptField.text) {
                    voiceDedupeTimer.stop()
                    root.voiceExpectedAfterInsert = ""
                    root.voiceLastTranscript = ""
                    promptField.text = cleaned
                    promptField.cursorPosition = promptField.text.length
                  }
                }
              }

              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Shift) {
                  root.shiftKeyHeld = true
                  return
                }
                if (event.key === Qt.Key_Escape) {
                  root.handleEscape()
                  event.accepted = true
                } else if (event.key === Qt.Key_Tab) {
                  root.cycleMode((event.modifiers & Qt.ShiftModifier) ? -1 : 1)
                  event.accepted = true
                } else if (event.key === Qt.Key_Backtab) {
                  root.cycleMode(-1)
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_G) {
                  root.webSearchEnabled = !root.webSearchEnabled
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Z
                    && promptField.text.length === 0 && root.messages.length === 0 && !root.streaming) {
                  Util.execArgv(["omarchy-shell", "screenlens-settings", "restoreLastThread"])
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_P) {
                  if (root.latestAssistantText().length > 0) root.pinCurrentAnswer()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_M) {
                  root.toggleVoice()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)
                    && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                  root.handoffToAgent()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)
                    && event.key === Qt.Key_V) {
                  root.pasteContextOrAnswer()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)
                    && event.key === Qt.Key_C && !promptField.selectedText) {
                  root.copyContextOrAnswer(true)
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C && !promptField.selectedText) {
                  root.copyContextOrAnswer(false)
                  event.accepted = true
                } else if (event.modifiers & Qt.AltModifier) {
                  if (event.key === Qt.Key_1) { root.runQuickChipAt(0); event.accepted = true }
                  else if (event.key === Qt.Key_2) { root.runQuickChipAt(1); event.accepted = true }
                  else if (event.key === Qt.Key_3) { root.runQuickChipAt(2); event.accepted = true }
                  else if (event.key === Qt.Key_4) { root.runQuickChipAt(3); event.accepted = true }
                  else if (event.key === Qt.Key_5 && root.contextActions.length > 0) { root.runContextAction(root.contextActions[0]); event.accepted = true }
                  else if (event.key === Qt.Key_6 && root.contextActions.length > 1) { root.runContextAction(root.contextActions[1]); event.accepted = true }
                }
              }

              Keys.onReleased: function(event) {
                if (event.key === Qt.Key_Shift) {
                  root.shiftKeyHeld = false
                }
              }
            }

            Ui.Button {
              id: voiceBtn
              anchors.verticalCenter: parent.verticalCenter
              iconText: root.voiceState === "recording" ? "󰓛" : "󰍬"
              iconSpinning: root.voiceState === "transcribing"
              foreground: root.voiceState === "recording" ? root.urgentColor : root.fgColor
              accent: root.voiceState === "recording" ? root.urgentColor : root.controlAccent
              selected: root.voiceState === "recording"
              bordered: true
              tooltipText: strings.t("voice.start")
              onClicked: root.toggleVoice()
            }

            Ui.Button {
              foreground: root.fgColor
              accent: root.controlAccent
              id: sendBtn
              anchors.verticalCenter: parent.verticalCenter
              text: root.streaming ? strings.t("prompt.stop") : strings.t("prompt.send")
              iconText: root.streaming ? "󰑓" : "󰁕"
              iconSpinning: root.streaming
              selected: !root.streaming
              bordered: true
              onClicked: {
                if (root.streaming) root.cancelStreaming()
                else root.submitPrompt()
              }
            }

            Ui.Button {
              foreground: root.fgColor
              accent: root.controlAccent
              id: handoffBtn
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰆍"
              bordered: true
              tooltipText: strings.t("action.handoff")
              onClicked: root.handoffToAgent()
            }
          }
        }
      }
    }
  }
}

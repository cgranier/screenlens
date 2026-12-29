import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"

const rootDir = path.resolve(import.meta.dirname, "..")
const rawSource = fs.readFileSync(path.join(rootDir, "ScreenLensLogic.js"), "utf8")
const cleanedSource = rawSource.replace(/^\.pragma\s+library\s*\n/, "")

const sandbox = {}
vm.createContext(sandbox)
vm.runInContext(cleanedSource, sandbox)
const plain = (v) => JSON.parse(JSON.stringify(v))

// 1. Markup neutralization regression tests (Omarchy Plugin UI Safety)
assert.equal(
  sandbox.neutralizeMarkup('<img src="https://example.invalid/tracker"> & <b>hi</b>'),
  "&lt;img src=&quot;https://example.invalid/tracker&quot;&gt; &amp; &lt;b&gt;hi&lt;/b&gt;"
)
assert.equal(sandbox.neutralizeMarkup(null), "")
assert.equal(sandbox.neutralizeMarkup("plain text"), "plain text")

// 1b. Interactive Qt key event -> Hyprland chord mapper (#12)
assert.equal(sandbox.qtKeyEventToHyprChord(0x41, 0x10000000 | 0x08000000, 38), "SUPER + ALT + A")
assert.equal(sandbox.qtKeyEventToHyprChord(0x0100003d, 0x10000000 | 0x02000000, 192), "SUPER + SHIFT + F14")
assert.equal(sandbox.qtKeyEventToHyprChord(0x01ffffff, 0, 192), "code:192")
assert.equal(sandbox.qtKeyEventToHyprChord(0x01000020, 0x02000000, 50), "", "bare Shift must not produce a chord")
assert.equal(sandbox.qtKeyEventToHyprChord(0x01000000, 0, 9), "", "Escape must not produce a chord")

// 2. Lasso bounding box calculation, padding, clamping, and click rejection
assert.equal(
  sandbox.computeSelectionRect([{ x: 100, y: 100 }, { x: 105, y: 103 }], 1920, 1080, 8),
  null,
  "tiny accidental click should not create a selection"
)

const lassoRect = sandbox.computeSelectionRect(
  [{ x: 4, y: 10 }, { x: 200, y: 15 }, { x: 180, y: 120 }, { x: 10, y: 90 }],
  1920,
  1080,
  8
)
assert.deepEqual(plain(lassoRect), { x: 0, y: 2, w: 208, h: 126 })

// 2a. Box marquee rectangle calculation (normal, reversed, clamped, click rejection)
assert.equal(sandbox.computeBoxRect(100, 100, 104, 103, 1920, 1080, 8), null)
assert.deepEqual(plain(sandbox.computeBoxRect(100, 120, 340, 260, 1920, 1080, 8)), { x: 100, y: 120, w: 240, h: 140 })
assert.deepEqual(plain(sandbox.computeBoxRect(340, 260, 100, 120, 1920, 1080, 8)), { x: 100, y: 120, w: 240, h: 140 })
assert.deepEqual(plain(sandbox.computeBoxRect(-20, 10, 2000, 1200, 1920, 1080, 8)), { x: 0, y: 10, w: 1920, h: 1070 })

// 2b. Crop handle hit-testing, move/resize clamping, and multi-region stacking
const box = { x: 100, y: 100, w: 200, h: 150 }
assert.equal(sandbox.hitTestCropHandle(box, 100, 100, 12), "nw")
assert.equal(sandbox.hitTestCropHandle(box, 300, 100, 12), "ne")
assert.equal(sandbox.hitTestCropHandle(box, 100, 250, 12), "sw")
assert.equal(sandbox.hitTestCropHandle(box, 300, 250, 12), "se")
assert.equal(sandbox.hitTestCropHandle(box, 200, 100, 12), "n")
assert.equal(sandbox.hitTestCropHandle(box, 200, 250, 12), "s")
assert.equal(sandbox.hitTestCropHandle(box, 100, 175, 12), "w")
assert.equal(sandbox.hitTestCropHandle(box, 300, 175, 12), "e")
assert.equal(sandbox.hitTestCropHandle(box, 200, 175, 12), "move")
assert.equal(sandbox.hitTestCropHandle(box, 40, 40, 12), "")

// Move clamped inside overlay bounds (never shrinks box)
assert.deepEqual(plain(sandbox.applyCropDrag(box, "move", 50, -40, 1920, 1080, 16)), { x: 150, y: 60, w: 200, h: 150 })
assert.deepEqual(plain(sandbox.applyCropDrag(box, "move", -500, 2000, 1920, 1080, 16)), { x: 0, y: 930, w: 200, h: 150 })

// Resize from nw/se clamped to minSize=16 and overlay edges
assert.deepEqual(plain(sandbox.applyCropDrag(box, "se", 40, -30, 1920, 1080, 16)), { x: 100, y: 100, w: 240, h: 120 })
assert.deepEqual(plain(sandbox.applyCropDrag(box, "nw", 500, 500, 1920, 1080, 16)), { x: 284, y: 234, w: 16, h: 16 })
assert.deepEqual(plain(sandbox.applyCropDrag(box, "e", 5000, 0, 1920, 1080, 16)), { x: 100, y: 100, w: 1820, h: 150 })

// Multi-region hit-testing prioritizes topmost (latest) region on overlap
const stacked = [
  { x: 100, y: 100, w: 200, h: 200 },
  { x: 150, y: 150, w: 200, h: 200 }
]
assert.deepEqual(plain(sandbox.hitTestRegions(stacked, 200, 200, 12)), { index: 1, handle: "move" })
assert.deepEqual(plain(sandbox.hitTestRegions(stacked, 110, 110, 12)), { index: 0, handle: "nw" })
assert.deepEqual(plain(sandbox.hitTestRegions(stacked, 10, 10, 12)), { index: -1, handle: "" })

// 3. Logical-to-image HiDPI scaling (e.g. 1.5x monitor)
const imgCrop = sandbox.logicalToImageRect({ x: 100, y: 200, w: 400, h: 300 }, 1920, 1080, 2880, 1620)
assert.deepEqual(plain(imgCrop), { x: 150, y: 300, w: 600, h: 450 })

// 4. OCR word coordinate mapping, hit testing, and multi-line reading-order selection
const rawWords = [
  { text: "Hello", x: 100, y: 100, w: 80, h: 30, block: 1, par: 1, line: 1 },
  { text: "Omarchy", x: 200, y: 100, w: 120, h: 30, block: 1, par: 1, line: 1 },
  { text: "world!", x: 100, y: 150, w: 90, h: 30, block: 1, par: 1, line: 2 }
]
const mapped = sandbox.mapWordsToOverlay(rawWords, 2000, 1000, 1000, 500)
assert.equal(mapped.length, 3)
assert.equal(mapped[0].x, 50)
assert.equal(mapped[0].y, 50)
assert.equal(mapped[0].w, 40)

assert.equal(sandbox.hitTestWord(mapped, 60, 55, 20), 0)
assert.equal(sandbox.hitTestWord(mapped, 120, 55, 20), 1)
assert.equal(sandbox.hitTestWord(mapped, 900, 450, 20), -1)

const forwardSel = sandbox.selectWordsBetween(mapped, 0, 2, null)
assert.equal(forwardSel.text, "Hello Omarchy\nworld!")
assert.deepEqual(plain(forwardSel.indices), [0, 1, 2])
assert.equal(forwardSel.bounds.x, 50)
assert.equal(forwardSel.bounds.y, 50)

const reverseSel = sandbox.selectWordsBetween(mapped, 2, 1, null)
assert.equal(reverseSel.text, "Omarchy\nworld!")

const rectExtract = sandbox.extractWordsInRect(mapped, { x: 45, y: 45, w: 120, h: 20 })
assert.equal(rectExtract.text, "Hello Omarchy")
assert.deepEqual(plain(rectExtract.indices), [0, 1])

// 5. Agent handoff prompt formatting
const handoff = sandbox.buildAgentHandoffPrompt({
  windowClass: "chromium",
  windowTitle: "Docs",
  imagePath: "/tmp/shot.png",
  crop: { x: 10, y: 20, w: 300, h: 200 },
  selectedText: "error: missing semicolon",
  messages: [
    { role: "user", text: "What does this error mean?" },
    { role: "assistant", text: "You are missing a semicolon on line 4." }
  ],
  draftPrompt: "Fix it in main.cpp"
})
assert.match(handoff, /chromium — Docs/)
assert.match(handoff, /\/tmp\/shot\.png/)
assert.match(handoff, /error: missing semicolon/)
assert.match(handoff, /Fix it in main\.cpp/)

// 6. Theme mode palette resolution preserves live Omarchy accent
const sysPal = { background: "#111111", text: "#eeeeee", border: "#444444", scrim: "#70111111", accent: "#ff9900", urgent: "#ff2222" }
assert.equal(sandbox.resolveThemePalette("system", sysPal).background, "#111111")
assert.equal(sandbox.resolveThemePalette("dark", sysPal).accent, "#ff9900")
assert.equal(sandbox.resolveThemePalette("dark", sysPal).background, "#181a22")
assert.equal(sandbox.resolveThemePalette("light", sysPal).accent, "#ff9900")
assert.equal(sandbox.resolveThemePalette("light", sysPal).background, "#f5f6fa")
assert.notEqual(
  sandbox.resolveThemePalette("light", { accent: "#a8c7fa" }).controlAccent,
  "#a8c7fa",
  "bright pastel accent must be darkened for controlAccent readability on light surfaces"
)
assert.equal(sandbox.resolveThemePalette("invalid", sysPal).background, "#111111")

// 7. Superwhisper voice transcript deduplication (auto-paste on/off + late paste)
assert.equal(
  sandbox.mergeVoiceTranscript("", "", "What is this error?"),
  "What is this error?"
)
assert.equal(
  sandbox.mergeVoiceTranscript("Explain:", "Explain:", "What is this error?"),
  "Explain: What is this error?"
)
assert.equal(
  sandbox.mergeVoiceTranscript("", "What is this error?", "What is this error?"),
  "What is this error?",
  "already auto-pasted transcript must not be appended a second time"
)
assert.equal(
  sandbox.mergeVoiceTranscript("Explain: ", "Explain: What is this error?", "What is this error?"),
  "Explain: What is this error?"
)
assert.equal(
  sandbox.dedupeLateVoicePaste("What is this error? What is this error?", "What is this error?", "What is this error?"),
  "What is this error?",
  "late auto-paste with space should collapse to one copy"
)
assert.equal(
  sandbox.dedupeLateVoicePaste("What is this error?What is this error?", "What is this error?", "What is this error?"),
  "What is this error?",
  "late auto-paste without space should collapse to one copy"
)
assert.equal(
  sandbox.dedupeLateVoicePaste("What is this error? please", "What is this error?", "What is this error?"),
  "What is this error? please",
  "normal user typing after dictation must not be stripped"
)
assert.equal(
  sandbox.dedupeLateVoicePaste("What is this error?", "", "What is this error?"),
  "",
  "late auto-paste after voice auto-submit clears input must be stripped"
)
assert.deepEqual(plain(sandbox.parseLaunchPayload("")), { voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"voice":true}')), { voice: true, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"voiceAutoSubmit":true}')), { voice: true, autoSubmit: true, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"voice":true,"autoSubmit":false}')), { voice: true, autoSubmit: false, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"continueFile":"/tmp/omarchy-screenlens-ipc-1000-1700000000000-abcdef123456.json"}')), {
  voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "/tmp/omarchy-screenlens-ipc-1000-1700000000000-abcdef123456.json", restoreFile: ""
})
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"continueFile":"/etc/passwd"}')), { voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })
assert.deepEqual(plain(sandbox.parseLaunchPayload('{"restoreFile":"/tmp/omarchy-screenlens-ipc-1000-1700000000000-1234567890ab.json"}')), {
  voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "/tmp/omarchy-screenlens-ipc-1000-1700000000000-1234567890ab.json"
})
assert.deepEqual(plain(sandbox.parseLaunchPayload("not-json")), { voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" })

// Floating mini-card position clamping
assert.deepEqual(plain(sandbox.clampFloatingPosition(-40, -10, 380, 260, 1440, 960, 18)), { x: 18, y: 18 })
assert.deepEqual(plain(sandbox.clampFloatingPosition(1300, 900, 380, 260, 1440, 960, 18)), { x: 1042, y: 682 })
assert.deepEqual(plain(sandbox.clampFloatingPosition(400, 300, 380, 260, 1440, 960, 18)), { x: 400, y: 300 })

// Custom quick-action chips & {{language}} placeholder expansion
const defaultChips = plain(sandbox.resolveQuickChips({}, { explain: "Explain", extract: "Extract Text" }))
assert.equal(defaultChips.length, 4)
assert.equal(defaultChips[0].key, "Alt+1")
assert.equal(defaultChips[3].action, "extract_text")
const customChips = plain(sandbox.resolveQuickChips({
  quickChips: [
    { id: "roast", label: "Roast Code", icon: "󰅴", action: "prompt", task: "vision", prompt: "Review this code in {{language}}." }
  ]
}))
assert.equal(customChips[0].label, "Roast Code")
assert.equal(customChips[0].task, "vision")
assert.equal(customChips[1].id, "summarize")
// Saved unmodified default English labels must still localize in non-English locales
const localizedDefaults = plain(sandbox.resolveQuickChips({
  quickChips: [
    { id: "explain", label: "Explain", icon: "󰋗", action: "prompt", task: "auto", prompt: "Explain." },
    { id: "summarize", label: "My Custom Sum", icon: "󰦨", action: "prompt", task: "auto", prompt: "Sum." }
  ]
}, { explain: "Erklären", summarize: "Zusammenfassen", translate: "Übersetzen", extract: "Text extrahieren" }))
assert.equal(localizedDefaults[0].label, "Erklären")
assert.equal(localizedDefaults[1].label, "My Custom Sum")
assert.equal(localizedDefaults[2].label, "Übersetzen")
assert.equal(
  sandbox.renderChipPrompt("Translate into {{language}} ({{ LANGUAGE }}).", { language: "Spanish" }),
  "Translate into Spanish (Spanish)."
)

// 10. Instant 0 ms local conversions & safe math evaluator (#26)
const fToC = plain(sandbox.evaluateLocalUtility("350°F"))
assert.equal(fToC.kind, "temp")
assert.equal(fToC.label, "176.7 °C")
assert.equal(plain(sandbox.evaluateLocalUtility("20°C")).label, "68 °F")
assert.equal(plain(sandbox.evaluateLocalUtility("300 K")).label, "26.9 °C")
assert.equal(sandbox.evaluateLocalUtility("2C"), null, "apartment/grade codes must not trigger temperature")

// Unit conversions
assert.equal(plain(sandbox.evaluateLocalUtility("145 km")).label, "90.1 mi")
assert.equal(plain(sandbox.evaluateLocalUtility("10 lb")).label, "4.54 kg")
assert.equal(plain(sandbox.evaluateLocalUtility("5'11\"")).label, "180.3 cm")
assert.equal(plain(sandbox.evaluateLocalUtility("65 mph")).label, "104.6 km/h")
assert.equal(sandbox.evaluateLocalUtility("5m"), null, "relative chat timestamps like 5m must not trigger meters")

// Timezone conversions (deterministic with explicit localOffsetMin = -300 EST)
const pstToEst = plain(sandbox.evaluateLocalUtility("2:30 PM PST", { localOffsetMin: -300 }))
assert.equal(pstToEst.kind, "time")
assert.equal(pstToEst.label, "5:30 PM local")
assert.equal(pstToEst.copyValue, "5:30 PM")
const utcToEst = plain(sandbox.evaluateLocalUtility("14:00 UTC", { localOffsetMin: -300 }))
assert.equal(utcToEst.label, "9:00 AM local")
const sameTz = plain(sandbox.evaluateLocalUtility("5:30 PM EST", { localOffsetMin: -300 }))
assert.equal(sameTz.label, "22:30 UTC")
const nextDay = plain(sandbox.evaluateLocalUtility("11:00 PM PST", { localOffsetMin: -300 }))
assert.equal(nextDay.label, "2:00 AM local (+1d)")

// Percentages & safe arithmetic
assert.equal(plain(sandbox.evaluateLocalUtility("18% of 240")).label, "= 43.2")
assert.equal(plain(sandbox.evaluateLocalUtility("18% of $240")).label, "= $43.20")
assert.equal(plain(sandbox.evaluateLocalUtility("$150 - 20%")).label, "= $120.00")
assert.equal(plain(sandbox.evaluateLocalUtility("(1450 - 320) / 4")).label, "= 282.5")
assert.equal(plain(sandbox.evaluateLocalUtility("1,450 - 320")).label, "= 1130")
assert.equal(plain(sandbox.evaluateLocalUtility("2^10")).label, "= 1024")
assert.equal(plain(sandbox.evaluateLocalUtility("12 × 8")).label, "= 96")

// OCR wrapper punctuation cleanup (bullets, backticks, commas, misread bullet "+ ")
assert.equal(plain(sandbox.evaluateLocalUtility("`350°F`,")).label, "176.7 °C")
assert.equal(plain(sandbox.evaluateLocalUtility("· 145 km ·")).label, "90.1 mi")
assert.equal(plain(sandbox.evaluateLocalUtility("+ (1450 - 320) / 4")).label, "= 282.5")
assert.equal(plain(sandbox.evaluateLocalUtility("• 18% of $240.")).label, "= $43.20")
assert.equal(plain(sandbox.evaluateLocalUtility("• 2:30 PM PST, ", { localOffsetMin: -300 })).label, "5:30 PM local")

// Anti-false-positive guards
assert.equal(sandbox.evaluateLocalUtility("2026-11-28"), null, "ISO dates must not evaluate as subtraction")
assert.equal(sandbox.evaluateLocalUtility("11/28/2026"), null, "slash dates must not evaluate as division")
assert.equal(sandbox.evaluateLocalUtility("555-123-4567"), null, "phone numbers must not evaluate")
assert.equal(sandbox.evaluateLocalUtility("26-13"), null, "compact scores must not evaluate")
assert.equal(sandbox.evaluateLocalUtility("1450"), null, "bare numbers must not evaluate")
assert.equal(sandbox.evaluateLocalUtility("10 / 0"), null, "division by zero must return null")
assert.equal(sandbox.evaluateLocalUtility("process.exit(1)"), null, "arbitrary JS must be rejected")
assert.equal(sandbox.evaluateLocalUtility("Good morning, how are you doing today?"), null)

// 8. Contrast ink helper and PlainText-safe answer block parser
assert.equal(sandbox.inkOn("#f5f6fa"), "#101315")
assert.equal(sandbox.inkOn("#181a22"), "#f5f6fa")

const parsed = plain(sandbox.parseAnswerBlocks(
  "## Summary\n\n**Key picks:**\nHere is the `fix`:\n- **First** item\n2. Second item\n\n```python\nprint('**keep**')\n```\n\nDone."
))
assert.equal(parsed.length, 7)
assert.equal(parsed[0].kind, "heading")
assert.equal(parsed[0].text, "Summary")
assert.equal(parsed[1].kind, "subheading")
assert.equal(parsed[1].text, "Key picks:")
assert.equal(parsed[2].kind, "paragraph")
assert.equal(parsed[2].text, "Here is the fix:")
assert.equal(parsed[3].kind, "bullet")
assert.equal(parsed[3].lang, "•")
assert.equal(parsed[3].text, "First item")
assert.equal(parsed[4].kind, "bullet")
assert.equal(parsed[4].lang, "2.")
assert.equal(parsed[5].kind, "code")
assert.equal(parsed[5].lang, "python")
assert.equal(parsed[5].text, "print('**keep**')")
assert.equal(parsed[6].kind, "paragraph")
assert.equal(parsed[6].text, "Done.")

// Streaming unclosed fence should still render cleanly as a code block
const streamingParsed = plain(sandbox.parseAnswerBlocks("Intro\n```bash\necho 1"))
assert.equal(streamingParsed.length, 2)
assert.equal(streamingParsed[1].kind, "code")
assert.equal(streamingParsed[1].lang, "bash")
assert.equal(streamingParsed[1].text, "echo 1")
assert.equal(streamingParsed[1].runnable, true)

// Native Markdown table parsing with TSV/CSV conversion, alignments, nested bullets, and safe links (#39)
const tableMd = [
  "Here are the stats from [Omarchy Docs](https://omarchy.org/docs) (ignore javascript:alert(1)):",
  "",
  "| Player | Team | Pts |",
  "| :--- | :---: | ---: |",
  "| **Allen** | BUF | 28.4 |",
  "| Jackson, L. | BAL | 26.1 |",
  "",
  "- Top item",
  "  - Nested child",
  "",
  "```sh",
  "omarchy restart shell",
  "```"
].join("\n")
const richBlocks = plain(sandbox.parseAnswerBlocks(tableMd))
const tbl = richBlocks.find(b => b.kind === "table")
assert.ok(tbl, "Markdown table must parse into a native table block")
assert.deepEqual(tbl.headers, ["Player", "Team", "Pts"])
assert.deepEqual(tbl.alignments, ["left", "center", "right"])
assert.equal(tbl.rows.length, 2)
assert.equal(tbl.rows[0][0], "Allen", "inline bold markers must be stripped from table cells")
assert.equal(tbl.tsv, "Player\tTeam\tPts\nAllen\tBUF\t28.4\nJackson, L.\tBAL\t26.1")
assert.equal(tbl.csv, 'Player,Team,Pts\nAllen,BUF,28.4\n"Jackson, L.",BAL,26.1')
const nestedB = richBlocks.filter(b => b.kind === "bullet")
assert.equal(nestedB[0].indent, 0)
assert.equal(nestedB[1].indent, 1)
const shBlock = richBlocks.find(b => b.kind === "code")
assert.equal(shBlock.runnable, true)
const ansLinks = plain(sandbox.extractAnswerLinks(tableMd))
assert.equal(ansLinks.length, 1)
assert.equal(ansLinks[0].url, "https://omarchy.org/docs")
assert.equal(ansLinks[0].label, "Omarchy Docs")

// 9. Context-aware quick actions: URL validation, error diagnostics, tables, QR codes
assert.equal(sandbox.isSafeHttpUrl("https://github.com/cgranier/screenlens"), true)
assert.equal(sandbox.isSafeHttpUrl("http://example.com/path?a=1"), true)
assert.equal(sandbox.isSafeHttpUrl("javascript:alert(1)"), false)
assert.equal(sandbox.isSafeHttpUrl("file:///etc/passwd"), false)
assert.equal(sandbox.isSafeHttpUrl("data:text/html,<b>hi</b>"), false)
assert.equal(sandbox.isSafeHttpUrl("https://example.com/bad space"), false)

// Error / stack trace detection
assert.equal(sandbox.detectErrorSignal("Traceback (most recent call last):\nTypeError: x is undefined", "ghostty"), true)
assert.equal(sandbox.detectErrorSignal("HTTP 502 Bad Gateway", "chromium"), true)
assert.equal(sandbox.detectErrorSignal("error: cannot find crate foo", "ghostty"), true)
assert.equal(sandbox.detectErrorSignal("Good morning, here is today's forecast.", "chromium"), false)

// Tabular layout detection from aligned multi-column OCR word boxes
const tableWords = [
  { text: "Player", x: 40, y: 40, w: 60, h: 16 },
  { text: "Team",   x: 200, y: 40, w: 45, h: 16 },
  { text: "Pts",    x: 340, y: 40, w: 30, h: 16 },
  { text: "Allen",  x: 40, y: 70, w: 50, h: 16 },
  { text: "BUF",    x: 202, y: 70, w: 35, h: 16 },
  { text: "28.4",   x: 342, y: 70, w: 35, h: 16 },
  { text: "Jackson",x: 40, y: 100, w: 70, h: 16 },
  { text: "BAL",    x: 199, y: 100, w: 35, h: 16 },
  { text: "26.1",   x: 339, y: 100, w: 35, h: 16 }
]
assert.equal(sandbox.detectTableLayout(tableWords), true)
assert.equal(sandbox.detectTableLayout(mapped), false)

// Right-aligned numeric table embedded alongside a left sidebar must still trigger
const embeddedTableWithSidebar = [
  // Left sidebar nav (outside table X-band, staggered Y)
  { text: "Home",    x: 20, y: 100, w: 48, h: 18 },
  { text: "Markets", x: 20, y: 145, w: 68, h: 18 },
  { text: "News",    x: 20, y: 190, w: 44, h: 18 },
  { text: "Watch",   x: 20, y: 235, w: 52, h: 18 },
  // 4-column right-aligned financial table in main pane
  { text: "Ticker",  x: 280, y: 120, w: 55, h: 15 },
  { text: "Price",   x: 455, y: 120, w: 45, h: 15 },
  { text: "Chg",     x: 572, y: 120, w: 28, h: 15 },
  { text: "AAPL",    x: 280, y: 150, w: 42, h: 15 },
  { text: "$192.40", x: 438, y: 150, w: 62, h: 15 },
  { text: "+1.2%",   x: 552, y: 150, w: 48, h: 15 },
  { text: "MSFT",    x: 280, y: 180, w: 45, h: 15 },
  { text: "$415.10", x: 438, y: 180, w: 62, h: 15 },
  { text: "-0.4%",   x: 555, y: 180, w: 45, h: 15 },
  { text: "NVDA",    x: 280, y: 210, w: 44, h: 15 },
  { text: "$138.25", x: 438, y: 210, w: 62, h: 15 },
  { text: "+3.8%",   x: 552, y: 210, w: 48, h: 15 }
]
assert.equal(sandbox.detectTableLayout(embeddedTableWithSidebar), true)

// 2-column numeric metric table triggers only when user selects it, not full-screen
const twoColMetrics = [
  { text: "Plan",    x: 60, y: 40,  w: 40, h: 15 }, { text: "$29/mo", x: 220, y: 40,  w: 58, h: 15 },
  { text: "Users",   x: 60, y: 68,  w: 45, h: 15 }, { text: "10",     x: 220, y: 68,  w: 22, h: 15 },
  { text: "Storage", x: 60, y: 96,  w: 62, h: 15 }, { text: "100GB",  x: 220, y: 96,  w: 50, h: 15 },
  { text: "Uptime",  x: 60, y: 124, w: 54, h: 15 }, { text: "99.9%",  x: 220, y: 124, w: 48, h: 15 }
]
assert.equal(sandbox.detectTableLayout(twoColMetrics, { hasSelection: false }), false)
assert.equal(sandbox.detectTableLayout(twoColMetrics, { hasSelection: true }), true)

// False-positive regression: X Chats 3-pane UI (left nav + DM list with preview lines + chat bubbles)
const xChatsWords = [
  // Left navigation rail
  { text: "Home",          x: 60, y: 80,  w: 52, h: 18 },
  { text: "Explore",       x: 60, y: 132, w: 66, h: 18 },
  { text: "Notifications", x: 60, y: 184, w: 108, h: 18 },
  { text: "Chat",          x: 60, y: 236, w: 42, h: 18 },
  { text: "Bookmarks",     x: 60, y: 288, w: 92, h: 18 },
  // Middle DM list: header row (Name + timestamp) interleaved with 1-col preview lines
  { text: "Carlos", x: 280, y: 80,  w: 54, h: 15 }, { text: "2h",     x: 520, y: 80,  w: 20, h: 14 },
  { text: "Hey", x: 280, y: 104, w: 28, h: 14 }, { text: "did", x: 314, y: 104, w: 24, h: 14 }, { text: "you", x: 344, y: 104, w: 26, h: 14 }, { text: "see", x: 376, y: 104, w: 26, h: 14 }, { text: "that", x: 408, y: 104, w: 30, h: 14 },
  { text: "Maria",  x: 280, y: 148, w: 48, h: 15 }, { text: "5h",     x: 520, y: 148, w: 20, h: 14 },
  { text: "Sounds", x: 280, y: 172, w: 50, h: 14 }, { text: "good", x: 336, y: 172, w: 36, h: 14 }, { text: "lets", x: 378, y: 172, w: 30, h: 14 }, { text: "meet", x: 414, y: 172, w: 36, h: 14 }, { text: "later", x: 456, y: 172, w: 34, h: 14 },
  { text: "Alex",   x: 280, y: 216, w: 38, h: 15 }, { text: "1d",     x: 520, y: 216, w: 20, h: 14 },
  { text: "Are", x: 280, y: 240, w: 26, h: 14 }, { text: "you", x: 312, y: 240, w: 26, h: 14 }, { text: "free", x: 344, y: 240, w: 30, h: 14 }, { text: "for", x: 380, y: 240, w: 22, h: 14 }, { text: "lunch", x: 408, y: 240, w: 40, h: 14 },
  { text: "Jordan", x: 280, y: 284, w: 56, h: 15 }, { text: "Nov 24", x: 500, y: 284, w: 40, h: 14 },
  { text: "Thanks", x: 280, y: 308, w: 48, h: 14 }, { text: "for", x: 334, y: 308, w: 22, h: 14 }, { text: "sending", x: 362, y: 308, w: 54, h: 14 }, { text: "that", x: 422, y: 308, w: 30, h: 14 },
  // Right active chat thread: alternating bubbles
  { text: "Yeah", x: 640, y: 100, w: 34, h: 15 }, { text: "I", x: 680, y: 100, w: 8, h: 15 }, { text: "saw", x: 694, y: 100, w: 28, h: 15 }, { text: "it", x: 728, y: 100, w: 12, h: 15 }, { text: "earlier", x: 746, y: 100, w: 48, h: 15 }, { text: "today", x: 800, y: 100, w: 40, h: 15 },
  { text: "Awesome", x: 960, y: 156, w: 62, h: 15 }, { text: "see", x: 1028, y: 156, w: 26, h: 15 }, { text: "you", x: 1060, y: 156, w: 26, h: 15 }, { text: "at", x: 1092, y: 156, w: 16, h: 15 }, { text: "seven", x: 1114, y: 156, w: 42, h: 15 },
  { text: "On", x: 640, y: 220, w: 22, h: 15 }, { text: "my", x: 668, y: 220, w: 22, h: 15 }, { text: "way", x: 696, y: 220, w: 30, h: 15 }, { text: "now", x: 732, y: 220, w: 30, h: 15 }
]
assert.equal(sandbox.detectTableLayout(xChatsWords), false, "X Chats 3-pane UI must not trigger Extract Table")

// False-positive regression: 2-pane sidebar + prose article or settings list
const sidebarAndProse = [
  { text: "General",   x: 40, y: 80,  w: 62, h: 15 }, { text: "Choose", x: 260, y: 80,  w: 54, h: 15 }, { text: "your", x: 320, y: 80,  w: 34, h: 15 }, { text: "default", x: 360, y: 80,  w: 52, h: 15 },
  { text: "Models",    x: 40, y: 112, w: 56, h: 15 }, { text: "Configure", x: 260, y: 112, w: 72, h: 15 }, { text: "API", x: 338, y: 112, w: 28, h: 15 }, { text: "keys", x: 372, y: 112, w: 36, h: 15 },
  { text: "Tasks",     x: 40, y: 144, w: 44, h: 15 }, { text: "Route", x: 260, y: 144, w: 44, h: 15 }, { text: "specific", x: 310, y: 144, w: 58, h: 15 }, { text: "tasks", x: 374, y: 144, w: 42, h: 15 },
  { text: "Shortcuts", x: 40, y: 176, w: 76, h: 15 }, { text: "Bind", x: 260, y: 176, w: 34, h: 15 }, { text: "global", x: 300, y: 176, w: 46, h: 15 }, { text: "hotkeys", x: 352, y: 176, w: 58, h: 15 }
]
assert.equal(sandbox.detectTableLayout(sidebarAndProse), false, "2-pane sidebar + descriptions must not trigger Extract Table")

// Context priority: QR URL in selection surfaces Open QR Link + Copy QR
const mappedCodes = plain(sandbox.mapCodesToOverlay(
  [{ type: "QR-Code", data: "https://github.com/cgranier/screenlens", isUrl: true, x: 200, y: 200, w: 200, h: 200 }],
  2000, 1000, 1000, 500
))
const qrActions = plain(sandbox.detectScreenContext({
  words: tableWords,
  codes: mappedCodes,
  selectionRects: [{ x: 90, y: 90, w: 120, h: 120 }],
  selectedText: "",
  windowClass: "chromium"
}))
assert.equal(qrActions.length, 2)
assert.equal(qrActions[0].kind, "qr_open")
assert.equal(qrActions[1].kind, "qr_copy")

// Unsafe QR scheme only offers Copy QR (never Open QR Link)
const unsafeQrActions = plain(sandbox.detectScreenContext({
  words: [],
  codes: [{ type: "QR-Code", data: "javascript:alert(1)", isUrl: false, x: 100, y: 100, w: 80, h: 80 }],
  selectionRects: [],
  selectedText: "",
  windowClass: "chromium"
}))
assert.equal(unsafeQrActions.length, 1)
assert.equal(unsafeQrActions[0].kind, "qr_copy")

// Table + error detection via detectScreenContext
const tableActions = plain(sandbox.detectScreenContext({
  words: tableWords,
  codes: [],
  selectionRects: [],
  selectedText: "",
  windowClass: "chromium"
}))
assert.equal(tableActions.some(a => a.kind === "extract_table"), true)

const errActions = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [],
  selectedText: "SyntaxError: unexpected token at app.js:42",
  windowClass: "ghostty"
}))
assert.equal(errActions[0].kind, "diagnose")

// Launch payload mode override & Instant Text Grabber autoCopy
const textGrabLaunch = plain(sandbox.parseLaunchPayload('{"mode":"text","autoCopy":true,"autoPaste":true}'))
assert.equal(textGrabLaunch.mode, "text")
assert.equal(textGrabLaunch.autoCopy, true)
assert.equal(textGrabLaunch.autoPaste, true)
assert.equal(textGrabLaunch.voice, false)

const invalidModeLaunch = plain(sandbox.parseLaunchPayload('{"mode":"evil","autoCopy":"yes"}'))
assert.equal(invalidModeLaunch.mode, "")
assert.equal(invalidModeLaunch.autoCopy, false)

// Pre-send secret detection & text redaction (#27)
const secretWords = [
  { text: "OPENAI_API_KEY=", x: 20, y: 20, w: 130, h: 18, block: 1, par: 1, line: 1 },
  { text: "sk-proj-abc1234567890XYZ987654", x: 155, y: 20, w: 220, h: 18, block: 1, par: 1, line: 1 },
  { text: "DB_PASSWORD=myRealProdPass99", x: 20, y: 50, w: 240, h: 18, block: 1, par: 1, line: 2 },
  { text: "API_KEY=your_key_here", x: 20, y: 80, w: 180, h: 18, block: 1, par: 1, line: 3 },
  { text: "-----BEGIN", x: 20, y: 110, w: 80, h: 18, block: 1, par: 1, line: 4 },
  { text: "OPENSSH", x: 105, y: 110, w: 70, h: 18, block: 1, par: 1, line: 4 },
  { text: "PRIVATE", x: 180, y: 110, w: 60, h: 18, block: 1, par: 1, line: 4 },
  { text: "KEY-----", x: 245, y: 110, w: 65, h: 18, block: 1, par: 1, line: 4 },
  { text: "4111", x: 20, y: 140, w: 40, h: 18, block: 1, par: 1, line: 5 },
  { text: "1111", x: 65, y: 140, w: 40, h: 18, block: 1, par: 1, line: 5 },
  { text: "1111", x: 110, y: 140, w: 40, h: 18, block: 1, par: 1, line: 5 },
  { text: "1111", x: 155, y: 140, w: 40, h: 18, block: 1, par: 1, line: 5 },
  { text: "4111", x: 20, y: 170, w: 40, h: 18, block: 1, par: 1, line: 6 },
  { text: "1111", x: 65, y: 170, w: 40, h: 18, block: 1, par: 1, line: 6 },
  { text: "1111", x: 110, y: 170, w: 40, h: 18, block: 1, par: 1, line: 6 },
  { text: "1112", x: 155, y: 170, w: 40, h: 18, block: 1, par: 1, line: 6 }, // fails Luhn
  { text: "Hello", x: 500, y: 500, w: 50, h: 18, block: 2, par: 1, line: 1 },
  { text: "world", x: 555, y: 500, w: 50, h: 18, block: 2, par: 1, line: 1 }
]
const foundAll = plain(sandbox.detectSecrets(secretWords, [], ""))
assert.equal(foundAll.count, 4, "must detect API key, .env password, private key, and Luhn-valid card (ignoring placeholder & bad Luhn)")
assert.equal(foundAll.logicalRects.length, 4)
assert.equal(foundAll.types.includes("API Key"), true)
assert.equal(foundAll.types.includes(".env Secret"), true)
assert.equal(foundAll.types.includes("Private Key"), true)
assert.equal(foundAll.types.includes("Payment Card"), true)

// Scoping to a clean region yields 0 secrets
const cleanScoped = plain(sandbox.detectSecrets(secretWords, [{ x: 480, y: 480, w: 160, h: 60 }], ""))
assert.equal(cleanScoped.count, 0)
assert.equal(cleanScoped.logicalRects.length, 0)

// Text redaction scrubs detected secrets cleanly
const scrubbed = sandbox.redactText("Key is sk-proj-abc1234567890XYZ987654 and DB_PASSWORD=myRealProdPass99", foundAll)
assert.equal(scrubbed.includes("sk-proj-"), false)
assert.equal(scrubbed.includes("myRealProdPass99"), false)
assert.equal(scrubbed.includes("[REDACTED]"), true)

// Quoted shell commands & OCR-hyphen-split tokens must be caught & fully covered end-to-end
const quotedChat = plain(sandbox.detectSecrets([], [], 'echo "OPENAI_API_KEY=sk-proj-demoFakeKey12345678901234"'))
assert.equal(quotedChat.count, 1)
assert.equal(quotedChat.matches[0], "sk-proj-demoFakeKey12345678901234")

const splitOcr = plain(sandbox.detectSecrets([
  { text: 'echo', x: 10, y: 20, w: 36, h: 16, block: 1, par: 1, line: 1 },
  { text: '"OPENAI_API_KEY=sk-proj-', x: 54, y: 20, w: 192, h: 16, block: 1, par: 1, line: 1 },
  { text: 'demoFakeKey12345678901234"', x: 250, y: 20, w: 208, h: 16, block: 1, par: 1, line: 1 }
], [], ""))
assert.equal(splitOcr.count, 1)
assert.equal(splitOcr.logicalRects.length, 1)
assert.equal(splitOcr.logicalRects[0].x <= 54, true, "redaction bar must start on first part")
assert.equal(splitOcr.logicalRects[0].x + splitOcr.logicalRects[0].w >= 458, true, "redaction bar must span full split secret end-to-end")

// Mapped overlay words (using lineKey without raw block/par/line and varying heights) must stay grouped on one line
const mappedSecretWords = sandbox.mapWordsToOverlay([
  { text: "API_KEY:", x: 40, y: 100, w: 120, h: 28, block: 1, par: 1, line: 1 },
  { text: '"zz9SecretVal887766"', x: 170, y: 104, w: 220, h: 20, block: 1, par: 1, line: 1 }
], 2000, 1000, 1000, 500)
const mappedSecretRes = plain(sandbox.detectSecrets(mappedSecretWords, [], ""))
assert.equal(mappedSecretRes.count, 1, "mapped overlay words with lineKey must detect split key/value secrets")
assert.equal(mappedSecretRes.matches.includes("zz9SecretVal887766"), true)

// Multi-line PEM private key must redact BEGIN header, base64 body lines, AND END footer
const pemOcrWords = sandbox.mapWordsToOverlay([
  { text: "-----BEGIN", x: 40, y: 200, w: 120, h: 24, block: 1, par: 1, line: 1 },
  { text: "RSA", x: 170, y: 200, w: 50, h: 24, block: 1, par: 1, line: 1 },
  { text: "PRIVATE", x: 230, y: 200, w: 90, h: 24, block: 1, par: 1, line: 1 },
  { text: "KEY-----", x: 330, y: 200, w: 100, h: 24, block: 1, par: 1, line: 1 },
  { text: "MIIEpAIBAAKCAQEAv1234567890abcdef", x: 40, y: 236, w: 360, h: 24, block: 1, par: 1, line: 2 },
  { text: "9876543210ZYXWVUTSRQPONMLKJIHGFED", x: 40, y: 272, w: 360, h: 24, block: 1, par: 1, line: 3 },
  { text: "-----END", x: 40, y: 308, w: 100, h: 24, block: 1, par: 1, line: 4 },
  { text: "RSA", x: 150, y: 308, w: 50, h: 24, block: 1, par: 1, line: 4 },
  { text: "PRIVATE", x: 210, y: 308, w: 90, h: 24, block: 1, par: 1, line: 4 },
  { text: "KEY-----", x: 310, y: 308, w: 100, h: 24, block: 1, par: 1, line: 4 }
], 2000, 1000, 1000, 500)
const pemOcrFound = plain(sandbox.detectSecrets(pemOcrWords, [], ""))
assert.equal(pemOcrFound.count, 1, "entire PEM key block should count as 1 secret")
assert.equal(pemOcrFound.logicalRects.length, 1)
assert.equal(pemOcrFound.logicalRects[0].y + pemOcrFound.logicalRects[0].h >= 166, true, "PEM redaction box must cover down to END line")

const pemText = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmU=\nAAAAE2VjZHNhLXNoYTItbmlzdHAyNTY=\n-----END OPENSSH PRIVATE KEY-----"
const pemTextFound = plain(sandbox.detectSecrets([], [], pemText))
assert.equal(pemTextFound.count, 1)
const scrubbedPem = sandbox.redactText(pemText, pemTextFound)
assert.equal(scrubbedPem.includes("b3BlbnNzaC1rZXktdjE"), false, "PEM base64 body must be scrubbed from outbound text")
assert.equal(scrubbedPem.includes("AAAAE2VjZHNh"), false, "all PEM body lines must be scrubbed")

// 0 ms Local Dev & Color Utility Pills (#37)
const hexColor = plain(sandbox.evaluateLocalUtility("#7aa2f7"))
assert.equal(hexColor.kind, "color")
assert.equal(hexColor.swatch, "#7aa2f7")
assert.equal(hexColor.label, "rgb(122, 162, 247)")
assert.equal(hexColor.detail.includes("hsl("), true)

const rgbColor = plain(sandbox.evaluateLocalUtility("rgb(247, 118, 142)"))
assert.equal(rgbColor.kind, "color")
assert.equal(rgbColor.swatch, "#f7768e")
assert.equal(rgbColor.label, "#f7768e")

const hslColor = plain(sandbox.evaluateLocalUtility("hsl(0, 100%, 50%)"))
assert.equal(hslColor.kind, "color")
assert.equal(hslColor.swatch, "#ff0000")

const epochSec = plain(sandbox.evaluateLocalUtility("1732896000", { nowDate: new Date("2024-11-29T18:00:00Z") }))
assert.equal(epochSec.kind, "epoch")
assert.equal(epochSec.copyValue, "2024-11-29T16:00:00Z")
assert.equal(epochSec.detail.includes("2h ago"), true)

const epochMs = plain(sandbox.evaluateLocalUtility("1732896000000", { nowDate: new Date("2024-11-29T16:00:00Z") }))
assert.equal(epochMs.kind, "epoch")
assert.equal(epochMs.copyValue, "2024-11-29T16:00:00Z")
assert.equal(sandbox.evaluateLocalUtility("9999999999"), null, "out-of-range 10-digit number must not trigger epoch")

const cron1 = plain(sandbox.evaluateLocalUtility("*/5 * * * *"))
assert.equal(cron1.kind, "cron")
assert.equal(cron1.label, "Every 5 min")

const cron2 = plain(sandbox.evaluateLocalUtility("30 9 * * 1-5"))
assert.equal(cron2.kind, "cron")
assert.equal(cron2.label, "Mon–Fri at 09:30")

const cron3 = plain(sandbox.evaluateLocalUtility("0 */6 * * *"))
assert.equal(cron3.kind, "cron")
assert.equal(cron3.label, "Every 6h")
assert.equal(plain(sandbox.evaluateLocalUtility("• 30 9 * * 1-5")).label, "Mon–Fri at 09:30")
assert.equal(plain(sandbox.evaluateLocalUtility("+ */5 * * * *")).label, "Every 5 min")
assert.equal(plain(sandbox.evaluateLocalUtility("30 9 ∗ ∗ 1–5")).label, "Mon–Fri at 09:30")
// Real Tesseract OCR confusions on monospace '*' -> 'x' and '*/N' -> '%/N'
assert.equal(plain(sandbox.evaluateLocalUtility("30 9 x x 1-5")).label, "Mon–Fri at 09:30")
assert.equal(plain(sandbox.evaluateLocalUtility("0 %/6 x x *")).label, "Every 6h")
assert.equal(sandbox.evaluateLocalUtility("10 x 20 x 5"), null, "3D dimensions must not trigger cron")
assert.equal(sandbox.evaluateLocalUtility("99 99 * * *"), null)

const cidr = plain(sandbox.evaluateLocalUtility("10.0.0.42/24"))
assert.equal(cidr.kind, "cidr")
assert.equal(cidr.label.includes("254 hosts"), true)
assert.equal(cidr.detail.includes("10.0.0.1–10.0.0.254"), true)
assert.equal(sandbox.evaluateLocalUtility("999.0.0.1/24"), null)

const jwtSample = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJjYXJsb3MiLCJyb2xlIjoiYWRtaW4iLCJleHAiOjE4MDAwMDAwMDB9.signature12345"
const jwtRes = plain(sandbox.evaluateLocalUtility(jwtSample))
assert.equal(jwtRes.kind, "jwt")
assert.equal(jwtRes.label.includes("sub=carlos"), true)
assert.equal(jwtRes.label.includes("role=admin"), true)
assert.equal(jwtRes.copyValue.includes('"sub": "carlos"'), true)

const b64Res = plain(sandbox.evaluateLocalUtility("SGVsbG8gT21hcmNoeSE="))
assert.equal(b64Res.kind, "base64")
assert.equal(b64Res.copyValue, "Hello Omarchy!")
assert.equal(sandbox.evaluateLocalUtility("Document"), null, "plain English word must not trigger Base64")

// Auto 'Compare #1 & #2' smart action on 2+ pinned regions (#29)
const compare2 = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [{ x: 10, y: 10, w: 100, h: 100 }, { x: 200, y: 10, w: 100, h: 100 }],
  selectedText: "",
  windowClass: "chromium"
}))
assert.equal(compare2[0].kind, "compare_regions")
assert.equal(compare2[0].labelKey, "chip.compareTwo")
assert.equal(compare2[0].count, 2)

const compare3 = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [
    { x: 10, y: 10, w: 80, h: 80 },
    { x: 110, y: 10, w: 80, h: 80 },
    { x: 210, y: 10, w: 80, h: 80 }
  ],
  selectedText: "",
  windowClass: "chromium"
}))
assert.equal(compare3[0].kind, "compare_regions")
assert.equal(compare3[0].labelKey, "chip.compareMany")
assert.equal(compare3[0].count, 3)

// Auto-Foreign-Language & App-Context Smart Pills (#40)
const esToEn = plain(sandbox.detectForeignLanguage(
  "Esta configuración permite traducir el texto seleccionado para los usuarios.",
  "English",
  { hasSelection: true }
))
assert.equal(esToEn.detected, "spanish")
assert.equal(esToEn.target, "English")
assert.equal(
  sandbox.detectForeignLanguage("Esta configuración permite traducir el texto seleccionado para los usuarios.", "Spanish", { hasSelection: true }),
  null,
  "must not offer Translate when text is already in target language"
)
const jpToEn = plain(sandbox.detectForeignLanguage("これはスクリーンショットのテストです", "English", { hasSelection: false }))
assert.equal(jpToEn.detected, "japanese")

const autoTrCtx = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [],
  selectedText: "Der Browser zeigt eine neue Einstellung für die Benutzer und das System.",
  windowClass: "chromium",
  targetLanguage: "English"
}))
assert.equal(autoTrCtx[0].kind, "auto_translate")
assert.equal(autoTrCtx[0].targetLanguage, "English")

const diffCtx = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [],
  selectedText: "diff --git a/main.py b/main.py\n@@ -10,4 +10,5 @@\n+return True",
  windowClass: "ghostty",
  windowTitle: "nvim main.py",
  targetLanguage: "English"
}))
assert.equal(diffCtx[0].kind, "review_diff")

const codeCtx = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [],
  selectedText: "export const compute = (items) => { if (items.length > 0) return items[0]; }",
  windowClass: "zed",
  windowTitle: "logic.ts",
  targetLanguage: "English"
}))
assert.equal(codeCtx[0].kind, "review_code")

const proseCtx = plain(sandbox.detectScreenContext({
  words: [],
  codes: [],
  selectionRects: [],
  selectedText: "Today is a sunny afternoon and the weather looks great for a walk.",
  windowClass: "chromium",
  windowTitle: "News",
  targetLanguage: "English"
}))
assert.equal(proseCtx.length, 0, "regular prose in target language must surface zero smart pills")

console.log("test_logic.mjs: ALL PASSED")

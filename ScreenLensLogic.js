.pragma library

var MAX_TEXT_CHARS = 16000
var MAX_HANDOFF_HISTORY = 8

// Neutralizes markup-shaped characters before handing dynamic strings to any
// external component, tooltip, or notification sink outside PlainText.
function neutralizeMarkup(value) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;")
}

// Maps a Qt Keys.onPressed event (key, modifiers bitmask, nativeScanCode) into
// a normalized Hyprland keybind chord (e.g. "SUPER + ALT + A" or "code:192").
// Returns "" for bare modifier keypresses or Escape (caller handles cancel).
function qtKeyEventToHyprChord(key, modifiers, nativeScanCode) {
  var k = Number(key || 0)
  var mods = Number(modifiers || 0)
  var scan = Number(nativeScanCode || 0)

  // Bare modifier keys & Escape do not produce a chord.
  var bareMods = {
    0x01000000: true, // Escape
    0x01000020: true, // Shift
    0x01000021: true, // Control
    0x01000022: true, // Meta
    0x01000023: true, // Alt
    0x01000024: true, // CapsLock
    0x01000025: true, // NumLock
    0x01000026: true, // ScrollLock
    0x01000053: true, // Super_L
    0x01000054: true, // Super_R
    0x01001103: true  // AltGr
  }
  if (!k || bareMods[k]) return ""

  var modList = []
  // Qt::KeyboardModifier bitmasks: Shift=0x02000000, Control=0x04000000, Alt=0x08000000, Meta=0x10000000
  if (mods & 0x10000000) modList.push("SUPER")
  if (mods & 0x04000000) modList.push("CTRL")
  if (mods & 0x08000000) modList.push("ALT")
  if (mods & 0x02000000) modList.push("SHIFT")

  var token = ""
  // ASCII A-Z (0x41..0x5A) & 0-9 (0x30..0x39)
  if (k >= 0x41 && k <= 0x5a) {
    token = String.fromCharCode(k)
  } else if (k >= 0x30 && k <= 0x39) {
    token = String.fromCharCode(k)
  } else if (k >= 0x01000030 && k <= 0x01000047) {
    // Qt.Key_F1 (0x01000030) .. Qt.Key_F24 (0x01000047)
    token = "F" + (k - 0x01000030 + 1)
  } else {
    var special = {
      0x20: "space",
      0x2d: "minus",
      0x3d: "equal",
      0x5b: "bracketleft",
      0x5d: "bracketright",
      0x5c: "backslash",
      0x3b: "semicolon",
      0x27: "apostrophe",
      0x60: "grave",
      0x2c: "comma",
      0x2e: "period",
      0x2f: "slash",
      0x01000001: "Tab",
      0x01000002: "Tab",
      0x01000003: "BackSpace",
      0x01000004: "Return",
      0x01000005: "KP_Enter",
      0x01000006: "Insert",
      0x01000007: "Delete",
      0x01000008: "Pause",
      0x01000009: "Print",
      0x01000010: "Home",
      0x01000011: "End",
      0x01000012: "Left",
      0x01000013: "Up",
      0x01000014: "Right",
      0x01000015: "Down",
      0x01000016: "Page_Up",
      0x01000017: "Page_Down"
    }
    if (special[k]) {
      token = special[k]
    } else if (scan > 0) {
      token = "code:" + scan
    }
  }

  if (!token) return ""
  modList.push(token)
  return modList.join(" + ")
}

function clamp(value, minVal, maxVal) {
  if (value < minVal) return minVal
  if (value > maxVal) return maxVal
  return value
}

// Computes a padded logical bounding box from freehand lasso points or a
// two-point drag, clamped to the overlay bounds. Returns null if the drag
// was too small to count as an intentional selection.
function computeSelectionRect(points, overlayWidth, overlayHeight, padding) {
  if (!Array.isArray(points) || points.length < 2) return null
  if (!(overlayWidth > 0) || !(overlayHeight > 0)) return null

  var pad = typeof padding === "number" ? padding : 8
  var minX = Infinity
  var minY = Infinity
  var maxX = -Infinity
  var maxY = -Infinity

  for (var i = 0; i < points.length; i++) {
    var pt = points[i]
    if (!pt || !isFinite(pt.x) || !isFinite(pt.y)) continue
    if (pt.x < minX) minX = pt.x
    if (pt.y < minY) minY = pt.y
    if (pt.x > maxX) maxX = pt.x
    if (pt.y > maxY) maxY = pt.y
  }

  if (!isFinite(minX) || !isFinite(minY)) return null

  var rawW = maxX - minX
  var rawH = maxY - minY
  if (rawW < 12 && rawH < 12) return null

  var x = Math.round(clamp(minX - pad, 0, overlayWidth))
  var y = Math.round(clamp(minY - pad, 0, overlayHeight))
  var x2 = Math.round(clamp(maxX + pad, 0, overlayWidth))
  var y2 = Math.round(clamp(maxY + pad, 0, overlayHeight))
  var w = x2 - x
  var h = y2 - y

  if (w < 8 || h < 8) return null
  return { x: x, y: y, w: w, h: h }
}

// Computes an exact corner-to-corner bounding box rectangle for Box selection
// mode, clamped to overlay bounds with zero extra padding.
function computeBoxRect(x1, y1, x2, y2, overlayWidth, overlayHeight, minSize) {
  if (!isFinite(x1) || !isFinite(y1) || !isFinite(x2) || !isFinite(y2)) return null
  if (!(overlayWidth > 0) || !(overlayHeight > 0)) return null

  var minDim = typeof minSize === "number" ? Math.max(1, minSize) : 8
  var cx1 = clamp(x1, 0, overlayWidth)
  var cy1 = clamp(y1, 0, overlayHeight)
  var cx2 = clamp(x2, 0, overlayWidth)
  var cy2 = clamp(y2, 0, overlayHeight)

  var x = Math.round(Math.min(cx1, cx2))
  var y = Math.round(Math.min(cy1, cy2))
  var xEnd = Math.round(Math.max(cx1, cx2))
  var yEnd = Math.round(Math.max(cy1, cy2))
  var w = xEnd - x
  var h = yEnd - y

  if (w < minDim || h < minDim) return null
  return { x: x, y: y, w: w, h: h }
}

// Hit-tests a locked crop rectangle for corner resize handles ("nw","ne","sw","se"),
// edge resize handles ("n","s","e","w"), interior drag ("move"), or outside ("").
function hitTestCropHandle(rect, px, py, handleMargin) {
  if (!rect || !(rect.w > 0) || !(rect.h > 0)) return ""
  if (!isFinite(px) || !isFinite(py)) return ""

  var margin = typeof handleMargin === "number" ? handleMargin : 12
  var cornerTol = Math.max(8, Math.min(margin, Math.max(8, Math.min(rect.w, rect.h) * 0.4)))
  var edgeTol = Math.max(6, Math.min(9, cornerTol))

  var left = rect.x
  var top = rect.y
  var right = rect.x + rect.w
  var bottom = rect.y + rect.h

  // 1. Corner handles take priority over edges and interior.
  if (Math.abs(px - left) <= cornerTol && Math.abs(py - top) <= cornerTol) return "nw"
  if (Math.abs(px - right) <= cornerTol && Math.abs(py - top) <= cornerTol) return "ne"
  if (Math.abs(px - left) <= cornerTol && Math.abs(py - bottom) <= cornerTol) return "sw"
  if (Math.abs(px - right) <= cornerTol && Math.abs(py - bottom) <= cornerTol) return "se"

  // 2. Edge handles along the border segments.
  if (px >= left - edgeTol && px <= right + edgeTol) {
    if (Math.abs(py - top) <= edgeTol) return "n"
    if (Math.abs(py - bottom) <= edgeTol) return "s"
  }
  if (py >= top - edgeTol && py <= bottom + edgeTol) {
    if (Math.abs(px - left) <= edgeTol) return "w"
    if (Math.abs(px - right) <= edgeTol) return "e"
  }

  // 3. Interior drag to reposition.
  if (px >= left && px <= right && py >= top && py <= bottom) return "move"
  return ""
}

// Hit-tests an array of pinned crop regions from topmost (last) to bottommost.
function hitTestRegions(regions, px, py, handleMargin) {
  if (!Array.isArray(regions) || regions.length === 0) return { index: -1, handle: "" }
  for (var i = regions.length - 1; i >= 0; i--) {
    var h = hitTestCropHandle(regions[i], px, py, handleMargin)
    if (h) return { index: i, handle: h }
  }
  return { index: -1, handle: "" }
}

// Applies a move or resize drag delta to startRect, clamped cleanly inside
// [0..overlayWidth, 0..overlayHeight] with minimum logical size minSize (default 16).
function applyCropDrag(startRect, handle, dx, dy, overlayWidth, overlayHeight, minSize) {
  if (!startRect || !handle) return startRect
  if (!(overlayWidth > 0) || !(overlayHeight > 0)) return startRect

  var minDim = typeof minSize === "number" ? Math.max(8, minSize) : 16
  var maxW = Math.min(minDim, overlayWidth)
  var maxH = Math.min(minDim, overlayHeight)

  if (handle === "move") {
    var w = Math.min(startRect.w, overlayWidth)
    var h = Math.min(startRect.h, overlayHeight)
    var nx = Math.round(clamp(startRect.x + dx, 0, Math.max(0, overlayWidth - w)))
    var ny = Math.round(clamp(startRect.y + dy, 0, Math.max(0, overlayHeight - h)))
    return { x: nx, y: ny, w: Math.round(w), h: Math.round(h) }
  }

  var left = startRect.x
  var top = startRect.y
  var right = startRect.x + startRect.w
  var bottom = startRect.y + startRect.h

  if (handle.indexOf("w") !== -1) {
    left = clamp(startRect.x + dx, 0, right - maxW)
  }
  if (handle.indexOf("e") !== -1) {
    right = clamp(startRect.x + startRect.w + dx, left + maxW, overlayWidth)
  }
  if (handle.indexOf("n") !== -1) {
    top = clamp(startRect.y + dy, 0, bottom - maxH)
  }
  if (handle.indexOf("s") !== -1) {
    bottom = clamp(startRect.y + startRect.h + dy, top + maxH, overlayHeight)
  }

  var rx = Math.round(left)
  var ry = Math.round(top)
  var rw = Math.max(Math.round(maxW), Math.round(right - left))
  var rh = Math.max(Math.round(maxH), Math.round(bottom - top))
  return { x: rx, y: ry, w: rw, h: rh }
}

// Maps a logical overlay rectangle into physical screenshot pixels for cropping.
function logicalToImageRect(rect, overlayWidth, overlayHeight, imageWidth, imageHeight) {
  if (!rect) return null
  if (!(overlayWidth > 0) || !(overlayHeight > 0)) return null
  if (!(imageWidth > 0) || !(imageHeight > 0)) return null

  var sx = imageWidth / overlayWidth
  var sy = imageHeight / overlayHeight

  var x = Math.round(clamp(rect.x * sx, 0, imageWidth - 1))
  var y = Math.round(clamp(rect.y * sy, 0, imageHeight - 1))
  var x2 = Math.round(clamp((rect.x + rect.w) * sx, x + 1, imageWidth))
  var y2 = Math.round(clamp((rect.y + rect.h) * sy, y + 1, imageHeight))

  return { x: x, y: y, w: x2 - x, h: y2 - y }
}

// Converts OCR word boxes from image pixel space into logical overlay space.
function mapWordsToOverlay(words, imageWidth, imageHeight, overlayWidth, overlayHeight) {
  if (!Array.isArray(words) || words.length === 0) return []
  if (!(imageWidth > 0) || !(imageHeight > 0) || !(overlayWidth > 0) || !(overlayHeight > 0)) return []

  var sx = overlayWidth / imageWidth
  var sy = overlayHeight / imageHeight
  var out = []

  for (var i = 0; i < words.length; i++) {
    var w = words[i]
    if (!w || typeof w.text !== "string" || !w.text.length) continue
    out.push({
      index: out.length,
      text: w.text,
      x: w.x * sx,
      y: w.y * sy,
      w: Math.max(2, w.w * sx),
      h: Math.max(2, w.h * sy),
      lineKey: String(w.block || 0) + ":" + String(w.par || 0) + ":" + String(w.line || 0)
    })
  }
  return out
}

// Validates that a string is a safe http:// or https:// web URL (rejects
// javascript:, file:, data:, mailto:, whitespace, or control chars).
function isSafeHttpUrl(raw) {
  var s = String(raw || "").trim()
  if (!s || s.length > 2048) return false
  if (/[\s\x00-\x1f\x7f]/.test(s)) return false
  var m = s.match(/^(https?):\/\/([^\/?#]+)(?:[\/?#].*)?$/i)
  if (!m) return false
  var host = m[2]
  return host.length > 0 && host.indexOf(".") !== -1
}

// Converts decoded QR/barcode bounding boxes from image pixel space into
// logical overlay coordinates.
function mapCodesToOverlay(codes, imageWidth, imageHeight, overlayWidth, overlayHeight) {
  if (!Array.isArray(codes) || codes.length === 0) return []
  if (!(imageWidth > 0) || !(imageHeight > 0) || !(overlayWidth > 0) || !(overlayHeight > 0)) return []

  var sx = overlayWidth / imageWidth
  var sy = overlayHeight / imageHeight
  var out = []

  for (var i = 0; i < codes.length; i++) {
    var c = codes[i]
    if (!c || typeof c.data !== "string" || !c.data.trim().length) continue
    var data = c.data.trim()
    out.push({
      type: String(c.type || "QR-Code"),
      data: data,
      isUrl: !!(c.isUrl && isSafeHttpUrl(data)),
      x: (Number(c.x) || 0) * sx,
      y: (Number(c.y) || 0) * sy,
      w: Math.max(2, (Number(c.w) || 0) * sx),
      h: Math.max(2, (Number(c.h) || 0) * sy)
    })
  }
  return out
}

function _rectContainsCenter(rect, item, pad) {
  if (!rect || !item) return false
  var p = typeof pad === "number" ? pad : 4
  var cx = item.x + item.w * 0.5
  var cy = item.y + item.h * 0.5
  return cx >= rect.x - p && cx <= rect.x + rect.w + p && cy >= rect.y - p && cy <= rect.y + rect.h + p
}

function _rectOverlaps(a, b) {
  if (!a || !b) return false
  return !(a.x + a.w < b.x || a.x > b.x + b.w || a.y + a.h < b.y || a.y > b.y + b.h)
}

// Detects error banners, stack traces, compiler/runtime failures, and HTTP 4xx/5xx diagnostics.
function detectErrorSignal(text, windowClass) {
  var src = String(text || "")
  if (src.trim().length < 6) return false

  var score = 0
  var strong = [
    /Traceback\s*\(most recent call last\)/i,
    /\b(?:TypeError|ReferenceError|SyntaxError|ValueError|KeyError|AttributeError|IndexError|RuntimeError|NameError|ImportError|ModuleNotFoundError|AssertionError|NullPointerException|Segfault|Segmentation fault)\b/,
    /\b(?:SIGSEGV|SIGABRT|SIGBUS|SIGKILL|ENOENT|EACCES|ECONNREFUSED)\b/,
    /\bpanic:\s/i,
    /\bFATAL\b/,
    /\bUnhandledPromiseRejection\b/,
    /\b(?:exit(?:ed)?(?:\s+with)?\s+code|status)\s+[1-9]\d*\b/i,
    /\berror\[E\d+\]/i,
    /\bHTTP\s+[45]\d{2}\b/i,
    /\bPermission denied\b/i,
    /\bCannot (?:find module|read propert|assign)\b/i,
    /\bundefined reference to\b/i,
    /\bat\s+\S+\.(?:js|ts|tsx|jsx|py|rs|go|java|cpp|c|h|qml):\d+/i
  ]
  for (var i = 0; i < strong.length; i++) {
    if (strong[i].test(src)) score += 2
    if (score >= 2) return true
  }

  var medium = [
    /\berror:\s+\S/i,
    /\bexception\b/i,
    /\bstack\s*trace\b/i,
    /\bfailed\b/i,
    /\bwarning:\s+\S/i
  ]
  for (var j = 0; j < medium.length; j++) {
    if (medium[j].test(src)) score += 1
  }

  if (score >= 1) {
    var win = String(windowClass || "").toLowerCase()
    if (/ghostty|alacritty|kitty|foot|wezterm|konsole|xterm|code|cursor|zed|nvim|vim|jetbrains|idea|pycharm/.test(win)) {
      score += 1
    }
  }
  return score >= 2
}

// Detects tabular layouts from OCR word bounding boxes by extracting aligned
// vertical column tracks (left- or right-aligned), verifying a contiguous run
// of evenly spaced rows with no interleaved non-table rows (e.g. DM/inbox
// preview lines), and rejecting multi-pane prose UIs.
function detectTableLayout(words, opts) {
  if (!Array.isArray(words) || words.length < 6) return false

  var o = opts || ({})
  var hasSelection = Boolean(o.hasSelection)

  var valid = []
  var heights = []
  for (var i = 0; i < words.length; i++) {
    var w = words[i]
    if (!w || !w.text || !String(w.text).trim() || !(w.h > 0) || !(w.w > 0)) continue
    valid.push(w)
    heights.push(w.h)
  }
  if (valid.length < 6) return false

  heights.sort(function(a, b) { return a - b })
  var medH = Math.max(8, heights[Math.floor(heights.length / 2)])
  var rowTol = Math.max(6, medH * 0.6)
  var colGap = Math.max(18, medH * 1.45)
  var alignTol = Math.max(14, medH * 1.15)
  var maxRowStep = Math.max(68, medH * 4.2)
  var maxColGutter = Math.max(260, medH * 18)

  // Strict top-to-bottom sort before clustering into visual rows.
  valid.sort(function(a, b) {
    var ay = a.y + a.h * 0.5
    var by = b.y + b.h * 0.5
    if (ay !== by) return ay - by
    return a.x - b.x
  })

  // Cluster into visual rows, preserving ALL rows (including 1-column rows so
  // interleaved preview/snippet lines in chat or inbox lists are detected).
  var allRows = []
  for (var j = 0; j < valid.length; j++) {
    var word = valid[j]
    var cy = word.y + word.h * 0.5
    var row = allRows.length > 0 ? allRows[allRows.length - 1] : null
    if (!row || Math.abs(cy - row.cy) > rowTol) {
      allRows.push({ cy: cy, words: [word] })
    } else {
      row.words.push(word)
    }
  }
  if (allRows.length < 3) return false

  // Split each row into horizontal cells and classify cell compactness/data.
  var compactCells = []
  for (var r = 0; r < allRows.length; r++) {
    var rw = allRows[r].words
    rw.sort(function(a, b) { return a.x - b.x })
    var cells = []
    var rowMinX = Infinity
    var rowMaxX2 = -Infinity
    var rowMaxWords = 0

    for (var k = 0; k < rw.length; k++) {
      var cur = rw[k]
      var prev = cells.length > 0 ? cells[cells.length - 1] : null
      if (!prev || cur.x - prev.x2 >= colGap) {
        cells.push({
          rowIdx: r,
          cy: allRows[r].cy,
          x: cur.x,
          x2: cur.x + cur.w,
          h: cur.h,
          text: String(cur.text).trim(),
          wordCount: 1
        })
      } else {
        prev.x2 = Math.max(prev.x2, cur.x + cur.w)
        prev.h = Math.max(prev.h, cur.h)
        prev.text += " " + String(cur.text).trim()
        prev.wordCount += 1
      }
      if (cur.x < rowMinX) rowMinX = cur.x
      if (cur.x + cur.w > rowMaxX2) rowMaxX2 = cur.x + cur.w
    }

    for (var c = 0; c < cells.length; c++) {
      var cell = cells[c]
      var t = cell.text
      if (cell.wordCount > rowMaxWords) rowMaxWords = cell.wordCount
      cell.isNumeric = /^[\$€£¥+\-~≈]?\d[\d,.:%\/-]*[kKmMbB%]?(?:\/(?:mo|yr|hr|s))?$/i.test(t)
      cell.isDatum = cell.isNumeric ||
        /^(?:true|false|yes|no|n\/a|ok|pass|fail|active|pending|open|closed|done)$/i.test(t) ||
        /^[A-Z]{2,5}$/.test(t)
      cell.isProse = cell.wordCount >= 6 || t.length > 38
      cell.isCompact = !cell.isProse && cell.h >= medH * 0.55 && cell.h <= medH * 1.9
      if (cell.isCompact) compactCells.push(cell)
    }

    allRows[r].cells = cells
    allRows[r].minX = rowMinX
    allRows[r].maxX2 = rowMaxX2
    allRows[r].maxWords = rowMaxWords
  }

  var minCols = hasSelection ? 2 : 3
  if (compactCells.length < minCols * 3) return false

  // Discover non-overlapping vertical column tracks (left- or right-aligned)
  // backed by >= 3 distinct rows.
  var usedCell = {}
  var tracks = []
  var safety = 0
  while (safety < 24) {
    safety++
    var bestTrack = null

    for (var ci = 0; ci < compactCells.length; ci++) {
      if (usedCell[ci]) continue
      var anchor = compactCells[ci]
      var modes = ["left", "right"]
      for (var mi = 0; mi < modes.length; mi++) {
        var mode = modes[mi]
        var anchorPos = mode === "left" ? anchor.x : anchor.x2
        var byRow = {}
        var members = []
        for (var cj = 0; cj < compactCells.length; cj++) {
          if (usedCell[cj]) continue
          var cand = compactCells[cj]
          var candPos = mode === "left" ? cand.x : cand.x2
          var diff = Math.abs(candPos - anchorPos)
          if (diff <= alignTol) {
            var prevPick = byRow[cand.rowIdx]
            if (!prevPick || diff < prevPick.diff) {
              byRow[cand.rowIdx] = { idx: cj, cell: cand, diff: diff }
            }
          }
        }
        for (var rk in byRow) {
          if (Object.prototype.hasOwnProperty.call(byRow, rk)) {
            members.push(byRow[rk])
          }
        }
        if (members.length < 3) continue
        if (!bestTrack || members.length > bestTrack.members.length) {
          bestTrack = { mode: mode, pos: anchorPos, members: members }
        }
      }
    }

    if (!bestTrack) break

    var tMinX = Infinity
    var tMaxX2 = -Infinity
    var rowMap = {}
    for (var tk = 0; tk < bestTrack.members.length; tk++) {
      var m = bestTrack.members[tk]
      usedCell[m.idx] = true
      rowMap[m.cell.rowIdx] = m.cell
      if (m.cell.x < tMinX) tMinX = m.cell.x
      if (m.cell.x2 > tMaxX2) tMaxX2 = m.cell.x2
    }

    tracks.push({
      minX: tMinX,
      maxX2: tMaxX2,
      centerX: (tMinX + tMaxX2) * 0.5,
      rowMap: rowMap
    })
  }

  if (tracks.length < minCols) return false
  tracks.sort(function(a, b) { return a.minX - b.minX })

  // Evaluate contiguous slices of column tracks for a genuine table grid.
  for (var a = 0; a < tracks.length; a++) {
    for (var b = a + minCols - 1; b < tracks.length; b++) {
      var sliceLen = b - a + 1
      var validGutters = true
      for (var p = a; p < b; p++) {
        if (tracks[p + 1].minX < tracks[p].minX + 12) { validGutters = false; break }
        if (tracks[p + 1].minX - tracks[p].maxX2 > maxColGutter) { validGutters = false; break }
      }
      if (!validGutters) break

      var gridX1 = tracks[a].minX
      var gridX2 = tracks[b].maxX2
      var minTrackHits = sliceLen === 2 ? 2 : Math.max(3, Math.ceil(sliceLen * 0.7))

      // Collect rows populated across this column slice with uniform cell height.
      var matched = []
      for (var ri = 0; ri < allRows.length; ri++) {
        var rowCells = []
        var minH = Infinity
        var maxH = 0
        for (var ti = a; ti <= b; ti++) {
          var tc = tracks[ti].rowMap[ri]
          if (tc) {
            rowCells.push({ trackOffset: ti - a, cell: tc })
            if (tc.h < minH) minH = tc.h
            if (tc.h > maxH) maxH = tc.h
          }
        }
        if (rowCells.length >= minTrackHits && minH > 0 && (maxH / minH) <= 1.75) {
          matched.push({ rowIdx: ri, cy: allRows[ri].cy, cells: rowCells })
        }
      }

      var minRowsNeeded = sliceLen === 2 ? 4 : 3
      if (matched.length < minRowsNeeded) continue

      // Split matched rows into contiguous vertical runs (no large vertical
      // jumps and no interleaved prose / non-table rows inside [gridX1, gridX2]).
      var runStart = 0
      while (runStart < matched.length) {
        var run = [matched[runStart]]
        var wrappedGaps = 0

        for (var nxt = runStart + 1; nxt < matched.length; nxt++) {
          var prevM = run[run.length - 1]
          var curM = matched[nxt]
          var dy = curM.cy - prevM.cy
          if (dy <= 0 || dy > maxRowStep) break

          // Count intervening rows in allRows overlapping this table's X-band.
          var intervening = 0
          var hasProseIntervening = false
          for (var mid = prevM.rowIdx + 1; mid < curM.rowIdx; mid++) {
            var midRow = allRows[mid]
            var overlapsGrid = !(midRow.maxX2 < gridX1 - 4 || midRow.minX > gridX2 + 4)
            if (overlapsGrid) {
              intervening++
              if (midRow.maxWords >= 4) hasProseIntervening = true
            }
          }

          if (intervening > 1 || hasProseIntervening) break
          if (intervening === 1) {
            if (sliceLen === 2) break
            wrappedGaps++
          }
          run.push(curM)
        }

        if (run.length >= minRowsNeeded) {
          var maxAllowedWrapped = Math.floor((run.length - 1) / 3)
          if (wrappedGaps <= maxAllowedWrapped) {
            // Check row-spacing regularity.
            var minDy = Infinity
            var maxDy = 0
            for (var d = 1; d < run.length; d++) {
              var step = run[d].cy - run[d - 1].cy
              if (step < minDy) minDy = step
              if (step > maxDy) maxDy = step
            }
            var spacingOk = maxDy <= Math.max(minDy * 2.2, minDy + medH * 1.4)

            if (spacingOk) {
              var trackHits = []
              for (var z = 0; z < sliceLen; z++) trackHits.push(0)
              var datumCount = 0
              var col1Count = 0
              var col1Numeric = 0
              var totalWords = 0
              var totalCells = 0

              for (var rr = 0; rr < run.length; rr++) {
                var rc = run[rr].cells
                for (var cc = 0; cc < rc.length; cc++) {
                  var off = rc[cc].trackOffset
                  var cellObj = rc[cc].cell
                  trackHits[off]++
                  totalCells++
                  totalWords += cellObj.wordCount
                  if (cellObj.isDatum) datumCount++
                  if (off === 1) {
                    col1Count++
                    if (cellObj.isNumeric) col1Numeric++
                  }
                }
              }

              var activeTracks = 0
              for (var th = 0; th < trackHits.length; th++) {
                if (trackHits[th] >= minRowsNeeded) activeTracks++
              }
              var avgWordsPerCell = totalCells > 0 ? totalWords / totalCells : 99

              if (avgWordsPerCell <= 3.5 && activeTracks >= minCols) {
                if (sliceLen >= 3 && (datumCount >= 2 || run.length >= 4)) {
                  return true
                }
                if (sliceLen === 2 && hasSelection && col1Count >= 4 && col1Numeric >= Math.ceil(col1Count * 0.5)) {
                  return true
                }
              }
            }
          }
        }

        runStart += Math.max(1, run.length)
      }
    }
  }

  return false
}

function _canonicalLanguageName(lang) {
  var s = String(lang || "").trim().toLowerCase()
  if (!s) return "english"
  if (/^(en|eng|english|ingl[eé]s|anglais|englisch)/.test(s)) return "english"
  if (/^(es|spa|spanish|espa[nñ]ol|espagnol|spanisch)/.test(s)) return "spanish"
  if (/^(fr|fra|french|fran[cç]ais|franc[eé]s|franz[oö]sisch)/.test(s)) return "french"
  if (/^(de|deu|german|deutsch|alem[aá]n|allemand)/.test(s)) return "german"
  if (/^(pt|por|portuguese|portugu[eê]s|portugais|portugiesisch)/.test(s)) return "portuguese"
  if (/^(it|ita|italian|italiano|italien|italienisch)/.test(s)) return "italian"
  if (/^(ja|jpn|japanese|japon[eé]s|japonais|japanisch)/.test(s)) return "japanese"
  if (/^(zh|chi|chinese|chino|chinois|chinesisch)/.test(s)) return "chinese"
  if (/^(ko|kor|korean|coreano|cor[eé]en|koreanisch)/.test(s)) return "korean"
  if (/^(ru|rus|russian|ruso|russe|russisch)/.test(s)) return "russian"
  if (/^(ar|ara|arabic|[aá]rabe|arabe|arabisch)/.test(s)) return "arabic"
  return s
}

// High-precision 0 ms local language detector for auto-surfacing Translate pills
// when on-screen text differs from the user's configured target language.
function detectForeignLanguage(text, targetLanguage, opts) {
  var src = String(text || "").trim()
  if (src.length < 6) return null
  var o = opts || ({})
  var hasSelection = Boolean(o.hasSelection)
  var targetRaw = String(targetLanguage || "English").trim() || "English"
  var targetCanon = _canonicalLanguageName(targetRaw)

  // 1. Non-Latin scripts (very high precision even on full-screen OCR)
  var kana = (src.match(/[\u3040-\u30ff]/g) || []).length
  var hangul = (src.match(/[\uac00-\ud7af]/g) || []).length
  var cjk = (src.match(/[\u4e00-\u9fff]/g) || []).length
  var cyrillic = (src.match(/[\u0400-\u04ff]/g) || []).length
  var arabic = (src.match(/[\u0600-\u06ff]/g) || []).length

  var detected = ""
  if (kana >= 4) detected = "japanese"
  else if (hangul >= 4) detected = "korean"
  else if (cjk >= 6) detected = "chinese"
  else if (cyrillic >= 6) detected = "russian"
  else if (arabic >= 6) detected = "arabic"

  // 2. Latin-script languages (require selection or substantial text to avoid UI chrome false positives)
  if (!detected && (hasSelection || src.length >= 60)) {
    var words = src.toLowerCase().match(/[a-zà-öø-ÿ]{2,}/g) || []
    if (words.length >= 4) {
      var stops = {
        english: { the: 2, and: 2, that: 2, with: 2, this: 2, from: 2, have: 2, are: 1, for: 1, not: 1, you: 1, your: 2, will: 2, would: 2, should: 2 },
        spanish: { que: 2, los: 2, las: 2, una: 2, por: 2, para: 2, con: 2, del: 2, como: 2, pero: 2, este: 2, esta: 2, está: 3, también: 3, porque: 3, sobre: 2, donde: 2, muy: 2 },
        french:  { les: 2, des: 2, une: 2, pour: 2, dans: 2, que: 1, qui: 2, avec: 2, est: 2, sont: 2, cette: 3, mais: 2, vous: 2, nous: 2, plus: 2, être: 3, très: 3, aussi: 2 },
        german:  { der: 2, die: 2, das: 2, und: 3, ist: 2, nicht: 3, mit: 2, ein: 2, eine: 2, auf: 2, für: 3, von: 2, den: 2, dem: 2, sich: 3, werden: 3, auch: 3, oder: 3 },
        portuguese: { que: 1, não: 3, para: 2, com: 2, uma: 2, por: 2, dos: 2, das: 2, como: 2, mais: 2, mas: 2, está: 3, são: 3, também: 3, você: 3, muito: 2, isso: 2 },
        italian: { che: 2, gli: 2, della: 3, delle: 3, sono: 2, per: 2, con: 2, una: 2, questo: 3, questa: 3, anche: 3, perché: 3, essere: 3, come: 2, tutto: 2 }
      }
      var scores = { english: 0, spanish: 0, french: 0, german: 0, portuguese: 0, italian: 0 }
      for (var i = 0; i < words.length; i++) {
        var wd = words[i]
        for (var lang in stops) {
          if (Object.prototype.hasOwnProperty.call(stops[lang], wd)) {
            scores[lang] += stops[lang][wd]
          }
        }
      }
      // Distinctive diacritic boosts
      if (/[ñ¿¡]/i.test(src)) scores.spanish += 4
      if (/[ßäöü]/i.test(src)) scores.german += 4
      if (/[œçêèù]/i.test(src)) scores.french += 3
      if (/[ãõç]/i.test(src)) scores.portuguese += 4

      var bestLang = ""
      var bestScore = 0
      var secondScore = 0
      for (var lg in scores) {
        if (scores[lg] > bestScore) {
          secondScore = bestScore
          bestScore = scores[lg]
          bestLang = lg
        } else if (scores[lg] > secondScore) {
          secondScore = scores[lg]
        }
      }
      if (bestScore >= 5 && bestScore >= secondScore + 2) {
        detected = bestLang
      }
    }
  }

  if (!detected || detected === targetCanon) return null
  return { detected: detected, target: targetRaw }
}

// Detects high-confidence developer/app-specific contexts (git diffs or code
// selections inside IDEs/terminals) while staying invisible on regular prose.
function detectAppContextAction(text, windowClass, windowTitle, hasSelection) {
  var src = String(text || "").trim()
  if (src.length < 20) return null

  var win = (String(windowClass || "") + " " + String(windowTitle || "")).toLowerCase()
  var isDevApp = /ghostty|alacritty|kitty|foot|wezterm|konsole|xterm|code|cursor|zed|nvim|vim|jetbrains|idea|pycharm|helix|sublime|github|gitlab/.test(win)
  if (!isDevApp) return null

  // 1. Explicit git diff / pull request patch markers
  if (/(?:^|\s)(?:diff --git|@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@|\+\+\+ b\/|--- a\/)/.test(src)) {
    return {
      kind: "review_diff",
      icon: "󰊢",
      labelKey: "chip.reviewDiff",
      payload: ""
    }
  }

  // 2. Selected code snippet in an IDE or terminal
  if (hasSelection && src.length >= 25) {
    var codeHits = 0
    var codePatterns = [
      /\b(?:function|const|let|var|class|interface|struct|impl|pub\s+fn|fn|def|async|await|import|export|return)\b/,
      /=>|::|->|\{\s*$|\}\s*$|;\s*$/m,
      /\b(?:if|for|while|switch|match)\s*\(/
    ]
    for (var i = 0; i < codePatterns.length; i++) {
      if (codePatterns[i].test(src)) codeHits++
    }
    if (codeHits >= 2) {
      return {
        kind: "review_code",
        icon: "󰅴",
        labelKey: "chip.reviewCode",
        payload: ""
      }
    }
  }

  return null
}

// Analyzes active OCR words, decoded QR/barcodes, selection bounds, and window
// metadata locally (0 ms) and returns up to 2 prioritized smart quick actions.
function detectScreenContext(opts) {
  var o = opts || ({})
  var words = Array.isArray(o.words) ? o.words : []
  var codes = Array.isArray(o.codes) ? o.codes : []
  var rects = Array.isArray(o.selectionRects) && o.selectionRects.length > 0
    ? o.selectionRects
    : (o.selectionRect ? [o.selectionRect] : [])
  var selectedText = String(o.selectedText || "").trim()

  var activeWords = words
  var activeCodes = codes

  if (rects.length > 0) {
    activeWords = []
    for (var i = 0; i < words.length; i++) {
      for (var r = 0; r < rects.length; r++) {
        if (_rectContainsCenter(rects[r], words[i], 4)) {
          activeWords.push(words[i])
          break
        }
      }
    }
    activeCodes = []
    for (var j = 0; j < codes.length; j++) {
      for (var cr = 0; cr < rects.length; cr++) {
        if (_rectOverlaps(rects[cr], codes[j])) {
          activeCodes.push(codes[j])
          break
        }
      }
    }
  }

  var activeText = selectedText
  if (!activeText && activeWords.length > 0) {
    var parts = []
    for (var w = 0; w < activeWords.length; w++) parts.push(activeWords[w].text)
    activeText = parts.join(" ")
  }

  var actions = []

  // 1. Highest-precision signal: QR code / barcode detected.
  if (activeCodes.length > 0) {
    var primaryCode = activeCodes[0]
    if (primaryCode.isUrl && isSafeHttpUrl(primaryCode.data)) {
      actions.push({
        kind: "qr_open",
        icon: "󰐲",
        labelKey: "chip.openQrUrl",
        payload: primaryCode.data
      })
      actions.push({
        kind: "qr_copy",
        icon: "󰆏",
        labelKey: "chip.copyQr",
        payload: primaryCode.data
      })
      return actions
    }
    actions.push({
      kind: "qr_copy",
      icon: "󰐲",
      labelKey: "chip.copyQr",
      payload: primaryCode.data
    })
  }

  // 2. Multi-region pin comparison (Shift+drag 2+ regions -> Compare #1 & #2).
  if (actions.length < 2 && rects.length >= 2) {
    actions.push({
      kind: "compare_regions",
      icon: "󱒒",
      labelKey: rects.length === 2 ? "chip.compareTwo" : "chip.compareMany",
      count: rects.length,
      payload: ""
    })
  }

  // 3. Stack traces, compiler errors, HTTP errors, crash diagnostics.
  if (actions.length < 2 && detectErrorSignal(activeText, o.windowClass)) {
    actions.push({
      kind: "diagnose",
      icon: "󰃤",
      labelKey: "chip.diagnose",
      payload: ""
    })
  }

  // 4. Auto-foreign-language detection -> Translate -> <targetLanguage> (#40).
  var hasSelection = rects.length > 0 || selectedText.length > 0
  if (actions.length < 2) {
    var foreign = detectForeignLanguage(activeText, o.targetLanguage, { hasSelection: hasSelection })
    if (foreign) {
      actions.push({
        kind: "auto_translate",
        icon: "󰗊",
        labelKey: "chip.translateTo",
        targetLanguage: foreign.target,
        payload: foreign.target
      })
    }
  }

  // 5. Tabular data (aligned multi-column OCR word grid).
  if (actions.length < 2 && detectTableLayout(activeWords, { hasSelection: rects.length > 0 })) {
    actions.push({
      kind: "extract_table",
      icon: "󰓫",
      labelKey: "chip.extractTable",
      payload: ""
    })
  }

  // 6. App-context smart pill (git diff / code review in IDEs & terminals) (#40).
  if (actions.length < 2) {
    var appAct = detectAppContextAction(activeText, o.windowClass, o.windowTitle, hasSelection)
    if (appAct) actions.push(appAct)
  }

  return actions.slice(0, 2)
}

// Finds the word directly under (px, py), or the closest word within maxDist.
function hitTestWord(words, px, py, maxDist) {
  if (!Array.isArray(words) || words.length === 0) return -1
  var limit = typeof maxDist === "number" ? maxDist : 28
  var bestIdx = -1
  var bestDistSq = limit * limit

  for (var i = 0; i < words.length; i++) {
    var w = words[i]
    if (px >= w.x && px <= w.x + w.w && py >= w.y && py <= w.y + w.h) {
      return i
    }
    var cx = clamp(px, w.x, w.x + w.w)
    var cy = clamp(py, w.y, w.y + w.h)
    var dx = px - cx
    var dy = py - cy
    var distSq = dx * dx + dy * dy
    if (distSq < bestDistSq) {
      bestDistSq = distSq
      bestIdx = i
    }
  }
  return bestIdx
}

// Selects words either by reading-order range [startIdx..endIdx] when the drag
// starts and ends on words, or by bounding-box intersection fallback.
function selectWordsBetween(words, startIdx, endIdx, dragRect) {
  if (!Array.isArray(words) || words.length === 0) {
    return { indices: [], text: "", bounds: null }
  }

  var indices = []
  if (startIdx >= 0 && endIdx >= 0) {
    var lo = Math.min(startIdx, endIdx)
    var hi = Math.max(startIdx, endIdx)
    for (var i = lo; i <= hi; i++) indices.push(i)
  } else if (dragRect) {
    var rx2 = dragRect.x + dragRect.w
    var ry2 = dragRect.y + dragRect.h
    for (var j = 0; j < words.length; j++) {
      var w = words[j]
      var overlaps = !(w.x + w.w < dragRect.x || w.x > rx2 || w.y + w.h < dragRect.y || w.y > ry2)
      if (overlaps) indices.push(j)
    }
  }

  return formatSelectedWords(words, indices)
}

// Extracts OCR words whose center points fall inside rect (with a 2 px margin)
// in reading order with line breaks preserved. Enables 0 ms Extract Text when
// full-screen OCR has already completed.
function extractWordsInRect(words, rect) {
  if (!Array.isArray(words) || words.length === 0 || !rect) {
    return { indices: [], text: "", bounds: null }
  }
  var x1 = rect.x - 2
  var y1 = rect.y - 2
  var x2 = rect.x + rect.w + 2
  var y2 = rect.y + rect.h + 2
  var indices = []
  for (var i = 0; i < words.length; i++) {
    var w = words[i]
    if (!w) continue
    var cx = w.x + w.w * 0.5
    var cy = w.y + w.h * 0.5
    if (cx >= x1 && cx <= x2 && cy >= y1 && cy <= y2) {
      indices.push(i)
    }
  }
  return formatSelectedWords(words, indices)
}

function formatSelectedWords(words, indices) {
  if (!Array.isArray(indices) || indices.length === 0) {
    return { indices: [], text: "", bounds: null }
  }

  var parts = []
  var prevLine = null
  var minX = Infinity
  var minY = Infinity
  var maxX = -Infinity
  var maxY = -Infinity

  for (var i = 0; i < indices.length; i++) {
    var w = words[indices[i]]
    if (!w) continue
    if (prevLine !== null) {
      parts.push(w.lineKey !== prevLine ? "\n" : " ")
    }
    parts.push(w.text)
    prevLine = w.lineKey

    if (w.x < minX) minX = w.x
    if (w.y < minY) minY = w.y
    if (w.x + w.w > maxX) maxX = w.x + w.w
    if (w.y + w.h > maxY) maxY = w.y + w.h
  }

  var text = parts.join("").slice(0, MAX_TEXT_CHARS)
  var bounds = isFinite(minX) ? { x: minX, y: minY, w: maxX - minX, h: maxY - minY } : null
  return { indices: indices, text: text, bounds: bounds }
}

// Darkens bright/pastel accents when rendered as text/selected fills on a
// Light theme surface so foreground contrast stays crisp without losing hue.
function accentForTheme(themeMode, accentColor) {
  var s = String(accentColor || "#7aa2f7").trim()
  if (String(themeMode || "system").toLowerCase() !== "light") return s
  var m = s.match(/^#([0-9a-fA-F]{6})/)
  if (!m) return s
  var hex = m[1]
  var r = parseInt(hex.slice(0, 2), 16)
  var g = parseInt(hex.slice(2, 4), 16)
  var b = parseInt(hex.slice(4, 6), 16)
  var lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
  if (lum <= 0.32) return "#" + hex.toLowerCase()
  // Scale channels down smoothly until relative luminance sits around ~0.26
  // (gives >= 5.2:1 contrast on #f5f6fa while preserving the accent hue).
  var factor = Math.max(0.28, Math.min(0.75, 0.26 / lum))
  function h2(v) {
    var clamped = Math.max(0, Math.min(255, Math.round(v)))
    var out = clamped.toString(16)
    return out.length < 2 ? ("0" + out) : out
  }
  return "#" + h2(r * factor) + h2(g * factor) + h2(b * factor)
}

// Resolves the active surface palette for "system" | "dark" | "light" theme
// overrides while always preserving the live Omarchy accent and urgent colors.
function resolveThemePalette(themeMode, systemPalette) {
  var sys = systemPalette || ({})
  var mode = String(themeMode || "system").toLowerCase()
  var baseAccent = sys.accent || "#7aa2f7"
  if (mode === "dark") {
    return {
      background: "#181a22",
      text: "#e6e9f2",
      border: "#353b4d",
      scrim: "#7a000000",
      accent: baseAccent,
      controlAccent: baseAccent,
      urgent: sys.urgent || "#f7768e"
    }
  }
  if (mode === "light") {
    return {
      background: "#f5f6fa",
      text: "#1b1f2a",
      border: "#c7cddb",
      scrim: "#520f1420",
      accent: baseAccent,
      controlAccent: accentForTheme("light", baseAccent),
      urgent: sys.urgent || "#d6455d"
    }
  }
  return {
    background: sys.background || "#101315",
    text: sys.text || "#cacccc",
    border: sys.border || "#cacccc",
    scrim: sys.scrim || "#70101315",
    accent: baseAccent,
    controlAccent: baseAccent,
    urgent: sys.urgent || "#a55555"
  }
}

// Builds a clear, structured prompt for handing the session off to
// `omarchy agent prompt` so the user's coding agent has full visual & text context.
function buildAgentHandoffPrompt(opts) {
  var lines = []
  lines.push("Context captured via ScreenLens:")

  if (opts && opts.windowClass) {
    var winLabel = opts.windowTitle
      ? opts.windowClass + " — " + opts.windowTitle
      : opts.windowClass
    lines.push("- Active window: " + winLabel)
  }

  if (opts && opts.imagePath) {
    lines.push("- Screenshot file: " + opts.imagePath)
  }

  if (opts && opts.crop) {
    lines.push("- Selected region (image px): x=" + opts.crop.x + ", y=" + opts.crop.y + ", w=" + opts.crop.w + ", h=" + opts.crop.h)
  }

  if (opts && opts.selectedText) {
    lines.push("")
    lines.push("Selected on-screen text:")
    lines.push('"""')
    lines.push(String(opts.selectedText).slice(0, 4000))
    lines.push('"""')
  }

  if (opts && Array.isArray(opts.messages) && opts.messages.length > 0) {
    var recent = opts.messages.slice(-MAX_HANDOFF_HISTORY)
    lines.push("")
    lines.push("Prior ScreenLens conversation:")
    for (var i = 0; i < recent.length; i++) {
      var msg = recent[i]
      if (!msg || !msg.text) continue
      var role = msg.role === "user" ? "User" : "Assistant"
      lines.push(role + ": " + String(msg.text).slice(0, 2000))
    }
  }

  if (opts && opts.draftPrompt && String(opts.draftPrompt).trim().length > 0) {
    lines.push("")
    lines.push("Follow-up request: " + String(opts.draftPrompt).trim())
  } else {
    lines.push("")
    lines.push("Continue helping me with what is shown above. Inspect the screenshot file if helpful.")
  }

  return lines.join("\n")
}

function _normWhitespace(value) {
  return String(value === undefined || value === null ? "" : value).trim().replace(/\s+/g, " ")
}

function _countOccurrences(haystack, needle) {
  if (!haystack || !needle) return 0
  var count = 0
  var pos = 0
  while (true) {
    var idx = haystack.indexOf(needle, pos)
    if (idx === -1) break
    count++
    pos = idx + needle.length
  }
  return count
}

// Merges a Superwhisper voice transcript into the prompt field without
// duplicating it when Superwhisper's auto-paste / Wayland text-commit has
// already inserted the transcript into the focused input.
function mergeVoiceTranscript(beforeText, currentText, transcript) {
  var before = String(beforeText || "")
  var current = String(currentText || "")
  var clean = String(transcript || "").trim()
  if (!clean) return current

  var normClean = _normWhitespace(clean)
  if (current !== before) {
    var beforeCount = _countOccurrences(_normWhitespace(before), normClean)
    var currentCount = _countOccurrences(_normWhitespace(current), normClean)
    if (currentCount > beforeCount) {
      return current
    }
  }

  var trimmedCurrent = current.trim()
  return trimmedCurrent ? (trimmedCurrent + " " + clean) : clean
}

// Collapses an immediate late auto-paste duplicate if Superwhisper commits the
// same transcript into the focused field right after ScreenLens inserted it
// (or right after auto-submit cleared the input box).
function dedupeLateVoicePaste(currentText, expectedAfterInsert, transcript) {
  var current = String(currentText || "")
  var expected = String(expectedAfterInsert || "")
  var clean = String(transcript || "").trim()
  if (!current || !clean || current === expected) return current

  var normCurrent = _normWhitespace(current)
  var normExpected = _normWhitespace(expected)
  var normClean = _normWhitespace(clean)
  if (!normExpected) {
    return normCurrent === normClean ? "" : current
  }
  if (_countOccurrences(normCurrent, normClean) <= _countOccurrences(normExpected, normClean)) {
    return current
  }

  // Strip one extra occurrence of the transcript (adjacent with or without space)
  // and verify the remaining text matches what ScreenLens expected.
  var idx = normCurrent.lastIndexOf(normClean)
  if (idx !== -1) {
    var candidate = _normWhitespace(normCurrent.slice(0, idx) + " " + normCurrent.slice(idx + normClean.length))
    if (candidate === normExpected) {
      return expected
    }
  }
  return current
}

// Safely parses a JSON summon payload passed to ScreenLens.open(payloadJson).
function parseLaunchPayload(payloadJson) {
  var out = { voice: false, autoSubmit: null, mode: "", autoCopy: false, autoPaste: false, continueFile: "", restoreFile: "" }
  if (!payloadJson) return out
  var obj = null
  if (typeof payloadJson === "object") {
    obj = payloadJson
  } else {
    try { obj = JSON.parse(String(payloadJson)) } catch (e) { obj = null }
  }
  if (!obj || typeof obj !== "object") return out
  if (obj.voice === true || obj.voiceAutoSubmit === true) {
    out.voice = true
  }
  if (typeof obj.voiceAutoSubmit === "boolean") {
    out.autoSubmit = obj.voiceAutoSubmit
  } else if (typeof obj.autoSubmit === "boolean") {
    out.autoSubmit = obj.autoSubmit
  }
  if (typeof obj.mode === "string") {
    var m = obj.mode.trim().toLowerCase()
    if (m === "lasso" || m === "box" || m === "text") {
      out.mode = m
    }
  }
  if (obj.autoCopy === true) {
    out.autoCopy = true
  }
  if (obj.autoPaste === true) {
    out.autoPaste = true
  }
  var ipcPathRe = /^\/tmp\/omarchy-screenlens-ipc-[0-9]+-[0-9]+-[A-Za-z0-9]{8,16}\.json$/
  if (typeof obj.continueFile === "string" && ipcPathRe.test(obj.continueFile.trim())) {
    out.continueFile = obj.continueFile.trim()
  }
  if (typeof obj.restoreFile === "string" && ipcPathRe.test(obj.restoreFile.trim())) {
    out.restoreFile = obj.restoreFile.trim()
  }
  return out
}

// Clamps a floating mini-card position cleanly inside screen bounds with margin.
function clampFloatingPosition(x, y, cardW, cardH, screenW, screenH, margin) {
  var m = typeof margin === "number" ? Math.max(0, margin) : 16
  var maxX = Math.max(m, Number(screenW || 0) - Number(cardW || 0) - m)
  var maxY = Math.max(m, Number(screenH || 0) - Number(cardH || 0) - m)
  return {
    x: Math.round(clamp(Number(x || 0), m, maxX)),
    y: Math.round(clamp(Number(y || 0), m, maxY))
  }
}

// Built-in default quick-action chips for Alt+1..4 when user has not customized them.
var DEFAULT_QUICK_CHIPS = [
  {
    id: "explain",
    label: "Explain",
    icon: "󰋗",
    action: "prompt",
    task: "auto",
    prompt: "Explain what is shown here clearly and concisely."
  },
  {
    id: "summarize",
    label: "Summarize",
    icon: "󰦨",
    action: "prompt",
    task: "auto",
    prompt: "Summarize the key points shown here in concise bullets."
  },
  {
    id: "translate",
    label: "Translate",
    icon: "󰗊",
    action: "prompt",
    task: "translate",
    prompt: "Translate any visible text here into {{language}}. If it is already in {{language}}, briefly clarify any jargon or idioms."
  },
  {
    id: "extract",
    label: "Extract Text",
    icon: "󰗧",
    action: "extract_text",
    task: "text",
    prompt: ""
  }
]

// Resolves user-configured quickChips into 4 safe, ready-to-render Alt+1..4 chip objects.
function resolveQuickChips(userConfig, fallbackLabels) {
  var fb = fallbackLabels || ({})
  var configured = (userConfig && Array.isArray(userConfig.quickChips)) ? userConfig.quickChips : []
  var defaultEnglishById = {}
  for (var d = 0; d < DEFAULT_QUICK_CHIPS.length; d++) {
    defaultEnglishById[DEFAULT_QUICK_CHIPS[d].id] = DEFAULT_QUICK_CHIPS[d].label
  }
  var out = []
  for (var i = 0; i < 4; i++) {
    var def = DEFAULT_QUICK_CHIPS[i]
    var defLabel = fb[def.id] || def.label
    var raw = (i < configured.length && configured[i] && typeof configured[i] === "object") ? configured[i] : null
    if (!raw) {
      out.push({
        id: def.id,
        label: defLabel,
        icon: def.icon,
        action: def.action,
        task: def.task,
        prompt: def.prompt,
        key: "Alt+" + (i + 1)
      })
      continue
    }
    var cid = String(raw.id || ("chip-" + (i + 1)))
    var action = (raw.action === "extract_text") ? "extract_text" : "prompt"
    var task = String(raw.task || "auto")
    if (task !== "auto" && task !== "general" && task !== "vision" && task !== "text" && task !== "translate") {
      task = "auto"
    }
    var rawLabel = String(raw.label || "").replace(/\s+/g, " ").trim().slice(0, 28)
    // If the saved chip still carries an unmodified built-in English label,
    // display the active locale's translation instead of pinning it to English.
    var label = rawLabel || defLabel
    if (fb[cid] && defaultEnglishById[cid] && rawLabel === defaultEnglishById[cid]) {
      label = fb[cid]
    }
    var icon = String(raw.icon || "").trim().slice(0, 4) || def.icon
    var prompt = String(raw.prompt || "").trim().slice(0, 1200)
    if (action === "prompt" && !prompt) {
      prompt = def.prompt || "Explain what is shown here clearly and concisely."
    }
    out.push({
      id: cid,
      label: label,
      icon: icon,
      action: action,
      task: action === "extract_text" ? "text" : task,
      prompt: action === "extract_text" ? "" : prompt,
      key: "Alt+" + (i + 1)
    })
  }
  return out
}

// Expands template placeholders (currently {{language}}) inside a quick-chip prompt.
function renderChipPrompt(template, vars) {
  var tpl = String(template || "").trim()
  if (!tpl) return ""
  var v = vars || ({})
  var lang = String(v.language || "English").trim() || "English"
  return tpl.replace(/\{\{\s*language\s*\}\}/gi, lang)
}

function _formatUtilityNumber(num, maxDecimals) {
  if (typeof num !== "number" || !isFinite(num)) return ""
  var dec = typeof maxDecimals === "number" ? maxDecimals : 2
  var rounded = Number(num.toFixed(dec))
  if (Object.is(rounded, -0)) rounded = 0
  var str = String(rounded)
  var parts = str.split(".")
  if (Math.abs(rounded) >= 10000) {
    parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",")
  }
  return parts.length > 1 ? (parts[0] + "." + parts[1]) : parts[0]
}

// Strict safe recursive-descent arithmetic evaluator (never uses eval/Function).
function _safeEvalArithmetic(expr) {
  var src = String(expr || "").trim()
  if (!src || src.length > 64) return null
  // Normalize unicode operators and strip thousand-separator commas inside numbers.
  var norm = src
    .replace(/[×✕]/g, "*")
    .replace(/[÷]/g, "/")
    .replace(/[−–—]/g, "-")
    .replace(/(\d),(?=\d{3}\b)/g, "$1")

  // Reject dates (2026-11-28, 11/28/2026, 11/28), phone numbers, and bare numbers.
  if (/^\d{4}-\d{1,2}-\d{1,2}$/.test(norm)) return null
  if (/^\d{1,2}\/\d{1,2}(?:\/\d{2,4})?$/.test(norm)) return null
  if (/^\d{3}-\d{3,4}(?:-\d{4})?$/.test(norm)) return null
  if (/^[\d.\s]+$/.test(norm)) return null
  if (!/^[0-9.\s+\-*/^()]+$/.test(norm)) return null

  // Tokenize numbers, operators, and parens.
  var tokens = []
  var i = 0
  var hasOp = false
  while (i < norm.length) {
    var ch = norm[i]
    if (ch === " " || ch === "\t") { i++; continue }
    if ((ch >= "0" && ch <= "9") || ch === ".") {
      var start = i
      var dots = 0
      while (i < norm.length && ((norm[i] >= "0" && norm[i] <= "9") || norm[i] === ".")) {
        if (norm[i] === ".") dots++
        i++
      }
      if (dots > 1) return null
      var rawNum = norm.slice(start, i)
      if (rawNum === ".") return null
      var val = parseFloat(rawNum)
      if (!isFinite(val)) return null
      tokens.push({ t: "num", v: val })
      continue
    }
    if (ch === "+" || ch === "-" || ch === "*" || ch === "/" || ch === "^") {
      hasOp = true
      tokens.push({ t: "op", v: ch })
      i++
      continue
    }
    if (ch === "(" || ch === ")") {
      tokens.push({ t: ch, v: ch })
      i++
      continue
    }
    return null
  }
  if (!hasOp || tokens.length < 3) return null

  // Reject compact integer-hyphen-integer sports scores or IDs like "26-13" when
  // there are no spaces and no other operators; "26 - 13" with spaces evaluates.
  if (/^\d{1,3}-\d{1,3}$/.test(norm)) return null

  var pos = 0
  var depth = 0
  function peek() { return pos < tokens.length ? tokens[pos] : null }
  function consume() { return tokens[pos++] }

  function parseExpr() {
    var left = parseTerm()
    if (left === null) return null
    while (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-")) {
      var op = consume().v
      var right = parseTerm()
      if (right === null) return null
      left = op === "+" ? (left + right) : (left - right)
      if (!isFinite(left)) return null
    }
    return left
  }

  function parseTerm() {
    var left = parsePower()
    if (left === null) return null
    while (peek() && peek().t === "op" && (peek().v === "*" || peek().v === "/")) {
      var op = consume().v
      var right = parsePower()
      if (right === null) return null
      if (op === "/") {
        if (Math.abs(right) < 1e-12) return null
        left = left / right
      } else {
        left = left * right
      }
      if (!isFinite(left)) return null
    }
    return left
  }

  function parsePower() {
    var base = parseUnary()
    if (base === null) return null
    if (peek() && peek().t === "op" && peek().v === "^") {
      consume()
      var exp = parsePower()
      if (exp === null || Math.abs(exp) > 100) return null
      var res = Math.pow(base, exp)
      if (!isFinite(res)) return null
      return res
    }
    return base
  }

  function parseUnary() {
    if (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-")) {
      var op = consume().v
      var inner = parseUnary()
      if (inner === null) return null
      return op === "-" ? -inner : inner
    }
    return parsePrimary()
  }

  function parsePrimary() {
    var tok = peek()
    if (!tok) return null
    if (tok.t === "num") {
      consume()
      return tok.v
    }
    if (tok.t === "(") {
      if (depth >= 12) return null
      depth++
      consume()
      var inner = parseExpr()
      if (inner === null || !peek() || peek().t !== ")") return null
      consume()
      depth--
      return inner
    }
    return null
  }

  var result = parseExpr()
  if (result === null || pos !== tokens.length || !isFinite(result)) return null
  return result
}

// Strips stray OCR wrapper punctuation (bullets, backticks, trailing commas/periods)
// without damaging negative signs, math parentheses, or compound inch marks (5'11").
function _cleanUtilityInput(text) {
  var s = String(text || "").replace(/\s+/g, " ").trim()
  if (!s) return ""
  // Strip leading bullets, dots, quotes, backticks, chevrons, or bullet misreads ("+ " before non-digit / paren)
  s = s.replace(/^[•·▪▫◦‣⁃«»`'"*,;:\s]+/, "")
  // Strip trailing bullets, backticks, commas, semicolons, colons, periods (preserve trailing " after digit for 5'11")
  s = s.replace(/[•·▪▫◦‣⁃«»`',;:\.\s]+$/, "")
  if (s.length >= 2 && s[0] === '"' && s[s.length - 1] === '"') {
    s = s.slice(1, -1).trim()
  }
  // If OCR misread a leading bullet dot as "+ " before a unit/temp/time (e.g. "+ 145 km"), strip it.
  if (/^\+\s+\S/.test(s) && !/^\+\s*\d[\d.,]*\s*[+\-*/×÷^]/.test(s)) {
    s = s.replace(/^\+\s+/, "")
  }
  return s.trim()
}

// Pure-JS Base64 / Base64URL decoder returning UTF-8 string or null if invalid/binary.
function _decodeBase64Utf8(raw, urlSafe) {
  var s = String(raw || "").trim()
  if (urlSafe) {
    s = s.replace(/-/g, "+").replace(/_/g, "/")
    while (s.length % 4 !== 0) s += "="
  } else {
    if (s.length % 4 !== 0) return null
  }
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null
  var alpha = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  var bytes = []
  for (var i = 0; i < s.length; i += 4) {
    var c1 = alpha.indexOf(s[i])
    var c2 = alpha.indexOf(s[i + 1])
    var c3 = s[i + 2] === "=" ? -1 : alpha.indexOf(s[i + 2])
    var c4 = s[i + 3] === "=" ? -1 : alpha.indexOf(s[i + 3])
    if (c1 < 0 || c2 < 0 || (s[i + 2] !== "=" && c3 < 0) || (s[i + 3] !== "=" && c4 < 0)) return null
    var n = (c1 << 18) | (c2 << 12) | ((c3 < 0 ? 0 : c3) << 6) | (c4 < 0 ? 0 : c4)
    bytes.push((n >> 16) & 255)
    if (c3 >= 0) bytes.push((n >> 8) & 255)
    if (c4 >= 0) bytes.push(n & 255)
  }
  var pct = ""
  for (var b = 0; b < bytes.length; b++) {
    var v = bytes[b]
    // Reject non-printable control bytes (keep tab/LF/CR)
    if (v < 32 && v !== 9 && v !== 10 && v !== 13) return null
    if (v === 127) return null
    pct += "%" + (v < 16 ? "0" : "") + v.toString(16)
  }
  try {
    return decodeURIComponent(pct)
  } catch (e) {
    return null
  }
}

function _rgbToHex(r, g, b) {
  function h(v) {
    var s = Math.max(0, Math.min(255, Math.round(v))).toString(16)
    return s.length < 2 ? ("0" + s) : s
  }
  return "#" + h(r) + h(g) + h(b)
}

function _rgbToHsl(r, g, b) {
  var rn = r / 255, gn = g / 255, bn = b / 255
  var max = Math.max(rn, gn, bn), min = Math.min(rn, gn, bn)
  var h = 0, s = 0, l = (max + min) / 2
  if (max !== min) {
    var d = max - min
    s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
    if (max === rn) h = (gn - bn) / d + (gn < bn ? 6 : 0)
    else if (max === gn) h = (bn - rn) / d + 2
    else h = (rn - gn) / d + 4
    h *= 60
  }
  return "hsl(" + Math.round(h) + ", " + Math.round(s * 100) + "%, " + Math.round(l * 100) + "%)"
}

function _hslToRgb(h, sPct, lPct) {
  var hn = ((h % 360) + 360) % 360
  var s = Math.max(0, Math.min(100, sPct)) / 100
  var l = Math.max(0, Math.min(100, lPct)) / 100
  var c = (1 - Math.abs(2 * l - 1)) * s
  var x = c * (1 - Math.abs(((hn / 60) % 2) - 1))
  var m = l - c / 2
  var r1 = 0, g1 = 0, b1 = 0
  if (hn < 60) { r1 = c; g1 = x }
  else if (hn < 120) { r1 = x; g1 = c }
  else if (hn < 180) { g1 = c; b1 = x }
  else if (hn < 240) { g1 = x; b1 = c }
  else if (hn < 300) { r1 = x; b1 = c }
  else { r1 = c; b1 = x }
  return [Math.round((r1 + m) * 255), Math.round((g1 + m) * 255), Math.round((b1 + m) * 255)]
}

function _evalColorUtility(clean) {
  var r = -1, g = -1, b = -1, srcKind = ""
  var hexM = clean.match(/^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/)
  if (hexM) {
    var hx = hexM[1]
    if (hx.length === 3) hx = hx[0] + hx[0] + hx[1] + hx[1] + hx[2] + hx[2]
    r = parseInt(hx.slice(0, 2), 16)
    g = parseInt(hx.slice(2, 4), 16)
    b = parseInt(hx.slice(4, 6), 16)
    srcKind = "hex"
  }
  var rgbM = !srcKind && clean.match(/^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*[0-9.]+%?)?\s*\)$/i)
  if (rgbM) {
    r = parseInt(rgbM[1], 10); g = parseInt(rgbM[2], 10); b = parseInt(rgbM[3], 10)
    if (r <= 255 && g <= 255 && b <= 255) srcKind = "rgb"
  }
  var hslM = !srcKind && clean.match(/^hsla?\(\s*(\d{1,3})(?:deg)?\s*,\s*(\d{1,3})%\s*,\s*(\d{1,3})%(?:\s*,\s*[0-9.]+%?)?\s*\)$/i)
  if (hslM) {
    var hVal = parseInt(hslM[1], 10), sVal = parseInt(hslM[2], 10), lVal = parseInt(hslM[3], 10)
    if (hVal <= 360 && sVal <= 100 && lVal <= 100) {
      var rgb = _hslToRgb(hVal, sVal, lVal)
      r = rgb[0]; g = rgb[1]; b = rgb[2]
      srcKind = "hsl"
    }
  }
  if (!srcKind) return null
  var hex = _rgbToHex(r, g, b)
  var rgbStr = "rgb(" + r + ", " + g + ", " + b + ")"
  var hslStr = _rgbToHsl(r, g, b)
  var primary = srcKind === "hex" ? rgbStr : hex
  return {
    kind: "color",
    icon: "󰏘",
    swatch: hex,
    label: primary,
    copyValue: primary,
    detail: hex + " · " + rgbStr + " · " + hslStr
  }
}

function _pad2(n) { return n < 10 ? ("0" + n) : String(n) }

function _formatRelativeDelta(msDiff) {
  var absSec = Math.round(Math.abs(msDiff) / 1000)
  var future = msDiff > 0
  if (absSec < 60) return future ? ("in " + absSec + "s") : (absSec + "s ago")
  var mins = Math.round(absSec / 60)
  if (mins < 60) return future ? ("in " + mins + "m") : (mins + "m ago")
  var hrs = Math.round(mins / 60)
  if (hrs < 48) return future ? ("in " + hrs + "h") : (hrs + "h ago")
  var days = Math.round(hrs / 24)
  if (days < 365) return future ? ("in " + days + "d") : (days + "d ago")
  var yrs = (days / 365).toFixed(1).replace(/\.0$/, "")
  return future ? ("in " + yrs + "y") : (yrs + "y ago")
}

function _evalEpochUtility(clean, nowDate) {
  if (!/^\d{10}$/.test(clean) && !/^\d{13}$/.test(clean)) return null
  var rawNum = Number(clean)
  var isMs = clean.length === 13
  var ms = isMs ? rawNum : (rawNum * 1000)
  // Restrict to realistic Unix timestamps (2001-09-09 .. 2049-03-22) to avoid random IDs
  if (ms < 1000000000000 || ms > 2500000000000) return null
  var dt = new Date(ms)
  if (isNaN(dt.getTime())) return null
  var iso = dt.toISOString().replace(/\.\d{3}Z$/, "Z")
  var shortUtc = dt.getUTCFullYear() + "-" + _pad2(dt.getUTCMonth() + 1) + "-" + _pad2(dt.getUTCDate())
    + " " + _pad2(dt.getUTCHours()) + ":" + _pad2(dt.getUTCMinutes()) + " UTC"
  var refNow = (nowDate && typeof nowDate.getTime === "function") ? nowDate : new Date()
  var rel = _formatRelativeDelta(ms - refNow.getTime())
  return {
    kind: "epoch",
    icon: "󰃰",
    label: shortUtc,
    copyValue: iso,
    detail: clean + (isMs ? " (ms)" : " (s)") + " = " + iso + " (" + rel + ")"
  }
}

function _evalCronUtility(clean) {
  var rawParts = clean.split(/\s+/)
  if (rawParts.length !== 5) return null
  var parts = []
  var hadRealStarOrSlash = false
  var ocrWildcardCount = 0
  for (var p = 0; p < 5; p++) {
    var tok = rawParts[p]
    if (tok.indexOf("*") !== -1 || tok.indexOf("/") !== -1) hadRealStarOrSlash = true
    // Tesseract frequently OCRs monospace '*' as 'x', '×', or '+' and '*/N' as '%/N' or 'x/N'.
    if (/^[xX×+]$/.test(tok)) {
      tok = "*"
      ocrWildcardCount++
    } else if (/^[xX×%+¥]\/(\d{1,2})$/.test(tok)) {
      tok = "*/" + tok.slice(2)
      hadRealStarOrSlash = true
    }
    parts.push(tok)
  }
  var fieldRe = /^(\*|\d{1,2}|\*\/\d{1,2}|\d{1,2}-\d{1,2}|\d{1,2}(?:,\d{1,2})+)$/
  var wildOrStepCount = 0
  for (var i = 0; i < 5; i++) {
    if (!fieldRe.test(parts[i])) return null
    if (parts[i] === "*" || parts[i].indexOf("*/") === 0) wildOrStepCount++
  }
  if (wildOrStepCount === 0) return null
  // Guard against 3D dimensions like "10 x 20 x 5": if wildcards came solely from OCR 'x'
  // (no real '*' or '/'), require adjacent wildcards or a range/step in the remaining fields.
  if (!hadRealStarOrSlash && ocrWildcardCount > 0) {
    var hasAdjacentWild = false
    for (var a = 0; a < 4; a++) {
      if (parts[a] === "*" && parts[a + 1] === "*") hasAdjacentWild = true
    }
    if (!hasAdjacentWild) return null
  }
  var normalizedCron = parts.join(" ")
  var min = parts[0], hr = parts[1], dom = parts[2], mon = parts[3], dow = parts[4]
  function inRange(val, lo, hi) {
    if (val === "*") return true
    var stepM = val.match(/^\*\/(\d+)$/)
    if (stepM) { var st = parseInt(stepM[1], 10); return st >= 1 && st <= hi }
    var nums = val.split(/[-,]/)
    for (var k = 0; k < nums.length; k++) {
      var n = parseInt(nums[k], 10)
      if (!isFinite(n) || n < lo || n > hi) return false
    }
    return true
  }
  if (!inRange(min, 0, 59) || !inRange(hr, 0, 23) || !inRange(dom, 1, 31) || !inRange(mon, 1, 12) || !inRange(dow, 0, 7)) {
    return null
  }
  var dowNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  function dowLabel(d) {
    if (d === "*") return ""
    if (d === "1-5") return "Mon–Fri"
    if (d === "0,6" || d === "6,0") return "weekends"
    var rm = d.match(/^(\d)-(\d)$/)
    if (rm) return dowNames[parseInt(rm[1], 10)] + "–" + dowNames[parseInt(rm[2], 10)]
    if (/^\d$/.test(d)) return dowNames[parseInt(d, 10)]
    return "days " + d
  }
  var summary = ""
  if (min === "*" && hr === "*" && dom === "*" && mon === "*" && dow === "*") {
    summary = "Every minute"
  } else if (/^\*\/\d+$/.test(min) && hr === "*" && dom === "*" && mon === "*" && dow === "*") {
    summary = "Every " + min.slice(2) + " min"
  } else if (min === "0" && hr === "*" && dom === "*" && mon === "*" && dow === "*") {
    summary = "Every hour"
  } else if (/^\d+$/.test(min) && /^\*\/\d+$/.test(hr) && dom === "*" && mon === "*" && dow === "*") {
    summary = "Every " + hr.slice(2) + "h" + (min === "0" ? "" : (" at :" + _pad2(parseInt(min, 10))))
  } else if (/^\d+$/.test(min) && /^\d+$/.test(hr) && dom === "*" && mon === "*") {
    var timeStr = _pad2(parseInt(hr, 10)) + ":" + _pad2(parseInt(min, 10))
    var dStr = dowLabel(dow)
    summary = dStr ? (dStr + " at " + timeStr) : ("Daily at " + timeStr)
  } else if (/^\d+$/.test(min) && /^\d+$/.test(hr) && /^\d+$/.test(dom) && mon === "*" && dow === "*") {
    summary = "Day " + dom + " monthly at " + _pad2(parseInt(hr, 10)) + ":" + _pad2(parseInt(min, 10))
  } else {
    var bits = []
    bits.push(min === "*" ? "every min" : ("min " + min))
    if (hr !== "*") bits.push("hr " + hr)
    if (dom !== "*") bits.push("day " + dom)
    if (mon !== "*") bits.push("mo " + mon)
    if (dow !== "*") bits.push(dowLabel(dow))
    summary = bits.join(", ")
  }
  return {
    kind: "cron",
    icon: "󰅐",
    label: summary,
    copyValue: summary,
    detail: "Cron " + normalizedCron + " · " + summary
  }
}

function _evalCidrUtility(clean) {
  var m = clean.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\/(\d{1,2})$/)
  if (!m) return null
  var o1 = parseInt(m[1], 10), o2 = parseInt(m[2], 10), o3 = parseInt(m[3], 10), o4 = parseInt(m[4], 10)
  var prefix = parseInt(m[5], 10)
  if (o1 > 255 || o2 > 255 || o3 > 255 || o4 > 255 || prefix < 0 || prefix > 32) return null
  var ip = (((o1 << 24) >>> 0) | (o2 << 16) | (o3 << 8) | o4) >>> 0
  var mask = prefix === 0 ? 0 : ((0xFFFFFFFF << (32 - prefix)) >>> 0)
  var net = (ip & mask) >>> 0
  var bcast = (net | (~mask >>> 0)) >>> 0
  function ipStr(n) {
    return ((n >>> 24) & 255) + "." + ((n >>> 16) & 255) + "." + ((n >>> 8) & 255) + "." + (n & 255)
  }
  var total = Math.pow(2, 32 - prefix)
  var usable = prefix === 32 ? 1 : (prefix === 31 ? 2 : Math.max(0, total - 2))
  var first = prefix >= 31 ? net : ((net + 1) >>> 0)
  var last = prefix >= 31 ? bcast : ((bcast - 1) >>> 0)
  var rangeStr = prefix === 32 ? ipStr(net) : (ipStr(first) + "–" + ipStr(last))
  var usableLabel = usable.toLocaleString ? usable.toLocaleString("en-US") : String(usable)
  var label = usableLabel + (usable === 1 ? " host" : " hosts") + " (" + ipStr(net) + "/" + prefix + ")"
  var detail = ipStr(net) + "/" + prefix + " · " + usableLabel + " usable (" + rangeStr + ")"
  return {
    kind: "cidr",
    icon: "󰩠",
    label: label,
    copyValue: detail,
    detail: detail
  }
}

function _evalJwtOrBase64Utility(rawInput) {
  var s = String(rawInput || "").trim().replace(/^["'`(\[]+|["'`)\],;]+$/g, "")
  if (s.length < 8 || s.length > 1024 || /\s/.test(s)) return null

  // 1. JWT payload decoder (header.payload.signature)
  if (/^eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}$/.test(s)) {
    var segs = s.split(".")
    var decodedPayload = _decodeBase64Utf8(segs[1], true)
    if (decodedPayload) {
      try {
        var obj = JSON.parse(decodedPayload)
        if (obj && typeof obj === "object") {
          var summaryBits = []
          if (obj.sub !== undefined) summaryBits.push("sub=" + String(obj.sub).slice(0, 16))
          if (obj.role !== undefined) summaryBits.push("role=" + String(obj.role).slice(0, 12))
          if (typeof obj.exp === "number" && obj.exp > 1000000000) {
            var expDt = new Date(obj.exp * 1000)
            if (!isNaN(expDt.getTime())) {
              summaryBits.push("exp " + expDt.toISOString().slice(0, 10))
            }
          }
          var pretty = JSON.stringify(obj, null, 2)
          var lbl = summaryBits.length > 0 ? ("JWT: " + summaryBits.join(" · ")) : "JWT payload decoded"
          return {
            kind: "jwt",
            icon: "󰘦",
            label: lbl,
            copyValue: pretty,
            detail: "Decoded JWT payload: " + decodedPayload.slice(0, 120)
          }
        }
      } catch (e) {}
    }
  }

  // 2. High-confidence Base64 (must be valid length, non-word shape, and 100% printable text)
  if (s.length >= 8 && s.length <= 256 && s.length % 4 === 0 && /^[A-Za-z0-9+/]+={0,2}$/.test(s)) {
    // Guard against ordinary CamelCase or English words: require padding '=', '+'/'/', or mixed digits+letters
    var hasPadOrSym = /[=+/]/.test(s)
    var hasDigitAndMixed = /[0-9]/.test(s) && /[a-z]/.test(s) && /[A-Z]/.test(s)
    if (hasPadOrSym || hasDigitAndMixed) {
      var decoded = _decodeBase64Utf8(s, false)
      if (decoded && decoded.trim().length >= 3) {
        var printableRatio = decoded.replace(/[^\x20-\x7E\t\n\r]/g, "").length / decoded.length
        if (printableRatio >= 0.9) {
          var oneLine = decoded.replace(/\s+/g, " ").trim()
          var preview = oneLine.length > 32 ? (oneLine.slice(0, 31) + "…") : oneLine
          return {
            kind: "base64",
            icon: "󰘦",
            label: "→ " + preview,
            copyValue: decoded,
            detail: "Base64 decoded: " + oneLine.slice(0, 120)
          }
        }
      }
    }
  }
  return null
}

// Evaluates short selected text locally (0 ms, zero API calls, zero eval) for
// colors, Unix epochs, cron schedules, CIDR subnets, JWT/Base64, temperature,
// common unit conversions, timezones, percentages, and arithmetic.
function evaluateLocalUtility(text, opts) {
  var rawStr = String(text || "").trim()
  if (rawStr.length < 2 || rawStr.length > 1024) return null

  // Allow longer tokens for JWT / Base64 before applying the 64-char formula guard
  var jwtOrB64 = _evalJwtOrBase64Utility(rawStr)
  if (jwtOrB64) return jwtOrB64

  // Standard 5-field Cron schedules (strip bullets/wrappers without stripping '*' wildcards)
  var cronRaw = rawStr
    .replace(/[∗✱﹡]/g, "*")
    .replace(/[–—]/g, "-")
    .replace(/^[\s•◦▪▸►›→\-+>·,:;'"`(\[]+|[\s•◦▪·.,;:'"`)\]]+$/g, "")
    .trim()
  if (cronRaw.length >= 9 && cronRaw.length <= 64) {
    var cronRes = _evalCronUtility(cronRaw)
    if (cronRes) return cronRes
  }

  var clean = _cleanUtilityInput(rawStr)
  if (clean.length < 2 || clean.length > 64) return null

  var o = opts || ({})

  // 0a. Color codes (#hex, rgb(), hsl()) with live preview swatch
  var colorRes = _evalColorUtility(clean)
  if (colorRes) return colorRes

  // 0b. Unix epoch timestamps (10-digit seconds or 13-digit milliseconds)
  var epochRes = _evalEpochUtility(clean, o.nowDate)
  if (epochRes) return epochRes

  // 0c. IPv4 CIDR subnet calculations
  var cidrRes = _evalCidrUtility(clean)
  if (cidrRes) return cidrRes

  // 1. Temperature (°F <-> °C, K -> °C)
  var tempMatch = clean.match(/^([+-]?\d+(?:\.\d+)?)\s*(?:(°|º|deg(?:rees?)?)\s*)?(fahrenheit|celsius|kelvin|[CFK])$/i)
  if (tempMatch) {
    var tVal = parseFloat(tempMatch[1])
    var hasDeg = !!tempMatch[2]
    var unitRaw = tempMatch[3].toLowerCase()
    var hasSpace = /\s/.test(clean)
    var isFullWord = unitRaw.length > 1
    // Require °/deg, full unit name, or whitespace + realistic range so "2C" or "4F" codes never trigger.
    if (isFinite(tVal) && (hasDeg || isFullWord || (hasSpace && tVal >= -150 && tVal <= 2000))) {
      var u = unitRaw[0]
      if (u === "f") {
        var cVal = (tVal - 32) * 5 / 9
        var cStr = _formatUtilityNumber(cVal, 1) + " °C"
        return { kind: "temp", icon: "󰔏", label: cStr, copyValue: cStr, detail: clean + " = " + cStr }
      }
      if (u === "c") {
        var fVal = tVal * 9 / 5 + 32
        var fStr = _formatUtilityNumber(fVal, 1) + " °F"
        return { kind: "temp", icon: "󰔏", label: fStr, copyValue: fStr, detail: clean + " = " + fStr }
      }
      if (u === "k" && tVal >= 0 && (isFullWord || hasSpace)) {
        var kcVal = tVal - 273.15
        var kcStr = _formatUtilityNumber(kcVal, 1) + " °C"
        return { kind: "temp", icon: "󰔏", label: kcStr, copyValue: kcStr, detail: clean + " = " + kcStr }
      }
    }
  }

  // 2. Timezone conversion to local time (e.g. "2:30 PM PST", "14:00 UTC", "9am EST")
  var tzMatch = clean.match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(UTC|GMT|EST|EDT|CST|CDT|MST|MDT|PST|PDT|ET|CT|MT|PT|BST|CET|CEST|IST|JST|AEST|AEDT)$/i)
  if (tzMatch) {
    var hr = parseInt(tzMatch[1], 10)
    var min = tzMatch[2] !== undefined ? parseInt(tzMatch[2], 10) : 0
    var ampm = tzMatch[3] ? tzMatch[3].toLowerCase() : ""
    var tzCode = tzMatch[4].toUpperCase()
    var validTime = (tzMatch[2] !== undefined || ampm !== "") && min >= 0 && min <= 59
    if (validTime) {
      if (ampm) {
        if (hr < 1 || hr > 12) validTime = false
        else {
          if (ampm === "pm" && hr !== 12) hr += 12
          if (ampm === "am" && hr === 12) hr = 0
        }
      } else if (hr < 0 || hr > 23) {
        validTime = false
      }
    }
    if (validTime) {
      var refDate = o.nowDate instanceof Date ? o.nowDate : new Date()
      // Standard UTC offsets in minutes (positive east of UTC, negative west).
      var janOff = new Date(refDate.getFullYear(), 0, 1).getTimezoneOffset()
      var julOff = new Date(refDate.getFullYear(), 6, 1).getTimezoneOffset()
      var isDstLocal = refDate.getTimezoneOffset() < Math.max(janOff, julOff)
      var tzOffsets = {
        UTC: 0, GMT: 0,
        EST: -300, EDT: -240, ET: isDstLocal ? -240 : -300,
        CST: -360, CDT: -300, CT: isDstLocal ? -300 : -360,
        MST: -420, MDT: -360, MT: isDstLocal ? -360 : -420,
        PST: -480, PDT: -420, PT: isDstLocal ? -420 : -480,
        BST: 60, CET: 60, CEST: 120, IST: 330, JST: 540, AEST: 600, AEDT: 660
      }
      if (Object.prototype.hasOwnProperty.call(tzOffsets, tzCode)) {
        var srcOffMin = tzOffsets[tzCode]
        // JS getTimezoneOffset() is minutes WEST of UTC, so local east-offset is -getTimezoneOffset().
        var localOffMin = typeof o.localOffsetMin === "number" ? o.localOffsetMin : (-refDate.getTimezoneOffset())
        var targetOffMin = (srcOffMin === localOffMin) ? 0 : localOffMin
        var targetSuffix = (srcOffMin === localOffMin) ? "UTC" : "local"
        var totalMin = hr * 60 + min - srcOffMin + targetOffMin
        var dayDelta = 0
        while (totalMin < 0) { totalMin += 1440; dayDelta -= 1 }
        while (totalMin >= 1440) { totalMin -= 1440; dayDelta += 1 }
        var outHr24 = Math.floor(totalMin / 60)
        var outMin = totalMin % 60
        var minPad = outMin < 10 ? ("0" + outMin) : String(outMin)
        var formatted = ""
        if (targetSuffix === "UTC") {
          var hrPad = outHr24 < 10 ? ("0" + outHr24) : String(outHr24)
          formatted = hrPad + ":" + minPad + " UTC"
        } else {
          var outAmPm = outHr24 >= 12 ? "PM" : "AM"
          var outHr12 = outHr24 % 12
          if (outHr12 === 0) outHr12 = 12
          formatted = outHr12 + ":" + minPad + " " + outAmPm
        }
        var dayTag = dayDelta > 0 ? " (+1d)" : (dayDelta < 0 ? " (-1d)" : "")
        var label = targetSuffix === "UTC" ? (formatted + dayTag) : (formatted + " local" + dayTag)
        return { kind: "time", icon: "󰥔", label: label, copyValue: formatted, detail: clean + " = " + label }
      }
    }
  }

  // 3. Compound feet & inches height (e.g. 5'11", 5 ft 11 in)
  var heightMatch = clean.match(/^(\d{1,2})\s*(?:'|ft|feet)\s*(\d{1,2}(?:\.\d+)?)\s*(?:"|in|inches)?$/i)
  if (heightMatch) {
    var ft = parseInt(heightMatch[1], 10)
    var inch = parseFloat(heightMatch[2])
    if (ft >= 0 && ft <= 12 && inch >= 0 && inch < 12) {
      var cmH = (ft * 12 + inch) * 2.54
      var cmStr = _formatUtilityNumber(cmH, 1) + " cm"
      return { kind: "unit", icon: "󰓡", label: cmStr, copyValue: cmStr, detail: clean + " = " + cmStr }
    }
  }

  // 4. Standard metric <-> imperial unit conversions
  var unitMatch = clean.match(/^([+-]?\d[\d,]*(?:\.\d+)?)(\s*)(km|kilometers?|kilometres?|mi|miles?|meters?|metres?|m|ft|feet|foot|inches|inch|in|cm|centimeters?|centimetres?|mm|millimeters?|millimetres?|yd|yards?|kg|kilograms?|grams?|g|lbs?|pounds?|oz|ounces?|liters?|litres?|ml|milliliters?|millilitres?|gal|gallons?|mph|kph|km\/h)$/i)
  if (unitMatch) {
    var uNum = parseFloat(unitMatch[1].replace(/,/g, ""))
    var uSpace = unitMatch[2]
    var uKey = unitMatch[3].toLowerCase()
    // Avoid false positives on chat timestamps like "5m" or short codes like "2g" / "4in" without clear context.
    var ambiguousBare = (uKey === "m" || uKey === "g" || uKey === "in") && !uSpace
    if (isFinite(uNum) && !ambiguousBare) {
      var convTable = {
        km: [0.621371, "mi", 2], kilometer: [0.621371, "mi", 2], kilometers: [0.621371, "mi", 2], kilometre: [0.621371, "mi", 2], kilometres: [0.621371, "mi", 2],
        mi: [1.609344, "km", 2], mile: [1.609344, "km", 2], miles: [1.609344, "km", 2],
        m: [3.28084, "ft", 2], meter: [3.28084, "ft", 2], meters: [3.28084, "ft", 2], metre: [3.28084, "ft", 2], metres: [3.28084, "ft", 2],
        ft: [0.3048, "m", 2], foot: [0.3048, "m", 2], feet: [0.3048, "m", 2],
        cm: [0.393701, "in", 2], centimeter: [0.393701, "in", 2], centimeters: [0.393701, "in", 2], centimetre: [0.393701, "in", 2], centimetres: [0.393701, "in", 2],
        mm: [0.0393701, "in", 2], millimeter: [0.0393701, "in", 2], millimeters: [0.0393701, "in", 2], millimetre: [0.0393701, "in", 2], millimetres: [0.0393701, "in", 2],
        in: [2.54, "cm", 2], inch: [2.54, "cm", 2], inches: [2.54, "cm", 2],
        yd: [0.9144, "m", 2], yard: [0.9144, "m", 2], yards: [0.9144, "m", 2],
        kg: [2.204623, "lb", 2], kilogram: [2.204623, "lb", 2], kilograms: [2.204623, "lb", 2],
        lb: [0.453592, "kg", 2], lbs: [0.453592, "kg", 2], pound: [0.453592, "kg", 2], pounds: [0.453592, "kg", 2],
        g: [0.035274, "oz", 2], gram: [0.035274, "oz", 2], grams: [0.035274, "oz", 2],
        oz: [28.34952, "g", 1], ounce: [28.34952, "g", 1], ounces: [28.34952, "g", 1],
        liter: [0.264172, "gal", 2], liters: [0.264172, "gal", 2], litre: [0.264172, "gal", 2], litres: [0.264172, "gal", 2],
        ml: [0.033814, "fl oz", 2], milliliter: [0.033814, "fl oz", 2], milliliters: [0.033814, "fl oz", 2], millilitre: [0.033814, "fl oz", 2], millilitres: [0.033814, "fl oz", 2],
        gal: [3.785412, "L", 2], gallon: [3.785412, "L", 2], gallons: [3.785412, "L", 2],
        mph: [1.609344, "km/h", 1],
        kph: [0.621371, "mph", 1], "km/h": [0.621371, "mph", 1]
      }
      var spec = convTable[uKey]
      if (spec) {
        var outStr = _formatUtilityNumber(uNum * spec[0], spec[2]) + " " + spec[1]
        return { kind: "unit", icon: "󰓡", label: outStr, copyValue: outStr, detail: clean + " = " + outStr }
      }
    }
  }

  // 5. Percentages ("18% of 240", "18% of $240", "$240 - 15%", "240 + 18%")
  var pctOf = clean.match(/^([+-]?\d+(?:\.\d+)?)\s*%\s+of\s+([\$€£])?\s*(\d[\d,]*(?:\.\d+)?)$/i)
  if (pctOf) {
    var pct = parseFloat(pctOf[1])
    var sym = pctOf[2] || ""
    var base = parseFloat(pctOf[3].replace(/,/g, ""))
    if (isFinite(pct) && isFinite(base)) {
      var pRes = (pct / 100) * base
      var pFmt = sym ? (sym + pRes.toFixed(2)) : _formatUtilityNumber(pRes, 4)
      return { kind: "math", icon: "󰃬", label: "= " + pFmt, copyValue: pFmt, detail: clean + " = " + pFmt }
    }
  }
  var pctDelta = clean.match(/^([\$€£])?\s*(\d[\d,]*(?:\.\d+)?)\s*([+\-])\s*(\d+(?:\.\d+)?)\s*%$/)
  if (pctDelta) {
    var dSym = pctDelta[1] || ""
    var dBase = parseFloat(pctDelta[2].replace(/,/g, ""))
    var dSign = pctDelta[3] === "-" ? -1 : 1
    var dPct = parseFloat(pctDelta[4])
    if (isFinite(dBase) && isFinite(dPct)) {
      var dRes = dBase * (1 + dSign * (dPct / 100))
      var dFmt = dSym ? (dSym + dRes.toFixed(2)) : _formatUtilityNumber(dRes, 4)
      return { kind: "math", icon: "󰃬", label: "= " + dFmt, copyValue: dFmt, detail: clean + " = " + dFmt }
    }
  }

  // 6. Safe arithmetic expressions ("(1450 - 320) / 4", "12 * 8", "1,450 - 320")
  var mathVal = _safeEvalArithmetic(clean)
  if (mathVal !== null) {
    var mFmt = _formatUtilityNumber(mathVal, 4)
    return { kind: "math", icon: "󰃬", label: "= " + mFmt, copyValue: mFmt, detail: clean + " = " + mFmt }
  }

  return null
}

// Picks high-contrast foreground ink for a hex color (e.g. text over accent fills).
function inkOn(hexColor) {
  var s = String(hexColor || "").trim()
  var m = s.match(/^#([0-9a-fA-F]{6})/)
  if (!m) return "#101315"
  var hex = m[1]
  var r = parseInt(hex.slice(0, 2), 16) / 255
  var g = parseInt(hex.slice(2, 4), 16) / 255
  var b = parseInt(hex.slice(4, 6), 16) / 255
  var lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
  return lum > 0.52 ? "#101315" : "#f5f6fa"
}

// Strips inline markdown markers (**bold**, __bold__, `code`, [label](url)) cleanly
// so PlainText blocks never show raw asterisks while preserving readable prose.
function stripInlineMarkdown(text) {
  var s = String(text || "")
  s = s.replace(/\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)/g, function(_, label, url) {
    var cleanLabel = String(label || "").trim()
    var cleanUrl = String(url || "").trim()
    if (!cleanLabel || cleanLabel === cleanUrl) return cleanUrl
    return cleanLabel + " (" + cleanUrl + ")"
  })
  s = s.replace(/\*\*([^*\n]+)\*\*/g, "$1")
  s = s.replace(/__([^_\n]+)__/g, "$1")
  s = s.replace(/`([^`\n]+)`/g, "$1")
  return s
}

function _isTableSeparatorLine(line) {
  var s = String(line || "").trim()
  if (s.indexOf("|") === -1) return false
  return /^\|?\s*:?-{2,}:?\s*(?:\|\s*:?-{2,}:?\s*)+\|?$/.test(s)
}

function _parseTableAlignments(line) {
  var raw = String(line || "").trim().replace(/^\|/, "").replace(/\|$/, "")
  var parts = raw.split("|")
  var aligns = []
  for (var i = 0; i < parts.length; i++) {
    var tok = parts[i].trim()
    var left = tok.charAt(0) === ":"
    var right = tok.charAt(tok.length - 1) === ":"
    if (left && right) aligns.push("center")
    else if (right) aligns.push("right")
    else aligns.push("left")
  }
  return aligns
}

function _parseMarkdownTableRow(line) {
  var s = String(line || "").trim()
  if (s.indexOf("|") === -1) return null
  if (s.charAt(0) === "|") s = s.slice(1)
  if (s.length > 0 && s.charAt(s.length - 1) === "|" && s.charAt(s.length - 2) !== "\\") {
    s = s.slice(0, -1)
  }
  var cells = []
  var cur = ""
  for (var i = 0; i < s.length; i++) {
    if (s.charAt(i) === "\\" && i + 1 < s.length && s.charAt(i + 1) === "|") {
      cur += "|"
      i++
      continue
    }
    if (s.charAt(i) === "|") {
      cells.push(stripInlineMarkdown(cur).trim())
      cur = ""
      continue
    }
    cur += s.charAt(i)
  }
  cells.push(stripInlineMarkdown(cur).trim())
  return cells.length >= 2 ? cells : null
}

function _csvEscapeCell(val) {
  var s = String(val === undefined || val === null ? "" : val).replace(/\r?\n/g, " ")
  if (/[",\n\r]/.test(s)) {
    return '"' + s.replace(/"/g, '""') + '"'
  }
  return s
}

// Formats a parsed table into tab-separated values (TSV) that paste directly
// into Google Sheets, Excel, and LibreOffice Calc as real columns.
function tableToTsv(headers, rows) {
  var out = []
  function fmtRow(cells) {
    var cols = []
    for (var i = 0; i < cells.length; i++) {
      cols.push(String(cells[i] === undefined || cells[i] === null ? "" : cells[i]).replace(/[\t\r\n]+/g, " ").trim())
    }
    return cols.join("\t")
  }
  if (Array.isArray(headers) && headers.length > 0) out.push(fmtRow(headers))
  if (Array.isArray(rows)) {
    for (var r = 0; r < rows.length; r++) out.push(fmtRow(rows[r]))
  }
  return out.join("\n")
}

// Formats a parsed table into RFC 4180 CSV.
function tableToCsv(headers, rows) {
  var out = []
  function fmtRow(cells) {
    var cols = []
    for (var i = 0; i < cells.length; i++) cols.push(_csvEscapeCell(cells[i]))
    return cols.join(",")
  }
  if (Array.isArray(headers) && headers.length > 0) out.push(fmtRow(headers))
  if (Array.isArray(rows)) {
    for (var r = 0; r < rows.length; r++) out.push(fmtRow(rows[r]))
  }
  return out.join("\n")
}

// Extracts up to 3 unique, validated http:// or https:// links from an AI answer
// for 1-click Open Link smart actions (ignores links inside fenced code blocks).
function extractAnswerLinks(rawText) {
  var src = String(rawText || "").replace(/\r\n/g, "\n")
  if (!src.trim()) return []
  // Strip fenced code blocks so example curl/API snippets don't crowd link chips.
  var outsideCode = src.replace(/```[\s\S]*?```/g, " ")
  var links = []
  var seen = {}

  function pushUrl(rawUrl, customLabel) {
    if (links.length >= 3) return
    var cleaned = String(rawUrl || "").trim().replace(/[.,;:!?)\]]+$/, "")
    if (!isSafeHttpUrl(cleaned) || seen[cleaned]) return
    seen[cleaned] = true
    var hostMatch = cleaned.match(/^https?:\/\/(?:www\.)?([^\/?#]+)/i)
    var fallbackHost = hostMatch ? hostMatch[1] : cleaned.slice(0, 32)
    var lbl = String(customLabel || "").trim()
    if (!lbl || lbl.indexOf("http") === 0 || lbl.length > 28) lbl = fallbackHost
    links.push({ url: cleaned, label: lbl, host: fallbackHost })
  }

  var mdRe = /\[([^\]\n]{1,60})\]\((https?:\/\/[^\s)]+)\)/g
  var m
  while ((m = mdRe.exec(outsideCode)) !== null) {
    pushUrl(m[2], m[1])
  }

  var bareRe = /\bhttps?:\/\/[^\s<>"'`)\]]+/g
  var b
  while ((b = bareRe.exec(outsideCode)) !== null) {
    pushUrl(b[0], "")
  }

  return links
}

function isRunnableShellLang(lang) {
  var l = String(lang || "").trim().toLowerCase()
  return l === "bash" || l === "sh" || l === "zsh" || l === "shell" || l === "fish" || l === "console"
}

// Parses assistant output into PlainText-safe visual blocks (headings, bold
// subheadings, bullets with nesting depth, native tables with TSV/CSV, fenced
// code cards, and paragraphs) without ever using RichText/HTML. Handles
// partially streamed unclosed code fences gracefully.
function parseAnswerBlocks(rawText) {
  var src = String(rawText || "").replace(/\r\n/g, "\n")
  if (!src.trim()) return []

  var lines = src.split("\n")
  var blocks = []
  var inCode = false
  var codeLang = ""
  var codeLines = []
  var paraLines = []

  function flushPara() {
    if (paraLines.length === 0) return
    var joined = stripInlineMarkdown(paraLines.join("\n")).trim()
    if (joined) blocks.push({ kind: "paragraph", lang: "", text: joined })
    paraLines = []
  }

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    var fence = line.match(/^\s*```([A-Za-z0-9_+#.-]*)\s*$/)
    if (fence) {
      if (!inCode) {
        flushPara()
        inCode = true
        codeLang = (fence[1] || "").trim()
        codeLines = []
      } else {
        var codeText = codeLines.join("\n")
        blocks.push({
          kind: "code",
          lang: codeLang,
          text: codeText,
          runnable: isRunnableShellLang(codeLang) && codeText.trim().length > 0
        })
        inCode = false
        codeLang = ""
        codeLines = []
      }
      continue
    }

    if (inCode) {
      codeLines.push(line)
      continue
    }

    var trimmed = line.trim()
    if (!trimmed) {
      flushPara()
      continue
    }

    // Native GFM Markdown table detection (header row + separator row + 1+ body rows)
    if (i + 1 < lines.length && _isTableSeparatorLine(lines[i + 1])) {
      var headers = _parseMarkdownTableRow(line)
      if (headers && headers.length >= 2) {
        flushPara()
        var aligns = _parseTableAlignments(lines[i + 1])
        var colCount = headers.length
        while (aligns.length < colCount) aligns.push("left")
        var rawTableLines = [line, lines[i + 1]]
        var rows = []
        var j = i + 2
        while (j < lines.length) {
          var rowLine = lines[j]
          if (!rowLine.trim() || rowLine.indexOf("|") === -1) break
          var parsedRow = _parseMarkdownTableRow(rowLine)
          if (!parsedRow) break
          while (parsedRow.length < colCount) parsedRow.push("")
          if (parsedRow.length > colCount) parsedRow = parsedRow.slice(0, colCount)
          rows.push(parsedRow)
          rawTableLines.push(rowLine)
          j++
        }
        // Compute estimated character widths per column for aligned native rendering
        var colChars = []
        for (var c = 0; c < colCount; c++) {
          var maxLen = String(headers[c] || "").length
          for (var rr = 0; rr < rows.length; rr++) {
            var cellLen = String(rows[rr][c] || "").length
            if (cellLen > maxLen) maxLen = cellLen
          }
          colChars.push(Math.max(4, Math.min(34, maxLen)))
        }
        blocks.push({
          kind: "table",
          lang: "",
          text: rawTableLines.join("\n"),
          headers: headers,
          rows: rows,
          alignments: aligns.slice(0, colCount),
          colChars: colChars,
          tsv: tableToTsv(headers, rows),
          csv: tableToCsv(headers, rows)
        })
        i = j - 1
        continue
      }
    }

    var heading = trimmed.match(/^#{1,4}\s+(.+)$/)
    if (heading) {
      flushPara()
      blocks.push({ kind: "heading", lang: "", text: stripInlineMarkdown(heading[1]).trim() })
      continue
    }

    // Standalone **Bold line** (e.g. "**Drop these in order of preference:**")
    var boldLine = trimmed.match(/^\*\*([^*\n]+)\*\*$/)
    if (boldLine) {
      flushPara()
      blocks.push({ kind: "subheading", lang: "", text: boldLine[1].trim() })
      continue
    }

    var bullet = line.match(/^(\s*)(?:[-*•]|(\d+)\.)\s+(.+)$/)
    if (bullet) {
      flushPara()
      var leadSpaces = bullet[1] ? bullet[1].replace(/\t/g, "  ").length : 0
      blocks.push({
        kind: "bullet",
        lang: bullet[2] ? (bullet[2] + ".") : "•",
        indent: Math.min(3, Math.floor(leadSpaces / 2)),
        text: stripInlineMarkdown(bullet[3]).trim()
      })
      continue
    }

    paraLines.push(line)
  }

  if (inCode) {
    var partialCode = codeLines.join("\n")
    blocks.push({
      kind: "code",
      lang: codeLang,
      text: partialCode,
      runnable: isRunnableShellLang(codeLang) && partialCode.trim().length > 0
    })
  } else {
    flushPara()
  }

  return blocks
}

// ============================================================ PRE-SEND SECRET DETECTION & REDACTION

function _luhnValid(digits) {
  if (!/^[0-9]{15,16}$/.test(digits)) return false
  // Require major payment network prefixes (Visa 4, MC 51-55 / 2221-2720, Amex 34/37, Discover 6011)
  if (!/^(?:4[0-9]{15}|5[1-5][0-9]{14}|2(?:22[1-9]|2[3-9][0-9]|[3-6][0-9]{2}|7[01][0-9]|720)[0-9]{12}|3[47][0-9]{13}|6011[0-9]{12})$/.test(digits)) {
    return false
  }
  var sum = 0
  var alt = false
  for (var i = digits.length - 1; i >= 0; i--) {
    var d = digits.charCodeAt(i) - 48
    if (alt) {
      d *= 2
      if (d > 9) d -= 9
    }
    sum += d
    alt = !alt
  }
  return (sum % 10) === 0
}

function _isSecretPlaceholder(val) {
  var s = String(val || "").trim().replace(/^["'`(<[]+|["'`)>\],;]+$/g, "")
  if (s.length < 6) return true
  var low = s.toLowerCase()
  if (/^(?:true|false|null|none|undefined|empty|changeme|example|placeholder|redacted|secret|password|token|apikey|api_key|dummy|sample|test|localhost)$/.test(low)) {
    return true
  }
  if (/^(?:your[_-]|my[_-]|insert[_-]|paste[_-]|replace[_-]|<|\[|\$\{|\{\{)/.test(low)) return true
  if (/^[xX*•\.#_-]+$/.test(s)) return true
  return false
}

var _ENV_SECRET_KEY_RE = /^(?:[A-Z0-9_]*_)?(?:API_?KEY|SECRET(?:_?KEY)?|ACCESS_?TOKEN|AUTH_?TOKEN|PRIVATE_?KEY|PASSWORD|PASSWD|CLIENT_?SECRET|DB_?PASS(?:WORD)?|SIGNING_?SECRET|BEARER_?TOKEN)$/i
var _PEM_BEGIN_RE = /[-]*BEGIN\s+(?:RSA|OPENSSH|EC|DSA|PGP|ENCRYPTED)?\s*PRIVATE\s+KEY[-]*/i
var _PEM_END_RE = /[-]*END\s+(?:RSA|OPENSSH|EC|DSA|PGP|ENCRYPTED)?\s*PRIVATE\s+KEY[-]*/i

function _isPemBodyLine(text) {
  var t = String(text || "").trim()
  if (!t) return false
  if (/^(?:Proc-Type|DEK-Info|Comment|Version)\s*:/i.test(t)) return true
  // Real PEM base64 body lines are single continuous tokens (at most 2 parts
  // if OCR inserted a stray gap), never multi-word prose or spaced card digits.
  var tokens = t.split(/\s+/)
  if (tokens.length > 2) return false
  var compact = tokens.join("")
  if (compact.length < 8) return false
  if (!/[A-Za-z]/.test(compact)) return false
  if (compact.length < 16 && compact.indexOf("=") === -1) return false
  return /^[A-Za-z0-9+/=]+$/.test(compact)
}

function _unionWordRect(wordList, pad) {
  var p = typeof pad === "number" ? pad : 4
  var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
  for (var i = 0; i < wordList.length; i++) {
    var w = wordList[i]
    if (!w || !(w.w > 0) || !(w.h > 0)) continue
    if (w.x < minX) minX = w.x
    if (w.y < minY) minY = w.y
    if (w.x + w.w > maxX) maxX = w.x + w.w
    if (w.y + w.h > maxY) maxY = w.y + w.h
  }
  if (!isFinite(minX)) return null
  return {
    x: Math.max(0, Math.round(minX - p)),
    y: Math.max(0, Math.round(minY - p)),
    w: Math.round((maxX - minX) + p * 2),
    h: Math.round((maxY - minY) + p * 2)
  }
}

function _wordIntersectsAnyRect(w, rects) {
  if (!Array.isArray(rects) || rects.length === 0) return true
  var cx = w.x + w.w / 2
  var cy = w.y + w.h / 2
  for (var i = 0; i < rects.length; i++) {
    var r = rects[i]
    if (!r) continue
    if (cx >= r.x && cx <= r.x + r.w && cy >= r.y && cy <= r.y + r.h) return true
  }
  return false
}

function _scanLineForSecrets(text) {
  var hits = []
  var src = String(text || "")
  if (!src) return hits

  // 1. Known provider API keys, tokens, and JWTs (anywhere on the line, even inside quotes or KEY=val)
  var tokenRules = [
    { category: "API Key", re: /(?:^|[^A-Za-z0-9_-])(sk-(?:proj-|ant-|live-|test-)?[A-Za-z0-9_-]{14,})/g },
    { category: "API Key", re: /(?:^|[^A-Za-z0-9_-])((?:sk|rk)_(?:live|test)_[A-Za-z0-9]{14,})/g },
    { category: "API Key", re: /(?:^|[^A-Za-z0-9_-])(AIza[0-9A-Za-z_-]{26,})/g },
    { category: "GitHub Token", re: /(?:^|[^A-Za-z0-9_-])((?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})/g },
    { category: "AWS Key", re: /(?:^|[^A-Za-z0-9_-])(AKIA[0-9A-Z]{16})(?![A-Za-z0-9])/g },
    { category: "Slack Token", re: /(?:^|[^A-Za-z0-9_-])(xox[baprs]-[0-9A-Za-z-]{10,})/g },
    { category: "Access Token", re: /(?:^|[^A-Za-z0-9_-])((?:hf|npm)_[A-Za-z0-9]{20,}|pypi-[A-Za-z0-9_-]{20,})/g },
    { category: "JWT Token", re: /(?:^|[^A-Za-z0-9_-])(eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})/g },
    { category: "Bearer Token", re: /\bBearer\s+([A-Za-z0-9._~+/-]{16,}=*)/gi }
  ]
  for (var ti = 0; ti < tokenRules.length; ti++) {
    var rule = tokenRules[ti]
    rule.re.lastIndex = 0
    var tm
    while ((tm = rule.re.exec(src)) !== null) {
      var val = tm[1]
      if (!val || _isSecretPlaceholder(val)) continue
      var start = tm.index + tm[0].indexOf(val)
      hits.push({ category: rule.category, value: val, start: start, end: start + val.length })
    }
  }

  // 2. .env / config assignments (works inside quotes, shell commands, JSON, YAML, etc.)
  var envRe = /(?:^|[\s"'`(\[{,;])([A-Za-z_][A-Za-z0-9_]{2,48})\s*[:=]\s*["'`]?([^\s"'`)\]},;]{6,})/g
  var em
  while ((em = envRe.exec(src)) !== null) {
    var k = em[1]
    var v = em[2]
    if (!_ENV_SECRET_KEY_RE.test(k) || _isSecretPlaceholder(v)) continue
    var vStart = em.index + em[0].lastIndexOf(v)
    hits.push({ category: ".env Secret", value: v, start: vStart, end: vStart + v.length })
  }

  // 3. Private key headers
  var pkRe = /[-]*BEGIN\s+(?:RSA|OPENSSH|EC|DSA|PGP|ENCRYPTED)?\s*PRIVATE\s+KEY[-]*/gi
  var pm
  while ((pm = pkRe.exec(src)) !== null) {
    hits.push({ category: "Private Key", value: pm[0], start: pm.index, end: pm.index + pm[0].length })
  }

  // 4. Luhn-validated payment cards (15-16 digits, optional spaces/hyphens)
  var cardRe = /\b(?:[0-9]{4}[\s-]?){3}[0-9]{3,4}\b/g
  var cm
  while ((cm = cardRe.exec(src)) !== null) {
    var digits = cm[0].replace(/[\s-]/g, "")
    if (_luhnValid(digits)) {
      hits.push({ category: "Payment Card", value: cm[0], start: cm.index, end: cm.index + cm[0].length })
    }
  }

  return hits
}

function _buildOcrLineWithSpans(lineWords) {
  var sorted = lineWords.slice().sort(function(a, b) { return a.x - b.x })
  var text = ""
  var spans = []
  for (var i = 0; i < sorted.length; i++) {
    var w = sorted[i]
    var t = String(w.text || "").trim()
    if (!t) continue
    if (spans.length > 0) {
      var prev = spans[spans.length - 1]
      var gap = w.x - (prev.word.x + prev.word.w)
      var prevCharW = prev.word.w / Math.max(1, prev.text.length)
      var currCharW = w.w / Math.max(1, t.length)
      var charW = Math.max(3, Math.min(prevCharW, currCharW))
      // Tesseract often splits long hyphenated/key=val tokens at '-', '_', or '=' with a tiny gap.
      var tightContinuation = gap <= charW * 1.1 && (/[=_-]$/.test(prev.text) || /^[=_-]/.test(t))
      if (!tightContinuation) {
        text += " "
      }
    }
    var start = text.length
    text += t
    spans.push({ word: w, text: t, start: start, end: text.length })
  }
  return { text: text, spans: spans }
}

// Scans active OCR words (scoped to selectionRects when present) and selectedText
// for high-confidence credentials/secrets. Returns logical overlay bounding boxes
// and raw matched tokens for outbound image blackout & text scrubbing.
function detectSecrets(words, selectionRects, selectedText) {
  var empty = { count: 0, types: [], logicalRects: [], matches: [] }
  var rects = []
  var matches = []
  var typeSet = {}
  var matchSet = {}
  var textOnlyHits = 0

  function addMatchToken(value) {
    var cleanVal = String(value || "").trim()
    if (cleanVal && !matchSet[cleanVal]) {
      matchSet[cleanVal] = true
      matches.push(cleanVal)
      return true
    }
    return false
  }

  function record(category, value, box, extraTokens) {
    if (category) typeSet[category] = true
    var isNewToken = addMatchToken(value)
    if (Array.isArray(extraTokens)) {
      for (var et = 0; et < extraTokens.length; et++) addMatchToken(extraTokens[et])
    }
    if (box && box.w > 0 && box.h > 0) {
      // Merge overlapping boxes covering the same secret span (e.g. API Key + .env Secret)
      for (var i = 0; i < rects.length; i++) {
        var r = rects[i]
        var ox = Math.max(0, Math.min(r.x + r.w, box.x + box.w) - Math.max(r.x, box.x))
        var oy = Math.max(0, Math.min(r.y + r.h, box.y + box.h) - Math.max(r.y, box.y))
        if (ox * oy > 0.5 * Math.min(r.w * r.h, box.w * box.h)) {
          var nx = Math.min(r.x, box.x)
          var ny = Math.min(r.y, box.y)
          var nx2 = Math.max(r.x + r.w, box.x + box.w)
          var ny2 = Math.max(r.y + r.h, box.y + box.h)
          r.x = nx; r.y = ny; r.w = nx2 - nx; r.h = ny2 - ny
          return
        }
      }
      rects.push({ x: box.x, y: box.y, w: box.w, h: box.h, category: category })
    } else if (isNewToken) {
      textOnlyHits++
    }
  }

  // 1. Scan scoped OCR words grouped by visual line with full span-to-box mapping
  if (Array.isArray(words) && words.length > 0) {
    var scoped = []
    for (var i = 0; i < words.length; i++) {
      var w = words[i]
      if (!w || !w.text) continue
      if (_wordIntersectsAnyRect(w, selectionRects)) scoped.push(w)
    }

    var lines = []
    var lineMap = {}
    for (var j = 0; j < scoped.length; j++) {
      var wd = scoped[j]
      // Prefer mapWordsToOverlay's lineKey, then raw Tesseract block/par/line,
      // and only fall back to y-bucketing if neither is available.
      var key = wd.lineKey
        ? String(wd.lineKey)
        : ((wd.block !== undefined && wd.line !== undefined)
            ? (wd.block + ":" + wd.par + ":" + wd.line)
            : ("y" + Math.round((wd.y + wd.h / 2) / Math.max(8, wd.h || 12))))
      if (!lineMap[key]) {
        lineMap[key] = []
        lines.push(lineMap[key])
      }
      lineMap[key].push(wd)
    }

    // Build and sort lines top-to-bottom so multi-line PEM private keys can be
    // tracked from BEGIN header through base64 body lines to END footer.
    var builtLines = []
    for (var li = 0; li < lines.length; li++) {
      var built = _buildOcrLineWithSpans(lines[li])
      if (!built.text) continue
      var box = _unionWordRect(lines[li], 0)
      if (!box) continue
      builtLines.push({
        text: built.text,
        spans: built.spans,
        words: lines[li],
        x: box.x,
        x2: box.x + box.w,
        y: box.y,
        y2: box.y + box.h,
        h: Math.max(8, box.h)
      })
    }
    builtLines.sort(function(a, b) {
      if (a.y !== b.y) return a.y - b.y
      return a.x - b.x
    })

    var pemActive = null
    function flushPem() {
      if (!pemActive) return
      record("Private Key", pemActive.header, _unionWordRect(pemActive.words, 4), pemActive.tokens)
      pemActive = null
    }

    for (var bi = 0; bi < builtLines.length; bi++) {
      var bl = builtLines[bi]

      if (pemActive) {
        var vGap = bl.y - pemActive.lastY2
        var horizClose = !(bl.x > pemActive.x2 + 120 || bl.x2 < pemActive.x - 120)
        if (vGap >= -pemActive.lineH && vGap <= Math.max(48, pemActive.lineH * 3.5) && horizClose) {
          if (_PEM_END_RE.test(bl.text)) {
            for (var ew = 0; ew < bl.words.length; ew++) pemActive.words.push(bl.words[ew])
            pemActive.tokens.push(bl.text)
            flushPem()
            continue
          }
          if (_isPemBodyLine(bl.text)) {
            for (var bw = 0; bw < bl.words.length; bw++) pemActive.words.push(bl.words[bw])
            pemActive.tokens.push(bl.text)
            pemActive.lastY2 = Math.max(pemActive.lastY2, bl.y2)
            pemActive.x = Math.min(pemActive.x, bl.x)
            pemActive.x2 = Math.max(pemActive.x2, bl.x2)
            continue
          }
        }
        flushPem()
      }

      var pemBeginMatch = bl.text.match(_PEM_BEGIN_RE)
      if (pemBeginMatch) {
        pemActive = {
          header: pemBeginMatch[0],
          words: bl.words.slice(),
          tokens: [bl.text],
          x: bl.x,
          x2: bl.x2,
          lastY2: bl.y2,
          lineH: bl.h
        }
        continue
      }

      var lineHits = _scanLineForSecrets(bl.text)
      for (var hi = 0; hi < lineHits.length; hi++) {
        var hit = lineHits[hi]
        var coveredWords = []
        for (var si = 0; si < bl.spans.length; si++) {
          var sp = bl.spans[si]
          if (sp.end > hit.start && sp.start < hit.end) {
            coveredWords.push(sp.word)
          }
        }
        record(hit.category, hit.value, _unionWordRect(coveredWords, 4))
      }
    }
    flushPem()
  }

  // 2. Also scan explicit selectedText line-by-line (with multi-line PEM block support)
  var sel = String(selectedText || "").trim()
  if (sel) {
    var selLines = sel.split(/\r?\n/)
    var inSelPem = false
    var selPemTokens = []
    var selPemHeader = ""
    function flushSelPem() {
      if (!inSelPem) return
      record("Private Key", selPemHeader, null, selPemTokens)
      inSelPem = false
      selPemTokens = []
      selPemHeader = ""
    }
    for (var sl = 0; sl < selLines.length; sl++) {
      var slText = selLines[sl]
      if (inSelPem) {
        if (_PEM_END_RE.test(slText)) {
          selPemTokens.push(slText.trim())
          flushSelPem()
          continue
        }
        if (_isPemBodyLine(slText)) {
          selPemTokens.push(slText.trim())
          continue
        }
        flushSelPem()
      }
      var selPemM = slText.match(_PEM_BEGIN_RE)
      if (selPemM) {
        inSelPem = true
        selPemHeader = selPemM[0]
        selPemTokens = [slText.trim()]
        continue
      }
      var selHits = _scanLineForSecrets(slText)
      for (var sh = 0; sh < selHits.length; sh++) {
        record(selHits[sh].category, selHits[sh].value, null)
      }
    }
    flushSelPem()
  }

  var types = Object.keys(typeSet)
  var count = rects.length + textOnlyHits
  if (count === 0) return empty
  return {
    count: count,
    types: types,
    logicalRects: rects,
    matches: matches
  }
}

// Replaces any matched secret tokens inside outbound text with [REDACTED].
function redactText(text, findings) {
  var out = String(text || "")
  if (!out || !findings || !Array.isArray(findings.matches) || findings.matches.length === 0) {
    return out
  }
  var sorted = findings.matches.slice().sort(function(a, b) { return b.length - a.length })
  for (var i = 0; i < sorted.length; i++) {
    var m = String(sorted[i] || "")
    if (m.length < 4) continue
    out = out.split(m).join("[REDACTED]")
  }
  return out
}

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "PixelFieldModel.js" as Model

Item {
  id: root

  property bool active: true
  property bool showWordmark: true
  property var quietRects: []
  property real wordmarkBottomY: Math.round(height * 0.42)

  // Exposed wordmark dimensions (matching omarchy.org: 88% width, max 896px).
  readonly property real computedWordmarkWidth: Math.max(
    1,
    Math.min(Model.WORDMARK_WIDTH_RATIO * (width - Model.WORDMARK_WIDTH_MARGIN), Model.WORDMARK_MAX_WIDTH)
  )
  readonly property real computedCellSize: Math.max(4, computedWordmarkWidth / Model.WORDMARK_WIDTH)
  readonly property real computedWordmarkHeight: computedCellSize * Model.WORDMARK_HEIGHT

  readonly property string stateHome: Quickshell.env("HOME") + "/.local/state"
  property string themeName: ""
  property var palette: Model.resolvePalette(
    themeName,
    Commons.Color.background,
    Commons.Color.accent,
    Commons.Color.foreground,
    Commons.Color.lock.borderError
  )

  readonly property var valueNoise: Model.buildValueNoise(Model.VALUE_SEED)
  readonly property var hashNoise: Model.buildHashNoise(Model.HASH_SEED)
  readonly property var sinLut: Model.buildSinLut()
  readonly property var rippleBitmap: Model.buildRippleBitmap()
  readonly property var wordmarkMask: Model.buildWordmarkMask()
  readonly property var wordmarkPixels: Model.buildWordmarkPixels(hashNoise)

  // Grid geometry and precomputed per-cell buffers (allocated only on resize).
  property real cellSize: 10
  property real wordmarkX: 0
  property real wordmarkY: 0
  property real wordmarkW: 896
  property real wordmarkH: 210
  property int startCol: 0
  property int startRow: 0
  property int gridCols: 1
  property int gridRows: 1

  property var cellFade: null
  property var cellThreshold: null
  property var cellSparklePhase: null
  property var cellWmMask: null
  property var cellIntroDelay: null
  property var cellCx: null
  property var cellCy: null
  property var cellU1: null
  property var cellU2: null
  property var cellV1: null
  property var cellV2: null
  property var rowPaletteRow: null

  // Interactive pointer, dual wandering orbs, and fixed-size ripple pool.
  property real pointerX: -10000
  property real pointerY: -10000
  property real pointerTargetStrength: 0
  property real pointerStrength: 0

  property real orbX: -10000
  property real orbY: -10000
  property real orbStrength: 0
  property var orbCharging: null
  property double orbNextSpawnMs: Infinity

  property real orb2X: -10000
  property real orb2Y: -10000
  property real orb2Strength: 0

  property var activeHoldRipple: null
  property var ripples: []

  // Wordmark etch animation state (inspired by omarchy.org's etch effects).
  property int etchModeIndex: 0
  property string etchMode: "laseretch"
  property double etchStartMs: 0
  property double lastAutoEtchMs: 0

  // Preallocated scratch structures for zero-GC paint loop.
  readonly property var lightX: new Float32Array(3)
  readonly property var lightY: new Float32Array(3)
  readonly property var lightStrength: new Float32Array(3)
  readonly property var lightReach: new Float32Array(3)
  readonly property var lightReachSq: new Float32Array(3)

  readonly property var rplX: new Float32Array(8)
  readonly property var rplY: new Float32Array(8)
  readonly property var rplCellPx: new Float32Array(8)
  readonly property var rplAmp: new Float32Array(8)
  readonly property var rplError: new Uint8Array(8)

  property double startTimeMs: Date.now()
  property double lastPaintMs: 0
  property double renderElapsedMs: 0
  property bool hasPaintedOnce: false

  clip: true

  Rectangle {
    anchors.fill: parent
    color: root.palette.bgCss
  }

  FileView {
    path: root.stateHome + "/omarchy/current/theme.name"
    watchChanges: true
    printErrors: false
    onLoaded: root.themeName = String(text() || "").trim()
    onFileChanged: reload()
    onLoadFailed: root.themeName = ""
  }

  function triggerEtch() {
    var modes = Model.ETCH_MODES
    etchModeIndex = (etchModeIndex + 1) % modes.length
    etchMode = modes[etchModeIndex]
    var now = Date.now()
    etchStartMs = now
    lastAutoEtchMs = now
  }

  function hitTestWordmark(px, py) {
    return showWordmark
      && px >= wordmarkX && px < wordmarkX + wordmarkW
      && py >= wordmarkY && py < wordmarkY + wordmarkH
  }

  function requestRender(elapsedMs) {
    renderElapsedMs = elapsedMs
    if (fieldCanvas.available && root.cellFade && root.gridCols > 0 && root.gridRows > 0) {
      fieldCanvas.requestPaint()
    }
    if (root.showWordmark && wordmarkCanvas.available && root.wordmarkW > 1 && root.wordmarkH > 1) {
      wordmarkCanvas.requestPaint()
    }
  }

  function refreshPalette() {
    root.palette = Model.resolvePalette(
      root.themeName,
      Commons.Color.background,
      Commons.Color.accent,
      Commons.Color.foreground,
      Commons.Color.lock.borderError
    )
    if (hasPaintedOnce) requestRender(Style.reduceMotion ? 0 : (Date.now() - startTimeMs))
  }

  onThemeNameChanged: refreshPalette()
  Connections {
    target: Commons.Color
    function onBackgroundChanged() { root.refreshPalette() }
    function onAccentChanged() { root.refreshPalette() }
    function onForegroundChanged() { root.refreshPalette() }
    function onLockChanged() { root.refreshPalette() }
  }

  function pointerQuietStrength(px, py) {
    var rects = root.quietRects || []
    if (rects.length === 0) return 1
    var minDist = Infinity
    for (var i = 0; i < rects.length; i++) {
      var r = rects[i]
      if (!r || r.w <= 0 || r.h <= 0) continue
      var dx = Math.max(r.x - px, 0, px - (r.x + r.w))
      var dy = Math.max(r.y - py, 0, py - (r.y + r.h))
      var d = Math.sqrt(dx * dx + dy * dy)
      if (d < minDist) minDist = d
    }
    var radius = Model.QUIET_RADIUS
    return minDist >= radius ? 1 : Math.pow(minDist / radius, Model.QUIET_POWER)
  }

  function rebuildGrid() {
    if (width < 2 || height < 2) return

    var wmWidth = root.computedWordmarkWidth
    var L = root.computedCellSize
    var wmHeight = L * Model.WORDMARK_HEIGHT
    var fx = (width - wmWidth) / 2
    var fy = root.showWordmark
      ? Math.max(24, root.wordmarkBottomY - wmHeight)
      : (height - wmHeight) / 2

    var z = -Math.ceil(fx / L) - 1
    var b = -Math.ceil(fy / L) - 1
    var cols = Math.max(1, Math.ceil((width - fx) / L) - z + 1)
    var rows = Math.max(1, Math.ceil((height - fy) / L) - b + 1)
    var total = cols * rows

    root.cellSize = L
    root.wordmarkX = fx
    root.wordmarkY = fy
    root.wordmarkW = wmWidth
    root.wordmarkH = wmHeight
    root.startCol = z
    root.startRow = b
    root.gridCols = cols
    root.gridRows = rows

    var fade = new Float32Array(total)
    var thresh = new Float32Array(total)
    var sparklePhase = new Uint8Array(total)
    var wmCellMask = new Uint8Array(total)
    var introDelay = new Float32Array(total)
    var cxArr = new Float32Array(cols)
    var cyArr = new Float32Array(rows)
    var u1Arr = new Float32Array(cols)
    var u2Arr = new Float32Array(cols)
    var v1Arr = new Float32Array(rows)
    var v2Arr = new Float32Array(rows)

    var invScale = 1 / Model.NOISE_SCALE
    for (var ci = 0; ci < cols; ci++) {
      var gc = z + ci
      cxArr[ci] = fx + (gc + 0.5) * L
      var u = gc * invScale
      u1Arr[ci] = u
      u2Arr[ci] = u * 0.55
    }
    for (var ri = 0; ri < rows; ri++) {
      var gr = b + ri
      cyArr[ri] = fy + (gr + 0.5) * L
      var v = gr * invScale
      v1Arr[ri] = v
      v2Arr[ri] = v * 0.55
    }

    var bayer = Model.BAYER_8X8
    var hNoise = root.hashNoise
    var wmMask = root.wordmarkMask
    var showWm = root.showWordmark
    var rects = root.quietRects || []
    var quietR = Model.QUIET_RADIUS
    var halfW = width * 0.5
    var halfH = height * 0.5
    var maxDiag = Math.sqrt(halfW * halfW + halfH * halfH) || 1

    for (var rowIdx = 0; rowIdx < rows; rowIdx++) {
      var gridR = b + rowIdx
      var cy = cyArr[rowIdx]
      var ny = (cy / height) * 2 - 1
      var bayerRow = (gridR & 7) << 3
      var hashRow = (gridR & 63) << 6
      var isWmRow = showWm && gridR >= 0 && gridR < Model.WORDMARK_HEIGHT

      for (var colIdx = 0; colIdx < cols; colIdx++) {
        var gridC = z + colIdx
        var idx = rowIdx * cols + colIdx
        var cx = cxArr[colIdx]
        var nx = (cx / width) * 2 - 1

        var radial = Math.sqrt(nx * nx + ny * ny * 0.82)
        var vig = Math.min(1, Math.max(0, (radial - 0.42) / 0.85))
        var vigSq = vig * vig

        var quiet = 1
        if (rects.length > 0) {
          var minDist = Infinity
          for (var qri = 0; qri < rects.length; qri++) {
            var q = rects[qri]
            if (!q || q.w <= 0 || q.h <= 0) continue
            var dx = Math.max(q.x - cx, 0, cx - (q.x + q.w))
            var dy = Math.max(q.y - cy, 0, cy - (q.y + q.h))
            var dist = Math.sqrt(dx * dx + dy * dy)
            if (dist < minDist) minDist = dist
          }
          if (minDist < quietR) quiet = Math.pow(minDist / quietR, Model.QUIET_POWER)
        }
        fade[idx] = vigSq * quiet

        var hIdx = hashRow + (gridC & 63)
        thresh[idx] = 0.78 * ((bayer[bayerRow + (gridC & 7)] + 0.5) / 64) + 0.22 * hNoise[hIdx]
        sparklePhase[idx] = Math.floor(hNoise[(gridR * 37 + gridC * 11) & 4095] * Model.SIN_LUT_SIZE) & (Model.SIN_LUT_SIZE - 1)

        if (isWmRow && gridC >= 0 && gridC < Model.WORDMARK_WIDTH && wmMask[gridR * Model.WORDMARK_WIDTH + gridC] === 1) {
          wmCellMask[idx] = 1
          introDelay[idx] = 0
        } else {
          wmCellMask[idx] = 0
          var cdx = cx - halfW
          var cdy = cy - halfH
          var distNorm = Math.sqrt(cdx * cdx + cdy * cdy) / maxDiag
          introDelay[idx] = distNorm * 0.6 + hNoise[hIdx] * 0.35
        }
      }
    }

    root.cellFade = fade
    root.cellThreshold = thresh
    root.cellSparklePhase = sparklePhase
    root.cellWmMask = wmCellMask
    root.cellIntroDelay = introDelay
    root.cellCx = cxArr
    root.cellCy = cyArr
    root.cellU1 = u1Arr
    root.cellU2 = u2Arr
    root.cellV1 = v1Arr
    root.cellV2 = v2Arr
    root.rowPaletteRow = new Uint8Array(cols)

    if (root.active) {
      requestRender(Style.reduceMotion ? 0 : (Date.now() - startTimeMs))
    }
  }

  onWidthChanged: rebuildGrid()
  onHeightChanged: rebuildGrid()
  onQuietRectsChanged: rebuildGrid()
  onWordmarkBottomYChanged: rebuildGrid()
  onShowWordmarkChanged: rebuildGrid()
  onActiveChanged: {
    if (active) {
      var now = Date.now()
      startTimeMs = now
      etchStartMs = now
      lastAutoEtchMs = now
      etchMode = Model.ETCH_MODES[etchModeIndex]
      lastPaintMs = 0
      orbNextSpawnMs = Infinity
      orbCharging = null
      ripples = []
      activeHoldRipple = null
      if (!cellFade) rebuildGrid()
      else requestRender(0)
    }
  }

  function pointerMoved(px, py) {
    pointerX = px
    pointerY = py
    pointerTargetStrength = pointerQuietStrength(px, py)
    if (Style.reduceMotion && active) requestRender(0)
  }

  function pointerPressed(px, py) {
    pointerX = px
    pointerY = py
    if (hitTestWordmark(px, py)) {
      if (!Style.reduceMotion) triggerEtch()
      return
    }
    if (Style.reduceMotion) return
    pointerTargetStrength = 0
    activeHoldRipple = { x: px, y: py, startMs: Date.now() }
  }

  function pointerReleased(px, py) {
    if (!activeHoldRipple) return
    var nowMs = Date.now()
    var charge = Math.min((nowMs - activeHoldRipple.startMs) / 1000 / Model.RIPPLE_CHARGE_DURATION, 1)
    spawnRipple(activeHoldRipple.x, activeHoldRipple.y, charge, nowMs, false)
    activeHoldRipple = null
    pointerTargetStrength = pointerQuietStrength(px, py)
  }

  function pointerExited() {
    pointerTargetStrength = 0
    activeHoldRipple = null
  }

  function pulsePrompt(px, py, isError) {
    if (!active || Style.reduceMotion) return
    var nowMs = Date.now()
    spawnRipple(px, py, isError ? 0.95 : 0.15, nowMs, !!isError)
  }

  function spawnRipple(x, y, charge, nowMs, isError) {
    var fromSize = Model.RIPPLE_FROM_BASE + Model.RIPPLE_FROM_CHARGE * charge
    var next = ripples.slice(-5)
    next.push({
      x: x,
      y: y,
      bornMs: nowMs,
      from: fromSize,
      to: (fromSize + (isError ? 3.5 : 1.0) + 3.2 * charge) * (0.92 + Math.random() * 0.16),
      life: (isError ? 0.85 : (0.55 + 0.55 * charge)) * (0.92 + Math.random() * 0.16),
      err: !!isError
    })
    ripples = next
  }

  // Updates shared lights + active ripples once per tick before Canvas paints.
  function updateSimulation(nowMs) {
    var reduce = Style.reduceMotion
    var tSec = reduce ? 0 : root.renderElapsedMs / 1000
    var L = root.cellSize

    if (!reduce && (nowMs - root.lastAutoEtchMs) >= 16000) {
      root.triggerEtch()
    }

    var orbTarget = 0
    var orb2Target = 0
    if (!reduce) {
      var rx1 = 0.44 * (1 + 0.1 * Math.sin(tSec * 0.11))
      var ry1 = 0.38 * (1 + 0.1 * Math.sin(tSec * 0.09 + 2))
      root.orbX = root.width * (0.5 + rx1 * Math.sin(tSec * 0.65))
      root.orbY = root.height * (0.48 + ry1 * Math.sin(tSec * 0.39 + 1.1))
      orbTarget = root.pointerQuietStrength(root.orbX, root.orbY) * Model.ORB_BASE_STRENGTH

      var rx2 = 0.42 * (1 + 0.08 * Math.cos(tSec * 0.13))
      var ry2 = 0.36 * (1 + 0.08 * Math.sin(tSec * 0.07 + 0.6))
      root.orb2X = root.width * (0.5 - rx2 * Math.sin(tSec * 0.47 + 2.4))
      root.orb2Y = root.height * (0.52 - ry2 * Math.cos(tSec * 0.31 + 0.7))
      orb2Target = root.pointerQuietStrength(root.orb2X, root.orb2Y) * Model.ORB_SECOND_STRENGTH

      if (root.orbNextSpawnMs === Infinity) {
        root.orbNextSpawnMs = nowMs + Model.randInRange(Model.ORB_WAIT_MIN, Model.ORB_WAIT_MAX) * 1000
      }
      if (!root.orbCharging && nowMs >= root.orbNextSpawnMs) {
        root.orbCharging = {
          x: root.orbX,
          y: root.orbY,
          startMs: nowMs,
          charge: Model.randInRange(Model.ORB_CHARGE_MIN, Model.ORB_CHARGE_MAX)
        }
      }
      if (root.orbCharging) {
        root.orbCharging.x = root.orbX
        root.orbCharging.y = root.orbY
        orbTarget *= Model.ORB_RIPPLE_STRENGTH
        var chargeProg = Math.min((nowMs - root.orbCharging.startMs) / 1000 / Model.RIPPLE_CHARGE_DURATION, 1)
        if (chargeProg >= root.orbCharging.charge) {
          root.spawnRipple(root.orbCharging.x, root.orbCharging.y, root.orbCharging.charge, nowMs, false)
          root.orbCharging = null
          root.orbNextSpawnMs = nowMs + Model.randInRange(Model.ORB_COOLDOWN_MIN, Model.ORB_COOLDOWN_MAX) * 1000
        }
      }
    }

    root.orbStrength += (orbTarget - root.orbStrength) * 0.08
    root.orb2Strength += (orb2Target - root.orb2Strength) * 0.06
    root.pointerStrength += (root.pointerTargetStrength - root.pointerStrength) * 0.3

    var lightCount = 0
    var lx = root.lightX
    var ly = root.lightY
    var ls = root.lightStrength
    var lr = root.lightReach
    var lrs = root.lightReachSq

    if (root.pointerStrength > 0.01) {
      var pReach = Model.ORB_REACH_CELLS * L * (0.45 + 0.55 * root.pointerStrength)
      lx[lightCount] = root.pointerX
      ly[lightCount] = root.pointerY
      ls[lightCount] = root.pointerStrength
      lr[lightCount] = pReach
      lrs[lightCount] = pReach * pReach
      lightCount++
    }
    if (root.orbStrength > 0.01) {
      var o1Reach = Model.ORB_REACH_CELLS * L * (0.45 + 0.55 * root.orbStrength)
      lx[lightCount] = root.orbX
      ly[lightCount] = root.orbY
      ls[lightCount] = root.orbStrength
      lr[lightCount] = o1Reach
      lrs[lightCount] = o1Reach * o1Reach
      lightCount++
    }
    if (root.orb2Strength > 0.01) {
      var o2Reach = Model.ORB_REACH_CELLS * L * (0.45 + 0.55 * root.orb2Strength)
      lx[lightCount] = root.orb2X
      ly[lightCount] = root.orb2Y
      ls[lightCount] = root.orb2Strength
      lr[lightCount] = o2Reach
      lrs[lightCount] = o2Reach * o2Reach
      lightCount++
    }

    var rCount = 0
    var rX = root.rplX
    var rY = root.rplY
    var rPx = root.rplCellPx
    var rAmp = root.rplAmp
    var rErr = root.rplError

    if (root.ripples.length > 0) {
      var anyExpired = false
      for (var ri = 0; ri < root.ripples.length; ri++) {
        var rp = root.ripples[ri]
        var ageSec = (nowMs - rp.bornMs) / 1000
        if (ageSec < rp.life) {
          if (rCount < 8) {
            var p = ageSec / rp.life
            var ease = 1 - Math.pow(1 - p, 3)
            rX[rCount] = rp.x
            rY[rCount] = rp.y
            rPx[rCount] = L * (rp.from + (rp.to - rp.from) * ease)
            rAmp[rCount] = Math.pow(1 - p, 1.7)
            rErr[rCount] = rp.err ? 1 : 0
            rCount++
          }
        } else {
          anyExpired = true
        }
      }
      if (anyExpired) {
        var kept = []
        for (var ki = 0; ki < root.ripples.length; ki++) {
          if ((nowMs - root.ripples[ki].bornMs) / 1000 < root.ripples[ki].life) kept.push(root.ripples[ki])
        }
        root.ripples = kept
      }
    }
    if (root.activeHoldRipple && rCount < 8) {
      var holdCharge = Math.min((nowMs - root.activeHoldRipple.startMs) / 1000 / Model.RIPPLE_CHARGE_DURATION, 1)
      rX[rCount] = root.activeHoldRipple.x
      rY[rCount] = root.activeHoldRipple.y
      rPx[rCount] = L * (Model.RIPPLE_FROM_BASE + Model.RIPPLE_FROM_CHARGE * holdCharge)
      rAmp[rCount] = 0.9
      rErr[rCount] = 0
      rCount++
    }
    if (root.orbCharging && rCount < 8) {
      var orbCharge = Math.min((nowMs - root.orbCharging.startMs) / 1000 / Model.RIPPLE_CHARGE_DURATION, 1)
      rX[rCount] = root.orbCharging.x
      rY[rCount] = root.orbCharging.y
      rPx[rCount] = L * (Model.RIPPLE_FROM_BASE + Model.RIPPLE_FROM_CHARGE * orbCharge)
      rAmp[rCount] = 0.9
      rErr[rCount] = 0
      rCount++
    }

    return { lightCount: lightCount, rCount: rCount, tSec: tSec, reduce: reduce }
  }

  property int frameLightCount: 0
  property int frameRippleCount: 0
  property real frameTSec: 0
  property bool frameReduce: false

  // Low-memory 1px-per-cell Canvas for the background Bayer-dithered noise field.
  Canvas {
    id: fieldCanvas
    x: root.wordmarkX + root.startCol * root.cellSize
    y: root.wordmarkY + root.startRow * root.cellSize
    width: root.gridCols
    height: root.gridRows
    smooth: false
    antialiasing: false
    renderStrategy: Canvas.Cooperative
    transform: Scale {
      origin.x: 0
      origin.y: 0
      xScale: root.cellSize
      yScale: root.cellSize
    }

    onAvailableChanged: {
      if (available && root.active) {
        if (!root.cellFade) root.rebuildGrid()
        else root.requestRender(Style.reduceMotion ? 0 : (Date.now() - root.startTimeMs))
      }
    }

    onPaint: {
      if (!root.cellFade || root.gridCols < 1 || root.gridRows < 1) return
      var ctx = getContext("2d")
      if (!ctx) return

      var sim = root.updateSimulation(Date.now())
      root.frameLightCount = sim.lightCount
      root.frameRippleCount = sim.rCount
      root.frameTSec = sim.tSec
      root.frameReduce = sim.reduce

      var cols = root.gridCols
      var rows = root.gridRows
      var tSec = sim.tSec
      var lightCount = sim.lightCount
      var rCount = sim.rCount
      var introNorm = sim.reduce ? 1.0 : Math.min(1.0, tSec / Model.INTRO_DURATION_SEC)

      var cssTable = root.palette.css
      ctx.fillStyle = cssTable[0]
      ctx.fillRect(0, 0, cols, rows)

      var vNoise = root.valueNoise
      var sLut = root.sinLut
      var sLutMask = Model.SIN_LUT_SIZE - 1
      var rBitmap = root.rippleBitmap
      var rSize = Model.RIPPLE_SIZE
      var rHalf = rSize * 0.5

      var lx = root.lightX
      var ly = root.lightY
      var ls = root.lightStrength
      var lr = root.lightReach
      var lrs = root.lightReachSq

      var rX = root.rplX
      var rY = root.rplY
      var rPx = root.rplCellPx
      var rAmp = root.rplAmp
      var rErr = root.rplError

      var fade = root.cellFade
      var thresh = root.cellThreshold
      var spPhase = root.cellSparklePhase
      var wmMask = root.cellWmMask
      var introD = root.cellIntroDelay
      var cxArr = root.cellCx
      var cyArr = root.cellCy
      var u1Arr = root.cellU1
      var u2Arr = root.cellU2
      var v1Arr = root.cellV1
      var v2Arr = root.cellV2
      var rowOut = root.rowPaletteRow

      var offX1 = tSec * 0.14
      var offY1 = -tSec * 0.055
      var offX2 = -tSec * 0.08
      var offY2 = tSec * 0.06
      var timePhase = Math.floor((tSec * 1.1 / (Math.PI * 2)) * Model.SIN_LUT_SIZE) & sLutMask
      var lastFill = cssTable[0]
      var showIntro = introNorm < 1.0

      for (var rowIdx = 0; rowIdx < rows; rowIdx++) {
        var cy = cyArr[rowIdx]
        var v1 = v1Arr[rowIdx] + offY1
        var v2 = v2Arr[rowIdx] + offY2
        var rowBase = rowIdx * cols

        for (var colIdx = 0; colIdx < cols; colIdx++) {
          var idx = rowBase + colIdx
          if (wmMask[idx] === 1 || (showIntro && introNorm < introD[idx])) {
            rowOut[colIdx] = 0
            continue
          }

          var cx = cxArr[colIdx]
          var rippleBoost = 0
          var rippleIsErr = false
          if (rCount > 0) {
            for (var rpi = 0; rpi < rCount; rpi++) {
              var rx = Math.floor((cx - rX[rpi]) / rPx[rpi] + rHalf)
              var ry = Math.floor((cy - rY[rpi]) / rPx[rpi] + rHalf)
              if (rx >= 0 && ry >= 0 && rx < rSize && ry < rSize) {
                if (rBitmap[ry * rSize + rx] === 1 && rAmp[rpi] > rippleBoost) {
                  rippleBoost = rAmp[rpi]
                  rippleIsErr = rErr[rpi] === 1
                }
              }
            }
          }

          var lightBoost = 0
          for (var li = 0; li < lightCount; li++) {
            var ldx = cx - lx[li]
            var ldy = cy - ly[li]
            var dSq = ldx * ldx + ldy * ldy
            if (dSq < lrs[li]) {
              var ld = Math.sqrt(dSq)
              var lf = 1 - ld / lr[li]
              var lstr = lf * lf * ls[li]
              if (lstr > lightBoost) lightBoost = lstr
            }
          }

          var cf = fade[idx]
          var h = 0
          if (cf > 0.002) {
            var nVal = 0.6 * Model.sampleValueNoise(vNoise, u1Arr[colIdx] + offX1, v1)
                     + 0.4 * Model.sampleValueNoise(vNoise, u2Arr[colIdx] + offX2, v2)
            var sparkle = sLut[(timePhase + spPhase[idx]) & sLutMask]
            h = cf * (0.3 + 0.52 * nVal * nVal + 0.18 * sparkle) * 0.62
          }

          h += lightBoost * 0.6 + rippleBoost * 1.15
          if (h <= thresh[idx]) {
            rowOut[colIdx] = 0
          } else if (rippleIsErr && rippleBoost > 0.2) {
            rowOut[colIdx] = 6
          } else {
            var level = lightBoost > rippleBoost ? lightBoost : rippleBoost
            rowOut[colIdx] = level > 0.34 ? 3 : (level > 0.1 ? 2 : 1)
          }
        }

        var c = 0
        while (c < cols) {
          var palId = rowOut[c]
          if (palId === 0) {
            c++
            continue
          }
          var runEnd = c + 1
          while (runEnd < cols && rowOut[runEnd] === palId) runEnd++
          var css = cssTable[palId]
          if (css !== lastFill) {
            ctx.fillStyle = css
            lastFill = css
          }
          ctx.fillRect(c, rowIdx, runEnd - c, 1)
          c = runEnd
        }
      }

      root.hasPaintedOnce = true
    }
  }

  // Dedicated lightweight canvas for the animated OMARCHY wordmark (sub-cell etch + glow).
  Canvas {
    id: wordmarkCanvas
    visible: root.showWordmark
    x: root.wordmarkX
    y: root.wordmarkY
    width: Math.max(1, Math.round(root.wordmarkW))
    height: Math.max(1, Math.round(root.wordmarkH))
    smooth: false
    antialiasing: false
    renderStrategy: Canvas.Cooperative

    onAvailableChanged: {
      if (available && root.active && root.showWordmark) {
        wordmarkCanvas.requestPaint()
      }
    }

    onPaint: {
      if (!root.showWordmark || width < 2 || height < 2) return
      var ctx = getContext("2d")
      if (!ctx) return

      ctx.clearRect(0, 0, width, height)

      var L = root.cellSize
      var pixels = root.wordmarkPixels
      var count = pixels.length
      var cssTable = root.palette.css
      var sLut = root.sinLut
      var sLutMask = Model.SIN_LUT_SIZE - 1

      var nowMs = Date.now()
      var reduce = root.frameReduce || Style.reduceMotion
      var tSec = reduce ? 0 : root.frameTSec

      // Etch animation progress: 0..1 during etch, then 0..1 settle fade (220ms).
      var etchElapsed = reduce ? 10 : Math.max(0, (nowMs - root.etchStartMs) / 1000)
      var etchProg = Math.min(1, etchElapsed / Model.ETCH_DURATION_SEC)
      var settleProg = etchElapsed > Model.ETCH_DURATION_SEC
        ? Math.min(1, (etchElapsed - Model.ETCH_DURATION_SEC) / Model.ETCH_SETTLE_SEC)
        : 0
      var etching = !reduce && settleProg < 1

      var mode = root.etchMode
      var wmW = Model.WORDMARK_WIDTH
      var wmH = Model.WORDMARK_HEIGHT
      var fx = root.wordmarkX
      var fy = root.wordmarkY

      var lightCount = root.frameLightCount
      var rCount = root.frameRippleCount
      var lx = root.lightX
      var ly = root.lightY
      var ls = root.lightStrength
      var lr = root.lightReach
      var lrs = root.lightReachSq

      var rX = root.rplX
      var rY = root.rplY
      var rPx = root.rplCellPx
      var rAmp = root.rplAmp
      var rErr = root.rplError
      var rBitmap = root.rippleBitmap
      var rSize = Model.RIPPLE_SIZE
      var rHalf = rSize * 0.5

      var shimmerPhase = (tSec % Model.SHIMMER_PERIOD_SEC) / Model.SHIMMER_PERIOD_SEC
      var shimmerActive = !reduce && !etching && shimmerPhase < 0.24
      var shimmerPos = shimmerActive ? (shimmerPhase / 0.24) * 1.4 - 0.2 : -10

      var lineThick = Math.max(1, Math.round(L / 5))
      var lastFill = ""

      for (var i = 0; i < count; i++) {
        var pt = pixels[i]
        var col = pt.col
        var row = pt.row
        var px = col * L
        var py = row * L
        var x0 = Math.round(px)
        var y0 = Math.round(py)
        var cw = Math.round(px + L) - x0
        var ch = Math.round(py + L) - y0
        var cx = fx + px + L * 0.5
        var cy = fy + py + L * 0.5

        // Interactive pointer, orb, and ripple boost.
        var boost = 0
        var errHit = false
        if (rCount > 0) {
          for (var rpi = 0; rpi < rCount; rpi++) {
            var rx = Math.floor((cx - rX[rpi]) / rPx[rpi] + rHalf)
            var ry = Math.floor((cy - rY[rpi]) / rPx[rpi] + rHalf)
            if (rx >= 0 && ry >= 0 && rx < rSize && ry < rSize) {
              if (rBitmap[ry * rSize + rx] === 1 && rAmp[rpi] > boost) {
                boost = rAmp[rpi]
                errHit = rErr[rpi] === 1
              }
            }
          }
        }
        for (var li = 0; li < lightCount; li++) {
          var ldx = cx - lx[li]
          var ldy = cy - ly[li]
          var dSq = ldx * ldx + ldy * ldy
          if (dSq < lrs[li]) {
            var ld = Math.sqrt(dSq)
            var lf = 1 - ld / lr[li]
            var lstr = lf * lf * ls[li]
            if (lstr > boost) boost = lstr
          }
        }

        if (shimmerActive) {
          var diag = (col / wmW) * 0.78 + (row / wmH) * 0.22
          var dShim = Math.abs(diag - shimmerPos)
          if (dShim < 0.14) {
            var sVal = (1 - dShim / 0.14) * 0.52
            if (sVal > boost) boost = sVal
          }
        }

        // Ongoing subtle living twinkle along wordmark crest/lit edge.
        if (!reduce && !etching && boost < 0.12) {
          var twIdx = (Math.floor(tSec * 22 + pt.hash * 256)) & sLutMask
          if (sLut[twIdx] > 0.965) boost = 0.16
        }

        var finalRole = errHit && boost > 0.22
          ? 6
          : (boost > 0.45 ? 5 : (boost > 0.12 ? 4 : pt.role))

        if (!etching) {
          var baseCss = cssTable[finalRole]
          if (baseCss !== lastFill) {
            ctx.fillStyle = baseCss
            lastFill = baseCss
          }
          ctx.fillRect(x0, y0, cw, ch)
          continue
        }

        // Compute per-cell local progress in [0..1+] according to active etch mode.
        var cellTrigger = 0
        if (mode === "laseretch") {
          cellTrigger = (col / wmW) * 0.72 + (row / wmH) * 0.14 + pt.hash * 0.08
        } else if (mode === "beams") {
          var wave = 0.5 + 0.5 * Math.sin((row / wmH) * Math.PI * 2)
          cellTrigger = (col / wmW) * 0.55 + wave * 0.25 + pt.hash * 0.12
        } else if (mode === "decrypt") {
          cellTrigger = pt.hash * 0.65 + (col / wmW) * 0.2
        } else if (mode === "middleout") {
          cellTrigger = Math.abs(col / wmW - 0.5) * 1.45 + pt.hash * 0.18
        } else {
          // sweep
          cellTrigger = ((col / wmW) * 0.6 + (row / wmH) * 0.4) * 0.85 + pt.hash * 0.08
        }

        var localT = (etchProg - cellTrigger * 0.78) / 0.28
        if (localT <= 0) {
          // Not yet reached: for decrypt, flicker dim cipher dots; otherwise invisible.
          if (mode === "decrypt" && etchProg > 0.05) {
            var dotSz = Math.max(1, Math.round(cw * 0.28))
            var dCss = cssTable[1]
            if (dCss !== lastFill) { ctx.fillStyle = dCss; lastFill = dCss }
            ctx.fillRect(x0 + Math.round((cw - dotSz) * 0.5), y0 + Math.round((ch - dotSz) * 0.5), dotSz, dotSz)
          }
          continue
        }

        if (localT >= 1.0 && settleProg >= 0) {
          // Settled into wordmark pixel (crest flash during early settle).
          var sRole = (localT < 1.35 && settleProg < 0.7) ? 5 : finalRole
          var sCss = cssTable[sRole]
          if (sCss !== lastFill) { ctx.fillStyle = sCss; lastFill = sCss }
          ctx.fillRect(x0, y0, cw, ch)
          continue
        }

        // Active etch head: draw sub-cell sparks, beams, or weighted blocks!
        var headPhase = Math.max(0, Math.min(1, localT))
        var headRole = headPhase > 0.65 ? 5 : (headPhase > 0.3 ? 4 : 3)
        var hCss = cssTable[headRole]
        if (hCss !== lastFill) { ctx.fillStyle = hCss; lastFill = hCss }

        var glyphPick = Math.floor((pt.hash * 17 + etchProg * 23) * 10) % 5
        if (glyphPick === 0) {
          // Laser / diagonal etch stroke
          ctx.fillRect(x0, y0 + Math.round((ch - lineThick) * 0.5), cw, lineThick)
        } else if (glyphPick === 1) {
          // Vertical bar
          ctx.fillRect(x0 + Math.round((cw - lineThick) * 0.5), y0, lineThick, ch)
        } else if (glyphPick === 2) {
          // Half block (top/left etch fragment)
          ctx.fillRect(x0, y0, cw, Math.max(1, Math.round(ch * 0.55)))
        } else {
          // Weighted particle square growing with localT
          var wSide = Math.max(1, Math.round(cw * (0.35 + 0.55 * headPhase)))
          ctx.fillRect(x0 + Math.round((cw - wSide) * 0.5), y0 + Math.round((ch - wSide) * 0.5), wSide, wSide)
        }
      }
    }
  }

  FrameAnimation {
    id: animLoop
    running: root.active && !Style.reduceMotion
    onTriggered: {
      var now = Date.now()
      var etching = (now - root.etchStartMs) < ((Model.ETCH_DURATION_SEC + Model.ETCH_SETTLE_SEC) * 1000 + 80)
      var busy = etching || root.ripples.length > 0 || root.activeHoldRipple !== null
              || root.pointerTargetStrength > 0.01 || (now - root.startTimeMs) < 750
      var interval = busy ? Model.FRAME_INTERVAL_ACTIVE_MS : Model.FRAME_INTERVAL_IDLE_MS
      if (now - root.lastPaintMs < interval) return
      root.lastPaintMs = now
      root.requestRender(now - root.startTimeMs)
    }
  }
}

import Cocoa
import QuartzCore

let syntheticTag: Int64 = 0x53555A55

struct GestureContext {
  let app: NSRunningApplication
  let startPoint: CGPoint
  let endPoint: CGPoint
}

let maxDirections = 8

enum GestureAction: String, Decodable {
  case back
  case forward
  case openLinkInNewTab
  case newTab
  case closeTab
  case searchSelectedText
  case reopenClosedTab
  case reload
  case previousTab
  case nextTab
}

struct GestureDefinition: Decodable {
  let action: GestureAction
  let label: String
}

func formatDirections(_ directions: [String]) -> String {
  directions.map { dir in
    switch dir {
    case "L": return "←"
    case "R": return "→"
    case "U": return "↑"
    case "D": return "↓"
    default: return dir
    }
  }.joined()
}

let defaultGestureDefinitions: [String: GestureDefinition] = [
  "L": GestureDefinition(action: .back, label: "戻る"),
  "R": GestureDefinition(action: .forward, label: "進む"),
  "U": GestureDefinition(action: .openLinkInNewTab, label: "リンクを新タブで開く"),
  "D": GestureDefinition(action: .newTab, label: "新規タブ"),
  "DR": GestureDefinition(action: .closeTab, label: "タブを閉じる"),
  "RD": GestureDefinition(action: .searchSelectedText, label: "選択テキストを検索"),
  "RL": GestureDefinition(action: .reopenClosedTab, label: "閉じたタブを復元"),
  "UD": GestureDefinition(action: .reload, label: "再読み込み"),
  "UL": GestureDefinition(action: .previousTab, label: "前のタブ"),
  "UR": GestureDefinition(action: .nextTab, label: "次のタブ"),
]

// Vivaldi はネイティブジェスチャーがあるため除外
let defaultTargetBundleIDs: [String] = [
  "app.zen-browser.zen",
  "company.thebrowser.dia",
  "company.thebrowser.Browser",
  "org.mozilla.firefox",
  "org.mozilla.floorp",
  "com.google.Chrome",
  "com.apple.Safari",
  "com.brave.Browser",
  "com.microsoft.edgemac",
  "ai.perplexity.comet",
  "com.kagi.kagimacOS",
  "net.imput.helium",
]

struct MouseGestureConfig: Decodable {
  let gestures: [String: GestureDefinition]?
  let targetApps: TargetApps?

  struct TargetApps: Decodable {
    let darwin: [String]?
  }
}

struct EffectiveConfig {
  let gestures: [String: GestureDefinition]
  let targetBundleIDs: Set<String>

  static let builtIn = EffectiveConfig(
    gestures: defaultGestureDefinitions,
    targetBundleIDs: Set(defaultTargetBundleIDs)
  )
}

func isValidGestureKey(_ key: String) -> Bool {
  guard !key.isEmpty, key.count <= maxDirections else {
    return false
  }
  var previous: Character?
  for character in key {
    guard character == "L" || character == "R" || character == "U" || character == "D" else {
      return false
    }
    if character == previous {
      return false
    }
    previous = character
  }
  return true
}

func codingPathString(_ codingPath: [CodingKey]) -> String {
  if codingPath.isEmpty {
    return "<root>"
  }
  return codingPath.map { $0.stringValue }.joined(separator: ".")
}

func describeDecodingError(_ error: Error) -> String {
  switch error {
  case let DecodingError.dataCorrupted(context):
    return "\(context.debugDescription) (at \(codingPathString(context.codingPath)))"
  case let DecodingError.keyNotFound(key, context):
    return "missing key '\(key.stringValue)' (at \(codingPathString(context.codingPath))): \(context.debugDescription)"
  case let DecodingError.typeMismatch(type, context):
    return "type mismatch: expected \(type) (at \(codingPathString(context.codingPath))): \(context.debugDescription)"
  case let DecodingError.valueNotFound(type, context):
    return "value not found: expected \(type) (at \(codingPathString(context.codingPath))): \(context.debugDescription)"
  default:
    return "\(error)"
  }
}

struct GestureConfigError: Error {
  let message: String
}

func parseGestureConfig(from url: URL) -> Result<EffectiveConfig, GestureConfigError> {
  let data: Data
  do {
    data = try Data(contentsOf: url)
  } catch {
    return .failure(GestureConfigError(message: "cannot read \(url.path): \(error.localizedDescription)"))
  }

  let decoded: MouseGestureConfig
  do {
    decoded = try JSONDecoder().decode(MouseGestureConfig.self, from: data)
  } catch {
    return .failure(GestureConfigError(message: "\(url.path): \(describeDecodingError(error))"))
  }

  if let gestures = decoded.gestures {
    for key in gestures.keys.sorted() where !isValidGestureKey(key) {
      return .failure(GestureConfigError(message: "\(url.path): invalid gesture key '\(key)' (gestures.\(key))"))
    }
  }

  return .success(
    EffectiveConfig(
      gestures: decoded.gestures ?? defaultGestureDefinitions,
      targetBundleIDs: Set(decoded.targetApps?.darwin ?? defaultTargetBundleIDs)
    )
  )
}

final class OverlayPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class GestureOverlay {
  private let panel: OverlayPanel
  private let rootLayer = CALayer()
  private let outlineLayer = CAShapeLayer()
  private let trailLayer = CAShapeLayer()
  private let hudBackgroundLayer = CALayer()
  private let hudTextLayer = CATextLayer()

  private var path = CGMutablePath()
  private var currentScreenFrame = CGRect.zero
  private var lastTrailPoint = CGPoint.zero
  private let minPointDistance: CGFloat = 3.0

  private let accentColor = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 0.95)
  private let mutedColor = NSColor(calibratedWhite: 0.78, alpha: 0.9)
  private let neutralTrailColor = NSColor(calibratedWhite: 0.92, alpha: 0.78).cgColor

  init() {
    panel = OverlayPanel(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.isReleasedWhenClosed = false

    let containerView = NSView(frame: .zero)
    containerView.layer = rootLayer
    containerView.wantsLayer = true
    panel.contentView = containerView

    outlineLayer.fillColor = nil
    outlineLayer.strokeColor = NSColor.black.withAlphaComponent(0.55).cgColor
    outlineLayer.lineWidth = 6.5
    outlineLayer.lineCap = .round
    outlineLayer.lineJoin = .round

    trailLayer.fillColor = nil
    trailLayer.strokeColor = neutralTrailColor
    trailLayer.lineWidth = 3.5
    trailLayer.lineCap = .round
    trailLayer.lineJoin = .round

    hudBackgroundLayer.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.86).cgColor
    hudBackgroundLayer.cornerRadius = 14.0
    hudBackgroundLayer.borderWidth = 1.0
    hudBackgroundLayer.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    hudBackgroundLayer.isHidden = true

    hudTextLayer.alignmentMode = .left
    hudTextLayer.isWrapped = false
    hudTextLayer.truncationMode = .none

    rootLayer.addSublayer(outlineLayer)
    rootLayer.addSublayer(trailLayer)
    rootLayer.addSublayer(hudBackgroundLayer)
    hudBackgroundLayer.addSublayer(hudTextLayer)
  }

  private func appKitPoint(from quartzPoint: CGPoint) -> CGPoint {
    let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
    return CGPoint(x: quartzPoint.x, y: primaryHeight - quartzPoint.y)
  }

  private func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
    let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
    let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
    return dx * dx + dy * dy
  }

  private func screen(for appKitPoint: CGPoint) -> NSScreen? {
    if let exact = NSScreen.screens.first(where: { $0.frame.contains(appKitPoint) }) {
      return exact
    }
    if let nearest = NSScreen.screens.min(by: {
      squaredDistance(from: appKitPoint, to: $0.frame) < squaredDistance(from: appKitPoint, to: $1.frame)
    }) {
      return nearest
    }
    return NSScreen.main ?? NSScreen.screens.first
  }

  private func localPoint(from quartzPoint: CGPoint) -> CGPoint {
    let pt = appKitPoint(from: quartzPoint)
    return CGPoint(x: pt.x - currentScreenFrame.minX, y: pt.y - currentScreenFrame.minY)
  }

  func begin(at startQuartzPoint: CGPoint) {
    let appKitStart = appKitPoint(from: startQuartzPoint)
    let targetScreen = screen(for: appKitStart)
    currentScreenFrame = targetScreen?.frame ?? CGRect(origin: .zero, size: CGDisplayBounds(CGMainDisplayID()).size)
    let scale = targetScreen?.backingScaleFactor ?? 2.0

    panel.setFrame(currentScreenFrame, display: false)

    let localStart = localPoint(from: startQuartzPoint)
    let newPath = CGMutablePath()
    newPath.move(to: localStart)
    path = newPath
    lastTrailPoint = localStart

    let bounds = CGRect(origin: .zero, size: currentScreenFrame.size)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    rootLayer.frame = bounds
    outlineLayer.frame = bounds
    trailLayer.frame = bounds
    rootLayer.contentsScale = scale
    outlineLayer.contentsScale = scale
    trailLayer.contentsScale = scale
    hudBackgroundLayer.contentsScale = scale
    hudTextLayer.contentsScale = scale
    trailLayer.strokeColor = neutralTrailColor
    outlineLayer.path = path
    trailLayer.path = path
    hudBackgroundLayer.isHidden = true
    CATransaction.commit()

    panel.orderFrontRegardless()
  }

  func appendPoint(_ quartzPoint: CGPoint) {
    let pt = localPoint(from: quartzPoint)
    guard hypot(pt.x - lastTrailPoint.x, pt.y - lastTrailPoint.y) >= minPointDistance else {
      return
    }
    path.addLine(to: pt)
    lastTrailPoint = pt

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    outlineLayer.path = path
    trailLayer.path = path
    CATransaction.commit()
  }

  func updateHUD(directions: [String], label: String?) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }

    guard !directions.isEmpty else {
      trailLayer.strokeColor = neutralTrailColor
      hudBackgroundLayer.isHidden = true
      return
    }

    let arrows = formatDirections(directions)
    let attributed = NSMutableAttributedString()

    if let label {
      trailLayer.strokeColor = accentColor.cgColor
      attributed.append(NSAttributedString(
        string: arrows,
        attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .bold),
          .foregroundColor: accentColor,
        ]
      ))
      attributed.append(NSAttributedString(
        string: "  \(label)",
        attributes: [
          .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
          .foregroundColor: NSColor.white,
        ]
      ))
    } else {
      trailLayer.strokeColor = mutedColor.cgColor
      attributed.append(NSAttributedString(
        string: arrows,
        attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 20, weight: .bold),
          .foregroundColor: mutedColor,
        ]
      ))
    }

    let rawSize = attributed.size()
    let textSize = CGSize(width: ceil(rawSize.width), height: ceil(rawSize.height))
    let padX: CGFloat = 22.0
    let padY: CGFloat = 12.0
    let bgWidth = max(textSize.width + padX * 2.0, 64.0)
    let bgHeight = textSize.height + padY * 2.0

    hudBackgroundLayer.cornerRadius = min(14.0, bgHeight / 2.0)
    hudBackgroundLayer.frame = CGRect(
      x: floor((currentScreenFrame.width - bgWidth) / 2.0),
      y: floor((currentScreenFrame.height - bgHeight) / 2.0),
      width: bgWidth,
      height: bgHeight
    )
    hudTextLayer.frame = CGRect(
      x: floor((bgWidth - textSize.width) / 2.0),
      y: floor((bgHeight - textSize.height) / 2.0),
      width: textSize.width,
      height: textSize.height
    )
    hudTextLayer.string = attributed
    hudBackgroundLayer.isHidden = false
  }

  func hide() {
    path = CGMutablePath()

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    outlineLayer.path = nil
    trailLayer.path = nil
    hudBackgroundLayer.isHidden = true
    CATransaction.commit()

    panel.orderOut(nil)
  }
}

final class GestureController {
  var tap: CFMachPort?
  private let overlay = GestureOverlay()
  private var isTracking = false
  private var overlayVisible = false
  private var startPoint = CGPoint.zero
  private var lastPoint = CGPoint.zero
  private var directions: [String] = []

  private let dragRevealThreshold: CGFloat = 12.0
  private let directionThreshold: CGFloat = 45.0

  // Click-through overlay windows must not win the first-hit check in
  // isCursorOverFrontmostTargetApp. OmniWM only counts at the normal layer:
  // its bar and control windows sit at higher layers and stay interactive.
  // NotificationCenter covers the screen with a transparent window while a
  // notification banner is shown; its owner name is localized, so match by
  // bundle ID instead.
  private let ignoredOverlayOwnerNames: Set<String> = ["borders"]
  private let ignoredOverlayBundleIDs: Set<String> = ["com.apple.notificationcenterui"]
  private let ignoredNormalLayerOverlayOwnerNames: Set<String> = ["OmniWM"]
  private let ignoredNormalLayerOverlayBundleIDs: Set<String> = ["com.barut.OmniWM"]

  private let config: EffectiveConfig

  init(config: EffectiveConfig) {
    self.config = config
  }

  let queryValueAllowed: CharacterSet = {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=+?#%")
    return allowed
  }()

  func frontmostTargetApp() -> NSRunningApplication? {
    guard let app = NSWorkspace.shared.frontmostApplication,
          let id = app.bundleIdentifier,
          config.targetBundleIDs.contains(id)
    else { return nil }
    return app
  }

  private func isIgnoredOverlayWindow(info: [String: Any], ownerPID: pid_t, layer: Int) -> Bool {
    let ownerName = info[kCGWindowOwnerName as String] as? String
    if let ownerName, ignoredOverlayOwnerNames.contains(ownerName) {
      return true
    }
    if let bundleID = NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier,
       ignoredOverlayBundleIDs.contains(bundleID) {
      return true
    }

    guard layer == 0 else { return false }

    if let ownerName, ignoredNormalLayerOverlayOwnerNames.contains(ownerName) {
      return true
    }
    if let bundleID = NSRunningApplication(processIdentifier: ownerPID)?.bundleIdentifier,
       ignoredNormalLayerOverlayBundleIDs.contains(bundleID) {
      return true
    }

    return false
  }

  func isCursorOverFrontmostTargetApp(at point: CGPoint, app: NSRunningApplication) -> Bool {
    guard let windowList = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements],
      kCGNullWindowID
    ) as? [[String: Any]] else {
      return true
    }

    let myPID = pid_t(ProcessInfo.processInfo.processIdentifier)

    for info in windowList {
      guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else {
        continue
      }
      if ownerPID == myPID { continue }

      if let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha <= 0.0 {
        continue
      }

      let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
      if layer >= 1000 {
        continue
      }

      guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
            let bounds = CGRect(dictionaryRepresentation: boundsDict)
      else {
        continue
      }

      guard bounds.contains(point) else { continue }

      if isIgnoredOverlayWindow(info: info, ownerPID: ownerPID, layer: layer) {
        continue
      }

      return layer == 0 && ownerPID == app.processIdentifier
    }

    return false
  }

  func sendKey(_ keyCode: CGKeyCode, flags: CGEventFlags = .maskCommand) {
    let src = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false)
    else { return }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
  }

  func passThroughRightClick(at point: CGPoint) {
    let src = CGEventSource(stateID: .hidSystemState)
    guard let down = CGEvent(mouseEventSource: src, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right),
          let up = CGEvent(mouseEventSource: src, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right)
    else { return }
    down.setIntegerValueField(.mouseEventClickState, value: 1)
    up.setIntegerValueField(.mouseEventClickState, value: 1)
    down.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
    up.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
  }

  func openLinkInNewTab(at startPoint: CGPoint, restoreTo endPoint: CGPoint) {
    let src = CGEventSource(stateID: .hidSystemState)
    guard let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: startPoint, mouseButton: .left),
          let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: startPoint, mouseButton: .left),
          let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: startPoint, mouseButton: .left)
    else { return }

    move.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.setIntegerValueField(.mouseEventClickState, value: 1)
    up.setIntegerValueField(.mouseEventClickState, value: 1)
    down.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
    up.setIntegerValueField(.eventSourceUserData, value: syntheticTag)

    move.post(tap: .cghidEventTap)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
      guard let current = CGEvent(source: nil)?.location else { return }
      if hypot(current.x - startPoint.x, current.y - startPoint.y) <= 6.0 {
        CGWarpMouseCursorPosition(endPoint)
      }
    }
  }

  func snapshotPasteboard(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
    (pb.pasteboardItems ?? []).map { item in
      item.types.compactMap { type in
        item.data(forType: type).map { (type, $0) }
      }
    }
  }

  func restorePasteboard(
    _ pb: NSPasteboard,
    snapshot: [[(NSPasteboard.PasteboardType, Data)]],
    expectedChangeCount: Int
  ) {
    guard pb.changeCount == expectedChangeCount else { return }
    pb.clearContents()
    let restoredItems: [NSPasteboardItem] = snapshot.compactMap { entries in
      guard !entries.isEmpty else { return nil }
      let item = NSPasteboardItem()
      for (type, data) in entries {
        item.setData(data, forType: type)
      }
      return item
    }
    if !restoredItems.isEmpty {
      pb.writeObjects(restoredItems)
    }
  }

  func makeGoogleSearchURL(for query: String) -> URL? {
    guard let encoded = query.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) else {
      return nil
    }
    var components = URLComponents()
    components.scheme = "https"
    components.host = "www.google.com"
    components.path = "/search"
    components.percentEncodedQuery = "q=\(encoded)"
    return components.url
  }

  func searchSelectedText(in app: NSRunningApplication) {
    let pb = NSPasteboard.general
    let snapshot = snapshotPasteboard(pb)
    let beforeCopyCount = pb.changeCount
    sendKey(8) // Cmd+C

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
      let afterCopyCount = pb.changeCount
      guard afterCopyCount != beforeCopyCount else { return }

      let raw = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !raw.isEmpty,
            let url = self.makeGoogleSearchURL(for: raw)
      else {
        self.restorePasteboard(pb, snapshot: snapshot, expectedChangeCount: afterCopyCount)
        return
      }

      pb.clearContents()
      pb.setString(url.absoluteString, forType: .string)
      let afterURLWriteCount = pb.changeCount

      self.sendKey(17) // Cmd+T
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
        self.sendKey(9) // Cmd+V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
          self.sendKey(36, flags: []) // Return
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.restorePasteboard(pb, snapshot: snapshot, expectedChangeCount: afterURLWriteCount)
          }
        }
      }
    }
  }

  func execute(_ gesture: String, context: GestureContext) {
    guard let definition = config.gestures[gesture] else {
      return
    }
    switch definition.action {
    case .back:
      sendKey(123) // Cmd+Left
    case .forward:
      sendKey(124) // Cmd+Right
    case .openLinkInNewTab:
      openLinkInNewTab(at: context.startPoint, restoreTo: context.endPoint)
    case .newTab:
      sendKey(17) // Cmd+T
    case .closeTab:
      sendKey(13) // Cmd+W
    case .searchSelectedText:
      searchSelectedText(in: context.app)
    case .reopenClosedTab:
      sendKey(17, flags: [.maskCommand, .maskShift]) // Cmd+Shift+T
    case .reload:
      sendKey(15) // Cmd+R
    case .previousTab:
      sendKey(48, flags: [.maskControl, .maskShift]) // Ctrl+Shift+Tab
    case .nextTab:
      sendKey(48, flags: .maskControl) // Ctrl+Tab
    }
  }

  private func cancelTracking() {
    isTracking = false
    overlayVisible = false
    directions = []
    overlay.hide()
  }

  func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      let reason = type == .tapDisabledByTimeout ? "timeout" : "user input"
      logLine("event tap disabled (\(reason)); re-enabling")
      cancelTracking()
      if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      return Unmanaged.passUnretained(event)
    }
    if event.getIntegerValueField(.eventSourceUserData) == syntheticTag {
      return Unmanaged.passUnretained(event)
    }

    switch type {
    case .rightMouseDown:
      if isTracking { cancelTracking() }
      if event.flags.contains(.maskAlternate) {
        return Unmanaged.passUnretained(event)
      }
      guard let app = frontmostTargetApp(),
            isCursorOverFrontmostTargetApp(at: event.location, app: app)
      else {
        return Unmanaged.passUnretained(event)
      }
      isTracking = true
      overlayVisible = false
      startPoint = event.location
      lastPoint = event.location
      directions = []
      return nil

    case .rightMouseDragged:
      guard isTracking else { return Unmanaged.passUnretained(event) }
      let cur = event.location
      if !overlayVisible && hypot(cur.x - startPoint.x, cur.y - startPoint.y) >= dragRevealThreshold {
        overlay.begin(at: startPoint)
        overlayVisible = true
      }
      if overlayVisible {
        overlay.appendPoint(cur)
      }
      let dx = cur.x - lastPoint.x
      let dy = cur.y - lastPoint.y
      if hypot(dx, dy) >= directionThreshold {
        let dir = abs(dx) > abs(dy) ? (dx > 0 ? "R" : "L") : (dy > 0 ? "D" : "U")
        if directions.last != dir && directions.count < maxDirections {
          directions.append(dir)
          let key = directions.joined()
          overlay.updateHUD(directions: directions, label: config.gestures[key]?.label)
        }
        lastPoint = cur
      }
      return nil

    case .rightMouseUp:
      guard isTracking else { return Unmanaged.passUnretained(event) }
      let capturedStart = startPoint
      let capturedEnd = event.location
      let gesture = directions.joined()
      cancelTracking()
      if gesture.isEmpty {
        passThroughRightClick(at: capturedStart)
      } else if let app = frontmostTargetApp() {
        execute(gesture, context: GestureContext(app: app, startPoint: capturedStart, endPoint: capturedEnd))
      }
      return nil

    default:
      return Unmanaged.passUnretained(event)
    }
  }
}

func logLine(_ message: String) {
  fputs("mouse-gesture: \(message)\n", stderr)
  fflush(stderr)
}

func loadGestureConfig() -> EffectiveConfig {
  let configPath = ("~/.config/mouse-gesture/config.json" as NSString).expandingTildeInPath
  guard FileManager.default.fileExists(atPath: configPath) else {
    return .builtIn
  }
  switch parseGestureConfig(from: URL(fileURLWithPath: configPath)) {
  case .success(let config):
    logLine("loaded config from \(configPath)")
    return config
  case .failure(let error):
    logLine("failed to load config from \(configPath): \(error.message); using built-in defaults")
    return .builtIn
  }
}

func tryInstallEventTap(controller: GestureController) -> Bool {
  let mask: CGEventMask =
    (1 << CGEventType.rightMouseDown.rawValue)
    | (1 << CGEventType.rightMouseDragged.rawValue)
    | (1 << CGEventType.rightMouseUp.rawValue)

  guard let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap,
    place: .headInsertEventTap,
    options: .defaultTap,
    eventsOfInterest: mask,
    callback: { _, type, event, userInfo in
      guard let userInfo else { return Unmanaged.passUnretained(event) }
      let controller = Unmanaged<GestureController>.fromOpaque(userInfo).takeUnretainedValue()
      return controller.handle(type: type, event: event)
    },
    userInfo: Unmanaged.passUnretained(controller).toOpaque()
  ) else {
    return false
  }

  controller.tap = tap
  let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
  CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
  CGEvent.tapEnable(tap: tap, enable: true)
  return true
}

if CommandLine.arguments.count >= 2, CommandLine.arguments[1] == "--check-config" {
  guard CommandLine.arguments.count == 3 else {
    fputs("Usage: mouse-gesture --check-config <path>\n", stderr)
    fflush(stderr)
    exit(2)
  }
  let configPath = CommandLine.arguments[2]
  let expandedPath = (configPath as NSString).expandingTildeInPath
  switch parseGestureConfig(from: URL(fileURLWithPath: expandedPath)) {
  case .success:
    fputs("mouse-gesture: config is valid: \(configPath)\n", stdout)
    fflush(stdout)
    exit(0)
  case .failure(let error):
    fputs("mouse-gesture: invalid config: \(error.message)\n", stderr)
    fflush(stderr)
    exit(1)
  }
}

let gestureConfig = loadGestureConfig()

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let controller = GestureController(config: gestureConfig)
let pid = ProcessInfo.processInfo.processIdentifier

if tryInstallEventTap(controller: controller) {
  logLine("event tap active (pid=\(pid))")
} else {
  logLine("Accessibility permission required (pid=\(pid)); waiting for grant...")
  let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
  let options = [promptKey: true] as CFDictionary
  _ = AXIsProcessTrustedWithOptions(options)

  Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { timer in
    guard AXIsProcessTrusted() else { return }
    if tryInstallEventTap(controller: controller) {
      logLine("Accessibility granted; event tap active (pid=\(pid))")
      timer.invalidate()
    }
  }
}

app.run()

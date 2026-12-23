import SwiftUI
import AppKit
import ApplicationServices

struct Preset: Codable, Identifiable {
    var id = UUID()
    var model: String
    var effort: String
    var score: String
    var cost: String
}
let defaults: [Preset] = [
    .init(model:"GPT-6.1 Terra", effort:"Light", score:"25", cost:"$0.078"),
    .init(model:"GPT-6.2 Sol", effort:"Light", score:"36", cost:"$0.220"),
    .init(model:"GPT-6.2 Sol", effort:"Medium", score:"48", cost:"$0.470"),
    .init(model:"GPT-6.3 Astra", effort:"Medium", score:"54", cost:"$1.200"),
    .init(model:"GPT-6.3 Astra", effort:"High", score:"58", cost:"$2.390")
]

// MARK: - Accessibility helpers

func attributeValue(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}
func axString(_ el: AXUIElement, _ key: String) -> String { attributeValue(el, key) as? String ?? "" }
func axChildren(_ el: AXUIElement) -> [AXUIElement] { attributeValue(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func norm(_ s: String) -> String { s.split(whereSeparator: {$0.isWhitespace}).joined(separator:" ") }
func fullLabel(_ el: AXUIElement) -> String {
    for k in ["AXTitle","AXDescription","AXHelp","AXValue"] {
        let s = norm(axString(el,k))
        if !s.isEmpty { return s }
    }
    return ""
}
func axWalk(_ e: AXUIElement, _ depth: Int, _ visit: (AXUIElement, String, String) -> Void) {
    let role = axString(e,"AXRole")
    let lbl = fullLabel(e)
    visit(e, role, lbl)
    guard depth < 45 else { return }
    if role == "AXMenuBar" { return }
    if lbl == "Chat history" || lbl.hasPrefix("Chat history ") { return }
    for c in axChildren(e) { axWalk(c, depth+1, visit) }
}
func centered(_ el: AXUIElement) -> CGPoint {
    var p = CGPoint.zero; var s = CGSize.zero
    if let v = attributeValue(el,"AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = attributeValue(el,"AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGPoint(x: p.x + s.width/2, y: p.y + s.height/2)
}
func topmostIsChat(_ point: CGPoint, pid: pid_t) -> Bool {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
    let sorted = list.sorted { ($0[kCGWindowLayer as String] as? Int ?? 0) < ($1[kCGWindowLayer as String] as? Int ?? 0) }
    for info in sorted {
        let layer = info[kCGWindowLayer as String] as? Int ?? 0
        guard layer == 0 else { continue }
        guard let b = info[kCGWindowBounds as String] as? [String: CGFloat],
              let x=b["X"], let y=b["Y"], let w=b["Width"], let h=b["Height"] else { continue }
        if CGRect(x:x,y:y,width:w,height:h).contains(point) {
            return (info[kCGWindowOwnerPID as String] as? pid_t) == pid
        }
    }
    return false
}
func moveMouse(_ at: CGPoint) {
    CGEvent(mouseEventSource:nil, mouseType:.mouseMoved, mouseCursorPosition:at, mouseButton:.left)?.post(tap:.cghidEventTap)
}
func pressMouse(_ at: CGPoint) {
    CGEvent(mouseEventSource:nil, mouseType:.leftMouseDown, mouseCursorPosition:at, mouseButton:.left)?.post(tap:.cghidEventTap)
}
func releaseMouse(_ at: CGPoint) {
    CGEvent(mouseEventSource:nil, mouseType:.leftMouseUp, mouseCursorPosition:at, mouseButton:.left)?.post(tap:.cghidEventTap)
}
func postKey(_ pid: pid_t, _ code: UInt16) {
    for keyDown in [true,false] {
        CGEvent(keyboardEventSource:nil, virtualKey:code, keyDown:keyDown)?.postToPid(pid)
    }
}
func escapeKey(_ pid: pid_t) { postKey(pid, 53) }
func isFrontmost(_ app: NSRunningApplication) -> Bool {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleIdentifier
}
func systemEventsFrontmost(_ name: String) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
    task.arguments = ["-e", "tell application \"System Events\" to set frontmost of process \"\(name)\" to true"]
    try? task.run()
    task.waitUntilExit()
}
func ensureFront(_ app: NSRunningApplication) {
    if isFrontmost(app) { return }
    DispatchQueue.main.sync {
        NSApp.yieldActivation(to: app)
        _ = app.activate(options:[])
    }
    let deadline = Date().addingTimeInterval(0.4)
    while Date() < deadline {
        if isFrontmost(app) { return }
        Thread.sleep(forTimeInterval: 0.05)
    }
    systemEventsFrontmost(app.localizedName ?? "ChatGPT")
    let deadline2 = Date().addingTimeInterval(0.5)
    while Date() < deadline2 {
        if isFrontmost(app) { return }
        Thread.sleep(forTimeInterval: 0.05)
    }
}

// MARK: - Selection

struct SelectionError: LocalizedError {
    let message:String
    init(_ m:String){message=m}
    var errorDescription:String? {message}
}
func selectPreset(_ p:Preset) throws {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(options) else {throw SelectionError("Enable ModelSlider in System Settings > Privacy & Security > Accessibility, then retry.")}
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").first else {throw SelectionError("Open ChatGPT first.")}
    let pid = app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    ensureFront(app)
    guard let winRef = attributeValue(root, kAXFocusedWindowAttribute) else {throw SelectionError("Bring the ChatGPT conversation into view and retry.")}
    let win = winRef as! AXUIElement

    var picker: AXUIElement?
    axWalk(win, 0) { el, role, lbl in
        if picker == nil && role == "AXPopUpButton" && (lbl.hasPrefix("GPT-") || lbl.hasPrefix("Default ")) { picker = el }
    }
    guard let pickerEl = picker else {throw SelectionError("Widen the ChatGPT window so the model name is visible, then retry.")}
    let pickerPoint = centered(pickerEl)

    func currentLabel() -> String {
        let direct = fullLabel(pickerEl)
        if !direct.isEmpty { return direct }
        var found = ""
        axWalk(win, 0) { el, role, lbl in
            if found.isEmpty && role == "AXPopUpButton" && lbl.hasPrefix("GPT-") { found = lbl }
        }
        return found
    }
    func focusedInfo() -> (String, String) {
        guard let ref = attributeValue(root, kAXFocusedUIElementAttribute) else { return ("(none)", "") }
        let el = ref as! AXUIElement
        return (axString(el,"AXRole"), fullLabel(el))
    }
    func menuItemsWalk() -> [String] {
        var out: [String] = []
        axWalk(root, 0) { el, role, lbl in
            if role == "AXMenuItem" { out.append(lbl) }
        }
        return out
    }
    let topLabels: Set<String> = ["Fast", "Power", "Reset to default", "Select model"]
    func menuItem(_ name: String) -> AXUIElement? {
        var item: AXUIElement?
        axWalk(root, 0) { el, role, lbl in
            if item == nil && role == "AXMenuItem" && lbl == name { item = el }
        }
        return item
    }
    func pressItem(_ name: String) -> Bool {
        guard isFrontmost(app), let item = menuItem(name) else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    func waitForMenu(_ seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let info = focusedInfo()
            if info.0 == "AXMenuItem" && topLabels.contains(info.1) { return true }
            Thread.sleep(forTimeInterval: 0.03)
        } while Date() < deadline
        return menuItemsWalk().contains(where: {topLabels.contains($0)})
    }
    func waitFocusLeaves(_ label: String, _ seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let info = focusedInfo()
            if info.0 == "AXMenuItem" && info.1 != label { return true }
            Thread.sleep(forTimeInterval: 0.03)
        } while Date() < deadline
        return false
    }
    func waitFocusBack(_ seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let info = focusedInfo()
            if info.0 == "AXMenuItem" && topLabels.contains(info.1) { return true }
            Thread.sleep(forTimeInterval: 0.03)
        } while Date() < deadline
        return false
    }
    func openMenu() -> Bool {
        for _ in 1...4 {
            if focusedInfo().0 == "AXMenuItem" {
                escapeKey(pid)
                let deadline = Date().addingTimeInterval(0.5)
                while Date() < deadline && focusedInfo().0 == "AXMenuItem" {
                    Thread.sleep(forTimeInterval: 0.03)
                }
            }
            ensureFront(app)
            guard isFrontmost(app) else { continue }
            if waitForMenu(0.05) { return true }
            if AXUIElementPerformAction(pickerEl, kAXPressAction as CFString) == .success,
               waitForMenu(0.8) { return true }
            guard topmostIsChat(pickerPoint, pid: pid) else { continue }
            moveMouse(pickerPoint)
            Thread.sleep(forTimeInterval: 0.05)
            pressMouse(pickerPoint)
            Thread.sleep(forTimeInterval: 0.1)
            let away = CGPoint(x: max(pickerPoint.x - 150, 20), y: max(pickerPoint.y - 180, 60))
            moveMouse(away)
            Thread.sleep(forTimeInterval: 0.08)
            releaseMouse(away)
            if waitForMenu(1.2) { return true }
        }
        return false
    }
    func focusItem(_ name: String, steps: Int) -> Bool {
        for _ in 0..<steps {
            if focusedInfo().1 == name { return true }
            if focusedInfo().0 != "AXMenuItem" { return false }
            postKey(pid, 125)
            Thread.sleep(forTimeInterval: 0.09)
        }
        return focusedInfo().1 == name
    }
    func focusPower() -> Bool {
        if focusedInfo().1 == "Power" { return true }
        for _ in 0..<4 {
            postKey(pid, 125)
            Thread.sleep(forTimeInterval: 0.09)
            if focusedInfo().1 == "Power" { return true }
            if focusedInfo().0 != "AXMenuItem" { return false }
        }
        for _ in 0..<4 {
            postKey(pid, 126)
            Thread.sleep(forTimeInterval: 0.09)
            if focusedInfo().1 == "Power" { return true }
            if focusedInfo().0 != "AXMenuItem" { return false }
        }
        return focusedInfo().1 == "Power"
    }
    func waitForLabelChange(from last: String, _ seconds: Double) -> String? {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let now = currentLabel()
            if now != last && !now.isEmpty { return now }
            Thread.sleep(forTimeInterval: 0.03)
        } while Date() < deadline
        return nil
    }
    func setEffort(_ goal: String) -> Bool {
        var last = currentLabel()
        for _ in 0..<8 {
            if last == goal { return true }
            postKey(pid, 123)
            guard let now = waitForLabelChange(from: last, 0.4) else { break }
            last = now
        }
        for _ in 0..<8 {
            if last == goal { return true }
            postKey(pid, 124)
            guard let now = waitForLabelChange(from: last, 0.4) else { return false }
            last = now
        }
        return last == goal
    }

    let model = norm(p.model)
    let goal = model + " " + norm(p.effort)
    var lastError = "ChatGPT did not apply the selection. Try again."
    for _ in 1...3 {
        if currentLabel() == goal { return }
        guard openMenu() else {
            lastError = "ChatGPT did not show its model menu. Close any menus and retry."
            continue
        }
        if !currentLabel().hasPrefix(model + " ") {
            let openedDirectly = pressItem("Select model")
            guard openedDirectly || focusItem("Select model", steps: 5) else {
                escapeKey(pid)
                lastError = "ChatGPT did not show its model menu. Close any menus and retry."
                continue
            }
            if !openedDirectly { postKey(pid, 36) }
            let modelDeadline = Date().addingTimeInterval(2)
            while Date() < modelDeadline && menuItem(model) == nil {
                Thread.sleep(forTimeInterval: 0.08)
            }
            guard menuItem(model) != nil || waitFocusLeaves("Select model", 1.0) else {
                escapeKey(pid)
                lastError = "ChatGPT did not show its model menu. Close any menus and retry."
                continue
            }
            let selectedDirectly = pressItem(model)
            var found = selectedDirectly
            for _ in 0..<14 where !found {
                if focusedInfo().1 == model { found = true; break }
                if focusedInfo().0 != "AXMenuItem" { break }
                postKey(pid, 125)
                Thread.sleep(forTimeInterval: 0.09)
            }
            if !found {
                for _ in 0..<14 {
                    if focusedInfo().1 == model { found = true; break }
                    if focusedInfo().0 != "AXMenuItem" { break }
                    postKey(pid, 126)
                    Thread.sleep(forTimeInterval: 0.09)
                }
            }
            guard found else {
                escapeKey(pid)
                let open = menuItemsWalk()
                if open.contains(where: {$0.hasPrefix("GPT-")}) && !open.contains("Select model") {
                    throw SelectionError("Check the model name in Settings. ChatGPT did not offer " + p.model + ".")
                }
                lastError = "ChatGPT did not show its model menu. Close any menus and retry."
                continue
            }
            if !selectedDirectly { postKey(pid, 36) }
            guard waitFocusBack(2.0) || menuItem("Power") != nil else {
                escapeKey(pid)
                lastError = "ChatGPT did not show its model menu. Close any menus and retry."
                continue
            }
        }
        if focusedInfo().1 != "Power", let power = menuItem("Power") {
            _ = AXUIElementSetAttributeValue(power, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
        guard focusPower() else {
            escapeKey(pid)
            lastError = "The model menu lost focus. Check ChatGPT and retry."
            continue
        }
        guard isFrontmost(app), setEffort(goal) else {
            escapeKey(pid)
            lastError = "ChatGPT stayed on " + currentLabel() + ". Check available levels."
            continue
        }
        escapeKey(pid)
        Thread.sleep(forTimeInterval: 0.25)
        if currentLabel() == goal { return }
        lastError = "ChatGPT shows " + currentLabel() + "."
    }
    if lastError.hasPrefix("ChatGPT did not show its model menu") {
        throw SelectionError(topmostIsChat(pickerPoint, pid: pid)
            ? lastError
            : "Another window is covering the ChatGPT model picker. Move it and retry.")
    }
    throw SelectionError(lastError)
}

// MARK: - State

@MainActor final class Model: ObservableObject {
    @Published var presets: [Preset] { didSet { save() } }
    @Published var selected: Double = 0
    @Published var status = "Open a ChatGPT conversation, then choose a preset."
    @Published var busy = false
    init() {
        if let data = UserDefaults.standard.data(forKey: "presets"), let p = try? JSONDecoder().decode([Preset].self, from:data), p.count == 5 { presets = p } else { presets = defaults }
    }
    func save() { if let data = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(data, forKey:"presets") } }
    func apply() {
        let p = presets[Int(selected)]
        guard !p.model.trimmingCharacters(in:.whitespaces).isEmpty else { status = "Enter a model name in Settings first."; return }
        busy = true; status = "Selecting \(p.model) · \(p.effort)…"
        DispatchQueue.global(qos:.userInitiated).async {
            let result: String
            do { try selectPreset(p); result = "Selected \(p.model) · \(p.effort) in ChatGPT." }
            catch { result = error.localizedDescription }
            DispatchQueue.main.async { self.status = result; self.busy = false; NSApp.activate(ignoringOtherApps:true) }
        }
    }
}

// MARK: - Strip UI

struct SparkleFlow: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0/30.0)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                for i in 0..<24 {
                    let seed = Double(i) + 0.5
                    let drift = 12.0 + seed.truncatingRemainder(dividingBy: 5.0) * 5.0
                    let y = size.height * (0.18 + 0.64 * abs(sin(seed * 12.9898)))
                    let period = size.width + 24
                    let offset = (t * drift + seed * 53.0).truncatingRemainder(dividingBy: period)
                    let x = size.width + 12 - offset
                    let twinkle = 0.5 + 0.5 * sin(t * (1.6 + seed.truncatingRemainder(dividingBy: 2.4)) + seed * 7.0)
                    let r = 0.9 + 2.0 * twinkle
                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.2 + 0.6 * twinkle)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct PresetStrip: View {
    @ObservedObject var state: Model

    var body: some View {
        GeometryReader { geo in
            let total = max(geo.size.width, 1)
            let fraction = (state.selected + 0.5) / 5
            let fillFraction: CGFloat = Int(state.selected) == 4 ? 1.0 : fraction
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.gray.opacity(0.38))
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        LinearGradient(colors: [.blue, .indigo, .purple], startPoint: .leading, endPoint: .trailing)
                        if Int(state.selected) == 4 {
                            SparkleFlow()
                                .transition(.opacity)
                        }
                    }
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: g.size.width * fillFraction)
                    }
                }
                .clipShape(Capsule())
                ForEach(0..<5, id: \.self) { i in
                    let isSelected = Int(state.selected) == i
                    Circle()
                        .strokeBorder(.white.opacity(isSelected ? 1.0 : 0.6), lineWidth: 1.3)
                        .background(Circle().fill(.white.opacity(isSelected ? 0.95 : 0.1)))
                        .frame(width: 7, height: 7)
                        .shadow(color: .black.opacity(0.3), radius: 1)
                        .offset(x: total * ((CGFloat(i) + 0.5) / 5) - 3.5)
                }
                Capsule()
                    .fill(.white)
                    .frame(width: 3.5, height: 22)
                    .shadow(color: .white.opacity(0.85), radius: 2.5)
                    .offset(x: total * fraction - 1.75)
            }
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(stripGesture(total))
        }
        .frame(height: 34)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state.selected)
        .disabled(state.busy)
        .opacity(state.busy ? 0.55 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Model preset")
        .accessibilityValue("Preset \(Int(state.selected) + 1) of 5")
    }
    private func stripGesture(_ total: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                let idx = max(0, min(4, Int((g.location.x / total * 5).rounded(.down))))
                if Double(idx) != state.selected { state.selected = Double(idx) }
            }
            .onEnded { _ in
                if !state.busy { state.apply() }
            }
    }
}

struct ContentView: View {
    @ObservedObject var state: Model
    @State private var editing = false
    var body: some View {
        let p = state.presets[Int(state.selected)]
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Text("\(p.model) · \(p.effort == "Light" ? "Low" : p.effort) · ✦ \(p.score) · \(p.cost)")
                    .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Button { editing = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).accessibilityLabel("Settings")
            }
            PresetStrip(state: state)
            if state.status.hasPrefix("Could") || state.status.hasPrefix("Enable") || state.status.hasPrefix("Open") && state.status != "Open a ChatGPT conversation, then choose a preset." || state.status.hasPrefix("ChatGPT") || state.status.hasPrefix("Widen") || state.status.hasPrefix("Bring") || state.status.hasPrefix("Check") || state.status.hasPrefix("Another") || state.status.hasPrefix("The model") {
                Text(state.status).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(10).frame(width: 336)
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Presets").font(.headline); Spacer(); Button("Done") { editing = false } }
                ScrollView { VStack(spacing: 10) {
                    ForEach(state.presets.indices, id: \.self) { i in
                        VStack(alignment: .leading) {
                            Text("Preset \(i+1)").font(.caption.bold())
                            HStack { TextField("Model", text: $state.presets[i].model); Picker("Effort", selection: $state.presets[i].effort) { ForEach(["Light", "Medium", "High", "Extra High", "Max"], id: \.self) { Text($0) } }.labelsHidden().frame(width: 120) }
                            HStack { TextField("Intelligence", text: $state.presets[i].score); TextField("Cost per task", text: $state.presets[i].cost) }
                        }
                    }
                } }
                Button("Restore defaults") { state.presets = defaults }
            }.padding(18).frame(width: 400, height: 450)
        }
    }
}
@main struct ModelSliderApp: App {
    @StateObject private var state = Model()
    var body: some Scene { WindowGroup { ContentView(state:state) }.windowResizability(.contentSize) }
}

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

// Codex keeps a local list of models. The desktop picker uses spaces where
// some cache display names use a hyphen after the version number.
struct CachedModel: Decodable {
    struct Level: Decodable { let effort: String }
    let display_name: String
    let visibility: String?
    let supported_reasoning_levels: [Level]?
    var pickerName: String {
        display_name.replacingOccurrences(of: #"(?<=\d)-(?=[A-Za-z])"#, with: " ", options: .regularExpression)
    }
    var efforts: [String] {
        let names = ["low": "Light", "medium": "Medium", "high": "High", "xhigh": "Extra High", "max": "Max"]
        return (supported_reasoning_levels ?? []).compactMap { names[$0.effort] }
    }
}
struct ModelCache: Decodable { let models: [CachedModel] }
func readModelCache() -> [CachedModel] {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/models_cache.json")
    guard let data = try? Data(contentsOf: url), let cache = try? JSONDecoder().decode(ModelCache.self, from: data) else { return [] }
    return cache.models.filter { $0.visibility == "list" }
}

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
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success, let hit else { return false }
    var owner: pid_t = 0
    return AXUIElementGetPid(hit, &owner) == .success && owner == pid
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
func selectPreset(_ p: Preset) throws {
    guard AXIsProcessTrusted() else { throw SelectionError("Enable ModelSlider in System Settings > Privacy & Security > Accessibility, then retry.") }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").first else { throw SelectionError("Open ChatGPT first.") }
    let pid = app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.35)
    ensureFront(app)
    guard isFrontmost(app), let ref = attributeValue(root, kAXFocusedWindowAttribute) else {
        throw SelectionError("Bring the ChatGPT conversation into view and retry.")
    }
    let win = ref as! AXUIElement
    func ancestors(_ el: AXUIElement, levels: Int) -> [AXUIElement] {
        var out: [AXUIElement] = []
        var cur = el
        for _ in 0..<levels {
            guard let parent = attributeValue(cur, "AXParent") else { break }
            cur = parent as! AXUIElement
            out.append(cur)
        }
        return out
    }
    func find(_ seeds: [AXUIElement], matching: (String, String) -> Bool) -> AXUIElement? {
        var remaining = 600
        func visit(_ node: AXUIElement, _ depth: Int) -> AXUIElement? {
            guard remaining > 0 else { return nil }
            remaining -= 1
            let role = axString(node, "AXRole")
            let label = fullLabel(node)
            if matching(role, label) { return node }
            if depth >= 35 || role == "AXMenuBar" || label == "Chat history" { return nil }
            for child in axChildren(node).reversed() {
                if let found = visit(child, depth + 1) { return found }
            }
            return nil
        }
        for seed in seeds {
            if let found = visit(seed, 0) { return found }
        }
        return nil
    }
    func picker() -> AXUIElement? {
        find([win]) { $0 == "AXPopUpButton" && ($1.hasPrefix("GPT-") || $1.hasPrefix("Default ")) }
    }
    // The picker card is a group with a Cancel action. The focused element
    // can be the power control or a model row inside that group.
    func openCard() -> AXUIElement? {
        guard let focused = attributeValue(root, kAXFocusedUIElementAttribute) else { return nil }
        let el = focused as! AXUIElement
        for node in [el] + ancestors(el, levels: 6) {
            var names: CFArray?
            if AXUIElementCopyActionNames(node, &names) == .success,
               let actions = names as? [String], actions.contains(kAXCancelAction),
               fullLabel(node).hasPrefix("GPT-") { return node }
        }
        return nil
    }
    func waitCard() -> AXUIElement? {
        let end = ProcessInfo.processInfo.systemUptime + 0.7
        repeat {
            if let card = openCard() { return card }
            Thread.sleep(forTimeInterval: 0.025)
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }
    func click(_ element: AXUIElement) throws {
        let point = centered(element)
        guard isFrontmost(app), topmostIsChat(point, pid: pid) else {
            throw SelectionError("Could not reach the ChatGPT picker.")
        }
        moveMouse(point)
        pressMouse(point)
        Thread.sleep(forTimeInterval: 0.025)
        releaseMouse(point)
    }
    func waitControl(_ name: String, timeout: Double = 0.4) -> AXUIElement? {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        repeat {
            if let card = openCard(),
               let item = find([card], matching: {
                   $1 == name && ($0 == "AXMenuItem" || name == "Power")
               }), topmostIsChat(centered(item), pid: pid) { return item }
            Thread.sleep(forTimeInterval: 0.025)
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }
    let model = norm(p.model)
    let effort = norm(p.effort)
    let goal = model + " " + effort
    let levels = ["Light", "Medium", "High", "Extra High", "Max"]
    guard let target = levels.firstIndex(of: effort) else { throw SelectionError("Check the reasoning level in Settings.") }
    guard let initial = picker() else { throw SelectionError("Widen the ChatGPT window so the model picker is visible.") }
    func closeCard() {
        if let card = openCard() {
            _ = AXUIElementPerformAction(card, kAXCancelAction as CFString)
        }
    }
    defer { closeCard() }
    if fullLabel(initial) == goal { return }
    // Reuse an already open card. Toggling its picker would close it.
    if openCard() == nil {
        try click(initial)
        guard waitCard() != nil else { throw SelectionError("ChatGPT did not show the model picker.") }
    }
    if !fullLabel(initial).hasPrefix(model + " ") {
        var choice = waitControl(model, timeout: 0)
        if choice == nil {
            guard let select = waitControl("Select model", timeout: 0.15) else {
                throw SelectionError("ChatGPT did not show Select model.")
            }
            try click(select)
            choice = waitControl(model)
        }
        guard let choice else { throw SelectionError("ChatGPT did not offer " + model + ".") }
        guard AXUIElementPerformAction(choice, kAXPressAction as CFString) == .success else {
            throw SelectionError("ChatGPT could not select " + model + ".")
        }
        let end = ProcessInfo.processInfo.systemUptime + 1
        while !fullLabel(initial).hasPrefix(model + " ") && ProcessInfo.processInfo.systemUptime < end {
            Thread.sleep(forTimeInterval: 0.025)
        }
        guard fullLabel(initial).hasPrefix(model + " ") else {
            throw SelectionError("ChatGPT did not confirm " + model + ".")
        }
    }
    if fullLabel(initial) == goal { return }
    var power = waitControl("Power", timeout: 0.15)
    if power == nil {
        // A model list can still be open when the requested model was already
        // selected. Dismiss it before opening the power card again.
        closeCard()
        let end = ProcessInfo.processInfo.systemUptime + 0.3
        while openCard() != nil && ProcessInfo.processInfo.systemUptime < end {
            Thread.sleep(forTimeInterval: 0.025)
        }
        if openCard() == nil {
            guard let fresh = picker() else { throw SelectionError("ChatGPT did not show the model picker.") }
            try click(fresh)
            _ = waitCard()
        }
        power = waitControl("Power")
    }
    guard let power else { throw SelectionError("ChatGPT did not show the reasoning control.") }
    var pos = CGPoint.zero
    var size = CGSize.zero
    if let v = attributeValue(power, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &pos) }
    if let v = attributeValue(power, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &size) }
    guard size.width > 30, size.height > 0 else { throw SelectionError("ChatGPT did not show the reasoning slider.") }
    let inset = size.height / 2
    let point = CGPoint(x: pos.x + inset + (size.width - 2 * inset) * CGFloat(target) / CGFloat(levels.count - 1), y: pos.y + size.height / 2)
    guard isFrontmost(app), topmostIsChat(point, pid: pid) else { throw SelectionError("Could not reach the reasoning slider.") }
    moveMouse(point)
    pressMouse(point)
    Thread.sleep(forTimeInterval: 0.025)
    releaseMouse(point)
    let end = ProcessInfo.processInfo.systemUptime + 1
    while fullLabel(initial) != goal && ProcessInfo.processInfo.systemUptime < end {
        Thread.sleep(forTimeInterval: 0.025)
    }
    let actual = fullLabel(initial)
    guard actual == goal else { throw SelectionError("ChatGPT shows " + actual + ". Check available levels.") }
}

// MARK: - State

@MainActor final class Model: ObservableObject {
    @Published var presets: [Preset] { didSet { save() } }
    @Published var selected: Double = 0
    @Published var status = "Open a ChatGPT conversation, then choose a preset."
    @Published var busy = false
    @Published var availableModels: [CachedModel] = []
    func refreshModels() { availableModels = readModelCache() }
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
                            HStack {
                                Picker("Model", selection: $state.presets[i].model) {
                                    if !state.availableModels.contains(where: { $0.pickerName == state.presets[i].model }) {
                                        Text(state.presets[i].model + " (unavailable)").tag(state.presets[i].model)
                                    }
                                    ForEach(state.availableModels, id: \.pickerName) { model in
                                        Text(model.pickerName).tag(model.pickerName)
                                    }
                                }.labelsHidden()
                                Picker("Effort", selection: $state.presets[i].effort) {
                                    ForEach(["Light", "Medium", "High", "Extra High", "Max"], id: \.self) { Text($0 == "Light" ? "Low" : $0).tag($0) }
                                }.labelsHidden().frame(width: 120)
                            }
                            HStack { TextField("Intelligence", text: $state.presets[i].score); TextField("Cost per task", text: $state.presets[i].cost) }
                        }
                    }
                } }
                if state.availableModels.isEmpty {
                    Text("No local model list found. Open Codex to refresh it.").font(.caption).foregroundStyle(.secondary)
                }
                Button("Restore defaults") { state.presets = defaults }
            }.padding(18).frame(width: 400, height: 450).onAppear { state.refreshModels() }
        }
    }
}
@main struct ModelSliderApp: App {
    @StateObject private var state = Model()

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--accessibility-check"),
           arguments.indices.contains(index + 1) {
            let result = AXIsProcessTrusted() ? "granted" : "denied"
            do {
                try result.write(toFile: arguments[index + 1], atomically: true, encoding: .utf8)
                exit(0)
            } catch {
                exit(1)
            }
        }
        // Headless test path: --select <preset index> --result <file>. It runs
        // the same selection code the slider uses and reports the outcome.
        if let i = arguments.firstIndex(of: "--select"), arguments.indices.contains(i + 1),
           let r = arguments.firstIndex(of: "--result"), arguments.indices.contains(r + 1) {
            let resultPath = arguments[r + 1]
            DispatchQueue.global().async {
                Thread.sleep(forTimeInterval: 0.8)
                func report(_ text: String) -> Never {
                    try? text.write(toFile: resultPath, atomically: true, encoding: .utf8)
                    exit(0)
                }
                guard let idx = Int(arguments[i + 1]) else { report("ERROR: bad preset index") }
                guard let data = UserDefaults.standard.data(forKey: "presets"),
                      let presets = try? JSONDecoder().decode([Preset].self, from: data),
                      presets.indices.contains(idx) else { report("ERROR: no preset \(idx)") }
                do {
                    try selectPreset(presets[idx])
                    report("OK \(presets[idx].model) \(presets[idx].effort)")
                } catch {
                    report("ERROR: \(error.localizedDescription)")
                }
            }
        }
    }

    var body: some Scene { WindowGroup { ContentView(state:state) }.windowResizability(.contentSize) }
}

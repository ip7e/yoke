import AppKit
import Common

/// AeroSpace's PersistedWorld restores the tree after a clean quit, but not where floating windows were.
/// It also doesn't survive a force quit, a logout or a reboot. YokeLayout adds that on top of PersistedWorld.
struct YokeLayout: Codable, Sendable {
    let bootSessionId: String
    let world: PersistedWorld
    let windows: [SavedWindow]

    /// Window ids are only valid until the user logs out
    @MainActor var hasValidWindowIds: Bool {
        bootSessionId == currentBootSessionId && world.loginSessionId == currentLoginSessionId()
    }
}

struct SavedWindow: Codable, Sendable {
    let id: PersistedWindowId
    let bundleId: String?
    let title: String
    let floatingFrame: CGRect?
}

typealias WindowMatches = [PersistedWindowId: PersistedWindowId]

struct YokeLayoutMatch: Equatable {
    var byTitle: WindowMatches = [:]
    var byOrder: WindowMatches = [:]

    var all: WindowMatches { byTitle.merging(byOrder) { title, _ in title } }
}

/// Exact titles win. The rest of the app's windows are paired in the order they were created.
/// Title matches from `previous` are kept, because titles change while the user works
func matchWindows(saved: [SavedWindow], live: [SavedWindow], previous: WindowMatches = [:]) -> YokeLayoutMatch {
    let liveIds = live.map(\.id).toSet()
    var result = YokeLayoutMatch(byTitle: previous.filter { liveIds.contains($0.value) })
    var freeLive = live.sorted { $0.id.nativeId < $1.id.nativeId }
    freeLive.removeAll { window in result.byTitle.values.contains(window.id) }
    var freeSaved = saved.sorted { $0.id.nativeId < $1.id.nativeId }.filter { $0.bundleId != nil && result.byTitle[$0.id] == nil }

    freeSaved.removeAll { saved in
        guard !saved.title.isEmpty,
              let index = freeLive.firstIndex(where: { $0.bundleId == saved.bundleId && $0.title == saved.title })
        else { return false }
        result.byTitle[saved.id] = freeLive.remove(at: index).id
        return true
    }
    for saved in freeSaved {
        guard let index = freeLive.firstIndex(where: { $0.bundleId == saved.bundleId }) else { continue }
        result.byOrder[saved.id] = freeLive.remove(at: index).id
    }
    return result
}

@MainActor
final class YokeLayoutKeeper {
    static let shared = YokeLayoutKeeper()

    private enum State {
        case starting
        /// After login, apps reopen their windows one by one
        case waitingForWindows(YokeLayout, applied: YokeLayoutMatch, deadline: Date)
        case tracking
        /// Apps close their windows one by one. Don't record that
        case loggingOut
    }

    private static let waitForWindowsSeconds: TimeInterval = 300
    private static let fileUrl = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".config/yoke/\(isDebug ? "layout-debug" : "layout").json")

    private var state: State = .starting
    private var loaded: YokeLayout? = nil
    private var pendingUpdate: Task<Void, Never>? = nil
    private var lastSaved: Data? = nil
    private var titles: [PersistedWindowId: String] = [:]
    private var floatingFrames: [PersistedWindowId: CGRect] = [:]

    private init() {}

    // MARK: - Startup

    func load() -> PersistedWorld? {
        let hadWorld = FileManager.default.fileExists(atPath: persistedWorldUrl.path)
        let world = loadPersistedWorld()
        loaded = (try? Data(contentsOf: Self.fileUrl)).flatMap { try? JSONDecoder().decode(YokeLayout.self, from: $0) }
            .flatMap { $0.world.version == PersistedWorld.currentVersion ? $0 : nil }
        // Restoring may crash. Don't let it crash on every launch
        try? FileManager.default.removeItem(at: Self.fileUrl)
        let userDeclinedRestore = hadWorld && world == nil && loaded?.hasValidWindowIds == true
        if userDeclinedRestore { loaded = nil }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { YokeLayoutKeeper.shared.onLogout() }
        }
        return world
    }

    /// Must be called inside a session
    func restoreAtStartup() async throws -> Bool {
        guard let layout = loaded else {
            state = .tracking
            return false
        }
        loaded = nil
        if layout.hasValidWindowIds {
            try await layout.restore(Dictionary(uniqueKeysWithValues: layout.windows.map { ($0.id, $0.id) }), floatingFramesFor: nil)
            rememberFrames(layout)
            state = .tracking
        } else {
            let match = matchWindows(saved: layout.windows, live: try await liveWindows())
            try await layout.restore(match.all, floatingFramesFor: nil)
            state = .waitingForWindows(layout, applied: match, deadline: .now + Self.waitForWindowsSeconds)
            write(layout)
        }
        return true
    }

    // MARK: - Events

    func onRefresh() {
        if case .starting = state { return }
        if case .loggingOut = state { return }
        if pendingUpdate != nil { return }
        pendingUpdate = Task.startUnstructured { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            self.pendingUpdate = nil
            await self.update()
        }
    }

    func onUserChangedLayout() {
        switch state {
            case .waitingForWindows, .loggingOut: state = .tracking
            case .starting, .tracking: break
        }
    }

    private func onLogout() {
        if case .tracking = state {
            saveNow()
            state = .loggingOut
        }
    }

    /// Must be called before AeroSpace moves all windows to the center of the screen
    func beforeTermination(isDie: Bool) {
        // The tree may be broken during die. The last autosave is good enough
        if !isDie, case .tracking = state { saveNow() }
        state = .loggingOut
    }

    // MARK: - Update

    private func update() async {
        if isScreenLocked { return } // All windows look closed on the lock screen
        do {
            switch state {
                case .starting, .loggingOut: return
                case .waitingForWindows(let layout, let applied, let deadline):
                    try await restoreNewWindows(layout, applied, deadline)
                case .tracking:
                    try await refreshTitlesAndFrames()
                    if case .tracking = state, !isScreenLocked { save() }
            }
        } catch {}
    }

    private func restoreNewWindows(_ layout: YokeLayout, _ applied: YokeLayoutMatch, _ deadline: Date) async throws {
        let match = matchWindows(saved: layout.windows, live: try await liveWindows(), previous: applied.byTitle)
        guard case .waitingForWindows = state else { return }
        if match.all != applied.all {
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            let new = match.all.filter { applied.all[$0.key] != $0.value }.keys.toSet()
            try await runLightSession(.globalObserver("yokeLayout"), token) {
                guard case .waitingForWindows = state else { return }
                try await layout.restore(match.all, floatingFramesFor: new)
            }
        }
        guard case .waitingForWindows = state else { return }
        state = match.all.count == layout.windows.count || deadline < .now
            ? .tracking
            : .waitingForWindows(layout, applied: match, deadline: deadline)
    }

    private func refreshTitlesAndFrames() async throws {
        var titles: [PersistedWindowId: String] = [:]
        var frames: [PersistedWindowId: CGRect] = [:]
        for window in Self.workspaceWindows {
            guard let id = PersistedWindowId(window) else { continue }
            titles[id] = try await window.getTitle(.cancellable)
            if window.isFloating {
                let frame = window.isHiddenInCorner ? nil : try await window.getAxRect(.cancellable)?.cgRect
                // The window might get hidden while its frame was being read
                frames[id] = window.isHiddenInCorner ? floatingFrames[id] : frame ?? floatingFrames[id]
            }
        }
        self.titles = titles
        floatingFrames = frames
    }

    private func saveNow() {
        for window in MacWindow.allWindows where window.isFloating && !window.isHiddenInCorner {
            guard let id = PersistedWindowId(window), let rect = window.macApp.getAxRectForTermination(window.windowId) else { continue }
            floatingFrames[id] = rect.cgRect
        }
        save()
    }

    private func save() { write(snapshot()) }

    func snapshot() -> YokeLayout {
        YokeLayout(
            bootSessionId: currentBootSessionId,
            world: PersistedWorld(isDie: false),
            windows: Self.workspaceWindows.compactMap { window in
                PersistedWindowId(window).map {
                    SavedWindow(
                        id: $0,
                        bundleId: window.app.rawAppBundleId,
                        title: titles[$0] ?? "",
                        floatingFrame: window.isFloating ? floatingFrames[$0] : nil,
                    )
                }
            },
        )
    }

    private func write(_ layout: YokeLayout) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(layout), data != lastSaved else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.fileUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: Self.fileUrl, options: .atomic)
            // Window titles are private
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.fileUrl.path)
            lastSaved = data
        } catch {
            yokeLog("can't save layout: \(error.localizedDescription)")
        }
    }

    private func rememberFrames(_ layout: YokeLayout) {
        for window in layout.windows {
            titles[window.id] = window.title
            floatingFrames[window.id] = window.floatingFrame
        }
    }

    private func liveWindows() async throws -> [SavedWindow] {
        var result: [SavedWindow] = []
        for window in Self.workspaceWindows {
            guard let id = PersistedWindowId(window) else { continue }
            result.append(SavedWindow(id: id, bundleId: window.app.rawAppBundleId, title: try await window.getTitle(.cancellable), floatingFrame: nil))
        }
        return result
    }

    private static var workspaceWindows: [Window] { Workspace.all.flatMap(\.allLeafWindowsRecursive) }
}

extension YokeLayout {
    /// - Parameter floatingFramesFor: saved ids of the windows to move. nil means all
    @MainActor
    func restore(_ matches: WindowMatches, floatingFramesFor: Set<PersistedWindowId>?) async throws {
        try await world.replacingWindowIds(matches).restore()
        for saved in windows where floatingFramesFor?.contains(saved.id) != false {
            guard let frame = saved.floatingFrame,
                  let window = matches[saved.id]?.window, window.isFloating, !window.isHiddenInCorner,
                  globalUnsortedMonitorInfos.contains(where: { $0.rect.contains(frame.center) })
            else { continue }
            window.lastFloatingSize = frame.size
            window.setAxFrame(Point(x: frame.minX, y: frame.minY), frame.size)
        }
    }
}

// MARK: - Replacing window ids

extension PersistedWindowId {
    /// PersistedWorld.restore skips windows that don't exist
    fileprivate static let missing = PersistedWindowId(pid: -1, nativeId: 0)

    init(pid: pid_t, nativeId: UInt32) {
        self.pid = pid
        self.nativeId = nativeId
    }
}

extension PersistedWorld {
    func replacingWindowIds(_ matches: WindowMatches) -> PersistedWorld {
        PersistedWorld(self) { matches[$0] ?? .missing }
    }

    private init(_ other: PersistedWorld, _ replace: (PersistedWindowId) -> PersistedWindowId) {
        version = other.version
        loginSessionId = other.loginSessionId
        isDie = other.isDie
        monitors = other.monitors.map { PersistedMonitor($0, replace) }
    }
}

extension PersistedMonitor {
    fileprivate init(_ other: PersistedMonitor, _ replace: (PersistedWindowId) -> PersistedWindowId) {
        visibleWorkspace = other.visibleWorkspace
        topLeftCorner = other.topLeftCorner
        workspaces = other.workspaces.map { PersistedWorkspace($0, replace) }
    }
}

extension PersistedWorkspace {
    fileprivate init(_ other: PersistedWorkspace, _ replace: (PersistedWindowId) -> PersistedWindowId) {
        name = other.name
        rootTilingNode = PersistedContainer(other.rootTilingNode, replace)
        floatingWindows = other.floatingWindows.map { PersistedWindow($0, replace) }
        macosUnconventionalWindows = other.macosUnconventionalWindows.map { PersistedWindow($0, replace) }
        mostRecentWindowId = other.mostRecentWindowId.map(replace)
    }
}

extension PersistedContainer {
    fileprivate init(_ other: PersistedContainer, _ replace: (PersistedWindowId) -> PersistedWindowId) {
        children = other.children.map {
            switch $0 {
                case .container(let c): .container(PersistedContainer(c, replace))
                case .window(let w): .window(PersistedWindow(w, replace))
            }
        }
        childIndicesInMruOrder = other.childIndicesInMruOrder
        layout = other.layout
        orientation = other.orientation
        weight = other.weight
    }
}

extension PersistedWindow {
    fileprivate init(_ other: PersistedWindow, _ replace: (PersistedWindowId) -> PersistedWindowId) {
        id = replace(other.id)
        weight = other.weight
    }
}

// MARK: - System state

private let currentBootSessionId: String = {
    var size = 0
    guard unsafe sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0 else { return "" }
    var buffer = [UInt8](repeating: 0, count: size)
    guard unsafe sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
    return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
}()

@MainActor private var isScreenLocked: Bool {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == lockScreenAppBundleId ||
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
}

extension Rect {
    fileprivate var cgRect: CGRect { CGRect(x: topLeftX, y: topLeftY, width: width, height: height) }
}

extension CGRect {
    fileprivate var center: Point { Point(x: midX, y: midY) }
}

import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - Models

enum SafetyTier: String, CaseIterable, Equatable {
    case red    // Ghost / orphan / headless zombie -> safe to 1-click clean
    case yellow // Active local dev port / server -> stop on demand
    case green  // Core system / AI IDE / user whitelist -> protected

    var label: String {
        switch self {
        case .red: return "红灯 · 幽灵残留"
        case .yellow: return "黄灯 · 开发服务"
        case .green: return "绿灯 · 核心保护"
        }
    }

    var shortLabel: String {
        switch self {
        case .red: return "幽灵残留"
        case .yellow: return "开发端口"
        case .green: return "保护锁定"
        }
    }

    var sortOrder: Int {
        switch self {
        case .red: return 0
        case .yellow: return 1
        case .green: return 2
        }
    }

    var color: Color {
        switch self {
        case .red: return Color(red: 0.96, green: 0.34, blue: 0.30)
        case .yellow: return Color(red: 0.98, green: 0.72, blue: 0.22)
        case .green: return Color(red: 0.22, green: 0.86, blue: 0.54)
        }
    }
}

enum HunterFilter: String, CaseIterable, Identifiable {
    case actionable = "需关注"
    case portsOnly = "端口服务"
    case orphansOnly = "孤儿/无头"
    case protectedOnly = "绿灯保护"
    case all = "全部"

    var id: String { rawValue }
}

struct ProcessTarget: Identifiable, Equatable {
    let id: String
    let pid: Int32
    let ppid: Int32
    let port: Int?
    let bindHost: String?
    let processName: String
    let friendlyTitle: String
    let reason: String
    let commandLine: String
    let cwd: String?
    let memoryMB: Double
    let cpuPercent: Double
    let elapsed: String
    let tier: SafetyTier
    let isUserWhitelisted: Bool
    let isSystemCore: Bool

    var whitelistKey: String {
        if let p = port { return "port:\(p)" }
        return "cmd:\(processName.lowercased())"
    }

    var localURL: URL? {
        guard let port else { return nil }
        return URL(string: "http://127.0.0.1:\(port)")
    }
}

// MARK: - Shell Runner

enum HunterShell {
    static func run(_ path: String, args: [String], timeout: TimeInterval = 3.0) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return ""
        }
        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if proc.isRunning {
            proc.terminate()
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - Scanner & Store

@MainActor
final class PortHunterStore: ObservableObject {
    @Published var items: [ProcessTarget] = []
    @Published var filter: HunterFilter = .actionable
    @Published var searchText: String = ""
    @Published var isScanning: Bool = false
    @Published var bannerMessage: String? = nil
    @Published var bannerIsSuccess: Bool = true
    @Published var totalReclaimedMB: Double = 0
    @Published var totalCleanedCount: Int = 0
    @Published var lastScanAt: Date = Date()

    private let configDir: URL
    private let whitelistFile: URL
    private var userWhitelist: Set<String> = []
    private var scanTimer: Timer?
    private var demoServerProc: Process?

    var redItems: [ProcessTarget] { items.filter { $0.tier == .red } }
    var yellowItems: [ProcessTarget] { items.filter { $0.tier == .yellow } }
    var greenItems: [ProcessTarget] { items.filter { $0.tier == .green } }

    var actionableCount: Int { redItems.count + yellowItems.count }
    var reclaimableRedMB: Double { redItems.reduce(0) { $0 + $1.memoryMB } }

    var filteredItems: [ProcessTarget] {
        let base: [ProcessTarget]
        switch filter {
        case .actionable: base = items.filter { $0.tier == .red || $0.tier == .yellow }
        case .portsOnly: base = items.filter { $0.port != nil }
        case .orphansOnly: base = items.filter { $0.port == nil || $0.tier == .red }
        case .protectedOnly: base = items.filter { $0.tier == .green }
        case .all: base = items
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { item in
            item.friendlyTitle.lowercased().contains(q)
                || item.processName.lowercased().contains(q)
                || item.commandLine.lowercased().contains(q)
                || (item.cwd?.lowercased().contains(q) ?? false)
                || (item.port.map { String($0).contains(q) } ?? false)
        }
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.configDir = home.appendingPathComponent(".config/huixin-port-hunter", isDirectory: true)
        self.whitelistFile = configDir.appendingPathComponent("whitelist.json")
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        loadWhitelist()
        scanNow()
        startAutoRefresh()
    }

    private func startAutoRefresh() {
        scanTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scanNow(silent: true) }
        }
    }

    private func loadWhitelist() {
        guard let data = try? Data(contentsOf: whitelistFile),
              let arr = try? JSONDecoder().decode([String].self, from: data) else { return }
        userWhitelist = Set(arr)
    }

    private func saveWhitelist() {
        let sorted = Array(userWhitelist).sorted()
        if let data = try? JSONEncoder().encode(sorted) { try? data.write(to: whitelistFile) }
    }

    func toggleWhitelist(_ item: ProcessTarget) {
        let key = item.whitelistKey
        if userWhitelist.contains(key) {
            userWhitelist.remove(key)
            showBanner("已解除 \(item.friendlyTitle) 的绿灯锁定", success: true)
        } else {
            userWhitelist.insert(key)
            showBanner("已将 \(item.friendlyTitle) 加入绿灯保护白名单 🛡️", success: true)
        }
        saveWhitelist()
        scanNow(silent: true)
    }

    func scanNow(silent: Bool = false) {
        if !silent { isScanning = true }
        let wl = userWhitelist
        let myPid = ProcessInfo.processInfo.processIdentifier
        let userHomeName = FileManager.default.homeDirectoryForCurrentUser.lastPathComponent

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let results = Self.performScan(whitelist: wl, selfPid: myPid, userHomeName: userHomeName)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.items = results
                self.isScanning = false
                self.lastScanAt = Date()
            }
        }
    }

    private struct RawProc {
        let pid: Int32
        let ppid: Int32
        let cpu: Double
        let rssKB: Double
        let etime: String
        let comm: String
        let args: String
    }

    private nonisolated static func performScan(whitelist: Set<String>, selfPid: Int32, userHomeName: String) -> [ProcessTarget] {
        let psOut = HunterShell.run("/bin/ps", args: ["-axo", "pid=,ppid=,%cpu=,rss=,etime=,comm=,args="])
        var procMap: [Int32: RawProc] = [:]
        for line in psOut.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count >= 6,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let cpu = Double(parts[2]),
                  let rss = Double(parts[3]) else { continue }
            procMap[pid] = RawProc(
                pid: pid, ppid: ppid, cpu: cpu, rssKB: rss,
                etime: String(parts[4]), comm: String(parts[5]),
                args: parts.count >= 7 ? String(parts[6]) : String(parts[5])
            )
        }

        let lsofOut = HunterShell.run("/usr/sbin/lsof", args: ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"])
        var curPid: Int32 = 0
        struct PortHit: Hashable { let pid: Int32; let port: Int; let host: String }
        var seenPortPid = Set<String>()
        var portHits: [PortHit] = []

        for line in lsofOut.split(separator: "\n") {
            guard let prefix = line.first else { continue }
            let val = String(line.dropFirst())
            switch prefix {
            case "p": curPid = Int32(val) ?? 0
            case "n":
                guard curPid > 0, let colonIdx = val.lastIndex(of: ":") else { continue }
                let host = String(val[..<colonIdx])
                guard let port = Int(val[val.index(after: colonIdx)...]) else { continue }
                let dedup = "\(curPid):\(port)"
                if !seenPortPid.contains(dedup) {
                    seenPortPid.insert(dedup)
                    portHits.append(PortHit(pid: curPid, port: port, host: host))
                }
            default: break
            }
        }

        var targetPids = Set(portHits.map { $0.pid })
        for p in procMap.values where isCandidateOrphanOrGhost(p) { targetPids.insert(p.pid) }
        let cwdMap = resolveCWDs(pids: Array(targetPids.prefix(80)))

        var results: [ProcessTarget] = []
        var includedPids = Set<Int32>()

        for hit in portHits {
            guard hit.pid != selfPid, let p = procMap[hit.pid] else { continue }
            includedPids.insert(hit.pid)
            let cwd = cwdMap[hit.pid]
            let c = classifyProcess(proc: p, port: hit.port, cwd: cwd, whitelist: whitelist, userHomeName: userHomeName)
            results.append(ProcessTarget(
                id: "port-\(hit.pid)-\(hit.port)", pid: hit.pid, ppid: p.ppid,
                port: hit.port, bindHost: hit.host,
                processName: URL(fileURLWithPath: p.comm).lastPathComponent,
                friendlyTitle: c.title, reason: c.reason, commandLine: p.args, cwd: cwd,
                memoryMB: p.rssKB / 1024.0, cpuPercent: p.cpu, elapsed: p.etime,
                tier: c.tier, isUserWhitelisted: c.userWL, isSystemCore: c.sysCore
            ))
        }

        for p in procMap.values {
            guard p.pid != selfPid, !includedPids.contains(p.pid), isCandidateOrphanOrGhost(p) else { continue }
            let cwd = cwdMap[p.pid]
            let c = classifyProcess(proc: p, port: nil, cwd: cwd, whitelist: whitelist, userHomeName: userHomeName)
            if c.tier == .red || c.tier == .yellow {
                results.append(ProcessTarget(
                    id: "proc-\(p.pid)", pid: p.pid, ppid: p.ppid, port: nil, bindHost: nil,
                    processName: URL(fileURLWithPath: p.comm).lastPathComponent,
                    friendlyTitle: c.title, reason: c.reason, commandLine: p.args, cwd: cwd,
                    memoryMB: p.rssKB / 1024.0, cpuPercent: p.cpu, elapsed: p.etime,
                    tier: c.tier, isUserWhitelisted: c.userWL, isSystemCore: c.sysCore
                ))
            }
        }

        results.sort { a, b in
            if a.tier.sortOrder != b.tier.sortOrder { return a.tier.sortOrder < b.tier.sortOrder }
            if abs(a.memoryMB - b.memoryMB) > 5 { return a.memoryMB > b.memoryMB }
            return (a.port ?? 99999) < (b.port ?? 99999)
        }
        return results
    }

    private nonisolated static func resolveCWDs(pids: [Int32]) -> [Int32: String] {
        guard !pids.isEmpty else { return [:] }
        let pidCSV = pids.map(String.init).joined(separator: ",")
        let out = HunterShell.run("/usr/sbin/lsof", args: ["-a", "-d", "cwd", "-p", pidCSV, "-Fn"], timeout: 2.0)
        var map: [Int32: String] = [:]
        var curPid: Int32 = 0
        for line in out.split(separator: "\n") {
            if line.hasPrefix("p") { curPid = Int32(line.dropFirst()) ?? 0 }
            else if line.hasPrefix("n"), curPid > 0 { map[curPid] = String(line.dropFirst()) }
        }
        return map
    }

    private nonisolated static func isCandidateOrphanOrGhost(_ p: RawProc) -> Bool {
        let low = p.args.lowercased()
        if low.contains("huixinagentnotch") || low.contains("huixinvoiceink") || low.contains("huixinporthunter")
            || low.contains("huixindeskwidget") || low.contains("voice_worker.py") {
            return false
        }
        if (low.contains("chromium") || low.contains("chrome"))
            && (low.contains("--headless") || low.contains("playwright") || low.contains("puppeteer") || low.contains("/rod/user-data"))
            && !low.contains("--type=renderer") && !low.contains("--type=gpu") && !low.contains("--type=utility") {
            return true
        }
        if p.ppid == 1 && (low.contains("esbuild --service") || low.contains("/vite") || low.contains("next-server") || low.contains("uvicorn")) {
            return true
        }
        return false
    }

    private nonisolated static func classifyProcess(
        proc: RawProc,
        port: Int?,
        cwd: String?,
        whitelist: Set<String>,
        userHomeName: String
    ) -> (tier: SafetyTier, title: String, reason: String, userWL: Bool, sysCore: Bool) {
        let low = proc.args.lowercased()
        let baseName = URL(fileURLWithPath: proc.comm).lastPathComponent
        let lowName = baseName.lowercased()

        let wlPortKey = port.map { "port:\($0)" } ?? ""
        let wlCmdKey = "cmd:\(lowName)"
        let isUserWL = (!wlPortKey.isEmpty && whitelist.contains(wlPortKey)) || whitelist.contains(wlCmdKey)

        // Core macOS system daemons & common AI IDEs (Green)
        let coreSystemNames: Set<String> = [
            "rapportd", "controlcenter", "controlce", "mdnsresponder", "airplayxpchelper",
            "sharingd", "wechat", "weixin", "finder", "loginwindow", "launchd",
            "antigravity", "workbuddy", "cursor", "windsurf", "code",
            "clash", "mihomo", "surge", "tailscaled"
        ]
        if coreSystemNames.contains(lowName)
            || low.contains("antigravity.app")
            || low.contains("workbuddy.app")
            || low.contains("cursor.app")
            || low.contains("wechat.app")
            || low.contains("controlcenter.app")
            || low.contains("clash") {
            let pretty = lowName.contains("wechat") ? "微信本地服务"
                : lowName.contains("control") ? "macOS 控制中心 (AirPlay)"
                : lowName.contains("rapport") ? "macOS 接力与隔空投送"
                : low.contains("antigravity") ? "Antigravity 智能体引擎"
                : low.contains("workbuddy") ? "WorkBuddy 桌面中枢"
                : low.contains("cursor") ? "Cursor AI 编辑器"
                : baseName
            return (.green, pretty, "系统或核心 IDE 服务 · 默认锁定保护", false, true)
        }

        if isUserWL {
            let proj = inferProjectName(args: proc.args, cwd: cwd, fallback: baseName, userHomeName: userHomeName)
            return (.green, proj, "已加入你的绿灯保护白名单 🛡️", true, false)
        }

        // Red tier: headless automation zombies / orphaned servers / built-in safe sandbox port
        if (low.contains("chromium") || low.contains("chrome"))
            && (low.contains("--headless") || low.contains("playwright") || low.contains("puppeteer") || low.contains("/rod/user-data")) {
            return (.red, "无头自动化浏览器残留 (Playwright/Chromium)", String(format: "后台无头浏览器占位 · 占用 %.0f MB 内存", proc.rssKB / 1024.0), false, false)
        }
        if proc.ppid == 1 && (low.contains("esbuild --service") || low.contains("http.server") || low.contains("vite") || low.contains("next-server")) {
            let proj = inferProjectName(args: proc.args, cwd: cwd, fallback: baseName, userHomeName: userHomeName)
            return (.red, "\(proj) (孤儿服务)", "父进程已退出 (PPID=1)，疑似遗忘关闭的残留服务", false, false)
        }
        if port == 19888 || low.contains("huixin_port_hunter_demo") {
            return (.red, "模拟测试端口 (:19888)", "安全演示用临时服务 · 可放心体验一键清理", false, false)
        }

        // Yellow tier: active local dev servers
        let proj = inferProjectName(args: proc.args, cwd: cwd, fallback: baseName, userHomeName: userHomeName)
        let framework: String
        if low.contains("vite") { framework = "Vite 前端开发服务器" }
        else if low.contains("tsx") { framework = "TypeScript/Node 后端服务" }
        else if low.contains("next") { framework = "Next.js 开发服务器" }
        else if low.contains("uvicorn") || low.contains("fastapi") { framework = "FastAPI / Uvicorn 服务" }
        else if low.contains("python") { framework = "Python 本地服务" }
        else if low.contains("chrome") && low.contains("remote-debugging-port") { framework = "Chrome 远程调试端口" }
        else if low.contains("node") { framework = "Node.js 本地监听服务" }
        else { framework = "本地监听端口服务" }

        return (.yellow, proj, port != nil ? "\(framework) · 按需单点停止" : "\(framework) · 后台运行中", false, false)
    }

    private nonisolated static func inferProjectName(args: String, cwd: String?, fallback: String, userHomeName: String) -> String {
        for tok in args.split(separator: " ") {
            let s = String(tok)
            if s.contains("/Users/") && !s.contains("/Applications/") && !s.contains("/opt/homebrew/") {
                let comps = s.split(separator: "/").map(String.init)
                if let idx = comps.firstIndex(where: { $0 == "node_modules" || $0 == "src" || $0 == "dist" || $0 == "server" || $0 == "client" }), idx >= 1 {
                    if idx >= 2 && (comps[idx] == "client" || comps[idx] == "server") {
                        return "\(comps[idx - 1])/\(comps[idx])"
                    }
                    return comps[idx - 1]
                }
            }
        }
        if let cwd, !cwd.isEmpty, cwd != "/" {
            let folder = URL(fileURLWithPath: cwd).lastPathComponent
            if !folder.isEmpty && folder != userHomeName {
                return "\(folder) (\(fallback))"
            }
        }
        return fallback
    }

    // MARK: - Actions

    func stopItem(_ item: ProcessTarget, force: Bool = false) {
        guard item.tier != .green else {
            showBanner("绿灯保护项不可直接停止，如需操作请先取消保护", success: false)
            return
        }
        let rc = kill(item.pid, force ? SIGKILL : SIGTERM)
        if rc == 0 {
            totalReclaimedMB += item.memoryMB
            totalCleanedCount += 1
            NSSound(named: NSSound.Name("Pop"))?.play()
            showBanner(String(format: "已%@ %@ (PID %d)，释放约 %.0f MB 内存 ✓", force ? "强制结束" : "优雅停止", item.friendlyTitle, item.pid, item.memoryMB), success: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.scanNow(silent: true) }
        } else {
            showBanner("无法终止 PID \(item.pid)（可能已退出或需要更高权限）", success: false)
            scanNow(silent: true)
        }
    }

    func cleanAllRedGhosts() {
        let targets = redItems
        guard !targets.isEmpty else {
            showBanner("当前非常干净，没有检测到红灯幽灵残留 ✨", success: true)
            return
        }
        var freedMB: Double = 0
        var killed = 0
        for t in targets where kill(t.pid, SIGTERM) == 0 {
            freedMB += t.memoryMB
            killed += 1
        }
        totalReclaimedMB += freedMB
        totalCleanedCount += killed
        NSSound(named: NSSound.Name("Glass"))?.play()
        showBanner(String(format: "一键清理完成：优雅结束 %d 个幽灵进程，释放约 %.0f MB 内存 ✓", killed, freedMB), success: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.scanNow(silent: true) }
    }

    func spawnSafeDemoPort() {
        if let p = demoServerProc, p.isRunning {
            showBanner("模拟测试端口 :19888 已在运行中，可直接点右侧停止体验", success: true)
            scanNow()
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-c", "import http.server, socketserver; socketserver.TCPServer.allow_reuse_address=True; httpd=socketserver.TCPServer(('127.0.0.1', 19888), http.server.SimpleHTTPRequestHandler); httpd.serve_forever() # huixin_port_hunter_demo"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            self.demoServerProc = proc
            NSSound(named: NSSound.Name("Tink"))?.play()
            showBanner("已启动安全模拟幽灵端口 :19888，可放心测试一键清理 🧪", success: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.scanNow() }
        } catch {
            showBanner("无法启动模拟测试端口：\(error.localizedDescription)", success: false)
        }
    }

    func openInBrowser(_ item: ProcessTarget) { if let url = item.localURL { NSWorkspace.shared.open(url) } }
    func revealInFinder(_ item: ProcessTarget) { if let cwd = item.cwd { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd) } }
    func copyCommand(_ item: ProcessTarget) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.commandLine, forType: .string)
        showBanner("已复制完整命令行到剪贴板", success: true)
    }

    func showBanner(_ text: String, success: Bool) {
        bannerIsSuccess = success
        withAnimation(.easeOut(duration: 0.2)) { bannerMessage = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in
            if self?.bannerMessage == text {
                withAnimation(.easeOut(duration: 0.25)) { self?.bannerMessage = nil }
            }
        }
    }

    func cleanupDemoOnQuit() { if let p = demoServerProc, p.isRunning { p.terminate() } }
}

// MARK: - SwiftUI Popover

struct PortHunterPopoverView: View {
    @ObservedObject var store: PortHunterStore
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.shield.fill").font(.system(size: 16)).foregroundColor(Color(red: 0.24, green: 0.88, blue: 0.58))
                        Text("汇芯进程猎手 · 三色端口卫士").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    }
                    Text("磁盘清理姐妹篇 · 专清 AI 幽灵进程与遗忘端口").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.58))
                }
                Spacer()
                Button(action: { store.scanNow() }) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white.opacity(0.75))
                        .rotationEffect(.degrees(store.isScanning ? 360 : 0)).padding(7).background(Circle().fill(Color.white.opacity(0.08)))
                }.buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                tierCard(tier: .red, count: store.redItems.count, sub: String(format: "%.0f MB", store.reclaimableRedMB)) { store.filter = .orphansOnly }
                tierCard(tier: .yellow, count: store.yellowItems.count, sub: "按需启停") { store.filter = .portsOnly }
                tierCard(tier: .green, count: store.greenItems.count, sub: "锁死护航") { store.filter = .protectedOnly }
            }

            HStack(spacing: 8) {
                Button(action: { store.cleanAllRedGhosts() }) {
                    HStack(spacing: 6) {
                        Image(systemName: store.redItems.isEmpty ? "checkmark.shield.fill" : "sparkles").font(.system(size: 12, weight: .bold))
                        Text(store.redItems.isEmpty
                             ? "当前无红灯幽灵残留 · 非常干净"
                             : String(format: "一键清理 %d 个红灯幽灵（释放 %.0f MB）", store.redItems.count, store.reclaimableRedMB))
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundColor(store.redItems.isEmpty ? Color(red: 0.26, green: 0.90, blue: 0.58) : .white)
                    .frame(maxWidth: .infinity).padding(.vertical, 8.5)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(store.redItems.isEmpty ? Color(red: 0.14, green: 0.30, blue: 0.22).opacity(0.75) : Color(red: 0.88, green: 0.26, blue: 0.24)))
                }.buttonStyle(.plain)

                Button(action: { store.spawnSafeDemoPort() }) {
                    Image(systemName: "flask.fill").font(.system(size: 12)).foregroundColor(Color(red: 0.98, green: 0.76, blue: 0.32))
                        .frame(width: 34, height: 33).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
                }.buttonStyle(.plain).help("启动一个无害测试端口 :19888，用于安全体验一键清理")
            }

            if let banner = store.bannerMessage {
                HStack(spacing: 6) {
                    Image(systemName: store.bannerIsSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundColor(store.bannerIsSuccess ? Color(red: 0.26, green: 0.90, blue: 0.58) : Color(red: 0.98, green: 0.68, blue: 0.20))
                    Text(banner).font(.system(size: 10.8)).foregroundColor(.white.opacity(0.92)).lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 6.5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(store.bannerIsSuccess ? Color(red: 0.12, green: 0.30, blue: 0.22).opacity(0.8) : Color(red: 0.35, green: 0.22, blue: 0.08).opacity(0.8)))
            }

            VStack(spacing: 7) {
                HStack(spacing: 5) {
                    ForEach(HunterFilter.allCases) { f in
                        Button(action: { store.filter = f }) {
                            Text(f.rawValue).font(.system(size: 10.5, weight: store.filter == f ? .bold : .medium))
                                .foregroundColor(store.filter == f ? .black : .white.opacity(0.68))
                                .padding(.horizontal, 9).padding(.vertical, 4.5)
                                .background(Capsule().fill(store.filter == f ? Color.white : Color.white.opacity(0.07)))
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundColor(.white.opacity(0.45))
                    TextField("搜端口号（如 5173）、项目名或进程名…", text: $store.searchText).textFieldStyle(.plain).font(.system(size: 11.5)).foregroundColor(.white)
                    if !store.searchText.isEmpty {
                        Button(action: { store.searchText = "" }) { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundColor(.white.opacity(0.45)) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
            }

            ScrollView {
                VStack(spacing: 7) {
                    if store.filteredItems.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "sparkles").font(.system(size: 22)).foregroundColor(Color(red: 0.26, green: 0.88, blue: 0.56).opacity(0.8))
                            Text(store.filter == .actionable ? "后台清清爽爽，没有异常开发端口或幽灵进程" : "当前筛选条件下没有匹配项")
                                .font(.system(size: 11.5)).foregroundColor(.white.opacity(0.55))
                        }.frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else {
                        ForEach(store.filteredItems) { item in processRow(item) }
                    }
                }
            }.frame(height: 256)

            Divider().overlay(Color.white.opacity(0.1))

            HStack {
                if store.totalCleanedCount > 0 {
                    Text(String(format: "本次已清理 %d 项 · 释放 %.0f MB", store.totalCleanedCount, store.totalReclaimedMB))
                        .font(.system(size: 10.5)).foregroundColor(Color(red: 0.28, green: 0.90, blue: 0.58))
                } else {
                    Text("支持点击小锁图标，把常用端口加入永久绿灯保护白名单")
                        .font(.system(size: 10)).foregroundColor(.white.opacity(0.45))
                }
                Spacer()
                Button("退出", action: onQuit).font(.system(size: 11)).foregroundColor(.white.opacity(0.58)).buttonStyle(.plain)
            }
        }
        .padding(14).frame(width: 446).background(Color(red: 0.07, green: 0.08, blue: 0.11)).preferredColorScheme(.dark)
    }

    private func tierCard(tier: SafetyTier, count: Int, sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(tier.color).frame(width: 7, height: 7)
                    Text(tier.shortLabel).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.white.opacity(0.72))
                    Spacer()
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(count)").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundColor(.white)
                    Text(sub).font(.system(size: 9.5)).foregroundColor(tier.color.opacity(0.9)).lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tier.color.opacity(count > 0 ? 0.34 : 0.12), lineWidth: 0.9)))
        }.buttonStyle(.plain)
    }

    private func processRow(_ item: ProcessTarget) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 3).fill(item.tier.color).frame(width: 4, height: 34).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let port = item.port {
                            Text(":\(port)").font(.system(size: 11.5, weight: .heavy, design: .monospaced)).foregroundColor(.black)
                                .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(item.tier.color))
                        }
                        Text(item.friendlyTitle).font(.system(size: 12.2, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    }
                    Text(item.reason).font(.system(size: 10.5)).foregroundColor(.white.opacity(0.62)).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(String(format: "PID %d", item.pid))
                        Text(String(format: "内存 %.0f MB", item.memoryMB))
                        Text(String(format: "CPU %.1f%%", item.cpuPercent))
                        Text("运行 \(item.elapsed)")
                    }.font(.system(size: 9.5, design: .monospaced)).foregroundColor(.white.opacity(0.42))
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    if item.port != nil {
                        Button(action: { store.openInBrowser(item) }) {
                            Image(systemName: "safari").font(.system(size: 11)).foregroundColor(.white.opacity(0.75))
                                .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                    if item.cwd != nil {
                        Button(action: { store.revealInFinder(item) }) {
                            Image(systemName: "folder").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.72))
                                .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                    if !item.isSystemCore {
                        Button(action: { store.toggleWhitelist(item) }) {
                            Image(systemName: item.isUserWhitelisted ? "lock.shield.fill" : "lock.open").font(.system(size: 10.5))
                                .foregroundColor(item.isUserWhitelisted ? SafetyTier.green.color : .white.opacity(0.55))
                                .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                    if item.tier == .green {
                        Image(systemName: "checkmark.shield.fill").font(.system(size: 13)).foregroundColor(SafetyTier.green.color).frame(width: 44, height: 24)
                    } else {
                        Button(action: { store.stopItem(item, force: false) }) {
                            Text("停止").font(.system(size: 10.5, weight: .bold)).foregroundColor(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(item.tier == .red ? SafetyTier.red.color : Color.white.opacity(0.16)))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8.5)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(item.tier == .red ? 0.085 : 0.048)).overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(item.tier.color.opacity(item.tier == .red ? 0.35 : 0.12), lineWidth: 0.85)))
        .contextMenu {
            Button("复制完整启动命令") { store.copyCommand(item) }
            if item.port != nil { Button("在浏览器中打开") { store.openInBrowser(item) } }
            if item.tier != .green { Divider(); Button("强制结束 (SIGKILL)") { store.stopItem(item, force: true) } }
        }
    }
}

@MainActor
final class PortHunterDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var store: PortHunterStore!
    private var cancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if let icnsPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let icon = NSImage(contentsOfFile: icnsPath) {
            NSApp.applicationIconImage = icon
        }
        store = PortHunterStore()
        setupStatusBar()
        cancellable = store.$items.sink { [weak self] _ in self?.updateStatusBadge() }
    }

    func applicationWillTerminate(_ notification: Notification) { store.cleanupDemoOnQuit() }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBadge()
        if let btn = statusItem.button {
            btn.action = #selector(togglePopover)
            btn.target = self
            btn.toolTip = "汇芯进程猎手 · 点击查看活跃端口与幽灵进程"
        }
        popover = NSPopover()
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = NSHostingController(rootView: PortHunterPopoverView(store: store) { NSApp.terminate(nil) })
    }

    private func updateStatusBadge() {
        guard let btn = statusItem?.button else { return }
        let symbol = store.redItems.isEmpty ? "bolt.shield" : "bolt.shield.fill"
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "汇芯进程猎手")
        img?.isTemplate = true
        btn.image = img
        let count = store.actionableCount
        btn.title = count > 0 ? " \(count)" : ""
    }

    @objc private func togglePopover() {
        guard let btn = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            store.scanNow()
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = PortHunterDelegate()
    app.delegate = delegate
    app.run()
}

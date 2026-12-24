import SwiftUI
import AppKit
import Network

enum Mode: String, CaseIterable {
    case usb = "USB", raw = "RAW TCP", smb = "Windows"
}

struct Reply {
    let code: Int32
    let text: String

    var explanation: String {
        if text.contains("(-128)") { return "Вы отменили запрос прав администратора." }
        let lines = text.components(separatedBy: "execution error: ").last ?? text
        if let step = lines.components(separatedBy: .newlines).first(where: { $0.contains("HP M1132 •") }) {
            let detail = lines.components(separatedBy: .newlines).first { !$0.isEmpty && !$0.contains("HP M1132 •") }
            return [step, detail].compactMap { $0 }.joined(separator: "\n")
        }
        return lines.isEmpty ? "Не удалось выполнить команду (код \(code))." : lines
    }
}

enum Commands {
    static let bin = (Bundle.main.resourcePath ?? "") + "/Engine/bin/"
    static let driver = bin + "hp-m1132-printer-app"
    static let helper = bin + "hp-m1132-configure"
    static let log = NSHomeDirectory() + "/Library/Application Support/HP M1132 Driver/driver.log"
    static let queue = "HP_M1132_Native"

    // A worker drains the pipe while the child runs. Never block SwiftUI on I/O.
    static func run(_ path: String, _ args: [String], timeout: Double? = nil, secret: String? = nil) async -> Reply {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = args
                process.standardOutput = output
                process.standardError = output
                let input = Pipe()
                if secret != nil { process.standardInput = input }
                else { process.standardInput = FileHandle.nullDevice }
                do {
                    try process.run()
                    if let secret {
                        try? input.fileHandleForWriting.write(contentsOf: Data((secret + "\n").utf8))
                        try? input.fileHandleForWriting.close()
                    }
                    if let timeout {
                        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                            if process.isRunning { process.terminate() }
                        }
                    }
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: Reply(code: process.terminationStatus, text: text))
                } catch {
                    continuation.resume(returning: Reply(code: -1, text: error.localizedDescription))
                }
            }
        }
    }

    static func migrate() async -> Reply {
        // Only the pre-existing, named system job needs this one-time change.
        let jobs = await run("/usr/bin/lpstat", ["-o", queue], timeout: 5)
        if jobs.code == 0 && !jobs.text.isEmpty {
            return Reply(code: 75, text: "Дождитесь окончания печати.")
        }
        let script = """
        do shell script "set -e; /bin/launchctl disable system/com.alessia.hp-m1132-printer-app; /bin/launchctl bootout system/com.alessia.hp-m1132-printer-app || { /bin/launchctl enable system/com.alessia.hp-m1132-printer-app; exit 1; }" with administrator privileges
        """
        return await run("/usr/bin/osascript", ["-e", script])
    }

    static func tail() async -> String {
        let reply = await run("/usr/bin/tail", ["-n","100",log], timeout: 3)
        return reply.code == 0 ? reply.text : "Журнал пока пуст."
    }

    static func reason(_ detail: String) -> String? {
        let reasons = [
            ("(-128)", "Запрос отменён"),
            ("print-color-mode keyword", "Не удалось согласовать режим цвета"),
            ("Unable to connect one-way", "Проверьте адрес и порт RAW"),
            ("Unable to resolve RAW", "Сервер печати не найден"),
            ("RAW write failed", "Связь прервалась. Проверьте очередь перед повтором"),
            ("SMB: Check Windows username", "Проверьте логин и пароль Windows"),
            ("SMB: Cannot load", "Введите данные Windows заново"),
            ("SMB: SMB timed", "Проверьте очередь Windows перед повтором"),
            ("SMB:", "Проверьте доступ к принтеру Windows"),
            ("foo2zjs", "Ошибка преобразования страницы"),
            ("ZjStream job failed", "Не удалось передать задание"),
            ("active or non-terminal", "Дождитесь окончания печати"),
            ("did not open", "Служба печати не запустилась"),
            ("client-error-", "Проверьте параметры печати"),
            ("CUPS", "Проверьте очередь macOS")
        ]
        return reasons.first { detail.contains($0.0) }?.1
    }
}

// Keep the helper's stdin open only while the UI owns this print session.
// Its child PAPPL process is stopped by the helper when the pipe reaches EOF.
final class PrintSession {
    let process = Process()
    private let input = Pipe()

    func start(_ args: [String], password: String?) async -> Reply {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: Commands.helper)
                process.arguments = ["--session"] + args
                process.standardInput = input
                process.standardOutput = output
                process.standardError = output
                do {
                    try process.run()
                    if let password {
                        try input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
                    }
                    var result = Data()
                    let marker = Data("\nM1132_SESSION_READY\n".utf8)
                    while true {
                        let block = output.fileHandleForReading.availableData
                        if block.isEmpty { break }
                        result.append(block)
                        if result.suffix(marker.count) == marker {
                            continuation.resume(returning: Reply(code: 0, text: ""))
                            return
                        }
                    }
                    try? input.fileHandleForWriting.close()
                    process.waitUntilExit()
                    continuation.resume(returning: Reply(code: process.terminationStatus,
                        text: String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
                } catch {
                    try? input.fileHandleForWriting.close()
                    continuation.resume(returning: Reply(code: -1, text: error.localizedDescription))
                }
            }
        }
    }

    func close() { try? input.fileHandleForWriting.close() }

    func stop() async {
        close()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { [self] in
                process.waitUntilExit()
                done.resume()
            }
        }
    }
}

// Keep the connection alive through the macOS Local Network alert. This
// opens the selected endpoint without sending a print job or any payload.
@MainActor final class NetworkProbe {
    enum Result { case connected, denied, offline, cancelled }
    private var connection: NWConnection?
    private var continuation: CheckedContinuation<Result, Never>?
    private var timeout: Task<Void, Never>?
    private var waitingForAccess = false

    func cancel() { finish(.cancelled) }

    private func finish(_ result: Result) {
        timeout?.cancel()
        timeout = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        let completion = continuation
        continuation = nil
        completion?.resume(returning: result)
    }

    private func expire(after seconds: UInt64) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            catch { return }
            guard let self else { return }
            self.finish(self.waitingForAccess ? .denied : .offline)
        }
    }

    func check(_ host: String, _ port: String, onPermission: @escaping () -> Void) async -> Result {
        cancel()
        guard let number = UInt16(port), number > 0, let tcp = NWEndpoint.Port(rawValue: number)
            else { return .offline }
        waitingForAccess = false
        let conn = NWConnection(host: NWEndpoint.Host(host), port: tcp, using: .tcp)
        connection = conn
        return await withCheckedContinuation { completion in
            continuation = completion
            conn.stateUpdateHandler = { [weak self, weak conn] state in
                Task { @MainActor in
                    guard let self, let conn, self.connection === conn else { return }
                    switch state {
                    case .ready: self.finish(.connected)
                    case .cancelled: self.finish(.cancelled)
                    case .waiting(let error):
                        if conn.currentPath?.unsatisfiedReason == .localNetworkDenied ||
                            error == .posix(.EACCES) || error == .posix(.EPERM) {
                            if !self.waitingForAccess {
                                self.waitingForAccess = true
                                onPermission()
                                self.expire(after: 40)
                            }
                        }
                    case .failed(let error):
                        let denied = self.waitingForAccess || error == .posix(.EACCES) ||
                            error == .posix(.EPERM) || conn.currentPath?.unsatisfiedReason == .localNetworkDenied
                        self.finish(denied ? .denied : .offline)
                    default: break
                    }
                }
            }
            expire(after: 9)
            conn.start(queue: .main)
        }
    }
}

enum TestPrint {
    static func send(_ raster: String) async -> Reply {
        let idle = await Commands.run(Commands.helper, ["--check-idle"], timeout: 8)
        guard idle.code == 0 else {
            return Reply(code: 75, text: "Проверьте очередь. Пробная страница не отправлена.")
        }
        return await Commands.run(Commands.bin + "hp-m1132-queue-state", ["--test", raster], timeout: 60)
    }
}

@MainActor final class SetupModel: ObservableObject {
    @Published var mode: Mode = .raw {
        didSet {
            generation += 1
            probe.cancel()
            awaitingAccess = false
            accessBlocked = false
            offline = false
            if !committing { busy = false }
            failed = false
            message = ""
        }
    }
    @Published var host = ""
    @Published var port = "9100"
    @Published var server = ""
    @Published var share = ""
    @Published var login = ""
    @Published var password = ""
    @Published var guest = false
    @Published var devices: [String] = []
    @Published var selected = ""
    @Published var busy = false
    @Published var committing = false
    @Published var offline = false
    @Published var awaitingAccess = false
    @Published var accessBlocked = false
    private let probe = NetworkProbe()
    private var configureOffline = false
    private var lastTest: TimeInterval = -.infinity
    var offlinePort: String { mode == .smb ? "445" : port }
    @Published var migration = false
    @Published var offerSession = false
    private var useSession = false
    private var registrationError = ""
    private var queueMissing = true
    private var session: PrintSession?
    private var sessionRunning: Bool { session?.process.isRunning == true }
    @Published var failed = false
    @Published var ready = false
    @Published var message = ""
    @Published var details = ""
    @Published var report = ""
    @Published var status = "Проверка…"
    private var generation = 0
    private var pending = [String]()

    init() {
        let prefs = UserDefaults.standard
        host = prefs.string(forKey: "host") ?? ""
        port = prefs.string(forKey: "port") ?? "9100"
        server = prefs.string(forKey: "server") ?? ""
        share = prefs.string(forKey: "share") ?? ""
        mode = Mode(rawValue: prefs.string(forKey: "mode") ?? "") ?? .raw
    }

    var endpoint: (uri: String, target: String, port: String)? {
        let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, port.utf8.count <= 5, port.utf8.allSatisfy({ (48...57).contains($0) }),
              let n = UInt16(port), n > 0 else { return nil }
        let name = address.hasPrefix("[") && address.hasSuffix("]") ? String(address.dropFirst().dropLast()) : address
        return ("m1132raw://\(address):\(n)", name, String(n))
    }

    func loadStatus() async {
        let token = generation
        let queue = await Commands.run(Commands.bin + "hp-m1132-queue-state", [], timeout: 5)
        let agent = await Commands.run("/bin/launchctl", ["print","gui/\(getuid())/com.alessia.hp-m1132.agent"], timeout: 4)
        let service = await Commands.run("/usr/bin/nc", ["-z","-G","2","localhost","8132"], timeout: 3)
        guard token == generation else { return }
        queueMissing = queue.text == "missing" || queue.code != 0
        ready = queue.text == "enabled" && (agent.code == 0 || sessionRunning) && service.code == 0
        if ready { status = sessionRunning ? "Печать при открытом приложении" : "Очередь готова" }
        else if queue.text == "paused" { status = "Очередь приостановлена" }
        else if queue.code != 0 { status = "Ошибка очереди"; details = queue.text }
        else if agent.code == 0 && service.code != 0 { status = "Служба недоступна" }
        else { status = "Требуется настройка" }
    }

    func diagnostics() async {
        await loadStatus()
        let info: Reply
        if queueMissing {
            info = Reply(code: 0, text: "Очередь macOS пока недоступна.")
        } else {
            info = await Commands.run("/usr/bin/lpstat", ["-p", Commands.queue, "-o", Commands.queue], timeout: 5)
        }
        let log = await Commands.tail()
        let startup = await Commands.run("/usr/bin/tail", ["-n","8", (Commands.log as NSString).deletingLastPathComponent + "/agent.log"], timeout: 3)
        let lastJob = log.components(separatedBy: "Validate-Job").last ?? log
        let reason = Commands.reason(lastJob) ?? ""
        report = ["HP M1132 Driver  ·  \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")",
                  status, registrationError, details, reason, info.text, startup.code == 0 ? startup.text : "", log].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    func fail(_ reason: String) {
        busy = false
        failed = true
        details = reason
        message = Commands.reason(reason) ?? String(reason.prefix(110))
    }

    func cancelCheck() {
        generation += 1
        probe.cancel()
        awaitingAccess = false
        busy = false
        message = ""
    }

    private func checkNetwork(_ target: String, _ port: String, args: [String], token: Int) async {
        let outcome = await probe.check(target, port) { [weak self] in
            self?.awaitingAccess = true
            self?.message = "Разрешите доступ к локальной сети"
        }
        guard token == generation else { return }
        awaitingAccess = false
        pending = args
        configureOffline = false
        switch outcome {
        case .connected: configure(args)
        case .denied:
            accessBlocked = true
            fail("Откройте доступ к локальной сети и повторите настройку")
        case .offline: configureOffline = true; busy = false; message = ""; offline = true
        case .cancelled: busy = false; message = ""
        }
    }

    func submit() {
        guard !busy else { return }
        generation += 1
        failed = false
        details = ""
        accessBlocked = false
        switch mode {
        case .usb:
            configure(selected.isEmpty ? ["--list-usb"] : [selected, "USB Direct"])
        case .smb:
            let computer = server.trimmingCharacters(in: .whitespacesAndNewlines)
            let printer = share.trimmingCharacters(in: .whitespacesAndNewlines)
            let account = guest ? "" : login.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !computer.isEmpty, !printer.isEmpty, guest || (!account.isEmpty && !password.isEmpty) else {
                fail("Заполните данные Windows или выберите гостевой вход")
                return
            }
            guard guest || (password.utf8.count < 1023 && password.rangeOfCharacter(from: .newlines) == nil) else {
                fail("Проверьте пароль Windows"); return
            }
            let target = computer.hasPrefix("[") && computer.hasSuffix("]") ? String(computer.dropFirst().dropLast()) : computer
            let token = generation
            busy = true
            message = "Проверяю соединение…"
            Task {
                let check = await Commands.run(Commands.driver, ["--check-smb",computer,printer], timeout: 3)
                guard token == generation else { return }
                guard check.code == 0 else { fail("Проверьте сервер и имя общего принтера"); return }
                await checkNetwork(target,"445",args: ["windows-smb","Windows SMB",computer,printer,account], token: token)
            }
        case .raw:
            guard !host.isEmpty else { fail("Введите IP-адрес или имя сервера"); return }
            guard let ep = endpoint else { fail("Укажите порт от 1 до 65535"); return }
            busy = true
            message = "Проверяю соединение…"
            let token = generation
            Task {
                let valid = await Commands.run(Commands.driver, ["--check-raw",ep.uri], timeout: 3)
                guard token == generation else { return }
                guard valid.code == 0 else {
                    fail(valid.code == 64 ? "Проверьте адрес. IPv6 вводите как [fd00::1]." : valid.explanation)
                    return
                }
                await checkNetwork(ep.target,ep.port,args: [ep.uri, "RAW print server"], token: token)
            }
        }
    }

    func open() async {
        await loadStatus()
        guard !busy, !ready, !queueMissing, UserDefaults.standard.bool(forKey: "printInApp") else { return }
        let agent = await Commands.run("/bin/launchctl", ["print", "gui/\(getuid())/com.alessia.hp-m1132.agent"], timeout: 3)
        guard !busy, agent.code != 0 else { return }
        useSession = true
        configure(["--resume"])
    }

    func chooseSession() {
        useSession = true
        configure(pending)
    }

    private func runSetup(_ original: [String], scan: Bool) async -> Reply {
        let skip = configureOffline && (original.first == "windows-smb" || original.first?.hasPrefix("m1132raw://") == true)
        let args = skip ? ["--offline"] + original : original
        let secret = mode == .smb && !guest && original.first == "windows-smb" ? password : nil
        guard useSession else { return await Commands.run(Commands.helper, args, secret: secret) }
        if let prior = session, prior.process.isRunning {
            let idle = await Commands.run(Commands.helper, ["--check-idle"], timeout: 8)
            guard idle.code == 0 else { return Reply(code: 75, text: "Дождитесь окончания печати") }
            await prior.stop()
            session = nil
        }
        let next = PrintSession()
        let result = await next.start(args, password: secret)
        if result.code == 0 && !scan {
            session = next
            next.process.terminationHandler = { [weak self] task in
                Task { @MainActor in
                    guard let self, self.session?.process === task, !self.committing else { return }
                    self.ready = false
                    self.status = "Служба остановлена"
                }
            }
        } else if result.code != 0 {
            useSession = false
        }
        return result
    }

    func retry(migrate: Bool = false) { configure(pending, migrate: migrate) }

    private func configure(_ args: [String], migrate: Bool = false) {
        pending = args
        let scan = args.first == "--list-usb"
        committing = true
        busy = true
        message = scan ? "Ищу принтер…" : "Настраиваю очередь…"
        Task {
            defer { committing = false; busy = false }
            if migrate {
                let move = await Commands.migrate()
                guard move.code == 0 else { fail(move.explanation); return }
            }
            let result = await runSetup(args, scan: scan)
            if result.code == 82 {
                accessBlocked = true
                fail("Проверьте доступ службы к локальной сети и адрес сервера")
                details = result.text
                await loadStatus()
                return
            }
            if result.code == 81 {
                registrationError = result.text
                message = ""
                offerSession = true
                return
            }
            if result.code == 80 { message = ""; migration = true; return }
            password = ""
            guard result.code == 0 else {
                fail(result.explanation); details = result.text
                await loadStatus()
                return
            }
            if scan {
                devices = result.text.components(separatedBy: .newlines).filter { $0.hasPrefix("usb://") }
                selected = devices.first ?? ""
                if selected.isEmpty { fail("Принтер не найден. Проверьте USB-кабель") }
                else { message = "" }
                return
            }
            let prefs = UserDefaults.standard
            prefs.set(useSession, forKey: "printInApp")
            if args.first == "--resume" {
                await loadStatus()
                message = ""
                return
            }
            prefs.set(mode.rawValue, forKey: "mode")
            if mode == .raw {
                prefs.set(host, forKey: "host")
                prefs.set(port, forKey: "port")
            } else if mode == .smb {
                prefs.set(server, forKey: "server")
                prefs.set(share, forKey: "share")
            }
            await loadStatus()
            message = ready ? (sessionRunning ? "Оставьте приложение открытым" : "Настройки сохранены") : status
        }
    }

    func printTest() {
        guard ready, !busy, !accessBlocked else { return }
        guard ProcessInfo.processInfo.systemUptime - lastTest >= 5 else {
            message = "Страница уже отправлена"
            return
        }
        generation += 1
        committing = true
        busy = true
        failed = false
        message = "Отправляю страницу…"
        Task {
            defer { committing = false; busy = false }
            guard let page = Bundle.main.path(forResource: "TestPage", ofType: "pwg") else {
                fail("Не найден файл пробной страницы"); return
            }
            let result = await TestPrint.send(page)
            lastTest = ProcessInfo.processInfo.systemUptime
            guard result.code == 0, let id = Int(result.text) else {
                fail(result.text.isEmpty ? "Проверьте очередь перед повтором" : result.explanation)
                return
            }
            details = "HP M1132 Test · #\(id)"
            message = "Задание №\(id) принято"
            // A device connection error can be transient. Follow this job
            // only and never resubmit on timeout or a missing log entry.
            for _ in 0..<12 {
                let log = await Commands.tail()
                let lines = log.components(separatedBy: .newlines).filter { $0.contains("[Job \(id)]") }
                if let line = lines.last(where: { $0.contains("Completed,") || $0.contains("Aborted") || $0.contains("Canceled") || $0.contains("ZjStream job failed") }) {
                    if line.contains("Completed,") { message = "Передано на печать" }
                    else { fail(Commands.reason(lines.joined(separator: "\n")) ?? "Задание не выполнено") }
                    return
                }
                try? await Task.sleep(nanoseconds: 550_000_000)
            }
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @State private var showReport = false
    private var scan: Bool { model.mode == .usb && model.selected.isEmpty }

    @ViewBuilder private var fields: some View {
        switch model.mode {
        case .usb:
            HStack(spacing: 10) {
                Image(systemName: "cable.connector").font(.title2).foregroundStyle(.secondary)
                if model.devices.isEmpty {
                    Text("Подключите принтер по USB").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Picker("Принтер", selection: $model.selected) {
                        ForEach(model.devices, id: \.self) { Text($0.removingPercentEncoding ?? $0).tag($0) }
                    }.labelsHidden().lineLimit(1)
                    Button { model.selected = ""; model.submit() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Повторить поиск")
                }
            }
        case .raw:
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Сервер").font(.callout).foregroundStyle(.secondary)
                    TextField("IP-адрес или имя", text: $model.host).accessibilityLabel("Адрес сервера")
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Порт").font(.callout).foregroundStyle(.secondary)
                    TextField("9100", text: $model.port).monospacedDigit().accessibilityLabel("TCP-порт")
                }.frame(width: 82)
            }
        case .smb:
            HStack {
                TextField("Сервер", text: $model.server)
                TextField("Общий принтер", text: $model.share)
            }
            if !model.guest {
                HStack {
                    TextField("Пользователь", text: $model.login)
                    SecureField("Пароль", text: $model.password)
                }
            }
            Toggle("Гостевой вход", isOn: $model.guest).font(.callout)
                .onChange(of: model.guest) { _ in model.password = "" }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
                    .frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("HP LaserJet M1132").font(.system(size: 19, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(model.ready ? Color.green : Color.secondary.opacity(0.55)).frame(width: 7, height: 7)
                        Text(model.status).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { showReport = true } label: {
                    Image(systemName: "waveform.path.ecg").frame(width: 22, height: 20)
                }.buttonStyle(.borderless).help("Диагностика и журнал").accessibilityLabel("Диагностика и журнал")
            }
            Picker("Подключение", selection: $model.mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).disabled(model.committing)
            VStack(alignment: .leading, spacing: 10) { fields }
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.15)))
                .disabled(model.busy)
            if !model.message.isEmpty {
                HStack(spacing: 8) {
                    if model.busy { ProgressView().controlSize(.small) }
                    else { Image(systemName: model.failed ? "exclamationmark.triangle.fill" : "checkmark.circle")
                            .foregroundColor(model.failed ? .orange : .green) }
                    Text(model.message).font(.callout).lineLimit(2).help(model.message)
                    if model.awaitingAccess || model.accessBlocked {
                        Spacer()
                        Button("Настройки") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                                NSWorkspace.shared.open(url)
                            }
                        }.buttonStyle(.link)
                        if model.awaitingAccess { Button("Отмена") { model.cancelCheck() }.buttonStyle(.link) }
                    } else if model.failed {
                        Spacer()
                        Button("Детали") { showReport = true }.buttonStyle(.link)
                    }
                }
            }
            Divider()
            HStack {
                Button { model.printTest() } label: {
                    Label("Пробная страница", systemImage: "doc.text")
                }.help("Напечатать тестовую страницу").disabled(!model.ready || model.busy || model.accessBlocked)
                Spacer()
                Button(scan ? "Найти принтер" : "Настроить") { model.submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(model.busy)
            }.controlSize(.large)
        }
        .padding(22).frame(width: 460)
        .alert("Порт \(model.offlinePort) недоступен", isPresented: $model.offline) {
            Button("Отмена", role: .cancel) {}
            Button("Настроить всё равно") { model.retry() }
        }
        .alert("Не удалось запустить фоновую службу", isPresented: $model.offerSession) {
            Button("Отмена", role: .cancel) {
                model.password = ""
                model.fail("Регистрация службы не удалась")
            }
            Button("Печатать в приложении") { model.chooseSession() }
        } message: {
            Text("Печать будет доступна, пока приложение открыто. Окно можно свернуть.")
        }
        .alert("Перейти на новую версию?", isPresented: $model.migration) {
            Button("Отмена", role: .cancel) { model.password = "" }
            Button("Продолжить") { model.retry(migrate: true) }
        } message: {
            Text("Старая служба будет отключена для всех пользователей Mac. Дождитесь окончания печати. Для перехода нужны права администратора.")
        }
        .sheet(isPresented: $showReport) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Диагностика").font(.title3.bold())
                    Spacer()
                    Button { Task { await model.diagnostics() } } label: { Image(systemName: "arrow.clockwise") }
                        .help("Обновить")
                }
                ScrollView {
                    Text(model.report.isEmpty ? "Проверяю очередь…" : model.report)
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }.background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                HStack {
                    Button("Скопировать") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.report, forType: .string)
                    }.disabled(model.report.isEmpty)
                    Spacer()
                    Button("Готово") { showReport = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 610, height: 440).task { await model.diagnostics() }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var saving = false
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        saving ? .terminateCancel : .terminateNow
    }
}

@main
struct DriverApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = SetupModel()
    private let args = CommandLine.arguments

    var body: some Scene {
        Window("HP M1132 Driver", id: "setup") {
            SetupView(model: model)
            .onAppear {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
            .onChange(of: model.committing) { saving in
                delegate.saving = saving
                NSApp.keyWindow?.standardWindowButton(.closeButton)?.isEnabled = !saving
            }
            .task {
                if args.dropFirst().first == "--self-test" { await exerciseUI() }
                else { await model.open() }
            }
        }
        .windowResizability(.contentSize)
    }

    @MainActor private func findField(_ view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for child in view.subviews {
            if let field = findField(child) { return field }
        }
        return nil
    }

    // Exercise live SwiftUI bindings and the native editor when available.
    @MainActor private func exerciseUI() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView else { exit(2) }
        let address = "192.168.77.200"
        var typed = 0
        for _ in 0..<10 {
            for next in [Mode.raw, .smb, .usb] {
                model.mode = next
                try? await Task.sleep(nanoseconds: 25_000_000)
                view.layoutSubtreeIfNeeded()
                guard model.mode == next && !model.busy else { exit(3) }
                if next == .raw {
                    if let field = findField(view), window.makeFirstResponder(field),
                       let editor = field.currentEditor() as? NSTextView {
                        editor.selectAll(nil)
                        for char in address {
                            editor.insertText(String(char), replacementRange: editor.selectedRange())
                            typed += 1
                        }
                        guard editor.string == address else { exit(4) }
                        window.makeFirstResponder(nil)
                    } else {
                        model.host = ""
                        for char in address { model.host.append(char) }
                    }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    guard model.host == address else { exit(5) }
                }
            }
        }
        guard model.host == address, !model.committing else { exit(6) }
        model.mode = .raw
        for bad in ["0","65536","1.5","-1","", " 80"] {
            model.port = bad
            guard model.endpoint == nil else { exit(8) }
        }
        model.port = "19100"
        guard model.endpoint?.uri == "m1132raw://192.168.77.200:19100" else { exit(9) }
        model.host = "[fd00::1]"
        guard model.endpoint?.target == "fd00::1", model.endpoint?.port == "19100" else { exit(10) }
        model.mode = .smb
        model.submit()
        guard model.failed && !model.busy else { exit(7) }
        print("SwiftUI smoke: 30 mode changes, address retained, \(typed) field editor characters, invalid SMB blocked")
        exit(0)
    }
}

import SwiftUI
import AppKit

enum Mode: String, CaseIterable {
    case usb = "USB", raw = "RAW 9100", smb = "Windows (SMB)"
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
    static let driver = "/Library/PrinterApplications/HP-M1132/bin/hp-m1132-printer-app"
    static let helper = "/Library/PrinterApplications/HP-M1132/bin/hp-m1132-configure"

    // A worker drains the pipe while the child runs. Never block SwiftUI on I/O.
    static func run(_ path: String, _ args: [String], timeout: Double? = nil) async -> Reply {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = args
                process.standardOutput = output
                process.standardError = output
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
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

    // Only the system authorization request uses osascript. Each argument
    // is quoted by the script. The Windows password is handled separately.
    static func authorize(_ args: [String]) async -> Reply {
        let script = """
        on run argv
          set cmd to quoted form of (item 1 of argv)
          repeat with i from 2 to (count of argv)
            set cmd to cmd & space & quoted form of (item i of argv)
          end repeat
          return do shell script cmd with administrator privileges
        end run
        """
        return await run("/usr/bin/osascript", ["-e", script, helper] + args)
    }
}

@MainActor final class SetupModel: ObservableObject {
    @Published var mode: Mode = .usb {
        didSet {
            generation += 1
            busy = false
            offline = false
            clearMessage()
        }
    }
    @Published var host = "192.168.1.1"
    @Published var server = ""
    @Published var share = ""
    @Published var login = ""
    @Published var guest = false
    @Published var devices: [String] = []
    @Published var selected = ""
    @Published var busy = false
    @Published var committing = false
    @Published var offline = false
    @Published var message = ""
    @Published var failed = false
    @Published var ready = false
    private var generation = 0
    private var pending = [String]()

    func clearMessage() {
        failed = false
        ready = false
        message = ""
    }

    func fail(_ reason: String) {
        busy = false
        failed = true
        ready = false
        message = reason
    }

    func scan() {
        guard !busy else { return }
        clearMessage()
        busy = true
        message = "Поиск принтеров USB…"
        generation += 1
        let token = generation
        Task {
            let reply = await Commands.authorize(["--list-usb"])
            guard token == generation else { return }
            busy = false
            devices = []
            selected = ""
            guard reply.code == 0 else { fail(reply.explanation); return }
            let paths = reply.text.components(separatedBy: .newlines).filter { $0.hasPrefix("usb://") }
            devices = paths.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            guard let first = devices.first else {
                fail("HP M1132 не найден. Проверьте питание и USB-кабель.")
                return
            }
            selected = first
            message = "Принтер найден. Нажмите «Настроить»."
        }
    }

    func submit() {
        guard !busy else { return }
        clearMessage()
        switch mode {
        case .usb:
            if selected.isEmpty { scan() }
            else { configure([selected, "USB Direct"]) }
        case .smb:
            let computer = server.trimmingCharacters(in: .whitespacesAndNewlines)
            let printer = share.trimmingCharacters(in: .whitespacesAndNewlines)
            let account = guest ? "" : login.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !computer.isEmpty, !printer.isEmpty, guest || !account.isEmpty else {
                fail("Укажите сервер, общий принтер и пользователя либо выберите «Без входа».")
                return
            }
            configure(["windows-smb","Windows SMB",computer,printer,account])
        case .raw:
            let address = host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !address.isEmpty else { fail("Введите IP-адрес или имя сервера."); return }
            let uri = "m1132raw://\(address):9100"
            let args = [uri, "RAW print server"]
            busy = true
            message = "Проверка соединения с сервером…"
            generation += 1
            let token = generation
            Task {
                let valid = await Commands.run(Commands.driver, ["--check-raw",uri], timeout: 3)
                guard token == generation else { return }
                guard valid.code == 0 else {
                    fail(valid.code == 64 ? "Проверьте адрес. Порт указывать не нужно. IPv6 вводите как [fd00::1]." : valid.explanation)
                    return
                }
                let target = address.hasPrefix("[") ? String(address.dropFirst().dropLast()) : address
                let probe = await Commands.run("/usr/bin/nc", ["-z","-G","2",target,"9100"], timeout: 3)
                guard token == generation else { return }
                if probe.code == 0 { configure(args) }
                else {
                    busy = false
                    message = ""
                    pending = args
                    offline = true
                }
            }
        }
    }

    func confirmOffline() {
        guard mode == .raw, !pending.isEmpty, !busy else { return }
        configure(pending)
    }

    private func configure(_ args: [String]) {
        committing = true
        busy = true
        message = "Настройка очереди печати…"
        Task {
            let result = await Commands.authorize(args)
            committing = false
            busy = false
            guard result.code == 0 else { fail(result.explanation); return }
            ready = true
            message = "HP LaserJet M1132 Native настроен. Напечатайте пробную страницу."
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel

    @ViewBuilder private var fields: some View {
        switch model.mode {
        case .usb:
            Label("Прямое подключение", systemImage: "cable.connector")
                .font(.headline)
            if model.devices.isEmpty {
                Text("Включите HP M1132, подключите его к Mac кабелем USB и нажмите «Найти принтер».")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Принтер", selection: $model.selected) {
                    ForEach(model.devices, id: \.self) { Text($0).tag($0) }
                }
                Button("Повторить поиск") { model.scan() }
            }
        case .raw:
            HStack {
                Label("Сервер печати", systemImage: "network").font(.headline)
                Spacer()
                Text("TCP 9100").font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }
            TextField("IP-адрес или имя сервера", text: $model.host)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .accessibilityLabel("Адрес сервера")
            Text("Укажите адрес без порта. Для IPv6 используйте квадратные скобки, например [fd00::1].")
                .foregroundStyle(.secondary)
        case .smb:
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                GridRow {
                    Text("Сервер Windows")
                    TextField("PC01 или 192.168.1.10", text: $model.server)
                }
                GridRow {
                    Text("Имя ресурса")
                    TextField("HP1132", text: $model.share)
                }
                GridRow {
                    Text("Пользователь")
                    TextField("PC01\\ivan или DOMAIN\\ivan", text: $model.login).disabled(model.guest)
                }
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Toggle("Без входа", isOn: $model.guest)
                }
            }.textFieldStyle(.roundedBorder)
            Text(model.guest ? "Сервер должен разрешать печать без входа." :
                "Пароль запрашивается отдельно. Профиль хранится в системной Связке ключей и используется для всех заданий этой очереди.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
                    .frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("HP LaserJet M1132").font(.title2.bold())
                    Text("Способ подключения").foregroundStyle(.secondary)
                }
            }
            Picker("Подключение", selection: $model.mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).disabled(model.committing)
            VStack(alignment: .leading, spacing: 12) { fields }
                .frame(maxWidth: .infinity, minHeight: 178, alignment: .topLeading)
                .padding(16).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.16)))
                .disabled(model.busy)
            HStack(alignment: .top, spacing: 9) {
                if model.busy { ProgressView().controlSize(.small) }
                if model.ready { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                if model.failed { Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange) }
                ScrollView {
                    Text(model.message).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 48)
                if model.failed {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.message, forType: .string)
                    } label: { Image(systemName: "doc.on.doc") }
                    .help("Скопировать ошибку")
                }
            }
            Divider()
            HStack {
                if model.ready {
                    Link("Открыть управление", destination: URL(string: "http://localhost:8132/")!)
                }
                Spacer()
                Button("Закрыть") { NSApp.terminate(nil) }.disabled(model.committing)
                    .keyboardShortcut(.cancelAction)
                Button(model.mode == .usb && model.selected.isEmpty ? "Найти принтер" : "Настроить") {
                    model.submit()
                }.keyboardShortcut(.defaultAction).disabled(model.busy)
            }
        }
        .padding(24).frame(width: 550)
        .alert("Сервер не отвечает на порту 9100", isPresented: $model.offline) {
            Button("Проверить адрес", role: .cancel) {}
            Button("Всё равно настроить") { model.confirmOffline() }
        } message: { Text("Проверьте адрес или продолжите настройку без подключения.") }
    }
}

struct PasswordView: View {
    let destination: String
    let user: String
    @State private var password = ""
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Пароль Windows", systemImage: "lock.fill").font(.title3.bold())
            Text(user + "  ·  " + destination).foregroundStyle(.secondary)
            SecureField("Пароль учётной записи", text: $password)
                .textFieldStyle(.roundedBorder).focused($focused)
            HStack {
                Spacer()
                Button("Отмена") { exit(1) }.keyboardShortcut(.cancelAction)
                Button("Сохранить") {
                    guard !password.isEmpty, password.rangeOfCharacter(from: .newlines) == nil else { return }
                    FileHandle.standardOutput.write(Data((password + "\n").utf8))
                    exit(0)
                }.keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
        }.padding(24).frame(width: 420).onAppear { focused = true }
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
            Group {
                if args.count == 4 && args[1] == "--password" {
                    PasswordView(destination: args[2], user: args[3])
                } else {
                    SetupView(model: model)
                }
            }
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
        model.mode = .smb
        model.submit()
        guard model.failed && !model.busy else { exit(7) }
        print("SwiftUI smoke: 30 mode changes, address retained, \(typed) field editor characters, invalid SMB blocked")
        exit(0)
    }
}

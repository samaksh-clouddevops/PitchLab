import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Reassemble bytes before decoding: a pipe read can end inside a JSON line or UTF-8 scalar.
struct WorkerMessages {
    struct Reply: Decodable {
        let type: String
        let id: String?
        let message: String?
    }
    private(set) var reply: Reply?
    private var pending = Data()
    private(set) var failure: String?
    private(set) var lastLine: String?

    mutating func consume(_ data: Data, progress: (Data) -> Void) {
        pending.append(data)
        while let newline = pending.firstIndex(of: 10) {
            let line = String(decoding: pending[..<newline], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            pending.removeSubrange(...newline)
            let prefix = "PITCHLAB_PROGRESS|"
            if line.hasPrefix(prefix) {
                progress(Data(line.dropFirst(prefix.count).utf8))
            } else if !line.isEmpty {
                lastLine = String(line.suffix(1000))
                if let event = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)),
                   ["ready", "complete", "error"].contains(event.type) { reply = event }
                if let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                   let message = (json["error"] ?? json["message"]) as? String {
                    failure = message
                }
            }
        }
    }
}

public enum LocalPythonRuntime {
    public static let environmentKey = "pitchlab.pythonEnvironment"

    /// Keep the venv path intact: resolving a python symlink would bypass its packages.
    public static func interpreter(in folder: URL) -> URL? {
        let files = FileManager.default
        for environment in [folder.appendingPathComponent(".venv"), folder] {
            guard files.isReadableFile(atPath: environment.appendingPathComponent("pyvenv.cfg").path) else { continue }
            for name in ["python3.11", "python3", "python"] {
                let candidate = environment.appendingPathComponent("bin/\(name)")
                var directory: ObjCBool = false
                if files.fileExists(atPath: candidate.path, isDirectory: &directory), !directory.boolValue,
                   files.isExecutableFile(atPath: candidate.path) { return candidate }
            }
        }
        return nil
    }

    private static func error(_ text: String) -> NSError {
        NSError(domain: "PitchLabWorker", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }

    private static func resolve(_ script: String) throws -> (URL, URL) {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PitchLab")
        var roots = [support]
        if let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first {
            roots.append(documents.appendingPathComponent("PitchLab"))
        }
        if let resources = Bundle.main.resourceURL { roots.insert(resources, at: 0) }
        // Include the extra .xctest/Contents/MacOS levels used by swift test.
        var parent = Bundle.main.executableURL?.deletingLastPathComponent() ?? Bundle.main.bundleURL
        for _ in 0..<9 {
            if files.fileExists(atPath: parent.appendingPathComponent("analysis-engine/cli.py").path) {
                roots.append(parent)
            }
            parent.deleteLastPathComponent()
        }
        guard let worker = roots.map({ $0.appendingPathComponent("analysis-engine/\(script)") })
            .first(where: { files.isReadableFile(atPath: $0.path) }) else {
            throw error("The local analysis engine is missing. Rebuild or reinstall PitchLab.")
        }
        let chosen = UserDefaults.standard.string(forKey: environmentKey)
        if let chosen, !chosen.isEmpty, let python = interpreter(in: URL(fileURLWithPath: chosen)) {
            return (python, worker)
        }
        for root in roots {
            if let python = interpreter(in: root) { return (python, worker) }
        }
        if let chosen, !chosen.isEmpty {
            throw error("The Python environment at \(chosen) is missing or broken. Choose another project folder or .venv in Settings → Analysis engine.")
        }
        throw error("Python environment not found. In Settings → Analysis engine, select your PitchLab folder containing .venv, or create a Python 3.11 environment at \(support.path)/.venv. See README for setup.")
    }

    fileprivate static func process(python: URL, script: URL, arguments: [String]) -> Process {
        let process = Process()
        // Keep the absolute venv path, including framework symlinks. Never use a shell.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [python.path, script.path] + arguments
        process.currentDirectoryURL = script.deletingLastPathComponent()
        process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                               "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                               "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUTF8": "1"]
        return process
    }

    static func analyze(arguments: [String], progress: @escaping @Sendable (Data) -> Void) async throws {
        let (python, script) = try resolve("cli.py")
        let handled = try await ImportWorker.shared.submit(python, script, arguments, progress)
        if !handled {
            // Older engines without --worker, or a worker that failed before accepting input.
            try await run("cli.py", arguments: arguments, progress: progress)
        }
    }

    @discardableResult
    public static func run(_ script: String, arguments: [String] = [], input: Data = Data(),
                           progress: @escaping @Sendable (Data) -> Void = { _ in }) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let (python, worker) = try resolve(script)
            let files = FileManager.default
            let temp = files.temporaryDirectory.appendingPathComponent("PitchLabWorker-\(UUID().uuidString)")
            try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: temp) }
            // Only stderr is streamed. File-backed stdin/stdout prevent deadlocks on large reports.
            let source = temp.appendingPathComponent("input")
            let destination = temp.appendingPathComponent("output")
            try input.write(to: source)
            try Data().write(to: destination)
            let reader = try FileHandle(forReadingFrom: source)
            let writer = try FileHandle(forWritingTo: destination)
            defer { try? reader.close(); try? writer.close() }
            let process = process(python: python, script: worker, arguments: arguments)
            process.standardInput = reader
            process.standardOutput = writer
            let pipe = Pipe()
            process.standardError = pipe
            do { try process.run() }
            catch let launchError {
                throw error("Could not start \(python.path). Check Settings → Analysis engine. \(launchError.localizedDescription)")
            }
            pipe.fileHandleForWriting.closeFile()
            var messages = WorkerMessages()
            while true {
                let data = pipe.fileHandleForReading.availableData
                if data.isEmpty { break }
                messages.consume(data, progress: progress)
            }
            messages.consume(Data([10]), progress: progress)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                if [126, 127].contains(process.terminationStatus) {
                    throw error("Cannot run \(python.path). Recreate the virtual environment on this Mac or choose another in Settings → Analysis engine.")
                }
                if let line = messages.lastLine, line.contains("ModuleNotFoundError") {
                    throw error("\(line)\nInstall the missing package in \(python.path) or choose a different environment in Settings → Analysis engine.")
                }
                throw error(messages.failure ?? messages.lastLine ?? "\(script) exited with status \(process.terminationStatus).")
            }
            return try Data(contentsOf: destination)
        }.value
    }
}

/// All state and blocking pipe I/O are confined to one serial queue, never the UI
/// or Swift's cooperative executor. Only song imports share a Python interpreter.
private final class ImportWorker: @unchecked Sendable {
    static let shared = ImportWorker()
    private let queue = DispatchQueue(label: "PitchLab.importWorker", qos: .userInitiated)
    private var child: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var lastRequest = ""

    func submit(_ python: URL, _ script: URL, _ arguments: [String],
                _ progress: @escaping @Sendable (Data) -> Void) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard try connect(python, script), let input else {
                        close()
                        continuation.resume(returning: false)
                        return
                    }
                    let id = UUID().uuidString
                    lastRequest = id
                    var data = try JSONSerialization.data(withJSONObject: ["id": id, "arguments": arguments] as [String: Any])
                    data.append(10)
                    try input.write(contentsOf: data)
                    // Never replay an accepted request: it may already have written stems.
                    guard let reply = receive(progress), reply.id == id else {
                        throw failure("The local analysis engine stopped unexpectedly. Please retry the import.")
                    }
                    queue.asyncAfter(deadline: .now() + 300) { [self] in
                        if lastRequest == id { close() }
                    }
                    if reply.type == "complete" { continuation.resume(returning: true) }
                    else { continuation.resume(throwing: failure(reply.message ?? "Song analysis failed.")) }
                } catch {
                    close()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func connect(_ python: URL, _ script: URL) throws -> Bool {
        let arguments = [python.path, script.path, "--worker"]
        if let child, child.isRunning, child.arguments == arguments { return true }
        close()
        let process = LocalPythonRuntime.process(python: python, script: script, arguments: ["--worker"])
        let requests = Pipe(), events = Pipe()
        #if canImport(Darwin)
        // A worker can die between isRunning and write. Return EPIPE instead of killing the app.
        guard fcntl(requests.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return false }
        #endif
        process.standardInput = requests
        process.standardOutput = events
        process.standardError = events
        try process.run()
        requests.fileHandleForReading.closeFile()
        events.fileHandleForWriting.closeFile()
        child = process
        input = requests.fileHandleForWriting
        output = events.fileHandleForReading
        return receive({ _ in })?.type == "ready"
    }

    private func receive(_ progress: (Data) -> Void) -> WorkerMessages.Reply? {
        var messages = WorkerMessages()
        while let data = output?.availableData, !data.isEmpty {
            messages.consume(data, progress: progress)
            if let reply = messages.reply { return reply }
        }
        return nil
    }

    private func close() {
        try? input?.close()
        try? output?.close()
        if let child, child.isRunning { child.terminate() }
        child?.waitUntilExit()
        child = nil
        input = nil
        output = nil
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "PitchLabWorker", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
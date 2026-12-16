import Foundation

/// Reassemble bytes before decoding: a pipe read can end inside a JSON line or UTF-8 scalar.
struct WorkerMessages {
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
            let process = Process()
            // Pass the absolute venv executable as an argument, never through a shell
            // or PATH lookup. This also works with symlinked framework interpreters.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [python.path, worker.path] + arguments
            process.currentDirectoryURL = worker.deletingLastPathComponent()
            process.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                                   "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                                   "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONUTF8": "1"]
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
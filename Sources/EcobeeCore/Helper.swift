import Foundation

/// A child process whose output lines are delivered on `queue`.
final class Helper {
    let process = Process()
    private let output = Pipe()
    private var partial = Data()

    init(executable: URL, arguments: [String], stdin: Any? = nil, stdout: Any? = nil,
         queue: DispatchQueue, onLine: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void) throws {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = stdin ?? FileHandle.nullDevice
        process.standardOutput = stdout ?? output
        process.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            queue.async {
                guard let self else { return }
                self.partial.append(data)
                while let nl = self.partial.firstIndex(of: 10) {
                    onLine(String(decoding: self.partial[self.partial.startIndex..<nl], as: UTF8.self))
                    self.partial.removeSubrange(self.partial.startIndex...nl)
                }
            }
        }
        process.terminationHandler = { p in
            let status = p.terminationStatus
            queue.async { onExit(status) }
        }
        try process.run()
    }

    func terminate() { if process.isRunning { process.terminate() } }
}

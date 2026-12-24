import Foundation

/// Lancement de commandes externes, sans shell (pas d'injection possible).
enum Shell {
    struct Output: Sendable {
        var status: Int32
        var stdout: String
        var stderr: String
        /// Coupé faute d'avoir fini dans le délai.
        var timedOut = false
        var succeeded: Bool { status == 0 }
    }

    /// Exécute `executable` avec `arguments`. Coupe au bout de `timeout` secondes.
    static func run(_ executable: String, _ arguments: [String], currentDirectory: String? = nil,
                    environment: [String: String] = [:], timeout: TimeInterval = 30) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory) }
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0" // ne pas créer de verrou index.lock pendant une lecture
        env["LC_ALL"] = "C"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if (executable as NSString).lastPathComponent == "git" {
            // Clone partiel : aucun téléchargement paresseux, aucun protocole (ni transport externe lancé par git).
            env["GIT_NO_LAZY_FETCH"] = "1"
            env["GIT_ALLOW_PROTOCOL"] = ""
        }
        env.merge(environment) { _, new in new }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        do { try process.run() } catch {
            return Output(status: -1, stdout: "", stderr: error.localizedDescription)
        }

        // Lecture au fil de l'eau : évite un blocage si la sortie remplit le tampon, et ne dépend pas
        // de la fin du flux (un processus détaché, ex. maintenance git, peut garder le tube ouvert).
        let outBox = DataBox()
        let errBox = DataBox()
        outBox.attach(outPipe.fileHandleForReading)
        errBox.attach(errPipe.fileHandleForReading)

        let deadline = Date().addingTimeInterval(timeout)
        func waitForExit(until limit: Date) {
            while process.isRunning && Date() < limit { usleep(10_000) }
        }
        waitForExit(until: deadline)
        let timedOut = process.isRunning
        if timedOut {
            // Arrêt demandé, puis forcé : un programme qui ignore la demande bloquerait l'app sans fin.
            process.terminate()
            waitForExit(until: Date().addingTimeInterval(2))
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                waitForExit(until: Date().addingTimeInterval(1))
            }
        }
        // Laisse un court instant aux dernières données, sans attendre indéfiniment la fin du flux.
        outBox.waitForEOF(timeout: timedOut ? 0.2 : 1.5)
        errBox.waitForEOF(timeout: timedOut ? 0.2 : 0.5)

        return Output(
            // Lire le code de sortie d'un programme encore en vie (bloqué sur un disque) ferait planter l'app.
            status: process.isRunning ? -1 : process.terminationStatus,
            stdout: String(decoding: outBox.take(), as: UTF8.self),
            stderr: String(decoding: errBox.take(), as: UTF8.self),
            timedOut: timedOut
        )
    }

    static func which(_ name: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            let candidate = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let eof = DispatchSemaphore(value: 0)
    private var handle: FileHandle?

    func attach(_ handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard let self else { return }
            if chunk.isEmpty {
                h.readabilityHandler = nil
                self.eof.signal()
            } else {
                self.lock.lock()
                self.data.append(chunk)
                self.lock.unlock()
            }
        }
    }

    func waitForEOF(timeout: TimeInterval) {
        if eof.wait(timeout: .now() + timeout) == .timedOut {
            handle?.readabilityHandler = nil
        }
    }

    func take() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

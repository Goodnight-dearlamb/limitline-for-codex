import Foundation

enum CodexUsageError: LocalizedError, Sendable {
    case executableNotFound
    case processLaunch(String)
    case timedOut
    case processEnded(String)
    case malformedResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .executableNotFound:
            "没有找到 Codex。请先安装并登录 Codex 桌面应用或 CLI。"
        case let .processLaunch(message):
            "无法启动 Codex：\(message)"
        case .timedOut:
            "Codex 响应超时。请确认网络可用后重试。"
        case let .processEnded(message):
            message.isEmpty ? "Codex 在返回用量前退出了。" : "Codex 返回错误：\(message)"
        case .malformedResponse:
            "Codex 返回了无法识别的用量数据。"
        case let .server(message):
            "Codex 无法读取用量：\(message)"
        }
    }
}

struct CodexUsageClient: Sendable {
    private let timeout: TimeInterval
    private let executableOverride: URL?

    init(timeout: TimeInterval = 20, executableOverride: URL? = nil) {
        self.timeout = timeout
        self.executableOverride = executableOverride
    }

    func fetch() throws -> UsageSnapshot {
        let executable = try executableOverride ?? locateCodex()
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errorPipe = Pipe()
        let collector = ResponseCollector()

        process.executableURL = executable
        process.arguments = ["app-server", "--stdio"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errorPipe

        output.fileHandleForReading.readabilityHandler = { handle in
            collector.consume(handle.availableData)
        }
        errorPipe.fileHandleForReading.readabilityHandler = { handle in
            collector.consumeError(handle.availableData)
        }
        process.terminationHandler = { _ in
            collector.processDidEnd()
        }

        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errorPipe.fileHandleForReading.readabilityHandler = nil
            throw CodexUsageError.processLaunch(error.localizedDescription)
        }

        let messages = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"limitline-for-codex","title":"Limitline","version":"0.1.0"},"capabilities":{"experimentalApi":true}}}"#,
            #"{"method":"initialized","params":{}}"#,
            #"{"id":2,"method":"account/rateLimits/read","params":null}"#,
            #"{"id":3,"method":"account/usage/read","params":null}"#
        ].joined(separator: "\n") + "\n"

        do {
            try input.fileHandleForWriting.write(contentsOf: Data(messages.utf8))
        } catch {
            process.terminate()
            throw CodexUsageError.processLaunch(error.localizedDescription)
        }

        let waitResult = collector.semaphore.wait(timeout: .now() + timeout)
        output.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }

        if waitResult != .success, !collector.hasRateLimitsResult {
            throw CodexUsageError.timedOut
        }
        let response = try collector.finalResult()
        return UsageSnapshot.normalize(
            response.rateLimits,
            accountUsage: response.accountUsage
        )
    }

    private func locateCodex() throws -> URL {
        let fileManager = FileManager.default
        let fixedPaths = [
            "/Applications/Codex.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ]
        let pathCandidates = ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":")
            .map { String($0) + "/codex" } ?? []

        if let path = (fixedPaths + pathCandidates).first(where: fileManager.isExecutableFile(atPath:)) {
            return URL(fileURLWithPath: path)
        }
        throw CodexUsageError.executableNotFound
    }
}

private final class ResponseCollector: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)

    private let lock = NSLock()
    private var buffer = Data()
    private var stderr = Data()
    private var rateLimitsResult: Result<RateLimitsResultPayload, Error>?
    private var accountUsage: AccountUsageResultPayload?
    private var completedRequestIds = Set<Int>()
    private var didSignal = false

    var hasRateLimitsResult: Bool {
        lock.withLock { rateLimitsResult != nil }
    }

    func consume(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            parseLine(Data(line))
        }
        lock.unlock()
    }

    func consumeError(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { stderr.append(data) }
    }

    func processDidEnd() {
        lock.lock()
        if rateLimitsResult == nil {
            let message = String(data: stderr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            rateLimitsResult = .failure(CodexUsageError.processEnded(message))
        }
        signalOnce()
        lock.unlock()
    }

    func finalResult() throws -> CodexUsageResponse {
        try lock.withLock {
            guard let rateLimitsResult else { throw CodexUsageError.malformedResponse }
            return CodexUsageResponse(
                rateLimits: try rateLimitsResult.get(),
                accountUsage: accountUsage
            )
        }
    }

    private func parseLine(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? Int,
              (2...3).contains(id),
              !completedRequestIds.contains(id)
        else { return }

        completedRequestIds.insert(id)
        if id == 2, let errorObject = object["error"] as? [String: Any] {
            let message = errorObject["message"] as? String ?? "未知错误"
            rateLimitsResult = .failure(CodexUsageError.server(message))
        } else if let resultObject = object["result"],
                  JSONSerialization.isValidJSONObject(resultObject),
                  let payloadData = try? JSONSerialization.data(withJSONObject: resultObject) {
            switch id {
            case 2:
                if let payload = try? JSONDecoder().decode(RateLimitsResultPayload.self, from: payloadData) {
                    rateLimitsResult = .success(payload)
                } else {
                    rateLimitsResult = .failure(CodexUsageError.malformedResponse)
                }
            case 3:
                accountUsage = try? JSONDecoder().decode(AccountUsageResultPayload.self, from: payloadData)
            default:
                break
            }
        } else if id == 2 {
            rateLimitsResult = .failure(CodexUsageError.malformedResponse)
        }

        if completedRequestIds.isSuperset(of: [2, 3]) {
            signalOnce()
        }
    }

    private func signalOnce() {
        guard !didSignal else { return }
        didSignal = true
        semaphore.signal()
    }
}

private struct CodexUsageResponse {
    let rateLimits: RateLimitsResultPayload
    let accountUsage: AccountUsageResultPayload?
}

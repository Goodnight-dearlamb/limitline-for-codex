import Foundation

struct CodexAttentionClient: Sendable {
    private let sessionsRoot: URL
    private let maximumFileAge: TimeInterval
    private let maximumTailBytes: UInt64

    init(
        sessionsRoot: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true),
        maximumFileAge: TimeInterval = 24 * 60 * 60,
        maximumTailBytes: UInt64 = 512 * 1_024
    ) {
        self.sessionsRoot = sessionsRoot
        self.maximumFileAge = maximumFileAge
        self.maximumTailBytes = maximumTailBytes
    }

    func currentState(now: Date = Date()) -> CodexAttentionState? {
        for file in recentSessionFiles(now: now) {
            guard let data = try? readTail(of: file),
                  let state = CodexAttentionDetector.detect(in: data)
            else { continue }
            return state
        }
        return nil
    }

    private func recentSessionFiles(now: Date) -> [URL] {
        let fileManager = FileManager.default
        let calendar = Calendar.autoupdatingCurrent
        let candidateDays = [now, calendar.date(byAdding: .day, value: -1, to: now)].compactMap { $0 }
        var candidates: [(url: URL, modifiedAt: Date)] = []

        for day in candidateDays {
            let components = calendar.dateComponents([.year, .month, .day], from: day)
            guard let year = components.year, let month = components.month, let day = components.day else { continue }
            let directory = sessionsRoot
                .appendingPathComponent(String(format: "%04d", year), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", month), isDirectory: true)
                .appendingPathComponent(String(format: "%02d", day), isDirectory: true)
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for file in files where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true,
                      let modifiedAt = values.contentModificationDate,
                      now.timeIntervalSince(modifiedAt) <= maximumFileAge
                else { continue }
                candidates.append((file, modifiedAt))
            }
        }

        return candidates
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .prefix(8)
            .map(\.url)
    }

    private func readTail(of file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        let offset = length > maximumTailBytes ? length - maximumTailBytes : 0
        try handle.seek(toOffset: offset)
        var data = try handle.readToEnd() ?? Data()

        if offset > 0, let firstNewline = data.firstIndex(of: 0x0A) {
            data.removeSubrange(...firstNewline)
        }
        return data
    }
}

enum CodexAttentionDetector {
    private struct Candidate {
        let state: CodexAttentionState
        let ordinal: Int
    }

    static func detect(in data: Data) -> CodexAttentionState? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var pending: [String: Candidate] = [:]
        var sequence = 0

        for line in text.split(separator: "\n") {
            sequence += 1
            let isToolEvent = line.contains(#""type":"response_item","payload":{"type":"custom_tool_call""#)
                || line.contains(#""type":"response_item","payload":{"type":"custom_tool_call_output""#)
                || line.contains(#""type":"response_item","payload":{"type":"function_call""#)
                || line.contains(#""type":"response_item","payload":{"type":"function_call_output""#)
            let isLifecycleEvent = line.contains(#""type":"event_msg","payload":{"type":"task_started""#)
                || line.contains(#""type":"event_msg","payload":{"type":"task_complete""#)
                || line.contains(#""type":"event_msg","payload":{"type":"turn_aborted""#)
            guard isToolEvent || isLifecycleEvent else { continue }
            guard let lineData = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
            else { continue }

            if isNewOrCompletedTurn(object) {
                pending.removeAll()
                continue
            }

            guard object["type"] as? String == "response_item",
                  let payload = object["payload"] as? [String: Any],
                  let type = payload["type"] as? String,
                  let callID = payload["call_id"] as? String
            else { continue }

            switch type {
            case "custom_tool_call", "function_call":
                if let state = attentionState(for: payload) {
                    pending[callID] = Candidate(state: state, ordinal: sequence)
                }
            case "custom_tool_call_output", "function_call_output":
                pending.removeValue(forKey: callID)
            default:
                break
            }
        }

        return pending.values.max { $0.ordinal < $1.ordinal }?.state
    }

    private static func isNewOrCompletedTurn(_ object: [String: Any]) -> Bool {
        guard object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              let type = payload["type"] as? String
        else { return false }
        return type == "task_started" || type == "task_complete" || type == "turn_aborted"
    }

    private static func attentionState(for payload: [String: Any]) -> CodexAttentionState? {
        let name = (payload["name"] as? String ?? "").lowercased()
        if name.contains("request_user_input") {
            return .waitingForUserInput
        }

        let input = payload["input"] as? String ?? ""
        if input.contains("require_escalated") && input.contains("sandbox_permissions") {
            return .waitingForApproval
        }
        return nil
    }
}

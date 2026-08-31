import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var attentionState: CodexAttentionState?
    @Published var touchBarMode: TouchBarDisplayMode {
        didSet { defaults.set(touchBarMode.rawValue, forKey: Keys.touchBarMode) }
    }

    private enum Keys {
        static let touchBarMode = "touchBarMode"
    }

    private let client: CodexUsageClient
    private let attentionClient: CodexAttentionClient
    private let defaults: UserDefaults
    private let suspendsRefresh: Bool
    private var refreshLoop: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var attentionLoop: Task<Void, Never>?

    init(
        client: CodexUsageClient = CodexUsageClient(),
        attentionClient: CodexAttentionClient = CodexAttentionClient(),
        defaults: UserDefaults = .standard,
        initialSnapshot: UsageSnapshot? = nil,
        suspendsRefresh: Bool = false
    ) {
        self.client = client
        self.attentionClient = attentionClient
        self.defaults = defaults
        self.suspendsRefresh = suspendsRefresh
        snapshot = initialSnapshot
        let savedMode = TouchBarDisplayMode(rawValue: defaults.integer(forKey: Keys.touchBarMode))
        touchBarMode = savedMode ?? .whenCodexIsActive
    }

    func start() {
        guard !suspendsRefresh else { return }
        refresh()
        refreshLoop?.cancel()
        refreshLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { break }
                self?.refresh()
            }
        }
    }

    func stop() {
        refreshLoop?.cancel()
        refreshTask?.cancel()
        attentionLoop?.cancel()
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        refreshTask?.cancel()
        let client = client
        refreshTask = Task { [weak self] in
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try client.fetch()
                }.value
                guard !Task.isCancelled else { return }
                self?.snapshot = value
            } catch is CancellationError {
                return
            } catch {
                self?.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self?.isLoading = false
        }
    }

    private func refreshAttention() {
        let attentionClient = attentionClient
        Task { [weak self] in
            let state = await Task.detached(priority: .utility) {
                attentionClient.currentState()
            }.value
            guard !Task.isCancelled else { return }
            self?.attentionState = state
        }
    }

    var menuBarTitle: String {
        guard let snapshot else { return isLoading ? "••" : "—" }
        let values = snapshot.availableLimits.map { limit in
            "\(limit.compactName) \(limit.window.remainingPercent)%"
        }
        return values.isEmpty ? "—" : values.joined(separator: " · ")
    }
}

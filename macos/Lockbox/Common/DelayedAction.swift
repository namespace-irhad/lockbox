import Foundation

struct DelayedAction {
    private var task: Task<Void, Never>?

    mutating func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            action()
        }
    }

    mutating func cancel() {
        task?.cancel()
        task = nil
    }
}

import Foundation

public actor LogBuffer {
    private let capacity: Int
    private var entries: [LogEntry] = []

    public init(capacity: Int = 200) {
        self.capacity = max(10, capacity)
    }

    public func append(
        level: LogLevel,
        source: String,
        message: String,
        detail: String? = nil
    ) {
        let entry = LogEntry(
            level: level,
            source: source,
            message: message,
            detail: detail
        )
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    public func allEntries() -> [LogEntry] {
        entries
    }

    public func recentEntries(limit: Int = 100) -> [LogEntry] {
        Array(entries.suffix(limit))
    }

    public func clear() {
        entries.removeAll()
    }
}

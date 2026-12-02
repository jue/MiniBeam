import Foundation

public struct SSHHostEntry: Identifiable, Sendable, Equatable, Hashable {
    public var id: String { alias }
    public let alias: String
    public let hostName: String?
    public let user: String?
    public let port: Int?

    public init(alias: String, hostName: String? = nil, user: String? = nil, port: Int? = nil) {
        self.alias = alias
        self.hostName = hostName
        self.user = user
        self.port = port
    }

    public var subtitle: String? {
        guard let hostName, !hostName.isEmpty else { return nil }
        var prefix = ""
        if let user, !user.isEmpty {
            prefix = "\(user)@"
        }
        if let port, port != 22 {
            return "\(prefix)\(hostName):\(port)"
        }
        return "\(prefix)\(hostName)"
    }
}

public struct SSHConfigParser: Sendable {
    public init() {}

    /// Parses `~/.ssh/config` (and recursively expands `Include` directives) into selectable host aliases.
    public func parseDefaultConfig() -> [SSHHostEntry] {
        let defaultPath = ("~/.ssh/config" as NSString).expandingTildeInPath
        return parseFile(atPath: defaultPath)
    }

    public func parseFile(atPath path: String) -> [SSHHostEntry] {
        var visited = Set<String>()
        var results: [SSHHostEntry] = []
        var seenAliases = Set<String>()
        parseRecursive(
            filePath: (path as NSString).expandingTildeInPath,
            visited: &visited,
            results: &results,
            seenAliases: &seenAliases
        )
        return results
    }

    public func parseContent(_ content: String) -> [SSHHostEntry] {
        var entries: [SSHHostEntry] = []
        var seenAliases = Set<String>()
        parseLines(
            content.components(separatedBy: .newlines),
            baseDirectory: ("~/.ssh" as NSString).expandingTildeInPath,
            visited: nil,
            results: &entries,
            seenAliases: &seenAliases
        )
        return entries
    }

    private func parseRecursive(
        filePath: String,
        visited: inout Set<String>,
        results: inout [SSHHostEntry],
        seenAliases: inout Set<String>
    ) {
        let standardized = URL(fileURLWithPath: filePath).standardizedFileURL.path
        guard visited.insert(standardized).inserted else { return }
        guard let content = try? String(contentsOfFile: standardized, encoding: .utf8) else { return }

        let baseDir = URL(fileURLWithPath: standardized).deletingLastPathComponent().path
        var visitedBox: Set<String>? = visited
        parseLines(
            content.components(separatedBy: .newlines),
            baseDirectory: baseDir,
            visited: &visitedBox,
            results: &results,
            seenAliases: &seenAliases
        )
        if let updated = visitedBox {
            visited = updated
        }
    }

    private func parseLines(
        _ lines: [String],
        baseDirectory: String,
        visited: inout Set<String>?,
        results: inout [SSHHostEntry],
        seenAliases: inout Set<String>
    ) {
        struct PendingHost {
            let aliases: [String]
            var hostName: String?
            var user: String?
            var port: Int?
        }

        var current: PendingHost?

        func flushCurrent() {
            guard let block = current else { return }
            for alias in block.aliases {
                guard seenAliases.insert(alias).inserted else { continue }
                results.append(SSHHostEntry(
                    alias: alias,
                    hostName: block.hostName,
                    user: block.user,
                    port: block.port
                ))
            }
            current = nil
        }

        for rawLine in lines {
            let trimmed = stripComment(from: rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let (key, value) = splitDirective(trimmed)
            let lowerKey = key.lowercased()

            switch lowerKey {
            case "include":
                flushCurrent()
                if visited != nil {
                    let patterns = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    for pattern in patterns {
                        let resolvedFiles = expandIncludePattern(pattern, relativeTo: baseDirectory)
                        for file in resolvedFiles {
                            if var visitedSet = visited {
                                parseRecursive(
                                    filePath: file,
                                    visited: &visitedSet,
                                    results: &results,
                                    seenAliases: &seenAliases
                                )
                                visited = visitedSet
                            }
                        }
                    }
                }
            case "host":
                flushCurrent()
                let tokens = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                let concreteAliases = tokens.filter { token in
                    !token.contains("*") && !token.contains("?") && !token.hasPrefix("!")
                }
                if !concreteAliases.isEmpty {
                    current = PendingHost(aliases: concreteAliases)
                }
            case "match":
                flushCurrent()
            case "hostname":
                if current?.hostName == nil {
                    current?.hostName = value.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case "user":
                if current?.user == nil {
                    current?.user = value.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case "port":
                if current?.port == nil {
                    current?.port = Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            default:
                break
            }
        }

        flushCurrent()
    }

    private func parseLines(
        _ lines: [String],
        baseDirectory: String,
        visited: Set<String>?,
        results: inout [SSHHostEntry],
        seenAliases: inout Set<String>
    ) {
        var mutableVisited = visited
        parseLines(
            lines,
            baseDirectory: baseDirectory,
            visited: &mutableVisited,
            results: &results,
            seenAliases: &seenAliases
        )
    }

    private func stripComment(from line: String) -> String {
        if let hashIndex = line.firstIndex(of: "#") {
            return String(line[..<hashIndex])
        }
        return line
    }

    private func splitDirective(_ line: String) -> (String, String) {
        if let range = line.rangeOfCharacter(from: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "="))) {
            let key = String(line[..<range.lowerBound])
            let rest = String(line[range.upperBound...])
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "=")))
            return (key, rest)
        }
        return (line, "")
    }

    private func expandIncludePattern(_ pattern: String, relativeTo baseDir: String) -> [String] {
        let expandedPattern: String
        if pattern.hasPrefix("~") {
            expandedPattern = (pattern as NSString).expandingTildeInPath
        } else if pattern.hasPrefix("/") {
            expandedPattern = pattern
        } else {
            expandedPattern = (baseDir as NSString).appendingPathComponent(pattern)
        }

        var globResult = glob_t()
        defer { globfree(&globResult) }

        guard glob(expandedPattern, GLOB_TILDE, nil, &globResult) == 0 else {
            return []
        }

        var files: [String] = []
        let count = Int(globResult.gl_matchc)
        if let pathv = globResult.gl_pathv {
            for i in 0..<count {
                if let cStr = pathv[i] {
                    files.append(String(cString: cStr))
                }
            }
        }
        return files.sorted()
    }
}

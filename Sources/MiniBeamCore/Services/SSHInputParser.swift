import Foundation

public struct ParsedSSHInput: Sendable, Equatable {
    public let username: String?
    public let host: String
    public let port: Int?

    public init(username: String? = nil, host: String, port: Int? = nil) {
        self.username = username
        self.host = host
        self.port = port
    }
}

public struct ParsedPortForwardSpec: Sendable, Equatable {
    public let localPort: Int
    public let remoteHost: String?
    public let remotePort: Int
    public let allowLAN: Bool?

    public init(
        localPort: Int,
        remoteHost: String? = nil,
        remotePort: Int,
        allowLAN: Bool? = nil
    ) {
        self.localPort = localPort
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.allowLAN = allowLAN
    }
}

/// Pure helpers for parsing pasted SSH commands/endpoints and inferring sensible project names.
public enum SSHInputParser {
    private static let sshOptionsWithArgument: Set<String> = [
        "-B", "-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i",
        "-J", "-L", "-l", "-m", "-O", "-o", "-p", "-Q", "-R",
        "-S", "-W", "-w",
    ]

    private static let genericBuildSegments: Set<String> = [
        "dist",
        "build",
        "dev",
        "development",
        "prod",
        "production",
        "release",
        "debug",
        "mp-weixin",
        "mp_weixin",
        "miniprogram",
        "unpackage",
        "weapp",
        "output",
        "out",
        "target",
    ]

    private static let genericRootSegments: Set<String> = [
        "home",
        "users",
        "root",
        "var",
        "tmp",
        "opt",
        "srv",
        "usr",
        "etc",
        "mnt",
        "data",
        "workspace",
        "workspaces",
        "code",
        "projects",
    ]

    /// Parses a port string strictly into a valid TCP port (`1...65535`).
    public static func parsePort(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let value = Int(trimmed),
              (1...65535).contains(value)
        else {
            return nil
        }
        return value
    }

    /// Returns `true` when `newValue` can be produced from `oldValue` by inserting or deleting
    /// a single character (typical interactive typing/backspace), and `false` for multi-character
    /// paste or selection-replacement edits.
    public static func isSingleCharacterEdit(from oldValue: String, to newValue: String) -> Bool {
        let oldChars = Array(oldValue)
        let newChars = Array(newValue)
        guard abs(oldChars.count - newChars.count) == 1 else { return false }

        let shorter = oldChars.count < newChars.count ? oldChars : newChars
        let longer = oldChars.count < newChars.count ? newChars : oldChars

        var i = 0
        var j = 0
        var skippedOne = false
        while i < shorter.count && j < longer.count {
            if shorter[i] == longer[j] {
                i += 1
                j += 1
            } else if !skippedOne {
                skippedOne = true
                j += 1
            } else {
                return false
            }
        }
        return true
    }

    private static func containsLineBreak(_ raw: String) -> Bool {
        raw.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
    }

    /// Sanitizes text for single-line fields (host, username, project name) by stripping accidental
    /// newlines from pasted content without disturbing normal typing.
    public static func sanitizeSingleLineInput(_ raw: String) -> String {
        guard containsLineBreak(raw) else {
            return raw
        }
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: " ")
    }

    /// Sanitizes filesystem/remote path inputs on paste: strips newlines, and on paste edits
    /// unwraps matching surrounding quotes/backticks (e.g. from Finder "Copy as Pathname" or terminal)
    /// and trims accidental leading/trailing whitespace without interfering with normal typing.
    public static func sanitizePathInput(_ raw: String, previousValue: String? = nil) -> String {
        let hadNewline = containsLineBreak(raw)
        var working = raw

        if hadNewline {
            let firstNonEmptyLine = raw
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
            working = firstNonEmptyLine
        }

        let isLikelyPaste: Bool
        if hadNewline {
            isLikelyPaste = true
        } else if let previousValue {
            isLikelyPaste = working != previousValue && !isSingleCharacterEdit(from: previousValue, to: working)
        } else {
            isLikelyPaste = true
        }

        guard isLikelyPaste else {
            return working
        }

        let trimmed = working.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2 {
            let matchingWrappers: [(String, String)] = [
                ("'", "'"),
                ("\"", "\""),
                ("`", "`"),
            ]
            for (open, close) in matchingWrappers {
                if trimmed.hasPrefix(open) && trimmed.hasSuffix(close) {
                    return String(trimmed.dropFirst().dropLast())
                }
            }
        }

        if trimmed != working {
            let looksLikePath = trimmed.hasPrefix("/")
                || trimmed.hasPrefix("~")
                || trimmed.hasPrefix("./")
                || trimmed.hasPrefix("../")
                || (previousValue?.isEmpty ?? true)
            if looksLikePath {
                return trimmed
            }
        }

        return working
    }

    /// Sanitizes port field inputs by converting fullwidth digits (`０-９`) to ASCII digits
    /// and keeping only ASCII digits (`0-9`), cleanly stripping pasted spaces, newlines, or `:`.
    public static func sanitizePortInput(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            if scalar.value >= 0x30 && scalar.value <= 0x39 {
                result.unicodeScalars.append(scalar)
            } else if scalar.value >= 0xFF10 && scalar.value <= 0xFF19,
                      let ascii = UnicodeScalar(scalar.value - 0xFF10 + 0x30) {
                result.unicodeScalars.append(ascii)
            }
        }
        return result
    }

    /// Sanitizes password/passphrase inputs by removing only CR/LF characters while preserving
    /// all other characters (including spaces, quotes, and symbols).
    public static func sanitizeSecretInput(_ raw: String) -> String {
        guard containsLineBreak(raw) else {
            return raw
        }
        return String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0 != "\r" && $0 != "\n" }))
    }

    /// Smartly parses pasted SSH commands or connection strings into structured `(username, host, port)`.
    ///
    /// Supported forms include:
    /// - `ssh -p 2222 root@192.168.1.10` -> `(username: "root", host: "192.168.1.10", port: 2222)`
    /// - `ssh -l ubuntu -p 2200 10.0.0.5` -> `(username: "ubuntu", host: "10.0.0.5", port: 2200)`
    /// - `root@192.168.1.10:2222` -> `(username: "root", host: "192.168.1.10", port: 2222)`
    /// - `ssh://root@192.168.1.10:2222` -> `(username: "root", host: "192.168.1.10", port: 2222)`
    /// - `dev-server` -> `(username: nil, host: "dev-server", port: nil)`
    public static func parseConnectionInput(_ raw: String) -> ParsedSSHInput {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ParsedSSHInput(username: nil, host: "", port: nil)
        }

        // Strip matching surrounding backticks if copied from Markdown/docs.
        if trimmed.count >= 2, trimmed.hasPrefix("`"), trimmed.hasSuffix("`") {
            trimmed = String(trimmed.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Strip common shell prompt prefix `$ ` only when followed by `ssh `.
        if trimmed.hasPrefix("$ ") {
            let afterPrompt = String(trimmed.dropFirst(2))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if afterPrompt.lowercased().hasPrefix("ssh ") {
                trimmed = afterPrompt
            }
        }

        let tokens = tokenizeShellCommand(trimmed)
        if tokens.count >= 2, tokens[0].lowercased() == "ssh" {
            return parseSSHCommandTokens(Array(tokens.dropFirst()), fallback: trimmed)
        }

        return parseEndpoint(trimmed)
    }

    /// Smartly parses pasted SSH commands or host/port strings into `(host, port)`.
    /// Kept for backward compatibility; combines `username` and `host` into `user@host` when present.
    public static func parseHostInput(_ raw: String) -> (host: String, port: Int?) {
        let parsed = parseConnectionInput(raw)
        if let user = parsed.username, !user.isEmpty, !parsed.host.isEmpty {
            return ("\(user)@\(parsed.host)", parsed.port)
        }
        return (parsed.host, parsed.port)
    }

    /// Infers a sensible project folder name from a remote build/dist path,
    /// skipping generic build/output segments such as `dist`, `build`, `dev`,
    /// `prod`, `release`, `mp-weixin`, `miniprogram`, `unpackage`, `weapp`, `output`.
    public static func inferProjectName(fromRemotePath path: String) -> String? {
        let normalized = path
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty else { return nil }

        let segments = normalized
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && $0 != "~" }

        guard !segments.isEmpty else { return nil }

        for segment in segments.reversed() {
            let lower = segment.lowercased()
            if genericBuildSegments.contains(lower) || genericRootSegments.contains(lower) {
                continue
            }
            return segment
        }

        return nil
    }

    /// Parses pasted port forward specifications into one or more structured `(localPort, remoteHost, remotePort, allowLAN)` items.
    ///
    /// Supported forms include:
    /// - `8080` -> `8080 -> 8080`
    /// - `3000:8080` -> `localhost:3000 -> 127.0.0.1:8080`
    /// - `3000:10.0.0.8:8080` -> `localhost:3000 -> 10.0.0.8:8080`
    /// - `0.0.0.0:3000:127.0.0.1:8080` -> `0.0.0.0:3000 -> 127.0.0.1:8080` (`allowLAN: true`)
    /// - `http://localhost:5173/app` -> `5173 -> 5173`
    /// - `ssh -N -L 3000:localhost:8080 -L 5173:localhost:5173 root@dev` -> extracts all `-L` rules
    public static func parsePortForwardSpecs(_ raw: String) -> [ParsedPortForwardSpec] {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if trimmed.count >= 2, trimmed.hasPrefix("`"), trimmed.hasSuffix("`") {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("$ ") {
            trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let tokens = tokenizeShellCommand(trimmed)
        if tokens.first?.lowercased() == "ssh" {
            var results: [ParsedPortForwardSpec] = []
            var idx = 1
            while idx < tokens.count {
                let token = tokens[idx]
                if token == "-L", idx + 1 < tokens.count {
                    if let spec = parseSingleForwardToken(tokens[idx + 1]) {
                        results.append(spec)
                    }
                    idx += 2
                    continue
                }
                if token.hasPrefix("-L"), token.count > 2 {
                    let attached = String(token.dropFirst(2))
                    if let spec = parseSingleForwardToken(attached) {
                        results.append(spec)
                    }
                    idx += 1
                    continue
                }
                idx += 1
            }
            return results
        }

        // Comma or whitespace separated specs (e.g. "3000, 8080" or "3000:8080")
        let parts = trimmed
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)

        return parts.compactMap { parseSingleForwardToken($0) }
    }

    public static func parsePortForwardSpec(_ raw: String) -> ParsedPortForwardSpec? {
        parsePortForwardSpecs(raw).first
    }

    private static func parseSingleForwardToken(_ raw: String) -> ParsedPortForwardSpec? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }

        // Plain port: "8080" or ":8080"
        let strippedLeadingColon = token.hasPrefix(":") ? String(token.dropFirst()) : token
        if let singlePort = parsePort(strippedLeadingColon) {
            return ParsedPortForwardSpec(localPort: singlePort, remoteHost: nil, remotePort: singlePort)
        }

        // URL form: "http://localhost:5173/..."
        if token.contains("://"), let comps = URLComponents(string: token), let urlPort = comps.port, (1...65535).contains(urlPort) {
            return ParsedPortForwardSpec(localPort: urlPort, remoteHost: nil, remotePort: urlPort)
        }

        let segments = token.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch segments.count {
        case 2:
            // Either "localPort:remotePort" or "localhost:8080"
            if let lp = parsePort(segments[0]), let rp = parsePort(segments[1]) {
                return ParsedPortForwardSpec(localPort: lp, remoteHost: nil, remotePort: rp)
            }
            let hostCandidate = segments[0].lowercased()
            if (hostCandidate == "localhost" || hostCandidate == "127.0.0.1" || hostCandidate == "0.0.0.0"),
               let p = parsePort(segments[1])
            {
                let allowLAN: Bool? = (hostCandidate == "0.0.0.0") ? true : nil
                return ParsedPortForwardSpec(localPort: p, remoteHost: nil, remotePort: p, allowLAN: allowLAN)
            }
            return nil

        case 3:
            // "localPort:remoteHost:remotePort"
            guard let lp = parsePort(segments[0]),
                  !segments[1].isEmpty,
                  let rp = parsePort(segments[2])
            else {
                return nil
            }
            let normalizedHost = normalizeOptionalRemoteHost(segments[1])
            return ParsedPortForwardSpec(localPort: lp, remoteHost: normalizedHost, remotePort: rp)

        case 4:
            // "localBind:localPort:remoteHost:remotePort"
            let bindAddr = segments[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bindAddr.isEmpty,
                  let lp = parsePort(segments[1]),
                  !segments[2].isEmpty,
                  let rp = parsePort(segments[3])
            else {
                return nil
            }
            let allowLAN: Bool? = (bindAddr == "0.0.0.0" || bindAddr == "*") ? true : false
            let normalizedHost = normalizeOptionalRemoteHost(segments[2])
            return ParsedPortForwardSpec(
                localPort: lp,
                remoteHost: normalizedHost,
                remotePort: rp,
                allowLAN: allowLAN
            )

        default:
            return nil
        }
    }

    private static func normalizeOptionalRemoteHost(_ rawHost: String) -> String? {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "127.0.0.1" || trimmed.lowercased() == "localhost" {
            return nil
        }
        return trimmed
    }

    // MARK: - Private Helpers

    private static func parseSSHCommandTokens(
        _ tokens: [String],
        fallback: String
    ) -> ParsedSSHInput {
        var flagPort: Int?
        var flagUser: String?
        var destination: String?

        var index = 0
        var endOfOptions = false

        while index < tokens.count {
            let token = tokens[index]

            if !endOfOptions && token == "--" {
                endOfOptions = true
                index += 1
                continue
            }

            if !endOfOptions && token.hasPrefix("-") && token.count >= 2 {
                if token == "-p" {
                    if index + 1 < tokens.count {
                        if let parsed = parsePort(tokens[index + 1]) {
                            flagPort = parsed
                        }
                        index += 2
                    } else {
                        index += 1
                    }
                    continue
                }

                if token.hasPrefix("-p"), token.count > 2 {
                    let attached = String(token.dropFirst(2))
                    if let parsed = parsePort(attached) {
                        flagPort = parsed
                    }
                    index += 1
                    continue
                }

                if token == "-l" {
                    if index + 1 < tokens.count {
                        let candidate = tokens[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)
                        if !candidate.isEmpty {
                            flagUser = candidate
                        }
                        index += 2
                    } else {
                        index += 1
                    }
                    continue
                }

                if token.hasPrefix("-l"), token.count > 2 {
                    let attached = String(token.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !attached.isEmpty {
                        flagUser = attached
                    }
                    index += 1
                    continue
                }

                if sshOptionsWithArgument.contains(token) {
                    index += (index + 1 < tokens.count) ? 2 : 1
                    continue
                }

                // Other boolean flags (e.g. -v, -A, -N, -4, -6, -vvv) or option with attached value
                index += 1
                continue
            }

            if destination == nil {
                destination = token
            }
            index += 1
        }

        guard let rawDestination = destination, !rawDestination.isEmpty else {
            return ParsedSSHInput(username: nil, host: fallback, port: nil)
        }

        let parsed = parseEndpoint(rawDestination)
        let finalUser = parsed.username ?? flagUser
        let finalPort = flagPort ?? parsed.port
        return ParsedSSHInput(username: finalUser, host: parsed.host, port: finalPort)
    }

    private static func parseEndpoint(_ raw: String) -> ParsedSSHInput {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return ParsedSSHInput(username: nil, host: "", port: nil) }

        if working.lowercased().hasPrefix("ssh://") {
            working = String(working.dropFirst("ssh://".count))
            if let slashIndex = working.firstIndex(of: "/") {
                working = String(working[..<slashIndex])
            }
            working = working.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !working.isEmpty else { return ParsedSSHInput(username: nil, host: "", port: nil) }
        }

        let extractedUser: String?
        let hostPart: String
        if let atIndex = working.firstIndex(of: "@") {
            let user = String(working[..<atIndex])
            let remainder = String(working[working.index(after: atIndex)...])
            if !user.isEmpty && !user.contains(where: \.isWhitespace) && !remainder.isEmpty {
                extractedUser = user
                hostPart = remainder
            } else {
                extractedUser = nil
                hostPart = working
            }
        } else {
            extractedUser = nil
            hostPart = working
        }

        // Bracketed IPv6 notation: [2001:db8::1] or [2001:db8::1]:2222
        if hostPart.hasPrefix("["), let closeBracket = hostPart.firstIndex(of: "]") {
            let inside = String(hostPart[hostPart.index(after: hostPart.startIndex)..<closeBracket])
            let afterBracket = String(hostPart[hostPart.index(after: closeBracket)...])

            guard !inside.isEmpty else {
                return ParsedSSHInput(username: nil, host: working, port: nil)
            }

            if afterBracket.isEmpty {
                return ParsedSSHInput(username: extractedUser, host: inside, port: nil)
            }

            if afterBracket.hasPrefix(":") {
                let portStr = String(afterBracket.dropFirst())
                if let port = parsePort(portStr) {
                    return ParsedSSHInput(username: extractedUser, host: inside, port: port)
                }
                // Invalid port after bracketed IPv6: preserve raw input safely without corrupting.
                return ParsedSSHInput(username: nil, host: working, port: nil)
            }

            return ParsedSSHInput(username: nil, host: working, port: nil)
        }

        // Count colons to distinguish host:port from bare IPv6 literals (2+ colons).
        let colonCount = hostPart.reduce(0) { $0 + ($1 == ":" ? 1 : 0) }
        if colonCount == 1, let colonIndex = hostPart.firstIndex(of: ":") {
            let hostOnly = String(hostPart[..<colonIndex])
            let portStr = String(hostPart[hostPart.index(after: colonIndex)...])
            if !hostOnly.isEmpty, let port = parsePort(portStr) {
                return ParsedSSHInput(username: extractedUser, host: hostOnly, port: port)
            }
            // Invalid or non-numeric port: preserve input safely.
            return ParsedSSHInput(username: nil, host: working, port: nil)
        }

        // 0 colons (hostname / IPv4 / alias) or 2+ colons (bare IPv6 address)
        return ParsedSSHInput(username: extractedUser, host: hostPart, port: nil)
    }

    private static func tokenizeShellCommand(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaping = false

        for ch in input {
            if escaping {
                current.append(ch)
                escaping = false
                continue
            }

            if ch == "\\" && !inSingleQuote {
                escaping = true
                continue
            }

            if ch == "'" && !inDoubleQuote {
                inSingleQuote.toggle()
                continue
            }

            if ch == "\"" && !inSingleQuote {
                inDoubleQuote.toggle()
                continue
            }

            if ch.isWhitespace && !inSingleQuote && !inDoubleQuote {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }

            current.append(ch)
        }

        if !current.isEmpty {
            tokens.append(current)
        }

        return tokens
    }
}

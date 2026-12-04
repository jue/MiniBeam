import MiniBeamCore
import SwiftUI

struct LogDrawerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var store: AppStore
    @State private var searchQuery: String = ""
    @State private var isClearHovered = false

    private var availableSources: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in store.logs {
            if !seen.contains(entry.source) {
                seen.insert(entry.source)
                result.append(entry.source)
            }
        }
        return result.sorted()
    }

    private var filteredLogs: [LogEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.logs.filter { entry in
            if store.logWarningsOnly && !(entry.level == .error || entry.level == .warning) {
                return false
            }
            if let sourceFilter = store.logSourceFilter, entry.source != sourceFilter {
                return false
            }
            if !query.isEmpty {
                let matchesMessage = entry.message.localizedCaseInsensitiveContains(query)
                let matchesSource = entry.source.localizedCaseInsensitiveContains(query)
                let matchesDetail = entry.detail?.localizedCaseInsensitiveContains(query) ?? false
                if !matchesMessage && !matchesSource && !matchesDetail {
                    return false
                }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if filteredLogs.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(filteredLogs) { entry in
                            LogEntryCard(
                                entry: entry,
                                onCopy: {
                                    store.copyToPasteboard(
                                        formattedEntry(entry),
                                        feedback: "已复制该条日志"
                                    )
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                }
            }

            Divider()
            bottomBar
        }
        .task {
            await store.refreshLogs()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("运行日志")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("记录 Mutagen 同步会话、SSH 检测与微信 CLI 命令输出")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            // Search box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                TextField("搜索日志内容…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .frame(width: 185)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MiniBeamTheme.surfaceFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(MiniBeamTheme.subtleBorder, lineWidth: 1)
                    )
            )

            // Source menu picker
            Menu {
                Button {
                    store.logSourceFilter = nil
                } label: {
                    HStack {
                        Text("全部来源")
                        if store.logSourceFilter == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }

                if !availableSources.isEmpty {
                    Divider()
                    ForEach(availableSources, id: \.self) { src in
                        Button {
                            store.logSourceFilter = src
                        } label: {
                            HStack {
                                Text(src)
                                if store.logSourceFilter == src {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11.5))
                    Text(store.logSourceFilter ?? "全部来源")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .controlSize(.regular)
            .fixedSize()

            // Level segmented filter
            Picker("", selection: $store.logWarningsOnly) {
                Text("全部").tag(false)
                Text("告警与错误").tag(true)
            }
            .pickerStyle(.segmented)
            .controlSize(.regular)
            .labelsHidden()
            .frame(width: 150)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: store.logWarningsOnly ? "checkmark.seal" : "doc.text.magnifyingglass")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary.opacity(0.75))

            Text(emptyStateTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            if store.logWarningsOnly || store.logSourceFilter != nil || !searchQuery.isEmpty {
                Button("重置筛选条件") {
                    store.logWarningsOnly = false
                    store.logSourceFilter = nil
                    searchQuery = ""
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateTitle: String {
        if !searchQuery.isEmpty || store.logSourceFilter != nil {
            return "没有符合当前筛选条件的日志记录"
        }
        return store.logWarningsOnly ? "运行良好，暂无告警或错误日志" : "暂无运行日志"
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text(countSummary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Spacer()

            HoverIconButton(
                systemName: "arrow.clockwise",
                help: "刷新日志",
                size: 11.5,
                frameSize: 26
            ) {
                Task { await store.refreshLogs() }
            }

            Button {
                store.clearLogs()
            } label: {
                Text("清空日志")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isClearHovered && !store.logs.isEmpty ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isClearHovered && !store.logs.isEmpty ? Color.primary.opacity(0.07) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .disabled(store.logs.isEmpty)
            .opacity(store.logs.isEmpty ? 0.45 : 1)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isClearHovered = hovering
                }
            }

            Button("复制当前结果") {
                let text = filteredLogs.map(formattedEntry).joined(separator: "\n")
                store.copyToPasteboard(text, feedback: "已复制 \(filteredLogs.count) 条日志")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(filteredLogs.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(MiniBeamTheme.workspaceBar(for: colorScheme))
    }

    private var countSummary: String {
        if filteredLogs.count == store.logs.count {
            return "共 \(store.logs.count) 条日志"
        }
        return "显示 \(filteredLogs.count) / 共 \(store.logs.count) 条日志"
    }

    private func formattedEntry(_ entry: LogEntry) -> String {
        let time = entry.timestamp.ISO8601Format()
        let base = "[\(time)] [\(entry.level.rawValue.uppercased())] [\(entry.source)] \(entry.message)"
        if let detail = entry.detail, !detail.isEmpty {
            return "\(base)\n  \(detail)"
        }
        return base
    }
}

private struct LogEntryCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let entry: LogEntry
    let onCopy: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Text(levelBadgeText)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(levelColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(levelColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(entry.source)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)

                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: "复制该条日志",
                    size: 10.5,
                    frameSize: 22,
                    action: onCopy
                )
                .opacity(isHovered ? 1 : 0.4)
            }

            Text(entry.message)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(12)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(MiniBeamTheme.surfaceFill)
                    )
                    .padding(.top, 2)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.cardFill(for: colorScheme, surface: .workspace))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(levelColor)
                        .frame(width: 3)
                        .padding(.vertical, 9)
                        .padding(.leading, 8)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(
                            isHovered ? levelColor.opacity(0.28) : MiniBeamTheme.subtleBorder,
                            lineWidth: 1
                        )
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    private var levelColor: Color {
        switch entry.level {
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var levelBadgeText: String {
        switch entry.level {
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERR"
        }
    }
}

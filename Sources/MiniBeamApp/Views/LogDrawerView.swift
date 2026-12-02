import MiniBeamCore
import SwiftUI

struct LogDrawerView: View {
    private enum LogFilter: Hashable {
        case all
        case warningsAndErrors
    }

    @Bindable var store: AppStore
    @State private var filter: LogFilter = .all
    @State private var isBackHovered = false
    @State private var isClearHovered = false

    private var filteredLogs: [LogEntry] {
        switch filter {
        case .all:
            return store.logs
        case .warningsAndErrors:
            return store.logs.filter { $0.level == .error || $0.level == .warning }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if filteredLogs.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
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
                    .padding(11)
                }
                .frame(maxHeight: 460)
            }

            Divider()
            bottomBar
        }
        .task {
            await store.refreshLogs()
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                store.route = .dashboard
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("返回")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(isBackHovered ? .primary : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isBackHovered ? Color.primary.opacity(0.07) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isBackHovered = hovering
                }
            }

            Text("运行日志")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            Picker("", selection: $filter) {
                Text("全部").tag(LogFilter.all)
                Text("告警与错误").tag(LogFilter.warningsAndErrors)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(width: 148)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var emptyState: some View {
        VStack(spacing: 9) {
            Image(systemName: filter == .warningsAndErrors ? "checkmark.seal" : "doc.text")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary.opacity(0.75))

            Text(filter == .warningsAndErrors ? "暂无告警或错误日志" : "暂无运行日志")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Text("共 \(filteredLogs.count) 条日志")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                store.clearLogs()
            } label: {
                Text("清空日志")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isClearHovered && !store.logs.isEmpty ? .primary : .secondary)
                    .padding(.horizontal, 7)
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

            Button("复制全部") {
                let text = filteredLogs.map(formattedEntry).joined(separator: "\n")
                store.copyToPasteboard(text, feedback: "已复制 \(filteredLogs.count) 条日志")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(filteredLogs.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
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
    let entry: LogEntry
    let onCopy: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(levelBadgeText)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(levelColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(levelColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(entry.source)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(entry.timestamp, format: .dateTime.hour().minute().second())
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)

                HoverIconButton(
                    systemName: "doc.on.doc",
                    help: "复制该条日志",
                    size: 10,
                    frameSize: 20,
                    action: onCopy
                )
                .opacity(isHovered ? 1 : 0.35)
            }

            Text(entry.message)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if let detail = entry.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 1)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                .fill(MiniBeamTheme.cardFill)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(levelColor)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .padding(.leading, 8)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: MiniBeamTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(
                            isHovered ? levelColor.opacity(0.26) : MiniBeamTheme.subtleBorder,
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

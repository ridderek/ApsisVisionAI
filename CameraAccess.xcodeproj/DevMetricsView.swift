#if DEBUG
import SwiftUI
import UIKit

struct DevMetricsView: View {
    let events: [LiveAIService.MetricsEvent]
    var title: String? = nil
    private let maxCopyEvents = 50

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    // MARK: - Computed counters

    private var interruptsRequested: Int {
        events.filter {
            $0.kind == .interrupt &&
            $0.tags["phase"] == "requested"
        }.count
    }

    private var interruptsSent: Int {
        events.filter {
            $0.kind == .interrupt &&
            $0.tags["phase"] == "sent"
        }.count
    }

    private var interruptsSuppressed: Int {
        events.filter {
            $0.kind == .interrupt &&
            $0.tags["phase"] == "suppressed"
        }.count
    }

    private var cancelsRequested: Int {
        events.filter {
            $0.kind == .cancel
        }.count
    }

    private var cancelsSent: Int {
        events.filter {
            $0.kind == .cancel &&
            $0.tags["phase"] == "sent"
        }.count
    }

    private var cancelsAck: Int {
        events.filter {
            $0.kind == .cancel &&
            $0.tags["phase"] == "ack"
        }.count
    }

    private var sessionUpdateSent: Int {
        events.filter {
            $0.kind == .sessionUpdate &&
            $0.tags["phase"] == "sent"
        }.count
    }

    private var sessionUpdateAck: Int {
        events.filter {
            $0.kind == .sessionUpdate &&
            $0.tags["phase"] == "ack"
        }.count
    }

    private var dataChannelOpenedCount: Int {
        events.filter {
            $0.kind == .connection &&
            $0.tags["phase"] == "opened"
        }.count
    }

    private var dataChannelLastOpenedTime: String? {
        guard let last = events.last(where: {
            $0.kind == .connection &&
            $0.tags["phase"] == "opened"
        }) else { return nil }
        return timeFormatter.string(from: last.timestamp)
    }

    private var errorsCount: Int {
        events.filter {
            $0.kind == .error
        }.count
    }

    private var errorsLastMessage: String? {
        events.last(where: { $0.kind == .error })?.message
    }

    private var latencies: [Double] {
        events.compactMap {
            guard $0.kind == .latency,
                  let val = $0.numeric?["latencyMs"] else { return nil }
            return val
        }
    }

    private var lastLatencyMs: Double? {
        latencies.last
    }

    private var averageLatencyMs: Double? {
        guard !latencies.isEmpty else { return nil }
        return latencies.reduce(0, +) / Double(latencies.count)
    }

    // MARK: - Copy to clipboard

    private func copyEventsToClipboard() {
        let lastEvents = events.suffix(maxCopyEvents)
        let lines = lastEvents.map { event -> String in
            let timeStr = timeFormatter.string(from: event.timestamp)
            let kindStr = String(describing: event.kind)
            let tagsStr = event.tags.map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined(separator: ", ")
            let ctxStr = event.contextId.map { "ctx=\($0)" } ?? ""
            let msgStr = event.message ?? ""
            var parts: [String] = [timeStr, kindStr]
            if !tagsStr.isEmpty { parts.append(tagsStr) }
            if !ctxStr.isEmpty { parts.append(ctxStr) }
            if !msgStr.isEmpty { parts.append(msgStr) }
            return parts.joined(separator: " | ")
        }
        let text = lines.joined(separator: "\n")
        UIPasteboard.general.string = text
    }

    // MARK: - View body

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title ?? "Dev Metrics")
                    .font(.headline)
                Spacer()
                Button("Copy") {
                    copyEventsToClipboard()
                }
                .font(.subheadline)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(.systemGray5))
                .cornerRadius(6)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    metricChip(title: "Interrupts", subtitle: "\(interruptsRequested)/\(interruptsSent)/\(interruptsSuppressed)")
                    metricChip(title: "Cancels", subtitle: "\(cancelsRequested)/\(cancelsSent)/\(cancelsAck)")
                    metricChip(title: "Session Update", subtitle: "\(sessionUpdateSent)/\(sessionUpdateAck)")
                    metricChip(title: "Data Channel", subtitle: "\(dataChannelOpenedCount)\(dataChannelLastOpenedTime.map { " @ \($0)" } ?? "")")
                    metricChip(title: "Errors", subtitle: "\(errorsCount)\(errorsLastMessage.map { " \($0)" } ?? "")")
                    metricChip(title: "Latency (ms)", subtitle: {
                        if let last = lastLatencyMs, let avg = averageLatencyMs {
                            return String(format: "%.1f/%.1f", last, avg)
                        } else {
                            return "-"
                        }
                    }())
                }
                .padding(.horizontal)
            }

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(events.sorted(by: { $0.timestamp < $1.timestamp })) { event in
                        eventRow(event)
                            .padding(.horizontal)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .font(.system(size: 12, weight: .regular, design: .monospaced))
        .foregroundColor(Color.primary)
        .background(Color(.systemBackground))
    }

    // MARK: - Subviews

    @ViewBuilder
    private func metricChip(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(subtitle)
                .font(.caption)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.systemGray5))
        .cornerRadius(8)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func eventRow(_ event: LiveAIService.MetricsEvent) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(timeFormatter.string(from: event.timestamp))
                .frame(width: 90, alignment: .leading)
                .foregroundColor(.gray)

            Text(String(describing: event.kind))
                .frame(width: 90, alignment: .leading)
                .foregroundColor(.blue)

            if !event.tags.isEmpty {
                Text(event.tags
                    .map { "\($0.key)=\($0.value)" }
                    .sorted()
                    .joined(separator: ", "))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 100, alignment: .leading)
                    .foregroundColor(.secondary)
            }

            if let ctx = event.contextId {
                Text("ctx=\(ctx)")
                    .foregroundColor(.secondary)
            }

            if let msg = event.message {
                Text(msg)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(.primary)
            }

            Spacer()
        }
    }
}

// MARK: - LiveAIService.MetricsEvent stub for preview

#if DEBUG
extension LiveAIService {
    struct MetricsEvent: Identifiable {
        enum Kind: String, CustomStringConvertible, CaseIterable {
            case interrupt, cancel, sessionUpdate, connection, error, latency
            var description: String { rawValue }
        }

        var id = UUID()
        var timestamp: Date
        var kind: Kind
        var tags: [String: String]
        var contextId: String?
        var message: String?
        var numeric: [String: Double]?

        init(
            timestamp: Date = Date(),
            kind: Kind,
            tags: [String: String] = [:],
            contextId: String? = nil,
            message: String? = nil,
            numeric: [String: Double]? = nil
        ) {
            self.timestamp = timestamp
            self.kind = kind
            self.tags = tags
            self.contextId = contextId
            self.message = message
            self.numeric = numeric
            self.id = UUID()
        }
    }
}

struct DevMetricsView_Previews: PreviewProvider {
    static var sampleEvents: [LiveAIService.MetricsEvent] {
        [
            .init(timestamp: Date().addingTimeInterval(-15), kind: .interrupt, tags: ["phase": "requested"]),
            .init(timestamp: Date().addingTimeInterval(-14), kind: .interrupt, tags: ["phase": "sent"]),
            .init(timestamp: Date().addingTimeInterval(-13), kind: .interrupt, tags: ["phase": "suppressed"]),
            .init(timestamp: Date().addingTimeInterval(-12), kind: .cancel),
            .init(timestamp: Date().addingTimeInterval(-11), kind: .cancel, tags: ["phase": "sent"]),
            .init(timestamp: Date().addingTimeInterval(-10), kind: .cancel, tags: ["phase": "ack"]),
            .init(timestamp: Date().addingTimeInterval(-9), kind: .sessionUpdate, tags: ["phase": "sent"]),
            .init(timestamp: Date().addingTimeInterval(-8), kind: .sessionUpdate, tags: ["phase": "ack"]),
            .init(timestamp: Date().addingTimeInterval(-7), kind: .connection, tags: ["phase": "opened"]),
            .init(timestamp: Date().addingTimeInterval(-6), kind: .error, message: "Sample error message"),
            .init(timestamp: Date().addingTimeInterval(-5), kind: .latency, numeric: ["latencyMs": 123.4]),
            .init(timestamp: Date().addingTimeInterval(-4), kind: .latency, numeric: ["latencyMs": 98.2])
        ]
    }

    static var previews: some View {
        DevMetricsView(events: sampleEvents, title: "Developer Metrics")
            .frame(width: 600, height: 400)
    }
}
#endif

#endif

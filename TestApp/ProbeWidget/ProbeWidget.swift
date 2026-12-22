import SwiftUI
import WidgetKit

struct Entry: TimelineEntry { let date: Date }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now)], policy: .never))
    }
}

@main
struct ProbeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ProbeWidget", provider: Provider()) { _ in
            VStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").font(.largeTitle).foregroundStyle(.mint)
                Text("Extension signed").font(.caption.weight(.semibold))
            }
            .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Signet Probe")
        .description("Shows that the app extension was signed and installed.")
        .supportedFamilies([.systemSmall])
    }
}

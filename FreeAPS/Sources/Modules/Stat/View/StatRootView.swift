import SwiftDate
import SwiftUI
import Swinject

extension Stat {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        enum Duration: String, CaseIterable, Identifiable {
            case Today
            case Day
            case Week
            case Month
            case Total
            var id: Self { self }

            var start: NSDate {
                switch self {
                case .Today: return DateFilter.today.startDate
                case .Day: return DateFilter.day.startDate
                case .Week: return DateFilter.week.startDate
                case .Month: return DateFilter.month.startDate
                case .Total: return DateFilter.total.startDate
                }
            }
        }

        @State private var selectedDuration: Duration = .Today
        @Environment(\.dismiss) private var dismiss

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            VStack(spacing: 0) {
                // The pill moves first, then months of readings are fetched
                GlassSegmentsFirst(
                    items: Duration.allCases.map { ($0, NSLocalizedString($0.rawValue, comment: "")) },
                    selection: selectedDuration,
                    height: 34,
                    wait: 0.3
                ) { selectedDuration = $0 }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                ScrollView {
                    VStack(spacing: 12) {
                        ChartsView(
                            filter: selectedDuration.start,
                            $state.highLimit,
                            $state.lowLimit,
                            $state.units,
                            $state.layingChart
                        )
                        StatsView(
                            filter: selectedDuration.start,
                            $state.highLimit,
                            $state.lowLimit,
                            $state.units,
                            $state.overrideUnit
                        )
                        .equatable()
                    }
                    // Each period has its own readings
                    .id(selectedDuration)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
            .background { GlassPage(kind: .home) }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .navigationTitle("Statistics")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button("Close") { dismiss() })
        }
    }
}

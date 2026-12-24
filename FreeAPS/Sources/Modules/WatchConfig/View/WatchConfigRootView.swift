import SwiftUI
import Swinject

extension WatchConfig {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            GlassForm {
                Section(header: Text("Apple Watch")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Buttons on the watch")
                        GlassSegmentsFirst(
                            items: [
                                (WatchButtons.profile, NSLocalizedString("Profile", comment: "")),
                                (WatchButtons.target, NSLocalizedString("Target", comment: "")),
                                (WatchButtons.both, NSLocalizedString("Both", comment: ""))
                            ],
                            selection: state.watchButtons,
                            height: 34,
                            wait: 0.3
                        ) { state.watchButtons = $0 }
                    }
                    .padding(.vertical, 4)

                    GlassPicker(selection: $state.selectedAwConfig, label: Text("Display on Watch")) {
                        ForEach(AwConfig.allCases) { v in
                            Text(v.displayName).tag(v)
                        }
                    }

                    Toggle("Display Protein & Fat", isOn: $state.displayFatAndProteinOnWatch)

                    Toggle("Confirm Bolus Faster", isOn: $state.confirmBolusFaster)
                }

                Section(header: Text("Garmin Watch")) {
                    ForEach(state.devices, id: \.uuid) { device in
                        Text(device.friendlyName)
                    }
                    .onDelete(perform: onDelete)
                    Button("Add devices") {
                        state.selectGarminDevices()
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationTitle("Watch Configuration")
            .navigationBarTitleDisplayMode(.automatic)
        }

        private func onDelete(offsets: IndexSet) {
            state.devices.remove(atOffsets: offsets)
            state.deleteGarminDevice()
        }
    }
}

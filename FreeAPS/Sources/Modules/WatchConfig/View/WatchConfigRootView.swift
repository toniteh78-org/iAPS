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
                        Picker("Buttons on the watch", selection: $state.watchButtons) {
                            Text("Profile").tag(WatchButtons.profile)
                            Text("Target").tag(WatchButtons.target)
                            Text("Both").tag(WatchButtons.both)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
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

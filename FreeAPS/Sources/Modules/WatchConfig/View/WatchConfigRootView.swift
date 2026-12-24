import SwiftUI
import Swinject

extension WatchConfig {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        var body: some View {
            ScrollView {
                VStack(spacing: 11) {
                    GlassCaption(title: "Apple Watch")
                    buttonsCard
                    GlassGroup {
                        Menu {
                            Picker("Display on Watch", selection: $state.selectedAwConfig) {
                                ForEach(AwConfig.allCases) { Text($0.displayName).tag($0) }
                            }
                        } label: {
                            GlassLinkLabel(title: "Display on Watch", value: state.selectedAwConfig.displayName)
                        }
                        .buttonStyle(.plain)
                        GlassLine()
                        GlassToggleRow(title: "Display Protein & Fat", isOn: $state.displayFatAndProteinOnWatch)
                        GlassLine()
                        GlassToggleRow(title: "Confirm Bolus Faster", isOn: $state.confirmBolusFaster)
                    }

                    GlassCaption(title: "Garmin Watch")
                    garminCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background { GlassPage(kind: .home) }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationTitle("Watch Configuration")
            .navigationBarTitleDisplayMode(.inline)
        }

        private var buttonsCard: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Buttons on the watch")
                    .font(.system(size: 16.5, weight: .medium))
                    .foregroundStyle(theme.label)
                Picker("Buttons on the watch", selection: $state.watchButtons) {
                    Text("Profile").tag(WatchButtons.profile)
                    Text("Target").tag(WatchButtons.target)
                    Text("Both").tag(WatchButtons.both)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(22)
        }

        private var garminCard: some View {
            GlassGroup {
                ForEach(state.devices, id: \.uuid) { device in
                    HStack(spacing: 8) {
                        Text(device.friendlyName ?? "")
                            .font(.system(size: 16.5, weight: .medium))
                            .foregroundStyle(theme.label)
                        Spacer(minLength: 8)
                        Button {
                            state.devices.removeAll { $0.uuid == device.uuid }
                            state.deleteGarminDevice()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(theme.lowText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Delete"))
                    }
                    .frame(minHeight: 50)
                    GlassLine()
                }
                Button { state.selectGarminDevices() } label: { GlassLinkLabel(title: "Add devices") }
                    .buttonStyle(.plain)
            }
        }
    }
}

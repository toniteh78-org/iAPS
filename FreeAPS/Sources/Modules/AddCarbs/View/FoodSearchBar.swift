import Combine
import PhotosUI
import SwiftUI

struct FoodSearchBar: View {
    @ObservedObject var rootState: AddCarbs.StateModel
    @ObservedObject var state: FoodSearchStateModel
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                if state.showSavedFoods {
                    Image(systemName: FoodItemSource.database.icon)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 36, height: 36)
                        .foregroundColor(.secondary)
                } else if state.isBarcode {
                    Image(systemName: FoodItemSource.barcode.icon)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 36, height: 36)
                        .foregroundColor(.secondary)
                } else if !rootState.ai {
                    Image(systemName: FoodItemSource.search.icon)
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 36, height: 36)
                        .foregroundColor(.secondary)
                } else {
                    // ai/search toggle
                    Button {
                        state.aiTextAnalysis.toggle()
                    } label: {
                        Image(
                            systemName: state.aiTextAnalysis ? FoodItemSource.aiText.icon : FoodItemSource.search.icon
                        )
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(state.isBarcode ? .blue.opacity(0.5) : (state.aiTextAnalysis ? .purple : .blue))
                        .frame(width: 36, height: 36)
                        .glassCapsule(tint: state.aiTextAnalysis ? .purple : .blue, strength: 0.2)
                    }
                    .buttonStyle(PlainButtonStyle())
                }

                HStack(spacing: 10) {
                    ZStack {
                        if state.foodSearchText.isEmpty {
                            // "fake" placeholder; TODO: fix DismissableTextField to update the placeholder dynamically
                            HStack {
                                Text(
                                    state
                                        .showSavedFoods ? NSLocalizedString("Search saved foods...", comment: "") :
                                        (
                                            rootState.ai && state.aiTextAnalysis ?
                                                NSLocalizedString("Ask AI...", comment: "") :
                                                NSLocalizedString("Search foods...", comment: "")
                                        )
                                )
                                .foregroundStyle(theme.secondary)
                                Spacer()
                            }
                        }
                        DismissableTextField(
                            "",
                            text: $state.foodSearchText,
                            textFieldDidBeginEditing: {
                                state.showingFoodSearch = true
                            },
                            returnKeyType: .search,
                            liveEditing: true,
                            onSubmit: {
                                state.searchByText(query: state.foodSearchText, useAI: rootState.ai)
                                state.showingFoodSearch = true
                            }
                        )
                    }

                    if !state.foodSearchText.isEmpty {
                        Button(action: {
                            state.foodSearchText = ""
                        }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(.secondary.opacity(0.6))
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(.trailing, offersImport ? 0 : 14)
                .padding(.vertical, 12)

                if offersImport { importButton.padding(.trailing, 5) }
            }
            .padding(.leading, 5)
            .glassCapsule()

            if !state.showSavedFoods, state.latestMultipleSelectSearch == nil {
                HStack(spacing: 7) {
                    tile("New", FoodItemSource.manual.icon, .green) {
                        state.showManualEntry = true
                        state.showingFoodSearch = true
                    }

                    tile("Saved ones", FoodItemSource.database.icon, .orange) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            state.showSavedFoods = true
                            state.showingFoodSearch = true
                        }
                    }

                    tile("Barcode", FoodItemSource.barcode.icon, .blue) {
                        state.showingFoodSearch = true
                        state.foodSearchRoute = .barcodeScanner
                    }

                    if rootState.ai {
                        tileLabel("Photo", "camera.fill", .purple)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                UIApplication.shared.endEditing()
                                state.foodSearchRoute = .camera
                                state.showingFoodSearch = true
                            }
                            .contextMenu {
                                Button {
                                    UIApplication.shared.endEditing()
                                    state.foodSearchRoute = .camera
                                    state.showingFoodSearch = true
                                } label: {
                                    Label("Take Photo", systemImage: "camera")
                                }

                                Button {
                                    UIApplication.shared.endEditing()
                                    showPhotoPicker = true
                                    state.showingFoodSearch = true
                                } label: {
                                    Label("Choose from Library", systemImage: "photo.on.rectangle")
                                }

                                Divider()

                                Button {
                                    UIApplication.shared.endEditing()
                                    state.forceShowCommentForNextImage = true
                                    state.foodSearchRoute = .camera
                                    state.showingFoodSearch = true
                                } label: {
                                    Label("Photo (+ comment)", systemImage: "camera.badge.ellipsis")
                                }

                                Button {
                                    UIApplication.shared.endEditing()
                                    state.forceShowCommentForNextImage = true
                                    showPhotoPicker = true
                                    state.showingFoodSearch = true
                                } label: {
                                    Label("Library (+ comment)", systemImage: "square.and.pencil")
                                }
                            }
                            .photosPicker(
                                isPresented: $showPhotoPicker,
                                selection: $selectedPhotoItem,
                                matching: .images
                            )

                        tile("Voice", "mic.fill", .indigo) {
                            state.foodSearchRoute = .voiceInput
                            state.showingFoodSearch = true
                        }
                    }
                }
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let selectedPhotoItem = newItem else { return }
            Task {
                if let data = try await selectedPhotoItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data)
                {
                    state.handleImageCaptured(image: image, fromCamera: false)
                    self.selectedPhotoItem = nil
                }
            }
        }
    }

    /// In the free end of the field, so nothing below moves. While something is written its place belongs to the cross.
    private var offersImport: Bool {
        state.foodSearchText.isEmpty && !state.showSavedFoods && state.latestMultipleSelectSearch == nil
    }

    private var importButton: some View {
        Button {
            UIApplication.shared.endEditing()
            state.importFromClaude()
        } label: {
            ZStack {
                Image(systemName: "clipboard").font(.system(size: 20, weight: .medium))
                Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold)).offset(y: 2)
            }
            .foregroundColor(.purple)
            .frame(width: 36, height: 36)
            .glassCapsule(tint: .purple, strength: 0.2)
            .contentShape(Circle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("Import from Claude"))
    }

    private func tile(
        _ title: LocalizedStringKey,
        _ icon: String,
        _ color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            UIApplication.shared.endEditing()
            action()
        } label: {
            tileLabel(title, icon, color)
        }
        .buttonStyle(.plain)
    }

    private func tileLabel(_ title: LocalizedStringKey, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .frame(height: 22)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 58)
        .glassCard(18, tint: color, strength: 0.18)
        .contentShape(Rectangle())
    }
}

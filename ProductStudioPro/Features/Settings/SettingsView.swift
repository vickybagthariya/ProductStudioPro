import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var session: CaptureSessionStore
    @State private var showExportCustomSizeSheet = false
    #if DEBUG
    @State private var showCaptureQualityCompare = false
    @State private var showCameraFoundationLab = false
    @AppStorage(ProductCameraRearPolicy.defaultsKey) private var cameraRearPolicyRaw = ProductCameraRearPolicy.automatic.rawValue
    #endif

    var body: some View {
        AppScreenScaffold(
            title: "Settings",
            subtitle: "Defaults for capture, polish, backgrounds, and export",
            showsHome: false,
            onBack: { session.popNavigation() },
            onHome: { session.goHome() },
            layout: .scroll
        ) {
            // 1. Capture
            DSSectionCard(title: "Capture Settings", icon: "camera.fill") {
                Toggle("Vibrate", isOn: $session.vibrateEnabled)
                    .tint(DS.ColorToken.accent)
                DSDivider()
                Toggle("Beep", isOn: $session.beepEnabled)
                    .tint(DS.ColorToken.accent)
                DSDivider()
                Picker("Batch Mode camera", selection: Binding(
                    get: { session.batchAutoOpenCamera ? BatchAutoOpenCameraPreference.automatic : BatchAutoOpenCameraPreference.manual },
                    set: { session.setBatchAutoOpenPreference($0) }
                )) {
                    ForEach(BatchAutoOpenCameraPreference.allCases) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                .tint(DS.ColorToken.accent)
                DSHelperText(BatchAutoOpenCameraPreference.automatic.settingsDescription + " When System Camera is selected, flash and front/back settings are remembered between batch captures.")
                DSDivider()
                Picker("Camera Engine", selection: $session.cameraEngine) {
                    ForEach(CameraEnginePreference.allCases) { engine in
                        Text(engine.title).tag(engine)
                    }
                }
                .tint(DS.ColorToken.accent)
                DSHelperText(session.cameraEngine.settingsDescription)
            }

            // 2. Naming
            DSSectionCard(title: "Barcode & Naming", icon: "barcode.viewfinder") {
                HStack {
                    Text("Save image name by")
                        .font(DS.TypeScale.body)
                        .foregroundStyle(DS.ColorToken.label)
                    Spacer()
                    Picker("", selection: $session.imageNamingMode) {
                        ForEach(ImageNamingMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .tint(DS.ColorToken.accent)
                }
                DSHelperText("Recommended: Scan UPC. Random and auto-generated names use your app display name as a prefix plus a date-time stamp. Use Manual when barcode is missing.")
            }

            // 3. Multi-angle
            DSSectionCard(title: "Multi-Angle Photos", icon: "square.stack.3d.up.fill") {
                Toggle("Multi-Angle Mode", isOn: $session.multiAngleEnabled)
                    .tint(DS.ColorToken.accent)
                if session.multiAngleEnabled {
                    DSDivider()
                    DSHelperText("Captures each selected angle first, then one UPC names the set as UPC-1, UPC-2, …. Badges still show Front / Back / Side. Toggle also available on the capture screen.")
                    ForEach(ProductAngle.captureAngles) { angle in
                        Toggle(angle.rawValue, isOn: Binding(
                            get: { session.enabledAngles.contains(angle) },
                            set: { session.toggleAngle(angle, enabled: $0) }
                        ))
                        .tint(DS.ColorToken.accent)
                    }
                }
            }

            // 4. Photo Quality — session defaults for new captures / imports
            DSSectionCard(title: "Photo Quality", icon: "wand.and.stars") {
                DSHelperText("Defaults for new captures and imports. Standard Clean is fast and memory-light — tuned for smooth performance on large sessions.")

                Toggle("Auto Background Removal", isOn: $session.autoBackgroundRemoval)
                    .tint(DS.ColorToken.accent)
                DSDivider()
                Toggle("AI Polish on new photos", isOn: $session.productPolishEnabled)
                    .tint(DS.ColorToken.accent)
                DSHelperText("When on, new captures and imports get one-tap Enhance automatically. Tap Enhance in Preview to re-run polish anytime.")
                DSDivider()
                Toggle("Subject Lift (Preview)", isOn: $session.subjectLiftEnabledInPreview)
                    .tint(DS.ColorToken.accent)
                DSHelperText("Optional Photos-style long-press subject lift in Preview (after background removal). Off by default. Automatically pauses under high memory pressure, Low Power Mode, or when the phone is hot.")

                DSDivider()
                DSDropdownActionMenu(
                    label: {
                        HStack {
                            Text("Default style filter")
                                .foregroundStyle(DS.ColorToken.label)
                            Spacer()
                            Text(session.preferredExportPhotoFilter == .none || session.preferredExportPhotoFilter == .standard
                                  ? "Original"
                                  : session.preferredExportPhotoFilter.rawValue)
                                .foregroundStyle(DS.ColorToken.secondaryLabel)
                                .lineLimit(1)
                        }
                    },
                    items: ExportPhotoFilter.pickerCases.map { filter in
                        let title = (filter == .none || filter == .standard) ? "Original" : filter.rawValue
                        let selected = session.preferredExportPhotoFilter == filter
                            || (filter == .none && session.preferredExportPhotoFilter == .standard)
                        return DSDropdownActionItem.action(filter.rawValue, title, isSelected: selected)
                    },
                    prefersFullWidth: true
                ) { item in
                    if let filter = ExportPhotoFilter(rawValue: item.id) {
                        session.preferredExportPhotoFilter = filter == .standard ? .none : filter
                    }
                }
                DSHelperText("Applied to new captures and imports only. Home templates do not change this (App Defaults resets it to Original).")

                DSDivider()
                Button("Reset polish & filter to defaults") {
                    session.productPolishEnabled = true
                    session.preferredExportPhotoFilter = .none
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
                DSHelperText("Sets Product Polish on and the style filter back to Original (the app baseline). Does not change photos already in the queue.")
            }

            // Performance tips — fast+good profile guidance for large sessions.
            DSSectionCard(title: "Performance Tips", icon: "gauge.with.dots.needle.67percent") {
                DSHelperText("This app favors speed and lower memory pressure over maximum resolution:")
                VStack(alignment: .leading, spacing: DS.Space.stack - 2) {
                    Label("Keep sessions smaller — export finished photos, then clear or start a new session folder.", systemImage: "folder.badge.minus")
                    Label("Close Preview / Markup when done editing, especially during bulk import.", systemImage: "xmark.circle")
                    Label("Avoid Low Power Mode during heavy capture or export — it slows processing further.", systemImage: "battery.100")
                }
                .font(DS.TypeScale.caption)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
            }

            // 5. Background defaults (designer lives in Format Background / Home templates)
            DSSectionCard(title: "Background Defaults", icon: "paintpalette.fill") {
                DSHelperText("Design backgrounds in Preview → Format Background, or apply a Home template. Settings only control the session starting point.")

                Button("Reset default background to White") {
                    session.resetBackgroundStyleToDefaultWhite()
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)

                DSDivider()
                Toggle("Reset background to white on launch", isOn: $session.resetBackgroundToWhiteOnLaunch)
                    .tint(DS.ColorToken.accent)
                DSHelperText("Off (recommended): keep your last background when the app reopens. On: every cold launch starts from white.")
            }

            // 6. Export defaults + canvas
            DSSectionCard(title: "Export Defaults", icon: "square.and.arrow.up.fill") {
                VStack(alignment: .leading, spacing: DS.Space.stack) {
                    Text("Resolution")
                        .font(DS.TypeScale.caption.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                        .textCase(.uppercase)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(ExportResolutionPreset.allCases.filter { $0 != .custom }) { preset in
                            DSSegmentedChip(
                                title: preset.displayName,
                                isSelected: session.exportDefaults.resolutionPreset == preset
                            ) {
                                session.exportDefaults.resolutionPreset = preset
                            }
                        }
                    }
                    Text(session.exportDefaults.resolutionPreset.displayName)
                        .font(DS.TypeScale.body.weight(.semibold))
                    if let edge = session.exportDefaults.resolutionPreset.squareLongEdge {
                        Text("\(edge) × \(edge)")
                            .font(DS.TypeScale.caption)
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                    }
                }

                DSDivider()

                VStack(alignment: .leading, spacing: DS.Space.stack) {
                    Text("Quality")
                        .font(DS.TypeScale.caption.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                        .textCase(.uppercase)
                    HStack(spacing: 8) {
                        ForEach(ExportQualityPreset.allCases) { preset in
                            DSSegmentedChip(
                                title: preset.displayName,
                                isSelected: session.exportDefaults.qualityPreset == preset
                            ) {
                                session.exportDefaults.qualityPreset = preset
                            }
                        }
                    }
                    Text("\(session.exportDefaults.qualityPreset.displayName) · \(session.exportDefaults.qualityPreset.qualityLabel)")
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                }

                Button {
                    showExportCustomSizeSheet = true
                } label: {
                    Label("More Sizes / Custom", systemImage: "slider.horizontal.3")
                        .font(DS.TypeScale.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.ColorToken.accent)

                DSHelperText("Export defaults apply to new exports and Queue metadata. Preview canvas stays lightweight (~1200). You can override resolution and quality per export.")
            }
            .sheet(isPresented: $showExportCustomSizeSheet) {
                ExportCustomSizeSheet(configuration: $session.exportDefaults)
            }

            DSSectionCard(title: "Canvas", icon: "aspectratio") {
                DSDropdownActionMenu(
                    label: {
                        Label("Canvas presets", systemImage: "aspectratio")
                            .foregroundStyle(DS.ColorToken.label)
                    },
                    items: CanvasPresetCatalog.settingsActionItems(
                        currentWidth: session.outputCanvasWidth,
                        currentHeight: session.outputCanvasHeight
                    ),
                    prefersFullWidth: true
                ) { item in
                    if let preset = CanvasPresetCatalog.all.first(where: { $0.id == item.id }) {
                        let clamped = CanvasPresetCatalog.clampDimensions(width: preset.width, height: preset.height)
                        session.outputCanvasWidth = clamped.width
                        session.outputCanvasHeight = clamped.height
                    }
                }

                HStack(spacing: DS.Space.stack) {
                    Stepper(
                        "Width \(session.outputCanvasWidth)",
                        value: Binding(
                            get: { session.outputCanvasWidth },
                            set: { session.outputCanvasWidth = $0 }
                        ),
                        in: CanvasPresetCatalog.dimensionBounds,
                        step: 100
                    )
                    Stepper(
                        "Height \(session.outputCanvasHeight)",
                        value: Binding(
                            get: { session.outputCanvasHeight },
                            set: { session.outputCanvasHeight = $0 }
                        ),
                        in: CanvasPresetCatalog.dimensionBounds,
                        step: 100
                    )
                }
                .font(DS.TypeScale.caption)

                VStack(alignment: .leading, spacing: DS.Space.stack - 2) {
                    HStack {
                        Text("Canvas Fill")
                            .font(DS.TypeScale.body)
                            .foregroundStyle(DS.ColorToken.label)
                        Spacer()
                        Text("\(Int(session.outputFillRatio * 100))%")
                            .font(DS.TypeScale.caption)
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                    }
                    Slider(
                        value: Binding(
                            get: { session.outputFillRatio },
                            set: { session.outputFillRatio = $0 }
                        ),
                        in: 0.80...1.0,
                        step: 0.01
                    )
                    .tint(DS.ColorToken.accent)
                }

                DSHelperText("Canvas controls preview composition and subject fill — not final export resolution. Recommended: ~1200 × 1200, ~95% fill.")
            }

            DSSectionCard(title: "Sharing", icon: "square.and.arrow.up.on.square") {
                DSHelperText("From Queue, choose resolution and quality, then share ZIP (JPG + CSV), JPG, PNG cutouts, or CSV only via the iOS share sheet.")
            }

            // 8. Branding
            DSSectionCard(title: "Custom Branding", icon: "paintbrush.pointed.fill") {
                Toggle("Enable Custom Branding on Home Screen", isOn: $session.showBranding)
                    .tint(DS.ColorToken.accent)
                DSDivider()

                TextField("Your Business Name", text: $session.businessName)
                    .textInputAutocapitalization(.words)
                    .textFieldStyle(.roundedBorder)
                    .dsSemanticTextField()

                TextField("Your Tagline / Developer Line", text: $session.developerLine)
                    .textInputAutocapitalization(.words)
                    .textFieldStyle(.roundedBorder)
                    .dsSemanticTextField()

                DSHelperText("Shows on Home when enabled — not stamped on catalog images. Use Brand Kit on Home for image watermarks.")
                DSDivider()
                Button {
                    session.navigationPath.append(AppRoute.brandMark)
                } label: {
                    Label("Open Brand Kit", systemImage: "seal")
                }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
            }

            // Sessions soft-limit note
            DSSectionCard(title: "Sessions", icon: "folder") {
                DSHelperText("Queues are per named session (soft limit \(CaptureSessionStore.CatalogSessionLimits.softQueueCap) photos each). Capture and imports go into the active session. Manage sessions from Home or the folder control in Queue.")
            }

            #if DEBUG
            debugCalibrationSection
            debugCameraFoundationSection
            #endif
        }
        .navigationBarHidden(true)
    }

    #if DEBUG
    private var debugCalibrationSection: some View {
        DSSectionCard(title: "DEBUG — Capture Sharpness", icon: "scope") {
            DSHelperText("DEBUG calibration. Mark Sharp/Soft and compare against the production classifier. Tester labels never change Queue status.")
            Button {
                showCaptureQualityCompare = true
            } label: {
                Label("Capture Quality Compare", systemImage: "square.split.2x1")
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showCaptureQualityCompare) {
            CaptureQualityCompareView()
        }
    }

    private var debugCameraFoundationSection: some View {
        DSSectionCard(title: "DEBUG — Product Camera Foundation Lab", icon: "camera.aperture") {
            DSHelperText("DEBUG Adaptive/Fusion lab. Uses the same production Camera Foundation kernel as Single Capture. Close waits for session stop.")
            Button {
                showCameraFoundationLab = true
            } label: {
                Label("Open Camera Foundation Lab", systemImage: "camera.viewfinder")
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: .infinity)
            DSDivider()
            Picker("DEBUG rear camera override", selection: cameraRearPolicyBinding) {
                ForEach(ProductCameraRearPolicy.allCases) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            .tint(DS.ColorToken.accent)
            DSHelperText("Leave on Production Automatic. Force Wide Only is a regression override. Release always uses Production Automatic, regardless of this setting.")
        }
        .fullScreenCover(isPresented: $showCameraFoundationLab) {
            ProductCameraFoundationLabView()
        }
    }

    private var cameraRearPolicyBinding: Binding<ProductCameraRearPolicy> {
        Binding(
            get: { ProductCameraRearPolicy.fromStored(cameraRearPolicyRaw) },
            set: { cameraRearPolicyRaw = $0.rawValue }
        )
    }
    #endif
}

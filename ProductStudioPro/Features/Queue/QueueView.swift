import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct QueueView: View {
    @EnvironmentObject private var session: CaptureSessionStore
    @EnvironmentObject private var loadingState: LoadingStateManager
    @StateObject private var exportProgress = ExportProgressController()
    @State private var sharePayload: SharePayload?
    @State private var previewIndex: Int?
    @State private var replacingProduct: CapturedProduct?
    @State private var showReplaceCamera = false
    @State private var showClearConfirm = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showSyncLookSheet = false
    @State private var syncLookSource: CapturedProduct?
    @State private var renamingProduct: CapturedProduct?
    @State private var renameText = ""
    @State private var metadataEditingProductID: UUID?
    @State private var isSelectionMode = false
    @State private var selectedProductIDs: Set<UUID> = []
    @State private var showBulkDeleteConfirm = false
    @State private var showBulkResetConfirm = false
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @FocusState private var isSearchFieldFocused: Bool
    @State private var queueFilter: QueueDashboardFilter = .all
    @State private var sortOption: QueueSortOption = .newestFirst
    @State private var groupByUPC = false
    /// When non-nil, full-width export sheet offers format choices for these products.
    @State private var shareDialogProducts: [CapturedProduct]?
    @State private var exportSheetConfiguration = ExportConfiguration.productionDefault
    @State private var pendingCSVFormatAsk: ShareCSVFormatAsk?
    @State private var postShareRemovalCandidates: [UUID] = []
    @State private var showPostShareRemoveConfirm = false
    @State private var showGroupedCoverEditor = false
    @State private var showGroupedCoverNamePrompt = false
    @State private var groupedCoverNameText = ""
    @State private var groupedCoverEditingProductID: UUID?
    @State private var groupedCoverExistingLayout: CompositeBundleLayout?
    @State private var groupedCoverNamePromptError = false
    @State private var showSessionManager = false
    @State private var showAddToSessionSheet = false
    @State private var showPasteOrURLSheet = false
    @State private var pasteURLText = ""
    @State private var showImportError = false
    @State private var importErrorMessage = ""
    @State private var showAddToFolderSheet = false
    @State private var folderMoveToast: String?
    /// Set when an export targets the current selection; cleared after share completes or cancels.
    @State private var exitSelectionAfterSuccessfulExport = false

    var body: some View {
        queueNavigationStack
            .onDisappear {
                session.cancelActiveBulkWork()
            }
    }

    private var queueNavigationStack: some View {
        queueMainColumn
        .navigationBarHidden(true)
        .onChange(of: selectedPhotoItems) { _, newItems in
            if !newItems.isEmpty { showAddToSessionSheet = false }
            importSelectedPhotos(newItems)
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            importFiles(result)
        }
        .alert("Edit image name", isPresented: Binding(
            get: { renamingProduct != nil },
            set: { if !$0 { renamingProduct = nil } }
        )) {
            TextField("Image name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingProduct = nil }
            Button("Save") {
                if let product = renamingProduct { session.renameProduct(product, to: renameText) }
                renamingProduct = nil
            }
        } message: {
            Text("This updates the exported .jpg filename. You can change it even after UPC scan or import.")
        }
        .alert("Clear queue?", isPresented: $showClearConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Queue", role: .destructive) { session.clearQueue() }
        } message: { Text("This removes all queued products from this session.") }
        .alert("Delete selected images?", isPresented: $showBulkDeleteConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                session.removeProducts(ids: selectedProductIDs)
                selectedProductIDs.removeAll()
                isSelectionMode = false
            }
        } message: { Text("This removes the selected images from the queue only.") }
        .alert("Reset selected images?", isPresented: $showBulkResetConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Selected") {
                previewIndex = nil
                session.resetProductsToOriginal(ids: selectedProductIDs)
            }
        } message: {
            Text("Reprocesses each selected image from its original photo using your current session settings. Filters, rotation, and markup edits are cleared.")
        }
        .sheet(isPresented: $showSyncLookSheet) {
            if let source = syncLookSource {
                SyncLookSheet(
                    source: source,
                    targetIDs: selectedProductIDs,
                    onSync: {
                        session.matchLook(from: source, to: selectedProductIDs)
                    }
                )
                .environmentObject(session)
            }
        }
        .fullScreenCover(isPresented: $exportProgress.isPresented) {
            ExportProgressView(controller: exportProgress) {
                exportProgress.requestCancel()
            }
        }
        .sheet(item: $sharePayload, onDismiss: {
            clearExportUIState()
            // Dismiss without ActivityView completion (e.g. swipe-away) preserves selection.
            exitSelectionAfterSuccessfulExport = false
        }) { payload in
            ActivityView(activityItems: payload.items) { _, completed, _, _ in
                Task { @MainActor in
                    let shouldExitSelection = completed && exitSelectionAfterSuccessfulExport
                    sharePayload = nil
                    clearExportUIState()
                    if shouldExitSelection {
                        withAnimation(PSDesignMotion.springSoft) {
                            selectedProductIDs.removeAll()
                            isSelectionMode = false
                        }
                    }
                    exitSelectionAfterSuccessfulExport = false
                    if completed, !payload.productIDsForRemovalPrompt.isEmpty {
                        postShareRemovalCandidates = payload.productIDsForRemovalPrompt
                        showPostShareRemoveConfirm = true
                    }
                }
            }
            .onAppear { exportProgress.notifyShareSheetPresented() }
            .presentationBackgroundInteraction(.disabled)
        }
        .alert("Remove shared images from the queue?", isPresented: $showPostShareRemoveConfirm) {
            Button("Keep in queue", role: .cancel) { postShareRemovalCandidates = [] }
            Button("Remove from queue", role: .destructive) {
                let ids = Set(postShareRemovalCandidates)
                session.removeProducts(ids: ids)
                selectedProductIDs.subtract(ids)
                postShareRemovalCandidates = []
            }
        } message: {
            Text("You finished sharing \(postShareRemovalCandidates.count) item(s). Remove them from Product Studio Pro’s queue? This does not delete files you saved elsewhere.")
        }
        .sheet(isPresented: Binding(
            get: { previewIndex != nil },
            set: { if !$0 { previewIndex = nil } }
        )) {
            ImagePreviewPagerView(initialIndex: previewIndex ?? 0)
                .environment(\.loadingState, loadingState)
        }
        .fullScreenCover(isPresented: $showReplaceCamera) {
            CameraCaptureView(
                settings: session.preferredCameraSettings,
                onSettingsCaptured: { settings in
                    session.rememberCameraPreferences(from: settings)
                },
                onCapture: { image in
                    if let product = replacingProduct { session.replaceImage(for: product, with: image) }
                    replacingProduct = nil
                    showReplaceCamera = false
                },
                onCancel: {
                    replacingProduct = nil
                    showReplaceCamera = false
                }
            )
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showGroupedCoverEditor) {
            GroupedCoverEditorSheet(
                sourceProducts: groupedCoverSourceProducts,
                canvasWidth: GroupedCoverDefaults.canvasWidth,
                canvasHeight: GroupedCoverDefaults.canvasHeight,
                fillRatio: session.outputFillRatio,
                backgroundFillSpec: BackgroundFillSpec.fromLegacy(
                    style: session.backgroundCanvasStyle,
                    hexes: session.gradientColorHexes
                ),
                primaryColor: session.backgroundColor,
                secondaryColor: session.secondaryBackgroundColor,
                coverName: groupedCoverNameText,
                existingLayout: groupedCoverExistingLayout,
                editingProductID: groupedCoverEditingProductID,
                onSave: { image, layout in
                    let sources = groupedCoverSourceProducts
                    if let editingID = groupedCoverEditingProductID {
                        session.updateGroupedCover(
                            productID: editingID,
                            compositeImage: image,
                            layout: layout,
                            name: groupedCoverNameText
                        )
                    } else {
                        let item = session.insertGroupedCover(
                            compositeImage: image,
                            layout: layout,
                            sourceProducts: sources,
                            name: groupedCoverNameText
                        )
                        isSelectionMode = false
                        selectedProductIDs.removeAll()
                        if let idx = session.products.firstIndex(where: { $0.id == item.id }) {
                            previewIndex = idx
                        }
                    }
                    groupedCoverEditingProductID = nil
                    groupedCoverExistingLayout = nil
                },
                onCancel: {
                    groupedCoverEditingProductID = nil
                    groupedCoverExistingLayout = nil
                }
            )
        }
        .sheet(isPresented: $showGroupedCoverNamePrompt) {
            groupedCoverNameEntrySheet
        }
        .sheet(isPresented: Binding(
            get: { metadataEditingProductID != nil },
            set: { if !$0 { metadataEditingProductID = nil } }
        )) {
            if let id = metadataEditingProductID {
                ProductMetadataEditorView(productID: id)
                    .environmentObject(session)
            }
        }
        .sheet(isPresented: shareDialogPresented) {
            if let products = shareDialogProducts {
                ExportConfigurationSheet(
                    title: shareDialogTitle,
                    products: products,
                    isSingleImage: products.count <= 1,
                    configuration: $exportSheetConfiguration,
                    onZip: {
                        shareZip(products: products, configuration: exportSheetConfiguration)
                        shareDialogProducts = nil
                    },
                    onJPG: {
                        pendingCSVFormatAsk = .jpg(products, exportSheetConfiguration)
                        shareDialogProducts = nil
                    },
                    onPNG: {
                        pendingCSVFormatAsk = .png(products, exportSheetConfiguration)
                        shareDialogProducts = nil
                    },
                    onCSV: {
                        shareCSVOnly(products: products, configuration: exportSheetConfiguration)
                        shareDialogProducts = nil
                    },
                    onCancel: {
                        shareDialogProducts = nil
                        exitSelectionAfterSuccessfulExport = false
                    }
                )
            }
        }
        .alert("Include CSV manifest?", isPresented: pendingCSVAskPresented) {
            Button("Images + CSV") {
                guard let ask = pendingCSVFormatAsk else { return }
                share(products: ask.products, includeCSV: true, format: ask.format, configuration: ask.configuration)
                pendingCSVFormatAsk = nil
            }
            Button("Images only") {
                guard let ask = pendingCSVFormatAsk else { return }
                share(products: ask.products, includeCSV: false, format: ask.format, configuration: ask.configuration)
                pendingCSVFormatAsk = nil
            }
            Button("Cancel", role: .cancel) {
                pendingCSVFormatAsk = nil
                exitSelectionAfterSuccessfulExport = false
            }
        } message: {
            Text(pendingCSVFormatAsk?.format == .png
                 ? "PNG exports keep transparency when backgrounds were removed. Add a CSV inventory list?"
                 : "Add a CSV inventory list alongside the JPG files?")
        }
        .sheet(isPresented: $showSessionManager) {
            CatalogSessionManagerSheet()
                .environmentObject(session)
        }
        .sheet(isPresented: $showAddToSessionSheet) {
            QueueAddToSessionSheet(
                sessionDisplayName: session.activeCatalogSessionName,
                isImporting: session.activeImport != nil,
                selectedPhotoItems: $selectedPhotoItems,
                onImportFiles: {
                    showFileImporter = true
                },
                onImportURL: {
                    pasteURLText = ClipboardURLImageImport.readClipboard().suggestedURLText
                    showPasteOrURLSheet = true
                },
                onImportClipboard: {
                    HomeImportSupport.importFromClipboard(
                        session: session,
                        onError: presentQueueImportError,
                        onNavigateToQueue: {}
                    )
                },
                onSingleCapture: {
                    session.navigationPath.append(AppRoute.singleCapture)
                },
                onBatchCapture: {
                    session.navigationPath.append(AppRoute.batchCapture)
                },
                onDismiss: { showAddToSessionSheet = false }
            )
        }
        .sheet(isPresented: $showPasteOrURLSheet) {
            PasteOrURLImportSheet(
                urlText: $pasteURLText,
                onImport: {
                    if HomeImportSupport.importFromPasteSheetURL(
                        pasteURLText,
                        session: session,
                        onError: presentQueueImportError,
                        onNavigateToQueue: {}
                    ) {
                        showPasteOrURLSheet = false
                    }
                },
                onCancel: { showPasteOrURLSheet = false }
            )
        }
        .alert("Couldn’t Import", isPresented: $showImportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importErrorMessage)
        }
        .sheet(isPresented: $showAddToFolderSheet) {
            AddToSessionFolderSheet(productIDs: selectedProductIDs) { message in
                selectedProductIDs.removeAll()
                isSelectionMode = false
                folderMoveToast = message
                Task {
                    try? await Task.sleep(nanoseconds: 2_400_000_000)
                    await MainActor.run {
                        if folderMoveToast == message { folderMoveToast = nil }
                    }
                }
            }
            .environmentObject(session)
        }
        .overlay {
            if exportProgress.showShareHandoffOverlay {
                ExportShareHandoffOverlay(controller: exportProgress)
                    .transition(.opacity)
            }
        }
    }

    private var queueMainColumn: some View {
        AppScreenScaffold(
            title: queueHeaderTitle,
            subtitle: queueHeaderSubtitle,
            showsHome: false,
            onBack: { session.popNavigation() },
            onHome: { session.goHome() },
            layout: .listBody,
            usesAccentSubtitleChip: false,
            headerAccessory: { queueHeaderAccessory },
            titleTrailingAccessory: { queueTitleAddButton }
        ) {
            QueueCollapsibleSearchBar(
                text: $searchText,
                isPresented: $isSearchPresented,
                focusBinding: $isSearchFieldFocused
            )
            .animation(PSDesignMotion.springSoft, value: isSearchPresented)

            QueueDashboardFilterRow(selectedFilter: $queueFilter)
                .padding(.bottom, PSDesignSpacing.xs)

            if filteredProducts.isEmpty {
                emptyState
            } else if groupByUPC {
                List {
                    ForEach(upcGroupedSections, id: \.upc) { section in
                        Section {
                            ForEach(section.products) { product in
                                queueRowWithActions(product)
                            }
                        } header: {
                            HStack {
                                Text(section.upc)
                                    .font(DS.TypeScale.caption.weight(.semibold))
                                    .foregroundStyle(DS.ColorToken.label)
                                Spacer()
                                Text("\(section.products.count) angle\(section.products.count == 1 ? "" : "s")")
                                    .font(DS.TypeScale.micro)
                                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                            }
                            .textCase(nil)
                        }
                    }
                }
                .listRowSpacing(2)
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            } else {
                List {
                    ForEach(filteredProducts) { product in
                        queueRowWithActions(product)
                    }
                }
                .listRowSpacing(2)
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            }

            if isSelectionMode {
                bulkActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        } footer: {
            exportButtons
                .padding(.horizontal, DS.Space.screenHorizontal)
                .padding(.top, DS.Space.tight)
                .safeAreaPadding(.bottom, 10)
        }
        .animation(PSDesignMotion.springSoft, value: isSelectionMode)
        .animation(PSDesignMotion.springSoft, value: groupedCoverSelectionEnabled)
        .overlay(alignment: .top) {
            if let folderMoveToast {
                Text(folderMoveToast)
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(DS.ColorToken.primaryButtonFill, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: folderMoveToast)
        .allowsHitTesting(session.activeImport == nil)
    }

    private var shareDialogPresented: Binding<Bool> {
        Binding(
            get: { shareDialogProducts != nil },
            set: { if !$0 { shareDialogProducts = nil } }
        )
    }

    private var pendingCSVAskPresented: Binding<Bool> {
        Binding(
            get: { pendingCSVFormatAsk != nil },
            set: { if !$0 { pendingCSVFormatAsk = nil } }
        )
    }

    private var shareDialogTitle: String {
        let n = shareDialogProducts?.count ?? 0
        return n == 1 ? "Export 1 image" : "Export \(n) images"
    }

    private var shareDialogMessage: String {
        let n = shareDialogProducts?.count ?? 0
        if n <= 1 {
            return "Recommended for one photo: JPG (or PNG cutout). ZIP packs JPG + CSV for handoff."
        }
        return "Recommended for \(n) photos: ZIP (JPG + CSV). JPG/PNG also work for bulk export."
    }

    /// When the user is in Select mode with at least one row checked, bulk actions use that subset only.
    private var bulkShareTargets: [CapturedProduct] {
        if isSelectionMode, !selectedProductIDs.isEmpty {
            return session.products.filter { selectedProductIDs.contains($0.id) }
        }
        return session.products
    }

    private func openShareDialog(for products: [CapturedProduct]) {
        exportSheetConfiguration = session.exportDefaults
        guard !products.isEmpty else { return }
        #if DEBUG
        let t0 = InteractionTapTiming.begin("Queue.Export")
        #endif
        InteractionHaptics.tap(vibrate: session.vibrateEnabled)
        exitSelectionAfterSuccessfulExport = isSelectionMode && !selectedProductIDs.isEmpty
            && products.allSatisfy { selectedProductIDs.contains($0.id) }
        shareDialogProducts = products
        #if DEBUG
        InteractionTapTiming.end(t0, note: "export sheet state set")
        #endif
    }

    private func openPreview(at index: Int) {
        #if DEBUG
        let t0 = InteractionTapTiming.begin("Queue→Preview")
        #endif
        previewIndex = index
        #if DEBUG
        InteractionTapTiming.end(t0, note: "presentation state set")
        #endif
    }

    private var queueHeaderTitle: String {
        QueueDisplayNaming.queueTitle(forSessionName: session.activeCatalogSessionName)
    }

    private var queueHeaderSubtitle: String {
        let total = session.products.count
        let visible = filteredProducts.count
        let imageLabel = visible == 1 ? "image" : "images"
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || queueFilter != .all {
            return "\(visible) of \(total) \(imageLabel) · Long-press to multi-select"
        }
        return "\(total) \(imageLabel) · Long-press to multi-select"
    }

    private var queueTitleAddButton: some View {
        Button {
            InteractionHaptics.tap(vibrate: session.vibrateEnabled)
            showAddToSessionSheet = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(DS.ColorToken.accent)
                .frame(width: 36, height: 36)
                .background(DS.ColorToken.backgroundTertiary, in: Circle())
                .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
        }
        .buttonStyle(.plainPressable)
        .accessibilityLabel("Add to \(session.activeCatalogSessionName)")
        .accessibilityHint("Capture or import photos into the current queue")
    }

    private var queueHeaderAccessory: some View {
        HStack(spacing: DS.Space.tight) {
            Button {
                InteractionHaptics.tap(vibrate: session.vibrateEnabled)
                withAnimation(PSDesignMotion.springSoft) {
                    isSearchPresented.toggle()
                    if isSearchPresented {
                        Task { @MainActor in
                            await Task.yield()
                            isSearchFieldFocused = true
                        }
                    } else {
                        searchText = ""
                        isSearchFieldFocused = false
                    }
                }
            } label: {
                Image(systemName: isSearchPresented ? "xmark" : "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSearchPresented ? PSDesignColors.textPrimary : DS.ColorToken.accent)
                    .frame(width: 34, height: 34)
                    .background(DS.ColorToken.backgroundTertiary, in: Circle())
                    .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
            }
            .buttonStyle(.plainPressable)
            .accessibilityLabel(isSearchPresented ? "Close search" : "Search queue")

            Button {
                showSessionManager = true
            } label: {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.ColorToken.accent)
                    .frame(width: 34, height: 34)
                    .background(DS.ColorToken.backgroundTertiary, in: Circle())
                    .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
            }
            .buttonStyle(.plainPressable)
            .accessibilityLabel("Manage sessions")
            .accessibilityHint("Switch, create, rename, or delete queue sessions")

            DSDropdownActionMenu(
                label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(session.products.isEmpty ? DS.ColorToken.tertiaryLabel : DS.ColorToken.accent)
                        .frame(width: 34, height: 34)
                        .background(DS.ColorToken.backgroundTertiary, in: Circle())
                        .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
                },
                items: queueSortOrganizeMenuItems,
                isEnabled: !session.products.isEmpty
            ) { item in
                handleQueueSortOrganizeAction(item)
            }
            .accessibilityLabel("Sort and organize queue")

            Button {
                withAnimation(PSDesignMotion.springSoft) {
                    if isSelectionMode {
                        isSelectionMode = false
                        selectedProductIDs.removeAll()
                    } else {
                        isSelectionMode = true
                    }
                }
            } label: {
                Text(isSelectionMode ? "Done" : "Select")
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .foregroundStyle(session.products.isEmpty ? DS.ColorToken.tertiaryLabel : DS.ColorToken.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(DS.ColorToken.backgroundTertiary, in: Capsule())
                    .overlay(Capsule().stroke(DS.ColorToken.separator, lineWidth: 1))
            }
            .buttonStyle(.plainPressable)
            .disabled(session.products.isEmpty)
            .accessibilityLabel(isSelectionMode ? "Done selecting" : "Select photos")
            .accessibilityHint(isSelectionMode ? "Exits bulk select mode" : "Turns on bulk select mode for the queue")
        }
    }

    private var queueSortOrganizeMenuItems: [DSDropdownActionItem] {
        var items: [DSDropdownActionItem] = [.header("SORT")]
        items.append(contentsOf: QueueSortOption.allCases.map { option in
            .action(
                "sort-\(option.rawValue)",
                option.rawValue,
                systemImage: "arrow.up.arrow.down",
                isDisabled: session.products.isEmpty,
                isSelected: sortOption == option
            )
        })
        items.append(.header("ORGANIZE"))
        items.append(.action(
            "group-product",
            "Group by Product",
            systemImage: "square.grid.3x1.folder.badge.plus",
            isDisabled: session.products.isEmpty,
            isSelected: groupByUPC
        ))
        return items
    }

    private func handleQueueSortOrganizeAction(_ item: DSDropdownActionItem) {
        switch item.id {
        case "group-product":
            groupByUPC.toggle()
        default:
            if item.id.hasPrefix("sort-"),
               let option = QueueSortOption.allCases.first(where: { "sort-\($0.rawValue)" == item.id }) {
                sortOption = option
            }
        }
    }

    private var bulkActionBar: some View {
        let allFilteredSelected = selectedProductIDs.count == filteredProducts.count && !filteredProducts.isEmpty
        return QueueBulkSelectionBar(
            selectedCount: selectedProductIDs.count,
            showGroupedCover: groupedCoverSelectionEnabled,
            selectAllTitle: allFilteredSelected ? "Clear" : "All",
            folderEnabled: !selectedProductIDs.isEmpty,
            bulkMenuItems: bulkSelectionActionItems,
            bulkMenuEnabled: !selectedProductIDs.isEmpty,
            onGroupedCover: {
                groupedCoverNameText = ""
                groupedCoverNamePromptError = false
                showGroupedCoverNamePrompt = true
            },
            onFolder: {
                guard !selectedProductIDs.isEmpty else { return }
                InteractionHaptics.tap(vibrate: session.vibrateEnabled)
                showAddToFolderSheet = true
            },
            onSelectAllToggle: {
                if allFilteredSelected {
                    selectedProductIDs.removeAll()
                } else {
                    selectedProductIDs = Set(filteredProducts.map(\.id))
                }
            },
            onBulkMenuAction: handleBulkSelectionAction
        )
    }

    private var groupedCoverSelectionEnabled: Bool {
        (2...20).contains(selectedProductIDs.count)
    }

    private var groupedCoverSourceProducts: [CapturedProduct] {
        session.products.filter { selectedProductIDs.contains($0.id) }
    }

    private var bulkSelectionActionItems: [DSDropdownActionItem] {
        var items: [DSDropdownActionItem] = [
            .header("PRODUCTIVITY"),
            .action("enhance", "Enhance", systemImage: "sparkles", isDisabled: selectedProductIDs.isEmpty),
            .action("match-look", "Apply Look…", systemImage: "paintbrush.pointed", isDisabled: selectedProductIDs.count < 2),
            .action("add-folder", "Add to folder…", systemImage: "folder.badge.plus", isDisabled: selectedProductIDs.isEmpty),
            .header("OUTPUT"),
            .action("share", "Export…", systemImage: "square.and.arrow.up", isDisabled: selectedProductIDs.isEmpty),
        ]
        if session.brandMarkEnabled {
            items.append(.header("BRAND KIT"))
            items.append(.action(
                "show-brand-mark",
                "Show Brand Mark",
                systemImage: "seal",
                isDisabled: selectedProductIDs.isEmpty
            ))
            items.append(.action(
                "hide-brand-mark",
                "Hide Brand Mark",
                systemImage: "seal.slash",
                isDisabled: selectedProductIDs.isEmpty
            ))
        }
        items.append(.header("RESET / DESTRUCTIVE"))
        items.append(.action("reset", "Reset Selected", systemImage: "arrow.counterclockwise", isDisabled: selectedProductIDs.isEmpty))
        items.append(.divider("bulk-destructive-divider"))
        items.append(.action("delete", "Delete", systemImage: "trash", isDestructive: true, isDisabled: selectedProductIDs.isEmpty))
        return items
    }

    private func handleBulkSelectionAction(_ item: DSDropdownActionItem) {
        switch item.id {
        case "share":
            let selected = session.products.filter { selectedProductIDs.contains($0.id) }
            openShareDialog(for: selected)
        case "add-folder":
            guard !selectedProductIDs.isEmpty else { return }
            InteractionHaptics.tap(vibrate: session.vibrateEnabled)
            showAddToFolderSheet = true
        case "enhance":
            session.reprocessProducts(ids: selectedProductIDs)
        case "match-look":
            let ordered = session.products.filter { selectedProductIDs.contains($0.id) && !$0.isCompositeBundle }
            guard ordered.count >= 2, let source = ordered.first else { return }
            syncLookSource = source
            showSyncLookSheet = true
        case "reset":
            showBulkResetConfirm = true
        case "hide-brand-mark":
            session.setSuppressBrandMark(true, forIDs: selectedProductIDs)
        case "show-brand-mark":
            session.setSuppressBrandMark(false, forIDs: selectedProductIDs)
        case "delete":
            showBulkDeleteConfirm = true
        default:
            break
        }
    }

    private func proceedToGroupedCoverEditor() {
        groupedCoverEditingProductID = nil
        groupedCoverExistingLayout = nil
        showGroupedCoverNamePrompt = false
        showGroupedCoverEditor = true
    }

    private var groupedCoverNameEntrySheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DS.Space.section) {
                VStack(alignment: .leading, spacing: DS.Space.tight) {
                    Text("Cover name")
                        .font(DS.TypeScale.caption.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.secondaryLabel)

                    TextField("Custom cover name", text: $groupedCoverNameText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .dsSemanticTextField()
                        .foregroundStyle(DS.ColorToken.label)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .frame(minHeight: 44)
                        .background(
                            DS.ColorToken.backgroundTertiary,
                            in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                        )

                    Text("Used in the queue and exported filenames.")
                        .font(DS.TypeScale.micro)
                        .foregroundStyle(DS.ColorToken.tertiaryLabel)
                }

                Button {
                    groupedCoverNameText = FileNameRules.generatedGroupedCoverName()
                    proceedToGroupedCoverEditor()
                } label: {
                    Label("Use auto name (PS_CoverPhoto…)", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Use auto name")

                if groupedCoverNamePromptError {
                    Text("Enter a custom name or use the auto name option.")
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.error)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Space.screenHorizontal)
            .padding(.top, DS.Space.stack)
            .padding(.bottom, DS.Space.section)
            .background(DS.ColorToken.groupedBackground)
            .navigationTitle("Name grouped cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        groupedCoverNameText = ""
                        groupedCoverNamePromptError = false
                        showGroupedCoverNamePrompt = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") {
                        let trimmed = groupedCoverNameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else {
                            groupedCoverNamePromptError = true
                            return
                        }
                        groupedCoverNameText = trimmed
                        groupedCoverNamePromptError = false
                        proceedToGroupedCoverEditor()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(280), .medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(DS.ColorToken.groupedBackground)
    }

    private func enterSelectionMode(selecting product: CapturedProduct) {
        InteractionHaptics.selection(vibrate: session.vibrateEnabled)
        withAnimation(PSDesignMotion.springSoft) {
            if !isSelectionMode { isSelectionMode = true }
            selectedProductIDs.insert(product.id)
        }
    }

    private func queueRow(_ product: CapturedProduct) -> some View {
        let selected = isSelectionMode && selectedProductIDs.contains(product.id)
        let thumbSide: CGFloat = 56
        return DSListRowCard(isSelected: selected, compact: true) {
        HStack(alignment: .center, spacing: 6) {
            Text("\(displayNumber(for: product))")
                .font(DS.TypeScale.micro.weight(.bold))
                .foregroundStyle(DS.ColorToken.label)
                .monospacedDigit()
                .frame(width: 22, height: 22)
                .background(DS.ColorToken.backgroundTertiary)
                .clipShape(Circle())
                .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))

            if isSelectionMode {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selected ? DS.ColorToken.accent : DS.ColorToken.tertiaryLabel)
                    .symbolRenderingMode(.hierarchical)
                    .frame(width: 22)
            }

            AsyncQueueRowThumbnail(productID: product.id, image: product.image, side: thumbSide)
                .overlay(alignment: .topTrailing) {
                    if let issue = product.queueQualityIssues.first {
                        Image(systemName: issue.symbolName)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PSDesignColors.warning)
                            .padding(3)
                            .background(Circle().fill(PSDesignColors.background))
                            .offset(x: 4, y: -4)
                            .accessibilityLabel(issue.accessibilityLabel)
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(product.filename)
                        .font(DS.TypeScale.rowTitle.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    if product.angle != .none {
                        Text(product.angle.badgeTitle)
                            .font(DS.TypeScale.micro.weight(.semibold))
                            .foregroundStyle(DS.ColorToken.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DS.ColorToken.accent.opacity(0.12), in: Capsule())
                    }
                }

                Text(queueDateLine(for: product))
                    .font(DS.TypeScale.caption)
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .lineLimit(1)

                Text(queueExportMetadataLine(for: product))
                    .font(DS.TypeScale.micro)
                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            DSDropdownActionMenu(
                label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DS.ColorToken.label)
                        .frame(width: 30, height: 30)
                        .background(DS.ColorToken.backgroundTertiary)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
                },
                items: queueRowActionItems(for: product)
            ) { item in
                handleQueueRowAction(item, product: product)
            }
            .buttonStyle(.plainPressable)
            .opacity(isSelectionMode ? 0 : 1)
            .allowsHitTesting(!isSelectionMode)
            .accessibilityHidden(isSelectionMode)
        }
        .contentShape(Rectangle())
        }
    }

    private func queueRowActionItems(for product: CapturedProduct) -> [DSDropdownActionItem] {
        var items: [DSDropdownActionItem] = [
            .header("OPEN / EDIT"),
            .action("preview", "Preview"),
            .action("rename", "Edit Name"),
            .action("metadata", "Edit Metadata", systemImage: "square.and.pencil"),
            .action("replace", "Replace"),
            .header("QUICK PROCESSING"),
            .action("standard-clean", "Standard Clean"),
            .action("defringe", "Fix edges (de-fringe)"),
            .header("OUTPUT"),
            .action("share", "Export…", systemImage: "square.and.arrow.up"),
        ]
        if session.brandMarkEnabled {
            items.append(.header("BRAND KIT"))
            items.append(.action(
                "hide-brand-mark",
                "Hide Brand Mark",
                systemImage: "seal.slash",
                isSelected: product.suppressBrandMark
            ))
        }
        items.append(.header("DESTRUCTIVE"))
        items.append(.action("delete", "Delete", systemImage: "trash", isDestructive: true))
        return items
    }

    private func handleQueueRowAction(_ item: DSDropdownActionItem, product: CapturedProduct) {
        switch item.id {
        case "preview":
            openPreview(at: indexOf(product))
        case "rename":
            startRename(product)
        case "metadata":
            metadataEditingProductID = product.id
        case "share":
            openShareDialog(for: [product])
        case "defringe":
            session.applyDefringeSharpen(to: product)
        case "standard-clean":
            quickApply(product, mode: .standardClean, strength: CatalogProcessingBaseline.strength)
        case "hide-brand-mark":
            session.setSuppressBrandMark(!product.suppressBrandMark, for: product)
        case "replace":
            startReplace(product)
        case "delete":
            session.remove(product)
        default:
            break
        }
    }

    private func queueDateLine(for product: CapturedProduct) -> String {
        product.capturedAt.formatted(date: .abbreviated, time: .shortened)
    }

    private func queueExportMetadataLine(for product: CapturedProduct) -> String {
        session.exportDefaults.effectiveMetadata(for: product).queueMetadataLine
    }


    private func queueRowWithActions(_ product: CapturedProduct) -> some View {
        queueRow(product)
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .onEnded { _ in
                        enterSelectionMode(selecting: product)
                    }
                    .exclusively(before: TapGesture().onEnded {
                        if isSelectionMode {
                            toggleSelection(product)
                        } else {
                            openPreview(at: indexOf(product))
                        }
                    })
            )
            .listRowInsets(.init(top: 1, leading: AppLayout.listRowInsetH, bottom: 1, trailing: AppLayout.listRowInsetH))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .modifier(QueueTrailingSwipeActions(
                enabled: !isSelectionMode,
                onDelete: { session.remove(product) },
                onReplace: { startReplace(product) },
                onRename: { startRename(product) },
                onEnhance: { session.reprocessProduct(product) }
            ))
            .modifier(QueueLeadingSwipeActions(
                enabled: !isSelectionMode,
                onShare: { openShareDialog(for: [product]) },
                onView: { openPreview(at: indexOf(product)) }
            ))
    }

    private func toggleSelection(_ product: CapturedProduct) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if selectedProductIDs.contains(product.id) {
                selectedProductIDs.remove(product.id)
            } else {
                selectedProductIDs.insert(product.id)
            }
        }
    }

    private func clearExportUIState() {
        loadingState.endActions(prefix: "export-")
    }

    private func indexOf(_ product: CapturedProduct) -> Int { session.products.firstIndex(where: { $0.id == product.id }) ?? 0 }
    private func displayNumber(for product: CapturedProduct) -> Int { (filteredProducts.firstIndex(where: { $0.id == product.id }) ?? 0) + 1 }

    private func startRename(_ product: CapturedProduct) {
        renamingProduct = product
        renameText = product.upc
    }

    private func quickApply(_ product: CapturedProduct, mode: PhotoEnhancementMode, strength: StudioAIStrength) {
        session.reprocessProduct(
            product,
            removeBackground: product.backgroundRemoved || session.autoBackgroundRemoval,
            polishEnabled: true,
            enhancementMode: mode,
            studioAIStrength: strength,
            canvasWidth: product.canvasWidth,
            canvasHeight: product.canvasHeight,
            fillRatio: product.fillRatio,
            backgroundColor: product.backgroundColor,
            secondaryBackgroundColor: product.secondaryBackgroundColor,
            backgroundStyle: product.backgroundStyle,
            gradientColorHexes: product.gradientColorHexes
        )
    }

    @ViewBuilder
    private var exportButtons: some View {
        let isExporting = exportProgress.isPresented
            || exportProgress.showShareHandoffOverlay
            || loadingState.isAnyRunning(prefix: "export-")
        HStack(spacing: DS.Space.stack) {
            if isSelectionMode {
                Button {
                    guard !isExporting else { return }
                    openShareDialog(for: bulkShareTargets)
                } label: {
                    HStack(spacing: 6) {
                        if isExporting {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(DS.ColorToken.onAccent)
                                .scaleEffect(0.8)
                        }
                        Text(isExporting ? "Exporting…" : primaryExportButtonTitle)
                    }
                }
                .buttonStyle(CompactPrimaryButtonStyle())
                .disabled(session.products.isEmpty || isExporting)
                .opacity(session.products.isEmpty || isExporting ? DS.Motion.disabledOpacity : 1)

                Button("Delete") { showBulkDeleteConfirm = true }
                    .buttonStyle(CompactDangerButtonStyle())
                    .disabled(selectedProductIDs.isEmpty || isExporting)
            } else {
                Button {
                    guard !isExporting else { return }
                    openShareDialog(for: bulkShareTargets)
                } label: {
                    HStack(spacing: 8) {
                        if isExporting {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(DS.ColorToken.onAccent)
                                .scaleEffect(0.85)
                        }
                        Text(isExporting ? "Exporting…" : primaryExportButtonTitle)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: .infinity)
                .disabled(session.products.isEmpty || isExporting)
                .opacity(session.products.isEmpty || isExporting ? DS.Motion.disabledOpacity : 1)
                .layoutPriority(1)

                Button("Clear") { showClearConfirm = true }
                    .buttonStyle(DangerButtonStyle())
                    .disabled(session.products.isEmpty || isExporting)
                    .frame(width: 118)
            }
        }
        .frame(minHeight: 47)
    }

    private var primaryExportButtonTitle: String {
        let n = bulkShareTargets.count
        if isSelectionMode, !selectedProductIDs.isEmpty {
            return "Export Selected (\(n))"
        }
        return "Export Queue (\(n))"
    }

    private func share(
        products: [CapturedProduct],
        includeCSV: Bool,
        format: ExportImageFormat,
        configuration: ExportConfiguration
    ) {
        let ids = products.map(\.id)
        let namingMode = session.imageNamingMode
        let metadataSnapshot = session.metadataManager.exportSnapshot()
        let brandName = session.brandMarkText
        let renderOptions = ExportManager.exportRenderOptions(from: session)

        runBatchExport(
            products: products,
            configuration: configuration,
            job: .images(format: format, includeCSV: includeCSV)
        ) { bridge, cancellation in
            await ExportManager.exportURLs(
                for: products,
                renderOptions: renderOptions,
                namingMode: namingMode,
                includeCSV: includeCSV,
                configuration: configuration,
                format: format,
                brandName: brandName,
                metadataSnapshot: metadataSnapshot,
                progress: bridge,
                cancellation: cancellation
            )
        } onSuccess: { result in
            session.metadataManager.recordExport(
                productIDs: ids,
                format: format.fileExtension.uppercased(),
                marketplace: configuration.resolutionPreset.displayName
            )
            sharePayload = SharePayload(items: result.urls, productIDsForRemovalPrompt: ids)
        }
    }

    private func shareZip(products: [CapturedProduct], configuration: ExportConfiguration) {
        let ids = products.map(\.id)
        let namingMode = session.imageNamingMode
        let metadataSnapshot = session.metadataManager.exportSnapshot()
        let renderOptions = ExportManager.exportRenderOptions(from: session)
        let context = ExportPackageContext(
            projectName: session.activeCatalogSessionName,
            exportConfiguration: configuration,
            brandName: session.brandMarkText,
            namingMode: namingMode,
            metadataSnapshot: metadataSnapshot
        )

        runBatchExport(
            products: products,
            configuration: configuration,
            job: .zipPackage
        ) { bridge, cancellation in
            await ExportManager.zipExportURL(
                for: products,
                context: context,
                renderOptions: renderOptions,
                progress: bridge,
                cancellation: cancellation
            )
        } onSuccess: { result in
            guard let url = result.urls.first else { return }
            session.metadataManager.recordExport(
                productIDs: ids,
                format: "ZIP",
                marketplace: configuration.resolutionPreset.displayName,
                packageFilename: url.lastPathComponent
            )
            sharePayload = SharePayload(items: [url], productIDsForRemovalPrompt: ids)
        }
    }

    private func shareCSVOnly(products: [CapturedProduct], configuration: ExportConfiguration) {
        let ids = products.map(\.id)
        let namingMode = session.imageNamingMode
        let metadataSnapshot = session.metadataManager.exportSnapshot()
        let brandName = session.brandMarkText

        runBatchExport(
            products: products,
            configuration: configuration,
            job: .csvOnly
        ) { bridge, cancellation in
            if cancellation.isCancelled {
                return ExportManager.ExportBatchResult(urls: [], totalEncodedBytes: 0, imageCount: 0, wasCancelled: true)
            }
            await bridge.beginPackaging("Creating CSV…")
            let csv = ExportManager.csvURL(
                for: products,
                namingMode: namingMode,
                configuration: configuration,
                brandName: brandName,
                metadataSnapshot: metadataSnapshot
            )
            guard let csv else {
                return ExportManager.ExportBatchResult(urls: [], totalEncodedBytes: 0, imageCount: 0)
            }
            let bytes = (try? Data(contentsOf: csv).count) ?? 0
            await bridge.addPackagedBytes(bytes)
            return ExportManager.ExportBatchResult(urls: [csv], totalEncodedBytes: bytes, imageCount: 0)
        } onSuccess: { result in
            guard let csv = result.urls.first else { return }
            session.metadataManager.recordExport(
                productIDs: ids,
                format: "CSV",
                marketplace: configuration.resolutionPreset.displayName,
                packageFilename: CSVExporter.legacyManifestFilename
            )
            sharePayload = SharePayload(items: [csv], productIDsForRemovalPrompt: ids)
        }
    }

    private func runBatchExport(
        products: [CapturedProduct],
        configuration: ExportConfiguration,
        job: ExportJobKind,
        perform: @escaping @Sendable (ExportBatchProgressBridge, ExportCancellationSource) async -> ExportManager.ExportBatchResult,
        onSuccess: @escaping (ExportManager.ExportBatchResult) -> Void
    ) {
        exportProgress.begin(products: products, configuration: configuration, job: job)
        let bridge = exportProgress.makeProgressBridge()
        let cancellation = exportProgress.cancellation

        Task {
            await Task.yield()

            let result = await Task.detached(priority: .userInitiated) {
                await perform(bridge, cancellation)
            }.value

            if result.wasCancelled {
                ExportManager.cleanupExportFolder()
                exportProgress.finishCancelled()
                exitSelectionAfterSuccessfulExport = false
                return
            }

            guard !result.urls.isEmpty else {
                exportProgress.isPresented = false
                exitSelectionAfterSuccessfulExport = false
                loadingState.showToast("Nothing was exported.", isError: true)
                return
            }

            exportProgress.finishSuccess(result: result, configuration: configuration) {
                onSuccess(result)
            }
        }
    }

    private func shareAllFormats(products: [CapturedProduct]) {
        let ids = products.map(\.id)
        let namingMode = session.imageNamingMode
        let configuration = session.exportDefaults
        let renderOptions = ExportManager.exportRenderOptions(from: session)
        let metadataSnapshot = session.metadataManager.exportSnapshot()
        let brandName = session.brandMarkText
        loadingState.runAction(key: "export-all-formats", message: "Exporting…", global: true, vibrate: session.vibrateEnabled) {
            let urls = await Task.detached(priority: .userInitiated) {
                await ExportManager.exportAllFormatsURLs(
                    for: products,
                    renderOptions: renderOptions,
                    namingMode: namingMode,
                    includeCSV: true,
                    configuration: configuration,
                    brandName: brandName,
                    metadataSnapshot: metadataSnapshot
                )
            }.value
            guard !urls.isEmpty else {
                await MainActor.run { exitSelectionAfterSuccessfulExport = false }
                return
            }
            await MainActor.run {
                sharePayload = SharePayload(items: urls, productIDsForRemovalPrompt: ids)
            }
        }
    }

    private func startReplace(_ product: CapturedProduct) {
        replacingProduct = product
        showReplaceCamera = true
    }

    private func presentQueueImportError(_ message: String) {
        importErrorMessage = message
        showImportError = true
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, !urls.isEmpty else { return }
        let gate = session.gateAddingPhotos(count: urls.count)
        if gate.isBlocked {
            loadingState.showToast(gate.userMessage, isError: true)
            return
        }
        startImportProgress(total: urls.count)
        Task {
            await MainActor.run { session.beginSessionPersistenceBatch() }
            _ = await session.streamImportCatalogImages(
                total: urls.count,
                progressMessage: "Importing from Files…",
                loadPayloadAt: { index in
                    guard index >= 0, index < urls.count else { return nil }
                    let url = urls[index]
                    let allowed = url.startAccessingSecurityScopedResource()
                    defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return autoreleasepool {
                        guard let image = ImageImportDecoder.uiImage(from: data) ?? UIImage(data: data) else { return nil }
                        return ImageAssetPipeline.CatalogImportPayload(
                            processingImage: image,
                            sourceMasterData: data
                        )
                    }
                }
            )
            await MainActor.run {
                session.endSessionPersistenceBatch()
                finishImportProgress()
            }
        }
    }

    private func importSelectedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let gate = session.gateAddingPhotos(count: items.count)
        if gate.isBlocked {
            selectedPhotoItems = []
            loadingState.showToast(gate.userMessage, isError: true)
            return
        }
        startImportProgress(total: items.count)
        Task {
            await MainActor.run { session.beginSessionPersistenceBatch() }
            _ = await session.streamImportCatalogImages(
                total: items.count,
                progressMessage: "Importing from Photos…",
                loadPayloadAt: { index in
                    guard index >= 0, index < items.count else { return nil }
                    guard let data = try? await items[index].loadTransferable(type: Data.self) else { return nil }
                    return autoreleasepool {
                        guard let image = ImageImportDecoder.uiImage(from: data) ?? UIImage(data: data) else { return nil }
                        return ImageAssetPipeline.CatalogImportPayload(
                            processingImage: image,
                            sourceMasterData: data
                        )
                    }
                }
            )
            await MainActor.run {
                session.endSessionPersistenceBatch()
                selectedPhotoItems = []
                finishImportProgress()
            }
        }
    }

    private func startImportProgress(total: Int) {
        session.updateActiveImport(completed: 0, total: total, message: "Preparing import…")
    }

    private func finishImportProgress() {
        session.clearActiveImport()
    }

    private var emptyState: some View {
        DSCard(padding: DS.Space.screenVertical) {
            VStack(spacing: DS.Space.section) {
                ZStack {
                    Circle()
                        .fill(DS.ColorToken.backgroundTertiary)
                        .frame(width: 88, height: 88)
                        .overlay(Circle().stroke(DS.ColorToken.separator, lineWidth: 1))
                    Image(systemName: "square.stack.3d.up.slash")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(DS.ColorToken.accent)
                }
                Text(
                    emptyStateTitle
                )
                    .font(DS.TypeScale.sectionTitle)
                    .foregroundStyle(DS.ColorToken.label)
                Text(emptyStateDetail)
                    .font(DS.TypeScale.body)
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateTitle: String {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No matches found"
        }
        switch queueFilter {
        case .all: return "No products queued yet"
        case .ready: return "No ready images"
        case .attention: return "Nothing needs attention"
        case .edited: return "No edited images"
        }
    }

    private var emptyStateDetail: String {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Try a different filename or UPC search term."
        }
        switch queueFilter {
        case .all:
            return "Import from Photos or Files, or capture new photos. New items appear at the top of this queue."
        case .ready:
            return "Images without quality attention issues appear here."
        case .attention:
            return "Images with quality attention issues will appear here when flags are available."
        case .edited:
            return "Images you edit in preview will appear in this filter."
        }
    }

    private var filteredProducts: [CapturedProduct] {
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searched = session.products.filter { product in
            guard !term.isEmpty else { return true }
            return product.filename.lowercased().contains(term) || product.upc.lowercased().contains(term)
        }
        let filtered = queueFilter.filtered(searched)
        return sortOption.sorted(filtered)
    }

    private struct UPCQueueSection: Identifiable {
        var id: String { upc }
        let upc: String
        let products: [CapturedProduct]
    }

    private var upcGroupedSections: [UPCQueueSection] {
        let products = filteredProducts
        let grouped = Dictionary(grouping: products, by: \.upc)
        let sections: [UPCQueueSection] = grouped.map { key, items in
            let ordered = items.sorted { a, b in
                if a.multiAngleOrdinal != b.multiAngleOrdinal {
                    let ao = a.multiAngleOrdinal == 0 ? Int.max : a.multiAngleOrdinal
                    let bo = b.multiAngleOrdinal == 0 ? Int.max : b.multiAngleOrdinal
                    if ao != bo { return ao < bo }
                }
                let ai = ProductAngle.captureAngles.firstIndex(of: a.angle) ?? Int.max
                let bi = ProductAngle.captureAngles.firstIndex(of: b.angle) ?? Int.max
                if ai != bi { return ai < bi }
                return a.capturedAt > b.capturedAt
            }
            return UPCQueueSection(upc: key, products: ordered)
        }
        return sections.sorted { a, b in
            let da = a.products.map(\.capturedAt).max() ?? .distantPast
            let db = b.products.map(\.capturedAt).max() ?? .distantPast
            return da > db
        }
    }
}

private enum ShareCSVFormatAsk {
    case jpg([CapturedProduct], ExportConfiguration)
    case png([CapturedProduct], ExportConfiguration)

    var products: [CapturedProduct] {
        switch self {
        case .jpg(let p, _), .png(let p, _): return p
        }
    }

    var configuration: ExportConfiguration {
        switch self {
        case .jpg(_, let c), .png(_, let c): return c
        }
    }

    var format: ExportImageFormat {
        switch self {
        case .jpg: return .jpg
        case .png: return .png
        }
    }
}

enum PreviewShareCSVAsk: Equatable {
    case jpg(ExportConfiguration)
    case png(ExportConfiguration)

    var format: ExportImageFormat {
        switch self {
        case .jpg: return .jpg
        case .png: return .png
        }
    }

    var configuration: ExportConfiguration {
        switch self {
        case .jpg(let configuration), .png(let configuration):
            return configuration
        }
    }
}

private enum QueueSortOption: String, CaseIterable, Identifiable {
    case newestFirst = "Newest First"
    case oldestFirst = "Oldest First"
    case nameAToZ = "Name A–Z"
    case nameZToA = "Name Z–A"

    var id: String { rawValue }

    func sorted(_ products: [CapturedProduct]) -> [CapturedProduct] {
        switch self {
        case .newestFirst:
            return products.sorted { $0.capturedAt > $1.capturedAt }
        case .oldestFirst:
            return products.sorted { $0.capturedAt < $1.capturedAt }
        case .nameAToZ:
            return products.sorted { $0.filename.localizedCaseInsensitiveCompare($1.filename) == .orderedAscending }
        case .nameZToA:
            return products.sorted { $0.filename.localizedCaseInsensitiveCompare($1.filename) == .orderedDescending }
        }
    }
}


private struct QueueTrailingSwipeActions: ViewModifier {
    var enabled: Bool = true
    let onDelete: () -> Void
    let onReplace: () -> Void
    let onRename: () -> Void
    let onEnhance: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive, action: onDelete) { Text("Delete") }
                Button(action: onReplace) { Text("Replace") }.tint(.orange)
                Button(action: onRename) { Text("Rename") }.tint(AppTheme.primary)
                Button(action: onEnhance) { Label("Enhance", systemImage: "sparkles") }.tint(.purple)
            }
        } else {
            content
        }
    }
}

private struct QueueLeadingSwipeActions: ViewModifier {
    var enabled: Bool = true
    let onShare: () -> Void
    let onView: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button(action: onShare) { Text("Share") }.tint(.blue)
                Button(action: onView) { Text("View") }.tint(.gray)
            }
        } else {
            content
        }
    }
}


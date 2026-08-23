import SwiftUI

/// Progressive Product Metadata editor — fast identity first, optional catalog details after.
struct ProductMetadataEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: CaptureSessionStore

    let productID: UUID
    var onSaved: (() -> Void)? = nil

    @State private var draft = ProductMetadata()
    @State private var showAdditionalDetails = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case productName, barcode, sku
        case brand, category, description
        case variant, color, size, material
    }

    private var siblingIDs: [UUID] {
        guard let product = session.products.first(where: { $0.id == productID }) else { return [productID] }
        let upc = product.upc
        guard !upc.isEmpty else { return [productID] }
        return session.products.filter { $0.upc == upc }.map(\.id)
    }

    private var sharedAngleCount: Int {
        max(1, siblingIDs.count)
    }

    var body: some View {
        NavigationStack {
            Form {
                if sharedAngleCount > 1 {
                    Section {
                        Text("These details apply to all \(sharedAngleCount) images that share this product identifier.")
                            .font(DS.TypeScale.caption)
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                            .listRowBackground(Color.clear)
                    }
                }

                Section {
                    metadataField(
                        title: "Product Name",
                        text: $draft.productName,
                        field: .productName,
                        contentType: .name,
                        autocapitalization: .words
                    )
                    metadataField(
                        title: "UPC / Barcode",
                        text: $draft.barcode,
                        field: .barcode,
                        keyboard: .numbersAndPunctuation,
                        autocapitalization: .never,
                        autocorrection: false
                    )
                    metadataField(
                        title: "SKU",
                        text: $draft.sku,
                        field: .sku,
                        keyboard: .asciiCapable,
                        autocapitalization: .never,
                        autocorrection: false
                    )
                } header: {
                    Text("Product")
                } footer: {
                    Text("Only identification is needed to keep capturing. Everything else is optional.")
                }

                Section("Details") {
                    metadataField(
                        title: "Brand",
                        text: $draft.brand,
                        field: .brand,
                        contentType: .organizationName,
                        autocapitalization: .words
                    )
                    metadataField(
                        title: "Category",
                        text: $draft.category,
                        field: .category,
                        autocapitalization: .words
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Description")
                            .font(DS.TypeScale.caption.weight(.semibold))
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                        TextField("Optional product description", text: $draft.description, axis: .vertical)
                            .lineLimit(3...8)
                            .focused($focusedField, equals: .description)
                            .textInputAutocapitalization(.sentences)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    DisclosureGroup(isExpanded: $showAdditionalDetails) {
                        metadataField(
                            title: "Variant",
                            text: $draft.variant,
                            field: .variant,
                            autocapitalization: .words
                        )
                        metadataField(
                            title: "Color",
                            text: $draft.color,
                            field: .color,
                            autocapitalization: .words
                        )
                        metadataField(
                            title: "Size",
                            text: $draft.size,
                            field: .size,
                            autocapitalization: .never,
                            autocorrection: false
                        )
                        metadataField(
                            title: "Material",
                            text: $draft.material,
                            field: .material,
                            autocapitalization: .words
                        )
                    } label: {
                        Text("Additional Details")
                            .font(DS.TypeScale.caption.weight(.semibold))
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Product Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveAndDismiss() }
                        .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                        .fontWeight(.semibold)
                }
            }
            .onAppear(perform: loadDraft)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func loadDraft() {
        if let existing = session.metadataManager.productMetadata(forCapturedProductID: productID) {
            draft = existing
        } else if let product = session.products.first(where: { $0.id == productID }) {
            draft = ProductMetadata(
                sku: product.upc,
                barcode: product.upc,
                productName: FileNameRules.baseName(for: product, namingMode: session.imageNamingMode),
                captureDate: product.capturedAt
            )
        }
        showAdditionalDetails = !draft.variant.isEmpty
            || !draft.color.isEmpty
            || !draft.size.isEmpty
            || !draft.material.isEmpty
    }

    private func saveAndDismiss() {
        guard let product = session.products.first(where: { $0.id == productID }) else {
            dismiss()
            return
        }
        InteractionHaptics.success(vibrate: session.vibrateEnabled)
        session.metadataManager.updateCatalogMetadata(
            forCapturedProductID: productID,
            sharedUPC: product.upc,
            siblingCapturedIDs: siblingIDs,
            draft
        )
        session.metadataManager.flushToDisk()
        onSaved?()
        dismiss()
    }

    private func metadataField(
        title: String,
        text: Binding<String>,
        field: Field,
        keyboard: UIKeyboardType = .default,
        contentType: UITextContentType? = nil,
        autocapitalization: TextInputAutocapitalization = .sentences,
        autocorrection: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
            TextField(title, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(autocapitalization)
                .autocorrectionDisabled(!autocorrection)
                .textContentType(contentType)
                .focused($focusedField, equals: field)
                .submitLabel(field == .material || field == .description ? .done : .next)
                .onSubmit { advanceFocus(from: field) }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    private func advanceFocus(from field: Field) {
        switch field {
        case .productName: focusedField = .barcode
        case .barcode: focusedField = .sku
        case .sku: focusedField = .brand
        case .brand: focusedField = .category
        case .category: focusedField = .description
        case .description:
            showAdditionalDetails = true
            focusedField = .variant
        case .variant: focusedField = .color
        case .color: focusedField = .size
        case .size: focusedField = .material
        case .material: focusedField = nil
        }
    }
}

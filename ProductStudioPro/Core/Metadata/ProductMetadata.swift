import Foundation

/// Physical dimensions for catalog and shipping integrations.
struct ProductDimensions: Codable, Equatable, Hashable, Sendable {
    var length: Double?
    var width: Double?
    var height: Double?
    var unit: DimensionUnit = .centimeters

    enum DimensionUnit: String, Codable, CaseIterable, Sendable {
        case centimeters = "cm"
        case inches = "in"
        case millimeters = "mm"
    }
}

/// Item condition for marketplace and inventory workflows.
enum ProductCondition: String, Codable, CaseIterable, Sendable {
    case new
    case used
    case refurbished
    case openBox = "open_box"
    case unknown
}

/// Canonical product-level metadata — single source of truth for catalog, export, and sync.
///
/// Each `Product` owns one `ProductMetadata` record. Capture identity (`upc`) seeds empty
/// fields; user catalog edits are preserved across reconcile.
struct ProductMetadata: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var sku: String
    var barcode: String
    var productName: String
    var brand: String
    var category: String
    var subcategory: String
    var vendor: String
    var manufacturer: String
    var tags: [String]
    var description: String
    var notes: String
    var marketplace: String
    var currency: String
    var price: Decimal?
    var cost: Decimal?
    var weight: Double?
    var dimensions: ProductDimensions?
    var color: String
    var material: String
    /// Apparel / variant size label (not physical package dimensions).
    var size: String
    var variant: String
    var condition: ProductCondition
    var countryOfOrigin: String
    var createdDate: Date
    var modifiedDate: Date
    var captureDate: Date
    var lastEditedDate: Date
    var favorite: Bool
    var archived: Bool
    var exportCount: Int
    var lastExportDate: Date?

    init(
        id: UUID = UUID(),
        sku: String = "",
        barcode: String = "",
        productName: String = "",
        brand: String = "",
        category: String = "",
        subcategory: String = "",
        vendor: String = "",
        manufacturer: String = "",
        tags: [String] = [],
        description: String = "",
        notes: String = "",
        marketplace: String = "",
        currency: String = "USD",
        price: Decimal? = nil,
        cost: Decimal? = nil,
        weight: Double? = nil,
        dimensions: ProductDimensions? = nil,
        color: String = "",
        material: String = "",
        size: String = "",
        variant: String = "",
        condition: ProductCondition = .unknown,
        countryOfOrigin: String = "",
        createdDate: Date = Date(),
        modifiedDate: Date = Date(),
        captureDate: Date = Date(),
        lastEditedDate: Date = Date(),
        favorite: Bool = false,
        archived: Bool = false,
        exportCount: Int = 0,
        lastExportDate: Date? = nil
    ) {
        self.id = id
        self.sku = sku
        self.barcode = barcode
        self.productName = productName
        self.brand = brand
        self.category = category
        self.subcategory = subcategory
        self.vendor = vendor
        self.manufacturer = manufacturer
        self.tags = tags
        self.description = description
        self.notes = notes
        self.marketplace = marketplace
        self.currency = currency
        self.price = price
        self.cost = cost
        self.weight = weight
        self.dimensions = dimensions
        self.color = color
        self.material = material
        self.size = size
        self.variant = variant
        self.condition = condition
        self.countryOfOrigin = countryOfOrigin
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
        self.captureDate = captureDate
        self.lastEditedDate = lastEditedDate
        self.favorite = favorite
        self.archived = archived
        self.exportCount = exportCount
        self.lastExportDate = lastExportDate
    }

    private enum CodingKeys: String, CodingKey {
        case id, sku, barcode, productName, brand, category, subcategory, vendor, manufacturer
        case tags, description, notes, marketplace, currency, price, cost, weight, dimensions
        case color, material, size, variant, condition, countryOfOrigin
        case createdDate, modifiedDate, captureDate, lastEditedDate
        case favorite, archived, exportCount, lastExportDate
    }

    /// Backward-compatible decode — new optional catalog fields default to empty.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sku = try c.decodeIfPresent(String.self, forKey: .sku) ?? ""
        barcode = try c.decodeIfPresent(String.self, forKey: .barcode) ?? ""
        productName = try c.decodeIfPresent(String.self, forKey: .productName) ?? ""
        brand = try c.decodeIfPresent(String.self, forKey: .brand) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        subcategory = try c.decodeIfPresent(String.self, forKey: .subcategory) ?? ""
        vendor = try c.decodeIfPresent(String.self, forKey: .vendor) ?? ""
        manufacturer = try c.decodeIfPresent(String.self, forKey: .manufacturer) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        marketplace = try c.decodeIfPresent(String.self, forKey: .marketplace) ?? ""
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        price = try c.decodeIfPresent(Decimal.self, forKey: .price)
        cost = try c.decodeIfPresent(Decimal.self, forKey: .cost)
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        dimensions = try c.decodeIfPresent(ProductDimensions.self, forKey: .dimensions)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        material = try c.decodeIfPresent(String.self, forKey: .material) ?? ""
        size = try c.decodeIfPresent(String.self, forKey: .size) ?? ""
        variant = try c.decodeIfPresent(String.self, forKey: .variant) ?? ""
        condition = try c.decodeIfPresent(ProductCondition.self, forKey: .condition) ?? .unknown
        countryOfOrigin = try c.decodeIfPresent(String.self, forKey: .countryOfOrigin) ?? ""
        createdDate = try c.decodeIfPresent(Date.self, forKey: .createdDate) ?? Date()
        modifiedDate = try c.decodeIfPresent(Date.self, forKey: .modifiedDate) ?? Date()
        captureDate = try c.decodeIfPresent(Date.self, forKey: .captureDate) ?? Date()
        lastEditedDate = try c.decodeIfPresent(Date.self, forKey: .lastEditedDate) ?? Date()
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        exportCount = try c.decodeIfPresent(Int.self, forKey: .exportCount) ?? 0
        lastExportDate = try c.decodeIfPresent(Date.self, forKey: .lastExportDate)
    }

    /// True when any Phase E catalog detail beyond identity is populated.
    var hasCatalogDetails: Bool {
        !brand.isEmpty || !category.isEmpty || !description.isEmpty
            || !color.isEmpty || !material.isEmpty || !size.isEmpty || !variant.isEmpty
    }

    /// Applies user catalog edits while keeping identity/export bookkeeping.
    mutating func applyCatalogEdits(from edited: ProductMetadata) {
        sku = edited.sku.trimmingCharacters(in: .whitespacesAndNewlines)
        barcode = edited.barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        productName = edited.productName.trimmingCharacters(in: .whitespacesAndNewlines)
        brand = edited.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        category = edited.category.trimmingCharacters(in: .whitespacesAndNewlines)
        description = edited.description.trimmingCharacters(in: .whitespacesAndNewlines)
        color = edited.color.trimmingCharacters(in: .whitespacesAndNewlines)
        material = edited.material.trimmingCharacters(in: .whitespacesAndNewlines)
        size = edited.size.trimmingCharacters(in: .whitespacesAndNewlines)
        variant = edited.variant.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        modifiedDate = now
        lastEditedDate = now
    }
}

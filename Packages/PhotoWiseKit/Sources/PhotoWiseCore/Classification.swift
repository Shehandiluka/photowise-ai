import Foundation

/// Turns Vision's image labels plus a few library facts into one of PhotoWise's categories.
public enum CategoryRules {
    public struct TextSummary: Sendable {
        public var words: Int
        public var amounts: Int
        public var receiptTerms: Int
        public init(words: Int, amounts: Int, receiptTerms: Int) {
            self.words = words
            self.amounts = amounts
            self.receiptTerms = receiptTerms
        }

        /// Counts signals and discards the text itself; recognised text is never stored.
        public init(lines: [String]) {
            let terms: Set<String> = ["total", "subtotal", "tax", "vat", "cash", "change", "receipt", "invoice", "qty", "amount", "card", "paid", "balance"]
            var words = 0, amounts = 0, hits = Set<String>()
            for line in lines {
                for raw in line.split(whereSeparator: { $0 == " " || $0 == ":" || $0 == "\t" }) {
                    words += 1
                    let word = raw.lowercased().trimmingCharacters(in: .punctuationCharacters)
                    if terms.contains(word) { hits.insert(word) }
                    if Self.looksLikeAmount(word) { amounts += 1 }
                }
            }
            self.init(words: words, amounts: amounts, receiptTerms: hits.count)
        }

        /// 12.50, 1,299.00, $4.99, Rs.350.00
        static func looksLikeAmount(_ word: String) -> Bool {
            guard let dot = word.lastIndex(where: { $0 == "." || $0 == "," }) else { return false }
            let cents = word[word.index(after: dot)...]
            return cents.count == 2 && cents.allSatisfy(\.isNumber) && word[..<dot].contains(where: \.isNumber)
        }
    }

    // Identifiers from VNClassifyImageRequest's taxonomy. A test on macOS checks that each one really exists.
    public static let documentLabels: Set<String> = ["document", "printed_page", "handwriting", "book", "newspaper", "whiteboard", "chart", "diagram", "passport", "envelope", "ticket"]
    public static let receiptLabels: Set<String> = ["receipt"]
    public static let foodLabels: Set<String> = ["food", "drink", "dessert", "fruit", "vegetable", "baked_goods", "bread", "soup", "meat", "seafood", "salad", "cake"]
    public static let petLabels: Set<String> = ["cat", "adult_cat", "kitten", "feline", "dog", "canine", "hound", "hamster", "rabbit", "parrot", "parakeet"]
    public static let peopleLabels: Set<String> = ["people", "adult", "child", "baby", "crowd"]
    public static let travelLabels: Set<String> = ["castle", "monument", "tower", "bridge", "cityscape", "airplane", "airport", "luggage", "ruins", "lighthouse", "skyscraper", "train_station", "statue"]
    /// Weaker hints of a sight worth travelling for. A building may just as well be home.
    public static let buildingLabels: Set<String> = ["building", "arch", "dome", "clock_tower", "aircraft"]
    public static let natureLabels: Set<String> = ["mountain", "beach", "ocean", "forest", "flower", "waterfall", "lake", "river", "sunset_sunrise", "desert", "tree", "plant", "cliff", "jungle", "foliage", "hill", "water_body", "canyon", "snow"]

    public static var allLabels: Set<String> {
        documentLabels.union(receiptLabels).union(foodLabels).union(petLabels)
            .union(peopleLabels).union(travelLabels).union(buildingLabels).union(natureLabels)
    }

    private static func best(_ set: Set<String>, _ labels: [String: Float]) -> Float {
        set.reduce(0) { max($0, labels[$1] ?? 0) }
    }

    /// A picture with a caption: saved from elsewhere, a few words, and a clear subject that is not paper or a screen.
    /// Version 1 took any saved picture with some text for a meme, which on a real library swept up ID documents,
    /// handwritten notes and photos of screens. There is no measured accuracy for this category.
    static func looksLikeMeme(asset: PhotoAssetRecord, labels: [String: Float], faceCount: Int, text: TextSummary, paper: Float) -> Bool {
        guard asset.traits.contains(.savedFromElsewhere), (3...25).contains(text.words), text.amounts == 0, text.receiptTerms == 0, paper < 0.1 else { return false }
        if best(screenLabels, labels) >= 0.1 { return false }
        let subject = max(best(peopleLabels, labels), best(petLabels, labels), best(["animal", "illustrations"], labels), faceCount > 0 ? 0.75 : 0)
        return subject >= 0.5
    }

    public static let screenLabels: Set<String> = ["screenshot", "computer", "computer_monitor", "computer_keyboard", "consumer_electronics", "television", "laptop"]

    /// A faint sign of a receipt is worth reading again with more care. The fast reader misses most small figures.
    public static func needsCarefulText(_ labels: [String: Float]) -> Bool { (0.1..<0.25).contains(labels["receipt"] ?? 0) }

    /// Text recognition is the slowest step, so it runs only when it can change the answer.
    public static func needsText(asset: PhotoAssetRecord, labels: [String: Float], faceCount: Int) -> Bool {
        guard asset.kind == .image, !asset.isScreenshot else { return false }
        if best(documentLabels.union(receiptLabels), labels) >= 0.1 || (labels["screenshot"] ?? 0) >= 0.1 { return true }
        return asset.traits.contains(.savedFromElsewhere)
    }

    public static func classify(asset: PhotoAssetRecord, labels: [String: Float], faceCount: Int, text: TextSummary?) -> PhotoCategory {
        if asset.isScreenshot { return .screenshot }
        // Weights and the 0.3 floor were chosen on half of the evaluation pictures and checked on the other half.
        // See DUPLICATE_DETECTION_ACCURACY_REPORT.md.
        let paper = best(documentLabels, labels), receipt = best(receiptLabels, labels)
        if let text {
            if text.receiptTerms >= 2 && text.amounts >= 2 { return .receipt }
            // Of 870 public pictures that are no receipts, none reached 0.16. Faded or foreign ones often have no readable amount.
            if receipt >= 0.1 && (text.amounts >= 1 || text.receiptTerms >= 1) { return .receipt }
            if looksLikeMeme(asset: asset, labels: labels, faceCount: faceCount, text: text, paper: paper) { return .meme }
        }
        if receipt >= 0.25 { return .receipt }
        // An ID page has a face on it, but it is a document first.
        if (labels["passport"] ?? 0) >= 0.3 { return .document }
        let ranked: [(PhotoCategory, Float)] = [
            (.pets, best(petLabels, labels) * 1.1),
            (.food, best(foodLabels, labels)),
            (.people, max(best(peopleLabels, labels), faceCount > 0 ? 0.75 : 0)),
            (.travel, max(best(travelLabels, labels), best(buildingLabels, labels) * 0.6)),
            // Plants turn up behind almost everything, and a car on a road is not nature.
            (.nature, (labels["automobile"] ?? 0) >= 0.4 ? 0 : best(natureLabels, labels) * 0.8),
            (.document, (text?.words ?? 0) >= 8 || paper >= 0.7 ? paper : paper * 0.7),
        ]
        if let top = ranked.max(by: { $0.1 < $1.1 }), top.1 >= 0.3 { return top.0 }
        return asset.traits.contains(.savedFromElsewhere) ? .downloaded : .other
    }
}

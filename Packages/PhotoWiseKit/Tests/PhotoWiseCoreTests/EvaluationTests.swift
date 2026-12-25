import XCTest
@testable import PhotoWiseCore

/// Accuracy on public pictures, using fingerprints written by `EvaluationDump` on a Mac and the app's own matching code.
///   gunzip -k Evaluation/pairs.tsv.gz && PHOTOWISE_EVAL=$PWD/Evaluation swift test -c release --filter EvaluationTests
/// Thresholds were chosen on half of the pictures ("tune") and are reported on the other half ("test").
final class EvaluationTests: XCTestCase {
    struct Row { let set: String, name: String, variant: String; var row: GroupingRow; let isTest: Bool }

    static func folder() throws -> URL {
        guard let p = ProcessInfo.processInfo.environment["PHOTOWISE_EVAL"] else { throw XCTSkip("Set PHOTOWISE_EVAL to run") }
        return URL(fileURLWithPath: p)
    }

    static func loadRows() throws -> [Row] {
        try String(contentsOf: folder().appendingPathComponent("pairs.tsv"), encoding: .utf8).split(separator: "\n").map { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let w = Int(f[3])!, h = Int(f[4])!
            var traits: AssetTraits = [.deletable]
            if f[0] == "screens" { traits.insert(.screenshot) } else if f[2] != "original" || f[0] == "unrelated" { traits.insert(.savedFromElsewhere) }
            let a = PhotoAssetRecord(id: f[1] + "/" + f[2], kind: .image, creationDate: nil, pixelWidth: w, pixelHeight: h, fileSize: Int64(w * h), isFileSizeExact: false, traits: traits)
            let r = ImageAnalysisRecord(assetIdentifier: a.id, perceptualHash: UInt64(f[5], radix: 16), differenceHash: UInt64(f[6], radix: 16), hashIsReliable: f[7] == "1",
                                        featurePrint: Data(base64Encoded: f[8]).flatMap(FeatureVector.init(data:)), previewEdge: min(512, max(w, h)), thumbprint: f.count > 9 ? Data(base64Encoded: f[9]).flatMap(Thumbprint.init(data:)) : nil)
            return Row(set: f[0], name: f[1], variant: f[2], row: GroupingRow(asset: a, analysis: r), isTest: f[1].hashValueStable % 2 == 0)
        }
    }

    /// The way the app decides: a hash or Vision finds the pair, the overlay judges it.
    private func level(_ a: Row, _ b: Row, _ s: GroupingSettings) -> MatchConfidence? {
        let x = a.row.analysis, y = b.row.analysis
        guard x.hashIsReliable, y.hashIsReliable else { return nil }
        let look = x.featurePrint.flatMap { p in y.featurePrint.map { p.distance(to: $0) } } ?? 9
        guard PerceptualHash.distance(x.perceptualHash!, y.perceptualHash!) <= s.nearHashDistance || (look <= GroupingEngine.copyDistance && a.set != "screens") else { return nil }
        return GroupingEngine.copyLevel(a.row, b.row, s)
    }
    private func near(_ a: Row, _ b: Row, _ s: GroupingSettings) -> Bool { level(a, b, s) != nil }

    private func percent(_ k: Int, _ n: Int) -> String {
        guard n > 0 else { return "-" }
        // Wilson 95% interval, which behaves near 0 and 100%.
        let p = Double(k) / Double(n), z = 1.96, m = Double(n), d = 1 + z * z / m
        let c = (p + z * z / (2 * m)) / d, h = z * (p * (1 - p) / m + z * z / (4 * m * m)).squareRoot() / d
        return String(format: "%.1f%% (%d of %d, 95%% CI %.1f-%.1f)", p * 100, k, n, max(0, c - h) * 100, min(1, c + h) * 100)
    }

    func testDuplicateAccuracy() throws {
        let all = try Self.loadRows()
        for (name, settings) in [("strict", GroupingSettings.strict), ("balanced", .balanced), ("relaxed", .relaxed)] {
            for part in ["tune", "test"] {
                let rows = all.filter { $0.isTest == (part == "test") }
                let originals = rows.filter { $0.set == "unrelated" && $0.variant == "original" }, byName = Dictionary(uniqueKeysWithValues: originals.map { ($0.name, $0) })
                var found: [String: (Int, Int)] = [:]
                for r in rows where r.set == "unrelated" && r.variant != "original" {
                    guard let o = byName[r.name] else { continue }
                    let hit = near(o, r, settings)
                    found[r.variant, default: (0, 0)].0 += hit ? 1 : 0
                    found[r.variant, default: (0, 0)].1 += 1
                }
                for v in found.keys.sorted() { print("EVAL \(name) \(part) recall \(v): \(percent(found[v]!.0, found[v]!.1))") }
                func pairs(_ set: [Row], same: (Row, Row) -> Bool = { _, _ in true }) -> (Int, Int, [String]) {
                    var wrong = 0, n = 0, list: [String] = []
                    for i in set.indices { for j in 0..<i where same(set[i], set[j]) { n += 1; if near(set[i], set[j], settings) { wrong += 1; list.append(set[j].name + "~" + set[i].name) } } }
                    return (wrong, n, list)
                }
                let u = pairs(originals)
                print("EVAL \(name) \(part) unrelated pairs matched: \(u.0) of \(u.1) \(u.2.prefix(8))")
                // Frames of one scene, treated as if saved from a chat, so that capture time cannot help.
                var frames = rows.filter { $0.set == "sequence" }
                for i in frames.indices { frames[i].row.asset.traits.insert(.savedFromElsewhere) }
                let s = pairs(frames) { $0.name.dropLast(4) == $1.name.dropLast(4) }
                print("EVAL \(name) \(part) different shots of one scene matched: \(percent(s.0, s.1))")
                var levels: [String: Int] = [:], right: [String: Int] = [:]
                for i in frames.indices { for j in 0..<i where frames[i].name.dropLast(4) == frames[j].name.dropLast(4) && near(frames[i], frames[j], settings) {
                    levels["\(level(frames[i], frames[j], settings)!)", default: 0] += 1
                } }
                for r in rows where r.set == "unrelated" && r.variant != "original" { if let o = byName[r.name], near(o, r, settings) { right["\(level(o, r, settings)!)", default: 0] += 1 } }
                print("EVAL \(name) \(part) confidence: wrong scene pairs \(levels), true copies \(right)")
                let c = pairs(rows.filter { $0.set == "screens" })
                print("EVAL \(name) \(part) different screenshots matched: \(percent(c.0, c.1))")
                let precisionBase = found.filter { $0.key != "mirror" }.values.reduce((0, 0)) { ($0.0 + $1.0, $0.1 + $1.1) }
                print("EVAL \(name) \(part) copies overall: recall \(percent(precisionBase.0, precisionBase.1)), precision against all wrong pairs \(percent(precisionBase.0, precisionBase.0 + u.0 + s.0 + c.0))")
                if name != "relaxed" { XCTAssertLessThanOrEqual(u.0, 1, "unrelated pictures in a duplicate group") }
            }
        }
    }

    /// Writes how each pair lies over each other, for choosing the limits in `ThumbMatch`.
    func testThumbStatistics() throws {
        let all = try Self.loadRows(), byName = Dictionary(uniqueKeysWithValues: all.filter { $0.set == "unrelated" && $0.variant == "original" }.map { ($0.name, $0) })
        var out = ["part,kind,look,hash,corr,agree,worst,strip,ccorr,cagree,cworst,cscale"], started = Date(), crops = 0
        func line(_ kind: String, _ a: Row, _ b: Row) {
            guard let ta = a.row.analysis.thumbprint, let tb = b.row.analysis.thumbprint, let fa = a.row.analysis.featurePrint, let fb = b.row.analysis.featurePrint else { return }
            let look = fa.distance(to: fb), hash = PerceptualHash.distance(a.row.analysis.perceptualHash!, b.row.analysis.perceptualHash!)
            guard kind.hasPrefix("copy") || look <= 0.6 || hash <= 7 else { return }
            let m = ta.compare(tb), c = ta.findCrop(tb)
            crops += 1
            out.append("\(a.isTest ? "test" : "tune"),\(kind),\(look),\(hash),\(m?.correlation ?? -1),\(m?.agreement ?? -1),\(m?.worstArea ?? 9),\(m?.differsOnlyInStrip ?? false),\(c?.correlation ?? -1),\(c?.agreement ?? -1),\(c?.worstArea ?? 9),\(c?.scale ?? 0)")
        }
        for r in all where r.set == "unrelated" && r.variant != "original" { if let o = byName[r.name] { line("copy-" + r.variant, o, r) } }
        for part in [true, false] {
            let f = all.filter { $0.set == "sequence" && $0.isTest == part }, u = all.filter { $0.set == "unrelated" && $0.variant == "original" && $0.isTest == part }
            for i in f.indices { for j in 0..<i { line(f[i].name.dropLast(4) == f[j].name.dropLast(4) ? "scene" : "otherscene", f[j], f[i]) } }
            for i in u.indices { for j in 0..<i { line("unrelated", u[j], u[i]) } }
        }
        print("EVAL thumbs \(out.count) pairs, \(Date().timeIntervalSince(started) / Double(max(crops, 1)) * 1000) ms each")
        try out.joined(separator: "\n").write(to: Self.folder().appendingPathComponent("thumbs.csv"), atomically: true, encoding: .utf8)
        started = Date()
    }

    func testSimilarityDistances() throws {
        let all = try Self.loadRows().filter { $0.isTest }
        let frames = all.filter { $0.set == "sequence" }, originals = all.filter { $0.set == "unrelated" && $0.variant == "original" }
        func distances(_ s: [Row], _ keep: (Row, Row) -> Bool) -> [Float] {
            var out: [Float] = []
            for i in s.indices { for j in 0..<i where keep(s[i], s[j]) { if let a = s[i].row.analysis.featurePrint, let b = s[j].row.analysis.featurePrint { out.append(a.distance(to: b)) } } }
            return out.sorted()
        }
        let scene = distances(frames) { $0.name.dropLast(4) == $1.name.dropLast(4) }, apart = distances(originals) { _, _ in true }
        for (label, d) in [("one scene", scene), ("unrelated", apart)] where !d.isEmpty {
            print("EVAL similar \(label) n=\(d.count) p1=\(d[d.count / 100]) p10=\(d[d.count / 10]) p50=\(d[d.count / 2]) p90=\(d[d.count * 9 / 10])")
        }
        for t in [Float(0.25), 0.35, 0.4, 0.45, 0.5, 0.55, 0.6, 0.65] {
            print("EVAL similar threshold \(t): one scene \(percent(scene.filter { $0 <= t }.count, scene.count)), unrelated \(apart.filter { $0 <= t }.count) of \(apart.count)")
        }
    }

    func testCategories() throws {
        let lines = try String(contentsOf: Self.folder().appendingPathComponent("categories.tsv"), encoding: .utf8).split(separator: "\n")
        var table: [String: [String: Int]] = [:]
        for line in lines {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init), truth = String(f[0].split(separator: "_")[0])
            guard f[0].hashValueStable % 2 == 0 || truth == "receipt" else { continue }
            let labels = Dictionary(f[5].split(separator: ",").compactMap { p -> (String, Float)? in let k = p.split(separator: ":"); return k.count == 2 ? (String(k[0]), Float(k[1])!) : nil }, uniquingKeysWith: max)
            let asset = PhotoAssetRecord(id: f[0], kind: .image, creationDate: nil, pixelWidth: 1000, pixelHeight: 1000, traits: [.deletable]), faces = Int(f[1])!
            let careful = f.count > 6 ? f[6].split(separator: ",").compactMap { Int($0) } : []
            let summary = CategoryRules.needsCarefulText(labels) && careful.count == 7 ? CategoryRules.TextSummary(words: careful[1], amounts: careful[2], receiptTerms: careful[3]) : CategoryRules.TextSummary(words: Int(f[2])!, amounts: Int(f[3])!, receiptTerms: Int(f[4])!)
            let text = CategoryRules.needsText(asset: asset, labels: labels, faceCount: faces) ? summary : nil
            table[truth, default: [:]][CategoryRules.classify(asset: asset, labels: labels, faceCount: faces, text: text).rawValue, default: 0] += 1
        }
        for t in table.keys.sorted() {
            let row = table[t]!, n = row.values.reduce(0, +), key = t == "drawnreceipt" ? "receipt" : t
            let called = table.filter { $0.key != "drawnreceipt" || key == "receipt" }.values.reduce(0) { $0 + ($1[key] ?? 0) }
            print("EVAL category \(t): recall \(percent(row[key] ?? 0, n)), precision in this mix \(percent(row[key] ?? 0, called)), called \(row.sorted { $0.value > $1.value }.map { "\($0.key):\($0.value)" })")
        }
    }
}

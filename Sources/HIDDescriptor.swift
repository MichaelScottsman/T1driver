import Foundation

/// One value in a HID report, as laid out by the report descriptor.
struct HIDField {
    enum Kind: UInt8 { case input = 0, output, feature }

    var kind: Kind
    var reportID: UInt8
    var bitOffset: Int      // from the start of the report, not counting the report ID byte
    var bitSize: Int
    var usage: UInt32       // usage page << 16 | usage id
    var logicalMin: Int
    var logicalMax: Int
    var physicalMin: Int
    var physicalMax: Int
    var unit: UInt32
    var unitExponent: Int
    var isConstant: Bool
    var collection: Int?    // innermost enclosing collection

    var usagePage: UInt32 { usage >> 16 }
    var usageID: UInt32 { usage & 0xFFFF }

    /// Millimetres per logical unit, when the descriptor gives a physical size in cm or inches.
    var millimetresPerUnit: Double? {
        let logicalRange = Double(logicalMax - logicalMin)
        let physicalRange = Double(physicalMax - physicalMin)
        guard logicalRange > 0, physicalRange > 0 else { return nil }
        let base: Double
        switch unit & 0xF {
        case 1: base = 10      // SI linear: centimetres
        case 3: base = 25.4    // English linear: inches
        default: return nil
        }
        return physicalRange * pow(10, Double(unitExponent)) * base / logicalRange
    }

    func value(in report: UnsafePointer<UInt8>, length: Int, skipReportID: Bool) -> Int {
        let start = (skipReportID ? 8 : 0) + bitOffset
        var raw: UInt64 = 0
        for bit in 0..<min(bitSize, 63) {
            let position = start + bit
            let byte = position >> 3
            if byte >= length { break }
            if (report[byte] >> UInt8(position & 7)) & 1 != 0 { raw |= 1 << UInt64(bit) }
        }
        if logicalMin < 0, bitSize > 0, bitSize < 63, raw & (1 << UInt64(bitSize - 1)) != 0 {
            return Int(raw) - (1 << bitSize)
        }
        return Int(raw)
    }

    func write(_ value: Int, into report: inout [UInt8], skipReportID: Bool) {
        let start = (skipReportID ? 8 : 0) + bitOffset
        for bit in 0..<bitSize {
            let position = start + bit
            let byte = position >> 3
            guard byte < report.count else { return }
            let mask = UInt8(1 << (position & 7))
            if (value >> bit) & 1 != 0 { report[byte] |= mask } else { report[byte] &= ~mask }
        }
    }
}

struct HIDCollection {
    var usage: UInt32
    var type: UInt8
    var parent: Int?
}

/// Minimal HID report descriptor parser: enough to locate every field's bit position.
struct HIDDescriptor {
    private(set) var fields: [HIDField] = []
    private(set) var collections: [HIDCollection] = []
    /// Total bits per report, keyed by "kind:reportID".
    private(set) var reportBits: [String: Int] = [:]

    var usesReportIDs: Bool { fields.contains { $0.reportID != 0 } }

    init(_ bytes: [UInt8]) {
        struct Globals {
            var usagePage: UInt32 = 0
            var logicalMin = 0, logicalMax = 0, logicalMaxUnsigned = 0
            var physicalMin = 0, physicalMax = 0, physicalMaxUnsigned = 0
            var unit: UInt32 = 0, unitExponent = 0
            var reportSize = 0, reportCount = 0
            var reportID: UInt8 = 0
        }
        var g = Globals()
        var globalStack: [Globals] = []
        var usages: [(value: UInt32, extended: Bool)] = []
        var usageMin: (value: UInt32, extended: Bool)?
        var usageMax: (value: UInt32, extended: Bool)?
        var open: [Int] = []

        // 16-bit usages take the usage page that is current when the main item is reached.
        func resolve(_ u: (value: UInt32, extended: Bool)) -> UInt32 {
            u.extended ? u.value : (g.usagePage << 16) | (u.value & 0xFFFF)
        }

        var i = 0
        while i < bytes.count {
            let prefix = bytes[i]
            if prefix == 0xFE {  // long item; never used by touchpads
                guard i + 1 < bytes.count else { break }
                i += 3 + Int(bytes[i + 1])
                continue
            }
            let size = [0, 1, 2, 4][Int(prefix & 3)]
            guard i + size < bytes.count else { break }
            var raw: UInt32 = 0
            for k in 0..<size { raw |= UInt32(bytes[i + 1 + k]) << UInt32(8 * k) }
            let signed: Int
            switch size {
            case 1: signed = Int(Int8(truncatingIfNeeded: raw))
            case 2: signed = Int(Int16(truncatingIfNeeded: raw))
            case 4: signed = Int(Int32(truncatingIfNeeded: raw))
            default: signed = 0
            }
            let type = (prefix >> 2) & 3
            let tag = prefix >> 4
            i += 1 + size

            switch type {
            case 0:  // Main
                switch tag {
                case 0x8, 0x9, 0xB:
                    let kind: HIDField.Kind = tag == 0x8 ? .input : tag == 0x9 ? .output : .feature
                    let key = "\(kind.rawValue):\(g.reportID)"
                    var offset = reportBits[key] ?? 0
                    var list = usages.map(resolve)
                    if let lo = usageMin, let hi = usageMax {
                        let a = resolve(lo), b = resolve(hi)
                        if b >= a && b - a < 4096 { list += Array(a...b) }
                    }
                    let isConstant = raw & 1 != 0
                    let isVariable = raw & 2 != 0
                    let logicalMax = g.logicalMax < g.logicalMin ? g.logicalMaxUnsigned : g.logicalMax
                    let physicalMax = g.physicalMax < g.physicalMin ? g.physicalMaxUnsigned : g.physicalMax
                    for n in 0..<g.reportCount {
                        let usage: UInt32 = list.isEmpty ? 0 : isVariable ? list[min(n, list.count - 1)] : list[0]
                        fields.append(HIDField(
                            kind: kind, reportID: g.reportID, bitOffset: offset, bitSize: g.reportSize,
                            usage: usage, logicalMin: g.logicalMin, logicalMax: logicalMax,
                            physicalMin: g.physicalMin, physicalMax: physicalMax,
                            unit: g.unit, unitExponent: g.unitExponent,
                            isConstant: isConstant, collection: open.last))
                        offset += g.reportSize
                    }
                    reportBits[key] = offset
                case 0xA:
                    let usage = usages.first.map(resolve) ?? 0
                    collections.append(HIDCollection(usage: usage, type: UInt8(raw & 0xFF), parent: open.last))
                    open.append(collections.count - 1)
                case 0xC:
                    _ = open.popLast()
                default:
                    break
                }
                usages = []
                usageMin = nil
                usageMax = nil
            case 1:  // Global
                switch tag {
                case 0x0: g.usagePage = raw
                case 0x1: g.logicalMin = signed
                case 0x2: g.logicalMax = signed; g.logicalMaxUnsigned = Int(raw)
                case 0x3: g.physicalMin = signed
                case 0x4: g.physicalMax = signed; g.physicalMaxUnsigned = Int(raw)
                case 0x5: let e = Int(raw & 0xF); g.unitExponent = e >= 8 ? e - 16 : e
                case 0x6: g.unit = raw
                case 0x7: g.reportSize = Int(raw)
                case 0x8: g.reportID = UInt8(truncatingIfNeeded: raw)
                case 0x9: g.reportCount = Int(raw)
                case 0xA: globalStack.append(g)
                case 0xB: if let saved = globalStack.popLast() { g = saved }
                default: break
                }
            case 2:  // Local
                let extended = size == 4
                switch tag {
                case 0x0: usages.append((raw, extended))
                case 0x1: usageMin = (raw, extended)
                case 0x2: usageMax = (raw, extended)
                default: break
                }
            default:
                break
            }
        }
    }
}

/// Where the pieces of a Windows Precision Touchpad report live.
struct PTPLayout {
    struct Finger {
        var tip: HIDField?
        var confidence: HIDField?
        var contactID: HIDField?
        var x: HIDField
        var y: HIDField
    }

    let usesReportIDs: Bool
    let inputReportID: UInt8
    let fingers: [Finger]
    let contactCount: HIDField?
    let scanTime: HIDField?
    let buttons: [HIDField]
    let mmPerUnitX: Double
    let mmPerUnitY: Double
    /// Feature reports to send so the pad reports touches: report ID → (field, value).
    let configuration: [UInt8: [(field: HIDField, value: Int)]]
    let featureLengths: [UInt8: Int]

    var widthMM: Double { Double(fingers[0].x.logicalMax - fingers[0].x.logicalMin) * mmPerUnitX }
    var heightMM: Double { Double(fingers[0].y.logicalMax - fingers[0].y.logicalMin) * mmPerUnitY }

    init?(_ descriptor: HIDDescriptor) {
        let collections = descriptor.collections
        func ancestor(of collection: Int?, withUsage usage: UInt32) -> Int? {
            var current = collection
            while let index = current {
                if collections[index].usage == usage { return index }
                current = collections[index].parent
            }
            return nil
        }

        let touchpadUsage: UInt32 = 0x000D_0005
        let fingerUsage: UInt32 = 0x000D_0022
        let inputs = descriptor.fields.filter {
            $0.kind == .input && !$0.isConstant && ancestor(of: $0.collection, withUsage: touchpadUsage) != nil
        }

        var fieldsByFinger: [Int: [HIDField]] = [:]
        var order: [Int] = []
        for field in inputs {
            guard let finger = ancestor(of: field.collection, withUsage: fingerUsage) else { continue }
            if fieldsByFinger[finger] == nil { order.append(finger) }
            fieldsByFinger[finger, default: []].append(field)
        }
        var fingers: [Finger] = []
        for finger in order {
            let fields = fieldsByFinger[finger]!
            func find(_ usage: UInt32) -> HIDField? { fields.first { $0.usage == usage } }
            guard let x = find(0x0001_0030), let y = find(0x0001_0031) else { continue }
            fingers.append(Finger(tip: find(0x000D_0042), confidence: find(0x000D_0047),
                                  contactID: find(0x000D_0051), x: x, y: y))
        }
        guard let first = fingers.first else { return nil }
        let reportID = first.x.reportID

        usesReportIDs = descriptor.usesReportIDs
        inputReportID = reportID
        self.fingers = fingers.filter { $0.x.reportID == reportID }
        contactCount = inputs.first { $0.usage == 0x000D_0054 && $0.reportID == reportID }
        scanTime = inputs.first { $0.usage == 0x000D_0056 && $0.reportID == reportID }
        buttons = inputs.filter { $0.usagePage == 0x09 && $0.reportID == reportID }.sorted { $0.usageID < $1.usageID }

        let fallback = 100.0 / Double(max(1, first.x.logicalMax - first.x.logicalMin))
        let sx = first.x.millimetresPerUnit, sy = first.y.millimetresPerUnit
        mmPerUnitX = sx ?? sy ?? fallback
        mmPerUnitY = sy ?? sx ?? fallback

        var configuration: [UInt8: [(field: HIDField, value: Int)]] = [:]
        for field in descriptor.fields where field.kind == .feature {
            switch field.usage {
            case 0x000D_0052: configuration[field.reportID, default: []].append((field, 3))  // Input Mode = touchpad
            case 0x000D_0057, 0x000D_0058: configuration[field.reportID, default: []].append((field, 1))  // surface + button switch on
            default: break
            }
        }
        self.configuration = configuration
        var lengths: [UInt8: Int] = [:]
        for id in configuration.keys {
            let bits = descriptor.reportBits["\(HIDField.Kind.feature.rawValue):\(id)"] ?? 8
            lengths[id] = (bits + 7) / 8 + (descriptor.usesReportIDs ? 1 : 0)
        }
        featureLengths = lengths
    }
}

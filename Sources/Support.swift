import Foundation

enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/T1Driver.log")
    private static var handle: FileHandle?
    private static var lines = 0
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func setup() {
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 5_000_000 {
            try? fm.removeItem(at: url)
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
    }

    static func info(_ message: String) {
        lines += 1
        guard lines < 300_000, let data = "\(formatter.string(from: Date())) \(message)\n".data(using: .utf8) else { return }
        handle?.write(data)
    }

    static var debug: Bool { UserDefaults.standard.bool(forKey: "debugLog") }
}

func hex(_ bytes: UnsafePointer<UInt8>, _ count: Int) -> String {
    (0..<count).map { String(format: "%02x", bytes[$0]) }.joined(separator: " ")
}

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}

enum Settings {
    static func register() {
        UserDefaults.standard.register(defaults: [
            "tapToClick": true,
            "tapToDrag": true,
            "dragLock": false,
            "secondaryClickMode": "twoFinger", // twoFinger, bottomRight, bottomLeft, off
            "threeFingerTapAction": "middleClick", // middleClick, lookUp, off
            "smartZoom": false,
            "naturalScrolling": true,
            "threeFingerSwipes": true,
            "threeFingerDrag": false,
            "pinchToZoom": true,
            "swipeFingerCount": "threeOrFour", // three, four, threeOrFour
            "swipeUpAction": "missionControl",
            "swipeDownAction": "appExpose",
            "swipeLeftAction": "spaceRight",
            "swipeRightAction": "spaceLeft",
            "pointerSpeed": 1.0,
            "scrollSpeed": 1.0,
            "debugLog": false,
            // Fine tuning, adjustable without rebuilding:
            //   defaults write local.T1Driver pointerMinGain -float 4
            "pointerMinGain": 3.5,        // cursor points per mm of finger travel when moving slowly
            "pointerAccel": 0.10,         // extra points/mm for every mm/s of finger speed
            "pointerMaxGain": 30.0,
            "scrollMinGain": 6.0,         // scroll pixels per mm when moving slowly
            "scrollAccel": 0.05,
            "scrollMaxGain": 22.0,
            "momentumFriction": 2.6,      // per second; higher stops coasting sooner
            "momentumMaxSpeed": 7000.0,   // px/s
            "restingEdge": 8.0,           // mm; touches starting this close to the bottom edge are ignored until they move
            "tapMaxTime": 0.22,           // seconds
            "tapMaxTravel": 2.5,          // mm
            "rightClickMaxSpread": 35.0,  // mm between two fingers for a two-finger click
            "swipeDistance": 18.0,        // mm of three-finger travel to trigger a swipe
            "pinchStart": 2.0,            // mm the gap between two fingers must change to start a pinch
            "pinchGain": 1.0,             // zoom per relative change in finger spacing
            "liftTimeout": 0.5,           // seconds without reports before touches count as lifted
        ])
    }
}

enum SecondaryClickMode: String { case twoFinger, bottomRight, bottomLeft, off }
enum ThreeFingerTapAction: String { case middleClick, lookUp, off }
enum SwipeFingerCount: String { case three, four, threeOrFour }
enum SwipeAction: String { case missionControl, appExpose, spaceLeft, spaceRight, desktop, none }

/// Snapshot of the settings, taken at the start of every touch.
struct Tuning {
    var tapToClick: Bool
    var tapToDrag: Bool
    var dragLock: Bool
    var secondaryClickMode: SecondaryClickMode
    var threeFingerTapAction: ThreeFingerTapAction
    var smartZoom: Bool
    var naturalScrolling: Bool
    var threeFingerSwipes: Bool
    var threeFingerDrag: Bool
    var pinchToZoom: Bool
    var swipeFingerCount: SwipeFingerCount
    var swipeUpAction: SwipeAction
    var swipeDownAction: SwipeAction
    var swipeLeftAction: SwipeAction
    var swipeRightAction: SwipeAction
    var pointerSpeed: Double
    var pointerMinGain: Double
    var pointerAccel: Double
    var pointerMaxGain: Double
    var scrollSpeed: Double
    var scrollMinGain: Double
    var scrollAccel: Double
    var scrollMaxGain: Double
    var momentumFriction: Double
    var momentumMaxSpeed: Double
    var restingEdge: Double
    var tapMaxTime: Double
    var tapMaxTravel: Double
    var rightClickMaxSpread: Double
    var swipeDistance: Double
    var pinchStart: Double
    var pinchGain: Double
    var liftTimeout: Double

    static func load() -> Tuning {
        let d = UserDefaults.standard
        return Tuning(
            tapToClick: d.bool(forKey: "tapToClick"),
            tapToDrag: d.bool(forKey: "tapToDrag"),
            dragLock: d.bool(forKey: "dragLock"),
            secondaryClickMode: SecondaryClickMode(rawValue: d.string(forKey: "secondaryClickMode") ?? "twoFinger") ?? .twoFinger,
            threeFingerTapAction: ThreeFingerTapAction(rawValue: d.string(forKey: "threeFingerTapAction") ?? "middleClick") ?? .middleClick,
            smartZoom: d.bool(forKey: "smartZoom"),
            naturalScrolling: d.bool(forKey: "naturalScrolling"),
            threeFingerSwipes: d.bool(forKey: "threeFingerSwipes"),
            threeFingerDrag: d.bool(forKey: "threeFingerDrag"),
            pinchToZoom: d.bool(forKey: "pinchToZoom"),
            swipeFingerCount: SwipeFingerCount(rawValue: d.string(forKey: "swipeFingerCount") ?? "threeOrFour") ?? .threeOrFour,
            swipeUpAction: SwipeAction(rawValue: d.string(forKey: "swipeUpAction") ?? "missionControl") ?? .missionControl,
            swipeDownAction: SwipeAction(rawValue: d.string(forKey: "swipeDownAction") ?? "appExpose") ?? .appExpose,
            swipeLeftAction: SwipeAction(rawValue: d.string(forKey: "swipeLeftAction") ?? "spaceRight") ?? .spaceRight,
            swipeRightAction: SwipeAction(rawValue: d.string(forKey: "swipeRightAction") ?? "spaceLeft") ?? .spaceLeft,
            pointerSpeed: d.double(forKey: "pointerSpeed"),
            pointerMinGain: d.double(forKey: "pointerMinGain"),
            pointerAccel: d.double(forKey: "pointerAccel"),
            pointerMaxGain: d.double(forKey: "pointerMaxGain"),
            scrollSpeed: d.double(forKey: "scrollSpeed"),
            scrollMinGain: d.double(forKey: "scrollMinGain"),
            scrollAccel: d.double(forKey: "scrollAccel"),
            scrollMaxGain: d.double(forKey: "scrollMaxGain"),
            momentumFriction: d.double(forKey: "momentumFriction"),
            momentumMaxSpeed: d.double(forKey: "momentumMaxSpeed"),
            restingEdge: d.double(forKey: "restingEdge"),
            tapMaxTime: d.double(forKey: "tapMaxTime"),
            tapMaxTravel: d.double(forKey: "tapMaxTravel"),
            rightClickMaxSpread: d.double(forKey: "rightClickMaxSpread"),
            swipeDistance: d.double(forKey: "swipeDistance"),
            pinchStart: d.double(forKey: "pinchStart"),
            pinchGain: d.double(forKey: "pinchGain"),
            liftTimeout: d.double(forKey: "liftTimeout"))
    }
}

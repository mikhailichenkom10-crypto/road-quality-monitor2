import SwiftUI
import Combine
import CoreMotion
import CoreLocation
import MapKit
import Charts

// MARK: - Автомобіль і чутливість

enum CarClass: String, CaseIterable, Identifiable {
    case hatch = "Хетчбек", sedan = "Седан", crossover = "Кросовер"
    case suv = "Позашляховик", van = "Мікроавтобус", sport = "Спорткар"
    var id: String { rawValue }

    /// Множник меж якості: жорсткіша підвіска передає більше тряски, тому межі вищі.
    var shakeFactor: Double { base / 4.0 }

    /// Базовий поріг ями, м/с². М’яка підвіска гасить удар, тому поріг нижчий.
    var base: Double {
        switch self {
        case .hatch, .sedan: return 4.0
        case .crossover: return 3.5
        case .suv: return 3.0
        case .van: return 4.5
        case .sport: return 5.0
        }
    }

    static func guess(model: String) -> CarClass? {
        let m = model.lowercased()
        let table: [(String, CarClass)] = [
            ("land cruiser", .suv), ("prado", .suv), ("patrol", .suv), ("pajero", .suv), ("x5", .suv), ("q7", .suv), ("defender", .suv),
            ("rav4", .crossover), ("tiguan", .crossover), ("tucson", .crossover), ("sportage", .crossover), ("qashqai", .crossover),
            ("kuga", .crossover), ("cx-5", .crossover), ("x-trail", .crossover), ("duster", .crossover), ("kodiaq", .crossover),
            ("transporter", .van), ("sprinter", .van), ("vito", .van), ("caddy", .van), ("kangoo", .van),
            ("mustang", .sport), ("911", .sport), ("m3", .sport), ("supra", .sport),
            ("golf", .hatch), ("polo", .hatch), ("fabia", .hatch), ("sandero", .hatch), ("rio", .hatch), ("i30", .hatch), ("focus", .hatch), ("civic", .hatch),
            ("corolla", .sedan), ("camry", .sedan), ("passat", .sedan), ("octavia", .sedan), ("logan", .sedan),
            ("lanos", .sedan), ("sens", .sedan), ("accord", .sedan), ("e-class", .sedan), ("a4", .sedan)
        ]
        return table.first { m.contains($0.0) }?.1
    }
}

// MARK: - Моделі даних

struct Pothole: Identifiable {
    let id = UUID()
    let time: Date
    let coord: CLLocationCoordinate2D?
    let a: Double
    let depthCm: Double
}

struct Tile: Identifiable {
    let id: String
    let coords: [CLLocationCoordinate2D]
}

struct RouteOption: Identifiable {
    let id = UUID()
    let title: String
    let route: MKRoute
    let known: Double
}

struct Quest: Identifiable {
    let id: String
    let icon: String
    let title: String
    let current: Double
    let target: Double
    var done: Bool { current >= target }
    var progress: Double { min(current / target, 1) }
}

extension MKPolyline {
    var lastCoordinate: CLLocationCoordinate2D? {
        pointCount > 0 ? points()[pointCount - 1].coordinate : nil
    }
}

// MARK: - Вулиці, шари карти

struct LatLon: Codable, Hashable {
    var lat: Double
    var lon: Double
    init(_ c: CLLocationCoordinate2D) { lat = c.latitude; lon = c.longitude }
    var coord: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

enum RoadLayer: String, CaseIterable, Identifiable {
    case roughness = "Нерівності", surface = "Покриття", off = "Без шару"
    var id: String { rawValue }
}

enum SurfaceGroup: String, CaseIterable, Identifiable {
    case hard = "З твердим покриттям"
    case transitional = "Перехідного типу"
    case soil = "Ґрунтові та сезонні"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .hard: return Color(red: 0.18, green: 0.42, blue: 1.0)
        case .transitional: return Color(red: 0.65, green: 0.35, blue: 0.85)
        case .soil: return Color(red: 0.55, green: 0.36, blue: 0.20)
        }
    }
}

enum SurfaceType: String, Codable, CaseIterable, Identifiable {
    case asphalt = "Асфальтобетон"
    case concrete = "Цементобетон"
    case paved = "Брущатка, камінь, цегла"
    case crushed = "Щебенева"
    case gravel = "Гравійна"
    case slag = "Шлакова"
    case dirt = "Ґрунтова"
    case winter = "Зимник (сніг, лід)"
    case gati = "Гать (через болото)"
    var id: String { rawValue }
    var group: SurfaceGroup {
        switch self {
        case .asphalt, .concrete, .paved: return .hard
        case .crushed, .gravel, .slag: return .transitional
        case .dirt, .winter, .gati: return .soil
        }
    }
    var dashed: Bool { self == .winter || self == .gati }
}

struct Street: Identifiable, Codable {
    var id = UUID()
    var name: String
    var points: [LatLon]
    var roughness: [Double]        // 0 = ідеально ... 1 = погано, для кожної точки
    var surfaces: [SurfaceType]    // для кожної ділянки між точками
}

struct Seg: Identifiable {
    let id: String
    let coords: [CLLocationCoordinate2D]
    let color: Color
}

/// 0 = зелений, 0.5 = жовтий, 1 = червоний
func roughnessColor(_ r: Double) -> Color {
    let t = min(max(r, 0), 1)
    let stops: [(Double, Double, Double, Double)] = [
        (0.0, 0.36, 0.84, 0.17), (0.3, 0.75, 0.85, 0.12), (0.5, 1.0, 0.76, 0.0),
        (0.75, 1.0, 0.48, 0.05), (1.0, 1.0, 0.14, 0.10)]
    for i in 1..<stops.count where t <= stops[i].0 {
        let a = stops[i - 1], b = stops[i]
        let f = (t - a.0) / (b.0 - a.0)
        return Color(red: a.1 + (b.1 - a.1) * f, green: a.2 + (b.2 - a.2) * f, blue: a.3 + (b.3 - a.3) * f)
    }
    return Color(red: 1.0, green: 0.14, blue: 0.10)
}

func roughnessLabel(_ r: Double) -> String {
    r < 0.33 ? "ідеально" : (r < 0.66 ? "ну піде" : "погано")
}

/// Ріжемо кожну ділянку на дрібні відрізки з проміжним кольором, виходить плавний градієнт.
func gradientSegments(_ s: Street) -> [Seg] {
    guard s.points.count >= 2, s.roughness.count == s.points.count else { return [] }
    // 1) довгі ділянки з різною нерівністю ріжемо на дрібніші, щоб колір змінювався плавно
    var P: [CLLocationCoordinate2D] = [s.points[0].coord]
    var R: [Double] = [s.roughness[0]]
    for i in 0..<(s.points.count - 1) {
        let p0 = s.points[i], p1 = s.points[i + 1]
        let r0 = s.roughness[i], r1 = s.roughness[i + 1]
        let m = Int(abs(r1 - r0) * 12)
        if m > 0 {
            for k in 1...m {
                let f = Double(k) / Double(m + 1)
                P.append(CLLocationCoordinate2D(latitude: p0.lat + (p1.lat - p0.lat) * f,
                                                longitude: p0.lon + (p1.lon - p0.lon) * f))
                R.append(r0 + (r1 - r0) * f)
            }
        }
        P.append(p1.coord)
        R.append(r1)
    }
    // 2) сусідні відрізки одного відтінку зливаємо в одну лінію (так карті легше)
    let steps = 12.0
    func bucket(_ r: Double) -> Int { Int((min(max(r, 0), 1) * steps).rounded()) }
    var out: [Seg] = []
    var cur: [CLLocationCoordinate2D] = [P[0]]
    var curB = bucket((R[0] + R[1]) / 2)
    for i in 0..<(P.count - 1) {
        let b = bucket((R[i] + R[i + 1]) / 2)
        if b != curB {
            out.append(Seg(id: "\(s.id)-\(out.count)", coords: cur, color: roughnessColor(Double(curB) / steps)))
            cur = [P[i]]
            curB = b
        }
        cur.append(P[i + 1])
    }
    out.append(Seg(id: "\(s.id)-\(out.count)", coords: cur, color: roughnessColor(Double(curB) / steps)))
    return out
}

/// Переносить значення нерівності зі старої лінії на нову (після підгонки під дороги) за довжиною.
func resampleRoughness(_ rs: [Double], from a: [LatLon], to b: [LatLon]) -> [Double] {
    func cum(_ p: [LatLon]) -> [Double] {
        var c = [0.0]
        for i in 1..<p.count {
            let dy = (p[i].lat - p[i - 1].lat) * 111_000
            let dx = (p[i].lon - p[i - 1].lon) * 111_320 * cos(p[i].lat * Double.pi / 180)
            c.append(c[i - 1] + (dx * dx + dy * dy).squareRoot())
        }
        return c
    }
    let ca = cum(a), cb = cum(b)
    let ta = max(ca.last ?? 1, 1), tb = max(cb.last ?? 1, 1)
    return cb.map { d in
        let f = d / tb * ta
        var i = 1
        while i < ca.count - 1 && ca[i] < f { i += 1 }
        let span = max(ca[i] - ca[i - 1], 0.0001)
        let u = min(max((f - ca[i - 1]) / span, 0), 1)
        return rs[i - 1] + (rs[i] - rs[i - 1]) * u
    }
}

/// Плавні переходи кольору на стиках ділянок: біля кінця лінії колір рухається до середнього з сусідами.
func blendRoughness(_ items: [(pts: [LatLon], r: Double)]) -> [[Double]] {
    func dist(_ a: LatLon, _ b: LatLon) -> Double {
        let dy = (a.lat - b.lat) * 111_000
        let dx = (a.lon - b.lon) * 111_320 * cos(a.lat * Double.pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
    func neighbor(_ p: LatLon, _ skip: Int) -> Double? {
        var vals: [Double] = []
        for (j, o) in items.enumerated() where j != skip {
            if o.pts.contains(where: { dist($0, p) < 30 }) { vals.append(o.r) }
        }
        return vals.isEmpty ? nil : vals.reduce(0, +) / Double(vals.count)
    }
    func w(_ x: Double, _ D: Double) -> Double {
        if D <= 0 || x >= D { return 0 }
        let t = 1 - x / D
        return t * t * (3 - 2 * t)
    }
    var result: [[Double]] = []
    for (k, it) in items.enumerated() {
        var cum = [0.0]
        for i in 1..<it.pts.count { cum.append(cum[i - 1] + dist(it.pts[i - 1], it.pts[i])) }
        let total = cum.last ?? 0
        let D = min(60.0, 0.45 * total)
        let ds = neighbor(it.pts[0], k).map { ($0 + it.r) / 2 - it.r } ?? 0
        let de = neighbor(it.pts[it.pts.count - 1], k).map { ($0 + it.r) / 2 - it.r } ?? 0
        result.append(cum.map { d in min(max(it.r + ds * w(d, D) + de * w(total - d, D), 0), 1) })
    }
    return result
}

// MARK: - Дані зі скриншота (Люботин)

/// Лінії обведені зі скриншота в пікселях. Вершина: x,y,v де v від 0 (зелений) до 9 (червоний).
/// Прив’язка: синя точка (818, 1235) = 49.96769° Пн, 35.96296° Сх. За лінійкою 250 м ≈ 231 px.
enum RoadSeed {
    static let anchor = CLLocationCoordinate2D(latitude: 49.96769, longitude: 35.96296)

    static let data = """
    0,165,5 30,168,5 60,155,5 90,130,5 110,105,5 150,70,5 190,35,5 225,5,5
    108,112,5 140,160,5 190,215,5 250,285,5 320,355,5 378,396,5
    378,396,5 350,468,5 320,520,5 312,528,5
    378,396,5 392,350,5 405,335,5 430,312,5 455,298,5
    455,298,5 500,262,5 550,225,6 600,180,7 630,152,9
    705,92,9 745,85,7 790,97,6 828,113,6
    852,82,9 828,113,6 790,175,1 750,235,2 725,275,4 708,300,9
    345,0,5 350,50,5 348,95,5 358,150,5 365,190,5 395,238,5 420,250,5 440,285,5 455,298,5
    455,298,5 500,338,5 540,380,5 580,420,5 610,455,5
    225,545,1 262,532,0 300,532,0 380,535,1 390,538,4 440,548,5 500,563,5 530,562,5
    0,198,9 45,228,9 92,262,9 100,290,9 132,312,9 184,352,9 170,380,9 140,425,9 118,465,9
    0,268,9 60,304,9 120,340,9 168,380,9
    0,405,5 30,415,5 55,440,5 65,458,5
    0,715,9 15,745,9 35,775,8 48,795,3 70,830,1 110,890,1 160,950,1 205,1010,1 235,1085,1 240,1120,1 232,1170,1 220,1215,0 207,1236,0
    48,795,3 15,850,9 0,868,9
    48,790,3 60,765,1 105,715,0 140,650,1 172,598,2 188,572,9 220,545,9 232,538,1
    207,1236,0 190,1300,0 165,1370,0 140,1440,0 128,1495,1 95,1535,1 55,1590,1 0,1640,0
    220,1225,9 235,1222,9 260,1190,9 292,1160,8 345,1138,9 430,1105,9 525,1070,9 585,1022,9 680,968,9
    580,835,9 630,900,9 680,965,9
    680,968,9 682,948,9 710,928,9 755,873,9 770,848,8 790,840,5
    790,840,2 810,834,0 830,838,0 870,815,1
    790,840,2 805,845,1 850,893,1 905,960,1 940,1040,2 980,1100,1 1020,1140,1 1040,1152,1 1064,1150,2
    680,968,9 695,985,9 708,1040,8 720,1090,7 735,1130,5 740,1188,5
    738,1190,5 715,1235,5 685,1285,5 640,1335,5 605,1355,5 555,1385,4 540,1400,3
    738,1190,5 780,1197,5 800,1203,6 845,1222,8 915,1238,9 960,1262,9 1020,1290,9 1064,1318,9
    548,1055,5 590,1130,5 635,1208,5
    585,1022,5 630,1095,4 672,1168,2
    672,1168,2 635,1210,1 580,1265,1 548,1300,0 552,1340,1 560,1385,2
    540,1400,3 548,1430,1 565,1480,1 578,1530,2 582,1565,5 585,1592,9
    190,1350,9 218,1348,9 250,1368,5 305,1370,5 345,1385,7 400,1403,6 452,1428,5
    305,1370,9 335,1345,9 368,1324,9
    452,1428,5 540,1400,4
    452,1428,5 430,1465,5 405,1500,5 385,1540,6 372,1562,8
    372,1562,9 360,1575,9 358,1595,9 370,1630,9 385,1665,9 400,1705,9
    372,1562,9 345,1565,9 300,1548,9 240,1525,9 195,1505,9
    150,1468,1 175,1486,1 193,1505,2
    193,1505,5 185,1560,5 165,1620,5 150,1670,5 138,1715,5
    188,1560,5 215,1595,5 245,1640,5 280,1685,5 305,1725,5
    585,1592,5 530,1625,6 470,1665,7 415,1700,8 372,1734,9
    585,1592,5 650,1577,5 700,1555,5 760,1540,5 830,1540,5 885,1552,5 945,1568,9 975,1572,9 1010,1566,7 1064,1550,5
    585,1592,9 610,1630,8 650,1685,7 690,1730,6
    858,790,9 888,730,5 910,745,6 935,760,9 975,692,9 990,687,9 1030,702,9 1064,722,9
    858,790,9 900,845,9 935,885,9 965,905,8 1000,930,6 1020,940,5
    935,762,9 960,790,9 990,820,9 1020,838,9 1064,860,9
    1015,940,5 1015,975,5 1030,1005,5 1064,1030,5
    1005,610,9 1064,640,9
    """

    static func raw(mpp: Double, rot: Double) -> [(name: String, rs: [Double], pts: [LatLon])] {
        let ax = 818.0, ay = 1235.0
        let mLat = 111_000.0
        let mLon = 111_320.0 * cos(anchor.latitude * Double.pi / 180)
        let th = rot * Double.pi / 180
        let c = cos(th), sn = sin(th)
        var out: [(name: String, rs: [Double], pts: [LatLon])] = []
        for (n, line) in data.split(separator: "\n").enumerated() {
            var pts: [LatLon] = []
            var rs: [Double] = []
            for p in line.split(separator: " ") {
                let v = p.split(separator: ",")
                guard v.count == 3, let x = Double(v[0]), let y = Double(v[1]), let q = Double(v[2]) else { continue }
                let dx = x - ax, dy = y - ay
                let rx = dx * c - dy * sn, ry = dx * sn + dy * c
                let lat = anchor.latitude - ry * mpp / mLat
                let lon = anchor.longitude + rx * mpp / mLon
                pts.append(LatLon(CLLocationCoordinate2D(latitude: lat, longitude: lon)))
                rs.append(q / 9)
            }
            guard pts.count >= 2 else { continue }
            out.append((name: "Люботин \(n + 1)", rs: rs, pts: pts))
        }
        return out
    }
}

// MARK: - Головна модель

final class AppModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let motion = CMMotionManager()
    private let manager = CLLocationManager()
    private var buf: [Double] = []
    private var tick = 0
    private var lastHit = Date.distantPast
    private var lastLoc: CLLocation?
    private var booted = false
    private let window = 300
    private let pitLength = 0.5
    private let step = 0.0018          // ~200 м, розмір «соти»
    private var testMode = false
    private var previewOnly = false
    private var liveTick = 0

    // Запис
    @Published var running = false
    @Published var speed = 0.0
    @Published var sigma = 0.0
    @Published var location: CLLocation?
    @Published var threshold = 4.0
    @Published var baselineSigma = 0.8
    @Published var potholes: [Pothole] = []

    // Живий показник коливань (для налаштування чутливості)
    @Published var previewing = false
    @Published var liveA = 0.0
    @Published var livePeak = 0.0
    @Published var liveChart: [Double] = []

    // Прогрес
    @Published var cells: Set<String> = []
    @Published var shapes: [Tile] = []
    @Published var km = 0.0
    @Published var trips = 0
    @Published var totalPits = 0
    @Published var navTrips = 0

    // Навігація
    @Published var results: [MKMapItem] = []
    @Published var destination: MKMapItem?
    @Published var route: MKRoute?
    @Published var options: [RouteOption] = []
    @Published var questActive = false
    @Published var locationDenied = false
    @Published var navigating = false
    @Published var stepIndex = 0
    @Published var routeError: String?

    // Вулиці й шари
    @Published var streets: [Street] = []
    @Published var layer: RoadLayer = .roughness
    @Published var drawing = false
    @Published var draft: [CLLocationCoordinate2D] = []
    @Published var editing: Street?
    @Published var seedStreets: [Street] = []
    @Published var showSeed = true

    var allStreets: [Street] { streets }

    @Published var snapProgress: Double?
    private var seedRaw: [(name: String, rs: [Double], pts: [LatLon])] = []
    private var snapped: [String: [LatLon]] = [:]
    private var snapSig = ""
    private var snapTask: Task<Void, Never>?

    func rebuildSeed() {
        let d = UserDefaults.standard
        let v = d.double(forKey: "seedMPP3")
        let mpp = v > 0 ? v : 1.082
        let rot = d.double(forKey: "seedRot2")
        showSeed = d.object(forKey: "showSeed") == nil || d.bool(forKey: "showSeed")
        seedRaw = RoadSeed.raw(mpp: mpp, rot: rot)
        let sig = String(format: "%.3f_%.1f", mpp, rot)
        if sig != snapSig { snapTask?.cancel(); snapProgress = nil }
        snapSig = sig
        if d.string(forKey: "snapSig") == sig, let data = d.data(forKey: "snapData"),
           let s = try? JSONDecoder().decode([String: [LatLon]].self, from: data) {
            snapped = s
        } else {
            snapped = [:]
        }
        composeSeed()
    }

    private func composeSeed() {
        seedStreets = seedRaw.map { line in
            let pts = snapped[line.name] ?? line.pts
            let rs = pts.count == line.pts.count ? line.rs : resampleRoughness(line.rs, from: line.pts, to: pts)
            return Street(name: line.name, points: pts, roughness: rs,
                          surfaces: Array(repeating: .asphalt, count: pts.count - 1))
        }
    }

    func clearSnap() {
        snapTask?.cancel()
        snapProgress = nil
        snapped = [:]
        UserDefaults.standard.removeObject(forKey: "snapSig")
        composeSeed()
    }

    func cancelSnap() { snapTask?.cancel(); snapProgress = nil }

    /// Підганяє лінії під реальні дороги: маршрути Apple Maps між точками малюнка.
    @MainActor func startSnap() {
        guard snapProgress == nil else { return }
        snapProgress = 0
        let raw = seedRaw
        let sig = snapSig
        snapTask = Task {
            var out: [String: [LatLon]] = [:]
            let total = max(raw.reduce(0) { $0 + max(1, $1.pts.count / 2) }, 1)
            var done = 0
            for line in raw {
                var path: [LatLon] = []
                var i = 0
                while i < line.pts.count - 1 {
                    let j = min(i + 2, line.pts.count - 1)
                    let seg = await snapRoute(line.pts[i], line.pts[j])
                    path += path.isEmpty ? seg : Array(seg.dropFirst())
                    i = j
                    done += 1
                    snapProgress = Double(done) / Double(total)
                    try? await Task.sleep(nanoseconds: 1_300_000_000)   // ліміт запитів MapKit
                    if Task.isCancelled { return }
                }
                out[line.name] = path
            }
            guard sig == snapSig, !Task.isCancelled else { return }
            snapped = out
            let d = UserDefaults.standard
            if let data = try? JSONEncoder().encode(out) { d.set(data, forKey: "snapData") }
            d.set(sig, forKey: "snapSig")
            composeSeed()
            snapProgress = nil
        }
    }

    private func snapRoute(_ a: LatLon, _ b: LatLon) async -> [LatLon] {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a.coord))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.coord))
        req.transportType = .walking
        do {
            let resp = try await MKDirections(request: req).calculate()
            if let r = resp.routes.first {
                let direct = CLLocation(latitude: a.lat, longitude: a.lon)
                    .distance(from: CLLocation(latitude: b.lat, longitude: b.lon))
                // якщо маршрут робить великий об’їзд, лишаємо пряму ділянку з малюнка
                if r.distance < max(direct * 2.2, direct + 60) {
                    let pl = r.polyline
                    var c = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: pl.pointCount)
                    pl.getCoordinates(&c, range: NSRange(location: 0, length: pl.pointCount))
                    return c.map { LatLon($0) }
                }
            }
        } catch {
            if let e = error as? MKError, e.code == .loadingThrottled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
        return [a, b]
    }

    /// Тряска, приведена до еталонної швидкості 60 км/год (16,7 м/с): I = σ · v₀ / v, одиниця м/с².
    /// Та сама тряска на малій швидкості означає гіршу дорогу. Швидкість нижче 5 км/год не враховуємо.
    var index: Double { sigma * (16.7 / (testMode ? 16.7 : max(speed, 1.4))) }

    /// Межі якості для вашого авто: зелений 0…green, жовтий green…yellow, червоний yellow…∞
    var shakeLimits: (green: Double, yellow: Double) {
        let d = UserDefaults.standard
        let cls = CarClass(rawValue: d.string(forKey: "carClass") ?? "") ?? .sedan
        let s = d.double(forKey: "limitScale")
        let k = cls.shakeFactor * (s > 0 ? s : 1)
        return (0.7 * k, 1.5 * k)
    }

    /// Колір ділянки від 0 (зелений) до 1 (червоний), плавно між межами
    var roughness: Double {
        let l = shakeLimits, i = index
        if i <= l.green { return 0.3 * i / l.green }
        if i <= l.yellow { return 0.3 + 0.45 * (i - l.green) / (l.yellow - l.green) }
        return min(0.75 + 0.25 * (i - l.yellow) / l.yellow, 1)
    }

    var status: (String, Color) {
        let l = shakeLimits
        switch index {
        case ..<l.green: return ("добре", .green)
        case ..<l.yellow: return ("задовільно", .orange)
        default: return ("небезпечно", .red)
        }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.pausesLocationUpdatesAutomatically = false
        let d = UserDefaults.standard
        cells = Set(d.stringArray(forKey: "cells") ?? [])
        km = d.double(forKey: "km")
        trips = d.integer(forKey: "trips")
        totalPits = d.integer(forKey: "totalPits")
        navTrips = d.integer(forKey: "navTrips")
        shapes = cells.prefix(600).compactMap { tile($0) }
        if let data = d.data(forKey: "streets"),
           let s = try? JSONDecoder().decode([Street].self, from: data) {
            streets = s
        }
    }

    func bootstrap() {
        guard !booted else { return }
        booted = true
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        refreshThreshold()
    }

    // MARK: Запис

    func startRecording() {
        guard !running, motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 50.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let d = data else { return }
            self.process(d)
        }
        UIApplication.shared.isIdleTimerDisabled = true
        previewOnly = false
        previewing = false
        running = true
        trips += 1
        save()
    }

    /// Показує живі коливання, нічого не записуючи (ями, кілометри, соти не рахуються)
    func startPreview() {
        guard !running, motion.isDeviceMotionAvailable else { return }
        previewOnly = true
        previewing = true
        motion.deviceMotionUpdateInterval = 1.0 / 50.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let d = data else { return }
            self.process(d)
        }
    }

    func stopPreview() {
        guard previewOnly else { return }
        motion.stopDeviceMotionUpdates()
        previewOnly = false
        previewing = false
        liveChart = []
        liveA = 0
        livePeak = 0
    }

    func stopRecording() {
        motion.stopDeviceMotionUpdates()
        UIApplication.shared.isIdleTimerDisabled = false
        running = false
        buf = []
        sigma = 0
    }

    private func process(_ d: CMDeviceMotion) {
        // Вертикальна складова прискорення без g
        let g = d.gravity, u = d.userAcceleration
        let norm = sqrt(g.x * g.x + g.y * g.y + g.z * g.z)
        guard norm > 0 else { return }
        let a = (u.x * g.x + u.y * g.y + u.z * g.z) / norm * 9.81

        buf.append(a)
        if buf.count > window { buf.removeFirst() }
        tick += 1
        if tick % 25 == 0 { updateSigma() }

        // Оновлюємо екран 10 разів на секунду, не частіше
        liveTick += 1
        if liveTick % 5 == 0 {
            liveA = a
            livePeak = buf.suffix(250).map { abs($0) }.max() ?? 0
            liveChart.append(a)
            if liveChart.count > 100 { liveChart.removeFirst() }
        }
        if previewOnly { return }

        let canHit = testMode || speed >= 2
        if abs(a) > threshold, canHit, Date().timeIntervalSince(lastHit) > 1.5 {
            lastHit = Date()
            let v = max(speed, 1)
            // a_max = 2π²v²h/L²  =>  h = aL²/(2π²v²)
            let h = abs(a) * pitLength * pitLength / (2 * Double.pi * Double.pi * v * v) * 100
            potholes.append(Pothole(time: Date(), coord: location?.coordinate, a: abs(a), depthCm: h))
            totalPits += 1
            save()
        }
    }

    private func updateSigma() {
        guard !buf.isEmpty else { return }
        sigma = sqrt(buf.reduce(0) { $0 + $1 * $1 } / Double(buf.count))
        // Автокалібрування: запам’ятовуємо «звичайний» рівень шуму цього авто
        if speed > 5 && sigma < threshold / 2 {
            baselineSigma = baselineSigma * 0.98 + sigma * 0.02
        }
        refreshThreshold()
    }

    func refreshThreshold() {
        let d = UserDefaults.standard
        testMode = d.bool(forKey: "testMode")
        var t = 4.0
        if d.object(forKey: "autoSens") == nil || d.bool(forKey: "autoSens") {
            let cls = CarClass(rawValue: d.string(forKey: "carClass") ?? "") ?? .sedan
            t = min(max(cls.base + 2.5 * baselineSigma, 2.5), 10)
        } else {
            let m = d.double(forKey: "manualTh")
            t = m > 0 ? m : 4
        }
        if abs(t - threshold) > 0.01 { threshold = t }
    }

    // MARK: Геолокація і соти

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 50 else { return }
        location = l
        speed = max(l.speed, 0)
        if running {
            if let p = lastLoc {
                let dd = l.distance(from: p)
                if dd > 3 && dd < 300 { km += dd / 1000 }
            }
            registerCell(l.coordinate)
        }
        lastLoc = l
        updateNavProgress(l)
    }

    private func cellID(_ c: CLLocationCoordinate2D) -> String {
        let i = Int(floor(c.latitude / step))
        let j = Int(floor(c.longitude * cos(c.latitude * Double.pi / 180) / step))
        return "\(i)_\(j)"
    }

    private func registerCell(_ c: CLLocationCoordinate2D) {
        let id = cellID(c)
        guard !cells.contains(id) else { return }
        cells.insert(id)
        if let t = tile(id) {
            shapes.append(t)
            if shapes.count > 600 { shapes.removeFirst() }
        }
        save()
    }

    private func tile(_ id: String) -> Tile? {
        let p = id.split(separator: "_")
        guard p.count == 2, let i = Double(p[0]), let j = Double(p[1]) else { return nil }
        let lat0 = i * step, lat1 = lat0 + step
        let k = cos((lat0 + step / 2) * Double.pi / 180)
        let lon0 = j * step / k, lon1 = lon0 + step / k
        return Tile(id: id, coords: [
            CLLocationCoordinate2D(latitude: lat0, longitude: lon0),
            CLLocationCoordinate2D(latitude: lat0, longitude: lon1),
            CLLocationCoordinate2D(latitude: lat1, longitude: lon1),
            CLLocationCoordinate2D(latitude: lat1, longitude: lon0)])
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(Array(cells), forKey: "cells")
        d.set(km, forKey: "km")
        d.set(trips, forKey: "trips")
        d.set(totalPits, forKey: "totalPits")
        d.set(navTrips, forKey: "navTrips")
    }

    func resetProgress() {
        cells = []; shapes = []; km = 0; trips = 0; totalPits = 0; navTrips = 0; potholes = []
        save()
    }

    // MARK: Маршрут

    func search(_ text: String) async {
        guard !text.isEmpty else { return }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        if let c = location?.coordinate {
            req.region = MKCoordinateRegion(center: c, latitudinalMeters: 40000, longitudinalMeters: 40000)
        }
        let resp = try? await MKLocalSearch(request: req).start()
        results = Array((resp?.mapItems ?? []).prefix(5))
    }

    func buildRoute(to item: MKMapItem) async {
        destination = item
        results = []
        let req = MKDirections.Request()
        req.source = MKMapItem.forCurrentLocation()
        req.destination = item
        req.transportType = .automobile
        req.requestsAlternateRoutes = true
        do {
            let resp = try await MKDirections(request: req).calculate()
            makeOptions(resp.routes)
            stepIndex = 0
            routeError = nil
        } catch {
            route = nil
            options = []
            routeError = "Не вдалося побудувати маршрут. Перевірте інтернет."
        }
    }

    /// Оцінка маршруту за відомими даними: 0 рівно, 1 погано. Невідомі ділянки рахуємо як 0,35.
    private func score(_ r: MKRoute) -> (Double, Double) {
        let segs = allStreets.flatMap { st in
            (0..<max(st.points.count - 1, 0)).map { i in
                (MKMapPoint(st.points[i].coord), MKMapPoint(st.points[i + 1].coord),
                 i < st.roughness.count ? st.roughness[i] : st.roughness.last ?? 0.35)
            }
        }
        let p = r.polyline.points(), n = r.polyline.pointCount
        var sum = 0.0, total = 0.0, known = 0.0
        for k in 0..<max(n - 1, 0) {
            let len = p[k].distance(to: p[k + 1])
            let mid = MKMapPoint(x: (p[k].x + p[k + 1].x) / 2, y: (p[k].y + p[k + 1].y) / 2)
            var best = 30.0
            var value: Double?
            for (a, b, v) in segs {
                let dx = b.x - a.x, dy = b.y - a.y
                let t = max(0, min(1, ((mid.x - a.x) * dx + (mid.y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9)))
                let d = mid.distance(to: MKMapPoint(x: a.x + t * dx, y: a.y + t * dy))
                if d < best { best = d; value = v }
            }
            sum += (value ?? 0.35) * len
            total += len
            if value != nil { known += len }
        }
        return total > 0 ? (sum / total, known / total) : (0.35, 0)
    }

    private func makeOptions(_ routes: [MKRoute]) {
        let scored = routes.map { ($0, score($0)) }
        guard let fast = scored.min(by: { $0.0.expectedTravelTime < $1.0.expectedTravelTime }),
              let smooth = scored.min(by: { $0.1.0 < $1.1.0 }) else { options = []; route = nil; return }
        options = [RouteOption(title: "Швидкий", route: fast.0, known: fast.1.1)]
        if smooth.0 !== fast.0 {
            options.append(RouteOption(title: "Рівніший", route: smooth.0, known: smooth.1.1))
        }
        route = fast.0
    }

    func toggleQuest() {
        questActive.toggle()
        if questActive { startRecording() } else if !navigating { stopRecording() }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        locationDenied = m.authorizationStatus == .denied || m.authorizationStatus == .restricted
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            m.startUpdatingLocation()
        }
    }

    func startNavigation() {
        navigating = true
        stepIndex = 0
        navTrips += 1
        if !running { startRecording() }
        save()
    }

    func cancelRoute() {
        if navigating && !questActive { stopRecording() }
        navigating = false
        options = []
        route = nil
        destination = nil
        results = []
    }

    private func updateNavProgress(_ l: CLLocation) {
        guard navigating, let r = route else { return }
        let steps = r.steps
        while stepIndex < steps.count - 1,
              let end = steps[stepIndex].polyline.lastCoordinate,
              l.distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude)) < 40 {
            stepIndex += 1
        }
        if let dest = destination?.placemark.location, l.distance(from: dest) < 40 {
            cancelRoute()
        }
    }

    var nextText: String {
        guard let r = route, !r.steps.isEmpty else { return "" }
        let s = r.steps[min(stepIndex + 1, r.steps.count - 1)]
        return s.instructions.isEmpty ? "Прямуйте далі" : s.instructions
    }

    var nextDist: Double {
        guard let r = route, stepIndex < r.steps.count,
              let end = r.steps[stepIndex].polyline.lastCoordinate,
              let l = location else { return 0 }
        return l.distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
    }

    // MARK: Вулиці

    private func saveStreets() {
        if let data = try? JSONEncoder().encode(streets) {
            UserDefaults.standard.set(data, forKey: "streets")
        }
    }

    func finishDraft() {
        guard draft.count >= 2 else { draft = []; drawing = false; return }
        let pts = draft.map { LatLon($0) }
        let street = Street(name: "Нова вулиця", points: pts,
                         roughness: Array(repeating: 0.5, count: pts.count),
                         surfaces: Array(repeating: .asphalt, count: pts.count - 1))
        commit(street)
        layer = .roughness
        editing = street
        draft = []
        drawing = false
    }

    func commit(_ s: Street) {
        if let i = streets.firstIndex(where: { $0.id == s.id }) { streets[i] = s } else { streets.append(s) }
        saveStreets()
    }

    func deleteStreet(_ s: Street) {
        streets.removeAll { $0.id == s.id }
        saveStreets()
    }

    func addDemo() {
        let b = location?.coordinate ?? CLLocationCoordinate2D(latitude: 50.0, longitude: 36.23)
        let pts = (0..<8).map { i in
            LatLon(CLLocationCoordinate2D(latitude: b.latitude + 0.0004 * Double(i),
                                          longitude: b.longitude + 0.0003 * Double(i)))
        }
        streets.append(Street(name: "Приклад вулиці", points: pts,
                              roughness: [0.05, 0.15, 0.35, 0.6, 0.9, 0.7, 0.4, 0.2],
                              surfaces: [.asphalt, .asphalt, .concrete, .paved, .gravel, .dirt, .asphalt]))
        saveStreets()
    }

    // MARK: Квести

    var questGroups: [(String, [Quest])] {
        [
            ("Відкрий соти", [
                Quest(id: "c1", icon: "hexagon.fill", title: "Відкрий 20 сот", current: Double(cells.count), target: 20),
                Quest(id: "c2", icon: "hexagon.fill", title: "Відкрий 60 сот", current: Double(cells.count), target: 60),
                Quest(id: "c3", icon: "hexagon.fill", title: "Відкрий 150 сот", current: Double(cells.count), target: 150)]),
            ("Проїзд", [
                Quest(id: "k1", icon: "road.lanes", title: "Проїдь 10 км", current: km, target: 10),
                Quest(id: "k2", icon: "road.lanes", title: "Проїдь 50 км", current: km, target: 50),
                Quest(id: "k3", icon: "road.lanes", title: "Проїдь 200 км", current: km, target: 200)]),
            ("Ями", [
                Quest(id: "p1", icon: "exclamationmark.triangle.fill", title: "Знайди 5 ям", current: Double(totalPits), target: 5),
                Quest(id: "p2", icon: "exclamationmark.triangle.fill", title: "Знайди 25 ям", current: Double(totalPits), target: 25),
                Quest(id: "p3", icon: "exclamationmark.triangle.fill", title: "Знайди 100 ям", current: Double(totalPits), target: 100)]),
            ("Поїздки", [
                Quest(id: "t1", icon: "car.fill", title: "Зроби 3 поїздки", current: Double(trips), target: 3),
                Quest(id: "t2", icon: "car.fill", title: "Зроби 10 поїздок", current: Double(trips), target: 10),
                Quest(id: "n1", icon: "location.fill", title: "Проїдь маршрутом за навігатором", current: Double(navTrips), target: 1),
                Quest(id: "n2", icon: "location.fill", title: "5 поїздок за навігатором", current: Double(navTrips), target: 5)])
        ]
    }

    var xp: Int { questGroups.flatMap { $0.1 }.filter { $0.done }.count * 100 }
}

// MARK: - Допоміжні

func fmtTime(_ s: TimeInterval) -> String {
    let m = Int(s / 60)
    return m >= 60 ? "\(m / 60) г \(m % 60) хв" : "\(m) хв"
}

func fmtDist(_ d: Double) -> String {
    d >= 1000 ? String(format: "%.1f км", d / 1000) : "\(Int(d)) м"
}

// MARK: - Вкладка 1: Карта

struct MapScreen: View {
    @EnvironmentObject var m: AppModel
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var query = ""
    @State private var showSearch = false
    @FocusState private var searchFocused: Bool
    @AppStorage("seedMPP3") private var seedMPP = 1.082
    @AppStorage("seedRot2") private var seedRot = 0.0
    @AppStorage("testMode") private var testMode = false

    var body: some View {
        ZStack {
            MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                ForEach(m.allStreets) { s in
                    if m.layer == .roughness {
                        ForEach(gradientSegments(s)) { seg in
                            MapPolyline(coordinates: seg.coords)
                                .stroke(seg.color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        }
                    } else if m.layer == .surface {
                        ForEach(0..<s.surfaces.count, id: \.self) { i in
                            MapPolyline(coordinates: [s.points[i].coord, s.points[i + 1].coord])
                                .stroke(s.surfaces[i].group.color,
                                        style: StrokeStyle(lineWidth: 4,
                                                           lineCap: s.surfaces[i].dashed ? .butt : .round,
                                                           dash: s.surfaces[i].dashed ? [10, 8] : []))
                        }
                    }
                }
                if m.draft.count >= 2 {
                    MapPolyline(coordinates: m.draft)
                        .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [6, 6]))
                }
                ForEach(Array(m.draft.enumerated()), id: \.offset) { item in
                    Annotation("", coordinate: item.element) {
                        Circle().fill(.white).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(.blue, lineWidth: 3))
                    }
                }
                if !m.navigating {
                    ForEach(m.options.filter { $0.route !== m.route }) { o in
                        MapPolyline(o.route.polyline).stroke(.gray, lineWidth: 5)
                    }
                }
                if let r = m.route {
                    MapPolyline(r.polyline).stroke(.blue, lineWidth: 7)
                }
                if let d = m.destination {
                    Marker(d.name ?? "Пункт призначення", coordinate: d.placemark.coordinate)
                }
                ForEach(m.potholes.filter { $0.coord != nil }) { p in
                    Marker("Яма", systemImage: "exclamationmark.triangle.fill", coordinate: p.coord!)
                        .tint(p.a > 8 ? .red : .orange)
                }
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
            .mapStyle(.standard(emphasis: m.layer == .off ? .automatic : .muted))
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.6)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                    .onEnded { value in
                        guard !m.navigating, !m.drawing,
                              case .second(true, let drag?) = value,
                              hypot(drag.translation.width, drag.translation.height) < 15,
                              let c = proxy.convert(drag.startLocation, from: .local) else { return }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
                        item.name = "Обрана точка"
                        showSearch = false
                        Task { await m.buildRoute(to: item) }
                    }
            )
            .onTapGesture { p in
                if m.drawing, let c = proxy.convert(p, from: .local) { m.draft.append(c) }
            }
            }

            VStack(spacing: 10) {
                if m.navigating {
                    navBanner
                } else if m.drawing {
                    drawBanner
                } else {
                    topButtons
                }
                if m.locationDenied {
                    Text("Увімкніть доступ: Параметри → застосунок → Геопозиція")
                        .font(.caption).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
                Spacer()
                bottomCard
            }
            .padding()
        }
        .sheet(item: $m.editing) { s in
            StreetEditor(street: s).environmentObject(m)
        }
    }

    private var topButtons: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showSearch {
                HStack(alignment: .top, spacing: 8) {
                    searchBlock
                    Button {
                        showSearch = false
                        query = ""
                        m.results = []
                        m.routeError = nil
                    } label: { roundIcon("xmark") }
                }
            } else {
                Button {
                    showSearch = true
                    searchFocused = true
                } label: { roundIcon("magnifyingglass") }
                layerMenu
                if let e = m.routeError {
                    Text(e).font(.caption).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title3)
            .frame(width: 48, height: 48)
            .background(.regularMaterial, in: Circle())
    }

    private var layerMenu: some View {
            Menu {
                Picker("Шар", selection: $m.layer) {
                    ForEach(RoadLayer.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                Button {
                    m.draft = []
                    m.drawing = true
                } label: { Label("Намалювати вулицю", systemImage: "pencil.line") }
                Button {
                    m.addDemo()
                    if let s = m.streets.last {
                        camera = .camera(MapCamera(centerCoordinate: s.points[3].coord, distance: 1500))
                    }
                } label: { Label("Додати приклад", systemImage: "wand.and.stars") }
                if !m.streets.isEmpty {
                    Divider()
                    ForEach(m.streets) { s in
                        Button(s.name) { m.editing = s }
                    }
                }
            } label: {
                roundIcon("square.3.layers.3d")
            }
    }

    private var drawBanner: some View {
        VStack(spacing: 8) {
            Text("Торкайтеся карти вздовж вулиці. Точок: \(m.draft.count)").font(.subheadline)
            HStack {
                Button("Скасувати", role: .cancel) { m.draft = []; m.drawing = false }
                    .buttonStyle(.bordered)
                Button("Крок назад") { _ = m.draft.popLast() }
                    .buttonStyle(.bordered)
                Button("Готово") { m.finishDraft() }
                    .buttonStyle(.borderedProminent)
                    .disabled(m.draft.count < 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var searchBlock: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Куди їдемо?", text: $query)
                    .focused($searchFocused)
                    .onAppear { searchFocused = true }
                    .submitLabel(.search)
                    .onSubmit { Task { await m.search(query) } }
                Button("Знайти") { Task { await m.search(query) } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))

            if !m.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(m.results, id: \.self) { item in
                        Button {
                            Task {
                                await m.buildRoute(to: item)
                                if let r = m.route { camera = .rect(r.polyline.boundingMapRect) }
                                query = ""
                                showSearch = false
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "Місце").font(.headline)
                                Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            if let e = m.routeError {
                Text(e).font(.caption).padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var navBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.turn.up.right").font(.title)
            VStack(alignment: .leading) {
                Text(m.nextText).font(.headline)
                Text("через " + fmtDist(m.nextDist)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private var bottomCard: some View {
        if let r = m.route, !m.navigating {
            VStack(alignment: .leading, spacing: 10) {
                Text(m.destination?.name ?? "Маршрут").font(.headline)
                ForEach(m.options) { o in
                    Button {
                        m.route = o.route
                    } label: {
                        HStack {
                            Image(systemName: o.route === r ? "largecircle.fill.circle" : "circle")
                            VStack(alignment: .leading) {
                                Text(o.title).bold()
                                Text("\(fmtTime(o.route.expectedTravelTime)) · \(fmtDist(o.route.distance)) · дані про \(Int(o.known * 100))% шляху")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
                if m.options.count == 1 {
                    Text("Рівнішого варіанта серед знайдених немає").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Скасувати", role: .cancel) { m.cancelRoute() }.buttonStyle(.bordered)
                    Button("Поїхали") {
                        m.startNavigation()
                        camera = .userLocation(followsHeading: true, fallback: .automatic)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        } else {
            HStack(spacing: 18) {
                VStack(alignment: .leading) {
                    Text("\(Int(m.speed * 3.6))").font(.title.bold())
                    Text("км/год").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(m.running ? m.status.0 : "запис вимкнено").font(.headline).foregroundStyle(m.running ? m.status.1 : .secondary)
                    Text("якість дороги").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if m.navigating {
                    Button("Завершити") { m.cancelRoute(); camera = .userLocation(fallback: .automatic) }
                        .buttonStyle(.borderedProminent).tint(.red)
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

// MARK: - Редактор вулиці

struct StreetEditor: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var s: Street

    init(street: Street) { _s = State(initialValue: street) }

    private var exists: Bool { m.streets.contains { $0.id == s.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Назва") {
                    TextField("Назва вулиці", text: $s.name)
                }
                Section("Рівень нерівностей у точках") {
                    ForEach(s.points.indices, id: \.self) { i in
                        VStack(alignment: .leading) {
                            HStack {
                                Text("Точка \(i + 1)")
                                Spacer()
                                Text(roughnessLabel(s.roughness[i])).foregroundStyle(roughnessColor(s.roughness[i]))
                            }
                            Slider(value: $s.roughness[i], in: 0...1)
                        }
                    }
                }
                Section("Тип покриття ділянок") {
                    Menu("Один тип для всіх ділянок") {
                        ForEach(SurfaceType.allCases) { t in
                            Button(t.rawValue) { s.surfaces = Array(repeating: t, count: s.surfaces.count) }
                        }
                    }
                    ForEach(s.surfaces.indices, id: \.self) { i in
                        Picker("Ділянка \(i + 1)–\(i + 2)", selection: $s.surfaces[i]) {
                            ForEach(SurfaceGroup.allCases) { g in
                                Section(g.rawValue) {
                                    ForEach(SurfaceType.allCases.filter { $0.group == g }) { t in
                                        Text(t.rawValue).tag(t)
                                    }
                                }
                            }
                        }
                    }
                }
                if exists {
                    Section {
                        Button("Видалити вулицю", role: .destructive) {
                            m.deleteStreet(s)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Вулиця")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Скасувати") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Зберегти") {
                        m.commit(s)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Вкладка 2: Квести

struct QuestsScreen: View {
    @EnvironmentObject var m: AppModel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Рівень \(m.xp / 300 + 1)").font(.title2.bold())
                        ProgressView(value: Double(m.xp % 300) / 300)
                        Text("\(m.xp) XP · соти: \(m.cells.count) · км: \(Int(m.km)) · ями: \(m.totalPits)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button(m.questActive ? "Завершити квест" : "Почати квест (увімкнути запис)") {
                    m.toggleQuest()
                }
                NavigationLink {
                    Map(initialPosition: .userLocation(fallback: .automatic)) {
                        UserAnnotation()
                        ForEach(m.shapes) { t in
                            MapPolygon(coordinates: t.coords).foregroundStyle(Color.yellow.opacity(0.35))
                        }
                    }
                    .navigationTitle("Мої соти: \(m.cells.count)")
                } label: {
                    Label("Мої соти на карті", systemImage: "square.grid.3x3.fill")
                }
                ForEach(m.questGroups, id: \.0) { group in
                    Section(group.0) {
                        ForEach(group.1) { q in
                            HStack(spacing: 12) {
                                Image(systemName: q.done ? "checkmark.seal.fill" : q.icon)
                                    .foregroundStyle(q.done ? .green : .orange)
                                    .frame(width: 30)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(q.title).font(.headline)
                                    ProgressView(value: q.progress)
                                    Text("\(Int(min(q.current, q.target))) / \(Int(q.target)) · +100 XP")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Квести")
        }
    }
}

// MARK: - Вкладка 3: Налаштування

struct SettingsScreen: View {
    @EnvironmentObject var m: AppModel
    @AppStorage("carMake") private var carMake = "Toyota"
    @AppStorage("carModel") private var carModel = ""
    @AppStorage("carClass") private var carClass = CarClass.sedan.rawValue
    @AppStorage("autoSens") private var autoSens = true
    @AppStorage("manualTh") private var manualTh = 4.0
    @AppStorage("testMode") private var testMode = false
    @State private var preview = false
    @AppStorage("seedMPP3") private var seedMPP = 1.082
    @AppStorage("showSeed") private var showSeed = true
    @AppStorage("limitScale") private var limitScale = 1.0
    @State private var note = ""

    private let makes = ["Toyota", "Volkswagen", "Škoda", "Renault", "Hyundai", "Kia", "BMW",
                         "Mercedes-Benz", "Audi", "Nissan", "Ford", "Honda", "Mazda", "ЗАЗ / Daewoo", "Інша"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Автомобіль") {
                    Picker("Марка", selection: $carMake) {
                        ForEach(makes, id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Модель, напр. Corolla", text: $carModel)
                    Picker("Клас авто", selection: $carClass) {
                        ForEach(CarClass.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Button("Підібрати чутливість за моделлю") {
                        if let c = CarClass.guess(model: carModel) {
                            carClass = c.rawValue
                            note = "Модель розпізнано: \(c.rawValue). Базовий поріг \(String(format: "%.1f", c.base)) м/с²."
                        } else {
                            note = "Модель не знайдено в базі. Оберіть клас вручну."
                        }
                        m.refreshThreshold()
                    }
                    if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }

                Section("Живі коливання: підбір чутливості") {
                    Toggle("Показувати коливання", isOn: $preview)
                    if m.previewing || m.running {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(String(format: "%.1f", m.liveA)).font(.title2.bold())
                                Text("зараз, м/с²").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .leading) {
                                Text(String(format: "%.1f", m.livePeak)).font(.title2.bold())
                                Text("пік за 5 с").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .leading) {
                                Text(String(format: "%.2f", m.index)).font(.title2.bold())
                                Text("I, м/с² на 60 км/год").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Chart {
                            ForEach(Array(m.liveChart.enumerated()), id: \.offset) { item in
                                LineMark(x: .value("t", item.offset), y: .value("a", item.element))
                            }
                            RuleMark(y: .value("поріг", m.threshold)).foregroundStyle(.orange)
                            RuleMark(y: .value("поріг", -m.threshold)).foregroundStyle(.orange)
                        }
                        .chartYScale(domain: -12...12)
                        .chartXAxis(.hidden)
                        .frame(height: 140)
                        Text("Оранжеві лінії це поріг ями (\(String(format: "%.1f", m.threshold)) м/с²). Якщо відома яма не перетинає лінію, зменште поріг. Якщо лінію перетинає рівна дорога, збільште.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Як підібрати: їдьте знайомою рівною дорогою приблизно 60 км/год і дивіться на I. Він має бути в зеленій зоні (до \(String(format: "%.2f", m.shakeLimits.green))). На знайомій поганій дорозі I має виходити в червону зону (від \(String(format: "%.2f", m.shakeLimits.yellow))). Без поїздки увімкніть «Тестовий режим» і потрясіть телефон: тоді I рахується так, ніби швидкість 60 км/год.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Чутливість") {
                    Toggle("Автопідбір", isOn: $autoSens)
                    if !autoSens {
                        VStack(alignment: .leading) {
                            Text("Поріг ями: \(String(format: "%.1f", manualTh)) м/с²")
                            Slider(value: $manualTh, in: 2...12, step: 0.5)
                        }
                    }
                    Text("Поточний поріг: \(String(format: "%.1f", m.threshold)) м/с²")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Межі якості: тряска, м/с² на 60 км/год") {
                    let lim = m.shakeLimits
                    HStack { Circle().fill(.green).frame(width: 12, height: 12)
                        Text("Зелений: від 0 до \(String(format: "%.2f", lim.green))") }
                    HStack { Circle().fill(.yellow).frame(width: 12, height: 12)
                        Text("Жовтий: від \(String(format: "%.2f", lim.green)) до \(String(format: "%.2f", lim.yellow))") }
                    HStack { Circle().fill(.red).frame(width: 12, height: 12)
                        Text("Червоний: від \(String(format: "%.2f", lim.yellow)) до ∞") }
                    VStack(alignment: .leading) {
                        Text("Підстроювання меж: ×\(String(format: "%.2f", limitScale))")
                        Slider(value: $limitScale, in: 0.5...1.5, step: 0.05)
                    }
                    Text("Межі залежать від класу авто (жорсткості підвіски). Підстройте їх за реальними поїздками.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("Запис") {
                    Text("Запис вмикається лише під час навігації: побудуйте маршрут і натисніть «Поїхали».")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("Тестовий режим (без перевірки швидкості)", isOn: $testMode)
                }

                Section {
                    Button("Скинути прогрес", role: .destructive) { m.resetProgress() }
                }
            }
            .navigationTitle("Налаштування")
            .onChange(of: preview) { _, on in
                if on { m.startPreview() } else { m.stopPreview() }
            }
            .onDisappear {
                preview = false
                m.stopPreview()
            }
            .onChange(of: carClass) { _, _ in m.refreshThreshold() }
            .onChange(of: autoSens) { _, _ in m.refreshThreshold() }
            .onChange(of: manualTh) { _, _ in m.refreshThreshold() }
            .onChange(of: testMode) { _, _ in m.refreshThreshold() }
        }
    }
}

// MARK: - Корінь і точка входу

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        TabView {
            MapScreen().tabItem { Label("Карта", systemImage: "map") }
            QuestsScreen().tabItem { Label("Квести", systemImage: "trophy") }
            SettingsScreen().tabItem { Label("Налаштування", systemImage: "slider.horizontal.3") }
        }
        .environmentObject(model)
        .tint(Color(red: 0.24, green: 0.20, blue: 0.55))
        .onAppear { model.bootstrap() }
    }
}

@main
struct RoadSensorApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

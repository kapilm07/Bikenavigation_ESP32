import SwiftUI
import UIKit
import MapKit
import CoreLocation
import CoreBluetooth
import Combine
import ActivityKit
struct OSM: Decodable {
    struct Point: Decodable { let lat: Double; let lon: Double }
    struct Way: Decodable { let geometry: [Point]?; let tags: [String: String]? }
    let elements: [Way]
}
struct Road { let pts: [MKMapPoint]; let major: Bool; let name: String? }

@MainActor
final class Nav: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate,
                 @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate,
                 @preconcurrency MKLocalSearchCompleterDelegate {
    @Published var suggestions: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()
    @Published var profile = UserDefaults.standard.integer(forKey:"displayProfile") {
        didSet { UserDefaults.standard.set(profile,forKey:"displayProfile") }
    }
    @Published var vivid = !UserDefaults.standard.bool(forKey:"softPalette") {
        didSet { UserDefaults.standard.set(!vivid,forKey:"softPalette") }
    }
    private var report: Forecast?
    private var chartRequested = false
    private var chartShowing = false
    func testColours() {
        guard !active else { return }
        queuedCard = nil
        chartRequested = true
        chartShowing = true
    }
    private func colourChart() {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        f.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size:CGSize(width:320,height:240),format:f).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(x:0,y:0,width:320,height:240))
            func label(_ s:String,_ x:Int,_ y:Int,_ size:CGFloat) {
                (s as NSString).draw(at:CGPoint(x:CGFloat(x),y:CGFloat(y)),withAttributes:[.font:UIFont.boldSystemFont(ofSize:size),.foregroundColor:UIColor.white])
            }
            label("ZARAA  /  COLOUR CHECK",12,8,18)
            label("01   iPhone JPEG",12,38,13)
            label("02   TFT native",12,122,13)
            let colours:[UIColor] = [.red,.green,.blue,.yellow,.cyan,.white]
            for i in 0..<6 {
                colours[i].setFill()
                for y in [58,144] {
                    UIBezierPath(roundedRect:CGRect(x:CGFloat(12+i*50),y:CGFloat(y),width:46,height:44),cornerRadius:5).fill()
                }
                label(["R","G","B","Y","C","W"][i],29+i*50,194,15)
            }
            label("Compare both rows on the display",12,218,12)
        }
        preview = image
        send(image,chart:true)
    }
    private func drawWeather(at x:CGFloat, y:CGFloat) {
        guard weatherOn else { return }
        let r = CGRect(x:x,y:y,width:72,height:28)
        UIColor(red:0.025,green:0.075,blue:0.14,alpha:1).setFill()
        UIBezierPath(roundedRect:r,cornerRadius:9).fill()
        let c = report?.current.weather_code ?? -1
        var symbol = "cloud"
        if c == 0 { symbol = nightMode ? "moon.fill" : "sun.max.fill" }
        else if c >= 95 { symbol = "cloud.bolt.fill" }
        else if (71...77).contains(c) || (85...86).contains(c) { symbol = "cloud.snow.fill" }
        else if c >= 51 { symbol = "cloud.rain.fill" }
        else if c >= 45 { symbol = "cloud.fog.fill" }
        else if c > 0 { symbol = "cloud.fill" }
        let tint: UIColor = c == 0 ? .yellow : .cyan
        UIImage(systemName:symbol)?.withTintColor(tint,renderingMode:.alwaysOriginal).draw(in:CGRect(x:x+6,y:y+5,width:18,height:18))
        let t = report.map { "\(Int($0.current.temperature_2m.rounded()))°" } ?? "—"
        (t as NSString).draw(at:CGPoint(x:x+28,y:y+4),withAttributes:[.font:UIFont.boldSystemFont(ofSize:16),.foregroundColor:UIColor.white])
    }
    private var lastFix: CLLocation?
    private var shown = 0.0
    private var offCount = 0
    @Published var zoom = 0 { didSet { lastFrame = .distantPast } }
    private var pace = 0.25   // seconds per metre
    @Published var status = "Ready"
    @Published var linked = false
    @Published var acknowledged = false
    @Published var preview: UIImage?

    private let serviceID = CBUUID(string: "7b1e0001-5c2a-4f6b-9a1d-2f3c4b5a6d7e")
    private let charID = CBUUID(string: "7b1e0002-5c2a-4f6b-9a1d-2f3c4b5a6d7e")
    private let location = CLLocationManager()
    private var central: CBCentralManager!
    private var device: CBPeripheral?
    private var writer: CBCharacteristic?
    private var pending: [Data] = []

    @Published var destination: MKMapItem?
    private var steps: [MKRoute.Step] = []
    private var index = 0
    private var routing = false
    private var lastRoute = Date.distantPast
    private var roads: [Road] = []
    private var roadCenter: CLLocation?
    private var lastFetch = Date.distantPast
    private var heading: Double?

    @Published var garage = Garage.load("garage",as:Garage.self) ?? Garage()
    @Published var ride: Ride?
    @Published var options = [MKRoute]()
    @Published var choice = 0
    @Published var city = "Locating…"
    @Published var weather = ""
    @Published var gps = "Waiting for GPS"
    @Published var errorText = ""
    @Published var linkText = "Scanning"
    @Published var frameBytes = 0
    @Published var cue = Trip.ContentState(arrow:"location.fill",distance:"—",instruction:"Waiting for GPS",footer:"")
    @Published var speedNow = 0
    @Published var progress = 0.0
    @Published var mode = UserDefaults.standard.integer(forKey:"layout") { didSet { UserDefaults.standard.set(mode,forKey:"layout") } }
    @Published var theme = UserDefaults.standard.integer(forKey:"theme") { didSet { UserDefaults.standard.set(theme,forKey:"theme") } }
    @Published var autoZoom = !UserDefaults.standard.bool(forKey:"fixed") { didSet { UserDefaults.standard.set(!autoZoom,forKey:"fixed") } }
    @Published var weatherOn = UserDefaults.standard.bool(forKey:"weather") {
        didSet {
            UserDefaults.standard.set(weatherOn,forKey:"weather")
            report = nil
            weather = ""
            lastWeather = .distantPast
            if weatherOn, let l = location.location { updatePlace(l) }
            if !active && linked { card(idleTitle) }
        }
    }
    var active: Bool { ride != nil }
    var routeChoice: MKRoute? { options.indices.contains(choice) ? options[choice] : nil }
    private var activity: Activity<Trip>?
    private var lastLive = Date.distantPast, lastSave = Date.distantPast, lastWeather = Date.distantPast
    private var cityFix: CLLocation?
    private var requestID = UUID()
    private var lastFrame = Date.distantPast
    private var lastGPS = Date.distantPast
    private var wantsBLE = true
    private var idleTitle = "Ready to ride"
    private var queuedCard: String?
    private var stale = false
    override init() {
        super.init()
        if let draft = Garage.load("draft",as:Ride.self), !garage.rides.contains(where:{$0.id == draft.id}) {
            garage.rides.insert(draft,at:0)
            save()
        }
        for old in Activity<Trip>.activities { Task { await old.end(nil,dismissalPolicy:.immediate) } }
        location.delegate = self
        location.activityType = .automotiveNavigation
        location.requestWhenInUseAuthorization()
        central = CBCentralManager(delegate:self,queue:nil)
        completer.delegate = self
        Timer.scheduledTimer(withTimeInterval:0.32,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    func save() {
        do {
            try Garage.save(garage,key:"garage")
            if !active { try? FileManager.default.removeItem(at:Garage.root.appending(path:"draft")) }
        } catch { errorText = "Could not save ride data. Check iPhone storage." }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways,.authorizedWhenInUse:
            if !active { manager.requestLocation() }
        case .denied,.restricted: city = "Location disabled"; gps = "Allow location in Settings"
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager,didFailWithError error: Error) {
        gps = "GPS unavailable"
        if !active { city = "Location unavailable"; if destination != nil { status = "GPS unavailable" } }
    }
    func refresh() { if !active { location.requestLocation() } }
    private func updatePlace(_ l: CLLocation) {
        if cityFix == nil || cityFix!.distance(from:l) > 3000 {
            cityFix = l
            city = String(format:"%.3f, %.3f",l.coordinate.latitude,l.coordinate.longitude)
            Task {
                if let place = try? await CLGeocoder().reverseGeocodeLocation(l).first {
                    city = place.locality ?? place.subLocality ?? place.name ?? city
                }
            }
        }
        guard weatherOn, Date().timeIntervalSince(lastWeather) > 900 else { return }
        lastWeather = Date()
        weather = "Updating…"
        let a = (l.coordinate.latitude*10).rounded()/10
        let b = (l.coordinate.longitude*10).rounded()/10
        Task {
            do {
                let url = URL(string:"https://api.open-meteo.com/v1/forecast?latitude=\(a)&longitude=\(b)&current=temperature_2m,weather_code")!
                let (d,_) = try await URLSession.shared.data(from:url)
                if weatherOn {
                    let fresh = try JSONDecoder().decode(Forecast.self,from:d)
                    report = fresh
                    weather = fresh.title
                    if !active && linked && !chartShowing { card(idleTitle) }
                }
            } catch { report = nil; weather = "Weather unavailable"; lastWeather = Date().addingTimeInterval(-840) }
        }
    }
    func suggest(_ text: String) {
        if let here = location.location {
            completer.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 50000, longitudinalMeters: 50000)
        }
        if text.isEmpty { suggestions = [] } else { completer.queryFragment = text }
    }
    func completerDidUpdateResults(_ c: MKLocalSearchCompleter) { suggestions = Array(c.results.prefix(6)) }

    func find(_ completion: MKLocalSearchCompletion) async -> MKMapItem? {
        try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start().mapItems.first
    }
    // "11.6643, 78.1460"
    func coordinate(_ text: String) -> MKMapItem? {
        let n = text.split { ", ".contains($0) }.compactMap { Double($0) }
        guard n.count == 2, abs(n[0]) <= 90, abs(n[1]) <= 180 else { return nil }
        let item = MKMapItem(location: CLLocation(latitude: n[0], longitude: n[1]), address: nil)
        item.name = "\(n[0]), \(n[1])"
        return item
    }
    func zoomBy(_ d: Int) { zoom = max(-2, min(2, zoom + d)) }
    func clearPlan() {
        guard !active else { return }
        requestID = UUID()
        routing = false
        destination = nil
        options = []
        choice = 0
        status = "Ready"
    }
    func plan(_ item: MKMapItem) {
        guard !active else { return }
        guard [.authorizedAlways,.authorizedWhenInUse].contains(location.authorizationStatus) else {
            errorText = "Allow location in iPhone Settings to plan routes."
            return
        }
        clearPlan()
        destination = item
        status = "Finding routes…"
        if let fix = location.location, abs(fix.timestamp.timeIntervalSinceNow) < 30 { route(from:fix) }
        else { refresh() }
    }
    private func route(from here: CLLocation) {
        guard let dest = destination, !routing else { return }
        let id = requestID
        lastRoute = Date()
        routing = true
        status = active ? "Rerouting…" : "Finding routes…"
        let req = MKDirections.Request()
        req.source = MKMapItem(location:here,address:nil)
        req.destination = dest
        req.transportType = .automobile
        req.requestsAlternateRoutes = !active
        Task {
            let found = (try? await MKDirections(request:req).calculate().routes) ?? []
            guard id == requestID else { return }
            routing = false
            options = found.filter { $0.steps.contains { $0.polyline.pointCount > 1 && $0.distance > 0 } }
            choice = 0
            guard !options.isEmpty else { status = "Route unavailable"; return }
            if active { install() } else { status = "Choose a route" }
        }
    }
    private func install() {
        guard let r = routeChoice else { return }
        steps = r.steps.filter { $0.polyline.pointCount > 1 && $0.distance > 0 }
        index = 0
        offCount = 0
        pace = r.expectedTravelTime / max(1,r.distance)
        status = "Navigating"
    }
    func start(free: Bool = false) {
        guard !active else { return }
        guard [.authorizedAlways,.authorizedWhenInUse].contains(location.authorizationStatus) else {
            errorText = "Allow location access for RideNav in iPhone Settings."
            return
        }
        if free { clearPlan(); status = "Free ride" }
        else {
            guard let dest = destination, routeChoice != nil else { return }
            install()
            let p = Place(dest)
            garage.recent.removeAll { $0.id == p.id }
            garage.recent.insert(p,at:0)
            garage.recent = Array(garage.recent.prefix(8))
            save()
        }
        queuedCard = nil
        lastGPS = .distantPast
        chartRequested = false
        ride = Ride(name:destination?.name ?? "Free ride")
        heading = nil
        lastFix = nil
        stale = false
        progress = 0
        speedNow = 0
        cue = .init(arrow:"location.fill",distance:"—",instruction:"Waiting for GPS",footer:status)
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.pausesLocationUpdatesAutomatically = false
        location.allowsBackgroundLocationUpdates = true
        location.showsBackgroundLocationIndicator = true
        location.startUpdatingLocation()
        if ActivityAuthorizationInfo().areActivitiesEnabled && !UserDefaults.standard.bool(forKey:"hideLive") {
            do { activity = try Activity.request(attributes:Trip(started:Date()),content:ActivityContent(state:cue,staleDate:Date().addingTimeInterval(30)),pushType:nil) }
            catch { errorText = "Live Activity unavailable. Recording continues." }
        }
    }
    func stop(arrived: Bool = false) {
        guard var completed = ride else { return }
        completed.end = Date()
        garage.rides.insert(completed,at:0)
        ride = nil
        save()
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        location.desiredAccuracy = kCLLocationAccuracyHundredMeters
        if let a = activity { Task { await a.end(nil,dismissalPolicy:.immediate) } }
        activity = nil
        steps = []
        clearPlan()
        idleTitle = arrived ? "Arrived" : "Ride saved"
        status = idleTitle
        card(idleTitle)
    }
    private func updateLive() {
        guard let a = activity, Date().timeIntervalSince(lastLive) >= 5 else { return }
        lastLive = Date()
        let content = ActivityContent(state:cue,staleDate:Date().addingTimeInterval(30))
        Task { await a.update(content) }
    }
    private func fetchRoads(_ here: CLLocation) {
        if let c = roadCenter, here.distance(from: c) < 200 { return }
        guard Date().timeIntervalSince(lastFetch) > 10 else { return }
        lastFetch = Date()
        let c = here.coordinate
        let query = "[out:json][timeout:20];way[highway](around:450,\(c.latitude),\(c.longitude));out tags geom;"
        var request = URLRequest(url: URL(string: "https://overpass-api.de/api/interpreter")!)
        request.httpMethod = "POST"
        request.setValue("BikeNav-hobby/1.0", forHTTPHeaderField: "User-Agent")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        request.httpBody = Data("data=\(encoded)".utf8)
        Task {
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let osm = try? JSONDecoder().decode(OSM.self, from: data) else { return }
            let big = ["trunk", "primary", "secondary", "tertiary", "motorway"]
            roads = osm.elements.compactMap { way in
                guard let g = way.geometry else { return nil }
                return Road(pts: g.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)) },
                            major: big.contains(way.tags?["highway"] ?? ""),
                            name: way.tags?["name:en"] ?? way.tags?["name"] ?? way.tags?["ref"])
            }
            roadCenter = here
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations list: [CLLocation]) {
        guard let here = list.last, here.horizontalAccuracy >= 0 else { return }
        updatePlace(here)
        if !active {
            if destination != nil && options.isEmpty { route(from:here) }
            return
        }
        guard here.horizontalAccuracy < 50, abs(here.timestamp.timeIntervalSinceNow) < 10 else { return }
        gps = "GPS ±\(Int(here.horizontalAccuracy)) m"
        lastFix = here
        lastGPS = here.timestamp
        stale = false
        speedNow = Int(max(0,here.speed)*3.6)
        ride?.record(here)
        if let r = ride, Date().timeIntervalSince(lastSave) > 30 {
            lastSave = Date()
            try? Garage.save(r,key:"draft")
        }
        if steps.isEmpty, let r = ride {
            cue = .init(arrow:"location.fill",distance:km(r.metres),instruction:"Free ride",footer:"\(speedNow) km/h · \(clock(Date().timeIntervalSince(r.start)))")
            updateLive()
            return
        }
        guard !steps.isEmpty else { return }
        if mode == 0 && linked { fetchRoads(here) }
        let me = MKMapPoint(here.coordinate)
        var current = measure(me, steps[index])
        // look a few steps ahead in case a short one was skipped
        for i in (index + 1)..<max(index + 1, min(index + 4, steps.count)) {
            let next = measure(me, steps[i])
            if (i == index + 1 && current.left < 10 && current.off < 22) || (current.off > 20 && next.off < current.off - 10) {
                index = i
                current = measure(me, steps[i])
            }
        }
        offCount = current.off > 40 ? offCount + 1 : 0
        if offCount >= 3 && Date().timeIntervalSince(lastRoute) > 10 { route(from: here) }
        if here.speed > 1, here.course >= 0 { heading = here.course }
        else if heading == nil { heading = bearing(points(steps[index])); shown = heading! }
        if index == steps.count - 1 && current.left < 20 && current.off < 20 && here.horizontalAccuracy <= 25 {
            stop(arrived:true)
            return
        }
        let remain = current.left + steps.dropFirst(index+1).reduce(0) { $0 + $1.distance }
        let eta = Date().addingTimeInterval(remain*pace).formatted(date:.omitted,time:.shortened)
        let next = index+1 < steps.count ? steps[index+1].instructions : "Destination ahead"
        let distance = current.left >= 1000 ? km(current.left) : "\(Int(current.left)) m"
        let lost = offCount >= 3
        if lost && !routing && status == "Navigating" { status = "Off route" }
        cue = .init(arrow:lost ? "arrow.triangle.2.circlepath" : icon(turn(at:index)),distance:lost ? "—" : distance,instruction:lost ? status : (next.isEmpty ? "Continue" : next),footer:"\(km(remain)) · \(Int(ceil(remain*pace/60))) min · ETA \(eta)")
        progress = min(1,max(0,1-remain/max(1,routeChoice?.distance ?? remain)))
        updateLive()
    }
    private var drained = Date.distantPast
    
    private var waiting = false
    private func tick() {
        if active && !stale && Date().timeIntervalSince(lastGPS) >= 10 {
            stale = true
            gps = "Waiting for GPS"
            speedNow = 0
            cue = .init(arrow:"location.slash",distance:"—",instruction:gps,footer:"RideNav")
            lastLive = .distantPast
            updateLive()
        }
        guard pending.isEmpty, Date().timeIntervalSince(drained) > 0.12 else { return }
        if waiting && Date().timeIntervalSince(drained) < 1.2 { return }
        if chartRequested && !active && linked { chartRequested = false; colourChart(); return }
        if let title = queuedCard { queuedCard = nil; card(title); return }
        guard active else { return }
        let interval = speedNow < 4 ? 1.5 : (speedNow < 25 ? 0.55 : 0.31)
        guard Date().timeIntervalSince(lastFrame) >= interval else { return }
        lastFrame = Date()
        guard let fix = lastFix, Date().timeIntervalSince(fix.timestamp) < 10 else {
            card(gps)
            return
        }
        if steps.isEmpty || mode != 0 || offCount >= 3 { card(nil); return }
        render()
    }
    private var nightMode: Bool {
        let hour = Calendar.current.component(.hour,from:Date())
        return theme == 2 || (theme == 0 && (hour >= 18 || hour < 6))
    }
    func card(_ title: String?) {
        chartShowing = false
        if !pending.isEmpty || Date().timeIntervalSince(drained) < 0.12 || (waiting && Date().timeIntervalSince(drained) < 1.2) {
            queuedCard = title
            return
        }
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        let image = UIGraphicsImageRenderer(size:CGSize(width:320,height:240),format:f).image { _ in
            let ink: UIColor = nightMode ? .white : .black
            (nightMode ? UIColor.black : UIColor.white).setFill()
            UIRectFill(CGRect(x:0,y:0,width:320,height:240))
            func label(_ s:String,_ y:CGFloat,_ size:CGFloat,_ color:UIColor) {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                style.lineBreakMode = .byTruncatingTail
                (s as NSString).draw(in:CGRect(x:5,y:y,width:310,height:size*1.4),withAttributes:[.font:UIFont.boldSystemFont(ofSize:size),.foregroundColor:color,.paragraphStyle:style])
            }
            drawWeather(at:241,y:7)
            if let title {
                label("Z A R A A",67,30,.systemBlue)
                label(title,124,23,ink)
            } else {
                UIImage(systemName:cue.arrow)?.withTintColor(.systemBlue,renderingMode:.alwaysOriginal).draw(in:CGRect(x:125,y:10,width:70,height:70))
                label(cue.distance,84,38,ink)
                label(cue.instruction,134,19,ink)
                label("\(speedNow) km/h",166,21,.systemBlue)
                if mode != 2 { label(cue.footer,208,15,ink) }
            }
        }
        preview = image
        send(image)
    }
    private func render(arrived: Bool = false) {
        guard destination != nil, !steps.isEmpty, pending.isEmpty, let fix = lastFix else { return }
        var me = MKMapPoint(fix.coordinate)
        let m = measure(me, steps[index])
        if m.off < 20 { me = m.near }
        let speed = max(0, fix.speed)
        let dt = speed > 1 ? min(1.5, Date().timeIntervalSince(fix.timestamp) + 0.25) : 0
        let k = speed * dt * MKMapPointsPerMeterAtLatitude(fix.coordinate.latitude)
        let target = heading ?? 0
        me = MKMapPoint(x: me.x + sin(target * .pi / 180) * k, y: me.y - cos(target * .pi / 180) * k)
        shown += (target - shown).remainder(dividingBy: 360) * 0.4
        let left = max(0, m.left - speed * dt)
        let remain = left + steps.dropFirst(index + 1).reduce(0) { $0 + $1.distance }
        let image = draw(me: me, latitude: fix.coordinate.latitude, left: left,
                         remain: remain, speed: speed, arrived: arrived)
        preview = image
        send(image)
    }

    private func points(_ step: MKRoute.Step) -> [MKMapPoint] {
        Array(UnsafeBufferPointer(start: step.polyline.points(), count: step.polyline.pointCount))
    }

    private func measure(_ p: MKMapPoint, _ step: MKRoute.Step)
        -> (off: Double, left: Double, near: MKMapPoint) {
        let pts = points(step)
        var best = (off: Double.greatestFiniteMagnitude, left: 0.0, near: p)
        var after = 0.0
        for i in stride(from: pts.count - 2, through: 0, by: -1) {
            let a = pts[i], b = pts[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2)) : 0
            let q = MKMapPoint(x: a.x + t * dx, y: a.y + t * dy)
            let off = p.distance(to: q)
            if off < best.off { best = (off, after + q.distance(to: b), q) }
            after += a.distance(to: b)
        }
        return best
    }

    // the first few metres of a line
    private func head(_ pts: [MKMapPoint], _ metres: Double) -> [MKMapPoint] {
        var out = [pts[0]], total = 0.0
        for p in pts.dropFirst() {
            let last = out[out.count - 1], d = last.distance(to: p)
            if d > 0, total + d >= metres {
                let t = (metres - total) / d
                out.append(MKMapPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t))
                break
            }
            total += d
            out.append(p)
        }
        return out
    }

    private func bearing(_ pts: [MKMapPoint]) -> Double {
        let a = pts[0], b = head(pts, 15).last!
        return atan2(b.x - a.x, a.y - b.y) * 180 / .pi
    }

    private func turn(at i: Int) -> Double {
        guard i + 1 < steps.count else { return 0 }
        return (bearing(points(steps[i + 1])) - bearing(points(steps[i]).reversed()) - 180)
            .remainder(dividingBy: 360)
    }
    private func icon(_ t: Double) -> String {
        abs(t) > 150 ? "arrow.uturn.left" : t > 55 ? "arrow.turn.up.right" : t < -55 ? "arrow.turn.up.left"
            : t > 20 ? "arrow.up.right" : t < -20 ? "arrow.up.left" : "arrow.up"
    }
    private func gap(_ p: MKMapPoint, _ a: MKMapPoint, _ b: MKMapPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(1e-9, dx * dx + dy * dy)))
        return p.distance(to: MKMapPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    private func draw(me: MKMapPoint, latitude: Double, left: Double,
                      remain: Double, speed: Double, arrived: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        // auto zoom: closer near turns, wider when fast. Taps shift it.
        let auto = !autoZoom ? 2 : left < 80 ? 3 : speed > 8 ? 1 : 2
        let scale = [0.3,0.5,0.8,1.2,1.8,2.6,3.5,4.6][auto + zoom + 1]
        let k = MKMetersPerMapPointAtLatitude(latitude) * scale
        let h = shown * .pi / 180
        let night = nightMode
        let land = UIColor(white: night ? 0.12 : 0.78, alpha: 1)
        let casing = UIColor(white: night ? 0.05 : 0.45, alpha: 1)
        let street = UIColor(white: night ? 0.38 : 1, alpha: 1)
        let ink: UIColor = night ? .white : .black
        func screen(_ p: MKMapPoint) -> CGPoint {
            let dx = (p.x - me.x) * k, dy = (p.y - me.y) * k
            return CGPoint(x: 160 + dx * cos(h) + dy * sin(h), y: 165 - dx * sin(h) + dy * cos(h))
        }
        func line(_ pts: [MKMapPoint], _ width: CGFloat, _ color: UIColor) {
            guard pts.count > 1 else { return }
            let path = UIBezierPath()
            path.move(to: screen(pts[0]))
            pts.dropFirst().forEach { path.addLine(to: screen($0)) }
            path.lineWidth = width
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat, _ color: UIColor) {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            (s as NSString).draw(in: CGRect(x: x, y: y, width: w, height: size * 1.3), withAttributes:
                [.font: UIFont.boldSystemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: p])
        }
        func fill(_ r: CGRect, _ c: UIColor) { c.setFill(); UIRectFill(r) }
        func symbol(_ name: String, _ r: CGRect) {
            UIImage(systemName: name)?.withTintColor(.white).draw(in: r)
        }

        return UIGraphicsImageRenderer(size: CGSize(width: 320, height: 240), format: format).image { _ in
            fill(CGRect(x: 0, y: 0, width: 320, height: 240), land)
            for r in roads { line(r.pts, (r.major ? 18 : 12) + 3, casing) }
            for r in roads { line(r.pts, r.major ? 18 : 12, r.major && !night ? (vivid ? UIColor(red:1,green:0.86,blue:0,alpha:1) : UIColor(red:1,green:0.85,blue:0.35,alpha:1)) : street) }
            let visible = steps.dropFirst(max(0,index-1)).prefix(16)
            for s in visible { line(points(s),12,.white) }
            for s in visible { line(points(s),8,UIColor(red:0.01,green:0.32,blue:0.96,alpha:1)) }
            if index + 1 < steps.count {
                let arrow = Array(head(points(steps[index]).reversed(), 22).reversed()) + head(points(steps[index + 1]), 22)
                line(arrow, 5, .white)
                let tip = screen(arrow[arrow.count - 1])
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(x: tip.x - 6, y: tip.y - 6, width: 12, height: 12)).fill()
            }
            // street names, without overlaps
            var used: [CGRect] = [CGRect(x:132,y:125,width:56,height:63),CGRect(x:0,y:135,width:70,height:62),CGRect(x:236,y:60,width:84,height:39)], names = Set<String>()
            var here = "", best = 30.0
            for r in roads {
                guard let name = r.name else { continue }
                for i in 0..<max(0, r.pts.count - 1) {
                    let d = gap(me, r.pts[i], r.pts[i + 1])
                    if d < best { best = d; here = name }
                    let a = screen(r.pts[i]), b = screen(r.pts[i + 1])
                    let box = CGRect(x: (a.x + b.x) / 2 - 45, y: (a.y + b.y) / 2 - 8, width: 90, height: 15)
                    if names.count < 5, !names.contains(name), box.minX > 0, box.maxX < 320,
                       box.minY > 60, box.maxY < 195, !used.contains(where: { $0.intersects(box) }) {
                        names.insert(name); used.append(box)
                        fill(box, land.withAlphaComponent(0.85))
                        text(name, box.minX + 2, box.minY, 86, 11, ink)
                    }
                }
            }
            let rider = UIBezierPath()
            rider.move(to: CGPoint(x: 160, y: 150))
            rider.addLine(to: CGPoint(x: 173, y: 179))
            rider.addLine(to: CGPoint(x: 160, y: 171))
            rider.addLine(to: CGPoint(x: 147, y: 179))
            rider.close()
            UIColor.white.setStroke(); rider.lineWidth = 4; rider.stroke()
            UIColor.blue.setFill(); rider.fill()

            let navy = UIColor(red:0.015,green:0.05,blue:0.105,alpha:1)
            let mint = UIColor(red:0.18,green:1,blue:0.78,alpha:1)
            fill(CGRect(x:0,y:0,width:320,height:59),navy)
            fill(CGRect(x:0,y:58,width:320,height:2),mint)
            let box = CGRect(x:6,y:6,width:46,height:46)
            UIColor(red:0.01,green:0.30,blue:0.94,alpha:1).setFill()
            UIBezierPath(roundedRect:box,cornerRadius:12).fill()
            symbol(icon(turn(at:index)),box.insetBy(dx:6,dy:6))
            let dist = left >= 1000 ? km(left) : "\(max(1,Int(left.rounded()))) m"
            text(dist,61,0,166,27,mint)
            text(cue.instruction,61,34,254,15,.white)
            if index+2 < steps.count && steps[index+1].distance < 150 {
                text("THEN",238,11,40,11,.white)
                symbol(icon(turn(at:index+1)),CGRect(x:282,y:5,width:23,height:23))
            }
            drawWeather(at:241,y:66)
            let gauge = CGRect(x:6,y:140,width:58,height:51)
            navy.setFill()
            UIBezierPath(roundedRect:gauge,cornerRadius:13).fill()
            let number = "\(Int(speed*3.6))" as NSString
            let attr:[NSAttributedString.Key:Any] = [.font:UIFont.monospacedDigitSystemFont(ofSize:24,weight:.bold),.foregroundColor:UIColor.white]
            number.draw(at:CGPoint(x:35-number.size(withAttributes:attr).width/2,y:141),withAttributes:attr)
            text("km/h",20,171,40,12,mint)
            fill(CGRect(x:0,y:197,width:320,height:43),navy)
            fill(CGRect(x:0,y:197,width:320*CGFloat(progress),height:3),mint)
            let secs = remain*pace
            let eta = Date().addingTimeInterval(secs).formatted(date:.omitted,time:.shortened)
            text("\(Int(ceil(secs/60))) min",9,201,83,16,mint)
            text(km(remain),95,201,89,16,.white)
            text("ETA "+eta,185,201,134,15,.white)
            text(here,9,223,192,11,.white)
            text("© OpenStreetMap",212,223,107,10,.lightGray)
        }
    }

    // MARK: Bluetooth
    private func send(_ image: UIImage, chart: Bool = false) {
        guard let device, writer != nil, pending.isEmpty else { return }
        var bytes: Data?
        for q: CGFloat in [0.6,0.45,0.32,0.2,0.1] {
            if let data = image.jpegData(compressionQuality:q), data.count <= 30000 {
                bytes = data
                break
            }
        }
        guard let jpg = bytes else { frameBytes = 0; return }
        frameBytes = jpg.count
        waiting = acknowledged
        let size = device.maximumWriteValueLength(for: .withoutResponse) - 1
        guard size > 0 else { return }
        pending = [Data([4,UInt8(clamping:profile)]),Data([5,chart ? 1 : 0]),Data([1, UInt8(jpg.count & 255), UInt8(jpg.count >> 8)])]
        for start in stride(from: 0, to: jpg.count, by: size) {
            pending.append(Data([2]) + jpg.subdata(in: start..<min(start + size, jpg.count)))
        }
        pump()
    }
    private func pump() {
        guard let device, let writer else { return }
        while !pending.isEmpty && device.canSendWriteWithoutResponse {
            device.writeValue(pending.removeFirst(), for: writer, type: .withoutResponse)
        }
        if pending.isEmpty { drained = Date() }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { pump() }
    func peripheral(_ p: CBPeripheral,didUpdateValueFor c: CBCharacteristic,error: Error?) {
        switch c.value?.first {
        case 1: zoomBy(1)
        case 2: zoomBy(-1)
        case 3: acknowledged = true; waiting = false
        default: break
        }
    }
    func connect(_ on: Bool) {
        wantsBLE = on
        if !on {
            central.stopScan()
            if let device { central.cancelPeripheralConnection(device) }
            linkText = "Disconnected"
        } else { centralManagerDidUpdateState(central) }
    }
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn {
            if wantsBLE && !linked {
                linkText = "Scanning"
                c.scanForPeripherals(withServices:[serviceID])
            }
        } else {
            resetLink()
            linkText = "Bluetooth unavailable"
        }
    }
    private func resetLink() {
        device = nil
        linked = false
        writer = nil
        pending = []
        waiting = false
        acknowledged = false
        queuedCard = nil
        chartShowing = false
        chartRequested = false
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard wantsBLE else { return }
        device = p
        c.stopScan()
        c.connect(p)
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        p.delegate = self
        p.discoverServices([serviceID])
    }
    func centralManager(_ c: CBCentralManager,didFailToConnect p: CBPeripheral,error: Error?) {
        resetLink()
        centralManagerDidUpdateState(c)
    }
    func centralManager(_ c: CBCentralManager,didDisconnectPeripheral p: CBPeripheral,error: Error?) {
        resetLink()
        if wantsBLE { centralManagerDidUpdateState(c) }
    }
    func peripheral(_ p: CBPeripheral,didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where:{$0.uuid == serviceID}) else { central.cancelPeripheralConnection(p); return }
        p.discoverCharacteristics([charID],for:s)
    }
    func peripheral(_ p: CBPeripheral,didDiscoverCharacteristicsFor s: CBService,error: Error?) {
        guard let w = s.characteristics?.first(where:{$0.uuid == charID}) else { central.cancelPeripheralConnection(p); return }
        writer = w
        linked = true
        linkText = "Connected"
        p.setNotifyValue(true,for:w)
        if !active { queuedCard = idleTitle }
    }
}

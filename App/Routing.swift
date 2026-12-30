import MapKit

// Motorcycle routing on OpenStreetMap data, the same data the TFT map is drawn from.
// Public Valhalla server run by FOSSGIS: fine for personal testing, no guarantee of service.
struct Step {
    let instructions: String
    let type: Int            // Valhalla manoeuvre type at the start of this step
    let distance: Double     // metres
    let pts: [MKMapPoint]
}

struct Route {
    let name: String
    let distance: Double             // metres
    let expectedTravelTime: Double   // seconds, without live traffic
    let steps: [Step]
    let polyline: MKPolyline
}

enum Router {
    private struct Reply: Decodable {
        struct Manoeuvre: Decodable {
            let type: Int
            let instruction: String
            let length: Double
            let begin_shape_index: Int
            let end_shape_index: Int
            let street_names: [String]?
        }
        struct Leg: Decodable { let shape: String; let maneuvers: [Manoeuvre] }
        struct Totals: Decodable { let length: Double; let time: Double }
        struct Journey: Decodable { let legs: [Leg]; let summary: Totals }
        struct Other: Decodable { let trip: Journey }
        let trip: Journey
        let alternates: [Other]?
    }

    static func routes(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D,
                       heading: Double?, alternatives: Bool) async throws -> [Route] {
        var start: [String: Any] = ["lat": a.latitude, "lon": a.longitude]
        if let heading {             // when rerouting, avoid being sent straight back
            start["heading"] = Int(heading)
            start["heading_tolerance"] = 60
        }
        var body: [String: Any] = [
            "locations": [start, ["lat": b.latitude, "lon": b.longitude]],
            "costing": "motorcycle",
            "units": "kilometers",
            "language": "en-US"
        ]
        if alternatives { body["alternates"] = 2 }
        var request = URLRequest(url: URL(string: "https://valhalla1.openstreetmap.de/route")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("RideNav-personal/2.5", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return ([reply.trip] + (reply.alternates ?? []).map { $0.trip }).compactMap { build($0) }
    }

    private static func build(_ journey: Reply.Journey) -> Route? {
        var all: [CLLocationCoordinate2D] = []
        var steps: [Step] = []
        var roads: [String: Double] = [:]
        for leg in journey.legs {
            let line = decode(leg.shape)
            for m in leg.maneuvers {
                if let road = m.street_names?.first { roads[road, default: 0] += m.length }
                guard m.length > 0, m.begin_shape_index >= 0, m.begin_shape_index < m.end_shape_index,
                      m.end_shape_index < line.count else { continue }
                steps.append(Step(instructions: m.instruction, type: m.type, distance: m.length * 1000,
                                  pts: line[m.begin_shape_index...m.end_shape_index].map { MKMapPoint($0) }))
            }
            all += line
        }
        guard !steps.isEmpty, all.count > 1 else { return nil }
        let main = roads.max { $0.value < $1.value }?.key
        return Route(name: main.map { "via " + $0 } ?? "Route",
                     distance: journey.summary.length * 1000,
                     expectedTravelTime: journey.summary.time,
                     steps: steps,
                     polyline: MKPolyline(coordinates: all, count: all.count))
    }

    // Encoded polyline with 6 decimal places
    private static func decode(_ text: String) -> [CLLocationCoordinate2D] {
        let bytes = Array(text.utf8)
        var i = 0, lat = 0, lon = 0
        var out: [CLLocationCoordinate2D] = []
        func next() -> Int {
            var result = 0, shift = 0
            while i < bytes.count {
                let b = Int(bytes[i]) - 63
                i += 1
                result |= (b & 0x1f) << shift
                shift += 5
                if b < 0x20 { break }
            }
            return result & 1 != 0 ? ~(result >> 1) : result >> 1
        }
        while i < bytes.count {
            lat += next()
            lon += next()
            out.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e6, longitude: Double(lon) / 1e6))
        }
        return out
    }
}

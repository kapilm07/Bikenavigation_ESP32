import SwiftUI
import MapKit
import Charts

@main
struct RideNavApp: App {
    var body: some Scene { WindowGroup { Dashboard().preferredColorScheme(.dark) } }
}
extension Color {
    static let signal = Color(red:0.23,green:1,blue:0.78)
    static let midnight = Color(red:0.018,green:0.029,blue:0.058)
    static let electric = Color(red:0.09,green:0.4,blue:1)
}
extension View {
    func panel() -> some View {
        padding(16).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:24))
            .overlay(RoundedRectangle(cornerRadius:24).stroke(.white.opacity(0.09)))
    }
    func primaryAction() -> some View {
        font(.headline).frame(maxWidth:.infinity,minHeight:36).foregroundStyle(.white)
    }
}
struct Dashboard: View {
    @StateObject private var nav = Nav()
    @State private var tab = 0
    @State private var search = false
    @State private var slot = ""
    @State private var query = ""
    @State private var ending = false
    @State private var camera: MapCameraPosition = .userLocation(followsHeading:false,fallback:.automatic)
    @AppStorage("name") var name = "Pranesh"
    @AppStorage("hideLive") var hideLive = false
    @AppStorage("heading") var follow = true
    @Environment(\.scenePhase) var phase
    var body: some View {
        TabView(selection:$tab) {
            home.tabItem { Label("Home",systemImage:"house.fill") }.tag(0)
            navigation.tabItem { Label("Navigate",systemImage:"location.fill") }.tag(1)
            History(nav:nav).tabItem { Label("Rides",systemImage:"chart.xyaxis.line") }.tag(2)
            device.tabItem { Label("Device",systemImage:"display") }.tag(3)
            settings.tabItem { Label("Settings",systemImage:"gearshape.fill") }.tag(4)
        }
        .tint(.signal)
        .sheet(isPresented:$search) { searchView }
        .onChange(of:phase) { if phase == .active { nav.refresh() } }
        .alert("RideNav",isPresented:Binding(get:{ !nav.errorText.isEmpty },set:{ if !$0 { nav.errorText = "" } })) {
            Button("OK") { nav.errorText = "" }
        } message: { Text(nav.errorText) }
    }
    var greeting: String {
        let h = Calendar.current.component(.hour,from:Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }
    var badge: some View {
        HStack(spacing:6) {
            Circle().fill(nav.linked ? Color.signal : Color.orange).frame(width:7,height:7)
            Text("ZARAA · " + nav.linkText).font(.caption2.bold())
        }.padding(9).background(.thinMaterial,in:Capsule())
    }
    func open(_ key:String = "") {
        if nav.active { tab = 1; return }
        slot = key
        query = ""
        nav.suggestions = []
        search = true
    }
    func choose(_ item:MKMapItem) {
        search = false
        let p = Place(item)
        if slot == "Favourites" {
            nav.garage.favourites.removeAll { $0.id == p.id }
            nav.garage.favourites.insert(p,at:0)
        } else if !slot.isEmpty { nav.garage.slots[slot] = p }
        nav.save()
        slot = ""
        if !nav.active { nav.plan(item) }
        tab = 1
    }
    var searchButton: some View {
        Button { open() } label: {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Color.signal)
                Text(nav.active ? "Return to ride" : "Where to?").font(.headline)
                Spacer()
                Image(systemName:"arrow.up.right").foregroundStyle(.secondary)
            }.padding(.horizontal,18).frame(height:54).foregroundStyle(.white)
        }.buttonStyle(.plain).glassEffect(.regular.interactive(),in:.capsule)
    }
    var home: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack {
                    Label("RideNav",systemImage:"location.north.fill").font(.headline.italic()).foregroundStyle(Color.signal)
                    Spacer()
                    Button { tab = 3 } label: { badge }.buttonStyle(.plain)
                }
                VStack(alignment:.leading,spacing:5) {
                    Text("\(greeting), \(name) 👋").font(.title2.bold())
                    Text("Ready for your next ride?").foregroundStyle(.secondary)
                }
                VStack(spacing:10) {
                    Image("R15").resizable().scaledToFit().accessibilityLabel("Blue Yamaha R15 V4")
                    HStack {
                        Text("YAMAHA  /  R15 V4").font(.caption.bold().italic())
                        Spacer()
                        Label(nav.city,systemImage:"location.fill").lineLimit(1)
                    }.padding(.horizontal)
                    HStack {
                        Image(systemName:"cloud.sun.fill")
                        if nav.weatherOn { Text(nav.weather) }
                        else { Button("Enable weather") { tab = 4 } }
                        Spacer()
                    }.padding(.horizontal).padding(.bottom,14)
                }.font(.caption).background(.black,in:RoundedRectangle(cornerRadius:22)).clipShape(RoundedRectangle(cornerRadius:22))
                searchButton
                HStack {
                    shortcut("Home","house.fill")
                    shortcut("Office","briefcase.fill")
                    shortcut("Favourites","star.fill")
                }
                Button {
                    if !nav.active { nav.start(free:true) }
                    tab = 1
                } label: { Label(nav.active ? "View current ride" : "Start a Ride",systemImage:"play.fill").primaryAction() }
                    .buttonStyle(.glassProminent).tint(.electric)
                HStack { Text("This week").bold(); Spacer(); Button("All rides") { tab = 2 } }
                Summary(rides:nav.garage.rides.filter { Calendar.current.isDate($0.start,equalTo:Date(),toGranularity:.weekOfYear) }).panel()
                Text("Recent destinations").font(.headline)
                if nav.garage.recent.isEmpty { Text("Your destinations appear here after you start navigation.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(nav.garage.recent) { p in
                    Button { slot = ""; choose(p.item) } label: { Label(p.name,systemImage:"clock.arrow.circlepath") }
                }
            }.padding(20)
        }.background(LinearGradient(colors:[.electric.opacity(0.25),.midnight,.midnight],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
    }
    func shortcut(_ key:String,_ symbol:String) -> some View {
        Button {
            if let p = nav.garage.slots[key] { slot = ""; choose(p.item) }
            else { open(key) }
        } label: {
            VStack(spacing:8) {
                Image(systemName:symbol).font(.title3).foregroundStyle(Color.signal)
                Text(key).font(.caption.bold()).foregroundStyle(.white)
            }.frame(maxWidth:.infinity).padding(.vertical,12).background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:17))
        }.contextMenu { Button("Set " + key) { open(key) } }
    }
    var searchView: some View {
        NavigationStack {
            List {
                if let item = nav.coordinate(query) {
                    Button("Use coordinates") { choose(item) }
                }
                ForEach(nav.suggestions,id:\.self) { s in
                    Button {
                        Task {
                            if let item = await nav.find(s) { choose(item) }
                            else { search = false; nav.errorText = "Could not find this place." }
                        }
                    } label: {
                        VStack(alignment:.leading) {
                            Text(s.title).foregroundStyle(.primary)
                            Text(s.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if query.isEmpty {
                    Section("Favourites") {
                        ForEach(nav.garage.favourites) { p in
                            Button(p.name) { if slot == "Favourites" { slot = "" }; choose(p.item) }
                        }.onDelete { nav.garage.favourites.remove(atOffsets:$0); nav.save() }
                    }
                    Section("Recent") {
                        ForEach(nav.garage.recent) { p in Button(p.name) { choose(p.item) } }
                    }
                }
            }.searchable(text:$query,placement:.navigationBarDrawer(displayMode:.always),prompt:"Place or latitude, longitude")
            .onChange(of:query) { nav.suggest(query) }
            .navigationTitle(slot.isEmpty ? "Where to?" : "Save to " + slot)
            .toolbar { Button("Close") { search = false } }
        }.presentationDetents([.large])
    }
    func recenter() { camera = .userLocation(followsHeading:follow,fallback:.automatic) }
    var navigation: some View {
        Map(position:$camera) {
            UserAnnotation()
            if let d = nav.destination { Marker(item:d) }
            if let r = nav.routeChoice { MapPolyline(r.polyline).stroke(Color.electric,lineWidth:7) }
        }
        .mapStyle(.standard(elevation:.realistic))
        .mapControls { MapCompass() }
        .safeAreaInset(edge:.top) {
            if nav.active {
                HStack(spacing:16) {
                    Image(systemName:nav.cue.arrow).font(.largeTitle.bold()).foregroundStyle(Color.signal)
                    VStack(alignment:.leading) {
                        Text(nav.cue.distance).font(.largeTitle.bold()).monospacedDigit()
                        Text(nav.cue.instruction).font(.headline).lineLimit(3)
                    }
                    Spacer()
                }.panel().padding(.horizontal)
            } else { searchButton.padding(.horizontal) }
        }
        .safeAreaInset(edge:.bottom) {
            VStack(alignment:.trailing) {
                Button { recenter() } label: { Image(systemName:"location.fill").frame(width:34,height:38) }.buttonStyle(.glass)
                if nav.active { riding }
                else if let d = nav.destination { plan(d) }
                else {
                    Button { nav.start(free:true) } label: { Label("Start a Ride",systemImage:"play.fill").primaryAction() }.buttonStyle(.glassProminent).tint(.electric)
                }
            }.padding(14)
        }
        .onChange(of:nav.options.count) { fit() }
        .onChange(of:nav.choice) { fit() }
        .onChange(of:nav.active) { recenter() }
        .onAppear { if nav.active { recenter() } else { fit() } }
    }
    func fit() {
        if !nav.active, let r = nav.routeChoice {
            let rect = r.polyline.boundingMapRect
            camera = .rect(rect.insetBy(dx: -max(400,rect.size.width*0.2),dy: -max(400,rect.size.height*0.3)))
        }
    }
    func plan(_ d:MKMapItem) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(d.name ?? "Destination").font(.headline).lineLimit(1)
                Spacer()
                Button { slot = "Favourites"; choose(d) } label: { Image(systemName:"star") }
                Button { nav.clearPlan() } label: { Image(systemName:"xmark.circle.fill") }
            }
            if nav.options.isEmpty {
                HStack { Text(nav.status); Spacer(); Button("Retry") { nav.plan(d) } }
            } else {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack {
                        ForEach(nav.options.indices,id:\.self) { i in
                            let r = nav.options[i]
                            Button { nav.choice = i } label: {
                                VStack(alignment:.leading) {
                                    Text("\(Int(ceil(r.expectedTravelTime/60))) min · \(km(r.distance))").bold()
                                    Text(r.name).font(.caption).lineLimit(1)
                                }.padding(12).background(nav.choice == i ? Color.electric : Color.gray.opacity(0.25),in:RoundedRectangle(cornerRadius:16))
                            }.foregroundStyle(.white)
                        }
                    }
                }
                Text("Motorcycle routes · No live traffic").font(.caption)
                Button { nav.start() } label: { Text("Start navigation").primaryAction() }.buttonStyle(.glassProminent).tint(.electric)
            }
        }.panel()
    }
    var riding: some View {
        VStack(spacing:12) {
            HStack {
                Text("\(nav.speedNow)").font(.system(size:38,weight:.bold,design:.rounded)).monospacedDigit()
                Text("km/h").font(.caption)
                Spacer()
                VStack(alignment:.trailing) {
                    Text(nav.gps).font(.caption)
                    badge
                }
            }
            if nav.destination != nil { ProgressView(value:nav.progress) }
            HStack {
                Text(nav.cue.footer).font(.subheadline.bold()).minimumScaleFactor(0.75)
                Spacer()
                Button("End",role:.destructive) { ending = true }.buttonStyle(.bordered)
            }
        }.panel().confirmationDialog("End and save this ride?",isPresented:$ending,titleVisibility:.visible) {
            Button("End and save",role:.destructive) { nav.stop(); tab = 2 }
        }
    }
    var device: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        badge
                        Spacer()
                        Button(nav.linked ? "Disconnect" : "Connect") { nav.connect(!nav.linked) }
                    }
                    if let image = nav.preview {
                        Image(uiImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:14))
                    }
                    if !nav.active {
                        Button("Test display") { nav.card("Display test  •  320 × 240") }
                    }
                    Text(nav.acknowledged ? "Frame confirmation active" : "Standard BLE mode").font(.caption)
                    Text("Last encoded frame  ·  \(nav.frameBytes) / 30,000 bytes").font(.caption.monospacedDigit())
                } header: { Text("ZARAA  /  Live preview") }
                if !nav.active {
                    Section("Panel colour") {
                        Picker("Colour order",selection:$nav.profile) {
                            Text("Original RGB").tag(0)
                            Text("BGR").tag(1)
                            Text("RGB · swap bytes").tag(2)
                            Text("BGR · swap bytes").tag(3)
                        }.onChange(of:nav.profile) { if nav.linked { nav.testColours() } }
                        Button("Compare colour bars") { nav.testColours() }.disabled(!nav.linked)
                        Text("Match both rows on the TFT to red, green, blue, yellow, cyan and white. Start with Original RGB.").font(.caption)
                    }
                }
                Section("Navigation display") {
                    Toggle("Vivid yellow roads",isOn:$nav.vivid)
                    Toggle("Weather tile",isOn:$nav.weatherOn)
                    Text("Weather uses Open-Meteo with location rounded to 0.1°.").font(.caption)
                    Picker("Layout",selection:$nav.mode) {
                        Text("Map").tag(0)
                        Text("Arrow").tag(1)
                        Text("Minimal").tag(2)
                    }.pickerStyle(.segmented)
                    Picker("Theme",selection:$nav.theme) {
                        Text("Automatic").tag(0)
                        Text("Day").tag(1)
                        Text("Night").tag(2)
                    }
                    Toggle("Auto zoom",isOn:$nav.autoZoom)
                    Stepper("Map zoom  \(nav.zoom)",value:$nav.zoom,in:-2...2)
                }
                Text("Drag one finger toward the centre to zoom in or toward an edge to zoom out. Tap and hold controls also work. Free rides show distance and speed.").font(.footnote).foregroundStyle(.secondary)
            }.navigationTitle("Device")
        }
    }
    var settings: some View {
        NavigationStack {
            Form {
                Section("Rider") {
                    TextField("First name",text:$name)
                    ForEach(["Home","Office"],id:\.self) { key in
                        Button { open(key) } label: {
                            LabeledContent(key,value:nav.garage.slots[key]?.name ?? "Set location")
                        }.disabled(nav.active)
                    }
                }
                Section("Navigation") {
                    Toggle("Follow heading",isOn:$follow).onChange(of:follow) { recenter() }
                    Toggle("Live Activities",isOn:Binding(get:{ !hideLive },set:{ hideLive = !$0 })).disabled(nav.active)
                    Text("Live Activities can show directions on the Lock Screen.").font(.caption)
                }
                Section("Weather") {
                    Toggle("Local weather",isOn:$nav.weatherOn)
                    Text("Shares coordinates rounded to 0.1° with Open-Meteo.").font(.caption)
                    Link("Weather data by Open-Meteo",destination:URL(string:"https://open-meteo.com/")!)
                }
                Section("Privacy") {
                    Text("Rides are saved on this iPhone. Routes come from the FOSSGIS Valhalla server, which receives your start and destination coordinates. Apple provides search and the in-app map. The ZARAA map requests nearby streets from Overpass using your coordinates.")
                    Link("© OpenStreetMap contributors",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                    Button("Clear recent destinations",role:.destructive) { nav.garage.recent = []; nav.save() }
                    Link("iPhone permissions",destination:URL(string:UIApplication.openSettingsURLString)!)
                }
            }.navigationTitle("Settings")
        }
    }
}
struct Summary: View {
    let rides:[Ride]
    var body: some View {
        HStack {
            stat(km(rides.reduce(0){$0+$1.metres}),"Distance")
            Spacer()
            stat(clock(rides.reduce(0){$0+$1.duration}),"Duration")
            Spacer()
            stat("\(rides.count)","Rides")
        }
    }
    func stat(_ value:String,_ title:String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(Color.signal).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct History: View {
    @ObservedObject var nav:Nav
    var body: some View {
        NavigationStack {
            List {
                Summary(rides:nav.garage.rides)
                if nav.garage.rides.isEmpty {
                    ContentUnavailableView("No saved rides",systemImage:"motorcycle",description:Text("Start a ride from Home to record your first trip."))
                }
                ForEach(nav.garage.rides) { ride in
                    NavigationLink {
                        RideDetails(ride:ride)
                    } label: {
                        VStack(alignment:.leading,spacing:7) {
                            Text(ride.name).font(.headline)
                            Text(ride.start.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                            Text(km(ride.metres) + "  ·  " + clock(ride.duration)).foregroundStyle(Color.signal)
                        }
                    }
                }.onDelete { nav.garage.rides.remove(atOffsets:$0); nav.save() }
            }.navigationTitle("Rides").toolbar { EditButton() }
        }
    }
}
struct RideDetails: View {
    let ride:Ride
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if ride.points.count > 1 {
                    Map {
                        MapPolyline(coordinates:ride.points.map(\.coordinate)).stroke(Color.electric,lineWidth:5)
                        if let p = ride.points.first { Marker("Start",coordinate:p.coordinate).tint(.green) }
                        if let p = ride.points.last { Marker("Finish",coordinate:p.coordinate) }
                    }.frame(height:270).clipShape(RoundedRectangle(cornerRadius:22))
                    Text("Speed · km/h").bold()
                    Chart(ride.points,id:\.date) { p in
                        LineMark(x:.value("Time",p.date),y:.value("Speed",p.speed)).foregroundStyle(Color.signal)
                    }.frame(height:160)
                } else { Text("Too few GPS samples for a track.") }
                VStack(spacing:14) {
                    LabeledContent("Distance",value:km(ride.metres))
                    LabeledContent("Duration",value:clock(ride.duration))
                    LabeledContent("Moving time",value:clock(ride.moving))
                    LabeledContent("Average speed",value:"\(Int(ride.average)) km/h")
                    LabeledContent("Peak speed",value:"\(Int(ride.peak)) km/h")
                }.panel()
            }.padding()
        }.navigationTitle(ride.name)
    }
}

import AVKit
import Network
import SwiftUI
import WebKit

@main
struct TenApp: App {
    @StateObject private var radio = Radio()
    @StateObject private var net = NetWatch()

    var body: some Scene {
        WindowGroup {
            TabView {
                RadioView()
                    .tabItem { Label("10 FM", systemImage: "radio") }
                TVView()
                    .tabItem { Label("10 TV", systemImage: "tv") }
                PCView()
                    .tabItem { Label(T("Kompiuteris", "Computer", "Компьютер"), systemImage: "desktopcomputer") }
            }
            .environmentObject(radio)
            .environmentObject(net)
            .preferredColorScheme(.dark)
        }
    }
}

/// Knows whether the phone is on mobile data (or Low Data Mode), to save the person's internet.
final class NetWatch: ObservableObject {
    @Published var expensive = false
    @Published var online = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] p in
            DispatchQueue.main.async {
                self?.expensive = p.isExpensive || p.isConstrained
                self?.online = p.status == .satisfied
            }
        }
        monitor.start(queue: DispatchQueue(label: "net"))
    }
}

// MARK: - 10 TV

/// What is on 10 TV, from /status.json.
struct TVStatus: Decodable {
    struct Show: Decodable { var start: String?; var title: String? }
    var broadcasting: Bool?
    var now_playing: String?
    var video: String?
    var station_name: String?
    var viewers: Int?
    var breaking: String?
    var epg: [Show]?

    var title: String {
        if let n = now_playing, !n.isEmpty { return n }
        if let v = video, !v.isEmpty { return v }
        return station_name ?? "10 TV"
    }
}

@MainActor
final class TV: ObservableObject {
    static let base = URL(string: "https://desktop-vo10fn0.tailca3915.ts.net:8443")!
    static let stream = base.appendingPathComponent("live.m3u8")

    @Published var status: TVStatus?
    @Published var reachable = true
    @Published var player: AVPlayer?

    func refresh() async {
        var req = URLRequest(url: TV.base.appendingPathComponent("status.json"))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 8
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            status = try JSONDecoder().decode(TVStatus.self, from: data)
            reachable = true
        } catch {
            reachable = false
        }
    }

    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let p = AVPlayer(url: TV.stream)
        p.play()
        player = p
    }

    func stop() {
        player?.pause()
        player = nil
    }
}

struct TVView: View {
    @EnvironmentObject var radio: Radio
    @EnvironmentObject var net: NetWatch
    @StateObject private var tv = TV()
    @AppStorage("saver") private var saver = true
    @State private var askData = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    screen
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tv.status?.title ?? "10 TV").font(.title2.bold())
                        Text(stateLine).foregroundStyle(.secondary)
                    }
                    if let b = tv.status?.breaking, !b.isEmpty {
                        Text(T("SKUBIAI: \(b)", "BREAKING: \(b)", "СРОЧНО: \(b)")).bold().foregroundStyle(.white)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(T("PROGRAMA", "SCHEDULE", "ПРОГРАММА")).font(.caption.bold()).foregroundStyle(.blue)
                        let epg = tv.status?.epg ?? []
                        if epg.isEmpty { Text("—").foregroundStyle(.secondary) }
                        ForEach(Array(epg.enumerated()), id: \.offset) { _, s in
                            HStack(spacing: 14) {
                                Text(s.start ?? "").monospacedDigit().foregroundStyle(.secondary)
                                Text(s.title ?? "")
                            }
                        }
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Text(T("Žinios: 7, 10, 12, 14 ir 18 val. 10 TV sunaudoja apie 1 GB per valandą, todėl išėjus iš programėlės transliacija sustoja.", "News at 7, 10, 12, 14 and 18. 10 TV uses about 1 GB per hour, so the stream stops when you leave the app.", "Новости в 7, 10, 12, 14 и 18 ч. 10 TV тратит около 1 ГБ в час, поэтому трансляция останавливается, когда ты выходишь из приложения."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("10 TV")
        }
        .navigationViewStyle(.stack)
        .task {
            // light refresh while this tab is open: every 20 s, or 40 s on mobile data
            while !Task.isCancelled {
                await tv.refresh()
                try? await Task.sleep(nanoseconds: UInt64((saver && net.expensive ? 40 : 20) * 1_000_000_000))
            }
        }
        .onDisappear { tv.stop() }
        .onChange(of: phase) { p in if p != .active { tv.stop() } }
        .alert(T("Žiūrėti per mobilųjį internetą?", "Watch over mobile data?", "Смотреть через мобильный интернет?"), isPresented: $askData) {
            Button(T("Žiūrėti", "Watch", "Смотреть")) { start() }
            Button(T("Klausyti 10 FM", "Listen to 10 FM", "Слушать 10 FM")) { if !radio.playing { radio.toggle() } }
            Button(T("Ne", "No", "Нет"), role: .cancel) {}
        } message: {
            Text(T("10 TV sunaudoja apie 1 GB per valandą. 10 FM – apie 60 MB.", "10 TV uses about 1 GB per hour. 10 FM about 60 MB.", "10 TV тратит около 1 ГБ в час. 10 FM – около 60 МБ."))
        }
    }

    private var stateLine: String {
        guard tv.reachable, let s = tv.status else { return T("Nepavyko prisijungti: TV veikia namų kompiuteryje", "Could not connect: the TV runs on the home computer", "Не удалось подключиться: ТВ работает на домашнем компьютере") }
        return s.broadcasting == true ? T("● Tiesiogiai · žiūri \(s.viewers ?? 0)", "● Live · \(s.viewers ?? 0) watching", "● В эфире · смотрят \(s.viewers ?? 0)") : T("Šiuo metu netransliuoja", "Not broadcasting right now", "Сейчас не транслируется")
    }

    @ViewBuilder private var screen: some View {
        ZStack {
            if let p = tv.player {
                VideoPlayer(player: p)
            } else {
                LinearGradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.19), .black], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 10) {
                    Button { askOrStart() } label: {
                        Image(systemName: "play.fill").font(.system(size: 30, weight: .bold))
                            .frame(width: 72, height: 72).background(.ultraThinMaterial, in: Circle())
                    }
                    .foregroundStyle(.white)
                    Text(T("Paspausk, kad žiūrėtum 10 TV\n~1 GB per valandą", "Tap to watch 10 TV\n~1 GB per hour", "Нажми, чтобы смотреть 10 TV\n~1 ГБ в час"))
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if tv.player != nil {
                Button { tv.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                        .padding(9).background(.ultraThinMaterial, in: Circle())
                }
                .foregroundStyle(.white).padding(8)
            }
        }
    }

    private func askOrStart() {
        if saver && net.expensive { askData = true } else { start() }
    }

    private func start() {
        if radio.playing { radio.stop() } // never both at once
        tv.play()
    }
}

// MARK: - Control Center

struct PCView: View {
    @AppStorage("pc") private var address = "http://desktop-vo10fn0.tailca3915.ts.net:8650"
    @AppStorage("saver") private var saver = true
    @State private var editing = false
    @State private var failed = false
    @State private var reload = 0

    var body: some View {
        NavigationView {
            ZStack {
                Color(white: 0.04).ignoresSafeArea()
                if failed {
                    VStack(spacing: 16) {
                        Image(systemName: "desktopcomputer").font(.system(size: 54)).foregroundStyle(.green)
                        Text(T("Nepavyko prisijungti prie Control Center.\n\nĮjunk Tailscale telefone arba prisijunk prie namų Wi-Fi. Kompiuteris turi būti įjungtas.", "Could not connect to Control Center.\n\nTurn on Tailscale on the phone or join the home Wi-Fi. The computer must be on.", "Не удалось подключиться к Control Center.\n\nВключи Tailscale на телефоне или подключись к домашнему Wi-Fi. Компьютер должен быть включён."))
                            .multilineTextAlignment(.center)
                        Button(T("Bandyti dar kartą", "Try again", "Попробовать ещё раз")) { failed = false; reload += 1 }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(32)
                } else if let url = URL(string: address) {
                    WebView(url: url, failed: $failed).id(reload)
                }
            }
            .navigationTitle(T("Kompiuteris", "Computer", "Компьютер"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { editing = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $editing) { settings }
        }
        .navigationViewStyle(.stack)
    }

    private var settings: some View {
        NavigationView {
            Form {
                Section(header: Text(T("Control Center adresas", "Control Center address", "Адрес Control Center"))) {
                    TextField("http://…:8650", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section(footer: Text(T("Per mobilųjį internetą: klausia prieš paleidžiant TV ir rečiau atnaujina informaciją.", "On mobile data: asks before starting the TV and updates less often.", "В мобильном интернете: спрашивает перед запуском ТВ и реже обновляет данные."))) {
                    Toggle(T("Taupyti internetą", "Save mobile data", "Экономить интернет"), isOn: $saver)
                }
            }
            .navigationTitle(T("Nustatymai", "Settings", "Настройки"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(T("Gerai", "OK", "OK")) { editing = false; failed = false; reload += 1 } } }
        }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(failed: $failed) }

    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.isOpaque = false
        w.backgroundColor = .black
        w.navigationDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        w.load(URLRequest(url: url, timeoutInterval: 10))
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var failed: Bool
        init(failed: Binding<Bool>) { _failed = failed }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failed = true }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {}
    }
}

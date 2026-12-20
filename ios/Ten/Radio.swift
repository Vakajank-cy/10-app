import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// What is on air right now, read from the station's /api/now page.
struct Station: Decodable {
    struct Now: Decodable {
        var type: String?
        var title: String?
        var artist: String?
        var started: Double?
        var duration: Double?
    }
    struct News: Decodable { var at: Double? }
    struct Song: Decodable { var title: String?; var artist: String? }
    struct Votes: Decodable { var up: Int?; var down: Int? }
    struct Top: Decodable { var title: String?; var score: Int? }
    struct Played: Decodable {
        var title: String?
        var artist: String?
        var at: Double?
        var name: String {
            let t = title ?? ""
            if let a = artist, !a.isEmpty { return "\(a) – \(t)" }
            return t
        }
        var time: Date { Date(timeIntervalSince1970: (at ?? 0) / 1000) }
    }

    var onAir: Bool?
    var now: Now?
    var listeners: Int?
    var live: Bool?
    var nextNews: News?
    var upNext: Song?
    var votes: Votes?
    var top: [Top]?
    var history: [Played]?

    var songKey: String { (now?.artist ?? "") + "|" + (now?.title ?? "") }

    var kind: String { live == true ? "live" : (now?.type ?? "") }

    var headline: String {
        switch kind {
        case "news": return T("Žinios", "News", "Новости")
        case "live": return T("Tiesioginis eteris", "Live on air", "Прямой эфир")
        case "dj": return T("Kalba vedėjas", "The presenter is talking", "Говорит ведущий")
        case "id": return T("Jūs klausotės 10 FM", "You are listening to 10 FM", "Вы слушаете 10 FM")
        default:
            let t = now?.title ?? ""
            return t.isEmpty ? "10 FM" : t
        }
    }

    var subline: String {
        if kind == "song", let a = now?.artist, !a.isEmpty { return a }
        return "10 FM"
    }

    var upNextText: String? {
        guard let t = upNext?.title, !t.isEmpty else { return nil }
        if let a = upNext?.artist, !a.isEmpty { return "\(a) – \(t)" }
        return t
    }

    var startedAt: Date? { (now?.started ?? 0) > 0 ? Date(timeIntervalSince1970: now!.started! / 1000) : nil }
    var newsAt: Date? { (nextNews?.at ?? 0) > 0 ? Date(timeIntervalSince1970: nextNews!.at! / 1000) : nil }
}

@MainActor
final class Radio: ObservableObject {
    static let base = URL(string: "https://desktop-vo10fn0.tailca3915.ts.net")!
    static let stream = base.appendingPathComponent("stream")

    @Published var station: Station?
    @Published var reachable = true
    @Published var playing = false
    @Published var connecting = false

    private var player: AVPlayer?
    private var statusObs: NSKeyValueObservation?
    private var timer: Timer?
    private var retries = 0

    init() {
        setupRemote()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                // after a phone call: carry on if we were playing
                if type == .ended, self?.playing == true { self?.start() }
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.stop() } // headphones unplugged
        }
        timer = Timer.scheduledTimer(withTimeInterval: 12, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
        Task { await refresh() }
    }

    func toggle() { playing ? stop() : start() }

    // MARK: sleep timer
    @Published var sleepAt: Date?
    private var sleepTimer: Timer?

    func setSleep(minutes: Int) {
        sleepTimer?.invalidate()
        guard minutes > 0 else { sleepAt = nil; return }
        sleepAt = Date().addingTimeInterval(Double(minutes * 60))
        if !playing { start() }
        sleepTimer = Timer.scheduledTimer(withTimeInterval: Double(minutes * 60), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stop(); self?.sleepAt = nil }
        }
    }

    // MARK: likes
    @Published var votedFor = UserDefaults.standard.string(forKey: "votedFor") ?? ""

    func vote(_ like: Bool) async {
        guard let s = station, s.kind == "song", s.songKey != votedFor else { return }
        votedFor = s.songKey
        UserDefaults.standard.set(votedFor, forKey: "votedFor")
        _ = await post("api/vote", ["up": like])
        await refresh()
    }

    // MARK: requests
    /// Returns the HTTP status code, or -1 without a connection.
    func sendRequest(name: String, song: String, text: String) async -> Int {
        await post("api/request", ["name": name, "song": song, "text": text])
    }

    private func post(_ path: String, _ body: [String: Any]) async -> Int {
        var req = URLRequest(url: Radio.base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode ?? -1
        } catch { return -1 }
    }

    var shareText: String {
        var t = T("Klausyk 10 FM 📻\n", "Listen to 10 FM 📻\n", "Слушай 10 FM 📻\n")
        if let s = station, s.kind == "song" { t += T("Dabar groja: ", "Now playing: ", "Сейчас играет: ") + "\(s.subline == "10 FM" ? "" : s.subline + " – ")\(s.headline)\n" }
        return t + Radio.base.absoluteString + "/"
    }

    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        // a fresh item every time, so it always starts at "now" of the live stream
        let item = AVPlayerItem(url: Radio.stream)
        item.preferredForwardBufferDuration = 4
        statusObs = item.observe(\.status) { [weak self] it, _ in
            Task { @MainActor in
                guard let self else { return }
                if it.status == .readyToPlay { self.connecting = false; self.retries = 0 }
                if it.status == .failed { self.retry() }
            }
        }
        NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.retry() }
        }
        player = AVPlayer(playerItem: item)
        player?.automaticallyWaitsToMinimizeStalling = true
        player?.play()
        playing = true
        connecting = true
        updateNowPlaying()
    }

    func stop() {
        player?.pause()
        player = nil
        statusObs = nil
        playing = false
        connecting = false
        sleepTimer?.invalidate()
        sleepAt = nil
        updateNowPlaying()
    }

    private func retry() {
        guard playing, retries < 5 else { stop(); return }
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(retries * 3)) { [weak self] in
            Task { @MainActor in if self?.playing == true { self?.start() } }
        }
    }

    func refresh() async {
        var req = URLRequest(url: Radio.base.appendingPathComponent("api/now"))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 8
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            station = try JSONDecoder().decode(Station.self, from: data)
            reachable = true
        } catch {
            reachable = false
        }
        updateNowPlaying()
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.start() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.stop() }; return .success }
        c.stopCommand.addTarget { [weak self] _ in Task { @MainActor in self?.stop() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.nextTrackCommand.isEnabled = false
        c.previousTrackCommand.isEnabled = false
    }

    private lazy var artwork: MPMediaItemArtwork? = {
        guard let img = UIImage(named: "Cover") else { return nil }
        return MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }()

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: station?.headline ?? "10 FM",
            MPMediaItemPropertyArtist: station?.subline ?? "10 FM",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        if let a = artwork { info[MPMediaItemPropertyArtwork] = a }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}


/// The phone's language: Lithuanian, Russian (also for Ukrainian and Belarusian) or English.
let appLang: String = {
    let l = (Locale.preferredLanguages.first ?? "en").lowercased()
    if l.hasPrefix("lt") { return "lt" }
    if l.hasPrefix("ru") || l.hasPrefix("uk") || l.hasPrefix("be") { return "ru" }
    return "en"
}()

func T(_ lt: String, _ en: String, _ ru: String) -> String {
    switch appLang {
    case "lt": return lt
    case "ru": return ru
    default: return en
    }
}

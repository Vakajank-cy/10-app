import SwiftUI


private let orange = Color(red: 1, green: 0.62, blue: 0.04)
private let rust = Color(red: 0.6, green: 0.17, blue: 0.07)
private let card = Color(white: 0.11)

struct RadioView: View {
    @EnvironmentObject var radio: Radio
    @Environment(\.openURL) private var openURL
    @AppStorage("name") private var reqName = ""
    @State private var reqSong = ""
    @State private var reqText = ""
    @State private var reqStatus: (String, Bool)?
    @State private var sending = false
    @State private var showAll = false
    @State private var sharing = false

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    ZStack {
                        badge
                        HStack {
                            Spacer()
                            Button { sharing = true } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                                    .padding(10).background(card, in: Circle())
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                    .padding(.top, 24)
                    cover.padding(.top, 28)
                    Text(radio.station?.headline ?? "10 FM")
                        .font(.system(size: 26, weight: .bold))
                        .multilineTextAlignment(.center).lineLimit(2)
                        .padding(.top, 30)
                    Text(subtitle)
                        .font(.system(size: 17)).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.top, 6)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in progress(at: ctx.date) }
                        .padding(.top, 22)
                    HStack(spacing: 28) {
                        voteButton(false)
                        playButton
                        voteButton(true)
                    }
                    .padding(.top, 10)
                    likesLine.padding(.top, 10)
                    sleepRow.padding(.top, 16)
                    info.padding(.top, 26)
                    requestCard
                    topCard
                    historyCard
                    Button { openURL(Radio.base) } label: {
                        Text(T("Užsakyti dainą · TOP · svetainė", "Request a song · TOP · website", "Заказать песню · ТОП · сайт"))
                            .font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 22).padding(.vertical, 13)
                            .background(card, in: Capsule())
                    }
                    .foregroundStyle(.primary).padding(.top, 22).padding(.bottom, 30)
                }
                .padding(.horizontal, 24)
            }
        }
        .sheet(isPresented: $sharing) { ShareSheet(text: radio.shareText) }
    }

    // MARK: likes
    private func voteButton(_ like: Bool) -> some View {
        let s = radio.station
        let song = radio.reachable && s?.kind == "song"
        let voted = song && s?.songKey == radio.votedFor
        return Button { Task { await radio.vote(like) } } label: {
            Text(like ? "❤️" : "👎").font(.system(size: 24))
                .frame(width: 62, height: 62)
                .background(card, in: Circle())
                .overlay(Circle().stroke(Color.red.opacity(voted ? 0.8 : 0), lineWidth: 2))
        }
        .disabled(!song || voted)
        .opacity(song ? 1 : 0.35)
        .accessibilityLabel(like ? T("Patinka", "Like", "Нравится") : T("Nepatinka", "Dislike", "Не нравится"))
    }

    @ViewBuilder private var likesLine: some View {
        if let s = radio.station, radio.reachable, s.kind == "song" {
            Text(s.songKey == radio.votedFor ? T("Ačiū už balsą!  ❤️ \(s.votes?.up ?? 0) · 👎 \(s.votes?.down ?? 0)", "Thanks for voting!  ❤️ \(s.votes?.up ?? 0) · 👎 \(s.votes?.down ?? 0)", "Спасибо за голос!  ❤️ \(s.votes?.up ?? 0) · 👎 \(s.votes?.down ?? 0)")
                                              : "❤️ \(s.votes?.up ?? 0)   ·   👎 \(s.votes?.down ?? 0)")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: sleep timer
    private var sleepRow: some View {
        HStack(spacing: 6) {
            Text(T("🌙 Išjungti po", "🌙 Stop after", "🌙 Выключить через")).font(.footnote).foregroundStyle(.secondary)
            if let at = radio.sleepAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let rest = max(0, Int(at.timeIntervalSince(ctx.date)))
                    chip(String(format: "⏱ %d:%02d  ✕", rest / 60, rest % 60), on: true) { radio.setSleep(minutes: 0) }
                }
            } else {
                ForEach([15, 30, 60], id: \.self) { m in chip("\(m) min", on: false) { radio.setSleep(minutes: m) } }
            }
        }
    }

    private func chip(_ t: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 13, weight: .medium)).monospacedDigit()
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(on ? orange : card, in: Capsule())
                .foregroundStyle(on ? Color.black : Color.primary)
        }
    }

    // MARK: request a song / message
    private var requestCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            section(T("Užsakyk dainą ar parašyk", "Request a song or write to us", "Закажи песню или напиши"))
            VStack(spacing: 10) {
                field(T("Tavo vardas (nebūtina)", "Your name (optional)", "Твоё имя (необязательно)"), $reqName)
                field(T("Daina (atlikėjas – pavadinimas)", "Song (artist – title)", "Песня (исполнитель – название)"), $reqSong)
                field(T("Žinutė ar linkėjimas eteryje", "Message or shout-out on air", "Сообщение или привет в эфире"), $reqText)
                Button { send() } label: {
                    Text(sending ? T("Siunčiama…", "Sending…", "Отправка…") : T("Siųsti į radiją", "Send to the radio", "Отправить на радио"))
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(LinearGradient(colors: [orange, .red], startPoint: .leading, endPoint: .trailing),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(sending)
                if let st = reqStatus {
                    Text(st.0).font(.footnote).foregroundStyle(st.1 ? Color.green : Color.secondary)
                }
            }
            .padding(16)
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.top, 30)
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField(hint, text: text)
            .padding(12)
            .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func send() {
        let song = reqSong.trimmingCharacters(in: .whitespaces)
        let text = reqText.trimmingCharacters(in: .whitespaces)
        guard !song.isEmpty || !text.isEmpty else { reqStatus = (T("Įrašyk dainą arba žinutę", "Type a song or a message", "Напиши песню или сообщение"), false); return }
        sending = true
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            let code = await radio.sendRequest(name: String(reqName.prefix(40)), song: String(song.prefix(100)), text: String(text.prefix(300)))
            sending = false
            switch code {
            case 200: reqSong = ""; reqText = ""; reqStatus = ("Išsiųsta! Vedėjas pamatys tavo žinutę 🎙️", true)
            case 429: reqStatus = (T("Palauk minutę ir siųsk dar kartą", "Wait a minute and send again", "Подожди минуту и отправь ещё раз"), false)
            default: reqStatus = (T("Nepavyko išsiųsti – radijas nepasiekiamas", "Could not send – the radio cannot be reached", "Не удалось отправить – радио недоступно"), false)
            }
        }
    }

    // MARK: TOP and history
    private var topCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            section(T("🔥 Šiandienos TOP", "🔥 Today's TOP", "🔥 ТОП дня"))
            VStack(spacing: 0) {
                let top = radio.station?.top ?? []
                if top.isEmpty {
                    listRow(nil, T("Dar niekas nebalsavo – būk pirmas ❤️", "Nobody has voted yet – be the first ❤️", "Никто ещё не голосовал – будь первым ❤️"), dim: true)
                } else {
                    ForEach(Array(top.enumerated()), id: \.offset) { i, t in
                        listRow("\(i + 1).", t.title ?? "", accent: true)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.top, 30)
    }

    private var historyCard: some View {
        let all = radio.station?.history ?? []
        let shown = showAll ? all : Array(all.prefix(8))
        let f: DateFormatter = { let d = DateFormatter(); d.dateFormat = "HH:mm"; return d }()
        return VStack(alignment: .leading, spacing: 10) {
            section(T("Neseniai grojo", "Recently played", "Недавно звучало"))
            VStack(spacing: 0) {
                if shown.isEmpty { listRow(nil, T("Istorija atsiras, kai prasidės dainos", "The history appears when songs start", "История появится, когда начнутся песни"), dim: true) }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, h in
                    listRow(f.string(from: h.time), h.name)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if all.count > 8 {
                Button(showAll ? T("Rodyti mažiau", "Show less", "Показать меньше") : T("Rodyti visas (\(all.count))", "Show all (\(all.count))", "Показать все (\(all.count))")) { showAll.toggle() }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(orange)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 30)
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.system(size: 19, weight: .bold)).padding(.leading, 4)
    }

    private func listRow(_ lead: String?, _ text: String, accent: Bool = false, dim: Bool = false) -> some View {
        HStack(spacing: 10) {
            if let lead { Text(lead).font(.footnote.monospacedDigit()).foregroundStyle(accent ? orange : .secondary).frame(width: 44, alignment: .leading) }
            Text(text).font(.system(size: 15)).lineLimit(1).foregroundStyle(dim ? Color.secondary : Color.primary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }

    private var subtitle: String {
        if radio.connecting { return T("Jungiamasi…", "Connecting…", "Подключение…") }
        if !radio.reachable { return T("Radijas šiuo metu nepasiekiamas", "The radio cannot be reached right now", "Радио сейчас недоступно") }
        return radio.station?.subline ?? T("Jungiamasi…", "Connecting…", "Подключение…")
    }

    private var badge: some View {
        let on = radio.reachable && (radio.station?.onAir ?? false)
        let text = !radio.reachable ? T("○ NEPASIEKIAMA", "○ OFFLINE", "○ НЕДОСТУПНО") : (on ? T("● ETERYJE", "● ON AIR", "● В ЭФИРЕ") : T("○ NETRANSLIUOJA", "○ OFF AIR", "○ НЕ В ЭФИРЕ"))
        let color: Color = on ? .red : .gray
        return Text(text).font(.system(size: 12, weight: .bold)).tracking(1)
            .foregroundStyle(color)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(color.opacity(0.18), in: Capsule())
    }

    private var cover: some View {
        RoundedRectangle(cornerRadius: 44, style: .continuous)
            .fill(LinearGradient(colors: [orange, rust], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 220, height: 220)
            .overlay {
                VStack(spacing: 0) {
                    Text("10").font(.system(size: 104, weight: .heavy))
                    Text("FM").font(.system(size: 24, weight: .bold)).tracking(6).opacity(0.9)
                }
                .foregroundStyle(.white)
            }
            .shadow(color: orange.opacity(radio.playing ? 0.45 : 0.15), radius: 30, y: 10)
            .scaleEffect(radio.playing ? 1 : 0.94)
            .animation(.spring(response: 0.5, dampingFraction: 0.75), value: radio.playing)
    }

    @ViewBuilder
    private func progress(at now: Date) -> some View {
        if let s = radio.station, s.kind == "song", let start = s.startedAt, let d = s.now?.duration, d > 0 {
            let pos = now.timeIntervalSince(start)
            let rest = max(0, Int(d - pos))
            VStack(spacing: 6) {
                ProgressView(value: min(1, max(0, pos / d))).tint(orange)
                Text(String(format: "-%d:%02d", rest / 60, rest % 60))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            Color.clear.frame(height: 24)
        }
    }

    private var playButton: some View {
        Button { radio.toggle() } label: {
            ZStack {
                Circle().fill(Color(white: 0.96)).frame(width: 84, height: 84)
                if radio.connecting {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: radio.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold)).foregroundStyle(.black)
                        .offset(x: radio.playing ? 0 : 3)
                }
            }
        }
        .accessibilityLabel(radio.playing ? T("Sustabdyti", "Pause", "Пауза") : T("Groti", "Play", "Играть"))
    }

    @ViewBuilder
    private var info: some View {
        if let s = radio.station, radio.reachable {
            VStack(alignment: .leading, spacing: 10) {
                if let n = s.upNextText { row(T("Toliau:", "Next:", "Далее:"), n) }
                if let at = s.newsAt { row(T("Žinios:", "News:", "Новости:"), newsText(at)) }
                Text(T("Dabar klauso: \(s.listeners ?? 0)", "Listening now: \(s.listeners ?? 0)", "Сейчас слушают: \(s.listeners ?? 0)")).foregroundStyle(.secondary)
            }
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(2)
        }
    }

    private func newsText(_ at: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let min = Int(at.timeIntervalSinceNow / 60) + 1
        return f.string(from: at) + (min > 0 && min <= 60 ? T("  (po \(min) min)", "  (in \(min) min)", "  (через \(min) мин)") : "")
    }
}

/// The iOS share sheet (ShareLink needs iOS 16, this works on iOS 15).
struct ShareSheet: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

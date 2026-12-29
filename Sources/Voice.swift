import SwiftUI
import AVFoundation
import Combine

private let audioInterruptions: AnyPublisher<Bool, Never> = {
    let center = NotificationCenter.default
    #if compiler(>=6.4)
    if #available(iOS 27, *) {
        let began = center.publisher(for: AVAudioSession.didBecomeInactiveNotification)
            .compactMap { $0.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext }
            .filter { $0.source == .system }.map { _ in true }
        let ended = center.publisher(for: AVAudioSession.resumptionRecommendationNotification)
            .compactMap { $0.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext }
            .filter { $0.recommendation == .shouldResume }.map { _ in false }
        return began.merge(with: ended).receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }
    #endif
    return center.publisher(for: AVAudioSession.interruptionNotification)
        .compactMap { notification -> Bool? in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return nil }
            if raw == AVAudioSession.InterruptionType.began.rawValue { return true }
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            return AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) ? false : nil
        }.receive(on: DispatchQueue.main).eraseToAnyPublisher()
}()

@main struct TinyVoice: App {
    init() {
        #if DEBUG
        let defaults = UserDefaults.standard
        // The Mac sync tool reads the persisted plist, which omits SwiftUI defaults.
        if defaults.object(forKey: "terms") == nil { defaults.set(initialTerms, forKey: "terms") }
        if let incoming = ProcessInfo.processInfo.environment["TINYVOICE_IMPORT_TERMS"] {
            let current = defaults.string(forKey: "terms") ?? initialTerms
            var seen = Set(vocabularyEntries(current).map { $0.lowercased() })
            let additions = vocabularyEntries(incoming).filter { seen.insert($0.lowercased()).inserted }
                .map { $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }
            let updated = [current, additions.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: "\n")
            if updated != current { defaults.set(updated, forKey: "terms") }
        }
        #endif
    }

    var body: some Scene { WindowGroup { Dictation() } }
}

let initialTerms = #"GitLab pipeline "merge request" YouTrack Kubernetes Docker ClickHouse Postgres Telegram GitHub Redis Swift Xcode Safari Python Google"#
private struct VoiceBackground: View {
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let colors: [Color] = scheme == .dark
            ? [Color(red: 0.079, green: 0.066, blue: 0.145), Color(red: 0.103, green: 0.081, blue: 0.205)]
            : [Color(red: 0.96, green: 0.96, blue: 0.99), Color(red: 0.92, green: 0.92, blue: 0.98)]
        LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }
}

private struct SettingsIcon: View {
    let name: String
    let tint: Color
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(tint.gradient, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.7))
            .accessibilityHidden(true)
    }
}

private struct SettingsCard<Content: View>: View {
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(scheme == .dark ? 0.065 : 0.82), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.3 : 0.055), lineWidth: 1))
    }
}

private struct PhraseLayout: Layout {
    private func arrange(_ views: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        let proposal = ProposedViewSize(width: width, height: nil)
        for view in views {
            let size = view.sizeThatFits(proposal)
            if x > 0 && x + size.width > width {
                y += rowHeight + 8
                x = 0
                rowHeight = 0
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading, proposal: proposal)
            }
            x += size.width + 6
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: arrange(subviews, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }
}

private struct MicrophoneArt: View {
    let enabled: Bool
    let waiting: Bool
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let color = waiting ? Color.orange : Color.indigo
        ZStack {
            Canvas { context, size in
                let heights: [CGFloat] = [32, 54, 25, 16, 29, 48, 69, 45, 28, 17, 24, 36, 22, 14, 8, 12, 6]
                let step = (size.width / 2 - 68) / CGFloat(heights.count)
                guard step > 2 else { return }
                for (i, h) in heights.enumerated() {
                    let distance = 67 + step * CGFloat(i)
                    let opacity = (enabled ? 1 : 0.76) * (1 - Double(i) / Double(heights.count + 3))
                    for side: CGFloat in [-1, 1] {
                        let rect = CGRect(x: size.width / 2 + side * distance - 1.5, y: (size.height - h) / 2, width: 3, height: h)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color.opacity(opacity)))
                    }
                }
            }.frame(maxWidth: 356)
            Circle().fill(color.opacity(0.08)).frame(width: 130)
            Circle().fill(color.opacity(0.14)).frame(width: 108)
            Circle()
                .fill(LinearGradient(colors: waiting ? [.orange, .orange] :
                        [Color(red: 0.54, green: 0.50, blue: 1), Color(red: 0.31, green: 0.26, blue: 0.85)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 1))
                .frame(width: 88)
                .shadow(color: color.opacity(scheme == .dark ? 0.35 : 0.2), radius: 16, y: 5)
            Image(systemName: waiting ? "pause.fill" : enabled ? "waveform" : "mic.fill")
                .font(.system(size: 39, weight: .medium)).foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
        }.frame(height: 130).accessibilityHidden(true)
    }
}

struct Dictation: View {
    @AppStorage("terms") var terms = initialTerms
    @AppStorage("weight") var weight = 1.3
    @State private var recorder: AVAudioRecorder?
    @State private var samples = [Float]()
    @State private var results = [String]()
    @State private var busy = false
    @State private var message = ""
    @State private var source = ""
    @State private var engine = Engine()
    @StateObject private var service = Service()
    @State private var trial = ""
    @FocusState private var editing: Bool
    @FocusState private var vocabularyFocused: Bool
    @Environment(\.scenePhase) var phase
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("speech.wav")
    @Environment(\.colorScheme) private var scheme
    @State private var showSetup = false
    @State private var editingVocabulary = false
    private enum Page: Hashable { case vocabulary, comparison }
    private var accent: Color {
        scheme == .dark ? Color(red: 0.68, green: 0.66, blue: 1) : .indigo
    }
    private var count: Int { vocabularyEntries(terms).count }
    private var wordCount: String {
        switch (count % 100, count % 10) {
        case (11...14, _): return "\(count) фраз"
        case (_, 1): return "\(count) фраза"
        case (_, 2...4): return "\(count) фразы"
        default: return "\(count) фраз"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    microphone
                    SettingsCard {
                        link("Словарь", "book.closed.fill", .indigo, .vocabulary, detail: wordCount)
                        Divider().padding(.leading, 42)
                        weightPicker
                    }
                    SettingsCard {
                        HStack(spacing: 12) {
                            SettingsIcon(name: "keyboard.fill", tint: .blue)
                            TextField("Проверить ввод здесь", text: $trial,
                                      prompt: Text("Проверить ввод здесь").foregroundColor(.secondary), axis: .vertical)
                                .lineLimit(1...4).focused($editing)
                                .accessibilityIdentifier("trialInput")
                        }.padding(.vertical, 13)
                        Divider().padding(.leading, 42)
                        link("Сравнить распознавание", "waveform", .purple, .comparison)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 28)
            }
            .background(VoiceBackground())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("TinyVoice").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Как добавить клавиатуру", systemImage: "questionmark") {
                        editing = false
                        showSetup = true
                    }
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { editing = false } }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .vocabulary: vocabulary
                case .comparison: comparison
                }
            }
            .sheet(isPresented: $showSetup) { setup }
        }
        .tint(accent)
        .onChange(of: phase) { _, value in
            if value == .background { finish() }
            if value == .active { service.resumeIfPossible() }
        }
        .onReceive(audioInterruptions) { began in
            if began { finish(); service.interrupt() }
            else { service.resumeIfPossible() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in service.pauseInput() }
    }

    private var microphone: some View {
        VStack(spacing: 0) {
            MicrophoneArt(enabled: service.running, waiting: service.waiting)
            Text(service.waiting ? "Диктовка приостановлена" : service.running ? "Микрофон включён" : "Микрофон выключен")
                .font(.title2.bold()).padding(.top, 16)
            Label("Русский  ·  На устройстве", systemImage: "lock.fill")
                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 6)
            Button {
                editing = false
                if service.enabled { service.stop() }
                else { Task { await service.start(engine) } }
            } label: {
                Label(service.waiting ? "Отменить автовключение" : service.running ? "Выключить микрофон" : "Включить без таймера",
                      systemImage: service.enabled ? "stop.fill" : "power")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .tint(service.enabled ? Color(red: 0.80, green: 0.19, blue: 0.30) : Color(red: 0.36, green: 0.34, blue: 0.88))
            .disabled(recorder != nil || busy || service.starting)
            .padding(.top, 22)
            Text(service.waiting
                 ? "Когда микрофон освободится, TinyVoice попробует включить его снова."
                 : service.running
                 ? "Выберите клавиатуру TinyVoice и нажмите «Диктовать». Между записями звук не сохраняется."
                 : "Микрофон останется включённым при блокировке. Звук между диктовками не сохраняется.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6).padding(.top, 12)
            if !service.note.isEmpty {
                Text(service.note).font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }
        }.multilineTextAlignment(.center)
    }

    private func link(_ title: String, _ symbol: String, _ tint: Color, _ page: Page, detail: String? = nil) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                SettingsIcon(name: symbol, tint: tint)
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 0)
                if let detail { Text(detail).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
            }.padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var weightPicker: some View {
        let title = HStack(spacing: 12) {
            SettingsIcon(name: "slider.horizontal.3", tint: .pink)
            Text("Вес подсказок")
        }
        let picker = Picker("Вес подсказок", selection: $weight) {
            Text("1,3").tag(1.3)
            Text("2").tag(2.0)
            Text("3").tag(3.0)
        }.pickerStyle(.segmented)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize()
                Spacer(minLength: 0)
                picker.frame(width: 136)
            }
            VStack(alignment: .leading, spacing: 10) {
                title
                picker
            }
        }.padding(.vertical, 12)
    }

    private var vocabulary: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Подсказки").font(.headline)
                    Spacer()
                    Text("\(count) из 64").foregroundStyle(count > 64 ? Color.orange : .secondary).monospacedDigit()
                }.padding(.horizontal, 6)
                if editingVocabulary {
                    SettingsCard {
                        TextField("Слова и названия", text: $terms, axis: .vertical)
                            .lineLimit(8...).focused($vocabularyFocused)
                            .autocorrectionDisabled().textInputAutocapitalization(.never)
                            .lineSpacing(5).padding(.vertical, 16)
                            .onAppear { vocabularyFocused = true }
                    }
                    Text("Разделяйте слова пробелом или новой строкой. Фразы из нескольких слов пишите в кавычках, например «merge request».")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 6)
                } else if count == 0 {
                    Button("Добавить подсказки") { editingVocabulary = true }.padding(6)
                } else {
                    let entries = vocabularyEntries(terms)
                    PhraseLayout {
                        ForEach(entries.indices, id: \.self) { i in
                            Text(entries[i]).font(.subheadline)
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .background(.white.opacity(scheme == .dark ? 0.09 : 0.82), in: Capsule())
                        }
                    }.padding(.top, 4)
                }
                if count > 64 {
                    Text("Модель использует только первые 64 подсказки.").foregroundStyle(.orange)
                }
            }.padding(20)
        }
        .background(VoiceBackground()).navigationTitle("Словарь")
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editingVocabulary ? "Готово" : "Править") {
                    vocabularyFocused = false
                    editingVocabulary.toggle()
                }
            }
        }
        .onDisappear { editingVocabulary = false }
    }

    private var setup: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Как добавить клавиатуру").font(.title2.bold())
                    Label("Откройте «Настройки» → «Основные» → «Клавиатура» → «Клавиатуры».", systemImage: "1.circle.fill")
                    Label("Нажмите «Новые клавиатуры» и выберите TinyVoice. Разрешите полный доступ для связи с приложением.", systemImage: "2.circle.fill")
                    Label("Включите микрофон в TinyVoice. В поле ввода удерживайте 🌐 и выберите TinyVoice.", systemImage: "3.circle.fill")
                    Text("После звонка TinyVoice попробует снова включить микрофон, если iOS разрешит.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.horizontal, 22).padding(.vertical, 12)
            }.background(VoiceBackground())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { showSetup = false } }
            }
        }.presentationBackground { VoiceBackground() }
            .presentationDetents([.fraction(0.7), .large]).presentationDragIndicator(.visible)
    }

    private var comparison: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard {
                    Button {
                        if recorder != nil { finish() } else { Task { await record() } }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsIcon(name: recorder != nil ? "stop.fill" : "mic.fill", tint: .red)
                            Text(recorder != nil ? "Остановить" : "Начать запись")
                            Spacer()
                            if let recorder {
                                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                                    Text("\(Int(recorder.currentTime)) из 60 с").monospacedDigit()
                                }
                            }
                        }.padding(.vertical, 13).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(busy || service.enabled || service.starting)
                    Divider().padding(.leading, 42)
                    Button {
                        do {
                            guard let sample = Bundle.main.url(forResource: "00", withExtension: "pcm") else { throw Failure("Пример не найден") }
                            samples = try Data(contentsOf: sample).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                            source = "Пример"
                            compare()
                        } catch { message = error.localizedDescription }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsIcon(name: "waveform", tint: .indigo)
                            Text("Проверить на примере")
                            Spacer()
                            if busy { ProgressView() }
                        }.padding(.vertical, 13).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(busy || recorder != nil)
                }
                if service.enabled {
                    Text("Чтобы записать свой пример, выключите микрофон клавиатуры на главном экране.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if recorder == nil && (samples.isEmpty || source == "Пример") {
                    Text("«Проверь pipeline в GitLab и сделай merge request»").foregroundStyle(.secondary)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.red) }
                if !samples.isEmpty {
                    HStack {
                        Text(source).foregroundStyle(.secondary)
                        Spacer()
                        Button("Распознать снова") { compare() }.disabled(busy || recorder != nil)
                    }.font(.subheadline)
                }
                ForEach(results.indices, id: \.self) { i in
                    SettingsCard {
                        HStack {
                            Text(i == 0 ? "С подсказками" : "Без подсказок").font(.headline)
                            Spacer()
                            if !results[i].isEmpty {
                                Button {
                                    UIPasteboard.general.string = results[i]
                                } label: {
                                    Image(systemName: "doc.on.doc").frame(width: 44, height: 44)
                                }.accessibilityLabel("Скопировать")
                            }
                        }.frame(minHeight: 48)
                        Text(results[i].isEmpty ? "Речь не распознана" : results[i])
                            .textSelection(.enabled).padding(.bottom, 16)
                    }
                }
            }.padding(20)
        }
        .background(VoiceBackground()).navigationTitle("Сравнение")
        .onDisappear { finish() }
    }

    @MainActor func record() async {
        guard !busy, recorder == nil else { return }
        busy = true
        defer { busy = false }
        message = ""
        guard await AVAudioApplication.requestRecordPermission() else {
            message = "Разрешите доступ к микрофону в настройках TinyVoice."
            return
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let mic = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
            guard mic.record(forDuration: 60) else { throw Failure("Не удалось начать запись") }
            recorder = mic
            samples = []
            results = []
            Task { @MainActor in
                while recorder === mic && mic.isRecording { try? await Task.sleep(for: .milliseconds(200)) }
                if recorder === mic { finish() }
            }
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            message = error.localizedDescription
        }
    }

    @MainActor func finish() {
        guard let mic = recorder else { return }
        recorder = nil
        mic.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw Failure("Запись пуста") }
            try file.read(into: buffer)
            guard let channel = buffer.floatChannelData, buffer.frameLength > 0 else { throw Failure("Нет аудио") }
            samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
            source = String(format: "Запись · %.1f с", Double(samples.count) / 16000)
            compare()
        } catch { message = error.localizedDescription }
    }

    @MainActor func compare() {
        busy = true
        results = []
        message = ""
        Task {
            defer { busy = false }
            do { results = try await engine.compare(samples, terms: terms, weight: Float(weight)) }
            catch { message = error.localizedDescription }
        }
    }
}

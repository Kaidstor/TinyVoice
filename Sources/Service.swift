import AVFoundation
import CallKit
import SwiftUI

private final class Capture {
    private let lock = NSLock()
    private var data: [Float]?
    func begin() { lock.withLock { data = [] } }
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData else { return }
        lock.withLock {
            guard let count = data?.count, count < Int(buffer.format.sampleRate * 60) else { return }
            data?.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
        }
    }
    func take() -> [Float] {
        lock.withLock { defer { data = nil }; return data ?? [] }
    }
}

@MainActor final class Service: NSObject, ObservableObject, CXCallObserverDelegate {
    @Published var running = false
    @Published private(set) var waiting = false
    var enabled: Bool { running || waiting }
    private let calls = CXCallObserver()
    private var resumeEngine: Engine?
    private var retry: Task<Void, Never>?
    @Published var starting = false
    @Published var note = ""
    private let capture = Capture()
    private var audio: AVAudioEngine?
    private var timer: Timer?
    private var began = Date()
    private var status = Link(id: "", state: "ready")
    private var lastPulse = Date.distantPast
    private var rate = 0.0
    private var session = UUID()
    private var example = false
    private var exampleTask: UIBackgroundTaskIdentifier = .invalid

    func start(_ engine: Engine) async {
        guard !starting, !enabled else { return }
        starting = true
        defer { starting = false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-keyboardExample") {
            example = true
            exampleTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.stop() }
            note = "Тест клавиатуры · встроенная запись, микрофон выключен"
            run(engine)
            return
        }
        #endif
        guard await AVAudioApplication.requestRecordPermission() else {
            note = "Разрешите микрофон в настройках TinyVoice."
            return
        }
        activate(engine)
    }

    private func activate(_ engine: Engine) {
        let av = AVAudioSession.sharedInstance()
        var activated = false
        do {
            try av.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
            try av.setActive(true)
            activated = true
            let graph = AVAudioEngine()
            let input = graph.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure("Нет микрофона") }
            rate = format.sampleRate
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [capture] buffer, _ in capture.append(buffer) }
            audio = graph
            try graph.start()
            note = ""
            run(engine)
        } catch {
            releaseAudio()
            if activated { try? av.setActive(false, options: .notifyOthersOnDeactivation) }
            if waiting {
                Link(id: "", state: "interrupted").send("response")
                note = "iOS пока не вернула микрофон. Откройте TinyVoice после звонка."
                return
            }
            let failure = error as NSError
            note = failure.code == 561017449 ? "Микрофон занят. Завершите звонок или запись в другом приложении и попробуйте снова." : "Микрофон недоступен. \(failure.localizedDescription) (\(failure.domain) \(failure.code))"
        }
    }

    private func run(_ engine: Engine) {
        retry?.cancel()
        resumeEngine = engine
        calls.setDelegate(self, queue: .main)
        waiting = false
        running = true
        lastPulse = .distantPast
        Link.clear("request")
        status = Link(id: "", state: "ready")
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick(engine) }
        }
    }

    private func releaseAudio() {
        session = UUID()
        timer?.invalidate()
        audio?.stop()
        audio?.inputNode.removeTap(onBus: 0)
        audio = nil
        _ = capture.take()
        running = false
        if exampleTask != .invalid {
            UIApplication.shared.endBackgroundTask(exampleTask)
            exampleTask = .invalid
        }
        note = ""
        status = Link(id: "", state: "ready")
        Link.clear("response")
        Link.clear("request")
    }

    func stop() {
        guard enabled || starting else { return }
        retry?.cancel()
        calls.setDelegate(nil, queue: nil)
        resumeEngine = nil
        waiting = false
        let wasRunning = running
        releaseAudio()
        if wasRunning { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    func interrupt() {
        guard enabled, !example else { return }
        retry?.cancel()
        waiting = true
        if running { releaseAudio() }
        Link(id: "", state: "interrupted").send("response")
    }

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        guard call.hasEnded else { return }
        Task { @MainActor in self.resumeIfPossible() }
    }

    func resumeIfPossible() {
        guard waiting, let engine = resumeEngine else { return }
        retry?.cancel()
        retry = Task { @MainActor [weak self] in
            for delay in [0, 350, 1200, 2500] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard let self, !Task.isCancelled, self.waiting,
                      !self.calls.calls.contains(where: { !$0.hasEnded }),
                      AVAudioApplication.shared.recordPermission == .granted else { return }
                self.activate(engine)
                if self.running { return }
            }
        }
    }

    func pauseInput() {
        guard running else { return }
        session = UUID()
        _ = capture.take()
        status = Link(id: "", state: "ready")
        Link.clear("request")
        Link.clear("response")
        lastPulse = .distantPast
    }

    private func tick(_ engine: Engine) {
        guard running else { return }
        guard example || audio?.isRunning == true else { interrupt(); return }
        guard UIApplication.shared.isProtectedDataAvailable else {
            if lastPulse != .distantPast { pauseInput() }
            return
        }
        let request = Link.read("request")
        let command = request?.session == session ? request : nil
        if status.state != "ready", command?.id != status.id {
            _ = capture.take()
            status = Link(id: "", state: "ready")
        }
        let previous = status.state
        if let command {
            if status.state == "ready", command.state == "start" {
                began = Date()
                capture.begin()
                status = Link(id: command.id, state: "recording")
            } else if status.state == "recording", command.state == "finish" || command.state == "draft" || Date().timeIntervalSince(began) >= 60 {
                let samples = capture.take()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-measureVoice") {
                    let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
                    note = String(format: "Вход %.2f с · пик %.5f", Double(samples.count) / rate, peak)
                }
                #endif
                status.state = "processing"
                let token = session
                let defaults = UserDefaults.standard
                let terms = defaults.string(forKey: "terms") ?? initialTerms
                let weight = defaults.object(forKey: "weight") as? Double ?? 1.3
                Task {
                    do {
                        let pcm: [Float]
                        if example, let url = Bundle.main.url(forResource: "00", withExtension: "pcm") {
                            pcm = try Data(contentsOf: url).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                        } else { pcm = try Self.convert(samples, rate: rate) }
                        let result = try await engine.compare(pcm, terms: terms, weight: Float(weight), both: false)
                        guard token == session, status.id == command.id else { return }
                        status = Link(id: command.id, state: "done", text: result.first ?? "", session: session)
                    } catch {
                        guard token == session, status.id == command.id else { return }
                        status = Link(id: command.id, state: "done", session: session)
                    }
                    status.send("response")
                }
            }
        }
        if previous != status.state || Date().timeIntervalSince(lastPulse) > 0.65 {
            status.time = Date()
            status.session = session
            status.send("response")
            lastPulse = Date()
        }
    }

    private static func convert(_ samples: [Float], rate: Double) throws -> [Float] {
        guard !samples.isEmpty, let src = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let dst = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: src, to: dst),
              let input = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: AVAudioFrameCount(Double(samples.count) * 16000 / rate) + 1024)
        else { throw Failure("Нет записи") }
        input.frameLength = input.frameCapacity
        input.floatChannelData![0].update(from: samples, count: samples.count)
        var sent = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, flag in
            if sent { flag.pointee = .endOfStream; return nil }
            sent = true
            flag.pointee = .haveData
            return input
        }
        if let error { throw error }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}

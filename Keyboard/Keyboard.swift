import UIKit
final class Keyboard: UIInputViewController {
    private let statusLabel = UILabel()
    private let restore = UIButton(type: .system)
    private let mic = UIButton(type: .system)
    private let globe = UIButton(type: .system)
    private var timer: Timer?
    private var pending: Link?
    private var document: UUID?
    private var pulse = Date.distantPast
    private var hint = ""
    private var active = false

    override func viewDidLoad() {
        super.viewDidLoad()
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.font = .systemFont(ofSize: 15, weight: .medium)
        mic.configuration = .filled()
        mic.configuration?.cornerStyle = .capsule
        mic.configuration?.imagePadding = 10
        mic.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        let row = UIStackView()
        row.distribution = .fillEqually
        row.spacing = 8
        for (icon, name, selector) in [("globe","Другая клавиатура",#selector(handleInputModeList(from:with:))),
                                        ("space","Пробел",#selector(space)),
                                        ("delete.left","Удалить",#selector(erase)),
                                        ("keyboard.chevron.compact.down","Скрыть",#selector(hide))] {
            let key = icon == "globe" ? globe : UIButton(type: .system)
            key.configuration = .gray()
            key.configuration?.image = UIImage(systemName: icon)
            key.accessibilityLabel = name
            key.tintColor = .label
            key.addTarget(self, action: selector, for: icon == "globe" ? .allTouchEvents : .touchUpInside)
            row.addArrangedSubview(key)
        }
        restore.isHidden = true
        restore.tintColor = .label
        restore.setImage(UIImage(systemName: "text.badge.plus"), for: .normal)
        restore.accessibilityLabel = "Вставить диктовку"
        restore.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        restore.addTarget(self, action: #selector(insertDraft), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [statusLabel, restore, mic, row])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let height = view.heightAnchor.constraint(equalToConstant: 204)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([height, stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            mic.heightAnchor.constraint(equalToConstant: 64), row.heightAnchor.constraint(equalToConstant: 46)])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        globe.isHidden = !needsInputModeSwitchKey
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        active = true
        if hasFullAccess, let draft = Link.read("request"), draft.state == "draft" {
            pending = draft
        }
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.tick() }
    }
    override func viewWillDisappear(_ animated: Bool) {
        active = false
        timer?.invalidate()
        if var request = pending, request.state != "draft",
           let response = Link.read("response"), response.id == request.id, response.session == request.session {
            request.state = "draft"
            request.time = Date()
            request.send("request")
        }
        pending = nil
        hint = ""
        super.viewWillDisappear(animated)
    }
    private func cancel() {
        if let pending, Link.read("request")?.id == pending.id { Link.clear("request") }
        pending = nil
        hint = ""
    }
    @objc private func hide() { dismissKeyboard() }
    @objc private func space() { textDocumentProxy.insertText(" ") }
    @objc private func erase() { textDocumentProxy.deleteBackward() }
    @objc private func insertDraft() {
        guard active, let draft = pending, draft.state == "draft" else { return }
        defer { cancel(); tick() }
        guard !draft.expired, Link.read("request")?.id == draft.id,
              let result = Link.read("response"), result.state == "done",
              result.id == draft.id, result.session == draft.session else { return }
        textDocumentProxy.insertText(result.text)
    }
    @objc private func toggle() {
        if pending?.state == "draft" { cancel() }
        if pending == nil {
            guard let session = Link.read("response")?.session else { return }
            document = textDocumentProxy.documentIdentifier
            pending = Link(id: UUID().uuidString, state: "start", session: session)
            hint = ""
        } else { pending?.state = "finish" }
        pulse = .distantPast
        tick()
    }
    private func tick() {
        guard active else { return }
        let access = hasFullAccess
        let response = access ? Link.read("response") : nil
        if let request = pending {
            if request.session != response?.session { cancel() }
            else if request.state == "draft" {
                if request.expired || response?.id != request.id { cancel() }
            } else if document != textDocumentProxy.documentIdentifier {
                cancel()
            }
        }
        var draftReady = false
        if var request = pending {
            if let response, response.id == request.id, response.state == "done" {
                if request.state == "draft" && !response.text.isEmpty {
                    draftReady = true
                } else {
                    cancel()
                    if response.text.isEmpty { hint = "Речь не распознана. Попробуйте ещё раз." }
                    else { textDocumentProxy.insertText(response.text) }
                }
            } else if request.state != "draft" && Date().timeIntervalSince(pulse) > 0.6 {
                request.time = Date()
                request.send("request")
                pulse = Date()
            }
        }
        let recording = pending?.state == "start" && response?.id == pending?.id && response?.state == "recording"
        let waiting = pending != nil && !recording && !draftReady
        restore.isHidden = !draftReady
        statusLabel.isHidden = draftReady
        if draftReady, let draft = pending {
            let seconds = Int(ceil(Link.draftLifetime + draft.time.timeIntervalSinceNow))
            restore.setTitle("  Вставить диктовку · \(seconds) с", for: .normal)
        }
        statusLabel.text = !access ? "Разрешите полный доступ для TinyVoice в настройках клавиатуры" :
            response?.state == "interrupted" ? "Диктовка на паузе. Если звонок уже\nзавершён, откройте TinyVoice." :
            response == nil ? "Откройте TinyVoice и включите\nрежим клавиатуры" :
            recording ? "Говорите · до 60 секунд" : waiting ? "TinyVoice · Подождите…" : hint.isEmpty ? "TinyVoice · Русский · Офлайн" : hint
        mic.isEnabled = response?.session != nil && !waiting
        mic.tintColor = recording ? .systemRed : UIColor(red: 0.02, green: 0.44, blue: 0.40, alpha: 1)
        mic.configuration?.title = recording ? "Остановить и вставить" : waiting ? "Обработка…" : "Диктовать"
        mic.configuration?.image = UIImage(systemName: recording ? "stop.fill" : "mic.fill")
    }
}

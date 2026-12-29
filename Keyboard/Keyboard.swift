import UIKit

private final class VoiceGradient: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    func setColors(_ first: UIColor, _ last: UIColor, horizontal: Bool = false) {
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.startPoint = .zero
        gradient.endPoint = horizontal ? CGPoint(x: 1, y: 0.6) : CGPoint(x: 0, y: 1)
        gradient.colors = [first.cgColor, last.cgColor]
    }
}

final class Keyboard: UIInputViewController {
    private let backdrop = VoiceGradient()
    private let micFill = VoiceGradient()
    private let header = UIStackView()
    private let waveform = UIImageView(image: UIImage(systemName: "waveform"))
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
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
        backdrop.isUserInteractionEnabled = false
        backdrop.layer.cornerRadius = 28
        backdrop.layer.cornerCurve = .continuous
        backdrop.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        backdrop.clipsToBounds = true
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        updateBackdrop()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Keyboard, _) in
            self.updateBackdrop()
        }

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        detailLabel.font = .systemFont(ofSize: 14, weight: .medium)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .right
        detailLabel.minimumScaleFactor = 0.8
        detailLabel.adjustsFontSizeToFitWidth = true
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        waveform.preferredSymbolConfiguration = .init(pointSize: 17, weight: .semibold)
        waveform.contentMode = .center
        waveform.setContentHuggingPriority(.required, for: .horizontal)
        header.alignment = .center
        header.spacing = 8
        header.isLayoutMarginsRelativeArrangement = true
        header.directionalLayoutMargins = .init(top: 0, leading: 6, bottom: 0, trailing: 6)
        [waveform, titleLabel, detailLabel].forEach(header.addArrangedSubview)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.font = .systemFont(ofSize: 15, weight: .medium)
        var primary = UIButton.Configuration.plain()
        primary.background.customView = micFill
        primary.background.strokeColor = UIColor.white.withAlphaComponent(0.18)
        primary.background.strokeWidth = 0.75
        primary.cornerStyle = .capsule
        primary.baseForegroundColor = .white
        primary.imagePadding = 10
        primary.preferredSymbolConfigurationForImage = .init(pointSize: 19, weight: .semibold)
        primary.titleTextAttributesTransformer = .init { incoming in
            var attributes = incoming
            attributes.font = .systemFont(ofSize: 18, weight: .semibold)
            return attributes
        }
        mic.configuration = primary
        mic.configurationUpdateHandler = { button in
            button.alpha = !button.isEnabled ? 0.55 : button.isHighlighted ? 0.8 : 1
        }
        mic.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        let row = UIStackView()
        row.distribution = .fillEqually
        row.spacing = 8
        for (icon, name, selector) in [("globe","Другая клавиатура",#selector(handleInputModeList(from:with:))),
                                        ("space","Пробел",#selector(space)),
                                        ("delete.left","Удалить",#selector(erase)),
                                        ("keyboard.chevron.compact.down","Скрыть",#selector(hide))] {
            let key = icon == "globe" ? globe : UIButton(type: .system)
            var style = UIButton.Configuration.plain()
            style.cornerStyle = .fixed
            style.background.cornerRadius = 15
            style.background.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.23, green: 0.22, blue: 0.31, alpha: 0.85)
                    : UIColor.white.withAlphaComponent(0.85)
            }
            style.background.strokeColor = UIColor.label.withAlphaComponent(0.08)
            style.background.strokeWidth = 0.75
            style.image = UIImage(systemName: icon)
            style.preferredSymbolConfigurationForImage = .init(pointSize: 18, weight: .medium)
            key.configuration = style
            key.accessibilityLabel = name
            key.tintColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.91, green: 0.90, blue: 1, alpha: 1)
                    : UIColor(red: 0.22, green: 0.21, blue: 0.36, alpha: 1)
            }
            key.addTarget(self, action: selector, for: icon == "globe" ? .allTouchEvents : .touchUpInside)
            row.addArrangedSubview(key)
        }
        restore.isHidden = true
        restore.tintColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.68, green: 0.66, blue: 1, alpha: 1)
                : .systemIndigo
        }
        restore.setImage(UIImage(systemName: "text.badge.plus"), for: .normal)
        restore.accessibilityLabel = "Вставить диктовку"
        restore.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        restore.addTarget(self, action: #selector(insertDraft), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [header, statusLabel, restore, mic, row])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let height = view.heightAnchor.constraint(equalToConstant: 190)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([height, stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            mic.heightAnchor.constraint(equalToConstant: 58), row.heightAnchor.constraint(equalToConstant: 46)])
    }

    private func updateBackdrop() {
        let color = traitCollection.userInterfaceStyle == .dark
            ? UIColor(red: 0.15, green: 0.13, blue: 0.27, alpha: 0.85)
            : UIColor(red: 0.93, green: 0.92, blue: 1, alpha: 0.90)
        backdrop.setColors(color, color.withAlphaComponent(0))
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
        let showHeader = access && response?.session != nil && hint.isEmpty && !draftReady
        header.isHidden = !showHeader
        statusLabel.isHidden = draftReady || showHeader
        if draftReady, let draft = pending {
            let seconds = Int(ceil(Link.draftLifetime + draft.time.timeIntervalSinceNow))
            restore.setTitle("  Вставить диктовку · \(seconds) с", for: .normal)
        }
        titleLabel.text = recording ? "Говорите" : "TinyVoice"
        detailLabel.text = recording ? "До 60 секунд" : waiting ? "Подождите…" : "Русский · Офлайн"
        waveform.tintColor = recording ? .systemPink : restore.tintColor
        statusLabel.text = !access ? "Разрешите полный доступ для TinyVoice в настройках клавиатуры" :
            response?.state == "interrupted" ? "Диктовка на паузе. Если звонок уже\nзавершён, откройте TinyVoice." :
            response == nil ? "Откройте TinyVoice и включите\nрежим клавиатуры" :
            hint
        mic.isEnabled = response?.session != nil && !waiting
        let title = recording ? "Остановить и вставить" : waiting ? "Обработка…" : "Диктовать"
        guard mic.configuration?.title != title else { return }
        micFill.setColors(
            recording ? UIColor(red: 0.87, green: 0.20, blue: 0.34, alpha: 1)
                      : UIColor(red: 0.41, green: 0.36, blue: 0.94, alpha: 1),
            recording ? UIColor(red: 0.73, green: 0.14, blue: 0.27, alpha: 1)
                      : UIColor(red: 0.31, green: 0.26, blue: 0.85, alpha: 1),
            horizontal: true)
        mic.configuration?.title = title
        mic.configuration?.showsActivityIndicator = waiting
        mic.configuration?.image = waiting ? nil : UIImage(systemName: recording ? "stop.fill" : "mic.fill")
    }
}

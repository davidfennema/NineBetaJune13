import UIKit

final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let detail = UILabel()
    private let done = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let blue = UIColor(red: 0.51, green: 0.81, blue: 1, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        preferredContentSize = CGSize(width: 360, height: 320)
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.text = "Receiving roll…"
        detail.font = .preferredFont(forTextStyle: .body)
        detail.textColor = .secondaryLabel
        for label in [titleLabel, detail] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textAlignment = .center
        }
        spinner.color = blue
        spinner.startAnimating()
        done.configuration = .filled()
        done.configuration?.baseBackgroundColor = blue
        done.configuration?.baseForegroundColor = .black
        done.configuration?.title = "Done"
        done.isHidden = true
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [spinner, titleLabel, detail, done])
        stack.axis = .vertical
        stack.spacing = 18
        let scroll = UIScrollView()
        view.addSubview(scroll)
        scroll.addSubview(stack)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        let safe = view.safeAreaLayoutGuide
        let center = stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor)
        center.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: safe.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -56),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(greaterThanOrEqualTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            done.heightAnchor.constraint(greaterThanOrEqualToConstant: 48), center
        ])
        receive()
    }

    private var succeeded = false

    @objc private func close() {
        guard done.isEnabled else { return }
        done.isEnabled = false
        if succeeded {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }
    }

    private func receive() {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let candidates = items.flatMap { $0.attachments ?? [] }.filter {
            $0.hasItemConformingToTypeIdentifier(ShareInbox.type) || $0.registeredTypeIdentifiers.contains("public.data")
        }
        guard candidates.count == 1, let provider = candidates.first else {
            finish(.invalid)
            return
        }
        let typed = provider.hasItemConformingToTypeIdentifier(ShareInbox.type)
        let suggested = provider.suggestedName.map { ($0 as NSString).pathExtension.lowercased() }
        provider.loadFileRepresentation(forTypeIdentifier: typed ? ShareInbox.type : "public.data") { [weak self] url, _ in
            // File representations expire as soon as this callback returns.
            let failure: ShareInbox.Failure?
            do {
                guard let url, typed || suggested == "nineroll" || url.pathExtension.lowercased() == "nineroll"
                else { throw ShareInbox.Failure.invalid }
                try ShareInbox.shared().stage(url)
                failure = nil
            } catch {
                failure = error as? ShareInbox.Failure ?? .unavailable
            }
            DispatchQueue.main.async { self?.finish(failure) }
        }
    }

    private func finish(_ failure: ShareInbox.Failure?) {
        succeeded = failure == nil
        spinner.stopAnimating()
        spinner.isHidden = true
        titleLabel.textColor = blue
        titleLabel.text = succeeded ? "Roll received." : "Couldn’t receive roll."
        detail.text = failure.map { $0.localizedDescription + " Save the file to Files and import it from Nine." }
            ?? "Open Nine to finish importing your roll."
        done.isHidden = false
        UIAccessibility.post(notification: .screenChanged, argument: titleLabel)
        guard succeeded else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
            self?.close()
        }
    }
}

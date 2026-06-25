//
//  WebCaster.swift
//
//  Renders a webpage directly onto an AirPlay-connected TV at the TV's own
//  native resolution, instead of mirroring the iPhone's screen.
//
//  Why this kills black bars: AirPlay screen-MIRRORING sends your phone's
//  entire screen buffer (≈19.5:9) to the TV (16:9), so you always get bars —
//  that's a fixed aspect-ratio mismatch, not something software can patch.
//  This approach sidesteps mirroring entirely: when a TV connects, iOS
//  exposes it as a second UIScreen. We put a UIWindow + WKWebView directly
//  on THAT screen, sized to its own native resolution. No mirroring math,
//  no bars.
//
//  Drop this into a fresh single-view Xcode project (no storyboard needed),
//  same signing/TrollStore workflow as DukeX. iOS 16+ target.
//

import UIKit
import WebKit

// MARK: - App entry point

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?
    let caster = ExternalDisplayCaster()

    func application(_ application: UIApplication,
                      didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {

        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = WebCasterViewController(caster: caster)
        window?.makeKeyAndVisible()

        caster.start()
        return true
    }
}

// MARK: - External display rendering

/// Watches for an AirPlay/external screen connecting and renders webpage
/// content directly onto it at the screen's own native resolution.
final class ExternalDisplayCaster: NSObject {

    private var externalWindow: UIWindow?
    private var externalWebView: WKWebView?
    private(set) var currentURL: URL?

    var onStatusChange: ((String) -> Void)?

    func start() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenDidConnect),
            name: UIScreen.didConnectNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenDidDisconnect),
            name: UIScreen.didDisconnectNotification, object: nil)

        // Handle a screen that's already connected when the app launches.
        if let existing = UIScreen.screens.first(where: { $0 != UIScreen.main }) {
            attach(to: existing)
        } else {
            onStatusChange?("No external display detected. Connect via AirPlay, then load a URL.")
        }
    }

    @objc private func screenDidConnect(_ note: Notification) {
        guard let screen = note.object as? UIScreen else { return }
        attach(to: screen)
    }

    @objc private func screenDidDisconnect(_ note: Notification) {
        externalWindow?.isHidden = true
        externalWindow = nil
        externalWebView = nil
        onStatusChange?("External display disconnected.")
    }

    private func attach(to screen: UIScreen) {
        selectHighestResolutionMode(for: screen)

        let win = UIWindow(frame: screen.bounds)
        win.screen = screen
        win.backgroundColor = .black

        let webView = WKWebView(frame: screen.bounds)
        webView.scrollView.isScrollEnabled = false   // kiosk-style: no scroll bounce/zoom chrome
        webView.scrollView.bounces = false
        webView.backgroundColor = .black
        webView.contentScaleFactor = screen.scale
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        win.addSubview(webView)
        win.isHidden = false

        externalWindow = win
        externalWebView = webView

        let res = "\(Int(screen.currentMode?.size.width ?? 0))x\(Int(screen.currentMode?.size.height ?? 0))"
        onStatusChange?("Rendering to external display at \(res).")

        if let url = currentURL {
            webView.load(URLRequest(url: url))
        }
    }

    /// AirPlay-receiver screens expose several `UIScreenMode`s. Pick the
    /// highest-resolution one so we use the TV's full native resolution
    /// rather than whatever low-res default iOS negotiated first.
    private func selectHighestResolutionMode(for screen: UIScreen) {
        let modes = screen.availableModes
        guard let best = modes.max(by: { $0.size.width * $0.size.height < $1.size.width * $1.size.height }) else { return }
        screen.currentMode = best
    }

    func load(_ url: URL) {
        currentURL = url
        if let webView = externalWebView {
            webView.load(URLRequest(url: url))
        } else {
            onStatusChange?("No display connected yet — connect via AirPlay first.")
        }
    }
}

// MARK: - On-phone control UI

final class WebCasterViewController: UIViewController, UITextFieldDelegate {

    private let caster: ExternalDisplayCaster
    private let urlField = UITextField()
    private let statusLabel = UILabel()

    init(caster: ExternalDisplayCaster) {
        self.caster = caster
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        urlField.placeholder = "Enter a URL"
        urlField.borderStyle = .roundedRect
        urlField.keyboardType = .URL
        urlField.autocapitalizationType = .none
        urlField.autocorrectionType = .no
        urlField.delegate = self
        urlField.returnKeyType = .go

        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusLabel.text = "Connect to your TV via AirPlay (Control Center → Screen Mirroring), then load a URL."

        let goButton = UIButton(type: .system)
        goButton.setTitle("Load on TV", for: .normal)
        goButton.titleLabel?.font = .boldSystemFont(ofSize: 16)
        goButton.addTarget(self, action: #selector(loadTapped), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [urlField, goButton, statusLabel])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 40)
        ])

        caster.onStatusChange = { [weak self] msg in
            DispatchQueue.main.async { self?.statusLabel.text = msg }
        }
    }

    @objc private func loadTapped() { submit() }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { submit(); return true }

    private func submit() {
        guard var text = urlField.text, !text.isEmpty else { return }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        guard let url = URL(string: text) else { return }
        caster.load(url)
    }
}

import UIKit
import SafariServices
import SwiftUI

extension LCAppListViewController {
    func showError(message: String) {
        let alert = UIAlertController(title: "lc.common.error".loc, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "lc.common.ok".loc, style: .cancel))
        alert.addAction(UIAlertAction(title: "lc.common.copy".loc, style: .default) { _ in
            UIPasteboard.general.string = message
        })
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        presenter.present(alert, animated: true)
    }

    // Search results stay in the grid while UISearchController owns the presentation.
    var promptPresenter: UIViewController {
        webController ?? (presentedViewController as? UISearchController)
            // the navigation controller can still present while app settings cover the list
            ?? navigationController ?? self
    }

    func showHelp() {
        let visible = Binding(get: { true }, set: { [weak self] value in
            if !value { self?.promptPresenter.presentedViewController?.dismiss(animated: true) }
        })
        let help = LCHelpView(isPresent: visible)
        promptPresenter.present(UIHostingController(rootView: help), animated: true)
    }

    func installMdm(data: Data) {
        guard let url = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())") else { return }
        promptPresenter.present(SFSafariViewController(url: url), animated: true)
    }

    func showBrowser(_ url: URL) {
        if let webController {
            webController.dismiss(animated: true) { [weak self] in
                self?.webController = nil
                self?.showBrowser(url)
            }
            return
        }
        let visible = Binding(get: { true }, set: { [weak self] value in
            if !value { self?.webController?.dismiss(animated: true) }
        })
        let browser = LCWebView(url: .constant(url), isPresent: visible) { [weak self] link in
            await self?.installFromPlist(urlStr: link)
        }.environmentObject(sharedModel)
        let host = UIHostingController(rootView: browser)
        host.modalPresentationStyle = .fullScreen
        promptPresenter.present(host, animated: true)
        webController = host
    }

    // open a link from the toolbar or a drop, after letting the person edit it
    func askAndOpenLink(_ initial: String = "") async {
        guard let link = await askForURL(title: "lc.appList.enterUrlTip".loc, placeholder: "scheme://", initial: initial),
              !link.isEmpty else { return }
        await openWebView(urlString: link)
    }

    func askForURL(title: String, placeholder: String, initial: String = "") async -> String? {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
            field.placeholder = placeholder
            field.text = initial
        }
        let confirmed = await choose(alert, choices: [("lc.common.ok".loc, .default, true)])
        return confirmed == true ? alert.textFields?.first?.text : nil
    }

    func promptForGeneratedIconStyle(hasCustomIcon: Bool) async -> GeneratedIconStyle? {
        var choices: [(String, UIAlertAction.Style, GeneratedIconStyle)] = [
            ("lc.appList.generatedIconStyleSelector.light".loc, .default, .Light)
        ]
        if #available(iOS 18.0, *) {
            choices.append(("lc.appList.generatedIconStyleSelector.dark".loc, .default, .Dark))
            choices.append(("lc.appList.generatedIconStyleSelector.original".loc, .default, .Original))
        } else if !hasCustomIcon {
            // nothing to choose between
            return .Light
        }
        if hasCustomIcon {
            choices.append(("lc.appList.generatedIconStyleSelector.custom".loc, .default, .Custom))
        }
        let alert = UIAlertController(title: "lc.appList.generatedIconStyleSelector.title".loc, message: nil, preferredStyle: .alert)
        return await choose(alert, choices: choices)
    }

    func showRunWhenMultitaskAlert() async -> Bool? {
        let alert = UIAlertController(title: "lc.webView.runApp".loc,
                                      message: "lc.appBanner.confirmRunWhenMultitasking".loc, preferredStyle: .alert)
        return await choose(alert, choices: [("lc.common.continue".loc, .destructive, true)])
    }

    func presentConfirmationOnTop(title: String, message: String, confirm: String) async -> Bool {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        return await choose(alert, choices: [(confirm, .destructive, true)]) ?? false
    }

    func choose<T>(_ alert: UIAlertController, choices: [(String, UIAlertAction.Style, T)],
                   cancel: String = "lc.common.cancel".loc) async -> T? {
        var presenter = promptPresenter
        // an open sheet must not silently cancel an install
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        guard presenter.viewIfLoaded?.window != nil else { return nil }
        return await withCheckedContinuation { continuation in
            // A second prompt or document picker can follow immediately.
            @MainActor func finish(_ value: T?, _ controller: UIAlertController?) {
                controller?.dismiss(animated: true) { continuation.resume(returning: value) }
            }
            for (title, style, value) in choices {
                alert.addAction(UIAlertAction(title: title, style: style) { [weak alert] _ in
                    finish(value, alert)
                })
            }
            alert.addAction(UIAlertAction(title: cancel, style: .cancel) { [weak alert] _ in
                finish(nil, alert)
            })
            presenter.present(alert, animated: true)
        }
    }

    func jitLaunch(appName: String, classicMode: UInt) async {
        await jitLaunch(withScript: "", appName: appName, classicMode: classicMode)
    }

    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {
        let presenter = promptPresenter
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
        let log = LCJITLogController()
        let navigation = UINavigationController(rootViewController: log)
        navigation.presentationController?.delegate = log
        sharedModel.isJITModalOpen = true
        let enableJIT = Task { [weak log] in
            _ = await LCUtils.askForJIT(withScript: script, appName: appName, classicMode: classicMode) { [weak log] message in
                Task { @MainActor in log?.append(message) }
            }
        }
        let launch = await withCheckedContinuation { continuation in
            log.completion = continuation
            presenter.present(navigation, animated: true)
        }
        sharedModel.isJITModalOpen = false
        if launch {
            LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
        } else {
            UserDefaults.standard.removeObject(forKey: "selected")
            enableJIT.cancel()
        }
    }
}

private final class LCJITLogController: UIViewController, UIAdaptivePresentationControllerDelegate {
    var completion: CheckedContinuation<Bool, Never>?
    private let textView = UITextView()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "lc.appBanner.waitForJitTitle".loc
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.finish(false)
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "lc.appBanner.jitLaunchNow".loc, primaryAction: UIAction { [weak self] _ in
            self?.finish(true)
        })
        textView.isEditable = false
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = .init(top: 16, left: 12, bottom: 16, right: 12)
        textView.text = "lc.appBanner.waitForJitMsg".loc + "\n\n"
        view = textView
    }

    func append(_ message: String) {
        loadViewIfNeeded()
        textView.text += message + "\n"
    }

    private func finish(_ launch: Bool) {
        let result = completion
        completion = nil
        dismiss(animated: true) { result?.resume(returning: launch) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        completion?.resume(returning: false)
        completion = nil
    }
}

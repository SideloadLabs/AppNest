import Combine
import UIKit

final class LCAppListCell: UICollectionViewListCell, UIGestureRecognizerDelegate, LCSelectableCell {
    static let iconSide: CGFloat = 56
    static let spacing: CGFloat = 12

    static func rowHeight(for traits: UITraitCollection) -> CGFloat {
        let styles: [UIFont.TextStyle] = [.headline, .subheadline, .caption1]
        let textHeight = styles.reduce(CGFloat.zero) {
            $0 + ceil(UIFont.preferredFont(forTextStyle: $1, compatibleWith: traits).lineHeight)
        }
        return max(iconSide, textHeight + 2) + 26
    }

    private let icon = LCAppIconView()
    private let name = UILabel()
    private let version = UILabel()
    private let container = UILabel()
    private let remark = UILabel()
    private let launch = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let doubleTap = UITapGestureRecognizer()
    private let updateButton = UIButton(type: .system)
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let card = UIView()
    private let selectionMark = LCSelectionMark(frame: .zero)
    private var rowLeading: NSLayoutConstraint!
    private let row = UIStackView()
    private var progressObservation: AnyCancellable?
    private var location: String?
    private var selecting = false
    private var editing = false
    var onUpdate: (() -> Void)? {
        didSet { updateButtons() }
    }
    private var observation: AnyCancellable?
    var onLaunch: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        name.font = .preferredFont(forTextStyle: .headline)
        version.font = .preferredFont(forTextStyle: .subheadline)
        version.textColor = .secondaryLabel
        container.font = .preferredFont(forTextStyle: .caption2)
        container.textColor = .systemBlue
        remark.font = .preferredFont(forTextStyle: .caption2)
        remark.textColor = .secondaryLabel
        
        for label in [name, version, remark, container] {
            label.adjustsFontForContentSizeCategory = true
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let details = UIStackView(arrangedSubviews: [name, version, remark, container])
        details.axis = .vertical
        details.spacing = 1

        var configuration = UIButton.Configuration.tinted()
        configuration.title = "lc.appBanner.run".loc
        configuration.cornerStyle = .capsule
        configuration.buttonSize = .small
        configuration.contentInsets = .init(top: 7, leading: 15, bottom: 7, trailing: 15)
        launch.configuration = configuration
        launch.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        launch.addAction(UIAction { [weak self] _ in self?.onLaunch?() }, for: .primaryActionTriggered)
        // Keep the localized title in the layout while the spinner replaces it visually.
        spinner.translatesAutoresizingMaskIntoConstraints = false
        launch.addSubview(spinner)

        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(openSettings))
        doubleTap.delegate = self
        contentView.addGestureRecognizer(doubleTap)

        updateButton.setImage(UIImage(systemName: "arrow.down.circle.fill"), for: .normal)
        updateButton.accessibilityLabel = "lc.tabView.updates".loc
        updateButton.setContentHuggingPriority(.required, for: .horizontal)
        updateButton.addAction(UIAction { [weak self] _ in self?.onUpdate?() }, for: .primaryActionTriggered)
        updateButton.isHidden = true

        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        [icon, details, updateButton, launch].forEach(row.addArrangedSubview)
        row.alignment = .center
        row.spacing = Self.spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isHidden = true
        contentView.addSubview(progressBar)
        selectionMark.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(selectionMark)
        rowLeading = row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: launch.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: launch.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Self.iconSide),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            rowLeading,
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3),
            progressBar.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            progressBar.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            progressBar.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -3),
            selectionMark.widthAnchor.constraint(equalToConstant: 24),
            selectionMark.heightAnchor.constraint(equalToConstant: 24),
            selectionMark.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8),
            selectionMark.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        observation = nil
        progressObservation = nil
        onLaunch = nil
        onUpdate = nil
        selectionMark.layer.removeAllAnimations()
        row.layer.removeAllAnimations()
        layer.removeAllAnimations()
        onOpenSettings = nil
        icon.imageView.image = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view?.isDescendant(of: launch) != true && touch.view?.isDescendant(of: updateButton) != true
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    func configure(_ model: LCAppModel, darkIcon: Bool) {
        name.text = model.displayName
        name.accessibilityValue = icon.configure(model, darkIcon: darkIcon)
        applyColors(model, darkIcon: darkIcon)
        location = model.uiSpoofGPS && model.uiSelectedContainer != nil
            ? LCAppRowStyle.locationDisplayText(model: model) : nil
        version.text = "\(model.version) - \(model.bundleIdentifier)"
        progressObservation = model.$isSigningInProgress.combineLatest(model.$signProgress)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] signing, progress in
                self?.progressBar.isHidden = !signing
                self?.progressBar.progress = Float(progress)
            }
        update(container: model.uiSelectedContainer, remark: model.uiRemark, running: model.isAppRunning, signing: model.isSigningInProgress)
        observation = model.$uiSelectedContainer.combineLatest(model.$uiRemark, model.$isAppRunning, model.$isSigningInProgress)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] container, remark, running, signing in
                self?.update(container: container, remark:remark, running: running, signing: signing)
            }
    }

    private func update(container: LCContainer?, remark: String?, running: Bool, signing: Bool) {
        let folder = container?.name ?? "lc.appBanner.noDataFolder".loc
        self.container.text = location.map { "\(folder) · 📍 \($0)" } ?? folder
        self.remark.text = remark
        self.remark.isHidden = remark?.isEmpty != false
        launch.isEnabled = !running && !signing
        launch.titleLabel?.alpha = signing ? 0 : 1
        if signing {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        launch.accessibilityLabel = signing ? "lc.appList.signing".loc : "lc.appBanner.run".loc
    }

    // custom colour if set, otherwise the icon's main colour, as the banner did
    private func applyColors(_ model: LCAppModel, darkIcon: Bool) {
        let custom = model.uiCustomColor.map { UIColor($0) }
        let main = custom ?? LCAppRowStyle.extractMainHueColor(
            appInfo: model.appInfo, icon: model.appInfo.iconIsDarkIcon(darkIcon) ?? UIImage(), darkModeIcon: darkIcon)
        let dynamic = LCUtils.appGroupUserDefault.object(forKey: "dynamicColors") as? Bool ?? true
        let accent = dynamic ? main : (UIColor(named: "FontColor") ?? .systemBlue)
        launch.tintColor = accent
        updateButton.tintColor = accent
        progressBar.progressTintColor = accent
        card.backgroundColor = dynamic ? main.withAlphaComponent(0.16) : .secondarySystemBackground
    }

    private func updateButtons() {
        launch.isHidden = editing || selecting
        updateButton.isHidden = editing || selecting || onUpdate == nil
    }

    func setEditingLayout(_ editing: Bool) {
        let changed = self.editing != editing
        self.editing = editing
        doubleTap.isEnabled = !editing && !selecting
        accessibilityLabel = editing ? name.text : nil
        if changed && window != nil && !UIAccessibility.isReduceMotionEnabled {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.35
            layer.add(fade, forKey: "LCEditFade")
        }
        updateButtons()
        accessories = editing ? [.reorder(displayed: .always)] : []
    }

    func setSelection(_ selected: Bool?) {
        selecting = selected != nil
        selectionMark.set(selected)
        rowLeading.constant = selecting ? 40 : 10
        doubleTap.isEnabled = !editing && !selecting
        updateButtons()
        if selected == true {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
    }

    func animateSelection(from previous: Bool?, to selected: Bool?) {
        selectionMark.animate(from: previous, to: selected)
        // Slide the row aside for the circle, or back. Core Animation only, like the circle:
        // UIView animations are lost when the change arrives during a SwiftUI update.
        guard (previous == nil) != (selected == nil), !UIAccessibility.isReduceMotionEnabled else { return }
        contentView.layoutIfNeeded()
        let slide = CASpringAnimation(keyPath: "transform.translation.x")
        // start where the row was before its leading inset changed (10 <-> 40)
        slide.fromValue = selected != nil ? -30 : 30
        slide.toValue = 0
        slide.damping = 22
        slide.stiffness = 220
        slide.duration = slide.settlingDuration
        row.layer.add(slide, forKey: "LCSelectionSlide")
        if selected == nil {
            for button in [launch, updateButton] {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.35
                button.layer.add(fade, forKey: "LCSelectionFade")
            }
        }
    }
}

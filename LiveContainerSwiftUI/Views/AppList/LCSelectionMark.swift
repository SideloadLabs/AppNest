import UIKit

// The multi-select circle of both cell types. State is set without animation; changes are
// animated with Core Animation only, so a repeated update leaves a running animation alone.
final class LCSelectionMark: UIImageView {
    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        backgroundColor = .systemBackground
        layer.cornerRadius = 12
        layer.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // nil while not selecting
    func set(_ selected: Bool?) {
        layer.opacity = selected == nil ? 0 : 1
        if let selected {
            // the image is kept when leaving the mode, so the circle fades out as it was
            image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
            tintColor = selected ? .systemGreen : .secondaryLabel
        }
    }

    func animate(from previous: Bool?, to selected: Bool?) {
        let entering = previous == nil
        let leaving = selected == nil
        if leaving {
            let shrink = CABasicAnimation(keyPath: "transform.scale")
            shrink.fromValue = 1
            shrink.toValue = 0.2
            shrink.duration = 0.2
            layer.add(shrink, forKey: "LCSelectionScale")
        } else {
            let grow = CASpringAnimation(keyPath: "transform.scale")
            grow.fromValue = entering ? 0.2 : 0.6
            grow.toValue = 1
            grow.damping = 14
            grow.duration = grow.settlingDuration
            layer.add(grow, forKey: "LCSelectionScale")
        }
        if entering || leaving {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = leaving ? 1 : 0
            fade.toValue = leaving ? 0 : 1
            fade.duration = 0.2
            layer.add(fade, forKey: "LCSelectionFade")
        }
    }
}

@MainActor
protocol LCSelectableCell: UICollectionViewCell {
    func setSelection(_ selected: Bool?)
    func animateSelection(from previous: Bool?, to selected: Bool?)
}

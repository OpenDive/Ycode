import UIKit

/// The screen the UI test drives: a label and an Add button.
final class CounterViewController: UIViewController {
    private var counter = Counter()
    private let label = UILabel()
    private let button = UIButton(configuration: .borderedProminent())

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.font = .preferredFont(forTextStyle: .title1)
        label.text = counter.text
        label.accessibilityIdentifier = "count"
        button.setTitle("Add", for: .normal)
        button.accessibilityIdentifier = "add"
        button.addAction(UIAction { [weak self] _ in self?.add() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func add() {
        counter.increment()
        label.text = counter.text
    }
}

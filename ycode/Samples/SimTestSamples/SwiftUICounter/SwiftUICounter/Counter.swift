/// The counter the tests check: logic the unit tests call directly.
struct Counter {
    var value = 0

    mutating func increment() { value += 1 }

    var text: String { "Count: \(value)" }
}

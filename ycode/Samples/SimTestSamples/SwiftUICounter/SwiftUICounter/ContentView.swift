import SwiftUI

/// The counter, a stepper and a switch: small controls at the screen's
/// right edge (the agent tools' letterbox check taps them).
struct ContentView: View {
    @State private var counter = Counter()
    @State private var showDetails = false

    var body: some View {
        NavigationStack {
            Form {
                Section("State") {
                    Text(counter.text)
                        .accessibilityIdentifier("count")
                    Button("Add") {
                        counter.increment()
                        print("added: \(counter.text)")
                    }
                    Stepper("Stepper \(counter.value)", value: $counter.value)
                    Toggle("Show details", isOn: $showDetails)
                    if showDetails {
                        Text("Details are visible")
                    }
                }
            }
            .navigationTitle("Counter")
        }
    }
}

import SwiftUI

struct ContentView: View {
    @EnvironmentObject var bridge: BridgeController

    var body: some View {
        VStack(spacing: 24) {
            Text("FormCheck Bridge")
                .font(.title2).bold()

            StatusRow(label: "Server", value: bridge.serverAddress)
            StatusRow(label: "Workout", value: bridge.workoutActive ? "Active" : "Idle")
            StatusRow(label: "Heart Rate",
                      value: bridge.lastHR.map { "\($0) bpm" } ?? "—")
            StatusRow(label: "Last Event", value: bridge.lastEvent)
        }
        .padding()
    }
}

private struct StatusRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
            Text(value).bold()
            Spacer()
        }
    }
}

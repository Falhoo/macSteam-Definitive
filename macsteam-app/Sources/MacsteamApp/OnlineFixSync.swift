// Headless: write the OnlineFix Manager's list and toggles into config.yaml, then exit.
//
//   MacsteamApp --onlinefix-sync
//
// The app does the same at launch; this is here so a rebuild or a hand-edited
// games.json can be applied without opening the window.
import Darwin
import Foundation
import OnlineFixApp

enum OnlineFixSync {

    @MainActor
    static func run() async -> Int32 {
        let store = ConfigStore()
        store.load()

        let entries = OnlineFixEmbed.routingEntries()
        do {
            let result = try await OnlineFixRoutingBridge.apply(entries, to: store)
            if !result.changed {
                print("OnlineFix routing is already in step (\(entries.count) game(s)).")
            } else {
                print("OnlineFix routing written for \(entries.count) game(s).")
            }
            return EXIT_SUCCESS
        } catch {
            FileHandle.standardError.write(
                Data("onlinefix sync: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

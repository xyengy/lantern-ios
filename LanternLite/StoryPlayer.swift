import Foundation
import SwiftUI

/// Holds the iOS story (seeded from SeedStory.json = a real Lantern story's prompt/story fields)
/// and writes beats with the on-device model.
@MainActor
final class StoryPlayer: ObservableObject {
    @Published var story: [String: Any] = [:]
    @Published var beat: [String: Any]?
    @Published var busy = false
    @Published var error: String?
    @Published var rawOutput: String?
    @Published var lastStats: String = ""

    private var docsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lantern-story.json")
    }

    init() {
        loadOrSeed()
    }

    private func loadOrSeed() {
        if let data = try? Data(contentsOf: docsURL),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (d["system_prompt"] as? String)?.isEmpty == false {
            story = d
        } else if let url = Bundle.main.url(forResource: "SeedStory", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  var d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            d["turns"] = []          // fresh opening on the phone
            d["saves"] = []
            story = d
            save()
        } else {
            error = "SeedStory.json is missing from the app bundle."
        }
        if let turns = story["turns"] as? [[String: Any]], let last = turns.last {
            beat = last
        }
    }

    private func save() {
        if let data = try? JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: docsURL, options: .atomic)
        }
    }

    var turns: [[String: Any]] {
        (story["turns"] as? [[String: Any]]) ?? []
    }

    func writeOpening(using runner: LlamaRunner, rewrite: Bool = false) {
        guard !busy, !runner.generating, !runner.loading else { return }
        if rewrite {
            story["turns"] = []
            beat = nil
            save()
        }
        guard (story["system_prompt"] as? String)?.isEmpty == false else {
            error = "This story has no system prompt."
            return
        }
        busy = true
        error = nil
        rawOutput = nil
        lastStats = ""
        let prompt = StoryLogic.openingPrompt(story)
        let storySnapshot = story
        runner.generate(prompt: prompt, maxTokens: 900) { [weak self] text, tokens, _ in
            guard let self else { return }
            self.rawOutput = text
            do {
                var turn = try StoryLogic.parseTurn(text, prev: nil, story: storySnapshot)
                turn["player_action"] = NSNull()
                var updated = storySnapshot
                var ts = (updated["turns"] as? [[String: Any]]) ?? []
                ts.append(turn)
                updated["turns"] = ts
                if let cal = turn["calendar"] as? [String: Any] { updated["calendar"] = cal }
                if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                self.story = updated
                self.beat = turn
                self.save()
                self.lastStats = runner.stats
                self.error = nil
            } catch {
                self.error = "The model didn't return a usable story beat: \(error.localizedDescription)"
            }
            self.busy = false
            _ = tokens
        }
    }

    /// Send one player action: full history + action -> next beat (server.py run_turn verbatim mode).
    func sendAction(_ raw: String, using runner: LlamaRunner) {
        let action = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !runner.generating, !runner.loading, !action.isEmpty else { return }
        let snapshotTurns = turns
        guard let prev = snapshotTurns.last else {
            error = "Write the opening beat first."
            return
        }
        busy = true
        error = nil
        rawOutput = nil
        lastStats = ""
        let prompt = StoryLogic.actionPrompt(story, action: action)
        let storySnapshot = story
        runner.generate(prompt: prompt, maxTokens: 900) { [weak self] text, tokens, _ in
            guard let self else { return }
            self.rawOutput = text
            do {
                var turn = try StoryLogic.parseTurn(text, prev: prev, story: storySnapshot)
                turn["player_action"] = action
                turn["player_say"] = action
                turn["player_verbatim"] = true
                var updated = storySnapshot
                var ts = (updated["turns"] as? [[String: Any]]) ?? []
                if !ts.isEmpty { ts[ts.count - 1]["next_action"] = action }
                ts.append(turn)
                updated["turns"] = ts
                if let cal = turn["calendar"] as? [String: Any] { updated["calendar"] = cal }
                if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                self.story = updated
                self.beat = turn
                self.save()
                self.lastStats = runner.stats
                self.error = nil
            } catch {
                self.error = "The model didn't return a usable story beat: \(error.localizedDescription)"
            }
            self.busy = false
            _ = tokens
        }
    }
}

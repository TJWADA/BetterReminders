import Foundation
import SwiftData

enum SpokenSortKind: String {
    case clear
    case borderline
    case catchAll
    case split
}

struct SpokenSortListSpec: Equatable {
    let name: String
    let icon: String
    let colorHex: String
    let description: String
}

struct SpokenSortUtterance: Equatable, Identifiable {
    let id: Int
    let say: String
    let expectedLists: [String]
    let kind: SpokenSortKind
}

struct SpokenSortPreset: Equatable, Identifiable {
    let id: String
    let name: String
    let summary: String
    let lists: [SpokenSortListSpec]
    let utterances: [SpokenSortUtterance]
}

struct SpokenSortResult: Identifiable {
    let id: String
    let say: String
    let expectedLists: [String]
    let actualLists: [String]
    let actualTitles: [String]
    let kind: SpokenSortKind
    let errorMessage: String?

    var passed: Bool {
        errorMessage == nil
            && SpokenSortTestScript.score(expected: expectedLists, actual: actualLists)
    }
}

enum SpokenSortTestScript {
    static func score(expected: [String], actual: [String]) -> Bool {
        let expectedSet = Set(expected.map { $0.lowercased() })
        let actualSet = Set(actual.map { $0.lowercased() })
        return !expectedSet.isEmpty && expectedSet == actualSet
    }

    @MainActor
    static func prepareLists(_ preset: SpokenSortPreset, modelContext: ModelContext) {
        let existing = (try? modelContext.fetch(FetchDescriptor<ReminderList>())) ?? []
        let fixtureNames = Set(preset.lists.map { $0.name.lowercased() })

        for (index, spec) in preset.lists.enumerated() {
            if let match = ListSeeder.findList(named: spec.name, in: existing) {
                match.name = spec.name
                match.icon = spec.icon
                match.colorHex = spec.colorHex
                match.sortOrder = index
                match.isDefault = spec.name == "General"
                match.listDescription = spec.description
            } else {
                let list = ReminderList(
                    name: spec.name,
                    icon: spec.icon,
                    colorHex: spec.colorHex,
                    sortOrder: index,
                    isDefault: spec.name == "General",
                    listDescription: spec.description
                )
                modelContext.insert(list)
            }
        }

        let extras = existing.filter { !fixtureNames.contains($0.name.lowercased()) }
        // #region agent log
        AgentDebugSessionLog.write(
            hypothesisId: "A",
            location: "SpokenSortTestScript.prepareLists",
            message: "before deleting extra lists",
            data: [
                "presetId": preset.id,
                "existing": existing.map(\.name),
                "existingCount": existing.count,
                "extras": extras.map(\.name),
                "extraReminderCounts": extras.map { $0.reminders.count },
            ]
        )
        // #endregion
        for extra in extras {
            modelContext.delete(extra)
        }
        try? modelContext.save()
        // #region agent log
        AgentDebugSessionLog.write(
            hypothesisId: "A",
            location: "SpokenSortTestScript.prepareLists",
            message: "after extra list delete save",
            data: ["presetId": preset.id, "deletedExtras": extras.map(\.name)]
        )
        // #endregion

        let remaining = (try? modelContext.fetch(FetchDescriptor<ReminderList>())) ?? []
        // #region agent log
        AgentDebugSessionLog.write(
            hypothesisId: "C",
            location: "SpokenSortTestScript.prepareLists",
            message: "before clearing remaining reminders",
            data: [
                "remaining": remaining.map(\.name),
                "reminderCounts": remaining.map { $0.reminders.count },
            ]
        )
        // #endregion
        for list in remaining {
            for reminder in list.reminders {
                modelContext.delete(reminder)
            }
        }
        try? modelContext.save()
        // #region agent log
        AgentDebugSessionLog.write(
            hypothesisId: "C",
            location: "SpokenSortTestScript.prepareLists",
            message: "prepareLists finished",
            data: ["presetId": preset.id, "remaining": remaining.map(\.name)]
        )
        // #endregion
    }

    @MainActor
    static func run(
        preset: SpokenSortPreset,
        modelContext: ModelContext,
        processor: ReminderProcessingService,
        onProgress: (Int, Int, String) -> Void
    ) async -> [SpokenSortResult] {
        prepareLists(preset, modelContext: modelContext)
        // #region agent log
        AgentDebugSessionLog.write(
            hypothesisId: "D",
            location: "SpokenSortTestScript.run",
            message: "starting utterances",
            data: ["presetId": preset.id, "utteranceCount": preset.utterances.count]
        )
        // #endregion

        var results: [SpokenSortResult] = []
        for (index, utterance) in preset.utterances.enumerated() {
            // #region agent log
            AgentDebugSessionLog.write(
                hypothesisId: "D",
                location: "SpokenSortTestScript.run",
                message: "before processTranscript",
                data: ["index": index, "say": utterance.say]
            )
            // #endregion
            onProgress(index + 1, preset.utterances.count, utterance.say)
            let placements = await processor.processTranscript(
                utterance.say,
                modelContext: modelContext,
                sendNotification: false
            )
            results.append(
                SpokenSortResult(
                    id: "\(preset.id)-\(utterance.id)",
                    say: utterance.say,
                    expectedLists: utterance.expectedLists,
                    actualLists: placements.map(\.listName),
                    actualTitles: placements.map(\.title),
                    kind: utterance.kind,
                    errorMessage: placements.isEmpty ? processor.lastError : nil
                )
            )
        }
        return results
    }
}

enum AgentDebugSessionLog {
    static func write(
        hypothesisId: String,
        location: String,
        message: String,
        data: [String: Any] = [:]
    ) {
        let payload: [String: Any] = [
            "sessionId": "f863c9",
            "hypothesisId": hypothesisId,
            "location": location,
            "message": message,
            "data": data,
            "timestamp": Int(Date().timeIntervalSince1970 * 1000),
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              let encoded = try? JSONSerialization.data(withJSONObject: payload),
              var line = String(data: encoded, encoding: .utf8) else { return }
        line.append("\n")
        let path = "/Users/tj/Documents/Projects/RemindersPlusPlus/.cursor/debug-f863c9.log"
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        if let bytes = line.data(using: .utf8) {
            try? handle.write(contentsOf: bytes)
        }
    }
}

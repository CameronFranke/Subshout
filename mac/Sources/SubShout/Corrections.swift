import SwiftUI

struct Recognition: Identifiable {
    let id = UUID()
    let text: String
}

/// Only explicitly submitted rules and repeat metadata persist, never a recording or transcript.
struct Correction: Codable, Equatable {
    let rule: String
    let lastTake: UUID
    let repeated: Bool

    func matches(_ candidate: String) -> Bool {
        let saved = rule.components(separatedBy: " => ")
        let proposed = candidate.components(separatedBy: " => ")
        return saved.count == 2 && proposed.count == 2 && saved[1] == proposed[1]
            && saved[0].caseInsensitiveCompare(proposed[0]) == .orderedSame
    }
}

enum CorrectionError: LocalizedError {
    case sameTake, noChange, alreadySaved

    var errorDescription: String? {
        switch self {
        case .sameTake: return "Already counted for this dictation."
        case .noChange: return "Choose a whole phrase in the last recognition and a different spelling."
        case .alreadySaved: return "That alias is already in your vocabulary."
        }
    }
}

struct CorrectionsSheet: View {
    @EnvironmentObject var controller: RecordingController
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var heard = ""
    @State private var spelling = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Corrections").font(.headline)
            Text("Only pairs you submit are remembered on this Mac (up to 32). Repeat a correction on two dictations to suggest an alias. Nothing changes until you add it.")
                .font(.callout).foregroundStyle(.secondary)
            if let take = controller.lastRecognition {
                Text("Last recognition, before aliases").font(.subheadline)
                ScrollView { Text(take.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 64)
                HStack {
                    TextField("Recognized phrase", text: $heard)
                    TextField("Preferred spelling", text: $spelling)
                    Button("Remember") {
                        attempt {
                            try settings.rememberCorrection(heard, as: spelling, in: take)
                            heard = ""
                            spelling = ""
                        }
                    }.disabled(heard.isEmpty || spelling.isEmpty)
                }.disableAutocorrection(true)
            } else {
                Text("Dictate something first to record a correction.")
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            List(settings.corrections, id: \.rule) { item in
                HStack {
                    let pair = Vocabulary.Row(item.rule)
                    Text(pair.heard).lineLimit(2).help(pair.heard)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text(pair.replacement).lineLimit(2).help(pair.replacement)
                    Spacer()
                    if item.repeated {
                        Button("Add to vocabulary") { attempt { try settings.approveCorrection(item) } }
                    } else {
                        Text("Seen once").foregroundStyle(.secondary)
                    }
                    Button("Forget") { attempt { settings.forgetCorrection(item) } }
                }.buttonStyle(.borderless)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .onChange(of: controller.lastRecognition?.id) { _ in
            heard = ""
            spelling = ""
            error = nil
        }
        .padding(20).frame(width: 540, height: 440)
    }

    private func attempt(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

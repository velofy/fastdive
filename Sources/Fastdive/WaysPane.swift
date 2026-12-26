import FastdiveKit
import SwiftUI

/// How the person wants things done. A line is a row that they can write in.
struct WaysPane: View {
    let ways: Ways
    @Bindable var draft: Ways.Draft
    @FocusState private var here: Bool

    var body: some View {
        PanelGroup(note: "They are wishes. Whatever they say, Fastdive asks you before it sends, pays or deletes, and never types a password.") {
            ForEach(ways.lines, id: \.self) { WayRow(ways: ways, line: $0, draft: draft) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("New instruction", text: $draft.new, prompt: Text(ways.lines.isEmpty ? "Use Apple Mail for email" : "Add another one"))
                        .textFieldStyle(.roundedBorder)
                        .focused($here)
                        .onSubmit(add)
                    Button("Add", action: add).buttonStyle(PanelButtons()).disabled(draft.new.allSatisfy(\.isWhitespace))
                }
                if let problem = draft.problem { BrainWord(problem.words(), good: false) }
            }
            .padding(14)
            .onChange(of: draft.new) { if !draft.new.isEmpty { draft.problem = nil } }
        }
        PanelGroup("By Voice", note: "Only you can add one, here or at your Mac. No page, no message and nobody on your phone line can.") {
            PanelRow("“Fastdive, from now on use Apple Mail for email.”", "It says the line back, and keeps it. “Forget that” takes it away again.")
            PanelRow("“Fastdive, what are my instructions?”", "It reads them to you.")
            PanelRow("“Fastdive, forget the one about mail.”", "It removes that one.")
        }
        PanelNote("They go to what Fastdive thinks with. A background job gets only those about language, prices and units.").padding(.horizontal, 2)
            .onDisappear { draft.clear() }
    }

    private func add() {
        ways.addNew()
        here = true
    }
}

/// One of them. It is kept when the person presses Return or goes on somewhere else.
private struct WayRow: View {
    let ways: Ways
    let line: String
    @Bindable var draft: Ways.Draft
    @FocusState private var here: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                TextField("Instruction", text: Binding { draft.changed[line] ?? line } set: { draft.changed[line] = $0; draft.wrong[line] = nil }, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .focused($here)
                    .onSubmit { ways.keep(line) }
                    .onChange(of: here) { if !here { ways.keep(line) } }
                Button("Remove") { ways.remove(line) }.buttonStyle(PanelButtons()).accessibilityLabel("Remove \(line)")
            }
            if let problem = draft.wrong[line] { BrainWord(problem.words(), good: false) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

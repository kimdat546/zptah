import SwiftUI

/// The uncommitted changes (S68), or that there are none (S90).
struct ChangesTab: View {
    let store: AppStore
    let ref: ProjectRef

    private var project: ProjectState { store.project }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem = project.problem, project.sheet == nil { GitNotice(problem: problem, computer: store.computer.name).padding(.top, 12) }
            switch project.changes {
            case .loading:
                RowGroup([0, 1, 2], id: \.self) { _ in SkeletonRow(dot: 22) }.padding(.top, 14)
                    .accessibilityElement().accessibilityLabel("Loading the changes")
            case .failed(let failure):
                ReadFailed(failure: failure, store: store, ref: ref).padding(.top, 14)
            case .value(let changes):
                StaleChanges(store: store, ref: ref).padding(.top, 12)
                if changes.files.isEmpty { clean(changes) } else { list(changes) }
            }
        }
    }

    @ViewBuilder private func list(_ changes: ProjectChanges) -> some View {
        HStack {
            Text(changes.summary).type(.label)
            Spacer()
            if store.canWriteGit {
                let all = changes.unstaged.isEmpty
                Button { store.wait("git") { await store.runGit(ref, all ? .unstageAll : .stageAll) } } label: {
                    Text(all ? "Unstage all" : "Stage all").type(.metaMedium, Tone.accent).touchTarget(height: 18)
                }
                .buttonStyle(PressableStyle())
                .disabled(project.working)
            }
        }
        .frame(minHeight: 24)
        .padding(.top, 12)
        section("Staged", changes.staged, top: 10)
        section("Changes", changes.unstaged, top: changes.staged.isEmpty ? 10 : 19)
        if let file = changes.unstaged.first(where: { !$0.lines.isEmpty }) { preview(file).padding(.top, 14) }
    }

    @ViewBuilder private func section(_ title: String, _ files: [ChangedFile], top: CGFloat) -> some View {
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(title: "\(title) · \(files.count)")
                RowGroup(files) { row($0) }
            }
            .padding(.top, top)
        }
    }

    private func row(_ file: ChangedFile) -> some View {
        HStack(spacing: 0) {
            Button { store.wait("git") { await store.runGit(ref, file.isStaged ? .unstage([file.path]) : .stage([file.path])) } } label: {
                Icon(file.isStaged ? .check : .circle, size: 22)
                    .foregroundStyle(file.isStaged ? Tone.success : file.isPartlyStaged ? Tone.warning : Tone.text)
                    .frame(width: 52)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .disabled(!store.canWriteGit || project.working)
            .opacity(store.canWriteGit ? 1 : 0.4)
            .accessibilityLabel("\(file.isStaged ? "Unstage" : "Stage") \(ProjectPath.name(file.path))")
            .accessibilityHint(store.canWriteGit ? "" : store.computer.status == .online ? "Needs Control" : "Needs the computer to be connected")
            Button { store.path.append(.changes(.diff(ref, path: file.path))) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(HiddenText.name(ProjectPath.name(file.path))).type(.row).lineLimit(1)
                        Text([HiddenText.name(ProjectPath.folder(file.path)), file.status, file.isPartlyStaged ? "partly staged" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).type(.meta, Tone.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(file.stat).type(.labelRegular, Tone.muted)
                }
                .padding(.trailing, 16)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
        }
        .frame(minHeight: 66)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The first changed lines of one file, to open its diff.
    private func preview(_ file: ChangedFile) -> some View {
        let first = file.lines.firstIndex { $0.kind == .add || $0.kind == .del } ?? 0
        let shown = Array(file.lines.dropFirst(max(0, first - 1)).prefix(5))
        return Button { store.path.append(.changes(.diff(ref, path: file.path))) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Icon(.file, size: 18).foregroundStyle(Tone.muted)
                    Text(HiddenText.name(file.path)).type(.metaMedium).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                VStack(spacing: 1) { ForEach(Array(shown.enumerated()), id: \.offset) { PatchLineView(line: $0.element, wraps: false, clips: true) } }
                    .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }

    @ViewBuilder private func clean(_ changes: ProjectChanges) -> some View {
        EmptyState(icon: .success, iconColor: Tone.success, title: "No changes", message: "Your working tree is clean.\nEdits by sessions show up here.", spacing: 10, width: 320)
            .padding(.top, 41)
        if let git = project.git.value {
            RowGroup([0, 1], id: \.self) { index in
                if index == 0 {
                    ListRow(icon: .branch, title: "Branch", value: git.detached ? "Detached at \(git.branch)" : git.branch, trailing: .none)
                } else {
                    ListRow(icon: .commit, title: "Ahead / behind", value: "\(git.ahead) / \(git.behind)", trailing: .none)
                }
            }
            .padding(.top, 28)
            if store.canPushGit, let step = git.syncStep {
                Button { store.wait("git") { await store.askPush(ref, step) } } label: {
                    Label { Text(step == .publish ? "Publish branch" : "Sync") } icon: { Icon(.refresh, size: 18) }
                }
                .buttonStyle(PillButtonStyle(variant: .secondary, height: 50))
                .disabled(project.working)
                .padding(.top, 18)
            }
        }
    }
}

/// The changes or the branch did not come back.
struct ReadFailed: View {
    let failure: FileFailure
    let store: AppStore
    let ref: ProjectRef

    var body: some View {
        if failure == .notRepository {
            GitNotice(problem: .notRepository, computer: store.computer.name)
        } else {
            ReadFailure(store: store, key: "read/project", title: failure == .offline ? "\(store.computer.name) is offline" : "Could not load the changes",
                        problem: ReadProblem(failure == .offline ? "The changes are read from the computer." : "Check the connection, then try again.")) { await store.loadChanges(ref) }
        }
    }
}

extension View {
    /// What could not be read while the computer was away is read once it is back.
    func rereadsChanges(_ store: AppStore, _ ref: ProjectRef) -> some View {
        onChange(of: store.computer.status) { _, now in
            let project = store.project
            let missing = if case .failed = project.changes { true } else { project.stale != nil }
            if now == .online, project.ref == ref, missing { Task { await store.loadChanges(ref) } }
        }
    }
}

/// Over changes or a branch that were read earlier, when reading them again failed.
struct StaleChanges: View {
    let store: AppStore
    let ref: ProjectRef
    /// The diff page, which shows the changes only. The tabs show this next to what they have read, and say themselves
    /// that the computer is away (`GitGate`).
    var saysOffline = false

    var body: some View {
        if saysOffline || store.computer.status == .online, store.project.ref == ref, !saysOffline || store.project.changes.value != nil, let stale = store.project.stale {
            StaleNotice(store: store, key: "read/project",
                        problem: ReadProblem(stale == .offline ? "\(store.computer.name) is offline." : "\(store.computer.name) could not read it again.")) { await store.loadChanges(ref) }
                .padding(.bottom, 14)
        }
    }
}

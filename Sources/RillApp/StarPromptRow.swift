import AppKit
import RillCore
import SwiftUI

/// Drives the one-time star line at the bottom of the panel. The counting
/// lives in RillCore.StarPrompt; this only holds whether the line is up.
@MainActor
@Observable
final class StarPromptModel {
    private(set) var visible = false
    @ObservationIgnored private let prompt = StarPrompt()
    /// Called after the line appears or goes, so the panel can refit.
    @ObservationIgnored var onChange: () -> Void = {}

    /// The panel is about to open: count the day and, on the seventh, put the
    /// line up. It stays until a button is pressed or Rill quits.
    func panelWillOpen() {
        prompt.noteOpened()
        if prompt.isDue {
            prompt.markShown()
            visible = true
        }
    }

    /// The Dashboard counts as a day of use too; the line itself only ever
    /// shows in the panel.
    func dashboardOpened() { prompt.noteOpened() }

    /// The button and the menu items. Starring from a menu before the
    /// seventh day also means the line never shows.
    func star() {
        NSWorkspace.shared.open(Release.repoPage)
        prompt.markShown()
        hide()
    }

    func dismiss() {
        prompt.markShown()
        hide()
    }

    /// Debug (RILL_STAR_PROMPT=1): show the line without counting or storing.
    func preview() { visible = true }

    private func hide() {
        guard visible else { return }
        visible = false
        onChange()
    }
}

/// One line and two small buttons, on the same glass tile as the other cards.
struct StarPromptRow: View {
    let model: StarPromptModel

    var body: some View {
        HStack(spacing: 8) {
            Text(L("喜欢 Rill 吗？", "Enjoying Rill?"))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("不了", "No Thanks"), action: model.dismiss)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
            Button(L("去 GitHub 点 Star", "Star on GitHub"), action: model.star)
                .buttonStyle(.glass)
                .controlSize(.small)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .glassCard()
    }
}

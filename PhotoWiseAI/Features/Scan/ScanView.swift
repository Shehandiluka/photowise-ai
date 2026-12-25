import PhotoWiseCore
import SwiftUI

struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.isScanning { running(model.progress ?? ScanProgress()) } else { finished }
            }
            .padding(16)
        }
        .screenBackground()
        .foregroundStyle(Theme.ink)
        .navigationTitle("Library scan")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder
    private func running(_ p: ScanProgress) -> some View {
        Card {
            Text(p.fraction.formatted(.percent.precision(.fractionLength(0)))).font(.figure).contentTransition(.numericText())
            ProgressView(value: p.fraction).tint(Theme.keep)
            Text(p.isPaused ? tr("Paused") : trCore(p.stage.title)).font(.headline)
            if let seconds = p.estimatedSecondsRemaining {
                Text("About \(Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .wide, maximumUnitCount: 2))) left")
                    .font(.subheadline).foregroundStyle(Theme.secondaryInk)
            }
        }
        Card {
            row(tr("Found in your library"), p.discovered)
            row(tr("Checked"), p.analyzed).accessibilityElement(children: .combine).accessibilityIdentifier("scanChecked")
            row(tr("Skipped"), p.skipped)
            row(tr("Left to check"), p.remaining)
        }
        HStack(spacing: 12) {
            if p.isPaused {
                Button("Resume") { model.resumeScan() }.buttonStyle(QuietButtonStyle(color: Theme.keep))
            } else {
                Button(model.isPausing ? "Pausing…" : "Pause") { model.pauseScan() }.buttonStyle(QuietButtonStyle()).disabled(model.isPausing)
            }
            Button("Stop") { model.cancelScan() }.buttonStyle(QuietButtonStyle(color: Theme.reject))
        }
        Text(NetworkPolicy.shared.allowsScan ? "Previews that are only in iCloud are fetched small, never the originals. Change this in Settings."
            : "Previews kept in iCloud are fetched for a scan on Wi-Fi only. Without it, some items are compared by a small copy, and get a full check later.")
            .font(.footnote).foregroundStyle(Theme.secondaryInk)
        Text("Keep PhotoWise open for the fastest scan. If you leave, it picks up where it stopped when you return.")
            .font(.footnote).foregroundStyle(Theme.secondaryInk)
    }

    private func row(_ title: String, _ value: Int) -> some View {
        LabeledContent(title) { Text(value.formatted()).monospacedDigit().foregroundStyle(Theme.ink) }
            .foregroundStyle(Theme.secondaryInk)
    }

    @ViewBuilder
    private var finished: some View {
        if let s = model.lastSummary, model.scanMessage == nil {
            Card {
                Label(s.coversWholeLibrary ? "Whole library checked" : "Scan finished, with gaps", systemImage: s.coversWholeLibrary ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.headline)
                    .foregroundStyle(s.coversWholeLibrary ? Theme.keep : Theme.caution)
                    .accessibilityIdentifier("scanFinished")
                row(tr("Checked"), s.analyzed)
                row(tr("Skipped"), s.skipped)
                ForEach(s.skipReasons.sorted { $0.value > $1.value }, id: \.key) { reason, n in
                    Text("\(n.formatted()): \(trCore(reason.explanation))").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
                if s.access == .limited {
                    Text("Only the photos you picked were checked, because access is limited.").font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
                if s.unverifiedCandidates > 0 {
                    Text("\(plural(s.unverifiedCandidates, "possible exact copy", "possible exact copies")) could not be confirmed, because the originals are in iCloud. They may appear under Near duplicates instead.")
                        .font(.footnote).foregroundStyle(Theme.secondaryInk)
                }
            }
            Button("See results") { dismiss() }.buttonStyle(PrimaryButtonStyle())
        } else {
            Card {
                Text(model.scanMessage ?? tr("No scan is running.")).font(.headline)
                Text("\(plural(model.stats.analyzed, "item")) checked so far, \(model.stats.pending.formatted()) to go.").foregroundStyle(Theme.secondaryInk)
            }
            Button(model.stats.pending > 0 ? "Continue scan" : "Scan my library") { model.startScan() }.buttonStyle(PrimaryButtonStyle())
        }
    }
}

import SwiftUI

/// The Jobs panel (from 0.48.0): everything running or just finished. Free-book downloads, making an audiobook
/// with a Google voice, converting with Claude, and reading pages on the iPhone. Each running job can be stopped.
struct JobsPanel: View {
    @Environment(Library.self) private var library
    @Environment(ConversionQueue.self) private var conversion
    @Environment(OnDeviceQueue.self) private var onDevice

    private var jobs: JobQueue { JobQueue.shared }
    private var maker: AudiobookMaker { AudiobookMaker.shared }

    /// True when there's anything to show; the Jobs pill appears only then.
    @MainActor
    static func hasJobs(conversion: ConversionQueue, onDevice: OnDeviceQueue) -> Bool {
        !JobQueue.shared.downloads.isEmpty || AudiobookMaker.shared.job != nil
            || conversion.activeBookID != nil || onDevice.activeBookID != nil
    }

    @MainActor
    static func activeCount(conversion: ConversionQueue, onDevice: OnDeviceQueue) -> Int {
        JobQueue.shared.activeCount + (AudiobookMaker.shared.job != nil ? 1 : 0)
            + (conversion.activeBookID != nil ? 1 : 0) + conversion.waiting.count
            + (onDevice.activeBookID != nil ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(jobs.downloads) { job in
                if job.isActive {
                    line(title: job.title, detail: job.state == .adding ? "Adding to your library…" : downloadDetail(job),
                         systemImage: job.isAudio ? "headphones" : "book", fraction: job.fraction) {
                        jobs.cancel(job.id)
                    }
                } else {
                    HStack(alignment: .top) {
                        JobOutcome(job: job).frame(maxWidth: .infinity, alignment: .leading)
                        if case .duplicate = job.state {} else {
                            Button { jobs.dismiss(job.id) } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                                .accessibilityLabel("Clear")
                        }
                    }
                }
            }
            if let job = maker.job, let book = library.book(id: job.bookID) {
                line(title: book.title, detail: "Making the audiobook · chapter \(job.done + 1) of \(job.total)",
                     systemImage: "waveform", fraction: job.total > 0 ? Double(job.done) / Double(job.total) : nil) {
                    maker.stop()
                }
            }
            if let id = conversion.activeBookID, let book = library.book(id: id) {
                line(title: book.title, detail: "Converting with Claude · \(book.convertedCount) of \(book.pageCount) pages"
                     + (conversion.waiting.isEmpty ? "" : " · \(conversion.waiting.count) waiting"),
                     systemImage: "text.viewfinder",
                     fraction: book.pageCount > 0 ? Double(book.convertedCount) / Double(book.pageCount) : nil,
                     stopLabel: "Pause") {
                    conversion.stop()
                }
            }
            if let id = onDevice.activeBookID, let book = library.book(id: id) {
                line(title: book.title, detail: "Reading pages on your iPhone · \(onDevice.done) of \(onDevice.total)",
                     systemImage: "iphone", fraction: onDevice.total > 0 ? Double(onDevice.done) / Double(onDevice.total) : nil,
                     stop: nil)
            }
            if !Self.hasJobs(conversion: conversion, onDevice: onDevice) {
                Text("Nothing running. Downloads, audiobooks you make and conversions show here.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            } else if jobs.downloads.contains(where: { !$0.isActive }) {
                Button("Clear finished") { jobs.clearFinished() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func downloadDetail(_ job: JobQueue.Download) -> String {
        let fmt = ByteCountFormatter()
        let size = job.total > 0 ? "\(fmt.string(fromByteCount: job.done)) of \(fmt.string(fromByteCount: job.total))" : "Starting…"
        return "Downloading · " + size
    }

    private func line(title: String, detail: String, systemImage: String, fraction: Double?,
                      stopLabel: String = "Stop", stop: (() -> Void)?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                if let fraction { ProgressView(value: fraction).tint(Theme.accent).accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let stop {
                Button(stopLabel, action: stop)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityLabel("\(stopLabel) \(title)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

import SwiftUI

final class ShareViewController: UIViewController {
    private var loadTask: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        let access = EnrollmentStore.load()
        let language = ReaderLanguage.preferred(for: access?.tester, defaults: .standard)
        let sharedItems = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        show(
            VStack(spacing: 12) {
                ProgressView(language.label("Opening shared items…", "ಹಂಚಿದ ವಿಷಯ ತೆರೆಯುತ್ತಿದೆ…"))
                Button(language.label("Cancel", "ರದ್ದುಮಾಡಿ"), action: finish)
            }
        )
        loadTask = Task { [weak self] in
            var items = IncomingItems()
            for item in sharedItems {
                guard !Task.isCancelled else { return }
                let attachments = await IncomingItems.read(item.attachments ?? [])
                if attachments.text.isEmpty, let text = item.attributedContentText?.string {
                    items.messages.append(text)
                } else {
                    items.messages.append(contentsOf: attachments.messages)
                }
                items.photos.append(contentsOf: attachments.photos)
            }
            guard !Task.isCancelled, let self else { return }
            show(
                ShareHandoffView(items: items, language: language, finish: finish) { [weak self] in
                    self?.show(
                        MessageTranslationView(
                            text: items.text, api: VillageAPI(), access: access,
                            language: language, photos: items.photos, translatesOnOpen: true
                        ) { [weak self] in self?.finish() })
                })
        }
    }

    private func show<Content: View>(_ content: Content) {
        for child in children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        let hosting = UIHostingController(rootView: content)
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hosting.didMove(toParent: self)
    }

    private func finish() {
        loadTask?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }
}

private struct ShareHandoffView: View {
    let items: IncomingItems
    let language: ReaderLanguage
    let finish: () -> Void
    let workHere: () -> Void
    @State private var preparing = true
    @State private var ready = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VillageLensAI").font(.headline)
            if ready {
                Text(
                    language.label(
                        "Return to VillageLensAI. Your shared items will load on Home.",
                        "ವಿಲೇಜ್‌ಲೆನ್ಸ್‌ಗೆ ಹಿಂತಿರುಗಿ. ಹಂಚಿದ ವಿಷಯ ಮುಖಪುಟದಲ್ಲಿ ತೆರೆಯುತ್ತದೆ."))
            } else if items.isEmpty {
                Text(language.label("No text or photos were shared.", "ಪಠ್ಯ ಅಥವಾ ಫೋಟೋಗಳನ್ನು ಹಂಚಿಲ್ಲ."))
            } else if failed {
                Text(
                    language.label(
                        "Couldn’t prepare the selection. Try fewer photos or use the share sheet.",
                        "ಆಯ್ಕೆಯನ್ನು ಸಿದ್ಧಪಡಿಸಲಾಗಲಿಲ್ಲ. ಕಡಿಮೆ ಫೋಟೋಗಳನ್ನು ಆಯ್ಕೆಮಾಡಿ ಅಥವಾ ಹಂಚಿಕೆ ಪರದೆಯನ್ನು ಬಳಸಿ.")
                )
                .foregroundStyle(.secondary)
                Button(language.label("Try again", "ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ")) {
                    failed = false
                    preparing = true
                }
                Button(language.label("Work in the share sheet", "ಹಂಚಿಕೆ ಪರದೆಯಲ್ಲೇ ಮುಂದುವರಿಯಿರಿ"), action: workHere)
            } else {
                ProgressView(language.label("Preparing shared items…", "ಹಂಚಿದ ವಿಷಯ ಸಿದ್ಧವಾಗುತ್ತಿದೆ…"))
            }
            if preparing && !items.isEmpty {
                Button(language.label("Cancel", "ರದ್ದುಮಾಡಿ"), action: finish)
            } else {
                Button(language.label("Done", "ಮುಗಿಯಿತು"), action: finish).buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: preparing) {
            guard preparing, !items.isEmpty else { return }
            defer { preparing = false }
            do {
                let payloads = try await ShareClipboard.handoff(items)
                try Task.checkCancellation()
                UIPasteboard.general.setItems(
                    payloads.map { [ShareClipboard.itemType.identifier: $0] },
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                ready = true
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

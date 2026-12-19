import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@main
struct VillageLensApp: App {
    @StateObject private var reader = ReaderModel()

    var body: some Scene {
        WindowGroup {
            RootView(reader: reader).tint(Color(red: 0.04, green: 0.46, blue: 0.32))
        }
    }
}

struct VillageLensBuild {
    static let installed = Self(bundle: .main)
    let version: String
    let number: String

    private init?(bundle: Bundle) {
        guard
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let number = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { return nil }
        self.version = version
        self.number = number
    }

    var badge: String { "\(version) (\(number))" }

    func label(_ language: ReaderLanguage) -> String {
        language.label("Version \(version) (build \(number))", "ಆವೃತ್ತಿ \(version) (ಬಿಲ್ಡ್ \(number))")
    }
}

private struct VillageLensTitle: View {
    let language: ReaderLanguage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("VillageLensAI").font(.headline)
            if let build = VillageLensBuild.installed {
                Text(build.badge)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(build.label(language))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct RootView: View {
    @ObservedObject var reader: ReaderModel
    @Environment(\.scenePhase) private var scene

    var body: some View {
        Group {
            if let access = reader.access {
                ReaderView(reader: reader, access: access)
            } else {
                EnrollmentView(reader: reader)
            }
        }
        .task(id: reader.access?.tester) { await reader.refresh() }
        .onChange(of: scene) { _, value in if value == .background { reader.stopActions() } }
        .alert(
            reader.language.label("VillageLensAI", "ವಿಲೇಜ್‌ಲೆನ್ಸ್"),
            isPresented: Binding(
                get: { reader.error != nil }, set: { if !$0 { reader.error = nil } }
            )
        ) {
            Button(reader.language.label("OK", "ಸರಿ"), role: .cancel) { reader.error = nil }
        } message: {
            Text(reader.error ?? "")
        }
    }
}

struct EnrollmentView: View {
    @ObservedObject var reader: ReaderModel
    @State private var tester = "a3"
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tester", selection: $tester) {
                        ForEach(Enrollment.testers, id: \.self) { Text($0.uppercased()).tag($0) }
                    }
                    SecureField("Access code", text: $code)
                        .textContentType(.oneTimeCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Sign in", systemImage: "lock.open") {
                        let entered = code
                        code = ""
                        Task { await reader.enroll(tester: tester, code: entered, invitation: nil) }
                    }.disabled(reader.enrolledBusy || code.isEmpty)
                } header: {
                    Text("Tester setup")
                }
                Section {
                    PasteButton(payloadType: String.self) { values in
                        guard let link = values.first else { return }
                        Task { await reader.enroll(tester: tester, code: "", invitation: link) }
                    }
                    .disabled(reader.enrolledBusy)
                    .accessibilityLabel("Paste VillageLens invitation")
                } footer: {
                    Text("If your helper sent a VillageLens invitation, copy the link and paste it here.")
                }
                if reader.enrolledBusy { ProgressView("Signing in…") }
            }
            .navigationTitle("VillageLensAI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { VillageLensTitle(language: reader.language) }
            }
        }
    }
}

private enum RegionMode {
    case words, sentences, objects
}

private enum ReaderSheet: String, Identifiable {
    case gallery, voiceProfile
    var id: String { rawValue }
}

enum PhotoImportSource: CaseIterable, Hashable {
    case library, camera, file, googleDrive

    enum Picker: Equatable { case library, camera, files }

    var picker: Picker {
        switch self {
        case .library: .library
        case .camera: .camera
        case .file, .googleDrive: .files
        }
    }

    var symbol: String {
        switch self {
        case .library: "photo.on.rectangle"
        case .camera: "camera"
        case .file: "folder"
        case .googleDrive: "externaldrive"
        }
    }

    func title(_ language: ReaderLanguage) -> String {
        switch self {
        case .library: language.label("Photo Library", "ಫೋಟೋ ಸಂಗ್ರಹ")
        case .camera: language.label("Take Photo", "ಫೋಟೋ ತೆಗೆಯಿರಿ")
        case .file: language.label("Choose File", "ಕಡತ ಆಯ್ಕೆಮಾಡಿ")
        case .googleDrive: language.label("Google Drive (in Files)", "Google Drive (ಕಡತಗಳಲ್ಲಿ)")
        }
    }
}

struct ReaderView: View {
    @ObservedObject var reader: ReaderModel
    let access: Enrollment
    @State private var selection: [PhotosPickerItem] = []
    @State private var importedPhotos: [SharedPhoto] = []
    @State private var photoPicker: PhotoImportSource.Picker?
    @State private var selectedFile: URL?
    @State private var sheet: ReaderSheet?
    @State private var showTalk = false
    @State private var showLiveCamera = false
    @State private var mode: RegionMode = .words
    @State private var continuous: RegionMode?
    @State private var automaticShare: Int?
    @AppStorage(ShareClipboard.lastImportedKey) private var lastImportedShare = -1
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize
    private var language: ReaderLanguage { reader.language }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(spacing: 4) {
                        primaryActions
                        readingActions
                        photoOptions
                    }
                    if reader.document != nil { pager }
                    HomeInputView(
                        mode: reader.analysisMode, api: reader.api, access: access,
                        language: language, automaticShare: automaticShare, lastImportedShare: $lastImportedShare,
                        photos: $importedPhotos,
                        canChoosePhoto: reader.document == nil && !reader.busy && !importingPhoto,
                        choosePhoto: { selectPhotoSource(.library) }, openPhoto: openSharedPhoto
                    ) {
                        photoContent
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(ReaderPalette.background)
            .navigationTitle("VillageLensAI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { VillageLensTitle(language: language) }
                ToolbarItem(placement: .topBarLeading) {
                    Button(language.label("Gallery", "ಗ್ಯಾಲರಿ"), systemImage: "photo.on.rectangle.angled") {
                        open(.gallery)
                    }
                    .disabled(importingPhoto)
                }
                ToolbarItem(placement: .topBarTrailing) { settings }
            }
            .navigationDestination(isPresented: $showTalk) {
                LiveTalkView(
                    api: reader.api, access: access, language: language,
                    supportsDeferredTarget: reader.talkSupportsDeferredTarget)
            }
            .navigationDestination(isPresented: $showLiveCamera) {
                LiveCameraView(api: reader.liveCameraAPI, access: access, language: language, mode: reader.analysisMode)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: scene, initial: true) { _, value in
            guard value == .active,
                let change = ShareClipboard.pendingChange(on: .general, after: lastImportedShare),
                automaticShare != change
            else { return }
            reader.stopActions()
            showTalk = false
            showLiveCamera = false
            sheet = nil
            automaticShare = change
        }
        .fullScreenCover(isPresented: presentsPhotoPicker(.camera)) {
            NativeCamera(language: language) { bytes in
                mode = .words
                reader.takePhoto(bytes, imported: false)
            }
        }
        .photosPicker(
            isPresented: presentsPhotoPicker(.library), selection: $selection,
            maxSelectionCount: SharedPhoto.maximumGroupCount, selectionBehavior: .ordered, matching: .images,
            photoLibrary: .shared()
        )
        .sheet(
            item: $sheet, onDismiss: { if reader.explaining || reader.playing { reader.stopActions() } }
        ) { item in
            switch item {
            case .gallery:
                GalleryView(reader: reader) { item in
                    sheet = nil
                    reader.open(item)
                }
            case .voiceProfile:
                VoiceProfileView(tester: access.tester, language: language)
            }
        }
        .onChange(of: reader.playing) { _, playing in if !playing { continuous = nil } }
        .task(id: selection) {
            let chosen = selection
            guard let first = chosen.first else { return }
            defer { if chosen == selection { selection = [] } }
            if chosen.count > 1 {
                importedPhotos.append(
                    contentsOf: chosen.map { item in
                        SharedPhoto { size in
                            guard let bytes = try await item.loadTransferable(type: Data.self) else {
                                throw VillageError.invalidImage
                            }
                            try Task.checkCancellation()
                            return try PhotoData.jpeg(PhotoData.preview(bytes, maxPixelSize: size))
                        }
                    })
                return
            }
            do {
                guard let bytes = try await first.loadTransferable(type: Data.self) else {
                    throw VillageError.invalidImage
                }
                guard !Task.isCancelled else { return }
                mode = .words
                reader.takePhoto(bytes, imported: true)
            } catch { if !Task.isCancelled { reader.present(error) } }
        }
        .fileImporter(isPresented: presentsPhotoPicker(.files), allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): selectedFile = url
            case .failure(let error): reader.present(error)
            }
        }
        .task(id: selectedFile) {
            guard let url = selectedFile else { return }
            defer { if selectedFile == url { selectedFile = nil } }
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    try PhotoData.readFile(url)
                }.value
                try Task.checkCancellation()
                mode = .words
                reader.takePhoto(bytes, imported: true)
            } catch let error as CocoaError where error.code == .fileReadTooLarge {
                if !Task.isCancelled {
                    reader.error = language.label(
                        "Choose an image file 50 MB or smaller.", "50 MB ಅಥವಾ ಅದಕ್ಕಿಂತ ಚಿಕ್ಕ ಚಿತ್ರವನ್ನು ಆಯ್ಕೆಮಾಡಿ.")
                }
            } catch {
                if !Task.isCancelled { reader.present(error) }
            }
        }
    }

    private var primaryActions: some View {
        LazyVGrid(columns: columns(5), spacing: 4) {
            Menu {
                Picker(
                    language.label("Reading language", "ಓದುವ ಭಾಷೆ"),
                    selection: Binding(get: { language }, set: { reader.changeLanguage($0) })
                ) {
                    ForEach(ReaderLanguage.allCases) { option in Text(option.name).tag(option) }
                }
            } label: {
                ReaderControlLabel(title: language == .english ? "EN" : "ಕನ್ನಡ", symbol: "character.bubble")
            }
            .buttonStyle(ReaderControlStyle())
            .accessibilityLabel(language.label("Reading language: English", "ಓದುವ ಭಾಷೆ: ಕನ್ನಡ"))
            Menu {
                ForEach(PhotoImportSource.allCases, id: \.self) { source in
                    Button(source.title(language), systemImage: source.symbol) { selectPhotoSource(source) }
                }
            } label: {
                ReaderControlLabel(title: language.label("Photos", "ಫೋಟೋ"), symbol: "photo")
            }
            .menuOrder(.fixed)
            .buttonStyle(
                ReaderControlStyle(fill: ReaderPalette.photos, border: ReaderPalette.photosBorder))
            readerButton(language.label("Talk", "ಮಾತು"), symbol: "waveform.bubble") {
                reader.stopActions()
                showTalk = true
            }
            .accessibilityLabel(language.label("Live Talk", "ನೇರ ಮಾತುಕತೆ"))
            .disabled(!reader.talkEnabled)
            readerButton(language.label("Live", "ಲೈವ್"), symbol: "video") {
                reader.stopActions()
                showLiveCamera = true
            }
            .accessibilityLabel(language.label("Live Camera", "ಲೈವ್ ಕ್ಯಾಮೆರಾ"))
            readerButton(
                reader.recording ? language.label("Finish", "ಮುಗಿಸಿ") : language.label("Ask", "ಕೇಳಿ"),
                symbol: reader.recording ? "stop.circle.fill" : "mic",
                selected: reader.recording
            ) { reader.question() }
            .disabled(
                reader.questionPending
                    || !(reader.document?.retained == true || reader.document?.demo != nil))
        }
        .disabled(reader.busy || importingPhoto)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.label("Home actions", "ಮುಖಪುಟದ ಕ್ರಿಯೆಗಳು"))
    }

    private var readingActions: some View {
        LazyVGrid(columns: columns(4), spacing: 4) {
            continuousButton(.words, title: language.label("Words", "ಪದಗಳು"), symbol: "play.circle")
            continuousButton(.sentences, title: language.label("Lines", "ಸಾಲುಗಳು"), symbol: "play.square")
            readerButton(
                language.label("Object", "ವಸ್ತು"), symbol: "viewfinder", selected: mode == .objects
            ) {
                chooseMode(.objects)
                if reader.document?.detailReady != true { reader.requestExplanation(playWhenReady: false) }
            }
            .disabled(reader.document == nil)
            readerButton(
                language.label("Explain", "ಅರ್ಥ"), symbol: "lightbulb",
                selected: reader.showingExplanation
                    && (reader.explaining || reader.activeExplanationPassage != nil)
            ) {
                continuous = nil
                mode = .words
                if reader.showingExplanation
                    && (reader.explaining || reader.activeExplanationPassage != nil)
                {
                    reader.stopActions()
                } else {
                    reader.requestExplanation()
                }
            }
            .disabled(reader.document == nil)
        }
        .disabled(reader.busy || importingPhoto)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.label("Reading actions", "ಓದುವ ಕ್ರಿಯೆಗಳು"))
    }

    private var photoOptions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                analysisModeMenu
                photoLanguageMenu
                Spacer(minLength: 0)
                StageBar(reader: reader, compact: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    analysisModeMenu
                    photoLanguageMenu
                }
                StageBar(reader: reader)
            }
        }
    }

    private var analysisModeMenu: some View {
        Menu {
            Picker(language.label("Analysis mode", "ವಿಶ್ಲೇಷಣಾ ವಿಧಾನ"), selection: $reader.analysisMode) {
                ForEach(AnalysisMode.allCases) { mode in Text(mode.title(language)).tag(mode) }
            }
        } label: {
            photoOptionLabel(reader.analysisMode.title(language))
        }
        .accessibilityLabel(language.label("Analysis mode", "ವಿಶ್ಲೇಷಣಾ ವಿಧಾನ"))
        .accessibilityValue(reader.analysisMode.title(language))
    }

    private var photoLanguageMenu: some View {
        let value = reader.source == .automatic ? language.label("Auto", "ಸ್ವಯಂ") : reader.source.displayName
        return Menu {
            Picker(language.label("Photo language", "ಫೋಟೋದ ಭಾಷೆ"), selection: $reader.source) {
                ForEach(SourceLanguage.allCases) { option in
                    Text(option == .automatic ? language.label("Auto", "ಸ್ವಯಂ") : option.displayName).tag(option)
                }
            }
        } label: {
            photoOptionLabel(language.label("Photo · \(value)", "ಫೋಟೋ · \(value)"))
        }
        .disabled(reader.busy)
        .accessibilityLabel(language.label("Photo language", "ಫೋಟೋದ ಭಾಷೆ"))
        .accessibilityValue(value)
    }

    private func photoOptionLabel(_ title: String) -> some View {
        Label(title, systemImage: "chevron.down")
            .font(.caption.weight(.semibold))
            .frame(minWidth: 44, minHeight: 44)
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var photoContent: some View {
        if reader.recording {
            Label(
                language.label("Recording. Tap Ask to finish.", "ದಾಖಲಾಗುತ್ತಿದೆ. ಮುಗಿಸಲು ಕೇಳಿ ಒತ್ತಿ."),
                systemImage: "mic.fill"
            ).font(.subheadline).foregroundStyle(.red)
        } else if reader.questionPending {
            ProgressView(language.label("Preparing your answer…", "ಉತ್ತರ ಸಿದ್ಧವಾಗುತ್ತಿದೆ…"))
        }
        if importingPhoto {
            ProgressView(language.label("Opening photo…", "ಫೋಟೋ ತೆರೆಯುತ್ತಿದೆ…"))
        } else if reader.busy, reader.document == nil {
            ProgressView(language.label("Preparing your photo…", "ಫೋಟೋ ಸಿದ್ಧವಾಗುತ್ತಿದೆ…"))
                .frame(maxWidth: .infinity).padding(.vertical, 28)
        }
        if reader.canRetryCapture {
            Button(language.label("Retry photo", "ಫೋಟೋ ಮರುಪ್ರಯತ್ನಿಸಿ"), systemImage: "arrow.clockwise") {
                reader.retryCapture()
            }.buttonStyle(.bordered)
        }
        if let document = reader.document {
            documentView(document).id(document.id)
        }

    }

    private func selectPhotoSource(_ source: PhotoImportSource) {
        reader.stopActions()
        photoPicker = source.picker
    }

    private var pager: some View {
        let items = reader.gallery
        let index = items.firstIndex { $0.id == reader.document?.id }
        return HStack(spacing: 8) {
            pagerButton(offset: -1, index: index, items: items)
            VStack(spacing: 2) {
                Text(reader.document?.label ?? language.label("Saved pages", "ಉಳಿಸಿದ ಪುಟಗಳು"))
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                if let index {
                    Text("\(index + 1) / \(items.count)").font(.caption).monospacedDigit().foregroundStyle(
                        .secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            if (reader.busy && reader.document != nil) || reader.processing || reader.reviewing {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(language.label("Preparing reading", "ಓದು ಸಿದ್ಧವಾಗುತ್ತಿದೆ"))
            }
            pagerButton(offset: 1, index: index, items: items)
        }
        .disabled(reader.busy)
    }

    private func pagerButton(offset: Int, index: Int?, items: [GalleryItem]) -> some View {
        let target = index.map { $0 + offset } ?? (offset > 0 ? 0 : -1)
        return Button {
            guard items.indices.contains(target) else { return }
            reader.open(items[target])
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(ReaderControlStyle())
        .disabled(!items.indices.contains(target))
        .accessibilityLabel(
            offset < 0
                ? language.label("Previous saved page", "ಹಿಂದಿನ ಪುಟ")
                : language.label("Next saved page", "ಮುಂದಿನ ಪುಟ"))
    }

    private var settings: some View {
        Menu {
            Section {
                if reader.talkEnabled {
                    Button(language.label("Voice profile", "ಧ್ವನಿ ಪ್ರೊಫೈಲ್"), systemImage: "waveform") {
                        open(.voiceProfile)
                    }
                }
                Button(
                    language.label("Sign out", "ನಿರ್ಗಮಿಸಿ"), systemImage: "rectangle.portrait.and.arrow.right"
                ) {
                    reader.signOut()
                }
            } header: {
                if let build = VillageLensBuild.installed {
                    Text(build.label(language))
                }
            }
        } label: {
            Label(access.tester.uppercased(), systemImage: "person.crop.circle")
        }
        .accessibilityLabel(language.label("Tester settings", "ಬಳಕೆದಾರ ಸೆಟ್ಟಿಂಗ್‌ಗಳು"))
        .accessibilityValue(access.tester.uppercased())
    }

    private func readerButton(
        _ title: String, symbol: String, selected: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { ReaderControlLabel(title: title, symbol: symbol) }
            .buttonStyle(ReaderControlStyle(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 44), spacing: 4),
            count: typeSize.isAccessibilitySize ? min(3, count) : count)
    }

    private var importingPhoto: Bool { !selection.isEmpty || selectedFile != nil }

    private func presentsPhotoPicker(_ picker: PhotoImportSource.Picker) -> Binding<Bool> {
        Binding(
            get: { photoPicker == picker },
            set: { showing in
                if showing {
                    photoPicker = picker
                } else if photoPicker == picker {
                    photoPicker = nil
                }
            })
    }

    private func continuousButton(_ target: RegionMode, title: String, symbol: String) -> some View {
        let playing = reader.playing && continuous == target
        let regions = target == .words ? reader.document?.words : reader.document?.lines
        return readerButton(
            playing ? language.label("Stop", "ನಿಲ್ಲಿಸಿ") : title,
            symbol: playing ? "stop.fill" : symbol, selected: playing
        ) {
            if playing {
                reader.stopActions()
                continuous = nil
            } else {
                mode = target
                continuous = target
                reader.readAll(words: target == .words)
            }
        }
        .accessibilityLabel(
            playing
                ? language.label("Stop reading", "ಓದುವುದನ್ನು ನಿಲ್ಲಿಸಿ")
                : (target == .words
                    ? language.label("Read words aloud", "ಪದಗಳನ್ನು ಓದಿ")
                    : language.label("Read sentences aloud", "ವಾಕ್ಯಗಳನ್ನು ಓದಿ"))
        )
        .disabled(
            !playing
                && ((regions ?? []).isEmpty && (reader.document?.initial?.verifiedRegions ?? []).isEmpty)
        )
        .contextMenu {
            Button(
                target == .words
                    ? language.label("Tap words", "ಪದಗಳನ್ನು ಸ್ಪರ್ಶಿಸಿ")
                    : language.label("Tap lines", "ಸಾಲುಗಳನ್ನು ಸ್ಪರ್ಶಿಸಿ")
            ) { chooseMode(target) }
        }
    }

    private func chooseMode(_ target: RegionMode) {
        reader.stopActions()
        reader.dismissExplanation()
        reader.focus = nil
        reader.text = nil
        continuous = nil
        mode = target
    }

    private func open(_ item: ReaderSheet) {
        reader.stopActions()
        sheet = item
    }

    private func openSharedPhoto(_ photo: SharedPhoto) async throws {
        let bytes = try await photo.load(1600)
        try Task.checkCancellation()
        mode = .words
        reader.takePhoto(bytes, imported: true)
    }

    @ViewBuilder private func documentView(_ document: ReaderDocument) -> some View {
        let explanation =
            reader.selectedStage == 1
            ? document.explanation : document.stages[reader.selectedStage] ?? document.explanation
        if document.demo == nil, document.initial != nil, !document.retained {
            Text(language.label("This photo is available here only.", "ಈ ಫೋಟೋ ಇಲ್ಲಿ ಮಾತ್ರ ಲಭ್ಯವಿದೆ."))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if mode == .objects, reader.explaining {
            ProgressView(language.label("Finding objects…", "ವಸ್ತುಗಳನ್ನು ಹುಡುಕುತ್ತಿದೆ…"))
        } else if mode == .objects, reader.explanationUnavailable {
            Text(
                language.label(
                    "Object details are unavailable. Tap Object to try again.",
                    "ವಸ್ತುವಿನ ವಿವರ ಸಿಗಲಿಲ್ಲ. ಮತ್ತೆ ವಸ್ತು ಒತ್ತಿ.")
            )
            .font(.subheadline).foregroundStyle(.secondary)
        }
        let regions = regions(for: document)
        if mode == .objects, !regions.isEmpty {
            Text(
                language.label(
                    "Tap a blue box to read and explain that area.",
                    "ಈ ಭಾಗವನ್ನು ಓದಿ ಅರ್ಥಮಾಡಿಕೊಳ್ಳಲು ನೀಲಿ ಚೌಕವನ್ನು ಸ್ಪರ್ಶಿಸಿ.")
            )
            .font(.subheadline).foregroundStyle(.secondary)
        } else if reader.explaining, reader.showingExplanation {
            ProgressView(language.label("Preparing the explanation…", "ವಿವರಣೆ ಸಿದ್ಧವಾಗುತ್ತಿದೆ…"))
        }
        ReadingImage(
            document: document, regions: regions, focus: reader.focus, objects: mode == .objects
        ) { region in
            continuous = nil
            if mode == .objects {
                reader.readObject(region)
            } else {
                reader.readRegion(region, meaning: true, allowContext: mode == .words)
            }
        }
        if reader.showingExplanation {
            InlineExplanation(reader: reader)
        } else if let text = reader.text, !text.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    if let spoken = reader.spokenPhotoLanguage {
                        Text(spoken.displayName).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text(text).font(.title3).textSelection(.enabled)
                    if let translation = reader.textTranslation {
                        ResultExport(text: translation, filename: "VillageLens-translation", language: language)
                    }
                }
                Spacer(minLength: 0)
                if reader.playing {
                    Button(language.label("Stop", "ನಿಲ್ಲಿಸಿ"), systemImage: "stop.circle") {
                        reader.stopActions()
                    }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
            }.readerCard()
        } else if reader.selectedStage > 1, let explanation, let text = explanation.explanation {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    reader.speak(text, suggested: language.voice)
                } label: {
                    Label(text, systemImage: "speaker.wave.2")
                }.buttonStyle(.plain)
                TranslatableResultActions(
                    text: text, source: language, filename: "VillageLens-explanation",
                    language: language, api: reader.api, access: access)
            }.readerCard()
        }
        if !document.photoText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            PhotoTextTranslation(
                text: document.photoText, api: reader.api, access: access, language: language)
        }
        if document.initial != nil, !document.failures.isDisjoint(with: Set(1...3)), !reader.processing {
            Button(
                language.label("Retry detailed reading", "ವಿವರವಾದ ಓದನ್ನು ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ"),
                systemImage: "arrow.clockwise"
            ) { reader.retryReading() }.buttonStyle(.bordered)
        }
        if !document.conversation.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(document.conversation) { turn in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(turn.question).font(.subheadline).foregroundStyle(.secondary)
                        Button {
                            reader.speak(turn.answerKn, suggested: language.voice)
                        } label: {
                            Label(turn.answerKn, systemImage: "speaker.wave.2")
                        }.buttonStyle(.plain)
                    }
                }
            }.readerCard()
        }
        if regions.isEmpty, !reader.processing, !reader.explaining, !reader.explanationUnavailable {
            Text(
                mode == .objects
                    ? language.label("No selectable objects here.", "ಆಯ್ಕೆ ಮಾಡಬಹುದಾದ ವಸ್ತುಗಳಿಲ್ಲ.")
                    : language.label("No selectable text here.", "ಆಯ್ಕೆ ಮಾಡಬಹುದಾದ ಪಠ್ಯವಿಲ್ಲ.")
            )
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func regions(for document: ReaderDocument) -> [ReadingRegion] {
        switch mode {
        case .words: document.words
        case .sentences: document.lines.isEmpty ? document.words : document.lines
        case .objects: document.objects(in: language)
        }
    }
}

private enum ReaderPalette {
    static let background = color(0x101418)
    static let button = color(0x26323b)
    static let border = color(0x52606d)
    static let photos = color(0x244c69)
    static let photosBorder = color(0x7bcaff)
    static let selected = color(0x5b4c08)
    static let selectedBorder = color(0xfff36a)
    static let idle = color(0x46515b)
    static let idleBorder = color(0x64717d)
    static let local = color(0xe5bc27)
    static let greens = [color(0xb9e8a9), color(0x82d996), color(0x39ad68), color(0x167a45)]
    static let reviewBorder = color(0x55d38a)
    static let failed = color(0x5c4c3e)
    static let failedBorder = color(0x9b7048)
    static let secondary = color(0xc7d1da)

    static func color(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct ReaderControlLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.body.weight(.semibold)).accessibilityHidden(true)
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.76)
        }
        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 50)
    }
}

struct ReaderControlStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var selected = false
    var fill = ReaderPalette.button
    var border = ReaderPalette.border

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.white)
            .background(selected ? ReaderPalette.selected : fill, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? ReaderPalette.selectedBorder : border, lineWidth: 2)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.65 : (enabled ? 1 : 0.5))
    }
}

private struct InlineExplanation: View {
    @ObservedObject var reader: ReaderModel
    private var language: ReaderLanguage { reader.language }

    var body: some View {
        if let error = reader.explanationError {
            Text(error).font(.subheadline).foregroundStyle(.secondary).readerCard()
        }
        if !reader.explanationPassages.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if let mode = reader.explanationResultMode {
                    Text(mode.title(language)).font(.caption).foregroundStyle(.secondary)
                }
                Button(
                    reader.activeExplanationPassage != nil
                        ? language.label("Stop", "ನಿಲ್ಲಿಸಿ") : language.label("Hear explanation", "ವಿವರಣೆ ಕೇಳಿ"),
                    systemImage: reader.activeExplanationPassage == nil ? "speaker.wave.2" : "stop.circle"
                ) {
                    if reader.activeExplanationPassage != nil {
                        reader.stopActions()
                    } else {
                        reader.playExplanation(from: 0)
                    }
                }
                .buttonStyle(.bordered)
                if reader.explanationAudioUnavailable {
                    Text(
                        language.label(
                            "Audio is unavailable. The explanation is below.",
                            "ಧ್ವನಿ ಲಭ್ಯವಿಲ್ಲ. ವಿವರಣೆ ಕೆಳಗಿದೆ.")
                    )
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(Array(reader.explanationPassages.enumerated()), id: \.offset) { index, passage in
                    let active = reader.activeExplanationPassage == index
                    Button {
                        reader.playExplanation(from: index)
                    } label: {
                        Text(passage.text)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(
                                active ? ReaderPalette.selected : .clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .foregroundStyle(active ? ReaderPalette.selectedBorder : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                TranslatableResultActions(
                    text: reader.explanationPassages.map(\.text).joined(separator: "\n\n"),
                    source: language, filename: "VillageLens-explanation", language: language,
                    api: reader.api, access: reader.access)
            }.readerCard()
        } else if reader.explanationUnavailable {
            VStack(alignment: .leading, spacing: 8) {
                Text(language.label("The explanation is unavailable.", "ವಿವರಣೆ ಲಭ್ಯವಿಲ್ಲ."))
                Button(language.label("Try again", "ಮತ್ತೆ ಪ್ರಯತ್ನಿಸಿ"), systemImage: "arrow.clockwise") {
                    reader.requestExplanation()
                }.buttonStyle(.bordered)
            }.readerCard()
        }
    }
}

extension View {
    fileprivate func readerCard() -> some View {
        self.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct StageBar: View {
    @ObservedObject var reader: ReaderModel
    var compact = false
    private var language: ReaderLanguage { reader.language }

    var body: some View {
        HStack(spacing: compact ? 3 : 6) {
            ForEach(1...3, id: \.self) { stage in
                let state = progress(stage)
                bar(stage, state: state)
                    .accessibilityLabel(stageName(stage))
                    .accessibilityValue(description(state))
            }
            let review = progress(4)
            Button {
                reader.selectStage(4)
            } label: {
                bar(4, state: review)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(
                reader.document?.retained != true || reader.document?.stages[3] == nil || reader.reviewing
            )
            .accessibilityLabel(language.label("Request strongest reading", "ಉತ್ತಮ ಓದನ್ನು ಕೇಳಿ"))
            .accessibilityValue(description(review))
            if let clock = reader.analysisClock {
                if let ended = clock.endedAt {
                    seconds(clock.seconds(at: ended))
                } else {
                    TimelineView(.periodic(from: clock.startedAt, by: 1)) { context in
                        seconds(clock.seconds(at: context.date))
                    }
                }
            } else if !compact {
                Text("—").font(.caption.monospacedDigit()).foregroundStyle(ReaderPalette.secondary)
                    .frame(minWidth: 44, alignment: .trailing).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language.label("Reading progress", "ಓದುವ ಪ್ರಗತಿ"))
    }

    private func progress(_ stage: Int) -> ReaderStageState {
        ReaderStageState.status(
            stage, initial: reader.document?.initial != nil || reader.document?.demo != nil,
            stages: reader.document?.stages ?? [:], failures: reader.document?.failures ?? [])
    }

    private func bar(_ stage: Int, state: ReaderStageState) -> some View {
        let fill: Color =
            switch state {
            case .available, .consensus: ReaderPalette.greens[stage - 1]
            case .local: ReaderPalette.local
            case .failed, .inconclusive: ReaderPalette.failed
            case .pending, .reviewAvailable: ReaderPalette.idle
            }
        let stroke: Color =
            switch state {
            case .failed, .inconclusive: ReaderPalette.failedBorder
            case .local: ReaderPalette.color(0xffe071)
            default: stage == 4 ? ReaderPalette.reviewBorder : ReaderPalette.idleBorder
            }
        return RoundedRectangle(cornerRadius: 5).fill(fill)
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(stroke, lineWidth: 1) }
            .frame(width: compact ? (stage == 4 ? 18 : 13) : nil, height: 14)
            .frame(maxWidth: compact ? nil : .infinity)
            .accessibilityElement(children: .ignore)
    }

    private func seconds(_ count: Int) -> some View {
        Text("\(count)s")
            .font(.caption.monospacedDigit()).foregroundStyle(ReaderPalette.secondary)
            .frame(minWidth: compact ? 28 : 44, alignment: .trailing)
            .accessibilityLabel(language.label("Elapsed time", "ಕಳೆದ ಸಮಯ"))
            .accessibilityValue(Text(language.label("\(count) seconds", "\(count) ಸೆಕೆಂಡುಗಳು")))
    }

    private func stageName(_ stage: Int) -> String {
        switch stage {
        case 1: language.label("First reading", "ಮೊದಲ ಓದು")
        case 2: language.label("Second reading", "ಎರಡನೇ ಓದು")
        default: language.label("Third reading", "ಮೂರನೇ ಓದು")
        }
    }

    private func description(_ state: ReaderStageState) -> String {
        switch state {
        case .local: language.label("Initial reading available", "ಮೊದಲ ಓದು ಲಭ್ಯವಿದೆ")
        case .available: language.label("Ready", "ಸಿದ್ಧವಾಗಿದೆ")
        case .consensus: language.label("Validated consensus", "ದೃಢಪಡಿಸಿದ ಒಮ್ಮತ")
        case .failed: language.label("Unavailable", "ಲಭ್ಯವಿಲ್ಲ")
        case .inconclusive: language.label("Uncertain", "ಅನಿಶ್ಚಿತ")
        case .pending: language.label("Waiting", "ಕಾಯುತ್ತಿದೆ")
        case .reviewAvailable: language.label("Tap to request", "ಕೇಳಲು ಒತ್ತಿ")
        }
    }
}

struct ReadingImage: View {
    let document: ReaderDocument
    let regions: [ReadingRegion]
    let focus: ImageBox?
    let objects: Bool
    let select: (ReadingRegion) -> Void
    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        let ratio = document.dimensions.width / max(1, document.dimensions.height)
        GeometryReader { geometry in
            let maxWidth = geometry.size.width
            let maxHeight = geometry.size.height
            let width = min(maxWidth, maxHeight * ratio)
            let fitted = CGSize(width: width, height: width / ratio)
            let scale = min(5, max(1, zoom * pinch))
            let position = bounded(
                CGSize(width: offset.width + drag.width, height: offset.height + drag.height),
                scale: scale, frame: geometry.size, fitted: fitted)
            ZStack {
                Color(uiColor: .tertiarySystemFill)
                let visible = regions.compactMap { region -> (ReadingRegion, CGRect)? in
                    guard let box = region.box?.scaled(from: document.dimensions, into: fitted) else {
                        return nil
                    }
                    return (region, box)
                }
                Image(uiImage: document.image).resizable()
                    .frame(width: fitted.width, height: fitted.height)
                    .overlay {
                        Canvas { context, _ in
                            let outline = objects ? ReaderPalette.photosBorder : Color.green.opacity(0.75)
                            for (region, bounds) in visible {
                                let selected = region.box == focus
                                let shape = Path(roundedRect: bounds, cornerRadius: 3)
                                if objects { context.fill(shape, with: .color(outline.opacity(0.12))) }
                                context.stroke(
                                    shape, with: .color(selected ? .yellow : outline),
                                    lineWidth: selected ? 2 : (objects ? 2 : 1))
                            }
                            if let box = focus?.scaled(from: document.dimensions, into: fitted) {
                                context.stroke(
                                    Path(roundedRect: box, cornerRadius: 3), with: .color(.yellow), lineWidth: 2)
                            }
                        }.allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        if let index = Self.hit(at: location, boxes: visible.map(\.1)) {
                            select(visible[index].0)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(objects ? "Object regions" : "Readable photograph")
                    .accessibilityChildren {
                        ForEach(Array(visible.enumerated()), id: \.offset) { _, target in
                            Button(target.0.text) { select(target.0) }
                        }
                    }
                    .scaleEffect(scale)
                    .offset(position)
            }
            .clipped()
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        zoom = min(5, max(1, zoom * value.magnification))
                        offset = bounded(offset, scale: zoom, frame: geometry.size, fitted: fitted)
                    }
            )
            .gesture(
                DragGesture()
                    .updating($drag) { value, state, _ in if zoom > 1 { state = value.translation } }
                    .onEnded { value in
                        if zoom > 1 {
                            offset = bounded(
                                CGSize(
                                    width: offset.width + value.translation.width,
                                    height: offset.height + value.translation.height),
                                scale: zoom, frame: geometry.size, fitted: fitted)
                        }
                    }, including: Self.panMask(zoom: zoom))
        }
        .frame(height: min(440, max(210, 340 / max(0.6, ratio))))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    static func hit(at point: CGPoint, boxes: [CGRect]) -> Int? {
        let hits = boxes.indices.filter { boxes[$0].contains(point) }
        if !hits.isEmpty {
            return hits.min { boxes[$0].width * boxes[$0].height < boxes[$1].width * boxes[$1].height }
        }
        return boxes.indices.filter { boxes[$0].insetBy(dx: -4, dy: -4).contains(point) }.min {
            let left = boxes[$0]
            let right = boxes[$1]
            return hypot(left.midX - point.x, left.midY - point.y)
                < hypot(right.midX - point.x, right.midY - point.y)
        }
    }

    static func panMask(zoom: CGFloat) -> GestureMask {
        zoom > 1 ? .all : .subviews
    }

    private func bounded(_ point: CGSize, scale: CGFloat, frame: CGSize, fitted: CGSize) -> CGSize {
        let x = max(0, (fitted.width * scale - frame.width) / 2)
        let y = max(0, (fitted.height * scale - frame.height) / 2)
        return CGSize(width: min(x, max(-x, point.width)), height: min(y, max(-y, point.height)))
    }
}

struct GalleryView: View {
    @ObservedObject var reader: ReaderModel
    let open: (GalleryItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = "all"
    private var language: ReaderLanguage { reader.language }

    var body: some View {
        NavigationStack {
            List {
                if reader.reviewer {
                    Picker(language.label("Tester", "ಬಳಕೆದಾರ"), selection: $filter) {
                        Text(language.label("All", "ಎಲ್ಲರೂ")).tag("all")
                        ForEach(Enrollment.testers, id: \.self) { Text($0.uppercased()).tag($0) }
                    }
                }
                if reader.galleryLoading && reader.gallery.isEmpty { ProgressView() }
                ForEach(items) { item in
                    Button {
                        open(item)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.kind == "demo" ? "book.closed" : "photo")
                                .foregroundStyle(.tint)
                                .frame(width: 28).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.captureCode ?? item.label).font(.headline)
                                if item.captureCode != nil {
                                    Text(item.label).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                if !reader.galleryLoading && items.isEmpty {
                    Text(language.label("No captures here yet.", "ಇನ್ನೂ ಯಾವುದೇ ಫೋಟೋಗಳಿಲ್ಲ."))
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(language.label("Gallery", "ಗ್ಯಾಲರಿ"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.label("Done", "ಆಯಿತು")) { dismiss() }
                }
            }
            .refreshable { await reader.refreshGallery() }
            .task {
                if reader.gallery.isEmpty && !reader.galleryLoading { await reader.refreshGallery() }
            }
        }
    }

    private var items: [GalleryItem] {
        reader.gallery.filter { filter == "all" || $0.testerId == filter }
    }
}

import LocalAuthentication
import PhotosUI
import QuickLook
import SwiftUI

/// Face ID (or the passcode when Face ID can't be used) for locked notes.
enum NotoLock {
    static func authenticate(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// The note's text view in SwiftUI.
struct NotoTextView: UIViewRepresentable {
    let controller: NotoEditorController
    var focusOnAppear = false

    func makeUIView(context: Context) -> UITextView {
        let view = controller.textView
        if focusOnAppear {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        DispatchQueue.main.async { controller.fitPictures() }
    }
}

/// A note open for editing: ‹ back, undo and redo, the ellipsis menu, and ✓ to close the keyboard.
struct NotoEditorView: View {
    let noteID: UUID
    var isNew = false

    private var store: NotoStore { .shared }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemScheme
    @State private var state = NotoEditorState()
    @State private var controller: NotoEditorController?
    @State private var confirmDelete = false
    @State private var moving = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var showScanner = false
    @State private var importingFile = false
    @State private var copied = false

    private var note: NotoNote? { store.note(noteID) }
    private var isUnlocked: Bool { !(note?.locked ?? false) || store.unlocked.contains(noteID) }

    private var scheme: ColorScheme {
        switch note?.theme {
        case "dark": .dark
        case "light": .light
        default: systemScheme
        }
    }

    var body: some View {
        content
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .environment(\.colorScheme, scheme)
            .toolbarColorScheme(note?.theme == nil ? nil : scheme, for: .navigationBar)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .overlay {
                // The app switcher's picture never shows a locked note.
                if note?.locked == true, scenePhase != .active {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    controller?.saveNow()
                    if note?.locked == true { store.unlocked.remove(noteID) }
                }
            }
            .onChange(of: state.request) { _, request in
                guard let request else { return }
                state.request = nil
                switch request {
                case .photos: showPhotos = true
                case .camera: showCamera = true
                case .scan: showScanner = true
                case .file: importingFile = true
                }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                Task {
                    var images: [UIImage] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { images.append(image) }
                    }
                    controller?.insertPictures(images)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                NotoCamera { image in
                    showCamera = false
                    if let image { controller?.insertPictures([image]) }
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner { pages in
                    showScanner = false
                    controller?.insertPictures(pages)
                }
                .ignoresSafeArea()
            }
            .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { controller?.insertFile(url) }
            }
            .quickLookPreview(Binding(get: { state.preview }, set: { state.preview = $0 }))
            .sheet(isPresented: $moving) {
                NotoFolderPicker(title: "移動") { folder in
                    store.move([noteID], to: folder)
                }
            }
            .confirmationDialog("このメモを削除しますか？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("削除", role: .destructive) {
                    controller?.saveNow()
                    store.moveToTrash([noteID])
                    dismiss()
                }
            } message: {
                Text("最近削除した項目に7日間残ります。")
            }
            // Also when a sheet or the camera covers it: save only. Leaving the note is handled by NotoRootView.
            .onDisappear { controller?.saveNow() }
            .sensoryFeedback(.success, trigger: copied)
    }

    @ViewBuilder
    private var content: some View {
        if isUnlocked {
            if let controller {
                NotoTextView(controller: controller, focusOnAppear: isNew)
                    .ignoresSafeArea(.container, edges: .bottom)
            } else {
                Color.clear.onAppear {
                    controller = NotoEditorController(noteID: noteID, state: state)
                }
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Color(uiColor: NotoTheme.accent))
                Text("このメモはロックされています")
                    .font(.headline)
                Button("ロックを解除") { unlock() }
                    .buttonStyle(.glassProminent)
                    .tint(Color(uiColor: NotoTheme.accent))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task { unlock() }
        }
    }

    private func unlock() {
        Task {
            if await NotoLock.authenticate("ロックされたメモを開きます") { store.unlocked.insert(noteID) }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isUnlocked, controller != nil {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { controller?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!state.canUndo)
                    .accessibilityLabel("取り消す")
                Button { controller?.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!state.canRedo)
                    .accessibilityLabel("やり直す")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { menu }
            if state.keyboardShown {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        controller?.textView.resignFirstResponder()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color(uiColor: NotoTheme.accent))
                    .accessibilityLabel("キーボードを閉じる")
                }
            }
        }
    }

    private var menu: some View {
        Menu {
            ControlGroup {
                Button { state.request = .scan } label: { Label("スキャン", systemImage: "doc.viewfinder") }
                Button {
                    store.update(noteID) { $0.pinned.toggle() }
                } label: {
                    Label(note?.pinned == true ? "ピン解除" : "ピン留め", systemImage: note?.pinned == true ? "pin.slash" : "pin")
                }
                Button { toggleLock() } label: {
                    Label(note?.locked == true ? "ロック解除" : "ロック", systemImage: note?.locked == true ? "lock.open" : "lock")
                }
            }
            Button {
                UIPasteboard.general.string = controller?.plainText ?? ""
                copied.toggle()
            } label: { Label("全文をコピー", systemImage: "doc.on.doc") }
            Button {
                controller?.textView.findInteraction?.presentFindNavigator(showingReplace: false)
            } label: { Label("メモ内を検索", systemImage: "magnifyingglass") }
            Button { moving = true } label: { Label("移動", systemImage: "folder") }
            Button {
                store.update(noteID) { $0.theme = scheme == .dark ? "light" : "dark" }
            } label: {
                Label(scheme == .dark ? "ライトテーマにする" : "ダークテーマにする", systemImage: scheme == .dark ? "sun.max" : "moon")
            }
            if note?.theme != nil {
                Button {
                    store.update(noteID) { $0.theme = nil }
                } label: { Label("アプリの外観に合わせる", systemImage: "circle.lefthalf.filled") }
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("削除", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("その他")
    }

    /// Locking needs the device's authentication to be set up; unlocking for good asks for it.
    private func toggleLock() {
        Task {
            guard await NotoLock.authenticate(note?.locked == true ? "メモのロックを外します" : "メモをロックします") else { return }
            controller?.saveNow()
            store.update(noteID) { note in
                note.locked.toggle()
                if note.locked { note.preview = "" }
            }
            store.unlocked.insert(noteID)
            if note?.locked == false, let controller {
                store.save(noteID, content: controller.textView.attributedText)
            }
        }
    }
}

/// The camera, for a picture to put in the note.
struct NotoCamera: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void

        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}

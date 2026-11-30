import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers
import ZIPFoundation

@main struct LivePairImporterApp: App {
    var body: some Scene { WindowGroup { ImportView() } }
}
struct Pair: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let photo: URL
    let movie: URL
}
struct ImportError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
struct ArchiveLoader {
    static func load(_ urls: [URL], into root: URL) throws -> [Pair] {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for source in urls {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let dest = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let copy = dest.appendingPathComponent(source.lastPathComponent)
            try fm.copyItem(at: source, to: copy)
            if source.pathExtension.lowercased() == "zip" {
                let archive = try Archive(url: copy, accessMode: .read)
                var total: UInt64 = 0
                for entry in archive {
                    total += UInt64(entry.uncompressedSize)
                    guard total <= 1_000_000_000, entry.type != .symlink else { throw ImportError(message: "压缩包过大或包含不支持的链接") }
                    let target = dest.appendingPathComponent(entry.path).standardizedFileURL
                    guard target.path.hasPrefix(dest.standardizedFileURL.path + "/") else { throw ImportError(message: "压缩包路径无效") }
                }
                try fm.unzipItem(at: copy, to: dest)
                try fm.removeItem(at: copy)
            }
        }
        guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var photos: [String: URL] = [:], movies: [String: URL] = [:]
        for case let url as URL in files {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let ext = url.pathExtension.lowercased()
            let key = url.deletingPathExtension().path.lowercased()
            if ["jpg", "jpeg", "heic"].contains(ext) { photos[key] = url }
            if ["mov", "mp4"].contains(ext) { movies[key] = url }
        }
        var pairs: [Pair] = []
        for key in photos.keys.sorted() {
            if let photo = photos[key], let movie = movies[key] {
                pairs.append(Pair(name: photo.deletingPathExtension().lastPathComponent, photo: photo, movie: movie))
            }
        }
        guard !pairs.isEmpty else { throw ImportError(message: "包内没有找到同名 JPG＋MOV 配对。请选择之前提供的 .pvt.zip 或全套配对 ZIP；只有原图和未配对 MP4 的素材包不能直接导入。") }
        return pairs
    }
}
struct ArchivePicker: UIViewControllerRepresentable {
    let completion: (Result<[URL], Error>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (Result<[URL], Error>) -> Void
        init(_ completion: @escaping (Result<[URL], Error>) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { completion(.success(urls)) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(.success([])) }
    }
}
@MainActor final class ValidationGate {
    var continuation: CheckedContinuation<PHLivePhoto, Error>?
    func finish(_ result: Result<PHLivePhoto, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}
struct LivePreview: UIViewRepresentable {
    let photo: PHLivePhoto
    func makeUIView(context: Context) -> PHLivePhotoView { let v = PHLivePhotoView(); v.contentMode = .scaleAspectFit; return v }
    func updateUIView(_ view: PHLivePhotoView, context: Context) { view.livePhoto = photo }
}
@MainActor final class ImportModel: ObservableObject {
    @Published var pairs: [Pair] = []
    @Published var statuses: [UUID: String] = [:]
    @Published var saved: Set<UUID> = []
    @Published var preview: PHLivePhoto?
    @Published var busy = false
    @Published var message = "直接选之前的 .pvt.zip 或全套配对 ZIP，无需解压，也无需逐张选择。"
    private var roots: [URL] = []
    deinit { for root in roots { try? FileManager.default.removeItem(at: root) } }
    func load(_ urls: [URL]) async {
        guard !urls.isEmpty, !busy else { return }
        busy = true; defer { busy = false }
        message = "正在读取文件并解压…"; preview = nil
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        roots.append(root)
        do {
            let result = try await Task.detached { try ArchiveLoader.load(urls, into: root) }.value
            pairs = result; statuses = [:]; saved = []
            message = "已找到 \(result.count) 组。点一次全部保存，即可逐组验证并导入。"
        } catch { message = "读取失败：\(error.localizedDescription)" }
    }
    func validate(_ pair: Pair) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            let gate = ValidationGate(); gate.continuation = continuation
            let request = PHLivePhoto.request(withResourceFileURLs: [pair.photo, pair.movie], placeholderImage: nil, targetSize: CGSize(width: 900, height: 1200), contentMode: .aspectFit) { live, info in
                if (info[PHLivePhotoInfoIsDegradedKey] as? NSNumber)?.boolValue == true { return }
                let detail = (info[PHLivePhotoInfoErrorKey] as? NSError)?.localizedDescription
                Task { @MainActor in
                    if let live { gate.finish(.success(live)) }
                    else { gate.finish(.failure(ImportError(message: detail ?? "苹果接口无法识别这组实况文件"))) }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard gate.continuation != nil else { return }
                PHLivePhoto.cancelRequest(withRequestID: request)
                gate.finish(.failure(ImportError(message: "验证超时，请重试")))
            }
        }
    }
    func show(_ pair: Pair) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { preview = try await validate(pair); message = "\(pair.name) 验证通过，长按预览播放。" }
        catch { message = "预览失败：\(error.localizedDescription)" }
    }
    func saveAll() async {
        guard !busy, !pairs.isEmpty else { return }; busy = true; defer { busy = false }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else { message = "请在系统设置里允许本 App 添加照片。"; return }
        var failures = 0
        for (index, pair) in pairs.enumerated() where !saved.contains(pair.id) {
            statuses[pair.id] = "验证中"; message = "正在处理 \(index + 1)/\(pairs.count)：\(pair.name)"
            do {
                let live = try await validate(pair); preview = live
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions(); options.shouldMoveFile = false
                    req.addResource(with: .photo, fileURL: pair.photo, options: options)
                    req.addResource(with: .pairedVideo, fileURL: pair.movie, options: options)
                }
                saved.insert(pair.id); statuses[pair.id] = "已保存"
            } catch { failures += 1; statuses[pair.id] = "失败：\(error.localizedDescription)" }
        }
        message = "完成：已保存 \(saved.count)/\(pairs.count) 组；本次失败 \(failures) 组。失败原因显示在对应项目下。"
    }
}
struct ImportView: View {
    @StateObject private var model = ImportModel()
    @State private var picker = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "livephoto").font(.system(size: 44)).foregroundStyle(.blue)
                    Text("ZIP 一次导入，全部保存相册").font(.headline)
                    Text("支持 .pvt.zip、包含多组 .pvt 的 ZIP，以及同名 JPG＋MOV 普通文件夹 ZIP。文件无需提前解压。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("选择 ZIP 压缩包") { picker = true }.buttonStyle(.borderedProminent).disabled(model.busy)
                    if model.busy { ProgressView() }
                    Text(model.message).font(.callout).textSelection(.enabled)
                    ForEach(model.pairs) { pair in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Text(pair.name); Spacer(); Button("预览") { Task { await model.show(pair) } }.disabled(model.busy) }
                            Text(model.statuses[pair.id] ?? "待导入").font(.caption).foregroundStyle(.secondary)
                        }.padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if let live = model.preview { LivePreview(photo: live).frame(height: 300) }
                    Button("全部保存到相册") { Task { await model.saveAll() } }.buttonStyle(.borderedProminent)
                        .disabled(model.busy || model.pairs.isEmpty || model.saved.count == model.pairs.count)
                    Text("v1.1 · 全部在本机处理，不重新压缩照片或视频。验证失败会显示原因，不会悄悄保存成静态照片。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }.navigationTitle("实况导入")
            .sheet(isPresented: $picker) {
                ArchivePicker { result in
                    picker = false
                    switch result {
                    case .success(let urls): Task { await model.load(urls) }
                    case .failure(let error): model.message = "文件选择失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }
}

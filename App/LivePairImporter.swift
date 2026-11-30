import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

@main struct LivePairImporterApp: App {
    var body: some Scene { WindowGroup { ImportView() } }
}
struct LivePreview: UIViewRepresentable {
    let photo: PHLivePhoto
    func makeUIView(context: Context) -> PHLivePhotoView {
        let v = PHLivePhotoView(); v.contentMode = .scaleAspectFit; return v
    }
    func updateUIView(_ v: PHLivePhotoView, context: Context) { v.livePhoto = photo }
}
@MainActor final class ImportModel: ObservableObject {
    @Published var photo: URL?
    @Published var movie: URL?
    @Published var preview: PHLivePhoto?
    @Published var message = "选择同一组 JPG 和 MOV；本工具不重新压缩文件。"
    @Published var busy = false
    private let work = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    deinit { try? FileManager.default.removeItem(at: work) }
    func choose(_ urls: [URL]) {
        guard !busy else { return }
        preview = nil
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.lowercased()
                guard ["jpg", "jpeg", "heic", "mov", "mp4"].contains(ext) else { continue }
                let copy = work.appendingPathComponent(UUID().uuidString + "." + ext)
                try FileManager.default.copyItem(at: url, to: copy)
                if ["jpg", "jpeg", "heic"].contains(ext) { photo = copy } else { movie = copy }
            }
            message = photo != nil && movie != nil ? "文件齐全，请验证并预览。" : "已选一个文件，请继续选择另一个。"
        } catch { message = "读取失败：\(error.localizedDescription)" }
    }
    func validate() {
        guard let photo, let movie, !busy else { return }
        busy = true; preview = nil; message = "正在用苹果 PHLivePhoto 接口验证…"
        PHLivePhoto.request(withResourceFileURLs: [photo, movie], placeholderImage: nil,
                            targetSize: CGSize(width: 900, height: 1200), contentMode: .aspectFit) { [weak self] live, info in
            if (info[PHLivePhotoInfoIsDegradedKey] as? NSNumber)?.boolValue == true { return }
            let detail = (info[PHLivePhotoInfoErrorKey] as? NSError)?.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                self.busy = false; self.preview = live
                self.message = live != nil ? "苹果接口验证通过。长按预览；确认后保存到相册。" : "验证未通过：\(detail ?? "这两个文件不能组成 Live Photo")"
            }
        }
    }
    func save() async {
        guard preview != nil, let photo, let movie, !busy else { return }
        busy = true; defer { busy = false }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            message = "未获得添加照片权限，请在系统设置里允许。"; return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions(); options.shouldMoveFile = false
                req.addResource(with: .photo, fileURL: photo, options: options)
                req.addResource(with: .pairedVideo, fileURL: movie, options: options)
            }
            message = "保存成功。请在照片 App 中确认 LIVE 标记并长按播放。"
        } catch { message = "保存失败：\(error.localizedDescription)" }
    }
}
struct ImportView: View {
    @StateObject private var model = ImportModel()
    @State private var picker = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "livephoto").font(.system(size: 48)).foregroundStyle(.blue)
                    Text("将配对照片与视频保存为一张实况照片").font(.headline)
                    Text("先在文件 App 中解压配对包，再选择里面同名的 JPG 与 MOV。可分两次选择。请选择同一组。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("选择 JPG 和 MOV") { picker = true }.buttonStyle(.borderedProminent)
                    VStack(alignment: .leading) {
                        Label(model.photo == nil ? "尚未选择照片" : "照片已就绪", systemImage: "photo")
                        Label(model.movie == nil ? "尚未选择视频" : "视频已就绪", systemImage: "video")
                    }
                    Button("验证并预览") { model.validate() }.buttonStyle(.bordered)
                        .disabled(model.photo == nil || model.movie == nil || model.busy)
                    if let live = model.preview { LivePreview(photo: live).frame(height: 360) }
                    if model.busy { ProgressView() }
                    Text(model.message).font(.callout).textSelection(.enabled)
                    Button("保存到相册") { Task { await model.save() } }.buttonStyle(.borderedProminent)
                        .disabled(model.preview == nil || model.busy)
                    Text("所有处理均在本机完成，不上传文件，不重新编码照片或视频。").font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }.navigationTitle("实况导入")
            .fileImporter(isPresented: $picker, allowedContentTypes: [.jpeg, .heic, .quickTimeMovie, .mpeg4Movie], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): model.choose(urls)
                case .failure(let error): model.message = error.localizedDescription
                }
            }
        }
    }
}

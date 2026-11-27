import PhotosUI
import SwiftUI

/// 换图的对象：歌手照片，或者一张专辑（这些歌）的封面
struct ArtTarget: Hashable {
    var isArtist: Bool
    var artist: String
    var album: String
    var songIds: [String]
}

/// 歌手头像：有照片用照片，没有用这位歌手某首歌的封面（对应鸿蒙版 ArtistsPage 里的头像）
struct ArtistImg: View {
    @Environment(PlayerService.self) private var player
    let name: String
    let cover: String
    let color: String
    var size: CGFloat = 48

    var body: some View {
        let _ = player.library.artistVer // 照片补上后刷新
        if let img = ImageCache.shared.image(player.library.artistPhotoURL(name)) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            CoverImg(cover: cover, color: color, size: size, circle: true)
        }
    }
}

/// 换图面板（对应鸿蒙版 LibraryPages.ets 的 ArtPicker）：从相册选，或者从联网搜到的候选图里挑
struct ArtPickerSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    let target: ArtTarget
    @State private var query = ""
    @State private var items: [ArtCandidate] = []
    @State private var loading = false
    @State private var msg = ""
    @State private var busy = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HStack(spacing: 8) {
                        TextField(target.isArtist ? "歌手名" : "歌手 + 专辑名", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        Button("搜索") { Task { await search() } }
                            .buttonStyle(.bordered)
                    }
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("从相册选择", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)

                    if loading {
                        ProgressView().padding(.top, 30)
                    } else if !msg.isEmpty {
                        Text(msg).font(.subheadline).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).padding(.top, 30)
                    } else if !items.isEmpty {
                        Text("联网找到的图片，点一张换上").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                            ForEach(items) { c in
                                Button { Task { await apply(url: c.url) } } label: { cell(c) }
                                    .buttonStyle(.plain)
                                    .disabled(busy)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .navigationTitle(target.isArtist ? "更换歌手照片" : "更换封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
        .task {
            query = target.isArtist ? target.artist
                : "\(target.artist == UNKNOWN_ARTIST ? "" : target.artist + " ")\(target.album)"
            await search()
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                busy = true
                let data = try? await item.loadTransferable(type: Data.self)
                busy = false
                if let data, let img = UIImage(data: data) {
                    finish(img)
                } else {
                    player.toast = "读不了这张图片，换一张试试"
                }
                photo = nil
            }
        }
    }

    private func cell(_ c: ArtCandidate) -> some View {
        VStack(spacing: 4) {
            AsyncImage(url: URL(string: c.thumb)) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color(.secondarySystemFill)
            }
            .frame(width: 100, height: 100)
            .clipShape(target.isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 8)))
            Text(c.label).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true
        msg = ""
        items = []
        do {
            items = target.isArtist ? try await OnlineArt.artistCandidates(q) : try await OnlineArt.albumCandidates(q)
            if items.isEmpty { msg = "没搜到，换个关键词试试，或者从相册选" }
        } catch {
            msg = "联网搜索失败，检查网络后再试，或者从相册选"
        }
        loading = false
    }

    private func apply(url: String) async {
        guard !busy else { return }
        busy = true
        let img = try? await OnlineArt.download(url)
        busy = false
        if let img {
            finish(img)
        } else {
            player.toast = "图片下载失败，换一张试试"
        }
    }

    private func finish(_ img: UIImage) {
        let ok = target.isArtist ? player.changeArtistPhoto(target.artist, img)
            : player.changeAlbumCover(target.songIds, img)
        player.toast = ok ? "已更换" : "图片保存失败，换一张试试"
        if ok { dismiss() }
    }
}

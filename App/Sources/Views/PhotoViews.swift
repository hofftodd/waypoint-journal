import SwiftUI
import PhotosUI
import SwiftData
import JournalStore
import JournalPlatform

/// Loads picked items into `JournalPhoto`s. Uses the shared library so the asset identifier
/// comes back, which links the photo to the user's library on every device.
@MainActor
enum PickedPhotos {
    static func load(_ items: [PhotosPickerItem]) async -> [JournalPhoto] {
        var photos: [JournalPhoto] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let photo = PhotoImport.makePhoto(data: data, localIdentifier: item.itemIdentifier) else { continue }
            photos.append(photo)
        }
        return photos
    }
}

/// A day's photos: add any from the library, star the important ones, caption them,
/// choose the featured one, and accept or dismiss suggestions.
struct DayPhotosSection: View {
    @Bindable var day: JournalDay
    @Environment(\.modelContext) private var context
    @State private var picked: [PhotosPickerItem] = []

    private var accepted: [JournalPhoto] { day.sortedPhotos.filter(\.accepted) }
    private var suggested: [JournalPhoto] { day.sortedPhotos.filter { !$0.accepted } }

    var body: some View {
        Section {
            if !accepted.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(accepted) { photo in
                            PhotoTile(photo: photo, isFeatured: day.featuredPhoto?.id == photo.id)
                                .contextMenu {
                                    Button(photo.isImportant ? "Unstar" : "Star as important", systemImage: "star") {
                                        photo.isImportant.toggle()
                                    }
                                    Button(day.featuredPhoto?.id == photo.id ? "Stop featuring" : "Make featured photo",
                                           systemImage: "photo.badge.checkmark") {
                                        day.featuredPhoto = day.featuredPhoto?.id == photo.id ? nil : photo
                                    }
                                    Button("Remove from day", systemImage: "minus.circle", role: .destructive) {
                                        if day.featuredPhoto?.id == photo.id { day.featuredPhoto = nil }
                                        context.delete(photo)
                                    }
                                }
                        }
                    }
                }
                .frame(height: 150)
            }
            if !suggested.isEmpty {
                Text("Suggested").font(.caption).foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(suggested) { photo in
                            VStack(spacing: 4) {
                                PhotoTile(photo: photo, isFeatured: false).opacity(0.85)
                                HStack {
                                    Button("Skip") { context.delete(photo) }
                                    Button("Add") { photo.accepted = true }.bold()
                                }
                                .buttonStyle(.borderless).font(.caption)
                            }
                        }
                    }
                }
                .frame(height: 175)
            }
            PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) {
                Label("Add photos", systemImage: "photo.badge.plus")
            }
        } header: {
            Text("Photos")
        } footer: {
            if !accepted.isEmpty {
                #if os(macOS)
                Text("Right-click a photo to star it, feature it or remove it.")
                #else
                Text("Touch and hold a photo to star it, feature it or remove it.")
                #endif
            }
        }
        .onChange(of: picked) {
            let items = picked
            picked = []
            Task {
                let next = (day.photos ?? []).map(\.order).max() ?? -1
                for (offset, photo) in await PickedPhotos.load(items).enumerated() {
                    photo.order = next + 1 + offset
                    context.insert(photo)
                    photo.day = day
                }
            }
        }
    }
}

struct PhotoTile: View {
    @Bindable var photo: JournalPhoto
    let isFeatured: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let image = photo.thumbnail.flatMap(PlatformImage.init(data:)) {
                Image(platformImage: image).resizable().scaledToFill()
                    .frame(width: 120, height: 120).clipShape(.rect(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary).frame(width: 120, height: 120)
            }
            HStack(spacing: 2) {
                if isFeatured { Image(systemName: "photo.badge.checkmark.fill") }
                if photo.isImportant { Image(systemName: "star.fill") }
            }
            .font(.caption).padding(5)
            .foregroundStyle(.white).shadow(radius: 2)
        }
        .overlay(alignment: .bottom) {
            TextField("Caption", text: $photo.caption, prompt: Text("Caption"))
                .labelsHidden()
                .font(.caption2).lineLimit(1)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(.thinMaterial, in: .rect(cornerRadius: 4))
                .padding(4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(photo.caption.isEmpty ? "Photo" : photo.caption)
    }
}

/// Featured photo for a trip: pick from the trip's day photos (important first) or the library.
struct FeaturedPhotoPicker: View {
    let candidates: [JournalPhoto]
    let current: JournalPhoto?
    let set: (JournalPhoto?) -> Void
    @Environment(\.modelContext) private var context
    @State private var picked: PhotosPickerItem?

    var body: some View {
        Menu {
            if !candidates.isEmpty {
                Section("From this trip") {
                    ForEach(candidates.prefix(30)) { photo in
                        Button(photo.caption.isEmpty ? (photo.takenAt?.formatted(date: .abbreviated, time: .shortened) ?? "Photo") : photo.caption,
                               systemImage: photo.isImportant ? "star.fill" : "photo") { set(photo) }
                    }
                }
            }
            if current != nil {
                Button("No featured photo", systemImage: "xmark", role: .destructive) { set(nil) }
            }
        } label: {
            Label(current == nil ? "Choose featured photo" : "Change featured photo", systemImage: "photo.badge.checkmark")
        }
        PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) {
            Label("Featured photo from library", systemImage: "photo.on.rectangle")
        }
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            Task {
                if let photo = await PickedPhotos.load([item]).first {
                    context.insert(photo)
                    set(photo)
                }
            }
        }
    }
}

/// Wide header image for a day or trip with a featured photo.
struct FeaturedHeader: View {
    let photo: JournalPhoto?

    var body: some View {
        if let photo, let image = (photo.displayImage ?? photo.thumbnail).flatMap(PlatformImage.init(data:)) {
            Image(platformImage: image).resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: 220).clipped()
                .listRowInsets(EdgeInsets())
        }
    }
}

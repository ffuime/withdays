import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Artwork from Apple's catalog (the iTunes Search API, no key) for songs that don't carry their own. Found
/// pictures are kept in Caches/LirioArtwork.
enum ArtworkLookup {
    private struct Response: Decodable {
        struct Result: Decodable {
            let trackName: String?
            let artistName: String?
            let artworkUrl100: String?
        }

        let results: [Result]
    }

    private static var folder: URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LirioArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func image(for song: GoSong, size: CGFloat) async -> UIImage? {
        let file = folder.appendingPathComponent(song.cacheKey + ".jpg")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) { return image }
        guard !song.title.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: "\(song.title) \(song.artist)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "15"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "JP"),
        ]
        guard let url = components?.url,
              let fetched = try? await URLSession.shared.data(from: url),
              let response = try? JSONDecoder().decode(Response.self, from: fetched.0) else { return nil }
        let title = LRCLIB.normalize(song.title)
        guard let match = response.results.first(where: {
            LRCLIB.normalize($0.trackName ?? "") == title && LRCLIB.artistMatches($0.artistName ?? "", song.artist)
        }), let small = match.artworkUrl100 else { return nil }
        let pixels = Int(min(1000, size * 2))
        let large = small.replacingOccurrences(of: "100x100bb", with: "\(pixels)x\(pixels)bb")
        guard let artURL = URL(string: large),
              let picture = try? await URLSession.shared.data(from: artURL),
              let image = UIImage(data: picture.0) else { return nil }
        let imageData = picture.0
        try? imageData.write(to: file, options: .atomic)
        return image
    }
}

/// The background behind the lyrics: the artwork filling the screen, blurred and darkened; or, as the other
/// style, soft blobs of the artwork's colours drifting and turning slowly over it. A new song's artwork fades in over
/// the old one. Still when Reduce Motion or Low Power Mode is on.
struct LirioBackground: View {
    enum Style: String, CaseIterable, Identifiable {
        case artwork
        case motion

        var id: String { rawValue }

        var label: String {
            switch self {
            case .artwork: "ジャケット"
            case .motion: "動く色"
            }
        }
    }

    let image: UIImage?
    let style: Style

    private struct Layer: Identifiable {
        let id = UUID()
        let picture: UIImage
    }

    /// The pictures drawn, oldest first: the newest fades in on top, and the older ones go once it's in.
    @State private var layers: [Layer] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var identity: ObjectIdentifier? { image.map(ObjectIdentifier.init) }
    private var moves: Bool { style == .motion && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                ForEach(layers) { layer in
                    picture(layer.picture, size: geo.size)
                        .transition(.opacity)
                }
                LinearGradient(
                    colors: [.black.opacity(0.38), .black.opacity(0.24), .black.opacity(0.48)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: moves)
        .task(id: identity) {
            guard let image else { return }
            let made = await Task.detached(priority: .userInitiated) { Self.soften(image) }.value
            guard !Task.isCancelled, let made else { return }
            let layer = Layer(picture: made)
            withAnimation(.easeInOut(duration: layers.isEmpty ? 0.5 : 1.0)) { layers.append(layer) }
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                if let index = layers.firstIndex(where: { $0.id == layer.id }) { layers.removeFirst(index) }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(_ picture: UIImage, size: CGSize) -> some View {
        ZStack {
            Image(uiImage: picture)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.2)
            if moves {
                moving(picture, size: size)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Five round, soft-edged blobs of the artwork, each turning, swelling and wandering at its own pace.
    private func moving(_ picture: UIImage, size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<Self.blobs.count, id: \.self) { i in
                    blob(picture, index: i, time: t, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .saturation(1.35)
            .drawingGroup()
        }
    }

    private struct Blob {
        let scale: Double
        let spin: Double
        let speedX: Double
        let speedY: Double
        let reachX: Double
        let reachY: Double
        let phase: Double
        let opacity: Double
    }

    private static let blobs: [Blob] = [
        Blob(scale: 1.35, spin: 0.020, speedX: 0.050, speedY: 0.041, reachX: 0.30, reachY: 0.22, phase: 0.0, opacity: 0.95),
        Blob(scale: 1.10, spin: -0.028, speedX: 0.037, speedY: 0.058, reachX: 0.42, reachY: 0.30, phase: 1.9, opacity: 0.85),
        Blob(scale: 0.95, spin: 0.034, speedX: 0.063, speedY: 0.045, reachX: 0.38, reachY: 0.34, phase: 3.7, opacity: 0.8),
        Blob(scale: 0.80, spin: -0.040, speedX: 0.071, speedY: 0.052, reachX: 0.45, reachY: 0.38, phase: 5.2, opacity: 0.75),
        Blob(scale: 1.20, spin: 0.016, speedX: 0.029, speedY: 0.033, reachX: 0.25, reachY: 0.28, phase: 2.6, opacity: 0.7),
    ]

    private func blob(_ picture: UIImage, index: Int, time t: Double, size: CGSize) -> some View {
        let spec = Self.blobs[index]
        let side = CGFloat(spec.scale) * size.height
        let angle = t * spec.spin * 2 * Double.pi + spec.phase
        let x = CGFloat(cos(t * spec.speedX + spec.phase) * spec.reachX) * size.width
        let y = CGFloat(sin(t * spec.speedY + spec.phase * 1.3) * spec.reachY) * size.height
        let swell = CGFloat(1 + 0.07 * sin(t * 0.21 + spec.phase))
        return Image(uiImage: picture)
            .resizable()
            .interpolation(.high)
            .frame(width: side, height: side)
            .rotationEffect(.radians(angle))
            .mask {
                RadialGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.8), location: 0.45),
                        .init(color: .clear, location: 1),
                    ],
                    center: .center, startRadius: 0, endRadius: side / 2
                )
            }
            .scaleEffect(swell)
            .opacity(spec.opacity)
            .offset(x: x, y: y)
    }

    /// The artwork made small and blurred once, so it can be drawn large and soft every frame cheaply.
    nonisolated private static func soften(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let scale = 96 / max(input.extent.width, input.extent.height)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = small.clampedToExtent()
        blur.radius = 7
        let color = CIFilter.colorControls()
        color.inputImage = blur.outputImage
        color.saturation = 1.35
        guard let output = color.outputImage?.cropped(to: small.extent) else { return nil }
        let context = CIContext()
        guard let result = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: result)
    }
}

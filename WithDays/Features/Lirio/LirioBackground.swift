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
/// style, colours from the artwork drifting slowly. Still when Reduce Motion or Low Power Mode is on.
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

    @State private var blurred: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var identity: ObjectIdentifier? { image.map(ObjectIdentifier.init) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let blurred {
                    Group {
                        if style == .motion && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled {
                            moving(blurred, size: geo.size)
                        } else {
                            Image(uiImage: blurred)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .scaleEffect(1.15)
                        }
                    }
                    .id(identity)
                    .transition(.opacity)
                }
                LinearGradient(
                    colors: [.black.opacity(0.42), .black.opacity(0.3), .black.opacity(0.5)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: identity)
        .animation(.easeInOut(duration: 0.5), value: style)
        .task(id: identity) {
            guard let image else {
                blurred = nil
                return
            }
            let made = await Task.detached(priority: .userInitiated) { Self.soften(image) }.value
            guard !Task.isCancelled else { return }
            blurred = made
        }
        .accessibilityHidden(true)
    }

    /// Four copies of the softened artwork, large, turning slowly at different speeds about different points.
    private func moving(_ picture: UIImage, size: CGSize) -> some View {
        let side = max(size.width, size.height) * 1.5
        return TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    layer(picture, index: i, time: t, side: side, width: size.width)
                }
            }
            .frame(width: size.width, height: size.height)
            .saturation(1.2)
        }
    }

    private static let speeds: [Double] = [0.045, -0.032, 0.026, -0.052]
    private static let radii: [Double] = [0.18, 0.24, 0.3, 0.12]
    private static let scales: [Double] = [1, 0.9, 0.8, 0.7]

    private func layer(_ picture: UIImage, index i: Int, time t: Double, side: CGFloat, width: CGFloat) -> some View {
        let phase = Double(i) * 1.7
        let radius = Self.radii[i] * Double(width)
        let length = CGFloat(Self.scales[i]) * side
        let angle = t * Self.speeds[i] * 2 * Double.pi + phase
        let x = CGFloat(cos(t * 0.05 + phase) * radius)
        let y = CGFloat(sin(t * 0.04 + phase) * radius)
        return Image(uiImage: picture)
            .resizable()
            .interpolation(.high)
            .frame(width: length, height: length)
            .rotationEffect(.radians(angle))
            .offset(x: x, y: y)
            .opacity(i == 0 ? 1 : 0.7)
            .blendMode(i == 0 ? .normal : .plusLighter)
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

import SwiftUI

struct MediaArtworkView: View {
    let url: String
    let type: MediaType
    var width: CGFloat = 68

    private var height: CGFloat {
        type == .live ? width : width * 1.5
    }

    private var imageURL: URL? {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: clean),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return nil
        }
        return parsed
    }

    private var symbol: String {
        switch type {
        case .live: return "tv.fill"
        case .vod: return "film.fill"
        case .series: return "play.rectangle.fill"
        }
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.gray.opacity(0.18))

            Image(systemName: symbol)
                .font(.system(size: 25))
                .foregroundColor(.secondary)
        }
    }

    var body: some View {
        Group {
            if let imageURL {
                AsyncImage(url: imageURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .empty, .failure:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .background(Color.gray.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        }
    }
}

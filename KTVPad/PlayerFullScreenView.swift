import SwiftUI
import AVFoundation

/// 全屏播放：轻点屏幕退出
struct PlayerFullScreenView: View {
    let song: Song
    let player: AVPlayer
    var onExit: () -> Void

    @State private var showHint = true

    var body: some View {
        ZStack {
            Color.black

            PlayerLayerView(player: player)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.title)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(song.author)
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("轻点屏幕退出全屏")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(showHint ? 0.55 : 0))
                }
                .padding(18)
                .background(
                    LinearGradient(gradient: Gradient(colors: [Color.black.opacity(0.55), Color.clear]),
                                   startPoint: .top, endPoint: .bottom)
                )
                Spacer()
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onExit() }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                withAnimation(.easeOut(duration: 0.6)) { showHint = false }
            }
        }
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        uiView.playerLayer.player = player
    }
}

final class PlayerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        return layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
    }
}

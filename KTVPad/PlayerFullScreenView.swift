import SwiftUI
import AVFoundation

/// 全屏播放：轻点屏幕退出；顶部只留“正在播放”和“下一首”两行
struct PlayerFullScreenView: View {
    let song: Song
    let player: AVPlayer
    var promptEnabled: Bool = true
    var promptSeconds: Int = 10
    var nextTitle: String? = nil
    var onExit: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerLayerView(player: player)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            // 顶部文字按安全区排，竖屏时不会被灵动岛 / 状态栏盖住
            VStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在播放：\(song.title)")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("下一首：\(nextTitle ?? "还没点")")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 26)
                .background(
                    LinearGradient(gradient: Gradient(colors: [Color.black.opacity(0.5), Color.clear]),
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                )

                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onExit() }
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

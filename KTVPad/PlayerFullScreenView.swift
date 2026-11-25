import SwiftUI
import AVFoundation

/// 全屏播放：轻点屏幕退出；可选节目提示（正在唱 / 下一首 轮流显示）
struct PlayerFullScreenView: View {
    let song: Song
    let player: AVPlayer
    var promptEnabled: Bool = true
    var promptSeconds: Int = 10
    var nextTitle: String? = nil
    var onExit: () -> Void

    @State private var showHint = true
    @State private var showNext = false
    @State private var elapsed = 0

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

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

                if promptEnabled, promptSeconds > 0 {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(showNext ? "下一首" : "正在唱")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.55))
                            Text(showNext ? (nextTitle ?? "还没点下一首") : song.title)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white.opacity(0.92))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color.black.opacity(0.55))
                        )
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 22)
                    .animation(.easeInOut(duration: 0.25), value: showNext)
                }
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onExit() }
        .onReceive(ticker) { _ in
            guard promptEnabled, promptSeconds > 0 else { return }
            elapsed += 1
            if elapsed >= promptSeconds {
                elapsed = 0
                showNext.toggle()
            }
        }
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

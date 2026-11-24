import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: QueueStore
    @Environment(\.presentationMode) private var presentationMode

    private let options: [Int] = [0, 10, 15, 30, 60, 90]

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("全屏")) {
                    Picker("无操作多久自动全屏", selection: $store.autoFullscreenSeconds) {
                        ForEach(options, id: \.self) { sec in
                            Text(sec == 0 ? "关闭" : "\(sec) 秒").tag(sec)
                        }
                    }
                    Text("设好之后，没有触摸屏幕这么久就自动进全屏；一碰屏幕就退回点歌界面。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }

                Section(header: Text("关于")) {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("1.0")
                            .foregroundColor(.secondary)
                    }
                    HStack {
                        Text("歌源")
                        Spacer()
                        Text("B 站")
                            .foregroundColor(.secondary)
                    }
                    Text("升降调（不改变速度）放在下一版。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { presentationMode.wrappedValue.dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

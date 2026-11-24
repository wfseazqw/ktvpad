import Foundation

@MainActor
final class SearchModel: ObservableObject {
    @Published var keyword: String = ""
    @Published var results: [Song] = []
    @Published var isLoading = false
    @Published var errorText: String?

    private var page = 1
    private var isLoadingMore = false
    private var token = UUID()

    func search(reset: Bool) {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }

        if reset {
            page = 1
            results = []
            errorText = nil
        } else {
            page += 1
        }
        let t = UUID()
        token = t
        isLoading = true
        isLoadingMore = false

        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: kw, page: self.page)
                guard self.token == t else { return }
                if self.page == 1 {
                    self.results = list
                } else {
                    let existing = Set(self.results.map { $0.bvid })
                    self.results.append(contentsOf: list.filter { !existing.contains($0.bvid) })
                }
                if list.isEmpty { self.errorText = "没搜到结果，换个关键词试试" }
                self.isLoading = false
            } catch {
                guard self.token == t else { return }
                self.errorText = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    /// 滑到底自动加载下一页
    func loadMore() {
        guard !isLoading, !isLoadingMore, !results.isEmpty else { return }
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        guard page < 5 else { return }
        isLoadingMore = true
        page += 1

        let t = token
        Task { @MainActor in
            do {
                let list = try await BiliService.shared.search(keyword: kw, page: self.page)
                guard self.token == t else { return }
                let existing = Set(self.results.map { $0.bvid })
                self.results.append(contentsOf: list.filter { !existing.contains($0.bvid) })
                self.isLoadingMore = false
            } catch {
                guard self.token == t else { return }
                self.isLoadingMore = false
                self.page = max(1, self.page - 1)
            }
        }
    }
}

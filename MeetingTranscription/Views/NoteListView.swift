import SwiftUI
import Combine

// MARK: - NoteListViewModel

/// 笔记列表界面 ViewModel
/// 桥接 NoteService 到 SwiftUI 视图，管理会话列表、搜索、标签筛选和编辑操作
@MainActor
final class NoteListViewModel: ObservableObject {

    // MARK: - Published State

    /// 录音会话列表
    @Published var sessions: [RecordingSession] = []

    /// 搜索关键词
    @Published var searchText: String = ""

    /// 搜索结果
    @Published var searchResults: [RecordingSession] = []

    /// 是否正在搜索
    @Published var isSearching: Bool = false

    /// 所有可用标签
    @Published var availableTags: [String] = []

    /// 当前选中的筛选标签
    @Published var selectedFilterTag: String?

    /// 是否显示删除确认弹窗
    @Published var showDeleteConfirmation: Bool = false

    /// 待删除的会话
    @Published var sessionToDelete: RecordingSession?

    /// 是否显示添加标签弹窗
    @Published var showAddTagSheet: Bool = false

    /// 新标签名称
    @Published var newTagName: String = ""

    /// 当前操作的会话（用于标签管理）
    @Published var activeSession: RecordingSession?

    /// 是否显示编辑标题弹窗
    @Published var showEditTitle: Bool = false

    /// 编辑中的标题
    @Published var editingTitle: String = ""

    /// 错误信息
    @Published var errorMessage: String?

    /// 是否显示错误
    @Published var showError: Bool = false

    // MARK: - Dependencies

    private var noteService: NoteService?
    private var searchCancellable: AnyCancellable?

    // MARK: - Initialization

    init(noteService: NoteService? = nil) {
        self.noteService = noteService
        setupSearchDebounce()
    }

    // MARK: - Search Debounce

    private func setupSearchDebounce() {
        searchCancellable = $searchText
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .removeDuplicates()
            .sink { [weak self] keyword in
                guard let self = self else { return }
                if keyword.isEmpty {
                    self.isSearching = false
                    self.searchResults = []
                } else {
                    self.performSearch(keyword: keyword)
                }
            }
    }

    // MARK: - Data Loading

    /// 加载所有会话
    func loadSessions() {
        Task {
            let results = await noteService?.fetchAllSessions() ?? []
            sessions = results
            updateAvailableTags()
        }
    }

    /// 执行搜索
    private func performSearch(keyword: String) {
        isSearching = true
        Task {
            let results = await noteService?.search(keyword: keyword) ?? []
            searchResults = results
            isSearching = false
        }
    }

    /// 按标签筛选
    func filterByTag(_ tag: String?) {
        selectedFilterTag = tag
        if let tag = tag {
            Task {
                let results = await noteService?.filterByTag(tag) ?? []
                sessions = results
            }
        } else {
            loadSessions()
        }
    }

    // MARK: - Tag Management

    /// 更新可用标签列表
    private func updateAvailableTags() {
        let allTags = sessions.flatMap { $0.tags.map { $0.name } }
        availableTags = Array(Set(allTags)).sorted()
    }

    /// 添加标签
    func addTag(to session: RecordingSession) {
        guard !newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            do {
                try await noteService?.addTag(sessionId: session.id, tag: newTagName.trimmingCharacters(in: .whitespacesAndNewlines))
                newTagName = ""
                showAddTagSheet = false
                loadSessions()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    /// 移除标签
    func removeTag(_ tag: String, from session: RecordingSession) {
        Task {
            do {
                try await noteService?.removeTag(sessionId: session.id, tag: tag)
                loadSessions()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    // MARK: - Title Editing

    /// 开始编辑标题
    func startEditTitle(session: RecordingSession) {
        activeSession = session
        editingTitle = session.title
        showEditTitle = true
    }

    /// 保存标题
    func saveTitle() {
        guard let session = activeSession else { return }
        let trimmedTitle = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }

        Task {
            do {
                try await noteService?.updateTitle(sessionId: session.id, newTitle: trimmedTitle)
                showEditTitle = false
                loadSessions()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    // MARK: - Deletion

    /// 确认删除
    func confirmDelete(session: RecordingSession) {
        sessionToDelete = session
        showDeleteConfirmation = true
    }

    /// 执行删除
    func deleteSession() {
        guard let session = sessionToDelete else { return }
        Task {
            do {
                try await noteService?.deleteSession(sessionId: session.id)
                sessionToDelete = nil
                loadSessions()
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    // MARK: - Helpers

    /// 格式化日期
    func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }

    /// 格式化时长
    func formatDuration(_ duration: TimeInterval) -> String {
        let hours = Int(duration) / 3600
        let minutes = (Int(duration) % 3600) / 60
        let seconds = Int(duration) % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// 当前显示的会话列表
    var displayedSessions: [RecordingSession] {
        if !searchText.isEmpty {
            return searchResults
        }
        return sessions
    }
}

// MARK: - NoteListView

/// 笔记列表界面
/// 展示所有录音会话，支持搜索、标签筛选、标题编辑和删除
struct NoteListView: View {

    @StateObject private var viewModel = NoteListViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 标签筛选
                if !viewModel.availableTags.isEmpty {
                    tagFilterView
                }

                // 会话列表
                sessionListView
            }
            .navigationTitle("录音笔记")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $viewModel.searchText, prompt: "搜索转录和总结内容")
            .onAppear {
                viewModel.loadSessions()
            }
            .alert("确认删除", isPresented: $viewModel.showDeleteConfirmation) {
                Button("取消", role: .cancel) {
                    viewModel.sessionToDelete = nil
                }
                Button("删除", role: .destructive) {
                    viewModel.deleteSession()
                }
            } message: {
                Text("删除后将同时移除关联的音频文件、转录和总结，此操作不可撤销。")
            }
            .alert("编辑标题", isPresented: $viewModel.showEditTitle) {
                TextField("标题", text: $viewModel.editingTitle)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    viewModel.saveTitle()
                }
            } message: {
                Text("请输入新的录音标题")
            }
            .sheet(isPresented: $viewModel.showAddTagSheet) {
                addTagSheet
            }
            .alert("错误", isPresented: $viewModel.showError) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误")
            }
        }
    }

    // MARK: - Subviews

    /// 标签筛选视图
    private var tagFilterView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 全部标签
                TagChip(
                    name: "全部",
                    isSelected: viewModel.selectedFilterTag == nil,
                    action: { viewModel.filterByTag(nil) }
                )

                ForEach(viewModel.availableTags, id: \.self) { tag in
                    TagChip(
                        name: tag,
                        isSelected: viewModel.selectedFilterTag == tag,
                        action: { viewModel.filterByTag(tag) }
                    )
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(Color(.systemGroupedBackground))
    }

    /// 会话列表
    private var sessionListView: some View {
        Group {
            if viewModel.displayedSessions.isEmpty {
                emptyStateView
            } else {
                List {
                    ForEach(viewModel.displayedSessions, id: \.id) { session in
                        SessionRow(
                            session: session,
                            viewModel: viewModel
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                viewModel.confirmDelete(session: session)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                viewModel.activeSession = session
                                viewModel.showAddTagSheet = true
                            } label: {
                                Label("标签", systemImage: "tag")
                            }
                            .tint(.blue)
                        }
                        .contextMenu {
                            Button {
                                viewModel.startEditTitle(session: session)
                            } label: {
                                Label("编辑标题", systemImage: "pencil")
                            }

                            Button {
                                viewModel.activeSession = session
                                viewModel.showAddTagSheet = true
                            } label: {
                                Label("管理标签", systemImage: "tag")
                            }

                            Divider()

                            Button(role: .destructive) {
                                viewModel.confirmDelete(session: session)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    /// 空状态视图
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            Text(viewModel.searchText.isEmpty ? "暂无录音记录" : "未找到匹配结果")
                .font(.headline)
                .foregroundColor(.secondary)
            Text(viewModel.searchText.isEmpty
                 ? "开始录音后，录音记录将显示在这里"
                 : "尝试使用其他关键词搜索")
                .font(.subheadline)
                .foregroundColor(.secondary.opacity(0.8))
            Spacer()
        }
    }

    /// 添加标签 Sheet
    private var addTagSheet: some View {
        NavigationStack {
            VStack(spacing: 20) {
                // 已有标签
                if let session = viewModel.activeSession, !session.tags.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已有标签")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        FlowLayout(spacing: 8) {
                            ForEach(session.tags, id: \.id) { tag in
                                HStack(spacing: 4) {
                                    Text(tag.name)
                                        .font(.caption)
                                    Button {
                                        viewModel.removeTag(tag.name, from: session)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.accentColor.opacity(0.1))
                                .clipShape(Capsule())
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 添加新标签
                HStack {
                    TextField("输入标签名称", text: $viewModel.newTagName)
                        .textFieldStyle(.roundedBorder)

                    Button("添加") {
                        if let session = viewModel.activeSession {
                            viewModel.addTag(to: session)
                        }
                    }
                    .disabled(viewModel.newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("管理标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        viewModel.showAddTagSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - SessionRow

/// 会话列表行
struct SessionRow: View {
    let session: RecordingSession
    @ObservedObject var viewModel: NoteListViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 标题行
            HStack {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                summaryBadge
            }

            // 日期和时长
            HStack(spacing: 12) {
                Label(viewModel.formatDate(session.createdAt), systemImage: "calendar")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Label(viewModel.formatDuration(session.duration), systemImage: "clock")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // 标签
            if !session.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(session.tags.prefix(3), id: \.id) { tag in
                        Text(tag.name)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.1))
                            .clipShape(Capsule())
                    }
                    if session.tags.count > 3 {
                        Text("+\(session.tags.count - 3)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// 总结状态标记
    private var summaryBadge: some View {
        Group {
            if session.hasSummary {
                Label("已总结", systemImage: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundColor(.green)
            } else {
                Label("未总结", systemImage: "circle")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - TagChip

/// 标签筛选按钮
struct TagChip: View {
    let name: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(.caption)
                .fontWeight(isSelected ? .semibold : .regular)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(.systemBackground))
                .foregroundColor(isSelected ? .white : .primary)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.clear : Color.secondary.opacity(0.3), lineWidth: 1)
                )
        }
    }
}

// MARK: - FlowLayout

/// 流式布局（用于标签展示）
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                proposal: .unspecified
            )
        }
    }

    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)

            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }

            positions.append(CGPoint(x: currentX, y: currentY))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            totalHeight = currentY + lineHeight
        }

        return (CGSize(width: maxWidth, height: totalHeight), positions)
    }
}

// MARK: - Preview

#Preview {
    NoteListView()
}

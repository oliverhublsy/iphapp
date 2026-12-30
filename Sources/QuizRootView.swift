import SwiftUI
import UIKit

enum QuizSubTab: String, CaseIterable, Identifiable {
    case subway = "早地铁15分钟"
    case choiceBank = "3686题库"
    case wrongStar = "错题/收藏"
    case cases = "案例209题"
    case essays = "论文机考"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .subway: return "tram.fill"
        case .choiceBank: return "list.bullet.rectangle"
        case .wrongStar: return "exclamationmark.triangle.fill"
        case .cases: return "doc.text.magnifyingglass"
        case .essays: return "pencil.and.outline"
        }
    }
}

/// 离线刷题 Tab 根视图（2027 杭州软考高项：3686 单选 + 209 案例 + 64 论文）
struct QuizRootView: View {
    @StateObject private var store = QuizStore()
    @State private var selectedSubTab: QuizSubTab = .subway

    var body: some View {
        NavigationStack {
            ZStack {
                BLEPalette.background.ignoresSafeArea()

                if store.isLoading && !store.isLoaded {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(BLEPalette.accentBlue)
                        Text("正在加载离线题库（3686 单选 · 209 案例 · 64 论文）...")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                    }
                    .padding(24)
                } else if let error = store.loadError, !store.isLoaded {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Button("重试加载") {
                            Task { await store.loadBankIfNeeded() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                } else {
                    VStack(spacing: 10) {
                        statsHeaderBar
                            .padding(.horizontal, 14)
                            .padding(.top, 6)

                        subTabBar

                        switch selectedSubTab {
                        case .subway:
                            QuizSubwayView(store: store)
                        case .choiceBank:
                            QuizChoiceBankView(store: store)
                        case .wrongStar:
                            QuizWrongStarView(store: store)
                        case .cases:
                            QuizCaseBankView(store: store)
                        case .essays:
                            QuizEssayStudioView(store: store)
                        }
                    }
                }
            }
            .navigationTitle("高项刷题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(store.isLoaded ? "\(store.choices.count) 题离线" : "")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(BLEPalette.labelGray)
                }
            }
            .task {
                await store.loadBankIfNeeded()
            }
        }
    }

    private var statsHeaderBar: some View {
        HStack(spacing: 8) {
            quizStatTile(title: "已刷单选", value: "\(store.doneCount)", tint: BLEPalette.accentBlue)
            quizStatTile(title: "正确率", value: "\(store.accuracyPercent)%", tint: .green)
            quizStatTile(title: "错题待消", value: "\(store.wrongCount)", tint: .red)
            quizStatTile(title: "重点收藏", value: "\(store.starCount)", tint: .orange)
        }
    }

    private func quizStatTile(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(BLEPalette.labelGray)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var subTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuizSubTab.allCases) { tab in
                    let isSelected = selectedSubTab == tab
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        selectedSubTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSelected ? .white : BLEPalette.labelGray)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(isSelected ? BLEPalette.accentBlue : BLEPalette.sectionCard)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
    }
}

// MARK: - 1. 早地铁 15 分钟快刷

private struct QuizSubwayView: View {
    @ObservedObject var store: QuizStore

    @State private var remainingSeconds = 900
    @State private var timerRunning = false
    @State private var timer: Timer?

    private var formattedTimer: String {
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // 顶部计时与新一轮按钮
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Label("通勤 15 分钟特训", systemImage: "tram.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(formattedTimer)
                            .font(.system(size: 16, weight: .bold).monospacedDigit())
                            .foregroundStyle(remainingSeconds <= 60 ? .red : .orange)
                    }

                    Text("每次 15 题：优先抽取错题（≤3）+ 未刷历年真题（≤8）+ 高频章节题")
                        .font(.caption2)
                        .foregroundStyle(BLEPalette.labelGray)

                    HStack(spacing: 8) {
                        Button {
                            toggleTimer()
                        } label: {
                            Label(timerRunning ? "暂停计时" : "开始计时", systemImage: timerRunning ? "pause.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(timerRunning ? Color.orange : Color.white.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            store.startSubwayRound()
                            resetAndStartTimer()
                        } label: {
                            Label("新一轮15题", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color.green.opacity(0.82))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    // 1..15 答题进度小点
                    if !store.subwayPool.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(store.subwayPool.enumerated()), id: \.element.id) { idx, q in
                                    let chosen = store.subwayAnswers[q.id]
                                    let isCurrent = idx == store.subwayIndex
                                    let bgColor: Color = {
                                        if let chosen {
                                            return chosen == q.normalizedAnswer ? .green : .red
                                        }
                                        return isCurrent ? BLEPalette.accentBlue : BLEPalette.innerCard
                                    }()
                                    Button {
                                        store.subwayIndex = idx
                                    } label: {
                                        Text("\(idx + 1)")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .frame(width: 28, height: 28)
                                            .background(bgColor.opacity(isCurrent ? 1.0 : 0.72))
                                            .overlay {
                                                Circle().stroke(Color.white, lineWidth: isCurrent ? 1.8 : 0)
                                            }
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if !store.subwayPool.isEmpty {
                    let safeIdx = min(max(0, store.subwayIndex), store.subwayPool.count - 1)
                    let q = store.subwayPool[safeIdx]
                    QuizChoiceCardView(
                        question: q,
                        index: safeIdx,
                        total: store.subwayPool.count,
                        selectedOption: store.subwayAnswers[q.id],
                        isStarred: store.isStarred(id: q.id),
                        onSelect: { optionKey in
                            store.subwayAnswers[q.id] = optionKey
                            let right = store.recordAnswer(question: q, chosen: optionKey)
                            let gen = UINotificationFeedbackGenerator()
                            gen.notificationOccurred(right ? .success : .error)
                        },
                        onToggleStar: {
                            store.toggleStar(id: q.id)
                        },
                        onPrev: {
                            if store.subwayIndex > 0 { store.subwayIndex -= 1 }
                        },
                        onNext: {
                            if store.subwayIndex < store.subwayPool.count - 1 { store.subwayIndex += 1 }
                        }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .onDisappear {
            stopTimer()
        }
    }

    private func toggleTimer() {
        if timerRunning {
            stopTimer()
        } else {
            if remainingSeconds == 0 { remainingSeconds = 900 }
            startTimer()
        }
    }

    private func resetAndStartTimer() {
        stopTimer()
        remainingSeconds = 900
        startTimer()
    }

    private func startTimer() {
        timerRunning = true
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            if remainingSeconds > 0 {
                remainingSeconds -= 1
            } else {
                stopTimer()
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        timerRunning = false
    }
}

// MARK: - 2. 综合知识全量 3,686 题库

private struct QuizChoiceBankView: View {
    enum SourceFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case real = "仅真题"
        case undone = "仅未刷"
        var id: String { rawValue }
    }

    @ObservedObject var store: QuizStore

    @State private var selectedTerm = ""
    @State private var selectedModule = ""
    @State private var sourceFilter: SourceFilter = .all
    @State private var keyword = ""
    @State private var currentIndex = 0
    @State private var sessionAnswers: [String: String] = [:]
    @State private var showJumpAlert = false
    @State private var jumpText = ""

    private var filteredQuestions: [QuizChoiceQuestion] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.choices.filter { q in
            if !selectedTerm.isEmpty && q.term != selectedTerm { return false }
            if !selectedModule.isEmpty && q.module != selectedModule { return false }
            switch sourceFilter {
            case .all: break
            case .real: if !q.isRealExam { return false }
            case .undone: if store.progress.done[q.id] != nil { return false }
            }
            if !kw.isEmpty {
                let hit = q.stem.lowercased().contains(kw)
                    || q.analysis.lowercased().contains(kw)
                    || q.module.lowercased().contains(kw)
                if !hit { return false }
            }
            return true
        }
    }

    var body: some View {
        let list = filteredQuestions
        let safeIdx = list.isEmpty ? 0 : min(max(0, currentIndex), list.count - 1)

        ScrollView {
            VStack(spacing: 12) {
                // 筛选卡片
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField("搜索题干/考点关键词（如 挣值/绩效域）", text: $keyword)
                            .font(.caption)
                            .foregroundStyle(.white)
                            .onChange(of: keyword) { _, _ in currentIndex = 0 }
                        if !keyword.isEmpty {
                            Button {
                                keyword = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                        }
                    }
                    .padding(9)
                    .background(BLEPalette.innerCard)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack(spacing: 8) {
                        Menu {
                            Button("全部试卷/年份") {
                                selectedTerm = ""
                                currentIndex = 0
                            }
                            ForEach(store.choiceTerms, id: \.self) { term in
                                Button(term) {
                                    selectedTerm = term
                                    currentIndex = 0
                                }
                            }
                        } label: {
                            filterMenuLabel(selectedTerm.isEmpty ? "全部年份" : selectedTerm, icon: "calendar")
                        }

                        Menu {
                            Button("全部知识模块") {
                                selectedModule = ""
                                currentIndex = 0
                            }
                            ForEach(store.choiceModules, id: \.self) { mod in
                                Button(mod) {
                                    selectedModule = mod
                                    currentIndex = 0
                                }
                            }
                        } label: {
                            filterMenuLabel(selectedModule.isEmpty ? "全部模块" : selectedModule, icon: "folder")
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(SourceFilter.allCases) { f in
                            let active = sourceFilter == f
                            Button(f.rawValue) {
                                sourceFilter = f
                                currentIndex = 0
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(active ? .white : BLEPalette.labelGray)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(active ? BLEPalette.accentBlue : BLEPalette.innerCard)
                            .clipShape(Capsule())
                        }

                        Spacer()

                        Text("共 \(list.count) 题")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BLEPalette.labelGray)

                        if list.count > 1 {
                            Button("跳题") {
                                jumpText = "\(safeIdx + 1)"
                                showJumpAlert = true
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BLEPalette.accentBlue)
                        }
                    }
                }
                .padding(12)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if list.isEmpty {
                    Text("没有符合筛选条件的题目，请调整关键词或筛选条件。")
                        .font(.subheadline)
                        .foregroundStyle(BLEPalette.labelGray)
                        .padding(.vertical, 40)
                } else {
                    let q = list[safeIdx]
                    QuizChoiceCardView(
                        question: q,
                        index: safeIdx,
                        total: list.count,
                        selectedOption: sessionAnswers[q.id],
                        isStarred: store.isStarred(id: q.id),
                        onSelect: { optionKey in
                            sessionAnswers[q.id] = optionKey
                            let right = store.recordAnswer(question: q, chosen: optionKey)
                            let gen = UINotificationFeedbackGenerator()
                            gen.notificationOccurred(right ? .success : .error)
                        },
                        onToggleStar: {
                            store.toggleStar(id: q.id)
                        },
                        onPrev: {
                            if safeIdx > 0 { currentIndex = safeIdx - 1 }
                        },
                        onNext: {
                            if safeIdx < list.count - 1 { currentIndex = safeIdx + 1 }
                        }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .alert("跳转到指定题号", isPresented: $showJumpAlert) {
            TextField("1 ~ \(max(1, list.count))", text: $jumpText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let n = Int(jumpText.trimmingCharacters(in: .whitespacesAndNewlines)),
                   n >= 1, n <= list.count {
                    currentIndex = n - 1
                }
            }
        }
    }

    private func filterMenuLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2)
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down")
                .font(.system(size: 10))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(BLEPalette.innerCard)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 3. 错题本 / 收藏夹

private struct QuizWrongStarView: View {
    enum PoolMode: String, CaseIterable, Identifiable {
        case wrong = "错题本"
        case star = "重点收藏"
        var id: String { rawValue }
    }

    @ObservedObject var store: QuizStore
    @State private var mode: PoolMode = .wrong
    @State private var currentIndex = 0
    @State private var sessionAnswers: [String: String] = [:]
    @State private var showClearConfirm = false

    private var currentPool: [QuizChoiceQuestion] {
        mode == .wrong ? store.wrongQuestions : store.starQuestions
    }

    var body: some View {
        let pool = currentPool
        let safeIdx = pool.isEmpty ? 0 : min(max(0, currentIndex), pool.count - 1)

        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Picker("列表", selection: $mode) {
                        Text("错题本 (\(store.wrongCount))").tag(PoolMode.wrong)
                        Text("收藏 (\(store.starCount))").tag(PoolMode.star)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in
                        currentIndex = 0
                        sessionAnswers = [:]
                    }

                    if mode == .wrong && store.wrongCount > 0 {
                        Button("清空") {
                            showClearConfirm = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.red.opacity(0.16))
                        .clipShape(Capsule())
                    }
                }
                .padding(12)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if pool.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: mode == .wrong ? "checkmark.seal.fill" : "star.slash")
                            .font(.largeTitle)
                            .foregroundStyle(mode == .wrong ? .green : BLEPalette.labelGray)
                        Text(mode == .wrong ? "太棒了！当前错题本已清空" : "暂无收藏题目，刷题时点右上角星星即可收藏")
                            .font(.subheadline)
                            .foregroundStyle(BLEPalette.labelGray)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 48)
                    .padding(.horizontal, 24)
                } else {
                    let q = pool[safeIdx]
                    QuizChoiceCardView(
                        question: q,
                        index: safeIdx,
                        total: pool.count,
                        selectedOption: sessionAnswers[q.id],
                        isStarred: store.isStarred(id: q.id),
                        onSelect: { optionKey in
                            sessionAnswers[q.id] = optionKey
                            let right = store.recordAnswer(question: q, chosen: optionKey)
                            let gen = UINotificationFeedbackGenerator()
                            gen.notificationOccurred(right ? .success : .error)
                        },
                        onToggleStar: {
                            store.toggleStar(id: q.id)
                        },
                        onPrev: {
                            if safeIdx > 0 { currentIndex = safeIdx - 1 }
                        },
                        onNext: {
                            if safeIdx < pool.count - 1 { currentIndex = safeIdx + 1 }
                        }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .confirmationDialog("确定清空全部错题记录吗？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空错题本", role: .destructive) {
                store.clearWrongBook()
                currentIndex = 0
                sessionAnswers = [:]
            }
            Button("取消", role: .cancel) {}
        }
    }
}

// MARK: - 通用单选题卡片

private struct QuizChoiceCardView: View {
    let question: QuizChoiceQuestion
    let index: Int
    let total: Int
    let selectedOption: String?
    let isStarred: Bool
    let onSelect: (String) -> Void
    let onToggleStar: () -> Void
    let onPrev: () -> Void
    let onNext: () -> Void

    @State private var manualShowAnalysis = false

    private var shouldShowAnalysis: Bool {
        selectedOption != nil || manualShowAnalysis
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 标签与进度
            HStack(alignment: .center, spacing: 6) {
                badge(question.term, color: BLEPalette.accentBlue)
                badge(question.module, color: .orange)
                Spacer()
                Button(action: onToggleStar) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isStarred ? .yellow : BLEPalette.labelGray)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }

            HStack {
                Text(question.isRealExam ? "历年真题" : "章节/模拟题")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(question.isRealExam ? .green : BLEPalette.labelGray)
                Spacer()
                Text("第 \(index + 1) / \(total) 题")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(BLEPalette.labelGray)
            }

            // 题干
            Text(question.questionNo > 0 ? "\(question.questionNo). \(question.stem)" : question.stem)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .lineSpacing(4)
                .textSelection(.enabled)

            // 选项
            VStack(spacing: 8) {
                ForEach(question.orderedOptions, id: \.key) { opt in
                    let isChosen = selectedOption == opt.key
                    let isCorrectOption = opt.key.uppercased() == question.normalizedAnswer
                    let hasAnswered = selectedOption != nil

                    let borderColor: Color = {
                        if hasAnswered && isCorrectOption { return .green }
                        if hasAnswered && isChosen && !isCorrectOption { return .red }
                        return Color.white.opacity(0.12)
                    }()

                    let bgColor: Color = {
                        if hasAnswered && isCorrectOption { return Color.green.opacity(0.18) }
                        if hasAnswered && isChosen && !isCorrectOption { return Color.red.opacity(0.18) }
                        return BLEPalette.innerCard
                    }()

                    Button {
                        onSelect(opt.key)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(opt.key)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(borderColor.opacity(hasAnswered && (isCorrectOption || isChosen) ? 0.9 : 0.25))
                                .clipShape(Circle())

                            Text(opt.value)
                                .font(.system(size: 14))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if hasAnswered && isCorrectOption {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else if hasAnswered && isChosen && !isCorrectOption {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                        .padding(11)
                        .background(bgColor)
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(borderColor, lineWidth: hasAnswered && (isCorrectOption || isChosen) ? 1.4 : 0.8)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            // 解析开关
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    manualShowAnalysis.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: shouldShowAnalysis ? "chevron.up.circle.fill" : "lightbulb.fill")
                        .font(.caption)
                    Text(shouldShowAnalysis ? "收起答案解析" : "查看参考答案与考点解析")
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                .foregroundStyle(BLEPalette.accentBlue)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)

            if shouldShowAnalysis {
                VStack(alignment: .leading, spacing: 6) {
                    Text("【参考答案】\(question.normalizedAnswer.isEmpty ? "见解析" : question.normalizedAnswer)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                    Text(question.analysis.isEmpty ? "暂无文字解析" : question.analysis)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.black.opacity(0.35))
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(BLEPalette.accentBlue)
                        .frame(width: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // 上一题 / 下一题
            HStack(spacing: 10) {
                Button(action: onPrev) {
                    Label("上一题", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(index > 0 ? .white : BLEPalette.labelGray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .disabled(index <= 0)

                Button(action: onNext) {
                    HStack(spacing: 4) {
                        Text("下一题")
                        Image(systemName: "chevron.right")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(index < total - 1 ? BLEPalette.accentBlue : Color.gray.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .disabled(index >= total - 1)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(BLEPalette.sectionCard)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onChange(of: question.id) { _, _ in
            manualShowAnalysis = false
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18))
            .clipShape(Capsule())
    }
}

// MARK: - 4. 案例分析 209 题

private struct QuizCaseBankView: View {
    @ObservedObject var store: QuizStore

    @State private var selectedTerm = ""
    @State private var keyword = ""
    @State private var currentIndex = 0
    @State private var showExplanation = false

    private var filteredCases: [QuizCaseQuestion] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.cases.filter { c in
            if !selectedTerm.isEmpty && c.term != selectedTerm { return false }
            if !kw.isEmpty {
                let hit = c.title.lowercased().contains(kw)
                    || c.description.lowercased().contains(kw)
                    || c.explanation.lowercased().contains(kw)
                    || c.module.lowercased().contains(kw)
                if !hit { return false }
            }
            return true
        }
    }

    var body: some View {
        let list = filteredCases
        let safeIdx = list.isEmpty ? 0 : min(max(0, currentIndex), list.count - 1)

        ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Menu {
                            Button("全部案例批次 (\(store.cases.count))") {
                                selectedTerm = ""
                                currentIndex = 0
                                showExplanation = false
                            }
                            ForEach(store.caseTerms, id: \.self) { term in
                                Button(term) {
                                    selectedTerm = term
                                    currentIndex = 0
                                    showExplanation = false
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "calendar")
                                    .font(.caption2)
                                Text(selectedTerm.isEmpty ? "全部批次" : selectedTerm)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(BLEPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Text(list.isEmpty ? "0 / 0" : "\(safeIdx + 1) / \(list.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BLEPalette.labelGray)
                            .frame(minWidth: 56)
                    }

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(BLEPalette.labelGray)
                        TextField("搜索案例关键词（如 关键路径/变更/风险）", text: $keyword)
                            .font(.caption)
                            .foregroundStyle(.white)
                            .onChange(of: keyword) { _, _ in
                                currentIndex = 0
                                showExplanation = false
                            }
                        if !keyword.isEmpty {
                            Button { keyword = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                        }
                    }
                    .padding(9)
                    .background(BLEPalette.innerCard)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(12)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let c = list.isEmpty ? nil : list[safeIdx] {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 6) {
                            Text(c.term)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(BLEPalette.accentBlue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BLEPalette.accentBlue.opacity(0.2))
                                .clipShape(Capsule())
                            Text(c.module)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.18))
                                .clipShape(Capsule())
                            Spacer()
                        }

                        if !c.title.isEmpty {
                            Text(c.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                        }

                        if !c.description.isEmpty {
                            Text(c.description)
                                .font(.system(size: 14))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .lineSpacing(4)
                                .textSelection(.enabled)
                        }

                        if !c.subQuestions.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(c.subQuestions.enumerated()), id: \.offset) { idx, sq in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(sq.label.isEmpty ? "【问题 \(idx + 1)】" : "【\(sq.label)】")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(BLEPalette.accentBlue)
                                        Text(sq.prompt)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(.white)
                                            .lineSpacing(3)
                                            .textSelection(.enabled)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(BLEPalette.innerCard)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }

                        // 自写答题要点（自动本地保存）
                        VStack(alignment: .leading, spacing: 4) {
                            Text("我的答题要点（自动本地保存）")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BLEPalette.labelGray)
                            TextEditor(text: Binding(
                                get: { store.progress.caseDrafts[c.id] ?? "" },
                                set: { store.updateCaseDraft(caseID: c.id, text: $0) }
                            ))
                            .font(.system(size: 13.5))
                            .scrollContentBackground(.hidden)
                            .foregroundStyle(.white)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(BLEPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showExplanation.toggle()
                            }
                        } label: {
                            Label(
                                showExplanation ? "收起参考答案与评分要点" : "展开参考答案与评分要点",
                                systemImage: showExplanation ? "chevron.up.circle.fill" : "checkmark.bubble.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(BLEPalette.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if showExplanation {
                            VStack(alignment: .leading, spacing: 10) {
                                if !c.explanation.isEmpty {
                                    Text(c.explanation)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.white.opacity(0.92))
                                        .lineSpacing(4)
                                        .textSelection(.enabled)
                                }
                                ForEach(Array(c.subQuestions.enumerated()), id: \.offset) { idx, sq in
                                    if !sq.referenceAnswer.isEmpty {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(sq.label.isEmpty ? "问题 \(idx + 1) 参考要点" : "\(sq.label) 参考要点")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.green)
                                            Text(sq.referenceAnswer)
                                                .font(.system(size: 13))
                                                .foregroundStyle(Color.white.opacity(0.9))
                                                .lineSpacing(3)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                                if c.explanation.isEmpty && c.subQuestions.allSatisfy({ $0.referenceAnswer.isEmpty }) {
                                    Text("请结合上方题干及历年真题 PDF 核对图表细节。")
                                        .font(.caption)
                                        .foregroundStyle(BLEPalette.labelGray)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.black.opacity(0.35))
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Color.green).frame(width: 3)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        HStack(spacing: 10) {
                            Button {
                                if safeIdx > 0 {
                                    currentIndex = safeIdx - 1
                                    showExplanation = false
                                }
                            } label: {
                                Label("上一题", systemImage: "chevron.left")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(safeIdx > 0 ? .white : BLEPalette.labelGray)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .disabled(safeIdx <= 0)

                            Button {
                                if safeIdx < list.count - 1 {
                                    currentIndex = safeIdx + 1
                                    showExplanation = false
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("下一题")
                                    Image(systemName: "chevron.right")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(safeIdx < list.count - 1 ? BLEPalette.accentBlue : Color.gray.opacity(0.4))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .disabled(safeIdx >= list.count - 1)
                        }
                    }
                    .padding(14)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Text("未找到匹配的案例题。")
                        .font(.subheadline)
                        .foregroundStyle(BLEPalette.labelGray)
                        .padding(.vertical, 40)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

// MARK: - 5. 论文真题 64 题与 120 分钟机考打字舱

private struct QuizEssayStudioView: View {
    @ObservedObject var store: QuizStore

    @State private var selectedIndex = 0
    @State private var remainingSeconds = 7200
    @State private var timerRunning = false
    @State private var timer: Timer?
    @State private var promptExpanded = true

    private var formattedTimer: String {
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    private func nonWhitespaceCount(_ text: String) -> Int {
        text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
    }

    var body: some View {
        let list = store.essays
        let safeIdx = list.isEmpty ? 0 : min(max(0, selectedIndex), list.count - 1)
        let essay = list.isEmpty ? nil : list[safeIdx]
        let draft = essay.map { store.progress.essayDrafts[$0.id] ?? "" } ?? ""
        let charCount = nonWhitespaceCount(draft)

        ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    if !list.isEmpty {
                        Menu {
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, item in
                                Button("[\(item.term)] \(item.title)") {
                                    selectedIndex = idx
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text.fill")
                                    .font(.caption)
                                    .foregroundStyle(BLEPalette.accentBlue)
                                Text(essay.map { "[\($0.term)] \($0.title)" } ?? "选择论文题目")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                            .padding(10)
                            .background(BLEPalette.innerCard)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    HStack(spacing: 8) {
                        Text(formattedTimer)
                            .font(.system(size: 16, weight: .bold).monospacedDigit())
                            .foregroundStyle(remainingSeconds <= 600 ? .red : .orange)
                        Spacer()
                        Button {
                            toggleTimer()
                        } label: {
                            Label(timerRunning ? "暂停" : "120分倒计时", systemImage: timerRunning ? "pause.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(timerRunning ? Color.orange : Color.green.opacity(0.85))
                                .clipShape(Capsule())
                        }
                        Button("重置") {
                            stopTimer()
                            remainingSeconds = 7200
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BLEPalette.labelGray)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    }
                }
                .padding(12)
                .background(BLEPalette.sectionCard)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                if let essay {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                promptExpanded.toggle()
                            }
                        } label: {
                            HStack {
                                Label("题干与写作提示", systemImage: "text.alignleft")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(BLEPalette.accentBlue)
                                Spacer()
                                Image(systemName: promptExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(BLEPalette.labelGray)
                            }
                        }
                        .buttonStyle(.plain)

                        if promptExpanded {
                            Text(essay.prompt)
                                .font(.system(size: 13.5))
                                .foregroundStyle(.white)
                                .lineSpacing(4)
                                .textSelection(.enabled)
                            if !essay.writingPoints.isEmpty {
                                Divider().background(Color.white.opacity(0.14))
                                Text("【写作提示】\n\(essay.writingPoints)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.white.opacity(0.85))
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(12)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("机考论文正文（自动保存）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("\(charCount) 字（目标 2200~2800）")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle((2200...3000).contains(charCount) ? .green : BLEPalette.accentBlue)
                        }

                        TextEditor(text: Binding(
                            get: { store.progress.essayDrafts[essay.id] ?? "" },
                            set: { store.updateEssayDraft(essayID: essay.id, text: $0) }
                        ))
                        .font(.system(size: 14.5))
                        .lineSpacing(4)
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(.white)
                        .frame(minHeight: 340)
                        .padding(10)
                        .background(BLEPalette.innerCard)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(12)
                    .background(BLEPalette.sectionCard)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .onDisappear {
            stopTimer()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private func toggleTimer() {
        if timerRunning {
            stopTimer()
        } else {
            if remainingSeconds == 0 { remainingSeconds = 7200 }
            timerRunning = true
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                if remainingSeconds > 0 {
                    remainingSeconds -= 1
                } else {
                    stopTimer()
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        timerRunning = false
    }
}

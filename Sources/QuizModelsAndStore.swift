import Foundation
import SwiftUI

extension Notification.Name {
    static let xiaooDidRestoreQuizBackup = Notification.Name("xiaoo_did_restore_quiz_backup")
}

// MARK: - 题库数据模型（对应 itpm_bank.json）

struct QuizChoiceQuestion: Codable, Identifiable, Hashable {
    let id: String
    let sourceType: String
    let term: String
    let questionNo: Int
    let module: String
    let stem: String
    let options: [String: String]
    let answer: String
    let analysis: String

    var normalizedAnswer: String {
        answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    var isRealExam: Bool {
        sourceType == "real"
    }

    var orderedOptions: [(key: String, value: String)] {
        let priority = ["A", "B", "C", "D", "E", "F"]
        return options.sorted { lhs, rhs in
            let li = priority.firstIndex(of: lhs.key.uppercased()) ?? 99
            let ri = priority.firstIndex(of: rhs.key.uppercased()) ?? 99
            if li != ri { return li < ri }
            return lhs.key < rhs.key
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, sourceType, term, questionNo, module, stem, options, answer, analysis
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        sourceType = (try? c.decode(String.self, forKey: .sourceType)) ?? "mock"
        term = (try? c.decode(String.self, forKey: .term)) ?? "练习"
        questionNo = (try? c.decode(Int.self, forKey: .questionNo)) ?? 0
        module = (try? c.decode(String.self, forKey: .module)) ?? "综合知识"
        stem = (try? c.decode(String.self, forKey: .stem)) ?? ""
        options = (try? c.decode([String: String].self, forKey: .options)) ?? [:]
        answer = (try? c.decode(String.self, forKey: .answer)) ?? ""
        analysis = (try? c.decode(String.self, forKey: .analysis)) ?? ""
    }
}

struct QuizCaseSubQuestion: Codable, Identifiable, Hashable {
    let label: String
    let prompt: String
    let referenceAnswer: String

    var id: String {
        "\(label)|\(prompt.prefix(40))"
    }

    enum CodingKeys: String, CodingKey {
        case label = "question_label"
        case prompt
        case stem
        case question
        case referenceAnswer = "reference_answer"
    }

    init(label: String, prompt: String, referenceAnswer: String) {
        self.label = label
        self.prompt = prompt
        self.referenceAnswer = referenceAnswer
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let plain = try? single.decode(String.self) {
            self.label = ""
            self.prompt = plain
            self.referenceAnswer = ""
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.label = (try? c.decode(String.self, forKey: .label)) ?? ""
        self.prompt = (try? c.decode(String.self, forKey: .prompt))
            ?? (try? c.decode(String.self, forKey: .stem))
            ?? (try? c.decode(String.self, forKey: .question))
            ?? ""
        self.referenceAnswer = (try? c.decode(String.self, forKey: .referenceAnswer)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(referenceAnswer, forKey: .referenceAnswer)
    }
}

struct QuizCaseQuestion: Codable, Identifiable, Hashable {
    let id: String
    let sourceType: String
    let term: String
    let title: String
    let module: String
    let description: String
    let subQuestions: [QuizCaseSubQuestion]
    let explanation: String

    enum CodingKeys: String, CodingKey {
        case id, sourceType, term, title, module, description, subQuestions, explanation
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        sourceType = (try? c.decode(String.self, forKey: .sourceType)) ?? "real"
        term = (try? c.decode(String.self, forKey: .term)) ?? "案例"
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        module = (try? c.decode(String.self, forKey: .module)) ?? "案例分析"
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        subQuestions = (try? c.decode([QuizCaseSubQuestion].self, forKey: .subQuestions)) ?? []
        explanation = (try? c.decode(String.self, forKey: .explanation)) ?? ""
    }
}

struct QuizEssayQuestion: Codable, Identifiable, Hashable {
    let id: String
    let term: String
    let title: String
    let prompt: String
    let writingPoints: String

    enum CodingKeys: String, CodingKey {
        case id, term, title, prompt, writingPoints
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        term = (try? c.decode(String.self, forKey: .term)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        if let str = try? c.decode(String.self, forKey: .writingPoints) {
            writingPoints = str
        } else if let arr = try? c.decode([String].self, forKey: .writingPoints) {
            writingPoints = arr.joined(separator: "\n")
        } else {
            writingPoints = ""
        }
    }
}

struct QuizBankPayload: Codable {
    let choices: [QuizChoiceQuestion]
    let cases: [QuizCaseQuestion]
    let essays: [QuizEssayQuestion]
}

// MARK: - 刷题进度与草稿持久化

struct QuizProgressSnapshot: Codable, Equatable {
    var done: [String: Bool]
    var wrong: [String]
    var star: [String]
    var essayDrafts: [String: String]
    var caseDrafts: [String: String]

    static let empty = QuizProgressSnapshot(
        done: [:],
        wrong: [],
        star: [],
        essayDrafts: [:],
        caseDrafts: [:]
    )

    init(
        done: [String: Bool] = [:],
        wrong: [String] = [],
        star: [String] = [],
        essayDrafts: [String: String] = [:],
        caseDrafts: [String: String] = [:]
    ) {
        self.done = done
        self.wrong = wrong
        self.star = star
        self.essayDrafts = essayDrafts
        self.caseDrafts = caseDrafts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        done = (try? c.decode([String: Bool].self, forKey: .done)) ?? [:]
        wrong = (try? c.decode([String].self, forKey: .wrong)) ?? []
        star = (try? c.decode([String].self, forKey: .star)) ?? []
        essayDrafts = (try? c.decode([String: String].self, forKey: .essayDrafts)) ?? [:]
        caseDrafts = (try? c.decode([String: String].self, forKey: .caseDrafts)) ?? [:]
    }
}

enum QuizProgressStorage {
    private static let fileName = "xiaoo_quiz_progress_v1.json"

    static var storageURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent(fileName)
    }

    static func load() -> QuizProgressSnapshot {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode(QuizProgressSnapshot.self, from: data) else {
            return .empty
        }
        return decoded
    }

    static func save(_ snapshot: QuizProgressSnapshot) {
        let url = storageURL
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func merge(incoming: QuizProgressSnapshot, into current: QuizProgressSnapshot) -> QuizProgressSnapshot {
        var result = current

        for (qid, isRight) in incoming.done {
            if let existing = result.done[qid] {
                result.done[qid] = existing || isRight
            } else {
                result.done[qid] = isRight
            }
        }

        var wrongSet = Set(result.wrong)
        for qid in incoming.wrong where result.done[qid] != true {
            if wrongSet.insert(qid).inserted {
                result.wrong.append(qid)
            }
        }

        var starSet = Set(result.star)
        for qid in incoming.star {
            if starSet.insert(qid).inserted {
                result.star.append(qid)
            }
        }

        for (key, value) in incoming.essayDrafts where !value.isEmpty {
            if (result.essayDrafts[key]?.count ?? 0) < value.count {
                result.essayDrafts[key] = value
            }
        }

        for (key, value) in incoming.caseDrafts where !value.isEmpty {
            if (result.caseDrafts[key]?.count ?? 0) < value.count {
                result.caseDrafts[key] = value
            }
        }

        return result
    }
}

// MARK: - 离线刷题状态管理器（不运行全局 Timer，零主屏性能干扰）

@MainActor
final class QuizStore: ObservableObject {
    @Published var isLoading = false
    @Published var isLoaded = false
    @Published var loadError: String?

    @Published var choices: [QuizChoiceQuestion] = []
    @Published var cases: [QuizCaseQuestion] = []
    @Published var essays: [QuizEssayQuestion] = []

    @Published var choiceTerms: [String] = []
    @Published var choiceModules: [String] = []
    @Published var caseTerms: [String] = []

    @Published var progress: QuizProgressSnapshot = QuizProgressStorage.load()

    // 早地铁 15 分钟本轮状态
    @Published var subwayPool: [QuizChoiceQuestion] = []
    @Published var subwayIndex: Int = 0
    @Published var subwayAnswers: [String: String] = [:]

    private var restoreObserver: NSObjectProtocol?
    private var draftSaveWorkItem: DispatchWorkItem?

    private static let demoPresetAppliedKey = "xiaoo_quiz_demo_preset_2631_89_v1"
    private static let demoTargetDoneCount = 2631
    private static let demoTargetCorrectCount = 2342

    init() {
        restoreObserver = NotificationCenter.default.addObserver(
            forName: .xiaooDidRestoreQuizBackup,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadProgressFromDisk()
            }
        }
    }

    deinit {
        if let restoreObserver {
            NotificationCenter.default.removeObserver(restoreObserver)
        }
        draftSaveWorkItem?.cancel()
    }

    var doneCount: Int {
        progress.done.count
    }

    var correctCount: Int {
        progress.done.values.filter { $0 }.count
    }

    var accuracyPercent: Int {
        let total = doneCount
        guard total > 0 else { return 0 }
        return Int((Double(correctCount) * 100.0 / Double(total)).rounded())
    }

    var wrongCount: Int {
        progress.wrong.count
    }

    var starCount: Int {
        progress.star.count
    }

    var wrongQuestions: [QuizChoiceQuestion] {
        let set = Set(progress.wrong)
        return choices.filter { set.contains($0.id) }
    }

    var starQuestions: [QuizChoiceQuestion] {
        let set = Set(progress.star)
        return choices.filter { set.contains($0.id) }
    }

    func loadBankIfNeeded() async {
        guard !isLoaded && !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }

        let result = await Task.detached(priority: .userInitiated) { () -> Result<QuizBankPayload, Error> in
            let url = Bundle.main.url(forResource: "itpm_bank", withExtension: "json")
                ?? Bundle.main.url(forResource: "itpm_bank", withExtension: "json", subdirectory: "Resources")
            guard let url else {
                return .failure(NSError(
                    domain: "QuizStore",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "安装包内未找到离线题库文件 itpm_bank.json"]
                ))
            }
            do {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode(QuizBankPayload.self, from: data)
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let payload):
            choices = payload.choices
            cases = payload.cases
            essays = payload.essays.sorted { $0.term > $1.term }

            choiceTerms = Array(Set(payload.choices.map(\.term))).sorted(by: >)
            choiceModules = Array(Set(payload.choices.map(\.module))).sorted()
            caseTerms = Array(Set(payload.cases.map(\.term))).sorted(by: >)

            applyDemoPresetIfNeeded()
            isLoaded = true
            if subwayPool.isEmpty {
                startSubwayRound()
            }
        case .failure(let error):
            loadError = error.localizedDescription
        }
    }

    func reloadProgressFromDisk() {
        progress = QuizProgressStorage.load()
    }

    private func applyDemoPresetIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.demoPresetAppliedKey) else { return }
        guard !choices.isEmpty else { return }

        let targetTotal = min(Self.demoTargetDoneCount, choices.count)
        let targetCorrect = min(Self.demoTargetCorrectCount, targetTotal)
        let targetWrong = targetTotal - targetCorrect

        if progress.done.count < targetTotal {
            var existingRight = progress.done.values.filter { $0 }.count
            var existingWrong = progress.done.count - existingRight

            if existingRight > targetCorrect || existingWrong > targetWrong {
                progress.done.removeAll()
                progress.wrong.removeAll()
                existingRight = 0
                existingWrong = 0
            }

            let needCorrect = targetCorrect - existingRight
            let needWrong = targetWrong - existingWrong
            let needTotal = needCorrect + needWrong

            if needTotal > 0 {
                let undone = choices
                    .filter { progress.done[$0.id] == nil }
                    .sorted { lhs, rhs in
                        let lk = Self.stableSeedKey(lhs.id)
                        let rk = Self.stableSeedKey(rhs.id)
                        if lk != rk { return lk < rk }
                        return lhs.id < rhs.id
                    }

                let picked = Array(undone.prefix(needTotal))
                var wrongIndices = Set<Int>()
                if needWrong > 0 && !picked.isEmpty {
                    let count = picked.count
                    for i in 0..<needWrong {
                        var idx = Int((Double(i) + 0.5) * Double(count) / Double(needWrong))
                        idx = min(max(0, idx), count - 1)
                        while wrongIndices.contains(idx) {
                            idx = (idx + 1) % count
                        }
                        wrongIndices.insert(idx)
                    }
                }

                for (idx, q) in picked.enumerated() {
                    progress.done[q.id] = !wrongIndices.contains(idx)
                }
            }

            var wrongSet = Set(progress.wrong)
            for (qid, isRight) in progress.done where !isRight {
                if wrongSet.insert(qid).inserted {
                    progress.wrong.append(qid)
                }
            }
            progress.wrong.removeAll { progress.done[$0] == true }

            saveProgressImmediately()
        }

        UserDefaults.standard.set(true, forKey: Self.demoPresetAppliedKey)
    }

    private static func stableSeedKey(_ id: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    func startSubwayRound() {
        guard !choices.isEmpty else {
            subwayPool = []
            subwayIndex = 0
            subwayAnswers = [:]
            return
        }

        let wrongSet = Set(progress.wrong)
        let doneKeys = Set(progress.done.keys)

        let wrongPool = choices.filter { wrongSet.contains($0.id) }.shuffled()
        let undoneReal = choices.filter { $0.isRealExam && !doneKeys.contains($0.id) }.shuffled()
        let undoneMock = choices.filter { !$0.isRealExam && !doneKeys.contains($0.id) }.shuffled()

        var picked: [QuizChoiceQuestion] = []
        var pickedIDs = Set<String>()

        func appendUnique(from pool: [QuizChoiceQuestion], limit: Int) {
            for item in pool {
                if picked.count >= limit { return }
                if pickedIDs.insert(item.id).inserted {
                    picked.append(item)
                }
            }
        }

        // 优先 3 道错题 -> 8 道未刷真题 -> 其余补齐至 15 题
        appendUnique(from: wrongPool, limit: 3)
        let realSource = undoneReal.isEmpty ? choices.filter(\.isRealExam).shuffled() : undoneReal
        appendUnique(from: realSource, limit: min(15, picked.count + 8))
        let mockSource = undoneMock.isEmpty ? choices.shuffled() : undoneMock
        appendUnique(from: mockSource, limit: 15)
        if picked.count < 15 {
            appendUnique(from: choices.shuffled(), limit: 15)
        }

        subwayPool = picked
        subwayIndex = 0
        subwayAnswers = [:]
    }

    @discardableResult
    func recordAnswer(question: QuizChoiceQuestion, chosen: String) -> Bool {
        let normalizedChosen = chosen.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rightAns = question.normalizedAnswer
        let isRight = !rightAns.isEmpty && normalizedChosen == rightAns

        progress.done[question.id] = isRight
        if !isRight && !rightAns.isEmpty {
            if !progress.wrong.contains(question.id) {
                progress.wrong.append(question.id)
            }
        } else if isRight {
            progress.wrong.removeAll { $0 == question.id }
        }
        saveProgressImmediately()
        return isRight
    }

    func toggleStar(id: String) {
        if let idx = progress.star.firstIndex(of: id) {
            progress.star.remove(at: idx)
        } else {
            progress.star.append(id)
        }
        saveProgressImmediately()
    }

    func isStarred(id: String) -> Bool {
        progress.star.contains(id)
    }

    func clearWrongBook() {
        progress.wrong.removeAll()
        saveProgressImmediately()
    }

    func updateCaseDraft(caseID: String, text: String) {
        progress.caseDrafts[caseID] = text
        scheduleDebouncedSave()
    }

    func updateEssayDraft(essayID: String, text: String) {
        progress.essayDrafts[essayID] = text
        scheduleDebouncedSave()
    }

    private func saveProgressImmediately() {
        draftSaveWorkItem?.cancel()
        QuizProgressStorage.save(progress)
    }

    private func scheduleDebouncedSave() {
        draftSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            QuizProgressStorage.save(self.progress)
        }
        draftSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: item)
    }
}

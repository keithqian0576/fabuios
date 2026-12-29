import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var state: AppState
    @Published var toast: String = ""
    private let vocab = Vocabulary.shared
    private var toastTask: Task<Void, Never>?

    private init() {
        if let data = try? Data(contentsOf: Store.stateURL),
           let s = try? JSONDecoder().decode(AppState.self, from: data) {
            state = s
            if state.bankVersion != 4 {
                // 词库改版后旧的按索引存储的今日计划无法对应，保留按单词键的数据并重建
                state.dayPlans = [:]
                state.challengeCursor = 0
                state.bankVersion = 4
            }
        } else {
            state = Store.makeSampleState()
            Store.persist(state)
        }
        migrateExamBank()
        ensureTodayPlan()
    }

    /// 题库改版（选项/答案变化）后，旧答题记录不可沿用：清空考试记录，已掌握与积分不变
    private func migrateExamBank() {
        let v = ExamBank.shared.version
        if state.examVersion != v {
            state.examState = [:]
            state.examVersion = v
            Store.persist(state)
        }
    }

    private static var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("xiaoyingyu_state.json")
    }

    private static func persist(_ s: AppState) {
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }

    // MARK: - 持久化

    func save() {
        state.updatedAt = ISO8601DateFormatter().string(from: Date())
        Store.persist(state)
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            self?.toast = ""
        }
    }

    func exportData() -> Data? { try? JSONEncoder().encode(state) }

    /// 导入网页版导出的 JSON 备份（结构完全一致）
    func importData(_ data: Data) -> Bool {
        guard let incoming = try? JSONDecoder().decode(AppState.self, from: data) else { return false }
        var s = incoming
        if s.bankVersion != 4 {
            // 老版本按索引存的计划无法对应新词库，保留按单词键的数据并重建今日计划
            s.dayPlans = [:]
            s.challengeCursor = 0
        }
        state = mergeStates(state, s)
        state.bankVersion = 4
        state.isSample = false
        let v = ExamBank.shared.version
        if state.examVersion != v { state.examState = [:]; state.examVersion = v }
        ensureTodayPlan()
        save()
        return true
    }

    private func mergeStates(_ local: AppState, _ remote: AppState) -> AppState {
        let base = (local.updatedAt >= remote.updatedAt) ? local : remote
        let other = (local.updatedAt >= remote.updatedAt) ? remote : local
        var m = base
        for (k, v) in other.learned where m.learned[k] == nil { m.learned[k] = v }
        for (k, v) in other.learnedWords where m.learnedWords[k] == nil { m.learnedWords[k] = v }
        for (k, v) in other.dayPlans where m.dayPlans[k] == nil { m.dayPlans[k] = v }
        for (k, v) in other.challenges where m.challenges[k] == nil { m.challenges[k] = v }
        for (k, v) in other.readRounds { m.readRounds[k] = max(m.readRounds[k] ?? 0, v) }
        for (k, v) in other.dailyAwards { m.dailyAwards[k] = (m.dailyAwards[k] ?? [:]).merging(v) { a, _ in a } }
        for (k, v) in other.reviewDone { m.reviewDone[k] = max(m.reviewDone[k] ?? 0, v) }
        for (k, v) in other.reviewStats {
            let a = m.reviewStats[k] ?? ReviewStat()
            m.reviewStats[k] = ReviewStat(pass: max(a.pass, v.pass), fail: max(a.fail, v.fail))
        }
        for (k, v) in other.reviewFailDaily {
            var set = Set(m.reviewFailDaily[k] ?? [])
            for x in v { set.insert(x) }
            m.reviewFailDaily[k] = Array(set)
        }
        let ids = Set(m.ledger.map { $0.id })
        m.ledger.append(contentsOf: other.ledger.filter { !ids.contains($0.id) })
        let eids = Set(m.exchanges.map { $0.id })
        m.exchanges.append(contentsOf: other.exchanges.filter { !eids.contains($0.id) })
        m.checkins = Array(Set(m.checkins + other.checkins)).sorted()
        return m
    }

    func clearSample() {
        state = Store.makeBlankState()
        ensureTodayPlan()
        save()
    }

    func resetAll() {
        state = Store.makeBlankState()
        ensureTodayPlan()
        save()
    }

    // MARK: - 示例与空状态

    private static func makeSampleState() -> AppState {
        let t = DateUtil.today(), d1 = DateUtil.add(t, -1), d2 = DateUtil.add(t, -2)
        var s = AppState()
        s.bankVersion = 4
        s.isSample = true
        s.points = 46
        s.streak = 3
        s.lastCheckin = d1
        s.challengeCursor = 15
        let v = Vocabulary.shared
        var learned: [String: LearnedRecord] = [:]
        for i in 0...4 { if let w = v.word(i) { learned[w.en] = LearnedRecord(date: d2, rounds: 10) } }
        for i in 5...7 { if let w = v.word(i) { learned[w.en] = LearnedRecord(date: d1, rounds: 10) } }
        s.learned = learned
        for i in 0...14 { if let w = v.word(i) { s.learnedWords[w.en] = d2 } }
        s.dayPlans = [d2: [0, 1, 2, 3, 4], d1: [5, 6, 7, 8, 9], t: [10, 11, 12, 13, 14]]
        if let w10 = v.word(10) { s.readRounds[w10.en] = 3 }
        if let w11 = v.word(11) { s.readRounds[w11.en] = 1 }
        s.dailyAwards = [d1: ["challengeAll": true, "review": true]]
        s.challenges = [d2: ["l1": true, "l2": true, "l3": false], d1: ["l1": true, "l2": true, "l3": true]]
        s.checkins = [d2, d1]
        s.ledger = [
            LedgerItem(id: "s1", date: d2, title: "学会 5 个新词", delta: 10, type: "learn"),
            LedgerItem(id: "s2", date: d2, title: "完成今日 5 词 + 打卡", delta: 9, type: "bonus"),
            LedgerItem(id: "s3", date: d1, title: "学会 3 个新词", delta: 6, type: "learn"),
            LedgerItem(id: "s4", date: d1, title: "闯关第 1 关通过", delta: 5, type: "challenge"),
            LedgerItem(id: "s5", date: d1, title: "闯关第 2 关通过", delta: 8, type: "challenge"),
            LedgerItem(id: "s6", date: d1, title: "闯关第 3 关通过", delta: 8, type: "challenge")
        ]
        s.exchanges = [Exchange(id: "s7", date: d1, rewardId: "r1", name: "看动画片 15 分钟", cost: 30, status: "pending")]
        s.updatedAt = ISO8601DateFormatter().string(from: Date())
        return s
    }

    private static func makeBlankState() -> AppState {
        var s = AppState()
        s.bankVersion = 4
        s.isSample = false
        s.updatedAt = ISO8601DateFormatter().string(from: Date())
        return s
    }

    // MARK: - 计划与计算层

    func ensureTodayPlan() {
        let t = DateUtil.today()
        if let p = state.dayPlans[t], !p.isEmpty { return }
        rebuildTodayPlan(false)
        save()
    }

    /// 今日学习只取「未学习」的词；家长模式初始化后用它把已学习的词换出去
    func rebuildTodayPlan(_ force: Bool) {
        let t = DateUtil.today()
        var cur = force ? [] : (state.dayPlans[t] ?? []).filter { !isWordLearned($0) }
        var used = Set<Int>()
        for arr in state.dayPlans.values { used.formUnion(arr) }
        for w in state.learnedWords.keys { if let i = vocab.indexByWord[w.lowercased()] { used.insert(i) } }
        for w in state.readRounds.keys { if let i = vocab.indexByWord[w.lowercased()] { used.insert(i) } }
        var i = 0
        while i < vocab.words.count && cur.count < state.dailyCount {
            if !used.contains(i), !cur.contains(i) { cur.append(i); used.insert(i) }
            i += 1
        }
        state.dayPlans[t] = cur
    }

    func todayPlan() -> [Int] { state.dayPlans[DateUtil.today()] ?? [] }

    func overdue() -> [OverdueItem] {
        let t = DateUtil.today()
        var out: [OverdueItem] = []
        for d in state.dayPlans.keys.sorted() where d < t {
            for i in state.dayPlans[d] ?? [] {
                if !isWordLearned(i) { out.append(OverdueItem(idx: i, planDate: d)) }
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    func word(_ idx: Int) -> WordEntry? { vocab.word(idx) }
    func level(of idx: Int) -> Level { vocab.level(of: idx) }

    func readRounds(_ idx: Int) -> Int {
        guard let w = vocab.word(idx) else { return 0 }
        return min(Rules.learnRounds, state.readRounds[w.en] ?? 0)
    }

    func isReadDone(_ idx: Int) -> Bool { readRounds(idx) >= Rules.learnRounds }

    /// 已学习：跟读满 10 遍或家长模式初始化
    func isWordLearned(_ idx: Int) -> Bool {
        guard let w = vocab.word(idx) else { return false }
        return state.learnedWords[w.en] != nil
    }
    /// 已掌握：闯关第 3 关英中三星
    func isWordMastered(_ idx: Int) -> Bool {
        guard let w = vocab.word(idx) else { return false }
        return state.learned[w.en] != nil
    }
    func markWordStudied(_ idx: Int) -> Bool {
        guard let w = vocab.word(idx), state.learnedWords[w.en] == nil else { return false }
        state.learnedWords[w.en] = DateUtil.today()
        return true
    }
    /// 复习未通过：退回未掌握，仍保留已学习
    @discardableResult
    func unmasterWord(_ word: String) -> Bool {
        state.learned.removeValue(forKey: word) != nil
    }
    /// 闯关池：已学习但未掌握
    func studiedNotMastered() -> [Int] {
        state.learnedWords.keys.compactMap { vocab.indexByWord[$0.lowercased()] }
            .filter { !isWordMastered($0) }.sorted()
    }
    /// 复习池：仅已掌握
    func masteredIndices() -> [Int] {
        state.learned.keys.compactMap { vocab.indexByWord[$0.lowercased()] }
    }
    func textbooks() -> [Textbook] { vocab.textbooks }

    /// 家长模式初始化：按教材顺序把前 n 个词标记为「已掌握」（同时补「已学习」，只追加、不计分）
    /// 与网页 / 安卓 initMasteredWords 口径一致：不写积分流水、不改兑换与打卡
    func initMasteredWords(key: String, n: Int) {
        guard let tb = vocab.textbooks.first(where: { $0.key == key }) else {
            showToast("请选择教材"); return
        }
        let count = max(0, min(n, tb.indices.count))
        guard count > 0 else { showToast("请填写大于 0 的单词数"); return }
        var added = 0
        for i in tb.indices.prefix(count) {
            guard let w = vocab.word(i) else { continue }
            _ = markWordStudied(i)   // 已掌握属于已学习，两级状态同时补齐
            if state.learned[w.en] == nil {
                var rec = LearnedRecord(date: DateUtil.today(), rounds: readRounds(i))
                rec.source = "init"
                state.learned[w.en] = rec
                added += 1
            }
        }
        rebuildTodayPlan(false)
        save()
        showToast("已把\(tb.name)前 \(count) 个词标记为已掌握（新增 \(added) 个），并同步标记已学习；积分与打卡不变")
    }

    // MARK: - 单元考试（题库由 ExamBank 提供，答题记录存于 state.examState）
    let exams = ExamBank.shared
    @Published var examActiveId: String? = nil
    @Published var examMakeupId: String? = nil
    @Published var examResultId: String? = nil
    @Published var examLastMakeupId: String? = nil
    private var examSince: Date? = nil

    /// 当前答题会话：正式考试或错题补考（补考同样累计在场用时）
    var examSessionId: String? { examActiveId ?? examMakeupId }

    func examStatus(_ u: ExamUnit) -> String {
        guard u.words.allSatisfy({ state.learned[$0] != nil || state.learned[$0.lowercased()] != nil }) else { return "locked" }
        if let r = state.examState[u.id] { return r.completed ? "done" : "doing" }
        return "ready"
    }
    func examFmt(_ sec: Double) -> String {
        let v = max(0, Int(sec))
        return "\(v / 60) 分 " + String(format: "%02d", v % 60) + " 秒"
    }
    func examElapsed(_ u: ExamUnit, _ r: ExamRecord?) -> Double {
        var v = r?.elapsed ?? 0
        if examSessionId == u.id, let s = examSince { v += Date().timeIntervalSince(s) }
        return v
    }
    /// 只在「在考试中」累计用时；退出、切后台、离开页面时不计
    func examPause() {
        if let id = examSessionId, let s = examSince, var r = state.examState[id] {
            r.elapsed += Date().timeIntervalSince(s)
            state.examState[id] = r
            save()
        }
        examSince = nil
    }
    func examResume() {
        if examSessionId != nil, examSince == nil { examSince = Date() }
    }
    func examOpen(_ id: String) {
        guard let u = exams.units.first(where: { $0.id == id }) else { return }
        let st = examStatus(u)
        if st == "locked" { showToast("该 Unit 还有单词未掌握，先去闯关把它们变成「已掌握」"); return }
        if st == "done" { showToast("该 Unit 已完成，可点「查看成绩」或「初始化」重新考试"); return }
        examPause()
        if state.examState[id] == nil { state.examState[id] = ExamRecord() }
        examActiveId = id
        examMakeupId = nil
        examSince = Date()
        save()
    }
    func examExit() {
        let wasMakeup = examMakeupId != nil
        examPause()
        examActiveId = nil
        examMakeupId = nil
        showToast(wasMakeup ? "已保存补考断点，下次从错题继续" : "已保存断点，下次从这里继续")
    }
    func examReset(_ id: String) {
        if examSessionId == id { examPause(); examActiveId = nil; examMakeupId = nil }
        state.examState.removeValue(forKey: id)
        save()
        showToast("\(id) 已初始化，可重新考试")
    }
    func examNextQuestion(_ u: ExamUnit, _ r: ExamRecord) -> Int? {
        for k in u.start..<(u.start + u.count) where r.answers[String(k)] == nil { return k }
        return nil
    }
    func examScore(_ u: ExamUnit, _ r: ExamRecord) -> Double {
        var c = 0
        for k in u.start..<(u.start + u.count) {
            if r.answers[String(k)] == exams.questions[k].answer { c += 1 }
        }
        return (Double(c) * 100.0 / Double(u.count) * 10).rounded() / 10
    }
    func examAnswer(_ u: ExamUnit, _ qi: Int, _ opt: Int) {
        if examMakeupId == u.id { examMakeupAnswer(u, qi, opt); return }
        guard examActiveId == u.id, var r = state.examState[u.id], !r.completed else { return }
        r.answers[String(qi)] = opt
        state.examState[u.id] = r
        if examNextQuestion(u, r) == nil {
            examPause()
            var done = state.examState[u.id] ?? r
            done.completed = true
            done.score = examScore(u, done)
            state.examState[u.id] = done
            examActiveId = nil
            showToast("\(u.id) 完成！得分 \(Int(done.score)) / 100")
        }
        save()
    }

    // MARK: - 错题与错题补考
    /// 已完成且作答与正确答案不符的题（全局题号）；补考题目序列就是当前错题
    func examWrongQuestions(_ u: ExamUnit, _ r: ExamRecord?) -> [Int] {
        guard let r = r, r.completed else { return [] }
        var out: [Int] = []
        for k in u.start..<(u.start + u.count) {
            if let a = r.answers[String(k)], a != exams.questions[k].answer { out.append(k) }
        }
        return out
    }
    func examCanMakeup(_ u: ExamUnit) -> Bool {
        !examWrongQuestions(u, state.examState[u.id]).isEmpty
    }
    func examMakeupNextQuestion(_ u: ExamUnit, _ r: ExamRecord) -> Int? {
        let wrong = examWrongQuestions(u, r)
        for k in wrong where r.makeup[String(k)] == nil { return k }
        return nil
    }
    func examMakeupOpen(_ id: String) {
        guard let u = exams.units.first(where: { $0.id == id }), examCanMakeup(u) else {
            showToast("该 Unit 暂无错题可补考"); return
        }
        examPause()
        examActiveId = nil
        examMakeupId = id
        examLastMakeupId = id
        examSince = Date()
        save()
    }
    func examMakeupAnswer(_ u: ExamUnit, _ qi: Int, _ opt: Int) {
        guard examMakeupId == u.id, var r = state.examState[u.id], r.completed else { return }
        r.makeup[String(qi)] = opt
        state.examState[u.id] = r
        if examMakeupNextQuestion(u, r) != nil { save(); return }
        // 补考做完：做对的错题改判为正确，按全卷 25 题重新计分；仍有错题可再次补考
        for k in examWrongQuestions(u, r) {
            if r.makeup[String(k)] == exams.questions[k].answer {
                r.answers[String(k)] = exams.questions[k].answer
            }
        }
        r.makeup = [:]
        r.score = examScore(u, r)
        state.examState[u.id] = r
        examPause()
        examMakeupId = nil
        save()
        showToast("\(u.id) 补考完成，重新计分 \(Int(r.score)) / 100")
    }
    func stats() -> Stats {
        let t = DateUtil.today(), plan = todayPlan()
        let todayDone = plan.filter { isWordLearned($0) }.count
        let todayMastered = plan.filter { isWordMastered($0) }.count
        let todayReadDone = plan.filter { isReadDone($0) }.count
        let ch = state.challenges[t] ?? [:]
        let award = state.dailyAwards[t] ?? [:]
        return Stats(points: state.points, streak: state.streak,
                     totalLearned: state.learned.count, totalStudied: state.learnedWords.count,
                     todayDone: todayDone, todayMastered: todayMastered, todayTotal: plan.count,
                     todayReadDone: todayReadDone, todayOverdue: overdue().count,
                     todayRounds: plan.reduce(0) { $0 + readRounds($1) },
                     award: award, reviewToday: state.reviewDone[t] ?? 0,
                     challengesDone: (ch["l1"] == true ? 1 : 0) + (ch["l2"] == true ? 1 : 0) + (ch["l3"] == true ? 1 : 0),
                     pendingExchanges: state.exchanges.filter { $0.status == "pending" }.count)
    }

    func addPoints(_ delta: Int, _ title: String, _ type: String) {
        state.points = max(0, state.points + delta)
        state.ledger.insert(LedgerItem(id: DateUtil.uid(), date: DateUtil.today(), title: title, delta: delta, type: type), at: 0)
        if state.ledger.count > 300 { state.ledger = Array(state.ledger.prefix(300)) }
        save()
    }

    // MARK: - 学习（10 遍跟读）

    func completeLearnRound(_ idx: Int) -> Bool {
        guard let w = vocab.word(idx) else { return false }
        let n = min(Rules.learnRounds, (state.readRounds[w.en] ?? 0) + 1)
        state.readRounds[w.en] = n
        if n >= Rules.learnRounds {
            handleLearnComplete(idx)
            return true
        }
        save()
        return false
    }

    private func handleLearnComplete(_ idx: Int) {
        guard let w = vocab.word(idx) else { return }
        let t = DateUtil.today()
        state.readRounds[w.en] = Rules.learnRounds
        _ = markWordStudied(idx)
        addPoints(5, "完成 10 遍跟读 " + w.en, "learn")
        let plan = todayPlan()
        var aw = state.dailyAwards[t] ?? [:]
        if !plan.isEmpty, plan.allSatisfy({ isReadDone($0) }), aw["study"] != true {
            aw["study"] = true
            state.dailyAwards[t] = aw
            if !state.checkins.contains(t) {
                state.checkins.append(t)
                state.streak = (state.lastCheckin == DateUtil.add(t, -1)) ? state.streak + 1 : 1
                state.lastCheckin = t
                addPoints(10, "完成今日 \(plan.count) 词学习", "bonus")
                if state.streak >= 2 { addPoints(3, "连续打卡 \(state.streak) 天奖励", "bonus") }
            }
            showToast("今日跟读完成并打卡！这 5 个词已标记「已学习」，去闯关读满三星变成「已掌握」吧")
        }
        save()
    }

    // MARK: - 闯关

    /// 闯关只挑战「已学习但未掌握」的词，今日已学习的 5 词优先
    func challengeWords(extraWords: [Int]) -> [Int] {
        if !extraWords.isEmpty { return extraWords }
        let plan = todayPlan().filter { isWordLearned($0) && !isWordMastered($0) }
        if !plan.isEmpty { return Array(plan.prefix(Rules.dailyCount)) }
        return Array(studiedNotMastered().prefix(Rules.dailyCount))
    }

    func levelPassed(_ n: Int, extra: Bool, extraLevels: [String: Bool]) -> Bool {
        if extra { return extraLevels["l\(n)"] == true }
        return state.challenges[DateUtil.today()]?["l\(n)"] == true
    }

    func dailyChallengeAllPassed() -> Bool {
        let ch = state.challenges[DateUtil.today()] ?? [:]
        return ch["l1"] == true && ch["l2"] == true && ch["l3"] == true
    }

    /// 加练继续从「已学习但未掌握」里取，跳过当前组
    func nextChallengeBatch(_ count: Int, skip: [Int] = []) -> [Int] {
        let skipped = Set(skip)
        return Array(studiedNotMastered().filter { !skipped.contains($0) }.prefix(count))
    }

    func markWordMastered(_ idx: Int) -> Bool {
        guard let w = vocab.word(idx), state.learned[w.en] == nil else { return false }
        _ = markWordStudied(idx)
        state.learned[w.en] = LearnedRecord(date: DateUtil.today(), rounds: readRounds(idx))
        addPoints(2, "闯关三星掌握新词 " + w.en, "challenge")
        return true
    }

    func completeLevel(_ n: Int, extra: Bool, extraLevels: [String: Bool]) -> (String, [String: Bool]) {
        let t = DateUtil.today()
        var ch = state.challenges[t] ?? [:]
        if extra {
            var lv = extraLevels
            lv["l\(n)"] = true
            return ("加练第 \(n) 关通过！" + (n == 3 ? "本组 5 词挑战完成，可继续挑战下一组。" : "下一关已解锁。"), lv)
        }
        if ch["l\(n)"] != true {
            ch["l\(n)"] = true
            state.challenges[t] = ch
            let reward = n == 1 ? 5 : 8
            addPoints(reward, "闯关第 \(n) 关通过", "challenge")
            if ch["l1"] == true, ch["l2"] == true, ch["l3"] == true {
                var aw = state.dailyAwards[t] ?? [:]
                if aw["challengeAll"] != true {
                    aw["challengeAll"] = true
                    state.dailyAwards[t] = aw
                    addPoints(5, "每日三关全通奖励", "bonus")
                }
            }
            showToast("第 \(n) 关通关！+\(reward) 分")
        }
        save()
        return ("恭喜通关！下一关已解锁。", extraLevels)
    }

    // MARK: - 复习（固定 20 词）


    // MARK: - 复习统计（三端统一口径）

    func reviewStat(_ word: String) -> ReviewStat { state.reviewStats[word] ?? ReviewStat() }

    func reviewWeight(_ word: String) -> Double {
        let r = reviewStat(word)
        return (1 + 3 * Double(r.fail)) / (1 + Double(r.pass))
    }

    private func weightOf(_ idx: Int) -> Double {
        guard let w = vocab.word(idx) else { return 1 }
        return reviewWeight(w.en)
    }

    private func weightedPick(_ pool: [Int]) -> Int {
        let ws = pool.map(weightOf)
        let total = ws.reduce(0, +)
        var x = Double.random(in: 0..<max(total, 0.0001))
        for (i, v) in ws.enumerated() { x -= v; if x <= 0 { return pool[i] } }
        return pool.last ?? 0
    }

    func addReviewPass(_ word: String) {
        var r = reviewStat(word)
        r.pass += 1
        state.reviewStats[word] = r
    }

    /// 点「我不会，请提醒我」：累计不会次数，并记入当天不会词名单（当天不计分、次日优先）
    func markReviewFail(_ word: String) {
        var r = reviewStat(word)
        r.fail += 1
        state.reviewStats[word] = r
        let t = DateUtil.today()
        var a = failWordsOn(t)
        if !a.contains(word) { a.append(word) }
        state.reviewFailDaily[t] = a
        unmasterWord(word)   // 复习未通过：退回未掌握，保留已学习
    }

    func failWordsOn(_ date: String) -> [String] { state.reviewFailDaily[date] ?? [] }
    func isFailToday(_ word: String) -> Bool { failWordsOn(DateUtil.today()).contains(word) }

    /// 固定 20 词：前一天不会的词优先出现，其余按 (1+3*不会)/(1+通过) 加权随机
    func makeReviewList() -> [Int] {
        let learned = masteredIndices()
        guard !learned.isEmpty else { return [] }
        var list: [Int] = []
        let y = DateUtil.add(DateUtil.today(), -1)
        var priority: [Int] = []
        for word in failWordsOn(y) {
            if let i = vocab.indexByWord[word.lowercased()], learned.contains(i), !priority.contains(i) { priority.append(i) }
        }
        priority.sort { weightOf($0) > weightOf($1) }
        for i in priority { if list.count >= Rules.reviewCount { break }; list.append(i) }
        var guardCount = 0
        while list.count < Rules.reviewCount, guardCount < 400 {
            guardCount += 1
            let pool: [Int] = learned.count >= Rules.reviewCount
                ? learned.filter { !list.contains($0) }
                : learned.filter { $0 != list.last }
            list.append(weightedPick(pool.isEmpty ? learned : pool))
        }
        return list
    }

    func reviewPassed(_ idx: Int) {
        guard let w = vocab.word(idx) else { return }
        let t = DateUtil.today()
        state.reviewDone[t] = (state.reviewDone[t] ?? 0) + 1
        addReviewPass(w.en)
        addPoints(1, "复习通过 " + w.en, "review")
        var aw = state.dailyAwards[t] ?? [:]
        if aw["review"] != true {
            aw["review"] = true
            state.dailyAwards[t] = aw
            addPoints(5, "每日复习通过奖励", "bonus")
        }
        save()
    }

    // MARK: - 奖励

    func redeem(_ reward: Reward) -> Bool {
        guard state.points >= reward.cost else { return false }
        addPoints(-reward.cost, "兑换 " + reward.name, "redeem")
        state.exchanges.append(Exchange(id: DateUtil.uid(), date: DateUtil.today(), rewardId: reward.id, name: reward.name, cost: reward.cost))
        save()
        return true
    }

    func confirmExchange(_ id: String) {
        if let i = state.exchanges.firstIndex(where: { $0.id == id }) {
            state.exchanges[i].status = "done"
            save()
        }
    }

    func addReward(name: String, cost: Int) {
        state.rewards.append(Reward(id: DateUtil.uid(), name: name, cost: cost))
        save()
    }

    func removeReward(_ id: String) {
        state.rewards.removeAll { $0.id == id }
        save()
    }
}

struct Stats {
    var points: Int
    var streak: Int
    var totalLearned: Int
    var totalStudied: Int
    var todayDone: Int
    var todayMastered: Int
    var todayTotal: Int
    var todayReadDone: Int
    var todayOverdue: Int
    var todayRounds: Int
    var award: [String: Bool]
    var reviewToday: Int
    var challengesDone: Int
    var pendingExchanges: Int
}

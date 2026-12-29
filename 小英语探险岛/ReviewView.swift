import SwiftUI

struct ReviewView: View {
    @EnvironmentObject var store: Store
    @State private var session = ReviewSession()

    private var learned: [Int] { store.masteredIndices() }
    private var currentIdx: Int { session.list.isEmpty ? 0 : session.list[min(session.idx, session.list.count - 1)] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "每日复习 · 20 词",
                              subtitle: "已掌握 \(learned.count) 词 · 今日已复习 \(store.state.reviewDone[DateUtil.today()] ?? 0) 词")

                VStack(alignment: .leading, spacing: 10) {
                    Text("从已掌握的 \(learned.count) 个单词中加权随机出 20 个" + (learned.count < Rules.reviewCount ? "（不足 20 个时循环补足）" : "") + "，英文、中文各读满 90 分（三星）就自动换下一个词；不会次数多的词更容易被抽到，昨天点过「我不会」的词今天优先出现。")
                        .font(.system(size: 13)).foregroundColor(Palette.muted)
                    BigButton(title: learned.isEmpty ? "暂无已掌握单词" : (session.started && !session.finished ? "重新开始本轮" : "开始每日复习"),
                              icon: "arrow.triangle.2.circlepath", color: Palette.purple,
                              disabled: learned.isEmpty) { start() }
                }
                .cardStyle()

                if learned.isEmpty {
                    StatusBanner(text: "还没有已掌握的单词，去「闯关挑战」第 3 关把英文和中文都读满 90 分，就会标记「已掌握」并进入复习词池。", kind: "info")
                } else if !session.started {
                    StatusBanner(text: "点击上方「开始每日复习」：固定 20 个词。满 90 分（三星）自动换下一个词；未满 90 分可继续跟读，最多重试 10 次。不会就点「我不会，请提醒我」，会先英后中领读，今天该词不计分，明天优先复习。", kind: "info")
                } else if session.finished {
                    finishView
                } else if let w = store.word(currentIdx) {
                    questionView(w: w)
                }
            }
            .padding(16).padding(.bottom, 24)
        }
        .background(Palette.bg.ignoresSafeArea())
    }

    private var finishView: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatusBanner(text: "每日复习完成！\(session.passedCount) / \(session.list.count) 题通过（英文 + 中文各读对一次，均达三星）", kind: "ok")
            let failed = Array(Set(session.list.enumerated().compactMap { i, idx in
                (session.results[i] == false) ? idx : nil
            }))
            if !failed.isEmpty {
                Text("未通过 / 不计分的词：" + failed.compactMap { store.word($0)?.en }.joined(separator: "、") + "，明天会优先复习。")
                    .font(.system(size: 13)).foregroundColor(Palette.muted)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(failed, id: \.self) { idx in
                        if let w = store.word(idx) {
                            let r = store.reviewStat(w.en)
                            Text("\(w.en)：累计通过 \(r.pass) 次 · 不会 \(r.fail) 次")
                                .font(.system(size: 12)).foregroundColor(Palette.muted)
                        }
                    }
                }
            }
            BigButton(title: "再复习一轮", icon: "arrow.triangle.2.circlepath", color: Palette.primary) { start() }
        }
        .cardStyle()
    }

    private func questionView(w: WordEntry) -> some View {
        let r = store.reviewStat(w.en)
        let noScore = store.isFailToday(w.en)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                TagView(text: "每日复习 · 第 \(session.idx + 1) / \(session.list.count) 词 · \(session.step.title)", color: Palette.purple)
                Spacer()
                Text("已通过 \(session.passedCount) 题").font(.system(size: 12)).foregroundColor(Palette.muted)
            }
            MiniProgress(percent: session.list.isEmpty ? 0 : Double(session.idx) / Double(session.list.count), color: Palette.purple)
            VStack(spacing: 4) {
                Text(w.en).font(.system(size: 34, weight: .heavy)).foregroundColor(Palette.primary)
                if !w.phonetic.isEmpty { Text(w.phonetic).font(.system(size: 13)).foregroundColor(Palette.muted) }
            }
            .frame(maxWidth: .infinity)
            Text("累计通过 \(r.pass) 次 · 不会 \(r.fail) 次" + (noScore ? " · 今天已提醒，不计分" : ""))
                .font(.system(size: 12)).foregroundColor(Palette.muted)
            BigButton(title: "我不会，请提醒我", icon: "speaker.wave.2.fill",
                      color: Palette.accent) { hint(w: w) }

            ReadControls(kind: session.step, word: w,
                         retries: session.retries, rate: session.rate,
                         explain: session.explain, explainKind: session.explainKind,
                         lock: session.lock, passedStep: false,
                         hideListen: true,
                         skipTitle: "跳过该词，继续下一个",
                         onMic: { mic(w: w) },
                         onSkip: { skip(w: w) },
                         onNext: {})
        }
        .cardStyle()
    }

    // MARK: - 逻辑

    private func start() {
        let list = store.makeReviewList()
        guard !list.isEmpty else { return }
        var s = ReviewSession()
        s.list = list
        s.results = Array(repeating: nil, count: list.count)
        s.started = true
        session = s
    }

    /// 点「我不会，请提醒我」：先英后中领读，记不会次数，当天该词不计分
    private func hint(w: WordEntry) {
        store.markReviewFail(w.en)
        store.save()
        session.explain = "已提醒：先读英文 \(w.en)，再读中文意思。今天这个词不计分且退回未掌握，明天复习优先出现。"
        session.explainKind = "info"
        Task { await SpeechService.shared.teach(en: w.en, zh: w.zhSpeak) }
    }

    /// 跳过也记为不会，且不计分
    private func skip(w: WordEntry) {
        store.markReviewFail(w.en)
        store.save()
        if session.results.indices.contains(session.idx) { session.results[session.idx] = false }
        nextWord()
    }

    private func mic(w: WordEntry) {
        guard !session.lock, session.retries < Rules.maxRetries else { return }
        if session.triedOnce { session.retries += 1 }
        session.triedOnce = true
        session.lock = true
        session.explain = ""
        let kind = session.step
        Task { @MainActor in
            do {
                let alts = try await SpeechService.shared.recognize(kind: kind)
                apply(w: w, res: Scoring.evaluate(alts, word: w, kind: kind))
            } catch {
                session.lock = false
                session.explain = "设备暂不支持自动辨识或未获得麦克风/语音识别权限，请检查权限后再点麦克风跟读。"
                session.explainKind = "info"
            }
        }
    }

    private func apply(w: WordEntry, res: RateResult) {
        session.lock = false
        session.rate = res
        if res.pass {
            if session.step == .en {
                // 满 90 分自动进入中文
                session.step = .zh
                session.retries = 0
                session.triedOnce = false
                session.explain = "英文三星通过！接着读出中文意思"
                session.explainKind = "ok"
            } else {
                // 中文满 90 分自动换下一个词
                if store.isFailToday(w.en) {
                    if session.results.indices.contains(session.idx) { session.results[session.idx] = false }
                    store.showToast("今天点过「我不会，请提醒我」，\(w.en) 本轮不计分且退回未掌握")
                } else {
                    store.reviewPassed(currentIdx)
                    if !session.passed.contains(currentIdx) { session.passed.append(currentIdx) }
                    session.passedCount += 1
                    if session.results.indices.contains(session.idx) { session.results[session.idx] = true }
                }
                nextWord()
            }
        } else {
            let left = Rules.maxRetries - session.retries
            if left <= 0 {
                store.markReviewFail(w.en)
                store.save()
                if session.results.indices.contains(session.idx) { session.results[session.idx] = false }
                store.showToast("\(w.en) 重读次数用完，退回未掌握，去闯关重新掌握它")
                nextWord()
                return
            }
            session.explain = "\(res.stars) 星（\(res.score) 分，未满 90 分），还可重读 \(left) 次"
            session.explainKind = "bad"
        }
    }

    private func nextWord() {
        session.idx += 1
        session.step = .en
        session.retries = 0
        session.triedOnce = false
        session.lock = false
        session.rate = nil
        session.explain = ""
        session.explainKind = ""
        if session.idx >= session.list.count { session.finished = true }
    }
}

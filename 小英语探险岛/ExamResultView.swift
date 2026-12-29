import SwiftUI

/// 成绩独立页：得分 / 用时 / 错题清单（题干 + 你的答案 + 正确答案）
/// 有错题时提供「错题补考」，补考结束后回到本页查看重新计分后的成绩
struct ExamResultView: View {
    @EnvironmentObject var store: Store
    let unitId: String

    private let bank = ExamBank.shared
    private var unit: ExamUnit? { bank.units.first(where: { $0.id == unitId }) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "单元考试 · 成绩与错题", subtitle: "错题补考只重做错题，做对后按全卷重新计分")
                if let u = unit, let r = store.state.examState[u.id], r.completed {
                    let wrong = store.examWrongQuestions(u, r)
                    HStack(spacing: 8) {
                        examStat("\(u.id) · \(Int(r.score)) / 100", Palette.primary)
                        examStat("已用 " + store.examFmt(store.examElapsed(u, r)), Palette.accent)
                        examStat("错题 \(wrong.count) / \(u.count)", wrong.isEmpty ? Palette.ok : Palette.danger)
                    }
                    HStack(spacing: 8) {
                        BigButton(title: "返回列表", color: Palette.muted, filled: false) { store.examResultId = nil }
                        if !wrong.isEmpty {
                            BigButton(title: "错题补考", color: Palette.primary) {
                                store.examResultId = nil
                                store.examMakeupOpen(u.id)
                            }
                        }
                        BigButton(title: "初始化", color: Palette.danger, filled: false) {
                            store.examReset(u.id)
                            store.examResultId = nil
                        }
                    }
                    if wrong.isEmpty {
                        StatusBanner(text: "全部答对，太棒了！没有错题，无需补考。", kind: "ok")
                    } else {
                        Text("错题清单").font(.system(size: 15, weight: .heavy)).foregroundColor(Palette.ink)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(wrong.enumerated()), id: \.offset) { i, k in
                                wrongRow(i + 1, k, r)
                            }
                        }
                        .background(Palette.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                } else {
                    StatusBanner(text: "该 Unit 尚未完成考试。", kind: "info")
                    BigButton(title: "返回列表", color: Palette.muted, filled: false) { store.examResultId = nil }
                }
            }
            .padding(14)
        }
        .background(Palette.bg.ignoresSafeArea())
    }

    private func examStat(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).foregroundColor(color)
            .padding(8).frame(maxWidth: .infinity)
            .background(Palette.card).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func wrongRow(_ n: Int, _ k: Int, _ r: ExamRecord) -> some View {
        let q = bank.questions[k]
        let ai = r.answers[String(k)] ?? -1
        let mine = (ai >= 0 && ai < q.options.count) ? q.options[ai] : "—"
        return VStack(alignment: .leading, spacing: 4) {
            Text("错题 \(n) · \(q.q)").font(.system(size: 14, weight: .bold)).foregroundColor(Palette.ink)
            HStack(spacing: 6) {
                Text("你的答案：" + mine).font(.system(size: 12)).foregroundColor(Palette.danger)
                Text("正确答案：" + q.options[q.answer]).font(.system(size: 12)).foregroundColor(Palette.ok)
            }
        }
        .padding(12)
    }
}

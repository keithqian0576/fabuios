import SwiftUI

/// 独立答题页：正式考试或错题补考；从 Unit 列表/成绩页推入，交卷或退出后自动返回
/// 计时只在本页可见 / App 处于前台时累计（见 Store.examPause / examResume）
struct ExamRunView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) var scenePhase
    @State private var clockText = ""

    private let bank = ExamBank.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let u = bank.units.first(where: { $0.id == store.examSessionId }),
                   let r = store.state.examState[u.id] {
                    if store.examMakeupId == u.id, let qi = store.examMakeupNextQuestion(u, r) {
                        examStage(u: u, r: r, qi: qi, makeup: true,
                                  n: (store.examWrongQuestions(u, r).firstIndex(of: qi) ?? 0) + 1,
                                  total: store.examWrongQuestions(u, r).count)
                    } else if store.examActiveId == u.id, !r.completed,
                              let qi = store.examNextQuestion(u, r) {
                        examStage(u: u, r: r, qi: qi, makeup: false,
                                  n: qi - u.start + 1, total: u.count)
                    } else {
                        StatusBanner(text: "本次考试已结束，返回 Unit 列表查看成绩。", kind: "info")
                    }
                } else {
                    StatusBanner(text: "本次考试已结束，返回 Unit 列表查看成绩。", kind: "info")
                }
            }
            .padding(14)
        }
        .background(Palette.bg.ignoresSafeArea())
        .navigationTitle("单元考试 · 答题中")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.examResume() }
        .onDisappear { store.examPause() }
        .onChange(of: scenePhase) { phase in
            if phase != .active { store.examPause() } else { store.examResume() }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if let u = bank.units.first(where: { $0.id == store.examSessionId }) {
                clockText = "已用 " + store.examFmt(store.examElapsed(u, store.state.examState[u.id]))
            }
        }
    }

    private func examStage(u: ExamUnit, r: ExamRecord, qi: Int, makeup: Bool, n: Int, total: Int) -> some View {
        let q = bank.questions[qi]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(u.id)\(makeup ? " · 错题补考" : "") · 第 \(n) / \(total) 题")
                    .font(.system(size: 16, weight: .heavy))
                Spacer()
                Text(clockText.isEmpty ? "已用 " + store.examFmt(store.examElapsed(u, r)) : clockText)
                    .font(.system(size: 12, weight: .bold)).foregroundColor(Palette.primary)
            }
            Text(q.q).font(.system(size: 18, weight: .bold))
            ForEach(Array(q.options.enumerated()), id: \.offset) { k, opt in
                BigButton(title: opt, color: Palette.primary, filled: false) {
                    store.examAnswer(u, qi, k)
                }
            }
            BigButton(title: "退出考试（保存断点）", color: Palette.muted, filled: false) { store.examExit() }
            Text(makeup
                 ? "只重做错题；补考做对的错题改判为正确，并按全卷 \(u.count) 题重新计分。仍有错题可再次补考，退出后计时暂停。"
                 : "每题 \(String(format: "%.1f", 100.0 / Double(u.count))) 分，答完 \(u.count) 题自动交卷；退出后计时暂停，不计入总用时。")
                .font(.system(size: 11)).foregroundColor(Palette.muted)
        }
        .padding(14).background(Palette.card).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

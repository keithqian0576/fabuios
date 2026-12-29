import SwiftUI

/// 单元考试列表页：每页 20 个 Unit，点「开始/继续」推入独立答题页 ExamRunView
/// 「查看成绩」打开独立成绩页；有错题时并列显示「错题补考」按钮
struct ExamView: View {
    @EnvironmentObject var store: Store
    @State private var page = 0

    private let bank = ExamBank.shared
    private let pageSize = 20

    private var pages: Int { max(1, (bank.units.count + pageSize - 1) / pageSize) }
    private var pageUnits: [ExamUnit] {
        let from = min(max(0, page), pages - 1) * pageSize
        let to = min(from + pageSize, bank.units.count)
        return Array(bank.units[from..<to])
    }
    /// 答题页（正式考试或错题补考）：交卷或点返回自动回到列表
    private var running: Binding<Bool> {
        Binding(get: { store.examActiveId != nil || store.examMakeupId != nil },
                set: { if !$0 { store.examExit() } })
    }
    /// 成绩独立页
    private var resultShown: Binding<Bool> {
        Binding(get: { store.examResultId != nil },
                set: { if !$0 { store.examResultId = nil } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "单元考试", subtitle: "每 25 题一个 Unit，全部选择题，考单词掌握")
                StatusBanner(text: "题目按词库（单词掌握）顺序排列，每 25 题编为一个纯编号 Unit（U001、U002…）。Unit 内所有题对应的单词都「已掌握」后才能开考；满分 100 分按题均分；可中途退出，下次从断点继续，总用时只累计在考试中的时间。已完成的 Unit 可「查看成绩」看错题清单，有错题时可用「错题补考」只重做错题、做对后按全卷重新计分；已开始未完成或已完成的 Unit 都可初始化后重新计分。", kind: "info")

                let counts = statusCounts()
                HStack(spacing: 8) {
                    examStat("共 \(bank.units.count) 个 Unit", Palette.primary)
                    examStat("可考 \(counts.ready)", Palette.primary)
                    examStat("进行中 \(counts.doing)", Palette.accent)
                    examStat("已完成 \(counts.done)", Palette.ok)
                }

                Text("第 \(page + 1) / \(pages) 页 · 每页 \(pageSize) 个 Unit")
                    .font(.system(size: 12, weight: .bold)).foregroundColor(Palette.muted)
                HStack(spacing: 6) {
                    pagerButton("首页", enabled: page > 0) { page = 0 }
                    pagerButton("上一页", enabled: page > 0) { page -= 1 }
                    pagerButton("下一页", enabled: page < pages - 1) { page += 1 }
                    pagerButton("末页", enabled: page < pages - 1) { page = pages - 1 }
                }

                VStack(spacing: 0) {
                    ForEach(pageUnits, id: \.id) { u in examRow(u) }
                }
                .background(Palette.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(14)
        }
        .background(Palette.bg.ignoresSafeArea())
        .navigationDestination(isPresented: running) { ExamRunView() }
        .fullScreenCover(isPresented: resultShown) {
            ExamResultView(unitId: store.examResultId ?? "").environmentObject(store)
        }
        // 补考结束（交卷或退出）后回到成绩页，查看重新计分后的结果
        .onChange(of: store.examMakeupId) { newId in
            if newId == nil, let last = store.examLastMakeupId { store.examResultId = last }
        }
    }

    private func pagerButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        BigButton(title: title, color: Palette.primary, filled: false, disabled: !enabled, action: action)
            .frame(maxWidth: .infinity)
    }

    private func examStat(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 11, weight: .bold)).foregroundColor(color)
            .padding(8).frame(maxWidth: .infinity)
            .background(Palette.card).clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func statusCounts() -> (ready: Int, doing: Int, done: Int) {
        var ready = 0, doing = 0, done = 0
        for u in bank.units {
            switch store.examStatus(u) {
            case "ready": ready += 1
            case "doing": doing += 1
            case "done": done += 1
            default: break
            }
        }
        return (ready, doing, done)
    }

    private func examRow(_ u: ExamUnit) -> some View {
        let st = store.examStatus(u)
        let r = store.state.examState[u.id]
        let color: Color = st == "locked" ? Palette.muted : st == "ready" ? Palette.primary : st == "doing" ? Palette.accent : Palette.ok
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(u.id).font(.system(size: 15, weight: .heavy))
                    Text(st == "locked" ? "未解锁" : st == "ready" ? "可开始" : st == "doing" ? "进行中" : "已完成")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(color)
                }
                Text("\(u.count) 题 · 满分 100 · 建议 \(u.suggestSeconds / 60) 分钟"
                     + (r != nil ? " · 已用 \(store.examFmt(store.examElapsed(u, r)))" : "")
                     + (r?.completed == true ? " · 得分 \(Int(r!.score)) / 100 · 错题 \(store.examWrongQuestions(u, r).count)" : ""))
                    .font(.system(size: 11)).foregroundColor(Palette.muted)
            }
            Spacer()
            if st == "locked" {
                Text("需掌握 \(u.words.count) 词").font(.system(size: 11)).foregroundColor(Palette.muted)
            } else if st == "done" {
                BigButton(title: "查看成绩", color: Palette.muted, filled: false) { store.examResultId = u.id }
                    .frame(width: 84)
                if store.examCanMakeup(u) {
                    BigButton(title: "错题补考", color: Palette.primary) { store.examMakeupOpen(u.id) }
                        .frame(width: 84)
                }
            } else {
                BigButton(title: st == "doing" ? "继续" : "开始", color: Palette.primary) { store.examOpen(u.id) }
                    .frame(width: 84)
            }
            if st == "doing" || st == "done" {
                BigButton(title: "初始化", color: Palette.danger, filled: false) { store.examReset(u.id) }
                    .frame(width: 78)
            }
        }
        .padding(12)
    }
}

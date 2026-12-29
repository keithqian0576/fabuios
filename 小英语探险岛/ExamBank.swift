import Foundation

struct ExamQuestion {
    let index: Int
    let word: String
    let q: String
    let options: [String]
    let answer: Int
    let type: String
    let source: String
}

struct ExamUnit {
    let id: String
    let start: Int
    let count: Int
    let words: [String]
    let suggestSeconds: Int
}

/// 单元考试题库：由 data/gen_exams.py 生成，三端逐项一致
final class ExamBank {
    static let shared = ExamBank()
    let units: [ExamUnit]
    let questions: [ExamQuestion]
    let version: Int

    private init() {
        var us: [ExamUnit] = []
        var qs: [ExamQuestion] = []
        var ver = 1
        if let url = Bundle.main.url(forResource: "exams", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            ver = root["version"] as? Int ?? 1
            if let arr = root["questions"] as? [[String: Any]] {
                qs = arr.enumerated().map { i, d in
                    ExamQuestion(index: i,
                                 word: d["word"] as? String ?? "",
                                 q: d["q"] as? String ?? "",
                                 options: d["options"] as? [String] ?? [],
                                 answer: d["answer"] as? Int ?? 0,
                                 type: d["type"] as? String ?? "",
                                 source: d["source"] as? String ?? "")
                }
            }
            if let arr = root["units"] as? [[String: Any]] {
                us = arr.map { d in
                    ExamUnit(id: d["id"] as? String ?? "",
                            start: d["start"] as? Int ?? 0,
                            count: d["count"] as? Int ?? 0,
                            words: d["words"] as? [String] ?? [],
                            suggestSeconds: d["suggestSeconds"] as? Int ?? 0)
                }
            }
        }
        units = us
        questions = qs
        version = ver
    }
}

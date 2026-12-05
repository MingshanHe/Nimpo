import Foundation

/// FSRS-5 记忆模型：根据每次作答算稳定度、难度和下次复习时间。
/// 公式见 https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-Algorithm
public struct FSRS: Sendable {
    public static let defaultWeights: [Double] = [
        0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
        1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
    ]
    static let decay = -0.5
    static let factor = 19.0 / 81.0

    public var w: [Double]
    public var desiredRetention: Double
    public var maximumInterval: Double

    public init(weights: [Double] = FSRS.defaultWeights, desiredRetention: Double = 0.9, maximumInterval: Double = 36500) {
        precondition(weights.count == 19)
        w = weights; self.desiredRetention = desiredRetention; self.maximumInterval = maximumInterval
    }

    public enum Grade: Int, Sendable { case again = 1, hard, good, easy }

    /// 距上次复习 t 天时的回忆概率。
    public func retrievability(elapsedDays t: Double, stability s: Double) -> Double {
        guard s > 0 else { return 0 }
        return pow(1 + FSRS.factor * t / s, FSRS.decay)
    }

    /// 达到目标回忆率所需的间隔（天）。
    public func interval(stability s: Double) -> Double {
        let i = s / FSRS.factor * (pow(desiredRetention, 1 / FSRS.decay) - 1)
        return min(max(i, 0.01), maximumInterval)
    }

    func initStability(_ g: Grade) -> Double { max(w[g.rawValue - 1], 0.1) }

    func initDifficulty(_ g: Grade) -> Double {
        clampD(w[4] - exp(w[5] * Double(g.rawValue - 1)) + 1)
    }

    func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }

    func nextDifficulty(_ d: Double, _ g: Grade) -> Double {
        let delta = -w[6] * Double(g.rawValue - 3)
        let dPrime = d + delta * (10 - d) / 9
        return clampD(w[7] * initDifficulty(.easy) + (1 - w[7]) * dPrime)
    }

    func recallStability(d: Double, s: Double, r: Double, g: Grade) -> Double {
        let hard = g == .hard ? w[15] : 1
        let easy = g == .easy ? w[16] : 1
        return s * (exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hard * easy + 1)
    }

    func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let sf = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return min(sf, s)
    }

    func shortTermStability(s: Double, g: Grade) -> Double {
        s * exp(w[17] * (Double(g.rawValue) - 3 + w[18]))
    }

    /// 作答后更新卡片的稳定度、难度、下次复习时间。
    public func review(_ card: CardState, grade g: Grade, at now: Date) -> CardState {
        var c = card
        if c.reps == 0 || c.stability <= 0 {
            c.stability = initStability(g)
            c.difficulty = initDifficulty(g)
        } else {
            let elapsed = max(0, now.timeIntervalSince(c.lastReview ?? now) / 86400)
            if elapsed < 1 {
                c.stability = max(shortTermStability(s: c.stability, g: g), 0.1)
            } else {
                let r = retrievability(elapsedDays: elapsed, stability: c.stability)
                c.stability = g == .again
                    ? max(forgetStability(d: c.difficulty, s: c.stability, r: r), 0.1)
                    : recallStability(d: c.difficulty, s: c.stability, r: r, g: g)
            }
            c.difficulty = nextDifficulty(c.difficulty, g)
        }
        if g == .again { c.lapses += c.reps > 0 ? 1 : 0 }
        c.reps += 1
        c.lastReview = now
        var days = interval(stability: c.stability)
        if g != .again { days = max(1, days.rounded()) }  // 答对至少隔一天
        c.due = now.addingTimeInterval(days * 86400)
        c.updatedAt = now
        return c
    }
}

struct BadCount: Sendable, Equatable {
    var bad = 0
    var total = 0

    mutating func add(bad isBad: Bool) {
        total += 1
        if isBad { bad += 1 }
    }

    static func + (left: BadCount, right: BadCount) -> BadCount {
        BadCount(bad: left.bad + right.bad, total: left.total + right.total)
    }

    func isWorse(than other: BadCount, chance: Double) -> Bool {
        bad * other.total > other.bad * total && chanceOfBeingThisBad(ifSameAs: other) < chance
    }

    private func chanceOfBeingThisBad(ifSameAs other: BadCount) -> Double {
        let badInBoth = bad + other.bad
        let fewest = max(0, badInBoth - other.total)
        let most = min(badInBoth, total)
        var weight = 1.0
        var all = 0.0
        var thisBad = 0.0
        for count in fewest...most {
            all += weight
            if count >= bad { thisBad += weight }
            weight *= Double(badInBoth - count) * Double(total - count)
                / (Double(count + 1) * Double(other.total - badInBoth + count + 1))
            if weight > 1e200 {
                weight /= 1e200
                all /= 1e200
                thisBad /= 1e200
            }
        }
        return thisBad / all
    }
}

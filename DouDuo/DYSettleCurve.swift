import Foundation

/// 松手之后的收尾曲线：起步速度接着手指的速度走，最后稳稳停住。
/// 以前固定用一条「先快后慢」的曲线，起步比手指快好几倍，松手那一下会看到画面突然窜出去。
/// 三次曲线，首尾斜率 = (slope, 0)；和贝塞尔 (1/3, slope/3) (2/3, 1) 是同一条，所以翻页和左右切频道手感一致。
struct DYSettleCurve: Equatable {
    /// 秒
    let duration: Double
    /// 起步斜率：1 = 匀速走完全程的速度。大于 3 会冲过头，所以封顶
    let slope: Double

    /// - distance: 还要走多远（pt，带方向）
    /// - velocity: 松手速度（pt/秒，方向和 distance 用同一个正负）
    /// - page: 一页多长（pt）
    /// - turning: 真的翻页，不是弹回原位。翻页至少给一点起步速度，慢拖松手也不拖沓
    init(distance: Double, velocity: Double, page: Double, turning: Bool) {
        let left = abs(distance)
        guard left > 0.5, page > 1 else { duration = 0.12; slope = 1; return }
        let base = 0.20 + 0.06 * min(1, left / page)
        let toward = distance > 0 ? velocity : -velocity
        let wanted = toward * base / left
        // 甩得特别快：缩短时间去配合手指，而不是把手指的速度砍掉
        duration = wanted > 3 ? max(0.14, 3 * left / toward) : base
        slope = min(3, max(turning ? 1.3 : 0, toward * duration / left))
    }

    /// 没有手指带着的自动翻页：慢慢起步、慢慢停
    static let advance = DYSettleCurve(duration: 0.38, slope: 0)

    /// 点按切换：一点就动，不慢吞吞起步
    static let tap = DYSettleCurve(duration: 0.28, slope: 1.6)

    private init(duration: Double, slope: Double) { self.duration = duration; self.slope = slope }

    /// 走了多少（0–1）
    func value(at seconds: Double) -> Double {
        let t = min(1, max(0, seconds / duration))
        return slope * t * (t - 1) * (t - 1) + t * t * (3 - 2 * t)
    }
}

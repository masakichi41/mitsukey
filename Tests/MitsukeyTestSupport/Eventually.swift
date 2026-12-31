import Testing

/// 条件が成り立つまで待つ
///
/// 期限を過ぎた場合は、その場で失敗として記録する（後に続く別の検証の失敗に紛れないようにする）
public func eventually(
    within limit: Duration = .seconds(10), isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation, _ done: () -> Bool
) async {
    let clock = ContinuousClock()
    let end = clock.now + limit
    while !done() {
        guard clock.now < end else {
            Issue.record("\(limit) 待っても条件が成り立たない", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

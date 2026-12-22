import Testing
@testable import ElyraBudget

@MainActor
struct AgeAssuranceTests {
    private struct Failure: Error {}

    private func run(
        answered: Bool = false,
        required: Result<Bool, Failure> = .success(true),
        answer: Result<Void, Failure> = .success(())
    ) async -> (answered: Bool, checked: Int, asked: Int) {
        var checked = 0
        var asked = 0
        let result = await AgeAssurance.askIfRequired(
            answered: answered,
            isRequired: {
                checked += 1
                return try required.get()
            },
            ask: {
                asked += 1
                try answer.get()
            }
        )
        return (result, checked, asked)
    }

    @Test func asksWhereAppleRequiresIt() async {
        #expect(await run() == (answered: true, checked: 1, asked: 1))
    }

    @Test func doesNotAskElsewhere() async {
        #expect(await run(required: .success(false)) == (answered: false, checked: 1, asked: 0))
    }

    @Test func doesNotAskTwice() async {
        #expect(await run(answered: true) == (answered: true, checked: 0, asked: 0))
    }

    @Test func triesAgainLaterWhenTheCheckFails() async {
        #expect(await run(required: .failure(Failure())) == (answered: false, checked: 1, asked: 0))
    }

    @Test func triesAgainLaterWhenTheQuestionFails() async {
        #expect(await run(answer: .failure(Failure())) == (answered: false, checked: 1, asked: 1))
    }
}

func runBounded<Item: Sendable, Output: Sendable>(
    _ items: [Item],
    limit: Int,
    work: @escaping @Sendable (Item) async -> Output,
    onOutput: (Output) -> Void
) async {
    await withTaskGroup(of: Output.self) { group in
        var waiting = items.makeIterator()

        func startNext() {
            guard let item = waiting.next() else { return }

            group.addTask { await work(item) }
        }

        for _ in 0..<limit {
            startNext()
        }

        for await output in group {
            onOutput(output)
            startNext()
        }
    }
}

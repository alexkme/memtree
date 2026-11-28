public struct RingBuffer<Element> {
    private var storage: [Element] = []
    private var start = 0
    public private(set) var count = 0
    public let capacity: Int

    public init(capacity: Int) {
        self.capacity = max(capacity, 1)
        storage.reserveCapacity(self.capacity)
    }

    public mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
            count = storage.count
            return
        }
        storage[start] = element
        start = (start + 1) % capacity
        count = capacity
    }

    /// 오래된 항목이 앞이다.
    public var elements: [Element] {
        guard count > 0 else { return [] }
        if storage.count < capacity { return storage }
        return Array(storage[start...]) + Array(storage[..<start])
    }
}

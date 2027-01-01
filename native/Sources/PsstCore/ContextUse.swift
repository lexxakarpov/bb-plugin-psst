/// How full the head of an agent is: what it still has of its thread, and how much it can hold. Counted and put into words
/// where bb's own field has it from, in the core of Quiet Input.
public struct ContextUse: Decodable, Equatable, Sendable {
    /// Near its end bb makes it smaller, and the agent forgets the details. From then on the sign takes a colour.
    public enum Level: String, Decodable, Sendable { case soft, risk, failed }
    public let share: Double, percent: Int, words: String, level: Level
}

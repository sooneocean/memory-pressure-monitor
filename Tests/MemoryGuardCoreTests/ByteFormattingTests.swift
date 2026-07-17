import MemoryGuardCore
import Testing

struct ByteFormattingTests {
    @Test func formatsBytes() {
        #expect(ByteFormatting.memory(512) == "512 B")
    }

    @Test func formatsMebibytesWithOneDecimalPlace() {
        #expect(ByteFormatting.memory(1_572_864) == "1.5 MiB")
    }

    @Test func formatsGibibytesWithOneDecimalPlace() {
        #expect(ByteFormatting.memory(1_610_612_736) == "1.5 GiB")
    }
}

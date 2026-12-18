import Testing
@testable import SmolCore

@Test func mediaKindsAreDistinct() {
    #expect(MediaKind.video != MediaKind.photo)
}

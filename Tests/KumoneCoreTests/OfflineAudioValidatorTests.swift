import Testing
@testable import KumoneCore

@Suite("Offline audio validator")
struct OfflineAudioValidatorTests {
    @Test func acceptsLLastPartialFLACBlockLossOnly() {
        // Core Audio decodes 2,904 complete 4,096-frame blocks of a valid QQ
        // SQ file, then throws while asked for the final 1,044 frames.
        #expect(OfflineAudioValidator.isRecoverableFLACTail(
            decodedFrames: 11_894_784,
            declaredFrames: 11_895_828,
            maximumBlockFrames: 4_096
        ))
        #expect(OfflineAudioValidator.isRecoverableFLACTail(
            decodedFrames: 1_000,
            declaredFrames: 1_100,
            maximumBlockFrames: 1_024
        ))
    }

    @Test func rejectsEarlierDecodeFailuresAndInvalidHeaders() {
        // Losing a whole final block, half the song, or failing before the
        // first decoded block is not a short-tail decoding limitation.
        #expect(!OfflineAudioValidator.isRecoverableFLACTail(
            decodedFrames: 11_894_784,
            declaredFrames: 11_902_976,
            maximumBlockFrames: 4_096
        ))
        #expect(!OfflineAudioValidator.isRecoverableFLACTail(
            decodedFrames: 0,
            declaredFrames: 1_044,
            maximumBlockFrames: 4_096
        ))
        #expect(!OfflineAudioValidator.isRecoverableFLACTail(
            decodedFrames: 1_000,
            declaredFrames: 1_100,
            maximumBlockFrames: 0
        ))
    }
}

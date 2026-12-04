import Testing
@testable import Blablabla

/// Which audio devices the Settings menu offers.
struct MicrophoneTests {
    @Test func offersRealMicrophones() {
        #expect(Microphone.isOffered(uid: "BuiltInMicrophoneDevice", hidden: false, privateAggregate: false))
    }

    @Test func offersAggregatesMadeInAudioMIDISetup() {
        #expect(Microphone.isOffered(uid: "~:AMS2_Aggregate:0", hidden: false, privateAggregate: false))
    }

    @Test func hidesCoreAudioDefaultDeviceAggregates() {
        #expect(!Microphone.isOffered(uid: "CADefaultDeviceAggregate-12289-0", hidden: false, privateAggregate: false))
    }

    @Test func hidesPrivateAggregatesAndHiddenDevices() {
        #expect(!Microphone.isOffered(uid: "com.example.tap", hidden: false, privateAggregate: true))
        #expect(!Microphone.isOffered(uid: "com.example.hidden", hidden: true, privateAggregate: false))
    }

    @Test func recognizesCoreAudioAggregatesByUID() {
        #expect(Microphone.isSystemAggregate("CADefaultDeviceAggregate-12289-0"))
        #expect(!Microphone.isSystemAggregate("BuiltInMicrophoneDevice"))
    }
}

import DatalineCore
import Testing

struct UpdateQuietPeriodTests {
    @Test func anyZoomAudioBlocksEvenBeforeAReportWouldStart() {
        let muted = AudioUse(bundleID: "us.zoom.xos", input: false, output: true)
        let mic = AudioUse(bundleID: "us.zoom.CptHost", input: true, output: false)
        let idle = AudioUse(bundleID: "us.zoom.xos", input: false, output: false)
        let other = AudioUse(bundleID: "com.example.player", input: true, output: true)
        #expect(UpdateQuietPeriod.zoomIdle(audio: [idle, other], meetingProcess: false))
        #expect(!UpdateQuietPeriod.zoomIdle(audio: [muted], meetingProcess: false))
        #expect(!UpdateQuietPeriod.zoomIdle(audio: [mic], meetingProcess: false))
        #expect(!UpdateQuietPeriod.zoomIdle(audio: [idle], meetingProcess: true))
        #expect(!UpdateQuietPeriod.zoomIdle(audio: nil, meetingProcess: false))
    }

    @Test func aCallWhilePreparingAndAGapBothRequireFreshQuiet() {
        var gate = UpdateQuietPeriod()
        for t in 0...45 { #expect(gate.ready(at: .seconds(t), idle: true) == (t == 45)) }
        let busy = gate.ready(at: .seconds(46), idle: false)
        #expect(!busy)
        for t in 47...92 { #expect(gate.ready(at: .seconds(t), idle: true) == (t == 92)) }
        let afterSleep = gate.ready(at: .seconds(200), idle: true)
        #expect(!afterSleep)
    }
}

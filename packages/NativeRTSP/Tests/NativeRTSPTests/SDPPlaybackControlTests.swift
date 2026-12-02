import Foundation
import Testing
@testable import NativeRTSP

@Suite("SDP playback control")
struct SDPPlaybackControlTests {
    @Test(arguments: ["*", "  *  "])
    func aggregateWildcardUsesSessionURL(sessionControl: String) throws {
        let baseURL = URL(string: "rtsp://example.test:8554/review")!
        let setupURL = try SDPTrackSelector.resolveControlURL(
            mediaControl: "trackID=0", sessionControl: sessionControl, baseRTSPURL: baseURL
        )
        let playURL = try SDPTrackSelector.resolvePlaybackControlURL(
            mediaControl: "trackID=0", sessionControl: sessionControl, baseRTSPURL: baseURL
        )
        #expect(setupURL.absoluteString == "rtsp://example.test:8554/review/trackID=0")
        #expect(playURL == baseURL)
    }

    @Test(arguments: [nil, "", "  "] as [String?])
    func absentAggregateControlTriesSessionPlaybackFirst(sessionControl: String?) throws {
        let baseURL = URL(string: "rtsp://example.test:8554/review")!
        let playURL = try SDPTrackSelector.resolvePlaybackControlURL(
            mediaControl: "trackID=0", sessionControl: sessionControl, baseRTSPURL: baseURL
        )
        #expect(playURL == baseURL)
    }

    @Test(arguments: ["rtsp://example.test:8554/aggregate", "/aggregate"])
    func explicitAggregateControlIsPreserved(sessionControl: String) throws {
        let playURL = try SDPTrackSelector.resolvePlaybackControlURL(
            mediaControl: "trackID=0", sessionControl: sessionControl,
            baseRTSPURL: URL(string: "rtsp://example.test:8554/review")!
        )
        #expect(playURL.absoluteString == "rtsp://example.test:8554/aggregate")
    }
}

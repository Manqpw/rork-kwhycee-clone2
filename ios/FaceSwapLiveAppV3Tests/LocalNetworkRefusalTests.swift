import Foundation
import Network
import Testing
@testable import FaceSwapLiveAppV3

struct LocalNetworkRefusalTests {
    @Test func noAuthIsRecognisedAsLocalNetworkRefusal() {
        #expect(LiveLinkListener.isAuthRefusal(.dns(-65555)))
        #expect(!LiveLinkListener.isAuthRefusal(.dns(-65570)))
        #expect(!LiveLinkListener.isAuthRefusal(.posix(.EADDRINUSE)))
        #expect(LiveLinkListener.isLocalNetworkPolicyDenied(.dns(-65570)))
    }
}

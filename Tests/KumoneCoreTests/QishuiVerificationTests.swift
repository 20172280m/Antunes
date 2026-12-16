import Foundation
import Testing
@testable import KumoneCore

@MainActor
@Suite("汽水登录安全验证")
struct QishuiVerificationTests {
    @Test func nestedCenterDecision() {
        let decision = QishuiPassportSession.unwrappedVerificationDecision([
            "verify_from": NSNull(),
            "decision_conf": ["verify_decision": #"{"verify_from":"verify_center","biz_params":{"scene":"login"}}"#]
        ])
        #expect(decision["verify_from"] as? String == "verify_center")
        #expect((decision["biz_params"] as? [String: String])?["scene"] == "login")
    }

    @Test func fallbackAddress() {
        let url = QishuiPassportSession.componentURL(in: [
            "url": NSNull(), "verify_url": " ",
            "h5_url": #"{"host":"api.qishui.com","path":"verify.js"}"#
        ])
        #expect(url?.absoluteString == "https://api.qishui.com/verify.js")
    }

    @Test func invalidOrigins() {
        let url = QishuiPassportSession.componentURL(in: [
            "url": "http://api.qishui.com/component.js",
            "verify_url": "https://qishui.com.example.org/component.js",
            "h5_url": ["host": "example.org", "path": "/component.js"]
        ])
        #expect(url == nil)
    }
}

import SwiftGlintCore
import XCTest

final class AccessibilityAccessTests: XCTestCase {
    func testRememberedRequestOnlyAllowsExplicitRetryWhileMissing() {
        var access = AccessibilityAccess.unrequested
        access.update(trusted: false, previouslyRequested: true)
        XCTAssertEqual(access, .requested)
        XCTAssertFalse(access.beginRequest(trusted: false))
        XCTAssertTrue(access.beginRequest(trusted: false, explicitRetry: true))
        XCTAssertFalse(access.beginRequest(trusted: true, explicitRetry: true))
        XCTAssertEqual(access, .granted)
        access.update(trusted: false, previouslyRequested: true)
        XCTAssertEqual(access, .requested)
    }

    func testWaitingForGrantDoesNotRepromptOrTimeOut() {
        var access = AccessibilityAccess.unrequested
        XCTAssertNil(access.pollInterval(panelVisible: false))
        XCTAssertTrue(access.beginRequest(trusted: false))
        access.update(trusted: false)
        XCTAssertFalse(access.beginRequest(trusted: false))
        XCTAssertEqual(access, .requested)
        XCTAssertEqual(access.pollInterval(panelVisible: false), 2)
        access.update(trusted: true)
        XCTAssertEqual(access, .granted)
        XCTAssertNil(access.pollInterval(panelVisible: false))
    }

    func testGrantBeforeActivationSuppressesRequestAndRevocationAllowsNewClick() {
        var access = AccessibilityAccess.unrequested
        XCTAssertFalse(access.beginRequest(trusted: true))
        XCTAssertEqual(access.pollInterval(panelVisible: true), 0.5)
        access.update(trusted: false)
        XCTAssertEqual(access, .unrequested)
        XCTAssertTrue(access.beginRequest(trusted: false))
    }
}

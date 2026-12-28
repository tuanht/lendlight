import CableCore
import XCTest

final class ApprovalQuestionTests: XCTestCase {
    func testQuestions() {
        XCTAssertEqual(ApprovalQuestion.display(name: "MacBook").title, "Let “MacBook” use this iMac as its display?")
        XCTAssertEqual(ApprovalQuestion.display(name: "MacBook").detail, "It then connects by itself when the cable is in.")
        XCTAssertEqual(ApprovalQuestion.control(name: "MacBook").title, "Let “MacBook” control this iMac with its keyboard and trackpad?")
        XCTAssertEqual(ApprovalQuestion.control(name: "MacBook").detail, "It will be able to type and click in every app here.")
    }

    func testTheNameIsMadeSafe() {
        XCTAssertEqual(ApprovalQuestion.display(name: "a\nb\u{202E}").title, "Let “a b” use this iMac as its display?")
        XCTAssertEqual(ApprovalQuestion.control(name: "").title, "Let “Unknown Mac” control this iMac with its keyboard and trackpad?")
    }
}

import CableCore

extension CaptureReport {
    static func write(_ report: CaptureReport) { log(report.text) }
}

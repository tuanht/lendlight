/// What `run` asks for at the start of each connection.
struct Request: Codable {
    enum Kind: String, Codable {
        /// Which port carries the test, and over what.
        case find
        /// Data to the server, which measures it.
        case upload
        /// Data from the server.
        case download
        case ping
    }

    var kind: Kind
    /// Connections with the same number are measured together.
    var run: UInt64 = 0
    var streams = 1
    var seconds: Double = 0
}

struct Reply: Codable {
    var sockets = false
    var port: UInt16 = 0
    var gigabits: Double = 0
    var error: String?
}

let pingSize = 16

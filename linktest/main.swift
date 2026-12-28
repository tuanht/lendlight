// Measures speed and delay over the direct cable: `serve` on one Mac, `run` on the other.
import Darwin
import Foundation

let usage = """
usage: linktest serve [--sockets]
       linktest run --seconds <n> [--streams <1 or 4>] [--sockets]
"""

struct Options {
    var serve = false
    var sockets = false
    var loopback = false
    var seconds: Double = 0
    var streams = 1

    init?(_ arguments: [String]) {
        var rest = arguments[...]
        switch rest.popFirst() {
        case "serve": serve = true
        case "run": break
        default: return nil
        }
        while let argument = rest.popFirst() {
            switch argument {
            case "--sockets": sockets = true
            case "--loopback": loopback = true
            case "--seconds" where !serve:
                guard let value = rest.popFirst().flatMap(Double.init), value > 0, value <= 3600 else { return nil }
                seconds = value
            case "--streams" where !serve:
                guard let value = rest.popFirst().flatMap({ Int($0) }), value == 1 || value == 4 else { return nil }
                streams = value
            default: return nil
            }
        }
        if !serve && seconds == 0 { return nil }
    }
}

// The output is usually read through ssh or a file, and a dead peer must be an error, not a signal.
setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

guard let options = Options(Array(CommandLine.arguments.dropFirst())) else {
    fputs(usage + "\n", stderr)
    exit(2)
}

do {
    if options.serve {
        try serve(options)
    } else {
        try run(options)
    }
} catch {
    fputs("linktest: \(error)\n", stderr)
    exit(1)
}

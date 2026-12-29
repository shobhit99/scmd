import Foundation

struct Output {
    var text: String
    var fields: [String: Any] = [:]
}

enum Failure: Error {
    case failed(String)
    case usage(String)
    case notFound(String, candidates: [String] = [])
    case permission(String)

    static let accessibility = missing("Accessibility")

    static func missing(_ permission: String) -> Failure {
        .permission(
            "\(permission) permission is missing. Allow \"scmd\" in System Settings > "
            + "Privacy & Security > \(permission), or run `scmd doctor --prompt`"
        )
    }

    var message: String {
        switch self {
        case .failed(let message), .usage(let message), .permission(let message): message
        case .notFound(let message, let candidates):
            candidates.isEmpty ? message : message + ": " + candidates.joined(separator: ", ")
        }
    }

    var exitCode: Int32 {
        switch self {
        case .failed: 1
        case .usage: 2
        case .notFound: 3
        case .permission: 4
        }
    }

    var kind: String {
        switch self {
        case .failed: "failed"
        case .usage: "usage"
        case .notFound(_, let candidates): candidates.isEmpty ? "not_found" : "ambiguous"
        case .permission: "permission"
        }
    }
}

func emit(_ output: Output, json: Bool) {
    json ? printJSON(["ok": true, "message": output.text].merging(output.fields) { $1 })
         : print(output.text)
}

func emit(_ failure: Failure, json: Bool) {
    guard json else {
        FileHandle.standardError.write(Data("scmd: \(failure.message)\n".utf8))
        return
    }
    var object: [String: Any] = ["ok": false, "error": failure.kind, "message": failure.message]
    if case .notFound(_, let candidates) = failure, !candidates.isEmpty {
        object["candidates"] = candidates
    }
    printJSON(object)
}

private func printJSON(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(
        withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]
    )
    print(String(decoding: data, as: UTF8.self))
}

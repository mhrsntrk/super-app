// Text transforms for the clipboard picker, and decoders shared with the QR scanner.

import Foundation

enum Transform: String, CaseIterable {
    case decodeJWT = "Decode JWT / SD-JWT"
    case prettyJSON = "Pretty-Print JSON"
    case minifyJSON = "Minify JSON"
    case base64Decode = "Base64 Decode"
    case base64Encode = "Base64 Encode"
    case urlDecode = "URL Decode"
    case urlEncode = "URL Encode"
    case stripTracking = "Remove Tracking from Links"
    case trim = "Trim Whitespace"
    case lower = "lowercase"
    case upper = "UPPERCASE"
    case titleCase = "Title Case"
    case sortLines = "Sort Lines"
    case uniqueLines = "Remove Duplicate Lines"

    func apply(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .decodeJWT: return decodeJWTString(t)
        case .prettyJSON: return json(t, pretty: true)
        case .minifyJSON: return json(t, pretty: false)
        case .base64Decode:
            guard let d = base64URLData(t), let out = String(data: d, encoding: .utf8), !out.isEmpty else { return nil }
            return out
        case .base64Encode: return Data(s.utf8).base64EncodedString()
        case .urlDecode:
            guard let out = s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding, out != s else { return nil }
            return out
        case .urlEncode: return s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(.init(charactersIn: "&=+?/:#")))
        case .stripTracking:
            let out = stripTrackingParams(s)
            return out == s ? nil : out
        case .trim: return t == s ? nil : t
        case .lower: return s.lowercased()
        case .upper: return s.uppercased()
        case .titleCase: return s.capitalized
        case .sortLines:
            let lines = s.components(separatedBy: .newlines)
            return lines.count > 1 ? lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: "\n") : nil
        case .uniqueLines:
            var seen = Set<String>()
            let lines = s.components(separatedBy: .newlines).filter { seen.insert($0).inserted }
            let out = lines.joined(separator: "\n")
            return out == s ? nil : out
        }
    }

    /// Transforms that would change this text, most specific first.
    static func applicable(to s: String) -> [Transform] {
        allCases.filter { $0.apply(s) != nil }
    }
}

// MARK: - Decoders

func base64URLData(_ s: String) -> Data? {
    var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !b.isEmpty, b.range(of: "^[A-Za-z0-9+/=]+$", options: .regularExpression) != nil else { return nil }
    while b.count % 4 != 0 { b += "=" }
    return Data(base64Encoded: b)
}

private func jsonObject(_ d: Data) -> Any? { try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) }

func json(_ s: String, pretty: Bool) -> String? {
    guard let first = s.first, "{[".contains(first), let obj = jsonObject(Data(s.utf8)) else { return nil }
    return render(obj, pretty: pretty)
}

func render(_ obj: Any, pretty: Bool = true) -> String? {
    var opts: JSONSerialization.WritingOptions = [.withoutEscapingSlashes, .fragmentsAllowed]
    if pretty { opts.formUnion([.prettyPrinted, .sortedKeys]) }
    guard let d = try? JSONSerialization.data(withJSONObject: obj, options: opts) else { return nil }
    return String(data: d, encoding: .utf8)
}

private func jwtPart(_ s: Substring) -> Any? { base64URLData(String(s)).flatMap(jsonObject) }

/// Plain JWT, or SD-JWT (`jwt~disclosure~...~[kb-jwt]`), to one JSON document.
func decodeJWTObject(_ s: String) -> [String: Any]? {
    let segments = s.split(separator: "~", omittingEmptySubsequences: false)
    guard let jwt = segments.first else { return nil }
    let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, let header = jwtPart(parts[0]) as? [String: Any], let payload = jwtPart(parts[1]) else { return nil }
    var out: [String: Any] = ["header": header, "payload": payload]
    if segments.count > 1 {
        var disclosures: [Any] = []
        var kb: [String: Any]?
        for (i, seg) in segments.dropFirst().enumerated() where !seg.isEmpty {
            let isLast = i == segments.count - 2
            if isLast, seg.split(separator: ".").count == 3 {
                let p = seg.split(separator: ".")
                kb = ["header": jwtPart(p[0]) ?? [:], "payload": jwtPart(p[1]) ?? [:]]
            } else if let arr = base64URLData(String(seg)).flatMap(jsonObject) as? [Any], arr.count >= 2 {
                // A disclosure is [salt, name, value] (object property) or [salt, value] (array element).
                // Anything shorter is malformed and skipped, never indexed.
                disclosures.append(arr.count == 3 ? ["salt": arr[0], "name": arr[1], "value": arr[2]] : ["salt": arr[0], "value": arr[arr.count - 1]])
            }
        }
        out["disclosures"] = disclosures
        if let kb { out["keyBinding"] = kb }
    }
    return out
}

func decodeJWTString(_ s: String) -> String? { decodeJWTObject(s).flatMap { render($0) } }

func looksLikeJWT(_ s: String) -> Bool {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.count > 20 && !t.contains(" ") && t.hasPrefix("ey") && decodeJWTObject(t) != nil
}

private let trackingKeys: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "yclid",
                                         "_hsenc", "_hsmi", "ref_src", "si", "spm", "oly_anon_id", "oly_enc_id", "vero_id"]

/// Removes utm_* and known click-id parameters from every link in the text.
func stripTrackingParams(_ s: String) -> String {
    guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return s }
    var out = s
    for m in det.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
        guard let url = m.url, var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = c.queryItems, let r = Range(m.range, in: out) else { continue }
        let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") && !trackingKeys.contains($0.name.lowercased()) }
        guard kept.count != items.count else { continue }
        c.queryItems = kept.isEmpty ? nil : kept
        if let clean = c.string { out.replaceSubrange(r, with: clean) }
    }
    return out
}

// MARK: - QR payload reading (OpenID4VP, OID4VCI, links, JWTs)

struct DecodedPayload {
    var kind: String
    var fields: [(String, String)]
    var url: URL?
}

func decodePayload(_ raw: String) -> DecodedPayload {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if looksLikeJWT(t), let obj = decodeJWTObject(t) {
        return DecodedPayload(kind: obj["disclosures"] != nil ? "SD-JWT" : "JWT",
                              fields: obj.keys.sorted().map { ($0, render(obj[$0]!) ?? "") }, url: nil)
    }
    guard let c = URLComponents(string: t), let scheme = c.scheme?.lowercased() else {
        return DecodedPayload(kind: "Text", fields: [], url: nil)
    }
    var fields: [(String, String)] = []
    for q in c.queryItems ?? [] {
        var v = q.value ?? ""
        if let first = v.first, "{[".contains(first), let pretty = json(v, pretty: true) { v = pretty }
        else if looksLikeJWT(v), let d = decodeJWTString(v) { v = d }
        fields.append((q.name, v))
    }
    let kind: String
    switch scheme {
    case "openid4vp", "eudi-openid4vp", "mdoc-openid4vp", "haip": kind = "OpenID4VP presentation request"
    case "openid-credential-offer", "haip-vci": kind = "OpenID4VCI credential offer"
    case "openid": kind = "OpenID request"
    case "http", "https":
        kind = "Link"
        fields.insert(("host", c.host ?? ""), at: 0)
        if !c.path.isEmpty { fields.insert(("path", c.path), at: 1) }
    case "wifi": kind = "Wi-Fi network"
    case "mailto", "tel", "sms": kind = scheme.capitalized
    default: kind = "\(scheme): link"
    }
    return DecodedPayload(kind: kind, fields: fields, url: URL(string: t))
}

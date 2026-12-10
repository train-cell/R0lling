import Foundation

/// Local, deterministic scrubbing for common identifiers in provider-bound text.
/// This does not inspect image pixels. Greek names/addresses are BEST-EFFORT: only
/// label-anchored (Όνομα:/Επώνυμο:), honorific-anchored (κύριος/κυρία/κ. + name) and
/// street-marker-anchored (Οδός/Λεωφόρος/Πλατεία + name) spans are caught; free-form
/// proper nouns and unmarked addresses are NOT (deterministic regex cannot distinguish
/// Greek proper nouns from common nouns reliably — see P8-T2 evidence for the honest table).
public enum OutboundPIIRedactor {
    private static let emailPattern =
        #"(?<![\p{L}\p{N}._%+-])[\p{L}\p{N}._%+-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+(?![\p{L}\p{N}-])"#
    private static let ibanPattern = #"(?<![A-Z0-9])[A-Z]{2}\d{2}(?:[ -]?[A-Z0-9]{4}){2,7}(?:[ -]?[A-Z0-9]{1,4})(?![A-Z0-9])"#
    /// The `(?<!\d[ -])` guard keeps a card match from starting inside a longer separated
    /// digit run (e.g. the body of a checksum-invalid IBAN), which would partially redact
    /// non-PII; a card must start at the beginning of its digit run.
    private static let paymentCardPattern = #"(?<!\d)(?<!\d[ -])(?:\d[ -]?){12,18}\d(?!\d)"#
    private static let usSocialSecurityPattern = #"(?<!\d)\d{3}[- ]\d{2}[- ]\d{4}(?!\d)"#
    private static let greekTaxIDPattern =
        #"(?<![\p{L}])(?:ΑΦΜ|AFM|tax(?:payer)?\s*ID)\s*[:#]?\s*\d(?:[ -]?\d){8}(?!\d)"#
    /// Bare (unlabeled) 9-digit AFM — redacted only when it passes the official check digit
    /// (see `passesAFMChecksum`), so arbitrary 9-digit reference numbers survive.
    private static let bareGreekTaxIDPattern = #"(?<!\d)\d{9}(?!\d)"#
    /// Country codes never start with 0 (E.164) — `[1-9]\d{0,2}` keeps digit runs such as an
    /// invalid IBAN body ("… 0000 0001 2345 …") from being misread as a 00-prefixed call.
    private static let internationalPhonePattern =
        #"(?<![\p{L}\p{N}])(?:\+\s?[1-9]\d{0,2}|00\s?[1-9]\d{0,2})(?:[\s().-]*\d){7,12}(?!\d)"#
    private static let greekPhonePattern = #"(?<!\d)(?:2\d{9}|69\d{8})(?!\d)"#
    /// Greek landlines split as area-code + subscriber number (210 1234567 / 2310 123456 /
    /// 28210 45678). The second-digit restriction keeps year-like runs (2026…) out.
    private static let greekSplitPhonePattern =
        #"(?<![\p{L}\p{N}])(?<!\d[ .-])(?:2[1345678]\d[ .-]\d{7}|2[1345678]\d{2}[ .-]\d{6}|28[1-9]\d{2}[ .-]\d{5})(?!\d)"#
    /// Dotted separators are deliberately excluded: in el-GR locale dots separate thousands
    /// and decimal dates (12.03.2026, 12.345.678) — redacting those would corrupt non-PII.
    private static let groupedPhonePattern =
        #"(?<![\p{L}\p{N}])(?<!\d[ .-])(?:\d{2,4}|\(\d{2,4}\))[ -]+\d{2,4}[ -]+\d{3,4}(?![\p{L}\p{N}])(?![ .-]+\d)"#
    /// Best-effort Greek name PII — label-anchored (case-insensitive; the labels are
    /// unambiguous keywords and over-redacting their value is safe).
    private static let labeledGreekNamePattern =
        #"(?<![\p{L}])(?:Όνομα|Ονομα|Επώνυμο)\s*[:#]\s*[^\n,.;:]+"#
    /// Best-effort Greek name PII — honorific-anchored + capitalized proper noun.
    /// Case-SENSITIVE: the capitalization is the proper-noun signal («ο κύριος λόγος»
    /// must survive; «κύριος Παπαδόπουλος» must not).
    private static let greekHonorificNamePattern =
        #"(?:κυρία|Κυρία|ΚΥΡΙΑ|κύριος|Κύριος|ΚΥΡΙΟΣ|κύριο|Κύριο|ΚΥΡΙΟ|κ\.|Κ\.)\s+[\p{Lu}][\p{Script=Greek}]*(?:\s+[\p{Lu}][\p{Script=Greek}]*){0,2}"#
    /// Best-effort Greek address PII — street-marker-anchored (case-sensitive, same reason).
    private static let greekStreetAddressPattern =
        #"(?:Οδός|Λεωφόρος|Πλατεία|Οδ\.)\s+[\p{Lu}][\p{Script=Greek}]*(?:\s+[\p{Lu}][\p{Script=Greek}]*){0,2}(?:\s+\d+)?"#

    private static let replacement = "[REDACTED]"

    /// Redacts common email, checksum-valid IBAN/card/AFM, SSN, and phone patterns from free
    /// text, plus best-effort anchored Greek names/addresses. Order matters: checksum-gated
    /// patterns (IBAN/card) run before the bare-AFM and phone patterns so a confirmed IBAN or
    /// card is never re-matched as something else.
    public static func redact(_ text: String) -> String {
        var result = replacingMatches(in: text, pattern: emailPattern)
        result = replacingMatches(in: result, pattern: ibanPattern, shouldReplace: passesIBANChecksum)
        result = replacingMatches(
            in: result,
            pattern: paymentCardPattern,
            shouldReplace: passesLuhn
        )
        result = replacingMatches(in: result, pattern: usSocialSecurityPattern)
        result = replacingMatches(in: result, pattern: greekTaxIDPattern)
        result = replacingMatches(in: result, pattern: bareGreekTaxIDPattern, shouldReplace: passesAFMChecksum)
        result = replacingMatches(in: result, pattern: internationalPhonePattern)
        result = replacingMatches(in: result, pattern: greekPhonePattern)
        result = replacingMatches(in: result, pattern: greekSplitPhonePattern)
        result = replacingMatches(in: result, pattern: groupedPhonePattern)
        result = replacingMatches(in: result, pattern: labeledGreekNamePattern)
        result = replacingMatches(in: result, pattern: greekHonorificNamePattern, caseInsensitive: false)
        result = replacingMatches(in: result, pattern: greekStreetAddressPattern, caseInsensitive: false)
        return result
    }

    private static func replacingMatches(
        in text: String,
        pattern: String,
        shouldReplace: ((String) -> Bool)? = nil,
        caseInsensitive: Bool = true
    ) -> String {
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
            return text
        }
        let source = text as NSString
        let matches = expression.matches(
            in: text,
            range: NSRange(location: 0, length: source.length)
        )
        var result = text
        for match in matches.reversed() {
            let candidate = source.substring(with: match.range)
            guard shouldReplace?(candidate) ?? true,
                  let range = Range(match.range, in: result) else {
                continue
            }
            result.replaceSubrange(range, with: replacement)
        }
        return result
    }

    private static func passesLuhn(_ candidate: String) -> Bool {
        let digits = candidate.filter(\.isNumber).compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }

        let checksum = digits.reversed().enumerated().reduce(into: 0) { total, item in
            var digit = item.element
            if item.offset.isMultiple(of: 2) == false {
                digit *= 2
                if digit > 9 { digit -= 9 }
            }
            total += digit
        }
        return checksum.isMultiple(of: 10)
    }

    /// Official Greek AFM check digit: sum = d1·256 + d2·128 + … + d8·2, then
    /// (sum mod 11) mod 10 must equal d9. Verified against the AADE public example
    /// (0-9-0-0-0-0-0-4 → check 5 ⇒ 090000045). Used to gate BARE 9-digit redaction so
    /// only checksum-valid AFMs are removed and arbitrary reference numbers survive.
    private static func passesAFMChecksum(_ candidate: String) -> Bool {
        let digits = candidate.compactMap(\.wholeNumberValue)
        guard digits.count == 9 else { return false }
        var sum = 0
        for (index, digit) in digits.prefix(8).enumerated() {
            sum += digit << (8 - index) // weights 256, 128, 64, 32, 16, 8, 4, 2
        }
        return (sum % 11) % 10 == digits[8]
    }

    private static func passesIBANChecksum(_ candidate: String) -> Bool {
        var normalized: [UInt8] = []
        normalized.reserveCapacity(candidate.utf8.count)
        for byte in candidate.uppercased().utf8 {
            if byte == 0x20 || byte == 0x2D { continue }
            guard (48...57).contains(byte) || (65...90).contains(byte) else { return false }
            normalized.append(byte)
        }

        guard (15...34).contains(normalized.count),
              normalized[0...1].allSatisfy({ (65...90).contains($0) }),
              normalized[2...3].allSatisfy({ (48...57).contains($0) }) else {
            return false
        }

        let rearranged = Array(normalized.dropFirst(4)) + Array(normalized.prefix(4))
        var remainder = 0
        for byte in rearranged {
            if (48...57).contains(byte) {
                remainder = (remainder * 10 + Int(byte - 48)) % 97
            } else {
                let value = Int(byte - 65) + 10
                remainder = (remainder * 100 + value) % 97
            }
        }
        return remainder == 1
    }
}

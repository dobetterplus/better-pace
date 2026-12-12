import Foundation

/// One piece of a beat as shown on the glass.
struct Token {
    enum Kind { case word, direction }
    let kind: Kind
    let text: String
    var range = NSRange(location: 0, length: 0)   // UTF-16 range in Script.fullText
    var firstSpoken = -1                           // index into Script.spoken, -1 if none
    var lastSpoken = -1
}

/// A paragraph of the script. Beats are the retake jump points.
struct Beat: Identifiable {
    let id: Int
    var tokens: [Token]
    var range: NSRange
    var firstSpoken: Int          // first spoken word at or after this beat
    var preview: String
}

/// A word Chris is expected to say, in reading order. Stage directions never appear here.
struct SpokenWord {
    let key: String
    let beat: Int
    let token: Int
    let range: NSRange
    let isStop: Bool
}

struct Script {
    var beats: [Beat] = []
    var spoken: [SpokenWord] = []
    var fullText = ""

    /// Beats are paragraphs separated by blank lines. If the text has no blank lines at all
    /// (e.g. pasted from Word), every non-empty line is its own beat.
    static func parse(_ raw: String) -> Script {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)   // a trailing newline isn't a blank line between beats
        let lines = text.components(separatedBy: "\n")
        let hasBlankLines = lines.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            && lines.filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count > 1

        var paragraphs: [String] = []
        var current: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || !hasBlankLines {
                if !current.isEmpty { paragraphs.append(current.joined(separator: " ")); current = [] }
                if !trimmed.isEmpty { paragraphs.append(trimmed) }
            } else {
                current.append(trimmed)
            }
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: " ")) }

        var script = Script()
        let full = NSMutableString()
        for (b, para) in paragraphs.enumerated() {
            if b > 0 { full.append("\n") }
            let beatStart = full.length
            var tokens: [Token] = []
            for (i, piece) in tokenize(para).enumerated() {
                if i > 0 { full.append(" ") }
                var token = piece
                token.range = NSRange(location: full.length, length: (piece.text as NSString).length)
                full.append(piece.text)
                if token.kind == .word {
                    for key in keys(for: piece.text) {
                        if token.firstSpoken < 0 { token.firstSpoken = script.spoken.count }
                        token.lastSpoken = script.spoken.count
                        script.spoken.append(SpokenWord(key: key, beat: b, token: tokens.count,
                                                        range: token.range, isStop: stopWords.contains(key)))
                    }
                }
                tokens.append(token)
            }
            let range = NSRange(location: beatStart, length: full.length - beatStart)
            let firstSpoken = tokens.first(where: { $0.firstSpoken >= 0 })?.firstSpoken ?? script.spoken.count
            script.beats.append(Beat(id: b, tokens: tokens, range: range, firstSpoken: firstSpoken, preview: para))
        }
        script.fullText = full as String
        return script
    }

    /// Splits a paragraph into words and [bracketed directions].
    private static func tokenize(_ para: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var direction: String? = nil
        func flushWord() {
            if !word.isEmpty { tokens.append(Token(kind: .word, text: word)); word = "" }
        }
        for ch in para {
            if var d = direction {
                d.append(ch)
                if ch == "]" { tokens.append(Token(kind: .direction, text: d)); direction = nil }
                else { direction = d }
            } else if ch == "[" {
                flushWord()
                direction = "["
            } else if ch.isWhitespace {
                flushWord()
            } else {
                word.append(ch)
            }
        }
        flushWord()
        if let d = direction { tokens.append(Token(kind: .direction, text: d)) }
        return tokens
    }

    /// Where each beat's spoken words start (for hands-free retakes).
    var beatStarts: [Int] { beats.map(\.firstSpoken) }

    /// Words worth biasing the recognizer toward. Acronyms (CRM, TPA, AI) and names (capitalized
    /// mid-sentence, or CamelCase like HubSpot) from anywhere in the script come first, then other long words.
    var contextualStrings: [String] {
        var seen = Set<String>()
        var acronyms: [String] = [], names: [String] = [], others: [String] = []
        for beat in beats {
            var sentenceStart = true
            for token in beat.tokens where token.kind == .word {
                var clean = token.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
                for suffix in ["'s", "’s"] where clean.hasSuffix(suffix) { clean = String(clean.dropLast(2)) }
                let atSentenceStart = sentenceStart
                sentenceStart = token.text.last.map { ".!?:".contains($0) } ?? false
                let key = clean.lowercased()
                guard let first = clean.first, first.isLetter, !seen.contains(key),
                      !Script.stopWords.contains(key) else { continue }
                let letters = clean.filter(\.isLetter)
                if letters.count >= 2, letters.count <= 6, clean == clean.uppercased() {
                    acronyms.append(clean)
                } else if first.isUppercase, !atSentenceStart || clean.dropFirst().contains(where: \.isUppercase) {
                    names.append(clean)
                } else if clean.count >= 4 {
                    others.append(clean)
                } else {
                    continue
                }
                seen.insert(key)
            }
        }
        return Array((acronyms + names + others).prefix(100))
    }

    // MARK: - Word matching

    /// Normalizes a written or heard word into comparable keys, so the script and the recognizer agree:
    /// "run-and-gun" → run, and, gun; "three" → 3; "twenty-five" and "25" → 20, 5;
    /// "don't" and "do not" → do, not; "you're" → you, are.
    static func keys(for raw: String) -> [String] {
        let lowered = raw.lowercased().replacingOccurrences(of: "’", with: "'")
        var out: [String] = []
        for part in lowered.split(whereSeparator: { "-–—/…".contains($0) }) {
            for word in expandContraction(String(part)) {
                let key = String(String.UnicodeScalarView(word.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
                guard !key.isEmpty else { continue }
                if key.count <= 7, key.allSatisfy(\.isASCII), let n = Int(key) {
                    // A plain 4-digit year can be said either way ("twenty twenty-six"), so leave it whole.
                    let isYear = key.count == 4 && !word.contains(",") && (1900...2099).contains(n)
                    out += isYear ? [key] : spellNumber(n)
                } else {
                    out.append(numberWords[key] ?? key)
                }
            }
        }
        if raw.contains("%") { out.append("percent") }
        return out
    }

    /// 25 → 20, 5 · 409 → 4, 100, 9 · 5000 → 5, 1000 (the same keys the spoken words produce).
    private static func spellNumber(_ n: Int) -> [String] {
        if n < 20 || (n < 100 && n % 10 == 0) { return [String(n)] }
        if n < 100 { return [String(n / 10 * 10), String(n % 10)] }
        if n < 1000 { return [String(n / 100), "100"] + (n % 100 > 0 ? spellNumber(n % 100) : []) }
        if n < 1_000_000 { return spellNumber(n / 1000) + ["1000"] + (n % 1000 > 0 ? spellNumber(n % 1000) : []) }
        return spellNumber(n / 1_000_000) + ["1000000"] + (n % 1_000_000 > 0 ? spellNumber(n % 1_000_000) : [])
    }

    private static let isWords: Set<String> = [
        "it", "that", "what", "there", "here", "he", "she", "who", "where", "how", "when", "why", "this",
        "everything", "nothing", "something", "someone", "everyone", "everybody", "nobody", "somebody",
    ]

    /// "don't" → do not, "can't" → can not, "we'll" → we will, "it's" → it is, "Chris's" → chris.
    private static func expandContraction(_ word: String) -> [String] {
        let w = word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard w.contains("'") else { return [word] }
        func stem(_ n: Int) -> String { String(w.dropLast(n)) }
        switch true {
        case w == "can't": return ["can", "not"]
        case w == "won't": return ["will", "not"]
        case w == "shan't": return ["shall", "not"]
        case w == "ain't": return ["aint"]
        case w.hasSuffix("n't"): return [stem(3), "not"]
        case w.hasSuffix("'re"): return [stem(3), "are"]
        case w.hasSuffix("'ll"): return [stem(3), "will"]
        case w.hasSuffix("'ve"): return [stem(3), "have"]
        case w.hasSuffix("'m"): return [stem(2), "am"]
        case w.hasSuffix("'d"): return [stem(2), "would"]
        case w == "let's": return ["let", "us"]
        case w.hasSuffix("'s"): return isWords.contains(stem(2)) ? [stem(2), "is"] : [stem(2)]
        default: return [w.replacingOccurrences(of: "'", with: "")]
        }
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let la = a.count, lb = b.count
        if min(la, lb) < 4 || abs(la - lb) > 2 { return false }
        return levenshtein(a, b) <= (max(la, lb) >= 8 ? 2 : 1)
    }

    private static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    /// Everyday words. They count half when matching, and never count toward a long jump.
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "as", "by",
        "from", "about", "into", "up", "out", "off", "over", "down", "than", "then", "there", "here", "now",
        "it", "is", "was", "be", "been", "are", "am", "were", "has", "had", "have", "do", "does", "did", "not", "no",
        "i", "you", "he", "she", "we", "they", "me", "my", "your", "our", "us", "him", "her", "his", "them", "their",
        "that", "this", "these", "those", "if", "just", "what", "who", "when", "where", "why", "how", "which",
        "its", "im", "thats", "uh", "um", "oh", "okay", "yeah", "yes", "well", "like", "know", "going", "gonna",
        "get", "got", "can", "will", "would", "could", "should", "all", "some", "any", "more", "very", "really",
        "too", "also", "even", "one", "1", "thing", "things", "kind", "lot", "way", "right", "back", "want",
    ]

    private static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
        "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
        "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
        "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40",
        "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90",
        "hundred": "100", "thousand": "1000", "million": "1000000",
        "first": "1st", "second": "2nd", "third": "3rd",
    ]
}

/// Decides where Chris is in the script from the last few words the recognizer heard.
///
/// Close by (up to `nearRange` words ahead) it's forgiving, so normal reading keeps moving when the
/// recognizer drops or mangles a word. Farther ahead it needs a solid run of script words in a row,
/// so a few everyday words in an ad-lib can't throw the prompter 50 words down the page.
enum Tracker {
    static let tailLength = 6
    static let runTailLength = 8
    static let nearRange = 6
    static let lookahead = 80
    static let retakeWords = 4

    /// Returns the new "next word" index, or nil to hold still. Only moves backwards for a hands-free
    /// retake (re-reading the opening words of the take you're in).
    static func advance(pos: Int, heard: [String], spoken: [SpokenWord], beatStarts: [Int] = []) -> Int? {
        guard !heard.isEmpty, !spoken.isEmpty else { return nil }
        let tail = Array(heard.suffix(tailLength))
        let runTail = Array(heard.suffix(runTailLength))
        if let back = retake(pos: pos, tail: tail, spoken: spoken, beatStarts: beatStarts) { return back }
        guard pos < spoken.count else { return nil }
        let last = tail.last!

        // If what was just heard matches what was already read (the recognizer re-sending a
        // phrase, or a repeated line), hold still. Otherwise a stale phrase could match a
        // similar sentence further down and drag the prompter ahead.
        for e in max(0, pos - 8)..<pos where Script.similar(last, spoken[e].key) {
            if score(tail, endingAt: e, spoken) >= 2.0 { return nil }
        }

        var near: (end: Int, value: Double)? = nil
        var far: (end: Int, value: Double)? = nil
        for e in pos...min(spoken.count - 1, pos + lookahead) where Script.similar(last, spoken[e].key) {
            let d = e - pos
            if d <= nearRange {
                // Close by: two words in a row (a small word counts half), so a single word that
                // happens to come up in an ad-lib can't creep it forward. A little more the farther it is.
                let s = score(tail, endingAt: e, spoken)
                guard s >= (d <= 1 ? 1.5 : 2.0 + 0.1 * Double(d - 1)) else { continue }
                let value = s - 0.03 * Double(d)
                if near == nil || value > near!.value { near = (e, value) }
            } else {
                // Farther: a real run of script words in a row (the re-sync after an ad-lib or a
                // garbled stretch), stricter the farther it is. Up to 20 ahead: 4 in a row, 2 of them
                // real words. Up to 40: 5 in a row. Beyond (only to catch up after falling far behind): 6, 3 real.
                let r = run(runTail, endingAt: e, spoken)
                let (needWords, needContent) = d <= 20 ? (4, 2) : (d <= 40 ? (5, 2) : (6, 3))
                guard r.words >= needWords, r.content >= needContent else { continue }
                let value = Double(r.words) + 0.5 * Double(r.content) - 0.05 * Double(d)
                if far == nil || value > far!.value { far = (e, value) }
            }
        }
        guard let best = near ?? far else { return nil }
        return best.end + 1
    }

    /// Hands-free retake: re-reading the first four words of the take you're in (or the one you just
    /// finished) jumps back to it. Only when those words include two real words, match exactly, and
    /// don't show up again nearby (a repeated phrase would be ambiguous).
    private static func retake(pos: Int, tail: [String], spoken: [SpokenWord], beatStarts: [Int]) -> Int? {
        let n = retakeWords
        guard tail.count >= n, let cur = beatStarts.lastIndex(where: { $0 <= pos }) else { return nil }
        let heard = Array(tail.suffix(n))
        var candidates = [cur]
        if cur > 0, pos - beatStarts[cur] < n + 2 { candidates.append(cur - 1) }
        for b in candidates {
            let start = beatStarts[b]
            let end = b + 1 < beatStarts.count ? beatStarts[b + 1] : spoken.count
            guard start + n <= end, pos >= start + n + 2 else { continue }
            let opening = Array(spoken[start..<start + n])
            guard opening.filter({ !$0.isStop }).count >= 2,
                  zip(heard, opening).allSatisfy({ $0 == $1.key }) else { continue }
            let searchEnd = min(spoken.count - n, pos + 40)
            let repeated = searchEnd > start && (start + 1...searchEnd).contains { k in
                (0..<n).allSatisfy { spoken[k + $0].key == heard[$0] }
            }
            if !repeated { return start + n }
        }
        return nil
    }

    private static func weight(_ w: SpokenWord) -> Double { w.isStop ? 0.5 : 1.0 }

    /// How many heard words, counting back from the last one, line up with the script words ending at
    /// `end`, allowing one dropped or extra word. `content` counts the non-filler words among them.
    private static func run(_ tail: [String], endingAt end: Int, _ spoken: [SpokenWord]) -> (words: Int, content: Int) {
        var i = tail.count - 1, j = end, words = 0, content = 0, slack = 1
        while i >= 0, j >= 0 {
            if Script.similar(tail[i], spoken[j].key) {
                words += 1
                if !spoken[j].isStop { content += 1 }
                i -= 1; j -= 1
            } else if slack > 0, i > 0, Script.similar(tail[i - 1], spoken[j].key) {
                slack -= 1; i -= 1      // an extra heard word (a split word, a stray "um")
            } else if slack > 0, j > 0, Script.similar(tail[i], spoken[j - 1].key) {
                slack -= 1; j -= 1      // the recognizer dropped a script word
            } else {
                break
            }
        }
        return (words, content)
    }

    /// Weighted in-order overlap between the heard tail and the script words ending at `end`
    /// (the last heard word is already known to match spoken[end]).
    private static func score(_ tail: [String], endingAt end: Int, _ spoken: [SpokenWord]) -> Double {
        let lastWeight = weight(spoken[end])
        let heard = Array(tail.dropLast())
        guard !heard.isEmpty else { return lastWeight }
        let start = max(0, end - (heard.count + 2))
        let script = Array(spoken[start..<end])
        guard !script.isEmpty else { return lastWeight }
        var dp = Array(repeating: Array(repeating: 0.0, count: script.count + 1), count: heard.count + 1)
        for i in 1...heard.count {
            for j in 1...script.count {
                if Script.similar(heard[i - 1], script[j - 1].key) {
                    dp[i][j] = dp[i - 1][j - 1] + weight(script[j - 1])
                } else {
                    dp[i][j] = max(dp[i - 1][j], dp[i][j - 1])
                }
            }
        }
        return lastWeight + dp[heard.count][script.count]
    }
}

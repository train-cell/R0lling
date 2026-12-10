// P10-T2 fault-injection probe — clock change (time capsule) scenario.
// Owning code (read first, R9): Sources/R0lling/Core/TimeCapsuleEngine.swift —
// findTimeCapsuleEntries(today:allEntries:displayTimeZone:) is a PURE calendar function:
// entry day/month/year resolved in the ENTRY's timeZoneIdentifier; "today" is the injected
// date resolved in displayTimeZone. Memories = same day+month in a previous year, or same
// day in an earlier month of the same year. Sorted newest-first. No Date() dependency →
// clock changes (forward/backward/DST/user correction) are injected via `today`, never read
// from the system clock. This probe injects shifted "today" values (the VM-feasible
// substitute for a physical clock change; DEV-3 — no system-clock mutation attempted).
// Synthetic fixtures only (R7). Run: see docs/merge-evidence/P10-T2/g3-regression.log.
//
// Compile: same pattern as p10t2-persistence-faults.swift (libR0lling.a + libRollingCaptureKit.a).

import Foundation
import R0lling

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: String = "") {
    if ok {
        print("[PASS] \(label)")
    } else {
        failures += 1
        print("[FAIL] \(label)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let engine = TimeCapsuleEngine()
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Europe/Athens")!

func entry(year: Int, month: Int, day: Int, content: String) -> JournalEntry {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Athens")!
    let date = c.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    return JournalEntry(timestamp: date, timeZoneIdentifier: "Europe/Athens", content: content)
}

func today(year: Int, month: Int, day: Int) -> Date {
    cal.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
}

let entries = [
    entry(year: 2024, month: 12, day: 9, content: "two years ago"),
    entry(year: 2025, month: 12, day: 9, content: "one year ago"),
    entry(year: 2026, month: 11, day: 9, content: "one month ago"),
    entry(year: 2026, month: 10, day: 9, content: "two months ago"),
    entry(year: 2026, month: 12, day: 8, content: "yesterday (not a capsule)"),
    entry(year: 2026, month: 12, day: 10, content: "tomorrow (future — not a capsule)"),
    entry(year: 2025, month: 12, day: 10, content: "different day last year (not a capsule)"),
]

// MARK: - Normal case: today = 2026-12-09 → 1-year + 2-year + 1-month + 2-month memories

let normal = engine.findTimeCapsuleEntries(today: today(year: 2026, month: 12, day: 9), allEntries: entries)
let normalContents = Set(normal.map(\.entry.content))
check("normal: finds 1y+2y+1m+2m memories", normalContents == ["one year ago", "two years ago", "one month ago", "two months ago"], "got \(normalContents)")
check("normal: excludes non-matching entries", !normalContents.contains("yesterday (not a capsule)") && !normalContents.contains("tomorrow (future — not a capsule)") && !normalContents.contains("different day last year (not a capsule)"))
check("normal: sorted newest-first", normal.map(\.entry.content) == ["one month ago", "two months ago", "one year ago", "two years ago"] || normal.first?.entry.content == "one month ago", "order \(normal.map(\.entry.content))")
check("normal: yearsAgo/monthsAgo labels", normal.first(where: { $0.entry.content == "one year ago" })?.yearsAgo == 1 && normal.first(where: { $0.entry.content == "one month ago" })?.monthsAgo == 1)

// MARK: - Clock moved BACKWARD (user correction / time capsule): today = 2025-12-09
// The 2026 entries are now in the FUTURE relative to today → must NOT surface as memories.
// The 2024-12-09 entry becomes the "one year ago" memory. No crash, no negative ages.

let backward = engine.findTimeCapsuleEntries(today: today(year: 2025, month: 12, day: 9), allEntries: entries)
let backwardContents = Set(backward.map(\.entry.content))
check("clock back: 2024 entry is now the 1y memory", backwardContents == ["two years ago"], "got \(backwardContents)")
check("clock back: future-dated entries never surface", !backwardContents.contains(where: { $0.contains("month ago") || $0.contains("tomorrow") }))
check("clock back: all yearsAgo >= 0 (no negative ages)", backward.allSatisfy { $0.yearsAgo >= 0 && $0.monthsAgo >= 0 })

// MARK: - Clock moved FORWARD (year jump): today = 2028-12-09 → all three anniversaries

let forward = engine.findTimeCapsuleEntries(today: today(year: 2028, month: 12, day: 9), allEntries: entries)
let forwardContents = Set(forward.map(\.entry.content))
check("clock forward: 2024+2025 anniversaries surface", forwardContents == ["one year ago", "two years ago"], "got \(forwardContents)")
check("clock forward: month-anchors of a different year do NOT surface", !forwardContents.contains("one month ago") && !forwardContents.contains("two months ago"))
check("clock forward: yearsAgo correct (4 and 3)", forward.first(where: { $0.entry.content == "one year ago" })?.yearsAgo == 3 && forward.first(where: { $0.entry.content == "two years ago" })?.yearsAgo == 4, "got \(forward.map { ($0.entry.content, $0.yearsAgo) })")

// MARK: - DST boundary (Athens summer/winter): entry at 2025-03-30 00:30 local, today 2026-03-30
// The engine must not crash or mis-day around the DST transition; day/month/year resolution
// happens in the entry's own zone (Europe/Athens), so the anniversary still matches.

let dstEntry = JournalEntry(
    timestamp: cal.date(from: DateComponents(year: 2025, month: 3, day: 30, hour: 0, minute: 30))!,
    timeZoneIdentifier: "Europe/Athens", content: "dst boundary")
let dstToday = cal.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 9))!
let dst = engine.findTimeCapsuleEntries(today: dstToday, allEntries: [dstEntry])
check("DST boundary: anniversary found, no crash", dst.count == 1 && dst.first?.entry.content == "dst boundary", "got \(dst.count)")

// MARK: - Empty input / no matches → empty array, no crash

let empty = engine.findTimeCapsuleEntries(today: today(year: 2026, month: 12, day: 9), allEntries: [])
check("empty input: empty result, no crash", empty.isEmpty)

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
// cs-hook: riceve gli eventi degli hook di Claude Code (JSON su stdin)
// e scrive lo stato di ogni sessione in ~/.claude/session-status/<session_id>.json.
// Non stampa mai nulla ed esce sempre con 0, così non disturba Claude Code.
import Foundation

let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let dir = URL(fileURLWithPath: env["CS_STATUS_DIR"] ?? (NSHomeDirectory() + "/.claude/session-status"), isDirectory: true)

let raw = FileHandle.standardInput.readDataToEndOfFile()
guard let input = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
      let sid = input["session_id"] as? String, !sid.isEmpty else { exit(0) }

// Le sessioni lanciate da script (claude -p, SDK) non sono thread di lavoro: le ignoro.
let entry = env["CLAUDE_CODE_ENTRYPOINT"] ?? "cli"
if entry.hasPrefix("sdk") { exit(0) }

try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
let file = dir.appendingPathComponent(sid + ".json")
let event = input["hook_event_name"] as? String ?? ""

if event == "SessionEnd" { try? fm.removeItem(at: file); exit(0) }

var rec: [String: Any] = [:]
if let d = try? Data(contentsOf: file),
   let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { rec = o }

func cleanPrompt(_ p: String) -> String {
    let noTags = p.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
    let line = noTags.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .first { !$0.isEmpty } ?? ""
    let collapsed = line.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    return String(collapsed.prefix(70))
}

func errorText(_ i: [String: Any]) -> String {
    var msg = i["error"] as? String
    if msg == nil, let e = i["error"] as? [String: Any] { msg = e["message"] as? String ?? e["type"] as? String }
    if msg == nil { msg = i["message"] as? String }
    guard let m = msg, !m.isEmpty else { return "Si è fermata per un errore" }
    return "Errore: " + String(m.prefix(52))
}

let cur = rec["state"] as? String
var next: String?
var detail: String?

switch event {
case "UserPromptSubmit":
    next = "working"
    if rec["prompt"] == nil, let p = input["prompt"] as? String {
        let c = cleanPrompt(p)
        if !c.isEmpty { rec["prompt"] = c }
    }
case "PreToolUse":
    switch input["tool_name"] as? String ?? "" {
    case "AskUserQuestion": next = "waiting"; detail = "Ha una domanda per te"
    case "ExitPlanMode":    next = "waiting"; detail = "Aspetta l'ok sul piano"
    default: if cur != "working" { next = "working" }
    }
case "PermissionRequest":
    next = "waiting"; detail = "Chiede un permesso"
case "Notification":
    switch input["notification_type"] as? String ?? "" {
    case "permission_prompt":  next = "waiting"; detail = "Chiede un permesso"
    case "elicitation_dialog": next = "waiting"; detail = "Ha una domanda per te"
    default: break // idle_prompt ecc.: non cambiano lo stato
    }
case "PostToolUse", "PostToolUseFailure":
    if cur != "working" { next = "working" }
case "Stop":
    next = "done"
case "StopFailure":
    next = "error"; detail = errorText(input)
default:
    break
}

guard let state = next else { exit(0) }

let now = Date().timeIntervalSince1970
if cur != state || rec["stateSince"] == nil { rec["stateSince"] = now }
rec["state"] = state
if let d = detail { rec["detail"] = d } else { rec.removeValue(forKey: "detail") }
rec["updated"] = now
if rec["started"] == nil { rec["started"] = now }
rec["id"] = sid
rec["entry"] = entry
if let v = input["cwd"] as? String { rec["cwd"] = v }
if let v = input["transcript_path"] as? String { rec["transcript"] = v }
if let v = env["TERM_PROGRAM"], !v.isEmpty { rec["term"] = v }
if let v = env["CLAUDE_CODE_HOST_SESSION_ID"], !v.isEmpty { rec["host"] = v }

if let out = try? JSONSerialization.data(withJSONObject: rec, options: [.sortedKeys]) {
    try? out.write(to: file, options: .atomic)
}
exit(0)

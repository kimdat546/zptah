import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL \(what)") }
}

let now = Date(timeIntervalSince1970: 1_000_000)
let resets = (now.timeIntervalSince1970 + 600) * 1000
let limit: [String: Any] = ["token": "t", "resetsAt": NSNumber(value: resets), "resumeAtReset": true]
let card: [String: Any] = ["cards": [["id": "c"]]]

check(MonoReasons.reason(conversation: ["question": ["requestId": 1], "usageLimit": limit], cards: nil)?["reason"] as? String == "question", "a question comes first")
check(MonoReasons.reason(conversation: ["usageLimit": limit], cards: card)?["reason"] as? String == "browser", "a card comes before the limit")
let found = MonoReasons.reason(conversation: ["question": NSNull(), "usageLimit": limit], cards: ["cards": [[String: Any]]()])
check(found?["reason"] as? String == "usageLimit" && found?["resumeAtReset"] as? Bool == true && (found?["resetsAt"] as? NSNumber)?.doubleValue == resets, "the limit, with its reset")
check(MonoReasons.reason(conversation: ["usageLimit": NSNull()], cards: nil) == nil, "nothing found says nothing")

func list(_ monos: [[String: Any]]) -> [String: Any] { ["monos": monos] }
let waiting: [String: Any] = ["id": "a", "status": "needs-you", "lastActiveAt": 5]
let said: [String: Any] = ["id": "b", "status": "needs-you", "needsYou": ["reason": "approval"]]
let idle: [String: Any] = ["id": "c", "status": "idle"]

var reasons = MonoReasons()
check(reasons.due(list([waiting, said, idle]), now: now) == ["a"], "only one that waits and says no reason is read")
reasons.store(found, for: "a", in: list([waiting]), now: now)
check(reasons.due(list([waiting]), now: now.addingTimeInterval(15)).isEmpty, "not read again at once")
let explained = reasons.explain(list([waiting, idle]))["monos"] as! [[String: Any]]
check((explained[0]["needsYou"] as? [String: Any])?["reason"] as? String == "usageLimit" && explained[1]["needsYou"] == nil, "added to the one that waits")
check(reasons.due(list([waiting]), now: now.addingTimeInterval(61)) == ["a"], "read again after a while")
var moved = waiting
moved["lastActiveAt"] = 6
check(reasons.due(list([moved]), now: now.addingTimeInterval(15)) == ["a"], "read again when its chat moved")
reasons.forget("a")
check(reasons.due(list([waiting]), now: now) == ["a"], "read again after it was answered")

var passing = MonoReasons()
_ = passing.due(list([waiting]), now: now)
let soon = MonoReasons.reason(conversation: ["usageLimit": ["resetsAt": NSNumber(value: (now.timeIntervalSince1970 + 30) * 1000)]], cards: nil)
passing.store(soon, for: "a", in: list([waiting]), now: now)
check(passing.due(list([waiting]), now: now.addingTimeInterval(31)) == ["a"], "read again once the reset has passed")
_ = passing.due(list([idle]), now: now)
check((passing.explain(list([waiting]))["monos"] as! [[String: Any]])[0]["needsYou"] == nil, "forgotten once it needs nobody")

if failures > 0 { exit(1) }
print("mono reasons: ok")
